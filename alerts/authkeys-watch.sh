#!/usr/bin/env bash
#
# /opt/alerts/authkeys-watch.sh
# Cron hourly — prüft ob authorized_keys Dateien sich geändert haben.
# Alarmiert bei jeder Änderung (neuer Key = potenzielle Kompromittierung).
#
# Bug-Fix: trailing-newline Vergleich verursachte false-positive Alerts
# bei jedem Run. Jetzt wird ein einzelner Hash-String verglichen, kein
# mehrzeiliger Block.

set -uo pipefail
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

STATE_FILE="/var/lib/host-alerts/authkeys-hash"
touch "$STATE_FILE"

host=$(hostname)

# Einen einzigen Hash über ALLE authorized_keys Files berechnen
# (sortierte Verkettung → deterministisch)
current_hash=$(cat /root/.ssh/authorized_keys /home/*/.ssh/authorized_keys 2>/dev/null | sort | sha256sum | awk '{print $1}')

prev_hash=$(cat "$STATE_FILE" 2>/dev/null | tr -d '[:space:]')

if [[ -z "$prev_hash" ]]; then
  echo "$current_hash" > "$STATE_FILE"
  exit 0
fi

if [[ "$current_hash" != "$prev_hash" ]]; then
  # Echte Änderung — zeige aktuelle Keys
  key_list=$(ssh-keygen -lf /root/.ssh/authorized_keys 2>/dev/null | awk '{print $3 " (" $4 ")"}' | tr '\n' ', ' | sed 's/, $//')

  notify critical "SSH authorized_keys CHANGED" \
    "Host: $host"$'\n'"Mindestens eine authorized_keys Datei wurde verändert!"$'\n'"Aktuelle Keys: $key_list"$'\n'"Bitte sofort prüfen: war das eine autorisierte Änderung?" \
    "rotating_light,key" 2>/dev/null || true

  echo "$current_hash" > "$STATE_FILE"
fi
