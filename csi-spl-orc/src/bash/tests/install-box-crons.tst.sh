#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_install_box_crons (specs/069 lane Y3) on a fixture crontab shaped
# like the box owner's (spec 069 section 2.2: C1..C4 inside the engine's managed
# blocks, two commented engine lines, other projects' and csi-spl's own lines).
#   1. the real manifest parses and plans C1..C4, the daily msg-unreadable
#      run (spec 117 incident report) and the nightly box state backup
#      (owner t1 d80ed72c) and the 10-min CI red note (spec 131 C2) and the
#      every-minute agent login self-heal and the 5-min topic status card
#      (SPL-2117) from this checkout
#   2. the dry run prints the diff and changes nothing
#   3. DRY_RUN=0: one tagged line per manifest row, no engine path left, every
#      other line kept byte for byte and in order; a second install is a no-op
#   4. a row whose script is not landed is refused; BOX_CRONS_ONLY installs the
#      rest and leaves the refused row's engine lines alone
#   5. remove drops the tagged lines only
#   6. a malformed manifest and an unknown BOX_CRONS_ONLY name are refused
#   7. SPL-4558: the rows marked `desk` are the rows whose job reaches a desk,
#      measured from the code (box-crons-desk-reach.py)
#   8. with a desk user (SPOOL_DESK_USER of box.env), the desk rows move from
#      the box user's crontab to the desk user's: the box user's no longer
#      carries issue-close-landed; idempotent; remove clears both; a refused
#      desk crontab leaves the box user's untouched; a failed list (other than
#      "no crontab for") writes neither; the running user as desk
#      user keeps one crontab; a bad `as` is refused
#   9. a desk row goes to the user that holds its desk's pin: the box desk
#      pinned under the running user keeps its rows there while the rsp row
#      moves (sat 2026-11-01 15:00Z); desk:any and a row with no pin stay
#      where they are; a re-run on that state is a no-op, in any row order
#  10. r64-01: the cron wrappers issue-key-rate, push-orphan-check,
#      reverse-tunnel and token-burn derive their state dir (spl_run_paths, no
#      literal box path): with no tree and no override each logs one FATAL
#      line and exits 2; from a tree the reverse-tunnel gate reads
#      <var>/<org>/<app>/reverse-tunnel (no conf there: rc 0, silent)
#  15. SPL-9201: a desk the cnf trusts in the Auth Replicator needs its two
#      rows with no role named by hand; check fails when one is missing
#  16. install adds no row BOX_CRONS_SKIP names; one already there is kept
#  17. SPL-9918: the 5-minute rows start spread over minutes 0..4, at most
#      SPREAD_MAX per minute; each still runs 12 times an hour
#  19. SPL-10288: what one install costs, counted in processes, never seconds
#  20. SPL-8471: a line paused by hand (#PAUSED-) is kept; its tag gets no active line
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
# an agent pane exports its own box's tag, and the environment beats a fixture's box.env
unset BOX_CRONS_SKIP SPOOL_BOX_TAG SPOOL_DESK_BOX
# cases 1..11 run on a box that holds every role of the manifest (SPL-7525; case 12 drops them)
export BOX_CRONS_ROLES=home,finance,tunnel,cpu-guard,orch-watch,offsite-scrub,fleet-seat
# source the one action under test, not all of src/bash/run: about 55 installs
# run here, and a fork of a bash that holds every action costs several times more
export IN_ORC_RUN="install-box-crons"
fails=0

E=/opt/box-user/ysg-box
CT="$T/crontab"
cat >"$CT" <<EOF
# m h  dom mon dow   command
#cs-replaced# * * * * * $E/src/bash/scripts/agent-save-sessions.sh >> /var/x/save.log 2>&1 # ysg-box:agent-save-sessions
#cs-replaced# @reboot $E/src/bash/scripts/agent-tmux-boot.sh >> /var/x/boot.log 2>&1 # ysg-box:agent-tmux-boot
# >>> box-crontab (edit that file, not these lines) >>>
0 8 * * * /opt/other/run-me.sh # other:job
# >>> claude-sessions >>>
* * * * * /bin/bash '$E/ysg-box-orc/src/bash/features/claude-sessions/scripts/claude-save-sessions.sh' >> '/var/x/save.log' 2>&1
@reboot /bin/bash '$E/ysg-box-orc/src/bash/features/claude-sessions/scripts/claude-sessions-boot.sh' >> '/var/x/boot.log' 2>&1
# <<< claude-sessions <<<
*/15 8-19 * * * $E/ysg-box-orc/src/bash/features/graft/scripts/graft-cron.sh # graft:index-refresh
0 20 * * * $E/ysg-box-orc/src/bash/features/graft/scripts/graft-cron.sh # graft:index-refresh-final
# <<< box-crontab <<<
* * * * * bash /x/a.sh # csi-spl:desk-reconcile
0 7 * * * echo '# csi-spl:box-cron:box-save-sessions' mid-line, not a tag
0 6 * * * bash $E/ysg-box-orc/src/bash/features/dotfiles/scripts/wifi-up.sh
EOF
cp "$CT" "$T/crontab.orig"
grep -vE 'claude-(save-sessions|sessions-boot)\.sh|agent-(save-sessions|tmux-boot)|graft-cron' "$CT" >"$T/crontab.kept"
printf '#!/bin/sh\nif [ "$1" = -l ]; then cat %q; else cp "$1" %q; fi\n' "$CT" "$CT" >"$T/fake-crontab"; chmod +x "$T/fake-crontab"

O="$T/orc"
mkdir -p "$O/cnf/box-crons" "$O/src/bash/features/box-sessions/scripts" "$O/src/bash/features/graft/scripts" "$O/src/bash/scripts"
cp "$PROJ_ROOT/cnf/box-crons/box-crons.manifest" "$O/cnf/box-crons/"
# every script the real manifest names exists in the fixture checkout
awk -F'|' '!/^[[:space:]]*(#|$)/ {gsub(/[[:space:]]/, "", $3); print $3}' "$O/cnf/box-crons/box-crons.manifest" |
  while read -r f; do mkdir -p "$O/$(dirname "$f")"; touch "$O/$f"; done
# the rows cases 1 to 3 expect, counted in the manifest, never in the installer's output
nrows="$(grep -cvE '^[[:space:]]*(#|$)' "$O/cnf/box-crons/box-crons.manifest")"
inst() { SNIPPET="PROJ_PATH=$O; do_install_box_crons" in_orc BOX_CRONS_CRONTAB="$T/fake-crontab" BOX_CRONS_STATE_DIR="$T/state" "$@" 2>&1; }

