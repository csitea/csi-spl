#!/bin/bash
#------------------------------------------------------------------------------
# @description Copy an agent CLI login (agy, claude, grok) from one box to another
# @description (SPL-6487; owner HUM-10 t1 2d0a9f79 msg 72a9aaee: "A - New
# @description generic do_spl_agent_cred_sync; login2-sync becomes a wrapper",
# @description "N - No, on demand only"); for agy the cron row agy-cred-sync
# @description pushes this box's login to each SPOOL_LOGIN_PEERS tag every
# @description minute (SPL-7877, owner HUM-10 2026-12-13: "make sure you have
# @description the script which automatically updates the same auth to the sat
# @description box"); the grok cron row does the same push (SPL-8611). Claude
# @description stays on demand here. One direction,
# @description CRED_SRC_BOX -> CRED_DST_BOX, box tags; one of them is this box
# @description (SPOOL_BOX_TAG), the other a peer of box.env (SPOOL_LOGIN_PEERS
# @description or SPOOL_LOGIN2_PEER, <tag>=<ssh dest>), reached over ssh from
# @description here. The files of a login are cnf, per vendor and slot
# @description (env.box.agent_cred_sync), each under the agent user's home as
# @description getent reads it on its own box. Every file op is
# @description agent-login-cred.sh's (its f-ops), run as the agent user.
# @description Guards (those of do_spl_agent_login2_sync, SPL-2943/3023/5695):
# @description   1. newer only: copied when the source token's expiry (cnf
# @description      expiry, a jq path: claude claudeAiOauth.expiresAt, agy
# @description      token.expiry, grok the latest expires_at, SPL-8037) is
# @description      later than the target's, or the target
# @description      has none; equal files = up to date. A source file missing
# @description      = REFUSED, exit 2.
# @description   1b. agy (SPL-7877): cnf markers are empty files the login needs
# @description      beside its files (agy's unified sign-in reads its token only
# @description      with its session marker); one missing on the target is made
# @description      (empty, 600) with the copy, or alone when the files are the
# @description      same, and removed again by a roll back. cnf legacy is the
# @description      file list of the older login form: used, without markers,
# @description      when the source has no file 1 of the login.
# @description   2. claude by account label (acct-<8 hex>): slot main is never
# @description      written with another label (REFUSED, exit 2); slot 2 with
# @description      another label is replaced at once (a stale account).
# @description      CRED_REPLACE_ACCOUNT=<owner msg id> (SPL-7116, owner HUM-10
# @description      t1 f6cd98ad msg 4b6e759e) replaces a main login of another
# @description      known label, even with an older token; one unknown is still
# @description      REFUSED. Guards 3 and 4 hold for it as for any copy.
# @description      With CRED_REPLACE_TRUSTED (the Auth Replicator's standing
# @description      go, SPL-8387, owner HUM-10 msg d39c2734 and msgs 2e1298b8,
# @description      176565ca) the go holds only when BOTH accounts' emails are
# @description      on that list (sha256 of the lowercased address, compared
# @description      in the f-op facctmail: no address on argv or in a line),
# @description      else REFUSED, exit 2; and guard 1 still holds (never an
# @description      older token).
# @description   3. each file temp + mv as the agent user, mode 600, the old
# @description      one kept as <file>.bak-cred-<UTC>.
# @description   4. after the copy one headless prompt on the target box as the
# @description      agent user (`agy -p` / `claude -p` / `grok -p`); not ok = every file put
# @description      back from its .bak (a new one removed), exit 1.
# @description   5. CRED_ALWAYS=1 (the Auth Replicator, SPL-8156, owner HUM-10
# @description      t1 45c362c9 msg 2f0d2487: "I want the login auth to BE
# @description      replicate even if nothing has changed"): the same files
# @description      are written again (guard 3; no proof: the bytes did not
# @description      change); a source of the SAME expiry, or over a target
# @description      token that names no expiry (claude writes expiresAt 0
# @description      on "could not be refreshed"), is copied; a proof that
# @description      says limited (signed in, usage limit spent) keeps the
# @description      copy. An older source, another account label and every
# @description      other guard still hold.
# @description   6. CRED_REPLACE_ONLY=acct-<8 hex> (SPL-9889): the go holds
# @description      only while the target is still that account: read here, and
# @description      again on the target box directly before each write, with
# @description      the token file's sha; else REFUSED, exit 2, and a login
# @description      signed in meanwhile stays, also when the proof fails (two
# @description      sign-ins the put back cannot tell: spec 058 auth-replicator 2.6).
# @description      LOGIN_CLAUDE_BIN names the claude of the proof.
# @description   7. (SPL-10460) a claude source without a renewal token never
# @description      replaces the same login with one on a target that renews: the
# @description      target's helper keeps its file, one line, no proof, exit 0.
# @description Prints only sha prefixes, the account label and the expiry: never
# @description content. CRED_VENDOR=claude CRED_SLOT=2 with no box is the
# @description second-folder sync of box.env: do_spl_agent_login2_sync, whose
# @description thin wrapper this is. Dry run unless DRY_RUN=0.
# @param CRED_VENDOR (required) - agy, claude or grok (a vendor of cnf env.box.agent_cred_sync)
# @param CRED_SRC_BOX (optional) - the box tag the login is copied from; needed with CRED_DST_BOX
# @param CRED_DST_BOX (optional) - the box tag the login is copied to
# @param CRED_SLOT (optional) - the target's slot: main (default), or 2 for claude, its second config folder; the source is always its main login
# @param CRED_REPLACE_ACCOUNT (optional) - the owner's msg id (a lowercase UUID) whose go replaces a main login of another known account label; not a lowercase UUID = FATAL, exit 1
# @param CRED_REPLACE_TRUSTED (optional) - with CRED_REPLACE_ACCOUNT: the trusted accounts, a comma list of the sha256 (64 hex) of each lowercased email, or "none"; set = the go is a standing one: only between two listed accounts, never an older token; else FATAL, exit 1
# @param CRED_REPLACE_ONLY (optional) - with CRED_REPLACE_ACCOUNT, slot main: the one account label (acct-<8 hex>) the go may replace; else FATAL, exit 1
# @param LOGIN_CLAUDE_BIN (optional) - claude: the absolute path, on the target box, of the program the proof runs, whatever the PATH holds; no executable file = FATAL, exit 1, nothing written
# @param CRED_ALWAYS (optional) - 1: write the login also when it is the same or of the same expiry (never an older one); default 0
# @param CRED_AGENT_USER (optional) - default SPOOL_AGENT_USER (env, else box.env), else this user
# @param DRY_RUN (optional) - 1 (default) or 0
# @param CRED_SYNC_CNF (optional) - default <checkout>/<org>-<app>-cnf/<org>-<app>/all.env.yaml
# @param CRED_PEERS (optional) - "<tag>=<ssh dest>,..." in place of box.env's peers
# @param CRED_PEER_CMD (optional, tests) - runs a helper op on a peer in place of ssh: <dest> <op> <args...>
# @param CRED_AGENT_HOME (optional, tests) - the agent user's home here (default: from getent)
# @param CRED_SUDO (optional, tests) - the prefix that runs as the agent user here ("" = none)
# @example CRED_VENDOR=agy CRED_SRC_BOX=<this box tag> CRED_DST_BOX=<peer tag> ./run -a do_spl_agent_cred_sync
# @example CRED_VENDOR=claude CRED_SLOT=2 CRED_SRC_BOX=<peer tag> CRED_DST_BOX=<this box tag> DRY_RUN=0 ./run -a do_spl_agent_cred_sync
# @example CRED_VENDOR=claude CRED_SRC_BOX=<peer tag> CRED_DST_BOX=<this box tag> CRED_REPLACE_ACCOUNT=<owner msg id> ./run -a do_spl_agent_cred_sync
#------------------------------------------------------------------------------
# _cs_deps: the login2 sync (its _l2_ helpers), sourced on the first call so
# the ./run loader keeps this file lazy (spec 027, p8-01)
_cs_deps() {
  declare -F _l2_sync >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-agent-login2-sync.func.sh"
}

