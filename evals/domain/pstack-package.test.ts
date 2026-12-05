import { expect, test } from "bun:test";
import { cp, mkdtemp, readFile, readdir, rm } from "node:fs/promises";
import { createHash } from "node:crypto";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { parse } from "yaml";

// Independent original-source bytes: Darrow de1809c8bcd2dc29ce8d664fbf4ba8b36a259e89;
// unslop: cursor/plugins aaeb0ea3a0584995aa8f55ce44c6c5259414b896.
// Each principle body was copied as skills/<id>/SKILL.md and now ships as
// skills/principles-first/references/principles/<id>.md without its frontmatter (#432).
const principleSources: Record<string, string> = {
  "principle-attack-the-premise":
    "151f2655eece30e744747b1e423fef306254fa940115acdfaa2fa343a557e73b",
  "principle-boundary-discipline":
    "691d44948b2b3acab1588d852e0e6a7b0752c87cf7d265afe3ce71b73e4751bd",
  "principle-build-the-lever":
    "3edb81045d44aa02398503798771e9e0efa318e15db1da597ec21c70f1042e98",
  "principle-encode-lessons-in-structure":
    "8214420a74475f68b9e7bbfe72ad42d0c38caea754edfc4474490c7e193d52e2",
  "principle-exhaust-the-design-space":
    "1c0b3960899632cf0d55df6efa5bc3c1b2bbdcf9c2c2d1813503ba3d534494cb",
  "principle-experience-first":
    "8a6c0e213c65a09e7aefc91b8f534c79d9a69ca1df84147b194c87d8416acf64",
  "principle-explain-the-number":
    "0942fd8825dd0a6947604db867857eb23470840ddbd5a0d2aa492e62994d204a",
  "principle-fix-root-causes":
    "826676cdcbef347dc1845dfc36982e00bbfefd62340464b5fcb10e23ffaa44a6",
  "principle-foundational-thinking":
    "d90e9aac663a315d5e70da31548ccc418b4b745455af316fbfd9deb0a40221bd",
  "principle-guard-the-context-window":
    "20a08f40b3f98aa425069fb0cc6f8b8c11c054c11fa8506f4561a6df0706ea74",
  "principle-laziness-protocol":
    "98fd3acddcb7d78fb19b20530e4367dcfce595bd63cef16a6df6047270a51053",
  "principle-make-operations-idempotent":
    "0f2dd8fa753b7f9d355b1d34a3880368bff063c8130f1a0b1fa363145e754f09",
  "principle-migrate-callers-then-delete-legacy-apis":
    "758231591710cabaf61953d9e404d3dc2e3f5597a98e6edc1c250a9198ee334b",
  "principle-minimize-reader-load":
    "ab304f7d1b2722ee619bcb54b89f50e30d0a785efed3f9015775145c29c280b0",
  "principle-model-the-domain":
    "8aef281692749faee56813ab0c29523c055472b0e53ae1a254bad0fcdb414d67",
  "principle-never-block-on-the-human":
    "e4ef175ad7b783975123f9e9cd3ead02ea5e250f1ba19f99dfef658431652db0",
  "principle-outcome-oriented-execution":
    "e676f78951d2bb7136cc3cdfb2cb4d35c4c6318b15282e327a8f23a79f474850",
  "principle-prove-it-works":
    "4da7f696d953363db06c1a880a83847e683c30a3d44e82f93fd37dcdbe81836c",
  "principle-redesign-from-first-principles":
    "33395f89a5ff3562e3cbc0bff100f6ea7592b62d141a74690dcb343acd1d37d0",
  "principle-separate-before-serializing-shared-state":
    "e51bc06e3e836564910f0e40fb4837853bd7b0b045909e89c515ad768f8c064b",
  "principle-sequence-verifiable-units":
    "e56681bf9f721cb025763998a011d566b025735b35fa07d77385193b7e703ad5",
  "principle-subtract-before-you-add":
    "57816950cf4f835f84713e27cbe1bf7522fbb35dd50e53e10070129a4a982351",
  "principle-test-behavior-not-implementation":
    "00cdc968e4f029cead526e90e4cd8a5e298eb25a95ac23c8a35f9287a774b906",
  "principle-type-system-discipline":
    "29e327d4c05cced12a6acd8e21099553ef6c966c2dbf2c01093852a4c6b547f7",
};

