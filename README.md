# viperwow-awesome-marketplace

A curated set of third-party skills, plugins, hooks and MCP servers. [APM](https://github.com/microsoft/apm) installs the set into Claude Code, Codex and Cursor.

## Pick the set

`apm.yml` lists the set.

```bash
uv run migrate.py                       # enabled Claude plugins; [x] marks plugins in apm.yml
uv run migrate.py add caveman@caveman   # add a plugin to apm.yml
uv run migrate.py remove caveman@caveman
apm install                             # resolve and pin every entry in apm.lock.yaml
uv run migrate.py sync                  # copy the set into the marketplace block, pinned to the lockfile commits
apm pack                                # write .claude-plugin/marketplace.json and .agents/plugins/marketplace.json
```

Commit `apm.yml`, `apm.lock.yaml` and both `marketplace.json` files. `sync` keeps the `category` and `description` you set on a package.

You can also edit `apm.yml` by hand. An entry is `owner/repo`, `owner/repo/sub/dir`, `owner/repo#ref` or `git: <url>`.

## Install on a device

The whole set, through APM:

```bash
apm install -g Viperwow/viperwow-awesome-marketplace
```

Single plugins, through the marketplace:

```bash
/plugin marketplace add Viperwow/viperwow-awesome-marketplace     # Claude Code
codex plugin marketplace add Viperwow/viperwow-awesome-marketplace  # Codex
apm marketplace add Viperwow/viperwow-awesome-marketplace           # APM
```

Then install a plugin as `NAME@viperwow-awesome-marketplace`.

Three plugins start their MCP server from a CLI that the plugin does not install. Put it on `PATH` first:

| Plugin | CLI |
| --- | --- |
| `fast-anything` | `npm i -g @el4cteo/fast-anything` |
| `shrink-anything` | `npm i -g @el4cteo/shrink-anything` or `cargo install shrink-anything` |
| `rust-anything` | `cargo install rust-anything` ([other installers](https://github.com/erkamyaman/rust-anything/blob/main/docs/install.md)) |

`apm.lock.yaml` pins each package to a commit and a content hash.

## Check

```bash
uv run test_migrate.py
```

## Commits and releases

Commit messages follow [Conventional Commits](https://www.conventionalcommits.org). commitlint checks every pull request. Check locally too:

```bash
git config core.hooksPath .githooks
```

Every push to `main` runs semantic-release. A `fix:` commit bumps the patch version, a `feat:` commit bumps the minor version, and a `BREAKING CHANGE:` footer bumps the major version. The release sets `version` in `apm.yml`, tags `vX.Y.Z` and publishes a GitHub release.

Pin a device to a release:

```bash
apm install -g Viperwow/viperwow-awesome-marketplace#v1.0.0
```
