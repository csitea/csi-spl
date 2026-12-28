#!/bin/bash
#------------------------------------------------------------------------------
# @description Resolve a CLOUD env's (dev / prd) settings for the owner-gated
# @description cloud actions and export them as SPL_* variables. The values
# @description come from the effective cnf (csi-spl-iac's do_spl_merged_cnf:
# @description all.env.yaml deep-merged under <env>.env.yaml, plus derived
# @description env.dns.fqdn and env.hub.image.ref); nothing here restates one.
# @description The ONE place the cloud actions read names from, so the IDs a
# @description dry run prints are the IDs a real run touches.
# @description No GCP call is made here.
# @param ENV - required: dev or prd
# @param PROJ_PATH / APP_PATH - set by run.sh
# @param SPL_STATE_DIR (optional) - default: $HOME/.local/share/<org>-<app>/cloud/<env>
# @example ENV=dev do_spl_cloud_cnf && echo "$SPL_IMAGE_REF"
#------------------------------------------------------------------------------
# spl_require_cloud_env [value]: the cloud envs are dev and prd only (the
# first check of every owner-gated cloud action). Checks value, default
# $ENV; logs FATAL and returns 1 otherwise. The one copy of the rule (SPL-1038).
spl_require_cloud_env() {
  local e="${1-${ENV:-}}"
  [[ "$e" == dev || "$e" == prd ]] || { do_log "FATAL ENV must be dev or prd, got: '$e'"; return 1; }
}

