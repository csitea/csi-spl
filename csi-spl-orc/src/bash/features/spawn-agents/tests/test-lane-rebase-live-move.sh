#!/usr/bin/env bash
# test-lane-rebase-live-move.sh — SPL-9520 part 2: with cnf lane_rebase_live 1
#   every check of an idle live lane is read again under its index.lock (the
#   move itself is the next part). One lane per check, its trouble planted at the
#   named step of the tick: taking that one line out turns its case red.
# shellcheck disable=SC2016 # the stub expands the planted commands
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
R="$T_SCRIPTS/lane-rebase-tick.sh"; O="$T_TMP/origin.git"; B="$T_TMP/bin"; NOW="$(date +%s)"
export NOW T_TMP W="$T_TMP/wt" EV="$T_TMP/ev" HOME="$T_TMP/home" XDG_CACHE_HOME="$T_TMP/cache" GIT_CONFIG_GLOBAL="$T_TMP/gitconfig" GIT_CONFIG_NOSYSTEM=1
export LANE_REBASE_SEND="$T_TMP/send" LANE_REBASE_FROM=c-001 LANE_REBASE_LIVE_IDS="" LANE_REBASE_EVERY_MIN=5 \
  LANE_REBASE_TMPDIR="$T_TMP/rtmp" SPL_GATE_SLOT_DIR="$T_TMP/slots" LANE_REBASE_CNF_DIR="$T_TMP/cnf"
mkdir -p "$HOME" "$T_TMP/rtmp" "$T_TMP/slots" "$T_TMP/cnf" "$W" "$EV" "$B"
printf '[user]\nname = FirstName LastName\nemail = dev@example.com\n[init]\ndefaultBranch = master\n' >"$GIT_CONFIG_GLOBAL"
printf '#!/bin/bash\necho "$*" >>"$T_TMP/sent"\n' >"$T_TMP/send"; printf '#!/bin/bash\ncat "$T_TMP/panes"\n' >"$B/tmux"
# the stub of git and bash: runs the lane's planted command, once, in the lane, at its step
cat >"$T_TMP/stub" <<'EOF'
#!/bin/bash
real=REAL a=" ${0##*/} $* "
if [[ "$a" =~ $W/([a-z]+)[/\ ] ]] && l="${BASH_REMATCH[1]}" && { read -r at; IFS= read -r cmd; } 2>/dev/null <"$EV/$l" && [[ "$a" == *" $at"* ]]; then
  rm "$EV/$l"; pushd "$W/$l" >/dev/null; eval "$cmd"; popd >/dev/null
