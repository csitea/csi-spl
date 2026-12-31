#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Test suite for the box disk guard (SPL-2235): do_box_disk_guard_install on a
# fixture crontab, box-disk-inventory.sh on fixture rows, disk-growers.sh on a
# fixture record. The live crontab and the live disks are untouched.
#   1. install: --check on an empty crontab = 1 missing, exit 1; the dry run
#      prints the disk-growth line and writes nothing; DRY_RUN=0 adds it, every
#      other line kept; a second install changes no byte; --check = installed;
#      remove restores the crontab byte for byte; through the ./run harness;
#      the box-disk-sweep and disk-headroom lines belong to their csi-spl-orc
#      installers: none is added, changed, checked or removed (SPL-10246);
#      the disk-growth line names its zone: run as cron runs it, on a box in
#      three zones, it starts the job once a day, in the UTC hour 03, and the
#      cron check reads it as a daily job; the older unzoned line is replaced,
#      not doubled; no zone gate: a refused install, a loud line (SPL-8009);
#      a crontab that cannot be read stops install, remove, check and the dry
#      run with nothing written, and a failed read back is no OK (SPL-10252;
#      red before: rc 0, the other job's line gone).
#   2. inventory: a dir row gives size, file count and oldest date; a glob row
#      with no match is "absent"; no file name ever reaches the table;
#      DRY_RUN=1 writes no record, DISK_INV_GROWTH=1 one line per row, once
#      per day; a bad row name is refused.
#   3. growers: top 3 by bytes per day, inside the window only, a row that
#      shrank is not a grower; no record is a line, not a failure.
#------------------------------------------------------------------------------
set -uo pipefail

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
UTL_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

# 1. the installer -------------------------------------------------------------
mkdir -p "$T/bin" "$T/src" "$T/src-desk-cron/csi-spl-utl" "$T/src-desk-cron/csi-spl-orc/src/bash/scripts"
GATE="$T/src-desk-cron/csi-spl-orc/src/bash/scripts/cron-zone-gate.sh"
cp "$UTL_ROOT/../csi-spl-orc/src/bash/scripts/cron-zone-gate.sh" "$GATE"
printf '#!/bin/sh\n' >"$T/src-desk-cron/csi-spl-utl/run"
chmod +x "$T/src-desk-cron/csi-spl-utl/run"
cat >"$T/bin/crontab" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = -l ]; then [ -s "$FAKE_CRONTAB" ] || { echo "no crontab for x" >&2; exit 1; }; cat "$FAKE_CRONTAB"; exit 0; fi
cat >"$FAKE_CRONTAB"
EOF
chmod +x "$T/bin/crontab"
CT="$T/crontab"
inst() {
  env PROJ_PATH="$T/fake/csi-spl-utl" PATH="$T/bin:$PATH" FAKE_CRONTAB="$CT" \
    DISK_GUARD_SRC="$T/src" DISK_GUARD_VAR="$T/var" "$@" bash -c '
    set -uo pipefail
    do_log() { printf "%s\n" "$*"; }
    source "'"$UTL_ROOT"'/src/bash/run/box-disk-guard-install.func.sh"
    do_box_disk_guard_install' 2>&1
}
mkdir -p "$T/fake/csi-spl-utl"
: >"$CT"
out="$(inst DISK_GUARD_CHECK=true)"; rc=$?
[ "$rc" = 1 ] && [ "$(grep '^missing ' <<<"$out")" = 'missing   csi-spl:disk-growth' ] \
  && pass "1. CONTROL: --check on an empty crontab reads disk-growth missing, no other line, exit 1" || fail "1. check empty (rc $rc): $out"
printf '%s\n' '# keep me' '*/5 * * * * /x/a.sh # csi-spl:box-stats' '* * * * * /x/y.sh # csi-spl:disk-headroom-other' >"$CT"
cp "$CT" "$T/crontab.orig"
out="$(inst)"; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c '^> ' <<<"$out")" = 1 ] && grep -q 'DRY_RUN nothing was touched' <<<"$out" && cmp -s "$CT" "$T/crontab.orig" \
  && pass "1. the dry run (default) prints the one line and writes nothing" || fail "1. dry (rc $rc): $out"