const sourceDigests: Record<string, string> = {
  // Darrow added the citation rule after the copy (#359), then contained
  // bundled references and named principles (#432); original bytes
  // dbf5776a99ffe22a355d9000cdcf8e159a7134624e3535060ba10a8f13e1964a.
  "skills/principles-first/SKILL.md":
    "564061cd05a883749272cace46fa5f18577ba5528c1144a0141535c06e5cf2f7",
  // Wording for contained bodies changed (#432); original bytes
  // 4cde61bc851f2173e6135a378b8552d5f29524359cfe388917a27d480064bde4.
  "skills/setup-principles/SKILL.md":
    "1e809d4a881493ab45f437b68fd0a70a0ce92eb71761772ad69f708b93f56754",
  "skills/principles-first/assets/default-principles.md":
    "649fb1d7ccbf0727903a538431524bb38118f7c48c301c13b563694b43c7703c",
  "skills/unslop/SKILL.md":
    "2b823fd069e031c1420180be8e0d4f5e2fd25bf2c428049e5c835c59a489b5e0",
};

const workflowSources: Record<string, string> = {
  "skills/benchmark-checklist/SKILL.md":
    "5efd79495e3eebf3b53814861330fe812458212958f8f009492e866c329161f6",
  "skills/blast-radius/SKILL.md":
    "4248d03e22365207d2e5f90c9542720f80a88a6b42fd542ef88dde3cf9f9223f",
  "skills/correct/SKILL.md":
    "e347045d00c967a0b831ef883cc6ac79d21329aa10b5968637df95de7febf0ba",
  "skills/create-verification-skill/SKILL.md":
    "d353973547bf8ad8977eca645f4cd4feaed0d32f4b43d1448f906b0a76c4d694",
  "skills/create-verification-skill/references/feature-map-example/README.md":
    "cb7bd782cf89968a4ba3d58a5151db837430db92d19a6f52a906973b77b516ba",
  "skills/create-verification-skill/references/feature-map-example/create-note.md":
    "644a44c74f35d38c2feb7cd05a0121fdebbb623e8dc376c185b565a581d1ccf7",
  "skills/create-verification-skill/references/feature-map-example/search.md":
    "6e87b9e7f2791a7776ba1bb83f371cd285c306c67f19d245cc4dd6ca3015c823",
  "skills/maintain-verification-skill/SKILL.md":
    "515c0eaa054b3f6be1b1fb06f2c2f173c80fddb58bbcac57576f89c479bc68e8",
  "skills/reflect/SKILL.md":
    "6f6952f91514dc86257830da93a446c732a1af906f6acd5e5783dc587a29031e",
  "skills/why/SKILL.md":
    "6b65b3180f1f1bd3b696d7933daf900747410c82931d220a3f57a98addb1c0fd",
  LICENSE: "bc957ca6bee02792566a1a028d105e02e247c6e77cf057061674273da77b200e",
};
const workflowNames = Object.keys(workflowSources)
  .filter((path) => /^skills\/[^/]+\/SKILL\.md$/.test(path))
  .map((path) => path.split("/")[1]!);

