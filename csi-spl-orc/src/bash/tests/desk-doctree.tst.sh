#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_desk_doctree runs one `spool doctree` verb for a desk agent
#          through the desk's installed spool binary, so a lane never sees the
#          desk state or a key path (data rule). The binary is a stub that
#          records its argv and env and, like a real error, names its keys dir.
#   1. the action exists (red before it landed)
#   2. list: the stub runs as `doctree list` with SPOOL_ROOT / SPOOL_HUB_URL /
#      SPOOL_TENANT / SPOOL_KEYS_DIR of the desk; only its output is printed
#   3. a spool error that names the keys dir reaches the output masked
#   4. refused, no spool call: an agent with no seat, an agent missing from
#      the hub roster, a verb outside the doctree list
#   5. refused, no spool call: DOCTREE_IN outside the allowed dirs, a /tmp
#      symlink into the desk state, a --file naming another file, --out
#   6. DOCTREE_IN is passed as --file, as --path for a picture, and replaces
#      an explicit --file naming it; media-put passes through, a writing verb
#   7. DRY_RUN=1 (the default) writing verbs make no write call, only the
#      parse-only `doctree --check <verb> ...`; reads run. A verb or flag the
#      spool refuses fails the dry run (SPL-2545: an unknown --item passed);
#      an installed spool that predates --check keeps the old OK with a WARN
#   8. DOCTREE_FS=repo reaches the spool as SPOOL_DOCTREE_FS (spec 137
#      T030a); unset passes none; any other value is refused, no spool call
#   9. the caller check (SPL-2078): a DRY_RUN=0 write runs only when
#      DESK_AGENT is the caller (AGENT_ID, else the $TMUX_PANE window's id);
#      a foreign or unknown caller is refused, no spool call; dry runs and
#      reads stay open to a foreign DESK_AGENT
#  10. a short id (SPL-5338): the hub resolves only full uuids, so a live
#      `edit 0d291303 d6767a99 ...` 404s, and its dry run passed (--check
#      makes no hub call). Any verb with an 8-hex id as a positional or an id
#      flag's value (--item --parent --under --after --folder --topic) is
#      refused, no spool call, dry run or not; free text (--value deadbeef),
#      numbers and full uuids pass; every arg after a bare -- is a positional
#  11. _spl_desk_args_split / _spl_desk_in_file helpers, one-copy across
#      spl-desk-doctree and spl-desk-wsdoc, and standalone lazy-load (r12-02)
#  12. the openable link (SPL-8522): create, head and read print
#      `link: <url>` on stderr, base from the cnf's SPL_WUI_URL; workspace
#      tree: /workspace/docs?doc=<id>&view=doc (never /docs/<id>: /docs/ is
#      the repo docs by path and answers "There is no such doc"); repo tree:
#      /docs/<md path> from the qto map. An unmapped repo doc, no WUI host,
#      a dry run or another verb: no link. Stdout stays the verb's JSON alone
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

# The input file lies under /tmp, not $T: the action allows only the
# worktree, /tmp and dispatch/, and on CI $T sits under TMPDIR=$RUNNER_TEMP.
IN=$(mktemp -d /tmp/desk-doctree.XXXXXX) || { echo "FAIL: no input dir under /tmp"; exit 1; }
trap 'rm -rf "$T" "$IN"' EXIT
orc_stub 1 gcloud curl docker cloud-sql-proxy spool tmux
D="$T/state/dev/desk/t1/box-desk"
mkdir -p "$D/spool/a-177" "$D/spool/c-001" "$D/spool/c-002" "$D/spool/.hub" "$D/keys" "$T/state/dev/bin"
echo '{"box-desk":["a-177","c-001"]}' >"$D/spool/.hub/roster.json"
echo secret-key >"$D/keys/box.key"
cat >"$T/state/dev/bin/spool" <<'EOF_STUB'
#!/usr/bin/env bash
{ printf 'argv|%s\n' "$*"; printf 'env|%s|%s|%s|%s|%s\n' "$SPOOL_ROOT" "$SPOOL_HUB_URL" "$SPOOL_TENANT" "$SPOOL_KEYS_DIR" "$SPOOL_BOX_ID"; printf 'fs|%s\n' "${SPOOL_DOCTREE_FS:-}"; } >>"$CALLS"
if [[ "${STUB_FAIL:-0}" == 1 ]]; then echo "open $SPOOL_KEYS_DIR/box.key: permission denied" >&2; exit 1; fi
# --check (the dry run's parse-only call): STUB_CHECK=bad answers as a flag
# error does, STUB_CHECK=old as a binary that predates --check; else silent OK.
if [[ "$1 $2" == "doctree --check" ]]; then
  case "${STUB_CHECK:-}" in
    bad) echo "flag provided but not defined: -item" >&2; echo "usage: spool doctree edit <doc> <item>" >&2; exit 1 ;;
    old) echo 'spool: unknown doctree verb "--check"; usage: spool doctree <verb>' >&2; exit 1 ;;
  esac
  exit 0
