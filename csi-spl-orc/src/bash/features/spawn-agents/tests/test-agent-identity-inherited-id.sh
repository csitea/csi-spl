#!/usr/bin/env bash
# test-agent-identity-inherited-id.sh — a process that only CARRIES a seat's
# id never writes that seat's record (SPL-8464).
#
# deb, 2026-12-17 and 18: a bare agy started by hand in c-001's scratch tmux
# session ("look") inherited SPOOL_AGENT_ID=c-001; the identity pass wrote
# agents/c-001.json as kind=agy, session_id=null, so the boot restore could
# not resume the seat; after the agy was TERMed the record was written to the
# probe again. Every writer of agents/<id>.json (the per-minute cron line, the
# tmux after-new-window and pane-exited hooks, riname, the restore, the
# rotation's adopt) goes through agent-identity.py record/reconcile/adopt.
# A fake /proc (AI_PROC_ROOT) and pane list (AI_PANES_FILE); nothing live.
#
#   1. a live claude seat c-001 is recorded; a bare agy carrying c-001 starts
#      while the seat's environment cannot be read (the owner hop failed):
#      record and reconcile leave c-001.json byte-identical and name the
#      refusal (output and refused.log, once per pid); the dry run logs nothing
#   2. the same with the seat readable: the CONFLICT rule holds, unchanged
#   3. after the agy exits, the passes leave the record byte-identical
#   4. a bare claude carrying c-001 (same kind) while the seat's process runs
#      unread: refused, record byte-identical
#   5. the seat is dead (tmux restart) and an agy carries c-001: the record
#      stays kind=claude with its session (alive turns false); the real seat
#      started again is recorded as ever
#   6. adopt refuses a pid whose kind is not its id's; controls: a claude on
#      a c- id and an agy on an a- id are recorded as ever
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
P="$T_TMP/proc"; H="$T_TMP/home"; W="$T_TMP/wt"
export AI_PROC_ROOT="$P" AI_PANES_FILE="$T_TMP/panes.tsv"
mkdir -p "$P" "$H/.claude/sessions" "$W"
. "$T_FEAT/lib/agent-identity.inc.sh"
MAP="$SPOOL_ROOT/agents"

proc() {  # PID PPID START ARGV0 CWD ENV-ID [ARGS...]
  local pid="$1" ppid="$2" start="$3" a0="$4" cwd="$5" id="$6"; shift 6
  mkdir -p "$P/$pid" "$cwd"
  printf '%s\0' "$a0" "$@" > "$P/$pid/cmdline"
  { [ -n "$id" ] && printf 'SPOOL_AGENT_ID=%s\0' "$id"; printf 'HOME=%s\0' "$H"; } > "$P/$pid/environ"
  ln -sfn "$cwd" "$P/$pid/cwd"
  printf '%s (%s) S %s 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 %s 0\n' "$pid" "${a0##*/}" "$ppid" "$start" > "$P/$pid/stat"
  printf 'Uid:\t%s\t%s\t%s\t%s\n' "$(id -u)" "$(id -u)" "$(id -u)" "$(id -u)" > "$P/$pid/status"
}
act() {  # ACTION [ENV=VAL...] — through the run action, as ./run -a would
  local a="$1"; shift
  env PROJ_PATH="$T_REPO/csi-spl-orc" "$@" bash -c '
    set -uo pipefail; do_log() { echo "$*"; }
    for f in "$PROJ_PATH"/src/bash/run/spl-agent-identity-*.func.sh; do source "$f"; done
    "$0"' "$a"
}
rec() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get(sys.argv[2]))' "$MAP/$1.json" "$2" 2>/dev/null; }
same() { cmp -s "$T_TMP/c-001.want" "$MAP/c-001.json"; }
passes() {  # record and reconcile, both writing, as the cron line and hooks do
  act do_spl_agent_identity_record DRY_RUN=0
  act do_spl_agent_identity_reconcile DRY_RUN=0
}
unread() { chmod 000 "$P/102/environ"; }
read_ok() { chmod 644 "$P/102/environ"; }

# The seat: a pane shell (100) with claude c-001 (102) under it.
proc 100 1 500 /bin/bash "$T_TMP" ""
proc 102 100 502 /usr/bin/claude "$W/c-001" c-001 --session-id s-001 --dangerously-skip-permissions
printf 'main\t@1\t%%1\t100\tc-001\n' > "$AI_PANES_FILE"
act do_spl_agent_identity_record DRY_RUN=0 >/dev/null
eq "0. the seat is recorded: claude, its session, its pid" "claude|s-001|102|True" "$(rec c-001 kind)|$(rec c-001 session_id)|$(rec c-001 pid)|$(rec c-001 alive)"
cp "$MAP/c-001.json" "$T_TMP/c-001.want"

