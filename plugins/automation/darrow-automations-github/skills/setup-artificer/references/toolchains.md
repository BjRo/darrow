# Toolchain setup steps

Use the toolchain vendor's or GitHub's own setup action, with its dependency
cache. Pin each action to its current major version. Look the version up
instead of recalling it:

```sh
gh api repos/<owner>/<action>/releases/latest --jq .tag_name
```

A tag `v5.2.0` becomes `@v5`. Read the action's README for an input you have
not used before.

Prefer a version file over a literal version, so the runner follows the
repository. Point the cache at the lockfile when it is not at the repository
root.

## By evidence

| Evidence                                             | Action                 | Version and cache inputs                                                                                                             |
| ---------------------------------------------------- | ---------------------- | ------------------------------------------------------------------------------------------------------------------------------------ |
| `package-lock.json`                                  | `actions/setup-node`   | `node-version-file` (`.nvmrc`, `.node-version` or `package.json`), `cache: npm`                                                      |
| `yarn.lock`                                          | `actions/setup-node`   | as above, `cache: yarn`                                                                                                              |
| `pnpm-lock.yaml`                                     | `pnpm/action-setup`    | Run it before `actions/setup-node`; it reads `packageManager` from `package.json`. Then `actions/setup-node` with `cache: pnpm`.     |
| `bun.lock` or `bun.lockb`                            | `oven-sh/setup-bun`    | `bun-version-file` (`.bun-version` or `package.json`). Add `actions/cache` for `~/.bun/install/cache`, keyed on the lockfile hash.   |
| `uv.lock`                                            | `astral-sh/setup-uv`   | `enable-cache: true`. uv fetches the Python version that `.python-version` or `pyproject.toml` asks for.                             |
| `requirements*.txt`, `poetry.lock` or `Pipfile.lock` | `actions/setup-python` | `python-version-file: .python-version` or `pyproject.toml`, `cache: pip`, `poetry` or `pipenv`. Poetry needs Poetry installed first. |
| `go.mod`                                             | `actions/setup-go`     | `go-version-file: go.mod`; caching is on by default.                                                                                 |
| `pom.xml`                                            | `actions/setup-java`   | `distribution` and `java-version` from the build or existing CI, `cache: maven`                                                      |
| `build.gradle`, `build.gradle.kts`                   | `actions/setup-java`   | as above, `cache: gradle`                                                                                                            |
| `Gemfile.lock`                                       | `ruby/setup-ruby`      | `.ruby-version` is read by default, `bundler-cache: true`                                                                            |
| `global.json`, `*.csproj`, `*.sln`                   | `actions/setup-dotnet` | `global-json-file: global.json`. `cache: true` needs `packages.lock.json`.                                                           |
| `Cargo.lock` or `rust-toolchain.toml`                | none official          | `ubuntu-latest` has rustup, which honors `rust-toolchain.toml`. Ask the maintainer before adding a community action such as a cache. |

## Other sources

The repository's existing CI workflows show which versions and setup actions
its checks already use. Reuse them when they match the evidence above.

A tool that has no setup action and that the checks need, such as a linter
binary, needs an install step. Name it to the maintainer and let them decide.
