#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Tests for do_fleet_logrotate_install (disk hygiene round row 01, SPL-2233).
# Everything runs in a temp root: no real /etc, no real log. The rotation and
# the age cleanup are done by the real logrotate and systemd-tmpfiles, as the
# current user (su to oneself needs no root).
#   1. Red control: a planted 60 MB log stays unrotated with no csi-spl config
#   2. DRY_RUN=1 (default) prints both files and their diff, writes nothing
#   3. DRY_RUN=0 writes both files 0644 with the plan's directives and su lines
#   4. Green: with the config the 60 MB log is copied, compressed, truncated;
#      a fresh small log is left alone
#   5. Dated logs: a 20-day-old csi-spl-orc.<date>.log is removed by the
#      tmpfiles rule, a 2-day-old one stays (red: both present before it)
#   6. A second DRY_RUN=0 is idempotent ("unchanged")
#   7. A drifted file on the box shows as a diff under DRY_RUN=1
#   8. Users from the cnf (box_owner_user / box_agent_user)
#   9. An unknown user fails fast and writes nothing
#  10. DRY_RUN=0 without root and without a test root is refused
#  11. ./run -a do_fleet_logrotate_install runs through the harness
#  12. With no FLEET_LOGROTATE_VAR_DIR the var root is SPL_VAR_ORG_DIR
#      (spl_run_paths); with no tree at all the run is refused, rc 1
#  13. The auth.log rule (SPL-7633): ignoreduplicates, daily, maxsize 200M,
#      rotate 7, compress, delaycompress, the rsyslog-rotate postrotate, no su
#  14. Red control: the same rule without ignoreduplicates, next to a
#      distro-style rsyslog file naming auth.log, is a duplicate error, rc 1
#  15. logrotate -d on a temp root (csi-spl + that rsyslog file): no
#      duplicate error, rc 0; the action's own check reads the rsyslog file
#  16. A fake auth.log past maxsize is rotated by size alone, then (-f) the
#      old copy is compressed; rotated once per run, the postrotate ran
#  17. A rendered config logrotate -d rejects is not written (DRY_RUN=0)
#  18. /mnt/data/tmp rule (SPL-7641): absent when /mnt/data does not exist
#  19. Red control: without the /mnt/data/tmp rule, 5-day-old entries stay
#  20. Green: when /mnt/data exists, rendered tmpfiles.d rule ages out
#      /mnt/data/tmp > 3d; verified with systemd-tmpfiles --clean --dry-run
#      (when supported) and --clean on a temp root
#  21. FLEET_LOGROTATE_DATA_TMP_AGE_D override and invalid value refused
#------------------------------------------------------------------------------
set -uo pipefail

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
UTL_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC_SH="$UTL_ROOT/src/bash/run/fleet-logrotate-install.func.sh"
LOGROTATE=$(command -v logrotate || echo /usr/sbin/logrotate)
TMPFILES=$(command -v systemd-tmpfiles || true)

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
ME=$(id -un)
VAR="$T/var/csi" HOMEDIR="$T/home"
SCRATCH="$HOMEDIR/.cache/csi-spl/tmp-scratch-sweep.log"
CRON="$VAR/csi-spl/desk-reconcile/cron-prd.out"
DISK="$VAR/csi-spl/box-disk-sweep/box-disk-sweep.log"
DATED="$VAR/csi-spl-desk-cron/csi-spl-orc/dat/log/bash"
mkdir -p "$(dirname "$SCRATCH")" "$(dirname "$CRON")" "$(dirname "$DISK")" "$DATED"
head -c 60M /dev/zero >"$SCRATCH"
echo fresh >"$DISK"
echo old >"$DATED/csi-spl-orc.20260901.log"; touch -d '20 days ago' "$DATED/csi-spl-orc.20260901.log"
echo new >"$DATED/csi-spl-orc.20260914.log"; touch -d '2 days ago' "$DATED/csi-spl-orc.20260914.log"