fi
# The hub keys docs by uuid: an 8-hex short doc id is its 404 (section 10).
if [[ "${3:-}" =~ ^[0-9a-f]{8}$ ]]; then echo "spool: hub 404: workspace doc $3 not found" >&2; exit 1; fi
# STUB_CREATE_ID: a create answers the hub's {"id","root"} (section 12).
if [[ "$2" == create && -n "${STUB_CREATE_ID:-}" ]]; then echo "{\"id\":\"$STUB_CREATE_ID\",\"root\":\"r1\"}"; exit 0; fi
echo '{"docs":[{"id":"42","title":"Rebuild guide"}]}'
EOF_STUB
chmod +x "$T/state/dev/bin/spool"
# tmux answers display-message with the window name STUB_WNAME (section 9).
printf '#!/bin/sh\necho "tmux $*" >>"$STUB_LOG"\nprintf "%%s\\n" "$STUB_WNAME"\n' >"$T/stub/tmux"
echo "a body" >"$IN/body.md"

# run [VAR=value]... - the action; stub calls in $T/calls, output in $T/o, rc in $rc
run() {
  : >"$T/calls"
  SNIPPET='do_spl_desk_cnf() { SPL_HUB_URL=https://hub.invalid; }
do_spl_desk_doctree' in_orc TENANT_ID=t1 DESK_BOX=box-desk DESK_AGENT=a-177 AGENT_ID=a-177 CALLS="$T/calls" "$@" >"$T/o" 2>&1
  rc=$?
}
argv() { sed -n 's/^argv|//p' "$T/calls"; }
no_leak() { ! grep -qF "$T" "$T/o" && ! grep -q secret-key "$T/o"; }

# --- 1. the action exists ------------------------------------------------------------------
SNIPPET='declare -F do_spl_desk_doctree' in_orc >/dev/null 2>&1 &&
  pass "do_spl_desk_doctree exists" || fail "do_spl_desk_doctree is not defined"

# --- 2. list ------------------------------------------------------------------------------
run DOCTREE_ARGS=list
if [[ $rc -eq 0 && "$(argv)" == "doctree list" ]] &&
  grep -qxF "env|$D/spool|https://hub.invalid|t1|$D/keys|box-desk" "$T/calls" &&
  [[ "$(cat "$T/o")" == '{"docs":[{"id":"42","title":"Rebuild guide"}]}' ]] && no_leak; then
  pass "list runs the desk's spool with its root, hub, tenant and keys; prints only the verb's output"
else
  fail "list (rc=$rc): $(cat "$T/o") / $(cat "$T/calls")"
fi

# --- 3. a spool error naming the keys dir --------------------------------------------------
run DOCTREE_ARGS=list STUB_FAIL=1
[[ $rc -ne 0 ]] && grep -q '<desk>/keys/box.key: permission denied' "$T/o" && no_leak &&
  pass "a spool error reaches the output with the desk state masked" || fail "error leak (rc=$rc): $(cat "$T/o")"

