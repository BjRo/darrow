---
name: setup-artificer
description: Install Artificer in a GitHub repository, so that an issue labelled `artificer:ready` runs a Darrow recipe in GitHub Actions and delivers a pull request. Use to set up, reinstall or reconfigure Artificer's workflow, labels or secrets.
---

# Set up Artificer

Artificer is a GitHub Actions workflow. When someone applies `artificer:ready`
to an issue, it runs a recipe such as `/darrow-ticket-to-pr:ticket-to-pr` on
that issue and reports the pull request on the issue. The workflow calls the
Darrow Agent runner, a GitHub Action at
`BjRo/darrow/actions/agent-runner@runner-v0.1` that runs the agent session in
T3 Code.

This skill prepares one target repository: the Git checkout you are in. It
writes `.github/workflows/artificer.yml`, creates two labels and guides the
maintainer through two secrets. The maintainer reviews, commits and merges the
workflow. Leave the new file uncommitted, with no push and no pull request.

Secret values belong to the maintainer alone. The maintainer runs every
`gh secret set` command in their own terminal. You check secrets by name with
the bundled `check-secrets` script and never ask for, read or repeat a value.
If a token value appears in the conversation, tell the maintainer to create a
new token and set that one instead.

`<skill-dir>` below is the directory that holds this file. The bundled scripts
take intent-level input and print absolute paths. Relay a script error and stop
the affected step, except where a step says otherwise.

## 1. Check the target

Run `git rev-parse --show-toplevel` and
`gh repo view --json nameWithOwner,defaultBranchRef,viewerPermission`.

- Outside a Git checkout or a GitHub repository: say so and stop.
- `viewerPermission` other than `ADMIN`: tell the maintainer that creating
  labels needs write access and listing secrets needs admin access, then
  continue.
- `.github/workflows/artificer.yml` exists: show its `ARTIFICER_*` values,
  its toolchain block and the `uses:` reference of its Agent runner steps, if
  any. Ask whether to replace it. Replacing renders the bundled
  template again, which drops edits outside those values and that block. The
  toolchain block survives when you keep it in steps 4 and 5. Use
  the existing values as the defaults below.

**Complete when:** you know the repository root, its `owner/name`, its default
branch, and whether an existing workflow may be replaced.

## 2. Choose the harness

Ask which harness Artificer should run. Offer one option: Claude, through
Claude Code on a Claude subscription. If the maintainer names another harness,
say that only Claude is available now and stop.

**Complete when:** the maintainer has chosen Claude.

## 3. Choose the recipe and plugins

The recipe is the slash command the workflow runs. The workflow appends the
issue URL to it. Propose `/darrow-ticket-to-pr:ticket-to-pr` unless an existing
workflow names another recipe.

Take marketplaces and plugins from the target repository's own Claude Code
setup, in this order:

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
4. Items 1 to 3 found no plugins: use `ARTIFICER_PLUGINS` from
   `<skill-dir>/assets/artificer.yml`. That list holds the default recipe and
   the plugins it calls.

Every marketplace name that a plugin uses needs exactly one source. Add a
source from the template's `ARTIFICER_MARKETPLACES` only for a marketplace name
that items 1 and 2 did not provide. In a checkout of that marketplace, `.`
alone is the source. Plugins come from the repository's setup, not from this
machine's installed plugins. Show the recipe, marketplaces and plugins, and let the maintainer
change them.

**Complete when:** the maintainer has confirmed one recipe, at least one
marketplace, and a plugin list that includes the recipe's own plugin.

## 4. Detect the toolchain

The agent runs the repository's own checks on the runner, so the workflow
installs the repository's tools before the agent starts. Read
[toolchains](references/toolchains.md). Find every toolchain the repository's
checks need from its version files, lockfiles, manifests and existing CI
workflows. Write their setup steps, with dependency caching, to a new file
outside the repository, in your scratch or temporary directory. Write the steps
at column 0, starting with `- name:`.

Also inspect the repository's Git hook setup. Look for scripts that set
`core.hooksPath`, husky, lefthook, pre-commit or simple-git-hooks configuration,
and setup instructions in `CONTRIBUTING.md`. Read the hooks and their invoked
scripts to find the dependencies they need. At the end of the toolchain block,
propose installing those dependencies and enabling the hooks with the
repository's own setup command. For BjRo/darrow, this is
`bun install --frozen-lockfile` followed by `bun run hooks:install`.

