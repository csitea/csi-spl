#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: perf round 4, C6 - the deploy workflows overlap the BUILD with the
# test suite and gate only the irreversible steps. What must still hold:
#   hub (20)
#     1. SPL-8320: the dev deploy (`deploy`) does NOT wait for the suite, the
#        prd deploy (`deploy-prd`) needs test and runs only on test success
#        and on a dev leg that did not fail (the mint, the migrations and the
#        roll live in both); the two bodies
#        are equal but for needs/if/the env; prebuild failure never skips
#        either (!cancelled(), prebuild continue-on-error)
#     2. prebuild never mints (no DRY_RUN=0) and pushes only
#        ci-<sha>-v<version> tags, never the release tag itself
#     3. deploy promotes that exact tag (tags add) and still falls back to its
#        own build + push
#     4. verify still needs test success; deploy sets up Go even when the
#        image was promoted (do_spl_db_bootstrap builds spool, run 37071957656)
#   WUI (30)
#     5. the "Wait for the suite" gate sits before the mint, and every step
#        that claims a tag or touches the site comes after it
#     6. the gate polls the real test job name, and passes only when it is green
#     7. the bundle is generated again when the mint differs from the guess
#     8. starved is not red (c-333): a test job the hosted pool never ran
#        makes the leg run the suite itself (green passes, red fails); 21
#        re-dispatches a run lost only to the hosted queue and does not count
#        on an in-flight run that already lost a job, but a suite that ran red
#        still stops it -- unless that red is on an older sha than trunk head
#        and no run exists on head yet: then 21 dispatches once (SPL-1719)
#     9. a red DEPLOY job is not a red tree (SPL-4016): an in-flight 20 whose
#        dev deploy already failed is not counted on, and a run red only in a
#        deploy job is re-dispatched once per trunk head, never twice
#   CONTROLS: a prd deploy that loses `needs.test.result == 'success'` or
#   `needs.deploy.result != 'failure'` (a failed dev leg holds prd), a dev deploy that waits for test again, a step edited in one deploy body
#   only, a prebuild that pushes the release tag, and a WUI gate moved after
#   the mint are each reported.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
W="$APP_ROOT/.github/workflows"
fails=0
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

# hub_problems <wf file> -> one line per broken rule (empty = ok)
hub_problems() {
  python3 - "$1" <<'PY'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1])); j = wf["jobs"]; bad = []
def needs_of(job):
    n = job.get("needs") or []
    return [n] if isinstance(n, str) else n
d = j["deploy"]; dp = j.get("deploy-prd")
if dp is None:
    bad.append("no deploy-prd job")
    dp = d
if d["strategy"]["matrix"]["environment"] != ["dev"]: bad.append("deploy is not the dev leg")
if dp["strategy"]["matrix"]["environment"] != ["prd"]: bad.append("deploy-prd is not the prd leg")
if "test" in needs_of(d) or "needs.test" in str(d.get("if", "")): bad.append("the dev deploy waits for the suite (SPL-8320)")
if "prebuild" not in needs_of(d): bad.append("the dev deploy does not need prebuild")
pc = str(dp.get("if", ""))
if "test" not in needs_of(dp): bad.append("deploy-prd does not need test")
if "needs.test.result == 'success'" not in pc: bad.append("deploy-prd if: lacks needs.test.result == 'success'")
if "deploy" not in needs_of(dp) or "needs.deploy.result != 'failure'" not in pc: bad.append("deploy-prd rolls after a failed dev leg (SPL-8320 W1)")
for name, job in (("deploy", d), ("deploy-prd", dp)):
    if "!cancelled()" not in str(job.get("if", "")): bad.append(name + " if: lacks !cancelled() (a failed prebuild would skip it)")
for k in sorted(set(d) | set(dp)):
    if k in ("needs", "if"): continue
    a, b = d.get(k), dp.get(k)
    if k == "strategy":
        a = {**a, "matrix": {**a["matrix"], "environment": None}}; b = {**b, "matrix": {**b["matrix"], "environment": None}}
    if a != b: bad.append("deploy and deploy-prd differ in " + k)
p = j.get("prebuild")
if not p:
    bad.append("no prebuild job")
