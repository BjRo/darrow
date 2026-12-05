#!/usr/bin/env bash
# evidence.sh: the Agent runner's evidence step. Runs after every call, even a
# failed one. Lists the subagents the provider started and, when
# AR_TRANSCRIPT_DAYS is above 0, copies the provider's transcripts for upload.
# The upload goes ahead only when no transcript contains a recorded secret
# value: the credentials, the GitHub token in plain and checkout's Base64 form,
# and the T3 pairing token. Sets the `upload` output to true when it may.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd -P)
AR_DIR=${AR_DIR:-${RUNNER_TEMP:?}/agent-runner}
days=${AR_TRANSCRIPT_DAYS:-0}
case $days in '' | *[!0-9]*)
  echo "::warning::transcript-retention-days must be a whole number; uploading no transcripts"
  days=0
  ;;
esac

provider=$(sed -n 's/^provider=//p' "$AR_DIR/server-setup" 2> /dev/null)
if [ -z "$provider" ] || [ ! -f "$here/providers/$provider.sh" ]; then
  echo "The runner started no session, so there is no evidence to collect."
  exit 0
fi
# shellcheck source=/dev/null # providers are linted on their own
. "$here/providers/$provider.sh"

# Subagent descriptions come from the agent: no workflow commands.
stop=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
echo "::stop-commands::$stop"
provider_subagents | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
echo "::$stop::"

[ "$days" -gt 0 ] || exit 0
copy=$AR_DIR/transcripts
rm -rf "$copy"
provider_copy_transcripts "$copy"
if [ ! -d "$copy" ]; then
  echo "No transcripts to upload."
elif [ ! -s "$AR_DIR/secret-values" ]; then
  echo "::warning::No secret values to scan the transcripts for; skipping the upload."
elif grep -rqFf "$AR_DIR/secret-values" "$copy"; then
  echo "::warning::A transcript contains a secret value; skipping the upload."
else
  echo "upload=true" >> "${GITHUB_OUTPUT:-/dev/null}"
  echo "No secret values found; uploading the transcripts for $days days."
  exit 0
fi
rm -rf "$copy"
