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
  export STUB_BRANCH=feat/7-widget STUB_CHECKS=ready STUB_CHECKS_EXIT=0
  export STUB_FOLLOW_UP='{"threadId":"t1","output":{"status":"delivered","prUrl":"https://github.com/acme/widget/pull/8","blocker":null}}'
  export STUB_T3_EXIT=0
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
    case "$*" in
      *--watch*) exit "$STUB_CHECKS_EXIT" ;;
      *) [[ "$STUB_CHECKS" == ready ]] || { echo "no required checks reported on the 'x' branch" >&2; exit 1; } ;;
    esac ;;
esac
EOF
  cat >"$work/bin/t3" <<'EOF'
#!/usr/bin/env bash
printf 't3 %s\n' "$*" >>"$CALLS"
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
lacks "no step prints the t3 serve log" "t3-serve.log" "$(grep -v '> "$ARTIFICER_DIR/t3-serve.log"' "$template")"
contains "agent step adds the project" 't3 project add' "$agent_script"
contains "agent step starts the recipe thread" 't3 thread start . "$ARTIFICER_RECIPE $ISSUE_URL"' "$agent_script"
for flag in '--provider "$ARTIFICER_PROVIDER"' '--model "$ARTIFICER_MODEL"' '--wait' '--json' '--output-schema'; do
  contains "thread start passes $flag" "$flag" "$agent_script"
done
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

echo "required CI wait"
reset_fixture
result_json delivered "$STUB_PR_URL" "" >"$ARTIFICER_DIR/start.json"
run_step "Wait for required CI"
check "typed result skips the wait" 0 $?
check "typed result makes no calls" "" "$(cat "$CALLS")"

reset_fixture
echo '{"threadId":"t1","status":"completed"}' >"$ARTIFICER_DIR/start.json"
run_step "Wait for required CI"
check "missing result: wait exits 0" 0 $?
calls=$(cat "$CALLS")
contains "finds the PR from the checkout branch" "gh pr view $STUB_BRANCH" "$calls"
contains "waits for required checks" "gh pr checks $STUB_PR_URL --watch --required" "$calls"
contains "sends the CI facts to the same thread" "t3 thread send t1 Required CI on abc123: passed. Submit the final result." "$calls"
for flag in --wait --json --output-schema; do contains "follow-up passes $flag" "$flag" "$(grep 'thread send' "$CALLS")"; done
contains "records the follow-up exit code" "exit_code=0" "$(cat "$GITHUB_OUTPUT")"
check "stores the follow-up result" "delivered" "$(jq -r .output.status "$ARTIFICER_DIR/follow-up.json")"

reset_fixture
export STUB_CHECKS_EXIT=1
echo '{"threadId":"t1"}' >"$ARTIFICER_DIR/start.json"
run_step "Wait for required CI"
contains "reports failing required CI" "Required CI on abc123: failed" "$(cat "$CALLS")"

reset_fixture
export STUB_T3_EXIT=2
echo '{"threadId":"t1"}' >"$ARTIFICER_DIR/start.json"
run_step "Wait for required CI"
check "follow-up exit code does not fail the step" 0 $?
contains "records follow-up exit 2" "exit_code=2" "$(cat "$GITHUB_OUTPUT")"

reset_fixture
export STUB_PR_URL=""
echo '{"threadId":"t1"}' >"$ARTIFICER_DIR/start.json"
run_step "Wait for required CI"
check "missing PR fails the step" 1 $?
contains "missing PR leaves a reason" "pull request" "$(cat "$ARTIFICER_DIR/reason" 2>/dev/null)"
lacks "missing PR sends no follow-up" "thread send" "$(cat "$CALLS")"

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
assert_failure "blocked result" $? "needs a product decision"

reset_fixture
result_json failed "$STUB_PR_URL" "required CI failed" >"$ARTIFICER_DIR/start.json"
run_step "Report the result"
assert_failure "failed result with a pull request" $? "required CI failed"
contains "failed result names the pull request" "Pull request: $STUB_PR_URL" "$(cat "$CALLS")"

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
