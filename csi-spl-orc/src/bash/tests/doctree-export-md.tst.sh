#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: an md page moves into a qto doc (do_spl_doctree_import_md) and the
#          qto doc is written back to its md file (do_spl_doctree_export_md),
#          SPL-1607, spec 137 (SPL-1745). The desk's spool binary is a
#          stateful fake of the hub side of `spool doctree` (create / edit /
#          add / delete / head / read, the outline derived as the hub derives
#          it); its `export` runs the COMPILED spool (`doctree export --from`
#          the fake's read answer), so the Markdown is the Go exporter's,
#          not a copy of it (spec 137 T032).
#   1. both actions exist (red before they landed)
#   2. import DRY_RUN=1 (the default) makes no spool call
#   3. import refuses: a path that is not a repo-relative .md; no spool call
#   4. import: one create, the preamble on the hidden root, one heading per
#      section at its level; the map row; the md file now says
#      "generated from qto doc <id>; edit it there"
#   5. the export keeps every section and its text: only the generated-from
#      line differs from the page ('## 1.' keeps its dot, SPL-1900)
#   6. export twice = no diff, and an unchanged doc leaves the file untouched
#      (its mtime too)
#   7. CONTROL: an edited node changes the md, in that section only
#   8. import refuses a page already in the map
#   9. T032: the export ran the compiled spool
#  10. T012/T012a: unnumbered headings ('## Overview', and every heading
#      under one) import with --unnumbered and export with no number
#  11. T013: a 5-level outline ('##' .. '######') round-trips, no level folded
#  12. T014: YAML front matter lands in the root's attrs.front_matter and is
#      written back on top of the page
#  13. T015: a '````' fence holding '```' and a '## ' line stays one body
#  14. T016: a write that fails deletes the created doc: nothing left, no
#      map row, the page untouched
#  15. T017: a page at the repo root (README.md) imports and exports
#  16. T030a: QTO_FS=repo imports a page that is already an export into the
#      repo tree: every spool call carries SPOOL_DOCTREE_FS=repo, the map row
#      a third column "repo", the md one generated-from line (the new doc's);
#      the export reads the column; a bad QTO_FS or column is refused; the
#      stamp of a repo doc names workspace system, of a workspace doc its
#      tenant (SPL-3541); an old two-column row is still read (TENANT_ID's);
#      a row of another workspace is skipped, no hub call
#  20. spec 138 G4 (SPL-1966): the export writes '<a id="ws-doc-<item id>"></a>'
#      on the line before each heading, one per section, the ids in document
#      order; a fenced '## ' gets none; a re-import drops them (no body text,
#      byte-stable). The round trips above compare the page with those lines
#      left out (noanchor)
#  25. spec 202 row X1 (SPL-7156): the map's fourth column. A listed language
#      with a published translation writes <stem>.<lang>.md; the others are
#      named and left out; a 3-column row asks for none; an unknown code is
#      refused before any call; a .<lang>.md is never imported
#  26. row X1: a translation writes pictures only below <stem>.<lang>.assets/; one
#      that names any other path is left out as a whole, unless the source has
#      the same bytes there
#  Split (SPL-9086, no file over ~120 s): cases 17..19 and 21..24 are in
#  doctree-export-md-fidelity.tst.sh, which copies this preamble (the fake
#  hub, run, roundtrip); case 20 stays here, it reads case 13's doc.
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
if len(sys.argv) > 3 and os.path.exists(st + "." + sys.argv[3]): st += "." + sys.argv[3]  # another doc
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
elif v == "translations":
    if "DT_TR_ERR" in os.environ: sys.exit(os.environ["DT_TR_ERR"])
    print(open(st + ".tr").read())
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
GEN_SYS="${GEN/\`t1\`/\`system\`}"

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

# --- 1. the actions exist --------------------------------------------------------------------
for a in do_spl_doctree_import_md do_spl_doctree_export_md; do
  SNIPPET="declare -F $a" in_orc >/dev/null 2>&1 && pass "$a exists" || fail "$a is not defined"
done

# --- 2. dry run --------------------------------------------------------------------------------
run do_spl_doctree_import_md MD_PATH="$PAGE"
[[ $rc -eq 0 && ! -s "$T/calls" ]] && grep -q 'would create qto doc .Runbook: the x seat. with 5 sections' "$T/o" &&
  grep -q '2.2	Write' "$T/o" && pass "import DRY_RUN=1 lists the sections, no spool call" ||
  fail "import dry run (rc=$rc): $(cat "$T/o")"

