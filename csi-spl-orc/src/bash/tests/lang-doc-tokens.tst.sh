#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: doc_tokens of src/bash/scripts/lang_doc_tokens.py (SPL-7156, spec
#          202 section 6.2): a document's text as prose and kept tokens.
#   1. CASES: a text and the tokens it must give, prose left out; an "=" line is
#      the twin, a text the same rule must leave alone. The expected values are
#      what markdown-it draws with the options of md() of the web app. In each
#      case the texts joined give the input back byte for byte.
#   2. TIME: 480,000 characters per hostile text, one per rule of the reader,
#      each in at most MAX_CPU_S seconds of CPU (the old code: 14 to 20 s for
#      "<a id=" and the backtick runs; here most take under 1 s, none over 3).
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
U = "https://e.com/x"


def link(text, target=None):
    return ("link", text, text if target is None else target)


def code(text):
    return ("code", text, "")


def hold(text, kind="placeholder"):
    return (kind, text, "")


DOC = "https://example.com/v1/{doc}/items"
WIKI = "https://bg.wikipedia.org/wiki/София"
REFS = "\n\n[a]: /u1\n[b]: /u2"
DEFS = [link("[a]: /u1", "/u1"), link("[b]: /u2", "/u2")]
# (name, text, its tokens but the prose)
CASES = [
    ("a placeholder in a URL", f"GET {DOC} now", [link(DOC)]),
    ("= a placeholder", "GET {doc} now", [hold("{doc}")]),
    ("a URL in Cyrillic", f"see {WIKI} now", [link(WIKI)]),
    ("a letter past ASCII in a path", "https://example.com/työ/a x", [link("https://example.com/työ/a")]),
    ("a reference", "[guide][a] x" + REFS, [link("][a]", "/u1"), *DEFS]),
    ("= the other one", "[guide][b] x" + REFS, [link("][b]", "/u2"), *DEFS]),
    ("a reference by its label", "[A] [b][] x" + REFS, [link("[A]", "/u1"), link("[b][]", "/u2"), *DEFS]),
    ("= a reference to nothing", "[guide][c] [c] x" + REFS, DEFS),
    ("a definition over two lines, in a quote", "> [a]:\n> /u1", [link("[a]:\n> /u1", "/u1")]),
    ("an address in <>", "<mailto:a@example.com> <b@example.com>", [link("<mailto:a@example.com>", "mailto:a@example.com"), link("<b@example.com>", "mailto:b@example.com")]),
    ("= an unknown tag", "<doc> x", []),
    ("a bare address", "to a@example.com, now", [link("a@example.com", "mailto:a@example.com")]),
    ("= an @ alone", "at @home a@b", []),
    ("an upper case scheme", "HTTPS://e.com/a x", [link("HTTPS://e.com/a")]),
    ("www", "www.e.com/a x", [link("www.e.com/a", "http://www.e.com/a")]),
    ("a bare name", "see guide.md x", [link("guide.md", "http://guide.md")]),
    ("= no name", "e.g. this.that x", []),
    ("a URL with a '", "https://e.com/a'b now", [link("https://e.com/a'b")]),
    ("a URL with [ ]", "https://e.com/a[1]b now", [link("https://e.com/a[1]b")]),
    ("= a URL in brackets", f"[{U}] now", [link(U)]),
    ("a target with two levels", "[a](x_(b(c))/d) c", [link("](x_(b(c))/d)", "x_(b(c))/d")]),
    ("a target with a pair in a pair", "[a](u(b(c))d) x", [link("](u(b(c))d)", "u(b(c))d")]),
    ("= a target left open", "[a](x_(b(c)/d c", []),
    ("a fence with a fence indented in it", "```\na\n    ```\nrm one\n```\nz `b`", [code("```\na\n    ```\nrm one\n```"), code("`b`")]),
    ("= a fence closed at 3 spaces", "```\na\n   ```\nrm `b`", [code("```\na\n   ```"), code("`b`")]),
    ("a code span behind an escaped tick", "\\`a `b` x", [code("`b`")]),
    ("= a code span over it", "`\\` `b` x", [code("`\\`"), code("`b`")]),
    ("a fence with CRLF", "```\r\nrm a\r\n```\r\nT `b`\r\n", [code("```\r\nrm a\r\n```"), code("`b`")]),
    ("a tick per list item", "- a ` b\n- c ` d", []),
    ("= a span in one item", "- a ` b\n  c ` d", [code("` b\n  c `")]),
    ("a tick per table cell", "| a ` b | c ` d |\n|---|---|\n| `e` | ` |", [code("`e`")]),
    ("= the same line, no table", "| a ` b | c ` d |", [code("` b | c `")]),
    ("a : behind a host", "see https://e.com: now", [link("https://e.com")]),
    ("= a port", "see https://e.com:80 now", [link("https://e.com:80")]),
    ("a fence with a blank line in a list", "- a\n\n  ```\n  b\n\n  c\n  ```\n  `d`", [code("```\n  b\n\n  c\n  ```"), code("`d`")]),
    ("= a fence the list ends", "- ```\n  b\n\nc `d`", [code("```\n  b\n"), code("`d`")]),
    ("a fence in a quote", "> ```\n> b\n> ```\n> `d`", [code("```\n> b\n> ```"), code("`d`")]),
    ("a URL behind a word character", "_https://e.com/x_ ok", [link("https://e.com/x_")]),
    ("a URL behind CJK text", f"見て{U} ok", [link(U)]),
    ("= a letter before the scheme", f"x{U} ok", []),
    ("a URL with ( )", "https://e.com/x_(b) c", [link("https://e.com/x_(b)")]),
    ("= a URL in ( )", f"({U}) c", [link(U)]),
    ("a target between spaces", "[a]( u1 ) c", [link("]( u1 )", "u1")]),
    ("a title is prose", '[a](u1 "ti") c', [link("](u1", "u1")]),
    ("href='u1'", "<a href='u1'>x</a>", [link("<a href='u1'>", "u1")]),
    ("href=u1", "<a href=u1>x</a>", [link("<a href=u1>", "u1")]),
    ("html <code> and <pre>: not covered, prose", "<code>rm a</code> <pre>rm b</pre>", []),
    ("= href in the text", "href='u1' x", []),
    ("anchors", '<a id="x"></a>{#y} z', [hold('<a id="x"></a>', "anchor"), hold("{#y}", "anchor")]),
    ("a text that starts with a URL", f"{U} more", [link(U)]),
    ("a text that starts with a definition", f"[x]: {U}", [link(f"[x]: {U}", U)]),
    ("= an escaped one", "\\[x]: /u", []),
    ("an unclosed fence", "a\n\n```\nb\n\n`c`", [code("```\nb\n\n`c`")]),
    ("a fence with a longer one in it", "~~~\na\n~~~~ b\nc\n~~~~~\n`d`", [code("~~~\na\n~~~~ b\nc\n~~~~~"), code("`d`")]),
    ("= a fence longer than it", "~~~~~~\na\n~~~~~\nb\n~~~~~~", [code("~~~~~~\na\n~~~~~\nb\n~~~~~~")]),
    ("indented code", "t\n\n    rm `a`\n\nx", [code("rm `a`")]),
    ("= an indented line of a paragraph", "t\n    rm `a`", [code("`a`")]),
    ("a URL as a label", f"[{U}]({U}) c", [link(f"]({U})", U)]),
    ("a picture in a link", "[![a](p.png)](u1)", [link("](p.png)", "p.png"), link("](u1)", "u1")]),
]
N = 480000
TIMED = {u: u * (N // len(u)) for u in (
    "<a id=", "[a](", "[a](()", '[a](u "', "[a]: u\n", '[a]: u "\n', "![", "[a][", "a@", "a@b.co,", "a.b ",
    "https://e.com/[", "https://e.com/(a", "//a", "{", "> ", "- ", "    x\n", "|a|\n|-|\n", "~~~\n", "\\`", "&a", "_a")}
TIMED["rising ticks"] = "".join("`" * i + "a" for i in range(1, 980))
TIMED["falling ticks"] = "".join("`" * i + "a" for i in range(980, 0, -1))
TIMED["nested labels"] = "[a]: u\n\n" + "[" * (N // 2) + "]" * (N // 2)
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
