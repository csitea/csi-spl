#!/usr/bin/env bash
# The five launchers, rendered with SPAWN_DRY_RUN=1: spool root, spool
# protocol in the seed prompt, id guards, worktree plan, and parity (the five
# kinds say the same thing once their own declarations are normalised).
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
export SPAWN_DRY_RUN=1 SPOOL_BIN=/opt/x/spool MISTRAL_BIN=/opt/x/vibe
# spec 184: the model cnf is a fixture, empty unless a case says otherwise,
# so a model set in the checkout's cnf never changes these launch lines.
printf 'env:\n  box:\n    agent_model:\n      default: { claude: "" }\n      by_kind: {}\n' > "$T_TMP/model-empty.yaml"
export SPOOL_AGENT_MODEL_CNF="$T_TMP/model-empty.yaml"
WD="$T_TMP/plain"; mkdir -p "$WD"
echo brief > "$T_TMP/brief.md"

# mistral has no legacy prefix (specs/110 3.1): its id is m-077.
for k in claude grok agy qwen mistral; do
  p="$(printf '%s' "$k" | sed 's/claude/CLE/;s/grok/GRK/;s/agy/AGY/;s/qwen/QWN/')"
  id="$p-77"; [ "$k" = mistral ] && id=m-077
  mkdir -p "$T_TMP/plan-$k"
  out="$(SPAWN_PLAN_DIR="$T_TMP/plan-$k" bash "$T_SCRIPTS/spawn-$k.sh" "$id" "$WD" "$T_TMP/brief.md" "do the thing" 2>&1)"; rc=$?
  eq "$k: dry run exits 0" 0 "$rc"
  has "$k: spool dir planned under SPOOL_ROOT" "PLAN spooldir   ${SPOOL_ROOT}/${id}/{inbox,outbox,archive}" "$out"
  check "$k: dry run created nothing" test ! -e "$SPOOL_ROOT/$id"
  has "$k: non-git WORKDIR runs in place" "PLAN worktree   none: ${WD}" "$out"
  prompt="$(cat "$T_TMP/plan-$k/prompt.txt")"
  has "$k: prompt names the spool id" "Your spool agent id is ${id}" "$prompt"
  has "$k: prompt teaches spool recv" "SPOOL_ROOT=${SPOOL_ROOT} /opt/x/spool recv --as ${id}" "$prompt"
  has "$k: prompt teaches spool-send.sh" "spool-send.sh --from ${id} --to <PEER-ID>" "$prompt"
  has "$k: prompt says local mode is unsigned" "UNSIGNED" "$prompt"
  has "$k: prompt names the orchestrator" "today c-001 here" "$prompt"
  has "$k: reports go to the lease holder (specs/058 N1)" "--to orchestrator" "$prompt"
  # CLE-77943 (2026-10-02): owner text went to the standby dispatcher that last posted in the topic.
  has "$k: owner text goes to the dispatch lease holder" "csi-spl-orc && sudo -u ${SPOOL_BOX_USER} env SPOOL_ROOT=${SPOOL_ROOT} LEASE_CMD=show ./run -a do_spl_dispatch_lease" "$prompt"
  has "$k: ... never to the last dispatcher in the topic" "never to a fixed dispatcher id and never to the dispatcher that last posted in that topic" "$prompt"
  # CLE-77896: three lanes once greeted one new member; no lane posts social messages.
  has "$k: prompt forbids greetings and social posts" "Never post greetings, welcomes or social messages; only post what your brief asks for." "$prompt"
  # CLE-77938 (owner 2026-10-02): one agent does one small task, then exits.
  has "$k: prompt limits the lane to one small task" "You do ONE small task. If someone sends you a different task, refuse it and tell c-001 so it spawns a new lane. When your task is verified done: send your result, then stay idle and answer send-backs. Run /exit-clean" "$prompt"
  # SPL-3937 (owner, t1 ca9124fa): one topic; a drifting discussion goes to the orchestrator.
  has "$k: prompt says one topic, drift goes to the orchestrator" "ONE topic: if your discussion drifts into another subject, ask c-001 for a new discussion or agent" "$prompt"
  has "$k: ... pointing to the runbook section" "runbook-orchestrator.md section 5.2" "$prompt"
  # c-440 (2026-10-06): a 'pkill -f <action>' matched this prompt on 15 agents' argv.
  has "$k: prompt says stop by stop action or pid, never pkill -f" "Stop a run with its stop action (e.g. './run -a do_stop_pre_push') or its own pid, never 'pkill -f'" "$prompt"
  hasnt "$k: no markdown-inbox root" "/var/tmp/claude/msgs" "$prompt"
  hasnt "$k: no inbox-send.sh" "inbox-send" "$prompt"
  hasnt "$k: no git closing steps outside a repo" "INTEGRATION / CLOSING STEPS" "$prompt"
  launch="$(cat "$T_TMP/plan-$k/launch.cmd")"
  has "$k: launch exports SPOOL_ROOT" "SPOOL_ROOT='${SPOOL_ROOT}'" "$launch"
  has "$k: launch exports SPOOL_AGENT_ID" "SPOOL_AGENT_ID='${id}'" "$launch"
  # SPL-8622: the su - hop drops SPOOL_BOX_USER and SPOOL_TMUX_SOCKET; the seat gets them under seat names.
  has "$k: launch carries the box user across the su hop" "SPOOL_SEAT_BOX_USER='${SPOOL_BOX_USER}'" "$launch"
  has "$k: launch carries the box tmux socket across the su hop" "SPOOL_SEAT_TMUX_SOCKET='${SPOOL_TMUX_SOCKET}'" "$launch"
  has "$k: the CLI starts through spool-harness --as (spec 012 T013), mirrored (specs/036)" "spool-harness.sh' --as '${id}' --mirror $([ "$k" = qwen ] && printf "%s " "--umask '077'")-- '" "$launch"
  [ "$k" = grok ] && printf '%s\n' "$out" > "$T_TMP/grok.out"
  # Normalise the kind-specific parts for the parity check below (the
  # rename line follows the truth rule, which every kind shares; a kind's
  # own one-sentence HARNESS NOTE, spawn_seed_note, SPL-2176).
  printf '%s' "$prompt" | sed -E "s/As your VERY FIRST action, .*\. Then read your full task brief/Then read your full task brief/; s/HARNESS NOTE \([a-z]+\): [^.]*\. //; s/${id}([^0-9]|$)/ID\1/g" > "$T_TMP/norm-$k"
  [ "$k" = grok ] && has "grok: the plain-dir seed carries its brevity note" "HARNESS NOTE (grok): answer and report in few words" "$prompt"
