#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the fidelity half of doctree-export-md.tst.sh (split SPL-9086,
#          so no file costs over ~120 s): the same fake hub and compiled
#          spool, copied from that file's preamble, and its cases 17..19
#          and 21..24 under their old numbers (1..16 and 20 stay there).
#  17. SPL-1612: the compiled export opens with the preamble (the root's
#      body); a preamble with a second '# ' line and a fenced '## ' line
#      round-trips byte-stable; an older spool's export (no preamble) still
#      composes the same page
#  18. SPL-1900 (Qto gaps G1 + G2), on the shared fixture
#      csi-spl-api/.../cmd/spool/testdata/doctree-export-fidelity.json: split
#      stores what the fixture's items hold ('1.' -> --dotted, the spacing
#      -> --tight / --tight-end, bodies as written); compose of the fixture's
#      export is the fixture's md; the page round-trips with only its
#      generated-from line changed (the doc id)
#  19. SPL-1909 (Qto gap G7): a page with a preamble and no section imports
#      as the root body only, no heading add, and round-trips
#  21. SPL-2024 (Qto gaps G3, G4, G5): standard md imports as written. A
#      section 0, a gap, a restart and a '## 3.1' at the top level keep the
#      author's number (--outline n, attrs.outline_author; the fake hub reads
#      it back as the store does) and round-trip; a page with no '# ' title
#      line, or several, takes its file name as the doc title, the root gets
#      attrs.no_title (attrs.h1_sections for '# ' sections) and the export
#      writes no title line. Red on the old split: "would become", "no '# '
#      title line"
#  22. SPL-2201 (Qto gap G6, spec 137 unified-fs.md section 7): a page's
#      pictures '![..](<page>.assets/NN-name.ext)' upload once each after
#      the sections (asset-put, the bytes as they are); a picture in a code
#      span or a fence and a URL picture are text; the page round-trips with
#      only its generated-from line changed, and the export writes each
#      picture back to its path byte for byte, then leaves it untouched. A
#      link off the layout, to another page's folder, or to a missing file is
#      refused before any spool call, the FATAL naming it. Red on the old
#      split/import: no asset-put call, nothing written back
#  23. CSI-152: an imported wiki page (its root's
#      attrs.wiki.wiki_all_heading_levels) exports with those levels as its
#      heading marks, the k-th heading outside fences the k-th level; a
#      heading past the list, a doc without the list and a list with a level
#      outside 1..6 export as before. Red on the old compose: one level down
#  24. SPL-7774: a wiki macro the import keeps on the root
#      (attrs.wiki.wiki_macros, {"at": k, "storage": "<ac:structured-macro
#      ...>"}, k = the headings before it) is written back as its one storage
#      line, at the end of section k (0 = after the preamble), so the wiki
#      writer turns it back into the macro: a page that holds only a children
#      macro exports that line, not an empty body. A k past the last section
#      lands at the end; a line the export already has is not doubled; an
#      entry that is not one single-line ac:structured-macro, or has no
#      whole k >= 0, is skipped. Red on the old compose: the line is missing
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

# The repo is a scratch copy under /tmp: DOCTREE_IN may lie only in the
# worktree, /tmp or dispatch/, and the import writes the md file and the map.
R=$(mktemp -d /tmp/doctree-export-md.XXXXXX) || { echo "FAIL: no repo dir under /tmp"; exit 1; }
trap 'rm -rf "$T" "$R"' EXIT
mkdir -p "$R/csi-spl-doc/doc/md"

export GOFLAGS=-mod=mod GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local
# shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
source "$APP_ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
spl_export_go_path || { echo "FAIL: no go toolchain: the export is tested with the compiled spool"; exit 1; }
SPOOL_GO="$T/spool-go"
(cd "$APP_ROOT/csi-spl-api/src/go/spool-hub-api" && go build -o "$SPOOL_GO" ./cmd/spool) ||
  { echo "FAIL: spool build"; exit 1; }

