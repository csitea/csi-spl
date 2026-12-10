#!/usr/bin/env bash
# channel-rules.inc.sh — the rules doc of the channel a seat works in
# (SPL-3500; owner HUM-10, msg 4501003a: every agent working on a channel
# keeps that channel's rules fresh and enforced).
#
# A seat brief names its channel with one header line, like `Epic:`:
#   Channel: <tenant> #<channel>
# The box map ($SPOOL_CHANNEL_RULES_MAP, default $SPOOL_ROOT/channel-rules.tsv,
# never in git: a channel name can be a customer's) gives that channel its
# qto doc, one TAB-separated row per channel:
#   <tenant> <channel> <doc id> <env dev|prd> <desk agent the export runs as> [<sole seat>] [<no-auto-post>]
# The optional 6th column names the channel's SOLE SEAT, <agent id>@<box>:
# the only seat that may post there (a channel's owner rule, e.g. "only one
# named seat posts in this channel"). Code that posts on its own reads it with
# cr_sole_seat (do_spl_take_auto, SPL-3542); empty or "-" = no sole seat.
# The optional 7th column, the word no-auto-post: code that carries work on its
# own posts nothing there, and names it to the orchestrator (cr_no_auto_post,
# do_spl_archived_followup, SPL-4955); the automatic "Taken by" line of
# do_spl_take_auto is not posted there either (SPL-5212). A row with channel * holds every channel
# of its workspace; columns 3-6 of such a row are "-" and column 7 is the word.
# A row is written and a map is checked by do_spl_channel_rule (SPL-5146).
# The seed generator (spawn-core for a first, rotation or restart seed;
# do_spl_lane_restart for its distil) exports the doc to a file next to the
# seed, readable by the agent user, and the seed names that file. The doc
# stays the one source: no rule of it is copied into seed text. No `Channel:`
# line, or no map row for it: nothing changes. A failed or empty export is
# tried again (cr_export) and then a FATAL, never a seed naming an empty file.
#
# Seam: CHANNEL_RULES_EXPORT_CMD, a command run with CR_ENV, CR_TENANT,
# CR_DOC and CR_AGENT set that prints the doc's markdown (tests).
# CR_ORC (the orc whose ./run exports) and SPL_DESK_AS_CMD (the hop to the
# desk's user, default `sudo -n -u`; tests).
# Guard: tests/test-seed-channel-rules.sh.

CR_TENANT_RX='[a-z0-9][a-z0-9-]{0,31}'
CR_CHANNEL_RX='[a-z0-9][a-z0-9_-]{0,63}'
CR_DOC_RX='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
CR_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

cr_map() { printf '%s' "${SPOOL_CHANNEL_RULES_MAP:-${SPOOL_ROOT:-/var/spool-hub}/channel-rules.tsv}"; }

# cr_channel_of FILE...: "<tenant> <channel>" of the first `Channel:` line,
# from the first file that has one; 1 when none has.
cr_channel_of() {
  local f l
  for f in "$@"; do
    [ -n "$f" ] && [ -r "$f" ] || continue
    l="$(grep -m1 -E "^Channel: *${CR_TENANT_RX} +#${CR_CHANNEL_RX} *\$" "$f" 2>/dev/null)" || continue
    l="${l#Channel:}"
    # shellcheck disable=SC2086 # two words, split on purpose
    set -- $l
    printf '%s %s\n' "$1" "${2#\#}"
    return 0
  done
  return 1
}

# cr_row TENANT CHANNEL: "<doc> <env> <agent>" of the map row; 1 when the map
# has none (or there is no map). A malformed row: a FATAL on stderr, 2.
cr_row() {
  local m row doc env agent
  m="$(cr_map)"
  [ -r "$m" ] || return 1
  row="$(awk -F'\t' -v t="$1" -v c="$2" '$1 !~ /^#/ && $1 == t && $2 == c { print $3 "\t" $4 "\t" $5; exit }' "$m")"
  [ -n "$row" ] || return 1
  IFS=$'\t' read -r doc env agent <<<"$row"
  if ! [[ "$doc" =~ ^${CR_DOC_RX}$ && "$env" =~ ^(dev|prd)$ && "$agent" =~ ^[a-z]-[0-9]{3}$ ]]; then
    echo "FATAL channel rules: the row for $1 #$2 in $m is not '<doc uuid> <dev|prd> <agent id>': '${row//$'\t'/ }'" >&2
    return 2
  fi
  printf '%s %s %s\n' "$doc" "$env" "$agent"
}

