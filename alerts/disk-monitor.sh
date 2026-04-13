#!/usr/bin/env bash
#
# /opt/alerts/disk-monitor.sh
# Cron-Poller — alle 10 Minuten — sendet ntfy-Alerts bei kritischen Disk-Füllständen.
#
# Dedup per Device (nicht per Mount) — mehrere Mounts auf demselben Block-Device
# lösen nur einen Alert aus.
#
# Anti-Spam: alarmiert nur beim Überschreiten einer Schwelle, nicht bei jedem Lauf.
# State wird in /var/lib/host-alerts/disk-state gespeichert (last threshold per device).

set -euo pipefail

source /opt/alerts/lib/notify.sh

STATE_DIR="/var/lib/host-alerts"
STATE_FILE="$STATE_DIR/disk-state"
mkdir -p "$STATE_DIR"
touch "$STATE_FILE"

# Mounts to watch (deduped per device below)
MOUNTS=("/" "/var/lib/docker" "/var/lib/docker/volumes")

# Thresholds
WARN_PCT=80
CRIT_PCT=92

# Read previous state into associative array (keyed by device)
declare -A prev_level
while IFS='|' read -r device level; do
  [[ -n "$device" ]] && prev_level["$device"]="$level"
done < "$STATE_FILE"

# Build new state + decide alerts — dedup per device
declare -A seen_device
new_state=""
host=$(hostname)

for mount in "${MOUNTS[@]}"; do
  [[ -e "$mount" ]] || continue

  # Get device + usage % (without trailing %)
  read -r device pct < <(df -P "$mount" 2>/dev/null | awk 'NR==2 {gsub("%",""); print $1, $5}')
  [[ -z "$device" || -z "$pct" ]] && continue

  # Skip if device already processed via another mount
  [[ -n "${seen_device[$device]:-}" ]] && continue
  seen_device["$device"]=1

  # Determine current level
  if   [[ "$pct" -ge "$CRIT_PCT" ]]; then level="critical"
  elif [[ "$pct" -ge "$WARN_PCT" ]]; then level="warning"
  else                                    level="ok"
  fi

  prev="${prev_level[$device]:-ok}"

  # Alert only when level escalated
  if [[ "$level" != "$prev" ]]; then
    usage=$(df -h "$mount" 2>/dev/null | awk 'NR==2 {printf "%s used / %s total (%s)", $3, $2, $5}')

    case "$level" in
      critical)
        notify critical "Disk CRITICAL: $device ${pct}%" \
          "Host: $host"$'\n'"Device: $device"$'\n'"Mount: $mount"$'\n'"$usage"$'\n'"Threshold: ${CRIT_PCT}%" \
          "rotating_light,floppy_disk" || true
        ;;
      warning)
        notify warning "Disk warning: $device ${pct}%" \
          "Host: $host"$'\n'"Device: $device"$'\n'"Mount: $mount"$'\n'"$usage"$'\n'"Threshold: ${WARN_PCT}%" \
          "warning,floppy_disk" || true
        ;;
      ok)
        notify info "Disk recovered: $device ${pct}%" \
          "Host: $host"$'\n'"Device: $device"$'\n'"Mount: $mount"$'\n'"$usage"$'\n'"Vorher: $prev" \
          "white_check_mark,floppy_disk" || true
        ;;
    esac
  fi

  new_state+="${device}|${level}"$'\n'
done

# Persist new state
printf '%s' "$new_state" > "${STATE_FILE}.new" && mv "${STATE_FILE}.new" "$STATE_FILE"
