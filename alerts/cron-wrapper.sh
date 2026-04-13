#!/usr/bin/env bash
#
# /opt/alerts/cron-wrapper.sh
# Wrapper für beliebige Cron-Befehle. Sendet ntfy-Alert wenn der Befehl non-zero exit hat.
#
# Usage in cron:
#   * * * * * root /opt/alerts/cron-wrapper.sh "job-name" /path/to/script.sh [args...]
#
# Der Wrapper:
# 1. Führt den Befehl aus
# 2. Bei non-zero exit → warning push mit output-Snippet
# 3. Stdout/stderr werden normal weitergeleitet

name="${1:?usage: cron-wrapper.sh <name> <command> [args...]}"
shift

output=$("$@" 2>&1)
exit_code=$?

if [[ "$exit_code" -ne 0 ]]; then
  source /opt/alerts/lib/notify.sh 2>/dev/null || exit "$exit_code"
  snippet=$(echo "$output" | tail -10)
  notify warning "Cron failed: $name" \
    "Host: $(hostname)"$'\n'"Exit: $exit_code"$'\n'"Command: $*"$'\n'"Output (last 10 lines):"$'\n'"$snippet" \
    "warning,clock" 2>/dev/null || true
fi

# Output trotzdem ausgeben (für Cron-Log)
[[ -n "$output" ]] && echo "$output"
exit "$exit_code"
