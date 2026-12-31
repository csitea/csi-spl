#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: doc_tokens of src/bash/scripts/lang_doc_tokens.py (SPL-7156, spec
#          202 section 6.2): a document's text as prose and kept tokens.
#   1. CASES: a text and the tokens it must give, prose left out; an "=" line is
#      the twin, a text the same rule must leave alone. The expected values are
#      what markdown-it draws with the options of md() of the web app. In each
#      case the texts joined give the input back byte for byte.
#   2. TIME: 480,000 characters per hostile text, one per rule of the reader,
#      each in at most MAX_CPU_S seconds of CPU.
# LANG_DOC_TOKENS_PY=<file> reads the table through another reader with the same
# doc_tokens: the red control.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

cat >"$T/cases.py" <<'EOF_PY'
import importlib.util, sys, time

spec = importlib.util.spec_from_file_location("reader", sys.argv[1])
reader = importlib.util.module_from_spec(spec)
spec.loader.exec_module(reader)
MAX_CPU_S = 10  # for each text by itself
def code(text):
    return ("code", text, "")


def hold(text, kind="placeholder"):
    return (kind, text, "")


# (name, text, its tokens but the prose)
CASES = [
    ("= a placeholder", "GET {doc} now", [hold("{doc}")]),
    ("a fence with a fence indented in it", "```\na\n    ```\nrm one\n```\nz `b`", [code("```\na\n    ```\nrm one\n```")]),
    ("= a fence closed at 3 spaces", "```\na\n   ```\nrm `b`", [code("```\na\n   ```")]),
    ("a fence with CRLF", "```\r\nrm a\r\n```\r\nT `b`\r\n", [code("```\r\nrm a\r\n```")]),
    ("a fence with a blank line in a list", "- a\n\n  ```\n  b\n\n  c\n  ```\n  `d`", [code("```\n  b\n\n  c\n  ```")]),
    ("= a fence the list ends", "- ```\n  b\n\nc `d`", [code("```\n  b\n")]),
    ("a fence in a quote", "> ```\n> b\n> ```\n> `d`", [code("```\n> b\n> ```")]),
    ("an unclosed fence", "a\n\n```\nb\n\n`c`", [code("```\nb\n\n`c`")]),
    ("a fence with a longer one in it", "~~~\na\n~~~~ b\nc\n~~~~~\n`d`", [code("~~~\na\n~~~~ b\nc\n~~~~~")]),
    ("= a fence longer than it", "~~~~~~\na\n~~~~~\nb\n~~~~~~", [code("~~~~~~\na\n~~~~~\nb\n~~~~~~")]),
    ("indented code", "t\n\n    rm `a`\n\nx", [code("rm `a`")]),
]
N = 480000
TIMED = {u: u * (N // len(u)) for u in ("{", "> ", "- ", "    x\n", "~~~\n")}
for name, text, want in CASES:
    got = reader.doc_tokens(text)
    ok = "".join(t for _, t, _ in got) == text and [t for t in got if t[0] != "prose"] == want
    print("PASS:" if ok else "FAIL:", name, "" if ok else f"want {want} got {got}")
for name, text in TIMED.items():
    start = time.process_time()
    ok = "".join(t for _, t, _ in reader.doc_tokens(text)) == text
    took = time.process_time() - start
    print("PASS:" if ok and took < MAX_CPU_S else "FAIL:", f"time {name!r} {took:.1f} s")
print("DONE")
EOF_PY
python3 -I "$T/cases.py" "${LANG_DOC_TOKENS_PY:-$PROJ_ROOT/src/bash/scripts/lang_doc_tokens.py}" >"$T/out" 2>&1
cat "$T/out"
fails=$(grep -c '^FAIL' "$T/out")
[[ "$(tail -n 1 "$T/out")" == DONE ]] || fail "the table ran to its end"
echo "fails=$fails"
[[ "$fails" -eq 0 ]]
