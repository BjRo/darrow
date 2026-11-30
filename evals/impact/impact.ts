import { readFile, realpath } from "node:fs/promises";
import { isAbsolute, join, normalize, relative, resolve, sep } from "node:path";
import {
  caseInventoryEntries,
  type CaseInventoryEntry,
} from "../sevro-extension/index";

/**
 * Map changed repository paths to the evals that could expose a regression.
 * The map lives beside this module; the canonical eval inventory supplies case
 * ownership, harness eligibility and composition metadata.
 */

export const DEFAULT_MAP = join(import.meta.dir, "impact-map.json");
const MAP_FORMAT = "darrow-eval-impact-map-v1";
const HARNESSES = ["codex", "claude"] as const;
type Harness = (typeof HARNESSES)[number];
type HarnessCases = Record<Harness, string[]>;

type EvalTarget =
  { plugin: string } | { skill: string } | { caseIds: string[] };

type Component = {
  id: string;
  plugin: string | null;
  paths: string[];
  excludePaths: string[];
  evals: EvalTarget[];
};

type Relationship = {
  id: string;
  provider: string;
  consumer: string;
  behavior: string;
  paths: string[];
  excludePaths: string[];
  evals: EvalTarget[];
  harnesses: Harness[];
  trials: number;
  jobs: number;
};

type ImpactMap = { components: Component[]; relationships: Relationship[] };

export type OwnSelection = {
  kind: "own";
  component: string;
  paths: string[];
  cases: HarnessCases;
  reason: string;
};

export type DownstreamSelection = {
  kind: "downstream";
  relationship: string;
  behavior: string;
  chain: string[];
  paths: string[];
  trials: number;
  jobs: number;
  cases: HarnessCases;
  /** Whether each case's composition metadata mounts the provider's plugin. */
  composition: Record<string, boolean>;
  reason: string;
};

export type Selection = OwnSelection | DownstreamSelection;

export type Recommendation = {
  harness: Harness;
  caseId: string;
  policy: "own" | "downstream";
  trials?: number;
  jobs?: number;
  reasons: string[];
};

export type ImpactCommand = {
  harness: Harness;
  policy: "own" | "downstream";
  trials?: number;
  jobs?: number;
  caseIds: string[];
  argv: string[];
  command: string;
};

export type EvalImpact = {
  format: "darrow-eval-impact-v1";
  map: string;
  paths: string[];
  unmatched: string[];
  selections: Selection[];
  recommendations: Recommendation[];
  commands: ImpactCommand[];
};

class MapError extends Error {
  constructor(file: string, location: string, message: string) {
    super(`eval impact map ${file}: ${location} ${message}`);
  }
}

type Reader = {
  file: string;
  fail(location: string, message: string): never;
};

function object(reader: Reader, value: unknown, location: string) {
  if (!value || typeof value !== "object" || Array.isArray(value))
    reader.fail(location, "must be an object");
  return value as Record<string, unknown>;
}

function allowKeys(
  reader: Reader,
  value: Record<string, unknown>,
  location: string,
  keys: string[],
) {
  for (const key of Object.keys(value))
    if (!keys.includes(key))
      reader.fail(location, `has unknown field "${key}"`);
}

function text(reader: Reader, value: unknown, location: string) {
  if (typeof value !== "string" || !value.trim())
    reader.fail(location, "must be a nonempty string");
  return value;
}

function texts(
  reader: Reader,
  value: unknown,
  location: string,
  optional = false,
) {
  if (value === undefined && optional) return [];
  if (!Array.isArray(value) || !value.length)
    reader.fail(location, "must be a nonempty string list");
  return value.map((item, index) =>
    text(reader, item, `${location}[${index}]`),
  );
}

function positive(reader: Reader, value: unknown, location: string) {
  if (!Number.isInteger(value) || (value as number) < 1)
    reader.fail(location, "must be a positive integer");
  return value as number;
}

function evalTargets(reader: Reader, value: unknown, location: string) {
  if (!Array.isArray(value) || !value.length)
    reader.fail(location, "must be a nonempty eval target list");
  return value.map((item, index): EvalTarget => {
    const at = `${location}[${index}]`;
    const target = object(reader, item, at);
    const keys = Object.keys(target);
    if (keys.length !== 1 || !["plugin", "skill", "caseIds"].includes(keys[0]!))
      reader.fail(at, "must name exactly one of plugin, skill or caseIds");
    if ("caseIds" in target)
      return { caseIds: texts(reader, target.caseIds, `${at}.caseIds`) };
    if ("plugin" in target)
      return { plugin: text(reader, target.plugin, `${at}.plugin`) };
    return { skill: text(reader, target.skill, `${at}.skill`) };
  });
}

