#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description SPL-7323 (spec 071, the owner's H1): install the box OS
# @description baseline of cnf/box-os/ on this box. A DRY RUN by default: per
# @description baseline file of this box's class it prints OK, or DRIFT /
# @description MISSING with the diff between the box and the baseline and the
# @description exact commands it would run. DRY_RUN=0 needs BOX_OS_FILES and
# @description writes ONLY the files named there (one owner GO per file): it
# @description refuses (exit 3, nothing written) when a named file does not
# @description target this box's class, needs a package the box lacks, has an
# @description unset ${BOX_OS_*} token or fails its check. Each write backs the
# @description old file up under <root>/var/lib/csi-spl/box-os/backup/<ts>/ and
# @description appends one journal line. Idempotent: a second run prints OK.
# @description Two kinds edit a shared file (SPL-7329, H4): `groups` adds
# @description members to /etc/group (usermod -aG), `fstab` sets one line per
# @description mount point in /etc/fstab and remounts live. Groups files run
# @description first and fstab files last, whatever the order named; an fstab
# @description file with @box-os-requires-group is refused while a required
# @description member lacks that group or a forbidden user is in it.
# @description File format and the bare-box sequence: csi-spl-doc/doc/md/box-os-baseline.md.
# @param BOX_CLASS (optional) - pc or satellite; default BOX_CLASS in $SPOOL_BOX_ENV
# @param BOX_OS_FILES (optional) - comma list of baseline file names; default
# @param        all (dry run); needed with DRY_RUN=0
# @param DRY_RUN (optional) - 1 (default) prints only; 0 writes (as root)
# @param BOX_OS_ROOT (optional) - a fake root dir for tests, default none (/);
# @param        under it owners are neither set nor checked, after-commands not run,
# @param        group members are written into <root>/etc/group (no usermod)
# @param BOX_OS_DIR (optional) - default $PROJ_PATH/cnf/box-os
# @param AGENT_ID (optional) - recorded in the journal line
# @example BOX_CLASS=pc ./run -a do_box_os_apply
# @example sudo BOX_CLASS=pc BOX_OS_FILES=sysctl-hardening.conf DRY_RUN=0 ./run -a do_box_os_apply
#------------------------------------------------------------------------------
# shellcheck source=../../../lib/bash/funcs/box-os.func.sh
. "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && cd ../../.. && pwd)/lib/bash/funcs/box-os.func.sh"

# _box_os_apply_cmds <rendered> <target>: the install + after commands, one a line
_box_os_apply_cmds() {
  local mode own after
  mode="$(box_os_meta "$1" mode | tail -n1)"; own="$(box_os_meta "$1" owner | tail -n1)"
  if [[ -n "$own" ]] && box_os_check_owner; then
    printf 'install -D -m %s -o %s -g %s <rendered baseline> %s\n' "${mode:-0644}" "${own%%:*}" "${own#*:}" "$2"
  else
    printf 'install -D -m %s <rendered baseline> %s\n' "${mode:-0644}" "$2"
  fi
  while IFS= read -r after; do [[ -n "$after" ]] && printf '%s\n' "$after"; done < <(box_os_meta "$1" after)
  return 0
}

# _box_os_apply_state <rendered> <dest>: OK, DRIFT or MISSING
_box_os_apply_state() {
  local mode own st
  [[ -e "$2" ]] || { echo MISSING; return 0; }
  cmp -s "$1" "$2" || { echo DRIFT; return 0; }
  mode="$(box_os_meta "$1" mode | tail -n1)"; own="$(box_os_meta "$1" owner | tail -n1)"
  st="$(box_os_stat "$2")"
  box_os_mode_eq "${mode:-0644}" "${st%% *}" || { echo DRIFT; return 0; }
  if [[ -n "$own" ]] && box_os_check_owner && ! box_os_owner_ok "$own" "${st#* }"; then echo DRIFT; return 0; fi
  echo OK
}

