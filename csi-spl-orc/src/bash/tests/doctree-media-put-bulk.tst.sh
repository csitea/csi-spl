#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_doctree_media_put_bulk (SPL-7171) uploads a dir of files to
#          Qto docs from a map file, one `spool doctree media-put` per file,
#          through do_spl_desk_doctree (stubbed here: it records each call and
#          answers as the hub would). A synthetic dir of 4 files: a pdf, an
#          svg, a denied .exe, and one already in the done-ledger.
#   1. DRY_RUN=1 (default): every file is checked as a dry run, nothing is
#      written, the ledger is not touched; the denied one fails the run
#   2. DRY_RUN=0: one log line per file (imported / refused 415 denied_type /
#      skip done), the ledger gains the imported ones, exit 1 (one failed)
#   3. re-run: the imported ones are skipped, only the denied one is tried
#   4. over cap and a bad map line fail with their own lines; a clean map
#      exits 0; MEDIA_DIR / MEDIA_MAP unset fail fast, no upload
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
DOC=11111111-1111-4111-8111-111111111111

D="$T/import"; mkdir -p "$D"
printf '%%PDF-1.7 synthetic\n' >"$D/report.pdf"
printf '<svg xmlns="http://www.w3.org/2000/svg"/>\n' >"$D/logo.svg"
printf 'MZ synthetic\n' >"$D/setup.exe"
printf 'a,b\n1,2\n' >"$D/done.csv"
printf '# synthetic map\nreport.pdf\t%s\nlogo.svg\t%s\tBrand logo.svg\n\nsetup.exe\t%s\ndone.csv\t%s\n' "$DOC" "$DOC" "$DOC" "$DOC" >"$T/map.tsv"
printf 'done.csv\t%s\t\t0123abcd.csv\n' "$DOC" >"$T/map.tsv.done"

# The desk action stubbed: records DRY_RUN|DOCTREE_ARGS|DOCTREE_IN, answers
# 415 denied_type for .exe, "over cap" for big.bin, else the hub's JSON.
STUB='do_spl_desk_doctree() {
  printf "%s|%s|%s\n" "$DRY_RUN" "$DOCTREE_ARGS" "$DOCTREE_IN" >>"$CALLS"
  case "$DOCTREE_IN" in
    *.exe) do_log "FATAL spool doctree media-put for c-123 on box-desk (exit 1): spool: 415: denied_type (this file type is not allowed in a document: .exe)"; return 1 ;;
    *big.bin) do_log "FATAL DRY_RUN: spool doctree media-put refuses these arguments (exit 1): spool: media-put: over cap: 33554432 bytes"; return 1 ;;
  esac
  if [[ "$DRY_RUN" == 1 ]]; then do_log "OK DRY_RUN nothing was written."; return 0; fi
  printf "{\"name\":\"abcd%s.%s\",\"bytes\":9,\"kind\":\"file\"}\n" "${#DOCTREE_IN}" "${DOCTREE_IN##*.}"
}
do_spl_doctree_media_put_bulk'

run() {
  : >"$T/calls"
  SNIPPET="$STUB" IN_ORC_RUN=spl-doctree-media-put-bulk in_orc CALLS="$T/calls" TENANT_ID=t1 DESK_AGENT=c-123 \
    MEDIA_DIR="$D" MEDIA_MAP="$T/map.tsv" "$@" >"$T/o" 2>&1
  rc=$?
}
has() { grep -qF -- "$1" "$T/o"; }

# --- 1. dry run ---------------------------------------------------------------
cp "$T/map.tsv.done" "$T/ledger.before"
run
if [[ $rc -ne 0 ]] && [[ "$(cut -d'|' -f1 "$T/calls" | sort -u)" == 1 ]] && [[ $(wc -l <"$T/calls") -eq 3 ]] &&
  has "would import report.pdf" && has "refused 415 denied_type setup.exe" && has "skip done done.csv" &&
  has "OK DRY_RUN nothing was written" && cmp -s "$T/map.tsv.done" "$T/ledger.before"; then
  pass "1: DRY_RUN=1 (default): 3 dry-run calls, the done one skipped, ledger untouched, exit non-zero on the denied one"
