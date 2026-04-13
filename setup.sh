#!/usr/bin/env bash
#
# ntfy-monitoring-stack — Setup Wizard
#
# Usage:
#   Interactive:  ./setup.sh
#   Automated:    ./setup.sh --domain ntfy.example.com --level standard --admin phil
#
set -euo pipefail

VERSION="1.0.0"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

log()  { echo -e "${GREEN}  ✓${NC} $*"; }
warn() { echo -e "${YELLOW}  ⚠${NC} $*"; }
err()  { echo -e "${RED}  ✗${NC} $*" >&2; }
step() { echo -e "\n${CYAN}${BOLD}$*${NC}"; }

# Parse CLI args (C2: --password removed — never pass secrets via CLI, visible in ps)
DOMAIN="" LEVEL="" ADMIN_USER=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --domain) DOMAIN="$2"; shift 2 ;;
    --level) LEVEL="$2"; shift 2 ;;
    --admin) ADMIN_USER="$2"; shift 2 ;;
    --help|-h) echo "Usage: ./setup.sh [--domain DOMAIN] [--level minimal|standard|full] [--admin USER]"; exit 0 ;;
    *) err "Unknown option: $1"; exit 1 ;;
  esac
done

# Input validation (C1: prevent injection via domain/username)
validate_domain() {
  [[ "$1" =~ ^[a-zA-Z0-9]([a-zA-Z0-9.-]*[a-zA-Z0-9])?$ ]] || { err "Invalid domain: only letters, numbers, dots, hyphens"; exit 1; }
}
validate_username() {
  [[ "$1" =~ ^[a-zA-Z0-9_-]+$ ]] || { err "Invalid username: only letters, numbers, underscores, hyphens"; exit 1; }
}

echo -e "${BOLD}"
echo "╔══════════════════════════════════════════════╗"
echo "║   ntfy Monitoring Stack v${VERSION}              ║"
echo "║   Self-hosted server alerting in 5 minutes   ║"
echo "╚══════════════════════════════════════════════╝"
echo -e "${NC}"

# --- Pre-checks ---
step "Pre-checks"

if [[ $EUID -ne 0 ]]; then
  err "This script must be run as root (sudo ./setup.sh)"
  exit 1
fi
log "Running as root"

if ! command -v docker &>/dev/null; then
  err "Docker is not installed. Install it first: https://docs.docker.com/engine/install/"
  exit 1
fi
log "Docker $(docker --version | grep -oE '[0-9]+\.[0-9]+\.[0-9]+')"

if ! docker compose version &>/dev/null; then
  err "Docker Compose v2 not found. Install: https://docs.docker.com/compose/install/"
  exit 1
fi
log "Docker Compose $(docker compose version --short)"

# --- Step 1: Domain ---
step "Step 1/6: Domain"

if [[ -z "$DOMAIN" ]]; then
  read -rp "  ntfy domain (e.g. ntfy.example.com): " DOMAIN
fi

if [[ -z "$DOMAIN" ]]; then
  err "Domain is required"
  exit 1
fi
validate_domain "$DOMAIN"
log "Domain: $DOMAIN"

# --- Step 2: ntfy Container ---
step "Step 2/6: Starting ntfy container"

mkdir -p /opt/ntfy/etc /opt/ntfy/cache

TZ=$(timedatectl show -p Timezone --value 2>/dev/null || echo "UTC")

cat > /opt/ntfy/etc/server.yml <<YAML
base-url: "https://${DOMAIN}"
listen-http: ":80"
behind-proxy: true
cache-file: "/var/lib/ntfy/cache.db"
cache-duration: "24h"
auth-file: "/var/lib/ntfy/user.db"
auth-default-access: "deny-all"
upstream-base-url: "https://ntfy.sh"
enable-signup: false
enable-login: true
enable-reservations: false
visitor-request-limit-burst: 60
visitor-message-daily-limit: 1000
YAML

