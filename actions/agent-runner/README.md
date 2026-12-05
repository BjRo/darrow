# Agent runner

The Agent runner is a GitHub composite action that runs a prompt in a T3 Code
agent session inside your job. It can send follow-up messages to the same
session, such as CI results. It reports what happened to the session and leaves
the task outcome to your workflow.

Your repository owns the trigger, permissions, concurrency, checkout, toolchain
setup and the runner reference you pick. The runner owns installing T3 and the
provider CLI, starting `t3 serve`, running the session and streaming its
progress to the log. The recipe the prompt invokes, and the session running it,
own the engineering decisions. Task policy stays in the caller: issue claims,
labels, comments, merge decisions and what a `blocked` result means.

## When to use

Use it in a workflow that hands a prompt to an agent and then acts on the
result: Artificer-style issue delivery, Merging or a scheduled documentation
scan. Don't use it to continue a session from an earlier job or workflow run.
Sessions live only as long as the job.

## Hosts and prerequisites

- GitHub-hosted `ubuntu-latest`, or a Linux runner with Node.js and npm,
  `jq`, `timeout`, and passwordless `sudo`. The runner writes the T3 managed
  policy to `/etc/t3code/policy.json`.
- Provider `claudeAgent` (Claude Code), with `claude-code-oauth-token` from
  `claude setup-token` or `anthropic-api-key`. Other providers fail before
  anything is installed.
- A checkout of the repository the agent works in.

## Usage

Start a session with a result schema, wait for CI yourself, then send the
outcome to the same session:

```yaml
- uses: actions/checkout@v4
  with:
    token: ${{ secrets.ARTIFICER_GITHUB_TOKEN }}

- id: agent
  uses: BjRo/darrow/actions/agent-runner@runner-v0.1
  with:
    prompt: /darrow-ticket-to-pr:ticket-to-pr ${{ github.event.issue.html_url }}
    result-schema: ${{ env.RESULT_SCHEMA }}
    model: claude-opus-5-5
    marketplaces: .
    plugins: darrow-ticket-to-pr@darrow darrow-git@darrow
    claude-code-oauth-token: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
    github-token: ${{ secrets.ARTIFICER_GITHUB_TOKEN }}

# Your workflow waits for CI and builds the message.
- id: follow-up
  if: steps.agent.outputs.state == 'no-result'
  uses: BjRo/darrow/actions/agent-runner@runner-v0.1
  with:
    session-id: ${{ steps.agent.outputs.session-id }}
    prompt: ${{ steps.ci.outputs.message }}
    result-schema: ${{ env.RESULT_SCHEMA }}

- if: always()
  run: echo "Report the result here."
```

