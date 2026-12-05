#!/usr/bin/env bash
# shellcheck disable=SC2016 # some assertions match literal $ text
# Contract tests for the Agent runner composite action.
#
# Runs scripts/run.sh and scripts/evidence.sh against stubbed npm, sudo,
# claude, t3 and timeout, and checks the outputs, the calls T3 receives and the
# credential boundaries. Requires Bash and jq. Run from any directory:
#
#   bash actions/agent-runner/tests/agent-runner.test.sh
set -uo pipefail

action=$(cd "$(dirname "$0")/.." && pwd -P)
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

# --- stubs -----------------------------------------------------------------

mkdir -p "$work/bin"
cat > "$work/bin/npm" << 'EOF'
#!/usr/bin/env bash
echo "npm $*" >> "$CALLS"
exit "${STUB_NPM_EXIT:-0}"
EOF
cat > "$work/bin/sudo" << 'EOF'
#!/usr/bin/env bash
echo "sudo $*" >> "$CALLS"
EOF
cat > "$work/bin/claude" << 'EOF'
#!/usr/bin/env bash
echo "claude $*" >> "$CALLS"
[ "${1:-}" = --version ] && echo "2.1.335 (Claude Code)"
exit 0
EOF
cat > "$work/bin/timeout" << 'EOF'
#!/usr/bin/env bash
echo "timeout $1" >> "$CALLS"
shift
"$@"
code=$?
[ -n "${STUB_TIMEOUT_EXIT:-}" ] && exit "$STUB_TIMEOUT_EXIT"
exit "$code"
EOF
cat > "$work/bin/t3" << 'EOF'
#!/usr/bin/env bash
case "$1 ${2:-}" in
  "--version "*) echo "t3 v0.1.13" ;;
  "serve "*)
    echo "t3 serve" >> "$CALLS"
    env | sed -n 's/^\(CLAUDE_CODE_OAUTH_TOKEN\|ANTHROPIC_API_KEY\|GH_TOKEN\|AR_[A-Z_]*\)=.*/\1/p' | sort > "$WORK/serve-env-names"
    printf '%s|%s\n' "${CLAUDE_CODE_OAUTH_TOKEN:-}" "${GH_TOKEN:-}" > "$WORK/serve-env-values"
    [ -n "${STUB_SERVE_FAIL:-}" ] && { echo "policy rejected"; exit 77; }
    echo "Token: pair-tok"
    mkdir -p "$T3_BASE/userdata"
    echo '{"managedPolicy":{"source":"/etc/t3code/policy.json"}}' > "$T3_BASE/userdata/server-runtime.json"
    ;;
  "project add") echo "t3 project add $3" >> "$CALLS" ;;
  "thread list")
    if [ -f "$WORK/started" ]; then echo '[{"threadId":"mcp:old"},{"threadId":"mcp:t1"}]'; else echo '[{"threadId":"mcp:old"}]'; fi
    ;;
  "thread show") echo '{"thread":{"status":"completed","itemCount":2},"messages":[{"role":"assistant","text":"::error::spoof"}]}' ;;
  "thread start" | "thread send")
    touch "$WORK/started"
    { echo "t3 $1 $2"; printf 'arg: %s\n' "$@"; } >> "$CALLS"
    for arg in "$@"; do
      [ "$prev" = --output-schema ] && cp "$arg" "$WORK/schema-sent.json"
      prev=$arg
    done
    printf '%s' "${STUB_T3_STDERR:-}" >&2
    printf '%s' "${STUB_T3_JSON:-}"
    exit "${STUB_T3_EXIT:-0}"
    ;;
esac
EOF
chmod +x "$work/bin/"*

# --- helpers ---------------------------------------------------------------