D="$T/state/dev/desk/t1/box-desk"
mkdir -p "$D/spool/a-177" "$D/keys" "$T/state/dev/bin"
cat >"$T/state/dev/bin/spool" <<'EOF_STUB'
#!/usr/bin/env python3
import json, os, shlex, subprocess, sys
st = os.environ["DT_STATE"]
db = json.load(open(st)) if os.path.exists(st) else {"items": []}
open(os.environ["CALLS"], "a").write(shlex.join(sys.argv[1:]) + "\n")
open(os.environ["CALLS"] + ".fs", "a").write(os.environ.get("SPOOL_DOCTREE_FS", "") + "\n")
a = sys.argv[2:]
def flag(n):
    return a[a.index(n) + 1] if n in a else ""
def own(it, derived):
    # the store's authorOutline (SPL-2024): attrs.outline_author on a numbered item
    n = it["attrs"].get("outline_author")
    return n if derived and isinstance(n, str) and n else derived
def outline():
    # the hub's (store outlineOf): an item with attrs.numbered false, and every
    # item under one, has no outline and is not counted among its siblings
    c, num, out = [], [True], []
    for it in db["items"]:
        d = it["depth"]
        c, num = c[:d], num[:d]
        while len(c) < d: c.append(0)
        on = num[-1] and it["attrs"].get("numbered") is not False
        if on: c[-1] += 1
        num.append(on)
        out.append(dict(it, parent="r00t", outline=own(it, ".".join(map(str, c)) if on else "")))
    return out
def root():
    return {"id": "r00t", "parent": "", "depth": 0, "body": db["root_body"], "attrs": db["root_attrs"]}
v = a[0]
if v == "add" and os.environ.get("DT_FAIL_AT") == str(len(db["items"]) + 1):
    sys.exit("422: refused (planted failure)")
if v == "create":
    db = {"id": "d0c", "title": flag("--title"), "root_body": "", "root_attrs": {}, "items": []}
    print(json.dumps({"id": "d0c", "root": "r00t", "rev": 1}))
elif v == "edit":
    f = flag("--field")
    body = open(flag("--file")).read() if "--file" in a else json.loads(flag("--value")) if "--json" in a else flag("--value")
    if f.startswith("attrs."):
        (db["root_attrs"] if a[2] == "r00t" else [it for it in db["items"] if it["id"] == a[2]][0]["attrs"])[f[6:]] = body
    elif a[2] == "r00t": db["root_body"] = body
    else: [it.update({f: body}) for it in db["items"] if it["id"] == a[2]]
elif v == "add":
    body = open(flag("--file")).read() if "--file" in a else ""
    attrs = {"numbered": False} if "--unnumbered" in a else {}
    # SPL-1900: the author's heading form and spacing, as the hub stores them
    for f, k in (("--dotted", "outline_dot"), ("--tight", "tight"), ("--tight-end", "tight_end")):
        if f in a: attrs[k] = True
    if "--outline" in a: attrs["outline_author"] = flag("--outline")
    db["items"].append({"id": "i%d" % len(db["items"]), "depth": int(flag("--level")), "title": flag("--title"), "body": body, "attrs": attrs})
elif v == "delete":
    db = {"items": [], "deleted": a[1]}
elif v == "head":
    print(json.dumps({"id": a[1], "title": db["title"], "root": "r00t"}))
elif v == "read":
    print(json.dumps({"items": [root()] + outline()}))
elif v == "asset-put":
    # SPL-2201: the hub keeps the bytes and maps the path in the root's attrs.assets
    import base64, hashlib
    b = open(flag("--file"), "rb").read()
    db.setdefault("assets", {})[a[2]] = base64.b64encode(b).decode()
    db["root_attrs"].setdefault("assets", {})[a[2]] = hashlib.sha256(b).hexdigest()
    print(json.dumps({"path": a[2], "sha256": hashlib.sha256(b).hexdigest(), "bytes": len(b)}))
elif v == "asset-get":
    import base64, hashlib
    if a[2] not in db.get("assets", {}): sys.exit("404: no such picture in this document")
    b = base64.b64decode(db["assets"][a[2]])
    print(json.dumps({"path": a[2], "sha256": hashlib.sha256(b).hexdigest(), "bytes": len(b), "base64": db["assets"][a[2]]}))
