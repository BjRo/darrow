#!/usr/bin/env bash
# shellcheck disable=SC2016 # the assertions match literal $ and ${{ text in the template
# Tests for the artificer.yml workflow template that setup-artificer writes.
#
# Validates the template with actionlint, checks its trigger, token and harness
# boundaries, and runs the harness-neutral step scripts against stubbed gh, git,
# t3 and sleep. Requires Bash, jq and actionlint (set ACTIONLINT to its path
# when it is not on PATH). Run from any directory:
#
#   bash plugins/automation/darrow-automations-github/tests/artificer-template.test.sh
set -uo pipefail

plugin=$(cd "$(dirname "$0")/.." && pwd -P)
template="$plugin/skills/setup-artificer/assets/artificer.yml"
actionlint=${ACTIONLINT:-actionlint}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

pass() { echo "  ok: $1"; }
fail() {
  echo "  FAIL: $1"
  failures=$((failures + 1))
}
check() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 (expected '$2', got '$3')"; fi; }
contains() { if [[ "$3" == *"$2"* ]]; then pass "$1"; else fail "$1 (missing '$2' in: $3)"; fi; }
lacks() { if [[ "$3" != *"$2"* ]]; then pass "$1"; else fail "$1 (unexpected '$2' in: $3)"; fi; }

if [[ ! -f "$template" ]]; then
  echo "FAIL: template missing: $template"
  exit 1
fi

# Print one step's block: from its "- name:" line to the next step or a
# less-indented key. RSTART is the column of the first non-space character.
step_block() {
  awk -v want="      - name: $1" '
    $0 == want { inside = 1; print; next }
    inside && /^      - / { exit }
    inside && match($0, /[^ ]/) && RSTART <= 6 { exit }
    inside { print }
  ' "$template"
}

# Print one step's run script without its YAML indentation. The script ends
# at the first non-blank line indented less than the script body.
step_script() {
  awk '
    /^        run: \|$/ { inside = 1; next }
    inside && match($0, /[^ ]/) && RSTART <= 10 { exit }
    inside { sub(/^          /, ""); print }
  ' <<<"$(step_block "$1")"
}

step_names() { sed -n 's/^      - name: //p' "$template"; }

# Run a step script as GitHub does: bash --noprofile --norc -eo pipefail.
run_step() {
  local name=$1 script="$work/step.sh"
  step_script "$name" >"$script"
  (cd "$work/checkout" && PATH="$work/bin:$PATH" bash --noprofile --norc -eo pipefail "$script") \
    >"$work/stdout" 2>"$work/stderr"
}

reset_fixture() {
  rm -rf "$work/checkout" "$work/artificer" "$work/calls" "$work/github"
  mkdir -p "$work/checkout" "$work/artificer" "$work/github"
  : >"$work/calls"
  : >"$work/github/output"
  : >"$work/github/env"
  export ARTIFICER_DIR="$work/artificer" T3_BASE="$work/t3" CALLS="$work/calls"
  export GITHUB_OUTPUT="$work/github/output" GITHUB_ENV="$work/github/env"
  export ISSUE_URL="https://github.com/acme/widget/issues/7"
  export RUN_URL="https://github.com/acme/widget/actions/runs/99"
  export GH_TOKEN=stub JOB_STATUS=success AGENT_EXIT=0 FOLLOW_UP_EXIT=
  export STUB_PR_URL="https://github.com/acme/widget/pull/8" STUB_SHA=abc123
  export STUB_BRANCH=feat/7-widget STUB_CHECKS=required STUB_BUCKETS=pass STUB_WATCH_EXIT=0 STUB_TIMED_OUT=
  export STUB_FOLLOW_UP='{"threadId":"t1","output":{"status":"delivered","prUrl":"https://github.com/acme/widget/pull/8","blocker":null}}'
  export STUB_T3_EXIT=0
  export STUB_LIST='[{"threadId":"t9"},{"threadId":"t1"}]'
  export STUB_SHOW='{"thread":{"status":"running","itemCount":3},"messages":[]}'
  export SHOW_COUNT="$work/show-count" STUB_KILL_PIDFILE=
  export STUB_STOP_AFTER=2 STUB_SHOW_DIR='' STUB_CLOCK_STEP=''
  export CLOCK_FILE="$work/clock"
  unset ARTIFICER_QUIET_SECONDS
  rm -f "$CLOCK_FILE" "$CLOCK_FILE.count"
  rm -f "$SHOW_COUNT"
  export GITHUB_STEP_SUMMARY="$work/github/summary" ARTIFICER_TRANSCRIPT_DAYS=0
  : >"$GITHUB_STEP_SUMMARY"
  # Later steps run the watcher that this step writes.
  step_script "Write the thread watcher" >"$work/write-watcher.sh"
  bash --noprofile --norc -eo pipefail "$work/write-watcher.sh"
}