out="$(inst DRY_RUN=0)"; rc=$?
[ "$rc" = 0 ] && [ "$(wc -l <"$CT")" = 4 ] && [ "$(grep -c ' # csi-spl:disk-growth$' "$CT")" = 1 ] && cmp -s <(head -n 3 "$CT") "$T/crontab.orig" && [ -d "$T/var/box-disk-sweep" ] \
  && pass "1. DRY_RUN=0 adds the ONE disk-growth line, every other line kept" || fail "1. install (rc $rc): $out / $(cat "$CT")"
gl="$(grep ' # csi-spl:disk-growth$' "$CT")"
[ "$gl" = "23 * * * * cd $T/src-desk-cron/csi-spl-utl && DRY_RUN=0 $GATE UTC '23 3 * * *' ./run -a do_box_disk_inventory >> $T/var/box-disk-sweep/growth.cron.out 2>&1 # csi-spl:disk-growth" ] \
  && pass "1. the growth line names its zone (UTC) and calls the csi-spl-utl action, never a raw script" || fail "1. growth line: $gl"
# the line as cron runs it: minute and hour matched on the box's wall clock,
# /bin/sh; every minute of 2026-10-25 UTC (the EU clocks go back)
printf '#!/bin/sh\necho "$CRON_ZONE_GATE_NOW" >>"$GROWTH_RAN"\n' >"$T/src-desk-cron/csi-spl-utl/run"
gmin="$(cut -d' ' -f1 <<<"$gl")"; ghour="$(cut -d' ' -f2 <<<"$gl")"
gcmd="$(cut -d' ' -f6- <<<"$gl")"
day0="$(date -u -d '2026-10-25 00:00' +%s)"
for z in Europe/Helsinki America/New_York Asia/Kolkata; do
  ranf="$T/growth.ran.${z//\//-}"
  for ((m = 0; m < 1440; m++)); do
    now=$((day0 + m * 60)); TZ="$z" printf -v hm '%(%-H %-M)T' "$now"
    [ "${hm#* }" = "$gmin" ] || continue
    [ "$ghour" = '*' ] || [ "${hm% *}" = "$ghour" ] || continue
    env TZ="$z" CRON_ZONE_GATE_NOW="$now" GROWTH_RAN="$ranf" /bin/sh -c "$gcmd"
  done
  ran="$(while read -r e; do date -u -d "@$e" +%H; done 2>/dev/null <"$ranf" | paste -sd' ')"
  [ "$ran" = 03 ] && pass "1. box zone $z: the growth job starts once a day, in the UTC hour 03" || fail "1. box zone $z: growth ran in the UTC hours '$ran', want 03"
done
# the cron check reads the installed line as a daily job: 24 h + 6 h grace
glog="$T/var/box-disk-sweep/growth.cron.out"; printf '%s\n' "$gl" >"$T/growth.tab"
for w in '2 LOG-OK' '29 LOG-OK' '31 LOG-STALE'; do
  touch -d "${w% *} hours ago" "$glog"
  out="$(env CRON_HB_CRONTAB_FILE="$T/growth.tab" CRON_HB_MANIFEST=none CRON_HB_DAEMON_CHECK=0 CRON_HB_STATE_DIR="$T/st" \
    bash -c 'source "$1"; do_cron_heartbeat_snitch' _ "$UTL_ROOT/src/bash/run/cron-heartbeat-snitch.func.sh" 2>&1)"
  grep -Eq "^${w#* } +disk-growth .*period=86400s" <<<"$out" && pass "1. the cron check: a growth log ${w% *} h old reads ${w#* }, period one day" || fail "1. cron check, log ${w% *} h old, want ${w#* }: $out"
done
# the gate gone from the box: the line fails and its log says so
rm -f "$GATE" "$glog"; env GROWTH_RAN="$T/growth.ran.nogate" /bin/sh -c "$gcmd"; rc=$?
[ "$rc" != 0 ] && [ ! -e "$T/growth.ran.nogate" ] && grep -q 'cron-zone-gate.sh' "$glog" \
  && pass "1. no zone gate on the box: the line exits non-zero and its log names the gate" || fail "1. no gate, the line (rc $rc): $(cat "$glog")"