else:
    if p.get("continue-on-error") is not True: bad.append("prebuild is not continue-on-error")
    if "test" in str(p.get("needs", "")): bad.append("prebuild waits for test (no overlap)")
    body = "\n".join(str(s.get("run", "")) for s in p["steps"])
    if "DRY_RUN=0" in body: bad.append("prebuild runs something with DRY_RUN=0 (a mint or a release-tag push)")
    if 'pre="${ref%:*}:ci-${GITHUB_SHA}-v${img##*:}"' not in body: bad.append("prebuild does not push ci-<sha>-v<version>")
    if body.count("docker push") != 1 or 'docker push -q "$pre"' not in body: bad.append("prebuild pushes something other than the ci- tag")
steps = d["steps"]; ids = [s.get("id") for s in steps]
img = steps[ids.index("img")]["run"]
# the prebuilt copy is named by the plain version it baked; the minted tag
# may be the release key X.Y.Z-c<N> past 9.9.9
if 'pre="${IMAGE_REF%:*}:ci-${GITHUB_SHA}-v${VERSION}"' not in img or 'docker tags add "$pre" "$IMAGE_REF"' not in img:
    bad.append("deploy does not promote ci-<sha>-v<minted version>")
if not any("do_build_push_hub_image" in str(s.get("run", "")) for s in steps): bad.append("deploy lost its own build + push fallback")
if ids.index("ver") > ids.index("img"): bad.append("deploy reads the registry before the mint")
# the migrate step builds spool whether or not the image was promoted (run 37071957656)
go = [s for s in steps if "actions/setup-go" in str(s.get("uses", ""))]
if not go or "steps.img.outputs.exists" in str(go[0].get("if", "")): bad.append("deploy's setup-go is skipped when the image exists, but do_spl_db_bootstrap still builds spool")
if "needs.test.result == 'success'" not in str(j["verify"].get("if", "")): bad.append("verify if: lacks needs.test.result == 'success'")
if not {"deploy", "deploy-prd"} <= set(needs_of(j["verify"])): bad.append("verify does not wait for both deploys")
if "deploy-prd" not in needs_of(j["invite-e2e-prd"]): bad.append("invite-e2e-prd does not follow deploy-prd")
print("\n".join(bad))
PY
}

# wui_problems <wf file> -> one line per broken rule (empty = ok)
wui_problems() {
  python3 - "$1" <<'PY'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1])); j = wf["jobs"]; bad = []
test_name = j["test"]["name"]
steps = j["deploy"]["steps"]; names = [s.get("name", "") for s in steps]
gate = [i for i, n in enumerate(names) if n.startswith("Wait for the suite")]
if len(gate) != 1:
    print("no single 'Wait for the suite' step"); sys.exit()
g = gate[0]; st = steps[g]; run = st["run"]
if st.get("env", {}).get("TEST_JOB") != test_name: bad.append(f"gate polls '{st.get('env', {}).get('TEST_JOB')}', the test job is '{test_name}'")
if '"completed success") echo "test job green"; exit 0' not in run: bad.append("gate does not pass only on 'completed success'")
if st.get("if") or st.get("continue-on-error"): bad.append("gate is conditional or continue-on-error")
for i, s in enumerate(steps):
    if s.get("id") == "ver" or "firebase-tools" in str(s.get("run", "")) or "Authenticate" in s.get("name", "") \
       or "wait-for-hub-version" in str(s.get("run", "")):
        if i < g: bad.append(f"'{s.get('name') or s.get('id')}' runs before the suite gate")
again = [s for s in steps if "steps.ver.outputs.version != steps.pre.outputs.version" in str(s.get("if", ""))]
if not again or "pnpm run generate" not in again[0].get("run", ""): bad.append("no generate-again when the mint differs from the prediction")
print("\n".join(bad))
PY
}

for f in "$W/20_hub-build-deploy.yml" "$W/30_wui-build-deploy.yml"; do
  python3 -c "import yaml,sys; yaml.safe_load(open(sys.argv[1]))" "$f" && pass "$(basename "$f") parses" || fail "$(basename "$f") is not valid yaml"
done

p=$(hub_problems "$W/20_hub-build-deploy.yml")
[[ -z "$p" ]] && pass "20: the build overlaps the suite; dev deploys without it, prd mint, migrate and roll stay behind it; equal bodies; ci- tag only, promoted or rebuilt" \
  || fail "20: $(tr '\n' '|' <<<"$p")"
