#!/usr/bin/env bash
# shellcheck disable=SC2016 # the assertions match literal $ and ${{ text in the template
# Tests for the Artificer workflow template that setup-artificer renders.
#
# Validates assets/artificer.yml with actionlint, checks its defaults, how it
# calls the Agent runner and wires its CI rounds, and runs its own step scripts
# (the limits check, the CI wait, the last-turn lookup and the report) against
# stubbed gh, git, timeout and sleep. Requires Bash, jq and actionlint 1.7.11
# or later (set ACTIONLINT to its path when it is not on PATH). Run from any
# directory:
#
#   bash plugins/automation/darrow-automations-github/tests/artificer-template.test.sh
set -uo pipefail

plugin=$(cd "$(dirname "$0")/.." && pwd -P)
workflow=$plugin/skills/setup-artificer/assets/artificer.yml
actionlint=${ACTIONLINT:-actionlint}
work=$(cd "$(mktemp -d)" && pwd -P)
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

# Print one step's block: from its "- name:" line to the next step.
step_block() {
  awk -v want="      - name: $1" '
    $0 == want { inside = 1; print; next }
    inside && /^      - / { exit }
    inside && match($0, /[^ ]/) && RSTART <= 6 && !/^      #/ { exit }
    inside { print }
  ' "$workflow"
}

# Print one step's run script without its YAML indentation.
step_script() {
  awk '
    /^        run: \|$/ { inside = 1; next }
    inside && match($0, /[^ ]/) && RSTART <= 10 { exit }
    inside { sub(/^          /, ""); print }
  ' <<< "$(step_block "$1")"
}

step_names() { sed -n 's/^      - name: //p' "$workflow"; }

# Run a step script as GitHub does: bash --noprofile --norc -eo pipefail.
run_step() {
  step_script "$1" > "$work/step.sh"
  (cd "$work/checkout" && PATH="$work/bin:$PATH" bash --noprofile --norc -eo pipefail "$work/step.sh") \
    > "$work/stdout" 2> "$work/stderr"
}

# Reads one output value, plain or multiline, from the last step.
output() {
  awk -v name="$1" '
    index($0, name "=") == 1 { print substr($0, length(name) + 2); exit }
    index($0, name "<<") == 1 { delim = substr($0, length(name) + 3); inside = 1; value = ""; first = 1; next }
    inside && $0 == delim { print value; exit }
    inside { value = first ? $0 : value "\n" $0; first = 0 }
  ' "$GITHUB_OUTPUT"
}

# --- stubs -----------------------------------------------------------------

mkdir -p "$work/bin"
cat > "$work/bin/gh" << 'EOF'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >> "$CALLS"
case "$1 $2" in
  "pr view")
    case "$*" in
      *headRefOid*) [[ -n "$STUB_SHA" ]] || exit 1; echo "$STUB_SHA" ;;
      *) [[ -n "$STUB_PR_URL" ]] || { echo "no pull requests found" >&2; exit 1; }; echo "$STUB_PR_URL" ;;
    esac ;;
  "pr checks")
    # STUB_CHECKS: required, optional (none is required) or none (no checks yet).
    [[ "$*" == *--watch* ]] && exit "$STUB_WATCH_EXIT"
    [[ "$STUB_CHECKS" == none ]] && { echo "no checks reported" >&2; exit 1; }
    [[ "$STUB_CHECKS" == optional && "$*" == *--required* ]] && { echo "no required checks reported" >&2; exit 1; }
    # Stand in for the --jq filters: failing checks, or the buckets.
    case "$*" in
      *select*) printf '%s\n' "$STUB_FAILING" ;;
      *bucket*) echo "$STUB_BUCKETS" ;;
    esac ;;
