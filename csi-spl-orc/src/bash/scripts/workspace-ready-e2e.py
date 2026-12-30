#!/usr/bin/env python3
"""The person's legs of spec 158 row E1 (section 10.8): a new workspace is
usable with no agent step. Called by `./run -a do_spl_workspace_ready_e2e`
(csi-spl-orc), which creates the workspace through the operator route, reads
its readiness (GET /v1/operator/workspaces/{id}/readiness) between the legs
and times every step. Each subcommand prints ONE JSON line, with "ok", and
exits 0 when ok, 1 when not:

  admin-login  the operator's session for the create and the readiness
               reads: ONE sign-in of E1_ADMIN_EMAIL with the password in
               E1_ADMIN_PW_FILE into E1_ADMIN_TENANT (the operator
               workspace); never a register, never a reset; the cookie goes
               to <state>/cookie-admin (0600), the password nowhere
  accept       U2: the invite mail reaches the mailbox, its link names the
               workspace and the invitee; the invitee signs up (verify mail)
               and signs in WITH the workspace, which accepts the invite
  signin-host  U3: on the web address E1_HOST_URL the page serves (200,
               text/html, no hop to another host) and the invitee signs in
               from it as the WUI does: at the API origin with Origin: <the
               address>, admitted by credentialed CORS; the session names
               the workspace
  docs         U4: the workspace's Docs answers 200 to its member (not 503)
  post         U5: the member posts a note in the lobby over the WUI socket
               and the hub acks it; the answer (U6) is read by the wrapper

Reuses m3-e2e.py (HTTP, native sign-in, WebSocket) and invite-e2e.py (the
invite mail). Stdlib only. Passwords and cookies stay in 0600 files of the
state dir and never reach stdout.

Env: the M3_* names of m3-e2e.py (M3_HUB_URL = M3_AUTH_URL = the API origin,
     M3_TENANT, M3_STATE, M3_HUMAN_EMAIL = the invitee, M3_IMAP_*), plus
     INVITE_E2E_MAILDIR / INVITE_E2E_TIMEOUT of invite-e2e.py and
     E1_HOST_URL   https://<workspace>.<fqdn>, for signin-host
     E1_ADMIN_EMAIL, E1_ADMIN_PW_FILE, E1_ADMIN_TENANT, for admin-login
"""

import importlib.util
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))


def _load(name, file):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, file))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


inv = _load("inve2e", "invite-e2e.py")
m3 = inv.m3


def out(ok, **ev):
    ev["ok"] = bool(ok)
    print(json.dumps(ev, sort_keys=True))
    return 0 if ok else 1


def page(url):
    """(status, content type, final host) of a GET that follows redirects."""
    req = urllib.request.Request(url, method="GET")
    try:
        r = urllib.request.urlopen(req, timeout=20)
        return (
            r.status,
            r.headers.get("Content-Type") or "",
            urllib.parse.urlparse(r.geturl()).hostname,
        )
    except urllib.error.HTTPError as e:
        return (
            e.code,
            e.headers.get("Content-Type") or "",
            urllib.parse.urlparse(e.geturl()).hostname,
        )
    except (urllib.error.URLError, OSError) as e:
        return 0, str(e)[:120], ""


def login(ev):
    """Sign the invitee in at m3.AUTH with the workspace; its cookie or ""."""
    st, body, cookie = m3.native_login(m3.HUMAN, m3.TENANT, "invitee")
    ev["login_status"] = st
    if isinstance(body, dict) and body.get("error"):
        ev["login_error"] = body.get("error")
    return cookie if st == 200 else ""


def admin_login():
    m3.need(
        "M3_AUTH_URL",
        "M3_STATE",
        "E1_ADMIN_EMAIL",
        "E1_ADMIN_PW_FILE",
        "E1_ADMIN_TENANT",
    )
    try:
        with open(os.environ["E1_ADMIN_PW_FILE"]) as f:
            pw = f.read().strip()
    except OSError as e:  # its text names the path, which no output may carry
        return out(False, why="E1_ADMIN_PW_FILE: %s" % type(e).__name__)
    body = {
        "email": os.environ["E1_ADMIN_EMAIL"],
        "password": pw,
        "tenant": os.environ["E1_ADMIN_TENANT"],
    }
    st, hdrs, _ = m3.http("POST", m3.AUTH + "/api/v1/auth/login", body)
    cookie = m3.session_cookie(hdrs) if st == 200 and hdrs else ""
    if cookie:
        m3.write_secret("cookie-admin", cookie)
    return out(bool(cookie), login_status=st)


def accept():
    m3.need("M3_HUB_URL", "M3_AUTH_URL", "M3_STATE", "M3_HUMAN_EMAIL", "M3_TENANT")
    mv = inv.wait_invite_mail(m3.HUMAN, m3.TENANT, "")
    if not mv:
        return out(False, why="no invite mail within %ds" % inv.TIMEOUT)
    ev = {
        "mail_after_s": mv["mail_after_s"],
        "link_tenant_ok": mv["link_tenant"] == m3.TENANT,
        "link_login_hint_is_invitee": mv["link_login_hint_is_invitee"],
    }
    if not (ev["link_tenant_ok"] and ev["link_login_hint_is_invitee"]):
        return out(False, why="the invite link names another workspace or person", **ev)
    cookie = login(ev)
    if not cookie:
        return out(False, why="the invitee did not sign in with the workspace", **ev)
    m3.write_secret("cookie-api", cookie)
    return out(True, **ev)


