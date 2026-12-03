#!/bin/sh
# Smart-Net Module 10: AmirNote local GHCR deployment for linux/386.
# Keeps AmirNote data on /home/smartnet and exposes it through Nginx :8080.
set -eu

REPORT="${SMARTNET_REPORT_FILE:-/root/smartnet-bootstrap-report.txt}"
LOG="${SMARTNET_LOG_FILE:-/var/log/smartnet-bootstrap.log}"
ROOT_DIR="${SMARTNET_ROOT_DIR:-/root/OpenWRT-Builder}"
IMAGE="${AMIRNOTE_IMAGE:-ghcr.io/amirshams-ir/amirnote:local}"
APP="amirnote"
BASE="/home/smartnet/webhosting/apps/$APP"
CONF="/etc/nginx/conf.d/amirnote.conf"
DOMAIN="${AMIRNOTE_DOMAIN:-amirnote.lan}"
LAN_IP="${AMIRNOTE_LAN_IP:-}"
CONTAINER="amirnote"
PORT="${AMIRNOTE_PORT:-3100}"
MEMORY="${AMIRNOTE_MEMORY_LIMIT:-384m}"
CPU="${AMIRNOTE_CPU_LIMIT:-1.0}"
PIDS="${AMIRNOTE_PIDS_LIMIT:-128}"
NGINX_PORT=8080
BACKUP_DIR="/home/smartnet/webhosting/apps/$APP/db/backups"

log() { printf '%s\n' "[10-amirnote] $*"; printf '%s\n' "[10-amirnote] $*" >> "$LOG" 2>/dev/null || true; }
report() { printf '%s\n' "$*" >> "$REPORT" 2>/dev/null || true; }
fail() { log "ERROR: $*"; report "10-amirnote: FAILED - $*"; exit 1; }
valid_image() { printf '%s' "$1" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9._/:@-]*$'; }

[ "$(id -u)" -eq 0 ] || fail "must run as root"
[ -r /etc/openwrt_release ] || fail "not an OpenWrt system"
command -v docker >/dev/null 2>&1 || fail "Docker missing; run Module 07"
docker info >/dev/null 2>&1 || fail "Docker daemon is not ready"
[ -d /home/smartnet/webhosting/apps ] || fail "Module 08 WebHosting is not initialized"
[ -x /etc/init.d/nginx ] || fail "Nginx init service missing; run Module 08"
command -v nginx >/dev/null 2>&1 || fail "Nginx is unavailable"
command -v curl >/dev/null 2>&1 || fail "curl is required for health checks"
command -v uci >/dev/null 2>&1 || fail "uci is unavailable"
command -v chown >/dev/null 2>&1 || fail "chown is unavailable"
valid_image "$IMAGE" || fail "invalid image reference: $IMAGE"

MOUNT="$(awk '$2=="/home/smartnet" {print $3; exit}' /proc/mounts)"
[ "$MOUNT" = ext4 ] || fail "/home/smartnet must be mounted ext4"
FREE_KB="$(df -Pk /home/smartnet | awk 'NR==2 {print $4}')"
[ "$((FREE_KB / 1024))" -ge "${AMIRNOTE_MIN_FREE_MB:-512}" ] || fail "insufficient persistent free space"

ARCH="$(docker info --format '{{.Architecture}}' 2>/dev/null || echo unknown)"
case "$ARCH" in i386|i686|386) ;; *) fail "Docker architecture $ARCH is not linux/386" ;; esac

if [ -z "$LAN_IP" ]; then
  LAN_IP="$(uci -q get network.lan.ipaddr 2>/dev/null || true)"
fi
[ -n "$LAN_IP" ] || fail "could not detect LAN IP; set AMIRNOTE_LAN_IP"

mkdir -p "$BASE/data" "$BASE/db/backups" "$BASE/logs" "$BASE/config" "$BACKUP_DIR" /etc/nginx/conf.d
chmod 0750 "$BASE"
chown -R 10001:10001 "$BASE/data" "$BASE/db" "$BASE/logs"
chmod 0750 "$BASE/data" "$BASE/db" "$BASE/db/backups" "$BASE/logs"

# Preserve application data; only write metadata if absent.
if [ ! -f "$BASE/config/app.json" ]; then
  mkdir -p "$BASE/config"
  printf '{"name":"amirnote","type":"local-docker","enabled":true}\n' > "$BASE/config/app.json"
  chmod 0700 "$BASE/config"
fi

# If container already exists, do not replace it; just verify its runtime.
if docker container inspect "$CONTAINER" >/dev/null 2>&1; then
  RUNNING="$(docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null || echo false)"
  [ "$RUNNING" = true ] || docker start "$CONTAINER" >/dev/null || fail "could not start existing AmirNote container"
