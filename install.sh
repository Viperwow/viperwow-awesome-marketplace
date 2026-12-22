#!/bin/sh
# Installs the plugins of viperwow-awesome-marketplace for Claude Code and Codex, user-wide,
# with the tools they need. Tools come from mise at the versions and sha256 sums in install/mise.lock.
#
#   curl -fsSL https://raw.githubusercontent.com/Viperwow/viperwow-awesome-marketplace/main/install.sh | sh
#   curl -fsSL .../install.sh | sh -s -- --yes        install without the question
#   curl -fsSL .../install.sh | sh -s -- --dry-run    only show what would be installed
#
# VIPERWOW_SOURCE: a checkout of the repository to install from instead of GitHub.
# A tool that is already there and meets the plugins' needs stays as it is.
set -eu

NAME=viperwow-awesome-marketplace
REPO=Viperwow/$NAME
SOURCE=${VIPERWOW_SOURCE:-https://raw.githubusercontent.com/$REPO/main}
DATA=${XDG_DATA_HOME:-$HOME/.local/share}/$NAME
STATE=${XDG_STATE_HOME:-$HOME/.local/state}/$NAME
MISE_DIR=$DATA/mise
YES=0
DRY=0
for arg in "$@"; do
  case $arg in
    -y | --yes) YES=1 ;;
    -n | --dry-run) DRY=1 ;;
    -h | --help) echo "usage: install.sh [--yes] [--dry-run]"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

START=$(date +%s)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/$NAME.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
trap 'exit 130' INT TERM
mkdir -p "$STATE/logs" "$DATA/bin"
LOG=$STATE/logs/$(date +%Y-%m-%d_%H-%M-%S).log
: >"$LOG"
ln -sf "logs/${LOG##*/}" "$STATE/latest.log"

TAB=$(printf '\t')
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  TTY=1 GREEN=$(printf '\033[1;32m') RED=$(printf '\033[1;31m') YELLOW=$(printf '\033[1;33m') BOLD=$(printf '\033[1m') OFF=$(printf '\033[0m')
else
  TTY=0 GREEN='' RED='' YELLOW='' BOLD='' OFF=''
fi

# ---------- small helpers ----------

key() { printf %s "$1" | tr -c 'A-Za-z0-9' '_'; }
get() { eval "printf %s \"\${$1_$(key "$2")-}\""; }
put() { eval "$1_$(key "$2")=\$3"; }

log() { # scope level message
  printf '[%s] [%s/%s]: %s\n' "$(date +%H:%M:%S)" "$1" "$2" "$3" >>"$LOG"
}
log_file() { # scope file: a command's output goes to the log
  [ -s "$2" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do log "$1" INFO "$line"; done <"$2"
}
quiet() { # scope command...: run it with no stdin and log its output
  _scope=$1; shift
  _rc=0
  "$@" </dev/null >"$TMP/out" 2>&1 || _rc=$?
  log_file "$_scope" "$TMP/out"
  return $_rc
}
die() { echo "${RED}error${OFF}: $*" >&2; log main ERROR "$*"; exit 1; }
has() { command -v "$1" >/dev/null 2>&1; }
drop() { # list word: the list without the word
  # shellcheck disable=SC2086 # the list is words
  printf '%s\n' $1 | grep -vxF "$2" | tr '\n' ' ' | sed 's/ *$//'
}

# version of a command: the first x.y or x.y.z in its --version output, or nothing
version_of() {
  case $1 in
    git | python3)
      # Without the Command Line Tools, macOS has only stubs that open an install dialog.
      if [ "$(uname -s)" = Darwin ] && [ "$(command -v "$1")" = "/usr/bin/$1" ] &&
        ! xcode-select -p >/dev/null 2>&1; then return 0; fi ;;
  esac
  has "$1" || return 0
  "$1" --version </dev/null 2>/dev/null |
    sed -n 's/^[^0-9]*\([0-9][0-9]*\.[0-9][0-9]*\(\.[0-9][0-9]*\)\{0,1\}\).*/\1/p' | head -n 1
}

# vge A B: is version A at least version B
vge() {
  awk -v a="$1" -v b="$2" 'BEGIN { split(a, x, "."); split(b, y, ".")
    for (i = 1; i <= 3; i++) { p = x[i] + 0; q = y[i] + 0; if (p > q) exit 0; if (p < q) exit 1 } exit 0 }'
}
# meets VERSION RANGE: * any, >=X, or an exact X
meets() {
  [ -n "$1" ] || return 1
  case $2 in
    '*' | '') return 0 ;;
    '>='*) vge "$1" "${2#>=}" ;;
    *) vge "$1" "$2" && vge "$2" "$1" ;;
  esac
}

