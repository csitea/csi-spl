#!/usr/bin/env bash
#------------------------------------------------------------------------------
# One agent's situation scripts in ONE bash (SPL-9424, spec 206 port slice 2).
# do_spl_watchdog started `timeout bash sN.sh` per script and agent, and each
# script read the same heartbeat and transcript again: about 1,100 of the
# 1,798 forks of a tick with 8 agents (wd-go-port-slice2.md). Here the
# scripts themselves run unchanged, each in its own subshell, all at once, so
# the caller's ONE `timeout` still costs a hung script only its own verdict
# (FR-014). Before they start, lib.inc.sh is sourced once and the reads they
# share are done once; the lib functions of those reads then answer from
# memory. A value this file cannot hold exactly is left to the lib's own read.
#
# No rule lives here: a verdict is decided in sN.sh and lib.inc.sh only, and
# wd-one-process.tst.sh compares both paths output file by output file.
#
# Usage: run-situations.sh --probe                 prints "wd-situations 1"
#        run-situations.sh DIR ID PID PANE sN...   WD_CTX set, as for sN.sh;
#                                                  writes WD_CTX/out.sN
#------------------------------------------------------------------------------
if [[ "${1:-}" == --probe ]]; then echo "wd-situations 1"; exit 0; fi
# WD1_: no name a script could find set
WD1_DIR="${1:-}" WD1_ID="${2:-}" WD1_PID="${3:-}" WD1_PANE="${4:-}"
[[ -d "$WD1_DIR" && -n "$WD1_ID" && -d "${WD_CTX:-}" && $# -gt 4 ]] || exit 2
shift 4

# wd_f with no cat: the small files only, and never one with a NUL in it
wd_one_f() {
  local v=""
  case "$1" in inbox|transcript|hblog) cat "$WD_CTX/$1" 2>/dev/null; return ;; esac
  [[ -f "$WD_CTX/$1" ]] || return 1
  if IFS= read -r -d '' v 2>/dev/null < "$WD_CTX/$1"; then cat "$WD_CTX/$1" 2>/dev/null; else printf '%s' "$v"; fi
}

# wd_epoch with no date for the one form the hooks write,
# YYYY-MM-DDTHH:MM:SS[.fff]Z; any other text (and Feb 29) goes to date
wd_one_epoch() {
  local re='^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})([.][0-9]+)?Z$' y m d H M S
  local -a dm=(0 31 28 31 30 31 30 31 31 30 31 30 31)
  [[ -n "$1" && "$1" != null ]] || return 0
  if [[ "$1" =~ $re ]]; then
    y=$((10#${BASH_REMATCH[1]})) m=$((10#${BASH_REMATCH[2]})) d=$((10#${BASH_REMATCH[3]}))
    H=$((10#${BASH_REMATCH[4]})) M=$((10#${BASH_REMATCH[5]})) S=$((10#${BASH_REMATCH[6]}))
    if (( y >= 1970 && m >= 1 && m <= 12 && d >= 1 && d <= dm[m] && H < 24 && M < 60 && S < 60 )); then
      # days since the epoch, the year counted from March
      (( m > 2 )) || { y=$((y - 1)); m=$((m + 12)); }
      echo $(( (365 * y + y / 4 - y / 100 + y / 400 + (153 * (m - 3) + 2) / 5 + d - 719469) * 86400 + H * 3600 + M * 60 + S ))
      return 0
    fi
  fi
  date -u -d "$1" +%s 2>/dev/null
  return 0
}

if [[ -f "$WD1_DIR/lib.inc.sh" ]]; then
  # shellcheck source=situations/lib.inc.sh
  . "$WD1_DIR/lib.inc.sh" "$WD1_ID" "$WD1_PID" "$WD1_PANE"
  wd_primed() { :; }
  wd_f() { wd_one_f "$@"; }
  wd_epoch() { wd_one_epoch "$@"; }
  # every field of the heartbeat, as wd_hb prints it; one JSON object only
  declare -A WD_HBC=()
  WD_HBC_OK=""
  if wd_has heartbeat; then
    WD1_HB="$(jq -rn '[inputs] | if length == 1 and (.[0] | type) == "object" then .[0] else error("not one object") end
      | to_entries[] | select(.value != null and .value != false and (.key | test("\\A[a-z_]+\\z")))
      | "WD_HBC[\(.key | @sh)]=\(.value | if type == "string" then . else tojson end | @sh)"' "$WD_CTX/heartbeat" 2>/dev/null)" && WD_HBC_OK=1
    [[ -n "$WD_HBC_OK" ]] && eval "$WD1_HB"
  else
    WD_HBC_OK=1
  fi
  if [[ -n "$WD_HBC_OK" ]]; then
    wd_hb() { [[ -z "${WD_HBC[$1]:-}" ]] || printf '%s\n' "${WD_HBC[$1]}"; }
  fi
  WD_TRC="$(wd_transcript_progress)"
  wd_transcript_progress() { [[ -z "$WD_TRC" ]] || echo "$WD_TRC"; }
  WD_PRC="$(wd_progress)"
  wd_progress() { [[ -z "$WD_PRC" ]] || echo "$WD_PRC"; }
fi

for WD1_S in "$@"; do
  # $0 names the script, as when bash runs it: it finds its lib from there
  # shellcheck disable=SC1090 # a situation script of WD1_DIR
  ( BASH_ARGV0="$WD1_DIR/$WD1_S.sh"; . "$WD1_DIR/$WD1_S.sh" "$WD1_ID" "$WD1_PID" "$WD1_PANE" ) > "$WD_CTX/out.$WD1_S" 2>/dev/null &
done
wait
exit 0
