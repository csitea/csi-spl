#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-6833. A make do-tf-* target first checks that a name resolves
#          inside the tf-runner (do_check_tf_runner_dns, prerequisite
#          tf-runner-dns of src/make/tf-tasks.func.mk):
#            1. fails, then resolves -> one restart, the target runs, rc 0
#            2. fails twice          -> one restart, FATAL, rc != 0, no target
#            3. fails, terraform runs in it -> no restart, FATAL, rc != 0
#            4. fails, process table unreadable -> no restart, rc != 0
#            5. resolves             -> no restart, the target runs, rc 0
#            6. every tf-tasks target whose recipe enters the tf-runner lists
#               the prerequisite
#            7. fails, another holder has the box's restart lock (SPL-6840)
#               -> no restart, FATAL, rc != 0, no target
#            8. a target is inside the tf-runner (its docker exec holds the
#               shared lock, TF_RUNNER_LOCKED) while a second target's check
#               fails -> no restart, FATAL, rc != 0; CONTROL: the first
#               target without the shared lock -> the second restarts
#            9. every docker exec of tf-tasks.func.mk, and the PLAN_REF path,
#               runs under $(TF_RUNNER_LOCKED)
#           10. SPL-6854: make do-generate-config-for-step is in its
#               conf-validator / tpl-gen exec (under the shared lock) while a
#               target's check fails -> no restart, FATAL, rc != 0; CONTROL:
#               without the shared lock -> it restarts
#           11. SPL-6854: do_tf_import_existing is in its exec into the
#               runner (under the shared lock): the same, with its CONTROL
#           12. both docker execs of generate-config-for-step.func.mk sit in
#               ONE recipe shell after ONE shared flock (SPL-6920), no
#               per-exec $(TF_RUNNER_LOCKED); do_tf_import_existing under
#               _tf_import_under_lock
#           13. SPL-6920: make do-generate-config-for-step takes the restart
#               lock ONCE (a counting flock seam) and both execs see the
#               SAME holder in /proc/locks: one span, no gap a restart can
#               take between the conf-validator and the tpl-gen
#           14. SPL-6920: the lock held exclusive past TF_RUNNER_LOCK_WAIT_S
#               -> recipe rc 75, no exec; the conf-validator refusing ->
#               its refusal text, recipe rc 1, no tpl-gen
#          The REAL make targets run (make -f tf-tasks.func.mk); docker, ./run
#          and resolve-oap are stubs: no real container is touched.
# Red control: on a tree without the guard, case 1 runs the target with no
#          restart (the plan then fails on the stale resolver): rc != 0 here.
#          Without the lock (_dns_restart_lock_take returning 0 at once),
#          case 7 restarts: rc != 0 here. On the per-exec recipe (two
#          $(TF_RUNNER_LOCKED) lines, before SPL-6920) case 13 counts 2
#          flocks and 2 holders: rc != 0 here.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck disable=SC1091
source "$TEST_DIR/wait-event.inc.sh"
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
MK="$PROJ_ROOT/src/make/tf-tasks.func.mk"
GEN_MK="$PROJ_ROOT/src/make/generate-config-for-step.func.mk"
IMPORT_SH="$PROJ_ROOT/src/bash/run/tf-import-existing.func.sh"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/orc/lib/bash/funcs"

