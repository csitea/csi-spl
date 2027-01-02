#!/bin/bash
#------------------------------------------------------------------------------
# The auto lander (spec 206 section 2.17, SPL-8655; owner HUM-10, t1 b3bde931
# msg 95ae7945, and order 67117faf: "the land train lands a PASS + GO"). The
# author of a reviewed change has exited by the time its GO is sent (READY,
# then /exit-clean), so a GO with no lander row waited for a dispatcher to
# write a `*-land.md` brief and queue it by hand (SPL-8608: GO 12-19 22:15Z,
# landed 12-20 08:38Z). do_spl_review_go calls spl_review_go_lander right after
# a GO it sent (its PASS row written), and it queues ONE lander row:
#   - a brief <slug>.md under SPAWN_PLACE_BRIEF_DIR (default <spool root>/
#     dispatch/briefs) from the author brief (Issue, Epic, Spec, Class,
#     Priority, Topic) and the review (reviewer, review msg, the
#     GO'd branch and sha, its merge base, commit count and stable patch-id);
#     slug <holder, no dash>-<issue, lower, no dash>-land-<sha 8>;
#   - its Discussion: line and the ask's ASK_DISCUSSION, the first of: the
#     author brief's `Discussion:`, the reviewer brief's `Discussion:` or
#     `Ask-Topic:`, the review task when it is a bare uuid (SPL-8939: the
#     enqueue refuses a lander whose `<task>-land` topic names no hub topic);
#   - a spawn ask (do_spl_ask_put, kind task, id uuid5 of the sha) queued
#     with do_spl_spawn_enqueue (SPAWN_PLACE=<vendor>:<slug>, the author's
#     class): the placer keeps PRIO-01, cordon, STOP, After: and its bands;
#   - one row `LANDER <ts> <review msg> <task> <author> <sha> <issue>
#     <patch-id> <slug> <ask id>` in automation.log, and a note to the holder.
# A lander the hub parked (its discussion is archived, spec 153 3.44) gets its
# LANDER row too: the ask is stored and the unarchive queues it, so a second
# lander of the sha would land it twice. The note says PARKED and what to do.
# It queues nothing (one `<ts> review-go <msg> action=lander-skip why=...` row)
# when the sha's commits are on origin/master (the sha is an ancestor, or each
# commit's patch-id or subject and files is there: _spl_review_go_landed_match),
# when a LANDER row names the sha or the patch-id, when a LANDER row of the
# same issue names a sha not yet on origin/master (a live or queued lander),
# or when a lander brief of the issue names the sha or a sha not on master:
# only a name `*<issue>-land.md` or `*<issue>-land-*.md` counts, never a
# `-reviewer` brief (_spl_lander_brief_sha, a hand-written one too), so a word
# after the key that only starts with land (`-lander-`, `-landing`) is none
# (SPL-9482: c002-spl9461-lander-release-line-reviewer.md skipped a lander).
# A row or brief of another sha counts only while its lander waits or runs
# (_spl_lander_state, SPL-10046); unread: why=lander-state-unread:<sha or
# brief>, nothing queued. And only when it lands the SAME change (SPL-10392,
# _spl_lander_same): the same review task (the row's 4th field, the brief's
# `Task: <task>-land`), a task that cannot be read, or another task on the
# same branch, the same patch-id or the same set of files (a takeover filed
# under a new task); the why then ends in that reason (`:same-files`). Another
# change of the issue (SPL-10288: one test file each) gets its own lander; two
# changes that share only some files both start, the second meets the
# conflict. A lander queued by hand writes no row: its brief counts (above).
# For a change the lost check found (_spl_lander_lost set, spec
# 206 section 2.18) only origin/master counts: that lander is gone; a second
# lander row gets the slug suffix -again, and a missing Issue: or Class: is
# read from the commit subject. A brief with no Issue:
# or Class: line, no discussion in any of the three (the hold names the
# `Discussion: <uuid>` line to add), a branch not on origin, or a failed put
# or enqueue: one hold
# note to the holder (queue it by hand) and `action=lander-failed`, never a
# second GO. REVIEW_GO_LANDER=0 turns it off. A dry run prints PLAN LANDER.
#------------------------------------------------------------------------------