cp "$CT" "$T/crontab.once"; sed -i '/disk-growth$/d' "$CT"; cp "$CT" "$T/crontab.nogrowth"
out="$(inst DRY_RUN=0)"; rc=$?
[ "$rc" = 1 ] && grep -q 'FATAL .*cron-zone-gate.sh is missing' <<<"$out" && cmp -s "$CT" "$T/crontab.nogrowth" \
  && pass "1. ...and an install is refused, the crontab untouched" || fail "1. no gate, the install (rc $rc): $out"
cp "$UTL_ROOT/../csi-spl-orc/src/bash/scripts/cron-zone-gate.sh" "$GATE"
# a box that still has the line without a zone: replaced in place, never two
sed "s|^23 .* # csi-spl:disk-growth\$|23 3 * * * cd $T/src-desk-cron/csi-spl-utl \&\& DRY_RUN=0 ./run -a do_box_disk_inventory >> $glog 2>\&1 # csi-spl:disk-growth|" "$T/crontab.once" >"$CT"
out="$(inst DISK_GUARD_CHECK=true)"; rc=$?
[ "$rc" = 1 ] && grep -q '^differs   csi-spl:disk-growth' <<<"$out" && grep -q '  have: 23 3 ' <<<"$out" && inst DRY_RUN=0 >/dev/null && cmp -s "$CT" "$T/crontab.once" \
  && pass "1. the older growth line reads differs; an install leaves the one new line in its place" || fail "1. upgrade (rc $rc): $out / $(cat "$CT")"
inst DRY_RUN=0 >/dev/null
cmp -s "$CT" "$T/crontab.once" && pass "1. a second install changes no byte" || fail "1. reinstall: $(cat "$CT")"
out="$(inst DISK_GUARD_CHECK=true)"; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c '^installed ' <<<"$out")" = 1 ] && pass "1. --check reads it installed, exit 0" || fail "1. check (rc $rc): $out"
inst DRY_RUN=0 DISK_GUARD_ACTION=remove >/dev/null
cmp -s "$CT" "$T/crontab.orig" && pass "1. remove restores the crontab byte for byte" || fail "1. remove: $(cat "$CT")"
# the other two disk lines have their own csi-spl-orc installers (SPL-10246):
# the box user's sweep line (deletion off), the agent user's headroom line, and both
SW="11-59/15 * * * * DRY_RUN=0 BOX_SWEEP_RUNLOG_APPLY=0 BOX_SWEEP_SEAT_SCRATCH=1 BOX_SWEEP_GATE=1 bash /x/box-disk-sweep.sh >> /x/s.log 2>&1 # csi-spl:box-disk-sweep"
HR="7-59/15 * * * * DRY_RUN=0 /x/check-disk-headroom.sh >> /x/h.out 2>&1 # csi-spl:disk-headroom"
for c in "sweep line only|$SW" "headroom line only|$HR" "both lines|$SW"$'\n'"$HR"; do
  n="${c%%|*}"; printf '%s\n' "${c#*|}" >"$CT"; cp "$CT" "$T/crontab.own"
  out="$(inst DRY_RUN=0)"; rc=$?
  [ "$rc" = 0 ] && cmp -s "$CT" <(cat "$T/crontab.own"; echo "$gl") \
    && pass "1. $n: kept byte for byte, only disk-growth is added" || fail "1. $n (rc $rc): $out / $(cat "$CT")"
  out="$(inst DISK_GUARD_CHECK=true)"; rc=$?
  [ "$rc" = 0 ] && ! grep -qE 'disk-headroom|box-disk-sweep$' <<<"$out" \
    && pass "1. $n: --check judges disk-growth alone" || fail "1. $n, check (rc $rc): $out"
  inst DRY_RUN=0 DISK_GUARD_ACTION=remove >/dev/null
  cmp -s "$CT" "$T/crontab.own" && pass "1. $n: remove takes out disk-growth alone" || fail "1. $n, remove: $(cat "$CT")"
