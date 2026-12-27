#!/bin/bash
#------------------------------------------------------------------------------
# The owner's night (SPL-9687; owner HUM-10, t1 5749eb85 msgs 175473b5 "Well I
# sleep between 11:30 PM and 07:30AM", f5c4058a "you must not not block the
# process with questions but ALWAAYS just take the reccomended action",
# 100369ba "And inform for that"; terminal 2026-12-26 21:40Z "between 23:30
# and 07:30 [...] do not ask me for forms, but straight away take the
# recommended option"). Until then the rule was text only.
#
# do_spl_desk_reply and do_spl_desk_post refuse (exit 12, nothing sent) a
# body with a ```poll form addressed to the owner inside his quiet hours:
#   - the owner, his zone and the window are cnf env.owner.quiet_hours
#     (human, timezone, start, end as HH:MM), the owner's own zone, never
#     the box's clock zone; start > end wraps midnight: in the window is
#     start <= now < end across it (23:30 refused, 07:30 passes). The clock
#     is read with TZ=<zone> date, so DST moves with the zone.
#   - addressed to him: the reply's human (DESK_TO, or the one the desk
#     chose) is him. A new channel topic (do_spl_desk_post) has no addressee:
#     it is his unless it @-mentions people and none of them is him (he reads
#     every channel topic, so a form there waits on him).
#   - a body the WUI draws no form of, another human, or outside the window:
#     no check.
# The one way through: a form only he can answer (a sign-in only he can do,
# a cloud or IAM change, a terraform apply, spending, outgoing mail, a forced
# push): DESK_OWNER_GO_ONLY=1 with DESK_OWNER_GO_CLASS (one of
# spl_desk_quiet_go_classes) and DESK_OWNER_GO_REASON. It is never silent: a WARN
# in the run, one row in the ledger (SPL_QUIET_GO_LOG, default
# $XDG_STATE_HOME/csi-spl/owner-go-only.tsv: time, agent, to, class, reason,
# body sha256) and a first line in the post itself that tells him it was
# sent in his quiet hours and why.
# Test seams: SPL_QUIET_NOW (any `date -d` form) is the clock, read only
# under SPOOL_TEST=1; under SPOOL_TEST=1 with no SPL_QUIET_NOW there is no
# check, so no other test depends on the real hour. SPL_QUIET_CNF is the cnf
# file (default <checkout>/<org>-<app>-cnf/<org>-<app>/all.env.yaml).
#------------------------------------------------------------------------------

# spl_desk_quiet_go_classes: the gate classes DESK_OWNER_GO_CLASS takes. A
# function, not a variable: a top-level variable would make ./run source this
# file at every start (run.sh index, run-eager-files.tst.sh).
spl_desk_quiet_go_classes() { echo "signin cloud iam terraform spend mail force-push"; }

# spl_desk_quiet_check <body var name> <to>: 0 to send; 12 with one FATAL
# when the form waits on the owner in his quiet hours; 1 on a bad clock or
# go-only flag. With the go-only flag the body var gets its first line.
spl_desk_quiet_check() {
  local -n _sqc_body="$1"
  local to="${2%%@*}" now=now hm human tz start end
  spl_desk_quiet_has_form "$_sqc_body" || return 0
  if [[ "${SPOOL_TEST:-}" == 1 ]]; then
    [[ -n "${SPL_QUIET_NOW:-}" ]] || return 0
    now="$SPL_QUIET_NOW"
  fi
  spl_desk_quiet_conf
  spl_desk_quiet_addressed "$_sqc_body" "$to" "$human" || return 0
  spl_desk_quiet_zone_ok "$tz" || { do_log "FATAL the quiet hours check has no tz database file for $tz"; return 1; }
  hm="$(TZ="$tz" date -d "$now" +%H:%M 2>/dev/null)" || { do_log "FATAL the quiet hours check cannot read the clock '$now'"; return 1; }
  spl_desk_quiet_in "$hm" "$start" "$end" || return 0
  local win="$start-$end $tz, $human's time now $hm"
  if [[ "${DESK_OWNER_GO_ONLY:-}" == 1 ]]; then
    spl_desk_quiet_go_only _sqc_body "${to:-channel}" "$human" "$win"; return $?
  fi
  do_log "FATAL nothing was sent: a form to $human in his quiet hours ($win; owner rule SPL-9687, cnf env.owner.quiet_hours). Do not ask him: take the recommended option and post what was chosen. A form only he can answer (sign-in, cloud/IAM, terraform apply, spending, mail, forced push): DESK_OWNER_GO_ONLY=1 DESK_OWNER_GO_CLASS=<$(spl_desk_quiet_go_classes | tr " " "|")> DESK_OWNER_GO_REASON='<why only he can answer>'"
  return 12
}

# spl_desk_quiet_has_form <body>: 0 when the WUI draws a form of <body>. Its
# own splitPolls says so (poll.mjs, run by node: one copy of the rule), so an
# example inside a longer fence is no form and a lone CR ends a line. No node
# or no poll.mjs on this box: any ```poll line counts as a form.
spl_desk_quiet_has_form() {
  local mjs="${POLL_CHECK_MJS:-$PROJ_PATH/../csi-spl-wui/src/utils/poll.mjs}" rc=0
  grep -qE '^`{3,}poll[[:space:]]*$' <<<"${1//$'\r'/$'\n'}" || return 1
  [[ -r "$mjs" ]] || return 0
  printf '%s' "$1" | node --input-type=module -e '
    const { splitPolls } = await import(process.argv[1])
    const chunks = []
    for await (const c of process.stdin) chunks.push(c)
    process.exit(splitPolls(Buffer.concat(chunks).toString("utf8")).some((s) => s.type === "poll") ? 0 : 3)
  ' "$(realpath "$mjs")" 2>/dev/null || rc=$?
  (( rc != 3 ))
}