# run_it [VAR=val...]: the action in a subshell against the temp root.
run_it() {
  (
    export FLEET_LOGROTATE_ROOT="$T" FLEET_LOGROTATE_VAR_DIR="$VAR" FLEET_LOGROTATE_AGENT_HOME="$HOMEDIR"
    export FLEET_LOGROTATE_OWNER_USER="$ME" FLEET_LOGROTATE_AGENT_USER="$ME" FLEET_LOGROTATE_CNF=/nonexistent
    export FLEET_LOGROTATE_AUTH_LOG="$T/log/auth.log" FLEET_LOGROTATE_AUTH_POSTROTATE="touch $T/log/post-hup"
    for kv in "$@"; do export "${kv?}"; done
    do_log() { echo "$*"; }
    # shellcheck source=/dev/null
    source "$FUNC_SH"
    do_fleet_logrotate_install
  )
}
LR="$T/etc/logrotate.d/csi-spl" TF="$T/etc/tmpfiles.d/csi-spl.conf"
size() { stat -c %s "$1" 2>/dev/null || echo missing; }
has_directives() {
  local d
  for d in copytruncate "maxsize 50M"; do
    [[ $(grep -cx "    $d" "$LR") -eq 2 ]] || return 1
  done
  for d in "rotate 7" compress missingok; do
    [[ $(grep -cx "    $d" "$LR") -eq 3 ]] || return 1
  done
}

# 1. red control
mkdir -p "$T/etc/logrotate.d"
"$LOGROTATE" -s "$T/state" "$T/etc/logrotate.d" >/dev/null 2>&1
red="size=$(size "$SCRATCH") gz=$(ls "$SCRATCH".1.gz 2>/dev/null | wc -l)"
echo "  red control before install: $red"
[[ "$red" == "size=62914560 gz=0" ]] && pass "1. red: planted 60 MB log unrotated without the config ($red)" \
  || fail "1. red control: $red"

# 2. dry run
out=$(run_it 2>&1); rc=$?
if [[ $rc -eq 0 && ! -e "$LR" && ! -e "$TF" ]] && grep -q "PLAN $LR:" <<<"$out" && grep -q "PLAN $TF:" <<<"$out" \
  && grep -q "^  +++ $LR (new)" <<<"$out" && grep -q "rendered config.*rc=0" <<<"$out"; then
  pass "2. DRY_RUN=1 prints both files + diff, logrotate -d rc=0, writes nothing"
else
  fail "2. dry run (rc=$rc): $out"
fi

# 3. write
out=$(run_it DRY_RUN=0 2>&1); rc=$?
if [[ $rc -eq 0 && "$(stat -c %a "$LR" 2>/dev/null)" == 644 && "$(stat -c %a "$TF" 2>/dev/null)" == 644 ]] \
  && grep -qx "    su $ME $(id -gn)" "$LR" && [[ $(grep -c '^    su ' "$LR") -eq 2 ]] \
  && has_directives \
  && grep -qx "e $DATED - - - m:14d" "$TF"; then
  pass "3. DRY_RUN=0 writes both files 0644: copytruncate, maxsize 50M, rotate 7, compress, missingok, 2 su lines"
else
  fail "3. write (rc=$rc): $out $(cat "$LR" "$TF" 2>&1)"
fi

# 4. green
"$LOGROTATE" -s "$T/state" "$LR"; lrc=$?
green="rc=$lrc size=$(size "$SCRATCH") gz=$(ls "$SCRATCH".1.gz 2>/dev/null | wc -l) fresh=$(cat "$DISK")"
echo "  after install: $green"
[[ "$green" == "rc=0 size=0 gz=1 fresh=fresh" ]] && pass "4. green: 60 MB log rotated + truncated, fresh log kept ($green)" \
  || fail "4. green: $green"

# 5. dated logs
before=$(ls "$DATED" | tr '\n' ' ')
if [[ -z "$TMPFILES" ]]; then
  fail "5. no systemd-tmpfiles on this box"
else
  "$TMPFILES" --clean "$TF" >/dev/null 2>&1; trc=$?
  after=$(ls "$DATED" | tr '\n' ' ')
  echo "  dated before: $before| after: $after"
  [[ $trc -eq 0 && "$before" == "csi-spl-orc.20260901.log csi-spl-orc.20260914.log " && "$after" == "csi-spl-orc.20260914.log " ]] \
    && pass "5. tmpfiles removes the 20-day-old dated log, keeps the 2-day-old one" \
    || fail "5. dated logs (rc=$trc): before=$before after=$after"
fi

