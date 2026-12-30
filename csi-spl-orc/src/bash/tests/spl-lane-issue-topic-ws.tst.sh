#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the topic probe of do_spl_lane_issue (spl-lane-issue-topic-ws.func.sh,
# SPL-10083 round 1 CODE W4 and W6) against a fake `spool` binary: a failed
# read logs only the binary's stderr, never a post of the other workspace; a
# failed read is asked once more; a read with no post is "not this
# workspace's", never a failure.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
export IN_ORC_RUN="spl-lane-issue-topic-ws"
fails=0

mkdir -p "$T/desk/spool"
# The fake spool: FAKE_MODE plant = an error, a post on stdout, then exit 1; flaky =
# fails its first call, then answers a post; none = answers no post.
cat >"$T/spool" <<'EOF_SP'
#!/bin/bash
n=$(( $(cat "$FAKE_N" 2>/dev/null || echo 0) + 1 )); echo "$n" >"$FAKE_N"
case "$FAKE_MODE" in
  plant) echo "dial tcp: connection refused" >&2; echo '{"msg_id":"m1","from":"c-9","body":"PLANTED-SECRET-POST"}'; exit 1 ;;
  flaky) (( n == 1 )) && { echo "hub: unavailable" >&2; exit 1; }; echo '{"msg_id":"m2","from":"c-9","body":"x"}' ;;
  none) : ;;
esac
EOF_SP
chmod +x "$T/spool"
probe() {  # MODE -> $T/o, rc
  : >"$T/n"
  SNIPPET='spl_desk_dir() { echo "$T/desk"; }; spl_lane_issue_topic_ask dev acme box-a 8fb04ca9-e5d5-4000-af23-c92177d8e4a6' \
    in_orc T="$T" SPL_SPOOL="$T/spool" SPL_HUB_URL=https://hub.example.com FAKE_N="$T/n" FAKE_MODE="$1" >"$T/o" 2>&1; rc=$?
}

# 1. W6: a post on stdout, then a failure: the log has the error, 0 of the post.
# RED before: the WARN line carried the post (2>&1, tail -1 of both streams).
probe plant
[[ $rc -eq 2 && "$(grep -c PLANTED-SECRET-POST "$T/o")" == 0 ]] && grep -q 'WARN hub-tail of topic 8fb04ca9-e5d5-4000-af23-c92177d8e4a6 in acme: rc 1: dial tcp: connection refused' "$T/o" &&
  pass "1. a failed read logs its stderr only: 0 of the planted post" || fail "1. (rc=$rc): $(cat "$T/o")"
[[ "$(cat "$T/n")" == 2 ]] && pass "1. ... asked twice (one retry)" || fail "1. calls: $(cat "$T/n")"

# 2. W4: one retry: the second read answers, the probe hits.
probe flaky
[[ $rc -eq 0 && "$(cat "$T/n")" == 2 ]] && pass "2. a read that fails once, then answers: a hit" || fail "2. (rc=$rc, calls $(cat "$T/n")): $(cat "$T/o")"

# 3. Control: a read with no post is "none" (rc 1), asked once, nothing logged.
probe none
[[ $rc -eq 1 && "$(cat "$T/n")" == 1 && ! -s "$T/o" ]] && pass "3. control: no post = not this workspace's topic, asked once, no WARN" || fail "3. (rc=$rc, calls $(cat "$T/n")): $(cat "$T/o")"

echo "spl-lane-issue-topic-ws: $fails failure(s)"
[[ $fails -eq 0 ]]
