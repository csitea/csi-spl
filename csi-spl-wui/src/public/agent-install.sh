#!/usr/bin/env bash
# agent-install.sh - connect this machine to a Spool workspace in one pasted
# line (spec 037, spec 072 A20 / a4 1.5 P3, spec 073 join tokens):
#
#   curl -fsSL https://<workspace host>/agent-install.sh | bash -s -- \
#     --hub https://<hub address> --join <token> [--cli claude] [--dry-run]
#
# It does what the Connect-an-agent block does, on a box that has none of
# the toolchain yet:
#   1. checks every prerequisite and prints one table (present / version /
#      missing): bash, curl, git, tar, tmux, Go (the version the source's
#      go.mod asks for) and the agent CLI of --cli. A missing git, tar or tmux
#      is installed with the package manager only as root or with
#      passwordless sudo; otherwise one line says what to install, and it
#      stops (exit 3). A missing or too old Go is installed under your home
#      from go.dev/dl, its sha256 checked (no sudo). A missing claude CLI is
#      installed by its vendor's own installer.
#   2. clones the public source at its newest stable-* release tag (never the
#      moving trunk) to ~/.spool/src (or updates it to a newer tag), builds
#      `spool` into ~/.local/bin, writes ~/.spool/env, makes the agent's
#      mailbox, seats the box (a join token, or --root-key <file>), starts
#      `spool hub-run`, gives Claude Code the spool tools, and prints the
#      next command.
# A second run changes nothing and says so. --dry-run prints the plan and
# changes nothing.
#
# Options (the first five also read from the env var named in brackets):
#   --hub <url>        the hub address (SPOOL_HUB_URL); https, or http only
#                      for localhost
#   --tenant <id>      the workspace id (SPOOL_TENANT); a join token names it
#   --box <id>         this machine's box id (SPOOL_BOX_ID, default box-<host>)
#   --join <token>     a one-use join token (SPOOL_JOIN_TOKEN, which keeps it
#                      out of the process list)
#   --root-key <file>  seat with the workspace root key file instead
#   --agent <id>       the agent's id and mailbox (default c-001)
#   --cli <list>       agent CLIs to check, comma separated: claude (default),
#                      grok, agy, qwen, vibe, codex, or none
#   --ref <ref>        the source tag or branch (default the newest stable-*
#                      tag; --ref master builds the trunk, opt-in)
#   --dry-run          print the plan, change nothing
# Overrides for tests and mirrors: SPOOL_AGENT_INSTALL_REPO (the git source),
# SPOOL_AGENT_INSTALL_GO_URL (go.dev), SPOOL_AGENT_INSTALL_GO_JSON (the
# release list), SPOOL_AGENT_INSTALL_CLAUDE_URL (the claude installer),
# SPOOL_AGENT_INSTALL_HOME (~/.spool), SPOOL_AGENT_INSTALL_SUDO (sudo).
#
# Exit: 0 done (or seat pending), 2 bad option, 3 a prerequisite is missing,
# 4 a step failed, 6 a download failed its sha256 check.
set -uo pipefail

REPO="${SPOOL_AGENT_INSTALL_REPO:-https://github.com/csitea/csi-spl}"
GO_URL="${SPOOL_AGENT_INSTALL_GO_URL:-https://go.dev}"
GO_JSON="${SPOOL_AGENT_INSTALL_GO_JSON:-$GO_URL/dl/?mode=json}"
CLAUDE_URL="${SPOOL_AGENT_INSTALL_CLAUDE_URL:-https://claude.ai/install.sh}"
SUDO="${SPOOL_AGENT_INSTALL_SUDO:-sudo}"
SP_HOME="${SPOOL_AGENT_INSTALL_HOME:-$HOME/.spool}"
SRC="$SP_HOME/src"
BIN_DIR="$HOME/.local/bin"
SPOOL="$BIN_DIR/spool"
GO_HOME="${XDG_DATA_HOME:-$HOME/.local/share}/spool/go"
GOMOD_REL="csi-spl-api/src/go/spool-hub-api/go.mod"
MOD_DIR_REL="csi-spl-api/src/go/spool-hub-api"