make_stubs() {
  mkdir -p "$work/bin"
  cat >"$work/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >>"$CALLS"
case "$1 $2" in
  "pr view")
    case "$*" in
      *headRefOid*) echo "$STUB_SHA" ;;
      *) [[ -n "$STUB_PR_URL" ]] || { echo "no pull requests found" >&2; exit 1; }; echo "$STUB_PR_URL" ;;
    esac ;;
  "pr checks")
    # STUB_CHECKS: required, optional (none is required) or none (no checks yet).
    [[ "$*" == *--watch* ]] && exit "$STUB_WATCH_EXIT"
    [[ "$STUB_CHECKS" == none ]] && { echo "no checks reported on the 'x' branch" >&2; exit 1; }
    [[ "$STUB_CHECKS" == optional && "$*" == *--required* ]] &&
      { echo "no required checks reported on the 'x' branch" >&2; exit 1; }
    # Stands in for the step's --jq: the checks' buckets, joined by spaces.
    echo "$STUB_BUCKETS" ;;
esac
EOF
  cat >"$work/bin/timeout" <<'EOF'
#!/usr/bin/env bash
printf 'timeout %s\n' "$*" >>"$CALLS"
[[ -n "$STUB_TIMED_OUT" ]] && exit 124
shift
exec "$@"
EOF
  cat >"$work/bin/t3" <<'EOF'
#!/usr/bin/env bash
printf 't3 %s\n' "$*" >>"$CALLS"
case "$1 $2" in
  "thread list" | "thread show")
    # From the watcher's second poll on, end the process it watches.
    count=$(($(cat "$SHOW_COUNT" 2>/dev/null || echo 0) + 1))
    echo "$count" >"$SHOW_COUNT"
    if [[ -n "$STUB_KILL_PIDFILE" && $count -ge $STUB_STOP_AFTER ]]; then
      kill "$(cat "$STUB_KILL_PIDFILE")" 2>/dev/null
      /bin/sleep 0.05
    fi
    if [[ "$2" == list ]]; then echo "$STUB_LIST"
    elif [[ -n "$STUB_SHOW_DIR" && -f "$STUB_SHOW_DIR/$count.json" ]]; then cat "$STUB_SHOW_DIR/$count.json"
    else echo "$STUB_SHOW"; fi
    exit 0 ;;
esac
echo "$STUB_FOLLOW_UP"
exit "$STUB_T3_EXIT"
EOF
  cat >"$work/bin/git" <<'EOF'
#!/usr/bin/env bash
printf 'git %s\n' "$*" >>"$CALLS"
[[ "$*" == "branch --show-current" ]] && echo "$STUB_BRANCH"
exit 0
EOF
  printf '#!/bin/sh\nexit 0\n' >"$work/bin/sleep"
  cat >"$work/bin/date" <<'EOF'
#!/usr/bin/env bash
if [[ -z "$STUB_CLOCK_STEP" ]]; then exec /bin/date "$@"; fi
if [[ "$*" == *+%s* ]]; then
  count=$(cat "$CLOCK_FILE.count" 2>/dev/null || echo 0)
  echo $((count * STUB_CLOCK_STEP)) >"$CLOCK_FILE"
  echo $((count + 1)) >"$CLOCK_FILE.count"
  cat "$CLOCK_FILE"
else
  seconds=$(cat "$CLOCK_FILE" 2>/dev/null || echo 0)
  printf '%02d:%02d:%02d\n' $((17 + (1980 + seconds) / 3600)) $(((1980 + seconds) / 60 % 60)) $((seconds % 60))
fi
EOF
  printf '#!/bin/sh\nprintf "sudo %%s\\n" "$*" >>"$CALLS"\n' >"$work/bin/sudo"
  chmod +x "$work/bin/"*
}

result_json() { # status prUrl blocker
  jq -cn --arg s "$1" --arg p "$2" --arg b "$3" \
    '{threadId: "t1", output: {status: $s, prUrl: (if $p == "" then null else $p end), blocker: (if $b == "" then null else $b end)}}'
}

make_stubs

echo "validity"
if command -v "$actionlint" >/dev/null 2>&1; then
  if lint=$("$actionlint" "$template" 2>&1); then pass "actionlint reports no errors"; else fail "actionlint: $lint"; fi
else
  fail "actionlint not found; install it or set ACTIONLINT"
fi

echo "trigger and concurrency"
text=$(cat "$template")
contains "triggers on issues labeled" $'on:\n  issues:\n    types: [labeled]' "$text"
contains "job runs only for artificer:ready" "if: github.event.label.name == 'artificer:ready'" "$text"
contains "per-issue concurrency group" 'group: artificer-issue-${{ github.event.issue.number }}' "$text"
contains "concurrency does not cancel a running delivery" "cancel-in-progress: false" "$text"

