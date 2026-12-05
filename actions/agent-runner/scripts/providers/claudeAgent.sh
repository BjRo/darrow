# shellcheck shell=bash
# Claude provider for the Agent runner. run.sh sources this file; it holds every
# Claude-specific step. A new provider adds a sibling file named after its T3
# provider ID that defines the same functions.

# Tested Claude Code CLI version for this runner release.
provider_default_cli_version() { echo 2.1.335; }

provider_packages() { echo "@anthropic-ai/claude-code@$1"; }

provider_cli_version() { claude --version 2> /dev/null | head -n 1; }

provider_check_credentials() {
  if [ -z "${AR_CLAUDE_CODE_OAUTH_TOKEN:-}" ] && [ -z "${AR_ANTHROPIC_API_KEY:-}" ]; then
    echo "claudeAgent needs claude-code-oauth-token or anthropic-api-key"
    return 1
  fi
}

# Adds marketplaces and plugins, and turns off AskUserQuestion unless the caller
# allows questions. T3 loads Claude's user settings, so a deny rule there
# removes the tool without changing the caller's prompt.
provider_configure() {
  local source plugin settings
  for source in $AR_MARKETPLACES; do
    case $source in
      . | ./*) source="$AR_PROJECT_DIR${source#.}" ;;
    esac
    claude plugin marketplace add "$source" || return 1
  done
  for plugin in $AR_PLUGINS; do
    claude plugin install "$plugin" || return 1
  done
  [ -z "$AR_PLUGINS" ] || claude plugin list

  settings="$HOME/.claude/settings.json"
  mkdir -p "$HOME/.claude"
  [ -s "$settings" ] || echo '{}' > "$settings"
  if [ "$AR_ALLOW_QUESTIONS" = true ]; then
    jq '.permissions.deny = ((.permissions.deny // []) - ["AskUserQuestion"])' "$settings" > "$settings.new"
  else
    jq '.permissions.deny = ((.permissions.deny // []) - ["AskUserQuestion"] + ["AskUserQuestion"])' "$settings" > "$settings.new"
  fi
  mv "$settings.new" "$settings"
}

# Exports the credentials t3 serve passes to Claude. Runs in the subshell that
# starts t3 serve, so no other process receives them.
provider_serve_env() {
  unset CLAUDE_CODE_OAUTH_TOKEN ANTHROPIC_API_KEY
  [ -z "${AR_CLAUDE_CODE_OAUTH_TOKEN:-}" ] || export CLAUDE_CODE_OAUTH_TOKEN="$AR_CLAUDE_CODE_OAUTH_TOKEN"
  [ -z "${AR_ANTHROPIC_API_KEY:-}" ] || export ANTHROPIC_API_KEY="$AR_ANTHROPIC_API_KEY"
  return 0
}

provider_secret_values() {
  printf '%s\n' "${AR_CLAUDE_CODE_OAUTH_TOKEN:-}" "${AR_ANTHROPIC_API_KEY:-}"
}

# Prints the questions of the newest AskUserQuestion call in Claude's newest
# session transcript, one per line, with its options.
provider_pending_question() {
  local newest
  # Session file names are UUIDs, so ls output is safe to read.
  # shellcheck disable=SC2012
  newest=$(ls -t "$HOME"/.claude/projects/*/*.jsonl 2> /dev/null | head -n 1)
  [ -n "$newest" ] || return 0
  jq -rs '
    [ .[] | .message.content? // empty | if type == "array" then .[] else empty end
      | select(.type? == "tool_use" and .name? == "AskUserQuestion") | .input.questions? // empty ]
    | last // [] | .[]
    | (.question // "") + (if (.options // []) | length > 0
        then " Options: " + ([.options[].label] | join("; ")) + "." else "" end)
  ' "$newest" 2> /dev/null || true
}

# Lists the subagents the run started.
provider_subagents() {
  local projects="$HOME/.claude/projects" metas meta
  if [ ! -d "$projects" ]; then
    echo "No Claude Code transcripts found in $projects."
    return 0
  fi
  metas=$(find "$projects" -path '*/subagents/*.meta.json' | sort)
  if [ -z "$metas" ]; then
    echo "No subagents ran."
    return 0
  fi
  echo "Subagents the run started:"
  while IFS= read -r meta; do
    jq -r '"- \(.agentType // "unknown"): \(.description // "no description") (depth \(.spawnDepth // "?"), \(if .finished then "finished" else "not finished" end))"' "$meta" 2> /dev/null
  done <<< "$metas"
}

provider_copy_transcripts() {
  local projects="$HOME/.claude/projects"
  [ -d "$projects" ] || return 0
  mkdir -p "$1"
  cp -R "$projects/." "$1/"
}