HUB="${SPOOL_HUB_URL:-}"; TENANT="${SPOOL_TENANT:-}"; BOX="${SPOOL_BOX_ID:-}"
TOKEN="${SPOOL_JOIN_TOKEN:-}"; ROOT_KEY=""; AGENT="c-001"; CLIS="claude"
REF=""; DRY=0
CHANGED=0; GO_NEED=""; GO_BIN=""; OS=""; ARCH=""

say() { printf '%s\n' "$*"; }
die() { local rc="$1"; shift; printf 'FATAL %s\n' "$*" >&2; exit "$rc"; }
plan() { say "PLAN $*"; }
did() { CHANGED=$((CHANGED + 1)); say "DONE $*"; }
keep() { say "OK   $*"; }

usage() {
  say "usage: curl -fsSL https://<workspace host>/agent-install.sh | bash -s -- [options]"
  say "  --hub <url> --join <token> | --root-key <file>  seat the box (Workspace settings -> Agents)"
  say "  --tenant <id> --box <id> --agent <id> --cli claude,... --ref <ref> --dry-run"
}

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --hub) HUB="${2:-}"; shift ;;
      --tenant) TENANT="${2:-}"; shift ;;
      --box) BOX="${2:-}"; shift ;;
      --join) TOKEN="${2:-}"; shift ;;
      --root-key) ROOT_KEY="${2:-}"; shift ;;
      --agent) AGENT="${2:-}"; shift ;;
      --cli) CLIS="${2:-}"; shift ;;
      --ref) REF="${2:-}"; shift ;;
      --dry-run) DRY=1 ;;
      -h|--help) usage; exit 0 ;;
      *) die 2 "unknown option '$1' (--help lists them)" ;;
    esac
    shift
  done
  [ -z "$TOKEN" ] || [ -z "$ROOT_KEY" ] || die 2 "--join and --root-key both given: pick one"
  [[ "$AGENT" =~ ^[a-z]-[0-9]{3}$ ]] || die 2 "--agent '$AGENT' is not an agent id (a letter, a dash, three digits: c-001)"
  [ -z "$ROOT_KEY" ] || [ -r "$ROOT_KEY" ] || die 2 "--root-key '$ROOT_KEY' is not a readable file"
}

# env_value <name>: a value already in ~/.spool/env, so a bare re-run keeps it
env_value() {
  [ -f "$SP_HOME/env" ] || return 0
  sed -n "s/^export $1='\(.*\)'\$/\1/p" "$SP_HOME/env" | tail -1
}