elif v == "export":
    rd = st + ".read.json"
    json.dump({"items": [root()] + outline()}, open(rd, "w"))
    open(os.environ["CALLS"] + ".go", "a").write("go doctree export " + a[1] + "\n")
    sys.exit(subprocess.run([os.environ["SPOOL_GO"], "doctree", "export", a[1], "--from", rd]).returncode)
json.dump(db, open(st, "w"))
EOF_STUB
chmod +x "$T/state/dev/bin/spool"
PAGE="csi-spl-doc/doc/md/runbook-x.md"
cat >"$R/$PAGE" <<'EOF_MD'
# Runbook: the x seat

Who holds it, and the conventions:

- `ORC` = the desk checkout.

## 1. The job

Keep the fleet moving.

## 2. The commands

### 2.1 Read

`spool recv`, then act.

### 2.2 Write

| verb | when |
|---|---|
| send | always |

## 3. Traps

None yet.
EOF_MD
cp "$R/$PAGE" "$T/page.orig"

# run <action> [VAR=value]... - stub calls in $T/calls, output in $T/o, rc in $rc
run() {
  local act="$1"; shift
  : >"$T/calls"
  : >"$T/calls.go"
  : >"$T/calls.fs"
  SNIPPET='do_spl_desk_cnf() { SPL_HUB_URL=https://hub.invalid; }
'"$act" in_orc APP_PATH="$R" TENANT_ID=t1 DESK_BOX=box-desk DESK_AGENT=a-177 AGENT_ID=a-177 \
    CALLS="$T/calls" DT_STATE="$T/dt.json" SPOOL_GO="$SPOOL_GO" "$@" >"$T/o" 2>&1
  rc=$?
}
calls() { sed 's/^doctree //' "$T/calls"; }
# noanchor <file>: the md without compose's section anchor lines (spec 138 G4)
noanchor() { grep -vE '^<a id="ws-doc-[^"]+"></a>$' "$1"; }
GEN='> Generated from qto doc `d0c`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.'

# roundtrip <label> <page rel> <want diff> [VAR=value]... - import the page
# (its own map and doc state), then diff it against the copy taken before
roundtrip() {
  local label="$1" page="$2" want="$3" n="$4"; shift 4
  cp "$R/$page" "$T/rt.orig"
  run do_spl_doctree_import_md MD_PATH="$page" DRY_RUN=0 QTO_MAP="$T/map.$n" DT_STATE="$T/dt.$n.json" "$@"
  local d
  d="$(diff "$T/rt.orig" <(noanchor "$R/$page") | grep '^[<>]' | sed 's/ *$//')"
  if [[ $rc -eq 0 && "$d" == "$want" ]]; then
    pass "$label"
  else
    fail "$label (rc=$rc): $(cat "$T/o") / diff: $d"
  fi
}

# --- 17. SPL-1612: the preamble comes from the export itself ---------------------------------------
# the compiled spool's export opens with the root's body; compose keeps it as
# it is (a second '# ' line and a fenced '## ' line stay preamble text, never
# a section), and an older spool's export (no preamble) still gets it once
P="csi-spl-doc/doc/md/preamble.md"
cat >"$R/$P" <<'EOF_MD'
# Preamble page

Read this first.

# Not a section

```text
## not a heading
```

## 1 The job

Keep moving.
EOF_MD
roundtrip "SPL-1612: a preamble with a '# ' line and a fence round-trips byte-stable" "$P" "> $GEN
>" 17
"$SPOOL_GO" doctree export d0c --from "$T/dt.17.json.read.json" >"$T/go17.md" 2>&1
[[ "$(head -1 "$T/go17.md")" == "Read this first." ]] && grep -qx '# 1 The job' "$T/go17.md" &&
  pass "SPL-1612: the spool export itself opens with the preamble" || fail "go export: $(cat "$T/go17.md")"
printf '%s\n' "$(sed -n '/^# 1 The job$/,$p' "$T/go17.md")" >"$T/old17.md"
python3 "$PROJ_ROOT/src/bash/run/spl-doctree-md.py" compose <(echo '{"title":"Preamble page"}') \
  "$T/dt.17.json.read.json" "$T/old17.md" d0c t1 >"$T/old17.out" 2>&1
