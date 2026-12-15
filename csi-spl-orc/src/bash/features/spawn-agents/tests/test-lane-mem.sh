#!/usr/bin/env bash
# SPL-8044: a memory limit per lane (lib/lane-mem.inc.sh, scripts/lane-mem-scope.sh).
#   M1 the cnf values reach the launch prefix; by_box beats the default;
#      the repo's own cnf resolves
#   M2 box.env beats the cnf, the env beats box.env, each value on its own
#   M3 off: SPOOL_LANE_MEM=off (env or box.env), cnf enabled: false; on beats it
#   M4 a bad value refuses (cnf, box.env, env): exit 2, and the spawn and the
#      restore refuse with no launch line
#   M5 the spawn and the restore put the prefix right after `exec`, before
#      the harness; off -> the line as before (the red control)
#   M6 the wrapper builds the systemd-run line (stubbed) and sets the
#      fleet slice's MemoryMax
#   M7 the wrapper falls back to no limit, with a WARN in the journal: no
#      user manager, no memory controller, a refused probe
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
unset SPOOL_LANE_MEM
export SPAWN_DRY_RUN=1 SPOOL_BIN=/opt/x/spool CLAUDE_BIN=claude GROK_BIN=grok
CNF="$T_TMP/all.env.yaml"; export SPOOL_LANE_MEM_CNF="$CNF"
cnf() {  # [EXTRA LINES under lane_mem]
  printf 'env:\n  box:\n    lane_mem:\n      enabled: true\n      memory_high: 6G\n      memory_max: 8G\n      swap_max: 2G\n      fleet_max: 85%%\n%s\n' "${1:-}" > "$CNF"
}
pfx() { (. "$T_FEAT/lib/lane-mem.inc.sh"; spool_lane_mem_prefix c-701) 2>&1; }
vals() { pfx | grep -oE "' '[^-]*' --$" | tr -d "'"; }
WRAP="$T_SCRIPTS/lane-mem-scope.sh"

# --- M1 cnf ----------------------------------------------------------------------
cnf
has "M1: the cnf values, in order high max swap fleet" "'c-701' '6G' '8G' '2G' '85%' --" "$(pfx)"
has "M1: ... through the wrapper script" "bash '$WRAP' " "$(pfx)"
cnf '      by_box:
        boxa: {memory_max: 12G, fleet_max: 90%}'
eq "M1: by_box beats the default, key by key" " 6G 12G 2G 90% --" "$(SPOOL_BOX_TAG=boxa vals)"
eq "M1: another box keeps the default" " 6G 8G 2G 85% --" "$(SPOOL_BOX_TAG=boxb vals)"

REAL="$T_REPO/csi-spl-cnf/csi-spl/all.env.yaml"
out="$(SPOOL_LANE_MEM_CNF="$REAL" pfx)"
has "M1: the repo cnf resolves to four sizes" "'c-701' '" "$out"
hasnt "M1: ... with no WARN or REFUSED" "spool-env:" "$out"

# --- M2 box.env and env --------------------------------------------------------------
cnf
t_box_env "SPOOL_LANE_MEM_MAX=10G" "export SPOOL_LANE_MEM_SWAP_MAX='1G'"
eq "M2: box.env beats the cnf" " 6G 10G 1G 85% --" "$(vals)"
eq "M2: the env beats box.env" " 6G 9G 1G 85% --" "$(SPOOL_LANE_MEM_MAX=9G vals)"
t_box_env

# --- M3 off ----------------------------------------------------------------------------
eq "M3: SPOOL_LANE_MEM=off: no prefix" "" "$(SPOOL_LANE_MEM=off pfx)"
t_box_env "SPOOL_LANE_MEM=off"
eq "M3: box.env SPOOL_LANE_MEM=off: no prefix" "" "$(pfx)"
t_box_env
cnf; sed -i 's/enabled: true/enabled: false/' "$CNF"
eq "M3: cnf enabled: false: no prefix" "" "$(pfx)"
has "M3: SPOOL_LANE_MEM=on beats enabled: false" "'6G' '8G'" "$(SPOOL_LANE_MEM=on pfx)"
has "M3: no cnf: no prefix, a WARN" "WARN lane memory" "$(SPOOL_LANE_MEM_CNF="$T_TMP/none.yaml" pfx)"
hasnt "M3: ... and no wrapper" "lane-mem-scope" "$(SPOOL_LANE_MEM_CNF="$T_TMP/none.yaml" pfx)"

