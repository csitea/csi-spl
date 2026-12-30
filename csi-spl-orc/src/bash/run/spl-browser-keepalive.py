#!/usr/bin/env python3
"""Keep one signed-in browser tab alive: a trusted click and F5 every tick.

The engine of do_spl_browser_keepalive (SPL-10112; page
csi-spl-doc/doc/md/browser-keepalive.md). It drives ONE tab of a running
Chromium over its DevTools port and never touches the browser otherwise: it
never opens, closes or navigates a tab, never signs in or out.

Each tick (KEEPALIVE_INTERVAL, default 60 s), never paused:
  1. the tab is brought to the front when it is not visible;
  2. a session warning in a visible dialog gets that dialog's continue
     button pressed (text elsewhere on the page never counts);
  3. a trusted click (CDP Input.dispatchMouseEvent) on a free spot: no link,
     button, field, menu, dialog or pointer under it; a hidden dialog does
     not count as open;
  4. proof: the page's own capture listener counted one more trusted
     mousedown;
  5. F5 (Page.reload), unless the HOLD file is fresh: then click only, and
     the log line says why.
One log line per tick: tick click=(x,y) trusted=yes f5=yes.
A spool alert goes out once per fault (no free spot, the click did not
arrive, a tick late, a session warning, the tab outside its address, the tab
gone); the fault clears on the first tick without it.

All configuration comes from the environment (the action's header lists it).
Python standard library only: the WebSocket client below is the minimum CDP
needs (text frames, client masking, ping/pong).
"""

import base64
import datetime
import json
import os
import socket
import struct
import subprocess
import sys
import time
import urllib.parse
import urllib.request


class WebSocket:
    """A minimal RFC 6455 client: masked text frames out, text frames in."""

    def __init__(self, url, timeout=30):
        u = urllib.parse.urlparse(url)
        self.sock = socket.create_connection((u.hostname, u.port), timeout=timeout)
        key = base64.b64encode(os.urandom(16)).decode()
        req = (
            f"GET {u.path} HTTP/1.1\r\nHost: {u.hostname}:{u.port}\r\n"
            "Upgrade: websocket\r\nConnection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n"
        )
        self.sock.sendall(req.encode())
        head = b""
        while b"\r\n\r\n" not in head:
            chunk = self.sock.recv(1)
            if not chunk:
                raise ConnectionError("websocket handshake: connection closed")
            head += chunk
        if b" 101 " not in head.split(b"\r\n", 1)[0]:
            raise ConnectionError("websocket handshake refused")

    def _read(self, n):
        buf = b""
        while len(buf) < n:
            chunk = self.sock.recv(n - len(buf))
            if not chunk:
                raise ConnectionError("websocket closed")
            buf += chunk
        return buf

    def _frame(self, op, data):
        hdr = bytearray([0x80 | op])
        n = len(data)
        if n < 126:
            hdr.append(0x80 | n)
        elif n < 65536:
            hdr.append(0x80 | 126)
            hdr += struct.pack(">H", n)
        else:
            hdr.append(0x80 | 127)
            hdr += struct.pack(">Q", n)
        mask = os.urandom(4)
        hdr += mask
        self.sock.sendall(
            bytes(hdr) + bytes(b ^ mask[i % 4] for i, b in enumerate(data))
        )

    def send(self, text):
        self._frame(0x1, text.encode())

    def recv(self):
        parts = []
        while True:
            b0, b1 = self._read(2)
            n = b1 & 0x7F
            if n == 126:
                n = struct.unpack(">H", self._read(2))[0]
            elif n == 127:
                n = struct.unpack(">Q", self._read(8))[0]
            data = self._read(n)
            op = b0 & 0x0F
            if op == 0x8:
                raise ConnectionError("websocket closed by the browser")
            if op == 0x9:
                self._frame(0xA, data)
                continue
            if op in (0x0, 0x1, 0x2):
                parts.append(data)
                if b0 & 0x80:
                    return b"".join(parts).decode("utf-8", "replace")

    def close(self):
        try:
            self.sock.close()
        except OSError:
            pass


