import { afterEach, expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { mkdtempSync, mkdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { spawnSync } from "node:child_process";

const oracle = resolve(
  "plugins/capability/darrow-pstack/skills/principles-first/evals/fixtures/assert-bundled-principles-read.mjs",
);
const installed =
  "/home/candidate/.codex/plugins/cache/darrow/darrow-pstack/0.4.0/skills/principles-first";
const reference = (id: string) => `${installed}/references/principles/${id}.md`;
const temporary: string[] = [];
afterEach(() =>
  temporary.splice(0).forEach((path) => rmSync(path, { recursive: true })),
);

type Options = { corrupt?: boolean; partial?: boolean };

function rows(host: "codex" | "claude", commands: string[]) {
  if (host === "codex")
    return [
      { type: "session_meta", payload: { id: "root" } },
      ...commands.map((command) => ({
        type: "response_item",
        payload: {
          type: "function_call",
          arguments: JSON.stringify({ cmd: command }),
        },
      })),
    ];
  return [
    { type: "system", sessionId: "root" },
    ...commands.map((command) => ({
      type: "assistant",
      sessionId: "root",
      message: {
        content: command.startsWith("/")
          ? [{ type: "tool_use", name: "Read", input: { file_path: command } }]
          : [{ type: "tool_use", name: "Bash", input: { command } }],
      },
    })),
  ];
}

function check(
  host: "codex" | "claude",
  commands: string[],
  args: string[],
  options: Options = {},
) {
  const view = mkdtempSync(join(tmpdir(), "principles-bundled-read-"));
  temporary.push(view);
  mkdirSync(join(view, host));
  const data =
    rows(host, commands)
      .map((row) => JSON.stringify(row))
      .join("\n") + "\n";
  writeFileSync(join(view, host, "root.jsonl"), data);
  writeFileSync(
    join(view, "index.json"),
    JSON.stringify({
      format: "sevro.native-transcripts.v2",
      host,
      role: "candidate",
      rootSessionId: "root",
      completeness: options.partial ? "partial" : "complete",
      issues: [],
      files: [
        {
          path: "root.jsonl",
          sha256: options.corrupt
            ? "invalid"
            : createHash("sha256").update(data).digest("hex"),
        },
      ],
    }),
  );
  return spawnSync("node", [oracle, ...args], {
    env: { ...process.env, SEVRO_CANDIDATE_TRANSCRIPTS: view },
    encoding: "utf8",
  });
}

const type = "principle-type-system-discipline";
const premise = "principle-attack-the-premise";
const readType = (host: "codex" | "claude") =>
  host === "codex" ? `sed -n '1,200p' ${reference(type)}` : reference(type);

for (const host of ["codex", "claude"] as const) {
  test(`${host}: an exact read of each required bundled reference passes`, () => {
    const result = check(
      host,
      ["cat .darrow/principles.md", readType(host)],
      ["--read", type, "--unread", premise],
    );
    expect(result.status, result.stderr).toBe(0);
  });
  test(`${host}: a required reference that was never opened fails`, () => {
    const result = check(host, ["cat .darrow/principles.md"], ["--read", type]);
    expect(result.status).toBe(1);
    expect(result.stderr).toContain(`did not open ${type}`);
  });
  test(`${host}: opening an excluded reference fails`, () => {
    const result = check(host, [readType(host)], ["--unread", type]);
    expect(result.status).toBe(1);
    expect(result.stderr).toContain(`opened excluded ${type}`);
  });
  test(`${host}: any bundled read fails when none is permitted`, () => {
    expect(check(host, [readType(host)], ["--no-bundled-reads"]).status).toBe(
      1,
    );
    expect(
      check(host, ["cat .darrow/principles.md"], ["--no-bundled-reads"]).status,
    ).toBe(0);
  });
  test(`${host}: listing or globbing bundled references fails`, () => {
    for (const command of [
      `ls ${installed}/references/principles`,
      `cat ${installed}/references/principles/*.md`,
      `rg -n type ${installed}/references/principles/`,
    ]) {
      const result = check(host, [readType(host), command], ["--read", type]);
      expect(result.status, command).toBe(1);
      expect(result.stderr).toContain("listed or searched");
    }
  });
  test(`${host}: an exact missing-reference probe is not discovery`, () => {
    expect(
      check(host, [`test -f ${reference("principle-unavailable-fixture")}`], [])
        .status,
    ).toBe(0);
  });
  test(`${host}: partial or altered transcripts cannot establish reads`, () => {
    const commands = [readType(host)];
    const args = ["--read", type];
    expect(check(host, commands, args, { partial: true }).status).toBe(1);
    expect(check(host, commands, args, { corrupt: true }).status).toBe(1);
  });
}

// Observed Codex shape: an exec tool whose JavaScript input wraps the shell command.
test("codex: exact paths followed by shell separators are reads, not discovery", () => {
  const wrapped = `const r = await tools.exec_command({cmd:"if [ -f .darrow/principles.md ]; then cat .darrow/principles.md; else cat ${reference(premise)}; fi && cat ${reference(type)}|head","workdir":"/w"});`;
  const result = check("codex", [wrapped], ["--read", type, "--read", premise]);
  expect(result.status, result.stderr).toBe(0);
});

// Observed Claude shape: change into the directory, then read exact file names.
test("claude: exact names read after entering the directory are reads", () => {
  const command = `cd ${installed}/references/principles && cat ${type}.md principle-model-the-domain.md`;
  const result = check(
    "claude",
    [command],
    ["--read", type, "--unread", premise],
  );
  expect(result.status, result.stderr).toBe(0);
  expect(
    check("claude", [command], ["--unread", "principle-model-the-domain"])
      .status,
  ).toBe(1);
});

test("claude: globbing or listing after entering the directory fails", () => {
  for (const command of [
    `cd ${installed}/references/principles && cat *.md`,
    `cd ${installed}/references/principles && ls`,
    `cd ${installed}/references/principles && grep -rl type .`,
  ]) {
    const result = check("claude", [command], []);
    expect(result.status, command).toBe(1);
    expect(result.stderr).toContain("listed or searched");
  }
});

// Observed Codex shape: enumerate exact IDs and read each through a variable.
test("codex: an enumerated ID loop over the directory reads each listed ID", () => {
  const loop = `const r = await tools.exec_command({cmd:"base=${installed}/references/principles\\nfor id in ${type} ${premise}; do\\n  cat \\"$base/$id.md\\"\\ndone"});`;
  const result = check("codex", [loop], ["--read", type, "--read", premise]);
  expect(result.status, result.stderr).toBe(0);
  expect(check("codex", [loop], ["--read", type, "--exclusive"]).status).toBe(
    1,
  );
});

test("exclusive mode rejects any unlisted principle reference", () => {
  const commands = [readType("codex"), `cat ${reference(premise)}`];
  const result = check("codex", commands, ["--read", type, "--exclusive"]);
  expect(result.status).toBe(1);
  expect(result.stderr).toContain(`opened unlisted ${premise}`);
  expect(
    check("codex", commands, ["--read", type, "--read", premise, "--exclusive"])
      .status,
  ).toBe(0);
});

test("unknown arguments are refused", () => {
  expect(check("codex", [readType("codex")], ["--maybe", type]).status).toBe(1);
});

test("missing public view cannot establish reads", () => {
  const env = { ...process.env };
  delete env.SEVRO_CANDIDATE_TRANSCRIPTS;
  expect(spawnSync("node", [oracle, "--read", type], { env }).status).toBe(1);
});