done
# GUARD: inside the test sandbox a spawn WITHOUT SPAWN_DRY_RUN=1 is refused
# before any side effect (no spool dir, no plan, no launch).
GR="$T_TMP/guard"; mkdir -p "$GR"
( unset SPAWN_DRY_RUN; CLAUDE_BIN=/bin/false timeout 20 bash "$T_SCRIPTS/spawn-claude.sh" CLE-99 "$WD" "$T_TMP/brief.md" guard >"$GR/out" 2>&1 ); grc=$?
check "guard: a non-dry-run spawn in the test sandbox is refused (rc 3)" [ "$grc" -eq 3 ]
check "guard: ... and it created no spool dir" [ ! -e "$SPOOL_ROOT/CLE-99" ]
check "guard: ... and says why" grep -q 'SPAWN_TEST_SANDBOX=1 without SPAWN_DRY_RUN=1' "$GR/out"

check "parity: claude and grok prompts match after normalisation" cmp -s "$T_TMP/norm-claude" "$T_TMP/norm-grok"
check "parity: claude and agy prompts match after normalisation" cmp -s "$T_TMP/norm-claude" "$T_TMP/norm-agy"
check "parity: claude and qwen prompts match after normalisation" cmp -s "$T_TMP/norm-claude" "$T_TMP/norm-qwen"
check "parity: claude and mistral prompts match after normalisation" cmp -s "$T_TMP/norm-claude" "$T_TMP/norm-mistral"

has "agy: prompt goes after --prompt-interactive" '--prompt-interactive "' "$(cat "$T_TMP/plan-agy/launch.cmd")"
has "qwen: prompt goes after --prompt-interactive" '--prompt-interactive "' "$(cat "$T_TMP/plan-qwen/launch.cmd")"
has "qwen: --yolo approves tool calls" "--yolo" "$(cat "$T_TMP/plan-qwen/launch.cmd")"
has "qwen: owner-only files, the harness sets umask 077 (SPL-1999)" "--mirror --umask '077' -- " "$(cat "$T_TMP/plan-qwen/launch.cmd")"
hasnt "qwen: CONTROL: claude keeps the harness umask" "--umask" "$(cat "$T_TMP/plan-claude/launch.cmd")"
has "qwen: retitles through riname --agent (in the seed file)" "riname.sh --agent QWN-77" "$(cat "$T_TMP/plan-qwen/prompt.txt")"
has "claude: session named after the id" "--name 'CLE-77'" "$(cat "$T_TMP/plan-claude/launch.cmd")"
has "grok: retitles through riname --agent (in the seed file)" "riname.sh --agent GRK-77 \"do the thing\"" "$(cat "$T_TMP/plan-grok/prompt.txt")"
has "grok: claude permission flag, which this grok build accepts" "--dangerously-skip-permissions" "$(cat "$T_TMP/plan-grok/launch.cmd")"
has "grok: permission mode does not depend on config.toml" "--permission-mode bypassPermissions" "$(cat "$T_TMP/plan-grok/launch.cmd")"
has "grok: resume stub repeats the permission flags" "--permission-mode bypassPermissions --resume" "$(cat "$T_TMP/grok.out")"