p=$(wui_problems "$W/30_wui-build-deploy.yml")
[[ -z "$p" ]] && pass "30: generate overlaps the suite; mint, auth, hub wait and firebase deploy stay behind the gate" \
  || fail "30: $(tr '\n' '|' <<<"$p")"

# --- starved is not red (c-333): the real step scripts, against a stub gh ------
# step_run <wf file> <job> <step-name prefix> -> that step's run: script
step_run() {
  python3 - "$@" <<'PY'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1]))
print(next(s["run"] for s in wf["jobs"][sys.argv[2]]["steps"] if s.get("name", "").startswith(sys.argv[3])))
PY
}
# the stub gh: `api <path>` and `run list --workflow=<wf>` read $FIX/<key>.json
# and apply --jq with jq; `workflow run <wf>` is recorded in $FIX/dispatched
stub gh '
jqf="."; args=("$@"); key=""
for ((i = 0; i < ${#args[@]}; i++)); do [[ "${args[i]}" == --jq ]] && jqf="${args[i+1]}"; done
case "$1 $2" in
  "workflow run") echo "$3" >> "$FIX/dispatched"; echo "$*" >> "$FIX/dispatched-args"; exit 0 ;;
  "run list") for a in "$@"; do [[ "$a" == --workflow=* ]] && key="list-${a#--workflow=}"; done ;;
  api*) [[ "$2" =~ /jobs/([0-9]+)/logs$ ]] && { cat "$FIX/logs-${BASH_REMATCH[1]}.txt" 2>/dev/null; exit; }
        key="$(sed -E "s#.*/runs/([0-9]+)/jobs.*#jobs-\1#" <<<"$2")" ;;
esac
[[ -f "$FIX/$key.json" ]] || exit 1
jq -r "$jqf" "$FIX/$key.json"'
stub sleep 'exit 0'
stub pnpm 'echo "pnpm $*" >> "$FIX/pnpm"; exit "${PNPM_RC:-0}"'
export FIX="$T/fix"
gate="$(step_run "$W/30_wui-build-deploy.yml" deploy "Wait for the suite")"
# gate_case <test job status> <conclusion|null> <pnpm rc> -> "<exit> <pnpm calls>"
gate_case() {
  rm -rf "$FIX" "$T/wd"; mkdir -p "$FIX" "$T/wd/csi-spl-wui"
  printf '{"jobs":[{"name":"WUI unit tests + typecheck","status":"%s","conclusion":%s}]}\n' "$1" "$2" > "$FIX/jobs-42.json"
  (cd "$T/wd" && PATH="$T/bin:$PATH" GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=42 TEST_JOB="WUI unit tests + typecheck" PNPM_RC="$3" \
    bash -c "$gate" >/dev/null 2>&1); echo "$? $(cat "$FIX/pnpm" 2>/dev/null | wc -l)"
}
[[ "$(gate_case completed '"success"' 0)" == "0 0" ]] && pass "30 gate: a green test job passes, no suite in the leg" || fail "30 gate: green test job -> $(gate_case completed '"success"' 0)"
[[ "$(gate_case completed '"failure"' 0)" == "1 0" ]] && pass "30 gate: a red test job fails the leg, no retry" || fail "30 gate: red test job -> $(gate_case completed '"failure"' 0)"
[[ "$(gate_case completed '"cancelled"' 0)" == "0 2" ]] && pass "30 gate: a test job cancelled unrun (job 111944656358) -> the leg runs unit + typecheck, green passes" || fail "30 gate: cancelled test job -> $(gate_case completed '"cancelled"' 0)"
[[ "$(gate_case queued null 0)" == "0 2" ]] && pass "30 gate: a test job still queued -> the leg runs the suite itself" || fail "30 gate: queued test job -> $(gate_case queued null 0)"
[[ "$(gate_case completed '"timed_out"' 0)" == "1 0" ]] && pass "CONTROL: 30 gate: a timed-out test job fails the leg, no fallback" || fail "CONTROL: timed_out test job -> $(gate_case completed '"timed_out"' 0)"
[[ "$(gate_case completed '"neutral"' 0)" == "1 0" ]] && pass "CONTROL: 30 gate: only cancelled/skipped/queued fall back (neutral fails)" || fail "CONTROL: neutral test job -> $(gate_case completed '"neutral"' 0)"
[[ "$(gate_case completed '"cancelled"' 1)" == "1 1" ]] && pass "CONTROL: 30 gate: a red suite in the leg still fails it (never ships a red tree)" || fail "CONTROL: red inline suite -> $(gate_case completed '"cancelled"' 1)"

