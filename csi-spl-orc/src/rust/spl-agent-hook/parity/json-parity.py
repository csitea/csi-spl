"""json-parity.py <hook.sh> <binary>: `json` against the hook's own loads / dumps"""

import random, subprocess, sys

src, ns, rnd = open(sys.argv[1]).read(), {}, random.Random(9602)
code = src[src.index("\nimport _json") : src.index("\nEVENTS =")]
code += src[src.index("\nclass _Ctx:") : src.index("\ndef readj(")]
exec(code, ns)  # noqa: S102 -- the hook's own functions, from the tree
TOK = (
    r"\u \u00e4 \ud83d \ude00 \uDBFF \u12 \u+123 \n \t \r \b \f \/ \\ \" \x \ a".split()
)
NUM = "0 -0 -0.0 - 01 -7 1. 1.0 1e5 1E+22 1.5e-5 0.0001 1e999 -1e999 1e 1e-400 5e-324 1e16"
NUM += " 9999999999999998.0 123456789012345678901 9007199254740993.0 799768938806521.25"
NUM += " NaN Infinity -Infinity -NaN null true"
ATOM = NUM.split() + [
    '""',
    '"a"',
    r'"\ud83d"',
    "9" * 4300,
    "-" + "9" * 4300,
    "9" * 4301,
]
SOUP = [*ATOM, *"[]{},: \r\xa0\ufeff", '"a":', '"b" : ']
TOK += '"\t\x01\x7f\u00e9\u4e2d\U0001f600 \u00a0\x1c\ufeff'


def oracle(text):
    try:
        obj = ns["loads"](text)
        sys.setrecursionlimit(9999)  # only loads is held to the hook's own limit
        return ns["dumps"](obj)
    except (ValueError, SystemError, RecursionError):  # SystemError: a bad string
        return "error"
    finally:
        sys.setrecursionlimit(1000)


def tree(depth):
    r = rnd.random() if depth else 0
    if r < 0.3:
        return rnd.choice(ATOM)
    kids = [tree(depth - 1) for _ in range(rnd.randrange(5))]
    if r < 0.6:
        return "[" + rnd.choice([",", " , "]).join(kids) + "]"
    return "{" + ", ".join(f'"{rnd.choice("aab")}": {k}' for k in kids) + "}"


cases = ["", " ", "null", " true\x1c", "false", "nul", "nullx"]
for i in range(150000):
    cases.append(" " * (i % 2) + '"' + "".join(rnd.choices(TOK, k=i % 7)) + '"')
for i in range(20000):
    cases += [tree(3), "".join(rnd.choices(SOUP, k=i % 7))]
    cases.append(repr(rnd.uniform(-1, 1) * 10.0 ** rnd.randrange(-320, 308)))
    cases.append(repr(rnd.randrange(1 << 53) / 2.0 ** rnd.randrange(60)))
for n in (900, 200000):  # the hook's limit is about 995
    cases += ["[" * n + "]" * n, '{"a":' * n + "1" + "}" * n, "[" * n]
run = subprocess.run([sys.argv[2], "json"], input="\n".join(cases).encode(), stdout=-1)
got = run.stdout.decode().split("\n")[:-1]
bad = [x for x in zip(cases, map(oracle, cases), got) if x[1] != x[2]]
ok = len(got) - got.count("error")
print(
    *(f"{x!r:.300}" for x in bad[:9]),
    f"{len(cases)} cases, {ok} valid, {len(bad)} differ",
    sep="\n",
)
sys.exit(bool(bad) or run.returncode or len(got) != len(cases))
