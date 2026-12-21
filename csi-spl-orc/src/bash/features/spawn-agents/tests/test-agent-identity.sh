#!/usr/bin/env bash
# test-agent-identity.sh — the identity map, step (a): record + check.
#
# A fake /proc (AI_PROC_ROOT) holds the agent processes and the tmux pane
# shells above them; AI_PANES_FILE stands in for tmux. Nothing live is read.
# The actions run through their run/*.func.sh, as ./run -a would.
#
#   1. facts come from the PROCESS: the id from SPOOL_AGENT_ID, the session
#      from its sessions/<pid>.json (beating a stale --resume), its cwd, and
#      the pane whose process tree holds it - a window NAMED for another
#      agent changes none of it
#   2. record: the dry run plans and writes nothing; DRY_RUN=0 writes one
#      record per agent and index.json; a second run changes nothing (same
#      updated_at, same hash) - idempotent
#   3. the hash changes exactly when a record changes: a process gone ->
#      alive:false and a new hash; the same facts again -> the same hash
#   4. an id two live processes carry is a CONFLICT, never recorded; a
#      process with no id in its environment is skipped with the reason;
#      adopt records the one pid a rotation names (spec 060 FR-006)
#   5. check: consistent -> exit 0; two windows whose names are swapped ->
#      exit 1 naming both; a record that says alive with no process ->
#      drift; a record edited by hand -> the index hash drifts
#   6. ai_alive: the pid for the live agent; no once the pid is reused
#      (another start time), is not the agent's CLI (a shell with the env id),
#      or carries another id
#   7. a process of another spool root, or a test's (SPOOL_TEST=1) under a
#      writer outside a test, is never recorded; under SPOOL_TEST=1 a write to
#      the live root's map is refused with exit 96 (control: a temp root writes)
#   8. a mistral seat whose vibe renamed itself "Vibe CLI" is recorded as
#      mistral, and adopt + pane-of route a restarted one to its new pane
#      (drill 6); controls: a shell or another id is never adopted
#   9. the model (spec 184 row I1): grok's short -m and a vibe's process env
#      VIBE_ACTIVE_MODEL are recorded as its model; --model still wins; a vibe
#      with no env and a claude's -m record none
#  10. SPL-7931: a retired id's own process, still running, is never recorded
#      again by record or reconcile (c-018: retired 01:37Z, written back
#      alive=true at 01:38Z for the boot restore to start again); a NEW
#      process carrying the same id (another start time) is recorded as ever
#  11. SPL-8882: retire stamps retired_at; a helper of the retired seat that
#      carries its id, started before the retire and outlived its parent (a
#      new pid, now the outermost agent process) is never recorded again by
#      record or reconcile; a seat started on the id after the retire is
#      recorded as ever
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
sess() { printf '{"pid":%s,"sessionId":"%s","cwd":"%s","procStart":"%s"}\n' "$1" "$2" "$3" "$4" > "$H/.claude/sessions/$1.json"; }
act() {  # ACTION [ENV=VAL...] — through the run action, as ./run -a would
  local a="$1"; shift
  env PROJ_PATH="$T_REPO/csi-spl-orc" "$@" bash -c '
    set -uo pipefail; do_log() { echo "$*"; }
    for f in "$PROJ_PATH"/src/bash/run/spl-agent-identity-*.func.sh; do source "$f"; done
    "$0"' "$a"
}
rec() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get(sys.argv[2]))' "$MAP/$1.json" "$2" 2>/dev/null; }

# Two lanes, each a pane shell (pid x0) with a claude under a wrapper (x1 -> x2).
# CLE-1's claude was launched with a stale --resume; its sessions json is the truth.
proc 100 1 500 /bin/bash "$T_TMP" ""
proc 101 100 501 /bin/bash "$W/CLE-1" ""
proc 102 101 502 /usr/bin/claude "$W/CLE-1" CLE-1 --resume stale-sid --dangerously-skip-permissions --model opus-x
sess 102 s-1 "$W/CLE-1" 502
proc 200 1 600 /bin/bash "$T_TMP" ""
proc 202 200 602 /usr/bin/claude "$W/CLE-2" CLE-2 --session-id s-2
printf 't\t@1\t%%1\t100\tbx: CLE-1 > lane one\nt\t@2\t%%2\t200\tbx: CLE-2\nt\t@3\t%%3\t300\tnotes\n' > "$AI_PANES_FILE"

