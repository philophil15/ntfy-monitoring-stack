#!/usr/bin/env bash
#
# /opt/alerts/feierabend-summary.sh
# Cron: täglich 18:00 — Feierabend-Zusammenfassung mit Tages-Stats.

set -uo pipefail
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

host=$(hostname)
today=$(date +%Y-%m-%d)

echo "[feierabend-summary] $(date '+%Y-%m-%d %H:%M:%S') — Erstelle Feierabend-Summary"

# 1. Kontaktanfragen heute (CONTACT:OK in docker logs app-container-1 # CUSTOMIZE)
contact_count=0
contact_count=$(docker logs app-container-1 # CUSTOMIZE --since "${today}T00:00:00" 2>&1 | grep -c 'CONTACT:OK' || true)
contact_count=${contact_count:-0}

# 2. Umami Besucher heute
visitors=0
visitors=$(docker exec umami_db psql -U umami -d umami -tA -c "
SELECT COUNT(DISTINCT s.session_id)
FROM session s
JOIN website_event we ON we.session_id = s.session_id
WHERE we.created_at >= '${today} 00:00:00'
  AND we.created_at < '${today} 23:59:59';
" 2>/dev/null | tr -d '[:space:]' || echo 0)
visitors=${visitors:-0}

# 3. Incidents heute (critical in host-alerts.log)
incidents=0
incidents=$(grep -c "critical\|CRITICAL\|FAILED\|OOM\|rotating_light" /var/log/host-alerts.log 2>/dev/null | \
  awk -v today="$today" 'NR==1 {print $1}' || true)
# Nur heutige Zeilen zählen
incidents=$(grep "$today" /var/log/host-alerts.log 2>/dev/null | grep -ci "critical\|FAILED\|OOM" || true)
incidents=${incidents:-0}

# 4. Backup-Status
backup_status="unbekannt"
if [[ -f /var/log/backup.log ]]; then
  # Letzter Eintrag heute
  last_backup=$(grep "$today" /var/log/backup.log 2>/dev/null | tail -1)
  if echo "$last_backup" | grep -qE "=== Backup done ===|Backup OK"; then
    backup_status="OK"
  elif echo "$last_backup" | grep -qiE "FAILED|error|fail"; then
    backup_status="FAILED"
  else
    # Kein Backup heute — schaue nach letztem überhaupt
    last_any=$(grep -E "=== Backup done ===|Backup OK|FAILED" /var/log/backup.log 2>/dev/null | tail -1)
    if echo "$last_any" | grep -qE "=== Backup done ===|Backup OK"; then
      backup_status="OK (gestern)"
    elif [[ -n "$last_any" ]]; then
      backup_status="FAILED"
    else
      backup_status="kein Log"
    fi
  fi
fi

# 5. fail2ban Bans heute
f2b_bans=0
if command -v fail2ban-client > /dev/null 2>&1; then
  jails=$(fail2ban-client status 2>/dev/null | grep 'Jail list' | sed 's/.*:\s*//' | tr ',' ' ')
  for jail in $jails; do
    n=$(fail2ban-client status "$jail" 2>/dev/null | grep -oE 'Currently banned:[[:space:]]*[0-9]+' | awk '{print $NF}' || echo 0)
    f2b_bans=$((f2b_bans + ${n:-0}))
  done
fi

# Zusammenstellen
if [[ "$contact_count" -eq 1 ]]; then
  contact_str="1 Kontaktanfrage"
else
  contact_str="${contact_count} Kontaktanfragen"
fi

if [[ "$visitors" -eq 1 ]]; then
  visitor_str="1 Besucher"
else
  visitor_str="${visitors} Besucher"
fi

msg="Feierabend! Heute: ${visitor_str}, ${contact_str}, ${incidents} Incidents, Backup ${backup_status}, ${f2b_bans} Bots gebannt."

echo "[feierabend-summary] $msg"
notify info "Feierabend-Summary (${today})" "$msg" "tada,bar_chart,calendar" 2>/dev/null || true

echo "[feierabend-summary] $(date '+%Y-%m-%d %H:%M:%S') — Fertig"
