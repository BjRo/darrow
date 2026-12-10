#!/usr/bin/env bash
# shellcheck disable=SC2016 # some assertions match literal $ text
# Tests for setup-merging: render-installation, check-secrets,
# check-prerequisites, ensure-labels and the installed validate-result.sh.
#
# Every fixture repository lives in a temporary directory outside the Darrow
# checkout. Rendered workflows are validated with actionlint. Requires Bash,
# Git, jq and actionlint (set ACTIONLINT to its path when it is not on PATH).
# Run from any directory:
#
#   bash plugins/automation/darrow-automations-github/tests/setup-merging.test.sh
set -uo pipefail

plugin=$(cd "$(dirname "$0")/.." && pwd -P)
skill="$plugin/skills/setup-merging"
scripts="$skill/scripts"
assets="$skill/assets"
runner=BjRo/darrow/actions/agent-runner@runner-v0.1
actionlint=${ACTIONLINT:-actionlint}
work=$(mktemp -d)
work=$(cd "$work" && pwd -P)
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

case $work in
  "$(cd "$plugin/../../.." && pwd -P)"/*) echo "fixture directory is inside the Darrow checkout: $work" >&2; exit 1 ;;
esac

repo="$work/target"
admission="$repo/.github/workflows/merging.yml"
workflow="$repo/.github/workflows/merging-agent.yml"
support="$repo/.github/merging"

reset_repo() {
  rm -rf "$repo"
  mkdir -p "$repo/docs"
  git -C "$repo" init --quiet
  printf '# Widget\n' >"$repo/README.md"
  git -C "$repo" add README.md
  git -C "$repo" -c user.name=t -c user.email=t@example.com commit --quiet -m init
}
commit_all() {
  git -C "$repo" add -A
  git -C "$repo" -c user.name=t -c user.email=t@example.com commit --quiet -m "$1"
}

# Run a script from a subdirectory of the fixture repository. Sets $out,
# $err and $code.
run() {
  local name=$1
  shift
  (cd "$repo/docs" && PATH="$work/bin:$PATH" bash "$scripts/$name" "$@") >"$work/stdout" 2>"$work/stderr"
  code=$?
  out=$(cat "$work/stdout")
  err=$(cat "$work/stderr")
}

lint() {
  local lint_out
  if ! command -v "$actionlint" >/dev/null 2>&1; then
    fail "$1 (actionlint not found; install it or set ACTIONLINT)"
  elif lint_out=$("$actionlint" "${@:2}" 2>&1); then
    pass "$1"
  else
    fail "$1: $lint_out"
  fi
}

value() { sed -n "s/^  $1: \"\{0,1\}\([^\"]*\)\"\{0,1\}$/\1/p" "$workflow"; }
plugins_of() { sed -n '/^  MERGING_PLUGINS: >-$/,/^  [#A-Z]/p' "$workflow" | sed -n 's/^    \([^ ]*\)$/\1/p' | tr '\n' ' '; }
toolchain_of() { sed -n '/# >>> merging toolchain >>>/,/# <<< merging toolchain <<</p' "$1"; }
# Print the run script of a named step in a workflow file.
step_script() {
  awk -v name="$2" '
    $0 == "      - name: " name { step = 1; next }
    step && /^      - / { exit }
    step && /^        run: \|$/ { script = 1; next }
    step && /^        run: / { sub(/^        run: /, ""); print; exit }
    script { sub(/^          /, ""); print }
  ' "$1"
}

echo "render-installation: fresh installation outside Darrow"
reset_repo
head_before=$(git -C "$repo" rev-parse HEAD)
run render-installation inspect
check "inspect exits 0" 0 "$code"
check "inspect reports no installation" "installation: none" "$out"
run render-installation write
check "fresh write exits 0" 0 "$code"
contains "reports the admission workflow" "wrote: $admission" "$out"
contains "reports the agent workflow" "wrote: $workflow" "$out"
for file in result.schema.json validate-result.sh; do
  contains "writes $file" "wrote: $support/$file" "$out"
  check "$file matches the bundled asset" "" "$(diff "$assets/$file" "$support/$file" 2>&1)"
done
check "the admission workflow matches the bundled asset" "" "$(diff "$assets/merging.yml" "$admission" 2>&1)"
lint "both fresh workflows pass actionlint" "$admission" "$workflow"
agent=$(cat "$workflow")
adm=$(cat "$admission")
contains "admission runs on the label event" "  pull_request_target:"$'\n'"    types: [labeled]" "$adm"
contains "only merge:ready admits a run" "if: github.event.label.name == 'merge:ready'" "$adm"
contains "admission keeps per-PR concurrency" "group: merging-admission-pr-\${{ github.event.pull_request.number }}" "$adm"
contains "admission dispatches the agent on the default branch" 'gh workflow run merging-agent.yml' "$adm"
contains "admission blocks when dispatch fails" "--remove-label merge:ready --add-label merge:blocked" "$adm"
lacks "admission runs no agent" "agent-runner" "$adm"
lacks "admission checks out no PR code" "actions/checkout" "$adm"
contains "the agent runs only on the default branch" "if: github.ref == format('refs/heads/{0}', github.event.repository.default_branch)" "$agent"
contains "the agent keeps per-PR concurrency" "group: merging-pr-\${{ inputs.pr_number }}" "$agent"
contains "the agent keeps cancel-in-progress off" "cancel-in-progress: false" "$agent"
contains "the agent clears an old block" "--remove-label merge:blocked" "$agent"
contains "the agent runs the merge recipe in Merging mode" "/darrow-merge-pr:merge-pr \${{ env.PR_URL }}"$'\n'"            Merging mode." "$agent"
contains "uses the recommended floating runner reference" "        uses: $runner" "$agent"
contains "defaults the Claude secret name" 'claude-code-oauth-token: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}' "$agent"
contains "defaults the GitHub secret name" 'github-token: ${{ secrets.ARTIFICER_GITHUB_TOKEN }}' "$agent"
contains "validates results with the installed validator" "bash .github/merging/validate-result.sh" "$agent"
contains "loads the installed schema" ".github/merging/result.schema.json" "$agent"
contains "the fallback reports merge:blocked" "--remove-label merge:ready --add-label merge:blocked" "$agent"
check "installs the merge recipe" "darrow-merge-pr@darrow " "$(plugins_of)"
check "adds the Darrow marketplace" BjRo/darrow "$(value MERGING_MARKETPLACES)"
all=$(cat "$admission" "$workflow" "$support/validate-result.sh" "$support/result.schema.json")
for darrow_only in "plugins/task-recipe" "scripts/validate-merge-result" "bun " "setup-bun" "setup-sevro" \
  "hooks:install" "marketplaces: ." "Save the Claude login" "BjRo/darrow/pull" "settings/actions/rules"; do
  lacks "drops the Darrow-only '$darrow_only'" "$darrow_only" "$all"
done
check "nothing is committed" "$head_before" "$(git -C "$repo" rev-parse HEAD)"
check "the installation is left uncommitted" "?? .github/" "$(git -C "$repo" status --porcelain)"

echo "render-installation: the installed agent steps run outside Darrow"
schema_step=$(step_script "$workflow" "Load the recipe result schema")
: >"$work/output"
(cd "$repo" && GITHUB_OUTPUT="$work/output" bash -e -c "$schema_step")
check "the schema step exits 0 in the target" 0 "$?"
transport=$(sed -n 's/^value=//p' "$work/output")
check "the transport schema drops only regex patterns" \
  "$(jq -c 'walk(if type == "object" then del(.pattern) else . end)' "$assets/result.schema.json")" "$transport"
lacks "the transport schema has no pattern" '"pattern"' "$transport"

echo "render-installation: rerun of an unchanged installation"
run render-installation inspect
contains "inspect reports a familiar installation" "installation: familiar" "$out"
for line in "claude-secret: CLAUDE_CODE_OAUTH_TOKEN" "github-secret: ARTIFICER_GITHUB_TOKEN" "runner: $runner" \
  "model: claude-opus-5-5" "marketplaces: BjRo/darrow" "plugins: darrow-merge-pr@darrow" "timeout: 240" \
  "deadline: 220" "transcript-days: 0" "toolchain: example" "admission: current" "schema: current" "validator: current"; do
  contains "inspect shows '$line'" "$line" "$out"
done
commit_all "ci: add Merging"
run render-installation write
check "an unchanged rerun exits 0" 0 "$code"
contains "an unchanged rerun reports no change" "unchanged: $workflow" "$out"
check "an unchanged rerun changes no file" "" "$(git -C "$repo" status --porcelain)"

echo "render-installation: rerun keeps custom configuration"
cat >"$work/toolchain" <<'EOF'
- name: Set up Node
  uses: actions/setup-node@v6
  with:
    node-version-file: .nvmrc
    cache: npm
- run: npm ci
- run: npx husky
EOF
custom_args=(--github-secret MERGING_GITHUB_TOKEN --claude-secret TEAM_CLAUDE_TOKEN
  --runner BjRo/darrow/actions/agent-runner@runner-v0.1.0 --model claude-sonnet-5-5
  --marketplaces "BjRo/darrow ." --plugins "darrow-merge-pr@darrow team-checks@team"
  --timeout 120 --deadline 100 --transcript-days 3 --toolchain "$work/toolchain")
run render-installation write "${custom_args[@]}"
check "changing settings without approval is refused" 1 "$code"
contains "the refusal shows the proposed diff" '+  MERGING_MODEL: claude-sonnet-5-5' "$out"
contains "the refusal names the approval option" "--replace" "$err"
check "a refused change writes nothing" "" "$(git -C "$repo" status --porcelain)"
run render-installation plan --model claude-sonnet-5-5
check "plan exits 0" 0 "$code"
contains "plan shows the proposed diff" '-  MERGING_MODEL: claude-opus-5-5' "$out"
check "plan writes nothing" "" "$(git -C "$repo" status --porcelain)"
run render-installation write "${custom_args[@]}" --replace
check "an approved change exits 0" 0 "$code"
contains "a runner reference change is announced" "notice: replaced the Agent runner reference $runner with BjRo/darrow/actions/agent-runner@runner-v0.1.0" "$out"
lint "the customized workflow passes actionlint" "$workflow"
commit_all "ci: customize Merging"
custom=$(cat "$workflow")
custom_toolchain=$(toolchain_of "$workflow")
contains "the custom toolchain is written" "      - run: npx husky" "$custom_toolchain"
run render-installation write
check "a rerun without options exits 0" 0 "$code"
check "a rerun without options keeps the workflow" "$custom" "$(cat "$workflow")"
run render-installation inspect
for line in "claude-secret: TEAM_CLAUDE_TOKEN" "github-secret: MERGING_GITHUB_TOKEN" \
  "runner: BjRo/darrow/actions/agent-runner@runner-v0.1.0" "model: claude-sonnet-5-5" "marketplaces: BjRo/darrow ." \
  "plugins: darrow-merge-pr@darrow team-checks@team" "timeout: 120" "deadline: 100" "transcript-days: 3" "toolchain: custom"; do
  contains "inspect shows the custom '$line'" "$line" "$out"
done
contains "checkout uses the custom GitHub secret" 'token: ${{ secrets.MERGING_GITHUB_TOKEN }}' "$custom"
contains "the Git identity uses the custom GitHub secret" 'GH_TOKEN: ${{ secrets.MERGING_GITHUB_TOKEN }}' "$custom"
contains "the agent uses the custom GitHub secret" 'github-token: ${{ secrets.MERGING_GITHUB_TOKEN }}' "$custom"
lacks "the default GitHub secret is gone" "ARTIFICER_GITHUB_TOKEN }}" "$custom"

echo "render-installation: a commented commit-SHA pin is kept"
sha=0123456789abcdef0123456789abcdef01234567
sed -i.bak "s|^        uses: BjRo/darrow/actions/agent-runner@.*\$|        uses: BjRo/darrow/actions/agent-runner@$sha # runner-v0.1.0|" "$workflow" && rm -f "$workflow.bak"
commit_all "ci: pin the runner by SHA"
pinned=$(cat "$workflow")
run render-installation inspect
contains "inspect recognizes the commented SHA pin" "runner: BjRo/darrow/actions/agent-runner@$sha" "$out"
run render-installation write
check "a rerun keeps the commented SHA pin" "$pinned" "$(cat "$workflow")"
contains "a rerun reports the pinned workflow unchanged" "unchanged: $workflow" "$out"
lint "the commented SHA pin passes actionlint" "$workflow"
run render-installation write --runner "$runner"
check "a runner upgrade without approval is refused" 1 "$code"
contains "the upgrade refusal shows the runner diff" "+        uses: $runner" "$out"
check "the pin stays after the refused upgrade" "$pinned" "$(cat "$workflow")"
custom=$pinned

echo "render-installation: runtime support update needs approval"
printf '# outdated validator\n' >"$support/validate-result.sh"
printf '  # local note\n' >>"$admission"
commit_all "chore: outdated support"
run render-installation inspect
contains "inspect reports a changed admission workflow" "admission: differs from the bundled version" "$out"
contains "inspect reports a changed validator" "validator: differs from the bundled version" "$out"
run render-installation write
check "a support update without approval is refused" 1 "$code"
contains "the refusal shows the validator diff" "-# outdated validator" "$out"
contains "the refusal shows the admission diff" "-  # local note" "$out"
check "the outdated validator stays" "# outdated validator" "$(cat "$support/validate-result.sh")"
run render-installation write --replace
check "an approved support update exits 0" 0 "$code"
check "the validator is current" "" "$(diff "$assets/validate-result.sh" "$support/validate-result.sh" 2>&1)"
check "the admission workflow is current" "" "$(diff "$assets/merging.yml" "$admission" 2>&1)"
check "an approved support update keeps the agent workflow" "$custom" "$(cat "$workflow")"
check "an approved support update keeps the toolchain" "$custom_toolchain" "$(toolchain_of "$workflow")"
lacks "no runner notice without a runner change" "notice:" "$out"

echo "render-installation: unfamiliar workflow"
cat >"$workflow" <<'EOF'
name: Merging agent
on: workflow_dispatch
jobs:
  merge:
    runs-on: ubuntu-latest
    steps:
      - run: echo custom
EOF
commit_all "ci: hand-written merging agent"
run render-installation inspect
contains "inspect reports an unfamiliar workflow" "installation: unfamiliar" "$out"
run render-installation write --replace
check "replace alone refuses an unfamiliar workflow" 1 "$code"
contains "the refusal names the explicit decision" "--replace-unfamiliar" "$err"
contains "the unfamiliar refusal shows the diff" "-      - run: echo custom" "$out"
check "the unfamiliar workflow stays" "      - run: echo custom" "$(tail -n 1 "$workflow")"
run render-installation write --replace-unfamiliar
check "an explicit replacement decision exits 0" 0 "$code"
lint "the replacement passes actionlint" "$workflow"
check "the replacement uses the template plugins" "darrow-merge-pr@darrow " "$(plugins_of)"

echo "render-installation: a single-workflow installation is unfamiliar"
reset_repo
mkdir -p "$repo/.github/workflows"
printf 'name: Merging\non:\n  pull_request_target:\n    types: [labeled]\njobs:\n  merge:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo old\n' >"$admission"
commit_all "ci: old Merging"
run render-installation inspect
contains "an old admission without an agent is unfamiliar" "installation: unfamiliar" "$out"
run render-installation write
check "an old admission is not replaced without a decision" 1 "$code"
check "the old admission stays" "      - run: echo old" "$(tail -n 1 "$admission")"

echo "render-installation: invalid input"
reset_repo
for args in "--github-secret bad-name" "--claude-secret GITHUB_TOKEN" "--plugins team-checks@team" \
  "--model bad:model:" "--timeout 60 --deadline 55" "--runner evil/actions/checkout@v4" "--marketplaces x:" \
  "--transcript-days -1" "--claude-secret SAME --github-secret SAME"; do
  # shellcheck disable=SC2086 # split the option list on purpose
  run render-installation write $args
  check "refuses '$args' with exit 2" 2 "$code"
done
check "invalid input writes nothing" "" "$(git -C "$repo" status --porcelain)"
mkdir -p "$work/outside"
(cd "$work/outside" && bash "$scripts/render-installation" write) >/dev/null 2>&1
check "refuses outside a Git repository" 1 "$?"

echo "validate-result.sh"
validator="$assets/validate-result.sh"
pr=https://github.com/acme/widget/pull/7
head=0123456789abcdef0123456789abcdef01234567
merge=89abcdef0123456789abcdef0123456789abcdef
validate() { # expected-exit description result
  local got
  (cd "$work" && PR_URL=$pr RESULT=$3 bash "$validator") >/dev/null 2>&1
  got=$?
  check "$2" "$1" "$got"
}
validate 0 "accepts a merged result" "{\"status\":\"merged\",\"prUrl\":\"$pr\",\"headSha\":\"$head\",\"mergeCommitSha\":\"$merge\"}"
validate 0 "accepts a blocked result" "{\"status\":\"blocked\",\"prUrl\":\"$pr\",\"headSha\":\"$head\",\"reason\":\"draft\"}"
validate 0 "accepts an unresolved blocked result" '{"status":"blocked","prUrl":null,"headSha":null,"reason":"no PR"}'
validate 1 "rejects a malformed head SHA" "{\"status\":\"merged\",\"prUrl\":\"$pr\",\"headSha\":\"abc\",\"mergeCommitSha\":\"$merge\"}"
validate 1 "rejects an uppercase merge SHA" "{\"status\":\"merged\",\"prUrl\":\"$pr\",\"headSha\":\"$head\",\"mergeCommitSha\":\"$(tr a-f A-F <<<"$merge")\"}"
validate 1 "rejects a SHA with a trailing newline" "{\"status\":\"merged\",\"prUrl\":\"$pr\",\"headSha\":\"$head\\n\",\"mergeCommitSha\":\"$merge\"}"
validate 1 "rejects a merged result without a PR URL" "{\"status\":\"merged\",\"prUrl\":null,\"headSha\":\"$head\",\"mergeCommitSha\":\"$merge\"}"
validate 1 "rejects another pull request" "{\"status\":\"merged\",\"prUrl\":\"https://github.com/acme/widget/pull/8\",\"headSha\":\"$head\",\"mergeCommitSha\":\"$merge\"}"
validate 1 "rejects a blocked result for another pull request" "{\"status\":\"blocked\",\"prUrl\":\"https://github.com/acme/other/pull/7\",\"headSha\":null,\"reason\":\"x\"}"
validate 1 "rejects an empty reason" "{\"status\":\"blocked\",\"prUrl\":\"$pr\",\"headSha\":null,\"reason\":\"\"}"
validate 1 "rejects an extra field" "{\"status\":\"blocked\",\"prUrl\":\"$pr\",\"headSha\":null,\"reason\":\"x\",\"extra\":1}"
validate 1 "rejects a missing field" "{\"status\":\"blocked\",\"prUrl\":\"$pr\",\"reason\":\"x\"}"
validate 1 "rejects an unknown status" "{\"status\":\"delivered\",\"prUrl\":\"$pr\",\"headSha\":null,\"reason\":\"x\"}"
validate 1 "rejects a non-object" '[]'
validate 1 "rejects invalid JSON" 'not json'
validate 1 "rejects a missing result" ''
(cd "$work" && RESULT='{}' bash "$validator") >/dev/null 2>&1
check "requires PR_URL" 1 "$?"

echo "stubbed gh"
mkdir -p "$work/bin"
cat >"$work/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >>"$CALLS"
default_actions='{"enabled":true,"allowed_actions":"all"}'
case "$1 $2" in
  "repo view")
    if [[ " $* " == *" --jq "* ]]; then echo "acme/widget"; exit 0; fi
    printf '{"nameWithOwner":"acme/widget","defaultBranchRef":{"name":"trunk"},"visibility":"%s","squashMergeAllowed":%s}\n' \
      "${STUB_VISIBILITY:-PUBLIC}" "${STUB_SQUASH:-true}" ;;
  "secret list")
    [[ -z "${STUB_GH_FAIL:-}" ]] || { echo "HTTP 403: Must have admin rights" >&2; exit 1; }
    printf '%s' "$STUB_SECRETS" ;;
  "label list")
    [[ -z "${STUB_LABEL_FAIL:-}" ]] || { echo "HTTP 404" >&2; exit 1; }
    printf '%s' "${STUB_LABELS:-}" ;;
  "label create") ;;
  "api repos/acme/widget/actions/permissions")
    [[ -z "${STUB_ACTIONS_FAIL:-}" ]] || { echo "HTTP 403: Must have admin rights" >&2; exit 1; }
    printf '%s\n' "${STUB_ACTIONS:-$default_actions}" ;;
  *) echo "unexpected gh call: $*" >&2; exit 9 ;;
esac
EOF
chmod +x "$work/bin/gh"
export CALLS="$work/calls"

echo "check-secrets"
: >"$CALLS"
STUB_SECRETS=$'CLAUDE_CODE_OAUTH_TOKEN\nOTHER\n' run check-secrets
check "check-secrets exits 0" 0 "$code"
check "reports default names" $'present: CLAUDE_CODE_OAUTH_TOKEN\nmissing: ARTIFICER_GITHUB_TOKEN' "$out"
STUB_SECRETS=$'TEAM_CLAUDE_TOKEN\nMERGING_GITHUB_TOKEN\nANTHROPIC_API_KEY\n' run check-secrets --repo acme/widget \
  --claude-secret TEAM_CLAUDE_TOKEN --github-secret MERGING_GITHUB_TOKEN
check "reports custom names" $'present: TEAM_CLAUDE_TOKEN\npresent: MERGING_GITHUB_TOKEN' "$(grep -v '^warning:' <<<"$out")"
contains "warns about ANTHROPIC_API_KEY" "warning: ANTHROPIC_API_KEY" "$out"
STUB_SECRETS='' run check-secrets --github-secret bad-name
check "refuses an invalid secret name" 2 "$code"
STUB_SECRETS='' STUB_GH_FAIL=1 run check-secrets --repo acme/widget
check "a listing failure exits 1" 1 "$code"
contains "a listing failure explains admin access" "admin access" "$err"
lacks "never writes a secret value" "secret set" "$(cat "$CALLS")"

echo "ensure-labels"
: >"$CALLS"
STUB_LABELS=$'MERGE:READY\nbug\n' run ensure-labels --repo acme/widget
check "ensure-labels exits 0" 0 "$code"
check "reports both labels" $'exists: merge:ready\ncreated: merge:blocked' "$out"
contains "creates the missing label" "gh label create merge:blocked --repo acme/widget" "$(cat "$CALLS")"
lacks "leaves the existing label alone" "label create merge:ready" "$(cat "$CALLS")"
STUB_LABEL_FAIL=1 run ensure-labels --repo acme/widget
check "a label listing failure exits 1" 1 "$code"

echo "check-prerequisites"
: >"$CALLS"
run check-prerequisites --repo acme/widget
check "check-prerequisites exits 0" 0 "$code"
contains "reports the default branch" "default-branch: ok: trunk" "$out"
contains "reports squash merging" "squash-merge: ok" "$out"
contains "reports Actions" "actions: ok" "$out"
contains "reports the public event policy as unknown" "event-policy: unknown:" "$out"
contains "names the exact admission path" ".github/workflows/merging.yml" "$out"
STUB_SQUASH=false STUB_VISIBILITY=PRIVATE run check-prerequisites --repo acme/widget
contains "reports squash merging disabled" "squash-merge: missing:" "$out"
contains "a private repository needs no event policy" "event-policy: not-required" "$out"
STUB_ACTIONS='{"enabled":false}' run check-prerequisites --repo acme/widget
contains "reports Actions disabled" "actions: missing:" "$out"
STUB_ACTIONS='{"enabled":true,"allowed_actions":"local_only"}' run check-prerequisites --repo acme/widget
contains "local-only actions block the shared runner" "actions: missing:" "$out"
STUB_ACTIONS='{"enabled":true,"allowed_actions":"selected"}' run check-prerequisites --repo acme/widget
contains "a selected-actions policy needs a maintainer check" "actions: unknown:" "$out"
STUB_ACTIONS='{"enabled":true}' run check-prerequisites --repo acme/widget
contains "a missing allowed-actions field is unknown" "actions: unknown:" "$out"
STUB_ACTIONS='not json' run check-prerequisites --repo acme/widget
check "an unreadable Actions response still exits 0" 0 "$code"
contains "an unreadable Actions response is unknown" "actions: unknown:" "$out"
contains "the event policy is still reported" "event-policy:" "$out"
STUB_ACTIONS_FAIL=1 run check-prerequisites --repo acme/widget
check "an unreadable Actions policy still exits 0" 0 "$code"
contains "an unreadable Actions policy is unknown" "actions: unknown:" "$out"
lacks "never changes repository settings" "-X" "$(cat "$CALLS")"
lacks "never uses a write method" "PATCH" "$(cat "$CALLS")"

echo "scripts are executable"
for name in render-installation check-secrets check-prerequisites ensure-labels; do
  if [ -x "$scripts/$name" ]; then pass "$name is executable"; else fail "$name is not executable"; fi
done

if [ "$failures" -gt 0 ]; then
  echo "$failures check(s) failed"
  exit 1
fi
echo "all checks passed"
