#!/bin/bash
#------------------------------------------------------------------------------
# @description The review-line verifier of every box that does not hold the
# @description dispatch lease (spec 206 F2, row R05, SPL-7812): review-go
# @description runs on the lease box and holds an R7 PASS whose reviewer log
# @description (rc 6), author brief (rc 7) or reviewer brief (rc 3) is on
# @description another box. This action runs on that other box, where they
# @description are. It reads this box's spool mailboxes ($SPOOL_ROOT/<id>/
# @description {outbox,inbox,archive}, every agent dir, newer than
# @description REVIEW_VERIFY_MAX_AGE minutes) and the outbox of every retired
# @description agent ($SPOOL_ROOT/.retired/<id>.<spawned-utc>[.<n>]/outbox: a
# @description single-use reviewer retires seconds after its PASS, before the
# @description next run, SPL-8328) for result / note messages
# @description holding a `review: <id>@<box> <vendor> PASS <sha> ...` line
# @description sent by the reviewer it names (the scan review-go uses), and
# @description verifies a line only when its reviewer (the message's from
# @description box; bare = this box) or its author (the reviewer brief's
# @description row, as review-go reads it) is on this box. A line of two
# @description other boxes is never sent (logged SKIP once).
# @description For each such line it runs do_spl_review_line_check: `line=ok`
# @description only when that check exits 0, else `line=rc<n>` (its exit code,
# @description review-go holds it as rc 8). The check reads the sha in the
# @description first repo that holds it: this checkout, then each clone on
# @description this box that spl_landed_repo_rows names (SPL-10305; never
# @description fetched). In none: line=rc1 and a third line `line-reason:
# @description the sha is in no repository known on this box (<box>): not a
# @description wrong line`. `author-brief=` is the sha256 of
# @description the author brief the reviewer read: the reviewer brief's
# @description `Author brief:` / `Author's brief:` line (a dispatch/briefs/
# @description file), else the author's lifetime brief here, else `none`.
# @description Then one note goes to the lease holder (<id>@<box>, relayed
# @description through the hub like every cross-box message), kind note,
# @description task review-verify, sent ONLY as this box's role seat 1
# @description (spl_role_seat 1): first line `review-verified: <msg_id> <sha>
# @description line=ok|rc<n> author-brief=<sha256|none> [author=<id>@<box>]
# @description [branch=<branch>] [task=<task>]`, second line
# @description `review-line-sha256: <sha256 of the review line>` (review-go
# @description takes the note for every copy of the verdict with that same
# @description line, SPL-9193), then the brief's text, so review-go can check the hash and run its owner-go
# @description check [4] on it. Review-go accepts the note (spec 206 row R06)
# @description only from <role seat 1 of B>@B, B the box the line names.
# @description A sent note is logged `VERIFIED <ts> <msg_id> <sha> line=..
# @description author-brief=.. to=<holder> key=<reviewer>@<box>:<sha>:
# @description <verdict>:<sha256 of the review line> copy=holder|other` in
# @description $SPOOL_ROOT/dispatch/review-verify.log and never sent again; a failed send logs
# @description nothing (the next run tries again). One note per key
# @description (SPL-8831): a reviewer copies its verdict to the holder, the
# @description author and c-001, one msg_id each; the note names the copy
# @description whose `to` is the holder (else the oldest copy), the other
# @description copies are logged `VERIFIED <ts> <msg_id> <sha> dup-of=
# @description <noted msg_id> key=<key>` and send none. Only the same review
# @description line is a copy: a corrected line is another key and gets its
# @description own note (SPL-10357). Every copy whose
# @description `to` is the holder (a resend too) still gets its own note. Nothing happens (rc 0)
# @description when the lease is none, stale or held on this box (review-go
# @description reads this box itself). Dry run unless DRY_RUN=0: PLAN lines.
# @description Review depth `short` (cnf env.box.review_depth.docs_only, spec
# @description 206 F12, SPL-8334): a `docs-only: <id>@<box> <40-hex> review/
# @description <slug>` land request sent by its author <id> of this box is
# @description verified too: the note carries line=ok (a docs-only line has
# @description no review log) and the author's lifetime brief here, for
# @description review-go's [7] and [4]; `full` reads no such line.
# @description The cron line: box-crons.manifest row review-verify.
# @param REVIEW_VERIFY_MAX_AGE (optional) - minutes; older messages are not read, default 60
# @param REVIEW_VERIFY_MSG (optional) - one message file: verify it alone (tests, a re-run by hand)
# @param REVIEW_DEPTH_DOCS (optional) - short or full: whether docs-only requests are verified, default the cnf env.box.review_depth.docs_only, else full
# @param REVIEW_DEPTH_CNF (optional) - the cnf file read for it, default csi-spl-cnf/csi-spl/all.env.yaml (tests)
# @param REVIEW_VERIFY_SEND (optional) - the sender script, default spawn-agents/scripts/spool-send.sh (tests)
# @param SPOOL_ROOT (optional) - the spool root, default /var/spool-hub (the cron line sets none)
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_review_verify
# @example DRY_RUN=0 ./run -a do_spl_review_verify
# @example REVIEW_VERIFY_MSG=/var/spool-hub/g-401/outbox/<file>.json ./run -a do_spl_review_verify
#------------------------------------------------------------------------------
do_spl_review_verify() {
  do_require_bin python3 || return 1
  local max="${REVIEW_VERIFY_MAX_AGE:-60}" dry="${DRY_RUN:-1}" log rows mid task from line hold key gen n=0 rc
  [[ "$max" =~ ^[1-9][0-9]*$ ]] || { do_log "FATAL REVIEW_VERIFY_MAX_AGE must be minutes (a positive integer), got: '$max'"; return 1; }
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  spl_lease_init ro || return 1
  spl_lease_conf
  _spl_review_verify_holder || return 0
  log="$LEASE_DIR/review-verify.log"
  if [[ "$dry" == 0 ]]; then
    if ! { mkdir -p "$LEASE_DIR" && touch "$log"; }; then do_log "FATAL cannot write $log"; return 1; fi
    exec 7>"$LEASE_DIR/review-verify.lock"
    flock -n 7 || { do_log "INFO another review verify run holds $LEASE_DIR/review-verify.lock - skipped"; return 0; }
  fi
  rows="$(_spl_review_verify_scan "$max" "${REVIEW_VERIFY_MSG:-}" "$LH")" || { do_log "WARN could not read the mailboxes of $SPOOL_ROOT"; return 1; }
  local -A RV_DONE=()
  while IFS=$'\t' read -r mid task from line hold key gen; do
    [[ -n "$mid" ]] || continue
    grep -qE "^(VERIFIED|SKIP) [^ ]+ $mid " "$log" 2>/dev/null && continue
    _spl_review_verify_dup "$mid" "$hold" "$key" "$log" "$dry" && continue
    rc=0; RV_KEY="$key" RV_COPY="$hold" RV_LINE="$line" _spl_review_verify_one "$mid" "$task" "$from" "$line" "$log" "$dry" "$gen" || rc=$?
    (( rc == 0 )) && n=$((n + 1))
    if (( rc == 0 )); then RV_DONE[$key]="$hold $mid"; elif (( rc != 1 )); then RV_DONE[$key]=fail; fi
  done <<<"$rows"
  do_log "OK review verify: holder $LH, $n note(s) sent$([[ "$dry" == 1 ]] && echo ' (DRY_RUN: planned, nothing sent)')"
}