[[ "$(grep -c '^Read this first\.$' "$T/old17.out")" == 1 ]] && cmp -s "$T/old17.out" "$R/$P" &&
  pass "SPL-1612: an older spool's export (no preamble) composes the same page" ||
  fail "older spool compose: $(diff "$R/$P" "$T/old17.out")"

# --- 18. SPL-1900: the author's heading dot and spacing come back ---------------------------------
FX="$APP_ROOT/csi-spl-api/src/go/spool-hub-api/cmd/spool/testdata/doctree-export-fidelity.json"
P="csi-spl-doc/doc/md/fidelity.md"
python3 -c 'import json,sys; sys.stdout.write(json.load(open(sys.argv[1]))["md"].replace("; edit it there. This file", "; edit it there. Workspace `t1`. This file", 1))' "$FX" >"$R/$P"
python3 "$PROJ_ROOT/src/bash/run/spl-doctree-md.py" split "$R/$P" "$T/split18" >"$T/plan18" 2>&1
if python3 - "$FX" "$T/plan18" "$T/split18" <<'EOF_PY'
import json, sys
fx = json.load(open(sys.argv[1]))
want = []
for it in fx["items"][1:]:
    a = it["attrs"]
    num = "-" if a.get("numbered") is False else it["outline"] + ("." if a.get("outline_dot") else "")
    gaps = ",".join(k for k in ("tight", "tight_end") if a.get(k))
    want.append((num, it["title"], it["body"], gaps))
got = []
for line in open(sys.argv[2]).read().splitlines():
    lvl, num, title, body, gaps, own = line.split("\t")
    got.append((num, title, open(body).read() if body else "", gaps + own))
pre = open(sys.argv[3] + "/preamble.md").read()
sys.exit(0 if got == want and pre == fx["items"][0]["body"] else f"split:\n got {got} {pre!r}\nwant {want}")
EOF_PY
then pass "SPL-1900: split stores the fixture's items: '1.' dotted, bodies as written, the tight edges"
else fail "SPL-1900 split: $(cat "$T/plan18")"
fi
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); json.dump({"title": d["title"]}, open(sys.argv[2], "w")); json.dump({"items": d["items"]}, open(sys.argv[3], "w")); open(sys.argv[4], "w").write(d["export"].rstrip("\n") + "\n")' \
  "$FX" "$T/head18.json" "$T/read18.json" "$T/export18.md"
python3 "$PROJ_ROOT/src/bash/run/spl-doctree-md.py" compose "$T/head18.json" "$T/read18.json" "$T/export18.md" d1 t1 >"$T/out18.md" 2>&1
cmp -s <(noanchor "$T/out18.md") "$R/$P" && pass "SPL-1900: compose of the fixture's export is the fixture's md, byte for byte" ||
  fail "SPL-1900 compose: $(diff "$R/$P" <(noanchor "$T/out18.md"))"
roundtrip "SPL-1900: the fixture page round-trips, only the generated-from line's doc id changes" "$P" "< ${GEN/d0c/d1}
> $GEN" 18
grep -q "add d0c --kind heading --level 1 --dotted --title 'The job'" "$T/calls" &&
  grep -q "add d0c --kind heading --level 2 --title Read" "$T/calls" &&
  grep -q "add d0c --kind heading --level 1 --unnumbered --tight --tight-end --title Overview" "$T/calls" &&
  pass "SPL-1900: the import adds '1.' --dotted, text right under / above a heading --tight / --tight-end" ||
  fail "SPL-1900 add flags: $(cat "$T/calls")"

# --- 19. SPL-1909: a page with a preamble and no section -------------------------------------------
# the split's plan is empty: the import writes the root body only, no heading
P="csi-spl-doc/doc/md/preamble-only.md"
cat >"$R/$P" <<'EOF_MD'
# Preamble only

