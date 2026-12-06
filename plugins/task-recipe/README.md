# Task recipes

Task recipes are independently installable, explicitly invoked delivery
envelopes. They preserve the originating request and permissions. A recipe
executes its procedure directly or delegates bounded work to a compatible
orchestration capability. Recipes do not add a controller, queue, ledger, durable state, or implicit activation.

## Choose a plugin

- [Ticket to PR](darrow-ticket-to-pr/README.md) packages one exact ticket as a new-branch implementation and one-PR request.
- [Merge PR](darrow-merge-pr/README.md) updates one PR and squash-merges its verified head into the default branch.
- [Documentation Drift](darrow-documentation-drift/README.md) checks named documentation against authoritative sources and files one verified ticket per correction.

See the [plugin catalog](../../docs/choosing-plugins.md) to choose by task, or
the [documentation hub](../../docs/README.md) for setup and troubleshooting.
