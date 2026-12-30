#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_browser_keepalive and its engine spl-browser-keepalive.py
#   (SPL-10112). A headless Chromium of the test's own (own port, own profile)
#   and a local page server; never a window of anyone else. Each of the seven
#   faults of 2026-12-30 is a case, and each case has a RED CONTROL: the
#   engine with that one fix taken out (a patch in harness.py) fails it.
#   1. never paused: a fresh HOLD still clicks every tick
#   2. the click is a trusted event (CDP input), proven by the page
#   3. a HIDDEN dialog does not stop the click
#   4. no free spot: one alert, not a silent F5
#   5. a background tab is brought to the front
#   6. the session lives in one tab: a second tab of the same address is
#      never clicked
#   7. a fresh HOLD keeps a half-typed form (no F5); a stale one F5s again
#   8. a session warning: its continue button pressed, one alert
#   9. the sign-in page (outside KEEPALIVE_INSIDE): no input, one alert
#  10. a tick over KEEPALIVE_LATE: one alert
#  11. the action: fail fast on a missing setting, a bad command; status
#  12. review W1: warning words in the page OUTSIDE a dialog, next to a
#      form's "Continue": never pressed, HOLD fresh or not
#  13. a fault that clears and comes back is alerted again
#  14. the tab gone: logged every tick, one alert, the loop goes on
#  15. a lost DevTools connection: one tick fails, the loop goes on
#  16. status on a stale state.json (loop alive): exit 2
#  17. review W2: status of a live loop exit 0; the same loop dead with a
#      fresh state.json: exit 2
#  18. the free spot avoids links, menus, cursor:pointer, iframes; a visible
#      dialog stops the click
#  The red controls of 16 and 17 are copies of the action with that one check
#  taken out (sed on its FRESH-CHECK / LIVE-CHECK line).
#  A missing browser is a FAIL, never a skip (KEEPALIVE_TEST_BROWSER names one).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
ACTION="$TEST_DIR/../run/spl-browser-keepalive.func.sh"
ENGINE="$TEST_DIR/../run/spl-browser-keepalive.py"
source "$TEST_DIR/wait-event.inc.sh"
export SPOOL_TEST=1
T=$(mktemp -d)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
pids=()
cleanup() { local p; for p in "${pids[@]}"; do kill "$p" 2>/dev/null; done; wait 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT

browser="${KEEPALIVE_TEST_BROWSER:-}"
for b in chromium chromium-browser google-chrome google-chrome-stable; do
  [[ -n "$browser" ]] && break
  command -v "$b" >/dev/null && browser=$(command -v "$b")
done
if [[ -z "$browser" ]]; then
  echo "FAIL: no Chromium found (chromium, chromium-browser, google-chrome); set KEEPALIVE_TEST_BROWSER"
  exit 1
fi

free_port() { python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])'; }
WEB=$(free_port); CDP=$(free_port)
BASE="http://127.0.0.1:$WEB"
mkdir -p "$T/site/in" "$T/prof"

