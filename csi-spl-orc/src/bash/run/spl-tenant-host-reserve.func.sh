#!/bin/bash
#------------------------------------------------------------------------------
# @description Spec 158 H4 (10.4 item 1, owner scope change of 2026-11-24): a
# @description new hidden workspace gets its private-overlay placeholder with no
# @description person, minutes after the create in the WUI. Runs only on the
# @description overlay's master box (SPL_PRIVATE_MASTER_BOX, default sat; any
# @description other box is refused, it pulls instead), from a cron every
# @description minute (do_spl_private_overlay_install_cron). One pass:
# @description   1. read the open tenant_hosts rows of each env (RESERVE_ENVS)
# @description      as the env SA, with the reconcile's own filters: pending
# @description      or failed, not unpaid, not suspended / archived, not an
# @description      e2e* slug, not the apex, not named under a tenant key of
# @description      any cnf file (spl_thr_cnf_names: the slug is public,
# @description      SPL-8318; each such row is named in one INFO line, and
# @description      an absent all.env.yaml or an empty cnf file reads nothing
# @description      in that env, the run red, SPL-8460)
# @description   2. each such row with no placeholder: spl_private_add under
# @description      its lock, the line stamped `# reserved <ts>`. A slug that is
# @description      a word in the tracked tree is refused with one WARN line
# @description      (spl_private_tree_word): the hygiene gate would go red
# @description   3. a reservation not yet published (this run's or an earlier
# @description      run's that failed after the add, <state>/unpublished):
# @description      do_spl_private_overlay_sync (the box's other user), then
# @description      `gh secret set SPL_PRIVATE_CNF_YAML` from stdin, then the
# @description      secret's updated_at is read back and must be this run's
# @description   4. the reserved rows' detail: `placeholder reserved <ts>`
# @description   5. a reserved row past HOST_RESERVE_HOLD (the other boxes
# @description      have pulled it) dispatches workflow 40 for its env once,
# @description      so the host is built now, not at the next 15-minute
# @description      schedule (which stays the backstop); a refused dispatch
# @description      only warns
# @description The token is the box's GitHub credential (gh_box_token_read:
# @description the ALL_CSI_GITHUB_TOKEN line of $HOME/.github/.csi/crs, spec
# @description 158 OD2: secrets write, + actions write for step 5);
# @description RESERVE_GH_TOKEN_FILE, a file of the same form, overrides it.
# @description The file must be mode 600 or 400, no symlink, not empty. gh gets
# @description the parsed token in its environment, never argv or a log. No log
# @description line names a hidden slug: counts and placeholders only. Dry run
# @description unless DRY_RUN=0: it reads the rows and says what it would do.
# @description SPL-9691: a tick starts no gcloud while the env's DB login (the
# @description DSN and an access token, read as the env SA) is held: in memory,
# @description in a 0700 directory of this user in /dev/shm, never <state>, which
# @description the box backup packs. A failed read or write on a held login
# @description reads it again and runs once more. Only under the gcp provider.
# @param RESERVE_GH_TOKEN_FILE (optional) - overrides the box credential file (same ALL_CSI_GITHUB_TOKEN= form); read with DRY_RUN=0
# @param RESERVE_ENVS (optional) - the envs read, default "dev prd"
# @param RESERVE_GH_REPO (optional) - owner/repo, default from git remote origin
# @param RESERVE_STATE_DIR (optional) - default <var>/<org>/<app>/tenant-host-reserve
# @param RESERVE_CACHE_TTL (optional) - seconds a DB login is held, default 1800, at most 3000 (the token lives 3600), 0 holds and uses none
# @param RESERVE_SHM_DIR (optional, tests) - the parent of the login directory, default /dev/shm
# @param HOST_RESERVE_HOLD (optional) - minutes before the dispatch, default 5 (as the reconcile)
# @param SPL_PRIVATE_MASTER_BOX (optional) - default sat
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_tenant_host_reserve
# @example DRY_RUN=0 ./run -a do_spl_tenant_host_reserve
#------------------------------------------------------------------------------
do_spl_tenant_host_reserve() {
  do_require_bin yq psql flock gh || return 1
  local dry=1 master="${SPL_PRIVATE_MASTER_BOX:-sat}" here state repo tok_file="" tmp rc=0 e
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  here="$(spl_desk_box_default)"
  [[ "$here" == "$master" ]] ||
    { do_log "FATAL this box ($here) does not hold the master private overlay (box $master): it reserves nothing. Here the overlay is pulled: cd csi-spl-orc && DRY_RUN=0 FROM_BOX=$master ./run -a do_spl_private_overlay_pull"; return 1; }
  spl_th_private_lib && spl_private_require || return 1
  if (( ! dry )); then tok_file="$(spl_thr_token_file)" || return 1; fi
  repo="$(spl_thr_repo)" || return 1
  state="${RESERVE_STATE_DIR:-}"
  [[ -n "$state" ]] || spl_var_app_subdir state tenant-host-reserve ||
    { do_log "FATAL cannot derive the reserve state dir (no tree for spl_run_paths): set RESERVE_STATE_DIR"; return 1; }
  mkdir -p "$state" || { do_log "FATAL cannot create $state"; return 1; }
  exec {SPL_THR_LOCK_FD}>"$state/reserve.lock" || return 1
  flock -n "$SPL_THR_LOCK_FD" || { do_log "INFO another reserve run holds $state/reserve.lock: this one does nothing"; return 0; }
  tmp="$(mktemp -d)" || return 1
  local envs="${RESERVE_ENVS:-dev prd}"
  for e in $envs; do
    [[ "$e" == dev || "$e" == prd ]] || { do_log "FATAL RESERVE_ENVS lists '$e': dev and prd only"; rm -rf "$tmp"; return 1; }
    ( export ENV="$e"; spl_thr_env_read "$tmp" ) || { do_log "WARN $e: open rows not read, nothing reserved there this run"; rc=1; }
  done
  spl_thr_reserve_all "$tmp" "$dry" "$envs" "$state" || { rm -rf "$tmp"; return 1; }
  local pub=0
  spl_thr_publish "$state" "$dry" "$repo" "$tok_file" "$tmp" || { rm -rf "$tmp"; return 1; }
  [[ -f "$tmp/published" ]] && pub=1
  for e in $envs; do
    [[ -f "$tmp/rows.$e" ]] || continue
    if (( ! dry && pub )); then ( export ENV="$e"; spl_thr_mark "$tmp" ) || rc=1; fi
    spl_thr_dispatch "$state" "$tmp" "$e" "$dry" "$repo" "$tok_file"
  done
  rm -rf "$tmp"
  (( rc == 0 )) && do_log "OK tenant host reserve pass done ($envs)"
  return "$rc"
}

