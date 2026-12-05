# ADR-0021: Let `merge:ready` grant merge authority for one pull request

Status: Accepted
Date: 2026-12-05
Summary: The `merge:ready` label lets the Merging automation merge one PR into the default branch, with branch protection still enforced. The grant covers PRs from interactive sessions and from Artificer alike, which departs from ADR-0017.
Departs from: ADR-0017, for merging labelled pull requests

## Context

[ADR-0017](ADR-0017-limit-automation-to-authorized-admission.md) limits
automation to admitting nominated work. Its automation supplies no merge
authority, so every pull request waits for a person to merge it, even when it
only needs its branch updated and CI to pass again.

**Merging** is the automation that takes a pull request labelled `merge:ready`
to a squash merge into the default branch. When the default branch has moved,
Merging first **updates the branch**: it merges the latest default branch into
the pull request and resolves conflicts while keeping the pull request's
intent. "Reintegration" is the retired name for this automation.

## Decision

Applying `merge:ready` to a pull request grants Merging the authority to merge
that one pull request. The grant covers pull requests from interactive sessions
and from Artificer alike. It covers no other pull request, and removing the
label withdraws it: Merging then never merges, though commits it already pushed
stay in place.

Branch protection still applies. Merging pushes without force, merges only when
every check is green on the exact head commit, and uses the squash merge the
ruleset allows, bound to that head with `--match-head-commit`. When it cannot
finish safely, it swaps `merge:ready` for `merge:blocked` and comments the
reason. Only people with triage permission can apply either label.

ADR-0017 stays in force for issue delivery. Artificer still gains no merge
authority of its own; a person grants it per pull request through the label.

## Authority and provenance

The maintainer settled these choices on 2026-12-05 in
[the #426 resolution](https://github.com/BjRo/darrow/issues/426#issuecomment-7436488546),
which also records Merging's run rules and stop conditions.
[#440](https://github.com/BjRo/darrow/issues/440) records this decision.

## Consequences

A labelled pull request can land without a person pressing merge. The label is
the explicit, revocable, per-pull-request grant that ADR-0017 requires for any
authority beyond admission. Draft pull requests, including Artificer's blocked
deliveries, are not merged.
