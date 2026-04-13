#!/usr/bin/env bash
#
exec 9>/var/lib/host-alerts/event-monitor.lock
flock -n 9 || exit 0
# /opt/alerts/event-monitor.sh
# Cron-Poller (1 Min) — vergleicht docker container state gegen vorherigen Lauf,
# alarmiert bei: Container died (non-zero exit), OOM kill, Restart-Loop.
#
# State in /var/lib/host-alerts/container-state (eine Zeile pro Container).
# Cooldown-State in /var/lib/host-alerts/event-cooldown (verhindert Spam).

set -euo pipefail
source /opt/alerts/lib/notify.sh

STATE_DIR="/var/lib/host-alerts"
STATE_FILE="$STATE_DIR/container-state"
COOLDOWN_FILE="$STATE_DIR/event-cooldown"
COOLDOWN_SECONDS=3600   # 1 Stunde Cooldown pro (container, alert_type)

# Container, die NICHT überwacht werden (Self-Loop vermeiden, etc.)
SKIP_CONTAINERS=("ntfy")

# Images die bei "new container" nicht alarmieren sollen (temp Lighthouse etc.)
SKIP_IMAGES=("zenika/alpine-chrome")

mkdir -p "$STATE_DIR"
touch "$STATE_FILE" "$COOLDOWN_FILE"

host=$(hostname)
now=$(date +%s)

# notify_safe — fail-tolerant Wrapper für notify (curl-Fehler killen das Script nicht)
notify_safe() {
  notify "$@" 2>/dev/null || logger -t event-monitor "notify failed: $*"
}

is_skipped() {
  local img="${2:-}"
  local name="$1"
  local skip
  for skip in "${SKIP_CONTAINERS[@]}"; do
    [[ "$name" == "$skip" ]] && return 0
  done
  return 1
}

# --- Cooldown Helpers ---
in_cooldown() {
  local key="$1"
  local last
  last=$(grep -F "${key}|" "$COOLDOWN_FILE" 2>/dev/null | tail -1 | awk -F'|' '{print $2}')
  [[ -z "$last" ]] && return 1
  local elapsed=$((now - last))
  [[ "$elapsed" -lt "$COOLDOWN_SECONDS" ]]
}

mark_cooldown() {
  local key="$1"
  # Remove old entry, append new
  grep -vF "${key}|" "$COOLDOWN_FILE" > "${COOLDOWN_FILE}.new" 2>/dev/null || true
  echo "${key}|${now}" >> "${COOLDOWN_FILE}.new"
  mv "${COOLDOWN_FILE}.new" "$COOLDOWN_FILE"
}

# --- Snapshot current state ---
# Format: name|status|exit_code|restart_count|oom_killed|image
# Container die seit > 7 Tagen exited sind werden ignoriert (Zombies).
new_state=""
STALE_SECONDS=$((7*86400))
while IFS= read -r name; do
  [[ -z "$name" ]] && continue
  line=$(docker inspect --format '{{.Name}}|{{.State.Status}}|{{.State.ExitCode}}|{{.RestartCount}}|{{.State.OOMKilled}}|{{.Config.Image}}|{{.State.FinishedAt}}' "$name" 2>/dev/null || true)
  [[ -z "$line" ]] && continue
  # Strip leading slash from container name
  line="${line#/}"

  # Extract FinishedAt and skip old exited containers
  IFS='|' read -r _n status _e _r _o _i finished_at <<< "$line"
  if [[ "$status" =~ ^(exited|dead)$ && -n "$finished_at" && "$finished_at" != "0001-01-01T00:00:00Z" ]]; then
    finished_epoch=$(date -d "$finished_at" +%s 2>/dev/null || echo 0)
    now_epoch=$(date +%s)
    if [[ "$finished_epoch" -gt 0 && $((now_epoch - finished_epoch)) -gt "$STALE_SECONDS" ]]; then
      continue  # zombie, ignore
    fi
  fi

  # Strip finished_at from persisted line (6 fields only, backward compatible)
  persist_line="${line%|*}"
  new_state+="${persist_line}"$'\n'
done < <(docker ps -a --format '{{.Names}}')

