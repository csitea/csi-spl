#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: no install action writes a crontab line cron refuses for its length
#          (SPL-8957). sat, 2026-12-22 00:19Z: the SPL-8698 fetch-once prefix
#          made the @reboot agent boot restore line 1159 chars; Debian cron
#          refuses a command over 1000 ("command too long") and with it the
#          whole new crontab, and DRY_RUN=1 printed a diff without noticing.
#   1. the agent boot restore line, built by the real installer and measured
#      with the live box's path lengths, is at most 1000 chars (red on the
#      inlined prefix: 1159) and calls desk-cron-update.sh, not git inline
#   2. the guard: a 1000-char line passes, a 1001-char line is refused with ONE
#      FATAL line; comments are not counted
#   3. spl_desk_cron_diff (the dry run) refuses it: rc 1, no diff printed;
#      spl_desk_cron_write refuses it: rc 1, the crontab is untouched
#   4. the installer itself, DRY_RUN=1 and DRY_RUN=0, refuses an over-long
#      line (the limit lowered under the line it builds): rc 1, crontab untouched
#   5. desk-cron-update.sh runs the same prefix: HEAD to origin/master, one
#      fetch per interval, the job after it runs; a failed fetch still runs
#      the job; a bad argument is refused (exit 2)
#------------------------------------------------------------------------------
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ORC="$(cd "$HERE/../../.." && pwd)"
OA="$(basename "$ORC" | sed 's/-orc$//')"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*"; fails=$((fails + 1)); }

REAL_GIT="$(command -v git)"
mkdir -p "$T/bin"
cat >"$T/bin/git" <<SHIM
#!/bin/bash
for a in "\$@"; do [ "\$a" = fetch ] && { echo fetch >>"$T/fetches"; break; }; done
exec "$REAL_GIT" "\$@"
SHIM
printf '#!/bin/sh\nif [ "${1:-}" = -l ]; then cat "$FAKE_CRONTAB" 2>/dev/null; exit 0; fi\ncp "$1" "$FAKE_CRONTAB"\n' >"$T/bin/crontab"
chmod +x "$T/bin/git" "$T/bin/crontab"
export PATH="$T/bin:$PATH" FAKE_CRONTAB="$T/crontab"

# a desk checkout: the orc tree's scripts and lib, in a git repo with an origin
G=(git -c user.name=t -c user.email=t@example.com)
SRC="$T/s"
"${G[@]}" init -q -b master "$T/seed"
mkdir -p "$T/seed/$OA-orc/src/bash/scripts" "$T/seed/$OA-orc/lib/bash/funcs"
cp "$ORC/src/bash/scripts/agent-boot-restore-cron.sh" "$ORC/src/bash/scripts/desk-cron-update.sh" "$T/seed/$OA-orc/src/bash/scripts/" 2>/dev/null
cp "$ORC/lib/bash/funcs/spl-desk-cron-lock.func.sh" "$T/seed/$OA-orc/lib/bash/funcs/"
"${G[@]}" -C "$T/seed" add -A && "${G[@]}" -C "$T/seed" commit -q -m one
git clone -q --bare "$T/seed" "$T/origin.git"
git clone -q "$T/origin.git" "$SRC" && git -C "$SRC" checkout -q --detach origin/master

# inst <env...>: run the real installer as ./run would (sourced, do_log on stdout)
inst() {
  env "$@" PROJ_PATH="$ORC" APP_PATH="$SRC" SPL_ORG_APP="$OA" DESK_CRON_SRC="$SRC" DESK_CRON_SELF_UPDATE=1 \
    BOOT_CRON_LOG_DIR="$T/l" BOOT_CRON_RESULT="$T/none" SPOOL_TEST=1 bash -c '
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    source "$PROJ_PATH/src/bash/run/spl-desk-install-service.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-agent-boot-restore-install-cron.func.sh"
    do_spl_agent_boot_restore_install_cron'
}

