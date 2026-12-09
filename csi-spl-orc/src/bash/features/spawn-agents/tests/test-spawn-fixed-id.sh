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

# 1. The brief's Agent-Id line turns auto into c-333, not the next free number.
out="$(sw -- claude auto "$B")"
has "brief Agent-Id: dry run exits 0" "rc=0" "$out"
has "brief Agent-Id: plans the window of c-333" "PLAN window" "$out"
has "brief Agent-Id: the id is c-333" "c-333 -" "$out"
hasnt "brief Agent-Id: no auto number" "c-004" "$out"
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
