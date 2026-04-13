#!/usr/bin/env bash
#
# /opt/alerts/apt-post-hook.sh
# Wird von systemd ExecStartPost nach apt-daily-upgrade.service aufgerufen.
# Prüft den heutigen unattended-upgrades Log und sendet eine ntfy-Notification:
#   - info:    Updates installiert (welche Pakete)
#   - warning: reboot required (neuer Kernel, libc etc.)
#   - critical: Upgrade-Fehler (ERROR lines im log)

set -u
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

host=$(hostname)
LOG=/var/log/unattended-upgrades/unattended-upgrades.log
[[ -f "$LOG" ]] || exit 0

# Zeilen des aktuellen Tages (seit 00:00 heute)
today=$(date +%Y-%m-%d)
today_lines=$(grep "^$today" "$LOG" 2>/dev/null || true)
[[ -z "$today_lines" ]] && exit 0   # nix passiert

# Fehler-Indikatoren
errors=$(echo "$today_lines" | grep -iE '(error|failed|warning)' | head -5 || true)

# Installierte Pakete
installed=$(echo "$today_lines" | grep -oE 'Packages that will be upgraded: [^$]*' | head -1 | sed 's/Packages that will be upgraded: //' || true)
installed_list=$(echo "$today_lines" | grep -oE 'Packages that were successfully half-configured[^,]*' | head -1 || true)

# Reboot required?
reboot_needed=false
[[ -f /var/run/reboot-required ]] && reboot_needed=true

# Summary: welche Pakete kamen?
package_summary=$(echo "$today_lines" | grep -oE 'Allowed origins are[^,]*' || true)
upgraded_count=$(echo "$today_lines" | grep -c 'The following packages will be upgraded' || true)

# Building message
if [[ -n "$errors" ]]; then
  msg="Host: $host"$'\n'"Unattended-upgrades heute mit Fehlern:"$'\n'"$errors"
  notify warning "APT upgrade errors" "$msg" "warning,package" 2>/dev/null || true
elif [[ "$reboot_needed" == "true" ]]; then
  msg="Host: $host"$'\n'"Security-Upgrade erfolgreich, aber Reboot erforderlich:"$'\n'"$(cat /var/run/reboot-required.pkgs 2>/dev/null | head -10)"
  notify warning "APT: reboot required" "$msg" "arrows_counterclockwise,package" 2>/dev/null || true
elif echo "$today_lines" | grep -q 'Packages that will be upgraded'; then
  pkgs=$(echo "$today_lines" | grep -A1 'Packages that will be upgraded' | tail -1 | head -c 300)
  msg="Host: $host"$'\n'"Security-Updates installiert:"$'\n'"$pkgs"
  notify info "APT updates installed" "$msg" "package,white_check_mark" 2>/dev/null || true
fi