# case 1 runs with no BOX_CRONS_STATE_DIR: the root is derived from the
# tree (spl_run_paths, SPL-5898), not a literal box path
V="$(SNIPPET='spl_run_paths && printf %s "$SPL_VAR_APP_DIR"' in_orc 2>/dev/null)"
[ -n "$V" ] || fail "1. cannot derive SPL_VAR_APP_DIR for the real-manifest case"
out="$(SNIPPET='do_install_box_crons' in_orc BOX_CRONS_CRONTAB="$T/fake-crontab" BOX_CRONS_ALLOW_WORKTREE=1 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && [ "$(grep -c '^  +.* # csi-spl:box-cron:[a-z0-9-]*$' <<<"$out")" = "$nrows" ] \
  && grep -q "^  +2-59/5 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/claude-account-moves/claude-account-moves.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/claude-account-moves-cron.sh' >> '$V/claude-account-moves/cron.log' 2>&1 # csi-spl:box-cron:claude-account-moves$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/claude-account-moves-cron.sh" ] \
  && grep -q "^  +\* \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/agy-cred-sync/agy-cred-sync.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/agy-cred-sync-cron.sh' >> '$V/agy-cred-sync/cron.log' 2>&1 # csi-spl:box-cron:agy-cred-sync$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/agy-cred-sync-cron.sh" ] \
  && grep -q "^  +\* \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/grok-cred-sync/grok-cred-sync.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/grok-cred-sync-cron.sh' >> '$V/grok-cred-sync/cron.log' 2>&1 # csi-spl:box-cron:grok-cred-sync$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/grok-cred-sync-cron.sh" ] \
  && grep -q "^  +4-59/5 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/main-checkout-ff/main-checkout-ff.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/main-checkout-ff-cron.sh' >> '$V/main-checkout-ff/cron.log' 2>&1 # csi-spl:box-cron:main-checkout-ff$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/main-checkout-ff-cron.sh" ] \
  && grep -q "^  +\* \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/lane-rebase/lane-rebase.cron.lock /bin/bash '$PROJ_ROOT/src/bash/features/spawn-agents/scripts/lane-rebase-tick.sh' >> '$V/lane-rebase/cron.log' 2>&1 # csi-spl:box-cron:lane-rebase$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/lane-rebase-tick.sh" ] \
  && grep -q "^  +\* \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/scheduled-prompts/scheduled-prompts.cron.lock /bin/bash '$PROJ_ROOT/src/bash/features/spawn-agents/scripts/scheduled-prompts.sh' >> '$V/scheduled-prompts/cron.log' 2>&1 # csi-spl:box-cron:scheduled-prompts$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/scheduled-prompts.sh" ] \
  && grep -q "^  +\* \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/cpu-guard/cpu-guard.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/cpu-guard-cron.sh' >> '$V/cpu-guard/cron.log' 2>&1 # csi-spl:box-cron:cpu-guard$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/cpu-guard-cron.sh" ] \
  && grep -q "^  +@reboot i=0; until .* BOOT start csi-spl:box-cron:box-sessions-boot .*/bin/bash '$PROJ_ROOT/src/bash/features/box-sessions/scripts/sessions-boot.sh' >> '$V/box-sessions/boot.log' 2>&1 # csi-spl:box-cron:box-sessions-boot$" <<<"$out" \
  && grep -q "^  +@reboot i=0; until .* BOOT start csi-spl:box-cron:browser-profiles-boot .*/bin/bash '$PROJ_ROOT/src/bash/scripts/browser-profiles-boot-cron.sh' >> '$V/browser-profiles/boot.log' 2>&1 # csi-spl:box-cron:browser-profiles-boot$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/browser-profiles-boot-cron.sh" ] \
  && grep -q "^  +17 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-zone-gate.sh Europe/Helsinki '17 7 \* \* \*' $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/msg-unreadable/msg-unreadable.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/msg-unreadable-cron.sh' >> '$V/msg-unreadable/cron.log' 2>&1 # csi-spl:box-cron:msg-unreadable$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/msg-unreadable-cron.sh" ] \
  && grep -q "^  +41 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-zone-gate.sh Europe/Helsinki '41 2 \* \* \*' $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/box-state/box-state-backup.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/box-state-backup-cron.sh' >> '$V/box-state/backup.log' 2>&1 # csi-spl:box-cron:box-state-backup$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/box-state-backup-cron.sh" ] \
  && grep -q "^  +\*/10 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/ci-red-note/ci-red-note.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/ci-red-note-cron.sh' >> '$V/ci-red-note/cron.log' 2>&1 # csi-spl:box-cron:ci-red-note$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/ci-red-note-cron.sh" ] \
  && grep -q "^  +\* \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/agent-login-check/agent-login-check.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/agent-login-check-cron.sh' >> '$V/agent-login-check/cron.log' 2>&1 # csi-spl:box-cron:agent-login-check$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/agent-login-check-cron.sh" ] \
  && grep -q "^  +\* \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/lane-rotate/lane-rotate.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/lane-rotate-cron.sh' >> '$V/lane-rotate/cron.log' 2>&1 # csi-spl:box-cron:lane-rotate$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/lane-rotate-cron.sh" ] \
  && grep -q "^  +\* \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/uplink-probe/uplink-probe.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/uplink-probe-cron.sh' >> '$V/uplink-probe/cron.log' 2>&1 # csi-spl:box-cron:uplink-probe$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/uplink-probe-cron.sh" ] \
  && grep -q "^  +23 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/qas-ci-accept/qas-ci-accept.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/qas-ci-accept-cron.sh' >> '$V/qas-ci-accept/cron.log' 2>&1 # csi-spl:box-cron:qas-ci-accept$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/qas-ci-accept-cron.sh" ] \
  && grep -q "^  +7 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/owner-digest/owner-digest.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/owner-digest-cron.sh' >> '$V/owner-digest/cron.log' 2>&1 # csi-spl:box-cron:owner-digest$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/owner-digest-cron.sh" ] \
  && grep -q "^  +1-59/5 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/issue-close-landed/issue-close-landed.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/issue-close-landed-cron.sh' >> '$V/issue-close-landed/cron.log' 2>&1 # csi-spl:box-cron:issue-close-landed$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/issue-close-landed-cron.sh" ] \
  && grep -q "^  +53 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-zone-gate.sh Europe/Helsinki '53 6 \* \* 1' $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/issue-key-rate/issue-key-rate.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/issue-key-rate-cron.sh' >> '$V/issue-key-rate/cron.log' 2>&1 # csi-spl:box-cron:issue-key-rate$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/issue-key-rate-cron.sh" ] \
  && grep -q "^  +\* \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/gc/gc.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/gc-cron.sh' >> '$V/gc/cron.log' 2>&1 # csi-spl:box-cron:gc$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/gc-cron.sh" ] \
  && grep -q "^  +\* \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/reverse-tunnel/reverse-tunnel.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/reverse-tunnel-cron.sh' >> '$V/reverse-tunnel/cron.log' 2>&1 # csi-spl:box-cron:reverse-tunnel$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/reverse-tunnel-cron.sh" ] \
  && grep -q "^  +\* \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/token-burn/token-burn.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/token-burn-collect-cron.sh' >> '$V/token-burn/cron.log' 2>&1 # csi-spl:box-cron:token-burn$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/token-burn-collect-cron.sh" ] \
  && grep -q "^  +\* \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/file-streams/file-streams.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/file-stream-follow-cron.sh' >> '$V/file-streams/cron.log' 2>&1 # csi-spl:box-cron:file-streams$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/file-stream-follow-cron.sh" ] \
  && grep -q "^  +3-59/5 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/topic-status-card/topic-status-card.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/topic-status-card-cron.sh' >> '$V/topic-status-card/cron.log' 2>&1 # csi-spl:box-cron:topic-status-card$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/topic-status-card-cron.sh" ] \
  && grep -q "^  +37 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-zone-gate.sh Europe/Helsinki '37 16 \* \* \*' $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/fx-rates-fetch/fx-rates-fetch.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/fx-rates-fetch-cron.sh' >> '$V/fx-rates-fetch/cron.log' 2>&1 # csi-spl:box-cron:fx-rates-fetch$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/fx-rates-fetch-cron.sh" ] \
  && grep -q "^  +43 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-zone-gate.sh UTC '43 4 \* \* 3' $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/tax-sync/tax-sync.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/tax-sync-cron.sh' >> '$V/tax-sync/cron.log' 2>&1 # csi-spl:box-cron:tax-sync$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/tax-sync-cron.sh" ] \
  && grep -q "^  +\* \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/push-orphan-check/push-orphan-check.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/push-orphan-check-cron.sh' >> '$V/push-orphan-check/cron.log' 2>&1 # csi-spl:box-cron:push-orphan-check$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/push-orphan-check-cron.sh" ] \
  && grep -q "^  +7,37 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/restore-drill-red-note/restore-drill-red-note.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/restore-drill-red-note-cron.sh' >> '$V/restore-drill-red-note/cron.log' 2>&1 # csi-spl:box-cron:restore-drill-red-note$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/restore-drill-red-note-cron.sh" ] \
  && grep -q "^  +1-59/5 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/login2-sync/login2-sync.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/login2-sync-cron.sh' >> '$V/login2-sync/cron.log' 2>&1 # csi-spl:box-cron:login2-sync$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/login2-sync-cron.sh" ] \
  && grep -q "^  +4-59/5 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/weekly-limit-alert/weekly-limit-alert.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/weekly-limit-alert-cron.sh' >> '$V/weekly-limit-alert/cron.log' 2>&1 # csi-spl:box-cron:weekly-limit-alert$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/weekly-limit-alert-cron.sh" ] \
  && grep -q "^  +3-59/5 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/archived-seats-free/archived-seats-free.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/archived-seats-free-cron.sh' >> '$V/archived-seats-free/cron.log' 2>&1 # csi-spl:box-cron:archived-seats-free$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/archived-seats-free-cron.sh" ] \
  && grep -q "^  +\* \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/archived-seats-tick/archived-seats-tick.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/archived-seats-tick-cron.sh' >> '$V/archived-seats-tick/cron.log' 2>&1 # csi-spl:box-cron:archived-seats-tick$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/archived-seats-tick-cron.sh" ] \
  && grep -q "^  +\* \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/paused-seats-free/paused-seats-free.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/paused-seats-free-cron.sh' >> '$V/paused-seats-free/cron.log' 2>&1 # csi-spl:box-cron:paused-seats-free$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/paused-seats-free-cron.sh" ] \
  && grep -q "^  +\*/2 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/lane-self-check/lane-self-check.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/lane-self-check-cron.sh' >> '$V/lane-self-check/cron.log' 2>&1 # csi-spl:box-cron:lane-self-check$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/lane-self-check-cron.sh" ] \
  && grep -q "^  +17 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-zone-gate.sh Europe/Helsinki '17 4 1 \* \*' $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/vendor-terms-check/vendor-terms-check.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/vendor-terms-check-cron.sh' >> '$V/vendor-terms-check/cron.log' 2>&1 # csi-spl:box-cron:vendor-terms-check$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/vendor-terms-check-cron.sh" ] \
  && grep -q "^  +\*/15 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/zombie-topics/zombie-topics.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/zombie-topics-cron.sh' >> '$V/zombie-topics/cron.log' 2>&1 # csi-spl:box-cron:zombie-topics$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/zombie-topics-cron.sh" ] \
  && grep -q "^  +\*/15 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/reflection/reflection.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/reflection-cron.sh' >> '$V/reflection/cron.log' 2>&1 # csi-spl:box-cron:reflection$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/reflection-cron.sh" ] \
  && grep -q "^  +11,41 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/issue-next-part/issue-next-part.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/issue-next-part-cron.sh' >> '$V/issue-next-part/cron.log' 2>&1 # csi-spl:box-cron:issue-next-part$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/issue-next-part-cron.sh" ] \
  && grep -q "^  +\* \* \* \* \* .*/bin/bash '$PROJ_ROOT/src/bash/scripts/accepted-close-cron.sh' >> '$V/accepted-close/cron.log' 2>&1 # csi-spl:box-cron:accepted-close$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/accepted-close-cron.sh" ] \
  && grep -q "^  +\* \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/agent-steps-log/agent-steps-log.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/agent-steps-log-cron.sh' >> '$V/agent-steps-log/cron.log' 2>&1 # csi-spl:box-cron:agent-steps-log$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/agent-steps-log-cron.sh" ] \
  && grep -q "^  +43 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/evlog-read/evlog-read.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/evlog-read-cron.sh' >> '$V/evlog-read/cron.log' 2>&1 # csi-spl:box-cron:evlog-read$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/evlog-read-cron.sh" ] \
  && grep -q "^  +11,41 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/wui-wait/wui-wait.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/wui-wait-cron.sh' >> '$V/wui-wait/cron.log' 2>&1 # csi-spl:box-cron:wui-wait$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/wui-wait-cron.sh" ] \
  && grep -q "^  +\* \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/box-link-watch/box-link-watch.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/box-link-watch-cron.sh' >> '$V/box-link-watch/cron.log' 2>&1 # csi-spl:box-cron:box-link-watch$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/box-link-watch-cron.sh" ] \
  && grep -q "^  +0,30 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/outlook-import/outlook-import.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/outlook-import-cron.sh' >> '$V/outlook-import/cron.log' 2>&1 # csi-spl:box-cron:outlook-import$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/outlook-import-cron.sh" ] \
  && grep -q "^  +1-59/5 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/topic-prio-sync/topic-prio-sync.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/topic-prio-sync-cron.sh' >> '$V/topic-prio-sync/cron.log' 2>&1 # csi-spl:box-cron:topic-prio-sync$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/topic-prio-sync-cron.sh" ] \
  && grep -q "^  +4-59/5 \* \* \* \* $PROJ_ROOT/src/bash/scripts/cron-no-stack.sh $V/review-verify/review-verify.cron.lock /bin/bash '$PROJ_ROOT/src/bash/scripts/review-verify-cron.sh' >> '$V/review-verify/cron.log' 2>&1 # csi-spl:box-cron:review-verify$" <<<"$out" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/review-verify-cron.sh" ] \
  && pass "1. the real manifest plans C1..C4, the daily msg-unreadable run, the nightly box state backup, the CI red note, the login self-heal, the every-agent rotation, the uplink probe, the hourly qas CI accept, the hourly owner digest, the hourly landed-fix close, the weekly issue key rate, the GC agent start, the reverse tunnel, the token burn collector, the 5-min topic status card, the daily exchange rates fetch and the weekly tax index sync (spec 143 S5, SPL-6899) and the every-minute push orphan check, the half-hourly restore drill red note and the 5-min second login sync and the every-minute box file follower (spec 160 B1) and the 5-min weekly limit alert (SPL-3849) and the 5-min archived-discussion seat free (SPL-3983) and the every-minute paused-discussion seat free (spec 179 B5) and the 2-min lane self-check (spec 179 11, SPL-7331) and the 15-min night zombie-topic sweep (spec 166 B6) and the 15-min night reflection (spec 166 B8) and the half-hourly next-part check (SPL-9829) and the every-minute agent steps log (SPL-4693) and the every-minute box link 7-min watcher (SPL-4816) and the half-hourly Outlook sync tick (SPL-5784) and the 5-min discussion priority sync (SPL-4813) and the hourly event-log reader (spec 162 T7, SPL-5882) and the hourly prompts-sys export tick (SPL-7088) and the daily box OS check (SPL-7330) and the every-minute CPU guard (SPL-7426) and the daily agent model audit (SPL-7759) and the 5-min review-line verifier (spec 206 R05, SPL-7812) and the every-minute agy login push (SPL-7877) and the every-minute grok login push (SPL-8611) and the two 5-min Auth Replicator rows (SPL-7854) and the 5-min Claude account moves (SPL-8389) and the 5-min main checkout fast-forward (SPL-8010) and the every-minute lane rebase tick (SPL-8237) and the every-minute scheduled prompts (SPL-9915) and the Monday cost check poke (SPL-8833) and the 5-min issue limit of a discussion (SPL-9726) from this checkout (the reliability round rows: reliability-checks-cron.tst.sh)" || fail "1. real manifest (rc $rc: $out)"

# the one line more than the manifest's rows is the diff's own header, `+++ after`
out="$(inst)"; rc=$?
[ "$rc" -eq 0 ] && [ "$(grep -c '^  +' <<<"$out")" = "$((nrows + 1))" ] && [ "$(grep -c "^  -.*$E" <<<"$out")" = 6 ] \
  && pass "2. the dry run prints the diff: one tagged line per manifest row, -6 engine lines" || fail "2. dry-run diff (rc $rc: $out)"
cmp -s "$CT" "$T/crontab.orig" && pass "2. ...and changes nothing" || fail "2. the dry run wrote the crontab"

out="$(inst DRY_RUN=0)"; rc=$?
[ "$rc" -eq 0 ] && [ "$(grep -c ' # csi-spl:box-cron:[a-z0-9-]*$' "$CT")" = "$nrows" ] && pass "3. DRY_RUN=0 adds one tagged line per manifest row" || fail "3. tagged ($out; $(cat "$CT"))"
[ "$(grep -v ' # csi-spl:box-cron:[a-z0-9-]*$' "$CT" | grep -c "$E/" )" = 1 ] && grep -q 'dotfiles/scripts/wifi-up.sh' "$CT" \
  && pass "3. ...no engine job left but the unlisted one" || fail "3. engine lines left: $(grep "$E/" "$CT")"
cmp -s <(grep -v ' # csi-spl:box-cron:[a-z0-9-]*$' "$CT") "$T/crontab.kept" && pass "3. ...every other line kept, in order" || fail "3. other lines changed"
grep -q "^\*/15 \* \* \* \* $O/src/bash/scripts/cron-zone-gate.sh Europe/Helsinki '\*/15 8-19 \* \* \*' $O/src/bash/scripts/cron-no-stack.sh $T/state/graft/graft-index-refresh.cron.lock /bin/bash '$O/src/bash/features/graft/scripts/graft-cron.sh' >> '$T/state/graft/cron.log' 2>&1 # csi-spl:box-cron:graft-index-refresh$" "$CT" \
  && [ -d "$T/state/box-sessions" ] && pass "3. ...run from csi-spl, logs under the state dir" || fail "3. line shape ($(cat "$CT"))"
out="$(inst DRY_RUN=0)"
grep -q 'OK cron: nothing to change' <<<"$out" && pass "3. a second install is a no-op" || fail "3. second install ($out)"

cp "$T/crontab.orig" "$CT"; rm "$O/src/bash/features/graft/scripts/graft-cron.sh"
out="$(inst DRY_RUN=0)"; rc=$?
[ "$rc" -ne 0 ] && grep -q 'graft-index-refresh graft-index-final is not in' <<<"$out" && cmp -s "$CT" "$T/crontab.orig" \
  && pass "4. a row whose script is not landed is refused, nothing changed" || fail "4. missing script (rc $rc: $out)"
out="$(inst DRY_RUN=0 BOX_CRONS_ONLY=box-save-sessions,box-sessions-boot)"; rc=$?
[ "$rc" -eq 0 ] && [ "$(grep -c ' # csi-spl:box-cron:' "$CT")" = 2 ] && [ "$(grep -c 'graft-cron.sh # graft:' "$CT")" = 2 ] \
  && pass "4. BOX_CRONS_ONLY installs the rest, the graft engine lines stay" || fail "4. only ($out; $(cat "$CT"))"

