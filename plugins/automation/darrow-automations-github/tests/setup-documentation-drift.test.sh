#!/usr/bin/env bash
# shellcheck disable=SC2016 # some assertions match literal $ text
# Tests for setup-documentation-drift: render-installation, check-secrets and
# the installed report.sh.
#
# Every fixture repository lives in a temporary directory outside the Darrow
# checkout. Rendered workflows are validated with actionlint. Requires Bash,
# Git, jq and actionlint (set ACTIONLINT to its path when it is not on PATH).
# Run from any directory:
#
#   bash plugins/automation/darrow-automations-github/tests/setup-documentation-drift.test.sh
set -uo pipefail

plugin=$(cd "$(dirname "$0")/.." && pwd -P)
skill="$plugin/skills/setup-documentation-drift"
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
workflow="$repo/.github/workflows/documentation-drift.yml"
support="$repo/.github/documentation-drift"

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
  elif lint_out=$("$actionlint" "$2" 2>&1); then
    pass "$1"
  else
    fail "$1: $lint_out"
  fi
}

# Print the env value of a rendered workflow.
value() { sed -n "s/^  $1: \"\{0,1\}\([^\"]*\)\"\{0,1\}$/\1/p" "$workflow"; }
plugins_of() { sed -n '/^  DRIFT_PLUGINS: >-$/,/^  [#A-Z]/p' "$workflow" | sed -n 's/^    \([^ ]*\)$/\1/p' | tr '\n' ' '; }
toolchain_of() { sed -n '/# >>> documentation drift toolchain >>>/,/# <<< documentation drift toolchain <<</p' "$1"; }

echo "render-installation: fresh installation outside Darrow"
reset_repo
head_before=$(git -C "$repo" rev-parse HEAD)
run render-installation inspect
check "inspect exits 0" 0 "$code"
check "inspect reports no installation" "installation: none" "$out"
run render-installation write
check "fresh write exits 0" 0 "$code"
contains "reports the absolute workflow path" "wrote: $workflow" "$out"
for file in scope.md result.schema.json report.sh; do
  contains "writes $file" "wrote: $support/$file" "$out"
  check "$file matches the bundled asset" "" "$(diff "$assets/$file" "$support/$file" 2>&1)"
done
lint "the fresh workflow passes actionlint" "$workflow"
check "filing is enabled by default" true "$(value DRIFT_FILING_ENABLED)"
contains "uses the recommended floating runner reference" "        uses: $runner" "$(cat "$workflow")"
contains "runs daily at the reference time" '    - cron: "23 6 * * *"' "$(cat "$workflow")"
contains "defaults the Claude secret name" 'claude-code-oauth-token: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}' "$(cat "$workflow")"
contains "defaults the filing secret name" 'FILING_TOKEN: ${{ secrets.ARTIFICER_GITHUB_TOKEN }}' "$(cat "$workflow")"
contains "names the current repository as tracker" 'Tracker: GitHub issues of ${{ github.repository }}.' "$(cat "$workflow")"
check "installs the recipe, Adaptive Goal and Independent Review" \
  "darrow-documentation-drift@darrow darrow-adaptive-goal@darrow darrow-review@darrow darrow-pstack@darrow darrow-matt-pocock@darrow " "$(plugins_of)"
check "adds the Darrow marketplace" BjRo/darrow "$(value DRIFT_MARKETPLACES)"
all=$(cat "$workflow" "$support/scope.md" "$support/report.sh" "$support/result.schema.json")
for darrow_only in "github.repository ==" "repository: BjRo/darrow" "BjRo/darrow/issues" review-proof .drift-support \
  "Validation mode" reviewProof agent-runner.yml "bun install" "setup-bun" ARTIFICER_GITHUB_TOKEN-only; do
  lacks "drops the Darrow-only '$darrow_only'" "$darrow_only" "$all"
done
lacks "the scope names no Darrow destination" "BjRo/darrow" "$(cat "$support/scope.md")"
lacks "no Artificer installation is required" "artificer.yml" "$all"
check "nothing is committed" "$head_before" "$(git -C "$repo" rev-parse HEAD)"
check "the installation is left uncommitted" "?? .github/" "$(git -C "$repo" status --porcelain)"

echo "render-installation: rerun of an unchanged installation"
run render-installation inspect
contains "inspect reports a familiar installation" "installation: familiar" "$out"
for line in "schedule: 23 6 * * *" "filing: true" "claude-secret: CLAUDE_CODE_OAUTH_TOKEN" \
  "github-secret: ARTIFICER_GITHUB_TOKEN" "runner: $runner" "model: claude-opus-5-5" \
  "marketplaces: BjRo/darrow" "timeout: 240" "deadline: 220" "transcript-days: 0" "toolchain: example" "scope: present"; do
  contains "inspect shows '$line'" "$line" "$out"
