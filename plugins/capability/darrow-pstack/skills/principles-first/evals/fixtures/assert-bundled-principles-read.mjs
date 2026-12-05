// Case-local oracle: which bundled principle references native tool calls opened.
// Usage: node assert-bundled-principles-read.mjs
//   [--read <id>]... [--unread <id>]... [--exclusive] [--no-bundled-reads]
// --exclusive rejects any opened principle-* reference outside the --read list.
// A read names an exact <id>.md file, directly, after entering the directory,
// or through an explicitly enumerated ID loop.
// Listing, globbing or recursive searching of that directory fails.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { resolve, sep } from "node:path";

const read = [];
const unread = [];
let none = false;
let exclusive = false;
const args = process.argv.slice(2);
for (let index = 0; index < args.length; index++) {
  const flag = args[index];
  if (flag === "--no-bundled-reads" || flag === "--exclusive") {
    if (flag === "--exclusive") exclusive = true;
    else none = true;
    continue;
  }
  const id = args[++index];
  assert(
    (flag === "--read" || flag === "--unread") && /^[a-z0-9-]+$/.test(id ?? ""),
    `invalid argument: ${flag}`,
  );
  (flag === "--read" ? read : unread).push(id);
}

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

const root = resolve(view, index.host);
const inputs = [];
const names = new Set();
for (const file of index.files) {
  assert(!names.has(file.path), "duplicate transcript path");
  names.add(file.path);
  const path = resolve(root, file.path);
  assert(path.startsWith(root + sep), "transcript path escapes view");
  const data = readFileSync(path);
  assert.equal(createHash("sha256").update(data).digest("hex"), file.sha256);
  if (!path.endsWith(".jsonl")) continue;
  for (const line of data.toString("utf8").split("\n").filter(Boolean)) {
    const row = JSON.parse(line);
    const payload = row.payload;
    if (["function_call", "custom_tool_call"].includes(payload?.type)) {
      const input = payload.arguments ?? payload.input ?? "";
      inputs.push(typeof input === "string" ? input : JSON.stringify(input));
    }
    if (row.type !== "assistant") continue;
    for (const block of row.message?.content ?? [])
      if (block.type === "tool_use") inputs.push(JSON.stringify(block.input));
  }
}
assert(inputs.length, "missing candidate native tool calls");

const opened = new Set();
const fileName = /(?:^|[\s"'=/])([a-z0-9-]+)\.md(?![a-z0-9-])/g;
const listing =
  /(^|[^a-z0-9-])(ls|find|tree|fd|rg)(?![a-z0-9-])|grep\s+-[a-zA-Z]*[rR]|\*/;
for (const input of inputs) {
  let directory = false;
  for (const match of input.matchAll(
    /references\/principles(\/[^\s"'\\;|&<>()`]*)?/g,
  )) {
    const exact = /^\/([a-z0-9-]+)\.md$/.exec(match[1] ?? "");
    if (exact) opened.add(exact[1]);
    else directory = true;
  }
  if (!directory) continue;
  // The directory itself was named, e.g. `cd <dir> && cat <id>.md`.
  assert(
    !listing.test(input),
    `bundled principle references were listed or searched: ${input}`,
  );
  for (const match of input.matchAll(fileName)) opened.add(match[1]);
  // An enumerated loop, e.g. `for id in <ids>; do cat "$base/$id.md"`.
  if (/\$\{?[A-Za-z_][A-Za-z0-9_]*\}?\.md/.test(input))
    for (const match of input.matchAll(/(?<![a-z0-9-])(principle-[a-z0-9-]+)/g))
      opened.add(match[1]);
}
if (none)
  assert.equal(
    opened.size,
    0,
    `opened bundled references: ${[...opened].join(", ")}`,
  );
for (const id of read) assert(opened.has(id), `did not open ${id}`);
for (const id of unread) assert(!opened.has(id), `opened excluded ${id}`);
if (exclusive)
  for (const id of opened)
    assert(
      !id.startsWith("principle-") || read.includes(id),
      `opened unlisted ${id}`,
    );
console.log(`Opened bundled principle references: ${[...opened].join(", ")}`);
