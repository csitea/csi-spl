#!/bin/bash
#------------------------------------------------------------------------------
# @description The owner's poll answer gets an immediate acknowledgement (spec
# @description 157 Rule 5, row B3, SPL-4093; owner HUM-10, t1 99ffa592 msg
# @description a99676b7: "What could be automated to be done without any
# @description intelligence?"). A pick in a WUI poll posts a fixed two-line
# @description body (csi-spl-wui/src/utils/poll.mjs answerBody):
# @description   Poll: <poll msg uuid>
# @description   Answer[ <n>]: <keys>[ — <option text>]
# @description This action, on the machine that holds the dispatch lease, reads
# @description the desk spools of every dispatcher seat of this machine (the
# @description holder's and, SPL-8364, the seats the lease moves between: an
# @description answer lands with the seat that posted the poll; every workspace
# @description the holder is seated in, inbox and archive), and for each such
# @description answer from a person (HUM-<n>) newer
# @description than POLL_ACK_MAX_AGE minutes and at least ACK_DEFER_S seconds
# @description old (cnf env.box.desk_ack_defer_s; SPL-5514: a younger answer is
# @description left for a later run, so an agent reply inside the window means
# @description no ack line at all; 37 of 54 such lines in the week to
# @description 2026-11-14 had an answer within 5 min, c-518's count):
# @description   1. skips it when $SPOOL_ROOT/dispatch/automation.log already
# @description      has a poll-ack line for its msg_id (a vote seen once is
# @description      acknowledged once), or another answer in the same topic
# @description      was acknowledged in this run
# @description   2. reads the topic from the hub (hub-tail --with-channel) and
# @description      skips it when the topic cannot be read (a closed or unknown
# @description      topic), when the topic holds no poll message with that id
# @description      from a dispatcher seat (the holder, master or failover, any
# @description      vendor letter): a poll another agent posted is that agent's
# @description      to answer (SPL-4305), when an agent posted in the
# @description      topic after the answer (already answered), or when the
# @description      topic is in a sole-seat channel whose seat is not the
# @description      holder (the box map channel-rules.tsv column 6, read by
# @description      cr_sole_seat; owner rule: only that seat posts there).
# @description      Fail closed: a map that cannot be read, or a map while the
# @description      spool binary cannot say the topic's channel, acks nothing
# @description      hub-tail serves only what the holder's desk box holds
# @description      (measured 2026-10-28, csitea topic 26a21b5a: the box held
# @description      the owner's answers, not the poll another box posted). So
# @description      a poll posted from another box's desk fails the poll check
# @description      (no ack: closed, never a wrong post), and a reply another
# @description      box posted is not seen by the already-answered check
# @description      (the sole-seat and author checks above close the case of
# @description      2026-10-30, a dedicated seat's poll on another box).
# @description   3. posts `**In progress**: noted (answer <keys>, <HH:MM:SSZ>).`
# @description      into the topic through do_spl_desk_reply as the holder
# @description      (how-to-post.md rule 15: noted, never "acting on A"; the
# @description      time keeps two acks to one person distinct for the hub's
# @description      24 h duplicate guard)
# @description   4. wakes the holder with a spool note on task
# @description      dispatch-<topic8>, so the model acts on the answer
# @description   5. appends one line to $SPOOL_ROOT/dispatch/automation.log
# @description      (spec 157 5.1.3): time, msg id, action, actor, topic, poll,
# @description      keys and the reply / wake exit codes
# @description A non-person vote, a body that is not the poll answer format and
# @description an answer older than the window are ignored (no post, rc 0).
# @description Nothing happens (rc 0) when no live holder is on this machine:
# @description the lease (LEASE_CMD=show do_spl_dispatch_lease, read only) is
# @description none, stale (older than LEASE_STALE s) or held on another box.
# @description A reply the hub or a desk gate refuses (exit 6..9) is logged as
# @description refused and not tried again; any other failure is retried on
# @description the next run. Lease files (spl-dispatch-lease*) are never
# @description written. Dry run unless DRY_RUN=0: it prints the PLAN lines.
# @description The cron line: do_spl_desk_poll_ack_install_cron.
# @param ENV (optional) - dev or prd; default lease.conf LEASE_ENV, else prd
# @param POLL_ACK_MAX_AGE (optional) - minutes; older answers are ignored, default 30
# @param ACK_DEFER_S (optional) - replaces cnf env.box.desk_ack_defer_s; younger answers wait (0 = ack at once)
# @param POLL_ACK_FROM (optional) - the wake note's sender, default lease.conf LEASE_ORCH, else role seat 1
# @param POLL_ACK_SEND (optional) - the sender script, default spawn-agents/scripts/spool-send.sh (tests)
# @param DESK_BOX (optional) - the desk box, default lease.conf LEASE_DESK_BOX, else this machine's desk box
# @param SPOOL_CHANNEL_RULES_MAP (optional) - default <SPOOL_ROOT>/channel-rules.tsv, the box map whose column 6 is a channel's sole seat
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_desk_poll_ack
# @example DRY_RUN=0 ./run -a do_spl_desk_poll_ack
# @example POLL_ACK_MAX_AGE=120 ./run -a do_spl_desk_poll_ack
#------------------------------------------------------------------------------
do_spl_desk_poll_ack() {
  do_require_bin python3 || return 1
  local max="${POLL_ACK_MAX_AGE:-30}" dry="${DRY_RUN:-1}"
  [[ "$max" =~ ^[1-9][0-9]*$ ]] || { do_log "FATAL POLL_ACK_MAX_AGE must be minutes (a positive integer), got: '$max'"; return 1; }
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  spl_lease_init ro || return 1
  spl_lease_conf
  ENV="${ENV:-${LEASE_ENV:-prd}}"
  [[ "$ENV" =~ ^(dev|prd)$ ]] || { do_log "FATAL ENV must be dev or prd, got: '$ENV'"; return 1; }
  local agent box
  agent="$(_spl_poll_ack_holder)" || return 0
  box="${DESK_BOX:-${LEASE_DESK_BOX:-$(spl_desk_box_default)}}"
  do_spl_desk_cnf || return 1
  # The scan walks the desk roots this user can enter, so a box-user run sees
  # no moved workspace (sat 2026-11-07: "4 workspace(s) read" of 12). Once the
  # fleet desk has moved, every live desk is its owner's: scan as that user.
  local hop_to
  if [[ -n "${LEASE_TENANT:-}" ]] && hop_to="$(spl_desk_action_hop_to "$LEASE_TENANT" "$box")"; then
    spl_desk_action_hop do_spl_desk_poll_ack "$hop_to" "$LEASE_TENANT" "$box" "$agent" POLL_ACK_MAX_AGE POLL_ACK_FROM POLL_ACK_SEND SPOOL_CHANNEL_RULES_MAP ACK_DEFER_S POLL_ACK_NOW; return $?
  fi
  local log="$LEASE_DIR/automation.log"
  if [[ "$dry" == 0 ]]; then
    if ! { mkdir -p "$LEASE_DIR" && touch "$log"; }; then do_log "FATAL cannot write $log"; return 1; fi
    exec 7>"$LEASE_DIR/poll-ack.lock"
    flock -n 7 || { do_log "INFO another poll ack run holds $LEASE_DIR/poll-ack.lock - skipped"; return 0; }
  fi
  local -a seats
  local spool tenant rows tenant_n=0 seen=" " n=0 msg task from ts poll keys defer
  declare -F spl_take_defer_s >/dev/null || source "$PROJ_PATH/src/bash/run/spl-take.func.sh"
  defer="$(spl_take_defer_s)"
  while IFS= read -r -u 9 spool; do
    [[ -d "$spool" ]] || continue
    tenant="${spool%/"$box"/spool/"$agent"}"; tenant="${tenant##*/}"
    spl_test_workspace "$tenant" && continue
    tenant_n=$((tenant_n + 1))
    mapfile -t seats < <(spl_dispatch_seat_spools "${spool%/*}" "$agent")
    rows="$(_spl_poll_ack_scan "$max" "${seats[@]}")" || { do_log "WARN could not read $spool"; continue; }
    while IFS=$'\t' read -r msg task from ts poll keys; do
      [[ -n "$msg" ]] || continue
      if grep -q " poll-ack $msg " "$log" 2>/dev/null; then continue; fi
      [[ "$seen" == *" $tenant/$task "* ]] && { do_log "INFO msg $msg: topic $task already acknowledged in this run"; continue; }
      _spl_poll_ack_due "$ts" "$defer" ||
        { do_log "INFO msg $msg: answered at $ts, under ${defer}s ago: a later run acks it unless an agent answers first"; continue; }
      _spl_poll_ack_one "$tenant" "$box" "$agent" "$msg" "$task" "$from" "$ts" "$poll" "$keys" "$log" "$dry" &&
        { seen+="$tenant/$task "; n=$((n + 1)); }
    done <<<"$rows"
  done 9< <(spl_desk_glob "*/$box/spool/$agent")
  do_log "OK poll ack: holder $agent on $box, $tenant_n workspace(s) read, $n answer(s) acknowledged$([[ "$dry" == 1 ]] && echo ' (DRY_RUN: planned, nothing sent)')"
}

