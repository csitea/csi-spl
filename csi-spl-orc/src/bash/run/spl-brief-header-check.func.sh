#!/bin/bash
#------------------------------------------------------------------------------
# @description Spec 193 4.7 O3 (row B7): check a lane brief's header lines
# @description before its placement is enqueued. A brief passes when it carries
# @description each of these, bare or bold (`**Kind:**`), in machine-readable form:
# @description   Issue:   `Issue: <KEY>`, or an `Issue-Note:` line, or a line
# @description            saying the spawn files it ("the spawn files it/this")
# @description   Epic:    `Epic: <KEY>`
# @description   Spec:    `Spec: csi-spl-doc/specs/<NNN-slug>`
# @description   Kind:    one of the keys of cnf env.box.agent_split_by_kind
# @description            (read from the cnf on each run, never a fixed list)
# @description   Topic:   `Topic:` or `Discussion:` naming a full uuid, its
# @description            8 hex, `topic <uuid>` or a `dispatch-<topic8>` task
# @description   Blocker: optional; when there, `Blocker: <why>` with a reason
# @description            (SPL-7709: a blocker lane is never held by a work
# @description            window and places first); an empty one is refused
# @description Anything else is refused: rc 1 and one FATAL line per brief that
# @description names every missing or malformed field. Read-only: it writes
# @description nothing. BRIEF_HEADER_QUEUE=1 runs the check over the briefs of
# @description every row in the spawn queue (do_spl_spawn_queue) and prints one
# @description line per row plus a count; it measures, it refuses nothing (rc 0).
# @description do_spl_spawn_enqueue calls the same check for a SPAWN_PLACE brief
# @description (SPAWN_HEADER_CHECK, see spl-spawn-enqueue.func.sh).
# @description Spec 208 1.2 (SPL-9259): a brief of a coding kind (cnf
# @description env.box.brief_contract.kinds) also names its contract: Inputs,
# @description Outputs, Edge cases, Touched modules and Red test, each a
# @description `<Field>: <text>` line (bare, bold or a list item; an empty value
# @description may be followed by a list) or a `## <Field>` section with a body.
# @description Empty, TBD, TODO, n/a, a <placeholder> or a bare `none` is
# @description missing; `none (<why>)` is not. A slug matching
# @description env.box.brief_contract.exempt_slugs (a brief written by code) is
# @description not checked. Its cnf mode is its own switch, apart from
# @description SPAWN_HEADER_CHECK: warn (default) one WARN line, rc 0; refuse one
# @description FATAL line, rc 1; off. BRIEF_HEADER_QUEUE=1 counts no_contract.
# @description Spec 157 J7.1 (SPL-9995): with cnf env.box.brief_text.mode refuse the
# @description text itself is checked too, one FATAL line, rc 1: a body under 200
# @description bytes, no task section, a credential or key-file path, private work
# @description together with a push to csi-spl, no NOT-touch line, no Done line.
# @description Not read as an instruction: a "do not" or "never" clause or section,
# @description a `>` quote, a fault or finding section. A slug of exempt_slugs is
# @description held to the path and private checks only. off (the cnf value): one
# @description INFO line, nothing checked; a cnf without the key: silent.
# @description The template: src/bash/run/assets/spl-brief-header-check/coding-brief-template.md.
# @param BRIEF_FILE (optional) - the brief to check (a path); one of BRIEF_FILE, BRIEF_SLUG or BRIEF_HEADER_QUEUE=1 is needed
# @param BRIEF_SLUG (optional) - a placement slug: its brief is found as the placer finds it (SPAWN_PLACE_BRIEF_DIR)
# @param BRIEF_HEADER_QUEUE (optional) - 1: check the brief of every queued or placing row and print the count
# @param BRIEF_HEADER_CNF (optional) - the cnf to read the kinds from, default <checkout>/csi-spl-cnf/csi-spl/all.env.yaml
# @param BRIEF_HEADER_ROWS_FILE (optional, tests) - a JSON array of queue rows instead of reading the hub
# @param BRIEF_CONTRACT_CHECK (optional) - warn, refuse or off: overrides cnf env.box.brief_contract.mode (default warn) for this run
# @param BRIEF_TEXT_CHECK (optional) - off or refuse: overrides cnf env.box.brief_text.mode for this run
# @example BRIEF_FILE=/var/spool-hub/dispatch/briefs/c001-x.md ./run -a do_spl_brief_header_check
# @example BRIEF_SLUG=c001-s193-b7-orch-actions-brief-header ./run -a do_spl_brief_header_check
# @example BRIEF_HEADER_QUEUE=1 ./run -a do_spl_brief_header_check
#------------------------------------------------------------------------------

