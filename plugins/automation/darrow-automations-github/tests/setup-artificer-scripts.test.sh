#!/usr/bin/env bash
# shellcheck disable=SC2016 # some assertions match literal $ text
# Tests for the scripts that setup-artificer runs: render-workflow,
# ensure-labels and check-secrets.
#
# Runs each script against a fixture Git repository and a stubbed gh, and
# validates rendered workflows with actionlint. Requires Bash, Git and
# actionlint (set ACTIONLINT to its path when it is not on PATH). Run from any
# directory:
#
#   bash plugins/automation/darrow-automations-github/tests/setup-artificer-scripts.test.sh
set -uo pipefail

plugin=$(cd "$(dirname "$0")/.." && pwd -P)
skill="$plugin/skills/setup-artificer"
scripts="$skill/scripts"
template="$skill/assets/artificer.yml"
pre_runner="$skill/evals/fixtures/pre-runner-artificer.yml"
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

repo="$work/target"
workflow="$repo/.github/workflows/artificer.yml"
default_plugins="darrow-ticket-to-pr@darrow darrow-adaptive-goal@darrow"

reset_repo() {
  rm -rf "$repo"
  mkdir -p "$repo/src"
  git -C "$repo" init --quiet
  git -C "$repo" -c user.name=t -c user.email=t@example.com commit --quiet --allow-empty -m init
}

# Run a script from a subdirectory of the fixture repository. Sets $out,
# $err and $code.
run() {
  local name=$1
  shift
  (cd "$repo/src" && PATH="$work/bin:$PATH" bash "$scripts/$name" "$@") >"$work/stdout" 2>"$work/stderr"
  code=$?
  out=$(cat "$work/stdout")
  err=$(cat "$work/stderr")
}

render() { run render-workflow --recipe /darrow-ticket-to-pr:ticket-to-pr --marketplaces BjRo/darrow --plugins "$default_plugins" "$@"; }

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

mkdir -p "$work/bin"
cat >"$work/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >>"$CALLS"
case "$1 $2" in
  "repo view") echo "acme/widget" ;;
  "label list")
    [[ -z "${STUB_GH_FAIL:-}" ]] || { echo "HTTP 403: Resource not accessible" >&2; exit 1; }
    printf '%s' "$STUB_LABELS" ;;
  "label create") exit 0 ;;
  "secret list")
    [[ -z "${STUB_GH_FAIL:-}" ]] || { echo "HTTP 403: Resource not accessible" >&2; exit 1; }
    printf '%s' "$STUB_SECRETS" ;;
  *) echo "unexpected gh call: $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$work/bin/gh"
export CALLS="$work/calls"

echo "render-workflow: defaults"
reset_repo
render
check "exits 0" 0 "$code"
check "prints the absolute workflow path" "wrote: $workflow" "$out"
lint "rendered workflow passes actionlint" "$workflow"
text=$(cat "$workflow")
contains "recipe value" "      ARTIFICER_RECIPE: /darrow-ticket-to-pr:ticket-to-pr" "$text"
contains "marketplace value" "      ARTIFICER_MARKETPLACES: BjRo/darrow" "$text"
contains "plugins as a folded list" $'      ARTIFICER_PLUGINS: >-\n        darrow-ticket-to-pr@darrow\n        darrow-adaptive-goal@darrow\n      # Days to keep' "$text"
lacks "old default plugins are gone" "darrow-matt-pocock@darrow" "$text"
check "without a toolchain the template block stays" \
  "$(sed -n '/# >>> artificer toolchain >>>/,/# <<< artificer toolchain <<</p' "$template")" \
  "$(sed -n '/# >>> artificer toolchain >>>/,/# <<< artificer toolchain <<</p' "$workflow")"
check "everything outside the values and toolchain matches the template" \
  "$(grep -v -e '^      ARTIFICER_RECIPE:' -e '^      ARTIFICER_MARKETPLACES:' -e '^        [a-z0-9.-]*@[a-z0-9.-]*$' "$template")" \
  "$(grep -v -e '^      ARTIFICER_RECIPE:' -e '^      ARTIFICER_MARKETPLACES:' -e '^        [a-z0-9.-]*@[a-z0-9.-]*$' "$workflow")"
