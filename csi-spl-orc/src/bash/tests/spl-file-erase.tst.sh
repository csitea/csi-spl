#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_file_erase (erase one owner-discarded file_id), offline:
#   1. refusals: FILE_ID not 64 hex, a bad leg switch, every leg 0, a bad
#      tenant, DRY_RUN=2
#   2. dry run: lists the hub object and the box copies, deletes nothing
#      (no `storage rm`, every planted copy still there)
#   3. DRY_RUN=0: `storage rm` of exactly t/<tenant>/files/<id>, every copy
#      under every root removed, a neighbour file kept; reads back absent
#   4. CONTROL: a copy the rm cannot remove (a stubbed rm that does nothing)
#      fails the run with exit 3 and names the copy left behind
#   5. CONTROL: an object still present after the delete fails the hub leg
#   6. backup leg reports, never deletes: no rm against the bkp bucket
#   7. every gcloud call carries --account
#   8. the default roots (no FILE_ERASE_ROOTS) take the org's var dir and the
#      dir above the org dir from spl_run_paths: a fake <b>/opt/acme/acme-app
#      tree gets <b>/var/acme and <b>/opt, never this box's own; no tree: a
#      WARN on stderr and the fixed roots still listed
#   9. CONTROL: a root that resolves to /, or a relative one (it would follow
#      the cwd), is never a root; a trailing slash gives the canonical form
#  10. CONTROL: a newline (in FILE_ERASE_ROOTS, SPL_VAR_ORG_DIR, SPL_ORG_DIR or
#      a symlink's canonical target) never splits one candidate into several
#      roots, and leading blanks are not stripped into an absolute path
# All ids are synthetic; no gcloud, curl or rm leaves the stubs.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

FID=$(printf 'a%.0s' {1..64})
OTHER=$(printf 'b%.0s' {1..64})
mkdir -p "$T/stub"
cat >"$T/stub/gcloud" <<'STUB'
#!/bin/sh
echo "gcloud $*" >>"$STUB_LOG"
case "$*" in
  *"storage objects describe gs://csi-spl-dev-files/"*) [ -f "$T/obj" ] && exit 0; exit 1 ;;
  *"storage rm gs://csi-spl-dev-files/"*) [ "${OBJ_STICKS:-0}" = 1 ] || rm -f "$T/obj"; exit 0 ;;
  *"storage ls gs://csi-spl-bkp-dev/"*) [ -f "$T/bkp" ] && { printf '%s\n' "$3"; exit 0; }
    echo "ERROR: One or more URLs matched no objects." >&2; exit 1 ;;
esac
exit 0
STUB
cat >"$T/stub/curl" <<'STUB'
#!/bin/sh
echo "curl $*" >>"$STUB_LOG"
printf '%s' "${HUB_CODE:-404}"
STUB
chmod +x "$T/stub/gcloud" "$T/stub/curl"

# do_spl_cloud_cnf sources the live-account check, so the stub goes in after it.
PIN='do_gcp_pin_account(){ export GCP_ACCOUNT=tester@example.com; };
eval "$(declare -f do_spl_cloud_cnf | sed 1s/do_spl_cloud_cnf/_orig_cnf/)";
do_spl_cloud_cnf(){ _orig_cnf || return 1; do_gcp_require_live_account(){ return 0; }; };'

plant() {
  rm -rf "$T/r1" "$T/r2"
  mkdir -p "$T/r1/u1/.local/share/x/desk/t1/b1/spool/files" "$T/r2/tmp"
  : >"$T/r1/u1/.local/share/x/desk/t1/b1/spool/files/$FID"
  : >"$T/r2/tmp/$FID.part"
  : >"$T/r2/tmp/$OTHER"
  : >"$T/obj"
  : >"$T/calls.log"
}
erase() {
  SNIPPET="$PIN do_spl_file_erase" in_orc T="$T" HOME="$T/home" FILE_ERASE_SUDO= \
    FILE_ERASE_ROOTS="$T/r1:$T/r2" FILE_ID="$FID" TENANT=t1 "$@"
}

# --- 1. refusals ---------------------------------------------------------------------------
plant
for bad in "FILE_ID=abc" "FILE_ID=${FID^^}" "FILE_ID=${FID}0" "HUB_LEG=2" "TENANT=T1" "DRY_RUN=2"; do
  if erase "$bad" >"$T/o" 2>&1; then fail "accepts $bad"; else pass "refuses $bad"; fi
