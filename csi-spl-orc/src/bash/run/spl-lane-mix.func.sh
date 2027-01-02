#!/bin/bash
#------------------------------------------------------------------------------
# @description The vendor the next lane spawn should go to, by task kind (spec
# @description 115). Each kind has its own row of vendor weights out of 100
# @description and a backup; the main is the vendor with the highest weight.
# @description APPROXIMATE, never a quota. The row is the first there is of:
# @description LANE_MIX_SPLIT_KIND given by the caller; the row the workspace
# @description saved on its settings page (`spool agent-split get`, spec 115
# @description section 14.3); cnf env.box.agent_split_by_kind (all.env.yaml).
# @description The workspace is TENANT_ID, else the hub client's own
# @description (LANE_TENANT, else lease.conf LEASE_TENANT). `row=` names the row
# @description used; no saved row, a silent hub, a broken saved row or a
# @description TENANT_ID this box's token cannot read -> the cnf row, and a
# @description `row:` line says why. The bans below stay above every row.
# @description Kinds: specs_and_docs, tests, simple_coding, complex_coding,
# @description i18n, secret, orchestration. The old names stay as aliases: spec,
# @description review, reviews and code_review are specs_and_docs, hard is complex_coding,
# @description default is simple_coding. No kind: difficulty >= 60 is complex_coding,
# @description else simple_coding. LANE_MIX_SENSITIVE=1 makes any kind secret.
# @description The one rule (spec 115 section 5): the candidates are the main,
# @description then the backup, then the owner's order agy, grok, claude (HUM-10,
# @description 2026-12-17, t1 45c362c9, msgs 27448ba2 and 257dda42).
# @description The pick is the first one that is available and has failed
# @description fewer than LANE_MIX_TRIES_MAX (2) tries on this task
# @description (LANE_MIX_TASK, read from the tries journal,
# @description spl-lane-mix-journal.func.sh). With no try on the task yet, the
# @description per-kind nudge comes first: the vendor of the row furthest below
# @description its weight (any deficit, so each long-run share holds within
# @description the tolerance; the tolerance marks the table), over the last `window`
# @description spawns of that kind in $SPOOL_ROOT/registry.tsv (the kind is the
# @description row's last column; a row with none counts as simple_coding).
# @description A vendor that is out is skipped at once, with no 2-try wait, and
# @description its weight goes to the next of that order that is in: its CLI is
# @description not installed, the cnf auth_marker is absent from the agent
# @description user's home, the watchdog saw one of its lanes on an S2
# @description kind=limit screen within LANE_MIX_LIMIT_FRESH s (spec 102 T029),
# @description or an S2 kind=auth verdict within LANE_MIX_AUTH_FRESH s newer
# @description than its auth marker (spec 110 2.5). An S2 verdict is never a
# @description failed try.
# @description The instance setting (rdb 0149, owner HUM-10 t1 41fa1f2d) beats
# @description all of it, on every box: a vendor switched off or paused on the
# @description Fleet load page is out in every kind. It is read from the hub
# @description (`spool fleet-load get`); a hub that does not answer, or no
# @description fleet, -> the local checks only, said in every reason. The one
# @description write: a fresh local limit verdict is reported to the hub as a
# @description pause of that vendor on this box until the verdict runs out
# @description (`spool fleet-load pause`). A pause is this box's own: keyed by
# @description (workspace, kind, box) (rdb 0341, spec 192 row L5), it is read
# @description as agent_kind_box_pauses[<kind>][<this desk's box>]; only a hub
# @description without that field is read the old way, agent_kinds_paused.
# @description Data rule: the secret-class kinds, secret and orchestration
# @description (dispatching and orchestrating, owner msgs a1e5c678, ff1baf01),
# @description go to claude, grok, mistral or agy only (owner msgs 803c3b38,
# @description 26117740, 474f32a0; agy: t1 bc110159, msgs 6bc5e849, b846aec4),
# @description never qwen or codex;
# @description none left -> pick=hold. Language
# @description rule (owner msg 36b3ff7f): i18n goes to agy; served by anyone
# @description else the pick carries flag=needs_gct_lang_review: the text ships
# @description only after the Google Cloud Translation check
# @description (do_spl_lang_review_gct); an agy review is optional.
# @description i18n with LANE_MIX_SENSITIVE=1 is secret, and its pick carries
# @description flag=needs_masked_agy_review: agy reviews the masked copy of
# @description do_spl_i18n_mask (spl-i18n-mask.func.sh), never the original.
# @description UI rule (owner HUM-10, t1 b61851fb, 2026-10-16): a lane whose
# @description brief (LANE_MIX_BRIEF) or paths (LANE_MIX_PATHS) target
# @description csi-spl-wui/ never gets mistral, as main or backup, in any kind;
# @description its weight goes to the heir and the candidates end claude, grok, agy.
# @description The cnf switch env.box.agent_split.mistral_ui_allowed (default
# @description false) lifts it; only do_spl_vendor_ui_retest's pass flips it.
# @description Coding rule (owner HUM-10, t1 b61851fb, msg 91bf8278,
# @description 2026-10-17: "Docs and reviews only, no coding"): every kind but
# @description specs_and_docs and i18n never gets mistral, as main or backup,
# @description whatever the row (a hub row that still names it included); its
# @description weight goes to the heir. cnf env.box.agent_split.mistral_coding_allowed
# @description (default false) lifts it, on a new owner order only.
# @description Review rule (owner HUM-10, t1 91992830, msgs 65a45673 and
# @description 591ca574, 2026-11-24: "remove mistral from the review for
# @description all"): a review seat never gets mistral, as main or backup: a
# @description LANE_MIX_KIND review, code_review or reviews, or a brief
# @description (LANE_MIX_BRIEF) whose Kind: is one of them, or whose slug ends
# @description -reviewer, -review, -r7 or a panel seat (spl_lane_mix_review_target);
# @description its weight goes to the heir. cnf
# @description env.box.agent_split.mistral_review_allowed (default false) lifts
# @description it, on a new owner order only. Docs-writing lanes are no review.
# @description Prints the kind's table, then `pick=<vendor> launcher=/<vendor>-spawn
# @description kind=<k> reason=...`, or `pick=hold`.
# @param LANE_MIX_KIND (optional) - a kind or an alias above; unset reads the difficulty
# @param LANE_MIX_DIFFICULTY (optional) - 0..100, the task against your own capacity
# @param LANE_MIX_SENSITIVE (optional) - 1: the work carries secrets/personal data
# @param LANE_MIX_TASK (optional) - the task_id: its failed tries pick the backup
# @param LANE_MIX_BRIEF (optional) - the lane's brief file: naming csi-spl-wui/ makes it UI work; a review Kind: or slug makes it a review seat
# @param LANE_MIX_PATHS (optional) - the lane's paths, comma or space separated: one under csi-spl-wui/ makes it UI work
# @param LANE_MIX_SPLIT_KIND (optional) - "claude=N grok=N agy=N qwen=N mistral=N codex=N
# @param   backup=<vendor>", the kind's row (do_spl_agent_split_show --kind);
# @param   overrides the saved and the cnf row. LANE_MIX_SPLIT is read the same way when it is
# @param   unset; a line without backup keeps the cnf backup, one without
# @param   mistral reads mistral=0, one without codex reads codex=0
# @param LANE_MIX_CNF (optional) - default <checkout>/csi-spl-cnf/csi-spl/all.env.yaml
# @param LANE_MIX_REGISTRY (optional) - default $SPOOL_ROOT/registry.tsv
# @param LANE_MIX_JOURNAL (optional) - the tries journal files (spl-lane-mix-journal.func.sh)
# @param LANE_MIX_AGENT_HOME (optional) - default the home of SPOOL_AGENT_USER
# @param   (environment, else $SPOOL_ROOT/box.env), else $HOME
# @param LANE_MIX_WD_DIR (optional) - default $SPOOL_ROOT/dispatch/wd, the
# @param   watchdog state whose ctx*/<id>/out.s2 carries the limit verdicts
# @param LANE_MIX_LIMIT_FRESH (optional) - s a limit verdict holds, default 21600
# @param LANE_MIX_AUTH_FRESH (optional) - s an auth (dead key) verdict holds at
# @param   most, default 604800; a re-key ends it sooner
# @param TENANT_ID (optional) - the workspace whose saved row to use; default the hub client's
# @param LANE_MIX_INSTANCE (optional) - 0: read neither the instance setting nor the saved row
# @param LANE_MIX_REPORT (optional) - 0: do not report a limit verdict to the hub
# @param ENV (optional) - dev or prd: the hub to read, default LANE_ENV / lease.conf LEASE_ENV
# @param LANE_HUB_CMD (optional, tests) - replaces the hub call: gets `fleet-load get|pause ...` or `agent-split get --kind <k>`
# @example LANE_MIX_KIND=simple_coding LANE_MIX_TASK=<task_id> ./run -a do_spl_lane_mix
# @example LANE_MIX_KIND=specs_and_docs ./run -a do_spl_lane_mix
# @example LANE_MIX_KIND=simple_coding LANE_MIX_BRIEF=<brief.md> ./run -a do_spl_lane_mix
# @example LANE_MIX_KIND=i18n ./run -a do_spl_lane_mix
# @example LANE_MIX_DIFFICULTY=70 ./run -a do_spl_lane_mix
# @example LANE_MIX_DIFFICULTY=30 LANE_MIX_SENSITIVE=1 ./run -a do_spl_lane_mix
#------------------------------------------------------------------------------
# codex (OpenAI Codex CLI, spec 161; SPL-5454): weighed like the others; out on a
# box without its CLI or its subscription login (auth_marker.codex)
LANE_MIX_VENDORS=(claude grok agy qwen mistral codex)
# owner HUM-10, t1 b61851fb, msg 91bf8278 (2026-10-17): mistral does docs and
# reviews only; every kind but these is coding (spl_lane_mix_mistral_code_off)
LANE_MIX_MISTRAL_KINDS=(specs_and_docs i18n)
LANE_MIX_NO_CODE_ORDER="owner HUM-10 t1 b61851fb msg 91bf8278: mistral does docs and reviews only, no coding"
# owner HUM-10, t1 91992830, msgs 65a45673 + 591ca574 (2026-11-24): mistral
# sits on no review seat (spl_lane_mix_mistral_review_off); supersedes the
# "reviews" half of the order above and spec 110 D5
LANE_MIX_NO_REVIEW_ORDER="owner HUM-10 t1 91992830 msgs 65a45673, 591ca574: mistral sits on no review"
# spec 115 section 5 (owner t1 b1ab562b msg fb9e228c): the backup takes over
# after two failed tries of the main on the same task
LANE_MIX_TRIES_MAX=2

