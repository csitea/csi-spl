#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7348 - do_spl_receipts_mail mails the new photo / PDF files of
#          the channel topic "<YYYY-MM> kuitit" once each, by sha256. The hub
#          (spl_desk_spool) and the SMTP relay (curl) are stubs: no hub call
#          and no real mail leave this test.
#   1. DRY_RUN=1 lists the new files and mails nothing (no curl, no send, the
#      ledger stays empty), even with no mail credential (a WARN)
#   2. ledger dedupe: the same sha posted twice and a .txt file -> ONE mail,
#      one ledger row, one post back naming the file and its short sha, and
#      the post names no address
#   3. a second run: nothing new -> no mail, no post (the ledger holds it)
#   4. missing credential with DRY_RUN=0: FATAL before any hub call
#   5. the month topic: RECEIPTS_MONTH picks "<month> kuitit"; a new month
#      with no topic yet: DRY_RUN=1 posts nothing, DRY_RUN=0 posts the topic
#   6. a fetched file that does not hash to its file_id is not mailed
#   7. the box-local cnf file: read when 0600 (the env wins), refused when
#      not; a bad RECEIPTS_MONTH is refused
#   8. R7 W1: a mail the relay refuses (curl exit 7) is NOT ledgered and not
#      posted back; the next run mails it once
#   9. R7 N1: the netrc carries the password as one quoted token, spaces kept
#      and " and \ escaped
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-receipts-mail spl-topic-list spl-mail-send spl-desk-up"

DESK="$T/state/dev/desk/csitea/box-a"
mkdir -p "$DESK/spool/c-264" "$DESK/spool/files" "$T/blobs" "$T/hub"
echo pub >"$DESK/pinned"
printf '%%PDF-1.4 fixture receipt\n' >"$T/blobs/a.pdf"
printf 'JPEG fixture photo\n' >"$T/blobs/b.jpg"
printf 'not a receipt\n' >"$T/blobs/c.txt"
SHA_A="$(sha256sum <"$T/blobs/a.pdf" | cut -d' ' -f1)"
SHA_B="$(sha256sum <"$T/blobs/b.jpg" | cut -d' ' -f1)"
SHA_C="$(sha256sum <"$T/blobs/c.txt" | cut -d' ' -f1)"
for f in a.pdf b.jpg c.txt; do cp "$T/blobs/$f" "$T/blobs/$(sha256sum <"$T/blobs/$f" | cut -d' ' -f1)"; done
TOPIC=aae627ae-1111-4222-8333-444455556666
# the topic: a.pdf posted twice (two messages), c.txt once
cat >"$T/hub/tail.ndjson" <<EOF
{"v":1,"msg_id":"m1","task_id":"$TOPIC","ts":"2026-12-05T11:17:20Z","from":"HUM-10","body":"2026-12 kuitit","files":[]}
{"v":1,"msg_id":"m2","task_id":"$TOPIC","ts":"2026-12-05T12:00:00Z","from":"HUM-10","body":"Shop 12.11 office paper","files":[{"mode":"blob","kind":"file","file_id":"$SHA_A","name":"a.pdf","sha256":"$SHA_A"}]}
{"v":1,"msg_id":"m3","task_id":"$TOPIC","ts":"2026-12-05T12:01:00Z","from":"HUM-10","body":"again","files":[{"mode":"blob","kind":"file","file_id":"$SHA_A","name":"a-copy.pdf","sha256":"$SHA_A"},{"mode":"blob","kind":"file","file_id":"$SHA_C","name":"c.txt"}]}
EOF
printf '{"topics":[{"task_id":"%s","subject":"2026-12 kuitit","last_ts":"x"},{"task_id":"other","subject":"**2026-11 kuitit**","last_ts":"x"}],"next":null}\n' "$TOPIC" >"$T/hub/topics.json"

