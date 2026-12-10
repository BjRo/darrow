---
name: setup-merging
description: Install Merging in a GitHub repository, so a pull request labelled `merge:ready` is updated and squash-merged by the Darrow merge recipe in GitHub Actions. Use to set up, reinstall or reconfigure its workflows, labels, secrets, toolchain, runner or plugins.
---

# Set up Merging

Merging is a pair of GitHub Actions workflows. When someone applies
`merge:ready` to a pull request, a short admission workflow dispatches an agent
workflow on the default branch. The agent runs the
`/darrow-merge-pr:merge-pr` recipe in Merging mode: it updates the branch,
waits for every check on the exact head, and squash-merges only when all guards
pass. Any stop replaces `merge:ready` with `merge:blocked` and comments the
reason. The agent workflow calls the Darrow Agent runner, a GitHub Action that
runs the agent session in T3 Code.

This skill prepares one target repository: the Git checkout you are in. It
writes `.github/workflows/merging.yml` (admission),
`.github/workflows/merging-agent.yml` (agent) and, in `.github/merging/`,
`result.schema.json` and `validate-result.sh`. The two workflows stay separate
so the agent never waits for its own PR-head check. It creates two labels and
checks repository prerequisites and secrets. The maintainer reviews, commits
and merges the files. Leave them uncommitted, with no push and no pull request.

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
- `viewerPermission` other than `ADMIN`: tell the maintainer that creating
  labels needs write access and reading secrets and the Actions policy needs
  admin access, then continue.
- `installation: familiar`: explain the existing installation in plain words:
  both secret names, the Agent runner reference, model, marketplaces, plugins,
  limits, transcript days and whether the toolchain block is custom. Name any
  `admission`, `schema` or `validator` file that differs from the bundled
  version. Its values are the defaults for every later step.
- `installation: unfamiliar`: the workflows are hand-written, edited beyond
  recognition, or an older single-workflow Merging. Show them and say that
  setup can only replace them whole. Continue only after the maintainer
  decides to replace them, or stop.

**Complete when:** you know the repository root, its `owner/name` and default
branch, and the maintainer has seen any existing installation explained.

## 2. Choose the harness

Merging runs Claude, through Claude Code on a Claude subscription. If the
maintainer names another harness, say that only Claude is available now and
stop.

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
4. Always include `darrow-merge-pr`, from `MERGING_PLUGINS` of
   `<skill-dir>/assets/merging-agent.yml`. The recipe needs no other plugin.
   Keep a repository's own entry when it names the same plugin.

Every marketplace name that a plugin uses needs exactly one source. Add the
template's `MERGING_MARKETPLACES` source, `BjRo/darrow`, only when items 1 and
2 did not provide the `darrow` marketplace. Plugins come from the repository's
setup and the template, not from this machine's installed plugins.

**Complete when:** the maintainer has confirmed at least one marketplace and a
plugin list with `darrow-merge-pr`.

## 4. Detect the toolchain and Git hooks

The recipe runs the repository's affected checks after it merges the default
branch into the PR branch, and it commits that update through the ordinary Git
hooks. The workflow installs those tools before the agent starts. Find every
toolchain the checks need from version files, lockfiles, manifests and existing
CI workflows. Pick each setup action and its pin with
[toolchains](../setup-artificer/references/toolchains.md), a table this plugin
shares between its setups.

Also inspect the repository's Git hook setup: scripts that set
`core.hooksPath`, husky, lefthook, pre-commit or simple-git-hooks
configuration, and setup instructions in `CONTRIBUTING.md`. Read the hooks and
the scripts they call to find their dependencies. End the steps with the
repository's own command that installs those dependencies and enables the
hooks.

Write the steps, with dependency caching, at column 0 starting with
`- name:`, to a file in your scratch or temporary directory. Name any tool
without a setup action, or missing on `ubuntu-latest`, and let the maintainer
decide. A rerun keeps the existing toolchain block unless the maintainer wants
new steps; then pass the new file with `--toolchain`. Nothing detected: write
no file, and the block keeps its commented example.

**Complete when:** the maintainer confirmed the toolchain and hook steps,
including any named gaps, kept the existing block, or accepted the example
block.

## 5. Choose the settings

Propose each value, with the existing installation's value on a rerun:

- **Secret names.** Defaults `CLAUDE_CODE_OAUTH_TOKEN` and
  `ARTIFICER_GITHUB_TOKEN`. The maintainer may name another GitHub secret for
  either token, for example to keep the merging token apart from Artificer's.
- **Agent runner reference.** Fresh default: the template's floating minor
  tag, `BjRo/darrow/actions/agent-runner@runner-v0.1`, which takes tested,
  backward-compatible fixes. A rerun keeps the existing exact tag or commit
  pin. Propose the template's reference only as an upgrade the maintainer
  approves.
