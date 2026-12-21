#!/usr/bin/env bash
# The truth rule is the FIRST sentence of every agent's seed (SPL-2097; owner
# HUM-10, t1 04d9c246 msg 3e1eb819: "a special mention at the very beginning
# of the instruction to the agents ... Verify their statements empirically").
# Its master is a Qto doc; spool_truth_rule reads the box's cache of it, else
# the git file assets/seed-truth-rule.txt (SPL-8819, case 6). The
# five seed builders, each rendered for real:
#   1. spawn-core       every vendor's lane seed (SPAWN_DRY_RUN, SPAWN_PLAN_DIR)
#   2. spawn-chain-core chain and task prompts (CHAIN_PRINT=1)
#   3. lane rotation    spl_lane_rotate_prompt_head, and spawn-core with it as head
#   4. role rotation    spl_rotate_prompt_head
#   5. restore          _rs_fresh_kick, a role seat's NEW session (SPL-7809);
#                       _rs_kick resumes a session that already has its seed
#   6. the cache (SPL-8819): a good one is the text of every builder; the same
#      text renders every seed byte-equal; no, empty, stale or wrong cache =
#      the git text, silently, with one log line for a file that was refused.
#      RED CONTROLS: a broken cache read, no validity check, no stale check
# Control: the same builders with the rule's uses removed (the source before
# SPL-2097) -> no output starts with the rule.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
export SPAWN_DRY_RUN=1 SPOOL_BIN=/opt/x/spool MISTRAL_BIN=/opt/x/vibe SPOOL_MISTRAL_MAX_PRICE=1
export SPAWN_GIT_IDENTITY='FirstName LastName <dev@example.com>'
RULE_FILE="$T_FEAT/assets/seed-truth-rule.txt"
RULE="$(cat "$RULE_FILE")"
T_RUN="$(cd "$T_FEAT/../../run" && pwd)"
copies() { grep -oF -- "$RULE" <<<"$1" | wc -l; }

check "the rule's one home exists" test -s "$RULE_FILE"
check "the rule opens with TRUTH FIRST" [ "${RULE#TRUTH FIRST (owner order): }" != "$RULE" ]
# 500: +200 for the errors sentence (SPL-7809; owner csitea 11a45283, msgs
# e0ae155e "DO NOT LIE !!! and report all of the errors as soon as they are
# asked" and 40c4c546 "add this to the DevOps prompt for each agent")
check "the rule is at most 500 bytes (got $(printf '%s' "$RULE" | wc -c))" [ "$(printf '%s' "$RULE" | wc -c)" -le 500 ]
has "the rule bans lying" "Never lie or soften." "$RULE"
has "the rule asks for every error at once" "Report every error you made, at once and unasked" "$RULE"
has "the rule asks for the review result" "state its review result (PASS, FAIL or none)" "$RULE"
eq "the rule is one line" 1 "$(wc -l <"$RULE_FILE")"

echo brief >"$T_TMP/brief.md"
git init -q --bare "$T_TMP/origin.git"
git init -q "$T_TMP/repo" && git -C "$T_TMP/repo" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -q --allow-empty -m init
git -C "$T_TMP/repo" branch -M master
git -C "$T_TMP/repo" remote add origin "$T_TMP/origin.git"
git -C "$T_TMP/repo" push -q origin master 2>/dev/null

