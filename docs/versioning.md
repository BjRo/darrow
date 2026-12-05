# Versioning

Every plugin change bumps the plugin's version. When a merge conflicts on a
version or a lockfile, reapply the pull request's bump on top of the default
branch and regenerate lockfiles with their own tool.

## Bump plugin versions

Whenever a plugin changes, increment its [semantic version](https://semver.org/)
in both `.claude-plugin/plugin.json` and `.codex-plugin/plugin.json`. Keep the
two versions identical. `bun run check:docs` fails when they differ.

## Reconcile version conflicts

When both the default branch and a pull request bumped the same plugin, keep
the pull request's bump level, not its version number:

1. Find the pull request's bump level (patch, minor or major) by comparing its
   version with the version on its merge base.
2. Apply that level to the default branch's current version.
3. Write the result to both manifests.

For example, the pull request bumped `1.2.0` to `1.3.0` (minor) and the default
branch has since moved to `1.4.1`. The reconciled version is `1.5.0` in both
`.claude-plugin/plugin.json` and `.codex-plugin/plugin.json`.

## Regenerate lockfiles

Never merge a lockfile by hand. Take the default branch's lockfile, apply the
pull request's dependency changes to the source manifest, then regenerate the
lockfile with its own tool:

| Lockfile                      | Source manifest  | Regenerate from the lockfile's directory |
| ----------------------------- | ---------------- | ---------------------------------------- |
| `bun.lock`                    | `package.json`   | `bun install`                            |
| `plugins/*/*/backend/uv.lock` | `pyproject.toml` | `uv lock`                                |

Run `bun run check:python` after regenerating a `uv.lock` file.