sha256_of() {
  if has sha256sum; then sha256sum "$1" | cut -d ' ' -f 1
  else shasum -a 256 "$1" | cut -d ' ' -f 1; fi
}

fetch() { # path-in-repo destination
  mkdir -p "$(dirname "$2")"
  if [ -d "$SOURCE" ]; then cp "$SOURCE/$1" "$2"
  else curl -fsSL --retry 2 "$SOURCE/$1" -o "$2" </dev/null; fi
}

# table TITLE CENTERED-COLUMNS FILE: the first line of FILE is the header, fields are tab-separated
table() {
  printf '%s\n' "$1"
  LC_ALL=C awk -F "$TAB" -v center="$2" '
    function dw(s,  t) { t = s; return length(s) - gsub(/[\200-\277]/, "", t) }
    function rep(c, n,  s) { s = ""; while (n-- > 0) s = s c; return s }
    function pad(s, w, mid,  d, l) {
      d = w - dw(s); if (d < 0) d = 0
      if (mid) { l = int(d / 2); return rep(" ", l) s rep(" ", d - l) }
      return s rep(" ", d)
    }
    { for (i = 1; i <= NF; i++) { cell[NR, i] = $i; if (dw($i) > w[i]) w[i] = dw($i) }
      if (NF > nf) nf = NF; n = NR }
    END {
      k = split(center, cc, ","); for (j = 1; j <= k; j++) mid[cc[j]] = 1
      for (r = 1; r <= n; r++) {
        line = "  "
        for (i = 1; i <= nf; i++) line = line (i > 1 ? "  " : "") pad(cell[r, i], w[i], r > 1 && mid[i])
        sub(/ +$/, "", line); print line
        if (r == 1) {
          line = "  "; for (i = 1; i <= nf; i++) line = line (i > 1 ? "  " : "") rep("─", w[i]); print line
        }
      }
    }' "$3"
}

# ---------- progress lines, cargo style ----------

DONE=0 TOTAL=0 RUNNING=''
bar_clear() { if [ "$TTY" = 1 ]; then printf '\r\033[K'; fi; }
bar_draw() {
  [ "$TTY" = 1 ] && [ "$TOTAL" -gt 0 ] || return 0
  n=$((25 * DONE / TOTAL)) fill='' i=0
  while [ $i -lt $n ]; do fill="$fill="; i=$((i + 1)); done
  [ $n -lt 25 ] && fill="$fill>"
  # shellcheck disable=SC2086 # the names are words
  now=$(echo $RUNNING | sed 's/ /, /g')
  printf ' %sInstalling%s [%-25s] %s/%s%s' "$BOLD" "$OFF" "$fill" "$DONE" "$TOTAL" "${now:+: $now}"
}
event() { # verb text
  case $1 in
    Installed) c=$GREEN lvl=INFO ;; Failed) c=$RED lvl=ERROR ;; Skipped) c=$YELLOW lvl=WARN ;; *) c=$BOLD lvl=INFO ;;
  esac
  bar_clear
  printf '%s%11s%s %s\n' "$c" "$1" "$OFF" "$2"
  log main "$lvl" "$1 $2"
  bar_draw
}
run_add() { RUNNING="$RUNNING $1"; }
step_done() { DONE=$((DONE + 1)); RUNNING=$(drop "$RUNNING" "$1"); }

# ---------- what is there ----------

load_env() { # make the tools of earlier runs visible to this one
  # shellcheck source=/dev/null
  if [ -f "$DATA/env" ]; then . "$DATA/env"; fi
  case ":$PATH:" in *":$DATA/bin:"*) ;; *) PATH="$DATA/bin:$PATH" ;; esac
  export PATH
}
load_env

os=$(uname -s) arch=$(uname -m)
case $arch in x86_64 | amd64) arch=x64 ;; aarch64 | arm64) arch=arm64 ;; esac
# shellcheck source=/dev/null
case $os in
  Darwin) host="macos $(sw_vers -productVersion 2>/dev/null) $arch" ;;
  Linux) host="$(. /etc/os-release 2>/dev/null; echo "${ID:-linux} ${VERSION_ID:-}") $arch" ;;
  *) host="$os $arch" ;;
esac

agents='' AGENTS=''
if has claude; then AGENTS="$AGENTS claude"; agents="claude code $(version_of claude)"; fi
if has codex; then AGENTS="$AGENTS codex"; agents="${agents:+$agents, }codex $(version_of codex)"; fi

