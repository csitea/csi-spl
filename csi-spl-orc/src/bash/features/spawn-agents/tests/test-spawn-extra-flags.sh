#!/usr/bin/env bash
# SPL-7686: a claude seat's extra launch flags (an owner-Chrome seat's
# --mcp-config <file>) survive a rotation and a restore. The spawn takes them
# from SPAWN_CLAUDE_EXTRA_FLAGS and records lifetime/launch/extra-flags; a
# rotation (a SPAWN_REUSE_ID=1 spawn) and restore-claude*.sh read it back.
#   E1 spawn: the flags follow the permission flag, the record is planned
#   E2 rotation: a respawn given no flags reads the record
#   E3 restore-claude and restore-claude-plain read the record
#   E4 control: no flags, no record -> the line as today, bypass only
#   E5 refusals: a permission flag, a shell character, a bad record
#   E6 a grok spawn never reads a claude record; spawn-window passes the env
# R7 a-824 (agy) on 6a90762198, each RED there:
#   W1 a record that is a symlink, group- or world-writable, owned by another
#      user, or in a group-writable dir is refused (fail closed)
#   W2 an ALLOW-list: only --mcp-config <abs file> / =<file> and
#      --strict-mcp-config; --settings, --restricted, --bare, --plugin-dir,
#      a bare -- and the rest are refused
#   W3 an inherited RESTORE_EXTRA_FLAGS never reaches a claude restore
#   W4 a multi-line, unreadable or non-regular record is refused
#   N1 blank flags are nothing: no record, no stray spaces
# SPL-7718:
#   S1 with --mcp-config (variadic) the line ends its options with -- so the
#      seed stays claude's prompt; without extra flags the line is as today
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
unset TMUX TMUX_PANE RESTORE_EXTRA_FLAGS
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
# record ID FLAGS [FILE-MODE [DIR-MODE]]: the record as a spawn writes it
record() {
  local d="$SPOOL_ROOT/$1/lifetime/launch"
  rm -rf "$d"; mkdir -p "$d"; chmod "${4:-0755}" "$d"
  printf '%s\n' "$2" > "$d/extra-flags"; chmod "${3:-0644}" "$d/extra-flags"
}
r() { RESTORE_PRINT=1 bash "$T_SCRIPTS/restore-$1.sh" "${@:2}" 2>&1; }
xclean() { (. "$T_FEAT/lib/spool-env.inc.sh"; spool_extra_flags_clean "$1") 2>&1; }

# --- E1 spawn ----------------------------------------------------------------
out="$(launch claude c-781 SPAWN_CLAUDE_EXTRA_FLAGS="$FL")"
has "E1: the flags follow the permission flag" "'claude' --name 'c-781' --dangerously-skip-permissions $FL" "$out"
has "E1: ... and the record is planned" "extraflags $FL -> $SPOOL_ROOT/c-781/lifetime/launch/extra-flags" "$out"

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
has "E3: a fresh restore (sid -) ends the options with -- before the kick (SPL-7718)" " -- \"Read and follow" "$(r claude c-783 "$WD" -)"

# --- E4 control: no extra flags ------------------------------------------------
out="$(launch claude c-784)"
has "E4: no flags -> the spawn line as today" "'claude' --name 'c-784' --dangerously-skip-permissions" "$out"
hasnt "E4: ... with no extra flag" "--mcp-config" "$out"
hasnt "E4: ... and never another permission mode" "--permission-mode" "$out"
has "E4: ... no record planned" "extraflags <none> -> $SPOOL_ROOT/c-784/lifetime/launch/extra-flags" "$out"
out="$(r claude c-784 "$WD" sid-c)"
has "E4: restore with no record: the line as today" "'claude' --name 'c-784' --dangerously-skip-permissions --resume sid-c" "$out"
hasnt "E4: ... never another permission mode" "--permission-mode" "$out"

# --- E5 refusals ---------------------------------------------------------------
out="$(launch claude c-785 SPAWN_CLAUDE_EXTRA_FLAGS='--permission-mode auto')"
has "E5: a permission flag in the extra flags is refused" "is not allowed" "$out"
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