# The pages. A trusted mousedown counts in sessionStorage (per tab, kept by F5).
COUNT='<script>addEventListener("mousedown",e=>{const k=e.isTrusted?"t":"u";sessionStorage[k]=(+sessionStorage[k]||0)+1},true)</script>'
PLAIN='<div style="height:100vh">plain text area</div>'
cat >"$T/site/in/plain.html" <<EOF
<!doctype html><html><body style="margin:0">$PLAIN<input id="f" style="position:fixed;top:4px;left:4px">$COUNT</body></html>
EOF
cat >"$T/site/in/dialog.html" <<EOF
<!doctype html><html><body style="margin:0"><div role="dialog" style="display:none">closed</div><div role="alertdialog" style="visibility:hidden">x</div>$PLAIN$COUNT</body></html>
EOF
cat >"$T/site/in/covered.html" <<EOF
<!doctype html><html><body style="margin:0"><button style="position:fixed;inset:0;width:100%;height:100%">all button</button>$COUNT</body></html>
EOF
cat >"$T/site/in/warning.html" <<EOF
<!doctype html><html><body style="margin:0"><div id="w" role="alertdialog" style="position:fixed;top:0;right:0">Your session will expire soon <button onclick="sessionStorage.cont=(+sessionStorage.cont||0)+1;document.getElementById('w').remove()">Continue</button></div>$PLAIN$COUNT</body></html>
EOF
cat >"$T/site/in/warnform.html" <<EOF
<!doctype html><html><body style="margin:0"><p style="margin:0">Your session will expire soon. Continue to send the form.</p><form><button type="button" onclick="sessionStorage.cont=(+sessionStorage.cont||0)+1">Continue</button></form>$PLAIN$COUNT</body></html>
EOF
cat >"$T/site/in/flip.html" <<EOF
<!doctype html><html><body style="margin:0"><script>sessionStorage.n=(+sessionStorage.n||0)+1;if(sessionStorage.n%2)document.write('<button style="position:fixed;inset:0;width:100%;height:100%">all button</button>')</script>$PLAIN$COUNT</body></html>
EOF
TGT='<script>addEventListener("mousedown",e=>{if(e.isTrusted)sessionStorage.tgt=e.target.id},true)</script>'
cat >"$T/site/in/avoid.html" <<EOF
<!doctype html><html><body style="margin:0"><a id="l" href="#x" style="display:block;height:20vh">link</a><div id="m" role="menu" style="height:20vh">menu</div><div id="p" style="height:20vh;cursor:pointer">pointer</div><iframe id="i" srcdoc="frame" style="display:block;border:0;width:100%;height:20vh"></iframe><div id="free" style="height:20vh">free</div>$COUNT$TGT</body></html>
EOF
cat >"$T/site/in/dialogvis.html" <<EOF
<!doctype html><html><body style="margin:0"><div role="dialog" style="position:fixed;top:4px;left:4px">an open dialog</div>$PLAIN$COUNT</body></html>
EOF
cat >"$T/site/login.html" <<EOF
<!doctype html><html><body style="margin:0">$PLAIN$COUNT</body></html>
EOF

python3 -m http.server "$WEB" --bind 127.0.0.1 -d "$T/site" >"$T/web.log" 2>&1 &
pids+=($!)
"$browser" --headless=new --no-sandbox --disable-gpu --user-data-dir="$T/prof" --remote-debugging-port="$CDP" \
  --remote-debugging-address=127.0.0.1 --no-first-run --no-default-browser-check about:blank >"$T/browser.log" 2>&1 &
pids+=($!)
up() { curl -sf "http://127.0.0.1:$CDP/json/version" >/dev/null && curl -sf "$BASE/login.html" >/dev/null; }
wait_event 30 up || { echo "FAIL: the browser or the page server did not come up: $(tail -3 "$T/browser.log")"; exit 1; }

# The harness: the engine as it is, or with one fix taken out (the red controls).
cat >"$T/harness.py" <<'PY'
import importlib.util, os, socket, sys, time
spec = importlib.util.spec_from_file_location("k", sys.argv[1])
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)
v = sys.argv[2]
if v == "pause":  # 1: a fresh HOLD pauses the whole tick
    orig = k.tick
    def paused(st):
        a = k.hold_age(st)
        return "tick paused" if a is not None and a < st.hold_max else orig(st)
    k.tick = paused
elif v == "js-click":  # 2: element events from a script, not CDP input
    k.click = lambda c, x, y: c.ev(
        f"(()=>{{const e=document.elementFromPoint({x},{y});"
        "e.dispatchEvent(new MouseEvent('mousedown',{bubbles:true}));e.click();}})()")
elif v == "any-dialog":  # 3: a dialog in the DOM counts, visible or not
    new = k.FREE_SPOT_JS.replace(k.VISIBLE_DIALOGS, k.VISIBLE_DIALOGS.replace(".filter(vis)", ""))
    if new == k.FREE_SPOT_JS:
        sys.exit("harness: nothing planted")
    k.FREE_SPOT_JS = new
elif v in ("silent-no-spot", "silent-tab-gone"):  # 4 / 14: that fault, no alert
    orig_fault = k.fault
    quiet = {"silent-no-spot": "no-click", "silent-tab-gone": "tab-gone"}[v]
    k.fault = lambda st, key, text: None if key == quiet else orig_fault(st, key, text)
elif v == "no-front":  # 5: the tab stays in the background
    k.bring_front = lambda c: ""
elif v == "rechoose-tab":  # 6: the tab chosen again by its address each tick
    k.pin_tab = lambda st: st.tab
    k.find_tab = lambda st: next((t for t in k.tabs(st) if t["url"].startswith(st.tab)), None)
elif v == "no-hold":  # 7: HOLD ignored
    k.hold_age = lambda st: None
