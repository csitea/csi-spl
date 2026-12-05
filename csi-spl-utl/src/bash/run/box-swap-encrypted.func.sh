#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Add ENCRYPTED swap on this box: a swap file (BOX_SWAP_GB, 4..8 GB)
# @description under /mnt/data, opened as plain dm-crypt with a fresh random key
# @description from /dev/urandom on every boot (an /etc/crypttab line with the
# @description `swap` option) and swapped on from /dev/mapper/<name> (the matching
# @description /etc/fstab line). It is the in-source record of this OS setting
# @description (SPL-7324, spec 071 section 5.4); do_spl_box_seat_check's swap row
# @description passes it (dm uuid CRYPT-PLAIN-<name>) and fails plain swap.
# @description Dry run unless DRY_RUN=0: prints the plan, changes nothing. Idempotent:
# @description a second run changes nothing. Refuses while any active swap is plain
# @description (unencrypted), when free space is below the file size plus a margin,
# @description and when a crypttab or fstab line of the same name differs.
# @description BOX_SWAP_CMD=remove undoes it: swapoff, detach the mapping, remove
# @description both lines and the file. Needs no cryptsetup CLI: systemd-cryptsetup
# @description attaches and detaches. A real run on root / uses `sudo -n`; under any
# @description other root (tests) it writes the files (a sparse swap file) and
# @description prints SKIP for the system steps.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param BOX_SWAP_CMD (optional) - apply (default) or remove
# @param BOX_SWAP_GB (optional) - swap size in GB, 4..8, default 8
# @param BOX_SWAP_FILE (optional) - the swap file, default /mnt/data/box-swap.img
# @param BOX_SWAP_NAME (optional) - the dm-crypt mapping name, default cryptswap
# @param BOX_SWAP_MARGIN_GB (optional) - free space kept beyond the file, default 4
# @param BOX_SWAP_ROOT (optional) - the root /etc, /proc and the file live under, default /
# @example ./run -a do_box_swap_encrypted
# @example DRY_RUN=0 BOX_SWAP_GB=8 ./run -a do_box_swap_encrypted
# @example BOX_SWAP_CMD=remove DRY_RUN=0 ./run -a do_box_swap_encrypted
#------------------------------------------------------------------------------

box_swap_marker='# csi-spl-utl do_box_swap_encrypted (SPL-7324): encrypted swap, fresh key each boot'

# box_swap_crypttab_line <name> <file> - plain dm-crypt, key from /dev/urandom.
box_swap_crypttab_line() {
  printf '%s %s /dev/urandom swap,plain,cipher=aes-xts-plain64,size=512,nofail\n' "$1" "$2"
}

# box_swap_fstab_line <name>
box_swap_fstab_line() {
  printf '/dev/mapper/%s none swap sw,nofail 0 0\n' "$1"
}

# box_swap_active <root> - one "<device> <kind>" row per active swap, kind
# plain|zram|crypt; the same rule as spl_bsc_swap_ok (csi-spl-orc seat check).
box_swap_active() {
  local r="$1" name base uuid kind
  [[ -r "$r/proc/swaps" ]] || return 0
  while read -r name _; do
    [[ -z "$name" || "$name" == Filename ]] && continue
    base="$(basename "$(readlink -f "$r$name" 2>/dev/null || echo "$name")")"
    kind=plain
    if [[ "$base" == zram* ]]; then
      kind=zram
    elif [[ "$base" == dm-* ]]; then
      uuid="$(cat "$r/sys/block/$base/dm/uuid" 2>/dev/null)"
      [[ "$uuid" == CRYPT-* ]] && kind=crypt
    fi
    printf '%s %s\n' "$name" "$kind"
  done <"$r/proc/swaps"
}

# box_swap_is_ours <root> <name> - our mapping is an active swap.
box_swap_is_ours() {
  local r="$1" dm="/dev/mapper/$2" base
  base="$(basename "$(readlink -f "$r$dm" 2>/dev/null || echo "$dm")")"
  awk -v a="$dm" -v b="/dev/$base" '$1 == a || $1 == b {f=1} END {exit !f}' "$r/proc/swaps" 2>/dev/null
}

# box_swap_line_state <file> <field1> <want> -> absent | same | differs
box_swap_line_state() {
  local f="$1" key="$2" want="$3" got
  got="$(awk -v k="$key" '$1 == k' "$f" 2>/dev/null)"
  [[ -z "$got" ]] && { echo absent; return; }
  [[ "$got" == "$want" ]] && echo same || echo differs
}

# box_swap_sys <root> <dry> <cmd...> - a privileged step: planned in a dry run,
# run with sudo -n on root /, printed as SKIP under a test root.
box_swap_sys() {
  local root="$1" dry="$2"; shift 2
  if [[ "$dry" == 1 ]]; then echo "PLAN would run: $*"; return 0; fi
  if [[ -n "$root" ]]; then echo "SKIP (root $root): $*"; return 0; fi
  echo "RUN $*"
  sudo -n "$@"
}