# 6. idempotent
out=$(run_it DRY_RUN=0 2>&1); rc=$?
[[ $rc -eq 0 && $(grep -c ' unchanged$' <<<"$out") -eq 2 ]] && pass "6. second DRY_RUN=0 leaves both files unchanged" \
  || fail "6. idempotent (rc=$rc): $out"

# 7. drift
sed -i 's/rotate 7/rotate 3/' "$LR"
out=$(run_it 2>&1); rc=$?
[[ $rc -eq 0 ]] && grep -q '^  -    rotate 3' <<<"$out" && grep -q '^  +    rotate 7' <<<"$out" && grep -q 'rotate 3' "$LR" \
  && pass "7. a drifted box file shows as a diff and stays untouched under DRY_RUN=1" || fail "7. drift (rc=$rc): $out"

# 8. cnf users
printf 'env:\n  steps:\n    "060-gcp-vm-satellite":\n      box_owner_user: %s\n      box_agent_user: %s\n' "$ME" "$ME" >"$T/cnf.yaml"
if command -v yq >/dev/null 2>&1; then
  out=$(run_it FLEET_LOGROTATE_OWNER_USER= FLEET_LOGROTATE_AGENT_USER= USER=nobody-here FLEET_LOGROTATE_CNF="$T/cnf.yaml" 2>&1); rc=$?
  [[ $rc -eq 0 && $(grep -c "^  |     su $ME " <<<"$out") -eq 2 ]] && pass "8. users come from cnf box_owner_user / box_agent_user" \
    || fail "8. cnf users (rc=$rc): $out"
else
  fail "8. no yq on this box"
fi

# 9. unknown user
rm -rf "${T:?}/etc"
out=$(run_it DRY_RUN=0 FLEET_LOGROTATE_AGENT_USER=no-such-user-x9 2>&1); rc=$?
[[ $rc -ne 0 && ! -e "$LR" ]] && grep -q "ERROR no OS user no-such-user-x9" <<<"$out" \
  && pass "9. unknown user fails fast, nothing written" || fail "9. unknown user (rc=$rc): $out"

# 10. root guard
if [[ "$(id -u)" == "0" ]]; then
  pass "10. skipped: running as root"
else
  out=$(run_it DRY_RUN=0 FLEET_LOGROTATE_ROOT= 2>&1); rc=$?
  [[ $rc -ne 0 ]] && grep -q "run it as root" <<<"$out" && pass "10. DRY_RUN=0 on the real /etc refused without root" \
    || fail "10. root guard (rc=$rc): $out"
fi

# 11. harness
out=$(cd "$UTL_ROOT" && FLEET_LOGROTATE_ROOT="$T" FLEET_LOGROTATE_VAR_DIR="$VAR" FLEET_LOGROTATE_AGENT_HOME="$HOMEDIR" \
  FLEET_LOGROTATE_OWNER_USER="$ME" FLEET_LOGROTATE_AGENT_USER="$ME" ./run -a do_fleet_logrotate_install 2>&1); rc=$?
[[ $rc -eq 0 ]] && grep -q "PLAN $LR:" <<<"$out" && pass "11. ./run -a do_fleet_logrotate_install (dry run) succeeds" \
  || fail "11. harness (rc=$rc): $out"

# 12. derived var root; no tree -> refused
out=$(run_it FLEET_LOGROTATE_VAR_DIR= SPL_VAR_ORG_DIR="$T/v" 2>&1); rc=$?
[[ $rc -eq 0 ]] && grep -qF "$T/v/csi-spl/desk-reconcile/cron-prd.out $T/v/csi-spl/box-disk-sweep/box-disk-sweep.log {" <<<"$out" \
  && pass "12. no FLEET_LOGROTATE_VAR_DIR: the logs are under SPL_VAR_ORG_DIR" || fail "12. derived var dir (rc=$rc): $out"
out=$(run_it FLEET_LOGROTATE_VAR_DIR= SPL_RUN_PATHS_TOP= APP_PATH= PROJ_PATH= SPL_VAR_ORG_DIR= 2>&1); rc=$?
[[ $rc -eq 1 ]] && grep -q "ERROR cannot derive the var dir" <<<"$out" \
  && pass "12. no tree and no FLEET_LOGROTATE_VAR_DIR: refused, rc 1" || fail "12. no tree (rc=$rc): $out"