# _spl_review_verify_holder: sets LH (the live lease holder, <id>@<box>);
# rc 1 with an INFO when there is none, it is stale, or it is on this box.
_spl_review_verify_holder() {
  local show age
  show="$(LEASE_CMD=show do_spl_dispatch_lease 2>/dev/null)" || { do_log "INFO the dispatch lease cannot be read: nothing to do"; return 1; }
  read -r LH age <<<"$show"
  if [[ -z "$LH" || "$LH" == none || ! "$age" =~ ^[0-9]+$ ]] || (( age > LEASE_STALE )); then
    do_log "INFO no live dispatch lease holder (${show:-empty}): nothing to do"; return 1
  fi
  spl_lease_remote || { do_log "INFO the dispatch lease is held on this box ($LH): review-go verifies this box itself"; return 1; }
}

# _spl_review_verify_dup <msg> <hold> <key> <log> <dry>: rc 0 when this copy
# of a verdict sends no note (SPL-8831: a reviewer copies its verdict to the
# holder, the author and c-001, one msg_id each). <key> is
# <reviewer>@<box>:<sha>:<verdict>:<sha256 of the review line>, so a corrected
# line is no dup (SPL-10357); a log row from before that field ends at <verdict>
# and covers every line of it. <hold> is holder when the copy's `to` is
# the lease holder, else other. A copy to the holder is never a dup, a resend
# to it included: its line may differ, and review-go takes another copy's note
# only for the same review line (review-line-sha256:, SPL-9193). Any
# other copy is a dup once a note for its key was sent, read from this run
# (RV_DONE) and the log's `key=` / `copy=` fields (the holder's copy first);
# a dup is logged `VERIFIED <ts> <msg> <sha> dup-of=<msg> key=<key>`, no
# note. A key whose note failed this run: rc 0, nothing logged (the next
# run tries the holder's copy again first).
_spl_review_verify_dup() {
  local prev="${RV_DONE[$3]:-}" sha
  [[ "$prev" == fail ]] && return 0
  [[ "$2" == holder ]] && return 1
  [[ -n "$prev" ]] || prev="$(awk -v k="key=$3" -v old="key=${3%:*}" '$1 == "VERIFIED" && $NF ~ /^copy=/ && ($(NF-1) == k || $(NF-1) == old) {
      if ($NF == "copy=holder") h = $3; else if (o == "") o = $3 }
    END { if (h != "") print "holder " h; else if (o != "") print "other " o }' "$4" 2>/dev/null)"
  [[ -n "$prev" ]] || return 1
  sha="${3#*:}" sha="${sha%%:*}"
  if [[ "$5" == 1 ]]; then echo "PLAN DUP msg $1: a copy of the verdict noted as msg ${prev#* } ($3): no note"; return 0; fi
  printf 'VERIFIED %s %s %s dup-of=%s key=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "$sha" "${prev#* }" "$3" >>"$4"
  do_log "INFO msg $1: a copy of the verdict already noted as msg ${prev#* } ($3): no second note"
}