# spl_review_go_lander <holder> <msg> <task> <author> <abox> <reviewer> <sha>
# <branch> <author brief> <log> <dry> [reviewer brief]: queue the lander of one
# GO, see above.
# Always 0: a lander that is not queued never undoes or repeats the GO.
spl_review_go_lander() {
  [[ "${REVIEW_GO_LANDER:-1}" == 0 ]] && return 0
  local holder="$1" mid="$2" task="$3" author="$4" abox="$5" rid="$6" sha="$7" branch="$8" abrief="$9" log="${10}" dry="${11}"
  local repo issue cls base k pid why slug again ask dir disc SPAWN_ENQUEUE_PARKED=""
  repo="$(_spl_review_go_repo)"
  issue="$(_spl_lander_field "$abrief" Issue 'SPL-[0-9]+')"
  cls="$(_spl_lander_field "$abrief" Class '(ci|refactor|bug|feature)')"
  [[ -z "${_spl_lander_lost:-}" ]] || _spl_lander_subject "$repo" "$sha"
  [[ -n "$issue" && -n "$cls" ]] ||
    { _spl_lander_fail "$holder" "$mid" "$log" "$dry" "the author brief ${abrief##*/} has no Issue: SPL-<n> or no Class: line"; return 0; }
  timeout 120 git -C "$repo" fetch --quiet origin master >/dev/null 2>&1
  git -C "$repo" cat-file -e "$sha^{commit}" 2>/dev/null || timeout 120 git -C "$repo" fetch --quiet origin "$branch" >/dev/null 2>&1
  base="$(git -C "$repo" merge-base refs/remotes/origin/master "$sha" 2>/dev/null)" ||
    { _spl_lander_fail "$holder" "$mid" "$log" "$dry" "${sha:0:12} is no commit here (branch ${branch:-none} not fetched)"; return 0; }
  k="$(git -C "$repo" rev-list --count "$base..$sha")"
  pid="$(git -C "$repo" diff "$base" "$sha" | git patch-id --stable | awk 'NR == 1 {print $1}')"
  why="$(_spl_lander_skip "$repo" "$sha" "$k" "$issue" "${pid:--}" "$log" "$task" "$branch")" &&
    { _spl_lander_skip_row "$mid" "$log" "$dry" "$sha" "$why"; return 0; }
  slug="${holder//-/}-$(tr '[:upper:]' '[:lower:]' <<<"${issue//-/}")-land-${sha:0:8}" again=""
  grep -qE "^LANDER ([^ ]+ ){4}$sha " "$log" 2>/dev/null && again="-again" # only a lost one comes here with a row
  slug+="$again"
  ask="$(python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spl-review-go-lander:" + sys.argv[1]))' "$sha$again")" || return 0
  dir="${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}"
  disc="$(_spl_lander_disc "$abrief" "${12:-}" "$task")" ||
    { _spl_lander_fail "$holder" "$mid" "$log" "$dry" "no discussion for the lander of $issue: add a 'Discussion: <uuid>' line (the hub topic) to the author brief $abrief, then queue it by hand (the reviewer brief ${12:-none} names none, review task $task is no uuid)"; return 0; }
  if [[ "$dry" == 1 ]]; then
    echo "PLAN LANDER $issue ${sha:0:12} (${k} commit(s), patch-id ${pid:0:16}): brief $dir/$slug.md, ask $ask, SPAWN_PLACE=${REVIEW_GO_LANDER_VENDOR:-claude}:$slug class $cls, discussion $disc"
    return 0
  fi
  if ! { mkdir -p "$dir" && _spl_lander_brief "$abrief" "$issue" "$task" "$author" "$abox" "$rid" "$mid" "$sha" "$branch" "$base" "$k" "$pid" "$slug" "$holder" "$disc" >"$dir/$slug.md.tmp.$$" &&
    mv -f "$dir/$slug.md.tmp.$$" "$dir/$slug.md"; }; then
    rm -f "$dir/$slug.md.tmp.$$"; _spl_lander_fail "$holder" "$mid" "$log" "$dry" "cannot write $dir/$slug.md"; return 0
  fi
  _spl_lander_queue "$disc" "$ask" "$slug" "$cls" "$issue" "$sha" "$task" "$holder" ||
    { _spl_lander_fail "$holder" "$mid" "$log" "$dry" "the lander $slug was not queued (ask $ask): queue it by hand"; return 0; }
  printf 'LANDER %s %s %s %s %s %s %s %s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$mid" "$task" "$author" "$sha" "$issue" "${pid:--}" "$slug" "$ask" >>"$log"
  if [[ -n "$SPAWN_ENQUEUE_PARKED" ]]; then _spl_lander_parked; return 0; fi
  _spl_lander_note "$holder" "LANDER queued for $issue ${sha:0:12} (GO by review msg $mid): brief $dir/$slug.md, ask $ask. Nothing to hand-queue.${_spl_lander_lost:+ Found by the lost GO check (SPL-9514): $_spl_lander_lost.}"
  do_log "OK msg $mid: lander $slug queued for $issue ${sha:0:12} (ask $ask)"
}