echo "tokens"
claim=$(step_block "Claim the issue")
report=$(step_block "Report the result")
checkout=$(step_block "Check out with the Artificer token")
agent=$(step_block "Run the recipe (agent step)")
contains "claim uses the workflow token" 'GH_TOKEN: ${{ github.token }}' "$claim"
contains "report uses the workflow token" 'GH_TOKEN: ${{ github.token }}' "$report"
contains "checkout uses the Artificer PAT" 'token: ${{ secrets.ARTIFICER_GITHUB_TOKEN }}' "$checkout"
contains "agent gets the PAT as GH_TOKEN" 'GH_TOKEN: ${{ secrets.ARTIFICER_GITHUB_TOKEN }}' "$agent"
check "OAuth token secret appears once" 1 "$(grep -c 'secrets.CLAUDE_CODE_OAUTH_TOKEN' "$template")"
contains "OAuth token goes to the agent step" 'secrets.CLAUDE_CODE_OAUTH_TOKEN' "$agent"
agent_script=$(step_script "Run the recipe (agent step)")
contains "agent step unsets ANTHROPIC_API_KEY" "ANTHROPIC_API_KEY" "$(grep '^unset ' <<<"$agent_script")"
check "only t3 serve receives the OAuth token" 1 "$(grep -c 'CLAUDE_CODE_OAUTH_TOKEN=' <<<"$agent_script")"
contains "the OAuth token is passed to t3 serve" 'CLAUDE_CODE_OAUTH_TOKEN="$oauth_token" nohup t3 serve' "$agent_script"

echo "agent step"
contains "t3 serve stdout goes to a file" '> "$ARTIFICER_DIR/t3-serve.log" 2>&1 &' "$agent_script"
serve_log_reads='pairing=$(sed -n '"'s/^Token: //p'"' "$ARTIFICER_DIR/t3-serve.log" | head -n 1)'
contains "agent step reads only the pairing token from the serve log" "$serve_log_reads" "$agent_script"
lacks "no step prints the t3 serve log" "t3-serve.log" \
  "$(grep -vF -e '> "$ARTIFICER_DIR/t3-serve.log"' -e "$serve_log_reads" "$template")"
contains "agent step masks the pairing token" 'echo "::add-mask::$pairing"' "$agent_script"
secret_values=$(sed -n '/umask 077/,/secret-values"/p' <<<"$agent_script")
for value in '"$oauth_token"' '"$GH_TOKEN"' '"$pairing"' "x-access-token:%s"; do
  contains "secret scan list has $value" "$value" "$secret_values"
done
contains "agent step adds the project" 't3 project add' "$agent_script"
contains "agent step starts the recipe thread" 't3 thread start . "$ARTIFICER_RECIPE $ISSUE_URL"' "$agent_script"
for flag in '--provider "$ARTIFICER_PROVIDER"' '--model "$ARTIFICER_MODEL"' '--wait' '--json' '--output-schema'; do
  contains "thread start passes $flag" "$flag" "$agent_script"
done
contains "the recipe runs in the background" '--output-schema "$ARTIFICER_DIR/schema.json" > "$ARTIFICER_DIR/start.json" &' "$agent_script"
contains "the watcher follows the recipe" $'start_pid=$!\n"$ARTIFICER_DIR/watch-thread" "$start_pid"\nwait "$start_pid"\ncode=$?' "$agent_script"
check "the agent step is the only writer of harness evidence" 1 "$(grep -c 'cat > "$ARTIFICER_DIR/harness-evidence"' "$template")"
contains "agent step installs the configured plugins" 'for plugin in $ARTIFICER_PLUGINS' "$agent_script"

echo "template values and installs"
contains "recipe defaults to ticket-to-pr" "ARTIFICER_RECIPE: /darrow-ticket-to-pr:ticket-to-pr" "$text"
for value in ARTIFICER_PROVIDER ARTIFICER_MODEL ARTIFICER_MARKETPLACES ARTIFICER_PLUGINS; do
  contains "$value is a template value" "      $value:" "$text"
done
packages=$(sed -n 's/^      ARTIFICER_CLI_PACKAGES: //p' "$template")
if [[ "$packages" =~ (^|\ )t3@[0-9]+\.[0-9]+\.[0-9]+(\ |$) ]]; then pass "T3 is pinned"; else fail "T3 is pinned ($packages)"; fi
if [[ "$packages" =~ @anthropic-ai/claude-code@[0-9]+\.[0-9]+\.[0-9]+(\ |$) ]]; then pass "Claude Code is pinned"; else fail "Claude Code is pinned ($packages)"; fi
contains "npm downloads are cached" "path: ~/.npm" "$(step_block "Cache npm downloads")"
contains "transcript upload is off by default" '      ARTIFICER_TRANSCRIPT_DAYS: "0"' "$text"
contains "toolchain block start marker" "# >>> artificer toolchain >>>" "$text"
contains "toolchain block end marker" "# <<< artificer toolchain <<<" "$text"
toolchain=$(sed -n '/# >>> artificer toolchain >>>/,/# <<< artificer toolchain <<</p' "$template")
contains "toolchain example caches dependencies" "cache:" "$toolchain"

echo "T3 managed policy"
contains "DO_NOT_TRACK stays set" '      DO_NOT_TRACK: "1"' "$text"
order=$(step_names | grep -nxF -e "Install the CLIs" -e "Apply the T3 managed policy" -e "Run the recipe (agent step)" | cut -d: -f2 | paste -sd '|' -)
check "policy step runs after the install and before the agent step" \
  "Install the CLIs|Apply the T3 managed policy|Run the recipe (agent step)" "$order"