out="$(inst DRY_RUN=0 BOX_CRONS_ACTION=remove)"; rc=$?
[ "$rc" -eq 0 ] && cmp -s "$CT" <(grep -vE 'claude-(save-sessions|sessions-boot)\.sh|agent-(save-sessions|tmux-boot)' "$T/crontab.orig") \
  && pass "5. remove drops the tagged lines only" || fail "5. remove ($out; $(cat "$CT"))"

cp "$T/crontab.orig" "$CT"
printf 'bad | * * * | x.sh | x.log |\n' >"$T/bad.manifest"
out="$(inst DRY_RUN=0 BOX_CRONS_MANIFEST="$T/bad.manifest")"; rc=$?
[ "$rc" -ne 0 ] && grep -q 'schedule must be 5 cron fields' <<<"$out" && pass "6. a malformed manifest is refused" || fail "6. bad manifest (rc $rc: $out)"
out="$(inst BOX_CRONS_ONLY=nope)"; rc=$?
[ "$rc" -ne 0 ] && grep -q "names 'nope'" <<<"$out" && cmp -s "$CT" "$T/crontab.orig" \
  && pass "6. an unknown BOX_CRONS_ONLY name is refused" || fail "6. bad only (rc $rc: $out)"

# --- 7. the desk marks are measured from the code (SPL-4558) ------------------
MAN="$PROJ_ROOT/cnf/box-crons/box-crons.manifest"
marked="$(awk -F'|' '!/^[[:space:]]*(#|$)/ { n=$1; a=$6; gsub(/[[:space:]]/, "", n); gsub(/[[:space:]]/, "", a); if (a ~ /^desk(:rsp|:any)?$/) print n }' "$MAN" | sort)"
reach="$(python3 "$TEST_DIR/box-crons-desk-reach.py" "$PROJ_ROOT" "$MAN")"; rc=$?
measured="$(cut -d' ' -f1 <<<"$reach" | sort)"
[ "$rc" -eq 0 ] && [ -n "$measured" ] && [ "$marked" = "$measured" ] && grep -qx issue-close-landed <<<"$marked" \
  && pass "7. the $(wc -l <<<"$marked") rows marked desk are the rows whose job reaches a desk" \
  || fail "7. desk marks != code (rc $rc); marked only: $(comm -23 <(echo "$marked") <(echo "$measured") | tr '\n' ' ')measured only: $(comm -13 <(echo "$marked") <(echo "$measured") | tr '\n' ' ')($reach)"
# SPL-6913: the cron also runs do_spl_issue_lane_orphans, whose path to the desk is shorter.
grep -qE '^issue-close-landed do_spl_issue_(close_landed|lane_orphans) > .* > spl_desk_dir$' <<<"$reach" \
  && pass "7. ...each with the call path that reaches it" || fail "7. no call path for issue-close-landed ($reach)"

# --- 8. the desk rows run as the desk user (SPL-4558) ----------------------------
me="$(id -un)"; DU=""
for u in nobody daemon root; do [ "$u" != "$me" ] && getent passwd "$u" >/dev/null && { DU="$u"; break; }; done
touch "$O/src/bash/features/graft/scripts/graft-cron.sh"   # case 4 removed it
DCT="$T/desk-crontab"; : >"$DCT"
printf '#!/bin/sh\nif [ "$1" = -l ]; then cat %q; else cp "$1" %q; fi\n' "$DCT" "$DCT" >"$T/fake-desk-crontab"; chmod +x "$T/fake-desk-crontab"
printf 'SPOOL_DESK_USER=%s\nSPOOL_FLEET_TENANT=t1\nSPOOL_FLEET_ENV=prd\nSPOOL_DESK_BOX=boxa\nSPOOL_RSP_BOX=boxa-rsp\n' "$DU" >"$T/box.env"
# the pins: under the desk user, every desk row's desk; a fake sudo runs the lookup as us
mkdir -p "$T/roots/du/desk/t1/boxa" "$T/roots/du/desk/t1/boxa-rsp" "$T/roots/me"
touch "$T/roots/du/desk/t1/boxa/pinned" "$T/roots/du/desk/t1/boxa-rsp/pinned"
printf '#!/bin/sh\nshift 2; exec "$@"\n' >"$T/fake-sudo"; chmod +x "$T/fake-sudo"
export BOX_CRONS_SUDO="$T/fake-sudo" BOX_CRONS_DESK_ROOTS="$me=$T/roots/me $DU=$T/roots/du"
ndesk="$(awk -F'|' '!/^[[:space:]]*(#|$)/ { a=$6; gsub(/[[:space:]]/, "", a); if (a ~ /^desk(:rsp)?$/) n++ } END { print n+0 }' "$O/cnf/box-crons/box-crons.manifest")"; nall="$(grep -cvE '^[[:space:]]*(#|$)' "$O/cnf/box-crons/box-crons.manifest")"
cp "$T/crontab.orig" "$CT"; inst DRY_RUN=0 >/dev/null   # today: every row in the box user's crontab
grep -q ' # csi-spl:box-cron:issue-close-landed$' "$CT" && pass "8. before: the box user's crontab carries issue-close-landed" || fail "8. setup ($(cat "$CT"))"
dinst() { inst SPOOL_BOX_ENV="$T/box.env" BOX_CRONS_DESK_CRONTAB="$T/fake-desk-crontab" "$@"; }
out="$(dinst)"; rc=$?
[ "$rc" -eq 0 ] && grep -q "^PLAN cron ($DU): " <<<"$out" && grep -q "^PLAN cron ($me): " <<<"$out" && [ ! -s "$DCT" ] \
  && pass "8. the dry run plans both crontabs and writes neither" || fail "8. dry run (rc $rc: $out)"
out="$(dinst DRY_RUN=0)"; rc=$?
[ "$rc" -eq 0 ] && [ -n "$DU" ] && ! grep -q 'csi-spl:box-cron:issue-close-landed$' "$CT" \
  && grep -q "^1-59/5 \* \* \* \* .*issue-close-landed-cron.sh' >> '$T/state/issue-close-landed/cron.log' 2>&1 # csi-spl:box-cron:issue-close-landed$" "$DCT" \
  && pass "8. DRY_RUN=0: issue-close-landed left the box user's crontab for the desk user's ($DU)" || fail "8. move (rc $rc: $out; box: $(grep -c box-cron "$CT"); desk: $(cat "$DCT"))"
[ "$(grep -c ' # csi-spl:box-cron:' "$DCT")" = "$ndesk" ] && [ "$(grep -c ' # csi-spl:box-cron:' "$CT")" = $((nall - ndesk)) ] \
  && [ "$(grep -vc ' # csi-spl:box-cron:' "$DCT")" = 0 ] && grep -q "installed ($nall row(s), $ndesk as $DU)" <<<"$out" \
  && pass "8. ...the $ndesk desk rows in the desk user's, the other $((nall - ndesk)) in the box user's" || fail "8. split ($out)"
cmp -s <(grep -v ' # csi-spl:box-cron:' "$CT") "$T/crontab.kept" && pass "8. ...every other line kept" || fail "8. other lines changed"
out="$(dinst DRY_RUN=0)"
[ "$(grep -c 'nothing to change' <<<"$out")" = 2 ] && pass "8. a second install is a no-op on both" || fail "8. second ($out)"
out="$(dinst DRY_RUN=0 BOX_CRONS_ONLY=issue-close-landed)"
grep -q "^OK cron ($me): nothing to change" <<<"$out" && [ "$(grep -c ' # csi-spl:box-cron:' "$DCT")" = "$ndesk" ] \
  && grep -q ' # csi-spl:box-cron:issue-close-landed$' "$DCT" && ! grep -q 'csi-spl:box-cron:issue-close-landed$' "$CT" \
  && pass "8. BOX_CRONS_ONLY of a desk row reinstalls it in the desk user's crontab only" || fail "8. only ($out)"
cp "$T/crontab.orig" "$CT"; inst DRY_RUN=0 >/dev/null; : >"$DCT"; cp "$CT" "$T/ct.all"
printf '#!/bin/sh\n[ "$1" = -l ] && exit 0; exit 1\n' >"$T/no-crontab"; chmod +x "$T/no-crontab"
out="$(inst SPOOL_BOX_ENV="$T/box.env" BOX_CRONS_DESK_CRONTAB="$T/no-crontab" DRY_RUN=0)"; rc=$?
[ "$rc" -ne 0 ] && grep -q "FATAL crontab ($DU) refused the new file" <<<"$out" && cmp -s "$CT" "$T/ct.all" \
  && pass "8. a refused desk crontab leaves the box user's untouched" || fail "8. refused (rc $rc: $out)"
echo '7 7 * * * keep-me' >"$DCT"
printf '#!/bin/sh\nif [ "$1" = -l ]; then echo "crontab: permission denied" >&2; exit 1; fi\ncp "$1" %q\n' "$DCT" >"$T/no-list-crontab"; chmod +x "$T/no-list-crontab"
out="$(inst SPOOL_BOX_ENV="$T/box.env" BOX_CRONS_DESK_CRONTAB="$T/no-list-crontab" DRY_RUN=0)"; rc=$?
[ "$rc" -ne 0 ] && grep -q "FATAL crontab ($DU) refused to list (crontab: permission denied)" <<<"$out" \
  && [ "$(cat "$DCT")" = '7 7 * * * keep-me' ] && cmp -s "$CT" "$T/ct.all" \
  && pass "8. a failed list of the desk crontab writes neither crontab (no write from an empty before)" || fail "8. no list (rc $rc: $out; desk: $(cat "$DCT"))"
printf '#!/bin/sh\nif [ "$1" = -l ]; then [ -s %q ] && cat %q && exit 0; echo "no crontab for x" >&2; exit 1; fi\ncp "$1" %q\n' "$DCT" "$DCT" "$DCT" >"$T/empty-crontab"; chmod +x "$T/empty-crontab"
: >"$DCT"; out="$(inst SPOOL_BOX_ENV="$T/box.env" BOX_CRONS_DESK_CRONTAB="$T/empty-crontab" DRY_RUN=0)"; rc=$?
[ "$rc" -eq 0 ] && [ "$(grep -c ' # csi-spl:box-cron:' "$DCT")" = "$ndesk" ] \
  && pass "8. an empty desk crontab (no crontab for) installs the desk rows" || fail "8. empty (rc $rc: $out)"
dinst DRY_RUN=0 >/dev/null
out="$(dinst DRY_RUN=0 BOX_CRONS_ACTION=remove)"; rc=$?
[ "$rc" -eq 0 ] && ! grep -q ' # csi-spl:box-cron:' "$CT" "$DCT" && pass "8. remove clears both crontabs" || fail "8. remove ($out)"
printf 'SPOOL_DESK_USER=%s\n' "$me" >"$T/box-me.env"
out="$(inst SPOOL_BOX_ENV="$T/box-me.env" BOX_CRONS_DESK_CRONTAB="$T/no-crontab" DRY_RUN=0)"; rc=$?
[ "$rc" -eq 0 ] && grep -q ' # csi-spl:box-cron:issue-close-landed$' "$CT" && [ "$(grep -c ' # csi-spl:box-cron:' "$CT")" = "$nall" ] \
  && pass "8. the running user as desk user: one crontab, every row" || fail "8. self (rc $rc: $out)"
out="$(inst BOX_CRONS_DESK_USER=no-such-user-4558 DRY_RUN=0)"; rc=$?
[ "$rc" -ne 0 ] && grep -q "desk user 'no-such-user-4558' has no passwd entry" <<<"$out" && pass "8. an unknown desk user is refused" || fail "8. unknown (rc $rc: $out)"
printf 'x | * * * * * | x.sh | x.log | | root\n' >"$T/bad-as.manifest"
out="$(inst BOX_CRONS_MANIFEST="$T/bad-as.manifest")"; rc=$?
[ "$rc" -ne 0 ] && grep -q "as must be empty, desk, desk:rsp or desk:any, got 'root'" <<<"$out" && pass "8. a bad as is refused" || fail "8. bad as (rc $rc: $out)"

# --- 9. a desk row follows its desk's pin, not the desk user alone ------------
# sat on 2026-11-01: t1/sat pinned under the box user, t1/sat-rsp under the
# desk user; 14:55Z a BOX_CRONS_DESK_USER install moved the t1/sat rows too and
# weekly-limit-alert, archived-seats-free, topic-status-card went rc=1
rm -f "$T/roots/du/desk/t1/boxa/pinned"; mkdir -p "$T/roots/me/desk/t1/boxa"; touch "$T/roots/me/desk/t1/boxa/pinned"
cp "$T/crontab.orig" "$CT"; inst DRY_RUN=0 >/dev/null; : >"$DCT"
out="$(dinst DRY_RUN=0 BOX_CRONS_DESK_USER="$DU")"; rc=$?
[ "$rc" -eq 0 ] && grep -q ' # csi-spl:box-cron:weekly-limit-alert$' "$CT" && ! grep -q 'csi-spl:box-cron:weekly-limit-alert$' "$DCT" \
  && grep -q ' # csi-spl:box-cron:issue-close-landed$' "$DCT" && ! grep -q 'csi-spl:box-cron:issue-close-landed$' "$CT" \
  && [ "$(grep -c ' # csi-spl:box-cron:' "$DCT")" = 1 ] \
  && pass "9. the box desk pinned under the running user: its rows stay there; the rsp row moves to the desk user's" || fail "9. pin (rc $rc: $out; desk: $(cat "$DCT"))"
