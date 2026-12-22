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

Every plugin, with the tools it needs, for Claude Code and Codex at user scope:

```bash
curl -fsSL https://raw.githubusercontent.com/Viperwow/viperwow-awesome-marketplace/main/install.sh | sh      # macOS, Linux
```

```powershell
irm https://raw.githubusercontent.com/Viperwow/viperwow-awesome-marketplace/main/install.ps1 | iex           # Windows
```

It shows what it will install and asks before it starts. `sh -s -- --yes` or `-Yes` skips the question, `--dry-run` or `-DryRun` only shows the tables. On Windows pass them as `& ([scriptblock]::Create((irm .../install.ps1))) -Yes`.

The tools come from [mise](https://mise.jdx.dev): exact versions in `install/mise.toml`, sha256 sums in `install/mise.lock`. mise itself comes from its GitHub release, checked against `install/mise-release.sha256`. A tool that is already there and meets what the plugins need stays as it is. `install/dependencies.tsv` lists the tools and the versions the plugins need, `install/plugins.tsv` the parts of each plugin and what each part needs. The log of every run is in `~/.local/state/viperwow-awesome-marketplace/logs` or `%LOCALAPPDATA%\viperwow-awesome-marketplace\logs`.

After a change to `install/mise.toml`, run from `install/`:

```bash
mise lock --platform linux-x64,linux-arm64,macos-x64,macos-arm64,windows-x64
```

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

`apm.lock.yaml` pins each package to a commit and a content hash.

## Check

```bash
uv run test_migrate.py
uv run test_install.py   # the installer's data files agree with each other and with the catalogs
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