reset_fixture
run_step "Apply the T3 managed policy"
check "policy step exits 0" 0 $?
contains "policy is installed with sudo at the Linux path" \
  "sudo install -D -m 0644 $ARTIFICER_DIR/t3-policy.json /etc/t3code/policy.json" "$(cat "$CALLS")"
check "policy document" \
  '{"limits":{"connect":false,"telemetry":false},"organization":"Darrow artificer runner","schemaVersion":1}' \
  "$(jq -cS . "$ARTIFICER_DIR/t3-policy.json" 2>&1)"
contains "agent step requires the applied policy" '.managedPolicy.source == "/etc/t3code/policy.json"' "$agent_script"

echo "step extraction"
saved_template=$template
template="$work/extraction.yml"
cat >"$template" <<'EOF'
    steps:
      - name: First
        run: |
          echo one
            echo nested
        shell: bash
      - name: Second
        run: |
          echo two
EOF
check "a key after run: ends the script" $'echo one\n  echo nested' "$(step_script First)"
check "the next step ends the block" $'      - name: Second\n        run: |\n          echo two' "$(step_block Second)"
check "the last step's script" "echo two" "$(step_script Second)"
template=$saved_template

echo "harness boundary and injection"
while IFS= read -r name; do
  [[ "$name" == "Run the recipe (agent step)" ]] && continue
  block=$(step_block "$name")
  if grep -qiE 'claude|anthropic' <<<"$block"; then fail "step '$name' is free of Claude assumptions"; fi
  if grep -q '\${{' <<<"$(step_script "$name")"; then fail "step '$name' run script uses no expressions"; fi
done < <(step_names)
pass "steps outside the agent step checked"
grep -q '\${{' <<<"$agent_script" && fail "agent run script uses no expressions"

echo "claim"
reset_fixture
run_step "Claim the issue"
check "claim exits 0" 0 $?
calls=$(cat "$CALLS")
contains "claim swaps the labels" "gh issue edit $ISSUE_URL --remove-label artificer:ready --add-label artificer:claimed" "$calls"
contains "claim comments the run link" "gh issue comment $ISSUE_URL --body" "$calls"
contains "claim comment has the run link" "$RUN_URL" "$calls"

echo "CI wait"
reset_fixture
result_json delivered "$STUB_PR_URL" "" >"$ARTIFICER_DIR/start.json"
run_step "Wait for CI"
check "typed result skips the wait" 0 $?
check "typed result makes no calls" "" "$(cat "$CALLS")"

reset_fixture
echo '{"threadId":"t1","status":"completed"}' >"$ARTIFICER_DIR/start.json"
run_step "Wait for CI"
check "missing result: wait exits 0" 0 $?
calls=$(cat "$CALLS")
contains "finds the PR from the checkout branch" "gh pr view $STUB_BRANCH" "$calls"
contains "waits for required checks with an upper bound" "timeout 60m gh pr checks $STUB_PR_URL --watch --fail-fast --required" "$calls"
contains "sends the CI facts to the same thread" "t3 thread send t1 Required CI on abc123: passed. Submit the final result." "$calls"
for flag in --wait --json --output-schema; do contains "follow-up passes $flag" "$flag" "$(grep 'thread send' "$CALLS")"; done
contains "the watcher follows the follow-up turn" "t3 thread show t1" "$calls"
lacks "the follow-up watcher needs no thread lookup" "thread list" "$calls"
contains "records the follow-up exit code" "exit_code=0" "$(cat "$GITHUB_OUTPUT")"
check "stores the follow-up result" "delivered" "$(jq -r .output.status "$ARTIFICER_DIR/follow-up.json")"

reset_fixture
result_json blocked "$STUB_PR_URL" "live host render unavailable" >"$ARTIFICER_DIR/start.json"
run_step "Wait for CI"
check "blocked result skips the wait" 0 $?
check "blocked result makes no calls" "" "$(cat "$CALLS")"

ci_wait() { # STUB_CHECKS STUB_BUCKETS STUB_WATCH_EXIT STUB_TIMED_OUT; prints the calls
  reset_fixture
  export STUB_CHECKS=$1 STUB_BUCKETS=$2 STUB_WATCH_EXIT=$3 STUB_TIMED_OUT=$4
  echo '{"threadId":"t1"}' >"$ARTIFICER_DIR/start.json"
  run_step "Wait for CI"
  echo "exit=$?"
  cat "$CALLS"
}
calls=$(ci_wait required "fail pass" 1 "")
contains "reports failing required CI" "Required CI on abc123: failed. Submit" "$calls"
calls=$(ci_wait required "cancel pass" 0 "")
contains "a cancelled check counts as failed" "Required CI on abc123: failed. Submit" "$calls"

calls=$(ci_wait optional "pass skipping" 0 "")
contains "no required checks: the step succeeds" "exit=0" "$calls"
contains "no required checks: waits for all checks" "timeout 60m gh pr checks $STUB_PR_URL --watch --fail-fast"$'\n' "$calls"
check "no required checks: asks only once whether any are required" 1 "$(grep -c -- '--required' <<<"$calls")"
contains "no required checks: tells the agent which checks it waited for" \
  "CI on abc123 (no check is required, so Artificer waited for all checks): passed. Submit" "$calls"
