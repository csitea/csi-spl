#!/bin/bash
# A queued row's brief from the hub (SPL-8520, the hub half of SPL-8503).
#
# do_spl_spawn_enqueue queues a SPAWN_PLACE ask with its brief's Issue: key
# and the brief itself, put as a hub blob (`spool ask queue --issue SPL-n
# --brief <file>`, rdb 0403: the row's brief_sha). The hub lets ANY box of the
# fleet read that blob while an ask names it. The placer moves between boxes
# about every 30 min, and before this every placer not on the enqueuing box
# was blind to the row's brief (measured on deb, n=47: all 47 queued rows had
# writer_box=sat and none of their briefs was in deb's briefs dir): it held
# them (spl_spawn_place_away_hold) and the PRIO-01 exemption could not read
# them. spl_spawn_brief_fetch runs at the start of a placer tick and copies
# each missing brief into this box's briefs dir, so every existing read
# (spl_spawn_place_brief_r) finds it. SPAWN_BRIEF_FETCH=0 turns it off.

# spl_spawn_brief_fetch ROWS: for each queued or acked row of ROWS
# (spl_spawn_q_rows) with a placement and a brief_sha whose brief is not
# here, writes <briefs dir>/<slug>.md (mode 0660) from the hub blob once its
# sha256 is the row's brief_sha. A blob that does not come or does not match
# is one WARN line, and the row stays as it was (held as before). Always 0.
spl_spawn_brief_fetch() {  # ROWS
  [[ "${SPAWN_BRIEF_FETCH:-1}" != 0 ]] || return 0
  local d="${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}" id slug sha wb why
  while IFS=$'\t' read -r id slug sha wb; do
    [[ "$slug" =~ ^[a-z0-9][a-z0-9._-]{0,63}$ && "$sha" =~ ^[0-9a-f]{64}$ ]] || continue
    spl_spawn_place_brief_r "$slug"; [[ -z "$REPLY" ]] || continue
    if why="$(spl_spawn_brief_fetch_one "$sha" "$d/$slug.md")"; then
      do_log "INFO ask ${id:0:8}: its brief $slug.md came from the hub (blob ${sha:0:12}, queued on ${wb:-?})" >&2
    else
      do_log "WARN ask ${id:0:8}: its brief $slug.md is not here and the hub blob ${sha:0:12} did not come: $why" >&2
    fi
  done < <(jq -r '.[]? | select((.state == "queued" or .state == "acked") and (.placement // "") != "" and (.brief_sha // "") != "")
    | [.ask_id, (.placement | sub("^[^:]*:"; "")), .brief_sha, (.writer_box // "")] | @tsv' <<<"$1" 2>/dev/null)
  return 0
}

# spl_spawn_brief_fetch_one SHA DEST: the blob SHA from the hub into DEST,
# written only when its bytes hash to SHA (never a partial or foreign file).
# On failure prints why and returns 1.
spl_spawn_brief_fetch_one() {  # SHA DEST
  local tmp got
  mkdir -p "$(dirname "$2")" 2>/dev/null
  tmp="$(mktemp "$2.fetch.XXXXXX" 2>/dev/null)" || { echo "the briefs dir $(dirname "$2") is not writable"; return 1; }
  if ! spl_spawn_brief_get "$1" >"$tmp" 2>/dev/null; then
    rm -f "$tmp"; echo "the hub read failed (an old hub, or no ask names it)"; return 1
  fi
  got="$(sha256sum "$tmp" | cut -d' ' -f1)"
  if [[ "$got" != "$1" ]]; then
    rm -f "$tmp"; echo "the bytes hash to ${got:0:12}, not the row's brief_sha"; return 1
  fi
  chmod 0660 "$tmp" && mv -f "$tmp" "$2"
}

# spl_spawn_brief_get SHA: the blob's bytes on stdout, read through the desk
# (`spool hub-get-file`, the file read door) as the desk user.
# SPAWN_BRIEF_FETCH_CMD <sha> is the tests' seam.
spl_spawn_brief_get() {  # SHA
  if [[ -n "${SPAWN_BRIEF_FETCH_CMD:-}" ]]; then "$SPAWN_BRIEF_FETCH_CMD" "$1"; return; fi
  spl_lane_desk_spool "${ASKS_TIMEOUT:-30}" hub-get-file --file-id "$1" >/dev/null || return 1
  "${LANE_DESK_AS[@]+"${LANE_DESK_AS[@]}"}" cat "$LANE_DESK_DIR/spool/files/$1"
}
