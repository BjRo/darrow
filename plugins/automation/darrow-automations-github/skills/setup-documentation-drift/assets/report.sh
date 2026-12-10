#!/usr/bin/env bash
# Documentation Drift job summary. setup-documentation-drift installs this
# file; the workflow's report step runs it. Runner outputs arrive through the
# environment: REVISION, STATE, RESULT, FAILURE, QUESTION, JOB_STATUS and
# FILING_ENABLED. GITHUB_REPOSITORY and GITHUB_SERVER_URL name the only tracker
# whose issue links are accepted.
# shellcheck disable=SC2016 # Literal backticks are summary formatting.
set -euo pipefail
: "${GITHUB_STEP_SUMMARY:?}"
: "${GITHUB_REPOSITORY:?}"
issues="${GITHUB_SERVER_URL:-https://github.com}/$GITHUB_REPOSITORY/issues/"
heading='Run failed'
reason='Runner did not return a valid result. Issue creation status is unknown; reconcile all open issue bodies before retrying.'
valid=false
inventory='[]'
inventory_ok=false
if git cat-file -e "${REVISION:-HEAD}^{tree}" 2>/dev/null; then
  inventory=$(git ls-tree -rz --name-only "${REVISION:-HEAD}" | jq -Rs 'split("\u0000") | map(select(endswith(".md")))')
  inventory_ok=true
fi
if [ "$inventory_ok" = true ] && jq -e --arg revision "${REVISION:-}" --arg issues "$issues" '
  def issue: type == "string" and startswith($issues) and (.[($issues | length):] | test("^[0-9]+$"));
  type == "object" and .revision == $revision and ($revision | test("^[a-f0-9]{40}$")) and
  (.coverage == "complete" or .coverage == "partial") and
  (.files | type == "array") and
  all(.files[]; (.path | type == "string") and (.status == "checked" or .status == "gap") and (.detail | type == "string")) and
  all([.newIssues,.existingIssues,.withheld,.gaps][]; type == "array" and all(.[]; type == "string")) and
  (.newIssues | length <= 1) and
  all((.newIssues + .existingIssues)[]; issue) and
  (.filing == "none" or .filing == "confirmed" or .filing == "unknown") and
  (.draftReviews | type == "array") and
  all(.draftReviews[]; type == "object" and (.draftPath | type == "string" and length > 0) and
    (.draftSha256 | type == "string" and test("^[a-f0-9]{64}$")) and (.reviewer | type == "string" and length > 0) and
    (.outcome == "cleared" or .outcome == "rejected" or .outcome == "unresolved") and (.evidence | type == "string" and length > 0))
' <<< "${RESULT:-}" >/dev/null 2>&1; then
  valid=true
fi
# Indented code keeps arbitrary Markdown, HTML and line breaks inert. Bound
# individual fields and entry counts. Issue URLs are allowlisted separately.
render() { jq -nr --arg text "$1" --argjson limit "${2:-2000}" '$text | (.[0:$limit] + (if length > $limit then "\n[truncated]" else "" end)) | split("\n") | map("    " + .) | join("\n")'; }
exit_code=1
missing=$(jq -r '.[]' <<< "$inventory")
bad_inventory=false
if [ "$valid" = true ]; then
  missing=$(jq -r --argjson inventory "$inventory" '$inventory - [.files[] | select(.status == "checked") | .path] | .[]' <<< "$RESULT")
  bad_inventory=$(jq -r --argjson inventory "$inventory" '([.files[].path] | sort) != ($inventory | sort)' <<< "$RESULT")
  if [ "${STATE:-}" != result ] || [ "${JOB_STATUS:-}" != success ]; then
    reason='Runner or job failed after reporting data. Confirmed links below remain available. Issue creation status may be uncertain; reconcile before retrying.'
  elif [ "$(jq -r .filing <<< "$RESULT")" = unknown ]; then
    reason='Issue creation status is unknown. Reconcile all open issue bodies before retrying.'
  elif [ "${FILING_ENABLED:-false}" != true ] && ! jq -e '.filing == "none" and (.newIssues | length == 0)' <<< "$RESULT" >/dev/null; then
    reason='Read-only scan reported an issue write. Reconcile before retrying.'
  elif [ "$bad_inventory" = true ] || [ -n "$missing" ] || jq -e '.coverage == "partial" or (.gaps | length > 0)' <<< "$RESULT" >/dev/null; then
    heading='Partial coverage'
    reason='Every tracked Markdown file must have exactly one checked status and no unresolved coverage or review gaps.'
  else
    heading='Complete scan'
    reason='Every tracked Markdown file has a checked status. No coverage or review gaps were reported.'
    exit_code=0
  fi
