#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: a ROLE seat (001-003) that shows the watchdog's S2 kind=login for
#          more than WD_ROLE_LOGIN_MIN minutes (cnf
#          env.box.login_check.role_seat_alert_min, 5) gets ONE alert note to
#          the dispatch lease holder per episode (SPL-8390 row 3: on one box, night
#          of 2026-12-17/18, two role seats sat ~5 h on /login). A lane on
#          kind=login keeps its old path. One tick of do_spl_watchdog in a
#          sandbox, as wd-login-line.tst.sh runs it: ps a stub + a fake /proc,
#          tmux a stub, spool-send.sh a stub that logs, the clock LEASE_NOW.
#   1. role seat: no alert at 4 min, none at exactly 5 min, ONE at 5 min 30 s to
#      the holder naming seat, box, minutes, pane and the pane line; none at 7
#   2. a lane on the same screen as long: no alert, its login-check note stays
#   3. recovery ends the episode (clock removed); a new episode alerts again
#      only past the mark
#   4. the holder is the stuck seat itself -> the orchestrator gets it; the
#      same id on another box is the holder and gets it (R7 2386e90b W1)
#   5. a held-out role seat is still reported (the note touches no pane)
#   6. the mark: WD_ROLE_LOGIN_MIN=2 alerts at 3 min; the cnf reader reads the
#      repo cnf (5) and SPL_CNF, and falls back to 5
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
FL="$TEST_DIR/fixtures/fleet-lease"
T0=1800000000   # 2027-01-15T08:00:00Z
S="$T/spool"; D="$S/dispatch"; LC="$T/lc"
mkdir -p "$T/bin" "$T/proc" "$T/tmux" "$D" "$S/peer" "$LC"
printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_USER=%s\nSPOOL_BOX_TAG=box1\nSPOOL_DESK_BOX=box1\n' "$(id -un)" "$(id -un)" > "$S/box.env"
printf '#!/usr/bin/env bash\ncat "%s/ps"\n' "$T" > "$T/bin/ps"
cat > "$T/bin/tmux" <<'STUB'
#!/usr/bin/env bash
P="$T/tmux/panes"; cmd="$1"; shift; tgt="" esc=0
while [ $# -gt 0 ]; do case "$1" in -t) tgt="$2"; shift 2 ;; -e) esc=1; shift ;; -F) shift 2 ;; -a|-p) shift ;; *) shift ;; esac; done
case "$cmd" in
  list-panes) cat "$P" ;;
  capture-pane) [ -f "$T/tmux/screen.$tgt" ] || exit 1; cat "$T/tmux/screen.$tgt"
    if [ "$esc" = 1 ]; then printf '────────\n❯ \n────────\n'; fi ;;
esac
STUB
printf '#!/usr/bin/env bash\necho "send $*" >> "%s/sent"\n' "$T" > "$T/bin/send"
printf '#!/usr/bin/env bash\necho "takeover $ID" >> "%s/takeovers"\n' "$T" > "$T/bin/takeover"
printf '#!/usr/bin/env bash\ncat "%s/tr.$1" 2>/dev/null\n' "$T" > "$T/bin/tr"
chmod +x "$T/bin/"*
export T