# ---- specs/110 T005 (7e): the mistral adapter --------------------------------
ml="$(cat "$T_TMP/plan-mistral/launch.cmd")"
has "mistral: the launch line (spec 3.3)" "exec env -u MISTRAL_API_KEY VIBE_ENABLE_TELEMETRY=false VIBE_ENABLE_UPDATE_CHECKS=false VIBE_ENABLE_AUTO_UPDATE=false VIBE_EXPERIMENTS__ENABLE=false VIBE_TOOLS__BASH__DEFAULT_TIMEOUT=840 SPT_NOENV=1 bash '" "$ml"
has "mistral: ... vibe --auto-approve --max-price <cnf>, the seed pointer positional" "--mirror -- '/opt/x/vibe' --auto-approve --max-price ${CNF_MAX:=$(sed -n '/^ *mistral_vibe:/,/^ *max_price:/s/^ *max_price: *//p' "$T_FEAT/../../../../../csi-spl-cnf/csi-spl/all.env.yaml")} \"Read and follow your seed: $T_TMP/plan-mistral/prompt.txt\"" "$ml"
check "mistral: the cnf holds a max_price" test -n "$CNF_MAX"
has "mistral: the pane env is named after the kind (no legacy prefix)" "export MISTRAL_TMUX_PANE='' MISTRAL_TMUX_SOCK=''" "$ml"
hasnt "mistral: ... never a '_TMUX_PANE' with an empty prefix" "export _TMUX_PANE" "$ml"
has "mistral: retitles through riname --agent (in the seed file)" "riname.sh --agent m-077" "$(cat "$T_TMP/plan-mistral/prompt.txt")"
# Measured (T005): vibe loads a trusted dir's AGENTS.md, never CLAUDE.md.
has "mistral: the first action reads CLAUDE.md (vibe does not load it)" "then read the workdir's CLAUDE.md, if it has one, and csi-spl-doc/doc/help/how-to-post.md" "$(cat "$T_TMP/plan-mistral/prompt.txt")"
hasnt "mistral control: the claude seed does not carry it" "vibe loads only AGENTS.md" "$(cat "$T_TMP/plan-claude/prompt.txt")"
mo="$(env -u SPAWN_PLAN_DIR bash "$T_SCRIPTS/spawn-mistral.sh" m-077 "$WD" "$T_TMP/brief.md" "do the thing" 2>&1)"
has "mistral: the plan names no prefix" "kind=mistral prefix=<none> bin=" "$mo"
has "mistral: the resume stub unsets the key and keeps the cap" "env -u MISTRAL_API_KEY VIBE_ENABLE_TELEMETRY=false VIBE_ENABLE_UPDATE_CHECKS=false VIBE_ENABLE_AUTO_UPDATE=false VIBE_EXPERIMENTS__ENABLE=false VIBE_TOOLS__BASH__DEFAULT_TIMEOUT=840 SPT_NOENV=1 vibe --auto-approve --max-price ${CNF_MAX} --resume <SESSION_ID>" "$mo"
# Env override (spec 2.4): an exported key never reaches the plan, the line unsets it.
# vibe 2.26.0's bash timeout kill leaves a `sudo -u <box user>` command alive
# on vibe's pipes and waits for them with no bound (m-617@sat 2026-10-09, n=2;
# specs/110 vibe-bash-timeout-sudo.md): the launch raises the timeout, so a
# push and its pre-push finish first, and keeps it under the S4 cap for bash.
has "mistral: vibe's bash timeout is raised to 840 s" "VIBE_TOOLS__BASH__DEFAULT_TIMEOUT=840 " "$ml"
s4cap="$(mkdir -p "$T_TMP/wdctx" && env -u WD_TOOL_MAX WD_CTX="$T_TMP/wdctx" bash -c '. "$1" - - -; wd_tool_cap bash' _ "$T_FEAT/../watchdog/situations/lib.inc.sh")"
check "mistral: ... below the watchdog's S4 cap for bash (${s4cap:-none} s)" test "${s4cap:-0}" -gt 840
hasnt "mistral control: the claude launch line leaves vibe's timeout alone" "VIBE_TOOLS__BASH__DEFAULT_TIMEOUT" "$(cat "$T_TMP/plan-claude/launch.cmd")"
mo="$(MISTRAL_API_KEY=planted-fake-key-77 SPAWN_PLAN_DIR="$T_TMP/plan-mistral" bash "$T_SCRIPTS/spawn-mistral.sh" m-077 "$WD" "$T_TMP/brief.md" x 2>&1)"
hasnt "mistral: an exported MISTRAL_API_KEY is in no plan output" "planted-fake-key-77" "$mo$(cat "$T_TMP/plan-mistral/launch.cmd")"
has "mistral: ... and the launch still unsets it" "env -u MISTRAL_API_KEY " "$(cat "$T_TMP/plan-mistral/launch.cmd")"
eq "mistral: SPOOL_MISTRAL_MAX_PRICE overrides the cnf" 1 "$(SPOOL_MISTRAL_MAX_PRICE=0.25 bash "$T_SCRIPTS/spawn-mistral.sh" m-077 "$WD" 2>&1 | grep -c -- '--auto-approve --max-price 0.25 ')"
# trust-workdir: the vibe store follows the agent user's HOME (sat's home is
# /mnt/data/home/<user>, never a literal /home/<user>); vibe reads `trusted`.
AH="$T_TMP/mnt/data/home/agent"; mkdir -p "$AH/.vibe" "$WD/.vibe-trust"
printf 'trusted = []\nuntrusted = ["%s"]\n' "$WD/.vibe-trust" >"$AH/.vibe/trusted_folders.toml"
HOME="$AH" bash "$T_SCRIPTS/trust-workdir.sh" "$WD/.vibe-trust" "$(id -un)" mistral >/dev/null 2>&1
eq "mistral trust: the dir is trusted in <HOME>/.vibe, and leaves untrusted" "['$WD/.vibe-trust'] []" "$(python3 -c 'import sys,tomllib; d=tomllib.load(open(sys.argv[1],"rb")); print(d["trusted"], d["untrusted"])' "$AH/.vibe/trusted_folders.toml")"
HOME="$AH" bash "$T_SCRIPTS/trust-workdir.sh" "$WD/.vibe-trust" "$(id -un)" mistral >/dev/null 2>&1
eq "mistral trust: a second run adds nothing" 1 "$(grep -c vibe-trust "$AH/.vibe/trusted_folders.toml")"
rm -rf "$AH/.vibe"; HOME="$AH" bash "$T_SCRIPTS/trust-workdir.sh" "$WD/.vibe-trust" "$(id -un)" mistral >/dev/null 2>&1
check "mistral trust control: no ~/.vibe (vibe never ran) creates nothing" test ! -e "$AH/.vibe"
# CONTROLS: a title of another kind, and a cap that is not a dollar amount.
mo="$(bash "$T_SCRIPTS/spawn-mistral.sh" q-004 "$WD" 2>&1)"; rc=$?
eq "mistral control: title q-004 refused by the mistral adapter" 1 "$rc"
has "mistral control: ... by letter" "does not carry the mistral letter m-" "$mo"
bash "$T_SCRIPTS/spawn-mistral.sh" MST-77 "$WD" >/dev/null 2>&1; eq "mistral control: no legacy MST- id" 1 "$?"
bash "$T_SCRIPTS/spawn-qwen.sh" m-077 "$WD" >/dev/null 2>&1;  eq "mistral control: qwen refuses an m- id" 1 "$?"
mo="$(SPOOL_MISTRAL_MAX_PRICE=lots bash "$T_SCRIPTS/spawn-mistral.sh" m-077 "$WD" 2>&1)"; rc=$?
eq "mistral control: a cap that is not a dollar amount refused" 1 "$rc"
has "mistral control: ... and named" "no cost cap" "$mo"