# box_swap_put <root> <dry> <src> <dst> - write a file (0644 if new; an
# existing file keeps its mode and owner).
box_swap_put() {
  local root="$1" dry="$2" src="$3" dst="$4"
  [[ "$dry" == 1 ]] && { echo "PLAN would write $dst"; return 0; }
  if [[ -n "$root" ]]; then
    if [[ -e "$dst" ]]; then cp "$src" "$dst"; else install -D -m 0644 "$src" "$dst"; fi
  elif [[ -e "$dst" ]]; then
    sudo -n cp "$src" "$dst"
  else
    sudo -n install -D -m 0644 "$src" "$dst"
  fi || { echo "FAIL could not write $dst"; return 1; }
  echo "WROTE $dst"
}

# box_swap_add_line <root> <dry> <etc file> <field1> <line> - append once,
# after the marker comment.
box_swap_add_line() {
  local root="$1" dry="$2" f="$3" key="$4" line="$5" st tmp rc
  st="$(box_swap_line_state "$f" "$key" "$line")"
  case "$st" in
    same) echo "OK $f already has: $line"; return 0 ;;
    differs) echo "FAIL refused: $f has a different line for $key: $(awk -v k="$key" '$1 == k' "$f"); remove it first"; return 1 ;;
  esac
  echo "ADD $f: $line"
  tmp="$(mktemp)"
  [[ -f "$f" ]] && cat "$f" >"$tmp"
  printf '%s\n%s\n' "$box_swap_marker" "$line" >>"$tmp"
  box_swap_put "$root" "$dry" "$tmp" "$f"; rc=$?
  rm -f "$tmp"; return "$rc"
}

# box_swap_drop_line <root> <dry> <etc file> <field1> - remove the line and
# the marker comment.
box_swap_drop_line() {
  local root="$1" dry="$2" f="$3" key="$4" tmp rc
  [[ "$(box_swap_line_state "$f" "$key" x)" == absent ]] && { echo "OK $f has no line for $key"; return 0; }
  echo "DROP $f: $(awk -v k="$key" '$1 == k' "$f")"
  tmp="$(mktemp)"
  awk -v k="$key" -v m="$box_swap_marker" '$0 != m && $1 != k' "$f" >"$tmp"
  box_swap_put "$root" "$dry" "$tmp" "$f"; rc=$?
  rm -f "$tmp"; return "$rc"
}

# box_swap_refuse_plain <root> - 1 when any active swap is plain.
box_swap_refuse_plain() {
  local plain
  plain="$(box_swap_active "$1" | awk '$2 == "plain" {print $1}' | tr '\n' ' ')"
  [[ -z "$plain" ]] && return 0
  echo "FAIL refused: plain (unencrypted) swap is active: ${plain% }; swapoff it and remove its fstab line first"
  return 1
}

# box_swap_make_file <root> <dry> <file under root> <gb> <margin_gb>
box_swap_make_file() {
  local root="$1" dry="$2" f="$3" gb="$4" margin="$5" dir avail_kb need_kb size
  if [[ -e "$f" ]]; then
    size="$(stat -c %s "$f")"
    [[ "$size" == $((gb * 1024 * 1024 * 1024)) ]] || { echo "FAIL refused: $f exists with $size bytes, not ${gb} GB; BOX_SWAP_CMD=remove first"; return 1; }
    echo "OK $f exists, ${gb} GB"; return 0
  fi
  dir="$(dirname "$f")"
  [[ -d "$dir" ]] || { echo "FAIL $dir does not exist"; return 1; }
  avail_kb="$(df -Pk "$dir" | awk 'NR == 2 {print $4}')"
  [[ "$avail_kb" =~ ^[0-9]+$ ]] || { echo "FAIL could not read the free space of $dir"; return 1; }
  need_kb=$(((gb + margin) * 1024 * 1024))
  (( avail_kb >= need_kb )) || { echo "FAIL refused: $dir has $((avail_kb / 1024 / 1024)) GB free, needs ${gb} GB + ${margin} GB margin"; return 1; }
  echo "OK $dir has $((avail_kb / 1024 / 1024)) GB free, needs $((gb + margin))"
  [[ "$dry" == 1 ]] && { echo "PLAN would create $f (${gb} GB, mode 0600, owner root)"; return 0; }
  if [[ -n "$root" ]]; then
    truncate -s "${gb}G" "$f" && chmod 0600 "$f"
  else
    sudo -n fallocate -l "${gb}G" "$f" && sudo -n chmod 0600 "$f" && sudo -n chown root:root "$f"
  fi || { echo "FAIL could not create $f"; return 1; }
  echo "CREATED $f (${gb} GB, mode 0600)"
}