fi
exec "$real" "$@"
EOF
for c in git bash; do sed "s|=REAL|=$(command -v "$c")|" "$T_TMP/stub" >"$B/$c"; done; chmod +x "$T_TMP/send" "$B"/*
: >"$T_TMP/sent"; : >"$T_TMP/panes"; : >"$SPOOL_ROOT/registry.tsv"; mkfifo "$T_TMP/fifo"; declare -A h0=() p0=()
trap 'printf "\n\n" 1<>"$T_TMP/fifo"; chmod -R u+rwX "$T_TMP"; rm -rf "$T_TMP"' EXIT
commit() { mkdir -p "$(dirname "$1/$2")"; echo "${3:-$2}" >"$1/$2"; git -C "$1" add "$2"; git -C "$1" commit -qm "$2"; }  # DIR FILE [TEXT]
pids() { git -C "$1" log -p --no-merges origin/master..HEAD | git patch-id --stable | cut -d' ' -f1 | sort; }
lane() {  # NAME [STEP COMMAND]: a live idle lane; COMMAND runs in it right before the tick's STEP
  local p="%$((100 + $(wc -l <"$T_TMP/panes")))"
  git clone -q "$O" "$W/$1"; git -C "$W/$1" checkout -qb "$1-work"; commit "$W/$1" own; commit "$W/$1" own2
  printf '%s.fx\tagy\t%s\t%s\t20261225T050000Z\n' "$1" "$p" "$W/$1" >>"$SPOOL_ROOT/registry.tsv"; echo "$p $((NOW - 600))" >>"$T_TMP/panes"
  [ -z "${2:-}" ] || printf '%s\n%s\n' "$2" "$3" >"$EV/$1"
}
base() { for d in "$W"/*; do h0[${d##*/}]="$(git -C "$d" rev-parse HEAD)"; p0[${d##*/}]="$(pids "$d")"; done; }
tick() { NOW=$((NOW + 300)); echo "env: {box: {lane_rebase_idle_s: 120, lane_rebase_live: $1}}" >"$T_TMP/cnf/all.env.yaml"; out="$(LANE_REBASE_NOW="$NOW" PATH="$B:$PATH" setsid -w "$BASH" "$R" "${@:2}" 2>&1)"; }
says() { has "$1: $2" "$2" "$(grep -E "^[A-Z]+ $1\.fx " <<<"$out")"; }
head_is() { eq "$1: HEAD $2" "$3" "$(git -C "$W/$1" rev-parse HEAD)"; }

git init -q --bare "$O"; git clone -q "$O" "$T_TMP/seed" 2>/dev/null
commit "$T_TMP/seed" ctx "$(seq 9)"; commit "$T_TMP/seed" e one; commit "$T_TMP/seed" dir/f one; git -C "$T_TMP/seed" push -q origin master
X='worktree add' FULL="trap '' XFSZ; ulimit -f 0"  # the replay; a full disk for this one process
lane good; lane busy; lane conf; lane context; lane merged; lane readonly
lane untracked "$X" 'echo x >new'; lane edited "$X" 'echo x >>own'; lane committed "$X" 'echo x >c; git add c; git commit -qm c'
lane switched "$X" 'git checkout -qb else'; lane ignored "$X" 'mkdir gen; echo mine >gen/x'
lane tool "$X" '( read -r _ <>"$T_TMP/fifo" ) >/dev/null 2>&1 &'
lane active "$X" 'p="$(awk "/^active/ { print \$3 }" "$SPOOL_ROOT/registry.tsv")"; sed -i "s/^$p .*/$p $NOW/" "$T_TMP/panes"'
lane held cherry 'echo agent >.git/index.lock'; lane disklock 'bash -c set -C' "$FULL"
lane gitadd ls-tree '( echo a >a; git add a 2>/dev/null; echo "rc=$?" >"$T_TMP/add" )'
echo x >"$W/busy/new"; commit "$W/conf" e lane; commit "$W/context" ctx "$(seq 9 | sed s/5/five/)"; echo gen >"$W/ignored/.git/info/exclude"
git -C "$W/merged" checkout -qb side HEAD~1; commit "$W/merged" side; git -C "$W/merged" checkout -q merged-work; git -C "$W/merged" merge -q --no-ff -m m side
base; chmod 555 "$W/readonly/dir"
commit "$T_TMP/seed" ctx "$(seq 9 | sed s/3/three/)"; commit "$T_TMP/seed" e two; commit "$T_TMP/seed" dir/f two; commit "$T_TMP/seed" gen/x trunk
git -C "$T_TMP/seed" push -q origin master; trunk="$(git -C "$O" rev-parse master)"

tick 0  # the switch is off
says good "its agent is alive (it rebases itself; the tick writes no live lane, SPL-8296)"; says good "behind=4 why=ready"; hasnt "off: no lock is asked for" index.lock "$out"
for n in "${!h0[@]}"; do head_is "$n" "unchanged while off" "${h0[$n]}"; done

tick 1 --dry-run  # a lane that would be rebased counts as rebased, and nothing is written
has "dry run: good would be rebased" "WOULD-REBASE good.fx behind=4" "$out"; has "dry run: the summary counts all but busy" " rebased=15 skipped=1 conflicts=0 " "$out"
for n in "${!h0[@]}"; do head_is "$n" "unchanged by the dry run" "${h0[$n]}"; done

tick 1
for n in good gitadd; do says $n "ready under its index.lock for ${h0[$n]:0:10}.."; done; has "the summary counts them" " rebased=0 skipped=14 conflicts=1 " "$out"
eq "gitadd: the agent's git refused meanwhile, its file is kept" "rc=128 ?? a" "$(cat "$T_TMP/add") $(git -C "$W/gitadd" status --porcelain)"
L="read again under its index.lock (not moved, nothing written)"
says busy "may not be moved now: uncommitted changes"; says conf "CONFLICT conf.fx rebase onto origin/master"; hasnt "conf: no note yet" "REBASE-CONFLICT" "$(cat "$T_TMP/sent")"
says untracked "uncommitted changes, $L"; says edited "uncommitted changes, $L"; says tool "a tool runs in it"; says tool "$L"; says active "its agent is not idle (active 0s ago, under 120s), $L"
for n in committed switched; do says $n "its HEAD moved while the tick ran (not moved, nothing written)"; done
for n in context merged; do says $n "the replay does not keep every commit as it was"; done
says held "its index.lock could not be taken"; eq "held: the agent's lock is left" agent "$(cat "$W/held/.git/index.lock")"; rm "$W/held/.git/index.lock"
says disklock "its index.lock could not be taken"; has "and one PERM" " perms=1" "$out"; says readonly "PERM readonly.fx move as $(id -un): $W/readonly/dir is not writable"
says ignored "an ignored file is in the way at gen/x"; eq "ignored: the file is kept" mine "$(cat "$W/ignored/gen/x")"
for n in busy conf context merged readonly untracked edited ignored tool active held disklock good gitadd; do head_is $n unchanged "${h0[$n]}"; done
for n in busy conf context merged readonly untracked edited ignored tool active held disklock good gitadd committed switched; do
  eq "$n: no file of the move is there" "" "$(git -C "$W/$n" diff --name-only "${h0[$n]}" -- e ctx dir; git -C "$W/$n" ls-files -- gen)"
done
for n in "${!h0[@]}"; do
  eq "$n: no commit is lost, no lock is left" "" "$(comm -23 <(echo "${p0[$n]}") <(pids "$W/$n"); find "$W/$n/.git" -maxdepth 1 -name '*index*' ! -name index)"
done
eq "no throwaway worktree is left" "" "$(ls -A "$T_TMP/rtmp")"

# the tick is stopped while it holds the lock: its group gets the signal
for c in TERM KILL; do
  n="${c,,}"; : >"$SPOOL_ROOT/registry.tsv"; lane "$n" ls-tree "trap '' TERM; kill -$c 0"
  git -C "$W/$n" reset -q --hard "$trunk~1"; commit "$W/$n" own; h0[$n]="$(git -C "$W/$n" rev-parse HEAD)"
  tick 1; eq "$n: the lock after SIG$c" "$([ $c = TERM ] || echo lane-rebase-tick)" "$(cut -d' ' -f1 "$W/$n/.git/index.lock" 2>/dev/null)"
done
tick 1; says kill "WARN kill.fx a killed tick's index.lock is removed"; says kill "ready under its index.lock"; head_is kill unchanged "${h0[kill]}"
# and the lock of a tick that still runs is not touched
st="$(cat /proc/$$/stat)"; : >"$SPOOL_ROOT/registry.tsv"; lane running; git -C "$W/running" reset -q --hard "$trunk~1"; commit "$W/running" own
echo "lane-rebase-tick $$ $(awk '{ print $20 }' <<<"${st##*) }") x y z" >"$W/running/.git/index.lock"
tick 1; says running "index.lock in progress"; check "running: that lock is left" test -s "$W/running/.git/index.lock"
t_done