elif v == "stall":  # 10: the first tick hangs (a fixture of a stuck tick)
    orig = k.tick
    def stall(st):
        if st.count == 0:
            time.sleep(st.late + 1)
        return orig(st)
    k.tick = stall
elif v == "page-warning":  # 12: the warning searched in the whole page
    k.WARN_SCOPE = "[document.body]"
elif v == "sticky-alert":  # 13: a fault alerted once stays silenced
    class Sticky(set):
        def __iand__(self, other):
            return self
    orig_init = k.State.__init__
    def init(self):
        orig_init(self)
        self.alerted = Sticky()
    k.State.__init__ = init
elif v == "no-catch":  # 15: a failing tick ends the loop
    def one(st):
        st.seen = set()
        k.check_late(st)
        line = k.tick(st)
        st.alerted &= st.seen
        st.count += 1
        k.log(st, line)
        k.write_state(st, line)
    k.one = one
elif v == "no-avoid":  # 18: any element and an open dialog take the click
    new = k.FREE_SPOT_JS.replace("if(bad(el)) continue;", "").replace(
        ".length) return {none:'a dialog is open'}", ".length&&0) return {none:'a dialog is open'}")
    if new.count("bad(el)") or "&&0)" not in new:
        sys.exit("harness: nothing planted")
    k.FREE_SPOT_JS = new
elif v != "fixed":
    sys.exit(f"harness: unknown variant {v}")
if os.environ.get("KEEPALIVE_TEST_DROP"):  # 15: a fixture, the first DevTools connection drops
    class Drop(k.Cdp):
        dropped = False
        def __init__(self, url):
            super().__init__(url)
            if not Drop.dropped:
                Drop.dropped = True
                self.ws.sock.shutdown(socket.SHUT_RDWR)
    k.Cdp = Drop
k.main()
PY
cat >"$T/js.py" <<'PY'
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location("k", sys.argv[1])
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)
c = k.Cdp(f"ws://127.0.0.1:{sys.argv[2]}/devtools/page/{sys.argv[3]}")
print(json.dumps(c.ev(sys.argv[4])))
c.close()
PY
printf '#!/bin/sh\nprintf "%%s %%s\\n" "$1" "$2" >>"%s/alerts.log"\n' "$T" >"$T/alert-stub"
chmod +x "$T/alert-stub"

# newtab <url> - its id, once the tab stands at <url>, fully loaded (review
# W1: a new tab is about:blank and readyState complete before it navigates,
# and the first tab after the browser starts may never navigate by itself
# although /json/list already shows its address: so it opens blank and is
# sent to <url> from inside, then waited for).
newtab() {
  local id; id=$(curl -sf -X PUT "http://127.0.0.1:$CDP/json/new?about:blank" | python3 -c 'import json,sys;print(json.load(sys.stdin)["id"])')
  if [[ "$1" != about:blank ]]; then
    js "$id" "location.href='$1'" >/dev/null
    wait_event 15 loaded "$id" "$1" || echo "newtab: $1 did not load in tab $id" >&2
  fi
  echo "$id"
}
closetab() { curl -sf "http://127.0.0.1:$CDP/json/close/$1" >/dev/null; }
js() { python3 "$T/js.py" "$ENGINE" "$CDP" "$1" "$2"; }
loaded() { [[ "$(js "$1" 'location.href+" "+document.readyState' 2>/dev/null)" == "\"$2 complete\"" ]]; }
# engine <variant> <case dir> <tab> <ticks> [VAR=value]... - run it in the foreground
engine() {
  local v="$1" d="$2" tab="$3" n="$4"; shift 4
  mkdir -p "$d"; : >"$T/alerts.log"
  env KEEPALIVE_PORT="$CDP" KEEPALIVE_TAB="$tab" KEEPALIVE_INSIDE="$BASE/in/" KEEPALIVE_INTERVAL=1 \
    KEEPALIVE_HOLD="$d/HOLD" KEEPALIVE_ALERT_TO=c-test KEEPALIVE_ALERT_CMD="$T/alert-stub" \
    KEEPALIVE_DIR="$d" KEEPALIVE_TICKS="$n" "$@" python3 "$T/harness.py" "$ENGINE" "$v" >"$d/out" 2>&1
}
ticks() { grep -c ' tick ' "$1/keepalive.log" 2>/dev/null; }
has() { grep -c -- "$2" "$1/keepalive.log" 2>/dev/null; }
alerts() { grep -c -- "$1" "$T/alerts.log" 2>/dev/null; }
# verdict <label> <fixed: 0|1> <red: 0|1> - each case passes fixed and fails red
verdict() {
  if (( $2 == 0 )); then pass "$1"; else fail "$1"; fi
  if (( $3 != 0 )); then pass "$1 - RED CONTROL fails it"; else fail "$1 - RED CONTROL passed: the check sees nothing"; fi
}

