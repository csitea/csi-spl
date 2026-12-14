#!/usr/bin/env bash
# Pre-numbered agent seats (SPL-7593, spec 061 section 8): SPAWN_ID_FIXED or a
# brief's `Agent-Id:` line starts THAT id; it is refused while live on any
# box, or retired here lately (unless reuse); a dead one's spool dir is reused
# only on reuse; a hand-<box>- pin (SPAWN_BOX) carries it; a respawn
# (SPAWN_REUSE_ID=1) keeps it; auto-numbering never hands a fixed id out.
#
# Against a throwaway SPOOL_ROOT, a private tmux server, a stub fleet map
# (SPAWN_PLACE_MAP_CMD) and dry runs, so nothing real is claimed or started.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
t_tmux
SW="$T_SCRIPTS/spawn-window.sh"
NAI="$T_SCRIPTS/next-agent-id.sh"
export SPAWN_BOX_PICK=0 SPOOL_BIN=/opt/x/spool SPOOL_FIXED_ID_CNF="$T_TMP/no-cnf.yaml"
export SPOOL_NOW=2026-12-09T12:00:00Z

# The lane map: a stub orc for the launcher's own lane-map calls, and the
# fleet map spawn-window reads, from a file each case writes.
ORC="$T_TMP/orc"; mkdir -p "$ORC"
printf '#!/usr/bin/env bash\nexit 0\n' > "$ORC/run"; chmod +x "$ORC/run"
export LANE_MAP_ORC="$ORC"
MAP="$T_TMP/map.json"
export SPAWN_PLACE_MAP_CMD="cat $MAP"
map() {  # HUB LANES_JSON LOAD_JSON
  printf '{"fleet":"main","hub":"%s","lanes":%s,"load":%s}\n' "$1" "$2" "$3" > "$MAP"
}
map ok '[]' '[{"box":"box-a","busy_ids":["c-049"],"seat_ids":["c-001"]},{"box":"box-b","busy_ids":[],"seat_ids":[]}]'

git init -q --bare "$T_TMP/origin.git"
git init -q -b master "$T_TMP/repo"
git -C "$T_TMP/repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
git -C "$T_TMP/repo" remote add origin "$T_TMP/origin.git"
git -C "$T_TMP/repo" push -q origin master 2>/dev/null
B="$T_TMP/brief.md"; printf '# brief\n\nIssue: SPL-1\nAgent-Id: c-333\n' > "$B"
PLAIN="$T_TMP/plain.md"; printf '# brief\n\nIssue: SPL-1\n' > "$PLAIN"
sw() {  # [ENV=VAL ...] -- KIND TITLE BRIEF ; stdout+stderr, then "rc=<n>"
  local e=()
  while [ "$1" != -- ]; do e+=("$1"); shift; done; shift
  env "${e[@]}" SPAWN_DRY_RUN=1 timeout 60 bash "$SW" "$1" "$2" "$T_TMP/repo" "$3" fixed-proof 2>&1
  echo "rc=$?"
}
# The ids a dry run plans, from the fields that name the id only: the claim,
# the window name and the closing "<id>[@box] -" line. Never the whole output:
# its paths (the seed's script dir) carry the worktree's own name, and a
# worktree named c-004 would read as an auto number (SPL-7951).
planned_ids() {  # OUTPUT -> sorted unique ids, space separated
  printf '%s\n' "$1" | sed -nE \
    -e 's/^PLAN claim +([a-z]-[0-9]{3}) ->.*/\1/p' \
    -e 's/^PLAN window .* -n ([a-z]-[0-9]{3})( .*)?$/\1/p' \
    -e 's/^([a-z]-[0-9]{3})(@[^ ]*)? -$/\1/p' | sort -u | tr '\n' ' '
}

# 1. The brief's Agent-Id line turns auto into c-333, not the next free number.
out="$(sw -- claude auto "$B")"
has "brief Agent-Id: dry run exits 0" "rc=0" "$out"
has "brief Agent-Id: plans the window of c-333" "PLAN window" "$out"
has "brief Agent-Id: the id is c-333" "c-333 -" "$out"
eq "brief Agent-Id: no auto number (claim, window and id line all name c-333)" "c-333 " "$(planned_ids "$out")"
# Red control: a brief with no Agent-Id is auto-numbered, and the same
# fields then name that number, not c-333.
auto="$(planned_ids "$(sw -- claude auto "$PLAIN")")"
check "no Agent-Id: the planned id fields name one auto number, not c-333 ('$auto')" \
  bash -c '[[ "$1" =~ ^c-[0-9]{3}\ $ ]] && [ "$1" != "c-333 " ]' _ "$auto"
