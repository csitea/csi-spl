#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9637 tax-index-receive.sh, the forced command of the stand-in
# box's authorized_keys line: it can only replace the one index file of a
# year, or answer that file's sha256. The script runs as sshd would run it:
# SSH_ORIGINAL_COMMAND set, the file on stdin. Every index here is invented.
#   1. put of a good file: stored 0600, answer OK <its sha256>; sum answers it
#   2. any other command (a shell, a path, a read, a far year): refused, exit 2
#   3. a broken file (header, columns, NUL, not UTF-8, empty) or a too large
#      one changes nothing; no row of it is in the answer
#   4. a symlinked year dir or index is refused
#   5. a run killed between the link and the rename, or one that left its
#      temp file: the next run cleans it, one good index stays
#   6. two puts at once: one good index, no temp file, no old copy
#   7. a missing index with only the old copy (killed mid-swap): put back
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
recv() { # COMMAND [stdin file]
  env -i PATH="$PATH" HOME="$T" TAX_SYNC_DATA_DIR="$DATA" TAX_INDEX_RECV_NOW="$NOW" \
    SSH_ORIGINAL_COMMAND="$1" bash "$RECV" <"${2:-/dev/null}" >"$T/o" 2>&1
}
sha() { sha256sum "$1" | cut -d' ' -f1; }
extra() { find "$DATA" -name '.index.tsv.*' | grep -c .; }

# --- 1. a good file ---------------------------------------------------------------
good 1 >"$T/g1"
recv "put 2026" "$T/g1"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/o")" == "OK $(sha "$T/g1")" ]] && cmp -s "$T/g1" "$DATA/2026/index.tsv" \
  && [[ "$(stat -c %a "$DATA/2026/index.tsv")" == 600 && "$(stat -c %a "$DATA/2026")" == 700 && "$(extra)" == 0 ]] \
  && pass "1. a good file is taken, 0600, answer OK sha256, nothing left beside it" || fail "1. put: rc=$rc $(cat "$T/o")"
recv "sum 2026"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/o")" == "$(sha "$T/g1")" ]] && pass "1. sum answers the stored sha256 only" || fail "1. sum: rc=$rc $(cat "$T/o")"
recv "sum 2027"; [[ $? -eq 0 && "$(cat "$T/o")" == none ]] && pass "1. sum of a year with no index: none" || fail "1. sum none: $(cat "$T/o")"
good 2 >"$T/g2"; recv "put 2027" "$T/g2"
[[ $? -eq 0 ]] && cmp -s "$T/g2" "$DATA/2027/index.tsv" && pass "1. next year's index is taken too" || fail "1. 2027: $(cat "$T/o")"

# --- 2. anything else is refused -------------------------------------------------
bad=""
for c in "" "bash" "sh -c id" "put 2026; id" "put ../2026" "put 2026 x" "cat $DATA/2026/index.tsv" \
  "scp -t $DATA" "sum ../../etc" "put 2024" "put 2028" "get 2026" "PUT 2026" $'put 2026\nid' "internal-sftp"; do
  recv "$c" "$T/g2"; rc=$?
  [[ $rc -eq 2 ]] && grep -qx 'REFUSED [a-z0-9 ,-]*' "$T/o" && [[ "$(wc -l <"$T/o")" == 1 ]] || bad+=" [$c rc=$rc $(head -c 80 "$T/o")]"
done
cmp -s "$T/g1" "$DATA/2026/index.tsv" || bad+=" [the 2026 index changed]"
[[ -z "$bad" ]] && pass "2. a shell, a command, another path, a read or a far year: refused, one line, exit 2" || fail "2. refusals:$bad"

# --- 3. a broken or too large file changes nothing ------------------------------
bad=""
printf 'a\tb\n2026-01-01\tx\n' >"$T/b-head"
{ printf '%s\n' "$H"; printf 'only\tthree\tcols-secret-row\n'; } >"$T/b-cols"
{ good 3; printf '\0\n'; } >"$T/b-nul"
{ good 3; printf '2026-01-01\t\xff\xfe\tx\ty\tz\t\tc\td\te\n'; } >"$T/b-utf8"
: >"$T/b-empty"
{ printf '%s\n' "$H"; head -c 2000000 /dev/zero | tr '\0' 'a'; printf '\n'; } >"$T/b-big"
{ printf '%s\n' "$H"; for ((i = 0; i < 10001; i++)); do printf '1\t2\t3\t4\t5\t6\t7\t8\t9\n'; done; } >"$T/b-rows"
for f in head cols nul utf8 empty big rows; do
  recv "put 2026" "$T/b-$f"; rc=$?
  [[ $rc -eq 1 ]] && grep -qx 'REFUSED [a-z0-9 ,-]*' "$T/o" && ! grep -q secret "$T/o" || bad+=" [$f rc=$rc $(head -c 80 "$T/o")]"
  cmp -s "$T/g1" "$DATA/2026/index.tsv" && [[ "$(extra)" == 0 ]] || bad+=" [$f changed the index or left a file]"
done
[[ -z "$bad" ]] && pass "3. header, columns, NUL, not UTF-8, empty, 2 MB, 10001 rows: refused, nothing changed, no row named" || fail "3. broken:$bad"

# --- 4. symlinks -----------------------------------------------------------------
bad=""
mkdir -p "$T/elsewhere" && ln -s "$T/elsewhere" "$DATA/2025"
recv "put 2025" "$T/g1"; rc=$?; [[ $rc -eq 1 && ! -e "$T/elsewhere/index.tsv" ]] || bad+=" [dir rc=$rc]"
rm "$DATA/2025" && mkdir -m 700 "$DATA/2025" && ln -s "$T/elsewhere/x" "$DATA/2025/index.tsv"
recv "put 2025" "$T/g1"; rc=$?; [[ $rc -eq 1 && ! -e "$T/elsewhere/x" ]] || bad+=" [file rc=$rc]"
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
( env -i PATH="$PATH" HOME="$T" TAX_SYNC_DATA_DIR="$DATA" TAX_INDEX_RECV_NOW="$NOW" SSH_ORIGINAL_COMMAND="put 2026" bash "$RECV" <"$T/g4" >"$T/o4" 2>&1 ) &
p=$!
( env -i PATH="$PATH" HOME="$T" TAX_SYNC_DATA_DIR="$DATA" TAX_INDEX_RECV_NOW="$NOW" SSH_ORIGINAL_COMMAND="put 2026" bash "$RECV" <"$T/g5" >"$T/o5" 2>&1 ) &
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

(( fails == 0 )) && echo "ALL PASS: tax-index-receive" || { echo "FAILED: $fails"; exit 1; }
