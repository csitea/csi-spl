#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Shared helpers of do_box_os_apply and do_box_os_drift (SPL-7323,
# @description spec 071, the owner's H1): read a baseline file of
# @description cnf/box-os/, its `@box-os-<key> <value>` header lines (comment
# @description prefix `#` or `//`), the box class, and the `${BOX_OS_*}` tokens
# @description that keep users, homes and box names out of git (env first,
# @description then the box config $SPOOL_BOX_ENV). `${GID:<group>}` is the
# @description group's number on this box (<root>/etc/group), read at render
# @description time. The groups and fstab kinds: box-os-kinds.func.sh.
# @example source lib/bash/funcs/box-os.func.sh; box_os_class
#------------------------------------------------------------------------------

# box_os_class: BOX_CLASS, else the BOX_CLASS line of the box config
box_os_class() {
  local v="${BOX_CLASS:-}"
  [[ -n "$v" ]] || v="$(box_os_box_env BOX_CLASS)"
  printf '%s' "$v"
}

# box_os_box_env <NAME>: the value of NAME= in $SPOOL_BOX_ENV, quotes stripped
box_os_box_env() {
  local f="${SPOOL_BOX_ENV:-/var/spool-hub/box.env}" k val out=""
  [[ -r "$f" ]] || return 0
  while IFS='=' read -r k val || [[ -n "$k" ]]; do
    [[ "$k" == "$1" ]] || continue
    val="${val%$'\r'}"; val="${val#\"}"; val="${val%\"}"; val="${val#\'}"; val="${val%\'}"
    out="$val"
  done <"$f"
  printf '%s' "$out"
}

# box_os_dir: the baseline dir
box_os_dir() {
  printf '%s' "${BOX_OS_DIR:-${PROJ_PATH:-.}/cnf/box-os}"
}

# box_os_files: the baseline file names, sorted (README.md is not one)
box_os_files() {
  local d f
  d="$(box_os_dir)"
  for f in "$d"/*; do
    [[ -f "$f" && "${f##*/}" != README.md ]] && printf '%s\n' "${f##*/}"
  done
  return 0
}

# box_os_render <src> <out>: copy src to out with every ${BOX_OS_<NAME>} token
# replaced by its value and every ${GID:<group>} by the group's number; rc 4
# and the token names on stderr when one is unset or the group does not exist
box_os_render() {
  local text tok name val miss=""
  text="$(cat "$1"; printf x)" || return 1
  text="${text%x}"
  while read -r tok; do
    [[ -n "$tok" ]] || continue
    name="${tok#\$\{}"; name="${name%\}}"
    val="${!name:-}"
    [[ -n "$val" ]] || val="$(box_os_box_env "$name")"
    if [[ -z "$val" ]]; then miss+=" $name"; continue; fi
    text="${text//"$tok"/"$val"}"
  done < <(grep -o '\${BOX_OS_[A-Z0-9_]*}' "$1" | sort -u)
  while read -r tok; do
    [[ -n "$tok" ]] || continue
    name="${tok#\$\{}"; name="${name%\}}"
    val="$(box_os_gid "${name#GID:}")"
    if [[ -z "$val" ]]; then miss+=" $name"; continue; fi
    text="${text//"$tok"/"$val"}"
  done < <(grep -o '\${GID:[a-z0-9_-]*}' "$1" | sort -u)
  if [[ -n "$miss" ]]; then echo "unset token(s):$miss" >&2; return 4; fi
  printf '%s' "$text" >"$2"
}

# box_os_meta <rendered file> <key>: every value of `@box-os-<key>`, one a line
box_os_meta() {
  sed -n -E "s,^[[:space:]]*(#|//)[[:space:]]*@box-os-$2[[:space:]]+(.*[^[:space:]])[[:space:]]*\$,\\2,p" "$1"
}

# box_os_targets_class <rendered file> <class>: rc 0 when the file names class
box_os_targets_class() {
  local c
  for c in $(box_os_meta "$1" classes); do [[ "$c" == "$2" ]] && return 0; done
  return 1
}

# box_os_pkg_ok <pkg>: rc 0 when dpkg-query says the package is installed
box_os_pkg_ok() {
  local s
  # shellcheck disable=SC2016  # a dpkg-query field, not a shell variable
  s="$(dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null)" || return 1
  [[ "$s" == ii* ]]
}

# box_os_na <rendered file>: why the file does not apply on this box (an
# @box-os-if-pkg not installed, an @box-os-if-path absent); empty when it does
box_os_na() {
  local v
  for v in $(box_os_meta "$1" if-pkg); do box_os_pkg_ok "$v" || { echo "$v not installed"; return 0; }; done
  for v in $(box_os_meta "$1" if-path); do [[ -e "${BOX_OS_ROOT:-}$v" ]] || { echo "no $v on this box"; return 0; }; done
}

# box_os_off <src>: the @box-os-if-box-env name this box does not set (env, else box
# config), empty when on. Read before the render: such a box needs no token of it
box_os_off() {
  local v
  for v in $(box_os_meta "$1" if-box-env); do [[ -n "${!v:-}" || -n "$(box_os_box_env "$v")" ]] || { echo "$v"; return 0; }; done
}

# box_os_stat <path>: "<octal mode> <user>:<group>" of path, empty if absent
box_os_stat() {
  [[ -e "$1" ]] || return 0
  stat -c '%a %U:%G' "$1"
}

# box_os_mode_eq <want> <have>: octal modes equal, leading zeros ignored
box_os_mode_eq() {
  [[ "$((8#$1))" == "$((8#$2))" ]]
}

# box_os_modes_rows <rendered tsv> <class>: `path<TAB>mode<TAB>owner` rows of
# the class (column 1 is a comma list of classes)
box_os_modes_rows() {
  awk -F '\t' -v c="$2" '
    /^[[:space:]]*#/ || NF < 4 { next }
    { n = split($1, cl, ","); for (i = 1; i <= n; i++) if (cl[i] == c) print $2 "\t" $3 "\t" $4 }' "$1"
}

# box_os_owner_ok <want user:group, "-" = any part> <have user:group>
box_os_owner_ok() {
  local wu="${1%%:*}" wg="${1#*:}" hu="${2%%:*}" hg="${2#*:}"
  [[ "$1" == - ]] && return 0
  [[ "$wu" == - || "$wu" == "$hu" ]] && [[ "$wg" == - || "$wg" == "$hg" ]]
}

# shellcheck source=./box-os-kinds.func.sh
. "$(dirname "${BASH_SOURCE[0]}")/box-os-kinds.func.sh"

# box_os_check_owner: rc 0 when owners are compared (the real root only; a
# fake BOX_OS_ROOT of a test is owned by whoever runs it)
box_os_check_owner() {
  [[ -z "${BOX_OS_ROOT:-}" ]]
}