# --- 4. seat, roster, verb ---------------------------------------------------------------
refused() { # <label> <grep> -> pass when rc!=0, no spool call, the FATAL shows, nothing leaks
  if [[ $rc -ne 0 && ! -s "$T/calls" ]] && grep -q "$2" "$T/o" && no_leak; then pass "$1"; else fail "$1 (rc=$rc): $(cat "$T/o")"; fi
}
run DOCTREE_ARGS=list DESK_AGENT=c-009
refused "an agent with no seat in the desk is refused" 'c-009 has no seat'
run DOCTREE_ARGS=list DESK_AGENT=c-002
refused "a seat dir missing from the hub roster is refused" 'not in the hub roster'
run DOCTREE_ARGS='hub-pin --box x'
refused "a verb outside the doctree list is refused" "'hub-pin' is not a doctree verb"

# --- 5. DOCTREE_IN and the file flags ------------------------------------------------------
run DOCTREE_ARGS='add 42 --kind para' DOCTREE_IN=/etc/hostname DRY_RUN=0
refused "DOCTREE_IN outside the worktree, /tmp and dispatch/ is refused" 'DOCTREE_IN must lie in'
ln -s "$D/keys/box.key" "$IN/link"
run DOCTREE_ARGS='add 42 --kind para' DOCTREE_IN="$IN/link" DRY_RUN=0
refused "a /tmp symlink into the desk state is refused" 'DOCTREE_IN lies in the desk state'
run DOCTREE_ARGS="add 42 --kind para --file $D/keys/box.key" DRY_RUN=0
refused "a --file naming anything but DOCTREE_IN is refused" 'may only name DOCTREE_IN'
run DOCTREE_ARGS="add 42 --kind picture --path=/etc/hostname" DOCTREE_IN="$IN/body.md" DRY_RUN=0
refused "a --path= naming another file is refused" 'may only name DOCTREE_IN'
run DOCTREE_ARGS="export 42 --out $IN/x.md"
refused "--out is refused" '\-\-out is refused'

# --- 6. DOCTREE_IN passed through ---------------------------------------------------------
run DOCTREE_ARGS='add 42 --kind para' DOCTREE_IN="$IN/body.md" DRY_RUN=0
[[ $rc -eq 0 && "$(argv)" == "doctree add 42 --kind para --file $IN/body.md" ]] &&
  pass "DOCTREE_IN goes in as --file" || fail "--file (rc=$rc): $(argv) / $(cat "$T/o")"
run DOCTREE_ARGS='add 42 --kind picture --caption "a b"' DOCTREE_IN="$IN/body.md" DRY_RUN=0
[[ $rc -eq 0 && "$(argv)" == "doctree add 42 --kind picture --caption a b --path $IN/body.md" ]] &&
  pass "DOCTREE_IN goes in as --path for a picture; quoted words stay one word" || fail "--path (rc=$rc): $(argv) / $(cat "$T/o")"
run DOCTREE_ARGS="edit 42 7 --field body --file $IN/../${IN##*/}/body.md" DOCTREE_IN="$IN/body.md" DRY_RUN=0
[[ $rc -eq 0 && "$(argv)" == "doctree edit 42 7 --field body --file $IN/body.md" ]] &&
  pass "an explicit --file naming DOCTREE_IN is kept, not doubled" || fail "explicit --file (rc=$rc): $(argv) / $(cat "$T/o")"
run DOCTREE_ARGS='media-put 42 --name "Brand logo.svg"' DOCTREE_IN="$IN/body.md" DRY_RUN=0
[[ $rc -eq 0 && "$(argv)" == "doctree media-put 42 --name Brand logo.svg --file $IN/body.md" ]] &&
  pass "media-put (SPL-7171) passes through: DOCTREE_IN goes in as --file, --name kept whole" || fail "media-put (rc=$rc): $(argv) / $(cat "$T/o")"
run DOCTREE_ARGS='media-put 42' DOCTREE_IN="$IN/body.md"
[[ $rc -eq 0 && "$(argv)" == "doctree --check media-put 42 --file $IN/body.md" ]] && grep -q 'OK DRY_RUN nothing was written' "$T/o" &&
  pass "media-put is a writing verb: DRY_RUN=1 makes only the --check call" || fail "media-put dry (rc=$rc): $(argv) / $(cat "$T/o")"