# spl_desk_quiet_conf: human / tz / start / end (the caller's locals) from
# cnf env.owner.quiet_hours. An absent key keeps the rule's own value; a wrong
# or unreadable one too, with a WARN: a broken cnf stops no form by itself.
spl_desk_quiet_conf() {
  local oa="${SPL_ORG_APP:-$(basename "${PROJ_PATH:-csi-spl-orc}")}" cnf k v
  oa="${oa%-orc}"; cnf="${SPL_QUIET_CNF:-${APP_PATH:-.}/$oa-cnf/$oa/all.env.yaml}"
  human=HUM-10 tz=Europe/Helsinki start=23:30 end=07:30
  [[ -n "${SPL_QUIET_CNF:-}" || -e "$cnf" ]] || return 0
  for k in human timezone start end; do
    v="$(yq -r ".env.owner.quiet_hours.$k // \"\"" "$cnf" 2>/dev/null)" || v="(unreadable)"
    [[ -z "$v" ]] && continue
    case "$k" in
      human) [[ "$v" =~ ^HUM-[A-Za-z0-9_-]{1,64}$ ]] && human="$v" && continue ;;
      timezone) spl_desk_quiet_zone_ok "$v" && tz="$v" && continue ;;
      *) [[ "$v" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] && printf -v "$k" %s "$v" && continue ;;
    esac
    do_log "WARN cnf env.owner.quiet_hours.$k is wrong in '$cnf', got: '$v'; the rule's own value is used"
  done
}

# spl_desk_quiet_zone_ok <zone>: it has a tz database file; glibc reads a zone without one as UTC.
spl_desk_quiet_zone_ok() {
  [[ "$1" =~ ^[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z0-9_+-]+)*$ && -f "${TZDIR:-/usr/share/zoneinfo}/$1" ]]
}

# spl_desk_quiet_addressed <body> <to> <human>: 0 when the form waits on
# <human>: <to> is him; or no <to> (a channel topic) and the body @-mentions
# him or no person at all.
spl_desk_quiet_addressed() {
  local body="$1" to="$2" human="$3" m seen=0
  [[ -n "$to" ]] && { [[ "$to" == "$human" ]]; return; }
  while read -r m; do
    [[ -z "$m" ]] && continue
    [[ "$m" == "$human" ]] && return 0
    seen=1
  done < <(grep -oE '(^|[^A-Za-z0-9_.@-])@HUM-[A-Za-z0-9_-]+' <<<"$body" | sed -E 's/.*@//')
  (( seen == 0 ))
}

# spl_desk_quiet_in <HH:MM now> <start> <end>: 0 when now is in [start, end),
# the window wrapping midnight when start > end; start == end is no window.
spl_desk_quiet_in() {
  local n=$((10#${1%:*} * 60 + 10#${1#*:})) s=$((10#${2%:*} * 60 + 10#${2#*:})) e=$((10#${3%:*} * 60 + 10#${3#*:}))
  if ((s > e)); then ((n >= s || n < e)); else ((n >= s && n < e)); fi
}

# spl_desk_quiet_go_only <body var name> <to> <human> <window>: the go-only
# flag. 0 with the WARN, the ledger row and the post's first line; 1 + FATAL
# when the class or the reason is missing or the ledger cannot be written.
spl_desk_quiet_go_only() {
  local -n _sqg_body="$1"
  local to="$2" human="$3" win="$4" class="${DESK_OWNER_GO_CLASS:-}" reason="${DESK_OWNER_GO_REASON:-}" log sha classes
  classes="$(spl_desk_quiet_go_classes)"
  [[ "$class" != *[[:space:]]* && " $classes " == *" $class "* ]] ||
    { do_log "FATAL DESK_OWNER_GO_ONLY=1 needs DESK_OWNER_GO_CLASS, one of: $classes (got: '$class'). Nothing was sent."; return 1; }
  reason="${reason//[$'\t\r\n']/ }"; sha="${reason//[[:space:]]/}"
  (( ${#sha} >= 10 )) || { do_log "FATAL DESK_OWNER_GO_ONLY=1 needs DESK_OWNER_GO_REASON, why only $human can answer (10 characters or more, blanks not counted). Nothing was sent."; return 1; }
  log="${SPL_QUIET_GO_LOG:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/owner-go-only.tsv}"
  sha="$(printf '%s' "$_sqg_body" | sha256sum | cut -c1-64)"
  if [[ "${DRY_RUN:-1}" != 0 ]]; then
    do_log "WARN DRY_RUN a form to $human in his quiet hours ($win) would be sent with DESK_OWNER_GO_ONLY=1, class $class, and logged in $log"
    return 0
  fi
  { mkdir -p "$(dirname "$log")" &&
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${DESK_AGENT:-?}" "$to" "$class" "$reason" "$sha" >>"$log"; } 2>/dev/null ||
    { do_log "FATAL DESK_OWNER_GO_ONLY=1: cannot write the ledger '$log'. Nothing was sent."; return 1; }
  _sqg_body="**Owner-only go ($class), asked in your quiet hours**: $reason"$'\n\n'"$_sqg_body"
  do_log "WARN a form to $human in his quiet hours ($win) sent with DESK_OWNER_GO_ONLY=1, class $class: $reason (logged in $log)"
}
