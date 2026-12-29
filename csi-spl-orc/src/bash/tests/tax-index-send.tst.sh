#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9637 tax-index-send.sh, the main box's half of the tax index
# push. The ssh program is a stub that runs the real tax-index-receive.sh as
# sshd's forced command would (SSH_ORIGINAL_COMMAND = the last argument), on a
# second data dir that stands for the stand-in box. Every index is invented.
#   1. off by default: no TAX_INDEX_PUSH_SSH, no ssh call, no line, exit 0
#   2. first send: the stand-in has none, it is put, sha256 match
#   3. unchanged: one sum call only, nothing sent
#   4. changed here: sent again; the year before and after go too, a far
#      year never
#   5. no route (ssh fails): one WARN line, exit 1; the next run sends it
#   6. the stand-in refuses (a broken file): WARN with its reason, no row
#   7. an alias that is not a plain host alias: refused, ssh never called
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

SEND="$PROJ_ROOT/src/bash/scripts/tax-index-send.sh"
HERE="$T/here" THERE="$T/there"
mkdir -p "$HERE/2026" "$THERE"
NOW="$(date -u -d '2026-12-29T04:43:00Z' +%s)"
H=$'arrival_date\tkind\ttype\ttax_type\tperiod\tdue_date\tcategory\tsha256\tfile_name'
good() { printf '%s\n' "$H"; printf '2026-01-0%s\tin\tx\ty\t2026-01\t\tc\t%064d\tsecret-row-%s.pdf\n' "$1" "$1" "$1"; }
cat >"$T/ssh" <<STUB
#!/usr/bin/env bash
echo "\$*" >>"$T/calls"
[[ -e "$T/down" ]] && exit 255
for a; do last="\$a"; done
exec env -i PATH="\$PATH" HOME="$T" TAX_SYNC_DATA_DIR="$THERE" TAX_INDEX_RECV_NOW="$NOW" SSH_ORIGINAL_COMMAND="\$last" bash "$PROJ_ROOT/src/bash/scripts/tax-index-receive.sh"
STUB
chmod +x "$T/ssh"
send() { : >"$T/calls"; env TAX_INDEX_SSH="$T/ssh" TAX_INDEX_SEND_NOW="$NOW" "$@" bash "$SEND" "$HERE" >"$T/o" 2>&1; }
verbs() { sed 's/.* \([a-z]* 20[0-9][0-9]\)$/\1/' "$T/calls" | tr '\n' ,; }

# --- 1. off by default ---------------------------------------------------------
good 1 >"$HERE/2026/index.tsv"
send; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls" && ! -s "$T/o" ]] && pass "1. off by default: no ssh call, no line" || fail "1. off: rc=$rc $(cat "$T/o" "$T/calls")"

# --- 2. first send ---------------------------------------------------------------
send TAX_INDEX_PUSH_SSH=standin; rc=$?
[[ $rc -eq 0 && "$(verbs)" == "sum 2026,put 2026," ]] && cmp -s "$HERE/2026/index.tsv" "$THERE/2026/index.tsv" \
  && grep -qx "OK tax index 2026 sent to the stand-in box, sha256 match" "$T/o" && grep -q -- "-o BatchMode=yes .* standin sum 2026" "$T/calls" \
  && pass "2. first send: put, the stand-in holds the same file" || fail "2. first: rc=$rc $(cat "$T/o" "$T/calls")"

# --- 3. unchanged ----------------------------------------------------------------
send TAX_INDEX_PUSH_SSH=standin; rc=$?
[[ $rc -eq 0 && "$(verbs)" == "sum 2026," ]] && grep -qx "OK tax index 2026 unchanged on the stand-in box" "$T/o" \
  && pass "3. equal checksums: one sum call, nothing sent" || fail "3. unchanged: rc=$rc $(cat "$T/o" "$T/calls")"

# --- 4. changed, and the years around it ---------------------------------------
good 2 >"$HERE/2026/index.tsv"; mkdir -p "$HERE/2025" "$HERE/2027" "$HERE/2024"
good 3 >"$HERE/2025/index.tsv"; good 4 >"$HERE/2027/index.tsv"; good 5 >"$HERE/2024/index.tsv"
send TAX_INDEX_PUSH_SSH=standin; rc=$?
[[ $rc -eq 0 && "$(verbs)" == "sum 2025,put 2025,sum 2026,put 2026,sum 2027,put 2027," ]] \
  && cmp -s "$HERE/2026/index.tsv" "$THERE/2026/index.tsv" && cmp -s "$HERE/2027/index.tsv" "$THERE/2027/index.tsv" && [[ ! -e "$THERE/2024" ]] \
  && pass "4. a changed index is sent again; the years before and after too, 2024 never" || fail "4. changed: rc=$rc $(cat "$T/o" "$T/calls")"
rm -rf "$HERE/2024"

# --- 5. no route -----------------------------------------------------------------
good 6 >"$HERE/2026/index.tsv"; : >"$T/down"
send TAX_INDEX_PUSH_SSH=standin; rc=$?
[[ $rc -eq 1 ]] && grep -qx "WARN tax index 2026 not sent: no answer (no route, login refused or timed out); tried again next week" "$T/o" \
  && ! cmp -s "$HERE/2026/index.tsv" "$THERE/2026/index.tsv" || fail "5. down: rc=$rc $(cat "$T/o")"
rm -f "$T/down"; send TAX_INDEX_PUSH_SSH=standin; rc2=$?
[[ $rc -eq 1 && $rc2 -eq 0 ]] && cmp -s "$HERE/2026/index.tsv" "$THERE/2026/index.tsv" \
  && pass "5. no route: one WARN line, exit 1; the next run sends it" || fail "5. retry: rc2=$rc2 $(cat "$T/o")"

# --- 6. the stand-in refuses --------------------------------------------------------
{ printf '%s\n' "$H"; printf 'secret-row\tonly two\n'; } >"$HERE/2026/index.tsv"
send TAX_INDEX_PUSH_SSH=standin; rc=$?
[[ $rc -eq 1 ]] && grep -qx "WARN tax index 2026 not sent: the stand-in refused a row has not 9 columns; tried again next week" "$T/o" \
  && ! grep -q secret "$T/o" && good 6 | cmp -s - "$THERE/2026/index.tsv" \
  && pass "6. a broken file: refused there, WARN with the reason, no row, the old copy stays" || fail "6. refused: rc=$rc $(cat "$T/o")"

# --- 7. a bad alias ----------------------------------------------------------------
bad=""
for a in "-oProxyCommand=x" "a b" "host;id" ".hidden"; do
  send TAX_INDEX_PUSH_SSH="$a"; rc=$?
  [[ $rc -eq 1 && ! -s "$T/calls" ]] && grep -q "WARN tax index not sent: TAX_INDEX_PUSH_SSH is not a plain ssh host alias" "$T/o" || bad+=" [$a rc=$rc]"
done
[[ -z "$bad" ]] && pass "7. an alias that is not a plain host alias: refused, ssh never called" || fail "7. alias:$bad"

(( fails == 0 )) && echo "ALL PASS: tax-index-send" || { echo "FAILED: $fails"; exit 1; }
