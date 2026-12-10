#!/usr/bin/env bash
# hub-live-stack.sh (SPL-2167) refuses to pass when it has no hub to give:
# no command is usage (64), and no Postgres is exit 70, never a skip (0) and
# never the caller's command run without HUB_URL. The full stack (Postgres,
# migrate, serve, the command's exit status) is proven by the wf 10 job
# hub-live, which runs pnpm test:live through it.
# SPL-3107: hub-pg.tst.sh refuses being sourced (return 2, the caller's shell
# lives on), and the stack hands its command SPOOL_TEST_PG_DSN; that case
# needs a Postgres (server binaries or a cached image) and the full tier.
# Usage: bash csi-spl-api/src/bash/tests/hub-live-stack.tst.sh [<stack script>] [<hub-pg.tst.sh>]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STACK="${1:-$HERE/../hub-live-stack.sh}"
HUB_PG="${2:-$HERE/hub-pg.tst.sh}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

rc=0; bash "$STACK" >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 64 ] || { echo "FAIL - no command: exit $rc, want 64"; exit 1; }
echo "ok   - hub-live-stack: no command is usage (exit 64)"

rc=0
PG_BIN=/nonexistent SPOOL_TEST_PG_IMAGE=spool-no-such-image:0 \
  bash "$STACK" touch "$WORK/ran" >"$WORK/out" 2>&1 || rc=$?
[ "$rc" -eq 70 ] && grep -q 'FAIL hub-live-stack: no Postgres' "$WORK/out" \
  || { echo "FAIL - no Postgres: exit $rc, want 70: $(cat "$WORK/out")"; exit 1; }
[ ! -e "$WORK/ran" ] || { echo "FAIL - no Postgres, yet the command ran"; exit 1; }
echo "ok   - hub-live-stack: no Postgres is exit 70 and the command never runs"

# shellcheck disable=SC2016 # $1 expands in the child shell
out="$(timeout 60 env PG_BIN=/nonexistent SPOOL_TEST_PG_IMAGE=none:0 \
  bash -c '. "$1"; echo "AFTER rc=$?"' _ "$HUB_PG" 2>&1)" || true
grep -qx 'AFTER rc=2' <<<"$out" && ! grep -qE '^skip|temp Postgres' <<<"$out" \
  || { echo "FAIL - b07-02a sourcing hub-pg.tst.sh: want 'AFTER rc=2' and no suite run, got: $out"; exit 1; }
echo "ok   - b07-02a hub-pg.tst.sh refuses being sourced (return 2) and the caller's shell lives on"

# SPL-7664: under a pty, `docker exec -i` in psql_su read the caller's
# terminal from a background process group (timeout): SIGTTIN stopped the
# whole gate (STAT T) until its timeout. A stub docker records the stdin of
# each `docker exec -i ... -c` call while the caller's stdin is a readable
# file: each must be /dev/null. HUB_LIVE_BIN=/bin/false stops the stack at
# migrate, after the -c calls, so no Postgres is needed.
mkdir -p "$WORK/stub"
cat >"$WORK/stub/docker" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  port) echo "127.0.0.1:5999" ;;
  exec) [ "$2" = -i ] && printf '%s %s\n' "$(readlink "/proc/$$/fd/0")" "${*: -1}" >>"$DOCKER_STDIN_LOG" ;;
esac
exit 0
STUB
chmod +x "$WORK/stub/docker"
echo "SELECT 1;" >"$WORK/caller-stdin"
rc=0
DOCKER_STDIN_LOG="$WORK/stdin.log" PATH="$WORK/stub:$PATH" PG_BIN=/nonexistent HUB_LIVE_BIN=/bin/false \
  bash "$STACK" true <"$WORK/caller-stdin" >"$WORK/stdin.out" 2>&1 || rc=$?
n_c="$(grep -c -e ' CREATE ' -e ' GRANT ' "$WORK/stdin.log" 2>/dev/null || true)"
n_bad="$(grep -vc '^/dev/null ' "$WORK/stdin.log" 2>/dev/null || true)"
[ "$rc" -eq 70 ] && [ "${n_c:-0}" -eq 3 ] && [ "${n_bad:-0}" -eq 0 ] \
  || { echo "FAIL - SPL-7664 psql_su -c calls read the caller's stdin (rc $rc, want 70; ${n_c:-0} -c call(s), want 3; ${n_bad:-0} not /dev/null): $(cat "$WORK/stdin.log" 2>/dev/null; tail -3 "$WORK/stdin.out")"; exit 1; }