log main INFO "$NAME install started"
log main INFO "host $host, agents ${agents:-none}, source $SOURCE"
[ -n "$AGENTS" ] || die "install Claude Code or Codex first, then run this again"

fetch .claude-plugin/marketplace.json "$TMP/marketplace.json" || die "cannot read the catalog from $SOURCE"
for f in dependencies.tsv plugins.tsv mise.lock mise-release.sha256; do
  fetch "install/$f" "$TMP/install/$f" || die "cannot read install/$f from $SOURCE"
done

# the catalog: plugin names in order, each with the commit it is pinned to
awk '
  /^      "name": "/ { sub(/^      "name": "/, ""); sub(/".*/, ""); name = $0 }
  /^        "sha": "/ { sub(/^        "sha": "/, ""); sub(/".*/, ""); print name "\t" $0 }
' "$TMP/marketplace.json" >"$TMP/catalog"
PLUGINS=$(cut -f 1 "$TMP/catalog" | tr '\n' ' ')
[ -n "$PLUGINS" ] || die "the catalog lists no plugins"

# dependencies, in the order of the file
DEPS=''
while IFS="$TAB" read -r tool type req ver src mise needs plugin; do
  case $tool in '#'* | '') continue ;; esac
  case " $PLUGINS " in *" $plugin "*) ;; *) [ "$plugin" = - ] || continue ;; esac
  DEPS="$DEPS $tool"
  put TYPE "$tool" "$type"; put REQ "$tool" "$req"; put VER "$tool" "$ver"; put SRC "$tool" "$src"
  put MISE "$tool" "$mise"; put NEEDS "$tool" "$needs"; put PLUGIN "$tool" "$plugin"
done <"$TMP/install/dependencies.tsv"

cmd_of() { case $1 in npm/npx) echo npm ;; uv/uvx) echo uv ;; *) echo "$1" ;; esac; }
# a tool is ours when it sits in mise's installs or in our bin folder
ours() {
  p=$(command -v "$(cmd_of "$1")" 2>/dev/null) || return 1
  case $p in "$DATA"/* | "${MISE_DATA_DIR:-$HOME/.local/share/mise}"/*) return 0 ;; *) return 1 ;; esac
}
pkg_manager() {
  if [ "$os" = Darwin ]; then if has brew; then echo brew; fi; return 0; fi
  for m in apt-get dnf pacman zypper apk; do if has $m; then echo "${m%-get}"; return 0; fi; done
}

plan_deps() {
  for tool in $DEPS; do
    cur=$(version_of "$(cmd_of "$tool")")
    put CUR0 "$tool" "${cur:--}"
    if [ -z "$cur" ]; then st='not installed'
    elif meets "$cur" "$(get REQ "$tool")"; then st=installed
    else st=outdated; fi
    put STATUS0 "$tool" "$st"
  done
  # npm/npx comes with node: a missing npm means a new node, and a new node brings a new npm
  if [ "$(get STATUS0 npm/npx)" != installed ] && [ "$(get STATUS0 node)" = installed ]; then put STATUS0 node outdated; fi
  if [ "$(get STATUS0 node)" != installed ] && [ "$(get STATUS0 npm/npx)" = installed ]; then put STATUS0 npm/npx outdated; fi
  for tool in $DEPS; do
    if [ "$(get STATUS0 "$tool")" = installed ]; then
      put ACT "$tool" keep; put TARGET "$tool" "$(get CUR0 "$tool")"
      if ours "$tool"; then put SHOW_SRC "$tool" "$(get SRC "$tool")"; else put SHOW_SRC "$tool" —; fi
    else
      put ACT "$tool" install; put TARGET "$tool" "$(get VER "$tool")"; put SHOW_SRC "$tool" "$(get SRC "$tool")"
      if [ "$tool" = git ]; then pm=$(pkg_manager); put SHOW_SRC git "${pm:-—}"; put TARGET git '*'; fi
    fi
  done
  # display order: the rows for every run as in the file, then the rest by status and name
  base='' rest=''
  for tool in $DEPS; do
    if [ "$(get PLUGIN "$tool")" = - ]; then base="$base $tool"; continue; fi
    case $(get STATUS0 "$tool") in installed) r=0 ;; 'not installed') r=1 ;; *) r=2 ;; esac
    rest="$rest$r$TAB$tool
"
  done
  ORDER="$base $(printf %s "$rest" | sort | cut -f 2 | tr '\n' ' ')"
}

# Claude: "version<TAB>commit" of the user-scope entry of a plugin in installed_plugins.json
claude_installed() {
  f=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json
  [ -f "$f" ] || return 0
  awk -v id="\"$1@$NAME\": [" '
    index($0, id) { inside = 1; next }
    !inside { next }
    ind == "" && /^ *[{]/ { match($0, /^ */); ind = RLENGTH; v = s = user = ""; next }
    /"scope":/ { user = ($0 ~ /"user"/) }
    /"version":/ && v == "" { v = $0; sub(/.*"version": "/, "", v); sub(/".*/, "", v) }
    /"gitCommitSha":/ { s = $0; sub(/.*"gitCommitSha": "/, "", s); sub(/".*/, "", s) }
    /^ *[}]/ { match($0, /^ */); if (RLENGTH == ind) { if (user) { print v "\t" s; exit } ind = "" } }
    /^ *\]/ && ind == "" { exit }
  ' "$f"
}
codex_list() { codex plugin list </dev/null 2>/dev/null >"$TMP/codex-list" || :; }
codex_installed() { # its version, or "?" when it is installed without one
  [ -f "$TMP/codex-list" ] || return 0
  awk -v id="$1@$NAME" '$1 == id && $2 ~ /^installed/ {
    for (i = 3; i <= NF; i++) if ($i ~ /^[0-9]+\.[0-9]/) { print $i; exit } print "?"; exit }' "$TMP/codex-list"
}
is_commit() { case $1 in [0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) return 0 ;; *) return 1 ;; esac; }

