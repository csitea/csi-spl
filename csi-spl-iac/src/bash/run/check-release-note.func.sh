#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description The pre-push part `release-note` (spec 065 L2, L11 the refusal):
# @description every commit in the pushed range must carry its release note as
# @description the six trailers of csi-spl-doc/doc/help/release-notes.md
# @description (Lay-What, Lay-How, Lay-Why, Tech-What, Tech-How, Tech-Why), one
# @description line each and never empty, in the LAST paragraph of the message --
# @description or one of that doc's special forms (section 3, spec 065 section 5.2):
# @description   merge      skipped (trunk is linear)
# @description   revert     the git revert message + Lay-Why
# @description   skip       'Release-Note: skip' + Lay-Why (test-, CI-only, baselines)
# @description   doc-only   every touched path is .md: Lay-What + Lay-Why
# @description REFUSE mode (spec 065 L11; owner HUM-10, t1 5a91349c, 2026-11-24:
# @description "Notes should be always required"): a commit that lacks its note
# @description fails the part, so the pre-push hook (and so do_spl_push_master)
# @description refuses the push, and the CI job `release-note` of workflow 10
# @description turns red on a push that skipped the hook. Each refusal names the
# @description commit, its kind and the missing or empty trailers. The L2 week of
# @description warnings is over; RELEASE_NOTE_MODE=warn is left for a measurement
# @description by hand only, the pre-push part never reads it.
# @description One machine-readable line per run:
# @description   RELEASE_NOTE_CHECK mode=<refuse|warn> base=<sha> head=<sha> commits=<n>
# @description     ok=<n> doc=<n> skip=<n> revert=<n> merge=<n> warn=<n>
# @description   (commits excludes merges; warn = the commits that lack their
# @description   note; compliance = (commits - warn) / commits)
# @description A git note on refs/notes/release-notes (release-notes.md section 4,
# @description the fix for a commit already on master, pushed by
# @description do_release_note_attach) stands in for the message's trailers in
# @description CI and for the ingest. The pre-push part ignores notes: before the
# @description push only the message counts, since no push of the lane carries a
# @description local note to origin (R7 c-890 W1).
# @description CI (workflow 10, job release-note) runs it with
# @description RELEASE_NOTE_BASE=switch: every commit after the one that made the
# @description part refuse (the commit that added _RN_SWITCH_MARK to this file).
# @description No cache: one git log reads the whole range and one awk judges it,
# @description so the process count does not grow with the range (SPL-10279); it is
# @description selected by the range having commits, not by paths.
# @param RELEASE_NOTE_TREE (optional) - checkout root, default $APP_PATH
# @param RELEASE_NOTE_BASE (optional) - range base, default $PRE_PUSH_BASE or origin/master; 'switch' = the commit that made the part refuse
# @param RELEASE_NOTE_MODE (optional) - refuse (default, exit 1 when a commit lacks its note) or warn (exit 0, a measurement)
# @example ./run -a do_check_release_note
# @example RELEASE_NOTE_BASE=switch ./run -a do_check_release_note

_RN_KEYS="Lay-What Lay-How Lay-Why Tech-What Tech-How Tech-Why"
_RN_DOC="csi-spl-doc/doc/help/release-notes.md"
_RN_NOTES_REF="release-notes"
# 1: a git note on _RN_NOTES_REF stands in for the message (CI, by hand);
# _pp_release_note sets it to 0 for its own call only.
_RN_USE_NOTES=1
# The commit that adds this line made the part refuse (spec 065 L11): the
# anchor of RELEASE_NOTE_BASE=switch. Keep the line; renaming it moves the anchor.
_RN_SWITCH_MARK="release notes required"