class Cdp:
    """One DevTools session on one tab."""

    def __init__(self, ws_url):
        self.ws = WebSocket(ws_url)
        self.n = 0
        self.events = []

    def call(self, method, params=None):
        self.n += 1
        self.ws.send(
            json.dumps({"id": self.n, "method": method, "params": params or {}})
        )
        while True:
            r = json.loads(self.ws.recv())
            if r.get("id") == self.n:
                if "error" in r:
                    raise RuntimeError(f"{method}: {r['error'].get('message')}")
                return r.get("result", {})
            if "method" in r:
                self.events.append(r["method"])

    def wait_for(self, method, budget):
        """Wait up to budget seconds for an event, e.g. Page.loadEventFired."""
        end = time.monotonic() + budget
        try:
            while method not in self.events:
                left = end - time.monotonic()
                if left <= 0:
                    return False
                self.ws.sock.settimeout(left)
                r = json.loads(self.ws.recv())
                if "method" in r:
                    self.events.append(r["method"])
            return True
        except (TimeoutError, socket.timeout):
            return False
        finally:
            self.ws.sock.settimeout(30)

    def ev(self, expr):
        r = self.call("Runtime.evaluate", {"expression": expr, "returnByValue": True})
        return r.get("result", {}).get("value")

    def close(self):
        self.ws.close()


# The page's own proof of a trusted click: a capture listener on window
# counts trusted and untrusted mousedowns. Armed again after every F5.
COUNTER_JS = """(()=>{const k='__splKeepalive';
if(!window[k]){window[k]={t:0,u:0};
 addEventListener('mousedown',e=>{e.isTrusted?window[k].t++:window[k].u++},true);}
return window[k].t;})()"""

# Fix of case 3: only a VISIBLE dialog stops the click; a hidden one in the
# DOM (display:none, visibility:hidden, zero size) does not count.
VISIBLE_DIALOGS = "[...document.querySelectorAll('dialog[open],[role=dialog],[role=alertdialog],[aria-modal=true]')].filter(vis)"

FREE_SPOT_JS = (
    """(()=>{const vis=e=>{const r=e.getBoundingClientRect();
 if(r.width<=0||r.height<=0) return false;
 return e.checkVisibility?e.checkVisibility({checkOpacity:true,checkVisibilityCSS:true}):getComputedStyle(e).visibility!=='hidden';};
if("""
    + VISIBLE_DIALOGS
    + """.length) return {none:'a dialog is open'};
const TAGS=/^(A|BUTTON|INPUT|SELECT|TEXTAREA|OPTION|LABEL|SUMMARY|DETAILS|IFRAME|NAV|MENU|DIALOG|VIDEO|AUDIO)$/;
const ROLES=/^(button|link|menuitem|menuitemcheckbox|menuitemradio|tab|checkbox|radio|switch|option|textbox|combobox|menu|menubar|slider|searchbox|dialog|alertdialog)$/;
const bad=el=>{for(let n=el;n;n=n.parentElement||(n.getRootNode&&n.getRootNode().host)){
 if(n.nodeType!==1) continue;
 if(TAGS.test(n.tagName)) return true;
 if(ROLES.test(n.getAttribute('role')||'')) return true;
 if(n.hasAttribute('onclick')||n.isContentEditable) return true;}
 return getComputedStyle(el).cursor==='pointer';};
const deep=(x,y)=>{let el=document.elementFromPoint(x,y);
 while(el&&el.shadowRoot){const i=el.shadowRoot.elementFromPoint(x,y); if(!i||i===el) break; el=i;} return el;};
const W=innerWidth,H=innerHeight,pts=[];
for(let fy=0.1;fy<0.95;fy+=0.08) for(let fx=0.04;fx<0.97;fx+=0.06) pts.push([Math.round(W*fx),Math.round(H*fy)]);
for(const [x,y] of pts){const el=deep(x,y); if(!el||el===document.documentElement) continue;
 if(bad(el)) continue; return {x,y,tag:el.tagName};}
return {none:'no free spot'};})()"""
)