else
  fail "1: dry run (rc=$rc): $(cat "$T/calls") / $(cat "$T/o")"
fi

# --- 2. the real run ----------------------------------------------------------
run DRY_RUN=0
if [[ $rc -eq 1 ]] && has "imported report.pdf -> $DOC as abcd" && has "(kind file)" &&
  has "refused 415 denied_type setup.exe" && has "skip done done.csv" &&
  grep -qxF "0|media-put $DOC|$D/report.pdf" "$T/calls" &&
  grep -qxF "0|media-put $DOC --name 'Brand logo.svg'|$D/logo.svg" "$T/calls" &&
  [[ $(wc -l <"$T/map.tsv.done") -eq 3 ]] && grep -q "^logo.svg	$DOC	Brand logo.svg	abcd" "$T/map.tsv.done" &&
  ! grep -q '^setup.exe' "$T/map.tsv.done"; then
  pass "2: DRY_RUN=0: one line per file, --name kept whole, ledger gains the 2 imported, exit 1 (one refused)"
else
  fail "2: real run (rc=$rc): $(cat "$T/calls") / $(cat "$T/o") / ledger: $(cat "$T/map.tsv.done")"
fi

# --- 3. resumable -------------------------------------------------------------
run DRY_RUN=0
if [[ $rc -eq 1 ]] && [[ $(wc -l <"$T/calls") -eq 1 ]] && grep -q 'setup.exe' "$T/calls" &&
  has "skip done report.pdf" && has "skip done logo.svg" && has "0 imported, 3 skipped as done, 1 failed"; then
  pass "3: a re-run skips the 3 done files and tries only the refused one"
else
  fail "3: re-run (rc=$rc): $(cat "$T/calls") / $(cat "$T/o")"
fi

# --- 4. over cap, bad lines, a clean run, fail fast -----------------------------
: >"$D/big.bin"
printf 'big.bin\t%s\nsub/x.pdf\t%s\nonlyname\nmissing.pdf\t%s\n' "$DOC" "$DOC" "$DOC" >"$T/map2.tsv"
run DRY_RUN=0 MEDIA_MAP="$T/map2.tsv"
if [[ $rc -eq 1 ]] && has "over cap big.bin" && [[ $(grep -c 'failed bad map line' "$T/o") -eq 2 ]] &&
  has "failed missing.pdf: not in MEDIA_DIR" && [[ $(wc -l <"$T/calls") -eq 1 ]]; then
  pass "4: over cap, a path in the name, a line with no doc and a missing file each fail with their own line"
else
  fail "4: bad lines (rc=$rc): $(cat "$T/calls") / $(cat "$T/o")"
fi
printf 'report.pdf\t%s\n' "$DOC" >"$T/map3.tsv"
run DRY_RUN=0 MEDIA_MAP="$T/map3.tsv"
[[ $rc -eq 0 ]] && has "1 imported, 0 skipped as done, 0 failed" && [[ -s "$T/map3.tsv.done" ]] &&
  pass "4: a map where every file imports exits 0 (ledger next to the map)" || fail "4: clean (rc=$rc): $(cat "$T/o")"
run DRY_RUN=0 MEDIA_DIR=
[[ $rc -ne 0 ]] && has "MEDIA_DIR must be set" && [[ ! -s "$T/calls" ]] &&
  pass "4: MEDIA_DIR unset fails fast, no upload" || fail "4: no MEDIA_DIR (rc=$rc): $(cat "$T/o")"
run DRY_RUN=0 MEDIA_MAP="$T/none.tsv"
[[ $rc -ne 0 ]] && has "MEDIA_MAP is not a readable file" && [[ ! -s "$T/calls" ]] &&
  pass "4: a missing MEDIA_MAP fails fast, no upload" || fail "4: no map (rc=$rc): $(cat "$T/o")"

echo "doctree-media-put-bulk: $fails failure(s)"
exit $((fails > 0))
