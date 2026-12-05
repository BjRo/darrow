# Darrow Automations for GitHub

This plugin sets up Darrow automations that run in GitHub Actions. Its first
automation is **Artificer**: when someone applies the `artificer:ready` label
to an issue, a workflow runs a Darrow recipe on that issue and reports the pull
request on the issue. The default recipe is
[Ticket to PR](https://github.com/BjRo/darrow/blob/main/plugins/task-recipe/darrow-ticket-to-pr/README.md).

The `setup-artificer` skill installs Artificer in one repository. It writes
`.github/workflows/artificer.yml`, creates the `artificer:ready` and
`artificer:claimed` labels, and guides you through two repository secrets.
Installing the plugin enables nothing; Artificer runs only in a repository
where you set it up and merged the workflow.

## When to use

Use it to set up, reinstall or reconfigure Artificer in a GitHub repository,
including its recipe, plugins, toolchain steps, labels and secrets.

To deliver one ticket from your own session, invoke Ticket to PR directly
instead. Artificer runs only on GitHub-hosted runners. The agent harness, the
coding-agent CLI that runs the recipe, can only be Claude Code for now.

## Hosts and prerequisites

Run `setup-artificer` in Claude Code or Codex, inside a local checkout of the
target repository. It needs:

- Git, Bash and the GitHub CLI (`gh`), signed in to the repository's host.
- Write access to create labels and admin access to list secrets. Without admin
  access, setup still runs and reports both secrets as unknown.
- A Claude subscription and Claude Code, to create the login token with
  `claude setup-token`.
- A GitHub account that can create a fine-grained personal access token for the
  repository. An organization may need to approve the token.
- Optionally `actionlint`, to check the written workflow.

The workflow runs on `ubuntu-latest`. It installs pinned versions of Claude
Code and [T3 Code](https://t3.codes), a command-line layer that starts an agent
session in a chosen harness and returns its result, plus the marketplaces and plugins named in the workflow. Your
repository's own checks need their toolchain on the runner. Setup proposes
toolchain steps and repository Git hook installation in a marked block of the
workflow. It includes hook dependencies and asks you how to install tools that
the runner does not provide.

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

### What triggers a run

Apply `artificer:ready` to an issue. Anyone with triage access or higher can
apply labels. The workflow then:

1. Replaces `artificer:ready` with `artificer:claimed` and comments the run
   link.
2. Checks out the repository with `ARTIFICER_GITHUB_TOKEN`, installs the
   toolchain, T3 Code, Claude Code and the configured plugins. It also writes
   a T3 managed policy that turns off T3 telemetry and T3 Connect (see
   [Safety boundaries](#safety-boundaries)).
3. Runs the recipe with the issue URL through T3 Code. This is the only step
   that knows the harness. Every 30 seconds it polls for new messages. The
   progress log shows each message in full, with the time of the poll that
   first saw it. It prints the initial prompt once and labels later user
   messages `▶ you:`. Status lines (`·`) show the status and item count when
   the status changes, after a quiet interval, and once at the end.
4. If the agent returns no typed result, asks the same thread for its final
   result. Without a PR it asks immediately. With a PR it first waits for required checks, or for all its checks when the repository requires none. It
   waits at most 60 minutes. It then tells the same session whether the checks
   passed, failed or are still running, and asks for its final result. The job
   log follows this turn too. A typed `blocked` result skips the CI wait.
5. Lists the subagents the run started, in the job log and the run summary.
   When `ARTIFICER_TRANSCRIPT_DAYS` is above 0, it uploads the agent's full
   transcripts as a run artifact (see [Safety boundaries](#safety-boundaries)).
6. Comments the pull request URL, or the failure reason with the run link.

Set `ARTIFICER_QUIET_SECONDS` under `env:` in the workflow to change the quiet
interval (default `300` seconds). New messages reset the timer. While the
thread stays quiet, reminders print at that interval rather than every poll.
The progress log is for scanning a live run; the transcript artifact retains
the full record when enabled.

Runs for different issues can run at the same time. A second label on the same
issue waits for the running one; it does not cancel it.

## Expected result

After setup:

- `.github/workflows/artificer.yml` exists in the repository, uncommitted. It
  contains the recipe, marketplaces, plugins and toolchain steps you confirmed.
- Both labels exist.
- A report lists each secret as present, missing or unknown, and warns when an
  `ANTHROPIC_API_KEY` secret exists.

Setup makes no commit, push or pull request.

After a delivered run, the issue has a comment with the pull request URL and
keeps `artificer:claimed`. Commits and the pull request appear under the
account that owns `ARTIFICER_GITHUB_TOKEN`. The pull request's push starts CI.

A blocked delivery preserves implemented work as a draft PR. Its description
starts with `Blocked` and lists unresolved blockers, affected acceptance criteria,
the review report and reviewed SHA. The typed result has `status: blocked`, a
non-null `prUrl` and a one-line `blocker`. It does not count as delivered or wait
for CI. The job stays red, comments "Artificer blocked" with the blocker and draft
URL, and removes `artificer:claimed`. A `blocked` result without a PR URL is an
agent error. Before implementation, `launch_required` reports `failed`; a
readiness question keeps exit 2.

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
  name and never asks for, reads or repeats a value. In the workflow, only
  `t3 serve` receives `CLAUDE_CODE_OAUTH_TOKEN`. The agent gets
  `ARTIFICER_GITHUB_TOKEN` as `GH_TOKEN`. The agent step unsets
  `ANTHROPIC_API_KEY`. `t3 serve` prints a one-time pairing token, so its output
  goes to a file instead of the job log. The agent step also masks that token
  in the log.
- **The job log shows the agent's messages.** Anyone who can read the
  repository's Actions logs can read what the agent wrote, and on a public
  repository that is anyone. GitHub masks both secrets in the log. Every
  physical line of agent text has a `│` prefix, including blank lines and
  lines separated by carriage returns. Text such as `::add-mask::` therefore
  has no effect as a workflow command.
- **Transcripts are off by default.** `ARTIFICER_TRANSCRIPT_DAYS: "0"` uploads
  none. A number above 0 uploads Claude Code's full transcripts, kept for that
  many days. They include file contents, command output and the agent's
  reasoning. Anyone who can read the repository can download them, which on a
  public repository means any signed-in GitHub user. Before the upload, the
  workflow searches them for both secrets, the pairing token, and the Base64
  form of the GitHub token that `actions/checkout` stores. It skips the upload
  when it finds one. Running `setup-artificer` again keeps your value.
- **No T3 telemetry or T3 Connect.** Before `t3 serve` starts, the workflow
  writes a T3 managed policy to `/etc/t3code/policy.json` with `sudo`:
  `{"schemaVersion":1,"organization":"Darrow artificer runner","limits":{"telemetry":false,"connect":false}}`.
  It turns off T3's product telemetry and T3 Connect, T3's remote-access
  service. The agent step stops the run if T3 started without the policy. The
  workflow also sets `DO_NOT_TRACK=1`.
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
- **"the agent is waiting for an answer (exit 2)".** The recipe found an open
  question, often a readiness gap. Answer it in the issue, then apply the label
  again.
- **"No pull request was found for branch …".** The first turn returned no
  result and the checkout branch has no PR. The workflow asks the same thread
  for its result immediately. Inspect that follow-up and the repository branches,
  especially when the agent used another worktree.
- **"Artificer blocked".** Read the draft PR's `Blocked` section for the
  acceptance gap, review report and reviewed SHA. Close or finish the draft
  before applying `artificer:ready` again.
- **"agent error: blocked result requires a pull request".** The agent returned
  an invalid result. Inspect the same-thread follow-up and reconcile any branch
  before retrying. Stops before implementation must report `failed`.
- **"T3 started without the managed policy", or the agent step fails before
  the recipe starts.** T3 exits with code 77 when it rejects
  `/etc/t3code/policy.json`, and the step fails about a minute later because
  `server-runtime.json` is missing. A T3 version that no longer reports the
  policy fails the "started without" check. T3 writes the reason only to
  `t3-serve.log`, which stays off the job log because it holds the pairing
  token; do not print or upload it. This usually follows a change to the `t3@`
  version in `ARTIFICER_CLI_PACKAGES`. Restore the previous version, then
  reproduce on a Linux machine: put the same policy at
  `/etc/t3code/policy.json` and run the new version's `t3 serve`. It prints
  the reason when it refuses to start.
- **"A transcript contains a secret value; skipping the upload."** The agent
  printed a secret, for example by listing its environment or Git config. The
  delivery is unaffected, and GitHub masks the secret in the job log. Rotate
  the secret anyway: it reached the agent's output.
- **The agent reports CI as "still running after 60 minutes".** A check did not
  finish within the wait. The agent decides the result, usually `blocked`, so
  the run fails and names the pull request. Check that pull request's checks,
  then finish it by hand or apply the label again.
- **The job log shows only "waiting for the thread".** T3 has not created the
  recipe's thread yet. When the start fails, the step ends with T3's exit code
  and the failure comment names it.
- **Checks fail because a tool is missing.** Add its setup step to the
  toolchain block in `artificer.yml`, or run `setup-artificer` again and
  replace the workflow.
- **A run failed after it opened a pull request.** Review the pull request.
  Close it and delete its branch, or finish it by hand. Apply the label again
  only after that.

To stop a run, cancel it in the Actions tab. The report step still runs, comments
the failure and removes `artificer:claimed`.

## Development

From the repository root, run the plugin tests with
[actionlint](https://github.com/rhysd/actionlint) installed, or with
`ACTIONLINT` set to its path:

```sh
bash plugins/automation/darrow-automations-github/tests/artificer-template.test.sh
bash plugins/automation/darrow-automations-github/tests/setup-artificer-scripts.test.sh
```

They check the workflow template and the setup scripts against stubbed `gh`,
`git` and `t3` commands. Neither starts a real workflow run.

## License

See [LICENSE](LICENSE).