# case 1: never paused
case1() {
  local v="$1" d="$T/c1-$1" id; id=$(newtab "$BASE/in/plain.html")
  mkdir -p "$d"; touch "$d/HOLD"
  engine "$v" "$d" "$id" 3
  local t; t=$(js "$id" 'sessionStorage.t||"0"'); closetab "$id"
  [[ "$(has "$d" 'trusted=yes f5=no(hold-fresh')" == 3 && "$t" == '"3"' ]]
}
case1 fixed; r1=$?; case1 pause; verdict "1. a fresh HOLD still clicks every tick (never paused)" "$r1" "$?"

# case 2: a trusted click, proven by the page
case2() {
  local v="$1" d="$T/c2-$1" id; id=$(newtab "$BASE/in/plain.html")
  engine "$v" "$d" "$id" 2
  local t; t=$(js "$id" 'sessionStorage.t||"0"'); closetab "$id"
  [[ "$(has "$d" 'trusted=yes f5=yes')" == 2 && "$t" == '"2"' && "$(alerts 'did not arrive')" == 0 ]]
}
case2 fixed; r2=$?; case2 js-click; verdict "2. the click is trusted, the page counted it" "$r2" "$?"
if [[ "$(has "$T/c2-js-click" 'trusted=no')" == 2 && "$(alerts 'did not arrive')" == 1 ]]; then
  pass "2. an untrusted click is logged trusted=no and alerted once"
else fail "2. untrusted click not reported: $(cat "$T/c2-js-click/keepalive.log")"; fi

# case 3: a hidden dialog does not stop the click
case3() {
  local v="$1" d="$T/c3-$1" id; id=$(newtab "$BASE/in/dialog.html")
  engine "$v" "$d" "$id" 1; closetab "$id"
  [[ "$(has "$d" 'trusted=yes')" == 1 ]]
}
case3 fixed; r3=$?; case3 any-dialog; verdict "3. a hidden dialog does not stop the click" "$r3" "$?"

# case 4: no free spot is alerted once, never silent
case4() {
  local v="$1" d="$T/c4-$1" id; id=$(newtab "$BASE/in/covered.html")
  engine "$v" "$d" "$id" 2; closetab "$id"
  [[ "$(has "$d" 'click=none(no-free-spot)')" == 2 && "$(alerts 'no trusted click possible')" == 1 ]]
}
case4 fixed; r4=$?; case4 silent-no-spot; verdict "4. no free spot: one alert, not a silent F5" "$r4" "$?"

# case 5: a background tab is brought to the front
case5() {
  local v="$1" d="$T/c5-$1" id other; id=$(newtab "$BASE/in/plain.html")
  other=$(newtab "about:blank")
  engine "$v" "$d" "$id" 1
  local vis; vis=$(js "$id" 'document.visibilityState'); closetab "$id"; closetab "$other"
  [[ "$vis" == '"visible"' && "$(has "$d" 'front=raised')" == 1 ]]
}
case5 fixed; r5=$?; case5 no-front; verdict "5. a background tab is brought to the front" "$r5" "$?"

# case 6: one tab: a second tab of the same address is never clicked
case6() {
  local v="$1" d="$T/c6-$1" a b pid; a=$(newtab "$BASE/in/plain.html?c6")
  ( engine "$v" "$d" "$BASE/in/plain.html?c6" 4 ) &
  pid=$!
  wait_event 20 eval '[[ "$(ticks "$d")" -ge 1 ]]'
  b=$(newtab "$BASE/in/plain.html?c6")
  wait_event 30 pid_gone "$pid"
  local ta tb; ta=$(js "$a" 'sessionStorage.t||"0"'); tb=$(js "$b" 'sessionStorage.t||"0"'); closetab "$a"; closetab "$b"
  [[ "$ta" == '"4"' && "$tb" == '"0"' ]]
}
case6 fixed; r6=$?; case6 rechoose-tab; verdict "6. the session tab only, never a second tab of its address" "$r6" "$?"
a=$(newtab "$BASE/in/plain.html?amb"); b=$(newtab "$BASE/in/plain.html?amb")
engine fixed "$T/c6-amb" "$BASE/in/plain.html?amb" 1; rc=$?
if (( rc != 0 )) && grep -q 'matches 2 tabs' "$T/c6-amb/out"; then pass "6. a prefix that matches two tabs is refused at start"
else fail "6. ambiguous prefix (rc $rc): $(cat "$T/c6-amb/out")"; fi
closetab "$a"; closetab "$b"