# _spl_review_verify_scan <max minutes> [message file] [holder]: one TSV row
# per result / note message whose body holds a `review: <id>@<box> <vendor>
# PASS <40-hex>` line sent by the reviewer it names: msg_id task_id from line
# hold key gen (hold: holder when the message's `to` is <holder>, else other;
# key: the line's <id>@<box>:<sha>:<verdict>:<sha256 of the line>, the verdict
# PASS or docs-only; gen: the
# retired generation dir whose outbox holds it, `-` for none), one row
# per msg_id (a message is in its sender's outbox and its receiver's inbox);
# the copies of one key together, the key of the oldest copy first, the
# holder's copy first within a key, then oldest first. Read: every agent
# dir's outbox, inbox and archive, then every retired agent's outbox
# (agent-id-retire.sh moves the whole dir to .retired/; listed last, so a dir
# moved during the scan is still read), by
# the delivery time its file names open with; REVIEW_VERIFY_NOW pins the clock
# (tests). A message file: that file alone.
# Review depth short (_spl_review_go_depth_on): also a `docs-only: <id>@<box>
# <40-hex> review/<slug>` line sent by <id>.
_spl_review_verify_scan() {
  local docs=0
  { [[ -n "${SPOOL_NOTE_KINDS:-}" ]] && declare -F spool_kind_in >/dev/null; } || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  _spl_review_go_depth_on && docs=1
  python3 - "$1" "$SPOOL_ROOT" "${2:-}" "${REVIEW_VERIFY_NOW:-}" "result|$SPOOL_NOTE_KINDS" "$docs" "${3:-}" <<'EOF_PY'
import datetime as dt, hashlib, json, os, re, sys
mins, root, one, now = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
kinds, docs, holder = set(sys.argv[5].split("|")), sys.argv[6] == "1", sys.argv[7]
now = dt.datetime.strptime(now, "%Y-%m-%dT%H:%M:%SZ") if now else dt.datetime.now(dt.timezone.utc).replace(tzinfo=None)
cut = (now - dt.timedelta(minutes=mins)).strftime("%Y%m%dT%H%M%SZ")
files = [one] if one else []
AGENT = re.compile(r"[acgmq]-[0-9]{3,}(@[A-Za-z0-9._-]+)?")
GONE = re.compile(AGENT.pattern + r"\.[0-9]{8}T[0-9]{6}Z(\.[0-9]+)?")
def take(base, name, subs):
    for sub in subs:
        d = os.path.join(base, name, sub)
        try:
            files.extend(os.path.join(d, n) for n in os.listdir(d) if n.endswith(".json") and n[:16] >= cut)
        except OSError:
            pass
for a in ([] if one else sorted(os.listdir(root))):
    if AGENT.fullmatch(a):
        take(root, a, ("outbox", "inbox", "archive"))
gone = os.path.join(root, ".retired")
for a in (sorted(os.listdir(gone)) if not one and os.path.isdir(gone) else []):
    if GONE.fullmatch(a):
        take(gone, a, ("outbox",))
LINE = re.compile(r"^review: (([acgmq]-[0-9]{3,})@\S+) [a-z]+ (PASS) ([0-9a-f]{40}) ")
DOCS = re.compile(r"^docs-only: (([acgmq]-[0-9]{3,})@[A-Za-z0-9._-]+) ([0-9a-f]{40}) review/[A-Za-z0-9._/-]+$")
rows, gens = {}, {}
for f in files:
    try:
        with open(f) as fh:
            m = json.load(fh)
    except (OSError, ValueError):
        continue
    if not isinstance(m, dict) or m.get("kind") not in kinds:
        continue
    line = next((l.strip() for l in str(m.get("body", "")).split("\n") if l.startswith("review: ") or (docs and l.startswith("docs-only: "))), "")
    who, frm, mid = (DOCS if line.startswith("docs-only: ") else LINE).match(line), str(m.get("from", "")), str(m.get("msg_id", ""))
    task = str(m.get("task_id", ""))
    if not (who and frm.split("@")[0] == who.group(2) and "\t" not in line):
        continue
    key = ":".join((who.group(1), who.group(4), "PASS") if who.re is LINE else (who.group(1), who.group(3), "docs-only"))
    key += ":" + hashlib.sha256(os.fsencode(line)).hexdigest()
    hold = "holder" if holder and str(m.get("to", "")) == holder else "other"
    if re.fullmatch(r"[0-9a-f-]{8,36}", mid) and re.fullmatch(r"[A-Za-z0-9._-]+", task):
        rows.setdefault(mid, (str(m.get("ts", "")), mid, task, frm, line, hold, key))
        g, sub = os.path.split(os.path.dirname(os.path.abspath(f)))
        if sub == "outbox" and os.path.dirname(g) == os.path.abspath(gone) and GONE.fullmatch(os.path.basename(g)):
            gens[mid] = g
first = {}
for r in rows.values():
    first[r[6]] = min(first.get(r[6], r[0]), r[0])
for r in sorted(rows.values(), key=lambda r: (first[r[6]], r[6], r[5] != "holder", r[0], r[1])):
    print("\t".join((*r[1:], gens.get(r[1], "-"))))
EOF_PY
}

