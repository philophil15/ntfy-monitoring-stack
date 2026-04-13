#!/usr/bin/env bash
#
# /opt/alerts/weekend-mode.sh
# Cron: Freitag 20:00 (start) + Montag 08:00 (end)
# Freitag: Wochenend-Modus Info-Push
# Montag: Sammelt alle Warnings/Infos vom Wochenende und sendet Digest

set -uo pipefail
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

STATE_DIR="/var/lib/host-alerts"
mkdir -p "$STATE_DIR"

WEEKEND_FILE="$STATE_DIR/weekend-mode"
host=$(hostname)
mode="${1:-start}"

echo "[weekend-mode] $(date '+%Y-%m-%d %H:%M:%S') — Modus: $mode"

if [[ "$mode" == "start" ]]; then
  # Freitag 20:00 — Wochenend-Modus aktivieren
  date +%s > "$WEEKEND_FILE"
  echo "[weekend-mode] Wochenend-Datei erstellt: $WEEKEND_FILE"

  notify info "Wochenend-Modus aktiv" \
    "Wochenend-Modus aktiv. Nur Critical-Alerts bis Montag 08:00."$'\n'"Host: $host"$'\n'"Start: $(date '+%A, %d.%m %H:%M')" \
    "sleeping,moon" 2>/dev/null || true

  echo "[weekend-mode] Freitag-Push gesendet"

elif [[ "$mode" == "end" ]]; then
  # Montag 08:00 — Wochenend-Digest erstellen und Datei löschen
  rm -f "$WEEKEND_FILE"

  # Samstag und Sonntag bestimmen
  saturday=$(date -d 'last saturday' +%Y-%m-%d 2>/dev/null || date -v-sat +%Y-%m-%d)
  sunday=$(date -d 'last sunday' +%Y-%m-%d 2>/dev/null || date -v-sun +%Y-%m-%d)

  echo "[weekend-mode] Analysiere Wochenende: $saturday + $sunday"

  warnings=0
  criticals=0
  infos=0

  if [[ -f /var/log/host-alerts.log ]]; then
    for day in "$saturday" "$sunday"; do
      day_warnings=$(grep "$day" /var/log/host-alerts.log 2>/dev/null | grep -ci "warning\|WARN" || true)
      day_criticals=$(grep "$day" /var/log/host-alerts.log 2>/dev/null | grep -ci "critical\|CRITICAL\|FAILED\|OOM\|rotating_light" || true)
      day_infos=$(grep "$day" /var/log/host-alerts.log 2>/dev/null | grep -ci "\[info\]\|INFO" || true)
      warnings=$((warnings + ${day_warnings:-0}))
      criticals=$((criticals + ${day_criticals:-0}))
      infos=$((infos + ${day_infos:-0}))
    done
  fi

  # Backup-Status vom Wochenende
  backup_weekend="unbekannt"
  if [[ -f /var/log/backup.log ]]; then
    for day in "$saturday" "$sunday"; do
      if grep -q "$day" /var/log/backup.log 2>/dev/null; then
        if grep "$day" /var/log/backup.log | grep -qE "=== Backup done ===|Backup OK"; then
          backup_weekend="OK"
        elif grep "$day" /var/log/backup.log | grep -qiE "FAILED|error"; then
          backup_weekend="FAILED"
        fi
      fi
    done
  fi

  # Details: letzte Critical-Events (falls vorhanden)
  details=""
  if [[ "$criticals" -gt 0 && -f /var/log/host-alerts.log ]]; then
    details=$'\n'"Kritische Events:"$'\n'
    for day in "$saturday" "$sunday"; do
      critical_lines=$(grep "$day" /var/log/host-alerts.log 2>/dev/null | \
        grep -iE "critical|FAILED|OOM" | tail -3 || true)
      if [[ -n "$critical_lines" ]]; then
        details+="$critical_lines"$'\n'
      fi
    done
  fi

  # Priorität basierend auf Criticals
  push_priority="info"
  [[ "$criticals" -gt 0 ]] && push_priority="warning"

  msg="Guten Morgen! Wochenend-Digest (Sa+So):"$'\n'"${criticals} Criticals, ${warnings} Warnings, ${infos} Infos"$'\n'"Backup: $backup_weekend"
  [[ -n "$details" ]] && msg+="$details"

  echo "[weekend-mode] $msg"
  notify "$push_priority" "Wochenend-Digest: ${criticals} Criticals, ${warnings} Warnings" \
    "$msg" \
    "sunrise,bar_chart" 2>/dev/null || true

  echo "[weekend-mode] Montag-Digest gesendet"

else
  echo "[weekend-mode] ERROR: Unbekannter Modus '$mode'. Nutze: start|end" >&2
  exit 1
fi

echo "[weekend-mode] $(date '+%Y-%m-%d %H:%M:%S') — Fertig"
