# ADR-0017: Limit automation to authorized admission

Status: Accepted
Date: 2026-11-21
Summary: Limit recurring automation to admitting nominated work under an explicit grant. The original native session owns engineering execution and recovery.

For recovery of an existing installation, see the
[automation README](../../plugins/automation/README.md).

Artificer (2026-12-03): [ADR-0019](ADR-0019-run-the-artificer-agent-step-through-t3-code.md)
records where the GitHub Actions Artificer departs from this decision. On every
failure it releases its claim, and a retry starts a new run instead of resuming
the session. It also sets no repository-wide cap on concurrent runs. ADR-0019
lists the rules that still apply.

Merging (2026-12-05): [ADR-0021](ADR-0021-let-merge-ready-grant-merge-authority-for-one-pull-request.md)
records where the Merging automation departs from this decision. The
`merge:ready` label grants merge authority for one pull request, with branch
protection still enforced. This decision stays in force for issue delivery.

## Context

Recurring delivery needs explicit authority, duplicate prevention and capacity
limits. Reimplementing engineering continuation in the scheduler would create a
second workflow owner and make recovery or uncertain publication harder to reconcile.

## Decision

Automation owns scheduling, eligibility, claims and shared capacity under an
explicit recurring grant. The delivery recipe preserves that grant, and the
original native session owns the goal, implementation, acceptance and completion.

The original native session must provide completion evidence. A PR alone is
insufficient evidence that the original native session completed.

Resume the same session for authorized technical recovery. Missing product intent
requires attention rather than autonomous discovery or an issue-comment answer
loop. Uncertain execution or publication keeps its reservation until reconciled.
Cancellation and revocation do not undo published effects.

## Authority and provenance

Repository fact: this records the shipped admission and native-continuation
boundary in [the pre-cleanup implementation](https://github.com/BjRo/darrow/commit/2258e604793a8b405dd290ea275e9e1a23e7d716).
The maintainer requested retaining useful choices as ADRs on 2026-11-21.

## Consequences

Automation supplies no broader engineering, merge, release or deployment
authority.
