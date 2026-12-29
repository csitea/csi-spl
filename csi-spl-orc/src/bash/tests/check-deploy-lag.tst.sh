#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_check_deploy_lag -- the COMMIT-level guard that a lane cannot
#          close "done" while an env still serves an older commit. It asks the
#          question do_check_hub_deploy cannot: that one compares the live image
#          with the image CNF NAMES, so it is green whenever a lane lands hub
#          source without bumping env.hub.image.tag.
#
#   Branch coverage runs against a SYNTHETIC git repo (this repo is checked out
#   at depth 1 in CI, so no test may lean on its history), with the probe URL
#   overridden to a file:// fixture -- no network, no GCP, nothing mutated:
#     1. served == sha                                  -> current, rc 0
#     2. served is a descendant of sha (env ahead)      -> current, rc 0
#     3. served behind, but nothing the component is
#        built FROM changed since                       -> current n=0, rc 0
#     4. CONTROL, the artificial lag: a real input
#        commit, older than the grace                   -> lagging, rc 3
#     5. the same lag INSIDE the grace period           -> pending, rc 0
#    2b. the 30-min hold (held=<m>), then SPL-6310: LAG_CATCHUP_MINUTES after
#        it while 21's catch-up rolls trunk head (catchup=<m>) -> pending;
#        past hold + catch-up -> lagging; prd reads dev's hold end too (2c)
#     6. the age is the OLDEST unserved input commit's, not the newest
#     7. no endpoint / junk body / commit not in this
#        checkout / served not an ancestor              -> unknown, rc 1
#     9. SPL-3653: the age runs from when TRUNK got the oldest unserved
#        input (its push, GitHub's activity API through a stubbed `gh`), not
#        from its commit time: an old %ct landed just now -> pending; landed
#        long ago -> lagging; landing unreadable -> the %ct age, labelled
#     8. SPL-2272: the WUI inputs are workflow 30's own `on.push.paths`, read
#        from the workflow: a blog-post-only commit (d587d79f8's shape) is a
#        WUI input (pending n=1), an orc-only commit is not (current n=0, the
#        "no deploy" of spl_desk_live_proof); `*` keeps GitHub's one level
#   Then, shallow-safe, the real action end to end (cnf resolution, both
#   components, exit code) and its argument validation.
#    10. SPL-9425: with ENV unset (or empty) `./run` checks dev, then prd, and
#        exits with the worst of the two; with ENV set it asks that env only.
#        curl is a stub that answers per host.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

# --- a synthetic repo shaped like this one ------------------------------------
# csi-spl-api/src/go = a hub input; csi-spl-doc = an input of nothing.
REPO="$T/repo"
mkdir -p "$REPO/csi-spl-api/src/go" "$REPO/csi-spl-doc"
git -C "$REPO" init -q -b master
git -C "$REPO" config user.email t@example.com
git -C "$REPO" config user.name "FirstName LastName"
# commit <rel-path> <message> <age in minutes>
commit() {
  local rel="$1" msg="$2" mins="$3" when
  when="$(date -u -d "-$mins minutes" +%Y-%m-%dT%H:%M:%S%z 2>/dev/null)" || when=""
  mkdir -p "$REPO/$(dirname "$rel")"; echo "$msg" >>"$REPO/$rel"
  git -C "$REPO" add -- "$rel"
  GIT_AUTHOR_DATE="$when" GIT_COMMITTER_DATE="$when" git -C "$REPO" commit -qm "$msg"
  git -C "$REPO" rev-parse HEAD
}
C_BASE=$(commit csi-spl-api/src/go/a.go       "base hub source"       600)
C_DOC=$(commit  csi-spl-doc/x.md              "docs only"             500)
C_OLD=$(commit  csi-spl-api/src/go/b.go       "OLD unserved hub input" 400)
C_NEW=$(commit  csi-spl-api/src/go/c.go       "NEW unserved hub input"  10)
C_FRESH=$(git -C "$REPO" rev-parse HEAD)
# a commit on a side branch: NOT an ancestor of master's head, and master's
# head is not an ancestor of it -- the "an env is serving something that is not
# on this line of history" shape
git -C "$REPO" checkout -q -b side "$C_BASE"
C_SIDE=$(commit csi-spl-api/src/go/s.go       "side branch hub input" 300)
git -C "$REPO" checkout -q master

