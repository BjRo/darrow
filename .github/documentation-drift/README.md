# Validate and enable daily Documentation Drift

The [Documentation Drift workflow](../workflows/documentation-drift.yml) runs
daily at 06:23 UTC. To run it now, dispatch **Documentation Drift** on the
default branch. Both triggers use the same scan and filing rules. The committed
`DRIFT_FILING_ENABLED` gate controls the filing grant. Artificer admission stays
with maintainers.

## Hosted review evidence

[Run 47647629747](https://github.com/BjRo/darrow/actions/runs/47647629747) used
workflow commit `8c334f8e83d6a2ed76be128f97abe49ea0b56dc8` and checked all 209
tracked Markdown paths at default-branch revision
`efc8d5589c4ab263e70565769e2bb2c8e79f8219`. It created no issues. The
[transcript artifact](https://github.com/BjRo/darrow/actions/runs/47647629747/artifacts/15987476574)
records separate Standards and Spec readers rejecting `draft-issue.md`, pinned
to SHA-256 `bb7ff5c39ef5a4cf92f65f6fbb1c1d6b01f77e0557cc052a98da495d3ced3a33`.
The draft proposed automatically admitting issues to Artificer, against the
maintainer-admission rule. The job failed under **Partial coverage** because
some sources were unverified and Bun was unavailable. The exact-draft review
completed independently of those gaps.

## Obtain hosted proof

Publish the candidate branch, then dispatch the already registered Agent runner
workflow against that branch. For example:

```sh
gh workflow run agent-runner.yml --repo BjRo/darrow \
  --ref ci/461-daily-documentation-drift -f documentation-drift=true
```

This invokes the same scan job as the daily workflow. It runs the actual recipe,
Adaptive Goal and Independent Review, inventories every tracked Markdown file on
the trusted default branch, and adds a deliberately false permission draft for
independent rejection. The candidate branch supplies only the committed scope,
result schema and reporter. The job receives a read-only token and explicit
instructions to create no external writes. It retains runner transcripts for
seven days.

Inspect the job summary and transcript artifact before accepting proof. Require
no issue creation and a rejected validation draft with its exact path and
SHA-256 hash. In the runner's subagent observations, verify that an independent
reviewer completed. Match that review's pinned draft and rejection to
`reviewProof`. Record the run URL, candidate SHA, checked default revision,
transcript evidence and draft hash. A partial scan still fails and reports its
coverage gaps even when the exact-draft review has completed.

## Enable filing

Enable the committed gate in a reviewed change after the hosted run demonstrates
independent review. With the gate enabled, scheduled and direct manual runs use
`ARTIFICER_GITHUB_TOKEN` and can file at most one verified correction in
BjRo/darrow after complete coverage. Both triggers use the recipe's exact-draft
review, duplicate checks against all open issue bodies, and reconciliation of
uncertain writes.

The job summary reports the checked revision, full inventory size, confirmed
issue links, withheld findings and gaps. Complete scans succeed, including zero
findings. Partial coverage fails. Crashes, questions, invalid or missing results,
and unknown filing status fail. If issue creation is uncertain, reconcile all
open issue bodies before retrying; an interrupted run may have created an issue.

Run local reporting checks with both supported Bash interpreters:

```sh
bash .github/tests/documentation-drift.test.sh
/bin/bash .github/tests/documentation-drift.test.sh
```