# --- 1 --------------------------------------------------------------------------
f="$(ai_panes | ai_py facts)"
f1="$(printf '%s\n' "$f" | grep '"CLE-1"')"
has "1. CLE-1's session is its sessions json, not the stale --resume" '"session_id": "s-1"' "$f1"
has "1. ... its pane is the one whose tree holds it (two levels up)" '"pane_id": "%1"' "$f1"
has "1. ... model from its argv" '"model": "opus-x"' "$f1"
has "1. ... the skip flag reads as bypassPermissions, the fleet's only mode" '"permission_mode": "bypassPermissions"' "$f1"
eq "1. no fact carries any other permission mode (owner rule 2026-10-06)" "" "$(printf '%s\n' "$f" | grep -oE '"permission_mode": "[^"]*"' | grep -v '"bypassPermissions"')"
has "1. CLE-2: --session-id when there is no sessions json" '"session_id": "s-2"' "$(printf '%s\n' "$f" | grep '"CLE-2"')"
eq "1. one fact per agent process, the wrapper and pane shells are not agents" 2 "$(printf '%s\n' "$f" | grep -c .)"

# --- 2 --------------------------------------------------------------------------
out="$(act do_spl_agent_identity_record)"
has "2. dry run plans CLE-1" "PLAN CLE-1" "$out"
check "2. ... and writes nothing" test ! -e "$MAP"
out="$(act do_spl_agent_identity_record DRY_RUN=0)"
has "2. DRY_RUN=0 writes CLE-1" "WRITE CLE-1" "$out"
eq "2. two records + the index" "CLE-1.json CLE-2.json index.json" "$(ls "$MAP" | tr '\n' ' ' | sed 's/ $//')"
eq "2. the record carries the process's facts" "s-1|%1|@1|True|lane one" "$(rec CLE-1 session_id)|$(rec CLE-1 pane_id)|$(rec CLE-1 window_id)|$(rec CLE-1 alive)|$(rec CLE-1 title)"
h1="$(ai_hash)"; u1="$(rec CLE-1 updated_at)"
eq "2. index.json holds that hash" "$h1" "$(python3 -c 'import json; print(json.load(open("'"$MAP"'/index.json"))["hash"])')"
sleep 1.1
out="$(act do_spl_agent_identity_record DRY_RUN=0)"
has "2. a second run changes nothing" "0 change(s)" "$out"
eq "2. ... updated_at untouched" "$u1" "$(rec CLE-1 updated_at)"
eq "2. ... hash untouched" "$h1" "$(ai_hash)"

# --- 3 --------------------------------------------------------------------------
mv "$P/202" "$T_TMP/202.gone"
act do_spl_agent_identity_record DRY_RUN=0 >/dev/null
eq "3. CLE-2's process gone -> alive False, session kept" "False|s-2" "$(rec CLE-2 alive)|$(rec CLE-2 session_id)"
h2="$(ai_hash)"
check "3. ... and the hash changed" test "$h1" != "$h2"
act do_spl_agent_identity_record DRY_RUN=0 >/dev/null
eq "3. the same facts again -> the same hash" "$h2" "$(ai_hash)"
mv "$T_TMP/202.gone" "$P/202"
act do_spl_agent_identity_record DRY_RUN=0 >/dev/null
eq "3. back alive -> the first hash again (content, not time)" "$h1" "$(ai_hash)"

# --- 4 --------------------------------------------------------------------------
proc 400 1 700 /bin/bash "$T_TMP" ""
proc 402 400 702 /usr/bin/claude "$W/CLE-1b" CLE-1 --session-id s-impostor
proc 502 1 802 /usr/bin/claude "$W/x" "" --session-id s-anon
out="$(act do_spl_agent_identity_record)"
has "4. an id two live processes carry is a conflict" "CONFLICT CLE-1: carried by 2 live processes (pids 102 402)" "$out"
hasnt "4. ... and is not planned" "PLAN CLE-1" "$out"
has "4. a process with no agent id is skipped, with the reason" "SKIP pid 502 (claude): its environment carries no agent id" "$out"
# adopt (spec 060 FR-006): the rotation names which of the two is the agent now
cp "$AI_PANES_FILE" "$T_TMP/panes.keep"; printf 't\t@4\t%%4\t400\tCLE-1-0405Z-retiring\n' >> "$AI_PANES_FILE"
out="$(ai_adopt CLE-1 402)"
has "4. adopt records the named pid despite the conflict" "adopt: CLE-1 -> pid 402 pane %4" "$out"
eq "4. ... so the map routes CLE-1 to its pane" "%4" "$(ai_pane_of CLE-1 "$(cut -f3 "$AI_PANES_FILE")")"
out="$(act do_spl_agent_identity_record DRY_RUN=0)"
eq "4. ... and a record pass during the overlap keeps it" "402" "$(rec CLE-1 pid)"
has "4. adopt refuses a pid that does not carry the id" "is not a live agent carrying CLE-1" "$(ai_adopt CLE-1 502)"
out="$(ai_adopt CLE-1 102)"; eq "4. adopt back: the old pid again" "%1" "$(ai_pane_of CLE-1 "$(cut -f3 "$AI_PANES_FILE")")"
cp "$T_TMP/panes.keep" "$AI_PANES_FILE"
rm -rf "$P/400" "$P/402" "$P/502"

# --- 5 --------------------------------------------------------------------------
out="$(act do_spl_agent_identity_check)"; rc=$?
eq "5. consistent map -> exit 0" 0 "$rc"
has "5. ... 0 drifts" "2 agent(s), 0 drift(s)" "$out"
printf 't\t@1\t%%1\t100\tbx: CLE-2 > lane one\nt\t@2\t%%2\t200\tbx: CLE-1\n' > "$AI_PANES_FILE"
out="$(act do_spl_agent_identity_check)"; rc=$?
eq "5. two windows with swapped names -> exit 1" 1 "$rc"
has "5. ... CLE-1's window is named CLE-2" "window named CLE-2" "$(printf '%s\n' "$out" | grep '^CLE-1 ')"
has "5. ... CLE-2's window is named CLE-1" "window named CLE-1" "$(printf '%s\n' "$out" | grep '^CLE-2 ')"
printf 't\t@1\t%%1\t100\tbx: CLE-1 > lane one\nt\t@2\t%%2\t200\tbx: CLE-2\n' > "$AI_PANES_FILE"
mv "$P/202" "$T_TMP/202.gone"
out="$(act do_spl_agent_identity_check)"; rc=$?
eq "5. a record that says alive, no process -> exit 1" 1 "$rc"
has "5. ... says so" "map says alive, no live process" "$out"
mv "$T_TMP/202.gone" "$P/202"
python3 - "$MAP/CLE-2.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["title"] = "edited by hand"; json.dump(d, open(sys.argv[1], "w"))
PY
out="$(act do_spl_agent_identity_check)"; rc=$?
eq "5. a record edited outside record -> exit 1" 1 "$rc"
has "5. ... the index hash drifts" "index.json hash" "$out"

# --- 6 --------------------------------------------------------------------------
act do_spl_agent_identity_record DRY_RUN=0 >/dev/null
eq "6. ai_alive CLE-1: the live agent, its pid printed" 102 "$(ai_alive CLE-1)"
cp "$P/102/cmdline" "$T_TMP/102.argv"; printf '/bin/bash\0' > "$P/102/cmdline"
if ai_alive CLE-1 >/dev/null; then nok "6. ai_alive CLE-1: no, when the pid is a shell carrying the id"; else ok "6. ai_alive CLE-1: no, when the pid is a shell carrying the id"; fi
cp "$T_TMP/102.argv" "$P/102/cmdline"
sed -i 's/ 502 0$/ 999 0/' "$P/102/stat"
if ai_alive CLE-1 >/dev/null; then nok "6. ai_alive CLE-1: no, once the pid is reused (another start time)"; else ok "6. ai_alive CLE-1: no, once the pid is reused (another start time)"; fi
sed -i 's/ 999 0$/ 502 0/' "$P/102/stat"
printf 'SPOOL_AGENT_ID=CLE-9\0' > "$P/102/environ"
if ai_alive CLE-1 >/dev/null; then nok "6. ai_alive CLE-1: no, when the pid carries another id"; else ok "6. ai_alive CLE-1: no, when the pid carries another id"; fi
if ai_alive CLE-404 >/dev/null; then nok "6. ai_alive of an unknown id is no"; else ok "6. ai_alive of an unknown id is no"; fi

# --- 7 --------------------------------------------------------------------------
# The box's per-minute record walks ALL of /proc: on sat it filed the CI
# runner's fake agents (CLE-10..72, a test's SPOOL_ROOT) into the live map.
penv() { local pid="$1"; shift; printf '%s\0' "$@" > "$P/$pid/environ"; }
proc 700 1 700 /usr/bin/claude "$W/CLE-72" CLE-72; penv 700 SPOOL_AGENT_ID=CLE-72 "SPOOL_ROOT=$T_TMP/other/spool"
proc 710 1 710 /usr/bin/claude "$W/CLE-71" CLE-71; penv 710 SPOOL_AGENT_ID=CLE-71 SPOOL_TEST=1
proc 720 1 720 /usr/bin/claude "$W/CLE-73" CLE-73; penv 720 SPOOL_AGENT_ID=CLE-73 "SPOOL_ROOT=$SPOOL_ROOT/"
out="$(ai_record)"
has "7. a process of another spool root is skipped, with the reason" "CLE-72 belongs to spool root $T_TMP/other/spool" "$out"
hasnt "7. ... and not recorded" "PLAN CLE-72" "$out"
has "7. a process of THIS root (spelled with a trailing /) is recorded" "PLAN CLE-73" "$out"
has "7. a test's process is recorded by a writer under SPOOL_TEST" "PLAN CLE-71" "$out"
out="$(env -u SPOOL_TEST bash -c '. "$1/lib/agent-identity.inc.sh"; ai_record' _ "$T_FEAT")"
has "7. ... and skipped by one outside a test (the live box's cron)" "CLE-71 is a test's process (SPOOL_TEST=1)" "$out"
hasnt "7. ... not recorded there" "PLAN CLE-71" "$out"
rm -rf "$P/700" "$P/710" "$P/720"

# The guard: under SPOOL_TEST=1 a write to the live root's map is refused
# (exit 96, nothing written); SPOOL_LIVE_ROOT aims it at a scratch "live" root.
LIVE="$T_TMP/live"
out="$(SPOOL_LIVE_ROOT="$LIVE" SPOOL_ROOT="$LIVE" bash -c '. "$1/lib/agent-identity.inc.sh"; ai_record --apply' _ "$T_FEAT" 2>&1)"; rc=$?
eq "7. SPOOL_TEST=1: record --apply on the live root -> exit 96" 96 "$rc"
has "7. ... REFUSED, named" "REFUSED: SPOOL_TEST=1" "$out"
check "7. ... and nothing written there" test ! -e "$LIVE/agents"
SPOOL_LIVE_ROOT="$LIVE" SPOOL_ROOT="$LIVE/" python3 "$AI_PY" --dir "$LIVE/agents/" set-title CLE-1 x >/dev/null 2>&1; rc=$?
eq "7. ... set-title too, however the root is spelled" 96 "$rc"
out="$(SPOOL_LIVE_ROOT="$LIVE" SPOOL_ROOT="$LIVE" bash -c '. "$1/lib/agent-identity.inc.sh"; ai_record' _ "$T_FEAT" 2>&1)"; rc=$?
eq "7. ... a dry run (no write) still runs" 0 "$rc"
out="$(SPOOL_LIVE_ROOT="$LIVE" SPOOL_ROOT="$T_TMP/ctl" bash -c '. "$1/lib/agent-identity.inc.sh"; ai_record --apply' _ "$T_FEAT" 2>&1)"; rc=$?
eq "7. control: the same write to a temp root -> exit 0" 0 "$rc"
check "7. ... and it wrote the records" test -s "$T_TMP/ctl/agents/CLE-2.json"

# --- 8 --------------------------------------------------------------------------
# Drill 6 (sat, 2026-10-09): every restart of an m- seat failed with "the
# identity map routes m-617 to 'nothing'". vibe renames itself "Vibe CLI" with
# setproctitle (cmdline padded with NULs, comm too), so the map never knew it
# was mistral: no record, adopt refused the new pid, pane-of gave nothing.
vibe() {  # PID PPID START CWD ID: a vibe after its setproctitle
  proc "$1" "$2" "$3" "Vibe CLI" "$4" "$5" "" ""
  printf 'Vibe CLI\n' > "$P/$1/comm"
}
proc 800 1 800 /bin/bash "$T_TMP" ""
vibe 802 800 802 "$W/m-617" m-617
printf 't\t@8\t%%8\t800\tbx: m-617 mistral seat\n' >> "$AI_PANES_FILE"
out="$(ai_record --apply)"
has "8. a 'Vibe CLI' process carrying m-617 is recorded" "WRITE m-617" "$out"
eq "8. ... as kind mistral, in its pane" "mistral|%8" "$(rec m-617 kind)|$(rec m-617 pane_id)"
eq "8. ... ai_alive (python) proves it" 802 "$(ai_alive m-617)"
eq "8. ... ai_pane_of (bash) routes to it" "%8" "$(ai_pane_of m-617 "$(cut -f3 "$AI_PANES_FILE")")"
# the restart: a fresh vibe in a new pane while the old one still runs
proc 900 1 900 /bin/bash "$T_TMP" ""
vibe 902 900 902 "$W/m-617" m-617
printf 't\t@9\t%%9\t900\tbx: m-617 mistral seat\n' >> "$AI_PANES_FILE"
out="$(ai_adopt m-617 902)"
has "8. adopt takes the restarted vibe's pid" "adopt: m-617 -> pid 902 pane %9" "$out"
eq "8. ... so pane-of routes m-617 to the new pane (drill 6's 'nothing')" "%9" "$(ai_pane_of m-617 "$(cut -f3 "$AI_PANES_FILE")")"
# controls: a shell carrying the id, and a 'Vibe CLI' carrying another id
proc 910 900 910 /bin/bash "$W/m-617" m-617
has "8. control: adopt refuses a shell that merely carries m-617" "is not a live agent carrying m-617" "$(ai_adopt m-617 910)"
vibe 920 900 920 "$W/m-629" m-629
has "8. control: adopt refuses a vibe carrying another id" "is not a live agent carrying m-617" "$(ai_adopt m-617 920)"
eq "8. ... and the map still routes m-617 to %9" "%9" "$(ai_pane_of m-617 "$(cut -f3 "$AI_PANES_FILE")")"
printf 'SPOOL_AGENT_ID=m-629\0' > "$P/902/environ"
if ai_pane_of m-617 "$(cut -f3 "$AI_PANES_FILE")" >/dev/null; then nok "8. control: no pane once the vibe carries another id"; else ok "8. control: no pane once the vibe carries another id"; fi
rm -rf "$P/800" "$P/802" "$P/900" "$P/902" "$P/910" "$P/920"

# --- 9 --------------------------------------------------------------------------
# Spec 184 3.5: the map read only the long --model, so `grok -m grok-4.6` and a
# vibe started with VIBE_ACTIVE_MODEL (vibe has no model flag) read as null.
proc 950 1 950 /usr/bin/grok "$W/g-950" g-950 -m grok-4.6
proc 951 1 951 /usr/bin/grok "$W/g-951" g-951 --model grok-long -m grok-short
vibe 952 1 952 "$W/m-952" m-952; penv 952 SPOOL_AGENT_ID=m-952 VIBE_ACTIVE_MODEL=devstral-x
vibe 953 1 953 "$W/m-953" m-953
proc 954 1 954 /usr/bin/claude "$W/c-954" c-954 -m not-a-claude-flag
f="$(ai_panes | ai_py facts)"
has "9. grok -m grok-4.6 records its model" '"model": "grok-4.6"' "$(printf '%s\n' "$f" | grep '"g-950"')"
has "9. grok: --model wins over -m" '"model": "grok-long"' "$(printf '%s\n' "$f" | grep '"g-951"')"
has "9. a vibe pid with VIBE_ACTIVE_MODEL records its model" '"model": "devstral-x"' "$(printf '%s\n' "$f" | grep '"m-952"')"
has "9. control: a vibe with no env records none" '"model": null' "$(printf '%s\n' "$f" | grep '"m-953"')"
has "9. control: a claude's -m is not read" '"model": null' "$(printf '%s\n' "$f" | grep '"c-954"')"
rm -rf "$P/950" "$P/951" "$P/952" "$P/953" "$P/954"


# --- 10 -------------------------------------------------------------------------
proc 960 1 960 /usr/bin/claude "$W/c-960" c-960 --session-id s-960
act do_spl_agent_identity_record DRY_RUN=0 >/dev/null
eq "10. c-960 is recorded alive" "True" "$(rec c-960 alive)"
ai_py retire c-960 20261217T0137Z >/dev/null </dev/null
check "10. retire moves its record aside" test ! -e "$MAP/c-960.json"
out="$(act do_spl_agent_identity_record DRY_RUN=0)"
has "10. record skips the retired id's old process, with the reason" "SKIP pid 960 (claude): c-960 is retired; this is its old process" "$out"
check "10. ... and writes no record of it" test ! -e "$MAP/c-960.json"
ai_reconcile --apply >/dev/null 2>&1
check "10. reconcile writes none either" test ! -e "$MAP/c-960.json"
proc 960 1 961 /usr/bin/claude "$W/c-960" c-960 --session-id s-960b
act do_spl_agent_identity_record DRY_RUN=0 >/dev/null
eq "10. a new process on that id (another start) is recorded alive" "True|961" "$(rec c-960 alive)|$(rec c-960 proc_start)"
rm -rf "$P/960"

# --- 11 -------------------------------------------------------------------------
# A fake boot time one hour back, so start ticks map to wall clock.
hz="$(getconf CLK_TCK)"; printf 'btime %s\n' "$(( $(date +%s) - 3600 ))" > "$P/stat"
proc 970 1 $(( 60 * hz )) /usr/bin/claude "$W/c-970" c-970 --session-id s-970
proc 971 970 $(( 61 * hz )) /usr/bin/claude "$W/c-970" c-970 --session-id s-970
act do_spl_agent_identity_record DRY_RUN=0 >/dev/null
eq "11. c-970 is recorded alive on its outer pid" "True|970" "$(rec c-970 alive)|$(rec c-970 pid)"
ai_py retire c-970 20261221T0100Z >/dev/null </dev/null
has "11. retire stamps retired_at on the moved record" '"retired_at": "20' "$(cat "$MAP"/retired/c-970.*.json)"
rm -rf "$P/970"   # the outer CLI is gone; its helper (same id) lives on
out="$(act do_spl_agent_identity_record DRY_RUN=0)"
has "11. record skips the surviving helper (another pid), with the reason" "SKIP pid 971 (claude): c-970 is retired; this is its old process" "$out"
check "11. ... and writes no record of it" test ! -e "$MAP/c-970.json"
ai_reconcile --apply >/dev/null 2>&1
check "11. reconcile writes none either" test ! -e "$MAP/c-970.json"
rm -rf "$P/971"
proc 972 1 $(( 3700 * hz )) /usr/bin/claude "$W/c-970" c-970 --session-id s-970c
act do_spl_agent_identity_record DRY_RUN=0 >/dev/null
eq "11. control: a seat started on the id after the retire is recorded alive" "True|972" "$(rec c-970 alive)|$(rec c-970 pid)"
rm -rf "$P/972" "$P/stat"

t_done