# the SMTP stub: logs its call and keeps the uploaded message
mkdir -p "$T/stub"
cat >"$T/stub/curl" <<'EOF'
#!/bin/sh
echo "curl $*" >>"$STUB_LOG"
while [ $# -gt 0 ]; do
  [ "$1" = --upload-file ] && cp "$2" "$MAIL_DIR/mail.$(ls "$MAIL_DIR" | grep -c '^mail')"
  [ "$1" = --netrc-file ] && cp "$2" "$MAIL_DIR/netrc"
  shift
done
exit "${CURL_RC:-0}"
EOF
chmod +x "$T/stub/curl"
mkdir -p "$T/mail"
(umask 077 && echo 'fixture-pass' >"$T/pw")
CRED=(RECEIPTS_MAIL_TO=inbox@example.com RECEIPTS_MAIL_FROM=sender@example.com RECEIPTS_SMTP_HOST=smtp.example.com
  RECEIPTS_SMTP_USER=sender@example.com RECEIPTS_SMTP_PASSWORD_FILE="$T/pw")

# run [VAR=val ...] -> output in $T/o, rc in $rc; hub calls in $T/hub.log
run() {
  SNIPPET='do_spl_desk_cnf() { SPL_HUB_URL=https://hub.invalid; }
spl_host_spool() { :; }
spl_desk_spool() {
  local d="$1"; shift 4; [ "$1" = -- ] && shift
  printf "%s\n" "$*" | tr "\n" "|" >>"$HUB_LOG"; echo >>"$HUB_LOG"
  case "$1" in
    topics) cat "$HUB_DIR/topics.json" ;;
    hub-tail) cat "$HUB_DIR/tail.ndjson" ;;
    hub-get-file) cp "$BLOBS/${HUB_BAD_BLOB:-$3}" "$d/spool/files/$3" ;;
    send) echo "{\"delivery\":\"sent\",\"msg_id\":\"s1\"}" ;;
  esac
}
do_spl_receipts_mail' in_orc HOME="$T/home" HUB_LOG="$T/hub.log" HUB_DIR="$T/hub" BLOBS="$T/blobs" MAIL_DIR="$T/mail" \
    TENANT_ID=csitea RECEIPTS_CHANNEL=laskut DESK_AGENT=c-264 DESK_BOX=box-a RECEIPTS_MONTH=2026-12 \
    RECEIPTS_LEDGER="$T/ledger.tsv" "$@" >"$T/o" 2>&1
  rc=$?
}
reset() { rm -f "$T/ledger.tsv" "$T/calls.log" "$T/hub.log" "$T/mail/"*; }
count() { grep -c -- "$2" "$1" 2>/dev/null || true; }

# --- 1. DRY_RUN=1 mails nothing -----------------------------------------------
reset
run
if (( rc == 0 )) && grep -q "would mail a.pdf sha256 ${SHA_A:0:12}" "$T/o" && [[ "$(count "$T/o" 'would mail')" == 1 ]] &&
  [[ ! -s "$T/calls.log" && ! -s "$T/ledger.tsv" ]] && ! grep -q '^send' "$T/hub.log" &&
  grep -q 'WARN the mail credential is not ready' "$T/o"; then
  pass "DRY_RUN=1 lists one new file, mails and posts nothing, WARNs on the missing credential"
else
  fail "dry run (rc $rc): $(cat "$T/o")"
fi

# --- 2. ledger dedupe: same sha twice -> one mail -------------------------------
reset
run DRY_RUN=0 "${CRED[@]}"
post="$(grep '^send' "$T/hub.log" || true)"
if (( rc == 0 )) && [[ "$(count "$T/calls.log" '^curl')" == 1 ]] && [[ "$(grep -c . "$T/ledger.tsv")" == 1 ]] &&
  [[ "$(cut -f1,2 "$T/ledger.tsv")" == "$SHA_A"$'\t'2026-12 ]] && [[ "$(grep -c . <<<"$post")" == 1 ]] &&
  [[ "$post" == *"a.pdf · sha256 \`${SHA_A:0:12}\`"* && "$post" == *"1 for 2026-12"* && "$post" == *"--task $TOPIC"* ]] &&
  [[ "$post" != *@* ]] && grep -q 'Subject: Receipt: Shop 12.11 office paper' "$T/mail/mail.0" &&
  grep -q 'Content-Type: application/pdf' "$T/mail/mail.0"; then
  pass "a sha posted twice is mailed once, ledgered once, posted back with name + short sha, no address in the post"