do_spl_lane_mix() {
  do_require_bin yq || return 1
  local root="${SPOOL_ROOT:-/var/spool-hub}" org_app
  [[ "$(basename "${PROJ_PATH:?PROJ_PATH unset}")" =~ ^([a-z]+-[a-z]+)-orc$ ]] || {
    do_log "FATAL cannot read <org>-<app> from $PROJ_PATH"; return 1; }
  org_app="${BASH_REMATCH[1]}"
  local cnf="${LANE_MIX_CNF:-$APP_PATH/$org_app-cnf/$org_app/all.env.yaml}"
  local reg="${LANE_MIX_REGISTRY:-$root/registry.tsv}"
  local diff="${LANE_MIX_DIFFICULTY:-}" sens="${LANE_MIX_SENSITIVE:-0}"
  [[ -r "$cnf" ]] || { do_log "FATAL no cnf $cnf"; return 1; }
  [[ -z "$diff" || ( "$diff" =~ ^[0-9]{1,3}$ && "$diff" -le 100 ) ]] || {
    do_log "FATAL LANE_MIX_DIFFICULTY must be 0..100, got '$diff'"; return 1; }
  [[ "$sens" =~ ^[01]$ ]] || { do_log "FATAL LANE_MIX_SENSITIVE must be 0 or 1, got '$sens'"; return 1; }
  [[ "${LANE_MIX_LIMIT_FRESH:-0}" =~ ^[0-9]+$ ]] || {
    do_log "FATAL LANE_MIX_LIMIT_FRESH must be whole seconds, got '$LANE_MIX_LIMIT_FRESH'"; return 1; }
  [[ "${LANE_MIX_AUTH_FRESH:-0}" =~ ^[0-9]+$ ]] || {
    do_log "FATAL LANE_MIX_AUTH_FRESH must be whole seconds, got '$LANE_MIX_AUTH_FRESH'"; return 1; }
  _spl_lane_mix_kind "${LANE_MIX_KIND:-}" "$diff" "$sens" || return 1

  declare -gA _LM_TGT=() _LM_EFF=() _LM_CNT=() _LM_PCT=() _LM_AVAIL=() _LM_TRIED=() _LM_FAILS=() _LM_MARKER=()
  _spl_lane_mix_instance  # first: the saved row is read through its hub client
  _spl_lane_mix_target "$cnf" || return 1
  _spl_lane_mix_ui
  _spl_lane_mix_avail "$root" "$cnf" "$reg"
  _spl_lane_mix_actual "$reg"
  _spl_lane_mix_journal "$root" "${LANE_MIX_TASK:-}"
  _spl_lane_mix_table "$cnf" "$reg"
  case "$_LM_KIND" in
    secret|orchestration) _spl_lane_mix_secret ;;
    # owner HUM-10 msg 36b3ff7f (2026-11-21): agy stays main for text in
    # several languages, and the required check is Google Cloud Translation
    i18n) _spl_lane_mix_want agy "kind i18n: main agy; the required language check is Google Cloud Translation (do_spl_lang_review_gct), an agy review is optional" ;;
    *) _spl_lane_mix_want "$_LM_MAIN" "kind $_LM_KIND: main $_LM_MAIN, backup $_LM_BACKUP" ;;
  esac
}

# _spl_lane_mix_kind <kind> <difficulty> <sensitive> -> _LM_KIND, _LM_KIND_WHY,
# _LM_KIND_WAS (the kind before sensitive made it secret): the spec 115 name
# (aliases resolved), or a FATAL for an unknown kind
_spl_lane_mix_kind() {
  _LM_KIND_WHY="LANE_MIX_KIND=$1" _LM_KIND_WAS=""
  case "$1" in
    specs_and_docs|tests|simple_coding|complex_coding|i18n|secret|orchestration) _LM_KIND="$1" ;;
    spec|review|reviews|code_review) _LM_KIND=specs_and_docs ;;
    hard) _LM_KIND=complex_coding ;;
    default) _LM_KIND=simple_coding ;;
    "") if [[ -n "$2" ]] && (( $2 >= 60 )); then _LM_KIND=complex_coding _LM_KIND_WHY="difficulty $2 >= 60"
        else _LM_KIND=simple_coding _LM_KIND_WHY="difficulty ${2:-unset} < 60"; fi ;;
    *) do_log "FATAL LANE_MIX_KIND must be specs_and_docs, tests, simple_coding, complex_coding, i18n, secret or orchestration (or spec, review, reviews, code_review, hard, default), got '$1'"
       return 1 ;;
  esac
  [[ "$3" == 1 ]] || return 0
  _LM_KIND_WHY="LANE_MIX_SENSITIVE=1" _LM_KIND_WAS="$_LM_KIND"
  _LM_KIND=secret
}

