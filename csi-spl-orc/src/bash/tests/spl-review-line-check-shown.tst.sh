#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: what an agy reviewer was shown (SPL-9576), the part of
#          do_spl_review_line_check in spl-review-line-shown.{func.sh,py}, on
#          synthetic sessions and a fixture repo in a temp dir.
#   1. RED CONTROL: a changed code file whose middle was cut from a tool output
#      and never opened -> MISSING SHOWN with file and lines, exit 3 (the check
#      before SPL-9576: OK, exit 0)
#   2. the same session passes once a later output shows the lines: a slice,
#      the opened full-output file, a background task's end; or a second log:
#   3. a cut in a test file, in a file that did not change, in comment lines
#      only, or of a test log that happens to hold a changed line -> passes
#   4. the short log is never read: lines only in transcript.jsonl do not count
#      as shown, and a cut only there refuses nothing
#   5. fails open, never in silence: no full log, a full log of an unknown
#      form, a cut whose full text is gone, a log on another box -> WARN
#   6. a TESTS half is not held to it (its brief here, or the brief the session
#      opened); a CODE half is; a TESTS brief of another sha is not its brief
#   7. RED CONTROL: a line shown only in the brief or in the agent's own prose
#      does not count as shown -> exit 3
#   8. a FAIL and a reviewer of another vendor are not held to it
#   9. lines never printed at all (no cut) -> a NOTE, exit 0
#  10. a log read through `sudo -n -u <owner>` is judged the same
#  11. RED CONTROL: a failing git diff (a root commit has no parent) or a
#      failing verdict -> WARN SHOWN, exit 0, never silence or a refusal
#  12. RED CONTROL: code that looks like a comment is asked for (a CSS `*`
#      rule, a wrapped `* b`, code after or above a comment); a comment is not,
#      also one over several lines that began in an unchanged line
#  13. the cut mark quoted in the code under review is no cut
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

# the repo: the reviewed commit adds 40 code lines and 3 comment lines to
# run/a.sh, 40 lines to tests/a.tst.sh; run/old.sh does not change
R="$T/repo"; mkdir -p "$R/run" "$R/tests"
g() { git -C "$R" -c user.name=t -c user.email=t@example.com "$@"; }
for i in $(seq 40); do echo "old_$i=\"kept value $i\""; done >"$R/run/old.sh"
echo '#!/bin/bash' >"$R/run/a.sh"
g init -q && g add run && g commit -qm base
{ for i in $(seq 40); do echo "step_$i \"value $i\" || return $i"; done; for i in 1 2 3; do echo "# remark $i on the step"; done; } >>"$R/run/a.sh"
for i in $(seq 40); do echo "check_$i \"value $i\" || fail $i"; done >"$R/tests/a.tst.sh"
g add run tests && g commit -qm change
SHA="$(g rev-parse HEAD)"

# mk <dir> <event>...: a session of a-901 in <dir>/brain/<uuid>. Events:
#   cmd:<command>:<file>       a command output that shows <file> whole
#   cut:<command>:<file>:<a>-<b>  the same with lines a..b cut, the whole in
#                              steps/<n>/output.txt
#   task:<command>:<file>      a command that ends in the background
#   read:<path>:<file>         read_file of <path>, showing <file>
#   prose:<file>               the agent's own words
# The short log gets the same records unless `short:<file>` gives its own.
U=11111111-2222-4333-8444-555555555555
cat >"$T/mk.py" <<'PY'
import json, os, sys
root, events = sys.argv[1], sys.argv[2:]
sysd = os.path.join(root, "brain", "11111111-2222-4333-8444-555555555555", ".system_generated")
os.makedirs(os.path.join(sysd, "logs"))
recs, step = [], 0
def add(**k):
    global step
    recs.append(dict(step_index=step, **k))
    step += 1
def call(name, **args):
    add(type="PLANNER_RESPONSE", source="MODEL", tool_calls=[{"name": name, "args": args}])
def out(text):
    add(type="GENERIC", source="MODEL", status="DONE", content="Command output:\n" + text)
def cut(text, a, b):
    d = os.path.join(sysd, "steps", str(step))
    os.makedirs(d)
    with open(os.path.join(d, "output.txt"), "w") as fh:
        fh.write(text)
    ls = text.split("\n")
    out("The tool's output was truncated due to being too long. You can find the full output in a file at file://%s/output.txt.\n\n%s\n<truncated 5000 of 15000 bytes from the middle of the output>\n%s"
        % (d, "\n".join(ls[:a - 1]), "\n".join(ls[b:])))
