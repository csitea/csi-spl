#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9224 - do_spl_poll_form builds a checkbox poll form from
#          tab-separated rows (key, title, url), one checkbox and one
#          clickable link per line (owner HUM-10, csitea 4d6d2bf6, msg
#          b97d8aff: "CHECK BOX AND A CLICKABLE LINK"), read back through the
#          WUI's own poll.mjs and poll-links.mjs.
#   1. RED CONTROL: a row with no url is refused, the FATAL names the row,
#      no form printed; CONTROL: the same rows with the url print the form
#   2. a missing title, a url that is not http(s), a doubled key (any case),
#      a key the grammar refuses (9 chars, a dash), a "Chat about this" title
#      -> each refused, naming its row
#   3. a form past POLL_FORM_MAX_BYTES -> refused, naming the row that passes it
#   4. `[`, `]`, `(` in a title and `(` `)` in a url: the WUI's parsers read
#      one checkbox with one link per line, the title and url intact
#   5. RED CONTROL of the read-back: a WUI link parser that finds no link
#      (planted copy of the utils) refuses every row; the real one passes
#   6. blank and `#` lines skipped, row numbers are file lines; no question
#      and an empty rows file refused
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
UTILS="$APP_ROOT/csi-spl-wui/src/utils"
TAB=$'\t'

# form <rows text> [VAR=value]... -> rc; output in $T/o
form() {
  local rows="$1"; shift
  printf '%s\n' "$rows" >"$T/rows.tsv"
  SNIPPET=do_spl_poll_form IN_ORC_RUN=spl-poll-form in_orc POLL_ROWS_FILE="$T/rows.tsv" \
    POLL_QUESTION='Which gigs do I apply for?' "$@" >"$T/o" 2>&1
}
refused() { # <label> <must-name>...: rc != 0, no form printed, each piece named
  local label="$1" n ok=1; shift
  (( rc != 0 )) && ! grep -q '^```poll' "$T/o" && grep -q 'FATAL no form printed' "$T/o" || ok=0
  for n in "$@"; do grep -qF -- "$n" "$T/o" || ok=0; done
  (( ok )) && pass "$label" || fail "$label (rc $rc): $(cat "$T/o")"
}
# readback <utils dir>: the printed form through poll.mjs + poll-links.mjs ->
# one line per option: key|label|href|parts (the reader's view)
readback() {
  node --input-type=module -e '
    import { register } from "node:module"
    register("data:text/javascript," + encodeURIComponent(`export async function resolve(s, c, n) {
      try { return await n(s, c) } catch (e) { if (s === "markdown-it") return { url: "data:text/javascript,export default class {}", shortCircuit: true }; throw e } }`))
    const { readFileSync } = await import("node:fs")
    const { parsePoll } = await import(process.argv[1] + "/poll.mjs")
    const { pollTextParts } = await import(process.argv[1] + "/poll-links.mjs")
    const lines = readFileSync(process.argv[2], "utf8").trim().split("\n")
    const p = parsePoll(lines.slice(1, -1).join("\n"))
    console.log(`multi=${p.multi} questions=${p.questions.length} q=${p.questions[0].text}`)
    for (const o of p.questions[0].options) {
      const parts = pollTextParts(o.text)
      console.log([o.key, parts[0].text, parts[0].href, parts.length].join("|"))
    }' "$1" "$T/o"
}

GOOD="N1${TAB}Software Engineers, Agentic AI${TAB}https://example.com/1
N2${TAB}Data Platform Lead${TAB}https://example.com/2"

