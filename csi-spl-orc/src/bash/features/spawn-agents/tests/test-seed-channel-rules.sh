#!/usr/bin/env bash
# A seat whose brief names a mapped channel (`Channel: <tenant> #<channel>`)
# reads that channel's rules doc before it acts, at its first seed and at
# every rotation/restart seed (SPL-3500; owner HUM-10 msg 4501003a). The seed
# generator exports the doc to a file and the seed names it; the doc's rules
# are never copied into the seed. Renders seeds with SPAWN_DRY_RUN=1 and
# SPAWN_PLAN_DIR (the export lands in the plan dir) and a stub export
# (CHANNEL_RULES_EXPORT_CMD). Cases: the mapped seat gets the line and a
# non-empty file; a seat on another channel, or with no Channel: line, gets
# no change; a failed and an empty export are FATAL and write no seed; an
# export that fails once is retried and passes, one that always fails names
# its last error line in the FATAL (SPL-5545; delays 0 here), a FATAL the
# export printed on stdout included (SPL-7663); the desk-backed export runs
# as the user whose desk root seats the desk agent (SPL-7663); a
# rotation seed (a BRIEF with no Channel: line) still gets it from the
# recorded task brief. Control: spawn-core without the CHANNEL_RULES slot ->
# the line is missing.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
export SPAWN_DRY_RUN=1 SPOOL_BIN=/opt/x/spool
export SPAWN_GIT_IDENTITY='FirstName LastName <dev@example.com>'
export CHANNEL_RULES_RETRY_DELAYS=0
DOC=0a1b2c3d-1111-2222-3333-444455556666
printf 'acme\tops\t%s\tprd\tc-900\n' "$DOC" > "$SPOOL_ROOT/channel-rules.tsv"
export CHANNEL_RULES_EXPORT_CMD='printf "# 1 Rules of %s\n\n- rule one, doc %s, env %s, as %s\n" "$CR_TENANT" "$CR_DOC" "$CR_ENV" "$CR_AGENT"'

printf '# Seat brief: ops seat\n\nEpic: SPL-1\nChannel: acme #ops\n\nWork.\n' > "$T_TMP/ops.md"
printf '# Seat brief: other seat\n\nChannel: acme #sales\n\nWork.\n' > "$T_TMP/other.md"
printf '# Lane brief: about the ops seats, mentions acme #ops only in prose\n\nWork.\n' > "$T_TMP/prose.md"
printf '# Rotation seed\n\nRead your brief and the handoff.\n' > "$T_TMP/seed.md"
mkdir -p "$T_TMP/plain"

seed() {  # SCRIPTS_DIR ID BRIEF PLAN -> prints the rendered seed; rc of the spawn in $T_TMP/rc
  rm -rf "$4"; mkdir -p "$4"
  SPAWN_PLAN_DIR="$4" bash "$1/spawn-claude.sh" "$2" "$T_TMP/plain" "$3" "rules" >"$4/out" 2>&1
  echo $? > "$T_TMP/rc"
  cat "$4/prompt.txt" 2>/dev/null
}

s="$(seed "$T_SCRIPTS" c-901 "$T_TMP/ops.md" "$T_TMP/p1")"
has "mapped seat: the seed carries the rules line" "CHANNEL RULES (acme #ops): before you act" "$s"
has "... naming the exported file" "read $T_TMP/p1/channel-rules.md, the export of qto doc $DOC" "$s"
check "... and that file is non-empty" test -s "$T_TMP/p1/channel-rules.md"
has "... holding the doc's export" "rule one, doc $DOC, env prd, as c-900" "$(cat "$T_TMP/p1/channel-rules.md" 2>/dev/null)"
hasnt "... the doc's rules are not copied into the seed" "rule one" "$s"
has "... the plan names the step" "PLAN rules" "$(cat "$T_TMP/p1/out")"

s="$(seed "$T_SCRIPTS" c-902 "$T_TMP/other.md" "$T_TMP/p2")"
hasnt "seat on an unmapped channel: no rules line" "CHANNEL RULES" "$s"
check "... and no file" test ! -e "$T_TMP/p2/channel-rules.md"
has "... the seed is still written" "Your spool agent id is c-902" "$s"

s="$(seed "$T_SCRIPTS" c-903 "$T_TMP/prose.md" "$T_TMP/p3")"
hasnt "brief that only mentions the channel in prose: no rules line" "CHANNEL RULES" "$s"

s="$(CHANNEL_RULES_EXPORT_CMD='exit 7' seed "$T_SCRIPTS" c-904 "$T_TMP/ops.md" "$T_TMP/p4")"
eq "failed export: the spawn fails" 1 "$(cat "$T_TMP/rc")"
has "... with a FATAL naming the doc" "FATAL channel rules: the export of qto doc $DOC" "$(cat "$T_TMP/p4/out")"
check "... and writes no seed" test ! -e "$T_TMP/p4/prompt.txt"
check "... and no rules file" test ! -e "$T_TMP/p4/channel-rules.md"

