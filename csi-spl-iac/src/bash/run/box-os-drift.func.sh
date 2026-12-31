#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description SPL-7323 (spec 071, the owner's H1): read-only check of this
# @description box against the box OS baseline of cnf/box-os/. One line per
# @description setting of this box's class:
# @description   ok|drift|missing file <target> (<baseline file>)
# @description   ok|drift|missing sysctl <key> want=<v> have=<v>
# @description   ok|drift|missing mode <path as written> want=<mode> [have=<mode user:group>]
# @description   missing pkg <pkg> (<baseline file>), missing token <NAME> (<baseline file>)
# @description   n/a file <target> (<pkg> not installed | no <path> on this box)
# @description   n/a file <baseline file> (no <NAME> on this box)
# @description   n/a sysctl <key> want=<v> have=absent (a `-key` the kernel lacks)
# @description   ok|missing|n/a group <group> member <user as written> (<file>)
# @description   ok|drift group <group> forbidden=<count> (<file>)
# @description   ok|drift|missing fstab <mount point> (<file>)
# @description   ok|drift mount <mount point> want=<opts> have=<opts> (<file>)
# @description It changes nothing and prints no file content. Exit 0 when all
# @description is ok, 3 on any drift or missing, 1 on an error. Fix a drift
# @description with do_box_os_apply (dry run first). For the daily box check.
# @param BOX_CLASS (optional) - pc or satellite; default BOX_CLASS in $SPOOL_BOX_ENV
# @param BOX_OS_ROOT (optional) - a fake root dir for tests, default none (/);
# @param        under it owners are not checked
# @param BOX_OS_DIR (optional) - default $PROJ_PATH/cnf/box-os
# @example BOX_CLASS=satellite ./run -a do_box_os_drift
#------------------------------------------------------------------------------
# shellcheck source=../../../lib/bash/funcs/box-os.func.sh
. "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && cd ../../.. && pwd)/lib/bash/funcs/box-os.func.sh"

# _box_os_drift_sysctl <rendered> : one line per @box-os-sysctl key=value; rc 3 on drift
_box_os_drift_sysctl() {
  local kv key want have opt rc=0
  while IFS= read -r kv; do
    [[ "$kv" == *=* ]] || continue
    opt=0; [[ "$kv" == -* ]] && { opt=1; kv="${kv#-}"; }
    key="${kv%%=*}" want="${kv#*=}"
    if [[ ! -r "${BOX_OS_ROOT:-}/proc/sys/${key//./\/}" ]]; then
      if [[ "$opt" == 1 ]]; then echo "n/a sysctl $key want=$want have=absent"; continue; fi
      echo "missing sysctl $key want=$want have=absent"; rc=3; continue
    fi
    have="$(tr -s '[:space:]' ' ' <"${BOX_OS_ROOT:-}/proc/sys/${key//./\/}")"; have="${have% }"
    if [[ "$have" == "$want" ]]; then echo "ok sysctl $key want=$want have=$have"
    else echo "drift sysctl $key want=$want have=$have"; rc=3; fi
  done < <(box_os_meta "$1" sysctl)
  return "$rc"
}

# _box_os_drift_file <name> <rendered>: the file, its package and its sysctl keys
_box_os_drift_file() {
  local target dest p mode own st rc=0
  target="$(box_os_meta "$2" target | tail -n1)"; dest="${BOX_OS_ROOT:-}$target"
  p="$(box_os_na "$2")"
  if [[ -n "$p" ]]; then echo "n/a file $target ($p)"; return 0; fi
  for p in $(box_os_meta "$2" requires-pkg); do
    box_os_pkg_ok "$p" || { echo "missing pkg $p ($1)"; rc=3; }
  done
  if [[ ! -e "$dest" ]]; then echo "missing file $target ($1)"; rc=3
  else
    mode="$(box_os_meta "$2" mode | tail -n1)"; own="$(box_os_meta "$2" owner | tail -n1)"
    st="$(box_os_stat "$dest")"
    if ! cmp -s "$2" "$dest"; then echo "drift file $target ($1): content"; rc=3
    elif ! box_os_mode_eq "${mode:-0644}" "${st%% *}"; then echo "drift file $target ($1): mode ${st%% *} want ${mode:-0644}"; rc=3
    elif [[ -n "$own" ]] && box_os_check_owner && ! box_os_owner_ok "$own" "${st#* }"; then
      echo "drift file $target ($1): owner ${st#* } want $own"; rc=3
    else echo "ok file $target ($1)"; fi
  fi
  _box_os_drift_sysctl "$2" || rc=3
  return "$rc"
}

# _box_os_drift_modes <name> <raw tsv> <rendered tsv> <class>: one line per row;
# prints each path as written (a token stays a token, nothing box-local leaks)
_box_os_drift_modes() {
  local raw=() path mode own st i=0 rc=0
  mapfile -t raw < <(box_os_modes_rows "$2" "$4" | cut -f1)
  while IFS=$'\t' read -r path mode own; do
    st="$(box_os_stat "${BOX_OS_ROOT:-}$path")"
    if [[ -z "$st" ]]; then echo "missing mode ${raw[i]} want=$mode"; rc=3
    elif ! box_os_mode_eq "$mode" "${st%% *}"; then echo "drift mode ${raw[i]} want=$mode have=$st"; rc=3
    elif box_os_check_owner && ! box_os_owner_ok "$own" "${st#* }"; then echo "drift mode ${raw[i]} want=$mode $own have=$st"; rc=3
    else echo "ok mode ${raw[i]} want=$mode"; fi
    i=$((i + 1))
  done < <(box_os_modes_rows "$3" "$4")
  return "$rc"
}

# _box_os_drift_groups <name> <raw tsv> <rendered tsv> <class>: one line per
# member (as written: a token stays a token) and one forbidden count per group
_box_os_drift_groups() {
  local raw=() g m need st i=0 rc=0 cnt seen=" "
  mapfile -t raw < <(box_os_groups_rows "$2" "$4" | cut -f2)
  while IFS=$'\t' read -r g m need; do
    if [[ "$seen" != *" $g "* ]]; then
      seen+="$g "
      if [[ -z "$(box_os_gid "$g")" ]]; then echo "missing group $g ($1)"; rc=3; fi
      cnt="$(box_os_forbidden_count "$3" "$g")"
      if [[ "$cnt" == 0 ]]; then echo "ok group $g forbidden=0 ($1)"
      else echo "drift group $g forbidden=$cnt ($1)"; rc=3; fi
    fi
    st="$(box_os_row_state "$m" "$g" "$need")"
    case "$st" in
      ok | n/a) echo "$st group $g member ${raw[i]} ($1)" ;;
      *) echo "missing group $g member ${raw[i]} ($1)$([[ "$st" == nouser ]] && echo ': no such user')"; rc=3 ;;
    esac
    i=$((i + 1))
  done < <(box_os_groups_rows "$3" "$4")
  return "$rc"
}

