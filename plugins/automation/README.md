# Automation

Automation handles admission timing, eligibility and shared capacity under
explicit recurring authority. Task recipes and native sessions retain
engineering execution.

## Choose a plugin

- [Automations for GitHub](darrow-automations-github/README.md) sets up
  Artificer: applying `artificer:ready` to an issue runs a Darrow recipe in
  GitHub Actions and delivers a pull request. It also sets up the daily
  Documentation Drift workflow, which files verified documentation correction
  issues, and Merging, which squash-merges a pull request labelled
  `merge:ready`.

Installing a plugin grants no recurring execution or publication authority.
Each automation runs only in a repository where you set it up. To deliver one
ticket from your own session, use
[Ticket-to-PR](../task-recipe/darrow-ticket-to-pr/README.md).

## Remove the earlier local Artificer

An earlier, local Artificer ran deliveries from a scheduler on your machine.
It is no longer part of Darrow. Before removing an existing installation, use
its installed version to run `darrow-artificer revoke`,
`darrow-artificer unschedule` and `darrow-artificer status`. Reconcile running
deliveries in their original native sessions, or cancel an identified delivery
with `darrow-artificer cancel DELIVERY_UUID`. Revocation and unscheduling do
not stop running deliveries. This repository removal leaves local schedules,
state, worktrees and published effects intact.

See the [plugin catalog](../../docs/choosing-plugins.md) to choose by task.
