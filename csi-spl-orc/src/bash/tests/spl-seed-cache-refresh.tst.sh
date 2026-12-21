#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_seed_cache_refresh (SPL-8819) on a fixture map, a stub doc
# export (SEED_CACHE_EXPORT_CMD) and a temp spool root; no hub.
#   1. DRY_RUN=1 (the default) writes nothing
#   2. DRY_RUN=0 writes the Prompt block, byte for byte, 0644 in a 0755 dir,
#      no temp file left, and spool_truth_rule then prints it
#   3. the same text again renews the file's time
#   4. a doc that is not usable (no or two Prompt sections, no or two blocks,
#      an open fence, a text with a shell character, a failed export, an empty
#      export): rc 1, one FATAL, the cache as it was.
#      RED CONTROL: the good doc in the same place does change it
#   5. no map row, no dispatch dir, a symlinked cache dir: rc 1, named
#   6. two refreshes at once and a reader: the reader sees whole texts only
#   7. the real map names the truth rule once; its cron script runs the action,
#      and a failed refresh does not stop the export
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
DOC=3541a7ca-0a4b-4233-ab88-4aeab1fee5d1
REL=csi-spl-orc/src/bash/features/spawn-agents/assets/seed-truth-rule.txt
OLD='TRUTH FIRST: the old text.' NEW='TRUTH FIRST (owner order): the new text, 100% of the time.'
S="$T/spool"; C="$S/dispatch/prompt-cache/seed-truth-rule.txt"
mkdir -p "$S/dispatch"
printf '%s\t%s\tt1\n' "$DOC" "$REL" >"$T/map.tsv"
printf '#!/bin/sh\n[ "$1" = %s ] || exit 9\ncat "%s/doc.md"\nexit "${EXPORT_RC:-0}"\n' "$DOC" "$T" >"$T/export"; chmod +x "$T/export"
good() { printf '# About\n\n```\nnot this\n```\n\n# %s\n\nEdit below.\n\n```text\n%s\n```\n\n# Notes\n\n```\nnor this\n```\n' "${2:-Prompt}" "$1" >"$T/doc.md"; }
refresh() {
  SNIPPET=do_spl_seed_cache_refresh IN_ORC_RUN=spl-seed-cache-refresh in_orc SPOOL_ROOT="$S" QTO_MAP="$T/map.tsv" \
    SEED_CACHE_EXPORT_CMD="$T/export" "$@" 2>&1
}
is() { [ "$(cat "$C" 2>/dev/null)" = "$1" ]; }

good "$NEW"; out="$(refresh)"; rc=$?
[ "$rc" = 0 ] && [ ! -e "${C%/*}" ] && grep -q "DRY_RUN would write" <<<"$out" && pass "1. a dry run writes nothing" || fail "1. rc=$rc $out"

