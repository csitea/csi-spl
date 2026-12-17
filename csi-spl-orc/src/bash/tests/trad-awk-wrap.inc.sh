#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Shared helper for orc tests that verify no {n}/{m,n} regex intervals under
# traditional awk (mawk 1.3.4 20200120). Prefers a native awk/flag on the host
# that ignores {n} intervals (e.g. mawk --traditional on Debian 13, or old
# mawk); when the host awk keeps {n} even under --traditional (e.g. gawk >= 4),
# builds a python3 wrapper that rewrites {n}/{m,n} intervals inside /.../
# regex literals and -v values to literal [{]n[}] before exec'ing real awk.
#------------------------------------------------------------------------------

_write_trad_awk_py() {
  local dir="$1" real_awk="$2"
  command -v python3 >/dev/null 2>&1 || return 1
  cat >"$dir/awk.py" <<'PYEOF'
#!/usr/bin/env python3
import os, re, sys
REAL_AWK = os.environ["TRAD_REAL_AWK"]
INTV = re.compile(r"(?<!\\)\{(\d+(?:,\d*)?)\}")
esc = lambda s: INTV.sub(r"[{]\1[}]", s)
def rewrite(p):
    out, i, n, s, rx, cc, pt = [], 0, len(p), False, False, False, ""
    while i < n:
        c = p[i]
        if s:
            out.append(c)
            if c == "\\" and i + 1 < n: out.append(p[i + 1]); i += 2; continue
            if c == '"': s, pt = False, '"'
        elif rx:
            if c == "\\" and i + 1 < n: out.extend((c, p[i + 1])); i += 2; continue
            if c == "[" and not cc: cc = True
            elif c == "]" and cc: cc = False
            elif c == "/" and not cc: rx, pt = False, "/"
            elif c == "{" and not cc and (m := INTV.match(p, i)):
                out.append(f"[{{]{m.group(1)}[}}]"); i = m.end(); continue
            out.append(c)
        elif c == "#":
            j = p.find("\n", i); out.append(p[i:] if j < 0 else p[i:j + 1])
            if j < 0: break
            i, pt = j + 1, "\n"; continue
        elif c == '"': s = True; out.append(c)
        elif c == "/" and pt not in ("id", "num", ")", "]", "++", "--"): rx = True; out.append(c)
        else:
            out.append(c)
            if c.isspace(): pt = "\n" if c == "\n" else pt
            elif c.isalpha() or c == "_":
                j = i + 1
                while j < n and (p[j].isalnum() or p[j] == "_"): j += 1
                out.extend(p[i + 1:j]); w = p[i:j]
                pt = "kw" if w in ("print", "printf", "return", "if", "while", "for", "in") else "id"
                i = j; continue
            elif c.isdigit():
                j = i + 1
                while j < n and (p[j].isdigit() or p[j] == "."): j += 1
                out.extend(p[i + 1:j]); pt, i = "num", j; continue
            elif p[i:i + 2] in ("++", "--"): out.append(p[i + 1]); pt, i = p[i:i + 2], i + 2; continue
            else: pt = c
        i += 1
    return "".join(out)
args, out, i, done = sys.argv[1:], [], 0, False
while i < len(args):
    a = args[i]
    if not done and a == "--":
        out.append(a); i += 1
        if i < len(args): out.append(rewrite(args[i])); i += 1
        done = True
    elif not done and a in ("-F", "-f", "-v", "-W", "-E"):
        out.append(a)
        if i + 1 < len(args):
            v = args[i + 1]
            if a == "-v" and "=" in v: k, val = v.split("=", 1); v = f"{k}={esc(val)}"
            elif a == "-f": done = True
            out.append(v); i += 2
        else: i += 1
    elif not done and a.startswith("-v") and "=" in a:
        k, val = a[2:].split("=", 1); out.append(f"-v{k}={esc(val)}"); i += 1
    elif not done and a.startswith("-"): out.append(a); i += 1
    elif not done: out.append(rewrite(a)); done = True; i += 1
    else: out.append(a); i += 1
os.execv(REAL_AWK, [REAL_AWK] + out)
PYEOF
  printf '#!/bin/sh\nTRAD_REAL_AWK="%s" exec python3 "%s/awk.py" "$@"\n' "$real_awk" "$dir" >"$dir/awk"
  chmod +x "$dir/awk" "$dir/awk.py"
}

