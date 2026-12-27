#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the GCS half of a workspace delete (spec 203 row B5), offline, on a
# stub `gcloud storage` that keeps its objects and generations in a file:
#   1. DRY_RUN (default) counts 050, 051, 052 live + noncurrent, 053 public +
#      staging, and calls no delete
#   2. DRY_RUN=0 deletes exactly the workspace's objects; every other object,
#      a workspace whose name merely starts the same included, is untouched
#   3. the guard: a foreign key in a delete list, an empty or protected
#      workspace and a bad overlay key are refused with no delete call
#   4. the re-count: a lingering noncurrent version in 052, an object left in
#      053 public or staging: exit 3, naming the store
#   5. an unreadable listing is a failure, never a count of 0
#   6. an interrupted 053 purge can be run again; latest.json never names a
#      deleted export
#   7. every gcloud call carries --account; no object name is in the log
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
LIB="${WSGCS_LIB:-$PROJ_ROOT/lib/bash/funcs/spl-workspace-gcs-purge.func.sh}" # a mutated copy, for a red control

mkdir -p "$T/stub"
# $T/objs: <url> <generation> <live|old>, one line per version. Faults:
#   STUB_LS_ERR=<text of url>  that listing fails with a 403
#   STUB_LS_MUTE=<..>          that listing answers nothing, exit 0
#   STUB_LS_PLANT="<text of url> <line>"  one more line in that listing
#   STUB_RM_KEEP=<text of url> rm says ok and keeps the matching objects
#   STUB_RM_PLAIN=1            rm --all-versions leaves noncurrent versions
cat >"$T/stub/gcloud" <<'STUB'
#!/usr/bin/env -S python3 -IS
import os, sys
T, E = os.environ["T"], os.environ.get
a = sys.argv[1:]
open(T + "/calls.log", "a").write("gcloud " + " ".join(a) + "\n")
if "print-access-token" in a:
    print("x" * 1024); sys.exit(0)
assert a[0] == "storage", a
verb, urls = a[1], [x for x in a[2:] if not x.startswith("--")]
objs = [l.split("\t") for l in open(T + "/objs").read().splitlines()]
def save():
    open(T + "/objs", "w").write("".join("\t".join(o) + "\n" for o in objs))
def hit(o, u):
    return o[0].startswith(u[:-2]) if u.endswith("**") else u in (o[0], o[0] + "#" + o[1])
def die(m):
    sys.stderr.write("ERROR: (gcloud.storage.%s) %s\n" % (verb, m)); sys.exit(1)
if verb == "ls":
    u, allv = urls[0], "--all-versions" in a
    if E("STUB_LS_ERR") and E("STUB_LS_ERR") in u: die("HTTPError 403: no storage.objects.list access")
    if E("STUB_LS_MUTE") and E("STUB_LS_MUTE") in u: sys.exit(0)
    b = u.split("/")[2]
    if b not in open(T + "/buckets").read().split(): die("gs://%s not found: 404." % b)
    out = [o[0] + ("#" + o[1] if allv else "") for o in objs if hit(o, u) and (allv or o[2] == "live")]
    plant = E("STUB_LS_PLANT", "").split(" ")
    if len(plant) == 2 and plant[0] in u: out.append(plant[1])
    if not out: die("One or more URLs matched no objects.")
    print("\n".join(out))
elif verb == "rm":
    keep = E("STUB_RM_KEEP")
    def stays(o):
        if not any(hit(o, u) for u in urls): return True
        if keep and keep in o[0]: return True
        if urls[0].endswith("**") and ("--all-versions" not in a or E("STUB_RM_PLAIN")): o[2] = "old"; return True
        return False
    objs = [o for o in objs if stays(o)]
    save()
elif verb == "cat":
    try: sys.stdout.write(open(T + "/body/" + urls[0][5:].replace("/", "_")).read())
    except OSError: die("not found")
elif verb == "cp":
    open(T + "/body/" + urls[1][5:].replace("/", "_"), "w").write(open(urls[0]).read())
STUB
chmod +x "$T/stub/gcloud"

F=gs://csi-spl-dev-files D=gs://csi-spl-dev-docs W=gs://csi-spl-dev-docs-acme
P=gs://csi-spl-dev-public-dataset S=gs://csi-spl-dev-public-dataset-staging
U1=11111111-1111-4111-8111-111111111111 U2=22222222-2222-4222-8222-222222222222
SHA_A=$(printf 'a%.0s' {1..64}) SHA_B=$(printf 'b%.0s' {1..64}) SHA_C=$(printf 'c%.0s' {1..64})

