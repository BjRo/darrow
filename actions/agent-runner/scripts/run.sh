#!/usr/bin/env bash
# run.sh: the Agent runner's session step.
#
# Starts a session, or sends a follow-up when AR_SESSION_ID is set, and writes
# the action outputs. It exits 0 even when the run fails, so the action can
# collect evidence first; the action's last step fails on `failed`, `waiting`
# or a missing state.
#
# The first start in a job installs the CLIs, applies the T3 managed policy,
# configures the provider and starts `t3 serve`. Later calls in the same job
# reuse that server. Inputs arrive as AR_* variables from action.yml.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd -P)
AR_DIR=${AR_DIR:-${RUNNER_TEMP:?}/agent-runner}
T3_BASE=${T3_BASE:-$AR_DIR/t3}
export AR_DIR T3_BASE DO_NOT_TRACK=1
private=$AR_DIR/private
mkdir -p "$AR_DIR/sessions" "$AR_DIR/calls"
(umask 077 && mkdir -p "$private")

# Tested T3 CLI version for this runner release.
default_t3_version=0.1.13
default_deadline_minutes=180
default_max_follow_ups=3
max_output_bytes=60000

call=$(($(find "$AR_DIR/calls" -mindepth 1 -maxdepth 1 -type d | wc -l) + 1))
call_dir=$AR_DIR/calls/$call
mkdir -p "$call_dir"

session=${AR_SESSION_ID:-}
state=
failure=
response=
result=
question=

log() { echo "[agent-runner] $*"; }

put() {
  local delimiter
  delimiter="AR_$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')"
  printf '%s<<%s\n%s\n%s\n' "$1" "$delimiter" "$2" "$delimiter" >> "${GITHUB_OUTPUT:-/dev/null}"
}

clip() { printf '%s' "$1" | head -c "$max_output_bytes"; }

finish() {
  state=$1
  failure=${2:-}
  put state "$state"
  put session-id "$session"
  put response "$(clip "$response")"
  put result "$result"
  put failure "$failure"
  put pending-question "$question"
  put call-dir "$call_dir"
  log "state: $state${session:+, session $session}"
  [ -z "$failure" ] || log "failure: $(printf '%s' "$failure" | tr '\r\n' '  ')"
  if [ -n "$session" ] && [ -d "$AR_DIR/sessions/$session" ]; then
    echo "$state" > "$AR_DIR/sessions/$session/state"
  fi
  exit 0
}

is_count() { case $1 in '' | *[!0-9]*) return 1 ;; esac }

# Prints a value with a default, for inputs that are empty unless the caller
# sets them.
or_default() { if [ -n "$1" ]; then echo "$1"; else echo "$2"; fi; }

write_schema() {
  [ -n "${AR_RESULT_SCHEMA:-}" ] || return 0
  printf '%s\n' "$AR_RESULT_SCHEMA" > "$call_dir/schema.json"
  jq -e 'type == "object"' "$call_dir/schema.json" > /dev/null 2>&1 ||
    finish failed "result-schema is not a JSON object"
}