# docker stub: every call is logged; getent pops RESOLVE_SEQ (ok|fail, the
# last token repeats); top prints the init (pid 100), its sleep and, with
# BUSY_COMM set, an exec session; TOP_FAIL=1 makes top fail.
cat >"$work/bin/docker" <<'STUB'
#!/usr/bin/env bash
echo "docker $*" >>"$DOCKER_LOG"
case "$1" in
  info) exit 0 ;;
  ps) echo con-t-t-tf-runner; exit 0 ;;
  inspect)
    case "${3:-}" in
      '{{.State.Running}}') echo true ;;
      '{{.State.Pid}}') echo 100 ;;
    esac
    exit 0 ;;
  restart) echo "RESTART $2" >>"$EVENTS"; exit 0 ;;
  top)
    [[ "${TOP_FAIL:-0}" == 1 ]] && exit 1
    printf 'PID PPID COMMAND\n100 50 bash\n101 100 sleep\n'
    [[ -n "${BUSY_COMM:-}" ]] && printf '202 77 %s\n' "$BUSY_COMM"
    exit 0 ;;
  exec)
    shift
    while [[ "$1" == -e ]]; do shift 2; done
    con="$1"; shift
    # LOCK_PROBE=<lock file>: log the holder(s) of the lock while this exec
    # runs, from /proc/locks (owner pid of each FLOCK on that inode)
    if [[ -n "${LOCK_PROBE:-}" ]]; then
      ino=$(stat -c %i "$LOCK_PROBE")
      echo "EXEC $con holders=$(awk -v i=":$ino" '$2=="FLOCK" && substr($6,length($6)-length(i)+1)==i {print $5}' /proc/locks | sort -u | paste -sd,)" >>"$EVENTS"
    fi
    [[ "$con" == *-conf-validator && -n "${VALIDATE_RC:-}" ]] && exit "$VALIDATE_RC"
    if [[ "$1" == getent ]]; then
      read -r -a seq <"$RESOLVE_SEQ"
      tok="${seq[0]}"
      (( ${#seq[@]} > 1 )) && echo "${seq[*]:1}" >"$RESOLVE_SEQ"
      echo "RESOLVE $tok" >>"$EVENTS"
      [[ "$tok" == ok ]]; exit $?
    fi
    [[ "$1" == ./run ]] && echo "TARGET $*" >>"$EVENTS"
    # HOLD=<path>: play a long apply: say it started, stay until released
    if [[ -n "${HOLD:-}" ]]; then
      : >"$HOLD.started"
      while [[ ! -e "$HOLD.release" ]]; do sleep 0.1; done
    fi
    exit 0 ;;
esac
exit 0
STUB
chmod +x "$work/bin/docker"

# ./run stub: do_check_tf_runner_dns is the real action; any other action is
# a no-op (do-provision's own host-side checks are not under test here).
cat >"$work/orc/run" <<STUB
#!/usr/bin/env bash
do_log() { echo "\$*" | tee -a "\$EVENTS"; }
sleep() { :; }
[[ "\$2" == do_check_tf_runner_dns ]] || exit 0
source "$PROJ_ROOT/src/bash/run/check-tf-runner-dns.func.sh"
do_check_tf_runner_dns
STUB
chmod +x "$work/orc/run"
echo 'do_resolve_oap() { printf -v "$1" t; export "$1"; }' \
  >"$work/orc/lib/bash/funcs/resolve-oap.func.sh"
printf 'include %s\ninclude %s\ninclude %s\ndo-spl-merged-cnf: ;\n' \
  "$PROJ_ROOT/lib/make/demand-var.func.mk" "$MK" "$GEN_MK" >"$work/orc/Makefile"

# run_target <target> <resolve seq> [VAR=value ...] -> rc; events in $work/events
run_target() {
  local target="$1" seq="$2"; shift 2
  : >"$work/events"; : >"$work/docker.log"
  echo "$seq" >"$work/seq"
  env -u SKIP_CONTAINER_DNS_CHECK -u PLAN_REF \
    PATH="$work/bin:$PATH" DOCKER_LOG="$work/docker.log" EVENTS="$work/events" \
    RESOLVE_SEQ="$work/seq" CON_TF_RUNNER=con-t-t-tf-runner DNS_CHECK_FORCE_HOST=1 \
    TF_RUNNER_RESTART_LOCK="$work/lock/tf-runner-restart.lock" \
    "$@" \
    make -s -C "$work/orc" "$target" ENV=dev STEP=001-x >"$work/out" 2>&1
}
count() { grep -c "^$1" "$work/events"; }

run_target do-tf-plan "fail ok"; rc=$?
[[ $rc == 0 && $(count RESTART) == 1 && $(count TARGET) == 1 ]] \
  && pass "1 fails then resolves: one restart, the plan runs, rc 0" \
  || fail "1 fails then resolves: want rc 0 / 1 restart / 1 target, got rc $rc / $(count RESTART) / $(count TARGET): $(cat "$work/out")"

run_target do-tf-plan "fail fail"; rc=$?
[[ $rc != 0 && $(count RESTART) == 1 && $(count TARGET) == 0 ]] \
  && pass "2 fails twice: one restart, no plan, rc $rc" \
  || fail "2 fails twice: want rc!=0 / 1 restart / 0 target, got rc $rc / $(count RESTART) / $(count TARGET)"
grep -q '^FATAL con-t-t-tf-runner still cannot resolve oauth2.googleapis.com after a restart' "$work/events" \
  && pass "2 fails twice: one FATAL line" || fail "2 fails twice: FATAL line missing: $(cat "$work/events")"

run_target do-provision "fail ok" BUSY_COMM=terraform; rc=$?
[[ $rc != 0 && $(count RESTART) == 0 && $(count TARGET) == 0 ]] \
  && pass "3 terraform runs: no restart, no apply, rc $rc" \
  || fail "3 terraform runs: want rc!=0 / 0 restart / 0 target, got rc $rc / $(count RESTART) / $(count TARGET)"
grep -q '^FATAL con-t-t-tf-runner cannot resolve oauth2.googleapis.com and is busy (terraform)' "$work/events" \
  && pass "3 terraform runs: FATAL names the busy process" || fail "3 terraform runs: FATAL line missing: $(cat "$work/events")"

run_target do-tf-plan "fail ok" TOP_FAIL=1; rc=$?
[[ $rc != 0 && $(count RESTART) == 0 && $(count TARGET) == 0 ]] \
  && pass "4 process table unreadable: no restart, rc $rc" \
  || fail "4 process table unreadable: want rc!=0 / 0 restart, got rc $rc / $(count RESTART)"
grep -q 'is busy (process table unreadable)' "$work/events" \
  && pass "4 process table unreadable: FATAL says so" || fail "4 process table unreadable: FATAL line missing: $(cat "$work/events")"

run_target do-tf-state-list "ok"; rc=$?
[[ $rc == 0 && $(count RESTART) == 0 && $(count TARGET) == 1 ]] \
  && pass "5 resolves: no restart, the target runs" \
  || fail "5 resolves: want rc 0 / 0 restart / 1 target, got rc $rc / $(count RESTART) / $(count TARGET)"

# 7: a concurrent holder of the restart lock (another restart, or a terraform
# target that takes it): the runner is idle, yet nothing is restarted.
mkdir -p "$work/lock"
exec {held}>>"$work/lock/tf-runner-restart.lock"
flock -n "$held" || fail "7 setup: could not take the lock"
run_target do-tf-plan "fail ok" {held}>&-; rc=$?
exec {held}>&-
[[ $rc != 0 && $(count RESTART) == 0 && $(count TARGET) == 0 ]] \
  && pass "7 lock held: no restart, no plan, rc $rc" \
  || fail "7 lock held: want rc!=0 / 0 restart / 0 target, got rc $rc / $(count RESTART) / $(count TARGET)"
grep -q '^FATAL con-t-t-tf-runner cannot resolve oauth2.googleapis.com and is locked (' "$work/events" \
  && pass "7 lock held: FATAL names the lock" || fail "7 lock held: FATAL line missing: $(cat "$work/events")"
run_target do-tf-plan "fail ok"; rc=$?
[[ $rc == 0 && $(count RESTART) == 1 ]] \
  && pass "7 lock released: the next run restarts" \
  || fail "7 lock released: want rc 0 / 1 restart, got rc $rc / $(count RESTART)"

# 8: target A (do-tf-plan) is inside the runner, its docker exec under the
# shared lock; target B's check then fails and must not restart. $1 = the
# lock path A runs with; prints B's rc, B's events in $work/events.
# run_beside <lock> <cmd...>: the same with any A (cases 10, 11).
run_beside_apply() {
  run_beside "$1" make -s -C "$work/orc" do-tf-plan ENV=dev STEP=001-x
}
run_beside() {
  local a_lock="$1" rc
  shift
  mkdir -p "$work/a"; rm -f "$work/a/hold.started" "$work/a/hold.release"
  echo ok >"$work/a/seq"; : >"$work/a/events"
  env -u SKIP_CONTAINER_DNS_CHECK -u PLAN_REF \
    PATH="$work/bin:$PATH" DOCKER_LOG="$work/a/docker.log" EVENTS="$work/a/events" \
    RESOLVE_SEQ="$work/a/seq" CON_TF_RUNNER=con-t-t-tf-runner DNS_CHECK_FORCE_HOST=1 \
    TF_RUNNER_RESTART_LOCK="$a_lock" HOLD="$work/a/hold" \
    "$@" >"$work/a/out" 2>&1 &
  local a_pid=$!
  wait_event 30 test -e "$work/a/hold.started" || fail "8 setup: target A never entered the runner: $(cat "$work/a/out")"
  run_target do-tf-plan "fail ok"; rc=$?
  : >"$work/a/hold.release"
  wait "$a_pid" || fail "8 target A failed: $(cat "$work/a/out")"
  echo "$rc"
}
rm -f "$work/lock/tf-runner-restart.lock"
rc=$(run_beside_apply "$work/lock/tf-runner-restart.lock")
[[ $rc != 0 && $(count RESTART) == 0 && $(count TARGET) == 0 ]] \
  && pass "8 a target runs under the shared lock: no restart, rc $rc" \
  || fail "8 a target runs under the shared lock: want rc!=0 / 0 restart / 0 target, got rc $rc / $(count RESTART) / $(count TARGET)"
grep -q '^FATAL con-t-t-tf-runner cannot resolve oauth2.googleapis.com and is locked (' "$work/events" \
  && pass "8 FATAL names the lock" || fail "8 FATAL line missing: $(cat "$work/events")"
# CONTROL: A with no readable lock file (its dir cannot be made) runs unlocked
rc=$(run_beside_apply /proc/no-such-dir/tf-runner-restart.lock)
[[ $rc == 0 && $(count RESTART) == 1 ]] \
  && pass "CONTROL: 8 without the shared lock the running target is cut (1 restart)" \
  || fail "CONTROL: 8 without the shared lock: want rc 0 / 1 restart, got rc $rc / $(count RESTART)"

# 10: make do-generate-config-for-step (conf-validator, then tpl-gen) is A.
# The lock file exists (any check on the box creates it, and it stays).
gen_a=(make -s -C "$work/orc" do-generate-config-for-step ENV=dev ORG=t APP=t STEP=001-x)
: >>"$work/lock/tf-runner-restart.lock"
rc=$(run_beside "$work/lock/tf-runner-restart.lock" "${gen_a[@]}")
[[ $rc != 0 && $(count RESTART) == 0 && $(count TARGET) == 0 && $(count FATAL) == 1 ]] \
  && pass "10 conf-validator / tpl-gen exec under the shared lock: no restart, one FATAL, rc $rc" \
  || fail "10 generate-config beside: want rc!=0 / 0 restart / 0 target / 1 FATAL, got rc $rc / $(count RESTART) / $(count TARGET) / $(count FATAL): $(cat "$work/events")"
grep -q 'con-t-t-tpl-gen /bin/bash' "$work/a/docker.log" \
  && pass "10 both generate-config execs ran" || fail "10 tpl-gen exec missing: $(cat "$work/a/docker.log")"
rc=$(run_beside /proc/no-such-dir/tf-runner-restart.lock "${gen_a[@]}")
[[ $rc == 0 && $(count RESTART) == 1 ]] \
  && pass "CONTROL: 10 without the shared lock the running tpl-gen is cut (1 restart)" \
  || fail "CONTROL: 10 without the shared lock: want rc 0 / 1 restart, got rc $rc / $(count RESTART)"

# 11: do_tf_import_existing is A (its first exec, the state list, holds);
# no lock file yet: the action creates it, as no prerequisite runs first.
imp_a=(env ENV=dev STEP=040-cloud-sql-postgres bash -c \
  'do_log() { echo "$*"; }; source "$1"; do_tf_import_existing' _ "$IMPORT_SH")
rm -f "$work/lock/tf-runner-restart.lock"
rc=$(run_beside "$work/lock/tf-runner-restart.lock" "${imp_a[@]}")
[[ $rc != 0 && $(count RESTART) == 0 && $(count TARGET) == 0 && $(count FATAL) == 1 ]] \
  && pass "11 do_tf_import_existing exec under the shared lock: no restart, one FATAL, rc $rc" \
  || fail "11 import beside: want rc!=0 / 0 restart / 0 target / 1 FATAL, got rc $rc / $(count RESTART) / $(count TARGET) / $(count FATAL): $(cat "$work/events")"
grep -q '^040-cloud-sql-postgres dev: imported=0 skipped=0 failed=4' "$work/a/out" \
  && pass "11 the imports ran to the end" || fail "11 import A: $(cat "$work/a/out")"
rc=$(run_beside /proc/no-such-dir/tf-runner-restart.lock "${imp_a[@]}")
[[ $rc == 0 && $(count RESTART) == 1 ]] \
  && pass "CONTROL: 11 without the shared lock the running import is cut (1 restart)" \
  || fail "CONTROL: 11 without the shared lock: want rc 0 / 1 restart, got rc $rc / $(count RESTART)"

# 12: the static twin of 9 for the two SPL-6854 callers: one shared flock,
# then both execs, every line but the last continued (one recipe shell).
gen_execs=$(grep -cP '^\t.*docker exec' "$GEN_MK")
gen_flock=$(grep -cP '^\t.*flock -s -w \$\(TF_RUNNER_LOCK_WAIT_S\) -E 75 9 ' "$GEN_MK")
gen_per_exec=$(grep -cF '$(TF_RUNNER_LOCKED)' "$GEN_MK")
gen_open=$(awk '/^do-generate-config-for-step:/{r=1;next} r&&/^\t/{if ($0 !~ /\\$/) u++} END{print u+0}' "$GEN_MK")
[[ $gen_execs == 2 && $gen_flock == 1 && $gen_open == 1 ]] \
  && ! grep -qP '^\t.*\$\(TF_RUNNER_LOCKED\)' "$GEN_MK" \
  && grep -qF '_tf_import_under_lock _tf_import_existing_rows' "$IMPORT_SH" \
  && pass "12 both generate-config execs run in one shell after one shared flock, the imports under _tf_import_under_lock" \
  || fail "12 generate-config execs $gen_execs, flocks $gen_flock, unjoined recipe lines $gen_open, TF_RUNNER_LOCKED mentions $gen_per_exec (or the import not under _tf_import_under_lock)"

# 13: one lock span over both execs. A flock seam on PATH counts the takes;
# the docker stub logs the lock's holders (LOCK_PROBE) at each exec.
real_flock=$(command -v flock)
mkdir -p "$work/fbin"
printf '#!/usr/bin/env bash\necho "FLOCK $*" >>"$EVENTS"\nexec %q "$@"\n' "$real_flock" >"$work/fbin/flock"
chmod +x "$work/fbin/flock"
: >>"$work/lock/tf-runner-restart.lock"
gen_run() {
  : >"$work/events"; : >"$work/docker.log"
  env -u SKIP_CONTAINER_DNS_CHECK -u PLAN_REF \
    PATH="$work/fbin:$work/bin:$PATH" DOCKER_LOG="$work/docker.log" EVENTS="$work/events" \
    TF_RUNNER_RESTART_LOCK="$work/lock/tf-runner-restart.lock" "$@" \
    make -s -C "$work/orc" do-generate-config-for-step ENV=dev ORG=t APP=t STEP=001-x >"$work/out" 2>&1
}
gen_run LOCK_PROBE="$work/lock/tf-runner-restart.lock"; rc=$?
holders=$(sed -n 's/^EXEC .* holders=//p' "$work/events" | sort -u)
[[ $rc == 0 && $(count FLOCK) == 1 && $(count EXEC) == 2 && -n "$holders" && $holders != *,* && $(wc -l <<<"$holders") == 1 ]] \
  && pass "13 one flock, both execs under the same holder ($holders): one lock span" \
  || fail "13 want rc 0 / 1 flock / 2 execs / 1 holder, got rc $rc / $(count FLOCK) / $(count EXEC) / [$(paste -sd' ' <<<"$holders")]: $(cat "$work/events" "$work/out")"

# 14: lock timeout keeps rc 75; a refusing conf-validator keeps its text, rc 1.
exec {held}>>"$work/lock/tf-runner-restart.lock"
flock -n "$held" || fail "14 setup: could not take the lock"
gen_run TF_RUNNER_LOCK_WAIT_S=1 {held}>&-; rc=$?
exec {held}>&-
[[ $rc != 0 && $(count EXEC) == 0 ]] && grep -q 'Error 75' "$work/out" && ! grep -q 'docker exec' "$work/docker.log" \
  && pass "14 lock held past the wait: recipe rc 75, no exec" \
  || fail "14 lock held: want recipe Error 75 and no exec, got rc $rc: $(cat "$work/out" "$work/docker.log")"
gen_run LOCK_PROBE="$work/lock/tf-runner-restart.lock" VALIDATE_RC=1; rc=$?
[[ $rc != 0 && $(count EXEC) == 1 ]] && grep -q '^conf-validator refused (rc 1 = the config is invalid' "$work/out" \
  && grep -q 'Error 1' "$work/out" && ! grep -q 'tpl-gen' "$work/docker.log" \
  && pass "14 conf-validator refuses: its text, recipe rc 1, no tpl-gen" \
  || fail "14 refusal: want text + Error 1 + no tpl-gen, got rc $rc: $(cat "$work/out" "$work/docker.log")"

# 9: every docker exec line, and the PLAN_REF path, takes the shared lock.
execs=$(grep -cP '^\t.*docker exec' "$MK")
locked=$(grep -cF '$(TF_RUNNER_LOCKED) docker exec' "$MK")
[[ $execs -ge 20 && $execs == "$locked" ]] \
  && grep -q '@$(TF_RUNNER_LOCKED) env .*do_tf_plan_ref' "$MK" \
  && pass "9 all $execs docker exec lines and the PLAN_REF path run under TF_RUNNER_LOCKED" \
  || fail "9 docker exec lines $execs, locked $locked (or the PLAN_REF path unlocked)"

# 6: a rule whose recipe enters the tf-runner (docker exec ... tf-runner, or
# the PLAN_REF path) lists tf-runner-dns among its prerequisites.
missing=$(awk '
  function flush() { if (rule != "" && enters && !guarded) print rule }
  /^do-[a-z0-9-]+:/ { flush(); rule = $1; guarded = ($0 ~ / tf-runner-dns( |$)/); enters = 0; next }
  /^(\.PHONY|else|endif)/ { flush(); rule = ""; next }
  /tf-runner|do_tf_plan_ref/ { enters = 1 }
  END { flush() }' "$MK")
entering=$(grep -cE '^do-[a-z0-9-]+:.* tf-runner-dns$' "$MK")
[[ -z "$missing" && $entering -ge 20 ]] \
  && pass "6 all $entering tf-runner targets take tf-runner-dns" \
  || fail "6 targets without tf-runner-dns: ${missing:-none} (guarded: $entering)"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