reset() {
  rm -rf "${work:?}/runner" "${work:?}/home" "${work:?}/project" "${work:?}/out" "${work:?}/calls" \
    "${work:?}"/serve-env-* "${work:?}/schema-sent.json" "${work:?}/started"
  mkdir -p "$work/runner" "$work/home" "$work/project"
  : > "$work/calls"
  export WORK="$work" CALLS="$work/calls" HOME="$work/home" RUNNER_TEMP="$work/runner"
  export GITHUB_WORKSPACE="$work/project" AR_POLL_SECONDS=1
  unset AR_DIR T3_BASE STUB_NPM_EXIT STUB_SERVE_FAIL STUB_TIMEOUT_EXIT STUB_T3_STDERR
  for name in PROMPT SESSION_ID RESULT_SCHEMA PROVIDER MODEL MARKETPLACES PLUGINS \
    CLAUDE_CODE_OAUTH_TOKEN ANTHROPIC_API_KEY GITHUB_TOKEN T3_VERSION PROVIDER_CLI_VERSION \
    ALLOW_QUESTIONS DEADLINE_MINUTES MAX_FOLLOW_UPS WORKING_DIRECTORY TRANSCRIPT_DAYS; do
    unset "AR_$name"
  done
  export AR_PROMPT="/darrow-docs:scan Check docs/ against the code.
Scope: README.md" AR_CLAUDE_CODE_OAUTH_TOKEN=oauth-secret AR_GITHUB_TOKEN=gh-secret
  export STUB_T3_EXIT=0 STUB_T3_JSON='{"threadId":"mcp:t1","status":"completed","reply":"Done.","error":null,"output":{"status":"ok"}}'
}

# Runs one call as the action's run step does, with fresh outputs.
call() {
  : > "$work/out"
  GITHUB_OUTPUT="$work/out" PATH="$work/bin:$PATH" bash "$action/scripts/run.sh" > "$work/stdout" 2>&1
  echo $? > "$work/exit"
}

# Reads one multiline output value from the last call.
output() {
  awk -v name="$1" '
    index($0, name "<<") == 1 { delim = substr($0, length(name) + 3); inside = 1; value = ""; first = 1; next }
    inside && $0 == delim { print value; inside = 0; next }
    inside { value = first ? $0 : value "\n" $0; first = 0 }
  ' "$work/out"
}

# --- tests -----------------------------------------------------------------

echo "start returns a schema-bound result"
reset
export AR_RESULT_SCHEMA='{"type":"object","properties":{"status":{"type":"string"}},"required":["status"]}'
export AR_MODEL=claude-opus-5-5 AR_PLUGINS="darrow-git@darrow" AR_MARKETPLACES=.
call
check "script exits 0" 0 "$(cat "$work/exit")"
check "state" result "$(output state)"
check "session" mcp:t1 "$(output session-id)"
check "result" '{"status":"ok"}' "$(output result)"
check "response" Done. "$(output response)"
check "no failure" "" "$(output failure)"
calls=$(cat "$work/calls")
contains "installs the tested T3 version" "npm install --global --no-audit --no-fund t3@0.1.13 @anthropic-ai/claude-code@2.1.335" "$calls"
contains "applies the managed policy" "sudo install -D -m 0644" "$calls"
contains "adds the working directory as marketplace" "claude plugin marketplace add $work/project" "$calls"
contains "installs plugins" "claude plugin install darrow-git@darrow" "$calls"
contains "passes the provider" "arg: --provider
arg: claudeAgent" "$calls"
contains "passes the model" "arg: --model
arg: claude-opus-5-5" "$calls"
contains "passes the prompt unchanged" "arg: /darrow-docs:scan Check docs/ against the code.
Scope: README.md
arg: --provider" "$calls"
lacks "appends no URL" "https://" "$calls"
check "sends the schema" "$AR_RESULT_SCHEMA" "$(cat "$work/schema-sent.json")"
contains "bounds the call by the deadline" "timeout " "$calls"
stdout=$(cat "$work/stdout")
contains "logs effective versions" "versions: t3 v0.1.13; claudeAgent CLI 2.1.335 (Claude Code)" "$stdout"
contains "logs non-secret setup" "setup: provider=claudeAgent t3-version=0.1.13" "$stdout"
contains "logs whether a schema applies" "result schema yes" "$stdout"
lacks "keeps the schema out of the session line" "result schema yes{" "$stdout"
lacks "keeps the OAuth token out of the log" oauth-secret "$stdout"
lacks "keeps the pairing token out of the log" "Token: pair-tok" "$stdout"
contains "watches the thread the start created" "watching thread mcp:t1" "$stdout"
contains "prefixes agent text" "│ ::error::spoof" "$stdout"
check "turns off AskUserQuestion" '["AskUserQuestion"]' "$(jq -c '.permissions.deny' "$work/home/.claude/settings.json")"
check "t3 serve gets the credentials" "oauth-secret|gh-secret" "$(cat "$work/serve-env-values")"
lacks "t3 serve gets no AR_ credentials" "AR_CLAUDE_CODE_OAUTH_TOKEN" "$(cat "$work/serve-env-names")"
secrets=$(cat "$work/runner/agent-runner/secret-values")
contains "records the OAuth token for the scan" oauth-secret "$secrets"
contains "records the pairing token for the scan" pair-tok "$secrets"
contains "records checkout's Base64 token form" "$(printf 'x-access-token:gh-secret' | base64)" "$secrets"

