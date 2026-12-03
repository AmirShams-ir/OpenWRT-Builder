# Smart-Net Bootstrap Modules

Smart-Net is assembled from ten numbered shell modules, orchestrated by `scripts/bootstrap.sh`. The modules prepare the OpenWrt host, networking and security baseline, container runtime, web-app hosting stack, and the optional AmirNote application.

The intended execution order is **00 → 10**. Each module has a focused responsibility and should be safe to run on its own only after its documented prerequisites are present.

## Module overview

| Module | Name | What it does |
|---|---|---|
| **00** | System foundation | Refreshes APK package metadata, checks the base environment, installs/validates foundational utilities and time-sync support, and records the device/platform information used by later modules. |
| **01** | Memory management | Detects available ZRAM support and packages, configures memory compression when supported, and applies conservative memory/swappiness settings for low-memory devices. |
| **02** | Kernel and TCP tuning | Checks kernel support for TCP BBR and applies conservative TCP/network tuning only when the running kernel supports it. |
| **03** | Security baseline | Establishes the OpenWrt firewall and system logging baseline while preserving existing firewall rules and avoiding destructive replacement of custom configuration. |
| **04** | Network diagnostics | Collects network and interface diagnostics. It is intentionally diagnostic-only: it does not change WAN, LAN, Wi-Fi, DHCP or DNS settings. |
| **05** | WireGuard | Checks package compatibility and optionally installs/configures the WireGuard components supported by the configured OpenWrt package feeds. |
| **06** | Proxy stack | Optionally installs supported proxy-stack packages from the feeds already configured on the router. It does not silently add foreign package feeds. |
| **07** | Docker | Performs conservative RAM/architecture checks and installs/configures Docker for supported devices, using the persistent storage layout prepared by Installer99. |
| **08** | WebApp Hosting | Installs Nginx and SQLite tools, creates the persistent per-app hosting layout, configures the Nginx listener on TCP 8080, and installs the WebHosting CLI, service and LuCI status page. |
| **09** | Node.js runtime | Installs the Smart-Net Node runtime manager and its Docker build context for Alpine 3.23 / Node.js 24 on `linux/386`. Building the image is an explicit action; Bootstrap does not build or pull it. |
| **10** | AmirNote | Deploys the dedicated AmirNote GHCR image for `linux/386`, configures its persistent SQLite/backup directories, creates a dedicated Nginx virtual host and local dnsmasq hostname, and verifies the frontend/API health. This module is opt-in in Bootstrap. |

## How the modules fit together

- **00–04: Host preparation.** Establish the base system, memory tuning, kernel/network tuning, security baseline and network diagnostics.
- **05–06: Optional connectivity features.** Add supported WireGuard and proxy packages when enabled and available from the router's configured feeds.
- **07: Container foundation.** Provides Docker for the later application runtimes.
- **08: Generic application hosting.** Provides persistent app directories and Nginx on port 8080 while leaving LuCI/uHTTPd on ports 80/443.
- **09: Generic Node backend runtime.** Provides a managed Alpine/Node container workflow for apps whose backend is compatible with the target's 32-bit x86/musl environment.
- **10: AmirNote deployment.** Runs the separately-built AmirNote application image and connects it to the existing WebHosting/Nginx/DNS services.

## Prerequisites and execution

### Storage

Installer99 is responsible for creating and mounting the persistent `/home/smartnet` ext4 filesystem. Modules 08–10 store application data there and refuse to silently move hosting data onto the limited root filesystem.

Module 08 requires at least 512 MiB free before initializing WebHosting. Module 09 checks its own persistent-storage requirements. Module 10 requires at least 512 MiB free by default; this can be adjusted with `AMIRNOTE_MIN_FREE_MB`.

### Bootstrap

Run the orchestrator as root:

```sh
cd /root/OpenWRT-Builder
sh scripts/bootstrap.sh
```

Bootstrap runs the modules in numeric order and writes its report to `/root/smartnet-bootstrap-report.txt` and log to `/var/log/smartnet-bootstrap.log`. Module failures are recorded and Bootstrap continues to the next module.

