#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9636 vendor-terms-check-cron.sh runs on a standby box only
# while its primary is off (spl_box_standby_gate, the tax-sync rule); ./run
# is a stub that counts its calls. Case 2 is the red: on origin/master the
# check ran with the primary on.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

ORC="$T/orc" D="$T/spool/dispatch"
mkdir -p "$ORC/src/bash/scripts" "$ORC/lib/bash/funcs" "$D"
cp "$PROJ_ROOT"/lib/bash/funcs/spl-{cloud-cnf,box-bench,box-standby}.func.sh "$ORC/lib/bash/funcs/"
cp "$PROJ_ROOT/src/bash/scripts/vendor-terms-check-cron.sh" "$ORC/src/bash/scripts/"
unset BOX_CRONS_ROLES FINANCE_PRIMARY_BOX SPOOL_BOX_TAG SPOOL_BOX_ENV
printf '#!/usr/bin/env bash\necho "${ENV:-unset} $DRY_RUN $*" >>"$CALLS"\necho "OK vendor terms: 9 of 9 unchanged"\n' >"$ORC/run"
chmod +x "$ORC/run"
NOW="$(date -u -d '2027-01-01T02:17:00Z' +%s)"

cron() { : >"$T/calls"; env -u ENV CALLS="$T/calls" SPOOL_ROOT="$T/spool" VENDOR_TERMS_NOW="$NOW" bash "$ORC/src/bash/scripts/vendor-terms-check-cron.sh" >"$T/o" 2>&1; }
# shellcheck disable=SC2059 # the lines are the format
boxenv() { printf "$1" >"$T/spool/box.env"; }
B='"box-b":{"state":"healthy","age":1}'
beats() { # BENCH_S|none VERDICTS
  printf '%s %s\n' $(( NOW - 30 )) "$2" >"$D/fleet.health"
  rm -f "$D"/fleet.bench.sent.*; echo '{"box-a":"benched","box-b":"ok"}' >"$D/fleet.bench"
  [[ "$1" == none ]] || printf '%s n - 0 -\nBox box-a benched\n' "$(date -u -d "@$(( NOW - $1 ))" +%Y-%m-%dT%H:%M:%SZ)" >"$D/fleet.bench.sent.box-a"
}
calls() { [[ -s "$T/calls" ]] && wc -l <"$T/calls" || echo 0; }

# --- 1. no standby: today's behaviour ------------------------------------------------
bad=""
cron; rc=$?; [[ $rc -eq 0 && "$(cat "$T/calls")" == "prd 0 -a do_spl_vendor_terms_check" ]] || bad+=" [no box.env rc=$rc $(cat "$T/calls" "$T/o")]"
boxenv 'SPOOL_BOX_TAG=box-a\nBOX_CRONS_ROLES=finance\n'
cron; rc=$?; [[ $rc -eq 0 && "$(calls)" == 1 ]] && ! grep -q standby "$T/o" || bad+=" [primary rc=$rc $(cat "$T/o")]"
[[ -z "$bad" ]] && pass "1. a box that is no standby runs the check once, in prd, where the issues live (SPL-10358)" || fail "1. no standby:$bad"

# --- 2. RED: standby, the primary on ----------------------------------------------
boxenv 'SPOOL_BOX_TAG=box-b\nBOX_CRONS_ROLES=tunnel, finance-standby\nFINANCE_PRIMARY_BOX=box-a\n'
beats none "{\"box-a\":{\"state\":\"healthy\",\"age\":3},$B}"
cron; rc=$?
[[ $rc -eq 0 && "$(calls)" == 0 && "$(grep -c 'SKIP standby: box-a is not benched' "$T/o")" == 1 ]] \
  && pass "2. a standby box with the primary on: one SKIP line, the action called 0 times" || fail "2. primary on: rc=$rc calls=$(calls) $(cat "$T/o")"

# --- 3. standby, the primary off ---------------------------------------------------
beats 1200 "{\"box-a\":{\"state\":\"degraded\",\"age\":1200},$B}"
cron; rc=$?
[[ $rc -eq 0 && "$(calls)" == 1 ]] && grep -q "OK standby runs: box-a is off" "$T/o" \
  && pass "3. a standby box with the primary off for 20 min runs the check once" || fail "3. primary off: rc=$rc $(cat "$T/o")"

# --- 4. standby, the primary's state unreadable ------------------------------------
bad=""
echo 'x{' >"$D/fleet.health"; cron; rc=$?; [[ $rc -eq 0 && "$(calls)" == 0 ]] && grep -q "SKIP standby: no readable box beats" "$T/o" || bad+=" [unreadable rc=$rc]"
rm -f "$D/fleet.health"; cron; rc=$?; [[ $rc -eq 0 && "$(calls)" == 0 ]] || bad+=" [no file rc=$rc]"
[[ -z "$bad" ]] && pass "4. the primary's state unreadable: no run" || fail "4. unreadable:$bad"

# --- 5. refusals -------------------------------------------------------------------
beats 1200 "{\"box-a\":{\"state\":\"degraded\",\"age\":1200},$B}"; bad=""
for e in 'SPOOL_BOX_TAG=box-b\nBOX_CRONS_ROLES=finance-standby\n' \
  'SPOOL_BOX_TAG=box-b\nBOX_CRONS_ROLES=finance-standby\nFINANCE_PRIMARY_BOX=box-b\n' \
  'BOX_CRONS_ROLES=finance-standby\nFINANCE_PRIMARY_BOX=box-a\n'; do
  boxenv "$e"; cron; rc=$?; [[ $rc -eq 2 && "$(calls)" == 0 ]] && grep -q FATAL "$T/o" || bad+=" [$e rc=$rc]"
done
[[ -z "$bad" ]] && pass "5. a standby box with no other primary or no box tag: refused, nothing run" || fail "5. refusals:$bad"

(( fails == 0 )) && echo "ALL PASS: vendor-terms-check-cron" || { echo "FAILED: $fails"; exit 1; }