# _box_os_apply_check <rendered> <target>: run the file's @box-os-check on the
# rendered copy (its target path replaced); rc 0 when it passes or has none
_box_os_apply_check() {
  local c out
  c="$(box_os_meta "$1" check | tail -n1)"
  [[ -n "$c" ]] || return 0
  c="${c//"$2"/"$1"}"
  if out="$(bash -c "$c" 2>&1)"; then echo "  check ok: ${c//"$1"/<rendered>}"; return 0; fi
  echo "  check FAILED: ${c//"$1"/<rendered>}"; sed 's/^/    /' <<<"$out" | tail -n 5
  return 3
}

# _box_os_apply_gate <name> <rendered> <class>: rc 3 (with the reason) when the
# file may not be written on this box, rc 2 when it does not apply here (n/a)
_box_os_apply_gate() {
  local p
  if ! box_os_targets_class "$2" "$3"; then
    echo "  REFUSED: $1 targets [$(box_os_meta "$2" classes | tr '\n' ' ')] not $3"; return 3
  fi
  p="$(box_os_meta "$2" if-pkg | tail -n1)"
  if [[ -n "$p" ]] && ! box_os_pkg_ok "$p"; then echo "  n/a: package $p is not installed"; return 2; fi
  for p in $(box_os_meta "$2" requires-pkg); do
    box_os_pkg_ok "$p" && continue
    echo "  REFUSED: needs package $p first: cd csi-spl-iac && BOX_PKG=$p BOX_PKG_REASON='box OS baseline' ./run -a do_box_pkg_install"
    return 3
  done
  return 0
}

# _box_os_apply_write <name> <rendered> <target> <dest>: back up, install, run
# the after-commands (real root only), append the journal line
_box_os_apply_write() {
  local root="${BOX_OS_ROOT:-}" ts bak mode own after jr
  ts="$(date -u +%Y%m%dT%H%M%SZ)"
  bak="$root/var/lib/csi-spl/box-os/backup/$ts"
  if [[ -e "$4" ]]; then mkdir -p "$bak$(dirname "$3")" && cp -p "$4" "$bak$3" || return 1; fi
  mode="$(box_os_meta "$2" mode | tail -n1)"; own="$(box_os_meta "$2" owner | tail -n1)"
  if [[ -n "$own" ]] && box_os_check_owner; then
    install -D -m "${mode:-0644}" -o "${own%%:*}" -g "${own#*:}" "$2" "$4" || return 1
  else
    install -D -m "${mode:-0644}" "$2" "$4" || return 1
  fi
  while IFS= read -r after; do
    [[ -n "$after" ]] || continue
    if [[ -n "$root" ]]; then echo "  after skipped (fake root): $after"; continue; fi
    bash -c "$after" || { echo "  after FAILED: $after"; return 1; }
  done < <(box_os_meta "$2" after)
  jr="$root/var/lib/csi-spl/box-os/journal.tsv"
  mkdir -p "${jr%/*}" && printf '%s\t%s\t%s\t%s\t%s\n' "$ts" "${AGENT_ID:-${USER:-?}}" "$1" "$3" \
    "$(sha256sum "$2" | cut -d' ' -f1)" >>"$jr"
  echo "  applied: $3 (backup: ${bak#"$root"} when it existed)"
}

