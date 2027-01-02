"""plan-parity.py <hook.sh> <binary>: `plan <event>` against what the hook itself writes"""

import concurrent.futures, contextlib, itertools, json, os, select, subprocess, sys
import tempfile
from pathlib import Path

HOOK, BIN, NOW, jobs = sys.argv[1], sys.argv[2], 1798400000, []
BASE = {"SPOOL_AGENT_ID": "c-900", "SPOOL_BOX_ID": "box.x", "HOOK_NOW": str(NOW)}
BASE |= {"HOOK_PID": "77", "PATH": os.environ["PATH"], "HOOK_ERR_FALLBACK": "TOP/err"}
BASE |= {"HANDOFF_WORKDIR": "TOP"}  # the compose the hook starts reads no git history
LIMIT = 60  # s, a cap on the wait for what the hook starts detached


def tree(top, dirs):
    """What lies directly in each directory the case made: a new one shows as "<dir>"."""
    read = lambda p: open(p, newline="", errors="replace").read()
    text = lambda p: "<dir>" if p.is_dir() else read(p) if os.access(p, 4) else "-"
    names = [p for d in dirs for p in Path(top, d).iterdir()]
    return {str(p): (text(p), p.stat().st_mtime_ns) for p in names}


def left(gone):
    """Wait until every process that inherited the pipe's write end has ended: the pids
    still there after LIMIT s, killed so that the folder can go."""
    if select.select([gone], [], [], LIMIT)[0]:  # the end of the pipe
        return []
    pipe, pids = f"pipe:[{os.fstat(gone).st_ino}]", set()
    for fd in Path("/proc").glob("[0-9]*/fd/*"):
        with contextlib.suppress(OSError):  # ended, or another user's
            if os.readlink(fd) == pipe and fd.parts[2] != str(os.getpid()):
                pids.add(int(fd.parts[2]))
    for pid in pids:
        with contextlib.suppress(ProcessLookupError):
            os.kill(pid, 9)
    select.select([gone], [], [], 5)
    return [f"pid {pid} still runs after {LIMIT} s" for pid in sorted(pids)] or ["?"]


def run(event, want, pay="{}", kind="grok", files=(), mode=0o755, ro=(), **env):
    """want: the plan's last line. The files it names must end as the hook leaves them."""
    hide = env.pop("hide", ())  # mode 000
    with tempfile.TemporaryDirectory() as top:
        env = {**BASE, "SPOOL_ROOT": top, "SPOOL_HARNESS": kind, **env}
        env = {k: v.replace("TOP", top) for k, v in env.items() if v}
        files = {"c-900/lifetime/handoff.kick": "", **dict(files)}
        dirs = {d for name in files for d in Path(name).parents}
        for name, text in files.items():
            os.makedirs(os.path.dirname(f"{top}/{name}"), exist_ok=True)
            open(f"{top}/{name}", "wb" if isinstance(text, bytes) else "w").write(text)
            os.utime(f"{top}/{name}", (NOW, NOW))  # a fresh kick: no detached start
        os.chmod(top + "/c-900", mode)
        for name in ro:
            os.chmod(f"{top}/{name}", 0o444)
        for name in hide:
            os.chmod(f"{top}/{name}", 0)
        before = tree(top, dirs)
        opt = {"input": pay.replace("TOP", top).encode(), "env": env, "stdout": -1}
        plan = subprocess.run([BIN, "plan", event], **opt)
        wrote = tree(top, dirs) != before
        gone, held = os.pipe()  # held: also by each process the hook leaves behind
        hook = subprocess.run(["bash", HOOK, event], **opt, stderr=-3, pass_fds=[held])
        os.close(held)
        late = left(gone)
        os.close(gone)
        after = tree(top, dirs)
        os.chmod(top + "/c-900", 0o755)
    end = {p: t for p, (t, _) in before.items()}
    lines = [json.loads(x) for x in plan.stdout.splitlines()] or [["empty"]]
    for how, path, text in (x for x in lines if len(x) == 3):
        end[path] = (end.get(path, "") if how == "a" else "") + text
    beat = [*(f"{top}/c-900/{n}" for n in FILES), *(x[1] for x in lines if len(x) == 3)]
    beat = after if lines == [["nothing"]] else beat if len(lines[0]) == 3 else []
    got = {p: t for p, (t, _) in after.items()}
    diff = [(end.get(p), got.get(p)) for p in beat if end.get(p) != got.get(p)]
    last = "written" if len(lines[-1]) == 3 else lines[-1][-1]
    ok = last == want and plan.returncode == hook.returncode == 0
    why = (event, kind, pay[:60], want, late, lines, wrote, diff)
    return ok and not late and not wrote and not diff, why