# Fix of review W1: a session warning counts only inside a VISIBLE dialog
# container, and only that dialog's own button is pressed. Text about sessions
# elsewhere on the page, next to a form's "Continue", is never acted on.
WARN_SCOPE = "all.filter(e=>e.matches('dialog[open],[role=dialog],[role=alertdialog],[aria-modal=true]')&&vis(e))"


def warn_js(warn_re, button_re):
    """A session warning in a visible dialog: [x, y, label] of its continue
    button, 'no-button', or null."""
    return """(()=>{const W=new RegExp(%s,'i'),B=new RegExp(%s,'i');
const vis=e=>{const r=e.getBoundingClientRect(); if(r.width<=0||r.height<=0) return false;
 return e.checkVisibility?e.checkVisibility({checkOpacity:true,checkVisibilityCSS:true}):true;};
const kids=r=>{const o=[];const walk=n=>n.querySelectorAll('*').forEach(e=>{o.push(e); if(e.shadowRoot) walk(e.shadowRoot);}); walk(r); return o;};
const all=kids(document);
const text=d=>[d.innerText||''].concat(kids(d).filter(e=>e.shadowRoot).map(e=>[...e.shadowRoot.children].map(c=>c.innerText||'').join(' '))).join(' ');
const hits=%s.filter(d=>W.test(text(d)));
if(!hits.length) return null;
for(const d of hits){const b=kids(d).filter(e=>(e.tagName==='BUTTON'||e.getAttribute('role')==='button')&&vis(e)).find(e=>B.test(e.textContent));
 if(b){const r=b.getBoundingClientRect(); return [r.x+r.width/2,r.y+r.height/2,b.textContent.trim().slice(0,30)];}}
return 'no-button';})()""" % (
        json.dumps(warn_re),
        json.dumps(button_re),
        WARN_SCOPE,
    )


def env(name, default=None):
    v = os.environ.get(name, "")
    return v if v != "" else default


REQUIRED = (
    "KEEPALIVE_PORT",
    "KEEPALIVE_TAB",
    "KEEPALIVE_INSIDE",
    "KEEPALIVE_HOLD",
    "KEEPALIVE_ALERT_TO",
    "KEEPALIVE_DIR",
)


class State:
    """The configuration and the loop's memory."""

    def __init__(self):
        missing = [k for k in REQUIRED if not env(k)]
        if missing:
            sys.exit("FATAL must be set: " + " ".join(missing))
        self.port = env("KEEPALIVE_PORT")
        self.tab = env("KEEPALIVE_TAB")
        self.inside = env("KEEPALIVE_INSIDE")
        self.interval = float(env("KEEPALIVE_INTERVAL", "60"))
        self.late = float(env("KEEPALIVE_LATE", "90"))
        self.hold = env("KEEPALIVE_HOLD")
        self.hold_max = float(env("KEEPALIVE_HOLD_MAX_AGE", "120"))
        self.alert_to = env("KEEPALIVE_ALERT_TO")
        self.alert_cmd = env("KEEPALIVE_ALERT_CMD")
        self.dir = env("KEEPALIVE_DIR")
        self.ticks = int(env("KEEPALIVE_TICKS", "0"))
        self.warn_re = env(
            "KEEPALIVE_WARN_RE",
            r"session (will )?(expire|end|time ?out)|istunto\S* (päätty|vanhene)|aikakatkais",
        )
        self.button_re = env(
            "KEEPALIVE_CONTINUE_RE", r"^\s*(continue|stay|keep|jatka|pysy|olen yhä)"
        )
        self.log_file = os.path.join(self.dir, "keepalive.log")
        self.state_file = os.path.join(self.dir, "state.json")
        self.tab_id = None
        self.last = None
        self.alerted = set()
        self.seen = set()
        self.count = 0


def utc():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def log(st, line):
    with open(st.log_file, "a", encoding="utf-8") as f:
        f.write(f"{utc()} {line}\n")