obj() { printf '%s\t%s\t%s\n' "$1" "${2:-1}" "${3:-live}" >>"$T/objs"; }
body() { local f="${1#gs://}"; printf '%s\n' "$2" >"$T/body/${f//\//_}"; }
# export_at <prefix> <cand> <sha> <workspace_ids json>: the manifest and its file
export_at() {
  local n="spool-hub-public-$2" v
  v="$(jq -cn --arg s "$3" '[["agy","a-101"],["grok","g-102"],["claude","c-103"]] | map({lane_kind: .[0], lane_id: .[1], verdict: "PASS", file_sha256: $s})')"
  obj "$1/$n.sql.gz"; obj "$1/$n.manifest.json"
  body "$1/$n.manifest.json" "$(jq -cn --arg f "$n.sql.gz" --arg s "$3" --argjson w "$4" --argjson v "$v" \
    '{v: 1, file: $f, sha256: $s, version: "1.0.0", workspace_ids: $w, verdicts: $v, published_at: "2026-12-02T00:00:00Z"}')"
}
# the world: workspace acme in every store, its neighbours beside it
world() {
  rm -rf "$T/body"; mkdir -p "$T/body"; : >"$T/objs"; : >"$T/calls.log"
  printf '%s\n' csi-spl-dev-files csi-spl-dev-docs csi-spl-dev-docs-acme csi-spl-dev-docs-acme-2 \
    csi-spl-dev-public-dataset csi-spl-dev-public-dataset-staging >"$T/buckets"
  obj "$F/t/acme/files/aa"; obj "$F/t/acme/files/bb"; obj "$F/tmp/acme/n1"
  obj "$F/t/other/files/abc"; obj "$F/t/acme-2/files/cc"; obj "$F/tmp/acme-2/n2"; obj "$F/avatars/dd"
  obj "$D/.edits/doc/a.md/$U1.md"; obj "$D/.edits/doc/a.md/$U2.md"; obj "$D/tree.json"
  printf '%s\n' ".edits/doc/a.md/$U1.md" >"$T/keys"
  obj "$W/secret plan [v1]*.md" 1 old; obj "$W/secret plan [v1]*.md" 2; obj "$W/qto-media/m" 3; obj "$W/gone.md" 4 old
  obj "${W}-2/b.md"
  export_at "$P/daily" 2026-12-02-v1.0.0 "$SHA_A" '["acme","demo"]'; obj "$P/daily/spool-hub-public-2026-12-02-v1.0.0.verdicts/agy.json"
  export_at "$P/daily" 2026-12-01-v1.0.0 "$SHA_B" '["demo","acme-2"]'
  export_at "$S/candidates/2026-12-02-v1.0.0" 2026-12-02-v1.0.0 "$SHA_A" '["acme","demo"]'
  obj "$S/candidates/2026-12-02-v1.0.0/names/names.tsv"; obj "$S/verdicts/$SHA_A/agy.json"
  export_at "$S/candidates/2026-12-03-v1.0.0" 2026-12-03-v1.0.0 "$SHA_C" '["demo"]'; obj "$S/verdicts/$SHA_C/agy.json"
  obj "$P/latest.json"; body "$P/latest.json" '{"v":1,"file":"spool-hub-public-2026-12-02-v1.0.0.sql.gz"}'
}
# the libs and the cnf are loaded once; each run is its own subshell of this one
do_log() { echo "$*"; }
export PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state/dev" ENV=dev T PATH="$T/stub:$PATH"
for f in "$PROJ_ROOT"/lib/bash/funcs/*.func.sh "$PROJ_ROOT"/src/bash/run/spl-public-dataset-{publish,takedown}.func.sh "$LIB"; do
  # shellcheck disable=SC1090
  source "$f"
done
do_require_bin() { return 0; }
do_gcp_pin_account() { export GCP_ACCOUNT=sa@example.com; }
do_spl_cloud_cnf >/dev/null || { echo "FAIL: do_spl_cloud_cnf"; exit 1; }
# run <function> [VAR=value]... -> $o, $rc
run() {
  local fn="$1" v; shift
  o=$(for v; do export "${v?}"; done; "$fn" "${WS-acme}" "${KEYS-$T/keys}" 2>&1); rc=$?
}
rms() { grep -cE '^gcloud storage (rm|cp)' "$T/calls.log"; }
is() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1: want '$3', got '$2' :: $o"; fi; }
has() { if grep -qF -- "$2" <<<"$o"; then pass "$1"; else fail "$1: no '$2' in: $o"; fi; }

ALL='050_files=2 050_tmp=1 051_edits=1 052_live=2 052_noncurrent=2 053_public=3 053_staging=4 053_latest=1'
ZERO='050_files=0 050_tmp=0 051_edits=0 052_live=0 052_noncurrent=0 053_public=0 053_staging=0 053_latest=0'

# --- 1. the inventory and the dry run ------------------------------------------
for fn in spl_workspace_gcs_inventory spl_workspace_gcs_purge; do
  world; run "$fn"
  is "$fn (DRY_RUN unset): exit 0" "$rc" 0
  has "$fn counts every store, noncurrent versions included" "$ALL"
  is "$fn (DRY_RUN unset): no delete, no write" "$(rms)" 0
done
world; run spl_workspace_gcs_inventory DRY_RUN=0
is "inventory never deletes, DRY_RUN=0 included" "$rc $(rms)" "0 0"
world; run spl_workspace_gcs_purge DRY_RUN=yes
is "DRY_RUN=yes is refused with no delete" "$rc $(rms)" "1 0"

# --- 2. the purge ---------------------------------------------------------------
world
grep -vE "/(t|tmp)/acme/|$U1|^$W/|2026-12-02|$SHA_A" "$T/objs" >"$T/want"
run spl_workspace_gcs_purge DRY_RUN=0
is "purge: exit 0" "$rc" 0
has "purge: the re-count is 0 in every store" "re-count of acme: $ZERO"
is "purge: exactly the workspace's objects are gone, every neighbour stays" "$(cat "$T/objs")" "$(cat "$T/want")"
is "052 goes with --all-versions" "$(grep -c "storage rm --all-versions $W/\*\* " "$T/calls.log")" 1
is "no --recursive: it would delete the 052 bucket itself" "$(grep -c -- '--recursive' "$T/calls.log")" 0
is "latest.json names the newest good export without the workspace" \
  "$(jq -r .file "$T/body/csi-spl-dev-public-dataset_latest.json")" spool-hub-public-2026-12-01-v1.0.0.sql.gz
is "every gcloud storage call is pinned with --account" "$(grep 'gcloud storage' "$T/calls.log" | grep -vc -- '--account=sa@example.com')" 0
is "the log names no object" "$(grep -cE "secret plan|gone\.md|qto-media|$U1|doc/a" <<<"$o")" 0
run spl_workspace_gcs_purge DRY_RUN=0
is "a second purge finds nothing and is ok" "$rc" 0
run spl_workspace_gcs_recount
is "recount after the purge: exit 0" "$rc" 0
world; sed -i '/acme$/d' "$T/buckets"; grep -v "^$W/" "$T/objs" >"$T/o2"; mv "$T/o2" "$T/objs"
run spl_workspace_gcs_purge DRY_RUN=0
is "a workspace whose 052 bucket is gone (404): 0, exit 0" "$rc" 0
world; grep -v '2026-12-01' "$T/objs" >"$T/o2"; mv "$T/o2" "$T/objs"
run spl_workspace_gcs_purge DRY_RUN=0
is "no other good export: latest.json names none" "$rc $(jq -c . "$T/body/csi-spl-dev-public-dataset_latest.json")" '0 {"v":1,"file":null}'

# --- 3. the guard ----------------------------------------------------------------
world; run spl_workspace_gcs_purge DRY_RUN=0 "STUB_LS_PLANT=/t/acme/files/ $F/t/other/files/abc#1"
is "RED CONTROL 1: a foreign key (t/other/files/abc) in the delete list: refused, no delete" "$rc $(rms)" "2 0"
has "the refusal names the store" "FATAL 050: 1 key(s) in the delete list are outside workspace acme"
world; run spl_workspace_gcs_purge DRY_RUN=0 "STUB_LS_PLANT=/t/acme/files/ $F/t/acme-2/files/cc#1"
is "a neighbour whose name starts the same is foreign" "$rc $(rms)" "2 0"
world; run spl_workspace_gcs_purge DRY_RUN=0 "STUB_LS_PLANT=/t/acme/files/ $F/t/acme/files/*#1"
is "a wildcard in a key is refused" "$rc $(rms)" "2 0"
for w in '' t1 csitea system 'a/b' 'acme*' ACME $'acme\nx' -acme; do
  world; WS="$w" run spl_workspace_gcs_purge DRY_RUN=0
  is "workspace '${w//$'\n'/\\n}' is refused before any gcloud call" "$rc $(grep -c . "$T/calls.log")" "2 0"
done
for k in tree.json '' '.edits/**' ".edits/$U1.md" ".edits/../t/$U1.md" ".edits/doc/*/$U1.md" ".edits/a/$U1.md#1" "x.edits/a/$U1.md" ".edits/a/$U1.mdx"; do
  world; printf '%s\n' "$k" >"$T/keys"; run spl_workspace_gcs_purge DRY_RUN=0
  is "overlay key '$k' is refused before any gcloud call" "$rc $(grep -c . "$T/calls.log")" "2 0"