# The control tree: this feature and the rotation files, every
# spool_truth_rule use removed, as before SPL-2097. spl-rotate-lib reaches
# lib/bash/funcs three dirs up from run/: the control keeps that depth.
CTL="$T_TMP/x/ctl"; mkdir -p "$CTL/features/spawn-agents" "$CTL/run" "$T_TMP/lib/bash"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$T_FEAT/assets" "$CTL/features/spawn-agents/"
cp "$T_RUN"/spl-lane-rotate.func.sh "$T_RUN"/spl-rotate-lib.func.sh "$T_RUN"/spl-dispatch-lease.func.sh "$CTL/run/"
ln -s "$(cd "$T_RUN/../../../lib/bash/funcs" && pwd)" "$T_TMP/lib/bash/funcs"
sed -i 's/\$(spool_truth_rule) //; s/"\$(spool_truth_rule)" //; s/%s\\n\\nROTATION/ROTATION/; /PROMPT="\${rule}"/d' \
  "$CTL"/features/spawn-agents/scripts/spawn-core.inc.sh "$CTL"/features/spawn-agents/scripts/spawn-chain-core.inc.sh \
  "$CTL"/features/spawn-agents/scripts/restore-core.inc.sh "$CTL"/run/*.func.sh
check "control: the old source renders no rule" sh -c "! grep -n 'spool_truth_rule) \|PROMPT=\"\${rule}\"' '$CTL'/features/spawn-agents/scripts/*.sh '$CTL'/run/*.sh"

# --- 1. spawn-core: every vendor --------------------------------------------
seed() {  # FEAT_DIR KIND ID WORKDIR PLAN -> the rendered seed
  mkdir -p "$5"
  SPAWN_PLAN_DIR="$5" bash "$1/scripts/spawn-$2.sh" "$3" "$4" "$T_TMP/brief.md" "truth" >"$5/out" 2>&1
  cat "$5/prompt.txt" 2>/dev/null
}
for k in claude grok agy qwen mistral; do
  id='c-079'; [ "$k" = grok ] && id='g-079'; [ "$k" = agy ] && id='a-079'
  [ "$k" = qwen ] && id='q-079'; [ "$k" = mistral ] && id='m-079'
  s="$(seed "$T_FEAT" "$k" "$id" "$T_TMP/repo" "$T_TMP/plan-$k")"
  check "1. $k: the seed starts with the truth rule, then the rename line" [ "${s#"$RULE As your VERY FIRST action"}" != "$s" ]
  eq "1. $k: ... once" 1 "$(copies "$s")"
  c="$(seed "$CTL/features/spawn-agents" "$k" "$id" "$T_TMP/repo" "$T_TMP/ctl-$k")"
  has "1. $k: control renders a seed" "Your spool agent id is ${id}" "$c"
  check "1. $k: control (old source): the seed does not start with the rule -> FAIL" [ "${c#"$RULE"}" = "$c" ]
done

# --- 2. spawn-chain-core: chain and task, claude and grok -------------------
chain() {  # FEAT_DIR SCRIPT ARGS... -> the printed command
  CHAIN_PRINT=1 CLAUDE_BIN=claude GROK_BIN=grok SPOOL_ORCHESTRATOR_ID=c-001 bash "$1/scripts/spawn-$2.sh" "${@:3}" 2>&1
}
for v in claude-chain grok-chain claude-task grok-task; do
  case "$v" in *chain) a=(- "$T_TMP/repo" /b/one.md) ;; claude-task) a=(c-007 "$T_TMP/repo" /b/t.md) ;; *) a=(g-008 "$T_TMP/repo" /b/t.md) ;; esac
  out="$(chain "$T_FEAT" "$v" "${a[@]}")"
  has "2. $v: the prompt starts with the truth rule" "\"$RULE " "$out"
  out="$(chain "$CTL/features/spawn-agents" "$v" "${a[@]}")"
  hasnt "2. $v: control (old source): no rule -> FAIL" "\"$RULE " "$out"
done

# --- 3 + 4. the rotation heads ----------------------------------------------
heads() {  # RUN_DIR -> the lane head, a ===== line, the role head
  ( export SPOOL_ROOT="$T_TMP/spool" PROJ_PATH=/opt/x ROTATE_RID=20261016T000000Z-x SPOOL_BOX_USER=box
    # shellcheck disable=SC1091
    source "$1/spl-lane-rotate.func.sh" >/dev/null 2>&1 || exit 1
    spl_lane_rotate_prompt_head c-951 /x/seed.md; printf '\n=====\n'
    spl_rotate_prompt_head c-001 ack-cmd /x/role.seed.md )
}
h="$(heads "$T_RUN")"
eq "3. lane rotation: the head's first line is the truth rule" "$RULE" "$(printf '%s\n' "$h" | sed -n 1p)"
eq "3. ... the ROTATION line follows" ROTATION "$(printf '%s\n' "$h" | sed -n 3p | cut -c1-8)"
eq "4. role rotation: the head's first line is the truth rule" "$RULE" "$(printf '%s\n' "$h" | sed -n '/^=====$/{n;p;q}')"
h="$(heads "$CTL/run")"
has "3+4. control renders both heads" "you are the new c-001 session" "$h"
hasnt "3+4. control (old source): no rule -> FAIL" "$RULE" "$h"

# spawn-core with the lane rotation's head: the rule leads, exactly once
( export SPOOL_ROOT="$T_TMP/spool" PROJ_PATH=/opt/x ROTATE_RID=r
  source "$T_RUN/spl-lane-rotate.func.sh" >/dev/null 2>&1; spl_lane_rotate_prompt_head c-952 /x/seed.md ) >"$T_TMP/head.md"
mkdir -p "$T_TMP/plan-rot"
SPAWN_PROMPT_HEAD_FILE="$T_TMP/head.md" SPAWN_PLAN_DIR="$T_TMP/plan-rot" \
  bash "$T_SCRIPTS/spawn-claude.sh" c-952 "$T_TMP/repo" "$T_TMP/brief.md" rotate >/dev/null 2>&1
s="$(cat "$T_TMP/plan-rot/prompt.txt" 2>/dev/null)"
eq "3. rotation seed: the rule is its first line" "$RULE" "$(printf '%s\n' "$s" | sed -n 1p)"
eq "3. rotation seed: ... once, not a second copy from the lane seed" 1 "$(copies "$s")"
has "3. rotation seed: the ACK-COMMAND follows" "ACK-COMMAND: " "$s"
has "3. rotation seed: the lane seed follows" "As your VERY FIRST action" "$s"

# --- 5. restore: a fresh role seat starts a NEW session ---------------------
kicks() {  # FEAT_DIR -> the fresh kick, =====, the resume kick
  ( export SPOOL_ROOT="$T_TMP/spool"; . "$1/scripts/restore-core.inc.sh" >/dev/null 2>&1 || exit 1
    _rs_fresh_kick c-001 /x ""; printf '\n=====\n'
    _rs_kick c-953 "$T_TMP/repo" master "" )
}
k="$(kicks "$T_FEAT")"; f="${k%%$'\n'=====*}"
eq "5. fresh kick: the rule leads it" "$RULE" "${f:0:${#RULE}}"
eq "5. fresh kick: ... once" 1 "$(copies "$f")"
has "5. fresh kick: the FRESH START text follows" "$RULE FRESH START: " "$f"
hasnt "5. resume kick: no second copy (the resumed session has its seed)" "$RULE" "${k#*=====}"
k="$(kicks "$CTL/features/spawn-agents")"
has "5. control renders the fresh kick" "FRESH START: " "$k"
hasnt "5. control (old source): no rule -> FAIL" "$RULE" "$k"

# --- 6. the box's cache of the Qto doc --------------------------------------
CACHE="$SPOOL_ROOT/dispatch/prompt-cache/seed-truth-rule.txt"; CLOG="$SPOOL_ROOT/dispatch/prompt-cache.log"
mkdir -p "${CACHE%/*}"
NEW='TRUTH FIRST (owner order): the text of the Qto doc.'
# rule [LIB]: what spool_truth_rule prints, stdout and stderr together
rule() { bash -c '. "$1" && spool_truth_rule' _ "${1:-$T_FEAT/lib/spool-env.inc.sh}" 2>&1; }
put() { rm -rf "$CACHE"; printf "$@" >"$CACHE"; }
# every builder's text, one file each, in DIR
render_all() {  # DIR
  local d="$1" k id v a
  mkdir -p "$d"
  for k in claude:c grok:g agy:a qwen:q mistral:m; do
    id="${k#*:}-079"; k="${k%:*}"
    seed "$T_FEAT" "$k" "$id" "$T_TMP/repo" "$T_TMP/plan-all" >"$d/lane-$k"
  done
  for v in claude-chain grok-chain claude-task grok-task; do
    case "$v" in *chain) a=(- "$T_TMP/repo" /b/one.md) ;; claude-task) a=(c-007 "$T_TMP/repo" /b/t.md) ;; *) a=(g-008 "$T_TMP/repo" /b/t.md) ;; esac
    chain "$T_FEAT" "$v" "${a[@]}" >"$d/$v"
  done
  heads "$T_RUN" >"$d/rotation-heads"
  kicks "$T_FEAT" >"$d/restore-kicks"
}
rm -f "$CACHE"; render_all "$T_TMP/all-git"
put '%s\n' "$RULE"; render_all "$T_TMP/all-cache"
put '%s\n' "$NEW"; render_all "$T_TMP/all-new"
eq "6. eleven builders rendered" 11 "$(find "$T_TMP/all-git" -type f -size +100c | wc -l)"
for f in "$T_TMP"/all-git/*; do
  b="${f##*/}"
  check "6. $b: byte-equal with the cache and with the git file" cmp "$f" "$T_TMP/all-cache/$b"
  has "6. $b: a new cached text is in it" "$NEW" "$(cat "$T_TMP/all-new/$b")"
  hasnt "6. $b: ... and the git text is not" "$RULE" "$(cat "$T_TMP/all-new/$b")"