grep -q ' # csi-spl:box-cron:file-streams$' "$CT" && grep -q "WARN file-streams (desk:any): reaches no one desk: kept in $me's crontab" <<<"$out" \
  && pass "9. a desk:any row stays where it is, with a WARN" || fail "9. any ($out)"
out="$(dinst BOX_CRONS_DESK_USER="$DU")"
[ "$(grep -c 'nothing to change' <<<"$out")" = 2 ] && pass "9. a re-run on that state plans nothing" || fail "9. re-run ($out)"
# sat after the 15:02Z revert: the rows put back from a backup, out of manifest order
{ grep -v ' # csi-spl:box-cron:' "$CT"; grep ' # csi-spl:box-cron:' "$CT" | tac; } >"$T/ct.tmp"; cp "$T/ct.tmp" "$CT"
out="$(dinst BOX_CRONS_DESK_USER="$DU")"
[ "$(grep -c 'nothing to change' <<<"$out")" = 2 ] && pass "9. ...and on the same rows in another order: an unchanged line keeps its place" || fail "9. order ($out)"
# today's sat after the 15:02Z revert: token-burn (box desk) and file-streams in the desk user's
grep -E ' # csi-spl:box-cron:(token-burn|file-streams)$' "$CT" >>"$DCT"; grep -vE ' # csi-spl:box-cron:(token-burn|file-streams)$' "$CT" >"$T/ct.tmp"; cp "$T/ct.tmp" "$CT"
out="$(dinst DRY_RUN=0 BOX_CRONS_DESK_USER="$DU")"; rc=$?
[ "$rc" -eq 0 ] && grep -q ' # csi-spl:box-cron:token-burn$' "$CT" && ! grep -q 'csi-spl:box-cron:token-burn$' "$DCT" \
  && grep -q ' # csi-spl:box-cron:file-streams$' "$DCT" && ! grep -q 'csi-spl:box-cron:file-streams$' "$CT" \
  && pass "9. a box-desk row in the desk user's crontab goes back to the pin's user; desk:any stays in the desk user's" || fail "9. back (rc $rc: $out)"
rm -f "$T/roots/me/desk/t1/boxa/pinned" "$T/roots/du/desk/t1/boxa-rsp/pinned"
out="$(dinst DRY_RUN=0 BOX_CRONS_DESK_USER="$DU")"; rc=$?
[ "$rc" -eq 0 ] && grep -q ' # csi-spl:box-cron:issue-close-landed$' "$DCT" && grep -q ' # csi-spl:box-cron:weekly-limit-alert$' "$CT" \
  && grep -q "WARN weekly-limit-alert (desk): no pin of prd/t1/boxa under $me or $DU: kept in $me's crontab" <<<"$out" \
  && [ "$(grep -c 'nothing to change' <<<"$out")" = 2 ] \
  && pass "9. no pin under either user: every desk row stays where it is" || fail "9. no pin (rc $rc: $out)"
unset BOX_CRONS_SUDO BOX_CRONS_DESK_ROOTS

# 10. the cron wrappers' state dir is derived; no tree -> one FATAL line, rc 2
cron_env() { env -u APP_PATH -u PROJ_PATH -u SPL_VAR_APP_DIR -u KEY_RATE_HISTORY -u BOX_CRONS_STATE_DIR \
  -u PUSH_ORPHAN_STATE_DIR -u REVERSE_TUNNEL_STATE_DIR -u TOKEN_BURN_STATE_DIR KEY_RATE_ALLOW_WORKTREE=1 \
  PUSH_ORPHAN_ALLOW_WORKTREE=1 REVERSE_TUNNEL_ALLOW_WORKTREE=1 TOKEN_BURN_ALLOW_WORKTREE=1 "$@"; }
for row in issue-key-rate:BOX_CRONS_STATE_DIR push-orphan-check:PUSH_ORPHAN_STATE_DIR \
  reverse-tunnel:REVERSE_TUNNEL_STATE_DIR token-burn-collect:TOKEN_BURN_STATE_DIR; do
  out="$(cron_env SPL_RUN_PATHS_TOP= bash "$PROJ_ROOT/src/bash/scripts/${row%%:*}-cron.sh" 2>&1)"; rc=$?
  [ "$rc" -eq 2 ] && [ "$(wc -l <<<"$out")" = 1 ] && grep -qE "FATAL cannot derive .*: set ${row#*:}$" <<<"$out" \
    && pass "10. ${row%%:*}-cron.sh with no tree and no override: one FATAL line, rc 2" || fail "10. ${row%%:*} no tree (rc $rc: $out)"
done
mkdir -p "$T/b/o/a"
out="$(cron_env SPL_RUN_PATHS_TOP="$T/b/o/a" bash -x "$PROJ_ROOT/src/bash/scripts/reverse-tunnel-cron.sh" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && grep -qF "ls '$T/var/o/a/reverse-tunnel/*.conf'" <<<"$out" && ! grep -q FATAL <<<"$out" \
  && pass "10. reverse-tunnel-cron.sh from a tree reads <var>/<org>/<app>/reverse-tunnel" || fail "10. reverse-tunnel derive (rc $rc: $out)"


# 11. SPL-7068: BOX_CRONS_ACTION=check fails (rc 1) when any manifest row is
# missing from the running user's + desk user's crontabs, and passes (rc 0)
# when every selected row has an active crontab line.
cp "$T/crontab.orig" "$CT"; inst DRY_RUN=0 >/dev/null
out="$(inst BOX_CRONS_ACTION=check)"; rc=$?
[ "$rc" -eq 0 ] && grep -q 'OK box-crons check: all .* required manifest row(s) installed$' <<<"$out" \
  && ! grep -q 'skipped by BOX_CRONS_SKIP' <<<"$out" \
  && pass "11a. BOX_CRONS_ACTION=check passes (rc 0) when every manifest row is installed (no 0-skipped noise)" || fail "11a. check ok (rc $rc: $out)"
grep -v ' # csi-spl:box-cron:paused-seats-free$' "$CT" >"$T/ct11.tmp"; cp "$T/ct11.tmp" "$CT"
out="$(inst BOX_CRONS_ACTION=check)"; rc=$?
[ "$rc" -eq 1 ] && grep -q '^MISSING box-cron:paused-seats-free$' <<<"$out" && grep -q 'FAIL box-crons check: 1 manifest row(s) missing' <<<"$out"   && pass "11b. BOX_CRONS_ACTION=check fails (rc 1) and names paused-seats-free when missing" || fail "11b. check missing (rc $rc: $out)"
# 11c. split across box + desk crontabs passes
echo "* * * * * /bin/bash '/x/paused-seats-free-cron.sh' >> '/x/cron.log' 2>&1 # csi-spl:box-cron:paused-seats-free" >"$DCT"
out="$(inst BOX_CRONS_ACTION=check SPOOL_BOX_ENV="$T/box.env" BOX_CRONS_DESK_CRONTAB="$T/fake-desk-crontab")"; rc=$?
[ "$rc" -eq 0 ] && pass "11c. BOX_CRONS_ACTION=check reads both box and desk crontabs" || fail "11c. check split (rc $rc: $out)"
# 11d. BOX_CRONS_SKIP (from box.env, both plain and export forms) skips opted-out rows, still fails on non-skipped missing rows
printf 'BOX_CRONS_SKIP="paused-seats-free"\n' >"$T/box11.env"
out="$(inst BOX_CRONS_ACTION=check SPOOL_BOX_ENV="$T/box11.env")"; rc=$?
[ "$rc" -eq 0 ] && grep -q '^SKIP box-cron:paused-seats-free (BOX_CRONS_SKIP)$' <<<"$out" \
  && grep -q '(1 skipped by BOX_CRONS_SKIP)$' <<<"$out" \
  && pass "11d. BOX_CRONS_ACTION=check honors plain BOX_CRONS_SKIP from box.env (rc 0)" || fail "11d. skip plain (rc $rc: $out)"
printf 'export BOX_CRONS_SKIP="paused-seats-free" # box-local opt-out\n' >"$T/box11-export.env"
out="$(inst BOX_CRONS_ACTION=check SPOOL_BOX_ENV="$T/box11-export.env")"; rc=$?
[ "$rc" -eq 0 ] && grep -q '^SKIP box-cron:paused-seats-free (BOX_CRONS_SKIP)$' <<<"$out" \
  && grep -q '(1 skipped by BOX_CRONS_SKIP)$' <<<"$out" \
  && pass "11d2. BOX_CRONS_ACTION=check honors export BOX_CRONS_SKIP from box.env (rc 0)" || fail "11d2. skip export (rc $rc: $out)"
printf 'BOX_CRONS_SKIP=tax-sync\n' >"$T/box11b.env"
out="$(inst BOX_CRONS_ACTION=check SPOOL_BOX_ENV="$T/box11b.env")"; rc=$?
[ "$rc" -eq 1 ] && grep -q '^MISSING box-cron:paused-seats-free$' <<<"$out" \
  && pass "11e. RED CONTROL: BOX_CRONS_SKIP for another row still flags paused-seats-free (rc 1)" || fail "11e. red skip (rc $rc: $out)"
out="$(inst BOX_CRONS_ACTION=check SPOOL_BOX_ENV="$T/box11.env" BOX_CRONS_SKIP=)"; rc=$?
[ "$rc" -eq 1 ] && grep -q '^MISSING box-cron:paused-seats-free$' <<<"$out" \
  && pass "11f. explicit empty BOX_CRONS_SKIP overrides box.env opt-out (rc 1)" || fail "11f. empty override (rc $rc: $out)"
# 11g. box.env path base: SPOOL_LIVE_ROOT beats SPOOL_ROOT when SPOOL_BOX_ENV is unset
mkdir -p "$T/live11" "$T/root11"
printf 'export BOX_CRONS_SKIP=paused-seats-free\n' >"$T/live11/box.env"
printf 'BOX_CRONS_SKIP=tax-sync\n' >"$T/root11/box.env"
out="$(inst BOX_CRONS_ACTION=check SPOOL_TEST=0 SPOOL_BOX_ENV="" SPOOL_LIVE_ROOT="$T/live11" SPOOL_ROOT="$T/root11")"; rc=$?
[ "$rc" -eq 0 ] && grep -q '^SKIP box-cron:paused-seats-free (BOX_CRONS_SKIP)$' <<<"$out" \
  && pass "11g. BOX_CRONS_ACTION=check prefers SPOOL_LIVE_ROOT over SPOOL_ROOT for box.env" || fail "11g. live root (rc $rc: $out)"
# 11h. spl_box_key preserves '#' inside quotes and unquoted non-space '#', strips only outside-quote ' #' comments, and matches _spool_box_env_load on shared plain/quoted keys
cat >"$T/box11-hash.env" <<'EOF_HASH'
SPOOL_DESK_USER="desk#1"
SPOOL_FLEET_TENANT='a # b'
SPOOL_BOX_TAG=tag#1
SPOOL_Q_COM="desk#1" # trailing comment
SPOOL_SQ_COM='a # b' # trailing comment
SPOOL_UQ_COM=desk#1 # trailing comment
BOX_CRONS_SKIP=paused-seats-free # unquoted opt-out
SPOOL_EMPTY_COM= # empty before comment
EOF_HASH
out="$(env -u SPOOL_DESK_USER -u SPOOL_FLEET_TENANT -u SPOOL_BOX_TAG -u BOX_CRONS_SKIP \
  SPOOL_TEST=1 SPOOL_BOX_ENV="$T/box11-hash.env" SPOOL_ROOT="$T/root11" \
  bash -c '
    source "$1"; source "$2"
    got="$(spl_box_key SPOOL_DESK_USER)|$(spl_box_key SPOOL_FLEET_TENANT)|$(spl_box_key SPOOL_BOX_TAG)|$(spl_box_key SPOOL_Q_COM)|$(spl_box_key SPOOL_SQ_COM)|$(spl_box_key SPOOL_UQ_COM)|$(spl_box_key BOX_CRONS_SKIP)|$(spl_box_key SPOOL_EMPTY_COM)"
    _spool_box_env_load
    load="$SPOOL_DESK_USER|$SPOOL_FLEET_TENANT|$SPOOL_BOX_TAG"
    printf "%s\n%s\n" "$got" "$load"
  ' _ "$PROJ_ROOT/lib/bash/funcs/spl-cloud-cnf.func.sh" "$PROJ_ROOT/src/bash/features/spawn-agents/lib/spool-env.inc.sh")"
want_11h=$'desk#1|a # b|tag#1|desk#1|a # b|desk#1|paused-seats-free|\ndesk#1|a # b|tag#1'
[ "$out" = "$want_11h" ] \
  && pass "11h. spl_box_key preserves quoted/non-space '#' and strips only outside-quote ' #' (matches _spool_box_env_load)" \
  || fail "11h. spl_box_key hash/comment parsing (got: [$out], want: [$want_11h])"