cat > /opt/ntfy/docker-compose.yml <<COMPOSE
services:
  ntfy:
    image: binwiederhier/ntfy:v2.21.0
    container_name: ntfy
    command: serve
    restart: unless-stopped
    environment:
      - TZ=${TZ}
    volumes:
      - ./etc/server.yml:/etc/ntfy/server.yml:ro
      - ./cache:/var/lib/ntfy
    ports:
      - "127.0.0.1:8090:80"
    healthcheck:
      test: ["CMD-SHELL", "wget -q --tries=1 -O- http://localhost/v1/health || exit 1"]
      interval: 60s
      timeout: 10s
      retries: 3
      start_period: 30s
COMPOSE

cd /opt/ntfy && docker compose up -d 2>&1 | tail -3
sleep 5

if curl -sf http://127.0.0.1:8090/v1/health > /dev/null; then
  log "ntfy container running and healthy"
else
  err "ntfy container failed to start. Check: docker logs ntfy"
  exit 1
fi

# --- Step 3: Users ---
step "Step 3/6: Creating users"

if [[ -z "$ADMIN_USER" ]]; then
  read -rp "  Admin username: " ADMIN_USER
fi

validate_username "$ADMIN_USER"

read -rsp "  Admin password: " ADMIN_PW
echo

docker exec -i ntfy ntfy user add --role=admin "$ADMIN_USER" <<< "$ADMIN_PW
$ADMIN_PW" 2>&1 | tail -1
log "Admin user '$ADMIN_USER' created"

BOT_PW=$(openssl rand -base64 24 | tr -d '/+=')
docker exec -i ntfy ntfy user add server-bot <<< "$BOT_PW
$BOT_PW" 2>&1 | tail -1
docker exec ntfy ntfy access server-bot 'server-*' write-only 2>&1 | tail -1
log "Bot user 'server-bot' created (write-only on server-*)"

# --- Step 4: Alert Level ---
step "Step 4/6: Alert level"

if [[ -z "$LEVEL" ]]; then
  echo "  [A] Minimal    — server health + backup (5 scripts)"
  echo "  [B] Standard   — + security + docker + web (15 scripts)"
  echo "  [C] Full       — + analytics + business + ops (29 scripts)"
  echo
  read -rp "  Choose [A/B/C]: " LEVEL
fi
LEVEL="${LEVEL^^}"
[[ "$LEVEL" == "MINIMAL" ]] && LEVEL="A"
[[ "$LEVEL" == "STANDARD" ]] && LEVEL="B"
[[ "$LEVEL" == "FULL" ]] && LEVEL="C"

case "$LEVEL" in
  A) scripts=(resource-monitor disk-monitor event-monitor daily-health dead-man-switch) ;;
  B) scripts=(resource-monitor disk-monitor event-monitor daily-health dead-man-switch
              ssh-login-notify ssh-daily-digest authkeys-watch
              f2b-spike-monitor nginx-error-monitor dns-watch
              port-audit apt-post-hook systemd-notify) ;;
  C) scripts=(resource-monitor disk-monitor event-monitor daily-health dead-man-switch
              ssh-login-notify ssh-daily-digest authkeys-watch
              f2b-spike-monitor nginx-error-monitor dns-watch
              port-audit apt-post-hook systemd-notify
              feierabend-summary weekly-digest weekend-mode
              first-visitor domain-expiry image-update-check
              cron-wrapper restore-drill lighthouse-monthly
              umami-daily umami-alerts umami-referrer
              conversion-funnel kimai-weekly) ;;
  *) err "Invalid level: $LEVEL"; exit 1 ;;
esac
log "Level $LEVEL selected (${#scripts[@]} scripts)"

# --- Step 5: Install ---
step "Step 5/6: Installing"

mkdir -p /opt/alerts/lib /var/lib/host-alerts