# --- 7. DRY_RUN ---------------------------------------------------------------------------
dry_ok=1
for a in 'create --title X' 'add 42 --kind para --text t' 'edit 42 7 --field title --value v' \
  'move 42 7 --ord 1' 'delete 42' 'rename 42 --title Y' 'folder --name f'; do
  run DOCTREE_ARGS="$a"
  [[ $rc -eq 0 && "$(argv)" == "doctree --check $a" ]] && grep -q 'OK DRY_RUN nothing was written' "$T/o" || { dry_ok=0; fail "dry run '$a' (rc=$rc): $(argv) / $(cat "$T/o")"; }
done
(( dry_ok )) && pass "DRY_RUN=1 (default): the 7 writing verbs make only the parse-only --check call"
run DOCTREE_ARGS="edit 42 --item 7 --file $IN/body.md" DOCTREE_IN="$IN/body.md" STUB_CHECK=bad
if [[ $rc -ne 0 ]] && grep -q 'flag provided but not defined: -item' "$T/o" && ! grep -q 'OK DRY_RUN' "$T/o" && no_leak; then
  pass "DRY_RUN=1 with a flag the verb does not define fails (SPL-2545)"
else
  fail "a dry run with an undefined flag passed (rc=$rc): $(cat "$T/o")"
fi
run DOCTREE_ARGS='delete 42' STUB_CHECK=old
[[ $rc -eq 0 && "$(argv)" == "doctree --check delete 42" ]] && grep -q 'WARN.*predates --check' "$T/o" && grep -q 'OK DRY_RUN nothing was written' "$T/o" &&
  pass "an installed spool without --check: the dry run keeps its OK, with a WARN" || fail "old spool (rc=$rc): $(cat "$T/o")"
run DOCTREE_ARGS='read 42'
[[ $rc -eq 0 && "$(argv)" == "doctree read 42" ]] &&
  pass "a read runs under the default DRY_RUN" || fail "read (rc=$rc): $(cat "$T/o")"

# --- 8. DOCTREE_FS ------------------------------------------------------------------------
fs_of() { sed -n 's/^fs|//p' "$T/calls"; }
run DOCTREE_ARGS='read 42'
[[ $rc -eq 0 && "$(fs_of)" == "" ]] && pass "no DOCTREE_FS: no SPOOL_DOCTREE_FS" || fail "fs unset: $(cat "$T/calls")"
run DOCTREE_ARGS='create --title X' DOCTREE_FS=repo DRY_RUN=0
[[ $rc -eq 0 && "$(fs_of)" == repo && "$(argv)" == "doctree create --title X" ]] &&
  pass "DOCTREE_FS=repo reaches the spool as SPOOL_DOCTREE_FS=repo" || fail "fs repo (rc=$rc): $(cat "$T/calls") / $(cat "$T/o")"
run DOCTREE_ARGS='read 42' DOCTREE_FS=git
refused "DOCTREE_FS=git is refused" "DOCTREE_FS is workspace or repo, not 'git'"

# --- 9. the caller check (SPL-2078) --------------------------------------------------------
NOBODY=(AGENT_ID= SPOOL_AGENT_ID= MCP_BOT_AGENT_ID= TMUX_PANE=)
run DOCTREE_ARGS='add 42 --kind para --text t' DESK_AGENT=c-001 AGENT_ID=c-999 DRY_RUN=0
refused "a DRY_RUN=0 write as DESK_AGENT=c-001 from AGENT_ID=c-999 is refused" 'DESK_AGENT=c-001 is not you (c-999): a lane without its own desk seat sends the DRY_RUN=0 command list to the orchestrator'
run DOCTREE_ARGS='delete 42' DESK_AGENT=c-001 AGENT_ID=c-001 DRY_RUN=0
[[ $rc -eq 0 && "$(argv)" == "doctree delete 42" ]] &&
  pass "DESK_AGENT = AGENT_ID passes the caller check" || fail "own seat (rc=$rc): $(argv) / $(cat "$T/o")"
