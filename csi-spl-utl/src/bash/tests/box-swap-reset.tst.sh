#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Test suite for do_box_swap_reset (SPL-7641 item D).
# Runs with stubbed free, uptime, nproc, swapoff, swapon, sudo, systemctl and
# cryptsetup in a temp dir, plus a fake root for /proc/swaps, /sys/block and
# /etc/fstab: no real swap or system state is ever touched.
#   1. DRY_RUN=1 (default) when guards pass -> prints numbers & plan, no calls
#   2. DRY_RUN=0 when guards pass -> swapoff -a then swapon -a in order, rc 0
#   3. Guard 1 (RAM): avail == used + 4 GB (strict >) and avail < used + 4 GB
#      -> refused (rc 1) naming the numbers, no swap calls
#   4. Guard 2 (load): load1 == nproc (strict <) and load1 > nproc -> refused
#      (rc 1) naming load1 and nproc, no swap calls
#   5. Both guards fail -> refused (rc 1) naming both reasons
#   6. Encrypted swap (box-swap-encrypted.func.sh dm-crypt layout) -> passes,
#      preserves mapping (no systemctl/cryptsetup, crypttab/fstab untouched)
#   7. Encrypted swap absent from /etc/fstab or marked noauto -> refused (rc 1)
#   8. Swap used == 0 -> idempotent OK (no swap calls); swap total == 0 -> rc 1
#   9. swapoff -a / swapon -a failure runs recovery swapon -a once and prints FATAL with /proc/swaps
#  10. Bad DRY_RUN / margin refused (rc 2); ./run -a do_box_swap_reset harness
#------------------------------------------------------------------------------
set -uo pipefail

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
UTL_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC_SH="$UTL_ROOT/src/bash/run/box-swap-reset.func.sh"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

BIN="$T/bin"
CALLS="$T/calls.log"
mkdir -p "$BIN"
: >"$CALLS"

# Stub free -b reading MEM_AVAIL_B, SWAP_TOTAL_B, SWAP_USED_B
cat >"$BIN/free" <<'STUB'
#!/usr/bin/env bash
av="${MEM_AVAIL_B:-52613349376}"
st="${SWAP_TOTAL_B:-7516192768}"
su="${SWAP_USED_B:-7516192768}"
sf=$((st > su ? st - su : 0))
printf '               total        used        free      shared  buff/cache   available\n'
printf 'Mem:     68719476736 16106127360  4000000000  1000000000 12000000000 %s\n' "$av"
printf 'Swap:    %s %s %s\n' "$st" "$su" "$sf"
STUB

# Stub uptime reading LOAD1_VAL
cat >"$BIN/uptime" <<'STUB'
#!/usr/bin/env bash
l1="${LOAD1_VAL:-5.20}"
printf ' 07:20:04 up 2 days, 22 min,  3 users,  load average: %s, 8.10, 9.00\n' "$l1"
STUB

# Stub nproc reading NPROC_VAL
cat >"$BIN/nproc" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "${NPROC_VAL:-16}"
STUB

for b in swapoff swapon sudo systemctl cryptsetup; do
  cat >"$BIN/$b" <<STUB