# spl_dispatch_seat_ids <holder>: every id the dispatch lease can be held as,
# one per line, the holder first: role seats 2 and 3 and the holder's own in
# every vendor letter, and the master and failover of lease.conf.
spl_dispatch_seat_ids() {
  { printf '%s\n' "$1"; spl_role_seat_ids "$1"; spl_role_seat_ids "$(spl_role_seat 2)"; spl_role_seat_ids "$(spl_role_seat 3)"
    printf '%s\n' "${LEASE_MASTER:-}" "${LEASE_FAILOVER:-}"; } | awk 'NF && !s[$0]++'
}

# spl_dispatch_seat_spools <desk spool root> <holder>: the dirs of those seats
# on this desk box, one per line. An answer to a dispatcher's post lands with
# the seat that posted it, which need not hold the lease any more (SPL-8364).
spl_dispatch_seat_spools() {
  local id
  while IFS= read -r id; do
    [[ -d "$1/$id" ]] && printf '%s\n' "$1/$id"
  done < <(spl_dispatch_seat_ids "$2")
  return 0
}

# _spl_poll_ack_due <answer ts> <defer s>: 0 when the answer is at least
# <defer s> old (POLL_ACK_NOW pins the clock, tests); 1 = not yet.
_spl_poll_ack_due() {
  local at now
  (( ${2:-0} > 0 )) || return 0
  at="$(date -u -d "$1" +%s 2>/dev/null)" || return 0
  now="$(date -u -d "${POLL_ACK_NOW:-now}" +%s)"
  (( now - at >= $2 ))
}