plan_plugins() {
  case $AGENTS in *codex*) codex_list ;; esac
  for p in $PLUGINS; do
    sha=$(awk -v p="$p" -F "$TAB" '$1 == p { print $2 }' "$TMP/catalog")
    line=$(awk -v p="$p" -F "$TAB" '$1 == p' "$TMP/install/plugins.tsv")
    req=$(printf %s "$line" | cut -f 2)
    [ -n "$req" ] || req=$(printf %.7s "$sha")
    put PSHA "$p" "$sha"; put PREQ "$p" "$req"
    parts='' dep=''
    for part in $(printf %s "$line" | cut -s -f 3- | tr "$TAB" ' '); do
      name=${part%%=*} needs=''
      [ "$name" = "$part" ] || needs=${part#*=}
      parts="$parts $name"; put "PNEED_$name" "$p" "$needs"
      for n in $(echo "$needs" | tr ',' ' '); do
        t=${n%%>=*}
        case ",$dep," in *",$t,"*) ;; *) dep="${dep:+$dep,}$t" ;; esac
      done
    done
    put PARTS "$p" "$parts"; put PDEP "$p" "$(echo "${dep:-—}" | sed 's/,/, /g')"
    # installed in every agent here, at the pinned commit?
    st=installed cur=''
    for a in $AGENTS; do
      if [ "$a" = claude ]; then
        got=$(claude_installed "$p")
        if [ -z "$got" ]; then st='not installed'; continue; fi
        v=$(printf %s "$got" | cut -f 1) s=$(printf %s "$got" | cut -f 2)
        if is_commit "$req" || [ "$v" = unknown ]; then v=$(printf %.7s "$s"); fi
        cur=$v
        if [ "$s" != "$sha" ] && [ "$st" = installed ]; then st=outdated; fi
      else
        v=$(codex_installed "$p")
        if [ -z "$v" ]; then st='not installed'; continue; fi
        [ "$v" = "?" ] && v=$req
        [ -n "$cur" ] || cur=$v
        if [ "$v" != "$req" ] && [ "$st" = installed ]; then st=outdated; fi
      fi
    done
    put PCUR0 "$p" "${cur:--}"; put PSTATUS0 "$p" "$st"
  done
}

