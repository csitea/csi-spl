#!/usr/bin/env bash
#------------------------------------------------------------------------------
# py_serve <dir>: a python3 for the front of a test's PATH that answers from
# ONE resident python process (SPL-10288). spl-review-go.tst.sh started python
# 6,451 times in a run, about 45 ms each, nearly all of it the interpreter and
# its imports. Per call the resident process forks, takes the caller's
# arguments, environment, directory, stdin and /dev/fd/N files from
# /proc/<pid> and runs the code in the fork, so a call sees what a process of
# its own would and calls at once stay apart (py-serve.tst.sh compares both).
# Served: python3 -, -c and -I -c; every other form starts the real python3.
# So does a call whose stdin is a socket (a test under node): run it </dev/null.
# An answer that does not arrive whole is never silent: a line on stderr and a
# status other than 0. Not passed on: the umask and the limits. <dir>/py-serve.log: its errors. It
# ends within 1 s of <dir>/python3 or the test's shell being gone. Not a test.
#------------------------------------------------------------------------------
PY_SERVE='
import io, os, re, signal, socket, struct, sys, traceback
import calendar, datetime, glob, hashlib, json, marshal, shlex, subprocess, time, uuid  # loaded once, here
shim, owner = sys.argv[1:]
srv = socket.create_server(("127.0.0.1", 0), backlog=128)
srv.settimeout(1)
signal.signal(signal.SIGCHLD, signal.SIG_IGN)
with open(shim + ".port.new", "w") as f: f.write(str(srv.getsockname()[1]))
os.rename(shim + ".port.new", shim + ".port")

def code(src, name):  # the same few programs come again and again: each is compiled once, kept in <dir>
    kept = "%s.%s" % (shim, hashlib.sha256((name + "\0" + src).encode("utf-8", "surrogateescape")).hexdigest())
    try:
        with open(kept, "rb") as f: return marshal.load(f)
    except OSError: pass
    made = compile(src, name, "exec")
    with open("%s.%d" % (kept, os.getpid()), "wb") as f: marshal.dump(made, f)
    os.rename(f.name, kept)
    return made

def answer(c):
    signal.signal(signal.SIGCHLD, signal.SIG_DFL)
    # until all is sent, an end of this fork resets the connection: the caller reads an error, not a short answer
    linger = lambda on: c.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", on, 0))
    linger(1)
    pid = c.makefile("r").readline().strip()
    if not pid: return  # a caller that was gone before it asked
    proc = "/proc/" + pid + "/"
    read = lambda n: [os.fsdecode(x) for x in open(proc + n, "rb").read().split(b"\0")[:-1]]
    argv = read("cmdline")
    argv = argv[argv.index(shim) + 1:]
    os.environ.clear()
    os.environ.update(x.split("=", 1) for x in read("environ") if "=" in x)
    os.chdir(proc + "cwd")
    os.dup2(os.open(proc + "fd/0", os.O_RDONLY), 0)
    for n in re.findall(r"^/dev/fd/(\d+)$", "\n".join(argv), re.M): os.dup2(os.open(proc + "fd/" + n, os.O_RDONLY), int(n))
    sys.stdin = open(0, encoding="utf-8", errors="surrogateescape")
    if argv[0] == "-I": argv = argv[1:]
    if argv[0] == "-c": src, name, sys.argv = argv[1], "<string>", ["-c"] + argv[2:]
    else: src, name, sys.argv = sys.stdin.read(), "<stdin>", argv
    out, err, rc = io.BytesIO(), io.BytesIO(), 0
    sys.stdout = io.TextIOWrapper(out, "utf-8", "surrogateescape")
    sys.stderr = io.TextIOWrapper(err, "utf-8", "backslashreplace", write_through=True)
    try: exec(code(src, name), {"__name__": "__main__"})
    except SystemExit as e:
        rc = e.code if isinstance(e.code, int) else int(e.code is not None)
        if e.code is not None and not isinstance(e.code, int): print(e.code, file=sys.stderr)
    except BaseException as e:
        rc, tb = 1, e.__traceback__.tb_next
        if tb and tb.tb_frame.f_code is code.__code__: tb = None  # it did not compile: no frame of its own
        traceback.print_exception(e.with_traceback(tb))
    sys.stdout.flush()
    c.sendall(b"%d\0%s\0%s" % (rc & 255, err.getvalue().replace(b"\0", b""), out.getvalue()))
    linger(0)

while os.path.exists(shim) and os.path.exists("/proc/" + owner):
    try: c, _ = srv.accept()
    except TimeoutError: continue
    if os.fork() == 0:
        try: srv.close(); c.settimeout(None); answer(c)
        except BaseException: sys.stderr = sys.__stderr__; traceback.print_exc()
        finally: sys.__stderr__.flush(); os._exit(0)
    c.close()
'
py_serve() {
  local shim="$1/python3" real cat
  # GNU cat, by its name on a box whose cat is the uutils one (Ubuntu 26.04): that one
  # splices, which takes no lock on the offset of a file that callers share, so
  # calls at once wrote over each other's answers (SPL-10288)
  cat="$(command -v gnucat || command -v cat)" || return 1
  real="$(command -v python3)" && mkdir -p "$1" && : >"$shim" || return 1
  # in a subshell, its output off the test's: a `wait` or a captured run never waits for it
  ( "$real" -c "$PY_SERVE" "$shim" "$$" </dev/null >"$1/py-serve.log" 2>&1 & )
  wait_event 30 test -s "$shim.port" || { echo "py_serve: no server: $(cat "$1/py-serve.log")" >&2; return 1; }
  cat >"$shim" <<CLIENT
#!/bin/bash
case "\$1 \${2:-}" in "- "*|"-c "*|"-I -c") ;; *) exec "$real" "\$@" ;; esac
[[ -e /proc/self/fd/0 && ! -S /proc/self/fd/0 ]] || exec "$real" "\$@"
exec {s}<>/dev/tcp/127.0.0.1/$(<"$shim.port") || exit 98
echo \$\$ >&"\$s"
# read -u: fd 0 stays the caller's stdin until the answer is here
IFS= read -r -d '' -u "\$s" rc && IFS= read -r -d '' -u "\$s" err || { echo "py_serve: no answer, see $1/py-serve.log" >&2; exit 98; }
printf '%s' "\$err" >&2
[[ "\$rc" != 0 ]] || exec "$cat" <&"\$s"
"$cat" <&"\$s" || exit 98; exit "\$rc"
CLIENT
  chmod +x "$shim"
}
