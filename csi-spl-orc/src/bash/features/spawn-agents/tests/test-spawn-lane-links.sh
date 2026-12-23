#!/usr/bin/env bash
# test-spawn-lane-links.sh — SPL-9316 (spec 153 3.43): a new lane of a fleet
# starts only with a live discussion and an issue, and only once the hub has
# its lane row. The real spawn-window, spawn_init_dirs and lane-map.sh run on a
# private tmux server under a stub launcher (a test never runs the real one,
# spawn_guards_env); the ./run actions are one stub (SPAWN_ORC_RUN and
# LANE_MAP_ORC): do_spl_spawn_links answers $LINKS_ANSWER, do_spl_lane_put
# logs its row and answers $PUT_RC.
#   1. refused links: exit 20, one REFUSED line, no id, no window, no claim;
#      on the remote path nothing is sent
#   2. linked by the request: the row carries the request's discussion and
#      issue though the brief names neither (a hand placement, by its slug)
#   3. the hub does not write the row: exit 19, no "<ID> <PANE>" line, the CLI
#      never started. RED CONTROL: SPAWN_LANE_LINKS=0 starts the same lane
#   4. not judged (the action fails): a WARN, the put decides
#   5. skipped: a role seat, a respawn, a dry run, an od pool seat, no fleet;
#      SPAWN_LANE_LINKS=0 outside a test, or od with another slug, is no way round
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
unset LANE_FLEET SPAWN_BOX SPAWN_REMOTE_CMD SPAWN_PLACE_MAP_CMD SPAWN_DRY_RUN SPAWN_ASK_ID SPAWN_ASK_BY SPAWN_ISSUE SPAWN_ISSUE_CMD \
  SPAWN_REUSE_ID SPAWN_LANE_TOPIC SPAWN_ASK_CLAIM_CMD SPAWN_LANE_LINKS SPAWN_LANE_PUT_WAIT SPAWN_LINKS_CMD
D=11111111-0000-4000-8000-000000000001
SW="$T_SCRIPTS/spawn-window.sh"; WD="$T_TMP/work"; ORC="$T_TMP/orc"; mkdir -p "$WD" "$ORC" "$T_TMP/bin" "$SPOOL_ROOT/dispatch"
printf 'env:\n  box:\n    agent_model:\n      default: {}\n      by_kind: {}\n' >"$T_TMP/model.yaml"
export SPOOL_AGENT_MODEL_CNF="$T_TMP/model.yaml" T_TMP
export SPAWN_BOX_PICK=0 SPOOL_BIN=/opt/x/spool SPAWN_BOX=local SPAWN_HUB_DNS_CMD="echo uplink-dns ok stub" SPAWN_ASK_CLAIM=0
export SPAWN_ORC_RUN="$ORC/run" LANE_MAP_ORC="$ORC" SPAWN_START_CHECK_WAIT=20 START_CHECK_POLL=0.2 SPOOL_AGENT_ID=c-001
cat >"$ORC/run" <<'STUB'
#!/usr/bin/env bash
case "$2" in
  do_spl_spawn_links) echo "ask=${ASK_ID:-} slug=${CLAIM_SLUG:-} topic=${LINKS_TOPIC:-} issue=${LINKS_ISSUE:-}" >>"$T_TMP/links.log"
    cat "$T_TMP/links.answer"; exit "$(cat "$T_TMP/links.rc")" ;;
  do_spl_lane_put) echo "$LANE_AGENT ${LANE_TOPIC:-} ${LANE_ISSUE:-}" >>"$T_TMP/put.log"
    [ "$(cat "$T_TMP/put.rc")" = 0 ] || echo "[WARN] lane not written (live): hub did not answer"
    exit "$(cat "$T_TMP/put.rc")" ;;
esac
STUB
S="$(readlink -f "$T_SCRIPTS")"
cat >"$T_TMP/stub-launch.sh" <<EOS
#!/usr/bin/env bash
. '$S/spawn-core.inc.sh'
_spawn_worktree() { :; }; _spawn_channel_find() { :; }; _spawn_seed_blocks() { :; }; _spawn_seed_git_user() { :; }; _spawn_channel_rules() { :; }
_SP_DIR='$S' TITLE="\$1" WORKDIR="\$2" BRIEF="\$3" SLUG="\${4:-}" KIND=claude REPO="" BRANCH=x MSGDIR="\$SPOOL_ROOT/\$1"
spawn_init_dirs
_sp_start_mark launched
echo started >>'$T_TMP/cli.log'
R='────────'; printf '%s\n' "\$R" '❯ ' "\$R"; exec sleep 600
EOS
REAL_TMUX="$(command -v tmux)"
cat >"$T_TMP/bin/tmux" <<EOS
#!/usr/bin/env bash
case " \$* " in
  *" new-window "*) c="\${@: -1}"; r='$T_TMP/stub-launch.sh'
    c="\${c//'$S/spawn-claude.sh'/"\$r"}"; set -- "\${@:1:\$#-1}" "\$c" ;;
