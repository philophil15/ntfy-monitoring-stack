#!/usr/bin/env bash
#
# /opt/alerts/systemd-notify.sh
# Wird von /etc/systemd/system/ntfy-alert@.service aufgerufen.
# Args: $1 = failed unit name (passed via %i from OnFailure=)
#
# Sendet Critical mit unit-status + letzten Journal-Einträgen.

set -u
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

unit="${1:-unknown}"
host=$(hostname)

# Unit-Status kurz
status=$(systemctl status --no-pager --lines=0 "$unit" 2>&1 | head -5 | tr '\n' ' ')

# Letzte 10 Journal-Zeilen der Unit
log=$(journalctl -u "$unit" --no-pager -n 10 2>&1 | tail -10)

msg="Host: $host"$'\n'"Unit: $unit"$'\n'"Status: $status"$'\n'"Log:"$'\n'"$log"

notify critical "systemd unit failed: $unit" "$msg" "x,gear" 2>/dev/null || true
