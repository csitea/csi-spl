#!/usr/bin/env bash
# test-trust-claude-config-dir.sh — SPL-8486: a claude started with
# CLAUDE_CONFIG_DIR=<folder> is trusted in <folder>/.claude.json.
#
# 2026-12-18 on sat (n=1): the role failover started claude2 (claude under the
# second login, CLAUDE_CONFIG_DIR=<agent home>/.claude-2) in a seat; the seat
# sat on "Do you trust the files in this folder?" for its worktree.
# trust-workdir.sh wrote only <home>/.claude.json, and a claude under a config
# folder reads <folder>/.claude.json (claude 2.1.346 wrote its .claude.json
# there, measured on this box, n=1).
#   1. TRUST_CLAUDE_CONFIG_DIR: the entry lands in <folder>/.claude.json,
#      <home>/.claude.json untouched (RED on a tree before SPL-8486)
#   2. --settle verifies the folder's store (exit 0)
#   3. unset: <home>/.claude.json as before, the folder untouched
#   4. the hop to the agent user (stub sudo, su-dash and sudo-i): the folder
#      rides the command, the entry lands there
#   5. a spawn (dry run) whose claude starts under a folder plans its trust
#      there (the caller's SPAWN_CLAUDE_CONFIG_DIR, a rotation's claude2;
#      the box's backup login mode); a plain claude and a grok plan none
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
ME="$(id -un)"
H="$T_TMP/home"; C="$T_TMP/home/.claude-2"; WD="$T_TMP/wt"
mkdir -p "$C" "$WD"
WDA="$(cd "$WD" && pwd -P)"
# tval FILE DIR: hasTrustDialogAccepted of DIR in FILE ("None" when absent)
tval() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["projects"].get(sys.argv[2],{}).get("hasTrustDialogAccepted"))' "$1" "$2" 2>&1; }
# settled: the detached settler of a --settle run (it holds the spawn lock and
# re-asserts its entry for TRUST_SETTLE_SECS) is done
settled() { flock -w 10 "$H/.spool-spawn-trust.lock" true; }
fresh() { settled; echo '{"projects": {}}' >"$H/.claude.json"; echo '{"projects": {}}' >"$C/.claude.json"; }

# 1-2
fresh
out="$(HOME="$H" TRUST_CLAUDE_CONFIG_DIR="$C" TRUST_SETTLE_SECS=0.3 bash "$T_SCRIPTS/trust-workdir.sh" --settle "$WD" "$ME" claude 2>&1)"; rc=$?
eq "1. TRUST_CLAUDE_CONFIG_DIR: the entry is in <folder>/.claude.json" "True" "$(tval "$C/.claude.json" "$WDA")"
eq "1. ... and <home>/.claude.json is untouched" "None" "$(tval "$H/.claude.json" "$WDA")"
eq "2. --settle verified the folder's store" "0" "$rc"
has "2. ... and says so" "verified $WDA for claude" "$out"

# 3
fresh
HOME="$H" env -u TRUST_CLAUDE_CONFIG_DIR TRUST_SETTLE_SECS=0.3 bash "$T_SCRIPTS/trust-workdir.sh" --settle "$WD" "$ME" claude >/dev/null 2>&1
eq "3. unset: the entry is in <home>/.claude.json" "True" "$(tval "$H/.claude.json" "$WDA")"
eq "3. ... and the folder is untouched" "None" "$(tval "$C/.claude.json" "$WDA")"

# 4 the hop: a stub sudo runs the command as this user with the sandbox HOME
OTHER="$(getent passwd nobody >/dev/null && echo nobody || echo daemon)"
STUB="$T_TMP/bin"; mkdir -p "$STUB"
cat >"$STUB/sudo" <<'SH'
#!/usr/bin/env bash
[ "$1" = su ] && shift
[ "$1" = --pty ] && shift
exec env -u TRUST_CLAUDE_CONFIG_DIR HOME="$STUB_HOME" bash -c "${@: -1}" </dev/null
SH
chmod +x "$STUB/sudo"
for mode in su-dash sudo-i; do
  fresh
  PATH="$STUB:$PATH" STUB_HOME="$H" SPOOL_AGENT_PTY=0 SPOOL_RUN_AS_AGENT=$mode TRUST_CLAUDE_CONFIG_DIR="$C" TRUST_SETTLE_SECS=0.3 \
    timeout 20 bash "$T_SCRIPTS/trust-workdir.sh" --settle "$WD" "$OTHER" claude >/dev/null 2>&1; rc=$?
  eq "4. $mode: the hop carries the folder, the entry lands there" "0 True None" "$rc $(tval "$C/.claude.json" "$WDA") $(tval "$H/.claude.json" "$WDA")"
done
settled

# 5 the spawn plan
export SPAWN_DRY_RUN=1 SPOOL_BIN=/opt/x/spool LOGIN_STATE_DIR="$T_TMP/lc"; mkdir -p "$LOGIN_STATE_DIR"
echo brief >"$T_TMP/brief.md"
plan() { local k="$1" id="$2"; shift 2; env "$@" bash "$T_SCRIPTS/spawn-$k.sh" "$id" "$WD" "$T_TMP/brief.md" x 2>&1 | grep '^PLAN trust'; }
has "5. a caller's folder (a claude2 rotation start): the trust is planned there" "TRUST_CLAUDE_CONFIG_DIR=/x/claude-2 trust-workdir.sh --settle $WD" "$(plan claude c-881 SPAWN_CLAUDE_CONFIG_DIR=/x/claude-2)"
printf '%s backup acct-11111111 acct-22222222 91 1893486400 40 %s own at 91%%\n' "$(date +%s)" "$C" >"$LOGIN_STATE_DIR/login-mode"
has "5. the box in backup login mode: the trust goes to the second folder" "TRUST_CLAUDE_CONFIG_DIR=$C trust-workdir.sh" "$(plan claude c-882)"
rm -f "$LOGIN_STATE_DIR/login-mode"
hasnt "5. a plain claude: no folder" "TRUST_CLAUDE_CONFIG_DIR" "$(plan claude c-883)"
has "5. ... its trust is still planned" "trust-workdir.sh --settle $WD" "$(plan claude c-883)"
hasnt "5. a grok spawn never gets it" "TRUST_CLAUDE_CONFIG_DIR" "$(plan grok g-884 SPAWN_CLAUDE_CONFIG_DIR=/x/claude-2)"
t_done
