#!/bin/bash
#------------------------------------------------------------------------------
# @description Mail the month's receipts (SPL-7348, spec 125): every photo or
# @description PDF attached in the channel topic "<YYYY-MM> kuitit" that this
# @description box has not mailed yet goes, one mail per file, to the receipts
# @description inbox, from the sender that inbox accepts. MANUAL only: no cron,
# @description no timer. Steps:
# @description   1. the topic of the month (RECEIPTS_MONTH, default the UTC
# @description      month), found by its subject in the channel through a desk
# @description      seated on DESK_BOX; none yet: DRY_RUN=0 posts it, so the
# @description      first run of a new month opens the month
# @description   2. `spool hub-tail` of the topic: each blob attachment with a
# @description      receipt extension (pdf, jpg, jpeg, png, heic, heif, webp)
# @description      whose sha256 is not in the ledger is new; the same sha
# @description      posted twice is mailed once
# @description   3. DRY_RUN=0: fetch it, check its sha256, mail it over SMTP
# @description      (STARTTLS) with its post's text as the description, add a
# @description      ledger row
# @description   4. DRY_RUN=0: one reply in the topic per run: file name, short
# @description      sha256, sent time, and the month's total
# @description The recipient, the sender, the SMTP host, port, user and the
# @description password FILE come from the env or the box-local file
# @description RECEIPTS_CNF_FILE (KEY=value lines, mode 0600, never in git);
# @description the env wins. DRY_RUN=0 refuses, before any hub call, while one
# @description is missing. No address, password or receipt text is logged or
# @description posted. The ledger (RECEIPTS_LEDGER, outside git) holds one row
# @description per mailed file: sha256, month, sent time, name, msg id, mail id.
# @description DRY_RUN=1 (default) reads the topic and lists what it would mail.
# @param ENV (required) - dev or prd, or self (a self-hosted hub: do_spl_desk_cnf)
# @param TENANT_ID (optional) - the workspace of the channel; or in RECEIPTS_CNF_FILE
# @param RECEIPTS_CHANNEL (optional) - the channel, e.g. laskut; or in RECEIPTS_CNF_FILE
# @param DESK_AGENT (optional) - the desk agent the hub reads and posts as; or in RECEIPTS_CNF_FILE
# @param DESK_BOX (optional) - default SPOOL_DESK_BOX of box.env, else box-desk; or in RECEIPTS_CNF_FILE
# @param RECEIPTS_MONTH (optional) - YYYY-MM, default the current UTC month
# @param RECEIPTS_CNF_FILE (optional) - default $HOME/.config/csi-spl/receipts-mail.env
# @param RECEIPTS_LEDGER (optional) - default $HOME/.local/state/csi-spl/receipts-mail.tsv
# @param RECEIPTS_MAIL_TO (optional) - the receipts inbox; needed with DRY_RUN=0
# @param RECEIPTS_MAIL_FROM (optional) - the sender the inbox accepts; needed with DRY_RUN=0
# @param RECEIPTS_SMTP_HOST (optional) - the SMTP submission host; needed with DRY_RUN=0
# @param RECEIPTS_SMTP_PORT (optional) - default 587 (STARTTLS)
# @param RECEIPTS_SMTP_USER (optional) - the SMTP login; needed with DRY_RUN=0
# @param RECEIPTS_SMTP_PASSWORD_FILE (optional) - a 0600 file holding the SMTP password; needed with DRY_RUN=0
# @param MAIL_MAX_BYTES (optional) - cap on one mail, default 10485760 (10 MB)
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=prd ./run -a do_spl_receipts_mail
# @example ENV=prd DRY_RUN=0 ./run -a do_spl_receipts_mail
# @example ENV=prd RECEIPTS_MONTH=2026-11 ./run -a do_spl_receipts_mail
#------------------------------------------------------------------------------
do_spl_receipts_mail() {
  local dry=1 cnf="${RECEIPTS_CNF_FILE:-$HOME/.config/csi-spl/receipts-mail.env}"
  _spl_rcpt_load_cnf "$cnf" || return 1
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  local month="${RECEIPTS_MONTH:-$(date -u +%Y-%m)}" channel="${RECEIPTS_CHANNEL:-}"
  [[ "$month" =~ ^[0-9]{4}-(0[1-9]|1[0-2])$ ]] || { do_log "FATAL RECEIPTS_MONTH must be YYYY-MM, got: '$month'"; return 1; }
  channel="${channel#\#}"
  [[ "$channel" =~ ^[a-z0-9][a-z0-9-]{0,63}$ ]] ||
    { do_log "FATAL RECEIPTS_CHANNEL must be a channel id like laskut, got: '${RECEIPTS_CHANNEL:-}' (env or $cnf)"; return 1; }
  local max="${MAIL_MAX_BYTES:-10485760}"
  [[ "$max" =~ ^[1-9][0-9]*$ ]] || { do_log "FATAL MAIL_MAX_BYTES '$max' is not a positive byte count"; return 1; }
  _spl_rcpt_mail_ready "$dry" "$cnf" || return 1
  do_require_bin python3 yq curl sha256sum flock || return 1
  do_spl_desk_cnf || return 1
  local tenant="${TENANT_ID:-}" box="${DESK_BOX:-$(spl_desk_box_default)}" agent="${DESK_AGENT:-}" d
  spl_desk_validate "$tenant" "$box" "$agent" || return 1
  d="$(spl_desk_dir "$tenant" "$box")" || [[ $? -eq 1 ]] || return 1
  [[ -d "$d/spool/$agent" ]] || { do_log "FATAL no desk for $agent on $box in $tenant: run do_spl_desk_up first ($d)"; return 1; }
  spl_host_spool || return 1
  local ledger="${RECEIPTS_LEDGER:-$HOME/.local/state/csi-spl/receipts-mail.tsv}" w lk rc=0
  w="$(mktemp -d)" && chmod 700 "$w" || return 1
  # shellcheck disable=SC2064
  trap "rm -rf '$w'; trap - RETURN" RETURN
  if (( dry )); then
    [[ -e "$ledger" ]] || { ledger="$w/ledger.tsv"; : >"$ledger"; }
    _spl_rcpt_run "$d" "$box" "$tenant" "$agent" "$channel" "$month" "$ledger" "$w" "$dry" "$max"
    return
  fi
  (umask 077 && mkdir -p "$(dirname "$ledger")" && touch "$ledger") && chmod 600 "$ledger" || return 1
  exec {lk}>>"$ledger.lock" || return 1
  flock -n "$lk" || { exec {lk}>&-; do_log "FATAL another receipts run holds $ledger.lock"; return 1; }
  _spl_rcpt_run "$d" "$box" "$tenant" "$agent" "$channel" "$month" "$ledger" "$w" "$dry" "$max" || rc=$?
  exec {lk}>&-
  return $rc
}