# _box_os_apply_file <name> <class> <dry>: one file-kind baseline file; dry 1
# prints, 0 writes, pre refuses like 0 and writes nothing (the preflight)
_box_os_apply_file() {
  local src rnd target dest st p rc=0
  src="$(box_os_dir)/$1"; rnd="$(mktemp)" || return 1
  if ! box_os_render "$src" "$rnd" 2>"$rnd.err"; then
    echo "== $1: REFUSED $(cat "$rnd.err")"; rm -f "$rnd" "$rnd.err"; return 3
  fi
  rm -f "$rnd.err"
  target="$(box_os_meta "$rnd" target | tail -n1)"; dest="${BOX_OS_ROOT:-}$target"
  if ! box_os_targets_class "$rnd" "$2"; then
    if [[ "$3" == 1 ]]; then echo "== $1: skip (not for class $2)"; rm -f "$rnd"; return 0; fi
    echo "== $1:"; _box_os_apply_gate "$1" "$rnd" "$2"; rm -f "$rnd"; return 3
  fi
  p="$(box_os_meta "$rnd" if-pkg | tail -n1)"
  if [[ -n "$p" ]] && ! box_os_pkg_ok "$p"; then
    echo "== $1 -> $target: n/a (package $p is not installed)"; rm -f "$rnd"; return 0
  fi
  st="$(_box_os_apply_state "$rnd" "$dest")"
  echo "== $1 -> $target: $st"
  _box_os_apply_gate "$1" "$rnd" "$2"; rc=$?
  if [[ "$st" == OK ]]; then rm -f "$rnd"; return "$rc"; fi
  diff -u --label "box:$target" --label "baseline:$1" "$([[ -e "$dest" ]] && echo "$dest" || echo /dev/null)" "$rnd" | sed 's/^/  /'
  _box_os_apply_check "$rnd" "$target" || rc=3
  if [[ "$3" != 0 || "$rc" != 0 ]]; then
    _box_os_apply_cmds "$rnd" "$target" | sed 's/^/  would run: /'
  else
    _box_os_apply_write "$1" "$rnd" "$target" "$dest" || rc=1
  fi
  rm -f "$rnd"; return "$rc"
}

# _box_os_apply_modes <name> <class> <dry>: one modes-kind baseline file
_box_os_apply_modes() {
  local rnd path mode own st cmds c rc=0
  rnd="$(mktemp)" || return 1
  if ! box_os_render "$(box_os_dir)/$1" "$rnd" 2>"$rnd.err"; then
    echo "== $1: REFUSED $(cat "$rnd.err")"; rm -f "$rnd" "$rnd.err"; return 3
  fi
  rm -f "$rnd.err"
  if ! box_os_targets_class "$rnd" "$2"; then
    rm -f "$rnd"; [[ "$3" == 1 ]] || { echo "== $1: REFUSED not for class $2"; return 3; }
    echo "== $1: skip (not for class $2)"; return 0
  fi
  echo "== $1 (modes)"
  while IFS=$'\t' read -r path mode own; do
    st="$(box_os_stat "${BOX_OS_ROOT:-}$path")"
    if [[ -z "$st" ]]; then echo "  MISSING $path (its owner creates it; not this action)"; continue; fi
    cmds=()
    box_os_mode_eq "$mode" "${st%% *}" || cmds+=("chmod $mode $path")
    if box_os_check_owner && ! box_os_owner_ok "$own" "${st#* }"; then
      [[ "${own%%:*}" == - ]] || cmds+=("chown ${own%%:*} $path")
      [[ "${own#*:}" == - ]] || cmds+=("chgrp ${own#*:} $path")
    fi
    if [[ "${#cmds[@]}" == 0 ]]; then echo "  OK $path $mode"; continue; fi
    echo "  DRIFT $path have=${st} want=$mode ${own}"
    for c in "${cmds[@]}"; do
      if [[ "$3" != 0 ]]; then echo "  would run: $c"; continue; fi
      read -r -a argv <<<"$c"
      "${argv[0]}" "${argv[1]}" "${BOX_OS_ROOT:-}${argv[2]}" || rc=1
    done
    if [[ "$3" == 0 && "$rc" == 0 ]]; then echo "  applied: $path"; fi
  done < <(box_os_modes_rows "$rnd" "$2")
  rm -f "$rnd"; return "$rc"
}

# _box_os_apply_one <name> <class> <dry>
_box_os_apply_one() {
  local kind
  [[ -f "$(box_os_dir)/$1" ]] || { echo "== $1: REFUSED no such baseline file in $(box_os_dir)"; return 3; }
  kind="$(box_os_meta "$(box_os_dir)/$1" kind | tail -n1)"
  case "$kind" in
    modes) _box_os_apply_modes "$@" ;;
    groups) _box_os_apply_groups "$@" ;;
    fstab) _box_os_apply_fstab "$@" ;;
    *) _box_os_apply_file "$@" ;;
  esac
}