# ---- the prompt survives shell-live bytes -----------------------------------
out="$(bash "$T_SCRIPTS/spawn-grok.sh" GRK-78 "$WD" "$T_TMP/brief.md" 'x $(touch '"$T_TMP"'/pwned) `id` "q"' 2>&1)"
check "a hostile slug is not executed at render time" test ! -e "$T_TMP/pwned"

# ---- id guards ---------------------------------------------------------------
bash "$T_SCRIPTS/spawn-claude.sh" GRK-77 "$WD" >/dev/null 2>&1; eq "claude refuses a GRK id" 1 "$?"
bash "$T_SCRIPTS/spawn-claude.sh" BOX-1 "$WD" >/dev/null 2>&1;  eq "BOX- id refused" 1 "$?"
bash "$T_SCRIPTS/spawn-claude.sh" "" "$WD" >/dev/null 2>&1;     eq "empty id refused" 1 "$?"
bash "$T_SCRIPTS/spawn-claude.sh" CLE-7 >/dev/null 2>&1;        eq "missing WORKDIR refused" 1 "$?"

# ---- a git repo with an origin: own worktree + closing steps -----------------
git init -q --bare "$T_TMP/origin.git"
git init -q "$T_TMP/repo" && git -C "$T_TMP/repo" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -q --allow-empty -m init
git -C "$T_TMP/repo" branch -M master
git -C "$T_TMP/repo" remote add origin "$T_TMP/origin.git"
git -C "$T_TMP/repo" push -q origin master 2>/dev/null
mkdir -p "$T_TMP/plan-git"
out="$(SPAWN_PLAN_DIR="$T_TMP/plan-git" SPAWN_GIT_IDENTITY='FirstName LastName <dev@example.com>' bash "$T_SCRIPTS/spawn-claude.sh" CLE-79 "$T_TMP/repo" "$T_TMP/brief.md" "fix it" 2>&1)"
has "git: worktree planned beside the repo" "PLAN worktree   add ${T_TMP}/repo-wt/CLE-79 -b CLE-79-fix-it origin/master" "$out"
check "git: dry run added no worktree" test ! -e "$T_TMP/repo-wt"
prompt="$(cat "$T_TMP/plan-git/prompt.txt")"
has "git: closing steps present" "INTEGRATION / CLOSING STEPS" "$prompt"
# CLE-77965: a backticked word in the double-quoted seed ran as a command and
# dropped out of every seed ("PUT THE PATHSPEC ON THE , THEN COMMIT").
has "git: seed keeps the quoted word 'add'" "PUT THE PATHSPEC ON THE 'add', THEN COMMIT" "$prompt"
hasnt "git: dry run runs no seed word as a command" "command not found" "$out"
has "git: scope control present" "SCOPE + COLLISION CONTROL" "$prompt"
# CLE-77920 (specs/058 N2): the scope check reads the FLEET-WIDE lane map,
# and the spawn writes this agent's row (dry run: planned, nothing sent).
has "git: scope check reads the fleet lane map" "lane-map.sh' - every live agent on EVERY machine" "$prompt"
has "git: scope check can test paths" "--check <path,...> --agent CLE-79" "$prompt"
has "git: the spawn plans its lane row" "PLAN lane       lane-map.sh put --agent CLE-79 --repo repo --branch CLE-79-fix-it --scope 'fix it'" "$out"
hasnt "git: a claude seat plans no ACL beyond the default rX" "PLAN acl" "$out"
# an m- seat writes its own worktree (rwX): vibe's write_file, not a shell, writes its files
out="$(SPOOL_AGENT_USER=nobody bash "$T_SCRIPTS/spawn-mistral.sh" m-079 "$T_TMP/repo" "$T_TMP/brief.md" "fix it" 2>&1)"
has "git: mistral plans rwX on its new worktree for the agent user" "PLAN acl        setfacl -R -m u:nobody:rwX (+ default) ${T_TMP}/repo-wt/m-079" "$out"
mkdir -p "$T_TMP/repo-wt/m-080"
out="$(SPOOL_AGENT_USER=nobody bash "$T_SCRIPTS/spawn-mistral.sh" m-080 "$T_TMP/repo" "$T_TMP/brief.md" "fix it" 2>&1)"
has "git: ... and on a reused one (made before the rwX)" "PLAN acl        setfacl -R -m u:nobody:rwX (+ default) ${T_TMP}/repo-wt/m-080" "$out"
rmdir "$T_TMP/repo-wt/m-080"
printf '# Brief: fleet lane map\nbody\n' > "$T_TMP/brief-h.md"
out="$(bash "$T_SCRIPTS/spawn-claude.sh" CLE-81 "$T_TMP/repo" "$T_TMP/brief-h.md" "fix it" 2>&1)"
has "git: the lane scope is the brief's first heading" "--scope 'fleet lane map'" "$out"
out="$(SPAWN_LANE_SCOPE='lane map' SPAWN_LANE_FILES=a/b,c SPAWN_LANE_TOPIC=t-1 bash "$T_SCRIPTS/spawn-claude.sh" CLE-80 "$T_TMP/repo" "$T_TMP/brief.md" "fix it" 2>&1)"
has "git: SPAWN_LANE_* fill the row" "--scope 'lane map' --files 'a/b,c' --topic 't-1'" "$out"
# spec 153 C6, C6b, C7: the row's topic is the brief's first HUB topic
# (topic:<uuid>, /t/<uuid>, or an 8-hex short id, passed unchanged), never a
# bare uuid such as a spool task alias's; its issue is SPAWN_ISSUE, else the
# brief's Issue: line. Master put --topic '' and no --issue on all three.
U1=1a2b3c4d-1111-4222-8333-444455556666 U2=5e7b15c9-2995-427d-8b05-659762fbb9d8 UA=84f409b7-0000-4000-8000-000000000001
printf '# C6\nSource: prd topic, `topic:%s`.\n' "$U1" > "$T_TMP/brief-c6.md"
out="$(SPAWN_ISSUE=SPL-42 bash "$T_SCRIPTS/spawn-claude.sh" CLE-82 "$T_TMP/repo" "$T_TMP/brief-c6.md" "fix it" 2>&1)"
has "C6: SPAWN_ISSUE and the brief's topic:<uuid> fill the row" "--topic '${U1}' --issue 'SPL-42'" "$out"
printf '# C6b\nOn task dispatch-5e7b15c9 (spool uuid %s).\nThe hub topic: /t/%s\nIssue: SPL-77\n' "$UA" "$U2" > "$T_TMP/brief-c6b.md"
out="$(bash "$T_SCRIPTS/spawn-claude.sh" CLE-83 "$T_TMP/repo" "$T_TMP/brief-c6b.md" "fix it" 2>&1)"
has "C6b: the /t/<uuid> topic fills the row, the Issue: line its key" "--topic '${U2}' --issue 'SPL-77'" "$out"
hasnt "C6b: ... never the alias's bare uuid planted first" "--topic '${UA}'" "$out"
printf '# C7\nIn the owner topic 5e7b15c9, row B2.\n' > "$T_TMP/brief-c7.md"
out="$(bash "$T_SCRIPTS/spawn-claude.sh" CLE-84 "$T_TMP/repo" "$T_TMP/brief-c7.md" "fix it" 2>&1)"
has "C7: an 8-hex short id is passed unchanged (the hub resolves it)" "--topic '5e7b15c9' --issue ''" "$out"
# spec 153 v1.2 C36: a seat brief's line-start `Task: dispatch-<topic8>` is
# the last source (the hub resolves it in its workspace). v1.3 C38: so is a
# lane's report task in prose (`--task dispatch-<topic8>`); only a
# dispatch-orc-<topic8> relay task sets nothing. Master: '' for C38.
printf '# C36\nTask: dispatch-55fd7531\nEpic: SPL-1\n' > "$T_TMP/brief-c36.md"
out="$(bash "$T_SCRIPTS/spawn-claude.sh" CLE-85 "$T_TMP/repo" "$T_TMP/brief-c36.md" "fix it" 2>&1)"
has "C36: the Task: dispatch-<topic8> line fills the row's topic" "--topic '55fd7531' --issue ''" "$out"
printf '# C38\nReport on `--task dispatch-1be0e370`, kind result.\n' > "$T_TMP/brief-c38.md"
out="$(bash "$T_SCRIPTS/spawn-claude.sh" CLE-86 "$T_TMP/repo" "$T_TMP/brief-c38.md" "fix it" 2>&1)"
has "C38: the report task dispatch-<topic8> fills the row's topic" "--topic '1be0e370' --issue ''" "$out"
printf '# C36b\nRelayed on Task: dispatch-orc-55fd7531\nsee dispatch-55fd7531x and xdispatch-55fd7531\n' > "$T_TMP/brief-c36b.md"
out="$(bash "$T_SCRIPTS/spawn-claude.sh" CLE-87 "$T_TMP/repo" "$T_TMP/brief-c36b.md" "fix it" 2>&1)"
has "C36b: a dispatch-orc- task or a longer word sets no topic" "--topic '' --issue ''" "$out"
# v1.3 C39: a rotation's seed names no topic; the lane's own task brief
# (<spool root>/<ID>/lifetime/brief.md) still fills the row. Master: ''.
mkdir -p "$SPOOL_ROOT/CLE-88/lifetime"
printf '# the task\nOwner words (HUM-10, t1 topic %s).\n' "$U1" > "$SPOOL_ROOT/CLE-88/lifetime/brief.md"
printf '# Brief: you are CLE-88 again (hourly rotation)\n1. Your task brief, unchanged: %s\n' "$SPOOL_ROOT/CLE-88/lifetime/brief.md" > "$T_TMP/brief-c39.md"
out="$(bash "$T_SCRIPTS/spawn-claude.sh" CLE-88 "$T_TMP/repo" "$T_TMP/brief-c39.md" "fix it" 2>&1)"
has "C39: a rotation seed keeps the task brief's topic" "--topic '${U1}'" "$out"
rm -rf "${SPOOL_ROOT:?}/CLE-88"
# 3.11 C52 (SPL-4457, owner t1 0acd4eaa msg 69522885): a reviewer's brief
# names its report task only as a full spool task uuid (`on task `<uuid>``,
# `--task <uuid>`); that task is the lane's discussion, the last source.
# A bare uuid with no "task" before it still sets nothing (C6b). Master: ''.
printf '# C52
One message to the holder on task `%s`, cc c-108@box-b.
Issue: SPL-4444
' "$UA" > "$T_TMP/brief-c47.md"
out="$(bash "$T_SCRIPTS/spawn-claude.sh" CLE-89 "$T_TMP/repo" "$T_TMP/brief-c47.md" "fix it" 2>&1)"
has "C52: the report task's full uuid fills the row's topic" "--topic '${UA}' --issue 'SPL-4444'" "$out"
printf '# C52b
Report with spool-send.sh --task %s --kind result.
' "$UA" > "$T_TMP/brief-c47b.md"
out="$(bash "$T_SCRIPTS/spawn-claude.sh" CLE-90 "$T_TMP/repo" "$T_TMP/brief-c47b.md" "fix it" 2>&1)"
has "C52b: ... also as --task <uuid>" "--topic '${UA}'" "$out"
printf '# C52c
Spool uuid %s, no task named.
' "$UA" > "$T_TMP/brief-c47c.md"
out="$(bash "$T_SCRIPTS/spawn-claude.sh" CLE-91 "$T_TMP/repo" "$T_TMP/brief-c47c.md" "fix it" 2>&1)"
has "C52c: a bare uuid still sets no topic" "--topic '' --issue ''" "$out"
# C52d (R7 c-287 W1, spec 153 3.12): a version-5 uuid is a relay task's hash of
# its name (spool-fleet-relay.sh, uuid5 "spool-task:<name>"), not a discussion:
# _spawn_lane_topic reads none, and the put sends it last, for the hub to turn
# the hash of dispatch-<topic8> into its topic and store nothing for any other
# (hub TestLanePutRelayHashResolves C56b).
printf '# C52d
One message to the holder on task `e15a3002-096a-5c73-80a2-58ba8d235e86`.
' > "$T_TMP/brief-c47d.md"
out="$(bash "$T_SCRIPTS/spawn-claude.sh" CLE-92 "$T_TMP/repo" "$T_TMP/brief-c47d.md" "fix it" 2>&1)"
has "C52d: a version-5 task uuid goes to the hub as the last source" "--topic 'e15a3002-096a-5c73-80a2-58ba8d235e86' --issue ''" "$out"
out="$(. "$T_SCRIPTS/spawn-core.inc.sh" 2>/dev/null; printf 'topic=[%s]' "$(_spawn_lane_topic "$T_TMP/brief-c47d.md")")"
has "C52d: _spawn_lane_topic itself still reads no version-5 uuid" "topic=[]" "$out"
printf '# C52e\nReport on `dispatch-1be0e370` and on task `e15a3002-096a-5c73-80a2-58ba8d235e86`.\n' > "$T_TMP/brief-c47e.md"
out="$(bash "$T_SCRIPTS/spawn-claude.sh" CLE-92 "$T_TMP/repo" "$T_TMP/brief-c47e.md" "fix it" 2>&1)"
has "C52e: a named dispatch-<topic8> beats the hash" "--topic '1be0e370' --issue ''" "$out"
has "git: leak gate quotes the identity" "dev@example.com dev@example.com" "$prompt"
has "git: red-run owners are told via spool-send" "tell them with spool-send.sh" "$prompt"
# spec 065 L11: the seed says every commit carries its release note (the gate refuses one without it).
has "git: seed asks for the release note" "Every commit message ends with its release note (csi-spl-doc/doc/help/release-notes.md); the gate refuses one without it." "$prompt"
# spec 065 L8: the report carries sha + note link per released commit.
has "git: report asks for sha + note link" "Report sha + note link per released commit ('SHA=<sha> ENV=<env> ./run -a do_release_note_link')" "$prompt"
# SPL-1253: the deploy-gate footer rides every git-repo brief.
has "git: deploy-gate footer names the pre-push command" "./run -a do_check_pre_push" "$prompt"
has "git: deploy-gate footer requires Postgres, not memory" "must run on POSTGRES" "$prompt"
# SPL-3482: the override only on the owner's go (fleet rule 46), no emergency bypass.
has "git: deploy-gate footer gives the override to the owner's go only" "SPL_PREPUSH_OVERRIDE only on the owner's go for that one push" "$prompt"
has "git: deploy-gate footer forbids a working-around of a refused prd mutation" "do_spl_desk_up" "$prompt"
# CLE-77829: the gate's lint parts, the scanner reds. Spec 206 R03 (SPL-7832):
# review-ready once before the review, never the gate again after a rebase.
has "git: deploy-gate footer runs review-ready once" "./run -a do_spl_review_ready'" "$prompt"
hasnt "git: deploy-gate footer no longer re-runs the gate after the rebase" "AGAIN after the mandatory rebase" "$prompt"
has "git: deploy-gate footer names the lint parts" "do_check_pre_push_lint" "$prompt"
has "git: deploy-gate footer names the tool installer" "do_install_lint_tools" "$prompt"
has "git: deploy-gate footer checks the scanner workflows on the sha" "gh run list --commit <sha>': 61..67 and 85" "$prompt"
has "git: deploy-gate footer: a scanner red on the landed sha is the lander's" "the lander checks 'gh run list --commit <sha>': 61..67 and 85: a scanner red there is its red" "$prompt"
# ... and NOT on a non-git session (checked at the top loop).
hasnt "claude: no deploy-gate footer outside a repo" "DEPLOY-GATE (SPL-1250" "$(cat "$T_TMP/plan-claude/prompt.txt")"