# spl_thr_token_file -> the token file: RESERVE_GH_TOKEN_FILE when set, else
# the box credential (gh_box_token_file). It must be a readable, non-empty
# file closed to its group and other users (mode 600 or 400), no symlink, with
# an ALL_CSI_GITHUB_TOKEN line; FATAL naming what is missing (spec 158 OD2:
# nothing here asks for or stores a token)
spl_thr_token_file() {
  local f="${RESERVE_GH_TOKEN_FILE:-}" src=RESERVE_GH_TOKEN_FILE
  [[ -n "$f" ]] || { f="$(gh_box_token_file)"; src="the box GitHub credential"; }
  [[ -r "$f" && -s "$f" && ! -L "$f" ]] || { do_log "FATAL $src $f is missing, empty, unreadable or a symlink (spec 158 OD2). Nothing reserved" >&2; return 1; }
  [[ "$(stat -c %a "$f")" =~ ^[46]00$ ]] || { do_log "FATAL $src $f is open to its group or other users (mode $(stat -c %a "$f"), 600 or 400 only): chmod 600 it. Nothing reserved" >&2; return 1; }
  GH_BOX_TOKEN_FILE="$f" gh_box_token_read >/dev/null || { do_log "FATAL $src $f holds no token. Nothing reserved" >&2; return 1; }
  printf '%s\n' "$f"
}