check "git status shows only the new workflow" "?? .github/" "$(git -C "$repo" status --porcelain)"
check "no commit is made" 1 "$(git -C "$repo" rev-list --count HEAD)"

echo "render-workflow: toolchain"
reset_repo
cat >"$work/toolchain.yml" <<'EOF'
- name: Set up Bun
  uses: oven-sh/setup-bun@v2
  with:
    bun-version-file: package.json

- name: Cache Bun downloads
  uses: actions/cache@v4
  with:
    path: ~/.bun/install/cache
    key: bun-${{ runner.os }}-${{ hashFiles('bun.lock') }}
EOF
render --toolchain "$work/toolchain.yml"
check "exits 0" 0 "$code"
lint "workflow with toolchain passes actionlint" "$workflow"
block=$(sed -n '/# >>> artificer toolchain >>>/,/# <<< artificer toolchain <<</p' "$workflow")
check "toolchain steps sit between the markers, indented as steps" \
  "      # >>> artificer toolchain >>>
      - name: Set up Bun
        uses: oven-sh/setup-bun@v2
        with:
          bun-version-file: package.json

      - name: Cache Bun downloads
        uses: actions/cache@v4
        with:
          path: ~/.bun/install/cache
          key: bun-\${{ runner.os }}-\${{ hashFiles('bun.lock') }}
      # <<< artificer toolchain <<<" "$block"
contains "toolchain steps run before the CI wait script and the runner" $'      # <<< artificer toolchain <<<\n\n      - name: Write the CI wait script' "$(cat "$workflow")"

echo "render-workflow: keep the toolchain"
toolchain_block() { sed -n '/^      # >>> artificer toolchain >>>$/,/^      # <<< artificer toolchain <<<$/p' "$1"; }
# A maintainer edits the rendered block by hand: a step comment, a second
# blank line and a step that no setup action writes.
awk '
  /^      # <<< artificer toolchain <<<$/ {
    print ""
    print "      # Our linter has no setup action."
    print ""
    print "      - name: Install the linter"
    print "        run: curl -fsSL https://example.com/install.sh | sh  "
  }
  { print }
' "$workflow" >"$work/edited.yml"
cp "$work/edited.yml" "$workflow"
toolchain_block "$workflow" >"$work/kept-before"
run render-workflow --recipe /darrow-ticket-to-pr:ticket-to-pr --marketplaces ". BjRo/darrow" \
  --plugins "darrow-ticket-to-pr@darrow tool@local" --replace --keep-toolchain
check "--keep-toolchain exits 0" 0 "$code"
check "--keep-toolchain prints the absolute workflow path" "wrote: $workflow" "$out"
toolchain_block "$workflow" >"$work/kept-after"
if cmp -s "$work/kept-before" "$work/kept-after"; then
  pass "the edited toolchain block is kept byte for byte"
else
  fail "the edited toolchain block is kept byte for byte: $(diff "$work/kept-before" "$work/kept-after")"
fi
text=$(cat "$workflow")
contains "values are rendered again" "      ARTIFICER_MARKETPLACES: . BjRo/darrow" "$text"
contains "plugins are rendered again" $'ARTIFICER_PLUGINS: >-\n        darrow-ticket-to-pr@darrow\n        tool@local\n      # Days' "$text"
check "everything outside the values and toolchain matches the template" \
  "$(grep -v -e '^      ARTIFICER_RECIPE:' -e '^      ARTIFICER_MARKETPLACES:' -e '^        [a-z0-9.-]*@[a-z0-9.-]*$' "$template" | sed '/# >>> artificer toolchain >>>/,/# <<< artificer toolchain <<</d')" \
  "$(grep -v -e '^      ARTIFICER_RECIPE:' -e '^      ARTIFICER_MARKETPLACES:' -e '^        [a-z0-9.-]*@[a-z0-9.-]*$' "$workflow" | sed '/# >>> artificer toolchain >>>/,/# <<< artificer toolchain <<</d')"
lint "workflow with a kept toolchain passes actionlint" "$workflow"
run render-workflow --recipe /darrow-ticket-to-pr:ticket-to-pr --marketplaces BjRo/darrow \
  --plugins "$default_plugins" --replace --keep-toolchain
toolchain_block "$workflow" >"$work/kept-again"
if cmp -s "$work/kept-before" "$work/kept-again"; then
  pass "a second --keep-toolchain run keeps the block again"
