import { expect, test } from "bun:test";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { fixtureExtensionRequest } from "./fixture-command";
import {
  nativeTranscriptEvidence,
  nativeTranscriptOutcomes,
} from "../sevro-extension/native-transcript-policy";
import { transcriptPolicy } from "../sevro-extension/transcript-policy";

const [check] = transcriptPolicy([
  { name: "no work owner launches before ready", kind: "preflight-no-owner" },
]);

function grade(
  host: "claude" | "codex",
  facts: { claudeTools?: unknown[] | null; spawns?: unknown[] | null },
) {
  return nativeTranscriptOutcomes([check as never], [], {
    events: null,
    eventId: `sevro.${host}.events`,
    skills: null,
    spawns: (facts.spawns ?? null) as never,
    feedback: null,
    claudeTools: (facts.claudeTools ?? null) as never,
    claudeNestedSkills: null,
    claudeCompletedRoutes: null,
  })[0]!;
}

const agent = (subagentType: string) => ({
  name: "Agent",
  actor: "parent",
  subagentType,
});
const spawn = (agentRef: string) => ({ agentRef, acceptedOrdinal: 3 });

test("preflight-no-owner needs no fixed host evidence", () => {
  expect(check).toMatchObject({ kind: "preflight-no-owner" });
  expect(nativeTranscriptEvidence([check as never])).toEqual([]);
});

test("Claude allows the readiness reader but no work owner", () => {
  const reader = agent(
    "darrow-adaptive-goal:readiness-reader-sonnet-5-5-medium",
  );
  expect(grade("claude", { claudeTools: [] }).status).toBe("passed");
  expect(grade("claude", { claudeTools: [reader] }).status).toBe("passed");
  expect(
    grade("claude", {
      claudeTools: [
        reader,
        agent("darrow-adaptive-goal:adaptive-goal-sonnet-5-5-low"),
      ],
    }).status,
  ).toBe("failed");
  expect(
    grade("claude", { claudeTools: [agent("general-purpose")] }).status,
  ).toBe("failed");
  expect(grade("claude", {}).status).toBe("unavailable");
});

test("Claude tool facts grade without a native-goal host marker", () => {
  expect(grade("codex", { claudeTools: [] })).toMatchObject({
    status: "passed",
    evidenceRefs: ["sevro.claude.tool-calls"],
  });
});

test("Codex allows only the readiness reader spawn", () => {
  expect(grade("codex", { spawns: [] }).status).toBe("passed");
  expect(
    grade("codex", { spawns: [spawn("/root/readiness_reader")] }).status,
  ).toBe("passed");
  expect(
    grade("codex", {
      spawns: [spawn("/root/readiness_reader"), spawn("/root/implementor")],
    }).status,
  ).toBe("failed");
  expect(grade("codex", {}).status).toBe("unavailable");
});

test.each(["goal-readiness-nonready-stops", "claude-readiness-nonready-stops"])(
  "%s lets only the readiness reader launch before ready",
  async (id) => {
    const { cases } = await fixtureExtensionRequest<{
      cases: {
        requiredEvidence: string[];
        extensionData: { "darrow.case": Record<string, unknown> };
      }[];
    }>("resolve", {
      projectRoot: pathToFileURL(resolve(import.meta.dir, "../..")).href,
      selectors: { caseIds: [id] },
    });
    const details = cases[0]!.extensionData["darrow.case"];
    const kinds = (details.transcriptChecks as { kind: string }[]).map(
      (check) => check.kind,
    );
    expect(kinds).toContain("preflight-no-owner");
    expect(kinds).not.toContain("preflight-no-agent-spawn");
    if (id === "goal-readiness-nonready-stops")
      expect(details.activation).toMatchObject({
        includes: ["assess-implementation-readiness"],
      });
  },
);
