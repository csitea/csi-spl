#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9283 (how-to-post.md rule 24) - do_spl_desk_reply and
#          do_spl_desk_post refuse a body that links an issue as
#          /issues/<KEY> and print the link in the owner's format (t1
#          3d25fd24, msgs 87fc81b0 + df26413c).
#   1. RED CONTROL: without the check the old link is sent; with it both
#      actions refuse it, nothing reaches the spool, the right link is printed
#   2. each written form: bare, relative, locale prefix, lower case; two keys
#      -> one FATAL each; another tenant -> its own host
#   3. the owner's format, a plain key, code, a deeper path, a number -> sent
# No cloud call: the hub seams are stubbed, as in desk-poll-check.tst.sh.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

orc_stub 1 gcloud curl docker cloud-sql-proxy spool tmux
TOPIC=348d8011-0000-4000-8000-000000000001
W=https://wui.example.com
OK_Q='issues?view=list&fold=wip,blocked,qas&issue='

mkdir -p "$T/state/dev/desk/t1/box-desk/spool/CLE-00"
echo pub >"$T/state/dev/desk/t1/box-desk/pinned"
STUBS='do_spl_desk_cnf() { SPL_HUB_URL=https://hub.invalid; }
spl_host_spool() { :; }
spl_desk_spool() {
  while [[ $# -gt 0 && "$1" != -- ]]; do shift; done; shift
  local a prev=""; for a in "$@"; do [[ "$prev" == --body ]] && printf "%s" "$a" >"$SENT_BODY"; prev="$a"; done
  echo "{\"msg_id\":\"m1\"}"
}'

# send <action> <body> -> rc; output in $T/o, the sent body in $T/sent
send() {
  rm -f "$T/sent"
  SNIPPET="$STUBS"$'\n'"${PRE:-}"$'\n'"$1" in_orc TENANT_ID=t1 DESK_BOX=box-desk DESK_AGENT=CLE-00 DESK_TO=HUM-10 \
    DESK_TASK="$TOPIC" DESK_CHANNEL=ops DESK_BODY="$2" DESK_WUI_URL="$W" DRY_RUN=0 SENT_BODY="$T/sent" >"$T/o" 2>&1
  rc=$?
}
refused() { # <label> <key>...: rc != 0, nothing sent, one FATAL per key with its right link
  local label="$1" k ok=1; shift
  (( rc != 0 )) && [[ ! -e "$T/sent" ]] && grep -q 'FATAL nothing was sent: an issue is linked' "$T/o" || ok=0
  [[ "$(grep -c 'FATAL issue link:' "$T/o")" == "$#" ]] || ok=0
  for k in "$@"; do grep -qF "write $W/$OK_Q$k" "$T/o" || ok=0; done
  (( ok )) && pass "$label" || fail "$label (rc $rc): $(cat "$T/o")"
}
sent() { # <label> <body>: rc 0 and the body reached the spool unchanged
  (( rc == 0 )) && [[ -f "$T/sent" && "$(cat "$T/sent")" == "$2" ]] && pass "$1" || fail "$1 (rc $rc): $(cat "$T/o")"
}

# --- 1. red control ---------------------------------------------------------------
OLD="Tracked as [SPL-9274]($W/issues/SPL-9274)."
for A in do_spl_desk_reply do_spl_desk_post; do
  PRE='spl_desk_issue_link_check() { :; }' send "$A" "$OLD"
  sent "1. RED CONTROL: $A without the check sends the old link" "$OLD"
  send "$A" "$OLD"
  refused "1. $A refuses it and prints the right link" SPL-9274
done

# --- 2. each written form ------------------------------------------------------------
send do_spl_desk_reply "$W/issues/SPL-1"; refused "2. a bare url" SPL-1
send do_spl_desk_reply 'See [it](/issues/SPL-2).'; refused "2. a relative link" SPL-2
send do_spl_desk_reply "$W/fi/issues/spl-3"; refused "2. a locale prefix, lower case" SPL-3
send do_spl_desk_reply "$W/issues/SPL-4 and $W/issues/SPL-5"; refused "2. two keys, a FATAL each" SPL-4 SPL-5
printf 'env:\n  dns: {mapped_tenants: [acme]}\n  steps: {019-firebase-static-site: {wui_default_tenant: t1, wui_tenant_hosts: true}}\n' >"$T/cnf.yaml"
SNIPPET="spl_desk_issue_link_check '/issues/SPL-6' acme" in_orc SPL_CNF="$T/cnf.yaml" DESK_WUI_URL="$W" ENV=dev >"$T/o" 2>&1
grep -qF "write https://acme.wui.example.com/${OK_Q}SPL-6" "$T/o" && pass "2. another tenant: its own host" || fail "2. tenant host: $(cat "$T/o")"

# --- 3. sent ---------------------------------------------------------------------------
for B in "Tracked as [SPL-9274]($W/${OK_Q}SPL-9274)." 'SPL-9274 is in review.' 'Links like `/issues/SPL-1` now open.' \
  $'```text\n/issues/SPL-1\n```' 'https://git.example.com/org/repo/issues/ABC-1' "$W/issues/123"; do
  send do_spl_desk_reply "$B"; sent "3. sent: '${B:0:48}'" "$B"
done

echo "desk-issue-link-check: $fails failure(s)"
((fails == 0))
