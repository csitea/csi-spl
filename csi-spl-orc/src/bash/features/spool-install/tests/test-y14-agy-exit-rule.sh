#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spool-install step Y14 - the agy lane's exit rule (owner
# 2026-12-18): an agy lane sends READY, then runs /exit-clean at once.
#   1. a HOME with ~/.gemini gets ~/.gemini/config/rules/30-exit-after-accepted.md:
#      the source text plus its sha256 marker, carrying the rule: READY, then
#      /exit-clean at once, no wait for a review, a GO or ACCEPTED
#   1b. the same run renders 40-git-no-pager.md (SPL-2432): git output is
#      never paged, `git --no-pager` if a pager appears
#   1c. and 50-review-vendor-precedence.md (SPL-8301): a review seat whose
#      vendor is out goes to the next of agy -> grok -> claude, nobody asks
#      the owner (CONTROL, red before SPL-8301: no such file)
#   2. a re-run says current and changes nothing
#   3. a hand-edited file is kept; FORCE_SKILLS=1 replaces it
#   4. an untouched file from an older source is rewritten
#   5. a same-named file without the marker is kept (not ours)
#   6. no ~/.gemini, SPOOL_INSTALL_VENDOR_RULES=0 and DRY=1 write nothing
#   7. install.sh runs the step exactly once, right after y9
#   8. a source with no, one or several final newlines renders with the marker
#      on a line of its own; the second run says current, a new source lands
#   9. a home where the marker is stuck to the last sentence (the step before
#      SPL-7790, a source with no final newline) is repaired; an edited one is kept
# Control: on origin/master before this step, 1 and 7 FAIL (no file, no step);
# with the step before SPL-7790, the no-newline cases of 8 and 9 FAIL.
#------------------------------------------------------------------------------
# shellcheck disable=SC2016,SC2015  # the bash -c body expands in the child; pass || fail
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
FEAT="$(cd "$TEST_DIR/.." && pwd)"
STEP="$FEAT/steps/y14-agy-exit-rule.sh"
SRC="$FEAT/assets/agy/rules/30-exit-after-accepted.md"
fails=0 n=0
pass() { n=$((n + 1)); echo "PASS: $1"; }
fail() { n=$((n + 1)); echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fresh() { mkdir -p "$T/$1" && echo "$T/$1"; }
y14() { local h="$1"; shift; env HOME="$h" "$@" bash -c '[ -f "$0" ] && source "$0" && spool_install_agy_exit_rule' "$STEP"; }
sum() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
# The text a source renders to: itself, its last line ended.
text() { cat "$1"; [ -z "$(tail -c 1 "$1")" ] || echo; }

# ── 1. fresh install ──────────────────────────────────────────────────────────
H=$(fresh h1); mkdir -p "$H/.gemini"
y14 "$H" 2>"$T/err1"; rc=$?
dst="$H/.gemini/config/rules/30-exit-after-accepted.md"
want=$(text "$SRC" | sha256sum | cut -d' ' -f1)
if [ "$rc" = 0 ] && [ -f "$dst" ] && [ "$(tail -1 "$dst")" = "<!-- spool-install: sha256=$want -->" ] &&
   [ "$(head -n -1 "$dst" | sha256sum | cut -d' ' -f1)" = "$want" ]; then
  pass "1: rendered $dst with its sha256 marker"
else
  fail "1: no rendered agy exit rule (rc=$rc: $(cat "$T/err1"))"
fi
grep -q 'send READY to the dispatch holder' "$dst" 2>/dev/null && grep -q 'then run /exit-clean at once' "$dst" &&
  pass "1: the file says READY, then /exit-clean at once" || fail "1: the READY-then-exit rule is missing"
grep -q 'It does not wait for a review, GO or ACCEPTED' "$dst" 2>/dev/null && ! grep -q 'NOT the end of the lane' "$dst" &&
  pass "1: the file says no wait for a review, a GO or ACCEPTED" || fail "1: the no-wait rule is missing"

# 1b. the git rule (SPL-2432) beside it: rendered with its marker, says --no-pager
d1b="$H/.gemini/config/rules/40-git-no-pager.md"
w1b=$(sum "$FEAT/assets/agy/rules/40-git-no-pager.md")
[ -f "$d1b" ] && [ "$(tail -1 "$d1b")" = "<!-- spool-install: sha256=$w1b -->" ] && grep -q 'git --no-pager <command>' "$d1b" &&
  grep -q 'never paged' "$d1b" && pass "1b: rendered $d1b: git is never paged, --no-pager if it is" ||
  fail "1b: no rendered agy git-no-pager rule"

# 1c. the review vendor precedence (SPL-8301, owner t1 45c362c9) beside them
d1c="$H/.gemini/config/rules/50-review-vendor-precedence.md"
w1c=$(sum "$FEAT/assets/agy/rules/50-review-vendor-precedence.md")
[ -f "$d1c" ] && [ "$(tail -1 "$d1c")" = "<!-- spool-install: sha256=$w1c -->" ] && grep -q '^trigger: always_on$' "$d1c" &&
  grep -q 'agy -> grok ->' "$d1c" && grep -q 'Never ask the owner which one' "$d1c" &&
  pass "1c: rendered $d1c: a review seat whose vendor is out goes to the next of agy -> grok -> claude" ||
  fail "1c: no rendered agy review-vendor-precedence rule"

# ── 2. re-run is a no-op ──────────────────────────────────────────────────────
before=$(sum "$dst"); y14 "$H" 2>"$T/err2"
[ "$(sum "$dst")" = "$before" ] && grep -qF "current: $dst" "$T/err2" && pass "2: re-run says current, file unchanged" ||
  fail "2: re-run changed the file or did not say current ($(cat "$T/err2"))"

# ── 3. hand edit kept, FORCE_SKILLS replaces ─────────────────────────────────
H=$(fresh h3); mkdir -p "$H/.gemini"; y14 "$H" 2>/dev/null
d3="$H/.gemini/config/rules/30-exit-after-accepted.md"
sed -i '1a my own line' "$d3"; edited=$(sum "$d3"); y14 "$H" 2>"$T/err3"
[ "$(sum "$d3")" = "$edited" ] && grep -q 'kept' "$T/err3" && pass "3: a hand-edited file is kept and named" ||
  fail "3: a hand-edited file was overwritten"
y14 "$H" FORCE_SKILLS=1 2>/dev/null
! grep -q '^my own line$' "$d3" && [ "$(tail -1 "$d3")" = "<!-- spool-install: sha256=$want -->" ] &&
  pass "3: FORCE_SKILLS=1 replaces it" || fail "3: FORCE_SKILLS=1 did not replace it"

# ── 4. an untouched older render is upgraded ─────────────────────────────────
H=$(fresh h4); mkdir -p "$H/.gemini/config/rules"; d4="$H/.gemini/config/rules/30-exit-after-accepted.md"
old="old rule text"; printf '%s\n<!-- spool-install: sha256=%s -->\n' "$old" "$(printf '%s\n' "$old" | sha256sum | cut -d' ' -f1)" >"$d4"
y14 "$H" 2>/dev/null
[ "$(tail -1 "$d4")" = "<!-- spool-install: sha256=$want -->" ] && pass "4: an untouched older render is rewritten" ||
  fail "4: an untouched older render was not upgraded"

# ── 5. a same-named file that is not ours ────────────────────────────────────
H=$(fresh h5); mkdir -p "$H/.gemini/config/rules"; d5="$H/.gemini/config/rules/30-exit-after-accepted.md"
echo "someone else's" >"$d5"; y14 "$H" 2>/dev/null
[ "$(cat "$d5")" = "someone else's" ] && pass "5: a file without the marker is never touched" || fail "5: overwrote a file that is not ours"

# ── 6. skips ─────────────────────────────────────────────────────────────────
H=$(fresh h6a); y14 "$H" 2>/dev/null
[ -z "$(find "$H" -mindepth 1)" ] && pass "6: no ~/.gemini: nothing written" || fail "6: wrote into a HOME without agy"
H=$(fresh h6b); mkdir -p "$H/.gemini"; y14 "$H" SPOOL_INSTALL_VENDOR_RULES=0 2>/dev/null
y14 "$H" DRY=1 >"$T/out6" 2>/dev/null
[ -z "$(find "$H/.gemini" -mindepth 1)" ] && grep -q '^PLAN render ' "$T/out6" &&
  pass "6: SPOOL_INSTALL_VENDOR_RULES=0 and DRY=1 write nothing (DRY prints the plan)" || fail "6: a skip or a dry run wrote"

# ── 7. install.sh wiring ─────────────────────────────────────────────────────
inst="$FEAT/install.sh"
c=$(grep -c 'steps/y14-agy-exit-rule.sh" && spool_install_agy_exit_rule' "$inst")
l9=$(grep -n 'steps/y9-vendor-lane-rule.sh" && spool_install_vendor_lane_rule' "$inst" | cut -d: -f1)
l14=$(grep -n 'steps/y14-agy-exit-rule.sh" && spool_install_agy_exit_rule' "$inst" | cut -d: -f1)
[ "$c" = 1 ] && [ -n "$l9" ] && [ "${l14:-0}" = $((l9 + 1)) ] && pass "7: install.sh runs y14 once, right after y9" ||
  fail "7: install.sh does not run y14 once after y9 (count=$c, y9=$l9, y14=${l14:-none})"

# ── 8. the final newline of the source ───────────────────────────────────────
A="$T/assets"; mkdir -p "$A"; cp -r "$FEAT/assets/agy/rules" "$A/"; s8="$A/rules/30-exit-after-accepted.md"
for c in none: one:'\n' several:'\n\n\n'; do
  H=$(fresh "h8-${c%%:*}"); mkdir -p "$H/.gemini"; d8="$H/.gemini/config/rules/30-exit-after-accepted.md"
  printf "rule text\nlast sentence.${c#*:}" >"$s8"
  y14 "$H" SPOOL_INSTALL_AGY_ASSETS="$A" 2>/dev/null; y14 "$H" SPOOL_INSTALL_AGY_ASSETS="$A" 2>"$T/err8"
  w8=$(text "$s8" | sha256sum | cut -d' ' -f1)
  cmp -s <(text "$s8"; echo "<!-- spool-install: sha256=$w8 -->") "$d8" && grep -qF "current: $d8" "$T/err8" &&
    pass "8: ${c%%:*} final newline: the marker has its own line, the second run says current" ||
    fail "8: ${c%%:*} final newline: $(tail -n 1 "$d8"); $(grep -F "$d8" "$T/err8")"
  printf 'newer text' >"$s8"; y14 "$H" SPOOL_INSTALL_AGY_ASSETS="$A" 2>/dev/null
  [ "$(head -n 1 "$d8")" = "newer text" ] && pass "8: ${c%%:*} final newline: a newer source lands" ||
    fail "8: ${c%%:*} final newline: a newer source did not land"
done

# ── 9. a marker stuck to the last sentence ───────────────────────────────────
H=$(fresh h9); mkdir -p "$H/.gemini/config/rules"; d9="$H/.gemini/config/rules/30-exit-after-accepted.md"
stuck() { printf '%s<!-- spool-install: sha256=%s -->\n' "$1" "$(printf 'old text.' | sha256sum | cut -d' ' -f1)" >"$d9"; }
stuck 'old text.'; y14 "$H" 2>/dev/null
[ "$(tail -n 1 "$d9")" = "<!-- spool-install: sha256=$want -->" ] && pass "9: an untouched file with a stuck marker is repaired" ||
  fail "9: an untouched file with a stuck marker was kept"
stuck 'my own text.'; edited=$(sum "$d9"); y14 "$H" 2>"$T/err9"
[ "$(sum "$d9")" = "$edited" ] && grep -qF "kept $d9" "$T/err9" && pass "9: an edited file with a stuck marker is kept" ||
  fail "9: an edited file with a stuck marker was overwritten"

echo "== y14 agy exit rule: $((n - fails))/$n passed"
[ "$fails" = 0 ]