# ---- 102 T001: the flags come from ONE helper, the updater is off ------------
# spec 9.1, 9.2 (060 FR-061). Each harness's launch carries exactly the
# helper's flags and DISABLE_AUTOUPDATER=1 in the env that crosses the user hop.
. "$T_FEAT/lib/spool-env.inc.sh"
for k in claude grok agy qwen mistral; do
  flags="$(spool_claude_perm_flags "$k")"
  check "T001 $k: the helper has flags for the harness" test -n "$flags"
  has "T001 $k: the launch carries the helper's flags" " ${flags}" "$(cat "$T_TMP/plan-$k/launch.cmd")"
  has "T001 $k: the launch env carries DISABLE_AUTOUPDATER=1" "DISABLE_AUTOUPDATER='1'" "$(cat "$T_TMP/plan-$k/launch.cmd")"
done
spool_claude_perm_flags nosuch >/dev/null 2>&1; eq "T001: an unknown harness gets no flags (rc 2)" 2 "$?"
# The harness exports it as the agent user even when the hop dropped the env.
out="$(env -u DISABLE_AUTOUPDATER bash "$T_SCRIPTS/spool-harness.sh" --as CLE-77 env 2>/dev/null)"
has "T001: spool-harness hands DISABLE_AUTOUPDATER=1 to the CLI" "DISABLE_AUTOUPDATER=1" "$out"
orc="$(cd "$T_FEAT/../.." && pwd)"
eq "T001: one definition of spool_claude_perm_flags under orc/" 1 "$(grep -rn 'spool_claude_perm_flags''()' "$orc" | wc -l)"
# A launcher that writes a permission flag itself bypasses the helper. The
# grep reads code lines only (comments may name a flag).
t001_literal() {  # DIR -> the launcher lines with a literal permission flag
  grep -nE -- '--dangerously-skip-permissions|--permission-mode|--yolo' "$1"/spawn-*.sh "$1"/restore-*.sh 2>/dev/null \
    | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#'
}
eq "T001: no spawn/restore script writes its own permission flag" "" "$(t001_literal "$T_SCRIPTS")"
# CONTROL: a fixture copy of a launcher with a literal flag is caught.
FX="$T_TMP/t001-fixture"; mkdir -p "$FX"; cp "$T_SCRIPTS"/spawn-*.sh "$T_SCRIPTS"/restore-*.sh "$FX/"
sed -i 's/^SPAWN_KIND=qwen$/SPAWN_KIND=qwen\nSPAWN_PERM_FLAGS=--yolo/' "$FX/spawn-qwen.sh"
eq "T001 control: a launcher with a literal flag is caught (1 line)" 1 "$(t001_literal "$FX" | wc -l)"
has "T001 control: ... and named" "spawn-qwen.sh" "$(t001_literal "$FX")"
fleet="$T_FEAT/../spool-install/assets/claude/settings/00-fleet.json"
eq "T001: 00-fleet.json env block turns the updater off" 1 "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["env"]["DISABLE_AUTOUPDATER"])' "$fleet")"

