#!/usr/bin/env bash
# lane-issue.inc.sh — every lane carries an issue, and its docs stay current
# (owner HUM-10, t1 5ea2e615 msgs 5b6f2aa7, 5c4c410e, 346238a8: "the concrete
# decision on what needs to be done and the tracking of the statuses must be
# reflected in the issues ... making sure that the documentation is kept up to
# date as well"). The rule's one home: spool-install/assets/claude/claude-md/
# 27-lane-issue-and-docs.md; how it is enforced: csi-spl-doc/doc/md/lane-issue-and-docs.md.
#
# Offline helpers, but for one hub read: li_hub_status asks
# do_spl_issue_status (csi-spl-orc/src/bash/run/spl-issue-status.func.sh) for
# the key's status when a lane landed nothing. The hub writes are
# do_spl_lane_issue (csi-spl-orc/src/bash/run/spl-lane-issue.func.sh). Callers:
#   spawn-core.inc.sh        li_key_from_brief: a lane without a key does not start
#   kill-your-self-report.sh li_gate: /exit-clean refuses a wip issue with no
#                            landed sha, no end reason and no done on the
#                            hub, and a behaviour
#                            change with no doc change and no `Docs: none (<why>)`
#
# Files, per lane, in <spool root>/<id>/lifetime/:
#   issue      the key, one line (written at placement)
#   issue-tenant  <tenant>\t<env>: a workspace lane's issue lives in that
#              workspace, not the lease's (workspace-repo.inc.sh)
#   issue-end  <status>\t<reason>\t<utc>: the lane ended without landing;
#              done\t<why>\t<utc>\t<repo>\t<sha>: its work landed in another
#              repo, checked on that repo's origin trunk (SPL-2229);
#              done\t<why>\t<utc>\tapplied\towner=<uuid> accepted=<uuid>: an
#              apply-only lane, both msgs checked (SPL-3471)

# shellcheck source=workspace-repo.inc.sh
. "$(dirname "${BASH_SOURCE[0]}")/workspace-repo.inc.sh"

# An issue key: the tenant prefix and a number, e.g. SPL-123.
LI_KEY_RE='[A-Z][A-Z0-9]{0,9}-[1-9][0-9]*'

# li_key_from_brief FILE -> the key on the brief's first `Issue: <KEY>` line.
li_key_from_brief() {
  [ -r "${1:-}" ] || return 1
  wr_first_capture "$1" "^[-*_ >]*Issue[*_ ]*:[*_\` ]*(${LI_KEY_RE})([^0-9].*)?\$"
}

# The line do_spl_spawn_enqueue writes under the `Issue: <KEY>` it filed for a
# queued row (SPL-8780): `Issue-Filed: at the enqueue[, topic <uuid>]`. The key
# is then the lane's own issue, as if the placement had filed it, not another
# lane's it was placed on. li_filed_at_enqueue FILE: 0 when it is there;
# li_filed_topic FILE -> the topic the issue links (none: the default one).
li_filed_at_enqueue() { grep -qE '^Issue-Filed: at the enqueue(,|$)' "${1:-/dev/null}" 2>/dev/null; }
li_filed_topic() {
  sed -nE 's/^Issue-Filed: at the enqueue, topic ([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12})$/\1/p' "${1:-/dev/null}" 2>/dev/null | sed -n 1p
}

# li_discussion_from_brief FILE -> the discussion the brief names (spec 153
# 3.20, SPL-4797; owner HUM-10, t1 0c2d08a2 msg e7009f10): a `Discussion:` line
# wherever it is in the file (a full uuid anywhere on it, or 8 hex right after
# the colon), else a `topic <id>`, `Topic: <id>`, `Discussion: <id>` or
# `/t/<id>` (a full uuid or its 8 hex), else the 8 hex of its first
# `dispatch-<topic8>` task. A version-5 uuid counts only on a `Discussion:`
# line (a customer workspace's topic can be one; the hub stores nothing for
# any other, laneTopic), unless the word before it is `task`; on `Topic:` and
# `/t/` it is skipped: there, and after `task`, it is a relay task's hash of
# its name, and a reviewer brief's `Topic:` line names one above its
# Discussion: line (SPL-5099). The ONE
# reader: the spawn's lane row (_spawn_lane_topic) calls it, then tries its
# last resort, a report task's bare uuid, which may be a relay task's (R7 c-343
# W1: two readers had drifted, so a `Discussion:` brief passed the placer and
# landed with no topic). Nothing = no discussion.
li_discussion_from_brief() {
  [ -r "${1:-}" ] || return 1
  local t
  t="$(li_discussion_named_in_brief "$1")"
  [ -n "$t" ] || t="$(grep -oE '(^|[^0-9A-Za-z-])dispatch-[0-9a-f]{8}([^0-9A-Za-z-]|$)' "$1" | head -1 | grep -oE '[0-9a-f]{8}' | head -1)"
  [ -n "$t" ] && printf '%s\n' "$t"
}

