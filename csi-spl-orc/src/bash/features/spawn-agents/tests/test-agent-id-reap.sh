#!/usr/bin/env bash
# agent-id-reap.sh (specs/061 §3.6): an agent dead past SPOOL_ID_REAP_H is
# retired the way agent-id-retire.sh does it; one alive, or dead for less, is
# left alone; the dry run retires nothing; a blind view or a gap in the ticks
# decides nothing; a work-window-held, paused (paused.json) or human-held id is skipped (SPL-7739).
# A private tmux server; the live box is never touched.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
REAP="$T_SCRIPTS/agent-id-reap.sh"
export RETIRE_LANE=0 SPOOL_ID_REAP_H=6
unset DRY_RUN
R="$SPOOL_ROOT"
t_tmux

# A record as agent-identity.py writes it (indent=1, sort_keys).
rec() {  # ID ALIVE UPDATED_AT
  mkdir -p "$R/agents"
  python3 -c 'import json,sys; json.dump({"v":1,"id":sys.argv[1],"kind":"claude","alive":sys.argv[2]=="true","pid":None,"updated_at":sys.argv[3]}, open(sys.argv[4],"w"), indent=1, sort_keys=True)' \
    "$1" "$2" "$3" "$R/agents/$1.json"
}
agent() {  # ID: a spool dir + a registry row
  mkdir -p "$R/$1/inbox"
  printf '%s\tclaude\t%%9\t/x\t20261001T080000Z\n' "$1" >>"$R/registry.tsv"
}
reap() { SPOOL_NOW="$1" bash "$REAP" "${@:2}" 2>&1; }

agent c-004; rec c-004 false 2026-10-02T04:00:00Z   # dead 8 h at 12:00
agent c-005; rec c-005 false 2026-10-02T10:00:00Z   # dead 2 h
agent c-006                                          # no record: the reaper's clock
agent c-007; rec c-007 true 2026-10-02T04:00:00Z    # record says alive, window open
agent c-001                                          # a role id
P7="$(t_window 'tg: c-007 busy' 'sleep 600')"

# --- the dry run: plans, retires nothing -----------------------------------------
out="$(reap 2026-10-02T12:00:00Z)"; eq "the dry run exits 0" 0 "$?"
has "it plans c-004 (dead 8 h >= 6 h)" "PLAN c-004: dead 8 h" "$out"
has "...through agent-id-retire's own plan" "PLAN move" "$out"
has "c-005, dead 2 h, is kept" "KEEP c-005: dead 120 min" "$out"
has "c-006 is stamped dead now" "KEEP c-006: dead 0 min" "$out"
hasnt "c-007 (a window carries it) is not a candidate" "c-007" "$out"
hasnt "the role id c-001 is never reaped" "c-001" "$out"
check "the dry run moved nothing" test -d "$R/c-004/inbox" -a -e "$R/agents/c-004.json" -a ! -e "$R/.retired"
eq "...and the registry is whole" 5 "$(wc -l <"$R/registry.tsv")"

# --- apply ------------------------------------------------------------------------
out="$(reap 2026-10-02T12:10:00Z --apply)"; eq "--apply exits 0" 0 "$?"
has "c-004 is reaped" "REAP c-004: dead 8 h (>= 6 h; its record went alive=false at 2026-10-02T04:00:00Z)" "$out"
has "the retirement is logged" "agent-id-retire: c-004 retired at 20261002T121000Z" "$out"
check "c-004's spool dir went to .retired/" test ! -e "$R/c-004" -a -d "$R/.retired/c-004.20261001T080000Z/inbox"
check "c-004's record went to agents/retired/" test ! -e "$R/agents/c-004.json" -a -s "$R/agents/retired/c-004.20261001T080000Z.json"
has "c-004's row is in registry.retired.tsv" "c-004	claude" "$(cat "$R/registry.retired.tsv")"
check "c-005 (dead < 6 h) is untouched" test -d "$R/c-005/inbox" -a -e "$R/agents/c-005.json"
check "c-006 (seen dead 10 min) is untouched" test -d "$R/c-006/inbox"
check "c-007 (alive) is untouched" test -d "$R/c-007/inbox" -a -e "$R/agents/c-007.json"
check "the role id is untouched" test -d "$R/c-001/inbox"
has "DRY_RUN=0 is --apply" "START reap (apply)" "$(DRY_RUN=0 SPOOL_NOW=2026-10-02T12:15:00Z bash "$REAP" 2>&1)"