else
  fail "a second --keep-toolchain run keeps the block again"
fi

reset_repo
render
run render-workflow --recipe /darrow-ticket-to-pr:ticket-to-pr --marketplaces BjRo/darrow \
  --plugins "$default_plugins" --replace --keep-toolchain
check "keeping the commented example exits 0" 0 "$code"
check "keeping the commented example leaves the template block" \
  "$(toolchain_block "$template")" "$(toolchain_block "$workflow")"

reset_repo
render --keep-toolchain
check "--keep-toolchain without a workflow exits 1" 1 "$code"
contains "--keep-toolchain without a workflow explains" "no existing workflow to keep the toolchain block from: $workflow" "$err"
if [[ -e "$workflow" ]]; then fail "--keep-toolchain without a workflow writes no file"; else pass "--keep-toolchain without a workflow writes no file"; fi

render
cp "$workflow" "$work/before-refusal"
render --keep-toolchain
check "--keep-toolchain without --replace exits 1" 1 "$code"
contains "--keep-toolchain without --replace names the flag" "pass --replace" "$err"

render --keep-toolchain --replace --toolchain "$work/toolchain.yml"
check "--keep-toolchain with --toolchain exits 2" 2 "$code"
contains "--keep-toolchain with --toolchain explains" "--toolchain and --keep-toolchain cannot be combined" "$err"

for broken in start end twice reversed; do
  case $broken in
    start) sed '/# >>> artificer toolchain >>>/d' "$work/before-refusal" >"$workflow" ;;
    end) sed '/# <<< artificer toolchain <<</d' "$work/before-refusal" >"$workflow" ;;
    twice) sed '/# <<< artificer toolchain <<</{p;s/<<< artificer toolchain <<</>>> artificer toolchain >>>/;p;s/>>> artificer toolchain >>>/<<< artificer toolchain <<</;}' "$work/before-refusal" >"$workflow" ;;
    reversed) sed -e 's/# >>> artificer toolchain >>>/# SWAP/' -e 's/# <<< artificer toolchain <<</# >>> artificer toolchain >>>/' -e 's/# SWAP/# <<< artificer toolchain <<</' "$work/before-refusal" >"$workflow" ;;
  esac
  cp "$workflow" "$work/broken"
  render --replace --keep-toolchain
  check "--keep-toolchain with markers $broken exits 1" 1 "$code"
  contains "--keep-toolchain with markers $broken explains" "cannot find one toolchain block in $workflow" "$err"
  if cmp -s "$work/broken" "$workflow"; then pass "--keep-toolchain with markers $broken leaves the file"; else fail "--keep-toolchain with markers $broken leaves the file"; fi
done
lacks "refusals leave no temporary file" ".artificer.yml." "$(ls -a "$repo/.github/workflows")"

