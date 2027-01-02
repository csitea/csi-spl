#!/usr/bin/env bash
# test-lane-rebase-live.sh — SPL-9520: one BEHIND line per live lane behind,
#   why=ready or the first reason; a planted case per reason, each lane left as
#   it was; a lane not behind is not checked; the cost is counted, not timed.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
R="$T_SCRIPTS/lane-rebase-tick.sh"; W="$T_TMP/wt"; O="$T_TMP/origin.git"; t0="$(date +%s)"
export HOME="$T_TMP/home" XDG_CACHE_HOME="$T_TMP/cache" GIT_CONFIG_GLOBAL="$T_TMP/gitconfig" GIT_CONFIG_NOSYSTEM=1 GIT_OPTIONAL_LOCKS=0
export LANE_REBASE_SEND=true LANE_REBASE_FROM=c-001 LANE_REBASE_EVERY_MIN=5 LANE_REBASE_LIVE_IDS="" LANE_REBASE_NOW="$t0" \
  LANE_REBASE_TMPDIR="$T_TMP/rtmp" SPL_GATE_SLOT_DIR="$T_TMP/slots"
mkdir -p "$HOME" "$LANE_REBASE_TMPDIR" "$SPL_GATE_SLOT_DIR" "$W"
g() { git -c init.defaultBranch=master -c user.name=FirstName\ LastName -c user.email=dev@example.com "$@"; }
commit() { echo "$2" >"$1/$2" && g -C "$1" add "$2" && g -C "$1" commit -qm "$2"; }  # DIR FILE
snap() { git -C "$1" rev-parse HEAD; (cd "$1" && find . -type f ! -name FETCH_HEAD -print0 2>/dev/null | sort -z | xargs -0 md5sum 2>&1); }
g init -q --bare "$O"; g clone -q "$O" "$T_TMP/seed" 2>/dev/null
commit "$T_TMP/seed" base && g -C "$T_TMP/seed" push -q origin master
panes=""
lane() {  # NAME [VENDOR [PANE-AGE]]: a live lane NAME.fx (no real seat's id)
  local p="%$((100 + $(wc -l <"$SPOOL_ROOT/registry.tsv")))"
  g clone -q "$O" "$W/$1" && g -C "$W/$1" checkout -qb "$1-work" && commit "$W/$1" own
  printf '%s.fx\t%s\t%s\t%s\t20261225T050000Z\n' "$1" "${2:-agy}" "$p" "$W/$1" >>"$SPOOL_ROOT/registry.tsv"
  panes+="$p:$((t0 - ${3:-600})) "
}
: >"$SPOOL_ROOT/registry.tsv"
for n in ready unstaged staged untracked lock rebase merge pick revert bisect detached check push slot tool call status marker dark darkgpush darkpp unheld; do lane "$n"; done
lane busy agy 10; lane script claude; lane cldir claude; lane clsub claude; lane clold claude; lane clnone claude; lane nopane grok; panes="${panes% * } "
commit "$T_TMP/seed" trunk && g -C "$T_TMP/seed" push -q origin master
lane level  # not behind
g -C "$W/level" push -q origin level-work:review/level && g -C "$W/level" reset -q --hard HEAD~1 && commit "$W/level" own2
for d in "$W"/*; do git -C "$d" fetch -q; done; git -C "$W/level" branch -q -u origin/review/level
echo x >>"$W/unstaged/own"; echo x >>"$W/staged/own"; git -C "$W/staged" add own; : >"$W/untracked/new"
: >"$W/lock/.git/index.lock"; mkdir "$W/rebase/.git/rebase-merge"; : >"$W/bisect/.git/BISECT_LOG"
for x in merge:MERGE pick:CHERRY_PICK revert:REVERT; do git -C "$W/${x%:*}" rev-parse HEAD >"$W/${x%:*}/.git/${x#*:}_HEAD"; done
git -C "$W/detached" checkout -q --detach
mkdir "$W/status/shut" && chmod 000 "$W/status/shut"
st="$(cat /proc/$$/stat)"; st="$(awk '{ print $20 }' <<<"${st##*) }")"
mkdir "$W/check/.git/spl-busy" "$W/marker/.git/spl-busy"
echo "$$ $st self-check" >"$W/check/.git/spl-busy/$$"; echo "1 0 a dead run's" >"$W/marker/.git/spl-busy/1"
echo "$$ $st tester slot.fx $t0 pre-push orc" >"$SPL_GATE_SLOT_DIR/slot-1.who"
ts="$HOME/.claude/projects/$(sed 's/[^A-Za-z0-9]/-/g' <<<"$W/script")/s/subagents"
mkdir -p "$SPOOL_ROOT/dark.fx/lifetime" "$SPOOL_ROOT/push.fx/lifetime/push-master" "$ts"; touch -d "@$((t0 - 10))" "$ts/a.jsonl"
chmod 000 "$SPOOL_ROOT/dark.fx/lifetime"
# sources that are there and cannot be read (takeover r1: W1, W2)
tr_of() { echo "$HOME/.claude/projects/$(sed 's/[^A-Za-z0-9]/-/g' <<<"$W/$1")"; }
for n in cldir clsub clold; do mkdir -p "$(tr_of $n)/s"; touch -d "@$((t0 - 600))" "$(tr_of $n)/b.jsonl"; done
for n in cldir clsub; do touch -d "@$((t0 - 10))" "$(tr_of $n)/s/a.jsonl"; done
touch -d "@$((t0 - 10))" "$(tr_of clsub)/b.jsonl"  # a fresh file beside the shut folder
chmod 000 "$(tr_of cldir)" "$(tr_of clsub)/s"
mkdir "$W/darkgpush/.git/spl-push-master" "$W/unheld/.git/spl-push-master"; : >"$W/unheld/.git/spl-push-master/lock"
: >"$W/darkgpush/.git/spl-push-master/lock"; chmod 000 "$W/darkgpush/.git/spl-push-master"
mkdir -p "$XDG_CACHE_HOME/csi-spl"; pf="$XDG_CACHE_HOME/csi-spl/pre-push.$(printf %s "$W/darkpp" | sha1sum | cut -c1-12).pid"
echo "$$ 1 $st $W/darkpp" >"$pf"; chmod 000 "$pf"
exec 9>"$SPOOL_ROOT/push.fx/lifetime/push-master/lock"; flock 9
# processes: bash children that name themselves (never a copied program), each
# the next one's parent, all but su in the lane; the last one's pid in up.<lane>
mkfifo "$T_TMP/fifo"; cat >"$T_TMP/play" <<'EOF'
d="$1" up="$2" fifo="$3"; printf %s "$4" >/proc/self/comm; [ "$4" = su ] || cd "$d"; shift 4
if [ "$#" -gt 0 ]; then bash "$0" "$d" "$up" "$fifo" "$@" & wait; else echo "$$" >"$up.t"; mv "$up.t" "$up"; read -r _ <>"$fifo"; fi
EOF
play() { bash "$T_TMP/play" "$W/$1" "$T_TMP/up.$1" "$T_TMP/fifo" "${@:2}" 9>&- & until [ -s "$T_TMP/up.$1" ]; do kill -0 $! || break; sleep 0.05; done; }
trap 'printf "\n\n\n\n" 1<>"$T_TMP/fifo"; chmod -R u+rwX "$T_TMP"' EXIT
play ready su agy; play tool su make; play call su agy bash  # the agent alone; its tool; its tool call
SPOOL_AGENT_ID=nopane.fx play "" agy  # alive by its environment, no pane
declare -A was; for d in "$W"/*; do was[$d]="$(snap "$d")"; done
out="$(LANE_REBASE_PANES="$panes" bash "$R" 2>&1)"
why() { has "$1: $2" "BEHIND $1.fx ${3:-$1-work} behind=1 why=$2" "$out"; }
why ready ready; why marker ready; why unstaged "uncommitted changes"; why staged "uncommitted changes"; why untracked "uncommitted changes"
why lock "index.lock in progress"; why rebase "rebase-merge in progress"; why merge "MERGE_HEAD in"; why pick "CHERRY_PICK_HEAD in"
why revert "REVERT_HEAD in"; why bisect "BISECT_LOG in"; why detached "detached HEAD" "(detached)"; why check "its self-check runs (pid $$)"
why push "its land push runs"; why slot "its gate slot is held (pid $$)"; why tool "a tool runs in it (pid $(cat "$T_TMP/up.tool") make)"; why call "a tool runs in it (pid $(cat "$T_TMP/up.call") bash)"
why dark "$SPOOL_ROOT/dark.fx/lifetime could not be read"; why status "its git status could not be read"; why busy "its agent is not idle (active 10s ago, under 120s)"
why script "its agent is not idle (active 10s ago"; why nopane "its idle time could not be read"
for n in cldir clsub; do why $n "its claude transcript could not be read as $(id -un)"; done; for n in clold clnone unheld; do why $n ready; done
why darkgpush "$W/darkgpush/.git/spl-push-master could not be read"; why darkpp "its pre-push pid file could not be read ( as $(id -un))"
has "level is in the tick" "SKIP level.fx" "$out"; hasnt "a lane that is not behind has no line" "BEHIND level.fx" "$out"
for d in "$W"/*; do eq "${d##*/}: HEAD, index, files and git dir unchanged" "${was[$d]}" "$(snap "$d")"; done
mkdir "$T_TMP/cnf"; echo 'env: {box: {lane_rebase_idle_s: soon}}' >"$T_TMP/cnf/all.env.yaml"
dry() { out="$(env LANE_REBASE_PANES="$panes" "$@" bash "$R" --dry-run 2>&1)"; }
dry LANE_REBASE_CNF_DIR="$T_TMP/cnf"
eq "a bad idle time is said once" 1 "$(grep -c "WARN env.box.lane_rebase_idle_s" <<<"$out")"; why busy "its agent is not idle (active 10s ago, under 120s)"
B="$T_TMP/bin"; mkdir "$B" "$T_TMP/slots2"; printf '#!/bin/sh\nexit 1\n' >"$B/ps"; chmod +x "$B/ps"; dry PATH="$B:$PATH"; why ready "its processes could not be read as $(id -un)"
echo x >"$T_TMP/slots2/slot-1.who"; chmod 000 "$T_TMP/slots2/slot-1.who"; dry SPL_GATE_SLOT_DIR="$T_TMP/slots2"; why ready "a gate slot could not be read"
chmod 600 "$T_TMP/slots2/slot-1.who"; for m in 000 400; do chmod $m "$T_TMP/slots2"; dry SPL_GATE_SLOT_DIR="$T_TMP/slots2"; why ready "a gate slot could not be read ($T_TMP/slots2)"; done
stub() { printf '#!/bin/bash\nreal=%s\n%s\n' "$(command -v "$1")" "$2" >"$B/$1"; chmod +x "$B/$1"; }
# shellcheck disable=SC2016 # the stubs expand them
{
  stub ps '"$real" "$@" | sed "/^ *1 /d"'; dry PATH="$B:$PATH"; why ready "its processes could not be read as"; rm "$B/ps"  # hidepid
  stub grep '[ "${!#}" = /proc/locks ] && exit 2; exec "$real" "$@"'; dry PATH="$B:$PATH"; why unheld "its land push runs"; rm "$B/grep"
  stub find '"$real" "$@"; [[ "$1" != */.claude/* ]] || { echo "find: x: No such file or directory" >&2; exit 1; }'
  dry PATH="$B:$PATH"; why clold ready; rm "$B/find"  # a folder that went while it was read
  stub sudo 'shift 3; exec "$@"'; stub getent 'echo "$2:x:1:1:::/bin/sh"'; dry PATH="$B:$PATH" SPOOL_AGENT_USER=ghost; why clold "its claude transcript could not be read as ghost"
  stub stat '[ "$2" != %U ] || { echo "$OWNER"; exit; }; exec "$real" "$@"'; dry PATH="$B:$PATH" OWNER=ghost; why clold "its pre-push pid file could not be read (: ghost has no home)"
  rm "$B/getent"; stub sudo 'echo "sudo: a password is required" >&2; exit 1'; dry PATH="$B:$PATH" OWNER=daemon; why clold "its pre-push pid file could not be read ( as daemon)"
  rm "$B/stat" "$B/sudo"; stub tmux 'echo "error connecting to s ($TM)" >&2; exit 1'
  for m in "Permission denied:the tmux panes could not be read" "No such file or directory:ready"; do
    out="$(env -u LANE_REBASE_PANES TM="${m%%:*}" PATH="$B:$PATH" bash "$R" --dry-run 2>&1)"; why clold "${m#*:}"
  done
}