esac
exit 0
EOF
cat > "$work/bin/timeout" << 'EOF'
#!/usr/bin/env bash
printf 'timeout %s\n' "$*" >> "$CALLS"
[[ -n "$STUB_TIMED_OUT" ]] && exit 124
shift
exec "$@"
EOF
cat > "$work/bin/git" << 'EOF'
#!/usr/bin/env bash
printf 'git %s\n' "$*" >> "$CALLS"
[[ "$*" == "branch --show-current" ]] && echo "$STUB_BRANCH"
exit 0
EOF
printf '#!/bin/sh\nexit 0\n' > "$work/bin/sleep"
chmod +x "$work/bin/"*

reset() {
  rm -rf "${work:?}/checkout" "${work:?}/runner" "${work:?}/github"
  mkdir -p "$work/checkout" "$work/runner" "$work/github"
  : > "$work/calls"
  : > "$work/github/output"
  : > "$work/github/env"
  export CALLS="$work/calls" RUNNER_TEMP="$work/runner" ARTIFICER_DIR="$work/runner/artificer"
  export GITHUB_OUTPUT="$work/github/output" GITHUB_ENV="$work/github/env"
  export ISSUE_URL="https://github.com/BjRo/darrow/issues/7"
  export RUN_URL="https://github.com/BjRo/darrow/actions/runs/99"
  export ARTIFICER_TIMEOUT_MINUTES=240 ARTIFICER_DEADLINE_MINUTES=220
  export ARTIFICER_MAX_FOLLOW_UPS=3 ARTIFICER_CI_WAIT_MINUTES=60
  export GH_TOKEN=stub JOB_STATUS=success CLAIM=success LIMITS_PROBLEM='' TURN=0
  export STATE=result RESULT='' FAILURE='' QUESTION='' TRANSCRIPT_URL=''
  export STUB_PR_URL="https://github.com/BjRo/darrow/pull/8" STUB_SHA=abc123 STUB_BRANCH=feat/7-widget
  export STUB_CHECKS=required STUB_BUCKETS=pass STUB_WATCH_EXIT=0 STUB_TIMED_OUT='' STUB_FAILING=''
}

result() { # status prUrl blocker
  jq -cn --arg s "$1" --arg p "$2" --arg b "$3" \
    '{status: $s, prUrl: (if $p == "" then null else $p end), blocker: (if $b == "" then null else $b end)}'
}

# --- structure -------------------------------------------------------------

echo "validity"
if command -v "$actionlint" > /dev/null 2>&1; then
  if lint=$("$actionlint" "$workflow" 2>&1); then pass "actionlint reports no errors"; else fail "actionlint: $lint"; fi
else
  fail "actionlint not found; install it or set ACTIONLINT"
fi

echo "template defaults"
text=$(cat "$workflow")
contains "default recipe" "      ARTIFICER_RECIPE: /darrow-ticket-to-pr:ticket-to-pr" "$text"
contains "default marketplace is the Darrow repository" "      ARTIFICER_MARKETPLACES: BjRo/darrow" "$text"
contains "default plugins are the recipe and the plugins it calls" $'      ARTIFICER_PLUGINS: >-\n        darrow-ticket-to-pr@darrow\n        darrow-adaptive-goal@darrow\n        darrow-readiness-gate@darrow\n        darrow-review@darrow\n        darrow-git@darrow\n        darrow-pstack@darrow\n        darrow-matt-pocock@darrow\n' "$text"
contains "transcripts are off by default" '      ARTIFICER_TRANSCRIPT_DAYS: "0"' "$text"
check "the toolchain block holds only the commented example" \
  "      # >>> artificer toolchain >>>
      # setup-artificer writes the repository's official setup actions here, with
      # dependency caching, so the agent finds its tools installed. Example:
      #
      # - name: Set up Node.js
      #   uses: actions/setup-node@v4
      #   with:
      #     node-version-file: .nvmrc
      #     cache: npm
      # <<< artificer toolchain <<<" \
  "$(sed -n '/^      # >>> artificer toolchain >>>$/,/^      # <<< artificer toolchain <<<$/p' "$workflow")"