# --- M4 bad values ------------------------------------------------------------------------
cnf; sed -i 's/memory_max: 8G/memory_max: 8 GB/' "$CNF"
out="$(pfx)"; rc=$?
eq "M4: a bad cnf value: exit 2" 2 "$rc"
has "M4: ... naming it" "REFUSED lane memory SPOOL_LANE_MEM_MAX='8 GB'" "$out"
cnf
for v in "8X" "0%" "101%" "-1G" "8G;id" "\$(id)" "8g" 4096 0 0K 0G 00G 08G; do
  (SPOOL_LANE_MEM_HIGH="$v" pfx >/dev/null); eq "M4: env value '$v' refused" 2 "$?"
done
t_box_env "SPOOL_LANE_MEM_FLEET_MAX=lots"
(pfx >/dev/null); eq "M4: a bad box.env value refused" 2 "$?"
t_box_env
for v in 512M 4096K 10G 1T 50% 100% infinity; do
  (SPOOL_LANE_MEM_HIGH="$v" pfx >/dev/null); eq "M4: control: '$v' passes" 0 "$?"
done

# --- M5 the launch lines ------------------------------------------------------------------
WD="$T_TMP/plain"; mkdir -p "$WD"; echo brief > "$T_TMP/brief.md"
launch() {  # KIND ID [VAR=value...]
  local k="$1" id="$2"; shift 2
  rm -rf "$T_TMP/plan"; mkdir -p "$T_TMP/plan"
  env SPAWN_PLAN_DIR="$T_TMP/plan" "$@" bash "$T_SCRIPTS/spawn-$k.sh" "$id" "$WD" "$T_TMP/brief.md" "do it" > "$T_TMP/plan/out" 2>&1
  echo "rc=$?"; cat "$T_TMP/plan/launch.cmd" 2>/dev/null; echo; cat "$T_TMP/plan/out"
}
out="$(launch claude c-702)"
has "M5: spawn: the wrapper right after exec, the harness after its --" \
  "&& exec bash '$WRAP' 'c-702' '6G' '8G' '2G' '85%' -- bash '$T_SCRIPTS/spool-harness.sh' --as 'c-702'" "$out"
has "M5: ... and a plan line" "PLAN memory     bash '$WRAP' 'c-702'" "$out"
out="$(launch grok g-703)"
has "M5: a grok spawn too" "exec bash '$WRAP' 'g-703' '6G'" "$out"
out="$(launch claude c-704 SPOOL_LANE_MEM=off)"
has "M5: control: off -> the line as before" "&& exec bash '$T_SCRIPTS/spool-harness.sh' --as 'c-704'" "$out"
has "M5: ... with a plan line that says so" "PLAN memory     <no limit>" "$out"
out="$(launch claude c-705 SPOOL_LANE_MEM_MAX=8X)"
has "M5: a bad value: the spawn refuses" "rc=1" "$out"
hasnt "M5: ... with no launch line" "spool-harness.sh" "$(cat "$T_TMP/plan/launch.cmd" 2>/dev/null)"
out="$(RESTORE_PRINT=1 bash "$T_SCRIPTS/restore-claude.sh" c-706 "$WD" sid-a 2>&1)"
has "M5: restore: the wrapper right after exec" "&& exec bash '$WRAP' 'c-706' '6G' '8G' '2G' '85%' -- bash '$T_SCRIPTS/spool-harness.sh' --as 'c-706'" "$out"
out="$(SPOOL_LANE_MEM_HIGH=x RESTORE_PRINT=1 bash "$T_SCRIPTS/restore-claude.sh" c-707 "$WD" sid-a 2>&1)"; rc=$?
eq "M5: a bad value: the restore refuses" 1 "$rc"
hasnt "M5: ... with no launch line" "spool-harness.sh" "$out"

