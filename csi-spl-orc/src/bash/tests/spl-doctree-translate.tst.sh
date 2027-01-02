#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_doctree_translate (spec 202 row T1 part A, SPL-7156) over the
#          real do_spl_desk_doctree and do_spl_lang_review_gct, with a stub spool
#          as the hub (it keeps the documents and their revs) and a stub API on
#          127.0.0.1 (to fi: upper case; back: lower case; line ends folded).
#   1. a first run: code, links, {name}, anchors and the layout untouched, published
#   2. DRY_RUN=1: only reads, nothing sent
#   3. a failure on the way leaves a draft, exit 1, and a second run says so
#   4. what cannot get a first translation: exit 2, nothing written
#   5. a call that fails without a word is a failure: its exit code counts, not its text
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
eq() { [ "$2" = "$3" ] && pass "$1" || fail "$1: want '$2' got '$3' $(cat "$T/o")"; }
S=22222222-2222-4222-8222-222222222222 F=11111111-1111-4111-8111-111111111111 TOKEN="ya29.canary${RANDOM}x${RANDOM}${RANDOM}"
export HUB="$T/hub"; mkdir -p "$HUB" "$T/stub" "$T/state/dev/bin" "$T/state/dev/desk/t1/box-desk/"{spool/c-900,keys}
printf '{"project_id":"csi-spl-dev","client_email":"sa@csi-spl-dev.iam.gserviceaccount.com"}\n' >"$T/key.json"
printf '#!/bin/sh\necho "%s"\n' "$TOKEN" >"$T/stub/gcloud"
cat >"$T/state/dev/bin/spool" <<'EOF'
#!/usr/bin/env python3
import json, os, sys
hub, a = os.environ["HUB"], sys.argv[2:]
open(f"{hub}/calls", "a").write(" ".join(a)[:90].split("\n")[0] + "\n")
path = lambda d: f"{hub}/{d}.json"
def die(why): sys.exit("spool: " + why)
def load(d): return json.load(open(path(d))) if os.path.exists(path(d)) else die("404: no such document")
def save(d): json.dump(d, open(path(d["doc_id"]), "w"))
F, bad = "11111111-1111-4111-8111-111111111111", os.environ.get("REFUSE", "")
if bad and " ".join(a).startswith(bad.split("|")[0]): die(bad.split("|")[1])
d, out = load(a[1]), {}
if a[0] == "head": out = {k: v for k, v in d.items() if k != "items"}
elif a[0] == "read":
    if os.environ.get("EDIT") == a[1] and open(f"{hub}/calls").read().count(f"read {a[1]}") > 4: d["items"][1].update(body="new", rev=99)
    out = {"rev": d["rev"], "items": d["items"]}
elif a[0] == "translation-add":
    out = {"lang": a[2], "doc_id": F, "state": "draft", "made_by": a[3]}
    save({**d, "doc_id": F, "lang": a[2], "rev": 1, "root": "tr", "items": [{**i, "id": "t" + i["id"], "title": "", "body": "", "rev": 1,
          "attrs": {**i.get("attrs", {}), "translation_of": i["id"]}} for i in d["items"]]})
    save({**d, "translations": [out]})
elif a[0] == "rename": d.update(title=a[2].split("=", 1)[1], rev=d["rev"] + 1); save(d)
elif a[0] == "edit":
    i = next(i for i in d["items"] if i["id"] == a[2])
    i[a[4]] = open(a[6], newline="").read(); i["rev"] += 1; save(d)
elif a[0] == "translation-set":
    t, row = load(F), d["translations"][0]
    if a[3].startswith("check="): row["check"] = a[3].split(":", 1)[1]
    elif row.get("check") != f"{t['rev']}:{sum(i['rev'] for i in t['items'])}": die("409: check_stale (publish needs a check)")
    else: row["state"] = a[3][6:]
    save(d)