done
commit_all "ci: add Documentation Drift"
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
EOF
run render-installation write --schedule "5 4 * * 1" --filing false --github-secret DRIFT_FILING_TOKEN \
  --claude-secret TEAM_CLAUDE_TOKEN --runner BjRo/darrow/actions/agent-runner@runner-v0.1.0 --model claude-sonnet-5-5 \
  --marketplaces "BjRo/darrow ." --plugins "darrow-documentation-drift@darrow darrow-adaptive-goal@darrow darrow-review@darrow team-docs@team" \
  --timeout 120 --deadline 100 --transcript-days 3 --toolchain "$work/toolchain"
check "changing settings without approval is refused" 1 "$code"
contains "the refusal shows the proposed diff" '+    - cron: "5 4 * * 1"' "$out"
contains "the refusal names the approval option" "--replace" "$err"
check "a refused change writes nothing" "" "$(git -C "$repo" status --porcelain)"
run render-installation plan --schedule "5 4 * * 1"
check "plan exits 0" 0 "$code"
contains "plan shows the proposed diff" '-    - cron: "23 6 * * *"' "$out"
check "plan writes nothing" "" "$(git -C "$repo" status --porcelain)"
run render-installation write --schedule "5 4 * * 1" --filing false --github-secret DRIFT_FILING_TOKEN \
  --claude-secret TEAM_CLAUDE_TOKEN --runner BjRo/darrow/actions/agent-runner@runner-v0.1.0 --model claude-sonnet-5-5 \
  --marketplaces "BjRo/darrow ." --plugins "darrow-documentation-drift@darrow darrow-adaptive-goal@darrow darrow-review@darrow team-docs@team" \
  --timeout 120 --deadline 100 --transcript-days 3 --toolchain "$work/toolchain" --replace
check "an approved change exits 0" 0 "$code"
contains "a runner reference change is announced" "notice: replaced the Agent runner reference $runner with BjRo/darrow/actions/agent-runner@runner-v0.1.0" "$out"
lint "the customized workflow passes actionlint" "$workflow"
printf '# Custom scope\n\nCheck docs/ only.\n' >"$support/scope.md"
commit_all "ci: customize Documentation Drift"
custom=$(cat "$workflow")
custom_toolchain=$(toolchain_of "$workflow")
run render-installation write
check "a rerun without options exits 0" 0 "$code"
check "a rerun without options keeps the workflow" "$custom" "$(cat "$workflow")"
check "a rerun keeps the custom scope" "# Custom scope" "$(head -n 1 "$support/scope.md")"
run render-installation inspect
for line in "schedule: 5 4 * * 1" "filing: false" "claude-secret: TEAM_CLAUDE_TOKEN" "github-secret: DRIFT_FILING_TOKEN" \
  "runner: BjRo/darrow/actions/agent-runner@runner-v0.1.0" "model: claude-sonnet-5-5" "marketplaces: BjRo/darrow ." \
  "plugins: darrow-documentation-drift@darrow darrow-adaptive-goal@darrow darrow-review@darrow team-docs@team" \
  "timeout: 120" "deadline: 100" "transcript-days: 3" "toolchain: custom"; do
  contains "inspect shows the custom '$line'" "$line" "$out"
done
contains "the filing token secret is used for the agent" 'secrets.DRIFT_FILING_TOKEN || github.token' "$custom"
lacks "the default filing secret is gone" "ARTIFICER_GITHUB_TOKEN }}" "$custom"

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
custom=$pinned

echo "render-installation: runtime support update needs approval"
printf '# outdated reporter\n' >"$support/report.sh"
commit_all "chore: outdated reporter"
run render-installation write
check "a support update without approval is refused" 1 "$code"
contains "the refusal shows the reporter diff" "-# outdated reporter" "$out"
check "the outdated reporter stays" "# outdated reporter" "$(cat "$support/report.sh")"
run render-installation write --replace
check "an approved support update exits 0" 0 "$code"
check "the reporter is current" "" "$(diff "$assets/report.sh" "$support/report.sh" 2>&1)"
check "an approved support update keeps the workflow" "$custom" "$(cat "$workflow")"
check "an approved support update keeps the toolchain" "$custom_toolchain" "$(toolchain_of "$workflow")"
check "an approved support update keeps the scope" "# Custom scope" "$(head -n 1 "$support/scope.md")"
lacks "no runner notice without a runner change" "notice:" "$out"
commit_all "chore: current reporter"
run render-installation write --reset-scope
check "a scope reset without approval is refused" 1 "$code"
contains "the scope reset shows the scope diff" "-# Custom scope" "$out"