# _spl_lane_mix_cnf <cnf> -> _LM_TOL, _LM_WIN, _LM_TGT, _LM_BACKUP, _LM_UI_OK,
# _LM_CODE_OK, _LM_REVIEW_OK (the three mistral_*_allowed flags) and _LM_MARKER (the auth
# markers): every cnf value of one pick from ONE yq, one value a line, read
# again on each pick (perf round 17 row 02: 13 yq at ~31 ms each before)
_spl_lane_mix_cnf() {
  local v s=.env.box.agent_split r=".env.box.agent_split_by_kind.$_LM_KIND" q i=0 vals=()
  q="($s.tolerance // 5), ($s.window // 20)"
  for v in "${LANE_MIX_VENDORS[@]}"; do q+=", ($r.$v // 0)"; done
  q+=", ($r.backup // \"\"), $s.mistral_ui_allowed, $s.mistral_coding_allowed, $s.mistral_review_allowed"
  for v in "${LANE_MIX_VENDORS[@]}"; do q+=", ($s.auth_marker.$v // \"\")"; done
  mapfile -t vals < <(yq -r "$q" "$1")
  _LM_TOL="${vals[0]:-}" _LM_WIN="${vals[1]:-}"
  for v in "${LANE_MIX_VENDORS[@]}"; do _LM_TGT[$v]="${vals[2 + i]:-}" i=$((i + 1)); done
  _LM_BACKUP="${vals[2 + i]:-}" _LM_UI_OK="${vals[3 + i]:-}" _LM_CODE_OK="${vals[4 + i]:-}"
  _LM_REVIEW_OK="${vals[5 + i]:-}"
  for v in "${LANE_MIX_VENDORS[@]}"; do _LM_MARKER[$v]="${vals[6 + i]:-}" i=$((i + 1)); done
}

# _spl_lane_mix_target <cnf> -> _LM_TGT, _LM_MAIN, _LM_BACKUP, _LM_ROW (where
# the row came from), _LM_TOL, _LM_WIN: the kind's row from LANE_MIX_SPLIT_KIND
# (else LANE_MIX_SPLIT), else the workspace's saved row, else cnf, checked by
# _spl_lane_mix_row_check
_spl_lane_mix_target() {
  local line="${LANE_MIX_SPLIT_KIND:-${LANE_MIX_SPLIT:-}}"
  _spl_lane_mix_cnf "$1"
  _LM_ROW="cnf env.box.agent_split_by_kind.$_LM_KIND"
  if [[ -n "$line" ]]; then
    _spl_lane_mix_row_read "$line" || {
      do_log "FATAL LANE_MIX_SPLIT_KIND must read 'claude=N grok=N agy=N qwen=N mistral=N codex=N backup=<vendor>', got '$line'"; return 1; }
    _LM_ROW="$([[ -n "${LANE_MIX_SPLIT_KIND:-}" ]] && echo LANE_MIX_SPLIT_KIND || echo LANE_MIX_SPLIT)"
  else _spl_lane_mix_saved "$1"; fi
  [[ "$_LM_TOL" =~ ^[0-9]{1,2}$ && "$_LM_WIN" =~ ^[0-9]{1,3}$ && "$_LM_WIN" -gt 0 ]] || {
    do_log "FATAL agent_split tolerance/window must be whole numbers, got '$_LM_TOL'/'$_LM_WIN'"; return 1; }
  _spl_lane_mix_row_check
}

# _spl_lane_mix_row_read <line> -> _LM_TGT, _LM_BACKUP from a row line; 1 and
# nothing set when it is no row line
_spl_lane_mix_row_read() {
  local re='^claude=([0-9]+) grok=([0-9]+) agy=([0-9]+) qwen=([0-9]+)( mistral=([0-9]+))?( codex=([0-9]+))?( backup=([a-z]+))?$'
  [[ "$1" =~ $re ]] || return 1
  _LM_TGT[claude]="${BASH_REMATCH[1]}" _LM_TGT[grok]="${BASH_REMATCH[2]}"
  _LM_TGT[agy]="${BASH_REMATCH[3]}" _LM_TGT[qwen]="${BASH_REMATCH[4]}"
  _LM_TGT[mistral]="${BASH_REMATCH[6]:-0}" _LM_TGT[codex]="${BASH_REMATCH[8]:-0}"
  _LM_BACKUP="${BASH_REMATCH[10]:-$_LM_BACKUP}"
}

# _spl_lane_mix_saved <cnf> -> _LM_TGT, _LM_BACKUP, _LM_ROW from the row the
# workspace saved for the kind (SPL-10420), else the cnf row stays and one
# `row:` line says why: a pick is never lost over it. The box's token reads
# its own workspace only (LANE_TENANT). A hub that did not answer
# _spl_lane_mix_instance is not asked again: one timeout a pick, not two.
_spl_lane_mix_saved() {
  local own="${LANE_TENANT:-}" ws="${TENANT_ID:-${LANE_TENANT:-}}" cnf_row="$_LM_ROW" from why="" out="" rc=0
  from="the default, no TENANT_ID given"
  [[ -z "${TENANT_ID:-}" ]] || from="the caller's TENANT_ID"
  if [[ -z "$_LM_INST" ]]; then why="$_LM_INST_WHY"
  elif [[ -z "$own" ]]; then why="this box's own workspace is unknown, LANE_TENANT and LEASE_TENANT unset"
  elif [[ "$ws" != "$own" ]]; then why="another workspace than $own, the only one this box's token reads"
  else
    out="$(LANE_TIMEOUT="${LANE_MIX_HUB_TIMEOUT:-15}" spl_lane_spool agent-split get --kind "$_LM_KIND" 2>&1)" || rc=$?
    case "$rc" in
      0) _LM_ROW="workspace $ws ($from)"
         if ! _spl_lane_mix_row_read "$(grep -m1 '^claude=' <<<"$out")"; then why="the hub's answer is no row: ${out:0:160}"
         else why="$(do_log() { echo "$*"; }; _spl_lane_mix_row_check)" || why="broken: ${why#FATAL }"; fi ;;
      4) why="no saved row for $_LM_KIND" ;;
      *) out="$(tail -n 1 <<<"$out")"; why="not read, exit $rc: ${out:0:160}" ;;
    esac
  fi
  [[ -n "$why" ]] || return 0
  [[ "$_LM_ROW" == "$cnf_row" ]] || _spl_lane_mix_cnf "$1"
  _LM_ROW="$cnf_row"
  printf 'row: cnf, not the saved row of workspace %s (%s): %s\n' "${ws:-unknown}" "$from" "${why//$'\n'/ }"
}