calls=$(ci_wait optional "fail pass" 1 "")
contains "no required checks: reports a failing check" "waited for all checks): failed. Submit" "$calls"

calls=$(ci_wait none "" 0 "")
lacks "no checks at all: does not watch" "--watch" "$calls"
check "no checks at all: retries for 5 minutes" 30 "$(grep -c -- '--required' <<<"$calls")"
contains "no checks at all: says so" "CI on abc123: no checks were reported within 5 minutes. Submit" "$calls"

calls=$(ci_wait required "pass pending" 0 1)
contains "timeout: says the checks are still running" "Required CI on abc123: still running after 60 minutes. Submit" "$calls"
calls=$(ci_wait required "pending" 1 "")
contains "watch stopped early: says so" "Required CI on abc123: still running, but gh pr checks stopped watching (exit 1). Submit" "$calls"
calls=$(ci_wait required "" 0 "")
contains "unreadable outcome: says so" "Required CI on abc123: unknown, gh pr checks reported no outcome. Submit" "$calls"

reset_fixture
export STUB_T3_EXIT=2
echo '{"threadId":"t1"}' >"$ARTIFICER_DIR/start.json"
run_step "Wait for CI"
check "follow-up exit code does not fail the step" 0 $?
contains "records follow-up exit 2" "exit_code=2" "$(cat "$GITHUB_OUTPUT")"

reset_fixture
export STUB_PR_URL=""
echo '{"threadId":"t1"}' >"$ARTIFICER_DIR/start.json"
run_step "Wait for CI"
check "missing PR follows up successfully" 0 $?
calls=$(cat "$CALLS")
contains "missing PR asks the same thread for its result" "t3 thread send t1 No pull request was found for branch feat/7-widget. Submit the final result." "$calls"
lacks "missing PR waits for no CI" "gh pr checks" "$calls"
check "missing PR stores the follow-up result" delivered "$(jq -r .output.status "$ARTIFICER_DIR/follow-up.json")"

reset_fixture
echo '{}' >"$ARTIFICER_DIR/start.json"
run_step "Wait for CI"
check "missing thread fails the step" 1 $?
contains "missing thread leaves a reason" "thread" "$(cat "$ARTIFICER_DIR/reason" 2>/dev/null)"
lacks "missing thread cannot follow up" "thread send" "$(cat "$CALLS")"

echo "thread watcher"
# Start a process for the watcher to follow. Its parent subshell reaps it when
# the t3 stub ends it, so it leaves no zombie that still answers kill -0.
watch() { # [thread-id]; the stub's second "thread show" ends the process
  local pidfile="$work/target.pid"
  rm -f "$pidfile"
  (
    /bin/sleep 30 &
    echo $! >"$pidfile"
    wait
  ) 2>/dev/null &
  while [[ ! -s "$pidfile" ]]; do /bin/sleep 0.05; done
  export STUB_KILL_PIDFILE=$pidfile
  (cd "$work/checkout" && PATH="$work/bin:$PATH" "$ARTIFICER_DIR/watch-thread" "$(cat "$pidfile")" "$@") \
    >"$work/stdout" 2>"$work/stderr"
  code=$?
  wait
}
reset_fixture
check "the watcher step writes an executable script" yes "$([[ -x "$ARTIFICER_DIR/watch-thread" ]] && echo yes)"
export STUB_SHOW='{"thread":{"status":"running","itemCount":12},"messages":[{"role":"user","runId":"r1","text":"/recipe issue 7"},{"role":"assistant","runId":"r1","text":"Reading the issue.\n::warning::injected"}]}'
watch
check "watcher exits 0" 0 "$code"
out=$(cat "$work/stdout")
contains "watcher finds the project's newest thread" "watching thread t9" "$out"
contains "watcher prints the initial prompt" '[artificer] prompt: /recipe issue 7' "$out"
check "watcher prints each message once" 1 "$(grep -c '│ Reading the issue.' "$work/stdout")"
lacks "watcher omits role headers" '--- assistant' "$out"
contains "watcher prints the thread status" "running, 12 items" "$out"
shows=$(grep -c 'thread show t9' "$CALLS")
if ((shows >= 2)); then pass "watcher polls while the process runs and once after"; else fail "watcher polls while the process runs and once after ($shows shows)"; fi
lacks "watcher prints no stop command" '::stop-commands::' "$out"
contains "watcher prefixes command-like agent text" '         │ ::warning::injected' "$out"
check "stable status prints at start and end only" 2 "$(grep -c ' · running, 12 items' "$work/stdout")"

reset_fixture
export STUB_LIST='[]'
watch
check "watcher without a thread exits 0" 0 "$code"
contains "watcher reports that it waits for the thread" "waiting for the thread" "$(cat "$work/stdout")"
check "waiting prints once across polls" 1 "$(grep -c 'waiting for the thread' "$work/stdout")"
contains "missing thread still gets a final status" ' · thread unavailable' "$(tail -1 "$work/stdout")"
lacks "watcher shows no thread before one exists" "thread show" "$(cat "$CALLS")"