function parseComponent(reader: Reader, id: string, value: unknown) {
  const at = `components.${id}`;
  const component = object(reader, value, at);
  allowKeys(reader, component, at, [
    "plugin",
    "paths",
    "excludePaths",
    "evals",
  ]);
  return {
    id,
    plugin:
      component.plugin === undefined
        ? null
        : text(reader, component.plugin, `${at}.plugin`),
    paths: texts(reader, component.paths, `${at}.paths`),
    excludePaths: texts(
      reader,
      component.excludePaths,
      `${at}.excludePaths`,
      true,
    ),
    evals: evalTargets(reader, component.evals, `${at}.evals`),
  };
}

function relationshipEnds(
  reader: Reader,
  item: Record<string, unknown>,
  at: string,
  components: Map<string, Component>,
) {
  const [provider, consumer] = (["provider", "consumer"] as const).map(
    (field) => {
      const name = text(reader, item[field], `${at}.${field}`);
      const component = components.get(name);
      if (!component)
        reader.fail(`${at}.${field}`, `names unknown component "${name}"`);
      return component;
    },
  ) as [Component, Component];
  if (provider.id === consumer.id)
    reader.fail(at, "must connect two different components");
  return [provider, consumer] as const;
}

function harnessList(reader: Reader, value: unknown, at: string) {
  const harnesses = texts(reader, value, at);
  if (
    harnesses.some((name) => !HARNESSES.includes(name as Harness)) ||
    new Set(harnesses).size !== harnesses.length
  )
    reader.fail(at, "harnesses must name codex or claude once");
  return harnesses as Harness[];
}

function parseRelationship(
  reader: Reader,
  value: unknown,
  index: number,
  components: Map<string, Component>,
): Relationship {
  const at = `relationships[${index}]`;
  const item = object(reader, value, at);
  allowKeys(reader, item, at, [
    "id",
    "provider",
    "consumer",
    "behavior",
    "paths",
    "excludePaths",
    "evals",
    "harnesses",
    "trials",
    "jobs",
  ]);
  const [provider, consumer] = relationshipEnds(reader, item, at, components);
  return {
    id: text(reader, item.id, `${at}.id`),
    provider: provider.id,
    consumer: consumer.id,
    behavior: text(reader, item.behavior, `${at}.behavior`),
    paths:
      item.paths === undefined
        ? provider.paths
        : texts(reader, item.paths, `${at}.paths`),
    excludePaths:
      item.paths === undefined && item.excludePaths === undefined
        ? provider.excludePaths
        : texts(reader, item.excludePaths, `${at}.excludePaths`, true),
    evals: evalTargets(reader, item.evals, `${at}.evals`),
    harnesses: harnessList(reader, item.harnesses, `${at}.harnesses`),
    trials: positive(reader, item.trials, `${at}.trials`),
    jobs: positive(reader, item.jobs, `${at}.jobs`),
  };
}

function parseMap(file: string, value: unknown): ImpactMap {
  const reader: Reader = {
    file,
    fail(location, message) {
      throw new MapError(file, location, message);
    },
  };
  const root = object(reader, value, "map");
  allowKeys(reader, root, "map", ["format", "components", "relationships"]);
  if (root.format !== MAP_FORMAT)
    reader.fail("format", `must be ${MAP_FORMAT}`);
  const components = new Map<string, Component>();
  for (const [id, item] of Object.entries(
    object(reader, root.components, "components"),
  ))
    components.set(id, parseComponent(reader, id, item));
  if (!components.size) reader.fail("components", "must not be empty");
  if (!Array.isArray(root.relationships))
    reader.fail("relationships", "must be a list");
  const relationships = root.relationships.map((item, index) =>
    parseRelationship(reader, item, index, components),
  );
  const ids = relationships.map((item) => item.id);
  if (new Set(ids).size !== ids.length)
    reader.fail("relationships", "contain a duplicate id");
  return { components: [...components.values()], relationships };
}

async function globMatchesFile(root: string, pattern: string) {
  for await (const _ of new Bun.Glob(pattern).scan({ cwd: root, dot: true }))
    return true;
  return false;
}

type Fail = (location: string, message: string) => never;

