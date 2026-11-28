#!/bin/sh
# Smart-Net Module 09: managed Alpine/Node.js 24 runtime for linux/386.
# Installation is intentionally non-destructive: it does not pull or build images.
set -eu

REPORT="\${SMARTNET_REPORT_FILE:-/root/smartnet-bootstrap-report.txt}"
LOG="\${SMARTNET_LOG_FILE:-/var/log/smartnet-bootstrap.log}"
BASE="/home/smartnet/webhosting"
MIN_FREE_MB="\${SMARTNET_NODE_MIN_FREE_MB:-1024}"
ROOT_DIR="\${SMARTNET_ROOT_DIR:-/root/OpenWRT-Builder}"
REPO_FILES="$ROOT_DIR/files"

log() {
  printf '%s\n' "[09-node-runtime] $*"
  printf '%s\n' "[09-node-runtime] $*" >> "$LOG" 2>/dev/null || true
}
report() { printf '%s\n' "$*" >> "$REPORT" 2>/dev/null || true; }
fail() {
  log "ERROR: $*"
  report "09-node-runtime: FAILED - $*"
  exit 1
}
copy_install() {
  cp "$1" "$2" || return 1
  chmod "$3" "$2" || return 1
}

[ "$(id -u)" -eq 0 ] || fail "must run as root"
command -v docker >/dev/null 2>&1 || fail "Docker missing; run Module 07"
docker info >/dev/null 2>&1 || fail "Docker daemon not ready"
[ -r /etc/openwrt_release ] || fail "not an OpenWrt system"
[ -d "$BASE/apps" ] || fail "Module 08 WebHosting is not initialized"

MOUNT="$(awk '$2=="/home/smartnet" {print $3; exit}' /proc/mounts)"
[ "$MOUNT" = ext4 ] || fail "/home/smartnet must be mounted ext4"
FREE_KB="$(df -Pk /home/smartnet | awk 'NR==2 {print $4}')"
[ "$((FREE_KB / 1024))" -ge "$MIN_FREE_MB" ] || fail "need at least $MIN_FREE_MB MiB free"

ARCH="$(docker info --format '{{.Architecture}}' 2>/dev/null || echo unknown)"
case "$ARCH" in i686|i386|386) ;; *) fail "Docker daemon architecture '$ARCH' is not supported; expected 32-bit x86" ;; esac
VERSION="$(docker version --format '{{.Server.Version}}' 2>/dev/null || echo unknown)"
RAM_KB="$(awk '/MemTotal:/ {print $2; exit}' /proc/meminfo 2>/dev/null || echo 0)"

RUNTIME="$BASE/runtime"
CONTEXT="$RUNTIME/build-context"
mkdir -p "$RUNTIME/images" "$RUNTIME/cache" "$RUNTIME/logs" "$CONTEXT"
chmod 0755 "$RUNTIME" "$RUNTIME/images" "$RUNTIME/logs" "$CONTEXT"
[ "$(df -P "$RUNTIME" | awk 'NR==2 {print $NF}')" = /home/smartnet ] || fail "runtime is not on persistent /home/smartnet"

DOCKERFILE="$REPO_FILES/docker/node-runtime/Dockerfile"
[ -f "$DOCKERFILE" ] || fail "Dockerfile asset missing: $DOCKERFILE"
copy_install "$DOCKERFILE" "$CONTEXT/Dockerfile" 0644 || fail "could not install Node runtime Dockerfile"

CLI_SRC="$REPO_FILES/usr/sbin/smartnet-node"
[ -f "$CLI_SRC" ] || fail "Node runtime CLI asset missing: $CLI_SRC"
copy_install "$CLI_SRC" /usr/sbin/smartnet-node 0755 || fail "could not install Node runtime CLI"
sh -n /usr/sbin/smartnet-node || fail "Node runtime CLI shell syntax invalid"

report "09-node-runtime: manager installed; Docker=$VERSION; daemon-arch=$ARCH; RAM=$((RAM_KB / 1024))MiB"
report "09-node-runtime: image base Alpine 3.23; pinned Node.js 24.22.3-r0; npm 11.11.0-r0; target linux/386"
report "09-node-runtime: build explicitly with: smartnet-node build [image-tag]"
report "09-node-runtime: app workflow: smartnet-webhosting create <slug>; smartnet-node app-init <slug>; smartnet-node run <slug> smartnet-node:24-alpine 3000"
report "09-node-runtime: installation did not pull, build, or start any container"
log "Node runtime manager installed; build is opt-in."
