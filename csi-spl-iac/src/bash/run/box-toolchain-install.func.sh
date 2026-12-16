#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Spec 142 section 5.7 (SPL-8002): the box toolchain floor. Puts
# @description the pinned Node, jq and gawk of cnf env.box.toolchain on a box
# @description whose own are below the floor (a Debian 12 box: Node 20.18,
# @description jq 1.6, mawk only), recorded in the box-pkg journal. Commands:
# @description   check   print `OK|BELOW|MISSING <tool> <have> floor <floor>`
# @description           per tool (the one PATH resolves); exit 3 when any is
# @description           below its floor. Read-only, any user.
# @description   install (default) the tools below their floor only (idempotent:
# @description           a box at the floor is a no-op). node and jq: the release
# @description           file of the cnf url, checked against its cnf sha256
# @description           (exit 7 on a mismatch, nothing installed), unpacked to
# @description           TOOLCHAIN_PREFIX/<tool>-<version> and linked from
# @description           TOOLCHAIN_BIN_DIR; the links it replaces are saved first.
# @description           gawk: apt, through do_box_pkg_install (its simulate,
# @description           flag, journal and verify). DRY_RUN=1 (default) prints
# @description           the plan, the pins and the re-run line; nothing written.
# @description   undo    restore the bin links and files saved by one install
# @description           (TOOLCHAIN_UNDO_DIR), remove each <tool>-<version> dir
# @description           and gawk if that install added them. DRY_RUN=1
# @description           (default) prints what it restores.
# @description Exit: 0 done, 1 refused, 3 below the floor (check), 4 an install
# @description step failed, 5 still below the floor after it, 6 the hub health
# @description probe is red (do_box_pkg_install, gawk), 7 sha256 mismatch.
# @param TOOLCHAIN_CMD (optional) - check, install (default) or undo
# @param TOOLCHAIN_TOOLS (optional) - default "node jq gawk"
# @param AGENT_ID (optional) - who, journaled; needed with DRY_RUN=0
# @param TOOLCHAIN_REASON (optional) - journaled, default the floor's reason
# @param BOX_PKG_ISSUE (optional) - SPL-n, journaled
# @param DRY_RUN (optional) - 1 (default) plan only; 0 install or undo
# @param TOOLCHAIN_UNDO_DIR (optional) - the backup dir an install printed; needed for undo
# @param TOOLCHAIN_CNF (optional) - default csi-spl-cnf/csi-spl/all.env.yaml
# @param TOOLCHAIN_PREFIX (optional) - default /usr/local/lib/csi-spl-toolchain
# @param TOOLCHAIN_BIN_DIR (optional) - default /usr/local/bin
# @param TOOLCHAIN_ARCH (optional) - default `uname -m`
# @param BOX_PKG_JOURNAL (optional) - default /var/lib/csi-spl/box-pkg/journal.tsv
# @param BOX_PKG_BACKUP_DIR (optional) - default /var/backups/box-pkg
# @example TOOLCHAIN_CMD=check ./run -a do_box_toolchain_install
# @example AGENT_ID=c-1 ./run -a do_box_toolchain_install
#------------------------------------------------------------------------------

# the recorded install (journal, sudo, apt) this action reuses, never copies
# shellcheck disable=SC1091  # the sibling row B4 file
declare -F _bpi_journal >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/box-pkg-install.func.sh"

# _btc_cnf <yq path below env.box.toolchain>: one value, "" when absent
_btc_cnf() {
  local cnf="${TOOLCHAIN_CNF:-}" top
  if [[ -z "$cnf" ]]; then
    top="$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel 2>/dev/null)" || return 0
    cnf="$top/csi-spl-cnf/csi-spl/all.env.yaml"
  fi
  [[ -r "$cnf" ]] || return 0
  yq -r ".env.box.toolchain$1 // \"\"" "$cnf" 2>/dev/null
}

# _btc_have <tool> [bin]: the version the tool reports, "" when absent
_btc_have() {
  local b="${2:-$1}" out
  case "$1" in
    node) out="$("$b" --version 2>/dev/null)" ;;
    jq) out="$("$b" --version 2>/dev/null)" ;;
    gawk) out="$("$b" --version 2>/dev/null)"; out="${out%%$'\n'*}" ;;
    *) return 0 ;;
  esac
  [[ "$out" =~ ([0-9]+\.[0-9]+(\.[0-9]+)?) ]] || return 0
  printf '%s\n' "${BASH_REMATCH[1]}"
}

