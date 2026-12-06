// The runner's transport schema omits patterns that T3 refuses to compile.
// Validate the full recipe contract before accepting its result here.
import Ajv2020 from "ajv/dist/2020";
import { join } from "node:path";

const schema = await Bun.file(
  join(
    import.meta.dir,
    "../plugins/task-recipe/darrow-merge-pr/skills/merge-pr/result.schema.json",
  ),
).json();
const validate = new Ajv2020({ allErrors: true }).compile<{
  prUrl: string | null;
}>(schema);
const expectedPr = process.env.PR_URL;
if (!expectedPr) throw new Error("PR_URL is required");
const result: unknown = JSON.parse(process.env.RESULT ?? "");
if (!validate(result)) {
  console.error("Invalid merge result:", JSON.stringify(validate.errors));
  process.exit(1);
}
if (result.prUrl !== null && result.prUrl !== expectedPr) {
  console.error("Merge result names a different pull request");
  process.exit(1);
}