# The verdicts of the commits on stdin (one per line, at least one), in order:
# '<kind>\037<what is wrong, or empty>\037<sha>\037<subject, 72 bytes>'.
# One git log and one awk for any number of commits. Each section starts with
# \001..\005 in column 1; %w indents message and note lines by one blank and git
# quotes control characters in file names, so no commit text passes for a mark.
# Trailers: the 'Key: value' lines of the LAST paragraph. Parsed here rather than by
# 'git interpret-trailers' so an EMPTY 'Lay-How:' is seen and reported as empty
# instead of vanishing into "missing".
_rn_verdicts() {  # <tree>, shas on stdin
  local notes=(--no-notes) nfmt=""
  # a note on refs/notes/release-notes (the fix after the push) wins, unless
  # this is the pre-push part (_RN_USE_NOTES=0): there only the message counts
  [[ "$_RN_USE_NOTES" != 1 ]] || { notes=("--notes=$_RN_NOTES_REF"); nfmt='%w(0,1,1)%N%w(0,0,0)%n'; }
  git -C "$1" log --stdin --no-walk=unsorted "${notes[@]}" --no-show-signature --no-color \
    --root --name-only --no-renames --no-relative \
    --format="%x01%H %P%n%x02%s%n%x03%n$nfmt%x04%n%w(0,1,1)%B%w(0,0,0)%n%x05" 2>/dev/null \
  | LC_ALL=C awk -v keys="$_RN_KEYS" '
    function trailers(lines, n,   s, i, k, v, any) {
      split("", T); while (n > 0 && lines[n] ~ /^[[:space:]]*$/) n--
      s = n; while (s > 0 && lines[s] !~ /^[[:space:]]*$/) s--
      for (i = s + 1; i <= n; i++)
        if (match(lines[i], /^[A-Za-z][A-Za-z0-9-]*:/)) {
          k = substr(lines[i], 1, RLENGTH - 1); v = substr(lines[i], RLENGTH + 1)
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
          sub(/\t.*/, "", v); k = tolower(k); any = 1; if (!(k in T)) T[k] = v
        }
      return any
    }
    function judge(   kind, need, n, i, K, missing, empty) {
      if (sha == "") return
      if (!trailers(N, nn)) trailers(M, mn)
      need = "Lay-Why"
      if (merge) { kind = "merge"; need = "" }
      else if (revert || index(M[1], "Revert \"") == 1) kind = "revert"
      else if (tolower(T["release-note"]) == "skip") kind = "skip"
      else if (files && !code) { kind = "doc"; need = "Lay-What Lay-Why" }
      else { kind = "full"; need = keys }
      n = split(need, K, " ")
      for (i = 1; i <= n; i++)
        if (!(tolower(K[i]) in T)) missing = missing " " K[i]
        else if (T[tolower(K[i])] == "") empty = empty " " K[i]
      printf "%s\037%s%s%s\037%s\037%s\n", kind, (missing ? "missing" missing : ""), \
        (missing && empty ? "; " : ""), (empty ? "empty" empty : ""), sha, substr(subj, 1, 72)
    }
    /^\001/ { judge(); sha = substr($1, 2); merge = NF > 2; nn = mn = revert = files = code = 0; split("", N); split("", M); next }
    /^\002/ { subj = substr($0, 2); next }
    /^[\003\004\005]/ { part = substr($0, 1, 1); next }
    part == "\005" { if ($0 != "") { files = 1; if ($0 !~ /\.md$/) code = 1 }; next }
    { sub(/^ /, "") }
    part == "\003" { N[++nn] = $0; next }
    { M[++mn] = $0; if ($0 ~ /^This reverts commit [0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]/) revert = 1 }
    END { judge() }'
}

# The verdict of one commit: prints '<kind>' and, when the note falls short,
# '<kind>\t<what is wrong>'. kind = merge | revert | skip | doc | full.
_rn_commit() {  # <tree> <sha>
  local kind="" why=""
  IFS=$'\037' read -r kind why _ < <(_rn_verdicts "$1" <<<"$2")
  [[ -n "$kind" ]] || { kind=full why="unreadable commit"; }  # never a pass
  printf '%s\n' "$kind${why:+$'\t'$why}"
}


# The copy-paste template the refusal prints: the six trailers, one line each,
# to fill in and paste as the LAST paragraph of the message.
_rn_template() {
  echo "release-note template (paste as the LAST paragraph of the message, one line each, none empty):"
  echo "Lay-What: <what changed, in words a non-developer understands>"
  echo "Lay-How: <how it works now, no code names, ids or jargon>"
  echo "Lay-Why: <why it was needed>"
  echo "Tech-What: <the module and what changed in it>"
  echo "Tech-How: <the mechanism>"
  echo "Tech-Why: <the root cause>"
}

