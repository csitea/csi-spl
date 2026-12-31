#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Test suite for rel-03: public HTTPS certificate expiry check (SPL-2231).
# do_net_cert_expiry_check runs against real self-signed certificates made
# here (openssl req -days N), a stub fetch command, a stub sender and a temp
# SPOOL_ROOT / state dir. No packet leaves the box, no spool message is sent.
#   1. 63 d -> OK, 14 d -> WARNING, 3 d -> CRITICAL, rc 0; days = enddate
#   2. DRY_RUN=1 (default) plans the alerts, sends nothing, writes no stamp
#   3. DRY_RUN=0 sends one note per not-OK host to the orchestrator
#   4. Throttle: same level again -> no note; a level change -> one note;
#      a stale stamp -> one note; an OK host clears its stamp
#   5. No certificate -> ERROR, one note
#   6. Hosts from the cnf: [sub.]api.<BASE_DOMAIN> and [sub.]<BASE_DOMAIN> per env
#   7. The repo cnf gives 4 hosts under its BASE_DOMAIN
#   8. Fetches run in parallel: all 4 slow fetches start before any ends
#      (stamps from the stub, not wall clock, so a loaded box cannot fail it)
#   9. Usage errors -> rc 1 FATAL
#  10. ./run -a do_net_cert_expiry_check through the csi-spl-utl harness
#  11. RED CONTROL: with no CERT_EXPIRY_SEND_CMD the real-run default resolves
#      spool-send.sh under PROJ_PATH, here a sentinel that records calls; the
#      sentinel MUST see that one call, so it would see any other.
#  12. LIVE GUARD: no call reached a spool-send.sh outside this test's temp
#      dir, nor the spool binary (PATH shims record and refuse them), and the
#      temp SPOOL_ROOT received nothing.
#  13. One sender for the fleet (SPL-9635): the lease on another box -> 0 notes,
#      no stamp, an OK line naming the holder, the host line still printed;
#      on this box, no @box, no lease, a broken lease, @none or no tag -> 1 note
#  14. The lease moves here between two runs -> this box sends; an OK host
#      clears its stamp on a box that does not hold the lease
#  15. Every spelling of this box's own name, in box.env and in the environment
#      -> 1 note (R1 W1)
#  16. A dead lease of another box -> 1 note: old, no time, no number, or its
#      holder silent on the hub (R1 W2); a live one -> 0, under set -euo pipefail
#------------------------------------------------------------------------------
set -uo pipefail

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
UTL_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC_SH="${CERT_EXPIRY_TST_FUNC_SH:-$UTL_ROOT/src/bash/run/net-cert-expiry-check.func.sh}"
REPO_CNF_DIR="$UTL_ROOT/../csi-spl-cnf/csi-spl"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
BIN="$T/bin" CERTS="$T/certs" STATE="$T/state"
SENT="$T/sent.log" SENTINEL_LOG="$T/sentinel.log" LIVE_LOG="$T/live-calls.log"
SLOW_LOG="$T/slow.log"
mkdir -p "$BIN" "$CERTS" "$T/spool"
: >"$SENT"; : >"$SENTINEL_LOG"; : >"$LIVE_LOG"

# A self-signed certificate of <host> valid for <days>
mkcert() {
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
    -keyout /dev/null -out "$CERTS/$1.pem" -days "$2" -subj "/CN=$1" >/dev/null 2>&1
}
mkcert ok.example.test 63
mkcert warn.example.test 14
mkcert crit.example.test 3

# fetch <host>: the PEM of <host>; none for nocert*, 1 s late for slow*,
# which stamps "start"/"end" lines into $SLOW_LOG for step 8
cat >"$BIN/fetch" <<EOF
#!/bin/bash
if [[ "\$1" == slow* ]]; then
  echo "start \$1" >>"$SLOW_LOG"; sleep 1; echo "end \$1" >>"$SLOW_LOG"
  cat "$CERTS/ok.example.test.pem"; exit 0
