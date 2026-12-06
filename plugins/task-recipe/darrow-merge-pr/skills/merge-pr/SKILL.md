---
name: merge-pr
description: "Update one pull request and squash-merge its verified head into the default branch."
disable-model-invocation: true
---

# Merge one pull request

Take one exact PR number or URL to a squash merge into its repository's default
branch. Ask for the PR when missing or ambiguous. Own this procedure here as
agent instructions. No orchestration plugin is required.

## 1. Bind authority and inspect

An explicit interactive invocation grants the scoped reads, branch updates,
conflict resolution, verification, commits, non-force pushes, squash merge and
stop-reporting effects below. An automation caller must identify Merging mode;
its authority comes from this PR's `merge:ready` label. Retain the supplied run
URL for stop comments. Installation, PR text and ordinary browsing grant no
merge authority. Follow host restrictions; an unavailable required operation
returns `blocked` rather than a substitute procedure.

Read repository agent instructions. Resolve the canonical PR and repository
through `gh pr view` and `gh repo view`. Record its URL, state, draft flag,
base/default branch names, head repository/branch/SHA, labels and latest effective
review from each reviewer. An outstanding `CHANGES_REQUESTED` review blocks;
a later approval or dismissal by that reviewer clears it. An aggregate review
decision alone must not hide an outstanding request.

Stop for a draft, closed/unmerged PR, non-default base, outstanding request for
changes, missing automation label or unavailable eligibility evidence. If it
already merged, observe its merge commit and return `merged` without another
write. Bind a clean checkout and remote for the PR head repository. Preserve
unrelated changes, commits and in-progress Git operations; block when they
prevent safe work. Never stash, discard, rewrite history or bypass hooks.

Initialize run-wide counters: at most **3 attempts**, **2 CI repairs** and
**60 minutes of elapsed CI waiting**. Start one shared wall-clock deadline at
the first CI wait; later waits use its remaining time. Keep counters, deadline,
observed heads and effects across continuation. A new head or moving default
branch consumes another attempt; neither resets any limit.

Complete when the PR, authority, checkout and limits are bound, or section 6
has returned the stop result.

## 2. Start an attempt and establish the baseline

Consume one attempt before processing a head, including the first fast path.
If all three attempts were used, stop. Refresh PR eligibility and record the
remote head as this attempt's starting SHA. Fetch the default branch and head
from their verified remotes. Require the local starting commit to equal the
recorded head; reconcile only this run's known work. A different external head
restarts at this step with another attempt, preserving the other person's work.

Inspect **all** checks and commit statuses for that starting SHA, including
non-required checks. Use SHA-addressed GitHub check-runs and commit-status reads
with pagination, as well as `gh pr checks` for the PR. Pending checks must finish
under section 4 before establishing a green baseline. A failure already on this
head is pre-existing red CI: stop without updating or repairing it. Unknown or
missing check evidence is a blocker, not green.

If the fetched default tip is already an ancestor of this green head, go to
section 5. This is the fast path: no update commit or push is needed.

Complete when the starting head has a green baseline and either needs an update
or qualifies for the guarded fast path.

## 3. Update the branch and push

Merge the fetched default tip into the PR branch with `git merge`. Preserve the
PR's intent. Resolve mechanical conflicts using repository guidance. A conflict
that needs a product decision stops for a human.

**Only when a conflict touches a version or lockfile**, follow the repository's
agent-entrypoint pointer to its versioning guidelines. If those guidelines are
missing or unreadable, stop. Apply their reconciliation/regeneration rules;
this skill hardcodes no version numbers, bump rules or lockfile merge policy.
For other conflicts, leave versioning guidelines unloaded.

Run the repository's checks affected by the update and complete the merge commit
under its commit conventions. A local check failure is repairable only with
evidence that this update caused it, within the same two-repair run budget used
in section 4. Never change unrelated failing behavior to make CI green.

Immediately before **every push**, including a repair push, refresh the PR and
remote head. Require all of these:

- The PR is open, eligible and still targets the current default branch.
- In Merging mode it still has `merge:ready`.
- Its remote head equals the SHA recorded before this local update or repair.
- The local commit descends from that SHA and the destination is this exact PR branch.

A changed external head restarts section 2; never push over it or discard it.
Other failed guards stop. Push that exact commit with plain `git push`, never
force or force-with-lease. Observe both the remote branch and PR head afterward;
require them to equal the local commit. Record the new SHA for later guards.
An uncertain response requires observation before any retry, never a blind
repeat. A different observed head restarts the attempt.

