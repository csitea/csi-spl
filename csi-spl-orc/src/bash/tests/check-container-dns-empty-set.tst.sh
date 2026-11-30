#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_check_container_dns treats a NON-EMPTY host resolver set with an
#          EMPTY container set (a tf-runner resolv.conf with no nameserver
#          line, e.g. "NO EXTERNAL NAMESERVERS DEFINED") as a mismatch and
#          takes the restart path; an EMPTY host set and an unreadable
#          container resolv.conf stay a skip. DRY_RUN=1 and a docker stub:
#          nothing real is restarted.
#          SPL-6840, DRY_RUN=0 on a mismatch: the restart happens only while
#          the tf-runner is idle and the box's restart lock is free:
#            busy runner (an exec session)   -> no restart, FATAL, rc 1
#            process table unreadable        -> no restart, FATAL, rc 1
#            lock held by another holder     -> no restart, FATAL, rc 1
#            idle runner, lock free          -> restart of every infra
#                                               container, rc 0
# Red control: with _tfdns_busy answering "idle" (the guard dropped), the
#          busy case restarts: rc != 0 here; without the lock
#          (_dns_restart_lock_take returning 0 at once) the lock case does.
#------------------------------------------------------------------------------
set -uo pipefail
# The expected set strings below are in C collation order (sort -u in the
# resolver helpers follows the locale): pin it so en_US hosts agree.
export LC_ALL=C
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin"
# stub docker: info ok; inspect -f -> running; inspect <name> ok for the
# tf-runner only; exec ... cat /etc/resolv.conf -> $CON_RESOLV_FILE; restart
# is recorded in $DOCKER_RESTARTS.
cat >"$work/bin/docker" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  info) exit 0 ;;
  inspect)
    [[ "$2" == "-f" && "$3" == '{{.State.Pid}}' ]] && { echo 100; exit 0; }
    [[ "$2" == "-f" ]] && { echo true; exit 0; }
    [[ "$2" == "con-test-tf-runner" || " ${INFRA_EXTRA:-} " == *" $2 "* ]] ;;
  exec) [[ "$3" == cat ]] && cat "$CON_RESOLV_FILE" 2>/dev/null; exit 0 ;;
  top)
    [[ "${TOP_FAIL:-0}" == 1 ]] && exit 1
    printf 'PID PPID COMMAND\n100 50 bash\n101 100 sleep\n'
    [[ -n "${BUSY_COMM:-}" ]] && printf '202 77 %s\n' "$BUSY_COMM"
    exit 0 ;;
  restart) shift; echo "$*" >>"$DOCKER_RESTARTS"; exit 0 ;;
  *) exit 1 ;;
esac
STUB
# stub resolvectl: no upstreams, so the box's own resolver never leaks in
printf '#!/usr/bin/env bash\nexit 0\n' >"$work/bin/resolvectl"
chmod +x "$work/bin/docker" "$work/bin/resolvectl"

# $1 = host resolv.conf text, $2 = container resolv.conf text, then optional
# VAR=value pairs; prints rc, the log goes to $work/log
run_check() {
  rm -f "$work/log" "$work/restarts"
  printf '%s' "$1" >"$work/host.conf"
  printf '%s' "$2" >"$work/con.conf"
  (
    PATH="$work/bin:$PATH"
    CON_RESOLV_FILE="$work/con.conf" DOCKER_RESTARTS="$work/restarts"
    export CON_RESOLV_FILE DOCKER_RESTARTS
    export CON_TF_RUNNER=con-test-tf-runner HOST_RESOLV_CONF="$work/host.conf"
    export DRY_RUN=1 DNS_CHECK_FORCE_HOST=1 SKIP_CONTAINER_DNS_CHECK=0
    export TF_RUNNER_RESTART_LOCK="$work/lock/tf-runner-restart.lock"
    shift 2
    for kv; do export "${kv?}"; done
    sleep() { :; }
    do_log() { echo "$*" >>"$work/log"; }
    # shellcheck disable=SC1091
    source "$PROJ_ROOT/lib/bash/funcs/dns-resolver-sets.func.sh"
    # shellcheck disable=SC1091
    source "$PROJ_ROOT/src/bash/run/check-container-dns.func.sh"
    do_check_container_dns
    echo "$?"
  )
}

host='nameserver 10.0.0.1
nameserver 1.1.1.1
'
no_ext='# NO EXTERNAL NAMESERVERS DEFINED
search example.com
options ndots:0
'