echo "ok   - SPL-7664 psql_su's -c calls (create role, grant, create database) take stdin from /dev/null, never the caller's"

PG_BIN_HERE="${PG_BIN:-$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | sort -V | tail -1 || true)}"
if [ "${SPL_API_TEST_TIER:-full}" = fast ]; then
  echo "skip - b07-02b SPOOL_TEST_PG_DSN: fast tier (a full stack build + migrate); the full tier runs it"
elif ! command -v psql >/dev/null; then
  echo "skip - b07-02b SPOOL_TEST_PG_DSN: no psql client"
elif [ -x "$PG_BIN_HERE/initdb" ] \
  || { command -v docker >/dev/null && docker image inspect "${SPOOL_TEST_PG_IMAGE:-postgres:16-alpine}" >/dev/null 2>&1; }; then
  rc=0
  # shellcheck disable=SC2016 # expands in the stack's command, not here
  bash "$STACK" bash -c '[ -n "${SPOOL_TEST_PG_DSN:-}" ] && psql "$SPOOL_TEST_PG_DSN" -Atc "select current_user, count(*) from information_schema.tables where table_name='\''messages'\''"' \
    >"$WORK/dsn.out" 2>"$WORK/dsn.err" || rc=$?
  [ "$rc" -eq 0 ] && grep -qx 'spool_app|1' "$WORK/dsn.out" \
    || { echo "FAIL - b07-02b SPOOL_TEST_PG_DSN: rc $rc, want 0 and 'spool_app|1': $(cat "$WORK/dsn.out"; grep -v '^{' "$WORK/dsn.err" | tail -5)"; exit 1; }
  echo "ok   - b07-02b the stack's command gets SPOOL_TEST_PG_DSN (spool_app, migrated schema)"
else
  echo "skip - b07-02b SPOOL_TEST_PG_DSN: no Postgres server binaries and no cached image"
fi

# SPL-3350: the poll reads hub.log before the backgrounded serve has opened
# it. A copy of the stack whose serve shell sleeps before it opens the log
# makes that race certain: the stack must still come up and run the command
# (before the fix: exit 2, "sed: can't read .../hub.log"). The copy sits in a
# symlinked tree so its HERE-relative paths (go module, rdb) resolve.
if [ "${SPL_API_TEST_TIER:-full}" = fast ]; then
  echo "skip - b07-03 log race: fast tier (a full stack build + migrate); the full tier runs it"
elif [ -x "$PG_BIN_HERE/initdb" ] \
  || { command -v docker >/dev/null && docker image inspect "${SPOOL_TEST_PG_IMAGE:-postgres:16-alpine}" >/dev/null 2>&1; }; then
  SRC="$(cd "$(dirname "$STACK")" && pwd)"
  RACE="$WORK/race/a/b/bash"
  mkdir -p "$RACE"
  ln -s "$SRC/../go" "$WORK/race/a/b/go"
  ln -s "$SRC/../../../csi-spl-rdb" "$WORK/race/csi-spl-rdb"
  ln -s "$SRC/use-go-toolchain.sh" "$RACE/use-go-toolchain.sh"
  # shellcheck disable=SC2016 # the replacement is shell text for the copy
  sed 's|^  "\$BIN" serve >>"\$WORK/hub.log" 2>&1 &$|  bash -c '\''sleep 0.5; exec "$0" serve >>"$1" 2>\&1'\'' "$BIN" "$WORK/hub.log" \&|' \
    "$STACK" >"$RACE/hub-live-stack.sh"
  grep -q "sleep 0.5; exec" "$RACE/hub-live-stack.sh" \
    || { echo "FAIL - b07-03 log race: the serve line of $STACK changed; update this case"; exit 1; }
  rc=0
  bash "$RACE/hub-live-stack.sh" touch "$WORK/race-ran" >"$WORK/race.out" 2>&1 || rc=$?
  [ "$rc" -eq 0 ] && [ -e "$WORK/race-ran" ] \
    || { echo "FAIL - b07-03 log race: rc $rc, want 0 and the command run: $(grep -v '^{' "$WORK/race.out" | tail -5)"; exit 1; }
  echo "ok   - b07-03 a serve that opens hub.log late still comes up (no exit 2 from the poll)"
else
  echo "skip - b07-03 log race: no Postgres server binaries and no cached image"
fi