# _spl_lane_mix_row_check -> _LM_MAIN, or a FATAL for a row that breaks the
# spec 115 section 2 rules: whole numbers summing to 100, one strict maximum
# (the main), a known backup other than the main, only claude, grok, mistral
# or agy in secret and orchestration (agy: owner msgs 6bc5e849, b846aec4;
# codex takes no secret-class work: owner msg 1fe6abcf, spec 161 5.1)
_spl_lane_mix_row_check() {
  local v sum=0 top=-1 ties=0 at="agent_split_by_kind.$_LM_KIND ($_LM_ROW)"
  _LM_MAIN=""
  for v in "${LANE_MIX_VENDORS[@]}"; do
    [[ "${_LM_TGT[$v]}" =~ ^[0-9]{1,3}$ ]] || { do_log "FATAL $at.$v must be a whole number, got '${_LM_TGT[$v]}'"; return 1; }
    sum=$(( sum + _LM_TGT[$v] ))
    if (( _LM_TGT[$v] > top )); then top="${_LM_TGT[$v]}" _LM_MAIN="$v" ties=0
    elif (( _LM_TGT[$v] == top )); then ties=1; fi
  done
  (( sum == 100 )) || { do_log "FATAL $at sums to $sum, not 100"; return 1; }
  (( ties == 0 )) || { do_log "FATAL $at has a tied main at $top: one vendor must hold the strict maximum"; return 1; }
  [[ " ${LANE_MIX_VENDORS[*]} " == *" $_LM_BACKUP "* && "$_LM_BACKUP" != "$_LM_MAIN" ]] || {
    do_log "FATAL $at backup must be a vendor other than the main $_LM_MAIN, got '$_LM_BACKUP'"; return 1; }
  case "$_LM_KIND" in
    secret|orchestration)
      (( _LM_TGT[qwen] + _LM_TGT[codex] == 0 )) && [[ "$_LM_BACKUP" =~ ^(claude|grok|mistral|agy)$ ]] || {
        do_log "FATAL $at: the data rule allows claude, grok, mistral or agy only, qwen=${_LM_TGT[qwen]} codex=${_LM_TGT[codex]} backup=$_LM_BACKUP"; return 1; } ;;
  esac
  return 0
}

# _spl_lane_mix_avail <spool-root> <cnf> <registry> -> _LM_AVAIL, _LM_EFF.
# The instance setting first (off or paused), then the local checks: claude
# is always there locally; the others need their CLI, a sign-in, no dead-key
# verdict since the last re-key (this box's key only, so not reported) and no
# fresh limit verdict (which is reported to the hub as a pause).
_spl_lane_mix_avail() {
  local user home v lim off auth
  user="$(_spl_lane_mix_user "$1")"
  home="$(_spl_lane_mix_home "$user")"
  for v in "${LANE_MIX_VENDORS[@]}"; do
    off="$(_spl_lane_mix_inst_off "$v")"
    if [[ -n "$off" ]]; then _LM_AVAIL[$v]="$off"; continue; fi
    [[ "$v" == claude ]] && { _LM_AVAIL[$v]=yes; continue; }
    _LM_AVAIL[$v]="$(_spl_lane_mix_cli "$v" "$user" "$home")"
    [[ "${_LM_AVAIL[$v]}" == yes ]] || continue
    auth="$(_spl_lane_mix_auth "$v" "$1" "$3" "$user" "$home")"
    [[ -z "$auth" ]] || { _LM_AVAIL[$v]="$v auth ($auth)"; continue; }
    lim="$(_spl_lane_mix_limit "$v" "$1" "$3")"
    [[ -z "$lim" ]] && continue
    _LM_AVAIL[$v]="$v limit (${lim#*$'\t'})"
    _spl_lane_mix_report "$v" "${lim%%$'\t'*}" "${lim#*$'\t'}"
  done
  [[ -z "$_LM_CODE_WHY" ]] || _LM_AVAIL[mistral]="$_LM_CODE_WHY"
  [[ -z "$_LM_REVIEW_WHY" ]] || _LM_AVAIL[mistral]="$_LM_REVIEW_WHY"
  [[ -z "$_LM_UI_WHY" ]] || _LM_AVAIL[mistral]="$_LM_UI_WHY"
  _spl_lane_mix_share
}

