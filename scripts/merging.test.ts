import { afterEach, expect, test } from "bun:test";
import { chmod, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { parse } from "yaml";

type Step = {
  name?: string;
  id?: string;
  if?: string;
  uses?: string;
  run?: string;
  env?: Record<string, string>;
  with?: Record<string, string>;
};
type Workflow = {
  on: Record<string, unknown>;
  permissions: Record<string, string>;
  jobs: Record<
    string,
    {
      if?: string;
      concurrency?: { group: string; "cancel-in-progress": boolean };
      steps: Step[];
    }
  >;
};
const root = join(import.meta.dir, "..");
async function workflow(name = "merging-agent.yml"): Promise<Workflow> {
  return parse(
    await readFile(join(root, ".github/workflows", name), "utf8"),
  ) as Workflow;
}

test("only a merge:ready label admits a per-PR run without cancelling an active run", async () => {
  const file = await workflow("merging.yml");
  expect(file.on).toEqual({ pull_request_target: { types: ["labeled"] } });
  expect(file.jobs.merge?.if).toBe("github.event.label.name == 'merge:ready'");
  expect(file.jobs.merge?.concurrency).toEqual({
    group: "merging-admission-pr-${{ github.event.pull_request.number }}",
    "cancel-in-progress": false,
  });
});

const fixtures: string[] = [];
afterEach(async () => {
  await Promise.all(
    fixtures.splice(0).map((path) => rm(path, { recursive: true })),
  );
});
async function runStep(
  step: Step | undefined,
  shell: string,
  env: Record<string, string> = {},
) {
  expect(step?.run).toBeString();
  const dir = await mkdtemp(join(tmpdir(), "darrow-merging-test-"));
  fixtures.push(dir);
  const gh = join(dir, "gh");
  await writeFile(
    gh,
    `#!/bin/bash
jq -cn --args '$ARGS.positional' -- "$@" >> "$GH_CALLS"
exit "\${GH_EXIT:-0}"
`,
  );
  await chmod(gh, 0o755);
  const calls = join(dir, "calls.jsonl");
  const outputs = join(dir, "outputs");
  await writeFile(outputs, "");
  await writeFile(calls, "");
  const child = Bun.spawn([shell, "-euo", "pipefail", "-c", step!.run!], {
    cwd: root,
    env: {
      ...process.env,
      PATH: `${dir}:${process.env.PATH}`,
      GH_CALLS: calls,
      VALIDATION: "skipped",
      GITHUB_OUTPUT: outputs,
      PR_URL: "https://github.com/BjRo/darrow/pull/999",
      RUN_URL: "https://github.com/BjRo/darrow/actions/runs/123",
      ...env,
    },
    stdout: "pipe",
    stderr: "pipe",
  });
  const [code, stdout, stderr] = await Promise.all([
    child.exited,
    new Response(child.stdout).text(),
    new Response(child.stderr).text(),
  ]);
  return {
    code,
    output: stdout + stderr,
    outputs: await readFile(outputs, "utf8"),
    calls: (await readFile(calls, "utf8"))
      .trim()
      .split("\n")
      .filter(Boolean)
      .map((line) => JSON.parse(line) as string[]),
  };
}

test.each(["bash", "/bin/bash"])(
  "%s clears the previous block before starting the pinned recipe session",
  async (shell) => {
    const steps = (await workflow()).jobs.merge!.steps;
    const admission = steps.find((step) => step.id === "admit");
    const agent = steps.find((step) => step.id === "agent");
    const result = await runStep(admission, shell);
    expect(result.code, result.output).toBe(0);
    expect(result.calls).toEqual([
      [
        "pr",
        "edit",
        "https://github.com/BjRo/darrow/pull/999",
        "--remove-label",
        "merge:blocked",
      ],
    ]);
    expect(steps.indexOf(admission!)).toBeLessThan(steps.indexOf(agent!));
    expect(agent?.uses).toBe("BjRo/darrow/actions/agent-runner@runner-v0.1.0");
    expect(agent?.with?.prompt).toContain(
      "/darrow-merge-pr:merge-pr ${{ env.PR_URL }}",
    );
    expect(agent?.with?.prompt).toContain("Merging mode");
    expect(agent?.with?.prompt).toContain("${{ env.RUN_URL }}");
    expect(agent?.with?.plugins).toBe("darrow-merge-pr@darrow");
  },
);

test.each(["bash", "/bin/bash"])(
  "%s blocks a PR and links the run when the session returns no result",
  async (shell) => {
    const report = (await workflow()).jobs.merge!.steps.find(
      (step) => step.id === "report",
    );
    expect(report?.if).toBe("always()");
    const result = await runStep(report, shell, { STATE: "no-result" });
    expect(result.code, result.output).toBe(1);
    expect(result.calls).toEqual([
      [
        "pr",
        "edit",
        "https://github.com/BjRo/darrow/pull/999",
        "--remove-label",
        "merge:ready",
        "--add-label",
        "merge:blocked",
      ],
      [
        "pr",
        "comment",
        "https://github.com/BjRo/darrow/pull/999",
        "--body",
        "Merging blocked: the session returned no result. Run: https://github.com/BjRo/darrow/actions/runs/123",
      ],
    ]);
  },
);

test.each(["bash", "/bin/bash"])(
  "%s preserves a schema-valid recipe result without duplicate labels or comments",
  async (shell) => {
    const report = (await workflow()).jobs.merge!.steps.find(
      (step) => step.id === "report",
    );
    const result = await runStep(report, shell, {
      STATE: "result",
      VALIDATION: "success",
    });
    expect(result.code, result.output).toBe(0);
    expect(result.calls).toEqual([]);
  },
);

test.each(["failed", "waiting", ""])(
  "runner state %j falls back even after a crash or failure before session startup",
  async (state) => {
    const report = (await workflow()).jobs.merge!.steps.find(
      (step) => step.id === "report",
    );
    const result = await runStep(report, "bash", { STATE: state });
    expect(result.code, result.output).toBe(1);
    expect(result.calls[0]).toEqual([
      "pr",
      "edit",
      "https://github.com/BjRo/darrow/pull/999",
      "--remove-label",
      "merge:ready",
      "--add-label",
      "merge:blocked",
    ]);
    expect(result.calls[1]?.slice(0, 4)).toEqual([
      "pr",
      "comment",
      "https://github.com/BjRo/darrow/pull/999",
      "--body",
    ]);
    expect(result.calls[1]?.[4]).toContain(
      "Run: https://github.com/BjRo/darrow/actions/runs/123",
    );
  },
);

test("a denied fallback label write fails visibly instead of claiming a reported block", async () => {
  const report = (await workflow()).jobs.merge!.steps.find(
    (step) => step.id === "report",
  );
  const result = await runStep(report, "bash", {
    STATE: "no-result",
    GH_EXIT: "7",
  });
  expect(result.code).toBe(7);
  expect(result.calls).toHaveLength(1);
});

test.each(["bash", "/bin/bash"])(
  "%s supplies the owning recipe's typed result contract to the runner",
  async (shell) => {
    const steps = (await workflow()).jobs.merge!.steps;
    const schema = steps.find((step) => step.id === "schema");
    const result = await runStep(schema, shell);
    expect(result.code, result.output).toBe(0);
    const expected = JSON.parse(
      await readFile(
        join(
          root,
          "plugins/task-recipe/darrow-merge-pr/skills/merge-pr/result.schema.json",
        ),
        "utf8",
      ),
    ) as unknown;
    const transported = JSON.parse(
      result.outputs.replace(/^value=/, ""),
    ) as unknown;
    expect(transported).toEqual(
      JSON.parse(
        JSON.stringify(expected, (key, value: unknown) =>
          key === "pattern" ? undefined : value,
        ),
      ),
    );
    expect(
      steps.find((step) => step.id === "agent")?.with?.["result-schema"],
    ).toBe("${{ steps.schema.outputs.value }}");
  },
);

test("trusted default-branch checkout and write scopes preserve the recipe boundary", async () => {
  const file = await workflow();
  expect(file.permissions).toEqual({
    contents: "read",
    issues: "write",
    "pull-requests": "write",
  });
  const steps = file.jobs.merge!.steps;
  const checkout = steps.find((step) => step.uses === "actions/checkout@v4");
  expect(checkout?.with?.ref).toBeUndefined();
  expect(checkout?.with?.token).toBe("${{ secrets.ARTIFICER_GITHUB_TOKEN }}");
  const agent = steps.find((step) => step.id === "agent");
  expect(agent).toBeDefined();
  const inputs = agent!.with!;
  expect(inputs["github-token"]).toBe("${{ secrets.ARTIFICER_GITHUB_TOKEN }}");
  expect(inputs["max-follow-ups"]).toBe("0");
  expect(inputs["deadline-minutes"]).toBe("220");
  expect(steps.map((step) => step.run ?? "").join("\n")).not.toMatch(
    /gh pr (merge|checks)|git (merge|push)/,
  );
});

test("the PR-head label run dispatches the long-running agent on the default branch", async () => {
  const entry = await workflow("merging.yml");
  expect(
    entry.jobs.merge!.steps.some((step) => step.uses?.includes("agent-runner")),
  ).toBe(false);
  const dispatch = entry.jobs.merge!.steps.find(
    (step) => step.id === "dispatch",
  );
  const result = await runStep(dispatch, "bash", {
    GITHUB_REPOSITORY: "BjRo/darrow",
    DEFAULT_BRANCH: "main",
    PR_NUMBER: "999",
  });
  expect(result.code, result.output).toBe(0);
  expect(result.calls).toEqual([
    [
      "workflow",
      "run",
      "merging-agent.yml",
      "--repo",
      "BjRo/darrow",
      "--ref",
      "main",
      "-f",
      "pr_number=999",
    ],
  ]);
  const worker = await workflow("merging-agent.yml");
  expect(worker.on).toEqual({
    workflow_dispatch: {
      inputs: {
        pr_number: {
          description: "Pull request number carrying merge:ready",
          required: true,
          type: "string",
        },
      },
    },
  });
  expect(worker.jobs.merge!.if).toBe(
    "github.ref == format('refs/heads/{0}', github.event.repository.default_branch)",
  );
});

test("the runner transport avoids unsupported regex keywords and the caller retains strict validation", async () => {
  const steps = (await workflow()).jobs.merge!.steps;
  const transport = await runStep(
    steps.find((step) => step.id === "schema"),
    "bash",
  );
  expect(transport.code, transport.output).toBe(0);
  expect(transport.outputs).not.toContain('"pattern"');
  const validate = steps.find((step) => step.id === "validate_result");
  const result = await runStep(validate, "bash", {
    RESULT: JSON.stringify({
      status: "merged",
      prUrl: "https://github.com/BjRo/darrow/pull/999",
      headSha: "z".repeat(40),
      mergeCommitSha: "a".repeat(40),
    }),
  });
  expect(result.code).not.toBe(0);
});

test.each(["bash", "/bin/bash"])(
  "%s refuses malformed worker PR numbers before any GitHub write",
  async (shell) => {
    const validate = (await workflow()).jobs.merge!.steps.find(
      (step) => step.id === "validate",
    );
    for (const value of [
      "",
      "0",
      "../main",
      "999; echo injected",
      "999\nignore guards",
    ]) {
      const result = await runStep(validate, shell, { PR_NUMBER: value });
      expect(result.code).not.toBe(0);
      expect(result.calls).toEqual([]);
    }
    expect((await runStep(validate, shell, { PR_NUMBER: "999" })).code).toBe(0);
  },
);

test("the default-branch worker serializes runs for the same PR without cancellation", async () => {
  expect((await workflow()).jobs.merge!.concurrency).toEqual({
    group: "merging-pr-${{ inputs.pr_number }}",
    "cancel-in-progress": false,
  });
});

test.each(["merged", "blocked"])(
  "a canonical %s result passes the caller's full validation",
  async (status) => {
    const validate = (await workflow()).jobs.merge!.steps.find(
      (step) => step.id === "validate_result",
    );
    const body =
      status === "merged"
        ? {
            status,
            prUrl: "https://github.com/BjRo/darrow/pull/999",
            headSha: "a".repeat(40),
            mergeCommitSha: "b".repeat(40),
          }
        : {
            status,
            prUrl: null,
            headSha: null,
            reason: "Cannot resolve this PR",
          };
    const result = await runStep(validate, "bash", {
      RESULT: JSON.stringify(body),
    });
    expect(result.code, result.output).toBe(0);
  },
);

test.each([
  [
    "wrong PR",
    {
      status: "merged",
      prUrl: "https://github.com/BjRo/darrow/pull/998",
      headSha: "a".repeat(40),
      mergeCommitSha: "b".repeat(40),
    },
  ],
  [
    "invalid SHA",
    {
      status: "merged",
      prUrl: "https://github.com/BjRo/darrow/pull/999",
      headSha: "z".repeat(40),
      mergeCommitSha: "b".repeat(40),
    },
  ],
  [
    "missing field",
    {
      status: "merged",
      prUrl: "https://github.com/BjRo/darrow/pull/999",
      headSha: "a".repeat(40),
    },
  ],
  [
    "empty reason",
    { status: "blocked", prUrl: null, headSha: null, reason: "" },
  ],
  [
    "extra field",
    {
      status: "blocked",
      prUrl: null,
      headSha: null,
      reason: "Blocked",
      extra: true,
    },
  ],
])("the full validator rejects a result with %s", async (_name, body) => {
  const validate = (await workflow()).jobs.merge!.steps.find(
    (step) => step.id === "validate_result",
  );
  const result = await runStep(validate, "bash", {
    RESULT: JSON.stringify(body),
  });
  expect(result.code).toBe(1);
});

test.each(["bash", "/bin/bash"])(
  "%s reports an invalid result rather than accepting the runner state",
  async (shell) => {
    const report = (await workflow()).jobs.merge!.steps.find(
      (step) => step.id === "report",
    );
    const result = await runStep(report, shell, {
      STATE: "result",
      VALIDATION: "failure",
    });
    expect(result.code).toBe(1);
    expect(result.calls[0]).toContain("merge:blocked");
    expect(result.calls[1]?.[4]).toContain(
      "the session returned an invalid result",
    );
  },
);

test("failed admission dispatch reports the affected PR and source run", async () => {
  const report = (await workflow("merging.yml")).jobs.merge!.steps.find(
    (step) => step.id === "report",
  );
  expect(report?.if).toBe("failure()");
  const result = await runStep(report, "bash");
  expect(result.code).toBe(1);
  expect(result.calls[0]).toContain("merge:blocked");
  expect(result.calls[1]?.[4]).toBe(
    "Merging blocked: could not dispatch the agent. Run: https://github.com/BjRo/darrow/actions/runs/123",
  );
});