done
# a crontab that cannot be read is not an empty one (SPL-10252): each `-l`
# answers with the next "<rc>|<stderr>" row of $T/reads (the last row stays; rc
# 0 prints the crontab), a write is logged and kept
cat >"$T/bin/crontab-seq" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" != -l ]; then echo w >>"$SEQ.writes"; cat >"$FAKE_CRONTAB"; exit 0; fi
IFS='|' read -r rc msg <"$SEQ"
[ "$(wc -l <"$SEQ")" -le 1 ] || sed -i 1d "$SEQ"
[ -z "$msg" ] || echo "$msg" >&2
[ "$rc" != 0 ] || cat "$FAKE_CRONTAB"
exit "$rc"
EOF
chmod +x "$T/bin/crontab-seq"
OTHER='0 8 * * * /x/other.sh # csi-spl:other'
# seq_run <crontab text> <reads> [VAR=value ...]: sets out, rc and writes (how many)
seq_run() {
  printf '%s' "$1" >"$CT"; cp "$CT" "$T/crontab.seq"; printf '%s\n' "$2" >"$T/reads"; : >"$T/reads.writes"; shift 2
  out="$(inst SEQ="$T/reads" DISK_GUARD_CRONTAB=crontab-seq DRY_RUN=0 "$@")"; rc=$?
  writes="$(grep -c . "$T/reads.writes")"
}
stops() {
  local n="$1" r="$2"; shift 2; seq_run "$OTHER"$'\n' "$r" "$@"
  [ "$rc" = 1 ] && [ "$writes" = 0 ] && cmp -s "$CT" "$T/crontab.seq" && [ "$out" = "FATAL cannot read the crontab (exit ${r%%|*}: ${r#*|}) - nothing changed" ] \
    && pass "1. $n: one FATAL line, exit 1, nothing written" || fail "1. $n (rc $rc, $writes write(s)): $out / $(cat "$CT")"
}
deny='crontab: permission denied'
stops "an unreadable crontab, install" "2|$deny"
stops "an unreadable crontab, remove" "2|$deny" DISK_GUARD_ACTION=remove
stops "an unreadable crontab, check" "2|$deny" DISK_GUARD_CHECK=true
stops "an unreadable crontab, the dry run" "2|$deny" DRY_RUN=1
stops "exit 1 with another reason" "1|$deny"
stops "'no crontab for x', but exit 2" "2|no crontab for x"
for m in 'no crontab for x' 'crontab: no crontab for x'; do
  seq_run '' "1|$m"$'\n''0|'
  [ "$rc" = 0 ] && [ "$(cat "$CT")" = "$gl" ] && pass "1. a user with no crontab yet ($m) gets the one line" || fail "1. $m (rc $rc): $out"
done
seq_run '' '0|'
[ "$rc" = 0 ] && [ "$(cat "$CT")" = "$gl" ] && pass "1. an empty crontab that was read gets the one line" || fail "1. empty, exit 0 (rc $rc): $out"
seq_run "$OTHER"$'\n' '0|crontab: a warning'
[ "$rc" = 0 ] && [ "$(cat "$CT")" = "$OTHER"$'\n'"$gl" ] && pass "1. a warning on stderr with exit 0 is a read: the line is added" || fail "1. warning (rc $rc): $out / $(cat "$CT")"
for a in install remove; do
  c="$OTHER"$'\n'; [ "$a" = install ] || c+="$gl"$'\n'
  seq_run "$c" '0|'$'\n'"2|$deny" DISK_GUARD_ACTION="$a"
  [ "$rc" = 1 ] && [ "$writes" = 1 ] && [ "$(tail -n 1 <<<"$out")" = "FATAL the new crontab is written, but it cannot be read back (exit 2: $deny)" ] \
    && pass "1. $a: a failed read back is a FATAL line, exit 1, never OK" || fail "1. $a, read back (rc $rc, $writes write(s)): $out"
done
out="$(inst DISK_GUARD_ACTION=bogus)"; rc=$?
[ "$rc" = 1 ] && grep -q 'must be install, check or remove' <<<"$out" && pass "1. a bad action is refused" || fail "1. bad action (rc $rc): $out"
out="$(cd "$UTL_ROOT" && env PATH="$T/bin:$PATH" FAKE_CRONTAB="$CT" ./run -a do_box_disk_guard_install --check 2>&1)"; rc=$?
[ "$rc" = 1 ] && grep -q '^missing   csi-spl:disk-growth' <<<"$out" && pass "1. ./run -a do_box_disk_guard_install --check maps the flag" || fail "1. ./run (rc $rc): $out"

