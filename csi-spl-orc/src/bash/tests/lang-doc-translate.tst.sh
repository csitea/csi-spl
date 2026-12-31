#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: lang-review-gct.py --translate (spec 202 row T1, SPL-7156) with a stub
#          API on 127.0.0.1: upper case, line ends folded as html has them.
#   1. code, links, {name}, anchors and the layout come back as they were
#   2. the plan has a line per section, an empty one has no text
#   3. the API refuses: exit 2, the plan and no text
#   4. long runs of one character take no quadratic time
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
eq() { [ "$2" = "$3" ] && pass "$1" || fail "$1: want '$2' got '$3' $(cat "$T/o")"; }
cat >"$T/api.py" <<'EOF'
import html, json, os, re, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
log, port = sys.argv[1:]
class H(BaseHTTPRequestHandler):
    def do_POST(self):
        raw = self.rfile.read(int(self.headers["Content-Length"])).decode()
        open(log, "a").write(raw + "\n")
        up = lambda c: "".join(p if p[:5] == "<span" else html.escape(html.unescape(p).upper(), quote=False) for p in re.split("(<span.*?</span>)", c))
        self.send_response(403 if "REFUSE" in raw else 200); self.end_headers()
        self.wfile.write(json.dumps({"translations": [{"translatedText": " ".join(up(c).split())} for c in json.loads(raw)["contents"]]}).encode())
    def log_message(self, *a): pass
s = HTTPServer(("127.0.0.1", 0), H)
open(port + ".tmp", "w").write(str(s.server_port)); os.rename(port + ".tmp", port); s.serve_forever()
EOF
python3 -I "$T/api.py" "$T/api" "$T/port" & SRV=$!
trap 'kill "$SRV" 2>/dev/null; rm -rf "${T:?}"' EXIT
wait_event 10 test -s "$T/port" || fail "the stub API started"
tr_doc() {  # <body>: translate a document with that body, into $T/out; -> the exit code
  rm -rf "${T:?}/out"; mkdir "$T/out"; : >"$T/api"
  printf %s "$1" | jq -Rsc '{s: {title: "guide", lang: "en", items: [{id: "a", title: "save {name}", body: .}, {id: "b", title: "", body: ""}]},
    t: {title: "", lang: "fi", items: [{id: "ta", outline: "1", attrs: {translation_of: "a"}}, {id: "tb", outline: "2", attrs: {translation_of: "b"}}]}}' >"$T/doc"
  timeout 20 python3 -I "$PROJ_ROOT/src/bash/scripts/lang-review-gct.py" --doc "$T/doc" --translate --out-dir "$T/out" --project p \
    --endpoint "http://127.0.0.1:$(cat "$T/port")" 3<<<"Authorization: Bearer x" >"$T/o" 2>&1
  echo $?
}

# 1. each line: a body, ";" a line end -> what comes back
while IFS='~' read -r body want; do
  eq "1. $body" "0 ${want//;/$'\n'}" "$(tr_doc "${body//;/$'\n'}") $(cat "$T/out/1.body")"
  grep -q secret "$T/api" && fail "1. ... no code is sent" || pass "1. ... no code is sent"
done <<'EOF'
run `secret -l`, see [this](u1) & {name}~RUN `secret -l`, SEE [THIS](u1) & {name}
two lines;of one text~TWO LINES OF ONE TEXT
run:;```sh;echo secret;```;end~RUN:;```sh;echo secret;```;END
<a id="x"></a>end;;;new~<a id="x"></a>END;;;NEW
- one;- [ ] two;  more;1. three~- ONE;- [ ] TWO MORE;1. THREE
# head;text;> quote;> - in it~# HEAD;TEXT;> QUOTE;> - IN IT
| a | `secret` |;|:--|---|;| c \| d | e |~| A | `secret` |;|:--|---|;| C \| D | E |
a | b;---|---;c | d;e | f~A | B;---|---;C | D;E | F
title;---;hard  ;next;;[l]: u1~TITLE;---;HARD  ;NEXT;;[l]: u1
EOF

# 2. / 3.
eq "2. a good run" 0 "$(tr_doc text)"
eq "2. ... the plan" "0 title -,1 ta 1,2 tb 2" "$(tr '\t' ' ' <"$T/out/plan" | paste -sd,)"
eq "2. ... the texts" "0.title=GUIDE 1.body=TEXT 1.title=SAVE {name}" "$(cd "$T/out" && for f in [0-9]*; do printf '%s=%s ' "$f" "$(cat "$f")"; done | sed 's/ $//')"
eq "3. the API refuses" "2 plan" "$(tr_doc REFUSE) $(ls "$T/out")"

# 4.
for unit in ' ' '|' ' |' '> ' '- ' '[a' $'a\n' ' \'; do
  eq "4. 200,000 characters of $(jq -nc --arg u "$unit" '$u') in 20 s" 0 "$(tr_doc "$(printf "%$((200000 / ${#unit}))s" '' | U="$unit" python3 -c 'import os, sys; sys.stdout.write(sys.stdin.read().replace(" ", os.environ["U"]) + "x")')")"
done

echo "lang-doc-translate: $fails failure(s)"
((fails == 0))