resolve_identity() {
  [ -n "$HUB" ] || HUB="$(env_value SPOOL_HUB_URL)"
  [ -n "$BOX" ] || BOX="$(env_value SPOOL_BOX_ID)"
  if [ -n "$TOKEN" ]; then
    [[ "$TOKEN" =~ ^spj1\.([a-z0-9][a-z0-9-]*)\.[A-Za-z0-9_-]+$ ]] ||
      die 2 "the join token is malformed (want spj1.<workspace>.<secret>); ask a workspace admin for a new one"
    [ -z "$TENANT" ] || [ "$TENANT" = "${BASH_REMATCH[1]}" ] ||
      die 2 "--tenant '$TENANT' but the join token is for '${BASH_REMATCH[1]}'"
    TENANT="${BASH_REMATCH[1]}"
  fi
  [ -n "$TENANT" ] || TENANT="$(env_value SPOOL_TENANT)"
  if [ -z "$BOX" ]; then
    BOX="box-$(hostname 2>/dev/null | cut -d. -f1 | tr 'A-Z_' 'a-z-' | tr -cd 'a-z0-9-')"
    [ "$BOX" != "box-" ] || BOX="box-agent"
  fi
  [ -z "$TENANT" ] || [[ "$TENANT" =~ ^[a-z0-9][a-z0-9-]*$ ]] || die 2 "--tenant '$TENANT' is not a workspace id"
  [[ "$BOX" =~ ^[a-z0-9][a-z0-9-]*$ ]] || die 2 "--box '$BOX' is not a box id (lowercase letters, digits, dashes)"
  [ -z "$HUB" ] || [[ "$HUB" =~ ^https://[^[:space:]\']+$ ]] ||
    [[ "$HUB" =~ ^http://(localhost|127\.0\.0\.1|\[::1\])(:[0-9]+)?(/[^[:space:]\']*)?$ ]] ||
    die 2 "--hub '$HUB' is not an https address (plain http only for localhost: the token would travel in clear text)"
  HUB="${HUB%/}"
}

detect_platform() {
  case "$(uname -s)" in Linux) OS=linux ;; Darwin) OS=darwin ;; *) die 3 "unsupported OS $(uname -s): Linux or macOS only" ;; esac
  case "$(uname -m)" in x86_64|amd64) ARCH=amd64 ;; aarch64|arm64) ARCH=arm64 ;; *) die 3 "unsupported CPU $(uname -m): amd64 or arm64 only" ;; esac
}

# ver_ge <have> <need>: have >= need, by version sort
ver_ge() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | sed -n 1p)" = "$2" ]; }

# tool_version <cmd> [path]: one short version string, or empty
tool_version() {
  case "$1" in
    bash) printf '%s' "${BASH_VERSION%%(*}" ;;
    go) go_version "$2" ;;
    tmux) tmux -V 2>/dev/null | awk '{print $2}' ;;
    *) "$1" --version 2>/dev/null | sed -n 1p | grep -oE '[0-9]+(\.[0-9]+)+' | sed -n 1p ;;
  esac
}

# go_version <go>: its GOROOT/VERSION file (running `go version` writes
# telemetry files under ~/.config, which a dry run must not), else the command
go_version() {
  local f
  f="$(cd "$(dirname "$1")" 2>/dev/null && cd "$(dirname "$(readlink "$1" 2>/dev/null || echo "$1")")" 2>/dev/null && pwd -P)/../VERSION"
  if [ -f "$f" ]; then sed -n '1s/^go\([0-9][0-9.]*\).*/\1/p' "$f"; return; fi
  "$1" version 2>/dev/null | sed -n 's/.* go\([0-9][0-9.]*\).*/\1/p'
}

# resolve_ref: with no --ref, the newest stable-* release tag of the source
# (spec 072 Q2: a pinned tag, never the moving trunk); needs git, so a box
# without it resolves after install_pkgs
resolve_ref() {
  [ -z "$REF" ] || return 0
  command -v git >/dev/null 2>&1 || return 0
  REF="$(git ls-remote --tags --refs "$REPO" 'stable-*' 2>/dev/null | sed 's#.*refs/tags/##' | sort -V | tail -1)"
  [ -n "$REF" ] || die 4 "no stable-* release tag at $REPO: pass --ref <tag>, or --ref master to build the trunk"
}