# box_swap_apply <root> <dry> <file> <name> <gb> <margin>
box_swap_apply() {
  local root="$1" dry="$2" f="$3" name="$4" gb="$5" margin="$6" dm="/dev/mapper/$4"
  box_swap_refuse_plain "$root" || return 1
  box_swap_make_file "$root" "$dry" "$root$f" "$gb" "$margin" || return 1
  box_swap_add_line "$root" "$dry" "$root/etc/crypttab" "$name" "$(box_swap_crypttab_line "$name" "$f")" || return 1
  box_swap_add_line "$root" "$dry" "$root/etc/fstab" "$dm" "$(box_swap_fstab_line "$name")" || return 1
  if box_swap_is_ours "$root" "$name"; then
    echo "OK $dm is already an active swap, nothing to bring up"
    return 0
  fi
  box_swap_sys "$root" "$dry" systemctl daemon-reload || return 1
  box_swap_sys "$root" "$dry" systemctl start "systemd-cryptsetup@$name.service" || return 1
  box_swap_sys "$root" "$dry" swapon "$dm" || return 1
  [[ "$dry" == 1 ]] && echo "DRY_RUN=1: nothing changed; DRY_RUN=0 applies"
  return 0
}

# box_swap_remove <root> <dry> <file> <name>
box_swap_remove() {
  local root="$1" dry="$2" f="$3" name="$4" dm="/dev/mapper/$4"
  if box_swap_is_ours "$root" "$name"; then
    box_swap_sys "$root" "$dry" swapoff "$dm" || return 1
  else
    echo "OK $dm is not an active swap"
  fi
  if [[ -e "$root$dm" ]]; then
    box_swap_sys "$root" "$dry" systemctl stop "systemd-cryptsetup@$name.service" || return 1
  else
    echo "OK no mapping $dm"
  fi
  box_swap_drop_line "$root" "$dry" "$root/etc/fstab" "$dm" || return 1
  box_swap_drop_line "$root" "$dry" "$root/etc/crypttab" "$name" || return 1
  if [[ ! -e "$root$f" ]]; then
    echo "OK no file $root$f"
  elif [[ "$dry" == 1 ]]; then
    echo "PLAN would remove $root$f"
  elif [[ -n "$root" ]]; then
    rm -f "$root$f" || { echo "FAIL could not remove $root$f"; return 1; }
    echo "REMOVED $root$f"
  else
    sudo -n rm -f "$f" || { echo "FAIL could not remove $f"; return 1; }
    echo "REMOVED $f"
  fi
  box_swap_sys "$root" "$dry" systemctl daemon-reload || return 1
  [[ "$dry" == 1 ]] && echo "DRY_RUN=1: nothing changed; DRY_RUN=0 removes"
  return 0
}

do_box_swap_encrypted() {
  local dry="${DRY_RUN:-1}" cmd="${BOX_SWAP_CMD:-apply}" gb="${BOX_SWAP_GB:-8}"
  local f="${BOX_SWAP_FILE:-/mnt/data/box-swap.img}" name="${BOX_SWAP_NAME:-cryptswap}"
  local margin="${BOX_SWAP_MARGIN_GB:-4}" root="${BOX_SWAP_ROOT:-/}" rc
  root="${root%/}"
  [[ "$dry" == 0 || "$dry" == 1 ]] || { echo "FAIL DRY_RUN must be 0 or 1, got '$dry'"; return 2; }
  [[ "$gb" =~ ^[4-8]$ ]] || { echo "FAIL BOX_SWAP_GB must be 4..8, got '$gb'"; return 2; }
  [[ "$margin" =~ ^[0-9]+$ ]] || { echo "FAIL BOX_SWAP_MARGIN_GB must be a whole number, got '$margin'"; return 2; }
  [[ "$name" =~ ^[a-z][a-z0-9_-]{0,31}$ ]] || { echo "FAIL BOX_SWAP_NAME must match [a-z][a-z0-9_-]*, got '$name'"; return 2; }
  [[ "$f" == /* && "$f" != *[[:space:]]* ]] || { echo "FAIL BOX_SWAP_FILE must be an absolute path without spaces, got '$f'"; return 2; }
  echo "PLAN $cmd encrypted swap: file $f (${gb} GB), mapping /dev/mapper/$name, root ${root:-/}, DRY_RUN=$dry"
  case "$cmd" in
    apply) box_swap_apply "$root" "$dry" "$f" "$name" "$gb" "$margin"; rc=$? ;;
    remove) box_swap_remove "$root" "$dry" "$f" "$name"; rc=$? ;;
    *) echo "FAIL BOX_SWAP_CMD must be apply or remove, got '$cmd'"; return 2 ;;
  esac
  echo "--- active swap: $(box_swap_active "$root" | tr '\n' ',' | sed 's/,$//')"
  return "$rc"
}