- **Model, limits and transcripts.** Defaults `claude-opus-5-5`, a 240-minute
  job timeout, a 220-minute session deadline, and 0 transcript days.
  Transcripts hold file contents and command output, and anyone who can read
  the repository can download them.

**Complete when:** the maintainer has confirmed every value.

## 6. Show the diff and write

Pass only values that differ from the defaults step 5 started from:

```sh
bash "<skill-dir>/scripts/render-installation" plan [--claude-secret <name>] \
  [--github-secret <name>] [--runner <reference>] [--model <model>] \
  [--marketplaces "<source> ..."] [--plugins "<name@marketplace> ..."] \
  [--timeout <minutes>] [--deadline <minutes>] [--transcript-days <days>] \
  [--toolchain <steps-file>]
```

`plan` prints the unified diff and changes nothing. Show the complete diff
whenever it changes an existing file, and explain each hunk, especially a
changed `uses:` reference, secret name, admission workflow or dropped edit.
Ask for approval.

Then run `write` with the same options:

- Only new files, or no changes: run it without approval flags.
- The maintainer approved the shown diff of a familiar installation: add
  `--replace`.
- The maintainer decided in step 1 to replace an unfamiliar installation and
  approved its diff: add `--replace-unfamiliar`.

Without approval, `write` refuses with exit code 1 and changes nothing. Exit
code 2 means an invalid value; correct it with the maintainer and plan again.
If `actionlint` is installed, run it on both workflows and fix toolchain steps
it rejects.

**Complete when:** `write` printed `wrote:` or `unchanged:` for each file, and
you relayed every `notice:` line.

## 7. Create the labels

```sh
bash "<skill-dir>/scripts/ensure-labels" --repo <owner/name>
```

**Complete when:** the script reported `exists:` or `created:` for both
`merge:ready` and `merge:blocked`.

## 8. Check the prerequisites

```sh
bash "<skill-dir>/scripts/check-prerequisites" --repo <owner/name>
```

It reads settings and changes none. Relay each line with its state. For every
`missing` or `unknown` line, explain the maintainer's action in plain words:

- **squash-merge.** Allow squash merging under Settings, General, Pull
  Requests. The recipe merges only with `--squash`.
- **actions.** Enable Actions and allow `actions/checkout`, the Agent runner
  `BjRo/darrow/actions/agent-runner` and the toolchain setup actions.
- **event-policy.** A public repository needs an Actions policy that allows
  `pull_request_target` for exactly `.github/workflows/merging.yml`. Without
  it, applying `merge:ready` starts no admission run. Setup cannot read this
  policy, so it stays unknown until the maintainer confirms it.

Also report the target toolchain from step 4, and any tool the maintainer
accepted as a gap, as a prerequisite. Report every `unknown` as unknown, never
as passed.

**Complete when:** every check is reported with its state and each `missing`
or `unknown` one has its maintainer action.

## 9. Check the secrets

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
  only, with read and write access to Contents, Issues and Pull requests;
  GitHub adds read access to Metadata. The agent checks out, pushes branch
  updates, edits labels, comments and merges with it, and its pushes start CI.
  Add read and write access to Workflows when an update may bring in changes
  under `.github/workflows/`; without it such a push is refused and Merging
  stops as blocked. Create it at
  <https://github.com/settings/personal-access-tokens/new>, then run
  `gh secret set <github-secret> --repo <owner/name>`. An existing
  `ARTIFICER_GITHUB_TOKEN` already has the Contents, Issues and Pull requests
  access. Merges and update commits appear under the token owner's account,
  and branch protection applies to that account.

Relay a `warning:` line as written. If `check-secrets` fails, relay its error,
give both procedures and report both secrets as unknown.

**Complete when:** both secrets are present, the maintainer chose to set them
later, or `check-secrets` failed and the maintainer has both procedures.

## 10. Report and explain validation

Report the absolute paths written, both secret names and their state, each
label as existing or created, every prerequisite state, the Agent runner
reference, the plugins and the toolchain steps. Then give the next steps:

1. Review the four files, commit them together and merge them to the default
   branch. GitHub runs `pull_request_target` from the default branch, and the
   agent runs only there.
2. Explain who can start a run: anyone with triage access or higher can apply
   `merge:ready`. The label grants merge authority for that one pull request,
   with the maintainer's token and Claude subscription.
3. Explain the two live checks. The maintainer chooses and authorizes each
   target PR; setup applies no label and merges nothing.
   - **Merged path.** Pick an open, approved, non-draft PR against the default
     branch that you want merged, with green checks. Apply `merge:ready`, then
     watch `gh run list --repo <owner/name> --workflow merging-agent.yml`.
     Expect a squash merge of the verified head and no `merge:blocked`.
   - **Blocked path.** Pick a PR that is safe to stop, such as a draft PR you
     own. Apply `merge:ready`. Expect `merge:blocked`, one comment with the
     reason and the run link, and no update or merge.
   If no admission run starts on a public repository, check the event policy.

**Complete when:** the report covers every item above.