**Module 10 is deliberately excluded from automatic deployment by default.** It may need to pull a private GHCR image and consume network bandwidth/storage. To opt in for a Bootstrap run, use:

```sh
AMIRNOTE_AUTO_INSTALL=1 sh scripts/bootstrap.sh
```

Alternatively, after Modules 07–09 have completed, run Module 10 explicitly:

```sh
sh scripts/modules/10-amirnote.sh
```

Private GHCR packages require an authenticated Docker session with package-read access before the image can be pulled.

## Module 08 — Generic WebApp Hosting

Module 08 provides a general-purpose home for static frontends and application-specific data. It installs Nginx and SQLite CLI/library from the configured native APK repositories and creates this layout:

```text
/home/smartnet/webhosting/
├── apps/
│   └── <slug>/
│       ├── public/   # Static production frontend
│       ├── data/     # Persistent application files
│       ├── db/       # SQLite databases
│       ├── logs/     # Application logs
│       └── config/   # Non-secret app metadata/config
├── logs/
├── tmp/
└── runtime/
```

Nginx listens on TCP 8080 so that LuCI/uHTTPd can retain ports 80/443. Generic app URLs use:

```text
http://<Smart-Net-LAN-IP>:8080/apps/<slug>/
```

CLI examples:

```sh
smartnet-webhosting list
smartnet-webhosting create my-app
smartnet-webhosting info my-app
smartnet-webhosting db-path my-app
smartnet-webhosting db-check my-app
```

Create is non-destructive. There is intentionally no general-purpose delete command that could accidentally remove app data. Build Vue/Vite or React assets on a development machine or CI runner, then copy the contents of the production output (usually `dist/`) into the app's `public/` directory. Nginx serves static files; the router does not need Node.js for a static frontend.

Module 08 preserves an existing Nginx main configuration when possible, manages its own WebHosting virtual host, validates with `nginx -t`, and only then reloads/starts Nginx.

## Module 09 — Node.js 24 container runtime

Module 09 does not install a native Node.js runtime on the OpenWrt host. It installs:

- `smartnet-node`, the Node container manager.
- A Docker build context for Alpine 3.23 with pinned Node.js/npm packages.
- Persistent runtime/cache directories beneath `/home/smartnet/webhosting/runtime`.

The target is the Clientron E832 32-bit x86 userspace:

| Property | Setting |
|---|---|
| Docker platform | `linux/386` |
| Base image | Alpine 3.23 |
| Node.js package | `24.22.3-r0` |
| npm package | `11.11.0-r0` |
| Container user | `10001:10001` |
| Default resource limits | 384 MiB RAM, 1 CPU, 128 PIDs |
| Filesystem | Read-only container root; writable persistent data/db/logs/node_modules mounts |
| Temporary storage | 32 MiB no-exec `/tmp` |
| Network exposure | Dynamic host port bound to loopback; Nginx proxies the API |

Image creation is an explicit operation, not part of Bootstrap:

```sh
smartnet-node build
smartnet-node image-check smartnet-node:24-alpine
```

Create and start a backend:

```sh
smartnet-webhosting create my-api
smartnet-node app-init my-api
smartnet-node run my-api smartnet-node:24-alpine 3000
```

For another entry point or npm script, pass the command after the port:

```sh
smartnet-node run my-api smartnet-node:24-alpine 3000 npm start
```

The backend must listen on `0.0.0.0:<container-port>`. Its source is mounted read-only at `/app`; put persistent runtime data in `/app/data`, SQLite files in `/app/db`, logs in `/app/logs`, and dependencies in `/app/node_modules`.

For reproducible production dependencies, include a reviewed `package-lock.json` in the backend directory, then run:

```sh
smartnet-node deps my-api smartnet-node:24-alpine
```

The manager runs `npm ci --omit=dev` in a temporary restricted container and keeps `node_modules` and its npm cache on persistent storage.

Management:

```sh
smartnet-node status my-api
smartnet-node logs my-api 100
smartnet-node exec my-api node --version
smartnet-node stop my-api
smartnet-node remove my-api
```