dash() { if [ "$1" = - ]; then echo —; else echo "$1"; fi; }
print_deps() { # 1: the result of the run
  printf 'tool\ttype\trequired\tcurrent\ttarget\tsource\tstatus\n' >"$TMP/t"
  for tool in $ORDER; do
    if [ "$1" = 1 ]; then cur=$(get CUR1 "$tool") st=$(get RESULT "$tool"); else cur=$(get CUR0 "$tool") st=$(get STATUS0 "$tool"); fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$tool" "$(get TYPE "$tool")" "$(get REQ "$tool")" "$(dash "$cur")" \
      "$(get TARGET "$tool")" "$(get SHOW_SRC "$tool")" "$st" >>"$TMP/t"
  done
  table dependencies '' "$TMP/t"
}
print_plugins() { # 1: the result of the run
  printf 'plugin\trequired\tcurrent\ttarget\tdepends on\tstatus\n' >"$TMP/t"
  for p in $PLUGINS; do
    if [ "$1" = 1 ]; then cur=$(get PCUR1 "$p") st=$(get PRESULT "$p"); else cur=$(get PCUR0 "$p") st=$(get PSTATUS0 "$p"); fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$p" "$(get PREQ "$p")" "$(dash "$cur")" "$(get PREQ "$p")" "$(get PDEP "$p")" "$st" >>"$TMP/t"
  done
  table plugins '' "$TMP/t"
}
header() { # 1: with the log line
  printf '%s%s%s\nhost: %s · agents: %s\n' "$BOLD" "$NAME" "$OFF" "$host" "$agents"
  if [ "$1" = 1 ]; then
    case $STATE in "$HOME"/*) l="~${STATE#"$HOME"}/latest.log" ;; *) l=$STATE/latest.log ;; esac
    printf 'log: %s\n' "$l"
  fi
  echo
}
plural() { if [ "$1" = 1 ]; then echo "$1 $2"; else echo "$1 $3"; fi; }

plan_deps
plan_plugins
NDEPS=0 NPLUG=0
for tool in $ORDER; do if [ "$(get ACT "$tool")" = install ]; then NDEPS=$((NDEPS + 1)); fi; done
for p in $PLUGINS; do if [ "$(get PSTATUS0 "$p")" != installed ]; then NPLUG=$((NPLUG + 1)); fi; done
TOTAL=$((NDEPS + NPLUG))
for tool in $ORDER; do log main INFO "found $tool $(get CUR0 "$tool"): $(get STATUS0 "$tool")"; done
for p in $PLUGINS; do log main INFO "found plugin $p $(get PCUR0 "$p"): $(get PSTATUS0 "$p")"; done

header 0
print_deps 0
echo
print_plugins 0
echo
if [ "$TOTAL" = 0 ]; then echo "Everything is installed."; log main INFO "nothing to install"; exit 0; fi
dw=$(plural "$NDEPS" dependency dependencies) pw=$(plural "$NPLUG" plugin plugins)
if [ "$NDEPS" = 0 ]; then echo "Will install $pw."
elif [ "$NPLUG" = 0 ]; then echo "Will install $dw."
else echo "Will install $dw and $pw."; fi
[ "$DRY" = 0 ] || exit 0

if [ "$YES" = 0 ]; then
  { : </dev/tty; } 2>/dev/null || die "there is no terminal to ask on: run it again with --yes"
  printf 'Continue? [Y/n] '
  read -r answer </dev/tty || answer=n
  case $answer in '' | [Yy]*) ;; *) log main INFO "stopped by the user"; exit 1 ;; esac
else
  echo "Continue? [Y/n] y"
fi
echo

# ---------- install ----------

set_result() { put RESULT "$1" "$2"; put REASON "$1" "${3:-}"; }
ready() { [ "$(get RESULT "$1")" = installed ]; }
for tool in $ORDER; do if [ "$(get ACT "$tool")" = keep ]; then set_result "$tool" installed; fi; done

# git, from the system package manager
if [ "$(get ACT git)" = install ]; then
  pm=$(pkg_manager) sudo=''
  [ "$(id -u)" = 0 ] || sudo=sudo
  run_add git; event Downloading "git with ${pm:-no package manager}"
  ok=1
  case $pm in
    brew) quiet git brew install git || ok=0 ;;
    apt) quiet git $sudo apt-get install -y git || ok=0 ;;
    dnf) quiet git $sudo dnf install -y git || ok=0 ;;
    pacman) quiet git $sudo pacman -S --noconfirm git || ok=0 ;;
    zypper) quiet git $sudo zypper --non-interactive install git || ok=0 ;;
    apk) quiet git $sudo apk add git || ok=0 ;;
    *) ok=0 ;;
  esac
  step_done git
  if [ $ok = 1 ] && has git; then set_result git installed; event Installed "git v$(version_of git)"
  elif [ "$os" = Darwin ] && [ -z "$pm" ]; then set_result git failed "run xcode-select --install"; event Failed "git: run xcode-select --install"
  else set_result git failed "${pm:-no package manager} could not install it"; event Failed "git: $(get REASON git)"; fi
fi

# mise, from its GitHub release, checked against install/mise-release.sha256
if [ "$(get ACT mise)" = install ]; then
  v=$(get VER mise) suffix=''
  if [ "$os" = Linux ] && ldd --version 2>&1 | grep -qi musl; then suffix=-musl; fi
  case $os in Darwin) mos=macos ;; *) mos=linux ;; esac
  asset=mise-v$v-$mos-$arch$suffix.tar.gz
  run_add mise; event Downloading "mise v$v"
  if quiet mise curl -fSL --retry 2 "https://github.com/jdx/mise/releases/download/v$v/$asset" -o "$TMP/$asset"; then
    event Verifying "mise v$v"
    want=$(awk -v a="$asset" '$2 == a { print $1 }' "$TMP/install/mise-release.sha256")
    got=$(sha256_of "$TMP/$asset")
    if [ -n "$want" ] && [ "$want" = "$got" ]; then
      log mise INFO "sha256:$got matches install/mise-release.sha256"
      if mkdir -p "$TMP/mise-x" && tar -xzf "$TMP/$asset" -C "$TMP/mise-x" &&
        cp "$TMP/mise-x/mise/bin/mise" "$DATA/bin/mise" && chmod +x "$DATA/bin/mise"; then
        set_result mise installed
      else set_result mise failed "could not unpack $asset"; fi
    else
      log mise ERROR "expected sha256:${want:-none}"
      log mise ERROR "actual   sha256:$got"
      set_result mise failed "sha256 does not match install/mise-release.sha256"
    fi
  else
    set_result mise failed "could not download $asset"
  fi
  step_done mise
  if ready mise; then event Installed "mise v$v"; else event Failed "mise v$v: $(get REASON mise)"; fi
fi
MISE=''
if ready mise; then MISE=$(command -v mise); fi

# tools from mise: each in its own process, all at once unless one waits for another
mise_env() {
  export MISE_TRUSTED_CONFIG_PATHS="$MISE_DIR" MISE_GLOBAL_CONFIG_FILE="$MISE_DIR/global.toml" \
    MISE_CEILING_PATHS="$DATA" MISE_YES=1
}
setup_mise_dir() {
  mkdir -p "$MISE_DIR"
  : >"$MISE_DIR/global.toml"
  cp "$TMP/install/mise.lock" "$MISE_DIR/mise.lock"
  # npm tools keep their locked dependency tree next to the lock
  sed -n 's/.*aube = { path = "\([^"]*\)".*/\1/p' "$MISE_DIR/mise.lock" | while IFS= read -r d; do
    for f in package.json aube-lock.yaml; do fetch "install/$d/$f" "$MISE_DIR/$d/$f"; done
  done
  # the tools this run installs, and the ones earlier runs installed and this one keeps
  { echo "# Written by the $NAME installer: the tools it installed with mise."
    echo '[tools]'
    for tool in $ORDER; do
      id=$(get MISE "$tool")
      [ "$id" != - ] || continue
      if [ "$(get ACT "$tool")" = install ]; then printf '"%s" = "%s"\n' "$id" "$(get VER "$tool")"
      elif [ -f "$MISE_DIR/mise.toml" ] && ours "$tool"; then grep "^\"$id\" = " "$MISE_DIR/mise.toml" || :; fi
    done
  } >"$TMP/mise.toml"
  mv "$TMP/mise.toml" "$MISE_DIR/mise.toml"
}
mise_reason() { # why a mise install failed, from its output
  if grep -q 'Checksum mismatch' "$1"; then echo "sha256 does not match mise.lock"
  else grep 'ERROR' "$1" | head -n 1 | sed 's/^.*ERROR *//' | cut -c 1-100; fi
}
add_paths() { # put what mise installed first on PATH
  PATH="$(cd "$MISE_DIR" && "$MISE" bin-paths 2>/dev/null </dev/null | tr '\n' ':')$PATH"
  export PATH
}

