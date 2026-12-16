#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Add one systemd unit to this box's own ignore list for the unit
# @description health alert (do_os_systemd_unit_check), so a failed unit that is
# @description not part of the fleet (e.g. a desktop service) stops alerting.
# @description The list is box-local, never in git: the file
# @description $XDG_CONFIG_HOME/csi-spl/systemd-unit-ignore.tsv (default
# @description $HOME/.config/...), one unit per line, then an optional tab and
# @description reason; '#' starts a comment. A unit already listed is not added
# @description again. The file is mode 0644. It prints the file. Dry run unless
# @description DRY_RUN=0. It never touches the unit or systemd.
# @param UNIT (required) - the unit name, e.g. example-desktop.service
# @param REASON (optional) - why it is ignored, written after a tab on its line
# @param SYSTEMD_UNIT_IGNORE_LOCAL_FILE (optional) - the box-local file, default $XDG_CONFIG_HOME/csi-spl/systemd-unit-ignore.tsv
# @param DRY_RUN (optional) - 1 (default) prints the plan only, 0 writes the line
# @example UNIT=example-desktop.service REASON="desktop service, not fleet" DRY_RUN=0 ./run -a do_systemd_unit_ignore_add
#------------------------------------------------------------------------------
type do_log &>/dev/null || do_log() { echo "$*"; }

# The box-local ignore file; the loader in systemd-unit-health.func.sh reads the same path.
systemd_unit_ignore_local_file() {
  echo "${SYSTEMD_UNIT_IGNORE_LOCAL_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/csi-spl/systemd-unit-ignore.tsv}"
}

# Return 0 when the unit is already the first column of a non-comment line.
_unit_ignore_listed() {
  local unit="$1" file="$2" first _rest
  [[ -f "$file" ]] || return 1
  while IFS=$'\t' read -r first _rest || [[ -n "$first" ]]; do
    first="$(tr -d '[:space:]' <<< "$first")"
    [[ -z "$first" || "$first" == \#* ]] && continue
    [[ "$first" == "$unit" ]] && return 0
  done < "$file"
  return 1
}

do_systemd_unit_ignore_add() {
  local unit="${UNIT:-}" reason="${REASON:-}" dry="${DRY_RUN:-1}"
  # A systemd unit name: name characters (a backslash for systemd's \x2d escapes),
  # then one known unit type suffix.
  local rx='^[A-Za-z0-9:_.@\-]+\.(service|socket|device|mount|automount|swap|target|path|timer|slice|scope)$'
  if [[ ! "$unit" =~ $rx ]]; then
    do_log "ERROR UNIT must be one systemd unit name such as example-desktop.service (got '$unit')"
    return 2
  fi
  # One line per unit: no tab or newline may leak into the reason.
  reason="$(tr '\t\r\n' '   ' <<< "$reason")"
  reason="${reason%"${reason##*[![:space:]]}"}"
  local file line
  file="$(systemd_unit_ignore_local_file)"
  line="$unit"
  [[ -n "$reason" ]] && line+=$'\t'"$reason"

  if _unit_ignore_listed "$unit" "$file"; then
    do_log "INFO $unit is already in $file: nothing to add"
  elif [[ "$dry" != "0" ]]; then
    do_log "INFO PLAN append to $file: $line (DRY_RUN=0 to write)"
  else
    if ! mkdir -p "$(dirname "$file")" 2>/dev/null; then
      do_log "ERROR cannot create the dir of $file"
      return 1
    fi
    # A last line without its newline would glue the new unit onto it.
    if [[ -s "$file" && -n "$(tail -c 1 "$file" 2>/dev/null)" ]]; then
      printf '\n' >> "$file" 2>/dev/null
    fi
    if ! printf '%s\n' "$line" >> "$file" 2>/dev/null; then
      do_log "ERROR cannot write $file"
      return 1
    fi
    chmod 0644 "$file" 2>/dev/null || do_log "WARN cannot set mode 0644 on $file"
    do_log "INFO added $unit to $file"
  fi

  if [[ -f "$file" ]]; then
    do_log "INFO $file:"
    cat "$file"
  else
    do_log "INFO $file does not exist yet"
  fi
  return 0
}
