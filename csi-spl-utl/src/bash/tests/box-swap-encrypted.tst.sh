#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Test suite for do_box_swap_encrypted (SPL-7324). Runs against a fake root in
# a temp dir: no real /etc, /proc or swap is read or touched; sudo, systemctl,
# swapon, swapoff and df are stubs that log every call (df reports a planted
# free space). The swap file under a fake root is sparse (truncate).
#   1. DRY_RUN=1 (default) -> plan printed, nothing written, no stub called
#   2. DRY_RUN=0 -> file (0600, 8 GB), crypttab + fstab lines written once
#   3. second apply -> nothing changes (idempotent), lines still once
#   4. red control: plain swap active -> refused, nothing written;
#      the same root with that swap encrypted (dm uuid CRYPT-) -> applies
#   5. too little free space -> refused, nothing written
#   6. BOX_SWAP_GB out of 4..8 -> refused, exit 2
#   7. a differing crypttab line of the same name -> refused, untouched
#   8. BOX_SWAP_CMD=remove -> lines, marker and file gone, other lines kept
#   9. the crypttab line is plain dm-crypt with a /dev/urandom key and `swap`
#  10. invocation via the csi-spl-utl ./run harness (dry run)
#------------------------------------------------------------------------------
set -uo pipefail

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
UTL_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC_SH="$UTL_ROOT/src/bash/run/box-swap-encrypted.func.sh"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

BIN_DIR="$T/bin"
CALLS="$T/calls.log"
mkdir -p "$BIN_DIR"
: > "$CALLS"
for b in sudo systemctl swapon swapoff; do
  printf '#!/bin/bash\necho "%s $*" >> "%s"\nexit 0\n' "$b" "$CALLS" > "$BIN_DIR/$b"
  chmod +x "$BIN_DIR/$b"
done
# df stub: free KB from $T/avail_kb (default 60 GB)
printf '#!/bin/bash\necho "df $*" >> "%s"\nprintf "Filesystem 1024-blocks Used Available Capacity Mounted\\n/dev/x 100 0 %%s 1%% /mnt/data\\n" "$(cat "%s" 2>/dev/null || echo 62914560)"\n' \
  "$CALLS" "$T/avail_kb" > "$BIN_DIR/df"
chmod +x "$BIN_DIR/df"
export PATH="$BIN_DIR:$PATH"

# shellcheck source=/dev/null
source "$FUNC_SH"

new_root() {
  local r="$T/root$1"
  mkdir -p "$r/etc" "$r/proc" "$r/mnt/data" "$r/dev/mapper" "$r/sys/block"
  printf 'PARTUUID=x / ext4 rw 0 1\n' > "$r/etc/fstab"
  printf 'Filename\t\t\t\tType\t\tSize\t\tUsed\t\tPriority\n' > "$r/proc/swaps"
  echo "$r"
}
img() { echo "$1/mnt/data/box-swap.img"; }
nlines() { grep -c -- "$2" "$1" 2>/dev/null || true; }
privileged_calls() { grep -cE '^(sudo|systemctl|swapon|swapoff) ' "$CALLS" || true; }

# Case 1: dry run changes nothing
R=$(new_root 1); : > "$CALLS"
cp "$R/etc/fstab" "$T/fstab1.orig"
out=$(unset DRY_RUN; BOX_SWAP_ROOT=$R do_box_swap_encrypted 2>&1); rc=$?
if [[ $rc -eq 0 && "$out" == *"PLAN would create"* && "$out" == *"PLAN would write $R/etc/crypttab"* \
      && "$out" == *"PLAN would run: swapon /dev/mapper/cryptswap"* && ! -e "$(img "$R")" && ! -e "$R/etc/crypttab" ]] \
      && cmp -s "$R/etc/fstab" "$T/fstab1.orig" && [[ "$(privileged_calls)" == 0 ]]; then
  pass "1. DRY_RUN=1 prints the plan, writes nothing, runs nothing privileged"
else
  fail "1. dry run (rc=$rc, out=$out, calls=$(cat "$CALLS"))"
fi