PENDING=''
for tool in $ORDER; do
  if [ "$(get ACT "$tool")" = install ] && [ "$(get MISE "$tool")" != - ]; then PENDING="$PENDING $tool"; fi
done
if [ -n "$PENDING" ] && [ -n "$MISE" ]; then setup_mise_dir; mise_env; fi
JOBS=''
while [ -n "$PENDING$JOBS" ]; do
  left=''
  for tool in $PENDING; do
    need=$(get NEEDS "$tool") v=$(get VER "$tool")
    if [ "$need" = - ] || ready "$need"; then
      if [ -z "$MISE" ]; then
        set_result "$tool" skipped "needs mise"; step_done "$tool"; event Skipped "$tool v$v: needs mise"; continue
      fi
      k=$(key "$tool")
      (rc=0
        cd "$MISE_DIR" && "$MISE" install --locked "$(get MISE "$tool")" </dev/null >"$TMP/job.$k" 2>&1 || rc=$?
        echo $rc >"$TMP/rc.$k") &
      JOBS="$JOBS $tool"; run_add "$tool"; event Downloading "$tool v$v"
    elif [ -n "$(get RESULT "$need")" ] || [ -z "$JOBS" ]; then
      set_result "$tool" skipped "needs $need"; step_done "$tool"; event Skipped "$tool v$v: needs $need"
    else
      left="$left $tool"
    fi
  done
  PENDING=$left
  [ -n "$JOBS" ] || continue
  sleep 0.2 2>/dev/null || sleep 1
  for tool in $JOBS; do
    k=$(key "$tool")
    [ -f "$TMP/rc.$k" ] || continue
    rc=$(cat "$TMP/rc.$k"); rm -f "$TMP/rc.$k"
    JOBS=$(drop "$JOBS" "$tool")
    log_file mise "$TMP/job.$k"
    step_done "$tool"
    if [ "$rc" = 0 ]; then
      set_result "$tool" installed; add_paths; event Installed "$tool v$(get VER "$tool")"
    else
      set_result "$tool" failed "$(mise_reason "$TMP/job.$k")"; event Failed "$tool v$(get VER "$tool"): $(get REASON "$tool")"
    fi
    # npm/npx is not a mise tool: it comes with node
    if [ "$tool" = node ] && [ "$(get ACT npm/npx)" = install ]; then
      step_done npm/npx
      if [ "$rc" = 0 ]; then set_result npm/npx installed; event Installed "npm/npx v$(get VER npm/npx)"
      else set_result npm/npx skipped "needs node"; event Skipped "npm/npx v$(get VER npm/npx): needs node"; fi
    fi
  done