fi
{
  printf '## %s\n\n' "$heading"
  printf 'Revision:\n\n%s\n\n' "$(render "${REVISION:-unknown}")"
  printf 'Scope: every tracked `*.md` file at this revision, %s files.\n\n' "$(jq length <<< "$inventory")"
  if [ "$inventory_ok" != true ]; then printf 'Inventory unavailable because checkout or revision lookup failed.\n\n'; fi
  printf 'Filing: %s.\n\n' "$([ "${FILING_ENABLED:-false}" = true ] && echo enabled || echo disabled)"
  printf '%s\n\n' "$reason"
  printf '### Confirmed issue links\n\n'
  # Retain safe links even when another result field is invalid. The agent
  # attests these URLs; the reporter cannot independently verify a failed write.
  jq -r --arg issues "$issues" '[((.newIssues // [])[]? | {kind:"New",url:.}), ((.existingIssues // [])[]? | {kind:"Existing",url:.})] | map(select(.url | type == "string") | select(.url | startswith($issues) and (.[($issues | length):] | test("^[0-9]+$")))) | unique | .[0:100][] | "- " + .kind + ": " + .url' <<< "${RESULT:-null}" 2>/dev/null || true
  printf '\n### Issue creation\n\n'
  if [ "$valid" != true ]; then
    printf 'Unknown: the result is missing or invalid.\n'
  elif jq -e '.newIssues | length > 0' <<< "$RESULT" >/dev/null; then
    printf 'Observed: this run reports creating the new issue above.\n'
  elif [ "${STATE:-}" != result ] || [ "${JOB_STATUS:-}" != success ] || jq -e '.filing == "unknown"' <<< "$RESULT" >/dev/null; then
    printf 'Unknown: an issue write may have happened.\n'
  else
    printf 'Unobserved: this run created no issue.\n'
  fi
  printf '\n### Coverage gaps\n\n'
  render "${missing:-None reported.}" 500000
  [ "$bad_inventory" != true ] || printf '\nInventory differs from the checked revision, or contains duplicate entries.\n'
  if [ "$valid" = true ]; then
    for field in withheld gaps; do
      printf '\n### %s\n\n' "$field"
      text=$(jq -r --arg field "$field" '.[$field][0:100] | map(.[0:2000]) | join("\n")' <<< "$RESULT")
      render "$text"
    done
    printf '\n### Draft review evidence\n\n'
    if jq -e '.draftReviews | length == 0' <<< "$RESULT" >/dev/null; then
      printf 'Unobserved: no correction draft reached independent review in this run.\n'
    else
      render "$(jq -r '.draftReviews[0:20][] | "\(.outcome) by \(.reviewer): \(.draftPath) sha256 \(.draftSha256)\n\(.evidence[0:2000])\n"' <<< "$RESULT")" 50000
    fi
  fi
  printf '\n### Runner diagnostics\n\n'
  for diagnostic in "State: ${STATE:-missing}" "Job: ${JOB_STATUS:-unknown}" "${FAILURE:-}" "${QUESTION:-}"; do
    printf '%s\n\n' "$(render "$diagnostic")"
  done
} >> "$GITHUB_STEP_SUMMARY"
exit "$exit_code"
