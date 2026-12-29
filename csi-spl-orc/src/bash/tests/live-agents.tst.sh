#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the list of every running agent on every box (SPL-9519; owner
#          HUM-10, t1 587aedf5, msgs ef587468 "How they can miss 17 on deb"
#          and 6769a975 "Codify this list creation"): do_spl_live_agents, the
#          order to all of them (do_spl_live_order) and the lane map's short
#          table, on three simulated boxes (pc here, sat and deb through the
#          hub stub), a fake /proc and a stubbed tmux. No real agent is
#          contacted: the sends and answers are stubs, the hub a file.
#   1. the default lane map never hides a LIVE row (SPL-9519, SPL-9838): 3 h
#      old rows are shown without --all, whether their box's window reading
#      names them, no longer names them, or is missing
#   2. the process reading: a vendor CLI by --name (claude), one behind a node
#      loader (qwen) or plain (codex) by its SPOOL_AGENT_ID; a shell child
#      with an id, a non-vendor process, a bad id are not agents; the BOX-0 tokens pn= /
#      px= / pw= and their absence when nothing was measured
#   2b. SPL-9721: the agents with no id: a claude named by --name in a window,
#      one named by its window, a windowless one named by its CLI, two of one
#      name; not listed: one with an id, one another vendor CLI started, one
#      whose environ cannot be read (an INFO line); null when tmux or /proc
#      was not read; the BOX-0 row carries noid= before live=. RED on master:
#      no such function, no noid=
#   2c. SPL-10141: a test's stand-in (a sleep or a shell named claude) is in
#      neither list, also when only its owner can read its exe; listed: a real
#      agent with another SPOOL_ROOT, one whose comm alone says sleep, one
#      whose exe or comm cannot be read
#   3. the list is the UNION of windows, processes and lane rows on every box:
#      a window with no lane row is listed, a lane row with no window is
#      listed and flagged, a process with no window is listed and flagged,
#      every row names the sources that saw it, its vendor, issue, priority
#      and paused state
#   4. a box that did not answer (no BOX-0 row, a row too old, a row at the
#      500-char cut, a row with no pn=) is named, INCOMPLETE, exit 2; the hub
#      down and a failed priority read are named too. CONTROL: every box
#      read, exit 0
#   5. the order's recipients equal the list (dry run, the default: nothing
#      sent); the filters box, vendor, below-priority and no-seats; a gone
#      lane row is listed, never sent
#   6. a send on an incomplete list is refused, nothing sent; LIVE_ORDER_PARTIAL=1
#      sends to what was read and still exits 2
#   7. the wake limit: never more than the cnf live_order_wake_max seats
#      unanswered at once, and LIVE_ORDER_WAKE_MAX cannot raise it; an agent
#      that does not answer is `sent, not answered`, exit 3
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
command -v yq >/dev/null || { echo "FAIL: yq is required"; exit 1; }
T=$(mktemp -d)
export LOGIN_STATE_DIR="$T/login-state"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/spool/dispatch" "$T/proc"
git init -q "$T/csi-spl" && git -C "$T/csi-spl" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m init
printf 'LEASE_FLEET=main\nLEASE_PRIORITY=pc,sat,deb\n' >"$T/spool/dispatch/lease.conf"

# The hub stub: a list prints $HUB_FILE (live and paused rows for --state
# live, as the hub's "open"); a write (--agent) is taken and ignored.
cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env bash
[ "${HUB_DOWN:-0}" = 1 ] && { echo "dial: connection refused" >&2; exit 1; }
case " $* " in *" --agent "*) echo '{"lanes":[]}'; exit 0 ;; esac
if [[ " $* " == *" --state live "* ]]; then jq -c '{lanes: [.lanes[] | select(.state == "live" or .state == "paused")]}' "$HUB_FILE"
else cat "$HUB_FILE"; fi
STUB
chmod +x "$T/bin/hub"
# tmux on pc: three agent windows and one that is no agent
printf '%s\n' '0 c-301 the lane' '0 q-302 qwen lane' '0 c-303 no row' '0 bash' '1 c-309 dead pane' >"$T/panes"
# /proc on pc: claude by --name, qwen behind node by its environ, a shell
# child that inherited an id, a non-vendor process, a vendor with a bad id
mkproc() { mkdir -p "$T/proc/$1"; printf '%s\0' "${@:3}" >"$T/proc/$1/cmdline"; printf '%s\0' "PATH=/bin" "$2" >"$T/proc/$1/environ"; }
mkproc 11 X=1 /opt/x/bin/claude --name c-301@pc --dangerously-skip-permissions
mkproc 12 SPOOL_AGENT_ID=q-302 node /usr/lib/node_modules/qwen
mkproc 13 SPOOL_AGENT_ID=c-301 bash -c true
mkproc 14 SPOOL_AGENT_ID=c-305 sleep 60
mkproc 15 SPOOL_AGENT_ID=nobody grok
mkproc 16 SPOOL_AGENT_ID=o-306 /opt/x/codex exec