else
  fail "dedupe (rc $rc): curl=$(count "$T/calls.log" '^curl') ledger=$(cat "$T/ledger.tsv" 2>/dev/null) post=$post out=$(cat "$T/o")"
fi
grep -q 'fixture-pass' "$T/o" "$T/calls.log" && fail "the SMTP password reached a log or argv" ||
  pass "the SMTP password is in no log line and no curl argument"

# --- 3. second run: nothing new --------------------------------------------------
rm -f "$T/calls.log" "$T/hub.log"
run DRY_RUN=0 "${CRED[@]}"
if (( rc == 0 )) && [[ ! -s "$T/calls.log" ]] && ! grep -q '^send' "$T/hub.log" && grep -q '"sent":0' "$T/o"; then
  pass "a second run mails nothing and posts nothing: the ledger holds the sha"
else
  fail "second run (rc $rc): $(cat "$T/o")"
fi

# --- 4. missing credential fails fast --------------------------------------------
reset
run DRY_RUN=0 RECEIPTS_MAIL_TO=inbox@example.com
if (( rc != 0 )) && grep -q 'FATAL the mail credential is not ready' "$T/o" && [[ ! -s "$T/hub.log" && ! -s "$T/calls.log" ]]; then
  pass "DRY_RUN=0 without the credential: FATAL before any hub call or mail"
else
  fail "missing credential (rc $rc): $(cat "$T/o")"
fi
chmod 644 "$T/pw"
run DRY_RUN=0 "${CRED[@]}"
(( rc != 0 )) && grep -q 'RECEIPTS_SMTP_PASSWORD_FILE(not mode 0600)' "$T/o" && [[ ! -s "$T/hub.log" ]] &&
  pass "a password file that is not 0600 is refused" || fail "loose password file (rc $rc): $(cat "$T/o")"
chmod 600 "$T/pw"

# --- 5. month topic name and the new-month roll ------------------------------
reset
run RECEIPTS_MONTH=2026-11
grep -q "topic '2026-11 kuitit' (other)" "$T/o" &&
  pass "RECEIPTS_MONTH=2026-11 finds '**2026-11 kuitit**' (emphasis ignored)" || fail "month pick: $(cat "$T/o")"
reset
run RECEIPTS_MONTH=2027-01
if (( rc == 0 )) && grep -q "no topic '2027-01 kuitit' yet" "$T/o" && ! grep -q '^send' "$T/hub.log"; then
  pass "a new month, DRY_RUN=1: says it would open '2027-01 kuitit', posts nothing"
else
  fail "new month dry (rc $rc): $(cat "$T/o")"
fi
reset
run RECEIPTS_MONTH=2027-01 DRY_RUN=0 "${CRED[@]}"
sendl="$(grep '^send' "$T/hub.log" || true)"
if (( rc == 0 )) && [[ "$sendl" == *"--channel laskut"*"--body 2027-01 kuitit"* ]] && [[ ! -s "$T/calls.log" ]]; then
  pass "a new month, DRY_RUN=0: posts the topic '2027-01 kuitit' in #laskut, mails nothing"
else
  fail "new month roll (rc $rc): $sendl $(cat "$T/o")"
fi

# --- 6. a fetched file with the wrong bytes is not mailed -------------------------
reset
run DRY_RUN=0 "${CRED[@]}" HUB_BAD_BLOB="$SHA_B"
if (( rc != 0 )) && grep -q 'do not hash to' "$T/o" && [[ ! -s "$T/calls.log" && ! -s "$T/ledger.tsv" ]]; then
  pass "bytes that do not hash to the file_id: not mailed, not ledgered"