Removing a Node container removes its managed API route and runtime metadata but preserves the backend source, data, database, dependencies and logs.

**Important:** Module 09's generic runner is for apps laid out according to its backend/node_modules mount convention. Do not use it to run the dedicated AmirNote GHCR image; Module 10 owns that deployment because AmirNote bundles its own server and native SQLite dependency in the image.

## Module 10 — AmirNote local deployment

Module 10 deploys the dedicated AmirNote image built by the AmirNote repository's CI workflow. It is app-specific and does not compile frontend assets or native dependencies on the router.

Default image:

```text
ghcr.io/amirshams-ir/amirnote:local
```

The image must be `linux/386`. Override the image with `AMIRNOTE_IMAGE` or pass it to the manager's install command. For a private GHCR package, authenticate Docker first with a token that has package-read permission.

### Runtime and storage

| Property | Setting |
|---|---|
| Container | `amirnote` |
| Image target | `linux/386` |
| Container port | `3000/tcp` |
| Host binding | `127.0.0.1:3100` only |
| Default limits | 384 MiB RAM, 1 CPU, 128 PIDs |
| Container identity | Image user UID/GID 10001:10001 |
| Hardening | Read-only root, 32 MiB no-exec /tmp, dropped capabilities, no-new-privileges |
| Restart policy | `unless-stopped` |

Persistent data lives under:

```text
/home/smartnet/webhosting/apps/amirnote/
├── data/
│   └── amirnote.sqlite       # SQLite DB and associated WAL/SHM files
├── db/
│   └── backups/              # API-generated database backups
├── logs/
└── config/
    └── app.json              # Non-secret app metadata
```

The container is mounted to these persistent directories. Recreating or removing the container must not delete this directory. The Module 10 `remove` operation removes the container and managed proxy/DNS record only; it preserves database files and backups.

### LAN publishing

Module 10 adds a dedicated Nginx server block on the existing port 8080 and a local dnsmasq address record. Defaults:

```text
http://amirnote.lan:8080
```

The hostname resolves to the router's LAN address (default detected from `network.lan.ipaddr`). LAN clients must use Smart-Net as their DNS resolver or have an equivalent local hosts record. The Docker host port remains on loopback; LAN clients access AmirNote through Nginx, not by connecting directly to port 3100.

LuCI/uHTTPd on ports 80/443 and the generic WebHosting default virtual host on port 8080 remain in place.

### Install and operate

Install/deploy:

```sh
sh /root/OpenWRT-Builder/scripts/modules/10-amirnote.sh
```

Management CLI:

```sh
smartnet-amirnote status
smartnet-amirnote health
smartnet-amirnote url
smartnet-amirnote logs 100

smartnet-amirnote start
smartnet-amirnote stop
smartnet-amirnote restart

smartnet-amirnote backup
smartnet-amirnote remove
```

The health command checks the local API health endpoint. The backup command calls AmirNote's `POST /api/admin/backup` endpoint and lists generated backups. `remove` preserves persistent data.

### Important deployment distinction

AmirNote's frontend and backend image are built by GitHub Actions for `linux/386`. The OpenWrt router is a runtime host only: it pulls and runs the prebuilt image. Do not run `npm install`, Vite builds, native addon compilation or a Docker image build for AmirNote on the Clientron E832.

## Safety and compatibility principles

- Installer99 exclusively owns the persistent disk/partition layout. Modules 08–10 verify the mount rather than repartitioning storage.
- Static frontends should be built on a development PC or CI runner, not on the low-resource router.
- Modules 09 and 10 publish backend ports on loopback and use Nginx as the LAN-facing reverse proxy.
- Never expose private app directories such as `data/`, `db/`, `logs/` or `config/` as public static content.
- Do not place secrets in frontend assets, tracked config files or public Git history.
- Native Node addons must be compatible with both musl and 32-bit x86; support for Node.js alone does not guarantee that an addon supports this target.
- Module 10 uses the tested AmirNote-specific image; do not substitute the generic Module 09 runner for it.
- Module 10 is opt-in during Bootstrap so a normal bootstrap does not unexpectedly authenticate to or pull from GHCR.
