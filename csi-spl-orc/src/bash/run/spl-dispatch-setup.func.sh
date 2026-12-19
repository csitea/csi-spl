#!/bin/bash
#------------------------------------------------------------------------------
# @description Set up the master/failover dispatchers on this box
# @description (SPEC-spool-fleet-roles.md; the setup prompt is
# @description csi-spl-doc/doc/md/HOWTO-setup-dispatchers.md). Idempotent:
# @description each step checks first and does only what is missing.
# @description   1. the shared post-drop dir (mode 2777)
# @description   2. <spool root>/dispatch/lease.conf (the lease opt-in)
# @description   3. both briefs, rendered from features/dispatch/brief-dispatcher.tpl.md
# @description      ({TENANTS} is the command do_spl_dispatch_tenants, never a list: spec 158 M13)
# @description   4. each dispatcher's worktree <repo>-wt/<id>, BEFORE its spawn
# @description   5. its .claude/settings.local.json allowing desk replies, posts and archives (as itself) and the unanswered sweep
# @description      (any other env vars, any order: spl_dispatch_env_rules; a desk-rule change writes a new file)
# @description      (+ the path in git's info/exclude). A running session does
# @description      not load a settings file created after it started: that
# @description      is reported as RELAUNCH, never done here
# @description   6. the spawn (fixed id, --dangerously-skip-permissions) when no live
# @description      claude process carries that id
# @description   7. a desk in every workspace (do_spl_desk_up) where unseated
# @description   8. the legacy registry row, when DISPATCH_LEGACY_REGISTRY is set
# @description   9. the lease loops (do_spl_dispatch_lease ensure)
# @description  10. the channel subscriptions (do_spl_dispatch_subscribe): every
# @description      OD seat of every fleet box in every channel (SPEC 2.1). It
# @description      reads the hub DB even in the dry run (DISPATCH_SUBSCRIBE=0 skips)
# @description  11. the unanswered-post sweep cron (do_spl_unanswered_sweep_install_cron,
# @description      SPEC 3.2: the pull that finds posts nobody answered;
# @description      DISPATCH_SWEEP=0 skips)
# @description Dry run unless DRY_RUN=0: prints one "PLAN <step> <what>" line
# @description per action and touches nothing. Verify with do_spl_dispatch_check.
# @param ENV (required) - dev or prd, the hub the desks seat at
# @param DISPATCH_MASTER (optional) - default lease.conf LEASE_MASTER, else c-002
# @param DISPATCH_FAILOVER (optional) - default lease.conf LEASE_FAILOVER, else c-003
# @param DISPATCH_ORCH (optional) - default lease.conf LEASE_ORCH, else c-001
# @param DISPATCH_TENANTS (optional) - space-separated workspaces; default every
# @param   workspace with a pinned desk box under the state dir
# @param DISPATCH_SKIP_TENANTS (optional) - also left out of that default, on top of the test workspaces (spl_test_workspaces: e2e, <spool root>/dispatch/test-workspaces, SWEEP_SKIP_RE)
# @param DISPATCH_REPO (optional) - the git checkout the worktrees branch off; default this tree
# @param DISPATCH_POSTS_DIR (optional) - default <spool root>/dispatch/posts
# @param DISPATCH_ROOT_KEY_DIR (optional) - dir holding <workspace>.json tenant
# @param   root keys, needed only for a desk box that is not pinned yet
# @param DISPATCH_LEGACY_REGISTRY (optional) - a second registry.tsv to carry the rows
# @param DISPATCH_SUBSCRIBE (optional) - 0 skips step 10 (no hub DB read or write)
# @param DISPATCH_FLEET (optional) - fleet mode (CLE-77911): the fleet's name; with it lease.conf also gets
# @param   LEASE_FLEET / LEASE_MACHINE (DISPATCH_MACHINE, default the desk box id: the <box> of <ID>@<box>) / LEASE_PRIORITY
# @param   (DISPATCH_PRIORITY, e.g. pc,sat) / LEASE_ENV ($ENV) / LEASE_TENANT (DISPATCH_LEASE_TENANT) /
# @param   LEASE_DESK_BOX (DESK_BOX: each machine needs its own desk box id in a workspace).
# @param   LEASE_MACHINE / LEASE_DESK_BOX are written only when DISPATCH_MACHINE / DESK_BOX are
# @param   set; otherwise both follow box.env SPOOL_DESK_BOX (a box rename needs no edit here).
# @param   Unset, the fleet lines already in lease.conf are KEPT: a re-run never silently leaves fleet mode
# @param DISPATCH_SWEEP (optional) - 0 skips step 11 (the sweep cron)
# @param DISPATCH_STEPS (optional) - only these step numbers (space or comma separated, e.g. "3 5":
# @param   re-render the briefs and settings, no spawn, desk or lease); default every step
# @param DISPATCH_ASKS_OWNER / DISPATCH_ASKS_RERAISE_MIN / DISPATCH_ASKS_OWNER_MIN (optional) - the asks
# @param   timer's knobs (CLE-77929, do_spl_asks_tick): written to lease.conf as ASKS_OWNER (the owner's
# @param   HUM-<n>: the DM leg for an ask unacked ASKS_OWNER_MIN), ASKS_RERAISE_MIN, ASKS_OWNER_MIN.
# @param DISPATCH_ASKS_LOCK_MIN / DISPATCH_ASKS_MAX_RAISES (optional) - the share-group deltas (CLE-77942):
# @param   ASKS_LOCK_MIN (an acked ask's holder quiet that long is released, default 60) and
# @param   ASKS_MAX_RAISES (the delivery limit before the dead-letter to the owner, default 4).
# @param   Unset, the ASKS_ lines already in lease.conf are KEPT
# @param DISPATCH_DESK_USER (optional) - the OS user the taught desk commands and allow rules run as;
# @param   default spl_desk_user (SPOOL_DESK_USER, else box.env), else DISPATCH_BOX_USER (spec 069 row B8)
# @param DISPATCH_AGENT_USER (optional) - the OS user the seats run as, default SPOOL_AGENT_USER; equal
# @param   to the desk user, the commands carry no sudo
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=prd ./run -a do_spl_dispatch_setup
# @example ENV=prd DRY_RUN=0 ./run -a do_spl_dispatch_setup
# @example ENV=prd DISPATCH_STEPS='3 5' DRY_RUN=0 ./run -a do_spl_dispatch_setup
#------------------------------------------------------------------------------
# this machine's desk box id (specs/058), also when sourced on its own
# spl_role_seat: the role seat ids in their live vendor letter (SPL-1695)
declare -F spl_role_seat >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../features/spawn-agents/lib/spool-env.inc.sh"
declare -F spl_desk_box_default >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-desk-box.func.sh"
# spl_desk_user: the desk user (spec 069 section 8.3) the desk commands run as
declare -F spl_desk_user >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-cloud-cnf.func.sh"
# the one lease.conf writer (SPL-1713: keeps the other keys, leaves a .bak)
declare -F spl_lease_conf_write >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-lease-conf.func.sh"

