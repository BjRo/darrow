---
name: setup-documentation-drift
description: Install the daily Documentation Drift workflow in a GitHub repository, so GitHub Actions checks its Markdown against authoritative sources and files at most one verified correction issue per run. Use to set up, reinstall or reconfigure its schedule, scope, filing, secrets, runner or plugins.
---

# Set up Documentation Drift

Documentation Drift is a GitHub Actions workflow. Every day, and on manual
dispatch, it runs the `/darrow-documentation-drift:documentation-drift` recipe
on the default branch. The recipe checks every tracked Markdown file against
its sources and, with filing enabled, files at most one verified correction
issue. An independent reviewer clears higher-consequence drafts before filing.
The workflow calls the Darrow Agent runner, a GitHub Action that runs the agent
session in T3 Code.

This skill prepares one target repository: the Git checkout you are in. It
writes `.github/workflows/documentation-drift.yml` and, in
`.github/documentation-drift/`, `scope.md`, `result.schema.json` and
`report.sh`. It needs no Artificer installation. The maintainer reviews,
commits and merges the files. Leave them uncommitted, with no push and no pull
request.

Secret values belong to the maintainer alone. The maintainer runs every
`gh secret set` command in their own terminal. Check secrets by name with the
bundled `check-secrets` script. If a token value appears in the conversation,
tell the maintainer to create a new token and set that one instead, and never
repeat the value.

`<skill-dir>` below is the directory that holds this file. Run the bundled
scripts from the repository root. They print absolute paths. Relay a script
error and stop the affected step, except where a step says otherwise.

## 1. Check the target

Run `git rev-parse --show-toplevel`,
`gh repo view --json nameWithOwner,defaultBranchRef,viewerPermission` and:

```sh
bash "<skill-dir>/scripts/render-installation" inspect
```

- Outside a Git checkout or a GitHub repository: say so and stop.
- `viewerPermission` other than `ADMIN`: tell the maintainer that listing
  secrets needs admin access, then continue.
- `installation: familiar`: explain the existing installation in plain words.
  Give the schedule as a time and days in UTC, filing on or off, both secret
  names, the Agent runner reference, model, plugins, limits and transcript
  days. Summarize what `scope.md` checks and any limits it adds. Its values
  are the defaults for every later step.
- `installation: unfamiliar`: the workflow is hand-written or edited beyond
  recognition. Show it and say that setup can only replace it whole. Continue
  only after the maintainer decides to replace it, or stop.

**Complete when:** you know the repository root, its `owner/name` and default
branch, and the maintainer has seen any existing installation explained.

## 2. Choose the harness

Documentation Drift runs Claude, through Claude Code on a Claude subscription.
If the maintainer names another harness, say that only Claude is available
now and stop.

**Complete when:** the maintainer has accepted Claude.

## 3. Choose marketplaces and plugins

