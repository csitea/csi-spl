#!/bin/bash
# The GCS objects of ONE workspace (spec 203 row B5; sections 2.4 and 3.4,
# phases 1, 4 and 8): count them, delete them, count again to 0. A library for
# do_spl_workspace_delete (row B7), not an action.
#
#   store        what belongs to workspace <ws>
#   050_files    gs://<files>/t/<ws>/files/*
#   050_tmp      gs://<files>/tmp/<ws>/*
#   051_edits    gs://<docs>/<overlay_key>, exactly the keys the caller read
#                from repo_doc_edits (.edits/<path>/<edit_id>.md)
#   052_live, 052_noncurrent   every version in gs://<bucket_prefix><ws>
#   053_public, 053_staging    every object of an export whose manifest lists
#                <ws> in workspace_ids. One export file holds ALL listed
#                workspaces, so the whole file goes (decision D1)
#   053_latest   1 while latest.json names such an export
#
# The three entry points take <ws> <overlay keys file> (one key per line; an
# empty file = no keys, a missing one is a failure), need do_spl_cloud_cnf
# first and run as the env service account (do_gcp_pin_account):
#   spl_workspace_gcs_inventory  counts only
#   spl_workspace_gcs_purge      DRY_RUN=1 (default): counts, no delete;
#                                DRY_RUN=0: delete, then count again
#   spl_workspace_gcs_recount    phase 8: 0 everywhere, or exit 3
# Exit: 0 done; 1 a store could not be read or a call failed; 2 refused (bad or
# protected workspace, a bad overlay key, a key outside the workspace); 3
# objects are left. The counts are also in the assoc array SPL_WSGCS_COUNT.
# The log carries counts and stores, never an object name: a doc's path is
# customer content (section 3.5).

spl_workspace_gcs_inventory() { _spl_wsgcs_run inventory "$@"; }
spl_workspace_gcs_purge() { _spl_wsgcs_run purge "$@"; }
spl_workspace_gcs_recount() { _spl_wsgcs_run recount "$@"; }

# _spl_wsgcs_run <mode> <ws> <overlay keys file>: the checks every entry point
# shares, before any gcloud call, and one private scratch dir.
_spl_wsgcs_run() {
  local mode="$1" ws="${2:-}" keys="${3:-}" d rc=0
  _spl_wsgcs_slug_ok "$ws" || return 2
  _spl_wsgcs_keys_ok "$keys" || return $?
  do_require_bin gcloud yq jq || return 1
  _spl_wsgcs_cnf || return 1
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  d="$(umask 077 && mktemp -d)" || return 1
  "_spl_wsgcs_$mode" "$ws" "$keys" "$d" || rc=$?
  rm -rf "$d"
  return "$rc"
}