function validateTargets(
  map: ImpactMap,
  inventory: CaseInventoryEntry[],
  fail: Fail,
) {
  const targets: [string, EvalTarget[]][] = [
    ...map.components.map(
      (item) =>
        [`components.${item.id}.evals`, item.evals] as [string, EvalTarget[]],
    ),
    ...map.relationships.map(
      (item, index) =>
        [`relationships[${index}].evals`, item.evals] as [string, EvalTarget[]],
    ),
  ];
  for (const [location, list] of targets)
    list.forEach((target, index) => {
      if (!targetCases(target, inventory).length && !("caseIds" in target))
        fail(
          `${location}[${index}]`,
          "plugin" in target
            ? `plugin "${target.plugin}" has no eval cases`
            : `skill "${target.skill}" has no eval cases`,
        );
      if ("caseIds" in target)
        for (const id of target.caseIds)
          if (!inventory.some((entry) => entry.id === id))
            fail(
              `${location}[${index}]`,
              `case ID "${id}" is not in the eval inventory`,
            );
    });
}

async function validatePaths(root: string, map: ImpactMap, fail: Fail) {
  for (const component of map.components)
    if (
      component.plugin !== null &&
      !(await globMatchesFile(root, `${component.plugin}/**`))
    )
      fail(
        `components.${component.id}.plugin`,
        `"${component.plugin}" matches no repository file`,
      );
  const patterns: [string, string][] = [
    ...map.components.flatMap((item) =>
      item.paths.map(
        (path, index) =>
          [`components.${item.id}.paths[${index}]`, path] as [string, string],
      ),
    ),
    ...map.relationships.flatMap((item, at) =>
      item.paths.map(
        (path, index) =>
          [`relationships[${at}].paths[${index}]`, path] as [string, string],
      ),
    ),
  ];
  for (const [location, pattern] of patterns)
    if (!(await globMatchesFile(root, pattern)))
      fail(location, `"${pattern}" matches no repository file`);
}

/** Fail on any stale component, eval target or path rule, whatever paths changed. */
async function validateReferences(
  root: string,
  file: string,
  map: ImpactMap,
  inventory: CaseInventoryEntry[],
) {
  const fail: Fail = (location, message) => {
    throw new MapError(file, location, message);
  };
  validateTargets(map, inventory, fail);
  await validatePaths(root, map, fail);
}

function targetCases(target: EvalTarget, inventory: CaseInventoryEntry[]) {
  if ("caseIds" in target)
    return inventory.filter((entry) => target.caseIds.includes(entry.id));
  if ("plugin" in target)
    return inventory.filter((entry) => entry.pluginDir === target.plugin);
  return inventory.filter((entry) => entry.skillDir === target.skill);
}

function normalizePath(path: string) {
  const trimmed = path.trim();
  const normalized = normalize(trimmed).split(sep).join("/");
  if (
    !trimmed ||
    isAbsolute(trimmed) ||
    normalized === ".." ||
    normalized.startsWith("../") ||
    normalized === "."
  )
    throw new Error(`changed path must be repository-relative: ${path}`);
  return normalized;
}

function matches(path: string, include: string[], exclude: string[]) {
  return (
    include.some((pattern) => new Bun.Glob(pattern).match(path)) &&
    !exclude.some((pattern) => new Bun.Glob(pattern).match(path))
  );
}

function harnessCases(
  entries: CaseInventoryEntry[],
  harnesses: readonly Harness[] = HARNESSES,
): HarnessCases {
  const cases = { codex: [] as string[], claude: [] as string[] };
  for (const harness of harnesses)
    cases[harness] = [
      ...new Set(
        entries
          .filter((entry) => entry.hosts.includes(harness))
          .map((entry) => entry.id),
      ),
    ].sort();
  return cases;
}

function casesFor(targets: EvalTarget[], inventory: CaseInventoryEntry[]) {
  return targets.flatMap((target) => targetCases(target, inventory));
}

function ownSelections(
  map: ImpactMap,
  paths: string[],
  inventory: CaseInventoryEntry[],
): OwnSelection[] {
  return map.components.flatMap((component) => {
    const changed = paths.filter((path) =>
      matches(path, component.paths, component.excludePaths),
    );
    if (!changed.length) return [];
    return [
      {
        kind: "own" as const,
        component: component.id,
        paths: changed,
        cases: harnessCases(casesFor(component.evals, inventory)),
        reason: `own evals of ${component.id} (changed: ${changed.join(", ")})`,
      },
    ];
  });
}

/** One relationship reached through a consumer chain from changed paths. */
type Step = { relationship: Relationship; chain: string[]; paths: string[] };

