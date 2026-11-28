#!/bin/bash
#------------------------------------------------------------------------------
# @description The box reader of the hub's backend errors (spec 162 section
# @description 10.4.3, row T7, SPL-5882): what dies with the hub process or
# @description never reaches it (a crash, an out-of-memory kill, a failed
# @description start, a Cloud Run 5xx, a Go fatal) is only in Cloud Logging;
# @description this action reads one window of the hub service's lines there
# @description and sends them, classified, grouped and redacted by `spool
# @description evlog put`, to the ENV hub's System log in ONE frame. Raw lines
# @description never leave the box.
# @description The identity is the env's read-only reader SA (owner poll
# @description 00d28227 Q1 B, cnf env.gcp.evlog_reader_sa_id, step 071, role
# @description roles/logging.viewer only), from its key
# @description $HOME/.gcp/.<org>/key-<project>-evlog-reader.json, activated in
# @description a throwaway CLOUDSDK_CONFIG (do_gcp_pin_account), --account on
# @description the call. NO fallback to the per-env project SA key or to an
# @description ACCOUNT / GCP_ACCOUNT of the caller: a box without the reader
# @description key exits 3 naming it and calls no gcloud.
# @description The window: from the hub's cursor (`spool evlog cursor`) to now
# @description minus 2 min (Cloud Logging's ingest lag), at most
# @description EVLOG_MAX_WINDOW_H hours; no cursor yet = one hour back. The put
# @description is a compare-and-set on the cursor's gen: a box that lost the
# @description window to another box prints one SKIP line and exits 0.
# @description DRY_RUN=1 (default) talks to no hub: the window is EVLOG_FROM
# @description (default one hour back) to now minus 2 min, and the groups the
# @description put would send are printed (`spool evlog put --dry-run`).
# @description EVLOG_RAW_OUT=<file> (dry run only) also keeps the raw gcloud
# @description JSON in that file, mode 600: the fixtures of rules 3 and 5 (R5).
# @description The box cron row `evlog-read` runs it through
# @description src/bash/scripts/evlog-read-cron.sh, which reads cnf
# @description env.box.evlog_reader: off unless `enabled`, only on the boxes it
# @description lists, DRY_RUN=0 for each env of `envs`.
# @param ENV (required) - dev or prd: the project read and the hub written
# @param DRY_RUN (optional) - 1 (default): read and print, send nothing; 0: send the put
# @param EVLOG_MAX_WINDOW_H (optional) - 1..24, default 24: the longest window one run reads
# @param EVLOG_FROM (optional) - RFC 3339 start of a dry run's window, default one hour back
# @param EVLOG_RAW_OUT (optional) - a file the dry run writes the raw gcloud JSON to, mode 600
# @param EVLOG_MAX_ENTRIES (optional) - default 50000: a read that hits it sends nothing (shorten the window)
# @param EVLOG_TENANT (optional) - the operator workspace, default SPOOL_FLEET_TENANT of box.env, else LEASE_TENANT
# @param EVLOG_SPOOL (optional) - the spool binary, default this state root's (spl_host_spool)
# @example ENV=dev ./run -a do_spl_evlog_read
# @example ENV=dev DRY_RUN=0 ./run -a do_spl_evlog_read
#------------------------------------------------------------------------------

do_spl_evlog_read() {
  local dry="${DRY_RUN:-1}" maxh="${EVLOG_MAX_WINDOW_H:-24}" spool from to gen raw out rc
  spl_require_cloud_env || return 2
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 2; }
  [[ "$maxh" =~ ^[0-9]+$ ]] && (( maxh >= 1 && maxh <= 24 )) ||
    { do_log "FATAL EVLOG_MAX_WINDOW_H must be 1..24, got: '$maxh'"; return 2; }
  do_require_bin jq yq || return 1
  do_spl_desk_cnf || return 1
  spl_evlog_read_key || return $?
  spool="$(spl_evlog_read_spool)" || return 1
  if [[ "$dry" == 1 ]]; then
    gen=0 from="${EVLOG_FROM:-$(spl_evlog_read_ts "$(( $(spl_evlog_read_now) - 3600 ))")}"
  else
    spl_evlog_read_hub_env || return 1
    spl_evlog_read_cursor "$spool" || return 1
    gen="$EVLOG_GEN" from="$EVLOG_READ_UNTIL"
  fi
  to="$(spl_evlog_read_window_end "$from" "$maxh")" || return 1
  [[ -n "$to" ]] || { do_log "OK $ENV nothing to read: the window start $from is within 2 min of now"; return 0; }
  raw="$(umask 077 && mktemp)" || return 1
  spl_evlog_read_gcloud "$EVLOG_KEY" "$EVLOG_SA" "$from" "$to" >"$raw" || { rm -f "$raw"; return 1; }
  if [[ "$dry" == 1 ]]; then
    spl_evlog_read_dry "$spool" "$raw" "$from" "$to"; rc=$?
    rm -f "$raw"; return "$rc"
  fi
  out="$(EVLOG_SPOOL_ENV=1 spl_evlog_read_spool_run "$spool" evlog put --env "$ENV" --from "$from" --to "$to" --gen "$gen" <"$raw" 2>&1)"; rc=$?
  rm -f "$raw"
  spl_evlog_read_put_result "$rc" "$out" "$from" "$to"
}