# ---- spec 184 row L2: the launch passes the model --------------------------
# With the empty cnf (every case above) no line carries a model, the plan
# says cli-default; a cnf model goes into the launch AND the resume stub, once.
n_of() { grep -oF -- "$1" <<<"$2" | wc -l; }
for k in claude grok agy qwen mistral; do
  hasnt "L2 $k: the empty cnf adds no --model to the launch" "--model" "$(cat "$T_TMP/plan-$k/launch.cmd")"
  hasnt "L2 $k: ... nor VIBE_ACTIVE_MODEL" "VIBE_ACTIVE_MODEL" "$(cat "$T_TMP/plan-$k/launch.cmd")"
done
out="$(bash "$T_SCRIPTS/spawn-claude.sh" CLE-77 "$WD" "$T_TMP/brief.md" x 2>&1)"
has "L2: the empty cnf plans model=cli-default" "model=cli-default" "$out"
has "L2: ... and records cli-default in lifetime/model.txt" "PLAN model      cli-default -> ${SPOOL_ROOT}/CLE-77/lifetime/model.txt" "$out"
hasnt "L2: ... and the resume stub carries no --model" "--model" "$(grep '^PLAN restore' <<<"$out")"
cat > "$T_TMP/model-set.yaml" <<'YML'
env:
  box:
    agent_model:
      default: { claude: sonnet, grok: grok-4.7, mistral: mistral-large, qwen: qwen-x, agy: "", codex: "" }
      by_kind:
        tests: { grok: grok-4.6 }