# --- M6 the wrapper -----------------------------------------------------------------------------
BIN="$T_TMP/bin"; CG="$T_TMP/cg"; LOG="$T_TMP/calls"; mkdir -p "$BIN"
uid="$(id -u)"; CTL="$CG/user.slice/user-$uid.slice/user@$uid.service"
mkdir -p "$CTL"; echo "cpu memory pids" > "$CTL/cgroup.controllers"
cat > "$BIN/systemctl" <<EOF
#!/usr/bin/env bash
echo "systemctl \$*" >> "$LOG"
[ "\${STUB_NO_MANAGER:-0}" = 1 ] && exit 1
[ "\${STUB_NO_SETPROP:-0}" = 1 ] && [ "\$2" = set-property ] && exit 1
exit 0
EOF
cat > "$BIN/systemd-run" <<EOF
#!/usr/bin/env bash
echo "systemd-run \$*" >> "$LOG"
[ "\${STUB_REFUSE:-0}" = 1 ] && exit 1
while [ "\$#" -gt 0 ] && [ "\$1" != -- ]; do shift; done
shift; exec "\$@"
EOF
chmod +x "$BIN/systemctl" "$BIN/systemd-run"
mkdir -p "$SPOOL_ROOT/c-708/lifetime"
wrap() { : > "$LOG"; env PATH="$BIN:$PATH" LANE_MEM_CGROUP_ROOT="$CG" "$@" bash "$WRAP" c-708 6G 8G 2G 85% -- echo ran-it 2>&1; }
out="$(wrap)"
has "M6: the command ran" "ran-it" "$out"
hasnt "M6: ... with no WARN" "WARN" "$out"
has "M6: the systemd-run line" "systemd-run --user --scope --quiet --collect --slice=spl-lanes.slice -p MemoryHigh=6G -p MemoryMax=8G -p MemorySwapMax=2G --unit=spl-lane-c-708-" "$(cat "$LOG")"
has "M6: ... ending its options before the command" " -- echo ran-it" "$(grep -- '--unit=' "$LOG")"
has "M6: the fleet slice gets MemoryMax" "systemctl --user set-property --runtime spl-lanes.slice MemoryMax=85%" "$(cat "$LOG")"
probe="$(grep -n -- ' -- true$' "$LOG" | cut -d: -f1)"; setp="$(grep -n 'set-property' "$LOG" | cut -d: -f1)"
eq "M6: ... after the probe scope that starts the slice" 1 "$([ -n "$probe" ] && [ -n "$setp" ] && [ "$probe" -lt "$setp" ] && echo 1)"
out="$(wrap STUB_NO_SETPROP=1)"
has "M6: a refused fleet MemoryMax: a WARN" "spl-lanes.slice MemoryMax=85% not set" "$out"
has "M6: ... and the lane still gets its own scope" "--unit=spl-lane-c-708-" "$(cat "$LOG")"
has "M6: ... and runs" "ran-it" "$out"
out="$(bash "$WRAP" c-708 6G 8G 2G 85% echo x 2>&1)"; rc=$?
eq "M6: no -- in place: usage, exit 2" 2 "$rc"

# --- M7 fallbacks --------------------------------------------------------------------------------
J="$SPOOL_ROOT/c-708/lifetime/journal.log"
fb() {  # DESC NEEDLE [VAR=value...]
  local d="$1" n="$2" out; shift 2
  rm -f "$J"; out="$(wrap "$@")"
  has "M7: $d: the command still runs" "ran-it" "$out"
  has "M7: $d: a WARN" "$n" "$out"
  has "M7: $d: ... in the lane journal" "NO memory limit" "$(cat "$J" 2>/dev/null)"
  hasnt "M7: $d: no scope for the command" "--unit=" "$(cat "$LOG")"
}
fb "no user manager" "no systemd user manager" STUB_NO_MANAGER=1
echo "cpu pids" > "$CTL/cgroup.controllers"
fb "no memory controller" "memory controller is not delegated"
echo "cpu memory pids" > "$CTL/cgroup.controllers"
fb "a refused probe" "systemd-run refused a probe scope" STUB_REFUSE=1
t_done
