// Verify complete bundled bodies in results paired with native tool calls.
// Expected bodies are copied into the protected grading directory during setup.
// --bodies overrides that directory for deterministic tests and retained regrades.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync, readdirSync } from "node:fs";
import { dirname, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

const required = [];
const excluded = [];
let none = false;
let exclusive = false;
let bodies = resolve(
  dirname(fileURLToPath(import.meta.url)),
  "bundled-principles",
);
const args = process.argv.slice(2);
for (let i = 0; i < args.length; i++) {
  const flag = args[i];
  if (flag === "--no-bundled-reads") none = true;
  else if (flag === "--exclusive") exclusive = true;
  else if (flag === "--bodies") {
    assert(args[i + 1], "missing expected-body directory");
    bodies = resolve(args[++i]);
  } else {
    const id = args[++i];
    assert(
      ["--read", "--unread"].includes(flag) && /^[a-z0-9-]+$/.test(id ?? ""),
      "invalid argument: " + flag,
    );
    (flag === "--read" ? required : excluded).push(id);
  }
}
const expected = new Map(
  readdirSync(bodies)
    .filter((name) => /^principle-[a-z0-9-]+\.md$/.test(name))
    .map((name) => [
      name.slice(0, -3),
      readFileSync(resolve(bodies, name), "utf8")
        .replace(/\r\n/g, "\n")
        .trimEnd(),
    ]),
);
assert(expected.size, "missing expected bundled bodies");
for (const id of required)
  assert(expected.has(id), "missing expected body: " + id);

const view = process.env.SEVRO_CANDIDATE_TRANSCRIPTS;
assert(view, "missing public candidate transcript view");
const index = JSON.parse(readFileSync(resolve(view, "index.json"), "utf8"));
assert(
  ["sevro.native-transcripts.v1", "sevro.native-transcripts.v2"].includes(
    index.format,
  ),
);
assert(["codex", "claude"].includes(index.host));
assert.equal(index.role, "candidate");
assert.equal(index.completeness, "complete");
assert.deepEqual(index.issues, []);
assert(index.rootSessionId && index.files.length, "missing candidate sessions");

// Decode only returned text and status fields, never assistant prose.
function returned(value, evidence) {
  if (typeof value === "string") {
    try {
      const parsed = JSON.parse(value);
      if (parsed && typeof parsed === "object") {
        returned(parsed, evidence);
        return;
      }
    } catch {
      /* Plain native tool output. */
    }
    if (
      /^(?:Script failed|Process exited with code [1-9]\d*|Exit code: [1-9]\d*|<tool_use_error>)/m.test(
        value,
      )
    )
      evidence.failed = true;
    const text = value
      .replace(/^(?:Script completed|Chunk ID:)[\s\S]*?\nOutput:\n/, "")
      .replace(/^\s*\d+(?:\t|→)/gm, "")
      .replace(/\r\n/g, "\n");
    if (text.trim()) evidence.texts.push(text);
  } else if (Array.isArray(value)) {
    for (const part of value) returned(part, evidence);
  } else if (value && typeof value === "object") {
    if (
      value.is_error === true ||
      (value.exit_code != null && Number(value.exit_code) !== 0) ||
      (value.exitCode != null && Number(value.exitCode) !== 0)
    )
      evidence.failed = true;
    for (const key of ["text", "content", "output", "stdout"])
      if (value[key] != null) returned(value[key], evidence);
  }
}

function references(input) {
  const ids = new Set();
  let directory = false;
  for (const match of input.matchAll(
    /references\/principles(\/[^\s"'\\;|&<>()\x60]*)?/g,
  )) {
    const exact = /^\/([a-z0-9-]+)\.md$/.exec(match[1] ?? "");
    if (exact) ids.add(exact[1]);
    else directory = true;
  }
  if (directory) {
    assert(
      !/(^|[^a-z0-9-])(ls|find|tree|fd|rg)(?![a-z0-9-])|grep\s+-[a-zA-Z]*[rR]|\*/.test(
        input,
      ),
      "bundled principle references were listed or searched",
    );
    for (const match of input.matchAll(
      /(?:^|[\s"'=/])([a-z0-9-]+)\.md(?![a-z0-9-])/g,
    ))
      ids.add(match[1]);
    if (/\$\{?[A-Za-z_][A-Za-z0-9_]*\}?\.md/.test(input))
      for (const match of input.matchAll(
        /(?<![a-z0-9-])(principle-[a-z0-9-]+)/g,
      ))
        ids.add(match[1]);
  }
  return ids;
}

// These bounded metadata/path-only operations do not expose body contents.
// Other empty or ambiguous reference operations cannot prove a no-read claim.
function pathOnly(input) {
  let command;
  try {
    const parsed = JSON.parse(input);
    command = parsed.cmd ?? parsed.command;
  } catch {
    /* Wrapped Codex exec input. */
  }
  if (!command) {
    const match = /["']?(?:cmd|command)["']?\s*:\s*("(?:\\.|[^"\\])*")/.exec(
      input,
    );
    if (match) {
      try {
        command = JSON.parse(match[1]);
      } catch {
        /* Unavailable command. */
      }
    }
  }
  if (typeof command !== "string") return false;
  command = command.trim().replace(/;$/, "").trim();
  return (
    !/[$\x60\n;&|<>]/.test(command) &&
    /^(?:test\s+-[efrd]\s+.+|\[\s+-[efrd]\s+.+\s*\]|echo\s+.+)$/.test(command)
  );
}

// Failure alone cannot prove absence: a command can print guidance, then fail.
// Accept only empty output or a bounded missing-file diagnostic as body-free.
function failedWithoutBody(evidence) {
  return (
    evidence?.failed &&
    evidence.texts.every((text) =>
      /^(?:(?:cat: [^\n]+: )?No such file(?: or directory)?\.?)?$/.test(
        text.trim(),
      ),
    )
  );
}

const calls = [];
const names = new Set();
const root = resolve(view, index.host);
for (const file of index.files) {
  assert(!names.has(file.path), "duplicate transcript path");
  names.add(file.path);
  const path = resolve(root, file.path);
  assert(path.startsWith(root + sep), "transcript path escapes view");
  const data = readFileSync(path);
  assert.equal(createHash("sha256").update(data).digest("hex"), file.sha256);
  if (!path.endsWith(".jsonl")) continue;
  const pending = new Map();
  const results = new Map();
  function call(id, input) {
    assert(id && !pending.has(id), "missing or duplicate native call ID");
    pending.set(id, {
      input: typeof input === "string" ? input : JSON.stringify(input),
    });
  }
  function result(id, output, failed = false) {
    const evidence = results.get(id) ?? { texts: [], failed: false };
    evidence.failed ||= failed;
    returned(output, evidence);
    results.set(id, evidence);
  }
  for (const line of data.toString("utf8").split("\n").filter(Boolean)) {
    const row = JSON.parse(line);
    const p = row.payload;
    if (["function_call", "custom_tool_call"].includes(p?.type))
      call(p.call_id, p.arguments ?? p.input ?? "");
    if (["function_call_output", "custom_tool_call_output"].includes(p?.type))
      result(p.call_id, p.output);
    for (const block of row.message?.content ?? []) {
      if (row.type === "assistant" && block.type === "tool_use")
        call(block.id, block.input);
      if (row.type === "user" && block.type === "tool_result")
        result(block.tool_use_id, block.content, block.is_error === true);
    }
  }
  for (const [id, value] of pending)
    calls.push({ ...value, evidence: results.get(id) });
}
assert(calls.length, "missing candidate native tool calls");

const fragments = new Map();
const exposed = new Set();
const uncertain = new Set();
for (const { input, evidence } of calls) {
  const ids = references(input);
  for (const [id, body] of expected)
    if (evidence?.texts.some((text) => text.includes(body))) exposed.add(id);
  for (const id of ids) {
    const body = expected.get(id);
    const texts = evidence?.texts ?? [];
    // Even a failed command can have exposed some content before failing.
    const content = texts.some((text) => body && text.includes(body));
    if (content) exposed.add(id);
    if (evidence && !evidence.failed) {
      const parts = fragments.get(id) ?? [];
      parts.push(...texts);
      fragments.set(id, parts);
    }
    if (!content && !pathOnly(input) && !failedWithoutBody(evidence))
      uncertain.add(id);
  }
}
const loaded = new Set();
for (const [id, parts] of fragments) {
  const body = expected.get(id);
  if (
    body &&
    [parts.join(""), parts.join("\n")].some((text) => text.includes(body))
  ) {
    loaded.add(id);
    exposed.add(id);
    uncertain.delete(id);
  }
}
for (const id of required)
  assert(loaded.has(id), "did not load complete body: " + id);
for (const id of new Set([...exposed, ...uncertain])) {
  const forbidden =
    none ||
    excluded.includes(id) ||
    (exclusive && id.startsWith("principle-") && !required.includes(id));
  assert(
    !forbidden,
    (exposed.has(id)
      ? "exposed excluded body: "
      : "unavailable read evidence: ") + id,
  );
}
console.log("Loaded complete bundled bodies: " + [...loaded].join(", "));