# spl_evlog_read_key: EVLOG_KEY = the reader key of ENV on this box and
# EVLOG_SA = the reader SA it must hold, else exit 3 naming the key. Never
# the project SA key (do_gcp_sa_key_file's default), never ACCOUNT or
# GCP_ACCOUNT: Q1 B, C45.
spl_evlog_read_key() {
  local project="${SPL_PROJECT:-}" sa_id email
  [[ "$project" =~ ^[a-z][a-z0-9-]+-(dev|prd)$ ]] || { do_log "FATAL the $ENV cnf names no gcp project: '$project'"; return 1; }
  sa_id="$(yq -r '.env.gcp.evlog_reader_sa_id // ""' "$SPL_CNF")"
  [[ "$sa_id" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || { do_log "FATAL cnf env.gcp.evlog_reader_sa_id is not a service account id: '$sa_id'"; return 1; }
  EVLOG_SA="$sa_id@$project.iam.gserviceaccount.com"
  EVLOG_KEY="${HOME:?}/.gcp/.${project%%-*}/key-$project-evlog-reader.json"
  if [[ ! -r "$EVLOG_KEY" ]]; then
    do_log "FATAL no event-log reader key on this box: $EVLOG_KEY (the key of $EVLOG_SA, minted by ENV=$ENV DRY_RUN=0 ./run -a do_gcp_evlog_reader_key on the owner's go); the project SA key is never used for this read: nothing read, nothing sent"
    return 3
  fi
  email="$(do_gcp_sa_key_email "$EVLOG_KEY")" || { do_log "FATAL $EVLOG_KEY is not a service account key (no client_email): nothing read, nothing sent"; return 3; }
  [[ "$email" == "$EVLOG_SA" ]] ||
    { do_log "FATAL $EVLOG_KEY is a key of $email, not of the reader SA $EVLOG_SA: nothing read, nothing sent"; return 3; }
  export EVLOG_KEY EVLOG_SA
}

# spl_evlog_read_spool: the spool binary that carries `evlog` (the R2 rule):
# EVLOG_SPOOL, else this state root's (spl_host_spool). One without the verb
# is refused with the rebuild to ask for.
spl_evlog_read_spool() {
  local b="${EVLOG_SPOOL:-}" usage
  if [[ -z "$b" ]]; then
    spl_host_spool >&2 || return 1
    b="$SPL_SPOOL"
  fi
  [[ -x "$b" ]] || { do_log "FATAL no spool binary at '$b'" >&2; return 1; }
  usage="$("$b" evlog 2>&1)"  # the usage line, exit 1 by design
  [[ "$usage" == *'spool evlog cursor'* ]] ||
    { do_log "FATAL $b has no 'evlog' verb (spec 162 R2): rebuild it from a tree with row T6 (SPL_SPOOL_REBUILD=1)" >&2; return 1; }
  printf '%s' "$b"
}

# spl_evlog_read_hub_env: the desk this box talks to the ENV hub through, in
# the operator workspace: EVLOG_TENANT, else SPOOL_FLEET_TENANT of box.env,
# else LEASE_TENANT of the dispatch lease.conf; the desk id is the box's
# (spl_desk_box_default). Sets EVLOG_DESK, EVLOG_BOX, EVLOG_TENANT.
spl_evlog_read_hub_env() {
  local t="${EVLOG_TENANT:-}" f="${SPOOL_ROOT:-/var/spool-hub}/dispatch/lease.conf" d rc
  [[ -n "$t" ]] || t="$(spl_box_key SPOOL_FLEET_TENANT)"
  [[ -n "$t" || ! -r "$f" ]] || t="$(sed -n 's/^LEASE_TENANT=\([a-z0-9][a-z0-9-]*\)$/\1/p' "$f" | tail -n 1)"
  [[ "$t" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] ||
    { do_log "FATAL no operator workspace: set EVLOG_TENANT (or SPOOL_FLEET_TENANT in box.env)"; return 1; }
  EVLOG_TENANT="$t" EVLOG_BOX="$(spl_desk_box_default)"
  d="$(spl_desk_dir "$t" "$EVLOG_BOX" "$ENV")"; rc=$?
  (( rc == 3 )) && return 1
  [[ $rc -eq 0 && -s "$d/pinned" ]] ||
    { do_log "FATAL $EVLOG_BOX is not pinned in $t on $ENV ($d): the reader talks to the hub through that desk (do_spl_desk_up)"; return 1; }
  [[ -n "${SPL_HUB_URL:-}" ]] || { do_log "FATAL no $ENV hub URL (do_spl_desk_cnf set no SPL_HUB_URL)"; return 1; }
  EVLOG_DESK="$d"
}

# spl_evlog_read_spool_run <spool> <args...>: the spool CLI; with
# EVLOG_SPOOL_ENV=1 in hub mode as this box's desk in the operator workspace.
spl_evlog_read_spool_run() {
  local b="$1"; shift
  if [[ "${EVLOG_SPOOL_ENV:-0}" == 1 ]]; then
    SPOOL_ROOT="$EVLOG_DESK/spool" SPOOL_KEYS_DIR="$EVLOG_DESK/keys" SPOOL_BOX_ID="$EVLOG_BOX" \
      SPOOL_HUB_URL="$SPL_HUB_URL" SPOOL_TENANT="$EVLOG_TENANT" "$b" "$@"
  else
    "$b" "$@"
  fi
}

# spl_evlog_read_cursor <spool>: EVLOG_READ_UNTIL and EVLOG_GEN from the hub
# (`spool evlog cursor`); no cursor yet (gen 0) = one hour back.
spl_evlog_read_cursor() {
  local out ru gen
  out="$(EVLOG_SPOOL_ENV=1 spl_evlog_read_spool_run "$1" evlog cursor --env "$ENV" 2>&1)" ||
    { do_log "FATAL the $ENV hub cursor was not read: $(tail -n 1 <<<"$out")"; return 1; }
  ru="$(jq -r '.read_until // ""' <<<"$out" 2>/dev/null)" gen="$(jq -r '.gen // ""' <<<"$out" 2>/dev/null)"
  [[ "$gen" =~ ^[0-9]+$ && -n "$ru" ]] || { do_log "FATAL the $ENV hub cursor is not {read_until, gen}: $out"; return 1; }
  if [[ "$gen" == 0 ]]; then
    ru="$(spl_evlog_read_ts "$(( $(spl_evlog_read_now) - 3600 ))")"
    do_log "INFO $ENV no reader cursor yet: the first window starts one hour back ($ru)"
  fi
  EVLOG_READ_UNTIL="$ru" EVLOG_GEN="$gen"
}

# spl_evlog_read_now: epoch seconds; EVLOG_NOW (RFC 3339) pins it in tests.
spl_evlog_read_now() {
  if [[ -n "${EVLOG_NOW:-}" ]]; then date -u -d "$EVLOG_NOW" +%s; else date -u +%s; fi
}

# spl_evlog_read_ts <epoch>: RFC 3339 UTC, seconds.
spl_evlog_read_ts() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }

# spl_evlog_read_window_end <from> <max h>: min(now - 2 min, from + max h),
# or nothing when that is not after from.
spl_evlog_read_window_end() {
  local f end cap
  f="$(date -u -d "$1" +%s 2>/dev/null)" || { do_log "FATAL the window start is not a time: '$1'" >&2; return 1; }
  end=$(( $(spl_evlog_read_now) - 120 )) cap=$(( f + $2 * 3600 ))
  (( end > cap )) && end="$cap"
  (( end > f )) || return 0
  spl_evlog_read_ts "$end"
}

# spl_evlog_read_gcloud <key> <sa> <from> <to>: the window's entries, gcloud
# JSON on stdout, read as the reader SA in a throwaway gcloud config (a
# subshell: the caller's ACCOUNT, GCP_ACCOUNT and CLOUDSDK_CONFIG are kept).
spl_evlog_read_gcloud() {
  local key="$1" sa="$2" from="$3" to="$4" svc filter out lim="${EVLOG_MAX_ENTRIES:-50000}" n
  svc="$(yq -r '.env.hub.service_name // ""' "$SPL_CNF")"
  [[ "$svc" =~ ^[a-z][a-z0-9-]+$ ]] || { do_log "FATAL cnf env.hub.service_name is not a service name: '$svc'" >&2; return 1; }
  [[ "$lim" =~ ^[1-9][0-9]*$ ]] || { do_log "FATAL EVLOG_MAX_ENTRIES must be a positive number, got: '$lim'" >&2; return 1; }
  filter="resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"$svc\" AND timestamp>=\"$from\" AND timestamp<\"$to\" AND (severity>=ERROR OR log_id(\"run.googleapis.com/varlog/system\") OR httpRequest.status>=500)"
  (
    unset ACCOUNT GCP_ACCOUNT
    export GCP_SA_KEY_FILE="$key"
    do_gcp_pin_account >&2 || exit 1
    [[ "$GCP_ACCOUNT" == "$sa" ]] || { do_log "FATAL the pinned identity is $GCP_ACCOUNT, not the reader SA $sa: nothing read" >&2; exit 1; }
    out="$(gcloud logging read "$filter" --project="$SPL_PROJECT" --format=json --order=asc --limit="$lim" \
      --account="$GCP_ACCOUNT" --quiet </dev/null)" ||
      { do_log "FATAL gcloud logging read failed for $SPL_PROJECT as $GCP_ACCOUNT: nothing sent" >&2; exit 1; }
    n="$(jq 'length' <<<"${out:-[]}" 2>/dev/null)" || { do_log "FATAL gcloud did not answer a JSON array: nothing sent" >&2; exit 1; }
    (( n < lim )) || { do_log "FATAL $n entries in [$from, $to) hit EVLOG_MAX_ENTRIES=$lim: nothing sent, shorten the window (EVLOG_MAX_WINDOW_H)" >&2; exit 1; }
    do_log "INFO $ENV read $n entries of $svc in [$from, $to) as $GCP_ACCOUNT" >&2
    printf '%s\n' "${out:-[]}"
  )
}

# spl_evlog_read_dry <spool> <raw> <from> <to>: the groups the put would
# send, and the raw JSON kept in EVLOG_RAW_OUT when it is set.
spl_evlog_read_dry() {
  local out n
  out="$(spl_evlog_read_spool_run "$1" evlog put --env "$ENV" --from "$3" --to "$4" --gen 0 --dry-run <"$2" 2>&1)" ||
    { do_log "FATAL spool evlog put --dry-run failed: $(tail -n 1 <<<"$out")"; return 1; }
  n="$(jq '.groups | length' <<<"$out" 2>/dev/null)" || { do_log "FATAL the dry put is not a frame body: $out"; return 1; }
  jq -r '.groups[] | "GROUP \(.kind) n=\(.n) fp=\(.fingerprint) \(.message)"' <<<"$out"
  if [[ -n "${EVLOG_RAW_OUT:-}" ]]; then
    ( umask 077 && cp "$2" "$EVLOG_RAW_OUT" ) && chmod 600 "$EVLOG_RAW_OUT" && do_log "INFO the raw entries are in $EVLOG_RAW_OUT (mode 600)"
  fi
  do_log "OK DRY_RUN $ENV $n group(s) in [$3, $4); no frame sent"
}

# spl_evlog_read_put_result <rc> <out> <from> <to>: a won put says the new
# cursor; a lost one (another box read the window) passes the SKIP line on.
spl_evlog_read_put_result() {
  local rc="$1" out="$2"
  if [[ "$rc" == 0 ]] && grep -q '^SKIP cursor_moved' <<<"$out"; then
    do_log "SKIP cursor_moved: another box read $ENV [$3, $4) first; nothing written"
    return 0
  fi
  [[ "$rc" == 0 ]] || { do_log "FATAL the $ENV put failed (cursor unchanged): $(tail -n 1 <<<"$out")"; return 1; }
  do_log "OK $ENV put [$3, $4): cursor gen $(jq -r '.gen // ""' <<<"$out" 2>/dev/null), read_until $(jq -r '.read_until // ""' <<<"$out" 2>/dev/null)"
}