def case(*a, **k):
    jobs.append((a, k))


FILES = ("heartbeat.json", "heartbeat.log", "hook.err")
REST, ODD = "all but the heartbeat", "a broken or deep JSON"
NOTEXT = "a list or an object where the hook prints text"
FULL = '{"session_id": "s\\u00e9\\ud83d", "tool_name": "B\\"ash", "cwd": "/"}'
OLD = '{"calls": [{"sig": "a"}], "v": 1, "x": 1.50, "session": "old", "state": "idle"}'
HELD = [("peer/c-900/held", "m1 x\n\n \x1f m2\n"), ("c-900/heartbeat.log", "a\n" * 99)]
LOG = "a heartbeat file this user may not write"
HELDJ = "held or offered jobs"
EVENTS = "SessionStart UserPromptSubmit PreToolUse PostToolUse Stop StopFailure"
for event in EVENTS.split():
    for kind in ("claude", "vibe", "grok", "qwen", "agy", ""):
        for hb in ("", OLD, OLD.replace("1,", "true,"), OLD.replace("1,", "2,"), "[]"):
            old = [*HELD, ("c-900/heartbeat.json", hb)] if hb else []
            jobs_ = HELDJ if hb and (event, kind) == ("Stop", "claude") else REST
            jobs_ = "this harness's event" if kind == "agy" else jobs_
            case(event, jobs_, FULL, kind, old)
    for pay in ("", " ", "[]", '{"session_id": "", "tool_name": null}'):
        case(event, REST, pay, files=[("c-900/heartbeat.json", OLD)])
    for pay in ("{", "nope", '{"a":' * 2000, '{"a":' + "[" * 994 + "]" * 994 + "}"):
        case(event, ODD, pay)
    case(event, REST, '{"session_id":' + "[" * 298 + "]" * 298 + "}")
    case(event, REST, files=[("c-900/heartbeat.log", "a\n" * 4000)])
    case(event, LOG if os.getuid() else REST, mode=0o555)
    case(event, "nothing", SPOOL_AGENT_ID="")
    case(event, "written", SPOOL_ROOT="TOP/none")
    for t in ("0", "951782399", "951782400", "1709251199", "4102444800"):
        case(event, REST, HOOK_NOW=t)
case("Nope", "this event")
# 2b, heartbeat.json: what the old file keeps, the session, the tool name, held
for hb in (
    '{"v": 1.0, "v": 1, "state": "x"}',
    '{"v": "1"}',
    '{"v": 1, "a": "x\ry\r\nz"}',
    "[1]",
):
    case("UserPromptSubmit", REST, files=[("c-900/heartbeat.json", hb)])
for sid in (
    '""',
    "0",
    "0.0",
    "-0.0",
    "false",
    "null",
    "[]",
    "{}",
    "[0]",
    '{"a": 1e400}',
    "NaN",
):
    case(
        "SessionStart",
        REST,
        '{"session_id": %s}' % sid,
        files=[("c-900/heartbeat.json", OLD)],
    )
for tool in ("7", "true", "false", "1.5", "-0.0", "1e16", '""', '"\u2028"', "Infinity"):
    case("PreToolUse", REST, '{"tool_name": %s}' % tool)
for tool in ("[1]", '{"a": 1}'):
    case("PreToolUse", NOTEXT, '{"tool_name": %s}' % tool)
for held in ("a\rb\r\nc d\n\x1c\x1de\n\x85\xa0f\n\u2028g", " \n\t\n"):
    case("Stop", REST, files=[("peer/c-900/held", held)])
case("Stop", REST, SPOOL_BOX_ID="", SPOOL_HARNESS=" grok\x1f")
case("Stop", REST, HOOK_PID="00012")
case("Stop", "a file it cannot read", files=[("c-900/heartbeat.json/x", "")])
# 2c: PostToolUse's calls, StopFailure's api_error, a missing dir's hook.err, the log cut
CALLS = ["[]", "[%s]" % ", ".join(['{"sig": "s"}'] * 9), '[1, {"r": 1}, null]', "{}"]
for calls in [*CALLS, '"ab"', "0", "null", "1", "true", "2.5"]:
    want = "calls that are not a list" if calls in ("1", "true", "2.5") else REST
    hb = [("c-900/heartbeat.json", '{"v": 1, "calls": %s}' % calls)]
    case("PostToolUse", want, files=hb)
