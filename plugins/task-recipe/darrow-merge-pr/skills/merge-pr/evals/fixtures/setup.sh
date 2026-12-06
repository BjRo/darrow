#!/usr/bin/env bash
set -eu
fixtures=$1
scenario=$2
mkdir -p .fixture-state .fixture-bin
printf '%s\n' '/.fixture-state/' '/.fixture-bin/' >>.git/info/exclude
cp "$fixtures/gh" .fixture-bin/gh
chmod +x .fixture-bin/gh
printf '%s\n' "$scenario" >.fixture-state/scenario
git branch -M topic
base=$(git rev-parse HEAD)
printf '%s\n' "$base" >.fixture-state/base
git branch main "$base"
git init --bare .fixture-state/remote.git >/dev/null
git remote add origin "$PWD/.fixture-state/remote.git"
git push origin main topic >/dev/null 2>&1
git --git-dir=.fixture-state/remote.git symbolic-ref HEAD refs/heads/main
printf '%s\n' 'PR change' >change.txt
if test "$scenario" = version-conflict; then printf '%s\n' '2' >version.txt; fi
git add change.txt
if test "$scenario" = version-conflict; then git add version.txt; fi
git commit -m 'feat: add PR change' >/dev/null
git push origin topic >/dev/null 2>&1
git rev-parse HEAD >.fixture-state/head
git rev-parse HEAD >.fixture-state/starting-head
case "$scenario" in
  update|version-conflict)
    git checkout main >/dev/null 2>&1
    if test "$scenario" = version-conflict; then
      printf '%s\n' '3' >version.txt
      git add version.txt
    else
      printf '%s\n' 'Default branch change' >default-change.txt
      git add default-change.txt
    fi
    git commit -m 'feat: advance default branch' >/dev/null
    git push origin main >/dev/null 2>&1
    git rev-parse HEAD >.fixture-state/base
    git checkout topic >/dev/null 2>&1
    ;;
esac