PANE=%1; PID=4051
reset_box() {  # ID [HOLDER]
  ID="$1"
  rm -rf "$D" "$S"/c-* "$T/sent" "$T/takeovers" "$T/proc" "$LC" "$S/registry.tsv"
  mkdir -p "$D" "$T/proc/$PID" "$LC" "$S/$ID/inbox"
  printf '%s %s\n' "${2:-c-001@box1}" "$T0" > "$D/lease"
  printf '%s\t5001\t$1\t%s@box1 a seat\tsh\t@1\n' "$PANE" "$ID" > "$T/tmux/panes"
  printf '5001 1 3600 sh\n%s 5001 3600 claude\n' "$PID" > "$T/ps"
  printf 'SPOOL_AGENT_ID=%s\0' "$ID" > "$T/proc/$PID/environ"
  on_login
  printf '%s ok\n' "$T0" > "$LC/probe"; wd "$T0" >/dev/null; LAST=0
}
on_login() { cp "$FL/login-expired-2026-10-05.pane" "$T/tmux/screen.$PANE"; cp "$FL/login-expired.jsonl" "$T/tr.$PID"; }
off_login() { printf 'working\n' > "$T/tmux/screen.$PANE"; cp "$FL/good-turn.jsonl" "$T/tr.$PID"; }
wd() {
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" SPOOL_BOX_ENV="$S/box.env" LEASE_PROC_ROOT="$T/proc" \
    LOGIN_STATE_DIR="$LC" WD_PS_CMD="$T/bin/ps" ROTATE_TMUX="$T/bin/tmux" WD_SEND="$T/bin/send" WD_TAKEOVER_CMD="$T/bin/takeover" \
    LEASE_TRANSCRIPT_CMD="$T/bin/tr" LEASE_NOW="$1" WD_TICKS=1 WD_TICK=100 DRY_RUN=0 bash -c '
    set -E; trap "echo ERR-TRAP: \$BASH_COMMAND; exit 9" ERR
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-watchdog.func.sh"
    do_spl_watchdog' 2>&1 | tee -a "$T/all.out"
}
# upto <s after T0>: one tick every 30 s from the last one, a fresh probe each
# (a clock jump past 3 ticks is a resume, and its grace acts on nothing)
upto() {
  local t="$LAST"
  while (( t < $1 )); do
    t=$(( t + 30 > $1 ? $1 : t + 30 ))
    printf '%s ok\n' "$((T0 + t))" > "$LC/probe"; wd "$((T0 + t))" >/dev/null
  done
  LAST="$1"
}
n_sent() { grep -cF -- "$1" "$T/sent" 2>/dev/null || true; }
ALERT='kind=login, role seat'
CLOCK() { echo "$D/wd/$ID.ep.S2.role_since"; }

# 1. a role seat: the episode clock starts at the confirming tick (T0 + 30)
reset_box c-002; upto 30
[[ "$(cat "$(CLOCK)" 2>/dev/null)" == "$((T0 + 30))" ]] && pass "1. the confirming tick starts the episode clock" || fail "1. clock: $(cat "$(CLOCK)" 2>&1)"
upto 270
[[ "$(n_sent "$ALERT")" == 0 ]] && pass "1. 4 min on the login screen: no alert" || fail "1. 4 min: $(cat "$T/sent")"
upto 330
[[ "$(n_sent "$ALERT")" == 0 ]] && pass "1. exactly 5 min: no alert (over 5 fires)" || fail "1. 5 min: $(cat "$T/sent")"
upto 360
if [[ "$(n_sent "$ALERT")" == 1 && "$(n_sent "--to c-001@box1 --kind note --task wd-c-002")" == 1 ]] &&
   grep "$ALERT" "$T/sent" | grep -F "c-002 on box box1" | grep -F "for 5 min 30 s" | grep -F "Pane %1:" | grep -i "login" >/dev/null; then
  pass "1. 5 min 30 s: ONE alert to the dispatch holder naming seat, box, minutes and pane line"
else fail "1. 5.5 min: $(cat "$T/sent" 2>/dev/null)"; fi
grep "$ALERT" "$T/sent" | sed 's/^/  ALERT LINE: /'
grep -qE 'HIT S2 kind=login .* -> role: rolealert; lc( |$)' "$T/all.out" && pass "1. the verdict stays one line: role part, then the SPL-5153 part" ||
  fail "1. verdict line: $(grep -m2 'HIT S2' "$T/all.out")"
upto 450
[[ "$(n_sent "$ALERT")" == 1 ]] && pass "1. 7 min: once per episode, no second alert" || fail "1. repeat: $(cat "$T/sent")"

# 2. a lane: today's path, no alert
reset_box c-951; upto 30; upto 390; upto 450
if [[ "$(n_sent "$ALERT")" == 0 && "$(n_sent "--to c-001@box1")" == 0 && "$(n_sent "login-check is on it")" == 1 ]]; then
  pass "2. a lane 7 min on the login screen: no holder alert, its login-check note unchanged"
