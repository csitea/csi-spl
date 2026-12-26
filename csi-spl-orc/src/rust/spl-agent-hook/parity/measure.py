"""Wall and CPU per hook event: measure.py <hook.sh> <rust binary> <n>. Own SPOOL_ROOT."""
import json, os, resource, statistics as st, subprocess, sys, tempfile, time
hook, rust, n = sys.argv[1], sys.argv[2], int(sys.argv[3])
t = tempfile.mkdtemp(); d = t + "/c-901"; os.makedirs(d + "/inbox")
for i in range(20):
    p = d + "/inbox/m%02d.json" % i
    json.dump({"v": 1, "msg_id": "m%d" % i, "from": "c-902", "to": "c-901", "kind": "note", "body": "x" * 800}, open(p, "w"))
    os.utime(p, (1e9, 1e9))
open(d + "/.hook-seen", "w").write("%020d m99.json\n" % int(1.1e18))
tr = t + "/t.jsonl"
with open(tr, "w") as f:
    for i in range(400):
        f.write(json.dumps({"type": "user", "message": {"content": "y" * 900}}) + "\n")
        f.write(json.dumps({"type": "assistant", "message": {"content": [{"type": "text", "text": "z" * 300}]}}) + "\n")
env = dict(os.environ, SPOOL_AGENT_ID="c-901", SPOOL_ROOT=t, SPOOL_HARNESS="claude", SPOOL_BOX_ID="b", SPOOL_TEST="1", HANDOFF_COMPOSE_CMD=":")
def pay(cmd): return {"session_id": "s", "cwd": t, "transcript_path": tr, "tool_name": "Bash", "tool_input": {"command": cmd}, "tool_response": {"stdout": "o" * 2000}}
bh = lambda ev: ["bash", hook, ev]
cases = {ev: (bh(ev), pay("make test")) for ev in ("SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop", "StopFailure")}
cases["PreToolUse, a git command"] = (bh("PreToolUse"), pay("git status"))
cases["floor: bash, exec python3 -S -c pass"] = (["bash", "-c", "exec python3 -S -c pass"], {})
cases["floor: bash, exec the Rust binary"] = (["bash", "-c", 'exec "$0" json', rust], pay("make test"))
res = {k: [] for k in cases}
def cpu():
    r = resource.getrusage(resource.RUSAGE_CHILDREN); return r.ru_utime + r.ru_stime
for i in range(n + 3):
    for k, (cmd, p) in cases.items():
        c, a = cpu(), time.perf_counter()
        r = subprocess.run(cmd, input=json.dumps(p).encode(), env=env, capture_output=True)
        w = time.perf_counter() - a
        assert r.returncode == 0, (k, r)
        if i >= 3: res[k].append((w * 1e3, (cpu() - c) * 1e3))
assert not os.path.exists(d + "/hook.err"), open(d + "/hook.err").read()
print("n=%d per row, load %s" % (n, open("/proc/loadavg").read().split()[0]))
print("| case | wall p50 ms | wall p90 ms | CPU p50 ms |\n|---|---:|---:|---:|")
for k, v in res.items():
    w = sorted(x[0] for x in v)
    print("| %s | %.1f | %.1f | %.1f |" % (k, st.median(w), w[int(len(w) * .9)], st.median(x[1] for x in v)))
