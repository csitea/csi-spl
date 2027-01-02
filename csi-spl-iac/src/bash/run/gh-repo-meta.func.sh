#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Set GitHub repository description, homepage and topics from cnf
# @description (env.github + env.dns.BASE_DOMAIN, SPL-10488). Dry run unless
# @description DRY_RUN=0. Exit: 0 ok, 1 refused or failed.
# @param GH_REPO (optional) - <owner>/<repo>, default: origin remote
# @param GH_META_CNF (optional) - cnf yaml path, default all.env.yaml
# @param DRY_RUN (optional) - 1 (default) prints the plan only; 0 applies
# @example ./run -a do_gh_repo_meta
# @example DRY_RUN=0 ./run -a do_gh_repo_meta
#------------------------------------------------------------------------------

_grm_cnf_read() {
  local cnf="$1" base_domain raw_home n
  [[ -f "$cnf" ]] || { do_log "FATAL cnf file not found: $cnf"; return 1; }
  _grm_desc="$(yq -r '.env.github.description // ""' "$cnf" 2>/dev/null)"
  [[ -n "$_grm_desc" && "$_grm_desc" != null ]] || { do_log "FATAL env.github.description is empty in $cnf (refusing to clear)"; return 1; }
  ((${#_grm_desc} <= 160)) || { do_log "FATAL env.github.description exceeds 160 chars (${#_grm_desc})"; return 1; }
  raw_home="$(yq -r '.env.github.homepage // ""' "$cnf" 2>/dev/null)"
  if [[ -n "$raw_home" && "$raw_home" != null ]]; then
    _grm_home="$raw_home"
  else
    base_domain="$(yq -r '.env.dns.BASE_DOMAIN // ""' "$cnf" 2>/dev/null)"
    [[ -n "$base_domain" && "$base_domain" != null ]] || { do_log "FATAL env.dns.BASE_DOMAIN is empty in $cnf"; return 1; }
    _grm_home="https://$base_domain"
  fi
  [[ "$_grm_home" =~ ^https?:// ]] || { do_log "FATAL homepage must start with http(s)://, got '$_grm_home'"; return 1; }
  _grm_topics="$(yq -o=json '.env.github.topics // []' "$cnf" 2>/dev/null | jq -c 'map(select(type == "string" and length > 0)) | unique | sort')" || return 1
  n="$(jq -r 'length' <<<"$_grm_topics")"
  ((n >= 1 && n <= 5)) || { do_log "FATAL env.github.topics must have 1..5 entries in $cnf, got $n"; return 1; }
}

_grm_live_read() {
  local live; live="$(gh repo view "$1" --json description,homepageUrl,repositoryTopics 2>&1)" \
    || { do_log "FATAL cannot read $1 via gh: $live"; return 1; }
  _grm_cur_desc="$(jq -r '.description // ""' <<<"$live")" || return 1
  _grm_cur_home="$(jq -r '.homepageUrl // ""' <<<"$live")" || return 1
  _grm_cur_topics="$(jq -c '[.repositoryTopics // [] | .[] | .name] | unique | sort' <<<"$live")" || return 1
}

_grm_apply() {
  local repo="$1" dry="$2" changed=0 err
  [[ "$_grm_cur_desc" != "$_grm_desc" ]] && { do_log "INFO $repo description: '$_grm_cur_desc' -> '$_grm_desc'"; changed=1; }
  [[ "$_grm_cur_home" != "$_grm_home" ]] && { do_log "INFO $repo homepage: '$_grm_cur_home' -> '$_grm_home'"; changed=1; }
  [[ "$_grm_cur_topics" != "$_grm_topics" ]] && { do_log "INFO $repo topics: $_grm_cur_topics -> $_grm_topics"; changed=1; }
  ((changed)) || { do_log "OK $repo metadata unchanged"; return 0; }
  [[ "$dry" == 1 ]] && { do_log "OK DRY_RUN would update $repo metadata (re-run with DRY_RUN=0)"; return 0; }
  if [[ "$_grm_cur_desc" != "$_grm_desc" || "$_grm_cur_home" != "$_grm_home" ]]; then
    err="$(jq -n --arg d "$_grm_desc" --arg h "$_grm_home" '{description: $d, homepage: $h}' | gh api -X PATCH "repos/$repo" --input - 2>&1)" \
      || { do_log "FATAL cannot update $repo description/homepage: $err"; return 1; }
  fi
  if [[ "$_grm_cur_topics" != "$_grm_topics" ]]; then
    err="$(jq -n --argjson t "$_grm_topics" '{names: $t}' | gh api -X PUT "repos/$repo/topics" --input - 2>&1)" \
      || { do_log "FATAL cannot update $repo topics: $err"; return 1; }
  fi
  _grm_live_read "$repo" || return 1
  [[ "$_grm_cur_desc" == "$_grm_desc" && "$_grm_cur_home" == "$_grm_home" && "$_grm_cur_topics" == "$_grm_topics" ]] \
    || { do_log "FATAL read-back of $repo metadata does not match wanted values"; return 1; }
  do_log "OK $repo metadata updated"
}

do_gh_repo_meta() {
  local dry="${DRY_RUN:-1}" repo cnf
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got '$dry'"; return 1; }
  do_require_bin gh jq yq || return 1
  # shellcheck source=gh-set-ci-vars.func.sh
  declare -F _gscv_repo >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/gh-set-ci-vars.func.sh"
  repo="$(_gscv_repo "${GH_REPO:-}")"
  [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { do_log "FATAL no <owner>/<repo>: set GH_REPO (got '$repo')"; return 1; }
  cnf="${GH_META_CNF:-$PROJ_PATH/../csi-spl-cnf/csi-spl/all.env.yaml}"
  local _grm_desc="" _grm_home="" _grm_topics="" _grm_cur_desc="" _grm_cur_home="" _grm_cur_topics=""
  _grm_cnf_read "$cnf" && _grm_live_read "$repo" && _grm_apply "$repo" "$dry"
}
