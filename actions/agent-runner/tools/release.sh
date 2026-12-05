#!/usr/bin/env bash
# release.sh: create and move the Agent runner's release tags through the
# GitHub API, for .github/workflows/agent-runner-release.yml.
#
#   release.sh check <version> <sha>      may <sha> become runner-v<version>?
#   release.sh tag <version> <sha>        create runner-v<version> at <sha> and
#                                         move runner-v<major>.<minor> to it
#   release.sh rollback <version>         move runner-v<major>.<minor> back to
#                                         the existing runner-v<version>
#
# <version> is MAJOR.MINOR.PATCH. A release must be newer than every existing
# runner release, and <sha> must contain the commit its floating tag points to,
# so a release never moves a floating tag backward. Rollback is the only way
# back. Needs gh with GH_TOKEN and GITHUB_REPOSITORY.
#
# Exit codes: 0 done, 1 refused or failed, 2 invalid input.
set -uo pipefail

usage() { sed -n '2,16s/^# \{0,1\}//p' "$0"; }
invalid() {
  echo "::error::$*" >&2
  exit 2
}
refuse() {
  echo "::error::$*" >&2
  exit 1
}

command=${1:-}
version=${2:-}
sha=${3:-}
case $command in
  check | tag) [ $# -eq 3 ] || invalid "usage: release.sh $command <version> <sha>" ;;
  rollback) [ $# -eq 2 ] || invalid "usage: release.sh rollback <version>" ;;
  -h | --help)
    usage
    exit 0
    ;;
  *) invalid "unknown command: ${command:-none} (use check, tag or rollback)" ;;
esac
repo=${GITHUB_REPOSITORY:-}
[ -n "$repo" ] || invalid "GITHUB_REPOSITORY is not set"
[[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] ||
  invalid "invalid version: '$version' (use MAJOR.MINOR.PATCH, such as 0.1.2)"
if [ -n "$sha" ] && ! [[ "$sha" =~ ^[0-9a-f]{40}$ ]]; then
  invalid "invalid commit: '$sha' (use a full SHA)"
fi
exact=runner-v$version
floating=runner-v${version%.*}

# Prints the commit a tag points to, or nothing when the tag does not exist.
tag_commit() {
  local refs type object
  refs=$(gh api "repos/$repo/git/matching-refs/tags/$1") || refuse "could not read tag $1"
  read -r type object < <(jq -r --arg ref "refs/tags/$1" \
    '.[] | select(.ref == $ref) | "\(.object.type) \(.object.sha)"' <<< "$refs")
  case ${type:-} in
    "") ;;
    commit) echo "$object" ;;
    tag) gh api "repos/$repo/git/tags/$object" --jq .object.sha || refuse "could not read tag $1" ;;
    *) refuse "tag $1 points to a $type, not a commit" ;;
  esac
}

check() {
  local latest current status
  latest=$(gh api "repos/$repo/git/matching-refs/tags/runner-v" --jq '.[].ref' |
    sed -n 's|^refs/tags/runner-v\([0-9]*\.[0-9]*\.[0-9]*\)$|\1|p' | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1) ||
    refuse "could not list the runner tags"
  if [ -n "$latest" ]; then
    [ "$latest" != "$version" ] || refuse "$exact already exists"
    [ "$(printf '%s\n' "$latest" "$version" | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)" = "$version" ] ||
      refuse "$version is not newer than the latest release, $latest"
  fi
  current=$(tag_commit "$floating") || exit 1
  if [ -n "$current" ] && [ "$current" != "$sha" ]; then
    status=$(gh api "repos/$repo/compare/$current...$sha" --jq .status) ||
      refuse "could not compare $sha with $floating"
    [ "$status" = ahead ] ||
      refuse "$sha does not contain $floating ($current); compare status: $status"
  fi
  echo "$sha may become $exact; $floating will point to it."
}

case $command in
  check) check ;;
  tag)
    check
    gh api -X POST "repos/$repo/git/refs" -f "ref=refs/tags/$exact" -f "sha=$sha" > /dev/null ||
      refuse "could not create $exact"
    echo "Created $exact at $sha."
    if [ -n "$(tag_commit "$floating")" ]; then
      gh api -X PATCH "repos/$repo/git/refs/tags/$floating" -f "sha=$sha" -F force=true > /dev/null ||
        refuse "could not move $floating; $exact exists, so move $floating with rollback $version"
    else
      gh api -X POST "repos/$repo/git/refs" -f "ref=refs/tags/$floating" -f "sha=$sha" > /dev/null ||
        refuse "could not create $floating; $exact exists, so create $floating with rollback $version"
    fi
    echo "Moved $floating to $exact."
    ;;
  rollback)
    target=$(tag_commit "$exact") || exit 1
    [ -n "$target" ] || refuse "$exact does not exist"
    current=$(tag_commit "$floating") || exit 1
    if [ "$current" = "$target" ]; then
      echo "$floating already points to $exact ($target)."
      exit 0
    fi
    if [ -n "$current" ]; then
      gh api -X PATCH "repos/$repo/git/refs/tags/$floating" -f "sha=$target" -F force=true > /dev/null ||
        refuse "could not move $floating"
    else
      gh api -X POST "repos/$repo/git/refs" -f "ref=refs/tags/$floating" -f "sha=$target" > /dev/null ||
        refuse "could not create $floating"
    fi
    echo "Moved $floating from ${current:-nothing} to $exact ($target)."
    ;;
esac
