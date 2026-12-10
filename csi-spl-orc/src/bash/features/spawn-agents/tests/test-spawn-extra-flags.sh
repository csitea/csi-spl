#!/usr/bin/env bash
# SPL-7686: a claude seat's extra launch flags (an owner-Chrome seat's
# --mcp-config <file>) survive a rotation and a restore. The spawn takes them
# from SPAWN_CLAUDE_EXTRA_FLAGS and records lifetime/extra-flags; a rotation
# (a SPAWN_REUSE_ID=1 spawn) and restore-claude*.sh read that record back.
#   E1 spawn: the flags follow the permission flag, the record is planned
#   E2 rotation: a respawn given no flags reads the record (RED before)
#   E3 restore-claude and restore-claude-plain read the record (RED before)
#   E4 control: no flags, no record -> the line as today, bypass only
#   E5 refusals: a permission flag, a shell character, a bad record
#   E6 a grok spawn never reads a claude record; spawn-window passes the env
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
unset TMUX TMUX_PANE
export SPAWN_DRY_RUN=1 SPOOL_BIN=/opt/x/spool CLAUDE_BIN=claude GROK_BIN=grok
WD="$T_TMP/plain"; mkdir -p "$WD"
echo brief > "$T_TMP/brief.md"
FL="--mcp-config /x/chrome-owner.mcp.json"
launch() {  # KIND ID [VAR=value...]
  local k="$1" id="$2"; shift 2
  rm -rf "$T_TMP/plan"; mkdir -p "$T_TMP/plan"
  env SPAWN_PLAN_DIR="$T_TMP/plan" "$@" bash "$T_SCRIPTS/spawn-$k.sh" "$id" "$WD" "$T_TMP/brief.md" "do the thing" > "$T_TMP/plan/out" 2>&1
  echo "rc=$?"; cat "$T_TMP/plan/launch.cmd" 2>/dev/null; echo; cat "$T_TMP/plan/out"
}
record() { mkdir -p "$SPOOL_ROOT/$1/lifetime"; printf '%s\n' "$2" > "$SPOOL_ROOT/$1/lifetime/extra-flags"; }
r() { RESTORE_PRINT=1 bash "$T_SCRIPTS/restore-$1.sh" "${@:2}" 2>&1; }

# --- E1 spawn ----------------------------------------------------------------
out="$(launch claude c-781 SPAWN_CLAUDE_EXTRA_FLAGS="$FL")"
has "E1: the flags follow the permission flag" "'claude' --name 'c-781' --dangerously-skip-permissions $FL" "$out"
has "E1: ... and the record is planned" "extraflags $FL -> $SPOOL_ROOT/c-781/lifetime/extra-flags" "$out"

# --- E2 rotation ---------------------------------------------------------------
record c-782 "$FL"
out="$(launch claude c-782 SPAWN_REUSE_ID=1)"
has "E2: a rotation (SPAWN_REUSE_ID=1) keeps the recorded flags" "--dangerously-skip-permissions $FL" "$out"
out="$(launch claude c-782)"
hasnt "E2: a fresh spawn of the id does not read an old record" "--mcp-config" "$(head -n2 <<<"$out")"

# --- E3 restore ----------------------------------------------------------------
record c-783 "$FL"
has "E3: restore-claude keeps the recorded flags" "'claude' --name 'c-783' --dangerously-skip-permissions $FL --resume sid-a" "$(r claude c-783 "$WD" sid-a)"
has "E3: restore-claude-plain keeps them" "'claude' --name 'c-783' --dangerously-skip-permissions $FL --resume sid-b" "$(r claude-plain c-783 "$WD" sid-b)"

# --- E4 control: no extra flags ------------------------------------------------
out="$(launch claude c-784)"
has "E4: no flags -> the spawn line as today" "'claude' --name 'c-784' --dangerously-skip-permissions" "$out"
hasnt "E4: ... with no extra flag" "--mcp-config" "$out"
hasnt "E4: ... and never another permission mode" "--permission-mode" "$out"
has "E4: ... no record planned" "extraflags <none> -> $SPOOL_ROOT/c-784/lifetime/extra-flags" "$out"
out="$(r claude c-784 "$WD" sid-c)"
has "E4: restore with no record: the line as today" "'claude' --name 'c-784' --dangerously-skip-permissions --resume sid-c" "$out"
hasnt "E4: ... never another permission mode" "--permission-mode" "$out"

# --- E5 refusals ---------------------------------------------------------------
out="$(launch claude c-785 SPAWN_CLAUDE_EXTRA_FLAGS='--permission-mode auto')"
has "E5: a permission flag in the extra flags is refused" "carry a permission flag" "$out"
hasnt "E5: ... and nothing is launched" "--permission-mode auto" "$(cat "$T_TMP/plan/launch.cmd" 2>/dev/null)"
out="$(launch claude c-786 SPAWN_CLAUDE_EXTRA_FLAGS='--mcp-config /x/a.json; rm -rf /x')"
has "E5: a shell character is refused" "hold a character other than" "$out"
record c-787 '--mcp-config $(id)'
out="$(r claude c-787 "$WD" sid-d)"; rc=$?
eq "E5: a restore refuses a bad record" 1 "$rc"
hasnt "E5: ... and prints no launch line" "spool-harness.sh" "$out"
out="$(launch claude c-787 SPAWN_REUSE_ID=1)"
has "E5: a rotation refuses a bad record" "are refused" "$out"

# --- E6 scope ----------------------------------------------------------------
record g-788 "$FL"
hasnt "E6: a grok spawn never reads the record" "--mcp-config" "$(launch grok g-788 SPAWN_REUSE_ID=1)"
has "E6: spawn-window passes SPAWN_CLAUDE_EXTRA_FLAGS to the launcher" " SPAWN_CLAUDE_EXTRA_FLAGS " "$(grep -E '^for v in|^ +SPOOL_BOX_TAG' "$T_SCRIPTS/spawn-window.sh")"
t_done
