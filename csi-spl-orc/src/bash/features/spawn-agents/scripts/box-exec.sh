#!/usr/bin/env bash
# box-exec.sh — run an ALLOW-LISTED ./run action on ANOTHER machine of the
# fleet, through the spool hub relay (SPL-7994, owner HUM-10 t1 4fda43ba).
#
# Why: one box (the sender) must run named commands on another (the receiver,
# which polls), and the two cannot ssh each other. Messages already cross
# both ways through the hub relay, which binds each relayed `from` to the
# box that sent it, so a command rides one, as spawn-remote.sh does for a
# spawn. No new key, no bucket, and never a free shell.
#
# REQUEST (the sender):
#   box-exec.sh --box <box> [--from <ID>] [--to <ID>] [--wait <secs>] <NAME> [VAR=value ...]
#   NAME is a row of the receiver's allow-list; each VAR=value becomes one env
#   var of that row's action. --from defaults to SPOOL_AGENT_ID, else this
#   machine's LEASE_ORCH; --to (the receiver's mailbox) to this machine's
#   LEASE_ORCH. --wait (default BOX_EXEC_WAIT, 600 s) waits for the reply and
#   prints the output tail on stdout, the exit line on stderr; --wait 0 prints
#   "task <task_id>" and returns. Every request carries "expires: <epoch>"
#   (now + wait, or + BOX_EXEC_TTL, default 900 s, for --wait 0): the receiver
#   runs nothing after it.
#   Exit: 0 ran, exit 0; 2 usage; 3 the send failed; 4 refused (reason on
#   stderr); 5 no reply in time (stdout: `task <id>`); 6 ran, exit not 0.
#
# SERVE (the receiver, one tick; the box user's crontab runs it every minute,
# installed by do_spl_box_exec_install_cron):
#   box-exec.sh --serve
#   Scans the inbox AND archive of each id in BOX_EXEC_INBOX_IDS (default this
#   machine's LEASE_ORCH) for bodies opening with "exec-request v1", each
#   handled once (<root>/box-exec/seen, marked BEFORE the run: at most once).
#   Accepted ONLY from the fleet's orch lease holder (<root>/dispatch/lease.orch)
#   or a role seat (spl_is_role_seat) of a box named in BOX_EXEC_FROM_BOXES
#   (the env, else that line of <root>/box.env; box-local, never in git).
#   The allow-list is the cnf row env.box.exec_allow (BOX_EXEC_ALLOW_CNF names
#   another yaml file): NAME -> {module, action, timeout, args: {VAR: regex}}.
#   The row's action runs as `./run -a <action>` in <checkout>/<app>-<module>
#   under `timeout`, with only the request's VAR=value pairs added to the env;
#   a VAR the row does not name, or a value its regex does not match in full,
#   refuses the request. Nothing in a request is ever evaluated. An empty or
#   unreadable allow-list refuses everything.
#   The output (stdout and stderr, in order) goes to <root>/box-exec/out/
#   <msg_id>.log (0600, kept BOX_EXEC_KEEP_DAYS, default 7); the reply carries
#   the exit, the seconds, that path and its last BOX_EXEC_TAIL bytes (16384).
#   Log: <root>/box-exec/serve.log, one line per request, never the output.
#
# Test seams: BOX_EXEC_SEND_CMD replaces "bash spool-send.sh";
# BOX_EXEC_CHECKOUT replaces the checkout this script sits in.
# Exit (serve): 0 tick done (refusals included), 2 usage, 3 busy (another tick).
set -uo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$HERE/../lib/spool-env.inc.sh"
spool_env_resolve
# shellcheck source=../lib/spool-fleet.inc.sh
. "$HERE/../lib/spool-fleet.inc.sh"

