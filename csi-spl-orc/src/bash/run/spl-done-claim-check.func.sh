#!/bin/bash
#------------------------------------------------------------------------------
# @description A lane's "done" claim is checked against the repository (owner
# @description HUM-10, t1 b61851fb, poll answer c5c9687b row D2; SPL-2265): a
# @description lane closed itself before its push was refused, and its result
# @description read like a landing. Plain coded checks, no language parsing
# @description beyond the hex sha (owner: "the less intelligence, the better"):
# @description   - every spool message of kind result from a LANE (c-/m-/a-/g-/q-
# @description     id, number above 003: 001..003 are the role seats, spec 061
# @description     Q1) in the last DONE_CLAIM_DAYS_H hours, read from every
# @description     inbox, archive and outbox under the spool root, once per
# @description     msg_id; a lane of another box (from <id>@<box>) is that
# @description     box's check; a result a lane sends ITSELF (to = from: the
# @description     lane-rotate ACK) claims nothing to anyone and is skipped
# @description   - every token of 9..12 or 40 lowercase hex with at least one
# @description     letter a..f is a sha (a UUID is cut out first; an all-digit
# @description     token is a sha only when `git cat-file -t` names a commit in
# @description     a repo, SPL-2706, else a run id; a 32-hex md5 or a token
# @description     right after an "md5" label is a file hash, SPL-2332, as
# @description     is one after a "sha1" / "sha224" / "sha256" / "sha384" /
# @description     "sha512" label, with or without "sum" and "-" ("SHA-256"),
# @description     SPL-5990 (a bare "sha" label still names a git sha), also
# @description     past "prefix" / "first" / "last" / a 1..3-digit count / "hex" /
# @description     "chars" / "digits" before the hex, SPL-6150 ("sha256
# @description     prefix <hex>", "sha256sum first 12 hex <hex>"); a
# @description     relay run-on-box request id (gr-cmd-<hex>, also .zip, or
# @description     a token right after a "gr-cmd" / "request id" / "req"
# @description     label) is no sha, SPL-2953: c-368's "gr-cmd-890b4562175b";
# @description     a commit
# @description     reachable from origin's refs/notes/*, the release notes, is
# @description     no code, SPL-2560; a tree, a blob or a tag of no commit
# @description     is no sha, SPL-2831: c-734's "(tree cefedf318)"); SPL-2338:
# @description     when a line of the body starts with the word sha / shas
# @description     ("sha:", "- **sha**:", "SHA:") and holds a sha, only those
# @description     lines are the claim (a sha quoted on another line is
# @description     context, not a landing); with none, every sha of the body
# @description   - DONE_CLAIM_AGE_MIN (15) minutes after the message: a git
# @description     fetch of each repo in DONE_CLAIM_REPO_DIRS (its notes refs
# @description     too, into refs/done-claim/notes/*: the local ones are never
# @description     overwritten), then each sha
# @description     must resolve in one of them and be an ancestor of that
# @description     repo's trunk (origin/master, else origin/main), or carry a
# @description     patch already on it (`git cherry` "-": a review-branch sha
# @description     landed under a new sha by a rebase); a sha of another repo
# @description     is checked in that repo; SPL-2420: the cnf's customer
# @description     repos (env.box.landed_repos, resolved by spl_landed_repo of
# @description     spl-lane-issue.func.sh) whose clone is on this box are
# @description     repos too (a csi-rel sha on its master is landed)
# @description   - SPL-2930: the sender lane's OWN repo counts too, resolved
# @description     from its worktree (registry.tsv col 4, else its newest
# @description     workdirs.tsv row) by `git rev-parse --git-common-dir`: a
# @description     lane landing in a repo of no cnf list (c-179's
# @description     sha) is judged there; a failed fetch of it keeps its last
# @description     fetched trunk and the row and the note say so
# @description   - SPL-3020 (alerts 5bc7078d, 2d6c1619): a sha the check could
# @description     not judge is verdict unchecked, "not checked (<why>)": a sha
# @description     that resolves only in a repo whose fetch failed, or that is
# @description     no object in any repo while a repo failed its fetch or the
# @description     sender lane's own repo was never read (no worktree known, no
# @description     trunk). No note, no ledger: judged again next run. Only a
# @description     sha absent from a repo read fresh alerts
# @description   - SPL-7009 (notes 4bfec276, 61e3fb77 on c-752's results): a sha
# @description     that is no object in any repo while a listed
# @description     (DONE_CLAIM_LOCAL_REPOS) or body-named clone was read, unfetched
# @description     by design, is unchecked too, "not checked (<top> cannot be
# @description     fetched here)": its work may sit on a remote this box cannot
# @description     fetch. A sha that is an object somewhere keeps its verdict
# @description   - SPL-3020: a repo whose trunk is LOCAL by design (never pushed
# @description     from this box) says so in its own clone, `git config
# @description     spool.localTrunk <branch>` (box-local: a customer repo is
# @description     named in no public cnf); it is judged on refs/heads/<branch>,
# @description     never fetched
# @description   - a result with NO sha, or with a sha on no trunk -> ONE note
# @description     to the dispatch lease holder (lane, msg id, the shas, "not
# @description     in the repository"); every decided message goes to the
# @description     ledger (seen.tsv: msg_id, verdict, epoch) and is never
# @description     judged again
# @description   - SPL-2313, read from metadata we write, never the body: a lane
# @description     whose slug marks a seat, reviewer or plan lane (its LAST
# @description     word, once a trailing vendor, takeover or spl key is cut,
# @description     is seat / seatN / review / reviewer / plan / planner: not
# @description     "skip-seat-lanes") is verdict seat, sha or not (a reviewer cites the
# @description     reviewed sha, by design not on trunk): ledger, no note. The
# @description     slug is the lane's worktree branch (git worktree list of
# @description     each repo, branch <id>-<slug>) or its retired row in
# @description     $SPOOL_ROOT/workdirs.tsv (agent, branch); SPL-2838: a lane
# @description     whose worktree is a detached HEAD (an R7 reviewer on the
# @description     reviewed sha) or whose retired row has no branch takes its
# @description     spawn's local branch <id>-<slug> instead; SPL-2916: ids are
# @description     recycled, so only the id's LATEST slug counts: its live
# @description     worktrees' branches (each must mark it), else for a live
# @description     detached worktree its newest local <id>-<slug> branch (tip
# @description     commit date), else its newest retired row (finished_at); a
# @description     lane with none is judged as before
# @description   - SPL-2916: a result whose first line is an R7 review line
# @description     (`review: <id>[@<box>] [<vendor>] PASS|FAIL ...`, the format
# @description     do_spl_review_line_check reads) is verdict seat: it names the
# @description     reviewed branch sha, never a landing
# @description   - a sha on no trunk but on a remote branch origin/<id>-...,
# @description     origin/review/<id>-... or origin/wip/<id>-... of a lane
# @description     still in this box's registry.tsv is verdict pending: no
# @description     note, no ledger, judged again next run; it alerts once
# @description     that lane is retired. SPL-3116 (msg b494ec3c, n=4 of 4
# @description     notes 20:25-20:45Z 10-23 were review requests on
# @description     origin/review/s107-v2-t020..t022): a review/ or wip/ branch
# @description     with no <id>- prefix is the SENDING lane's, pending while
# @description     it is in registry.tsv; a branch named for another id stays
# @description     that id's; a sha on no branch alerts as before
# @description   - SPL-3261 (notes 68215ba2, d72ab6e0): such a branch is also
# @description     the lane's of registry.tsv whose worktree branch ends in
# @description     -<topic> (an R7 reviewer citing its author's sha); a line
# @description     "landed:" / "landed sha:" / "trunk sha:" is the claim ahead
# @description     of the sha lines; a rotation branch <id>-rotate[-N] is no
# @description     slug (the id keeps its previous one)
# @description   - SPL-2327: a sha that is no object in any repo (a rebase in
# @description     another tree) is verdict rewritten (landed, no note) when
# @description     EXACTLY one trunk commit after the lane's spawn (registry.tsv,
# @description     else 48 h) has an SPL-n key of the result in its subject; zero
# @description     or several alert "not an object in any repository"
# @description   - SPL-3673 (alarms 166d17f7, c4933166, bb60fd55: c-271's shas on
# @description     origin/review/grok-dispatch-grade read "not in the
# @description     repository"): a sha on no trunk that `git branch -r
# @description     --contains` finds on origin/review/* is "on review branch
# @description     <name>, not on <trunk>" in the row and the note; verdict
# @description     review (ledger, no note) when every such sha is on one and
# @description     the body says it is not landed ("not on master|main|trunk",
# @description     "not landed", "unlanded", "on a review branch"); a sha on
# @description     no branch alerts as before
# @description   - SPL-3758 (alerts on a commit-only lane's results, 10-26): a
# @description     repo whose work lands as commits on work branches, never on
# @description     its trunk, says so in its own clone, `git config
# @description     spool.landedOnAnyBranch true` (box-local, as
# @description     spool.localTrunk): there a sha on any local branch (`git
# @description     for-each-ref --contains refs/heads`) is landed, a sha on no
# @description     branch alerts as before. In a body that names a
# @description     gr-cmd-<12 hex> request, a 12-hex token that is no object
# @description     in any repo is a request id (SPL-6934: so in a body with
# @description     a "job <12 hex>" that is no object, or an old->new pair of
# @description     12-hex tokens neither of which is an object, c-752's run-on-box
# @description     command ids "box job <id>" and "resent <id>-><id>"), and
# @description     the request-id labels widen to "gr id", "result", "result
# @description     for", "results/" and "gr-result-" (the shapes measured on
# @description     those results, none a commit in 2536 lane results of 14
# @description     days); a token after "patch-id" is a stable patch-id, no
# @description     sha. A git clone on this box whose top dir the body names
# @description     as an absolute path is a repo for that message, judged
# @description     unfetched on origin's trunk and on its local master/main
# @description     (c-761's sha on the local master of a clone no list names,
# @description     whose https origin this box cannot fetch)
# @description   - SPL-4085 (alert 9c8aa4c2: a lane's commit on a work branch
# @description     of a box-local customer clone, a csi-spl worktree lane): a
# @description     clone listed in the box-local file DONE_CLAIM_LOCAL_REPOS
# @description     (one absolute path per line, under the spool root, in no
# @description     repo) is a repo for every message when it sets
# @description     spool.landedOnAnyBranch or spool.localTrunk; read as it
# @description     is, never fetched. SPL-4836 (c-001 msg 3cfe4047: a live
# @description     checkout whose local master lags its origin/master): an
# @description     optional second column, "<path> <ref>", judges that clone
# @description     on <ref> with or without a marker; a ref that resolves to
# @description     no commit is a WARN and the clone is skipped. A box file, not the lane's brief or
# @description     workdir: neither names the clone (the lane's workdir was
# @description     a csi-spl worktree), and git must name no customer path
# @description   - SPL-4085 (c-002 msg 60b5dc28): a hex token that is no
# @description     object in any repo is a patch-id, no sha, after a
# @description     "patch-id(s)" label on its line or in a table column headed
# @description     "patch-id" (they broke a live lane's pending review
# @description     request); a sha on no branch with the same stable patch-id
# @description     as a review- or wip-branch sha of that message (a sha
# @description     amended since) is on that branch: pending or review with it
# @description   - SPL-5248 (c-865's sha cd0d7dfc9, 11-10): a sha on
# @description     no local trunk is read on GitHub, on the trunk of each
# @description     GitHub-only landed repo (SPL-4471), by the shared gh calls
# @description     of do_spl_lane_issue: on it, landed. Such a repo's clone
# @description     (a listed or named path whose basename is its name) runs
# @description     no git command; gh failing is unchecked, never an alert
# @description   - SPL-5724 (c-001 checks 9cdfc92e, 5f28a9ab on c-717's qto
# @description     doc results, 11-16): a result with NO sha that names its
# @description     doc-store doc by a label ("doc id <uuid>", "qto doc <8
# @description     hex>", a line "doc: <id>"; spec 113: the DB is the
# @description     source, no commit) is verdict doc: ledger, no note. Free
# @description     prose never decides it; a doc label beside a sha leaves
# @description     the sha judged as before
# @description   - SPL-7639 (c-001 msg a8136956: at 02:40Z 12-10 every pending
# @description     result alerted at once, c-845's on review/r17-03 among them,
# @description     while agent-id-retire.sh rewrote registry.tsv in place): the
# @description     registry is read once per run, under a shared lock on
# @description     registry.tsv.lock (the one its rewriters hold), never mid-
# @description     rewrite; a lock held past DONE_CLAIM_REG_WAIT seconds judges
# @description     nothing this run (FATAL, no note, no ledger)
# @description   - SPL-7639 round 2 (c-001@sat notes 12d48a86, d6b09602 on
# @description     c-845's READY and LANDED, judged after its retire): a
# @description     result whose first line starts with READY says its head is
# @description     not landed (verdict review when every such sha is on
# @description     origin/review/*). Round 3: a sha on no trunk is dropped
# @description     only as the pre-rebase head of a trunk sha the same result
# @description     names (on origin/review/*, same patch-id or same subject and
# @description     paths; or marked "<old> -> <trunk sha>"), never under a
# @description     claim line; any other one still notes, a trunk sha beside
# @description     it or not
# @description   - SPL-9988 (467 of 523 notes in 48 h only said "names no sha"), with
# @description     the switch on: before a note goes to the holder the lane's brief
# @description     (of the generation that sent the result) is read. A review seat's
# @description     brief, or with no sha a verdict as first word or a Kind: that is
# @description     no coding kind (cnf env.box.brief_contract.kinds), is verdict
# @description     no-code: ledger, no note. A live coding lane with no sha is asked
# @description     itself, once, on its own task (asked, in asked.tsv); the holder is
# @description     told on the next run unless the lane sent a result there with a
# @description     sha or a line "no commit: <why>" (answered). No brief, no known
# @description     Kind:, a BLOCKED result, a lane that left: the holder, as before
# @description Standing: the box cron done-claim-check (every 5 min). Prints one
# @description TSV row per decided message (msg_id, lane, landed | rewritten |
# @description seat | pending | unchecked | review | doc | no-code | asked | would-ask | answered | alert | would-alert, shas or no-sha). DRY_RUN=1 (default) reads and
# @description fetches but sends nothing and writes no ledger.
# @param DRY_RUN (optional) - 0 sends the notes and writes the ledger; default 1
# @param DONE_CLAIM_AGE_MIN (optional) - minutes after the result before it is judged, default 15
# @param DONE_CLAIM_DAYS_H (optional) - hours of results read, default 24
# @param DONE_CLAIM_REPO_DIRS (optional) - space-separated clones whose trunks count; default the repo holding this tree; the cnf's customer repos (env.box.landed_repos, SPL-2420) whose clone is on this box always count too, and each sender lane's own repo (SPL-2930)
# @param DONE_CLAIM_LOCAL_REPOS (optional) - the box-local list of clones read unfetched (SPL-4085), one "<abs path> [<trunk ref>]" per line (SPL-4836), default $SPOOL_ROOT/done-claim-local-repos.txt; a missing file lists none
# @param DONE_CLAIM_FETCH (optional) - 1 (default) fetches each repo before the check
# @param DONE_CLAIM_STATE_DIR (optional) - the ledger's dir, default $XDG_STATE_HOME/csi-spl/done-claim-check
# @param DONE_CLAIM_BOX (optional) - this box's id (a lane <id>@<other box> is skipped); default the desk box
# @param DONE_CLAIM_TO (optional) - the recipient; default the dispatch lease holder, else LEASE_ORCH
# @param DONE_CLAIM_FROM (optional) - the sender id, default role seat 1 in its live vendor letter (spl_role_seat 1)
# @param DONE_CLAIM_SEND (optional) - the sender script (the tests stub it), default spool-send.sh
# @param DONE_CLAIM_NOW (optional) - an epoch for the clock (tests)
# @param DONE_CLAIM_REG_WAIT (optional) - seconds to wait for registry.tsv.lock before the run judges nothing, default 30
# @param SPOOL_DONE_CLAIM_QUIET (optional) - on or off, also in box.env: the SPL-9988 rule on this box; default cnf env.box.done_claim_quiet.enabled
# @example DRY_RUN=1 ./run -a do_spl_done_claim_check
#------------------------------------------------------------------------------
# spl_role_seat: the role seat ids in their live vendor letter (SPL-1695)
declare -F spl_role_seat >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../features/spawn-agents/lib/spool-env.inc.sh"
do_spl_done_claim_check() {
  local v age="${DONE_CLAIM_AGE_MIN:-15}" hours="${DONE_CLAIM_DAYS_H:-24}" now dry="${DRY_RUN:-1}"
  for v in "$age" "$hours" "${DONE_CLAIM_REG_WAIT:-30}"; do
    [[ "$v" =~ ^[0-9]+$ ]] || { do_log "FATAL DONE_CLAIM_AGE_MIN, DONE_CLAIM_DAYS_H and DONE_CLAIM_REG_WAIT must be whole numbers"; return 1; }
  done
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  now="${DONE_CLAIM_NOW:-$(date +%s)}"
  local state="${DONE_CLAIM_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/done-claim-check}"
  local root="${SPOOL_ROOT:-/var/spool-hub}" box tmp rc=0
  box="${DONE_CLAIM_BOX:-$(spl_desk_box_default)}"
  tmp="$(mktemp -d)" || return 1
  touch "$tmp/seen"
  [[ -f "$state/seen.tsv" ]] && cut -f1 "$state/seen.tsv" >"$tmp/seen"
  spl_done_claim_results "$root" "$((now - hours * 3600))" "$((now - age * 60))" "$box" "$tmp/seen" >"$tmp/due"
  if [[ ! -s "$tmp/due" ]]; then
    echo "OK done-claim-check: no lane result older than $age min left to judge"; rm -rf "$tmp"; return 0
  fi
  spl_done_claim_registry "$root" "$tmp/reg" || { rm -rf "$tmp"; return 1; }
  : >"$tmp/unchk"
  spl_done_claim_repos "$tmp/unchk" >"$tmp/repos" || { rm -rf "$tmp"; return 1; }
  spl_done_claim_gh_repos "$tmp/unchk" >"$tmp/gh"
  spl_done_claim_listed "${DONE_CLAIM_LOCAL_REPOS:-$root/done-claim-local-repos.txt}" "$tmp/repos" "$tmp/gh" >"$tmp/listed"
  cat "$tmp/listed" >>"$tmp/repos"
  spl_done_claim_lane_repos "$tmp/reg" "$tmp/due" "$tmp/repos" "$tmp/unchk" "$tmp/gh" >"$tmp/stale"
  local to=""
  if [[ "$dry" == 0 ]]; then to="$(spl_done_claim_to)" || { rm -rf "$tmp"; return 1; }; fi
  spl_done_claim_seats "$root" "$tmp/repos" >"$tmp/seats"
  awk -F'\t' '$1 ~ /^[cmagq]-[0-9]+$/ { print $1 }' "$tmp/reg/registry.tsv" 2>/dev/null >"$tmp/live"
  local id from ts task body shas bad unchk rv verdict stale n_alert=0 n_ok=0 n_seat=0 n_wait=0 n_rew=0 n_unchk=0 n_rev=0 n_doc=0 n_quiet=0
  while IFS=$'\t' read -r id from ts task body; do
    spl_done_claim_named "$body" "$tmp/repos" "$tmp/gh" >"$tmp/named"
    cat "$tmp/repos" "$tmp/named" >"$tmp/r" && awk '!seen[$1]++' "$tmp/listed" "$tmp/named" >"$tmp/nofetch"
    shas="$(spl_done_claim_notes "$tmp/r" "$(spl_done_claim_shas "$body" "$tmp/r")")"
    bad="" unchk="" rv=""
    if spl_done_claim_r7 "$body" || grep -qxF -- "${from%@*}" "$tmp/seats"; then
      verdict=seat; n_seat=$((n_seat + 1))
    elif [[ -z "$shas" ]] && spl_done_claim_doc "$body"; then
      verdict=doc; n_doc=$((n_doc + 1))
    elif bad="$(spl_done_claim_missing "$tmp/r" "$shas" "$tmp/gh" "$tmp/unchk" "$tmp/ghseen")" && bad="$(spl_done_claim_rebased "$tmp/r" "$body" "$shas" "$bad")" && [[ -n "$shas" && -z "$bad" ]]; then
      verdict=landed; n_ok=$((n_ok + 1))
    elif [[ -n "$bad" && "$(spl_done_claim_unknown "$tmp/r" "$bad" "$tmp/ghseen")" == "$bad" ]] &&
      spl_done_claim_rewrite "$tmp/r" "$body" "$(spl_done_claim_since "$tmp/reg" "${from%@*}" "$now")"; then
      verdict=rewritten; n_rew=$((n_rew + 1))
    elif unchk="$(spl_done_claim_unchecked "$tmp/r" "$tmp/unchk" "${from%@*}" "$bad" "$tmp/nofetch")" &&
      bad="$(spl_done_claim_minus "$bad" "$unchk")" && [[ -n "$unchk" && -z "$bad" ]]; then
      verdict=unchecked; n_unchk=$((n_unchk + 1))
    elif [[ -n "$bad" && -z "$(spl_done_claim_unparked "$tmp/r" "$tmp/live" "$bad" "${from%@*}" "$tmp/reg")" ]]; then
      verdict=pending; n_wait=$((n_wait + 1))
    elif rv="$(spl_done_claim_on_review "$tmp/r" "$bad")" && [[ -n "$rv" && "$(cut -f1 <<<"$rv" | xargs)" == "$bad" ]] &&
      spl_done_claim_unlanded "$body"; then
      verdict=review; n_rev=$((n_rev + 1))
    elif verdict="$(spl_done_claim_quiet "$tmp" "$root" "$state" "$dry" "$id" "$from" "$ts" "$task" "$body" "$bad")" && [[ -n "$verdict" ]]; then
      [[ "$verdict" != failed ]] || { rc=1; continue; }
      n_quiet=$((n_quiet + 1))
    elif [[ "$dry" == 1 ]]; then
      verdict=would-alert; n_alert=$((n_alert + 1))
    else
      spl_done_claim_note "$from" "$id" "$ts" "$task" "$bad" "$tmp/r" "$tmp/stale" "$unchk" "$tmp/ghseen" >"$tmp/note"
      spl_done_claim_send "$to" "$tmp/note" || { rc=1; continue; }
      verdict=alert; n_alert=$((n_alert + 1))
    fi
    stale="$(spl_done_claim_stale "$tmp/stale" "$from")"
    [[ -n "$unchk" ]] && stale="$(spl_done_claim_unchk_text "$unchk")${stale:+; $stale}"
    [[ "$verdict" == review ]] && stale="$(spl_done_claim_review_text "$rv")${stale:+; $stale}"
    printf '%s\t%s\t%s\t%s%s\n' "$id" "$from" "$verdict" "${shas:-no-sha}" "${stale:+$'\t'$stale}"
    if [[ "$dry" == 0 && ! "$verdict" =~ ^(pending|unchecked|asked)$ ]]; then
      { mkdir -p "$state" && printf '%s\t%s\t%s\n' "$id" "$verdict" "$now" >>"$state/seen.tsv"; } || rc=1
    fi
  done <"$tmp/due"
  local told="alerted to $to" tail=""
  if [[ "$dry" == 1 ]]; then told="would alert" tail=" (DRY_RUN=1: nothing sent, no ledger)"
  else for v in seen asked; do spl_done_claim_prune "$state/$v.tsv" "$((now - 2 * hours * 3600))"; done; fi
  echo "OK done-claim-check: $n_ok landed, $n_rew rewritten, $n_seat seat, $n_wait pending, $n_unchk not checked, $n_alert $told, $n_rev on a review branch, $n_doc doc-store, $n_quiet no-code or asked$tail"
  rm -rf "$tmp"; return $rc
}