# --- the reaper's own clock: ticks within the gap carry the stamp ---------------------
out=""; for t in 13 14 15 16 17; do out+="$(reap "2026-10-02T${t}:00:00Z" --apply)"; done
has "c-005 is reaped once its record is 6 h dead (16:00)" "2026-10-02T16:00:00Z REAP c-005: dead 6 h" "$out"
check "...and retired" test ! -e "$R/c-005"
out="$(reap 2026-10-02T18:00:00Z --apply)"
has "c-006, seen dead by the ticks since 12:00, is reaped at 18:00" "REAP c-006: dead 6 h (>= 6 h; first seen dead by the reaper at 2026-10-02T12:00:00Z)" "$out"
check "...and retired" test ! -e "$R/c-006"

# --- a gap in the ticks starts the clock again (a reboot reaps nobody) ----------------
agent c-008
reap 2026-10-02T18:30:00Z --apply >/dev/null
out="$(reap 2026-10-03T03:00:00Z --apply)"
has "after a gap the stamps start again" "every dead-since stamp starts again" "$out"
has "c-008, last seen 8.5 h ago across the gap, is kept" "KEEP c-008: dead 0 min" "$out"
check "...and not retired" test -d "$R/c-008/inbox"

# --- a window that closes later: alive clears the stamp --------------------------------
tmux -S "$SPOOL_TMUX_SOCKET" kill-window -t "$P7"
out="$(reap 2026-10-03T03:10:00Z --apply)"
has "c-007's record still says alive, its process is gone: reaper stamp now" "KEEP c-007: dead 0 min" "$out"

# --- a window still open but its record dead: retire refuses, SKIP not REAP -------------
agent c-009; rec c-009 false 2026-10-02T01:00:00Z
P9="$(t_window 'tg: c-009 shell' 'sleep 600')"
out="$(reap 2026-10-03T03:20:00Z --apply)"
hasnt "a window carrying the id keeps it whatever the record says" "c-009" "$out"
check "...untouched" test -d "$R/c-009/inbox"
tmux -S "$SPOOL_TMUX_SOCKET" kill-window -t "$P9"

# --- a blind view decides nothing ------------------------------------------------
out="$(SPOOL_TMUX_SOCKET="$T_TMP/none.sock" reap 2026-10-03T03:30:00Z --apply)"; eq "tmux unreachable is exit 1" 1 "$?"
has "...and says why" "could not be asked: nothing decided" "$out"
check "...and c-009 (dead 26 h by its record) is still held" test -d "$R/c-009/inbox"

# --- a desk id has no window by design: never reaped (specs/061 follow-up) ---------
. "$T_SCRIPTS/../../../../../lib/bash/funcs/spl-desk-agents.func.sh"
agent "$SPL_RSP_AGENT"; rec "$SPL_RSP_AGENT" false 2026-10-02T01:00:00Z
agent c-688; rec c-688 false 2026-10-02T01:00:00Z
out="$(reap 2026-10-03T03:40:00Z --apply)"
hasnt "the responder's desk id, dead 26 h by its record, is not a candidate" "$SPL_RSP_AGENT" "$out"
check "...untouched" test -d "$R/$SPL_RSP_AGENT/inbox"
has "CONTROL an ordinary id dead as long is reaped" "REAP c-688: dead 26 h" "$out"