# 13-17: the box's auth.log (SPL-7633), in a second temp root
A="$T/a"; AUTH="$A/log/auth.log" RS="$A/etc/logrotate.d/rsyslog" ALR="$A/etc/logrotate.d/csi-spl"
mkdir -p "$A/etc/logrotate.d" "$A/log"
run_auth() {
  run_it FLEET_LOGROTATE_ROOT="$A" FLEET_LOGROTATE_AUTH_LOG="$AUTH" FLEET_LOGROTATE_AUTH_MAXSIZE=1M \
    FLEET_LOGROTATE_AUTH_POSTROTATE="touch $A/log/post-hup" "$@"
}
# auth_stanza <file>: the auth.log block of a rendered config, one line each
auth_stanza() { sed -n "\|^$AUTH {|,/^}/p" "$1"; }

# 13. the rule
run_auth DRY_RUN=0 >/dev/null 2>&1
want=$(printf '%s\n' "$AUTH {" "    ignoreduplicates" "    daily" "    maxsize 1M" "    rotate 7" "    compress" "    delaycompress" \
  "    missingok" "    notifempty" "    postrotate" "        touch $A/log/post-hup" "    endscript" "}")
got=$(auth_stanza "$ALR")
def=$(run_it FLEET_LOGROTATE_AUTH_LOG= FLEET_LOGROTATE_AUTH_POSTROTATE= 2>&1)
[[ "$got" == "$want" ]] && grep -qx '  |     maxsize 200M' <<<"$def" && grep -qx '  | /var/log/auth.log {' <<<"$def" \
  && grep -qx '  |         /usr/lib/rsyslog/rsyslog-rotate' <<<"$def" \
  && pass "13. auth.log rule: ignoreduplicates daily maxsize rotate 7 compress delaycompress, rsyslog-rotate; defaults /var/log/auth.log, 200M" \
  || fail "13. auth rule: got=[$got] default=[$def]"

# a distro-style rsyslog stanza that also names the auth log (sorts after csi-spl)
printf '%s\n' "$A/log/syslog" "$AUTH" "{" "	rotate 4" "	weekly" "	missingok" "	notifempty" "	compress" \
  "	delaycompress" "	sharedscripts" "	postrotate" "		touch $A/log/rsyslog-hup" "	endscript" "}" >"$RS"
chmod 0644 "$RS" "$ALR"

# 14. red control: without ignoreduplicates the rsyslog file is a duplicate
mkdir -p "$A/red"; grep -v '^    ignoreduplicates$' "$ALR" >"$A/red/csi-spl"; cp "$RS" "$A/red/rsyslog"; chmod 0644 "$A/red/"*
out=$("$LOGROTATE" -d -s "$A/red-state" "$A/red" 2>&1); rc=$?
[[ $rc -ne 0 ]] && grep -q "rsyslog:1 duplicate log entry for $AUTH" <<<"$out" \
  && pass "14. red: without ignoreduplicates logrotate -d says 'duplicate log entry', rc=$rc" || fail "14. red control (rc=$rc): $out"

# 15. green: no duplicate error, through logrotate and through the action
out=$("$LOGROTATE" -d -s "$A/d-state" "$A/etc/logrotate.d" 2>&1); rc=$?
act=$(run_auth 2>&1); arc=$?
[[ $rc -eq 0 ]] && ! grep -q 'error' <<<"$out" && grep -q "rsyslog:1 ignore duplicate log entry for $AUTH" <<<"$out" \
  && [[ $arc -eq 0 ]] && grep -q "rendered config.*(with $RS): rc=0" <<<"$act" \
  && pass "15. logrotate -d on the temp root: no duplicate error, rc 0; the action checks with the rsyslog file" \
  || fail "15. green -d (rc=$rc arc=$arc): $out $act"

