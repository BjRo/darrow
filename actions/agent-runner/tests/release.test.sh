#!/usr/bin/env bash
# Contract tests for the Agent runner's release tool.
#
# Runs tools/release.sh against a stubbed gh that keeps tags in a directory,
# and checks which tags it creates, moves or refuses to touch. Requires Bash
# and jq. Run from any directory:
#
#   bash actions/agent-runner/tests/release.test.sh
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

# --- stub ------------------------------------------------------------------

# gh api against tags kept as files: $WORK/tags/<name> holds "<type> <sha>",
# $WORK/tagobjs/<sha> holds the commit an annotated tag points to.
mkdir -p "$work/bin"
cat > "$work/bin/gh" << 'EOF'
#!/usr/bin/env bash
echo "gh $*" >> "$CALLS"
shift
method=GET path= jq_expr= ref= sha=
while [ $# -gt 0 ]; do
  case $1 in
    -X) method=$2; shift 2 ;;
    --jq) jq_expr=$2; shift 2 ;;
    -f | -F)
      case $2 in ref=*) ref=${2#ref=} ;; sha=*) sha=${2#sha=} ;; esac
      shift 2
      ;;
    *) path=$1; shift ;;
  esac
done
path=${path#repos/o/r/}
if [ -n "${STUB_GH_FAIL:-}" ] && [[ "$method $path" == *"$STUB_GH_FAIL"* ]]; then
  echo "gh: Server Error (HTTP 500)" >&2
  exit 1
fi
case "$method $path" in
  "GET git/matching-refs/tags/"*)
    prefix=${path#git/matching-refs/tags/}
    body=$(for file in "$WORK/tags/$prefix"*; do
      [ -f "$file" ] || continue
      read -r type object < "$file"
      jq -nc --arg ref "refs/tags/${file##*/}" --arg type "$type" --arg sha "$object" \
        '{ref: $ref, object: {type: $type, sha: $sha}}'
    done | jq -sc .)
    ;;
  "GET git/tags/"*) body=$(jq -nc --arg sha "$(cat "$WORK/tagobjs/${path#git/tags/}")" '{object: {sha: $sha}}') ;;
  "GET compare/"*) body=$(jq -nc --arg status "${STUB_COMPARE:-ahead}" '{status: $status}') ;;
  "POST git/refs")
    name=${ref#refs/tags/}
    [ -e "$WORK/tags/$name" ] && { echo "gh: Reference already exists (HTTP 422)" >&2; exit 1; }
    echo "commit $sha" > "$WORK/tags/$name"
    body='{}'
    ;;
  "PATCH git/refs/tags/"*)
    name=${path#git/refs/tags/}
    [ -e "$WORK/tags/$name" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    echo "commit $sha" > "$WORK/tags/$name"
    body='{}'
    ;;
  *) echo "gh stub: unexpected $method $path" >&2; exit 1 ;;
esac
if [ -n "$jq_expr" ]; then jq -r "$jq_expr" <<< "$body"; else echo "$body"; fi
EOF
chmod +x "$work/bin/gh"

# --- helpers ---------------------------------------------------------------

A=$(printf 'a%.0s' {1..40})
B=$(printf 'b%.0s' {1..40})
C=$(printf 'c%.0s' {1..40})
T=$(printf 'd%.0s' {1..40})

reset() {
  rm -rf "${work:?}/tags" "${work:?}/tagobjs"
  mkdir -p "$work/tags" "$work/tagobjs"
  : > "$work/calls"
  export WORK="$work" CALLS="$work/calls" GITHUB_REPOSITORY=o/r
  unset STUB_COMPARE STUB_GH_FAIL
}
tag() { echo "commit $2" > "$work/tags/$1"; }
points() { if [ -f "$work/tags/$1" ]; then cut -d' ' -f2 "$work/tags/$1"; else echo none; fi; }
run() {
  PATH="$work/bin:$PATH" bash "$action/tools/release.sh" "$@" > "$work/stdout" 2>&1
  echo $? > "$work/exit"
}
code() { cat "$work/exit"; }
out() { cat "$work/stdout"; }

# --- tests -----------------------------------------------------------------

echo "first release creates the exact and floating tags"
reset
run check 0.1.0 "$A"
check "check exits 0" 0 "$(code)"
check "check creates nothing" none "$(points runner-v0.1.0)"
run tag 0.1.0 "$A"
check "tag exits 0" 0 "$(code)"
check "exact tag" "$A" "$(points runner-v0.1.0)"
check "floating tag" "$A" "$(points runner-v0.1)"
lacks "no compare without a floating tag" "compare" "$(cat "$work/calls")"

echo "a patch release moves the floating tag forward"
reset
tag runner-v0.1.0 "$A"
tag runner-v0.1 "$A"
run tag 0.1.1 "$B"
check "exits 0" 0 "$(code)"
check "exact tag" "$B" "$(points runner-v0.1.1)"
check "floating tag moved" "$B" "$(points runner-v0.1)"
check "earlier tag untouched" "$A" "$(points runner-v0.1.0)"
contains "compares with the floating tag" "compare/$A...$B" "$(cat "$work/calls")"
contains "forces the move" "force=true" "$(cat "$work/calls")"

echo "a new feature line gets its own floating tag"
reset
tag runner-v0.1.0 "$A"
tag runner-v0.1 "$A"
run tag 0.2.0 "$B"
check "exits 0" 0 "$(code)"
check "new floating tag" "$B" "$(points runner-v0.2)"
check "old floating tag untouched" "$A" "$(points runner-v0.1)"

echo "invalid input"
reset
for bad in v0.1.0 0.1 0.1.0.1 01.1.0 0.1.x ''; do
  run check "$bad" "$A"
  check "refuses version '$bad'" 2 "$(code)"
done
run check 0.1.0 abc123
check "refuses a short SHA" 2 "$(code)"
run rollback 0.1.0 "$A"
check "rollback takes no SHA" 2 "$(code)"
run publish 0.1.0 "$A"
check "refuses an unknown command" 2 "$(code)"
unset GITHUB_REPOSITORY
run check 0.1.0 "$A"
check "needs GITHUB_REPOSITORY" 2 "$(code)"
check "no API calls on invalid input" "" "$(cat "$work/calls")"

echo "an existing exact tag is refused"
reset
tag runner-v0.1.0 "$A"
tag runner-v0.1 "$A"
run tag 0.1.0 "$B"
check "exits 1" 1 "$(code)"
contains "says it exists" "runner-v0.1.0 already exists" "$(out)"
check "exact tag untouched" "$A" "$(points runner-v0.1.0)"

echo "an older version is refused"
reset
tag runner-v0.1.0 "$A"
tag runner-v0.1 "$A"
tag runner-v0.2.0 "$B"
tag runner-v0.2 "$B"
run tag 0.1.1 "$C"
check "exits 1" 1 "$(code)"
contains "names the latest" "not newer than the latest release, 0.2.0" "$(out)"
check "no tag created" none "$(points runner-v0.1.1)"
check "floating tag untouched" "$A" "$(points runner-v0.1)"

echo "versions compare as numbers"
reset
tag runner-v0.9.0 "$A"
tag runner-v0.10.0 "$B"
tag runner-v0.10 "$B"
run check 0.9.1 "$C"
check "0.9.1 is older than 0.10.0" 1 "$(code)"
run check 0.10.1 "$C"
check "0.10.1 is newer than 0.10.0" 0 "$(code)"

echo "a commit that does not contain the floating tag is refused"
reset
tag runner-v0.1.0 "$A"
tag runner-v0.1 "$A"
for status in behind diverged; do
  export STUB_COMPARE=$status
  run tag 0.1.1 "$B"
  check "refuses $status" 1 "$(code)"
  contains "reports $status" "compare status: $status" "$(out)"
done
check "no tag created" none "$(points runner-v0.1.1)"
check "floating tag untouched" "$A" "$(points runner-v0.1)"

echo "a failed floating move names the repair"
reset
tag runner-v0.1.0 "$A"
tag runner-v0.1 "$A"
export STUB_GH_FAIL="PATCH git/refs"
run tag 0.1.1 "$B"
check "exits 1" 1 "$(code)"
contains "names rollback as the repair" "move runner-v0.1 with rollback 0.1.1" "$(out)"
check "exact tag created" "$B" "$(points runner-v0.1.1)"

echo "an API failure while reading tags refuses"
reset
export STUB_GH_FAIL="GET git/matching-refs"
run tag 0.1.0 "$A"
check "exits 1" 1 "$(code)"
check "no tag created" none "$(points runner-v0.1.0)"

echo "rollback moves the floating tag back"
reset
tag runner-v0.1.0 "$A"
tag runner-v0.1.1 "$B"
tag runner-v0.1 "$B"
run rollback 0.1.0
check "exits 0" 0 "$(code)"
check "floating tag moved back" "$A" "$(points runner-v0.1)"
check "exact tags untouched" "$A $B" "$(points runner-v0.1.0) $(points runner-v0.1.1)"
lacks "no compare on rollback" "compare" "$(cat "$work/calls")"

echo "rollback to the current target changes nothing"
reset
tag runner-v0.1.0 "$A"
tag runner-v0.1 "$A"
run rollback 0.1.0
check "exits 0" 0 "$(code)"
contains "says so" "already points to runner-v0.1.0" "$(out)"
lacks "no write" "PATCH" "$(cat "$work/calls")"

echo "rollback to a missing tag is refused"
reset
tag runner-v0.1 "$A"
run rollback 0.1.5
check "exits 1" 1 "$(code)"
contains "says it does not exist" "runner-v0.1.5 does not exist" "$(out)"
check "floating tag untouched" "$A" "$(points runner-v0.1)"

echo "rollback follows an annotated tag to its commit"
reset
echo "tag $T" > "$work/tags/runner-v0.1.0"
echo "$A" > "$work/tagobjs/$T"
tag runner-v0.1 "$B"
run rollback 0.1.0
check "exits 0" 0 "$(code)"
check "floating tag at the commit" "$A" "$(points runner-v0.1)"

echo
if [ "$failures" -gt 0 ]; then
  echo "$failures check(s) failed"
  exit 1
fi
echo "all checks passed"