# --- Read previous state into associative arrays ---
declare -A prev_status prev_exit prev_restart prev_oom prev_image
while IFS='|' read -r name status exit_code restart_count oom_killed image; do
  [[ -z "$name" ]] && continue
  prev_status["$name"]="$status"
  prev_exit["$name"]="$exit_code"
  prev_restart["$name"]="$restart_count"
  prev_oom["$name"]="$oom_killed"
  prev_image["$name"]="$image"
done < "$STATE_FILE"

# --- Compare and alert ---
while IFS='|' read -r name status exit_code restart_count oom_killed image; do
  [[ -z "$name" ]] && continue

  # Skip excluded containers (e.g. ntfy itself)
  is_skipped "$name" "$image" && continue

  # New container? (not in prev state) → info alert + track
  if [[ -z "${prev_status[$name]:-}" ]]; then
    # Nur alarmieren wenn es nicht der allererste Run ist (prev state leer = bootstrap)
    if [[ -s "$STATE_FILE" ]]; then
      notify_safe info "New container: $name" \
        "Host: $host"$'\n'"Image: $image"$'\n'"Status: $status"$'\n'"Ein neuer Container wurde gestartet." \
        "new,whale"
    fi
    continue
  fi

  old_status="${prev_status[$name]}"
  old_exit="${prev_exit[$name]}"
  old_restart="${prev_restart[$name]}"
  old_oom="${prev_oom[$name]}"

  # 1) Container DIED with non-zero exit
  #    Trigger: status changed FROM running TO exited/dead AND exit_code != 0
  if [[ "$status" =~ ^(exited|dead)$ && "$old_status" == "running" && "$exit_code" != "0" ]]; then
    key="died:${name}"
    if ! in_cooldown "$key"; then
      notify_safe critical "Container died: $name" \
        "Host: $host"$'\n'"Image: $image"$'\n'"Status: $status"$'\n'"Exit: $exit_code"$'\n'"Logs: docker logs --tail 50 $name" \
        "skull,whale"
      mark_cooldown "$key"
    fi
  fi

  # 2) OOM Kill
  if [[ "$oom_killed" == "true" && "$old_oom" != "true" ]]; then
    key="oom:${name}"
    if ! in_cooldown "$key"; then
      notify_safe critical "OOM kill: $name" \
        "Host: $host"$'\n'"Image: $image"$'\n'"Container vom Kernel wegen Out-Of-Memory beendet"$'\n'"Logs: docker logs --tail 50 $name" \
        "rotating_light,whale"
      mark_cooldown "$key"
    fi
  fi

  # 3) Restart-Loop: restart_count um >= 3 in einem Poll-Intervall (1 Min)
  if [[ "$restart_count" -gt "$old_restart" ]]; then
    delta=$((restart_count - old_restart))
    if [[ "$delta" -ge 3 ]]; then
      key="restartloop:${name}"
      if ! in_cooldown "$key"; then
        notify_safe warning "Restart loop: $name" \
          "Host: $host"$'\n'"Image: $image"$'\n'"Restarts in letzten 60s: $delta"$'\n'"Total restart count: $restart_count"$'\n'"Logs: docker logs --tail 50 $name" \
          "warning,whale"
        mark_cooldown "$key"
      fi
    fi
  fi

  # 4) Container is back to running after being exited/dead → recovery info (no cooldown)
  if [[ "$status" == "running" && "$old_status" =~ ^(exited|dead)$ ]]; then
    notify_safe info "Container recovered: $name" \
      "Host: $host"$'\n'"Image: $image"$'\n'"Vorheriger Status: $old_status" \
      "white_check_mark,whale"
  fi
done <<< "$new_state"

# --- Persist new state ---
printf '%s' "$new_state" > "${STATE_FILE}.new" && mv "${STATE_FILE}.new" "$STATE_FILE"

# --- Cleanup cooldowns older than 24h ---
if [[ -s "$COOLDOWN_FILE" ]]; then
  cutoff=$((now - 86400))
  awk -F'|' -v c="$cutoff" '$2 >= c' "$COOLDOWN_FILE" > "${COOLDOWN_FILE}.new" || true
  mv "${COOLDOWN_FILE}.new" "$COOLDOWN_FILE"
fi