reset_fixture
export STUB_CLOCK_STEP=60 STUB_STOP_AFTER=7
watch t1
out=$(cat "$work/stdout")
contains "default quiet threshold reports after five minutes" '17:38:00 · still running, no new messages for 5 min (3 items)' "$out"
check "quiet status does not flood subsequent polls" 1 "$(grep -c 'still running' "$work/stdout")"
check "final poll always prints status" '17:40:00 · running, 3 items' "$(tail -1 "$work/stdout")"

reset_fixture
export STUB_CLOCK_STEP=10 STUB_STOP_AFTER=6 ARTIFICER_QUIET_SECONDS=20
export STUB_SHOW_DIR="$work/polls"
mkdir -p "$STUB_SHOW_DIR"
printf '%s\n' "$STUB_SHOW" >"$STUB_SHOW_DIR/1.json"
printf '%s\n' "$STUB_SHOW" >"$STUB_SHOW_DIR/3.json"
printf '%s\n' '{"thread":{"status":"running","itemCount":4},"messages":[{"role":"assistant","text":"new progress"}]}' >"$STUB_SHOW_DIR/2.json"
export STUB_SHOW='{"thread":{"status":"idle","itemCount":5},"messages":[]}'
watch t1
out=$(cat "$work/stdout")
contains "status changes print immediately" '17:33:30 · idle, 5 items' "$out"
lacks "a new message resets the quiet timer" '17:33:20 ·' "$out"
contains "custom quiet interval applies after new messages" '17:33:50 · still idle, no new messages for 40 sec (5 items)' "$out"
rm -rf "$STUB_SHOW_DIR"

reset_fixture
export STUB_SHOW='not json'
watch t1
check "watcher survives unreadable thread output" 0 "$code"
contains "watcher with a thread id shows that thread" "t3 thread show t1" "$(cat "$CALLS")"

reset_fixture
export STUB_CLOCK_STEP=60 STUB_SHOW_DIR="$work/message-polls"
mkdir -p "$STUB_SHOW_DIR"
export STUB_SHOW='{"thread":{"status":"running","itemCount":2},"messages":[{"role":"user","text":"/recipe issue 7"},{"role":"assistant","text":"first\nsecond"}]}'
jq '.messages += [{role:"assistant",text:"later"},{role:"user",text:"CI failed\n::warning::user"}]' <<<"$STUB_SHOW" >"$STUB_SHOW_DIR/2.json"
watch t1
out=$(cat "$work/stdout")
contains "first message uses its first poll time" $'17:33:00 │ first\n         │ second' "$out"
contains "new message uses the next poll time" '17:34:00 │ later' "$out"
contains "later users have a timestamp and label" $'17:34:00 ▶ you: CI failed\n         │ ::warning::user' "$out"
check "repeated polls print the prompt once" 1 "$(grep -cF '[artificer] prompt:' "$work/stdout")"
rm -rf "$STUB_SHOW_DIR"
export STUB_SHOW='{"thread":{"status":"running","itemCount":8},"messages":[{"role":"user","text":"follow-up turn"}]}'
watch t1
out=$(cat "$work/stdout")
lacks "a follow-up watcher does not print another prompt" '[artificer] prompt:' "$out"
contains "follow-up watcher labels later user input" '▶ you: follow-up turn' "$out"

reset_fixture
long=$(printf '%070000d' 0)
STUB_SHOW=$(jq -cn --arg text $'start\n'"$long"$'\n\n ::warning::space\r::error::cr\nlast' \
  '{thread:{status:"running",itemCount:1},messages:[{role:"assistant",text:$text}]}')
watch t1
out=$(cat "$work/stdout")
contains "long message prints in full" "│ $long" "$out"
contains "empty message lines are prefixed" $'         │ \n' "$out"
contains "CR-separated commands are prefixed" $'         │  ::warning::space\n         │ ::error::cr\n         │ last' "$out"
if awk '/::/ && $0 !~ /│/ { bad=1 } END { exit bad }' "$work/stdout"; then
  pass "every command-like physical line has a safety prefix"
else fail "a command-like physical line lacks its safety prefix"; fi

for workflow in "$template" "$plugin/../../../.github/workflows/artificer.yml"; do
  contains "quiet setting follows transcript days in $workflow" \
    'ARTIFICER_QUIET_SECONDS: "300"' "$(sed -n '/ARTIFICER_TRANSCRIPT_DAYS:/{n;p;}' "$workflow")"
done
contains "README documents the quiet setting" 'ARTIFICER_QUIET_SECONDS' "$(cat "$plugin/README.md")"
check "template and installed watcher match" "$(step_script "Write the thread watcher")" \
  "$(template="$plugin/../../../.github/workflows/artificer.yml"; step_script "Write the thread watcher")"

echo "evidence"
order=$(step_names | grep -nxF -e "Wait for CI" -e "Collect the evidence" -e "Upload the transcripts" -e "Report the result" | cut -d: -f2 | paste -sd '|' -)
check "evidence is collected and uploaded before the report" \
  "Wait for CI|Collect the evidence|Upload the transcripts|Report the result" "$order"