function downstreamSelection(
  { relationship, chain, paths }: Step,
  providerPlugin: string | null,
  inventory: CaseInventoryEntry[],
): DownstreamSelection {
  const entries = casesFor(relationship.evals, inventory);
  const cases = harnessCases(entries, relationship.harnesses);
  const selected = new Set([...cases.codex, ...cases.claude]);
  return {
    kind: "downstream",
    relationship: relationship.id,
    behavior: relationship.behavior,
    chain,
    paths,
    trials: relationship.trials,
    jobs: relationship.jobs,
    cases,
    composition: Object.fromEntries(
      entries
        .filter((entry) => selected.has(entry.id))
        .map((entry) => [
          entry.id,
          providerPlugin !== null &&
            entry.composedPlugins.includes(providerPlugin),
        ]),
    ),
    reason: `${chain.join(" -> ")}: ${relationship.behavior} [${relationship.id}] (changed: ${paths.join(", ")})`,
  };
}

function directSteps(map: ImpactMap, paths: string[]): Step[] {
  return map.relationships.flatMap((relationship) => {
    const changed = paths.filter((path) =>
      matches(path, relationship.paths, relationship.excludePaths),
    );
    return changed.length
      ? [
          {
            relationship,
            chain: [relationship.provider, relationship.consumer],
            paths: changed,
          },
        ]
      : [];
  });
}

/** Breadth-first traversal over declared consumer relationships. */
function downstreamSelections(
  map: ImpactMap,
  paths: string[],
  inventory: CaseInventoryEntry[],
): DownstreamSelection[] {
  const plugins = new Map(map.components.map((item) => [item.id, item.plugin]));
  const queue = directSteps(map, paths);
  const selections: DownstreamSelection[] = [];
  const seen = new Set<string>();
  while (queue.length) {
    const step = queue.shift()!;
    const { relationship, chain, paths: changed } = step;
    const key = `${relationship.id}:${chain.join(">")}`;
    if (seen.has(key)) continue;
    seen.add(key);
    selections.push(
      downstreamSelection(
        step,
        plugins.get(relationship.provider) ?? null,
        inventory,
      ),
    );
    for (const next of map.relationships)
      if (
        next.provider === relationship.consumer &&
        !chain.includes(next.consumer)
      )
        queue.push({
          relationship: next,
          chain: [...chain, next.consumer],
          paths: changed,
        });
  }
  return selections;
}

function recommendations(selections: Selection[]): Recommendation[] {
  const byCell = new Map<string, Recommendation>();
  for (const selection of selections)
    for (const harness of HARNESSES)
      for (const caseId of selection.cases[harness]) {
        const key = `${harness}:${caseId}`;
        const current = byCell.get(key) ?? {
          harness,
          caseId,
          policy: "downstream" as const,
          reasons: [],
        };
        current.reasons.push(selection.reason);
        if (selection.kind === "own") current.policy = "own";
        else {
          current.trials = Math.max(current.trials ?? 0, selection.trials);
          current.jobs = Math.max(current.jobs ?? 0, selection.jobs);
        }
        byCell.set(key, current);
      }
  // Own-case policy wins: ordinary runner defaults, no trial or job override.
  const ordered = [...byCell.values()].map((item) =>
    item.policy === "own"
      ? {
          harness: item.harness,
          caseId: item.caseId,
          policy: item.policy,
          reasons: item.reasons,
        }
      : item,
  );
  return ordered.sort(
    (left, right) =>
      HARNESSES.indexOf(left.harness) - HARNESSES.indexOf(right.harness) ||
      left.caseId.localeCompare(right.caseId),
  );
}

function commands(items: Recommendation[]): ImpactCommand[] {
  const groups = new Map<string, Recommendation[]>();
  for (const item of items) {
    const key = [item.harness, item.policy, item.trials, item.jobs].join(":");
    groups.set(key, [...(groups.get(key) ?? []), item]);
  }
  const result = [...groups.values()].map((group) => {
    const { harness, policy, trials, jobs } = group[0]!;
    const caseIds = group.map((item) => item.caseId).sort();
    const argv = [
      "bun",
      "eval",
      ...(policy === "downstream"
        ? ["--trials", String(trials), "--jobs", String(jobs)]
        : []),
      "--harness",
      harness,
      ...caseIds.flatMap((id) => ["--case-id", id]),
    ];
    return {
      harness,
      policy,
      ...(policy === "downstream" ? { trials, jobs } : {}),
      caseIds,
      argv,
      command: argv.join(" "),
    };
  });
  return result.sort(
    (left, right) =>
      HARNESSES.indexOf(left.harness) - HARNESSES.indexOf(right.harness) ||
      (left.policy === "own" ? 0 : 1) - (right.policy === "own" ? 0 : 1) ||
      (left.trials ?? 0) - (right.trials ?? 0) ||
      (left.jobs ?? 0) - (right.jobs ?? 0),
  );
}