done
if [ "$(get ACT npm/npx)" = install ] && [ -z "$(get RESULT npm/npx)" ]; then
  set_result npm/npx skipped "needs node"; step_done npm/npx; event Skipped "npm/npx v$(get VER npm/npx): needs node"
fi

# PATH for new shells: the bin folders of the tools mise installed for us
write_env() {
  [ -n "$MISE" ] && [ -f "$MISE_DIR/mise.toml" ] || return 0
  paths=$(mise_env && cd "$MISE_DIR" && "$MISE" bin-paths 2>/dev/null </dev/null) || return 0
  { echo "# Written by the $NAME installer: puts the tools it installed on PATH."
    echo "# Your shell profile sources it. Run the installer again to rewrite it."
    printf '%s\n' "$paths" "$DATA/bin" | while IFS= read -r d; do
      # shellcheck disable=SC2016 # $PATH is for the env file
      if [ -n "$d" ]; then printf 'case ":$PATH:" in *":%s:"*) ;; *) PATH="%s:$PATH" ;; esac\n' "$d" "$d"; fi
    done
    echo 'export PATH'
  } >"$DATA/env"
  line=". \"$DATA/env\""
  for f in "$HOME/.profile" "$HOME/.bashrc" "$HOME/.zshrc"; do
    case $f in
      */.profile) ;;
      */.zshrc) [ -f "$f" ] || [ "$os" = Darwin ] || continue ;;
      *) [ -f "$f" ] || continue ;;
    esac
    grep -qxF "$line" "$f" 2>/dev/null || printf '\n# %s\n%s\n' "$NAME" "$line" >>"$f"
  done
  log main INFO "PATH for new shells: $DATA/env"
}
write_env
load_env