# 12. SPL-7525: a row with `roles` is only for a box whose BOX_CRONS_ROLES names
# one of them. On a box with none (the real manifest): a plain install plans
# none of the role rows and says SKIP for each, keeps a line of one already
# there, and check does not call them missing; BOX_CRONS_ONLY still installs
# cpu-guard (SPL-7524); box.env BOX_CRONS_ROLES=finance takes tax-sync only.
ROLE_ROWS="graft-index-refresh graft-index-final box-state-backup topic-prio-sync issue-key-rate reverse-tunnel tax-sync outlook-import cpu-guard agent-steps-log evlog-read orch-watch seat-wake-3a2fc7b5-csi229 seat-wake-3a2fc7b5-csi230 seat-wake-3a2fc7b5-csi226-228 seat-wake-3a2fc7b5-csi225 seat-wake-daily-4e841f17-gig cost-check-poke wui-wait workspace-offsite-scrub desk-fleet-seat"
cp "$T/crontab.orig" "$CT"
out="$(inst BOX_CRONS_ROLES=)"; rc=$?
bad=""; for r in $ROLE_ROWS; do
  grep -q "^  +.* # csi-spl:box-cron:$r\$" <<<"$out" && bad+=" planned:$r"
  grep -q "^SKIP box-cron:$r (roles [a-z,-]*; this box's BOX_CRONS_ROLES: none): not this box's row" <<<"$out" || bad+=" noskip:$r"
done
[ "$rc" -eq 0 ] && [ -z "$bad" ] && grep -q '^  +.* # csi-spl:box-cron:ci-red-note$' <<<"$out" \
  && pass "12a. a box with no roles: a plain install plans none of the 21 role rows (one SKIP each), the plain rows still" \
  || fail "12a. roles install (rc $rc:$bad)"
cp "$T/crontab.orig" "$CT"; echo "43 5 * * 3 /bin/bash '/x/tax-sync-cron.sh' >> '/x/cron.log' 2>&1 # csi-spl:box-cron:tax-sync" >>"$CT"
out="$(inst BOX_CRONS_ROLES= DRY_RUN=0)"; rc=$?
[ "$rc" -eq 0 ] && grep -qxF "43 5 * * 3 /bin/bash '/x/tax-sync-cron.sh' >> '/x/cron.log' 2>&1 # csi-spl:box-cron:tax-sync" "$CT" \
  && [ "$(grep -c ' # csi-spl:box-cron:reverse-tunnel$' "$CT")" = 0 ] \
  && pass "12b. DRY_RUN=0 on a box with no roles keeps a tax-sync line already there and adds no role row" \
  || fail "12b. keep line (rc $rc: $(grep box-cron:tax-sync "$CT"))"
out="$(inst BOX_CRONS_ROLES= BOX_CRONS_ACTION=check)"; rc=$?
[ "$rc" -eq 0 ] && ! grep -q '^MISSING' <<<"$out" \
  && pass "12c. check on that box: the role rows are not missing (rc 0)" || fail "12c. check roles (rc $rc: $out)"
out="$(inst BOX_CRONS_ROLES= BOX_CRONS_ONLY=cpu-guard)"; rc=$?
[ "$rc" -eq 0 ] && grep -q '^  +.* # csi-spl:box-cron:cpu-guard$' <<<"$out" && ! grep -q '^SKIP' <<<"$out" \
  && pass "12d. BOX_CRONS_ONLY=cpu-guard installs it on a box without the role" || fail "12d. only (rc $rc: $out)"
printf 'BOX_CRONS_ROLES=finance # box-local\n' >"$T/box12.env"
cp "$T/crontab.orig" "$CT"
out="$(unset BOX_CRONS_ROLES; inst SPOOL_BOX_ENV="$T/box12.env")"; rc=$?
[ "$rc" -eq 0 ] && grep -q '^  +.* # csi-spl:box-cron:tax-sync$' <<<"$out" && grep -q '^  +.* # csi-spl:box-cron:outlook-import$' <<<"$out" \
  && grep -q '^SKIP box-cron:reverse-tunnel (roles tunnel; this box.s BOX_CRONS_ROLES: finance)' <<<"$out" \
  && pass "12e. box.env BOX_CRONS_ROLES=finance: tax-sync and outlook-import planned, reverse-tunnel SKIP" || fail "12e. box.env roles (rc $rc: $out)"
out="$(inst BOX_CRONS_ROLES=tunnel,finance-standby)"; rc=$?
[ "$rc" -eq 0 ] && grep -q "^  +43 \* \* \* \* .* UTC '43 4 \* \* 3' .* # csi-spl:box-cron:tax-sync\$" <<<"$out" \
  && ! grep -qE '^  \+.* # csi-spl:box-cron:(outlook-import|cost-check-poke)$' <<<"$out" \
  && pass "12f. role finance-standby: tax-sync planned, outlook-import and cost-check-poke not (SPL-9637)" || fail "12f. standby role (rc $rc: $out)"
printf 'x | * * * * * | src/bash/scripts/gc-cron.sh | x.log | | | Bad_Role\n' >"$T/bad12.manifest"
out="$(inst BOX_CRONS_MANIFEST="$T/bad12.manifest")"; rc=$?
[ "$rc" -ne 0 ] && grep -q 'FATAL manifest line 1: roles must be' <<<"$out" \
  && pass "12f. a malformed roles field refuses the manifest" || fail "12f. bad roles (rc $rc: $out)"


# 13. SPL-8759: the four seat-wake rows (role home: the owner's home box only,
# 12a) wake seat c-115 once at each gig-reply deadline (owner HUM-10, csitea
# bd1eb943, msg 5ee0d47d). The rows: their names carry the task id, each runs
# seat-wake-cron.sh in zone UTC, first at the list's wake. The script, on a stub send and a fixture box:
# before the instant nothing; at it ONE send, exactly the brief's command; a
# re-run nothing (the sent mark); past the window or a LATER YEAR nothing (one
# SKIP line each: the one-shot guard); a failed send no mark (rc 1), retried,
# but spool-send.sh 5/6/7 (delivered, poke skipped) marked, never resent;
# a malformed list or no box tag refused (rc 2), nothing sent.
WAKE_TASK=3a2fc7b5-c6c7-5e41-928a-5b767bf02287
WAKE_TAIL="deadline passed; check for an answer, move to diss (FAILED) or answered"
MAN="$PROJ_ROOT/cnf/box-crons/box-crons.manifest" WL="$PROJ_ROOT/cnf/box-crons/seat-wakes.list"
# the four one-shot rows, past since 2026-12-27, left the list (SPL-10402); the
# one-shot cases keep them here as their fixture
WL1="$T/seat-wakes-oneshot.list"
for w in '2026-12-22T18:55Z|CSI-229' '2026-12-24T15:53Z|CSI-230' '2026-12-26T12:15Z|CSI-226 CSI-227 CSI-228' '2026-12-27T06:37Z|CSI-225'; do
  printf '%s | c-115 | %s | WAKE %s: %s\n' "${w%%|*}" "$WAKE_TASK" "${w#*|}" "$WAKE_TAIL"; done >"$WL1"
rows13="$(awk -F'|' '!/^[[:space:]]*(#|$)/ {for (i = 1; i <= NF; i++) gsub(/^[[:space:]]+|[[:space:]]+$/, "", $i); if ($1 ~ /^seat-wake-/ && $1 !~ /^seat-wake-daily-/) print $1 "|" $2 "|" $3 "|" $4 "|" $7 "|" $8}' "$MAN")"
want13="seat-wake-3a2fc7b5-csi229|55 18-20 22 12 *|src/bash/scripts/seat-wake-cron.sh|seat-wake/cron.log|home|UTC
seat-wake-3a2fc7b5-csi230|53 15-17 24 12 *|src/bash/scripts/seat-wake-cron.sh|seat-wake/cron.log|home|UTC
seat-wake-3a2fc7b5-csi226-228|15 12-14 26 12 *|src/bash/scripts/seat-wake-cron.sh|seat-wake/cron.log|home|UTC
seat-wake-3a2fc7b5-csi225|37 6-8 27 12 *|src/bash/scripts/seat-wake-cron.sh|seat-wake/cron.log|home|UTC"
[ "$rows13" = "$want13" ] && [ -x "$PROJ_ROOT/src/bash/scripts/seat-wake-cron.sh" ] \
  && pass "13a. the four seat-wake rows: the schedules, the script, role home only" || fail "13a. rows (got: $rows13)"
ats13="$(awk -F'|' '!/^[[:space:]]*(#|$)/ && $1 !~ /^[[:space:]]*daily/ {gsub(/[[:space:]]/, "", $1); print $1}' "$WL1")"
bad=""; n=0
while IFS='|' read -r _ sched _; do
  n=$((n + 1)); at="$(sed -n "${n}p" <<<"$ats13")"
  read -r m h dom mon _ <<<"$sched"
  read -r lm lh ld lmo < <(date -u -d "$at" '+%-M %-H %-d %-m')
  [ "$lm $lh $ld $lmo" = "$m ${h%-*} $dom $mon" ] || bad+=" $at"
done <<<"$rows13"
[ "$n" = 4 ] && [ -z "$bad" ] && pass "13b. each row's first UTC hour is its list wake's instant (case 18: on any box clock)" || fail "13b. schedule misses:$bad (n=$n)"
[ "$(grep -c "| c-115 | $WAKE_TASK |" "$WL")" = 0 ] \
  && pass "13c. the list holds none of the four past wakes to c-115" || fail "13c. list ($(cat "$WL"))"

SB="$T/wake13"; mkdir -p "$SB/spool/dispatch"
# the one-shot cases run on the list's one-shot rows only (the daily row: 13n..)
cp "$WL1" "$SB/oneshot.list"
printf 'LEASE_ORCH=c-001\n' >"$SB/spool/dispatch/lease.conf"
printf 'SPOOL_BOX_TAG=box-a # box-local\n' >"$SB/box.env"
printf '#!/bin/bash\necho call >>%q\nprintf "%%s\\n" "$@" >>%q\nexit "${SEND_RC:-0}"\n' "$SB/calls" "$SB/args" >"$SB/send"
wake() { env -u SPOOL_BOX_TAG -u SEAT_WAKE_FROM SEAT_WAKE_NOW="$1" SEAT_WAKE_ALLOW_WORKTREE=1 SEAT_WAKE_STATE_DIR="$SB/state" SEAT_WAKE_SEND_BIN="$SB/send" \
  SPOOL_ROOT="$SB/spool" SPOOL_BOX_ENV="${BOXENV13:-$SB/box.env}" SEAT_WAKE_LIST="${LIST13:-$SB/oneshot.list}" bash "$PROJ_ROOT/src/bash/scripts/seat-wake-cron.sh" 2>&1; }
calls() { grep -c call "$SB/calls" 2>/dev/null || echo 0; }
T229="$(date -u -d 2026-12-22T18:55Z +%s)"
out="$(wake $((T229 - 3600)))"; rc=$?
[ "$rc" = 0 ] && [ "$(calls)" = 0 ] && grep -q 'OK no wake due' <<<"$out" \
  && pass "13d. an hour before the instant (the row's first hour on a UTC box): nothing sent" || fail "13d. early (rc $rc: $out)"
out="$(wake "$T229")"; rc=$?
printf '%s\n' --from c-001 --to c-115@box-a --kind task --task "$WAKE_TASK" --body "WAKE CSI-229: $WAKE_TAIL" >"$SB/want"
[ "$rc" = 0 ] && [ "$(calls)" = 1 ] && cmp -s "$SB/args" "$SB/want" \
  && pass "13e. at the instant ONE send: --from role seat 1 --to c-115@<this box> --kind task --task 3a2fc7b5-... --body WAKE CSI-229: ..." \
  || fail "13e. send (rc $rc: $out; args: $(cat "$SB/args" 2>/dev/null))"
out="$(wake $((T229 + 3600)))"; rc=$?
[ "$rc" = 0 ] && [ "$(calls)" = 1 ] && pass "13f. the row's next hour: not sent again (the mark)" || fail "13f. resend (rc $rc: $out)"
for at in 2026-12-24T15:53Z 2026-12-26T12:15Z 2026-12-27T06:37Z; do wake "$(date -u -d "$at" +%s)" >/dev/null; done
[ "$(calls)" = 4 ] && [ "$(grep -c '^WAKE CSI-' "$SB/args")" = 4 ] \
  && grep -qx "WAKE CSI-226 CSI-227 CSI-228: $WAKE_TAIL" "$SB/args" && grep -qx "WAKE CSI-225: $WAKE_TAIL" "$SB/args" \
  && pass "13g. the other three instants: one send each (CSI-230, CSI-226..228, CSI-225)" || fail "13g. four ($(cat "$SB/args"))"
rm -rf "$SB/state" "$SB/calls" "$SB/args"
out="$(wake $((T229 + 365 * 86400)))"; rc=$?
[ "$rc" = 0 ] && [ "$(calls)" = 0 ] && [ "$(grep -c 'SKIP .*past its window, never sent' <<<"$out")" = 4 ] \
  && pass "13h. 2027-12-22 18:55Z with no mark (cron has no year): nothing sent, one SKIP per wake" || fail "13h. next year (rc $rc: $out)"