run DOCTREE_ARGS='delete 42' DESK_AGENT=c-001 AGENT_ID=c-999
[[ $rc -eq 0 && "$(argv)" == "doctree --check delete 42" ]] && grep -q 'OK DRY_RUN nothing was written' "$T/o" &&
  pass "DRY_RUN=1 with a foreign DESK_AGENT still prints the command" || fail "foreign dry run (rc=$rc): $(cat "$T/o")"
run DOCTREE_ARGS='read 42' DESK_AGENT=c-001 AGENT_ID=c-999 DRY_RUN=0
[[ $rc -eq 0 && "$(argv)" == "doctree read 42" ]] &&
  pass "a read with a foreign DESK_AGENT still runs" || fail "foreign read (rc=$rc): $(cat "$T/o")"
run DOCTREE_ARGS='rename 42 --title Y' DESK_AGENT=c-001 "${NOBODY[@]}" DRY_RUN=0
refused "a write with no caller id is refused" 'DESK_AGENT=c-001 is not you (no caller id'
run DOCTREE_ARGS='rename 42 --title Y' DESK_AGENT=c-001 "${NOBODY[@]}" TMUX_PANE=%9 STUB_WNAME='bx1: c-001 orchestrator' DRY_RUN=0
[[ $rc -eq 0 && "$(argv)" == "doctree rename 42 --title Y" ]] &&
  pass "no AGENT_ID: the id of the \$TMUX_PANE window is the caller" || fail "pane caller (rc=$rc): $(cat "$T/o")"
run DOCTREE_ARGS='rename 42 --title Y' DESK_AGENT=c-001 "${NOBODY[@]}" TMUX_PANE=%9 STUB_WNAME='bx1: c-129 T030B' DRY_RUN=0
refused "a \$TMUX_PANE window of another agent is refused" 'DESK_AGENT=c-001 is not you (c-129)'

# --- 10. a short id (SPL-5338) -------------------------------------------------------------
U1=0d291303-1111-4222-8333-444455556666 U2=d6767a99-7777-4888-9999-aaaabbbbcccc
run DOCTREE_ARGS='edit 0d291303 d6767a99 --field title --value v' DRY_RUN=0
refused "a live edit with 8-hex short ids is refused before the hub's 404" 'short id(s) 0d291303 d6767a99: the hub resolves only the full uuid'
run DOCTREE_ARGS='edit 0d291303 d6767a99 --field title --value v'
refused "DRY_RUN=1 with 8-hex short ids fails as the live run would" 'short id(s) 0d291303 d6767a99: the hub resolves only the full uuid'
run DOCTREE_ARGS="add $U1 --kind para --item=d6767a99 --text t"
refused "a short id as --item= is refused" 'short id(s) d6767a99:'
run DOCTREE_ARGS="move $U1 $U2 --parent 0d291303"
refused "a short id as --parent is refused" 'short id(s) 0d291303:'
run DOCTREE_ARGS='read 0d291303'
refused "a read with a short doc id is refused too" 'short id(s) 0d291303:'
run DOCTREE_ARGS="delete $U1 -- d6767a99"
refused "a short id after the -- end-of-flags marker is refused" 'short id(s) d6767a99:'
run DOCTREE_ARGS="edit $U1 $U2 --field title --value deadbeef --json"
[[ $rc -eq 0 && "$(argv)" == "doctree --check edit $U1 $U2 --field title --value deadbeef --json" ]] && grep -q 'OK DRY_RUN nothing was written' "$T/o" &&
  pass "full uuids pass; an 8-hex --value is text, not an id" || fail "full uuid dry run (rc=$rc): $(argv) / $(cat "$T/o")"
run DOCTREE_ARGS="move $U1 $U2 --rev 12345678 --ord 1"
[[ $rc -eq 0 ]] && pass "an 8-digit --rev is a number, not an id" || fail "rev (rc=$rc): $(cat "$T/o")"

# --- 11. _spl_desk_args_split / _spl_desk_in_file and one-copy (r12-02) -------------------
dt_f="$PROJ_ROOT/src/bash/run/spl-desk-doctree.func.sh"
ws_f="$PROJ_ROOT/src/bash/run/spl-desk-wsdoc.func.sh"

