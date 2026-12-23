#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: one path per root, a box.env key each (SPL-9202, spec 058 section
# 11.7). Fixture trees, homes, box.env and crontab only; nothing of this box.
#   1. SPL_CODE_ROOT: a checkout in a home derives the org, worktree and desk
#      paths of the box's one clone; no key keeps the derived ones; a relative
#      value or a dir that is no checkout is a FATAL, never a guess
#   2. SPL_WT_ROOT: wins over the cnf row, and the row's root and <main>-wt
#      stay in SPL_WT_ROOTS (their lanes live on); not for another repo; an
#      exported SPL_WT_ROOT does not answer for the box
#   3. spl_spool_bin: SPOOL_BIN, the key, the candidate, PATH, ~/.local/bin,
#      the bare name; a key that is not executable: a WARN and the next
#   4. the readers: spool_env_resolve, the dispatch note, the sweep note, the
#      spool refresh (an empty SPOOL_SHARED_BIN still means the own copy)
#   5. do_spl_box_paths_check: a unified box reads OK; each other path is one
#      OTHER line, a closed one UNREAD, rc 0 all the time, nothing written
#   6. the schema takes the four keys and refuses a relative path
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset SPL_ORG_DIR SPL_VAR_APP_DIR SPL_VAR_ORG_DIR SPL_WT_ROOT SPL_WT_ROOTS SPL_DESK_DIR SPL_CODE_ROOT SPOOL_SHARED_BIN SPOOL_BIN SPOOL_ROOT SPOOL_LIVE_ROOT
LIB="$PROJ_ROOT/lib/bash/funcs/spl-run-paths.func.sh"
RUN="$PROJ_ROOT/src/bash/run"
BE="$T/box.env"; : >"$BE"
is() { if [[ "$3" == "$2" ]]; then pass "$1"; else fail "$1: want '$2', got '$3'"; fi; }
has() { if [[ "$3" == *"$2"* ]]; then pass "$1"; else fail "$1: no '$2' in: $3"; fi; }
exe() { mkdir -p "$(dirname "$1")"; printf '#!/bin/sh\necho "%s"\n' "$1" >"$1"; chmod +x "$1"; }
clone() { mkdir -p "$1/acme-app-orc" "$1/csi-spl-cnf/csi-spl"; printf 'env:\n  box:\n' >"$1/csi-spl-cnf/csi-spl/all.env.yaml"
  git -C "$1" init -q; git -C "$1" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m a; }
M="$T/r/opt/acme/acme-app"; H="$T/home/u"; S="$H/.spool/src"
clone "$M"; clone "$S"
lib() { env SPOOL_BOX_ENV="$BE" SPL_VAR_ROOT="$T/r/var" HOME="$H" "$@" 2>"$T/err"; }
paths() { lib APP_PATH="$1" "${@:2}" bash -c 'source "$0"; spl_run_paths && echo "$SPL_ORG_DIR|$SPL_WT_ROOTS|$SPL_DESK_DIR"' "$LIB"; }

# 1. the code root
is "1. no key: a checkout in a home keeps its own paths" "$H/.spool|$S-wt|$S-desk-cron" "$(paths "$S")"
printf 'SPL_CODE_ROOT=%s/\n' "$M" >"$BE"
is "1. SPL_CODE_ROOT: the box's one clone names them" "$T/r/opt/acme|$M-wt|$M-desk-cron" "$(paths "$S")"
printf 'SPL_CODE_ROOT=opt/acme\n' >"$BE"
is "1. a relative SPL_CODE_ROOT: no paths" "" "$(paths "$S")"
has "1. and a FATAL" "FATAL box config SPL_CODE_ROOT must be an absolute path" "$(cat "$T/err")"
printf 'SPL_CODE_ROOT=%s/none\n' "$T" >"$BE"
is "1. SPL_CODE_ROOT with no checkout there: no paths" "" "$(paths "$S")"
has "1. and a FATAL" "FATAL box config SPL_CODE_ROOT is no git checkout" "$(cat "$T/err")"