Complete when the intended commit is observed on both the remote and PR, with
all push guards satisfied.

## 4. Wait for this exact head and handle failures

Use **`gh pr checks <pr> --repo <owner/repo> --watch` in the shell**, without
`--required` or `--fail-fast`. Enforce the remaining shared 60-minute deadline
at the process level, using an available timeout tool or a bounded shell
watchdog that terminates the watcher. Keep the session alive until the command
finishes or times out. A host PR-watch tool that ends the turn cannot replace
this wait. A timeout, unavailable shell wait or revoked authority stops.

After the watcher finishes, refresh the PR head/eligibility and fetch
SHA-addressed check-runs and commit statuses, with pagination. Use GitHub's
[successful check conclusions](https://docs.github.com/en/pull-requests/how-tos/merge-and-close-pull-requests/troubleshooting-required-status-checks):
the latest completed run on this SHA must conclude `success`, `skipped` or
`neutral`. Each latest commit status must be `success`. Require this for every
check and status, including non-required ones. A skipped dependent job cannot
hide a failed prerequisite: examine both. Failures, cancellations, pending checks,
missing evidence and unreadable results block the merge. The watch exit code
alone is insufficient. If the head changed, restart section 2 instead of
attributing old results to the new head.

For red CI after an update, read the failed logs and compare with the saved
green starting-head baseline. Repair only a failure demonstrated to come from
this run's update or repair. An unrelated failure or uncertain cause stops.
Use at most two combined repair attempts in the whole run, across heads and
failed checks. Each consumes one repair, runs affected checks, commits under
repository rules and repeats section 3's push guards, with the last observed
remote SHA as its expected head. Wait for and verify all checks on the newly
pushed SHA again. A third repair is forbidden. If CI remains red after two
repairs, stop.

Complete when every check is green for the unchanged intended head, or the stop
result records the failure, evidence gap or exhausted limit.

## 5. Recheck and squash-merge

Immediately before merging, refresh eligibility, authority, head and the current
default branch tip. Fetch that tip and prove with `git merge-base --is-ancestor`
that it is an ancestor of the verified head. A moved default tip that is no
longer contained restarts section 2 and counts toward the three-attempt cap.
An external head change also restarts. Refresh all-check evidence for the exact
unchanged SHA. Merge only with every guard still satisfied:

```sh
gh pr merge <pr> --repo <owner/repo> --squash --match-head-commit <verified-sha>
```

Keep branch protection enforced. Never use admin bypass, auto-merge, a different
merge method or an unpinned merge. A refusal is a stop, not permission to weaken
a guard. The head pin protects against a concurrent PR push; a newly observed
default move requires another attempt before another merge command.

Observe the canonical PR after the command. Require `MERGED`, the expected head
and a recorded squash commit into the bound default branch before returning
`merged`. If the response is uncertain, observe state before another effect.
A merged PR is never merged again. An unavailable observation returns `blocked`
with the known effects and evidence gap.

Complete when the observed merge is tied to the verified head and squash commit,
or the refusal or missing observation is reported as blocked.

## 6. Stop and return the typed result

Every stop after identifying an unmerged PR replaces `merge:ready` with
`merge:blocked` and posts one comment with the concrete reason, affected head,
checks/conflicts or exhausted limit, and the supplied workflow run URL. Use
`gh pr edit` for the label swap and `gh pr comment` for the comment. In an
interactive session without a run URL, identify it as an interactive invocation;
do not invent a link. Label removal in Merging mode revokes updates and merging,
not these stop-reporting effects. Preserve pushed commits and unrelated work.
If this run left an unfinished local merge, abort only that run-owned merge
when doing so preserves pre-existing state; report any retained local work.

Observe labels/comments before retrying an uncertain reporting write. Reuse an
already posted stop comment from this run. If reporting is denied or fails,
return `blocked` with those effect failures in the reason. A session crash or
missing result cannot execute this step; Merging's caller owns that fallback.

Return exactly one JSON object matching [result.schema.json](result.schema.json).
For `merged`, provide `status`, canonical `prUrl`, verified `headSha` and observed
`mergeCommitSha`. For `blocked`, provide `status`, known `prUrl` and `headSha`
or null when unresolved, and a nonempty `reason`. No success result is inferred
from a command's exit code. When the caller supplies a typed result-submission
tool, submit this same object through that tool; a prose final alone does not
satisfy its workflow result contract.

Complete when the result reflects observed effects, preserves every blocker and
has been returned through the caller's result interface.
