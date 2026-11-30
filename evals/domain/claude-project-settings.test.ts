import { fixtureExtensionRequest } from "./fixture-command";
import { afterEach, expect, test } from "bun:test";
import { mkdir, mkdtemp, realpath, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { parse as parseYaml } from "yaml";
import { claudeProjectSettingsArgs } from "../sevro-extension/run";

const repositoryRoot = resolve(import.meta.dir, "../..");
const hookFreeRuntime = join(
  repositoryRoot,
  "evals/sevro-extension/runtime-repository-skills.json",
);
const roots: string[] = [];

afterEach(async () => {
  await Promise.all(
    roots.splice(0).map((root) => rm(root, { recursive: true, force: true })),
  );
});

async function project(fields: Record<string, unknown>) {
  const root = await realpath(
    await mkdtemp(join(tmpdir(), "darrow-claude-project-settings-")),
  );
  roots.push(root);
  const cases = join(root, "evals/experiments/sample/cases");
  await mkdir(cases, { recursive: true });
  await writeFile(
    join(cases, "probe.yaml"),
    JSON.stringify({
      id: "probe",
      prompt: "Return ready.",
      fixture: {
        commits: [
          { message: "chore: init", files: { "README.md": "ready\n" } },
        ],
      },
      checks: [],
      ...fields,
    }),
  );
  return pathToFileURL(root).href;
}

async function resolveProbe(projectRoot: string) {
  const { cases } = await fixtureExtensionRequest<{ cases: unknown[] }>(
    "resolve",
    { projectRoot, selectors: { caseIds: ["probe"] }, configuration: {} },
  );
  return cases[0];
}

function prepare(selected: unknown, id: string, capabilities: string[]) {
  return fixtureExtensionRequest("prepare", {
    case: selected,
    host: { id, capabilities },
    condition: "passive",
    configuration: {},
  });
}

test("a Claude project-settings case refuses a host without repository skills", async () => {
  const selected = await resolveProbe(
    await project({ claude_project_settings: true }),
  );
  await expect(prepare(selected, "sevro.host.claude", [])).rejects.toThrow(
    "claude_project_settings cases require --claude-project-settings",
  );
  await prepare(selected, "sevro.host.claude", [
    "sevro.claude.repository-invocation",
  ]);
  await prepare(selected, "sevro.host.codex", []);
});

test("claude_project_settings accepts only true on a Claude-capable case", async () => {
  for (const [fields, error] of [
    [{ claude_project_settings: false }, "must be true when present"],
    [{ claude_project_settings: "yes" }, "must be true when present"],
    [
      { claude_project_settings: true, harnesses: ["codex"] },
      "requires the Claude harness",
    ],
  ] as const)
    await expect(resolveProbe(await project(fields))).rejects.toThrow(error);
});

test("Claude project-settings cases get the hook-free repository runtime", async () => {
  const id = "claude-readiness-ready-continues";
  expect(
    await claudeProjectSettingsArgs(repositoryRoot, id, ["--host", "claude"]),
  ).toEqual([
    "--runtime-config-file",
    hookFreeRuntime,
    "--claude-project-settings",
  ]);
  expect(
    await claudeProjectSettingsArgs(repositoryRoot, id, [
      "--host",
      "claude",
      "--runtime-config-file",
      "/explicit/runtime.json",
      "--claude-project-settings",
    ]),
  ).toEqual([]);
  expect(
    await claudeProjectSettingsArgs(repositoryRoot, id, ["--host", "codex"]),
  ).toEqual([]);
  expect(
    await claudeProjectSettingsArgs(
      repositoryRoot,
      "goal-claude-direct-completion",
      ["--host", "claude"],
    ),
  ).toEqual([]);
});

const CLAUDE_FIXTURE_INSTALL =
  /adaptive-goal-fixture install \S+ \S+ \S+ (?:claude|both)\b/;

test("Claude cases that install .claude fixture skills declare claude_project_settings", async () => {
  const missing: string[] = [];
  const glob = new Bun.Glob("plugins/*/*/skills/*/evals/*.yaml");
  for await (const source of glob.scan({ cwd: repositoryRoot })) {
    const value = parseYaml(
      await Bun.file(join(repositoryRoot, source)).text(),
    ) as {
      id: string;
      harnesses?: string[];
      fixture?: { setup?: string };
      claude_project_settings?: boolean;
    };
    const claude = !value.harnesses || value.harnesses.includes("claude");
    if (
      claude &&
      CLAUDE_FIXTURE_INSTALL.test(value.fixture?.setup ?? "") &&
      value.claude_project_settings !== true
    )
      missing.push(value.id);
  }
  expect(missing).toEqual([]);
});
