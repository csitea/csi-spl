#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9637 tax-index-receive.sh, the forced command of the stand-in
# box's authorized_keys line: it can only replace the one index file of a
# year, or answer that file's sha256. The script runs as sshd would run it:
# SSH_ORIGINAL_COMMAND set, the file on stdin. Every index here is invented.
# "put YYYY <sha256>" names the file the sender holds; put() below sends the
# right one, so a refusal in case 3 is the check it names and no other.
#   1. put of a good file: stored 0600, answer OK <its sha256>; sum answers it
#   2. any other command (a shell, a path, a read, a far year): refused, exit 2
#   3. a broken file (header, columns, NUL, not UTF-8, empty) or a too large
#      one changes nothing, each with its own reason; no row is in the answer
#   4. a symlinked year dir or index is refused
#   5. a run killed between the link and the rename, or one that left its
#      temp file: the next run cleans it, one good index stays
#   6. two puts at once: one good index, no temp file, no old copy
#   7. a missing index with only the old copy (killed mid-swap): put back
#   8. a file cut off on the way (at a row end, after the header, inside the
#      last column, to nothing) or changed: refused, the old index byte for byte
#   9. a write that fails (a file size limit, as a full disk): refused
#  10. a caller that sends nothing, or never stops: refused at the time limit
#      or the size limit; a call that waits for the lock is answered
#  11. a stored copy that does not verify: the old one is put back
#  12. no tool's error text reaches the caller, only the one REFUSED line
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

RECV="$PROJ_ROOT/src/bash/scripts/tax-index-receive.sh"
DATA="$T/data"
mkdir -p "$DATA"
NOW="$(date -u -d '2026-12-29T04:00:00Z' +%s)"
H=$'arrival_date\tkind\ttype\ttax_type\tperiod\tdue_date\tcategory\tsha256\tfile_name'
good() { printf '%s\n' "$H"; printf '2026-01-0%s\tin\tx\ty\t2026-01\t\tc\t%064d\tsecret-row-%s.pdf\n' "$1" "$1" "$1"; }
XENV=() # more env of the next calls
recv() { # COMMAND [stdin file]
  timeout -k 2 30 env -i PATH="$PATH" HOME="$T" TAX_SYNC_DATA_DIR="$DATA" TAX_INDEX_RECV_NOW="$NOW" "${XENV[@]}" \
    SSH_ORIGINAL_COMMAND="$1" bash "$RECV" <"${2:-/dev/null}" >"$T/o" 2>&1
}
sha() { sha256sum "$1" | cut -d' ' -f1; }
put() { recv "put $1 $(sha "$2")" "$2"; } # YEAR FILE: the whole file, its own sha256
extra() { find "$DATA" -name '.index.tsv.*' | grep -c .; }
# RC REASON KEPT: the last call's exit code, its one answer line, the 2026
# index still KEPT byte for byte and nothing beside it
refused() {
  [[ "$1" -eq 1 && "$(cat "$T/o")" == "REFUSED $2" ]] || { echo "[want '$2': rc=$1 $(head -c 160 "$T/o")]"; return 1; }
  cmp -s "$3" "$DATA/2026/index.tsv" && [[ "$(extra)" == 0 ]] || { echo "[$2: the index changed or a file was left]"; return 1; }
}
# the script with a stub dir first on its fixed PATH
stubbed() { mkdir -p "$T/stub"; sed "s|^PATH=\"|&$T/stub:|" "$PROJ_ROOT/src/bash/scripts/tax-index-receive.sh" >"$T/recv-stubbed.sh"; grep -q "^PATH=\"$T/stub:" "$T/recv-stubbed.sh"; }

# --- 1. a good file ---------------------------------------------------------------
good 1 >"$T/g1"
put 2026 "$T/g1"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/o")" == "OK $(sha "$T/g1")" ]] && cmp -s "$T/g1" "$DATA/2026/index.tsv" \
  && [[ "$(stat -c %a "$DATA/2026/index.tsv")" == 600 && "$(stat -c %a "$DATA/2026")" == 700 && "$(extra)" == 0 ]] \
  && pass "1. a good file is taken, 0600, answer OK sha256, nothing left beside it" || fail "1. put: rc=$rc $(cat "$T/o")"