# --- 3. refused ----------------------------------------------------------------------------------
for bad in /etc/x.md ../x.md csi-spl-doc/../../x.md csi-spl-doc/doc/md/runbook-x.txt .md; do
  run do_spl_doctree_import_md MD_PATH="$bad" DRY_RUN=0
  [[ $rc -ne 0 && ! -s "$T/calls" ]] && grep -q 'must be a repo-relative .md file' "$T/o" &&
    pass "import refuses '$bad'" || fail "path '$bad' (rc=$rc): $(cat "$T/o")"
done

# --- 4. import -------------------------------------------------------------------------------------
run do_spl_doctree_import_md MD_PATH="$PAGE" DRY_RUN=0
want_calls="create --title 'Runbook: the x seat'
edit d0c r00t --field body --file
add d0c --kind heading --level 1 --dotted --title 'The job' --file
add d0c --kind heading --level 1 --dotted --title 'The commands'
add d0c --kind heading --level 2 --title Read --file
add d0c --kind heading --level 2 --title Write --file
add d0c --kind heading --level 1 --dotted --title Traps --file
head d0c
read d0c --item r00t
export d0c"
got_calls="$(calls | sed -E 's#--file /tmp/[^ ]+#--file#')"
if [[ $rc -eq 0 && "$got_calls" == "$want_calls" ]]; then
  pass "import: create, preamble on the root, one heading per section at its level, then the export"
else
  fail "import calls (rc=$rc): $(cat "$T/o") / $got_calls"
fi
[[ "$(cat "$R/csi-spl-doc/doc/md/qto-docs.tsv")" == "d0c	$PAGE	t1" ]] &&
  pass "the map row names the doc and the page" || fail "map: $(cat "$R/csi-spl-doc/doc/md/qto-docs.tsv" 2>&1)"
grep -qxF "$GEN" "$R/$PAGE" &&
  pass "the md file says it is generated from the qto doc" || fail "no generated-from line: $(head -3 "$R/$PAGE")"

# --- 9. T032: the compiled spool wrote the Markdown ------------------------------------------------
[[ "$(cat "$T/calls.go")" == "go doctree export d0c" ]] &&
  pass "T032: the export ran the compiled spool (doctree export --from)" || fail "T032: no compiled export: $(cat "$T/calls.go")"

# --- 5. nothing lost -------------------------------------------------------------------------------
d="$(diff "$T/page.orig" <(noanchor "$R/$PAGE") | grep '^[<>]' | sed 's/ *$//')"
want_d="> $GEN
>"
[[ "$d" == "$want_d" ]] && pass "the export keeps every section and its text" || fail "round trip diff: $d"

# --- 6. idempotent -----------------------------------------------------------------------------------
cp "$R/$PAGE" "$T/export1"
touch -d '2026-01-01 00:00:00' "$R/$PAGE"
run do_spl_doctree_export_md ENV=prd
if [[ $rc -eq 0 ]] && cmp -s "$T/export1" "$R/$PAGE" && [[ "$(stat -c %Y "$R/$PAGE")" == "$(date -d '2026-01-01 00:00:00' +%s)" ]] &&
  grep -q "unchanged (qto doc d0c)" "$T/o"; then
  pass "export twice = no diff; an unchanged doc leaves the file untouched"
else
  fail "re-export (rc=$rc): $(cat "$T/o")"
fi