for name in ARTIFICER_TIMEOUT_MINUTES ARTIFICER_DEADLINE_MINUTES ARTIFICER_MAX_FOLLOW_UPS ARTIFICER_CI_WAIT_MINUTES; do
  contains "the header documents $name" "#   $name" "$text"
done
contains "the header names the Agent runner" "https://github.com/BjRo/darrow/tree/main/actions/agent-runner" "$text"
for copied in ARTIFICER_CLI_PACKAGES ARTIFICER_QUIET_SECONDS "t3 serve --base-dir" /etc/t3code/policy.json \
  harness-evidence "Install the CLIs" "Collect the evidence" "Upload the transcripts"; do
  lacks "no copied runner machinery: $copied" "$copied" "$text"
done

echo "trigger, claim and tokens"
text=$(cat "$workflow")
contains "triggers on issues labeled" $'on:\n  issues:\n    types: [labeled]' "$text"
contains "job runs only for artificer:ready" "if: github.event.label.name == 'artificer:ready'" "$text"
contains "per-issue concurrency group" 'group: artificer-issue-${{ github.event.issue.number }}' "$text"
contains "concurrency does not cancel a running delivery" "cancel-in-progress: false" "$text"
contains "job timeout comes from the repository variable" \
  "timeout-minutes: \${{ fromJSON(vars.ARTIFICER_TIMEOUT_MINUTES || '240') }}" "$text"
for pair in DEADLINE_MINUTES:220 MAX_FOLLOW_UPS:3 CI_WAIT_MINUTES:60 TIMEOUT_MINUTES:240; do
  name=ARTIFICER_${pair%%:*}
  contains "$name defaults to ${pair#*:}" "$name: \${{ vars.$name || '${pair#*:}' }}" "$text"
done
check "the limits are checked before the claim" "Check the limits|Claim the issue" \
  "$(step_names | head -n 2 | paste -sd '|' -)"
contains "claim uses the workflow token" 'GH_TOKEN: ${{ github.token }}' "$(step_block "Claim the issue")"
contains "report uses the workflow token" 'GH_TOKEN: ${{ github.token }}' "$(step_block "Report the result")"
contains "checkout uses the Artificer PAT" 'token: ${{ secrets.ARTIFICER_GITHUB_TOKEN }}' \
  "$(step_block "Check out with the Artificer token")"
check "the OAuth token secret appears once" 1 "$(grep -c 'secrets.CLAUDE_CODE_OAUTH_TOKEN' "$workflow")"
contains "toolchain block start marker" "# >>> artificer toolchain >>>" "$text"
contains "toolchain block end marker" "# <<< artificer toolchain <<<" "$text"
lacks "no copied T3 machinery" "nohup t3 serve" "$text"
lacks "no copied thread watcher" "watch-thread" "$text"
contains "DO_NOT_TRACK stays set" '      DO_NOT_TRACK: "1"' "$text"

echo "runner calls"
runner_ref='uses: BjRo/darrow/actions/agent-runner@runner-v0.1'
check "six runner calls use the floating reference" 6 "$(grep -c "$runner_ref" "$workflow")"
check "no other runner reference" 6 "$(grep -c 'uses: .*actions/agent-runner' "$workflow")"
start=$(step_block "Start the recipe session")
contains "start prompt is the recipe and the issue" 'prompt: ${{ env.ARTIFICER_RECIPE }} ${{ env.ISSUE_URL }}' "$start"
for input in 'result-schema: ${{ env.ARTIFICER_RESULT_SCHEMA }}' 'provider: ${{ env.ARTIFICER_PROVIDER }}' \
  'model: ${{ env.ARTIFICER_MODEL }}' 'marketplaces: ${{ env.ARTIFICER_MARKETPLACES }}' \
  'plugins: ${{ env.ARTIFICER_PLUGINS }}' 'claude-code-oauth-token: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}' \
  'github-token: ${{ secrets.ARTIFICER_GITHUB_TOKEN }}' 'deadline-minutes: ${{ env.ARTIFICER_DEADLINE_MINUTES }}' \
  'max-follow-ups: ${{ env.ARTIFICER_MAX_FOLLOW_UPS }}'; do
  contains "start passes ${input%%:*}" "$input" "$start"