out="$(sw SPAWN_ID_FIXED=c-333 -- claude auto "$PLAIN")"
has "SPAWN_ID_FIXED=c-333: the id is c-333" "c-333 -" "$out"
check "the dry runs claimed nothing" test ! -e "$SPOOL_ROOT/c-333"

# 2. Live on any box: refused, the owning box named, exit 3.
map ok '[]' '[{"box":"box-a","busy_ids":["c-049"]},{"box":"box-b","busy_ids":["c-333"]}]'
out="$(sw -- claude auto "$B")"
has "live pane on box-b: exit 3" "rc=3" "$out"
has "live pane on box-b: the box is named" "REFUSED c-333: it is live on box-b" "$out"
map ok '[{"agent_id":"c-333","agent_box":"box-desk","state":"live"}]' '[]'
has "live lane row on box-desk: refused, box named" "it is live on box-desk" "$(sw -- claude auto "$B")"
map ok '[{"agent_id":"c-333","agent_box":"box-desk","state":"done"}]' '[]'
has "a done lane row does not hold it" "rc=0" "$(sw -- claude auto "$B")"
pane="$(t_window "c-333" 'sleep 600')"
out="$(sw -- claude auto "$B")"
has "a window here carries it: exit 3" "rc=3" "$out"
has "...named as live on this box" "REFUSED c-333: it is live on" "$out"
tmux -S "$SPOOL_TMUX_SOCKET" kill-pane -t "$pane"
# In a fleet, a map the hub did not answer cannot prove it is free.
map fail '[]' '[]'
out="$(sw LANE_FLEET=main -- claude auto "$B")"
has "hub silent in a fleet: exit 3" "rc=3" "$out"
has "...says why" "did not come from the hub" "$out"
map ok '[]' '[]'

# 3. A respawn (restart, rotation: SPAWN_REUSE_ID=1) keeps its id even while
#    it is live: none of the fixed checks run.
map ok '[]' '[{"box":"box-a","busy_ids":["c-333"]}]'
mkdir -p "$SPOOL_ROOT/c-333/inbox"
out="$(sw SPAWN_REUSE_ID=1 -- claude c-333 "$B")"
has "respawn of live c-333: exit 0" "rc=0" "$out"
hasnt "respawn of live c-333: not refused" "REFUSED c-333" "$out"
rm -rf "${SPOOL_ROOT:?}/c-333"
map ok '[]' '[]'

# 4. Retired here less than 7 days ago: refused unless reuse.
printf 'c-333\tclaude\t%%9\t/x\t20261201T000000Z\t20261205T000000Z\n' > "$SPOOL_ROOT/registry.retired.tsv"
out="$(sw -- claude auto "$B")"
has "retired 4 days ago: exit 3" "rc=3" "$out"
has "...names the retire time and the reuse word" "retired on" "$out"
has "...tells how to reuse" "Agent-Id: c-333 reuse" "$out"
printf '# brief\n\nIssue: SPL-1\nAgent-Id: c-333 reuse\n' > "$T_TMP/reuse.md"
has "retired 4 days ago, brief says reuse: exit 0" "rc=0" "$(sw -- claude auto "$T_TMP/reuse.md")"
has "retired 4 days ago, SPAWN_ID_REUSE=1: exit 0" "rc=0" "$(sw SPAWN_ID_REUSE=1 -- claude auto "$B")"
has "retired 4 days ago, SPAWN_ID_REUSE_DAYS=3: exit 0" "rc=0" "$(sw SPAWN_ID_REUSE_DAYS=3 -- claude auto "$B")"
: > "$SPOOL_ROOT/registry.retired.tsv"

# 5. A dead c-333 left its spool dir here: refused, or reused (no claim) on reuse.
mkdir -p "$SPOOL_ROOT/c-333/inbox"; echo mail > "$SPOOL_ROOT/c-333/inbox/m.json"
out="$(sw -- claude auto "$B")"
has "leftover spool dir: exit 3" "rc=3" "$out"
has "...names the dir" "left its spool dir" "$out"
out="$(sw -- claude auto "$T_TMP/reuse.md")"
has "leftover spool dir + reuse: exit 0" "rc=0" "$out"
has "...plans the reuse, no claim" "PLAN fixed      reuse $SPOOL_ROOT/c-333" "$out"
check "...its mail is still there" test -s "$SPOOL_ROOT/c-333/inbox/m.json"
rm -rf "${SPOOL_ROOT:?}/c-333"

