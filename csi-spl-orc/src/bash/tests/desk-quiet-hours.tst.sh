#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9687, the owner's night: between 23:30 and 07:30 his time (cnf
#          env.owner.quiet_hours, Europe/Helsinki, never the box's clock
#          zone) do_spl_desk_reply and do_spl_desk_post refuse a ```poll form
#          addressed to him (exit 12, nothing sent, one FATAL that names the
#          rule, the window and his time now, and says to take the
#          recommended option). The clock is SPL_QUIET_NOW, never the real one.
#   1. reply to HUM-10 (DESK_TO): 23:31 and 07:29 Helsinki refused, 23:30
#      refused, 23:29, 07:30 and 07:31 sent (winter, UTC+2)
#   2. summer (UTC+3, DST): 23:31 and 00:29 refused, 07:31 sent; a box clock
#      zone of America/New_York or UTC changes nothing
#   3. reply: a poll to another human, a plain post to HUM-10 -> sent
#   4. reply with no DESK_TO: the human the desk chose (the inbox pick) is
#      HUM-10 -> refused, another human -> sent
#   5. DESK_OWNER_GO_ONLY=1 with class + reason -> sent, a WARN, one ledger
#      row, the post's first line names the quiet hours; without a class or
#      a reason -> refused (exit 1); a dry run writes no row
#   6. post (new channel topic): a poll at 23:31 refused, @-mentioning only
#      another person sent, @HUM-10 refused, a plain post sent, 07:31 sent
#   7. SPOOL_TEST=1 with no SPL_QUIET_NOW: no check (no test hangs on the
#      real hour); the cnf key is in all.env.yaml and both rendered json
#   8. what the WUI draws (poll.mjs): an example form inside a longer fence
#      sent, a real form after it refused, lone CR line ends refused
#   9. a broken cnf: a form to another person sent, one to the owner refused
#      at night (the rule's own hours) and sent by day; a zone never read as UTC
# Red control: with the spl_desk_quiet_check calls cut out of the two action
# files, every refusal case fails (the form is sent); outputs in the commit.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