# 16. rotation: 3 MB > maxsize 1M rotates by size, then -f compresses it
head -c 3M /dev/urandom >"$AUTH"; echo s >"$A/log/syslog"
"$LOGROTATE" -s "$A/state" "$A/etc/logrotate.d" >/dev/null 2>&1; r1=$?
s1="rc=$r1 auth=$(size "$AUTH") .1=$(size "$AUTH.1") hup=$(ls "$A/log/post-hup" 2>/dev/null | wc -l)"
head -c 2M /dev/urandom >"$AUTH"; rm -f "$A/log/post-hup"
"$LOGROTATE" -f -s "$A/state" "$A/etc/logrotate.d" >/dev/null 2>&1; r2=$?
s2="rc=$r2 .1=$(size "$AUTH.1") .2.gz=$(gzip -dc "$AUTH.2.gz" 2>/dev/null | wc -c) .3=$(ls "$AUTH".3* 2>/dev/null | wc -l) hup=$(ls "$A/log/post-hup" 2>/dev/null | wc -l)"
echo "  auth.log run 1 (by size): $s1"
echo "  auth.log run 2 (-f): $s2"
[[ "$s1" == "rc=0 auth=missing .1=3145728 hup=1" && "$s2" == "rc=0 .1=2097152 .2.gz=3145728 .3=0 hup=1" ]] \
  && pass "16. a 3 MB auth.log past maxsize rotates by size; next run compresses it (.2.gz), once per run, postrotate ran" \
  || fail "16. rotation: $s1 | $s2"

# 17. a config logrotate -d rejects is not written
rm -f "$ALR"
out=$(run_auth DRY_RUN=0 FLEET_LOGROTATE_AUTH_MAXSIZE=not-a-size 2>&1); rc=$?
[[ $rc -ne 0 && ! -e "$ALR" ]] && grep -q "rejects the rendered config: nothing written" <<<"$out" \
  && pass "17. logrotate -d rejects the config: nothing written, rc=$rc" || fail "17. rejected config (rc=$rc): $out"

# 18-21: /mnt/data/tmp 3-day age-out rule (SPL-7641), in a third temp root
C="$T/c"; CTF="$C/etc/tmpfiles.d/csi-spl.conf"
mkdir -p "$C/etc/logrotate.d" "$C/etc/tmpfiles.d"
run_c() { run_it FLEET_LOGROTATE_ROOT="$C" "$@"; }

# 18. absent when /mnt/data does not exist under root $C
out=$(run_c DRY_RUN=0 2>&1); rc=$?
if [[ $rc -eq 0 && -f "$CTF" ]] && ! grep -q '/mnt/data/tmp' "$CTF"; then
  pass "18. no /mnt/data under root -> no /mnt/data/tmp line in tmpfiles.d"
else
  fail "18. absent /mnt/data (rc=$rc): $(cat "$CTF" 2>&1) | $out"
fi

# 19. red control: tar-extracted entry with 30-day-old archive mtime would be removed by mM:3d;
#     without the /mnt/data/tmp rule in $CTF, planted entries stay
mkdir -p "$C/src/lane-x-node/pkg" "$C/mnt/data/tmp/olddir"
echo bin >"$C/src/lane-x-node/pkg/bin.js"
touch -d '30 days ago' "$C/src/lane-x-node/pkg/bin.js" "$C/src/lane-x-node/pkg" "$C/src/lane-x-node"
tar -cf "$C/pkg.tar" -C "$C/src" lane-x-node
tar -xf "$C/pkg.tar" -C "$C/mnt/data/tmp"
echo old >"$C/mnt/data/tmp/old.tmp"
echo old2 >"$C/mnt/data/tmp/olddir/nested.tmp"
if [[ -n "$TMPFILES" ]]; then
  printf 'e %s/mnt/data/tmp - - - mM:3d\n' "$C" >"$C/red-mM.conf"
  red_mm="$("$TMPFILES" --clean --dry-run "$C/red-mM.conf" 2>&1)"
  "$TMPFILES" --clean "$CTF" >/dev/null 2>&1
  if [[ "$red_mm" == *"Would remove"*lane-x-node/pkg/bin.js* \
    && -f "$C/mnt/data/tmp/old.tmp" && -f "$C/mnt/data/tmp/olddir/nested.tmp" \
    && -f "$C/mnt/data/tmp/lane-x-node/pkg/bin.js" ]]; then
    pass "19. red: mM:3d would delete freshly tar-extracted scratch; config without /mnt/data/tmp rule leaves entries"
  else
    fail "19. red control: mm=$red_mm"
  fi
else
  fail "19. no systemd-tmpfiles on this box"