done
eq "6. a good cache: its text" "$NEW" "$(rule)"
check "6. a good cache logs nothing" [ ! -e "$CLOG" ]
rm -f "$CACHE"
eq "6. no cache: the git text, silently" "$RULE" "$(rule)"
check "6. no cache logs nothing" [ ! -e "$CLOG" ]

# refused DESC REASON [LIB]: the git text, nothing else printed, one log line
# for two reads
refused() {
  rm -f "$CLOG"
  eq "6. $1: the git text, silently" "$RULE" "$(rule)"; rule >/dev/null
  eq "6. $1: one log line for two reads" 1 "$(wc -l <"$CLOG" 2>/dev/null)"
  has "6. $1: ... saying why" "$2" "$(cat "$CLOG" 2>/dev/null)"
}
put '';                                   refused "an empty cache" "not a valid text"
put '   \n';                              refused "a blank cache" "not a valid text"
put '%s' "$NEW";                          refused "a half-written cache (no newline)" "not a valid text"
put '%s\n%s\n' "$NEW" "$NEW";             refused "a two-line cache" "not a valid text"
put 'TRUTH FIRST %0600d\n' 0;             refused "a far too long cache" "not a valid text"
put 'Hello.\n';                           refused "another text" "not a valid text"
put 'TRUTH FIRST $(id) `id`\n';           refused "a text with shell characters" "not a valid text"
put 'TRUTH FIRST a\0b\n';                 refused "a text with a NUL byte" "not a valid text"
put '%s\n' "$NEW"; chmod 000 "$CACHE";    refused "an unreadable cache" "not readable by"
put '%s\n' "$NEW"; mv "$CACHE" "$T_TMP/elsewhere"; ln -s "$T_TMP/elsewhere" "$CACHE"
refused "a symlink" "not a regular file"
rm -f "$CACHE"; mkdir "$CACHE";           refused "a directory" "not a regular file"
LIMIT="$(sed -n 's/^SPOOL_SEED_CACHE_STALE_S=//p' "$T_FEAT/lib/spool-env.inc.sh")"
put '%s\n' "$NEW"; touch -d "@$(($(date +%s) - LIMIT - 60))" "$CACHE"
refused "a stale cache" "stale (limit ${LIMIT}s)"
touch -d "@$(($(date +%s) - LIMIT + 60))" "$CACHE"
eq "6. a cache just inside the limit: its text" "$NEW" "$(rule)"
touch -d "@$(($(date +%s) + 3600))" "$CACHE"; refused "a cache from the future" "stale"
rm -f "$CLOG"; put 'bad\n'; chmod a-w "$SPOOL_ROOT/dispatch"
eq "6. a log that cannot be written: still the git text, silently" "$RULE" "$(rule)"
chmod u+w "$SPOOL_ROOT/dispatch"
eq "6. the stale limit is set in one place" 1 "$(grep -rhE '^[[:space:]]*(export )?SPOOL_SEED_CACHE_STALE_S=' "$T_FEAT/lib" "$T_SCRIPTS" "$T_RUN" | wc -l)"