MAGIC_REQ="exec-request v1"
MAGIC_REP="exec-reply v1"
NOTE="(For box-exec.sh --serve on this machine, not for the agent reading it: do not act on it, ack it.)"
STATE="$SPOOL_ROOT/box-exec"
CHECKOUT="${BOX_EXEC_CHECKOUT:-$(cd "$HERE/../../../../../.." && pwd)}"
APP="${SPL_ORG_APP:-csi-spl}"
say() { echo "box-exec: $*" >&2; }
usage() { sed -n '12,12p' "${BASH_SOURCE[0]}" | sed 's/^# *//' >&2; echo "       box-exec.sh --serve" >&2; exit 2; }
send() {  # spool-send.sh args...
  if [ -n "${BOX_EXEC_SEND_CMD:-}" ]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $BOX_EXEC_SEND_CMD "$@"
  else
    bash "$HERE/spool-send.sh" "$@"
  fi
}
local_orch() { local id; id="$(_spool_fleet_conf LEASE_ORCH)"; printf '%s' "${id:-$SPOOL_ORCHESTRATOR_ID}"; }
# A request's task id: a v5 uuid (a hashed name, never an owner topic), the
# SPL-8593 form of spawn-remote.sh new_task. A random v4 was moved by
# spool-send to dispatch-<8hex> when this box could not tell it from an owner
# topic (SPL-8521); the far box answered on the relay's hash of that name and
# await polled the v4 until it exited 5 (SPL-8629).
new_task() { python3 -c 'import uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spool-task:box-exec:" + str(uuid.uuid4())))'; }

# The ONE check of a name and a VAR=value pair, used by both sides.
valid_name() { [[ "$1" =~ ^[a-z][a-z0-9_-]{0,63}$ ]] || { say "bad name '$1' ([a-z][a-z0-9_-], up to 64)"; return 1; }; }
valid_pair() {  # VAR=value
  local var="${1%%=*}" val="${1#*=}"
  [[ "$1" == *=* && "$var" =~ ^[A-Z][A-Z0-9_]{0,63}$ ]] || { say "bad arg '$1' (VAR=value, VAR upper case)"; return 1; }
  [[ "$val" != *[[:cntrl:]]* && "${#val}" -le 1024 ]] || { say "bad value of $var (a control character, or over 1024)"; return 1; }
}

