#!/usr/bin/env bash
#
# /opt/alerts/dead-man-switch.sh
# Cron: täglich 10:00 — prüft ob kritische Cron-Jobs in den letzten 26h gelaufen sind.
#
# Strategie:
#   backup.sh        → grep pattern in /var/log/backup.log (hat Timestamps)
#   event-monitor.sh → grep im host-alerts.log (wird bei jedem Lauf durch cron geschrieben)
#   disk-monitor.sh  → mtime von /var/lib/host-alerts/disk-state (wird bei jedem Lauf touched)
#   resource-monitor → mtime von /var/lib/host-alerts/resource-cooldown

set -uo pipefail
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

STATE_DIR="/var/lib/host-alerts"
mkdir -p "$STATE_DIR"

host=$(hostname)
now=$(date +%s)
cutoff_epoch=$((now - 26 * 3600))

echo "[dead-man-switch] $(date '+%Y-%m-%d %H:%M:%S') — Prüfe kritische Cron-Jobs (Fenster: 26h)"

# Prüft ob eine Logdatei einen passenden Eintrag innerhalb der letzten 26h enthält.
# Funktioniert nur für Logs mit YYYY-MM-DD... Timestamps am Zeilenanfang.
check_log_pattern() {
  local name="$1"
  local pattern="$2"
  local logfile="$3"

  if [[ ! -f "$logfile" ]]; then
    echo "[dead-man-switch] WARN: $logfile nicht gefunden für $name"
    notify warning "Dead Man's Switch: $name" \
      "Host: $host"$'\n'"Logdatei $logfile nicht gefunden — konnte Lauf von $name nicht bestätigen." \
      "skull,warning" 2>/dev/null || true
    return
  fi

  local found=0
  while IFS= read -r line; do
    local ts_str
    ts_str=$(printf '%s' "$line" | grep -oE '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}' | head -1)
    if [[ -n "$ts_str" ]]; then
      local ts_epoch
      ts_epoch=$(date -d "$ts_str" +%s 2>/dev/null || echo 0)
      if [[ "$ts_epoch" -ge "$cutoff_epoch" ]]; then
        found=1
        break
      fi
    else
      # Kein Timestamp erkennbar → Eintrag als "aktuell" werten
      found=1
      break
    fi
  done < <(grep -E "$pattern" "$logfile" 2>/dev/null | tail -100)

  if [[ "$found" -eq 0 ]]; then
    echo "[dead-man-switch] ALERT: $name — kein Eintrag in $logfile seit >26h"
    notify warning "Dead Man's Switch: $name" \
      "Host: $host"$'\n'"$name hat seit >26h keinen Lauf in $logfile geloggt."$'\n'"Bitte prüfen: Cron aktiv? Script fehlt? Fehler?" \
      "skull,rotating_light" 2>/dev/null || true
  else
    echo "[dead-man-switch] OK: $name — Lauf innerhalb 26h bestätigt (log)"
  fi
}

# Prüft ob eine State-Datei innerhalb der letzten 26h modifiziert wurde.
check_state_mtime() {
  local name="$1"
  local statefile="$2"

  if [[ ! -f "$statefile" ]]; then
    echo "[dead-man-switch] WARN: State-Datei $statefile nicht gefunden für $name"
    notify warning "Dead Man's Switch: $name" \
      "Host: $host"$'\n'"State-Datei $statefile fehlt — $name hat möglicherweise noch nie gelaufen." \
      "skull,warning" 2>/dev/null || true
    return
  fi

  local file_mtime
  file_mtime=$(stat -c %Y "$statefile" 2>/dev/null || echo 0)

  if [[ "$file_mtime" -lt "$cutoff_epoch" ]]; then
    local age_h=$(( (now - file_mtime) / 3600 ))
    echo "[dead-man-switch] ALERT: $name — State-Datei $statefile seit ${age_h}h nicht aktualisiert"
    notify warning "Dead Man's Switch: $name" \
      "Host: $host"$'\n'"$name hat seit mehr als 26h keinen Lauf (State-Datei ${age_h}h alt)."$'\n'"State: $statefile"$'\n'"Bitte prüfen: Cron aktiv? Script fehlt? Fehler?" \
      "skull,rotating_light" 2>/dev/null || true
  else
    local age_min=$(( (now - file_mtime) / 60 ))
    echo "[dead-man-switch] OK: $name — State-Datei vor ${age_min} Min aktualisiert"
  fi
}

# backup.sh — hat Timestamps in /var/log/backup.log
check_log_pattern "backup.sh" "\[CONTACT:OK\]|=== Backup done ===|Backup OK" "/var/log/backup.log"

# event-monitor.sh — cron schreibt stdout/stderr in host-alerts.log; mv-Fehler = Script hat gelaufen
check_log_pattern "event-monitor.sh" "event-monitor|event_monitor|Cannot stat.*event-cooldown" "/var/log/host-alerts.log"

# disk-monitor.sh — berührt /var/lib/host-alerts/disk-state bei jedem Lauf
check_state_mtime "disk-monitor.sh" "/var/lib/host-alerts/disk-state"

# resource-monitor.sh — berührt /var/lib/host-alerts/resource-cooldown bei jedem Lauf
check_state_mtime "resource-monitor.sh" "/var/lib/host-alerts/resource-cooldown"

echo "[dead-man-switch] $(date '+%Y-%m-%d %H:%M:%S') — Fertig"