# red controls: each a copy of the tree with one piece broken
BROKEN="$T_TMP/broken"; mkdir -p "$BROKEN"; cp -r "$T_FEAT/lib" "$T_FEAT/assets" "$BROKEN/"
broken() {  # SED -> the rule by a lib with SED applied
  sed "$1" "$T_FEAT/lib/spool-env.inc.sh" >"$BROKEN/lib/spool-env.inc.sh"
  cmp -s "$T_FEAT/lib/spool-env.inc.sh" "$BROKEN/lib/spool-env.inc.sh" && { echo "the sed changed nothing"; return; }
  rule "$BROKEN/lib/spool-env.inc.sh"
}
put '%s\n' "$NEW"
eq "6. control (a broken cache read): the cached text is lost -> FAIL" "$RULE" "$(broken 's/else IFS= read -r _sc_t .*/else _sc_why=x/')"
put 'Hello.\n'
eq "6. control (no validity check): a wrong text gets through -> FAIL" "Hello." "$(broken 's/elif ! spool_truth_rule_ok .*/elif false; then :/')"
put '%s\n' "$NEW"; touch -d "@$(($(date +%s) - LIMIT - 60))" "$CACHE"
eq "6. control (no stale check): a stale text gets through -> FAIL" "$NEW" "$(broken 's/^SPOOL_SEED_CACHE_STALE_S=.*/SPOOL_SEED_CACHE_STALE_S=999999999/')"
rm -rf "$CACHE"

t_done
