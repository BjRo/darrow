import { afterEach, expect, test } from "bun:test";
import { mkdir, mkdtemp, realpath, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { captureTestCommand } from "../test-command";
import { evalImpact, type EvalImpact } from "../impact/impact";

const repository = resolve(import.meta.dir, "../..");
const cli = resolve(import.meta.dir, "../runner/impact.ts");
const roots: string[] = [];

afterEach(async () => {
  await Promise.all(
    roots.splice(0).map((root) => rm(root, { recursive: true, force: true })),
  );
});

type Case = { id: string; harnesses?: string[]; plugins?: string[] };

const CASES: Record<string, Case[]> = {
  "plugins/capability/provider/skills/provide": [
    { id: "provide-own" },
    { id: "provide-codex", harnesses: ["codex"] },
  ],
  "plugins/orchestration/middle/skills/middle": [
    { id: "middle-uses-provider", plugins: ["plugins/capability/provider"] },
    {
      id: "middle-uses-provider-claude",
      harnesses: ["claude"],
      plugins: ["plugins/capability/provider"],
    },
    { id: "middle-other" },
  ],
  "plugins/task-recipe/top/skills/top": [
    { id: "top-composed", plugins: ["plugins/orchestration/middle"] },
    { id: "top-unavailable" },
  ],
};

function fixtureMap() {
  return {
    format: "darrow-eval-impact-map-v1",
    components: {
      provider: {
        plugin: "plugins/capability/provider",
        paths: ["plugins/capability/provider/**"],
        excludePaths: ["plugins/capability/provider/README.md"],
        evals: [{ skill: "plugins/capability/provider/skills/provide" }],
      },
      middle: {
        plugin: "plugins/orchestration/middle",
        paths: ["plugins/orchestration/middle/**"],
        evals: [{ plugin: "plugins/orchestration/middle" }],
      },
      top: {
        plugin: "plugins/task-recipe/top",
        paths: ["plugins/task-recipe/top/**"],
        evals: [{ plugin: "plugins/task-recipe/top" }],
      },
    },
    relationships: [
      {
        id: "provider-outcomes-to-middle",
        provider: "provider",
        consumer: "middle",
        behavior: "provider outcomes",
        paths: ["plugins/capability/provider/skills/provide/SKILL.md"],
        evals: [
          {
            caseIds: ["middle-uses-provider", "middle-uses-provider-claude"],
          },
        ],
        harnesses: ["codex", "claude"],
        trials: 1,
        jobs: 1,
      },
      {
        id: "middle-delivery-to-top",
        provider: "middle",
        consumer: "top",
        behavior: "middle delivery",
        evals: [{ plugin: "plugins/task-recipe/top" }],
        harnesses: ["codex", "claude"],
        trials: 1,
        jobs: 1,
      },
    ],
  };
}

async function fixture(map: unknown = fixtureMap()) {
  const root = await realpath(await mkdtemp(join(tmpdir(), "darrow-impact-")));
  roots.push(root);
  for (const [skill, cases] of Object.entries(CASES)) {
    await mkdir(join(root, skill, "evals"), { recursive: true });
    await writeFile(join(root, skill, "SKILL.md"), "---\nname: x\n---\n");
    for (const item of cases)
      await writeFile(
        join(root, skill, "evals", `${item.id}.yaml`),
        JSON.stringify({
          id: item.id,
          ...(item.harnesses ? { harnesses: item.harnesses } : {}),
          ...(item.plugins ? { additional_plugins: item.plugins } : {}),
          prompt: "Return ready.",
          checks: [],
        }),
      );
  }
  await writeFile(join(root, "plugins/capability/provider/README.md"), "x\n");
  const mapPath = join(root, "evals/impact/impact-map.json");
  await mkdir(dirname(mapPath), { recursive: true });
  await writeFile(mapPath, JSON.stringify(map));
  return { root, mapPath };
}

function commands(report: EvalImpact) {
  return report.commands.map((command) => command.command);
}

function recommendation(report: EvalImpact, harness: string, caseId: string) {
  return report.recommendations.find(
    (item) => item.harness === harness && item.caseId === caseId,
  );
}

test("selects own cases with ordinary runner defaults per eligible harness", async () => {
  const { root, mapPath } = await fixture();
  const report = await evalImpact({
    root,
    mapPath,
    paths: [
      "plugins/capability/provider/skills/provide/evals/provide-own.yaml",
    ],
  });
  expect(report.unmatched).toEqual([]);
  expect(report.selections).toEqual([
    expect.objectContaining({
      kind: "own",
      component: "provider",
      paths: [
        "plugins/capability/provider/skills/provide/evals/provide-own.yaml",
      ],
      cases: {
        codex: ["provide-codex", "provide-own"],
        claude: ["provide-own"],
      },
    }),
  ]);
  expect(commands(report)).toEqual([
    "bun eval --harness codex --case-id provide-codex --case-id provide-own",
    "bun eval --harness claude --case-id provide-own",
  ]);
});

test("follows direct and transitive consumers with one-trial commands", async () => {
  const { root, mapPath } = await fixture();
  const report = await evalImpact({
    root,
    mapPath,
    paths: ["plugins/capability/provider/skills/provide/SKILL.md"],
  });
  const downstream = report.selections.filter(
    (item) => item.kind === "downstream",
  );
  expect(downstream).toEqual([
    expect.objectContaining({
      relationship: "provider-outcomes-to-middle",
      chain: ["provider", "middle"],
      paths: ["plugins/capability/provider/skills/provide/SKILL.md"],
      cases: {
        codex: ["middle-uses-provider"],
        claude: ["middle-uses-provider", "middle-uses-provider-claude"],
      },
    }),
    expect.objectContaining({
      relationship: "middle-delivery-to-top",
      chain: ["provider", "middle", "top"],
      cases: {
        codex: ["top-composed", "top-unavailable"],
        claude: ["top-composed", "top-unavailable"],
      },
      composition: { "top-composed": true, "top-unavailable": false },
    }),
  ]);
  expect(recommendation(report, "codex", "top-unavailable")?.reasons).toEqual([
    expect.stringContaining("provider -> middle -> top"),
  ]);
  expect(commands(report)).toEqual([
    "bun eval --harness codex --case-id provide-codex --case-id provide-own",
    "bun eval --trials 1 --jobs 1 --harness codex --case-id middle-uses-provider --case-id top-composed --case-id top-unavailable",
    "bun eval --harness claude --case-id provide-own",
    "bun eval --trials 1 --jobs 1 --harness claude --case-id middle-uses-provider --case-id middle-uses-provider-claude --case-id top-composed --case-id top-unavailable",
  ]);
});

test("contract-free provider paths select own cases without downstream impact", async () => {
  const { root, mapPath } = await fixture();
  const report = await evalImpact({
    root,
    mapPath,
    paths: [
      "plugins/capability/provider/skills/provide/evals/provide-own.yaml",
    ],
  });
  expect(report.selections.map((item) => item.kind)).toEqual(["own"]);
  const readme = await evalImpact({
    root,
    mapPath,
    paths: ["plugins/capability/provider/README.md"],
  });
  expect(readme.selections).toEqual([]);
  expect(readme.unmatched).toEqual(["plugins/capability/provider/README.md"]);
});

test("reports unrelated and deleted paths without map errors", async () => {
  const { root, mapPath } = await fixture();
  const report = await evalImpact({
    root,
    mapPath,
    paths: [
      "docs/unrelated.md",
      "./plugins/orchestration/middle/skills/middle/deleted.md",
    ],
  });
  expect(report.unmatched).toEqual(["docs/unrelated.md"]);
  expect(report.selections).toEqual([
    expect.objectContaining({ kind: "own", component: "middle" }),
    expect.objectContaining({
      kind: "downstream",
      chain: ["middle", "top"],
      paths: ["plugins/orchestration/middle/skills/middle/deleted.md"],
    }),
  ]);
  await expect(
    evalImpact({ root, mapPath, paths: ["/etc/passwd"] }),
  ).rejects.toThrow("repository-relative");
  await expect(
    evalImpact({ root, mapPath, paths: ["../outside"] }),
  ).rejects.toThrow("repository-relative");
  await expect(evalImpact({ root, mapPath, paths: [] })).rejects.toThrow(
    "at least one changed path",
  );
});

test("one recommendation keeps both reasons and the own-case policy", async () => {
  const { root, mapPath } = await fixture();
  const report = await evalImpact({
    root,
    mapPath,
    paths: [
      "plugins/capability/provider/skills/provide/SKILL.md",
      "plugins/orchestration/middle/skills/middle/SKILL.md",
    ],
  });
  const overlap = recommendation(report, "codex", "middle-uses-provider");
  expect(overlap).toMatchObject({ policy: "own" });
  expect(overlap?.reasons).toEqual([
    expect.stringContaining("own evals of middle"),
    expect.stringContaining("provider -> middle"),
  ]);
  expect(
    report.recommendations.filter(
      (item) => item.harness === "codex" && item.caseId === "top-composed",
    ),
  ).toHaveLength(1);
  expect(recommendation(report, "codex", "top-composed")).toMatchObject({
    policy: "downstream",
    trials: 1,
    jobs: 1,
  });
  expect(recommendation(report, "codex", "top-composed")?.reasons).toEqual([
    expect.stringMatching(/^middle -> top: /),
    expect.stringMatching(/^provider -> middle -> top: /),
  ]);
  const own = report.commands.find(
    (command) => command.harness === "codex" && command.policy === "own",
  );
  expect(own?.caseIds).toContain("middle-uses-provider");
  expect(
    report.commands.find(
      (command) =>
        command.harness === "codex" && command.policy === "downstream",
    )?.caseIds,
  ).not.toContain("middle-uses-provider");
});

test("stale references fail even when requested paths miss the rule", async () => {
  const mutations: [string, (map: ReturnType<typeof fixtureMap>) => void][] = [
    [
      'unknown component "missing"',
      (map) => {
        map.relationships[1]!.consumer = "missing";
      },
    ],
    [
      'case ID "middle-gone" is not in the eval inventory',
      (map) => {
        map.relationships[0]!.evals = [{ caseIds: ["middle-gone"] }];
      },
    ],
    [
      'plugin "plugins/task-recipe/gone" has no eval cases',
      (map) => {
        map.components.top.evals = [{ plugin: "plugins/task-recipe/gone" }];
      },
    ],
    [
      'skill "plugins/capability/provider/skills/gone" has no eval cases',
      (map) => {
        map.components.provider.evals = [
          { skill: "plugins/capability/provider/skills/gone" },
        ];
      },
    ],
    [
      '"plugins/capability/renamed/**" matches no repository file',
      (map) => {
        map.components.provider.paths = ["plugins/capability/renamed/**"];
      },
    ],
    [
      "harnesses must name codex or claude",
      (map) => {
        map.relationships[0]!.harnesses = ["gemini"];
      },
    ],
  ];
  for (const [error, mutate] of mutations) {
    const map = fixtureMap();
    mutate(map);
    const { root, mapPath } = await fixture(map);
    await expect(
      evalImpact({ root, mapPath, paths: ["docs/unrelated.md"] }),
    ).rejects.toThrow(error);
  }
});

test("repository map covers Review, Adaptive Goal and unrelated paths", async () => {
  const review = await evalImpact({
    root: repository,
    paths: ["plugins/capability/darrow-review/skills/code-review/SKILL.md"],
  });
  const reviewChains = review.selections.map((item) =>
    item.kind === "own" ? item.component : item.chain.join(" -> "),
  );
  expect(reviewChains).toEqual([
    "review",
    "review -> adaptive-goal",
    "review -> adaptive-goal -> ticket-to-pr",
  ]);
  const goalCases = review.selections[1]!.cases;
  expect(goalCases.codex).toContain("goal-verification-existing-review");
  expect(goalCases.codex).not.toContain(
    "goal-preflight-high-risk-routine-claude",
  );
  expect(goalCases.claude).toContain("goal-preflight-high-risk-routine-claude");
  expect(review.selections[2]!.cases.codex).toContain(
    "ticket-to-pr-adaptive-goal-unavailable",
  );
  expect(review.selections[2]!.cases.claude).not.toContain(
    "ticket-to-pr-inline-assurance-composition",
  );
  for (const command of review.commands.filter(
    (item) => item.policy === "downstream",
  ))
    expect(command.command).toStartWith(
      `bun eval --trials 1 --jobs 1 --harness ${command.harness} --case-id `,
    );

  const readme = await evalImpact({
    root: repository,
    paths: ["plugins/capability/darrow-review/README.md"],
  });
  expect(readme.selections).toEqual([]);

  const goal = await evalImpact({
    root: repository,
    paths: [
      "plugins/orchestration/darrow-adaptive-goal/skills/adaptive-goal/SKILL.md",
    ],
  });
  expect(
    goal.selections.map((item) =>
      item.kind === "own" ? item.component : item.chain.join(" -> "),
    ),
  ).toEqual(["adaptive-goal", "adaptive-goal -> ticket-to-pr"]);

  const unrelated = await evalImpact({
    root: repository,
    paths: ["docs/glossary.md"],
  });
  expect(unrelated.unmatched).toEqual(["docs/glossary.md"]);
  expect(unrelated.commands).toEqual([]);
});

test("command prints reasons and commands without launching evals", async () => {
  const { root, mapPath } = await fixture();
  const run = await captureTestCommand([
    process.execPath,
    cli,
    "--project-root",
    root,
    "--map",
    mapPath,
    "plugins/capability/provider/skills/provide/SKILL.md",
    "docs/unrelated.md",
  ]);
  expect(run.exitCode, run.stderr).toBe(0);
  expect(run.stdout).toContain("docs/unrelated.md: no configured impact");
  expect(run.stdout).toContain("provider -> middle -> top");
  expect(run.stdout).toContain(
    "bun eval --trials 1 --jobs 1 --harness claude --case-id middle-uses-provider",
  );
  const json = await captureTestCommand([
    process.execPath,
    cli,
    "--project-root",
    root,
    "--map",
    mapPath,
    "--json",
    "docs/unrelated.md",
  ]);
  expect(JSON.parse(json.stdout)).toMatchObject({
    format: "darrow-eval-impact-v1",
    unmatched: ["docs/unrelated.md"],
  });
  const missing = await captureTestCommand([process.execPath, cli]);
  expect(missing.exitCode).toBe(64);
  expect(missing.stderr).toContain("at least one changed path");
});