done
artifact='transcript-artifact-name: artificer-transcripts-issue-${{ github.event.issue.number }}-attempt-${{ github.run_attempt }}'
check "every call keeps the transcript artifact name" 6 "$(grep -cF "$artifact" "$workflow")"
check "every call passes the transcript days" 6 \
  "$(grep -cF 'transcript-retention-days: ${{ env.ARTIFICER_TRANSCRIPT_DAYS }}' "$workflow")"
schema=$(sed -n '/^      ARTIFICER_RESULT_SCHEMA: >-$/,/additionalProperties/p' "$workflow" | tail -n +2 | tr -d '\n')
check "the result schema is valid JSON" '["blocker","prUrl","status"]' "$(jq -c '.required | sort' <<< "$schema" 2>&1)"

echo "CI rounds"
for k in 1 2 3 4 5; do
  ci=$(step_block "Wait for CI (round $k)")
  turn=$(step_block "Send the CI outcome (round $k)")
  contains "round $k waits after a turn without a result" \
    "if: steps.turn$((k - 1)).outputs.state == 'no-result' && fromJSON(env.ARTIFICER_MAX_FOLLOW_UPS) >= $k" "$ci"
  contains "round $k waits with the PAT" 'GH_TOKEN: ${{ secrets.ARTIFICER_GITHUB_TOKEN }}' "$ci"
  contains "round $k runs the wait script" "run: '\"\$ARTIFICER_DIR/wait-for-ci\" $k'" "$ci"
  contains "round $k sends only after its wait" "if: steps.ci$k.outcome == 'success'" "$turn"
  contains "round $k continues the first session" 'session-id: ${{ steps.turn0.outputs.session-id }}' "$turn"
  contains "round $k sends its message" "prompt: \${{ steps.ci$k.outputs.message }}" "$turn"
  contains "round $k asks for the same result" 'result-schema: ${{ env.ARTIFICER_RESULT_SCHEMA }}' "$turn"
done
check "exactly five rounds" 5 "$(step_names | grep -c '^Wait for CI (round')"

echo "injection"
while IFS= read -r name; do
  if grep -q '\${{' <<< "$(step_script "$name")"; then fail "step '$name' run script uses no expressions"; fi
done < <(step_names)
pass "run scripts checked for expressions"

# --- limits ----------------------------------------------------------------

echo "limits"
limits() { # TIMEOUT DEADLINE FOLLOW_UPS CI_WAIT
  reset
  export ARTIFICER_TIMEOUT_MINUTES=$1 ARTIFICER_DEADLINE_MINUTES=$2 ARTIFICER_MAX_FOLLOW_UPS=$3 ARTIFICER_CI_WAIT_MINUTES=$4
  run_step "Check the limits"
  echo "exit=$? problem=$(output problem)"
}
contains "defaults pass" "exit=0 problem=" "$(limits 240 220 3 60)"
contains "no CI rounds pass" "exit=0" "$(limits 240 220 0 60)"
contains "five CI rounds pass" "exit=0" "$(limits 240 230 5 60)"
contains "refuses a word" "exit=1 problem=ARTIFICER_DEADLINE_MINUTES must be a whole number" "$(limits 240 lots 3 60)"
contains "refuses an empty value" "exit=1 problem=ARTIFICER_CI_WAIT_MINUTES must be a whole number" "$(limits 240 220 3 '')"
contains "refuses a leading zero" "exit=1 problem=ARTIFICER_TIMEOUT_MINUTES must be a whole number" "$(limits 0240 220 3 60)"
contains "refuses a negative number" "exit=1" "$(limits 240 220 -1 60)"
contains "refuses more than five rounds" "exit=1 problem=ARTIFICER_MAX_FOLLOW_UPS is 6, but this workflow has 5 CI rounds" \
  "$(limits 240 220 6 60)"