# --- 1 --------------------------------------------------------------------------
# The probe: the seat's scratch session "look", a shell (300) and a bare agy (302).
proc 300 1 700 /bin/bash "$W/c-001/look" c-001
proc 302 300 702 /usr/bin/agy "$W/c-001/look/agy-look/empty" c-001
printf 'look\t@9\t%%9\t300\tbash\n' >> "$AI_PANES_FILE"
unread
out="$(act do_spl_agent_identity_record)"
has "1. the dry run names the refusal" "SKIP pid 302 (agy): REFUSED write: c-001 is a claude id, this process is agy" "$out"
check "1. ... and logs nothing" test ! -e "$MAP/refused.log"
out="$(passes)"
check "1. record + reconcile at the agy's start: c-001.json byte-identical" same
eq "1. ... kind, session, pid of the seat" "claude|s-001|102" "$(rec c-001 kind)|$(rec c-001 session_id)|$(rec c-001 pid)"
has "1. ... the pass names the refusal" "REFUSED write: c-001 is a claude id, this process is agy" "$out"
eq "1. ... refused.log holds it once, with the probe's cwd" 1 "$(grep -c "REFUSED c-001 pid 302 (agy, cwd $W/c-001/look/agy-look/empty)" "$MAP/refused.log" 2>/dev/null)"
passes >/dev/null
eq "1. ... a second pass adds no line" 1 "$(grep -c 'REFUSED c-001 pid 302 ' "$MAP/refused.log" 2>/dev/null)"
hasnt "1. reconcile plans no rename of the probe's window" "RENAME	%9" "$(ai_panes | ai_py reconcile)"

# --- 2 --------------------------------------------------------------------------
read_ok
passes >/dev/null
check "2. the seat readable too: c-001.json byte-identical" same

# --- 3 --------------------------------------------------------------------------
mv "$P/302" "$T_TMP/302.gone"
passes >/dev/null
check "3. the agy exited: c-001.json byte-identical" same

# --- 4 --------------------------------------------------------------------------
proc 312 300 712 /usr/bin/claude "$W/c-001/look" c-001
unread
out="$(passes)"
check "4. a bare claude carrying c-001 while the seat runs unread: byte-identical" same
has "4. ... refused, naming the seat's live pid" "REFUSED write: c-001's record names live pid 102 (claude)" "$out"
read_ok; rm -rf "$P/312"

# --- 5 --------------------------------------------------------------------------
rm -rf "$P/102" "$P/100"; printf 'look\t@9\t%%9\t300\tbash\n' > "$AI_PANES_FILE"
mv "$T_TMP/302.gone" "$P/302"
passes >/dev/null
eq "5. the seat dead, an agy carries c-001: still claude, its session, alive false" "claude|s-001|102|False" "$(rec c-001 kind)|$(rec c-001 session_id)|$(rec c-001 pid)|$(rec c-001 alive)"
rm -rf "$P/302"
proc 400 1 900 /bin/bash "$T_TMP" ""
proc 402 400 902 /usr/bin/claude "$W/c-001" c-001 --session-id s-001
printf 'main\t@2\t%%2\t400\tc-001\n' > "$AI_PANES_FILE"
passes >/dev/null
eq "5. the seat restored: recorded as ever" "claude|402|True" "$(rec c-001 kind)|$(rec c-001 pid)|$(rec c-001 alive)"

# --- 6 --------------------------------------------------------------------------
proc 500 1 950 /bin/bash "$T_TMP" ""
proc 502 500 952 /usr/bin/agy "$W/c-001/look2" c-001
printf 'look\t@5\t%%5\t500\tbash\n' >> "$AI_PANES_FILE"
out="$(ai_adopt c-001 502)"; rc=$?
eq "6. adopt refuses an agy on c-001 (exit 4)" 4 "$rc"
has "6. ... naming why" "c-001 is a claude id, this process is agy" "$out"
eq "6. ... the record keeps the seat" "claude|402" "$(rec c-001 kind)|$(rec c-001 pid)"
rm -rf "$P/502"
proc 602 400 962 /usr/bin/agy "$W/a-101" a-101
passes >/dev/null
eq "6. control: an agy on an a- id is recorded" "agy|602|True" "$(rec a-101 kind)|$(rec a-101 pid)|$(rec a-101 alive)"
t_done
