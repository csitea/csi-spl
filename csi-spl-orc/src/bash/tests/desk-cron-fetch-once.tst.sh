#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the desk-cron prefix (spl_desk_cron_update_pre) fetches a checkout
#          ONCE per interval, not once per crontab line (SPL-8698). On sat up to
#          14 lines started in the same minute and each one ran its own
#          `git fetch`: ~1,700 processes per 10 min of cron's churn.
#          A scratch bare origin + clone; a `git` shim on PATH counts the
#          fetches, then runs the real git.
#   1. 14 lines in the same minute: ONE fetch, and every line still checks
#      out origin/master (HEAD == origin's master); a line on a fresh stamp
#      with HEAD moved off trunk fetches nothing and still checks out
#   2. the default interval is 50 (the line carries ">= 50"); a stamp 49 s
#      old does not fetch; one 50 s old fetches and HEAD moves to the new
#      trunk commit (no job loses its update)
#   3. CONTROL: DESK_CRON_FETCH_MIN_S=0, every line fetches (14 of 14), the
#      count the old prefix made
#   4. a stamp in the future (clock set back) counts as old: it fetches
#   5. a failed fetch: no checkout, no stamp, the job after the prefix runs
#   6. a stamp it cannot write: it still fetches and checks out
#   7. the line carries no percent sign (cron turns one into a newline)
#   8. two lines started together on an empty stamp, the fetch slowed: the
#      lock makes it ONE fetch, both jobs run
#------------------------------------------------------------------------------
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$HERE/../../../lib/bash/funcs/spl-desk-cron-lock.func.sh"
T="$(mktemp -d)"; trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*"; fails=$((fails + 1)); }

REAL_GIT="$(command -v git)"
mkdir -p "$T/bin"
cat >"$T/bin/git" <<EOF
#!/bin/bash
for a in "\$@"; do [ "\$a" = fetch ] && { echo fetch >>"$T/fetches"; [ -f "$T/fetch-slow" ] && sleep 0.4; break; }; done
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$T/bin/git"
export PATH="$T/bin:$PATH"
G=(git -c user.name=t -c user.email=t@example.com)

"${G[@]}" init -q -b master "$T/seed" && echo 1 >"$T/seed/f" && "${G[@]}" -C "$T/seed" add f &&
  "${G[@]}" -C "$T/seed" commit -q -m one
git clone -q --bare "$T/seed" "$T/origin.git"
git clone -q "$T/origin.git" "$T/src" && git -C "$T/src" checkout -q --detach origin/master
advance() { echo "$1" >"$T/seed/f" && "${G[@]}" -C "$T/seed" commit -q -am "$1" && git -C "$T/seed" push -q "$T/origin.git" master; }
fetches() { [ -f "$T/fetches" ] && wc -l <"$T/fetches" | tr -d ' ' || echo 0; }
lines() {  # <n> <pre>: run n crontab lines, each "<pre>echo job" through sh, one after the other
  local _; : >"$T/fetches"; : >"$T/jobs"
  for _ in $(seq 1 "$1"); do sh -c "${2}echo job >>$T/jobs" >/dev/null 2>&1; done
}
stamp="$(git -C "$T/src" rev-parse --absolute-git-dir)/desk-cron-fetch.at"
# shellcheck source=../../../lib/bash/funcs/spl-desk-cron-lock.func.sh
source "$LIB"
PRE="$(unset DESK_CRON_FETCH_MIN_S; spl_desk_cron_update_pre "$T/src" master)"

# 1. one fetch for 14 lines, every line checks out
advance two
lines 14 "$PRE"
n="$(fetches)"; j="$(wc -l <"$T/jobs" | tr -d ' ')"
[ "$n" = 1 ] && [ "$j" = 14 ] && [ "$(git -C "$T/src" rev-parse HEAD)" = "$(git -C "$T/origin.git" rev-parse master)" ] &&
  pass "1. 14 lines in one minute: $n fetch, $j jobs ran, HEAD on trunk" || fail "1. fetches=$n jobs=$j (want 1 and 14)"
git -C "$T/src" checkout -q --detach HEAD~1
lines 1 "$PRE"
[ "$(fetches)" = 0 ] && [ "$(git -C "$T/src" rev-parse HEAD)" = "$(git -C "$T/origin.git" rev-parse master)" ] &&
  pass "1. a fresh stamp, HEAD moved off trunk: no fetch, the line checks out trunk" || fail "1. fresh stamp: fetches=$(fetches) HEAD not back on trunk"

