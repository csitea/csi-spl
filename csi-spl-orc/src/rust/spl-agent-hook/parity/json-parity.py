"""json-parity.py <hook.sh> <binary>: `json` against the hook's own loads / dumps"""

import random, subprocess, sys

src, ns, rnd = open(sys.argv[1]).read(), {}, random.Random(9602)
code = src[src.index("\nimport _json") : src.index("\nEVENTS =")]
code += src[src.index("\nclass _Ctx:") : src.index("\ndef readj(")]
exec(code, ns)  # noqa: S102 -- the hook's own functions, from the tree
TOK = (
    r"\u \u00e4 \ud83d \ude00 \uDBFF \u12 \u+123 \n \t \r \b \f \/ \\ \" \x \ a".split()
)
TOK += '"\t\x01\x7f\u00e9\u4e2d\U0001f600 \u00a0\x1c\ufeff'


def oracle(text):
    try:
        return ns["dumps"](ns["loads"](text))
    except (ValueError, SystemError):  # SystemError: a bad string, json not loaded
        return "error"


cases = ["", " ", "null", " true\x1c", "false", "nul", "nullx"]
for i in range(150000):
    cases.append(" " * (i % 2) + '"' + "".join(rnd.choices(TOK, k=i % 7)) + '"')
run = subprocess.run([sys.argv[2], "json"], input="\n".join(cases).encode(), stdout=-1)
got = run.stdout.decode().split("\n")[:-1]
bad = [x for x in zip(cases, map(oracle, cases), got) if x[1] != x[2]]
ok = len(got) - got.count("error")
print(*bad[:9], f"{len(cases)} cases, {ok} valid, {len(bad)} differ", sep="\n")
sys.exit(bool(bad) or run.returncode or len(got) != len(cases))