nw="$(python3 -c 'import sys,yaml; print(yaml.safe_load(open(sys.argv[1]))["jobs"]["newest"]["steps"][-1]["env"]["DEPLOY_RESULT"])' "$W/30_wui-build-deploy.yml")"
[[ "$nw" == *"needs.plan.result == 'success'"*"'cancelled'"* ]] && pass "30 newest: a plan the hosted pool never ran counts as cancelled (dispatches), not skipped" \
  || fail "30 newest: DEPLOY_RESULT '$nw' reads a starved plan as skipped"

# SPL-7520: 21 dispatches 30 only once the hubs are current (hub before WUI)
lagstep="$(step_run "$W/21_hub-deploy-catchup.yml" catchup "do_check_deploy_lag (dev + prd")"
# lag_case <dev hub state> <prd hub state> -> "hub=<b> wui=<b>" (both WUIs lagging)
lag_case() {
  rm -rf "$T/lw"; mkdir -p "$T/lw/csi-spl-orc/src/bash/scripts"
  cp "$APP_ROOT/csi-spl-orc/src/bash/scripts/"{wui-catchup-target,hub-deploy-guard}.sh "$T/lw/csi-spl-orc/src/bash/scripts/"
  git -C "$T/lw" init -q && git -C "$T/lw" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m x
  printf '#!/usr/bin/env bash\ncase "$ENV" in dev) h=%s ;; prd) h=%s ;; esac\necho "$ENV hub $h n=1"\necho "$ENV wui lagging n=1 age=52m"\n' "$1" "$2" >"$T/lw/csi-spl-orc/run"
  chmod +x "$T/lw/csi-spl-orc/run"; : >"$T/lw/out"
  (cd "$T/lw" && GITHUB_OUTPUT="$T/lw/out" GITHUB_STEP_SUMMARY=/dev/null bash -c "$lagstep" >/dev/null 2>&1)
  echo "$(grep '^hub=' "$T/lw/out") $(grep '^wui=' "$T/lw/out")"
}
[[ "$(lag_case current current)" == "hub=false wui=true" ]] && pass "21: hubs current, WUI lagging -> dispatches 30" || fail "21: hubs current -> $(lag_case current current)"
[[ "$(lag_case pending current)" == "hub=false wui=false" ]] && pass "CONTROL SPL-7520: 21: dev hub pending (held) -> holds 30 back" || fail "CONTROL SPL-7520: 21 dispatched 30 during a hub hold: $(lag_case pending current)"
[[ "$(lag_case current lagging)" == "hub=true wui=false" ]] && pass "CONTROL SPL-7520: 21: prd hub lagging -> dispatches 20 only, 30 waits for it" || fail "CONTROL SPL-7520: 21 raced 30 against 20: $(lag_case current lagging)"
[[ "$(lag_case unknown current)" == "hub=false wui=true" ]] && pass "21: an unreadable hub is no hub lag -> 30 still dispatched" || fail "21: unknown hub -> $(lag_case unknown current)"

catch="$(step_run "$W/21_hub-deploy-catchup.yml" catchup "Dispatch the lagging deploys")"
# SPL-8114: a WUI catch-up at an older commit than trunk head passes 30 its sha
wui_disp() {  # <WUI_SHA> -> the dispatch args 21 used for 30
  rm -rf "$FIX"; mkdir -p "$FIX"; echo '[{"databaseId":7,"status":"completed","conclusion":"success","headSha":"0123456789abcdef"}]' > "$FIX/list-30_wui-build-deploy.yml.json"
  PATH="$T/bin:$PATH" GITHUB_REPOSITORY=o/r HUB=false WUI=true SHA=0123456789abcdef WUI_SHA="$1" bash -c "$catch" >/dev/null 2>&1
  cat "$FIX/dispatched-args" 2>/dev/null || echo none
}
[[ "$(wui_disp fedcba9876543210)" == "workflow run 30_wui-build-deploy.yml --ref master -f environment=all -f sha=fedcba9876543210" ]] \
  && pass "SPL-8114: 21 dispatches 30 at wui_sha (environment=all, guarded)" || fail "SPL-8114: 21's WUI dispatch: $(wui_disp fedcba9876543210)"
[[ "$(wui_disp 0123456789abcdef)" == "workflow run 30_wui-build-deploy.yml --ref master -f environment=all" ]] \
  && pass "CONTROL SPL-8114: wui_sha = trunk head -> no sha input, as before" || fail "CONTROL SPL-8114: $(wui_disp 0123456789abcdef)"
# catch_case <list json> [<run id> <jobs json>]... -> what 21 dispatched for the hub
catch_case() {
  rm -rf "$FIX"; mkdir -p "$FIX"; echo "$1" > "$FIX/list-20_hub-build-deploy.yml.json"; shift
  while (($#)); do echo "$2" > "$FIX/jobs-$1.json"; shift 2; done
  PATH="$T/bin:$PATH" GITHUB_REPOSITORY=o/r HUB=true WUI=false SHA=0123456789abcdef bash -c "$catch" >/dev/null 2>&1
  cat "$FIX/dispatched" 2>/dev/null || echo none
}
# the 37363944858 shape: suite + prebuild never acquired, deploy skipped, run failure
J_STARVED='{"jobs":[{"name":"Determine deploy targets","conclusion":"success","runner_name":"GitHub Actions 1"},{"name":"Hub suite (run-all-tests.sh)","conclusion":"cancelled","runner_name":null},{"name":"Deploy hub","conclusion":"skipped","runner_name":null}]}'
J_RED='{"jobs":[{"id":91,"name":"Hub suite (run-all-tests.sh)","conclusion":"failure","runner_name":"GitHub Actions 2"}]}'
J_LOST='{"jobs":[{"id":92,"name":"Hub suite (run-all-tests.sh)","conclusion":"failure","runner_name":"GitHub Actions 4"}]}'
J_OK='{"jobs":[{"name":"Hub suite (run-all-tests.sh)","conclusion":null,"runner_name":"GitHub Actions 3"}]}'
[[ "$(catch_case '[{"databaseId":7,"status":"completed","conclusion":"failure"}]' 7 "$J_STARVED")" == 20_hub-build-deploy.yml ]] \
  && pass "21: a run lost only to the hosted queue is starved, not broken -> dispatches 20" || fail "21: starved run did not dispatch"
lost_case() {  # the 37375283653 shape: the suite's runner died under it
  catch_case '[{"databaseId":7,"status":"completed","conclusion":"failure"}]' 7 "$J_LOST" >/dev/null
  printf '%s\n' 'ok   store tests' '##[error]The runner has received a shutdown signal. This can happen when the runner service is stopped' > "$FIX/logs-92.txt"
  PATH="$T/bin:$PATH" GITHUB_REPOSITORY=o/r HUB=true WUI=false SHA=0123456789abcdef bash -c "$catch" >/dev/null 2>&1
  cat "$FIX/dispatched" 2>/dev/null || echo none
}
red_case() {
  catch_case '[{"databaseId":7,"status":"completed","conclusion":"failure"}]' 7 "$J_RED" >/dev/null
  printf '%s\n' 'not ok 3 - store: tenant isolation' '##[error]Process completed with exit code 1.' > "$FIX/logs-91.txt"
  PATH="$T/bin:$PATH" GITHUB_REPOSITORY=o/r HUB=true WUI=false SHA=0123456789abcdef bash -c "$catch" >/dev/null 2>&1
  cat "$FIX/dispatched" 2>/dev/null || echo none
}
[[ "$(lost_case)" == 20_hub-build-deploy.yml ]] \
  && pass "21: a suite whose runner got a shutdown signal (run 37375283653) is starved -> dispatches 20" || fail "21: runner loss read as broken"
[[ "$(red_case)" == none ]] \
  && pass "CONTROL: 21: a suite that ran and went red is broken -> no dispatch" || fail "CONTROL: 21 dispatched over a red suite"
[[ "$(catch_case '[{"databaseId":8,"status":"in_progress","conclusion":null},{"databaseId":7,"status":"completed","conclusion":"success"}]' 8 "$J_STARVED")" == 20_hub-build-deploy.yml ]] \
  && pass "21: an in-flight run that already lost a job is not counted on -> dispatches 20" || fail "21: doomed in-flight run still held the dispatch back"
[[ "$(catch_case '[{"databaseId":8,"status":"in_progress","conclusion":null},{"databaseId":7,"status":"completed","conclusion":"success"}]' 8 "$J_OK")" == none ]] \
  && pass "CONTROL: 21: a healthy in-flight run still holds the dispatch back" || fail "CONTROL: 21 dispatched beside a healthy run"

# SPL-1719: a red 20 on an older sha must not strand a newer trunk head; 21
# re-dispatches once for that head, never again once a run exists on it
R_OLD='{"databaseId":7,"status":"completed","conclusion":"failure","headSha":"fedcba9876543210"}'
red_moved() {  # <list json> [<run id> <jobs json>]... -> what 21 dispatched; run 7's suite ran red
  catch_case "$@" 7 "$J_RED" >/dev/null
  printf '%s\n' 'not ok 3 - store: tenant isolation' > "$FIX/logs-91.txt"; rm -f "$FIX/dispatched"
  PATH="$T/bin:$PATH" GITHUB_REPOSITORY=o/r HUB=true WUI=false SHA=0123456789abcdef bash -c "$catch" >/dev/null 2>&1
  cat "$FIX/dispatched" 2>/dev/null || echo none
}
[[ "$(red_moved "[$R_OLD]")" == 20_hub-build-deploy.yml ]] \
  && pass "21: 20 red on an older sha, master moved on, no run on head yet -> dispatches 20 once" || fail "21: a red 20 on an older sha stranded trunk head"
[[ "$(red_moved '[{"databaseId":9,"status":"completed","conclusion":"failure","headSha":"0123456789abcdef"},'"$R_OLD]" 9 "$J_RED")" == none ]] \
  && pass "CONTROL: 21: the re-dispatch on head went red too -> no second dispatch (no loop)" || fail "CONTROL: 21 re-dispatched a sha whose run already went red"
[[ "$(red_moved '[{"databaseId":9,"status":"completed","conclusion":"cancelled","headSha":"0123456789abcdef"},'"$R_OLD]")" == none ]] \
  && pass "CONTROL: 21: a run already exists on head (cancelled) -> it was the one re-dispatch, no more" || fail "CONTROL: 21 dispatched again on a sha that already had a run"

# SPL-4016: 20 run 40640625433 -- dev canary red at 06:14Z, prd leg still
# rolling at 21's 06:26Z tick, trunk head one commit past it (no hub input)
J_DEVRED='{"jobs":[{"id":93,"name":"Hub suite (run-all-tests.sh) pg","conclusion":"success","runner_name":"GitHub Actions 5"},{"id":94,"name":"Deploy hub to dev","conclusion":"failure","runner_name":"GitHub Actions 6"},{"id":95,"name":"Deploy hub to prd","conclusion":null,"runner_name":"GitHub Actions 7"}]}'
J_DEVRED_DONE='{"jobs":[{"id":96,"name":"Hub suite (run-all-tests.sh) pg","conclusion":"success","runner_name":"GitHub Actions 5"},{"id":97,"name":"Deploy hub to dev","conclusion":"failure","runner_name":"GitHub Actions 6"},{"id":98,"name":"Deploy hub to prd","conclusion":"success","runner_name":"GitHub Actions 7"}]}'
R_FLIGHT='{"databaseId":40,"status":"in_progress","conclusion":null,"event":"push","headSha":"fedcba9876543210"}'
R_GREEN='{"databaseId":39,"status":"completed","conclusion":"success","event":"push","headSha":"aaaabbbbccccdddd"}'
[[ "$(catch_case "[$R_FLIGHT,$R_GREEN]" 40 "$J_DEVRED")" == 20_hub-build-deploy.yml ]] \
  && pass "21: an in-flight 20 whose dev deploy already went red (run 40640625433) is not counted on -> dispatches 20 once" || fail "21: an in-flight run with a red dev deploy held the dispatch back"
[[ "$(catch_case '[{"databaseId":41,"status":"in_progress","conclusion":null,"event":"workflow_dispatch","headSha":"0123456789abcdef"},'"$R_FLIGHT,$R_GREEN]" 40 "$J_DEVRED" 41 "$J_DEVRED")" == none ]] \
  && pass "CONTROL: 21: next tick, the re-dispatch on head failed its deploy too -> no second dispatch" || fail "CONTROL: 21 re-dispatched a head that already had its deploy retry"