# _spl_poll_ack_holder: the bare id of the dispatch lease holder when it is
# live and on this machine; 1 (with an INFO on stderr: stdout is the id)
# otherwise. Reads the lease only through `LEASE_CMD=show
# do_spl_dispatch_lease` ("<holder> <age-seconds>").
_spl_poll_ack_holder() {
  local show age
  show="$(LEASE_CMD=show do_spl_dispatch_lease 2>/dev/null)" || { do_log "INFO the dispatch lease cannot be read: nothing to do" >&2; return 1; }
  read -r LH age <<<"$show"
  if [[ -z "$LH" || "$LH" == none || ! "$age" =~ ^[0-9]+$ ]] || (( age > LEASE_STALE )); then
    do_log "INFO no live dispatch lease holder (${show:-empty}): nothing to do" >&2; return 1
  fi
  if spl_lease_remote; then
    do_log "INFO the dispatch lease is held by $LH, on another machine: its machine acknowledges" >&2; return 1
  fi
  spl_lease_holder_id
}

# _spl_poll_ack_scan <max age minutes> <spool dir>...: one TSV row per poll
# answer from a person in <spool dir>/{inbox,archive} newer than the window,
# oldest first: msg_id task_id from ts poll_id keys. A message that several
# dirs hold is one row. The file name opens with its delivery
# time, so older files are never opened. POLL_ACK_NOW pins the clock (tests).
_spl_poll_ack_scan() {
  python3 - "${POLL_ACK_NOW:-}" "$@" <<'EOF_PY'
import datetime as dt, json, os, re, sys
now, mins, spools = sys.argv[1], int(sys.argv[2]), sys.argv[3:]
now = dt.datetime.strptime(now, "%Y-%m-%dT%H:%M:%SZ") if now else dt.datetime.now(dt.timezone.utc).replace(tzinfo=None)
cut = now - dt.timedelta(minutes=mins)
UUID = r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}"
POLL = re.compile(r"^Poll:\s*(" + UUID + r")\s*$")
ANSWER = re.compile(r"^Answer(?:\s+[0-9]+)?:\s+([A-Za-z0-9,]+)")
rows = []
for d in [os.path.join(s, sub) for s in spools for sub in ("inbox", "archive")]:
    try:
        names = os.listdir(d)
    except OSError:
        continue
    for n in names:
        if not n.endswith(".json") or n[:16] < cut.strftime("%Y%m%dT%H%M%SZ"):
            continue
        try:
            with open(os.path.join(d, n)) as f:
                m = json.load(f)
            ts = dt.datetime.strptime(str(m.get("ts", ""))[:19], "%Y-%m-%dT%H:%M:%S")
        except (OSError, ValueError, TypeError, AttributeError):
            continue
        lines = str(m.get("body", "")).split("\n")
        p = POLL.match(lines[0])
        keys = [a.group(1) for a in map(ANSWER.match, lines[1:]) if a]
        frm, task, mid = str(m.get("from", "")), str(m.get("task_id", "")), str(m.get("msg_id", ""))
        if not (p and keys and re.fullmatch(r"HUM-[0-9]+", frm) and ts >= cut):
            continue
        if re.fullmatch(UUID, task) and re.fullmatch(UUID, mid):
            rows.append((str(m["ts"]), mid, task, frm, p.group(1), "/".join(keys)))