# go_need: the go line of the source's go.mod - the clone's, else the file
# fetched from the repo before the clone exists (GitHub raw), else empty
go_need() {
  local mod="" raw
  if [ -f "$SRC/$GOMOD_REL" ]; then mod="$(cat "$SRC/$GOMOD_REL")"
  elif [ -n "$REF" ] && [[ "$REPO" =~ ^https://github\.com/([^/]+/[^/.]+) ]]; then
    raw="https://raw.githubusercontent.com/${BASH_REMATCH[1]}/$REF/$GOMOD_REL"
    mod="$(curl -fsSL "$raw" 2>/dev/null)" || mod=""
  fi
  GO_NEED="$(sed -n 's/^go \([0-9][0-9.]*\)[[:space:]]*$/\1/p' <<<"$mod" | sed -n 1p)"
}

# find_go: a go at least GO_NEED, on PATH or in GO_HOME
find_go() {
  local g v
  GO_BIN=""
  for g in "$(command -v go 2>/dev/null)" "$GO_HOME/bin/go"; do
    if [ -z "$g" ] || [ ! -x "$g" ]; then continue; fi
    v="$(tool_version go "$g")"
    [ -n "$v" ] || continue
    if [ -z "$GO_NEED" ] || ver_ge "$v" "$GO_NEED"; then GO_BIN="$g"; return 0; fi
  done
  return 1
}

MISSING_PKGS=()
check_row() { printf '  %-8s %-9s %s\n' "$1" "$2" "$3"; }

check_tools() {
  local t v
  say "Prerequisites ($OS/$ARCH):"
  check_row TOOL STATUS VERSION
  for t in bash curl git tar tmux; do
    if command -v "$t" >/dev/null 2>&1; then v="$(tool_version "$t")"; check_row "$t" present "${v:--}"
    else check_row "$t" missing "-"; MISSING_PKGS+=("$t"); fi
  done
  check_go_row
  check_cli_rows
}

check_go_row() {
  local g v need="${GO_NEED:-the go.mod line, read after the clone}"
  if find_go; then check_row go present "$(tool_version go "$GO_BIN") (needs >= $need)"; return; fi
  g="$(command -v go 2>/dev/null)"
  if [ -n "$g" ]; then v="$(tool_version go "$g")"; check_row go too-old "${v:-?} (needs >= $need; installs one under $GO_HOME)"
  else check_row go missing "- (needs >= $need; installs one under $GO_HOME)"; fi
}

cli_list() { tr ',' ' ' <<<"$CLIS"; }

check_cli_rows() {
  local c v
  for c in $(cli_list); do
    [ "$c" = none ] && continue
    case "$c" in claude|grok|agy|qwen|vibe|codex) ;; *) die 2 "--cli '$c' is not one of claude, grok, agy, qwen, vibe, codex, none" ;; esac
    if command -v "$c" >/dev/null 2>&1; then v="$(tool_version "$c")"; check_row "$c" present "${v:--}"
    elif [ "$c" = claude ]; then check_row "$c" missing "- (installs it with its vendor's installer)"
    else check_row "$c" missing "- (install it yourself; the rest goes on)"; fi
  done
}

pkg_line() {
  if command -v apt-get >/dev/null 2>&1; then echo "apt-get install -y $*"
  elif command -v dnf >/dev/null 2>&1; then echo "dnf install -y $*"
  elif command -v apk >/dev/null 2>&1; then echo "apk add $*"
  elif command -v brew >/dev/null 2>&1; then echo "brew install $*"
  else echo "<your package manager> install $*"; fi
}

# install_pkgs: the missing base tools, only as root, with passwordless sudo
# or with brew; else one line naming them, and stop
install_pkgs() {
  [ "${#MISSING_PKGS[@]}" -gt 0 ] || return 0
  local line pre=""
  line="$(pkg_line "${MISSING_PKGS[@]}")"
  [ "$(id -u)" = 0 ] || [[ "$line" == brew* ]] || pre="$SUDO "
  if [ -n "$pre" ] && ! $SUDO -n true 2>/dev/null; then
    die 3 "missing ${MISSING_PKGS[*]}: install it, then run this again: $pre$line"
  fi
  if [ "$DRY" = 1 ]; then plan "install ${MISSING_PKGS[*]}: $pre$line"; return 0; fi
  # shellcheck disable=SC2086 # pre and line are words to split
  if [[ "$line" == apt-get* ]]; then $pre apt-get update -qq >/dev/null 2>&1 || true; fi
  # shellcheck disable=SC2086
  $pre$line >/dev/null 2>&1 || die 3 "could not install ${MISSING_PKGS[*]} ($pre$line failed): install it, then run this again"
  did "installed ${MISSING_PKGS[*]} ($pre$line)"
}

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
  else shasum -a 256 "$1" | awk '{print $1}'; fi
}