contains "refuses a zero deadline" "exit=1 problem=ARTIFICER_DEADLINE_MINUTES and ARTIFICER_CI_WAIT_MINUTES must be at least 1" \
  "$(limits 240 0 3 60)"
contains "refuses a zero CI wait" "exit=1" "$(limits 240 220 3 0)"
contains "refuses a deadline within 10 minutes of the timeout" \
  "exit=1 problem=ARTIFICER_DEADLINE_MINUTES (231) must be at least 10 minutes under ARTIFICER_TIMEOUT_MINUTES (240)" \
  "$(limits 240 231 3 60)"
contains "accepts a deadline exactly 10 minutes under" "exit=0" "$(limits 240 230 3 60)"

# --- CI wait ---------------------------------------------------------------

echo "CI wait"
# ci_wait ROUND: writes the script, runs that round, prints exit, message and calls.
ci_wait() {
  step_script "Write the CI wait script" > "$work/write.sh"
  bash --noprofile --norc -eo pipefail "$work/write.sh" || {
    echo "write failed"
    return
  }
  (cd "$work/checkout" && PATH="$work/bin:$PATH" "$ARTIFICER_DIR/wait-for-ci" "$1") > "$work/stdout" 2> "$work/stderr"
  echo "exit=$?"
  echo "message=$(output message)"
  cat "$CALLS"
}
reset
out=$(ci_wait 1)
check "the step sets ARTIFICER_DIR" "ARTIFICER_DIR=$work/runner/artificer" "$(cat "$GITHUB_ENV")"
contains "passed: exits 0" "exit=0" "$out"
contains "passed: finds the PR from the checkout branch" "gh pr view feat/7-widget" "$out"
contains "passed: waits for required checks with an upper bound" \
  "timeout 60m gh pr checks https://github.com/BjRo/darrow/pull/8 --watch --fail-fast --required" "$out"
contains "passed: message" "message=Required CI on abc123: passed. Submit the final result." "$out"
contains "the message reaches the log" "Required CI on abc123: passed." "$(cat "$work/stdout")"

reset
export ARTIFICER_CI_WAIT_MINUTES=45
contains "waits for the configured minutes" "timeout 45m gh pr checks" "$(ci_wait 1)"

reset
export STUB_BUCKETS="fail pass" STUB_WATCH_EXIT=1 STUB_FAILING=$'- unit: https://ci/1\n- lint: https://ci/2'
out=$(ci_wait 1)
contains "failed: names the failing checks" \
  $'message=Required CI on abc123: failed.\nFailing checks:\n- unit: https://ci/1\n- lint: https://ci/2\nRepair the failure' "$out"
contains "failed: asks for a repair and a new turn" \
  "push, and end your turn without a result so Artificer waits for CI again. Or submit the final result." "$out"

reset
export STUB_BUCKETS="fail pass" STUB_WATCH_EXIT=1 STUB_FAILING="- unit: https://ci/1"
out=$(ci_wait 3)
contains "failed in the last round: asks for the result" \
  $'- unit: https://ci/1\nThis is the last CI round, so submit the final result now.' "$out"
lacks "failed in the last round: asks for no repair" "Repair the failure" "$out"

reset
export STUB_BUCKETS="cancel pass" STUB_FAILING=''
out=$(ci_wait 1)
contains "a cancelled check counts as failed" $'message=Required CI on abc123: failed.\nRepair' "$out"

reset
export STUB_CHECKS=optional STUB_BUCKETS="pass skipping"
out=$(ci_wait 1)
contains "no required checks: waits for all checks" \
  "timeout 60m gh pr checks https://github.com/BjRo/darrow/pull/8 --watch --fail-fast"$'\n' "$out"
