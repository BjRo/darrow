# ADR-0019: Run the Artificer agent step through T3 Code

Status: Accepted
Date: 2026-12-03
Summary: Run Artificer's agent step through T3 Code so that only that step knows the harness; swap only that step to `claude-code-action` if T3 cannot run on a runner. On failure, Artificer always releases its claim, which departs from ADR-0017.
Departs from: ADR-0017, for Artificer's failure path

## Context

Artificer is the GitHub Actions workflow in
[`darrow-automations-github`](../../plugins/automation/darrow-automations-github/README.md).
When someone applies `artificer:ready` to an issue, it runs a Darrow recipe on
that issue and reports the pull request on the issue.

The workflow needs one step that runs an agent harness. Three ways were
investigated in [#385](https://github.com/BjRo/darrow/issues/385):

- **A shared harness layer in Darrow.** Not viable: Claude Code, Codex and
  other harnesses differ too much in plugin loading, login and skill dispatch
  ([#386](https://github.com/BjRo/darrow/issues/386#issuecomment-7374728042)).
- **`claude-code-action`.** Its documentation and source show that it can run
  `ticket-to-pr`, but no live run tested it. Its GitHub App token expires after
  one hour without refresh, and the action ties the workflow to Claude
  ([#387](https://github.com/BjRo/darrow/issues/387#issuecomment-7374736255)).
- **T3 Code as the cross-harness layer.** `t3 thread start … --wait --json`
  runs the real Claude Code and Codex CLIs with Darrow plugins and explicit-only
  skills. The CLI is young, and T3 adds its own instructions and tools
  ([#391](https://github.com/BjRo/darrow/issues/391#issuecomment-7381614770)).

A trial on `ubuntu-latest` ran T3 headless with a Claude subscription token and
a fine-grained personal access token. It reached an open pull request with
green CI. It also showed that T3's pull-request watch can end the run before CI
finishes, without a typed result
([#392](https://github.com/BjRo/darrow/issues/392#issuecomment-7383189158)).

## Decision

Artificer's agent step runs through T3 Code. The workflow starts `t3 serve`,
then runs:

```sh
t3 thread start . "<recipe> <issue-url>" --provider <provider> --model <model> \
  --wait --json --output-schema <schema>
```

Only this step knows the harness. Every other step stays harness-neutral: the
label swap, the comments, the per-issue concurrency group and the label
condition. Exit code 1 (failure) and exit code 2 (waiting for a human) both
count as failure
([#388](https://github.com/BjRo/darrow/issues/388#issuecomment-7382214274)).

When the first turn returns without a result, the workflow waits for required
checks with `gh pr checks <pr> --watch --required`. It then asks the same
thread for the result with `t3 thread send`. The original session keeps
ownership of completion, as ADR-0017 requires
([#395](https://github.com/BjRo/darrow/issues/395#issuecomment-7383546533)).
When the repository requires no checks, the workflow waits for all of the pull
request's checks instead. It waits at most 60 minutes and tells the session
whether the checks passed, failed or are still running, or that none were
reported ([#417](https://github.com/BjRo/darrow/issues/417)).

If T3 cannot run headless on a GitHub runner, the fallback swaps only the agent
step to `claude-code-action`. The bookkeeping steps stay unchanged.

One plugin holds the workflow template and one setup skill, `setup-artificer`.
The skill asks which harness to set up and offers only Claude for now.

### Departure from ADR-0017

[ADR-0017](ADR-0017-limit-automation-to-authorized-admission.md) says that
uncertain execution or publication keeps its reservation until reconciled, and
that recovery resumes the same session. Artificer departs from both:

- On every failure, the workflow comments the reason and removes
  `artificer:claimed`, even when a pull request already exists. Failure covers
  agent exit 1 or 2, a missing pull request, a missing or non-`delivered`
  result, and a failed or cancelled job.
- A retry is a new run. A person reconciles any branch or pull request by hand,
  then applies `artificer:ready` again. The runner and its session are gone, and
  Artificer has no resume or recovery machinery.

The `artificer:claimed` label therefore means "a run is in progress", not "work
is reserved until reconciled". The failure comment names the pull request when
one exists, so the person who retries sees what to reconcile first.

These ADR-0017 rules still hold: the label is the explicit grant, the per-issue
concurrency group prevents duplicate runs, and a pull request alone is no
evidence of completion, because the run needs the session's typed `delivered`
result. Shared capacity stays minimal: Artificer has no repository-wide cap on
concurrent runs, as decided in [#385](https://github.com/BjRo/darrow/issues/385).

## Alternatives considered

- **`claude-code-action` as the agent step.** Documented to work, but it ties
  the agent step to Claude and needs the personal access token as a workaround
  for its one-hour App token. It stays the fallback.
- **A Darrow harness layer.** It would port plugin loading, login and dispatch
  for each harness into Darrow.
- **Keep `artificer:claimed` after a failure.** This matches ADR-0017, but a
  person would have to remove the stale claim before every retry. The maintainer
  chose the simpler rule: the failure comment carries what needs reconciling.

## Authority and provenance

- **Maintainer decisions, 2026-12-03:** the layout and T3 agent step
  ([#388](https://github.com/BjRo/darrow/issues/388#issuecomment-7382214274)),
  the CI follow-up ([#395](https://github.com/BjRo/darrow/issues/395#issuecomment-7383546533))
  and the failure rule in the Notes of [#385](https://github.com/BjRo/darrow/issues/385):
  "the workflow comments and removes `artificer:claimed`. Retry means
  re-applying `artificer:ready`. No resume or recovery machinery".
- **Maintainer decision during [#398](https://github.com/BjRo/darrow/issues/398):**
  keep that failure rule and record the ADR-0017 departure here. See the review
  notes of [#403](https://github.com/BjRo/darrow/pull/403).
- **Repository fact:** the workflow template shipped in commit
  [34c31b2](https://github.com/BjRo/darrow/commit/34c31b2ca3a7157aa9de1c482331aecca8c6e84d)
  and its setup skill in commit
  [5071738](https://github.com/BjRo/darrow/commit/50717387235a8c4192defb503e803542317db34f).

## Consequences

- The workflow owns what `claude-code-action` would have done: installing
  plugins, logging in the harness, and keeping T3's one-time pairing token out
  of the job log.
- Artificer depends on a young CLI, pinned to an exact T3 version in the
  workflow.
- Another harness needs only a new agent step and a setup choice, not a new
  workflow.
- A failed run can leave a branch or pull request behind with no claim on the
  issue. Reconciling it is manual.

## Update, 2026-12-05: the agent step calls the Agent runner

The decision above stands: T3 Code remains the layer, and only the agent step
knows the harness. What changed is where that step's machinery lives.

BjRo/darrow's installed Artificer workflow now calls the
[Agent runner](../../actions/agent-runner/README.md) composite action at
`BjRo/darrow/actions/agent-runner@runner-v0.1`. The runner release now pins T3
and Claude Code, writes the managed policy, keeps the pairing token out of
the log, streams the session and collects transcripts. Before, the workflow
did all of that itself.

The single CI follow-up became up to five written-out CI rounds. Each round
waits for CI and sends the outcome to the same session. Repository variables
set the job timeout, the session deadline, the number of rounds and the
longest CI wait. The claim, the failure rule and the ADR-0017 departure above
are unchanged.

Decided in
[Define Artificer migration and runner rollout](https://github.com/BjRo/darrow/issues/446#issuecomment-7440542884).
The installed workflow moved first, in
[Migrate BjRo/darrow's Artificer to the Agent runner](https://github.com/BjRo/darrow/issues/452).
The `setup-artificer` template follows in
[Migrate the setup-artificer template to the Agent runner](https://github.com/BjRo/darrow/issues/453).