# _spl_lander_parked: the holder's note for a lander the hub parked (reads the
# locals of spl_review_go_lander).
_spl_lander_parked() {
  _spl_lander_note "$holder" "LANDER PARKED, not queued, for $issue ${sha:0:12} (GO by review msg $mid): $SPAWN_ENQUEUE_PARKED. Nothing lands it until you do one of two: (1) unarchive discussion $disc, the hub then queues it by itself; or (2) close the parked ask (ASK_ID=$ask ASK_STATE=declined ASK_REASON='queued by hand' ./run -a do_spl_ask_close) and queue the lander by hand as a new ask on a live discussion (brief $dir/$slug.md, change its Discussion: line).${_spl_lander_lost:+ Found by the lost GO check (SPL-9514): $_spl_lander_lost.}"
  do_log "WARN msg $mid: lander $slug PARKED for $issue ${sha:0:12} (ask $ask): $SPAWN_ENQUEUE_PARKED"
}

# _spl_lander_field <brief> <Name> <value regex>: the first `Name: <value>`
# line's value, empty when none.
_spl_lander_field() {
  sed -nE "s/^$2:[[:space:]]*($3)([^A-Za-z0-9_-].*)?\$/\\1/p" "$1" 2>/dev/null | sed -n 1p
}

# _spl_lander_subject <repo> <sha>: an empty issue or cls (the caller's locals)
# from the sha's commit subject: its SPL key; fix = bug, feat = feature, any
# other type = refactor.
_spl_lander_subject() {
  local s; s="$(git -C "$1" log -1 --format=%s "$2" 2>/dev/null)"
  [[ -n "$issue" || ! "$s" =~ SPL-[0-9]+ ]] || issue="${BASH_REMATCH[0]}"
  [[ -n "$cls" || -z "$s" ]] || case "$s" in fix*) cls=bug ;; feat*) cls=feature ;; *) cls=refactor ;; esac
}