Discover marketplaces and plugins exactly as `setup-artificer` step 3 does, in
[its skill file](../setup-artificer/SKILL.md#3-choose-the-recipe-and-plugins),
with this skill's template in place of Artificer's. The fallback list is
`DRIFT_PLUGINS` in `<skill-dir>/assets/documentation-drift.yml`, and the
fallback marketplace is its `DRIFT_MARKETPLACES`. A rerun keeps the existing
lists.

The list must contain `darrow-documentation-drift`, `darrow-adaptive-goal`
and `darrow-review`: the recipe, its goal coordinator and its independent
reviewer. Add any of them that are missing, with `darrow-pstack` and
`darrow-matt-pocock`, which they call.

**Complete when:** the maintainer has confirmed at least one marketplace and a
plugin list with the three required plugins.

## 4. Detect the toolchain

The recipe checks claims against code and tests, so it may run the
repository's checks. Detect toolchain steps as `setup-artificer` step 4 does,
with [its toolchain reference](../setup-artificer/references/toolchains.md),
and write them at column 0 to a file outside the repository. Git hooks do not
matter here, because the scan makes no commits. The workflow already sets up
uv for the independent reviewer.

A rerun keeps the existing toolchain block unless the maintainer wants new
steps. No detected toolchain: write no file; the block keeps its commented
example.

**Complete when:** the maintainer confirmed the toolchain steps, kept the
existing block, or accepted the example block.

## 5. Choose the settings

Propose each value, with the existing installation's value on a rerun:

- **Schedule.** Fresh default `23 6 * * *`, daily at 06:23 UTC.
- **Scope.** Fresh default: every tracked Markdown file on the default branch,
  from the bundled `scope.md`. A rerun keeps `scope.md` as it is. To narrow or
  extend the scope, the maintainer edits `scope.md` after setup. Resetting it
  to the bundled default needs `--reset-scope`.
- **Filing.** Fresh default `true`: the first complete scan may file one
  issue. `false` keeps tracker access read-only.
- **Secret names.** Defaults `CLAUDE_CODE_OAUTH_TOKEN` and
  `ARTIFICER_GITHUB_TOKEN`. The maintainer may name another GitHub secret for
  either token, for example to keep the filing token apart from Artificer's.
- **Agent runner reference.** Fresh default: the template's floating minor
  tag, `BjRo/darrow/actions/agent-runner@runner-v0.1`, which takes tested,
  backward-compatible fixes. A rerun keeps the existing pin. Propose the
  template's reference only as an upgrade the maintainer approves.
- **Model, limits and transcripts.** Defaults `claude-opus-5-5`, a 240-minute
  job timeout, a 220-minute session deadline, and 0 transcript days. Transcripts
  hold the reviewers' reports and file contents, and anyone who can read the
  repository can download them.

**Complete when:** the maintainer has confirmed every value.

## 6. Show the diff and write

Pass only values that differ from the defaults step 5 started from:

```sh
bash "<skill-dir>/scripts/render-installation" plan [--schedule "<cron>"] \
  [--filing true|false] [--claude-secret <name>] [--github-secret <name>] \
  [--runner <reference>] [--model <model>] [--marketplaces "<source> ..."] \
  [--plugins "<name@marketplace> ..."] [--timeout <minutes>] \
  [--deadline <minutes>] [--transcript-days <days>] [--toolchain <steps-file>] \
  [--reset-scope]
```

`plan` prints the unified diff and changes nothing. Show the complete diff
whenever it changes an existing file, and explain each hunk, especially a
changed `uses:` reference, filing setting, secret name or dropped edit. Ask for
approval.

Then run `write` with the same options:

- Only new files, or no changes: run it without approval flags.
- The maintainer approved the shown diff of a familiar installation: add
  `--replace`.
- The maintainer decided in step 1 to replace an unfamiliar workflow and
  approved its diff: add `--replace-unfamiliar`.

Without approval, `write` refuses with exit code 1 and changes nothing. Exit
code 2 means an invalid value; correct it with the maintainer and plan again.
If `actionlint` is installed, run it on the workflow and fix toolchain steps it
rejects.

**Complete when:** `write` printed `wrote:`, `unchanged:` or `kept:` for each
file, and you relayed every `notice:` line.

## 7. Check the secrets

```sh
bash "<skill-dir>/scripts/check-secrets" --repo <owner/name> \
  --claude-secret <name> --github-secret <name>
```

Guide only the secrets it reports missing, with steps for the maintainer's own
terminal:

- **Claude token.** Run `claude setup-token`, then
  `gh secret set <claude-secret> --repo <owner/name>` and paste the token at
  the prompt. It lasts about one year. Only the runner's `t3 serve` receives it.
- **GitHub token.** A fine-grained personal access token for this repository
  only, with read and write access to Issues; GitHub adds read access to
  Metadata. Create it at
  <https://github.com/settings/personal-access-tokens/new>, then run
  `gh secret set <github-secret> --repo <owner/name>`. An existing
  `ARTIFICER_GITHUB_TOKEN` already has this access. The agent uses this token
  only while filing is enabled; otherwise it gets the workflow's read-only
  token. With filing enabled and the secret missing, the run fails before the
  scan.

Relay a `warning:` line as written. If `check-secrets` fails, relay its error,
give both procedures and report both secrets as unknown.

**Complete when:** both secrets are present, the maintainer chose to set them
later, or `check-secrets` failed and the maintainer has both procedures.

## 8. Report and explain the first run

Report the absolute paths written or kept, the schedule in UTC, the scope,
filing, both secret names and their state, the Agent runner reference and the
plugins. Then give the next steps:

1. Review, commit and merge the files to the default branch. Scheduled and
   manual runs use only the default branch.
2. Dispatch a real run:
   `gh workflow run documentation-drift.yml --repo <owner/name> --ref <default-branch>`,
   then `gh run watch --repo <owner/name>`. It runs the same scan and filing
   rules as the schedule.
3. Open the run's job summary. **Complete scan** passes the installation
   check, including a scan with zero findings. **Partial coverage** and **Run
   failed** fail; their summary names the uncovered files, invalid result or
   unknown filing status. When filing status is unknown, reconcile open issues
   before rerunning.
4. Under **Issue creation**, follow any new issue link. Under **Draft review
   evidence**, read each reviewed draft's hash, reviewer, outcome and evidence.
   Either section says **Unobserved** when that path did not run; report it as
   unobserved, not as passed. Never create an issue or a draft to exercise
   those paths.

Filing grants no Artificer admission: the workflow never applies
`artificer:ready`. A maintainer decides which filed issues to admit.

**Complete when:** the report covers every item above.