/** Load and fully validate the impact map against the current eval inventory. */
export async function loadImpactMap(root: string, mapPath = DEFAULT_MAP) {
  const projectRoot = await realpath(root);
  const file = resolve(mapPath);
  const label = relative(projectRoot, file).startsWith("..")
    ? file
    : relative(projectRoot, file);
  let value: unknown;
  try {
    value = JSON.parse(await readFile(file, "utf8"));
  } catch (error) {
    throw new Error(
      `eval impact map ${label}: cannot read JSON: ${error instanceof Error ? error.message : String(error)}`,
      { cause: error },
    );
  }
  const map = parseMap(label, value);
  const inventory = await caseInventoryEntries(projectRoot);
  await validateReferences(projectRoot, label, map, inventory);
  return { map, inventory, label };
}

/** Report evals that changed repository paths could affect, with runnable commands. */
export async function evalImpact(options: {
  root: string;
  paths: string[];
  mapPath?: string;
}): Promise<EvalImpact> {
  const { map, inventory, label } = await loadImpactMap(
    options.root,
    options.mapPath,
  );
  if (!options.paths.length)
    throw new Error("eval impact needs at least one changed path");
  const paths = [...new Set(options.paths.map(normalizePath))];
  const selections: Selection[] = [
    ...ownSelections(map, paths, inventory),
    ...downstreamSelections(map, paths, inventory),
  ];
  const selected = new Set(selections.flatMap((item) => item.paths));
  const ranked = recommendations(selections);
  return {
    format: "darrow-eval-impact-v1",
    map: label,
    paths,
    unmatched: paths.filter((path) => !selected.has(path)),
    selections,
    recommendations: ranked,
    commands: commands(ranked),
  };
}

function caseList(cases: HarnessCases) {
  return HARNESSES.flatMap((harness) =>
    cases[harness].length
      ? [`    ${harness}: ${cases[harness].join(", ")}`]
      : [`    ${harness}: no eligible cases`],
  );
}

function pathLines(report: EvalImpact) {
  return report.paths.map((path) => {
    const rules = report.selections
      .filter((item) => item.paths.includes(path))
      .map((item) =>
        item.kind === "own"
          ? `own ${item.component}`
          : `${item.chain.join(" -> ")} [${item.relationship}]`,
      );
    return rules.length
      ? `  ${path}: ${[...new Set(rules)].join("; ")}`
      : `  ${path}: no configured impact`;
  });
}

function selectionLines(item: Selection) {
  if (item.kind === "own")
    return [
      `  own evals of ${item.component}`,
      `    changed: ${item.paths.join(", ")}`,
      ...caseList(item.cases),
    ];
  const explicit = Object.entries(item.composition)
    .filter(([, mounted]) => !mounted)
    .map(([id]) => id)
    .sort();
  return [
    `  ${item.chain.join(" -> ")}: ${item.behavior} [${item.relationship}]`,
    `    policy: --trials ${item.trials} --jobs ${item.jobs}`,
    ...(explicit.length
      ? [`    explicit rule, provider not mounted: ${explicit.join(", ")}`]
      : []),
    `    changed: ${item.paths.join(", ")}`,
    ...caseList(item.cases),
  ];
}

function overlapLines(report: EvalImpact) {
  const overlap = report.recommendations.filter(
    (item) => item.reasons.length > 1,
  );
  if (!overlap.length) return [];
  return [
    "",
    "Cases with several reasons",
    ...overlap.flatMap((item) => [
      `  ${item.harness} ${item.caseId} (${item.policy} policy)`,
      ...item.reasons.map((reason) => `    - ${reason}`),
    ]),
  ];
}

/** Render the report for people and implementation agents. */
export function renderImpact(report: EvalImpact) {
  const lines = [
    `Eval impact for ${report.paths.length} changed path(s)`,
    "",
    "Changed paths",
    ...pathLines(report),
  ];
  if (report.selections.length)
    lines.push(
      "",
      "Selected evals",
      ...report.selections.flatMap(selectionLines),
      ...overlapLines(report),
    );
  lines.push("", "Commands");
  if (!report.commands.length) lines.push("  none");
  for (const command of report.commands) lines.push(`  ${command.command}`);
  return `${lines.join("\n")}\n`;
}
