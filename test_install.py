# /// script
# requires-python = ">=3.11"
# ///
"""Checks that the installer's data files agree: uv run test_install.py"""
import json
import tomllib
from pathlib import Path

ROOT = Path(__file__).parent
INSTALL = ROOT / "install"
PLATFORMS = ["linux-x64", "linux-arm64", "macos-x64", "macos-arm64", "windows-x64"]
PARTS = {"skills", "agents", "commands", "hooks", "mcp"}


def rows(name):
    lines = (INSTALL / name).read_text(encoding="utf-8").splitlines()
    return [line.split("\t") for line in lines if line and not line.startswith("#")]


def at_least(a, b):
    pad = lambda v: [int(x) for x in v.split(".")] + [0] * (3 - len(v.split(".")))
    return pad(a) >= pad(b)


def meets(version, wanted):
    if wanted == "*":
        return True
    if wanted.startswith(">="):
        return at_least(version, wanted[2:])
    return version == wanted


deps = rows("dependencies.tsv")
plugins = {r[0]: r for r in rows("plugins.tsv")}
mise_tools = tomllib.loads((INSTALL / "mise.toml").read_text())["tools"]
lock = tomllib.loads((INSTALL / "mise.lock").read_text())["tools"]
tools = {r[0] for r in deps}

for tool, kind, wanted, version, source, mise, needs, plugin in deps:
    assert kind in {"cli", "runtime", "manager"}, tool
    assert needs == "-" or needs in tools, f"{tool} needs {needs}, which is no row"
    assert plugin == "-" or plugin in plugins, f"{tool} is for {plugin}, which plugins.tsv lacks"
    if version != "-":
        assert meets(version, wanted), f"{tool} {version} does not meet {wanted}"
    if mise != "-":
        assert mise_tools.get(mise) == version, f"{tool}: mise.toml has {mise_tools.get(mise)}, dependencies.tsv {version}"

for tool, version in mise_tools.items():
    entries = [e for e in lock[tool] if e["version"] == version]
    assert entries, f"mise.lock lacks {tool} {version}: run mise lock"
    entry = entries[0]
    if tool.startswith("npm:"):
        sidecar = INSTALL / entry["aube"]["path"]
        assert (sidecar / "package.json").is_file() and (sidecar / "aube-lock.yaml").is_file(), sidecar
    else:
        for platform in PLATFORMS:
            assert entry.get(f"platforms.{platform}", {}).get("checksum"), f"mise.lock: {tool} has no sha256 for {platform}"

mise_version = next(r[3] for r in deps if r[0] == "mise")
sums = {line.split()[1] for line in (INSTALL / "mise-release.sha256").read_text().splitlines()}
for asset in ["linux-x64.tar.gz", "linux-arm64.tar.gz", "macos-x64.tar.gz", "macos-arm64.tar.gz", "windows-x64.zip"]:
    assert f"mise-v{mise_version}-{asset}" in sums, f"mise-release.sha256 lacks {asset}"

for name, (_, version, *parts) in plugins.items():
    assert version, name
    for part in parts:
        kind, _, needs = part.partition("=")
        assert kind in PARTS, f"{name}: unknown part {kind}"
        for need in filter(None, needs.split(",")):
            tool = need.split(">=")[0]
            assert tool in tools | {"sh", "bash"}, f"{name}: {tool} is no dependency"

for catalog in [".claude-plugin/marketplace.json", ".agents/plugins/marketplace.json"]:
    for plugin in json.loads((ROOT / catalog).read_text())["plugins"]:
        assert plugin["name"] in plugins, f"{catalog}: {plugin['name']} is not in install/plugins.tsv"

print("ok")