# Case 2: apply writes the file and both lines once
R=$(new_root 2); : > "$CALLS"
out=$(DRY_RUN=0 BOX_SWAP_ROOT=$R do_box_swap_encrypted 2>&1); rc=$?
if [[ $rc -eq 0 && -f "$(img "$R")" && "$(stat -c '%a %s' "$(img "$R")")" == "600 8589934592" \
      && "$(nlines "$R/etc/crypttab" '^cryptswap ')" == 1 && "$(nlines "$R/etc/fstab" '^/dev/mapper/cryptswap none swap ')" == 1 \
      && "$(nlines "$R/etc/fstab" '^PARTUUID=x ')" == 1 && "$out" == *"SKIP (root $R): swapon /dev/mapper/cryptswap"* \
      && "$(privileged_calls)" == 0 ]]; then
  pass "2. DRY_RUN=0 creates the 0600 8 GB file and writes each line once"
else
  fail "2. apply (rc=$rc, out=$out, calls=$(cat "$CALLS"))"
fi

# Case 3: idempotent
cp "$R/etc/crypttab" "$T/ct3"; cp "$R/etc/fstab" "$T/fs3"
# the mapping is now active swap: plant it as the kernel would show it
mkdir -p "$R/sys/block/dm-0/dm"; echo "CRYPT-PLAIN-cryptswap" > "$R/sys/block/dm-0/dm/uuid"
ln -s ../dm-0 "$R/dev/mapper/cryptswap"; : > "$R/dev/dm-0"
printf '/dev/dm-0 partition 8388604 0 -2\n' >> "$R/proc/swaps"
out=$(DRY_RUN=0 BOX_SWAP_ROOT=$R do_box_swap_encrypted 2>&1); rc=$?
if [[ $rc -eq 0 && "$out" == *"already has"* && "$out" == *"already an active swap"* && "$out" != *"WROTE"* \
      && "$out" != *"SKIP"* && "$out" == *"/dev/dm-0 crypt"* ]] && cmp -s "$R/etc/crypttab" "$T/ct3" && cmp -s "$R/etc/fstab" "$T/fs3"; then
  pass "3. second apply changes nothing, each line still once"
else
  fail "3. idempotent (rc=$rc, out=$out)"
fi

# Case 4: red control - plain swap active refuses; the same swap on dm-crypt applies
R=$(new_root 4)
printf '/swapfile file 4194300 0 -2\n' >> "$R/proc/swaps"
red=$(DRY_RUN=0 BOX_SWAP_ROOT=$R do_box_swap_encrypted 2>&1); red_rc=$?
red_clean=no; [[ ! -e "$(img "$R")" && ! -e "$R/etc/crypttab" ]] && red_clean=yes
R4b=$(new_root 4b)
mkdir -p "$R4b/sys/block/dm-3/dm"; echo "CRYPT-PLAIN-other" > "$R4b/sys/block/dm-3/dm/uuid"; : > "$R4b/dev/dm-3"
printf '/dev/dm-3 partition 4194300 0 -2\n' >> "$R4b/proc/swaps"
green=$(DRY_RUN=0 BOX_SWAP_ROOT=$R4b do_box_swap_encrypted 2>&1); green_rc=$?
echo "  red  (rc=$red_rc): $(sed -n '/^FAIL/{p;q}' <<< "$red")"
echo "  green(rc=$green_rc): $(grep -E '^--- active' <<< "$green")"
if [[ $red_rc -eq 1 && "$red" == *"plain (unencrypted) swap is active: /swapfile"* && $red_clean == yes \
      && $green_rc -eq 0 && -f "$R4b/etc/crypttab" ]]; then
  pass "4. red control: plain swap refused (rc=1, nothing written); encrypted swap present applies (rc=0)"
else
  fail "4. red control (red_rc=$red_rc, clean=$red_clean, green_rc=$green_rc, red=$red)"
fi