row() {  # ID BOX STATE AGE [SCOPE] [ISSUE]
  jq -n -c --arg a "$1" --arg b "$2" --arg s "$3" --argjson age "$4" --arg sc "${5:-}" --arg i "${6:-}" \
    '{agent_id: $a, agent_box: $b, repo: "csi-spl", branch: "\($a)-b", scope: $sc, files: [], topic: "t-\($a)", issue_key: $i, state: $s, age_s: $age}'
}
hub() { jq -s -c '{lanes: .}' >"$T/hub.json"; }
SAT0="mem_kb=1 pn=3 px=c-104 pw=c-103 live=c-001,c-101,c-103"
base_rows() {
  row c-301 pc live 60 "" SPL-11
  row c-101 sat live 10800 "" SPL-12
  row c-102 sat live 10800 "" SPL-13
  row c-105 sat paused 300 "" SPL-14
  row c-201 deb live 100 "" SPL-15
  row c-202 deb live 10800 "" SPL-16
  row BOX-0 sat live 60 "$SAT0"
}
base_rows | hub
cat >"$T/fleet-lanes.json" <<'J'
{"lanes": [
  {"agent_id": "c-301", "agent_box": "pc", "priority": 1, "priority_source": "issue", "issues": [{"key": "SPL-11", "priority": 1}]},
  {"agent_id": "c-101", "agent_box": "sat", "priority": 4, "priority_source": "topic", "issues": []},
  {"agent_id": "c-105", "agent_box": "sat", "priority": 3, "priority_source": "default", "state": "paused", "issues": []}
]}
J
printf 'env:\n  box:\n    live_order_wake_max: 2\n' >"$T/cnf.yaml"

# on <action> [env...]: run an action as box pc
on() {
  local a="$1"; shift
  env PROJ_PATH="$T/csi-spl" SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" SPOOL_DESK_BOX=pc LANE_FLEET=main \
    LANE_REPO_DIRS="$T/csi-spl" LANE_HUB_CMD="$T/bin/hub" HUB_FILE="$T/hub.json" LANE_PANES_CMD="cat $T/panes" \
    LANE_PROC_ROOT="$T/proc" SPOOL_OWNER_HOP=0 LANE_CI_CMD="echo 0" SPOOL_VENDOR_CLIS_CMD=false LANE_HUB_BACKOFF=0 LANE_HUB_TRIES=1 \
    LIVE_AGENTS_LANES_FILE="$T/fleet-lanes.json" LIVE_ORDER_CNF="$T/cnf.yaml" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*" >&2; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-lane-map.func.sh"
    source "'"$PROJ_ROOT"'/src/bash/run/spl-live-agents.func.sh"
    source "'"$PROJ_ROOT"'/src/bash/run/spl-live-order.func.sh"
    '"$a"
}

# 1. the short lane map
out="$(on do_spl_lane_map 2>/dev/null)"
grep -qE '^c-101@sat +live' <<<"$out" && pass "a 3 h old live row its box's windows name is shown without --all (the deb case)" ||
  fail "the old live row c-101@sat is hidden: $out"
[[ "$out" == *c-102@sat* && "$out" == *c-202@deb* && "$out" != *hidden* ]] &&
  pass "so are an old live row its box no longer names and one on a box with no window reading, no footer" || fail "old live rows: $out"