done
erase HUB_LEG=0 BOX_LEG=0 BKP_LEG=0 >"$T/o" 2>&1 && fail "accepts every leg 0" || pass "refuses every leg 0"
grep -q 'storage rm' "$T/calls.log" && fail "a refusal still deleted" || pass "refusals: no storage rm"

# --- 2. dry run ----------------------------------------------------------------------------
plant
o=$(erase 2>&1); rc=$?
(( rc == 0 )) && grep -q 'DRY RUN: nothing was deleted' <<<"$o" && pass "dry run: exit 0, says so" || fail "dry rc=$rc: $o"
grep -q 'hub_object=present (dry run)' <<<"$o" && grep -q 'box_copies=2 (dry run)' <<<"$o" && pass "dry run lists the object and the 2 copies" || fail "dry plan: $o"
grep -q 'storage rm' "$T/calls.log" && fail "DRY_RUN=1 ran storage rm" || pass "DRY_RUN=1: no storage rm"
[[ -f "$T/r1/u1/.local/share/x/desk/t1/b1/spool/files/$FID" && -f "$T/r2/tmp/$FID.part" && -f "$T/obj" ]] && pass "DRY_RUN=1: every copy still there" || fail "DRY_RUN=1 deleted something"

# --- 3. erase ------------------------------------------------------------------------------
plant
o=$(erase DRY_RUN=0 2>&1); rc=$?
(( rc == 0 )) && pass "DRY_RUN=0: exit 0" || fail "erase rc=$rc: $o"
[[ $(grep -c "storage rm gs://csi-spl-dev-files/t/t1/files/$FID " "$T/calls.log") == 1 ]] && pass "one storage rm of exactly t/t1/files/<id>" || fail "rm calls: $(grep 'storage rm' "$T/calls.log")"
grep -q 'hub_object=absent hub_get=404' <<<"$o" && pass "hub read-back: absent, GET 404" || fail "hub read-back: $o"
grep -q 'box_copies=0 roots=2' <<<"$o" && pass "box read-back: 0 copies under 2 roots" || fail "box read-back: $o"
[[ -z "$(find "$T/r1" "$T/r2" -name "*$FID*")" ]] && pass "no copy left on disk" || fail "copies left: $(find "$T/r1" "$T/r2" -name "*$FID*")"
[[ -f "$T/r2/tmp/$OTHER" ]] && pass "a neighbour file is kept" || fail "the neighbour file was deleted"

# --- 4. CONTROL: a copy left behind fails --------------------------------------------------
plant
printf '#!/bin/sh\necho "rm $*" >>"$STUB_LOG"\nexit 0\n' >"$T/stub/rm" && chmod +x "$T/stub/rm"
o=$(erase DRY_RUN=0 HUB_LEG=0 BKP_LEG=0 2>&1); rc=$?
rm -f "$T/stub/rm"
(( rc == 1 )) && grep -q 'box_copies=2' <<<"$o" && pass "CONTROL: copies left behind fail the run" || fail "copy left: rc=$rc $o"
grep -q "FAIL box: 2 copy(ies) left, first: .*$FID" <<<"$o" && pass "CONTROL: the failure names a copy left" || fail "copy-left text: $o"

# --- 5. CONTROL: an object that stays fails ------------------------------------------------
plant
o=$(erase DRY_RUN=0 BOX_LEG=0 BKP_LEG=0 OBJ_STICKS=1 2>&1); rc=$?
(( rc == 1 )) && grep -q 'hub_object=present' <<<"$o" && pass "CONTROL: an object still there fails the hub leg" || fail "sticky object: rc=$rc $o"
plant
o=$(erase DRY_RUN=0 BOX_LEG=0 BKP_LEG=0 HUB_CODE=200 2>&1); rc=$?
(( rc == 1 )) && pass "CONTROL: a GET answering 200 fails the hub leg" || fail "GET 200: rc=$rc $o"

