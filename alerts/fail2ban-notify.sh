#!/usr/bin/env bash
#
# /opt/alerts/fail2ban-notify.sh
# Wird von /etc/fail2ban/action.d/ntfy.conf aufgerufen.
# Args: $1 = jail name, $2 = banned IP, $3 = failure count, $4 = bantime
#
# Sendet eine Notification je nach Kontext:
# - sshd bans → critical (SSH ist kritisch)
# - andere jails → warning
# - Spike-Detection: wenn in letzter Stunde >5 bans für einen jail → zusätzlicher critical

set -u
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

jail="${1:-unknown}"
ip="${2:-unknown}"
failures="${3:-?}"
bantime="${4:-?}"

host=$(hostname)

# Geo-Lookup (best effort, 2s timeout)
country="?"
if command -v curl > /dev/null; then
  country=$(curl -sf --max-time 2 "https://ipinfo.io/${ip}/country" 2>/dev/null || echo "?")
  country="${country//$'\n'/}"
  [[ -z "$country" ]] && country="?"
fi

# State file — tracks (timestamp, jail, ip) tuples for spike detection + IP-Dedup
SPIKE_DIR="/var/lib/host-alerts"
SPIKE_FILE="$SPIKE_DIR/f2b-spike"
mkdir -p "$SPIKE_DIR"
touch "$SPIKE_FILE"

now=$(date +%s)
cutoff=$((now - 3600))       # 1h spike window
dedup_cutoff=$((now - 7200)) # 2h dedup window für gleiche IP

# Alte Einträge entfernen
awk -F'|' -v c="$dedup_cutoff" '$1 >= c' "$SPIKE_FILE" > "${SPIKE_FILE}.new" 2>/dev/null || true
mv "${SPIKE_FILE}.new" "$SPIKE_FILE"

# Dedup-Check: diese IP schon kürzlich gesehen? Dann stumm schalten.
if awk -F'|' -v j="$jail" -v i="$ip" '$2==j && $3==i {found=1} END{exit !found}' "$SPIKE_FILE"; then
  # Bereits gemeldet — nicht nochmal alarmieren, auch nicht counten
  exit 0
fi

# Neu-Eintrag hinzufügen
echo "${now}|${jail}|${ip}" >> "$SPIKE_FILE"

# Spike-Counter: unique IPs für diesen jail in der letzten Stunde
count_last_hour=$(awk -F'|' -v j="$jail" -v c="$cutoff" '$1 >= c && $2 == j' "$SPIKE_FILE" | wc -l)

# Cap individual ban alerts bei 3/Stunde/jail — danach übernimmt Spike-Alert
MAX_INDIVIDUAL_ALERTS=3
if [[ "$count_last_hour" -gt "$MAX_INDIVIDUAL_ALERTS" ]]; then
  # Dieser Ban wird nicht als individueller Alert gesendet — nur ggf. als Spike
  SKIP_INDIVIDUAL=1
else
  SKIP_INDIVIDUAL=0
fi

# Priority bestimmen
case "$jail" in
  sshd) priority=critical; emoji="rotating_light,closed_lock_with_key" ;;
  *)    priority=warning;  emoji="warning,closed_lock_with_key" ;;
esac

msg="Host: $host"$'\n'"Jail: $jail"$'\n'"IP: $ip ($country)"$'\n'"Failures: $failures"$'\n'"Bantime: $bantime"$'\n'"Bans last 1h: $count_last_hour"

if [[ "$SKIP_INDIVIDUAL" -eq 0 ]]; then
  notify "$priority" "fail2ban: $jail ban $ip" "$msg" "$emoji" 2>/dev/null || true
fi

# Spike-Alarm zusätzlich, aber mit eigenem Cooldown (1x pro jail pro Stunde)
SPIKE_LAST_FILE="$SPIKE_DIR/f2b-spike-last"
touch "$SPIKE_LAST_FILE"
spike_last=$(grep -F "${jail}|" "$SPIKE_LAST_FILE" 2>/dev/null | tail -1 | awk -F'|' '{print $2}')
spike_elapsed=$((now - ${spike_last:-0}))

if [[ "$count_last_hour" -ge 5 && "$spike_elapsed" -ge 3600 ]]; then
  notify critical "fail2ban SPIKE: $jail" \
    "Host: $host"$'\n'"$count_last_hour unique IPs in letzter Stunde für jail $jail"$'\n'"Mögl. Brute-Force-Welle — kurz anschauen!" \
    "rotating_light,warning" 2>/dev/null || true
  # Update spike-last
  grep -vF "${jail}|" "$SPIKE_LAST_FILE" > "${SPIKE_LAST_FILE}.new" 2>/dev/null || true
  echo "${jail}|${now}" >> "${SPIKE_LAST_FILE}.new"
  mv "${SPIKE_LAST_FILE}.new" "$SPIKE_LAST_FILE"
fi
