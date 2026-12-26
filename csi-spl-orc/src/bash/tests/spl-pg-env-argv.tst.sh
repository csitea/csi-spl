#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spl_pg_env never puts the DSN's password in a command line that `ps`
# shows (SPL-9693), and its interface stays as its many callers use it.
#   1. a recording python3 wrapper: it was called, and neither the password nor
#      the DSN is in its arguments; the DSN is not in the command's environment
#      either, only the PG* vars are, and not in the caller's shell afterwards.
#   2. the PG* vars: percent-encoded login, empty password, default port.
#   3. the command's arguments, exit code and stdin (a pipe, a heredoc).
#   4. a DSN python3 cannot read: rc 1, the command does not run.
# Every DSN here is made up. No database, no network, no GCP.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

mkdir -p "$T/stub"
REAL_PY="$(command -v python3)"
export PROJ_ROOT REAL_PY ARGV_LOG="$T/argv.log" ENV_LOG="$T/env.log"
# python3: one line per argument into $ARGV_LOG, then the real one.
cat >"$T/stub/python3" <<'STUB'
#!/usr/bin/env bash
{ echo "CALL"; printf 'ARG %s\n' "$@"; } >>"$ARGV_LOG"
exec "$REAL_PY" "$@"
STUB
# probe: stands in for psql. Its PG* vars, arguments and stdin on stdout, its
# whole environment into $ENV_LOG; exits $PROBE_RC.
cat >"$T/stub/probe" <<'STUB'
#!/usr/bin/env bash
env >"$ENV_LOG"
printf 'PG=%s|%s|%s|%s|%s|%s|%s\n' "$PGUSER" "$PGPASSWORD" "$PGHOST" "$PGPORT" "$PGDATABASE" "$PGSSLMODE" "$PGCONNECT_TIMEOUT"
printf 'ARG=%s\n' "$@"
sed 's/^/IN=/'
exit "${PROBE_RC:-0}"
STUB
chmod +x "$T/stub/"*

# run <snippet>: it runs in a fresh bash with the lib sourced and the stubs on PATH.
run() {
  : >"$ARGV_LOG"; rm -f "$ENV_LOG"
  PATH="$T/stub:$PATH" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_ROOT/lib/bash/funcs/spl-cloud-cnf.func.sh"
    '"$1"
}
# has <label> <line> <out>: <out> holds exactly that line.
has() { if grep -qxF -- "$2" <<<"$3"; then pass "$1"; else fail "$1: want '$2', got: $(tr '\n' ' ' <<<"$3")"; fi; }
# lacks <label> <text> <file>: <file> exists and does not hold the text.
lacks() { if [[ -s "$3" ]] && ! grep -qF -- "$2" "$3"; then pass "$1"; else fail "$1"; fi; }

# --- 1. where the password is ------------------------------------------------
DSN='postgres://madeup:not-a-real-pw@127.0.0.1:6543/spool?sslmode=disable'
export DSN
out=$(run 'dsn="$DSN"; unset DSN; spl_pg_env "$dsn" probe </dev/null; echo "LEFT=$(set | grep -v "^dsn=\|^_=\|^BASH_EXECUTION_STRING=" | grep -c not-a-real-pw)"')
has "the login reaches the command in PG* vars" 'PG=madeup|not-a-real-pw|127.0.0.1|6543|spool|disable|15' "$out"
grep -qx CALL "$ARGV_LOG" && pass "control: the python3 wrapper was called" || fail "the python3 wrapper was not called: the next checks prove nothing"
lacks "the password is not an argument of python3" 'not-a-real-pw' "$ARGV_LOG"
lacks "no part of the DSN is an argument of python3" 'postgres://' "$ARGV_LOG"
lacks "the DSN is not in the command's environment" 'postgres://' "$ENV_LOG"
has "nothing with the password stays in the caller's shell" 'LEFT=0' "$out"

# --- 2. the parts of the DSN -------------------------------------------------
out=$(run 'spl_pg_env "postgres://us%40er:p%40ss%2Fw%3Ard%25%20x@db.example.com:6543/spool" probe </dev/null')
has "a percent-encoded login is decoded" 'PG=us@er|p@ss/w:rd% x|db.example.com|6543|spool|disable|15' "$out"
lacks "the encoded password is not an argument of python3" 'p%40ss' "$ARGV_LOG"
out=$(run 'spl_pg_env "postgres://madeup:@127.0.0.1:6543/spool" probe </dev/null')
has "an empty password stays empty, the other fields keep their place" 'PG=madeup||127.0.0.1|6543|spool|disable|15' "$out"
out=$(run 'spl_pg_env "postgres://madeup:not-a-real-pw@127.0.0.1/spool" probe </dev/null')
has "no port in the DSN is 5432" 'PG=madeup|not-a-real-pw|127.0.0.1|5432|spool|disable|15' "$out"

# --- 3. the command: arguments, exit code, stdin -----------------------------
out=$(run 'export PROBE_RC=7; spl_pg_env "$DSN" probe -v "a=b c" -f - </dev/null; echo "RC=$?"')
has "a failing command's exit code comes back" 'RC=7' "$out"
has "an argument with a space stays one argument" 'ARG=a=b c' "$out"
out=$(run 'printf "SELECT 1;\nSELECT 2;\n" | spl_pg_env "$DSN" probe -f -; echo "RC=$?"')
has "piped stdin reaches the command from its first line" 'IN=SELECT 1;' "$out"
has "piped stdin reaches the command to its last line" 'IN=SELECT 2;' "$out"
has "a command that succeeds gives rc 0" 'RC=0' "$out"
out=$(run 'spl_pg_env "$DSN" probe -f - <<<"SELECT 3;"')
has "a here-string reaches the command" 'IN=SELECT 3;' "$out"

# --- 4. a DSN that cannot be read --------------------------------------------
out=$(run 'spl_pg_env "postgres://madeup:x@127.0.0.1:noport/spool" probe </dev/null 2>/dev/null; echo "RC=$?"')
has "an unreadable DSN is rc 1" 'RC=1' "$out"
[[ ! -e "$ENV_LOG" ]] && pass "an unreadable DSN: the command does not run" || fail "the command ran on an unreadable DSN"

[[ $fails -eq 0 ]] && echo "ALL PASS" || { echo "$fails FAIL"; exit 1; }
