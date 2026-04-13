#!/usr/bin/env bash
exec 9>/var/lib/host-alerts/nginx-error-monitor.lock
flock -n 9 || exit 0
#
# /opt/alerts/nginx-error-monitor.sh
# Cron alle 5 Minuten — zählt 5xx-Responses der letzten 10 Minuten im nginx access.log
# und alarmiert bei Schwellenüberschreitung.
#
# Thresholds:
#   warning:  ≥ 10 × 5xx in 10 Min
#   critical: ≥ 50 × 5xx in 10 Min
#
# Anti-Spam: 30 Min Cooldown pro Schwellenstufe (kein Spam bei Dauer-Problemen).
#
# Ignoriert wird: 499 (Client Cancelled), 502 während bekannter Maintenance-Windows (keins konfiguriert).

set -euo pipefail
source /opt/alerts/lib/notify.sh

STATE_DIR="/var/lib/host-alerts"
COOLDOWN_FILE="$STATE_DIR/nginx-error-cooldown"
mkdir -p "$STATE_DIR"
touch "$COOLDOWN_FILE"

WARN_THRESHOLD=10
CRIT_THRESHOLD=50
WINDOW_MINUTES=10
COOLDOWN_SECONDS=1800  # 30 min

LOG="/var/log/nginx/access.log"
[[ -f "$LOG" ]] || exit 0

now=$(date +%s)
window_start_epoch=$((now - WINDOW_MINUTES * 60))
host=$(hostname)

# Parse "[10/Apr/2026:22:42:40 +0000]" → epoch
awk_script='
function ts_to_epoch(ts,   day, mon_name, year, hms, mon_map, h, m, s, cmd, epoch) {
  split(ts, a, "[:/ ]")
  mon_map = "Jan=01 Feb=02 Mar=03 Apr=04 May=05 Jun=06 Jul=07 Aug=08 Sep=09 Oct=10 Nov=11 Dec=12"
  mon_count = split(mon_map, mm, " ")
  for (i=1; i<=mon_count; i++) {
    split(mm[i], kv, "=")
    if (kv[1] == a[2]) { mon = kv[2]; break }
  }
  cmd = "date -d \"" a[3] "-" mon "-" a[1] " " a[4] ":" a[5] ":" a[6] "\" +%s 2>/dev/null"
  cmd | getline epoch
  close(cmd)
  return epoch + 0
}
BEGIN { count_5xx = 0; sample = "" }
{
  # Extract status code (field 9 in combined log format)
  if (match($0, /\[[^]]+\]/)) {
    ts = substr($0, RSTART+1, RLENGTH-2)
  } else { next }
  # Only parse recent entries for efficiency: check if date portion looks newer
  # Fast-path: skip if line is not within window (rough)
  status = $9
  if (status ~ /^5[0-9][0-9]$/) {
    epoch = ts_to_epoch(ts)
    if (epoch >= window_start) {
      count_5xx++
      if (count_5xx <= 5) {
        # Extract path (field 7 quoted) and host
        match($0, /"[A-Z]+ [^"]+ HTTP/)
        path = substr($0, RSTART+1, RLENGTH-6)
        sample = sample status " " path "\n"
      }
    }
  }
}
END {
  print count_5xx
  print sample
}
'

# Only tail the last ~2000 lines for speed (10 min of traffic at moderate volume)
result=$(tail -n 2000 "$LOG" | awk -v window_start="$window_start_epoch" "$awk_script")
count=$(echo "$result" | head -1)
samples=$(echo "$result" | tail -n +2 | head -5)

# Decide threshold + cooldown
level=""
if [[ "$count" -ge "$CRIT_THRESHOLD" ]]; then
  level="critical"
elif [[ "$count" -ge "$WARN_THRESHOLD" ]]; then
  level="warning"
fi

[[ -z "$level" ]] && exit 0

# Cooldown check — || true weil grep bei empty file exit 1 gibt (pipefail)
cd_key="5xx:${level}"
last=$(grep -F "${cd_key}|" "$COOLDOWN_FILE" 2>/dev/null | tail -1 | awk -F'|' '{print $2}' || true)
if [[ -n "$last" ]]; then
  elapsed=$((now - last))
  if [[ "$elapsed" -lt "$COOLDOWN_SECONDS" ]]; then
    exit 0
  fi
fi

# Alert
msg="Host: $host"$'\n'"${count}× 5xx in letzten ${WINDOW_MINUTES} Min"$'\n'"Threshold: $([[ "$level" == "critical" ]] && echo "$CRIT_THRESHOLD" || echo "$WARN_THRESHOLD")"
if [[ -n "$samples" ]]; then
  msg+=$'\n'"Samples:"$'\n'"$samples"
fi

notify "$level" "nginx 5xx spike: $count errors" "$msg" "warning,globe_with_meridians" 2>/dev/null || true

# Update cooldown
grep -vF "${cd_key}|" "$COOLDOWN_FILE" > "${COOLDOWN_FILE}.new" 2>/dev/null || true
echo "${cd_key}|${now}" >> "${COOLDOWN_FILE}.new"
mv "${COOLDOWN_FILE}.new" "$COOLDOWN_FILE"
