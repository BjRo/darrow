# Codex controls

## Native goal

Apply section 6's startup gate before `create_goal`, including for an existing
candidate when `get_goal` reports none. Continue matching goals; observe activation
before work. Default call: `create_goal({objective})`.
Unavailable/refused controls: `Status: launch_required` plus concrete boundary.
Use native continuation; never an owner child, nested Codex or custom scheduler.

## Readiness reader

When section 3 selects readiness, call `spawn_agent` with `fork_turns: none`,
`task_name: readiness_reader`, the preflight `routine-plus` route's `model` and
`reasoning_effort`, and a message that names the readiness skill's absolute
`SKILL.md` path, the repository path and the exact authoritative references.
Ask it to stay read-only and return the skill's complete result unchanged.
Settle section 5 bindings, then wait for the reader. A refused spawn falls back
to section 3's inline invocation.

## Delegation and feedback

1. **Spawn.** Only for delegated placement: `spawn_agent` with `fork_turns: none`,
   lowercase/digit/underscore `task_name`, selected `model`/`reasoning_effort` and
   section 7's complete assignment/public skill paths. Parallel parts get distinct
   names/files and shared interfaces; await all before integration.
2. **Reuse implementors.** Retain accepted producing identities. Use `send_message` while running,
   `followup_task` while idle; section 7 governs replacement.
3. **Steer.** Deliver relevant feedback through those controls; interrupt affected
   work when needed. Report unconfirmed delivery/stopping.
4. **Wait.** `paused` requires explicit user pause. Questions stop affected work
   without that transition. Host continuations, including user-role
   `codex_internal_context`, cannot release user-owned waits. Set native `blocked`
   only after the host's consecutive-turn threshold; verification conclusions
   alone do not establish it. Resume the same goal after answers.
   Apply section 9's result classification before every terminal response,
   including the native `blocked` transition. For a repeated or unfixable
   check/hook failure, the native state is `blocked` but the delivery result
   remains `status: failed`. Repeat the retained failure output and repair
   ledger; perform no further repair or publication on an unchanged failure.