`runner-v0.1` is the current feature line. See [Releases](#releases).

### Inputs

Every input except `prompt`, `session-id`, `result-schema` and the transcript
inputs is a start input. A follow-up that sets one fails, naming it.

| Input                       | Default            | Meaning                                                                     |
| --------------------------- | ------------------ | --------------------------------------------------------------------------- |
| `prompt`                    | required           | The complete message. The runner adds nothing, such as an issue or PR URL.  |
| `session-id`                | empty              | Empty starts a session. A session ID from this job sends a follow-up.       |
| `result-schema`             | empty              | JSON Schema as JSON text. Per call.                                         |
| `provider`                  | `claudeAgent`      | T3 provider ID.                                                             |
| `model`                     | provider default   | Model for the session.                                                      |
| `marketplaces`              | empty              | Marketplace sources, space-separated. `.` is the working directory.         |
| `plugins`                   | empty              | Plugins as `name@marketplace`, space-separated.                             |
| `claude-code-oauth-token`   | empty              | Claude credential. Only `t3 serve` receives it.                             |
| `anthropic-api-key`         | empty              | Alternative Claude credential. Only `t3 serve` receives it.                 |
| `github-token`              | empty              | `GH_TOKEN` for the agent's `gh` calls.                                      |
| `t3-version`                | `0.1.13`           | Exact T3 CLI version.                                                       |
| `provider-cli-version`      | `2.1.335`          | Exact Claude Code CLI version.                                              |
| `allow-questions`           | `false`            | `true` lets the agent ask questions. See [Questions](#questions).           |
| `deadline-minutes`          | `180`              | Time for the whole session, start and follow-ups together.                  |
| `max-follow-ups`            | `3`                | Follow-ups the session accepts.                                             |
| `working-directory`         | workspace          | Directory T3 works in.                                                      |
| `transcript-retention-days` | `0`                | Days to keep transcripts as an artifact. `0` uploads none.                  |
| `transcript-artifact-name`  | job ID and attempt | Artifact name. Each call replaces the artifact with the transcripts so far. |

The first start in a job sets up the server. A later start in the same job
reuses it for a new session. The provider, versions, working directory,
marketplaces, plugins and `allow-questions` must then match the first start,
and credentials are not needed.

### Outputs

| Output             | Meaning                                                                        |
| ------------------ | ------------------------------------------------------------------------------ |
| `state`            | `result`, `no-result`, `waiting` or `failed`. See below.                       |
| `session-id`       | The T3 thread ID. Pass it as `session-id` to send a follow-up.                 |
| `response`         | The agent's last reply, cut at 60,000 bytes.                                   |
| `result`           | The result as compact JSON, when `state` is `result`.                          |
| `failure`          | Why the call failed or is waiting.                                             |
| `pending-question` | The question the agent asked, when `state` is `waiting`.                       |
| `call-dir`         | Directory with this call's T3 JSON and error output, for your own diagnostics. |
| `transcript-url`   | URL of the uploaded transcript artifact, when one was uploaded.                |

## Expected result

Each call ends in one execution state:

- **`result`**: the turn ended with a result that matches `result-schema`. The
  action succeeds. A result that says `blocked` or `failed` is still data for
  your workflow to interpret.
- **`no-result`**: the turn ended without a result. The action succeeds. A
  missing result is not proof of success. A turn often ends before CI
  finishes, so send the CI outcome as a follow-up and ask for the result.
- **`waiting`**: the agent asked a question, and no one can answer it inside the
  run. The action fails, and later follow-ups to the session fail too.
- **`failed`**: setup failed, T3 or the agent run failed, T3 refused the
  schema, the deadline passed, or the call broke a limit. The action fails.

On `waiting` and `failed`, the action fails only after setting its outputs and
collecting evidence. Give your reporting and cleanup steps `if: always()`.

T3 checks results against the schema on its server and rejects results that
don't match, so `result` is always schema-valid. The runner does not check it
again. If you override `t3-version` with a version that lacks this check, that
risk is yours.

### Questions

By default the runner turns off Claude's `AskUserQuestion` tool through a deny
rule in Claude's user settings. The prompt stays unchanged. An agent that needs
a decision then returns a `blocked` result with its question instead of
stopping.

With `allow-questions: true`, a question ends the call as `waiting`, with the
question in `pending-question`. To get it answered, post it on the issue or
pull request. The human answers there and starts a new run, which reads the
answer. The runner posts nothing itself.

### Follow-ups and limits

- Follow-ups go to a session started earlier in the same job. The T3 server and
  its state live only as long as the job.
- `deadline-minutes` covers the session from its start. Each call gets the time
  that is left.
- `max-follow-ups` caps the follow-ups. The runner doesn't restart a crashed
  session and doesn't decide which checks matter. Recipes keep their own repair
  and attempt budgets.

## Privacy and security

- Credentials go only to `t3 serve`. The pairing token `t3 serve` prints stays
  in a private log and is masked.
- The runner turns off T3 product telemetry and T3 Connect through the T3
  managed policy, and T3 refuses to start if the policy is rejected. It also sets
  `DO_NOT_TRACK=1`.
- Transcripts are not uploaded by default. When you turn uploads on, anyone who
  can read the repository can download them. On a public repository that means
  any signed-in GitHub user. The runner skips the upload when a transcript
  contains a credential, the GitHub token, its Base64 form in the Git config,
  or the pairing token.
- The prompt reaches T3 as an argument, never through a shell. Agent text in the
  log is prefixed so it cannot start a GitHub workflow command.

## Releases

The runner has its own version, separate from Darrow plugin versions. Its tags
start with `runner-v`. Pick one of three references:

- **Floating minor**, such as `@runner-v0.1`: the default to recommend. It
  moves only to validated, backward-compatible fixes on that feature line, so
  fixes reach every repository without an upgrade pull request. A new feature
  line or a breaking change needs a new reference in your workflow.
- **Exact tag**, such as `@runner-v0.1.2`: never moves.
- **Full commit SHA**: never moves.

Choose an exact tag or SHA to upgrade only on purpose. Each runner release pins
the T3 and provider CLI versions it tested.

The runner stays on 0.x until Artificer and Merging both use it, then moves to
`runner-v1.0.0`. Under 0.x, as under 1.x, only a new feature line may change
the interface.

### Cut a release

Maintainers release with the
[Agent runner release workflow](../../.github/workflows/agent-runner-release.yml).
Run it from the default branch with mode `release` and a new version:

```sh
gh workflow run agent-runner-release.yml -f mode=release -f version=0.1.2
```

It runs the contract tests and the hosted Claude evidence on that exact commit.
Only when both pass does it create `runner-v0.1.2` and move `runner-v0.1` to
it. It refuses a version that is not newer than every existing release, and a
commit that does not contain the commit the floating tag points to. A new minor
or major version starts its own floating tag.

### Roll back

If a release breaks callers, move the floating tag back to the last good exact
tag:

```sh
gh workflow run agent-runner-release.yml -f mode=rollback -f version=0.1.1
```

Rollback reruns no evidence: that tag passed when it was released. Callers on
`runner-v0.1` get `runner-v0.1.1` on their next run. Exact tags never move.
Release the fix as a new patch version.

## Troubleshooting

- **`state` is `no-result` and you expected a result.** Send a follow-up that
  asks for the result, such as the CI outcome plus "Submit the final result."
- **`state` is `waiting`.** Read `pending-question`. Leave `allow-questions`
  off for unattended runs.
- **`a later start in this job must reuse the first start's setup`.** Pass the
  same setup inputs as the first start, or leave them empty.
- **`was not started in this job`.** Sessions cannot continue across jobs.
  Start a new session.
- **`T3 started without the managed policy`, or `t3 serve did not start`.**
  Check `sudo` access and the `t3-version` override.

## Development

Run the contract tests, which use stubbed `t3`, `npm`, `claude`, `sudo` and
`timeout`:

```sh
bash actions/agent-runner/tests/agent-runner.test.sh
bash actions/agent-runner/tests/release.test.sh
```

The second file tests `tools/release.sh`, which the release workflow uses to
create and move tags, against a stubbed `gh`.

[`.github/workflows/agent-runner.yml`](../../.github/workflows/agent-runner.yml)
runs them on every change. Its hosted job runs real Claude sessions through
this action on manual dispatch, or on a pull request labelled
`agent-runner:hosted-evidence`.

Provider steps live in `scripts/providers/<provider>.sh`. To add a provider, add
a file that defines the same functions. The caller's prompt, result and
follow-up interface stays the same.