out="$(wake $((T229 + 10800)))"; rc=$?
[ "$rc" = 0 ] && [ "$(calls)" = 0 ] && grep -q 'SKIP 2026-12-22T18:55Z c-115: past its window' <<<"$out" \
  && pass "13i. 3 h past the instant, never sent: SKIP, nothing sent" || fail "13i. late (rc $rc: $out)"
out="$(SEND_RC=13 wake "$T229")"; rc=$?
[ "$rc" = 1 ] && grep -q 'FAIL 2026-12-22T18:55Z' <<<"$out" && [ ! -e "$SB/state/2026-12-22T18:55Z-c-115-3a2fc7b5.sent" ] \
  && out="$(wake $((T229 + 60)))" && [ "$(calls)" = 2 ] \
  && pass "13j. a failed send leaves no mark (rc 1); the next trigger sends it" || fail "13j. retry (rc $rc: $out)"
printf '2026-12-22 18:55 | c-115 | %s | WAKE x\n' "$WAKE_TASK" >"$SB/bad.list"
out="$(LIST13="$SB/bad.list" wake "$T229")"; rc=$?
[ "$rc" = 2 ] && [ "$(calls)" = 2 ] && grep -q 'FATAL .*line 1: at must be YYYY-MM-DDTHH:MMZ' <<<"$out" \
  && pass "13k. a malformed list is refused (rc 2), nothing sent" || fail "13k. bad list (rc $rc: $out)"
rm -rf "$SB/state"; : >"$SB/nobox.env"
out="$(BOXENV13="$SB/nobox.env" wake "$T229")"; rc=$?
[ "$rc" = 2 ] && [ "$(calls)" = 2 ] && grep -q 'FATAL no SPOOL_BOX_TAG' <<<"$out" \
  && pass "13l. no SPOOL_BOX_TAG in box.env: refused (rc 2), nothing sent" || fail "13l. no tag (rc $rc: $out)"
rm -rf "$SB/state"
out="$(SEND_RC=6 wake "$T229")"; rc=$?
[ "$rc" = 0 ] && grep -q 'SENT 2026-12-22T18:55Z .*(send rc 6)' <<<"$out" && [ -e "$SB/state/2026-12-22T18:55Z-c-115-3a2fc7b5.sent" ] \
  && out="$(SEND_RC=6 wake $((T229 + 3600)))" && [ "$(calls)" = 3 ] \
  && pass "13m. spool-send.sh rc 6 (delivered, poke refused) marks it (rc 0); the next hour sends no duplicate" || fail "13m. rc 6 (rc $rc: calls $(calls): $out)"

# 13n..13v. SPL-9397: the daily form. One list row `daily@<zone> HH:MM ...`
# wakes a seat every day at those local times (zone Europe/Helsinki, so summer
# time does not move them): each slot is sent at most once per day (the mark
# carries the local date and the slot), only in [slot, slot + 60 min), never a
# backlog. The row: c-856, task 4e841f17-..., 08:00 12:00 16:00 20:00
# Helsinki; its manifest trigger (role home, zone Europe/Helsinki) fires inside
# every slot's window.
GIG_TASK=4e841f17-78b9-59eb-bdd0-54bdbcc48eb1
GIG_BODY="WAKE gig check: run your 4-hourly check now (SPL-9207)"
grep -qxF "daily@Europe/Helsinki 08:00 12:00 16:00 20:00 | c-856 | $GIG_TASK | $GIG_BODY" "$WL" \
  && [ "$(grep -c '^[[:space:]]*daily' "$WL")" = 1 ] \
  && pass "13n. the list holds ONE daily row: c-856, task 4e841f17-..., 08/12/16/20 Helsinki, the brief's body" || fail "13n. daily row ($(grep daily "$WL"))"