make_trad_awk() {
  local dir="$1" real_awk cand bin bin_path flag
  mkdir -p "$dir"
  real_awk="$(command -v awk)"
  for cand in "$real_awk --traditional" "mawk --traditional" "original-awk" "nawk" "$real_awk" "mawk"; do
    bin="${cand%% *}"
    flag="${cand#"$bin"}"; flag="${flag# }"
    bin_path="$(command -v "$bin" 2>/dev/null)" || continue
    if [ -z "$(printf '0123456789\n' | "$bin_path" ${flag:+"$flag"} '/^[0-9]{10}$/' 2>/dev/null)" ] &&
       [ "$(printf '0123456789\n' | "$bin_path" ${flag:+"$flag"} '/^[0-9]+$/' 2>/dev/null)" = "0123456789" ]; then
      printf '#!/bin/sh\nexec "%s"%s "$@"\n' "$bin_path" "${flag:+ $flag}" >"$dir/awk"
      chmod +x "$dir/awk"
      return 0
    fi
  done
  _write_trad_awk_py "$dir" "$real_awk"
}

# awk_interval_hits <root> - the static half: every {n} / {m,n} interval in an
# awk program of a tracked shell or .awk file under <root>, one
# "<file>:<line>: <text>" each; rc 1 with hits, 2 when it cannot scan. It walks
# each awk command's quoted words (multi-line programs too), and follows
# -v x="$VAR" to the nearest VAR='...{n}...' set above it in the file. It
# cannot see a regex built at run time or set in another file. The probes of the wrapper
# above (trad-awk/awk) are meant to hold an interval and are skipped.
awk_interval_hits() {
  command -v python3 >/dev/null 2>&1 || { echo "awk_interval_hits: no python3"; return 2; }
  python3 -I - "$1" <<'PYEOF'
import os, re, subprocess, sys
root = sys.argv[1]
INTV = re.compile(r"(?<![\\$])\{\d+(?:,\d*)?\}")
AWK = re.compile(r"(?<!trad-)(?<!trad-awk/)\b[gmn]?awk\b(?=[\s\"])")
VAR = re.compile(r"-v\s*\w+=\"?\$\{?(\w+)")
ls = subprocess.run(["git", "-C", root, "ls-files", "-z", "--", "*.sh", "*.bash", "*.awk", "*/run"],
                    capture_output=True, text=True)
files = [f for f in ls.stdout.split("\0") if f]
if ls.returncode or not files:
    print("awk_interval_hits: no tracked shell file under " + root); sys.exit(2)
def command(t, i):  # the end of the command at i, and its quoted spans
    q, start, spans = "", 0, []
    while i < len(t):
        c = t[i]
        if c == "\\" and q != "'": i += 2; continue
        if q:
            if c == q: spans.append((start, i)); q = ""
        elif c in "'\"": q, start = c, i + 1
        elif c in "\n|;&)": break
        i += 1
    return i, spans
hits = set()
for f in files:
    try: t = open(os.path.join(root, f), encoding="utf-8", errors="replace").read()
    except OSError: continue
    if "awk" not in f + t or not INTV.search(t): continue
    def hit(pos): hits.add((f, t.count("\n", 0, pos) + 1))
    if f.endswith(".awk"):
        for x in INTV.finditer(t): hit(x.start())
        continue
    for m in AWK.finditer(t):
        if t[t.rfind("\n", 0, m.start()) + 1:m.start()].lstrip().startswith("#"): continue
        end, spans = command(t, m.end())
        for a, b in spans:
            for x in INTV.finditer(t, a, b): hit(x.start())
        for v in VAR.findall(t[m.end():end]):
            sets = list(re.finditer(r"(?m)^[^#\n]*\b" + v + r"=('[^']*'|\"[^\"]*\"|\S*)", t[:m.start()]))
            if sets and INTV.search(sets[-1].group(1)): hit(sets[-1].start(1))
for f, n in sorted(hits):
    line = open(os.path.join(root, f), encoding="utf-8", errors="replace").read().split("\n")[n - 1]
    print(f"{f}:{n}: {line.strip()[:160]}")
sys.exit(1 if hits else 0)
PYEOF
}
