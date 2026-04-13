#!/usr/bin/env bash
#
# /opt/alerts/f2b-spike-monitor.sh
# Cron alle 5 Min — prüft ob fail2ban in der letzten Stunde ungewöhnlich
# viele Bans hatte. Nur bei echtem Angriff (>50 Bans/h) → Critical-Push.
#
# Einzelne Bans werden NICHT gepusht — die erscheinen nur im
# Daily-Health Digest und SSH-Digest.

set -uo pipefail
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

STATE_DIR="/var/lib/host-alerts"
COOLDOWN_FILE="$STATE_DIR/f2b-spike-cooldown"
mkdir -p "$STATE_DIR"
touch "$COOLDOWN_FILE"

SPIKE_THRESHOLD=50
COOLDOWN_SECONDS=3600  # 1h cooldown nach einem Spike-Alert

host=$(hostname)
now=$(date +%s)

# Cooldown check
last=$(grep -F "f2b-spike|" "$COOLDOWN_FILE" 2>/dev/null | tail -1 | awk -F'|' '{print $2}' || true)
if [[ -n "$last" && $((now - last)) -lt "$COOLDOWN_SECONDS" ]]; then
  exit 0
fi

# Bans der letzten Stunde zählen
one_hour_ago=$(date -d '1 hour ago' '+%Y-%m-%d %H:%M:%S' 2>/dev/null)
ban_count=$(awk -v cutoff="$one_hour_ago" '$0 >= cutoff && /\] Ban / {count++} END {print count+0}' /var/log/fail2ban.log 2>/dev/null)

if [[ "$ban_count" -ge "$SPIKE_THRESHOLD" ]]; then
  # Top Jails
  top_jails=$(awk -v cutoff="$one_hour_ago" '$0 >= cutoff && /\] Ban / {
    match($0, /\[([a-z-]+)\]/, a); print a[1]
  }' /var/log/fail2ban.log 2>/dev/null | sort | uniq -c | sort -rn | head -5)

  notify critical "fail2ban SPIKE: $ban_count Bans/Stunde" \
    "Host: $host"$'\n'"$ban_count Bans in der letzten Stunde (Threshold: $SPIKE_THRESHOLD)"$'\n'"Möglicher Brute-Force-Angriff!"$'\n\n'"Top Jails:"$'\n'"$top_jails" \
    "rotating_light,shield" 2>/dev/null || true

  # Cooldown setzen
  grep -vF "f2b-spike|" "$COOLDOWN_FILE" > "${COOLDOWN_FILE}.new" 2>/dev/null || true
  echo "f2b-spike|${now}" >> "${COOLDOWN_FILE}.new"
  mv "${COOLDOWN_FILE}.new" "$COOLDOWN_FILE"
fi
