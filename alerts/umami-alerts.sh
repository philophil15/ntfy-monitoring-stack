#!/usr/bin/env bash
#
# /opt/alerts/umami-alerts.sh
# Cron alle 15 Min — prüft Umami-DB auf:
# 1. Null-Traffic (Site 24h ohne Besucher → warning)
# 2. /kontakt besucht (Lead-Alert → info push)
# 3. Traffic-Spike (>10× Stundendurchschnitt → warning)

set -uo pipefail
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

STATE_DIR="/var/lib/host-alerts"
mkdir -p "$STATE_DIR"

host=$(hostname)
now=$(date +%s)

# ─── 1. Null-Traffic Detection (24h) ───────────────────────────
# Prüft ob eine Site in den letzten 24h KEINEN einzigen Event hatte.
# Cooldown: 24h pro Site (nur 1× pro Tag warnen)

NULLTRAFFIC_STATE="$STATE_DIR/umami-nulltraffic"
touch "$NULLTRAFFIC_STATE"

zero_sites=$(docker exec umami_db psql -U umami -d umami -tA -c "
SELECT w.domain
FROM website w
LEFT JOIN website_event we ON we.website_id = w.website_id
  AND we.created_at >= NOW() - INTERVAL '24 hours'
GROUP BY w.domain
HAVING COUNT(we.event_id) = 0;
" 2>/dev/null)

if [[ -n "$zero_sites" ]]; then
  while read -r domain; do
    [[ -z "$domain" ]] && continue
    # Cooldown check
    last=$(grep -F "${domain}|" "$NULLTRAFFIC_STATE" 2>/dev/null | tail -1 | awk -F'|' '{print $2}' || true)
    if [[ -n "$last" && $((now - last)) -lt 86400 ]]; then
      continue
    fi
    notify warning "Null-Traffic: $domain" \
      "Host: $host"$'\n'"$domain hat seit 24h keinen einzigen Besucher."$'\n'"Ist die Site erreichbar? Tracking-Script aktiv?" \
      "warning,chart_with_downwards_trend" 2>/dev/null || true
    grep -vF "${domain}|" "$NULLTRAFFIC_STATE" > "${NULLTRAFFIC_STATE}.new" 2>/dev/null || true
    echo "${domain}|${now}" >> "${NULLTRAFFIC_STATE}.new"
    mv "${NULLTRAFFIC_STATE}.new" "$NULLTRAFFIC_STATE"
  done <<< "$zero_sites"
fi

# ─── 2. Lead-Alert: /kontakt besucht ──────────────────────────
# Prüft ob jemand in den letzten 15 Min /kontakt besucht hat.
# Dedupliziert per Session-ID (nicht pro Pageview).

LEAD_STATE="$STATE_DIR/umami-lead-sessions"
touch "$LEAD_STATE"

leads=$(docker exec umami_db psql -U umami -d umami -tA -c "
SELECT DISTINCT w.domain, s.session_id, we.referrer_path
FROM website_event we
JOIN website w ON w.website_id = we.website_id
JOIN session s ON s.session_id = we.session_id
WHERE we.created_at >= NOW() - INTERVAL '15 minutes'
  AND we.url_path LIKE '%/kontakt%'
  AND we.event_type = 1;
" 2>/dev/null)

if [[ -n "$leads" ]]; then
  while IFS='|' read -r domain session_id referrer; do
    [[ -z "$domain" || -z "$session_id" ]] && continue
    # Dedup: diese Session schon gemeldet?
    if grep -qF "$session_id" "$LEAD_STATE" 2>/dev/null; then
      continue
    fi
    echo "$session_id" >> "$LEAD_STATE"

    from_page="${referrer:-Direkteinstieg}"
    notify info "Lead: Kontaktseite besucht" \
      "Domain: $domain"$'\n'"Herkunft: $from_page"$'\n'"Jemand schaut sich gerade die Kontaktseite an." \
      "bust_in_silhouette,eyes" 2>/dev/null || true
  done <<< "$leads"

  # Alte Sessions bereinigen (>24h)
  tail -100 "$LEAD_STATE" > "${LEAD_STATE}.new" 2>/dev/null || true
  mv "${LEAD_STATE}.new" "$LEAD_STATE"
fi

# ─── 3. Traffic-Spike Detection ───────────────────────────────
# Vergleicht Besucher der letzten Stunde mit dem 7-Tage-Stundendurchschnitt.
# Spike = >10× Durchschnitt → warning.

SPIKE_STATE="$STATE_DIR/umami-spike-cooldown"
touch "$SPIKE_STATE"

# Cooldown 2h
spike_last=$(grep -F "traffic-spike|" "$SPIKE_STATE" 2>/dev/null | tail -1 | awk -F'|' '{print $2}' || true)
if [[ -z "$spike_last" || $((now - ${spike_last:-0})) -ge 7200 ]]; then

  spike_data=$(docker exec umami_db psql -U umami -d umami -tA -c "
  SELECT w.domain,
    (SELECT COUNT(DISTINCT s2.session_id)
     FROM website_event we2
     JOIN session s2 ON s2.session_id = we2.session_id
     WHERE we2.website_id = w.website_id
       AND we2.created_at >= NOW() - INTERVAL '1 hour') AS last_hour,
    (SELECT COUNT(DISTINCT s3.session_id) / GREATEST(EXTRACT(EPOCH FROM NOW() - MIN(we3.created_at)) / 3600, 1)
     FROM website_event we3
     JOIN session s3 ON s3.session_id = we3.session_id
     WHERE we3.website_id = w.website_id
       AND we3.created_at >= NOW() - INTERVAL '7 days')::int AS avg_per_hour
  FROM website w;
  " 2>/dev/null)

  if [[ -n "$spike_data" ]]; then
    while IFS='|' read -r domain last_hour avg_per_hour; do
      [[ -z "$domain" ]] && continue
      last_hour=${last_hour:-0}
      avg_per_hour=${avg_per_hour:-0}
      [[ "$avg_per_hour" -eq 0 ]] && continue
      ratio=$((last_hour / avg_per_hour))
      if [[ "$ratio" -ge 10 && "$last_hour" -ge 5 ]]; then
        notify warning "Traffic-Spike: $domain" \
          "Host: $host"$'\n'"$domain: $last_hour Besucher/Stunde (Durchschnitt: $avg_per_hour/h)"$'\n'"${ratio}× über Normal — viral, Referrer oder DDoS?" \
          "chart_with_upwards_trend,fire" 2>/dev/null || true
        grep -vF "traffic-spike|" "$SPIKE_STATE" > "${SPIKE_STATE}.new" 2>/dev/null || true
        echo "traffic-spike|${now}" >> "${SPIKE_STATE}.new"
        mv "${SPIKE_STATE}.new" "$SPIKE_STATE"
      fi
    done <<< "$spike_data"
  fi
fi
