#!/usr/bin/env bash
# test-spawn-refused-start-leaves-nothing.sh — SPL-9316 (spec 153 3.43, C224):
# a start the launcher refuses (exit 19) leaves no worktree, no branch and no
# id dir of its own, and keeps everything it did not make. The real
# spawn-window, spawn_init_dirs and _spawn_worktree run on a private tmux
# server and a throwaway git repo, under a stub launcher; do_spl_lane_put is a
# stub that answers $PUT_RC, after running $T_TMP/put.do (what "somebody" does
# in the worktree meanwhile).
#   1. a spawn request, both spool layouts: nothing is left, and a retry takes
#      the same id, worktree and branch name
#   2. a hand spawn: the same, its window stays for a human
#   3. a refusal after the lane row (any _sp_fail): the same
#   4. kept, id included, and named: a worktree with an untracked file, with
#      an ignored file, with a commit
#   5. kept: a branch and a worktree that were there before; a respawn's; a
#      fixed id's; an id dir with a message in it
# RED CONTROL: on b87d6600d9 cases 1..3 leave all three.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
unset SPAWN_BOX SPAWN_REMOTE_CMD SPAWN_DRY_RUN SPAWN_ASK_ID SPAWN_ISSUE SPAWN_REUSE_ID SPAWN_LANE_TOPIC SPAWN_LANE_LINKS \
  SPAWN_LANE_PUT_WAIT SPAWN_LINKS_CMD SPAWN_KEEP_START SPOOL_DIR_LAYOUT SPAWN_AGENT_ACL
SW="$T_SCRIPTS/spawn-window.sh"; R="$T_TMP/repo"; ORC="$T_TMP/orc"; mkdir -p "$ORC" "$T_TMP/bin" "$SPOOL_ROOT/dispatch"
printf 'env:\n  box:\n    agent_model:\n      default: {}\n      by_kind: {}\n' >"$T_TMP/model.yaml"
export SPOOL_AGENT_MODEL_CNF="$T_TMP/model.yaml" T_TMP SPOOL_DESK_BOX=box-a GIT_CONFIG_GLOBAL=/dev/null
export SPAWN_BOX_PICK=0 SPOOL_BIN=/opt/x/spool SPAWN_BOX=local SPAWN_HUB_DNS_CMD="echo uplink-dns ok stub" SPAWN_ASK_CLAIM=0 LANE_FLEET=main
export SPAWN_LINKS_CMD="echo links ok discussion=11111111-0000-4000-8000-000000000001 issue=SPL-7"
export SPAWN_FIXED_CLAIM_CMD="echo fixed ok x" SPAWN_ISSUE_CMD="$T_TMP/bin/issue"
export SPAWN_ORC_RUN="$ORC/run" LANE_MAP_ORC="$ORC" SPAWN_START_CHECK=1 SPAWN_START_CHECK_WAIT=20 START_CHECK_POLL=0.2 SPOOL_AGENT_ID=c-001
G=(git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=master)
"${G[@]}" init -q --bare "$T_TMP/origin.git"; "${G[@]}" init -q "$R"
echo '*.log' >"$R/.gitignore"; git -C "$R" add .gitignore; "${G[@]}" -C "$R" commit -qm one
git -C "$R" remote add origin "$T_TMP/origin.git"; git -C "$R" push -q origin master; git -C "$R" fetch -q
cat >"$ORC/run" <<'STUB'
#!/usr/bin/env bash
[ "$2" = do_spl_lane_put ] || exit 0
[ ! -s "$T_TMP/put.do" ] || (. "$T_TMP/put.do") >>"$T_TMP/do.log" 2>&1
[ "$(cat "$T_TMP/put.rc")" = 0 ] || echo "[WARN] lane not written (live): hub did not answer"
exit "$(cat "$T_TMP/put.rc")"
STUB
# the issue step, as the real one leaves it
cat >"$T_TMP/bin/issue" <<'STUB'
#!/usr/bin/env bash
mkdir -p "$SPOOL_ROOT/$AGENT_ID/lifetime"; echo SPL-7 >"$SPOOL_ROOT/$AGENT_ID/lifetime/issue"
STUB
S="$(readlink -f "$T_SCRIPTS")"
cat >"$T_TMP/stub-launch.sh" <<EOS
#!/usr/bin/env bash
. '$S/spawn-core.inc.sh'
. '$S/../lib/spool-env.inc.sh'; spool_env_resolve
_spawn_channel_find() { :; }; _spawn_seed_blocks() { :; }; _spawn_seed_git_user() { :; }
_spawn_channel_rules() { [ ! -e '$T_TMP/late' ] || _sp_fail "a later step"; }
_SP_DIR='$S' TITLE="\$1" WORKDIR="\$2" BRIEF="\$3" SLUG="\${4:-}" KIND=claude
spawn_init_dirs
_sp_start_mark launched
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
chmod +x "$ORC/run" "$T_TMP/bin/"*
printf '{"hub":"ok","lanes":[]}\n' >"$T_TMP/map.json"
t_tmux
printf '# Brief: plain\n\nDo it.\n' >"$T_TMP/brief.md"
ASK=SPAWN_ASK_ID=0123abcd-0000-4000-8000-000000000000
hubput() { echo "$1" >"$T_TMP/put.rc"; printf '%s\n' "${2:-}" >"$T_TMP/put.do"; }
sw() { local id="$1"; shift; out="$(env PATH="$T_TMP/bin:$PATH" "$@" bash "$SW" claude "$id" "$R" "$T_TMP/brief.md" lane 2>&1)"; rc=$?; }
wt() { echo "$R-wt/$1"; }
branch() { git -C "$R" show-ref --verify --quiet "refs/heads/$1"; }
iddir() { compgen -G "$SPOOL_ROOT/$1" >/dev/null || compgen -G "$SPOOL_ROOT/$1@*" >/dev/null || [ -L "$SPOOL_ROOT/$1" ]; }
none() {  # NAME ID
  check "$1: no worktree" test ! -e "$(wt "$2")"
  eq "$1: git lists none" "" "$(git -C "$R" worktree list --porcelain | grep "/$2\$")"
  eq "$1: no branch, no branch config" "" "$(git -C "$R" for-each-ref --format='%(refname)' "refs/heads/$2*"; git -C "$R" config --get-regexp "^branch\.$2")"
  if iddir "$2"; then nok "$1: no id dir ($(find "$SPOOL_ROOT/$2/" | tr '\n' ' '))"; else ok "$1: no id dir"; fi
}
windows() { tmux -S "$SPOOL_TMUX_SOCKET" list-windows -a -F '#{window_name}' | grep -c "$1"; }

