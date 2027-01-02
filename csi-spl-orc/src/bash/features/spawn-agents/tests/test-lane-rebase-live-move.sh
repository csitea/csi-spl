#!/usr/bin/env bash
# test-lane-rebase-live-move.sh — SPL-9520 part 2: with cnf lane_rebase_live 1
#   an idle live agent's branch is moved onto master under its index.lock. One
#   lane per check and per step, its trouble planted at the named step of the
#   tick, so that taking that one line out of the tick turns its case red.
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
# the stub of git, cp, mv and bash: runs the lane's planted command, once, in the lane, at its step
cat >"$T_TMP/stub" <<'EOF'
#!/bin/bash
real=REAL a=" ${0##*/} $* "
if [[ "$a" =~ $W/([a-z]+)[/\ ] ]] && l="${BASH_REMATCH[1]}" && { read -r at; IFS= read -r cmd; } 2>/dev/null <"$EV/$l" && [[ "$a" == *" $at"* ]]; then
  rm "$EV/$l"; pushd "$W/$l" >/dev/null; eval "$cmd"; popd >/dev/null
fi
exec "$real" "$@"
EOF
for c in git cp mv bash; do sed "s|=REAL|=$(command -v "$c")|" "$T_TMP/stub" >"$B/$c"; done; chmod +x "$T_TMP/send" "$B"/*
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
MV='( unset GIT_INDEX_FILE; "$real" update-ref HEAD "$("$real" commit-tree -p HEAD -m agent "HEAD^{tree}")" )'  # takes no index.lock
lane good; lane busy; lane conf; lane context; lane merged; lane readonly
lane untracked "$X" 'echo x >new'; lane edited "$X" 'echo x >>own'; lane committed "$X" 'echo x >c; git add c; git commit -qm c'
lane switched "$X" 'git checkout -qb else'; lane ignored "$X" 'mkdir gen; echo mine >gen/x'
lane tool "$X" '( read -r _ <>"$T_TMP/fifo" ) >/dev/null 2>&1 &'
lane active "$X" 'p="$(awk "/^active/ { print \$3 }" "$SPOOL_ROOT/registry.tsv")"; sed -i "s/^$p .*/$p $NOW/" "$T_TMP/panes"'
lane held cherry 'echo agent >.git/index.lock'; lane disklock 'bash -c set -C' "$FULL"; lane diskcopy cp "$FULL"
lane gitadd 'read-tree -m -u' '( unset GIT_INDEX_FILE; echo a >a; git add a 2>/dev/null; echo "rc=$?" >"$T_TMP/add" )'
lane saved 'read-tree -m -u' 'echo agent >>e'; lane part 'read-tree -m -u' '"$real" show origin/master:e >e; echo "error: unable to write file dir/f" >&2; exit 1'
lane refmoved 'update-ref -m' "$MV"; lane refedit 'update-ref -m' "$MV; echo agent >>e"
lane index 'mv -f' 'echo "mv: no" >&2; exit 1'; lane stuck 'mv -f' ': >.git/refs/heads/stuck-work.lock; exit 1'
echo x >"$W/busy/new"; commit "$W/conf" e lane; commit "$W/context" ctx "$(seq 9 | sed s/5/five/)"; echo gen >"$W/ignored/.git/info/exclude"
git -C "$W/merged" checkout -qb side HEAD~1; commit "$W/merged" side; git -C "$W/merged" checkout -q merged-work; git -C "$W/merged" merge -q --no-ff -m m side
base; chmod 555 "$W/readonly/dir"; touch -d '1 hour ago' "$W/good/e"
commit "$T_TMP/seed" ctx "$(seq 9 | sed s/3/three/)"; commit "$T_TMP/seed" e two; commit "$T_TMP/seed" dir/f two; commit "$T_TMP/seed" gen/x trunk
git -C "$T_TMP/seed" push -q origin master; trunk="$(git -C "$O" rev-parse master)"

tick 0  # the switch is off
says good "its agent is alive (it rebases itself; the tick writes no live lane, SPL-8296)"; says good "behind=4 why=ready"; hasnt "off: no live_rebased" live_rebased "$out"
for n in "${!h0[@]}"; do head_is "$n" "unchanged while off" "${h0[$n]}"; done

tick 1 --dry-run  # a lane that would be rebased counts as rebased, and nothing is written
has "dry run: good would be rebased" "WOULD-REBASE good.fx behind=4" "$out"; has "dry run: the summary counts all but busy" " rebased=22 skipped=1 conflicts=0 " "$out"
for n in "${!h0[@]}"; do head_is "$n" "unchanged by the dry run" "${h0[$n]}"; done

tick 1
says good "REBASED good.fx ${h0[good]:0:10}..$(git -C "$W/good" rev-parse --short=10 HEAD) behind=4"; says gitadd "REBASED"; has "the summary counts them" " rebased=2 skipped=19 conflicts=1 " "$out"; has "live_rebased" " live_rebased=2" "$out"
eq "good: on master, on its branch, clean, its reflog says who" "$trunk good-work  lane-rebase-tick: rebased onto origin/master (SPL-9520)" \
  "$(git -C "$W/good" merge-base HEAD origin/master) $(git -C "$W/good" symbolic-ref --short HEAD) $(git -C "$W/good" status --porcelain) $(git -C "$W/good" reflog -1 --format=%gs)"