#!/usr/bin/env bash
echo "$b \$*" >>"$CALLS"
exit "\${STUB_RC_${b^^}:-0}"
STUB
done
chmod +x "$BIN"/*

gib() { echo $(( $1 * 1024 * 1024 * 1024 )); }

new_root() {
  local r="$T/root$1"
  mkdir -p "$r/etc" "$r/proc" "$r/dev/mapper" "$r/sys/block"
  printf 'PARTUUID=x / ext4 rw 0 1\n' >"$r/etc/fstab"
  printf 'Filename\t\t\t\tType\t\tSize\t\tUsed\t\tPriority\n' >"$r/proc/swaps"
  echo "$r"
}

run_reset() {
  (
    export PATH="$BIN:$PATH"
    for kv in "$@"; do export "${kv?}"; done
    # shellcheck source=/dev/null
    source "$FUNC_SH" || exit 127
    do_box_swap_reset
  )
}

# 1. DRY_RUN=1 (default) when guards pass (49 GB avail > 7 GB used + 4 GB; load1 5.20 < 16)
R=$(new_root 1); : >"$CALLS"
out=$(unset DRY_RUN; run_reset BOX_SWAP_RESET_ROOT="$R" MEM_AVAIL_B="$(gib 49)" SWAP_TOTAL_B="$(gib 7)" SWAP_USED_B="$(gib 7)" LOAD1_VAL=5.20 NPROC_VAL=16 2>&1); rc=$?
if [[ $rc -eq 0 && "$out" == *"avail_ram=49.00 GB"* && "$out" == *"swap_used=7.00 GB"* \
  && "$out" == *"load1=5.20"* && "$out" == *"nproc=16"* \
  && "$out" == *"PLAN would run: swapoff -a && swapon -a"* && ! -s "$CALLS" ]]; then
  pass "1. DRY_RUN=1 prints numbers and plan, runs no swap/sudo commands"
else
  fail "1. dry run (rc=$rc): $out | calls=$(cat "$CALLS")"
fi

# 2. DRY_RUN=0 when guards pass -> swapoff -a then swapon -a
R=$(new_root 2); : >"$CALLS"
out=$(run_reset DRY_RUN=0 BOX_SWAP_RESET_ROOT="$R" MEM_AVAIL_B="$(gib 49)" SWAP_TOTAL_B="$(gib 7)" SWAP_USED_B="$(gib 7)" LOAD1_VAL=5.20 NPROC_VAL=16 2>&1); rc=$?
if [[ $rc -eq 0 && "$(cat "$CALLS")" == $'swapoff -a\nswapon -a' && "$out" == *"OK swap reset complete"* ]]; then
  pass "2. DRY_RUN=0 runs swapoff -a then swapon -a in order"
else
  fail "2. apply (rc=$rc): $out | calls=$(cat "$CALLS")"
fi

# 3. Guard 1 (RAM): strict > (11 GB == 7 + 4 refused; 10 GB < 11 refused)
R=$(new_root 3); : >"$CALLS"
out_eq=$(run_reset DRY_RUN=0 BOX_SWAP_RESET_ROOT="$R" MEM_AVAIL_B="$(gib 11)" SWAP_TOTAL_B="$(gib 7)" SWAP_USED_B="$(gib 7)" LOAD1_VAL=5.20 NPROC_VAL=16 2>&1); rc_eq=$?
out_lo=$(run_reset DRY_RUN=0 BOX_SWAP_RESET_ROOT="$R" MEM_AVAIL_B="$(gib 10)" SWAP_TOTAL_B="$(gib 7)" SWAP_USED_B="$(gib 7)" LOAD1_VAL=5.20 NPROC_VAL=16 2>&1); rc_lo=$?
if [[ $rc_eq -eq 1 && $rc_lo -eq 1 && "$out_eq" == *"available RAM (11.00 GB) <= used swap (7.00 GB) + 4 GB margin"* \
  && "$out_lo" == *"available RAM (10.00 GB) <= used swap (7.00 GB) + 4 GB margin"* && ! -s "$CALLS" ]]; then
  pass "3. RAM guard refuses avail == used+4GB (strict >) and avail < used+4GB with numbers, no calls"
else
  fail "3. RAM guard (rc_eq=$rc_eq rc_lo=$rc_lo): eq=$out_eq | lo=$out_lo | calls=$(cat "$CALLS")"
fi

# 4. Guard 2 (load): strict < (16.00 == 16 refused; 24.50 > 16 refused)
R=$(new_root 4); : >"$CALLS"
out_eq=$(run_reset DRY_RUN=0 BOX_SWAP_RESET_ROOT="$R" MEM_AVAIL_B="$(gib 49)" SWAP_TOTAL_B="$(gib 7)" SWAP_USED_B="$(gib 7)" LOAD1_VAL=16.00 NPROC_VAL=16 2>&1); rc_eq=$?
out_hi=$(run_reset DRY_RUN=0 BOX_SWAP_RESET_ROOT="$R" MEM_AVAIL_B="$(gib 49)" SWAP_TOTAL_B="$(gib 7)" SWAP_USED_B="$(gib 7)" LOAD1_VAL=24.50 NPROC_VAL=16 2>&1); rc_hi=$?
if [[ $rc_eq -eq 1 && $rc_hi -eq 1 && "$out_eq" == *"load1 (16.00) >= nproc (16)"* \
  && "$out_hi" == *"load1 (24.50) >= nproc (16)"* && ! -s "$CALLS" ]]; then
  pass "4. load guard refuses load1 == nproc (strict <) and load1 > nproc with numbers, no calls"
else
  fail "4. load guard (rc_eq=$rc_eq rc_hi=$rc_hi): eq=$out_eq | hi=$out_hi | calls=$(cat "$CALLS")"
fi

# 5. Both guards fail at once
R=$(new_root 5); : >"$CALLS"
out=$(run_reset DRY_RUN=0 BOX_SWAP_RESET_ROOT="$R" MEM_AVAIL_B="$(gib 8)" SWAP_TOTAL_B="$(gib 7)" SWAP_USED_B="$(gib 7)" LOAD1_VAL=47.50 NPROC_VAL=16 2>&1); rc=$?
if [[ $rc -eq 1 && "$out" == *"available RAM"* && "$out" == *"load1 (47.50) >= nproc (16)"* && ! -s "$CALLS" ]]; then
  pass "5. both RAM and load guards failing report both reasons and run nothing"
else
  fail "5. both guards (rc=$rc): $out"
fi

# 6. Encrypted swap layout from box-swap-encrypted.func.sh -> preserved cleanly
R=$(new_root 6); : >"$CALLS"
printf 'cryptswap /mnt/data/box-swap.img /dev/urandom swap,plain,cipher=aes-xts-plain64,size=512,nofail\n' >"$R/etc/crypttab"
printf '/dev/mapper/cryptswap none swap sw,nofail 0 0\n' >>"$R/etc/fstab"
cp "$R/etc/crypttab" "$T/ct6"; cp "$R/etc/fstab" "$T/fs6"
mkdir -p "$R/sys/block/dm-0/dm"
echo "CRYPT-PLAIN-cryptswap" >"$R/sys/block/dm-0/dm/uuid"
echo "cryptswap" >"$R/sys/block/dm-0/dm/name"
: >"$R/dev/dm-0"
ln -s ../dm-0 "$R/dev/mapper/cryptswap"
printf '/dev/dm-0 partition 8388604 7000000 -2\n' >>"$R/proc/swaps"
out=$(run_reset DRY_RUN=0 BOX_SWAP_RESET_ROOT="$R" MEM_AVAIL_B="$(gib 49)" SWAP_TOTAL_B="$(gib 8)" SWAP_USED_B="$(gib 7)" LOAD1_VAL=4.10 NPROC_VAL=16 2>&1); rc=$?
if [[ $rc -eq 0 && "$(cat "$CALLS")" == $'swapoff -a\nswapon -a' \
  && "$out" == *"encrypted swap mapping preserved: /dev/mapper/cryptswap (CRYPT-PLAIN-cryptswap)"* ]] \
  && cmp -s "$R/etc/crypttab" "$T/ct6" && cmp -s "$R/etc/fstab" "$T/fs6"; then
  pass "6. encrypted dm-crypt swap preserved: swapoff/swapon only, no systemctl/cryptsetup, crypttab/fstab untouched"
else
  fail "6. encrypted swap (rc=$rc): $out | calls=$(cat "$CALLS")"
fi

# 7. Encrypted swap absent from fstab or marked noauto -> refused before swapoff
R=$(new_root 7); : >"$CALLS"
mkdir -p "$R/sys/block/dm-0/dm"
echo "CRYPT-PLAIN-cryptswap" >"$R/sys/block/dm-0/dm/uuid"
echo "cryptswap" >"$R/sys/block/dm-0/dm/name"
: >"$R/dev/dm-0"; ln -s ../dm-0 "$R/dev/mapper/cryptswap"
printf '/dev/dm-0 partition 8388604 7000000 -2\n' >>"$R/proc/swaps"
out_miss=$(run_reset DRY_RUN=0 BOX_SWAP_RESET_ROOT="$R" MEM_AVAIL_B="$(gib 49)" SWAP_TOTAL_B="$(gib 8)" SWAP_USED_B="$(gib 7)" LOAD1_VAL=4.10 NPROC_VAL=16 2>&1); rc_miss=$?
printf '/dev/mapper/cryptswap none swap sw,noauto 0 0\n' >>"$R/etc/fstab"
out_na=$(run_reset DRY_RUN=0 BOX_SWAP_RESET_ROOT="$R" MEM_AVAIL_B="$(gib 49)" SWAP_TOTAL_B="$(gib 8)" SWAP_USED_B="$(gib 7)" LOAD1_VAL=4.10 NPROC_VAL=16 2>&1); rc_na=$?
if [[ $rc_miss -eq 1 && $rc_na -eq 1 && "$out_miss" == *"no auto swap entry"* && "$out_na" == *"no auto swap entry"* && ! -s "$CALLS" ]]; then
  pass "7. encrypted swap without auto fstab entry (missing or noauto) refused before swapoff"
else
  fail "7. missing/noauto fstab (rc_miss=$rc_miss rc_na=$rc_na): miss=$out_miss | na=$out_na | calls=$(cat "$CALLS")"
fi

# 8. Swap used == 0 -> idempotent OK; swap total == 0 -> refused
R=$(new_root 8); : >"$CALLS"
out_z=$(run_reset DRY_RUN=0 BOX_SWAP_RESET_ROOT="$R" MEM_AVAIL_B="$(gib 49)" SWAP_TOTAL_B="$(gib 8)" SWAP_USED_B=0 LOAD1_VAL=4.10 NPROC_VAL=16 2>&1); rc_z=$?
out_0=$(run_reset DRY_RUN=0 BOX_SWAP_RESET_ROOT="$R" MEM_AVAIL_B="$(gib 49)" SWAP_TOTAL_B=0 SWAP_USED_B=0 LOAD1_VAL=4.10 NPROC_VAL=16 2>&1); rc_0=$?
if [[ $rc_z -eq 0 && "$out_z" == *"nothing to reset"* && $rc_0 -eq 1 && "$out_0" == *"no active swap"* && ! -s "$CALLS" ]]; then
  pass "8. swap_used=0 is idempotent OK; swap_total=0 refused; no swap calls"
else
  fail "8. zero swap (rc_z=$rc_z rc_0=$rc_0): z=$out_z | 0=$out_0 | calls=$(cat "$CALLS")"
fi

# 9. swapoff / swapon failures run recovery swapon -a once and print FATAL with /proc/swaps (W3)
R=$(new_root 9); : >"$CALLS"
printf '/dev/dm-0 partition 8388604 0 -2\n' >>"$R/proc/swaps"
out_off=$(run_reset DRY_RUN=0 BOX_SWAP_RESET_ROOT="$R" MEM_AVAIL_B="$(gib 49)" SWAP_TOTAL_B="$(gib 7)" SWAP_USED_B="$(gib 7)" LOAD1_VAL=4.10 NPROC_VAL=16 STUB_RC_SWAPOFF=1 2>&1); rc_off=$?
calls_off="$(cat "$CALLS")"; : >"$CALLS"
if [[ $rc_off -eq 1 && "$calls_off" == $'swapoff -a\nswapon -a' \
  && "$out_off" == *"FATAL swapoff -a failed (rc=1); recovery swapon -a succeeded (rc=0, swap restored); /proc/swaps: /dev/dm-0(partition,0/8388604)"* ]]; then
  pass "9a. swapoff -a failure runs recovery swapon -a once and prints FATAL with /proc/swaps state"
else
  fail "9a. swapoff failure (rc=$rc_off): $out_off | calls=$calls_off"
fi
R9b=$(new_root 9b); : >"$CALLS"
out_on=$(run_reset DRY_RUN=0 BOX_SWAP_RESET_ROOT="$R9b" MEM_AVAIL_B="$(gib 49)" SWAP_TOTAL_B="$(gib 7)" SWAP_USED_B="$(gib 7)" LOAD1_VAL=4.10 NPROC_VAL=16 STUB_RC_SWAPON=1 2>&1); rc_on=$?
calls_on="$(cat "$CALLS")"; : >"$CALLS"
if [[ $rc_on -eq 1 && "$calls_on" == $'swapoff -a\nswapon -a\nswapon -a' \
  && "$out_on" == *"FATAL swapon -a failed (rc=1); recovery swapon -a failed (rc=1, swap may be off); /proc/swaps: none active"* ]]; then
  pass "9b. swapon -a failure retries swapon -a once and prints FATAL with /proc/swaps post-state"
else
  fail "9b. swapon failure (rc=$rc_on): $out_on | calls=$calls_on"
fi
out_both=$(run_reset DRY_RUN=0 BOX_SWAP_RESET_ROOT="$R9b" MEM_AVAIL_B="$(gib 49)" SWAP_TOTAL_B="$(gib 7)" SWAP_USED_B="$(gib 7)" LOAD1_VAL=4.10 NPROC_VAL=16 STUB_RC_SWAPOFF=1 STUB_RC_SWAPON=1 2>&1); rc_both=$?
calls_both="$(cat "$CALLS")"
if [[ $rc_both -eq 1 && "$calls_both" == $'swapoff -a\nswapon -a' \
  && "$out_both" == *"FATAL swapoff -a failed (rc=1); recovery swapon -a failed (rc=1, swap may be off); /proc/swaps: none active"* ]]; then
  pass "9c. swapoff -a + recovery swapon -a both failing prints FATAL with /proc/swaps post-state"
else
  fail "9c. both failing (rc=$rc_both): $out_both | calls=$calls_both"
fi

# 10. Invalid params (rc 2) and ./run harness (dry run)
R=$(new_root 10); : >"$CALLS"
out_bad=$(run_reset DRY_RUN=2 BOX_SWAP_RESET_ROOT="$R" 2>&1); rc_bad=$?
out_bm=$(run_reset BOX_SWAP_RESET_MARGIN_GB=abc BOX_SWAP_RESET_ROOT="$R" 2>&1); rc_bm=$?
out_run=$(cd "$UTL_ROOT" && PATH="$BIN:$PATH" DRY_RUN=1 BOX_SWAP_RESET_ROOT="$R" MEM_AVAIL_B="$(gib 49)" SWAP_TOTAL_B="$(gib 7)" SWAP_USED_B="$(gib 7)" LOAD1_VAL=4.10 NPROC_VAL=16 ./run -a do_box_swap_reset 2>&1); rc_run=$?
if [[ $rc_bad -eq 2 && $rc_bm -eq 2 && $rc_run -eq 0 && "$out_run" == *"PLAN would run: swapoff -a && swapon -a"* && ! -s "$CALLS" ]]; then
  pass "10. invalid params exit 2; ./run -a do_box_swap_reset runs end-to-end"
else
  fail "10. params/harness (bad=$rc_bad bm=$rc_bm run=$rc_run): $out_bad | $out_bm | $out_run"
fi

echo "box-swap-reset: $fails failure(s)"
[[ "$fails" -eq 0 ]]
