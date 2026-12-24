#!/bin/bash
#------------------------------------------------------------------------------
# @description Standing reviewer seats and two parallel reviewers on high-risk
# @description paths (spec 206 F12, SPL-8329; owner HUM-10, poll 66cf1766
# @description answer A: "Standing reviewer seats (one per box, keep their
# @description lanes' re-reviews) AND two parallel reviewers for the
# @description high-risk paths"). Two cnf switches, each on its own:
# @description   env.box.review_standing.enabled (REVIEW_STANDING=on|off)
# @description   env.box.review_standing.pair_high_risk (REVIEW_PAIR=on|off)
# @description Both off: the placer launches every review seat as before
# @description (spl_review_standing_take returns 1 before it reads or
# @description writes anything).
# @description The placer (spl_spawn_place_launch) calls
# @description spl_review_standing_take for a logged review seat row:
# @description   1. the seats: $SPOOL_ROOT/dispatch/review-standing.conf,
# @description      one `<id>@<box> <vendor>` line each (box-local, as
# @description      lease.conf); a seat the placer launches from a
# @description      `review-standing` slug is added there by the placer
# @description   2. a seat of the row's vendor (the dispatcher's cross-vendor
# @description      pick is kept; a seat whose id letter is an author's is
# @description      never taken) that holds an unreleased round of one of
# @description      the brief's authors keeps it, busy or not (a delta
# @description      review); else a free one; none: the row launches a
# @description      fresh single-use seat as before (SPL-8240 holds for it)
# @description   3. a high-risk change (tier high or a `pair` path of
# @description      csi-spl-cnf/csi-spl/risk-tiers.yaml, on the diff of the
# @description      brief's review/ branch head from master) needs two seats:
# @description      both briefs get a `Pair:` section naming the sha, the
# @description      second is dispatch/briefs/<slug>-p2[-reviewer].md (behind
# @description      the first row's hand-<box>- pin, SPL-9380), read by
# @description      a second standing seat or a queued overflow row.
# @description      A half of the SPL-8408 split (a `Review-Half:` line) gets
# @description      no pair: the split already is its two seats (SPL-8830).
# @description      review-go's sibling WAIT (rc 10) then needs both PASS.
# @description      Each seat sends its line to the author and the holder at
# @description      once (owner msg 0ef12839); do_spl_review_go runs
# @description      spl_review_pair_merge, which sends each author ONE
# @description      send-back with both lines once both are in and one is FAIL;
# @description      an author it cannot reach (retired, gone) is tried once
# @description      and the holder gets the lines to re-staff (SPL-8896)
# @description   4. a handed review is one task message to the seat (the
# @description      brief's path, the authors, the sha, its earlier rounds)
# @description      and one busy row in $SPOOL_ROOT/dispatch/review-standing.tsv;
# @description      the ask is closed `placed: <seat>` as a launch closes it
# @description Seats of every box (SPL-8367; c-576 msgs da552566, 5fab0d21):
# @description the seats are the conf's lines plus the live lanes of the hub
# @description lane map whose branch is <id>-hand-<box>-review-standing, so a
# @description lease move to another box still sees every seat. A seat on the
# @description holder's box is picked first. A seat on another box gets the
# @description round's brief inline (a `bytes= sha256=` line, then the text;
# @description a brief over REVIEW_STANDING_INLINE_MAX bytes, default 49152,
# @description under the hub's 64 KiB body, is not handed: its row launches);
# @description it saves it with `brief`, which refuses a truncated copy and
# @description tells the holder. Each hand-off asks the seat for an ACK at
# @description once; the placer's sweep (each take) sets busy -> verdict when
# @description the seat's review line is in the spool of the holder that
# @description handed the round (its row's 8th field, so a lease move to
# @description another id of this box re-queues no ACKed round), re-queues a
# @description round the seat REFUSED (a cut brief) at once (busy ->
# @description refused, the seat stays free), and re-queues a round with
# @description neither ACK nor verdict after
# @description env.box.review_standing.hand_timeout_min (20) as a fresh seat
# @description (busy -> lost); that seat is not free until a message of it
# @description reaches the holder again. The busy rows are the holder box's:
# @description a lease move to another box loses them (at worst one seat
# @description handed twice within REVIEW_STANDING_BUSY_MIN, one delta review
# @description done in full). A seat that ACKs and then dies keeps its round
# @description open until REVIEW_STANDING_BUSY_MIN frees the seat. The pair
# @description merge runs where the pair file and the holder's spool are.
# @description This action, by hand or by the seat:
# @description   list     the seats, each `free` or `busy <slug>`, the switches
# @description   done     the seat sent its verdict on SLUG: busy -> verdict
# @description   release  AUTHOR landed (do_spl_accepted_close): its rows
# @description            -> released; the seat stays (no ACCEPTED, no exit)
# @description   add      SEAT (`<id>@<box>`) VENDOR into the conf
# @description   brief    the seat saves the inline brief of SLUG from its
# @description            REVIEW message (bytes and sha256 checked)
# @description   sweep    the holder's sweep of its busy rows by hand (the
# @description            placer runs it on each review row it takes)
# @description   up       queue one standing seat for BOX (VENDOR, default
# @description            claude): the template brief
# @description            assets/spl-review-standing/standing-brief.md as
# @description            dispatch/briefs/hand-<box>-review-standing.md
# @description Dry run unless DRY_RUN=0 for done, release, add, sweep and up
# @description (the placer's own sweep runs live).
# @param REVIEW_STANDING_CMD (optional) - list (default), done, release, add, brief, sweep or up
# @param REVIEW_STANDING_SEAT (optional) - <id>@<box>; done and add need it
# @param REVIEW_STANDING_SLUG (optional) - the review slug; done and brief need it
# @param REVIEW_STANDING_LANES_CMD (optional, tests) - prints the lane map's JSON ({lanes: [...]}) instead of do_spl_lane_map
# @param REVIEW_STANDING_HAND_MIN (optional) - minutes a handed round waits for the seat's ACK or verdict, default cnf env.box.review_standing.hand_timeout_min, else 20
# @param REVIEW_STANDING_AUTHOR (optional) - the author id; release needs it
# @param AGENT_ID (optional) - the id `up` acts as; default the caller's own agent window, else (a box job only) the lease seat; any other caller is refused
# @param REVIEW_STANDING_VENDOR (optional) - the seat's vendor; add needs it, up defaults to claude
# @param REVIEW_STANDING_BOX (optional) - the box of the seat; up needs it
# @param REVIEW_STANDING_TOPIC (optional) - the seat's discussion uuid; up needs it
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_review_standing
# @example REVIEW_STANDING_CMD=up REVIEW_STANDING_BOX=boxa REVIEW_STANDING_TOPIC=<topic uuid> ./run -a do_spl_review_standing
# @example DRY_RUN=0 REVIEW_STANDING_CMD=done REVIEW_STANDING_SEAT=c-900@boxa REVIEW_STANDING_SLUG=c003-x-reviewer ./run -a do_spl_review_standing
#------------------------------------------------------------------------------
do_spl_review_standing() {
  [[ -n "${SPOOL_ROOT:-}" ]] || source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
  [[ "${DRY_RUN:-1}" =~ ^[01]$ ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  case "${REVIEW_STANDING_CMD:-list}" in
    list) spl_review_standing_list ;;
    done) spl_review_standing_set seat "${REVIEW_STANDING_SEAT:-}" "${REVIEW_STANDING_SLUG:-}" busy verdict ;;
    release) spl_review_standing_set author "${REVIEW_STANDING_AUTHOR:-}" '' 'busy|verdict' released ;;
    add) spl_review_standing_add "${REVIEW_STANDING_SEAT:-}" "${REVIEW_STANDING_VENDOR:-}" ;;
    brief) spl_review_standing_brief_save "${AGENT_ID:-}" "${REVIEW_STANDING_SLUG:-}" ;;
    sweep) REVIEW_STANDING_HOLDER="${AGENT_ID:-${LEASE_ORCH:-$(spl_role_seat 1)}}"; spl_review_standing_sweep "$REVIEW_STANDING_HOLDER" "$([[ "${DRY_RUN:-1}" == 0 ]] || echo plan)" ;;
    up) spl_review_standing_up "$(spl_review_standing_actor)" "${REVIEW_STANDING_BOX:-}" "${REVIEW_STANDING_VENDOR:-claude}" "${REVIEW_STANDING_TOPIC:-}" ;;
    *) do_log "FATAL REVIEW_STANDING_CMD must be list, done, release, add, brief, sweep or up, got '${REVIEW_STANDING_CMD}'"; return 1 ;;
  esac
}

