#!/usr/bin/env bash
#
# /opt/alerts/umami-referrer.sh
# Cron: alle 30 Min — prüft auf neue Referrer-Domains in Umami.

set -uo pipefail
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

STATE_DIR="/var/lib/host-alerts"
mkdir -p "$STATE_DIR"

KNOWN_FILE="$STATE_DIR/known-referrers"
touch "$KNOWN_FILE"

host=$(hostname)

echo "[umami-referrer] $(date '+%Y-%m-%d %H:%M:%S') — Prüfe neue Referrer-Domains (letzten 30 Min)"

# Neue Referrer-Domains der letzten 30 Minuten abfragen
# Inklusive Besucheranzahl pro Domain
new_referrers=$(docker exec umami_db psql -U umami -d umami -tA -c "
SELECT
  referrer_domain,
  COUNT(DISTINCT session_id) AS visitor_count
FROM website_event
WHERE referrer_domain IS NOT NULL
  AND referrer_domain != ''
  AND referrer_domain NOT LIKE '%your-domain%'
  AND referrer_domain NOT LIKE '%localhost%'
  AND created_at >= NOW() - INTERVAL '30 minutes'
GROUP BY referrer_domain
ORDER BY visitor_count DESC;
" 2>/dev/null || echo "")

if [[ -z "$new_referrers" ]]; then
  echo "[umami-referrer] Keine Referrer in den letzten 30 Min"
  exit 0
fi

while IFS='|' read -r domain visitor_count; do
  [[ -z "$domain" ]] && continue
  domain=$(printf '%s' "$domain" | tr -d '[:space:]')
  visitor_count=${visitor_count:-1}
  visitor_count=$(printf '%s' "$visitor_count" | tr -d '[:space:]')

  # Prüfe ob Domain bereits bekannt
  if grep -qxF "$domain" "$KNOWN_FILE" 2>/dev/null; then
    echo "[umami-referrer] Bekannt: $domain"
    continue
  fi

  echo "[umami-referrer] NEU: $domain ($visitor_count Besucher)"

  if [[ "$visitor_count" -eq 1 ]]; then
    v_str="1 Besucher"
  else
    v_str="${visitor_count} Besucher"
  fi

  notify info "Neuer Referrer: $domain" \
    "Neuer Referrer → your-domain.de"$'\n'"Domain: $domain"$'\n'"Besucher: ${v_str} (letzte 30 Min)"$'\n'"Host: $host" \
    "link,tada" 2>/dev/null || true

  # Domain zur Known-Liste hinzufügen
  echo "$domain" >> "$KNOWN_FILE"

done <<< "$new_referrers"

echo "[umami-referrer] $(date '+%Y-%m-%d %H:%M:%S') — Fertig"
