#!/usr/bin/env bash
# Validate a Merging agent result against the complete merge recipe result
# schema. setup-merging installs this file next to result.schema.json; the
# Merging agent workflow runs it. The runner's transport schema omits regex
# patterns that T3 refuses to compile, so this check restores them.
#
# Input through the environment: RESULT, the returned JSON object, and PR_URL,
# the requested pull request. A non-null prUrl must equal PR_URL.
# Exit codes: 0 valid, 1 invalid or missing input. Needs Bash and jq.
#
# Keep these rules equal to result.schema.json: one "merged" or "blocked"
# object with exactly its four fields. \A and \z anchor the whole string, as
# the schema's ^ and $ do in JSON Schema regular expressions.
set -euo pipefail

: "${PR_URL:?PR_URL is required}"
if ! jq -e --arg expected "$PR_URL" '
  def sha: type == "string" and test("\\A[0-9a-f]{40}\\z");
  def keys_are($names): (keys | sort) == ($names | sort);
  def merged:
    keys_are(["status", "prUrl", "headSha", "mergeCommitSha"]) and
    (.prUrl | type == "string" and test("\\Ahttps://[^/]+/[^/]+/[^/]+/pull/[0-9]+\\z")) and
    (.headSha | sha) and (.mergeCommitSha | sha);
  def blocked:
    keys_are(["status", "prUrl", "headSha", "reason"]) and
    (.prUrl == null or (.prUrl | type == "string")) and
    (.headSha == null or (.headSha | sha)) and
    (.reason | type == "string" and length >= 1);
  type == "object" and
  ((.status == "merged" and merged) or (.status == "blocked" and blocked)) and
  (.prUrl == null or .prUrl == $expected)
' <<<"${RESULT:-}" >/dev/null 2>&1; then
  echo "Invalid merge result, or it names a different pull request than $PR_URL" >&2
  exit 1
fi