# _spl_rcpt_run <desk dir> <box> <tenant> <agent> <channel> <month> <ledger>
#   <work dir> <dry> <max>: steps 1-4 of the header. Stops at the first file
#   that fails; the ledger holds the ones before it, so a re-run continues.
_spl_rcpt_run() {
  local d="$1" box="$2" tenant="$3" agent="$4" channel="$5" month="$6" ledger="$7" w="$8" dry="$9" max="${10}"
  local subject="$month kuitit" topic
  topic="$(_spl_rcpt_find_topic "$d" "$box" "$tenant" "$agent" "$channel" "$subject" "$w")" || return 1
  if [[ -z "$topic" ]]; then
    _spl_rcpt_open_month "$d" "$box" "$tenant" "$agent" "$channel" "$subject" "$dry"
    return
  fi
  spl_desk_spool "$d" "$box" "$tenant" "$SPL_HUB_URL" -- hub-tail --task "$topic" --json >"$w/tail.ndjson" 2>"$w/tail.err" ||
    { do_log "FATAL hub-tail $topic in $tenant: $(head -c 500 "$w/tail.err")"; return 1; }
  _spl_rcpt_plan "$w/tail.ndjson" "$ledger" >"$w/plan.tsv" || { do_log "FATAL cannot read the topic $topic"; return 1; }
  local n fid name msg sent=0 lines="" total
  n="$(grep -c . "$w/plan.tsv")"
  do_log "INFO topic '$subject' ($topic) in #$channel: $n new receipt file(s) to mail"
  while IFS=$'\t' read -r fid name msg; do
    [[ -n "$fid" ]] || continue
    if (( dry )); then do_log "INFO DRY_RUN would mail $name sha256 ${fid:0:12}"; continue; fi
    _spl_rcpt_send_one "$d" "$box" "$tenant" "$fid" "$name" "$msg" "$month" "$ledger" "$w" "$max" || break
    sent=$((sent + 1)); lines+="- $name · sha256 \`${fid:0:12}\` · $(tail -n 1 "$ledger" | cut -f3)"$'\n'
  done <"$w/plan.tsv"
  total="$(awk -F'\t' -v m="$month" '$2 == m' "$ledger" | wc -l)"
  if (( sent > 0 )); then
    _spl_rcpt_post_back "$d" "$box" "$tenant" "$agent" "$channel" "$topic" "$month $sent $total" "$lines" || return 1
  fi
  printf '{"month":"%s","topic":"%s","new":%s,"sent":%s,"month_total":%s,"dry_run":%s}\n' \
    "$month" "$topic" "$n" "$sent" "$total" "$dry"
  if (( dry )); then do_log "OK DRY_RUN nothing was mailed. Re-run with DRY_RUN=0."; return 0; fi
  (( sent == n )) || { do_log "FATAL mailed $sent of $n: re-run once the cause above is fixed (the ledger skips the mailed ones)"; return 1; }
  do_log "OK mailed $sent receipt file(s); $total in the ledger for $month"
}