# the cost, counted by stubs: 20 live lanes, 1 behind, then 2
: >"$SPOOL_ROOT/registry.tsv"; panes=""
for n in $(seq 20); do lane "n$n"; done
for c in awk cat cut find flock git grep id ps readlink realpath sed sort stat tail tmux tr yq; do
  [ "$c" = tmux ] && x='printf "%s\n" "$PANES"' || x="exec $(command -v "$c" || echo false) \"\$@\""
  printf '#!/bin/bash\necho "%s $*" >>"%s"\n%s\n' "$c" "$T_TMP/ran" "$x" >"$B/$c"; chmod +x "$B/$c"
done
count() {
  for n in $(seq "$1"); do git -C "$W/n$n" reset -q --hard origin/master~1; commit "$W/n$n" own; done; : >"$T_TMP/ran"
  out="$(PANES="$(tr ' :' '\n ' <<<"$panes")" PATH="$B:$PATH" bash "$R" --dry-run 2>&1)"
  echo "cost: 20 live lanes, $1 behind: $(wc -l <"$T_TMP/ran") processes"
  eq "$1 behind: $1 lines" "$1" "$(grep -c '^BEHIND .* why=ready$' <<<"$out")"
  eq "$1 behind: $1 git status, panes, process table and cwds read once" "$1 1 1 1" \
    "$(for x in '^git .* status ' '^tmux .*list-panes' '^ps ' '^find /proc .*-lname'; do grep -cE -- "$x" "$T_TMP/ran"; done | paste -sd' ')"
}
count 1; count 2
t_done