row13o="$(awk -F'|' '!/^[[:space:]]*(#|$)/ {for (i = 1; i <= NF; i++) gsub(/^[[:space:]]+|[[:space:]]+$/, "", $i); if ($1 ~ /^seat-wake-daily-/) print $1 "|" $2 "|" $3 "|" $4 "|" $5 "|" $6 "|" $7 "|" $8}' "$MAN")"
bad=""
read -r dm dh _ <<<"$(cut -d'|' -f2 <<<"$row13o")"
[[ "$dm" == */* && "$dh" == *-* ]] || bad+=" schedule-shape:$dm.$dh"
for h in 8 12 16 20; do ((h >= ${dh%-*} && h <= ${dh#*-})) || bad+=" slot-hour:$h"; done
[ "$row13o" = "seat-wake-daily-4e841f17-gig|*/10 8-20 * * *|src/bash/scripts/seat-wake-cron.sh|seat-wake/cron.log|||home|Europe/Helsinki" ] && [ -z "$bad" ] \
  && pass "13o. the daily trigger row (role home) fires inside each slot's 60 min, in Helsinki hours" \
  || fail "13o. daily trigger (row: $row13o; misses:$bad)"
SB="$T/daily13"; mkdir -p "$SB/spool/dispatch"
printf 'LEASE_ORCH=c-001\n' >"$SB/spool/dispatch/lease.conf"
printf 'SPOOL_BOX_TAG=box-a # box-local\n' >"$SB/box.env"
printf '#!/bin/bash\necho call >>%q\nprintf "%%s\\n" "$@" >>%q\nexit "${SEND_RC:-0}"\n' "$SB/calls" "$SB/args" >"$SB/send"
grep '^[[:space:]]*daily' "$WL" >"$SB/daily.list"
hel() { TZ=Europe/Helsinki date -d "$1" +%s; }
dwake() { LIST13="$SB/daily.list" wake "$(hel "$1")"; }
out="$(dwake '2026-12-24 12:05')"; rc=$?
printf '%s\n' --from c-001 --to c-856@box-a --kind task --task "$GIG_TASK" --body "$GIG_BODY" >"$SB/want"
[ "$rc" = 0 ] && [ "$(calls)" = 1 ] && cmp -s "$SB/args" "$SB/want" && grep -q 'SENT daily 2026-12-24 12:00 Europe/Helsinki --from c-001 --to c-856@box-a' <<<"$out" \
  && pass "13p. a due slot (12:05 Helsinki, winter): ONE send, --from role seat 1 --to c-856@<this box> --task 4e841f17-... --body WAKE gig check ..." \
  || fail "13p. daily send (rc $rc: $out; args: $(cat "$SB/args" 2>/dev/null))"
out="$(dwake '2026-12-24 12:55')"; rc=$?
[ "$rc" = 0 ] && [ "$(calls)" = 1 ] && grep -q 'OK no wake due' <<<"$out" \
  && pass "13q. a second trigger in the same slot's window: nothing sent (the dated mark)" || fail "13q. resend (rc $rc: calls $(calls): $out)"
out="$(dwake '2026-12-25 12:00')"; rc=$?
[ "$rc" = 0 ] && [ "$(calls)" = 2 ] && [ -e "$SB/state/daily-2026-12-25T1200-c-856-4e841f17.sent" ] \
  && pass "13r. the next day's same slot: sent again (mark daily-2026-12-25T1200-...)" || fail "13r. next day (rc $rc: calls $(calls): $out)"
out=""
for at in '2026-12-25 13:00' '2026-12-25 11:59' '2026-12-25 07:00' '2026-12-25 21:30'; do out+="$(dwake "$at")"$'\n'; done
[ "$(calls)" = 2 ] && ! grep -q 'SKIP' <<<"$out" \
  && pass "13s. outside every slot's window (13:00, 11:59, 07:00, 21:30 Helsinki): nothing sent, no SKIP line (no backlog)" || fail "13s. outside (calls $(calls): $out)"
out="$(dwake '2027-06-24 08:30')"; rc=$?
[ "$rc" = 0 ] && [ "$(calls)" = 3 ] && [ "$(date -u -d "@$(hel '2027-06-24 08:00')" +%H)" = 05 ] \
  && pass "13t. summer time: 08:30 Helsinki (05:30Z) sends the 08:00 slot, local time kept" || fail "13t. summer (rc $rc: calls $(calls): $out)"
rm -rf "$SB/state"; out="$(SEND_RC=13 dwake '2026-12-24 16:10')"; rc=$?
[ "$rc" = 1 ] && grep -q 'FAIL daily 2026-12-24 16:00' <<<"$out" && out="$(dwake '2026-12-24 16:20')" && [ "$(calls)" = 5 ] \
  && pass "13u. a failed daily send leaves no mark (rc 1); the next trigger in the window sends it" || fail "13u. retry (rc $rc: calls $(calls): $out)"
bad=""
for at in 'daily@Europe/Helsinki 8:00' 'daily@Europe/Helsinki 24:00' 'daily@Mars/Base 08:00' 'daily@Europe/Helsinki' 'daily 08:00'; do
  printf '%s | c-856 | %s | WAKE x\n' "$at" "$GIG_TASK" >"$SB/bad.list"
  o="$(LIST13="$SB/bad.list" wake "$(hel '2026-12-24 08:00')")"; r=$?
  [ "$r" = 2 ] && grep -q 'FATAL .*line 1: at must be YYYY-MM-DDTHH:MMZ or daily@<zone> HH:MM' <<<"$o" || bad+=" [$at] rc $r"
done
[ -z "$bad" ] && [ "$(calls)" = 5 ] && pass "13v. a malformed daily row (8:00, 24:00, an unknown zone, no slot, no zone) refuses the list (rc 2), nothing sent" \
  || fail "13v. bad daily:$bad (calls $(calls))"

# 13w..13y. SPL-9397 round 1, W1: the day before is a calendar day, not NOW
# minus 24 h (the spring night has 23 hours, the autumn day 25). $1 a list slot,
# the rest one trigger each; a fresh state and call count per case.
slotwake() {
  local slot="$1" at; shift
  rm -rf "$SB/state" "$SB/calls"
  printf 'daily@Europe/Helsinki %s | c-856 | %s | WAKE midnight\n' "$slot" "$GIG_TASK" >"$SB/slot.list"
  for at in "$@"; do LIST13="$SB/slot.list" wake "$(hel "$at")"; done
}
out="$(slotwake 23:30 '2027-03-29 00:15' '2027-03-29 00:25')"
[ "$(calls)" = 1 ] && grep -q 'SENT daily 2027-03-28 23:30 Europe/Helsinki' <<<"$out" \
  && pass "13w. spring forward (a 23-hour day): 00:15 the next day sends the 23:30 slot of 03-28, once" || fail "13w. spring (calls $(calls): $out)"
out="$(slotwake 23:30 '2027-11-01 00:15' '2027-11-01 00:25')"; n="$(calls)"
o="$(SEND_RC=13 slotwake 23:30 '2027-10-31 23:35')"
[ "$n" = 1 ] && grep -q 'SENT daily 2027-10-31 23:30 Europe/Helsinki' <<<"$out" && [ "$(calls)" = 1 ] && [ "$(grep -c 'FAIL daily 2027-10-31 23:30' <<<"$o")" = 1 ] \
  && pass "13x. autumn back (a 25-hour day): 00:15 the next day sends the 23:30 slot of 10-31, once; a failed send at 23:35 is tried once per trigger, not twice" \
  || fail "13x. autumn (calls $n then $(calls): $out; $o)"
out="$(slotwake 03:30 '2027-03-28 04:05')"
[ "$(calls)" = 0 ] && grep -q 'SKIP daily 2027-03-28 03:30 Europe/Helsinki: no such local time' <<<"$out" && ! grep -q 'invalid date' <<<"$out" \
  && pass "13y. a slot inside the missing spring hour (03:30 on 03-28): not sent, one SKIP line says why" || fail "13y. missing hour (calls $(calls): $out)"


# 14. SPL-8833: the cost-check-poke row (role finance: the box that keeps the
# owner's books, 12e) wakes seat c-077 every Monday 05:00Z to run the weekly
# cost check C1 (owner HUM-10, csitea #laskut 76bdacd9, answer 4a9dbf8a). The
# row: Monday 05:00 in zone UTC, a
# finance box plans the exact crontab line. The script, on a stub send and a
# fixture box: Monday 05:00Z ONE send, exactly the brief's command; the other
# triggers (06Z, 07Z) and another weekday nothing; a failed send rc 1,
# spool-send.sh 5/6/7 (delivered, poke skipped) rc 0; no box tag refused.
rows14="$(awk -F'|' '!/^[[:space:]]*(#|$)/ {for (i = 1; i <= NF; i++) gsub(/^[[:space:]]+|[[:space:]]+$/, "", $i); if ($1 == "cost-check-poke") print $1 "|" $2 "|" $3 "|" $4 "|" $5 "|" $6 "|" $7 "|" $8}' "$MAN")"
[ "$rows14" = "cost-check-poke|0 5 * * 1|src/bash/scripts/cost-check-poke-cron.sh|cost-check-poke/cron.log|||finance|UTC" ] \
  && [ -x "$PROJ_ROOT/src/bash/scripts/cost-check-poke-cron.sh" ] \
  && pass "14a. the cost-check-poke row: Mondays 05:00 UTC, the script, role finance only" || fail "14a. row (got: $rows14)"
cp "$T/crontab.orig" "$CT"
out="$(inst BOX_CRONS_ROLES=finance)"; rc=$?
[ "$rc" = 0 ] && grep -qxF "  +0 * * * * $O/src/bash/scripts/cron-zone-gate.sh UTC '0 5 * * 1' $O/src/bash/scripts/cron-no-stack.sh $T/state/cost-check-poke/cost-check-poke.cron.lock /bin/bash '$O/src/bash/scripts/cost-check-poke-cron.sh' >> '$T/state/cost-check-poke/cron.log' 2>&1 # csi-spl:box-cron:cost-check-poke" <<<"$out" \
  && pass "14c. a finance box plans the exact cost-check-poke crontab line" || fail "14c. plan (rc $rc: $(grep cost-check-poke <<<"$out"))"

SB="$T/poke14"; mkdir -p "$SB/spool/dispatch"
printf 'LEASE_ORCH=c-001\n' >"$SB/spool/dispatch/lease.conf"
printf 'SPOOL_BOX_TAG=box-a # box-local\n' >"$SB/box.env"
printf '#!/bin/bash\necho call >>%q\nprintf "%%s\\n" "$@" >>%q\nexit "${SEND_RC:-0}"\n' "$SB/calls" "$SB/args" >"$SB/send"
poke() { env -u SPOOL_BOX_TAG -u COST_CHECK_POKE_FROM COST_CHECK_POKE_NOW="$(date -u -d "$1" +%s)" COST_CHECK_POKE_ALLOW_WORKTREE=1 COST_CHECK_POKE_SEND_BIN="$SB/send" \
  SPOOL_ROOT="$SB/spool" SPOOL_BOX_ENV="${BOXENV14:-$SB/box.env}" bash "$PROJ_ROOT/src/bash/scripts/cost-check-poke-cron.sh" 2>&1; }
pcalls() { grep -c call "$SB/calls" 2>/dev/null || echo 0; }
out="$(poke 2026-12-28T05:00Z)"; rc=$?
printf '%s\n' --from c-001 --to c-077@box-a --kind task --task dd708965-794a-582e-a45b-ac995f5364b8 --body "run C1 for last week per doc fc2f4260" >"$SB/want"
[ "$rc" = 0 ] && [ "$(pcalls)" = 1 ] && cmp -s "$SB/args" "$SB/want" \
  && pass "14d. Monday 05:00Z: ONE send, --from role seat 1 --to c-077@<this box> --kind task --task dd708965-... --body run C1 for last week per doc fc2f4260" \
  || fail "14d. send (rc $rc: $out; args: $(cat "$SB/args" 2>/dev/null))"
for at in 2026-12-28T06:00Z 2026-12-28T07:00Z 2026-12-29T05:00Z; do out+="$(poke "$at")"$'\n'; done
[ "$(pcalls)" = 1 ] && [ "$(grep -c 'OK not Monday 05Z' <<<"$out")" = 3 ] \
  && pass "14e. any other hour (06Z, 07Z) and a Tuesday 05Z: nothing sent" || fail "14e. extra sends (calls $(pcalls): $out)"
out="$(SEND_RC=13 poke 2026-12-28T05:00Z)"; rc=$?
[ "$rc" = 1 ] && grep -q 'FAIL --to c-077@box-a: spool-send.sh rc 13' <<<"$out" \
  && pass "14f. a failed send: FAIL line, rc 1" || fail "14f. fail (rc $rc: $out)"
out="$(SEND_RC=6 poke 2026-12-28T05:00Z)"; rc=$?
[ "$rc" = 0 ] && grep -q 'SENT .*(send rc 6)' <<<"$out" \
  && pass "14g. spool-send.sh rc 6 (delivered, poke refused): SENT, rc 0" || fail "14g. rc 6 (rc $rc: $out)"
: >"$SB/nobox.env"
out="$(BOXENV14="$SB/nobox.env" poke 2026-12-28T05:00Z)"; rc=$?
[ "$rc" = 2 ] && [ "$(pcalls)" = 3 ] && grep -q 'FATAL no SPOOL_BOX_TAG' <<<"$out" \
  && pass "14h. no SPOOL_BOX_TAG in box.env: refused (rc 2), nothing sent" || fail "14h. no tag (rc $rc: $out)"

# 15. SPL-9201: a desk the cnf trusts in the Auth Replicator needs both its
# rows, though nobody named login-replica in its box.env (a box ran the fetch
# row without the publish row for a week and the check said nothing).
printf '%s\n' '{"env":{"box":{"auth_replicator":{"trust":{"source":"desk-src","replicas":["desk-a","box-hidden-07"]}}}}}' >"$T/cnf15.json"
printf 'boxes:\n  box-hidden-07: desk-h\n' >"$T/priv15.yaml"
inst15() { # <desk id> [env...]
  printf 'SPOOL_DESK_BOX=%s\nBOX_CRONS_ROLES=tunnel\n' "$1" >"$T/box15.env"; shift
  (unset BOX_CRONS_ROLES; inst SPOOL_BOX_ENV="$T/box15.env" SPL_BOX_CNF_JSON="$T/cnf15.json" SPL_PRIVATE_CNF="$T/priv15.yaml" "$@")
}
cp "$T/crontab.kept" "$CT"
for d in desk-a desk-h desk-src; do
  out="$(inst15 "$d")"
  grep -q '^  +.*box-cron:auth-replica-pub$' <<<"$out" && grep -q '^  +.*box-cron:auth-replicator$' <<<"$out" \
    && grep -q '^  +.*box-cron:reverse-tunnel$' <<<"$out" && ! grep -q '^  +.*box-cron:tax-sync$' <<<"$out" \
    && pass "15a. $d is trusted: the publish and the fetch row are planned, beside its own roles' rows" || fail "15a. $d: $out"
done
inst15 desk-a DRY_RUN=0 >/dev/null; sed -i '/box-cron:auth-replica-pub$/d' "$CT"
out="$(inst15 desk-a BOX_CRONS_ACTION=check)"; rc=$?
[ "$rc" -eq 1 ] && grep -qx 'MISSING box-cron:auth-replica-pub' <<<"$out" && ! grep -q 'MISSING box-cron:auth-replicator' <<<"$out" \
  && pass "15b. check: a trusted box with the fetch row alone FAILS on the publish row" || fail "15b. check (rc $rc: $out)"
out="$(inst15 desk-x BOX_CRONS_ACTION=check)"; rc=$?
[ "$rc" -eq 0 ] && grep -q '^SKIP box-cron:auth-replica-pub' <<<"$out" \
  && pass "15c. control: a box the cnf does not trust needs neither row" || fail "15c. untrusted (rc $rc: $out)"

# 16. SPL-9201: install honours BOX_CRONS_SKIP as check does (an install on a
# box that opted out of a row put the row in)
cp "$T/crontab.kept" "$CT"
printf 'BOX_CRONS_SKIP=owner-digest,gc\n' >"$T/box16.env"
i16() { (unset BOX_CRONS_SKIP; inst SPOOL_BOX_ENV="$T/box16.env" "$@"); }
out="$(i16)"
grep -q '^SKIP box-cron:owner-digest (BOX_CRONS_SKIP)' <<<"$out" && ! grep -qE '^  \+.*box-cron:(owner-digest|gc)$' <<<"$out" \
  && grep -q '^  +.*box-cron:uplink-probe$' <<<"$out" \
  && pass "16a. install adds no row of BOX_CRONS_SKIP, the others stay planned" || fail "16a. skip: $out"
i16 BOX_CRONS_ONLY=owner-digest DRY_RUN=0 >/dev/null
grep -q 'box-cron:owner-digest$' "$CT" && pass "16b. BOX_CRONS_ONLY names it: installed" || fail "16b. only: $(cat "$CT")"
i16 DRY_RUN=0 >/dev/null
grep -q 'box-cron:owner-digest$' "$CT" && ! grep -q 'box-cron:gc$' "$CT" \
  && pass "16c. a skipped row already there is kept, the other one is not added" || fail "16c. kept: $(cat "$CT")"

# 17. SPL-9918 (spec 206): the 5-minute rows start spread over the five
# minutes (`N-59/5`), so the costly ones never share a start minute. Counted
# from the rendered crontab lines, not the manifest text. The cap is
# SPREAD_MAX rows per start minute (17 on 2026-12-28, all at minute 0).
SPREAD_MAX=4
spread() { # spread <manifest>: one line per 5-min row, "<start> <runs/hour> <name>"
  : >"$CT"
  inst BOX_CRONS_MANIFEST="$1" | awk '
    /^  \+[^@].* # csi-spl:box-cron:[a-z0-9-]+$/ {
      if ($2 != "*" || $3 != "*" || $4 != "*" || $5 != "*") next
      m = substr($1, 2); s = -1
      if (m == "*/5") s = 0; else if (m ~ /^[0-9]+-59\/5$/) s = m + 0; else next
      n = 0; for (x = s; x < 60; x += 5) n++
      name = $NF; sub(/^csi-spl:box-cron:/, "", name)
      print s, n, name }'
}
s17="$(spread "$PROJ_ROOT/cnf/box-crons/box-crons.manifest")"
worst="$(awk '{ c[$1]++ } END { w = 0; for (k in c) if (c[k] > w) w = c[k]; print w }' <<<"$s17")"
heavy="$(awk '$3 ~ /^(issue-close-landed|done-claim-check|archived-seats-free|weekly-limit-alert)$/ { print $1 }' <<<"$s17" | sort -u | wc -l)"
at() { awk -v j="$1" '$3 == j { print $1 }' <<<"$s17"; }
[ "$(wc -l <<<"$s17")" -ge 17 ] && [ "$worst" -le "$SPREAD_MAX" ] && [ "$heavy" = 4 ] \
  && pass "17a. $(wc -l <<<"$s17") 5-min rows, at most $worst share a start minute (cap $SPREAD_MAX); the 4 costly ones start in 4 minutes" \
  || fail "17a. spread: worst $worst, costly minutes $heavy: $(tr '\n' ';' <<<"$s17")"
[ -z "$(awk '$2 != 12' <<<"$s17")" ] && pass "17b. control: every 5-min row still runs 12 times an hour" \
  || fail "17b. runs/hour: $(awk '$2 != 12' <<<"$s17")"
[ -n "$(at auth-replicator)" ] && [ "$(at auth-replica-pub)" = "$(at auth-replicator)" ] \
  && [ "$(at claude-account-moves)" = "$(( $(at auth-replicator) + 2 ))" ] \
  && pass "17c. the Auth Replicator pair shares its minute, the account moves run 2 min after it" \
  || fail "17c. auth order: pub $(at auth-replica-pub) fetch $(at auth-replicator) moves $(at claude-account-moves)"
[ "$(at topic-status-card)" = 3 ] && pass "17e. topic-status-card starts in minute 3 (SPL-9917)" \
  || fail "17e. topic-status-card starts in minute '$(at topic-status-card)', not 3"
sed -E 's/^([a-z0-9-]+ *\| *)[0-4]-59\/5 /\1*\/5 /' "$PROJ_ROOT/cnf/box-crons/box-crons.manifest" >"$T/all-at-0.manifest"
s17="$(spread "$T/all-at-0.manifest")"
worst="$(awk '{ c[$1]++ } END { w = 0; for (k in c) if (c[k] > w) w = c[k]; print w }' <<<"$s17")"
[ "$worst" -gt "$SPREAD_MAX" ] && pass "17d. red control: every 5-min row back at minute 0 is caught ($worst in one minute)" \
  || fail "17d. red control not caught (worst $worst)"

# 18. SPL-7992 (spec 207 rule 5): an hour/day row names its zone, so it starts
# at the same instants on a box in any zone, winter and summer: the gate runs
# at each hourly tick of a few days, the box clock in TZ.
grep -vE '^[[:space:]]*(#|$)' "$MAN" | awk -F'|' '{split($2, f, " ")} f[1] != "@reboot" && (f[2] f[3] f[4] f[5]) != "****" {z = $8; gsub(/ /, "", z); if (z == "") print $1}' >"$T/nozone"
[ ! -s "$T/nozone" ] && pass "18a. every hour/day row of the real manifest names its zone" || fail "18a. no zone: $(cat "$T/nozone")"
# fires <schedule> <zone> <from, UTC date> <days> <box TZ>: the UTC instants of the ticks the gate lets through
fires() {
  local sched="$1" t s
  s="$(date -u -d "$3 00:00" +%s)"
  for ((t = s + 60 * ${sched%% *}; t < s + $4 * 86400; t += 3600)); do
    TZ="$5" CRON_ZONE_GATE_NOW="$t" "$PROJ_ROOT/src/bash/scripts/cron-zone-gate.sh" "$2" "$sched" date -u -d "@$t" +%FT%H:%MZ
  done | tr '\n' ' '
}
bad=""
for box in UTC Europe/Helsinki America/New_York; do
  [ "$(fires '17 7 * * *' Europe/Helsinki 2027-03-27 3 "$box")" = "2027-03-27T05:17Z 2027-03-28T04:17Z 2027-03-29T04:17Z " ] || bad+=" spring@$box"
  [ "$(fires '17 7 * * *' Europe/Helsinki 2027-10-30 3 "$box")" = "2027-10-30T04:17Z 2027-10-31T05:17Z 2027-11-01T05:17Z " ] || bad+=" autumn@$box"
  [ "$(fires '43 4 * * 3' UTC 2027-03-22 14 "$box")" = "2027-03-24T04:43Z 2027-03-31T04:43Z " ] || bad+=" weekly-utc@$box"
  [ "$(fires '17 4 1 * *' Europe/Helsinki 2027-03-31 2 "$box")" = "2027-04-01T01:17Z " ] || bad+=" monthly@$box"
done
[ -z "$bad" ] && pass "18b. the gate starts a job at the same instants on a box in UTC, Helsinki or New York, across both clock changes" || fail "18b. zone:$bad"
gz() { CRON_ZONE_GATE_NOW="$(date -u -d "$1" +%s)" "$PROJ_ROOT/src/bash/scripts/cron-zone-gate.sh" "$2" "$3" "${@:4}" 2>&1; }
bad=""
# case <want: run|no|bad> <UTC instant> <zone> <schedule>; 2027-01-03 is a Sunday
while IFS='|' read -r want at zone sched; do
  out="$(gz "$at" "$zone" "$sched" echo ran)"; rc=$?
  case "$want" in run) [ "$rc$out" = 0ran ] ;; no) [ "$rc$out" = 0 ] ;; bad) [ "$rc" = 2 ] && [[ "$out" == *FATAL* ]] ;; esac || bad+=" [$want $at $zone $sched: $rc $out]"