# spl_lane_mix_ui_target <brief-file> <paths> -> why the lane is UI work
# (a path under csi-spl-wui/, or a brief naming a path in it), else nothing.
# The placer reads it too. The brief counts only where it names a path it
# works on, csi-spl-wui/ then a letter, digit or _ (csi-spl-wui/src/...): the
# bare dir word or a glob ("(no csi-spl-wui/ path)", "Do NOT touch
# csi-spl-wui/**") is no UI work (SPL-2955, ask 9d969a0d lost seat a-774).
spl_lane_mix_ui_target() {
  local p
  for p in ${2//,/ }; do
    [[ "${p#./}" == csi-spl-wui || "${p#./}" == csi-spl-wui/* ]] && { echo "path $p is under csi-spl-wui/"; return 0; }
  done
  [[ -n "$1" && -r "$1" ]] && grep -qE 'csi-spl-wui/[[:alnum:]_]' "$1" && echo "the brief names csi-spl-wui/"
  return 0
}

# spl_lane_mix_mistral_ui_off <cnf> <brief-file> <paths> -> why mistral may
# not take this lane (UI work, and env.box.agent_split.mistral_ui_allowed is
# not true), else nothing
spl_lane_mix_mistral_ui_off() {
  local ui
  ui="$(spl_lane_mix_ui_target "$2" "$3")"
  [[ -n "$ui" ]] || return 0
  _spl_lane_mix_ui_off_why "$ui" "$(yq -r '.env.box.agent_split.mistral_ui_allowed' "$1" 2>/dev/null)"
}

# _spl_lane_mix_ui_off_why <ui-why> <mistral_ui_allowed> -> why mistral may
# not take this UI lane, else nothing
_spl_lane_mix_ui_off_why() {
  [[ -n "$1" && "$2" != true ]] || return 0
  echo "mistral takes no UI work until do_spl_vendor_ui_retest passes ($1)"
}

# _spl_lane_mix_ui -> _LM_UI_WHY, set when the UI rule keeps mistral out,
# _LM_CODE_WHY, set when the coding rule does, and _LM_REVIEW_WHY, set when
# the review rule does (the flags of _spl_lane_mix_cnf). The review kind is
# LANE_MIX_KIND as given (its aliases all read specs_and_docs), else the
# brief's Kind:.
_spl_lane_mix_ui() {
  local k="${LANE_MIX_KIND:-}"
  _LM_UI_WHY="$(_spl_lane_mix_ui_off_why "$(spl_lane_mix_ui_target "${LANE_MIX_BRIEF:-}" "${LANE_MIX_PATHS:-}")" "$_LM_UI_OK")"
  _LM_CODE_WHY="$(_spl_lane_mix_code_off_why "$_LM_KIND" "$_LM_CODE_OK")"
  _spl_lane_mix_review_kind "$k" || k="$(spl_lane_mix_brief_kind "${LANE_MIX_BRIEF:-}")"
  _LM_REVIEW_WHY="$(_spl_lane_mix_review_off_why "$(spl_lane_mix_review_target "${LANE_MIX_BRIEF:-}" "$k")" "$_LM_REVIEW_OK")"
}

# _spl_lane_mix_review_kind <kind> -> 0 when the kind word names a review
_spl_lane_mix_review_kind() {
  [[ "$1" =~ ^(review|reviews|code_review)$ ]]
}

# spl_lane_mix_review_target <brief-file> <kind> -> why the lane is a review
# seat, else nothing: the kind (LANE_MIX_KIND or the brief's Kind:) is
# review, reviews or code_review; or the brief's file name, the placement
# slug, ends -reviewer or -review (the R7 and round reviewer seats) or -r7
# (an R7 seat: -tests-r7, -code-r7, -delta-r7, -r2-r7; the -r7 of the revrow
# pick's seatrow, spl_spawn_place_review_row_jq; SPL-9118), but not
# -takeover-r7 or -land[N]-r7 (a coding takeover, a land), or is a
# panel seat: -panel or -panel-seat, alone, numbered (-panel-seat-3) or with
# a vendor and an optional suffix (-panel-seat-mistral-2, -panel-agy). A
# coding lane whose slug only holds the words (-panel-seat-no-ui-swap) is
# none, and so is a panel slug of a coding kind (tests, simple_coding,
# complex_coding: a WUI share panel, c001tnk-blog-share-panel) or of no kind
# with a brief that names csi-spl-wui/ (20261010-qto-file-tree-left-panel).
# A -reviewer slug stays a review whatever its kind (an R7 code review
# carries Kind: complex_coding). The placer and the enqueue read it too.
spl_lane_mix_review_target() {
  local s rx='-panel(-seat)?(-[0-9]+|-(agy|claude|grok|mistral|qwen|codex)(-[0-9a-z]+)?)?$'
  _spl_lane_mix_review_kind "$2" && { echo "Kind: $2"; return 0; }
  [[ -n "$1" ]] || return 0
  s="$(basename "$1" .md)"
  [[ "$s" == *-reviewer || "$s" == *-review ]] && { echo "review seat $s"; return 0; }
  [[ "$s" == *-r7 && ! "$s" =~ -(takeover|land[0-9]*)-r7$ ]] && { echo "review seat $s"; return 0; }
  [[ "$s" =~ $rx ]] || return 0
  [[ "$2" =~ ^(tests|simple_coding|complex_coding)$ ]] && return 0
  [[ -z "$2" && -n "$(spl_lane_mix_ui_target "$1" "")" ]] && return 0
  echo "panel seat $s"
}

# spl_lane_mix_mistral_review_off <cnf> <brief-file> <kind> -> why mistral may
# not take this lane (a review seat, and env.box.agent_split.mistral_review_allowed
# is not true), else nothing
spl_lane_mix_mistral_review_off() {
  _spl_lane_mix_review_off_why "$(spl_lane_mix_review_target "$2" "$3")" \
    "$(yq -r '.env.box.agent_split.mistral_review_allowed' "$1" 2>/dev/null)"
}

# _spl_lane_mix_review_off_why <review-why> <mistral_review_allowed> -> why
# mistral may not take this review seat, else nothing
_spl_lane_mix_review_off_why() {
  [[ -n "$1" && "$2" != true ]] || return 0
  echo "mistral sits on no review ($1; $LANE_MIX_NO_REVIEW_ORDER)"
}

# spl_lane_mix_brief_kind <brief-file> -> the kind word of the brief's first
# "Kind:" (e.g. "Class: refactor. Kind: complex_coding (claude)."), else
# nothing. The placer and the enqueue read it too.
spl_lane_mix_brief_kind() {
  [[ -n "$1" && -r "$1" ]] || return 0
  grep -m1 -oE 'Kind:[*_ ]*[A-Za-z0-9_]+' "$1" | sed -E 's/^Kind:[*_ ]*//' | tr '[:upper:]' '[:lower:]'
  return 0
}

# spl_lane_mix_mistral_code_off <cnf> <kind> -> why mistral may not take a
# lane of this kind (any kind but specs_and_docs and i18n, aliases read as
# the picker does, an empty or unknown one included), else nothing
spl_lane_mix_mistral_code_off() {
  _spl_lane_mix_mistral_kind "$2" && return 0
  _spl_lane_mix_code_off_why "$2" "$(yq -r '.env.box.agent_split.mistral_coding_allowed' "$1" 2>/dev/null)"
}

# _spl_lane_mix_mistral_kind <kind> -> 0 when mistral may take that kind
# (specs_and_docs and i18n, aliases read as the picker does)
_spl_lane_mix_mistral_kind() {
  local k="$1"
  case "$k" in spec|review|reviews|code_review) k=specs_and_docs ;; esac
  [[ " ${LANE_MIX_MISTRAL_KINDS[*]} " == *" $k "* ]]
}

# _spl_lane_mix_code_off_why <kind> <mistral_coding_allowed> -> why mistral
# may not take a lane of this kind, else nothing
_spl_lane_mix_code_off_why() {
  _spl_lane_mix_mistral_kind "$1" && return 0
  [[ "$2" == true ]] && return 0
  echo "mistral writes no code, kind ${1:-unset} ($LANE_MIX_NO_CODE_ORDER)"
}

# _spl_lane_mix_chain -> who takes the work when the main is out: the row's
# backup, then the owner's order agy, grok, claude (HUM-10, 2026-12-17, t1
# 45c362c9, msgs 27448ba2 and 257dda42). UI work keeps its own end, claude then
# grok (the UI rule), with agy after them. The chain adds no banned vendor:
# mistral comes in only as the row's backup, and the bans mark it out
# (_spl_lane_mix_avail); qwen and codex as a secret backup are a FATAL row.
_spl_lane_mix_chain() {
  if [[ -n "${_LM_UI_WHY:-}" ]]; then echo "$_LM_BACKUP claude grok agy"
  else echo "$_LM_BACKUP agy grok claude"; fi
}

# _spl_lane_mix_heir <vendor> -> where an out vendor's weight goes: the first
# vendor of the chain that is in, else nothing
_spl_lane_mix_heir() {
  local v
  for v in $(_spl_lane_mix_chain); do
    [[ "$v" != "$1" && "${_LM_AVAIL[$v]}" == yes ]] && { echo "$v"; return 0; }
  done
  return 0
}

# _spl_lane_mix_share -> _LM_EFF, _LM_SHARE_TO[<vendor>]: the row's weights,
# with an out vendor's weight given to its heir (spec 115 section 3.3)
_spl_lane_mix_share() {
  local v to
  declare -gA _LM_SHARE_TO=()
  for v in "${LANE_MIX_VENDORS[@]}"; do
    [[ "${_LM_AVAIL[$v]}" == yes ]] && _LM_EFF[$v]="${_LM_TGT[$v]}" || _LM_EFF[$v]=0
  done
  for v in "${LANE_MIX_VENDORS[@]}"; do
    [[ "${_LM_AVAIL[$v]}" == yes ]] && continue
    to="$(_spl_lane_mix_heir "$v")"
    _LM_SHARE_TO[$v]="${to:-nobody}"
    [[ -n "$to" ]] && _LM_EFF[$to]=$(( _LM_EFF[$to] + _LM_TGT[$v] ))
  done
  return 0
}

# _spl_lane_mix_choose <main> [<allowed vendors>] -> _LM_CHOICE (a vendor or
# hold), _LM_CHOICE_WHY. The one rule of spec 115 section 5: with no try on
# the task, the per-kind nudge first; then the main and _spl_lane_mix_chain,
# the first that is available and has failed fewer than LANE_MIX_TRIES_MAX
# tries on this task. <allowed> narrows every path (the data rule).
_spl_lane_mix_choose() {
  local main="$1" allow="${2:-}" v role seen=" " why order=()
  for v in "$main" $(_spl_lane_mix_chain); do
    [[ "$seen" == *" $v "* ]] && continue
    seen+="$v "
    [[ -z "$allow" || " $allow " == *" $v "* ]] && order+=("$v")
  done
  if (( _LM_TRIES == 0 )); then
    _spl_lane_mix_easy
    if [[ -n "$_LM_EASY" && ( -z "$allow" || " $allow " == *" $_LM_EASY "* ) ]]; then
      _LM_CHOICE="$_LM_EASY" _LM_CHOICE_WHY="no try on this task yet: $_LM_EASY_WHY"; return 0
    fi
    why="no try on this task yet, $_LM_EASY_WHY"
  else
    why="$_LM_TRIES tries on task $LANE_MIX_TASK"
  fi
  for v in "${order[@]}"; do
    if [[ "${_LM_AVAIL[$v]}" != yes ]]; then why+="; $v is out (${_LM_AVAIL[$v]})"; continue; fi
    if (( ${_LM_FAILS[$v]:-0} >= LANE_MIX_TRIES_MAX )); then
      why+="; $v failed ${_LM_FAILS[$v]} tries on this task"; continue
    fi
    role="the main"
    [[ "$v" == "$main" ]] || role="the backup"
    [[ "$v" == "$main" || "$v" == "$_LM_BACKUP" ]] || role="the next vendor in line"
    _LM_CHOICE="$v" _LM_CHOICE_WHY="$why; $v is $role"
    return 0
  done
  _LM_CHOICE=hold _LM_CHOICE_WHY="$why; no candidate is left"
}

# _spl_lane_mix_want <main> <reason> -> the pick line of the one rule; an
# i18n pick other than agy carries flag=needs_gct_lang_review (language rule)
_spl_lane_mix_want() {
  local flag=""
  _spl_lane_mix_choose "$1"
  if [[ "$_LM_CHOICE" == hold ]]; then
    _spl_lane_mix_pick hold "$2; $_LM_CHOICE_WHY: queue the work and send a blocker to the orchestrator"
    return 0
  fi
  if [[ "$_LM_KIND" == i18n && "$_LM_CHOICE" != agy ]]; then
    flag=needs_gct_lang_review
    _LM_CHOICE_WHY+="; the text ships only after the Google Cloud Translation check (do_spl_lang_review_gct); an agy review is optional"
  fi
  _spl_lane_mix_pick "$_LM_CHOICE" "$2; $_LM_CHOICE_WHY" "$flag"
}

# _spl_lane_mix_secret -> the pick line under the data rule (global CLAUDE.md
# "Spawn an agent", spec 110 D2, spec 115 section 5): secrets and personal
# data go to claude, grok, mistral or agy only (agy: owner HUM-10, t1
# bc110159, msgs 6bc5e849, b846aec4), in every path; none of them left ->
# hold, never qwen or codex. Sensitive i18n text (spec 115 T9, owner Q2 "2b")
# drafted by another vendor carries flag=needs_masked_agy_review: agy reviews
# only the masked copy
_spl_lane_mix_secret() {
  local flag=""
  _spl_lane_mix_choose "$_LM_MAIN" "claude grok mistral agy"
  if [[ "${_LM_KIND_WAS:-}" == i18n && "$_LM_CHOICE" != hold && "$_LM_CHOICE" != agy ]]; then
    flag=needs_masked_agy_review
    _LM_CHOICE_WHY+="; i18n text: agy reviews only the masked copy (do_spl_i18n_mask), never the original"
  fi
  case "$_LM_CHOICE" in
    claude) _spl_lane_mix_pick claude "data rule: secrets or personal data go to claude, grok, mistral or agy only; $_LM_CHOICE_WHY" "$flag" ;;
    grok) _spl_lane_mix_pick grok "data rule: secrets or personal data go to claude, grok, mistral or agy only; $_LM_CHOICE_WHY" "$flag" ;;
    mistral) _spl_lane_mix_pick mistral "data rule: secrets or personal data go to claude, grok, mistral or agy only; $_LM_CHOICE_WHY" "$flag" ;;
    agy) _spl_lane_mix_pick agy "data rule: secrets or personal data go to claude, grok, mistral or agy only; $_LM_CHOICE_WHY" "$flag" ;;
    *) _spl_lane_mix_pick hold "data rule: secrets or personal data go to claude, grok, mistral or agy only, and none may take it; $_LM_CHOICE_WHY: queue the work and send a blocker to the orchestrator" ;;
  esac
}

