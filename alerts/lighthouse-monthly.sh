#!/usr/bin/env bash
#
# /opt/alerts/lighthouse-monthly.sh
# Cron 1. des Monats 06:00 (nach Restore-Drill um 05:00).
# Führt Lighthouse gegen testzimmer.de/de aus, speichert Score-History,
# warnt bei Degradation.

set -uo pipefail
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

STATE_FILE="/var/lib/host-alerts/lighthouse-scores"
mkdir -p "$(dirname "$STATE_FILE")"
touch "$STATE_FILE"

host=$(hostname)
today=$(date +%Y-%m-%d)
url="https://testzimmer.de/de"

# Run lighthouse via container
json_file="/tmp/lh-monthly-${today}.json"
timeout 300 docker run --rm --network host \
  -e CHROME_PATH=/usr/bin/chromium-browser \
  -v /tmp:/out \
  zenika/alpine-chrome:with-node \
  sh -c "npx --yes lighthouse $url --output=json --output-path=/out/$(basename "$json_file") --chrome-flags='--headless --no-sandbox --disable-dev-shm-usage' --quiet" > /dev/null 2>&1

if [[ ! -f "$json_file" ]]; then
  notify warning "Lighthouse scan failed" \
    "Host: $host"$'\n'"URL: $url"$'\n'"JSON output nicht gefunden." \
    "warning,bar_chart" 2>/dev/null || true
  exit 1
fi

# Extract scores
scores=$(python3 -c "
import json
d = json.load(open('$json_file'))
cats = d.get('categories', {})
for k in ['performance', 'accessibility', 'best-practices', 'seo']:
    s = round(cats.get(k, {}).get('score', 0) * 100)
    print(f'{k}={s}')
" 2>/dev/null)

if [[ -z "$scores" ]]; then
  notify warning "Lighthouse parse failed" \
    "Host: $host"$'\n'"Konnte Scores aus JSON nicht lesen." \
    "warning,bar_chart" 2>/dev/null || true
  exit 1
fi

# Parse individual scores
perf=$(echo "$scores" | grep performance | cut -d= -f2)
a11y=$(echo "$scores" | grep accessibility | cut -d= -f2)
bp=$(echo "$scores" | grep best-practices | cut -d= -f2)
seo=$(echo "$scores" | grep seo | cut -d= -f2)

# Save to history
echo "${today}|${perf}|${a11y}|${bp}|${seo}" >> "$STATE_FILE"

# Compare with last month
prev_line=$(tail -2 "$STATE_FILE" | head -1)
if [[ -n "$prev_line" && "$prev_line" != "${today}|"* ]]; then
  IFS='|' read -r prev_date prev_perf prev_a11y prev_bp prev_seo <<< "$prev_line"
  perf_diff=$((perf - prev_perf))
  a11y_diff=$((a11y - prev_a11y))

  degraded=false
  [[ "$perf_diff" -le -5 ]] && degraded=true
  [[ "$a11y_diff" -le -3 ]] && degraded=true
fi

# LCP detail
lcp=$(python3 -c "
import json
d = json.load(open('$json_file'))
v = d.get('audits',{}).get('largest-contentful-paint',{}).get('displayValue','?')
print(v)
" 2>/dev/null)

# Message
msg="Lighthouse Scan ($today)"$'\n'
msg+="URL: $url"$'\n\n'
msg+="Performance:   $perf"
[[ -n "${perf_diff:-}" ]] && msg+=" (${perf_diff:+${perf_diff>0?+:}$perf_diff})"
msg+=$'\n'
msg+="Accessibility: $a11y"
[[ -n "${a11y_diff:-}" ]] && msg+=" (${a11y_diff:+${a11y_diff>0?+:}$a11y_diff})"
msg+=$'\n'
msg+="Best Practice: $bp"$'\n'
msg+="SEO:           $seo"$'\n'
msg+="LCP:           $lcp"

if [[ "${degraded:-false}" == "true" ]]; then
  notify warning "Lighthouse DEGRADATION" "$msg" "warning,bar_chart" 2>/dev/null || true
else
  notify info "Lighthouse: Perf $perf, A11y $a11y" "$msg" "bar_chart,white_check_mark" 2>/dev/null || true
fi

# Cleanup temp JSON
rm -f "$json_file"