recv "sum 2026"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/o")" == "$(sha "$T/g1")" ]] && pass "1. sum answers the stored sha256 only" || fail "1. sum: rc=$rc $(cat "$T/o")"
recv "sum 2027"; [[ $? -eq 0 && "$(cat "$T/o")" == none ]] && pass "1. sum of a year with no index: none" || fail "1. sum none: $(cat "$T/o")"
good 2 >"$T/g2"; put 2027 "$T/g2"
[[ $? -eq 0 ]] && cmp -s "$T/g2" "$DATA/2027/index.tsv" && pass "1. next year's index is taken too" || fail "1. 2027: $(cat "$T/o")"

# --- 2. anything else is refused -------------------------------------------------
bad=""
S="$(sha "$T/g2")"
for c in "" "bash" "sh -c id" "put 2026" "put 2026; id" "put ../2026 $S" "put 2026 x" "put 2026 ${S:1}" "put 2026 ${S}0" "put 2026 ${S^^}" \
  "put 2026 $S x" "put 2026 $S; id" "put 2026  $S" " put 2026 $S" "sum 2026 $S" "cat $DATA/2026/index.tsv" \
  "scp -t $DATA" "sum ../../etc" "put 2024 $S" "put 2028 $S" "get 2026" "PUT 2026 $S" $'put 2026\nid' "put 2026 $S"$'\nid' "internal-sftp"; do
  recv "$c" "$T/g2"; rc=$?
  [[ $rc -eq 2 ]] && grep -qx 'REFUSED [a-z0-9 ,-]*' "$T/o" && [[ "$(wc -l <"$T/o")" == 1 ]] || bad+=" [$c rc=$rc $(head -c 80 "$T/o")]"
done
cmp -s "$T/g1" "$DATA/2026/index.tsv" || bad+=" [the 2026 index changed]"
[[ -z "$bad" ]] && pass "2. a shell, a command, another path, a read or a far year: refused, one line, exit 2" || fail "2. refusals:$bad"

# --- 3. a broken or too large file changes nothing ------------------------------
bad=""
printf 'a\tb\n2026-01-01\tx\n' >"$T/b-head"
{ printf '%s\n' "$H"; printf 'only\tthree\tcols-secret-row\n'; } >"$T/b-cols"
{ printf '%s\n' "$H"; printf '2026-01-01\tin\tx\0y\ty\t2026-01\t\tc\td\tsecret-row.pdf\n'; } >"$T/b-nul"
{ good 3; printf '2026-01-01\t\xff\xfe\tx\ty\tz\t\tc\td\te\n'; } >"$T/b-utf8"
: >"$T/b-empty"
# well-formed but for its size: 9000 rows of 9 columns, over 1 MiB
{ printf '%s\n' "$H"; awk 'BEGIN { for (i = 0; i < 9000; i++) printf "2026-01-01\tin\tx\ty\t2026-01\t\tc\td\t%0100d\n", i }'; } >"$T/b-big"
{ printf '%s\n' "$H"; for ((i = 0; i < 10001; i++)); do printf '1\t2\t3\t4\t5\t6\t7\t8\t9\n'; done; } >"$T/b-rows"
(( $(stat -c %s "$T/b-big") > 1048576 && $(stat -c %s "$T/b-rows") < 1048576 )) || bad+=" [fixture sizes]"
while IFS='|' read -r f why; do
  put 2026 "$T/b-$f"; e="$(refused $? "$why" "$T/g1")" || bad+=" $f $e"
done <<'EOT'
head|header is not the nine known columns
cols|a row has not 9 columns
nul|not text
utf8|not utf-8
empty|empty
big|too large
rows|more than 10000 rows
EOT
XENV=(TAX_INDEX_MAX_BYTES="$(( $(stat -c %s "$T/g1") - 1 ))"); put 2026 "$T/g1"; e="$(refused $? "too large" "$T/g1")" || bad+=" one byte over $e"
XENV=(TAX_INDEX_MAX_BYTES="$(stat -c %s "$T/g1")"); put 2026 "$T/g1" || bad+=" [exactly the limit: $(cat "$T/o")]"
XENV=()
[[ -z "$bad" ]] && pass "3. header, columns, NUL in a field, not UTF-8, empty, over 1 MiB, 10001 rows: each refused for its own reason, nothing changed" || fail "3. broken:$bad"

