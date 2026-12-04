#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_private_overlay_drop / spl_private_overlay_drop (SPL-7243)
# on a synthetic origin, a synthetic reserve-cron checkout behind it, a stub
# crontab and a synthetic overlay. Every check has a failing control.
#   0. the FATAL order (the red control, the old teardown): the overlay line
#      gone while the cron checkout still names the placeholder ->
#      spl_private_resolve of its dev.env.yaml FATALs
#   1. a dirty cron checkout, or one off master -> refused, nothing dropped
#   2. trunk still names the placeholder -> refused, nothing dropped
#   3. a slug that is not the mapped one, an unmapped or malformed
#      placeholder, another box -> refused, nothing dropped
#   4. the dry run names the fast-forward and changes nothing
#   5. DRY_RUN=0: the checkout is fast-forwarded, ONLY that line goes (mode
#      600 kept), the cron checkout's dev.env.yaml still resolves, the
#      reserve is unpublished and the placeholder leaves <reserve>/dispatched
#      (every env), no slug in the output
#   6. no reserve cron line -> nothing to wait for, the line goes
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

g() { git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=master "$@"; }
OA=csi-spl
CNF="$OA-cnf/$OA"
g init -q --bare "$T/origin.git"
g clone -q "$T/origin.git" "$T/seed" 2>/dev/null
mkdir -p "$T/seed/$CNF" "$T/seed/$OA-orc"
printf 'env:\n  dns:\n    mapped_tenants: [ws-hidden-07, ws-hidden-20]\n' >"$T/seed/$CNF/dev.env.yaml"
printf 'env:\n  dns:\n    mapped_tenants: [ws-hidden-07]\n' >"$T/seed/$CNF/prd.env.yaml"
touch "$T/seed/$OA-orc/.keep"
g -C "$T/seed" add -A && g -C "$T/seed" commit -qm base && g -C "$T/seed" push -q origin master 2>/dev/null
g clone -q "$T/origin.git" "$T/cron" 2>/dev/null
g clone -q "$T/origin.git" "$T/app" 2>/dev/null

CT="$T/crontab"
printf '* * * * * cd %s/%s-orc && flock -n x env DRY_RUN=0 ./run -a do_spl_tenant_host_reserve >> y 2>&1 # %s:tenant-host-reserve\n' "$T/cron" "$OA" "$OA" >"$CT"
printf '#!/bin/sh\n[ "$1" = -l ] && cat "$CT_FILE"\n' >"$T/fake-crontab"; chmod +x "$T/fake-crontab"
OV="$T/overlay.yaml"
overlay() { printf 'workspaces:\n  ws-hidden-07: syn-seven\n  ws-hidden-20: rdy-0a1b2c3d  # reserved 2026-12-03T22:44:00Z\nforms_only:\n  - syn-seven\n' >"$OV"; chmod 600 "$OV"; cp "$OV" "$T/ov.orig"; }
RS="$T/reserve"; mkdir -p "$RS"
dispatched() { printf 'dev ws-hidden-20\ndev ws-hidden-07\nprd ws-hidden-20\n' >"$RS/dispatched"; rm -f "$RS/unpublished"; }
drop() {
  SNIPPET='spl_th_private_lib && do_spl_private_overlay_drop' in_orc APP_PATH="$T/app" SPL_PRIVATE_CNF="$OV" \
    CT_FILE="$CT" PRIVATE_OVERLAY_CRONTAB="$T/fake-crontab" RESERVE_STATE_DIR="$RS" SPOOL_DESK_BOX=sat \
    IN_ORC_RUN="spl-private-overlay-drop spl-tenant-host-provision spl-box-update-install-cron" "$@" 2>&1
}
resolves() {
  SNIPPET='spl_th_private_lib && spl_private_resolve "$IN" "$OUT"' in_orc SPL_PRIVATE_CNF="$OV" IN="$T/cron/$CNF/dev.env.yaml" OUT="$T/res.yaml" \
    IN_ORC_RUN=spl-tenant-host-provision 2>&1
}
unchanged() { cmp -s "$OV" "$T/ov.orig"; }
# trunk drops ws-hidden-20 from its cnf; the cron checkout stays behind
printf 'env:\n  dns:\n    mapped_tenants: [ws-hidden-07]\n' >"$T/seed/$CNF/dev.env.yaml"
g -C "$T/seed" commit -qam 'drop ws-hidden-20' && g -C "$T/seed" push -q origin master 2>/dev/null

# 0. the FATAL order: line gone, the cron checkout still names it
overlay
awk '!/^  ws-hidden-20:/' "$T/ov.orig" >"$OV"
out="$(resolves)"; rc=$?
[[ $rc -ne 0 ]] && grep -q 'names placeholder(s) the private overlay does not map: ws-hidden-20' <<<"$out" &&
  pass "0. the old order reproduced: the cron checkout's dev.env.yaml FATALs on ws-hidden-20" || fail "0. repro ($rc: $out)"

