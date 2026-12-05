---
name: ticket-to-pr
description: "Deliver one ticket as a pull request with green required CI."
disable-model-invocation: true
---

# Ticket to PR

Require one exact ticket ID or URL. Ask which ticket if the reference is missing
or ambiguous.

Follow the host-advertised Adaptive Goal skill (`darrow-adaptive-goal:adaptive-goal`)
in this thread. If no single compatible skill is available, report
`Status: failed`, the `launch_required` cause and the gap before mutation. Pass
the exact ticket reference and caller options unchanged, plus an explicit
**blocked-publication grant**. This invocation authorizes that handoff and only
the effects below.

1. Read the authoritative ticket.
2. Implement it on a new ticket-linked branch in the current repository using
   Adaptive Goal's defaults. Preserve user work. Apply principles-first reasoning
   during implementation. For behavior changes and bug fixes, use red/green TDD
   at a stable public seam.
3. After verification clears, create Conventional Commits, push without force,
   and open or reuse one verified PR. When the ticket or verification contract requires
   reviewer evidence, publish it once to that exact PR and commit under the
   evidence publisher's stop rules.
4. Report `delivered` only when the remote branch and open PR head match the intended
   verified commit and required CI passes on that commit. Report the PR URL,
   commit SHA and CI evidence after publication, including any blockers.

The blocked-publication grant always applies, in interactive sessions and
Artificer. A verification stop after implementation at `blocked`, `no-progress`
or an exhausted review-finding repair budget publishes Conventional Commits,
pushes without force and opens or reuses one **draft** PR. Follow Adaptive Goal's
blocked-publication contract. The description starts with `Blocked` and lists
each unresolved blocker or evidence gap, affected acceptance criteria, review
report location and reviewed commit SHA. Keep evidence gaps blocking.

If hook repair changes that candidate, rerun the failed hook and affected checks
without another review. Retain the reviewed SHA in the description. Return
`status: blocked`, non-null `prUrl` and a one-line `blocker` immediately after
publication, without waiting for CI. Publish no separate evidence comment unless
the ticket requires one. This is not delivered.

Stops before implementation publish nothing and report `failed`; readiness
questions retain the host's waiting-for-input result, including exit 2. A check
or hook that repeats unchanged after repair, or has an unfixable cause, reports
`failed` with its output and publishes nothing, even under the grant. Never
bypass repository Git hooks.

Continue questions, feedback and blockers in the same preflight or goal.