s="$(CHANNEL_RULES_EXPORT_CMD='printf "  \n\n"' seed "$T_SCRIPTS" c-905 "$T_TMP/ops.md" "$T_TMP/p5")"
eq "empty export: the spawn fails" 1 "$(cat "$T_TMP/rc")"
has "... with a FATAL" "or is empty" "$(cat "$T_TMP/p5/out")"
check "... and writes no seed" test ! -e "$T_TMP/p5/prompt.txt"

# A transient failure (a hub dial timeout) is retried: the first try fails,
# the second exports. Control: today's single try fails this spawn.
once="$T_TMP/once.n"
s="$(CHANNEL_RULES_EXPORT_CMD="n=\$(cat $once 2>/dev/null || echo 0); echo \$((n + 1)) > $once; [ \"\$n\" -ge 1 ] || { echo 'dial tcp: i/o timeout' >&2; exit 1; }; printf '# 1 Rules\n\n- rule once\n'" seed "$T_SCRIPTS" c-911 "$T_TMP/ops.md" "$T_TMP/p11")"
eq "export that fails once: the spawn passes" 0 "$(cat "$T_TMP/rc")"
eq "... after 2 tries" 2 "$(cat "$once" 2>/dev/null)"
has "... and the rules file holds the export" "rule once" "$(cat "$T_TMP/p11/channel-rules.md" 2>/dev/null)"
has "... the retry is named with its error" "try 1 of 3, failed (exit 1) or is empty, last error: dial tcp: i/o timeout" "$(cat "$T_TMP/p11/out")"

always="$T_TMP/always.n"
s="$(CHANNEL_RULES_EXPORT_CMD="echo x >> $always; echo 'first line' >&2; echo 'dial tcp 10.0.0.1:443: connect: timed out' >&2; exit 1" seed "$T_SCRIPTS" c-912 "$T_TMP/ops.md" "$T_TMP/p12")"
eq "export that always fails: the spawn fails" 1 "$(cat "$T_TMP/rc")"
eq "... after CHANNEL_RULES_TRIES tries (3)" 3 "$(wc -l < "$always" 2>/dev/null)"
has "... the FATAL names its last error line" "after 3 tries, last error: dial tcp 10.0.0.1:443: connect: timed out" "$(cat "$T_TMP/p12/out")"
check "... and writes no seed" test ! -e "$T_TMP/p12/prompt.txt"
check "... and leaves no tmp or err file" test -z "$(find "$T_TMP/p12" -name '*.tmp.*' -o -name '*.err.*')"

printf 'acme\tops\tnot-a-uuid\tprd\tc-900\n' > "$T_TMP/bad.tsv"
s="$(SPOOL_CHANNEL_RULES_MAP="$T_TMP/bad.tsv" seed "$T_SCRIPTS" c-906 "$T_TMP/ops.md" "$T_TMP/p6")"
eq "malformed map row: the spawn fails" 1 "$(cat "$T_TMP/rc")"
has "... with a FATAL naming the row" "is not '<doc uuid> <dev|prd> <agent id>'" "$(cat "$T_TMP/p6/out")"

# A rotation or restart hands spawn-core a seed file as BRIEF; the task brief
# is still lifetime/brief.md (spawn-core records BRIEF over it only later).
mkdir -p "$SPOOL_ROOT/c-907/lifetime"; cp "$T_TMP/ops.md" "$SPOOL_ROOT/c-907/lifetime/brief.md"
s="$(seed "$T_SCRIPTS" c-907 "$T_TMP/seed.md" "$T_TMP/p7")"
has "rotation seed: the rules line from the recorded task brief" "CHANNEL RULES (acme #ops)" "$s"
check "... and a non-empty file" test -s "$T_TMP/p7/channel-rules.md"

s="$(seed "$T_SCRIPTS" c-908 "$T_TMP/seed.md" "$T_TMP/p8")"
hasnt "rotation seed of a seat with no channel: no rules line" "CHANNEL RULES" "$s"

# A dry run without a plan dir exports nothing and names the live path.
out="$(CHANNEL_RULES_EXPORT_CMD='exit 7' bash "$T_SCRIPTS/spawn-claude.sh" c-909 "$T_TMP/plain" "$T_TMP/ops.md" rules 2>&1)"
has "dry run, no plan dir: the line names the live file" "read $SPOOL_ROOT/c-909/lifetime/channel-rules.md" "$out"