def address(url):
    """The address without its query or fragment (they may carry tokens)."""
    u = urllib.parse.urlsplit(url or "")
    return f"{u.scheme}://{u.netloc}{u.path}"[:120]


def send_alert(st, body):
    if st.alert_cmd:
        argv = [st.alert_cmd, st.alert_to, body]
    else:
        argv = [
            "bash",
            env("KEEPALIVE_SPOOL_SEND", ""),
            "--from",
            env("KEEPALIVE_ALERT_FROM", ""),
        ]
        argv += ["--to", st.alert_to, "--kind", "blocker", "--body", body]
        if env("KEEPALIVE_ALERT_TASK"):
            argv += ["--task", env("KEEPALIVE_ALERT_TASK")]
    try:
        return subprocess.run(
            argv, capture_output=True, text=True, timeout=60
        ).returncode
    except (OSError, subprocess.SubprocessError) as e:
        log(st, f"alert error {type(e).__name__}")
        return 99


def fault(st, key, text):
    """Alert once per fault: again only after a tick without it."""
    st.seen.add(key)
    if key in st.alerted:
        return
    st.alerted.add(key)
    rc = send_alert(
        st, f"**browser keep-alive {os.path.basename(st.dir)}, port {st.port}: {text}**"
    )
    log(st, f"alert {key} to={st.alert_to} rc={rc}: {text}")


def tabs(st):
    with urllib.request.urlopen(
        f"http://127.0.0.1:{st.port}/json/list", timeout=10
    ) as r:
        return [t for t in json.load(r) if t.get("type") == "page"]


def pin_tab(st):
    """Fix of case 6: the session lives in ONE tab. A prefix names it once,
    at start, and must match exactly one tab; from then on the tab is
    followed by its id, never re-chosen and never opened anew."""
    if not st.tab.startswith(("http://", "https://")):
        return st.tab
    hits = [t for t in tabs(st) if t["url"].startswith(st.tab)]
    if len(hits) != 1:
        sys.exit(
            f"FATAL KEEPALIVE_TAB prefix matches {len(hits)} tabs, not 1: name the tab by its id"
        )
    return hits[0]["id"]


def find_tab(st):
    for t in tabs(st):
        if t["id"] == st.tab_id:
            return t
    return None


def hold_age(st):
    """Seconds since the HOLD file was touched, or None without one."""
    try:
        return max(0.0, time.time() - os.stat(st.hold).st_mtime)
    except OSError:
        return None


def bring_front(c):
    """Fix of case 5: a background tab's click may not count. Raise it only
    when it is not visible, so a front tab's window is never raised again."""
    if c.ev("document.visibilityState") != "visible":
        c.call("Page.bringToFront")
        return " front=raised"
    return ""


def click(c, x, y):
    """Fix of case 2: CDP input events are trusted; element.click() is not."""
    c.call("Input.dispatchMouseEvent", {"type": "mouseMoved", "x": x, "y": y})
    for typ in ("mousePressed", "mouseReleased"):
        c.call(
            "Input.dispatchMouseEvent",
            {"type": typ, "x": x, "y": y, "button": "left", "clickCount": 1},
        )


def arrived(c, before):
    for _ in range(20):
        if (c.ev(COUNTER_JS) or 0) > before:
            return True
        time.sleep(0.1)
    return False


def press_warning(st, c):
    w = c.ev(warn_js(st.warn_re, st.button_re))
    if isinstance(w, list):
        click(c, w[0], w[1])
        fault(
            st,
            "session-warning",
            f"a session warning was on the page; pressed its button '{w[2]}'",
        )
        return " warning=pressed"
    if w == "no-button":
        fault(
            st,
            "session-warning",
            "a session warning is on the page and no continue button was found",
        )
        return " warning=no-button"
    return ""