# cr_sole_seat TENANT CHANNEL: "<id>@<box>" of the channel's sole seat (map
# column 6). 1 = no sole seat (no map, no row, or the column is empty or "-").
# 2 = cannot tell: the map exists but cannot be read, or column 6 is not
# "<id>@<box>" (a FATAL on stderr). A caller that posts unasked treats 2 as
# "do not post" (fail closed).
cr_sole_seat() {
  local m seat
  m="$(cr_map)"
  [ -e "$m" ] || return 1
  [ -r "$m" ] || { echo "FATAL channel rules: $m exists but cannot be read" >&2; return 2; }
  seat="$(awk -F'\t' -v t="$1" -v c="$2" '$1 !~ /^#/ && $1 == t && $2 == c { print $6; exit }' "$m")"
  [ -n "$seat" ] && [ "$seat" != "-" ] || return 1
  if ! [[ "$seat" =~ ^[a-z]-[0-9]{3}@[A-Za-z0-9._-]+$ ]]; then
    echo "FATAL channel rules: the sole seat of $1 #$2 in $m is not '<agent id>@<box>': '$seat'" >&2
    return 2
  fi
  printf '%s\n' "$seat"
}

# cr_map_fault: "missing" or "unreadable" when the map cannot be read, else
# nothing. Not a regular file is unreadable: awks differ on a directory.
cr_map_fault() {
  local m
  m="$(cr_map)"
  if [ ! -e "$m" ]; then echo missing
  elif [ ! -f "$m" ] || [ ! -r "$m" ]; then echo unreadable
  fi
}

# cr_no_auto_post TENANT CHANNEL: 0 = the map holds this channel (its row or the
# workspace's * row has no-auto-post in column 7). 1 = it does not. 2 = cannot
# tell: an ALARM on stderr for no map, a map that cannot be read or an awk that
# failed; a FATAL for a column 7 of those rows other than the word, empty or "-",
# or a * row without the word (such a row exists only to hold). Unlike a sole
# seat, no map is not "no rule": the name of a held channel lives only in the
# map, so a box without one cannot know. A caller treats 2 as held.
cr_no_auto_post() {
  local m fault rc=0
  m="$(cr_map)"
  fault="$(cr_map_fault)"
  if [ -n "$fault" ]; then
    echo "ALARM channel rules: the map $m is $fault: #$2 of $1 reads as held" >&2
    return 2
  fi
  awk -F'\t' -v t="$1" -v c="$2" '$1 !~ /^#/ && $1 == t && ($2 == c || $2 == "*") { if ($7 == "no-auto-post") f = 1; else if ($2 == "*" || ($7 != "" && $7 != "-")) bad = 1 } END { exit bad ? 3 : !f }' "$m" || rc=$?
  case "$rc" in
    0|1) return "$rc" ;;
    3) echo "FATAL channel rules: a row for $1 #$2 in $m has a column 7 that is not 'no-auto-post', '-' or empty, or is a * row without the word" >&2 ;;
    *) echo "ALARM channel rules: awk failed with $rc on $m: #$2 of $1 reads as held" >&2 ;;
  esac
  return 2
}