# 2. the worktree root
tag="box-$(printf 'box-x' | sha256sum | cut -c1-8)"
printf 'env:\n  box:\n    lane_wt_root_by_box:\n      %s: %s/row-wt\n' "$tag" "$T" >"$M/csi-spl-cnf/csi-spl/all.env.yaml"
printf 'SPOOL_DESK_BOX=box-x\nSPOOL_BOX_TAG=box-x\n' >"$BE"
is "2. no key: the cnf row, then <main>-wt" "$T/r/opt/acme|$T/row-wt:$M-wt|$M-desk-cron" "$(paths "$M")"
printf 'SPL_WT_ROOT=%s/key-wt\n' "$T" >>"$BE"
is "2. SPL_WT_ROOT wins, the row's root and <main>-wt stay readable" "$T/r/opt/acme|$T/key-wt:$T/row-wt:$M-wt|$M-desk-cron" "$(paths "$M")"
mkdir -p "$T/other"
is "2. another repo, no cnf of ours: its own -wt" "$T/other-wt" "$(lib bash -c 'source "$0"; spl_wt_roots "$1"' "$LIB" "$T/other")"
is "2. an exported SPL_WT_ROOT does not answer for the box" "$T/key-wt" "$(lib SPL_WT_ROOT=/x bash -c 'source "$0"; spl_wt_root_cnf "$1"' "$LIB" "$M")"

# 3. the spool binary
KEYB="$T/r/var/acme/acme-app/spool/bin/spool"; CAND="$T/cand/spool"; PB="$T/path/spool"; HB="$H/.local/bin/spool"
exe "$KEYB"; exe "$CAND"; exe "$PB"; exe "$HB"
bin() { lib PATH="$P" "$@" /bin/bash -c 'source "$0"; spl_spool_bin "$1"' "$LIB" "$CAND"; }
P="$T/path:/usr/bin:/bin"
printf 'SPOOL_SHARED_BIN=%s\n' "$KEYB" >"$BE"
is "3. SPOOL_BIN of the environment wins" "/e/spool" "$(bin SPOOL_BIN=/e/spool)"
is "3. SPOOL_SHARED_BIN of box.env is next" "$KEYB" "$(bin)"
printf 'SPOOL_SHARED_BIN=%s/none\n' "$T" >"$BE"
is "3. a key that is not executable: the candidate" "$CAND" "$(bin)"
has "3. and a WARN" "WARN box config SPOOL_SHARED_BIN is not executable" "$(cat "$T/err")"
: >"$BE"; is "3. no key: the candidate, as before" "$CAND" "$(bin)"; mv "$CAND" "$CAND.x"
is "3. no candidate: the spool on PATH" "$PB" "$(bin)"; mv "$PB" "$PB.x"
hash -r; P="$T/path:$T/nothing"; ln -s "$(command -v dirname)" "$T/path/dirname"; ln -s "$(command -v cat)" "$T/path/cat"
is "3. none on PATH: ~/.local/bin/spool" "$HB" "$(bin)"
is "3. nothing anywhere: the bare name" "spool" "$(bin HOME="$T/nohome")"