# _btc_ge <a> <b>: version a >= version b
_btc_ge() {
  [[ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | sed -n 1p)" == "$2" ]]
}

# _btc_state <tool>: OK, BELOW or MISSING, with have and floor
_btc_state() {
  local floor have
  floor="$(_btc_cnf ".$1.floor")"
  [[ -n "$floor" ]] || { echo "UNKNOWN $1 - floor (no cnf env.box.toolchain.$1.floor)"; return; }
  have="$(_btc_have "$1")"
  if [[ -z "$have" ]]; then echo "MISSING $1 - floor $floor"
  elif _btc_ge "$have" "$floor"; then echo "OK $1 $have floor $floor"
  else echo "BELOW $1 $have floor $floor"; fi
}

# _btc_check: one state line per tool; rc 3 when any is not OK
_btc_check() {
  local t line rc=0
  for t in ${TOOLCHAIN_TOOLS:-node jq gawk}; do
    line="$(_btc_state "$t")"
    echo "$line"
    [[ "$line" == OK* ]] || rc=3
  done
  [[ "$(command -v awk)" != "" ]] && echo "INFO awk is $(readlink -f "$(command -v awk)")"
  return "$rc"
}

# _btc_links <tool>: the bin names a tool puts in TOOLCHAIN_BIN_DIR
_btc_links() {
  case "$1" in
    node) echo "node npm npx corepack" ;;
    jq) echo "jq" ;;
  esac
}

# _btc_pin <tool>: "version url sha256 home" of this arch, rc 1 if a part is missing
_btc_pin() {
  local t="$1" arch="${TOOLCHAIN_ARCH:-$(uname -m)}" v a url sum
  v="$(_btc_cnf ".$t.version")"
  a="$(_btc_cnf ".$t.assets.\"$arch\".arch")"
  sum="$(_btc_cnf ".$t.assets.\"$arch\".sha256")"
  url="$(_btc_cnf ".$t.url")"
  url="${url//\{version\}/$v}"
  url="${url//\{arch\}/$a}"
  [[ -n "$v" && -n "$a" && -n "$sum" && -n "$url" ]] ||
    { echo "ERROR: cnf env.box.toolchain.$t has no version, url or $arch asset" >&2; return 1; }
  printf '%s %s %s %s\n' "$v" "$url" "$sum" "${TOOLCHAIN_PREFIX:-/usr/local/lib/csi-spl-toolchain}/$t-$v"
}

# _btc_fetch <url> <sum> <file>: download and check; rc 4 failed, 7 mismatch
_btc_fetch() {
  local got
  curl -fsSL --retry 3 -m 300 -o "$3" "$1" || { echo "ERROR: download of $1 failed" >&2; return 4; }
  got="$(sha256sum "$3" | cut -d ' ' -f 1)"
  [[ "$got" == "$2" ]] || { echo "ERROR: sha256 of $1 is $got, cnf pins $2; nothing installed" >&2; return 7; }
}

# _btc_save <tool> <backup dir> <home>: record each bin link the install
# replaces (prev.tsv: name, kind link|file|absent, target), copy a plain file,
# and the home dir when the install creates it (kind home)
_btc_save() {
  local n p bin="${TOOLCHAIN_BIN_DIR:-/usr/local/bin}"
  _bpi_sudo mkdir -p "$2/files" || return 1
  {
    for n in $(_btc_links "$1"); do
      p="$bin/$n"
      if [[ -L "$p" ]]; then printf '%s\tlink\t%s\n' "$n" "$(readlink "$p")"
      elif [[ -e "$p" ]]; then _bpi_sudo cp -a "$p" "$2/files/$n" && printf '%s\tfile\t\n' "$n"
      else printf '%s\tabsent\t\n' "$n"; fi
    done
    [[ -e "$3" || -L "$3" ]] || printf '%s\thome\t%s\n' "$1" "$3"
  } | _bpi_sudo tee -a "$2/prev.tsv" >/dev/null
}

# _btc_place <tool> <file> <home>: unpack or copy into home, link the bins
_btc_place() {
  local n bin="${TOOLCHAIN_BIN_DIR:-/usr/local/bin}" src
  _bpi_sudo mkdir -p "$3/bin" "$bin" || return 4
  case "$1" in
    node) _bpi_sudo tar -xJf "$2" -C "$3" --strip-components=1 --no-same-owner || return 4 ;;
    jq) _bpi_sudo install -m 0755 "$2" "$3/bin/jq" || return 4 ;;
  esac
  for n in $(_btc_links "$1"); do
    src="$3/bin/$n"
    [[ -e "$src" ]] || { echo "ERROR: $src is not in the release file" >&2; return 4; }
    _bpi_sudo ln -sfn "$src" "$bin/$n" || return 4
  done
}

# _btc_journal <op> <tool> <version> <closure> <backup dir>: one box-pkg line
_btc_journal() {
  BOX_PKG="$2${3:+=$3}" BOX_PKG_REASON="${TOOLCHAIN_REASON:-the box toolchain floor (spec 142, SPL-8002)}" \
    _bpi_journal "$1" "$4" "" "$5"
}