Check hook tools against what `ubuntu-latest` provides. Name any missing tools
and propose install steps for the maintainer to decide on, including tools with
no setup action. Show the complete toolchain and hook steps to the maintainer
for confirmation. If a decision on installs or accepted gaps is still missing,
ask the maintainer and end your turn. Continue at step 5 only after their reply.
When neither applies, write no file and say that the toolchain block keeps its
commented example.

When you replace an existing workflow, compare your steps with its toolchain
block. If the maintainer keeps the existing block, write no file; step 5 keeps
the block unchanged with `--keep-toolchain`.

**Complete when:** the maintainer confirmed the toolchain and hook setup,
including dependency installs and any named gaps, or chose to keep the
existing block.

## 5. Write the workflow

```sh
bash "<skill-dir>/scripts/render-workflow" --recipe "<recipe>" \
  --marketplaces "<source> ..." --plugins "<name@marketplace> ..." \
  [--toolchain <steps-file> | --keep-toolchain] [--replace]
```

Run it from the repository root. Pass `--replace` only after the maintainer
agreed to replace an existing workflow. Pass `--keep-toolchain` with
`--replace` when the maintainer keeps the existing toolchain block; the script
copies it unchanged. The script refuses invalid values with
exit code 2; correct the value with the maintainer and run it again.

If `actionlint` is installed, run it on the written file and fix toolchain
steps it rejects.

The script always writes the template's Agent runner reference. When it
replaced a different one, such as an exact tag or a commit SHA, it prints a
`notice:` line naming the old reference. Relay that line. To pin the old
reference again, the maintainer edits the `uses:` lines of the Agent runner
steps before committing.

**Complete when:** the script printed `wrote:` and the absolute workflow path,
and you relayed every `notice:` line.

## 6. Create the labels

```sh
bash "<skill-dir>/scripts/ensure-labels" --repo <owner/name>
```

**Complete when:** the script reported `exists:` or `created:` for both
`artificer:ready` and `artificer:claimed`.

## 7. Guide the secrets

Run `check-secrets` first, and guide only the secrets it reports missing:

```sh
bash "<skill-dir>/scripts/check-secrets" --repo <owner/name>
```

Give the maintainer these steps for their own terminal.

**`CLAUDE_CODE_OAUTH_TOKEN`** logs Claude Code in with the maintainer's
subscription for about one year:

```sh
claude setup-token
gh secret set CLAUDE_CODE_OAUTH_TOKEN --repo <owner/name>
```

`gh secret set` prompts for the value; paste the token there.

**`ARTIFICER_GITHUB_TOKEN`** is a fine-grained personal access token. The
agent pushes and opens the pull request with it. Unlike the workflow's own
token, its pushes start CI.

1. Open <https://github.com/settings/personal-access-tokens/new>.
2. Set the resource owner to the repository owner and pick an expiry, up to one
   year.
3. Under repository access, choose only `<owner/name>`.
4. Grant read and write for Contents, Issues and Pull requests. GitHub adds
   read access to Metadata.
5. Run `gh secret set ARTIFICER_GITHUB_TOKEN --repo <owner/name>` and paste the
   token at the prompt.

Commits and pull requests appear under the token owner's account. An
organization may need to approve the token before it works. Without the
Workflows permission, a delivery cannot change files under
`.github/workflows/`.

After the maintainer reports back, run `check-secrets` again. Relay a
`warning:` line as written.

If `check-secrets` fails, for example because listing secrets needs admin
access, relay its error, still give both procedures, and report the state of
both secrets as unknown.

**Complete when:** `check-secrets` reports both secrets present, the
maintainer chose to set the missing ones later, or `check-secrets` failed and
the maintainer has both procedures.

## 8. Report

Report:

- the absolute workflow path, with the recipe, marketplaces, plugins and
  toolchain steps it contains, and its Agent runner reference;
- the optional repository variables that set the limits, with their defaults:
  `ARTIFICER_TIMEOUT_MINUTES` (240), `ARTIFICER_DEADLINE_MINUTES` (220),
  `ARTIFICER_MAX_FOLLOW_UPS` (3) and `ARTIFICER_CI_WAIT_MINUTES` (60). They
  need no change to the workflow;
- each label as existing or created;
- each secret as present, missing or unknown, and any `ANTHROPIC_API_KEY`
  warning;
- who can start a delivery: anyone with triage access or higher can apply
  `artificer:ready`. Each delivery runs with the maintainer's token and Claude
  subscription, so keep triage access to people you trust;
- next steps: review the workflow, especially the toolchain block, then commit
  it and merge it to the default branch. GitHub runs issue workflows only from
  the default branch. Then apply `artificer:ready` to an issue. To retry a
  failed run, apply the label again.

**Complete when:** the report covers every item above.
