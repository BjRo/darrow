# ADR-0020: Publish blocked deliveries as draft pull requests when the caller grants it

Status: Accepted
Date: 2026-12-04
Summary: Keep verification clearance as the publication default. Let an explicit caller grant preserve a blocked delivery as a draft PR, and count only review-finding repairs against the repair budget.

## Context

An Artificer run can implement a ticket and pass local checks, then stop because
required evidence is unavailable. Requiring verification clearance before every
publication loses that work when the runner ends. The run on
[#432](https://github.com/BjRo/darrow/issues/432) demonstrated this failure.

## Decision

Adaptive Goal requires `clear` before final commits and publication by default.
A caller can explicitly grant blocked publication. Ticket to PR always grants
it, in interactive sessions and Artificer alike. After implementation, a
verification stop at `blocked`, `no-progress` or an exhausted repair budget
publishes Conventional Commits through a non-force push and one draft PR.
Stops before implementation publish nothing.

The description starts with a `Blocked` section. It names unresolved blockers
and evidence gaps, affected acceptance criteria, the review report location and
the commit SHA the review covered. The owner returns `blocked` immediately with
the draft URL and a one-line blocker summary. It waits for no CI and publishes
no separate evidence comment unless the ticket requires one. Required evidence
gaps remain blocking.

The default repair budget of two counts only repairs of review findings, shared
across findings and providers. Hook, lint, typecheck, format and test repairs are
ordinary implementation work. Repository Git hooks always run. If the same
check or hook failure repeats unchanged after repair, or its cause cannot be
fixed by the agent, the owner returns `failed` with the failure output and
publishes nothing. A hook repair that changes a reviewed blocked candidate
reruns the failed hook and affected checks without starting another review. The
description retains the reviewed SHA rather than claiming the new content was
reviewed.

Artificer requires a non-null `prUrl` for `blocked`. It treats a missing URL as
an agent error. Without a typed first-turn result it asks the same thread for
the result, immediately when no PR exists. A blocked result keeps the job red,
releases `artificer:claimed`, and comments the blocker and draft URL as
"blocked". `launch_required` before implementation reports `failed`; readiness
questions retain exit 2.

This decision departs from none of
[ADR-0016](ADR-0016-keep-independent-review-separate-from-acceptance.md),
[ADR-0017](ADR-0017-limit-automation-to-authorized-admission.md) or
[ADR-0019](ADR-0019-run-the-artificer-agent-step-through-t3-code.md). Independent
review and acceptance remain separate. The original owner publishes and reports
the result. Artificer's failure release and manual reconciliation rules remain.

## Alternatives considered

- Have the workflow commit leftover work. This would move engineering and
  publication decisions out of the original owner and lose the review context.
- Permit blocked publication for every caller. This would broaden existing
  grants. An explicit grant preserves the default for other callers.
- Publish nothing until verification clears. This loses implemented work on
  disposable runners when evidence requires another environment.

## Authority and provenance

The maintainer settled these choices on 2026-12-04 in
[#437](https://github.com/BjRo/darrow/issues/437). The motivating run is
[Artificer run 47397331437](https://github.com/BjRo/darrow/actions/runs/47397331437/job/145266235814).

## Consequences

A draft preserves work for inspection without counting as delivered. A person
must close or finish it before applying `artificer:ready` again. This adds no
resume machinery or permission to bypass checks or hooks.