# _spl_rcpt_load_cnf <file>: KEY=value lines of the box-local file, for the
# keys this action reads; an env var already set wins. The file is optional,
# but when present it must be mode 0600 (it names addresses). It is parsed,
# never sourced.
_spl_rcpt_load_cnf() {
  local f="$1" k v
  [[ -e "$f" ]] || return 0
  [[ -f "$f" && -r "$f" ]] || { do_log "FATAL RECEIPTS_CNF_FILE is not a readable file: $f"; return 1; }
  [[ "$(stat -c %a "$f")" == 600 && "$(stat -c %U "$f")" == "$(id -un)" ]] ||
    { do_log "FATAL $f must be mode 0600 and owned by $(id -un) (it names addresses)"; return 1; }
  while IFS='=' read -r k v; do
    [[ "$k" =~ ^(TENANT_ID|RECEIPTS_CHANNEL|DESK_AGENT|DESK_BOX|RECEIPTS_LEDGER|RECEIPTS_MAIL_TO|RECEIPTS_MAIL_FROM|RECEIPTS_SMTP_HOST|RECEIPTS_SMTP_PORT|RECEIPTS_SMTP_USER|RECEIPTS_SMTP_PASSWORD_FILE)$ ]] || continue
    v="${v%\"}"; v="${v#\"}"; v="${v%\'}"; v="${v#\'}"
    [[ -n "${!k:-}" ]] || export "$k=$v"
  done < <(sed 's/\r$//' "$f")
}