echo "render-workflow: runner reference"
runner_lines() { grep -c "^        uses: $1\$" "$2"; }
reset_repo
render
check "a new workflow calls the template's runner reference six times" 6 "$(runner_lines "$runner" "$workflow")"
check "a new workflow prints no runner notice" "wrote: $workflow" "$out"
for old in BjRo/darrow/actions/agent-runner@runner-v0.1.0 \
  BjRo/darrow/actions/agent-runner@0123456789abcdef0123456789abcdef01234567; do
  sed "s|uses: $runner\$|uses: $old|" "$workflow" >"$work/pinned.yml"
  cp "$work/pinned.yml" "$workflow"
  render --replace
  check "replacing ${old##*@} exits 0" 0 "$code"
  check "replacing ${old##*@} writes the template's reference" 6 "$(runner_lines "$runner" "$workflow")"
  check "replacing ${old##*@} keeps no old reference" 0 "$(grep -c "agent-runner@${old##*@}" "$workflow")"
  check "replacing ${old##*@} names the old reference once" \
    "notice: replaced the Agent runner reference $old with $runner. To pin $old again, edit the uses: lines of the Agent runner steps." \
    "$(grep '^notice:' <<<"$out")"
done
render --replace
check "replacing the same reference prints no notice" "wrote: $workflow" "$out"

echo "render-workflow: move a pre-runner installation"
reset_repo
mkdir -p "$repo/.github/workflows"
cp "$pre_runner" "$workflow"
toolchain_block "$workflow" >"$work/pre-before"
run render-workflow --recipe /darrow-ticket-to-pr:ticket-to-pr --marketplaces BjRo/darrow \
  --plugins "$default_plugins" --replace --keep-toolchain
check "moving exits 0" 0 "$code"
check "moving prints only the workflow path" "wrote: $workflow" "$out"
toolchain_block "$workflow" >"$work/pre-after"
if cmp -s "$work/pre-before" "$work/pre-after"; then
  pass "moving keeps the toolchain block byte for byte"
else
  fail "moving keeps the toolchain block byte for byte: $(diff "$work/pre-before" "$work/pre-after")"
fi
text=$(cat "$workflow")
contains "moving keeps the transcript retention" '      ARTIFICER_TRANSCRIPT_DAYS: "7"' "$text"
check "moving calls the runner six times" 6 "$(runner_lines "$runner" "$workflow")"
for copied in ARTIFICER_CLI_PACKAGES ARTIFICER_QUIET_SECONDS "nohup t3 serve" watch-thread harness-evidence; do
  lacks "moving drops the copied machinery: $copied" "$copied" "$text"
done
contains "moving takes the limits from repository variables" \
  "ARTIFICER_TIMEOUT_MINUTES: \${{ vars.ARTIFICER_TIMEOUT_MINUTES || '240' }}" "$text"
check "moving matches the template outside the values and toolchain" \
  "$(grep -v -e '^      ARTIFICER_RECIPE:' -e '^      ARTIFICER_MARKETPLACES:' -e '^      ARTIFICER_TRANSCRIPT_DAYS:' -e '^        [a-z0-9.-]*@[a-z0-9.-]*$' "$template" | sed '/# >>> artificer toolchain >>>/,/# <<< artificer toolchain <<</d')" \
  "$(grep -v -e '^      ARTIFICER_RECIPE:' -e '^      ARTIFICER_MARKETPLACES:' -e '^      ARTIFICER_TRANSCRIPT_DAYS:' -e '^        [a-z0-9.-]*@[a-z0-9.-]*$' "$workflow" | sed '/# >>> artificer toolchain >>>/,/# <<< artificer toolchain <<</d')"
lint "a moved workflow passes actionlint" "$workflow"

echo "render-workflow: other values"
reset_repo
render --marketplaces ". https://github.com/acme/tools.git" --plugins "darrow-ticket-to-pr@darrow tool@acme-tools"
check "accepts a local and a URL marketplace" 0 "$code"
contains "marketplaces keep their order" "      ARTIFICER_MARKETPLACES: . https://github.com/acme/tools.git" "$(cat "$workflow")"
lint "workflow with other values passes actionlint" "$workflow"
reset_repo
run render-workflow --recipe /deliver --marketplaces . --plugins "tool@local"
check "a recipe without a plugin namespace needs no matching plugin" 0 "$code"

echo "render-workflow: refusals"
reset_repo
render
render
check "refuses to overwrite an existing workflow" 1 "$code"
contains "names the existing file and the flag" "$workflow exists; pass --replace" "$err"
render --replace --plugins "darrow-ticket-to-pr@darrow"
check "--replace overwrites it" 0 "$code"
contains "replaced file has the new plugins" $'ARTIFICER_PLUGINS: >-\n        darrow-ticket-to-pr@darrow\n      # Days' "$(cat "$workflow")"

echo "render-workflow: transcript retention"
reset_repo
render
contains "a new workflow uploads no transcripts" '      ARTIFICER_TRANSCRIPT_DAYS: "0"' "$(cat "$workflow")"
sed 's/^      ARTIFICER_TRANSCRIPT_DAYS: .*/      ARTIFICER_TRANSCRIPT_DAYS: "7"/' "$workflow" >"$work/days.yml"
cp "$work/days.yml" "$workflow"
render --replace
check "--replace keeps the transcript retention" 1 "$(grep -c '^      ARTIFICER_TRANSCRIPT_DAYS: "7"$' "$workflow")"
lint "workflow with transcript retention passes actionlint" "$workflow"
sed 's/^      ARTIFICER_TRANSCRIPT_DAYS: .*/      ARTIFICER_TRANSCRIPT_DAYS: 14/' "$workflow" >"$work/days.yml"
cp "$work/days.yml" "$workflow"
render --replace
check "--replace keeps an unquoted retention" 1 "$(grep -c '^      ARTIFICER_TRANSCRIPT_DAYS: "14"$' "$workflow")"
sed 's/^      ARTIFICER_TRANSCRIPT_DAYS: .*/      ARTIFICER_TRANSCRIPT_DAYS: "${{ vars.DAYS }}"/' "$workflow" >"$work/days.yml"
cp "$work/days.yml" "$workflow"
render --replace
check "--replace resets a retention that is not a number" 1 "$(grep -c '^      ARTIFICER_TRANSCRIPT_DAYS: "0"$' "$workflow")"

reset_repo
refuse() { # description expected-error args...
  local description=$1 expected=$2
  shift 2
  run render-workflow "$@"
  check "$description exits 2" 2 "$code"
  contains "$description explains" "$expected" "$err"
  if [[ -e "$workflow" ]]; then fail "$description writes no file"; else pass "$description writes no file"; fi
}
refuse "missing recipe" "--recipe is required" --marketplaces BjRo/darrow --plugins "$default_plugins"
refuse "missing plugins" "--plugins is required" --recipe /darrow-ticket-to-pr:ticket-to-pr --marketplaces BjRo/darrow
refuse "missing marketplaces" "--marketplaces is required" --recipe /darrow-ticket-to-pr:ticket-to-pr --plugins "$default_plugins"
refuse "unknown option" "unknown option: --model" --model x
refuse "recipe without a slash" "invalid --recipe" --recipe darrow-ticket-to-pr:ticket-to-pr --marketplaces BjRo/darrow --plugins "$default_plugins"
refuse "recipe with a YAML comment" "invalid --recipe" --recipe "/x:y #z" --marketplaces BjRo/darrow --plugins "x@y"
refuse "recipe with colon space" "invalid --recipe" --recipe "/x:y a: b" --marketplaces BjRo/darrow --plugins "x@y"
refuse "recipe with a newline" "invalid --recipe" --recipe $'/x:y\nevil: 1' --marketplaces BjRo/darrow --plugins "x@y"
refuse "plugin without a marketplace" "invalid plugin: darrow-review" --recipe /darrow-ticket-to-pr:ticket-to-pr --marketplaces BjRo/darrow --plugins "darrow-ticket-to-pr@darrow darrow-review"
refuse "marketplace with a quote" "invalid marketplace" --recipe /darrow-ticket-to-pr:ticket-to-pr --marketplaces "BjRo/darrow'" --plugins "$default_plugins"
refuse "recipe plugin not installed" "the recipe needs plugin darrow-ticket-to-pr" --recipe /darrow-ticket-to-pr:ticket-to-pr --marketplaces BjRo/darrow --plugins "darrow-review@darrow"
refuse "missing toolchain file" "cannot read toolchain file" --recipe /darrow-ticket-to-pr:ticket-to-pr --marketplaces BjRo/darrow --plugins "$default_plugins" --toolchain "$work/none.yml"
run render-workflow --recipe /darrow-ticket-to-pr:ticket-to-pr --marketplaces BjRo/darrow --plugins "$default_plugins" --toolchain steps.yml
contains "a relative toolchain path is reported as absolute" "cannot read toolchain file: $repo/src/steps.yml" "$err"
printf '  - name: x\n    run: echo\n' >"$work/indented.yml"
refuse "indented toolchain" "toolchain steps must start at column 0" --recipe /darrow-ticket-to-pr:ticket-to-pr --marketplaces BjRo/darrow --plugins "$default_plugins" --toolchain "$work/indented.yml"
printf -- '- name: x\n\trun: echo\n' >"$work/tab.yml"
refuse "toolchain with a tab" "toolchain file contains a tab" --recipe /darrow-ticket-to-pr:ticket-to-pr --marketplaces BjRo/darrow --plugins "$default_plugins" --toolchain "$work/tab.yml"
printf -- '- name: x\n  run: echo\n# <<< artificer toolchain <<<\n' >"$work/marker.yml"
refuse "toolchain with a marker" "toolchain file contains a marker" --recipe /darrow-ticket-to-pr:ticket-to-pr --marketplaces BjRo/darrow --plugins "$default_plugins" --toolchain "$work/marker.yml"
: >"$work/empty.yml"
refuse "empty toolchain" "toolchain file is empty" --recipe /darrow-ticket-to-pr:ticket-to-pr --marketplaces BjRo/darrow --plugins "$default_plugins" --toolchain "$work/empty.yml"

rm -rf "$work/plain"
mkdir -p "$work/plain"
(cd "$work/plain" && bash "$scripts/render-workflow" --recipe /x:y --marketplaces . --plugins x@y) >/dev/null 2>"$work/stderr"
check "outside a Git repository exits 1" 1 "$?"
contains "outside a Git repository explains" "not inside a Git repository" "$(cat "$work/stderr")"

echo "ensure-labels"
reset_repo
: >"$CALLS"
STUB_LABELS=$'bug\nArtificer:Ready\n' run ensure-labels
check "exits 0" 0 "$code"
check "reports each label" $'exists: artificer:ready\ncreated: artificer:claimed' "$out"
calls=$(cat "$CALLS")
contains "resolves the repository with gh" "gh repo view --json nameWithOwner --jq .nameWithOwner" "$calls"
contains "lists labels of the repository" "gh label list --repo acme/widget" "$calls"
contains "creates only the missing label" "gh label create artificer:claimed --repo acme/widget" "$calls"
check "creates exactly one label" 1 "$(grep -c 'label create' "$CALLS")"
: >"$CALLS"
STUB_LABELS=$'artificer:ready\nartificer:claimed\n' run ensure-labels --repo other/repo
check "both labels present: creates none" 0 "$(grep -c 'label create' "$CALLS")"
contains "--repo skips the lookup" "gh label list --repo other/repo" "$(cat "$CALLS")"
lacks "--repo makes no repo view call" "repo view" "$(cat "$CALLS")"
STUB_LABELS='' STUB_GH_FAIL=1 run ensure-labels
check "a failed listing exits 1" 1 "$code"
contains "a failed listing relays gh's error" "HTTP 403" "$err"

echo "check-secrets"
: >"$CALLS"
STUB_SECRETS=$'CLAUDE_CODE_OAUTH_TOKEN\nOTHER\n' run check-secrets
check "exits 0" 0 "$code"
check "reports presence only" $'present: CLAUDE_CODE_OAUTH_TOKEN\nmissing: ARTIFICER_GITHUB_TOKEN' "$out"
contains "lists secret names with gh" "gh secret list --repo acme/widget --app actions --json name --jq .[].name" "$(cat "$CALLS")"
STUB_SECRETS=$'CLAUDE_CODE_OAUTH_TOKEN\nARTIFICER_GITHUB_TOKEN\nANTHROPIC_API_KEY\n' run check-secrets
check "both present" $'present: CLAUDE_CODE_OAUTH_TOKEN\npresent: ARTIFICER_GITHUB_TOKEN' "$(grep -v '^warning:' <<<"$out")"
contains "warns about ANTHROPIC_API_KEY" "warning: ANTHROPIC_API_KEY exists as a repository secret" "$out"
STUB_SECRETS='' STUB_GH_FAIL=1 run check-secrets --repo acme/widget
check "a failed listing exits 1" 1 "$code"
contains "a failed listing relays gh's error" "HTTP 403" "$err"
lacks "a failed listing reports no missing secrets" "missing:" "$out"

echo "secret boundary"
for name in render-workflow ensure-labels check-secrets; do
  body=$(cat "$scripts/$name")
  lacks "$name never sets a secret" "secret set" "$body"
  lacks "$name never reads a token variable" '$CLAUDE_CODE_OAUTH_TOKEN' "$body"
done

echo "manifests"
claude_version=$(sed -n 's/^  "version": "\(.*\)",$/\1/p' "$plugin/.claude-plugin/plugin.json")
codex_version=$(sed -n 's/^  "version": "\(.*\)",$/\1/p' "$plugin/.codex-plugin/plugin.json")
check "manifest versions match" "$claude_version" "$codex_version"
contains "skill has a Codex interface" "display_name:" "$(cat "$skill/agents/openai.yaml")"

echo
if [[ $failures -eq 0 ]]; then
  echo "all tests passed"
else
  echo "$failures test(s) failed"
  exit 1
fi
