#!/usr/bin/env bash
#
# /opt/alerts/ssh-daily-digest.sh
# Cron 22:00 — tägliche Zusammenfassung aller SSH-Logins.
# Hebt unbekannte IPs hervor, zeigt Geo-Info.

set -uo pipefail
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

LOG_FILE="/var/lib/host-alerts/ssh-logins.log"
WHITELIST_FILE="/etc/ssh-ip-whitelist"

host=$(hostname)
today=$(date +%Y-%m-%d)

# Nur heutige Einträge
if [[ ! -f "$LOG_FILE" ]]; then
  exit 0
fi

today_lines=$(grep "^${today}" "$LOG_FILE" 2>/dev/null || true)
if [[ -z "$today_lines" ]]; then
  exit 0
fi

total=$(echo "$today_lines" | wc -l)

# Gruppiere nach IP
declare -A ip_count ip_users
while IFS='|' read -r ts user ip; do
  [[ -z "$ip" ]] && continue
  ip_count["$ip"]=$(( ${ip_count[$ip]:-0} + 1 ))
  if [[ -z "${ip_users[$ip]:-}" ]]; then
    ip_users["$ip"]="$user"
  elif [[ "${ip_users[$ip]}" != *"$user"* ]]; then
    ip_users["$ip"]="${ip_users[$ip]}, $user"
  fi
done <<< "$today_lines"

# Build message
msg="SSH-Logins heute ($today): $total gesamt"$'\n'

unknown_count=0
for ip in "${!ip_count[@]}"; do
  count=${ip_count[$ip]}
  users=${ip_users[$ip]}

  # Check whitelist
  is_known=false
  if [[ -f "$WHITELIST_FILE" ]] && grep -qxF "$ip" "$WHITELIST_FILE" 2>/dev/null; then
    is_known=true
  fi

  if [[ "$is_known" == "true" ]]; then
    msg+="  $ip ($users) — ${count}x"$'\n'
  else
    country=$(timeout 2 curl -sf "https://ipinfo.io/${ip}/country" 2>/dev/null | tr -d '\n')
    msg+="  ⚠ $ip ($users, ${country:-?}) — ${count}x [UNBEKANNT]"$'\n'
    unknown_count=$((unknown_count + 1))
  fi
done

# Priority je nach unknown count
if [[ "$unknown_count" -gt 0 ]]; then
  notify warning "SSH Digest: $unknown_count unbekannte IPs" "$msg" "key,clipboard" 2>/dev/null || true
else
  notify info "SSH Digest: $total Logins (alle bekannt)" "$msg" "key,clipboard" 2>/dev/null || true
fi

# Rotate: heutige Einträge behalten, ältere löschen
grep "^${today}" "$LOG_FILE" > "${LOG_FILE}.new" 2>/dev/null || true
mv "${LOG_FILE}.new" "$LOG_FILE"