# _spl_rcpt_mail_ready <dry> <cnf file>: the mail settings. Missing ones are a
# WARN in a dry run and a FATAL before any hub call with DRY_RUN=0. Only the
# NAMES of missing settings are logged, never a value.
_spl_rcpt_mail_ready() {
  local dry="$1" cnf="$2" v miss=() pw="${RECEIPTS_SMTP_PASSWORD_FILE:-}"
  for v in RECEIPTS_MAIL_TO RECEIPTS_MAIL_FROM RECEIPTS_SMTP_HOST RECEIPTS_SMTP_USER RECEIPTS_SMTP_PASSWORD_FILE; do
    [[ -n "${!v:-}" ]] || miss+=("$v")
  done
  local rx='^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'
  [[ -z "${RECEIPTS_MAIL_TO:-}" || "$RECEIPTS_MAIL_TO" =~ $rx ]] || miss+=("RECEIPTS_MAIL_TO(not one address)")
  [[ -z "${RECEIPTS_MAIL_FROM:-}" || "$RECEIPTS_MAIL_FROM" =~ $rx ]] || miss+=("RECEIPTS_MAIL_FROM(not one address)")
  [[ "${RECEIPTS_SMTP_PORT:-587}" =~ ^[1-9][0-9]{0,4}$ ]] || miss+=("RECEIPTS_SMTP_PORT(not a port)")
  if [[ -n "$pw" ]]; then
    if [[ ! -f "$pw" || ! -s "$pw" ]]; then miss+=("RECEIPTS_SMTP_PASSWORD_FILE(missing or empty)")
    elif [[ "$(stat -c %a "$pw")" != 600 ]]; then miss+=("RECEIPTS_SMTP_PASSWORD_FILE(not mode 0600)")
    elif [[ "$(stat -c %U "$pw")" != "$(id -un)" ]]; then miss+=("RECEIPTS_SMTP_PASSWORD_FILE(not owned by $(id -un))"); fi
  fi
  (( ${#miss[@]} == 0 )) && return 0
  if (( dry )); then
    do_log "WARN the mail credential is not ready (${miss[*]}): DRY_RUN=0 will refuse. Set them in the env or $cnf"
    return 0
  fi
  do_log "FATAL the mail credential is not ready (${miss[*]}): nothing read, nothing mailed. Set them in the env or $cnf"
  return 1
}

# _spl_rcpt_find_topic <d> <box> <tenant> <agent> <channel> <subject> <w>:
# the task id of the channel's topic whose subject is <subject> (case and
# markdown emphasis ignored), the newest when several; nothing when none.
_spl_rcpt_find_topic() {
  local d="$1" box="$2" tenant="$3" agent="$4" channel="$5" subject="$6" w="$7"
  TOPIC_ALL=1 TOPIC_BEFORE='' spl_topic_list_fetch "$d" "$box" "$tenant" "$agent" "$channel" 100 >"$w/topics.json" || return 1
  python3 - "$w/topics.json" "$subject" <<'EOF_PY'
import json, sys
doc, want = json.load(open(sys.argv[1], encoding="utf-8")), sys.argv[2].casefold()
norm = lambda s: " ".join(str(s or "").replace("*", "").split()).casefold()
hits = [t for t in doc.get("topics") or [] if norm(t.get("subject")) == want]
if len(hits) > 1:
    print("WARN %d topics are named '%s': using the newest" % (len(hits), sys.argv[2]), file=sys.stderr)
if hits:
    print(hits[0]["task_id"])
EOF_PY
}

# _spl_rcpt_open_month <d> <box> <tenant> <agent> <channel> <subject> <dry>:
# the month has no topic yet. DRY_RUN=0 posts it (its task id a uuid5 of the
# workspace, channel and subject, so a re-run cannot open a second one).
_spl_rcpt_open_month() {
  local d="$1" box="$2" tenant="$3" agent="$4" channel="$5" subject="$6" dry="$7" task="" sent
  if (( dry )); then
    do_log "INFO DRY_RUN #$channel has no topic '$subject' yet: DRY_RUN=0 posts it"
  else
    task="$(python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spl-receipts-mail:" + "/".join(sys.argv[1:])))' \
      "$tenant" "$channel" "$subject")"
    sent="$(spl_desk_spool "$d" "$box" "$tenant" "$SPL_HUB_URL" -- send --from "$agent" --channel "$channel" \
      --task "$task" --kind note --body "$subject" 2>&1)" ||
      { do_log "FATAL post the topic '$subject' into #$channel: $sent"; return 1; }
    do_log "OK opened the topic '$subject' ($task) in #$channel: attach this month's receipts there"
  fi
  printf '{"month":"%s","topic":"%s","new":0,"sent":0,"month_total":0,"dry_run":%s}\n' "${subject%% *}" "$task" "$dry"
}

# _spl_rcpt_plan <tail ndjson> <ledger> -> one TSV row per receipt file to
# mail, oldest post first: file_id (its sha256), name, msg_id. A file whose
# sha is in the ledger, or already planned, is skipped; so is any name
# without a receipt extension (named on stderr, nothing else).
_spl_rcpt_plan() {
  python3 - "$1" "$2" <<'EOF_PY'
import json, re, sys
tail, ledger = sys.argv[1:]
done = {l.split("\t", 1)[0] for l in open(ledger, encoding="utf-8") if l.strip()}
ext = re.compile(r"\.(pdf|jpe?g|png|heic|heif|webp)$", re.I)
rows = []
for line in open(tail, encoding="utf-8"):
    try:
        m = json.loads(line)
    except ValueError:
        continue
    if isinstance(m, dict) and m.get("msg_id"):
        rows.append(m)
rows.sort(key=lambda m: (str(m.get("ts", "")), str(m["msg_id"])))
for m in rows:
    for f in m.get("files") or []:
        fid, name = str(f.get("file_id") or ""), str(f.get("name") or "")
        if f.get("mode") != "blob" or f.get("kind", "file") != "file" or not re.fullmatch(r"[0-9a-f]{64}", fid):
            continue
        name = re.sub(r"[\t\r\n/\\\"]", "_", name) or fid[:12]
        if not ext.search(name):
            print("INFO skip %s: not a photo or PDF" % name, file=sys.stderr)
            continue
        if fid in done:
            continue
        done.add(fid)
        print("%s\t%s\t%s" % (fid, name, m["msg_id"]))
EOF_PY
}

# _spl_rcpt_send_one <d> <box> <tenant> <fid> <name> <msg id> <month> <ledger>
#   <w> <max>: fetch the blob, check its sha256, mail it, add its ledger row.
_spl_rcpt_send_one() {
  local d="$1" box="$2" tenant="$3" fid="$4" name="$5" msg="$6" month="$7" ledger="$8" w="$9" max="${10}"
  local dir="$w/f/$fid" out f mid size
  out="$(spl_desk_spool "$d" "$box" "$tenant" "$SPL_HUB_URL" -- hub-get-file --file-id "$fid" 2>&1)" ||
    { do_log "FATAL fetch $name (${fid:0:12}): $out"; return 1; }
  mkdir -p "$dir" && cp -- "$d/spool/files/$fid" "$dir/$name" ||
    { do_log "FATAL $name (${fid:0:12}) is not in $d/spool/files after the fetch"; return 1; }
  f="$dir/$name"
  [[ "$(sha256sum <"$f" | cut -d' ' -f1)" == "$fid" ]] ||
    { do_log "FATAL $name: the fetched bytes do not hash to ${fid:0:12}: not mailed"; return 1; }
  _spl_rcpt_desc "$w/tail.ndjson" "$msg" "$name" "$fid" >"$w/body.txt" || return 1
  mid="<$(cat /proc/sys/kernel/random/uuid).spl-receipts-mail@${RECEIPTS_MAIL_FROM#*@}>"
  _spl_rcpt_message "$mid" "$(head -n 1 "$w/body.txt")" "$w/body.txt" "$f" >"$w/msg" || return 1
  size="$(stat -c %s "$w/msg")"
  (( size <= max )) || { do_log "FATAL $name: the mail is $size bytes, over MAIL_MAX_BYTES $max: not mailed"; return 1; }
  _spl_rcpt_smtp "$w" || { do_log "FATAL the SMTP relay refused $name (${fid:0:12}): not mailed"; return 1; }
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$fid" "$month" "$(date -u +%FT%TZ)" "$name" "$msg" "$mid" >>"$ledger"
  do_log "OK mailed $name sha256 ${fid:0:12}"
}

# _spl_rcpt_desc <tail ndjson> <msg id> <name> <fid> -> the mail body: line 1
# the subject (Receipt: <first line of the post>, else the file name), then
# the post's whole text, the file name and its sha256. The owner's order
# (HUM-10, #laskut 4119d241): every mail carries what the receipt is.
_spl_rcpt_desc() {
  python3 - "$@" <<'EOF_PY'
import json, re, sys
tail, msg, name, fid = sys.argv[1:]
body = ""
for line in open(tail, encoding="utf-8"):
    try:
        m = json.loads(line)
    except ValueError:
        continue
    if isinstance(m, dict) and m.get("msg_id") == msg:
        body = str(m.get("body") or "")
text = re.sub(r"[\x00-\x08\x0b-\x1f\x7f]", "", body).strip()
first = " ".join(text.splitlines()[0].replace("*", "").split()) if text else ""
print("Receipt: " + (first[:120] or name))
print("")
if text:
    print(text)
    print()
print("File: " + name)
print("SHA-256: " + fid)
EOF_PY
}

# _spl_rcpt_message <message-id> <subject> <body file> <attachment> -> the
# RFC 5322 message, CRLF line ends: the body text, then the file.
_spl_rcpt_message() {
  local mid="$1" subject="$2" body="$3" f="$4" b fn
  b="$(_spl_mail_send_boundary mixed)" fn="$(basename "$f")"
  printf 'From: %s\r\nTo: %s\r\nSubject: %s\r\nDate: %s\r\nMessage-ID: %s\r\nMIME-Version: 1.0\r\n' \
    "$RECEIPTS_MAIL_FROM" "$RECEIPTS_MAIL_TO" "$(_spl_mail_send_word "$subject")" \
    "$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')" "$mid"
  printf 'Content-Type: multipart/mixed; boundary="%s"\r\n\r\n--%s\r\n' "$b" "$b"
  _spl_mail_send_body "$body"
  printf '\r\n--%s\r\nContent-Type: %s; name="%s"\r\n' "$b" "$(_spl_rcpt_type "$fn")" "$(_spl_mail_send_word "$fn")"
  printf 'Content-Disposition: attachment; filename*=UTF-8'"''"'%s\r\nContent-Transfer-Encoding: base64\r\n\r\n' \
    "$(_spl_mail_send_pct "$fn")"
  base64 -w76 "$f" | sed 's/$/\r/'
  printf '\r\n--%s--\r\n' "$b"
}

# _spl_rcpt_type <file name> -> the MIME type of a receipt file
_spl_rcpt_type() {
  case "${1##*.}" in
    [Pp][Dd][Ff]) echo application/pdf ;;
    [Jj][Pp][Gg] | [Jj][Pp][Ee][Gg]) echo image/jpeg ;;
    [Pp][Nn][Gg]) echo image/png ;;
    [Hh][Ee][Ii][Cc]) echo image/heic ;;
    [Hh][Ee][Ii][Ff]) echo image/heif ;;
    [Ww][Ee][Bb][Pp]) echo image/webp ;;
    *) echo application/octet-stream ;;
  esac
}

