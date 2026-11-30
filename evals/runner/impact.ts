import { join, resolve } from "node:path";
import { parseArgs } from "node:util";
import { DEFAULT_MAP, evalImpact, renderImpact } from "../impact/impact";

/** Print the evals that changed paths could affect; never launches them. */
async function main(argv: string[]) {
  try {
    const { values, positionals } = parseArgs({
      args: argv,
      options: {
        "project-root": { type: "string" },
        map: { type: "string" },
        json: { type: "boolean", default: false },
      },
      allowPositionals: true,
      strict: true,
    });
    const report = await evalImpact({
      root: resolve(values["project-root"] ?? join(import.meta.dir, "../..")),
      mapPath: values.map === undefined ? DEFAULT_MAP : resolve(values.map),
      paths: positionals,
    });
    process.stdout.write(
      values.json
        ? `${JSON.stringify(report, null, 2)}\n`
        : renderImpact(report),
    );
    return 0;
  } catch (error) {
    process.stderr.write(
      `${error instanceof Error ? error.message : String(error)}\n`,
    );
    return 64;
  }
}

process.exit(await main(Bun.argv.slice(2)));