done <<'CASES'
run|2027-01-03T08:09Z|UTC|0 8 * * 0
run|2027-01-03T08:00Z|UTC|0 8 * * 7
run|2027-01-03T08:00Z|UTC|0 8 * * 5-7
no|2027-01-03T08:00Z|UTC|0 8 * * 1-6
run|2027-01-03T08:00Z|UTC|0 */2 * * *
no|2027-01-03T09:00Z|UTC|0 */2 * * *
run|2027-01-03T12:00Z|UTC|0 0,12 * * *
no|2027-01-03T01:00Z|UTC|0 0,12 * * *
no|2027-01-03T18:00Z|UTC|0 8 * * *
run|2027-01-03T08:00Z|UTC|0 8 9 * 0
run|2027-01-03T08:00Z|UTC|0 8 3 * 1
no|2027-01-03T08:00Z|UTC|0 8 9 * 1
no|2027-01-03T08:00Z|UTC|0 8 3 2 *
run|2027-01-02T22:30Z|Europe/Helsinki|30 0 3 * *
bad|2027-01-03T08:00Z|Mars/Base|0 8 * * *
bad|2027-01-03T08:00Z|../zoneinfo/UTC|0 8 * * *
bad|2027-01-03T08:00Z|UTC|0 8 * *
bad|2027-01-03T08:00Z|UTC|0 8 * * * *
bad|2027-01-03T08:00Z|UTC|0 24 * * *
bad|2027-01-03T08:00Z|UTC|0 08x * * *
bad|2027-01-03T08:00Z|UTC|0 1 * * mon
CASES
[ -z "$bad" ] && pass "18c. the gate's fields: lists, steps, ranges, Sunday as 0 and 7, day or weekday, a late start; a bad zone or schedule is refused (rc 2), nothing run" || fail "18c.$bad"
out="$(TZ=America/New_York gz 2027-01-03T08:00Z Europe/Helsinki '0 10 * * *' sh -c 'echo "$TZ $CRON_ZONE_GATE_TZ"; exit 7')"; rc=$?
[ "$rc $out" = "7 America/New_York Europe/Helsinki" ] && pass "18d. the job keeps the box's TZ, is told the zone, and its exit code comes back" || fail "18d. (rc $rc: $out)"
bad=""
while IFS='|' read -r sched zone want; do
  printf 'job | %s | x.sh | x.log | | | | %s\n' "$sched" "$zone" >"$T/zone.manifest"
  out="$(inst BOX_CRONS_MANIFEST="$T/zone.manifest")"; rc=$?
  [ "$rc" -ne 0 ] && grep -q "$want" <<<"$out" || bad+=" [$sched|$zone: rc $rc]"
done <<'CASES'
0 8 * * *||must name its zone
0 * * * 1||must name its zone
0 8 * * *|Mars/Base|unknown time zone
*/5 * * * *|UTC|names no hour or day
@reboot|UTC|names no hour or day
CASES
[ -z "$bad" ] && pass "18e. an hour/day row with no or an unknown zone, and a zone on any other row, refuse the manifest" || fail "18e.$bad"
[ "$(CRON_ZONE_GATE_TZ=Europe/Helsinki bash -c 'exec() { echo "$REBOOT_CHECK_TZ"; }; source "$1"' _ "$PROJ_ROOT/src/bash/scripts/rel-reboot-required-cron.sh")" = Europe/Helsinki ] \
  && pass "18f. rel-reboot-required reads its advisory hour in its row's zone" || fail "18f. REBOOT_CHECK_TZ not passed"

# 19. SPL-10288: the cost of one dry install. Two counts: the dirname calls of
# the load (37 with every action file sourced; each later fork then copies them
# all) and the subshells of the install (the distinct pids of its trace; PS4 is
# set in the snippet, as a bash run as root drops one of the environment).
LOAD_MAX=5 SUBS_MAX=$((nall * 6))
mkdir -p "$T/stub"; real="$(command -v dirname)"
printf '#!/bin/sh\necho x >>%q\nexec %q "$@"\n' "$T/dirname.calls" "$real" >"$T/stub/dirname"; chmod +x "$T/stub/dirname"
cost19() { # cost19 <bash run before the install> [VAR=value]... -> "<dirname calls of the load> <subshells>"
  local pre="$1"; shift; : >"$T/dirname.calls"
  SNIPPET="cp '$T/dirname.calls' '$T/load19'; $pre PROJ_PATH=$O; exec 9>'$T/trace19'; BASH_XTRACEFD=9; PS4='+\$BASHPID '; set -x; do_install_box_crons" \
    in_orc BOX_CRONS_CRONTAB="$T/fake-crontab" BOX_CRONS_STATE_DIR="$T/state" "$@" >"$T/out19" 2>&1
  grep -q '^OK DRY_RUN nothing was touched' "$T/out19" || { echo "0 0"; return; }
  echo "$(wc -l <"$T/load19") $(sed -nE 's/^\++([0-9]+) .*/\1/p' "$T/trace19" | sort -u | wc -l)"
}
cp "$T/crontab.orig" "$CT"
read -r load19 subs19 <<<"$(cost19 '')"
[ "$subs19" -ge "$nall" ] && [ "$load19" -le "$LOAD_MAX" ] && [ "$subs19" -le "$SUBS_MAX" ] \
  && pass "19a. a dry install of $nall rows: $load19 dirname calls to load (cap $LOAD_MAX), $subs19 subshells (cap $SUBS_MAX)" \
  || fail "19a. cost: $load19 dirname calls to load (cap $LOAD_MAX), $subs19 subshells (cap $SUBS_MAX): $(tail -n 1 "$T/out19")"
# the two controls apart: the load on a one-row manifest, the subshells in the light shell
printf 'gc | * * * * * | src/bash/scripts/gc-cron.sh | gc/cron.log |\n' >"$T/one19.manifest"
read -r load19 _ <<<"$(cost19 '' IN_ORC_RUN= BOX_CRONS_MANIFEST="$T/one19.manifest")"
read -r _ subs19 <<<"$(cost19 'box_crons_trim() { local v; for v in "$@"; do printf -v "$v" %s "$(read -r t <<<"${!v}"; printf %s "$t")"; done; };')"
[ "$load19" -gt "$LOAD_MAX" ] && [ "$subs19" -gt "$SUBS_MAX" ] \
  && pass "19b. red control: every action sourced ($load19) and a subshell per trimmed field ($subs19) are over the caps" \
  || fail "19b. red control not caught ($load19 dirname calls to load, $subs19 subshells): $(tail -n 1 "$T/out19")"
rm -f "$T/stub/dirname"

# 20. SPL-8471: a tagged line paused by hand (`#PAUSED-<who>-<when> <line>`,
# leading blanks allowed) stays as it is on install, check and remove, and no
# active line of its tag is added while it is there; one PAUSED line each.
# The red control takes the rule out (box_crons_paused false): 20a..20e fail.
P1="#PAUSED-ops-20270102 * * * * * /bin/bash '/x/gc-cron.sh' >> '/x/cron.log' 2>&1 # csi-spl:box-cron:gc"
P2="  #PAUSED-old-1 */5 * * * * /bin/bash '/x/gc-old.sh' # csi-spl:box-cron:gc"
P3="#PAUSED-x-1 * * * * * /bin/bash '/x/gone.sh' # csi-spl:box-cron:not-in-manifest"
P4="#PAUSED-fin-1 43 5 * * 3 /bin/bash '/x/tax-sync-cron.sh' # csi-spl:box-cron:tax-sync"
C5="# a note on the job # csi-spl:box-cron:uplink-probe"
seed20() { cp "$T/crontab.kept" "$CT"; printf '%s\n' "$P1" "$P2" "$P3" "$P4" "$C5" >>"$CT"; }
kept20() { grep -qxF -- "$P1" "$CT" && grep -qxF -- "$P2" "$CT" && grep -qxF -- "$P3" "$CT" && grep -qxF -- "$P4" "$CT"; }
case20() { # case20 <snippet before the install> -> the failed case ids
  local pre="$1" b="" o
  i20() { SNIPPET="$pre PROJ_PATH=$O; do_install_box_crons" in_orc BOX_CRONS_CRONTAB="$T/fake-crontab" BOX_CRONS_STATE_DIR="$T/state" "$@" 2>&1; }
  seed20; o="$(i20 BOX_CRONS_ROLES=home)"
  { [ "$(grep -c '^PAUSED box-cron:gc (#PAUSED-\(ops-20270102\|old-1\)) cron: kept as it is' <<<"$o")" = 2 ] \
    && grep -q '^PAUSED box-cron:not-in-manifest (#PAUSED-x-1)' <<<"$o" && grep -q '^PAUSED box-cron:tax-sync (#PAUSED-fin-1)' <<<"$o" \
    && ! grep -qE '^  [-+].* # csi-spl:box-cron:gc$' <<<"$o" && ! grep -q '^  -.*#PAUSED-' <<<"$o" \
    && ! grep -q '^PAUSED box-cron:uplink-probe' <<<"$o" && grep -q '^  +.* # csi-spl:box-cron:uplink-probe$' <<<"$o"; } || b+=" 20a"
  o="$(i20 BOX_CRONS_ROLES=home DRY_RUN=0)"
  { kept20 && [ "$(grep -c ' # csi-spl:box-cron:gc$' "$CT")" = 2 ] && ! grep -qxF -- "$C5" "$CT" \
    && o="$(i20 BOX_CRONS_ROLES=home)" && grep -q '^OK cron: nothing to change' <<<"$o" && [ "$(grep -c '^PAUSED ' <<<"$o")" = 4 ]; } || b+=" 20b"
  seed20; o="$(i20 BOX_CRONS_ONLY=gc DRY_RUN=0)"
  { kept20 && [ "$(grep -c ' # csi-spl:box-cron:gc$' "$CT")" = 2 ] && grep -q '^PAUSED box-cron:gc' <<<"$o"; } || b+=" 20c"
  o="$(i20 BOX_CRONS_ONLY=gc,uplink-probe BOX_CRONS_ACTION=check)"
  { [ $? -eq 1 ] && grep -qx 'PAUSED box-cron:gc (#PAUSED-ops-20270102): paused by hand, not missing' <<<"$o" \
    && grep -qx 'MISSING box-cron:uplink-probe' <<<"$o"; } || b+=" 20d"
  o="$(i20 BOX_CRONS_ONLY=gc BOX_CRONS_ACTION=check)"
  { [ $? -eq 0 ] && grep -q '(1 paused by hand)' <<<"$o"; } || b+=" 20d2"
  o="$(i20 BOX_CRONS_ACTION=remove DRY_RUN=0)"
  { kept20 && ! grep -qE '^[^#]* # csi-spl:box-cron:[a-z0-9-]+$' "$CT" && grep -q '^PAUSED box-cron:gc' <<<"$o"; } || b+=" 20e"
  echo "$b"
}
bad="$(case20 '')"
[ -z "$bad" ] && pass "20a..e. a line paused by hand is kept on install (dry, real, ONLY, roles), check and remove; its tag gets no active line" || fail "20.$bad"
bad="$(case20 'box_crons_paused() { return 1; };')"
[ "$bad" = " 20a 20b 20c 20d 20d2 20e" ] && pass "20f. red control: without the pause rule 20a..e fail" || fail "20f. red control caught only:$bad"

echo "install-box-crons: ${fails} failure(s)"
[ "$fails" -eq 0 ]