# go_release: the newest stable Go archive for this OS/arch, "<version> <file>
# <sha256>", from the go.dev release list (one file object per line once the
# JSON is split on braces)
go_release() {
  curl -fsSL "$GO_JSON" 2>/dev/null | tr -d '\n' | tr '{}' '\n' |
    grep "\"os\": *\"$OS\"" | grep "\"arch\": *\"$ARCH\"" | grep '"kind": *"archive"' | sed -n 1p |
    sed -n 's/.*"filename": *"\([^"]*\)".*"version": *"go\([0-9.]*\)".*"sha256": *"\([0-9a-f]\{64\}\)".*/\2 \1 \3/p'
}

install_go() {
  find_go && { keep "Go $(tool_version go "$GO_BIN") at $GO_BIN"; return 0; }
  if [ "$DRY" = 1 ]; then plan "download the newest stable Go for $OS-$ARCH from $GO_URL/dl/, check its sha256, unpack it into $GO_HOME"; GO_BIN="$GO_HOME/bin/go"; return 0; fi
  local rel ver file want got tmp
  rel="$(go_release)"
  read -r ver file want <<<"$rel"
  [ -n "${want:-}" ] || die 4 "could not read the Go release list at $GO_JSON"
  [ -z "$GO_NEED" ] || ver_ge "$ver" "$GO_NEED" || die 4 "the newest Go at $GO_JSON is $ver, the source needs >= $GO_NEED"
  tmp="$(mktemp -d)"
  curl -fsSL "$GO_URL/dl/$file" -o "$tmp/go.tgz" || { rm -rf "$tmp"; die 4 "could not download $GO_URL/dl/$file"; }
  got="$(sha256_of "$tmp/go.tgz")"
  [ "$got" = "$want" ] || { rm -rf "$tmp"; die 6 "the sha256 of $file is $got, go.dev lists $want: refused, nothing installed"; }
  mkdir -p "$tmp/go"
  tar -xzf "$tmp/go.tgz" -C "$tmp/go" --strip-components=1 || { rm -rf "$tmp"; die 4 "could not unpack $file"; }
  mkdir -p "$(dirname "$GO_HOME")" && rm -rf "$GO_HOME" && mv "$tmp/go" "$GO_HOME"
  rm -rf "$tmp"
  find_go || die 4 "$GO_HOME/bin/go does not run or is older than $GO_NEED"
  did "installed Go $ver into $GO_HOME (sha256 $want checked)"
}

sync_source() {
  if [ ! -d "$SRC/.git" ]; then
    [ "$DRY" = 1 ] && { plan "clone $REPO (${REF:-its newest stable-* tag}) into $SRC"; return 0; }
    mkdir -p "$SP_HOME"
    git clone -q --depth 1 --branch "$REF" "$REPO" "$SRC" || die 4 "git clone $REPO failed"
    did "cloned $REPO ($REF) into $SRC at $(git -C "$SRC" rev-parse --short HEAD)"; return 0
  fi
  [ "$DRY" = 1 ] && { plan "fetch $REF into $SRC and move to it when it changed"; return 0; }
  [ -z "$(git -C "$SRC" status --porcelain 2>/dev/null)" ] || { say "WARN $SRC has local changes: not updated"; return 0; }
  git -C "$SRC" fetch -q --depth 1 origin "$REF" || die 4 "git fetch of $REF in $SRC failed"
  local have want
  have="$(git -C "$SRC" rev-parse HEAD)"; want="$(git -C "$SRC" rev-parse FETCH_HEAD)"
  if [ "$have" = "$want" ]; then keep "source $SRC is current ($REF at ${have:0:9})"; return 0; fi
  git -C "$SRC" checkout -q --detach FETCH_HEAD || die 4 "could not move $SRC to $REF"
  did "updated $SRC to $REF at ${want:0:9}"
}