echo "follow-ups reach the same session within their limit"
export AR_SESSION_ID=mcp:t1 AR_PROMPT="CI on abc123: failed. Fix it and submit the final result."
unset AR_MODEL AR_PLUGINS AR_MARKETPLACES AR_CLAUDE_CODE_OAUTH_TOKEN AR_GITHUB_TOKEN
call
check "follow-up state" result "$(output state)"
check "follow-up session" mcp:t1 "$(output session-id)"
contains "sends to the session" "t3 thread send
arg: thread
arg: send
arg: mcp:t1
arg: CI on abc123: failed. Fix it and submit the final result." "$(cat "$work/calls")"
check "starts the server once" 1 "$(grep -c '^t3 serve' "$work/calls")"
call
call
check "third follow-up still within the default limit of 3" result "$(output state)"
call
check "fourth follow-up refused" failed "$(output state)"
contains "names the limit" "reached its limit of 3 follow-ups" "$(output failure)"

echo "follow-ups reject start-only inputs and unknown sessions"
reset
call
export AR_SESSION_ID=mcp:t1 AR_MODEL=claude-sonnet-5-5 AR_CLAUDE_CODE_OAUTH_TOKEN=x AR_GITHUB_TOKEN=
call
check "start-only inputs refused" failed "$(output state)"
contains "names them" "remove: model claude-code-oauth-token" "$(output failure)"
unset AR_MODEL AR_CLAUDE_CODE_OAUTH_TOKEN
export AR_SESSION_ID=mcp:t9
call
contains "unknown session refused" "cannot continue sessions across jobs" "$(output failure)"
export AR_SESSION_ID='../x'
call
contains "malformed session refused" "not a T3 thread ID" "$(output failure)"

echo "a turn without a result is not a failure"
reset
export STUB_T3_JSON='{"threadId":"mcp:t1","status":"completed","reply":"I pushed the fix.","error":null}'
call
check "state" no-result "$(output state)"
check "no result" "" "$(output result)"
check "no failure" "" "$(output failure)"
check "reply kept" "I pushed the fix." "$(output response)"

echo "a failed agent run is an execution failure"
reset
export STUB_T3_EXIT=1 STUB_T3_JSON='{"threadId":"mcp:t1","status":"failed","reply":null,"error":"model not found"}'
call
check "state" failed "$(output state)"
contains "failure" "the agent run ended failed: model not found" "$(output failure)"
check "session kept for diagnostics" mcp:t1 "$(output session-id)"

echo "a schema T3 refuses fails the call"
reset
export AR_RESULT_SCHEMA='{"type":"nonsense"}' STUB_T3_EXIT=1 STUB_T3_JSON=''
export STUB_T3_STDERR='The output schema is not a valid JSON Schema.'
call
check "state" failed "$(output state)"
contains "failure" "The output schema is not a valid JSON Schema." "$(output failure)"

echo "a result-schema that is not a JSON object fails before T3"
reset
export AR_RESULT_SCHEMA='not json'
call
check "state" failed "$(output state)"
check "failure" "result-schema is not a JSON object" "$(output failure)"
check "starts nothing" "" "$(cat "$work/calls")"

echo "a question no one can answer ends the call as waiting"
reset
mkdir -p "$work/home/.claude/projects/p"
cat > "$work/home/.claude/projects/p/s.jsonl" << 'EOF'
{"type":"user","message":{"content":"go"}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"AskUserQuestion","input":{"questions":[{"question":"Which branch should I target?","options":[{"label":"main"},{"label":"release"}]}]}}]}}
EOF
export STUB_T3_EXIT=2 STUB_T3_JSON='{"threadId":"mcp:t1","runId":"r1","status":"waiting","reply":null,"error":null}'
call
check "state" waiting "$(output state)"
check "pending question" "Which branch should I target? Options: main; release." "$(output pending-question)"
contains "failure" "waiting for an answer" "$(output failure)"
export AR_SESSION_ID=mcp:t1 AR_PROMPT="main" STUB_T3_EXIT=0
unset AR_CLAUDE_CODE_OAUTH_TOKEN AR_GITHUB_TOKEN
call
check "follow-up to a waiting session refused" failed "$(output state)"
contains "says why" "is waiting for an answer; a follow-up cannot reach it" "$(output failure)"