out="$(DEMO_ARGS='edit "a b" c' bash -c '
  set -uo pipefail; do_log() { echo "$*"; }
  . "$1"; arr=(); _spl_desk_args_split arr DEMO_ARGS "demo hint" || exit $?
  printf "N=%d 0=%s 1=%s 2=%s\n" "${#arr[@]}" "${arr[0]}" "${arr[1]}" "${arr[2]}"' _ "$dt_f" 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == "N=3 0=edit 1=a b 2=c" ]] &&
  pass "11: _spl_desk_args_split splits quoted shell args into caller array" || fail "11: split ok ($rc: $out)"

out="$(DEMO_ARGS='   ' bash -c '
  set -uo pipefail; do_log() { echo "$*"; }
  . "$1"; arr=(); _spl_desk_args_split arr DEMO_ARGS "demo hint"' _ "$dt_f" 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == *"FATAL DEMO_ARGS must carry demo hint"* ]] &&
  pass "11: _spl_desk_args_split refuses blank var with caller hint" || fail "11: split empty ($rc: $out)"

out="$(DEMO_ARGS='edit "unclosed' bash -c '
  set -uo pipefail; do_log() { echo "$*"; }
  . "$1"; arr=(); _spl_desk_args_split arr DEMO_ARGS "demo hint"' _ "$dt_f" 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == *"FATAL DEMO_ARGS does not parse (an unbalanced quote?):"* ]] &&
  pass "11: _spl_desk_args_split refuses unbalanced quotes" || fail "11: split bad ($rc: $out)"

out="$(DEMO_IN="$IN/body.md" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state/dev" bash -c '
  set -uo pipefail; do_log() { echo "$*"; }
  . "$1"; v=""; _spl_desk_in_file v DEMO_IN || exit $?
  printf "V=%s\n" "$v"' _ "$dt_f" 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == "V=$IN/body.md" ]] &&
  pass "11: _spl_desk_in_file resolves readable file under /tmp" || fail "11: in ok ($rc: $out)"

out="$(DEMO_IN="" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state/dev" bash -c '
  set -uo pipefail; do_log() { echo "$*"; }
  . "$1"; v="keep"; _spl_desk_in_file v DEMO_IN || exit $?
  printf "V=[%s]\n" "$v"' _ "$dt_f" 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == "V=[]" ]] &&
  pass "11: _spl_desk_in_file allows empty when optional" || fail "11: in opt ($rc: $out)"

out="$(DEMO_IN="" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state/dev" bash -c '
  set -uo pipefail; do_log() { echo "$*"; }
  . "$1"; v=""; _spl_desk_in_file v DEMO_IN "write needs DEMO_IN"' _ "$dt_f" 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == *"FATAL write needs DEMO_IN"* ]] &&
  pass "11: _spl_desk_in_file logs required message and returns 1 when empty" || fail "11: in req ($rc: $out)"

out="$(DEMO_IN="$IN/link" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state/dev" bash -c '
  set -uo pipefail; do_log() { echo "$*"; }
  . "$1"; v=""; _spl_desk_in_file v DEMO_IN' _ "$dt_f" 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == *"FATAL DEMO_IN lies in the desk state, which never leaves this action"* ]] &&
  pass "11: _spl_desk_in_file refuses symlink into desk state" || fail "11: in link ($rc: $out)"

out="$(DEMO_IN=/etc/hostname APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state/dev" bash -c '
  set -uo pipefail; do_log() { echo "$*"; }
  . "$1"; v=""; _spl_desk_in_file v DEMO_IN' _ "$dt_f" 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == *"FATAL DEMO_IN must lie in the caller's worktree"* ]] &&
  pass "11: _spl_desk_in_file refuses file outside allowed roots" || fail "11: in outside ($rc: $out)"

awk '/^_spl_desk_in_file\(\)/,/^}/' "$dt_f" | grep 'for root in "${APP_PATH:-}" /tmp /var/spool-hub/dispatch; do' >/dev/null &&
  pass "11: _spl_desk_in_file roots list names APP_PATH, /tmp and /var/spool-hub/dispatch" || fail "11: in roots"

