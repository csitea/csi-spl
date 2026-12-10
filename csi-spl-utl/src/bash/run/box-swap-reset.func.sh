#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Flush active swap back into RAM (`swapoff -a && swapon -a`) only
# @description when available RAM > used swap + BOX_SWAP_RESET_MARGIN_GB (4 GB)
# @description AND 1-minute load average < nproc (SPL-7641, owner poll 5a4af031
# @description item D). Dry run unless DRY_RUN=0: prints the measured numbers
# @description and the plan without touching swap. Refuses (exit 1) whenever
# @description any guard fails, naming the exact numbers and reason.
# @description Compatible with the encrypted swap of do_box_swap_encrypted
# @description (box-swap-encrypted.func.sh): never stops or closes any dm-crypt
# @description mapping or systemd-cryptsetup unit, and verifies before swapoff
# @description that every active CRYPT-* dm-crypt swap has an auto swap entry
# @description in /etc/fstab so `swapon -a` re-enables it cleanly. If either
# @description swapoff -a or swapon -a fails, runs swapon -a once to restore
# @description swap and prints FATAL with the post-state from /proc/swaps.
# @param DRY_RUN (optional) - 1 (default, prints plan and numbers) or 0 (runs swapoff -a && swapon -a)
# @param BOX_SWAP_RESET_MARGIN_GB (optional) - RAM headroom needed above used swap in GB, default 4
# @param BOX_SWAP_RESET_ROOT (optional) - alternate root for /proc/swaps, /sys/block, /dev/mapper and /etc/fstab (tests), default /
# @example ./run -a do_box_swap_reset
# @example DRY_RUN=0 ./run -a do_box_swap_reset
#------------------------------------------------------------------------------

# box_swap_reset_gb <bytes> - bytes formatted as GB (2 decimals)
box_swap_reset_gb() {
  awk -v b="$1" 'BEGIN { printf "%.2f GB", b / 1073741824 }'
}

# box_swap_reset_read_mem - populate BSR_AVAIL_B, BSR_SWAP_TOTAL_B, BSR_SWAP_USED_B from `free -b`
box_swap_reset_read_mem() {
  local out parsed
  out="$(LC_ALL=C free -b 2>&1)" || { echo "FAIL could not run free -b: $out"; return 1; }
  parsed="$(awk '
    $1 == "Mem:"  { avail = $7 }
    $1 == "Swap:" { stot = $2; sused = $3 }
    END { print avail, stot, sused }
  ' <<<"$out")"
  read -r BSR_AVAIL_B BSR_SWAP_TOTAL_B BSR_SWAP_USED_B <<<"$parsed"
  [[ "$BSR_AVAIL_B" =~ ^[0-9]+$ && "$BSR_SWAP_TOTAL_B" =~ ^[0-9]+$ && "$BSR_SWAP_USED_B" =~ ^[0-9]+$ ]] && return 0
  echo "FAIL could not parse free -b output"
  return 1
}

# box_swap_reset_read_load - populate BSR_LOAD1 from `uptime` and BSR_NPROC from `nproc`
box_swap_reset_read_load() {
  local up
  up="$(LC_ALL=C uptime 2>&1)" || { echo "FAIL could not run uptime: $up"; return 1; }
  BSR_LOAD1="$(awk -F'load average:' 'NF > 1 { gsub(/^ +/, "", $2); split($2, a, ","); gsub(/[^0-9.]/, "", a[1]); print a[1] }' <<<"$up")"
  BSR_NPROC="$(nproc 2>/dev/null || true)"
  [[ "$BSR_LOAD1" =~ ^[0-9]+(\.[0-9]+)?$ ]] || { echo "FAIL could not parse load1 from uptime: $up"; return 1; }
  [[ "$BSR_NPROC" =~ ^[1-9][0-9]*$ ]] || { echo "FAIL could not read nproc: '$BSR_NPROC'"; return 1; }
  return 0
}

