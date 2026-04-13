#!/usr/bin/env bash
#
# /opt/alerts/port-audit.sh
# Cron 1x täglich — alarmiert wenn ein Container 0.0.0.0-Port-Bindings hat,
# die NICHT auf einer Whitelist stehen (rustdesk braucht das absichtlich).
#
# Anti-Spam: nur alarmieren wenn sich die Liste seit dem letzten Lauf geändert hat.

set -euo pipefail
source /opt/alerts/lib/notify.sh

STATE_DIR="/var/lib/host-alerts"
STATE_FILE="$STATE_DIR/port-audit-state"
mkdir -p "$STATE_DIR"
touch "$STATE_FILE"

# Container, deren 0.0.0.0-Bindings legitim sind (regex match)
WHITELIST_REGEX='(rustdesk)'

host=$(hostname)

# Sammle alle Container mit 0.0.0.0 Bindings
current=$(docker ps --format '{{.Names}}|{{.Ports}}' \
  | grep -E '0\.0\.0\.0:[0-9]+' \
  | awk -F'|' '{print $1"|"$2}' \
  | grep -vE "^${WHITELIST_REGEX}[|]" \
  | sort)

# Vergleich mit letztem State
prev=$(cat "$STATE_FILE" 2>/dev/null || true)

if [[ "$current" != "$prev" ]]; then
  if [[ -z "$current" ]]; then
    notify info "Port audit: alles sauber" \
      "Host: $host"$'\n'"Keine 0.0.0.0 Bindings (außer Whitelist: rustdesk)" \
      "white_check_mark,lock"
  else
    msg="Host: $host"$'\n'"Container mit 0.0.0.0 Bindings (sollten 127.0.0.1 sein):"$'\n'"$current"$'\n'"UFW blockt sie aktuell, aber Defense-in-Depth = compose-files fixen"
    notify warning "Port audit: $(echo "$current" | wc -l) Container exposed" \
      "$msg" \
      "warning,lock"
  fi
  printf '%s' "$current" > "${STATE_FILE}.new" && mv "${STATE_FILE}.new" "$STATE_FILE"
fi