print(json.dumps(out))
EOF
cat >"$T/api.py" <<'EOF'
import html, json, os, re, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
log, port, token = sys.argv[1:]
class H(BaseHTTPRequestHandler):
    def do_POST(self):
        b = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        assert self.headers["Authorization"] == "Bearer " + token
        open(log, "a").write(json.dumps(b) + "\n")
        how, case = open(log + ".how").read(), str.upper if b["targetLanguageCode"] == "fi" else str.lower
        def tr(c):
            if how == "lose": c = re.sub("<span.*?</span>", "", c, count=1)
            return " ".join("".join(p if p[:5] == "<span" else html.escape(case(html.unescape(p)), quote=False) for p in re.split("(<span.*?</span>)", c)).split())
        self.send_response(403 if how == "403" else 200); self.end_headers()
        self.wfile.write(json.dumps({"error": {"status": "DENIED"}} if how == "403" else {"translations": [{"translatedText": tr(c)} for c in b["contents"]]}).encode())
    def log_message(self, *a): pass
s = HTTPServer(("127.0.0.1", 0), H)
open(port + ".tmp", "w").write(str(s.server_port)); os.rename(port + ".tmp", port); s.serve_forever()
EOF
chmod +x "$T/stub/gcloud" "$T/state/dev/bin/spool"; : >"$T/api.how"
python3 -I "$T/api.py" "$T/api" "$T/port" "$TOKEN" & SRV=$!
trap 'kill "$SRV" 2>/dev/null; rm -rf "${T:?}"' EXIT
wait_event 10 test -s "$T/port" || fail "the stub API started"
cat >"$T/body" <<'EOF'
Run `ls -l`, see [this](u1) & {name},
on two lines.

```sh
echo secret
```
<a id="x"></a>End.
- one
- two `b`