fi

# 20. green: /mnt/data exists -> default abcmABM rule (3d) rendered; spares freshly tar-extracted
#     entry with 30-day-old mtime; ages out entries whose abcmABM timestamps actually exceed the age
out=$(run_c DRY_RUN=0 2>&1); rc=$?
if [[ $rc -eq 0 ]] && grep -qx "e $C/mnt/data/tmp - - - 3d" "$CTF"; then
  tar_dry="$("$TMPFILES" --clean --dry-run "$CTF" 2>&1)"; tar_drc=$?
  "$TMPFILES" --clean "$CTF" >/dev/null 2>&1; tar_crc=$?
  if [[ $tar_drc -eq 0 && $tar_crc -eq 0 && "$tar_dry" != *lane-x-node* && -f "$C/mnt/data/tmp/lane-x-node/pkg/bin.js" ]]; then
    pass "20a. green: rendered 3d (abcmABM) rule spares freshly tar-extracted entry with 30-day-old mtime"
  else
    fail "20a. tar-extracted scratch (drc=$tar_drc crc=$tar_crc): $tar_dry"
  fi
  sleep 2
  echo fresh >"$C/mnt/data/tmp/fresh.tmp"
  sed 's/ - - - 3d$/ - - - 1s/' "$CTF" >"$C/1s.conf"
  if grep -q -- '--dry-run' <<<"$("$TMPFILES" --help 2>&1)"; then
    dry_out=$("$TMPFILES" --clean --dry-run "$C/1s.conf" 2>&1); dry_rc=$?
    if [[ $dry_rc -eq 0 && "$dry_out" == *"Would remove"*old.tmp* && "$dry_out" == *"Would remove"*olddir* \
      && "$dry_out" != *fresh.tmp* && -f "$C/mnt/data/tmp/old.tmp" && -f "$C/mnt/data/tmp/fresh.tmp" ]]; then
      pass "20b. systemd-tmpfiles --clean --dry-run plans removing aged entries, spares fresh entry, deletes nothing"
    else
      fail "20b. tmpfiles --dry-run (rc=$dry_rc): $dry_out"
    fi
  else
    pass "20b. systemd-tmpfiles --dry-run not supported on this systemd; verified by --clean below"
  fi
  "$TMPFILES" --clean "$C/1s.conf" >/dev/null 2>&1; cl_rc=$?
  if [[ $cl_rc -eq 0 && ! -e "$C/mnt/data/tmp/old.tmp" && ! -e "$C/mnt/data/tmp/olddir" \
    && -f "$C/mnt/data/tmp/fresh.tmp" && -d "$C/mnt/data/tmp" ]]; then
    pass "20c. green: tmpfiles rule ages out truly expired file & dir in /mnt/data/tmp, keeps fresh file and /mnt/data/tmp"
  else
    fail "20c. tmpfiles --clean (rc=$cl_rc): $(find "$C/mnt/data/tmp" | sort | tr '\n' ' ')"
  fi
else
  fail "20. rendered rule missing (rc=$rc): $(cat "$CTF" 2>&1) | $out"
fi

# 21. FLEET_LOGROTATE_DATA_TMP_AGE_D override and invalid age refused
out=$(run_c DRY_RUN=1 FLEET_LOGROTATE_DATA_TMP_AGE_D=7 2>&1); rc=$?
if [[ $rc -eq 0 ]] && grep -qx "  | e $C/mnt/data/tmp - - - 7d" <<<"$out"; then
  pass "21a. FLEET_LOGROTATE_DATA_TMP_AGE_D=7 overrides the age to 7d"
else
  fail "21a. age override (rc=$rc): $out"
fi
out=$(run_c DRY_RUN=0 FLEET_LOGROTATE_DATA_TMP_AGE_D=0 2>&1); rc=$?
if [[ $rc -ne 0 ]] && grep -q "FLEET_LOGROTATE_DATA_TMP_AGE_D" <<<"$out"; then
  pass "21b. invalid FLEET_LOGROTATE_DATA_TMP_AGE_D=0 refused (rc=$rc)"
else
  fail "21b. invalid age (rc=$rc): $out"
fi

echo "fleet-logrotate: $fails failure(s)"
[[ "$fails" -eq 0 ]]