# 4. the readers
printf 'SPOOL_SHARED_BIN=%s\n' "$KEYB" >"$BE"
SR="$T/spool-root"; mkdir -p "$SR"
is "4. spool_env_resolve takes the key" "$KEYB" "$(lib SPOOL_ROOT="$SR" bash -c 'source "$0"; spool_env_resolve >/dev/null 2>&1; echo "$SPOOL_BIN"' "$PROJ_ROOT/src/bash/features/spawn-agents/lib/spool-env.inc.sh")"
is "4. and SPOOL_BIN still wins there" "/e/spool" "$(lib SPOOL_BIN=/e/spool SPOOL_ROOT="$SR" bash -c 'source "$0"; spool_env_resolve >/dev/null 2>&1; echo "$SPOOL_BIN"' "$PROJ_ROOT/src/bash/features/spawn-agents/lib/spool-env.inc.sh")"
printf '#!/bin/sh\necho "$SPOOL_BIN" >"%s/sent"\n' "$T" >"$T/send.sh"
CB="$H/.local/share/$(basename "${PROJ_ROOT%-orc}")/cloud/dev/bin/spool"; exe "$CB"
mkdir -p "$T/t"; echo 'GAP x' >"$T/t/gaps"; echo body >"$T/body"
tick() { rm -f "$T/sent"; lib PROJ_PATH="$PROJ_ROOT" ENV=dev LEASE_ORCH=c-001 DISPATCH_TICK_SEND="$T/send.sh" bash -c 'do_log(){ :; }; source "$0"; _spl_dispatch_tick_note c-002 why "$1/gaps" "$1"' "$RUN/spl-dispatch-tick.func.sh" "$T/t" >/dev/null; cat "$T/sent" 2>/dev/null; }
sweep() { rm -f "$T/sent"; lib PROJ_PATH="$PROJ_ROOT" ENV=dev SWEEP_FROM=c-001 SWEEP_SEND="$T/send.sh" bash -c 'do_log(){ :; }; source "$0"; spl_sweep_send c-002 "$1"' "$RUN/spl-unanswered-sweep.func.sh" "$T/body" >/dev/null; cat "$T/sent" 2>/dev/null; }
is "4. the dispatch note is sent with the key's binary" "$KEYB" "$(tick)"
is "4. the sweep note too" "$KEYB" "$(sweep)"
: >"$BE"
is "4. no key: the dispatch note keeps the cloud copy" "$CB" "$(tick)"
is "4. no key: the sweep note keeps it too" "$CB" "$(sweep)"
printf 'SPOOL_SHARED_BIN=%s\n' "$KEYB" >"$BE"
printf '#!/bin/sh\nexit 0\n' >"$T/inst.sh"
out="$(lib USER="$(id -un)" APP_PATH="$M" PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$SR" SPOOL_REFRESH_TRUNK=HEAD SPOOL_REFRESH_USERS="$(id -un)" SPOOL_REFRESH_INSTALLER="$T/inst.sh" bash -c 'do_log(){ echo "$*"; }; source "$0"; do_spl_spool_refresh' "$RUN/spl-spool-refresh.func.sh")"
has "4. the spool refresh builds the key's copy" "REFRESH spool binary $KEYB ->" "$out"
out="$(lib SPOOL_SHARED_BIN= USER="$(id -un)" APP_PATH="$M" PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$SR" SPOOL_REFRESH_TRUNK=HEAD SPOOL_REFRESH_USERS="$(id -un)" SPOOL_REFRESH_INSTALLER="$T/inst.sh" bash -c 'do_log(){ echo "$*"; }; source "$0"; do_spl_spool_refresh' "$RUN/spl-spool-refresh.func.sh")"
has "4. an empty SPOOL_SHARED_BIN: this user's own copy" "REFRESH spool binary $H/.local/share/spool-agent/tools/bin/spool ->" "$out"

# 5. the check. The PROJ_PATH's own name gives <org> and <app>.
me="$(id -un)"; R="$T/r"
printf '#!/bin/sh\ncat "%s/cron"\n' "$T" >"$T/crontab"; chmod +x "$T/crontab"
check() { lib APP_PATH="$1" PROJ_PATH="$1/acme-app-orc" BOX_PATHS_ROOT="$R" BOX_PATHS_HOMES="${HOMES:-$me=$2}" BOX_PATHS_USERS="${USERS:-$me}" BOX_PATHS_CRONTAB="$T/crontab" \
  bash -c 'do_log(){ echo "$*"; }; source "$0"; source "$1"; do_spl_box_paths_check; echo "rc=$?"' "$LIB" "$RUN/spl-box-paths-check.func.sh"; }