else
  fail "sha check (rc $rc): $(cat "$T/o")"
fi

# --- 7. box-local cnf file and input checks --------------------------------------
reset
mkdir -p "$T/home/.config/csi-spl"
printf 'RECEIPTS_MAIL_TO=inbox@example.com\nRECEIPTS_MAIL_FROM="sender@example.com"\nRECEIPTS_SMTP_HOST=smtp.example.com\nRECEIPTS_SMTP_USER=sender@example.com\nRECEIPTS_SMTP_PASSWORD_FILE=%s\nRECEIPTS_CHANNEL=nope\n' "$T/pw" \
  >"$T/home/.config/csi-spl/receipts-mail.env"
chmod 600 "$T/home/.config/csi-spl/receipts-mail.env"
run DRY_RUN=0
if (( rc == 0 )) && [[ "$(count "$T/calls.log" '^curl')" == 1 ]] && grep -q -- '--channel laskut' "$T/hub.log" &&
  grep -q -- '--mail-from sender@example.com' "$T/calls.log"; then
  pass "the 0600 cnf file supplies the credential; RECEIPTS_CHANNEL from the env wins over it"
else
  fail "cnf file (rc $rc): $(cat "$T/o")"
fi
reset
chmod 644 "$T/home/.config/csi-spl/receipts-mail.env"
run
(( rc != 0 )) && grep -q 'must be mode 0600' "$T/o" && pass "a cnf file that is not 0600 is refused" ||
  fail "loose cnf (rc $rc): $(cat "$T/o")"
rm -f "$T/home/.config/csi-spl/receipts-mail.env"
run RECEIPTS_MONTH=2026-13
(( rc != 0 )) && grep -q 'RECEIPTS_MONTH must be YYYY-MM' "$T/o" && pass "RECEIPTS_MONTH=2026-13 is refused" ||
  fail "bad month (rc $rc): $(cat "$T/o")"

# --- 8. a refused mail is not ledgered (R7 W1) --------------------------------------
reset
run DRY_RUN=0 "${CRED[@]}" CURL_RC=7
if (( rc != 0 )) && [[ "$(count "$T/calls.log" '^curl')" == 1 && ! -s "$T/ledger.tsv" ]] && ! grep -q '^send' "$T/hub.log" &&
  grep -q 'FATAL the SMTP relay refused a.pdf' "$T/o"; then
  pass "a mail the relay refuses (curl exit 7): rc != 0, no ledger row, no post back"
else
  fail "refused mail (rc $rc): curl=$(count "$T/calls.log" '^curl') ledger=$(cat "$T/ledger.tsv" 2>/dev/null) $(cat "$T/o")"
fi
rm -f "$T/calls.log" "$T/hub.log"
run DRY_RUN=0 "${CRED[@]}"
if (( rc == 0 )) && [[ "$(count "$T/calls.log" '^curl')" == 1 && "$(grep -c . "$T/ledger.tsv")" == 1 ]] &&
  [[ "$(grep -c '^send' "$T/hub.log")" == 1 ]]; then
  pass "the re-run after the refusal mails it once, ledgers it, posts it back"
else
  fail "re-run after refusal (rc $rc): $(cat "$T/o")"
fi

# --- 9. the netrc password is one quoted token (R7 N1) ------------------------------
reset
(umask 077 && printf 'abcd efgh "q\\\n' >"$T/pw")
run DRY_RUN=0 "${CRED[@]}"
want='machine smtp.example.com login sender@example.com password "abcd efgh \"q\\"'
if (( rc == 0 )) && [[ "$(cat "$T/mail/netrc" 2>/dev/null)" == "$want" ]]; then
  pass "a password with spaces, \" and \\ reaches the netrc as one quoted, escaped token"
else
  fail "netrc quoting (rc $rc): got [$(cat "$T/mail/netrc" 2>/dev/null)] want [$want]"
fi
(umask 077 && echo 'fixture-pass' >"$T/pw")

exit $((fails > 0))