else
  docker pull --platform linux/386 "$IMAGE" || fail "image pull failed; check GHCR access and package permissions"
  OS="$(docker image inspect --format '{{.Os}}' "$IMAGE" 2>/dev/null || true)"
  IMAGE_ARCH="$(docker image inspect --format '{{.Architecture}}' "$IMAGE" 2>/dev/null || true)"
  [ "$OS" = linux ] && [ "$IMAGE_ARCH" = 386 ] || fail "image architecture is $OS/$IMAGE_ARCH; expected linux/386"

  docker run -d \
    --name "$CONTAINER" \
    --platform linux/386 \
    --restart unless-stopped \
    --memory "$MEMORY" --cpus "$CPU" --pids-limit "$PIDS" \
    --read-only \
    --tmpfs /tmp:rw,noexec,nosuid,size=32m \
    --cap-drop ALL \
    --security-opt no-new-privileges \
    --publish "127.0.0.1:$PORT:3000" \
    --mount "type=bind,src=$BASE/data,dst=/app/data" \
    --mount "type=bind,src=$BASE/db,dst=/app/db" \
    --mount "type=bind,src=$BASE/logs,dst=/app/logs" \
    --env AMIRNOTE_DATA_DIR=/app/data \
    --env AMIRNOTE_BACKUP_DIR=/app/db/backups \
    --env AMIRNOTE_LOG_DIR=/app/logs \
    "$IMAGE" >/dev/null || fail "could not create/start AmirNote container"
fi

# Ensure a running container only listens on loopback.
RUNNING="$(docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null || echo false)"
[ "$RUNNING" = true ] || fail "AmirNote container is not running"
RUNNING="$(docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null || echo false)"
[ "$RUNNING" = true ] || fail "AmirNote container is not running"
HOST_BIND="$(docker inspect -f '{{(index (index .HostConfig.PortBindings "3000/tcp") 0).HostIp}}' "$CONTAINER" 2>/dev/null || true)"
[ "$HOST_BIND" = 127.0.0.1 ] || fail "container port 3000 is not loopback-only (found '$HOST_BIND'); refusing to rewrite it automatically"

cat > "$CONF" <<NGINX
server {
    listen $NGINX_PORT;
    listen [::]:$NGINX_PORT;
    server_name $DOMAIN;

    access_log /home/smartnet/webhosting/logs/amirnote-access.log;
    error_log /home/smartnet/webhosting/logs/amirnote-error.log;
    client_max_body_size 8m;

    location / {
        proxy_pass http://127.0.0.1:$PORT;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_connect_timeout 10s;
        proxy_read_timeout 60s;
    }
}
NGINX

nginx -t || fail "Nginx configuration test failed; route not enabled"
 /etc/init.d/nginx reload || fail "Nginx reload failed"

# Register only this local hostname; preserve all existing dnsmasq records.
uci -q del_list dhcp.@dnsmasq[0].address="/$DOMAIN/$LAN_IP" 2>/dev/null || true
uci add_list dhcp.@dnsmasq[0].address="/$DOMAIN/$LAN_IP"
uci commit dhcp
/etc/init.d/dnsmasq reload 2>/dev/null || /etc/init.d/dnsmasq restart || fail "dnsmasq reload failed"

sleep 2
HTTP_CODE="$(curl -sS -o /dev/null -w '%{http_code}' -H "Host: $DOMAIN" "http://127.0.0.1:$NGINX_PORT/" 2>/dev/null || true)"
[ "$HTTP_CODE" = 200 ] || fail "frontend smoke test failed: HTTP ${HTTP_CODE:-no-response}"
HEALTH="$(curl -fsS -H "Host: $DOMAIN" "http://127.0.0.1:$NGINX_PORT/api/health" 2>/dev/null || true)"
printf '%s' "$HEALTH" | grep -q '"status":"ok"' || fail "API health check failed: $HEALTH"

report "10-amirnote: deployed $IMAGE; container=$CONTAINER; platform=linux/386"
report "10-amirnote: URL=http://$DOMAIN:$NGINX_PORT; LAN-IP=$LAN_IP"
report "10-amirnote: persistent data=$BASE/data; database=$BASE/data/amirnote.sqlite; backups=$BACKUP_DIR"
report "10-amirnote: Docker loopback binding=127.0.0.1:$PORT; memory=$MEMORY; CPU=$CPU; PIDs=$PIDS"
log "AmirNote deployment verified: HTTP $HTTP_CODE; API health passed."