# _btc_install_bin <tool> <backup dir>: steps for a tarball/binary tool
_btc_install_bin() {
  local t="$1" v url sum home tmp rc=0 have
  read -r v url sum home <<<"$(_btc_pin "$t")" || return 1
  [[ -n "$v" ]] || return 1
  tmp="$(mktemp -d)" || return 4
  _btc_fetch "$url" "$sum" "$tmp/$t.dl" || { rc=$?; rm -rf "$tmp"; return "$rc"; }
  _btc_save "$t" "$2" "$home" || { rm -rf "$tmp"; echo "ERROR: backup to $2 failed; nothing installed" >&2; return 4; }
  _btc_journal toolchain-install "$t" "$v" "$url sha256:$sum" "$2" ||
    { rm -rf "$tmp"; echo "ERROR: journal write failed; nothing installed" >&2; return 4; }
  _btc_place "$t" "$tmp/$t.dl" "$home" || rc=$?
  rm -rf "$tmp"
  have="$(_btc_have "$t" "${TOOLCHAIN_BIN_DIR:-/usr/local/bin}/$t")"
  if [[ "$rc" == 0 && "$have" == "$v" ]]; then
    _btc_journal toolchain-install-ok "$t" "$v" "$url sha256:$sum" "$2"
    echo "INSTALLED $t $v at $home"
    return 0
  fi
  _btc_journal "toolchain-install-fail-rc${rc}" "$t" "$v" "$url sha256:$sum" "$2"
  echo "ERROR: $t $v not in place (rc $rc, reports '${have:-nothing}')" >&2
  [[ "$rc" != 0 ]] && return "$rc"
  return 5
}

# _btc_install_gawk <backup dir>: apt, through the recorded install
_btc_install_gawk() {
  local had=0
  # shellcheck disable=SC2016  # a dpkg-query field, not a shell variable
  [[ "$(dpkg-query -W -f='${Status}' gawk 2>/dev/null)" == 'install ok installed' ]] && had=1
  if [[ "${DRY_RUN:-1}" == 0 ]]; then
    printf 'gawk\tapt\t%s\n' "$had" | _bpi_sudo tee -a "$1/prev.tsv" >/dev/null ||
      { echo "ERROR: backup to $1/prev.tsv failed; nothing installed" >&2; return 4; }
  fi
  AGENT_ID="${AGENT_ID:-dry-run}" BOX_PKG=gawk \
    BOX_PKG_REASON="${TOOLCHAIN_REASON:-the box toolchain floor (spec 142, SPL-8002): awk regex intervals}" \
    do_box_pkg_install
}

# _btc_rerun_line: the exact command that runs this request for real
_btc_rerun_line() {
  local l
  l="DRY_RUN=0 AGENT_ID=$(_bpi_q "${AGENT_ID:-<id>}")"
  [[ -z "${TOOLCHAIN_TOOLS:-}" ]] || l+=" TOOLCHAIN_TOOLS=$(_bpi_q "$TOOLCHAIN_TOOLS")"
  [[ -z "${BOX_PKG_ISSUE:-}" ]] || l+=" BOX_PKG_ISSUE=$(_bpi_q "$BOX_PKG_ISSUE")"
  printf '%s ./run -a do_box_toolchain_install\n' "$l"
}

# _btc_plan <tool>: the dry-run lines of one tool below its floor
_btc_plan() {
  local v url sum home n bin="${TOOLCHAIN_BIN_DIR:-/usr/local/bin}"
  if [[ "$1" == gawk ]]; then
    echo "would install gawk $(_btc_cnf '.gawk.version') or newer by apt (do_box_pkg_install, its dry run:)"
    _btc_install_gawk "" | sed -e '/^RE-RUN/,$d' -e 's/^/  /'
    return 0
  fi
  read -r v url sum home <<<"$(_btc_pin "$1")" || return 1
  [[ -n "$v" ]] || return 1
  echo "would install $1 $v: download $url, check sha256 $sum, unpack to $home"
  for n in $(_btc_links "$1"); do
    echo "  would link $bin/$n -> $home/bin/$n (was: $(readlink "$bin/$n" 2>/dev/null || { [[ -e "$bin/$n" ]] && echo file; } || echo absent))"
  done
}