contains "no required checks: says which checks it waited for" \
  "CI on abc123 (no check is required, so Artificer waited for all checks): passed. Submit" "$out"

reset
export STUB_CHECKS=none
out=$(ci_wait 1)
lacks "no checks at all: does not watch" "--watch" "$out"
check "no checks at all: retries for 5 minutes" 30 "$(grep -c -- '--required --json name' <<< "$out")"
contains "no checks at all: says so" "message=CI on abc123: no checks were reported within 5 minutes. Submit" "$out"

reset
export STUB_BUCKETS="pass pending" STUB_TIMED_OUT=1
contains "timeout: says the checks are still running" \
  "message=Required CI on abc123: still running after 60 minutes. Submit" "$(ci_wait 1)"
reset
export STUB_BUCKETS=pending STUB_WATCH_EXIT=1
contains "watch stopped early: says so" \
  "still running, but gh pr checks stopped watching (exit 1). Submit" "$(ci_wait 1)"
reset
export STUB_BUCKETS=""
contains "unreadable outcome: says so" "unknown, gh pr checks reported no outcome. Submit" "$(ci_wait 1)"

reset
export STUB_PR_URL=""
out=$(ci_wait 1)
contains "no PR: exits 0" "exit=0" "$out"
contains "no PR: asks for the result" "message=No pull request was found for branch feat/7-widget. Submit the final result." "$out"
lacks "no PR: waits for no CI" "gh pr checks" "$out"

reset
export STUB_SHA=""
out=$(ci_wait 1)
contains "unreadable head: fails the round" "exit=1" "$out"
contains "unreadable head: says why" "Could not read the head commit" "$(cat "$work/stderr")"

# --- last turn -------------------------------------------------------------

echo "last turn"
last_turn() {
  reset
  export OUTCOMES=$1
  run_step "Find the last turn"
  output turn
}
check "only the start ran" 0 "$(last_turn 'success skipped skipped skipped skipped skipped')"
check "two rounds ran" 2 "$(last_turn 'success success success skipped skipped skipped')"
check "a failed round counts" 1 "$(last_turn 'success failure skipped skipped skipped skipped')"
check "a cancelled round counts" 1 "$(last_turn 'success cancelled none none none none')"
check "all five rounds ran" 5 "$(last_turn 'success success success success success success')"
check "no turn ran" "" "$(last_turn 'none none none none none none')"
check "a skipped start" "" "$(last_turn 'skipped skipped skipped skipped skipped skipped')"

# --- report ----------------------------------------------------------------

echo "report"
report() {
  run_step "Report the result"
  echo "exit=$?"
  cat "$CALLS"
}
failed() { # description, output, expected text
  contains "$1: exits 1" "exit=1" "$2"
  contains "$1: comments the reason" "$3" "$2"
  contains "$1: comments the run link" "Run: $RUN_URL" "$2"
  contains "$1: releases the claim" "gh issue edit $ISSUE_URL --remove-label artificer:claimed" "$2"
}

reset
RESULT=$(result delivered "$STUB_PR_URL" "")
out=$(report)
contains "delivered: exits 0" "exit=0" "$out"
contains "delivered: comments the PR and the run" \
  "gh issue comment $ISSUE_URL --body Artificer delivered $STUB_PR_URL (result: delivered). Run: $RUN_URL" "$out"
lacks "delivered: keeps the claim" "--remove-label" "$out"
lacks "delivered without transcripts: no link" "Transcripts:" "$out"

reset
RESULT=$(result delivered "$STUB_PR_URL" "")
export TURN=2 TRANSCRIPT_URL=https://github.com/BjRo/darrow/actions/runs/99/artifacts/5
out=$(report)
contains "delivered after CI rounds: exits 0" "exit=0" "$out"
contains "delivered: links the transcripts" "Run: $RUN_URL Transcripts: $TRANSCRIPT_URL" "$out"

