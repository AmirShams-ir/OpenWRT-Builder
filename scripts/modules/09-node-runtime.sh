#!/bin/sh
# Smart-Net Module 09: Node.js Docker runtime manager for linux/386 images.
set -eu
REPORT="\${SMARTNET_REPORT_FILE:-/root/smartnet-bootstrap-report.txt}"
LOG="\${SMARTNET_LOG_FILE:-/var/log/smartnet-bootstrap.log}"
BASE="/home/smartnet/webhosting"
MIN_FREE_MB="\${SMARTNET_NODE_MIN_FREE_MB:-1024}"
log() { printf '%s\n' "[09-node-runtime] $*"; printf '%s\n' "[09-node-runtime] $*" >> "$LOG" 2>/dev/null || true; }
report() { printf '%s\n' "$*" >> "$REPORT" 2>/dev/null || true; }
fail() { log "ERROR: $*"; report "09-node-runtime: FAILED - $*"; exit 1; }
[ "$(id -u)" -eq 0 ] || fail "must run as root"
command -v docker >/dev/null 2>&1 || fail "Docker missing; run Module 07"
docker info >/dev/null 2>&1 || fail "Docker daemon not ready"
[ -r /etc/openwrt_release ] || fail "not an OpenWrt system"
[ -d "$BASE/apps" ] || fail "Module 08 WebHosting is not initialized"
MOUNT="$(awk '$2=="/home/smartnet" {print $3; exit}' /proc/mounts)"
[ "$MOUNT" = ext4 ] || fail "/home/smartnet must be mounted ext4"
FREE_KB="$(df -Pk /home/smartnet | awk 'NR==2 {print $4}')"
[ "$((FREE_KB / 1024))" -ge "$MIN_FREE_MB" ] || fail "need at least $MIN_FREE_MB MiB free"
RUNTIME="$BASE/runtime"
mkdir -p "$RUNTIME/images" "$RUNTIME/cache" "$RUNTIME/logs"
chmod 0755 "$RUNTIME" "$RUNTIME/images" "$RUNTIME/logs"
[ "$(df -P "$RUNTIME" | awk 'NR==2 {print $NF}')" = /home/smartnet ] || fail "runtime is not on persistent mount"
REPO_FILES="\${SMARTNET_ROOT_DIR:-/root/OpenWRT-Builder}/files"
SRC="$REPO_FILES/usr/sbin/smartnet-node"
if [ -f "$SRC" ]; then cp "$SRC" /usr/sbin/smartnet-node || fail "could not install CLI"; chmod 0755 /usr/sbin/smartnet-node
elif [ ! -x /usr/sbin/smartnet-node ]; then fail "CLI asset unavailable: $SRC"
fi
sh -n /usr/sbin/smartnet-node || fail "CLI shell syntax invalid"
ARCH="$(docker info --format '{{.Architecture}}' 2>/dev/null || echo unknown)"
VERSION="$(docker version --format '{{.Server.Version}}' 2>/dev/null || echo unknown)"
RAM_KB="$(awk '/MemTotal:/ {print $2; exit}' /proc/meminfo 2>/dev/null || echo 0)"
report "09-node-runtime: manager installed; Docker=$VERSION; daemon-arch=$ARCH; RAM=$((RAM_KB / 1024))MiB"
report "09-node-runtime: use preloaded linux/386 Node image only; smartnet-node image-check <image> verifies architecture and node --version"
report "09-node-runtime: CLI commands: run <slug> <image> <port>, status, logs, stop, remove, exec"
log "Node runtime manager installed; no image was pulled or executed."