# Check base..HEAD. Prints the per-commit verdicts and the RELEASE_NOTE_CHECK
# line; sets _RN_COMMITS and _RN_WARN for the caller. Returns 1 when <mode> is
# refuse and a commit lacks its note (or the base does not resolve), else 0.
_rn_check() {  # <tree> <base> [refuse|warn]
  local tree="$1" base="$2" mode="${3:-refuse}" shas sha kind why subj bsha hsha lvl=WARN
  local ok=0 doc=0 skip=0 revert=0 merge=0 want=0
  [[ "$mode" == refuse ]] && lvl=FAIL
  _RN_COMMITS=0 _RN_WARN=0
  if ! bsha="$(git -C "$tree" rev-parse -q --verify --short "$base^{commit}" 2>/dev/null)"; then
    echo "RELEASE_NOTE_CHECK mode=$mode base=unknown head=? commits=0 ok=0 doc=0 skip=0 revert=0 merge=0 warn=0"
    do_log "$lvl release-note: cannot resolve the base '$base' -- nothing checked"
    [[ "$mode" == refuse ]] && return 1
    return 0
  fi
  hsha="$(git -C "$tree" rev-parse --short HEAD 2>/dev/null || echo '?')"
  shas="$(git -C "$tree" rev-list --reverse "$base..HEAD" 2>/dev/null)"
  [[ -z "$shas" ]] || want="$(wc -l <<<"$shas")"
  while IFS=$'\037' read -r kind why sha subj; do
    [[ "$kind" == merge ]] && { merge=$((merge + 1)); continue; }
    _RN_COMMITS=$((_RN_COMMITS + 1))
    if [[ -n "$why" ]]; then
      _RN_WARN=$((_RN_WARN + 1))
      do_log "$lvl release-note: ${sha:0:8} ($kind) $why -- $subj"
      continue
    fi
    case "$kind" in
      doc) doc=$((doc + 1)) ;; skip) skip=$((skip + 1)) ;; revert) revert=$((revert + 1)) ;; *) ok=$((ok + 1)) ;;
    esac
  done < <([[ -z "$shas" ]] || _rn_verdicts "$tree" <<<"$shas")
  if [[ $((_RN_COMMITS + merge)) -ne "$want" ]]; then  # git log died: never a pass
    do_log "$lvl release-note: git read $((_RN_COMMITS + merge)) of $want commit(s) -- the rest is not checked"
    _RN_WARN=$((_RN_WARN + want - _RN_COMMITS - merge)) _RN_COMMITS=$((want - merge))
  fi
  echo "RELEASE_NOTE_CHECK mode=$mode base=$bsha head=$hsha commits=$_RN_COMMITS ok=$ok doc=$doc skip=$skip revert=$revert merge=$merge warn=$_RN_WARN"
  [[ "$_RN_WARN" -gt 0 ]] || return 0
  if [[ "$mode" != refuse ]]; then
    do_log "WARN release-note: $_RN_WARN of $_RN_COMMITS commit(s) lack their release note (RELEASE_NOTE_MODE=warn, a measurement). The rule: $_RN_DOC"
    return 0
  fi
  do_log "FAIL release-note: $_RN_WARN of $_RN_COMMITS commit(s) lack their release note -- the push is REFUSED (spec 065 L11). Add the trailers named above as the LAST paragraph of each message: the last commit with 'git commit --amend', an older one <sha> with its new message in <file>, no editor: GIT_SEQUENCE_EDITOR=\"sed -i 's/^pick <sha7>/reword <sha7>/'\" GIT_EDITOR='cp <file>' git rebase -i $bsha; then push again. The six trailers and the special forms (doc-only, Release-Note: skip, revert): $_RN_DOC"
  _rn_template
  return 1
}

# The pre-push part: one verdict line in the pre-push log and one summary row.
# Called by do_check_pre_push; a commit without its note is a FAIL counted in
# _PP_FAILED, so the push is refused. Returns 1 on that refusal.
_pp_release_note() {  # <tree> <base>
  local start="$SECONDS" el rc=0 _RN_USE_NOTES=0
  if [[ -z "$(git -C "$1" rev-list -n1 "$2..HEAD" 2>/dev/null)" ]]; then
    _pp_verdict release-note SKIP-untouched 0
    return 0
  fi
  _rn_check "$1" "$2" refuse || rc=$?
  el=$((SECONDS - start))
  if [[ "$rc" -ne 0 ]]; then
    _pp_verdict release-note FAIL "$el" "commits=$_RN_COMMITS warn=$_RN_WARN"
    _pp_record "release-note ($_RN_WARN of $_RN_COMMITS commits lack the note: $_RN_DOC)" FAIL "$el"
    _PP_FAILED=$((_PP_FAILED + 1))
    return 1
  fi
  _pp_verdict release-note PASS "$el" "commits=$_RN_COMMITS warn=0"
  _pp_record "release-note ($_RN_COMMITS commits)" PASS "$el"
  return 0
}

# The commit that made the part refuse: the oldest one that added the
# _RN_SWITCH_MARK line to this file. Empty when the history does not hold it.
_rn_switch_anchor() {  # <tree>
  git -C "$1" log --format=%H -S"_RN_SWITCH_MARK=\"$_RN_SWITCH_MARK\"" \
    -- ':/csi-spl-iac/src/bash/run/check-release-note.func.sh' 2>/dev/null | tail -n 1
}

do_check_release_note() {
  local tree="${RELEASE_NOTE_TREE:-$APP_PATH}"
  local base="${RELEASE_NOTE_BASE:-${PRE_PUSH_BASE:-origin/master}}"
  local mode="${RELEASE_NOTE_MODE:-refuse}"
  case "$mode" in refuse|warn) ;; *) do_log "FATAL release-note: RELEASE_NOTE_MODE must be refuse or warn (got '$mode')"; return 2 ;; esac
  git -C "$tree" rev-parse --git-dir >/dev/null 2>&1 \
    || { do_log "FATAL release-note: $tree is not a git checkout"; return 2; }
  if [[ "$base" == switch ]]; then
    base="$(_rn_switch_anchor "$tree")"
    [[ -n "$base" ]] \
      || { do_log "FATAL release-note: no commit adds _RN_SWITCH_MARK in $tree (a shallow clone? fetch-depth: 0)"; return 2; }
    do_log "INFO release-note: checking every commit since the switch ${base:0:9}"
    # CI: the commits are on master, a reword is no longer possible
    _rn_check "$tree" "$base" "$mode" && return 0
    do_log "FAIL release-note: these commits are on master; attach each note with: SHA=<sha> RELEASE_NOTE_FILE=<the six trailers> DRY_RUN=0 ./run -a do_release_note_attach (csi-spl-iac; $_RN_DOC section 4)"
    return 1
  fi
  _rn_check "$tree" "$base" "$mode"
}