# _spl_lander_brief_sha <file>: 0 and the head it lands when the file is a
# lander brief: no `-reviewer` brief, its first heading says LAND or its slug
# ends in -land[-<sha 8>], and it names a head (a 40-hex sha, else the slug's).
# A `*-land-train-*` brief is none (SPL-9450: a review brief of that name kept
# a GO'd change without its lander, 2026-12-25).
_spl_lander_brief_sha() {
  local n="${1##*/}" s rx='-land(-([0-9a-f]{8}))?(-again)?\.md$' slug=""
  [[ "$n" != *-reviewer.md ]] || return 1
  if [[ "$n" =~ $rx ]]; then slug="${BASH_REMATCH[2]:--}"; fi
  [[ -n "$slug" ]] || [[ "$(sed -n '/^#/{p;q;}' "$1")" =~ ^#+\ (Lane\ brief:\ )?LAND([^A-Za-z0-9_]|$) ]] || return 1
  s="$(grep -oE '\b[0-9a-f]{40}\b' "$1" | sed -n 1p)"
  s="${s:-${slug#-}}"
  [[ -n "$s" ]] && printf '%s\n' "$s"
}

# _spl_lander_disc <author brief> <reviewer brief> <task>: the lander's hub
# discussion, the first of: the author brief's `Discussion:` (a uuid or its
# 8-hex prefix), the reviewer brief's `Discussion:` or `Ask-Topic:`, the task
# when it is a bare uuid. rc 1 and nothing when none names one.
_spl_lander_disc() {
  local id='[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|[0-9a-f]{8}' d
  d="$(_spl_lander_field "$1" Discussion "$id")"
  [[ -n "$d" || -z "$2" ]] || d="$(_spl_lander_field "$2" Discussion "$id")"
  [[ -n "$d" || -z "$2" ]] || d="$(_spl_lander_field "$2" Ask-Topic "$id")"
  [[ -n "$d" || ! "$3" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || d="$3"
  [[ -n "$d" ]] && printf '%s\n' "$d"
}

# _spl_lander_landed <repo> <sha> <k> [<cache>]: 0 when the sha's k commits are
# on origin/master: an ancestor, or each by patch-id or subject and files. The
# cache file keeps master's side for the next call (SPL-10397). A no from a cache
# that holds no master (not written, broken) is asked again without it.
_spl_lander_landed() {
  git -C "$1" merge-base --is-ancestor "$2" refs/remotes/origin/master 2>/dev/null && return 0
  (( $3 > 0 )) || return 1
  _spl_review_go_landed_match "$1" "$2" "$3" "${4:-}" >/dev/null 2>&1 && return 0
  [[ -n "${4:-}" ]] && ! jq -es 'length == 1 and (.[0] | type == "array" and length == 2 and (.[0] | type == "array" and length > 0) and (.[1] | type == "object"))' "$4" >/dev/null 2>&1 && _spl_review_go_landed_match "$1" "$2" "$3" >/dev/null 2>&1
}

# _spl_lander_state <issue> <slug> <ask id|-> <epoch s of its row or brief>:
# the caller's state = `live`, `dead` or `unread`: the lander placed as <slug>
# (`hand-<box>-` cut; SPL-10046).
# live: its ask waits (any state but done, declined, dead) or its lane is live:
# the branch ends in the slug, or it is the agent of the ask's `placed: <id>@<box>`
# on this issue (an id is used again). unread: the asks or the lane map do not
# answer, it was placed under 1 h ago and has no lane row yet, or neither knows
# it; but the hub drops an ask 7 days after its close (AskClosedTTL), so one it
# does not know that is over 8 days old is dead. The caller's asks and lanes
# hold the two reads (those of _spl_review_go_never_placed and _not_live).
_spl_lander_state() {
  local s; s="$(_spl_review_go_bare "$2")"
  [[ -n "$asks" ]] || asks="$(spl_asks_init >/dev/null 2>&1 && spl_asks_hub_list 2>/dev/null)" || asks=unread
  [[ -n "$lanes" ]] || lanes="$(_spl_review_go_lanes 2>/dev/null)" || lanes=unread
  state="$(printf '%s\n' "${asks:=unread}" "${lanes:=unread}" | TZ=UTC jq -rs --arg i "$1" --arg s "$s" --arg a "$3" --argjson t "$4" '
    def named: . == $s or endswith("-" + $s);
    def secs: sub("\\.[0-9]+"; "") | fromdateiso8601; # TZ=UTC jq
    ($i | ascii_downcase | gsub("-"; "")) as $n | .[1].lanes as $lanes
    | [.[0][] | select(.ask_id == $a or ((.placement // "") | sub("^[^:]*:"; "") | named))] as $m
    | [$m[] | select(.state == "done") | . as $r | (.reason // "" | capture("^placed: (?<id>[^@ ]+)@(?<box>[^ ]+)")) + {at: $r.updated_at}] as $p
    | [$lanes[] | . as $l | (.branch // "") as $b | select(($b | named) or (any($p[]; .id == $l.agent_id and .box == $l.agent_box)
        and ($l.issue_key == $i or ($b | test("(^|-)" + $n + "(-|$)")))))] as $mine
    | if any($mine[]; .state == "live") or any($m[]; .state | . != "done" and . != "declined" and . != "dead") then "live"
      elif any($p[]; . as $q | now - ($q.at | secs) < 3600 and (any($mine[]; .agent_id == $q.id and .agent_box == $q.box) | not)) then "unread"
      elif ($m + $mine | length) > 0 or now - $t > 8 * 86400 then "dead"
      else "unread" end' 2>/dev/null)" && [[ -n "$state" ]] || state=unread
}

# _spl_lander_same <repo> <sha> <task> <branch> <patch-id> <other sha> <its
# task> <its patch-id> <its brief>: 0 when the lander of <other sha> lands the
# same change as <sha> (it holds the new one back), the reason on stdout (none
# for the same task); 1 for another change of the issue (SPL-10392).
_spl_lander_same() {
  local a b
  [[ -n "$3" && -n "$7" && "$7" != - ]] || { echo task-unread; return 0; }
  [[ "$3" != "$7" ]] || return 0
  [[ "$(sed -nE 's/^- Branch `([^`]+)`.*/\1/p' "$9" 2>/dev/null | sed -n 1p)" != "$4" ]] || { echo same-branch; return 0; }
  [[ "$5" == - || "$5" != "$8" ]] || { echo same-patch-id; return 0; }
  a="$(_spl_lander_files "$1" "$2")" && b="$(_spl_lander_files "$1" "$6")" || { echo files-unread; return 0; }
  [[ "$a" != "$b" ]] || { echo same-files; return 0; }
  return 1
}

# _spl_lander_files <repo> <sha>: the files the sha changes since origin/master.
_spl_lander_files() {
  local b; git -C "$1" cat-file -e "$2^{commit}" 2>/dev/null && b="$(git -C "$1" merge-base refs/remotes/origin/master "$2" 2>/dev/null)" &&
    git -C "$1" diff --name-only "$b" "$2" | sort | paste -sd' '
}

# _spl_lander_skip <repo> <sha> <k> <issue> <patch-id> <log> <task> <branch>:
# 0 and the why on stdout when no lander may be queued (see the file header).
# One cache of master's side for this one check, never kept for the next: a
# fetch may come between (SPL-10397). No cache (mktemp fails): slow, same answer.
_spl_lander_skip() {
  local cache rc
  cache="$(mktemp 2>/dev/null)" || cache=""
  _spl_lander_skip_why "$cache" "$@"; rc=$?
  [[ -z "$cache" ]] || rm -f "$cache"
  return "$rc"
}

# _spl_lander_skip_why <cache> <the arguments of _spl_lander_skip>: its answer;
# a sha found on master is asked once (a row and a brief often name the same).
_spl_lander_skip_why() {
  local cache="$1" on=" "; shift
  local repo="$1" sha="$2" k="$3" issue="$4" pid="$5" log="$6" task="${7:-}" br="${8:-}" rs f s d key ts slug ask ot op r asks="" lanes="" state
  _spl_lander_landed "$repo" "$sha" "$k" "$cache" && { echo "on-master"; return 0; }
  [[ -z "${_spl_lander_lost:-}" ]] || return 1
  if grep -qE "^LANDER ([^ ]+ ){4}$sha " "$log" 2>/dev/null; then echo "lander-row-sha"; return 0; fi
  if [[ "$pid" != - ]] && grep -qE "^LANDER ([^ ]+ ){6}$pid " "$log" 2>/dev/null; then echo "lander-row-patch-id"; return 0; fi
  d="${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}" key="$(tr '[:upper:]' '[:lower:]' <<<"${issue//-/}")"
  while read -r rs ts slug ask ot op; do
    [[ -n "$rs" && "$on" != *" $rs "* ]] || continue
    if _spl_lander_landed "$repo" "$rs" 1 "$cache"; then on+="$rs "; continue; fi
    r="$(_spl_lander_same "$repo" "$sha" "$task" "$br" "$pid" "$rs" "$ot" "$op" "$d/$slug.md")" || continue
    _spl_lander_state "$issue" "$slug" "${ask:--}" "$(date -u -d "$ts" +%s 2>/dev/null || date +%s)"
    case "$state" in live) echo "live-lander-row:${rs:0:12}${r:+:$r}"; return 0 ;; unread) echo "lander-state-unread:${rs:0:12}${r:+:$r}"; return 0 ;; esac
  done < <(awk -v i="$issue" '$1 == "LANDER" && $7 == i {print $6, $2, $9, $10, $4, $8}' "$log" 2>/dev/null)
  for f in "$d"/*"$key"-land.md "$d"/*"$key"-land-*.md; do
    [[ -f "$f" ]] && s="$(_spl_lander_brief_sha "$f")" || continue
    grep -q "$sha" "$f" && { echo "lander-brief:${f##*/}"; return 0; }
    [[ "$on" != *" $s "* ]] || continue
    if git -C "$repo" cat-file -e "$s^{commit}" 2>/dev/null && _spl_lander_landed "$repo" "$s" 1 "$cache"; then on+="$s "; continue; fi
    ot="$(sed -nE 's/^Task:[[:space:]]*([^ ]+)-land[[:space:]]*$/\1/p' "$f" | sed -n 1p)" op="$(sed -nE 's/.*Patch-id \(stable\) ([0-9a-f]+).*/\1/p' "$f" | sed -n 1p)"
    r="$(_spl_lander_same "$repo" "$sha" "$task" "$br" "$pid" "$s" "${ot:--}" "${op:--}" "$f")" || continue
    slug="${f##*/}"
    _spl_lander_state "$issue" "${slug%.md}" - "$(stat -c %Y "$f")"
    case "$state" in live) echo "lander-brief:$slug${r:+:$r}"; return 0 ;; unread) echo "lander-state-unread:$slug${r:+:$r}"; return 0 ;; esac
  done
  return 1
}

# _spl_lander_skip_row <msg> <log> <dry> <sha> <why>: the skip, recorded once.
_spl_lander_skip_row() {
  if [[ "$3" == 1 ]]; then echo "PLAN LANDER SKIP ${4:0:12} ($5)"; return 0; fi
  printf '%s review-go %s action=lander-skip sha=%s why=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "$4" "$5" >>"$2"
  do_log "INFO msg $1: no lander queued for ${4:0:12} ($5)"
}

# _spl_lander_fail <holder> <msg> <log> <dry> <why>: one hold note and its row.
_spl_lander_fail() {
  if [[ "$4" == 1 ]]; then echo "PLAN LANDER HOLD msg $2: $5"; return 0; fi
  _spl_lander_note "$1" "LANDER HOLD (SPL-8655): review msg $2: $5. The GO was sent; queue its lander by hand."
  printf '%s review-go %s action=lander-failed why=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$2" "$5" >>"$3"
  do_log "WARN msg $2: lander not queued: $5"
}

# _spl_lander_note <holder> <body>: a note to the holder on task review-go.
_spl_lander_note() {
  local who="${REVIEW_GO_FROM:-${LEASE_ORCH:-$(spl_role_seat 1)}}" send="${REVIEW_GO_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  SPOOL_ROOT="$SPOOL_ROOT" bash "$send" --from "$who" --to "$1" --kind note --task review-go --body "$2" \
    >/dev/null 2>&1 7>&- 8>&- 9>&- || do_log "WARN the lander note to $1 failed"
}

# _spl_lander_queue <discussion> <ask> <slug> <class> <issue> <sha> <task>
# <holder>: put the ask (idempotent: its id is the sha's uuid5) and queue it.
_spl_lander_queue() {
  local disc="$1"
  ASK_ID="$2" ASK_KIND=task ASK_FROM="$8@$(_spl_review_go_here)" ASK_TOPIC="$7-land" ASK_DISCUSSION="$disc" \
    ASK_SUMMARY="LAND $5 ${6:0:12} (auto lander after R7 PASS + GO, SPL-8655)" do_spl_ask_put || return 1
  ASK_ID="$2" SPAWN_CLASS="$4" SPAWN_PLACE="${REVIEW_GO_LANDER_VENDOR:-claude}:$3" ASK_DISCUSSION="$disc" do_spl_spawn_enqueue
}

# _spl_lander_brief <author brief> <issue> <task> <author> <abox> <reviewer>
# <msg> <sha> <branch> <base> <k> <patch-id> <slug> <holder> <discussion>:
# the lander
# brief on stdout, the hand-written lander's pattern (c003-spl8491-land).
# Step 1's duplicate check asks whether THIS head is on master (an ancestor,
# or `git cherry`: a commit of base..sha whose patch-id master already has),
# never the issue key: an issue with earlier commits on master is no
# duplicate (SPL-8899, c-003 msg 079ee973).
# Steps 5 and 6: the lander sends PREPARED and goes on to land as soon as its
# checks are green; it never waits for a RELEASE, another change or its CI:
# changes land side by side (SPL-9780, owner t1 b6081470 msg 9fe7a417 rule 5;
# it ends the LAND FREEZE of SPL-9461). The stops stay: another patch-id, a
# rebase conflict, a red test, a head on master already, a BLOCKED BY line.
# Step 2's LOCAL branch starts with the lander's id: dga_who reads the pusher
# from it (do_spl_push_master unsets AGENT_ID); review/... is the remote name
# only (SPL-9654).
_spl_lander_brief() {
  local ab="$1" issue="$2" task="$3" sha="$8" branch="$9" base="${10}" k="${11}" pid="${12}" slug="${13}" holder="${14}" disc="${15}"
  local f v n="${issue#SPL-}" lt="${3}-land" files abn="$1"
  [[ "$ab" == "${VN_FILE:-}" ]] && abn="the review-verified note of review msg $7 (author on another box)"
  files="$(git -C "$(_spl_review_go_repo)" diff --name-only "$base" "$sha" 2>/dev/null | sed -n 1,20p | paste -sd' ')"
  printf '# Lane brief: LAND %s (auto lander, SPL-8655), R7 PASS by %s, GO given; author %s%s exited\n\n' "$issue" "$6" "$4" "${5:+@$5}"
  printf 'Land as soon as your checks are green (SPL-9780): several changes land side by side; never wait for another change, its CI or a message from the holder.\n\n'
  printf 'Issue: %s\nIssue-Role: shared\n' "$issue"
  for f in Epic Spec Class; do
    v="$(sed -nE "s/^$f:[[:space:]]*(.*)\$/\\1/p" "$ab" | sed -n 1p)"
    [[ -n "$v" ]] && printf '%s: %s\n' "$f" "$v"
  done
  printf 'Kind: simple_coding\n'
  for f in Priority Topic; do
    v="$(sed -nE "s/^$f:[[:space:]]*(.*)\$/\\1/p" "$ab" | sed -n 1p)"
    [[ -n "$v" ]] && printf '%s: %s\n' "$f" "$v"
  done
  printf 'Discussion: %s\n' "$disc"
  printf 'Task: %s\n' "$lt"
  printf 'Report to: the CURRENT dispatch lease holder (`LEASE_CMD=show ./run -a do_spl_dispatch_lease`, send to `<id>@<box>`), kind result, on task %s.\n\n' "$lt"
  printf 'Placement slug `%s`, queued by do_spl_review_go on the GO (no hand step, SPL-8655). Author brief: %s. Review msg: %s.\n\n' "$slug" "$abn" "$7"
  printf '## What exists\n'
  printf -- '- Branch `%s`, head `%s`: %s commit(s) on merge-base %s. Patch-id (stable) %s. Files: %s.\n' "$branch" "$sha" "$k" "${base:0:10}" "$pid" "${files:-?}"
  if [[ "${_spl_review_go_gone:-}" =~ ^(map|lost)$ ]]; then
    printf -- '- R7: %s PASS on %s, review msg %s. %s THIS brief carries `GO %s` (SPL-9514).\n' "$6" "${sha:0:12}" "$7" "$([[ "$_spl_review_go_gone" == map ]] && echo "$4 is not live in the lane map, so no GO was sent to it." || echo "Its GO was given before and nobody landed it: $_spl_lander_lost.")" "$sha"
  elif [[ -n "${_spl_review_go_gone:-}" ]]; then
    printf -- '- R7: %s PASS on %s, review msg %s; do_spl_review_go logged its PASS row; `GO %s` was not delivered to %s (spool-send rc %s: the author exited), so THIS brief carries the GO (SPL-9069).\n' "$6" "${sha:0:12}" "$7" "$sha" "$4" "$_spl_review_go_gone"
  else
    printf -- '- R7: %s PASS on %s, review msg %s; do_spl_review_go logged its PASS row and sent `GO %s` to %s, who has exited.\n' "$6" "${sha:0:12}" "$7" "$sha" "$4"
  fi
  printf -- '- CONDITION (the GO for this lander, from %s): land exactly %s or a pure rebase (patch-id %s unchanged, range-diff no change); anything else comes back to the holder.\n' "$holder" "${sha:0:10}" "${pid:0:16}"
  printf -- '- If the land gate refuses on a test OUTSIDE these files that is red on origin/master too: send the holder `BLOCKED BY <test> IN %s, BECAUSE red on origin/master <sha> too` and WAIT; never SPL_PREPUSH_OVERRIDE.\n\n' "$lt"
  printf '## Do\n'
  printf '1. STEP 0 of your seed. FETCH. `git ls-remote origin refs/heads/%s` must print the head above; if not, STOP and report. `{ git merge-base --is-ancestor %s origin/master && echo on-master; git cherry origin/master %s %s | grep "^-"; } | grep -c .` must print 0; if not, STOP and send the holder the sha (this head, or a commit of the same patch-id, is already on master: no duplicate land).\n' "$branch" "$sha" "$sha" "$base"
  printf '2. Make the LOCAL branch `<your-id>-spl%s-land` from that head (the name starts with your id: the pre-push hook reads who pushes from it, and refuses a local `review/...`), rebase it onto origin/master with the seed identity and land from it. A conflict: `git rebase --abort`, STOP, send the holder `BLOCKED BY rebase conflict with <sha> IN %s, BECAUSE <files>`.\n' "$n" "$lt"
  printf '3. Rebase delta: `git diff $(git merge-base origin/master HEAD) HEAD | git patch-id --stable` must give %s, and `git range-diff %s..%s origin/master..HEAD` shows no change. Anything else: push it with `PUSH_BRANCH=review/<your-id>-spl%s-land` (never master), send the holder the range-diff and WAIT.\n' "$pid" "${base:0:10}" "${sha:0:10}" "$n"
  printf '4. Before landing, on your head: `cd csi-spl-iac && ./run -a do_check_dist_hygiene`, `cd csi-spl-iac && ./run -a do_check_pre_push_lint`, and the tests the author brief names.\n'
  printf '5. Send the holder one line `PREPARED %s <new head>, base <origin/master sha>, patch-id equal yes/no, tests <result>` and go on at once: no wait for an answer.\n' "$issue"
  printf '6. Land: FETCH, rebase again if master moved, re-check the patch-id (step 3: another patch-id is a STOP), rerun the tests of step 4 when master changed a file they read (red: STOP, send the holder the failing test), then `cd csi-spl-orc && env AGENT_ID=<you> PUSH_BRANCH=master ./run -a do_spl_push_master`, poll PUSH_CMD=status; landed only when FETCH --landed exits 0. Then `SHA=<sha> ./run -a do_ci_wait_sha`, and send LANDED (landed sha, patch-id equal yes/no, CI result per job, release-note links per seed (7)). Several changes land side by side: never wait for another change or its CI.\n\n'
  printf '## Do NOT\n'
  printf 'Change any patch beyond a mechanical rebase; force-push; touch spl-land-queue files, a live push worker run or any other review ref; post in any topic; edit any Qto doc; change any box config or the live spawn queue.\n\n'
  printf 'Source-Msg: %s\n' "$7"
}