def click_spot(st, c):
    spot = c.ev(FREE_SPOT_JS) or {"none": "no answer from the page"}
    if "none" in spot:
        # Fix of case 4: never silently F5 only.
        fault(st, "no-click", f"no trusted click possible ({spot['none']})")
        return f"click=none({spot['none'].replace(' ', '-')}) trusted=no"
    before = c.ev(COUNTER_JS) or 0
    click(c, spot["x"], spot["y"])
    ok = arrived(c, before)
    if not ok:
        fault(
            st,
            "click-lost",
            f"the click at ({spot['x']},{spot['y']}) did not arrive as a trusted event",
        )
    return f"click=({spot['x']},{spot['y']}) trusted={'yes' if ok else 'no'}"


def reload(st, c):
    """Fix of case 7: while HOLD is fresh (a chat, a half-typed form) F5
    would destroy it: click only, and say why."""
    age = hold_age(st)
    if age is not None and age < st.hold_max:
        return f" f5=no(hold-fresh-{int(age)}s)"
    if not (c.ev("location.href") or "").startswith(st.inside):
        return " f5=no(the-click-changed-the-address)"
    c.call("Page.enable")
    c.events.clear()
    c.call("Page.reload")
    url = settle(c)
    if not url.startswith(st.inside):
        fault(
            st,
            "outside",
            f"after F5 the tab is at {address(url)}: a sign-in may be needed",
        )
        return f" f5=yes after-f5=outside({address(url)})"
    return " f5=yes"


def settle(c, budget=20.0):
    """Wait for the reloaded page's load event (its address reads empty while
    it loads), so no tick reads a page mid-load; returns its address."""
    c.wait_for("Page.loadEventFired", budget)
    try:
        return c.ev("location.href") or ""
    except (RuntimeError, ConnectionError, TimeoutError):
        return ""


def act(st, t):
    c = Cdp(t["webSocketDebuggerUrl"])
    try:
        front = bring_front(c)
        c.ev(COUNTER_JS)
        warning = press_warning(st, c)
        line = click_spot(st, c)
        return "tick " + line + reload(st, c) + front + warning
    finally:
        c.close()


def check_late(st):
    now = time.monotonic()
    if st.last is not None and now - st.last > st.late:
        fault(
            st,
            "late",
            f"a tick ran {int(now - st.last)} s after the previous one (limit {int(st.late)} s)",
        )
    st.last = now


def tick(st):
    t = find_tab(st)
    if t is None:
        fault(st, "tab-gone", "its tab is gone")
        return "tick tab=gone"
    if not t["url"].startswith(st.inside):
        fault(
            st,
            "outside",
            f"the tab is at {address(t['url'])}, outside its address: a sign-in may be needed",
        )
        return f"tick outside={address(t['url'])} no-input"
    return act(st, t)


def write_state(st, line):
    tmp = st.state_file + ".tmp"
    data = {
        "ts": utc(),
        "epoch": int(time.time()),
        "pid": os.getpid(),
        "ticks": st.count,
    }
    data.update(
        {
            "interval": st.interval,
            "late": st.late,
            "faults": sorted(st.alerted),
            "line": line,
        }
    )
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f)
    os.replace(tmp, st.state_file)


def one(st):
    """One tick, never raising: an error is logged and alerted, and the loop
    goes on (fix of case 1: the loop is never paused)."""
    st.seen = set()
    check_late(st)
    try:
        line = tick(st)
    except Exception as e:  # noqa: BLE001 - any failure is one tick's, not the loop's
        fault(st, "error", f"a tick failed: {type(e).__name__}")
        line = f"tick error={type(e).__name__}"
    st.alerted &= st.seen
    st.count += 1
    log(st, line)
    write_state(st, line)


def main():
    st = State()
    os.makedirs(st.dir, exist_ok=True)
    st.tab_id = pin_tab(st)
    log(st, f"start tab={st.tab_id} interval={int(st.interval)}s pid={os.getpid()}")
    nxt = time.monotonic()
    while st.ticks == 0 or st.count < st.ticks:
        one(st)
        if st.ticks and st.count >= st.ticks:
            break
        nxt += st.interval
        wait = nxt - time.monotonic()
        if wait < 0:
            nxt = time.monotonic()
        else:
            time.sleep(wait)


if __name__ == "__main__":
    main()