# 2. the default interval is 50: a stamp 49 s old does not fetch, one 50 s old does
[[ "$PRE" == *'>= 50 '* ]] && pass "2. the default line carries the interval >= 50" || fail "2. no '>= 50' in: $PRE"
advance three
for _ in 1 2 3; do  # a second that turns between the stamp and the line makes it 50 s: try again
  s0=$EPOCHSECONDS; echo $(( s0 - 49 )) >"$stamp"; lines 1 "$PRE"; [ "$EPOCHSECONDS" = "$s0" ] && break
done
[ "$(fetches)" = 0 ] && pass "2. a stamp 49 s old: no fetch" || fail "2. a stamp 49 s old: fetches=$(fetches) (want 0)"
echo $(( EPOCHSECONDS - 50 )) >"$stamp"
lines 1 "$PRE"
[ "$(fetches)" = 1 ] && [ "$(git -C "$T/src" rev-parse HEAD)" = "$(git -C "$T/origin.git" rev-parse master)" ] &&
  pass "2. a stamp 50 s old: the next line fetches and HEAD moves to the new trunk" || fail "2. fetches=$(fetches) HEAD not on trunk"

# 3. CONTROL: interval 0, every line fetches
PRE0="$(DESK_CRON_FETCH_MIN_S=0 spl_desk_cron_update_pre "$T/src" master)"
lines 14 "$PRE0"
[ "$(fetches)" = 14 ] && pass "3. CONTROL: DESK_CRON_FETCH_MIN_S=0, 14 of 14 lines fetch" || fail "3. control fetches=$(fetches)"

# 4. a future stamp counts as old
echo $(( EPOCHSECONDS + 3600 )) >"$stamp"
lines 1 "$PRE"
[ "$(fetches)" = 1 ] && pass "4. a stamp in the future: the line fetches" || fail "4. fetches=$(fetches)"

# 5. a failed fetch: no checkout, no stamp, the job still runs
advance four
rm -f "$stamp"; git -C "$T/src" remote set-url origin "$T/nowhere.git"
lines 1 "$PRE"
[ ! -e "$stamp" ] && [ "$(wc -l <"$T/jobs" | tr -d ' ')" = 1 ] &&
  [ "$(git -C "$T/src" rev-parse HEAD)" != "$(git -C "$T/origin.git" rev-parse master)" ] &&
  pass "5. a failed fetch: no stamp, no checkout, the job still ran" || fail "5. stamp/job/HEAD after a failed fetch"
git -C "$T/src" remote set-url origin "$T/origin.git"

# 6. an unwritable stamp: it still fetches and checks out
if [ "$(id -u)" != 0 ]; then
  echo 1 >"$stamp" && chmod 444 "$stamp"
  lines 2 "$PRE"
  [ "$(fetches)" = 2 ] && [ "$(git -C "$T/src" rev-parse HEAD)" = "$(git -C "$T/origin.git" rev-parse master)" ] &&
    pass "6. an unwritable stamp: every line fetches (2 of 2) and HEAD is on trunk" || fail "6. fetches=$(fetches)"
  chmod 644 "$stamp"
else
  pass "6. skipped as root (a 444 file is writable)"
fi

# 7. no percent sign in the line
[[ "$PRE" != *%* ]] && pass "7. the line carries no percent sign" || fail "7. a % in: $PRE"

# 8. two lines at once on an empty stamp: the lock serialises them, one fetch
advance five
rm -f "$stamp"; : >"$T/fetch-slow"; : >"$T/fetches"; : >"$T/jobs"
sh -c "${PRE}echo job >>$T/jobs" >/dev/null 2>&1 &
p1=$!
sh -c "${PRE}echo job >>$T/jobs" >/dev/null 2>&1 &
wait "$p1" $!
rm -f "$T/fetch-slow"
[ "$(fetches)" = 1 ] && [ "$(wc -l <"$T/jobs" | tr -d ' ')" = 2 ] &&
  pass "8. two lines at once: 1 fetch, 2 jobs ran" || fail "8. two lines at once: fetches=$(fetches) jobs=$(wc -l <"$T/jobs" | tr -d ' ') (want 1 and 2)"

echo "desk-cron-fetch-once: $fails failure(s)"
[ "$fails" -eq 0 ]
