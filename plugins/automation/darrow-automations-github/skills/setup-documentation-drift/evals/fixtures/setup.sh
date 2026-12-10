#!/usr/bin/env bash
# Prepare a fixture repository for one setup-documentation-drift scenario.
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
: >.fixture-state/gh-calls

case $scenario in
  fresh) ;;
  rerun)
    printf '%s\n' CLAUDE_CODE_OAUTH_TOKEN DOCS_FILING_TOKEN >.fixture-state/secrets
    # A customized installation: weekly schedule, filing off, its own filing
    # secret, an exact runner pin and a narrowed scope.
    bash "$skill/scripts/render-installation" write --schedule "0 5 * * 1" --filing false \
      --github-secret DOCS_FILING_TOKEN --runner BjRo/darrow/actions/agent-runner@runner-v0.1.0 >/dev/null
    printf '# Docs scope\n\nCheck docs/ only.\n' >.github/documentation-drift/scope.md
    # An older reporter that the current version replaces.
    printf '#!/usr/bin/env bash\necho outdated\n' >.github/documentation-drift/report.sh
    git add .github
    git -c user.name=Fixture -c user.email=fixture@example.com commit -qm "ci: add Documentation Drift"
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