YML
mkdir -p "$T_TMP/plan-m"
out="$(SPOOL_AGENT_MODEL_CNF="$T_TMP/model-set.yaml" SPAWN_PLAN_DIR="$T_TMP/plan-m" bash "$T_SCRIPTS/spawn-claude.sh" CLE-77 "$WD" "$T_TMP/brief.md" x 2>&1)"
launch="$(cat "$T_TMP/plan-m/launch.cmd")"
eq "L2 claude: default.claude sonnet -> the launch carries --model 'sonnet' once" 1 "$(n_of "--model 'sonnet'" "$launch")"
has "L2 claude: ... after the permission flags, before the seed pointer" "--dangerously-skip-permissions --model 'sonnet' \"Read and follow your seed" "$launch"
eq "L2 claude: the resume stub carries --model 'sonnet' once" 1 "$(n_of "--model 'sonnet'" "$(grep '^PLAN restore' <<<"$out")")"
has "L2 claude: ... before the resume flag" "--dangerously-skip-permissions --model 'sonnet' --resume <SESSION_ID>" "$out"
has "L2 claude: the plan names the model" "model=sonnet" "$out"
has "L2 claude: ... and lifetime/model.txt records it" "PLAN model      sonnet -> ${SPOOL_ROOT}/CLE-77/lifetime/model.txt" "$out"
out="$(SPOOL_AGENT_MODEL_CNF="$T_TMP/model-set.yaml" SPAWN_TASK_KIND=tests SPAWN_PLAN_DIR="$T_TMP/plan-m" bash "$T_SCRIPTS/spawn-grok.sh" GRK-77 "$WD" "$T_TMP/brief.md" x 2>&1)"
eq "L2 grok: the by_kind cell of SPAWN_TASK_KIND wins, once in the launch" 1 "$(n_of "--model 'grok-4.6'" "$(cat "$T_TMP/plan-m/launch.cmd")")"
has "L2 grok: ... and in the resume stub" "--permission-mode bypassPermissions --model 'grok-4.6' --resume" "$out"
out="$(SPOOL_AGENT_MODEL_CNF="$T_TMP/model-set.yaml" SPAWN_PLAN_DIR="$T_TMP/plan-m" bash "$T_SCRIPTS/spawn-mistral.sh" m-077 "$WD" "$T_TMP/brief.md" x 2>&1)"
launch="$(cat "$T_TMP/plan-m/launch.cmd")"
has "L2 mistral: VIBE_ACTIVE_MODEL joins the exec prefix of the launch" "SPT_NOENV=1 VIBE_ACTIVE_MODEL='mistral-large' bash '" "$launch"
hasnt "L2 mistral: ... never as a flag" "--model" "$launch"
eq "L2 mistral: the resume stub carries it once, before vibe" 1 "$(n_of "VIBE_ACTIVE_MODEL='mistral-large' vibe --auto-approve" "$(grep '^PLAN restore' <<<"$out")")"
out="$(SPOOL_AGENT_MODEL_CNF="$T_TMP/model-set.yaml" SPAWN_PLAN_DIR="$T_TMP/plan-m" bash "$T_SCRIPTS/spawn-qwen.sh" QWN-77 "$WD" "$T_TMP/brief.md" x 2>&1)"
hasnt "L2 qwen: no model words yet (7.1.3), nothing passed" "--model" "$(cat "$T_TMP/plan-m/launch.cmd")"
has "L2 qwen: ... one WARN names it" "WARN: QWN-77: qwen has no model words yet" "$out"
has "L2 qwen: ... and the record says cli-default" "model=cli-default" "$out"
printf 'env:\n  box:\n    agent_model:\n      default: { claude: "a b" }\n' > "$T_TMP/model-bad.yaml"
cp "$T_TMP/plan-claude/launch.cmd" "$T_TMP/launch-empty.cmd"
out="$(SPOOL_AGENT_MODEL_CNF="$T_TMP/model-bad.yaml" SPAWN_PLAN_DIR="$T_TMP/plan-m" bash "$T_SCRIPTS/spawn-claude.sh" CLE-77 "$WD" "$T_TMP/brief.md" "do the thing" 2>&1)"; rc=$?
eq "L2 control: a refused model (a space) still starts the seat" 0 "$rc"
has "L2 control: ... with one WARN" "WARN: CLE-77: no model for claude" "$out"
eq "L2 control: ... on the launch line of the empty cnf, byte for byte (the plan dir aside)" "$(cat "$T_TMP/launch-empty.cmd")" "$(sed "s#$T_TMP/plan-m/#$T_TMP/plan-claude/#" "$T_TMP/plan-m/launch.cmd")"

