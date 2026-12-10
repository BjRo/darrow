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

A rerun keeps the existing lists unless the maintainer changes them. For a
fresh installation, take marketplaces and plugins from the target repository's
own Claude Code setup, in this order:

1. The repository root has `.claude-plugin/marketplace.json`: add `.` as a
   marketplace, so the runner installs plugins from the checkout. Its `name`
   field is the marketplace name in `name@marketplace`.
2. `.claude/settings.json` lists `extraKnownMarketplaces`: add each source.
   A `github` source becomes its `owner/repo`. A `git` source becomes its URL.
   A `directory` source inside the repository becomes `.` or `./<path>` from
   the repository root. Ask about a directory outside the repository, because
   the runner cannot reach it.
3. `.claude/settings.json` lists `enabledPlugins`: use each key whose value is
   `true`, in its `name@marketplace` form.
4. Always include the plugins in `DRIFT_PLUGINS` of
   `<skill-dir>/assets/documentation-drift.yml`: the recipe
   (`darrow-documentation-drift`), its goal coordinator (`darrow-adaptive-goal`),
   its independent reviewer (`darrow-review`) and the two skill bundles they
   call. Keep a repository's own entry when it names the same plugin.

Every marketplace name that a plugin uses needs exactly one source. Add the
template's `DRIFT_MARKETPLACES` source, `BjRo/darrow`, only when items 1 and 2
did not provide the `darrow` marketplace. Plugins come from the repository's
setup and the template, not from this machine's installed plugins.

**Complete when:** the maintainer has confirmed at least one marketplace and a
plugin list with `darrow-documentation-drift`, `darrow-adaptive-goal` and
`darrow-review`.

## 4. Detect the toolchain

The recipe checks claims against code and tests, so it may run the
repository's checks. The workflow already sets up uv for the independent
reviewer. Find every other toolchain the checks need from version files,
lockfiles, manifests and existing CI workflows. Pick each setup action and its
pin with [toolchains](../setup-artificer/references/toolchains.md), a table
this plugin shares between both setups. Write the steps, with dependency
caching, at column 0 starting with `- name:`, to a file in your scratch or
temporary directory. Git hooks need no steps, because the scan makes no
commits. Name any tool without a setup action and let the maintainer decide.

A rerun keeps the existing toolchain block unless the maintainer wants new
steps; then pass the new file with `--toolchain`. No detected toolchain: write
no file, and the block keeps its commented example.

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