echo "render-installation: unfamiliar workflow"
cat >"$workflow" <<'EOF'
name: Documentation Drift
on: workflow_dispatch
jobs:
  scan:
    runs-on: ubuntu-latest
    steps:
      - run: echo custom
EOF
commit_all "ci: hand-written drift"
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
check "the replacement enables filing by default" true "$(value DRIFT_FILING_ENABLED)"
check "the replacement keeps the custom scope" "# Custom scope" "$(head -n 1 "$support/scope.md")"

echo "render-installation: invalid input"
reset_repo
for args in "--github-secret bad-name" "--claude-secret GITHUB_TOKEN" "--schedule every-day" "--filing yes" \
  "--plugins darrow-documentation-drift@darrow" "--model bad:model:" "--timeout 60 --deadline 55" \
  "--runner evil/actions/checkout@v4" "--marketplaces x:" "--transcript-days -1"; do
  # shellcheck disable=SC2086 # split the option list on purpose
  run render-installation write $args
  check "refuses '$args' with exit 2" 2 "$code"
done
check "invalid input writes nothing" "" "$(git -C "$repo" status --porcelain)"
mkdir -p "$work/outside"
(cd "$work/outside" && bash "$scripts/render-installation" write) >/dev/null 2>&1
check "refuses outside a Git repository" 1 "$?"

echo "render-installation: prepare step grants the same filing to schedule and dispatch"
run render-installation write
awk '
  /^      - name: Prepare invocation$/ { step = 1; next }
  step && /^      - name: / { exit }
  step && /^        run: \|$/ { script = 1; next }
  script { sub(/^          /, ""); print }
' "$workflow" >"$work/prepare.sh"
for event in schedule workflow_dispatch; do
  : >"$work/output"
  (cd "$repo" && GITHUB_EVENT_NAME=$event DRIFT_FILING_ENABLED=true GITHUB_OUTPUT="$work/output" bash -e "$work/prepare.sh")
  contains "$event files when filing is enabled" "filing=true" "$(cat "$work/output")"
done
: >"$work/output"
(cd "$repo" && DRIFT_FILING_ENABLED=false GITHUB_OUTPUT="$work/output" bash -e "$work/prepare.sh")
contains "a disabled gate stays read-only" "filing=false" "$(cat "$work/output")"

echo "check-secrets"
mkdir -p "$work/bin"
cat >"$work/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >>"$CALLS"
case "$1 $2" in
  "repo view") echo "acme/widget" ;;
  "secret list")
    [[ -z "${STUB_GH_FAIL:-}" ]] || { echo "HTTP 403: Must have admin rights" >&2; exit 1; }
    printf '%s' "$STUB_SECRETS" ;;
  *) echo "unexpected gh call: $*" >&2; exit 9 ;;
esac
EOF
chmod +x "$work/bin/gh"
export CALLS="$work/calls"
: >"$CALLS"
STUB_SECRETS=$'CLAUDE_CODE_OAUTH_TOKEN\nOTHER\n' run check-secrets
check "check-secrets exits 0" 0 "$code"
check "reports default names" $'present: CLAUDE_CODE_OAUTH_TOKEN\nmissing: ARTIFICER_GITHUB_TOKEN' "$out"
STUB_SECRETS=$'TEAM_CLAUDE_TOKEN\nDRIFT_FILING_TOKEN\nANTHROPIC_API_KEY\n' run check-secrets --repo acme/widget \
  --claude-secret TEAM_CLAUDE_TOKEN --github-secret DRIFT_FILING_TOKEN
check "reports custom names" $'present: TEAM_CLAUDE_TOKEN\npresent: DRIFT_FILING_TOKEN' "$(grep -v '^warning:' <<<"$out")"
contains "warns about ANTHROPIC_API_KEY" "warning: ANTHROPIC_API_KEY" "$out"
STUB_SECRETS='' run check-secrets --github-secret bad-name
check "refuses an invalid secret name" 2 "$code"
STUB_SECRETS='' STUB_GH_FAIL=1 run check-secrets --repo acme/widget
check "a listing failure exits 1" 1 "$code"
contains "a listing failure explains admin access" "admin access" "$err"
lacks "never reads or writes a secret value" "secret set" "$(cat "$CALLS")"
lacks "never reads a secret value through the API" "api " "$(cat "$CALLS")"

