#!/usr/bin/env bash
#
# /opt/alerts/kimai-weekly.sh
# Cron Freitag 18:00 — Kimai Wochen-Stunden Zusammenfassung.

set -uo pipefail
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

host=$(hostname)

# Montag dieser Woche
monday=$(date -d 'last monday' +%Y-%m-%d 2>/dev/null)
today=$(date +%Y-%m-%d)

result=$(docker exec kimai-kimai_db-1 sh -c "mysql -u root -p\$MYSQL_ROOT_PASSWORD kimai -N -e \"
SELECT u.username, ROUND(SUM(t.duration)/3600, 1) AS hours
FROM kimai2_timesheet t
JOIN kimai2_users u ON t.user = u.id
WHERE t.start_time >= '$monday 00:00:00'
  AND t.start_time < '$today 23:59:59'
  AND t.duration IS NOT NULL
GROUP BY u.username
ORDER BY hours DESC;
\"" 2>/dev/null | grep -v Warning)

if [[ -z "$result" ]]; then
  notify info "Kimai: keine Stunden diese Woche" \
    "Host: $host"$'\n'"Zeitraum: $monday bis $today"$'\n'"Keine Zeitbuchungen gefunden." \
    "clock,clipboard" 2>/dev/null || true
  exit 0
fi

total=$(echo "$result" | awk '{s+=$2} END {printf "%.1f", s}')

msg="Kimai Wochen-Stunden ($monday — $today):"$'\n'
while read -r user hours; do
  msg+="  $user: ${hours}h"$'\n'
done <<< "$result"
msg+=$'\n'"Gesamt: ${total}h"

notify info "Kimai: ${total}h diese Woche" "$msg" "clock,bar_chart" 2>/dev/null || true