# case 7: a fresh HOLD keeps a half-typed form; a stale one F5s again
case7() {
  local v="$1" d="$T/c7-$1" id; id=$(newtab "$BASE/in/plain.html")
  mkdir -p "$d"; touch "$d/HOLD"
  js "$id" 'document.getElementById("f").value="half typed"' >/dev/null
  engine "$v" "$d" "$id" 2
  local kept; kept=$(js "$id" 'document.getElementById("f").value'); closetab "$id"
  [[ "$kept" == '"half typed"' && "$(has "$d" 'f5=no(hold-fresh')" == 2 ]]
}
case7 fixed; r7=$?; case7 no-hold; verdict "7. a fresh HOLD keeps a half-typed form (click only)" "$r7" "$?"
id=$(newtab "$BASE/in/plain.html")
mkdir -p "$T/c7-stale"; touch -d '-10 minutes' "$T/c7-stale/HOLD"
js "$id" 'document.getElementById("f").value="half typed"' >/dev/null
engine fixed "$T/c7-stale" "$id" 1; wait_event 10 loaded "$id" "$BASE/in/plain.html"
if [[ "$(js "$id" 'document.getElementById("f").value')" == '""' && "$(has "$T/c7-stale" 'trusted=yes f5=yes')" == 1 ]]; then
  pass "7. a stale HOLD: click and F5 again"
else fail "7. stale HOLD: $(cat "$T/c7-stale/keepalive.log")"; fi
closetab "$id"

# case 8: a session warning: its button pressed (trusted), one alert
id=$(newtab "$BASE/in/warning.html")
engine fixed "$T/c8" "$id" 1
if [[ "$(js "$id" 'sessionStorage.cont||"0"')" == '"1"' && "$(has "$T/c8" 'warning=pressed')" == 1 && "$(alerts "pressed its button 'Continue'")" == 1 ]]; then
  pass "8. a session warning: Continue pressed, one alert"
else fail "8. session warning: $(cat "$T/c8/keepalive.log" "$T/alerts.log")"; fi
closetab "$id"

# case 9: the sign-in page: no input, one alert over two ticks
id=$(newtab "$BASE/login.html")
engine fixed "$T/c9" "$id" 2
if [[ "$(js "$id" 'sessionStorage.t||"0"')" == '"0"' && "$(has "$T/c9" "outside=$BASE/login.html no-input")" == 2 && "$(alerts 'outside its address')" == 1 ]]; then
  pass "9. outside the signed-in address: no input, one alert"
else fail "9. outside: $(cat "$T/c9/keepalive.log" "$T/alerts.log")"; fi
closetab "$id"

# case 10: a late tick is alerted
id=$(newtab "$BASE/in/plain.html")
engine stall "$T/c10" "$id" 2 KEEPALIVE_LATE=1
if [[ "$(alerts 'after the previous one (limit 1 s)')" == 1 ]]; then pass "10. a tick over KEEPALIVE_LATE: one alert"
else fail "10. late tick: $(cat "$T/c10/keepalive.log" "$T/alerts.log")"; fi
closetab "$id"

# case 11: the action
act() {
  env -i PATH="$PATH" HOME="$T/home" XDG_STATE_HOME="$T/state" XDG_RUNTIME_DIR="$T/run" "$@" bash -c '
    set -uo pipefail; do_log() { echo "$*"; }; source "$1" && do_spl_browser_keepalive' _ "$ACTION" >"$T/act.log" 2>&1
  rc=$?
}
act KEEPALIVE_CMD=run KEEPALIVE_PORT="$CDP"
if (( rc == 1 )) && grep -q 'FATAL must be set for KEEPALIVE_CMD=run: KEEPALIVE_TAB KEEPALIVE_INSIDE KEEPALIVE_HOLD KEEPALIVE_ALERT_TO KEEPALIVE_ALERT_FROM' "$T/act.log"; then
  pass "11. run fails fast and names every missing setting"