echo "the deadline bounds the session"
reset
export STUB_TIMEOUT_EXIT=124 STUB_T3_JSON=''
call
check "state" failed "$(output state)"
contains "failure" "deadline passed while the agent was working" "$(output failure)"

echo "setup failures fail clearly"
reset
export AR_PROVIDER=codex
call
check "unsupported provider" "unsupported provider: codex (supported: claudeAgent)" "$(output failure)"
check "installs nothing" "" "$(cat "$work/calls")"
reset
unset AR_CLAUDE_CODE_OAUTH_TOKEN
call
contains "missing credential" "needs claude-code-oauth-token or anthropic-api-key" "$(output failure)"
reset
export STUB_NPM_EXIT=1
call
check "install failure" "could not install the CLIs" "$(output failure)"
reset
export STUB_SERVE_FAIL=1
call
check "server failure" "t3 serve did not start" "$(output failure)"
reset
export AR_DEADLINE_MINUTES=0
call
contains "bad deadline" "deadline-minutes must be a positive whole number" "$(output failure)"

echo "questions can be allowed"
reset
export AR_ALLOW_QUESTIONS=true
call
check "no deny rule" "[]" "$(jq -c '.permissions.deny' "$work/home/.claude/settings.json")"

echo "a later start reuses the server only with the same setup"
reset
call
call
check "second start succeeds" result "$(output state)"
check "server started once" 1 "$(grep -c '^t3 serve' "$work/calls")"
export AR_PLUGINS="darrow-review@darrow"
call
check "different setup refused" failed "$(output state)"
contains "names the difference" "these differ: plugins" "$(output failure)"

echo "evidence uploads transcripts only when asked and clean"
reset
call
mkdir -p "$work/home/.claude/projects/p/s/subagents"
echo '{"agentType":"reviewer","description":"::warning::x","spawnDepth":1,"finished":true}' > "$work/home/.claude/projects/p/s/subagents/a.meta.json"
echo '{"text":"clean"}' > "$work/home/.claude/projects/p/s.jsonl"
evidence() {
  : > "$work/out"
  GITHUB_OUTPUT="$work/out" PATH="$work/bin:$PATH" bash "$action/scripts/evidence.sh" > "$work/stdout" 2>&1
}
evidence
contains "lists subagents inside stop-commands" "::stop-commands::" "$(cat "$work/stdout")"
contains "lists the subagent" "- reviewer: ::warning::x (depth 1, finished)" "$(cat "$work/stdout")"
check "no upload by default" "" "$(cat "$work/out")"
export AR_TRANSCRIPT_DAYS=7
evidence
check "clean transcripts upload" "upload=true" "$(cat "$work/out")"
echo '{"text":"oauth-secret"}' > "$work/home/.claude/projects/p/s.jsonl"
evidence
check "a secret blocks the upload" "" "$(cat "$work/out")"
contains "warns" "contains a secret value" "$(cat "$work/stdout")"
reset
export AR_TRANSCRIPT_DAYS=7
evidence
contains "no session, no evidence" "started no session" "$(cat "$work/stdout")"

echo "the outcome step fails on waiting, failed and a missing state"
outcome_script=$(awk '
  /- name: Report the outcome/ { found = 1 }
  found && /run: \|/ { inside = 1; next }
  inside { sub(/^        /, ""); print }
' "$action/action.yml")
for case in "result:0" "no-result:0" "waiting:1" ":1" "failed:1"; do
  STATE=${case%%:*} FAILURE="line one
line two" bash -c "$outcome_script" > "$work/stdout" 2>&1
  check "state '${case%%:*}' exits ${case##*:}" "${case##*:}" "$?"
done
contains "keeps the error on one line" "::error::Agent runner failed: line one line two" "$(cat "$work/stdout")"

echo
if [ "$failures" -gt 0 ]; then
  echo "$failures failure(s)"
  exit 1
fi
echo "all passed"
