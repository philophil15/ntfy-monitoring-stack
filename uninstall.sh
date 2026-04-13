#!/usr/bin/env bash
#
# ntfy-monitoring-stack — Uninstall
#
# Removes all alert scripts, cron jobs, and state files.
# Optionally removes ntfy container and data.
#
set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BOLD='\033[1m'
NC='\033[0m'

echo -e "${BOLD}ntfy-monitoring-stack — Uninstall${NC}"
echo

if [[ $EUID -ne 0 ]]; then
  echo -e "${RED}Run as root: sudo ./uninstall.sh${NC}"
  exit 1
fi

read -rp "Remove alert scripts + cron jobs? [y/N] " confirm
if [[ "$confirm" =~ ^[Yy] ]]; then
  rm -rf /opt/alerts/
  rm -f /etc/cron.d/host-alerts
  rm -rf /var/lib/host-alerts/
  rm -f /etc/ntfy.env
  rm -f /etc/ssh-ip-whitelist
  rm -f /etc/logrotate.d/host-alerts
  echo -e "${GREEN}  ✓ Alert scripts, cron jobs, state files removed${NC}"
fi

read -rp "Remove ntfy container + data? [y/N] " confirm2
if [[ "$confirm2" =~ ^[Yy] ]]; then
  if [[ -f /opt/ntfy/docker-compose.yml ]]; then
    cd /opt/ntfy && docker compose down -v 2>/dev/null || true
  fi
  rm -rf /opt/ntfy/
  echo -e "${GREEN}  ✓ ntfy container and data removed${NC}"
fi

echo
echo -e "${GREEN}Uninstall complete.${NC} Your server is no longer monitored."
echo "The ntfy app on your phone can be uninstalled separately."