else fail "11. run without settings (rc $rc): $(cat "$T/act.log")"; fi
act KEEPALIVE_CMD=bogus KEEPALIVE_NAME=x
if (( rc == 1 )) && grep -q 'KEEPALIVE_CMD must be status, run, start or stop' "$T/act.log"; then pass "11. an unknown command is refused"
else fail "11. bad command (rc $rc): $(cat "$T/act.log")"; fi
act KEEPALIVE_NAME=x
if (( rc == 2 )) && grep -q 'keepalive x unit=.* state=none' "$T/act.log"; then pass "11. status with no tick yet: exit 2"
else fail "11. status none (rc $rc): $(cat "$T/act.log")"; fi
act KEEPALIVE_NAME=c4 KEEPALIVE_DIR="$T/c4-fixed"
if (( rc == 2 )) && grep -q 'health=FAULT .*faults=no-click' "$T/act.log"; then pass "11. status of a faulted loop: exit 2, names the fault"
else fail "11. status fault (rc $rc): $(cat "$T/act.log")"; fi
act KEEPALIVE_CMD=start KEEPALIVE_NAME=dry KEEPALIVE_PORT=1 KEEPALIVE_TAB=x KEEPALIVE_INSIDE=http://h/ KEEPALIVE_HOLD="$T/H" KEEPALIVE_ALERT_TO=c-test AGENT_ID=c-test
if (( rc == 0 )) && grep -q 'DRY_RUN would run: systemd-run --user --unit=spl-browser-keepalive-dry' "$T/act.log"; then pass "11. start is a dry run by default"
else fail "11. start dry run (rc $rc): $(cat "$T/act.log")"; fi


# case 12 (review W1): warning words in the page, outside any dialog, next to
# a form's "Continue": never pressed, with and without a fresh HOLD
case12() {
  local v="$1" hold="$2" d="$T/c12-$1-$2" id; id=$(newtab "$BASE/in/warnform.html")
  mkdir -p "$d"; [[ "$hold" == hold ]] && touch "$d/HOLD"
  engine "$v" "$d" "$id" 1
  local c; c=$(js "$id" 'sessionStorage.cont||"0"'); closetab "$id"
  [[ "$c" == '"0"' && "$(has "$d" 'warning=')" == 0 && "$(has "$d" 'trusted=yes')" == 1 ]]
}
case12 fixed hold; r=$?; case12 page-warning hold; verdict "12. warning words outside a dialog: its Continue never pressed (HOLD fresh)" "$r" "$?"
case12 fixed none; r=$?; case12 page-warning none; verdict "12. warning words outside a dialog: its Continue never pressed (no HOLD)" "$r" "$?"

# case 13: a fault that clears and comes back is alerted again
case13() {
  local v="$1" d="$T/c13-$1" id; id=$(newtab "$BASE/in/flip.html")
  engine "$v" "$d" "$id" 3; closetab "$id"
  [[ "$(has "$d" 'click=none(no-free-spot)')" == 2 && "$(has "$d" 'trusted=yes f5=yes')" == 1 && "$(alerts 'no trusted click possible')" == 2 ]]
}
case13 fixed; r=$?; case13 sticky-alert; verdict "13. a fault that clears and comes back alerts again" "$r" "$?"

# case 14: the tab gone: logged each tick, one alert, the loop runs on
case14() {
  local v="$1" d="$T/c14-$1" id rc; id=$(newtab "$BASE/in/plain.html"); closetab "$id"
  engine "$v" "$d" "$id" 2; rc=$?
  (( rc == 0 )) && [[ "$(has "$d" 'tick tab=gone')" == 2 && "$(alerts 'its tab is gone')" == 1 ]]
}
case14 fixed; r=$?; case14 silent-tab-gone; verdict "14. the tab gone: two ticks logged, one alert" "$r" "$?"

# case 15: a lost DevTools connection fails one tick, never the loop
case15() {
  local v="$1" d="$T/c15-$1" id; id=$(newtab "$BASE/in/plain.html")
  engine "$v" "$d" "$id" 3 KEEPALIVE_TEST_DROP=1; closetab "$id"
  [[ "$(has "$d" ' tick error=')" == 1 && "$(has "$d" 'trusted=yes f5=yes')" == 2 && "$(alerts 'a tick failed')" == 1 ]]
}
case15 fixed; r=$?; case15 no-catch; verdict "15. a lost DevTools connection: one tick fails, the loop goes on" "$r" "$?"

