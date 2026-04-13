#!/usr/bin/env bash
# /opt/alerts/lib/notify.sh — sourceable ntfy notification helper
#
# Usage:
#   source /opt/alerts/lib/notify.sh
#   notify <critical|warning|info> <title> <message> [tags]
#
# Reads /etc/ntfy.env for credentials. Silently no-ops if file missing.
#
# Fallback: wenn self-hosted ntfy nicht antwortet und $NTFY_FALLBACK_URL + $NTFY_FALLBACK_TOPIC
# gesetzt sind, wird zusätzlich dorthin publisht (public ntfy.sh als Backup-Kanal).

notify() {
  local priority="${1:?priority required}"
  local title="${2:?title required}"
  local message="${3:?message required}"
  local tags="${4:-}"

  [[ -f /etc/ntfy.env ]] || { echo "notify: /etc/ntfy.env missing" >&2; return 1; }

  local NTFY_URL NTFY_USER NTFY_PASSWORD
  local NTFY_TOPIC_CRITICAL NTFY_TOPIC_WARNING NTFY_TOPIC_INFO
  local NTFY_FALLBACK_URL NTFY_FALLBACK_TOPIC
  # Source WITHOUT set -a: variables stay local, not exported to child processes (H2 fix)
  source /etc/ntfy.env

  local topic prio_num
  case "$priority" in
    critical) topic="$NTFY_TOPIC_CRITICAL"; prio_num=5 ;;
    warning)  topic="$NTFY_TOPIC_WARNING";  prio_num=4 ;;
    info)     topic="$NTFY_TOPIC_INFO";     prio_num=2 ;;
    *)        echo "notify: unknown priority '$priority'" >&2; return 1 ;;
  esac

  # Primär: self-hosted ntfy
  if curl -sf --max-time 10 \
      -u "$NTFY_USER:$NTFY_PASSWORD" \
      -H "Title: $title" \
      -H "Priority: $prio_num" \
      -H "Tags: $tags" \
      -d "$message" \
      "$NTFY_URL/$topic" > /dev/null; then
    return 0
  fi

  # Primär-Fail → Fallback auf public ntfy.sh (falls konfiguriert)
  if [[ -n "${NTFY_FALLBACK_URL:-}" && -n "${NTFY_FALLBACK_TOPIC:-}" ]]; then
    local fb_msg="[FALLBACK — self-hosted ntfy down]"$'\n'"Priority: $priority"$'\n'"Title: $title"$'\n\n'"$message"
    curl -sf --max-time 10 \
      -H "Title: [BACKUP] $title" \
      -H "Priority: $prio_num" \
      -H "Tags: $tags,warning" \
      -d "$fb_msg" \
      "$NTFY_FALLBACK_URL/$NTFY_FALLBACK_TOPIC" > /dev/null || return 1
    return 0
  fi

  return 1
}