spl_review_standing_conf() { printf '%s' "${REVIEW_STANDING_CONF:-$SPOOL_ROOT/dispatch/review-standing.conf}"; }
spl_review_standing_tsv() { printf '%s' "${REVIEW_STANDING_TSV:-$SPOOL_ROOT/dispatch/review-standing.tsv}"; }
spl_review_pairs_tsv() { printf '%s' "${REVIEW_PAIRS_TSV:-$SPOOL_ROOT/dispatch/review-pairs.tsv}"; }

# on | off: the env value, else the cnf key (true = on), else off.
spl_review_standing_cnf_switch() {  # ENV-VALUE KEY
  local cnf v
  [[ -n "$1" ]] && { printf '%s' "$1"; return 0; }
  cnf="${REVIEW_STANDING_CNF:-${APP_PATH:-}/csi-spl-cnf/csi-spl/all.env.yaml}"
  v="$(yq -r ".env.box.review_standing.$2 // false" "$cnf" 2>/dev/null)"
  if [[ "$v" == true ]]; then printf on; else printf off; fi
}
spl_review_standing_switch() { spl_review_standing_cnf_switch "${REVIEW_STANDING:-}" enabled; }
spl_review_pair_switch() { spl_review_standing_cnf_switch "${REVIEW_PAIR:-}" pair_high_risk; }

# The seats, `<id>@<box> <vendor>` per line, each once: the conf's lines
# (comments and junk skipped), then the hub's (spl_review_standing_hub_seats).
spl_review_standing_seats() {
  local f; f="$(spl_review_standing_conf)"
  { [[ -r "$f" ]] && grep -E '^[acgmq]-[0-9]{3}@[A-Za-z0-9._-]+ +[a-z]+ *$' "$f" | tr -s ' ' | sed 's/ *$//'
    spl_review_standing_hub_seats; } | awk '!seen[$1]++'
}

# The standing seats of every box from the hub lane map: a live lane whose
# branch is <id>-hand-<box>-review-standing, its vendor by its id letter.
# Read once per shell (a placer tick). The map can miss a live lane (then a
# fresh seat launches) or list a dead one (the hand-off timeout re-queues).
spl_review_standing_hub_seats() {
  if [[ -z "${REVIEW_STANDING_HUB_SEATS+x}" ]]; then
    local out
    if [[ -n "${REVIEW_STANDING_LANES_CMD:-}" ]]; then
      # shellcheck disable=SC2086 # a command line, split on purpose
      out="$($REVIEW_STANDING_LANES_CMD 2>/dev/null)"
    elif [[ "${SPOOL_TEST:-}" == 1 ]]; then
      out=""  # a test never reads the live lane map
    else
      out="$(LANE_FORMAT=json LANE_ALL=1 timeout "${SPAWN_SHARE_TIMEOUT:-90}" bash "$PROJ_PATH/run" -a do_spl_lane_map 2>/dev/null | grep -E '^\{' | tail -1)"
    fi
    REVIEW_STANDING_HUB_SEATS="$(jq -r '.lanes[]? | select(.state == "live" and ((.branch // "") | test("^[acgmq]-[0-9]{3}-hand-[A-Za-z0-9._-]+-review-standing$")))
      | "\(.agent_id)@\(.agent_box)"' <<<"$out" 2>/dev/null)"
  fi
  local s
  while read -r s; do
    [[ "$s" =~ ^[acgmq]-[0-9]{3}@[A-Za-z0-9._-]+$ ]] && printf '%s %s\n' "$s" "$(spl_kind_of_agent_id "${s%@*}")"
  done <<<"$REVIEW_STANDING_HUB_SEATS"
}

# The box this placer runs on: a seat here reads the brief by its path, a
# seat elsewhere gets it inline.
spl_review_standing_box() {
  local here="${REVIEW_STANDING_HERE:-${ASKS_BOX:-}}"
  [[ -n "$here" ]] || here="$(spl_desk_box_default 2>/dev/null)"
  printf '%s' "$here"
}
# Every seat, this box's first (the brief needs no copy there).
spl_review_standing_fleet() {
  spl_review_standing_seats | awk -v h="$(spl_review_standing_box)" '{ b = $1; sub(/^[^@]*@/, "", b) } b == h { print; next } { far[++n] = $0 } END { for (i = 1; i <= n; i++) print far[i] }'
}

# The brief's authors as <id>@<box>, space-separated: the box the brief
# names for the id (`a-300@boxz`), else this box. Ids repeat across boxes,
# so a bare id could send a send-back, or match a sticky row, of another
# box's lane (R7 W2 on 0b76412ead).
spl_review_standing_authors() {  # BRIEF
  local here id q out=""
  here="$(spl_review_standing_box)"
  while read -r id; do
    [[ -n "$id" ]] || continue
    q="$(grep -oE "\b${id}@[A-Za-z0-9._-]*[A-Za-z0-9]" "$1" 2>/dev/null | sed -n 1p)"
    [[ -n "$q" ]] || q="$id${here:+@$here}"
    out+="${out:+ }$q"
  done < <(spl_spawn_place_authors "$1" | cut -f2)
  printf '%s' "$out"
}

# The awk function that reads an author field as <id>@<box>: a bare id (a
# row written before the box was kept) is this box's.
spl_review_standing_awk_q() {
  printf '%s' 'function q(x) { return (x ~ /@/ || h == "") ? x : x "@" h }'
}

# 0 when SEAT has a busy row younger than REVIEW_STANDING_BUSY_MIN (90): an
# older one is taken as lost (the seat restarted mid-review), so the seat is
# free again; its earlier rounds still make it sticky.
spl_review_standing_busy() {  # SEAT
  local cut=$(( $(date +%s) - ${REVIEW_STANDING_BUSY_MIN:-90} * 60 ))
  awk -F'\t' -v s="$1" -v c="$cut" '$2 == s && $7 == "busy" && $1 >= c { f = 1 } END { exit !f }' "$(spl_review_standing_tsv)" 2>/dev/null
}

# The seats that hold an unreleased round of one of AUTHORS (space-separated
# ids), oldest first, each once.
spl_review_standing_sticky() {  # AUTHORS
  awk -F'\t' -v a=" $1 " -v h="$(spl_review_standing_box)" "$(spl_review_standing_awk_q)"' $7 != "released" && index(a, " " q($3) " ") && !seen[$2]++ { print $2 }' "$(spl_review_standing_tsv)" 2>/dev/null
}