do_spl_brief_header_check() {
  local cnf brief
  cnf="$(spl_brief_header_cnf)"
  if [[ "${BRIEF_HEADER_QUEUE:-0}" == 1 ]]; then
    spl_brief_header_queue "$cnf"
    return
  fi
  brief="${BRIEF_FILE:-}"
  if [[ -z "$brief" && -n "${BRIEF_SLUG:-}" ]]; then
    declare -F spl_spawn_place_brief >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
    brief="$(SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" spl_spawn_place_brief "$BRIEF_SLUG")"
    [[ -n "$brief" ]] || { do_log "FATAL no brief for slug '$BRIEF_SLUG' under ${SPAWN_PLACE_BRIEF_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch/briefs}"; return 1; }
  fi
  [[ -n "$brief" ]] || { do_log "FATAL set BRIEF_FILE, BRIEF_SLUG or BRIEF_HEADER_QUEUE=1"; return 1; }
  spl_brief_header_refuse "$brief" "$cnf" || return 1
  do_log "OK brief $brief carries Issue, Epic, Spec, Kind and Topic"
  spl_brief_contract_gate "$brief" "$cnf" "brief contract refused" || return 1
  spl_brief_text_gate "$brief" "$cnf" "brief text refused" || return 1
}

spl_brief_header_cnf() {
  printf '%s' "${BRIEF_HEADER_CNF:-${APP_PATH:-$(cd "$PROJ_PATH/.." && pwd)}/csi-spl-cnf/csi-spl/all.env.yaml}"
}

# The kinds of cnf env.box.agent_split_by_kind, one per line; rc 1 (and
# nothing) when the cnf or the key cannot be read: the caller fails closed.
spl_brief_header_kinds() {  # CNF
  local k
  [[ -r "$1" ]] || return 1
  k="$(yq -r '.env.box.agent_split_by_kind // {} | keys | .[]' "$1" 2>/dev/null)" || return 1
  [[ -n "$k" ]] || return 1
  printf '%s\n' "$k"
}