esac
exec "$REAL_TMUX" "\$@"
EOS
chmod +x "$ORC/run" "$T_TMP/bin/tmux"
t_tmux
printf '# Brief: plain\n\nDo it.\n' >"$T_TMP/brief.md"
answer() { printf '%s\n' "$1" >"$T_TMP/links.answer"; echo "$2" >"$T_TMP/links.rc"; echo "${3:-0}" >"$T_TMP/put.rc"; : >"$T_TMP/links.log"; : >"$T_TMP/put.log"; : >"$T_TMP/cli.log"; }
sw() { local id="$1" slug="$2"; shift 2; out="$(env PATH="$T_TMP/bin:$PATH" SPAWN_START_CHECK=1 LANE_FLEET=main "$@" bash "$SW" claude "$id" "$WD" "$T_TMP/brief.md" ${slug:+"$slug"} 2>&1)"; rc=$?; }
up() { grep -qE "^$1 (%[0-9]+|-)$" <<<"$out"; }
windows() { tmux -S "$SPOOL_TMUX_SOCKET" list-windows -a -F '#{window_name}' | grep -c "$1"; }

# 1
answer "links refused no live discussion: none named" 3
sw c-831 one
eq "1. refused links: exit 20" 20 "$rc"
eq "1. ... one REFUSED line says what is missing" "spawn-window: REFUSED one: no live discussion: none named (a lane needs a live discussion and an issue, SPL-9316); nothing was spawned" "$(grep REFUSED <<<"$out")"
check "1. ... no id is claimed" test ! -e "$SPOOL_ROOT/c-831"
eq "1. ... no window" 0 "$(windows c-831)"
sw c-831 one SPAWN_BOX=box-far SPAWN_REMOTE_CMD="touch $T_TMP/sent"
eq "1. ... for another box: exit 20" 20 "$rc"
check "1. ... and nothing is sent there" test ! -e "$T_TMP/sent"

# 2
answer "links ok discussion=$D issue=SPL-7" 0
sw c-832 two
check "2. linked: c-832 starts" up c-832
eq "2. ... the request is looked up by the slug" "ask= slug=two topic= issue=" "$(cat "$T_TMP/links.log")"
eq "2. ... its row carries the request's discussion and issue" "c-832 $D SPL-7" "$(cat "$T_TMP/put.log")"
sw c-833 "" SPAWN_ASK_ID=0123abcd-0000-4000-8000-000000000000
eq "2. a placer's launch passes the ask id" "ask=0123abcd-0000-4000-8000-000000000000 slug= topic= issue=" "$(tail -1 "$T_TMP/links.log")"

# 3
answer "links ok discussion=$D issue=SPL-7" 0 2
sw c-834 three
eq "3. the hub does not write the row: exit 19" 19 "$rc"
has "3. ... it says why" "the hub did not write the lane row of c-834: [WARN] lane not written (live): hub did not answer" "$out"
check "3. ... no '<ID> <PANE>' line" bash -c '! grep -qE "^c-834 %" <<<"$1"' _ "$out"
eq "3. ... the CLI never started" "" "$(cat "$T_TMP/cli.log")"
answer "links ok discussion=$D issue=SPL-7" 0 2
sw c-835 three SPAWN_LANE_LINKS=0
check "3. RED CONTROL: without the check the lane starts with no row" up c-835

# 4
answer "FATAL no desk" 1
sw c-836 four SPAWN_LANE_TOPIC="$D" SPAWN_ISSUE=SPL-3
check "4. not judged: the lane starts on its row" up c-836
has "4. ... with a WARN" "WARN the lane links were not judged (exit 1: FATAL no desk)" "$out"
eq "4. ... the row as the caller named it" "c-836 $D SPL-3" "$(cat "$T_TMP/put.log")"

# 5
answer "links refused x" 3
for c in "c-002||" "c-837||SPAWN_DRY_RUN=1" "c-838||SPAWN_REUSE_ID=1" "c-839|od-claude-1|SPAWN_LANE_LINKS=od" "c-840||LANE_FLEET="; do
  IFS='|' read -r id slug var <<<"$c"
  sw "$id" "$slug" SPAWN_START_CHECK=0 ${var:+"$var"}
  eq "5. $id ${var:-role seat}: no links check" "" "$(cat "$T_TMP/links.log")"
done
sw c-841 five SPAWN_LANE_LINKS=od;  eq "5. SPAWN_LANE_LINKS=od with a slug that is no od seat: refused" 20 "$rc"
sw c-841 five SPAWN_LANE_LINKS=0 SPOOL_TEST=0 SPOOL_LIVE_OK=1; eq "5. SPAWN_LANE_LINKS=0 outside a test: refused" 20 "$rc"
t_done