start_server() {
  local t3_version=$1 cli_version=$2 project_dir=$3 serve_pid pairing
  log "installing t3@$t3_version and $(provider_packages "$cli_version")"
  # shellcheck disable=SC2046 # the provider may name several packages
  npm install --global --no-audit --no-fund "t3@$t3_version" $(provider_packages "$cli_version") \
    > "$call_dir/npm.log" 2>&1 || {
    tail -n 20 "$call_dir/npm.log"
    finish failed "could not install the CLIs"
  }
  log "versions: $(t3 --version 2> /dev/null | head -n 1); $AR_PROVIDER CLI $(provider_cli_version)"

  # Turns off T3 product telemetry and T3 Connect. T3 refuses to start
  # (exit 77) if the pinned version rejects the policy.
  cat > "$AR_DIR/t3-policy.json" << 'EOF'
{
  "schemaVersion": 1,
  "organization": "Darrow agent runner",
  "limits": { "telemetry": false, "connect": false }
}
EOF
  sudo install -D -m 0644 "$AR_DIR/t3-policy.json" /etc/t3code/policy.json ||
    finish failed "could not install the T3 managed policy"

  provider_configure || finish failed "could not configure the $AR_PROVIDER provider"

  # stdout carries a one-time pairing token: keep the log private.
  (
    cd "$project_dir" || exit 1
    provider_serve_env
    if [ -n "${AR_GITHUB_TOKEN:-}" ]; then export GH_TOKEN="$AR_GITHUB_TOKEN"; else unset GH_TOKEN; fi
    unset AR_CLAUDE_CODE_OAUTH_TOKEN AR_ANTHROPIC_API_KEY AR_GITHUB_TOKEN
    exec nohup t3 serve --base-dir "$T3_BASE" --port 3773 --no-browser "$project_dir"
  ) > "$private/t3-serve.log" 2>&1 &
  serve_pid=$!
  for _ in $(seq 1 60); do
    [ -f "$T3_BASE/userdata/server-runtime.json" ] && break
    kill -0 "$serve_pid" 2> /dev/null || break
    sleep 1
  done
  if [ ! -f "$T3_BASE/userdata/server-runtime.json" ]; then
    grep -v '^Token:' "$private/t3-serve.log" | tail -n 20
    finish failed "t3 serve did not start"
  fi
  jq -e '.managedPolicy.source == "/etc/t3code/policy.json"' "$T3_BASE/userdata/server-runtime.json" > /dev/null ||
    finish failed "T3 started without the managed policy"

  # Mask the pairing token, and record it with the credentials for the
  # transcript scan, including the Base64 form actions/checkout stores.
  pairing=
  for _ in $(seq 1 10); do
    pairing=$(sed -n 's/^Token: //p' "$private/t3-serve.log" | head -n 1)
    [ -n "$pairing" ] && break
    sleep 1
  done
  if [ -n "$pairing" ]; then
    echo "::add-mask::$pairing"
  else
    echo "::warning::Could not find the T3 pairing token to mask and scan for"
  fi
  (
    umask 077
    {
      provider_secret_values
      printf '%s\n' "${AR_GITHUB_TOKEN:-}" "$pairing"
      [ -z "${AR_GITHUB_TOKEN:-}" ] || printf 'x-access-token:%s' "$AR_GITHUB_TOKEN" | base64 | tr -d '\n'
      echo
    } | grep -v '^$' >> "$AR_DIR/secret-values"
  )

  t3 project add "$project_dir" --base-dir "$T3_BASE" --title "Agent runner" > /dev/null ||
    finish failed "could not add the project to T3"
}

# Runs one t3 command with the session's remaining time, watching the thread.
run_t3() {
  local deadline=$1 remaining pid code
  shift
  remaining=$((deadline - $(date +%s)))
  [ "$remaining" -gt 0 ] || finish failed "the session deadline passed"
  timeout "$remaining" t3 "$@" --base-dir "$T3_BASE" --wait --json \
    ${AR_RESULT_SCHEMA:+--output-schema "$call_dir/schema.json"} \
    > "$call_dir/t3.json" 2> "$call_dir/t3.stderr" &
  pid=$!
  "$here/watch-thread.sh" "$pid" ${session:+"$session"}
  wait "$pid"
  code=$?
  sed 's/^/[t3] /' "$call_dir/t3.stderr"
  log "t3 exited $code"
  return "$code"
}