# box_swap_reset_fstab_has <fstab> <dev1> [dev2] - 0 when an uncommented auto swap entry matches
box_swap_reset_fstab_has() {
  local f="$1" d1="$2" d2="${3:-}"
  [[ -r "$f" ]] || return 1
  awk -v d1="$d1" -v d2="$d2" '
    /^[[:space:]]*($|#)/ { next }
    $3 == "swap" && ($1 == d1 || (d2 != "" && $1 == d2)) {
      n = split($4, o, ",")
      noauto = 0
      for (i = 1; i <= n; i++) if (o[i] == "noauto") noauto = 1
      if (!noauto) { ok = 1; exit 0 }
    }
    END { exit !ok }
  ' "$f"
}

# box_swap_reset_crypt_check <root> - verify every active CRYPT-* dm-crypt swap
# has an auto swap entry in <root>/etc/fstab so `swapon -a` brings it back
# without touching systemd-cryptsetup or its dm-crypt mapping.
box_swap_reset_crypt_check() {
  local r="$1" dev base uuid dm_name mapper m rc=0
  [[ -r "$r/proc/swaps" ]] || return 0
  while read -r dev _; do
    [[ -z "$dev" || "$dev" == Filename ]] && continue
    base="$(basename "$(readlink -f "$r$dev" 2>/dev/null || echo "$dev")")"
    [[ "$base" == dm-* ]] || continue
    uuid="$(cat "$r/sys/block/$base/dm/uuid" 2>/dev/null || true)"
    [[ "$uuid" == CRYPT-* ]] || continue
    dm_name="$(cat "$r/sys/block/$base/dm/name" 2>/dev/null || true)"
    if [[ -z "$dm_name" ]]; then
      for m in "$r/dev/mapper/"*; do
        [[ -L "$m" && "$(basename "$(readlink -f "$m" 2>/dev/null || true)")" == "$base" ]] && { dm_name="$(basename "$m")"; break; }
      done
    fi
    mapper="/dev/mapper/${dm_name:-$base}"
    if box_swap_reset_fstab_has "$r/etc/fstab" "$mapper" "$dev"; then
      echo "OK encrypted swap mapping preserved: $mapper ($uuid) in ${r}/etc/fstab"
    else
      echo "FAIL refused: encrypted swap $mapper ($dev, $uuid) has no auto swap entry in ${r}/etc/fstab; swapon -a would not re-enable it"
      rc=1
    fi
  done <"$r/proc/swaps"
  return "$rc"
}

# box_swap_reset_guards <root> <margin_gb> - 0 safe, 1 refused, 3 swap_used == 0
box_swap_reset_guards() {
  local root="$1" margin_gb="$2" margin_b need_b bad=0
  if (( BSR_SWAP_TOTAL_B == 0 )); then
    echo "FAIL refused: no active swap (swap total is 0)"
    return 1
  fi
  if (( BSR_SWAP_USED_B == 0 )); then
    return 3
  fi
  margin_b=$(( margin_gb * 1073741824 ))
  need_b=$(( BSR_SWAP_USED_B + margin_b ))
  if (( BSR_AVAIL_B <= need_b )); then
    echo "FAIL refused: available RAM ($(box_swap_reset_gb "$BSR_AVAIL_B")) <= used swap ($(box_swap_reset_gb "$BSR_SWAP_USED_B")) + ${margin_gb} GB margin (need > $(box_swap_reset_gb "$need_b"))"
    bad=1
  fi
  if ! awk -v l="$BSR_LOAD1" -v n="$BSR_NPROC" 'BEGIN { exit !(l < n) }'; then
    echo "FAIL refused: load1 ($BSR_LOAD1) >= nproc ($BSR_NPROC)"
    bad=1
  fi
  box_swap_reset_crypt_check "$root" || bad=1
  return "$bad"
}

# box_swap_reset_swaps_state <root> - one-line summary of active swaps in <root>/proc/swaps
box_swap_reset_swaps_state() {
  local f="$1/proc/swaps" out
  [[ -r "$f" ]] || { echo "unreadable ($f)"; return 0; }
  out="$(awk 'NR > 1 && NF { printf "%s%s(%s,%s/%s)", (n++ ? ", " : ""), $1, $2, $4, $3 }' "$f")"
  echo "${out:-none active}"
}

# box_swap_reset_recover <root> <what> <rc> [priv...] - after a swapoff or
# swapon failure, run swapon -a once to restore swap and print FATAL with
# the post-state from <root>/proc/swaps.
box_swap_reset_recover() {
  local root="$1" what="$2" rc="$3" rrc=0 state status
  shift 3
  "$@" swapon -a || rrc=$?
  state="$(box_swap_reset_swaps_state "$root")"
  if (( rrc == 0 )); then
    status="recovery swapon -a succeeded (rc=0, swap restored)"
  else
    status="recovery swapon -a failed (rc=$rrc, swap may be off)"
  fi
  echo "FATAL $what failed (rc=$rc); $status; /proc/swaps: $state"
  return 1
}

do_box_swap_reset() {
  local dry="${DRY_RUN:-1}" margin="${BOX_SWAP_RESET_MARGIN_GB:-4}" root="${BOX_SWAP_RESET_ROOT:-/}"
  local need_b grc=0 rc=0
  local -a priv=()
  root="${root%/}"
  [[ "$dry" == 0 || "$dry" == 1 ]] || { echo "FAIL DRY_RUN must be 0 or 1, got '$dry'"; return 2; }
  [[ "$margin" =~ ^[0-9]+$ ]] || { echo "FAIL BOX_SWAP_RESET_MARGIN_GB must be a whole number, got '$margin'"; return 2; }
  box_swap_reset_read_mem || return 1
  box_swap_reset_read_load || return 1
  need_b=$(( BSR_SWAP_USED_B + margin * 1073741824 ))
  echo "INFO swap-reset metrics: avail_ram=$(box_swap_reset_gb "$BSR_AVAIL_B"), swap_used=$(box_swap_reset_gb "$BSR_SWAP_USED_B") (total $(box_swap_reset_gb "$BSR_SWAP_TOTAL_B")), margin=${margin} GB (need > $(box_swap_reset_gb "$need_b")), load1=${BSR_LOAD1}, nproc=${BSR_NPROC}, DRY_RUN=${dry}"
  box_swap_reset_guards "$root" "$margin" || grc=$?
  if (( grc == 3 )); then
    echo "OK swap used is $(box_swap_reset_gb "$BSR_SWAP_USED_B"): nothing to reset"
    return 0
  fi
  (( grc == 0 )) || return 1
  if [[ "$dry" == 1 ]]; then
    echo "PLAN would run: swapoff -a && swapon -a"
    echo "DRY_RUN=1: nothing changed; DRY_RUN=0 applies"
    return 0
  fi
  [[ -z "$root" && "$(id -u)" != 0 ]] && priv=(sudo -n)
  echo "RUN ${priv[*]:+${priv[*]} }swapoff -a && ${priv[*]:+${priv[*]} }swapon -a"
  "${priv[@]}" swapoff -a || { rc=$?; box_swap_reset_recover "$root" "swapoff -a" "$rc" "${priv[@]}"; return 1; }
  "${priv[@]}" swapon -a || { rc=$?; box_swap_reset_recover "$root" "swapon -a" "$rc" "${priv[@]}"; return 1; }
  box_swap_reset_read_mem >/dev/null 2>&1 || true
  echo "OK swap reset complete: swap_used=$(box_swap_reset_gb "$BSR_SWAP_USED_B"), avail_ram=$(box_swap_reset_gb "$BSR_AVAIL_B")"
  return 0
}