# --- a deliberate hold keeps a dead id (SPL-7739) ------------------------------------
# 2026-12-11: the work window closed c-187, c-273, c-691, c-852 and c-911 at
# 07:00Z (lifetime/work-window-held), the reaper retired all five ~6 h later and
# the 19:00Z restore had nothing left to restore.
agent c-187; rec c-187 false 2026-10-02T20:40:00Z   # dead 7 h at 03:50, window-held
mkdir -p "$R/c-187/lifetime"; printf 'class=refactor\nlabel=work window refactor\ntries=0\n' >"$R/c-187/lifetime/work-window-held"
mkdir -p "$R/c-273@tbox/inbox" "$R/c-273@tbox/lifetime"; ln -s "c-273@tbox" "$R/c-273"   # the <id> -> <id>@<box> symlink
rec c-273 false 2026-10-02T20:40:00Z
printf 'class=perf\n' >"$R/c-273@tbox/lifetime/work-window-held"
agent c-189; rec c-189 false 2026-10-02T20:40:00Z   # a human holds it until 05:00
date -u -d 2026-10-03T05:00:00Z +%s >"$R/c-189/.human-hold"
agent c-190; rec c-190 false 2026-10-02T20:40:00Z   # a human hold that ended at 03:00
date -u -d 2026-10-03T03:00:00Z +%s >"$R/c-190/.human-hold"
agent c-191; rec c-191 false 2026-10-02T20:40:00Z   # no hold: truly dead
out="$(reap 2026-10-03T03:50:00Z --apply)"
has "a work-window-held lane dead 7 h is skipped, with its reason" "SKIP c-187: dead 7 h, but its work window holds it ($R/c-187/lifetime/work-window-held)" "$out"
hasnt "...not reaped" "REAP c-187" "$out"
check "...its spool dir and record stay for the open-edge restore" test -f "$R/c-187/lifetime/work-window-held" -a -e "$R/agents/c-187.json"
has "a record under <id>@<box> holds it too" "SKIP c-273: dead 7 h, but its work window holds it" "$out"
check "...untouched" test -f "$R/c-273@tbox/lifetime/work-window-held" -a -e "$R/agents/c-273.json"
has "a live human hold keeps it" "SKIP c-189: dead 7 h, but a human holds it until 2026-10-03T05:00:00Z" "$out"
check "...untouched" test -d "$R/c-189/inbox"
has "an expired human hold keeps nothing" "REAP c-190: dead 7 h" "$out"
has "CONTROL a dead lane with no hold is still reaped" "REAP c-191: dead 7 h" "$out"
check "...and retired" test ! -e "$R/c-191"
rm -f "$R/c-187/lifetime/work-window-held"
out="$(reap 2026-10-03T03:55:00Z --apply)"
has "once its record is gone (restored, or dropped) the reaper reaps it again" "REAP c-187: dead 7 h" "$out"

# --- a priority 1 pause keeps a dead id (spec 150 3.4.1, row B16b; R7 c-286 W1) -----
# The pause closes the window and writes lifetime/paused.json; the resume
# (row B16c) restores the lane from it, so the reaper must never retire it.
agent c-192; rec c-192 false 2026-10-02T20:40:00Z   # dead 7 h at 03:50, paused
mkdir -p "$R/c-192/lifetime"; echo '{"paused_at":"2026-10-02T20:40:00Z"}' >"$R/c-192/lifetime/paused.json"
mkdir -p "$R/c-193@tbox/inbox" "$R/c-193@tbox/lifetime"; ln -s "c-193@tbox" "$R/c-193"
rec c-193 false 2026-10-02T20:40:00Z
echo '{}' >"$R/c-193@tbox/lifetime/paused.json"
agent c-194; rec c-194 false 2026-10-02T20:40:00Z   # CONTROL: no paused.json
out="$(reap 2026-10-03T03:50:00Z --apply)"
has "a paused lane dead 7 h is skipped, with its reason" "SKIP c-192: dead 7 h, but a priority 1 ask paused it ($R/c-192/lifetime/paused.json)" "$out"
hasnt "...not reaped" "REAP c-192" "$out"
check "...its spool dir and paused.json stay for the resume" test -f "$R/c-192/lifetime/paused.json" -a -e "$R/agents/c-192.json"
has "a paused.json under <id>@<box> holds it too" "SKIP c-193: dead 7 h, but a priority 1 ask paused it" "$out"
has "CONTROL the same lane with no paused.json is reaped" "REAP c-194: dead 7 h" "$out"