# --- 6. backup leg: report only ------------------------------------------------------------
plant; : >"$T/bkp"
o=$(erase DRY_RUN=0 HUB_LEG=0 BOX_LEG=0 2>&1); rc=$?
(( rc == 0 )) && grep -q 'bkp_object=yes bkp_bucket=csi-spl-bkp-dev retention_days=' <<<"$o" && pass "bkp: reports the object held and the retention" || fail "bkp held: rc=$rc $o"
grep -q "owner's go for THAT delete" <<<"$o" && pass "bkp: says the delete needs the owner's go" || fail "bkp text: $o"
rm -f "$T/bkp"
o=$(erase DRY_RUN=0 HUB_LEG=0 BOX_LEG=0 2>&1)
grep -q 'bkp_object=no' <<<"$o" && pass "bkp: reports an absent object" || fail "bkp absent: $o"
grep -qE 'storage rm gs://csi-spl-bkp' "$T/calls.log" && fail "the bkp leg deleted" || pass "bkp: never a storage rm"

# --- 7. every gcloud call pinned --------------------------------------------------------------
plant; erase DRY_RUN=0 >/dev/null 2>&1
unpinned=$(grep '^gcloud ' "$T/calls.log" | grep -vc -- '--account=tester@example.com')
(( unpinned == 0 )) && pass "every gcloud call carries --account" || fail "$unpinned gcloud call(s) without --account"
grep -q "^gcloud storage objects describe" "$T/calls.log" && pass "CONTROL: the stub log records gcloud calls" || fail "CONTROL: no gcloud call recorded"

# --- 8. default roots derived from the tree (spl_run_paths, r18-05) ------------------------------
B="$T/b"; mkdir -p "$B/opt/acme/acme-app" "$B/var/acme"
roots() { SNIPPET='spl_file_erase_roots' in_orc FILE_ERASE_ROOTS= SPL_ORG_DIR= SPL_VAR_ORG_DIR= SPL_VAR_APP_DIR= "$@"; }
o=$(roots APP_PATH="$B/opt/acme/acme-app" 2>&1)
grep -qx "$B/var/acme" <<<"$o" && grep -qx "$B/opt" <<<"$o" && pass "8. a fake tree's roots: $B/var/acme and $B/opt" || fail "8. fake tree roots: $o"
[[ -z "$(grep -vE "^($B/|/home/|/mnt/data/home/|/root$|/var/spool-hub$|/var/tmp$|/tmp$)" <<<"$o")" ]] && pass "8. no other var or work root (none of this box's own)" || fail "8. extra roots: $(grep -vE "^($B/|/home/|/mnt/data/home/|/root$|/var/spool-hub$|/var/tmp$|/tmp$)" <<<"$o")"
mkdir -p "$B/alt"
o=$(roots APP_PATH="$B/opt/acme/acme-app" SPL_VAR_ORG_DIR="$B/alt" 2>&1)
grep -qx "$B/alt" <<<"$o" && ! grep -qx "$B/var/acme" <<<"$o" && pass "8. an env SPL_VAR_ORG_DIR wins" || fail "8. env SPL_VAR_ORG_DIR: $o"
o=$(SNIPPET='APP_PATH= PROJ_PATH= SPL_RUN_PATHS_TOP= spl_file_erase_roots' in_orc FILE_ERASE_ROOTS= SPL_ORG_DIR= SPL_VAR_ORG_DIR= SPL_VAR_APP_DIR= 2>&1)
grep -q 'WARN no tree for spl_run_paths' <<<"$o" && grep -qx /tmp <<<"$o" && pass "8. no tree: WARN, the fixed roots still listed" || fail "8. no tree: $o"

# --- 9. CONTROL: a root that resolves to / or follows the cwd is never searched (r18-05 W1) ---
mkdir -p "$T/cwd/relorg" "$T/cwd/relvar"; ln -sfn / "$T/to-root"
noroot() { ! grep -qx / <<<"$1" && ! grep -qxF -- "$2" <<<"$1" && ! grep -qF -- "$T/cwd" <<<"$1"; }
for bad in / // "$B/var/acme/../../../../../../../../.." "$T/to-root" relvar; do
  o=$(cd "$T/cwd" && roots APP_PATH="$B/opt/acme/acme-app" SPL_VAR_ORG_DIR="$bad" 2>/dev/null)
  noroot "$o" "$bad" && pass "9. SPL_VAR_ORG_DIR=$bad: neither it nor / is a root" || fail "9. SPL_VAR_ORG_DIR=$bad emitted: $o"