eq "gitadd: the agent's git refused meanwhile, its file is kept" "rc=128 ?? a" "$(cat "$T_TMP/add") $(git -C "$W/gitadd" status --porcelain)"
L="read again under its index.lock (not moved, nothing written)"
says busy "may not be moved now: uncommitted changes"; says conf "CONFLICT conf.fx rebase onto origin/master"; hasnt "conf: no note yet" "REBASE-CONFLICT" "$(cat "$T_TMP/sent")"
says untracked "uncommitted changes, $L"; says edited "uncommitted changes, $L"; says tool "a tool runs in it"; says tool "$L"; says active "its agent is not idle (active 0s ago, under 120s), $L"
for n in committed switched; do says $n "its HEAD moved while the tick ran (not moved, nothing written)"; done
for n in context merged; do says $n "the replay does not keep every commit as it was"; done
says held "its index.lock could not be taken"; eq "held: the agent's lock is left" agent "$(cat "$W/held/.git/index.lock")"; rm "$W/held/.git/index.lock"
says disklock "its index.lock could not be taken"; says diskcopy "its index could not be copied"; has "and one PERM" " perms=1 " "$out"; says readonly "PERM readonly.fx move as $(id -un): $W/readonly/dir is not writable"
says ignored "an ignored file is in the way at gen/x"; eq "ignored: the file is kept" mine "$(cat "$W/ignored/gen/x")"
says saved "(git refused the move, nothing written)"; eq "saved: the edit is kept" "one agent" "$(paste -sd' ' "$W/saved/e")"
says part "the move failed at its files: error: unable to write file dir/f (not put back: e)"; says refmoved "the move failed at its branch: "; says refmoved "(put back)"
says refedit "(not put back: ctx,dir/f,e,gen/x)"; eq "refedit: the edit is kept" "two agent" "$(paste -sd' ' "$W/refedit/e")"
says index "the move failed at its index: mv: no (put back)"; says stuck "(not put back: its branch (at "; rm "$W/stuck/.git/refs/heads/stuck-work.lock"
eq "told once each, the three that could not be put back" "part.fx refedit.fx stuck.fx" "$(sed -nE 's/.*--to ([^ ]*) .*REBASE-STOPPED.*/\1/p' "$T_TMP/sent" | sort | paste -sd' ')"
for n in busy conf context merged readonly untracked edited ignored tool active held disklock diskcopy saved part index; do head_is $n unchanged "${h0[$n]}"; done
for n in busy conf context merged readonly untracked edited ignored tool active held disklock diskcopy refmoved index stuck committed switched; do
  eq "$n: no file of the move is there" "" "$(git -C "$W/$n" diff --name-only "${h0[$n]}" -- e ctx dir; git -C "$W/$n" ls-files -- gen)"
done
for n in "${!h0[@]}"; do
  eq "$n: no commit is lost, no lock is left" "" "$(comm -23 <(echo "${p0[$n]}") <(pids "$W/$n"); find "$W/$n/.git" -maxdepth 1 -name '*index*' ! -name index)"
done
eq "no throwaway worktree is left" "" "$(ls -A "$T_TMP/rtmp")"

# the tick is stopped while it holds the lock: its group gets the signal, a git of it leaves its own lock
for c in "term:update-ref -m:TERM" "kill:update-ref -m:KILL" "moved:mv -f:KILL"; do
  IFS=: read -r n at sig <<<"$c"; : >"$SPOOL_ROOT/registry.tsv"; git -C "$T_TMP/seed" reset -q --hard "$trunk"
  lane "$n" "$at" "trap '' TERM; \"\$real\" \"\$@\"; : >.git/lane-rebase-index.lock; kill -$sig 0; exit"; git -C "$W/$n" reset -q --hard "$trunk~1"; commit "$W/$n" own; h0[$n]="$(git -C "$W/$n" rev-parse HEAD)"; p0[$n]="$(pids "$W/$n")"
  tick 1; eq "$n: the lock after SIG$sig" "$([ $sig = TERM ] || echo lane-rebase-tick)" "$(cut -d' ' -f1 "$W/$n/.git/index.lock" 2>/dev/null)"
  [ $sig = KILL ] || { head_is "$n" "is put back" "${h0[$n]}"; eq "$n: its files too" "" "$(git -C "$W/$n" status --porcelain)"; continue; }
  tick 1; says "$n" "WARN $n.fx a killed tick's index.lock is removed"; [ "$n" = moved ] || says "$n" "REBASED $n.fx ${h0[$n]:0:10}"
  eq "$n: moved, clean, no commit lost" "$trunk  ${p0[$n]}" "$(git -C "$W/$n" merge-base HEAD origin/master) $(git -C "$W/$n" status --porcelain) $(pids "$W/$n")"
done
# TERM to the tick alone: its git still writes, so the lock and the undo wait for it
: >"$SPOOL_ROOT/registry.tsv"; lane waits 'read-tree -m -u' 'read -r _ p _ <.git/index.lock; kill -TERM "$p"; for _ in {1..20}; do [ -e .git/index.lock ] || break; sleep 0.05; done; [ -e .git/index.lock ] && echo held >"$T_TMP/waits"'
git -C "$W/waits" reset -q --hard "$trunk~1"; commit "$W/waits" own; h0[waits]="$(git -C "$W/waits" rev-parse HEAD)"; tick 1
eq "waits: the lock is held until its git ended, then all is put back" "held  ${h0[waits]}" "$(cat "$T_TMP/waits") $(git -C "$W/waits" status --porcelain; ls "$W/waits/.git/index.lock" 2>/dev/null) $(git -C "$W/waits" rev-parse HEAD)"
# and the lock of a tick that still runs is not touched
st="$(cat /proc/$$/stat)"; : >"$SPOOL_ROOT/registry.tsv"; lane running; git -C "$W/running" reset -q --hard "$trunk~1"; commit "$W/running" own
echo "lane-rebase-tick $$ $(awk '{ print $20 }' <<<"${st##*) }") x y z" >"$W/running/.git/index.lock"
tick 1; says running "index.lock in progress"; check "running: that lock is left" test -s "$W/running/.git/index.lock"
t_done
