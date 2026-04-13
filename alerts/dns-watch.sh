#!/usr/bin/env bash
#
# /opt/alerts/dns-watch.sh
# Daily — prüft ob DNS-Records sich verändert haben. Erkennt DNS-Hijacking oder
# versehentliche Änderungen.
#
# Fix: trailing-newline Bug (gleicher Bug wie authkeys-watch) — jetzt wird ein
# einzelner Hash über alle DNS-Records verglichen statt mehrzeiliger String.

set -uo pipefail
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

STATE_FILE="/var/lib/host-alerts/dns-state"
STATE_DETAIL="/var/lib/host-alerts/dns-state-detail"
mkdir -p "$(dirname "$STATE_FILE")"

DOMAINS=(testzimmer.de www.testzimmer.de zeit.testzimmer.de status.testzimmer.de
         analytics.testzimmer.de server.testzimmer.de ntfy.testzimmer.de
         letushelpev.org admin.letushelpev.org xl4you.de getgreenspot.de)

host=$(hostname)
current_detail=""

for domain in "${DOMAINS[@]}"; do
  a_records=$(dig +short A "$domain" 2>/dev/null | sort | tr '\n' ',' | sed 's/,$//')
  current_detail+="${domain}|${a_records:-NXDOMAIN}"$'\n'
done

# Hash über den gesamten DNS-State
current_hash=$(echo -n "$current_detail" | sha256sum | awk '{print $1}')
prev_hash=$(cat "$STATE_FILE" 2>/dev/null | tr -d '[:space:]')

if [[ -z "$prev_hash" ]]; then
  echo "$current_hash" > "$STATE_FILE"
  printf '%s' "$current_detail" > "$STATE_DETAIL"
  exit 0
fi

if [[ "$current_hash" != "$prev_hash" ]]; then
  prev_detail=$(cat "$STATE_DETAIL" 2>/dev/null)
  diff_result=$(diff <(echo "$prev_detail") <(echo "$current_detail") 2>/dev/null | grep -E '^[<>]' || true)

  notify warning "DNS records changed!" \
    "Host: $host"$'\n'"Mindestens ein DNS-Record hat sich geändert:"$'\n'"$diff_result"$'\n'"Bitte prüfen: war das autorisiert?" \
    "warning,globe_with_meridians" 2>/dev/null || true

  echo "$current_hash" > "$STATE_FILE"
  printf '%s' "$current_detail" > "$STATE_DETAIL"
fi