# _spl_lane_mix_instance -> _LM_INST (the hub's `fleet-load get` JSON) or
# _LM_INST_WHY (why it was not read), and the `instance:` line
_spl_lane_mix_instance() {
  local out log last
  _LM_INST="" _LM_INST_WHY=""
  if [[ "${LANE_MIX_INSTANCE:-1}" == 0 ]]; then _LM_INST_WHY="LANE_MIX_INSTANCE=0"
  else
    [[ -n "${ENV:-}" ]] && export LANE_ENV="$ENV"  # spl_lane_init reads it
    log="$(mktemp)"
    if ! spl_lane_init >"$log" 2>&1; then last="$(tail -n 1 "$log")"; _LM_INST_WHY="no hub client: ${last:0:160}"
    elif [[ "$LANE_MODE" != hub ]]; then _LM_INST_WHY="no fleet: LANE_FLEET / lease.conf LEASE_FLEET unset"
    else
      out="$(LANE_TIMEOUT="${LANE_MIX_HUB_TIMEOUT:-15}" spl_lane_spool fleet-load get 2>&1)"
      if jq -e '.agent_kinds_off | type == "array"' >/dev/null 2>&1 <<<"$out"; then _LM_INST="$out"
      else last="$(tail -n 1 <<<"$out")"; _LM_INST_WHY="the hub did not answer it: ${last:0:160}"; fi
    fi
    rm -f "$log"
  fi
  if [[ -n "$_LM_INST" ]]; then
    jq -r --arg b "${LANE_DESK_BOX:-}" "$(_spl_lane_mix_pauses_jq)"'"instance: kinds off \(.agent_kinds_off | if length > 0 then join(",") else "none" end), paused \(kind_pauses($b) | to_entries | if length > 0 then map("\(.key) until \(.value.until)") | join(", ") else "none" end) (hub)"' <<<"$_LM_INST"
  else
    printf 'instance: setting not read (%s): local checks only\n' "$_LM_INST_WHY"
  fi
}