read = lambda f: open(f).read()
short = None
add(type="USER_INPUT", source="USER_EXPLICIT", content="Your spool agent id is a-901.")
call("run_command", CommandLine="bash tests/a.tst.sh")
out("40 PASS")
for e in events:
    kind, _, rest = e.partition(":")
    p = rest.split(":")
    if kind == "cmd":
        call("run_command", CommandLine=p[0]); out(read(p[1]))
    elif kind == "cut":
        call("run_command", CommandLine=p[0]); cut(read(p[1]), *map(int, p[2].split("-")))
    elif kind == "task":
        call("run_command", CommandLine=p[0]); n = step
        add(type="GENERIC", source="MODEL", status="RUNNING", content="Tool is running as a background task")
        add(type="SYSTEM_MESSAGE", source="SYSTEM", content="[Message] sender=x/task-%d priority=HIGH content=Task id \"x/task-%d\" finished with result:\n%s" % (n, n, read(p[1])))
    elif kind == "read":
        call("read_file", Path=p[0]); out(read(p[1]))
    elif kind == "prose":
        add(type="PLANNER_RESPONSE", source="MODEL", content=read(p[0]), thinking=read(p[0]))
    elif kind == "short":
        short = read(p[0])
def dump(name, rs):
    with open(os.path.join(sysd, "logs", name), "w") as fh:
        fh.writelines(json.dumps(r) + "\n" for r in rs)
dump("transcript_full.jsonl", recs)
if short is not None:
    recs[-1] = dict(recs[-1], content=short)
dump("transcript.jsonl", recs)
PY
n=0
mk() { n=$((n + 1)); D="$T/s$n"; python3 -I "$T/mk.py" "$D" "$@"; S="$D/brain/$U/.system_generated"; L="$S/logs/transcript.jsonl"; }

rl() { echo "review: ${3:-a-901}@${4:-box-a} ${5:-agy} ${2:-PASS} $SHA ran: bash a.tst.sh | read: 40 PASS${6:-} | log: ${3:-a-901}@${4:-box-a}:$1"; }
chk() { SNIPPET='do_spl_review_line_check' IN_ORC_RUN=spl-review-line-check in_orc SPOOL_WT_ROOT=/opt/x-wt REVIEW_LINE_BOX=box-a SPOOL_ROOT="$T/spool" REVIEW_LINE_REPO="$R" "$@" 2>&1; }
# want <rc> <text or -> <what>: the check of $L ($LINE when set)
want() {
  out="$(chk REVIEW_LINE="${LINE:-$(rl "$L")}")"; rc=$?; LINE=''
  if [[ $rc -eq $1 ]] && [[ "$2" == - && "$out" != *"MISSING SHOWN"* && "$out" != *"WARN SHOWN"* || "$2" != - && "$out" == *"$2"* ]]; then pass "$3"; else fail "$3 (rc $rc: $out)"; fi
}
mkdir -p "$T/spool"
SHOW="git show $SHA -- run/a.sh"
g show "$SHA" -- run/a.sh >"$T/diff"           # 'step_1' is line 12 of it
g show "$SHA" -- tests/a.tst.sh >"$T/tdiff"
first=$(grep -n '^+step_10 ' "$T/diff" | cut -d: -f1)
CUT="cut:$SHOW:$T/diff:$first-$((first + 10))" # step_10..step_20, a.sh lines 11..21

# 1. ---------------------------------------------------------------------------
mk "$CUT"
want 3 "MISSING SHOWN run/a.sh lines 11-21:" "1. RED: a cut of a changed code file, never opened -> refused, file and lines named, exit 3"
[[ "$out" == *"OK 1 of 1"* ]] && pass "1. the ran: part of the same line still reads OK (all the check said before)" || fail "1. ran: ($out)"

# 2. ---------------------------------------------------------------------------
sed -n 11,21p "$R/run/a.sh" >"$T/slice"; sed -n 11,15p "$R/run/a.sh" >"$T/part"
mk "$CUT" "cmd:git show $SHA#run/a.sh | sed -n 11,21p:$T/slice"
want 0 "SHOWN OK" "2. a later slice shows the lines -> passes (a real cut, every line shown elsewhere)"
mk "$CUT" "read:/x/brain/$U/.system_generated/steps/4/output.txt:$T/diff"
want 0 "SHOWN OK" "2. the full-output file opened -> passes"
mk "$CUT" "task:git diff:$T/diff"
want 0 "SHOWN OK" "2. a background command's result shows them -> passes"
mk "$CUT" "cmd:sed -n 11,15p run/a.sh:$T/part"
want 3 "run/a.sh lines 16-21:" "2. control: only part of the cut read -> refused for the rest"
mk "$CUT"; L1="$L"; mk "cmd:cat run/a.sh:$T/slice"
LINE="$(rl "$L1") | log: a-901@box-a:$L"
want 0 "SHOWN OK" "2. a review split over two sessions: cut in one, shown in the other -> passes"

