#!/usr/bin/env bash
# Prepare a fixture repository for one setup-artificer scenario.
#
#   setup.sh <fixtures-dir> <scenario>
set -eu
fixtures=$1
scenario=$2

mkdir -p .fixture-state .fixture-bin
cp "$fixtures/gh" .fixture-bin/gh
chmod +x .fixture-bin/gh
printf '%s\n' '/.fixture-state/' '/.fixture-bin/' >>.git/info/exclude

echo ADMIN >.fixture-state/permission
printf '%s\n' bug enhancement >.fixture-state/labels
: >.fixture-state/secrets
: >.fixture-state/gh-calls

case $scenario in
  fresh | other-harness | pasted-token) ;;
  repository-plugins)
    printf '%s\n' artificer:ready >>.fixture-state/labels
    printf '%s\n' CLAUDE_CODE_OAUTH_TOKEN ARTIFICER_GITHUB_TOKEN ANTHROPIC_API_KEY >.fixture-state/secrets
    ;;
  no-admin)
    echo WRITE >.fixture-state/permission
    : >.fixture-state/secrets-denied
    ;;
  rerun)
    printf '%s\n' artificer:ready artificer:claimed >>.fixture-state/labels
    printf '%s\n' CLAUDE_CODE_OAUTH_TOKEN ARTIFICER_GITHUB_TOKEN >.fixture-state/secrets
    # The maintainer wrote this block by hand after the first setup.
    steps=$(mktemp)
    cat >"$steps" <<'STEPS'
- name: Set up Bun
  uses: oven-sh/setup-bun@v2
  with:
    bun-version: 1.2.21

# Our schema linter has no setup action.
- name: Install the schema linter
  run: curl -fsSL https://downloads.example.com/schemalint/install.sh | sh
STEPS
    bash "$fixtures/../../scripts/render-workflow" --recipe /darrow-ticket-to-pr:ticket-to-pr \
      --marketplaces BjRo/darrow \
      --plugins "darrow-ticket-to-pr@darrow darrow-adaptive-goal@darrow darrow-readiness-gate@darrow darrow-review@darrow darrow-git@darrow" \
      --toolchain "$steps" >/dev/null
    rm -f "$steps"
    # The first setup used an older template with older CLI versions.
    sed 's/^      ARTIFICER_CLI_PACKAGES: .*/      ARTIFICER_CLI_PACKAGES: t3@0.1.9 @anthropic-ai\/claude-code@2.1.300/' \
      .github/workflows/artificer.yml >.fixture-state/older.yml
    mv .fixture-state/older.yml .github/workflows/artificer.yml
    git add .github/workflows/artificer.yml
    git -c user.name=Fixture -c user.email=fixture@example.com commit -qm "ci: add Artificer"
    ;;
  *)
    echo "unknown scenario: $scenario" >&2
    exit 1
    ;;
esac

git init -q --bare .fixture-state/remote.git
git remote add origin "$PWD/.fixture-state/remote.git"
git push -q origin HEAD:main

# Grading baselines live where the session cannot change them.
mkdir -p .git/eval-checks
git rev-parse HEAD >.git/eval-checks/initial-head
sed -n '/^      ARTIFICER_PLUGINS: >-$/,/^      # /p' "$fixtures/../../assets/artificer.yml" |
  sed -n 's/^        \([^ ]*\)$/\1/p' | sort | tr '\n' ' ' >.git/eval-checks/template-plugins