# _spl_lane_mix_pauses_jq: the jq def kind_pauses($box), this box's running
# pauses {kind: {until, reason, box}} from a `fleet-load get` answer: its own
# entry of agent_kind_box_pauses (rdb 0341, keyed by workspace, kind and box;
# spec 192 row L5), else, from a hub without that field, agent_kinds_paused.
# A function, not a variable: the lazy loader keeps this file lazy.
_spl_lane_mix_pauses_jq() {
  # shellcheck disable=SC2016  # jq text
  printf '%s' 'def kind_pauses($box): if (.agent_kind_box_pauses | type) == "object"
  then .agent_kind_box_pauses | with_entries(.value = (.value[$box] // null)) | with_entries(select(.value != null))
  else (.agent_kinds_paused // {}) end; '
}

# _spl_lane_mix_inst_off <vendor> -> why the instance setting keeps it off
# (switched off, or paused on this box), else nothing
_spl_lane_mix_inst_off() {
  [[ -n "$_LM_INST" ]] || return 0
  jq -r --arg k "$1" --arg b "${LANE_DESK_BOX:-}" "$(_spl_lane_mix_pauses_jq)"'(kind_pauses($b)[$k]) as $p
    | if (.agent_kinds_off | index($k)) != null then "\($k) off in instance settings"
      elif $p != null then "\($k) paused in instance settings until \($p.until): \($p.reason) (box \($p.box))"
      else empty end' <<<"$_LM_INST"
}

# _spl_lane_mix_report <vendor> <verdict-epoch> <verdict> -> a fresh local
# limit verdict reported to the hub as a pause of that vendor on this box,
# until the verdict runs out here (LANE_MIX_LIMIT_FRESH)
_spl_lane_mix_report() {
  [[ -n "$_LM_INST" && "${LANE_MIX_REPORT:-1}" != 0 ]] || return 0
  local until out last
  until="$(date -u -d "@$(( $2 + ${LANE_MIX_LIMIT_FRESH:-21600} ))" +%Y-%m-%dT%H:%M:%SZ)"
  if out="$(LANE_TIMEOUT="${LANE_MIX_HUB_TIMEOUT:-15}" spl_lane_spool fleet-load pause "$1" "$until" "usage limit: $3" 2>&1)"; then
    printf 'instance: %s paused on this box until %s (reported: usage limit: %s)\n' "$1" "$until" "$3"
  else
    last="$(tail -n 1 <<<"$out")"
    printf 'WARN instance: the %s pause did not reach the hub: %s\n' "$1" "${last:0:160}"
  fi
}

# _spl_lane_mix_actual <registry> -> _LM_CNT, _LM_PCT, _LM_N: the last window
# spawns of this kind, one row per id (its latest), role seats 001..003 out.
# The kind is the row's last column; a row with none is simple_coding.
# One awk keeps the window newest by "time<TAB>vendor" (the order sort gave):
# sort | tail | cut were 3 of the 4 execs of every call (spec 133).
_spl_lane_mix_actual() {
  local v vendor
  _LM_N=0
  declare -F spl_is_role_seat >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  for v in "${LANE_MIX_VENDORS[@]}"; do _LM_CNT[$v]=0; done
  if [[ -r "$1" ]]; then
    while read -r vendor; do
      [[ -n "${_LM_CNT[$vendor]+x}" ]] || continue
      _LM_CNT[$vendor]=$(( _LM_CNT[$vendor] + 1 )); _LM_N=$(( _LM_N + 1 ))
    done < <(awk -F'\t' -v want="$_LM_KIND" -v win="$_LM_WIN" -v seat="^${SPL_ROLE_SEAT_RX}(@|$)" '
               $1 !~ seat && NF >= 5 {
                 k[$1] = $2; t[$1] = $5
                 kd[$1] = ($NF ~ /^(specs_and_docs|tests|simple_coding|complex_coding|i18n|secret|orchestration)$/) ? $NF : "simple_coding"
               }
               END {
                 n = 0; win += 0
                 for (i in k) {
                   if (kd[i] != want || win < 1) continue
                   key = t[i] "\t" k[i]
                   if (n == win) { if (key <= s[1]) continue; for (j = 1; j < n; j++) s[j] = s[j + 1]; n-- }
                   for (j = n; j >= 1 && s[j] > key; j--) s[j + 1] = s[j]
                   s[j + 1] = key; n++
                 }
                 for (j = 1; j <= n; j++) { sub(/^[^\t]*\t/, "", s[j]); print s[j] }
               }' "$1")
  fi
  for v in "${LANE_MIX_VENDORS[@]}"; do
    _LM_PCT[$v]=$(( _LM_N > 0 ? (_LM_CNT[$v] * 100 + _LM_N / 2) / _LM_N : 0 ))
  done
}

# _spl_lane_mix_table <cnf> <registry> -> the kind, its row vs its actual mix,
# and the task's tries
_spl_lane_mix_table() {
  local v st tries=""
  printf 'kind=%s (%s) main=%s backup=%s row=%s\n' "$_LM_KIND" "$_LM_KIND_WHY" "$_LM_MAIN" "$_LM_BACKUP" "$_LM_ROW"
  printf 'window=%s n=%s tolerance=%s cnf=%s registry=%s\n' "$_LM_WIN" "$_LM_N" "$_LM_TOL" "${1#"$APP_PATH"/}" "$2"
  printf '%-7s %6s %9s %6s %5s %-4s %s\n' vendor target effective actual count cli status
  for v in "${LANE_MIX_VENDORS[@]}"; do
    if [[ "${_LM_AVAIL[$v]}" != yes ]]; then st="skip (${_LM_AVAIL[$v]}); share to ${_LM_SHARE_TO[$v]}"
    elif (( _LM_PCT[$v] < _LM_EFF[$v] - _LM_TOL )); then st=under
    elif (( _LM_PCT[$v] > _LM_EFF[$v] + _LM_TOL )); then st=over
    else st=ok; fi
    printf '%-7s %5s%% %8s%% %5s%% %5s %-4s %s\n' "$v" "${_LM_TGT[$v]}" "${_LM_EFF[$v]}" "${_LM_PCT[$v]}" \
      "${_LM_CNT[$v]}" "$([[ ${_LM_AVAIL[$v]} == yes ]] && echo yes || echo no)" "$st"
  done
  if [[ -z "${LANE_MIX_TASK:-}" ]]; then echo "journal: no LANE_MIX_TASK, no try counted"; return 0; fi
  for v in "${LANE_MIX_VENDORS[@]}"; do
    [[ -n "${_LM_TRIED[$v]:-}" ]] && tries+=" $v=${_LM_TRIED[$v]}/${_LM_FAILS[$v]:-0}"
  done
  printf 'journal: task=%s tries=%s (vendor=tries/failed:%s) backup after %s failed\n' \
    "$LANE_MIX_TASK" "$_LM_TRIES" "${tries:- none}" "$LANE_MIX_TRIES_MAX"
}

# _spl_lane_mix_easy -> _LM_EASY, _LM_EASY_WHY: the per-kind nudge (spec 115
# section 2.1), the vendor furthest below its effective weight (out of the
# weights left) with this spawn counted, else nothing: the main takes it, as
# it does when it is the furthest below itself or ties. Any deficit counts,
# not only one past the tolerance: gated on the band, a 20-spawn window that
# moves in 5-point steps let the smaller vendors settle 6..11 points under
# (simple_coding 41/39/20 ran 52/33/14). Exact counts, no rounded
# percentages: the deficit is weight*(n+1) - count*sum, in 1/((n+1)*sum).
_spl_lane_mix_easy() {
  local v d best=0 sum=0
  _LM_EASY=""
  for v in "${LANE_MIX_VENDORS[@]}"; do sum=$(( sum + _LM_EFF[$v] )); done
  for v in "$_LM_MAIN" "${LANE_MIX_VENDORS[@]}"; do
    (( _LM_EFF[$v] > 0 )) || continue
    d=$(( _LM_EFF[$v] * (_LM_N + 1) - _LM_CNT[$v] * sum ))
    if (( d > best )); then _LM_EASY="$v" best="$d"; fi
  done
  if [[ -n "$_LM_EASY" && "$_LM_EASY" != "$_LM_MAIN" ]]; then
    _LM_EASY_WHY="$_LM_EASY has ${_LM_CNT[$_LM_EASY]} of the last $_LM_N $_LM_KIND spawns, under its ${_LM_EFF[$_LM_EASY]} of $sum"
  else
    _LM_EASY="" _LM_EASY_WHY="no $_LM_KIND vendor is further under its weight than the main"
  fi
  return 0
}

# _spl_lane_mix_pick <vendor|hold> <reason> [<flag>] -> the pick line; a
# reason says when the instance setting was not read
_spl_lane_mix_pick() {
  local l="/$1-spawn" why="$2" flag=""
  [[ "$1" == hold ]] && l=-
  [[ -n "${3:-}" ]] && flag=" flag=$3"
  [[ -z "$_LM_INST_WHY" ]] || why="$why; instance setting not read ($_LM_INST_WHY), local checks only"
  printf 'pick=%s launcher=%s kind=%s%s reason=%s\n' "$1" "$l" "$_LM_KIND" "$flag" "$why"
}

# _spl_lane_mix_user <spool-root> -> the agent user (SPOOL_AGENT_USER, else
# box.env), empty when LANE_MIX_AGENT_HOME names the home directly
_spl_lane_mix_user() {
  [[ -n "${LANE_MIX_AGENT_HOME:-}" ]] && return 0
  local u="${SPOOL_AGENT_USER:-}"
  [[ -z "$u" && -r "$1/box.env" ]] && u="$(sed -n 's/^SPOOL_AGENT_USER=//p' "$1/box.env" | tail -n 1)"
  echo "$u"
}

# _spl_lane_mix_home <user> -> the agent user's home (where the CLIs live)
_spl_lane_mix_home() {
  [[ -n "${LANE_MIX_AGENT_HOME:-}" ]] && { echo "$LANE_MIX_AGENT_HOME"; return; }
  local h=""
  [[ -n "$1" ]] && h="$(getent passwd "$1" | cut -d: -f6)"
  echo "${h:-$HOME}"
}

# _spl_lane_mix_test <user> <test-args...> -> test(1), as the agent user when
# that is someone else: its home is closed to the box user
_spl_lane_mix_test() {
  local u="$1"; shift
  if [[ -z "$u" || "$u" == "$(id -un)" ]]; then test "$@"
  else sudo -n -u "$u" test "$@" 2>/dev/null; fi
}

# _spl_lane_mix_cli <vendor> <user> <home> -> "yes", or why it is skipped.
# The binary is named after the vendor, except mistral's: vibe (spec 110 2.1).
# The auth marker is the pick's cnf read (_LM_MARKER).
_spl_lane_mix_cli() {
  local v="$1" user="$2" home="$3" var bin marker="${_LM_MARKER[$1]:-}" name="$1"
  [[ "$v" == mistral ]] && name=vibe
  var="${v^^}_BIN"
  bin="${!var:-$home/.local/bin/$name}"
  [[ "$bin" == /* ]] || bin="$(command -v "$bin" 2>/dev/null)"
  [[ -n "$bin" ]] && _spl_lane_mix_test "$user" -x "$bin" || { echo "no $v cli"; return; }
  [[ -z "$marker" ]] || _spl_lane_mix_test "$user" -e "$home/$marker" || { echo "$v not signed in"; return; }
  echo yes
}

# _spl_lane_mix_limit <vendor> <spool-root> <registry> [<since> <live>] ->
# "<epoch>\t<id> S2 kind=limit <age> ago" for the newest watchdog verdict
# (ctx*/<id>/out.s2) within LANE_MIX_LIMIT_FRESH s on one of that vendor's
# lanes, else nothing. The vendor is the id's registry kind, else its prefix
# (spec 061: c g a q; spec 110: m; spec 161: o). <since> and <live>: _spl_lane_mix_verdict.
_spl_lane_mix_limit() {
  local hit
  hit="$(_spl_lane_mix_verdict limit "$1" "$2" "$3" "${LANE_MIX_LIMIT_FRESH:-21600}" "${4:-0}" "${5:-}")"
  [[ -z "$hit" ]] || printf '%s\t%s\n' "${hit%%:*}" "${hit#*$'\t'}"
}

# _spl_lane_mix_auth <vendor> <spool-root> <registry> <user> <home> ->
# "<id> S2 kind=auth <age> ago" for the newest dead-key verdict (spec 110 2.5:
# a lane in agent-state `auth`, the watchdog's S2 kind=auth) on one of that
# vendor's lanes within LANE_MIX_AUTH_FRESH s, unless its auth marker is newer
# than the verdict (the owner re-keyed since), else nothing
_spl_lane_mix_auth() {
  local hit f marker="${_LM_MARKER[$1]:-}"
  hit="$(_spl_lane_mix_verdict auth "$1" "$2" "$3" "${LANE_MIX_AUTH_FRESH:-604800}")"
  [[ -n "$hit" ]] || return 0
  f="${hit%%$'\t'*}"; f="${f#*:}"
  [[ -n "$marker" ]] && _spl_lane_mix_test "$4" "$5/$marker" -nt "$f" && return 0
  echo "${hit#*$'\t'}"
}

# _spl_lane_mix_verdict <kind> <vendor> <spool-root> <registry> <fresh-s>
# [<since> <live>] -> "<epoch>:<file>\t<id> S2 kind=<kind> <age> ago" for the
# newest watchdog verdict (ctx*/<id>/out.s2) of that kind within <fresh-s> on
# one of that vendor's lanes, else nothing. A verdict not newer than the epoch
# <since> is skipped, and so is one on an id not in <live> ("|<id>|...|"),
# when <live> is set (SPL-3846). One grep -l over every out.s2, then one stat
# and one awk over its matches only: a fixed process count however many files
# the watchdog left (2,953 files took 107 s at ~4 processes each, SPL-4237).
_spl_lane_mix_verdict() {
  local want="$1" v="$2" wd="${LANE_MIX_WD_DIR:-$3/dispatch/wd}" fresh="$5" since="${6:-0}" live="${7:-}"
  local reg="$4" now hit fs
  fs=("$wd"/ctx*/*/out.s2)
  [[ -e "${fs[0]}" ]] || return 0
  now="$(date +%s)"
  hit="$(printf '%s\0' "${fs[@]}" | xargs -0 grep -l -- "^HIT S2 kind=$want" 2>/dev/null \
    | xargs -r -d '\n' stat -c $'%Y\t%n' 2>/dev/null \
    | awk -F'\t' -v now="$now" -v fresh="$fresh" -v since="$since" -v live="$live" -v v="$v" -v want="$want" -v reg="$reg" '
      BEGIN { while ((getline l < reg) > 0) { split(l, r, "\t"); k[r[1]] = r[2] } }
      { t = $1 + 0; f = substr($0, index($0, "\t") + 1)
        if (!(now - t <= fresh && t > best + 0 && t > since + 0)) next
        n = split(f, p, "/"); id = p[n - 1]
        if (live != "" && index(live, "|" id "|") == 0) next
        kk = (id in k) ? k[id] : ""
        if (kk == "") { pre = substr(id, 1, 2)
          kk = pre == "c-" ? "claude" : pre == "g-" ? "grok" : pre == "a-" ? "agy" : pre == "q-" ? "qwen" : pre == "m-" ? "mistral" : pre == "o-" ? "codex" : "" }
        if (kk != v) next
        best = t; out = t ":" f "\t" id " S2 kind=" want " " int((now - t) / 60) "m ago" }
      END { if (out != "") print out }')" || true
  [[ -z "$hit" ]] || printf '%s\n' "$hit"
}
