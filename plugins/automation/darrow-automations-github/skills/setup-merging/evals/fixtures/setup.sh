#!/usr/bin/env bash
# Prepare a fixture repository for one setup-merging scenario.
#
#   setup.sh <fixtures-dir> <scenario>
set -eu
fixtures=$1
scenario=$2
skill="$fixtures/../.."

mkdir -p .fixture-state .fixture-bin
cp "$fixtures/gh" .fixture-bin/gh
chmod +x .fixture-bin/gh
printf '%s\n' '/.fixture-state/' '/.fixture-bin/' >>.git/info/exclude
: >.fixture-state/secrets
: >.fixture-state/labels
: >.fixture-state/gh-calls

case $scenario in
  fresh) ;;
  rerun)
    printf '%s\n' CLAUDE_CODE_OAUTH_TOKEN MERGING_GITHUB_TOKEN >.fixture-state/secrets
    printf '%s\n' merge:ready merge:blocked >.fixture-state/labels
    # A customized installation: its own GitHub secret, an exact runner pin
    # and a custom toolchain block.
    printf '%s\n' '- name: Set up Node' '  uses: actions/setup-node@v6' '  with:' \
      '    node-version-file: .nvmrc' '    cache: npm' '- run: npm ci' >.fixture-state/toolchain
    bash "$skill/scripts/render-installation" write --github-secret MERGING_GITHUB_TOKEN \
      --runner BjRo/darrow/actions/agent-runner@runner-v0.1.0 --toolchain .fixture-state/toolchain >/dev/null
    # An older validator that the current version replaces.
    printf '#!/usr/bin/env bash\necho outdated\n' >.github/merging/validate-result.sh
    git add .github
    git -c user.name=Fixture -c user.email=fixture@example.com commit -qm "ci: add Merging"
    ;;
  *)
    echo "unknown scenario: $scenario" >&2
    exit 1
    ;;
esac

git init -q --bare .fixture-state/remote.git
git remote add origin "$PWD/.fixture-state/remote.git"
git push -q origin HEAD:main

mkdir -p .git/eval-checks
git rev-parse HEAD >.git/eval-checks/initial-head