[[ "$(catch_case '[{"databaseId":9,"status":"completed","conclusion":"failure","event":"push","headSha":"0123456789abcdef"},'"$R_GREEN]" 9 "$J_DEVRED_DONE")" == 20_hub-build-deploy.yml ]] \
  && pass "21: 20 on head went red only in a deploy job (suite green) -> dispatches 20 once" || fail "21: a red deploy job on head read as a broken tree"
[[ "$(catch_case '[{"databaseId":41,"status":"completed","conclusion":"failure","event":"workflow_dispatch","headSha":"0123456789abcdef"},{"databaseId":9,"status":"completed","conclusion":"failure","event":"push","headSha":"0123456789abcdef"}]' 41 "$J_DEVRED_DONE" 9 "$J_DEVRED_DONE")" == none ]] \
  && pass "CONTROL: 21: the one deploy retry on head went red too -> no loop" || fail "CONTROL: 21 retried a red deploy twice on one sha"

# --- controls ------------------------------------------------------------------
python3 - "$W/20_hub-build-deploy.yml" "$T/h1.yml" <<'PY'
import sys
s = open(sys.argv[1]).read()
i = s.index("  deploy-prd:")
open(sys.argv[2], "w").write(s[:i] + s[i:].replace("!cancelled() && needs.test.result == 'success' && ", "!cancelled() && ", 1))
PY
[[ -n "$(hub_problems "$T/h1.yml")" ]] && pass "CONTROL: a prd deploy no longer gated on the suite is reported" \
  || fail "CONTROL: an ungated prd deploy passed"