for r in sorted(set(rows)):
    print("\t".join((r[1], r[2], r[3], r[0], r[4], r[5])))
EOF_PY
}

# _spl_poll_ack_topic <poll id> <answer ts> <authors>, the topic's hub-tail
# NDJSON on stdin: "ok" when one of <authors> (space separated bare ids)
# posted that poll in the topic and no agent posted after the answer;
# "answered", "acked" (only ack lines after it: a take line or a "noted"
# line, SPL-5514: an ack is not an answer, and a second ack is noise),
# "other <id>" (another agent's poll) or "nopoll" otherwise. A person is
# HUM-, RSP- or GST-; every other sender is an agent. A post to another
# agent (a relay) answers nobody.
_spl_poll_ack_topic() {
  python3 -c '
import json, re, sys
poll, ts, authors = sys.argv[1], sys.argv[2], sys.argv[3].split()
people = ("HUM-", "RSP-", "GST-")
ACK = re.compile(r"^(Taken by .*: .* I post the result here\.|\*\*In progress\*\*: noted \(.*\)\.)$", re.S)
found = answered = acked = False
other = ""
for line in sys.stdin:
    try:
        m = json.loads(line)
    except ValueError:
        continue
    if not isinstance(m, dict) or str(m.get("from", "")).startswith(people):
        continue
    if m.get("msg_id") == poll and "```poll" in str(m.get("body", "")):
        frm = str(m.get("from", "")).split("@")[0]
        if frm in authors:
            found = True
        else:
            other = frm
    to = str(m.get("to", "")).split("@")[0]
    if str(m.get("ts", "")) > ts and (to in ("", "ALL-0") or to.startswith(people)):
        if ACK.match(str(m.get("body", ""))):
            acked = True
        else:
            answered = True
print("answered" if answered else "acked" if acked and found else "ok" if found else "other " + other if other else "nopoll")' "$1" "$2" "$3"
}

# _spl_poll_ack_authors <agent>: the ids whose poll the holder acknowledges,
# space separated: every dispatcher seat. The lease moves between them, so a
# poll of the holder before this one is this holder's to answer (SPL-8364).
_spl_poll_ack_authors() { spl_dispatch_seat_ids "$1" | tr '\n' ' '; }

