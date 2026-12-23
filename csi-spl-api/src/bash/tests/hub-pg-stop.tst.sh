#!/usr/bin/env bash
# A stopped Postgres gate leaves no container (SPL-9248). do_stop_pre_push and
# the part's timeout signal the suite's process group more than once; the
# second TERM killed the `docker rm` of hub-pg.tst.sh's cleanup half way.
# A stand-in docker plays it: its `rm` first sends that second TERM to the
# suite's group, and records the removal only when it is still alive after it.
# No Postgres and no docker needed.
# Usage: bash csi-spl-api/src/bash/tests/hub-pg-stop.tst.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d)"
SUITE=""
cleanup() {
  [ -n "$SUITE" ] && kill -KILL -- "-$SUITE" 2>/dev/null
  rm -rf "$T"
}
trap cleanup EXIT

mkdir "$T/bin"
cat >"$T/bin/docker" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  image) exit 0 ;;
  run)   touch "$STUB_DIR/up"; exit 0 ;;
  port)  touch "$STUB_DIR/waiting"; exec sleep 60 ;;
  rm)    kill -TERM -- "-$(cat "$STUB_DIR/pgid")"; sleep 0.5; rm -f "$STUB_DIR/up"; touch "$STUB_DIR/removed" ;;
esac
STUB
chmod +x "$T/bin/docker"

wait_for() { local i; for ((i = 0; i < 200; i++)); do [ -e "$1" ] && return 0; sleep 0.1; done; return 1; }

# setsid: the suite leads its own process group, so the TERM reaches only it.
STUB_DIR="$T" PATH="$T/bin:$PATH" PG_BIN=/nonexistent TMPDIR="$T" \
  setsid bash -c 'echo $$ >"$STUB_DIR/pgid"; exec bash "$1"' _ "$HERE/hub-pg.tst.sh" >"$T/out" 2>&1 &
wait_for "$T/waiting" || { echo "FAIL - the suite never started its container: $(cat "$T/out")"; exit 1; }
SUITE="$(cat "$T/pgid")"
kill -TERM -- "-$SUITE"
wait_for "$T/removed"
if [ -e "$T/up" ]; then echo "FAIL - a stopped hub-pg.tst.sh left its Postgres container up"; exit 1; fi
echo "ok   - a stopped hub-pg.tst.sh removes its Postgres container, also when the stop signals twice"
