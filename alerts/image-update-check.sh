#!/usr/bin/env bash
#
# /opt/alerts/image-update-check.sh
# Prüft welche laufenden Container ein Update-fähiges Image haben.
# Keine automatische Aktualisierung — nur Report.
#
# Vergleich: aktueller Image-Digest (lokal) vs. remote digest für selben Tag,
# filtered auf die Plattform des Hosts (arm64/aarch64 in unserem Fall).

set -uo pipefail

HOST_ARCH=$(arch)
case "$HOST_ARCH" in
  aarch64) PLATFORM_ARCH="arm64" ;;
  x86_64)  PLATFORM_ARCH="amd64" ;;
  *)       PLATFORM_ARCH="$HOST_ARCH" ;;
esac

# Explizit überspringen: locally built images (haben kein remote), dangerous images
SKIP_IMAGES=(
  "testzimmer-app"
  "letushelp-website-app"
  "fourxl-payload-prod-payload"
  "greenspot-app"
  "deploy-admin-center"
)

is_skipped() {
  local img="$1"
  for skip in "${SKIP_IMAGES[@]}"; do
    [[ "$img" == "$skip"* ]] && return 0
  done
  return 1
}

# Sammle unique images aus laufenden Containern
images=$(docker ps --format '{{.Image}}' | sort -u)

printf '%-55s %-12s %s\n' "IMAGE" "STATUS" "NOTES"
printf '%-55s %-12s %s\n' "-----" "------" "-----"

updates_available=0
total_checked=0

while read -r img; do
  [[ -z "$img" ]] && continue
  if is_skipped "$img"; then
    printf '%-55s %-12s %s\n' "$img" "SKIP" "(locally built)"
    continue
  fi

  total_checked=$((total_checked + 1))

  # Local digest via RepoDigests (ist das manifest-digest des gepullten variant)
  local_digest=$(docker image inspect "$img" --format '{{index .RepoDigests 0}}' 2>/dev/null | sed 's/.*@//')
  if [[ -z "$local_digest" || "$local_digest" == '<no value>' ]]; then
    printf '%-55s %-12s %s\n' "$img" "NO_LOCAL" "no RepoDigests"
    continue
  fi

  # Remote manifest inspect (kann 30s dauern bei langsamen registries)
  remote_raw=$(timeout 30 docker manifest inspect --verbose "$img" 2>&1)
  if [[ $? -ne 0 ]]; then
    printf '%-55s %-12s %s\n' "$img" "NO_REMOTE" "manifest inspect failed"
    continue
  fi

  # Pick digest for our platform
  remote_digest=$(echo "$remote_raw" | python3 -c "
import json, sys
try:
    d = json.load(sys.stdin)
    entries = d if isinstance(d, list) else [d]
    for e in entries:
        desc = e.get('Descriptor', {})
        plat = desc.get('platform', {})
        if plat.get('architecture') == '$PLATFORM_ARCH' and plat.get('os') == 'linux':
            print(desc.get('digest', ''))
            break
except Exception as ex:
    pass
" 2>/dev/null)

  if [[ -z "$remote_digest" ]]; then
    printf '%-55s %-12s %s\n' "$img" "NO_ARCH" "no $PLATFORM_ARCH variant"
    continue
  fi

  if [[ "$local_digest" == "$remote_digest" ]]; then
    printf '%-55s %-12s %s\n' "$img" "UP_TO_DATE" ""
  else
    printf '%-55s %-12s %s\n' "$img" "UPDATE" "new: ${remote_digest:7:12}..."
    updates_available=$((updates_available + 1))
  fi
done <<< "$images"

echo
echo "Checked: $total_checked images"
echo "Updates available: $updates_available"

# Notify if any updates
if [[ $updates_available -gt 0 && -f /etc/ntfy.env ]]; then
  source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0
  notify info "Docker images: $updates_available updates available" \
    "Host: $(hostname)"$'\n'"$updates_available von $total_checked Images haben Updates. Manuell prüfen vor Upgrade (DB-Images besonders)."$'\n'"Run /opt/alerts/image-update-check.sh für Details." \
    "package,arrows_counterclockwise" 2>/dev/null || true
fi