# --- 7. CONTROL: an edited node changes the md ----------------------------------------------------
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["items"][2]["body"]="`spool recv --ack`, then act."; json.dump(d,open(sys.argv[1],"w"))' "$T/dt.json"
run do_spl_doctree_export_md QTO_DOC=d0c
d="$(diff "$T/export1" "$R/$PAGE" | grep '^[<>]')"
[[ $rc -eq 0 && "$d" == '< `spool recv`, then act.
> `spool recv --ack`, then act.' ]] && grep -q "written from qto doc d0c" "$T/o" &&
  pass "CONTROL: an edited node changes the md, that line only" || fail "edited node (rc=$rc): $d / $(cat "$T/o")"
run do_spl_doctree_export_md QTO_DOC=nope
[[ $rc -ne 0 ]] && grep -q 'no row for qto doc nope' "$T/o" && pass "export refuses a doc with no map row" ||
  fail "unknown doc (rc=$rc): $(cat "$T/o")"

# --- 8. already imported ---------------------------------------------------------------------------
run do_spl_doctree_import_md MD_PATH="$PAGE" DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls" ]] && grep -q 'already a qto doc export' "$T/o" &&
  pass "import refuses a page already in the map" || fail "re-import (rc=$rc): $(cat "$T/o")"

# --- 10. T012 / T012a: unnumbered headings ----------------------------------------------------------
P="csi-spl-doc/doc/md/unnumbered.md"
cat >"$R/$P" <<'EOF_MD'
# Unnumbered

## Overview

Why it exists.

### Notes

Under an unnumbered heading.

## 1. Goals

### 1.1 First

One.

## Appendix

### 2. Not a section number here

Kept as the title.
EOF_MD
roundtrip "T012/T012a: unnumbered headings round-trip with no number" "$P" "> $GEN
>" 10
grep -q "add d0c --kind heading --level 1 --unnumbered --title Overview" "$T/calls" &&
  grep -q "add d0c --kind heading --level 2 --unnumbered --title 'Notes'\|add d0c --kind heading --level 2 --unnumbered --title Notes" "$T/calls" &&
  grep -q "add d0c --kind heading --level 2 --unnumbered --title '2. Not a section number here'" "$T/calls" &&
  grep -q "add d0c --kind heading --level 2 --title First" "$T/calls" &&
  pass "T012: unnumbered sections (and every one under one) are added --unnumbered" ||
  fail "T012 calls: $(cat "$T/calls")"

# --- 11. T013: five heading levels ---------------------------------------------------------------------
P="csi-spl-doc/doc/md/deep.md"
cat >"$R/$P" <<'EOF_MD'
# Deep

## 1. One

### 1.1 Two

#### 1.1.1 Three

##### 1.1.1.1 Four

###### 1.1.1.1.1 Five

Deepest text.

## 2. Back up
EOF_MD
roundtrip "T013: a 5-level outline round-trips, '#####' and '######' kept" "$P" "> $GEN
>" 11

# --- 12. T014: YAML front matter ---------------------------------------------------------------------
P="csi-spl-doc/doc/md/fm.md"
cat >"$R/$P" <<'EOF_MD'
---
title: Front matter
tags: [a, b]
---

# With front matter

Preamble.

## 1. Body

Text.
EOF_MD
roundtrip "T014: the front matter is written back on top of the page" "$P" "> $GEN
>" 12
python3 -c 'import json,sys; a=json.load(open(sys.argv[1]))["root_attrs"]; sys.exit(a != {"front_matter": "title: Front matter\ntags: [a, b]"})' "$T/dt.12.json" &&
  pass "T014: the front matter is the root item's attrs.front_matter" || fail "T014 root attrs: $(cat "$T/dt.12.json")"

# --- 13. T015: a four-backtick fence -------------------------------------------------------------------
P="csi-spl-doc/doc/md/fence.md"
cat >"$R/$P" <<'EOF_MD'
# Fences

## 1. Example

````md
```bash
echo inner
```

## not a heading
````

After the fence.

## 2. Next
EOF_MD
roundtrip "T015: a '\`\`\`\`' fence holding '\`\`\`' and '## ' stays one body" "$P" "> $GEN
>" 13
[[ "$(calls | grep -c '^add ')" == 2 ]] && pass "T015: two sections, the fenced '## ' is text" ||
  fail "T015: $(calls | grep '^add ')"

# --- 14. T016: all or nothing -----------------------------------------------------------------------
P="csi-spl-doc/doc/md/fails.md"
cp "$T/page.orig" "$R/$P"
cp "$R/$P" "$T/fails.orig"
run do_spl_doctree_import_md MD_PATH="$P" DRY_RUN=0 QTO_MAP="$T/map.14" DT_STATE="$T/dt.14.json" DT_FAIL_AT=3
if [[ $rc -ne 0 ]] && grep -qx 'doctree delete d0c' "$T/calls" && grep -q 'rolled back' "$T/o" &&
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(not (d.get("deleted") == "d0c" and d["items"] == []))' "$T/dt.14.json" &&
  [[ ! -e "$T/map.14" ]] && cmp -s "$T/fails.orig" "$R/$P"; then
  pass "T016: a failed write deletes the created doc: 0 items left, no map row, the page untouched"
else
  fail "T016 (rc=$rc): $(cat "$T/o") / $(cat "$T/calls") / $(cat "$T/dt.14.json")"
fi

# --- 15. T017: a page at the repo root -----------------------------------------------------------------
cp "$T/page.orig" "$R/README.md"
roundtrip "T017: README.md at the repo root imports and exports" README.md "$want_d" 15
grep -qx "d0c	README.md	t1" "$T/map.15" && pass "T017: the map row names README.md" || fail "T017 map: $(cat "$T/map.15" 2>&1)"

# --- 16. T030a: into the repo tree ----------------------------------------------------------------
P="csi-spl-doc/doc/md/runbook-repo.md"
sed 's/`d0c`/`old-workspace-doc`/' "$R/$PAGE" >"$R/$P"
run do_spl_doctree_import_md MD_PATH="$P" DRY_RUN=0 QTO_FS=repo QTO_MAP="$T/map.16" DT_STATE="$T/dt.16.json"
if [[ $rc -eq 0 ]] && [[ "$(sort -u "$T/calls.fs")" == repo ]] && [[ "$(wc -l <"$T/calls.fs")" -ge 8 ]] &&
  [[ "$(cat "$T/map.16")" == "d0c	$P	repo" ]] && [[ "$(grep -c '^> Generated from qto doc' "$R/$P")" == 1 ]] &&
  grep -qxF "$GEN_SYS" "$R/$P" && cmp -s <(sed 's/ Workspace `t1`\. / Workspace `system`. /' "$R/$PAGE") "$R/$P"; then
  pass "T030a: QTO_FS=repo: every call fs=repo, map row 'repo', one generated-from line naming workspace system, the same md"
else
  fail "T030a import (rc=$rc): $(cat "$T/o") / fs: $(sort <"$T/calls.fs" | uniq -c) / map: $(cat "$T/map.16" 2>&1) / $(diff "$R/$PAGE" "$R/$P")"
fi
run do_spl_doctree_export_md QTO_MAP="$T/map.16" DT_STATE="$T/dt.16.json"
[[ $rc -eq 0 && "$(sort -u "$T/calls.fs")" == repo ]] && grep -q "unchanged (qto doc d0c)" "$T/o" &&
  pass "T030a: the export reads the map's repo column" || fail "T030a export (rc=$rc): $(cat "$T/o") / $(cat "$T/calls.fs")"
cut -f1,2 "$T/map.10" >"$T/map.10b"
run do_spl_doctree_export_md QTO_MAP="$T/map.10b" DT_STATE="$T/dt.10.json"
[[ $rc -eq 0 && -z "$(sort -u "$T/calls.fs")" ]] && grep -q "unchanged (qto doc d0c)" "$T/o" &&
  pass "CONTROL: an old two-column row stays in the workspace tree, TENANT_ID's, its file unchanged" ||
  fail "T030a control (rc=$rc): $(cat "$T/calls.fs")"
run do_spl_doctree_import_md MD_PATH="$PAGE" DRY_RUN=0 QTO_FS=git QTO_MAP="$T/map.16b"
[[ $rc -ne 0 && ! -s "$T/calls" ]] && grep -q "a qto tree is workspace or repo, not 'git'" "$T/o" &&
  pass "T030a: import refuses QTO_FS=git, no spool call" || fail "QTO_FS=git (rc=$rc): $(cat "$T/o")"
printf 'd0c\t%s\tBad_Ws\n' "$P" >"$T/map.16c"
run do_spl_doctree_export_md QTO_MAP="$T/map.16c" DT_STATE="$T/dt.16.json"
[[ $rc -ne 0 && ! -s "$T/calls" ]] && grep -q "a qto map row's third column is repo or a workspace id, not 'Bad_Ws'" "$T/o" &&
  pass "T030a: export refuses a map row whose third column is not repo or a workspace id" || fail "map Bad_Ws (rc=$rc): $(cat "$T/o")"
printf 'd0c\t%s\tcsitea\n' "$P" >"$T/map.16d"; cp "$R/$P" "$T/p16d.orig"
run do_spl_doctree_export_md QTO_MAP="$T/map.16d" DT_STATE="$T/dt.16.json"
[[ ! -s "$T/calls" ]] && grep -q "skipped: qto doc d0c is workspace csitea's, this run exports t1's" "$T/o" && cmp -s "$T/p16d.orig" "$R/$P" &&
  pass "SPL-3541: a row of another workspace is skipped: no hub call, the file untouched" || fail "map csitea (rc=$rc): $(cat "$T/o")"

# --- 20. spec 138 G4: a section anchor before each heading ----------------------------------------
# the page of case 13 (a fenced '## ' line) exported again: each real heading
# has its item's anchor on the line before it, in document order
P="csi-spl-doc/doc/md/fence.md"
if python3 - "$R/$P" "$T/dt.13.json" <<'EOF_PY'
import json, re, sys
lines = open(sys.argv[1]).read().split("\n")
ids = [it["id"] for it in json.load(open(sys.argv[2]))["items"]]
heads = [i for i, l in enumerate(lines) if re.match(r"^#{2,6} \d", l)]
anchors = [l for l in lines if l.startswith("<a id=")]
ok = anchors == [f'<a id="ws-doc-{i}"></a>' for i in ids] and len(heads) == len(ids) and all(
    lines[h - 1] == f'<a id="ws-doc-{i}"></a>' for h, i in zip(heads, ids))
sys.exit(0 if ok else f"anchors {anchors} heads {heads} ids {ids}")
EOF_PY
then pass "spec 138 G4: the export writes the item's anchor on the line before each heading, none in a fence"
else fail "spec 138 G4 anchors: $(cat "$R/$P")"
fi
python3 "$PROJ_ROOT/src/bash/run/spl-doctree-md.py" split "$R/$P" "$T/split20" >"$T/plan20" 2>&1
! grep -rq 'ws-doc-' "$T/split20" && [[ "$(wc -l <"$T/plan20")" == 2 ]] &&
  pass "spec 138 G4: a re-import drops the anchor lines, no body text" || fail "spec 138 G4 split: $(cat "$T/plan20"; cat "$T"/split20/*)"
cp "$R/$P" "$T/fence20.md"
cp "$R/$P" "$R/csi-spl-doc/doc/md/fence20.md"
run do_spl_doctree_import_md MD_PATH="csi-spl-doc/doc/md/fence20.md" DRY_RUN=0 QTO_MAP="$T/map.20" DT_STATE="$T/dt.20.json"
[[ $rc -eq 0 ]] && cmp -s "$T/fence20.md" "$R/csi-spl-doc/doc/md/fence20.md" &&
  pass "spec 138 G4: an exported page with anchors round-trips byte-stable" ||
  fail "spec 138 G4 round trip (rc=$rc): $(cat "$T/o") / $(diff "$T/fence20.md" "$R/csi-spl-doc/doc/md/fence20.md")"

# --- 25. spec 202 row X1: the languages of a row -------------------------------------------------
P="csi-spl-doc/doc/md/guide.v2.md" S="csi-spl-doc/doc/md/guide.v2" X="$T/dt.25.json"
python3 - "$X" <<'EOF_PY'
import json, sys
st = sys.argv[1]
def doc(title, items):
    return {"title": title, "root_body": "", "root_attrs": {}, "items": items}
def item(i, title, body, **attrs):
    return {"id": i, "depth": 1, "title": title, "body": body, "attrs": attrs}
json.dump(doc("Guide", [item("s1", "Start", "Hello.\n")]), open(st, "w"))
json.dump(doc("Opas", [item("t1", "Alku", "Hei.\n", translation_of="s1")]), open(st + ".tr-fi", "w"))
def tr(lang, state, on=True):
    return {"lang": lang, "doc_id": "tr-" + lang, "state": state, "made_by": "gct", "machine": True, "on": on}
json.dump({"source_doc_id": "d0c", "lang": "en", "translations": [
    tr("fi", "published"), tr("sv", "draft"), tr("lt", "published", False)]}, open(st + ".tr", "w"))
EOF_PY
row() { printf 'd0c\t%s\tt1%s\n' "$P" "$1" >"$T/map.25"; }
run25() { run "${ACT:-do_spl_doctree_export_md}" QTO_MAP="$T/map.25" DT_STATE="$X" "$@"; }
row ""; run25
[[ $rc -eq 0 && "$(calls)" == $'head d0c\nread d0c --item r00t\nexport d0c' && "$(ls "$R/$S".*)" == "$R/$P" ]] &&
  pass "X1 CONTROL: a 3-column row asks for no translation and writes its one file" || fail "X1 3 columns (rc=$rc): $(cat "$T/o" "$T/calls")"
cp "$R/$P" "$T/src25.md"
row $'\t fi ,sv,fi,,et,lt'; run25
printf '%s\n' '# Opas' '' "${GEN/d0c/tr-fi}" '' '<a id="ws-doc-s1"></a>' '## 1 Alku' '' 'Hei.' |
  sed 's/ This file is/ It is the `fi` translation of qto doc `d0c`.&/' >"$T/fi25.md"
if [[ $rc -eq 0 && "$(ls "$R/$S".*)" == "$R/$S.fi.md"$'\n'"$R/$P" && "$(grep -c '^doctree export tr-' "$T/calls")" == 1 ]] &&
  cmp -s "$T/src25.md" "$R/$P" && diff "$T/fi25.md" "$R/$S.fi.md"; then
  pass "X1: 'fi' writes <stem>.fi.md, once: its ids and language in the generated-from line, the source's anchors, no machine mark"
else fail "X1 fi (rc=$rc): $(cat "$T/o" "$T/calls")"; fi
grep -q "$S.sv.md left out: the sv translation is a draft" "$T/o" && grep -q "$S.et.md left out: there is no et translation" "$T/o" &&
  grep -q "$S.lt.md left out: lt is turned off" "$T/o" && pass "X1: a draft, a missing and a turned-off one are named, the run is OK" || fail "X1 left out: $(cat "$T/o")"
run25 QTO_CHECK=1; ok1=$rc
sed -i 's/Hei/Moi/' "$R/$S.fi.md"; cp "$R/$S.fi.md" "$T/hand25"; run25 QTO_CHECK=1
[[ $ok1 -eq 0 && $rc -ne 0 ]] && grep -q "FAIL $S.fi.md differs from qto doc tr-fi" "$T/o" && cmp -s "$T/hand25" "$R/$S.fi.md" &&
  pass "X1: QTO_CHECK=1 compares the translation too, a hand edit is red" || fail "X1 check ($ok1, $rc): $(cat "$T/o")"
printf 'by hand\n' >"$R/$S.fi.md"; run25
[[ $rc -ne 0 && "$(cat "$R/$S.fi.md")" == "by hand" ]] && grep -q "$S.fi.md is not the fi export of qto doc d0c" "$T/o" &&
  pass "X1: a file that is not this translation's export is never overwritten" || fail "X1 overwrite (rc=$rc): $(cat "$T/o")"
rm "$R/$S.fi.md"
run25 DT_TR_ERR='404: no doc (no such document)'
[[ $rc -eq 0 && ! -e "$R/$S.fi.md" ]] && grep -q "$S.fi.md left out: this caller may not read" "$T/o" &&
  pass "X1: a translation the caller may not read is left out" || fail "X1 404 (rc=$rc): $(cat "$T/o")"
run25 DT_TR_ERR='hub answered 502'
[[ $rc -ne 0 ]] && grep -q 'translations of qto doc d0c were not read' "$T/o" && pass "X1 CONTROL: any other hub error fails the run" || fail "X1 502 (rc=$rc): $(cat "$T/o")"
for bad in $'\tfi,xx' $'\tfi-FI' $'\tfi\tsv'; do
  row ""; printf 'd1\tb.md\tt1%s\n' "$bad" >>"$T/map.25"; run25
  [[ $rc -ne 0 && ! -s "$T/calls" ]] && grep -q 'is not a language code' "$T/o" && pass "X1: column '${bad//$'\t'/|}' is refused before any call" || fail "X1 '$bad' (rc=$rc): $(cat "$T/o")"
done
codes="$(yq -r '.env.i18n.locales | join(",")' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml")"
[[ -n "$codes" && "$(python3 "$PROJ_ROOT/src/bash/run/spl-doctree-md.py" langs "$codes" | wc -l)" == "$(sed -n 's/^LANGS = "\(.*\)".*/\1/p' "$PROJ_ROOT/src/bash/run/spl-doctree-md.py" | wc -w)" ]] &&
  pass "X1: the known codes are cnf env.i18n.locales" || fail "X1 LANGS is not cnf '$codes'"
cp "$T/fi25.md" "$R/$S.fi.md"; : >"$T/map.25"
ACT=do_spl_doctree_import_md run25 MD_PATH="$S.fi.md" DRY_RUN=0
[[ $rc -ne 0 && ! -s "$T/calls" && ! -s "$T/map.25" ]] && grep -q 'is a translation' "$T/o" && pass "X1: a .<lang>.md file is never imported as a source" || fail "X1 import (rc=$rc): $(cat "$T/o")"

# --- 26. X1: a translation's pictures never touch another document's --------------------------------
# pics <doc state> <path=text>...: the doc's root names these pictures, as the hub stores them
pics() {
  python3 - "$@" <<'EOF_PY'
import base64, hashlib, json, sys
db, new = json.load(open(sys.argv[1])), dict(a.split("=", 1) for a in sys.argv[2:])
db["assets"] = {p: base64.b64encode(t.encode()).decode() for p, t in new.items()}
db["root_attrs"]["assets"] = {p: hashlib.sha256(t.encode()).hexdigest() for p, t in new.items()}
json.dump(db, open(sys.argv[1], "w"))
EOF_PY
}
A="guide.v2.assets/01-a.png" F="guide.v2.fi.assets/01-a.png" O="guide.assets/01-a.png" DIR="$R/csi-spl-doc/doc/md"
# tree: every file of the page's dir with its sha256
tree() { (cd "$DIR" && find . -type f -exec sha256sum {} + | sort -k2); }
rm -f "$R/$S.fi.md"; mkdir -p "$DIR/guide.assets"; printf other >"$DIR/$O"
pics "$X" "$A=source"; row ""; run25
[[ $rc -eq 0 && "$(cat "$DIR/$A")" == source ]] && cmp -s "$T/src25.md" "$R/$P" || fail "X1 pictures: the source alone (rc=$rc): $(cat "$T/o")"
tree >"$T/tree26"; row $'\tfi,sv'
# leftout <label> <path> [VAR=value]...: fi is left out as a whole, naming <path>; the run goes on; no file changed
leftout() {
  local label="$1" path="$2"; shift 2
  run25 "$@"
  [[ $rc -eq 0 ]] && grep -qF "$S.fi.md left out: its picture $path " "$T/o" && grep -q "$S.sv.md left out" "$T/o" &&
    ! grep -q '^doctree asset-get tr-fi' "$T/calls" && diff "$T/tree26" <(tree) &&
    pass "X1 pictures: $label: left out by name, no file changed" || fail "X1 pictures: $label (rc=$rc): $(cat "$T/o" "$T/calls")"
}
pics "$X.tr-fi" "$F=own" "$A=translated"
leftout "other bytes at the source's path" "$A"
leftout "the same with QTO_CHECK=1" "$A" QTO_CHECK=1
pics "$X.tr-fi" "$F=own" "$O=other"
leftout "a path in another document's folder, even with its bytes" "$O"
pics "$X.tr-fi" "$F=own" "guide.v2.assets/02-b.png=new"
leftout "a path below the source's folder the source does not name" "guide.v2.assets/02-b.png"
pics "$X.tr-fi" "$F=own" "$A=source"
run25 QTO_CHECK=1
[[ $rc -ne 0 ]] && grep -q "FAIL $S.fi.md differs from qto doc tr-fi" "$T/o" && diff "$T/tree26" <(tree) &&
  pass "X1 pictures: QTO_CHECK=1 on a good translation writes nothing" || fail "X1 pictures check (rc=$rc): $(cat "$T/o")"
run25
[[ $rc -eq 0 && "$(cat "$DIR/$F")" == own && "$(grep '^doctree asset-get tr-fi' "$T/calls")" == "doctree asset-get tr-fi $F" ]] &&
  cmp -s "$T/fi25.md" "$R/$S.fi.md" && diff "$T/tree26" <(tree | grep -v ' \./guide\.v2\.fi\.') &&
  pass "X1 pictures: its own folder is written; the source's path with the same bytes is not" || fail "X1 pictures own (rc=$rc): $(cat "$T/o" "$T/calls")"
tree >"$T/tree26"; pics "$X.tr-fi" "$A=translated"
leftout "an earlier export of it stays as it was" "$A"
grep -q "$S.fi.md left out: .*(the file of an earlier export is still there)" "$T/o" &&
  pass "X1 pictures: the earlier export is named" || fail "X1 pictures earlier: $(cat "$T/o")"
pics "$X" "$A=source" "$F=the source's"; row ""; run25; tree >"$T/tree26"; row $'\tfi,sv'; pics "$X.tr-fi" "$F=own"
[[ "$(cat "$DIR/$F")" == "the source's" ]] || fail "X1 pictures: the source's picture in the fi folder: $(cat "$T/o")"
leftout "its own folder, where the source names a picture with other bytes" "$F"

[[ $fails -eq 0 ]] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