# --- 1. the agent boot restore line fits -----------------------------------------------
: >"$T/crontab"
inst DRY_RUN=0 >"$T/inst.out" 2>&1; rc=$?
line="$(grep " # $OA:agent-boot-restore\$" "$T/crontab")"
# the live box's paths (sat, 2026-12-22): the checkout and the log dir are longer there
live="${line//$SRC//opt/csi/csi-spl-desk-cron}"; live="${live//$T\/l//var/csi/csi-spl/agent-boot-restore}"
(( rc == 0 )) && [[ -n "$line" && ${#live} -le 1000 ]] &&
  pass "1. the agent boot restore line is ${#live} chars with the live paths (cron's limit 1000)" ||
  fail "1. rc=$rc, ${#live} chars with the live paths (limit 1000): $(tail -3 "$T/inst.out")"
[[ "$line" == *"/$OA-orc/src/bash/scripts/desk-cron-update.sh $SRC master 300 50; "* && "$line" != *"git fetch"* ]] &&
  pass "1. the self-update step is the desk-cron-update.sh call, no git inline" || fail "1. line: $line"

# --- 2. the guard ---------------------------------------------------------------------------
# shellcheck source=../../../lib/bash/funcs/spl-desk-cron-lock.func.sh
source "$ORC/lib/bash/funcs/spl-desk-cron-lock.func.sh"
mk() { printf '@reboot /bin/true # '; head -c $(( $1 - 20 )) /dev/zero | tr '\0' x; echo; }
mk 1000 >"$T/c1000"; mk 1001 >"$T/c1001"
{ printf '# '; head -c 1200 /dev/zero | tr '\0' x; echo; cat "$T/c1000"; } >"$T/ccomment"
[[ "$(wc -L <"$T/c1000")" == 1000 && "$(wc -L <"$T/c1001")" == 1001 ]] || fail "2. fixture lengths $(wc -L <"$T/c1000") $(wc -L <"$T/c1001")"
spl_cron_lines_fit "$T/c1000" 2>"$T/e1000" && [[ ! -s "$T/e1000" ]] && pass "2. a 1000-char line passes" || fail "2. 1000 refused: $(cat "$T/e1000")"
spl_cron_lines_fit "$T/ccomment" 2>/dev/null && pass "2. a long comment line is not counted" || fail "2. a comment was counted"
if spl_cron_lines_fit "$T/c1001" 2>"$T/e1001"; then fail "2. a 1001-char line passed"
else
  [[ "$(wc -l <"$T/e1001")" == 1 ]] && grep -q '^FATAL crontab line 1 is 1001 chars' "$T/e1001" &&
    pass "2. a 1001-char line is refused with one FATAL line" || fail "2. message: $(cat "$T/e1001")"
fi

# --- 3. the shared diff and write refuse it --------------------------------------------------
echo "0 1 * * * /bin/true # other:job" >"$T/crontab"; cp "$T/crontab" "$T/crontab.before"
long="@reboot /bin/echo $(head -c $(( 1001 - 27 )) /dev/zero | tr '\0' x) # t:long"
(( ${#long} == 1001 )) || fail "3. fixture: ${#long} chars"
out="$(bash -c 'do_log() { echo "$*"; }; source "$1"; spl_desk_cron_diff t:long "$2"' _ \
  "$ORC/src/bash/run/spl-desk-install-service.func.sh" "$long")"; rc=$?
(( rc == 1 )) && [[ "$out" == FATAL* && "$(wc -l <<<"$out")" == 1 ]] &&
  pass "3. spl_desk_cron_diff (dry run): rc 1, one FATAL line, no diff" || fail "3. diff rc=$rc out: $out"
out="$(bash -c 'do_log() { echo "$*"; }; source "$1"; spl_desk_cron_write t:long "$2"' _ \
  "$ORC/src/bash/run/spl-desk-install-service.func.sh" "$long")"; rc=$?
(( rc == 1 )) && cmp -s "$T/crontab" "$T/crontab.before" &&
  pass "3. spl_desk_cron_write: rc 1, the crontab is untouched" || fail "3. write rc=$rc out: $out"

# --- 4. the installer refuses, dry run and real ------------------------------------------------
for d in 1 0; do
  cp "$T/crontab.before" "$T/crontab"
  out="$(inst DRY_RUN=$d SPL_CRON_LINE_MAX=800 2>&1)"; rc=$?
  (( rc == 1 )) && cmp -s "$T/crontab" "$T/crontab.before" && grep -q '^FATAL crontab line .* over 800 chars' <<<"$out" &&
    ! grep -q '^OK' <<<"$out" &&
    pass "4. DRY_RUN=$d: the installer refuses a line over the limit, crontab untouched" || fail "4. DRY_RUN=$d rc=$rc: $out"
done

# --- 5. desk-cron-update.sh runs the same prefix ------------------------------------------------
echo two >"$T/seed/f" && "${G[@]}" -C "$T/seed" add f && "${G[@]}" -C "$T/seed" commit -q -m two && git -C "$T/seed" push -q "$T/origin.git" master
CALL="$(SPL_ORG_APP="$OA" spl_desk_cron_update_call "$SRC" master)"
: >"$T/fetches"; : >"$T/jobs"
sh -c "${CALL}echo job >>$T/jobs" >/dev/null 2>&1
sh -c "${CALL}echo job >>$T/jobs" >/dev/null 2>&1
[[ "$(wc -l <"$T/fetches")" == 1 && "$(wc -l <"$T/jobs")" == 2 && "$(git -C "$SRC" rev-parse HEAD)" == "$(git -C "$T/origin.git" rev-parse master)" ]] &&
  pass "5. two calls: one fetch, HEAD on origin/master, both jobs ran" ||
  fail "5. fetches=$(wc -l <"$T/fetches") jobs=$(wc -l <"$T/jobs") HEAD $(git -C "$SRC" rev-parse --short HEAD)"
git -C "$SRC" remote set-url origin "$T/nowhere.git"; rm -f "$(git -C "$SRC" rev-parse --absolute-git-dir)/desk-cron-fetch.at"
: >"$T/jobs"
sh -c "${CALL}echo job >>$T/jobs" >/dev/null 2>&1
[[ "$(wc -l <"$T/jobs")" == 1 ]] && pass "5. a failed fetch: the job after the call still runs" || fail "5. job did not run after a failed fetch"
"$SRC/$OA-orc/src/bash/scripts/desk-cron-update.sh" relative/path master >/dev/null 2>&1; rc=$?
(( rc == 2 )) && pass "5. a relative <src> is refused (exit 2)" || fail "5. relative src rc=$rc"

echo "cron-line-length: $fails failure(s)"
[ "$fails" -eq 0 ]