fi
[[ -f "$CERTS/\$1.pem" ]] || exit 1
cat "$CERTS/\$1.pem"
EOF
# send: the stub sender, one line per call
cat >"$BIN/send" <<EOF
#!/bin/bash
printf '%s\n' "\$*" >>"$SENT"
EOF
# The sentinel "real" spool-send.sh the default resolves to under PROJ_PATH
mkdir -p "$T/repo/csi-spl-utl" "$T/repo/csi-spl-orc/src/bash/features/spawn-agents/scripts"
cat >"$T/repo/csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-send.sh" <<EOF
#!/bin/bash
printf '%s\n' "\$*" >>"$SENTINEL_LOG"
EOF
# LIVE GUARD shims: bash running a spool-send.sh outside \$T, and the spool
# binary, are recorded and refused (never executed)
cat >"$BIN/bash" <<EOF
#!/bin/bash
for a in "\$@"; do
  if [[ "\$a" == */spool-send.sh && "\$a" != "$T"/* ]]; then
    printf 'bash %s\n' "\$*" >>"$LIVE_LOG"; exit 97
  fi
done
exec /bin/bash "\$@"
EOF
cat >"$BIN/spool" <<EOF
#!/bin/bash
printf 'spool %s\n' "\$*" >>"$LIVE_LOG"; exit 97
EOF
cat >"$BIN/spool-send.sh" <<EOF
#!/bin/bash
printf 'spool-send.sh %s\n' "\$*" >>"$LIVE_LOG"; exit 97
EOF
chmod +x "$BIN"/* "$T/repo/csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-send.sh"

export PATH="$BIN:$PATH" SPOOL_ROOT="$T/spool" SPOOL_TEST=1
export PROJ_PATH="$T/repo/csi-spl-utl" CERT_EXPIRY_STATE_DIR="$STATE"
export CERT_EXPIRY_FETCH_CMD="$BIN/fetch" CERT_EXPIRY_SEND_CMD="$BIN/send"
export CERT_EXPIRY_ALERT_FROM="cert-expiry-check@test"
unset DRY_RUN CERT_EXPIRY_HOSTS CERT_EXPIRY_ENVS CERT_EXPIRY_CNF_DIR CERT_EXPIRY_THROTTLE_S SPOOL_AGENT_ID SPOOL_BOX_TAG SPOOL_DESK_BOX SPOOL_BOX_ENV LEASE_STALE

# shellcheck source=/dev/null
run_check() { ( source "$FUNC_SH"; do_net_cert_expiry_check ) 2>&1; }
sent_n() { wc -l <"$SENT"; }

# The days the check must print, measured independently from -enddate
want_days() {
  local end; end=$(openssl x509 -noout -enddate -in "$CERTS/$1.pem"); end=${end#notAfter=}
  echo $(( ($(date -u -d "$end" +%s) - $(date +%s)) / 86400 ))
}

# 1 -------------------------------------------------------------------------
# the printed days of <host> <level>, and whether it lies between the
# -enddate days measured after (lo) and before (hi) the run
got_days() { sed -n "s/.*cert-expiry $1 $2 days=\([0-9-]*\) .*/\1/p" <<<"$3"; }
in_range() { [[ "$1" =~ ^[0-9]+$ ]] && (( $1 >= $2 && $1 <= $3 )); }
H3="ok.example.test warn.example.test crit.example.test"
b_ok=$(want_days ok.example.test) b_w=$(want_days warn.example.test) b_c=$(want_days crit.example.test)
out=$(CERT_EXPIRY_HOSTS="$H3" run_check); rc=$?
a_ok=$(want_days ok.example.test) a_w=$(want_days warn.example.test) a_c=$(want_days crit.example.test)
d_ok=$(got_days ok.example.test OK "$out") d_w=$(got_days warn.example.test WARNING "$out") d_c=$(got_days crit.example.test CRITICAL "$out")
if [[ $rc -eq 0 ]] && in_range "$d_ok" "$a_ok" "$b_ok" && in_range "$d_w" "$a_w" "$b_w" && in_range "$d_c" "$a_c" "$b_c" \
   && grep -q "hosts=3 not_ok=2 " <<<"$out" && (( a_ok >= 62 && b_ok <= 63 && a_w >= 13 && b_w <= 14 && a_c >= 2 && b_c <= 3 )); then
  pass "1. 63 d OK ($d_ok), 14 d WARNING ($d_w), 3 d CRITICAL ($d_c): days = openssl -enddate"
else
  fail "1. thresholds (rc=$rc ok=$d_ok/$a_ok..$b_ok w=$d_w/$a_w..$b_w c=$d_c/$a_c..$b_c out=$out)"
fi

# 2 -------------------------------------------------------------------------
if [[ $(sent_n) -eq 0 && ! -d "$STATE" ]] && [[ $(grep -c "INFO PLAN note to orchestrator on task cert-expiry" <<<"$out") -eq 2 ]]; then
  pass "2. DRY_RUN=1 (default): 2 alerts planned, 0 sent, no stamp"
else
  fail "2. dry run (sent=$(sent_n) out=$out)"
fi

# 3 -------------------------------------------------------------------------
out=$(DRY_RUN=0 CERT_EXPIRY_HOSTS="$H3" run_check); rc=$?
if [[ $rc -eq 0 && $(sent_n) -eq 2 ]] \
   && grep -q -- "--from cert-expiry-check@test --to orchestrator --kind note --task cert-expiry --body cert-expiry WARNING: the TLS certificate of warn.example.test expires in [0-9]* day(s)" "$SENT" \
   && grep -q -- "--body cert-expiry CRITICAL: the TLS certificate of crit.example.test expires in [0-9]* day(s)" "$SENT" \
   && [[ -f "$STATE/warn.example.test.stamp" && -f "$STATE/crit.example.test.stamp" && ! -f "$STATE/ok.example.test.stamp" ]]; then
  pass "3. DRY_RUN=0: 2 notes to the orchestrator through the stub sender, 2 stamps"
else
  fail "3. real run (rc=$rc sent=$(cat "$SENT") out=$out)"
fi

# 4 -------------------------------------------------------------------------
out=$(DRY_RUN=0 CERT_EXPIRY_HOSTS="$H3" run_check)
n1=$(sent_n)
mkcert warn.example.test 5
out2=$(DRY_RUN=0 CERT_EXPIRY_HOSTS="warn.example.test" run_check)
n2=$(sent_n)
out3=$(DRY_RUN=0 CERT_EXPIRY_THROTTLE_S=0 CERT_EXPIRY_HOSTS="crit.example.test" run_check)
n3=$(sent_n)
mkcert crit.example.test 63
out4=$(DRY_RUN=0 CERT_EXPIRY_HOSTS="crit.example.test" run_check)
if [[ $n1 -eq 2 && $(grep -c "alert throttled" <<<"$out") -eq 2 ]] \
   && [[ $n2 -eq 3 ]] && [[ $(grep -c "CRITICAL: the TLS certificate of warn.example.test" "$SENT") -eq 1 ]] \
   && [[ $n3 -eq 4 ]] && grep -q "crit.example.test OK" <<<"$out4" && [[ ! -f "$STATE/crit.example.test.stamp" ]]; then
  pass "4. throttle: same level 0 notes, level change 1, stale stamp 1; OK clears the stamp"
else
  fail "4. throttle (n1=$n1 n2=$n2 n3=$n3 out=$out out2=$out2 out3=$out3 out4=$out4)"
fi

# 5 -------------------------------------------------------------------------
: >"$SENT"
out=$(DRY_RUN=0 CERT_EXPIRY_HOSTS="nocert.example.test" run_check); rc=$?
if [[ $rc -eq 0 && $(sent_n) -eq 1 ]] && grep -q "WARN cert-expiry nocert.example.test ERROR days=- notAfter=no-certificate" <<<"$out" \
   && grep -q "cert-expiry ERROR: no certificate could be read from nocert.example.test:443" "$SENT"; then
  pass "5. no certificate: ERROR, one note, rc 0"
else
  fail "5. no certificate (rc=$rc out=$out)"
fi

# 6 -------------------------------------------------------------------------
mkdir -p "$T/cnf"
printf 'env:\n  dns:\n    BASE_DOMAIN: example.test\n' >"$T/cnf/all.env.yaml"
printf 'env:\n  dns:\n    env_subdomain: "dev"\n' >"$T/cnf/dev.env.yaml"
printf 'env:\n  dns:\n    env_subdomain: ""\n' >"$T/cnf/prd.env.yaml"
# shellcheck source=/dev/null
hosts=$( (source "$FUNC_SH"; CERT_EXPIRY_CNF_DIR="$T/cnf" cert_expiry_cnf_hosts) 2>&1)
if [[ "$(echo $hosts)" == "dev.api.example.test dev.example.test api.example.test example.test" ]]; then
  pass "6. cnf hosts: dev.api, dev, api and the apex of BASE_DOMAIN"
else
  fail "6. cnf hosts ($hosts)"
fi

# 7 -------------------------------------------------------------------------
base=$(yq -r '.env.dns.BASE_DOMAIN' "$REPO_CNF_DIR/all.env.yaml" 2>/dev/null)
# shellcheck source=/dev/null
hosts=$( (source "$FUNC_SH"; CERT_EXPIRY_CNF_DIR="$REPO_CNF_DIR" cert_expiry_cnf_hosts) 2>&1)
read -ra hl <<<"$hosts"
nb=0; for h in "${hl[@]}"; do [[ "$h" == *"$base" ]] && nb=$((nb + 1)); done
if [[ -n "$base" && ${#hl[@]} -eq 4 && $nb -eq 4 ]] && [[ " $hosts " == *" api.$base "* && " $hosts " == *" $base "* ]]; then
  pass "7. repo cnf: 4 hosts under its BASE_DOMAIN, incl. api.<B> and <B>"
else
  fail "7. repo cnf (base=$base hosts=$hosts)"
fi

# 8 -------------------------------------------------------------------------
# Parallel = every slow fetch starts before the first one ends. Serial fetches
# give start/end pairs, so the first "end" comes after only one "start".
: >"$SLOW_LOG"
out=$(CERT_EXPIRY_HOSTS="slow1.example.test slow2.example.test slow3.example.test slow4.example.test" run_check); rc=$?
starts=$(awk '$1 == "end" { exit } $1 == "start" { n++ } END { print n + 0 }' "$SLOW_LOG")
if [[ $rc -eq 0 && $starts -eq 4 ]] && [[ $(grep -c " OK days=" <<<"$out") -eq 4 ]]; then
  pass "8. 4 slow fetches ran in parallel: $starts started before the first ended"
else
  fail "8. parallel fetch (rc=$rc starts-before-first-end=$starts out=$out)"
fi

# 9 -------------------------------------------------------------------------
out=$(CERT_EXPIRY_HOSTS='bad;host' run_check); rc=$?
out2=$(CERT_EXPIRY_TIMEOUT=0 CERT_EXPIRY_HOSTS=ok.example.test run_check); rc2=$?
out3=$(CERT_EXPIRY_CNF_DIR="$T/none" run_check); rc3=$?
if [[ $rc -eq 1 && $rc2 -eq 1 && $rc3 -eq 1 ]] && grep -q "is not a DNS name" <<<"$out" \
   && grep -q "FATAL CERT_EXPIRY_TIMEOUT" <<<"$out2" && grep -q "FATAL no cnf at" <<<"$out3"; then
  pass "9. bad host, bad timeout, missing cnf: rc 1, FATAL"
else
  fail "9. usage errors (rc=$rc/$rc2/$rc3 out=$out $out2 $out3)"
fi

# 10 ------------------------------------------------------------------------
: >"$SENT"
out=$(cd "$UTL_ROOT" && CERT_EXPIRY_HOSTS="ok.example.test warn.example.test" DRY_RUN=0 CERT_EXPIRY_THROTTLE_S=0 \
  ./run -a do_net_cert_expiry_check 2>&1); rc=$?
if [[ $rc -eq 0 && $(sent_n) -eq 1 ]] && grep -q "cert-expiry ok.example.test OK" <<<"$out" && grep -q "hosts=2 not_ok=1" <<<"$out"; then
  pass "10. ./run -a do_net_cert_expiry_check through the csi-spl-utl harness"
else
  fail "10. ./run harness (rc=$rc sent=$(sent_n) out=$out)"
fi

# 11 ------------------------------------------------------------------------
: >"$SENT"
out=$(unset CERT_EXPIRY_SEND_CMD; DRY_RUN=0 CERT_EXPIRY_THROTTLE_S=0 CERT_EXPIRY_HOSTS="crit.example.test warn.example.test" run_check)
if [[ $(wc -l <"$SENTINEL_LOG") -eq 1 && $(sent_n) -eq 0 ]] && grep -q -- "--to orchestrator --kind note" "$SENTINEL_LOG"; then
  pass "11. RED CONTROL: the default sender is seen by the sentinel (1 call), so the guard below would see any real call"
else
  fail "11. RED CONTROL (sentinel=$(cat "$SENTINEL_LOG") out=$out)"
fi

# 12 ------------------------------------------------------------------------
spooled=$(find "$T/spool" -type f | wc -l)
if [[ ! -s "$LIVE_LOG" && "$spooled" -eq 0 ]]; then
  pass "12. LIVE GUARD: 0 calls reached a real spool-send.sh or the spool binary; temp SPOOL_ROOT empty"
else
  fail "12. LIVE GUARD: a test call reached the real spool path (spooled=$spooled): $(cat "$LIVE_LOG")"
fi

# 13 ------------------------------------------------------------------------
mkcert five.example.test 5
NOW=$(date +%s)
# lease_run <lease text or -> <box tag or -> <host>: a real run on its own spool
# root and state dir; sets out, n (notes sent)
lease_run() {
  local root="$T/lease-root"
  rm -rf "$root"; mkdir -p "$root/dispatch"; : >"$SENT"
  [[ "$1" == - ]] || printf '%s\n' "$1" >"$root/dispatch/lease"
  [[ "$2" == - ]] || printf 'SPOOL_BOX_TAG=%s\n' "$2" >"$root/box.env"
  [[ -z "${ENVF:-}" ]] || printf "$ENVF" >"$root/box.env"
  [[ -z "${AGE:-}" ]] || printf '%s\n' "$AGE" >"$root/dispatch/fleet.dispatch.age"
  out=$(SPOOL_ROOT="$root" CERT_EXPIRY_STATE_DIR="$T/lease-state" DRY_RUN=0 CERT_EXPIRY_HOSTS="$3" run_check)
  n=$(sent_n)
}
STAMP5="$T/lease-state/five.example.test.stamp"
lease_run "c-003@boxb $NOW" boxa five.example.test
if [[ $n -eq 0 && ! -e "$STAMP5" ]] && grep -q "WARN cert-expiry five.example.test CRITICAL days=" <<<"$out" \
   && [[ $(grep -c "OK cert-expiry five.example.test CRITICAL: the dispatch holder c-003@boxb " <<<"$out") -eq 1 ]]; then
  pass "13. the lease on another box: 0 notes, no stamp, the holder named"
else
  fail "13. the lease on another box (sent=$n out=$out)"
fi
while IFS='|' read -r what lease tag; do
  rm -rf "$T/lease-state"
  lease_run "$lease" "$tag" five.example.test
  if [[ $n -eq 1 && -f "$STAMP5" ]]; then pass "13. $what: 1 note"; else fail "13. $what (sent=$n out=$out)"; fi
done <<EOF
the lease on this box|c-003@boxa $NOW|boxa
a holder with no @box|c-003 $NOW|boxa
no lease file|-|boxa
an empty lease||boxa
a broken lease|@@ $NOW|boxa
a lease held by no box|c-003@none $NOW|boxa
no box tag|c-003@boxb $NOW|-
EOF

# 14 ------------------------------------------------------------------------
rm -rf "$T/lease-state"
lease_run "c-003@boxb $NOW" boxa five.example.test; n1=$n
lease_run "c-003@boxa $NOW" boxa five.example.test; n2=$n
mkcert five.example.test 63
lease_run "c-003@boxb $NOW" boxa five.example.test
if [[ $n1 -eq 0 && $n2 -eq 1 && $n -eq 0 && ! -e "$STAMP5" ]] && grep -q "five.example.test OK" <<<"$out"; then
  pass "14. the lease moves here: 1 note; an OK host clears its stamp without the lease"
else
  fail "14. the lease moves (n1=$n1 n2=$n2 n=$n out=$out)"
fi

# 15 ------------------------------------------------------------------------
mkcert five.example.test 5
# one <case> <want notes> <lease> <box tag>: lease_run on a fresh state dir
one() {
  rm -rf "$T/lease-state"; lease_run "$3" "$4" five.example.test
  if [[ $n -eq $2 ]]; then pass "$1: $2 note(s)"; else fail "$1 (sent=$n want=$2 out=$out)"; fi
}
for v in '"boxa"' "'boxa'" BOXA 'boxa\r' 'boxa # this box' '"boxa" # this box'; do
  ENVF="SPOOL_BOX_TAG=$v\n" one "15. box.env SPOOL_BOX_TAG=$v" 1 "c-003@boxa $NOW" -
  SPOOL_BOX_TAG="$(printf "$v.")"; SPOOL_BOX_TAG="${SPOOL_BOX_TAG%.}"; export SPOOL_BOX_TAG
  one "15. the environment, $v" 1 "c-003@boxa $NOW" -
  unset SPOOL_BOX_TAG
done
ENVF='export SPOOL_BOX_TAG=boxa\n' one "15. box.env with export in front" 1 "c-003@boxa $NOW" -
ENVF='SPOOL_BOX_TAG=other\nSPOOL_DESK_BOX=boxa\n' one "15. the desk box is the lease's name" 1 "c-003@boxa $NOW" -
ENVF='SPOOL_BOX_TAG="BOXA"\n' one "15. another box's lease, own name quoted" 0 "c-003@boxb $NOW" -

# 16 ------------------------------------------------------------------------
one "16. a lease not renewed for 10 min" 1 "c-003@boxb $((NOW - 600))" boxa
one "16. a lease with no time" 1 "c-003@boxb" boxa
one "16. a lease whose time is no number" 1 "c-003@boxb soon" boxa
one "16. a lease 100 s old" 0 "c-003@boxb $((NOW - 100))" boxa
one "16. a lease ahead of this clock" 0 "c-003@boxb $((NOW + 600))" boxa
AGE="c-003@boxb 900 $NOW" one "16. a fresh copy, the holder silent 900 s on the hub" 1 "c-003@boxb $NOW" boxa
AGE="c-003@boxb - $NOW" one "16. a fresh copy, the holder silent over a day" 1 "c-003@boxb $NOW" boxa
AGE="c-003@boxb 56 $NOW" one "16. a fresh copy, the holder renews" 0 "c-003@boxb $NOW" boxa
AGE="c-002@boxc 900 $NOW" one "16. the silence of another holder" 0 "c-003@boxb $NOW" boxa
# shellcheck source=/dev/null
out=$(set -euo pipefail; source "$FUNC_SH"; export SPOOL_ROOT="$T/none"; rc=0; cert_expiry_other_holder || rc=$?; echo "rc=$rc") 2>&1
if [[ "$out" == rc=1 ]]; then pass "16. no lease, no box.env under set -euo pipefail: rc 1"; else fail "16. set -euo pipefail ($out)"; fi

echo "=========================================="
echo "tls-cert-expiry: $fails failure(s)"
echo "=========================================="
[[ "$fails" -eq 0 ]]