# _box_os_apply_order <name...>: the names, groups kind first, fstab kind last
# (H4: the members join the group before /proc hides the other users)
_box_os_apply_order() {
  local k n kind
  for k in groups other fstab; do
    for n in "$@"; do
      kind="$(box_os_meta "$(box_os_dir)/$n" kind 2>/dev/null | tail -n1)"
      [[ "$kind" == groups || "$kind" == fstab ]] || kind=other
      [[ "$kind" == "$k" ]] && printf '%s\n' "$n"
    done
  done
  return 0
}

# _box_os_apply_preflight <class> <name...>: rc 3 when any named file may not
# be written here; prints nothing on success (the real pass prints)
_box_os_apply_preflight() {
  local class="$1" n out rc=0
  shift
  for n in "$@"; do
    out="$(_box_os_apply_one "$n" "$class" pre 2>&1)" || {
      grep -E 'REFUSED|FAILED' <<<"$out"; rc=3
    }
  done
  return "$rc"
}

do_box_os_apply() {
  local class dry="${DRY_RUN:-1}" names=() n rc=0 one
  class="$(box_os_class)"
  [[ -n "$class" ]] || { echo "ERROR: BOX_CLASS must be set (env or ${SPOOL_BOX_ENV:-/var/spool-hub/box.env})" >&2; return 1; }
  [[ -d "$(box_os_dir)" ]] || { echo "ERROR: no baseline dir $(box_os_dir)" >&2; return 1; }
  if [[ -n "${BOX_OS_FILES:-}" ]]; then IFS=',' read -r -a names <<<"$BOX_OS_FILES"
  else mapfile -t names < <(box_os_files); fi
  mapfile -t names < <(_box_os_apply_order "${names[@]}")
  _BOX_OS_RUN_GROUPS=0
  for n in "${names[@]}"; do
    [[ "$(box_os_meta "$(box_os_dir)/$n" kind 2>/dev/null | tail -n1)" == groups ]] && _BOX_OS_RUN_GROUPS=1
  done
  if [[ "$dry" == 0 ]]; then
    [[ -n "${BOX_OS_FILES:-}" ]] || { echo "REFUSED: DRY_RUN=0 needs BOX_OS_FILES=<file,...> (one owner GO per file)" >&2; return 3; }
    if [[ -z "${BOX_OS_ROOT:-}" && "$(id -u)" != 0 ]]; then
      echo "ERROR: DRY_RUN=0 writes /etc: run it as root (sudo ... DRY_RUN=0 ./run -a do_box_os_apply)" >&2; return 1
    fi
    _box_os_apply_preflight "$class" "${names[@]}" || { echo "REFUSED: nothing written" >&2; return 3; }
  fi
  echo "box OS baseline, class $class, $([[ "$dry" == 0 ]] && echo APPLY || echo 'DRY RUN (DRY_RUN=0 BOX_OS_FILES=... writes)')"
  for n in "${names[@]}"; do
    _box_os_apply_one "$n" "$class" "$dry"; one=$?
    [[ "$one" == 0 ]] || { [[ "$rc" == 1 ]] || rc="$one"; }
  done
  [[ "$dry" == 0 ]] && return "$rc"
  [[ "$rc" == 1 ]] && return 1
  return 0
}

# _box_os_apply_journal <name> <target> <rendered> <ts>: back <target> up under
# the run's backup dir and append the journal line (shared-file kinds)
_box_os_apply_journal() {
  local root="${BOX_OS_ROOT:-}" jr
  jr="$root/var/lib/csi-spl/box-os/journal.tsv"
  mkdir -p "${jr%/*}" && printf '%s\t%s\t%s\t%s\t%s\n' "$4" "${AGENT_ID:-${USER:-?}}" "$1" "$2" \
    "$(sha256sum "$3" | cut -d' ' -f1)" >>"$jr"
}

