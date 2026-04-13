#!/usr/bin/env bash
exec 9>/var/lib/host-alerts/resource-monitor.lock
flock -n 9 || exit 0
#
# /opt/alerts/resource-monitor.sh
# Cron alle 2 Minuten — prüft Load, Swap, OOM-Killer Events.
#
# Anti-Spam: Cooldown 30 Min pro Alert-Typ.

set -uo pipefail
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

STATE_DIR="/var/lib/host-alerts"
COOLDOWN_FILE="$STATE_DIR/resource-cooldown"
mkdir -p "$STATE_DIR"
touch "$COOLDOWN_FILE"

COOLDOWN_SECONDS=1800   # 30 min
host=$(hostname)
now=$(date +%s)

in_cooldown() {
  local key="$1"
  local last=$(grep -F "${key}|" "$COOLDOWN_FILE" 2>/dev/null | tail -1 | awk -F'|' '{print $2}' || true)
  [[ -n "$last" ]] && [[ $((now - last)) -lt "$COOLDOWN_SECONDS" ]]
}

mark_cooldown() {
  local key="$1"
  grep -vF "${key}|" "$COOLDOWN_FILE" > "${COOLDOWN_FILE}.new" 2>/dev/null || true
  echo "${key}|${now}" >> "${COOLDOWN_FILE}.new"
  mv "${COOLDOWN_FILE}.new" "$COOLDOWN_FILE"
}

# --- 1. High Load ---
num_cpus=$(nproc)
threshold=$((num_cpus * 2))
load_1m=$(awk '{printf "%d", $1}' /proc/loadavg)
load_5m=$(awk '{printf "%d", $2}' /proc/loadavg)
load_raw=$(awk '{print $1, $2, $3}' /proc/loadavg)

if [[ "$load_5m" -ge "$threshold" ]] && ! in_cooldown "high-load"; then
  notify critical "High Load: $load_raw" \
    "Host: $host"$'\n'"Load: $load_raw (1/5/15 min)"$'\n'"CPUs: $num_cpus"$'\n'"Threshold: ${threshold} (2x CPUs)"$'\n'"Top Prozesse:"$'\n'"$(ps -eo pcpu,pid,comm --sort=-pcpu | head -6)" \
    "rotating_light,fire" 2>/dev/null || true
  mark_cooldown "high-load"
elif [[ "$load_1m" -ge "$threshold" ]] && ! in_cooldown "high-load-spike"; then
  notify warning "Load Spike: $load_raw" \
    "Host: $host"$'\n'"Load: $load_raw (1/5/15 min)"$'\n'"CPUs: $num_cpus"$'\n'"Kurzer Spike, beobachte 5min-Wert." \
    "warning,fire" 2>/dev/null || true
  mark_cooldown "high-load-spike"
fi

# --- 2. Swap Usage ---
swap_total=$(awk '/SwapTotal/{print $2}' /proc/meminfo)
swap_used=$(awk '/SwapTotal/{t=$2} /SwapFree/{print t-$2}' /proc/meminfo)

if [[ "$swap_total" -gt 0 ]]; then
  swap_pct=$((swap_used * 100 / swap_total))
  swap_used_mb=$((swap_used / 1024))
  swap_total_mb=$((swap_total / 1024))

  if [[ "$swap_pct" -ge 80 ]] && ! in_cooldown "swap-critical"; then
    notify critical "Swap CRITICAL: ${swap_pct}%" \
      "Host: $host"$'\n'"Swap: ${swap_used_mb}M / ${swap_total_mb}M (${swap_pct}%)"$'\n'"RAM:"$'\n'"$(free -h | head -2)" \
      "rotating_light,floppy_disk" 2>/dev/null || true
    mark_cooldown "swap-critical"
  elif [[ "$swap_pct" -ge 50 ]] && ! in_cooldown "swap-warning"; then
    notify warning "Swap High: ${swap_pct}%" \
      "Host: $host"$'\n'"Swap: ${swap_used_mb}M / ${swap_total_mb}M (${swap_pct}%)"$'\n'"RAM:"$'\n'"$(free -h | head -2)" \
      "warning,floppy_disk" 2>/dev/null || true
    mark_cooldown "swap-warning"
  fi
fi

# --- 3. OOM Killer Detection ---
# Prüft ob der Kernel seit dem letzten Check einen OOM-Kill ausgeführt hat
OOM_STATE="$STATE_DIR/oom-last-check"
last_check=$(cat "$OOM_STATE" 2>/dev/null || echo "5 minutes ago")

oom_lines=$(journalctl -k --since "$last_check" --no-pager 2>/dev/null | grep -i 'Out of memory: Killed process' | tail -5)
if [[ -n "$oom_lines" ]] && ! in_cooldown "oom-killer"; then
  notify critical "Kernel OOM-Killer fired!" \
    "Host: $host"$'\n'"Der Kernel hat Prozesse wegen Out-of-Memory beendet:"$'\n'"$oom_lines" \
    "rotating_light,skull" 2>/dev/null || true
  mark_cooldown "oom-killer"
fi

# Timestamp speichern für nächsten Check
date -Iseconds > "$OOM_STATE"

# --- Cleanup alte Cooldowns ---
cutoff=$((now - 86400))
awk -F'|' -v c="$cutoff" '$2 >= c' "$COOLDOWN_FILE" > "${COOLDOWN_FILE}.new" 2>/dev/null || true
mv "${COOLDOWN_FILE}.new" "$COOLDOWN_FILE"