rc=$(run_check "$host" "$no_ext")
[[ "$rc" == 0 ]] && pass "empty container set: rc 0 (DRY_RUN)" || fail "empty container set: rc $rc"
grep -q '^INFO DRY_RUN: would docker restart con-test-tf-runner$' "$work/log" 2>/dev/null \
  && pass "empty container set + host set: would docker restart" \
  || fail "empty container set + host set: no 'would docker restart' line; log: $(cat "$work/log" 2>/dev/null)"
grep -q 'skipping' "$work/log" 2>/dev/null \
  && fail "empty container set: logged a skip" || pass "empty container set: no skip logged"
[[ ! -s "$work/restarts" ]] && pass "DRY_RUN=1: docker restart never called" \
  || fail "DRY_RUN=1: docker restart called: $(cat "$work/restarts")"

rc=$(run_check '' 'nameserver 1.1.1.1
')
[[ "$rc" == 0 ]] && pass "empty host set: rc 0" || fail "empty host set: rc $rc"
grep -q "^WARN host resolver set empty (container '1.1.1.1') — skipping container DNS check$" "$work/log" 2>/dev/null \
  && pass "empty host set: skipped" || fail "empty host set: no skip line; log: $(cat "$work/log" 2>/dev/null)"
grep -q 'would docker restart' "$work/log" 2>/dev/null \
  && fail "empty host set: took the restart path" || pass "empty host set: no restart path"

run_check "$host" '' >/dev/null
grep -q '^WARN could not read con-test-tf-runner /etc/resolv.conf — skipping container DNS check$' "$work/log" 2>/dev/null \
  && pass "unreadable container resolv.conf: skipped" \
  || fail "unreadable container resolv.conf: no skip line; log: $(cat "$work/log" 2>/dev/null)"

run_check "$host" 'nameserver 1.1.1.1
nameserver 10.0.0.1
' >/dev/null
grep -q '^OK container DNS matches host (1.1.1.1 10.0.0.1)$' "$work/log" 2>/dev/null \
  && pass "equal sets: OK, no restart" || fail "equal sets: log: $(cat "$work/log" 2>/dev/null)"

# SPL-6840: DRY_RUN=0, host and container sets differ.
mismatch='nameserver 9.9.9.9
'
rc=$(run_check "$host" "$mismatch" DRY_RUN=0 BUSY_COMM=terraform)
[[ "$rc" == 1 && ! -s "$work/restarts" ]] && pass "busy runner + mismatch: no restart, rc 1" \
  || fail "busy runner + mismatch: want rc 1 and no restart, got rc $rc, restarts: $(cat "$work/restarts" 2>/dev/null)"
grep -q '^FATAL resolver changed (host 1.1.1.1 10.0.0.1, container 9.9.9.9) but con-test-tf-runner is busy (terraform): not restarting' "$work/log" 2>/dev/null \
  && pass "busy runner + mismatch: FATAL names the mismatch and the busy process" \
  || fail "busy runner + mismatch: FATAL line missing; log: $(cat "$work/log" 2>/dev/null)"

rc=$(run_check "$host" "$mismatch" DRY_RUN=0 TOP_FAIL=1)
[[ "$rc" == 1 && ! -s "$work/restarts" ]] && grep -q 'is busy (process table unreadable)' "$work/log" \
  && pass "unreadable process table + mismatch: no restart, FATAL, rc 1" \
  || fail "unreadable process table + mismatch: rc $rc, restarts: $(cat "$work/restarts" 2>/dev/null); log: $(cat "$work/log" 2>/dev/null)"

mkdir -p "$work/lock"
exec {held}>>"$work/lock/tf-runner-restart.lock"
flock -n "$held" || fail "lock setup: could not take the lock"
rc=$(run_check "$host" "$mismatch" DRY_RUN=0 {held}>&-)
exec {held}>&-
[[ "$rc" == 1 && ! -s "$work/restarts" ]] && grep -q 'but con-test-tf-runner is locked (' "$work/log" \
  && pass "restart lock held + idle runner + mismatch: no restart, FATAL, rc 1" \
  || fail "restart lock held: rc $rc, restarts: $(cat "$work/restarts" 2>/dev/null); log: $(cat "$work/log" 2>/dev/null)"

rc=$(run_check "$host" "$mismatch" DRY_RUN=0 INFRA_EXTRA="con-test-tpl-gen con-test-conf-validator")
[[ "$rc" == 0 && "$(cat "$work/restarts" 2>/dev/null)" == "con-test-tf-runner con-test-tpl-gen con-test-conf-validator" ]] \
  && pass "idle runner + mismatch: tf-runner, tpl-gen and conf-validator restarted, rc 0" \
  || fail "idle runner + mismatch: rc $rc, restarts: $(cat "$work/restarts" 2>/dev/null); log: $(cat "$work/log" 2>/dev/null)"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
