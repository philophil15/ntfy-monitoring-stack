#!/usr/bin/env bash
#
# /opt/alerts/first-visitor.sh
# Cron alle 15 Min zwischen 06:00-10:00 — prüft ob heute der erste
# Besucher da war (in Umami). Sendet einmal pro Tag einen Info-Push,
# danach stoppt er für den Rest des Tages via State-File.

set -uo pipefail
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

STATE_FILE="/var/lib/host-alerts/first-visitor-today"
today=$(date +%Y-%m-%d)

# Schon heute gesendet? → exit
if [[ -f "$STATE_FILE" ]] && grep -qF "$today" "$STATE_FILE" 2>/dev/null; then
  exit 0
fi

# Query Umami für heute
result=$(docker exec umami_db psql -U umami -d umami -tA -c "
SELECT w.domain, COUNT(DISTINCT s.session_id) AS visitors
FROM website w
JOIN website_event we ON we.website_id = w.website_id
  AND we.created_at >= '${today} 00:00:00'
JOIN session s ON s.session_id = we.session_id
  AND s.created_at >= '${today} 00:00:00'
GROUP BY w.domain
HAVING COUNT(DISTINCT s.session_id) > 0
ORDER BY visitors DESC;
" 2>/dev/null)

[[ -z "$result" ]] && exit 0  # noch niemand da

# Erster Besucher!
total=0
details=""
while IFS='|' read -r domain visitors; do
  [[ -z "$domain" ]] && continue
  total=$((total + visitors))
  details+="$domain: $visitors"$'\n'
done <<< "$result"

[[ "$total" -eq 0 ]] && exit 0

# Tageszeit-Emoji
hour=$(date +%-H)
if   [[ "$hour" -lt 8 ]]; then emoji="sunrise"
elif [[ "$hour" -lt 12 ]]; then emoji="sun_with_face"
else emoji="sunny"; fi

notify info "Guten Morgen! $total Besucher heute" \
  "Erster Traffic des Tages ($today):"$'\n'"$details" \
  "$emoji,wave" 2>/dev/null || true

# Markieren: heute schon gesendet
echo "$today" > "$STATE_FILE"