cp "$SCRIPT_DIR/alerts/lib/notify.sh" /opt/alerts/lib/
chmod +x /opt/alerts/lib/notify.sh

installed=0
for s in "${scripts[@]}"; do
  if [[ -f "$SCRIPT_DIR/alerts/${s}.sh" ]]; then
    cp "$SCRIPT_DIR/alerts/${s}.sh" /opt/alerts/
    chmod +x "/opt/alerts/${s}.sh"
    installed=$((installed + 1))
  else
    warn "Script not found: ${s}.sh (skipped)"
  fi
done
log "$installed scripts installed to /opt/alerts/"

# Credentials
FALLBACK_TOPIC="alert-$(openssl rand -hex 12)"

(umask 077 && cat > /etc/ntfy.env <<ENV
NTFY_URL=https://${DOMAIN}
NTFY_USER=server-bot
NTFY_PASSWORD=${BOT_PW}
NTFY_TOPIC_CRITICAL=server-critical
NTFY_TOPIC_WARNING=server-warning
NTFY_TOPIC_INFO=server-info
NTFY_FALLBACK_URL=https://ntfy.sh
NTFY_FALLBACK_TOPIC=${FALLBACK_TOPIC}
ENV
)
log "/etc/ntfy.env created (mode 600, root only)"

# Cron
cp "$SCRIPT_DIR/cron/host-alerts" /etc/cron.d/host-alerts 2>/dev/null || warn "Cron template not found"
log "Cron jobs registered"

# Logrotate (M6)
cat > /etc/logrotate.d/host-alerts <<'LOGROTATE'
/var/log/host-alerts.log {
    weekly
    rotate 4
    compress
    missingok
    notifempty
}
LOGROTATE
log "Logrotate configured"

# SSH whitelist
if [[ ! -f /etc/ssh-ip-whitelist ]]; then
  echo "# Known IPs — one per line. Logins from other IPs trigger alerts." > /etc/ssh-ip-whitelist
  chmod 600 /etc/ssh-ip-whitelist
  log "/etc/ssh-ip-whitelist created (empty — add your IPs)"
fi

# --- Step 6: Test ---
step "Step 6/6: Test notification"

source /opt/alerts/lib/notify.sh
if notify info "Setup complete" \
  "ntfy-monitoring-stack v${VERSION} is live on $(hostname)."$'\n'"Level: $LEVEL (${#scripts[@]} scripts)"$'\n'"Domain: ${DOMAIN}" \
  "white_check_mark,rocket" 2>/dev/null; then
  log "Test notification sent!"
else
  warn "Could not send test notification (ntfy may need TLS setup first)"
fi

# --- Done ---
echo
echo -e "${BOLD}"
echo "╔══════════════════════════════════════════════╗"
echo "║             Setup complete!                  ║"
echo "╠══════════════════════════════════════════════╣"
echo "║                                              ║"
echo "║  ntfy:     https://${DOMAIN}"
echo "║  Admin:    ${ADMIN_USER}"
echo "║  Bot:      server-bot"
echo "║  Level:    ${LEVEL} (${#scripts[@]} scripts)"
echo "║  Fallback: ntfy.sh/${FALLBACK_TOPIC}"
echo "║                                              ║"
echo "║  Next steps:                                 ║"
echo "║  1. Set up TLS (certbot --nginx -d $DOMAIN)  ║"
echo "║  2. Install ntfy app on your phone           ║"
echo "║  3. Subscribe to server-critical/warning/info ║"
echo "║                                              ║"
echo "╚══════════════════════════════════════════════╝"
echo -e "${NC}"

echo -e "${YELLOW}CREDENTIALS:${NC}"
echo "  Admin password:  (what you entered)"
echo "  Bot password:    saved to /etc/ntfy.env (chmod 600, root only)"
echo "  Fallback topic:  saved to /etc/ntfy.env"
echo
echo "  To view: sudo cat /etc/ntfy.env"
echo
