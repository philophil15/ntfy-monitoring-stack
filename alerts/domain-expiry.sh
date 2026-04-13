#!/usr/bin/env bash
#
# /opt/alerts/domain-expiry.sh
# Weekly — prüft Domain-Ablaufdaten via whois. Warnt bei ≤30d.

set -uo pipefail
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

DOMAINS=(testzimmer.de letushelpev.org xl4you.de getgreenspot.de kleenewelten.de)
WARN_DAYS=30
CRIT_DAYS=14

host=$(hostname)
now=$(date +%s)
warnings=""
criticals=""

for domain in "${DOMAINS[@]}"; do
  raw=$(timeout 15 whois "$domain" 2>/dev/null)

  # Try verschiedene whois Formate
  expiry=$(echo "$raw" | grep -iE '(registry expiry date|paid-till|expiration date|expires)' | head -1 | grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}')

  if [[ -z "$expiry" ]]; then
    # Für .de Domains: kein Expiry im whois (DENIC zeigt es nicht). Skip.
    continue
  fi

  exp_epoch=$(date -d "$expiry" +%s 2>/dev/null || echo 0)
  [[ "$exp_epoch" -eq 0 ]] && continue

  days_left=$(( (exp_epoch - now) / 86400 ))

  if [[ "$days_left" -le "$CRIT_DAYS" ]]; then
    criticals+="$domain expires $expiry (${days_left}d left!)"$'\n'
  elif [[ "$days_left" -le "$WARN_DAYS" ]]; then
    warnings+="$domain expires $expiry (${days_left}d left)"$'\n'
  fi
done

if [[ -n "$criticals" ]]; then
  notify critical "Domain EXPIRY SOON!" \
    "Host: $host"$'\n'"$criticals" \
    "rotating_light,globe_with_meridians" 2>/dev/null || true
fi

if [[ -n "$warnings" ]]; then
  notify warning "Domain expiry approaching" \
    "Host: $host"$'\n'"$warnings" \
    "warning,globe_with_meridians" 2>/dev/null || true
fi