test("standalone pstack package preserves selected source, contained principle bodies and both host entrypoints", async () => {
  const scratch = await mkdtemp(join(tmpdir(), "darrow-pstack-package-"));
  const artifact = join(scratch, "darrow-pstack");
  try {
    await cp(
      resolve(import.meta.dir, "../../plugins/capability/darrow-pstack"),
      artifact,
      { recursive: true },
    );
    const skills = await readdir(join(artifact, "skills"));
    expect(skills.sort()).toEqual(
      [
        ...Object.keys(sourceDigests)
          .filter((path) => path.endsWith("/SKILL.md"))
          .map((path) => path.split("/")[1]!),
        ...workflowNames,
      ].sort(),
    );
    for (const [path, digest] of Object.entries(sourceDigests)) {
      expect(
        createHash("sha256")
          .update(await readFile(join(artifact, path)))
          .digest("hex"),
        path,
      ).toBe(digest);
    }
    await expectContainedPrincipleBodies(artifact);
    await expectActivationNamesMounted(artifact, skills);
    for (const name of workflowNames) {
      const body = await readFile(
        join(artifact, "skills", name, "SKILL.md"),
        "utf8",
      );
      expect(parse(body.split("---")[1]!).name).toBe(name);
      expect(parse(body.split("---")[1]!)["disable-model-invocation"]).toBe(
        true,
      );
      const config = parse(
        await readFile(
          join(artifact, "skills", name, "agents/openai.yaml"),
          "utf8",
        ),
      );
      expect(config.policy.allow_implicit_invocation).toBe(false);
    }
    const inventory = await readFile(
      join(artifact, "references/workflows/upstream-files.sha256"),
      "utf8",
    );
    expect(
      Object.fromEntries(
        inventory
          .trim()
          .split("\n")
          .map((line) => {
            const [digest, path] = line.split("  ");
            return [path, digest];
          }),
      ),
    ).toEqual(workflowSources);
    for (const [path, digest] of Object.entries(workflowSources)) {
      if (!path.includes("/references/")) continue;
      expect(
        createHash("sha256")
          .update(await readFile(join(artifact, path)))
          .digest("hex"),
        path,
      ).toBe(digest);
    }
    expect(
      createHash("sha256")
        .update(
          await readFile(
            join(artifact, "references/workflows/UPSTREAM-LICENSE"),
          ),
        )
        .digest("hex"),
    ).toBe(workflowSources.LICENSE!);
    expect(
      await readFile(
        join(artifact, "references/workflows/upstream-provenance.txt"),
        "utf8",
      ),
    ).toContain("7a583913eb1b8d1a0ee76753d1a2cf072e7b54f9");
    const claude = JSON.parse(
      await readFile(join(artifact, ".claude-plugin/plugin.json"), "utf8"),
    );
    const codex = JSON.parse(
      await readFile(join(artifact, ".codex-plugin/plugin.json"), "utf8"),
    );
    expect(claude.name).toBe("darrow-pstack");
    expect(codex.name).toBe(claude.name);
    expect(codex.version).toBe(claude.version);
    expect(codex.skills).toBe("./skills/");
    expect(claude.license).toBe("MIT");
    const license = await readFile(join(artifact, "LICENSE"), "utf8");
    const upstreamNotice = await readFile(
      join(artifact, "UPSTREAM-LICENSE"),
      "utf8",
    );
    expect(createHash("sha256").update(upstreamNotice).digest("hex")).toBe(
      "bc957ca6bee02792566a1a028d105e02e247c6e77cf057061674273da77b200e",
    );
    expect(license.startsWith(upstreamNotice)).toBe(true);
    expect(license).toContain("Copyright (c) 2026 Lauren Tan");
    expect(license).toContain("Copyright (c) 2026 Björn Rochel");
    expect(license).toContain('THE SOFTWARE IS PROVIDED "AS IS"');
  } finally {
    await rm(scratch, { recursive: true, force: true });
  }
});

// Restoring the removed frontmatter must reproduce each original leaf's bytes.
async function expectContainedPrincipleBodies(artifact: string) {
  const defaults = await readFile(
    join(artifact, "skills/principles-first/assets/default-principles.md"),
    "utf8",
  );
  expect(
    [...defaults.matchAll(/\|\s*skill:([a-z0-9-]+)\s*\|/g)]
      .map((match) => match[1]!)
      .sort(),
  ).toEqual(Object.keys(principleSources).sort());
  for (const [id, digest] of Object.entries(principleSources)) {
    const body = await readFile(
      join(artifact, `skills/principles-first/references/principles/${id}.md`),
    );
    const frontmatter =
      `---\nname: ${id}\ndescription: Load ${id} guidance only when effective ` +
      "principles-first routing selects this leaf or the user explicitly names it. " +
      "Never select independently for ordinary engineering.\n---\n\n";
    expect(
      createHash("sha256")
        .update(Buffer.concat([Buffer.from(frontmatter), body]))
        .digest("hex"),
      id,
    ).toBe(digest);
    expect(body.toString("utf8").startsWith("---"), id).toBe(false);
  }
}

// Activation lists may name only skills this package actually mounts.
async function expectActivationNamesMounted(
  artifact: string,
  skills: string[],
) {
  const mounted = new Set(skills);
  const fields = [
    "activation_includes",
    "activation_excludes",
    "activation_sequence",
  ];
  for (const skill of skills) {
    const evals = join(artifact, "skills", skill, "evals");
    const files = await readdir(evals).catch(() => [] as string[]);
    for (const file of files.filter((name) => name.endsWith(".yaml"))) {
      const declaration = parse(await readFile(join(evals, file), "utf8"));
      const names = fields.flatMap((field) =>
        (declaration[field] ?? []).map((name: string) => `${field}: ${name}`),
      );
      expect(
        names.filter((entry) => !mounted.has(entry.split(": ")[1]!)),
        `${skill}/${file}`,
      ).toEqual([]);
    }
  }
}