Just text, no section.
EOF_MD
roundtrip "SPL-1909: a preamble-only page imports as the root body and round-trips" "$P" "> $GEN
>" 19
grep -q -- '--field body' "$T/calls" && ! grep -q '^doctree add ' "$T/calls" &&
  pass "SPL-1909: the root body is written, no heading is added" || fail "SPL-1909 calls: $(cat "$T/calls")"

# --- 21. SPL-2024: author numbers and pages with no title line --------------------------------------
P="csi-spl-doc/doc/md/zero.md"
cat >"$R/$P" <<'EOF_MD'
# Zero first

## 0. The order, verbatim

Quoted.

## 1. The job

### 1.1 Read

Text.

## 3.1 Peer mesh

A gap, at the top level.

## 4. Picks

### 1. First

A restart.

### 2. Second

Text.
EOF_MD
roundtrip "SPL-2024: a page with a section 0, a gap and a restart round-trips, its numbers as written" "$P" "> $GEN
>" 21
grep -q "add d0c --kind heading --level 1 --dotted --outline 0 --title 'The order, verbatim'" "$T/calls" &&
  grep -q "add d0c --kind heading --level 1 --dotted --outline 1 --title 'The job'" "$T/calls" &&
  grep -q "add d0c --kind heading --level 1 --outline 3.1 --title 'Peer mesh'" "$T/calls" &&
  grep -q "add d0c --kind heading --level 2 --dotted --outline 1 --title First" "$T/calls" &&
  pass "SPL-2024: a number the doc would not derive is added with --outline, as written" ||
  fail "SPL-2024 add flags: $(cat "$T/calls")"
P="csi-spl-doc/doc/md/SPL-1-result.md"
cat >"$R/$P" <<'EOF_MD'
## Result: no title line

**Fixed**: a page that opens on a section.

### Proof

Ran.
EOF_MD
roundtrip "SPL-2024: a page that opens on '##' (no title line) round-trips with no title line" "$P" "> $GEN
>" 22
grep -q "create --title SPL-1-result" "$T/calls" && grep -q -- "--field attrs.no_title --value true --json" "$T/calls" &&
  ! grep -q "h1_sections" "$T/calls" && grep -q "add d0c --kind heading --level 1 --unnumbered --title 'Result: no title line'" "$T/calls" &&
  pass "SPL-2024: no title line: the file name is the doc title, the root gets attrs.no_title" ||
  fail "SPL-2024 no-title calls: $(cat "$T/calls")"
P="csi-spl-doc/doc/md/moved.md"
printf 'This page has moved, see [the guide](guide.md).\n' >"$R/$P"
roundtrip "SPL-2024: a page with no heading at all imports as the root body, no title line" "$P" "> $GEN
>" 23
P="csi-spl-doc/doc/md/h1-sections.md"
cat >"$R/$P" <<'EOF_MD'
Exported once from elsewhere; a line before the first section.

# 1 About this guide

## 1.1 What you hold

Keys.

# 2 The disaster path

## 2.1 What survives

The repo.
EOF_MD
roundtrip "SPL-2024: a page of several '# ' sections round-trips, its '#' headings kept" "$P" "> $GEN
>" 24
grep -q "create --title h1-sections" "$T/calls" && grep -q -- "--field attrs.h1_sections --value true --json" "$T/calls" &&
  grep -q "add d0c --kind heading --level 1 --title 'About this guide'" "$T/calls" &&
  grep -q "add d0c --kind heading --level 2 --title 'What you hold'" "$T/calls" &&
  pass "SPL-2024: '# ' sections are level 1, the root gets attrs.no_title and attrs.h1_sections" ||
  fail "SPL-2024 h1 calls: $(cat "$T/calls")"

# --- 22. SPL-2201: a page's pictures, <page>.assets/NN-name.ext ---------------------------------
P="csi-spl-doc/doc/md/pics.md"
mkdir -p "$R/csi-spl-doc/doc/md/pics.assets"
printf '\x89PNG\r\n\x1a\n\x00\x01\xff\xfe binary \x00' >"$R/csi-spl-doc/doc/md/pics.assets/01-flow-map.png"
printf 'RIFF\x10\x00\x00\x00WEBPVP8 \x00\xff' >"$R/csi-spl-doc/doc/md/pics.assets/02-arch.webp"
cp "$R/csi-spl-doc/doc/md/pics.assets/01-flow-map.png" "$T/pic1.orig"
cp "$R/csi-spl-doc/doc/md/pics.assets/02-arch.webp" "$T/pic2.orig"
cat >"$R/$P" <<'EOF_MD'
# Pictures