# _cr_desk_user: the OS user whose desk root seats CR_AGENT in the
# CR_TENANT desk of CR_ENV, when that is not the caller; nothing when the
# caller's own root seats it, no root does, or the roots cannot be read (the
# export then runs as the caller, and its own FATAL says why). The roots are
# spl_desk_roots (the ./run side's one answer: the caller's, the desk user's,
# the agent user's, the box user's) and the desk is spl_desk_box_default's,
# as do_spl_desk_doctree reads them. A root the caller cannot enter is asked
# with `<SPL_DESK_AS_CMD, default sudo -n -u> <user> -- test -d`. One hop
# (SPL_DESK_HOPPED); under SPOOL_TEST=1 only a test's own SPL_DESK_AS_CMD.
# Why (SPL-7663): rotations spawned as the agent user exported through
# a desk seated under the box user's root: "no seat", and every spawn FATAL.
_cr_desk_user() {
  local orc="${CR_ORC:-${CR_LIB_DIR}/../../../../..}" me u r p box
  local -a as=()
  [ -z "${SPL_DESK_HOPPED:-}" ] || return 0
  [ "${SPOOL_TEST:-}" != 1 ] || [ -n "${SPL_DESK_AS_CMD:-}" ] || return 0
  if ! declare -F spl_desk_roots >/dev/null || ! declare -F spl_desk_box_default >/dev/null; then
    # shellcheck source=../../../../../lib/bash/funcs/spl-cloud-cnf.func.sh
    . "$orc/lib/bash/funcs/spl-cloud-cnf.func.sh" 2>/dev/null || return 0
    # shellcheck source=../../../../../lib/bash/funcs/spl-desk-box.func.sh
    . "$orc/lib/bash/funcs/spl-desk-box.func.sh" 2>/dev/null || return 0
  fi
  read -r -a as <<<"${SPL_DESK_AS_CMD:-sudo -n -u}"
  me="$(id -un)" box="$(spl_desk_box_default)"
  while IFS=$'\t' read -r u r; do
    [ -n "$r" ] || continue
    p="$r/desk/$CR_TENANT/$box/spool/$CR_AGENT"
    if [ "$u" = "$me" ]; then [ -d "$p" ] && return 0; continue; fi
    if [ -d "$p" ] || "${as[@]}" "$u" -- test -d "$p" 2>/dev/null </dev/null; then printf '%s' "$u"; return 0; fi
  done < <(PROJ_PATH="${PROJ_PATH:-$(cd "$orc" && pwd)}" spl_desk_roots "$CR_ENV" 2>/dev/null)
  return 0
}

# The export through the desk (do_spl_desk_doctree, a read), run as the user
# whose root seats the desk agent (_cr_desk_user), the way spl_desk_action_hop
# re-runs a desk action: `<as> <user> -- env HOME=<its home> ... ./run`.
_cr_export_desk() {
  local orc u
  orc="$(cd "${CR_ORC:-${CR_LIB_DIR}/../../../../..}" && pwd)" || return 1
  u="$(_cr_desk_user)"
  if [ -z "$u" ]; then
    ( cd "$orc" && ENV="$CR_ENV" TENANT_ID="$CR_TENANT" DESK_AGENT="$CR_AGENT" \
        DOCTREE_ARGS="export $CR_DOC" ./run -a do_spl_desk_doctree ) </dev/null
    return
  fi
  local -a as=()
  read -r -a as <<<"${SPL_DESK_AS_CMD:-sudo -n -u}"
  echo "INFO channel rules: the $CR_TENANT desk (ENV=$CR_ENV) seats $CR_AGENT under $u's root: the export runs as $u" >&2
  "${as[@]}" "$u" -- env HOME="$(getent passwd "$u" | cut -d: -f6)" ENV="$CR_ENV" TENANT_ID="$CR_TENANT" \
    DESK_AGENT="$CR_AGENT" DOCTREE_ARGS="export $CR_DOC" SPOOL_BOX_ENV="${SPOOL_BOX_ENV:-}" \
    SPL_DESK_HOPPED="$(id -un)" "$orc/run" -a do_spl_desk_doctree </dev/null
}

# _cr_export_once TMP ERR: one export try, its stdout to TMP, stderr to ERR.
_cr_export_once() {
  if [ -n "${CHANNEL_RULES_EXPORT_CMD:-}" ]; then
    timeout "${CHANNEL_RULES_TIMEOUT:-90}" bash -c "$CHANNEL_RULES_EXPORT_CMD" >"$1" 2>"$2" </dev/null
  else
    _cr_export_desk >"$1" 2>"$2"
  fi
}

