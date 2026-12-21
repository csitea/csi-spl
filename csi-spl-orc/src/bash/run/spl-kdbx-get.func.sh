#!/bin/bash
#------------------------------------------------------------------------------
# @description Read ONE field of ONE KeePassXC entry (password, username or the
# @description current TOTP code) with a key file and no master password, and
# @description hand it to the caller through a 0600 file or an open fd. The
# @description value never goes to stdout, a log or the spool: only the
# @description KDBX_OUT_FILE / KDBX_OUT_FD the caller names receives it, with
# @description no trailing newline. No default paths: the .kdbx and its key
# @description file come from the env (SPL-8916, port of csi-rel's
# @description do_keepassxc_get_val, which echoed the value).
# @description Exit 0 written, 2 bad input, 3 keepassxc-cli failed (no such
# @description entry, no TOTP set up on it, wrong key file) or the field is
# @description empty (either sink: nothing is written).
# @description Box-local conf (SPL-8938, outside git): KDBX_CONF, default
# @description $HOME/.config/csi-spl/kdbx.conf, KEY=value lines KDBX_BOX,
# @description KDBX_FPATH, KDBX_KEY_FILE; a regular file of the caller, mode
# @description 0600 or 0400, else refused. It is read only when KDBX_FPATH or
# @description KDBX_KEY_FILE is unset (env wins), and then the run is refused
# @description on any box but KDBX_BOX (one line naming that box, no path).
# @param KDBX_FPATH (optional) - the .kdbx database; default: the conf's KDBX_FPATH
# @param KDBX_KEY_FILE (optional) - its key file (no master password is asked); default: the conf's KDBX_KEY_FILE
# @param KDBX_CONF (optional) - the box-local conf; default $HOME/.config/csi-spl/kdbx.conf (missing default = no conf)
# @param KDBX_ENTRY (required) - the entry path inside the db, e.g. <group>/<title>
# @param KDBX_FIELD (optional) - password (default), username or totp
# @param KDBX_OUT_FILE (optional) - write the value here, mode 0600 (new or a regular file); or KDBX_OUT_FD, not both
# @param KDBX_OUT_FD (optional) - an fd >= 3 the caller opened, not a terminal nor a dup of stdout/stderr
# @example KDBX_FPATH=<db> KDBX_KEY_FILE=<key> KDBX_ENTRY=<group>/<title> KDBX_OUT_FILE=<tmp>/pw ./run -a do_spl_kdbx_get
# @example KDBX_ENTRY=<group>/<title> KDBX_OUT_FILE=<tmp>/pw ./run -a do_spl_kdbx_get
# @example KDBX_FPATH=<db> KDBX_KEY_FILE=<key> KDBX_ENTRY=<group>/<title> KDBX_FIELD=totp KDBX_OUT_FD=3 ./run -a do_spl_kdbx_get 3>"$f"
#------------------------------------------------------------------------------
do_spl_kdbx_get() {
  # only a box that holds a .kdbx needs the cli: not in every box's required
  # tools (do_require_bin, satellite verify)
  command -v keepassxc-cli >/dev/null || { do_log "FATAL keepassxc-cli is not on PATH (package keepassxc)"; return 2; }
  local field="${KDBX_FIELD:-password}" out="${KDBX_OUT_FILE:-}" fd="${KDBX_OUT_FD:-}" v
  local -a sel
  if [[ -z "${KDBX_FPATH:-}" || -z "${KDBX_KEY_FILE:-}" ]]; then
    _spl_kdbx_conf || return 2
  fi
  for v in KDBX_FPATH KDBX_KEY_FILE KDBX_ENTRY; do
    [[ -n "${!v:-}" ]] || { do_log "FATAL $v must be set (no default)"; return 2; }
  done
  for v in KDBX_FPATH KDBX_KEY_FILE; do
    if [[ -L "${!v}" || ! -f "${!v}" || ! -r "${!v}" ]]; then
      do_log "FATAL $v is not a readable regular file (a symlink is refused)"; return 2
    fi
  done
  case "$field" in
    password) sel=(--attributes Password) ;;
    username) sel=(--attributes UserName) ;;
    totp) sel=(--totp) ;;
    *) do_log "FATAL KDBX_FIELD must be password, username or totp (got '$field')"; return 2 ;;
  esac
  _spl_kdbx_out_check "$out" "$fd" || return 2
  _spl_kdbx_write "$out" "$fd" "${sel[@]}" || {
    do_log "FAIL keepassxc-cli could not read $field of entry '$KDBX_ENTRY'"; return 3; }
  do_log "OK $field of entry '$KDBX_ENTRY' handed to ${out:+the 0600 file $out}${fd:+fd $fd}"
}