out="$(refresh DRY_RUN=0)"; rc=$?
[ "$rc" = 0 ] && printf '%s\n' "$NEW" | cmp -s - "$C" && [ "$(stat -c %a "$C" "${C%/*}" | paste -sd' ')" = "644 755" ] \
  && [ "$(find "${C%/*}" -mindepth 1 | wc -l)" = 1 ] && pass "2. the Prompt block, byte for byte, 0644 in 0755, no temp file left" || fail "2. rc=$rc $(ls -la "${C%/*}") $out"
got="$(SPOOL_ROOT="$S" bash -c '. "$1" && spool_truth_rule' _ "$PROJ_ROOT/src/bash/features/spawn-agents/lib/spool-env.inc.sh")"
[ "$got" = "$NEW" ] && pass "2. spool_truth_rule prints it" || fail "2. spool_truth_rule: $got"

touch -d '2 days ago' "$C"; refresh DRY_RUN=0 >/dev/null
[ $(($(date +%s) - $(stat -c %Y "$C"))) -lt 600 ] && is "$NEW" && pass "3. the same text renews the file's time" || fail "3. $(stat -c %y "$C")"

good "$OLD" "2.1 Prompt"; refresh DRY_RUN=0 >/dev/null; is "$OLD" && pass "4. RED CONTROL: a good doc (a numbered heading) changes the cache" || fail "4. control: $(cat "$C")"
bad() {  # LABEL [VAR=value]: $T/doc.md is refused, the cache stays OLD
  local l="$1" o r; shift
  o="$(refresh DRY_RUN=0 "$@")"; r=$?
  [ "$r" != 0 ] && is "$OLD" && [ "$(grep -c 'FATAL seed-cache' <<<"$o")" = 1 ] && pass "4. $l: refused, the cache as it was" || fail "4. $l: rc=$r $(cat "$C") $o"
}
good "$NEW" Rule; bad "no Prompt section"
good "$NEW"; printf '\n# prompt\n\n```\n%s\n```\n' "$NEW" >>"$T/doc.md"; bad "two Prompt sections"
printf '# Prompt\n\n%s\n' "$NEW" >"$T/doc.md"; bad "no code block"
printf '# Prompt\n\n```\n%s\n```\n\n```\n%s\n```\n' "$NEW" "$NEW" >"$T/doc.md"; bad "two code blocks"
printf '# Prompt\n\n```\n%s\n' "$NEW" >"$T/doc.md"; bad "an open fence"
good 'TRUTH FIRST $(id)'; bad "a shell character"
: >"$T/doc.md"; bad "an empty export"
good "$NEW"; bad "a failed export" EXPORT_RC=1

out="$(refresh DRY_RUN=0 QTO_MAP=/dev/null)"; rc=$?
[ "$rc" != 0 ] && grep -q "no row for $REL" <<<"$out" && pass "5. no map row: named" || fail "5. no row: rc=$rc $out"
out="$(refresh DRY_RUN=0 SPOOL_ROOT="$T/none")"; rc=$?
[ "$rc" != 0 ] && [ ! -e "$T/none" ] && grep -q "FATAL seed-cache: no $T/none/dispatch" <<<"$out" && pass "5. no dispatch dir: named, nothing made" || fail "5. no dispatch: rc=$rc $out"
mkdir -p "$T/s2/dispatch" "$T/far"; ln -s "$T/far" "$T/s2/dispatch/prompt-cache"
out="$(refresh DRY_RUN=0 SPOOL_ROOT="$T/s2")"; rc=$?
[ "$rc" != 0 ] && [ -z "$(ls -A "$T/far")" ] && grep -q "is a symlink" <<<"$out" && pass "5. a symlinked cache dir: refused" || fail "5. symlink: rc=$rc $out"

# 6. two writers, one reader until both have ended
refresh DRY_RUN=0 >"$T/w1" & p1=$!
refresh DRY_RUN=0 >"$T/w2" & p2=$!
torn=0 reads=0
while :; do
  alive=0; kill -0 "$p1" 2>/dev/null && alive=1; kill -0 "$p2" 2>/dev/null && alive=1
  t="$(cat "$C")"; reads=$((reads + 1)); [ "$t" = "$OLD" ] || [ "$t" = "$NEW" ] || torn=$((torn + 1))
  [ "$alive" = 1 ] || break
done
wait "$p1"; r1=$?; wait "$p2"; r2=$?
[ "$r1$r2$torn" = 000 ] && is "$NEW" && [ "$(find "${C%/*}" -mindepth 1 | wc -l)" = 1 ] && pass "6. two writers: no torn read in $reads" || fail "6. rc=$r1/$r2 torn=$torn of $reads"

[ "$(awk -F'\t' -v r="$REL" '$2 == r' "$APP_ROOT/csi-spl-doc/doc/md/qto-docs.tsv" | wc -l)" = 1 ] && pass "7. the real map has one row for $REL" || fail "7. map row"
mkdir -p "$T/orc/src/bash/scripts"; cp "$PROJ_ROOT/src/bash/scripts/prompts-sys-export-cron.sh" "$T/orc/src/bash/scripts/"
printf '#!/bin/sh\necho "$2 $DRY_RUN" >>"%s/ran"\n[ "$2" != do_spl_seed_cache_refresh ] || { echo "FATAL seed-cache: x"; exit 1; }\n' "$T" >"$T/orc/run"; chmod +x "$T/orc/run"
out="$(bash "$T/orc/src/bash/scripts/prompts-sys-export-cron.sh" 2>&1)"; rc=$?
[ "$rc" = 0 ] && [ "$(paste -sd' ' "$T/ran")" = "do_spl_seed_cache_refresh 0 do_spl_prompts_sys_export 0" ] && grep -q "WARN do_spl_seed_cache_refresh rc=1" <<<"$out" \
  && pass "7. the cron script runs the refresh, then the export though it failed" || fail "7. cron: rc=$rc $(cat "$T/ran") $out"

[ "$fails" -eq 0 ] && { echo "OK spl-seed-cache-refresh"; exit 0; }
echo "FAILED spl-seed-cache-refresh: $fails"; exit 1