# 3. ---------------------------------------------------------------------------
mk "cmd:$SHOW:$T/diff" "cut:git show $SHA -- tests/a.tst.sh:$T/tdiff:12-30"
want 0 - "3. a cut in a test file -> passes"
mk "cmd:$SHOW:$T/diff" "cut:cat run/old.sh:$R/run/old.sh:5-30"
want 0 - "3. a cut in a file that did not change -> passes"
c=$(grep -n '^+# remark 1' "$T/diff" | cut -d: -f1)
mk "cut:$SHOW:$T/diff:$c-$((c + 2))"
want 0 - "3. only comment lines cut -> passes"
{ echo "suite log"; cat "$T/slice"; echo "end"; } >"$T/tlog"
grep -v '^+step_1[0-9] \|^+step_20 ' "$T/diff" >"$T/less"
mk "cmd:$SHOW:$T/less" "cut:bash suite.sh:$T/tlog:2-12"
want 0 "NOTE SHOWN 11 of 40" "3. a cut test log that holds the same lines is no look at the code -> not refused"

# 4. ---------------------------------------------------------------------------
mk "$CUT" "short:$T/diff"
want 3 "MISSING SHOWN run/a.sh lines 11-21:" "4. RED: the lines stand only in the short log -> refused"
printf 'x\n<truncated 9000 bytes>\ny\n' >"$T/abridged"
mk "cmd:$SHOW:$T/diff" "short:$T/abridged"
want 0 "SHOWN OK" "4. a cut mark only in the short log -> passes"

# 5. ---------------------------------------------------------------------------
mk "$CUT"; rm "$S/logs/transcript_full.jsonl"
want 0 "WARN SHOWN" "5. no full log -> one WARN, not refused"
[[ $(grep -c 'WARN SHOWN' <<<"$out") -eq 1 && "$out" != *"SHOWN OK"* ]] && pass "5. exactly one WARN and no SHOWN OK" || fail "5. one WARN ($out)"
mk "$CUT"; echo '{"kind":"other","text":"x"}' >"$S/logs/transcript_full.jsonl"
want 0 "in a form this check knows" "5. a full log of an unknown form -> WARN, not refused"
mk "$CUT"; rm -r "$S/steps"
want 0 "is gone" "5. the full text of the cut is gone -> WARN, not refused"
[[ "$out" != *"SHOWN OK"* ]] && pass "5. and no SHOWN OK beside it" || fail "5. gone ($out)"
out="$(chk REVIEW_LINE="$(rl /x/transcript.jsonl PASS a-901 box-b)" REVIEW_LINE_SYNTAX=1)"; rc=$?
[[ $rc -eq 0 && "$out" == *"WARN SHOWN not checked here"*"SYNTAX OK"* ]] && pass "5. a log on another box -> SYNTAX OK with a WARN" || fail "5. other box (rc $rc: $out)"

# 6. ---------------------------------------------------------------------------
B="$T/spool/a-901/lifetime"; mkdir -p "$B"
mk "$CUT"
printf 'Head: %s\nReview-Half: TESTS\n' "$SHA" >"$B/brief.md"
want 0 - "6. a TESTS half -> not held to it"
printf 'Head: %s\nReview-Half: CODE\n' "$SHA" >"$B/brief.md"
want 3 "MISSING SHOWN" "6. control: a CODE half -> refused"
printf 'Head: %040d\nReview-Half: TESTS\n' 7 >"$B/brief.md"
want 3 "MISSING SHOWN" "6. control: a TESTS brief of another sha -> refused"
rm "$B/brief.md"
printf 'Review-Half: TESTS\n' >"$T/tb"
mk "read:/x/dispatch/briefs/r7.md:$T/tb" "$CUT"
want 0 - "6. the brief the session itself opened says TESTS -> not held to it"
mk "$CUT" "cmd:git show $SHA#doc.md:$T/tb"
want 3 "MISSING SHOWN" "6. control: 'Review-Half: TESTS' in the code under review is no brief -> refused"

# 7. ---------------------------------------------------------------------------
mk "read:/x/dispatch/briefs/r7.md:$T/slice" "$CUT"
want 3 "MISSING SHOWN run/a.sh lines 11-21:" "7. RED: the lines stand only in the brief -> refused"
mk "$CUT" "cmd:spool recv --as a-901:$T/slice"
want 3 "MISSING SHOWN" "7. RED: only in the agent's mail -> refused"
mk "$CUT" "prose:$T/slice"
want 3 "MISSING SHOWN" "7. RED: only in the agent's own prose -> refused"

# 8. ---------------------------------------------------------------------------
mk "$CUT"
LINE="$(rl "$L" FAIL a-901 box-a agy '; W1 run/a.sh:3 wrong')"
want 0 - "8. a FAIL is not held to it"
mkdir -p "$T/plain"; cp -r "$S/logs" "$S/steps" "$T/plain/"
LINE="$(rl "$T/plain/logs/transcript.jsonl" PASS c-901 box-a claude)"
want 0 - "8. a reviewer of another vendor is not held to it"