# ---- request ---------------------------------------------------------------
request() {
  local box="" from="${SPOOL_AGENT_ID:-}" to="" wait="${BOX_EXEC_WAIT:-600}" ttl="${BOX_EXEC_TTL:-900}"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --box|--from|--to|--wait) [ "$#" -ge 2 ] || usage
        case "$1" in --box) box="$2" ;; --from) from="$2" ;; --to) to="$2" ;; --wait) wait="$2" ;; esac; shift 2 ;;
      --) shift; break ;;
      -*) say "unknown option $1"; usage ;;
      *) break ;;
    esac
  done
  [ "$#" -ge 1 ] || usage
  local name="$1" p pairs=() tmp out rc task expires; shift
  [[ "$box" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { say "--box <box> is required"; usage; }
  [[ "$wait" =~ ^[0-9]+$ && "$ttl" =~ ^[1-9][0-9]*$ ]] || { say "--wait and BOX_EXEC_TTL must be seconds"; exit 2; }
  [ -n "$from" ] || from="$(local_orch)"
  [ -n "$to" ] || to="$(local_orch)"
  spl_is_participant_id "$from" && spl_is_participant_id "$to" || { say "bad --from '$from' or --to '$to'"; exit 2; }
  valid_name "$name" || exit 2
  for p in "$@"; do valid_pair "$p" || exit 2; pairs+=("arg: $p"); done
  expires=$(( $(date +%s) + ( wait > 0 ? wait : ttl ) ))
  tmp="$(mktemp)" || exit 3
  printf '%s\n' "$MAGIC_REQ" "$NOTE" "action: $name" "expires: $expires" ${pairs[@]+"${pairs[@]}"} "---" >"$tmp"
  task="$(new_task)" || { rm -f "$tmp"; exit 3; }
  out="$(send --from "$from" --to "$to@$box" --kind task --task "$task" --no-ask --no-poke --body-file "$tmp" 2>&1)"; rc=$?
  rm -f "$tmp"
  # 5 = delivered, no pane rang (the serve tick needs none)
  [ "$rc" -eq 0 ] || [ "$rc" -eq 5 ] || { say "the request did not leave (rc=$rc): $out"; exit 3; }
  if [ "$wait" = 0 ]; then echo "task $task"; return 0; fi
  await "$box" "$from" "$task" "$wait"
}

# Wait for TASK's reply in FROM's mailbox; print it and exit as its header says.
await() {  # BOX FROM TASK WAIT
  local end=$(( $(date +%s) + $4 )) b code
  until b="$(reply_body "$2" "$3")"; do
    [ "$(date +%s)" -lt "$end" ] || { say "no reply from $1 within $4 s (task $3); it may still come: spool tail --task $3"; printf 'task %s\n' "$3"; exit 5; }
    sleep "${BOX_EXEC_POLL:-5}"
  done
  [ "$(hdr "$b" status)" = ok ] || { say "refused by $1: $(hdr "$b" reason)"; exit 4; }
  code="$(hdr "$b" exit)"
  sed '1,/^---$/d' <<<"$b"
  say "$1 exit $code in $(hdr "$b" seconds) s, full output $(hdr "$b" output) on $1"
  [ "$code" = 0 ] || exit 6
}

# KEY: value of a body header (the lines before ---).
hdr() { sed -n '1,/^---$/p' <<<"$1" | sed -n "s/^$2: //p" | sed -n 1p; }

# One read of a message file: the role seat may ack it into archive/ between
# reads. Sets _M_MSG _M_FROM _M_TASK _M_BODY; rc 1 unreadable or a bad msg_id.
read_msg_fields() {  # INBOX_ID FILE
  local raw meta
  raw="$(cat -- "$2" 2>/dev/null)" || raw=""
  [ -n "$raw" ] || raw="$(cat -- "$SPOOL_ROOT/$1/archive/${2##*/}" 2>/dev/null)" || raw=""
  [ -n "$raw" ] || return 1
  meta="$(jq -r '[.msg_id // "", .from // "", .task_id // ""] | join("\u001f")' <<<"$raw" 2>/dev/null)" || return 1
  IFS=$'\x1f' read -r _M_MSG _M_FROM _M_TASK <<<"$meta"
  _M_BODY="$(jq -r '.body // ""' <<<"$raw" 2>/dev/null | sed '1{/^from_agent: /d}')"
  [[ "$_M_MSG" =~ ^[0-9A-Za-z-]{8,64}$ ]]
}

reply_body() {  # ID TASK
  local d f _M_MSG _M_FROM _M_TASK _M_BODY
  for d in "$SPOOL_ROOT/$1/inbox" "$SPOOL_ROOT/$1/archive"; do
    [ -d "$d" ] || continue
    while IFS= read -r f; do
      read_msg_fields "$1" "$f" || continue
      [ "$_M_TASK" = "$2" ] && [ "$(sed -n 1p <<<"$_M_BODY")" = "$MAGIC_REP" ] && { printf '%s' "$_M_BODY"; return 0; }
    done < <(LC_ALL=C find "$d" -maxdepth 1 -name '*.json' -exec grep -lF -- "$2" {} + 2>/dev/null)
  done
  return 1
}

# ---- serve -----------------------------------------------------------------
qualify() { case "$1" in *@*) printf '%s' "$1" ;; *) printf '%s@%s' "$1" "$(spool_fleet_box)" ;; esac; }

# The orch lease holder as <ID>@<box>, or "" (nobody).
orch_holder() {
  local f="$SPOOL_ROOT/dispatch/lease.orch" h=""
  if [ -r "$f" ]; then
    read -r h _ <"$f"
    case "$h" in none@*|unknown:*|'') return 0 ;; esac
  else
    h="$(_spool_fleet_conf LEASE_ORCH)"
  fi
  spl_is_participant_id "${h%@*}" || return 0
  qualify "$h"
}

# The boxes whose role seats may send, from the env, else this box's box.env.
from_boxes() {
  local v="${BOX_EXEC_FROM_BOXES-}"
  [ -n "$v" ] || v="$(sed -n "s/^BOX_EXEC_FROM_BOXES=[\"']\{0,1\}\([a-z0-9 -]*\).*/\1/p" "${SPOOL_BOX_ENV:-$SPOOL_ROOT/box.env}" 2>/dev/null | tail -1)"
  printf '%s' "$v"
}