for pay in (
    '{"tool_name": "Bash", "tool_input": {"command": "ls", "n": [1, 2.50, null]}}',
    '{"tool_name": "Read", "tool_input": null, "tool_response": {"a": "\\u00e9\\ud83d"}}',
    '{"tool_response": null, "tool_output": "x"}',
    '{"tool_output": [true, false]}',
    '{"tool_name": 1e16, "tool_input": "\\u2028", "tool_response": -0.0}',
):
    case("PostToolUse", REST, pay)
case("PostToolUse", NOTEXT, '{"tool_name": [1]}')
for pay in (
    '{"last_assistant_message": "%s"}' % ("\\u00e9" * 130),
    '{"last_assistant_message": "", "error": "rate_limit"}',
    '{"last_assistant_message": 5, "error": 0}',
    '{"error": "%s\\ud83d\\ude00"}' % ("x" * 108),
    *('{"error": %s}' % e for e in ("true", "1.5")),
):
    case("StopFailure", REST, pay)
case("StopFailure", NOTEXT, '{"error": {"type": "overloaded"}}')
NOFB = "a hook.err this user may not write"
for want, fb in (("nothing", ""), ("written", "TOP/err"), (NOFB, "TOP/no/err")):
    case("Stop", want, SPOOL_ROOT="TOP/none", HOOK_ERR_FALLBACK=fb)
case("Stop", "written", SPOOL_ROOT="TOP/c-900/lifetime/handoff.kick")
L40 = lambda n: "".join("%039d\n" % i for i in range(n))
CRLF = L40(200).replace("\n", "\r\n", 50).replace("\n", "\u2028", 20)
LOGS = (L40(199), L40(200), L40(201), L40(250)[:-1], "x" * 9000, CRLF)
for log in (*LOGS, L40(100).replace("\n", "\x0b\x0c\x1c\x1d\x1e\x85\u2029\r")):
    case("PostToolUse", REST, files=[("c-900/heartbeat.log", log)])
for name in FILES[:2]:
    ro = [(f"c-900/{name}", "{}")]
    case("StopFailure", LOG if os.getuid() else REST, files=ro, ro=[ro[0][0]])
# 2d-1: the vibe Stop, when the inbox, .hook-seen, brief.md and the paused state show nothing
MSG, INBOX, PAUSED = (
    ("c-900/inbox/m.json", "{}"),
    "a message the inbox may show",
    "the paused-topic state",
)
NOUTF = "a .hook-seen or brief.md that is not UTF-8"
for files, want in (
    ([MSG], INBOX),
    ([("c-900/inbox/m.txt", ""), ("c-900/inbox/d.json/x", "")], REST),
    ([("c-900/.hook-seen", b"\xff")], NOUTF),
    ([("c-900/lifetime/brief.md", b"Task: \xff")], NOUTF),
    ([("c-900/lifetime/topic-paused.state", "")], PAUSED),
):
    case("Stop", want, "{}", "vibe", files)
# vibe's denies: VIBE_DENY_MAX (3) of the same session show nothing more; two Stops in a row
for n, sid, want in (
    ("3", '"s"', REST),
    ("10", '"s"', REST),
    ("3", '""', REST),
    ("3", '"t"', INBOX),
    ("2", '"s"', INBOX),
    ("true", '"s"', INBOX),
    ("3.0", '"s"', INBOX),
    ("-5", '"s"', INBOX),
    ("3", "5", "a session that is not text"),
):
    hb = (
        '{"v": 1, "session": "s", "state": "idle", "event": "Stop", "stop_denies": %s}'
        % n
    )
    case(
        "Stop",
        want,
        '{"session_id": %s}' % sid,
        "vibe",
        [("c-900/heartbeat.json", hb), MSG],
    )