# 1. a dirty cron checkout, then one off master
overlay; dispatched
echo '# local' >>"$T/cron/$CNF/prd.env.yaml"
out="$(drop PRIVATE_DROP_TOKEN=ws-hidden-20 DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && unchanged && grep -q 'has local changes: nothing dropped' <<<"$out" && [[ ! -e "$RS/unpublished" ]] &&
  pass "1. a dirty cron checkout -> refused, nothing dropped" || fail "1. dirty ($rc: $out)"
g -C "$T/cron" checkout -q -- "$CNF/prd.env.yaml"
g -C "$T/cron" checkout -q -b side
overlay
out="$(drop PRIVATE_DROP_TOKEN=ws-hidden-20 DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && unchanged && grep -q "is on 'side', not master" <<<"$out" &&
  pass "1. a cron checkout off master -> refused, nothing dropped" || fail "1. off master ($rc: $out)"
g -C "$T/cron" checkout -q master

# 2. trunk still names the placeholder
overlay
out="$(drop PRIVATE_DROP_TOKEN=ws-hidden-07 DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && unchanged && grep -q "trunk's $OA-cnf still names ws-hidden-07" <<<"$out" &&
  pass "2. trunk still names it -> refused, nothing dropped" || fail "2. trunk ($rc: $out)"

# 3. wrong slug, unmapped, malformed, another box
overlay
out="$(drop PRIVATE_DROP_TOKEN=ws-hidden-20 PRIVATE_DROP_SLUG=syn-seven DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && unchanged && grep -q 'maps another slug' <<<"$out" && ! grep -q 'rdy-0a1b2c3d' <<<"$out" &&
  pass "3. another slug -> refused, no slug printed" || fail "3. slug ($rc: $out)"
out="$(drop PRIVATE_DROP_TOKEN=ws-hidden-31 DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && unchanged && grep -q 'does not map ws-hidden-31' <<<"$out" && pass "3. unmapped -> refused" || fail "3. unmapped ($rc: $out)"
out="$(drop PRIVATE_DROP_TOKEN='ws-hidden-2' DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && unchanged && grep -q 'must be a placeholder' <<<"$out" && pass "3. malformed -> refused" || fail "3. malformed ($rc: $out)"
out="$(drop PRIVATE_DROP_TOKEN=ws-hidden-20 SPOOL_DESK_BOX=boxb DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && unchanged && grep -q 'does not hold the master private overlay' <<<"$out" && pass "3. another box -> refused" || fail "3. box ($rc: $out)"

# 4. dry run
overlay
head0="$(g -C "$T/cron" rev-parse HEAD)"
out="$(drop PRIVATE_DROP_TOKEN=ws-hidden-20)"; rc=$?
[[ $rc -eq 0 ]] && unchanged && [[ "$(g -C "$T/cron" rev-parse HEAD)" == "$head0" ]] && grep -q 'DRY_RUN would fast-forward' <<<"$out" &&
  pass "4. dry run: names the fast-forward, changes nothing" || fail "4. dry ($rc: $out)"

# 5. the real drop
overlay; dispatched
out="$(drop PRIVATE_DROP_TOKEN=ws-hidden-20 PRIVATE_DROP_SLUG=rdy-0a1b2c3d DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && "$(g -C "$T/cron" rev-parse HEAD)" == "$(g -C "$T/origin.git" rev-parse master)" ]] &&
  [[ "$(cat "$OV")" == "$(awk '!/^  ws-hidden-20:/' "$T/ov.orig")" && "$(stat -c %a "$OV")" == 600 ]] &&
  pass "5. the cron checkout fast-forwarded, only the ws-hidden-20 line gone, mode 600" || fail "5. drop ($rc: $out; $(cat "$OV"))"
out2="$(resolves)"; rc=$?
[[ $rc -eq 0 ]] && grep -q 'syn-seven' "$T/res.yaml" && pass "5. the cron checkout's dev.env.yaml still resolves after the drop" || fail "5. resolve ($rc: $out2)"
[[ -e "$RS/unpublished" && "$(cat "$RS/dispatched")" == "dev ws-hidden-07" ]] &&
  pass "5. reserve unpublished, ws-hidden-20 out of dispatched (dev and prd)" || fail "5. reserve state ($(cat "$RS/dispatched"))"
! grep -q 'rdy-0a1b2c3d' <<<"$out" && pass "5. no slug in the output" || fail "5. slug printed: $out"

# 6. no reserve cron line
overlay; : >"$CT"
out="$(drop PRIVATE_DROP_TOKEN=ws-hidden-20 DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && ! grep -q 'ws-hidden-20' "$OV" && grep -q 'no tenant-host-reserve cron line here' <<<"$out" &&
  pass "6. no reserve cron line -> nothing to wait for, the line goes" || fail "6. no cron ($rc: $out)"

echo "spl-private-overlay-drop: $fails failure(s)"
exit "$fails"