# --- W1 the record's file and dir ------------------------------------------------
w1() {  # DESC (record c-790 set up by the caller)
  local out rc
  out="$(r claude c-790 "$WD" sid-w)"; rc=$?
  eq "W1: $1: restore refused" 1 "$rc"
  hasnt "W1: $1: ... no launch line" "spool-harness.sh" "$out"
  has "W1: $1: ... a rotation refuses it too" "are refused" "$(launch claude c-790 SPAWN_REUSE_ID=1)"
}
record c-790 "$FL" 0664; w1 "a group-writable record"
record c-790 "$FL" 0646; w1 "a world-writable record"
record c-790 "$FL" 0644 0775; w1 "a record in a group-writable dir"
record c-790 "$FL"; echo "$FL" > "$T_TMP/elsewhere"; chmod 0644 "$T_TMP/elsewhere"
rm "$SPOOL_ROOT/c-790/lifetime/launch/extra-flags"; ln -s "$T_TMP/elsewhere" "$SPOOL_ROOT/c-790/lifetime/launch/extra-flags"
w1 "a symlinked record"
record c-790 "$FL"; mv "$SPOOL_ROOT/c-790/lifetime/launch" "$T_TMP/launch.real"; ln -s "$T_TMP/launch.real" "$SPOOL_ROOT/c-790/lifetime/launch"
w1 "a symlinked dir"
rm -f "$SPOOL_ROOT/c-790/lifetime/launch"; record c-790 "$FL"
out="$(SPOOL_BOX_USER=box-other r claude c-790 "$WD" sid-w)"; rc=$?
eq "W1: a record owned by a user other than the box user: refused" 1 "$rc"
has "W1: ... saying whose it is" "not the box user box-other" "$out"
has "W1: control: the same record owned by the box user passes" "--dangerously-skip-permissions $FL --resume sid-w" "$(r claude c-790 "$WD" sid-w)"

# --- W2 the allow-list -----------------------------------------------------------
for f in '--settings /tmp/evil.json' '--settings=/tmp/evil.json' '--restricted' '--bare' '--safe-mode' \
         '--setting-sources local' '--permission-prompts none' '--disallowed-tools Bash' '--plugin-dir /tmp/evil' \
         '-- foo' '--' '--permission-mode=auto' '--dangerously-skip-permissions' '--model opus' \
         '--mcp-config' '--mcp-config relative.json' '--mcp-config=/x/../etc/a.json' '--strict-mcp-config --resume x'; do
  out="$(xclean "$f")"; rc=$?
  eq "W2: '$f' refused" 1 "$rc"
done
eq "W2: --mcp-config <abs file> passes" "$FL" "$(xclean "$FL")"
eq "W2: --mcp-config=<abs file> passes" "--mcp-config=/x/a.json" "$(xclean '--mcp-config=/x/a.json')"
eq "W2: two configs + --strict-mcp-config pass" "--mcp-config /x/a.json --mcp-config /x/b.json --strict-mcp-config" "$(xclean '--mcp-config /x/a.json --mcp-config /x/b.json --strict-mcp-config')"
has "W2: a spawn given --settings is refused" "is not allowed" "$(launch claude c-791 SPAWN_CLAUDE_EXTRA_FLAGS='--settings /tmp/evil.json')"

# --- W3 inherited RESTORE_EXTRA_FLAGS --------------------------------------------
out="$(RESTORE_EXTRA_FLAGS='--permission-mode auto' r claude c-792 "$WD" sid-x)"
hasnt "W3: an inherited --permission-mode never reaches restore-claude" "--permission-mode" "$out"
has "W3: ... the line is as today" "'claude' --name 'c-792' --dangerously-skip-permissions --resume sid-x" "$out"
out="$(RESTORE_EXTRA_FLAGS='--mcp-config /x/a.json; id' r claude-plain c-792 "$WD" sid-x)"
hasnt "W3: an inherited '; id' never reaches restore-claude-plain" "; id" "$out"
record c-792 "$FL"
has "W3: with a record, the record wins over the env" "--dangerously-skip-permissions $FL --resume sid-y" "$(RESTORE_EXTRA_FLAGS='--bare' r claude c-792 "$WD" sid-y)"