# 6. The box pin (a hand-<box>- placement = SPAWN_BOX): it starts there, as c-333.
out="$(sw LANE_FLEET=main SPAWN_BOX=box-b -- claude auto "$B")"
has "SPAWN_BOX=box-b: placed on box-b" "PLAN place      box-b" "$out"
has "SPAWN_BOX=box-b: the far box is asked for c-333 by name" "PLAN remote     spawn-remote.sh --box box-b claude c-333 " "$out"
has "SPAWN_BOX=box-b: c-333@box-b" "c-333@box-b -" "$out"
# The far box runs spawn-window with the id and the brief: the checks run there too.
map ok '[]' '[{"box":"box-a","busy_ids":["c-333"]}]'
has "far side, named c-333 + brief, live elsewhere: refused" "rc=3" "$(sw -- claude c-333 "$B")"
map ok '[]' '[]'
has "far side, named c-333 + brief, free: exit 0" "rc=0" "$(sw -- claude c-333 "$B")"

# 7. Bad asks: refused before anything.
has "a TITLE that differs from the fixed id: exit 2" "rc=2" "$(sw -- claude c-444 "$B")"
has "an agy vendor for a c- id: exit 2" "rc=2" "$(sw -- agy auto "$B")"
printf 'Issue: SPL-1\nAgent-Id: c-33\n' > "$T_TMP/bad.md"
has "a malformed Agent-Id: exit 2" "rc=2" "$(sw -- claude auto "$T_TMP/bad.md")"
has "SPAWN_ID_FIXED disagrees with the brief: exit 2" "rc=2" "$(sw SPAWN_ID_FIXED=c-334 -- claude auto "$B")"

# 7b. R7 a-122 W1: a window here counts only by its OWN id, never a mention
#     in another window's title.
pane="$(t_window "c-049 > fix-c-333-bug" 'sleep 600')"
out="$(sw -- claude auto "$B")"
has "W1 a sibling title mentioning c-333 does not hold it: exit 0" "rc=0" "$out"
hasnt "W1 ...not refused as live here" "REFUSED c-333" "$out"
tmux -S "$SPOOL_TMUX_SOCKET" kill-pane -t "$pane"
pane="$(t_window "c-333 > seat" 'sleep 600')"
has "W1 the window OF c-333 still holds it: exit 3" "rc=3" "$(sw -- claude auto "$B")"
tmux -S "$SPOOL_TMUX_SOCKET" kill-pane -t "$pane"

# 7c. W2: the vendor letter is checked first: a hand-<box>- pin, or a silent
#     hub, never get to plan or claim an agy c-333.
out="$(sw LANE_FLEET=main SPAWN_BOX=box-b -- agy auto "$B")"
has "W2 agy + Agent-Id c-333 pinned to box-b: exit 2" "rc=2" "$out"
hasnt "W2 ...no remote plan" "PLAN remote" "$out"
map fail '[]' '[]'
has "W2 agy + c-333 with the hub silent: exit 2, not 3" "rc=2" "$(sw LANE_FLEET=main -- agy auto "$B")"
map ok '[]' '[]'

# 7d. W3: 000 and the role seats 001..003 are no fixed ids.
for bad in c-000 c-001 c-003; do
  printf 'Issue: SPL-1\nAgent-Id: %s\n' "$bad" > "$T_TMP/bad.md"
  has "W3 Agent-Id: $bad is refused: exit 2" "rc=2" "$(sw -- claude auto "$T_TMP/bad.md")"
done
has "W3 SPAWN_ID_FIXED=c-002 is refused: exit 2" "rc=2" "$(sw SPAWN_ID_FIXED=c-002 -- claude auto "$PLAIN")"
eq "W3 the cnf list never reserves a role seat" "c-333" "$(SPOOL_FIXED_AGENT_IDS='c-001 c-000 c-333' bash -c ". '$T_SCRIPTS/../lib/fixed-agent-id.inc.sh'; fai_reserved")"