done
world; KEYS="$T/nokeys" run spl_workspace_gcs_inventory
is "a missing overlay key list is a failure, not 0 keys" "$rc" 1
world; : >"$T/keys"; run spl_workspace_gcs_inventory
is "an empty overlay key list is 0 keys" "$rc $(grep -o '051_edits=0' <<<"$o")" "0 051_edits=0"

# --- 4. the re-count -------------------------------------------------------------
world; run spl_workspace_gcs_purge DRY_RUN=0 STUB_RM_PLAIN=1
is "RED CONTROL 2: noncurrent versions linger in 052: exit 3" "$rc" 3
has "it names 052_noncurrent" "are left: 052_noncurrent=4"
for c in "public $P/daily/spool-hub-public-2026-12-02-v1.0.0.sql.gz" "staging $S/candidates/2026-12-02-v1.0.0/names"; do
  world; run spl_workspace_gcs_purge DRY_RUN=0 "STUB_RM_KEEP=${c#* }"
  is "RED CONTROL 3: an unpurged object in 053 ${c%% *}: exit 3" "$rc" 3
  has "it names 053_${c%% *}" "053_${c%% *}=2"
  run spl_workspace_gcs_recount
  is "recount alone says the same: exit 3" "$rc" 3
  run spl_workspace_gcs_purge DRY_RUN=0
  is "the manifest was kept, so a re-run finishes" "$rc $(grep -c 2026-12-02 "$T/objs")" "0 0"