# --- SPL-7919: a seat that died together with its window is one note, at the first look ---
SENDS="$T_TMP/sends"; : >"$SENDS"; WT="$T_TMP/wt"; mkdir -p "$T_TMP/proc" "$WT" "$R/dispatch"
echo "999999 1" >"$T_TMP/proc/uptime"; echo "c-002@tbox 1" >"$R/dispatch/lease"
printf '#!/usr/bin/env bash\n[ -e "%s/send-fails" ] && exit 12\nprintf "%%s\\n" "$*" >>"%s"\n' "$T_TMP" "$SENDS" >"$T_TMP/send.sh"
export REAP_SEND_CMD="bash $T_TMP/send.sh" LEASE_PROC_ROOT="$T_TMP/proc" SPOOL_DESK_BOX=tbox
gone() {  # ID [ROW START]: an open row, its work dir there, no window
  mkdir -p "$R/$1/lifetime"; echo SPL-1 >"$R/$1/lifetime/issue"
  [ -d "$WT/$1" ] || { git -c init.defaultBranch="$1-a-slug" init -q "$WT/$1"; git -C "$WT/$1" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m t; }
  printf '%s\tclaude\t%%9\t%s\t%s\n' "$1" "$WT/$1" "${2:-20261003T035600Z}" >>"$R/registry.tsv"
}
sent() { grep -c "Seat $1@" "$SENDS"; }
gone c-501
out="$(reap 2026-10-03T04:00:00Z)"
has "the dry run prints the note" "PLAN tell c-002@tbox: Seat c-501@tbox died together with its window" "$out"
eq "...and sends none" 0 "$(sent c-501)"
touch "$T_TMP/send-fails"; out="$(reap 2026-10-03T04:01:00Z --apply)"; rm -f "$T_TMP/send-fails"
has "a note that was not sent says so" "WARN the note that c-501 died" "$out"
for i in 502 503 504 505 506 507 508; do gone "c-$i"; done
touch "$R/c-502/lifetime/done" "$R/c-503/lifetime/work-window-held"; P4="$(t_window 'tg: c-504 up' 'sleep 600')"
touch -d 2026-10-01T00:00:00Z "$R/c-505/lifetime/done"; rm -rf "${WT:?}/c-506"
sed -i '/^c-507\t/d' "$R/registry.tsv"; exec 7>"$R/c-508/lifetime/restart.lock"; flock 7
for m in 05 20 35; do reap "2026-10-03T04:$m:00Z" --apply >/dev/null; done
eq "one note over three ticks, the failed send repeated" 1 "$(sent c-501)"
has "...to the lease holder, with its slug, issue, work dir and unpushed commits" "Slug a-slug, issue SPL-1, work dir $WT/c-501, branch c-501-a-slug: 1 commit(s) of it are on NO remote" "$(grep -- '--to c-002@tbox .*Seat c-501@' "$SENDS")"
eq "none for a done, held, live, torn down, retired or restarting id" 0 "$(grep -cE 'Seat c-50[234678]@' "$SENDS")"
eq "a done older than the row is a former life's: told" 1 "$(sent c-505)"
exec 7>&-; gone c-501 20261003T044000Z; rm -f "$R/dispatch/lease"
reap 2026-10-03T04:50:00Z --apply >/dev/null
eq "started again and dead again: a new note" 2 "$(sent c-501)"
eq "...with no lease holder it goes to the orchestrator" 1 "$(grep -c -- '--to c-001.*Seat c-501@' "$SENDS")"
eq "a restart that ended without a session is told once its lock is free" 1 "$(sent c-508)"
tmux -S "$SPOOL_TMUX_SOCKET" kill-window -t "$P4"; echo "60 1" >"$T_TMP/proc/uptime"
reap 2026-10-03T05:00:00Z --apply >/dev/null; eq "the first tick after a boot tells nothing: the restore runs" 0 "$(sent c-504)"
echo "960 1" >"$T_TMP/proc/uptime"; reap 2026-10-03T05:15:00Z --apply >/dev/null; eq "...the next tick does" 1 "$(sent c-504)"
P4="$(t_window 'tg: c-504 up' 'sleep 600')"; reap 2026-10-03T05:30:00Z --apply >/dev/null; tmux -S "$SPOOL_TMUX_SOCKET" kill-window -t "$P4"
reap 2026-10-03T05:45:00Z --apply >/dev/null; eq "seen alive on the same row, then dead again: a new note" 2 "$(sent c-504)"

# --- usage ---------------------------------------------------------------------
SPOOL_ID_REAP_H=0 bash "$REAP" >/dev/null 2>&1; eq "SPOOL_ID_REAP_H=0 is refused (2)" 2 "$?"
bash "$REAP" --bogus >/dev/null 2>&1; eq "an unknown argument is refused (2)" 2 "$?"

t_done