# --- 1. RED CONTROL: no url ------------------------------------------------------
form "N1${TAB}Software Engineers, Agentic AI${TAB}
N2${TAB}Data Platform Lead${TAB}https://example.com/2"; rc=$?
refused "1. a row with no url is refused, naming the row" 'FATAL poll form: row 1: key N1: the url is missing'
form "$GOOD"; rc=$?
WANT='```poll
Which gigs do I apply for?
[N1] [Software Engineers, Agentic AI](https://example.com/1)
[N2] [Data Platform Lead](https://example.com/2)
```'
(( rc == 0 )) && [[ "$(cat "$T/o")" == "$WANT" ]] && pass "1. CONTROL: the same rows with the url print the form, byte for byte" ||
  fail "1. CONTROL (rc $rc): $(cat "$T/o")"

# --- 2. each refusal names its row -------------------------------------------------
form "$GOOD
N3${TAB}${TAB}https://example.com/3"; rc=$?
refused "2. a missing title is refused" 'row 3: key N3: the title is missing'
form "$GOOD
N3${TAB}Shell${TAB}javascript:alert(1)"; rc=$?
refused "2. a javascript: url is refused" 'row 3: key N3: url "javascript:alert(1)" is not http(s)'
form "N3${TAB}Ftp${TAB}ftp://example.com/f
$GOOD"; rc=$?
refused "2. an ftp url is refused" 'row 1: key N3: url "ftp://example.com/f" is not http(s)'
form "$GOOD
n1${TAB}Again${TAB}https://example.com/9"; rc=$?
refused "2. a doubled key (other case) is refused" 'row 3: key N1 doubled (first on row 1)'
form "ABCDEFGHI${TAB}Long${TAB}https://example.com/l
N-2${TAB}Dash${TAB}https://example.com/d"; rc=$?
refused "2. keys the grammar refuses are refused, every row named" \
  'row 1: key "ABCDEFGHI" is not 1 to 8 letters or digits' 'row 2: key "N-2" is not 1 to 8 letters or digits'
form "${TAB}No key${TAB}https://example.com/k"; rc=$?
refused "2. a missing key is refused" 'row 1: the key is missing'
form "C${TAB}Chat about this${TAB}https://example.com/c"; rc=$?
refused "2. a title the WUI drops (Chat about this) is refused" "row 1: key C: the title \"Chat about this\" is the WUI's own last option"

# --- 3. the message limit ----------------------------------------------------------------
form "$GOOD" POLL_FORM_MAX_BYTES=120; rc=$?
refused "3. a form past the byte cap is refused, naming the row that passes it" \
  'row 2: the form passes the message limit of 120 bytes here'

# --- 4. brackets in titles, parens in urls ---------------------------------------------
form "A${TAB}Lead [Remote] (EU) ]x[${TAB}https://example.com/wiki/A_(b)?q=[1]
B${TAB}Plain${TAB}http://example.com/b"; rc=$?
if (( rc == 0 )); then
  got="$(readback "$UTILS" 2>&1)"
  want="multi=true questions=1 q=Which gigs do I apply for?
A|Lead (Remote) (EU) )x(|https://example.com/wiki/A_%28b%29?q=[1]|1
B|Plain|http://example.com/b|1"
  [[ "$got" == "$want" ]] && pass "4. [ ] ( in a title and ( ) in a url: one checkbox, one whole link per line" ||
    fail "4. read-back: $got"$'\n'"form: $(cat "$T/o")"
else
  fail "4. (rc $rc): $(cat "$T/o")"
fi

# --- 5. RED CONTROL of the read-back ------------------------------------------------------
mkdir -p "$T/utils"
cp "$UTILS"/*.mjs "$T/utils/"
printf 'export function pollTextParts(text) { return [{ text: String(text) }] }\n' >"$T/utils/poll-links.mjs"
form "$GOOD" POLL_FORM_WUI_UTILS="$T/utils"; rc=$?
refused "5. RED CONTROL: a link parser that finds no link refuses every row" \
  'row 1: the WUI does not read "[N1] [Software Engineers, Agentic AI](https://example.com/1)" as one checkbox with one link' \
  'row 2: the WUI does not read'
form "$GOOD" POLL_FORM_WUI_UTILS="$UTILS"; rc=$?
(( rc == 0 )) && [[ "$(cat "$T/o")" == "$WANT" ]] && pass "5. CONTROL: the real WUI utils pass the same rows" || fail "5. CONTROL (rc $rc): $(cat "$T/o")"

# --- 6. comments, blanks, question, empty --------------------------------------------------
form "# key title url

$GOOD"; rc=$?
(( rc == 0 )) && [[ "$(cat "$T/o")" == "$WANT" ]] && pass "6. blank and # lines are skipped" || fail "6. skip (rc $rc): $(cat "$T/o")"
form "# header

N1${TAB}x${TAB}gopher://example.com"; rc=$?
refused "6. row numbers count file lines" 'row 3: key N1'
form "$GOOD" POLL_QUESTION=' '; rc=$?
refused "6. no question is refused" 'question: missing'
form "# only a comment"; rc=$?
refused "6. a rows file with no row is refused" 'holds no row'

echo "spl-poll-form: $fails failure(s)"
((fails == 0))