echo "report.sh"
reset_repo
cd "$repo" || exit 1
export GITHUB_REPOSITORY=acme/widget GITHUB_SERVER_URL=https://github.com
export REVISION STATE=result JOB_STATUS=success FAILURE='' QUESTION='' FILING_ENABLED=true
export GITHUB_STEP_SUMMARY="$work/summary" RESULT
REVISION=$(git rev-parse HEAD)
complete=$(jq -nc --arg revision "$REVISION" '{revision:$revision,coverage:"complete",files:[{path:"README.md",status:"checked",detail:"verified"}],newIssues:[],existingIssues:[],withheld:[],gaps:[],filing:"none",draftReviews:[]}')
report() {
  : >"$GITHUB_STEP_SUMMARY"
  bash "$assets/report.sh" >/dev/null 2>&1
  code=$?
  summary=$(cat "$GITHUB_STEP_SUMMARY")
}
RESULT=$complete report
check "a complete scan with zero findings passes" 0 "$code"
contains "it is reported as a complete scan" "## Complete scan" "$summary"
contains "issue creation is reported as unobserved" "Unobserved: this run created no issue." "$summary"
contains "draft review is reported as unobserved" "Unobserved: no correction draft reached independent review in this run." "$summary"
review='{draftPath:"/tmp/draft.md",draftSha256:("a" * 64),reviewer:"independent",outcome:"cleared",evidence:"Standards and Spec cleared the exact draft"}'
RESULT=$(jq -c ".newIssues=[\"https://github.com/acme/widget/issues/7\"] | .filing=\"confirmed\" | .draftReviews=[$review]" <<<"$complete") report
check "a filed correction passes" 0 "$code"
contains "the filed issue is linked" "- New: https://github.com/acme/widget/issues/7" "$summary"
contains "the draft review evidence is shown" "cleared by independent: /tmp/draft.md" "$summary"
contains "issue creation is observed" "Observed: this run reports creating" "$summary"
RESULT=$(jq -c '.existingIssues=["https://github.com/BjRo/darrow/issues/461"]' <<<"$complete") report
check "a link to another repository is invalid" 1 "$code"
lacks "the foreign link is not shown" "BjRo/darrow/issues/461" "$summary"
RESULT=$(jq -c '.coverage="partial" | .files[0].status="gap"' <<<"$complete") report
check "partial coverage fails" 1 "$code"
contains "partial coverage is reported" "## Partial coverage" "$summary"
RESULT=$(jq -c '.files=[]' <<<"$complete") report
check "a missing inventory entry fails" 1 "$code"
RESULT=$(jq -c '.filing="unknown"' <<<"$complete") report
check "unknown filing status fails" 1 "$code"
contains "unknown filing asks for reconciliation" "Reconcile" "$summary"
RESULT='{}' report
check "an invalid result fails" 1 "$code"
RESULT='' report
check "a missing result fails" 1 "$code"
RESULT=$(jq -c ".draftReviews=[$review | .draftSha256=\"short\"]" <<<"$complete") report
check "malformed review evidence is invalid" 1 "$code"
RESULT=$complete STATE=waiting QUESTION='Which scope?' report
check "a pending question fails" 1 "$code"
contains "the question is shown" "Which scope?" "$summary"
contains "a failed run reports issue creation as unknown" "Unknown: an issue write may have happened." "$summary"
lacks "a failed run never reports issue creation as unobserved" "Unobserved: this run created no issue." "$summary"
STATE=result
RESULT=$(jq -c '.newIssues=["https://github.com/acme/widget/issues/7"] | .filing="confirmed"' <<<"$complete") FILING_ENABLED=false report
check "a write during a read-only scan fails" 1 "$code"
printf 'New\n' >"$repo/new.md"
commit_all "docs: grow inventory"
REVISION=$(git rev-parse HEAD)
RESULT=$(jq -c --arg revision "$REVISION" '.revision=$revision' <<<"$complete") report
check "a growing inventory fails until covered" 1 "$code"
contains "the uncovered file is named" "new.md" "$summary"
cd "$work" || exit 1

echo "scripts are executable"
for name in render-installation check-secrets; do
  if [ -x "$scripts/$name" ]; then pass "$name is executable"; else fail "$name is not executable"; fi
done

if [ "$failures" -gt 0 ]; then
  echo "$failures check(s) failed"
  exit 1
fi
echo "all checks passed"