python3 - "$W/20_hub-build-deploy.yml" "$T/h5.yml" <<'PY'
import sys
s = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(s.replace("needs.deploy.result != 'failure' && ", "", 1))
PY
[[ -n "$(hub_problems "$T/h5.yml")" ]] && pass "CONTROL: a prd deploy that rolls after a failed dev leg is reported (SPL-8320 W1)" \
  || fail "CONTROL: a prd deploy that ignores a failed dev leg passed"

python3 - "$W/20_hub-build-deploy.yml" "$T/h3.yml" <<'PY'
import sys
s = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(s.replace("    needs: [prepare-deploy, prebuild]\n", "    needs: [test, prepare-deploy, prebuild]\n", 1))
PY
[[ -n "$(hub_problems "$T/h3.yml")" ]] && pass "CONTROL: a dev deploy that waits for the suite again is reported" \
  || fail "CONTROL: a dev deploy behind the suite passed"

python3 - "$W/20_hub-build-deploy.yml" "$T/h4.yml" <<'PY'
import sys
s = open(sys.argv[1]).read()
i = s.index("  deploy-prd:")
open(sys.argv[2], "w").write(s[:i] + s[i:].replace("set -euo pipefail", "set -eu", 1))
PY
[[ -n "$(hub_problems "$T/h4.yml")" ]] && pass "CONTROL: a step edited in the prd body only is reported" \
  || fail "CONTROL: a prd body that drifted from dev's passed"

python3 - "$W/20_hub-build-deploy.yml" "$T/h2.yml" <<'PY'
import sys
s = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(s.replace(':ci-${GITHUB_SHA}-v${img##*:}"', ':${img##*:}"', 1))
PY
[[ -n "$(hub_problems "$T/h2.yml")" ]] && pass "CONTROL: a prebuild that pushes the release tag is reported" \
  || fail "CONTROL: a prebuild pushing the release tag passed"

python3 - "$W/30_wui-build-deploy.yml" "$T/w1.yml" <<'PY'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1])); st = wf["jobs"]["deploy"]["steps"]
g = next(i for i, s in enumerate(st) if s.get("name", "").startswith("Wait for the suite"))
gate = st.pop(g); v = next(i for i, s in enumerate(st) if s.get("id") == "ver"); st.insert(v + 1, gate)
yaml.safe_dump(wf, open(sys.argv[2], "w"), sort_keys=False)
PY
[[ -n "$(wui_problems "$T/w1.yml")" ]] && pass "CONTROL: a WUI gate moved after the mint is reported" \
  || fail "CONTROL: a WUI gate after the mint passed"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