contains "evidence is collected after a failure too" "if: always()" "$(step_block "Collect the evidence")"
upload=$(step_block "Upload the transcripts")
contains "upload runs only after a clean scan" "if: always() && steps.evidence.outputs.upload == 'true'" "$upload"
contains "upload keeps the transcripts for the configured days" 'retention-days: ${{ env.ARTIFICER_TRANSCRIPT_DAYS }}' "$upload"
contains "upload takes only the transcript copy" 'path: ${{ env.ARTIFICER_DIR }}/transcripts' "$upload"

# The agent step writes harness-evidence; run its heredoc against a fake home.
awk '/^cat > "\$ARTIFICER_DIR\/harness-evidence" <<'"'EOF'"'$/ { inside = 1; next } inside && /^EOF$/ { exit } inside { print }' \
  <<<"$agent_script" >"$work/harness-evidence"
chmod +x "$work/harness-evidence"
home="$work/home"
rm -rf "$home"
mkdir -p "$home/.claude/projects/-ws/s1/subagents"
echo '{"agentType":"darrow-review:review-reader","description":"Standards review","spawnDepth":2,"finished":true}' \
  >"$home/.claude/projects/-ws/s1/subagents/agent-a.meta.json"
echo '{"type":"user"}' >"$home/.claude/projects/-ws/s1.jsonl"
evidence=$(HOME="$home" "$work/harness-evidence" "$work/copy")
contains "harness evidence lists each subagent" "- darrow-review:review-reader: Standards review (depth 2, finished)" "$evidence"
check "harness evidence copies the transcripts" '{"type":"user"}' "$(cat "$work/copy/-ws/s1.jsonl" 2>&1)"
mkdir -p "$work/empty-home/.claude/projects"
contains "harness evidence says when no subagents ran" "No subagents ran." "$(HOME="$work/empty-home" "$work/harness-evidence")"
contains "harness evidence says when there are no transcripts" "No Claude Code transcripts found" "$(HOME="$work/no-home" "$work/harness-evidence" "$work/no-copy")"
check "no transcripts: nothing to copy" no "$([[ -e "$work/no-copy" ]] && echo yes || echo no)"

fake_evidence() { # write a harness-evidence stub that copies one transcript line
  cat >"$ARTIFICER_DIR/harness-evidence" <<EOF
#!/usr/bin/env bash
echo "- reviewer: Standards review (depth 2, finished)"
if [ -n "\${1:-}" ]; then mkdir -p "\$1"; echo '$1' >"\$1/session.jsonl"; fi
EOF
  chmod +x "$ARTIFICER_DIR/harness-evidence"
}

reset_fixture
run_step "Collect the evidence"
check "no recipe: evidence exits 0" 0 $?
contains "no recipe: says there is no evidence" "no evidence" "$(cat "$work/stdout")"

reset_fixture
fake_evidence "clean transcript"
printf 'secret-one\nsecret-two\n' >"$ARTIFICER_DIR/secret-values"
run_step "Collect the evidence"
check "transcripts off: evidence exits 0" 0 $?
contains "evidence prints the subagents" "- reviewer: Standards review" "$(cat "$work/stdout")"
contains "evidence adds the subagents to the step summary" "- reviewer: Standards review" "$(cat "$GITHUB_STEP_SUMMARY")"
lacks "transcripts off: no upload" "upload=true" "$(cat "$GITHUB_OUTPUT")"
check "transcripts off: no copy" no "$([[ -e "$ARTIFICER_DIR/transcripts" ]] && echo yes || echo no)"

reset_fixture
export ARTIFICER_TRANSCRIPT_DAYS=7
fake_evidence "clean transcript"
printf 'secret-one\nsecret-two\n' >"$ARTIFICER_DIR/secret-values"
run_step "Collect the evidence"
check "clean transcripts: evidence exits 0" 0 $?
contains "clean transcripts are uploaded" "upload=true" "$(cat "$GITHUB_OUTPUT")"
check "clean transcripts are copied for the upload" "clean transcript" "$(cat "$ARTIFICER_DIR/transcripts/session.jsonl" 2>&1)"

reset_fixture
export ARTIFICER_TRANSCRIPT_DAYS=7
fake_evidence "tool output with secret-two inside"
printf 'secret-one\nsecret-two\n' >"$ARTIFICER_DIR/secret-values"
run_step "Collect the evidence"
check "leaking transcript: evidence exits 0" 0 $?
lacks "leaking transcript is not uploaded" "upload=true" "$(cat "$GITHUB_OUTPUT")"
contains "leaking transcript warns" "contains a secret value" "$(cat "$work/stdout")"
lacks "the warning does not repeat the secret" "secret-two" "$(cat "$work/stdout")"
check "leaking transcript copy is deleted" no "$([[ -e "$ARTIFICER_DIR/transcripts" ]] && echo yes || echo no)"