# --- 4. symlinks -----------------------------------------------------------------
bad=""
mkdir -p "$T/elsewhere" && ln -s "$T/elsewhere" "$DATA/2025"
put 2025 "$T/g1"; rc=$?; [[ $rc -eq 1 && ! -e "$T/elsewhere/index.tsv" ]] || bad+=" [dir rc=$rc]"
rm "$DATA/2025" && mkdir -m 700 "$DATA/2025" && ln -s "$T/elsewhere/x" "$DATA/2025/index.tsv"
put 2025 "$T/g1"; rc=$?; [[ $rc -eq 1 && ! -e "$T/elsewhere/x" ]] || bad+=" [file rc=$rc]"
recv "sum 2025"; rc=$?; [[ $rc -eq 1 ]] || bad+=" [sum rc=$rc]"
rm -rf "$DATA/2025"
[[ -z "$bad" ]] && pass "4. a symlinked year dir or index is refused, nothing written through it" || fail "4. symlinks:$bad"

# --- 5. a killed run is cleaned by the next one ----------------------------------
ln "$DATA/2026/index.tsv" "$DATA/2026/.index.tsv.prev"
printf 'half' >"$DATA/2026/.index.tsv.in.AbC123"
recv "sum 2026"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/o")" == "$(sha "$T/g1")" && "$(extra)" == 0 ]] \
  && pass "5. killed between link and rename: the next run drops the old copy and the temp file" || fail "5. clean: rc=$rc $(extra) $(cat "$T/o")"

# --- 6. two puts at once ---------------------------------------------------------
good 4 >"$T/g4"; good 5 >"$T/g5"
( env -i PATH="$PATH" HOME="$T" TAX_SYNC_DATA_DIR="$DATA" TAX_INDEX_RECV_NOW="$NOW" SSH_ORIGINAL_COMMAND="put 2026 $(sha "$T/g4")" bash "$RECV" <"$T/g4" >"$T/o4" 2>&1 ) &
p=$!
( env -i PATH="$PATH" HOME="$T" TAX_SYNC_DATA_DIR="$DATA" TAX_INDEX_RECV_NOW="$NOW" SSH_ORIGINAL_COMMAND="put 2026 $(sha "$T/g5")" bash "$RECV" <"$T/g5" >"$T/o5" 2>&1 ) &
q=$!
wait "$p"; r4=$?; wait "$q"; r5=$?
s="$(sha "$DATA/2026/index.tsv")"
[[ $r4 -eq 0 && $r5 -eq 0 && ( "$s" == "$(sha "$T/g4")" || "$s" == "$(sha "$T/g5")" ) && "$(extra)" == 0 ]] \
  && grep -qx "OK $s" "$T/o4" "$T/o5" \
  && pass "6. two puts at once: both answered, one good index, nothing left beside it" || fail "6. race: $r4 $r5 $(extra) $(cat "$T/o4" "$T/o5")"

# --- 7. killed after the old copy, before the index came back ---------------------
mv "$DATA/2026/index.tsv" "$DATA/2026/.index.tsv.prev"
recv "sum 2026"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/o")" == "$s" && -f "$DATA/2026/index.tsv" && "$(extra)" == 0 ]] \
  && pass "7. only the old copy left: it is put back as the index" || fail "7. restore: rc=$rc $(cat "$T/o")"

# --- 8. cut off on the way ---------------------------------------------------------
bad=""
rows() { printf '%s\n' "$H"; for ((i = 1; i <= $1; i++)); do printf '2026-02-%02d\tin\tx\ty\t2026-02\t\tc\t%064d\tsecret-row-%s-%s.pdf\n' "$i" "$i" "$2" "$i"; done; }
rows 5 old >"$T/old"; put 2026 "$T/old" || bad+=" [old: $(cat "$T/o")]"
rows 5 new >"$T/new"; S="$(sha "$T/new")"
head -n 3 "$T/new" >"$T/c-row-end"; head -n 1 "$T/new" >"$T/c-header-only"; head -c -8 "$T/new" >"$T/c-in-last-column"; : >"$T/c-nothing"
sed 's/2026-02-03/2026-02-04/' "$T/new" >"$T/c-changed"
for f in row-end header-only in-last-column nothing changed; do
  recv "put 2026 $S" "$T/c-$f"; e="$(refused $? "the file is not the announced one, cut off or changed" "$T/old")" || bad+=" $f $e"
done
[[ -z "$bad" ]] && pass "8. cut at a row end, after the header, inside the last column, to nothing, or changed: refused, the old index stays" || fail "8. cut off:$bad"

# --- 9. a failed write -----------------------------------------------------------------
# the limit (1 KiB) falls inside a row's last column; XFSZ ignored: the write
# fails with an error, as on a full disk, instead of a kill
{ printf '%s\n' "$H"; printf '2026-01-01\tin\tx\ty\t2026-01\t\tc\td\t%02000d\n' 1; } >"$T/long"
( trap '' XFSZ; ulimit -f 1; put 2026 "$T/long" ); rc=$?
e="$(refused "$rc" "could not store the file" "$T/old")" && pass "9. a failed write: refused, one line, the old index stays" || fail "9. failed write: $e"

