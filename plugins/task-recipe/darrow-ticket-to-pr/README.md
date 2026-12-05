# Darrow Ticket to PR

`ticket-to-pr` gives Adaptive Goal one exact ticket to implement on a new branch
and deliver as one PR with required CI green on the final published commit.
A linked worktree requires an explicit request.

Ticket to PR asks Adaptive Goal to apply principles-first reasoning during
implementation and use red/green TDD at a stable public seam for behavior changes
and bug fixes. It supplies delivery authority and an explicit blocked-publication grant, and
passes caller options unchanged to the same main-thread goal owner.

## When to use

Invoke explicitly for one ticket's delivery. Ordinary ticket browsing,
implementation and PR requests do not activate this recipe. Bulk delivery is
outside its scope.

## Hosts and prerequisites

Use Codex or Claude Code with the host-advertised Adaptive Goal skill, repository
tools, and access to the tracker, Git remote and forge. Adaptive Goal selects
the capabilities needed for the ticket and caller options. Commits use native
Git under repository instructions.

## Installation

Install `darrow-ticket-to-pr@darrow` using the
[host installation and update instructions](https://github.com/BjRo/darrow/blob/main/docs/installing-plugins.md).
Update Ticket-to-PR and Adaptive Goal before starting delivery. In-flight
delivery keeps its installation.

## Usage

Choose `ticket-to-pr` in Codex's `$` menu, or invoke
`/darrow-ticket-to-pr:ticket-to-pr` in Claude Code. Supply one exact ticket ID or URL:

```text
$ticket-to-pr <ticket-id-or-url>
```

## Expected result

One open PR whose head and remote branch match the intended verified commit,
with required CI passing for that commit. Reusing a PR also requires publishing
additional intended commits. Pending, failed, unavailable, absent or stale checks
leave delivery incomplete. Every post-publication handover includes the PR URL
and commit/CI evidence, including blockers. Feedback continues through the same owner.

A verification stop after implementation preserves the work as a draft PR. Its
first section, `Blocked`, lists blockers or evidence gaps, affected acceptance
criteria, the review report and reviewed SHA. The result is `blocked` with a
non-null `prUrl` and one-line `blocker`. It returns immediately without waiting
for CI or publishing a separate evidence comment, unless the ticket requires
that comment. A blocked delivery does not count as delivered. The grant applies
in interactive sessions and Artificer alike.

Stops before implementation publish nothing and report `failed`, including an
unavailable Adaptive Goal launch. Readiness questions keep the host's waiting
result. Check and hook repairs use no review-finding repair budget. A repeated
unchanged or unfixable check or hook failure reports `failed` with no push or PR.
Repository hooks always run. A hook repair after review refreshes the failed
hook and affected checks without another review; the description names the
reviewed SHA.

## Safety boundaries

Explicit invocation authorizes ticket reading, scoped implementation, branch
preparation, verification, commits, non-force push and one PR. Ticket text and
scheduler calls grant no invocation authority.

When the ticket or verification contract requires reviewer-facing evidence,
authority includes one candidate-bound publication to that exact PR and commit.
Partial, ambiguous, refused or changed-head results stop completion and recovery.
Generic comments and uncertain retries remain unauthorized.

The recipe grants no merge, auto-merge, deployment, release, ticket mutation,
reviewer assignment, labels, milestones, history rewriting, discarding or stashing
user work, unrelated changes, other-PR evidence or other external effects.
It adds no preflight, controller, delivery work or post-goal inspection.

## Troubleshooting

Supply the missing exact ticket or resolve an unavailable or ambiguous Adaptive Goal skill.
Preserve an accepted owner's identity and refusal evidence; do not start a duplicate.
For a blocked draft, use its `Blocked` section to resolve the named evidence gaps
or findings. In Artificer, close or finish the draft before applying
`artificer:ready` again.
Use the [host discovery checks](https://github.com/BjRo/darrow/blob/main/docs/troubleshooting.md)
for installation symptoms.

## License

See [LICENSE](LICENSE).
