#!/usr/bin/env bash
#
# /opt/alerts/umami-daily.sh
# Cron 21:00 — sendet täglichen Besucher-Count für alle Umami-Sites via ntfy.

set -uo pipefail
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

host=$(hostname)
today=$(date +%Y-%m-%d)
yesterday=$(date -d 'yesterday' +%Y-%m-%d 2>/dev/null || date -d '-1 day' +%Y-%m-%d)

# Query direkt aus der Postgres-DB
stats=$(docker exec umami_db psql -U umami -d umami -tA -c "
SELECT w.domain,
  COUNT(DISTINCT s.session_id) AS sessions,
  COUNT(we.event_id) AS pageviews
FROM website w
LEFT JOIN website_event we ON we.website_id = w.website_id
  AND we.created_at >= '$yesterday 00:00:00'
  AND we.created_at < '$today 00:00:00'
LEFT JOIN session s ON s.session_id = we.session_id
  AND s.created_at >= '$yesterday 00:00:00'
  AND s.created_at < '$today 00:00:00'
GROUP BY w.domain
ORDER BY pageviews DESC;
" 2>/dev/null)

if [[ -z "$stats" ]]; then
  exit 0   # kein Ergebnis, still
fi

msg="Besucher gestern ($yesterday):"$'\n'
total_sessions=0
total_pv=0

while IFS='|' read -r domain sessions pageviews; do
  [[ -z "$domain" ]] && continue
  sessions=${sessions:-0}
  pageviews=${pageviews:-0}
  total_sessions=$((total_sessions + sessions))
  total_pv=$((total_pv + pageviews))
  if [[ "$pageviews" -gt 0 ]]; then
    msg+="  $domain: $sessions Besucher, $pageviews Seitenaufrufe"$'\n'
  else
    msg+="  $domain: —"$'\n'
  fi
done <<< "$stats"

msg+=$'\n'"Gesamt: $total_sessions Besucher, $total_pv Seitenaufrufe"

notify info "Besucher: $total_sessions ($yesterday)" "$msg" "bar_chart,bust_in_silhouette" 2>/dev/null || true