# SPL-7663 (b): do_log writes an action's FATAL to stdout. A failed export
# whose only line is a FATAL on stdout is named by it, not "none"; and a
# non-zero export is a failure even when it printed markdown.
s="$(CHANNEL_RULES_EXPORT_CMD="echo 'INFO reading'; echo 'FATAL c-900 has no seat in the box-x desk of acme (ENV=prd)'; exit 1" seed "$T_SCRIPTS" c-913 "$T_TMP/ops.md" "$T_TMP/p13")"
eq "export FATAL on stdout: the spawn fails" 1 "$(cat "$T_TMP/rc")"
has "... the FATAL names the stdout FATAL line, not none" "after 3 tries, last error: FATAL c-900 has no seat in the box-x desk of acme (ENV=prd)" "$(cat "$T_TMP/p13/out")"
s="$(CHANNEL_RULES_EXPORT_CMD="printf '# 1 Rules\n\n- half a doc\n'; exit 1" seed "$T_SCRIPTS" c-914 "$T_TMP/ops.md" "$T_TMP/p14")"
eq "non-zero export with markdown on stdout: the spawn fails" 1 "$(cat "$T_TMP/rc")"
check "... and writes no rules file" test ! -e "$T_TMP/p14/channel-rules.md"

# SPL-7663 (a): the desk-backed export (no CHANNEL_RULES_EXPORT_CMD) runs as
# the user whose desk root seats the desk agent, not as the spawner. A
# sandbox orc (CR_ORC) whose ./run logs who called it; spl_desk_roots and
# spl_desk_box_default stubbed over two sandbox roots; the hop is a stub
# (SPL_DESK_AS_CMD) that logs its arguments and runs the rest as the caller.
CRO="$T_TMP/cr-orc"; mkdir -p "$CRO"
cat > "$CRO/run" <<EOF
#!/usr/bin/env bash
echo "RUN hopped=\${SPL_DESK_HOPPED:-} env=\$ENV tenant=\$TENANT_ID agent=\$DESK_AGENT args=\$DOCTREE_ARGS \$*" >> "\$CR_RUN_LOG"
printf '# 1 Rules\n\n- rule from the desk\n'
EOF
printf '#!/usr/bin/env bash\necho "AS $*" >> "$CR_AS_LOG"\nshift 2\nexec "$@"\n' > "$T_TMP/cr-as"
chmod +x "$CRO/run" "$T_TMP/cr-as"
cr_run() {  # CASE -> cr_export over $T_TMP/<CASE>/{me,desk} roots; rc in $T_TMP/<CASE>/rc
  local c="$T_TMP/$1"
  env -u CHANNEL_RULES_EXPORT_CMD CR_ORC="$CRO" SPL_DESK_AS_CMD="$T_TMP/cr-as" \
    CR_RUN_LOG="$c/run.log" CR_AS_LOG="$c/as.log" ROOT_ME="$c/me" ROOT_DESK="$c/desk" bash -c '
      . "$1"
      spl_desk_box_default() { printf box-x; }
      spl_desk_roots() { printf "%s\t%s\n" "$(id -un)" "$ROOT_ME"; printf "t-desk-user\t%s\n" "$ROOT_DESK"; }
      cr_export acme "$2" prd c-900 "$3"' _ "$T_FEAT/lib/channel-rules.inc.sh" "$DOC" "$c/rules.md" >"$c/out" 2>&1
  echo $? > "$c/rc"
}
mkdir -p "$T_TMP/ca/me/desk/acme/box-x" "$T_TMP/ca/desk/desk/acme/box-x/spool/c-900"
cr_run ca
eq "desk seated under another user's root: the export passes" 0 "$(cat "$T_TMP/ca/rc")"
has "... it runs as that user (the hop names it)" "AS t-desk-user -- env" "$(cat "$T_TMP/ca/as.log" 2>/dev/null)"
has "... once, marked hopped, with the desk inputs" "RUN hopped=$(id -un) env=prd tenant=acme agent=c-900 args=export $DOC -a do_spl_desk_doctree" "$(cat "$T_TMP/ca/run.log" 2>/dev/null)"
has "... and the rules file holds the export" "rule from the desk" "$(cat "$T_TMP/ca/rules.md" 2>/dev/null)"
mkdir -p "$T_TMP/cb/me/desk/acme/box-x/spool/c-900" "$T_TMP/cb/desk/desk/acme/box-x/spool/c-900"
cr_run cb
eq "desk seated under the caller's own root: the export passes" 0 "$(cat "$T_TMP/cb/rc")"
check "... with no hop" test ! -s "$T_TMP/cb/as.log"
has "... run here, not hopped" "RUN hopped= env=prd" "$(cat "$T_TMP/cb/run.log" 2>/dev/null)"

CTL="$T_TMP/ctl/spawn-agents"; mkdir -p "$CTL"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$T_FEAT/assets" "$CTL/" 2>/dev/null
sed -i 's/\${CHANNEL_RULES:+\${CHANNEL_RULES} }//' "$CTL/scripts/spawn-core.inc.sh"
c="$(seed "$CTL/scripts" c-910 "$T_TMP/ops.md" "$T_TMP/ctl-p")"
has "control renders a seed" "Your spool agent id is c-910" "$c"
hasnt "control (no CHANNEL_RULES slot): the line is missing -> FAIL" "CHANNEL RULES" "$c"
t_done