# _box_os_apply_backup <target> <ts>: copy <root><target> into the backup dir
_box_os_apply_backup() {
  local root="${BOX_OS_ROOT:-}" bak
  bak="$root/var/lib/csi-spl/box-os/backup/$2"
  [[ -e "$root$1" ]] || return 0
  mkdir -p "$bak$(dirname "$1")" && cp -p "$root$1" "$bak$1"
}

# _box_os_apply_afters <rendered>: run the after-commands (real root only)
_box_os_apply_afters() {
  local after
  while IFS= read -r after; do
    [[ -n "$after" ]] || continue
    if [[ -n "${BOX_OS_ROOT:-}" ]]; then echo "  after skipped (fake root): $after"; continue; fi
    bash -c "$after" || { echo "  after FAILED: $after"; return 1; }
  done < <(box_os_meta "$1" after)
  return 0
}

# _box_os_apply_render <name> <out>: render the baseline file; prints the
# refusal and rc 3 when a token is unset
_box_os_apply_render() {
  local err
  if ! err="$(box_os_render "$(box_os_dir)/$1" "$2" 2>&1)"; then echo "== $1: REFUSED $err"; return 3; fi
}

# _box_os_apply_groups_check <raw rows> <rendered> <class>: print one line per
# row and the forbidden count; sets _BOX_OS_ADD to the rows to add ("g<TAB>m
# <TAB>raw"); rc 3 on a refusal
_box_os_apply_groups_check() {
  local raw=() g m need st i=0 rc=0 cnt seen=" "
  _BOX_OS_ADD=()
  mapfile -t raw < <(box_os_groups_rows "$1" "$3" | cut -f2)
  while IFS=$'\t' read -r g m need; do
    if [[ "$seen" != *" $g "* ]]; then
      seen+="$g "
      [[ -n "$(box_os_gid "$g")" ]] || { echo "  REFUSED group $g does not exist on this box"; rc=3; }
      cnt="$(box_os_forbidden_count "$2" "$g")"
      [[ "$cnt" == 0 ]] || { echo "  REFUSED group $g forbidden members: $cnt (a workspace or CI runner user, or an unresolved cnf prefix; remove by hand)"; rc=3; }
    fi
    st="$(box_os_row_state "$m" "$g" "$need")"
    case "$st" in
      ok) echo "  OK $g member ${raw[i]}" ;;
      n/a) echo "  n/a $g member ${raw[i]} (no such user)" ;;
      nouser) echo "  REFUSED $g member ${raw[i]}: no such user"; rc=3 ;;
      *) echo "  MISSING $g member ${raw[i]}"; _BOX_OS_ADD+=("$g"$'\t'"$m"$'\t'"${raw[i]}") ;;
    esac
    i=$((i + 1))
  done < <(box_os_groups_rows "$2" "$3")
  return "$rc"
}

# _box_os_apply_groups <name> <class> <dry>: one groups-kind baseline file
_box_os_apply_groups() {
  local rnd row g m r rc=0 ts
  rnd="$(mktemp)" || return 1
  _box_os_apply_render "$1" "$rnd" || { rm -f "$rnd"; return 3; }
  if ! box_os_targets_class "$rnd" "$2"; then
    rm -f "$rnd"; [[ "$3" == 1 ]] || { echo "== $1: REFUSED not for class $2"; return 3; }
    echo "== $1: skip (not for class $2)"; return 0
  fi
  echo "== $1 (groups)"
  _box_os_apply_groups_check "$(box_os_dir)/$1" "$rnd" "$2" || rc=3
  if [[ "${#_BOX_OS_ADD[@]}" == 0 ]]; then rm -f "$rnd"; return "$rc"; fi
  if [[ "$3" != 0 || "$rc" != 0 ]]; then
    for row in "${_BOX_OS_ADD[@]}"; do IFS=$'\t' read -r g m r <<<"$row"; echo "  would run: usermod -aG $g $r"; done
    box_os_meta "$rnd" after | sed 's/^/  would run: /'
    rm -f "$rnd"; return "$rc"
  fi
  ts="$(date -u +%Y%m%dT%H%M%SZ)"
  _box_os_apply_backup /etc/group "$ts" || { rm -f "$rnd"; return 1; }
  for row in "${_BOX_OS_ADD[@]}"; do
    IFS=$'\t' read -r g m r <<<"$row"
    box_os_group_add "$m" "$g" || { echo "  FAILED: usermod -aG $g $r"; rm -f "$rnd"; return 1; }
    echo "  applied: $r joined $g"
  done
  _box_os_apply_journal "$1" /etc/group "$rnd" "$ts"
  _box_os_apply_afters "$rnd" || rc=1
  rm -f "$rnd"; return "$rc"
}