# _spl_kdbx_conf: fill the unset KDBX_FPATH / KDBX_KEY_FILE from the box-local
# conf. No conf at the default path = nothing to do (the caller's FATAL
# follows); a named KDBX_CONF that is missing, a conf that is a link, not
# the caller's, readable by group or others, or has an unknown key: rc 2.
# The conf is parsed, never sourced; no path is logged.
_spl_kdbx_conf() {
  local conf="${KDBX_CONF:-${HOME:-}/.config/csi-spl/kdbx.conf}" k val box="" fp="" kf="" line
  if [[ ! -e "$conf" && ! -L "$conf" ]]; then
    [[ -z "${KDBX_CONF:-}" ]] && return 0
    do_log "FATAL KDBX_CONF names no file"; return 2
  fi
  if [[ -L "$conf" || ! -f "$conf" || ! -O "$conf" ]]; then
    do_log "FATAL the kdbx conf must be a regular file owned by $(id -un), not a link"; return 2
  fi
  [[ "$(stat -c %a "$conf")" =~ ^[46]00$ ]] || { do_log "FATAL the kdbx conf must be mode 0600 (chmod 600 it)"; return 2; }
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    [[ "$line" =~ ^(KDBX_BOX|KDBX_FPATH|KDBX_KEY_FILE)=(.*)$ ]] || {
      do_log "FATAL the kdbx conf has a line that is not KDBX_BOX=, KDBX_FPATH= or KDBX_KEY_FILE="; return 2; }
    k="${BASH_REMATCH[1]}" val="${BASH_REMATCH[2]}"
    # shellcheck disable=SC2088 # a literal ~/ in the conf, expanded here
    [[ "$val" == '~/'* ]] && val="${HOME}/${val#\~/}"
    case "$k" in KDBX_BOX) box="$val" ;; KDBX_FPATH) fp="$val" ;; KDBX_KEY_FILE) kf="$val" ;; esac
  done <"$conf"
  [[ -n "$box" ]] || { do_log "FATAL the kdbx conf has no KDBX_BOX="; return 2; }
  _spl_kdbx_this_box "$box" || {
    do_log "FATAL the vault is on box '$box', not on this one: run it there (ssh $box)"; return 2; }
  [[ -n "${KDBX_FPATH:-}" ]] || KDBX_FPATH="$fp"
  [[ -n "${KDBX_KEY_FILE:-}" ]] || KDBX_KEY_FILE="$kf"
}

# _spl_kdbx_this_box <box>: rc 0 when <box> is this box's short or full host
# name or its SPOOL_BOX_TAG
_spl_kdbx_this_box() {
  local b="$1"
  [[ "$b" == "$(hostname -s 2>/dev/null)" || "$b" == "$(hostname 2>/dev/null)" ]] && return 0
  [[ -n "${SPOOL_BOX_TAG:-}" && "$b" == "$SPOOL_BOX_TAG" ]]
}

# _spl_kdbx_out_check <out file> <fd>: exactly one sink, and never one that
# ends on stdout or stderr
_spl_kdbx_out_check() {
  local out="$1" fd="$2"
  if [[ -n "$out" && -n "$fd" ]] || [[ -z "$out" && -z "$fd" ]]; then
    do_log "FATAL set exactly one of KDBX_OUT_FILE or KDBX_OUT_FD (the value never goes to stdout)"; return 2
  fi
  if [[ -n "$fd" ]]; then
    if [[ ! "$fd" =~ ^[0-9]+$ ]] || (( fd < 3 )); then
      do_log "FATAL KDBX_OUT_FD must be an fd >= 3 (got '$fd')"; return 2
    fi
    # [[ ]] runs in this shell: /proc/self is the shell whose fds the cli gets
    [[ -e "/proc/self/fd/$fd" ]] || { do_log "FATAL KDBX_OUT_FD $fd is not open"; return 2; }
    if [[ "/proc/self/fd/$fd" -ef /proc/self/fd/1 || "/proc/self/fd/$fd" -ef /proc/self/fd/2 ]]; then
      do_log "FATAL KDBX_OUT_FD $fd is the same stream as stdout or stderr"; return 2
    fi
    [[ ! -t "$fd" ]] || { do_log "FATAL KDBX_OUT_FD $fd is a terminal"; return 2; }
    return 0
  fi
  if [[ -L "$out" ]] || { [[ -e "$out" ]] && [[ ! -f "$out" ]]; }; then
    do_log "FATAL KDBX_OUT_FILE must be a new or a regular file, not a link or a device"; return 2
  fi
  [[ -d "$(dirname "$out")" ]] || { do_log "FATAL the directory of KDBX_OUT_FILE does not exist"; return 2; }
}

# _spl_kdbx_write <out file> <fd> <selector>...: the cli's stdout goes straight
# to the sink, its one trailing newline cut; no shell variable holds the value
_spl_kdbx_write() {
  local out="$1" fd="$2" tmp rc; shift 2
  if [[ -n "$fd" ]]; then
    keepassxc-cli show --quiet --no-password --key-file "$KDBX_KEY_FILE" "$@" "$KDBX_FPATH" "$KDBX_ENTRY" </dev/null \
      | head -c -1 | _spl_kdbx_nonempty >&"$fd"  # sigpipe-ok: head -c -1 and the check read all input, never exit early
    local -a ps=("${PIPESTATUS[@]}")
    (( ps[0] == 0 && ps[2] == 0 )) || return 3
    return 0
  fi
  tmp="$(umask 077 && mktemp "$(dirname "$out")/.kdbx-get.XXXXXX")" || return 3
  keepassxc-cli show --quiet --no-password --key-file "$KDBX_KEY_FILE" "$@" "$KDBX_FPATH" "$KDBX_ENTRY" </dev/null \
    | head -c -1 >"$tmp"  # sigpipe-ok: head -c -1 reads all input to drop the last byte, never exits early
  rc="${PIPESTATUS[0]}"
  if (( rc != 0 )) || [[ ! -s "$tmp" ]]; then rm -f "$tmp"; return 3; fi
  chmod 600 "$tmp" && mv -f "$tmp" "$out"
}

# _spl_kdbx_nonempty: stdin to stdout unchanged; rc 3 when stdin is empty (an
# entry without the asked field), so the fd sink fails closed like the file
# sink. Only the first byte passes through a shell variable, never the value.
_spl_kdbx_nonempty() {
  local b
  LC_ALL=C IFS= read -r -N 1 b || return 3
  printf '%s' "$b" && cat
}