# 7e. W4: the env-only id and reuse cross to the far box in the brief's
#     Agent-Id line (spawn-remote carries the brief, not this box's env).
REM="$T_TMP/remote-stub"
printf '#!/usr/bin/env bash\ncp "$6" "%s/carried.md"; echo "$6" > "%s/carried.path"; echo "$4@$2 -"\n' "$T_TMP" "$T_TMP" > "$REM"; chmod +x "$REM"
rm -f "$T_TMP/carried.md"
out="$(sw LANE_FLEET=main SPAWN_BOX=box-b SPAWN_REMOTE_CMD="$REM" SPAWN_ID_FIXED=c-333 -- claude auto "$PLAIN")"
has "W4 SPAWN_ID_FIXED + SPAWN_BOX: started as c-333@box-b" "c-333@box-b -" "$out"
has "W4 ...the far box's brief says Agent-Id: c-333" "Agent-Id: c-333" "$(cat "$T_TMP/carried.md" 2>/dev/null)"
check "W4 ...the carried copy is removed after" test ! -e "$(cat "$T_TMP/carried.path" 2>/dev/null || echo /nonexistent-but-checked)"
rm -f "$T_TMP/carried.md"
sw LANE_FLEET=main SPAWN_BOX=box-b SPAWN_REMOTE_CMD="$REM" SPAWN_ID_REUSE=1 -- claude auto "$B" >/dev/null
eq "W4 SPAWN_ID_REUSE=1 crosses as 'Agent-Id: c-333 reuse', one line" "Agent-Id: c-333 reuse" "$(grep '^Agent-Id:' "$T_TMP/carried.md" 2>/dev/null)"
has "W4 ...the rest of the brief rides along" "Issue: SPL-1" "$(cat "$T_TMP/carried.md" 2>/dev/null)"
out="$(sw LANE_FLEET=main SPAWN_BOX=box-b SPAWN_ID_FIXED=c-333 -- claude auto "")"
has "W4 SPAWN_ID_FIXED + SPAWN_BOX with no brief: exit 2" "rc=2" "$out"
has "W4 ...says a brief carries the id" "needs a brief" "$out"