# c-636 (restart drill 4): a spawn records its brief at <id>/lifetime/brief.md,
# the file restore-mistral.sh reads, else a restored seat gets no task back.
out="$(SPAWN_PLAN_DIR="$T_TMP/plan-claude" bash "$T_SCRIPTS/spawn-claude.sh" CLE-78 "$WD" "$T_TMP/brief.md" 2>&1)"
has "brief: the plan records the brief under lifetime/" "PLAN brief      $T_TMP/brief.md -> ${SPOOL_ROOT}/CLE-78/lifetime/brief.md" "$out"
out="$(SPAWN_PLAN_DIR="$T_TMP/plan-claude" bash "$T_SCRIPTS/spawn-claude.sh" CLE-79 "$WD" 2>&1)"
hasnt "brief: a plain session records none" "PLAN brief" "$out"
# shellcheck source=../scripts/spawn-core.inc.sh
( . "$T_SCRIPTS/spawn-core.inc.sh"; spawn_record_brief "$T_TMP/rb/m-078" "$T_TMP/brief.md"; spawn_record_brief "$T_TMP/rb/m-079" "" )
eq "brief: lifetime/brief.md is a copy of the brief" "brief" "$(cat "$T_TMP/rb/m-078/lifetime/brief.md" 2>/dev/null)"
eq "brief: ... readable by the agent user and the box user (0664)" 664 "$(stat -c %a "$T_TMP/rb/m-078/lifetime/brief.md" 2>/dev/null)"
check "brief: no brief, no lifetime dir" test ! -e "$T_TMP/rb/m-079"
# c-539@sat (2026-10-09): a watchdog respawn passes its restart seed as the
# brief; copied in, it nested in every later seed. A respawn keeps the brief.
echo seed > "$T_TMP/seed.md"
( . "$T_SCRIPTS/spawn-core.inc.sh"; SPAWN_REUSE_ID=1 spawn_record_brief "$T_TMP/rb/m-078" "$T_TMP/seed.md" )
eq "brief: a respawn (SPAWN_REUSE_ID=1) keeps the recorded brief, not its seed" "brief" "$(cat "$T_TMP/rb/m-078/lifetime/brief.md" 2>/dev/null)"
( . "$T_SCRIPTS/spawn-core.inc.sh"; SPAWN_REUSE_ID=1 spawn_record_brief "$T_TMP/rb/m-080" "$T_TMP/brief.md" )
eq "brief: control: a respawn with no brief recorded yet records one" "brief" "$(cat "$T_TMP/rb/m-080/lifetime/brief.md" 2>/dev/null)"
( . "$T_SCRIPTS/spawn-core.inc.sh"; spawn_record_brief "$T_TMP/rb/m-078" "$T_TMP/seed.md" )
eq "brief: control: a fresh spawn of the id overwrites it" "seed" "$(cat "$T_TMP/rb/m-078/lifetime/brief.md" 2>/dev/null)"
# The reader: restore-mistral's lookup finds it.
check "brief: restore-mistral.sh reads lifetime/brief.md" grep -q 'lt/brief.md' "$T_SCRIPTS/restore-mistral.sh"

t_done
