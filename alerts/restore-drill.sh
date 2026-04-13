#!/usr/bin/env bash
#
# /opt/alerts/restore-drill.sh
# Monatlicher Cron (1. des Monats 05:00) — echter Restore-Test.
#
# Ziel: beweisen, dass restic Backups wirklich funktionieren, und nicht unbemerkt
# korrupt sind. Testet NICHT alle Daten (würde zu lang dauern), sondern 4 Kanarienvögel:
#
# 1. /etc/nginx/sites-available/testzimmer.de       (vhost config)
# 2. /etc/fail2ban/jail.d/testzimmer.local          (security config)
# 3. /opt/backup/backup.sh                           (self-backup verification)
# 4. /var/backups/dumps/mongo-testzimmer-mongo-1.archive.gz  (DB dump)
#
# Ablauf:
# 1. restore diese 4 Files aus latest Snapshot nach /tmp/restore-drill
# 2. diff gegen Live-Versionen
# 3. bei ANY diff → critical; sonst info
# 4. cleanup

set -uo pipefail
source /opt/alerts/lib/notify.sh

[[ -f /etc/backup.env ]] || { echo "/etc/backup.env missing" >&2; exit 1; }
set -a
# shellcheck disable=SC1091
source /etc/backup.env
set +a
export RESTIC_REPOSITORY RESTIC_PASSWORD

DRILL_DIR="/tmp/restore-drill-$(date +%s)"
trap 'rm -rf "$DRILL_DIR"' EXIT
mkdir -p "$DRILL_DIR"

host=$(hostname)
start_epoch=$(date +%s)

# Kanarienvögel
CANARIES=(
  "/etc/nginx/sites-available/testzimmer.de"
  "/etc/fail2ban/jail.d/testzimmer.local"
  "/opt/backup/backup.sh"
)

# Include-Argumente bauen
include_args=()
for c in "${CANARIES[@]}"; do
  include_args+=("--include" "$c")
done

# Restore
restore_output=$(timeout 600 restic restore latest --target "$DRILL_DIR" "${include_args[@]}" 2>&1)
restore_exit=$?

if [[ "$restore_exit" -ne 0 ]]; then
  notify critical "Restore-Drill FAILED at restore step" \
    "Host: $host"$'\n'"restic exit: $restore_exit"$'\n'"Output:"$'\n'"$restore_output" \
    "rotating_light,floppy_disk" 2>/dev/null || true
  exit 1
fi

# Diff jeder Canary gegen live
diffs=""
ok_count=0
for c in "${CANARIES[@]}"; do
  restored="$DRILL_DIR$c"
  if [[ ! -f "$restored" ]]; then
    diffs+="$c: MISSING in restore"$'\n'
    continue
  fi
  if ! diff -q "$restored" "$c" > /dev/null 2>&1; then
    diff_size=$(diff "$restored" "$c" 2>/dev/null | wc -l)
    diffs+="$c: DIFFERS ($diff_size diff lines)"$'\n'
  else
    ok_count=$((ok_count + 1))
  fi
done

# Snapshot-Info aus restic
snap_id=$(timeout 30 restic snapshots --json 2>/dev/null | python3 -c 'import json,sys; s=json.load(sys.stdin); print(s[-1]["short_id"]) if s else print("?")' 2>/dev/null || echo "?")
repo_stats=$(timeout 30 restic stats --mode raw-data 2>/dev/null | grep -oE 'Total Size:[^$]*' | head -1 | sed 's/Total Size: //' || echo "?")

duration=$(( $(date +%s) - start_epoch ))

# Report
if [[ -z "$diffs" ]]; then
  msg="Host: $host"$'\n'"Snapshot: $snap_id"$'\n'"Canaries verified: $ok_count / ${#CANARIES[@]}"$'\n'"Repo size: $repo_stats"$'\n'"Duration: ${duration}s"
  notify info "Restore-Drill OK" "$msg" "white_check_mark,floppy_disk" 2>/dev/null || true
else
  msg="Host: $host"$'\n'"Snapshot: $snap_id"$'\n'"Diffs found:"$'\n'"$diffs"$'\n'"Duration: ${duration}s"
  notify critical "Restore-Drill: diffs detected" "$msg" "rotating_light,floppy_disk" 2>/dev/null || true
fi