# li_discussion_named_in_brief FILE -> li_discussion_from_brief without its last
# resort: only what a `Discussion:` / `Topic:` line or a `/t/` link names. A
# `dispatch-<8hex>` can be any task the brief mentions, so it is too weak to beat
# a topic the ask carried (SPL-5144, R7 c-437 W1).
li_discussion_named_in_brief() {
  [ -r "${1:-}" ] || return 1
  local rest='-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' end='([^0-9A-Za-z-]|$)' t
  local uuid="[0-9a-f]{8}${rest}" id="[0-9a-f]{8}(${rest})?"
  t="$(sed -nE 's/^[-*_ >]*[Dd]iscussion[*_ ]*:[*_ ]*//p' "$1" |
    sed -E 's/(^|[^0-9A-Za-z-])-?-?task[ =]+`?[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[0-9a-f]{4}-[0-9a-f]{12}//g' |
    grep -oE "^\`?[0-9a-f]{8}${end}|(^|[^0-9A-Za-z-])${uuid}${end}" |
    grep -oE "$id" | sed -n 1p)"
  [ -n "$t" ] || t="$(grep -oE "([Tt]opic[*_: ]+\`?|[Dd]iscussion[*_: ]+\`?|/t/)${id}${end}" "$1" |
    grep -oE "$id" | grep -vE '^[0-9a-f]{8}-[0-9a-f]{4}-5' | sed -n 1p)"
  [ -n "$t" ] && printf '%s\n' "$t"
}

# li_key_of_agent SPOOL_ROOT ID -> the lane's key: lifetime/issue, else its
# recorded brief's Issue: line. Nothing = a lane placed before this rule.
li_key_of_agent() {
  local life="$1/$2/lifetime" k=""
  [ -r "$life/issue" ] && k="$(grep -m1 -oE "^${LI_KEY_RE}\$" "$life/issue")"
  [ -n "$k" ] || k="$(li_key_from_brief "$life/brief.md")"
  [ -n "$k" ] && printf '%s\n' "$k"
}

# li_origin_from_brief FILE [PLACED_KEY] -> the issue the lane came from (spec
# 153 3.12, owner HUM-10, t1 4e9f7153 msg 9a89d1e1), the placer's words only,
# never a guess: an `Origin-Issue: <KEY>` line; else `row N of <KEY>` or
# `review of <KEY>` in the brief's heading; else PLACED_KEY, the existing issue
# the lane is placed on (never one it files itself). Nothing for none.
li_origin_from_brief() {
  local k=""
  if [ -r "${1:-}" ]; then
    k="$(li_origin_line_of_brief "$1")"
    [ -n "$k" ] || k="$(grep -m1 -E '^#+ ' "$1" | grep -oiE "(row [0-9]+ of|review of) \`?${LI_KEY_RE}" | sed -n 1p | grep -oE "${LI_KEY_RE}\$")"
  fi
  k="${k:-${2:-}}"
  [ -n "$k" ] && printf '%s\n' "$k"
}

# li_origin_line_of_brief FILE -> the key on its first `Origin-Issue: <KEY>`
# line only (the placer's SPL-8128 check reads no heading). Nothing for none.
li_origin_line_of_brief() {
  [ -r "${1:-}" ] || return 0
  sed -nE "s/^[-*_ >]*Origin[- ]Issue[*_ ]*:[*_\` ]*(${LI_KEY_RE})([^0-9].*)?\$/\1/Ip" "$1" | sed -n 1p
}

# li_origin_of_agent SPOOL_ROOT ID -> lifetime/origin-issue, written once at
# placement: a rotation's brief carries the key the lane filed, no origin.
li_origin_of_agent() {
  [ -r "$1/$2/lifetime/origin-issue" ] && grep -m1 -oE "^${LI_KEY_RE}\$" "$1/$2/lifetime/origin-issue"
}

# No issue without an epic and a git spec (owner HUM-10, t1 7a98c2d1 msgs
# ef77b762, 5863d0d6, 2026-10-17: "You shouldn't be creating issues without
# epics, nor issues without a git spec"). A level-2 issue names a spec folder
# that exists on origin/master and has a level-1 epic above it. Callers:
# do_spl_lane_issue, do_spl_issue_create, do_spl_spawn_enqueue.
LI_EPIC_SPEC_RULE='no issue without an epic and a git spec (owner HUM-10, t1 7a98c2d1 msg 5863d0d6)'
LI_SPEC_RE='csi-spl-doc/specs/[0-9]{3}-[a-z0-9]([a-z0-9-]*[a-z0-9])?'
# The repo whose origin trunk holds the specs: this file's checkout.
LI_SPEC_REPO_DEFAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." 2>/dev/null && pwd)"

# li_epic_from_brief FILE -> the key on the brief's first `Epic: <KEY>` line.
li_epic_from_brief() {
  [ -r "${1:-}" ] || return 1
  wr_first_capture "$1" "^[-*_ >]*Epic[*_ ]*:[*_\` ]*(${LI_KEY_RE})([^0-9].*)?\$"
}

# li_spec_from_file FILE -> the spec folder it names: a `Spec:` line first,
# else the first csi-spl-doc/specs/NNN-<slug> anywhere in it. One match only:
# grep -m1 stops after a LINE, -o prints every match on it (sed -n 1p).
li_spec_from_file() {
  local s
  [ -r "${1:-}" ] || return 1
  s="$(li_spec_scan "$1")"
  [ -n "$s" ] && printf '%s\n' "$s"
}

# li_spec_scan FILE -> li_spec_from_file's answer in one pass, no process
# (SPL-7428): the first LI_SPEC_RE match on the first `Spec:` line (any case),
# else the first match anywhere in the file (leftmost-longest, as grep -o).
li_spec_scan() {
  local l hdr='^[-*_ >]*[Ss][Pp][Ee][Cc][*_ ]*:' first="" seen=0
  while IFS= read -r l || [[ -n "$l" ]]; do
    if (( ! seen )) && [[ "$l" =~ $hdr ]]; then
      seen=1
      [[ "$l" =~ $LI_SPEC_RE ]] && { printf '%s\n' "${BASH_REMATCH[0]}"; return 0; }
      [[ -z "$first" ]] || { printf '%s\n' "$first"; return 0; }
    fi
    [[ -z "$first" && "$l" =~ $LI_SPEC_RE ]] && { first="${BASH_REMATCH[0]}"; (( seen )) && { printf '%s\n' "$first"; return 0; }; }
  done <"$1"
  [[ -n "$first" ]] && printf '%s\n' "$first"
  return 0
}

# li_spec_on_master SPEC -> 0 when the folder is a tree on the specs repo's
# origin trunk (LI_SPEC_REPO, default this checkout); a miss fetches once.
li_spec_on_master() {
  local r="${LI_SPEC_REPO:-$LI_SPEC_REPO_DEFAULT}" t
  [[ "$1" =~ ^${LI_SPEC_RE}$ ]] || return 1
  t="$(li_trunk "$r")" || return 1
  [ "$(li_git "$r" cat-file -t "$t:$1" 2>/dev/null)" = tree ] && return 0
  timeout "${LI_SPEC_FETCH_TIMEOUT:-30}" git -c safe.directory='*' -C "$r" fetch -q origin "${t#origin/}" </dev/null >/dev/null 2>&1
  [ "$(li_git "$r" cat-file -t "$t:$1" 2>/dev/null)" = tree ]
}

# li_spec_pinned_epic SPEC -> the epic the spec names in its first 40 lines
# ("Epic SPL-74"), the pin spec-import-issues.py _pinned_epic reads.
li_spec_pinned_epic() {
  local r="${LI_SPEC_REPO:-$LI_SPEC_REPO_DEFAULT}" t
  t="$(li_trunk "$r")" || return 1
  li_git "$r" show "$t:$1/spec.md" 2>/dev/null | head -40 |
    grep -oE "(^|[^A-Za-z])Epic:?[[:space:]]+${LI_KEY_RE}" | sed -n 1p | grep -oE "${LI_KEY_RE}\$"
}

# li_epic_spec SPEC EPIC -> "<spec>\t<epic>": SPEC must be a folder on the
# origin trunk; EPIC is the given one, else the spec's pin, else empty (the
# caller looks up the spec's "Spec NNN - ..." epic on the hub, or refuses).
# One FATAL line and rc 1 when the spec is missing or not on the trunk.
li_epic_spec() {
  local spec="$1" epic="$2"
  if [ -z "$spec" ]; then
    do_log "FATAL ${LI_REFUSED:-refused, nothing filed}: $LI_EPIC_SPEC_RULE: no spec folder named. Add a 'Spec: csi-spl-doc/specs/<NNN-slug>' line (a folder on origin/master) and an 'Epic: SPL-<n>' line" >&2
    return 1
  fi
  if ! li_spec_on_master "$spec"; then
    do_log "FATAL ${LI_REFUSED:-refused, nothing filed}: $LI_EPIC_SPEC_RULE: $spec is not a folder on origin/master. Land the spec first, or name an existing one" >&2
    return 1
  fi
  [ -n "$epic" ] || epic="$(li_spec_pinned_epic "$spec")"
  printf '%s\t%s\n' "$spec" "$epic"
}

# li_brief_epic_spec BRIEF -> "<spec>\t<epic>" for a brief that files an
# issue; the epic must be on the brief or pinned in its spec (an enqueue does
# not ask the hub). A brief with an `Issue:` key passes: that issue exists.
# A brief with a `Workspace: <tenant>` line passes as "workspace:<tenant>\t"
# (no csi-spl epic): its issue is filed in that workspace, under the brief's
# own Epic: line if it has one, and its spec lives in the workspace's repo
# (owner HUM-10 msg ca8a036d; workspace-repo.inc.sh).
li_brief_epic_spec() {
  local out
  li_key_from_brief "$1" >/dev/null && return 0
  out="$(wr_tenant_of_brief "$1")" && { printf 'workspace:%s\t\n' "$out"; return 0; }
  out="$(li_epic_spec "$(li_spec_from_file "$1")" "$(li_epic_from_brief "$1")")" || return 1
  if [ -z "${out#*$'\t'}" ]; then
    do_log "FATAL ${LI_REFUSED:-refused, nothing filed}: $LI_EPIC_SPEC_RULE: brief $1 names no epic. Add an 'Epic: SPL-<n>' line (the level-1 epic of ${out%%$'\t'*})" >&2
    return 1
  fi
  printf '%s\n' "$out"
}

# li_git WORKDIR ARGS: read-only git as whichever user runs the gate (the
# agent user reads the box user's worktree: safe.directory, never a write).
li_git() { local w="$1"; shift; git -c safe.directory='*' -C "$w" "$@"; }

# li_trunk WORKDIR -> origin/<trunk> as of the last fetch.
li_trunk() {
  li_git "$1" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null ||
    { li_git "$1" rev-parse -q --verify origin/master >/dev/null && echo origin/master; }
}

# li_landed WORKDIR KEY -> the trunk commits that close KEY by the landed-fix
# rule (newest first). The rule is c-341's, parsed in one place,
# csi-spl-orc/src/bash/scripts/issue-close-landed.py --keys: the key in a
# fix|feat|perf|refactor subject scope, `feat(orc, SPL-12): ...`, or a
# `Closes: SPL-12` trailer; docs/test/chore/ci subjects and reverts never close.
LI_CLOSE_PY="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../scripts" && pwd)/issue-close-landed.py"
li_landed() {
  local h
  while read -r h; do
    GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*' \
      python3 "$LI_CLOSE_PY" --keys "$1" "$h" 2>/dev/null | grep -qx "$2" && printf '%s\n' "$h"
  done < <(li_cites "$1" "$2")
}

# li_landed_all WORKDIR -> "<key>\t<sha>" of every key any trunk commit closes,
# newest first, by the same rule and parser, in one read of the trunk: for a
# caller with many keys (li_landed walks the whole history per key; SPL-9496).
# 1 when the trunk cannot be read.
li_landed_all() {
  local t
  t="$(li_trunk "$1")" || return 1
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*' \
    python3 "$LI_CLOSE_PY" --closes "$1" "$t" 2>/dev/null
}

# li_cites WORKDIR KEY -> the trunk commits that name KEY in the subject scope
# (any type, docs and test too) or a Closes: trailer: the lane's work, which
# the docs verdict reads; li_landed keeps the ones that close it. git's trailer
# parse reads the last paragraph only, so a Closes: block above the Lay-/Tech-
# block is read by the closer's parser, issue-close-landed.py --keys (SPL-5783).
li_cites() {
  local t h subj k="(^|[^A-Za-z0-9-])$2([^0-9]|\$)"
  t="$(li_trunk "$1")" || return 1
  while read -r h subj; do
    if [[ "$subj" =~ ^[a-z]+\(([^\)]*)\)!?: ]] && [[ "${BASH_REMATCH[1]}" =~ $k ]]; then
      printf '%s\n' "$h"
    elif li_git "$1" log -1 --format='%(trailers:key=Closes,valueonly)' "$h" | grep -qE "$k"; then
      printf '%s\n' "$h"
    elif GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*' \
      python3 "$LI_CLOSE_PY" --keys "$1" "$h" 2>/dev/null | grep -qx "$2"; then
      printf '%s\n' "$h"
    fi
  done < <(li_git "$1" log "$t" --format='%H %s' -E --grep="$k" 2>/dev/null)
}

# li_is_code PATH: a path whose change changes behaviour (code under api, orc,
# iac or wui); tests, markdown and fixtures do not.
li_is_code() {
  [[ "$1" =~ ^csi-spl-(api|orc|iac|wui)/ ]] || return 1
  [[ "$1" =~ (^|/)(tests?|e2e|fixtures?|testdata)/ || "$1" =~ (_test\.go|\.tst\.sh|\.test\.(m?js|ts)|\.spec\.ts|\.md)$ ]] && return 1
  return 0
}

# li_docs_verdict WORKDIR SHA... -> "ok <why>" or "missing <first code path>".
# Docs are current when the commits change no code, or one of them touches
# csi-spl-doc/, or one carries a `Docs: none (<why>)` trailer. The trailer is
# read whole: its reason may wrap onto the next lines (indented or not), up to
# a blank line or the next `Key:` line (66d208922, SPL-2656).
li_docs_verdict() {
  local w="$1" s p code=""; shift
  [ $# -gt 0 ] || { echo "ok no commits"; return 0; }
  for s in "$@"; do
    if li_git "$w" log -1 --format=%B "$s" |
      awk 'f && (/^[[:space:]]*$/ || /^[A-Za-z0-9-]+:/) { print j; f = 0 }
           f { sub(/^[[:space:]]+/, ""); j = j " " $0; next }
           tolower($0) ~ /^docs:/ { j = $0; f = 1 }
           END { if (f) print j }' |
      grep -iE '^Docs:[[:space:]]*none[[:space:]]*\([^)]*[^[:space:])][^)]*\)' >/dev/null; then
      echo "ok Docs: none trailer in ${s:0:12}"; return 0
    fi
    while IFS= read -r p; do
      [[ "$p" == csi-spl-doc/* ]] && { echo "ok doc change in ${s:0:12}"; return 0; }
      [ -z "$code" ] && li_is_code "$p" && code="$p"
    done < <(li_git "$w" diff-tree --no-commit-id --name-only -r "$s" 2>/dev/null)
  done
  [ -n "$code" ] && { echo "missing $code"; return 0; }
  echo "ok no behaviour change"
}

# li_hub_status KEY -> the key's status on the hub, best effort: nothing when
# the read fails or takes over LI_HUB_TIMEOUT (default 20) seconds. The read is
# do_spl_issue_status in this tree's orc, as the desk user (li_desk_user: the
# desk's keys are theirs); LI_HUB_STATUS_CMD replaces it (tests: a stub, no network), called
# with the key and expected to print the same `issue-status<TAB>KEY<TAB>status`.
# A test sandbox (SPOOL_TEST=1) with no stub reads nothing.
LI_ORC="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
li_hub_status() {
  li_hub_read "$1" | li_status_of "$1"
}

# li_desk_user -> the OS user whose HOME holds the desks and their keys (spec
# 069 section 8.3): SPOOL_DESK_USER (a script loads it from box.env), else
# spl_desk_user's box config read when a ./run action sourced this, else
# SPOOL_BOX_USER, as before the key. Empty when none is known.
li_desk_user() {
  local u="${SPOOL_DESK_USER:-}"
  [ -n "$u" ] || ! declare -F spl_desk_user >/dev/null || u="$(spl_desk_user)"
  printf '%s' "${u:-${SPOOL_BOX_USER:-}}"
}

# li_desk_hop ARRAY [ENV WS BOX]: set ARRAY to the prefix that runs a command
# as the desk user with its HOME (`sudo -n -u <desk user> env HOME=<its home>`),
# or to nothing when the caller is the desk user or none is known. The hop of
# every ./run action here that signs to the hub with the desk. Given the desk
# (env, workspace, desk box) and no SPOOL_DESK_USER, the hop goes to the owner
# of the root that holds it (li_desk_root_user): a half-moved box (spec 069
# section 8.3.1) holds desks under the agent user before box.env names a desk
# user (SPL-4560). No root holds it: the hop is the one before.
li_desk_hop() {
  local -n _li_hop="$1"
  local u r
  _li_hop=()
  u="$(li_desk_user)"
  if [ $# -ge 4 ] && [ -z "$(li_box_key SPOOL_DESK_USER)" ] && r="$(li_desk_root_user "$2" "$3" "$4")"; then u="$r"; fi
  [ -n "$u" ] && [ "$(id -un)" != "$u" ] || return 0
  _li_hop=(sudo -n -u "$u" env HOME="$(getent passwd "$u" | cut -d: -f6)")
}

# li_cnf_lib: the desk resolvers (spl_box_key, spl_desk_roots) defined, from
# this tree's orc lib when the caller (spawn-window.sh) did not source them.
li_cnf_lib() {
  declare -F spl_desk_roots >/dev/null && return 0
  # shellcheck source=../../../../../lib/bash/funcs/spl-cloud-cnf.func.sh
  . "$LI_ORC/lib/bash/funcs/spl-cloud-cnf.func.sh" 2>/dev/null && declare -F spl_desk_roots >/dev/null
}

# li_box_key KEY -> the box config's KEY (spl_box_key: the environment, else
# the box env file); nothing when the resolvers cannot be loaded.
li_box_key() {
  li_cnf_lib || return 0
  spl_box_key "$1"
}

# li_desk_root_user ENV WS BOX -> the user whose root holds <env>/desk/<ws>/<box>,
# in spl_desk_dir's order (spl_desk_roots: the caller's, the desk user's, the
# agent user's, the box user's). A root the caller cannot enter (the agent
# user's 0700 desk dir) is asked through `sudo -n -u <its user> test -d`.
# rc 1, nothing printed: no root holds it. rc 2: it could not be told (no cnf
# library, or a root whose user sudo refuses).
li_desk_root_user() {
  local e="$1" ws="$2" box="$3" u r me unk=0
  [ -n "$e" ] && [ -n "$ws" ] && [ -n "$box" ] && li_cnf_lib || return 2
  me="$(id -un)"
  while IFS=$'\t' read -r u r; do
    [ -n "$r" ] || continue
    if [ -d "$r/desk/$ws/$box" ] || { [ "$u" != "$me" ] && sudo -n -u "$u" test -d "$r/desk/$ws/$box" 2>/dev/null </dev/null; }; then
      printf '%s' "$u"; return 0
    fi
    [ "$u" = "$me" ] || sudo -n -u "$u" true 2>/dev/null </dev/null || unk=1
  done < <(PROJ_PATH="${PROJ_PATH:-$LI_ORC}" spl_desk_roots "$e" 2>/dev/null)
  return $(( unk ? 2 : 1 ))
}

# li_desk_elsewhere ENV WORKSPACE BOX: 0 when the desk named lives on another
# box of the fleet: BOX is not this box and no local root holds it (SPL-5093).
# The one check of both callers of a map row's desk box: spawn-window.sh
# (sw_issue places through that box), do_spl_lane_issue (ends through it) and
# do_spl_issue_close_landed (skips it). A box that does not know its own name
# (the box-desk default), or roots that could not be read, answer 1: the
# caller's own "no desk" failure stays loud instead of a quiet skip.
li_desk_elsewhere() {
  local d rc=0
  [ -n "${3:-}" ] || return 1
  declare -F spl_desk_box_default >/dev/null || . "$LI_ORC/lib/bash/funcs/spl-desk-box.func.sh" || return 1
  d="$(spl_desk_box_default)"
  [ "$d" != box-desk ] && [ "$3" != "$d" ] || return 1
  li_desk_root_user "$1" "$2" "$3" >/dev/null || rc=$?
  [ "$rc" -eq 1 ]
}

# li_desk_where BRIEF -> "<env> <workspace> <desk box>" of the desk
# do_spl_lane_issue places with: the brief's `Workspace:` map row (its env,
# tenant and desk box; spl_lane_issue_ws), else ENV / TENANT_ID or the lease's
# LEASE_ENV / LEASE_TENANT, and DESK_BOX or this box's desk box
# (spl_lane_issue_desk). Nothing when one of them is unknown.
li_desk_where() {
  local t row conf="${SPOOL_ROOT:-/var/spool-hub}/dispatch/lease.conf" e ws box
  if t="$(wr_tenant_of_brief "${1:-}")"; then
    row="$(wr_row "$t" 2>/dev/null)" || return 0
    e="$(wr_field "$row" 1)" ws="$t" box="$(wr_field "$row" 7)"
  else
    e="${ENV:-$(sed -n 's/^LEASE_ENV=\([A-Za-z0-9_.-]*\)$/\1/p' "$conf" 2>/dev/null | tail -1)}"
    ws="${TENANT_ID:-$(sed -n 's/^LEASE_TENANT=\([A-Za-z0-9_.-]*\)$/\1/p' "$conf" 2>/dev/null | tail -1)}"
    box="${DESK_BOX:-$( . "$LI_ORC/lib/bash/funcs/spl-desk-box.func.sh" 2>/dev/null && spl_desk_box_default)}"
  fi
  [ -n "$e" ] && [ -n "$ws" ] && [ -n "$box" ] && printf '%s %s %s' "$e" "$ws" "$box"
  return 0
}

# li_issue_topic KEY -> the issue's own discussion, its task_id in #issues
# (do_spl_issue_status ISSUE_STATUS_TOPIC=1, its `issue-topic` line); nothing
# when the hub did not answer or names none. The lane row's last topic
# (SPL-9013: c-001 put 5 restored lanes there by hand, the hub having refused
# their brief's Topic, a spool task id).
li_issue_topic() {
  [ -n "${1:-}" ] || return 0
  local tag k t
  while IFS=$'\t' read -r tag k t; do
    [ "$tag" = issue-topic ] && [ "$k" = "$1" ] && [[ "$t" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] && { printf '%s\n' "$t"; return 0; }
  done < <(ISSUE_STATUS_TOPIC=1 li_hub_read "$1")
  return 0
}

# li_status_of KEY < ANSWER -> the status on its `issue-status` line, or nothing.
li_status_of() {
  awk -F'\t' -v k="$1" '$1 == "issue-status" && $2 == k && $3 ~ /^[a-z_]+$/ { s = $3 } END { if (s != "") print s }'
}

# li_hub_read KEY -> do_spl_issue_status's whole answer, its refusal line
# too (the hub's "not_found" for an archived or deleted issue); nothing when
# there is no hub to ask. The one hub read of li_hub_status and li_epic_closed.
# LI_WS_ROW (a wr_row answer, set by li_gate for a workspace lane) asks that
# workspace's hub and desk instead of the lease's.
li_hub_read() {
  local key="$1"
  local -a cmd=() ws=()
  [ -n "${LI_WS_ROW:-}" ] && ws=(ENV="$(wr_field "$LI_WS_ROW" 1)" TENANT_ID="$LI_WS_TENANT"
    DESK_AGENT="$(wr_field "$LI_WS_ROW" 6)" DESK_BOX="$(wr_field "$LI_WS_ROW" 7)")
  if [ -n "${LI_HUB_STATUS_CMD:-}" ]; then
    env "${ws[@]}" timeout "${LI_HUB_TIMEOUT:-20}" "$LI_HUB_STATUS_CMD" "$key" 2>&1 </dev/null
    return 0
  fi
  [ "${SPOOL_TEST:-}" != 1 ] && [ -x "$LI_ORC/run" ] || return 0
  li_desk_hop cmd
  (cd "$LI_ORC" && timeout "${LI_HUB_TIMEOUT:-20}" "${cmd[@]}" env "${ws[@]}" ISSUE_REF="$key" ${ISSUE_STATUS_MORE:+ISSUE_STATUS_MORE="$ISSUE_STATUS_MORE"} ${ISSUE_STATUS_TOPIC:+ISSUE_STATUS_TOPIC=1} ${ISSUE_STATUS_LINKS:+ISSUE_STATUS_LINKS=1} \
    SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" ./run -a do_spl_issue_status 2>&1 </dev/null)
  return 0
}

# An issue goes under an open epic only: the hub answers "unknown_parent"
# for an epic that is archived or deleted, and the epic close of SPL-1729
# archives it (SPL-2508: SPL-2372 auto-closed at 00:25Z on 2026-10-18, and
# every queued brief naming it failed at launch, spawn-window exit 12, each
# 10 min). li_epic_closed EPIC -> one reason on stdout when the hub says
# EPIC is done, diss or not a live issue; nothing when it is open or the hub
# did not answer (an outage refuses nothing; the launch still reports it).
# An epic the SPL-1729 close archived (the hub's get answers auto_closed,
# SPL-2607) adds a 2nd TSV field `auto-closed`: a placer may reopen it
# (li_epic_reopen, SPL-2558); a close by a person or an agent has none.
li_epic_closed() {
  local out st mark
  out="$(li_hub_read "$1")"
  st="$(li_status_of "$1" <<<"$out")"
  mark="$(awk -F'\t' -v k="$1" '$1 == "issue-status" && $2 == k { m = $4 } END { if (m == "auto-closed") print "\tauto-closed" }' <<<"$out")"
  case "$st" in
    done|diss) printf '%s is %s on the hub%s\n' "$1" "$st" "$mark" ;;
    "") grep -q 'not_found' <<<"$out" && printf '%s is not a live issue on the hub (archived, deleted or never filed)\n' "$1" ;;
  esac
  return 0
}

# li_brief_epic_closed BRIEF -> one line naming the brief, its epic and the
# fix when the epic the lane would be filed under is closed (li_epic_closed);
# nothing for an open epic, a brief with an `Issue:` key or no epic; the
# `auto-closed` field of li_epic_closed passes through as a 2nd TSV field.
# Callers: do_spl_spawn_enqueue (refuses the ask) and do_spl_spawn_place
# (reopens an auto-closed epic and launches, else hands it to the
# orchestrator instead of launching it).
li_brief_epic_closed() {
  local out epic why mark=""
  out="$(li_brief_epic_spec "$1" 2>/dev/null)" || return 0
  epic="${out#*$'\t'}"
  [ -n "$out" ] && [ -n "$epic" ] || return 0
  why="$(li_epic_closed "$epic")"
  [ -n "$why" ] || return 0
  [[ "$why" != *$'\t'auto-closed ]] || { why="${why%$'\t'auto-closed}"; mark=$'\t'auto-closed; }
  printf "brief %s names epic %s, but %s: point its 'Epic:' line at an open epic, or reopen %s (SPL-2508)%s\n" "$1" "$epic" "$why" "$epic" "$mark"
  return 0
}

# li_epic_reopen EPIC COMMENT: unarchive EPIC, set it wip and comment why, as
# the desk spl_desk_issue_run acts for (the caller resolves it). Callers:
# do_spl_issue_close_landed (a move closed an epic a brief on this box names)
# and do_spl_spawn_place (its head brief names an auto-closed epic, SPL-2558).
# Exit 1 at the first failed call.
li_epic_reopen() {
  spl_desk_issue_run unarchive --ref "$1" >/dev/null &&
    spl_desk_issue_run update --ref "$1" --status wip >/dev/null &&
    spl_desk_issue_run comment --ref "$1" --body "$2" >/dev/null
}

# li_end_cmd ID -> the command that ends a lane's issue without landing.
li_end_cmd() {
  printf "cd csi-spl-orc && sudo -u %s env AGENT_ID=%s LANE_ISSUE_OP=end LANE_ISSUE_STATUS=diss LANE_ISSUE_REASON='<why>' DRY_RUN=0 ./run -a do_spl_lane_issue" "$(u="$(li_desk_user)"; printf '%s' "${u:-<box user>}")" "$1"
}

# li_blocked_cmd ID -> the command that parks a lane's issue whose rest waits
# outside its brief (a guard, another lane's code, the owner's go; SPL-7070).
li_blocked_cmd() {
  printf "cd csi-spl-orc && sudo -u %s env AGENT_ID=%s LANE_ISSUE_OP=end LANE_ISSUE_STATUS=<blocked|onhold> LANE_ISSUE_REASON='<what is left, who unblocks it, the follow-up key>' DRY_RUN=0 ./run -a do_spl_lane_issue" "$(u="$(li_desk_user)"; printf '%s' "${u:-<box user>}")" "$1"
}

# li_landed_cmd ID -> the command for a lane whose work landed in another
# repo (no csi-spl commit can close its key): do_spl_lane_issue checks the
# sha on that repo's origin trunk, then sets the issue done (SPL-2229).
li_landed_cmd() {
  printf "cd csi-spl-orc && sudo -u %s env AGENT_ID=%s LANE_ISSUE_OP=end LANE_ISSUE_STATUS=done LANE_LANDED_REPO=<cnf repo name> LANE_LANDED_SHA=<sha> DRY_RUN=0 ./run -a do_spl_lane_issue" "$(u="$(li_desk_user)"; printf '%s' "${u:-<box user>}")" "$1"
}

# li_applied_cmd ID -> the command for an apply-only lane (a terraform apply,
# an IAM grant, a prd action: no commit): do_spl_lane_issue checks the owner's
# go and the ACCEPTED on the hub, then sets the issue done (SPL-3471).
li_applied_cmd() {
  printf "cd csi-spl-orc && sudo -u %s env AGENT_ID=%s LANE_ISSUE_OP=end LANE_ISSUE_STATUS=done LANE_APPLIED_EVIDENCE='owner=<owner msg uuid> accepted=<ACCEPTED msg uuid>' DRY_RUN=0 ./run -a do_spl_lane_issue" "$(u="$(li_desk_user)"; printf '%s' "${u:-<box user>}")" "$1"
}

# li_gate_ws ROOT ID: a workspace lane (lifetime/issue-tenant) is gated in
# its workspace: LI_WS_TENANT, LI_WS_ROW (wr_row) and LI_WS_CLONE (the map's
# clone, read as of the closer's last fetch) are set for li_gate and
# li_hub_read. A lane of the lease's tenant clears them. A workspace with no
# map row on this box: refused, one line, nothing to read its trunk from.
li_gate_ws() {
  local f="$1/$2/lifetime/issue-tenant" rc=0
  LI_WS_TENANT="" LI_WS_ROW="" LI_WS_CLONE=""
  [ -s "$f" ] || return 0
  LI_WS_TENANT="$(cut -f1 "$f" | sed -n 1p)"
  [[ "$LI_WS_TENANT" =~ ^${WR_TENANT_RE}$ ]] || { echo "exit-clean refused: $f names no tenant" >&2; return 1; }
  LI_WS_ROW="$(wr_row "$LI_WS_TENANT")" || rc=$?
  if (( rc != 0 )); then
    LI_WS_ROW=""
    echo "exit-clean refused: the issue of $2 lives in workspace $LI_WS_TENANT, which has no valid row in $(wr_map) on this box: run /exit-clean on the box that holds it" >&2
    return 1
  fi
  [ -d "$(wr_field "$LI_WS_ROW" 3)/.git" ] && LI_WS_CLONE="$(wr_field "$LI_WS_ROW" 3)"
  return 0
}

# li_end_record KEY END_FILE ID: the gate's verdict on an issue-end record. A
# done record passes only with the repo + sha its check wrote (SPL-2229), or
# the two msg ids of an apply-only end (SPL-3471).
li_end_record() {
  local st repo sha u='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
  IFS=$'\t' read -r st _ _ repo sha <"$2"
  if [ "$st" != "done" ]; then
    echo "issue gate: $1 ended without landing: $(cut -f1,2 "$2" | tr '\t' ' ')" >&2
    return 0
  fi
  if [ "$repo" = applied ]; then
    if [[ "$sha" =~ ^owner=($u)\ accepted=($u)$ ]]; then
      echo "issue gate: $1 applied, no commit: owner go ${BASH_REMATCH[1]:0:8}, ACCEPTED ${BASH_REMATCH[2]:0:8} (checked)" >&2
      return 0
    fi
    echo "exit-clean refused: $2 says applied but names no owner + ACCEPTED msg ids; set it with the check: $(li_applied_cmd "$3")" >&2
    return 3
  fi
  if [ -n "$repo" ] && [[ "$sha" =~ ^[0-9a-f]{7,40}$ ]]; then
    echo "issue gate: $1 landed in another repo: $repo ${sha:0:12} (checked on its origin trunk)" >&2
    return 0
  fi
  echo "exit-clean refused: $2 says done but names no repo + sha; set it with the check: $(li_landed_cmd "$3")" >&2
  return 3
}

# li_review_lane ROOT ID KEY -> the owner of KEY, 0 when the lane only
# reviews or shares KEY (SPL-5096; c-207 on csi-rel SPL-17, c-906, c-244): KEY
# is the issue the lane was placed on, never one it filed (lifetime/origin-issue),
# and then either
#   - its brief says `Issue-Role: shared` (SPL-6099: a panel, planner-peer or
#     R7 seat on a round's or another lane's issue), or
#   - its brief's Author: line names another lane, or names no lane id at all
#     (a round's "Author: the planner seat (claude, placement ...)": m-484 and
#     m-486 ended SPL-6081 / SPL-6080 diss while the rounds' rows were live,
#     SPL-6099), and its heading says review.
# Heading + Author: + placed key, because each alone also matches a coding
# lane: heading + Author: c-897 (filed its own issue), heading + placed key:
# c-140 (applies R7 findings, no Author: line). Measured on the 345 lanes with
# an issue, 2026-11-08: 129 match, all reviewers. A round's panel seat
# (heading "panel seat" or "doc review") reviews too (SPL-5633). ID may be a
# retired generation (<id>.<spawned-utc>, spl_lane_issue_life).
li_review_lane() {
  local life="$1/$2/lifetime" self="${2%%.*}" a rc=0
  [ "$(li_origin_of_agent "$1" "$2")" = "$3" ] || return 1
  a="$(li_author_of "$life/brief.md" "$self")" || rc=$?
  if grep -qiE '^[-*_ >]*Issue[- ]Role[*_ ]*:[*_` ]*shared([^A-Za-z]|$)' "$life/brief.md" 2>/dev/null; then
    (( rc == 2 )) && return 1
    printf '%s\n' "${a:-the owning lane}"; return 0
  fi
  li_review_head "$life/brief.md" || return 1
  (( rc == 0 )) || return 1
  printf '%s\n' "$a"
}

