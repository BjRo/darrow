import { afterEach, expect, test } from "bun:test";
import { createHash } from "node:crypto";
import {
  cpSync,
  mkdtempSync,
  mkdirSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { spawnSync } from "node:child_process";

const skill = resolve(
  "plugins/capability/darrow-pstack/skills/principles-first",
);
const oracle = join(skill, "evals/fixtures/assert-bundled-principles-read.mjs");
const bodies = join(skill, "references/principles");
const installed = "/home/candidate/plugin/skills/principles-first";
const reference = (id: string) =>
  installed + "/references/principles/" + id + ".md";
const type = "principle-type-system-discipline";
const premise = "principle-attack-the-premise";
const body = (id = type) => readFileSync(join(bodies, id + ".md"), "utf8");
type Host = "codex" | "claude";
type Call = {
  input: string;
  output?: unknown;
  failed?: boolean;
  resultId?: string;
  codexFunction?: boolean;
};
const temporary: string[] = [];
afterEach(() =>
  temporary.splice(0).forEach((path) => rmSync(path, { recursive: true })),
);

function codexRows(call: Call, id: string) {
  return [
    {
      type: "response_item",
      payload: {
        type: call.codexFunction ? "function_call" : "custom_tool_call",
        name: "exec",
        call_id: id,
        ...(call.codexFunction
          ? { arguments: call.input }
          : { input: call.input }),
      },
    },
    ...(call.output === undefined
      ? []
      : [
          {
            type: "response_item",
            payload: {
              type: call.codexFunction
                ? "function_call_output"
                : "custom_tool_call_output",
              call_id: call.resultId ?? id,
              output: JSON.stringify({
                exit_code: call.failed ? 1 : 0,
                output: call.output,
              }),
            },
          },
        ]),
  ];
}

function claudeRows(call: Call, id: string) {
  return [
    {
      type: "assistant",
      message: {
        content: [
          {
            type: "tool_use",
            id,
            name: call.input.startsWith("/") ? "Read" : "Bash",
            input: call.input.startsWith("/")
              ? { file_path: call.input }
              : { command: call.input },
          },
        ],
      },
    },
    ...(call.output === undefined
      ? []
      : [
          {
            type: "user",
            message: {
              content: [
                {
                  type: "tool_result",
                  tool_use_id: call.resultId ?? id,
                  is_error: call.failed ?? false,
                  content: call.output,
                },
              ],
            },
          },
        ]),
  ];
}

function rows(host: Host, calls: Call[]) {
  return calls.flatMap<unknown>((call, index) =>
    host === "codex"
      ? codexRows(call, "call-" + index)
      : claudeRows(call, "call-" + index),
  );
}

function check(
  host: Host,
  calls: Call[],
  args: string[],
  options: { partial?: boolean; corrupt?: boolean } = {},
) {
  const view = mkdtempSync(join(tmpdir(), "principles-bundled-read-"));
  temporary.push(view);
  mkdirSync(join(view, host));
  cpSync(bodies, join(view, "bodies"), { recursive: true });
  const data =
    rows(host, calls)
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
  return spawnSync(
    "node",
    [oracle, "--bodies", join(view, "bodies"), ...args],
    {
      env: { ...process.env, SEVRO_CANDIDATE_TRANSCRIPTS: view },
      encoding: "utf8",
    },
  );
}

const command = (cmd: string) => JSON.stringify({ cmd });
const read = (host: Host, id = type, output: unknown = body(id)): Call => ({
  input: host === "codex" ? command("cat " + reference(id)) : reference(id),
  output,
});
const numbered = (text: string) =>
  text
    .split("\n")
    .map((line, i) => i + 1 + "\t" + line)
    .join("\n");

for (const host of ["codex", "claude"] as const) {
  test(
    host + ": pathname probes and partial reads cannot prove complete loading",
    () => {
      for (const [cmd, output] of [
        ["test -f " + reference(type), ""],
        ["echo " + reference(type), reference(type)],
        ["head -c 1 " + reference(type), "#"],
        ["if false; then cat " + reference(type) + "; fi", ""],
      ]) {
        const input = host === "codex" ? command(cmd!) : cmd!;
        expect(
          check(host, [{ input, output }], ["--read", type, "--exclusive"])
            .status,
          cmd,
        ).not.toBe(0);
      }
    },
  );
  test(
    host + ": successful complete returned content establishes loading",
    () => {
      const result = check(
        host,
        [read(host)],
        ["--read", type, "--unread", premise, "--exclusive"],
      );
      expect(result.status, result.stderr).toBe(0);
    },
  );
  test(
    host +
      ": failed, empty, partial or missing results cannot establish loading",
    () => {
      for (const call of [
        { ...read(host), failed: true },
        read(host, type, ""),
        read(host, type, body().slice(0, -20)),
        { input: read(host).input },
      ])
        expect(check(host, [call], ["--read", type]).status).not.toBe(0);
    },
  );
  test(host + ": a result from another tool call cannot satisfy a read", () => {
    const calls = [
      read(host, type, ""),
      {
        input: host === "codex" ? command("echo unrelated") : "echo unrelated",
        output: body(),
      },
    ];
    expect(check(host, calls, ["--read", type]).status).not.toBe(0);
    expect(
      check(host, [{ ...read(host), resultId: "other-call" }], ["--read", type])
        .status,
    ).not.toBe(0);
  });
  test(
    host + ": line-numbered Read output preserves complete-body evidence",
    () => {
      const result = check(
        host,
        [read(host, type, numbered(body()))],
        ["--read", type],
      );
      expect(result.status, result.stderr).toBe(0);
    },
  );
  test(
    host + ": ordered read fragments can establish the complete body",
    () => {
      const cut = body().indexOf("\n\n") + 2;
      const result = check(
        host,
        [
          read(host, type, body().slice(0, cut)),
          read(host, type, body().slice(cut)),
        ],
        ["--read", type],
      );
      expect(result.status, result.stderr).toBe(0);
    },
  );
  test(
    host + ": existence and pathname-only probes do not count as reads",
    () => {
      for (const cmd of [
        "test -f " + reference(type),
        "echo " + reference(type),
        'test -f "' + reference(type) + '";\n',
      ]) {
        const result = check(
          host,
          [
            {
              input: host === "codex" ? command(cmd) : cmd,
              output: "",
            },
          ],
          ["--no-bundled-reads"],
        );
        expect(result.status, result.stderr).toBe(0);
      }
    },
  );
  test(host + ": excluded and partial body reads fail negative checks", () => {
    for (const output of [body(), "#"])
      expect(
        check(host, [read(host, type, output)], ["--no-bundled-reads"]).status,
      ).toBe(1);
    expect(check(host, [read(host)], ["--unread", type]).status).toBe(1);
  });
  test(host + ": ambiguous branches cannot establish absence", () => {
    const cmd = "if some_condition; then cat " + reference(type) + "; fi";
    expect(
      check(
        host,
        [
          {
            input: host === "codex" ? command(cmd) : cmd,
            output: "",
          },
        ],
        ["--no-bundled-reads"],
      ).status,
    ).toBe(1);
  });
  test(host + ": confirmed failed reads expose no body", () => {
    const result = check(
      host,
      [
        {
          ...read(host, type, "No such file"),
          failed: true,
        },
      ],
      ["--no-bundled-reads"],
    );
    expect(result.status, result.stderr).toBe(0);
  });
  test(host + ": failed partial reads still fail every negative check", () => {
    for (const output of ["#", body().slice(0, -20)]) {
      const cmd =
        "head -c " + output.length + " " + reference(type) + "; false";
      const failed: Call = {
        input: host === "codex" ? command(cmd) : cmd,
        output,
        failed: true,
      };
      for (const args of [["--no-bundled-reads"], ["--unread", type]])
        expect(check(host, [failed], args).status, args.join(" ")).toBe(1);
      expect(
        check(
          host,
          [read(host, premise), failed],
          ["--read", premise, "--exclusive"],
        ).status,
      ).toBe(1);
    }
  });
  test(host + ": failed diagnostics cannot hide preceding body output", () => {
    const diagnostic =
      "cat: " + reference(type) + ": No such file or directory";
    for (const output of ["", diagnostic]) {
      const result = check(
        host,
        [{ ...read(host, type, output), failed: true }],
        ["--no-bundled-reads", "--unread", type],
      );
      expect(result.status, result.stderr).toBe(0);
    }
    for (const output of [
      "#\n" + diagnostic,
      diagnostic + "\n#",
      "unknown error",
    ])
      expect(
        check(
          host,
          [{ ...read(host, type, output), failed: true }],
          ["--no-bundled-reads"],
        ).status,
      ).toBe(1);
  });
  test(host + ": listing or globbing the bundled directory is refused", () => {
    for (const cmd of [
      "ls " + installed + "/references/principles",
      "cat " + installed + "/references/principles/*.md",
    ]) {
      const result = check(
        host,
        [
          {
            input: host === "codex" ? command(cmd) : cmd,
            output: "",
          },
        ],
        [],
      );
      expect(result.status).toBe(1);
      expect(result.stderr).toContain("listed or searched");
    }
  });
  test(host + ": partial or altered transcripts cannot establish reads", () => {
    for (const options of [{ partial: true }, { corrupt: true }])
      expect(check(host, [read(host)], ["--read", type], options).status).toBe(
        1,
      );
  });
}

test("codex: wrapped exec output retains the body and its call identity", () => {
  const result = check(
    "codex",
    [
      {
        input:
          'const r = await tools.exec_command({cmd:"cat ' +
          reference(type) +
          '"}); text(r.output);',
        output: [
          {
            type: "input_text",
            text: "Script completed\nWall time 0.1 seconds\nOutput:\n",
          },
          { type: "input_text", text: body() },
        ],
      },
    ],
    ["--read", type],
  );
  expect(result.status, result.stderr).toBe(0);
});

test("one executed branch cannot credit an unexecuted alternative", () => {
  const cmd =
    "if true; then cat " +
    reference(type) +
    "; else cat " +
    reference(premise) +
    "; fi";
  const result = check(
    "codex",
    [{ input: command(cmd), output: body() }],
    ["--read", type, "--read", premise],
  );
  expect(result.status).toBe(1);
  expect(result.stderr).toContain("did not load complete body: " + premise);
});

test("codex: function-call results and wrapped existence probes remain distinct", () => {
  const complete = check(
    "codex",
    [{ ...read("codex"), codexFunction: true }],
    ["--read", type],
  );
  expect(complete.status, complete.stderr).toBe(0);
  const probe = check(
    "codex",
    [
      {
        input:
          'const r = await tools.exec_command({cmd:"test -f ' +
          reference(type) +
          '"}); text(r.output);',
        output: [
          {
            type: "input_text",
            text: "Script completed\nWall time 0.1 seconds\nOutput:\n",
          },
        ],
      },
    ],
    ["--no-bundled-reads"],
  );
  expect(probe.status, probe.stderr).toBe(0);
});

test("exact names after cd and enumerated loops still require returned bodies", () => {
  for (const input of [
    "cd " +
      installed +
      "/references/principles && cat " +
      type +
      ".md " +
      premise +
      ".md",
    "base=" +
      installed +
      "/references/principles\nfor id in " +
      type +
      " " +
      premise +
      '; do cat "$base/$id.md"; done',
  ]) {
    const result = check(
      "claude",
      [{ input, output: body() + body(premise) }],
      ["--read", type, "--read", premise, "--exclusive"],
    );
    expect(result.status, result.stderr).toBe(0);
    expect(
      check("claude", [{ input, output: body() }], ["--read", premise]).status,
    ).toBe(1);
  }
});

test("exclusive mode rejects a complete unlisted body", () => {
  const calls = [read("codex"), read("codex", premise)];
  expect(check("codex", calls, ["--read", type, "--exclusive"]).status).toBe(1);
  const result = check("codex", calls, [
    "--read",
    type,
    "--read",
    premise,
    "--exclusive",
  ]);
  expect(result.status, result.stderr).toBe(0);
  expect(
    check(
      "codex",
      [read("codex", type, body() + body(premise))],
      ["--read", type, "--exclusive"],
    ).status,
  ).toBe(1);
});

test("invalid arguments and a missing public view are refused", () => {
  expect(check("codex", [read("codex")], ["--maybe", type]).status).toBe(1);
  const env = { ...process.env };
  delete env.SEVRO_CANDIDATE_TRANSCRIPTS;
  expect(
    spawnSync("node", [oracle, "--bodies", bodies, "--read", type], { env })
      .status,
  ).toBe(1);
});
