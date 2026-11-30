#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_channel_move_pickup_install_cron (spec 169 section 10 row
# T16b) with a stub crontab and a stub desk-cron checkout. Every check has a
# failing control.
#   1. the dry run prints the diff and changes nothing
#   2. install: ONE line every 5 minutes, tagged `# csi-spl:channel-move-pickup`,
#      cd into the desk-cron checkout, PATH with /usr/local/bin, ENV and
#      DRY_RUN=0, under flock -n; the other lines kept, the log dir made
#   3. a second install changes nothing; another ENV replaces the one line
#   4. check: passes when installed, fails when not
#   5. remove: only the tagged line goes (a longer tag stays)
#   6. refused, nothing written: no ENV, a bad ENV, a bad action, a bad
#      DRY_RUN, an agent worktree as the checkout
#   7. no override: the lock and cron.out under $SPL_VAR_APP_DIR/channel-move-pickup
#   8. the tick the line runs does nothing on a box that does not hold the orch
#      lease (lease.orch read from the spool root, as cron runs it): no hub call
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v flock >/dev/null || { echo "SKIP: no flock"; exit 0; }

SRC="$T/shared"; mkdir -p "$SRC/csi-spl-orc" "$T/bin"
printf '#!/bin/sh\n' >"$SRC/csi-spl-orc/run"; chmod +x "$SRC/csi-spl-orc/run"
cat >"$T/bin/crontab" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = -l ]; then cat "$FAKE_CRONTAB" 2>/dev/null; exit 0; fi
cp "$1" "$FAKE_CRONTAB"
EOF
chmod +x "$T/bin/crontab"
CT="$T/crontab"
printf '* * * * * x # csi-spl:spawn-place\n*/5 * * * * y # csi-spl:channel-move-pickup-not-this\n' >"$CT"
cron() {
  # shellcheck disable=SC2016 # the action runs in the child shell
  env -u CHANNEL_MOVE_PICKUP_CRON_ACTION PATH="$T/bin:$PATH" FAKE_CRONTAB="$CT" DESK_CRON_SRC="$SRC" \
    CHANNEL_MOVE_PICKUP_CRON_LOG_DIR="$T/log" PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPL_ORG_APP=csi-spl ENV=prd "$@" bash -c '
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    source "$PROJ_PATH/src/bash/run/spl-desk-install-service.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-channel-move-pickup-install-cron.func.sh"
    do_spl_channel_move_pickup_install_cron' 2>&1
}
tagged() { grep -c ' # csi-spl:channel-move-pickup$' "$CT"; }
WANT="*/5 * * * * cd $SRC/csi-spl-orc && PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:\$HOME/.local/bin ENV=prd DRY_RUN=0 flock -n $T/log/channel-move-pickup.lock ./run -a do_spl_channel_move_pickup >> $T/log/cron.out 2>&1 # csi-spl:channel-move-pickup"

# 1. dry run
cp "$CT" "$T/ct.0"
out="$(cron)"; rc=$?
[[ $rc -eq 0 ]] && cmp -s "$CT" "$T/ct.0" && grep -qF "+$WANT" <<<"$out" && grep -q 'OK DRY_RUN nothing was touched' <<<"$out" && [[ ! -e "$T/log" ]] \
  && pass "1. the dry run prints the line it would add and changes nothing" || fail "1. dry run (rc=$rc: $out)"

# 2. install
out="$(cron DRY_RUN=0)"; rc=$?
line="$(grep ' # csi-spl:channel-move-pickup$' "$CT")"
[[ $rc -eq 0 && "$(tagged)" == 1 && "$line" == "$WANT" ]] \
  && pass "2. one line every 5 min from the desk-cron checkout, ENV=prd DRY_RUN=0 under flock -n" || fail "2. install (rc=$rc: $out; $(cat "$CT"))"
grep -q 'spawn-place$' "$CT" && grep -q 'channel-move-pickup-not-this$' "$CT" && [[ -d "$T/log" ]] \
  && pass "2. ...the other lines kept (a longer tag too), the log dir made" || fail "2. others ($(cat "$CT"))"

# 3. idempotent
cp "$CT" "$T/ct.1"
out="$(cron DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && "$(tagged)" == 1 ]] && cmp -s "$CT" "$T/ct.1" && pass "3. a second install changes nothing" || fail "3. ($rc: $out; $(cat "$CT"))"
out="$(cron DRY_RUN=0 ENV=dev)"; rc=$?
[[ $rc -eq 0 && "$(tagged)" == 1 ]] && grep -q 'ENV=dev DRY_RUN=0 flock' "$CT" && ! grep -q 'ENV=prd DRY_RUN=0 flock' "$CT" \
  && pass "3. control: another ENV replaces the one tagged line, never adds a second" || fail "3. control ($rc: $out; $(cat "$CT"))"
cron DRY_RUN=0 >/dev/null