# li_review_head BRIEF: 0 when the brief's heading says review (R7, reviewer,
# re-review, language review, review seat, review only, panel seat, doc review).
li_review_head() {
  grep -m1 '^# ' "$1" 2>/dev/null | grep -qiE '\b(R7|re-?review(er)?|reviewer|language review|review seat|review only|panel seat|doc review)\b'
}

# li_share_owner ROOT ID KEY: who owns the KEY that lane ID is placed on, one
# answer for do_spl_lane_issue's onhold end and /exit-clean's PAUSED gate
# (SPL-7824). rc 0: another lane, printed; rc 1: ID itself; rc 2: cannot tell,
# the reason printed. Only a shared brief with no Author: line and no review
# heading asks li_other_holder: it names no owner but "the owning lane".
li_share_owner() {
  local owner root="${1%/.retired}" brief="$1/$2/lifetime/brief.md"
  owner="$(li_review_lane "$1" "$2" "$3")" || return 1
  if grep -qiE '^Author[*_ ]*:' "$brief" 2>/dev/null || li_review_head "$brief"; then
    printf '%s\n' "$owner"; return 0
  fi
  li_other_holder "$root" "${2%%.*}" "$3"
}

# li_other_holder ROOT SELF KEY -> another live lane that holds KEY and has not
# ended it (rc 0): a registry.tsv row of this box whose lifetime/issue is KEY,
# else a live row of the fleet lane map (<id>@<box>). rc 1: none; rc 2: the
# registry or the fleet was not read, the reason printed, never "none".
li_other_holder() {
  local id ids rows box reg="$1/registry.tsv"
  ids="$(cut -f1 "$reg" 2>/dev/null | sed -E 's/^.*: //; s/@.*//' | awk 'NF && !seen[$0]++')"
  [ -n "$ids" ] || { echo "$reg is missing, unreadable or empty"; return 2; }
  while IFS= read -r id; do
    [ "$id" != "$2" ] && [ ! -e "$1/$id/lifetime/issue-end" ] || continue
    [ "$(grep -m1 -oE "^${LI_KEY_RE}\$" "$1/$id/lifetime/issue" 2>/dev/null)" = "$3" ] || continue
    printf '%s\n' "$id"; return 0
  done <<<"$ids"
  rows="$(li_fleet_holders "$3")" || { echo "the fleet lane map did not answer for every box (LOCAL-ONLY)"; return 2; }
  while IFS=$'\t' read -r id box; do
    [ -n "$id" ] || continue
    [ "$box" = here ] && { [ "$id" = "$2" ] || [ -e "$1/$id/lifetime/issue-end" ]; } && continue
    printf '%s\n' "$id${box:+@$box}"; return 0
  done <<<"$rows"
  return 1
}