# _cr_last_error OUT ERR: the line a failed try is named by: the last
# FATAL / ERROR / FAIL line of stderr, else of stdout (do_log writes an
# action's FATAL to stdout: SPL-7663 read "last error: none"), else the last
# non-blank stderr line; at most 300 characters. Nothing when all are empty.
_cr_last_error() {
  local rx='(^|[^A-Za-z])(FATAL|ERROR|FAIL)([^A-Za-z]|$)' l
  l="$(grep -hE "$rx" "$2" 2>/dev/null | tail -n 1)"
  [ -n "$l" ] || l="$(grep -hE "$rx" "$1" 2>/dev/null | tail -n 1)"
  [ -n "$l" ] || l="$(grep '[^[:space:]]' "$2" 2>/dev/null | tail -n 1)"
  printf '%s' "${l:0:300}"
}

# cr_export TENANT DOC ENV AGENT OUT: the doc's markdown into OUT (0664),
# replaced only by a non-empty export. 1 and a FATAL on stderr otherwise, the
# FATAL naming the last error line of the last try (_cr_last_error). A failed or empty export
# is tried again (SPL-5545: one transient box->hub dial timeout failed whole
# seat spawns): CHANNEL_RULES_TRIES tries in all (default 3), sleeping the
# next word of CHANNEL_RULES_RETRY_DELAYS seconds before each retry (default
# "5 15"; the last word repeats when retries outnumber the words).
cr_export() {
  local tmp="$5.tmp.$$" err="$5.err.$$" rc=0 try=1 tries="${CHANNEL_RULES_TRIES:-3}" last="" d=0
  local -a delays
  read -r -a delays <<<"${CHANNEL_RULES_RETRY_DELAYS:-5 15}"
  export CR_TENANT="$1" CR_DOC="$2" CR_ENV="$3" CR_AGENT="$4"
  while :; do
    rc=0
    _cr_export_once "$tmp" "$err" || rc=$?
    if [ "$rc" -eq 0 ] && grep -q '[^[:space:]]' "$tmp" 2>/dev/null; then break; fi
    last="$(_cr_last_error "$tmp" "$err")"
    if [ "$try" -ge "$tries" ]; then
      rm -f "$tmp" "$err"
      echo "FATAL channel rules: the export of qto doc $2 ($1, ENV=$3, as $4) failed (exit $rc) or is empty after $try tries, last error: ${last:-none}; no seed names an empty rules file" >&2
      return 1
    fi
    [ "${#delays[@]}" -eq 0 ] || d="${delays[$((try <= ${#delays[@]} ? try - 1 : ${#delays[@]} - 1))]}"
    echo "WARN channel rules: the export of qto doc $2, try $try of $tries, failed (exit $rc) or is empty, last error: ${last:-none}; retrying in ${d}s" >&2
    sleep "$d"
    try=$((try + 1))
  done
  rm -f "$err"
  chmod 0664 "$tmp" 2>/dev/null || true
  mv -f "$tmp" "$5" || { rm -f "$tmp"; echo "FATAL channel rules: cannot write $5" >&2; return 1; }
}

# cr_seed_line TENANT CHANNEL DOC FILE: the one sentence a seed carries.
cr_seed_line() {
  printf '%s' "CHANNEL RULES ($1 #$2): before you act (a rotation ACK-COMMAND first), at this start and after every rotation ack, read $4, the export of qto doc $3 made for this session. That doc is the one source of the channel's rules and wins over your brief where they differ; never copy its rules into another file."
}

# cr_prepare OUT TENANT CHANNEL: when the map has a row for that channel,
# export its doc to OUT and set CR_LINE.
# 0 = CR_LINE set; 1 = no row, nothing to do; 2 = FATAL (stderr).
# CR_EXPORT=0: no export (a dry run without a plan dir); the line names OUT.
cr_prepare() {
  local out="$1" tenant="$2" channel="$3" row rc=0 doc env agent
  CR_LINE=""
  row="$(cr_row "$tenant" "$channel")" || rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  read -r doc env agent <<<"$row"
  if [ "${CR_EXPORT:-1}" != 0 ]; then cr_export "$tenant" "$doc" "$env" "$agent" "$out" || return 2; fi
  # shellcheck disable=SC2034 # read by the caller
  CR_LINE="$(cr_seed_line "$tenant" "$channel" "$doc" "$out")"
}