# spl_thr_repo -> owner/repo: RESERVE_GH_REPO, else the origin remote's path
spl_thr_repo() {
  local r="${RESERVE_GH_REPO:-$(git -C "$APP_PATH" remote get-url origin 2>/dev/null | sed -E 's#^.*github\.com[:/]##; s#\.git$##')}"
  [[ "$r" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || { do_log "FATAL no owner/repo for the secret (RESERVE_GH_REPO, or a github origin remote), got '$r'" >&2; return 1; }
  printf '%s\n' "$r"
}

# spl_thr_gh <token file> <gh args...>: gh with the file's parsed token in its
# environment only, never the whole file
spl_thr_gh() {
  local f="$1" tok; shift
  tok="$(GH_BOX_TOKEN_FILE="$f" gh_box_token_read)" || return 1
  GH_TOKEN="$tok" GH_PROMPT_DISABLED=1 gh "$@"
}

# spl_thr_env_read <tmp> (in a subshell with ENV set): the env's open rows to
# <tmp>/rows.<env>, and the slugs that need a placeholder to <tmp>/cand.<env>.
# A failed read logs a fixed line and its rc only: psql / proxy text may name a
# hidden slug, and this runs from cron
spl_thr_env_read() {
  local tmp="$1" cnf rows tag t st bill act age rrc=0
  do_spl_cloud_cnf || return 1
  cnf="$(spl_th_cnf_file)" || return 1
  spl_thr_cnf_names "${cnf%/*}" >"$tmp/named.$ENV" || { do_log "WARN $ENV: the cnf files do not read (${cnf%/*}): which slugs are public is unknown"; return 1; }
  spl_thr_proxy "$tmp/raw.$ENV" _spl_th_open_rows 2>/dev/null || rrc=$?
  rows="$(cat "$tmp/raw.$ENV" 2>/dev/null)"; rm -f "$tmp/raw.$ENV"
  (( rrc == 0 )) || { do_log "WARN $ENV: the open rows read failed (rc $rrc; its output withheld, it may name a hidden slug)"; return 1; }
  : >"$tmp/cand.$ENV"
  local -a pub=()
  while read -r tag t st bill act age; do
    [[ "$tag" == row && -n "$t" ]] || continue
    printf '%s %s %s %s %s\n' "$t" "$st" "$bill" "$act" "$age" >>"$tmp/rows.$ENV"
    spl_thr_open_paid "$st" "$bill" "$act" "$t" || continue
    spl_th_is_apex "$cnf" "$t" && continue
    grep -qxF -- "$t" "$tmp/named.$ENV" && { spl_th_new_hidden "$t" && pub+=("$t"); continue; }
    spl_th_new_hidden "$t" && printf '%s\n' "$t" >>"$tmp/cand.$ENV"
  done <<<"$rows"
  # SPL-8460 N2: a skip is said, never silent. The slug stands under a tenant
  # key of the public cnf, so it is public and may be named
  (( ${#pub[@]} == 0 )) || do_log "INFO $ENV: ${#pub[@]} open row(s) named in the cnf, public, not reserved: ${pub[*]} (workflow 40 reports each as pending provision until it is provisioned with TENANT_VISIBLE=1)"
  touch "$tmp/rows.$ENV"
}

# spl_thr_now -> epoch seconds (a test replaces it: a fake clock)
spl_thr_now() { date -u +%s; }

# spl_thr_ttl -> RESERVE_CACHE_TTL read as decimal, at most 3000; no number: 1800
spl_thr_ttl() {
  local t=1800
  [[ "${RESERVE_CACHE_TTL:-}" =~ ^0*([0-9]+)$ ]] && t="${BASH_REMATCH[1]}"
  (( ${#t} <= 4 && t <= 3000 )) || t=3000
  printf '%s' "$t"
}

# spl_thr_owner_only <path> <ls mode>: ours, that type and mode, no ACL (ls: +)
spl_thr_owner_only() { [[ -O "$1" && "$(LC_ALL=C ls -ld -- "$1" 2>/dev/null)" == "$2"[.\ ]* ]]; }

# spl_thr_login_dir -> this user's directory for the held logins, in memory; 1
# when it cannot be had or is a symlink, not ours, not 0700 or carries an ACL
spl_thr_login_dir() {
  local p="${RESERVE_SHM_DIR:-/dev/shm}" d
  [[ -n "${RESERVE_SHM_DIR:-}" || "$(stat -f -c %T "$p" 2>/dev/null)" == tmpfs ]] || return 1
  d="$p/spl-thr-login-$EUID"
  mkdir -m 0700 "$d" 2>/dev/null && { setfacl -b -k "$d"; chmod 0700 "$d"; } 2>/dev/null
  spl_thr_owner_only "$d" drwx------ && printf '%s' "$d"
}

# spl_thr_proxy <out> <cmd...> (subshell, ENV set, after do_spl_cloud_cnf):
# spl_via_proxy <cmd...>, its stdout to <out>. Under gcp it runs on the env's
# held login; none held, or the held run failed (for any reason: its text is
# withheld, it may name a hidden slug), the login is read again first
spl_thr_proxy() {
  local out="$1" d f="" rc=0; shift
  if [[ "$(do_spl_cloud_provider 2>/dev/null)" != gcp ]]; then
    do_gcp_pin_account "$SPL_CNF" || return 1
    spl_via_proxy "$@" >"$out"; return
  fi
  d="$(spl_thr_login_dir)" && f="$d/login.$ENV"
  if [[ -n "$f" && "$(spl_thr_ttl)" != 0 ]] && spl_thr_login_load "$f"; then
    spl_thr_login_run "$@" >"$out" && return 0 || rc=$?
    rm -f "$f"
    do_log "INFO $ENV: the held DB login failed (rc $rc): read again once, then retried"
  fi
  spl_thr_login_fill "$f" || return 1
  spl_thr_login_run "$@" >"$out"
}

# spl_thr_login_load <file>: the held login into SPL_THR_DSN, SPL_THR_TOK and
# GCP_ACCOUNT; 1 when absent, malformed, not owner-only, expired, or expiring
# later than the longest TTL allows (the clock went back)
spl_thr_login_load() {
  local f="$1" exp acct tok dsn now
  spl_thr_owner_only "$f" -rw------- || return 1
  { IFS= read -r exp && IFS= read -r acct && IFS= read -r tok && IFS= read -r dsn; } <"$f" || return 1
  now="$(spl_thr_now)"
  [[ "$exp" =~ ^[1-9][0-9]{0,11}$ && -n "$acct" && -n "$tok" && -n "$dsn" ]] && (( exp > now && exp <= now + 3000 )) || return 1
  SPL_THR_DSN="$dsn" SPL_THR_TOK="$tok" GCP_ACCOUNT="$acct"
}

# spl_thr_login_fill <file, or empty: hold nothing>: as the env SA, the DSN
# secret and a fresh access token (it lives 3600 s) into SPL_THR_*, held in
# <file> for spl_thr_ttl seconds: a new mktemp file, renamed
spl_thr_login_fill() {
  local f="$1" ttl dsn tok
  ttl="$(spl_thr_ttl)"
  do_gcp_pin_account "$SPL_CNF" || return 1
  dsn="$(spl_read_dsn)"
  [[ -n "$dsn" ]] || { do_log "FATAL cannot read $SPL_DSN_SECRET in $SPL_PROJECT as $GCP_ACCOUNT"; return 1; }
  tok="$(gcloud auth print-access-token --account="$GCP_ACCOUNT" 2>/dev/null)"
  [[ -n "$tok" ]] || { do_log "FATAL no access token for $GCP_ACCOUNT"; return 1; }
  SPL_THR_DSN="$dsn" SPL_THR_TOK="$tok"
  [[ -z "$f" ]] || rm -f "$f" "$f".*  # an old login, a killed run's part
  (( ttl > 0 )) || return 0
  ( [[ -n "$f" ]] && n="$(mktemp "$f.XXXXXX")" && spl_thr_owner_only "$n" -rw------- &&
    printf '%s\n' "$(( $(spl_thr_now) + ttl ))" "$GCP_ACCOUNT" "$tok" "$dsn" >"$n" && mv -fT "$n" "$f" ) 2>/dev/null ||
    { [[ -z "$f" ]] || rm -f "$f".*; do_log "WARN $ENV: the DB login is not held (no owner-only directory in memory): the next tick reads it again"; }
}

# spl_thr_login_run <cmd...>: spl_via_proxy <cmd...> on SPL_THR_*: in this
# subshell only, the DSN read and the proxy's token mint answer from them. No
# other gcloud call is on that path: one would fail here, never run unpinned
spl_thr_login_run() {
  (
    spl_read_dsn() { printf '%s' "$SPL_THR_DSN"; }
    gcloud() { [[ "${1-} ${2-}" == "auth print-access-token" ]] || return 1; printf '%s\n' "$SPL_THR_TOK"; }
    spl_via_proxy "$@"
  )
}

# spl_thr_cnf_names <cnf dir> -> the workspace slugs its *.env.yaml files
# name, one per line: each value, list item, comma separated item or map key
# under a TENANT KEY, a map key whose name ends in tenant(s), workspace(s) or
# workspace_ids (case ignored: mapped_tenants, docs.repo_export_tenants,
# SPOOL_HUB_TAX_WORKSPACE, public_dataset.workspace_ids). A slug in here is
# public already. SPL-8318: only the env file's mapped_tenants and 052
# workspaces were read, so a workspace named in all.env.yaml was hidden.
# SPL-8460 N2: any scalar of any key matched (a prefix, an org name, a word),
# so a hidden workspace that shares a value with an unrelated key was never
# reserved; a number or true / false never names one. N1: non-zero and a
# FATAL line, never a partial list, when all.env.yaml is absent, or a file
# is empty, is not a map or does not parse
spl_thr_cnf_names() {
  local d="$1" f out all="" rx='(?i)(^|_)(tenants?|workspaces?|workspace_ids)$'
  [[ -f "$d/all.env.yaml" ]] || { do_log "FATAL $d/all.env.yaml is absent: the shared cnf names public workspaces, none is known (SPL-8460)" >&2; return 1; }
  for f in "$d"/*.env.yaml; do
    [[ -s "$f" && "$(yq -r 'tag' "$f" 2>/dev/null)" == '!!map' ]] ||
      { do_log "FATAL $f is empty, not a map or does not parse: which workspaces are public is unknown (SPL-8460)" >&2; return 1; }
    out="$(RX="$rx" yq -r '.. | select((kind == "scalar" or kind == "map") and (path | map(select(tag == "!!str")) | length) > 0)
      | select(path | map(select(tag == "!!str")) | .[length - 1] | test(strenv(RX)))
      | (select(kind == "scalar"), (select(kind == "map") | keys | .[]))' "$f" 2>/dev/null)" ||
      { do_log "FATAL $f does not read with yq: which workspaces are public is unknown (SPL-8460)" >&2; return 1; }
    all+="$out"$'\n'
  done
  # no name at all is a valid answer, not a failure: grep's rc 1 is absorbed
  tr ',' '\n' <<<"$all" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g' |
    { grep -xE '[a-z0-9][a-z0-9-]{0,31}' || :; } | { grep -E '[a-z]' || :; } | { grep -vxE 'true|false|null' || :; } | sort -u
}

# spl_thr_word_filter <tmp> <env>: drops from <tmp>/cand.<env> each slug that
# is a word in the tracked tree, with one WARN (counts only) for the env: it
# holds up no other row and publishes nothing. Non-zero when the tree cannot
# be searched
spl_thr_word_filter() {
  local tmp="$1" e="$2" t hits n=0 files=0 wrc
  : >"$tmp/keep.$e"
  while read -r t; do
    wrc=0; hits="$(spl_private_tree_word "$t")" || wrc=$?
    case "$wrc" in
      0) n=$((n + 1)); files=$((files + hits)) ;;
      1) printf '%s\n' "$t" >>"$tmp/keep.$e" ;;
      *) return 1 ;;
    esac
  done < <(sort -u "$tmp/cand.$e")
  mv -f "$tmp/keep.$e" "$tmp/cand.$e"
  (( n == 0 )) || do_log "WARN $e: $n new workspace(s) not reserved: the name is a word in $files tracked file(s), the hygiene gate would fail on each (SPL-8318). A person decides: TENANT_VISIBLE=1 (public), or list it under forms_only: in the overlay (hidden)"
}

# spl_thr_open_paid <status> <billing> <active> <slug>: the reconcile would add
# this row (pending / failed, paid, on, a valid non-e2e slug)
spl_thr_open_paid() {
  [[ "$1" == pending || "$1" == failed ]] && [[ "$2" != unpaid && "$3" == on && "$4" != e2e* ]] &&
    [[ "$4" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]]
}

# spl_thr_reserve_all <tmp> <dry> <envs> <state>: each candidate gets its
# stamped placeholder (spl_private_add, under the overlay lock), and
# <state>/unpublished is touched BEFORE the add, so a run that dies after it
# still publishes next time. The dry run counts them.
spl_thr_reserve_all() {
  local tmp="$1" dry="$2" envs="$3" state="$4" e t tok n ts
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  : >"$tmp/reserved"
  for e in $envs; do
    [[ -s "$tmp/cand.$e" ]] || continue
    spl_thr_word_filter "$tmp" "$e" || return 1
    [[ -s "$tmp/cand.$e" ]] || continue
    n="$(sort -u "$tmp/cand.$e" | wc -l)"
    if (( dry )); then do_log "INFO DRY_RUN $e: would reserve a placeholder for $n new hidden workspace(s)"; continue; fi
    while read -r t; do
      touch "$state/unpublished" || return 1
      tok="$(spl_private_add "$t" "reserved $ts")" || { do_log "FATAL $e: the overlay add failed (nothing published)"; return 1; }
      do_log "INFO $e: $tok reserved $ts in the private overlay"
    done < <(sort -u "$tmp/cand.$e")
  done
  return 0
}

# spl_thr_publish <state> <dry> <repo> <token file> <tmp>: while a reservation
# is unpublished (<state>/unpublished), sync the box's other user, set the
# secret from stdin and read its
# updated_at back. Touches <tmp>/published on success.
spl_thr_publish() {
  local state="$1" dry="$2" repo="$3" tf="$4" tmp="$5" f t0 up
  f="$(spl_private_cnf_path)"
  [[ -e "$state/unpublished" ]] || return 0
  if (( dry )); then do_log "INFO DRY_RUN a reservation is unpublished: would sync the box users and set secret SPL_PRIVATE_CNF_YAML of $repo"; return 0; fi
  if [[ -z "${SPL_PRIVATE_CNF:-}" ]]; then
    DRY_RUN=0 SYNC_FROM_USER="$(id -un)" do_spl_private_overlay_sync || { do_log "FATAL the box users' overlays are not equal: secret not set"; return 1; }
  fi
  t0="$(date -u +%s)"
  spl_thr_gh "$tf" secret set SPL_PRIVATE_CNF_YAML -R "$repo" <"$f" >/dev/null ||
    { do_log "FATAL gh secret set SPL_PRIVATE_CNF_YAML ($repo) failed: CI does not know the new placeholder; retried next run"; return 1; }
  up="$(spl_thr_gh "$tf" api "repos/$repo/actions/secrets/SPL_PRIVATE_CNF_YAML" --jq .updated_at 2>/dev/null)"
  up="$(date -u -d "$up" +%s 2>/dev/null)" && (( up >= t0 - 1 )) ||
    { do_log "FATAL the secret's updated_at ($up) is not this run's ($t0): not confirmed; retried next run"; return 1; }
  rm -f "$state/unpublished"
  touch "$tmp/published"
  do_log "OK secret SPL_PRIVATE_CNF_YAML of $repo set and read back (updated_at $(date -u -d "@$up" +%FT%TZ))"
}

# spl_thr_mark <tmp> (subshell, ENV set): every open row of the env whose
# placeholder carries a reservation still in its hold gets the detail
# `placeholder reserved <ts> (<tok>)`, after the publish that made it known; a
# failed write logs the placeholder and rc only (psql text may name the slug)
spl_thr_mark() {
  local tmp="$1" t st bill act age ts tok mrc
  do_spl_cloud_cnf || return 1
  while read -r t st bill act age; do
    spl_thr_open_paid "$st" "$bill" "$act" "$t" || continue
    spl_th_reserve_held "$t" >/dev/null || continue
    ts="$(spl_private_reserved_at "$t")"; tok="$(spl_private_token "$t")"
    mrc=0; spl_thr_proxy /dev/null _spl_th_mark_sql "$t" pending "placeholder reserved $ts ($tok)" 2>/dev/null || mrc=$?
    (( mrc == 0 )) || { do_log "WARN $ENV: tenant_hosts $tok detail not written (rc $mrc; its output withheld)"; continue; }
    do_log "INFO $ENV: tenant_hosts $tok -> pending (placeholder reserved $ts)"
  done <"$tmp/rows.$ENV"
}

# spl_thr_dispatch <state> <tmp> <env> <dry> <repo> <token file>: an open row
# whose stamped placeholder is past its hold and not dispatched yet
# (<state>/dispatched, "<env> <tok>") dispatches workflow 40 for the env, once
spl_thr_dispatch() {
  local state="$1" tmp="$2" e="$3" dry="$4" repo="$5" tf="$6" t st bill act age tok ts
  local -a due=()
  while read -r t st bill act age; do
    spl_thr_open_paid "$st" "$bill" "$act" "$t" || continue
    ts="$(spl_private_reserved_at "$t" 2>/dev/null)" && [[ -n "$ts" ]] || continue
    spl_th_reserve_held "$t" >/dev/null && continue
    tok="$(spl_private_token "$t")"
    grep -qxF "$e $tok" "$state/dispatched" 2>/dev/null || due+=("$tok")
  done <"$tmp/rows.$e"
  (( ${#due[@]} )) || return 0
  if (( dry )); then do_log "INFO DRY_RUN $e: would dispatch workflow 40 for ${due[*]}"; return 0; fi
  if spl_thr_gh "$tf" workflow run 40_tenant-host-reconcile.yml -R "$repo" -f "environment=$e" >/dev/null 2>&1; then
    for tok in "${due[@]}"; do printf '%s %s\n' "$e" "$tok"; done >>"$state/dispatched"
    do_log "OK $e: workflow 40 dispatched for ${due[*]} (past the ${HOST_RESERVE_HOLD:-5} min hold)"
  else
    do_log "WARN $e: workflow 40 dispatch refused (the token needs actions write): its 15-minute schedule adds ${due[*]}"
  fi
}
