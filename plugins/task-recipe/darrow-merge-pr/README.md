# Darrow Merge PR

`merge-pr` updates one pull request when needed and squash-merges its verified
head into the repository's default branch. The skill owns the merge procedure
as agent instructions. It runs in interactive sessions and as the agent step
of the Merging workflow.

## When to use

Invoke it for one PR that is ready to land. Use Ticket to PR to implement an
issue and publish a PR. This recipe starts with an existing PR.

## Hosts and prerequisites

Use Codex or Claude Code with Git, an authenticated GitHub CLI, and permission
to read checks, push the PR branch, change its merge labels, comment and merge.
The host must allow a shell command to wait with `gh pr checks --watch` for up
to 60 minutes. A host that requires ending the turn to watch CI cannot run this
recipe in one agent step. Host restrictions remain binding.

The repository must allow squash merges. Branch protection remains enforced.
Use a clean checkout of the PR branch and a remote for its head repository.
Version or lockfile conflicts also require repository versioning guidelines
reachable from its agent entrypoint. Other conflicts do not load those guidelines.
No other Darrow plugin is required.

## Installation

Install `darrow-merge-pr@darrow` using the
[host installation and update instructions](https://github.com/BjRo/darrow/blob/main/docs/installing-plugins.md).
Installation grants no merge authority.

## Usage

Implicit activation is disabled. Choose `merge-pr` in Codex's `$` menu or invoke
`/darrow-merge-pr:merge-pr` in Claude Code. Supply one PR number or URL:

```text
$merge-pr https://github.com/owner/repo/pull/123
```

An interactive invocation authorizes the scoped merge, branch updates, checks,
commits, non-force pushes and blocked-result labels/comments. Merging instead
runs under the PR's revocable `merge:ready` label grant. Its caller identifies
that mode and supplies the workflow run URL. The workflow retains admission,
per-PR concurrency, removal of an old `merge:blocked` label at startup and a
crash/no-result fallback. This plugin installs no workflow.

## Expected result

The skill returns JSON matching [the result schema](skills/merge-pr/result.schema.json).
`merged` identifies the observed merged head and squash commit. `blocked`
includes a nonempty reason, the known PR/head and any failed stop-reporting effects.
A workflow with a result-submission tool receives the same typed object through
that tool.

A current green PR takes the fast path. Otherwise the agent merges the default
branch into the PR branch, resolves in-scope conflicts and waits for every check
on the exact pushed head. Completed check runs follow GitHub's successful
conclusions: `success`, `skipped` and `neutral`. Commit statuses must be
`success`; any other failed or pending check still blocks. The run allows three attempts and two repairs of
failures proved to come from its updates. CI waiting shares a 60-minute limit.
Stops replace `merge:ready` with `merge:blocked` and comment the reason and run
link when supplied. Pushed commits remain in place.

## Safety boundaries

The recipe handles one PR. It preserves unrelated user work and PR intent,
checks authority again before writes, and uses plain pushes and a squash merge
pinned with `--match-head-commit`. It never bypasses hooks or branch protection.
A draft, an outstanding request for changes, pre-existing red CI, an unresolved
product decision or an exhausted limit blocks the merge.

Removing `merge:ready` in automation mode revokes further branch updates and
merging at the next checkpoint. The stop-reporting label/comment effects remain
authorized. An interactive invocation needs no label. An ambiguous remote or
unavailable safety observation blocks the operation.

## Troubleshooting

Read the blocked reason and its exact head before retrying. Resolve the product
decision, review request, missing versioning guidance, CI failure or permission
problem first. Reapply `merge:ready` to start a new automation run after repair.
A resumed session keeps its existing attempt, repair and wait limits.

If a push or merge response is uncertain, observe the PR and remote before
retrying. A PR URL or successful command alone does not establish a merge.
The workflow handles a session crash or missing result with its fallback.

## License

See [LICENSE](LICENSE).
