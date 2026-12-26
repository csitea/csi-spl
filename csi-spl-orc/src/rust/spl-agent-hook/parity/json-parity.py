"""spl-agent-hook json against the hook's own loads / dumps, cut out of its
Python: json-parity.py <spool-agent-hook.sh> <binary> [random cases]"""
import json, random, subprocess, sys

src = open(sys.argv[1]).read()
ns = {}
exec(src[src.index("\nimport _json") + 1:src.index("\nEVENTS =")]
     + src[src.index("\nclass _Ctx:"):src.index("\ndef readj(")], ns)
rnd = random.Random(9602)
ATOMS = ['0', '-0', '-', '01', '12', '-7', '1.', '1.0', '-0.0', '1e5', '1e16', '1E+22', '1.5e-5', '0.0001', '1e999',
         '-1e999', '1e', '1e-400', '123456789012345678901', '0.1', '9007199254740993.0', '799768938806521.25', 'null', 'true', 'false', 'nul',
         'NaN', 'Infinity', '-Infinity', '""', '"a"', '"', '"\\', '"\\n\\t\\"\\\\\\/\\b\\f\\r"', '"\\x"', '"\\u00e4"',
         '"\\u12"', '"\\u+123"', '"\\ud83d\\ude00"', '"\\ud83d"', '"\\ude00x"', '"\\ud83d\\u0041"', '"\\ud83d\\ud83d\\ude00"',
         '"\t\x01\x7f"', '"\u00e9\u4e2d\U0001f600"', '9' * 4300, '9' * 4301]
SOUP = ATOMS + ['[', ']', '{', '}', ',', ':', ' ', '\r', '\u00a0', '\x1c', '\ufeff', '"a":', '"b":']


def tree(depth):
    r = rnd.random()
    if depth == 0 or r < 0.4:
        return rnd.choice(ATOMS)
    if r < 0.7:
        return "[" + rnd.choice([",", " , "]).join(tree(depth - 1) for _ in range(rnd.randrange(4))) + "]"
    return "{" + ", ".join('"%s": %s' % (rnd.choice("aabc"), tree(depth - 1)) for _ in range(rnd.randrange(5))) + "}"


def oracle(text):
    try:
        return ns["dumps"](ns["loads"](text))
    except ValueError:
        return "error"


n = int(sys.argv[3]) if len(sys.argv) > 3 else 20000
cases = ATOMS + ["", " "] + [tree(3) for _ in range(n)]
cases += ["".join(rnd.choice(SOUP) for _ in range(rnd.randrange(1, 7))) for _ in range(n)]
cases += [repr(rnd.uniform(-1, 1) * 10.0 ** rnd.randrange(-320, 308)) for _ in range(n)]
cases += [repr(rnd.randrange(1 << 53) / 2.0 ** rnd.randrange(60)) for _ in range(n)]
got = subprocess.run([sys.argv[2], "json"], input="\n".join(cases) + "\n", capture_output=True, text=True, check=True).stdout.split("\n")
bad = [(c, w, g) for c, w, g in zip(cases, map(oracle, cases), got) if w != g]
ok = sum(g != "error" for g in got[:-1])
for c, w, g in bad[:10]:
    print("DIFF %.80r: python %.80s, rust %.80s" % (c, w, g))
print("json-parity: %d cases (%d valid), %d differ" % (len(cases), ok, len(bad)))
sys.exit(bool(bad) or len(got) != len(cases) + 1)
