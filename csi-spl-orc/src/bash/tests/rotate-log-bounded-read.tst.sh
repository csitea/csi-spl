#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the readers of rotate.log read a bounded tail, not the whole file
#          (SPL-8964). rotate.log is never rotated (35 MB on one box) and
#          spl_wd_rotating ran one whole-file awk per lane per watchdog tick;
#          do_spl_rotate_status ran nine. Hermetic: a generated rotate.log in
#          a temp dir, an awk shim on PATH that records how many bytes each
#          awk call is given. The live spool root is never read.
#   1. spl_wd_rotating finds the same last line as the whole-file awk for a
#      lane whose last line is recent (in the window).
#      Control: a lane whose only line is old and far back is not seen, by
#      the bounded read nor by the whole-file read (older than 15 min).
#   2. count: the awk of spl_wd_rotating is given at most WD_ROTATE_TAIL
#      lines, far less than the file. Red on the whole-file read.
#   3. do_spl_rotate_status shows the same LAST-RID / LAST-DONE / LAST-SKIP
#      as the whole-file awk for a role whose lines are recent, and each of
#      its nine awk reads is given at most ROTATE_STATUS_TAIL lines. Red on
#      the whole-file reads (each one the whole file).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
RUN_DIR="${ROTATE_READ_RUN_DIR:-$PROJ_ROOT/src/bash/run}"
REAL_AWK="$(command -v awk)"

# --- fixture: 200000 filler lines (about 20 MB), old lines first --------------
LOG="$T/rotate.log"
now=$(date +%s)
old="$(date -u -d "@$((now - 86400))" +%FT%TZ)"
recent="$(date -u -d "@$((now - 60))" +%FT%TZ)"
# a lane whose only line is far back, then filler, then the recent lines
echo "$old 20261001T0000Z-rs-c-951 SPAWN OK self-restart: detached" >"$LOG"
"$REAL_AWK" -v ts="$old" 'BEGIN {
  for (i = 1; i <= 200000; i++)
    printf "%s 20261001T%06dZ-rs-c-%03d DONE OK filler line %d padding padding padding padding\n", ts, i, 100 + i % 700, i
}' >>"$LOG"
cat >>"$LOG" <<EOF
$recent 20261222T1000Z-rs-c-950 GATE OK c-950 pid 1001
$recent 20261222T1005Z-orch GATE SKIP young (600s)
$recent 20261222T1000Z-orch DONE OK new pid 4242
$recent 20261222T1000Z-rs-c-950 SPAWN OK self-restart: detached
$recent 20261222T1001Z-rs-c-777 DONE OK other lane
EOF
size=$(stat -c %s "$LOG")
lines=$(wc -l <"$LOG")
(( size > 10000000 )) || { echo "fixture too small: $size bytes"; exit 1; }

# --- the awk shim: logs the bytes each call reads, then runs the real awk ----
mkdir -p "$T/bin"
cat >"$T/bin/awk" <<EOF
#!/usr/bin/env bash
f=""
for a in "\$@"; do [[ -f "\$a" ]] && f="\$a"; done
if [[ -n "\$f" ]]; then stat -c %s "\$f" >>"\$AWK_LOG"; exec "$REAL_AWK" "\$@"; fi
t=\$(mktemp); cat >"\$t"; stat -c %s "\$t" >>"\$AWK_LOG"
"$REAL_AWK" "\$@" <"\$t"; rc=\$?; rm -f "\$t"; exit \$rc
EOF
chmod +x "$T/bin/awk"
sum() { local s=0 b; while read -r b; do s=$((s + b)); done <"$1"; echo "$s"; }

# --- 1-2. spl_wd_rotating ------------------------------------------------------
wd() { # wd <id>: spl_wd_rotating <id> under the shim
  : >"$T/awk.log"
  ( do_log() { :; }
    # shellcheck source=/dev/null
    source "$RUN_DIR/spl-watchdog.func.sh"
    ROTATE_LOG="$LOG" AWK_LOG="$T/awk.log" PATH="$T/bin:$PATH" spl_wd_rotating "$1" "$now" )
}
whole() { # the whole-file read of origin/master, the reference
  "$REAL_AWK" -v s="-$1" 'substr($2, length($2) - length(s) + 1) == s {l = $0} END {print l}' "$LOG"
}
ref="$(whole c-950)"
[[ "$ref" == "$recent 20261222T1000Z-rs-c-950 SPAWN OK self-restart: detached" ]] || fail "1. reference: '$ref'"
out="$(wd c-950)"
read -r _ rrid rphase rres _ <<<"$ref"
[[ "$out" == "$rrid $rphase $rres" ]] &&
  pass "1. a recent restart of c-950: the bounded read returns the whole-file line ($out)" ||
  fail "1. c-950: '$out' want '$rrid $rphase $rres'"
out="$(wd c-951)"
[[ -z "$out" && -n "$(whole c-951)" ]] &&
  pass "1. control: c-951's only line is old and far back: not seen (whole file: older than 15 min)" ||
  fail "1. control c-951: '$out'"
wd c-950 >/dev/null
got="$(sum "$T/awk.log")"
cap=$(( 5000 * 200 ))
(( got > 0 && got <= cap )) &&
  pass "2. count: spl_wd_rotating's awk read $got bytes of a $size-byte, $lines-line log (cap $cap)" ||
  fail "2. count: spl_wd_rotating's awk read $got bytes of $size (cap $cap)"

# --- 3. do_spl_rotate_status ---------------------------------------------------
cat >"$T/bin/crontab" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$T/bin/crontab"
st() {
  : >"$T/awk.log"
  ( spl_rotate_conf() { :; }
    spl_rotate_role_id() { :; }
    # shellcheck source=/dev/null
    source "$RUN_DIR/spl-rotate-status.func.sh"
    ROTATE_LOG="$LOG" LEASE_DIR="$T" LEASE_CONF="$T/lease.conf" ROTATE_BOX=box-a ROTATE=1 ROTATE_ORCH=1 ROTATE_DISPATCH=1 \
      ROTATE_CONF="$T/none" AWK_LOG="$T/awk.log" PATH="$T/bin:$PATH" do_spl_rotate_status )
}
out="$(st 2>&1)"
row="$(grep -E '^orch +20261222T1000Z-orch ' <<<"$out")"
rlast="$("$REAL_AWK" -v r=-orch 'substr($2, length($2) - length(r) + 1) == r && $4 != "SKIP" && $4 != "PLAN" {l = $2 " " $3 " " $4} END {print l}' "$LOG")"
rdone="$("$REAL_AWK" -v r=-orch 'substr($2, length($2) - length(r) + 1) == r && $3 == "DONE" {l = $1} END {print l}' "$LOG")"
[[ -n "$row" && "$rlast" == "20261222T1000Z-orch DONE OK" && "$rdone" == "$recent" &&
   "$row" == *" DONE OK "* && "$row" == *" $recent "* && "$row" == *"young (600s)"* ]] &&
  pass "3. rotate-status orch row = the whole-file values ($rlast, $rdone, the SKIP)" ||
  fail "3. orch row: '$row' (want $rlast / $rdone) $out"
got="$(sort -n "$T/awk.log" | tail -n 1)"; calls=$(wc -l <"$T/awk.log")
cap=$(( 20000 * 200 ))
(( calls == 9 && got > 0 && got <= cap )) &&
  pass "3. count: rotate-status's $calls awk reads each read at most $got bytes of the $size-byte log (cap $cap)" ||
  fail "3. count: rotate-status: $calls awk reads, the largest $got bytes of $size (cap $cap)"

echo "fails=$fails"
(( fails == 0 ))