orc_stub 1 gcloud curl docker cloud-sql-proxy spool tmux
export IN_ORC_RUN="spl-desk-reply spl-desk-post spl-desk-up spl-desk-live-proof spl-post-time spl-desk-poll-check spl-desk-issue-link-check spl-desk-planned-ask spl-desk-placed-check spl-desk-running-ask spl-desk-waits-zero spl-take spl-fleet-notice"
RUN_DIR="${QUIET_RUN_DIR:-$PROJ_ROOT/src/bash/run}"
TOPIC=8ed88c16-1111-4222-8333-444455556666
mkdir -p "$T/state/dev/desk/t1/box-desk/spool/CLE-00"
echo pub >"$T/state/dev/desk/t1/box-desk/pinned"
STUBS='do_spl_desk_cnf() { SPL_HUB_URL=https://hub.invalid; }
spl_host_spool() { :; }
spl_desk_lease_gate() { :; }
spl_desk_second_seat_gate() { :; }
spl_desk_human_gate() { :; }
spl_desk_waits_zero() { :; }
_spl_desk_reply_choose() { ans_to="${PICK_TO:-HUM-10}"; ans_task="$TOPIC_ID"; ans_msg=""; ans_head=""; }
spl_desk_spool() {
  while [[ $# -gt 0 && "$1" != -- ]]; do shift; done; shift
  local a prev=""; for a in "$@"; do [[ "$prev" == --body ]] && printf "%s" "$a" >"$SENT_BODY"; prev="$a"; done
  echo "{\"msg_id\":\"m1\"}"
}'
# the red control: the action files under test come from QUIET_RUN_DIR, sourced before the stubs
[[ -n "${QUIET_RUN_DIR:-}" ]] && STUBS="source $RUN_DIR/spl-desk-reply.func.sh; source $RUN_DIR/spl-desk-post.func.sh"$'\n'"$STUBS"
P=$'Two ways to go.\n\n```poll\nWhich way?\n(A) local (recommended)\n(B) cloud\n```'

# reply <now> [VAR=value]... / post <now> [VAR=value]... -> rc; output in
# $T/o, the sent body in $T/sent
reply() {
  local now="$1"; shift; rm -f "$T/sent"
  SNIPPET="$STUBS"$'\n'do_spl_desk_reply in_orc ENV=prd TENANT_ID=t1 DESK_BOX=box-desk DESK_AGENT=CLE-00 \
    DESK_TO=HUM-10 DESK_TASK="$TOPIC" TOPIC_ID="$TOPIC" DESK_BODY="$P" DRY_RUN=0 SENT_BODY="$T/sent" \
    SPL_QUIET_NOW="$now" SPL_QUIET_GO_LOG="$T/go.tsv" "$@" >"$T/o" 2>&1
  rc=$?
}
post() {
  local now="$1"; shift; rm -f "$T/sent"
  SNIPPET="$STUBS"$'\n'do_spl_desk_post in_orc ENV=prd TENANT_ID=t1 DESK_BOX=box-desk DESK_AGENT=CLE-00 \
    DESK_CHANNEL=ops DESK_BODY="$P" DRY_RUN=0 SENT_BODY="$T/sent" \
    SPL_QUIET_NOW="$now" SPL_QUIET_GO_LOG="$T/go.tsv" "$@" >"$T/o" 2>&1
  rc=$?
}
refused() { # <label> [hm]: rc 12, nothing sent, one FATAL naming the rule, window, time, the recommended option
  if (( rc == 12 )) && [[ ! -e "$T/sent" ]] && [[ "$(grep -c 'FATAL nothing was sent: a form to HUM-10 in his quiet hours' "$T/o")" == 1 ]] &&
    grep -q '23:30-07:30 Europe/Helsinki' "$T/o" && grep -q "time now ${2:-..:..}" "$T/o" &&
    grep -q 'take the recommended option and post what was chosen' "$T/o"; then pass "$1"; else fail "$1 (rc=$rc): $(cat "$T/o")"; fi
}
sent() { # <label>: rc 0 and the body reached the spool, no quiet-hours FATAL
  if (( rc == 0 )) && [[ -e "$T/sent" ]] && ! grep -q 'quiet hours' "$T/o"; then pass "$1"; else fail "$1 (rc=$rc): $(cat "$T/o")"; fi
}

# --- 1. reply, winter (Helsinki = UTC+2) -----------------------------------------------
reply 2026-12-27T21:31Z; refused "1. reply 23:31 Helsinki refused" 23:31
reply 2026-12-28T05:29Z; refused "1. reply 07:29 Helsinki refused" 07:29
reply 2026-12-27T21:30Z; refused "1. reply 23:30 Helsinki refused (start is in)" 23:30
reply 2026-12-27T21:29Z; sent "1. reply 23:29 Helsinki sent"
reply 2026-12-28T05:30Z; sent "1. reply 07:30 Helsinki sent (end is out)"
reply 2026-12-28T05:31Z; sent "1. reply 07:31 Helsinki sent"
reply 2026-12-27T12:00Z; sent "1. reply 14:00 Helsinki sent"

# --- 2. summer (DST, UTC+3) and the box's own zone -------------------------------------
reply 2026-07-15T20:31Z; refused "2. summer 23:31 Helsinki refused" 23:31
reply 2026-07-15T21:29Z; refused "2. summer 00:29 Helsinki refused" 00:29
reply 2026-07-16T04:31Z; sent "2. summer 07:31 Helsinki sent"
reply 2026-07-16T04:29Z; refused "2. summer 07:29 Helsinki refused" 07:29
reply 2026-12-27T21:31Z TZ=America/New_York; refused "2. box zone New York: 23:31 Helsinki still refused" 23:31
reply 2026-12-27T21:29Z TZ=UTC; sent "2. box zone UTC: 23:29 Helsinki still sent"

# --- 3. another human, a plain post ---------------------------------------------------
reply 2026-12-27T21:31Z DESK_TO=HUM-7; sent "3. reply poll to another human sent"
reply 2026-12-27T21:31Z DESK_BODY='Took (A) local, the recommended option.'; sent "3. reply plain post to HUM-10 sent"

# --- 4. no DESK_TO: the chosen human ---------------------------------------------------
reply 2026-12-27T21:31Z DESK_TO= DESK_TASK= PICK_TO=HUM-10; refused "4. chosen human HUM-10 refused" 23:31
reply 2026-12-27T21:31Z DESK_TO= DESK_TASK= PICK_TO=HUM-7; sent "4. chosen human HUM-7 sent"

# --- 5. the go-only flag ---------------------------------------------------------------
rm -f "$T/go.tsv"
reply 2026-12-27T21:31Z DESK_OWNER_GO_ONLY=1 DESK_OWNER_GO_CLASS=terraform DESK_OWNER_GO_REASON='apply of step 040 needs his go'
if (( rc == 0 )) && [[ -e "$T/sent" ]] && grep -qF '**Owner-only go (terraform), asked in your quiet hours**: apply of step 040 needs his go' <<<"$(sed -n 1p "$T/sent")" &&
  grep -qF '```poll' "$T/sent" && grep -q 'WARN a form to HUM-10 in his quiet hours .* DESK_OWNER_GO_ONLY=1, class terraform' "$T/o"; then
  pass "5. go-only flag: sent, WARN, first line names the quiet hours"; else fail "5. go-only flag (rc=$rc): $(cat "$T/o") sent: $(cat "$T/sent" 2>/dev/null)"; fi
if [[ "$(wc -l <"$T/go.tsv" 2>/dev/null)" == 1 ]] && [[ -n "$(awk -F'\t' '$2=="CLE-00" && $3=="HUM-10" && $4=="terraform" && $5=="apply of step 040 needs his go" && length($6)==64' "$T/go.tsv")" ]]; then
  pass "5. go-only flag: one ledger row"; else fail "5. ledger: $(cat "$T/go.tsv" 2>/dev/null)"; fi
reply 2026-12-27T21:31Z DESK_OWNER_GO_ONLY=1 DESK_OWNER_GO_REASON='apply of step 040 needs his go'
if (( rc == 1 )) && [[ ! -e "$T/sent" ]] && grep -q 'FATAL DESK_OWNER_GO_ONLY=1 needs DESK_OWNER_GO_CLASS' "$T/o"; then pass "5. go-only without a class refused"; else fail "5. no class (rc=$rc): $(cat "$T/o")"; fi
reply 2026-12-27T21:31Z DESK_OWNER_GO_ONLY=1 DESK_OWNER_GO_CLASS=iam DESK_OWNER_GO_REASON=
if (( rc == 1 )) && [[ ! -e "$T/sent" ]] && grep -q 'FATAL DESK_OWNER_GO_ONLY=1 needs DESK_OWNER_GO_REASON' "$T/o"; then pass "5. go-only without a reason refused"; else fail "5. no reason (rc=$rc): $(cat "$T/o")"; fi
reply 2026-12-27T21:31Z DESK_OWNER_GO_ONLY=1 DESK_OWNER_GO_CLASS=iam DESK_OWNER_GO_REASON='grant only he can make' DRY_RUN=1
if (( rc == 0 )) && [[ "$(wc -l <"$T/go.tsv")" == 1 ]] && grep -q 'WARN DRY_RUN a form to HUM-10' "$T/o"; then pass "5. go-only dry run writes no row"; else fail "5. dry run (rc=$rc): $(cat "$T/o")"; fi
[[ "$(wc -l <"$T/go.tsv")" == 1 ]] || fail "5. a refused go-only wrote a row: $(cat "$T/go.tsv")"

# --- 6. post: a new channel topic -------------------------------------------------------
post 2026-12-27T21:31Z; refused "6. post poll 23:31 refused" 23:31
post 2026-12-27T21:31Z DESK_BODY="@HUM-7 $P"; sent "6. post poll for another person only sent"
post 2026-12-27T21:31Z DESK_BODY="@HUM-7 @HUM-10 $P"; refused "6. post poll mentioning HUM-10 refused" 23:31
post 2026-12-27T21:31Z DESK_BODY='Took (A) local, the recommended option.'; sent "6. post plain sent"
post 2026-12-28T05:31Z; sent "6. post poll 07:31 sent"
post 2026-12-27T21:31Z DESK_OWNER_GO_ONLY=1 DESK_OWNER_GO_CLASS=signin DESK_OWNER_GO_REASON='a sign-in only he can do'
if (( rc == 0 )) && grep -qF '**Owner-only go (signin)' <<<"$(sed -n 1p "$T/sent")"; then pass "6. post go-only flag sent"; else fail "6. post go-only (rc=$rc): $(cat "$T/o")"; fi

# --- 7. no fake clock, the cnf key ------------------------------------------------------
reply ""; sent "7. SPOOL_TEST=1 with no SPL_QUIET_NOW: no check"
v="$(yq -r '.env.owner.quiet_hours | [.human, .timezone, .start, .end] | join(" ")' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml")"
if [[ "$v" == "HUM-10 Europe/Helsinki 23:30 07:30" ]]; then pass "7. cnf all.env.yaml holds the window"; else fail "7. cnf all.env.yaml: '$v'"; fi
for e in dev prd; do
  v="$(jq -r '.env.owner.quiet_hours | [.human, .timezone, .start, .end] | join(" ")' "$APP_ROOT/csi-spl-cnf/csi-spl/$e.env.json")"
  if [[ "$v" == "HUM-10 Europe/Helsinki 23:30 07:30" ]]; then pass "7. cnf $e.env.json holds the window"; else fail "7. cnf $e.env.json: '$v'"; fi
done

# --- 8. the forms the WUI draws ----------------------------------------------------------
EX=$'````text\n```poll\nWhich?\n(A) One\n(B) Two\n```\n````'
reply 2026-12-27T21:31Z DESK_BODY="$EX"; sent "8. an example form inside a longer fence sent"
reply 2026-12-27T21:31Z DESK_BODY="$EX"$'\n\n'"$P"; refused "8. a real form after a closed example refused" 23:31
reply 2026-12-27T21:31Z DESK_BODY="${P//$'\n'/$'\r'}"; refused "8. a form with lone CR line ends refused" 23:31
reply 2026-12-27T21:31Z DESK_BODY="${P//$'\n'/$'\r\n'}"; refused "8. a form with CRLF line ends refused" 23:31

# --- 9. a broken cnf, a class of two words, a blank reason --------------------------------
printf 'env: {owner: {quiet_hours: {timezone: Mars/Base, start: "25:00"}}}\n' >"$T/bad.yaml"
for f in "$T/bad.yaml" "$T/absent.yaml"; do
  reply 2026-12-27T21:31Z SPL_QUIET_CNF="$f" DESK_TO=HUM-7; sent "9. ${f##*/}: a form to another person sent"
  reply 2026-12-27T21:31Z SPL_QUIET_CNF="$f"; refused "9. ${f##*/}: a form to the owner at night refused" 23:31
  reply 2026-12-27T12:00Z SPL_QUIET_CNF="$f"; sent "9. ${f##*/}: a form to the owner by day sent"
done
reply 2026-12-27T21:31Z DESK_OWNER_GO_ONLY=1 DESK_OWNER_GO_CLASS='signin cloud' DESK_OWNER_GO_REASON='a sign-in only he can do'
if (( rc == 1 )) && [[ ! -e "$T/sent" ]]; then pass "9. a class of two words refused"; else fail "9. two words (rc=$rc): $(cat "$T/o")"; fi
reply 2026-12-27T21:31Z DESK_OWNER_GO_ONLY=1 DESK_OWNER_GO_CLASS=iam DESK_OWNER_GO_REASON='          '
if (( rc == 1 )) && [[ ! -e "$T/sent" ]]; then pass "9. a reason of blanks refused"; else fail "9. blank reason (rc=$rc): $(cat "$T/o")"; fi

echo "desk-quiet-hours: $fails failure(s)"
((fails == 0))
