#!/usr/bin/env bash
#
# /opt/alerts/daily-health.sh
# Cron 09:00 — sendet Info-Heartbeat mit Container-Übersicht.
#
# Inhalt: Anzahl running, exited, restarting, unhealthy + Liste der unhealthy/exited Container.

set -euo pipefail
source /opt/alerts/lib/notify.sh

host=$(hostname)

# Counts
total=$(docker ps -a -q | wc -l)
running=$(docker ps -q --filter status=running | wc -l)
exited=$(docker ps -a -q --filter status=exited | wc -l)
restarting=$(docker ps -q --filter status=restarting | wc -l)

# Health-Probe: nur Container die explizit healthcheck definiert haben
unhealthy_list=$(docker ps -a --filter health=unhealthy --format '{{.Names}}' | tr '\n' ',' | sed 's/,$//')
healthy_count=$(docker ps -q --filter health=healthy | wc -l)
unhealthy_count=$(docker ps -a -q --filter health=unhealthy | wc -l)

# Liste der nicht-running Container (außer absichtlich gestoppte wie deploy-paperless)
problem_list=$(docker ps -a --filter status=exited --filter status=dead --format '{{.Names}} ({{.Status}})' | head -10 | tr '\n' '|' | sed 's/|/, /g; s/, $//')

# Disk snapshot
root_pct=$(df -P / | awk 'NR==2 {print $5}')
docker_pct=$(df -P /var/lib/docker 2>/dev/null | awk 'NR==2 {print $5}')

# TLS-Expiry: alle Let's Encrypt certs prüfen, warnt bei <14 Tage Restlaufzeit
tls_warnings=""
tls_critical=""
TLS_WARN_DAYS=14
TLS_CRIT_DAYS=5
if [[ -d /etc/letsencrypt/live ]]; then
  for cert_dir in /etc/letsencrypt/live/*/; do
    [[ -f "$cert_dir/cert.pem" ]] || continue
    domain=$(basename "$cert_dir")
    exp_date=$(openssl x509 -enddate -noout -in "$cert_dir/cert.pem" 2>/dev/null | sed 's/notAfter=//')
    [[ -z "$exp_date" ]] && continue
    exp_epoch=$(date -d "$exp_date" +%s 2>/dev/null || echo 0)
    now_epoch=$(date +%s)
    [[ "$exp_epoch" -eq 0 ]] && continue
    days_left=$(( (exp_epoch - now_epoch) / 86400 ))
    if [[ "$days_left" -le "$TLS_CRIT_DAYS" ]]; then
      tls_critical+="${domain}(${days_left}d) "
    elif [[ "$days_left" -le "$TLS_WARN_DAYS" ]]; then
      tls_warnings+="${domain}(${days_left}d) "
    fi
  done
fi

# Letzter Backup-Snapshot (Timestamp + Staleness-Check)
last_backup="?"
backup_stale=false
backup_age_hours="?"
if [[ -f /var/log/backup.log ]]; then
  last_done=$(grep -E '=== Backup done ===' /var/log/backup.log | tail -1 | awk '{print $1}' | tr -d '[]')
  if [[ -n "$last_done" ]]; then
    last_backup="$last_done"
    # Age in hours
    last_epoch=$(date -d "$last_done" +%s 2>/dev/null || echo 0)
    now_epoch=$(date +%s)
    if [[ "$last_epoch" -gt 0 ]]; then
      backup_age_hours=$(( (now_epoch - last_epoch) / 3600 ))
      # >26h stale: gibt genug Puffer für ±1h cron drift
      [[ "$backup_age_hours" -gt 26 ]] && backup_stale=true
    fi
  fi
fi

# fail2ban Tages-Stats
f2b_today="?"
if [[ -f /var/log/fail2ban.log ]]; then
  today=$(date +%Y-%m-%d)
  f2b_total=$(grep -c "^${today}.*\] Ban " /var/log/fail2ban.log 2>/dev/null || true)
  f2b_total=${f2b_total:-0}
  f2b_jails=$(grep "^${today}.*\] Ban " /var/log/fail2ban.log 2>/dev/null | grep -oE '\[[a-z-]+\]' | sort | uniq -c | sort -rn | head -5 | awk '{printf "%s(%s) ", $2, $1}' | sed 's/\[//g; s/\]//g')
  f2b_today="${f2b_total} Bans — ${f2b_jails:-keine}"
fi

# Bauen
msg="Host: $host"$'\n'
msg+="Container: $running running / $exited exited / $restarting restarting (total $total)"$'\n'
msg+="Healthchecks: $healthy_count healthy / $unhealthy_count unhealthy"$'\n'
msg+="Disk: / $root_pct, /var/lib/docker $docker_pct"$'\n'
msg+="Letzter Backup-Lauf: $last_backup (vor ${backup_age_hours}h)"$'\n'
msg+="fail2ban heute: $f2b_today"

if [[ "$backup_stale" == "true" ]]; then
  msg+=$'\n'"🚨 BACKUP STALE — seit ${backup_age_hours}h kein erfolgreicher Backup-Lauf!"
fi
if [[ -n "$tls_critical" ]]; then
  msg+=$'\n'"🚨 TLS CRITICAL (≤${TLS_CRIT_DAYS}d): ${tls_critical}"
fi
if [[ -n "$tls_warnings" ]]; then
  msg+=$'\n'"⚠ TLS expiring soon (≤${TLS_WARN_DAYS}d): ${tls_warnings}"
fi
if [[ -n "$unhealthy_list" ]]; then
  msg+=$'\n'"⚠ Unhealthy: $unhealthy_list"
fi
if [[ -n "$problem_list" ]]; then
  msg+=$'\n'"⏹ Exited: $problem_list"
fi

# Eskalation (Priorität: critical > warning > info):
# - backup stale ODER TLS critical → warning (wir haben keinen critical Daily-Health)
# - sonst unhealthy/restarting/TLS warning → warning
# - sonst info
if [[ "$backup_stale" == "true" || -n "$tls_critical" ]]; then
  notify warning "Daily Health: URGENT" "$msg" "rotating_light,clipboard"
elif [[ "$unhealthy_count" -gt 0 || "$restarting" -gt 0 || -n "$tls_warnings" ]]; then
  notify warning "Daily Health: $unhealthy_count unhealthy" "$msg" "warning,clipboard"
else
  notify info "Daily Health: alles grün" "$msg" "white_check_mark,clipboard"
fi