# --- 10. a caller that stalls or never stops ----------------------------------------------
bad=""
mkfifo "$T/quiet"; exec 7<>"$T/quiet"
XENV=(TAX_INDEX_READ_TIMEOUT=2)
( recv "put 2026 $S" "$T/quiet"; echo "$?" >"$T/stall.rc"; cp "$T/o" "$T/stall.o" ) & p=$!
wait_event 20 bash -c 'compgen -G "$1" >/dev/null' _ "$DATA/2026/.index.tsv.in.*" || bad+=" [the stalled put never began]"
got="$(timeout 20 env -i PATH="$PATH" HOME="$T" TAX_SYNC_DATA_DIR="$DATA" TAX_INDEX_RECV_NOW="$NOW" SSH_ORIGINAL_COMMAND="sum 2026" bash "$RECV" </dev/null 2>&1)"
[[ "$got" == "$(sha "$T/old")" ]] || bad+=" [sum behind it: $got]"
wait "$p"; exec 7>&-; cp "$T/stall.o" "$T/o"
e="$(refused "$(cat "$T/stall.rc")" "the file did not arrive in time" "$T/old")" || bad+=" silent $e"
( ulimit -f 4096; recv "put 2026 $S" <(yes $'1\t2\t3\t4\t5\t6\t7\t8\t9' 2>/dev/null) ); rc=$?
e="$(refused "$rc" "too large" "$T/old")" || bad+=" endless $e"
XENV=(TAX_INDEX_READ_TIMEOUT=0); recv "put 2026 $S" "$T/new"; e="$(refused $? "bad time limit" "$T/old")" || bad+=" no limit $e"
XENV=()
lim="$(sed -n 's/.*TAX_INDEX_READ_TIMEOUT:-\([0-9]*\)}.*/\1/p' "$RECV")" lock="$(sed -n 's/^flock -w \([0-9]*\) 9.*/\1/p' "$RECV")"
(( ${lim:-999} < ${lock:-0} )) || bad+=" [read limit ${lim:-none} not under the lock wait ${lock:-none}]"
[[ -z "$bad" ]] && pass "10. silent: refused at the time limit, a call behind it is answered; endless: refused at 1 MiB" || fail "10. stalled:$bad"

# --- 11. the stored copy does not verify ------------------------------------------------------
stubbed || fail "11. the script's PATH line is not where the stub goes"
cat >"$T/stub/sha256sum" <<'STUB'
#!/bin/sh
case "$1" in */index.tsv) printf '%064d  %s\n' 0 "$1" ;; *) exec /usr/bin/sha256sum "$@" ;; esac
STUB
chmod +x "$T/stub/sha256sum"
RECV_REAL="$RECV" RECV="$T/recv-stubbed.sh"
put 2026 "$T/new"; e="$(refused $? "stored copy did not verify, old copy kept" "$T/old")" \
  && pass "11. a stored copy with another sha256: the old copy is put back" || fail "11. verify: $e"
rm "$T/stub/sha256sum"

# --- 12. one line, whatever a tool prints ------------------------------------------------------
bad=""
printf '#!/bin/sh\necho "mktemp: failed at $1" >&2\nexit 1\n' >"$T/stub/mktemp"; chmod +x "$T/stub/mktemp"
put 2026 "$T/new"; e="$(refused $? "cannot make a temp file" "$T/old")" || bad+=" mktemp $e"
RECV="$RECV_REAL"
# full-width digits: some UTF-8 locales sort them inside [0-9]
for l in C.UTF-8 en_US.UTF-8; do
  [[ -z "$(LC_ALL="$l" bash -c : 2>&1)" ]] || continue # not on this box: bash itself warns
  XENV=(LC_ALL="$l")
  for c in "put 20２6 $S" "sum 20２6"; do
    recv "$c" "$T/new"; rc=$?
    [[ $rc -eq 2 && "$(cat "$T/o")" == "REFUSED only sum or put of one year" ]] || bad+=" [$l $c: rc=$rc $(head -c 160 "$T/o")]"
  done
done
XENV=()
[[ -z "$bad" ]] && pass "12. a failing tool or a year in other digits: only the one REFUSED line" || fail "12. one line:$bad"

(( fails == 0 )) && echo "ALL PASS: tax-index-receive" || { echo "FAILED: $fails"; exit 1; }