# spl_done_claim_registry <root> <dir>: SPL-7639. <dir> becomes a registry
# root: a copy of <root>/registry.tsv taken under a shared lock on
# <root>/registry.tsv.lock, which agent-id-retire.sh, agent-id-rename.sh and
# role-seat-switch.sh hold while they truncate and rewrite the file in place
# (an unlocked read at 02:40Z 12-10 saw it empty: every live lane read as
# retired and every pending result alerted), and a link to its workdirs.tsv.
# A lock held past DONE_CLAIM_REG_WAIT (30) seconds is a FATAL: judge nothing.
# A lock file this user cannot open is a WARN and the copy is unlocked.
spl_done_claim_registry() {
  local w="${DONE_CLAIM_REG_WAIT:-30}" lk="$1/registry.tsv.lock"
  mkdir -p "$2" || return 1
  [[ -e "$1/workdirs.tsv" ]] && ln -s "$1/workdirs.tsv" "$2/workdirs.tsv"
  [[ -f "$1/registry.tsv" ]] || return 0
  if ! { [[ -e "$lk" && -w "$lk" ]] || [[ ! -e "$lk" && -w "$1" ]]; }; then
    do_log "WARN cannot open $lk: registry.tsv read unlocked" >&2
    cp "$1/registry.tsv" "$2/registry.tsv"; return
  fi
  {
    flock -s -w "$w" 9 || { do_log "FATAL $lk held over ${w}s (registry.tsv being rewritten): nothing judged this run" >&2; return 1; }
    cp "$1/registry.tsv" "$2/registry.tsv"
  } 9>>"$lk"
}