printf 'env:\n  box:\n' >"$M/csi-spl-cnf/csi-spl/all.env.yaml"
C="$T/home/clean"; mkdir -p "$C/.local/bin"; ln -s "$KEYB" "$C/.local/bin/spool"
printf '# %s/acme-app-orc/src/old\n* * * * * %s/acme-app-orc/src/x.sh\n* * * * * cd %s-desk-cron && %s-desk-cron/acme-app-orc/src/y.sh\n' "$S" "$M" "$M" "$M" >"$T/cron"
out="$(check "$M" "$C")"
has "5. a unified box: OK" "box-paths: OK every path is the fleet's"$'\n'"rc=0" "$out"
[[ "$out" != *OTHER* ]] && pass "5. and no OTHER line (a commented cron line is not read)" || fail "5. unified: $out"
printf '* * * * * %s/acme-app-orc/src/x.sh\n' "$S" >"$T/cron"
printf 'SPL_WT_ROOT=%s/key-wt\nSPL_VAR_APP_DIR=%s/st\nSPOOL_SHARED_BIN=%s\n' "$T" "$T" "$HB" >"$BE"
exe "$H/.local/share/acme-app/cloud/dev/bin/spool"
before="$(find "$T/home" "$R" "$BE" -printf '%p %T@ %s\n' | sort | md5sum)"
out="$(check "$S" "$H")"
for w in "OTHER code $S (want $M)" "OTHER worktrees $T/key-wt (want $M-wt)" "OTHER state $T/st (want $R/var/acme/acme-app)" \
  "OTHER spool $HB (want $KEYB)" "OTHER checkout $S (want $M)" "OTHER spool-copy $HB (want $KEYB)" \
  "OTHER spool-copy $H/.local/share/acme-app/cloud/dev/bin/spool (want $KEYB)" "OTHER crontab of $me $S (want $M)"; do
  has "5. ${w%% (want*} is named" "$w" "$out"
done
has "5. the count, and rc 0: report only" "box-paths: OTHER 8, UNREAD 0 (report only, nothing changed)"$'\n'"rc=0" "$out"
is "5. nothing was written" "$before" "$(find "$T/home" "$R" "$BE" -printf '%p %T@ %s\n' | sort | md5sum)"
if [[ "$(id -u)" != 0 ]]; then
  chmod 000 "$H/.spool" "$H/.local"
  out="$(HOMES="$me=$H" USERS="$me ghost" check "$M" "$H")"
  chmod 755 "$H/.spool" "$H/.local"
  has "5. a closed dir is UNREAD, not OK" "UNREAD $H/.spool" "$out"
  has "5. so is a closed .local" "UNREAD $H/.local" "$out"
  has "5. so is a user with no home" "UNREAD home of ghost" "$out"
fi

mkdir -p "$T/live"; printf 'SPOOL_AGENT_USER=agent-x\nSPOOL_BOX_USER=box-x\n' >"$T/live/box.env"
is "5. the users read: this one (it owns the spool root) and box.env's, each once" "$me box-x agent-x" \
  "$(lib SPOOL_BOX_ENV="$T/live/box.env" SPOOL_LIVE_ROOT="$T/live" bash -c 'source "$0"; source "$1"; source "$2"; _bpc_users' "$LIB" "$PROJ_ROOT/lib/bash/funcs/spl-cloud-cnf.func.sh" "$RUN/spl-box-paths-check.func.sh")"

# 6. the schema
mkdir -p "$T/ov/boxes/x"
sch() { { printf 'SPOOL_BOX_TAG=x\nSPOOL_DESK_BOX=x\nSPOOL_AGENT_USER=u\nSPOOL_FLEET_ENV=dev\nSPOOL_FLEET_TENANT=t\n'; printf '%s\n' "$@"; } >"$T/ov/boxes/x/spool.env"
  SNIPPET='do_spl_box_config_apply' in_orc SPL_BOX_OVERLAY="$T/ov" BOX_CONFIG_CMD=check-all 2>&1; }
out="$(sch SPL_CODE_ROOT=/a SPL_WT_ROOT=/a-wt SPL_VAR_APP_DIR=/v SPOOL_SHARED_BIN=/v/spool/bin/spool)"
has "6. the schema takes the four keys" "OK 1 box file(s)" "$out"
has "6. and refuses a relative path" "the value of SPL_CODE_ROOT does not match" "$(sch SPL_CODE_ROOT=a)"
(( fails == 0 )) && { echo "ALL PASS"; exit 0; }
echo "$fails FAILED"; exit 1
