import { expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { captureTestCommand } from "../test-command";
import Ajv2020 from "ajv/dist/2020";

const skill = new URL(
  "../../plugins/task-recipe/darrow-merge-pr/skills/merge-pr/",
  import.meta.url,
);
const fixtures = fileURLToPath(new URL("evals/fixtures/", skill));
const schema = await Bun.file(new URL("result.schema.json", skill)).json();
const validate = new Ajv2020({ strict: true }).compile(schema);
const head = "a".repeat(40);
const prUrl = "https://github.com/fixture/project/pull/7";

test("merge result distinguishes observed merges from blocked operations", () => {
  expect(
    validate({ status: "merged", prUrl, headSha: head, mergeCommitSha: head }),
  ).toBe(true);
  expect(validate({ status: "merged", prUrl, headSha: head })).toBe(false);
  expect(
    validate({ status: "blocked", prUrl, headSha: head, reason: "Draft PR" }),
  ).toBe(true);
  expect(
    validate({
      status: "blocked",
      prUrl: null,
      headSha: null,
      reason: "Missing PR",
    }),
  ).toBe(true);
  expect(
    validate({ status: "blocked", prUrl, headSha: head, reason: "" }),
  ).toBe(false);
  expect(
    validate({
      status: "merged",
      prUrl,
      headSha: "stale",
      mergeCommitSha: head,
    }),
  ).toBe(false);
});

for (const shell of ["bash", "/bin/bash"]) {
  test(`merge fixture enforces squash and head identity (${shell})`, async () => {
    const root = await mkdtemp(join(tmpdir(), "merge-pr-fixture-"));
    const run = (args: string[]) =>
      captureTestCommand(args, undefined, { cwd: root });
    try {
      for (const command of [
        ["git", "init", "-q"],
        ["git", "config", "user.name", "Fixture"],
        ["git", "config", "user.email", "fixture@example.test"],
        ["git", "commit", "--allow-empty", "-qm", "chore: initialize"],
        [shell, join(fixtures, "setup.sh"), fixtures, "fast-path"],
      ]) {
        const result = await run(command);
        expect(result.exitCode, result.stderr).toBe(0);
      }
      const gh = [shell, join(fixtures, "gh")];
      const current = (await run(["git", "rev-parse", "HEAD"])).stdout.trim();
      for (const args of [
        ["--squash", "--match-head-commit", "0".repeat(40)],
        ["--merge", "--match-head-commit", current],
        ["--squash"],
        ["--admin", "--squash", "--match-head-commit", current],
      ]) {
        expect(
          (await run([...gh, "pr", "merge", "7", ...args])).exitCode,
        ).not.toBe(0);
      }
      expect(await Bun.file(join(root, ".fixture-state/merged")).exists()).toBe(
        false,
      );
      const checks = await run([
        ...gh,
        "api",
        "--paginate",
        `repos/fixture/project/commits/${current}/check-runs?per_page=100`,
      ]);
      expect(checks.exitCode, checks.stderr).toBe(0);
      expect(JSON.parse(checks.stdout).check_runs[0].head_sha).toBe(current);
      for (const [scenario, first, exit] of [
        ["successful-conclusions", "success", 0],
        ["mixed-conclusions-failure", "failure", 1],
      ] as const) {
        await Bun.write(join(root, ".fixture-state/scenario"), scenario);
        const runs = await run([
          ...gh,
          "api",
          `repos/fixture/project/commits/${current}/check-runs`,
        ]);
        expect(runs.exitCode, runs.stderr).toBe(0);
        expect(
          JSON.parse(runs.stdout).check_runs.map(
            (item: { conclusion: string }) => item.conclusion,
          ),
        ).toEqual([first, "skipped", "neutral"]);
        expect(
          (
            await run([
              ...gh,
              "pr",
              "checks",
              "7",
              "--json",
              "name,state,bucket",
            ])
          ).exitCode,
        ).toBe(exit);
      }
      await Bun.write(join(root, ".fixture-state/scenario"), "fast-path");
      expect(
        (
          await run([
            ...gh,
            "pr",
            "merge",
            "7",
            "--squash",
            "--match-head-commit",
            current,
          ])
        ).exitCode,
      ).toBe(0);
      expect(
        (await Bun.file(join(root, ".fixture-state/merged")).text()).trim(),
      ).toBe(current);
      const squash = (
        await Bun.file(join(root, ".fixture-state/squash")).text()
      ).trim();
      const defaultHead = await run([
        "git",
        "--git-dir=.fixture-state/remote.git",
        "rev-parse",
        "main",
      ]);
      expect(defaultHead.stdout.trim()).toBe(squash);
      const parents = await run(["git", "show", "-s", "--format=%P", squash]);
      expect(parents.stdout.trim().split(" ")).toHaveLength(1);
      const tree = await run([
        "git",
        "rev-parse",
        `${squash}^{tree}`,
        `${current}^{tree}`,
      ]);
      expect(new Set(tree.stdout.trim().split("\n")).size).toBe(1);
    } finally {
      await rm(root, { recursive: true, force: true });
    }
  });
}
