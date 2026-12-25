#!/bin/bash
#------------------------------------------------------------------------------
# @description One config file per box writes that box's box.env and cron rows
# @description (SPL-9201, spec 058 section 11.6; owner HUM-10, t1 db3b180a,
# @description msgs 4180eb2e and 36eabf20). The file is <overlay>/boxes/<box>/
# @description spool.env of the private overlay repo: KEY=VALUE lines, their
# @description names and shapes in cnf/box-config/box-config.schema. No box is
# @description named here: the box dir is the one whose SPOOL_BOX_TAG is this
# @description box's, or SPL_BOX_OVERLAY_BOX on a box that has no box.env yet.
# @description   apply      write the file's keys into box.env (backed up first,
# @description              a key the file does not hold is kept and named), then
# @description              do_install_box_crons
# @description              A `hand` key of the schema is set by hand on the box: no
# @description              file may hold it, check names it and does not fail on it
# @description   check      this box: box.env equals the file, and every cron row
# @description              the box needs is in its crontab; rc 1 when not
# @description   check-all  every box's file against the schema, and no tag twice
# @param SPL_BOX_OVERLAY (env or box.env) - the checkout of the overlay repo, an absolute path; no default: refused
# @param SPL_BOX_OVERLAY_BOX (optional) - the dir name under boxes/, default the one whose SPOOL_BOX_TAG is this box's
# @param BOX_CONFIG_CMD (optional) - apply (default), check or check-all
# @param DRY_RUN (optional) - 1 (default) or 0; apply only
# @param SPOOL_BOX_ENV (optional) - the box.env, default ${SPOOL_LIVE_ROOT:-${SPOOL_ROOT:-/var/spool-hub}}/box.env
# @example SPL_BOX_OVERLAY=/opt/acme/overlay BOX_CONFIG_CMD=check ./run -a do_spl_box_config_apply
# @prereq python3; the crontab of the desk user as do_install_box_crons needs it
#------------------------------------------------------------------------------
do_spl_box_config_apply() {
  local cmd="${BOX_CONFIG_CMD:-apply}" dry="${DRY_RUN:-1}" f="${SPOOL_BOX_ENV:-${SPOOL_LIVE_ROOT:-${SPOOL_ROOT:-/var/spool-hub}}/box.env}"
  local dir src rc=0
  [[ "$cmd" =~ ^(apply|check|check-all)$ ]] || { _bca_say "FATAL BOX_CONFIG_CMD must be apply, check or check-all, got: '$cmd'"; return 2; }
  [[ "$dry" == 0 || "$dry" == 1 ]] || { _bca_say "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 2; }
  declare -F _blp_write >/dev/null || source "$PROJ_PATH/src/bash/run/spl-box-login-provision.func.sh" || return 1
  dir="${SPL_BOX_OVERLAY:-$(_blp_key "$f" SPL_BOX_OVERLAY)}"
  [[ "$dir" == /* && -d "$dir/boxes" ]] || { _bca_say "REFUSED SPL_BOX_OVERLAY must name the overlay checkout (a dir with boxes/), got: '$dir'"; return 2; }
  if [[ "$cmd" == check-all ]]; then _bca_check_all "$dir"; return $?; fi
  src="$(_bca_file "$dir" "$(_blp_key "$f" SPOOL_BOX_TAG)")" || return 2
  _bca_valid "$src" || return 2
  if [[ "$cmd" == check ]]; then
    _bca_diff "$src" "$f" || rc=1
    (unset BOX_CRONS_ROLES BOX_CRONS_SKIP; SPOOL_BOX_ENV="$f" BOX_CRONS_ACTION=check do_install_box_crons) || rc=1
    ((rc)) && _bca_say "FAIL this box differs from $src" || _bca_say "OK this box is as $src says"
    return "$rc"
  fi
  _bca_apply "$src" "$f" "$dry"
}

_bca_say() { echo "box-config: $*"; }

# _bca_lines <file>: its KEY=VALUE lines, comments and blank lines dropped.
_bca_lines() { grep -vE '^[[:space:]]*(#|$)' "$1"; }

# _bca_file <overlay> <this box's tag>: the box's spool.env.
_bca_file() {
  local d hits=()
  if [[ -n "${SPL_BOX_OVERLAY_BOX:-}" ]]; then hits=("$1/boxes/$SPL_BOX_OVERLAY_BOX/spool.env")
  elif [[ -z "$2" ]]; then _bca_say "REFUSED this box has no SPOOL_BOX_TAG yet: name its dir with SPL_BOX_OVERLAY_BOX" >&2; return 1
  else
    for d in "$1"/boxes/*/spool.env; do
      [[ -r "$d" && "$(_blp_key "$d" SPOOL_BOX_TAG)" == "$2" ]] && hits+=("$d")
    done
  fi
  [[ "${#hits[@]}" == 1 && -r "${hits[0]}" ]] || { _bca_say "REFUSED want one readable boxes/<box>/spool.env with this box's tag in $1, found ${#hits[@]}: ${hits[*]:-none}" >&2; return 1; }
  printf '%s' "${hits[0]}"
}

# _bca_valid <spool.env>: each line is KEY=VALUE of the schema, once, no `hand`
# key, and every `must` key is there. Every fault is printed, never a value.
# <sp> in a regex is one plain space: read splits the row on blanks, and
# [[:blank:]] would take the TAB that a reader splitting on " " does not.
_bca_valid() {
  local s="${BOX_CONFIG_SCHEMA:-$PROJ_PATH/cnf/box-config/box-config.schema}" k must re _ line v bad=0
  local -A rx=() need=() seen=() hand=()
  [[ -r "$s" ]] || { _bca_say "FATAL cannot read the schema $s"; return 1; }
  while read -r k must re _; do
    [[ -z "$k" || "$k" == \#* ]] && continue
    rx[$k]="${re//<sp>/ }"; [[ "$must" == must ]] && need[$k]=1; [[ "$must" == hand ]] && hand[$k]=1
  done <"$s"
  ((${#rx[@]})) || { _bca_say "FATAL the schema $s has no key"; return 1; }
  while IFS= read -r line; do
    k="${line%%=*}"; v="${line#*=}"
    if [[ "$line" != *=* || -z "${rx[$k]:-}" ]]; then _bca_say "BAD $1: not a key of the schema: '$k'"; bad=1; continue; fi
    [[ -n "${hand[$k]:-}" ]] && { _bca_say "BAD $1: $k is set by hand on the box, in its box.env: take it out of the file"; bad=1; continue; }
    [[ -n "${seen[$k]:-}" ]] && { _bca_say "BAD $1: $k is there twice"; bad=1; }
    seen[$k]=1
    re="^${rx[$k]}\$"; [[ "$v" =~ $re ]] || { _bca_say "BAD $1: the value of $k does not match ${rx[$k]}"; bad=1; }
  done < <(_bca_lines "$1")
  for k in "${!need[@]}"; do [[ -n "${seen[$k]:-}" ]] || { _bca_say "BAD $1: $k is missing"; bad=1; }; done
  return "$bad"
}

# _bca_hand: the `hand` keys of the schema, one per line.
_bca_hand() { awk '$1 !~ /^#/ && $2 == "hand" { print $1 }' "${BOX_CONFIG_SCHEMA:-$PROJ_PATH/cnf/box-config/box-config.schema}"; }

# _bca_diff <spool.env> <box.env>: one line per key that differs; rc 1 on any.
# A `hand` key is named, without its value, and is no difference.
_bca_diff() {
  local line k rc=0 hand; hand="$(_bca_hand)" || return 1
  while IFS= read -r line; do
    k="${line%%=*}"
    [[ "$(_blp_key "$2" "$k")" == "${line#*=}" ]] || { _bca_say "DIFF $k: box.env '$(_blp_key "$2" "$k")', the file '${line#*=}'"; rc=1; }
  done < <(_bca_lines "$1")
  while IFS= read -r k; do
    if grep -qxF -- "$k" <<<"$hand"; then _bca_say "HAND $k"; continue; fi
    grep -qE "^$k=" "$1" || { _bca_say "EXTRA $k is in box.env and not in the file"; rc=1; }
  done < <(sed -nE 's/^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=.*/\2/p' "$2" 2>/dev/null | sort -u)
  return "$rc"
}

# _bca_check_all <overlay>: every box's file.
_bca_check_all() {
  local d t rc=0 n=0; local -A tags=()
  for d in "$1"/boxes/*/; do
    [[ -r "$d/spool.env" ]] || { _bca_say "BAD ${d%/}: no spool.env"; rc=1; continue; }
    n=$((n + 1)); _bca_valid "$d/spool.env" || rc=1
    t="$(_blp_key "$d/spool.env" SPOOL_BOX_TAG)"
    [[ -n "$t" && -n "${tags[$t]:-}" ]] && { _bca_say "BAD $d/spool.env: the tag of ${tags[$t]} again"; rc=1; }
    [[ -n "$t" ]] && tags[$t]="${d%/}"
  done
  ((n)) || { _bca_say "BAD no box file in $1/boxes"; return 1; }
  ((rc)) && _bca_say "FAIL $n box file(s) read" || _bca_say "OK $n box file(s)"
  return "$rc"
}

# _bca_apply <spool.env> <box.env> <dry>: a dry run writes a copy and plans the
# cron rows from it, so the plan is the one the real run follows.
_bca_apply() {
  local src="$1" f="$2" dry="$3" tmp="" rc=0 diff; local -a kvs=()
  diff="$(_bca_diff "$src" "$f")"; [[ -z "$diff" ]] || printf '%s\n' "$diff"
  mapfile -t kvs < <(_bca_lines "$src")
  if [[ "$dry" == 1 ]]; then
    tmp="$(mktemp -d)" || return 1
    if [[ -e "$f" ]]; then cat "$f" >"$tmp/box.env" || { rm -rf "$tmp"; return 1; }; else : >"$tmp/box.env"; fi
    f="$tmp/box.env"
  elif [[ ! -e "$f" ]]; then : >"$f" || return 1; fi
  if [[ "$diff" != *"box-config: DIFF "* ]]; then _bca_say "OK box.env already holds every key of $src"
  elif [[ -n "$tmp" ]]; then _blp_write "$f" "${kvs[@]}" >/dev/null || rc=1; _bca_say "PLAN the DIFF keys above are written to box.env"
  else _blp_write "$f" "${kvs[@]}" || rc=1; fi
  ((rc)) || (unset BOX_CRONS_ROLES BOX_CRONS_SKIP; SPOOL_BOX_ENV="$f" DRY_RUN="$dry" BOX_CRONS_ACTION=install do_install_box_crons) || rc=1
  [[ -z "$tmp" ]] || rm -rf "$tmp"
  return "$rc"
}