build_spool() {
  local stamp="$SP_HOME/spool.built-from" sha
  [ "$DRY" = 1 ] && { plan "build spool from $SRC/$MOD_DIR_REL into $SPOOL (skipped when it is built from the same commit)"; return 0; }
  sha="$(git -C "$SRC" rev-parse HEAD)"
  if [ -x "$SPOOL" ] && [ "$(cat "$stamp" 2>/dev/null)" = "$sha" ]; then keep "spool at $SPOOL is built from ${sha:0:9}"; return 0; fi
  mkdir -p "$BIN_DIR"
  say "building spool (the first time downloads the Go modules, about 2 minutes) ..."
  (cd "$SRC/$MOD_DIR_REL" && "$GO_BIN" build -o "$SPOOL.new" ./cmd/spool) || die 4 "go build of spool failed"
  mv -f "$SPOOL.new" "$SPOOL" || die 4 "could not move the new spool to $SPOOL"
  printf '%s\n' "$sha" >"$stamp" || die 4 "could not write $stamp"
  did "built spool from ${sha:0:9} into $SPOOL"
}

env_text() {
  cat <<EOF
export SPOOL_HUB_URL='$HUB'
export SPOOL_TENANT='$TENANT'
export SPOOL_BOX_ID='$BOX'
export SPOOL_ROOT="\$HOME/.spool/root"
export PATH="\$HOME/.local/bin:\$PATH"
EOF
}

write_env() {
  local want
  want="$(env_text)"
  if [ -f "$SP_HOME/env" ] && [ "$(cat "$SP_HOME/env")" = "$want" ]; then keep "$SP_HOME/env is current"; return 0; fi
  [ "$DRY" = 1 ] && { plan "write $SP_HOME/env (hub ${HUB:-unset}, workspace ${TENANT:-unset}, box $BOX)"; return 0; }
  mkdir -p "$SP_HOME"
  printf '%s\n' "$want" >"$SP_HOME/env" || die 4 "could not write $SP_HOME/env"
  did "wrote $SP_HOME/env (hub ${HUB:-unset}, workspace ${TENANT:-unset}, box $BOX)"
}

make_mailbox() {
  local dir="$SP_HOME/root/$AGENT"
  [ -d "$dir" ] && { keep "mailbox $dir exists"; return 0; }
  [ "$DRY" = 1 ] && { plan "make the mailbox $dir"; return 0; }
  mkdir -p "$dir" || die 4 "could not make $dir"
  did "made the mailbox $dir"
}

# spool_env <args...>: run the built spool with this box's env
spool_env() {
  SPOOL_HUB_URL="$HUB" SPOOL_TENANT="$TENANT" SPOOL_BOX_ID="$BOX" SPOOL_ROOT="$SP_HOME/root" "$SPOOL" "$@"
}

SEATED=0; PENDING=0
seat_box() {
  local mark="$SP_HOME/seated" want="$BOX $TENANT $HUB" how
  if [ "$(cat "$mark" 2>/dev/null)" = "$want" ]; then SEATED=1; keep "box $BOX is seated on $TENANT at $HUB"; return 0; fi
  if [ -z "$HUB" ] || [ -z "$TENANT" ] || { [ -z "$TOKEN" ] && [ -z "$ROOT_KEY" ]; }; then
    PENDING=1
    say "SEAT pending: run this again with --hub <hub address> and --join <token> (Workspace settings -> Agents -> Join tokens) or --root-key <file>"
    return 0
  fi
  how="the root key $ROOT_KEY"; [ -z "$TOKEN" ] || how="the join token"
  [ "$DRY" = 1 ] && { plan "seat box $BOX on $TENANT at $HUB with $how"; return 0; }
  if [ -n "$TOKEN" ]; then
    SPOOL_JOIN_TOKEN="$TOKEN" spool_env join --box "$BOX" "$HUB" || die 4 "spool join failed (a join token works once and expires: ask for a new one)"
  else
    spool_env hub-pin --box "$BOX" --pubkey "$(spool_env keygen)" --root-key "$ROOT_KEY" || die 4 "spool hub-pin failed"
  fi
  printf '%s\n' "$want" >"$mark"; SEATED=1
  did "seated box $BOX on $TENANT at $HUB with $how"
}