# _spl_poll_ack_sole <tenant> <agent> <channel known 0|1>, the topic's
# hub-tail --with-channel NDJSON on stdin: prints why the holder must not
# post in the topic and returns 0; 1 = no sole seat stands in the way. Every
# channel the topic touches is checked (cr_sole_seat, the box map column 6).
# Fail closed: a map that cannot be read, or a map while the channel is not
# known (a spool binary without --with-channel).
_spl_poll_ack_sole() {
  local tenant="$1" agent="$2" known="$3" ch seat rc
  declare -F cr_sole_seat >/dev/null ||
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/channel-rules.inc.sh" ||
    { echo "the channel rules lib cannot be read"; return 0; }
  [[ -e "$(cr_map)" ]] || return 1
  [[ "$known" == 1 ]] || { echo "the spool binary cannot say the topic's channel while $(cr_map) exists"; return 0; }
  while IFS= read -r ch; do
    [[ -n "$ch" ]] || continue
    rc=0; seat="$(cr_sole_seat "$tenant" "$ch" 2>/dev/null)" || rc=$?
    (( rc == 2 )) && { echo "cannot tell the sole seat of #$ch"; return 0; }
    (( rc == 0 )) && ! spl_desk_lease_is "$agent" "$seat" "$LEASE_DIR" && { echo "#$ch is a sole-seat channel: only $seat posts there"; return 0; }
  done < <(python3 -c '
import json, sys
seen = set()
for line in sys.stdin:
    try:
        m = json.loads(line)
    except ValueError:
        continue
    c = m.get("channel") if isinstance(m, dict) else None
    if isinstance(c, str) and c.lstrip("#").lower() and c.lstrip("#").lower() not in seen:
        seen.add(c.lstrip("#").lower())
        print(c.lstrip("#").lower())')
  return 1
}

# _spl_poll_ack_tail <dir> <box> <tenant> <task>: the topic's NDJSON with each
# line's channel (hub-tail --with-channel); a spool binary that lacks the flag
# is asked with plain --json. Sets the caller's tail and known (1 = channels
# on the lines). 1 when the topic cannot be read.
_spl_poll_ack_tail() {
  local out rc=0
  out="$(spl_desk_spool "$1" "$2" "$3" "$SPL_HUB_URL" -- hub-tail --task "$4" --with-channel 2>&1)" || rc=$?
  if (( rc != 0 )) && grep -q 'flag provided but not defined: -with-channel' <<<"$out"; then
    rc=0; known=0
    out="$(spl_desk_spool "$1" "$2" "$3" "$SPL_HUB_URL" -- hub-tail --task "$4" --json 2>/dev/null)" || rc=$?
  else
    known=1
  fi
  (( rc == 0 )) && [[ -n "$out" ]] || return 1
  tail="$out"
}

# _spl_poll_ack_one <tenant> <box> <agent> <msg> <task> <from> <ts> <poll>
# <keys> <log> <dry>: the topic checks, the reply, the wake, the log line.
# 0 when the answer was acknowledged (or, dry, would be); 1 otherwise.
_spl_poll_ack_one() {
  local tenant="$1" box="$2" agent="$3" msg="$4" task="$5" from="$6" ts="$7" poll="$8" keys="$9" log="${10}" dry="${11}"
  local d tail="" known=0 verdict why body rc=0 wrc=0 outcome=sent
  d="$(spl_desk_dir "$tenant" "$box")" || [[ $? -eq 1 ]] || return 1
  # the desk's spool binary, found (or built) once, at the first answer
  [[ -n "${SPL_SPOOL:-}" ]] || spl_host_spool || return 1
  if ! _spl_poll_ack_tail "$d" "$box" "$tenant" "$task"; then
    do_log "INFO msg $msg: topic $task cannot be read from $box (closed or unknown): not acknowledged"; return 1
  fi
  verdict="$(_spl_poll_ack_topic "$poll" "$ts" "$(_spl_poll_ack_authors "$agent")" <<<"$tail")"
  case "$verdict" in
    ok) ;;
    answered) do_log "INFO msg $msg: an agent already posted in topic $task after the answer"; return 1 ;;
    acked) [[ "$dry" == 1 ]] && { echo "PLAN $tenant topic $task: an ack line already follows $from's vote $msg: no second line, wakes $agent"; return 0; }
      _spl_poll_ack_wake "$agent" "$tenant" "$task" "$from" "$msg" "$poll" "$keys" acked || wrc=$?
      printf '%s poll-ack %s action=acked actor=%s@%s tenant=%s topic=%s poll=%s from=%s keys=%s reply_rc=- wake_rc=%s\n' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$msg" "$agent" "$box" "$tenant" "$task" "$poll" "$from" "$keys" "$wrc" >>"$log"
      do_log "OK msg $msg: an ack line already follows the answer in topic $task: no second line, $agent woken"; return 0 ;;
    other*) do_log "INFO msg $msg: poll $poll in topic $task was posted by ${verdict#other }, not by $agent: its poster answers it, not acknowledged"; return 1 ;;
    *) do_log "INFO msg $msg: topic $task holds no poll $poll from an agent: not acknowledged"; return 1 ;;
  esac
  if why="$(_spl_poll_ack_sole "$tenant" "$agent" "$known" <<<"$tail")"; then
    do_log "INFO msg $msg: topic $task: $why: not acknowledged"; return 1
  fi
  body="**In progress**: noted (answer ${keys//\//, }, {{NOW_UTC}})."
  if [[ "$dry" == 1 ]]; then
    echo "PLAN $tenant topic $task: $agent answers $from's vote $msg (poll $poll, answer $keys) with '$body', then wakes $agent"
    return 0
  fi
  ( ENV="$ENV" TENANT_ID="$tenant" DESK_BOX="$box" DESK_AGENT="$agent" DESK_TASK="$task" DESK_TO="$from" \
    DESK_KIND=note DESK_BODY="$body" DESK_BODY_FILE='' DESK_ACK=0 DRY_RUN=0 do_spl_desk_reply ) || rc=$?
  if (( rc >= 6 && rc <= 9 )); then outcome=refused
  elif (( rc != 0 )); then do_log "WARN msg $msg: the reply in topic $task failed (rc $rc); the next run tries again"; return 1; fi
  [[ "$outcome" == sent ]] && { _spl_poll_ack_wake "$agent" "$tenant" "$task" "$from" "$msg" "$poll" "$keys" || wrc=$?; }
  printf '%s poll-ack %s action=%s actor=%s@%s tenant=%s topic=%s poll=%s from=%s keys=%s reply_rc=%s wake_rc=%s\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$msg" "$outcome" "$agent" "$box" "$tenant" "$task" "$poll" "$from" "$keys" "$rc" "$wrc" >>"$log"
  [[ "$outcome" == sent ]] || { do_log "WARN msg $msg: the desk refused the acknowledgement (rc $rc); logged, not tried again"; return 1; }
  do_log "OK msg $msg: $agent acknowledged $from's poll answer $keys in topic $task"
}

# _spl_poll_ack_wake <agent> <tenant> <task> <from> <msg> <poll> <keys>
# [acked]: a spool note to the holder on task dispatch-<topic8> (never the
# owner topic's own id: that would show in the owner's topic). acked: the
# desk posted nothing, an ack line was already there.
_spl_poll_ack_wake() {
  local send="${POLL_ACK_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  local who="${POLL_ACK_FROM:-${LEASE_ORCH:-$(spl_role_seat 1)}}"
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" bash "$send" --from "$who" --to "$1" --kind note --task "dispatch-${3:0:8}" \
    --body "$4 answered poll $6 with $7 (msg $5, $2 topic $3). $([[ "${8:-}" == acked ]] && echo 'An ack line is already in the topic, the desk posted none.' || echo 'The desk posted **In progress**: noted.') Act on the answer now." \
    >/dev/null 2>&1 7>&- 8>&- 9>&- || { do_log "WARN could not wake $1 about msg $5"; return 1; }
}
