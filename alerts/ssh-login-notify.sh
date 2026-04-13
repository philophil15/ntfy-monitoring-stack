#!/usr/bin/env bash
#
# /opt/alerts/ssh-login-notify.sh
# PAM hook — wird bei jedem SSH-Login aufgerufen.
#
# Verhalten:
#   - Bekannte IPs (Whitelist) → still, nur in Log-Datei für Daily-Digest
#   - Unbekannte IPs → sofortige WARNING Push
#
# PAM setzt: $PAM_USER, $PAM_RHOST, $PAM_TYPE, $PAM_SERVICE

[[ "$PAM_TYPE" == "open_session" ]] || exit 0
[[ "$PAM_SERVICE" == "sshd" ]] || exit 0

# --- Whitelist: bekannte IPs (Phil + Eddie) ---
# Datei /etc/ssh-ip-whitelist, eine IP pro Zeile. Falls nicht da → alle alerts.
WHITELIST_FILE="/etc/ssh-ip-whitelist"

user="${PAM_USER:-unknown}"
ip="${PAM_RHOST:-unknown}"
timestamp=$(date '+%Y-%m-%d %H:%M:%S')

# Log für Daily-Digest (immer, egal ob whitelisted)
LOG_FILE="/var/lib/host-alerts/ssh-logins.log"
mkdir -p "$(dirname "$LOG_FILE")"
echo "${timestamp}|${user}|${ip}" >> "$LOG_FILE"

# Whitelist-Check
if [[ -f "$WHITELIST_FILE" ]] && grep -qxF "$ip" "$WHITELIST_FILE" 2>/dev/null; then
  # Bekannte IP → kein sofortiger Push
  exit 0
fi

# Unbekannte IP → sofortiger Alert
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

host=$(hostname)
country=$(timeout 2 curl -sf "https://ipinfo.io/${ip}/country" 2>/dev/null | tr -d '\n')
country="${country:-?}"

notify warning "SSH Login: UNBEKANNTE IP" \
  "Host: $host"$'\n'"User: $user"$'\n'"IP: $ip ($country)"$'\n'"Time: $timestamp"$'\n'"Diese IP ist NICHT in der Whitelist (/etc/ssh-ip-whitelist)." \
  "rotating_light,key" 2>/dev/null || true