all="$(on do_spl_lane_map LANE_ALL=1 2>/dev/null)"
[[ "$all" == *c-102@sat* && "$all" == *c-202@deb* && "$all" != *"rows hidden"* ]] && pass "--all still prints every row, no footer" || fail "--all: $all"

# 2. the process reading
p="$(on spl_lane_procs_here 2>/dev/null)"
[[ "$p" == '["c-301","o-306","q-302"]' ]] && pass "processes: claude by --name, qwen behind node and codex by SPOOL_AGENT_ID; the shell child, sleep and a vendor with a bad id are not agents" ||
  fail "procs: $p"
[[ "$(on spl_lane_procs_here LANE_PROC_ROOT= 2>/dev/null)" == null ]] && pass "a stubbed tmux with no LANE_PROC_ROOT reads no real process (null)" || fail "real /proc read under a stub"
s="$(on 'spl_lane_proc_scope "[\"c-001\",\"c-103\"]" "[\"c-001\",\"c-104\"]"')"
[[ "$s" == " pn=2 px=c-104 pw=c-103" ]] && pass "BOX-0 tokens: pn=2 px=<process, no window> pw=<window, no process>" || fail "tokens: '$s'"
[[ -z "$(on 'spl_lane_proc_scope "[\"c-001\"]" null')" && "$(on 'spl_lane_proc_scope "[\"c-001\"]" "[\"c-001\"]"')" == " pn=1" ]] &&
  pass "no process reading: no token; the same sets: pn= only" || fail "tokens null / same"

# 2b. the agents with no id (SPL-9721), on a /proc of their own
N="$T/proc-noid"
nproc_() { mkdir -p "$N/$1"; printf 'PPid:\t%s\n' "$2" >"$N/$1/status"; printf '%s\0' "$3" >"$N/$1/environ"; printf '%s\0' "${@:4}" >"$N/$1/cmdline"; }
nproc_ 50 1 X=1 bash; nproc_ 51 50 X=1 sudo -u agent claude; nproc_ 52 51 X=1 claude --name ad-hoc@pc
nproc_ 60 1 X=1 bash; nproc_ 61 60 X=1 node /x/bin/qwen
nproc_ 62 1 X=1 grok; nproc_ 63 1 X=1 grok
nproc_ 64 1 SPOOL_AGENT_ID=g-307 grok; nproc_ 65 64 X=1 claude -p x; nproc_ 66 1 X=1 claude --name c-301@pc
nproc_ 67 1 X=1 codex; : >"$N/67/environ"
printf '%s\n' '50 sudo' '60 my qwen@pc' '70 c-301@pc' >"$T/pane-pids"
noid() { on spl_lane_idless_here LANE_PROC_ROOT="$N" LANE_PANE_PIDS_CMD="cat $T/pane-pids" "$@"; }
n="$(noid 2>"$T/noid.err")"
[[ "$n" == '[{"name":"ad-hoc","vendor":"claude","window":true},{"name":"my-qwen","vendor":"qwen","window":true},{"name":"grok","vendor":"grok","window":false},{"name":"grok-2","vendor":"grok","window":false}]' ]] &&
  pass "2b agents with no id: by --name, by window, by CLI, a second of one name; one with an id and its child are not listed" || fail "2b: $n"
grep -q 'environment of codex (pid 67) cannot be read' "$T/noid.err" && pass "2b an unreadable environ is no proof of a missing id: left out, said so" || fail "2b unreadable: $(cat "$T/noid.err")"
# 2c the login check's probe (SPL-10042): its marker hides it, and only it
# ran PID SECONDS NAME: its stat file, for the uptime of 3660 s
ran() { { printf '%s (%s) S 1' "$1" "$3"; printf ' 0%.0s' {1..17}; echo " $(( (3660 - $2) * $(getconf CLK_TCK) )) 0"; } >"$N/$1/stat"; }
mark() { printf 'SPL_LOGIN_PROBE=1\0' >>"$N/$1/environ"; }
nproc_ 68 1 X=1 claude -p ok; nproc_ 69 1 SPOOL_AGENT_ID=c-308 claude; nproc_ 71 50 X=1 codex
before="$(noid 2>/dev/null)"; ids="$(on spl_lane_procs_here LANE_PROC_ROOT="$N" 2>/dev/null)"
mark 68; mark 69; mark 71; echo '3660.50 1.00' >"$N/uptime"; ran 68 3600 'claude'; after="$(noid 2>/dev/null)"
[[ "$(jq -c 'map(.name)' <<<"$before")" == '["ad-hoc","my-qwen","grok","grok-2","claude","sudo"]' && "$(jq -c 'map(.name)' <<<"$after")" == '["ad-hoc","my-qwen","grok","grok-2","sudo"]' ]] &&
  pass "2c the login probe (marker, no id, no window) is not listed; without the marker it is; one in a window still is" || fail "2c: $before / $after"
[[ "$ids" == *c-308* && "$(on spl_lane_procs_here LANE_PROC_ROOT="$N" 2>/dev/null)" == "$ids" ]] && pass "2c the marker with an agent id changes nothing" || fail "2c ids: $ids"
# 2c, the limit: the marker excuses the first 60 minutes, by a readable age only
base='["ad-hoc","my-qwen","grok","grok-2"'
is() { local got; got="$(noid 2>/dev/null | jq -c 'map(.name)')"; [[ "$got" == "$2" ]] && pass "2c $1" || fail "2c $1: $got"; }
rm -rf "$N/69" "$N/71"
is "a marked process of exactly 3600 s is not listed" "$base]"
ran 68 3601 claude; is "one of 3601 s is listed" "$base,\"claude\"]"
ran 68 3600 'a) S (b c'; is "a name with blanks and brackets, 3600 s: not listed" "$base]"
ran 68 3601 'a) S (b c'; is "the same name, 3601 s: listed" "$base,\"claude\"]"
rm "$N/68/stat"; is "no stat file: the age is unread, listed" "$base,\"claude\"]"
echo '68 (claude) S 1' >"$N/68/stat"; is "a stat file cut short: listed" "$base,\"claude\"]"
ran 68 10 claude; rm "$N/uptime"; is "no uptime file: listed" "$base,\"claude\"]"
echo x >"$N/uptime"; is "an uptime that is no number: listed" "$base,\"claude\"]"
echo '3660.50 1.00' >"$N/uptime"
nproc_ 71 50 X=1 codex; mark 71; ran 71 10 codex; is "a young marked one in a window is listed" "$base,\"sudo\"]"
nproc_ 69 1 SPOOL_AGENT_ID=c-308 claude; mark 69; ran 69 3601 claude
is "an old marked one with an agent id is no agent without one" "$base,\"sudo\"]"
[[ "$(on spl_lane_procs_here LANE_PROC_ROOT="$N" 2>/dev/null)" == *c-308* ]] && pass "2c it is counted by its id, as before" || fail "2c id"
# a marked one that ends while its age is read is not listed
ran 68 3601 claude
gone="$(on "_lane_proc_age() { rm -rf \"\$1/\$2\"; echo '- -'; }; spl_lane_idless_here" LANE_PROC_ROOT="$N" LANE_PANE_PIDS_CMD="cat $T/pane-pids" 2>/dev/null | jq -c 'map(.name)')"
[[ "$gone" == "$base,\"sudo\"]" && ! -d "$N/68" ]] && pass "2c one that ended meanwhile is not listed" || fail "2c ended: $gone"
rm -rf "$N/68" "$N/69" "$N/71" "$N/uptime"
[[ "$(noid LANE_PANE_PIDS_CMD=false 2>/dev/null)" == null && "$(noid LANE_PANE_PIDS_CMD= 2>/dev/null)" == null && "$(noid LANE_PROC_ROOT="$T/none" 2>/dev/null)" == null ]] &&
  pass "2b tmux or /proc not read: null, never 'none'" || fail "2b null"
printf '#!/usr/bin/env bash\n[[ " $* " != *" --agent "* ]] || printf "%%s\\n" "$@" >>%q\nexec %q "$@"\n' "$T/put" "$T/bin/hub" >"$T/bin/hub-put"; chmod +x "$T/bin/hub-put"
on do_spl_lane_map LANE_PROC_ROOT="$N" LANE_PANE_PIDS_CMD="cat $T/pane-pids" LANE_HUB_CMD="$T/bin/hub-put" >/dev/null 2>&1
grep -qE ' noid=claude:ad-hoc:w,qwen:my-qwen:w,grok:grok:n,grok:grok-2:n live=' "$T/put" && pass "2b the BOX-0 row carries noid= before live=" || fail "2b row: $(cat "$T/put" 2>/dev/null)"

# 2c. the stand-ins, on a /proc of their own: PID ENV COMM EXE ("-": unreadable)
S="$T/proc-standin"
sproc() { mkdir -p "$S/$1"; printf 'PPid:\t1\n' >"$S/$1/status"; printf '%s\0' "$2" >"$S/$1/environ"; printf '%s\0' claude 600 >"$S/$1/cmdline"
  [[ "$3" == - ]] || echo "$3" >"$S/$1/comm"; if [[ "$4" == - ]]; then : >"$S/$1/exe"; else ln -s "$4" "$S/$1/exe"; fi; }
C=/x/claude/versions/2.1.357
sproc 21 SPOOL_AGENT_ID=c-321 sleep /usr/bin/sleep; sproc 22 SPOOL_AGENT_ID=c-322 bash /usr/bin/bash; sproc 23 X=1 sleep /usr/bin/sleep
sproc 24 SPOOL_AGENT_ID=c-324 claude "$C"; printf 'SPOOL_ROOT=/tmp/other\0' >>"$S/24/environ"
sproc 25 SPOOL_AGENT_ID=c-325 sleep "$C"; sproc 26 SPOOL_AGENT_ID=c-326 sleep -; sproc 27 SPOOL_AGENT_ID=c-327 - /usr/bin/sleep; sproc 28 X=1 claude "$C"
sp() { on "$1" LANE_PROC_ROOT="$S" LANE_PANE_PIDS_CMD=true "${@:2}" 2>/dev/null; }
s="$(sp spl_lane_procs_here)"
[[ "$s" == '["c-324","c-325","c-326","c-327"]' ]] && pass "2c a sleep or a shell named claude is no agent; another SPOOL_ROOT, a comm alone, an unread exe or comm hide none" || fail "2c procs: $s"
s="$(sp spl_lane_idless_here)"
[[ "$s" == '[{"name":"claude","vendor":"claude","window":false}]' ]] && pass "2c the same for the agents with no id" || fail "2c idless: $s"
printf '#!/usr/bin/env bash\n[[ "$2" != readlink ]] || echo /usr/bin/sleep\n' >"$T/bin/hop"; chmod +x "$T/bin/hop"
s="$(sp spl_lane_procs_here SPOOL_OWNER_HOP=force SPOOL_OWNER_HOP_CMD="$T/bin/hop")"
[[ "$s" == '["c-324","c-325","c-327"]' ]] && pass "2c an exe only its owner can read is read through the owner" || fail "2c hop: $s"

# 3. the union
doc="$(on do_spl_live_agents LIVE_AGENTS_FORMAT=json 2>/dev/null)"; rc=$?
a() { jq -c --arg k "$1" '.agents[] | select(.agent == $k) | {seen, flag, vendor, issue, prio, issue_prio, paused}' <<<"$doc"; }
[[ "$(a c-301@pc)" == '{"seen":["windows","procs","lanes"],"flag":"","vendor":"claude","issue":"SPL-11","prio":1,"issue_prio":1,"paused":false}' ]] &&
  pass "c-301@pc: all three sources, vendor, issue, prio 1 and its issue's prio" || fail "c-301: $(a c-301@pc)"
[[ "$(a c-303@pc)" == '{"seen":["windows"],"flag":"windows only","vendor":"claude","issue":"","prio":null,"issue_prio":null,"paused":false}' ]] &&
  pass "a window with no lane row and no process is listed, flagged 'windows only'" || fail "c-303: $(a c-303@pc)"
[[ "$(jq -r '.agents[] | .agent' <<<"$doc" | grep -c -e '@pc$')" == 4 && "$doc" != *c-309* && "$doc" != *'"bash@'* && "$(a o-306@pc | jq -r .flag)" == "procs only" ]] &&
  pass "pc lists c-301, q-302, c-303 and o-306 (a process with no window, flagged): no dead pane, no window that is not an agent" || fail "pc rows: $(jq -c '[.agents[].agent]' <<<"$doc")"
[[ "$(a c-102@sat | jq -r .flag)" == "lanes only" && "$(a c-104@sat | jq -c .seen)" == '["procs"]' && "$(a c-103@sat | jq -c .seen)" == '["windows"]' ]] &&
  pass "sat: a lane row with no window is listed and flagged; a process with no window and a window with no process each listed, flagged" ||
  fail "sat: $(a c-102@sat) $(a c-104@sat) $(a c-103@sat)"
[[ "$(a c-101@sat | jq -c .seen)" == '["windows","procs","lanes"]' && "$(a c-101@sat | jq -r .prio)" == 4 ]] && pass "an old row with a window and a process is a full row, prio 4" || fail "c-101: $(a c-101@sat)"
[[ "$(a c-105@sat | jq -r .paused)" == true ]] && pass "a paused lane row is listed, paused" || fail "c-105: $(a c-105@sat)"

# 4. a box that did not answer
[[ $rc -eq 2 && "$(jq -r .complete <<<"$doc")" == false && "$(jq -r '.failed[]' <<<"$doc")" == *"deb: windows unread (no BOX-0 row"* ]] &&
  pass "deb has no BOX-0 row: named in failed, complete false, exit 2" || fail "deb unread (rc=$rc): $(jq -c .failed <<<"$doc")"
[[ "$(a c-201@deb | jq -r .flag)" == "lanes only (windows, procs of deb unread)" ]] && pass "deb's lane row is still listed, flagged with what was not read" || fail "c-201: $(a c-201@deb)"
tab="$(on do_spl_live_agents 2>/dev/null)"; rc=$?
[[ $rc -eq 2 && "$(tail -1 <<<"$tab")" == "INCOMPLETE: deb: windows unread"* && "$tab" == *"BOX deb: windows unread, procs unread"* ]] &&
  pass "the table: a BOX line per box, last line INCOMPLETE naming deb, exit 2" || fail "table (rc=$rc): $tab"
{ base_rows; row BOX-0 deb live 2000 "mem_kb=1 pn=0 live="; } | hub
out="$(on do_spl_live_agents LIVE_AGENTS_FORMAT=json 2>/dev/null)"; rc=$?
[[ $rc -eq 2 && "$(jq -r '.failed[0]' <<<"$out")" == *"deb: windows unread (its BOX-0 row is 2000 s old, limit 900 s: the box did not answer)"* ]] &&
  pass "a BOX-0 row 2000 s old: the box did not answer, exit 2" || fail "stale (rc=$rc): $(jq -c .failed <<<"$out")"
{ base_rows; row BOX-0 deb live 30 "mem_kb=1 live=c-201"; } | hub
out="$(on do_spl_live_agents LIVE_AGENTS_FORMAT=json 2>/dev/null)"; rc=$?
[[ $rc -eq 2 && "$(jq -c .failed <<<"$out")" == '["deb: procs unread (its BOX-0 row has no pn=: the box runs code from before SPL-9519)"]' ]] &&
  pass "a BOX-0 row with no pn=: the processes of deb are named unread, exit 2" || fail "no pn (rc=$rc): $(jq -c .failed <<<"$out")"
long="mem_kb=1 pn=1 $(printf 'x%.0s' {1..480}) live=c-201"
{ base_rows; row BOX-0 deb live 30 "$long"; } | hub
out="$(on do_spl_live_agents LIVE_AGENTS_FORMAT=json 2>/dev/null)"; rc=$?
[[ $rc -eq 2 && "$(jq -r '.failed | join("|")' <<<"$out")" == *"deb: windows cut"* ]] && pass "a BOX-0 row at the 500-char cut: windows cut, exit 2" || fail "cut (rc=$rc): $(jq -c .failed <<<"$out")"
out="$(on do_spl_live_agents LIVE_AGENTS_FORMAT=json HUB_DOWN=1 2>/dev/null)"; rc=$?
[[ $rc -eq 2 && "$(jq -r .hub <<<"$out")" == unreachable && "$(jq -r '.failed | join("|")' <<<"$out")" == *"hub: lanes unread"* ]] &&
  pass "the hub down: named, exit 2" || fail "hub down (rc=$rc): $(jq -c .failed <<<"$out")"
{ base_rows; row BOX-0 deb live 30 "mem_kb=1 pn=1 live=c-201"; } | hub
out="$(on do_spl_live_agents LIVE_AGENTS_FORMAT=json LIVE_AGENTS_LANES_FILE="$T/none.json" 2>/dev/null)"; rc=$?
[[ $rc -eq 2 && "$(jq -c .failed <<<"$out")" == "[\"priorities: no lane list in $T/none.json\"]" ]] && pass "a failed priority read: named, exit 2" || fail "prio (rc=$rc): $(jq -c .failed <<<"$out")"
DOC="$(on 'do_spl_live_agents --json' 2>/dev/null)"; rc=$?
[[ $rc -eq 0 && "$(jq -r .complete <<<"$DOC")" == true && "$(jq -c .failed <<<"$DOC")" == '[]' ]] &&
  pass "CONTROL: every box read (deb's BOX-0 fresh, with pn=), complete, exit 0 (--json)" || fail "complete (rc=$rc): $(jq -c .failed <<<"$DOC")"

# 5. the order's recipients are the list
out="$(on do_spl_live_order LIVE_ORDER_BODY=pause LIVE_ORDER_SEND_CMD="$T/bin/never" 2>/dev/null)"; rc=$?
[[ $rc -eq 0 && "$(awk '{print $1}' <<<"$out" | grep '@' | sort)" == "$(jq -r '.agents[].agent' <<<"$DOC" | sort)" ]] &&
  pass "dry run: the recipients are exactly the do_spl_live_agents list ($(jq '.agents | length' <<<"$DOC") agents)" || fail "recipients (rc=$rc): $out"
[[ "$out" == *"c-102@sat would not send: gone"* && "$out" == *"c-201@deb would send"* && ! -e "$T/sent" ]] &&
  pass "a gone lane row is listed but would not be sent; nothing was sent (DRY_RUN is the default)" || fail "gone/dry: $out"
r() { on do_spl_live_order LIVE_ORDER_BODY=pause "$@" 2>/dev/null | awk '{print $1}' | grep '@' | sort | paste -sd' '; }
[[ "$(r LIVE_ORDER_BOX=deb)" == "c-201@deb c-202@deb" ]] && pass "filter box: deb only" || fail "box: $(r LIVE_ORDER_BOX=deb)"
[[ "$(r LIVE_ORDER_VENDOR=qwen,codex)" == "o-306@pc q-302@pc" ]] && pass "filter vendor: qwen and codex only" || fail "vendor: $(r LIVE_ORDER_VENDOR=qwen,codex)"
[[ "$(r LIVE_ORDER_BELOW_PRIO=2)" == "c-101@sat c-105@sat" ]] && pass "filter below priority 2: prio 4 and 3, not prio 1, not those with no priority" || fail "prio: $(r LIVE_ORDER_BELOW_PRIO=2)"
[[ "$(r LIVE_ORDER_SEATS=0)" != *c-001@sat* && "$(r)" == *c-001@sat* ]] && pass "LIVE_ORDER_SEATS=0 drops the role seat c-001@sat" || fail "seats: $(r LIVE_ORDER_SEATS=0)"

# 6 + 7. sending: refused on an incomplete list; the wake limit
cat >"$T/bin/send" <<'S'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do [ "$1" = --to ] && echo "send $2" >>"$LOG"; shift; done
S
cat >"$T/bin/answered" <<'S'
#!/usr/bin/env bash
echo "check $1" >>"$LOG"
[[ " ${NO_ANSWER:-} " == *" $1 "* ]] && exit 1
echo "answer $1" >>"$LOG"
S
chmod +x "$T/bin/send" "$T/bin/answered"
SEND=(LIVE_ORDER_SEND_CMD="$T/bin/send" LIVE_ORDER_ANSWERED_CMD="$T/bin/answered" LIVE_ORDER_ANSWER_S=0 LIVE_ORDER_TASK=t-order LIVE_ORDER_FROM=c-002 LIVE_ORDER_BODY=pause DRY_RUN=0)
base_rows | hub
out="$(on do_spl_live_order "${SEND[@]}" LOG="$T/log1" 2>&1)"; rc=$?
[[ $rc -eq 1 && ! -e "$T/log1" && "$out" == *"refused: an order to all agents on an incomplete list"* && "$out" == *"deb: windows unread"* ]] &&
  pass "DRY_RUN=0 on an incomplete list: refused, the missing box named, nothing sent" || fail "incomplete send (rc=$rc): $out"
out="$(on do_spl_live_order "${SEND[@]}" LOG="$T/log2" LIVE_ORDER_PARTIAL=1 2>/dev/null)"; rc=$?
[[ $rc -eq 2 && "$(grep -c '^send ' "$T/log2")" == "$(jq '[.agents[] | select(.agent != "c-102@sat" and .agent != "c-105@sat")] | length' <<<"$DOC")" ]] &&
  pass "LIVE_ORDER_PARTIAL=1: sent to every agent read but the two gone ones (c-102, and c-105 paused with no window), still exit 2" || fail "partial (rc=$rc): $out"
{ base_rows; row BOX-0 deb live 30 "mem_kb=1 pn=1 live=c-201"; } | hub
# the most sends in a row with no answer read between them: one wave
maxrun() { awk '$1 == "send" {r++; if (r > m) m = r; next} {r = 0} END {print m + 0}' "$1"; }
# the most seats sent and not yet answered at any point
peak() { awk '$1 == "send" {s++} $1 == "answer" {a[$2] = 1} {n = 0; for (k in a) n++; if (s - n > m) m = s - n} END {print m + 0}' "$1"; }
out="$(on do_spl_live_order "${SEND[@]}" LOG="$T/log3" LIVE_ORDER_WAKE_MAX=10 NO_ANSWER=c-101@sat 2>/dev/null)"; rc=$?
n="$(grep -c '^send ' "$T/log3")"
[[ "$(maxrun "$T/log3")" == 2 && "$(head -2 "$T/log3" | grep -c '^send ')" == 2 && "$(sed -n 3p "$T/log3")" == check* && "$n" -ge 5 ]] &&
  pass "waves of at most 2 (cnf), LIVE_ORDER_WAKE_MAX=10 does not raise it: the third send waits for the first wave's answers ($n sends)" ||
  fail "wake limit: $(paste -sd' ' "$T/log3")"
[[ $rc -eq 3 && "$out" == *"c-101@sat sent, not answered in 0 s"* && "$out" == *"c-301@pc sent, answered"* && "$out" == *"c-102@sat not sent: gone"* ]] &&
  pass "one line per agent: sent+answered, sent+not answered (exit 3), not sent: gone" || fail "per agent (rc=$rc): $out"
out="$(on do_spl_live_order "${SEND[@]}" LOG="$T/log4" LIVE_ORDER_WAKE_MAX=1 2>/dev/null)"; rc=$?
[[ $rc -eq 0 && "$(peak "$T/log4")" == 1 && "$(maxrun "$T/log4")" == 1 ]] && pass "LIVE_ORDER_WAKE_MAX=1 lowers the wave to one seat; all answered, exit 0" || fail "wake 1 (rc=$rc): $(paste -sd' ' "$T/log4")"
printf 'env:\n  box: {}\n' >"$T/cnf0.yaml"
out="$(on do_spl_live_order "${SEND[@]}" LOG="$T/log5" LIVE_ORDER_CNF="$T/cnf0.yaml" 2>&1)"; rc=$?
[[ $rc -eq 1 && ! -e "$T/log5" && "$out" == *"live_order_wake_max must be a whole number"* ]] && pass "no cnf wake limit: refused, nothing sent" || fail "no cnf (rc=$rc): $out"
[[ "$(yq -r '.env.box.live_order_wake_max' "$PROJ_ROOT/../csi-spl-cnf/csi-spl/all.env.yaml")" =~ ^[1-9][0-9]*$ ]] &&
  pass "the repo cnf sets env.box.live_order_wake_max" || fail "repo cnf has no live_order_wake_max"

echo "---"
if (( fails )); then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "OK: all live-agents checks passed"