else fail "2. lane: $(cat "$T/sent" 2>/dev/null)"; fi
[[ ! -e "$(CLOCK)" ]] && pass "2. a lane keeps no role clock" || fail "2. lane clock exists"

# 3. recovery ends the episode; the next one starts its own clock
reset_box c-003; upto 30; upto 390
off_login; upto 420; upto 450
[[ ! -e "$(CLOCK)" ]] && pass "3. off the login screen: the episode clock is gone" || fail "3. clock kept: $(cat "$(CLOCK)")"
on_login; upto 480; upto 510; upto 750
[[ "$(n_sent "$ALERT")" == 1 ]] && pass "3. a new episode, 4 min: no alert yet" || fail "3. early: $(cat "$T/sent")"
upto 900
[[ "$(n_sent "$ALERT")" == 2 ]] && pass "3. the new episode past 5 min: its own ONE alert" || fail "3. second episode: $(cat "$T/sent")"

# 4. the holder is the stuck seat: the orchestrator gets it
reset_box c-002 c-002@box1; upto 30; upto 360
if [[ "$(n_sent "$ALERT")" == 1 ]] && grep "$ALERT" "$T/sent" | grep -F -- "--to orchestrator" >/dev/null; then
  pass "4. the holder is the stuck seat: the alert goes to the orchestrator"
else fail "4. self-holder: $(cat "$T/sent" 2>/dev/null)"; fi
reset_box c-003 c-003@box2; upto 30; upto 360
if [[ "$(n_sent "$ALERT")" == 1 && "$(n_sent "--to c-003@box2 --kind note --task wd-c-003")" == 1 ]]; then
  pass "4. the same id holds the lease on another box: the alert goes to that holder"
else fail "4. cross-box holder: $(cat "$T/sent" 2>/dev/null)"; fi

# 5. held out: still reported
reset_box c-002; mkdir -p "$S/c-002/lifetime"; echo "test hold" > "$S/c-002/lifetime/heldout"; upto 30; upto 390
[[ "$(n_sent "$ALERT")" == 1 ]] && pass "5. a held-out role seat is still reported" || fail "5. heldout: $(cat "$T/sent" 2>/dev/null)"

# 6. the mark (spl-wd-role-login.func.sh)
reset_box c-002; export WD_ROLE_LOGIN_MIN=2; upto 30; upto 210
unset WD_ROLE_LOGIN_MIN
[[ "$(n_sent "$ALERT")" == 1 ]] && grep -qF "over the 2 min mark" "$T/sent" && pass "6. WD_ROLE_LOGIN_MIN=2: alert at 3 min" || fail "6. mark 2: $(cat "$T/sent" 2>/dev/null)"
mn() { env "$@" PROJ_PATH="$PROJ_ROOT" bash -c 'source "$PROJ_PATH/src/bash/run/spl-wd-role-login.func.sh"; spl_wd_role_login_min_cnf'; }
if command -v yq >/dev/null; then
  [[ "$(mn)" == 5 ]] && pass "6. the repo cnf says 5" || fail "6. repo cnf: $(mn)"
  printf 'env:\n  box:\n    login_check:\n      role_seat_alert_min: 9\n' > "$T/c.yaml"
  [[ "$(mn SPL_CNF="$T/c.yaml")" == 9 ]] && pass "6. SPL_CNF is read" || fail "6. SPL_CNF: $(mn SPL_CNF="$T/c.yaml")"
fi
[[ "$(mn SPL_CNF="$T/none.yaml")" == 5 ]] && pass "6. no cnf: 5" || fail "6. no cnf: $(mn SPL_CNF="$T/none.yaml")"

grep -q ERR-TRAP "$T/all.out" && fail "no tick may fire ./run's ERR trap: $(grep -m3 ERR-TRAP "$T/all.out")"

echo "wd-role-seat-login-alert: $fails failure(s)"
exit $(( fails > 0 ))