[[ "$(grep -c '^_spl_desk_args_split()' "$dt_f")" -eq 1 && "$(grep -c '^_spl_desk_in_file()' "$dt_f")" -eq 1 ]] &&
  pass "11: one copy: spl-desk-doctree.func.sh hosts _spl_desk_args_split and _spl_desk_in_file" || fail "11: host"
own_ws="$(grep -nE 'shlex\.split|realpath -e|lies in the desk state|must lie in the caller' "$ws_f" | grep -vE '^[0-9]+:[[:space:]]*#' || true)"
[[ -z "$own_ws" ]] && grep -q '_spl_desk_args_split ' "$ws_f" && grep -q '_spl_desk_in_file ' "$ws_f" &&
  pass "11: one copy: spl-desk-wsdoc.func.sh delegates split and in-file to _spl_desk_*" || fail "11: wsdoc own=[$own_ws]"

out="$(WSDOC_ARGS='read ws/agents/a.md' bash -c '
  set -uo pipefail; do_log() { echo "$*"; }
  . "$1"; a=(); _spl_desk_wsdoc_split a || exit $?
  printf "A=%s|%s\n" "${a[0]}" "${a[1]}"' _ "$ws_f" 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == "A=read|ws/agents/a.md" ]] &&
  pass "11: standalone: spl-desk-wsdoc lazy-loads _spl_desk_args_split" || fail "11: standalone ws split ($rc: $out)"

out="$(WSDOC_IN="" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state/dev" bash -c '
  set -uo pipefail; do_log() { echo "$*"; }
  . "$1"; v=""; _spl_desk_wsdoc_in v' _ "$ws_f" 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == *"FATAL write needs WSDOC_IN: the body file"* ]] &&
  pass "11: standalone: spl-desk-wsdoc lazy-loads _spl_desk_in_file and preserves required msg" || fail "11: standalone ws req ($rc: $out)"

out="$(WSDOC_IN="$IN/body.md" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state/dev" bash -c '
  set -uo pipefail; do_log() { echo "$*"; }
  . "$1"; v=""; _spl_desk_wsdoc_in v || exit $?
  printf "V=%s\n" "$v"' _ "$ws_f" 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == "V=$IN/body.md" ]] &&
  pass "11: standalone: spl-desk-wsdoc resolves valid WSDOC_IN via _spl_desk_in_file" || fail "11: standalone ws ok ($rc: $out)"

# --- 12. the openable link (SPL-8522) ----------------------------------------------------
DOC=4a91be96-1111-4222-8333-444455556666
printf '%s\trepo-a.md\trepo\n%s\tws-only.md\tt1\n' "$U2" "$U1" >"$T/qto-docs.tsv"
JSON='{"docs":[{"id":"42","title":"Rebuild guide"}]}'
# run12 [VAR=value]...: the action; stdout in $T/so, stderr in $T/se, rc in $rc
run12() {
  : >"$T/calls"
  SNIPPET='do_spl_desk_cnf() { SPL_HUB_URL=https://hub.invalid; }
do_spl_desk_doctree' in_orc TENANT_ID=t1 DESK_BOX=box-desk DESK_AGENT=a-177 AGENT_ID=a-177 CALLS="$T/calls" \
    SPL_WUI_URL=https://wui.invalid QTO_MAP="$T/qto-docs.tsv" STUB_CREATE_ID="$DOC" "$@" >"$T/so" 2>"$T/se"
  rc=$?
}
link_of() { sed -n 's/^link: //p' "$T/se" "$T/so"; }
WS="https://wui.invalid/workspace/docs?doc=$DOC&view=doc"
# R7 W1: flags before the doc id, and `--`, are skipped: the link is <doc>,
# never ?doc=--item or ?doc=--.
for v in "head $DOC" "read $DOC" "read $DOC --item $U1" "read --item $U1 $DOC" "read --item=$U1 $DOC" \
  "head -- $DOC" "read --json $DOC"; do
  run12 DOCTREE_ARGS="$v"
  [[ $rc -eq 0 && "$(link_of)" == "$WS" && "$(cat "$T/so")" == "$JSON" ]] &&
    pass "12: workspace '$v' prints /workspace/docs?doc=<id>&view=doc on stderr; stdout stays the JSON" ||
    fail "12: workspace $v (rc=$rc): out=$(cat "$T/so") err=$(cat "$T/se")"
