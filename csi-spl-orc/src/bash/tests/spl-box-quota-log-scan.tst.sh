#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spl_box_quota_log_scan (SPL-10227) prints the newest weekly limit
#          entry of the claude transcripts unless a real answer is newer, and
#          reads no more than it needs to know that: newest file first, stop at
#          the first newer answer.
#          1. RED CONTROL: 12 newer files, the newest one large -> one file is
#             opened (all 12 before SPL-10227).
#          2-9. the result is the same as before in each edge case.
#------------------------------------------------------------------------------
set -uo pipefail
PROJ_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
source "$PROJ_ROOT/lib/bash/funcs/spl-box-quota.func.sh"

NOW="$(date +%s)"
iso() { date -u -d "@$(( NOW - $1 ))" +%Y-%m-%dT%H:%M:%S.000Z; }
# ent MODEL TEXT AGE_S -> one transcript line, as the CLI writes it
ent() {
  printf '{"type":"assistant","timestamp":"%s","message":{"model":"%s","content":[{"type":"text","text":"%s"}]}}\n' "$(iso "$3")" "$1" "$2"
}
LIMIT="You've hit your weekly limit · resets 8pm (UTC)"
HELD="$LIMIT"$'\n'"$(iso 3600)"
# fresh: an empty transcript dir $D whose limit entry is one hour old
fresh() { D="$T/$1/-opt-x"; mkdir -p "$D"; ent "<synthetic>" "$LIMIT" 3600 >"$D/limit.jsonl"; touch -d "@$(( NOW - 3600 ))" "$D/limit.jsonl"; }
scan() { spl_box_quota_log_scan "$D" 1440; }
# is WANT NAME: the scan prints WANT and exits 0, under pipefail
is() { local out rc; out="$(scan)"; rc=$?; [[ "$out" == "$1" && "$rc" == 0 ]] && pass "$2" || fail "$2 (rc=$rc): $out"; }

# the counting grep: logs each transcript the answer pass opens, one at a time
mkdir "$T/bin"
cat >"$T/bin/grep" <<'S'
#!/usr/bin/env bash
[[ " $* " == *' "type":"assistant" '* ]] || exec "$REAL_GREP" "$@"
for f in "$@"; do
  [ -f "$f" ] || continue
  echo "$f" >>"$OPENED"
  "$REAL_GREP" -h -F '"type":"assistant"' "$f"; rc=$?
  (( rc < 2 )) || exit "$rc"
done
S
chmod +x "$T/bin/grep"
REAL_GREP="$(command -v grep)"; export REAL_GREP OPENED="$T/opened"

fresh one
for i in $(seq 1 11); do
  ent claude-x "old work" 1800 >"$D/s$i.jsonl"; touch -d "@$(( NOW - 1000 - i ))" "$D/s$i.jsonl"
done
# larger than the pipe, so a reader that goes on after the answer is seen
{ ent claude-x "first" 60; yes "$(ent claude-x "$(printf 'x%.0s' {1..900})" 50)" | head -n 2000; } >"$D/new.jsonl" # sigpipe-ok: the status is not read
touch -d "@$(( NOW - 50 ))" "$D/new.jsonl"
: >"$OPENED"; out="$(PATH="$T/bin:$PATH" scan)"; rc=$?
[[ -z "$out" && "$rc" == 0 && "$(cat "$OPENED")" == "$D/new.jsonl" ]] &&
  pass "1. RED CONTROL a newer answer in the newest of 12 files -> that file only is opened" ||
  fail "1. opened $(wc -l <"$OPENED") files, rc=$rc, out=$out"

mkdir -p "$T/none"; D="$T/none"; is "" "2. no transcript -> nothing"
ent claude-x "Done" 60 >"$D/a.jsonl"; is "" "2. answers, no limit entry -> nothing"
fresh alone; is "$HELD" "3. a limit entry, no answer since -> its text and time"
ent "<synthetic>" "API Error" 60 >"$D/b.jsonl"; is "$HELD" "4. only synthetic answers after it -> still held"
ent claude-x "before" 7200 >"$D/c.jsonl"; is "$HELD" "5. a file written since, its real answers older than the entry -> still held"

fresh old
{ ent claude-x "before" 90000; ent claude-x "after" 30; } >"$D/long.jsonl"
is "" "6. a newer answer at the end of an old file still being written -> lifted"

fresh half
{ ent claude-x "before" 7200; ent claude-x "after" 30 | cut -c1-50 | tr -d '\n'; } >"$D/h.jsonl"
is "$HELD" "7. a last line cut inside its timestamp -> still held"
{ ent claude-x "before" 7200; ent claude-x "after" 30 | cut -c1-90 | tr -d '\n'; } >"$D/h.jsonl"
is "" "7. a last line cut after its timestamp -> lifted"

fresh sp; mkdir "$D/a dir"; ent claude-x "after" 30 >"$D/a dir/my file.jsonl"
is "" "8. a dir and a file name with spaces -> read, lifted"

fresh days
ent "<synthetic>" "$LIMIT" 172800 >"$D/limit.jsonl"
is "$LIMIT"$'\n'"$(iso 172800)" "9. a limit entry two days old, no answer since -> still held"

echo "spl-box-quota-log-scan: $fails failure(s)"
[ "$fails" -eq 0 ]