# _btc_install: each tool below its floor, in TOOLCHAIN_TOOLS order
_btc_install() {
  local t line todo=() bak rc=0
  for t in ${TOOLCHAIN_TOOLS:-node jq gawk}; do
    line="$(_btc_state "$t")"
    echo "$line"
    [[ "$line" == OK* ]] || todo+=("$t")
  done
  [[ "${#todo[@]}" -gt 0 ]] || { echo "NOTHING TO DO: every tool is at its floor"; return 0; }
  if [[ "${DRY_RUN:-1}" != 0 ]]; then
    echo "DRY RUN: nothing downloaded, installed or journaled"
    for t in "${todo[@]}"; do _btc_plan "$t" || rc=1; done
    echo "RE-RUN to install:"
    _btc_rerun_line
    return "$rc"
  fi
  : "${AGENT_ID:?AGENT_ID must be set with DRY_RUN=0: who installs it}"
  bak="${BOX_PKG_BACKUP_DIR:-/var/backups/box-pkg}/$(date -u +%Y%m%dT%H%M%SZ)-$AGENT_ID-toolchain"
  _bpi_sudo mkdir -p "$bak" || { echo "ERROR: cannot create $bak; nothing installed" >&2; return 4; }
  echo "BACKUP $bak (undo: TOOLCHAIN_CMD=undo TOOLCHAIN_UNDO_DIR=$bak DRY_RUN=0 AGENT_ID=$AGENT_ID ./run -a do_box_toolchain_install)"
  for t in "${todo[@]}"; do
    if [[ "$t" == gawk ]]; then _btc_install_gawk "$bak" || rc=$?
    else _btc_install_bin "$t" "$bak" || rc=$?; fi
    [[ "$rc" == 0 ]] || return "$rc"
  done
  echo "AFTER:"
  _btc_check || return 5
}

# _btc_home_ok <tool> <path>: path is exactly TOOLCHAIN_PREFIX/<tool>-<version>,
# one segment, no .., neither it nor the prefix a symlink: the only rm -rf undo does
_btc_home_ok() {
  local pre="${TOOLCHAIN_PREFIX:-/usr/local/lib/csi-spl-toolchain}" v
  [[ "$2" == "$pre/$1-"* ]] || return 1
  v="${2#"$pre/$1-"}"
  [[ -n "$v" && "$v" != */* && "$v" != *..* && "$pre" == /* && ! -L "$2" && ! -L "$pre" ]]
}

# _btc_undo_row <name> <kind> <target> <dir>: restore one saved bin entry
_btc_undo_row() {
  local p="${TOOLCHAIN_BIN_DIR:-/usr/local/bin}/$1"
  case "$2" in
    link) echo "restore $p -> $3" ;;
    file) echo "restore $p from $4/files/$1" ;;
    absent) echo "remove $p" ;;
    home) _btc_home_ok "$1" "$3" || { echo "skip home row $1 '$3' (not a TOOLCHAIN_PREFIX/<tool>-<version> dir)"; return 0; }
      echo "remove $3" ;;
    apt) [[ "$3" == 1 ]] && { echo "keep gawk (installed before)"; return 0; }
      echo "remove gawk (apt)" ;;
    *) echo "skip unknown row $1 $2"; return 0 ;;
  esac
  [[ "${DRY_RUN:-1}" == 0 ]] || return 0
  case "$2" in
    link) _bpi_sudo ln -sfn "$3" "$p" ;;
    file) _bpi_sudo rm -f "$p" && _bpi_sudo cp -a "$4/files/$1" "$p" ;;
    absent) _bpi_sudo rm -f "$p" ;;
    home) _bpi_sudo rm -rf -- "$3" ;;
    apt) _bpi_sudo env DEBIAN_FRONTEND=noninteractive apt-get remove -y gawk ;;
  esac
}

# _btc_undo: replay prev.tsv of one install backup
_btc_undo() {
  local d="${TOOLCHAIN_UNDO_DIR:-}" n k tg rc=0
  [[ -n "$d" && -r "$d/prev.tsv" ]] || { echo "ERROR: TOOLCHAIN_UNDO_DIR must name an install backup with prev.tsv" >&2; return 1; }
  [[ "${DRY_RUN:-1}" == 0 ]] || echo "DRY RUN: nothing restored"
  if [[ "${DRY_RUN:-1}" == 0 ]]; then
    : "${AGENT_ID:?AGENT_ID must be set with DRY_RUN=0: who undoes it}"
    _btc_journal toolchain-undo "$(cut -f 1 "$d/prev.tsv" | awk '!seen[$0]++' | paste -sd ' ')" "" "" "$d" ||
      { echo "ERROR: journal write failed; nothing restored" >&2; return 4; }
  fi
  while IFS=$'\t' read -r n k tg; do
    [[ -n "$n" ]] || continue
    _btc_undo_row "$n" "$k" "$tg" "$d" || rc=4
  done <"$d/prev.tsv"
  return "$rc"
}

do_box_toolchain_install() {
  case "${TOOLCHAIN_CMD:-install}" in
    check) _btc_check ;;
    install) _btc_install ;;
    undo) _btc_undo ;;
    *) echo "ERROR: TOOLCHAIN_CMD must be check, install or undo" >&2; return 1 ;;
  esac
}