# _spl_review_verify_one <msg> <task> <from> <line> <log> <dry> [gen]: verify one
# PASS line when its reviewer or its author is on this box, then the note. gen:
# the retired generation dir that sent the PASS (`-` = none); its lifetime brief
# is the reviewer's brief, before any other seat that has had the same id.
# rc 0 a note sent (or planned), 1 skipped (another box's line), 9 a failed send.
_spl_review_verify_one() {
  local mid="$1" task="$2" from="$3" line="$4" log="$5" dry="$6" here mbox rid sha="" brief abox="" author="" branch="" author_arg=""
  local abrief="" hash=none lrc=0 lstate
  here="$(_spl_review_go_here)" mbox="${from##*@}"
  [[ "$from" == *@* ]] || mbox="$here"
  [[ "$line" == "docs-only: "* ]] && { _spl_review_verify_docs "${@:1:6}" "$here"; return; }
  rid="${line#review: }" rid="${rid%%@*}"
  [[ "$line" =~ \ PASS\ ([0-9a-f]{40})\  ]] && sha="${BASH_REMATCH[1]}"
  brief="${7:--}/lifetime/brief.md"
  [[ -s "$brief" ]] || brief="$(_spl_review_go_brief "$rid" "$mbox" "$sha" "$task" 2>/dev/null)" || brief=""
  if [[ -n "$brief" && -s "$brief" ]]; then
    IFS=$'\037' read -r author abox branch _ < <(_spl_review_go_row "$brief" "$sha" "$task" | tr '\t' '\037')
    [[ -z "${author:-}" || -n "${abox:-}" || ! -s "$SPOOL_ROOT/${author:-none}/lifetime/brief.md" ]] || abox="$here"
  fi
  if [[ "$mbox" != "$here" && ( -z "${author:-}" || "${abox:-}" != "$here" ) ]]; then
    [[ "$dry" == 1 ]] && { echo "PLAN SKIP msg $mid: reviewer $rid@$mbox and author ${author:-unknown}@${abox:-unknown} are not on this box $here"; return 1; }
    printf 'SKIP %s %s reviewer=%s@%s author=%s@%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$mid" "$rid" "$mbox" "${author:-unknown}" "${abox:-unknown}" >>"$log"
    return 1
  fi
  [[ -n "${author:-}" && -n "${abox:-}" && "${author}@${abox}" =~ ^[acgmq]-[0-9]{3,}@[A-Za-z0-9._-]+$ ]] && author_arg="${author}@${abox}"
  [[ "${branch:-}" =~ ^[A-Za-z0-9._/-]+$ ]] || branch=""
  [[ -n "$brief" ]] && abrief="$(_spl_review_verify_abrief "$brief" "${author:-}" "${abox:-}" "$here")"
  [[ -n "$abrief" ]] && hash="$(sha256sum "$abrief" | cut -d' ' -f1)"
  local repo RV_REASON=""
  if repo="$(_spl_review_verify_repo "$sha")"; then
    GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0="$repo" \
      REVIEW_LINE_REPO="$repo" REVIEW_LINE="$line" do_spl_review_line_check >/dev/null 2>&1 || lrc=$?
  else
    lrc=1 RV_REASON="the sha is in no repository known on this box ($here): not a wrong line"
  fi
  lstate="rc$lrc"; (( lrc == 0 )) && lstate=ok
  _spl_review_verify_send "$mid" "$sha" "$lstate" "$hash" "$abrief" "$log" "$dry" "$author_arg" "$branch" "$task"
}