reset_fixture
export ARTIFICER_TRANSCRIPT_DAYS=7
fake_evidence "clean transcript"
run_step "Collect the evidence"
lacks "no secret list: no upload" "upload=true" "$(cat "$GITHUB_OUTPUT")"
contains "no secret list: warns" "No secret values to scan" "$(cat "$work/stdout")"

echo "report"
reset_fixture
result_json delivered "$STUB_PR_URL" "" >"$ARTIFICER_DIR/start.json"
run_step "Report the result"
check "delivered result exits 0" 0 $?
calls=$(cat "$CALLS")
contains "delivered comment has the PR URL" "$STUB_PR_URL" "$calls"
contains "delivered comment has the result" "delivered" "$calls"
lacks "delivered keeps the claimed label" "--remove-label" "$calls"

reset_fixture
echo '{"threadId":"t1"}' >"$ARTIFICER_DIR/start.json"
result_json delivered "$STUB_PR_URL" "" >"$ARTIFICER_DIR/follow-up.json"
export FOLLOW_UP_EXIT=0
run_step "Report the result"
check "follow-up result is used" 0 $?

assert_failure() { # description, expected text
  check "$1: exits 1" 1 "$2"
  calls=$(cat "$CALLS")
  contains "$1: comments the run link" "$RUN_URL" "$calls"
  contains "$1: comments the failure" "$3" "$calls"
  contains "$1: removes the claimed label" "gh issue edit $ISSUE_URL --remove-label artificer:claimed" "$calls"
}

reset_fixture
echo '{"threadId":"t1"}' >"$ARTIFICER_DIR/start.json"
export AGENT_EXIT=1
run_step "Report the result"
assert_failure "agent exit 1" $? "exit 1"

reset_fixture
echo '{"threadId":"t1"}' >"$ARTIFICER_DIR/start.json"
export AGENT_EXIT=2
run_step "Report the result"
assert_failure "agent exit 2" $? "exit 2"

reset_fixture
echo '{"threadId":"t1"}' >"$ARTIFICER_DIR/start.json"
echo '{"threadId":"t1"}' >"$ARTIFICER_DIR/follow-up.json"
export FOLLOW_UP_EXIT=0
run_step "Report the result"
assert_failure "still-missing result" $? "no result"

reset_fixture
echo '{"threadId":"t1"}' >"$ARTIFICER_DIR/start.json"
echo '{"threadId":"t1"}' >"$ARTIFICER_DIR/follow-up.json"
export FOLLOW_UP_EXIT=1
run_step "Report the result"
assert_failure "follow-up exit 1" $? "exit 1"

reset_fixture
result_json blocked "" "needs a product decision" >"$ARTIFICER_DIR/start.json"
run_step "Report the result"
assert_failure "blocked without PR is an agent error" $? "agent error: blocked result requires a pull request"
contains "invalid blocked result is reported as failed" "Artificer failed:" "$(cat "$CALLS")"

reset_fixture
result_json failed "$STUB_PR_URL" "required CI failed" >"$ARTIFICER_DIR/start.json"
run_step "Report the result"
assert_failure "failed result with a pull request" $? "required CI failed"
contains "failed result names the pull request" "Pull request: $STUB_PR_URL" "$(cat "$CALLS")"

reset_fixture
result_json blocked "$STUB_PR_URL" "live host render unavailable." >"$ARTIFICER_DIR/start.json"
run_step "Report the result"
assert_failure "blocked delivery" $? "Artificer blocked: live host render unavailable. Draft pull request: $STUB_PR_URL."
lacks "blocked delivery is not called failed" "Artificer failed:" "$(cat "$CALLS")"

reset_fixture
result_json delivered "" "" >"$ARTIFICER_DIR/start.json"
run_step "Report the result"
assert_failure "delivered without a pull request" $? "no pull request"

reset_fixture
export JOB_STATUS=failure AGENT_EXIT=
run_step "Report the result"
assert_failure "failed setup step" $? "failure"

reset_fixture
echo "no pull request found" >"$ARTIFICER_DIR/reason"
export JOB_STATUS=failure
echo '{"threadId":"t1"}' >"$ARTIFICER_DIR/start.json"
run_step "Report the result"
assert_failure "recorded reason" $? "no pull request found"

reset_fixture
unset ARTIFICER_DIR
export JOB_STATUS=cancelled AGENT_EXIT=
run_step "Report the result"
assert_failure "cancelled before setup" $? "cancelled"

echo "plugin manifests"
claude_version=$(jq -r .version "$plugin/.claude-plugin/plugin.json" 2>/dev/null)
codex_version=$(jq -r .version "$plugin/.codex-plugin/plugin.json" 2>/dev/null)
check "manifest versions match" "$claude_version" "$codex_version"
check "plugin name" darrow-automations-github "$(jq -r .name "$plugin/.claude-plugin/plugin.json" 2>/dev/null)"
check "Codex manifest points at ./skills/" ./skills/ "$(jq -r .skills "$plugin/.codex-plugin/plugin.json" 2>/dev/null)"

if ((failures > 0)); then
  echo "$failures failure(s)"
  exit 1
fi
echo "all passed"