done
world; run spl_workspace_gcs_purge DRY_RUN=0 STUB_RM_KEEP="$F/tmp/acme/"
is "an object left in 050 tmp/: exit 3" "$rc" 3
world; run spl_workspace_gcs_purge DRY_RUN=0 STUB_RM_KEEP="$U1"
is "an overlay left in 051: exit 3" "$rc" 3

# --- 5. unreadable is never 0 ------------------------------------------------------
for u in /t/acme/ /tmp/acme/ .edits/ docs-acme/ public-dataset/ dataset-staging/; do
  world; run spl_workspace_gcs_recount STUB_LS_ERR="$u"
  is "a refused listing of $u: exit 1, not a count" "$rc $(grep -c 're-count of' <<<"$o")" "1 0"
  world; run spl_workspace_gcs_purge DRY_RUN=0 STUB_LS_MUTE="$u"
  is "a silent empty listing of $u: exit 1, no delete" "$rc $(rms)" "1 0"
done
world; run spl_workspace_gcs_inventory "STUB_LS_PLANT=/t/acme/files/ WARNING:"
is "a line that is no object URL: exit 1" "$rc" 1
world; sed -i '/csi-spl-dev-files$/d' "$T/buckets"; run spl_workspace_gcs_inventory
is "a shared bucket that answers 404 is a failure (052 alone may be absent)" "$rc" 1
world; rm "$T/body/csi-spl-dev-public-dataset_daily_spool-hub-public-2026-12-01-v1.0.0.manifest.json"
run spl_workspace_gcs_purge DRY_RUN=0
is "an unreadable export manifest: exit 1, no delete" "$rc $(rms)" "1 0"
world; export_at "$P/daily" 2026-12-04-v1.0.0 "$SHA_C" '[]'; run spl_workspace_gcs_inventory
is "a manifest with no workspace_ids: exit 1" "$rc" 1
world; export_at "$S/candidates" 2026-12-04-v1.0.0 "$SHA_C" '["acme"]'; run spl_workspace_gcs_purge DRY_RUN=0
is "a manifest outside its candidate's own directory: exit 1, no delete" "$rc $(rms)" "1 0"
world; obj "$P/stable/spool-hub-public-2026-11-01-v1.0.0.sql.gz"; run spl_workspace_gcs_inventory
is "an export file no manifest claims: exit 1" "$rc" 1
world; rm "$T/body/csi-spl-dev-public-dataset_latest.json"; run spl_workspace_gcs_inventory
is "an unreadable latest.json: exit 1" "$rc" 1

if (( fails == 0 )); then echo "OK spl-workspace-gcs-purge: all checks passed"; else echo "FAIL spl-workspace-gcs-purge: $fails check(s)"; exit 1; fi