classify() {
  local code=$1 status detail
  [ -s "$call_dir/t3.json" ] && jq -e 'type == "object"' "$call_dir/t3.json" > /dev/null 2>&1 ||
    echo '{}' > "$call_dir/t3.json"
  [ -n "$session" ] || session=$(jq -r '.threadId // empty' "$call_dir/t3.json")
  response=$(jq -r '.reply // empty' "$call_dir/t3.json")
  status=$(jq -r '.status // empty' "$call_dir/t3.json")
  detail=$(jq -r '.error // empty' "$call_dir/t3.json")
  [ -n "$detail" ] || detail=$(tail -n 5 "$call_dir/t3.stderr" 2> /dev/null)
  case $code in
    0)
      [ -n "$session" ] || finish failed "t3 returned no thread ID"
      if jq -e '.output != null' "$call_dir/t3.json" > /dev/null; then
        result=$(jq -c '.output' "$call_dir/t3.json")
        finish result
      fi
      finish no-result
      ;;
    2)
      question=$(provider_pending_question)
      finish waiting "the agent is waiting for an answer, which no one can give in this run"
      ;;
    124) finish failed "the session deadline passed while the agent was working" ;;
    1) finish failed "the agent run ended${status:+ $status}${detail:+: $detail}" ;;
    *) finish failed "t3 exited $code${detail:+: $detail}" ;;
  esac
}

start() {
  local provider t3_version cli_version project_dir deadline_minutes max_follow_ups deadline problem
  provider=$(or_default "${AR_PROVIDER:-}" claudeAgent)
  export AR_PROVIDER=$provider
  case $provider in *[!A-Za-z0-9]*) finish failed "unsupported provider: $provider (supported: claudeAgent)" ;; esac
  [ -f "$here/providers/$provider.sh" ] ||
    finish failed "unsupported provider: $provider (supported: claudeAgent)"
  # shellcheck source=/dev/null # providers are linted on their own
  . "$here/providers/$provider.sh"

  [ -n "${AR_PROMPT:-}" ] || finish failed "prompt is empty"
  deadline_minutes=$(or_default "${AR_DEADLINE_MINUTES:-}" "$default_deadline_minutes")
  max_follow_ups=$(or_default "${AR_MAX_FOLLOW_UPS:-}" "$default_max_follow_ups")
  is_count "$deadline_minutes" && [ "$deadline_minutes" -gt 0 ] ||
    finish failed "deadline-minutes must be a positive whole number"
  is_count "$max_follow_ups" || finish failed "max-follow-ups must be a whole number"
  case ${AR_ALLOW_QUESTIONS:-} in '' | false) AR_ALLOW_QUESTIONS=false ;; true) ;; *)
    finish failed "allow-questions must be true or false"
    ;;
  esac
  export AR_ALLOW_QUESTIONS
  t3_version=$(or_default "${AR_T3_VERSION:-}" "$default_t3_version")
  cli_version=$(or_default "${AR_PROVIDER_CLI_VERSION:-}" "$(provider_default_cli_version)")
  project_dir=$(cd "$(or_default "${AR_WORKING_DIRECTORY:-}" "${GITHUB_WORKSPACE:-.}")" && pwd -P) ||
    finish failed "working-directory does not exist"
  export AR_MARKETPLACES=${AR_MARKETPLACES:-} AR_PLUGINS=${AR_PLUGINS:-} AR_PROJECT_DIR=$project_dir
  write_schema

  local setup
  setup=$(printf '%s\n' "provider=$provider" "t3-version=$t3_version" "provider-cli-version=$cli_version" \
    "working-directory=$project_dir" "marketplaces=$AR_MARKETPLACES" "plugins=$AR_PLUGINS" \
    "allow-questions=$AR_ALLOW_QUESTIONS")
  if [ -f "$AR_DIR/server-setup" ]; then
    # A later start reuses the server, so its setup must match the first one.
    if [ "$setup" != "$(cat "$AR_DIR/server-setup")" ]; then
      problem=$(diff <(cat "$AR_DIR/server-setup") <(echo "$setup") | sed -n 's/^> //p' | cut -d= -f1 | paste -sd, -)
      finish failed "a later start in this job must reuse the first start's setup; these differ: $problem"
    fi
  else
    provider_check_credentials > "$call_dir/credentials" || finish failed "$(cat "$call_dir/credentials")"
    log "setup: $(echo "$setup" | paste -sd ' ' -)"
    start_server "$t3_version" "$cli_version" "$project_dir"
    echo "$setup" > "$AR_DIR/server-setup"
  fi
  log "session: model ${AR_MODEL:-provider default}, deadline $deadline_minutes min, up to $max_follow_ups follow-ups, result schema $(if [ -n "${AR_RESULT_SCHEMA:-}" ]; then echo yes; else echo no; fi)"

  deadline=$(($(date +%s) + deadline_minutes * 60))
  cd "$project_dir" || finish failed "working-directory does not exist"
  # The watcher follows the one thread that is new after this list.
  t3 thread list --project . --base-dir "$T3_BASE" --json 2> /dev/null |
    jq -r '.[].threadId // empty' 2> /dev/null > "$call_dir/known-threads"
  export AR_KNOWN_THREADS=$call_dir/known-threads
  local code=0
  run_t3 "$deadline" thread start . "$AR_PROMPT" --provider "$provider" \
    ${AR_MODEL:+--model "$AR_MODEL"} || code=$?
  [ -n "$session" ] || session=$(jq -r '.threadId // empty' "$call_dir/t3.json" 2> /dev/null)
  case $session in *[!A-Za-z0-9_:-]*) finish failed "t3 returned an unexpected thread ID" ;; esac
  if [ -n "$session" ]; then
    mkdir -p "$AR_DIR/sessions/$session"
    printf '%s\n' "deadline=$deadline" "max=$max_follow_ups" "sent=0" "dir=$project_dir" \
      > "$AR_DIR/sessions/$session/limits"
  fi
  classify "$code"
}