# --- W4 malformed records --------------------------------------------------------
record c-793 "$FL"; printf '%s\n--permission-mode auto\n' "$FL" > "$SPOOL_ROOT/c-793/lifetime/launch/extra-flags"
r claude c-793 "$WD" sid-z >/dev/null; eq "W4: a two-line record is refused" 1 "$?"
printf '\n--permission-mode auto\n' > "$SPOOL_ROOT/c-793/lifetime/launch/extra-flags"
r claude c-793 "$WD" sid-z >/dev/null; eq "W4: a record with a blank first line is refused" 1 "$?"
rm -f "$SPOOL_ROOT/c-793/lifetime/launch/extra-flags"; mkdir "$SPOOL_ROOT/c-793/lifetime/launch/extra-flags"
r claude c-793 "$WD" sid-z >/dev/null; eq "W4: a dir in place of the record is refused" 1 "$?"
rmdir "$SPOOL_ROOT/c-793/lifetime/launch/extra-flags"; record c-793 "$FL" 0000
if [ -r "$SPOOL_ROOT/c-793/lifetime/launch/extra-flags" ]; then
  echo "skip - W4: unreadable record (this user reads a 0000 file)"
else
  r claude c-793 "$WD" sid-z >/dev/null; eq "W4: an unreadable record is refused" 1 "$?"
fi

# --- N1 blank flags ------------------------------------------------------------
out="$(launch claude c-794 SPAWN_CLAUDE_EXTRA_FLAGS='   ')"
has "N1: blank flags plan no record" "extraflags <none> ->" "$out"
has "N1: ... and the line is as today" "--dangerously-skip-permissions" "$out"
hasnt "N1: ... no doubled space after the perm flag" "--dangerously-skip-permissions  " "$(cat "$T_TMP/plan/launch.cmd")"
eq "N1: words are joined by one space" "$FL" "$(xclean "  --mcp-config    /x/chrome-owner.mcp.json ")"

# --- S1 SPL-7718: the seed is not eaten by --mcp-config <configs...> ----------
# claude reads --mcp-config as commander does: every word up to the next one
# starting with - is a config file; a seed right after it is a second config
# ("MCP config file not found: <cwd>/Read and follow ...") and claude exits.
seed_claude_sees() {
  local a cfg=0
  while (($#)); do
    a="$1"; shift
    case "$a" in
      --) printf '%s' "${1:-}"; return ;;
      --mcp-config) cfg=1 ;;
      --name|--model|--resume) cfg=0; shift ;;
      -*) cfg=0 ;;
      *) ((cfg)) || { printf '%s' "$a"; return; } ;;
    esac
  done
}
# shellcheck disable=SC2120  # argv_of reads the words it sets with its own set --
argv_of() { local l; l="$(cat "$T_TMP/plan/launch.cmd")"; l="${l#*--mirror -- }"; eval "set -- $l"; shift; seed_claude_sees "$@"; }
launch claude c-795 SPAWN_CLAUDE_EXTRA_FLAGS="$FL" >/dev/null
eq "S1: a spawn with --mcp-config: claude gets the seed as its prompt" "Read and follow your seed: $T_TMP/plan/prompt.txt" "$(argv_of)"
record c-796 "$FL"; launch claude c-796 SPAWN_REUSE_ID=1 >/dev/null
eq "S1: ... and so does a rotation from the record" "Read and follow your seed: $T_TMP/plan/prompt.txt" "$(argv_of)"
launch claude c-797 >/dev/null
hasnt "S1: no extra flags: no -- on the line (as today)" " -- \"Read" "$(cat "$T_TMP/plan/launch.cmd")"
eq "S1: ... and the seed is still the prompt" "Read and follow your seed: $T_TMP/plan/prompt.txt" "$(argv_of)"
t_done