reset
export TURN=1 STATE=failed JOB_STATUS=failure FAILURE=$'Model claude-x is not advertised.\n'
out=$(report)
failed "runner failure" "$out" "Artificer failed: the agent run failed: Model claude-x is not advertised. Run:"

reset
export TURN=2 STATE=failed JOB_STATUS=failure FAILURE="the session deadline passed while the agent was working"
failed "deadline" "$(report)" "the agent run failed: the session deadline passed while the agent was working."

reset
export STATE=waiting JOB_STATUS=failure FAILURE="the agent is waiting for an answer" QUESTION=$'Which colour?\nRed or blue'
out=$(report)
failed "waiting" "$out" "Artificer failed: the agent asked a question that no one can answer during a run."
contains "waiting: quotes the question" $'The agent asked:\n\n> Which colour?\n> Red or blue\n\nAnswer it on this issue, then apply `artificer:ready` again.' "$out"

reset
export STATE=waiting JOB_STATUS=failure QUESTION=''
contains "waiting without text: says so" "> (the question text was not recorded)" "$(report)"

reset
export TURN=3 STATE=no-result
failed "follow-up limit" "$(report)" "the agent returned no result after 3 CI round(s)."

reset
export TURN=0 STATE=no-result ARTIFICER_MAX_FOLLOW_UPS=0
failed "no rounds allowed" "$(report)" "Artificer failed: the agent returned no result."

reset
export TURN=1 STATE=no-result JOB_STATUS=failure
failed "failed CI wait" "$(report)" "the job ended with status failure before a result."

reset
export TURN=1 STATE='' JOB_STATUS=cancelled
failed "cancelled during a turn" "$(report)" "the job ended with status cancelled before a result."

reset
export TURN=0 STATE='' JOB_STATUS=failure
failed "runner crash" "$(report)" "the Agent runner stopped without reporting a state."

reset
export TURN='' STATE='' JOB_STATUS=failure
failed "failed setup" "$(report)" "the job ended with status failure before the agent started."

reset
RESULT=$(result blocked "$STUB_PR_URL" "live host render unavailable.")
out=$(report)
failed "blocked delivery" "$out" "Artificer blocked: live host render unavailable. Draft pull request: $STUB_PR_URL. Run:"
lacks "blocked delivery is not called failed" "Artificer failed:" "$out"

reset
RESULT=$(result blocked "" "needs a product decision")
failed "blocked without PR" "$(report)" "Artificer failed: agent error: blocked result requires a pull request."

reset
RESULT=$(result failed "$STUB_PR_URL" "required CI failed")
failed "failed result" "$(report)" "the agent reported failed: required CI failed. Pull request: $STUB_PR_URL."

reset
RESULT=$(result delivered "" "")
failed "delivered without a PR" "$(report)" "the agent reported no pull request."

reset
export CLAIM=failure JOB_STATUS=failure TURN='' STATE='' \
  LIMITS_PROBLEM="ARTIFICER_MAX_FOLLOW_UPS is 6, but this workflow has 5 CI rounds"
out=$(report)
contains "bad limits: exits 1" "exit=1" "$out"
contains "bad limits: says why it did not start" \
  "Artificer did not start: ARTIFICER_MAX_FOLLOW_UPS is 6, but this workflow has 5 CI rounds. Run: $RUN_URL" "$out"
contains "bad limits: hands the issue back" \
  "gh issue edit $ISSUE_URL --remove-label artificer:ready --remove-label artificer:claimed" "$out"

reset
export CLAIM=failure JOB_STATUS=failure TURN='' STATE=''
contains "failed claim: says so" "Artificer did not start: the job ended with status failure before it claimed the issue." "$(report)"

echo
if ((failures > 0)); then
  echo "$failures check(s) failed"
  exit 1
fi
echo "all checks passed"