# _spl_rcpt_smtp <w>: $w/msg over SMTP with STARTTLS required. The password
# travels via a 0600 scratch netrc only: never argv, stdout or a log. It is a
# quoted netrc token (\ and " escaped), so an app password shown in groups
# with spaces is read whole.
_spl_rcpt_smtp() {
  local w="$1" host="$RECEIPTS_SMTP_HOST" port="${RECEIPTS_SMTP_PORT:-587}" rc=0 pw
  pw="$(tr -d '\r\n' <"$RECEIPTS_SMTP_PASSWORD_FILE")"
  pw="${pw//\\/\\\\}"; pw="${pw//\"/\\\"}"
  (umask 077 && printf 'machine %s login %s password "%s"\n' "$host" "$RECEIPTS_SMTP_USER" "$pw" >"$w/netrc") || return 1
  curl --silent --show-error --fail --ssl-reqd --max-time 120 --url "smtp://$host:$port" --netrc-file "$w/netrc" \
    --mail-from "$RECEIPTS_MAIL_FROM" --mail-rcpt "$RECEIPTS_MAIL_TO" --upload-file "$w/msg" >"$w/smtp.out" 2>&1 || rc=$?
  shred -u "$w/netrc" 2>/dev/null || rm -f "$w/netrc"
  (( rc == 0 )) || do_log "ERROR curl smtp exit $rc"
  return $rc
}

# _spl_rcpt_post_back <d> <box> <tenant> <agent> <channel> <topic>
#   "<month> <sent> <total>" <lines>: one reply in the topic naming what this
#   run mailed (file name, short sha256, sent time) and the month's total.
_spl_rcpt_post_back() {
  local d="$1" box="$2" tenant="$3" agent="$4" channel="$5" topic="$6" month sent total body out
  read -r month sent total <<<"$7"
  body="**Receipts mailed**: $sent this run, $total for $month."$'\n\n'"$8"
  out="$(spl_desk_spool "$d" "$box" "$tenant" "$SPL_HUB_URL" -- send --from "$agent" --channel "$channel" \
    --task "$topic" --kind note --body "$body" 2>&1)" ||
    { do_log "FATAL the mails went out, but the post back into $topic failed: $out"; return 1; }
  do_log "OK posted the run's list into $topic"
}
