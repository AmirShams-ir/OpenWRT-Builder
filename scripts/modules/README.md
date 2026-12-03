# Smart-Net Bootstrap modules

scripts/bootstrap.sh is the orchestrator.

| Module | Responsibility |
| --- | --- |
| 00-system | APK metadata, base utilities, sysntpd, platform report |
| 01-memory | ZRAM package/device detection and swappiness |
| 02-kernel | BBR feature detection and conservative TCP settings |
| 03-security | OpenWrt firewall/logd baseline; preserves existing rules |
| 04-network | Diagnostics only; never changes WAN/LAN/Wi-Fi/DHCP/DNS |
| 05-wireguard | Optional WireGuard package compatibility |
| 06-proxy-stack | Optional packages from configured trusted feeds only |
| 07-docker | Conservative RAM/architecture gate |
| 08-webhosting | Generic persistent web-app hosting, Nginx :8080, per-app storage layout, CLI and LuCI status page |
| 09-node-runtime | Explicitly built Alpine 3.23 / Node.js 24 container runtime for linux/386 |

## Module 08 — Generic WebApp Hosting

Module 08 requires Installer99 to mount /home/smartnet as ext4 with at least 512 MiB free. It refuses to place app data on rootfs.

### Architecture

Persistent app root:

    /home/smartnet/webhosting/apps/<slug>/
    ├── public/       # frontend production build (served by Nginx)
    ├── data/         # app-owned persistent files
    ├── db/           # app-owned SQLite file(s), e.g. app.sqlite
    ├── logs/         # app-specific logs
    └── config/       # non-secret app metadata/config

AmirNote is not special-cased: it can be created as an app after its API/storage compatibility work is completed. Static Vue/Vite and React builds can be built on a PC or CI and copied to public/; the router does not need Node just to serve static assets.

Nginx listens on TCP/8080 so LuCI/uHTTPd ports 80/443 are preserved. App URLs are:

    http://<Smart-Net-LAN-IP>:8080/apps/<slug>/

Module 08 creates a minimal /etc/nginx/nginx.conf only when missing. If an existing config lacks the managed include, it is backed up before a safe include insertion. Only the module's own vhost is replaced. nginx -t must pass before the service is started/reloaded.

### App CLI

    smartnet-webhosting list
    smartnet-webhosting create my-app
    smartnet-webhosting info my-app
    smartnet-webhosting db-path my-app
    smartnet-webhosting db-check my-app

Creation is non-destructive; there is deliberately no delete command. Publish a Vite/React build by copying the contents of its build output (usually dist/) into the app's public/ directory.

## Module 09 — Node.js 24 container runtime

Module 09 does not install Node.js on the OpenWrt host. It installs a runtime manager and a Dockerfile build context. It never pulls, builds or starts an image during Bootstrap. Image creation is an explicit operator action.

### Verified target

The runtime is designed for the Clientron E832's 32-bit x86 userspace:

- Docker platform: linux/386
- Base image: Alpine 3.23
- Node.js package: 24.22.3-r0
- npm package: 11.11.0-r0
- Runtime UID/GID: 10001:10001
- Default resource limits: 384 MiB RAM, 1 CPU, 128 PIDs
- Read-only container root and backend source; writable data, db, logs and node_modules mounts
- 32 MiB no-exec /tmp
- Backend port is published on loopback only; Nginx exposes the API through port 8080

The exact Node/npm versions above were verified on the target Clientron using Alpine 3.23.8. The Dockerfile pins the APK package versions so a future repository update does not silently change the runtime.

### Build the image

Run on the router after Module 09 has been installed:

    smartnet-node build
    smartnet-node image-check smartnet-node:24-alpine

The build command explicitly invokes Docker Build for linux/386. It may download the Alpine base image and APK packages if they are not cached. Bootstrap itself does not perform this network or disk-intensive operation.

### Create and run an app

    smartnet-webhosting create my-api
    smartnet-node app-init my-api
    smartnet-node run my-api smartnet-node:24-alpine 3000

The scaffold creates backend/server.js and a minimal package.json. The default command is node server.js. To use another entry point or npm script, pass the command after the port:

    smartnet-node run my-api smartnet-node:24-alpine 3000 npm start

Backend code lives in apps/<slug>/backend/ and is mounted read-only at /app. Put runtime data in /app/data, SQLite databases in /app/db, writable application logs in /app/logs, and installed dependencies in /app/node_modules. The corresponding host directories persist under /home/smartnet/webhosting/apps/<slug>/ and are owned by UID/GID 10001 for the container process.