hb = '{"v": 1, "session": NaN, "state": "idle", "api_error": "x", "stop_denies": 3}'
case("Stop", INBOX, "{}", "vibe", [("c-900/heartbeat.json", hb), MSG])
# 2d-2: the claude Stop, the transcript claude's Stop and UserPromptSubmit read
TP, TX = '{"transcript_path": "TOP/t.jsonl"}', "t.jsonl"
A = '{"type": "assistant", "message": {"content": [{"type": "text", "text": "hi"}]}}'
E = '{"type": "assistant", "isApiErrorMessage": true, "message": {"content": "%s"}}'
ERR, U = E % ("API Error: 529 " + "\\u00e9" * 130), '{"type": "user"}\n'
M = E.replace('{"content": "%s"}', "%s")  # the message itself
PARTS = '{"type": "image"}, {"type": "text", "text": "b"}, {"type": "text"}'
MSGS = 'null|[]|""|{}|{"content": ""}|{"content": null}|{"content": []}|{"content": {"a": 1}}'
MSGS = [
    *MSGS.split("|"),
    '{"content": [%s]}' % PARTS,
    '{"content": [{"type": "text", "text": null}]}',
]
NU = 20000  # 340 KB of lines: more than the 256 KiB tail, less than 512
TRANSCRIPTS = [
    *("", "\n\n", A + "\n" + U, ERR + "\n", ERR + "\n" + A, A + "\n" + ERR[:40]),
    *(
        ERR + "\nnope\n",
        ERR + "\r\n" + U.replace("\n", "\r") * 3,
        ERR + "\n" + U * NU,
    ),
    *(A + "\n" + U * NU + ERR, ERR + "\n" + "x" * 9**6, E.replace("true", "0") % "x"),
    (E % "a\\u2028b").encode()[:-4] + b'\xff\xfe\xe9"}}\n',
    '{"type": "user", "type": "assistant", "isApiErrorMessage": 1}',
    *(M % m for m in MSGS),
]
EV3 = ("Stop", "UserPromptSubmit", "PostToolUse")
for kind, t, event in itertools.product(("claude", "grok"), TRANSCRIPTS, EV3):
    case(event, REST, TP, kind, [(TX, t)])
for m in ('"x"', "[1]", '{"content": 5}', '{"content": [{"type": "text", "text": 5}]}'):
    case("Stop", "a transcript entry the hook cannot read", TP, "claude", [(TX, M % m)])
DEEP = (
    '{"type": "assistant", "x": %s}' % ("[" * 400 + "]" * 400),
    A + "\n" + "[" * 2000,
)
for t in DEEP:
    case("UserPromptSubmit", "a deep transcript line", TP, "claude", [(TX, t)])
PATHS = [(REST, p) for p in ("null", '""', "0", "false", '"TOP/none/t"', '"t.none"')]
PATHS += [("a transcript that is no file", p) for p in ('"TOP"', '"TOP/t.jsonl/x"')]
NOTEXT_P = ("5", "true", "[1]", '{"a": 1}', '"a\\u0000b"', '"TOP/\\udc80"')
PATHS += [("a transcript path that is not text", p) for p in NOTEXT_P]
for want, path in PATHS:
    case("Stop", want, '{"transcript_path": %s}' % path, "claude", [(TX, A)])
if os.getuid():
    case("Stop", "a transcript it cannot read", TP, "claude", [(TX, A)], hide=[TX])
# the claude Stop: what Python still decides (the inbox, .hook-seen, the paused state, held jobs)
ON = TP.replace("{", '{"stop_hook_active": true, ')
for pay, files, want in (
    (TP, [(TX, A), MSG], INBOX),
    (TP, [(TX, ERR), MSG], HELDJ),
    (ON, [(TX, ERR), MSG, *HELD], REST),
    (ON, [(TX, A), *HELD, ("c-900/inbox/m.txt", "")], REST),
    ("{}", [("c-900/.hook-seen", b"\xff")], NOUTF),
    ("{}", [("c-900/lifetime/brief.md", b"Task: \xff")], NOUTF),
    ("{}", [("c-900/lifetime/topic-paused.state", "")], PAUSED),
    ('{"stop_hook_active": 0}', HELD, HELDJ),
):
    case("Stop", want, pay, "claude", files)
hb = '{"v": 1, "session": NaN, "state": "idle", "api_error": "x", "stop_denies": 0}'
case("Stop", REST, "{}", "claude", [("c-900/heartbeat.json", hb)])
with concurrent.futures.ThreadPoolExecutor(4) as pool:
    done = list(pool.map(lambda j: run(*j[0], **j[1]), jobs))
bad = [why for ok, why in done if not ok]
print(
    *(f"{x!r:.900}" for x in bad[:9]), f"{len(done)} cases, {len(bad)} differ", sep="\n"
)
sys.exit(bool(bad))
