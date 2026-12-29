#!/usr/bin/env bash
# THROWAWAY (SPL-9921): run $MODE in its own systemd scope, sample memory.stat every 0.5 s.
set -uo pipefail
O="$RUNNER_TEMP/m"; mkdir -p "$O"
cat >"$O/cmd.sh" <<'IN'
#!/usr/bin/env bash
. "$1"
shard() { mkdir -p "$RUNNER_TEMP/s$1"; RUNNER_TEMP="$RUNNER_TEMP/s$1" E2E_SHARD="$1/8" bash ../csi-spl-orc/src/bash/scripts/wui-e2e-mock-serve.sh pnpm run test:e2e >"$O/s$1.log" 2>&1; }
case "$MODE" in
  one) shard 1; rc=$? ;;
  two) shard 1 & p=$!; shard 2; a=$?; wait "$p"; rc=$((a + $?)) ;;
  heapcheck) pnpm run check:generate-heap >"$O/s1.log" 2>&1; rc=$? ;;
esac
C=/sys/fs/cgroup$(cut -d: -f3 /proc/self/cgroup)
{ cat "$C/cpu.stat" "$C/memory.peak"; grep full "$C/memory.pressure"; } >"$O/end"
exit "$rc"
IN
export O MODE
export DBUS_SESSION_BUS_ADDRESS=disabled:   # else Chrome moves to its own scope
unset XDG_RUNTIME_DIR
export -p >"$O/env.sh"
t0=$(date +%s)
sudo systemd-run --scope -q --unit=m9921 -p MemoryAccounting=yes --uid="$(id -u)" --gid="$(id -g)" bash "$O/cmd.sh" "$O/env.sh" &
p=$!
C=/sys/fs/cgroup/system.slice/m9921.scope
am=0 fm=0 xm=0 sm=0 bm=0 n=0 ls=0 lm=0
while kill -0 "$p" 2>/dev/null; do
  a=$(awk '$1=="anon"{print $2}' "$C/memory.stat" 2>/dev/null); f=$(awk '$1=="file"{print $2}' "$C/memory.stat" 2>/dev/null)
  ((${a:-0} > am)) && am=$a; ((${f:-0} > fm)) && fm=$f
  h=$(awk '$1=="shmem"{print $2}' "$C/memory.stat" 2>/dev/null); ((${h:-0} + ${a:-0} > sm)) && sm=$((${h:-0} + ${a:-0}))
  x=$(ps -eo cgroup:300=,args= | grep -E '/chrome( |$)|/chrome_crashpad' | grep -v grep | grep -vc 'm9921\.scope'); ((x > xm)) && xm=$x
  b=$(ps -eo args= | grep -E '^/[^ ]*chrome ' | grep -vcE -- '--type=|crashpad')
  ((b > bm)) && bm=$b
  l=$(cut -d' ' -f1 /proc/loadavg); n=$((n + 1))
  read -r ls lm < <(awk -v s="$ls" -v m="$lm" -v l="$l" 'BEGIN{print s+l, (l>m?l:m)}')
  sleep 0.5
done
wait "$p"; rc=$?
awk -v L="$MODE-$REP" -v rc="$rc" -v w=$(($(date +%s) - t0)) -v am="$am" -v fm="$fm" -v bm="$bm" -v xm="$xm" -v sm="$sm" -v s="$ls" -v n="$n" -v lm="$lm" -v nc="$(nproc)" '
  $1=="usage_usec"{c=$2/1e6} NF==1{pk=$1} $1=="full"{split($NF,x,"=");st=x[2]/1e6}
  END{printf "RESULT %s rc=%d wall=%d cpu=%d anon=%.2fG file=%.2fG peak=%.2fG stall=%.1fs browsers_max=%d anon_shmem=%.2fG chrome_outside_scope=%d load_avg=%.1f load_max=%.1f nproc=%d samples=%d\n",L,rc,w,c,am/2^30,fm/2^30,pk/2^30,st,bm,sm/2^30,xm,s/n,lm,nc,n}' "$O/end" | tee -a "$GITHUB_STEP_SUMMARY"
for x in "$O"/s*.log; do echo "== $x"; grep -E 'FLAKY|FAIL |file\(s\)|heap check|^\{"pages' "$x" | tail -25; done
exit 0