# 0 when FROM may ask; else 1 with the reason in WHY.
sender_ok() {  # FROM
  local q b holder
  q="$(qualify "$1")" holder="$(orch_holder)"
  [ -n "$holder" ] && [ "$q" = "$holder" ] && return 0
  if spl_is_role_seat "$q"; then
    for b in $(from_boxes); do [ "${q##*@}" = "$b" ] && return 0; done
  fi
  WHY="only the fleet orch lease holder (${holder:-nobody}) or a role seat of a box in BOX_EXEC_FROM_BOXES ($(from_boxes)) may run commands here"
  return 1
}

log_line() {  # VERDICT MSG_ID FROM DETAIL
  printf '%s\t%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "$2" "$3" "$4" >>"$STATE/serve.log"
  say "$1 $2 from $3: $4"
}

reply() {  # INBOX_ID TO TASK STATUS LINES... [--- TAIL_FILE]
  local me="$1" to="$2" task="$3" st="$4" tmp rc; shift 4
  [ -n "$task" ] || { say "WARN reply to $to skipped: empty task"; return 0; }
  tmp="$(mktemp)" || return 0
  { printf '%s\n' "$MAGIC_REP" "status: $st"
    while [ "$#" -gt 0 ] && [ "$1" != --- ]; do printf '%s\n' "$1"; shift; done
    echo "---"
    [ "$#" -lt 2 ] || tail -c "${BOX_EXEC_TAIL:-16384}" -- "$2" | LC_ALL=C tr -d '\000-\010\013-\037\177'
  } >"$tmp"
  send --from "$me" --to "$to" --kind "$([ "$st" = ok ] && echo result || echo reject)" \
    --task "$task" --no-ask --body-file "$tmp" >/dev/null 2>&1; rc=$?
  rm -f "$tmp"
  [ "$rc" -eq 0 ] || [ "$rc" -eq 5 ] || say "WARN the reply to $to (task $task) did not leave (rc=$rc)"
}

# The allow-list row NAME as one compact JSON object, or "" (not listed).
allow_row() {  # NAME
  local f="${BOX_EXEC_ALLOW_CNF:-$CHECKOUT/$APP-cnf/$APP/all.env.yaml}"
  [ -r "$f" ] || return 0
  NAME="$1" yq -o=json -I=0 '.env.box.exec_allow[strenv(NAME)] // ""' "$f" 2>/dev/null | grep -v '^""$'
}

# Check a request against its row: set RUN_DIR RUN_ACTION RUN_TIMEOUT RUN_ENV,
# or return 1 with the reason in WHY.
check_request() {  # NAME BODY
  local row var val re p
  valid_name "$1" 2>/dev/null || { WHY="bad action name"; return 1; }
  row="$(allow_row "$1")"
  [ -n "$row" ] || { WHY="action '$1' is not on this box's allow-list"; return 1; }
  RUN_DIR="$CHECKOUT/$APP-$(jq -r '.module // ""' <<<"$row")"
  RUN_ACTION="$(jq -r '.action // ""' <<<"$row")" RUN_TIMEOUT="$(jq -r '.timeout // 300' <<<"$row")"
  [[ "$RUN_ACTION" =~ ^do_[a-z0-9_]+$ && "$RUN_TIMEOUT" =~ ^[1-9][0-9]{0,3}$ && -x "$RUN_DIR/run" ]] ||
    { WHY="allow-list row '$1' is broken (module, action do_*, timeout 1-9999 s)"; return 1; }
  RUN_ENV=()
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    valid_pair "$p" 2>/dev/null || { WHY="bad arg line"; return 1; }
    var="${p%%=*}" val="${p#*=}"
    re="$(VAR="$var" jq -r '.args[env.VAR] // ""' <<<"$row")"
    [ -n "$re" ] || { WHY="arg $var is not allowed for '$1'"; return 1; }
    [[ "$val" =~ ^(${re})$ ]] || { WHY="arg $var does not match its pattern"; return 1; }
    RUN_ENV+=("$p")
  done < <(sed -n '1,/^---$/p' <<<"$2" | sed -n 's/^arg: //p')
}