# 4. check
out="$(cron CHANNEL_MOVE_PICKUP_CRON_ACTION=check)"; rc=$?
[[ $rc -eq 0 ]] && grep -q 'OK the channel move pick-up is installed' <<<"$out" && ! grep -q 'other settings' <<<"$out" \
  && pass "4. check passes when installed" || fail "4. check ($rc: $out)"

# 5. remove
out="$(cron DRY_RUN=0 CHANNEL_MOVE_PICKUP_CRON_ACTION=remove)"; rc=$?
[[ $rc -eq 0 && "$(tagged)" == 0 ]] && grep -q 'spawn-place$' "$CT" && grep -q 'channel-move-pickup-not-this$' "$CT" \
  && pass "5. remove: only the tagged line goes" || fail "5. remove ($rc: $out; $(cat "$CT"))"
out="$(cron CHANNEL_MOVE_PICKUP_CRON_ACTION=check)"; rc=$?
[[ $rc -ne 0 ]] && grep -q 'NOT installed' <<<"$out" && pass "4. control: check fails when not installed" || fail "4. control ($rc: $out)"

# 6. refusals, nothing written
cp "$CT" "$T/ct.2"
r6=""
for args in "ENV=" "ENV=stage" "CHANNEL_MOVE_PICKUP_CRON_ACTION=nuke" "DRY_RUN=2"; do
  # shellcheck disable=SC2086 # one VAR=value word each
  out="$(cron DRY_RUN=0 $args)"; rc=$?
  { [[ $rc -ne 0 ]] && grep -q FATAL <<<"$out" && cmp -s "$CT" "$T/ct.2"; } || r6+=" [$args rc=$rc: $out]"
done
[[ -z "$r6" ]] && pass "6. no ENV, a bad ENV, a bad action and a bad DRY_RUN are refused, nothing written" || fail "6.$r6"
mkdir -p "$T/x-wt/c-999/csi-spl-orc"
out="$(cron DRY_RUN=0 DESK_CRON_SRC="$T/x-wt/c-999")"; rc=$?
[[ $rc -ne 0 ]] && grep -q 'is an agent worktree' <<<"$out" && cmp -s "$CT" "$T/ct.2" \
  && pass "6. an agent worktree as the checkout is refused, nothing written" || fail "6. worktree ($rc: $out)"

# 7. no override: the log dir derives from SPL_VAR_APP_DIR
out="$(cron CHANNEL_MOVE_PICKUP_CRON_LOG_DIR= SPL_VAR_APP_DIR="$T/var")"; rc=$?
[[ $rc -eq 0 ]] && grep -qF "flock -n $T/var/channel-move-pickup/channel-move-pickup.lock " <<<"$out" \
  && grep -qF ">> $T/var/channel-move-pickup/cron.out 2>&1" <<<"$out" && [[ ! -e "$T/var" ]] \
  && pass "7. no CHANNEL_MOVE_PICKUP_CRON_LOG_DIR: lock and cron.out under \$SPL_VAR_APP_DIR/channel-move-pickup, a dry run creates nothing" \
  || fail "7. default log dir ($rc: $out)"

# 8. the tick on a box without the orch lease: the line's own env, lease.orch
#    from the spool root (no CHANNEL_MOVE_PICKUP_HOLDER), no hub call
cat >"$T/hub" <<'EOF'
#!/usr/bin/env bash
echo "hub $(cat)" >>"$HUB_LOG"
echo '{"moves":[]}'
EOF
chmod +x "$T/hub"
tick() {
  : >"$T/hub.log"; mkdir -p "$T/spool/dispatch"; printf '%s 0\n' "$1" >"$T/spool/dispatch/lease.orch"
  # shellcheck disable=SC2016 # the action runs in the child shell
  env -u CHANNEL_MOVE_PICKUP_HOLDER PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-here \
    HUB_LOG="$T/hub.log" CHANNEL_MOVE_HUB_CMD="$T/hub" CHANNEL_MOVE_STATE="$T/state" GCP_ACCOUNT=pinned@example.com ENV=prd DRY_RUN=0 bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
    do_spl_channel_move_pickup' 2>&1 </dev/null
}
out="$(tick c-001@box-other)"; rc=$?
[[ $rc -eq 0 && ! -s "$T/hub.log" ]] && grep -q 'held on box-other' <<<"$out" \
  && pass "8. the tick on a box without the orch lease: rc 0, no hub call" || fail "8. other box (rc=$rc: $out; $(cat "$T/hub.log"))"
out="$(tick c-001@box-here)"; rc=$?
grep -q '"op":"open"' "$T/hub.log" \
  && pass "8. control: on the holder's box the same tick asks the hub for open moves" || fail "8. control (rc=$rc: $out; $(cat "$T/hub.log"))"

echo "spl-channel-move-pickup-install-cron: ${fails} failure(s)"
[[ "$fails" -eq 0 ]]