# li_fleet_holders KEY -> `<id> TAB <box>` per live lane of the fleet lane map
# (lane-map.sh) on KEY, the box of this machine as "here". rc 1: the hub did not
# answer, so the map holds this box only. LANE_ISSUE_LANES_CMD (tests) prints
# the map's JSON instead; a test with none set reads no hub.
li_fleet_holders() {
  local read_cmd="${LANE_ISSUE_LANES_CMD:-}"
  [ -n "$read_cmd" ] || [ "${SPOOL_TEST:-}" != 1 ] || return 1
  [ -n "$read_cmd" ] || read_cmd="timeout 90 bash '$(dirname "${BASH_SOURCE[0]}")/../scripts/lane-map.sh' list --json"
  bash -c "$read_cmd" 2>/dev/null </dev/null | sed -n '/^{/,$p' | jq -rse --arg k "$1" '
    .[0] | (first(.load[] | select(.here) | .box) // "") as $b
    | if .hub != "ok" or $b == "" then error("local only") else "", (.lanes[] | select(.state == "live" and .issue_key == $k)
      | [.agent_id, (if .agent_box == $b then "here" else .agent_box end)] | @tsv) end' 2>/dev/null
}

# li_author_of BRIEF SELF -> the brief's first Author: line as an owner: the
# first lane id on it that is not SELF, else its text up to a "(" or ";" (a
# placement, e.g. "the planner seat"). rc 1: no Author: line; rc 2: the line
# names only SELF (the lane is its own author).
li_author_of() {
  local line a
  line="$(grep -m1 -iE '^Author[*_ ]*:' "$1" 2>/dev/null)" || return 1
  # the id letters from their one home (SPL-5470: a codex o- author was missed)
  [ -n "${SPOOL_AGENT_ID_NEW_RX:-}" ] || . "$(dirname "${BASH_SOURCE[0]}")/spool-env.inc.sh"
  a="$(grep -oE "\b${SPOOL_AGENT_ID_NEW_RX}\b" <<<"$line" | grep -vx "$2" | sed -n 1p)"
  [ -n "$a" ] && { printf '%s\n' "$a"; return 0; }
  grep -qE "\b${SPOOL_AGENT_ID_NEW_RX}\b" <<<"$line" && return 2
  a="$(sed -E 's/^[^:]*:[*_` ]*//; s/[(;].*$//; s/[[:space:]]+$//' <<<"$line" | cut -c1-60)"
  [ -n "$a" ] || return 1
  printf '%s\n' "$a"
}

# li_own_cites ROOT ID WORKDIR KEY -> the lane's own trunk commits whose
# message names KEY anywhere (subject, body or trailer). "Its own" is read
# from <ROOT>/<ID>/lifetime/push-master/pushes.log, the `<utc> <base>..<sha>`
# ranges do_spl_push_master appends once per landed push of THIS lane (base =
# the branch right before the push): li_landed and li_cites read the key on
# the trunk, which is every lane's work. A range whose sha this checkout lacks
# is skipped, and a commit not on the trunk (a review/ branch push) is not
# counted.
li_own_cites() {
  local f="$1/$2/lifetime/push-master/pushes.log" t r h k="(^|[^A-Za-z0-9-])$4([^0-9]|\$)"
  [ -r "$f" ] || return 0
  t="$(li_trunk "$3")" || return 0
  while read -r _ r; do
    [[ "$r" =~ ^([0-9a-f]{40})\.\.([0-9a-f]{40})$ ]] || continue
    li_git "$3" cat-file -e "${BASH_REMATCH[2]}^{commit}" 2>/dev/null || continue
    while read -r h; do
      li_git "$3" merge-base --is-ancestor "$h" "$t" 2>/dev/null && printf '%s\n' "$h"
    done < <(li_git "$3" log --format=%H -E --grep="$k" "$r" 2>/dev/null)
  done <"$f" | awk '!seen[$0]++'
}

# li_shared_row ROOT ID WORKDIR KEY: a row lane on a shared multi-row issue
# (SPL-6257; spec 071 section 7.9's rows T1..T9 on SPL-6239): its brief says
# `Issue-Role: shared`, KEY is the issue it was placed on (origin-issue), and
# each row cites KEY outside its commit scope with no Closes:, so KEY stays
# wip for the next rows and li_landed finds nothing. 0: the lane landed at
# least one own commit citing KEY (li_own_cites) and their docs are current,
# one stderr line, nothing read or written on the hub; 3: the docs rule
# refuses; 1: not such a lane, or nothing of its own landed (the gate goes on).
li_shared_row() {
  local own v
  [ "$(li_origin_of_agent "$1" "$2")" = "$4" ] || return 1
  grep -qiE '^[-*_ >]*Issue[- ]Role[*_ ]*:[*_` ]*shared([^A-Za-z]|$)' "$1/$2/lifetime/brief.md" 2>/dev/null || return 1
  mapfile -t own < <(li_own_cites "$1" "$2" "$3" "$4")
  [ "${#own[@]}" -gt 0 ] || return 1
  v="$(li_docs_verdict "$3" "${own[@]}")"
  if [[ "$v" == missing* ]]; then
    echo "exit-clean refused: $4 is shared and this lane's ${#own[@]} commit(s) change behaviour (${v#missing }) with no csi-spl-doc/ change and no 'Docs: none (<why>)' trailer; land a doc change citing $4, or a commit citing $4 whose message carries 'Docs: none (<why>)'" >&2
    return 3
  fi
  echo "issue gate: $4 is shared: this lane landed ${#own[@]} commit(s) citing it, newest $(li_git "$3" rev-list --no-walk -n 1 "${own[@]}" | cut -c1-12); docs: ${v#ok }; the issue is left as it is for its other rows" >&2
  return 0
}

# li_patch_ids WORKDIR REV-LIST-ARGS... -> the patch-id of each listed commit,
# oldest first. rc 1: git failed, no commit, or one with no patch-id (a merge,
# an empty commit): never a shorter list that could compare equal. No
# --topo-order (SPL-10318): with a commit-graph file git then lists the left
# side too. A branch with no merge is one chain, and git reaches a parent only
# through its child, so the order is exact whatever the commit times are.
li_patch_ids() {
  local w="$1" n ids; shift
  n="$(li_git "$w" rev-list --count --right-only "$@" 2>/dev/null)" && [ "${n:-0}" -gt 0 ] || return 1
  ids="$(li_git "$w" log --right-only --reverse --format='commit %H' -p --no-diff-merges \
    --no-color --no-ext-diff --no-textconv --full-index --binary "$@" 2>/dev/null | git patch-id --verbatim | cut -d' ' -f1)"
  [ "$(grep -c . <<<"$ids")" = "$n" ] && printf '%s\n' "$ids"
}

# li_pure_rebase WORKDIR SHA (SPL-10266): 0 when HEAD is SHA rebased: their
# commits not on the trunk have the same patch-ids in the same order, or
# HEAD's equal SHA's less those whose patch the trunk holds (a rebase drops
# them). rc 1: anything else, an unreadable trunk or SHA too.
li_pure_rebase() {
  local t mine theirs
  t="$(li_trunk "$1")" && mine="$(li_patch_ids "$1" "$t...HEAD")" || return 1
  theirs="$(li_patch_ids "$1" "$t...$2")" && [ "$mine" = "$theirs" ] && return 0
  theirs="$(li_patch_ids "$1" --cherry-pick "$t...$2")" && [ "$mine" = "$theirs" ]
}

# li_ready_pushed ROOT ID WORKDIR KEY (SPL-8506): a worker that filed its own
# issue sends READY and exits at once (owner 67117faf); its issue stays wip
# until a lander lands the branch, so li_gate would trap it. 0: the newest
# READY (kind result, body opens READY) in <ROOT>/<ID>/outbox went to a role
# seat or the lane's reporter (REP_TO), names a review/ or wip/ branch, and
# `git ls-remote origin` shows that branch at a sha the READY names (7+ hex);
# WORKDIR is clean and HEAD is that sha, behind it (nothing unpushed) or a pure
# rebase of it (li_pure_rebase). One stderr line; the issue is not read or
# written (left wip for the lander).
# 1: anything else (the gate goes on and refuses as before). When only HEAD is
# wrong, LI_READY_WHY says so for the caller's refusal; else it is empty.
li_ready_pushed() {
  local w="$3" f body to br rsha tok ok="" head rb=""
  LI_READY_WHY=""
  f="$(find "$1/$2/outbox" -maxdepth 1 -type f -name '*.json' -print0 2>/dev/null |
    xargs -0 -r jq -r 'select(type == "object" and .kind == "result" and ((.body // "") | test("^([[:space:]]|[*_#>`])*READY"))) | [(.ts // ""), input_filename] | @tsv' 2>/dev/null |
    sort | tail -n 1 | cut -f2)"
  [ -n "$f" ] || return 1
  body="$(jq -r '.body // ""' "$f" 2>/dev/null)" to="$(jq -r '.to // ""' "$f" 2>/dev/null)"
  to="${to%@*}"
  if ! { declare -F send_role_seat >/dev/null && send_role_seat "$to"; } && [ "$to" != "${REP_TO%@*}" ]; then return 1; fi
  br="$(printf '%s\n' "$body" | grep -oE '(review|wip)/[A-Za-z0-9][A-Za-z0-9._/-]*[A-Za-z0-9]' | sed -n 1p)"
  [ -n "$br" ] || return 1
  rsha="$(timeout 30 git -c safe.directory='*' -C "$w" ls-remote origin "refs/heads/$br" 2>/dev/null | awk 'NR == 1 { print $1 }')"
  [[ "$rsha" =~ ^[0-9a-f]{40}$ ]] || return 1
  while read -r tok; do [ "${rsha#"$tok"}" != "$rsha" ] && ok=1; done < <(printf '%s\n' "$body" | grep -oE '\b[0-9a-f]{7,40}\b')
  [ -n "$ok" ] || return 1
  [ -z "$(li_git "$w" status --porcelain 2>/dev/null)" ] || return 1
  if ! li_git "$w" merge-base --is-ancestor HEAD "$rsha" 2>/dev/null; then
    head="$(li_git "$w" rev-parse --short=12 HEAD 2>/dev/null)"
    if ! li_pure_rebase "$w" "$rsha"; then
      LI_READY_WHY="HEAD $head differs from the pushed ${rsha:0:12} of your READY ($br) and is no pure rebase of it; see the difference: git -C $w fetch -q origin $br && git -C $w range-diff $(li_trunk "$w" || echo origin/master) ${rsha:0:12} $head; then push HEAD and send a new READY"
      return 1
    fi
    rb=" (HEAD $head is a pure rebase of it)"
  fi
  echo "issue gate: $4 READY $(jq -r '.msg_id // "" | .[0:8]' "$f" 2>/dev/null) to $to: $br at ${rsha:0:12} is on origin, the worktree clean and nothing unpushed$rb; the issue is left wip for the lander" >&2
  return 0
}