# The value after the first `<NAME>:` header line of BRIEF (bare, bold or a
# list item), trimmed of markdown marks; empty when there is no such line.
spl_brief_header_value() {  # BRIEF NAME
  local l v re="^[-*_ >]*$2[*_ ]*:[*_\` ]*(.*)\$"
  [[ -r "$1" ]] || return 0
  # bash's own regex, no process (SPL-7428: a sed|sed|sed per field)
  while IFS= read -r l || [[ -n "$l" ]]; do
    [[ "$l" =~ $re ]] || continue
    v="${BASH_REMATCH[1]}"
    while [[ "$v" == *[*_\`\ ] ]]; do v="${v%?}"; done
    printf '%s\n' "$v"; return 0
  done <"$1"
}

# One field's verdict line: "<Field>: malformed '<v>' (<want>)" when the line
# is there in the wrong form, else "<Field>: missing<hint>".
spl_brief_header_bad() {  # FIELD VALUE WANT [HINT]
  if [[ -n "$2" ]]; then echo "$1: malformed '${2:0:60}' (want $3)"; else echo "$1: missing${4:+ ($4)}"; fi
}

# Every missing or malformed field of BRIEF, one per line (none: rc 0).
spl_brief_header_missing() {  # BRIEF CNF
  local b="$1" v kinds key='[A-Z][A-Z0-9]{0,9}-[1-9][0-9]*' n=0
  local spec='csi-spl-doc/specs/[0-9]{3}-[a-z0-9]([a-z0-9-]*[a-z0-9])?'
  local topic='([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|[0-9a-f]{8})'
  [[ -r "$b" ]] || { echo "brief: unreadable"; return 1; }
  v="$(spl_brief_header_value "$b" Issue)"
  if ! [[ "$v" =~ ^$key([^0-9]|$) ]] && [[ -z "$(spl_brief_header_value "$b" Issue-Note)" ]] &&
     ! grep -qiE '\bspawn files (it|this|the)\b' "$b"; then
    spl_brief_header_bad Issue "$v" "<KEY>, e.g. SPL-123" "an 'Issue: <KEY>' line, or 'Issue-Note:' saying the spawn files it"; n=$((n + 1))
  fi
  v="$(spl_brief_header_value "$b" Epic)"
  [[ "$v" =~ ^$key([^0-9]|$) ]] || { spl_brief_header_bad Epic "$v" "SPL-<n>"; n=$((n + 1)); }
  v="$(spl_brief_header_value "$b" Spec)"
  [[ "$v" =~ ^$spec ]] || { spl_brief_header_bad Spec "$v" "csi-spl-doc/specs/<NNN-slug>"; n=$((n + 1)); }
  kinds="$(spl_brief_header_kinds "$2")" || { echo "Kind: cannot be checked: no env.box.agent_split_by_kind in cnf $2"; return 1; }
  v="$(grep -m1 -oE 'Kind:[*_ ]*[A-Za-z0-9_]+' "$b" | sed -E 's/^Kind:[*_ ]*//' | tr '[:upper:]' '[:lower:]')"
  grep -qxF -- "${v:-//}" <<<"$kinds" ||
    { spl_brief_header_bad Kind "$v" "one of: $(paste -sd' ' <<<"$kinds")" "one of: $(paste -sd' ' <<<"$kinds")"; n=$((n + 1)); }
  v="$(spl_brief_header_value "$b" Topic)"; [[ -n "$v" ]] || v="$(spl_brief_header_value "$b" Discussion)"
  [[ "$v" =~ ^(topic[[:space:]]+|dispatch-|/t/)?$topic([^0-9a-f-]|$) ]] ||
    { spl_brief_header_bad Topic "$v" "a uuid, its 8 hex or dispatch-<topic8>" "a 'Topic:' or 'Discussion:' line"; n=$((n + 1)); }
  declare -F spl_ww_blocker_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-work-windows.func.sh"
  if spl_ww_blocker_r "$b" && [[ -z "$REPLY" ]]; then
    echo "Blocker: empty (want 'Blocker: <why>', a one-line reason, or no Blocker: line)"; n=$((n + 1))
  fi
  (( n == 0 ))
}

# The refusing form: one FATAL line naming every missing field, rc 1.
spl_brief_header_refuse() {  # BRIEF CNF [WHAT]
  local out
  out="$(spl_brief_header_missing "$1" "$2")" && return 0
  do_log "FATAL ${3:-brief header refused}: brief $1: $(paste -sd';' <<<"$out" | sed 's/;/; /g')" >&2
  return 1
}

# The queue's rows (JSON array): the test file, else the hub's queue.
spl_brief_header_rows() {
  if [[ -n "${BRIEF_HEADER_ROWS_FILE:-}" ]]; then cat "$BRIEF_HEADER_ROWS_FILE"; return; fi
  declare -F spl_spawn_q_rows >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-queue.func.sh"
  spl_spawn_q_init >&2 || return 1
  spl_spawn_q_rows
}

# BRIEF_HEADER_QUEUE=1: one line per queued or placing row, then the count.
spl_brief_header_queue() {  # CNF
  local rows place brief out c n=0 bad=0 none=0 nc=0
  spl_brief_header_kinds "$1" >/dev/null || { do_log "FATAL no env.box.agent_split_by_kind in cnf $1"; return 1; }
  rows="$(spl_brief_header_rows)" && jq -e 'type == "array"' <<<"$rows" >/dev/null 2>&1 ||
    { do_log "FATAL the spawn queue could not be read"; return 1; }
  declare -F spl_spawn_place_brief >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  while IFS= read -r place; do
    n=$((n + 1))
    brief="$([[ -z "$place" ]] || SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" spl_spawn_place_brief "${place#*:}")"
    if [[ -z "$brief" ]]; then none=$((none + 1)); printf 'SKIP\t%s\tno placement brief (not checked at enqueue)\n' "${place:--}"; continue; fi
    c="$(spl_brief_contract_missing "$brief" "$1")" || nc=$((nc + 1))
    if out="$(spl_brief_header_missing "$brief" "$1")"; then printf 'OK\t%s%s\n' "$place" "${c:+$'\t'$c}"
    else bad=$((bad + 1)); printf 'REFUSE\t%s\t%s\n' "$place" "$(paste -sd';' <<<"$out${c:+$'\n'$c}")"; fi
  done < <(jq -r '.[] | .placement // ""' <<<"$rows")
  printf 'TOTAL\trows=%d\twould_refuse=%d\tno_brief=%d\tok=%d\tno_contract=%d\n' "$n" "$bad" "$none" "$((n - bad - none))" "$nc"
}

# Spec 208 1.2 (SPL-9259): the coding contract of a brief. No top-level
# assignment here: the ./run loader would read this file eagerly
# (run-eager-files.tst.sh), so the fields and the template are in functions.
spl_brief_contract_fields() { printf '%s\n' "Inputs" "Outputs" "Edge cases" "Touched modules" "Red test"; }
spl_brief_contract_template() { echo csi-spl-orc/src/bash/run/assets/spl-brief-header-check/coding-brief-template.md; }

# The contract mode: BRIEF_CONTRACT_CHECK, else cnf env.box.brief_contract.mode
# (default warn); off when the cnf has no brief_contract to check by.
spl_brief_contract_mode() {  # CNF
  local m="${BRIEF_CONTRACT_CHECK:-}"
  if [[ -z "$m" ]]; then
    yq -e '.env.box.brief_contract' "$1" >/dev/null 2>&1 || { echo off; return 0; }
    m="$(yq -r '.env.box.brief_contract.mode // "warn"' "$1" 2>/dev/null)"
  fi
  printf '%s\n' "${m:-warn}"
}

# Why BRIEF is not held to the contract (rc 0, the reason), else rc 1: its
# Kind: is no coding kind of the cnf, or its slug is one that code writes.
spl_brief_contract_exempt() {  # BRIEF CNF
  local kind slug rx
  kind="$(grep -m1 -oE 'Kind:[*_ ]*[A-Za-z0-9_]+' "$1" 2>/dev/null | sed -E 's/^Kind:[*_ ]*//' | tr '[:upper:]' '[:lower:]')"
  [[ -n "$kind" ]] || { echo "no Kind: line (the header check names it)"; return 0; }
  grep -qxF -- "$kind" <<<"$(yq -r '.env.box.brief_contract.kinds // [] | .[]' "$2" 2>/dev/null)" ||
    { echo "Kind: $kind is no coding kind of env.box.brief_contract.kinds"; return 0; }
  slug="${1##*/}"; slug="${slug%.md}"
  while IFS= read -r rx; do
    [[ -n "$rx" && "$slug" =~ $rx ]] && { echo "slug $slug is written by code (exempt_slugs '$rx')"; return 0; }
  done < <(yq -r '.env.box.brief_contract.exempt_slugs // [] | .[]' "$2" 2>/dev/null)
  return 1
}

# A value that names nothing: empty, TBD, TODO, n/a, -, ?, ..., a <placeholder>
# or a bare none ("none (<why>)" names why, so it counts).
spl_brief_contract_blank() {  # VALUE
  local v="${1,,}" re='^(tbd|todo|n/a|na|none|-|\?|\.\.\.|<[^>]*>)\.?$'
  v="${v#"${v%%[![:space:]]*}"}"; v="${v%"${v##*[![:space:]]}"}"
  [[ -z "$v" || "$v" =~ $re ]]
}

# The text BRIEF gives FIELD, case ignored: a `<Field>: <text>` line (bare,
# bold or a list item; an empty value takes the next non-blank line when it
# is a list item) or the first non-blank line under a `#.. <Field>` heading
# (an optional section number, a colon or a (note)), before the next heading.
spl_brief_contract_value() {  # BRIEF FIELD
  local l lc want="" sec="" f="${2,,}"
  local line_re="^[-*_ >]*${f}[*_ ]*:[*_\` ]*(.*)\$" head_re="^#{1,6}[[:space:]]+([0-9.]+[[:space:]]+)?${f}[[:space:]]*(:|\\(.*\\))?[[:space:]]*\$"
  local item_re='^[[:space:]]*([-*+]|[0-9]+\.)[[:space:]]+(.*)$'
  while IFS= read -r l || [[ -n "$l" ]]; do
    l="${l%$'\r'}"; lc="${l,,}"
    if [[ -n "$sec" ]]; then
      [[ "$l" =~ ^#{1,6}[[:space:]] ]] && return 0
      [[ -n "${l//[[:space:]]/}" ]] && { printf '%s\n' "$l"; return 0; }
      continue
    fi
    if [[ -n "$want" && -n "${l//[[:space:]]/}" ]]; then
      [[ "$l" =~ $item_re ]] && { printf '%s\n' "${BASH_REMATCH[2]}"; return 0; }
      want=""
    fi
    if [[ -n "$want" ]]; then continue
    elif [[ "$lc" =~ $head_re ]]; then sec=1
    elif [[ "$lc" =~ $line_re ]]; then
      l="${BASH_REMATCH[1]}"
      while [[ "$l" == *[*_\`\ ] ]]; do l="${l%?}"; done
      [[ -n "$l" ]] && { printf '%s\n' "$l"; return 0; }
      want=1
    fi
  done <"$1"
}

# One line naming the contract fields BRIEF lacks (rc 1); nothing, rc 0, when
# it names all five, is exempt, or the cnf mode is off.
spl_brief_contract_missing() {  # BRIEF CNF
  local f miss="" mode
  mode="$(spl_brief_contract_mode "$2")"
  [[ "$mode" != off && -r "$1" ]] || return 0
  spl_brief_contract_exempt "$1" "$2" >/dev/null && return 0
  while IFS= read -r f; do
    spl_brief_contract_blank "$(spl_brief_contract_value "$1" "$f")" && miss+="${miss:+, }$f"
  done < <(spl_brief_contract_fields)
  [[ -n "$miss" ]] || return 0
  echo "Contract: missing $miss (spec 208 1.2, template $(spl_brief_contract_template))"
  return 1
}

# The gate (its own cnf switch): warn logs one WARN and passes, refuse logs
# one FATAL "<WHAT>: brief <path>: Contract: missing ..." and fails, off is
# silent; any other mode fails.
spl_brief_contract_gate() {  # BRIEF CNF [WHAT]
  local mode out
  mode="$(spl_brief_contract_mode "$2")"
  [[ "$mode" =~ ^(warn|refuse|off)$ ]] ||
    { do_log "FATAL env.box.brief_contract.mode (or BRIEF_CONTRACT_CHECK) must be warn, refuse or off, got '$mode'" >&2; return 1; }
  out="$(spl_brief_contract_missing "$1" "$2")" && return 0
  [[ "$mode" != refuse ]] || { do_log "FATAL ${3:-brief contract refused}: brief $1: $out" >&2; return 1; }
  do_log "WARN brief contract (spec 208 1.2, mode warn): brief $1: $out" >&2
}

# Spec 157 J7.1 (SPL-9995): what BRIEF tells the lane to do, one clause per
# line. Left out: a heading, a `>` quote, the Issue-Note: title, a section
# (with its deeper headings) of prohibitions, faults or findings, the part of
# a clause after a not / never / nothing, and "<path> is gone".
spl_brief_text_clauses() {  # BRIEF
  awk '/^[ \t]*```/ { fence = !fence; next }
    !fence && /^#+ / { match($0, /^#+/); d = RLENGTH; h = tolower($0)
      if (skip && d > skip) next
      skip = (h ~ /do not|never|not yours|not in this|out of scope|fault|finding|^#+ [wn][0-9]/) ? d : 0; next }
    skip || /^[ \t]*>/ || /^Issue-Note:/ { next }
    { n = split($0, c, /; |\. /)
      for (i = 1; i <= n; i++) { l = tolower(c[i])
        if (l ~ /(is|are|was|were) (gone|removed|deleted)/) continue
        if (match(l, /(^|[^a-z])(never|not|no|nothing|nor|without|cannot)([^a-z]|$)/)) c[i] = substr(c[i], 1, RSTART)
        print c[i] } }' "$1"
}

# Every fault of BRIEF's text, one per line (none: nothing).
spl_brief_text_faults() {  # BRIEF CNF
  local b="$1" cl body m slug rx exempt=""
  local home='(~|\$\{?HOME\}?|/home/[a-z0-9_-]+|/root)'
  local cred="$home/(\.gcp/|\.ssh/id_|\.aws/credentials|\.netrc|\.config/gcloud/|\.claude/\.credentials|\.gnupg/)[^ \`]*"
  cred+='|\bkey-csi-[a-z<][a-z<>-]*\.json|\bid_(rsa|ed25519)\b|/[^ `]+\.(pem|p12)\b'
  local priv='\bprivate (customer|client|data|work|code|repo|project|spec|content|material)\b|\b(is|are|keep it|stays?) private\b'
  local push='\b(push|commit|land|spec|publish|write)[a-z]*\b.*(csi-spl|origin|master|review branch|review/)'
  [[ -r "$b" ]] || { echo "brief: unreadable"; return 0; }
  cl="$(spl_brief_text_clauses "$b")"
  m="$(grep -m1 -oE "$cred" <<<"$cl")"; m="${m%%$'\n'*}"
  [[ -z "$m" ]] || echo "Credential path: names '${m:0:60}' (say which login, never its path)"
  m="$(grep -m1 -oiE "$priv" <<<"$cl")"; m="${m%%$'\n'*}"
  if [[ -n "$m" ]] && grep -qiE "$push" <<<"$(grep -v '^Spec:' <<<"$cl")"; then
    echo "Private: '$m' together with a push to csi-spl, a public repo (say 'push nothing to csi-spl' and give a work dir)"
  fi
  slug="${b##*/}"; slug="${slug%.md}"
  while IFS= read -r rx; do [[ -n "$rx" && "$slug" =~ $rx ]] && exempt=1; done < <(yq -r '.env.box.brief_contract.exempt_slugs // [] | .[]' "$2" 2>/dev/null)
  [[ -z "$exempt" ]] || return 0
  # the body: all but the title and the `<Name>: <value>` lines above the first ## heading
  body="$(awk '/^## / { b = 1 } !b && (/^# / || /^[-*_ ]*[A-Z][A-Za-z-]*( [a-z]+)?[*_]*:/) { next } NF' "$b")"
  (( $(LC_ALL=C; echo "${#body}") >= 200 )) || echo "Body: under 200 bytes"
  local task='([0-9.]+ )?(your |the )?(do|task|scope|goal|work|job|build|cut|what to (do|build|check))'
  grep -qiE "^#+ ${task}\b|^[-*_ ]*${task}[*_ ]*:" <<<"$(grep -viE 'do not' "$b")" ||
    echo "Task: no task section (a '## Do' section)"
  grep -qiE "not[- ]touch|\b(do|does|must|may) not\b|\bnever\b|not yours|not in this row|out of scope|read[- ]only|change nothing|(touch|edit) only|only these files|^#+ .*\bonly\b" "$b" ||
    echo "NOT-touch: no line that says what the lane must not touch (a '## Do NOT' section)"
  grep -qiE "^#+ .*\b(done|proof|verdict|result|finish|hand-?over|ready|report|tests?|acceptance)\b|\bdone( when)?\b.*:|\b(READY|verdict|ACCEPTED|exit-clean|result to)\b|\bsend .*\b(result|report)\b|^[-*0-9. ]+(result|report)\b" "$b" ||
    echo "Done: no line that says how it is proven done (a '## Done' section)"
}

# The gate (its own cnf switch): refuse logs one FATAL naming every fault and
# fails; off logs one INFO; a cnf without the key checks nothing, silent.
spl_brief_text_gate() {  # BRIEF CNF [WHAT]
  local mode="${BRIEF_TEXT_CHECK:-}" out
  [[ -n "$mode" ]] || mode="$(yq -r '.env.box.brief_text.mode // ""' "$2" 2>/dev/null)"
  case "$mode" in
    "") return 0 ;;
    off) do_log "INFO brief text not checked: env.box.brief_text.mode (or BRIEF_TEXT_CHECK) is off" >&2; return 0 ;;
    refuse) ;;
    *) do_log "FATAL env.box.brief_text.mode (or BRIEF_TEXT_CHECK) must be off or refuse, got '$mode'" >&2; return 1 ;;
  esac
  out="$(spl_brief_text_faults "$1" "$2")"
  [[ -n "$out" ]] || return 0
  do_log "FATAL ${3:-brief text refused}: brief $1: $(paste -sd'|' <<<"$out" | sed 's/|/; /g')" >&2
  return 1
}