# 2. the inventory -------------------------------------------------------------
INV="$UTL_ROOT/src/bash/scripts/box-disk-inventory.sh"
mkdir -p "$T/d/sub"
head -c 4096 /dev/zero >"$T/d/secret-name-1.txt"; head -c 4096 /dev/zero >"$T/d/sub/secret-name-2.txt"
touch -d '2020-01-02 12:00 UTC' "$T/d/sub/secret-name-2.txt"
printf '%s\n' '# c' "fix | dir | $T/d" "gone | dir | $T/nope/* $T/nope2" >"$T/rows"
inv() { env DISK_INV_ROWS="$T/rows" DISK_INV_GROWTH_TSV="$T/g.tsv" DISK_INV_SUDO=0 DISK_INV_BOX=bx "$@" bash "$INV" 2>&1; }
out="$(inv)"; rc=$?
[ "$rc" = 0 ] && grep -qE '^\| fix \| [0-9.]+kB \| 2 \| 2020-01-02 \|  \|$' <<<"$out" \
  && pass "2. a dir row: size, file count 2, oldest 2020-01-02" || fail "2. dir row (rc $rc): $out"
grep -q '^| gone | 0B | 0 | - | absent |$' <<<"$out" && pass "2. a row with no existing path is absent" || fail "2. absent: $out"
! grep -q secret-name <<<"$out" && pass "2. no file name reaches the table" || fail "2. name leaked: $out"
[ ! -e "$T/g.tsv" ] && pass "2. without DISK_INV_GROWTH=1 no record is written" || fail "2. record written"
inv DISK_INV_GROWTH=1 DISK_INV_DAY=2026-10-01 >/dev/null; out="$(inv DISK_INV_GROWTH=1 DISK_INV_DAY=2026-10-01)"
[ "$(grep -c . "$T/g.tsv")" = 2 ] && grep -q '^SKIP' <<<"$out" && grep -qP '^2026-10-01\tbx\tfix\t[0-9]+\t2$' "$T/g.tsv" \
  && pass "2. the record: one line per row, once per day per box" || fail "2. record: $(cat "$T/g.tsv") / $out"
printf 'Bad_Name | dir | /x\n' >"$T/rows"; out="$(inv)"; rc=$?
[ "$rc" = 2 ] && grep -q "bad row name" <<<"$out" && pass "2. a bad row name is refused" || fail "2. bad name (rc $rc): $out"

# 3. the growers ---------------------------------------------------------------
GR="$UTL_ROOT/src/bash/scripts/disk-growers.sh"
gr() { env DISK_GROWERS_TSV="$T/gr.tsv" DISK_GROWERS_BOX=bx DISK_GROWERS_TODAY=2026-10-16 "$@" bash "$GR" 2>&1; }
out="$(gr)"; rc=$?
[ "$rc" = 0 ] && grep -q '^no growth record' <<<"$out" && pass "3. CONTROL: no record is a line, exit 0" || fail "3. none (rc $rc): $out"
{
  printf '2026-10-01\tbx\told\t0\t1\n2026-10-02\tbx\told\t900000000000\t1\n'
  for r in a:1000000000:3000000000 b:0:7000000 c:5000000:1000000 d:0:2000000000 e:0:1000; do
    IFS=: read -r n x y <<<"$r"
    printf '2026-10-12\tbx\t%s\t%s\t1\n2026-10-16\tbx\t%s\t%s\t1\n' "$n" "$x" "$n" "$y"
  done
  printf '2026-10-12\tother\tz\t0\t1\n2026-10-16\tother\tz\t999999999999\t1\n'
} >"$T/gr.tsv"
out="$(gr)"
[ "$out" = "top growers 7d: a +500.0MB/d, d +500.0MB/d, b +1.8MB/d" ] \
  && pass "3. top 3 by bytes per day; old rows, other boxes and a shrinking row are not growers" || fail "3. top: $out"
out="$(gr DISK_GROWERS_TOP=1)"
[ "$out" = "top growers 7d: a +500.0MB/d" ] && pass "3. DISK_GROWERS_TOP=1 names one" || fail "3. top1: $out"

echo "box-disk-guard: ${fails} failure(s)"
[ "$fails" -eq 0 ]