| a | `x` |
|---|---|
| c | d |
EOF
hub() {  # the source, English
  rm -f "${HUB:?}"/*; jq -n --arg s "$S" --rawfile b "$T/body" --arg l "$(printf 'word {n} %.0s' {1..900})" '{doc_id: $s, source_doc_id: $s, lang: "en",
    title: "It'\''s a guide", rev: 3, root: "r", translations: [], items: ([{id: "r", title: "", body: "Intro."}, {id: "a", outline: "1", title: "Save {name}", body: $b},
    {id: "b", outline: "2", title: "", body: ""}, {id: "c", outline: "3", title: "Long", body: $l, attrs: {src: "x = secret"}}] | map(.rev = 2))}' >"$HUB/$S.json"
}
# a call that starts with $MUTE exits 1 and says only $SAYS, never reaching the hub; STUB: more stubs
MUTED='eval "real_$(declare -f do_spl_desk_doctree)"; do_spl_desk_doctree() {
  [[ -z "${MUTE:-}" || "$DOCTREE_ARGS" != "$MUTE"* ]] || { printf "${SAYS:-}"; return 1; }; real_do_spl_desk_doctree; }; eval "${STUB:-}"'
run() {  # [VAR=value]... -> "<exit code> <the translation's state> <writes asked>"; output in $T/o
  local rc; : >"$HUB/calls"; : >"$T/api"
  SNIPPET="do_spl_desk_cnf() { SPL_HUB_URL=https://hub.invalid; }; $MUTED; do_spl_doctree_translate" in_orc \
    IN_ORC_RUN="spl-doctree-translate spl-lang-review-gct spl-desk-doctree spl-desk-up" GCP_SA_KEY_FILE="$T/key.json" TENANT_ID=t1 DESK_BOX=box-desk DESK_AGENT=c-900 \
    AGENT_ID=c-900 DOC="$S" DOC_LANG="fi" DRY_RUN=0 LANG_GCT_OUT_DIR="$T/out" LANG_GCT_ENDPOINT="http://127.0.0.1:$(cat "$T/port")" "$@" </dev/null >"$T/o" 2>&1
  rc=$?; echo "$rc $(jq -r '.translations[0].state // "none"' "$HUB/$S.json") $(grep -cvE '^(head|read) ' "$HUB/calls")"
}
# the random name of $T is taken out first, as plain text: it may hold one of the words. Only grep's 1, "not found", is a pass
quiet() {
  local o; o=$(cat "$T/o") || { fail "$1: no text, no token printed: the output cannot be read"; return; }
  grep -qiF -e guide -e intro -e save -e secret -e word -e "two l" -e Traceback -e "$TOKEN" <<<"${o//"$T"/}"
  [[ $? == 1 ]] && pass "$1: no text, no token printed" || fail "$1: no text, no token printed: $o"
}

# 1. the first run: the add, the title, 5 texts, the check, the publish
hub; eq "1. a first run is published" "0 published 9" "$(run)"; quiet "1"
eq "1. ... made by gct" "translation-add $S fi gct" "$(grep '^translation-add ' "$HUB/calls")"
eq "1. ... the titles" "IT'S A GUIDE|SAVE {name}" "$(jq -r '.title + "|" + .items[1].title' "$HUB/$F.json")"
sed -e 's/^Run/RUN/; s/see \[this/SEE [THIS/; s/End/END/; s/one$/ONE/; s/two /TWO /; s/| a/| A/; s/| c | d/| C | D/; s/,$/, ON TWO LINES./; /^on /d' "$T/body" >"$T/want"
jq -rj '.items[1].body' "$HUB/$F.json" >"$T/got"
eq "1. ... code, link, {name}, anchor, list and table as they were" "" "$(diff "$T/want" "$T/got")"
grep -qE 'secret|ls -l' "$T/api" && fail "1. ... no code is sent" || pass "1. ... no code is sent"
eq "1. ... a line per section" "tr -: done,ta 1: done,tb 2: empty, nothing to translate,tc 3: done" "$(sed -n 's/^TRANSLATE \(t[a-z]\) section /\1 /p' "$T/o" | paste -sd,)"
eq "1. ... a second run changes nothing" "2 published 0" "$(run)"
grep -q "has a translation in fi: document $F, published, made by gct" "$T/o" && pass "1. ... and says what is there" || fail "1. ... says: $(cat "$T/o")"

# 2. the dry run
hub; eq "2. DRY_RUN=1 writes and sends nothing" "0 none 0 0" "$(run DRY_RUN=1) $(wc -l <"$T/api")"; quiet "2"
grep -q '^TRANSLATE c section 3: title 4, body 8100 characters' "$T/o" && pass "2. ... the sizes" || fail "2. ... the sizes: $(cat "$T/o")"

# 3. a failure leaves a draft
while IFS='~' read -r what want how line var; do
  hub; printf %s "$how" >"$T/api.how"; eq "3. $what" "$want" "$(run ${var:+"$var"})"; quiet "3. $what"
  grep -q -- "$line" "$T/o" && ! grep -q '^OK doctree' "$T/o" && pass "3. ... says why, no OK" || fail "3. ... says why: $(cat "$T/o")"
  : >"$T/api.how"; eq "3. ... a second run changes nothing" "2 draft 0" "$(run)"
done <<EOF
a token lost: the check fails~1 draft 7~lose~LANG_GCT placeholder.section 1~
the API refuses~1 draft 1~403~TRANSLATE tc section 3: not done: the text was not~
a write is refused~1 draft 4~~TRANSLATE ta section 1: not done: .*422~REFUSE=edit $F ta --field title|422: refused
the source changes meanwhile~1 draft 8~~the source changed~EDIT=$S
the publish is refused~1 draft 9~~409: check_stale~REFUSE=translation-set $S fi state|409: check_stale
EOF

# 4. nothing to start from
while IFS='~' read -r what want line var; do
  hub; eq "4. $what" "2 none $want" "$(run "$var")"
  grep -q -- "$line" "$T/o" && [[ ! -e "$HUB/$F.json" && ! -s "$T/api" ]] && pass "4. ... says so, nothing made or sent" || fail "4. ... says so: $(cat "$T/o")"
done <<EOF
a language that is not on~1~400: locale_not_on~REFUSE=translation-add|400: locale_not_on (Tenant settings)
the source's own language~0~is written in en~DOC_LANG=en
the shell's LANG for a code~0~two-letter~DOC_LANG=en_US.UTF-8
an unknown document~0~404~DOC=$F
no access~0~403~REFUSE=head|403: forbidden
no SA key~0~never the owner account~GCP_SA_KEY_FILE=$T/none
another agent's seat~0~is not you~AGENT_ID=c-901
EOF
hub; run >/dev/null; eq "4. a translation's id" "2 published 0" "$(run DOC="$F" DOC_LANG=sv)"
grep -q "is a translation, of document $S" "$T/o" && pass "4. ... names its source" || fail "4. ... names its source: $(cat "$T/o")"

# 5. a call that fails without a word: <what>~<want>~<the sections>~<line>~<MUTE>~<SAYS>~<STUB>
no="not done: the call failed with exit code 1 and gave no reason" all="tr -: done,ta 1: done,tb 2: empty, nothing to translate,tc 3: done"
while IFS='~' read -r what want sections line mute says stub; do
  hub; eq "5. $what" "$want" "$(run MUTE="$mute" SAYS="$says" STUB="$stub")"; quiet "5. $what"
  eq "5. ... the sections" "$sections" "$(sed -n 's/^TRANSLATE \(t[a-z]*\) section /\1 /p' "$T/o" | paste -sd,)"
  grep -q -- "$line" "$T/o" && ! grep -q '^OK doctree' "$T/o" && pass "5. ... says why, no OK" || fail "5. ... says why: $(cat "$T/o")"
  grep -q 'state=published' "$HUB/calls" && fail "5. ... no publish is asked" || pass "5. ... no publish is asked"
done <<EOF
the title~1 draft 1~title -: $no,tr -: $no,ta 1: $no,tb 2: $no,tc 3: $no~stays a draft~rename~~
a body~1 draft 4~title -: done,tr -: done,ta 1: $no,tb 2: $no,tc 3: $no~stays a draft~edit $F ta --field body~~
the last section, an empty last line~1 draft 6~title -: done,tr -: done,ta 1: done,tb 2: empty, nothing to translate,tc 3: $no~stays a draft~edit $F tc --field body~the guide\n\n~
a reason only on stdout~1 draft 1~title -: ${no%%the call*}409: busy,tr -: ${no%%the call*}409: busy,ta 1: ${no%%the call*}409: busy,tb 2: ${no%%the call*}409: busy,tc 3: ${no%%the call*}409: busy~stays a draft~rename~409: busy\n~
the title cannot be read~1 draft 1~title -: not done: its text could not be read,tr -: not done: its text could not be read,ta 1: not done: its text could not be read,tb 2: not done: its text could not be read,tc 3: not done: its text could not be read~stays a draft~~~jq() { [[ "\$*" != *@sh* ]] && command jq "\$@"; }
an empty plan~1 draft 1~~no list of sections was made~~~python3() { [[ "\$*" != *--translate* ]] || { : >"\$tmp/plan"; return 0; }; command python3 "\$@"; }
the language check~1 draft 7~title -: done,$all~the language check did not pass (exit code 1)~~~do_spl_lang_review_gct() { return 1; }
two reads that cannot be compared~1 draft 8~title -: done,$all~could not be compared~~~jq() { [[ "\$*" != *"{title, rev, items}"* ]] && command jq "\$@"; }
the publish~1 draft 8~title -: done,$all~not published: the call failed with exit code 1~translation-set $S fi state~~
the add~2 none 0~~no translation was made: the call failed with exit code 1~translation-add~~
the first read~2 none 0~~cannot read document $S: the call failed with exit code 1~head~~
EOF
hub; eq "5. a dry run whose answer is no document" "2 none 0" "$(run DRY_RUN=1 STUB='jq() { [[ "$*" != *characters* ]] && command jq "$@"; }')"

echo "spl-doctree-translate: $fails failure(s)"
((fails == 0))