# a stub `gh` on PATH: no network. It logs its args and prints $GH_STUB_JSON,
# or fails like an unauthenticated gh when that file does not exist.
mkdir -p "$T/bin"
cat >"$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"${GH_STUB_LOG:-/dev/null}"
[[ -f "${GH_STUB_JSON:-}" ]] || { echo "gh: not logged in" >&2; exit 4; }
cat "$GH_STUB_JSON"
STUB
chmod +x "$T/bin/gh"
export GH_STUB_JSON="$T/no-activity.json" GH_STUB_LOG="$T/gh.args" PATH="$T/bin:$PATH"
ago() { date -u -d "-$1 minutes" +%Y-%m-%dT%H:%M:%SZ; }
# push <after> <before> <minutes ago> -> one activity entry
push() { printf '{"activity_type":"push","ref":"refs/heads/master","after":"%s","before":"%s","timestamp":"%s"}' "$1" "$2" "$(ago "$3")"; }

fixture() { printf '{"commit":"%s","built_at":"2026-09-20T00:00:00Z"}' "$1" >"$T/$2.json"; echo "file://$T/$2.json"; }

# one _spl_lag_one call: <label> <url> <sha> <grace> <want rc> <want word>
lag_one() {
  local label="$1" url="$2" sha="$3" grace="$4" want="$5" word="$6"
  local out rc
  out=$(env APP_PATH="$REPO" PROJ_PATH="$PROJ_ROOT" ENV=dev bash -c '
    do_log() { echo "$*" >&2; }
    source "$0"
    _spl_lag_one hub "$1" "$2" "$3" 15 csi-spl-api/src/go .version
  ' "$PROJ_ROOT/src/bash/run/check-deploy-lag.func.sh" "$url" "$sha" "$grace" 2>"$T/err"); rc=$?
  if [[ $rc -eq $want && "$out" == "dev hub $word "* ]]; then pass "$label ($word, rc $rc)"
  else fail "$label: rc=$rc want $want, out='$out' err='$(tail -1 "$T/err")'"; fi
  printf '%s' "$out" >"$T/last"
}

lag_one "served == the commit under test" "$(fixture "$C_FRESH" same)" "$C_FRESH" 45 0 current
lag_one "the env is AHEAD of the commit under test" "$(fixture "$C_FRESH" ahead)" "$C_OLD" 45 0 current
lag_one "behind, but only docs changed since" "$(fixture "$C_DOC" docs)" "$C_DOC" 45 0 current
lag_one "CONTROL: a real hub input, older than the grace -> RED" "$(fixture "$C_BASE" lag)" "$C_FRESH" 45 3 lagging
lag_one "the same lag inside a wide grace period" "$(fixture "$C_BASE" lag)" "$C_FRESH" 1000 0 pending

# 2b. the 30-min rollout hold (SPL-5641, SPL-8332): a hub whose served build is younger
# than HUB_DEPLOY_COALESCE_MIN is held on purpose -> pending held=<m>, rc 0
fixture_built() { printf '{"commit":"%s","built_at":"%s"}' "$1" "$(ago "$3")" >"$T/$2.json"; echo "file://$T/$2.json"; }
lag_one "a lag whose served build is 10 min old is held" "$(fixture_built "$C_BASE" held10 10)" "$C_FRESH" 45 0 pending
grep -qE 'held=(19|20)m' "$T/last" && pass "held: says ~20 min left" || fail "held: no held=19|20m in: $(cat "$T/last")"
lag_one "CONTROL: the same lag, served build 300 min old (past hold + catch-up) -> RED" "$(fixture_built "$C_BASE" held300 300)" "$C_FRESH" 45 3 lagging
HUB_DEPLOY_COALESCE_MIN=0 lag_one "the same lag, hold off (window 0) -> RED" "$(fixture_built "$C_BASE" held0 10)" "$C_FRESH" 45 3 lagging
# SPL-6310 (b41-01, rc01-b41.sh): the hold ended 10 min ago and 21's catch-up
# roll is not live yet -> pending catchup=<m>, rc 0 (bce008e61: lagging, rc 3)
lag_one "the hold ended 10 min ago -> pending (21's catch-up)" "$(fixture_built "$C_BASE" b41h40 40)" "$C_FRESH" 45 0 pending
grep -qE 'catchup=(59|60)m held_by=own' "$T/last" && pass "catch-up: says ~60 min left, held_by=own" || fail "catch-up: no catchup=59|60m held_by=own in: $(cat "$T/last")"
LAG_CATCHUP_MINUTES=0 lag_one "the hold ended 10 min ago, catch-up allowance off -> RED" "$(fixture_built "$C_BASE" b41h40z 40)" "$C_FRESH" 45 3 lagging
LAG_CATCHUP_MINUTES=20 lag_one "the hold ended 30 min ago, allowance 20 min -> RED" "$(fixture_built "$C_BASE" b41h60 60)" "$C_FRESH" 45 3 lagging
lag_one "CONTROL: the hold ended 270 min ago -> RED" "$(fixture_built "$C_BASE" b41h300 300)" "$C_FRESH" 45 3 lagging

# 2c. prd waits while dev is held (workflow 20 :479, R7 W1 on f6d885e15): a prd
# hub whose own build is past the hold reads pending while DEV, which lacks the
# commit under test (SPL-8320), serves a build younger than the hold, so 21
# does not re-dispatch `all` every tick.
# lag_prd <label> <prd url> <dev url> <sha> <want rc> <want word>
lag_prd() {
  local label="$1" url="$2" dev="$3" sha="$4" want="$5" word="$6" out rc
  out=$(env APP_PATH="$REPO" PROJ_PATH="$PROJ_ROOT" ENV=prd LAG_DEV_HOLD_URL="$dev" bash -c '
    do_log() { echo "$*" >&2; }
    source "$0"
    _spl_lag_one hub "$1" "$2" 45 15 csi-spl-api/src/go .version
  ' "$PROJ_ROOT/src/bash/run/check-deploy-lag.func.sh" "$url" "$sha" 2>"$T/err"); rc=$?
  if [[ $rc -eq $want && "$out" == "prd hub $word "* ]]; then pass "$label ($word, rc $rc)"
  else fail "$label: rc=$rc want $want, out='$out' err='$(tail -1 "$T/err")'"; fi
  printf '%s' "$out" >"$T/last"
}
lag_prd "prd lagging, dev held (dev built 10 min ago) -> pending" "$(fixture_built "$C_BASE" prd130 130)" "$(fixture_built "$C_BASE" dev10 10)" "$C_FRESH" 0 pending
grep -q 'held_by=dev' "$T/last" && pass "prd held by dev: says held_by=dev" || fail "prd held by dev: no held_by=dev in: $(cat "$T/last")"
# SPL-8320 (R7 N2 on b01f1391b9): dev already serves the commit under test, so
# workflow 20's prd guard does not wait for dev: dev's fresh build is no reason
# for prd to lag -> RED at once (21 re-dispatches), not pending held_by=dev
lag_prd "prd lagging, dev already on this commit, built 10 min ago -> RED" "$(fixture_built "$C_BASE" prd300n 300)" "$(fixture_built "$C_FRESH" dev10n 10)" "$C_FRESH" 3 lagging
lag_prd "CONTROL: prd lagging, dev built 300 min ago -> RED" "$(fixture_built "$C_BASE" prd300b 300)" "$(fixture_built "$C_BASE" dev300 300)" "$C_FRESH" 3 lagging
lag_prd "prd lagging, dev /version unreachable -> RED (fails open)" "$(fixture_built "$C_BASE" prd300c 300)" "file://$T/no-such-dev.json" "$C_FRESH" 3 lagging
lag_prd "prd lagging, no dev URL -> RED (own hold only)" "$(fixture_built "$C_BASE" prd300d 300)" "" "$C_FRESH" 3 lagging
# SPL-6310: prd past its own hold + catch-up, dev's hold ended 10 min ago ->
# pending catchup, held_by=dev (prd rolls in the same catch-up as dev)
lag_prd "prd past hold + catch-up, dev's hold ended 10 min ago -> pending" "$(fixture_built "$C_BASE" prd300e 300)" "$(fixture_built "$C_BASE" dev40c 40)" "$C_FRESH" 0 pending
grep -qE 'catchup=(59|60)m held_by=dev' "$T/last" && pass "prd catch-up by dev: says catchup=~60m held_by=dev" || fail "prd catch-up by dev: no catchup=59|60m held_by=dev in: $(cat "$T/last")"
lag_prd "prd own build 10 min old, dev 40 -> pending held_by=own" "$(fixture_built "$C_BASE" prd10 10)" "$(fixture_built "$C_BASE" dev40b 40)" "$C_FRESH" 0 pending
grep -q 'held_by=own' "$T/last" && pass "prd own hold: says held_by=own" || fail "prd own hold: no held_by=own in: $(cat "$T/last")"

# 2d. SPL-6310: the dispatchers ask with no catch-up allowance -- they ARE the
# catch-up, so a hub lag past the hold must read lagging to them at once
# (with the default 70, 21 would wait out its own allowance and never dispatch)
wf21="$APP_ROOT/.github/workflows/21_hub-deploy-catchup.yml"
if [[ -f "$wf21" ]]; then
  [[ "$(yq -r '.jobs[].steps[] | select(.id == "lag") | .env.LAG_CATCHUP_MINUTES' "$wf21" 2>/dev/null)" == 0 ]] \
    && pass "21's lag step sets LAG_CATCHUP_MINUTES 0" || fail "21's lag step does not set LAG_CATCHUP_MINUTES 0: $wf21"
else
  echo "SKIP: no $wf21 in this checkout"
fi
wf00="$APP_ROOT/.github/workflows/00_deploy-lag-watch.yml"
[[ "$(yq -r '.jobs.lag.steps[] | select(.id == "lag") | .env.LAG_CATCHUP_MINUTES // "unset"' "$wf00" 2>/dev/null)" == unset ]] \
  && pass "00's lag step keeps the default catch-up allowance" || fail "00's lag step overrides LAG_CATCHUP_MINUTES: $wf00"

# 3. "behind, nothing of MINE changed": served C_BASE, sha C_DOC -> n=0
lag_one "behind by a docs-only commit -> n=0, not lag" "$(fixture "$C_BASE" b2)" "$C_DOC" 45 0 current
grep -q 'n=0' "$T/last" && pass "it says n=0" || fail "no n=0 in: $(cat "$T/last")"

# 6. the age is the OLDEST unserved input commit's (C_OLD, ~400m), not C_NEW's (~10m)
lag_one "age is the oldest unserved input commit's" "$(fixture "$C_DOC" oldest)" "$C_FRESH" 45 3 lagging
if grep -q "oldest=${C_OLD:0:8}" "$T/last" && grep -qE 'age=(3[0-9][0-9]|4[0-9][0-9])m' "$T/last"; then
  pass "it names oldest=${C_OLD:0:8} and an age of hours, not minutes"
else fail "wrong oldest/age: $(cat "$T/last")"; fi
grep -q 'n=2' "$T/last" && pass "n counts both unserved input commits" || fail "no n=2 in: $(cat "$T/last")"

# 9. SPL-3653: C_OLD's %ct is ~400m old (a reviewed sha landed as-is keeps its
#    review-branch commit time). Served C_DOC, sha C_FRESH -> oldest = C_OLD.
#  a. RED CONTROL: trunk got it 3 minutes ago, in one push with C_NEW -> pending
#     (origin/master's func.sh, %ct only: "lagging ... age=400m", rc 3)
printf '[%s,%s]' "$(push "$C_FRESH" "$C_NEW" 1)" "$(push "$C_NEW" "$C_DOC" 3)" >"$T/act-new.json"
GH_STUB_JSON="$T/act-new.json" lag_one "9a. RED CONTROL: an old %ct that trunk got just now" "$(fixture "$C_DOC" l9a)" "$C_FRESH" 60 0 pending
grep -qE "oldest=${C_OLD:0:8} age=[34]m grace=60m age_from=landed " "$T/last" &&
  pass "9a. the age is the push's (3m), age_from=landed" || fail "9a. wrong age/source: $(cat "$T/last")"
! grep -q 'WARN the landing of' "$T/err" &&
  pass "9a. a landing read logs no WARN" || fail "9a. WARN on a read landing: $(cat "$T/err")"
grep -q 'activity?ref=refs/heads/master&activity_type=push' "$T/gh.args" &&
  pass "9a. it asked GitHub for the pushes to master" || fail "9a. gh args: $(cat "$T/gh.args")"
#  b. trunk got it longer ago than the grace -> still lagging rc 3
printf '[%s,%s]' "$(push "$C_NEW" "$C_OLD" 10)" "$(push "$C_OLD" "$C_DOC" 120)" >"$T/act-old.json"
GH_STUB_JSON="$T/act-old.json" lag_one "9b. trunk got it 120m ago, past the grace" "$(fixture "$C_DOC" l9b)" "$C_FRESH" 60 3 lagging
grep -qE "age=12[01]m grace=60m age_from=landed url=" "$T/last" &&
  pass "9b. lagging on the push's age (120m), not the %ct's" || fail "9b. wrong age/source: $(cat "$T/last")"
#  c. the fallback: no gh answer, or no push in the page brought it -> the %ct
#     age, and the line says why
: >"$T/gh.args"
lag_one "9c. gh fails -> the %ct age" "$(fixture "$C_DOC" l9c)" "$C_FRESH" 60 3 lagging
grep -qE "age=(39[0-9]|40[0-9])m grace=60m age_from=commit:gh-api-failed " "$T/last" &&
  pass "9c. it says the landing was unread: age_from=commit:gh-api-failed" || fail "9c. no fallback label: $(cat "$T/last")"
#     SPL-4127: and it is not silent: one WARN line on stderr names the cause
#     (origin/master before it: no WARN, the age_from word only)
[[ $(grep -c "WARN the landing of ${C_OLD:0:8} is unread (gh-api-failed)" "$T/err") -eq 1 ]] &&
  pass "9c. one WARN line: the landing is unread (gh-api-failed)" || fail "9c. no single WARN: $(cat "$T/err")"
printf '[%s]' "$(push "$C_FRESH" "$C_NEW" 1)" >"$T/act-miss.json"
GH_STUB_JSON="$T/act-miss.json" lag_one "9c. its push is not in the page -> the %ct age" "$(fixture "$C_DOC" l9d)" "$C_FRESH" 60 3 lagging
grep -q "age_from=commit:not-in-last-100-pushes " "$T/last" &&
  pass "9c. it names the miss" || fail "9c. no miss label: $(cat "$T/last")"
#  d. a %ct inside the grace never asks GitHub (a landing is never older)
: >"$T/gh.args"
lag_one "9d. a %ct inside the grace -> pending, no gh call" "$(fixture "$C_BASE" l9e)" "$C_FRESH" 1000 0 pending
[[ ! -s "$T/gh.args" ]] && grep -q 'age_from=commit ' "$T/last" &&
  pass "9d. no gh call, age_from=commit" || fail "9d. gh called or wrong label: $(cat "$T/gh.args") / $(cat "$T/last")"

# 7. the four "cannot tell" shapes
lag_one "no endpoint there" "file://$T/does-not-exist.json" "$C_FRESH" 45 1 unknown
printf 'not json at all' >"$T/junk.json"
lag_one "a body with no .commit" "file://$T/junk.json" "$C_FRESH" 45 1 unknown
lag_one "a commit this checkout does not have (shallow clone)" \
  "$(fixture 0000000000000000000000000000000000000000 absent)" "$C_FRESH" 45 1 unknown
grep -q 'fetch-depth 0' "$T/last" && pass "it names the shallow-clone cause" || fail "no shallow hint: $(cat "$T/last")"
lag_one "served is NOT on this line of history" "$(fixture "$C_SIDE" fwd)" "$C_FRESH" 45 1 unknown
grep -q 'not an ancestor' "$T/last" && pass "it says why" || fail "no reason in: $(cat "$T/last")"

# 8. SPL-2272: WUI inputs come from workflow 30 itself, not a hand-kept copy.
#    A synthetic repo carrying THIS checkout's workflow 30; the probe asks
#    _spl_served_needs_deploy's question: "if the parent were served, would
#    this commit be behind?" (lagging = needs a deploy, n=0 = no deploy).
WF30="$APP_ROOT/.github/workflows/30_wui-build-deploy.yml"
REPO="$T/repo-wui"
mkdir -p "$REPO/.github/workflows"
git -C "$REPO" init -q -b master
git -C "$REPO" config user.email t@example.com
git -C "$REPO" config user.name "FirstName LastName"
cp "$WF30" "$REPO/.github/workflows/"
git -C "$REPO" add .github && git -C "$REPO" commit -qm "wf 30" --date="-700 minutes"
W_BASE=$(commit csi-spl-orc/README.md                                "base"             600)
W_BLOG=$(commit csi-spl-doc/blog/posts/en/2026-10-16-amazing-world.md "a blog post only" 500)
W_ORC=$(commit  csi-spl-orc/src/bash/run/some-desk.func.sh           "orc only"         400)
W_CNF=$(commit  csi-spl-cnf/csi-spl/deep/x.env.json                  "cnf, two levels"  300)
W_SCR=$(commit  csi-spl-orc/src/bash/scripts/wui-deploy-guard.sh     "a wf 30 script"   200)
wui_one() { # <label> <served> <sha> <want rc> <want word>
  local out rc
  out=$(env APP_PATH="$REPO" ENV=dev bash -c '
    do_log() { echo "$*" >&2; }
    source "$0"
    mapfile -t p < <(_spl_wui_input_paths "$APP_PATH")
    (( ${#p[@]} )) || { echo "no wui paths"; exit 9; }
    _spl_lag_one wui "$1" "$2" 99999999 15 "${p[@]}"
  ' "$PROJ_ROOT/src/bash/run/check-deploy-lag.func.sh" "$(fixture "$2" "w-${2:0:8}")" "$3" 2>"$T/err"); rc=$?
  local n=n=1; [[ "$5" == current ]] && n=n=0
  if [[ $rc -eq $4 && "$out" == "dev wui $5 "* && "$out" == *" $n "* ]]; then pass "$1 ($5 $n, rc $rc)"
  else fail "$1: rc=$rc want $4 $5, out='$out' err='$(tail -1 "$T/err")'"; fi
}
want_paths=$(yq -r '.on.push.paths[]' "$WF30" | sed 's/^/:(glob)/')
got_paths=$(APP_PATH="$APP_ROOT" bash -c 'do_log() { :; }; source "$0"; _spl_wui_input_paths "$APP_PATH"' \
  "$PROJ_ROOT/src/bash/run/check-deploy-lag.func.sh")
[[ -n "$got_paths" && "$got_paths" == "$want_paths" ]] && pass "8. the WUI inputs are workflow 30's on.push.paths, one for one" ||
  fail "8. WUI inputs differ from workflow 30: got '$got_paths' want '$want_paths'"
grep -qx ':(glob)csi-spl-doc/blog/posts/\*\*' <<<"$got_paths" && pass "8. csi-spl-doc/blog/posts/** is among them" ||
  fail "8. no blog posts path in: $got_paths"
wui_one "8. RED CONTROL: a blog-post-only commit IS a WUI input" "$W_BASE" "$W_BLOG" 0 pending
wui_one "8. an orc-only commit is no WUI input (needs 'no deploy')" "$W_BLOG" "$W_ORC" 0 current
wui_one "8. '*' stays one level, as on GitHub: a nested cnf file is no input" "$W_ORC" "$W_CNF" 0 current
wui_one "8. a wf 30 orc script IS a WUI input" "$W_CNF" "$W_SCR" 0 pending

# --- the real action, end to end ---------------------------------------------
# Shallow-safe: the fixtures name THIS checkout's HEAD, so no history is walked.
head_sha=$(git -C "$APP_ROOT" rev-parse HEAD 2>/dev/null)
if [[ -z "$head_sha" ]]; then
  echo "SKIP: $APP_ROOT is not a git checkout -- the end-to-end assertions need one"
else
  hub_url=$(fixture "$head_sha" e2e_hub); wui_url=$(fixture "$head_sha" e2e_wui)
  action() { # <label> <want rc> <grep> [env...]
    local label="$1" want="$2" want_re="$3"; shift 3
    local out rc
    out=$(env PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state" ENV=dev \
          LAG_HUB_URL="$hub_url" LAG_WUI_URL="$wui_url" "$@" bash -c '
      set -uo pipefail
      do_log() { echo "$*" >&2; }
      for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
      do_check_deploy_lag' 2>"$T/err"); rc=$?
    if [[ $rc -eq $want ]] && grep -qE "$want_re" <<<"$out$(cat "$T/err")"; then pass "$label (rc $rc)"
    else fail "$label: rc=$rc want $want, out='$out' err='$(tail -2 "$T/err")'"; fi
  }
  action "both components current against the real dev cnf" 0 '^dev hub current .*\n?.*dev wui current|dev wui current'
  action "COMPONENT=hub asks only the hub" 0 'dev hub current' COMPONENT=hub
  action "COMPONENT=junk is refused" 1 'COMPONENT must be hub, wui or all' COMPONENT=junk
  action "a non-numeric GRACE_MINUTES is refused" 1 'GRACE_MINUTES must be' GRACE_MINUTES=soon
  action "a non-numeric LAG_CATCHUP_MINUTES is refused" 1 'LAG_CATCHUP_MINUTES must be' LAG_CATCHUP_MINUTES=soon
  action "a SHA that is not a commit here is refused" 1 'is not a commit in' SHA=deadbeefdeadbeefdeadbeefdeadbeefdeadbeef

  # --- 10. ENV unset: dev, then prd, the worst verdict (SPL-9425) -------------
  # the real ./run, so its required-param check is in the path. The stub curl
  # serves $DEV_BODY to a dev host and $PRD_BODY to any other; an empty body =
  # unreachable. A served commit this checkout lacks, or no answer -> unknown
  # (1); a synthetic lag needs history, so lagging (3) comes from the stub repo.
  mkdir -p "$T/curl"
  cat >"$T/curl/curl" <<'STUB'
#!/usr/bin/env bash
url="${!#}"; body="$PRD_BODY"
[[ "$url" == *://dev.* || "$url" == *.dev.* || "$url" == *-dev.* ]] && body="$DEV_BODY"
echo "$url" >>"$CURL_LOG"
[[ -n "$body" ]] || exit 7
printf '%s' "$body"
STUB
  chmod +x "$T/curl/curl"
  both() { # <label> <want rc> <want "env comp verdict" lines, comma separated> <dev body> <prd body> [env...]
    local label="$1" want="$2" lines="$3" dev="$4" prd="$5" out rc got; shift 5
    : >"$T/curl.log"
    out=$(cd "$PROJ_ROOT" && env -u ENV -u SHA -u COMPONENT -u LAG_HUB_URL -u LAG_WUI_URL HOME="$T/home10" \
      PATH="$T/curl:$PATH" CURL_LOG="$T/curl.log" DEV_BODY="$dev" PRD_BODY="$prd" "$@" \
      ./run -a do_check_deploy_lag 2>"$T/err"); rc=$?
    got=$(grep -oE '(dev|prd) (hub|wui) (current|pending|lagging|unknown)' <<<"$out" | paste -sd,)
    if [[ $rc -eq $want && "$got" == "$lines" ]]; then pass "10. $label (rc $rc)"
    else fail "10. $label: rc=$rc want $want, lines='$got' want '$lines', err='$(tail -3 "$T/err")'"; fi
  }
  mkdir -p "$T/home10"
  ok_body="{\"commit\":\"$head_sha\"}"
  both "ENV unset: dev, then prd, both current" 0 'dev hub current,dev wui current,prd hub current,prd wui current' "$ok_body" "$ok_body"
  both "ENV empty is ENV unset" 0 'dev hub current,dev wui current,prd hub current,prd wui current' "$ok_body" "$ok_body" ENV=
  both "ENV unset, only dev unreadable: prd is still asked, exit 1" 1 'dev hub unknown,dev wui unknown,prd hub current,prd wui current' "" "$ok_body"
  both "ENV unset, only prd unreadable: exit 1" 1 'dev hub current,dev wui current,prd hub unknown,prd wui unknown' "$ok_body" ""
  both "ENV=dev asks dev only" 0 'dev hub current,dev wui current' "$ok_body" "" ENV=dev
  both "ENV=prd asks prd only" 1 'prd hub unknown,prd wui unknown' "$ok_body" "" ENV=prd
fi

# worst <dev rc> <prd rc> <want rc>: the two verdicts folded, the per-env
# check itself a stub (lagging needs history, a CI checkout has none)
worst() {
  local out rc
  out=$(env -u ENV DEV_RC="$1" PRD_RC="$2" bash -c '
    source "$0"
    do_require_bin() { return 0; }
    do_spl_cloud_cnf() { echo "asked $ENV"; local v="${ENV^^}_RC"; exit "${!v}"; }
    do_check_deploy_lag' "$PROJ_ROOT/src/bash/run/check-deploy-lag.func.sh" 2>&1); rc=$?
  [[ $rc -eq $3 && "$out" == $'asked dev\nasked prd' ]] && pass "10. dev rc $1, prd rc $2 -> rc $3" \
    || fail "10. dev rc $1, prd rc $2: rc=$rc want $3, out='$out'"
}
worst 0 0 0; worst 3 0 3; worst 0 3 3; worst 1 0 1; worst 1 3 3; worst 3 1 3

[[ $fails -eq 0 ]] && echo "PASS: all check-deploy-lag assertions" || { echo "FAILED: $fails"; exit 1; }
