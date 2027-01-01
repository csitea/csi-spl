#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-10288 - the orc-suite job of 10_ci-quality.yml starts with a
# filled Go build cache, and losing that cache never costs more than time.
#   a. it restores go-orc-suite- on GOCACHE before run-all-tests.sh, hosted
#      runners only, and a failed or slow download cannot fail the job
#   b. it saves only after the tests, from shard 1 on master, on an exact
#      miss, never on a pull request, and under the size cap
#   CONTROLS: a copy with each rule broken is reported, one planted at a time
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
# problems <plant> -> one line per broken rule of wf 10 with that plant applied
problems() {
  python3 - "$APP_ROOT/.github/workflows/10_ci-quality.yml" "$1" <<'PY'
import sys, yaml
st = yaml.safe_load(open(sys.argv[1]))["jobs"]["orc-suite"]["steps"]; plant = sys.argv[2]
def find(pred): return next((i for i, s in enumerate(st) if pred(s)), None)
def cache(kind): return find(lambda s: str(s.get("uses", "")).startswith("actions/cache/%s@" % kind) and "gocache" in str(s["with"]["path"]))
R, V = cache("restore"), cache("save")
if R is None: sys.exit(print("orc-suite restores no Go build cache"))
if V is None: sys.exit(print("orc-suite saves no Go build cache"))
F = find(lambda s: s.get("id") == "gocache-fill")
if F is None: sys.exit(print("no gocache-fill step decides the save"))
def drop(i, text):
    assert text in st[i]["if"], text
    st[i]["if"] = st[i]["if"].replace(text, "true")
guards = ["github.event_name != 'pull_request'", "github.event_name != 'pull_request_target'", "github.ref == 'refs/heads/master'",
          "matrix.shard == 1", "runner.environment == 'github-hosted'", "steps.gocache-restore.outputs.cache-hit != 'true'"]
if plant.startswith("guard"): drop(F, guards[int(plant[5:])])
if plant == "self-hosted": drop(R, guards[4])
if plant == "red": del st[R]["continue-on-error"]
if plant == "uncapped": st[V]["if"] = "${{ always() }}"
if plant == "late": st.append(st.pop(R)); R = cache("restore"); V = cache("save"); F = find(lambda s: s.get("id") == "gocache-fill")
T = find(lambda s: s.get("name") == "run-all-tests.sh"); r, f, v = st[R], st[F], st[V]
bad = []
if not R < T < F < V: bad.append("the order is not restore, tests, fill, save")
if r.get("id") != "gocache-restore" or not r["with"]["key"].startswith("go-orc-suite-"): bad.append("the restore has not its own id and key prefix")
if "setup-go.outputs.go-version" not in r["with"]["key"] or not r["with"].get("restore-keys"): bad.append("the key names no go version, or has no restore-keys")
if guards[4] not in str(r.get("if")): bad.append("a self-hosted runner restores over its shared GOCACHE")
for s in (r, f, v):
    if s.get("continue-on-error") is not True: bad.append("%r can fail the job" % s["name"])
if not r.get("timeout-minutes"): bad.append("a hung download has no time limit")
bad += ["the fill and save run without: " + g for g in guards if g not in f["if"]]
if "||" in f["if"]: bad.append("the fill's condition has an or")
if "ci-cache-save-cap.sh" not in f["run"] or "-delete" not in f["run"]: bad.append("the fill does not trim and cap")
if v.get("if") != "${{ steps.gocache-fill.outputs.save == 'true' }}": bad.append("the save does not wait for the cap's save=true")
if v["with"]["key"] != "${{ steps.gocache-restore.outputs.cache-primary-key }}": bad.append("the save does not write the restore's key")
print("\n".join(bad), end="")
PY
}
p=$(problems none 2>&1)
[[ -z "$p" ]] && pass "orc-suite restores its own Go cache before the tests; only shard 1 on master saves it, never a pull request" || fail "$(tr '\n' '|' <<<"$p")"
for c in guard0 guard1 guard2 guard3 guard4 guard5 self-hosted red uncapped late; do
  p=$(problems "$c" 2>/dev/null)
  [[ -n "$p" ]] && pass "CONTROL $c: reported (${p%%$'\n'*})" || fail "CONTROL $c: the broken copy passed"
done
[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
