#!/usr/bin/env bash
#
# /opt/alerts/conversion-funnel.sh
# Cron: Sonntag 17:00 — wöchentlicher Conversion-Funnel Report.

set -uo pipefail
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

host=$(hostname)
today=$(date +%Y-%m-%d)
week_ago=$(date -d '7 days ago' +%Y-%m-%d 2>/dev/null || date -v-7d +%Y-%m-%d)

echo "[conversion-funnel] $(date '+%Y-%m-%d %H:%M:%S') — Berechne Conversion Funnel (7d)"

# 1. Sessions die /leistungen/* besucht haben (letzte 7 Tage)
leistungen_sessions=$(docker exec umami_db psql -U umami -d umami -tA -c "
SELECT COUNT(DISTINCT session_id)
FROM website_event
WHERE url_path LIKE '/leistungen/%'
  AND created_at >= '${week_ago} 00:00:00'
  AND created_at < NOW();
" 2>/dev/null | tr -d '[:space:]' || echo 0)
leistungen_sessions=${leistungen_sessions:-0}

# 2. Von diesen: wie viele haben auch /kontakt besucht?
kontakt_sessions=$(docker exec umami_db psql -U umami -d umami -tA -c "
SELECT COUNT(DISTINCT we_k.session_id)
FROM website_event we_k
WHERE we_k.url_path LIKE '%/kontakt%'
  AND we_k.created_at >= '${week_ago} 00:00:00'
  AND we_k.created_at < NOW()
  AND we_k.session_id IN (
    SELECT DISTINCT session_id
    FROM website_event
    WHERE url_path LIKE '/leistungen/%'
      AND created_at >= '${week_ago} 00:00:00'
      AND created_at < NOW()
  );
" 2>/dev/null | tr -d '[:space:]' || echo 0)
kontakt_sessions=${kontakt_sessions:-0}

# 3. Kontaktanfragen diese Woche (CONTACT:OK in docker logs)
contact_count=0
contact_count=$(docker logs app-container-1 # CUSTOMIZE: your app container name --since "${week_ago}T00:00:00" 2>&1 | grep -c 'CONTACT:OK' || true)
contact_count=${contact_count:-0}

# Conversion Rate berechnen (Anfragen / Leistungen-Besucher)
conversion_rate="0.0"
if [[ "$leistungen_sessions" -gt 0 && "$contact_count" -gt 0 ]]; then
  # Bash hat keine Fließkomma → mit awk
  conversion_rate=$(awk "BEGIN { printf \"%.1f\", ($contact_count / $leistungen_sessions) * 100 }")
fi

msg="Conversion Funnel (7d): ${leistungen_sessions} → Leistungen, ${kontakt_sessions} → Kontakt, ${contact_count} Anfragen (${conversion_rate}% Conversion)"

echo "[conversion-funnel] $msg"
notify info "Conversion Funnel Report (KW $(date +%V))" \
  "$msg"$'\n\n'"Zeitraum: $week_ago bis $today"$'\n'"Host: $host" \
  "bar_chart,funnel" 2>/dev/null || true

echo "[conversion-funnel] $(date '+%Y-%m-%d %H:%M:%S') — Fertig"