follow_up() {
  local name var value unexpected='' limits deadline max sent dir
  case $session in *[!A-Za-z0-9_:-]*) finish failed "session-id is not a T3 thread ID" ;; esac
  for name in PROVIDER MODEL MARKETPLACES PLUGINS CLAUDE_CODE_OAUTH_TOKEN ANTHROPIC_API_KEY \
    GITHUB_TOKEN T3_VERSION PROVIDER_CLI_VERSION ALLOW_QUESTIONS DEADLINE_MINUTES MAX_FOLLOW_UPS \
    WORKING_DIRECTORY; do
    var=AR_$name
    value=${!var:-}
    [ -z "$value" ] || unexpected="$unexpected $(echo "$name" | tr 'A-Z_' 'a-z-')"
  done
  [ -z "$unexpected" ] ||
    finish failed "a follow-up only takes prompt and result-schema; remove:$unexpected"
  limits=$AR_DIR/sessions/$session/limits
  [ -f "$limits" ] ||
    finish failed "session $session was not started in this job; the runner cannot continue sessions across jobs"
  if [ "$(cat "$AR_DIR/sessions/$session/state" 2> /dev/null)" = waiting ]; then
    finish failed "session $session is waiting for an answer; a follow-up cannot reach it"
  fi
  [ -n "${AR_PROMPT:-}" ] || finish failed "prompt is empty"
  deadline=$(sed -n 's/^deadline=//p' "$limits")
  max=$(sed -n 's/^max=//p' "$limits")
  sent=$(sed -n 's/^sent=//p' "$limits")
  dir=$(sed -n 's/^dir=//p' "$limits")
  [ "$sent" -lt "$max" ] || finish failed "session $session reached its limit of $max follow-ups"
  AR_PROVIDER=$(sed -n 's/^provider=//p' "$AR_DIR/server-setup")
  export AR_PROVIDER
  # shellcheck source=/dev/null # providers are linted on their own
  . "$here/providers/$AR_PROVIDER.sh"
  write_schema
  sed -i.bak "s/^sent=.*/sent=$((sent + 1))/" "$limits" && rm -f "$limits.bak"
  log "follow-up $((sent + 1)) of $max to session $session"
  cd "$dir" || finish failed "the session's working directory is gone"
  local code=0
  run_t3 "$deadline" thread send "$session" "$AR_PROMPT" || code=$?
  classify "$code"
}

if [ -n "$session" ]; then follow_up; else start; fi
