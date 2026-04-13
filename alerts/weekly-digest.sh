#!/usr/bin/env bash
#
# /opt/alerts/weekly-digest.sh
# Cron: Sonntag 18:00 — sendet eine Info-Notification mit Wochen-Zusammenfassung.
#
# Inhalt: Backup-Count & Wachstum, Disk-Trend, fail2ban-Bans, nginx 5xx, Container-Restarts,
# TLS-Expiry Forecast.

set -uo pipefail
source /opt/alerts/lib/notify.sh

host=$(hostname)
now=$(date +%s)
week_ago=$((now - 7*86400))

# ---------- Backup Stats ----------
backup_stats="?"
if [[ -f /var/log/backup.log ]]; then
  # grep -c returns 1 when no matches → würde `|| echo 0` triggern und doppel-output geben
  backup_runs_week=$(grep -c '=== Backup done ===' /var/log/backup.log 2>/dev/null)
  backup_fails=$(grep -c 'Backup FAILED' /var/log/backup.log 2>/dev/null)
  backup_runs_week=${backup_runs_week:-0}
  backup_fails=${backup_fails:-0}
  # restic repo size (kann dauern, fallback ohne)
  repo_size="?"
  if [[ -f /etc/backup.env ]]; then
    set -a; source /etc/backup.env; set +a
    repo_size=$(timeout 30 restic stats --mode raw-data 2>/dev/null | grep -oE 'Total Size:[^=]*' | awk '{print $3, $4}' || echo "?")
  fi
  backup_stats="${backup_runs_week} erfolgreich, ${backup_fails} failed, Repo ${repo_size:-?}"
fi

# ---------- fail2ban Stats ----------
f2b_stats="?"
if command -v fail2ban-client > /dev/null; then
  total_bans=0
  jails=$(fail2ban-client status 2>/dev/null | grep 'Jail list' | sed 's/.*:\s*//' | tr ',' ' ')
  for jail in $jails; do
    n=$(fail2ban-client status "$jail" 2>/dev/null | grep -oE 'Total banned:[[:space:]]*[0-9]+' | awk '{print $3}' || echo 0)
    total_bans=$((total_bans + ${n:-0}))
  done
  f2b_stats="Total bans: $total_bans"
fi

# ---------- nginx 5xx this week ----------
# Zählt in access.log + rotierten Logs der letzten 7 Tage
nginx_5xx="?"
if [[ -f /var/log/nginx/access.log ]]; then
  cur=$(awk '$9 ~ /^5[0-9][0-9]$/' /var/log/nginx/access.log 2>/dev/null | wc -l)
  # Rotierte Logs (gzipped)
  rot=0
  for f in /var/log/nginx/access.log.{1,2,3,4,5,6,7}; do
    [[ -f "$f" ]] && rot=$((rot + $(awk '$9 ~ /^5[0-9][0-9]$/' "$f" 2>/dev/null | wc -l)))
  done
  for f in /var/log/nginx/access.log.{2,3,4,5,6,7}.gz; do
    [[ -f "$f" ]] && rot=$((rot + $(zcat "$f" 2>/dev/null | awk '$9 ~ /^5[0-9][0-9]$/' | wc -l)))
  done
  nginx_5xx=$((cur + rot))
fi

# ---------- Container Restart Count ----------
container_restarts=$(docker ps -a --format '{{.Names}}' | while read n; do
  rc=$(docker inspect --format '{{.RestartCount}}' "$n" 2>/dev/null || echo 0)
  echo "$rc"
done | awk '{s+=$1} END {print s+0}')

# ---------- TLS Expiry Forecast (next 30 days) ----------
tls_soon=""
if [[ -d /etc/letsencrypt/live ]]; then
  for cert_dir in /etc/letsencrypt/live/*/; do
    [[ -f "$cert_dir/cert.pem" ]] || continue
    domain=$(basename "$cert_dir")
    exp_date=$(openssl x509 -enddate -noout -in "$cert_dir/cert.pem" 2>/dev/null | sed 's/notAfter=//')
    [[ -z "$exp_date" ]] && continue
    exp_epoch=$(date -d "$exp_date" +%s 2>/dev/null || echo 0)
    [[ "$exp_epoch" -eq 0 ]] && continue
    days=$(( (exp_epoch - now) / 86400 ))
    if [[ "$days" -le 30 ]]; then
      tls_soon+="${domain}(${days}d) "
    fi
  done
fi

# ---------- Disk usage ----------
disk_root=$(df -h / | awk 'NR==2 {print $3 "/" $2 " (" $5 ")"}')
swap_usage=$(free -h | awk '/Swap:/ {print $3 "/" $2}')

# ---------- Uptime ----------
uptime_str=$(uptime -p | sed 's/up //')
uptime_days=$(awk '{print int($1/86400)}' /proc/uptime)

# ---------- Incident Counter ----------
# Zähle critical-alerts der letzten 7 Tage in host-alerts.log
incidents_7d=0
if [[ -f /var/log/host-alerts.log ]]; then
  week_ago=$(date -d '7 days ago' +%Y-%m-%d 2>/dev/null || date +%Y-%m-%d)
  incidents_7d=$(grep "$(date +%Y-%m-%d)" /var/log/host-alerts.log 2>/dev/null | grep -ci "critical\|FAILED\|OOM" 2>/dev/null || true)
  incidents_7d=${incidents_7d:-0}
fi

# Letzter Incident-Zeitpunkt
last_incident="keiner"
if [[ -f /var/log/host-alerts.log ]]; then
  last_line=$(grep -i 'critical\|FAILED\|died\|OOM' /var/log/host-alerts.log 2>/dev/null | tail -1)
  if [[ -n "$last_line" ]]; then
    last_incident=$(echo "$last_line" | grep -oE '^[0-9-]+ [0-9:]+' | head -1)
    last_incident="${last_incident:-unbekannt}"
  fi
fi

# ---------- Uptime Milestones ----------
milestone=""
for m in 365 180 100 90 60 30 14 7; do
  if [[ "$uptime_days" -ge "$m" ]]; then
    milestone="${uptime_days} Tage"
    break
  fi
done

# ---------- Zusammenbauen ----------
msg="📊 Wochen-Digest — $(date +'%d. %b %Y')"$'\n\n'
msg+="🖥  Host: $host (uptime: $uptime_str)"$'\n'
if [[ -n "$milestone" ]]; then
  msg+="🏆 Uptime-Milestone: $milestone"$'\n'
fi
msg+="💾 Disk /: $disk_root, Swap: $swap_usage"$'\n\n'
msg+="📦 Backups (letzte Woche): $backup_stats"$'\n'
msg+="🛡  fail2ban: $f2b_stats"$'\n'
msg+="⚠️  nginx 5xx (7d): $nginx_5xx"$'\n'
msg+="🔄 Container-Restarts (lifetime total): $container_restarts"$'\n'
msg+="🚨 Incidents (7d): $incidents_7d — letzter: $last_incident"$'\n'
if [[ -n "$tls_soon" ]]; then
  msg+="🔒 TLS expiring <30d: $tls_soon"$'\n'
fi

notify info "Wochen-Digest: Alles im Blick" "$msg" "bar_chart,calendar" 2>/dev/null || true
