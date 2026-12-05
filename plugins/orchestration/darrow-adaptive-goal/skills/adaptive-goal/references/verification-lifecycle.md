# Acceptance and bounded repairs

Main thread: criteria, combined conclusion, history, repair count, with/without
Review. Review: fresh independent judgments/readers/routes. Standalone Verification
is optional.

## Assessment

1. **Prerequisites.** Pass current checks before assessment/dependent effects.
   Assessment-before-change intent checks/assesses unchanged content first.
   Failed checks need authorized repair/refreshed evidence or stop.
2. **Independence.** Invoke full public provider workflows with repository,
   base/scope/content identity, objective/criteria/constraints and successful checks.
   Require fresh applicable standards/acceptance judgments. Preserve results/history
   and unavailable evidence. Use provider routes/readers; no inline role switching,
   inherited author context, substitutes or private mechanics. Await all before edits.
3. **Traceability.** Map each criterion to source/current target and actual
   assertions/commands/results/independent evidence. Give each criterion one
   verdict: VERIFIED when current evidence proves it, NOT VERIFIED for a
   supported failure, INCONCLUSIVE for a gap. Inconclusive is not a pass.
   Shape proves no values; missing staging/deployment observations and unassessed
   criteria are INCONCLUSIVE, not findings. Separate blockers/advisories.
4. **Freshness.** Bind identities to current content; observe relationships across
   differing schemes/scopes. Unsupported relationships are gaps, not mismatches.
   After edits, refresh invalidated checks and every selected assessment,
   except for the blocked-publication hook repair below.
   Unavailable providers supplied no assessment.
5. **Handoff.** Read full results/supplied absolute reports. Missing promised
   reports block handoff; never search/guess paths. Inline providers need no artifact.

Keep provider outcomes separate. Combined precedence: gaps, no-progress, progress.
These are verification conclusions; native goal transitions follow host controls.

- **`clear`.** Every selected assessment is current and clear; every criterion is
  VERIFIED, checks pass, no eligible blocker/direct regression.
- **`progress`.** Initial actionable evidenced defects; follow-up material improvement/new eligible direct repair-caused regression.
- **`no-progress`.** Unchanged/repeated/oscillating follow-up failure.
- **`blocked`.** Any selected assessment is missing/stale/unavailable/inconclusive,
  any criterion is INCONCLUSIVE, or required input/check/result/coverage evidence
  is missing/unavailable.

Advisories stay visible/nonblocking. Pass/zero exit alone proves no acceptance.
Require `clear` before final commits, publication and completion by default.
An explicit caller grant permits only the blocked publication described below;
it never permits claiming delivery or completion. Bound intermediate worker
commits retain their focused-check exception.

## Closed history

Retain objective/criteria/constraints/base/scope; original/prior/current targets;
repairs/content evidence; every original finding's identity/provider/axis/severity/
disposition/location/source/evidence; all follow-ups; immutable regression links
to causing originals. Mark first follow-up. Missing/contradictory history blocks it.

Send unchanged original/prior results, explicit attempted set, repair scope and
successful checks through the same provider's public repair-verification workflow.
Preserve opaque references; no private parsing/fabrication. Exclude author conclusions
from fresh readers. Original set stays closed except evidenced direct repair-caused
regressions. Unrelated observations expand neither scope nor allowance.
Unattempted blockers remain unresolved; advisories remain nonblocking.

Report each state: resolved/improved-but-unresolved/unchanged/unavailable. Unsupported
causality is a gap; repetition/oscillation is no-progress. Preserve finding identities,
axes/dispositions/states/causing-original links, criteria coverage/reports; links
alone cannot replace facts.

## Repair budget

Default: **2 review-finding repair attempts total**, shared across findings and
providers. Count only repairs of review findings. Hook, lint, typecheck, format
and test failure repairs are ordinary implementation work and use no budget.
Only explicit finite user/repository overrides change the maximum. Provider allowances never extend it. Progress, "keep trying", singular repair
requests/finding count cannot change it. Honor stricter invocation/time/token/authority
limits. Unknown counts stop repairs. First matching row; decision before advice:

1. **`blocked`.** Stop speculative repair.
   Refresh stale assessments on unchanged content before deciding further repair.
   This uses no review-finding repair attempt. Other gaps need authorized
   investigation/environment decision.
2. **`clear`.** Stop repairing.
3. **Maximum/other limit exhausted.** Stop repairs despite progress or provider
   allowance; report unresolved blockers.
4. **No progress.** Stop repairs; report blocker; only authorized investigation.
5. **Authorized blocker, evidenced action, attempts remain.** One combined repair/refreshed checks/closed follow-up; after prior repair require provider-observed resolution/narrowed cause.

Authorize attempt and subsequent assessment. No-progress advice gives no edit/reverify
recipe. Use section 7's producing implementor; splitting/replacement resets nothing.
Stay in original scope; stronger same-behavior checks qualify. Pass invalidated checks;
obtain closed follow-up before deciding again.

**Correction.** Demonstrated invocation error/concrete new evidence permits one bounded
same-provider correction. Compare actual command/path/diagnostic with contract; preserve
prior results, obtain fresh superseding judgment. Never edit artifacts, repeat unchanged
refusals or restart comprehensive review. Review-finding repair count is unchanged; unverified
causes remain gaps.

Missing authority, blocked evidence, no progress or exhausted limits stops
review-finding repair and completion. Publication remains stopped unless the
caller granted the exception below. Report conclusion, criterion verdicts,
findings and attempts used/maximum/source.

## Check and hook repairs

Repair an in-scope check or hook failure as ordinary implementation work, even
when the review-finding repair budget is exhausted. Repository Git hooks always
run; never bypass them with `--no-verify` or an equivalent setting. Rerun the
failed check or hook and checks affected by its repair.

Stop check and hook repair when the same failure repeats unchanged after a
repair, or the agent cannot fix its cause, such as a missing tool or broken
hook script. End as `failed`, report the failure output, and do not push or open
a PR. A blocked-publication grant does not override this stop.

## Blocked publication

Use this exception only under an explicit caller grant and existing authority
for the commit, non-force push and PR effects. Without the grant, require
`clear` as before. Stops before implementation publish nothing.

After implementation, a verification stop at `blocked`, `no-progress` or an
exhausted review-finding repair budget publishes the candidate as one **draft**
PR. Checks and hooks must pass. Preserve the verification conclusion, criterion
verdicts, blockers and evidence gaps. Unavailable live observations remain
blocking rather than becoming advisories.

Create Conventional Commits under repository rules, push without force and
open or reuse one draft PR through the bound publisher. The description starts
with a `Blocked` section listing every unresolved blocker or evidence gap,
the acceptance criteria it affects, the review report location and the commit
SHA the review covered. Preserve any worktree content identity alongside that
SHA. Never imply that unreviewed content was reviewed.

If a hook repair changes the reviewed candidate, rerun the failed hook and
checks affected by the repair without starting another review. The description
still names the reviewed SHA and identifies the later hook repair.

After publication, immediately return `status: blocked`, a non-null `prUrl` and
a one-line `blocker` summary. Do not wait for CI. Publish no separate evidence
comment unless the ticket requires one. The candidate is preserved, not
accepted or delivered. Apply native goal controls without marking an unmet
goal complete.