# Case 5: too little free space (8 GB + 4 GB margin needed, 10 GB free)
R=$(new_root 5)
echo $((10 * 1024 * 1024)) > "$T/avail_kb"
out=$(DRY_RUN=0 BOX_SWAP_ROOT=$R do_box_swap_encrypted 2>&1); rc=$?
rm -f "$T/avail_kb"
if [[ $rc -eq 1 && "$out" == *"has 10 GB free, needs 8 GB + 4 GB margin"* && ! -e "$(img "$R")" && ! -e "$R/etc/crypttab" ]]; then
  pass "5. too little free space refused (rc=1), nothing written"
else
  fail "5. free space (rc=$rc, out=$out)"
fi

# Case 6: size outside 4..8
R=$(new_root 6)
out=$(DRY_RUN=0 BOX_SWAP_ROOT=$R BOX_SWAP_GB=16 do_box_swap_encrypted 2>&1); rc=$?
if [[ $rc -eq 2 && "$out" == *"BOX_SWAP_GB must be 4..8"* && ! -e "$(img "$R")" ]]; then
  pass "6. BOX_SWAP_GB=16 refused (rc=2), nothing written"
else
  fail "6. size (rc=$rc, out=$out)"
fi

# Case 7: a differing crypttab line of the same name
R=$(new_root 7)
printf 'cryptswap /dev/sdb1 /dev/urandom swap\n' > "$R/etc/crypttab"
cp "$R/etc/crypttab" "$T/ct7"
out=$(DRY_RUN=0 BOX_SWAP_ROOT=$R BOX_SWAP_GB=4 do_box_swap_encrypted 2>&1); rc=$?
if [[ $rc -eq 1 && "$out" == *"has a different line for cryptswap"* ]] && cmp -s "$R/etc/crypttab" "$T/ct7"; then
  pass "7. a differing crypttab line is refused (rc=1) and left untouched"
else
  fail "7. differing line (rc=$rc, out=$out)"
fi

# Case 8: remove undoes case 2's apply, keeps the other lines
R="$T/root2"
out=$(BOX_SWAP_CMD=remove DRY_RUN=0 BOX_SWAP_ROOT=$R do_box_swap_encrypted 2>&1); rc=$?
if [[ $rc -eq 0 && ! -e "$(img "$R")" && "$(nlines "$R/etc/crypttab" 'cryptswap')" == 0 \
      && "$(nlines "$R/etc/fstab" 'cryptswap')" == 0 && "$(nlines "$R/etc/fstab" '^PARTUUID=x ')" == 1 \
      && "$out" == *"SKIP (root $R): swapoff /dev/mapper/cryptswap"* \
      && "$out" == *"SKIP (root $R): systemctl stop systemd-cryptsetup@cryptswap.service"* ]]; then
  pass "8. remove: swapoff + detach planned, both lines and the file gone, other lines kept"
else
  fail "8. remove (rc=$rc, out=$out, fstab=$(cat "$R/etc/fstab"))"
fi

# Case 9: the crypttab line itself
line=$(box_swap_crypttab_line cryptswap /mnt/data/box-swap.img)
if [[ "$line" == "cryptswap /mnt/data/box-swap.img /dev/urandom "* && "$line" == *swap,plain,* \
      && "$(box_swap_fstab_line cryptswap)" == "/dev/mapper/cryptswap none swap sw,nofail 0 0" ]]; then
  pass "9. crypttab: plain dm-crypt, /dev/urandom key, swap option; fstab on /dev/mapper"
else
  fail "9. lines ($line)"
fi

# Case 10: via the ./run harness
R=$(new_root 10)
out=$(cd "$UTL_ROOT" && DRY_RUN=1 BOX_SWAP_ROOT=$R ./run -a do_box_swap_encrypted 2>&1); rc=$?
if [[ $rc -eq 0 && "$out" == *"PLAN would write $R/etc/crypttab"* && ! -e "$R/etc/crypttab" ]]; then
  pass "10. ./run -a do_box_swap_encrypted works end-to-end"
else
  fail "10. harness (rc=$rc, out=$out)"
fi

if [[ $fails -eq 0 ]]; then
  echo "OK box-swap-encrypted.tst.sh: all 10 cases passed"
  exit 0
fi
echo "FAIL box-swap-encrypted.tst.sh: $fails case(s) failed"
exit 1