### Install npm dependencies

Commit or copy a reviewed package-lock.json into backend/. Then run:

    smartnet-node deps my-api smartnet-node:24-alpine

This executes npm ci --omit=dev in a temporary, resource-limited container. node_modules and the npm cache persist on /home/smartnet. Backend source and lockfiles remain read-only. Dependencies with native addons must provide compatible musl/i386 binaries or otherwise be buildable in the lean runtime; packages requiring compilation toolchains need separate evaluation.

### API routing

The app must listen on 0.0.0.0:<container-port>. Nginx proxies /apps/<slug>/api/ to a dynamically allocated loopback-only Docker port; no backend port is exposed directly to the LAN. The /health endpoint in the scaffold can be checked at:

    http://<Smart-Net-LAN-IP>:8080/apps/my-api/api/health

### Management

    smartnet-node status my-api
    smartnet-node logs my-api 100
    smartnet-node exec my-api node --version
    smartnet-node stop my-api
    smartnet-node remove my-api

Removing a container removes its Nginx route and runtime metadata, but preserves backend source, data, DB, node_modules and logs. Recreate it with run.

### Vue/Vite workflow

Vite is a build tool, not a production server. Build Vue/Vite projects on a development PC or CI runner, then copy the contents of dist/ to /home/smartnet/webhosting/apps/<slug>/public/. Module 08 serves static assets directly. Use Module 09 only for a Node backend/API; do not run the Vite dev server on the router for production.

### Security and compatibility notes

- Do not place secrets in frontend public/ assets or commit secrets into backend source. Inject secrets through a separately managed server-side configuration mechanism.
- The container runs as UID/GID 10001, drops Linux capabilities, enables no-new-privileges, uses a read-only root filesystem, and has bounded memory/CPU/PIDs.
- The tested kernel enforces RAM, CPU and PID limits. Docker reported swap-limit capability unavailable; therefore swap is not separately capped. The RAM limit remains enforced.
- Native npm addons must be compatible with musl and 32-bit x86. Test packages such as sharp and better-sqlite3 individually; the presence of Node.js does not guarantee every native addon supports i386/musl.
- Static Vue/Vite builds do not require Node.js on the router.
- Module 09 does not install foreign APK feeds, change WAN/DNS/firewall settings, or expose backend ports to the LAN.


## Module 10 — AmirNote local deployment

Module 10 deploys the dedicated AmirNote image from GHCR on the Clientron E832 (linux/386). It is app-specific and does not use `smartnet-node run`: that generic runner mounts backend source and node_modules differently and would mask the image's bundled runtime and native better-sqlite3 dependency.

### Image and runtime

Default image: `ghcr.io/amirshams-ir/amirnote:local`. Override with `AMIRNOTE_IMAGE` or pass an image to `smartnet-amirnote install`. The image must be linux/386. Private GHCR images require a package-read credential via docker login before installation.

Container: `amirnote`, port 3000 inside and `127.0.0.1:3100` on host. Default limits are 384 MiB RAM, 1 CPU and 128 PIDs. The image runs as UID/GID 10001, with read-only root, no-exec /tmp, dropped capabilities and no-new-privileges.

Persistent paths:

    /home/smartnet/webhosting/apps/amirnote/
    ├── data/       # SQLite database (amirnote.sqlite) and WAL
    ├── db/backups/
    └── logs/

Existing app data is preserved; Module 10 does not initialize, overwrite or delete database contents.

### LAN access

Nginx adds a separate virtual host on port 8080. LuCI on 80/443 and generic WebHosting's default server remain unchanged. dnsmasq adds one managed local hostname record.

Default URL: `http://amirnote.lan:8080`

LAN clients must use Smart-Net as DNS resolver (or have an equivalent local hosts record). Docker port 3100 remains loopback-only.

### Install and management

    sh /root/OpenWRT-Builder/scripts/modules/10-amirnote.sh
    smartnet-amirnote status
    smartnet-amirnote health
    smartnet-amirnote url
    smartnet-amirnote start
    smartnet-amirnote stop
    smartnet-amirnote restart
    smartnet-amirnote logs 100
    smartnet-amirnote backup
    smartnet-amirnote remove

`remove` deletes the container and managed Nginx/DNS route only. Data, SQLite files and backups are preserved. Never delete the app directory as part of normal removal.

Bootstrap module 10 is opt-in because it may pull a private GHCR image: set `AMIRNOTE_AUTO_INSTALL=1` to enable it. Normal Bootstrap runs skip the image pull and only report the explicit installation command.