# _box_os_drift_fstab <name> <rendered>: per line the box's fstab line and the
# live mount options
_box_os_drift_fstab() {
  local line mp type opts have live miss want rc=0
  while IFS= read -r line; do
    read -r _ mp type opts _ <<<"$line"
    have="$(box_os_fstab_have "$mp")"
    if [[ -z "$have" ]]; then echo "missing fstab $mp ($1)"; rc=3
    elif [[ "$have" != "$line" ]]; then echo "drift fstab $mp ($1)"; rc=3
    else echo "ok fstab $mp ($1)"; fi
    live="$(box_os_live_opts "$mp" "$type")"; miss="$(box_os_live_missing "$opts" "$live")"
    want="$(tr ',' '\n' <<<"$opts" | grep -vx defaults | paste -sd,)"
    if [[ -z "$miss" ]]; then echo "ok mount $mp want=$want have=$live ($1)"
    else echo "drift mount $mp want=$want have=${live:-none} ($1)"; rc=3; fi
  done < <(box_os_fstab_lines "$2")
  return "$rc"
}

# _box_os_drift_one <name> <class>: rc 3 on drift, 2 when not for this class
_box_os_drift_one() {
  local src rnd err rc=0
  src="$(box_os_dir)/$1"
  if err="$(box_os_off "$src")"; [[ -n "$err" ]] && box_os_targets_class "$src" "$2"; then echo "n/a file $1 (no $err on this box)"; return 0; fi
  rnd="$(mktemp)" || return 1
  if ! err="$(box_os_render "$src" "$rnd" 2>&1)"; then
    # a token is unset: say which, only when the file is for this class
    if box_os_targets_class "$src" "$2"; then
      for err in ${err#unset token(s):}; do echo "missing token $err ($1)"; done; rc=3
    else rc=2; fi
    rm -f "$rnd"; return "$rc"
  fi
  if ! box_os_targets_class "$rnd" "$2"; then rm -f "$rnd"; return 2; fi
  case "$(box_os_meta "$rnd" kind | tail -n1)" in
    modes) _box_os_drift_modes "$1" "$src" "$rnd" "$2" || rc=3 ;;
    groups) _box_os_drift_groups "$1" "$src" "$rnd" "$2" || rc=3 ;;
    fstab) _box_os_drift_fstab "$1" "$rnd" || rc=3 ;;
    *) _box_os_drift_file "$1" "$rnd" || rc=3 ;;
  esac
  rm -f "$rnd"; return "$rc"
}

do_box_os_drift() {
  local class n rc=0 one
  class="$(box_os_class)"
  [[ -n "$class" ]] || { echo "ERROR: BOX_CLASS must be set (env or ${SPOOL_BOX_ENV:-/var/spool-hub/box.env})" >&2; return 1; }
  [[ -d "$(box_os_dir)" ]] || { echo "ERROR: no baseline dir $(box_os_dir)" >&2; return 1; }
  while IFS= read -r n; do
    _box_os_drift_one "$n" "$class"; one=$?
    case "$one" in 0 | 2) ;; 3) [[ "$rc" == 1 ]] || rc=3 ;; *) rc=1 ;; esac
  done < <(box_os_files)
  return "$rc"
}
