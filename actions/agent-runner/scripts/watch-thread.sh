#!/usr/bin/env bash
# watch-thread.sh <pid> [thread-id]
# Prints a thread's progress while <pid> runs: new messages, status changes and
# quiet reminders, then a final status. Without a thread ID it watches the
# first project thread missing from the file AR_KNOWN_THREADS names: the thread
# the start command creates. Polls every AR_POLL_SECONDS (default 30) and
# reminds after AR_QUIET_SECONDS (default 300) without news. Always exits 0, so
# watching never fails a run.
set -uo pipefail
pid=$1
thread=${2:-}
interval=${AR_POLL_SECONDS:-30}
quiet=${AR_QUIET_SECONDS:-300}
case $quiet in '' | *[!0-9]*) quiet=300 ;; esac
waiting=0
previous_status=
last_message=
last_status=
seen="$AR_DIR/seen-messages"
touch "$seen"

report() {
  local show msg key stamp prefix now status count silence duration
  now=$(date +%s)
  last_message=${last_message:-$now}
  last_status=${last_status:-$now}
  stamp=$(date -u +%H:%M:%S)
  if [ -z "$thread" ]; then
    thread=$(t3 thread list --project . --base-dir "$T3_BASE" --json 2> /dev/null |
      jq -r '.[].threadId // empty' 2> /dev/null |
      grep -vxFf "${AR_KNOWN_THREADS:-/dev/null}" | head -n 1) || thread=
    if [ -z "$thread" ]; then
      if [ "$waiting" -eq 0 ]; then
        echo "[agent-runner] waiting for the thread"
        waiting=1
      fi
      if [ "${1:-}" = final ]; then
        printf '%s · thread unavailable\n' "$stamp"
      fi
      return
    fi
    echo "[agent-runner] watching thread $thread"
  fi
  show=$(t3 thread show "$thread" --messages 50 --base-dir "$T3_BASE" --json 2> /dev/null) || show='{}'
  while IFS= read -r msg; do
    key=$(printf '%s' "$msg" | cksum)
    grep -qxF "$key" "$seen" && continue
    printf '%s\n' "$key" >> "$seen"
    last_message=$now
    prefix="$stamp │ "
    [ "$(jq -r '.role' <<< "$msg")" = user ] && prefix="$stamp ▶ prompt: "
    # Prefix every physical line, including CR-separated lines, so agent text
    # cannot start a GitHub workflow command.
    jq -r --arg prefix "$prefix" '
      .text | gsub("\r\n?"; "\n") | split("\n") | to_entries[] |
      (if .key == 0 then $prefix else "         │ " end) + .value
    ' <<< "$msg"
  done < <(jq -c '.messages[]?' <<< "$show" 2> /dev/null)
  status=$(jq -r '.thread.status // "unknown" | gsub("[\r\n]"; " ")' <<< "$show" 2> /dev/null) || status=unknown
  count=$(jq -r '.thread.itemCount // "?" | tostring | gsub("[\r\n]"; " ")' <<< "$show" 2> /dev/null) || count='?'
  silence=$((now - last_message))
  if [ "${1:-}" = final ] || [ "$status" != "$previous_status" ]; then
    printf '%s · %s, %s items\n' "$stamp" "$status" "$count"
    last_status=$now
  elif [ "$silence" -ge "$quiet" ] && [ "$((now - last_status))" -ge "$quiet" ]; then
    duration="$silence sec"
    if [ "$silence" -ge 60 ]; then duration="$((silence / 60)) min"; fi
    printf '%s · still %s, no new messages for %s (%s items)\n' "$stamp" "$status" "$duration" "$count"
    last_status=$now
  fi
  previous_status=$status
}

while kill -0 "$pid" 2> /dev/null; do
  report
  for _ in $(seq "$interval"); do
    kill -0 "$pid" 2> /dev/null || break
    sleep 1
  done
done
report final
exit 0