# li_gate SPOOL_ROOT ID WORKDIR: 0 = the lane may exit; 3 = refused, one line
# on stderr naming what is missing and the command that fixes it. With no
# landed commit and no end reason it asks the hub last: an issue the
# orchestrator already set done there (an apply-only lane, no code commit)
# passes; any other status, or no answer, is refused as before (SPL-1813).
li_gate() {
  local root="$1" id="$2" w="$3" key end v
  local -a shas=()
  key="$(li_key_of_agent "$root" "$id")"
  # No key: a lane placed before the rule; not checked, and silent (the
  # ACCEPTED line stays the gate's one line).
  [ -n "$key" ] || return 0
  # A reviewer's exit reads and writes nothing of the author's issue.
  if v="$(li_review_lane "$root" "$id" "$key")"; then
    echo "issue gate: $key is $v's, this lane only reviews it: not checked, left as it is" >&2
    return 0
  fi
  li_gate_ws "$root" "$id" || return 3
  [ -n "${LI_WS_CLONE:-}" ] && w="$LI_WS_CLONE"
  end="$root/$id/lifetime/issue-end"
  local -a cites=()
  mapfile -t shas < <(li_landed "$w" "$key")
  if [ "${#shas[@]}" -eq 0 ]; then
    li_shared_row "$root" "$id" "$w" "$key"; v=$?; (( v == 1 )) || return "$v"
    [ -s "$end" ] && { li_end_record "$key" "$end" "$id"; return; }
    if [ "$(li_hub_status "$key")" = "done" ]; then
      echo "issue gate: $key done on the hub (no landed commit)" >&2
      return 0
    fi
    li_ready_pushed "$root" "$id" "$3" "$key" && return 0
    [ -z "${LI_READY_WHY:-}" ] || { echo "exit-clean refused: issue $key is still wip and your READY does not count: $LI_READY_WHY" >&2; return 3; }
    echo "exit-clean refused: issue $key is still wip: no commit on $(li_trunk "$w" || echo origin/master) closes it (a fix|feat|perf|refactor subject with $key in its scope, or a 'Closes: $key' trailer; fetch first) and no end reason; land a commit citing $key, or end it: $(li_end_cmd "$id"); work landed in another repo: $(li_landed_cmd "$id"); apply-only work: $(li_applied_cmd "$id")" >&2
    return 3
  fi
  mapfile -t cites < <(li_cites "$w" "$key")
  v="$(li_docs_verdict "$w" "${cites[@]}")"
  if [[ "$v" == missing* ]]; then
    echo "exit-clean refused: $key changes behaviour (${v#missing }) with no csi-spl-doc/ change and no 'Docs: none (<why>)' trailer in its ${#cites[@]} commit(s); land a doc change citing $key, or a commit citing $key whose message carries 'Docs: none (<why>)'" >&2
    return 3
  fi
  echo "issue gate: $key landed in ${#shas[@]} commit(s), newest ${shas[0]:0:12}; docs: ${v#ok }" >&2
  return 0
}
