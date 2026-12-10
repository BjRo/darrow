# Daily Documentation Drift scope

Inventory every tracked `*.md` file at `git rev-parse HEAD`, using
`git ls-tree -rz --name-only HEAD`. New Markdown belongs to the inventory
automatically. Return exactly one `files` entry per inventory path. Use `checked`
only after assessing every claim; use `gap` with the unresolved evidence otherwise.

Verify current policy against repository guidance and accepted decision records,
behavior against the owning code, configuration and schemas, identity against
manifests, and implementation facts against code and tests. Use this checkout
for current repository sources. Read authoritative external documentation when a
claim depends on facts outside the checkout. Assess historical claims at their
relevant revision, templates against their intended use, and fixtures against
their test purpose. Mark affected files as `gap` when evidence is unavailable.
Preserve supported history and accepted decision records.

Invoke the actual `/darrow-documentation-drift:documentation-drift` recipe with
this scope. Adaptive Goal and Independent Review must be available. Keep the
recipe's exact-draft independent review for higher-consequence claims, complete
paginated duplicate checks against every open issue body, and reconciliation of
uncertain creation. Each issue covers one independently deliverable correction.
File only after complete coverage. Withhold unverified or uncleared drafts.
Record every independently reviewed draft in `draftReviews` with its path,
SHA-256 hash, reviewer, outcome and evidence. A self-review does not qualify.

Filing grants no Artificer admission. Never apply `artificer:ready` or any other
label; admitting an issue to Artificer stays a maintainer decision.

When the invocation says filing is enabled, you may create at most one verified
correction issue in the tracker the invocation names. Count uncertain creates
against that limit and reconcile before retrying. Report confirmed new and
existing links, withheld findings, coverage and review gaps, and unresolved
creation status.

When filing is disabled, tracker access is read-only. Create no issues, comments,
labels, pull requests, commits or pushes. Keep the full tracked inventory.