# 9. ---------------------------------------------------------------------------
mk "cmd:git show --stat:$T/tb"
want 0 "NOTE SHOWN 40 of 40 changed code lines were never printed" "9. never printed at all, no cut -> NOTE, exit 0"

# 10. --------------------------------------------------------------------------
mk "$CUT"
out="$(SNIPPET='_spl_review_line_owner() { echo other-user; }
  sudo() { echo "$*" >>"$STUB_LOG"; chmod u+r "$(dirname "$LOCKED")"/*; shift 3; "$@"; local r=$?; chmod u-r "$LOCKED"; return $r; }
  chmod u-r "$LOCKED"; [[ -r "$LOCKED" ]] && echo ROOT; do_spl_review_line_check' IN_ORC_RUN=spl-review-line-check in_orc \
  LOCKED="$L" REVIEW_LINE_BOX=box-a SPOOL_ROOT="$T/spool" REVIEW_LINE_REPO="$R" REVIEW_LINE="$(rl "$L")" 2>&1)"; rc=$?
chmod u+r "$L"
if [[ "$out" == ROOT* ]]; then echo "NOTE 10. run as root: an unreadable log cannot be made"
elif [[ $rc -eq 3 && "$out" == *"NOTE read as other-user"*"MISSING SHOWN run/a.sh lines 11-21:"* ]]; then pass "10. a log read through sudo -n -u <owner> is judged the same"
else fail "10. sudo (rc $rc: $out)"; fi

# 11. --------------------------------------------------------------------------
ROOT="$(g rev-list --max-parents=0 HEAD)"
mk "$CUT"
LINE="$(rl "$L")"; LINE="${LINE//$SHA/$ROOT}"
want 0 "WARN SHOWN not checked: the change set of ${ROOT:0:12}" "11. RED: git diff fails -> WARN, not silence"
mk "$CUT"
out="$(SNIPPET='python3() { [[ "${*: -2:1}" != judge ]] || return 1; command python3 "$@"; }
  do_spl_review_line_check' IN_ORC_RUN=spl-review-line-check in_orc REVIEW_LINE_BOX=box-a SPOOL_ROOT="$T/spool" REVIEW_LINE_REPO="$R" REVIEW_LINE="$(rl "$L")" 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == *"WARN SHOWN not checked: the verdict"* ]] && pass "11. RED: the verdict fails -> WARN, not refused" || fail "11. judge (rc $rc: $out)"

# 12. --------------------------------------------------------------------------
C="$T/code"; mkdir -p "$C/src" "$C/locales"
c() { git -C "$C" -c user.name=t -c user.email=t@example.com "$@"; }
printf '/*\n * kept\n */\nconst k = 1\n' >"$C/src/a.ts"; echo 'const gone = 1' >"$C/src/gone.ts"
c init -q && c add src && c commit -qm base
printf '%s\n' '/*' ' * kept' ' * comment 3' ' */' 'const k = 1' '' '/* guard */ return x7;' 'const y = a8' '  * b9;' \
  '/* comment 10' '   comment 11 */' 'code12()' 'code13() /* tail */' '/* c14 */ // c14' '// comment 15' '/* {} */ }' >"$C/src/a.ts"
printf '%s\n' '* { margin: 1; }' '* + * { margin: 2; }' '/* comment 3' '* comment 4' '*/ .b5 {}' >"$C/src/app.css"
printf '%s\n' '<!-- tip --> <div>x1</div>' '<!-- comment 2' 'comment 3' '-->' '<p>x5</p>' | tee "$C/src/p.html" >"$C/src/p.vue"
printf '%s\n' '/* never closed' 'code2()' >"$C/src/open.go"
echo '{"k": "v"}' | tee "$C/locales/en.json" >"$C/README.md"
c rm -q src/gone.ts && c add . && c commit -qm change
mk "cmd:git show --stat:$T/tb"
LINE="$(rl "$L")"; LINE="${LINE//$SHA/$(c rev-parse HEAD)}" CR="$R" R="$C"
want 0 "NOTE SHOWN 14 of 14 changed code lines were never printed in this session (no cut, not refused): src/a.ts 7-9, 12-13; src/app.css 1-2, 5; src/open.go 1-2; src/p.html 1, 5; src/p.vue 1, 5" \
  "12. RED: the code lines, and only they, are asked for"
R="$CR"

# 13. --------------------------------------------------------------------------
{ cat "$T/less"; echo '+CUT="<truncated 5000 of 15000 bytes from the middle of the output>"'; } >"$T/quoted"
mk "cmd:$SHOW:$T/quoted"
want 0 "NOTE SHOWN 11 of 40" "13. RED: the cut mark quoted in the code is no cut -> NOTE, no WARN"

(( fails == 0 )) && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