done
run12 DOCTREE_ARGS='create --title X' DRY_RUN=0
[[ $rc -eq 0 && "$(link_of)" == "$WS" && "$(cat "$T/so")" == "{\"id\":\"$DOC\",\"root\":\"r1\"}" ]] &&
  pass "12: workspace create prints the new doc's link from the answer's id" || fail "12: create (rc=$rc): out=$(cat "$T/so") err=$(cat "$T/se")"
[[ "$(link_of)" != */docs/"$DOC"* ]] &&
  pass "12: a workspace link is never the repo /docs/<id> form" || fail "12: workspace link is /docs/<id>: $(link_of)"
run12 DOCTREE_ARGS="head -- -x"
[[ $rc -eq 0 && -z "$(link_of)" ]] && grep -q 'WARN no doc id in the head answer' "$T/se" &&
  pass "12: a doc id that starts with - is refused: a WARN, no link" || fail "12: dash id (rc=$rc): $(cat "$T/se")"
run12 DOCTREE_ARGS="read --item $U1 $U2" DOCTREE_FS=repo
[[ $rc -eq 0 && "$(link_of)" == "https://wui.invalid/docs/repo-a.md" ]] && ! grep -q 'WARN repo doc --item' "$T/se" &&
  pass "12: repo 'read --item <item> <doc>' maps <doc>, never --item" || fail "12: repo --item (rc=$rc): $(cat "$T/se")"
run12 DOCTREE_ARGS="head $U2" DOCTREE_FS=repo
[[ $rc -eq 0 && "$(link_of)" == "https://wui.invalid/docs/repo-a.md" && "$(cat "$T/so")" == "$JSON" ]] &&
  pass "12: repo head prints /docs/<md path> from the qto map" || fail "12: repo head (rc=$rc): $(cat "$T/se")"
run12 DOCTREE_ARGS="read $U1" DOCTREE_FS=repo
[[ $rc -eq 0 && -z "$(link_of)" ]] && grep -q "WARN repo doc $U1 has no row in the qto map" "$T/se" &&
  pass "12: a repo doc without a repo row in the map: a WARN, no guessed link" || fail "12: repo unmapped (rc=$rc): $(cat "$T/se")"
run12 DOCTREE_ARGS='create --title X' DOCTREE_FS=repo DRY_RUN=0
[[ $rc -eq 0 && -z "$(link_of)" ]] && grep -q "WARN repo doc $DOC has no row" "$T/se" &&
  pass "12: a fresh repo create (not mapped yet): a WARN, no link" || fail "12: repo create (rc=$rc): $(cat "$T/se")"
run12 DOCTREE_ARGS="head $DOC" SPL_WUI_URL=
[[ $rc -eq 0 && -z "$(link_of)" ]] && grep -q 'WARN the cnf gives no WUI host' "$T/se" &&
  pass "12: no WUI host from the cnf: a WARN, no link" || fail "12: no base (rc=$rc): $(cat "$T/se")"
run12 DOCTREE_ARGS=list
[[ $rc -eq 0 && ! -s "$T/se" ]] && pass "12: list prints no link" || fail "12: list (rc=$rc): $(cat "$T/se")"
run12 DOCTREE_ARGS='create --title X'
[[ $rc -eq 0 && -z "$(link_of)" ]] && pass "12: a dry-run create prints no link" || fail "12: dry create: $(cat "$T/so" "$T/se")"
grep -qE 'https?://[A-Za-z0-9-]+\.[A-Za-z]' "$PROJ_ROOT/src/bash/run/spl-desk-doctree.func.sh" &&
  fail "12: a literal host in spl-desk-doctree.func.sh" || pass "12: the action names no literal host"

echo "desk-doctree: $fails failure(s)"
((fails == 0))
