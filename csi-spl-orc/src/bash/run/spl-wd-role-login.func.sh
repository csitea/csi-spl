#!/bin/bash
#------------------------------------------------------------------------------
# @description The watchdog's role-seat login alert (SPL-8390 row 3). A login
# @description does not heal by waiting, unlike a limit: on one box, in the
# @description night of 2026-12-17/18, two role seats sat about 5 h on /login.
# @description Called from spl_wd_s2_login (spl-watchdog.func.sh) for a ROLE
# @description seat (001-003, any vendor letter) on S2 kind=login; a lane keeps
# @description the SPL-5153 path alone. The first tick that confirms it writes
# @description the episode clock <WD_DIR>/<id>.ep.S2.role_since; the episode's
# @description end (spl_wd_episodes_end: the seat off the login screen)
# @description removes it. Past WD_ROLE_LOGIN_MIN minutes it sends ONE note per
# @description episode to the dispatch lease holder (spl_wd_dispatcher; the
# @description orchestrator when there is none or the holder is this seat on
# @description this box; the same id on another box is the holder),
# @description naming seat, box, minutes and the pane line. A held-out seat is
# @description still reported: the note touches no pane.
# @param WD_ROLE_LOGIN_MIN (optional) - minutes before the alert; default cnf env.box.login_check.role_seat_alert_min, else 5
# @param SPL_CNF (optional) - the cnf file read for that default (tests)
# @example spl_wd_s2_role_login c-002 "kind=login transcript: Login expired" %3 "$(date +%s)" "$ctx"
#------------------------------------------------------------------------------

# spl_wd_s2_role_login ID EV PANE NOW CTX: prints what was done (or why not).
spl_wd_s2_role_login() {
  local id="$1" ev="$2" pane="$3" now="$4" ctx="$5" f="$WD_DIR/$1.ep.S2.role_since" since to min
  min="${WD_ROLE_LOGIN_MIN:-$(spl_wd_role_login_min_cnf)}"
  [[ "$min" =~ ^[0-9]+$ ]] || { echo "WD_ROLE_LOGIN_MIN must be a whole number, got: '$min'"; return 0; }
  [[ -f "$f" ]] || echo "$now" > "$f"
  since="$(cat "$f" 2>/dev/null || true)"
  [[ "$since" =~ ^[0-9]+$ ]] && (( since <= now )) || { echo "$now" > "$f"; since="$now"; }
  (( now - since > min * 60 )) || { echo "login $(( (now - since) / 60 )) min, alert past $min"; return 0; }
  to="$(spl_wd_dispatcher)"
  # the stuck seat holds the lease only on THIS box; the same id on another box is another seat
  [[ "$to" == "${id%@*}" || "$to" == "${id%@*}@$ROTATE_BOX" || "$to" == "${id%@*}@${SPOOL_BOX_TAG:-}" ]] && to=orchestrator
  WD_GATE_NO_HELDOUT=1 spl_wd_once "$id" S2 rolealert "$now" "$ctx" spl_wd_send "$to" note "$id" \
    "WATCHDOG (093 S2 kind=login, role seat): $id on box $ROTATE_BOX has shown a login screen for $(( (now - since) / 60 )) min $(( (now - since) % 60 )) s (since $(date -u -d "@$since" +%FT%TZ)), over the $min min mark. Pane ${pane:-none}: ${ev#kind=login }. A login does not heal by waiting: a human runs /login in that pane, or the seat moves to another login. One alert per episode."
}

# spl_wd_role_login_min_cnf: cnf env.box.login_check.role_seat_alert_min of
# the org's all.env.yaml (SPL_CNF names another file), else 5.
spl_wd_role_login_min_cnf() {
  local cnf="${SPL_CNF:-}" oa v=""
  if [[ -z "$cnf" && "$(basename "${PROJ_PATH:-}")" =~ ^([a-z]+-[a-z]+)-orc$ ]]; then
    oa="${BASH_REMATCH[1]}" cnf="$(dirname "$PROJ_PATH")/$oa-cnf/$oa/all.env.yaml"
  fi
  [[ -r "$cnf" ]] && command -v yq >/dev/null && v="$(yq '.env.box.login_check.role_seat_alert_min // ""' "$cnf" 2>/dev/null)"
  [[ "$v" =~ ^[0-9]+$ ]] || v=5
  echo "$v"
}