# _spl_wsgcs_slug_ok <ws>: a workspace slug, and never a protected workspace
# (spec 203 section 3.3; no flag lifts it).
_spl_wsgcs_slug_ok() {
  [[ "$1" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL not a workspace slug: '$1'"; return 1; }
  case "$1" in
    t1 | csitea | system) do_log "FATAL workspace $1 is protected: never purged"; return 1 ;;
  esac
}

# _spl_wsgcs_keys_ok <file>: readable, and every line .edits/<path>/<uuid>.md
# with no wildcard, no generation mark and no . or .. segment.
_spl_wsgcs_keys_ok() {
  local k n=0 uuid='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
  [[ -n "$1" && -f "$1" && -r "$1" ]] || { do_log "FATAL the overlay key list (repo_doc_edits.overlay_key) cannot be read"; return 1; }
  while IFS= read -r k || [[ -n "$k" ]]; do
    n=$((n + 1))
    [[ "$k" =~ ^\.edits/[^/].*/$uuid\.md$ && ! "$k" =~ [][*?#[:cntrl:]] && "/$k/" != */../* && "/$k/" != */./* && "$k" != *//* ]] ||
      { do_log "FATAL overlay key $n is not .edits/<path>/<edit_id>.md: nothing deleted"; return 2; }
  done <"$1"
}

# _spl_wsgcs_cnf: the bucket names, from the effective cnf only.
_spl_wsgcs_cnf() {
  local -a v=()
  local b
  mapfile -t v < <(yq -r '.env.steps | [.["050-gcs-files"].files_bucket_name, .["051-gcs-docs"].docs_bucket_name,
    .["052-gcs-workspace-docs"].bucket_prefix, .["053-gcs-public-dataset"].public_bucket_name,
    .["053-gcs-public-dataset"].staging_bucket_name] | .[] | (. // "")' "$SPL_CNF" 2>/dev/null)
  [[ ${#v[@]} -eq 5 ]] || { do_log "FATAL cannot read the 050..053 bucket names from the cnf of $ENV"; return 1; }
  for b in "${v[@]}"; do
    [[ "$b" =~ ^[a-z0-9][a-z0-9._-]{2,62}$ && "$b" != null ]] ||
      { do_log "FATAL a bucket name of steps 050..053 is unset in the cnf of $ENV"; return 1; }
  done
  SPL_WSGCS_FILES="${v[0]}" SPL_WSGCS_DOCS="${v[1]}" SPL_WSGCS_WSDOCS="${v[2]}"
  SPL_WSGCS_PUBLIC="${v[3]}" SPL_WSGCS_STAGING="${v[4]}"
  spl_pd_buckets_check "$SPL_WSGCS_STAGING" "$SPL_WSGCS_PUBLIC"
}

# _spl_wsgcs_ls <gs://bucket/pattern> <out> [live|absent-ok]: one URL per line
# in <out>, every version as <url>#<generation> (live: live URLs, no
# generation). Only gcloud's own "matched no objects" is an empty listing, and
# with absent-ok (the 052 bucket) its 404. Anything else that is not a clean
# listing, a silent empty success included, is a failure, never 0.
_spl_wsgcs_ls() {
  local url="$1" out="$2" opt="${3:-}" b rc=0 tail='#[0-9]+$'
  local -a all=(--all-versions)
  b="${url#gs://}" b="gs://${b%%/*}"
  [[ "$opt" != live ]] || { all=() tail='$'; }
  gcloud storage ls "${all[@]}" "$url" --account="$GCP_ACCOUNT" >"$out" 2>"$out.err" || rc=$?
  if ((rc != 0)) && [[ ! -s "$out" ]]; then
    ! grep -q 'matched no objects' "$out.err" || return 0
    [[ "$opt" != absent-ok ]] || ! grep -qF "$b not found: 404" "$out.err" || return 0
  fi
  ((rc == 0)) && [[ -s "$out" ]] ||
    { do_log "FATAL cannot list $b (exit $rc): not counted as 0. $(head -n1 "$out.err")"; return 1; }
  B="$b/" LC_ALL=C awk -v re="$tail" 'index($0, ENVIRON["B"]) != 1 || length($0) == length(ENVIRON["B"]) || $0 !~ re { bad = 1 } END { exit bad }' "$out" ||
    { do_log "FATAL the listing of $b holds a line that is not an object URL: not counted"; return 1; }
}

# _spl_wsgcs_pick <prefix file> <url file> [-v]: the URLs that start with a
# listed prefix and go on past it (-v: the others). Fixed strings, no pattern.
_spl_wsgcs_pick() {
  LC_ALL=C awk -v inv="${3:+1}" 'FILENAME == ARGV[1] { p[++n] = $0; next }
    { ok = 0
      for (i = 1; i <= n; i++) if (p[i] != "" && index($0, p[i]) == 1 && length($0) > length(p[i])) { ok = 1; break }
      if (inv ? !ok : ok) print }' "$1" "$2"
}

# _spl_wsgcs_guard <ws> <store> <allowed prefixes> <delete list>: the one gate
# before every delete. Refuses the WHOLE list when one entry is outside the
# workspace's own prefixes, when there is no prefix, or when an entry that is
# deleted by its name carries a wildcard gcloud would expand (052 goes by its
# bucket, so any name is fine there).
_spl_wsgcs_guard() {
  local ws="$1" store="$2" allow="$3" list="$4" n
  _spl_wsgcs_slug_ok "$ws" || return 2
  [[ -r "$allow" && -r "$list" ]] || { do_log "FATAL $store: no delete list to check: nothing deleted"; return 2; }
  [[ -s "$list" ]] || return 0
  ! LC_ALL=C grep -qvE '^gs://[a-z0-9][a-z0-9._-]+/' "$allow" || { do_log "FATAL $store: a bad allowed prefix: nothing deleted"; return 2; }
  n="$(_spl_wsgcs_pick "$allow" "$list" -v | grep -c '')"
  [[ "$n" == 0 ]] || { do_log "FATAL $store: $n key(s) in the delete list are outside workspace $ws: nothing deleted"; return 2; }
  [[ "$store" == 052 ]] || ! LC_ALL=C grep -q '[][*?]' "$list" ||
    { do_log "FATAL $store: a key in the delete list carries a wildcard: nothing deleted"; return 2; }
}

# _spl_wsgcs_collect <ws> <keys> <dir>: read all four stores. Leaves, per store
# 050 051 052 053, <dir>/<store>.del (every version to delete) and
# <dir>/<store>.allow (the workspace's own prefixes), and SPL_WSGCS_COUNT.
_spl_wsgcs_collect() {
  local ws="$1" keys="$2" d="$3" all live
  declare -gA SPL_WSGCS_COUNT=()
  local f="gs://$SPL_WSGCS_FILES" w="gs://$SPL_WSGCS_WSDOCS$ws"
  printf '%s\n' "$f/t/$ws/files/" "$f/tmp/$ws/" >"$d/050.allow"
  _spl_wsgcs_ls "$f/t/$ws/files/**" "$d/050.t" || return 1
  _spl_wsgcs_ls "$f/tmp/$ws/**" "$d/050.tmp" || return 1
  cat "$d/050.t" "$d/050.tmp" >"$d/050.del"
  SPL_WSGCS_COUNT[050_files]=$(grep -c '' "$d/050.t")
  SPL_WSGCS_COUNT[050_tmp]=$(grep -c '' "$d/050.tmp")

  B="gs://$SPL_WSGCS_DOCS/" awk '{ print ENVIRON["B"] $0 "#" }' "$keys" >"$d/051.allow"
  : >"$d/051.all"
  [[ ! -s "$keys" ]] || _spl_wsgcs_ls "gs://$SPL_WSGCS_DOCS/.edits/**" "$d/051.all" || return 1
  _spl_wsgcs_pick "$d/051.allow" "$d/051.all" >"$d/051.del"
  SPL_WSGCS_COUNT[051_edits]=$(grep -c '' "$d/051.del")

  printf '%s\n' "$w/" >"$d/052.allow"
  _spl_wsgcs_ls "$w/**" "$d/052.del" absent-ok || return 1
  : >"$d/052.live"
  [[ ! -s "$d/052.del" ]] || _spl_wsgcs_ls "$w/**" "$d/052.live" live || return 1
  all=$(grep -c '' "$d/052.del") live=$(grep -c '' "$d/052.live")
  ((all >= live)) || { do_log "FATAL 052 changed while it was counted: not counted"; return 1; }
  SPL_WSGCS_COUNT[052_live]=$live SPL_WSGCS_COUNT[052_noncurrent]=$((all - live))

  _spl_wsgcs_exports "$ws" "$d"
}

# _spl_wsgcs_exports <ws> <dir>: the 053 half of the collect. An object belongs
# to <ws> through its export's manifest; one that no manifest claims cannot be
# said to be free of <ws>, so it is a failure, not a 0.
_spl_wsgcs_exports() {
  local ws="$1" d="$2" pub="gs://$SPL_WSGCS_PUBLIC" stg="gs://$SPL_WSGCS_STAGING" n
  _spl_wsgcs_ls "$pub/**" "$d/pub.all" || return 1
  _spl_wsgcs_ls "$stg/**" "$d/stg.all" || return 1
  _spl_wsgcs_manifests "$d/pub.all" "$d/pub.json" || return 1
  _spl_wsgcs_manifests "$d/stg.all" "$d/stg.json" || return 1
  _spl_wsgcs_prefixes "$ws" true "$d" >"$d/053.allow" && _spl_wsgcs_prefixes "$ws" false "$d" >"$d/053.other" ||
    { do_log "FATAL 053: cannot read which exports hold the workspace"; return 1; }
  cat "$d/pub.all" "$d/stg.all" >"$d/053.all"
  _spl_wsgcs_pick "$d/053.allow" "$d/053.all" >"$d/053.del"
  { cat "$d/053.allow" "$d/053.other"; printf '%s\n' "$pub/latest.json#"; } >"$d/053.known"
  n="$(_spl_wsgcs_pick "$d/053.known" "$d/053.all" -v | grep -c '')"
  [[ "$n" == 0 ]] ||
    { do_log "FATAL 053: $n object(s) that no export manifest claims, so whether they hold the workspace is unknown: take them down (do_spl_public_dataset_takedown) or let the bucket's lifecycle rule remove them, then run again"; return 1; }
  SPL_WSGCS_COUNT[053_public]=$(grep -cF "$pub/" "$d/053.del")
  SPL_WSGCS_COUNT[053_staging]=$(grep -cF "$stg/" "$d/053.del")
  SPL_WSGCS_COUNT[053_latest]=0
  grep -qF "$pub/latest.json#" "$d/pub.all" || return 0
  local file
  file="$(spl_pd_gs cat "$pub/latest.json" | jq -er 'select(has("file")) | .file // "none"' 2>/dev/null)" && [[ -n "$file" ]] ||
    { do_log "FATAL 053: latest.json cannot be read: not counted"; return 1; }
  jq -se --arg ws "$ws" --arg f "$file" 'any(.[]; .file == $f and (.workspace_ids | index($ws) != null))' "$d/pub.json" >/dev/null ||
    return 0
  SPL_WSGCS_COUNT[053_latest]=1
}

# _spl_wsgcs_manifests <listing> <out>: every export manifest of a 053 bucket,
# one JSON per line with .at, the prefix it was read from. All of them or a
# failure: each must name its own file, a sha256 and its workspace_ids, and sit
# where the export and the publish put it (candidates/<cand>/, daily/, stable/):
# the delete prefixes are built from that place.
_spl_wsgcs_manifests() {
  local u m
  : >"$2"
  while IFS= read -r u; do
    m="$(spl_pd_gs cat "$u" </dev/null)" && jq -ce --arg at "${u%.manifest.json}" '
      ($at | split("/")) as $p | ($p | last) as $name
      | select(.file == $name + ".sql.gz"
        and (($p[3:-1] | join("/")) | . == "daily" or . == "stable" or . == "candidates/" + ($name | ltrimstr("spool-hub-public-")))
        and (.sha256 | type == "string" and test("^[0-9a-f]{64}$"))
        and (.workspace_ids | type == "array" and length > 0 and all(.[]; type == "string"))) | . + {at: $at}' <<<"$m" >>"$2" 2>/dev/null ||
      { do_log "FATAL 053: an export manifest cannot be read or lists no workspace_ids: not counted"; return 1; }
  done < <(sed -nE 's|^(.*/spool-hub-public-[^/]+\.manifest\.json)#[0-9]+$|\1|p' "$1" | sort -u)
}

# _spl_wsgcs_prefixes <ws> <true|false> <dir>: the object prefixes of the
# exports that hold <ws> (false: of those that do not).
_spl_wsgcs_prefixes() {
  jq -r --arg ws "$1" --argjson want "$2" --arg stg "gs://$SPL_WSGCS_STAGING/" '
    select((.workspace_ids | index($ws) != null) == $want)
    | (if .at | startswith($stg) then (.at | sub("[^/]+$"; "")) else .at + "." end), $stg + "verdicts/" + .sha256 + "/"' \
    "$3/pub.json" "$3/stg.json"
}

# _spl_wsgcs_stores: the keys of SPL_WSGCS_COUNT, in report order.
_spl_wsgcs_stores() {
  echo 050_files 050_tmp 051_edits 052_live 052_noncurrent 053_public 053_staging 053_latest
}

# _spl_wsgcs_report <label>: one line, counts only. Exit 3 when any is not 0.
_spl_wsgcs_report() {
  local s line="" left=0
  for s in $(_spl_wsgcs_stores); do
    line+=" $s=${SPL_WSGCS_COUNT[$s]:?}"
    left=$((left + SPL_WSGCS_COUNT[$s]))
  done
  do_log "INFO GCS $1:$line"
  ((left == 0)) || return 3
}

_spl_wsgcs_inventory() {
  _spl_wsgcs_collect "$@" || return 1
  _spl_wsgcs_report "inventory of $1" || return 0
}

_spl_wsgcs_recount() {
  local s left=""
  _spl_wsgcs_collect "$@" || return 1
  _spl_wsgcs_report "re-count of $1" && return 0
  for s in $(_spl_wsgcs_stores); do ((SPL_WSGCS_COUNT[$s] == 0)) || left+=" $s=${SPL_WSGCS_COUNT[$s]}"; done
  do_log "FATAL objects of $1 are left:$left"
  return 3
}

# _spl_wsgcs_purge <ws> <keys> <dir>: guard every list first, then delete. The
# 053 manifests go last and only once the rest is gone: they are what tells a
# re-run which objects belong to the workspace.
_spl_wsgcs_purge() {
  local ws="$1" keys="$2" d="$3" s dry=1 drc=0
  spl_dry_run || drc=$?
  ((drc < 2)) || return 1
  ((drc == 0)) || dry=0
  _spl_wsgcs_inventory "$ws" "$keys" "$d" || return 1
  for s in 050 051 052 053; do _spl_wsgcs_guard "$ws" "$s" "$d/$s.allow" "$d/$s.del" || return 2; done
  if ((dry)); then
    do_log "OK DRY_RUN nothing was deleted. Re-run with DRY_RUN=0 to delete."
    return 0
  fi
  local rc=0
  _spl_wsgcs_rm "$d/050.del" || rc=1
  _spl_wsgcs_rm "$d/051.del" || rc=1
  if [[ -s "$d/052.del" ]]; then
    # never --recursive on the bucket: that deletes the bucket too (phase 6, terraform)
    gcloud storage rm --all-versions "gs://$SPL_WSGCS_WSDOCS$ws/**" --account="$GCP_ACCOUNT" --quiet >/dev/null 2>&1 || rc=1
  fi
  _spl_wsgcs_purge_exports "$ws" "$d" || rc=1
  ((rc == 0)) || do_log "WARN a delete call failed (its message is not shown, it may name a file): the re-count decides"
  _spl_wsgcs_recount "$ws" "$keys" "$d" || return $?
  do_log "OK every GCS object of $ws is gone (050, 051, 052, 053)"
}

_spl_wsgcs_purge_exports() {
  local ws="$1" d="$2" man='\.manifest\.json#[0-9]+$'
  [[ -s "$d/053.del" ]] || return 0
  ((SPL_WSGCS_COUNT[053_latest] == 0)) || _spl_wsgcs_repoint "$ws" "$d" || return 1
  grep -vE "$man" "$d/053.del" >"$d/053.first"
  grep -E "$man" "$d/053.del" >"$d/053.last"
  _spl_wsgcs_rm "$d/053.first" || return 1
  _spl_wsgcs_ls "gs://$SPL_WSGCS_PUBLIC/**" "$d/053.now" && _spl_wsgcs_ls "gs://$SPL_WSGCS_STAGING/**" "$d/053.now2" || return 1
  cat "$d/053.now2" >>"$d/053.now"
  if _spl_wsgcs_pick "$d/053.allow" "$d/053.now" | grep -vE "$man" >/dev/null; then
    do_log "FATAL 053: export objects are left, so their manifests stay for a re-run"
    return 1
  fi
  _spl_wsgcs_rm "$d/053.last"
}

# _spl_wsgcs_repoint <ws> <dir>: latest.json names the newest daily export
# without <ws> that is still there with three PASS verdicts, else none. Before
# the deletes, so it never names a deleted file.
_spl_wsgcs_repoint() {
  local ws="$1" d="$2" m ptr='{"v":1,"file":null}'
  while IFS= read -r m; do
    printf '%s\n' "$m" >"$d/one.json"
    grep -qF "$(jq -r .at "$d/one.json").sql.gz#" "$d/pub.all" && spl_pd_takedown_good "$d/one.json" || continue
    ptr="$(jq -c '{v: 1, file, object: ("daily/" + .file), manifest: ("daily/" + (.file | sub("\\.sql\\.gz$"; ".manifest.json"))),
      sha256, version, published_at}' "$d/one.json")" || return 1
    break
  done < <(jq -r --arg ws "$ws" --arg p "gs://$SPL_WSGCS_PUBLIC/daily/" \
    'select((.at | startswith($p)) and (.workspace_ids | index($ws) == null)) | .file + "\t" + tojson' "$d/pub.json" | sort -rV | cut -f2-)
  spl_pd_latest_write "$SPL_WSGCS_PUBLIC" "$d" "$ptr"
}

# _spl_wsgcs_rm <url list>: delete by <url>#<generation>, 100 a call. Only ever
# called on a list _spl_wsgcs_guard passed.
_spl_wsgcs_rm() {
  local -a urls=()
  local i rc=0
  mapfile -t urls <"$1"
  for ((i = 0; i < ${#urls[@]}; i += 100)); do
    gcloud storage rm "${urls[@]:i:100}" --account="$GCP_ACCOUNT" --quiet >/dev/null 2>&1 || rc=1
  done
  return "$rc"
}