do_spl_agent_cred_sync() {
  local vendor="${CRED_VENDOR:-}" slot="${CRED_SLOT:-main}" dry="${DRY_RUN:-1}"
  _cs_deps
  if [[ "$vendor" == claude && "$slot" == 2 && -z "${CRED_SRC_BOX:-}${CRED_DST_BOX:-}" ]]; then
    [[ -z "${CRED_REPLACE_ONLY:-}" ]] || { do_log "FATAL CRED_REPLACE_ONLY must be acct-<8 hex>, with CRED_REPLACE_ACCOUNT and slot main: nothing copied"; return 1; }
    _l2_sync; return
  fi
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  CS_REPLACE="${CRED_REPLACE_ACCOUNT:-}"
  [[ -z "$CS_REPLACE" || "$CS_REPLACE" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] ||
    { do_log "FATAL CRED_REPLACE_ACCOUNT must be the owner's msg id, a lowercase UUID: nothing copied"; return 1; }
  CS_TRUSTED="${CRED_REPLACE_TRUSTED:-}"
  [[ -z "$CS_TRUSTED" || ( -n "$CS_REPLACE" && "$CS_TRUSTED" =~ ^(none|[0-9a-f]{64}(,[0-9a-f]{64})*)$ ) ]] ||
    { do_log "FATAL CRED_REPLACE_TRUSTED must be none or a comma list of sha256 hex, with CRED_REPLACE_ACCOUNT: nothing copied"; return 1; }
  CS_ONLY="${CRED_REPLACE_ONLY:-}"; CS_PBIN=""; [[ "$vendor" == claude ]] && CS_PBIN="${LOGIN_CLAUDE_BIN:-}"
  [[ -z "$CS_ONLY" || ( -n "$CS_REPLACE" && "$slot" == main && "$CS_ONLY" =~ ^acct-[0-9a-f]{8}$ ) ]] ||
    { do_log "FATAL CRED_REPLACE_ONLY must be acct-<8 hex>, with CRED_REPLACE_ACCOUNT and slot main: nothing copied"; return 1; }
  CS_ALWAYS="${CRED_ALWAYS:-0}"; CS_RESAME=0
  [[ "$CS_ALWAYS" == 0 || "$CS_ALWAYS" == 1 ]] || { do_log "FATAL CRED_ALWAYS must be 0 or 1, got: '$CS_ALWAYS'"; return 1; }
  CS_NAME="$vendor $slot ${CRED_SRC_BOX:-?} -> ${CRED_DST_BOX:-?}"
  _cs_cnf "$vendor" "$slot" || return 2
  _cs_boxes || return 2
  _cs_user || return 1
  CS_DRY="$dry"
  _cs_sync
}

_cs_say() { echo "cred-sync[$CS_NAME]: $*"; }

# The cnf of the vendor: the source's main slot (CS_SFILES, CS_SACCT) and the
# target's slot (CS_FILES, CS_ACCT, CS_EXP, CS_PROOF, CS_PENV, CS_PARGS).
_cs_cnf() {
  local vendor="$1" slot="$2" cnf j m
  [[ "$vendor" =~ ^[a-z0-9]+$ && "$slot" =~ ^[a-z0-9]+$ ]] || { _cs_say "REFUSED CRED_VENDOR and CRED_SLOT are names, got '$vendor' '$slot'"; return 1; }
  [[ "$(basename "${PROJ_PATH:?PROJ_PATH unset}")" =~ ^([a-z]+-[a-z]+)-orc$ ]] || { _cs_say "FATAL cannot read <org>-<app> from $PROJ_PATH"; return 1; }
  cnf="${CRED_SYNC_CNF:-$APP_PATH/${BASH_REMATCH[1]}-cnf/${BASH_REMATCH[1]}/all.env.yaml}"
  j="$(yq -o json ".env.box.agent_cred_sync.\"$vendor\".\"$slot\" // null" "$cnf" 2>/dev/null)"
  jq -e '.files | arrays | length > 0' >/dev/null 2>&1 <<<"$j" ||
    { _cs_say "REFUSED no cnf env.box.agent_cred_sync.$vendor.$slot.files ($vendor $slot is no vendor slot)"; return 1; }
  m="$(yq -o json ".env.box.agent_cred_sync.\"$vendor\".main // null" "$cnf" 2>/dev/null)"
  mapfile -t CS_FILES < <(jq -r '.files[]' <<<"$j"); mapfile -t CS_SFILES < <(jq -r '.files // [] | .[]' <<<"$m")
  CS_SACCT="$(jq -r '.account // ""' <<<"$m")"
  CS_EXP="$(jq -r '.expiry // ""' <<<"$j")"; CS_ACCT="$(jq -r '.account // ""' <<<"$j")"
  CS_PROOF="$(jq -r '.proof // ""' <<<"$j")"; CS_PENV="$(jq -r '.proof_env // "-"' <<<"$j")"
  mapfile -t CS_PARGS < <(jq -r '.proof_args // [] | .[]' <<<"$j")
  mapfile -t CS_MARKS < <(jq -r '.markers // [] | .[]' <<<"$j"); mapfile -t CS_LEGACY < <(jq -r '.legacy // [] | .[]' <<<"$j")
  [[ -n "$CS_PROOF" && -n "$CS_EXP" ]] || { _cs_say "REFUSED no cnf proof CLI or expiry for $vendor $slot"; return 1; }
  [[ ${#CS_SFILES[@]} == "${#CS_FILES[@]}" && "${CS_SACCT:+a}" == "${CS_ACCT:+a}" ]] ||
    { _cs_say "REFUSED cnf $vendor main and $slot differ in their files or account"; return 1; }
}

# CS_SRC / CS_DST: "here" or the peer's ssh destination.
_cs_boxes() {
  local s="${CRED_SRC_BOX:-}" d="${CRED_DST_BOX:-}" here t
  [[ -n "$s" && -n "$d" ]] || { _cs_say "REFUSED CRED_SRC_BOX and CRED_DST_BOX are both needed"; return 1; }
  for t in "$s" "$d"; do [[ "$t" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { _cs_say "REFUSED '$t' is no box tag"; return 1; }; done
  [[ "$s" != "$d" ]] || { _cs_say "REFUSED the source and the target are the same box"; return 1; }
  here="${SPOOL_BOX_TAG:-$(sed -n 's/^SPOOL_BOX_TAG=//p' "$(_l2_box_env)" 2>/dev/null | tail -1 | tr -d "\"' ")}"
  [[ "$s" == "$here" || "$d" == "$here" ]] || { _cs_say "REFUSED neither box is this one (${here:-no SPOOL_BOX_TAG}): the copy runs from one of them"; return 1; }
  CS_SRC="$(_cs_dest "$s" "$here")"; CS_DST="$(_cs_dest "$d" "$here")"
  [[ -n "$CS_SRC" && -n "$CS_DST" ]] || { _cs_say "REFUSED no ssh destination for the peer (cnf env.box.login_check.peers, or SPOOL_LOGIN_PEERS=<tag>=<dest> in box.env)"; return 1; }
}

_cs_dest() {
  local p
  [[ "$1" == "$2" ]] && { echo here; return; }
  if [[ -n "${CRED_PEERS+x}" ]]; then p="$CRED_PEERS"
  else
    declare -F spl_login_peers >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-box-config.func.sh" || return 1
    p="$(unset LOGIN_PEERS; SPOOL_BOX_ENV="$(_l2_box_env)" spl_login_peers
      sed -n 's/^SPOOL_LOGIN2_PEER=//p' "$(_l2_box_env)" 2>/dev/null | tr -d "\"'")"
  fi
  awk -F= -v t="$1" '$1 == t { v = substr($0, length(t) + 2) } END { if (v != "") print v }' <<<"${p//[, ]/$'\n'}"
}

_cs_user() {
  local u="${CRED_AGENT_USER:-${SPOOL_AGENT_USER:-}}"
  [[ -n "$u" ]] || u="$(sed -n 's/^SPOOL_AGENT_USER=\([a-z_][a-z0-9_-]*\)$/\1/p' "$(_l2_box_env)" 2>/dev/null | tail -1)"
  [[ -n "$u" ]] || u="$(id -un)"
  [[ "$u" =~ ^[a-z_][a-z0-9_-]*$ ]] || { _cs_say "FATAL '$u' is no user name"; return 1; }
  CS_USER="$u"
}

# _cs_at here|<dest> OP ARG...: one agent-login-cred.sh op on that box.
_cs_at() {
  local at="$1" helper="$PROJ_PATH/src/bash/scripts/agent-login-cred.sh" e=() a; shift
  if [[ "$at" == here ]]; then
    e=(LOGIN_AGENT_USER="$CS_USER" LOGIN_BOX_ENV="${LOGIN_BOX_ENV:-$(_l2_box_env)}")
    [[ -n "${CRED_AGENT_HOME:-}" ]] && e+=(LOGIN_AGENT_HOME="$CRED_AGENT_HOME")
    [[ -n "${CRED_SUDO+x}" ]] && e+=(LOGIN_SUDO="$CRED_SUDO")
    env "${e[@]}" bash "$helper" "$@"; return
  fi
  if [[ -n "${CRED_PEER_CMD:-}" ]]; then bash -c "$CRED_PEER_CMD \"\$@\"" _ "$at" "$@"; return; fi
  a="$(printf ' %q' "$@")"
  # the peer reads its own agent user from its box.env unless CRED_AGENT_USER names one
  ssh -o BatchMode=yes -o ConnectTimeout="${LOGIN_SSH_TIMEOUT:-30}" "$at" \
    "${CRED_AGENT_USER:+LOGIN_AGENT_USER=$(printf '%q' "$CRED_AGENT_USER") }bash -c $(printf '%q' "$(cat "$helper")") _$a"
}

# The source has no file 1 of the login and the cnf names a legacy file
# list: that older login form is synced, without markers.
_cs_form() {
  ((${#CS_LEGACY[@]})) || return 0
  [[ "$(_cs_at "$CS_SRC" fstat "${CS_SFILES[0]}" 2>/dev/null)" == none ]] || return 0
  CS_FILES=("${CS_LEGACY[@]}"); CS_SFILES=("${CS_LEGACY[@]}"); CS_MARKS=()
  _cs_say "INFO the source has no file 1 of the login: its legacy form (${#CS_LEGACY[@]} files, no marker) is synced"
}

# CS_MNEW: the cnf markers the target lacks; one that cannot be read is REFUSED.
_cs_marks() {
  local f m
  CS_MNEW=()
  for f in "${CS_MARKS[@]}"; do
    m="$(_cs_at "$CS_DST" fhas "$f" 2>/dev/null)"
    [[ "$m" == yes ]] && continue
    [[ "$m" == no ]] || { _cs_say "REFUSED the target's marker cannot be read (${m:-unreachable}): nothing copied"; return 2; }
    CS_MNEW+=("$f")
  done
}

# Read both sides (CS_SSHA CS_DSHA CS_DNEW CS_SEXP CS_DEXP CS_SAME CS_SLAB CS_DLAB
# CS_ANEW); what cannot be read, or names no expiry at the source, is REFUSED.
_cs_read() {
  local i f sst dst ast
  _cs_form; _cs_marks || return 2
  CS_SSHA=(); CS_DSHA=(); CS_DNEW=(); CS_SEXP=0; CS_DEXP=0; CS_SAME=1; CS_SLAB=""; CS_DLAB=""; CS_ANEW=0
  for i in "${!CS_FILES[@]}"; do
    f="${CS_FILES[$i]}"
    sst="$(_cs_at "$CS_SRC" fstat "${CS_SFILES[$i]}" "$( ((i == 0)) && echo "$CS_EXP")" 2>/dev/null)"
    dst="$(_cs_at "$CS_DST" fstat "$f" "$( ((i == 0)) && echo "$CS_EXP")" 2>/dev/null)"
    [[ "$sst" =~ ^[0-9a-f]{12}\ [0-9]+$ ]] || { _cs_say "REFUSED the source has no file $((i + 1)) of ${#CS_FILES[@]} of the login (${sst:-unreachable}): nothing copied"; return 2; }
    [[ "$dst" == none || "$dst" =~ ^[0-9a-f]{12}\ [0-9]+$ ]] || { _cs_say "REFUSED the target's file $((i + 1)) cannot be read (${dst:-unreachable}): nothing copied"; return 2; }
    CS_SSHA+=("${sst%% *}"); CS_DSHA+=("${dst%% *}"); CS_DNEW+=("$([[ "$dst" == none ]] && echo 1 || echo 0)")
    [[ "${sst%% *}" == "${dst%% *}" ]] || CS_SAME=0
    ((i == 0)) && { CS_SEXP="${sst##* }"; [[ "$dst" == none ]] || CS_DEXP="${dst##* }"; }
  done
  ((CS_SEXP > 0)) || { _cs_say "REFUSED the source token names no expiry (cnf expiry $CS_EXP): nothing copied"; return 2; }
  [[ -n "$CS_ACCT" ]] || return 0
  CS_SLAB="$(_cs_at "$CS_SRC" facct "$CS_SACCT" 2>/dev/null)"; CS_DLAB="$(_cs_at "$CS_DST" facct "$CS_ACCT" 2>/dev/null)"
  ast="$(_cs_at "$CS_DST" fstat "$CS_ACCT" 2>/dev/null)"
  [[ "$CS_SLAB" =~ ^acct-[0-9a-f]{8}$ ]] || { _cs_say "REFUSED the source login names no account (${CS_SLAB:-unreachable}): nothing copied"; return 2; }
  [[ "$CS_DLAB" =~ ^(none|acct-[0-9a-f]{8})$ && ( "$ast" == none || "$ast" =~ ^[0-9a-f]{12}\ [0-9]+$ ) ]] ||
    { _cs_say "REFUSED the target's account cannot be read (${CS_DLAB:-unreachable}): nothing copied"; return 2; }
  [[ "$ast" == none ]] && CS_ANEW=1
  return 0
}

# Decide (guards 1 and 2), then copy and prove.
_cs_sync() {
  local what main=0 swap=0 u
  [[ "${CRED_SLOT:-main}" == main ]] && main=1
  [[ -z "$CS_PBIN" || "$(_cs_at "$CS_DST" fexec "$CS_PBIN" 2>/dev/null)" == yes ]] ||
    { _cs_say "FATAL LOGIN_CLAUDE_BIN is no absolute path of an executable file on the target: nothing copied"; return 1; }
  _cs_read || return
  [[ -z "$CS_ONLY" || "$CS_DLAB" == "$CS_ONLY" ]] ||
    { _cs_say "REFUSED the target's main login (${CS_DLAB:-none}) is not the account named to be replaced ($CS_ONLY): nothing copied"; return 2; }
  u="$(_l2_utc $((CS_SEXP * 1000)))"
  if ((main)) && [[ -n "$CS_SLAB" && "$CS_DLAB" != "$CS_SLAB" ]]; then
    [[ "$CS_DLAB" != none && -z "${CS_REPLACE:-}" ]] && { _cs_say "REFUSED the target's main login is another account ($CS_DLAB, the source $CS_SLAB): a main login is never written with another label"; return 2; }
    [[ "$CS_DLAB" != none ]] && swap=1
    ((swap)) && [[ -n "$CS_TRUSTED" ]] && { _cs_trusted_pair || return 2; }
    ((swap)) || [[ "${CS_DNEW[0]}" == 1 ]] || { _cs_say "REFUSED the target's main login names no account: its label is unknown, nothing copied"; return 2; }
  fi
  if ((swap)) && [[ -z "$CS_TRUSTED" ]]; then _cs_swap_info; what="replaced the account $CS_DLAB with $CS_SLAB on the owner's go, expires $u"
  elif ((swap)) && ((CS_SAME)); then what="the token files the same (${CS_SSHA[*]}), the account fields replaced, expires $u"
  elif ! ((main)) && [[ -n "$CS_SLAB" && "$CS_DLAB" != "$CS_SLAB" ]]; then what="replaced the stale account $CS_DLAB with $CS_SLAB"
  elif ((CS_SAME)) && ((${#CS_MNEW[@]} == 0)) && [[ "$CS_ALWAYS" == 1 ]]; then CS_RESAME=1; what="installed again, the same files (${CS_SLAB:+$CS_SLAB }${CS_SSHA[*]}), expires $u"
  elif ((CS_SAME)) && ((${#CS_MNEW[@]} == 0)); then _cs_say "up to date (${CS_SLAB:+$CS_SLAB, }${CS_SSHA[*]})"; return 0
  elif ((CS_SAME)); then what="the files up to date (${CS_SSHA[*]}), made ${#CS_MNEW[@]} marker(s) of the login"
  elif [[ "${CS_DNEW[0]}" == 1 ]]; then what="copied ${CS_SLAB:+$CS_SLAB }${CS_SSHA[*]}, expires $u"
  elif ((CS_DEXP <= 0)) && [[ "$CS_ALWAYS" == 1 ]]; then what="copied ${CS_SLAB:+$CS_SLAB }${CS_SSHA[*]} over a target token with no expiry (a dead login), expires $u"
  elif ((CS_DEXP <= 0)); then _cs_say "REFUSED the target's token names no expiry: newer cannot be told, nothing copied"; return 2
  elif ((CS_SEXP > CS_DEXP)); then what="copied ${CS_SLAB:+$CS_SLAB }${CS_SSHA[*]}, expires $u"
  elif ((CS_SEXP == CS_DEXP)) && [[ "$CS_ALWAYS" == 1 ]]; then what="copied ${CS_SLAB:+$CS_SLAB }${CS_SSHA[*]} of the same expiry, expires $u"
  else _cs_say "the source is not newer (expires $u, the target $(_l2_utc $((CS_DEXP * 1000)))): nothing copied"; return 0
  fi
  ((swap)) && [[ -n "$CS_TRUSTED" ]] && { CS_RESAME=0; what="replaced the account $CS_DLAB with $CS_SLAB (both trusted, the standing go $CS_REPLACE): $what"; }
  [[ "$CS_DRY" == 1 ]] && { _cs_say "PLAN $what, then the $CS_PROOF -p proof (DRY_RUN)"; return 0; }
  _cs_copy "$what"
}

# _cs_trusted_pair: 0 when the source's and the target's account emails are
# both on CS_TRUSTED (sha256s); the hashes stay in this function.
_cs_trusted_pair() {
  local sm dm sin=no din=no
  sm="$(_cs_at "$CS_SRC" facctmail "$CS_SACCT" 2>/dev/null)"; dm="$(_cs_at "$CS_DST" facctmail "$CS_ACCT" 2>/dev/null)"
  [[ "$sm" =~ ^[0-9a-f]{64}$ && ",$CS_TRUSTED," == *",$sm,"* ]] && sin=yes
  [[ "$dm" =~ ^[0-9a-f]{64}$ && ",$CS_TRUSTED," == *",$dm,"* ]] && din=yes
  [[ "$sin$din" == yesyes ]] && return 0
  _cs_say "REFUSED the target's main login is another account ($CS_DLAB, the source $CS_SLAB) and the standing go holds only between trusted accounts (the source trusted: $sin, the target: $din): nothing copied"
  return 1
}

# CRED_REPLACE_ACCOUNT: the owner's go named, and an older source token said.
_cs_swap_info() {
  _cs_say "INFO the owner's go $CS_REPLACE replaces the main login's account $CS_DLAB with $CS_SLAB"
  ((CS_DEXP > 0 && CS_SEXP <= CS_DEXP)) || return 0
  _cs_say "INFO the source token expires earlier ($(_l2_utc $((CS_SEXP * 1000))), the target $(_l2_utc $((CS_DEXP * 1000)))): replaced anyway, the owner asked for the account, not the newer token"
}

# _cs_ident here|<dest> FILE: the renewal-blind id of the claude login FILE
# there (the filter of agent-login-cred.sh ident), hashed here from its fget: a
# source may serve the read ops alone (laptop-login-serve.sh). Exit 1 = no id.
_cs_ident() {
  local j
  j="$(_cs_at "$1" fget "$2" 2>/dev/null | jq -S -c 'select(.claudeAiOauth | type == "object") | del(.claudeAiOauth.refreshToken, .claudeAiOauth.refreshTokenExpiresAt)' 2>/dev/null)"
  [[ -n "$j" ]] || return 1
  printf '%s' "$j" | sha256sum | cut -c1-12
}

# _cs_landed I GOT: 0 when the write of file I, which answered GOT, holds the
# source's file: the same sha, or for a claude login the same id (SPL-9559: a
# target with SPOOL_LOGIN_RENEW=0 drops the renewal token).
_cs_landed() {
  local s d
  [[ "$2" == "${CS_SSHA[$1]}" ]] && return 0
  [[ "$2" =~ ^[0-9a-f]{12}$ && "${CS_SFILES[$1]}" == */.credentials.json ]] || return 1
  s="$(_cs_ident "$CS_SRC" "${CS_SFILES[$1]}")" && d="$(_cs_ident "$CS_DST" "${CS_FILES[$1]}")" && [[ "$s" == "$d" ]]
}

# _cs_guard SHA IN: CS_G, the helper's guard args of a write (guard 6); IN is
# the sha or the label the source had when it was read
_cs_guard() { CS_G=(); [[ -z "$CS_ONLY" ]] || CS_G=("$CS_ONLY" "$CS_ACCT" "${CS_FILES[0]}" "$1" "$2"); }

# Guard 3 and 4: every file over, then the proof on the target; not ok = restore.
_cs_copy() {
  local what="$1" ts i got pv f kept=0
  ts="$(date -u +%Y%m%dT%H%M%SZ)"; CS_MMADE=(); CS_WSHA="${CS_DSHA[0]}"; CS_PROVED=""; CS_SID=-
  # the id the put back knows the copy by when the write's answer is lost
  [[ -z "$CS_ONLY" ]] || CS_SID="$(_cs_ident "$CS_SRC" "${CS_SFILES[0]}")" || { _cs_say "REFUSED the source's login cannot be read: nothing copied"; return 2; }
  for i in "${!CS_FILES[@]}"; do
    [[ "${CS_SSHA[$i]}" == "${CS_DSHA[$i]}" && "$CS_RESAME" != 1 ]] && continue
    _cs_guard "$CS_WSHA" "${CS_SSHA[$i]}"
    got="$(_cs_at "$CS_SRC" fget "${CS_SFILES[$i]}" 2>/dev/null | _cs_at "$CS_DST" fput "${CS_FILES[$i]}" "$ts" "${CS_G[@]}" 2>/dev/null)"
    [[ "$got" == kept$'\n'* ]] && kept=1
    got="$(tail -n 1 <<<"$got")"
    [[ -n "$CS_ONLY" && "$got" == refused ]] && { _cs_say "REFUSED the target's login changed since it was read, by another sign-in or a renewal of $CS_ONLY, or cannot be read again: nothing copied"; return 2; }
    [[ -n "$CS_ONLY" && "$got" == unread ]] && { _cs_say "FAILED the source's login changed since it was read, or did not come whole: nothing copied"; return 1; }
    if ((i == 0)); then CS_WSHA="${CS_SSHA[0]}"; [[ "$got" =~ ^[0-9a-f]{12}$ ]] && CS_WSHA="$got"; fi
    _cs_landed "$i" "$got" || { _cs_say "FAILED the copy of file $((i + 1)) ($what): $(_cs_restore "$ts" "$i")"; return 1; }
  done
  if ((kept)); then
    _cs_say "kept the target's login: the source is the same login without its renewal token, and the target renews it: its file stays as it is"
    [[ "$CS_DLAB" != "$CS_SLAB" ]] || return 0
  fi
  if [[ -n "$CS_ACCT" ]]; then
    _cs_guard "$CS_WSHA" "$CS_SLAB"
    got="$(_cs_at "$CS_SRC" facctget "$CS_SACCT" 2>/dev/null | _cs_at "$CS_DST" facctput "$CS_ACCT" "$ts" "${CS_G[@]}" 2>/dev/null | tail -n 1)"
    [[ -n "$CS_ONLY" && "$got" == refused ]] && { _cs_say "REFUSED another login was signed in on the target during the copy, it stays: $(_cs_restore "$ts" "${#CS_FILES[@]}")"; return 2; }
    [[ "$got" =~ ^acct- ]] || { _cs_say "FAILED the account fields ($what): $(_cs_restore "$ts" "${#CS_FILES[@]}" acct)"; return 1; }
  fi
  for f in "${CS_MNEW[@]}"; do
    got="$(: | _cs_at "$CS_DST" fput "$f" "$ts" 2>/dev/null | tail -n 1)"
    [[ "$got" == e3b0c44298fc ]] || { _cs_say "FAILED a marker ($what): $(_cs_restore "$ts" "${#CS_FILES[@]}" acct)"; return 1; }
    CS_MMADE+=("$f")
  done
  ((CS_RESAME)) && { _cs_say "$what; no proof, the bytes are the ones before"; return 0; }
  CS_PROVED=1
  pv="$(_cs_at "$CS_DST" fprobe "${CS_PBIN:-$CS_PROOF}" "$CS_PENV" "${CS_PARGS[@]}" 2>/dev/null | sed -n 1p)"
  if [[ "${pv%% *}" == limited && "$CS_ALWAYS" == 1 ]]; then
    _cs_say "$what; the $CS_PROOF -p proof says limited: the login signs in, its usage limit is spent; kept"; return 0
  fi
  if [[ "${pv%% *}" != ok ]]; then
    _cs_say "FAILED the $CS_PROOF -p proof on the target (${pv%% *}): $(_cs_restore "$ts" "${#CS_FILES[@]}" acct)"; return 1
  fi
  _cs_say "$what; the $CS_PROOF -p proof is ok"
}

# _cs_restore TS N [acct]: files 0..N (and the account file) back from
# .bak-cred-TS, the markers the copy made removed; a put-back that did not
# answer restored|removed|kept is named. With CRED_REPLACE_ONLY a file goes back
# only while it is the copy's (its sha, or its id when the write's answer was
# lost), or (after the proof, which may renew the token, and for the account
# file) the source's account: a later sign-in is "left".
_cs_restore() {
  local ts="$1" n="$2" i new got out=() bad=()
  for ((i = 0; i <= n && i < ${#CS_FILES[@]}; i++)); do
    new=(); [[ "${CS_DNEW[$i]}" == 1 ]] && new=(new)
    [[ -z "$CS_ONLY" ]] || new=("${new[0]:--}" "$CS_WSHA" "$([[ -n "$CS_PROVED" ]] && echo "$CS_SLAB" || echo -)" "$CS_ACCT" "$CS_SID")
    got="$(_cs_at "$CS_DST" frestore "${CS_FILES[$i]}" "$ts" "${new[@]}" 2>/dev/null)"
    out+=("${got:-?}"); [[ "$got" =~ ^(restored|removed|kept|left)$ ]] || bad+=("file $((i + 1))")
  done
  if [[ -n "${3:-}" && -n "$CS_ACCT" ]]; then
    new=(); [[ "$CS_ANEW" == 1 ]] && new=(new)
    [[ -z "$CS_ONLY" ]] || new=("${new[0]:--}" - "$CS_SLAB" "$CS_ACCT" -)
    got="$(_cs_at "$CS_DST" frestore "$CS_ACCT" "$ts" "${new[@]}" 2>/dev/null)"
    out+=("${got:-?}"); [[ "$got" =~ ^(restored|removed|kept|left)$ ]] || bad+=(account)
  fi
  for i in "${!CS_MMADE[@]}"; do
    got="$(_cs_at "$CS_DST" frestore "${CS_MMADE[$i]}" "$ts" new 2>/dev/null)"
    out+=("${got:-?}"); [[ "$got" == removed ]] || bad+=("marker $((i + 1))")
  done
  if ((${#bad[@]})); then echo "the put-back FAILED for ${bad[*]} (${out[*]}): fix the target by hand from its .bak-cred-$ts"
  elif [[ " ${out[*]} " == *" left "* ]]; then echo "the target put back from its .bak, except what is not this copy's (${out[*]})"
  else echo "the target put back from its .bak (${out[*]})"; fi
}