done
for bad in "$B/opt/acme/../../../../../../../../../x" relorg/x; do
  o=$(cd "$T/cwd" && roots APP_PATH="$B/opt/acme/acme-app" SPL_ORG_DIR="$bad" 2>/dev/null)
  noroot "$o" "${bad%/*}" && pass "9. SPL_ORG_DIR=$bad: neither ${bad%/*} nor / is a root" || fail "9. SPL_ORG_DIR=$bad emitted: $o"
done
o=$(roots APP_PATH="$B/opt/acme/acme-app" SPL_VAR_ORG_DIR="$B/alt/" 2>/dev/null)
grep -qxF "$B/alt" <<<"$o" && ! grep -qxF "$B/alt/" <<<"$o" && pass "9. a trailing slash: the canonical $B/alt is the root" || fail "9. trailing slash: $o"
o=$(roots APP_PATH="$B/opt/acme/acme-app" SPL_VAR_ORG_DIR= 2>/dev/null)
grep -qxF "$B/var/acme" <<<"$o" && pass "9. an empty SPL_VAR_ORG_DIR is refilled from the tree" || fail "9. empty value: $o"
o=$(cd "$T/cwd" && SNIPPET='spl_file_erase_roots' in_orc FILE_ERASE_ROOTS="/:$T/to-root:relvar:$B/alt/" 2>/dev/null)
[[ "$o" == "$B/alt" ]] && pass "9. FILE_ERASE_ROOTS gets the same refusal, canonical form" || fail "9. FILE_ERASE_ROOTS: $o"

# --- 10. CONTROL: a newline never splits one candidate into several roots (r18-05 W1, a-228) ---
NL="$T/nl"$'\n'"/"$'\n'"y"; NE="$T/ne"$'\n'"/etc"
mkdir -p "$NL" "$NE" "$T/cwd/y" "$B/spaced "; ln -sfn "$NL" "$T/link-nl"; ln -sfn "$NE" "$T/link-ne"
safe() { ! grep -qx / <<<"$1" && ! grep -qx y <<<"$1" && ! grep -qx /etc <<<"$1" && ! grep -qF -- "$T/nl" <<<"$1" && ! grep -qF -- "$T/ne" <<<"$1"; }
for v in "$T/link-nl" "$T/link-ne" $'/nonexistent\n/etc' $'/nonexistent\n/\ny'; do
  o=$(cd "$T/cwd" && SNIPPET='spl_file_erase_roots' in_orc FILE_ERASE_ROOTS="$v" 2>/dev/null)
  [[ -z "$o" ]] && pass "10. FILE_ERASE_ROOTS=${v//$'\n'/\\n}: no root" || fail "10. FILE_ERASE_ROOTS=${v//$'\n'/\\n} emitted: $o"
  o=$(cd "$T/cwd" && roots APP_PATH="$B/opt/acme/acme-app" SPL_VAR_ORG_DIR="$v" 2>/dev/null)
  safe "$o" && pass "10. SPL_VAR_ORG_DIR=${v//$'\n'/\\n}: no /, y or /etc" || fail "10. SPL_VAR_ORG_DIR=${v//$'\n'/\\n} emitted: $o"
done
o=$(cd "$T/cwd" && roots APP_PATH="$B/opt/acme/acme-app" SPL_ORG_DIR=$'/nonexistent\n/etc/sub' 2>/dev/null)
safe "$o" && pass "10. SPL_ORG_DIR with a newline: no /etc" || fail "10. SPL_ORG_DIR newline emitted: $o"
o=$(roots APP_PATH="$B/opt/acme/acme-app" SPL_VAR_ORG_DIR=" /etc" 2>/dev/null)
! grep -qx /etc <<<"$o" && pass "10. SPL_VAR_ORG_DIR=' /etc' (leading blank): not /etc" || fail "10. leading blank stripped: $o"
o=$(SNIPPET='spl_file_erase_roots' in_orc FILE_ERASE_ROOTS="$B/spaced " 2>/dev/null)
[[ "$o" == "$B/spaced " ]] && pass "10. a dir ending in a blank is kept as is" || fail "10. trailing-blank dir: '$o'"

(( fails == 0 )) || { echo "FAILED: $fails"; exit 1; }
echo "ALL PASS"