do_spl_dispatch_setup() {
  spl_dispatch_cnf || return 1
  local rc
  spl_dispatch_setup_steps; rc=$?
  rm -rf "$SPL_DISPATCH_TMP"
  return $rc
}

spl_dispatch_setup_steps() {
  local dry=1 id
  [[ "${DRY_RUN:-1}" == 0 ]] && dry=0
  [[ "${DRY_RUN:-1}" == 0 || "${DRY_RUN:-1}" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  SPL_DISPATCH_DRY=$dry
  [[ "${DISPATCH_STEPS:-}" =~ ^[0-9,\ ]*$ ]] || { do_log "FATAL DISPATCH_STEPS must be step numbers, got '$DISPATCH_STEPS'"; return 1; }

  spl_dispatch_setup_shared || return 1
  for id in "$DISPATCH_MASTER" "$DISPATCH_FAILOVER"; do
    spl_dispatch_setup_dispatcher "$id" || return 1
  done
  spl_dispatch_setup_services "$dry" || return 1
  ((dry)) && do_log "OK DRY_RUN nothing was touched - re-run with DRY_RUN=0 to apply"
  return 0
}

# spl_dispatch_setup_shared: steps 1 (the post-drop dir) and 2 (lease.conf),
# the box-wide ones.
spl_dispatch_setup_shared() {
  # 1. post-drop dir
  if ! spl_dispatch_step 1 posts-dir; then :
  elif [[ -d "$DISPATCH_POSTS_DIR" && "$(stat -c %a "$DISPATCH_POSTS_DIR")" == 2777 ]]; then
    spl_dispatch_ok posts-dir "$DISPATCH_POSTS_DIR"
  else
    spl_dispatch_do posts-dir "mkdir -p + chmod 2777 $DISPATCH_POSTS_DIR" \
      bash -c 'mkdir -p "$1" && chmod 2777 "$1"' _ "$DISPATCH_POSTS_DIR" || return 1
  fi

  # 2. lease.conf
  local conf
  spl_dispatch_lease_conf_text || return 1
  if ! spl_dispatch_step 2 lease-conf; then :
  elif [[ -f "$LEASE_CONF" && "$(cat "$LEASE_CONF")" == "$(printf '%s\n' "$conf" | spl_lease_conf_merge "$LEASE_CONF")" ]]; then
    spl_dispatch_ok lease-conf "$LEASE_CONF"
  else
    # through the one writer: a key this text lacks is kept, never dropped,
    # and the old file is left as lease.conf.bak-<UTC>-setup
    spl_dispatch_do lease-conf "write $LEASE_CONF ($DISPATCH_MASTER / $DISPATCH_FAILOVER / $DISPATCH_ORCH)" \
      spl_dispatch_lease_conf_put "$conf" || return 1
  fi
}

# spl_dispatch_lease_conf_put <text>: step 2's write, via spl_lease_conf_write.
spl_dispatch_lease_conf_put() {
  printf '%s\n' "$1" | spl_lease_conf_write "$LEASE_CONF" setup
}

# spl_dispatch_setup_dispatcher <id>: steps 3-8 for one dispatcher, the master
# or the failover.
spl_dispatch_setup_dispatcher() {
  local id="$1" role peer rule first brief wt
  if [[ "$id" == "$DISPATCH_MASTER" ]]; then
    role=master peer="$DISPATCH_FAILOVER"
    rule="You are the master: you normally hold it. If a lease message says otherwise, obey it."
    first="Start dispatching: read your inbox, then run steadily; check it at every natural breakpoint."
  else
    role=failover peer="$DISPATCH_MASTER"
    rule="You are the failover: stay STANDBY (read nothing, post nothing) until a 'DISPATCH LEASE: you are now ACTIVE' message. Then dispatch your own inbox AND $DISPATCH_MASTER's unread inbox (\`spool recv --as $DISPATCH_MASTER\`; skip what $DISPATCH_MASTER's outbox shows it already handled) until 'STANDBY'."
    first="Go STANDBY: confirm the lease shows $DISPATCH_MASTER, then wait for a lease message."
  fi
  # 3. brief
  brief="$DISPATCH_BRIEF_DIR/brief-dispatcher-$id.md"
  spl_dispatch_render "$id" "$role" "$peer" "$rule" "$first" > "$SPL_DISPATCH_TMP/brief" || return 1
  if ! spl_dispatch_step 3 brief; then :
  elif cmp -s "$SPL_DISPATCH_TMP/brief" "$brief"; then
    spl_dispatch_ok brief "$brief"
  else
    spl_dispatch_do brief "render $brief" bash -c 'mkdir -p "$(dirname "$2")" && cp "$1" "$2"' _ "$SPL_DISPATCH_TMP/brief" "$brief" || return 1
  fi
  # 4. worktree, before the spawn so the session starts with its settings;
  # the one do_spl_dispatch_check reads (the identity map's, else
  # <main checkout>-wt/<id>), so setup and check never name two dirs
  wt="$(spl_dispatch_worktree "$id")"
  if ! spl_dispatch_step 4 worktree; then :
  elif [[ -d "$wt" ]]; then
    spl_dispatch_ok worktree "$wt"
  else
    spl_dispatch_do worktree "git worktree add $wt -b $id-dispatcher-$role origin/master" \
      git -C "$DISPATCH_REPO" worktree add -b "$id-dispatcher-$role" "$wt" origin/master || return 1
  fi
  # 5. settings
  if spl_dispatch_step 5 settings; then spl_dispatch_settings "$id" "$wt" || return 1; fi
  # 6. spawn
  if spl_dispatch_step 6 spawn; then spl_dispatch_spawn "$id" "$role" "$brief" "$wt" || return 1; fi
  # 7. desks
  if spl_dispatch_step 7 desk; then spl_dispatch_desks "$id" || return 1; fi
  # 8. legacy registry
  if spl_dispatch_step 8 legacy-registry; then spl_dispatch_legacy_row "$id" || return 1; fi
}

# spl_dispatch_setup_services <dry>: steps 9 (lease loops), 10 (channel
# subscriptions) and 11 (the unanswered-post sweep cron).
spl_dispatch_setup_services() {
  local dry="$1"
  # 9. lease loops
  if spl_dispatch_step 9 lease-loops; then
    spl_dispatch_do lease-loops "LEASE_CMD=ensure do_spl_dispatch_lease" \
      spl_dispatch_lease_ensure || return 1
  fi

  # 10. channel subscriptions (its own plan lines; a subshell, so its scratch
  # dir is not this one)
  if [[ "${DISPATCH_SUBSCRIBE:-1}" != 0 ]] && spl_dispatch_step 10 subscribe; then
    ( DRY_RUN=$dry do_spl_dispatch_subscribe ) || return 1
  fi

  # 11. the unanswered-post sweep cron (its own crontab diff in the dry run)
  if [[ "${DISPATCH_SWEEP:-1}" != 0 ]] && spl_dispatch_step 11 sweep; then
    ( DRY_RUN=$dry do_spl_unanswered_sweep_install_cron ) || return 1
  fi
}

# spl_dispatch_lease_conf_text: sets the caller's conf to the lease.conf this
# setup wants - the three roles, the fleet keys (given, or carried over from
# the current file so a re-run keeps fleet mode), the asks timer's knobs
# (given, or carried over), and the per-role rankings LEASE_PRIORITY_ORCH /
# _DISPATCH (always carried over: do_spl_lease_rank owns them). Lines keep the
# current file's order, so a re-run that changes nothing rewrites nothing.
# 1 with the FATAL on a malformed knob.
spl_dispatch_lease_conf_text() {
  local k v
  conf="$(printf 'LEASE_MASTER=%s\nLEASE_FAILOVER=%s\nLEASE_ORCH=%s\n' "$DISPATCH_MASTER" "$DISPATCH_FAILOVER" "$DISPATCH_ORCH")"
  if [[ -n "${DISPATCH_FLEET:-}" ]]; then
    conf+=$'\n'"$(printf 'LEASE_FLEET=%s\nLEASE_PRIORITY=%s\nLEASE_ENV=%s\nLEASE_TENANT=%s' \
      "$DISPATCH_FLEET" "${DISPATCH_PRIORITY:-}" "$ENV" "${DISPATCH_LEASE_TENANT:-}")"
    # the machine and its desk box are pinned only when given: unset, both
    # follow box.env SPOOL_DESK_BOX, so a box rename needs no lease.conf edit
    [[ -n "${DISPATCH_MACHINE:-}" ]] && conf+=$'\n'"LEASE_MACHINE=$DISPATCH_MACHINE"
    [[ -n "${DESK_BOX:-}" ]] && conf+=$'\n'"LEASE_DESK_BOX=$DESK_BOX"
    # no setup knob writes the per-role rankings: dropping them here would
    # silently revert the ranking to LEASE_PRIORITY
    v="$(grep -E '^LEASE_PRIORITY_(ORCH|DISPATCH)=' "$LEASE_CONF" 2>/dev/null)"
    [[ -n "$v" ]] && conf+=$'\n'"$v"
  elif grep -qE '^LEASE_FLEET=' "$LEASE_CONF" 2>/dev/null; then
    # a re-run without DISPATCH_FLEET keeps fleet mode: dropping it would let
    # this machine act beside the fleet's holder
    conf+=$'\n'"$(grep -E '^LEASE_(FLEET|MACHINE|PRIORITY(_ORCH|_DISPATCH)?|ENV|TENANT|DESK_BOX)=' "$LEASE_CONF")"
  fi
  # the asks timer's knobs (CLE-77929): given ones are written, the others
  # carried over from the current file, so a re-run never drops them
  for k in OWNER RERAISE_MIN OWNER_MIN LOCK_MIN MAX_RAISES; do
    v="DISPATCH_ASKS_$k"; v="${!v:-}"
    if [[ -z "$v" ]]; then
      v="$(sed -n "s/^ASKS_$k=//p" "$LEASE_CONF" 2>/dev/null | tail -1)"
    fi
    [[ -z "$v" ]] && continue
    [[ "$k" == OWNER && ! "$v" =~ ^HUM-[0-9]+$ ]] && { do_log "FATAL DISPATCH_ASKS_OWNER must be a human id (HUM-<n>), got '$v'"; return 1; }
    [[ "$k" != OWNER && ! "$v" =~ ^[0-9]+$ ]] && { do_log "FATAL DISPATCH_ASKS_$k must be minutes, got '$v'"; return 1; }
    conf+=$'\n'"ASKS_$k=$v"
  done
  # the current file's key order first, then the keys it lacks (order above)
  [[ -f "$LEASE_CONF" ]] || return 0
  conf="$(awk 'FNR == NR { k = $0; sub(/=.*/, "", k); if (!(k in at)) { at[k] = ++n }; next }
    { k = $0; sub(/=.*/, "", k); if (!(k in at)) rest[++r] = $0; else if (!(at[k] in mine)) mine[at[k]] = $0 }
    END { for (i = 1; i <= n; i++) if (i in mine) print mine[i]; for (i = 1; i <= r; i++) print rest[i] }' \
    "$LEASE_CONF" <(printf '%s\n' "$conf"))"
}

# Ids, dirs and the workspace list, shared with do_spl_dispatch_check.
spl_dispatch_cnf() {
  [[ "${ENV:-}" =~ ^(dev|prd)$ ]] || { do_log "FATAL ENV must be dev or prd"; return 1; }
  spl_lease_init ro || return 1
  # the role ids lease.conf names (spec 061 L6: c-001..003 after the switch);
  # a hard-coded CLE-00N here read both live dispatchers as "not running"
  spl_lease_conf
  DISPATCH_MASTER="${DISPATCH_MASTER:-${LEASE_MASTER:-$(spl_role_seat 2)}}"
  DISPATCH_FAILOVER="${DISPATCH_FAILOVER:-${LEASE_FAILOVER:-$(spl_role_seat 3)}}"
  DISPATCH_ORCH="${DISPATCH_ORCH:-${LEASE_ORCH:-$(spl_role_seat 1)}}"
  local v
  declare -F spl_is_agent_id >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  declare -F spl_dispatch_worktree >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-dispatch-check.func.sh"
  for v in DISPATCH_MASTER DISPATCH_FAILOVER DISPATCH_ORCH; do
    spl_is_participant_id "${!v}" || { do_log "FATAL $v is not an agent id: '${!v}'"; return 1; }
  done
  [[ "$DISPATCH_MASTER" != "$DISPATCH_FAILOVER" ]] || { do_log "FATAL master and failover are the same id"; return 1; }
  # the MAIN checkout, also when this runs from another worktree of it (the
  # desk cron's checkout): the dispatcher worktrees sit next to the main one
  if [[ -z "${DISPATCH_REPO:-}" ]]; then
    local here common
    here="${APP_PATH:-$(cd "$PROJ_PATH/.." && pwd)}"
    common="$(git -C "$here" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
    if [[ "$common" == */.git ]]; then DISPATCH_REPO="${common%/.git}"; else DISPATCH_REPO="$here"; fi
  fi
  DISPATCH_POSTS_DIR="${DISPATCH_POSTS_DIR:-$LEASE_DIR/posts}"
  DISPATCH_BRIEF_DIR="${DISPATCH_BRIEF_DIR:-$LEASE_DIR/briefs}"
  DISPATCH_BOX_USER="${DISPATCH_BOX_USER:-${SPOOL_BOX_USER:-$(id -un)}}"
  local org_app; org_app="$(basename "$PROJ_PATH")"; org_app="${org_app%-orc}"
  DISPATCH_DESK_OWNER="$(spl_dispatch_desk_owner)"
  DISPATCH_STATE_DIR="$(spl_dispatch_state_dir "$org_app")"
  DISPATCH_DESK_BOX="${DESK_BOX:-$(spl_desk_box_default)}"
  if [[ -n "${DISPATCH_TENANTS:-}" ]]; then :
  elif spl_dispatch_owner_hop; then DISPATCH_TENANTS="$(spl_dispatch_owner_tenants "$DISPATCH_STATE_DIR" "$DISPATCH_DESK_BOX")"
  else DISPATCH_TENANTS="$(spl_dispatch_desk_tenants "$DISPATCH_STATE_DIR" "$DISPATCH_DESK_BOX")"; fi
  [[ -n "${DISPATCH_TENANTS:-}" ]] || { do_log "FATAL no workspace: set DISPATCH_TENANTS (none pinned under $DISPATCH_STATE_DIR/desk)"; return 1; }
  SPL_DISPATCH_TMP="$(mktemp -d)" || return 1
}

# spl_dispatch_desk_owner: the OS user whose state root holds this box's desks
# (SPL-7894): DISPATCH_DESK_USER, else spl_desk_user (SPOOL_DESK_USER), else the
# box user (SPOOL_BOX_USER, environment or box.env, else DISPATCH_BOX_USER), as
# spool_desk_user defaults it (spec 069 section 8.3). Never the agent user: a
# box whose box.env sets no SPOOL_DESK_USER keeps its desks under the box user,
# and the heal looked under the agent user's home (SPL-8510). Empty when that
# is the runner itself: the runner's own root, as before.
spl_dispatch_desk_owner() {
  local u="${DISPATCH_DESK_USER:-}"
  [[ -n "$u" ]] || ! declare -F spl_desk_user >/dev/null || u="$(spl_desk_user)"
  [[ -n "$u" ]] || u="$(spl_box_key SPOOL_BOX_USER)"
  [[ -n "$u" ]] || u="${DISPATCH_BOX_USER:-}"
  [[ "$u" == "$(id -un)" ]] || printf '%s' "$u"
}

# spl_dispatch_state_dir <org-app>: SPL_STATE_DIR, else the desk owner's root
# (spl_desk_state_root), else the runner's $HOME root. The rotation's heal runs
# as the box user while the desks live under the agent user: under the
# runner's $HOME it found no pinned desk and every heal failed (SPL-7894).
spl_dispatch_state_dir() {
  [[ -n "${SPL_STATE_DIR:-}" ]] && { printf '%s' "$SPL_STATE_DIR"; return 0; }
  [[ -n "$DISPATCH_DESK_OWNER" ]] && SPOOL_DESK_USER="$DISPATCH_DESK_OWNER" SPL_ORG_APP="$1" spl_desk_state_root "$ENV" 2>/dev/null && return 0
  printf '%s' "$HOME/.local/share/$1/cloud/$ENV"
}

# spl_dispatch_owner_hop: 0 when the desks are another user's and this user
# cannot enter their desk root (0700): the desk reads and writes then run as
# that user (sudo -n -u <owner>).
spl_dispatch_owner_hop() {
  [[ -n "${DISPATCH_DESK_OWNER:-}" ]] && ! spl_desk_root_enterable "$DISPATCH_STATE_DIR/desk"
}

# spl_dispatch_owner_tenants <state dir> <desk box>: spl_dispatch_desk_tenants,
# the pinned desks listed as the desk owner.
spl_dispatch_owner_tenants() {
  local p d out=""
  while IFS= read -r p; do
    d="${p%/"$2"/pinned}"; d="${d##*/}"
    spl_dispatch_tenant_skip "$d" || out+="${out:+ }$d"
  done < <(sudo -n -u "$DISPATCH_DESK_OWNER" find "$1/desk" -mindepth 3 -maxdepth 3 -path "*/$2/pinned" 2>/dev/null | sort)
  printf '%s' "$out"
}

# spl_dispatch_desk_tenants <state dir> <desk box>: the workspaces with a
# pinned desk of <desk box> (in any desk root spl_desk_glob walks), minus the
# test and skipped ones, space-separated. do_spl_dispatch_tenants prints them too.
spl_dispatch_desk_tenants() {
  local d out=""
  while IFS= read -r -u 9 d; do
    [[ -e "$d" ]] || continue
    d="${d%/"$2"/pinned}"; d="${d##*/}"
    spl_dispatch_tenant_skip "$d" && continue
    out+="${out:+ }$d"
  done 9< <(SPL_STATE_DIR="$1" spl_desk_glob "*/$2/pinned")
  printf '%s' "$out"
}

# 0 when workspace <ws> is left out of the dispatchers' list: DISPATCH_SKIP_TENANTS or a test one.
spl_dispatch_tenant_skip() {
  [[ " ${DISPATCH_SKIP_TENANTS-} " == *" $1 "* ]] || spl_test_workspace "$1"
}

spl_dispatch_lease_ensure() { LEASE_CMD=ensure do_spl_dispatch_lease; }

spl_dispatch_ok() { echo "OK   $1 $2"; }

# spl_dispatch_step <n> <name>: 0 when step <n> runs (DISPATCH_STEPS unset or
# names it), else prints a SKIP line and returns 1.
spl_dispatch_step() {
  [[ -z "${DISPATCH_STEPS:-}" || " ${DISPATCH_STEPS//,/ } " == *" $1 "* ]] && return 0
  echo "SKIP $2 (DISPATCH_STEPS=$DISPATCH_STEPS)"
  return 1
}

# PLAN line in a dry run; the command itself otherwise.
spl_dispatch_do() {
  local step="$1" what="$2"; shift 2
  echo "PLAN $step $what"
  (( SPL_DISPATCH_DRY )) && return 0
  "$@" || { do_log "FATAL $step failed: $what"; return 1; }
}

spl_dispatch_render() {
  local tpl="$PROJ_PATH/src/bash/features/dispatch/brief-dispatcher.tpl.md"
  [[ -f "$tpl" ]] || { do_log "FATAL no brief template $tpl"; return 1; }
  ID="$1" ROLE="$2" PEER="$3" LEASE_RULE="$4" FIRST_STEP="$5" ORCH="$DISPATCH_ORCH" MASTER="$DISPATCH_MASTER" \
  FAILOVER="$DISPATCH_FAILOVER" SROOT="${SPOOL_ROOT:-/var/spool-hub}" POSTS="$DISPATCH_POSTS_DIR" ENVN="$ENV" \
  TENANTS="$(spl_dispatch_tenants_text "$1")" ORC="$PROJ_PATH" BOXU="$DISPATCH_BOX_USER" \
  REPLY_CMD="$(spl_dispatch_reply_cmd "$1")" TAKE_CMD="$(spl_dispatch_take_cmd "$1")" WT_ORC="$(spl_dispatch_worktree "$1")/csi-spl-orc" \
  python3 - "$tpl" <<'PY'
import os, sys
s = open(sys.argv[1]).read()
e = os.environ
for k, v in {"ID": e["ID"], "ROLE": e["ROLE"], "PEER": e["PEER"], "LEASE_RULE": e["LEASE_RULE"],
             "FIRST_STEP": e["FIRST_STEP"], "ORCH": e["ORCH"], "MASTER": e["MASTER"],
             "FAILOVER": e["FAILOVER"], "SPOOL_ROOT": e["SROOT"], "POSTS_DIR": e["POSTS"],
             "ENV": e["ENVN"], "TENANTS": e["TENANTS"], "ORC": e["ORC"], "BOX_USER": e["BOXU"],
             "REPLY_CMD": e["REPLY_CMD"], "TAKE_CMD": e["TAKE_CMD"], "WT_ORC": e["WT_ORC"]}.items():
    s = s.replace("{" + k + "}", v)
sys.stdout.write(s)
PY
}

# spl_dispatch_tenants_text <id>: the brief's {TENANTS}, a command the seat
# runs, never a list (spec 158 4.3 item 3a, M13): a list rendered here was
# frozen at setup, and a workspace seated later was missing from it (the
# failover seat missed the owner's posts there, 2026-10-26).
spl_dispatch_tenants_text() {
  printf 'the ones `%s` prints, run from `%s` (one per line: the fleet'"'"'s workspaces at the hub plus the pinned desks of this box; run it again whenever you need the list, a workspace created after this brief is in it)' \
    "$(spl_dispatch_desk_hop)env ENV=$ENV ./run -a do_spl_dispatch_tenants --quiet" "$(spl_dispatch_worktree "$1")/csi-spl-orc"
}

# spl_dispatch_desk_hop: the prefix a dispatcher's desk command runs under
# (spec 069 section 8.3, row B8): "sudo -u <desk user> ", the desk user being
# DISPATCH_DESK_USER, else spl_desk_user (SPOOL_DESK_USER, else box.env), else
# DISPATCH_BOX_USER as before the key. Empty when the seat already runs as the
# desk user (DISPATCH_AGENT_USER, else SPOOL_AGENT_USER): no sudo at all.
spl_dispatch_desk_hop() {
  local u="${DISPATCH_DESK_USER:-}"
  [[ -n "$u" ]] || ! declare -F spl_desk_user >/dev/null || u="$(spl_desk_user)"
  u="${u:-$DISPATCH_BOX_USER}"
  [[ "$u" == "${DISPATCH_AGENT_USER:-${SPOOL_AGENT_USER:-}}" ]] && return 0
  printf 'sudo -u %s ' "$u"
}

# The desk-reply command the brief teaches <id>: ONE command (no cd, no $(),
# no &&: the harness judges each part of a compound line on its own), run from
# the seat's own worktree csi-spl-orc, the body read from a file.
spl_dispatch_reply_cmd() {
  echo "$(spl_dispatch_desk_hop)env ENV=$ENV TENANT_ID=<workspace> DESK_AGENT=$1 DESK_TO=<HUM-n> DESK_TASK=<full topic uuid> DESK_BODY_FILE=<file> DRY_RUN=0 ./run -a do_spl_desk_reply"
}

# The take command the brief teaches <id> (t1 bc1a43e1 fix C): the same ONE
# command shape as the reply; it posts "Taken by <id>@<box>: <plan>" in the
# topic before any work, once per unanswered human post.
spl_dispatch_take_cmd() {
  echo "$(spl_dispatch_desk_hop)env ENV=$ENV TENANT_ID=<workspace> DESK_AGENT=$1 DESK_TO=<HUM-n> DESK_TASK=<full topic uuid> TAKE_PLAN='<one-line plan>' DRY_RUN=0 ./run -a do_spl_take"
}

# The permissions a dispatcher gets beyond auto mode: as itself
# (DESK_AGENT=<id>) on this ENV it may reply in a topic, take a post
# (do_spl_take), open a new channel
# topic and archive a topic (owner, 2026-10-03 18:26Z, t1 d40c3e2f: "The
# dispatchers must be able to post. The dispatcher should be doing everything
# as well."). do_spl_dispatch_check proves the reply rule matches
# spl_dispatch_reply_cmd.
spl_dispatch_settings_json() {
  local a hop; hop="$(spl_dispatch_desk_hop)"
  {
  for a in do_spl_desk_reply do_spl_take do_spl_desk_post do_spl_topic_archive; do
    printf '      "Bash(%senv ENV=%s TENANT_ID=* DESK_AGENT=%s * ./run -a %s)"\n' "$hop" "$ENV" "$1" "$a"
  done
  # The unanswered sweep reads every workspace (no DESK_AGENT); its cron runs
  # it every 10 min anyway (owner 2026-10-03: "The dispatcher should be doing
  # everything as well").
  spl_dispatch_env_rules do_spl_unanswered_sweep
  } | sed '$!s/$/,/' | { printf '{\n  "permissions": {\n    "allow": [\n'; cat; printf '    ]\n  }\n}\n'; }
}

# The allow rules for a read-only <action> on this ENV with any other env vars,
# in any order and number. The harness's ' * ' needs at least one word, so the
# bare command and each side of ENV=<env> are their own form (2026-10-04, both
# refused: the bare command at 08:16Z, SPOOL_ROOT=... before ENV=prd later).
spl_dispatch_env_rules() {
  local f hop; hop="$(spl_dispatch_desk_hop)"
  for f in "ENV=$ENV" "ENV=$ENV *" "* ENV=$ENV" "* ENV=$ENV *"; do
    printf '      "Bash(%senv %s ./run -a %s)"\n' "$hop" "$f" "$1"
  done
}

spl_dispatch_settings() {
  local id="$1" wt="$2" f="$2/.claude/settings.local.json" exc pid new=0
  spl_dispatch_settings_json "$id" > "$SPL_DISPATCH_TMP/settings"
  if cmp -s "$SPL_DISPATCH_TMP/settings" "$f"; then
    spl_dispatch_ok settings "$f"
  else
    # Changed desk rules (DESK_AGENT=) get a NEW file, any other change is
    # written in place: the file's birth time is when its desk rules last
    # changed, which do_spl_dispatch_check compares with the session start.
    [[ "$(grep -F 'DESK_AGENT=' "$f" 2>/dev/null)" != "$(grep -F 'DESK_AGENT=' "$SPL_DISPATCH_TMP/settings")" ]] && new=1
    spl_dispatch_do settings "write $f (desk reply / post / archive as $id, unanswered sweep$( ((new)) && echo '; desk rules changed: a new file'))" \
      bash -c 'mkdir -p "$(dirname "$2")" && { [ "$3" = 0 ] || rm -f "$2"; cp "$1" "$2"; }' _ "$SPL_DISPATCH_TMP/settings" "$f" "$new" || return 1
  fi
  exc="$(git -C "$DISPATCH_REPO" rev-parse --git-common-dir 2>/dev/null)/info/exclude"
  [[ "$exc" == /* ]] || exc="$DISPATCH_REPO/$exc"
  if grep -qx '.claude/settings.local.json' "$exc" 2>/dev/null; then
    spl_dispatch_ok exclude "$exc"
  else
    spl_dispatch_do exclude "add .claude/settings.local.json to $exc" \
      bash -c 'mkdir -p "$(dirname "$1")" && echo .claude/settings.local.json >> "$1"' _ "$exc" || return 1
  fi
  pid="$(spl_lease_agent_pid "$id")"
  if [[ -n "$pid" ]] && spl_dispatch_stale_settings "$pid" "$f"; then
    echo "RELAUNCH $id pid=$pid started before $f: relaunch it (resume its session) so the setting loads"
  fi
  return 0
}

# 0 when the process started before the settings file was last written (or the
# file is absent): such a session runs without it.
spl_dispatch_stale_settings() {
  local start mt
  start="$(stat -c %Y "${LEASE_PROC_ROOT:-/proc}/$1" 2>/dev/null)" || return 0
  mt="$(stat -c %Y "$2" 2>/dev/null)" || return 0
  (( start < mt ))
}

# 0 when the process started before the settings file's desk rules were
# written: its birth time (spl_dispatch_settings makes a new file only when
# they change), else - no birth time on this filesystem - its mtime. A rewrite
# for another rule (the sweep's, 2026-10-04 08:18Z) leaves them loaded.
spl_dispatch_stale_desk_rules() {
  local start since
  start="$(stat -c %Y "${LEASE_PROC_ROOT:-/proc}/$1" 2>/dev/null)" || return 0
  since="$(stat -c %W "$2" 2>/dev/null)" || return 0
  [[ "$since" =~ ^[1-9][0-9]*$ ]] || since="$(stat -c %Y "$2" 2>/dev/null)" || return 0
  (( start < since ))
}

spl_dispatch_spawn() {
  local id="$1" role="$2" brief="$3" pid reuse=0
  pid="$(spl_lease_agent_pid "$id")"
  if [[ -n "$pid" ]]; then spl_dispatch_ok spawn "$id runs (pid $pid)"; return 0; fi
  [[ -d "${SPOOL_ROOT:-/var/spool-hub}/$id" ]] && reuse=1
  spl_dispatch_do spawn "spawn-window.sh claude $id $DISPATCH_REPO $brief dispatcher-$role (SPAWN_REUSE_ID=$reuse)" \
    env SPAWN_REUSE_ID=$reuse bash "$PROJ_PATH/src/bash/features/spawn-agents/scripts/spawn-window.sh" \
    claude "$id" "$DISPATCH_REPO" "$brief" "dispatcher-$role"
}

# 0 when <id> has a seat in workspace <t> on this box; a desk under a root
# this user cannot read (spl_dispatch_desk rc 3) is no seat here.
# Under the desk owner's root this user cannot enter, both as that owner.
spl_dispatch_seated() {
  local d
  if spl_dispatch_owner_hop; then
    sudo -n -u "$DISPATCH_DESK_OWNER" test -d "$DISPATCH_STATE_DIR/desk/$2/$DISPATCH_DESK_BOX/spool/$1"; return
  fi
  d="$(spl_dispatch_desk "$2" 2>/dev/null)" && [[ -d "$d/spool/$1" ]]
}

spl_dispatch_desks() {
  local id="$1" t key d hop=()
  spl_dispatch_owner_hop && hop=(sudo -n -u "$DISPATCH_DESK_OWNER")
  for t in $DISPATCH_TENANTS; do
    if spl_dispatch_seated "$id" "$t"; then spl_dispatch_ok desk "$id in $t"; continue; fi
    key=""
    if (( ${#hop[@]} == 0 )); then
      d="$(spl_dispatch_desk "$t")" || return 1
      [[ ! -e "$d/pinned" && -n "${DISPATCH_ROOT_KEY_DIR:-}" ]] && key="$DISPATCH_ROOT_KEY_DIR/$t.json"
    fi
    # ENV rides in the argv: a sudo hop drops the caller's environment (SPL-8485)
    spl_dispatch_do desk "${hop[*]:+${hop[*]} }do_spl_desk_up ENV=$ENV TENANT_ID=$t DESK_AGENT=$id DESK_BOX=$DISPATCH_DESK_BOX${key:+ ROOT_KEY_JSON=$key}" \
      "${hop[@]}" env ENV="$ENV" TENANT_ID="$t" DESK_AGENT="$id" DESK_BOX="$DISPATCH_DESK_BOX" ${key:+ROOT_KEY_JSON="$key"} DRY_RUN=0 \
      "$PROJ_PATH/run" -a do_spl_desk_up || return 1
  done
}

# Copy <id>'s newest row from the spool registry into the legacy registry.
spl_dispatch_legacy_row() {
  local id="$1" leg="${DISPATCH_LEGACY_REGISTRY:-}" row
  [[ -n "$leg" ]] || return 0
  row="$(grep -P "^\Q$id\E\t" "${SPOOL_ROOT:-/var/spool-hub}/registry.tsv" 2>/dev/null | tail -1)"
  if [[ -z "$row" ]]; then
    (( SPL_DISPATCH_DRY )) && { echo "PLAN legacy-registry copy $id's row after its spawn"; return 0; }
    do_log "WARN no $id row in the spool registry - nothing to copy"; return 0
  fi
  if grep -qxF "$row" "$leg" 2>/dev/null; then spl_dispatch_ok legacy-registry "$id"; return 0; fi
  spl_dispatch_do legacy-registry "append $id's row to $leg" bash -c 'printf "%s\n" "$2" >> "$1"' _ "$leg" "$row"
}