# 0 when the request's expiry is a number, not past, and at most a day ahead.
expiry_ok() { [[ "$1" =~ ^[0-9]+$ ]] && [ "$(date +%s)" -le "$1" ] && [ "$1" -le $(( $(date +%s) + 86400 )) ]; }

handle() {  # INBOX_ID FILE
  local me="$1" msg from task body name expires out t0 code WHY="" _M_MSG _M_FROM _M_TASK _M_BODY
  local RUN_DIR RUN_ACTION RUN_TIMEOUT RUN_ENV
  read_msg_fields "$me" "$2" || return 0
  msg="$_M_MSG" from="$_M_FROM" task="$_M_TASK" body="$_M_BODY"
  grep -qxF -- "$msg" "$STATE/seen" 2>/dev/null && return 0
  echo "$msg" >>"$STATE/seen"
  spl_is_participant_id "${from%@*}" || { log_line REFUSED "$msg" "$from" "sender is not an agent id"; return 0; }
  if ! sender_ok "$from"; then
    log_line REFUSED "$msg" "$from" "$WHY"; reply "$me" "$from" "$task" refused "reason: $WHY"; return 0
  fi
  name="$(hdr "$body" action)" expires="$(hdr "$body" expires)"
  if ! expiry_ok "$expires"; then
    log_line EXPIRED "$msg" "$from" "expires '$expires' is past, missing or over a day ahead"
    reply "$me" "$from" "$task" refused "reason: expired or no valid expiry ($expires)"; return 0
  fi
  if ! check_request "$name" "$body"; then
    log_line REJECTED "$msg" "$from" "$WHY"; reply "$me" "$from" "$task" refused "reason: $WHY"; return 0
  fi
  out="$STATE/out/$msg.log"
  : >"$out" && chmod 600 "$out"
  log_line RUNNING "$msg" "$from" "$name ($RUN_ACTION, ${#RUN_ENV[@]} args, timeout ${RUN_TIMEOUT}s)"
  t0="$(date +%s)"
  # DRY_RUN is stripped: a DRY_RUN=0 in the cron env or box.env must never turn a read-only row into a write.
  ( cd "$RUN_DIR" && exec env -u DRY_RUN ${RUN_ENV[@]+"${RUN_ENV[@]}"} timeout -k 10 "$RUN_TIMEOUT" ./run -a "$RUN_ACTION" ) </dev/null >"$out" 2>&1
  code=$?
  log_line DONE "$msg" "$from" "$name exit $code in $(( $(date +%s) - t0 ))s"
  reply "$me" "$from" "$task" ok "action: $name" "exit: $code" "seconds: $(( $(date +%s) - t0 ))" \
    "output: $out" "request: $msg" --- "$out"
}

serve() {
  PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
  mkdir -p "$STATE/out" && chmod 700 "$STATE/out" || exit 2
  exec 9>"$STATE/serve.lock"
  flock -n 9 || { say "another tick is running"; exit 3; }
  find "$STATE/out" -maxdepth 1 -name '*.log' -mtime +"${BOX_EXEC_KEEP_DAYS:-7}" -delete 2>/dev/null
  local ids="${BOX_EXEC_INBOX_IDS:-$(local_orch)}" me d f
  for me in $ids; do
    spl_is_participant_id "$me" || continue
    for d in "$SPOOL_ROOT/$me/inbox" "$SPOOL_ROOT/$me/archive"; do
      [ -d "$d" ] || continue
      # a day back is enough: no request is valid for longer than a day
      while IFS= read -r f; do
        [ -n "$f" ] || continue
        [ "$(jq -r '.body // ""' "$f" 2>/dev/null | sed '1{/^from_agent: /d}' | sed -n 1p)" = "$MAGIC_REQ" ] || continue
        handle "$me" "$f" </dev/null
      done < <(find "$d" -maxdepth 1 -name '*.json' -mmin -1440 -print0 2>/dev/null |
               xargs -0 -r grep -lF -e "$MAGIC_REQ" 2>/dev/null | sort)
    done
  done
  return 0
}

case "${1:-}" in
  --serve) [ "$#" -eq 1 ] || usage; serve ;;
  ""|-h|--help) usage ;;
  *) request "$@" ;;
esac