# case 16: status on a stale state.json, the loop alive: exit 2
bash -c 'exec -a spl-browser-keepalive-stub sleep 600' &
stub=$!; pids+=("$stub")
mkdir -p "$T/c16"
printf '{"ts":"old","epoch":%d,"pid":%d,"ticks":5,"interval":60,"late":90,"faults":[],"line":"tick click=(1,1) trusted=yes f5=yes"}\n' \
  "$(( $(date +%s) - 600 ))" "$stub" >"$T/c16/state.json"
sed 's/^fresh = .*# FRESH-CHECK$/fresh = True/' "$ACTION" >"$T/red-fresh.sh"
grep -q '^fresh = True$' "$T/red-fresh.sh" || fail "16. red control: nothing planted"
act KEEPALIVE_NAME=c16 KEEPALIVE_DIR="$T/c16"; r=$rc; s16=$(cat "$T/act.log")
ACTION="$T/red-fresh.sh" act KEEPALIVE_NAME=c16 KEEPALIVE_DIR="$T/c16"
f=1; [[ $r == 2 && "$s16" == *"loop=alive health=FAULT"*"age=6"* ]] && f=0
verdict "16. status on a stale state.json (loop alive): exit 2" "$f" "$(( rc != 2 ))"
(( f == 0 )) || echo "  $s16"

# case 17 (review W2): a live loop is ok; the same loop dead, state.json fresh: not ok
id=$(newtab "$BASE/in/plain.html")
( engine fixed "$T/c17" "$id" 0 ) &
pids+=($!)
wait_event 30 eval '[[ "$(ticks "$T/c17")" -ge 1 && -s "$T/c17/state.json" ]]'
lpid=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["pid"])' "$T/c17/state.json")
act KEEPALIVE_NAME=c17 KEEPALIVE_DIR="$T/c17"
if (( rc == 0 )) && grep -q '^keepalive c17 unit=.* loop=alive health=ok .*faults=none | tick click=' "$T/act.log" && grep -q ' tick click=' "$T/act.log"; then
  pass "17. status of a live loop: one line and the last ticks, exit 0"
else fail "17. status live (rc $rc): $(cat "$T/act.log")"; fi
kill "$lpid" 2>/dev/null; wait_event 10 pid_gone "$lpid"
sed '/# LIVE-CHECK$/d' "$ACTION" >"$T/red-live.sh"
grep -q 'LIVE-CHECK' "$T/red-live.sh" && fail "17. red control: nothing planted"
act KEEPALIVE_NAME=c17 KEEPALIVE_DIR="$T/c17"; r=$rc; s17=$(cat "$T/act.log")
ACTION="$T/red-live.sh" act KEEPALIVE_NAME=c17 KEEPALIVE_DIR="$T/c17"
f=1; [[ $r == 2 && "$s17" == *"loop=dead health=FAULT"* ]] && f=0
verdict "17. the loop dead, state.json fresh: exit 2" "$f" "$(( rc != 2 ))"
(( f == 0 )) || echo "  $s17"
closetab "$id"

# case 18: the free spot avoids links, menus, cursor:pointer and iframes; a
# visible dialog stops the click (one alert)
case18() {
  local v="$1" d="$T/c18-$1" e="$T/c18v-$1" id t g; id=$(newtab "$BASE/in/avoid.html")
  engine "$v" "$d" "$id" 1; g=$(js "$id" 'sessionStorage.tgt||""'); closetab "$id"
  id=$(newtab "$BASE/in/dialogvis.html")
  engine "$v" "$e" "$id" 1; t=$(js "$id" 'sessionStorage.t||"0"'); closetab "$id"
  [[ "$g" == '"free"' && "$(has "$d" 'trusted=yes')" == 1 && "$t" == '"0"' && "$(has "$e" 'click=none(a-dialog-is-open)')" == 1 && "$(alerts 'a dialog is open')" == 1 ]]
}
case18 fixed; r=$?; case18 no-avoid; verdict "18. the free spot avoids links, menus, pointers, iframes, a visible dialog" "$r" "$?"

echo "spl-browser-keepalive: $fails failure(s)"
((fails == 0))