# spl_done_claim_results <root> <from-epoch> <before-epoch> <box> <seen>: one
# TSV row (msg_id, from, ts, task_id, body with tabs as spaces, newlines as \x1f)
# per lane result to another id with from-epoch <= ts <= before-epoch and msg_id not in
# <seen>, oldest first. A file not modified in the window is not opened.
spl_done_claim_results() {
  local root="$1" lo="$2" hi="$3" box="$4" seen="$5" mins
  mins=$(( ($(date +%s) - lo) / 60 + 60 ))
  (( mins > 0 )) || mins=60
  find "$root" -mindepth 3 -maxdepth 3 \( -path '*/inbox/*' -o -path '*/archive/*' -o -path '*/outbox/*' \) \
    -name '*.json' -mmin "-$mins" -print0 2>/dev/null |
    xargs -0 -r grep -lZE '"kind": *"result"' 2>/dev/null |
    TZ=UTC xargs -0 -r jq -r 'select(.kind == "result" and (.msg_id | type) == "string" and (.from | type) == "string")
      | [.msg_id, .from, (((.ts // "") | sub("\\.[0-9]+"; "") | fromdateiso8601?) // 0 | tostring), # TZ=UTC jq
         (.ts // ""), (.task_id // ""), ((.body // "") | gsub("[\t\r]"; " ") | gsub("\n"; "\u001f")), ((.to // "") | tostring)] | @tsv' 2>/dev/null |
    awk -F'\t' -v lo="$lo" -v hi="$hi" -v box="$box" -v seen="$seen" '
      BEGIN { while ((getline l < seen) > 0) done[l] = 1 }
      {
        id = $1; from = $2; e = $3 + 0
        if (id in done || id in got) next
        if (from !~ /^[cmagq]-[0-9][0-9][0-9][0-9]*(@[a-z0-9-]+)?$/) next
        n = from; sub(/@.*/, "", n); sub(/^[cmagq]-/, "", n); if (n + 0 <= 3) next
        if (index(from, "@") && substr(from, index(from, "@") + 1) != box) next
        to = $7; sub(/@.*/, "", to); f = from; sub(/@.*/, "", f); if (to == f) next
        if (e < lo || e > hi) next
        got[id] = 1
        print e "\t" id "\t" from "\t" $4 "\t" $5 "\t" $6
      }' | sort -n -k1,1 | cut -f2-
}

# spl_done_claim_shas <body> [repos file]: the shas the result CLAIMS (SPL-2338). When a
# line of <body> (lines split on \x1f) starts with the word sha or shas, after
# list marks and bold (`sha:`, `- **sha**:`, `- **Sha:**`, `SHA:`), and one of
# those lines holds a sha, only those lines count: a sha quoted on another line
# (another lane's, another repo's, a reverted one) is context. Else every sha
# of the body, as before. One line, space-separated. SPL-3758: in a body that
# names a run-on-box request gr-cmd-<12 hex>, a 12-hex token that is no object
# in any repo of [repos file] is a request id ("VERIFY <id>", "push requests
# (<id>, <id>)"), never a pre-rebase sha. SPL-3261 (c-913's
# 12472906: "- Landed: <sha>" beside "Range-diff, reviewed <review sha> ..."):
# a line starting with "landed:", "landed sha:" or "trunk sha:" counts ahead of
# the sha lines; "commit:" is too generic and is not one. Range-diff lines are
# not dropped: with a Landed line they are not read anyway. The cost: a Landed
# line hides every other sha of the body, the lane's own unlanded one too
# (case B3), the same risk a sha line carries since SPL-2338.
spl_done_claim_shas() {
  local claim
  [[ "$1" =~ [0-9a-f]{9} ]] || { echo; return 0; } # no sha in it: no process (SPL-10288)
  claim="$(spl_done_claim_label "$1" "${2:-}")"
  [[ -n "$claim" ]] || claim="$(spl_done_claim_tokens "${2:-}" <<<"$1")"
  [[ -n "${2:-}" ]] || { echo "$claim"; return 0; }
  [[ "${1,,}" != *patch* ]] ||
    claim="$(spl_done_claim_minus "$claim" "$(spl_done_claim_patch_ids "$1" "$2" | tr ' ' '\n' | sed '/^$/d; s/$/\t/')")"
  [[ " $claim " =~ \ [0-9a-f]{12}\  ]] || { echo "$claim"; return 0; } # only a 12-hex token can be a request id
  spl_done_claim_runbox "$1" "$2" || { echo "$claim"; return 0; }
  spl_done_claim_minus "$claim" "$(spl_done_claim_unknown "$2" "$claim" | tr ' ' '\n' | grep -xE '[0-9a-f]{12}' | sed 's/$/\t/')"
}

# spl_done_claim_label <body> [repos file]: the shas of the body's claim line,
# a "landed:" / "landed sha:" / "trunk sha:" line first, else a "sha:" line;
# empty when it has neither (then every sha of the body is read).
spl_done_claim_label() {
  local lines claim
  lines="${1//$'\037'/$'\n'}"
  claim="$(grep -iE '^[[:space:]>*+_`-]*(landed( sha)?|trunk sha)[*_`]*:' <<<"$lines" | spl_done_claim_tokens "${2:-}")"
  [[ -n "$claim" ]] || claim="$(grep -iE '^[[:space:]>*+_`-]*shas?[*_`]*([[:space:]]|:|$)' <<<"$lines" | spl_done_claim_tokens "${2:-}")"
  echo "$claim"
}

# spl_done_claim_runbox <body> <repos file>: true when <body> names a
# run-on-box command, so its no-object 12-hex tokens are command ids
# (SPL-3758): a gr-cmd-<12 hex> request; SPL-6934 (c-752's results, n=3): a
# "job <12 hex>" (only spaces, or a backtick, between them: prose such as
# "did the job, <sha>" is not one) that is no object in any repo of <repos
# file> ("box job b6a112a6ae5d exit 0", "VERIFIED (job 8aa147cbd665)"), or an old->new pair of
# 12-hex tokens of which neither is an object ("resent a931cff2199e->
# 66ff40af16d7"). A rebase's old->new pair has a commit on its new side and a
# commit after "job" is no command id, so neither arms it: a pre-rebase sha
# in such a body still alerts.
spl_done_claim_runbox() {
  local p
  [[ "${1,,}" =~ gr-cmd-[0-9a-f]{12} ]] && return 0
  [[ "${1,,}" == *job* && -n "$(spl_done_claim_unknown "$2" "$(grep -oiE '\bjob[[:space:]]+`?[0-9a-f]{12}\b' <<<"$1" | grep -oE '[0-9a-f]{12}$')")" ]] && return 0
  [[ "$1" == *"->"* ]] || return 1
  while read -r p; do
    [[ -n "$p" && "$(spl_done_claim_unknown "$2" "$p")" == "$p" ]] && return 0
  done < <(grep -oE '\b[0-9a-f]{12}[[:space:]]*->[[:space:]]*[0-9a-f]{12}\b' <<<"$1" | sed -E 's/[[:space:]]*->[[:space:]]*/ /')
  return 1
}

# spl_done_claim_patch_ids <body> <repos file>: the hex tokens that are no
# object in any repo of <repos file> and stand where a patch-id stands
# (SPL-4085, c-002 msg 60b5dc28, n=3): after the first "patch-id(s)" of a
# line (c-522's "(patch-ids `<a>` and `<b>`", c-533's "patch-id (`git show
# <sha> | git patch-id --stable`): `<40 hex>`"), or in the cell of a markdown
# table column headed "patch-id" (c-441's "| commit | sha on master |
# patch-id |"). A commit there is still a sha.
spl_done_claim_patch_ids() {
  local t
  t="$(tr '\037' '\n' <<<"$1" | awk '
    function pid(s) { return match(tolower(s), /patch[ _-]?ids?([^a-z]|$)/) }
    /^[[:space:]]*\|/ {
      n = split($0, c, "|")
      if (!tab) { tab = 1; col = 0; for (i = 1; i <= n; i++) if (pid(c[i])) col = i; next }
      if (col) print c[col]
      next
    }
    { tab = 0 }
    pid($0) { print substr($0, RSTART) }' | spl_done_claim_tokens "$2")"
  spl_done_claim_unknown "$2" "$t"
}

# spl_done_claim_tokens [repos file] (stdin): the distinct hex tokens of 9..12
# or 40 chars, UUIDs and the token after an "md5" or "sha1" / "sha256" / ...
# label (also "sha256sum", "SHA-256"; SPL-5990; a bare "sha" label still names
# a git sha; SPL-6150: also past hash-describing words between the label and
# the hex, "prefix", "first", "last", a count of 1..3 digits (a longer all-digit word is the hash), "hex", "chars", "digits", as in
# "sha256 prefix <hex>" and "sha256sum first 12 hex <hex>"; any other word ends
# the label, so "sha256(git diff <sha> <sha>)" names both git shas) cut out
# first, and a
# run-on-box request id (gr-cmd-<hex>[.zip], the token after a "gr-cmd",
# "request id" or "req" label; SPL-2953; SPL-3758, measured on a lane's
# results: after "gr id", "result", "result for", "results/", "gr-result-")
# and a stable patch-id (the token after "patch-id", SPL-3758) and the hex of
# an image tag src-<hex> (spool-pdf:src-<hex>, spl_pdf_image_tag; SPL-6074);
# one line, space-separated. 13..39
# hex (a 32-hex md5) is no git sha. A token that
# is a tree, a blob or a tag of no commit in a repo of [repos file] is no sha
# (c-734's "(tree cefedf318)"); an all-digit token counts only when it is a
# commit (SPL-2706: c-597's "sha: 704617890" read as no sha), else a run id.
# A text with no 9 hex digits in a row holds no such token: no process for it.
spl_done_claim_tokens() {
  local text
  IFS= read -r -d '' text || true
  [[ "$text" =~ [0-9a-f]{9} ]] || { echo; return 0; }
  sed -E -e 's/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/ /g' \
    -e 's/(^|[^0-9a-zA-Z])(md5|sha-?(1|224|256|384|512))(sum)?([^0-9a-zA-Z]+(prefix|first|last|[0-9]{1,3}|hex|chars|digits))*[^0-9a-zA-Z]+[0-9a-fA-F]+([^0-9a-zA-Z]|$)/\1 \7/gI' \
    -e 's/(^|[^0-9a-zA-Z])(gr-cmd|gr[ _-]?id|request[ _-]?id|req|results?( for)?|patch[ _-]?id)[^0-9a-zA-Z]+[0-9a-fA-F]+([^0-9a-zA-Z]|$)/\1 \4/gI' \
    -e 's/(^|[^0-9a-zA-Z])src-[0-9a-fA-F]+([^0-9a-zA-Z]|$)/\1 \2/gI' <<<"$text" |
    tr -c '0-9A-Za-z' '\n' | grep -xE '[0-9a-f]{9,12}|[0-9a-f]{40}' | awk '!s[$0]++' |
    spl_done_claim_commits "${1:-}" | paste -sd' ' -
}

# spl_done_claim_commits [repos file] (stdin): the tokens that are a commit (or
# a tag of one) in a repo of [repos file], and the lettered ones that are no
# object in any (a pre-rebase sha, judged later). A tree, a blob or a tag of
# no commit is dropped, as is an all-digit token that is no commit (a run id).
spl_done_claim_commits() {
  local t top ref kind
  while read -r t; do
    kind=none
    if [[ -n "$1" && -f "$1" ]]; then
      while read -r top ref; do
        git -C "$top" cat-file -e "$t" 2>/dev/null || continue
        git -C "$top" rev-parse -q --verify "$t^{commit}" >/dev/null 2>&1 && { kind=commit; break; }
        kind=other
      done <"$1"
    fi
    [[ "$kind" == commit || ( "$kind" == none && "$t" =~ [a-f] ) ]] && echo "$t"
  done
}

# spl_done_claim_notes <repos file> <shas>: <shas> without the commits
# reachable from a notes ref (refs/notes/*, or origin's fetched into
# refs/done-claim/notes/*) of any repo: a release-notes commit quoted in a
# result is no claim (SPL-2560, c-461's fc9aca8e0). One line, space-separated.
spl_done_claim_notes() {
  local s full top ref notes out=()
  for s in $2; do
    notes=0
    while read -r top ref; do
      full="$(git -C "$top" rev-parse -q --verify "$s^{commit}" 2>/dev/null)" || continue
      [[ -n "$(git -C "$top" for-each-ref --count=1 --contains "$full" refs/notes refs/done-claim/notes 2>/dev/null)" ]] && { notes=1; break; }
    done <"$1"
    (( notes )) || out+=("$s")
  done
  echo "${out[*]}"
}

# spl_done_claim_repos [unchecked file]: one line per repo of DONE_CLAIM_REPO_DIRS (default the
# repo holding this tree): "<top dir> <trunk ref>", fetched first (with
# origin's notes refs, SPL-2560) unless DONE_CLAIM_FETCH=0; a local-trunk repo
# (SPL-3020) is its local branch, unfetched. A repo that cannot be read is a FATAL: a missing clone
# must not turn every sha into an alert. Then the cnf's customer repos whose
# clone is on this box (spl_done_claim_landed_repos, SPL-2420).
spl_done_claim_repos() {
  local d top ref rc=0 listed=""
  # shellcheck disable=SC2086 # a space-separated list, split on purpose
  for d in ${DONE_CLAIM_REPO_DIRS:-$PROJ_PATH}; do
    top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || { do_log "FATAL $d is not a git repo" >&2; rc=1; continue; }
    if ref="$(spl_done_claim_local_trunk "$top")"; then echo "$top $ref"; listed+="$top "; continue; fi
    if [[ "${DONE_CLAIM_FETCH:-1}" == 1 ]]; then
      git -C "$top" fetch -q origin 2>/dev/null || { do_log "FATAL git fetch origin failed in $top" >&2; rc=1; continue; }
      git -C "$top" fetch -q origin '+refs/notes/*:refs/done-claim/notes/*' 2>/dev/null ||
        do_log "WARN git fetch of the notes refs failed in $top: a notes sha may alert" >&2
    fi
    ref=""
    for ref in origin/master origin/main; do git -C "$top" rev-parse -q --verify "$ref^{commit}" >/dev/null && break; ref=""; done
    [[ -n "$ref" ]] || { do_log "FATAL $top has neither origin/master nor origin/main" >&2; rc=1; continue; }
    echo "$top $ref"; listed+="$top "
  done
  spl_done_claim_landed_repos "$listed" "${1:-/dev/null}" || rc=1
  return $rc
}

# spl_done_claim_lane_repos <root> <due file> <repos file>: SPL-2930 (c-179's
# sha a486355b0 and c-189's own repo alerted "not in the repository",
# 10-22): appends to <repos file> each sender lane's OWN repo not yet in it
# (same git common dir), "<top> <trunk>", fetched unless DONE_CLAIM_FETCH=0.
# No cnf list: the repo comes from the lane's worktree. A failed fetch (an
# https origin with no credential) keeps its last fetched trunk and prints
# "<lane>\t<top> <trunk>" for each lane judged on it; a repo with no trunk
# is skipped with a WARN, never a FATAL. SPL-3020: [unchecked file] gets
# "R\t<top>\t<why>" per repo whose fetch failed and "L\t<lane>\t<why>" per
# lane whose own repo was not read; a local-trunk repo is its local branch.
# SPL-5248: an own repo that is the clone of a GitHub-only repo of [gh file]
# (spl_done_claim_gh_clone) is not read, never fetched: read on GitHub.
spl_done_claim_lane_repos() {
  local have="" stale="" top ref c id wt
  while read -r top ref; do c="$(spl_done_claim_common "$top")" && have+="$c"$'\n'; done <"$3"
  while read -r id; do
    c=""
    while read -r wt; do c="$(spl_done_claim_common "$wt")" && break; done < <(spl_done_claim_lane_wt "$1" "$id")
    [[ -n "$c" ]] || { printf 'L\t%s\town repo not found (no worktree in registry.tsv or workdirs.tsv)\n' "$id" >>"${4:-/dev/null}"; continue; }
    if grep -qxF -- "$c" <<<"$have"; then
      awk -F'\t' -v c="$c" -v id="$id" '$1 == c { print id "\t" $2 }' <<<"$stale"
      continue
    fi
    have+="$c"$'\n'
    top="${c%/.git}"
    spl_done_claim_gh_clone "$top" "${5:-}" && continue
    if ref="$(spl_done_claim_local_trunk "$top")"; then echo "$top $ref" >>"$3"; continue; fi
    ref=""
    for ref in origin/master origin/main; do git -C "$top" rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1 && break; ref=""; done
    if [[ -z "$ref" ]]; then
      do_log "WARN $id's own repo $(spl_landed_repo_shown "$top" "$top") has neither origin/master nor origin/main: not read" >&2
      printf 'L\t%s\town repo %s has no trunk\n' "$id" "$(spl_landed_repo_shown "$top" "$top")" >>"${4:-/dev/null}"; continue
    fi
    if [[ "${DONE_CLAIM_FETCH:-1}" == 1 ]] &&
      ! GIT_TERMINAL_PROMPT=0 timeout 60 git -C "$top" fetch -q origin </dev/null >/dev/null 2>&1; then
      do_log "WARN git fetch origin failed in $(spl_landed_repo_shown "$top" "$top") ($id's own repo): its last fetched $ref counts" >&2
      stale+="$c"$'\t'"$top $ref"$'\n'
      printf 'R\t%s\tgit fetch failed in %s\n' "$top" "$(spl_landed_repo_shown "$top" "$top")" >>"${4:-/dev/null}"
      printf '%s\t%s %s\n' "$id" "$top" "$ref"
    fi
    echo "$top $ref" >>"$3"
  done < <(cut -f2 "$2" | sed 's/@.*//' | sort -u)
}

# spl_done_claim_lane_wt <root> <lane id>: the lane's worktree dirs, newest
# first: its registry.tsv row (col 4), then its workdirs.tsv worktree rows by
# finished_at (an id is recycled: the newest that still exists wins).
spl_done_claim_lane_wt() {
  awk -F'\t' -v id="$2" '$1 == id && $4 != "" { print $4 }' "$1/registry.tsv" 2>/dev/null
  awk -F'\t' -v id="$2" '!/^#/ && $2 == "worktree" && $3 == id && $1 != "" { print $6 "\t" $1 }' "$1/workdirs.tsv" 2>/dev/null |
    sort -r | cut -f2
}

# spl_done_claim_common <dir>: the absolute git common dir of <dir> (a
# worktree and its main clone share it), else false.
spl_done_claim_common() {
  [[ -d "$1" ]] && git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null
}

# spl_done_claim_stale <stale file> <from>: "own repo <top> not fetched,
# judged on its last fetched <trunk>" when the lane's own repo failed its fetch;
# a workspace clone reads "a workspace repo" (spl_landed_repo_shown, SPL-10019).
# The path ends at the LAST blank: it may hold one, the trunk never does.
spl_done_claim_stale() {
  local line top ref
  [[ -s "$1" ]] || return 0
  read -r line < <(awk -F'\t' -v id="${2%@*}" '$1 == id { print $2; exit }' "$1" 2>/dev/null) || return 0
  top="${line% *}" ref="${line#"$top"}" ref="${ref# }"
  echo "own repo $(spl_landed_repo_shown "$top" "$top") not fetched, judged on its last fetched $ref"
}

# spl_done_claim_landed_repos "<tops already listed> ": "<clone> origin/<trunk>"
# per customer repo the cnf knows (env.box.landed_repos, a hosted site's
# src_dir), resolved by the one shared spl_landed_repo / spl_landed_repo_trunk
# (spl-lane-issue.func.sh) that do_spl_lane_issue and the **Live** proof use:
# a sha on one of their trunks has landed (c-578's csi-rel sha, 10-17). A clone
# on another box is that box's (skipped); a failed fetch warns and keeps the
# clone's last fetched trunk (an "R" row in [unchecked file], SPL-3020), a
# missing trunk is a FATAL; a local-trunk clone is its local branch, unfetched.
# A GitHub-only row (gh:<owner>/<repo>, SPL-4471) has no clone to read: skipped.
spl_done_claim_landed_repos() {
  local n row clone trunk shown rc=0 skip=" ${1:-}"
  while IFS=$'\t' read -r n _; do
    row="$(spl_landed_repo "$n" 2>/dev/null)" || continue
    clone="${row%%$'\t'*}"
    [[ "$clone" == gh:* ]] && continue
    [[ "$skip" == *" $clone "* ]] && continue
    skip+="$clone "
    if trunk="$(spl_done_claim_local_trunk "$clone")"; then echo "$clone $trunk"; continue; fi
    if [[ "${DONE_CLAIM_FETCH:-1}" == 1 ]] && trunk="$(spl_landed_repo_trunk "$n" "$clone" "${row#*$'\t'}" 2>/dev/null)"; then :
    else
      if [[ "${DONE_CLAIM_FETCH:-1}" == 1 ]]; then
        shown="$(spl_landed_repo_shown "$clone" "$clone")"
        do_log "WARN git fetch origin failed in $(spl_landed_repo_shown "$clone ($n)" "$clone"): its last fetched trunk counts" >&2
        printf 'R\t%s\tgit fetch failed in %s\n' "$clone" "$shown" >>"${2:-/dev/null}"
      fi
      trunk="$(SLR_NO_FETCH=1 spl_landed_repo_trunk "$n" "$clone" "${row#*$'\t'}")" || { rc=1; continue; }
    fi
    echo "$clone origin/$trunk"
  done < <(spl_landed_repo_rows)
  return $rc
}

# spl_done_claim_gh_repos [unchecked file]: SPL-5248 (c-865's sha
# cd0d7dfc9 alerted "not an object in any repository" twice, 11-10: the box's
# clone of that GitHub-only repo was never fetched). One line per GitHub-only
# landed repo (a gh:<owner>/<repo> row of spl_landed_repo_rows, SPL-4471):
# "<owner>/<repo> <trunk> <name>", its trunk read on GitHub by the shared
# spl_landed_repo_gh_trunk (do_spl_lane_issue, the Live proof). A repo gh
# cannot read is "<owner>/<repo> - <name>" plus an "R" row in [unchecked
# file] (SPL-3020): a sha known nowhere else is then not checked, never an
# alert. No git command runs here, and none in that repo's clone.
spl_done_claim_gh_repos() {
  local n c t why
  while IFS=$'\t' read -r n c t _; do
    [[ "$c" == gh:* ]] || continue
    [[ "$t" == - ]] && t=""
    if t="$(spl_landed_repo_gh_trunk "$n" "${c#gh:}" "$t" 2>/dev/null)"; then echo "${c#gh:} $t $n"; continue; fi
    why="$(spl_landed_repo_gh_shown "$n" "${c#gh:}") not read (gh failed)"
    do_log "WARN $why: a sha found on no local trunk is not checked" >&2
    printf 'R\t%s\t%s\n' "$c" "$why" >>"${1:-/dev/null}"
    echo "${c#gh:} - $n"
  done < <(spl_landed_repo_rows 2>/dev/null)
}

# spl_done_claim_on_gh <gh file> <unchecked file> <sha>: true when <sha> is a
# commit on the trunk of a GitHub-only repo of <gh file>, read by the shared
# spl_landed_repo_gh_commit and the compare of spl_landed_repo_gh_on
# (base=trunk, head=sha: "behind" or "identical" is landed). A failed compare,
# or a failed lookup while the repo itself no longer answers, adds that repo's
# "R" row to <unchecked file> (the sha is then not checked) and skips the repo
# for the rest of the run. SPL-6460: a commit GitHub knows off the trunk
# ("ahead", "diverged") adds "<sha>\t<repo shown>\t<trunk>\t<review/* head>"
# to [seen file] (spl_done_claim_gh_seen): the note names that repo, never
# "not an object in any repository".
spl_done_claim_on_gh() {
  local repo t n full st why
  while read -r repo t n; do
    [[ "$t" != - ]] && ! grep -q -- "^R"$'\t'"gh:$repo"$'\t' "$2" 2>/dev/null || continue
    if full="$(spl_landed_repo_gh_commit "$repo" "$3")"; then
      st="$(spl_landed_repo_gh "$repo" "compare/$t...$full" .status)"
      [[ "$st" =~ ^(behind|identical)$ ]] && return 0
      [[ -n "$st" ]] && { spl_done_claim_gh_seen "$3" "$n" "$repo" "$t" "$full" >>"${4:-/dev/null}"; continue; }
      why="compare failed"
    else
      [[ -z "$(spl_landed_repo_gh "$repo" "" .full_name)" ]] || continue
      why="gh failed"
    fi
    printf 'R\tgh:%s\t%s not read (%s)\n' "$repo" "$(spl_landed_repo_gh_shown "$n" "$repo")" "$why" >>"$2"
  done <"$1"
  return 1
}

# spl_done_claim_gh_seen <sha> <name> <owner/repo> <trunk> <full sha>: one
# [seen file] row; the head is the first review/* branch whose head is the
# commit on GitHub (branches-where-head), else "-".
spl_done_claim_gh_seen() {
  local b
  b="$(spl_landed_repo_gh "$3" "commits/$5/branches-where-head" '.[].name')"
  b="$(grep -m1 '^review/' <<<"$b")" || b=-
  printf '%s\t%s\t%s\t%s\n' "$1" "$(spl_landed_repo_gh_shown "$2" "$3")" "$4" "$b"
}

# spl_done_claim_gh_clone <path> <gh file>: true when <path> is the clone of a
# GitHub-only repo of <gh file>: its basename is that row's name or repo
# (/opt/<org>/<repo>). Decided from the path alone: such a clone is never
# fetched, so its trunk is stale (one such clone's origin/master was 4 days behind,
# 11-10), and no git command may run in it; its shas are read on GitHub.
spl_done_claim_gh_clone() {
  local b="${1%/}" repo t n
  b="${b##*/}"
  [[ -n "$b" && -r "${2:-}" ]] || return 1
  while read -r repo t n; do
    [[ "$b" == "$n" || "$b" == "${repo#*/}" ]] && return 0
  done <"$2"
  return 1
}

# spl_done_claim_missing <repos file> <shas>: the shas on no repo's trunk. A
# sha that resolves in a repo has landed when it is an ancestor of its trunk,
# or when `git cherry` marks it "-": the same patch (patch-id) is on the trunk
# under another sha, as a review-branch sha after the rebase that landed it.
# In a commit-only repo (spl_done_claim_on_any_branch) any local branch counts.
# SPL-5248: a sha on no local trunk is then read on GitHub, on the trunk of
# each GitHub-only landed repo of [gh file] (spl_done_claim_on_gh); one GitHub
# knows off its trunk is a row of [seen file] (SPL-6460).
spl_done_claim_missing() {
  local s full top ref ok out=()
  for s in $2; do
    ok=0
    while read -r top ref; do
      full="$(git -C "$top" rev-parse -q --verify "$s^{commit}" 2>/dev/null)" || continue
      if git -C "$top" merge-base --is-ancestor "$full" "$ref" 2>/dev/null ||
        git -C "$top" cherry "$ref" "$full" "$full^" 2>/dev/null | grep -x -- "- $full" >/dev/null ||
        spl_done_claim_on_any_branch "$top" "$full"; then ok=1; break; fi
    done <"$1"
    (( ok )) || { [[ -n "${3:-}" ]] && spl_done_claim_on_gh "$3" "${4:-/dev/null}" "$s" "${5:-}"; } || out+=("$s")
  done
  echo "${out[*]}"
}

# spl_done_claim_on_any_branch <top> <full sha>: true when the clone says it is
# commit-only (`git config spool.landedOnAnyBranch true`, box-local like
# spool.localTrunk: work lands as commits on work branches, never on a trunk,
# SPL-3758) and a local branch contains the sha.
spl_done_claim_on_any_branch() {
  [[ "$(git -C "$1" config --bool --get spool.landedOnAnyBranch 2>/dev/null)" == true ]] &&
    [[ -n "$(git -C "$1" for-each-ref --count=1 --contains "$2" refs/heads 2>/dev/null)" ]]
}

# spl_done_claim_named <body> <repos file> [gh file]: "<top> <trunk>" per git clone on this
# box whose top dir the body names as an absolute path (c-761's "/opt/<org>/<repo>
# was fast-forwarded", SPL-3758) and that is not in <repos file> (same git common
# dir). Its trunks: its spool.localTrunk branch, else BOTH origin/master (else
# origin/main) and its local master (else main): read as it is, never fetched
# (c-761's clone could not fetch; its origin/master was stale and the sha was
# on its local master, pushed from there). SPL-5248: the clone of a GitHub-only
# repo of [gh file] (spl_done_claim_gh_clone) is never read: no git runs in it.
spl_done_claim_named() {
  local p top c have="" ref paths=""
  [[ "$1" == */* ]] && paths="$(tr '\037' '\n' <<<"$1" | grep -oE '(^|[^A-Za-z0-9._~/-])/[A-Za-z0-9._/-]+' | sed -E 's#^[^/]+##; s#[.]+$##' | sort -u | sed -n 1,20p)"
  [[ -n "$paths" ]] || return 0
  while read -r top ref; do c="$(spl_done_claim_common "$top")" && have+="$c"$'\n'; done <"$2"
  while read -r p; do
    p="${p%/}"
    spl_done_claim_gh_clone "$p" "${3:-}" && continue
    top="$(git -C "$p" rev-parse --show-toplevel 2>/dev/null)" && [[ "$top" == "$p" ]] || continue
    c="$(spl_done_claim_common "$top")" && ! grep -qxF -- "$c" <<<"$have" || continue
    have+="$c"$'\n'
    if ref="$(spl_done_claim_local_trunk "$top")"; then echo "$top $ref"; continue; fi
    c=""
    for ref in origin/master origin/main - refs/heads/master refs/heads/main; do
      [[ "$ref" == - ]] && { c=""; continue; }
      [[ -z "$c" ]] || continue
      git -C "$top" rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1 && echo "$top $ref" && c=1
    done
  done <<<"$paths"
  return 0
}

# spl_done_claim_listed <list file> <repos file> [gh file]: "<path> <ref>" per clone of
# the box-local <list file> (SPL-4085: one absolute path per line, # a
# comment) not yet in <repos file> (same git common dir) that sets
# spool.landedOnAnyBranch true or spool.localTrunk; <ref> its local trunk,
# else origin/master|main, else its local master|main, else HEAD (the
# any-branch rule judges its branches). Read only, never fetched: such a
# clone may never touch its remote. A listed clone with neither marker is
# skipped with a WARN (it would need a fetch). SPL-4836: a line's second
# column names <ref> itself, marker or not; one that resolves to no commit
# is a WARN and the clone is skipped. SPL-5248: a line naming the clone of a
# GitHub-only repo of [gh file] (spl_done_claim_gh_clone) is a WARN and runs
# no git command there; that repo's shas are read on GitHub. SPL-10019: <path>
# is the line's own path, here and in the WARNs, never the resolved top: a
# clone listed through a link keeps its real path out of every note and row.
spl_done_claim_listed() {
  local p want top c have="" ref
  [[ -f "$1" ]] || return 0
  while read -r top ref; do c="$(spl_done_claim_common "$top")" && have+="$c"$'\n'; done <"$2"
  while read -r p want _; do
    [[ "$p" == /* ]] || continue
    if spl_done_claim_gh_clone "$p" "${3:-}"; then
      do_log "WARN $1 lists $p, the clone of a GitHub-only landed repo: never read here (no git command), its shas are read on GitHub" >&2; continue
    fi
    top="$(git -C "$p" rev-parse --show-toplevel 2>/dev/null)" || { do_log "WARN $1 lists $p, no git clone: skipped" >&2; continue; }
    c="$(spl_done_claim_common "$top")" && ! grep -qxF -- "$c" <<<"$have" || continue
    have+="$c"$'\n'
    if [[ -n "$want" ]]; then
      if git -C "$top" rev-parse -q --verify "$want^{commit}" >/dev/null 2>&1; then echo "$p $want"
      else do_log "WARN $1 names $want for $p, no commit: skipped" >&2; fi
      continue
    fi
    if ref="$(spl_done_claim_local_trunk "$top")"; then echo "$p $ref"; continue; fi
    if [[ "$(git -C "$top" config --bool --get spool.landedOnAnyBranch 2>/dev/null)" != true ]]; then
      do_log "WARN $1 lists $p, which sets neither spool.landedOnAnyBranch nor spool.localTrunk: skipped" >&2; continue
    fi
    for ref in origin/master origin/main refs/heads/master refs/heads/main HEAD; do
      git -C "$top" rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1 && break
    done
    echo "$p $ref"
  done < <(sed -e 's/#.*//' "$1")
}

# spl_done_claim_local_trunk <top>: "refs/heads/<branch>" when the clone says
# its trunk is local by design (`git config spool.localTrunk <branch>`, never
# pushed from this box, SPL-3020) and that branch exists; else false.
spl_done_claim_local_trunk() {
  local b
  b="$(git -C "$1" config --get spool.localTrunk 2>/dev/null)" && [[ "$b" =~ ^[A-Za-z0-9._/-]+$ ]] || return 1
  git -C "$1" rev-parse -q --verify "refs/heads/$b^{commit}" >/dev/null 2>&1 || return 1
  echo "refs/heads/$b"
}

# spl_done_claim_unchecked <repos file> <unchecked file> <lane id> <shas> [unfetched file]:
# "<sha>\t<why>" per sha of <shas> (all on no trunk) the check could not judge
# (SPL-3020): it resolves only in a repo whose fetch failed (an "R" row), or it
# is no object in any repo while the lane's own repo was not read ("L" row) or
# any repo failed its fetch, or (SPL-7009) while a repo of [unfetched file]
# ("<top> <ref>": a listed or named clone, read unfetched by design) was read:
# "<top> cannot be fetched here". A sha in a repo read fresh is not listed.
spl_done_claim_unchecked() {
  local s top ref why lw="" hit
  [[ -s "$2" ]] && lw="$(awk -F'\t' -v id="$3" '$1 == "L" && $2 == id { print $3; exit }' "$2" 2>/dev/null)"
  for s in $4; do
    why="" hit=0
    while read -r top ref; do
      git -C "$top" rev-parse -q --verify "$s^{commit}" >/dev/null 2>&1 || continue
      hit=1
      [[ -s "$2" ]] && why="$(awk -F'\t' -v t="$top" '$1 == "R" && $2 == t { print $3; exit }' "$2" 2>/dev/null)"
      [[ -n "$why" ]] && break
    done <"$1"
    if (( ! hit )); then
      why="$lw"
      [[ -n "$why" || ! -s "$2" ]] || why="$(awk -F'\t' '$1 == "R" { printf "%s%s", (n++ ? ", " : ""), $3 }' "$2" 2>/dev/null)"
      [[ -n "$why" ]] || why="$(spl_done_claim_on "${5:-/dev/null}" " cannot be fetched here")"
    fi
    if [[ -n "$why" ]]; then printf '%s\t%s\n' "$s" "$why"; fi
  done
  return 0
}

# spl_done_claim_minus <shas> <unchecked rows>: <shas> without the unchecked ones.
spl_done_claim_minus() {
  local s out=()
  for s in $1; do grep -q -- "^$s"$'\t' <<<"$2" || out+=("$s"); done
  echo "${out[*]}"
}

# spl_done_claim_unchk_text <unchecked rows>: "not checked (<why>): <sha>; ...".
spl_done_claim_unchk_text() {
  awk -F'\t' 'NF { printf "%snot checked (%s): %s", (n++ ? "; " : ""), $2, $1 }' <<<"$1"
}

# spl_done_claim_unknown <repos file> <shas> [seen file]: the shas that are no
# object in any repo (a pre-rebase sha of another tree), as against an
# unpushed one. A sha GitHub knows off a trunk ([seen file], SPL-6460) is known.
spl_done_claim_unknown() {
  local s top ref ok out=()
  for s in $2; do
    ok=0
    grep -q -- "^$s"$'\t' "${3:-/dev/null}" 2>/dev/null && continue
    while read -r top ref; do
      git -C "$top" cat-file -e "$s^{object}" 2>/dev/null && { ok=1; break; }
    done <"$1"
    (( ok )) || out+=("$s")
  done
  echo "${out[*]}"
}

# spl_done_claim_since <root> <lane id> <now>: the lane's spawn epoch from
# <root>/registry.tsv (col 5, 20261017T082257Z), else <now> - 48 h.
spl_done_claim_since() {
  local t e
  t="$(awk -F'\t' -v id="$2" '$1 == id { print $5; exit }' "$1/registry.tsv" 2>/dev/null)"
  if [[ "$t" =~ ^([0-9]{4})([0-9]{2})([0-9]{2})T([0-9]{2})([0-9]{2})([0-9]{2})Z$ ]] &&
    e="$(date -u -d "${BASH_REMATCH[1]}-${BASH_REMATCH[2]}-${BASH_REMATCH[3]} ${BASH_REMATCH[4]}:${BASH_REMATCH[5]}:${BASH_REMATCH[6]}" +%s 2>/dev/null)"; then
    echo "$e"
  else
    echo "$(($3 - 48 * 3600))"
  fi
}

# spl_done_claim_rewrite <repos file> <body> <since epoch>: true when EXACTLY
# one trunk commit committed at or after <since> carries an issue key
# (SPL-n) of <body> in its subject (SPL-2327): the rewritten sha's landing.
spl_done_claim_rewrite() {
  local keys top ref hits=""
  keys="$(grep -oE 'SPL-[0-9]+' <<<"$2" | sort -u | sed -E 's/$/([^0-9]|$)/' | paste -sd'|' -)"
  [[ -n "$keys" ]] || return 1
  while read -r top ref; do
    hits+="$(git -C "$top" log --format='%ct %H %s' "$ref" 2>/dev/null |
      awk -v lo="$3" -v re="$keys" '$1 + 0 >= lo + 0 && $0 ~ re { print $2 }')"$'\n'
  done <"$1"
  [[ "$(grep -c . <<<"$(sort -u <<<"$hits")")" == 1 ]]
}

# spl_done_claim_doc <body>: true when <body> (lines split on \x1f) names a
# doc-store doc by a label (SPL-5724, c-717's 7bbd40b6 and de8b6dec: a qto
# doc, "the DB is the source", spec 113): "doc id" / "doc-id" / "qto doc
# [id]" before a UUID or its 8-hex head, or a line that starts "doc:" with
# one. Asked only of a result with no sha; free prose never decides it.
spl_done_claim_doc() {
  local id='[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|[0-9a-f]{8}' end='([^[:alnum:]-]|$)'
  grep -qiE "(^|[^[:alnum:]_-])(qto doc( id)?|doc[ _-]id)[[:space:]:*_\`]*($id)$end|^[[:space:]>*_\`-]*doc:[[:space:]*_\`]*($id)$end" \
    <<<"${1//$'\037'/$'\n'}"
}

# spl_done_claim_r7 <body>: true when the first non-blank line of <body> (lines
# split on \x1f) is an R7 review line, `review: <id>[@<box>] [<vendor>]
# PASS|FAIL ...` (SPL-2916, m-120's f6471a6c): a review, never a done-claim.
spl_done_claim_r7() {
  [[ "$1" == *"review: "* ]] || return 1
  local first rx='^[[:space:]>*_`-]*review: [cmagq]-[0-9]{3,}(@[A-Za-z0-9._-]+)?( [a-z]+)? (PASS|FAIL)([[:space:]]|$)'
  first="$(awk 'NF { print; exit }' <<<"${1//$'\037'/$'\n'}")"
  [[ "$first" =~ $rx ]]
}

# spl_done_claim_seats <root> <repos file>: the lane ids whose LATEST slug
# marks a seat, reviewer or plan lane (SPL-2313): its last word, once a
# trailing vendor, "takeover" or spl key is cut, is seat[N], review[er] or
# plan[ner] (a-321-c002-radar-r7-reviewer-agy yes, m-341-c002-done-claim-skip-
# seat-lanes no; measured on 241 slugs of both boxes, 10-17). Ids are recycled
# (SPL-2916: m-120 of the other box, a reviewer, alerted on an older code slug of its id), so
# the slug is the latest one: the branches of the id's live worktrees <id>-<slug>
# (every one must mark it); else, its live worktree detached, its newest local
# branch <id>-<slug> by tip commit date (a spawn branches off the trunk of its
# day); else its newest worktree row of <root>/workdirs.tsv (agent, branch,
# finished_at; an empty branch reads the newest local branch). An id whose
# latest slug is a code slug, or that has none, is not listed. SPL-3261
# (a-709's 4c4de307): a rotation's branch <id>-rotate[-N] is no slug, so the
# id keeps its previous one; an id whose only rows are rotation rows reads its
# newest other local branch <id>-<slug>.
spl_done_claim_seats() {
  local top ref
  {
    while read -r top ref; do
      git -C "$top" worktree list --porcelain 2>/dev/null | awk '
        /^worktree / { n = split($2, p, "/"); id = p[n] }
        /^branch refs\/heads\/[cmagq]-[0-9]+-/ { b = substr($2, 12); match(b, /^[cmagq]-[0-9]+/); print "L\t" substr(b, 1, RLENGTH) "\t" b }
        /^detached$/ && id ~ /^[cmagq]-[0-9]+$/ { print "D\t" id "\t" }'
      git -C "$top" for-each-ref --format='%(committerdate:unix) %(refname:short)' refs/heads/ 2>/dev/null |
        sed -nE 's#^([0-9]+) (([cmagq]-[0-9]+)-.+)$#B\t\3\t\2\t\1#p'
    done <"$2"
    [[ -f "$1/workdirs.tsv" ]] &&
      awk -F'\t' '!/^#/ && $2 == "worktree" && $3 ~ /^[cmagq]-[0-9]+$/ { print "R\t" $3 "\t" $5 "\t" $6 }' "$1/workdirs.tsv"
  } | awk -F'\t' '
    function seat(s) {
      while (sub(/-(claude|agy|mistral|grok|qwen|takeover|spl-?[0-9]+)$/, "", s)) ;
      return s ~ /-(seat[0-9]*|review|reviewer|plan|planner)$/
    }
    $1 != "D" && $3 ~ /^[cmagq]-[0-9]+-rotate(-[0-9]+)?$/ { rot[$2] = 1; next }
    $1 == "L" { live[$2] = 1; if (!seat($3)) code[$2] = 1; next }
    $1 == "D" { det[$2] = 1; next }
    $1 == "B" { if (!($2 in bt) || $4 + 0 >= bt[$2]) { bt[$2] = $4 + 0; bb[$2] = $3 }; next }
    $1 == "R" { if (!($2 in rt) || ($4 "") >= rt[$2]) { rt[$2] = $4 ""; rb[$2] = $3 }; next }
    END {
      for (id in live) if (!(id in code)) print id
      for (id in det) if (!(id in live) && (id in bb) && seat(bb[id])) print id
      for (id in rt) if (!(id in live) && !(id in det)) {
        s = (rb[id] != "" ? rb[id] : bb[id]); if (s != "" && seat(s)) print id
      }
      for (id in rot) if (!(id in live) && !(id in det) && !(id in rt) && (id in bb) && seat(bb[id])) print id
    }' | sort -u
}

# spl_done_claim_unparked <repos file> <live ids file> <shas> [sender id]: the
# shas NOT on a remote branch origin/[review/|wip/]<id>-... of a lane in <live
# ids>: a plan lane's sha waiting there for a go is pending, not missing
# (SPL-2313). SPL-3116: origin/review/<topic>... or origin/wip/<topic>... with
# no lane id (c-912's review/s107-v2-t020) is the sender's own branch.
# SPL-3261 (a-709's review of c-906's review/r19-04-...): it is also the branch
# of each lane of [root]/registry.tsv whose worktree branch ends in -<topic>.
# SPL-4085 (c-533's e86a4c096, amended into its review sha 39cc35093): a sha
# on no branch whose stable patch-id is that of a parked sha of <shas> is
# parked with it.
spl_done_claim_unparked() {
  local s full top ref ids brs ok p out=()
  local -A pid=() at=()
  for s in $3; do
    ok=0
    while read -r top ref; do
      full="$(git -C "$top" rev-parse -q --verify "$s^{commit}" 2>/dev/null)" || continue
      brs="$(git -C "$top" branch -r --contains "$full" --format='%(refname:short)' 2>/dev/null)"
      [[ -z "$brs" && -z "$(git -C "$top" branch --contains "$full" 2>/dev/null)" ]] && at[$s]="$top"
      ids="$(sed -nE -e 's#^origin/((review|wip)/)?([cmagq]-[0-9]+)-.*#\3#p;t' -e "s#^origin/(review|wip)/.+#${4:-}#p" <<<"$brs")"
      ids+=$'\n'"$(spl_done_claim_topic_lanes "${5:-}" "$brs")"
      grep -qxFf "$2" <<<"$ids" && { ok=1; p="$(spl_done_claim_patch_id "$top" "$full")" && [[ -n "$p" ]] && pid[$p]=1; break; }
    done <"$1"
    (( ok )) || out+=("$s")
  done
  local left=()
  for s in "${out[@]}"; do
    if [[ -n "${at[$s]:-}" && ${#pid[@]} -gt 0 ]] && p="$(spl_done_claim_patch_id "${at[$s]}" "$s")" && [[ -n "$p" && -n "${pid[$p]:-}" ]]; then continue; fi
    left+=("$s")
  done
  echo "${left[*]}"
}

# spl_done_claim_topic_lanes <root> <remote branches>: the lane ids of
# <root>/registry.tsv whose worktree (col 4) is on a branch ending in -<topic>,
# for each origin/review/<topic> or origin/wip/<topic> with no lane id.
spl_done_claim_topic_lanes() {
  local tp lid lwt b
  [[ -n "$1" && -f "$1/registry.tsv" ]] || return 0
  sed -nE 's#^origin/(review|wip)/(.+)#\2#p' <<<"$2" | grep -vE '^[cmagq]-[0-9]+-' | while read -r tp; do
    while IFS=$'\t' read -r lid lwt; do
      b="$(git -C "$lwt" rev-parse --abbrev-ref HEAD 2>/dev/null)" && [[ "$b" == *"-$tp" ]] && echo "$lid"
    done < <(awk -F'\t' '$1 ~ /^[cmagq]-[0-9]+$/ && $4 != "" { print $1 "\t" $4 }' "$1/registry.tsv")
  done
}

# spl_done_claim_on_review <repos file> <shas>: "<sha>\t<branch>\t<trunk>" per
# sha of <shas> (all on no trunk) that `git branch -r --contains` finds on an
# origin/review/* branch (its first, by name), <trunk> the repo's trunk without
# "origin/" (SPL-3673: c-271's 8cf3fef52 on origin/review/grok-dispatch-grade).
# SPL-4085 (c-533's e86a4c096, amended into 39cc35093): a sha on no branch
# whose `git patch-id --stable` is that of one found on origin/review/* is on
# that branch, "<branch> (same patch as <sha>)".
spl_done_claim_on_review() {
  local s full top ref b p
  local -A row=() pid=() at=()
  for s in $2; do
    while read -r top ref; do
      full="$(git -C "$top" rev-parse -q --verify "$s^{commit}" 2>/dev/null)" || continue
      at[$s]="$top"$'\t'"${ref#origin/}"
      b="$(git -C "$top" branch -r --contains "$full" --format='%(refname:short)' 2>/dev/null)"
      b="$(grep -m1 '^origin/review/' <<<"$b")" || continue
      row[$s]="$s"$'\t'"$b"$'\t'"${ref#origin/}"
      p="$(spl_done_claim_patch_id "$top" "$full")" && [[ -n "$p" ]] && pid[$p]="$b (same patch as $s)"
      break
    done <"$1"
  done
  for s in $2; do
    if [[ -z "${row[$s]:-}" && -n "${at[$s]:-}" && ${#pid[@]} -gt 0 ]]; then
      p="$(spl_done_claim_patch_id "${at[$s]%%$'\t'*}" "$s")"
      [[ -n "$p" && -n "${pid[$p]:-}" ]] && row[$s]="$s"$'\t'"${pid[$p]}"$'\t'"${at[$s]#*$'\t'}"
    fi
    [[ -n "${row[$s]:-}" ]] && printf '%s\n' "${row[$s]}"
  done
  return 0
}

# spl_done_claim_patch_id <top> <sha>: the commit's stable patch-id, else empty.
spl_done_claim_patch_id() {
  git -C "$1" show "$2" 2>/dev/null | git patch-id --stable 2>/dev/null | awk '{ print $1; exit }'
}

# spl_done_claim_rebased <repos file> <body> <shas> <missing shas>: <missing
# shas> without the pre-rebase heads of a trunk sha the same result names
# (SPL-7639 round 3: c-845's LANDED 87d5fe92 named its landed sha 04156a4da0
# and its review head 805faae2b0, rebased, so `git cherry` did not match it).
# A missing sha is such a head only when
# - it is on an origin/review/* branch and a trunk sha of <shas> (one not
#   missing) has its stable patch-id, or its subject and changed paths
#   (c-845's pair: same subject, same 5 paths, patch-ids differ), or
# - the body marks it "<old> -> <trunk sha>", <trunk sha> one of those.
# A body with a claim line (spl_done_claim_label) keeps its rule: every sha on
# it must be on a trunk, none is dropped. Any other missing sha stays missing,
# a trunk sha quoted beside it or not (round 2's any-sha rule, rejected:
# "rebased onto <trunk sha>, landed <unlanded sha>" hid a real missed land).
spl_done_claim_rebased() {
  local s l o n top ref full lf keep out=() trunk=() pairs
  [[ -n "$4" && -z "$(spl_done_claim_label "$2" "$1")" ]] || { echo "$4"; return 0; }
  for l in $3; do [[ " $4 " == *" $l "* ]] || trunk+=("$l"); done
  (( ${#trunk[@]} )) || { echo "$4"; return 0; }
  pairs="$(tr '\037' '\n' <<<"$2" | grep -oE '(^|[^0-9a-zA-Z])[0-9a-f]{7,40}[[:space:]]*->[[:space:]]*[0-9a-f]{7,40}([^0-9a-zA-Z]|$)' |
    grep -oE '[0-9a-f]{7,40}[[:space:]]*->[[:space:]]*[0-9a-f]{7,40}' | sed -E 's/[[:space:]]*->[[:space:]]*/ /')"
  for s in $4; do
    keep=1
    while read -r o n; do
      [[ -n "$o" && ( "$o" == "$s"* || "$s" == "$o"* ) ]] || continue
      for l in "${trunk[@]}"; do [[ "$n" == "$l"* || "$l" == "$n"* ]] && keep=0; done
    done <<<"$pairs"
    while (( keep )) && read -r top ref; do
      full="$(git -C "$top" rev-parse -q --verify "$s^{commit}" 2>/dev/null)" || continue
      [[ -n "$(git -C "$top" branch -r --list 'origin/review/*' --contains "$full" 2>/dev/null)" ]] || continue
      for l in "${trunk[@]}"; do
        lf="$(git -C "$top" rev-parse -q --verify "$l^{commit}" 2>/dev/null)" || continue
        spl_done_claim_same_change "$top" "$full" "$lf" && { keep=0; break; }
      done
    done <"$1"
    (( keep )) && out+=("$s")
  done
  echo "${out[*]}"
}

# spl_done_claim_same_change <top> <sha a> <sha b>: true when the two commits
# carry one change: the same stable patch-id, or the same subject and the
# same changed paths (a rebase that changed the context of a hunk).
spl_done_claim_same_change() {
  local pa pb
  pa="$(spl_done_claim_patch_id "$1" "$2")" && pb="$(spl_done_claim_patch_id "$1" "$3")"
  [[ -n "$pa" && "$pa" == "$pb" ]] && return 0
  [[ "$(git -C "$1" log -1 --format=%s "$2" 2>/dev/null)" == "$(git -C "$1" log -1 --format=%s "$3" 2>/dev/null)" ]] || return 1
  pa="$(git -C "$1" diff-tree --no-commit-id --name-only -r "$2" 2>/dev/null)" && pb="$(git -C "$1" diff-tree --no-commit-id --name-only -r "$3" 2>/dev/null)" &&
    [[ -n "$pa" && "$pa" == "$pb" ]]
}

# spl_done_claim_unlanded <body>: true when the result itself says its sha is
# not landed: "not (yet) on|in master|main|trunk", "not (yet) landed",
# "unlanded" or "on a|the review branch" (SPL-3673: c-271's 68039e73 "on a
# review branch, not on master"). A bare "review" is not one: a "review
# request" names no state. SPL-7639 (c-845's READY 1852e275): a body whose
# first line starts with the word READY is a review request for a head that
# is by definition not on the trunk.
spl_done_claim_unlanded() {
  [[ "${1%%$'\037'*}" =~ ^[[:space:]*_\`#-]*READY([^A-Za-z0-9]|$) ]] && return 0
  grep -qiE '(^|[^a-z])(not (yet )?(on|in) (origin/)?(master|main|trunk)|not (yet )?landed|unlanded|on (a|the) review branch)([^a-z]|$)' <<<"${1//$'\037'/$'\n'}"
}

# spl_done_claim_review_text <review rows>: "on review branch <b>, not on <trunk>: <sha> ...".
spl_done_claim_review_text() {
  awk -F'\t' 'NF { k = "on review branch " $2 ", not on " $3; if (!(k in s)) { o[++n] = k; s[k] = $1 } else s[k] = s[k] " " $1 }
    END { for (i = 1; i <= n; i++) printf "%s%s: %s", (i > 1 ? "; " : ""), o[i], s[o[i]] }' <<<"$1"
}

# spl_done_claim_quiet_cnf: the coding kinds ("C <kind>") and every known kind
# ("K <kind>") when the SPL-9988 rule is on for this box, else nothing. A switch
# or a list that cannot be read is one WARN and the rule is off.
spl_done_claim_quiet_cnf() {
  local cnf on code known
  declare -F spl_brief_header_kinds >/dev/null || source "$PROJ_PATH/src/bash/run/spl-brief-header-check.func.sh"
  cnf="$(spl_brief_header_cnf)"
  on="$(spl_box_key SPOOL_DONE_CLAIM_QUIET)"
  [[ -n "$on" ]] || on="$(yq -r '.env.box.done_claim_quiet.enabled' "$cnf" 2>/dev/null)"
  [[ "$on" =~ ^(off|false)$ ]] && return 0
  [[ "$on" =~ ^(on|true)$ ]] || { do_log "WARN SPOOL_DONE_CLAIM_QUIET / env.box.done_claim_quiet.enabled of $cnf is '$on', not on or off: every note goes to the holder" >&2; return 0; }
  code="$(yq -r '.env.box.brief_contract.kinds // [] | .[]' "$cnf" 2>/dev/null)"
  known="$(spl_brief_header_kinds "$cnf")"
  [[ -n "$code" && -n "$known" ]] || { do_log "WARN no brief_contract.kinds or agent_split_by_kind in $cnf: every note goes to the holder" >&2; return 0; }
  sed 's/^/C /' <<<"$code"
  printf 'K %s\n' $known review reviews code_review answer
}

# spl_done_claim_life <root> <registry dir> <lane id> <ts>: the lifetime dir of
# the generation of <lane id> that sent a message at <ts> (ids are reused): the
# live one (registry.tsv col 5, its spawn, not after <ts>), else the newest
# <root>/.retired/<id>.<spawned-utc>[.<n>] spawned by then; else nothing.
spl_done_claim_life() {
  local at g s
  at="${4%%.*}"; at="${at//[:-]/}"; at="${at%Z}Z"
  awk -F'\t' -v id="$3" -v at="$at" '$1 == id && ($5 "") <= (at "") { f = 1 } END { exit !f }' "$2/registry.tsv" 2>/dev/null &&
    { echo "$1/$3/lifetime"; return 0; }
  for g in "$1/.retired/$3".*; do
    s="${g##*/"$3".}"; s="${s%%.*}"
    [[ ! -d "$g/lifetime" || "$s" > "$at" ]] || printf '%s\t%s\n' "$s" "$g/lifetime"
  done | LC_ALL=C sort | tail -1 | cut -f2
}

# spl_done_claim_quiet <tmp> <root> <state> <dry> <msg id> <from> <ts> <task>
# <body> <missing shas>: SPL-9988, the verdict of a result that would alert:
# no-code, asked (would-ask in a dry run), answered, failed (retried next run);
# nothing = the note to the holder, as before the rule.
spl_done_claim_quiet() {
  local lane="${6%@*}" life gen kind first at asked="$3/asked.tsv" now="${DONE_CLAIM_NOW:-$(date +%s)}"
  [[ -f "$1/quiet" ]] || spl_done_claim_quiet_cnf >"$1/quiet"
  [[ -s "$1/quiet" ]] || return 0
  life="$(spl_done_claim_life "$2" "$1/reg" "$lane" "$7")"
  [[ -n "$life" && -r "$life/brief.md" ]] || { do_log "WARN no brief found for $lane's result $5: judged as before" >&2; return 0; }
  gen="${life%/lifetime}"
  declare -F spl_is_review_seat >/dev/null || source "$PROJ_PATH/src/bash/features/spawn-agents/lib/review-seat.inc.sh"
  SPOOL_ROOT="${gen%/*}" spl_is_review_seat "${gen##*/}" /nonexistent && { echo no-code; return 0; }
  [[ -z "${10}" ]] || return 0
  first="$(awk 'NF { print; exit }' <<<"${9//$'\037'/$'\n'}")"
  [[ "$first" =~ ^[^A-Za-z0-9]*((review|verdict)[*_]*:(.*[^A-Za-z])?)?(PASS|FAIL)([^A-Za-z]|$) ]] && { echo no-code; return 0; }
  declare -F spl_lane_mix_brief_kind >/dev/null || source "$PROJ_PATH/src/bash/run/spl-lane-mix.func.sh"
  kind="$(spl_lane_mix_brief_kind "$life/brief.md")"
  grep -qxF -- "K $kind" "$1/quiet" || { do_log "WARN $life/brief.md has no known Kind: ('$kind'), result $5: judged as before" >&2; return 0; }
  grep -qxF -- "C $kind" "$1/quiet" || { echo no-code; return 0; }
  [[ "$gen" == "$2/$lane" && ! "$first" =~ ^[^A-Za-z0-9]*BLOCKED([^A-Za-z]|$) ]] || return 0
  at="$(awk -F'\t' -v id="$5" -v l="$lane $8" '$1 == id || $2 == l { e = $3 } $1 == id { exit } END { print e }' "$asked" 2>/dev/null)"
  if grep -qxF -- "$lane $8" "$1/asks" 2>/dev/null; then # a second result on the task in this run shares the ask
    printf '%s\t%s\t%s\n' "$5" "$lane $8" "$now" >>"$asked"; echo asked
  elif [[ -n "$at" ]]; then
    at="$(date -u -d "@$at" +%Y-%m-%dT%H:%M:%SZ)"; [[ "$7" > "$at" ]] && at="$7"
    spl_done_claim_answered "$gen/outbox" "$8" "$at" && echo answered
  elif [[ "$4" == 1 ]]; then echo would-ask
  else
    # recorded first: a failed send is then the holder's note next run, never a second ask
    { mkdir -p "$3" && printf '%s\t%s\t%s\n' "$5" "$lane $8" "$now" >>"$asked" && echo "$lane $8" >>"$1/asks"; } || { echo failed; return 0; }
    printf 'done-claim check: your result %s (%s) names no sha\n\n- answer with a result on this task: `sha: <9-12 or 40 hex>` of what landed, or a line `no commit: <why>`\n- with neither by the next check (5 min) the dispatch holder is told (SPL-9988)\n' "$5" "$7" >"$1/ask"
    if spl_done_claim_send "$lane" "$1/ask" "$8" >&2; then echo asked; else echo failed; fi
  fi
  return 0
}

# spl_done_claim_answered <outbox> <task> <ts>: true when the lane sent a result
# on <task> at or after <ts> with a sha or a line that starts "no commit".
spl_done_claim_answered() {
  local b
  while IFS= read -r b; do
    grep -qiE '^[^A-Za-z0-9]*no commit([^A-Za-z]|$)' <<<"${b//$'\037'/$'\n'}" && return 0
    [[ -z "$(spl_done_claim_tokens <<<"$b")" ]] || return 0
  done < <(find "$1" -maxdepth 1 -name '*.json' -newermt "$3 - 1 minute" -exec jq -r --arg t "$2" --arg at "$3" \
    'select(.kind == "result" and (.task_id // "") == $t and .ts >= $at) | .body // "" | gsub("\n"; "\u001f")' {} + 2>/dev/null)
  return 1
}

# The recipient: DONE_CLAIM_TO, else the dispatch lease holder as the lease
# names it (<id>@<box> on a fleet), else LEASE_ORCH from lease.conf.
spl_done_claim_to() {
  [[ -n "${DONE_CLAIM_TO:-}" ]] && { echo "$DONE_CLAIM_TO"; return 0; }
  spl_lease_init ro || return 1
  spl_lease_conf
  spl_lease_read
  if [[ "$LH" != none && "$LH" != *@unreachable ]]; then echo "$LH"
  elif [[ -n "${LEASE_ORCH:-}" ]]; then echo "$LEASE_ORCH"
  else do_log "FATAL no dispatch lease holder and no LEASE_ORCH: nobody to tell"; return 1; fi
}

# spl_done_claim_note <lane> <msg id> <ts> <task> <missing shas> <repos file>
# [stale file] [unchecked rows]: the body. A sha that is no object in any repo says so
# (SPL-2327); a lane whose own repo failed its fetch says so (SPL-2930); a sha
# the check could not judge is listed apart, not counted (SPL-3020). A sha
# GitHub knows off a trunk ([seen file]) names its repo and head (SPL-6460).
spl_done_claim_note() {
  local s gone rv gh tr known=() what=() w
  gone=" $(spl_done_claim_unknown "$6" "$5" "${9:-}") "
  rv="$(spl_done_claim_on_review "$6" "$5")"
  gh="$(for s in $5; do grep -m1 -- "^$s"$'\t' "${9:-/dev/null}" 2>/dev/null; done)"
  for s in $5; do [[ "$gone" == *" $s "* ]] || grep -q -- "^$s"$'\t' <<<"$rv"$'\n'"$gh" || known+=("$s"); done
  gone="$(xargs <<<"$gone")"
  [[ -n "$5" ]] || what+=("names no sha (a commit sha is 9-12 or 40 hex digits, 8-digit forms are not read)")
  [[ ${#known[@]} -gt 0 ]] && w="${known[*]}" && what+=("sha ${w// /, } not in the repository")
  while IFS=$'\t' read -r s w tr; do [[ -n "$s" ]] && what+=("sha $s on review branch $w, not on $tr"); done <<<"$rv"
  while IFS=$'\t' read -r s w tr rv; do
    [[ -n "$s" ]] || continue
    if [[ "$rv" == - ]]; then rv=""; else rv=", on $rv"; fi
    what+=("sha $s in $w$rv, not on $tr")
  done <<<"$gh"
  [[ -n "$gone" ]] && what+=("sha ${gone// /, } not an object in any repository (a pre-rebase sha?)")
  w="${what[*]/%/;}"
  printf 'done-claim check: %s result %s (%s, task %s): %s\n\n' "$1" "$2" "$3" "${4:-none}" "${w%;}"
  printf -- '- checked %s min after the result, on: %s\n' "${DONE_CLAIM_AGE_MIN:-15}" "$(spl_done_claim_on "$6")"
  w="$(spl_done_claim_stale "${7:-/dev/null}" "$1")"
  [[ -n "$w" ]] && printf -- '- %s (git fetch failed)\n' "$w"
  [[ -n "${8:-}" ]] && printf -- '- not counted above: %s\n' "$(spl_done_claim_unchk_text "$8")"
  printf -- '- rule: a lane result names a sha on the trunk (SPL-2265); one note per message\n'
}

# spl_done_claim_on <repos file> [suffix]: "<top> <trunk>, ..." as a note
# shows it ([suffix] in place of " <trunk>"); a workspace clone (box map or
# box-side row) reads "a workspace repo" (spl_landed_repo_shown, SPL-10019).
# The repos file keeps the raw path: every git -C needs it. The path ends at
# the LAST blank, as in spl_done_claim_stale; a last line needs no newline.
spl_done_claim_on() {
  local line top ref txt=""
  [[ -r "$1" ]] || return 0
  while read -r line || [[ -n "$line" ]]; do
    top="${line% *}" ref="${line#"$top"}" ref="${ref# }"
    [[ -n "$top" ]] && txt+="${txt:+, }$(spl_landed_repo_shown "$top" "$top")${2- $ref}"
  done <"$1"
  printf '%s' "$txt"
}

# spl_done_claim_send <to> <body file> [task]: one spool note on task done-claim-check.
spl_done_claim_send() {
  local send="${DONE_CLAIM_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" bash "$send" --from "${DONE_CLAIM_FROM:-$(spl_role_seat 1)}" --to "$1" \
    --kind note --task "${3:-done-claim-check}" --body-file "$2" >/dev/null 2>&1 8>&- 9>&- ||
    { do_log "WARN could not send the done-claim note to $1"; return 1; }
}

# spl_done_claim_prune <ledger> <epoch>: drop rows older than <epoch>.
spl_done_claim_prune() {
  [[ -f "$1" ]] || return 0
  awk -F'\t' -v lo="$2" '$3 >= lo' "$1" >"$1.tmp.$$" && mv -f "$1.tmp.$$" "$1"
}