# _box_os_apply_fstab_line <line> <dry> <name> <rendered>: one fstab line:
# box line + live options; dry 0 writes the line. Sets _BOX_OS_LIVE=1 when
# the live mount lacks an option; rc 3 when something differs and dry != 0
_box_os_apply_fstab_line() {
  local mp type opts have live miss ts
  read -r _ mp type opts _ <<<"$1"
  have="$(box_os_fstab_have "$mp")"
  live="$(box_os_live_opts "$mp" "$type")"; miss="$(box_os_live_missing "$opts" "$live")"
  [[ -z "$miss" ]] || _BOX_OS_LIVE=1
  if [[ "$have" == "$1" ]]; then echo "  fstab $mp: OK"
  else
    echo "  fstab $mp: $([[ -n "$have" ]] && echo DRIFT || echo MISSING)"
    [[ -z "$have" ]] || echo "  - box:      $have"
    echo "  + baseline: $1"
  fi
  if [[ -z "$miss" ]]; then echo "  live $mp: OK ($live)"; else echo "  live $mp: DRIFT lacks $miss (have ${live:-not mounted})"; fi
  [[ "$have" == "$1" ]] && return 0
  if [[ "$2" != 0 ]]; then echo "  would run: set the $mp line of /etc/fstab to the baseline line"; return 0; fi
  ts="$(date -u +%Y%m%dT%H%M%SZ)"
  _box_os_apply_backup /etc/fstab "$ts" && box_os_fstab_set "$1" "$mp" || return 1
  _box_os_apply_journal "$3" /etc/fstab "$4" "$ts"
  echo "  applied: /etc/fstab $mp line"; _BOX_OS_LIVE=1
}

# _box_os_apply_fstab <name> <class> <dry>: one fstab-kind baseline file; the
# group gate first (members pending while a groups file runs in the same apply)
_box_os_apply_fstab() {
  local rnd g line rc=0 pend=0
  rnd="$(mktemp)" || return 1
  _box_os_apply_render "$1" "$rnd" || { rm -f "$rnd"; return 3; }
  if ! box_os_targets_class "$rnd" "$2"; then
    rm -f "$rnd"; [[ "$3" == 1 ]] || { echo "== $1: REFUSED not for class $2"; return 3; }
    echo "== $1: skip (not for class $2)"; return 0
  fi
  echo "== $1 (fstab)"
  [[ "$3" != 0 && "${_BOX_OS_RUN_GROUPS:-0}" == 1 ]] && pend=1
  for g in $(box_os_meta "$rnd" requires-group); do
    box_os_group_gate "$g" "$2" "$pend" | sed 's/^/  REFUSED /'
    [[ "${PIPESTATUS[0]}" == 0 ]] || rc=3
  done
  _BOX_OS_LIVE=0
  while IFS= read -r line; do
    _box_os_apply_fstab_line "$line" "$([[ "$rc" == 0 ]] && echo "$3" || echo 1)" "$1" "$rnd" || { rm -f "$rnd"; return 1; }
  done < <(box_os_fstab_lines "$rnd")
  if [[ "$_BOX_OS_LIVE" == 1 ]]; then
    if [[ "$3" != 0 || "$rc" != 0 ]]; then box_os_meta "$rnd" after | sed 's/^/  would run: /'
    else _box_os_apply_afters "$rnd" || rc=1; fi
  fi
  rm -f "$rnd"; return "$rc"
}