# do_spl_cloud_provider: print the cloud provider the env runs on (spec 076):
# gcp, none or aws. SPOOL_CLOUD_PROVIDER wins (the root docker-compose.yml sets
# none); else env.cloud.provider of the effective cnf: $SPL_CNF once
# do_spl_cloud_cnf has run, else all.env.yaml under <ENV>.env.yaml from
# $APP_PATH/<org>-<app>-cnf; else gcp, the default. Any other value: FATAL, 1.
do_spl_cloud_provider() {
  local p="${SPOOL_CLOUD_PROVIDER:-}" dir
  local -a files=()
  if [[ -z "$p" ]]; then
    if [[ -n "${SPL_CNF:-}" && -s "$SPL_CNF" ]]; then
      files=("$SPL_CNF")
    elif [[ -n "${APP_PATH:-}" && "$(basename "${PROJ_PATH:-}")" =~ ^([a-z]+)-([a-z]+)-orc$ ]]; then
      dir="$APP_PATH/${BASH_REMATCH[1]}-${BASH_REMATCH[2]}-cnf/${BASH_REMATCH[1]}-${BASH_REMATCH[2]}"
      files=("$dir/all.env.yaml")
      [[ -n "${ENV:-}" && -f "$dir/$ENV.env.yaml" ]] && files+=("$dir/$ENV.env.yaml")
    fi
    if ((${#files[@]})); then
      p=$(yq eval-all -r '. as $i ireduce ({}; . * $i) | .env.cloud.provider // ""' "${files[@]}") ||
        { do_log "FATAL cannot read env.cloud.provider from ${files[*]}"; return 1; }
    fi
  fi
  case "${p:-gcp}" in
    gcp | none | aws) echo "${p:-gcp}" ;;
    *) do_log "FATAL cloud provider must be gcp, none or aws, got: '$p'"; return 1 ;;
  esac
}

# Copy the merged cnf cache through ONE open. A parallel merge renames a new
# cache over its path, and GNU cp (9.x) then refuses ("replaced while being
# copied"): a FATAL in do_spl_cloud_cnf (CI run 38599627586). An open fd keeps
# the inode it opened, whole: the cache is only ever replaced by rename.
spl_cnf_copy_cache() {
  cat <"$1" >"$2"
}

# spl_cnf_private_resolve <iac lib dir> <cnf> (SPL-1874): the hidden workspaces
# stand as placeholders in the public cnf; SPL_CNF (a private state dir)
# carries the real slugs when the overlay is here. Without it the placeholders
# stay, WARNED (not under the test harness: SPL_PRIVATE_WARN=0), and the
# readers that must not guess (do_spl_tenant_test_purge) refuse on
# spl_private_has_tokens.
spl_cnf_private_resolve() {
  # shellcheck disable=SC1091
  source "$1/spl-private-cnf.func.sh" || return 1
  spl_private_has_tokens "$2" || return 0
  if [[ -s "$(spl_private_cnf_path)" ]]; then
    spl_private_resolve "$2" "$2.res" && mv -f "$2.res" "$2" && return 0
    rm -f "$2.res"; do_log "FATAL cannot resolve the hidden workspaces of the $ENV cnf"; return 1
  fi
  [[ "${SPL_PRIVATE_WARN:-1}" == 0 ]] ||
    do_log "WARN no private overlay ($(spl_private_cnf_path)): the hidden workspaces of $ENV stay placeholders in SPL_CNF" >&2
}

# The steps of do_spl_cloud_cnf below set its locals cnf_dir and iac_lib
# (bash dynamic scope) and the SPL_* globals; each logs FATAL and returns 1.

# spl_cloud_cnf_locate: SPL_ORG_APP from $PROJ_PATH, the cnf dir and the iac
# lib dir, and the iac helpers the merge needs.
spl_cloud_cnf_locate() {
  local proj_base
  proj_base="$(basename "${PROJ_PATH:?PROJ_PATH unset}")"
  [[ "$proj_base" =~ ^([a-z]+)-([a-z]+)-orc$ ]] || {
    do_log "FATAL cannot read <org>-<app> from $PROJ_PATH (expected <org>-<app>-orc)"; return 1; }
  SPL_ORG_APP="${BASH_REMATCH[1]}-${BASH_REMATCH[2]}"
  cnf_dir="$APP_PATH/$SPL_ORG_APP-cnf/$SPL_ORG_APP"
  iac_lib="$APP_PATH/$SPL_ORG_APP-iac/lib/bash/funcs"
  [[ -f "$iac_lib/spl-merged-cnf.func.sh" ]] || { do_log "FATAL missing $iac_lib/spl-merged-cnf.func.sh"; return 1; }
  # shellcheck disable=SC1091
  source "$iac_lib/spl-merged-cnf.func.sh"
  # shellcheck disable=SC1091
  source "$iac_lib/gcp-require-live-account.func.sh"
}

# spl_box_key <key>: a key of the box config: the environment, else that key
# in $SPOOL_BOX_ENV, else <live spool root>/box.env (under SPOOL_TEST=1 only a
# named SPOOL_BOX_ENV), else empty. KEY=VALUE or export KEY=VALUE lines, never
# sourced; inline ' #' comments are stripped only outside quotes.
spl_box_key() {
  local v="${!1:-}" f="${SPOOL_BOX_ENV:-${SPOOL_LIVE_ROOT:-/var/spool-hub}/box.env}" k val
  local dq_re='^[[:space:]]*"([^"]*)"([[:space:]]+#.*)?[[:space:]]*$'
  local sq_re="^[[:space:]]*'([^']*)'([[:space:]]+#.*)?[[:space:]]*$"
  [[ "${SPOOL_TEST:-}" == 1 && -z "${SPOOL_BOX_ENV:-}" ]] && f=""
  if [[ -z "$v" && -r "$f" ]]; then
    while IFS='=' read -r k val || [[ -n "$k" ]]; do
      k="${k#"${k%%[![:space:]]*}"}"
      [[ "$k" == export[[:space:]]* ]] && k="${k#export}"
      k="${k#"${k%%[![:space:]]*}"}"; k="${k%"${k##*[![:space:]]}"}"
      [[ "$k" == "$1" ]] || continue
      val="${val%$'\r'}"
      if [[ "$val" =~ $dq_re ]]; then val="${BASH_REMATCH[1]}"
      elif [[ "$val" =~ $sq_re ]]; then val="${BASH_REMATCH[1]}"
      else
        val="${val%%[[:space:]]#*}"
        val="${val#"${val%%[![:space:]]*}"}"; val="${val%"${val##*[![:space:]]}"}"
      fi
      v="$val"
    done <"$f"
  fi
  printf '%s' "$v"
}

# spl_desk_user: the OS user that owns the desks (spec 069 section 8.3):
# SPOOL_DESK_USER of the box config (spl_box_key), else empty: the desks stay
# in the caller's own state root, as before.
spl_desk_user() { spl_box_key SPOOL_DESK_USER; }

# spl_desk_env: the env the desk resolvers default to: $ENV, else the env of
# the SPL_STATE_DIR that do_spl_desk_cnf set (<root>/cloud/<env>). lane-map and
# the lease run `ENV=x do_spl_desk_cnf`, so their shell keeps SPL_STATE_DIR but
# no ENV (prd 2026-11-01, c-001 6caf4ec3: do_spl_asks_open read hub: off).
spl_desk_env() {
  local s="${SPL_STATE_DIR:-}"
  [[ -n "${ENV:-}" ]] && { printf "%s" "$ENV"; return 0; }
  [[ "${s%/*}" == */cloud && "${s##*/}" =~ ^[a-z0-9-]+$ ]] && printf "%s" "${s##*/}"
  return 0
}

# spl_desk_state_root [env]: the cloud state root that holds env's desks
# (default $ENV), <root>/desk/<workspace>/<desk id>. No desk user: today's
# root, SPL_STATE_DIR when env is $ENV, else SPL_STATE_DIR's default under
# $HOME. A desk user: <its home from getent>/.local/share/<org>-<app>/cloud/<env>.
# SPL_STATE_DIR itself keeps the operator state and does not follow the desks.
spl_desk_state_root() {
  local e="${1:-$(spl_desk_env)}" u h oa
  [[ -n "$e" ]] || { do_log "FATAL spl_desk_state_root: no env" >&2; return 1; }
  oa="${SPL_ORG_APP:-$(basename "${PROJ_PATH:?PROJ_PATH unset}")}"; oa="${oa%-orc}"
  u="$(spl_desk_user)"
  if [[ -z "$u" ]]; then
    if [[ "$e" == "$(spl_desk_env)" && -n "${SPL_STATE_DIR:-}" ]]; then printf '%s' "$SPL_STATE_DIR"
    else printf '%s' "$HOME/.local/share/$oa/cloud/$e"; fi
    return 0
  fi
  h="$(getent passwd "$u" 2>/dev/null | cut -d: -f6)"
  [[ -n "$h" ]] || { do_log "FATAL desk user '$u' has no home (getent passwd)" >&2; return 1; }
  printf '%s' "$h/.local/share/$oa/cloud/$e"
}

# spl_desk_dir <workspace> <desk id> [env]: THE desk directory,
# <root>/desk/<workspace>/<desk id>, wherever it lives (spec 069 section 8.3.1).
# Every ./run reader and writer of a desk takes its path from here, never from
# $SPL_STATE_DIR/desk: SPL_STATE_DIR is the CALLER's state, and a moved desk
# lives under the desk user's home. The roots are tried in this order, the
# first that holds the desk wins (spl_desk_roots):
#   1. SPL_STATE_DIR (env = spl_desk_env), else the caller's own root: every desk
#      found before the move is found the same way
#   2. the desk user's root (SPOOL_DESK_USER, spl_desk_state_root)
#   3. the agent user's and the box user's (SPOOL_AGENT_USER, SPOOL_BOX_USER,
#      else the owner of this checkout):
#      do_spl_desk_move moves desk by desk and writes SPOOL_DESK_USER only
#      once every desk moved, so a half-moved box holds desks under both
# Found: prints it, 0. Not found: prints where a new desk is seated (root 1),
# returns 1, and the caller keeps its own "run do_spl_desk_up" FATAL. The
# DESK USER's root (SPOOL_DESK_USER, not the caller) that the caller cannot
# enter (drwx------) may hold it: the refusal names that user and the fix on
# stderr, prints NOTHING (no path a caller could mkdir into a twin desk) and
# returns 3; every caller returns on 3. The agent and box user roots are
# best-effort: one the caller cannot enter is skipped, rc 1 (the box user's
# .local is 0700 on a moved box: the desk user must still seat new desks).
# Nothing is chmod-ed.
spl_desk_dir() {
  local ws="$1" box="$2" e="${3:-$(spl_desk_env)}" me du u r l first="" deny="" roots=()
  [[ -n "$ws" && -n "$box" && -n "$e" ]] || { do_log "FATAL spl_desk_dir: workspace, desk id and env are required" >&2; return 1; }
  me="$(id -un)" du="$(spl_desk_user)"
  # every root read first: a return on the first hit with spl_desk_roots still
  # writing is EPIPE, and with SIGPIPE ignored (a CI runner) its "printf:
  # write error" lands in the caller's output (wf10 41296160182, case 1d)
  mapfile -t roots < <(spl_desk_roots "$e")
  for l in "${roots[@]}"; do
    u="${l%%$'\t'*}" r="${l#*$'\t'}"
    [[ -n "$r" ]] || continue
    [[ -n "$first" ]] || first="$r/desk/$ws/$box"
    [[ -d "$r/desk/$ws/$box" ]] && { printf '%s' "$r/desk/$ws/$box"; return 0; }
    [[ "$u" == "$du" && "$u" != "$me" && -z "$deny" ]] && ! spl_desk_root_enterable "$r/desk/$ws/$box" && deny="$u"$'\t'"$r"
  done
  [[ -n "$deny" ]] || { printf '%s' "$first"; return 1; }
  u="${deny%%$'\t'*}" r="${deny#*$'\t'}"
  do_log "FATAL the desk $e/$ws/$box is not under $me's state root, and $u's state root $r is not readable by $me (drwx------, not loosened): run this ./run action as $u (sudo -n -u $u env HOME=$(getent passwd "$u" 2>/dev/null | cut -d: -f6) ./run -a <action>); the desk dirs stay 0700" >&2
  return 3
}

# spl_desk_roots [env]: "<user>\t<cloud state root>" per root that may hold
# env's desks, in spl_desk_dir's lookup order, each root once.
spl_desk_roots() {
  local e="${1:-$(spl_desk_env)}" me oa u r seen=" "
  me="$(id -un)"
  oa="${SPL_ORG_APP:-$(basename "${PROJ_PATH:?PROJ_PATH unset}")}"; oa="${oa%-orc}"
  {
    if [[ "$e" == "$(spl_desk_env)" && -n "${SPL_STATE_DIR:-}" ]]; then printf '%s\t%s\n' "$me" "$SPL_STATE_DIR"
    else printf '%s\t%s\n' "$me" "$HOME/.local/share/$oa/cloud/$e"; fi
    for u in "$(spl_desk_user)" "$(spl_box_key SPOOL_AGENT_USER)" "${SPOOL_BOX_USER:-$(stat -c %U "$PROJ_PATH" 2>/dev/null)}"; do
      [[ -n "$u" && "$u" != "$me" ]] || continue
      r="$(SPOOL_DESK_USER="$u" spl_desk_state_root "$e" 2>/dev/null)" && printf '%s\t%s\n' "$u" "$r"
    done
  } | while IFS=$'\t' read -r u r; do
    [[ "$seen" == *" $r "* ]] && continue
    seen+="$r "; printf '%s\t%s\n' "$u" "$r"
  done
}

# spl_desk_glob <glob> [env]: every existing path that <glob>, taken under
# <root>/desk/ (e.g. '*/box-a/pinned'), matches in the roots of spl_desk_roots
# the caller can enter, one per line. A <workspace>/<desk id> found in an
# earlier root hides the same one in a later root, as in spl_desk_dir. The
# walker of every ./run action that visits all desks (of a box, of a box id).
spl_desk_glob() {
  local u r p k seen=" "
  while IFS=$'\t' read -r u r; do
    [[ -d "$r/desk" && -x "$r/desk" ]] || continue
    for p in "$r/desk/"$1; do
      [[ -e "$p" ]] || continue
      k="${p#"$r/desk/"}"; k="${k%%/*}/$(cut -d/ -f2 <<<"${p#"$r/desk/"}")"
      [[ "$seen" == *" $u:$k "* ]] && { printf '%s\n' "$p"; continue; }
      [[ "$seen" == *":$k "* ]] && continue
      seen+="$u:$k "; printf '%s\n' "$p"
    done
  done < <(spl_desk_roots "${2:-$(spl_desk_env)}")
}

# spl_desk_root_enterable <path>: the deepest existing ancestor of path (or
# path) is a dir the caller can enter and list; false = another user's 0700.
spl_desk_root_enterable() {
  local p="$1"
  while [[ "$p" == /* && "$p" != / ]]; do
    [[ -e "$p" ]] && { [[ -d "$p" && -x "$p" && -r "$p" ]]; return; }
    p="$(dirname "$p")"
  done
  return 0
}

# spl_cloud_cnf_write: SPL_STATE_DIR and SPL_CNF, the merged cnf of $ENV.
spl_cloud_cnf_write() {
  SPL_STATE_DIR="${SPL_STATE_DIR:-$HOME/.local/share/$SPL_ORG_APP/cloud/$ENV}"
  mkdir -p "$SPL_STATE_DIR" && chmod 700 "$SPL_STATE_DIR" || return 1
  # The merge is CACHED, content-addressed (2026-09-25): the cache file's name
  # carries a hash of the two cnf files and of the merge code, so an unchanged
  # cnf is merged once. Measured on the reply path that day: the merge plus a
  # yq per value was ~1.1 s of a 7 s reply, on every call, for a result that
  # had not changed since the last one. SPL_CNF_CACHE=0 forces a fresh merge.
  #
  # SPL_CNF itself stays $SPL_STATE_DIR/<env>.env.yaml and is now REPLACED by a
  # rename, never rewritten in place: that one path is shared by every
  # concurrent action (the orc state-dir race), and a rename means a reader
  # sees a whole file. The cache is only ever copied FROM, so a caller that
  # edits its SPL_CNF (a test's `yq -i`) cannot poison the next action.
  local key cache tmp
  key="$(cat "$cnf_dir/all.env.yaml" "$cnf_dir/$ENV.env.yaml" "$iac_lib/spl-merged-cnf.func.sh" 2>/dev/null | sha256sum)" ||
    { do_log "FATAL cannot hash the $ENV cnf ($cnf_dir)"; return 1; }
  cache="$SPL_STATE_DIR/cnf/$ENV.${key:0:16}.env.yaml"
  if [[ ! -s "$cache" || "${SPL_CNF_CACHE:-1}" == 0 ]]; then
    mkdir -p "$SPL_STATE_DIR/cnf" || return 1
    tmp="$cache.tmp.$$"
    do_spl_merged_cnf "$cnf_dir" "$ENV" "$tmp" && mv -f "$tmp" "$cache" ||
      { rm -f "$tmp"; do_log "FATAL cannot merge the $ENV cnf"; return 1; }
    # A day-old merge of an older cnf is nobody's any more.
    find "$SPL_STATE_DIR/cnf" -maxdepth 1 -name "$ENV.*.env.yaml" -mmin +1440 -delete 2>/dev/null || true
  fi
  SPL_CNF="$SPL_STATE_DIR/$ENV.env.yaml"
  tmp="$SPL_CNF.tmp.$$"
  spl_cnf_copy_cache "$cache" "$tmp" && spl_cnf_private_resolve "$iac_lib" "$tmp" && mv -f "$tmp" "$SPL_CNF" || { rm -f "$tmp"; do_log "FATAL cannot write $SPL_CNF"; return 1; }
}

# spl_cloud_cnf_read: the SPL_* values out of $SPL_CNF.
spl_cloud_cnf_read() {
  # Every value in ONE yq call: a yq process per value was ~50 ms each.
  local -a vals=()
  mapfile -t vals < <(yq -r '[.env.gcp.gcp_project, .env.gcp.gcp_region, .env.dns.fqdn, .env.hub.image.ref,
      .env.hub.image.sql_src, .env.hub.env.SPOOL_HUB_MIGRATIONS_DIR,
      .env.steps."040-cloud-sql-postgres".instance_name, .env.steps."040-cloud-sql-postgres".database_name,
      .env.hub.db_user, .env.hub.secret_env.SPOOL_HUB_DB_DSN, .env.hub.db_owner_user,
      .env.hub.db_owner_dsn_secret, .env.hub.cloud_sql_proxy_image] | .[] | (. // "")' "$SPL_CNF")
  [[ ${#vals[@]} -eq 13 ]] || { do_log "FATAL cannot read the $ENV values out of $SPL_CNF (got ${#vals[@]} of 13)"; return 1; }
  SPL_PROJECT="${vals[0]}"
  SPL_REGION="${vals[1]}"
  SPL_FQDN="${vals[2]}"
  SPL_IMAGE_REF="${vals[3]}"
  spl_cloud_cnf_image_tag || return 1
  SPL_IMAGE_SQL_SRC="$APP_PATH/${vals[4]}"
  SPL_MIGRATIONS_DIR="${vals[5]}"
  SPL_SQL_INSTANCE="${vals[6]}"
  SPL_DB_NAME="${vals[7]}"
  SPL_DB_USER="${vals[8]}"
  SPL_DSN_SECRET="${vals[9]}"
  # 017 T029: the schema owner's login and its own, never-injected DSN slot
  SPL_DB_OWNER_USER="${vals[10]}"
  SPL_OWNER_DSN_SECRET="${vals[11]}"
  SPL_SQL_PROXY_IMAGE="${vals[12]}"
  SPL_SQL_CONN="$SPL_PROJECT:$SPL_REGION:$SPL_SQL_INSTANCE"
  SPL_REGISTRY_HOST="${SPL_IMAGE_REF%%/*}"
  SPL_DB_ROLES_SQL="$APP_PATH/$SPL_ORG_APP-rdb/src/sql/postgres/spool-hub-roles"
}

# spl_cloud_cnf_image_tag: SPL_IMAGE_CNF_REF, and SPL_IMAGE_REF at the
# release tag. cnf hub.image.tag is the FLOOR (= .version); the tag a deploy
# ships is the release version CI mints for its commit (do_release_version),
# handed in as SPL_HUB_IMAGE_TAG. SPL_IMAGE_CNF_REF keeps the cnf reference for
# readers that compare against the floor (do_check_hub_deploy, the regress
# check). Past 9.9.9 the tag is the release KEY, e.g. 1.0.1-c2
# (spl-release-version CYCLES): the registry's tags are immutable and cycle
# 1's :1.0.1 exists.
spl_cloud_cnf_image_tag() {
  SPL_IMAGE_CNF_REF="$SPL_IMAGE_REF"
  [[ -n "${SPL_HUB_IMAGE_TAG:-}" ]] || return 0
  # shellcheck source=spl-release-version.func.sh
  declare -f spl_release_key_valid >/dev/null || source "${BASH_SOURCE[0]%/*}/spl-release-version.func.sh"
  spl_release_key_valid "$SPL_HUB_IMAGE_TAG" ||
    { do_log "FATAL SPL_HUB_IMAGE_TAG must be a release key (d.d.d, or d.d.d-c<N> past 9.9.9), got: '$SPL_HUB_IMAGE_TAG'"; return 1; }
  SPL_IMAGE_REF="${SPL_IMAGE_REF%:*}:$SPL_HUB_IMAGE_TAG"
}

# spl_cloud_cnf_check: every value set, the two db logins apart, and the
# project named by the convention.
spl_cloud_cnf_check() {
  local v
  for v in SPL_PROJECT SPL_REGION SPL_FQDN SPL_IMAGE_REF SPL_MIGRATIONS_DIR SPL_SQL_INSTANCE SPL_DB_NAME \
           SPL_DB_USER SPL_DSN_SECRET SPL_DB_OWNER_USER SPL_OWNER_DSN_SECRET SPL_SQL_PROXY_IMAGE; do
    [[ -n "${!v}" && "${!v}" != null ]] || { do_log "FATAL $v is empty: check $ENV.env.yaml / all.env.yaml"; return 1; }
  done
  [[ "$SPL_DB_USER" != "$SPL_DB_OWNER_USER" && "$SPL_DSN_SECRET" != "$SPL_OWNER_DSN_SECRET" ]] ||
    { do_log "FATAL cnf hub.db_user / db_owner_user (and their secrets) must differ (017 T029)"; return 1; }
  [[ "$SPL_PROJECT" == "$SPL_ORG_APP-$ENV" ]] || { do_log "FATAL cnf gcp_project=$SPL_PROJECT, the convention says $SPL_ORG_APP-$ENV; refusing"; return 1; }
}

do_spl_cloud_cnf() {
  spl_require_cloud_env || return 1
  local cnf_dir iac_lib
  spl_cloud_cnf_locate && spl_cloud_cnf_write && spl_cloud_cnf_read && spl_cloud_cnf_check || return 1
  export SPL_ORG_APP SPL_STATE_DIR SPL_CNF SPL_PROJECT SPL_REGION SPL_FQDN SPL_IMAGE_REF SPL_IMAGE_CNF_REF SPL_IMAGE_SQL_SRC \
    SPL_MIGRATIONS_DIR SPL_SQL_INSTANCE SPL_DB_NAME SPL_DB_USER SPL_DSN_SECRET SPL_SQL_CONN SPL_REGISTRY_HOST \
    SPL_SQL_PROXY_IMAGE SPL_DB_OWNER_USER SPL_OWNER_DSN_SECRET SPL_DB_ROLES_SQL
}

# do_spl_desk_cnf: the desk actions' resolver (specs/047 W4). It sets
# SPL_HUB_URL (the hub a desk box talks to), SPL_WUI_URL (where a human opens
# a DM), SPL_STATE_DIR and SPL_ORG_APP.
#   ENV=dev|prd   the estate: do_spl_cloud_cnf, hub https://<env.dns.api_fqdn>
#   ENV=self      a self-hosted hub (the root docker-compose.yml, or any other
#                 spool hub): NO cnf and no cloud. SPOOL_HUB_URL is the hub;
#                 the first run saves it as <state>/hub-url, later runs read it
#                 back, and a different SPOOL_HUB_URL is refused (the box key
#                 is pinned at the saved hub). State: <data>/<org>-<app>/cloud/self
# On a box enrolled into one workspace (spec 108 3.5) it first runs that
# box's guard: any other TENANT_ID is refused, and the state dir is the
# workspace's, so every desk action (reply, post, down, ...) finds the desk
# do_spl_desk_up seated there.
do_spl_desk_cnf() {
  # SPL-7870: the box config's SPL_WS_BASE, tmux socket, fleet root and go first
  declare -F spl_box_env_apply >/dev/null && { spl_box_env_apply || return 1; }
  declare -F spl_box_ws_guard >/dev/null && { spl_box_ws_guard "${TENANT_ID:-}" || return 1; }
  if [[ "${ENV:-}" != self ]]; then
    do_spl_cloud_cnf || return 1
    SPL_HUB_URL="https://$(yq -r '.env.dns.api_fqdn // ""' "$SPL_CNF")"
    [[ "$SPL_HUB_URL" != https:// ]] || { do_log "FATAL env.dns.api_fqdn is not set in $SPL_CNF"; return 1; }
    SPL_WUI_URL="https://$SPL_FQDN"
    export SPL_HUB_URL SPL_WUI_URL
    return 0
  fi
  local proj_base
  proj_base="$(basename "${PROJ_PATH:?PROJ_PATH unset}")"
  [[ "$proj_base" =~ ^([a-z]+)-([a-z]+)-orc$ ]] || {
    do_log "FATAL cannot read <org>-<app> from $PROJ_PATH (expected <org>-<app>-orc)"; return 1; }
  SPL_ORG_APP="${BASH_REMATCH[1]}-${BASH_REMATCH[2]}"
  SPL_STATE_DIR="${SPL_STATE_DIR:-$HOME/.local/share/$SPL_ORG_APP/cloud/self}"
  mkdir -p "$SPL_STATE_DIR" && chmod 700 "$SPL_STATE_DIR" || return 1
  local saved="" want="${SPOOL_HUB_URL:-}"
  [[ -s "$SPL_STATE_DIR/hub-url" ]] && saved="$(head -n 1 "$SPL_STATE_DIR/hub-url")"
  want="${want%/}"
  if [[ -z "$want" ]]; then
    [[ -n "$saved" ]] || { do_log "FATAL ENV=self needs SPOOL_HUB_URL (the self-hosted hub, e.g. https://chat.example.org or http://localhost:8080); none is saved in $SPL_STATE_DIR/hub-url yet"; return 1; }
    want="$saved"
  fi
  [[ "$want" =~ ^https?://[A-Za-z0-9.-]+(:[0-9]{1,5})?$ ]] ||
    { do_log "FATAL SPOOL_HUB_URL must be http(s)://<host>[:<port>] with no path, got: '$want'"; return 1; }
  if [[ -n "$saved" && "$saved" != "$want" ]]; then
    do_log "FATAL this self-hosted desk is seated at $saved, not $want: its box keys are pinned there. Use that hub, or another SPL_STATE_DIR for a second one"
    return 1
  fi
  [[ -n "$saved" ]] || printf '%s\n' "$want" >"$SPL_STATE_DIR/hub-url" || return 1
  SPL_HUB_URL="$want"
  SPL_WUI_URL="$want"
  SPL_FQDN="${want#*://}"; SPL_FQDN="${SPL_FQDN%%:*}"
  SPL_CNF="$SPL_STATE_DIR/self.env.yaml"
  # the few readers of $SPL_CNF on the desk path find the hub here too
  printf 'env:\n  name: self\n  dns:\n    fqdn: "%s"\n' "$SPL_FQDN" >"$SPL_CNF" || return 1
  export SPL_ORG_APP SPL_STATE_DIR SPL_CNF SPL_FQDN SPL_HUB_URL SPL_WUI_URL
}

# spl_root_key_to_file <ROOT_KEY_JSON> <out>: the tenant root private key out
# of ROOT_KEY_JSON into <out> (a 0600 scratch file the caller removes). It
# takes the create JSON (field root_private_key) that do_spl_tenant_create and
# the checkout claim write, or a bare base64 key file such as the compose
# stack's tenant-root.key (specs/047 W4). Never prints the key.
spl_root_key_to_file() {
  python3 - "$1" "$2" <<'EOF_PY' 2>/dev/null
import base64, json, sys
raw = open(sys.argv[1]).read().strip()
try:
    key = json.loads(raw)["root_private_key"].strip()
except (ValueError, KeyError, TypeError, AttributeError):
    key = raw  # a bare key file: it must BE a key, not any text
    if len(base64.b64decode(key, validate=True)) != 64:
        sys.exit(1)
if not key:
    sys.exit(1)
open(sys.argv[2], "w").write(key + "\n")
EOF_PY
}

# spl_require_tenant_slug <tenant> -> 0 when <tenant> is a tenant slug
# ([a-z0-9][a-z0-9-]{0,31}); otherwise logs the FATAL every action printed
# when it carried this check inline, and returns 1.
spl_require_tenant_slug() {
  [[ "${1-}" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL TENANT_ID must be a tenant slug, got: '${1-}'"; return 1; }
}

# spl_cnf_api_fqdn <var> -> sets <var> to env.dns.api_fqdn of $SPL_CNF; when
# the cnf has none, logs the FATAL the actions printed inline and returns 1.
spl_cnf_api_fqdn() {
  local _fqdn
  _fqdn="$(yq -r '.env.dns.api_fqdn // ""' "$SPL_CNF")"
  [[ -n "$_fqdn" ]] || { do_log "FATAL env.dns.api_fqdn is not set in $SPL_CNF"; return 1; }
  printf -v "$1" '%s' "$_fqdn"
}

# spl_psql_mark <psql output> <tag> -> the value of the first "<tag> | <value>"
# line a guarded psql script printed (the text after its last "| "); 1 when no
# such line. The channel/member ops print their refusals this way because psql
# 18 ignores the code of "\quit 1".
spl_psql_mark() {
  local line
  line="$(grep -m 1 "^$2 | " <<<"$1")" || return 1
  printf '%s\n' "${line##*| }"
}

# spl_dry_run -> 0 when DRY_RUN is 1 (the default), 1 when 0; fails otherwise
spl_dry_run() {
  local d="${DRY_RUN:-1}"
  [[ "$d" == 0 || "$d" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: $d"; return 2; }
  [[ "$d" == 1 ]]
}

# spl_host_spool -> the host `spool` CLI in the state dir (local only), built
# only when this tree has something NEWER to put there; sets SPL_SPOOL to it.
#
# It used to run build.sh on EVERY call (2026-09-25, measured on the desk reply
# path: ~2.2 s of it, n=3). build.sh stamps -X main.builtAt with the current
# second, so the link flags differ on every call and Go re-links the 57 MB
# binary each time. And it overwrote $SPL_STATE_DIR/bin/spool - the file the
# running box-desk sidecar was started from - with whatever tree the action
# ran in: from a checkout 40 commits behind, a silent DOWNGRADE for the next
# sidecar restart. The live prd binary read vcs.revision=773c26d that day.
#
# So (spl_host_spool_verdict): keep the binary when it was built from this
# tree's HEAD with a clean module; build when the tree is newer; and REFUSE -
# keep the binary, log why - when the tree is older than the binary. Only a
# commit on origin/master is ever kept or built there: a build from a lane
# branch is replaced, and a lane tree does not write the path (SPL-2041). The build
# goes to a private tmp and is renamed into place, so a sidecar that execs the
# path meanwhile gets the old file or the new one, never half of one.
# SPL_SPOOL_REBUILD=1 builds regardless (and may downgrade: the operator asked).
# The WARN goes to stderr: callers such as lane-map.sh --json parse stdout as
# JSON, and from a tree behind the build it led the document (SPL-3809).
# One build per binary at a time (SPL-8327): one api commit landing made every
# concurrent ./run action rebuild it at once (8 go builds in one second, load
# 54 on 16 cores). spl_host_spool_build takes the lock; see there.
# SPL_SPOOL_STALE (SPL-8343): empty, or why the binary is known to be old: the
# wait for that lock ran out and the old one serves the call, still rc 0. A
# caller that reports the binary as installed reads it, and must not say OK.
spl_host_spool() {
  local build="$APP_PATH/$SPL_ORG_APP-api/src/bash/build.sh" verdict why rc=0
  SPL_SPOOL="$SPL_STATE_DIR/bin/spool"
  SPL_SPOOL_STALE=""
  verdict="$(spl_host_spool_verdict "$SPL_SPOOL")"
  why="${verdict#* }"; verdict="${verdict%% *}"
  case "$verdict" in
    keep) return 0 ;;
    refuse) do_log "WARN keeping $SPL_SPOOL: $why (SPL_SPOOL_REBUILD=1 overrides)" >&2; return 0 ;;
  esac
  [[ -f "$build" ]] ||
    { do_log "FATAL no spool binary to keep at $SPL_SPOOL and no $build to build one ($APP_PATH has no api tree: a watchdog code snapshot?)"; return 1; }
  mkdir -p "$SPL_STATE_DIR/bin" || return 1
  spl_host_spool_build "$build" "$SPL_SPOOL" || rc=$?
  case "$rc" in
    0) return 0 ;;
    75) ;;
    *) do_log "FATAL spool build failed ($build)"; return 1 ;;
  esac
  # The wait ran out. The old binary serves this call, except when there is
  # none or the operator asked for a build.
  if [[ -x "$SPL_SPOOL" && "${SPL_SPOOL_REBUILD:-0}" != 1 ]]; then
    do_log "WARN another build of $SPL_SPOOL still holds $SPL_SPOOL.lock; using the old binary for this call ($why)" >&2
    # shellcheck disable=SC2034  # read by the callers that report the binary
    SPL_SPOOL_STALE="$why"
    return 0
  fi
  do_log "FATAL another build of $SPL_SPOOL still holds $SPL_SPOOL.lock"
  return 1
}

# spl_host_spool_build <build.sh> <bin> -> builds <bin> under an exclusive
# flock on <bin>.lock: one build per binary at a time (SPL-8327). A caller that
# finds the lock taken waits up to SPL_SPOOL_BUILD_WAIT s (default 300), then
# reads the verdict AGAIN: the build it waited for is normally the one it
# wanted, so it builds nothing. The .src stamp is written under the lock for
# that reason: the second verdict reads it. rc 75 = the wait ran out, else the
# build's. With no flock on the host, or a lock file that cannot be opened, it
# builds without the lock, as before. The build does not inherit the lock's fd,
# so a process it leaves behind cannot hold the lock.
# It runs in a subshell named by its own pid: its traps remove the tmp when it
# is interrupted (^C, timeout, rotation) without touching the caller's traps,
# and the reap spares that tmp while the pid lives (SPL-7109).
spl_host_spool_build() {
  local build="$1" bin="$2" wait="${SPL_SPOOL_BUILD_WAIT:-300}"
  [[ "$wait" =~ ^[0-9]+$ ]] || wait=300
  ( tmp="$bin.build.$BASHPID"
    trap 'rm -f "$tmp"' EXIT; trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
    if command -v flock >/dev/null 2>&1 && exec {lk}>>"$bin.lock"; then
      flock -w "$wait" "$lk" || exit 75
      verdict="$(spl_host_spool_verdict "$bin")"
      [[ "$verdict" == build\ * ]] || exit 0
    else
      exec {lk}>/dev/null
    fi
    spl_host_spool_reap_builds "$bin"
    bash "$build" "$tmp" >/dev/null {lk}>&- || exit 1
    mv -f "$tmp" "$bin" || exit 1
    head="$(git -C "$APP_PATH" rev-parse HEAD 2>/dev/null)"
    printf '%s %s\n' "${head:-unknown}" "$(spl_host_spool_tree_state)" >"$bin.src" 2>/dev/null || true )
}

# spl_host_spool_reap_builds <bin> -> removes the <bin>.build.<pid> tmps whose
# pid is not alive: a build killed by a signal no trap sees (SIGKILL) left
# them, 71 MB each (24 on one box, 1.6 GB, SPL-7109). A live pid's tmp is a
# parallel build and stays. /proc, not kill -0: the pid may be another user's.
spl_host_spool_reap_builds() {
  local f pid
  for f in "$1".build.*; do
    pid="${f##*.build.}"
    [[ -f "$f" && "$pid" =~ ^[0-9]+$ ]] || continue
    [[ -d "/proc/$pid" ]] || rm -f "$f"
  done
}

# The Go module's paths, relative to $APP_PATH: what the binary is built from.
spl_host_spool_paths() {
  printf '%s\n' "$SPL_ORG_APP-api/src/go/spool-hub-api" "$SPL_ORG_APP-api/src/bash/build.sh" .version
}

# spl_host_spool_inputs_unchanged <from> <to> -> 0 when no build input of the
# spool binary (spl_host_spool_paths) differs between the two commits.
spl_host_spool_inputs_unchanged() {
  local -a paths=()
  mapfile -t paths < <(spl_host_spool_paths)
  git -C "$APP_PATH" diff --quiet "$1" "$2" -- "${paths[@]}" 2>/dev/null
}

# clean | dirty: whether the module's paths differ from HEAD in this tree.
# Scoped to the module on purpose - the shared checkout is routinely dirty in
# unrelated files, and that is no reason to rebuild.
spl_host_spool_tree_state() {
  local -a paths=()
  mapfile -t paths < <(spl_host_spool_paths)
  if [[ -n "$(git -C "$APP_PATH" status --porcelain -- "${paths[@]}" 2>/dev/null)" ]]; then
    echo dirty
  else
    echo clean
  fi
}

# spl_host_spool_bin_rev <bin> -> "<commit> <vcs.modified>" of a spool binary,
# read from the build info Go embeds in it: build.sh's -X main.commit=<sha>
# (in the recorded -ldflags), else Go's own vcs.revision. `spool version`
# prints neither. <vcs.modified> is "unknown" when Go did not stamp vcs, which
# it does not in a git worktree. Empty when the binary carries no commit.
spl_host_spool_bin_rev() {
  local sel
  sel="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/csi-spl-api/src/bash/use-go-toolchain.sh"
  if [[ -f "$sel" ]]; then
    # shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
    source "$sel"
    spl_export_go_path || true
  fi
  go version -m "$1" 2>/dev/null | awk '
    $1 == "build" && match($0, /main\.commit=[0-9a-f]+/) { c = substr($0, RSTART + 12, RLENGTH - 12) }
    $2 ~ /^vcs\.revision=/ { sub(/^vcs\.revision=/, "", $2); r = $2 }
    $2 ~ /^vcs\.modified=/ { sub(/^vcs\.modified=/, "", $2); m = $2 }
    END { if (c == "") c = r; if (c != "") print c, (m == "" ? "unknown" : m) }'
}

# spl_host_spool_verdict <bin> -> "build|keep|refuse <why>"
spl_host_spool_verdict() {
  local bin="$1" head state rev mod stamp trunk
  [[ "${SPL_SPOOL_REBUILD:-0}" == 1 ]] && { echo "build SPL_SPOOL_REBUILD=1"; return 0; }
  [[ -x "$bin" ]] || { echo "build no binary yet"; return 0; }
  # A watchdog code snapshot (spl_wd_upd_snapshot) carries no api tree and is
  # no git tree: nothing to build from, so the installed binary is the one.
  # Drill 6 (2026-10-09, sat): "is not a git tree" made every lane write from
  # the snapshot run build.sh, which the snapshot does not have.
  [[ -f "$APP_PATH/$SPL_ORG_APP-api/src/bash/build.sh" ]] ||
    { echo "keep $APP_PATH has no $SPL_ORG_APP-api to build from"; return 0; }
  head="$(git -C "$APP_PATH" rev-parse HEAD 2>/dev/null)"
  [[ -n "$head" ]] || { echo "build $APP_PATH is not a git tree"; return 0; }
  # The shared binary is only ever a build of origin/master (SPL-2041). A lane
  # tree whose HEAD has not landed never writes it: on 2026-10-15 a lane's
  # pre-push orc part rebuilt the prd binary from its unlanded branch, twice,
  # and every caller on master kept it. No origin/master ref: the rules below.
  trunk="$(git -C "$APP_PATH" rev-parse -q --verify 'refs/remotes/origin/master^{commit}' 2>/dev/null)"
  if [[ -n "$trunk" ]] && ! git -C "$APP_PATH" merge-base --is-ancestor "$head" "$trunk" 2>/dev/null; then
    echo "refuse this tree's ${head:0:12} is not on origin/master ($APP_PATH, a lane branch): it never replaces the shared binary"
    return 0
  fi
  read -r rev mod < <(spl_host_spool_bin_rev "$bin") || true
  [[ -n "${rev:-}" ]] || { echo "build the binary carries no vcs.revision"; return 0; }
  if [[ "$rev" == "$head" ]]; then
    state="$(spl_host_spool_tree_state)"
    [[ "$state" == clean ]] || { echo "build the module is modified in $APP_PATH"; return 0; }
    # Same commit and a clean module: current, if it was built CLEAN. Ours
    # say so in the .src stamp; a binary from a wholly clean tree says so too.
    stamp="$(cat "$bin.src" 2>/dev/null)"
    if [[ "$stamp" == "$head clean" || "$mod" == false ]]; then
      echo "keep built from $head"; return 0
    fi
    echo "build built from $head with local changes"; return 0
  fi
  if ! git -C "$APP_PATH" cat-file -e "$rev^{commit}" 2>/dev/null; then
    echo "refuse it was built from ${rev:0:12}, a commit this tree does not know, so it cannot be shown to be older than ${head:0:12}"
    return 0
  fi
  # A tree on master never keeps a lane build: not as "NEWER", not as the
  # newer side of a divergence.
  if [[ -n "$trunk" ]] && ! git -C "$APP_PATH" merge-base --is-ancestor "$rev" "$trunk" 2>/dev/null; then
    echo "build the binary was built from ${rev:0:12}, a commit not on origin/master (a lane branch)"; return 0
  fi
  if git -C "$APP_PATH" merge-base --is-ancestor "$rev" "$head" 2>/dev/null; then
    # Newer commits that touch none of the build inputs make the same binary,
    # so it is kept (CLE-35076). Rebuilding on ANY newer commit restarted
    # every desk sidecar - dropping its hub socket - after each docs or WUI
    # push: 422 restarts on the prd desk cron and 80 on dev by 11:05Z
    # 2026-09-28. Only for a binary built clean, from a clean module.
    if spl_host_spool_inputs_unchanged "$rev" "$head" && [[ "$(spl_host_spool_tree_state)" == clean ]] &&
      [[ "$(cat "$bin.src" 2>/dev/null)" == "$rev clean" || "$mod" == false ]]; then
      echo "keep built from ${rev:0:12}: no build input changed up to ${head:0:12}"; return 0
    fi
    echo "build the tree (${head:0:12}) is newer than the binary (${rev:0:12})"; return 0
  fi
  if git -C "$APP_PATH" merge-base --is-ancestor "$head" "$rev" 2>/dev/null; then
    echo "refuse it was built from ${rev:0:12}, NEWER than this tree's ${head:0:12} ($APP_PATH): a rebuild here would downgrade it"
    return 0
  fi
  # Diverged: the newer commit wins, by commit time.
  if (( $(git -C "$APP_PATH" show -s --format=%ct "$head") >= $(git -C "$APP_PATH" show -s --format=%ct "$rev") )); then
    echo "build the tree (${head:0:12}) diverged from the binary (${rev:0:12}) and is newer"
  else
    echo "refuse it was built from ${rev:0:12}, which diverged from this tree's ${head:0:12} and is newer"
  fi
}

# spl_read_dsn [runtime|owner] -> the db_dsn read seam (spec 076 T008 follow-up, SM-26):
# routed by do_spl_cloud_dispatch to do_db_dsn_read_<provider>. Prints the
# hub DB's runtime DSN (default) or the owner DSN, nothing when there is none.
# The value is never logged; the caller keeps it in a local.
# shellcheck disable=SC2120 # spl_read_owner_dsn (spl-db-roles) passes owner
spl_read_dsn() {
  # shellcheck source=spl-cloud-dispatch.func.sh
  declare -F do_spl_cloud_dispatch >/dev/null || source "${BASH_SOURCE[0]%/*}/spl-cloud-dispatch.func.sh"
  do_spl_cloud_dispatch db_dsn read "${1:-runtime}"
}

# do_db_dsn_read_gcp <runtime|owner> -> the latest version of $SPL_DSN_SECRET
# or $SPL_OWNER_DSN_SECRET, read as $GCP_ACCOUNT.
do_db_dsn_read_gcp() {
  local secret
  case "${1-}" in
    runtime) secret="$SPL_DSN_SECRET" ;;
    owner) secret="$SPL_OWNER_DSN_SECRET" ;;
    *) do_log "FATAL usage: do_db_dsn_read_gcp <runtime|owner>; got: '${1-}'" >&2; return 2 ;;
  esac
  gcloud secrets versions access latest --secret="$secret" --project="$SPL_PROJECT" \
    --account="$GCP_ACCOUNT" 2>/dev/null
}

# do_db_dsn_read_none <runtime|owner> -> no Secret Manager (spec 076 section
# 7): runtime is $SPOOL_HUB_DB_DSN; owner is the same Postgres server (host
# and port of $SPOOL_HUB_DB_DSN) as SPOOL_DB_OWNER (default spool_hub) with
# SPOOL_DB_OWNER_PASSWORD, on SPOOL_DB_NAME (default spool_hub), read from the
# self-host .env that do_secrets_seed_none writes (mode 600, never sourced).
# Prints nothing and returns 1 when a part is missing; no value is logged.
do_db_dsn_read_none() {
  case "${1-}" in
    runtime) [[ -n "${SPOOL_HUB_DB_DSN:-}" ]] || return 1; printf '%s' "$SPOOL_HUB_DB_DSN" ;;
    owner)
      # shellcheck disable=SC2034 # statef: set by spl_secrets_none_paths, unused here
      local envf statef pw
      # shellcheck source=../../../src/bash/run/spl-secrets-check.func.sh
      declare -F spl_secrets_none_paths >/dev/null ||
        source "${BASH_SOURCE[0]%/*}/../../../src/bash/run/spl-secrets-check.func.sh"
      spl_secrets_none_paths >&2 || return 1
      [[ -n "${SPOOL_HUB_DB_DSN:-}" ]] ||
        { do_log "FATAL SPOOL_HUB_DB_DSN is not set: the owner DSN uses its host and port" >&2; return 1; }
      pw="$(spl_secrets_none_get "$envf" SPOOL_DB_OWNER_PASSWORD)"
      [[ "$(spl_secrets_none_state "$pw")" != empty ]] ||
        { do_log "FATAL no SPOOL_DB_OWNER_PASSWORD in $envf: run ./run -a do_spl_secrets_seed_all" >&2; return 1; }
      SPL_DSN_IN="$SPOOL_HUB_DB_DSN" SPL_PW_IN="$pw" \
        SPL_USER_IN="$(spl_secrets_none_get "$envf" SPOOL_DB_OWNER)" \
        SPL_DB_IN="$(spl_secrets_none_get "$envf" SPOOL_DB_NAME)" python3 -c '
import os, urllib.parse as u
p = u.urlsplit(os.environ["SPL_DSN_IN"]); q = lambda s: u.quote(s, safe="")
host = p.hostname or ""
host = "[%s]" % host if ":" in host else host
if not host: raise SystemExit(1)
print("postgres://%s:%s@%s:%s/%s?sslmode=disable" % (q(os.environ["SPL_USER_IN"] or "spool_hub"),
      q(os.environ["SPL_PW_IN"]), host, p.port or 5432, q(os.environ["SPL_DB_IN"] or "spool_hub")), end="")' ;;
    *) do_log "FATAL usage: do_db_dsn_read_none <runtime|owner>; got: '${1-}'" >&2; return 2 ;;
  esac
}

# spl_local_dsn <dsn> <port> -> the db_dsn local seam: the login of a DSN from
# spl_read_dsn as this box reaches it after spl_sql_proxy_start.
spl_local_dsn() {
  # shellcheck source=spl-cloud-dispatch.func.sh
  declare -F do_spl_cloud_dispatch >/dev/null || source "${BASH_SOURCE[0]%/*}/spl-cloud-dispatch.func.sh"
  do_spl_cloud_dispatch db_dsn local "$@"
}

# do_db_dsn_local_gcp <cloud dsn> <port> -> spl_proxy_dsn: the /cloudsql DSN
# through the local Cloud SQL proxy.
do_db_dsn_local_gcp() { spl_proxy_dsn "$@"; }

# do_db_dsn_local_none <dsn> <port> -> the DSN as given: a plain TCP Postgres,
# no proxy in between. Fails on an empty one.
do_db_dsn_local_none() { [[ -n "${1-}" ]] || return 1; printf '%s' "$1"; }

# spl_proxy_dsn <cloud dsn> <port> -> the same login through the local proxy.
# The cloud DSN is the one 040 documents and 030 runs:
#   postgres://<user>:<pw>@/<db>?host=/cloudsql/<connection_name>
spl_proxy_dsn() {
  local re='^postgres(ql)?://([^@/]+)@/([^?]+)[?]host=/cloudsql/[^&]+$'
  [[ "$1" =~ $re ]] || return 1
  printf 'postgres://%s@127.0.0.1:%s/%s?sslmode=disable' "${BASH_REMATCH[2]}" "$2" "${BASH_REMATCH[3]}"
}

# spl_free_port -> a port on 127.0.0.1 that is free right now (the kernel's pick).
spl_free_port() {
  python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()'
}

# spl_sql_proxy_alive -> 0 while OUR proxy (the pid, or the container) runs.
spl_sql_proxy_alive() {
  if [[ -n "${_SPL_PROXY_PID:-}" ]]; then kill -0 "$_SPL_PROXY_PID" 2>/dev/null
  else [[ "$(docker inspect -f '{{.State.Running}}' "$_SPL_PROXY_CON" 2>/dev/null)" == true ]]; fi
}

# spl_sql_proxy_start -> the db_proxy start seam (spec 076 T005, 4.2): routed by
# do_spl_cloud_dispatch to do_db_proxy_start_<provider>. Callers read
# SPL_PROXY_PORT (and, under none, SPL_PROXY_DSN) afterwards; the adapter runs
# in this shell, so its globals reach them. Stop it with spl_sql_proxy_stop.
spl_sql_proxy_start() {
  # shellcheck source=spl-cloud-dispatch.func.sh
  declare -F do_spl_cloud_dispatch >/dev/null || source "${BASH_SOURCE[0]%/*}/spl-cloud-dispatch.func.sh"
  do_spl_cloud_dispatch db_proxy start
}

# do_db_proxy_start_none -> no proxy (spec 076 section 7): the hub DB is a plain
# TCP Postgres, so SPL_PROXY_PORT=5432 and SPL_PROXY_DSN=$SPOOL_HUB_DB_DSN; no
# process, container or gcloud call is started, and spl_sql_proxy_stop no-ops.
do_db_proxy_start_none() {
  _SPL_PROXY_PID="" _SPL_PROXY_CON=""
  SPL_PROXY_PORT=5432
  # shellcheck disable=SC2034 # read by the caller after spl_sql_proxy_start
  SPL_PROXY_DSN="${SPOOL_HUB_DB_DSN:-}"
  return 0
}

# do_db_proxy_start_gcp -> the Cloud SQL Auth Proxy on 127.0.0.1:$SPL_PROXY_PORT
# for $SPL_SQL_CONN, as $GCP_ACCOUNT. A port the CALLER set is used as given and
# fails at once when it is taken. Without one, each start picks a free port,
# also when an earlier start left its own pick in SPL_PROXY_PORT: that proxy may
# still be up (do_spl_tenant_create keeps one while spl_th_mark_one starts the
# next, SPL-8978). A picked port that turns out taken is replaced, 3 tries.
# Stop it with spl_sql_proxy_stop.
do_db_proxy_start_gcp() {
  local try tries=1 rc why tail_txt
  [[ -n "${SPL_PROXY_PORT:-}" && "$SPL_PROXY_PORT" != "${_SPL_PROXY_PICKED:-}" ]] || tries=3
  for ((try = 1; ; try++)); do
    if ((tries > 1)); then SPL_PROXY_PORT="$(spl_free_port)"; _SPL_PROXY_PICKED="$SPL_PROXY_PORT"; fi
    rc=0 why="" tail_txt=""
    _spl_db_proxy_try_gcp || rc=$?
    ((rc != 0)) || return 0
    ((rc == 2 && try < tries)) || break
    do_log "INFO 127.0.0.1:$SPL_PROXY_PORT was taken, picking another port for the Cloud SQL proxy (try $((try + 1)) of $tries)"
  done
  do_log "FATAL $why"
  [[ -z "$tail_txt" ]] || printf '%s\n' "$tail_txt"
  return 1
}

# _spl_db_proxy_try_gcp -> one start on $SPL_PROXY_PORT: 0 up, 2 the port is
# taken, 1 any other failure; the reason goes to the caller's why and tail_txt.
# The access token goes through the environment (CSQL_PROXY_TOKEN), never argv.
# A cloud-sql-proxy binary on PATH wins; otherwise the cnf image runs in docker
# on the host net, its name unique per port (a nested or retried start has the
# same $$). "Up" means a listener on the port AND our proxy still alive: a proxy
# that lost the port to a concurrent run dies on bind, and its listener is not
# ours (2026-10-04: the fixed 55499 let one env's DSN meet another run's instance).
_spl_db_proxy_try_gcp() {
  local log="$SPL_STATE_DIR/sql-proxy.log"
  [[ "$SPL_PROXY_PORT" =~ ^[0-9]+$ ]] || { why="no free local port for the Cloud SQL proxy"; return 1; }
  _SPL_PROXY_PID="" _SPL_PROXY_CON=""
  if (exec 3<>"/dev/tcp/127.0.0.1/$SPL_PROXY_PORT") 2>/dev/null; then
    why="127.0.0.1:$SPL_PROXY_PORT is already in use (set SPL_PROXY_PORT)"; return 2
  fi
  CSQL_PROXY_TOKEN="$(gcloud auth print-access-token --account="$GCP_ACCOUNT" 2>/dev/null)"
  [[ -n "$CSQL_PROXY_TOKEN" ]] || { why="no access token for $GCP_ACCOUNT"; return 1; }
  export CSQL_PROXY_TOKEN
  if command -v cloud-sql-proxy >/dev/null; then
    cloud-sql-proxy --address 127.0.0.1 --port "$SPL_PROXY_PORT" "$SPL_SQL_CONN" >"$log" 2>&1 &
    _SPL_PROXY_PID=$!
  else
    _SPL_PROXY_CON="$SPL_ORG_APP-$ENV-sql-proxy-$$-$SPL_PROXY_PORT"
    docker run -d --rm --name "$_SPL_PROXY_CON" --network host -e CSQL_PROXY_TOKEN "$SPL_SQL_PROXY_IMAGE" \
      --address 127.0.0.1 --port "$SPL_PROXY_PORT" "$SPL_SQL_CONN" >/dev/null ||
      { unset CSQL_PROXY_TOKEN; why="could not start $SPL_SQL_PROXY_IMAGE"; return 1; }
  fi
  unset CSQL_PROXY_TOKEN
  for _ in $(seq 1 60); do
    spl_sql_proxy_alive || break
    if (exec 3<>"/dev/tcp/127.0.0.1/$SPL_PROXY_PORT") 2>/dev/null; then
      sleep 0.5  # a proxy that failed to bind exits within this; a bound one stays
      spl_sql_proxy_alive || break
      do_log "INFO Cloud SQL proxy up: 127.0.0.1:$SPL_PROXY_PORT -> $SPL_SQL_CONN"; return 0
    fi
    sleep 0.5
  done
  if spl_sql_proxy_alive; then
    why="the Cloud SQL proxy did not listen on 127.0.0.1:$SPL_PROXY_PORT"
    spl_sql_proxy_stop; return 1
  fi
  why="the Cloud SQL proxy on 127.0.0.1:$SPL_PROXY_PORT exited (port taken by another run?); not using its listener. Proxy log tail:"
  if [[ -n "$_SPL_PROXY_PID" ]]; then tail_txt="$(tail -n 5 "$log" 2>/dev/null)"
  else tail_txt="$(docker logs --tail 5 "$_SPL_PROXY_CON" 2>&1)"; fi
  spl_sql_proxy_stop
  # lost on bind: its log says so, or (a --rm container leaves no log) the port has a listener
  [[ "$tail_txt" != *"address already in use"* ]] || return 2
  ! (exec 3<>"/dev/tcp/127.0.0.1/$SPL_PROXY_PORT") 2>/dev/null || return 2
  return 1
}

spl_sql_proxy_stop() {
  [[ -n "${_SPL_PROXY_PID:-}" ]] && { kill "$_SPL_PROXY_PID" 2>/dev/null || true; }
  [[ -n "${_SPL_PROXY_CON:-}" ]] && { docker stop "$_SPL_PROXY_CON" >/dev/null 2>&1 || true; }
  _SPL_PROXY_PID="" _SPL_PROXY_CON=""
  return 0
}

# spl_pg_env <dsn> <cmd> [args] -> runs <cmd> with the DSN's login in PG* env
# vars (PGUSER, PGPASSWORD, PGHOST, PGPORT, PGDATABASE), so a password never
# sits in an argv that `ps` shows: not psql's, and not python3's, which gets the
# DSN in the environment of its one call (never on stdin: that is <cmd>'s). For
# the local proxy DSN of spl_proxy_dsn.
spl_pg_env() {
  local parts
  parts="$(SPL_PG_DSN_IN="$1" python3 -c '
import os, urllib.parse as u
p = u.urlsplit(os.environ["SPL_PG_DSN_IN"])
print("\n".join([u.unquote(p.username or ""), u.unquote(p.password or ""), p.hostname or "", str(p.port or 5432), p.path.lstrip("/")]))
')" || return 1
  shift
  local -a f
  mapfile -t f <<<"$parts"
  PGUSER="${f[0]}" PGPASSWORD="${f[1]}" PGHOST="${f[2]}" PGPORT="${f[3]}" PGDATABASE="${f[4]}" \
    PGSSLMODE=disable PGCONNECT_TIMEOUT=15 "$@"
}

# spl_via_proxy <cmd> [args] -> as the pinned $GCP_ACCOUNT (do_gcp_pin_account:
# the env's project SA), runs <cmd> with SPL_PROXY_DSN set to the hub DB's
# login through a local Cloud SQL proxy, then stops the proxy. The DSN lives in
# the environment of <cmd> only, never argv or a log.
spl_via_proxy() {
  local cloud_dsn dsn rc=0
  cloud_dsn="$(spl_read_dsn)"
  [[ -n "$cloud_dsn" ]] || { do_log "FATAL cannot read $SPL_DSN_SECRET in $SPL_PROJECT as $GCP_ACCOUNT"; return 1; }
  spl_sql_proxy_start || return 1
  dsn="$(spl_local_dsn "$cloud_dsn" "$SPL_PROXY_PORT")" ||
    { spl_sql_proxy_stop; do_log "FATAL the DSN in $SPL_DSN_SECRET is not postgres://<user>:<pw>@/<db>?host=/cloudsql/<conn>"; return 1; }
  SPL_PROXY_DSN="$dsn" "$@" || rc=$?
  spl_sql_proxy_stop
  return $rc
}

# spl_db_runtime_local -> the caller's $dsn becomes the hub runtime login as
# this box reaches it (spec 076 T008). Under gcp that is spl_proxy_dsn after
# the Cloud SQL proxy; under none it is the local Postgres DSN. No gcloud call
# is made here under none. The caller stops the proxy with spl_sql_proxy_stop.
spl_db_runtime_local() {
  local cloud_dsn
  cloud_dsn="$(spl_read_dsn)"
  [[ -n "$cloud_dsn" ]] || {
    do_log "FATAL cannot read $SPL_DSN_SECRET in $SPL_PROJECT as ${GCP_ACCOUNT:-}"
    return 1
  }
  spl_sql_proxy_start || return 1
  # shellcheck disable=SC2034 # the caller's dsn, via dynamic scope
  dsn="$(spl_local_dsn "$cloud_dsn" "$SPL_PROXY_PORT")" || {
    spl_sql_proxy_stop
    do_log "FATAL unexpected DSN shape in $SPL_DSN_SECRET"
    return 1
  }
}

# The 025 system role ids (hub internal/rbac RoleIDs, rdb 0021 + 0039 + 0439), for
# messages and @param lines; the hub DB (rbac_roles FK) is the authority.
# shellcheck disable=SC2034 # read by spl-hub-invite.func.sh:39, spl-tenant-member-add.func.sh:90, spl-tenant-member-role.func.sh:29
SPL_ROLE_IDS='biz_owner|product_owner|admin|developer|tester|pure_agent|biz_customer|regular_user|architect|visitor'

# spl_role_id <role>: prints the 025 role id (legacy owner|member mapped),
# or fails on a malformed id. Existence is the hub DB's call (rbac_roles FK).
spl_role_id() {
  local r="$1"
  case "$r" in owner) r=biz_owner ;; member) r=developer ;; esac
  [[ "$r" =~ ^[a-z][a-z0-9_]{0,31}$ ]] || return 1
  printf '%s' "$r"
}
