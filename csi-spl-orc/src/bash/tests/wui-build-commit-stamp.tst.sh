#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: workflow 30 bakes the commit it deploys into the page, the same one
# it writes to build.json, also when a dispatch names an older sha (SPL-9289:
# prd showed the "new version" bar for ever, the page had trunk head's commit).
# Runs the workflow's OWN stamp and check scripts and nuxt.config.ts's OWN
# buildCommit expression, for inputs.sha = OLD at trunk head HEAD:
#   1. every generate step bakes OLD, and so does build.json
#   2. the check sits between the last generate/stamp and the firebase deploy
#   3. the check passes on equal commits; CONTROL: it fails on a page with
#      another commit and on a page with none
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TEST_DIR/../../../.." && pwd)
WF="${WF:-$REPO/.github/workflows/30_wui-build-deploy.yml}"
NUXT="$REPO/csi-spl-wui/nuxt.config.ts"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
HEAD_SHA=$(printf 'a%.0s' {1..40}); OLD_SHA=$(printf 'b%.0s' {1..40})
PUB="$T/.output/public"; mkdir -p "$PUB"

# writes gen.<i> (the NUXT_PUBLIC_BUILD_COMMIT each generate step gets),
# stamp.sh, check.sh and order (ok | why not)
python3 - "$WF" "$T" "$OLD_SHA" "$HEAD_SHA" <<'PY'
import re, sys, yaml
wf, out, old, head = sys.argv[1:]
job = yaml.safe_load(open(wf))["jobs"]["deploy"]
def ev(v, env):
    v = str(v).replace("${{ inputs.sha || github.sha }}", old).replace("${{ github.sha }}", head)
    return re.sub(r"\$\{\{ env\.(\w+) \}\}", lambda m: env.get(m[1], ""), v)
env = {k: ev(v, {}) for k, v in job["env"].items()}
steps = job["steps"]
gens = [i for i, s in enumerate(steps) if "pnpm run generate" in s.get("run", "")]
for n, i in enumerate(gens, 1):
    e = {**env, **steps[i].get("env", {})}
    open(f"{out}/gen.{n}", "w").write(ev(e.get("NUXT_PUBLIC_BUILD_COMMIT", ""), env))
at = lambda f: next((i for i, s in enumerate(steps) if f(s)), -1)
stamp = at(lambda s: "> .output/public/build.json" in s.get("run", ""))
check = at(lambda s: s.get("id") == "samecommit")
dep = at(lambda s: s.get("id") == "deploy")
open(f"{out}/stamp.sh", "w").write(steps[stamp]["run"])
open(f"{out}/deploy_sha", "w").write(env["DEPLOY_SHA"])
if check >= 0: open(f"{out}/check.sh", "w").write(steps[check]["run"])
ok = max(gens + [stamp]) < check < dep and not steps[check].get("continue-on-error")
open(f"{out}/order", "w").write("ok" if ok else f"generate {gens}, stamp {stamp}, check {check}, deploy {dep}")
PY

# page <NUXT_PUBLIC_BUILD_COMMIT>: index.html as nuxt.config.ts would bake it
expr=$(sed -nE 's/^ *buildCommit: (.*),$/\1/p' "$NUXT")
page() {
  local c
  c=$(NUXT_PUBLIC_BUILD_COMMIT="$1" GITHUB_SHA="$HEAD_SHA" node -p "$expr") || c=""
  printf '<html><script>window.__NUXT__={config:{public:{appVersion:"1.2.3",buildCommit:"%s",buildRun:"1"}}}</script>\n' "$c" >"$PUB/index.html"
}
check() { (cd "$T" && bash --noprofile --norc -eo pipefail check.sh >log 2>&1); }

(cd "$T" && DEPLOY_SHA=$(<deploy_sha) GITHUB_RUN_ID=1 VERSION=1.2.3 bash --noprofile --norc -eo pipefail stamp.sh >/dev/null)
json=$(jq -r .commit "$PUB/build.json")
[[ "$json" == "$OLD_SHA" ]] && pass "build.json names the dispatched sha" || fail "build.json names '$json'"

n=0
for g in "$T"/gen.*; do
  n=$((n + 1)); page "$(<"$g")"
  grep -q "buildCommit:\"$OLD_SHA\"" "$PUB/index.html" && pass "generate step $n bakes the dispatched sha" \
    || fail "generate step $n bakes another commit than build.json ($(grep -o 'buildCommit:"[^"]*"' "$PUB/index.html"))"
done
[[ $n -ge 2 ]] || fail "expected 2 generate steps in $(basename "$WF"), found $n"

[[ "$(<"$T/order")" == ok ]] && pass "the check runs after generate and stamp, before the firebase deploy" \
  || fail "no commit check before the deploy: $(<"$T/order")"

if [[ -s "$T/check.sh" ]]; then
  page "$OLD_SHA"; check && pass "the check passes on equal commits" || fail "equal commits refused: $(<"$T/log")"
  page ""; check; rc=$?
  [[ $rc -ne 0 ]] && grep -q "$HEAD_SHA" "$T/log" && pass "CONTROL: a page with trunk head's commit fails the check" \
    || fail "CONTROL: a mismatch passed (rc $rc)"
  echo '<html></html>' >"$PUB/index.html"; check; rc=$?
  [[ $rc -ne 0 ]] && grep -q 'no commit' "$T/log" && pass "CONTROL: a page with no commit fails the check" \
    || fail "CONTROL: a page with no commit passed (rc $rc)"
fi

echo "--- $fails failure(s)"
[[ $fails -eq 0 ]]