# 7f. N1: the hub claim. A stub hub does the lease compare-and-set under a
#     lock (rdb 0094 semantics); do_spl_fixed_id_claim runs against it.
HUB="$T_TMP/hub-stub"; export HUB_DIR="$T_TMP/hub"; mkdir -p "$HUB_DIR"
cat > "$HUB" <<'STUB'
#!/usr/bin/env bash
shift
fleet="" role="" holder="" ifgen=""
while [ $# -gt 0 ]; do case "$1" in --fleet) fleet="$2";; --role) role="$2";; --holder) holder="$2";; --if-gen) ifgen="$2";; esac; shift 2; done
[ "${HUB_DOWN:-0}" = 1 ] && { echo "hub unreachable"; exit 1; }
now="${HUB_NOW:-$(date +%s)}" f="$HUB_DIR/$fleet.$role"
exec 9>"$f.lock"; flock 9
h="" g=0 at=0; [ -s "$f" ] && read -r h g at < "$f"
# HUB_BARRIER=n: a read answers only once n reads have READ the row, so n
# racers all see the same gen (the race made certain, not timed).
if [ -z "$holder" ] && [ -n "${HUB_BARRIER:-}" ]; then
  flock -u 9; echo r >> "$HUB_DIR/reads"
  for _ in $(seq 1 100); do [ "$(wc -l < "$HUB_DIR/reads")" -ge "$HUB_BARRIER" ] && break; sleep 0.2; done
fi
won=false
if [ -n "$holder" ] && [ "$ifgen" = "$g" ]; then g=$((g + 1)); h="$holder"; at="$now"; echo "$h $g $at" > "$f"; won=true; fi
age=-1; [ "$g" -gt 0 ] && age=$((now - at))
printf '{"fleet":"%s","role":"%s","holder":"%s","box":"b","gen":%s,"age_s":%s,"won":%s}\n' "$fleet" "$role" "$h" "$g" "$age" "$won"
STUB
chmod +x "$HUB"
FUNC="$(cd "$T_SCRIPTS/../../../run" && pwd)/spl-fixed-id-claim.func.sh"
CLM="$T_TMP/claim-cmd"
printf '#!/usr/bin/env bash\ndo_log() { echo "$*" >&2; }\n. "%s"\nLEASE_HUB_CMD="%s" do_spl_fixed_id_claim\n' "$FUNC" "$HUB" > "$CLM"; chmod +x "$CLM"
claim() { env "$@" "$CLM"; echo "rc=$?"; }
out="$(claim FIXED_ID=c-333 FIXED_BOX=box-a LEASE_FLEET=main)"
has "N1 a first claim wins" "fixed ok c-333 gen=1 was=none" "$out"
out="$(claim FIXED_ID=c-333 FIXED_BOX=box-b LEASE_FLEET=main)"
has "N1 another box inside the hold: refused rc 3" "rc=3" "$out"
has "N1 ...naming the holder" "claimed by c-333@box-a" "$out"
has "N1 the same box again: ok (its own windows are checked here)" "fixed ok c-333 gen=2" "$(claim FIXED_ID=c-333 FIXED_BOX=box-a LEASE_FLEET=main)"
has "N1 past the hold another box takes it over" "fixed ok c-333 gen=3 was=c-333@box-a" "$(claim HUB_NOW=$(( $(date +%s) + 1000 )) FIXED_ID=c-333 FIXED_BOX=box-b LEASE_FLEET=main)"
out="$(claim HUB_DOWN=1 FIXED_ID=c-334 FIXED_BOX=box-a LEASE_FLEET=main)"
has "N1 a silent hub: rc 1, fixed unknown" "rc=1" "$out"
has "N1 ...says so" "fixed unknown" "$out"
# Through spawn-window: two boxes resolve c-335 at the same moment (both
# read the hub before either writes): exactly one starts it.
printf '# brief\n\nIssue: SPL-1\nAgent-Id: c-335\n' > "$T_TMP/b335.md"
: > "$HUB_DIR/reads"
for bx in box-a box-b; do
  ( env LEASE_MACHINE=$bx LANE_FLEET=main HUB_BARRIER=2 SPAWN_FIXED_CLAIM_CMD="$CLM" SPAWN_DRY_RUN=1 \
      timeout 60 bash "$SW" claude auto "$T_TMP/repo" "$T_TMP/b335.md" fixed-proof > "$T_TMP/race.$bx" 2>&1
    echo "rc=$?" >> "$T_TMP/race.$bx" ) &
done
wait
eq "N1 two boxes at once: one rc 0" 1 "$(cat "$T_TMP"/race.box-* | grep -c '^rc=0$')"
eq "N1 two boxes at once: one rc 3" 1 "$(cat "$T_TMP"/race.box-* | grep -c '^rc=3$')"
has "N1 ...the loser names the winner" "was claimed first by c-335@box-" "$(cat "$T_TMP"/race.box-*)"
out="$(sw LANE_FLEET=main HUB_DOWN=1 SPAWN_FIXED_CLAIM_CMD="$CLM" -- claude auto "$B")"
has "N1 spawn-window, hub silent at the claim: exit 3" "rc=3" "$out"
has "N1 ...says the claim did not judge" "the hub claim did not judge" "$out"
has "N1 a dry run without the seam only plans the claim" "PLAN fixed      claim hub lease fixed-c-333" "$(sw LANE_FLEET=main -- claude auto "$B")"

# 8. Auto-numbering skips a fixed id (next-agent-id.sh rule 7); --claim takes it.
export SPOOL_ROOT="$T_TMP/alloc"; mkdir -p "$SPOOL_ROOT"
echo 332 > "$SPOOL_ROOT/agent-id.cursor"
printf 'env:\n  box:\n    fixed_agent_ids: [c-333]\n' > "$T_TMP/cnf.yaml"
if command -v yq >/dev/null 2>&1; then
  eq "cnf fixed_agent_ids [c-333]: the walk skips 333" c-334 "$(SPOOL_FIXED_ID_CNF="$T_TMP/cnf.yaml" bash "$NAI" --kind claude --no-reserve)"
  has "...and says rule 7" "rule 7:fixed c-333" "$(SPOOL_FIXED_ID_CNF="$T_TMP/cnf.yaml" bash "$NAI" --kind claude --no-reserve --explain 2>&1)"
else
  nok "yq missing: the cnf case cannot run"
fi
eq "SPOOL_FIXED_AGENT_IDS=c-333: the walk skips 333" c-334 "$(SPOOL_FIXED_AGENT_IDS=c-333 bash "$NAI" --kind claude --no-reserve)"
eq "one machine counter: g-333 is held too" g-334 "$(SPOOL_FIXED_AGENT_IDS=c-333 bash "$NAI" --kind grok --no-reserve)"
eq "without a fixed list 333 is next" c-333 "$(bash "$NAI" --kind claude --no-reserve)"
eq "--claim c-333 still takes it by name" c-333 "$(SPOOL_FIXED_AGENT_IDS=c-333 bash "$NAI" --claim c-333)"

t_done
