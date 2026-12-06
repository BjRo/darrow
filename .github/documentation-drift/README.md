# Validate and enable daily Documentation Drift

Scheduled filing is disabled by the committed `SCHEDULED_FILING_ENABLED: 'false'`
gate in [the workflow](../workflows/documentation-drift.yml). Scheduled
runs scan with read-only tracker access until the gate is enabled. Manual dispatch always validates
with the read-only Actions token. The PAT is passed only to enabled scheduled
filing. The workflow never changes Artificer admission labels.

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
complete inventory coverage, no issue creation, and a rejected validation draft
with its exact path and SHA-256 hash. In the runner's `provider_subagents`
observations, verify an independent reviewer completed. Match that review's
pinned draft and rejection to `reviewProof`. Agent-reported review text alone
is insufficient. Record the run URL, candidate SHA, checked default revision,
transcript evidence and draft hash in the implementation PR.

A partial scan or unavailable reviewer fails validation. Resolve its coverage or
review gaps and rerun. Hosted proof cannot be established by the local reporting
tests. This change contains no hosted proof until a published candidate is run.

## Enable filing

After a maintainer accepts hosted proof for this candidate, change the committed
gate to `'true'` in a reviewed change. The daily invocation then receives the
existing `ARTIFICER_GITHUB_TOKEN` and permission to file at most one independently
deliverable, verified correction in BjRo/darrow. It keeps exact-draft review,
matching against all open issue bodies, and uncertain-write reconciliation from
the recipe. Artificer still requires maintainer admission.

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