def cors_ok(hdrs, origin):
    """The hub's credentialed CORS admits the web address (auth-client.mjs)."""
    return bool(hdrs) and (
        hdrs.get("Access-Control-Allow-Origin") == origin
        and (hdrs.get("Access-Control-Allow-Credentials") or "").lower() == "true"
    )


def signin_host():
    """The WUI on the web address signs in against the API origin, cross-origin
    with credentialed CORS (csi-spl-wui/src/utils/auth-client.mjs): the page
    must serve on the address, then the login and the session read carry
    Origin: <address> and the hub must admit it."""
    host = os.environ.get("E1_HOST_URL", "").rstrip("/")
    m3.need("M3_AUTH_URL", "M3_STATE", "M3_HUMAN_EMAIL", "M3_TENANT")
    if not host:
        return out(False, why="E1_HOST_URL is empty")
    want = urllib.parse.urlparse(host).hostname
    st, ctype, final = page(host + "/")
    ev = {"page_status": st, "page_type": ctype.split(";")[0], "no_hop": final == want}
    if not (st == 200 and ctype.startswith("text/html") and final == want):
        return out(False, why="the web address does not serve its own page", **ev)
    pw = m3.read_secret("pw-invitee")
    if not pw:
        return out(False, why="no invitee password (accept did not run)", **ev)
    body = {"email": m3.HUMAN, "password": pw, "tenant": m3.TENANT}
    st, hdrs, _ = m3.http(
        "POST", m3.AUTH + "/api/v1/auth/login", body, {"Origin": host}
    )
    cookie = m3.session_cookie(hdrs) if st == 200 and hdrs else ""
    ev.update({"login_status": st, "login_cors": cors_ok(hdrs, host)})
    if not (cookie and ev["login_cors"]):
        return out(False, why="no sign-in from the web address", **ev)
    hd = {"Cookie": cookie, "Origin": host}
    st, hdrs, sess = m3.http("GET", m3.AUTH + "/api/v1/auth/session", headers=hd)
    sess = sess if st == 200 and isinstance(sess, dict) else {}
    ev.update(
        {
            "session_status": st,
            "session_cors": cors_ok(hdrs, host),
            "session_names_workspace": sess.get("t") == m3.TENANT,
        }
    )
    return out(ev["session_cors"] and ev["session_names_workspace"], **ev)


def docs():
    m3.need("M3_HUB_URL", "M3_STATE", "M3_TENANT")
    cookie = m3.read_secret("cookie-api")
    if not cookie:
        return out(False, why="no member session (accept did not run)")
    st, _, _ = m3.http(
        "GET",
        m3.HUB + "/v1/workspace/docs/tree.json",
        headers={"Cookie": cookie, "X-Spool-Tenant": m3.TENANT},
    )
    return out(st == 200, docs_status=st)


def post():
    m3.need("M3_HUB_URL", "M3_STATE", "M3_TENANT")
    cookie = m3.read_secret("cookie-api")
    if not cookie:
        return out(False, why="no member session (accept did not run)")
    ws = m3.WS(m3.ws_url("/v1/wui/ws"), cookie)
    try:
        ws.send({"type": "hello", "as": "workspace-ready-e2e"})
        hello = ws.wait(lambda f: f.get("type") in ("welcome", "error"))
        task_id, msg_id = str(uuid.uuid4()), str(uuid.uuid4())
        posted = time.time()
        ws.send(
            {
                "type": "send",
                "task_id": task_id,
                "msg_id": msg_id,
                "channel": "lobby",
                "kind": "note",
                "is_parent": 1,
                "body": "Hello, this is the readiness check of a new workspace. Could an agent answer this post?",
            }
        )
        ack = ws.wait(
            lambda f: f.get("msg_id") == msg_id and f.get("type") in ("ack", "error")
        )
    finally:
        ws.close()
    return out(
        bool(ack) and ack.get("type") == "ack",
        hello=(hello or {}).get("type"),
        ack=(ack or {}).get("type"),
        ack_error=(ack or {}).get("error", ""),
        task_id=task_id,
        posted_at=int(posted),
    )


CMDS = {
    "admin-login": admin_login,
    "accept": accept,
    "signin-host": signin_host,
    "docs": docs,
    "post": post,
}

if __name__ == "__main__":
    os.umask(0o077)
    cmd = (sys.argv[1:] or [""])[0]
    if cmd not in CMDS:
        sys.exit("usage: workspace-ready-e2e.py " + "|".join(CMDS))
    try:
        sys.exit(CMDS[cmd]())
    except Exception as e:  # noqa: BLE001 - one JSON line, never a trace with a cookie
        sys.exit(out(False, why="aborted: %s" % str(e)[:300]))