start_hub_run() {
  [ "$SEATED" = 1 ] || return 0
  local pidf="$SP_HOME/hub-run.pid" pid
  pid="$(cat "$pidf" 2>/dev/null)"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then keep "spool hub-run is running (pid $pid)"; return 0; fi
  [ "$DRY" = 1 ] && { plan "start spool hub-run in the background (log $SP_HOME/hub-run.log)"; return 0; }
  # one simple command in the background, so no shell waits on it holding our stdout
  (cd "$HOME" || exit 4
   nohup env SPOOL_HUB_URL="$HUB" SPOOL_TENANT="$TENANT" SPOOL_BOX_ID="$BOX" SPOOL_ROOT="$SP_HOME/root" \
     "$SPOOL" hub-run >"$SP_HOME/hub-run.log" 2>&1 </dev/null &
   echo $! >"$pidf") || die 4 "could not start spool hub-run"
  did "started spool hub-run (pid $(cat "$pidf"), log $SP_HOME/hub-run.log)"
}

has_cli() { [[ ",$CLIS," == *",$1,"* ]]; }

claude_bin() { command -v claude 2>/dev/null || echo "$HOME/.local/bin/claude"; }

install_claude() {
  has_cli claude || return 0
  [ -x "$(claude_bin)" ] && return 0
  [ "$DRY" = 1 ] && { plan "install the claude CLI with its vendor's installer ($CLAUDE_URL)"; return 0; }
  curl -fsSL "$CLAUDE_URL" | bash >/dev/null 2>&1 || die 4 "the claude installer ($CLAUDE_URL) failed"
  did "installed the claude CLI ($CLAUDE_URL)"
}

wire_claude_mcp() {
  has_cli claude || return 0
  local c line="give Claude Code the spool tools as $AGENT (claude mcp add --scope user spool)"
  c="$(claude_bin)"
  # a dry run never starts claude: it writes its own config files on start
  [ "$DRY" = 1 ] && { plan "$line, unless it has them"; return 0; }
  if [ -x "$c" ] && "$c" mcp get spool >/dev/null 2>&1; then keep "Claude Code already has the spool tools"; return 0; fi
  [ -x "$c" ] || return 0
  "$c" mcp add --scope user spool -- bash -c ". ~/.spool/env && exec spool mcp --as $AGENT" >/dev/null 2>&1 ||
    die 4 "claude mcp add spool failed"
  did "gave Claude Code the spool tools as $AGENT"
}

print_next() {
  say ""
  if [ "$DRY" = 1 ]; then say "Dry run: nothing changed."
  elif [ "$CHANGED" = 0 ]; then say "Nothing changed: this machine is already installed and current."
  else say "$CHANGED step(s) done."; fi
  say "Next:"
  # the Agents page lists the box only once it is seated
  if [ "$PENDING" = 1 ]; then say "  1. seat the box: run the same line again with --hub <hub address> --join <token>"
  else say "  1. Workspace settings -> Agents: refresh, find $AGENT on $BOX, press Add to #lobby"; fi
  say "  2. start the agent:  . ~/.spool/env && claude"
  say "     first instruction: You are $AGENT on spool. Call spool_recv, answer every message with spool_send, then call spool_recv again."
}

main() {
  parse_args "$@"
  resolve_identity
  detect_platform
  resolve_ref
  go_need
  check_tools
  install_pkgs
  resolve_ref
  sync_source
  go_need
  install_go
  build_spool
  write_env
  make_mailbox
  seat_box
  start_hub_run
  install_claude
  wire_claude_mcp
  print_next
}

main "$@"
