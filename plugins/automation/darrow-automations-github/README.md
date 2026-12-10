# Darrow Automations for GitHub

This plugin sets up Darrow automations that run in GitHub Actions. It has two.

**Artificer**: when someone applies the `artificer:ready` label
to an issue, a workflow runs a Darrow recipe on that issue and reports the pull
request on the issue. The default recipe is
[Ticket to PR](https://github.com/BjRo/darrow/blob/main/plugins/task-recipe/darrow-ticket-to-pr/README.md).

The `setup-artificer` skill installs Artificer in one repository. It writes
`.github/workflows/artificer.yml`, creates the `artificer:ready` and
`artificer:claimed` labels, and guides you through two repository secrets.

**Documentation Drift** runs daily, and on manual dispatch, on the default
branch. It runs the
[Documentation Drift recipe](https://github.com/BjRo/darrow/blob/main/plugins/task-recipe/darrow-documentation-drift/README.md)
over every tracked Markdown file and files at most one verified correction
issue per run. The `setup-documentation-drift` skill writes
`.github/workflows/documentation-drift.yml` and its support files in
`.github/documentation-drift/`, and checks two repository secrets by name.

Installing the plugin enables nothing; each automation runs only in a
repository where you set it up and merged its workflow.

## When to use

Use it to set up, reinstall or reconfigure Artificer in a GitHub repository,
including its recipe, plugins, toolchain steps, labels and secrets. Use it to
set up or reconfigure Documentation Drift, including its schedule, scope,
filing, secrets, runner reference and plugins.

To deliver one ticket from your own session, invoke Ticket to PR directly
instead. To check documentation once from your own session, invoke the
Documentation Drift recipe directly. Artificer runs only on GitHub-hosted runners. The agent harness, the
coding-agent CLI that runs the recipe, can only be Claude Code for now.

## Hosts and prerequisites

Run either setup skill in Claude Code or Codex, inside a local checkout of the
target repository. It needs:

- Git, Bash and the GitHub CLI (`gh`), signed in to the repository's host.
- Write access to create labels and admin access to list secrets. Without admin
  access, setup still runs and reports both secrets as unknown.
- A Claude subscription and Claude Code, to create the login token with
  `claude setup-token`.
- A GitHub account that can create a fine-grained personal access token for the
  repository. An organization may need to approve the token.
- Optionally `actionlint`, to check the written workflow.

Documentation Drift needs admin access only to list secrets, and no labels.
Its filing token needs read and write access to Issues alone.

Both workflows run on `ubuntu-latest`. Each calls the Darrow
[Agent runner](https://github.com/BjRo/darrow/blob/main/actions/agent-runner/README.md),
a GitHub Action that runs the agent session. The runner installs the
[T3 Code](https://t3.codes) and Claude Code versions its release pins, plus
the marketplaces and plugins named in the workflow. T3 Code is a command-line
layer that starts an agent session in a chosen harness and returns its result. Your
repository's own checks need their toolchain on the runner. Each setup proposes
toolchain steps in a marked block of its workflow and asks you how to install
tools that the runner does not provide. Artificer setup also proposes steps that
install the repository's Git hook dependencies and enable its hooks on the
runner; Documentation Drift makes no commits and needs none.

## Installation

Install `darrow-automations-github@darrow` using the
[host installation and update instructions](https://github.com/BjRo/darrow/blob/main/docs/installing-plugins.md).
The runner does not need this plugin. It installs the recipe's plugins itself.

## Usage

In the target repository, ask for the setup:

```text
Set up Artificer in this repository.
```

To invoke it explicitly, use `/darrow-automations-github:setup-artificer` in
Claude Code or `$setup-artificer` in Codex.

Setup asks you to confirm each value. It proposes
`/darrow-ticket-to-pr:ticket-to-pr` as the recipe. It takes marketplaces and
plugins from the repository's own Claude Code settings, and falls back to the
Darrow plugins that the default recipe calls. It also shows the toolchain steps
it detected. When you rerun setup and replace the workflow, you can keep its
existing toolchain block unchanged. For each missing secret, it gives you commands to run in your own
terminal:

- `CLAUDE_CODE_OAUTH_TOKEN`: run `claude setup-token`, then
  `gh secret set CLAUDE_CODE_OAUTH_TOKEN`.
- `ARTIFICER_GITHUB_TOKEN`: a fine-grained personal access token for this
  repository only, with read and write access to Contents, Issues and Pull
  requests. Set it with `gh secret set ARTIFICER_GITHUB_TOKEN`.

Review the workflow, commit it and merge it to the default branch. GitHub runs
issue workflows only from the default branch.

### Runner reference and re-pinning

The workflow calls the Agent runner at
`BjRo/darrow/actions/agent-runner@runner-v0.1`. That floating tag moves only to
tested, backward-compatible fixes, so fixes reach your workflow without an edit.
To upgrade only on purpose, pin an exact tag such as `@runner-v0.1.0` or a full
commit SHA on every `uses:` line of the Agent runner steps. The
[runner releases](https://github.com/BjRo/darrow/blob/main/actions/agent-runner/README.md#releases)
explain the choices.

Rerunning setup and replacing the workflow always writes the template's
reference. When it replaces a different one, it prints a `notice:` line that
names the old reference. To keep your pin, edit the `uses:` lines again before
you commit.

### Limits

Optional repository variables set the limits. Set them under Settings, Secrets
and variables, Actions, Variables. They need no change to the workflow, and
rerunning setup leaves them alone.

| Variable                     | Default | Meaning                                 |
| ---------------------------- | ------- | --------------------------------------- |
| `ARTIFICER_TIMEOUT_MINUTES`  | 240     | Job timeout.                            |
| `ARTIFICER_DEADLINE_MINUTES` | 220     | Session deadline across all turns.      |
| `ARTIFICER_MAX_FOLLOW_UPS`   | 3       | CI rounds after the first turn, 0 to 5. |
| `ARTIFICER_CI_WAIT_MINUTES`  | 60      | Longest wait for CI in one round.       |

Each value must be a whole number. The deadline must be at least 10 minutes
under the timeout, so the result is still reported. The workflow checks the
values before it claims the issue. A refused value ends the run with an
"Artificer did not start" comment and leaves the issue unclaimed.

### What triggers a run

Apply `artificer:ready` to an issue. Anyone with triage access or higher can
apply labels. The workflow then:

1. Replaces `artificer:ready` with `artificer:claimed` and comments the run
   link.
2. Checks out the repository with `ARTIFICER_GITHUB_TOKEN` and installs the
   toolchain.
3. Starts the recipe with the issue URL through the Agent runner. The runner
   installs T3 Code, Claude Code and the configured plugins, then streams the
   agent's messages to the job log.
4. If a turn ends without a typed result, runs a CI round: it waits for the
   required checks on the pull request, or for all its checks when the
   repository requires none. It waits at most `ARTIFICER_CI_WAIT_MINUTES`. It
   then tells the same session whether the checks passed, failed or are still
   running. After a failure the agent may repair and push, then end its turn
   for another round. Up to `ARTIFICER_MAX_FOLLOW_UPS` rounds run; the
   workflow has five written out.
5. When `ARTIFICER_TRANSCRIPT_DAYS` is above 0, the runner uploads the agent's
   full transcripts as a run artifact (see
   [Safety boundaries](#safety-boundaries)).
6. Comments the pull request URL, or the failure reason with the run link and
   any transcript link.

Runs for different issues can run at the same time. A second label on the same
issue waits for the running one; it does not cancel it.

### Documentation Drift

In the target repository, ask:

```text
Set up Documentation Drift in this repository.
```

To invoke it explicitly, use
`/darrow-automations-github:setup-documentation-drift` in Claude Code or
`$setup-documentation-drift` in Codex.

Setup explains any existing installation first: its schedule in UTC, the scope
in `scope.md`, filing, secret names and Agent runner reference. A fresh
installation defaults to:

- every tracked Markdown file on the default branch, daily at 06:23 UTC;
- filing enabled, so the first complete scan may file one issue;
- secrets `CLAUDE_CODE_OAUTH_TOKEN` and `ARTIFICER_GITHUB_TOKEN`, or another
  GitHub secret you name for either;
- the floating runner reference `runner-v0.1`;
- the recipe plugin with its goal coordinator (Adaptive Goal) and its
  independent reviewer (Independent Review), from the Darrow marketplace.

A rerun keeps the existing runner pin, secret names, toolchain block,
plugins, model, limits, schedule, scope and filing setting. Setup shows the
exact diff before it replaces a file or upgrades the runner reference, and
writes only after you approve. A workflow it does not recognize is replaced
only after you decide to replace it whole.

To verify the installation after you merge it, dispatch a real run:

```sh
gh workflow run documentation-drift.yml --repo <owner/name> --ref <default-branch>
gh run watch --repo <owner/name>
```

A manual run uses the same scan and filing rules as the schedule. Open the
job summary:

- **Complete scan** passes the check, also with zero findings.
- **Partial coverage** and **Run failed** fail, and name the uncovered files,
  invalid result or unknown filing status.
- **Issue creation** links any new issue. **Draft review evidence** lists each
  independently reviewed draft with its hash, reviewer, outcome and evidence.
  Either says **Unobserved** when its path did not run in this scan. That is
  not a pass for that path; wait for a real correction instead of creating
  one.

To read the reviewers' full reports, set `DRIFT_TRANSCRIPT_DAYS` above 0
before the run and download the transcript artifact. Mind the
[transcript exposure](#safety-boundaries).

## Expected result

After setup:

- `.github/workflows/artificer.yml` exists in the repository, uncommitted. It
  contains the recipe, marketplaces, plugins and toolchain steps you confirmed.
- Both labels exist.
- A report lists each secret as present, missing or unknown, and warns when an
  `ANTHROPIC_API_KEY` secret exists.

After Documentation Drift setup:

- `.github/workflows/documentation-drift.yml` and
  `.github/documentation-drift/scope.md`, `result.schema.json` and
  `report.sh` exist, uncommitted.
- A report lists each secret as present, missing or unknown.

Neither setup makes a commit, push or pull request.

After a delivered run, the issue has a comment with the pull request URL and
keeps `artificer:claimed`. Commits and the pull request appear under the
account that owns `ARTIFICER_GITHUB_TOKEN`. The pull request's push starts CI.

A blocked delivery preserves implemented work as a draft PR. Its description
starts with `Blocked` and lists unresolved blockers, affected acceptance criteria,
the review report and reviewed SHA. The typed result has `status: blocked`, a
non-null `prUrl` and a one-line `blocker`. It does not count as delivered or wait
for CI. The job stays red, comments "Artificer blocked" with the blocker and draft
URL, and removes `artificer:claimed`. A `blocked` result without a PR URL is an
agent error. Before implementation, `launch_required` reports `failed`.

Artificer runs the Agent runner with questions turned off: the workflow does
not set `allow-questions`, whose default is `false`. A readiness question
before implementation therefore does not end the run as `waiting`, and no pull
request exists. Instead the issue gets one of these `Artificer failed:`
comments:

- "the agent returned no result" or "the agent returned no result after N CI
  round(s)", when no typed result arrives;
- "the agent reported failed", followed by the result's `blocker` when it has
  one;
- "agent error: blocked result requires a pull request", when the agent
  returns `blocked` with its question but no pull request.

Find the question text in the `blocker` of a "the agent reported failed"
comment, in the job log, or in the uploaded transcripts when
`ARTIFICER_TRANSCRIPT_DAYS` is above 0.

After a failed run, the issue has a comment with the reason, the run link and
any pull request the run opened. The workflow removes `artificer:claimed`, so
the issue has neither Artificer label.

## Safety boundaries

- **Who can start a run.** Triage access is the only gate; the workflow has no
  sender allowlist. Every run uses your token and your Claude subscription.
  Keep triage access to people you trust.
- **Issue text is input to the agent.** The recipe reads the issue and its
  comments, which anyone who can comment may have written. Apply the label only
  to issues whose content you trust.
- **Secrets.** You set both secrets yourself. The setup skill checks them by
  name and never asks for, reads or repeats a value. In the workflow, only the
  Agent runner's `t3 serve` receives `CLAUDE_CODE_OAUTH_TOKEN`. The agent gets
  `ARTIFICER_GITHUB_TOKEN` as `GH_TOKEN`. The workflow passes no
  `ANTHROPIC_API_KEY`. The runner keeps the pairing token that `t3 serve`
  prints out of the job log and masks it.
- **The job log shows the agent's messages.** Anyone who can read the
  repository's Actions logs can read what the agent wrote, and on a public
  repository that is anyone. GitHub masks both secrets in the log. The runner
  prefixes agent text, so text such as `::add-mask::` has no effect as a
  workflow command.
- **Transcripts are off by default.** `ARTIFICER_TRANSCRIPT_DAYS: "0"` uploads
  none. A number above 0 uploads Claude Code's full transcripts, kept for that
  many days. They include file contents, command output and the agent's
  reasoning. Anyone who can read the repository can download them, which on a
  public repository means any signed-in GitHub user. Before the upload, the
  runner searches them for the credentials, the pairing token, and the Base64
  form of the GitHub token that `actions/checkout` stores. It skips the upload
  when it finds one. Running `setup-artificer` again keeps your value.
- **No T3 telemetry or T3 Connect.** The Agent runner writes a T3 managed
  policy to `/etc/t3code/policy.json` with `sudo`. It turns off T3's product
  telemetry and T3 Connect, T3's remote-access service, and T3 refuses to
  start if it rejects the policy. The workflow and the runner also set
  `DO_NOT_TRACK=1`.
- **What a run may change.** The agent can do what the token allows in this
  repository. The recipe sets the delivery's own limits; Ticket to PR pushes one
  branch and opens one pull request, and never merges. Without the Workflows
  permission on the token, a run cannot change files under
  `.github/workflows/`. Label and comment steps use the workflow's own
  `GITHUB_TOKEN` with read access to contents and write access to issues.
- **Failure releases the claim.** On every failure the workflow removes
  `artificer:claimed`, even when a pull request exists. A retry is a new run;
  there is no resume. Reconcile any branch or pull request the failure comment
  names before you apply `artificer:ready` again.
  [ADR-0019](https://github.com/BjRo/darrow/blob/main/docs/decisions/ADR-0019-run-the-artificer-agent-step-through-t3-code.md)
  records this choice and its departure from ADR-0017.

### Documentation Drift boundaries

- **Who can start a run.** The schedule, and anyone with write access through
  manual dispatch. Each run uses your Claude subscription.
- **Filing.** With `DRIFT_FILING_ENABLED: "true"`, a complete scan may create
  one issue with the filing token, after duplicate checks against every open
  issue and independent review of higher-consequence drafts. Set it to
  `"false"` for read-only tracker access with the workflow's own token.
- **No admission.** The workflow never applies `artificer:ready`. You decide
  which filed issues Artificer delivers.
- **Default branch only.** The job runs only on the default branch and checks
  out its sources without persisted credentials.
- **Transcripts** follow the Artificer rules above, through
  `DRIFT_TRANSCRIPT_DAYS`, default 0.

## Troubleshooting

- **Applying the label starts no run.** Merge `artificer.yml` to the default
  branch. Check the label name and that Actions are enabled.
- **Setup reports the secrets as unknown.** Listing secrets needs admin access.
  Ask an admin to check the secret names or to run setup.
- **Setup warns about `ANTHROPIC_API_KEY`.** The workflow does not pass it to
  the agent. Remove the secret unless another workflow needs it.
- **The run fails at checkout or when pushing.** `ARTIFICER_GITHUB_TOKEN` is
  missing, expired, unapproved or lacks a permission. Create a new token and
  set the secret again.
- **Commits carry a `Co-Authored-By: Claude` trailer.** The repository's
  `.claude/settings.json` doesn't set `attribution`, so Claude Code asks for
  the trailer. The workflow writes no attribution setting of its own. Check in
  `{ "attribution": { "commit": "", "pr": "", "sessionUrl": false } }` to turn
  it off for Artificer and local sessions alike.
- **The agent cannot log in to Claude.** Run `claude setup-token` and set
  `CLAUDE_CODE_OAUTH_TOKEN` again. The token lasts about one year.
- **"Artificer did not start".** A limit variable has a value the workflow
  refuses. The comment names it. Correct the variable, then apply the label
  again.
- **"the agent asked a question that no one can answer during a run".** This
  comment appears only in workflows that set `allow-questions: true`; the
  shipped workflow leaves questions off. The comment quotes the question, often
  a readiness gap. Answer it on the issue, then apply the label again.
- **"the agent returned no result" or "the agent returned no result after N CI
  round(s)".** The agent ended without a typed result, before CI or after
  every allowed CI round. If a pull request exists, review it and its checks,
  and raise `ARTIFICER_MAX_FOLLOW_UPS`, up to 5, if the recipe needs more
  rounds. If no pull request exists, the agent may have stopped before
  implementation with a readiness question. Check the job log, or the
  transcripts when enabled, for the question. Answer it on the issue, then
  apply `artificer:ready` again.
- **"Artificer blocked".** Read the draft PR's `Blocked` section for the
  acceptance gap, review report and reviewed SHA. Close or finish the draft
  before applying `artificer:ready` again.
- **"agent error: blocked result requires a pull request".** The agent returned
  `blocked` without a pull request. Stops before implementation should report
  `failed`, but with questions off an agent may return `blocked` with its
  readiness question instead. No pull request exists to review. Check the job
  log, or the transcripts when enabled, for the question. Answer it on the
  issue, reconcile any branch, then apply `artificer:ready` again.
- **"the agent run failed: …".** The Agent runner failed, for example because
  the session deadline passed or T3 did not start. The comment gives the
  runner's reason. A deadline failure means the recipe needs more time: raise
  `ARTIFICER_DEADLINE_MINUTES`, and `ARTIFICER_TIMEOUT_MINUTES` with it. For
  other failures, see the
  [Agent runner](https://github.com/BjRo/darrow/blob/main/actions/agent-runner/README.md)
  and its release notes, or pin an earlier runner reference.
- **"A transcript contains a secret value; skipping the upload."** The agent
  printed a secret, for example by listing its environment or Git config. The
  delivery is unaffected, and GitHub masks the secret in the job log. Rotate
  the secret anyway: it reached the agent's output.
- **The agent reports CI as "still running after N minutes".** A check did not
  finish within `ARTIFICER_CI_WAIT_MINUTES`. The agent decides the result, usually `blocked`, so
  the run fails and names the pull request. Check that pull request's checks,
  then finish it by hand or apply the label again.
- **Checks fail because a tool is missing.** Add its setup step to the
  toolchain block in `artificer.yml`, or run `setup-artificer` again and
  replace the workflow.
- **A run failed after it opened a pull request.** Review the pull request.
  Close it and delete its branch, or finish it by hand. Apply the label again
  only after that.

Documentation Drift:

- **A dispatched run is skipped.** Dispatch it on the default branch.
- **"filing is enabled but its GitHub token secret is empty or missing".** Set
  the filing secret the workflow names, or set `DRIFT_FILING_ENABLED` to
  `"false"`.
- **Partial coverage.** The summary lists the files without a checked status
  and the gaps. Correct the cause, such as a missing tool in the toolchain
  block, then dispatch again.
- **"Issue creation status is unknown".** Reconcile all open issues for a
  drift issue the run may have created before you dispatch again.
- **Setup refuses to write.** It needs your approval of the diff it showed, or
  your decision to replace an unfamiliar workflow.

To stop an Artificer run, cancel it in the Actions tab. The report step still runs, comments
the failure and removes `artificer:claimed`.

## Development

From the repository root, run the plugin tests with
[actionlint](https://github.com/rhysd/actionlint) 1.7.11 or later installed,
or with `ACTIONLINT` set to its path:

```sh
bash plugins/automation/darrow-automations-github/tests/artificer-template.test.sh
bash plugins/automation/darrow-automations-github/tests/setup-artificer-scripts.test.sh
bash plugins/automation/darrow-automations-github/tests/setup-documentation-drift.test.sh
```

They check the workflow templates, the setup scripts and the drift reporter
against fixture repositories outside this checkout and stubbed `gh`, `git`,
`timeout` and `sleep` commands. None starts a real workflow run.

## License

See [LICENSE](LICENSE).