# 1
for lay in plain qualified; do
  id=c-841; [ "$lay" = plain ] || id=c-842
  hubput 2
  sw "$id" "$ASK" SPOOL_DIR_LAYOUT="$lay"
  eq "1. $lay: the hub refuses the lane row: exit 19" 19 "$rc"
  none "1. $lay" "$id"
  has "1. $lay: the REFUSED line says so" "worktree $(wt "$id") and branch $id-lane removed; its window is stopped, the claim on $id released" "$out"
  hubput 0
  sw "$id" "$ASK" SPOOL_DIR_LAYOUT="$lay"
  check "1. $lay: a retry starts with the same id" grep -qE "^$id %[0-9]+$" <<<"$out"
  eq "1. $lay: ... on the same branch name" "$id-lane" "$(git -C "$(wt "$id")" branch --show-current)"
done

# 2
hubput 2; sw c-843
eq "2. hand spawn: exit 19" 19 "$rc"
none "2. hand spawn" c-843
eq "2. ... its window stays" 1 "$(windows c-843)"

# 3
hubput 0; touch "$T_TMP/late"; sw c-844 "$ASK"
eq "3. refused after the lane row: exit 19" 19 "$rc"
none "3. a later refusal" c-844
rm -f "$T_TMP/late"

# 4
kept() {  # NAME ID WHY
  eq "4. $1: exit 19" 19 "$rc"
  check "4. ... the worktree is kept" test -d "$(wt "$2")"
  check "4. ... and its branch" branch "$2-lane"
  check "4. ... and its id, so no new lane takes it over" iddir "$2"
  has "4. ... and the line says why" "KEPT worktree $(wt "$2"), branch $2-lane: $3" "$out"
}
hubput 2 "echo mine >'$(wt c-845)/notes.txt'"; sw c-845 "$ASK"; kept "an untracked file" c-845 "it holds files of its own"
check "4. ... the file is there" test -s "$(wt c-845)/notes.txt"
hubput 2 "echo mine >'$(wt c-846)/x.log'"; sw c-846 "$ASK"; kept "an ignored file" c-846 "it holds files of its own"
hubput 2 "git -C '$(wt c-847)' -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m work"; sw c-847 "$ASK"
kept "a commit" c-847 "the branch moved"

# 5
git -C "$R" branch c-848-lane; hubput 2; sw c-848 "$ASK"
check "5. a branch that was there before stays" branch c-848-lane
check "5. ... the start's own c-848-lane-2 is gone" bash -c '! git -C "$1" show-ref --verify --quiet refs/heads/c-848-lane-2' _ "$R"
git -C "$R" worktree add -q -b c-849-lane "$(wt c-849)" origin/master; sw c-849 "$ASK"
eq "5. a reused worktree: exit 19" 19 "$rc"
check "5. ... it stays, with its branch" bash -c '[ -d "$1" ] && git -C "$1" show-ref --verify --quiet refs/heads/c-849-lane' _ "$(wt c-849)"
mkdir -p "$SPOOL_ROOT/c-850/lifetime"; hubput 0; touch "$T_TMP/late"; sw c-850 "$ASK" SPAWN_REUSE_ID=1
eq "5. a respawn refused: exit 19" 19 "$rc"
check "5. ... its worktree and id dir stay" test -d "$(wt c-850)" -a -d "$SPOOL_ROOT/c-850"
rm -f "$T_TMP/late"; hubput 2; sw auto "$ASK" SPAWN_ID_FIXED=c-851 SPAWN_PLACE_MAP_CMD="cat $T_TMP/map.json"
eq "5. a fixed id refused: exit 19" 19 "$rc"
check "5. ... its worktree and id dir stay" test -d "$(wt c-851)" -a -d "$SPOOL_ROOT/c-851"
hubput 2 "echo '{}' >'$SPOOL_ROOT/c-852/inbox/m.json'"; sw c-852 "$ASK"
check "5. an id dir with a message in it stays" test -s "$SPOOL_ROOT/c-852/inbox/m.json"
has "5. ... and the line says so" "KEPT $SPOOL_ROOT/c-852: it holds a message (inbox/m.json)" "$out"
t_done