The flow, before the sections:

![Flow map](pics.assets/01-flow-map.png)

## 1. The parts

![The architecture](pics.assets/02-arch.webp "the boxes")

The flow again: ![Flow map](pics.assets/01-flow-map.png).

## 2. Not pictures of this page

- A rule about posts: `![alt](url)` becomes a link.
- A web picture: ![logo](https://example.com/logo.png).

```md
![in a fence](../img/never.png)
```
EOF_MD
roundtrip "SPL-2201: a page with pictures round-trips, its links as written" "$P" "> $GEN
>" 25
[[ "$(grep -c '^asset-put ' <(calls))" == 2 ]] &&
  grep -q "^asset-put d0c pics.assets/01-flow-map.png --file $R/csi-spl-doc/doc/md/pics.assets/01-flow-map.png\$" <(calls) &&
  grep -q "^asset-put d0c pics.assets/02-arch.webp --file $R/csi-spl-doc/doc/md/pics.assets/02-arch.webp\$" <(calls) &&
  awk '/^asset-put / && !a { a = NR } /^add / { l = NR } END { exit !(a > l) }' <(calls) &&
  pass "SPL-2201: each picture uploads once, after the sections; code span, fence and URL are text" ||
  fail "SPL-2201 import calls: $(cat "$T/calls")"
rm -f "$R/csi-spl-doc/doc/md/pics.assets/"*
run do_spl_doctree_export_md QTO_MAP="$T/map.25" DT_STATE="$T/dt.25.json"
cmp -s "$T/pic1.orig" "$R/csi-spl-doc/doc/md/pics.assets/01-flow-map.png" &&
  cmp -s "$T/pic2.orig" "$R/csi-spl-doc/doc/md/pics.assets/02-arch.webp" &&
  grep -q 'pics.assets/01-flow-map.png written' "$T/o" && [[ $rc -eq 0 ]] &&
  pass "SPL-2201: the export writes each picture back to its path, byte for byte" ||
  fail "SPL-2201 export (rc=$rc): $(cat "$T/o")"
touch -d '2001-01-01' "$R/csi-spl-doc/doc/md/pics.assets/01-flow-map.png"
run do_spl_doctree_export_md QTO_MAP="$T/map.25" DT_STATE="$T/dt.25.json"
[[ $rc -eq 0 && "$(stat -c %Y "$R/csi-spl-doc/doc/md/pics.assets/01-flow-map.png")" == "$(date -d 2001-01-01 +%s)" ]] &&
  grep -q 'pics.assets/01-flow-map.png unchanged' "$T/o" &&
  pass "SPL-2201: an unchanged picture is not rewritten (mtime kept)" ||
  fail "SPL-2201 export twice (rc=$rc): $(cat "$T/o")"
for bad in '../img/a.png|is not bad.assets/NN-name.ext' 'other.assets/01-a.png|is not bad.assets/NN-name.ext' \
  'bad.assets/Flow.png|is not bad.assets/NN-name.ext' 'bad.assets/01-missing.png|does not exist next to the page'; do
  P="csi-spl-doc/doc/md/bad.md"
  printf '# Bad\n\n## 1. Pic\n\n![x](%s)\n' "${bad%%|*}" >"$R/$P"
  run do_spl_doctree_import_md MD_PATH="$P" DRY_RUN=0 QTO_MAP="$T/map.26" DT_STATE="$T/dt.26.json"
  [[ $rc -ne 0 && ! -s "$T/calls" ]] && grep -qF "${bad%%|*} ${bad#*|}" "$T/o" &&
    pass "SPL-2201: import refuses the picture '${bad%%|*}', no spool call" ||
    fail "SPL-2201 refuse '${bad%%|*}' (rc=$rc): $(cat "$T/o") / calls: $(cat "$T/calls")"
done

# --- 23. CSI-152: an imported wiki page gets its wiki heading levels back --------------------------
# a root with attrs.wiki.wiki_all_heading_levels: the k-th heading outside
# fences takes the k-th level; a heading past the list (a section the import
# added) and a doc without the list export as before (one level down)
cat >"$T/export23.md" <<'EOF_MD'
Before the sections.

# Alpha

Text.

```md
# not a heading
```

## Beta

### Gamma

#### Delta

# Added later
EOF_MD
printf '{"title":"Wiki page"}' >"$T/head23.json"
for c in levels:'{"wiki":{"wiki_all_heading_levels":[1,3,5,2]}}' none:'{}' bad:'{"wiki":{"wiki_all_heading_levels":[2,7]}}'; do
  python3 -c 'import json,sys; json.dump({"items": [{"id": "r", "attrs": json.loads(sys.argv[2])}] + [{"id": i, "parent": "r", "title": t, "attrs": {"numbered": False}} for i, t in (("a", "Alpha"), ("b", "Beta"), ("g", "Gamma"), ("d", "Delta"), ("l", "Added later"))]}, open(sys.argv[1], "w"))' \
    "$T/read23.${c%%:*}.json" "${c#*:}"
  python3 "$PROJ_ROOT/src/bash/run/spl-doctree-md.py" compose "$T/head23.json" "$T/read23.${c%%:*}.json" "$T/export23.md" d1 t1 >"$T/out23.${c%%:*}.md" 2>&1
done
grep -E '^#{1,6} ' "$T/out23.levels.md" >"$T/heads23.levels"
printf '%s\n' '# Wiki page' '# Alpha' '# not a heading' '### Beta' '##### Gamma' '## Delta' '## Added later' >"$T/want23.levels"
cmp -s "$T/heads23.levels" "$T/want23.levels" && grep -qx '<a id="ws-doc-g"></a>' "$T/out23.levels.md" &&
  pass "CSI-152: the stored wiki levels [1,3,5,2] are the heading marks; a fenced '#' and a heading past the list keep today's form" ||
  fail "CSI-152 levels: $(diff "$T/want23.levels" "$T/heads23.levels")"
grep -E '^#{1,6} ' "$T/out23.none.md" >"$T/heads23.none"
printf '%s\n' '# Wiki page' '## Alpha' '# not a heading' '### Beta' '#### Gamma' '##### Delta' '## Added later' >"$T/want23.none"
cmp -s "$T/heads23.none" "$T/want23.none" && cmp -s "$T/out23.none.md" "$T/out23.bad.md" &&
  pass "CSI-152: a doc without the levels, or with a level outside 1..6, exports as before (one level down)" ||
  fail "CSI-152 no levels: $(diff "$T/want23.none" "$T/heads23.none"; diff "$T/out23.none.md" "$T/out23.bad.md")"

# --- 24. SPL-7774: a kept wiki macro is written back as its storage line ----------------------------
# a root with attrs.wiki.wiki_macros: each entry's storage line lands at the
# end of section "at" (0 = after the preamble), so the wiki writer turns it
# back into the macro
M24='<ac:structured-macro ac:name="children" ac:schema-version="2"><ac:parameter ac:name="all">true</ac:parameter></ac:structured-macro>'
P24='<ac:structured-macro ac:name="pagetree" ac:schema-version="1"/>'
read24() { # <file> <attrs json>: a root with those attrs over the sections of export23.md
  python3 -c 'import json,sys; json.dump({"items": [{"id": "r", "attrs": json.loads(sys.argv[2])}] + [{"id": i, "parent": "r", "title": t, "attrs": {"numbered": False}} for i, t in (("a", "Alpha"), ("b", "Beta"), ("g", "Gamma"), ("d", "Delta"), ("l", "Added later"))]}, open(sys.argv[1], "w"))' "$1" "$2"
}
macros24() { # <at> <storage> [<at> <storage> ...]: the root attrs holding those macros
  python3 -c 'import json,sys; a = sys.argv[1:]; print(json.dumps({"wiki": {"wiki_macros": [{"at": int(a[i]), "storage": a[i + 1]} for i in range(0, len(a), 2)]}}))' "$@"
}
compose24() { # <read> <export> <out>
  python3 "$PROJ_ROOT/src/bash/run/spl-doctree-md.py" compose "$T/head23.json" "$1" "$2" d1 t1 >"$3" 2>&1
}
# a macro-only page: no section, an empty export
: >"$T/export24.only.md"
python3 -c 'import json,sys; json.dump({"items": [{"id": "r", "attrs": json.loads(sys.argv[2])}]}, open(sys.argv[1], "w"))' \
  "$T/read24.only.json" "$(macros24 0 "$M24")"
compose24 "$T/read24.only.json" "$T/export24.only.md" "$T/out24.only.md"
printf '%s\n' '# Wiki page' '' '> Generated from qto doc `d1`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.' '' "$M24" >"$T/want24.only.md"
cmp -s "$T/out24.only.md" "$T/want24.only.md" &&
  pass "SPL-7774: a page that holds only a children macro exports its storage line, not an empty body" ||
  fail "SPL-7774 macro-only: $(diff "$T/want24.only.md" "$T/out24.only.md")"
# placement: at 0 after the preamble, at 2 before the third heading's anchor, at 9 at the end
read24 "$T/read24.at.json" "$(macros24 0 "$M24" 2 "$P24" 9 "$M24")"
compose24 "$T/read24.at.json" "$T/export23.md" "$T/out24.at.md"
ln24() { grep -nxF -e "$1" "$T/out24.at.md" | cut -d: -f1 | tr '\n' ' '; }
read -r m0 m9 _ <<<"$(ln24 "$M24")"
p2=$(ln24 "$P24") pre=$(ln24 'Before the sections.') beta=$(ln24 '### Beta') anchor=$(ln24 '<a id="ws-doc-g"></a>') ad=$(ln24 '## Added later')
[[ -n "${m9:-}" && -n "$p2" ]] && (( pre < m0 && m0 < beta && beta < p2 && p2 < anchor && ad < m9 )) &&
  [[ "$(sed -n "$((p2 + 1))p" "$T/out24.at.md")" == "" ]] &&
  pass "SPL-7774: a macro lands at the end of its section (0 = after the preamble, past the last = at the end)" ||
  fail "SPL-7774 placement: $(cat "$T/out24.at.md")"
# a line the export already has is not doubled
printf 'Before the sections.\n\n%s\n\n# Alpha\n\nText.\n' "$M24" >"$T/export24.dup.md"
read24 "$T/read24.dup.json" "$(macros24 0 "$M24")"
compose24 "$T/read24.dup.json" "$T/export24.dup.md" "$T/out24.dup.md"
[[ "$(grep -cxF "$M24" "$T/out24.dup.md")" == 1 ]] &&
  pass "SPL-7774: a macro line the export already holds is not written twice" ||
  fail "SPL-7774 dup: $(cat "$T/out24.dup.md")"
# a bad entry is skipped: the page exports as with no macro
read24 "$T/read24.bad.json" '{"wiki": {"wiki_macros": [{"at": 0, "storage": "<script>x</script>"}, {"at": -1, "storage": "<ac:structured-macro ac:name=\"toc\"/>"}, {"at": "1", "storage": "<ac:structured-macro ac:name=\"toc\"/>"}, {"at": 1, "storage": "<ac:structured-macro ac:name=\"toc\">\n</ac:structured-macro>"}, {"at": true, "storage": "<ac:structured-macro ac:name=\"toc\"/>"}, {"at": 1, "storage": "<ac:structured-macro ac:name=\"toc\"/><p>x</p>"}, "x"]}}'
compose24 "$T/read24.bad.json" "$T/export23.md" "$T/out24.bad.md"
cmp -s "$T/out24.bad.md" "$T/out23.none.md" &&
  pass "SPL-7774: an entry that is not one single-line ac:structured-macro at a whole k >= 0 is skipped" ||
  fail "SPL-7774 bad entries: $(diff "$T/out23.none.md" "$T/out24.bad.md")"

[[ $fails -eq 0 ]] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