# _spl_review_verify_repo <sha>: the repo the line's sha is read in (SPL-10305):
# REVIEW_LINE_REPO when set, else the first that holds <sha> as a commit of
# this checkout, then every clone on this box that spl_landed_repo_rows names
# (cnf landed_repos, the workspace box map; gh: rows have no clone here). Read
# only, never fetched: live settings are applied from such a clone. rc 1 when
# none holds it. A repo's name is never printed (a customer's row).
_spl_review_verify_repo() {
  local p
  [[ -n "${REVIEW_LINE_REPO:-}" ]] && { printf '%s' "$REVIEW_LINE_REPO"; return 0; }
  [[ "$1" =~ ^[0-9a-f]{40}$ ]] || return 1
  while IFS= read -r p; do
    [[ "$p" == /* && -e "$p/.git" ]] || continue
    git -c safe.directory="$p" -C "$p" cat-file -e "$1^{commit}" 2>/dev/null && { printf '%s' "$p"; return 0; }
  done < <(git -C "${BASH_SOURCE[0]%/*}" rev-parse --show-toplevel 2>/dev/null
    spl_landed_repo_rows 2>/dev/null | cut -f2)
  return 1
}

# _spl_review_verify_docs <msg> <task> <from> <line> <log> <dry> <here>: a
# docs-only land request (review depth short): verified only when its author
# box, as the line names it and as the sender's box (<from>, bare = here)
# says it, is this box (R7 c-304 N1); the note carries line=ok and the
# author's lifetime brief.
_spl_review_verify_docs() {
  local author="${4#docs-only: }" abox sha abrief="" hash=none sbox="${3##*@}"
  [[ "$3" == *@* ]] || sbox="$7"
  abox="${author#*@}" abox="${abox%% *}" sha="${author#* }" sha="${sha%% *}" author="${author%%@*}"
  if [[ "$abox" != "$7" || "$sbox" != "$7" ]]; then
    [[ "$6" == 1 ]] && { echo "PLAN SKIP msg $1: docs-only author $author@$abox is not on this box $7"; return 1; }
    printf 'SKIP %s %s reviewer=- author=%s@%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "$author" "$abox" >>"$5"
    return 1
  fi
  [[ -s "$SPOOL_ROOT/$author/lifetime/brief.md" ]] && abrief="$SPOOL_ROOT/$author/lifetime/brief.md" hash="$(sha256sum "$abrief" | cut -d' ' -f1)"
  _spl_review_verify_send "$1" "$sha" ok "$hash" "$abrief" "$5" "$6"
}

# _spl_review_verify_abrief <reviewer brief> <author> <author box> <here>: the
# author brief the reviewer read: its `Author brief:` / `Author's brief:` line
# (a file of $SPOOL_ROOT/dispatch/briefs/, as review-go reads it), else the
# author's lifetime brief when the author is on this box; nothing when neither.
_spl_review_verify_abrief() {
  local p
  p="$(sed -nE "s/.*Author('s)? brief:[[:space:]]*\`?([^[:space:];,\`]+\.md).*/\2/p" "$1" 2>/dev/null)"
  p="${p%%$'\n'*}"
  if [[ "$p" == "$SPOOL_ROOT/dispatch/briefs/${p##*/}" && "${p##*/}" =~ ^[A-Za-z0-9._-]+\.md$ && -s "$p" ]]; then echo "$p"; return 0; fi
  [[ -n "$2" && "$3" == "$4" && -s "$SPOOL_ROOT/$2/lifetime/brief.md" ]] && echo "$SPOOL_ROOT/$2/lifetime/brief.md"
  return 0
}

# _spl_review_verify_send <msg> <sha> <line state> <hash> <brief|""> <log>
# <dry> [author=<id>@<box>] [branch] [task]: the review-verified note to the
# lease holder (its second line the sha256 of the caller's RV_LINE), from this box's role seat 1 only; the VERIFIED record after a
# send that delivered (exit 0, or 5 / 6 / 7: delivered, the pane not rung, as
# review-go counts them).
_spl_review_verify_send() {
  local seat send="${REVIEW_VERIFY_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}" head body src=0
  local author="${8:-}" branch="${9:-}" task="${10:-}"
  seat="$(spl_role_seat 1)" || { do_log "WARN msg $1: no role seat 1 on this box: no note"; return 9; }
  head="review-verified: $1 $2 line=$3 author-brief=$4${author:+ author=$author}${branch:+ branch=$branch}${task:+ task=$task}"
  body="$head"
  # a line of its own: a review-go without SPL-9193 refuses an unknown field in the first line
  [[ -n "${RV_LINE:-}" ]] && body+=$'\n'"review-line-sha256: $(printf '%s' "$RV_LINE" | sha256sum | cut -d' ' -f1)"
  # the third line, after the hash review-go reads as the second (SPL-10305)
  [[ -n "${RV_LINE:-}" && -n "${RV_REASON:-}" ]] && body+=$'\n'"line-reason: $RV_REASON"
  [[ -n "$5" ]] && body+=$'\n\n'"--- author brief (sha256 $4) ---"$'\n'"$(cat "$5")"
  if [[ "$7" == 1 ]]; then
    echo "PLAN NOTE to $LH from $seat: $head"
    return 0
  fi
  SPOOL_ROOT="$SPOOL_ROOT" bash "$send" --from "$seat" --to "$LH" --kind note --task review-verify --body "$body" \
    >/dev/null 2>&1 7>&- 8>&- 9>&- || src=$?
  case "$src" in
    0 | 5 | 6 | 7) ;;
    *) do_log "WARN msg $1: the review-verified note to $LH failed (rc $src); the next run tries again"; return 9 ;;
  esac
  printf 'VERIFIED %s %s %s line=%s author-brief=%s to=%s%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "$2" "$3" "$4" "$LH" \
    "${RV_KEY:+ key=$RV_KEY copy=${RV_COPY:-other}}" >>"$6"
  do_log "OK msg $1: $head sent to $LH as $seat"
}