# plugins, one at a time: an agent keeps all of them in one settings file
MARKET=$REPO
if [ -d "$SOURCE" ]; then MARKET=$SOURCE; fi
MARKET_READY=''
add_market() { # agent
  case " $MARKET_READY " in *" $1 "*) return 0 ;; esac
  MARKET_READY="$MARKET_READY $1"
  if [ "$1" = claude ]; then
    quiet claude claude plugin marketplace add "$MARKET" || :
    quiet claude claude plugin marketplace update "$NAME" || :
  else
    quiet codex codex plugin marketplace add "$MARKET" || :
    [ -d "$SOURCE" ] || quiet codex codex plugin marketplace upgrade "$NAME" || :
  fi
}
for p in $PLUGINS; do
  st=$(get PSTATUS0 "$p") v=$(get PREQ "$p")
  if [ "$st" = installed ]; then put PRESULT "$p" installed; continue; fi
  is_commit "$v" || v=v$v
  if ! ready git; then put PRESULT "$p" skipped; step_done "$p"; event Skipped "$p $v: needs git"; continue; fi
  run_add "$p"; event Downloading "$p $v"
  ok=1 why="the agent could not install it, see the log"
  for a in $AGENTS; do
    add_market "$a"
    if [ "$a" = claude ]; then
      quiet claude claude plugin install "$p@$NAME" --scope user || ok=0
      if [ "$st" = outdated ]; then quiet claude claude plugin update "$p@$NAME" --scope user || ok=0; fi
    else
      quiet codex codex plugin add "$p@$NAME" || ok=0
    fi
  done
  case "$ok$AGENTS" in 1*claude*)
    event Verifying "$p $v"
    s=$(claude_installed "$p" | cut -f 2)
    if [ "$s" != "$(get PSHA "$p")" ]; then ok=0 why="commit $(printf %.7s "${s:-none}") does not match the catalog"; fi
    ;;
  esac
  step_done "$p"
  if [ $ok = 1 ]; then put PRESULT "$p" installed; event Installed "$p $v"
  else put PRESULT "$p" failed; event Failed "$p $v: $why"; fi
done
bar_clear

# ---------- result ----------

for tool in $ORDER; do
  cur=$(version_of "$(cmd_of "$tool")"); put CUR1 "$tool" "${cur:--}"
done
for p in $PLUGINS; do
  if [ "$(get PRESULT "$p")" = installed ]; then put PCUR1 "$p" "$(get PREQ "$p")"; else put PCUR1 "$p" "$(get PCUR0 "$p")"; fi
done

# is NEED (tool or tool>=X.Y.Z) met on this host now?
need_met() {
  t=${1%%>=*} r='*'
  [ "$t" = "$1" ] || r=">=${1#*>=}"
  case $t in sh | bash) has "$t"; return ;; esac
  meets "$(version_of "$(cmd_of "$t")")" "$r"
}
printf 'plugin\tskills\tagents\tcommands\thooks\tmcp\n' >"$TMP/c"
for p in $PLUGINS; do
  row=$p
  for part in skills agents commands hooks mcp; do
    case " $(get PARTS "$p") " in
      *" $part "*)
        mark=✓ missing=''
        for n in $(get "PNEED_$part" "$p" | tr ',' ' '); do need_met "$n" || missing="${missing:+$missing, }$n"; done
        if [ "$(get PRESULT "$p")" != installed ]; then mark=✗; log main WARN "$p: $part skipped, the plugin is not installed"
        elif [ -n "$missing" ]; then mark=✗; log main WARN "$p: $part skipped, needs $missing"; fi
        ;;
      *) mark=— ;;
    esac
    row="$row$TAB$mark"
  done
  printf '%s\n' "$row" >>"$TMP/c"
done

echo
header 1
print_deps 1
echo
print_plugins 1
echo
table components 2,3,4,5,6 "$TMP/c"
echo
echo "✓ installed · ✗ skipped · — does not exist"
echo

FAILED=0
summary() { # Verb result
  dn=0 pn=0 names=''
  for x in $ORDER; do
    [ "$(get ACT "$x")" = install ] && [ "$(get RESULT "$x")" = "$2" ] || continue
    dn=$((dn + 1)); names="${names:+$names, }$x"
  done
  for x in $PLUGINS; do
    [ "$(get PSTATUS0 "$x")" != installed ] && [ "$(get PRESULT "$x")" = "$2" ] || continue
    pn=$((pn + 1)); names="${names:+$names, }$x"
  done
  [ $((dn + pn)) -gt 0 ] || return 0
  [ "$2" = failed ] && FAILED=1
  what=''
  [ "$dn" = 0 ] || what=$(plural "$dn" dependency dependencies)
  [ "$pn" = 0 ] || what="${what:+$what, }$(plural "$pn" plugin plugins)"
  [ "$2" = installed ] || what="$what: $names"
  case $1 in Installed) c=$GREEN ;; Failed) c=$RED ;; *) c=$YELLOW ;; esac
  printf '%s%9s%s %s\n' "$c" "$1" "$OFF" "$what"
  log main INFO "$1 $what"
}
summary Installed installed
summary Failed failed
summary Skipped skipped
secs=$(($(date +%s) - START))
printf '%s%9s%s in %ss\n' "$GREEN" Finished "$OFF" "$secs"
log main INFO "finished in ${secs}s"
exit $FAILED
