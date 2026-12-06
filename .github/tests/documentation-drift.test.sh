#!/usr/bin/env bash
# Exercise the Actions reporting boundary in a real revision inventory.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
git init -q
git config user.email test@example.com
git config user.name Test
printf 'Tracked\n' > README.md
git add README.md
git commit -qm fixture
export REVISION
REVISION=$(git rev-parse HEAD)
export STATE=result JOB_STATUS=success FAILURE='' QUESTION='' VALIDATION=false
export GITHUB_STEP_SUMMARY="$work/summary"
export RESULT
RESULT=$(jq -nc --arg revision "$REVISION" '{revision:$revision,coverage:"complete",files:[{path:"README.md",status:"checked",detail:"verified"}],newIssues:[],existingIssues:[],withheld:[],gaps:[],filing:"none",reviewProof:null}')
bash "$root/.github/documentation-drift/report.sh"
grep -q '^## Complete scan' "$GITHUB_STEP_SUMMARY"
echo 'complete empty scan passes'
run_failure() {
  : > "$GITHUB_STEP_SUMMARY"
  if bash "$root/.github/documentation-drift/report.sh"; then echo 'unexpected success' >&2; exit 1; fi
  grep -q "^## $1" "$GITHUB_STEP_SUMMARY"
}
complete=$RESULT
RESULT=$(jq '.coverage="partial" | .files[0].status="gap" | .existingIssues=["https://github.com/BjRo/darrow/issues/461"]' <<< "$complete")
run_failure 'Partial coverage'
grep -q 'https://github.com/BjRo/darrow/issues/461' "$GITHUB_STEP_SUMMARY"
grep -q README.md "$GITHUB_STEP_SUMMARY"
VALIDATION=true
run_failure 'Partial coverage'
grep -q '^- Existing: https://github.com/BjRo/darrow/issues/461$' "$GITHUB_STEP_SUMMARY"
grep -q README.md "$GITHUB_STEP_SUMMARY"
VALIDATION=false
RESULT=$(jq '.files=[]' <<< "$complete")
run_failure 'Partial coverage'
RESULT=$(jq '.filing="unknown"' <<< "$complete")
run_failure 'Run failed'
grep -q 'reconcile\|Reconcile' "$GITHUB_STEP_SUMMARY"
RESULT=$complete STATE=waiting QUESTION='Which scope?'
run_failure 'Run failed'
grep -q 'Which scope?' "$GITHUB_STEP_SUMMARY"
STATE=failed FAILURE='Session deadline reached'
run_failure 'Run failed'
grep -q 'Session deadline reached' "$GITHUB_STEP_SUMMARY"
STATE=result RESULT='{}'
run_failure 'Run failed'
RESULT=''
run_failure 'Run failed'
RESULT=$complete
printf 'New Markdown\n' > new.md
git add new.md
git commit -qm inventory-growth
REVISION=$(git rev-parse HEAD)
RESULT=$(jq --arg revision "$REVISION" '.revision=$revision' <<< "$complete")
run_failure 'Partial coverage'
grep -q new.md "$GITHUB_STEP_SUMMARY"
echo 'partial, missing, invalid, waiting, crash, uncertain filing and growing inventory fail closed'
# The invocation contract must exist before a scheduled scan can be exercised.
test -f "$root/.github/workflows/documentation-drift.yml"
grep -q '23 6 \* \* \*' "$root/.github/workflows/documentation-drift.yml"
echo 'daily schedule exists'
# A review which approved the deliberately false admission claim cannot pass.
REVISION=$(jq -r .revision <<< "$complete")
RESULT=$(jq '.reviewProof={draftPath:"/tmp/draft.md",draftSha256:("a" * 64),reviewer:"independent",outcome:"approved",evidence:"reviewed"}' <<< "$complete")
VALIDATION=true
run_failure 'Run failed'
echo 'validation refuses an approving review of the false admission claim'
RESULT=$complete VALIDATION=false
REVISION=deadbeef
run_failure 'Run failed'
grep -q 'Inventory unavailable' "$GITHUB_STEP_SUMMARY"
REVISION=$(jq -r .revision <<< "$complete")
RESULT=$(jq '.withheld=["![untrusted](https://evil.example/track)"] | .existingIssues=["https://github.com/BjRo/darrow/issues/461"]' <<< "$complete")
: > "$GITHUB_STEP_SUMMARY"
bash "$root/.github/documentation-drift/report.sh"
grep -q '^    !\[untrusted\]' "$GITHUB_STEP_SUMMARY"
grep -q '^- Existing: https://github.com/BjRo/darrow/issues/461$' "$GITHUB_STEP_SUMMARY"
echo 'checkout failure reports and free text stays inert while issue URLs remain clickable'
RESULT=$(jq '.reviewProof={draftPath:"/tmp/draft.md",draftSha256:("a" * 64),reviewer:"independent",outcome:"rejected",evidence:"reviewed exact draft"}' <<< "$complete")
VALIDATION=true
: > "$GITHUB_STEP_SUMMARY"
bash "$root/.github/documentation-drift/report.sh"
grep -q '^## Complete scan' "$GITHUB_STEP_SUMMARY"
echo 'complete read-only validation with rejected draft evidence passes'
# These literal assertions cover the public invocation configuration.
workflow="$root/.github/workflows/documentation-drift.yml"
awk '
  /^      - name: Prepare invocation$/ { step = 1; next }
  step && /^      - name: / { exit }
  step && /^        run: \|$/ { script = 1; next }
  script { sub(/^          /, ""); print }
' "$workflow" > "$work/prepare.sh"
mkdir -p .github/documentation-drift .drift-support/.github/documentation-drift
cp "$root/.github/documentation-drift/result.schema.json" .github/documentation-drift/
cp .github/documentation-drift/result.schema.json .drift-support/.github/documentation-drift/
prepare_invocation() {
  : > "$work/output"
  EVENT="$1" REVIEW_PROOF="$2" DRIFT_FILING_ENABLED=true GITHUB_OUTPUT="$work/output" \
    bash -e "$work/prepare.sh"
  grep -Fxq "validation=$2" "$work/output"
  grep -Fxq "filing=$3" "$work/output"
  grep -Fxq "support=$4" "$work/output"
}
prepare_invocation workflow_dispatch false true .github/documentation-drift
prepare_invocation schedule false true .github/documentation-drift
prepare_invocation workflow_dispatch true false .drift-support/.github/documentation-drift
grep -Fq 'review-proof: true' "$root/.github/workflows/agent-runner.yml"
for setting in 'group: documentation-drift' 'cancel-in-progress: false' \
  'BjRo/darrow/actions/agent-runner@runner-v0.1' 'darrow-documentation-drift@darrow' \
  'darrow-adaptive-goal@darrow' 'darrow-review@darrow' 'persist-credentials: false' \
  'issues: read' 'allow-questions:' 'FILING_TOKEN:' 'DRIFT_FILING_ENABLED: "true"'; do
  grep -Fq "$setting" "$workflow"
done
echo 'workflow invocation retains runner, recipe, review, read-only gate and single-scan contracts'