# Up to N seats for a review of AUTHORS by VENDOR, one per line: the sticky
# seats first (busy or not), then the free ones. A seat of another vendor,
# not in the conf, or whose id letter is an author's, is never picked.
spl_review_standing_pick() {  # VENDOR AUTHORS N
  local s v seats got=() letters="" a
  seats="$(spl_review_standing_fleet)"
  for a in $2; do letters+="${a:0:1}"; done
  while read -r s; do
    [[ -n "$s" ]] || continue
    v="$(awk -v s="$s" '$1 == s { print $2 }' <<<"$seats")"
    [[ "$v" == "$1" && "$letters" != *"${s:0:1}"* ]] && ! spl_review_standing_lost "$s" && got+=("$s")
  done < <(spl_review_standing_sticky "$2")
  while read -r s v; do
    (( ${#got[@]} < $3 )) || break
    [[ -n "$s" && "$v" == "$1" && "$letters" != *"${s:0:1}"* ]] || continue
    [[ " ${got[*]} " == *" $s "* ]] && continue
    spl_review_standing_busy "$s" || spl_review_standing_lost "$s" || got+=("$s")
  done <<<"$seats"
  (( ${#got[@]} == 0 )) || printf '%s\n' "${got[@]:0:$3}"
}

# The head sha of the brief's review branch (its first `review/...` or
# `wip/...` ref), fetched; else the brief's first 40-hex sha; else nothing.
spl_review_standing_sha() {  # BRIEF
  local repo="${REVIEW_STANDING_REPO:-$APP_PATH}" ref sha=""
  ref="$(grep -oE '\b(review|wip)/[A-Za-z0-9._/-]*[A-Za-z0-9]' "$1" 2>/dev/null | sed -n 1p)"
  if [[ -n "$ref" ]]; then
    timeout "${REVIEW_STANDING_FETCH_S:-60}" git -C "$repo" fetch -q origin "+refs/heads/$ref:refs/remotes/origin/$ref" 2>/dev/null
    sha="$(git -C "$repo" rev-parse -q --verify "origin/$ref^{commit}" 2>/dev/null)"
  fi
  [[ -n "$sha" ]] || sha="$(grep -oE '\b[0-9a-f]{40}\b' "$1" 2>/dev/null | sed -n 1p)"
  printf '%s' "$sha"
}

# 0 when the change at SHA gets two reviewers: its tier is high, or it touches
# a `pair` path (the hub store; the land, push, rebase and train code) of the
# one path list, csi-spl-cnf/csi-spl/risk-tiers.yaml (spl-risk-tier.func.sh,
# spec 208 section 3.3). The diff is from the merge base with origin master,
# fetched now: a stale one counts what landed since as part of the change. A
# fetch that fails or a change that cannot be read is two reviewers too,
# never one by accident.
spl_review_high_risk() {  # SHA
  local files repo="${REVIEW_STANDING_REPO:-$APP_PATH}"
  [[ -n "$1" ]] || return 1
  declare -F spl_risk_pair >/dev/null || source "$PROJ_PATH/src/bash/run/spl-risk-tier.func.sh"
  timeout "${REVIEW_STANDING_FETCH_S:-60}" git -C "$repo" fetch -q origin "+refs/heads/master:refs/remotes/origin/master" 2>/dev/null ||
    { do_log "WARN the fetch of origin master failed: the risk of ${1:0:12} is not read, two reviewers" >&2; return 0; }
  files="$(spl_risk_files "$repo" "$1")" || { do_log "WARN the change of ${1:0:12} cannot be read: two reviewers" >&2; return 0; }
  spl_risk_pair <<<"$files"
}

# 0 when BRIEF is one half of the SPL-8408 two-seat split (a `Review-Half:
# CODE|TESTS` line, written by do_spl_review_split): the split already is the
# change's two seats, so the F12 pair adds none to it (SPL-8830: SPL-8761 got
# four R7 seats, a -p2 on each half).
spl_review_split_half() {  # BRIEF
  grep -qE '^Review-Half:[[:space:]]*(CODE|TESTS)([^A-Za-z]|$)' "$1" 2>/dev/null
}

# The pair's second slug: <base>-p2-reviewer for a -reviewer slug, else
# <slug>-p2; with BOX (the first row's pin) behind hand-<box>-, so the second
# seat starts there too (SPL-9380). The queue takes 64 characters (rdb 0180):
# a longer one has its base cut and 6 hex of the whole slug's sha1 put in, so
# the pin and the -p2 end stay and two rows never share a second slug.
spl_review_pair_slug() {  # SLUG [BOX]
  local pre="${2:+hand-$2-}" base="$1" end=-p2 h
  [[ "$1" != *-reviewer ]] || base="${1%-reviewer}" end=-p2-reviewer
  if (( ${#pre} + ${#base} + ${#end} > 64 )); then
    h="$(printf '%s' "$1" | sha1sum | cut -c1-6)"
    base="${base:0:64 - ${#pre} - ${#end} - 7}-$h"
  fi
  printf '%s' "$pre$base$end"
}

# The hand pin of ROW, which the placer cut from SLUG before the launch
# (spl_spawn_place_slug): PAIR_BOX = the pinned box, PAIR_FIRST = the row's
# own slug, pin included. No pin: "" and SLUG, in a home placer's tick too
# (SPAWN_PLACE_ONLY_BOX is that placer's box, not the row's pin).
spl_review_pair_pin() {  # ROW SLUG
  local place
  PAIR_BOX="" PAIR_FIRST="$2"
  place="$(jq -r '.placement // "" | sub("^[^:]*:"; "")' <<<"$1")"
  declare -F spl_spawn_place_pin_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  SPAWN_PLACE_ONLY_BOX="" spl_spawn_place_pin_r "$place"
  [[ -z "$REPLY" || "$PIN_SLUG" != "$2" ]] || PAIR_BOX="$REPLY" PAIR_FIRST="$place"
}

# The Pair: section both briefs of a pair carry: the sha (review-go's sibling
# lookup greps it), the other brief, and where the verdict goes.
# The issue-scope rule (owner HUM-10 msgs 534dfb1e, 9678eb75: "reviewers must
# review the changes within the scope of the issues", "this must be
# emphasized into their prompts"). Its words have one home, SPL-8346's
# assets/seed-review-scope.txt via spool_review_scope_rule; this prints them
# for the standing seat's prompt top, each REVIEW hand-off and the Pair section.
spl_review_scope_rule() {
  declare -F spool_review_scope_rule >/dev/null || source "$PROJ_PATH/src/bash/features/spawn-agents/lib/review-scope.inc.sh"
  spool_review_scope_rule && printf '\n'
}

spl_review_pair_section() {  # SLUG P2SLUG SHA
  printf '\n## Pair: two parallel reviewers (spec 206 F12, high-risk paths)\n\n'
  spl_review_scope_rule; printf '\n'
  printf 'Pair: %s + %s on %s\n\n' "$1" "$2" "$3"
  printf 'Two seats review this same sha in parallel; GO needs both PASS. Send\n'
  printf 'your review line to the author AND the dispatch lease holder at once\n'
  printf '(owner HUM-10 msg 0ef12839: a FAIL reaches the author at the same\n'
  printf 'moment; the holder still decides the GO). Once both lines are in, the\n'
  printf 'author also gets one send-back that holds both verdicts.\n'
}

# Add the Pair section to BRIEF once, write the -p2 brief (its copy) and
# record the pair. Prints the -p2 brief's path.
spl_review_pair_briefs() {  # SLUG BRIEF SHA AUTHORS P2SLUG
  local p2="$5" out pf
  out="$(dirname "$2")/$p2.md"; pf="$(spl_review_pairs_tsv)"
  grep -qF "Pair: $1 + $p2 on $3" "$2" 2>/dev/null || spl_review_pair_section "$1" "$p2" "$3" >>"$2" || return 1
  # the -p2 brief names its own seat: a byte copy is the first brief to
  # review-go, which then waits for no sibling (R7 W1 on 0b76412ead)
  [[ -s "$out" ]] || { cp "$2" "$out" && printf '\nThis brief: %s, the second seat of the pair (the first: %s).\n' "$p2" "$1" >>"$out"; } || return 1
  mkdir -p "$(dirname "$pf")"
  awk -F'\t' -v s="$3" -v a="$1" '$3 == s && $4 == a { f = 1 } END { exit !f }' "$pf" 2>/dev/null ||
    printf '%s\t%s\t%s\t%s\t%s\topen\n' "$(date +%s)" "${4// /,}" "$3" "$1" "$p2" >>"$pf"
  printf '%s' "$out"
}

# The task message that hands SEAT the review of SLUG, and its busy row.
spl_review_standing_hand() {  # HOLDER SEAT SLUG BRIEF AUTHORS SHA
  local send="${SPAWN_QUEUE_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}" tsv earlier body rc=0
  tsv="$(spl_review_standing_tsv)"
  earlier="$(awk -F'\t' -v s="$2" -v a=" $5 " -v h="$(spl_review_standing_box)" "$(spl_review_standing_awk_q)"' $2 == s && $7 != "released" && index(a, " " q($3) " ") { printf "%s%s (%s)", sep, $5, $4; sep = ", " }' "$tsv" 2>/dev/null)"
  local far=0 path="$4"
  [[ "${2#*@}" == "$(spl_review_standing_box)" ]] || { far=1; path="dispatch/briefs/${3}.md on your box (save it first, below)"; }
  body="REVIEW ${3} (standing reviewer seat, spec 206 F12): $(spl_review_scope_rule) Your brief for this round is ${path}; read it whole and review as it says. Author(s): ${5}. Head: ${6:-as the brief names it}. First send the holder ${1} one line on this task: ACK REVIEW ${3} (no ACK or verdict in $(spl_review_standing_hand_min) min and the round goes to a fresh seat)."
  [[ -z "$earlier" ]] || body+=" You reviewed these authors before: ${earlier}. This is a delta review: re-check each earlier finding first, then the commits since the sha you reviewed."
  body+=" Your review line names this exact head sha and its ran: part passes do_spl_review_line_check, as for any R7. Then mark it done: DRY_RUN=0 REVIEW_STANDING_CMD=done REVIEW_STANDING_SEAT=${2} REVIEW_STANDING_SLUG=${3} ./run -a do_spl_review_standing. Never /exit-clean on a verdict: a standing seat stays."
  if (( far )); then
    body+=" This brief is a file of the holder's box, so it follows inline. Save it from csi-spl-orc: REVIEW_STANDING_CMD=brief REVIEW_STANDING_SLUG=${3} ./run -a do_spl_review_standing; it checks the bytes and sha256 below and, when they differ, refuses and tells the holder: then do not review."
    body+=$'\n'"$(spl_review_standing_brief_block "$4")" || { do_log "WARN review $3: the brief $4 cannot be read, or is over REVIEW_STANDING_INLINE_MAX bytes, too big to send inline: not handed to $2"; return 1; }
  fi
  bash "$send" --from "${1%@*}" --to "$2" --kind task --task "review-$3" --body "$body" >/dev/null 2>&1 || rc=$?
  (( rc == 0 )) || { do_log "WARN review $3 was not handed to standing seat $2 (send rc $rc)"; return 1; }
  mkdir -p "$(dirname "$tsv")"
  # under the table's lock: `done` and `release` rewrite it (R7 N4)
  {
    flock -w 30 9 || do_log "WARN $tsv.lock: no lock in 30 s, writing anyway"
    # the 8th field: the holder that handed it, whose spool gets the ACK (R7 W3)
    local a; for a in $5; do printf '%s\t%s\t%s\t%s\t%s\t%s\tbusy\t%s\n' "$(date +%s)" "$2" "$a" "${6:0:12}" "$3" "$4" "$1" >>"$tsv"; done
    [[ -n "$5" ]] || printf '%s\t%s\t-\t%s\t%s\t%s\tbusy\t%s\n' "$(date +%s)" "$2" "${6:0:12}" "$3" "$4" "$1" >>"$tsv"
  } 9>>"$tsv.lock"
  do_log "INFO review $3 handed to standing seat $2${earlier:+ (delta: $earlier)}"
}

# The id `up` acts as: AGENT_ID, else the caller's own proven pane id
# (spl_asks_proven_id), else, for a box job (cron) only, the lease's orch
# seat; anything else proves no id and gets none. The enqueue sends its
# queued note --from it, and spool-send.sh refuses any id but the caller's
# own (exit 10): c-003 ran `up` on sat with no AGENT_ID, it acted as c-001
# and its note was never sent (SPL-8367). A detached shell fell back to the
# lease seat too and queued its row under that seat's name (R7 W1).
spl_review_standing_actor() {
  [[ -z "${AGENT_ID:-}" ]] || { printf '%s' "$AGENT_ID"; return 0; }
  declare -F spl_asks_proven_id >/dev/null || source "$PROJ_PATH/src/bash/run/spl-asks-open.func.sh"
  local id; id="$(spl_asks_proven_id)"
  [[ -n "$id" ]] && { printf '%s' "$id"; return 0; }
  spl_review_standing_caller_is_job && printf '%s' "${LEASE_ORCH:-$(spl_role_seat 1)}"
  return 0
}

# 0 when this caller is a box job (send_caller_proof says `job`), the one
# caller spool-send.sh lets send as any id. Under SPOOL_TEST=1 only the seam
# (SPOOL_FROM_GUARD_PROC) is read, as spl_asks_proven_id does.
spl_review_standing_caller_is_job() {
  local mode=real id
  if [[ "${SPOOL_TEST:-}" == 1 ]]; then
    [[ -n "${SPOOL_FROM_GUARD_PROC:-}" ]] || return 1
    mode=seam
  fi
  declare -F send_caller_proof >/dev/null ||
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-caller.inc.sh" || return 1
  read -r id _ < <(send_caller_proof "$mode" 2>/dev/null)
  [[ "$id" == job ]]
}

# The hub settings (LANE_FLEET, the desk) the put below needs. The placer has
# them from its own spl_asks_init; `up` by hand had none and died on
# LANE_FLEET, then on LANE_DESK_DIR, with its brief written and no ask put
# (SPL-8367). Settled here, before `up` writes anything.
spl_review_standing_hub_init() {
  [[ "${LANE_MODE:-}" == hub && -n "${LANE_FLEET:-}" ]] && return 0
  declare -F spl_asks_init >/dev/null || source "$PROJ_PATH/src/bash/run/spl-asks-open.func.sh"
  declare -F spl_spawn_q_init >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-queue.func.sh"
  spl_spawn_q_init
}

# One queued row of its own: an ask (a stable id from KEY) put on the hub,
# then enqueued as VENDOR:SLUG. REVIEW_PAIR_ENQUEUE_CMD replaces both (tests).
spl_review_standing_enqueue() {  # HOLDER CLASS TOPIC VENDOR SLUG KEY SUMMARY
  local h id out
  h="$(printf '%s' "$6" | sha1sum | cut -c1-32)"
  id="${h:0:8}-${h:8:4}-5${h:13:3}-a${h:17:3}-${h:20:12}"
  if [[ -n "${REVIEW_PAIR_ENQUEUE_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    ASK_ID="$id" SPAWN_CLASS="$2" SPAWN_PLACE="$4:$5" ASK_BY="$1" $REVIEW_PAIR_ENQUEUE_CMD; return $?
  fi
  spl_review_standing_hub_init || { do_log "WARN $5: no fleet hub settings on this machine: not queued"; return 1; }
  out="$(spl_asks_hub put --fleet "$LANE_FLEET" --id "$id" --kind task --role orch --from "$1" \
    ${3:+--topic "$3"} ${ASK_DISCUSSION:+--discussion "$ASK_DISCUSSION"} --summary "$7" 2>&1)" ||
    { do_log "WARN $5: the hub did not take the ask: $(tail -1 <<<"$out" | cut -c1-200)"; return 1; }
  ASK_ID="$id" SPAWN_CLASS="$2" SPAWN_PLACE="$4:$5" ASK_BY="$1" SPAWN_URGENT=0 SPAWN_BYPASS='' \
    do_spl_spawn_enqueue || { do_log "WARN $5: the enqueue failed"; return 1; }
}

# The pair's second seat as an overflow row, placed by the vendor the
# dispatcher picked for the first.
spl_review_pair_enqueue() {  # HOLDER ROW VENDOR P2SLUG SHA
  spl_review_standing_enqueue "$1" "$(jq -r '.class // "feature"' <<<"$2")" "$(jq -r '.topic // ""' <<<"$2")" \
    "$3" "$4" "review-pair:$4:$5" "R7 pair seat (spec 206 F12, high-risk paths): $4 on ${5:0:12}"
}

# `up`: one standing seat for BOX, by VENDOR: its brief (the template) as
# dispatch/briefs/hand-<box>-review-standing.md, queued pinned to that box.
# The placer adds the launched seat to the conf (spl_review_standing_launched).
spl_review_standing_up() {  # HOLDER BOX VENDOR TOPIC
  local dir="${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}" slug tpl uuid='^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
  slug="hand-$2-review-standing"; tpl="$PROJ_PATH/src/bash/run/assets/spl-review-standing/standing-brief.md"
  [[ "$2" =~ ^[A-Za-z0-9._-]+$ && "$3" =~ ^[a-z]+$ && "$4" =~ $uuid ]] ||
    { do_log "FATAL up needs REVIEW_STANDING_BOX, REVIEW_STANDING_VENDOR and REVIEW_STANDING_TOPIC (a topic uuid), got '$2' '$3' '$4'"; return 1; }
  [[ -n "$1" ]] ||
    { do_log "FATAL up: this caller proves no agent id (no AGENT_ID, no agent window, not a box job): set AGENT_ID=<your id>; no brief written, nothing queued"; return 1; }
  if [[ "${DRY_RUN:-1}" != 0 ]]; then do_log "PLAN would write $dir/$slug.md and queue $3:$slug from $1"; return 0; fi
  [[ -n "${REVIEW_PAIR_ENQUEUE_CMD:-}" ]] || spl_review_standing_hub_init ||
    { do_log "WARN no fleet hub settings on this machine: $dir/$slug.md not written, not queued"; return 1; }
  mkdir -p "$dir" && sed -e "s/<BOX>/$2/g" -e "s/<TOPIC>/$4/g" "$tpl" | awk -v r="$(spl_review_scope_rule)" '$0 == "<SCOPE-RULE>" { print r; next } 1' >"$dir/$slug.md" && [[ -s "$dir/$slug.md" ]] ||
    { do_log "WARN the brief $dir/$slug.md was not written: not queued"; return 1; }
  # the topic is its discussion: the queue ranks a row by its discussion's
  # priority, and without one `up` sat at priority 3 behind ~25 rows (SPL-8367)
  SPAWN_ENQUEUE_TOLD=''
  ASK_DISCUSSION="$4" spl_review_standing_enqueue "$1" feature "$4" "$3" "$slug" "review-standing:$2:$3" \
    "Standing R7 review seat on $2 (spec 206 F12, SPL-8329)" || return 1
  [[ "$SPAWN_ENQUEUE_TOLD" != 0 ]] ||
    { do_log "WARN $3:$slug is queued, but its queued note to $1 was NOT delivered (see the WARN above): not OK"; return 1; }
}

# The placer's hook for one logged review seat row (spl_spawn_place_launch).
# 0: the review went to standing seat(s) and the ask is closed, launch
# nothing. 1: launch as before (both switches off returns here at once; a
# pair's second seat may have been queued).
spl_review_standing_take() {  # HOLDER ROW VENDOR SLUG BRIEF
  local std pair need=1 sha="" authors p2="" p2b="" seats=() id PAIR_BOX PAIR_FIRST
  std="$(spl_review_standing_switch)"; pair="$(spl_review_pair_switch)"
  [[ "$std" == on || "$pair" == on ]] || return 1
  [[ "$4" != *review-standing ]] || return 1  # the standing seat's own row launches
  REVIEW_STANDING_HOLDER="$1"; spl_review_standing_sweep "$1"
  spl_review_pair_pin "$2" "$4"
  # a round a standing seat dropped or refused (re-queued by the sweep) launches fresh
  ! awk -F'\t' -v g="$4" -v first="$PAIR_FIRST" '($5 == g || $5 == first) && ($7 == "lost" || $7 == "refused") { f = 1 } END { exit !f }' "$(spl_review_standing_tsv)" 2>/dev/null || return 1
  authors="$(spl_review_standing_authors "$5")"
  sha="$(spl_review_standing_sha "$5")"
  [[ -n "$sha" || "$pair" != on ]] || do_log "WARN review $4: no head sha (no review/ branch to fetch, no 40-hex sha in $5): the high-risk check cannot run, one seat (R7 N2)"
  if [[ "$pair" == on ]] && spl_review_split_half "$5"; then
    do_log "INFO review $4 is one half of the SPL-8408 split: the split is its pair, no F12 -p2 seat"
  elif [[ "$pair" == on && "$4" != *-p2-reviewer && "$4" != *-p2 ]] && spl_review_high_risk "$sha"; then
    need=2; p2="$(spl_review_pair_slug "$4" "$PAIR_BOX")"
    p2b="$(spl_review_pair_briefs "$PAIR_FIRST" "$5" "$sha" "$authors" "$p2")" || { do_log "WARN ask of $4: the pair brief was not written: one seat"; need=1; }
    do_log "INFO review $4 touches the high-risk paths at ${sha:0:12}: two parallel reviewers ($PAIR_FIRST + $p2)"
  fi
  [[ "$std" == on ]] && mapfile -t seats < <(spl_review_standing_pick "$3" "$authors" "$need")
  if (( need == 2 )); then
    # a pinned pair's second round goes to a standing seat of that box only (SPL-9380)
    if (( ${#seats[@]} >= 2 )) && [[ -z "$PAIR_BOX" || "${seats[1]#*@}" == "$PAIR_BOX" ]]; then spl_review_standing_hand "$1" "${seats[1]}" "$p2" "$p2b" "$authors" "$sha" || spl_review_pair_enqueue "$1" "$2" "$3" "$p2" "$sha"
    else spl_review_pair_enqueue "$1" "$2" "$3" "$p2" "$sha"; fi
  fi
  (( ${#seats[@]} >= 1 )) || return 1
  spl_review_standing_hand "$1" "${seats[0]}" "$4" "$5" "$authors" "$sha" || return 1
  id="$(jq -r '.ask_id' <<<"$2")"
  spl_spawn_placed_close "$id" "$1" "${seats[0]}"
  declare -F spl_review_notify_placed >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-review-notify.func.sh"
  spl_review_notify_placed "$1" "${seats[0]}" "$4" "$5"
  return 0
}

# The inline copy of BRIEF for a seat on another box: a check line, the
# text, an end line. The seat's `brief` command reads it back. A brief over
# REVIEW_STANDING_INLINE_MAX bytes (default 49152, under the hub's 64 KiB
# message body) is rc 1: a 2 MiB one failed the send (rc 126, R7 N1).
spl_review_standing_brief_block() {  # BRIEF
  [[ -r "$1" ]] || return 1
  (( $(wc -c <"$1") <= ${REVIEW_STANDING_INLINE_MAX:-49152} )) || return 1
  printf -- '----- brief bytes=%s sha256=%s -----\n' "$(wc -c <"$1" | tr -d ' ')" "$(sha256sum "$1" | cut -c1-64)"
  cat -- "$1"
  printf -- '\n----- end brief -----'
}

# `brief`: the seat SEAT writes the inline brief of SLUG (its newest REVIEW
# message on task review-<slug>) to its dispatch/briefs/<slug>.md. Bytes or
# sha256 not as the check line says (a cut message): nothing written, the
# holder told, rc 1.
spl_review_standing_brief_save() {  # SEAT SLUG
  local dir="${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}" got why send="${SPAWN_QUEUE_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  [[ "${1%@*}" =~ ^[acgmq]-[0-9]{3}$ && "$2" =~ ^[A-Za-z0-9._-]+$ ]] ||
    { do_log "FATAL brief needs AGENT_ID (the seat) and REVIEW_STANDING_SLUG, got '$1' '$2'"; return 1; }
  mkdir -p "$dir" || return 1
  got="$(python3 - "$SPOOL_ROOT/${1%@*}" "review-$2" "$dir/$2.md" <<'EOF_PY'
import glob, hashlib, json, os, re, sys
d, task, out = sys.argv[1:4]
msgs = []
for f in glob.glob(os.path.join(d, "inbox", "*.json")) + glob.glob(os.path.join(d, "archive", "*.json")):
    try:
        m = json.load(open(f))
    except (OSError, ValueError):
        continue
    if m.get("task_id") == task and "----- brief bytes=" in str(m.get("body", "")):
        msgs.append((str(m.get("ts", "")), m))
if not msgs:
    print("none\tno REVIEW message with an inline brief on task " + task); sys.exit(0)
m = sorted(msgs, key=lambda x: x[0])[-1][1]
body = str(m["body"])
r = re.search(r"----- brief bytes=(\d+) sha256=([0-9a-f]{64}) -----\n", body)
end = body.rfind("\n----- end brief -----")
frm = str(m.get("from", ""))
if not r or end < r.end():
    print("cut\t" + frm + "\tthe end line is missing"); sys.exit(0)
text = body[r.end():end].encode()
want_n, want_h = int(r.group(1)), r.group(2)
got_h = hashlib.sha256(text).hexdigest()
if len(text) != want_n or got_h != want_h:
    print("cut\t%s\tgot %d bytes sha256 %s, the check line says %d bytes sha256 %s" % (frm, len(text), got_h[:12], want_n, want_h[:12])); sys.exit(0)
open(out, "wb").write(text)
print("ok\t" + frm)
EOF_PY
)" || return 1
  case "${got%%$'\t'*}" in
    ok) do_log "OK the brief of $2 is $dir/$2.md (bytes and sha256 as sent)"; return 0 ;;
    none) do_log "FATAL ${got#*$'\t'}"; return 1 ;;
  esac
  why="${got#*$'\t'}"; why="${why#*$'\t'}"
  do_log "FATAL the inline brief of $2 arrived cut ($why): not saved, do not review"
  bash "$send" --from "${1%@*}" --to "$(cut -f2 <<<"$got")" --kind note --task "review-$2" \
    --body "REFUSED REVIEW $2: the inline brief arrived cut ($why); not reviewed. Hand it again or to a fresh seat." >/dev/null 2>&1 ||
    do_log "WARN the holder was not told (send failed)"
  return 1
}

# Minutes a handed round waits for the seat's ACK or verdict.
spl_review_standing_hand_min() {
  local v="${REVIEW_STANDING_HAND_MIN:-}" cnf
  if [[ -z "$v" ]]; then
    cnf="${REVIEW_STANDING_CNF:-${APP_PATH:-}/csi-spl-cnf/csi-spl/all.env.yaml}"
    v="$(yq -r '.env.box.review_standing.hand_timeout_min // ""' "$cnf" 2>/dev/null)"
  fi
  [[ "$v" =~ ^[1-9][0-9]*$ ]] || v=20
  printf '%s' "$v"
}

# What the holder HOLDER heard from SEAT since SINCE (epoch) in its inbox and
# archive: `verdict` (a review line of the seat on SHA12), `refused` (its
# `REFUSED REVIEW <SLUG>` note: a cut inline brief, R7 W1), `ack` (any other
# message of the seat on task review-<SLUG>, or any at all when SLUG is
# empty), else nothing.
spl_review_standing_heard() {  # HOLDER SEAT SLUG SHA12 SINCE
  python3 - "$SPOOL_ROOT/${1%@*}" "${2%@*}" "$3" "$4" "$5" <<'EOF_PY'
import calendar, glob, json, os, re, sys, time
d, seat, slug, sha, since = sys.argv[1:6]
best, refused = "", False
for f in glob.glob(os.path.join(d, "inbox", "*.json")) + glob.glob(os.path.join(d, "archive", "*.json")):
    try:
        m = json.load(open(f))
        ts = calendar.timegm(time.strptime(str(m.get("ts", ""))[:19], "%Y-%m-%dT%H:%M:%S"))
    except (OSError, ValueError):
        continue
    if str(m.get("from", "")).split("@")[0] != seat or ts < int(since):
        continue
    body = str(m.get("body", ""))
    if sha and re.search(r"review: " + re.escape(seat) + r"(@\S+)? [a-z]+ (PASS|FAIL) " + re.escape(sha), body):
        print("verdict"); sys.exit(0)
    if slug and m.get("task_id") == "review-" + slug and body.startswith("REFUSED REVIEW " + slug + ":"):
        refused = True
    elif not slug or m.get("task_id") == "review-" + slug:
        best = "ack"
print("refused" if refused else best)
EOF_PY
}

# 0 when SEAT's newest row is `lost` and the holder heard nothing from it
# since: a seat that dropped a round is not free until it speaks again.
spl_review_standing_lost() {  # SEAT
  local row
  row="$(awk -F'\t' -v s="$1" '$2 == s { r = $1 "\t" $7 } END { print r }' "$(spl_review_standing_tsv)" 2>/dev/null)"
  [[ "${row#*$'\t'}" == lost ]] || return 1
  [[ -z "$(spl_review_standing_heard "${REVIEW_STANDING_HOLDER:-}" "$1" '' '' "${row%%$'\t'*}")" ]]
}

# The placer's sweep of its busy rows. Each row is read in the spool of the
# holder that handed it (its 8th field; an older row: HOLDER), so a lease
# move to another id of this box re-queues no ACKed round (R7 W3). A verdict
# sets busy -> verdict; the seat's REFUSED note (a cut brief) re-queues the
# round at once, busy -> refused, the seat free (R7 W1); no ACK and no
# verdict after the hand-off minutes re-queues it as a fresh seat (the
# seat's vendor), busy -> lost, its time the mark's. A failed re-queue
# leaves the row busy for the next sweep. MODE plan (a by-hand sweep with
# no DRY_RUN=0, R7 W2): PLAN lines only, nothing put, queued or rewritten.
spl_review_standing_sweep() {  # HOLDER [MODE]
  local tsv now lim ts seat sha slug brief by heard topic why to
  tsv="$(spl_review_standing_tsv)"; [[ -s "$tsv" ]] || return 0
  now="$(date +%s)"; lim=$(( $(spl_review_standing_hand_min) * 60 ))
  # \x1f, not tab: tab is IFS whitespace, so a round with no head sha (an
  # empty 4th field) would shift slug into sha and re-queue an ACKed round (R7 W1, r2)
  while IFS=$'\x1f' read -r ts seat sha slug brief by; do
    heard="$(spl_review_standing_heard "${by:-$1}" "$seat" "$slug" "$sha" "$ts")"
    if [[ "$heard" == verdict ]]; then
      if [[ "${2:-}" == plan ]]; then do_log "PLAN would set review $slug of $seat busy -> verdict"; continue; fi
      DRY_RUN=0 spl_review_standing_set seat "$seat" "$slug" busy verdict >/dev/null 2>&1; continue
    fi
    if [[ "$heard" == refused ]]; then
      why="refused it (the inline brief arrived cut)"; to=refused
    elif [[ -z "$heard" ]] && (( now - ts >= lim )); then
      why="gave no ACK or verdict in $((lim / 60)) min"; to=lost
    else continue
    fi
    if [[ "${2:-}" == plan ]]; then do_log "PLAN would re-queue review $slug: standing seat $seat $why (busy -> $to)"; continue; fi
    topic="$(grep -m1 -oE '^Topic: *[0-9a-f-]{36}' "$brief" 2>/dev/null | grep -oE '[0-9a-f-]{36}$')"
    spl_review_standing_enqueue "$1" feature "$topic" "$(spl_kind_of_agent_id "${seat%@*}")" "$slug" "review-requeue:$slug:$sha:$ts" \
      "R7 seat $slug re-queued: standing seat $seat $why" || continue
    spl_review_standing_mark_lost "$seat" "$slug" "$now" "$to"
    if [[ "$to" == lost ]]; then do_log "WARN review $slug: standing seat $seat $why: re-queued as a fresh seat, $seat not free until it speaks"
    else do_log "WARN review $slug: standing seat $seat $why: re-queued as a fresh seat, $seat stays free"; fi
  done < <(awk -F'\t' '$7 == "busy" && !seen[$2 FS $5]++ { print $1 "\x1f" $2 "\x1f" $4 "\x1f" $5 "\x1f" $6 "\x1f" $8 }' "$tsv")
}

spl_review_standing_mark_lost() {  # SEAT SLUG NOW [STATE lost|refused]
  local tsv; tsv="$(spl_review_standing_tsv)"
  {
    flock -w 30 9 || do_log "WARN $tsv.lock: no lock in 30 s, rewriting anyway"
    awk -F'\t' -v OFS='\t' -v s="$1" -v g="$2" -v t="$3" -v to="${4:-lost}" '$2 == s && $5 == g && $7 == "busy" { $1 = t; $7 = to } { print }' "$tsv" >"$tsv.new" &&
      cat "$tsv.new" >"$tsv" && rm -f "$tsv.new"
  } 9>>"$tsv.lock"
}

# After a launch: a seat placed from a review-standing slug joins the conf.
# The hand-<box>- pin is cut by the placer's own parse (spl_spawn_place_pin_r,
# known boxes longest first), so a box with a dash is cut whole (SPL-8419:
# hand-<a>-<b>-review-standing was cut at the first dash and never joined).
spl_review_standing_launched() {  # SLUG AGENT VENDOR
  local bare
  declare -F spl_spawn_place_pin_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  spl_spawn_place_pin_r "$1"; bare="$PIN_SLUG"
  [[ "$bare" =~ ^review-standing(-[A-Za-z0-9._-]+)?$ ]] || return 0
  DRY_RUN=0 spl_review_standing_add "$2" "$3"
}

spl_review_standing_add() {  # SEAT VENDOR
  local f; f="$(spl_review_standing_conf)"
  [[ "$1" =~ ^[acgmq]-[0-9]{3}@[A-Za-z0-9._-]+$ && "$2" =~ ^[a-z]+$ ]] ||
    { do_log "FATAL add needs REVIEW_STANDING_SEAT=<id>@<box> and REVIEW_STANDING_VENDOR, got '$1' '$2'"; return 1; }
  if grep -qE "^$1 " "$f" 2>/dev/null; then do_log "INFO standing seat $1 is in $f already"; return 0; fi
  [[ "${DRY_RUN:-1}" == 0 ]] || { do_log "PLAN would add standing seat $1 ($2) to $f"; return 0; }
  mkdir -p "$(dirname "$f")" && printf '%s %s\n' "$1" "$2" >>"$f" && do_log "OK standing seat $1 ($2) added to $f"
}

# Move the rows matching (seat SEAT and slug SLUG) or (author AUTHOR) in a
# state of FROM (a regex) to TO.
spl_review_standing_set() {  # seat|author KEY SLUG FROM TO
  local tsv n h; tsv="$(spl_review_standing_tsv)"; h="$(spl_review_standing_box)"
  [[ -n "$2" && ( "$1" == author || -n "$3" ) ]] ||
    { do_log "FATAL ${REVIEW_STANDING_CMD:-set} needs REVIEW_STANDING_SEAT and REVIEW_STANDING_SLUG (done) or REVIEW_STANDING_AUTHOR (release)"; return 1; }
  local prog
  prog="$(spl_review_standing_awk_q)"' { hit = ($7 ~ "^(" from ")$") && ((k == "seat" && $2 == key && $5 == slug) || (k == "author" && q($3) == q(key))) }'
  n="$(awk -F'\t' -v k="$1" -v key="$2" -v slug="$3" -v from="$4" -v h="$h" "$prog hit { n++ } END { print n + 0 }" "$tsv" 2>/dev/null)"
  [[ "${DRY_RUN:-1}" == 0 ]] || { do_log "PLAN would set ${n:-0} row(s) of $1 $2${3:+ $3} to $5"; return 0; }
  (( ${n:-0} > 0 )) || { do_log "INFO no $4 row of $1 $2${3:+ $3}"; return 0; }
  {
    flock -w 30 9 || do_log "WARN $tsv.lock: no lock in 30 s, rewriting anyway"
    awk -F'\t' -v OFS='\t' -v k="$1" -v key="$2" -v slug="$3" -v from="$4" -v to="$5" -v h="$h" "$prog hit { \$7 = to } { print }" "$tsv" >"$tsv.new" &&
      cat "$tsv.new" >"$tsv" && rm -f "$tsv.new"
  } 9>>"$tsv.lock"
  do_log "OK $n row(s) of $1 $2${3:+ $3} set to $5"
}

spl_review_standing_list() {
  local s v
  printf 'standing=%s pair_high_risk=%s conf=%s\n' "$(spl_review_standing_switch)" "$(spl_review_pair_switch)" "$(spl_review_standing_conf)"
  while read -r s v; do
    [[ -n "$s" ]] || continue
    if spl_review_standing_lost "$s"; then printf '%s %s lost\n' "$s" "$v"
    elif spl_review_standing_busy "$s"; then
      printf '%s %s busy %s\n' "$s" "$v" "$(awk -F'\t' -v s="$s" '$2 == s && $7 == "busy" { l = $5 } END { print l }' "$(spl_review_standing_tsv)")"
    else printf '%s %s free\n' "$s" "$v"; fi
  done < <(spl_review_standing_seats)
}

# Each open pair whose two verdict lines are in the holder's spool: one FAIL
# or more sends each author ONE send-back with both lines (kind result, task
# review-pair-<slug>); two PASS leave the GO to review-go. Marks the row
# merged / passed / undeliverable. Dry run unless DRY_RUN=0.
# Each author gets the send-back once (SPL-8896: a refused send to a retired
# author was re-sent every review-go tick, ~1 bounce a minute). The ledger
# <pairs tsv>.sends keeps one row per sha, slug and author: `sent`;
# `refused`, never tried again (spool-send.sh exit 14: retired on this box,
# 8: not live on the box named, 13: no box holds it, 2: a bad id); `retry`,
# any other exit, tried again after REVIEW_PAIR_RETRY_MIN minutes (10), at
# most REVIEW_PAIR_RETRY_MAX tries (3), then `refused`. Every author sent:
# the row is `merged`. One refused (and none waiting): the row is
# `undeliverable`, one WARN line names the author, and the holder gets one
# note with both lines (task review-pair-<slug>) to re-staff a takeover.
# One merge at a time: a run that finds <pairs tsv>.lock held skips.
spl_review_pair_merge() {  # HOLDER
  local pf authors sha s1 s2 st lines rows row out
  pf="$(spl_review_pairs_tsv)"; [[ -s "$pf" ]] || return 0
  exec 8>>"$pf.lock" || return 1
  flock -n 8 || { do_log "INFO another pair merge holds $pf.lock: skipped"; exec 8>&-; return 0; }
  mapfile -t rows <"$pf"  # a snapshot: spl_review_pair_mark rewrites the file
  for row in "${rows[@]}"; do
    IFS=$'\t' read -r _ authors sha s1 s2 st <<<"$row"
    [[ "$st" == open ]] || continue
    lines="$(spl_review_pair_lines "${1%@*}" "$sha")"
    (( $(grep -c . <<<"$lines") >= 2 )) || continue
    if ! grep -q ' FAIL ' <<<"$lines"; then spl_review_pair_mark "$sha" "$s1" passed; continue; fi
    if [[ "${DRY_RUN:-1}" != 0 ]]; then do_log "PLAN would send ${authors//,/ } one merged send-back for ${sha:0:12} ($s1 + $s2)"; continue; fi
    out="$(_spl_review_pair_send_all "$1" "$authors" "$sha" "$s1" "$s2" "$lines")"
    case "$out" in
      wait*) do_log "INFO pair $s1 + $s2 on ${sha:0:12}: a send-back waits for a retry (${out#wait})" ;;
      refused*) spl_review_pair_mark "$sha" "$s1" undeliverable
        do_log "WARN pair $s1 + $s2 on ${sha:0:12}: the send-back cannot reach${out#refused} (retired or gone): holder ${1%@*} must re-staff a takeover with both lines"
        _spl_review_pair_send "$1" "${1%@*}" note "$s1" "RE-STAFF ${sha}: the merged send-back of $s1 + $s2 could not reach${out#refused} (retired or gone; spl_review_pair_merge, SPL-8896). Place a takeover lane on that branch with both lines:
$lines" || do_log "WARN pair $s1 on ${sha:0:12}: the re-staff note to ${1%@*} was not sent either" ;;
      *) spl_review_pair_mark "$sha" "$s1" merged
        do_log "INFO pair $s1 + $s2 on ${sha:0:12}: merged send-back to ${authors//,/ }" ;;
    esac
  done
  exec 8>&-
}

# _spl_review_pair_send_all HOLDER AUTHORS SHA S1 S2 LINES: one send-back to
# each author the ledger has not settled; prints `sent`, `wait <authors>`
# (a retry is due later) or `refused <authors>` (refused and none waiting).
_spl_review_pair_send_all() {
  local a lst ltries lat rc tries now bad="" wt="" led
  local min="${REVIEW_PAIR_RETRY_MIN:-10}" max="${REVIEW_PAIR_RETRY_MAX:-3}"
  led="$(spl_review_pairs_tsv).sends"; now="$(date +%s)"
  for a in ${2//,/ }; do
    [[ "$a" == - ]] && continue
    read -r lst ltries lat < <(awk -F'\t' -v s="$3" -v l="$4" -v a="$a" '$1 == s && $2 == l && $3 == a { r = $4 " " $5 " " $6 } END { print (r == "" ? "none 0 0" : r) }' "$led" 2>/dev/null || echo none 0 0)
    case "$lst" in
      sent) continue ;;
      refused) bad+=" $a"; continue ;;
      retry) (( now - lat < min * 60 )) && { wt+=" $a"; continue; } ;;
    esac
    rc=0; _spl_review_pair_send "$1" "$a" result "$4" "SEND-BACK ${3} (two parallel reviewers, $4 + $5, merged; spec 206 F12): both verdicts are in; fix every finding of both, then READY again.
$6" || rc=$?
    tries=$(( ${ltries:-0} + 1 ))
    if (( rc == 0 )); then _spl_review_pair_ledger "$led" "$3" "$4" "$a" sent "$tries" "$now"
    elif [[ " 2 8 13 14 " == *" $rc "* ]] || (( tries >= max )); then
      _spl_review_pair_ledger "$led" "$3" "$4" "$a" refused "$tries" "$now"; bad+=" $a(exit $rc)"
    else _spl_review_pair_ledger "$led" "$3" "$4" "$a" retry "$tries" "$now"; wt+=" $a(exit $rc)"; fi
  done
  if [[ -n "$wt" ]]; then echo "wait$wt"; elif [[ -n "$bad" ]]; then echo "refused$bad"; else echo sent; fi
}

# _spl_review_pair_send HOLDER TO KIND SLUG BODY: one spool-send.sh; its exit.
_spl_review_pair_send() {
  local send="${SPAWN_QUEUE_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  bash "$send" --from "${1%@*}" --to "$2" --kind "$3" --task "review-pair-$4" --body "$5" >/dev/null 2>&1
}

# _spl_review_pair_ledger FILE SHA SLUG AUTHOR STATE TRIES EPOCH: one row per
# sha, slug and author (the caller holds the merge lock).
_spl_review_pair_ledger() {
  { awk -F'\t' -v s="$2" -v l="$3" -v a="$4" '!($1 == s && $2 == l && $3 == a)' "$1" 2>/dev/null
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$2" "$3" "$4" "$5" "$6" "$7"; } >"$1.new" && mv -f "$1.new" "$1"
}

# One review line per reviewer for SHA, from the holder's inbox and archive:
# the full line of a message whose sender is the line's reviewer, newest wins.
spl_review_pair_lines() {  # HOLDER SHA
  python3 - "$SPOOL_ROOT/$1" "$2" <<'EOF_PY'
import glob, json, os, re, sys
d, sha = sys.argv[1:3]
rx = re.compile(r"review: ([acgmq]-[0-9]{3})(@\S+)? [a-z]+ (PASS|FAIL) " + re.escape(sha) + r"\b.*")
got = {}
for f in glob.glob(os.path.join(d, "inbox", "*.json")) + glob.glob(os.path.join(d, "archive", "*.json")):
    try:
        m = json.load(open(f))
    except (OSError, ValueError):
        continue
    body, frm = str(m.get("body", "")), str(m.get("from", "")).split("@")[0]
    for line in body.splitlines():
        r = rx.search(line)
        if r and r.group(1) == frm:
            got[frm] = (str(m.get("ts", "")), r.group(0))
for _, (ts, line) in sorted(got.items(), key=lambda kv: kv[1][0]):
    print(line)
EOF_PY
}

spl_review_pair_mark() {  # SHA SLUG STATE
  local pf; pf="$(spl_review_pairs_tsv)"
  awk -F'\t' -v OFS='\t' -v s="$1" -v a="$2" -v to="$3" '$3 == s && $4 == a && $6 == "open" { $6 = to } { print }' "$pf" >"$pf.new" &&
    cat "$pf.new" >"$pf" && rm -f "$pf.new"
}
