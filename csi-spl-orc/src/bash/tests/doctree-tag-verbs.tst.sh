#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_desk_doctree passes the tag verbs of a Qto doc (SPL-9483) to
#          the desk's spool: `tags` as a read, `tag-add` and `tag-remove` as
#          writing verbs. The binary is a stub recording its argv.
#   1. tags runs as it is, whatever DRY_RUN says
#   2. DRY_RUN=1 (the default): a write makes only the parse-only
#      `doctree --check` call (SPL-2545)
#   3. DRY_RUN=0: the stub runs as `doctree tag-add <doc> <tag>`
#   4. DRY_RUN=0 under another agent's seat: refused, no spool call (SPL-2078)
#   5. a tag of 8 hex digits (20261227) is a tag, not a short id; a short doc
#      id is still refused (SPL-5338)
#   6. the hub's refusal is shown and fails the action
#   7. translation-set (spec 202, SPL-7156), which records a translation's
#      language check, is a writing verb: --check in a dry run, else the call
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

trap 'rm -rf "$T"' EXIT
orc_stub 1 gcloud curl docker cloud-sql-proxy spool tmux
D="$T/state/dev/desk/t1/box-desk"
mkdir -p "$D/spool/a-177" "$D/spool/.hub" "$D/keys" "$T/state/dev/bin"
echo '{"box-desk":["a-177"]}' >"$D/spool/.hub/roster.json"
cat >"$T/state/dev/bin/spool" <<'EOF_STUB'
#!/usr/bin/env bash
printf 'argv|%s\n' "$*" >>"$CALLS"
[[ -z "${STUB_REFUSE:-}" ]] || { echo "spool: $STUB_REFUSE" >&2; exit 1; }
echo '{"doc":"d1","tags":["billing"]}'
EOF_STUB
chmod +x "$T/state/dev/bin/spool"

# run [VAR=value]... - the action; stub calls in $T/calls, output in $T/o, rc in $rc
run() {
  : >"$T/calls"
  SNIPPET='do_spl_desk_cnf() { SPL_HUB_URL=https://hub.invalid; }
do_spl_desk_doctree' in_orc TENANT_ID=t1 DESK_BOX=box-desk DESK_AGENT=a-177 AGENT_ID=a-177 CALLS="$T/calls" "$@" >"$T/o" 2>&1
  rc=$?
}
argv() { sed -n 's/^argv|//p' "$T/calls"; }
# ran <argv> - the action passed and the stub got exactly this one call
ran() { [[ $rc -eq 0 && "$(argv)" == "$1" ]]; }
why() { echo "(rc=$rc): $(argv) / $(cat "$T/o")"; }

# --- 1. the read ----------------------------------------------------------------------------
run DOCTREE_ARGS='tags d1'
ran "doctree tags d1" && grep -q '"tags":\["billing"\]' "$T/o" &&
  pass "tags is a read: it runs with DRY_RUN unset" || fail "tags $(why)"

for v in tag-add tag-remove; do
  # --- 2. / 3. dry run, live
  run DOCTREE_ARGS="$v d1 billing"
  ran "doctree --check $v d1 billing" && grep -q 'OK DRY_RUN nothing was written' "$T/o" &&
    pass "DRY_RUN=1: $v writes nothing, only the --check call" || fail "$v dry run $(why)"
  run DOCTREE_ARGS="$v d1 billing" DRY_RUN=0
  ran "doctree $v d1 billing" && pass "DRY_RUN=0: $v reaches the desk spool" || fail "$v $(why)"

  # --- 4. another agent's seat
  run AGENT_ID=c-999 DOCTREE_ARGS="$v d1 billing" DRY_RUN=0
  [[ $rc -ne 0 && -z "$(argv)" ]] && grep -q 'DESK_AGENT=a-177 is not you (c-999)' "$T/o" &&
    pass "DRY_RUN=0 by another agent: $v refused, no spool call" || fail "$v by c-999 $(why)"

  # --- 5. short ids
  run DOCTREE_ARGS="$v d1 20261227"
  ran "doctree --check $v d1 20261227" && pass "$v: a tag of 8 hex digits is no short id" || fail "$v 20261227 $(why)"
  run DOCTREE_ARGS="$v 0d291303 billing" DRY_RUN=0
  [[ $rc -ne 0 && -z "$(argv)" ]] && grep -q 'short id(s) 0d291303:' "$T/o" &&
    pass "$v: a short doc id is refused" || fail "$v 0d291303 $(why)"
done

# --- 6. the hub refuses ---------------------------------------------------------------------
run DOCTREE_ARGS='tag-add d1 k' DRY_RUN=0 STUB_REFUSE='400: too_many_tags (a document has at most 10 tags)'
[[ $rc -ne 0 ]] && grep -q 'FATAL spool doctree tag-add .*400: too_many_tags' "$T/o" &&
  pass "the hub's refusal is shown and fails the action" || fail "refusal $(why)"

# --- 7. translation-set ---------------------------------------------------------------------
set_check='translation-set d1 fi check=20261231T010203Z-0a1b2c3d:7:9'
run DOCTREE_ARGS="$set_check"
ran "doctree --check $set_check" && pass "DRY_RUN=1: translation-set writes nothing, only the --check call" || fail "translation-set dry run $(why)"
run DOCTREE_ARGS="$set_check" DRY_RUN=0
ran "doctree $set_check" && pass "DRY_RUN=0: translation-set reaches the desk spool" || fail "translation-set $(why)"
run AGENT_ID=c-999 DOCTREE_ARGS="$set_check" DRY_RUN=0
[[ $rc -ne 0 && -z "$(argv)" ]] && grep -q 'DESK_AGENT=a-177 is not you (c-999)' "$T/o" &&
  pass "DRY_RUN=0 by another agent: translation-set refused, no spool call" || fail "translation-set by c-999 $(why)"

echo "doctree-tag-verbs: $fails failure(s)"
((fails == 0))
