#!/usr/bin/env bash
# spawn-core.inc.sh — the ONE agent launcher behind spawn-claude.sh,
# spawn-grok.sh, spawn-agy.sh, spawn-qwen.sh and spawn-mistral.sh.
#
# Forked from the box engine's launcher core and adapted to the spool specs
# (csi-spl-doc specs 002 / 004, contracts/trust-modes.md,
# doc/md/SPEC-spool-identity-routing.md):
#
#   - the message root is $SPOOL_ROOT (default /var/spool-hub): the agent's
#     dirs are $SPOOL_ROOT/<ID>/{inbox,outbox,archive} and it is on the roster
#     because that dir exists (trust-modes §4). The registry of spawns
#     (id, kind, pane, rundir, spawned-utc, requester) is $SPOOL_ROOT/registry.tsv.
#     The requester is last, so a reader of columns 1-5 is unchanged. "-" is a
#     shell with no agent id. spawn-window.sh gates who may spawn; a direct
#     launcher call gates here before any directory is created.
#   - TITLE is a spool agent id (c-004, or the legacy CLE-07: specs/061),
#     never a BOX- prefix, and its letter / prefix must name the adapter's kind.
#   - the seed prompt teaches the SPOOL protocol instead of the markdown inbox:
#     `spool recv --as <ID>` to read, `spool-send.sh` (spool send + tmux poke)
#     to write, v:1 objects, unsigned in local mode.
#   - no key and no pin at spawn: local mode is unsigned (trust-modes §2); hub
#     mode keys are per BOX, minted once, never per agent.
#
# Kept unchanged from the reference because it is box-level, not spec-level:
# the tmux visibility rule (windows go DETACHED into the box user's
# attached session; spawn-window.sh), the per-agent git worktree off
# origin/<trunk>, the scope / integration / leak-gate seed blocks, run-as-agent
# and the `exec bash` fall-through that keeps a finished window visible.
#
# AN ADAPTER SETS, then calls `spawn_main "$@"`:
#   SPAWN_ADAPTER        "${BASH_SOURCE[0]}" of the adapter
#   SPAWN_KIND           claude | grok | agy | qwen | mistral
#   SPAWN_ID_PREFIX      CLE | GRK | AGY | QWN, or "" for a kind with no legacy
#                        prefix (mistral, specs/110 3.1): the pane env name is
#                        then the kind's (MISTRAL_TMUX_PANE) and the title is
#                        checked by SPAWN_ID_LETTER alone
#   SPAWN_ID_LETTER      the id letter (m); read only when SPAWN_ID_PREFIX is ""
#   SPAWN_BIN_VAR        CLAUDE_BIN | GROK_BIN | AGY_BIN | QWEN_BIN | MISTRAL_BIN (resolved by spool-env)
#   SPAWN_NAME_FLAG      the flag that names the session, or ""
#   SPAWN_PROMPT_FLAG    the flag before the seed pointer, or "" (positional)
#   SPAWN_RESUME_FLAG    SPAWN_RESUME_ID   how the CLI resumes one session
#   SPAWN_CONTINUE_FLAG  how it resumes the most recent one in a directory
#   spawn_rename_how     function: the instruction that makes the agent
#                        retitle itself (may use $TITLE and $_SP_DIR)
# and MAY set (unset = nothing added, so the other launch lines stay byte-identical):
#   SPAWN_EXEC_PREFIX    words before the CLI: in the launch, before spool-harness
#                        (so the harness still sees the CLI as its command), and
#                        in the resume stub (mistral: env -u MISTRAL_API_KEY ...)
#   SPAWN_EXTRA_FLAGS    flags after the permission flags (mistral: --max-price N)
#   SPAWN_EXTRA_FLAGS_VAR the env a caller gives a seat's own extra flags in
#                        (claude: SPAWN_CLAUDE_EXTRA_FLAGS, e.g. --mcp-config
#                        <file>, SPL-7686); they become SPAWN_EXTRA_FLAGS, are
#                        recorded in lifetime/launch/extra-flags, and a respawn
#                        (SPAWN_REUSE_ID=1: a rotation) given none reads them back
#   SPAWN_UMASK          the CLI's umask (spool-harness --umask, and the restore
#                        stub), or unset for the harness's 0002 (qwen: 077)
#   spawn_teardown_how   function: closing step (8) of the seed, in place of
#                        the default "keep the worktree" (mistral: names why: vibe runs its hooks in it)
#   spawn_scope_how      function FETCH_CMD: the SCOPE block of a git lane, in place of the
#                        shared one; keeps its header and rules (a)-(d) (grok: tighter)
#   spawn_seed_note      function: the kind's own block, rendered after SCOPE as
#                        "HARNESS NOTE (<kind>): <text>", one sentence (grok: brevity)
#   SPAWN_AGENT_ACL      the agent user's ACL on its own worktree, default rX
#                        (its writes route through `sudo -u <box user>`); mistral
#                        sets rwX: vibe's write_file / search_replace are its only
#                        quoting-safe write path (spawn-mistral.sh)
#   SPAWN_MODEL_IN       where the model words of spool_model_args go (spec 184
#                        7.1.3): unset = after the permission and extra flags
#                        (claude, grok); exec-prefix = appended to
#                        SPAWN_EXEC_PREFIX (mistral: VIBE_ACTIVE_MODEL='<m>')
#
# DRY RUN: SPAWN_DRY_RUN=1 performs NO side effect and prints the plan: one
# `PLAN <step> …` line per side effect, then the seed prompt between
# PROMPT-BEGIN / PROMPT-END. With SPAWN_PLAN_DIR set it also writes the exact
# launch command (launch.cmd) and prompt (prompt.txt) there. The seed is never
# in argv: the CLI gets "Read and follow your seed: <file>" (_spawn_seed_file).
#
# Usage (through an adapter): spawn-<kind>.sh <TITLE> <WORKDIR> [BRIEF_FILE] [SLUG]
#   BRIEF_FILE  task brief the seed prompt points at; omit for a plain session
#   SLUG        short work description; the branch is "<TITLE>-<slug>"
#
# ISOLATION: when WORKDIR is inside a git repo with an `origin`, the session
# gets its OWN worktree at "<repo>-wt/<TITLE>" on a branch off origin/<trunk>;
# the shared checkout is touched only by fetch, a clean fast-forward and
# `worktree add`. Otherwise the session runs in WORKDIR itself (no git
# closing steps in the prompt).

_sp_live() { [ "${SPAWN_DRY_RUN:-0}" != 1 ]; }
# The seed's closing line, every kind: a lane closes itself only on the
# reviewer's ACCEPTED, so a send-back still finds it running (owner HUM-10 msg
# 3b4d2cb9, "implement it in the loop"). Closing on its own done, every m- lane
# of 2026-10-10 was closed by an orchestrator (c-001 msg 0df92cb9), and c-878 /
# a-884 retired before the verdict, which then bounced (c-002 msg f711ec97).
# No self-poll while waiting: a scheduled inbox poll repeats one call and one
# result, so the watchdog S5 rule restarts the lane (m-353 2026-10-19, SPL-2608).
SPAWN_EXIT_RULE="When your task is verified done: send your result, then stay idle and answer send-backs. Run /exit-clean (the exit-clean skill) ONLY on a spool message on your task whose body starts with ACCEPTED (dispatch holder or spawner), never on your own done. While waiting, never schedule your own poll (vendor loop, /loop, cron, sleep): the spool poke wakes you. A review seat may also /exit-clean once its PASS sha landed, or once its verdict is sent if its brief says ACCEPTED IN ADVANCE."
_sp_plan() { _sp_live || printf 'PLAN %-10s %s\n' "$1" "$2"; }

# SPAWN_START_FILE (set by spawn-window.sh, SPL-8103): the launcher writes one
# line there, "launched" just before it execs the CLI, or "refused: <why>" from
# _sp_fail. The pane outlives a refusal (the shell below), so its exit code
# never reaches spawn-window; this line does, and the start fails there
# instead of reading as placed. Unset (a hand-run launcher): nothing written.
_sp_start_mark() {
  [ -n "${SPAWN_START_FILE:-}" ] && _sp_live || return 0
  { mkdir -p "${SPAWN_START_FILE%/*}" && printf '%s\n' "${1//$'\n'/ }" >"$SPAWN_START_FILE"; } 2>/dev/null || true
}

# The worktree and the branch THIS start made (_SP_MADE_*, set by
# _spawn_worktree right after its `git worktree add`), removed when the start
# is refused (SPL-9316): each retry of a refused ask left one more of both.
# Never those of a respawn or a fixed id (SPAWN_KEEP_START=1), never a branch
# that moved, never a tree with any file git did not check out, ignored ones
# too; no --force, and the branch goes only while it is at the commit it was
# made on. _SP_UNDO says what was removed, or what was kept and why.
_spawn_undo_worktree() {
  local wt="${_SP_MADE_WT:-}" b="${_SP_MADE_BRANCH:-}" sha="${_SP_MADE_SHA:-}" why="" st
  _SP_UNDO=""
  [ -n "$b" ] && _sp_live || return 0
  _SP_MADE_BRANCH=""
  if [ "${SPAWN_REUSE_ID:-0}" = 1 ] || [ "${SPAWN_KEEP_START:-0}" = 1 ]; then why="a reused or fixed id"
  elif [ "$(git -C "$REPO" rev-parse -q --verify "refs/heads/$b" 2>/dev/null)" != "$sha" ]; then why="the branch moved"
  elif [ -n "$wt" ]; then
    if [ "$(git -C "$wt" symbolic-ref -q HEAD 2>/dev/null)" != "refs/heads/$b" ]; then why="it is on another branch"
    elif ! st="$(git -C "$wt" status --porcelain --ignored --untracked-files=all 2>/dev/null)"; then why="git cannot read it"
    elif [ -n "$st" ]; then why="it holds files of its own"
    elif ! { cd "$REPO" && git worktree remove "$wt"; } >/dev/null 2>&1; then why="git would not remove it"
    fi
  fi
  if [ -n "$why" ]; then _SP_UNDO="KEPT ${wt:+worktree ${wt}, }branch ${b}: ${why}"; return 0; fi
  _SP_UNDO="${wt:+worktree ${wt} and }branch ${b} removed"
  if git -C "$REPO" update-ref -d "refs/heads/$b" "$sha" 2>/dev/null; then
    git -C "$REPO" config --remove-section "branch.$b" 2>/dev/null || true
  else
    _SP_UNDO="${wt:+worktree ${wt} removed; }KEPT branch ${b}: git would not remove it"
  fi
}

# A live window stays open on its error so a human can read it; a dry run
# fails like any other command.
_sp_fail() {
  echo "ERROR: $*" >&2
  _spawn_undo_worktree
  [ -z "$_SP_UNDO" ] || echo "INFO: refused start: ${_SP_UNDO}" >&2
  _sp_start_mark "refused: $*${_SP_UNDO:+; ${_SP_UNDO}}"
  if _sp_live; then exec env HISTSIZE=-1 HISTFILESIZE=-1 BASHOPTS=histappend bash --norc; fi
  exit 1
}

# The agent user's ACL on its worktree DIR: SPAWN_AGENT_ACL (default rX, the
# r-x it has on the shared repo). Non-fatal, a no-op when the agent is the box
# user; a set SPAWN_AGENT_ACL is a plan line (an unset one keeps the plan as it was).
_sp_agent_acl() {
  local acl="${SPAWN_AGENT_ACL:-rX}"
  [ -z "${SPAWN_AGENT_ACL:-}" ] || _sp_plan acl "setfacl -R -m u:${SPOOL_AGENT_USER}:${acl} (+ default) $1"
  _sp_live || return 0
  [ "$SPOOL_AGENT_USER" != "$SPOOL_BOX_USER" ] && command -v setfacl >/dev/null 2>&1 || return 0
  setfacl -R -m "u:${SPOOL_AGENT_USER}:${acl}" -m "d:u:${SPOOL_AGENT_USER}:${acl}" "$1" 2>/dev/null
}

# The checkout WORKDIR belongs to; inside a linked worktree, its MAIN checkout
# (the do_spl_dispatch_setup rule): one "<repo>-wt/<TITLE>" per id. A rotation
# restarts a dispatcher from its own worktree, and the toplevel of that made
# "<wt>-wt/<TITLE>": a fresh worktree without the settings setup wrote.
_spawn_main_checkout() {
  local top common
  top="$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)" || return 0
  common="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  case "$common" in */.git) [ -d "${common%/.git}" ] && top="${common%/.git}" ;; esac
  echo "$top"
}

# The hop to the user whose git reads the reused worktree: empty = this user.
# Set by _spawn_reusable, read by _spawn_wt_git.
_SP_WT_AS=()
_spawn_wt_git() { "${_SP_WT_AS[@]}" git -C "$WORKTREE_DIR" "$@"; }

# What DIR is, asked with the hop _SP_WT_AS: rc 0 a git work tree of its own,
# 1 a dir with no .git of its own (a plain dir, also one nested in another
# checkout), 2 this user cannot tell (git's or sudo's own words on stdout).
_spawn_wt_judge() {
  local out
  # stdout alone decides: a warning beside the answer is not a refusal
  [ "$("${_SP_WT_AS[@]}" git -C "$1" rev-parse --is-inside-work-tree --show-prefix 2>/dev/null)" != true ] || return 0
  # shellcheck disable=SC2016 # $1 expands in the inner shell
  [ "$("${_SP_WT_AS[@]}" sh -c 'cd "$1" && ls -A >/dev/null && { [ -e .git ] || [ -L .git ] || echo plain; }' _ "$1" 2>/dev/null)" != plain ] || return 1
  out="$("${_SP_WT_AS[@]}" git -C "$1" rev-parse --is-inside-work-tree --show-prefix 2>&1)"
  printf '%s' "$out" | tr '\t\n' '  '
  return 2
}

# DIR is a worktree to reuse (SPL-2281). A retired id's dir the 24 h sweep
# left behind (only .claude/) spawned with no worktree and no branch: a dir
# with no .git is moved aside, never deleted (it may hold a transcript), and
# the caller makes a fresh worktree in its place.
# SPL-7927: a dir this user's git cannot judge is asked again as the other of
# the box's two users. The box user's git refused the agent user's worktree
# ("dubious ownership") and a live lane's work was moved aside (c-006,
# 2026-12-13). A dir that holds a .git, or that neither user can read, may
# hold unpushed commits or edits: never moved, the spawn fails.
_spawn_reusable() {
  local stale u me rc why="" out
  [ -d "$1" ] || return 1
  me="$(id -un)"; _SP_WT_AS=()
  out="$(_spawn_wt_judge "$1")"; rc=$?
  for u in "$SPOOL_BOX_USER" "$SPOOL_AGENT_USER"; do
    [ "$rc" = 2 ] || break
    [ "$u" != "$me" ] || continue
    why+="as ${me}: ${out}; "; me="$u"
    _SP_WT_AS=(sudo -n -H -u "$u")
    out="$(_spawn_wt_judge "$1")"; rc=$?
  done
  [ "$rc" != 0 ] || return 0
  _SP_WT_AS=()
  [ "$rc" != 2 ] || _sp_fail "${1} holds a .git or is closed to us, and git does not read it as a work tree (${why}as ${me}: ${out}): it may hold unpushed commits or edits, so it is NOT moved aside and the spawn is refused -- fix its owner or its .git, or move it by hand"
  stale="${1}.stale-$(date -u +%Y%m%dT%H%M%SZ)"
  _sp_plan worktree "stale ${1}: not a git work tree, move to ${stale}"
  _sp_live || return 1
  mv "$1" "$stale" || _sp_fail "mv ${1} ${stale} FAILED"
  echo "INFO: ${1} was not a git work tree - moved to ${stale}"
  return 1
}

# The reused worktree (SPL-2281) moves to the NEW lane's branch, BRANCH as
# _spawn_worktree named it, made off origin/<trunk>: its HEAD was the previous
# life's branch, and the lane map row and the seed carried that (c-770,
# c-001 msg e97c945e, 2026-10-17). The old branch and its commits stay. Kept:
# a HEAD already on this lane's branch (BRANCH or BRANCH-<n>), and a tree with
# tracked changes, which are never carried into a new lane (WARN; BRANCH is
# then the branch the tree is really on). Untracked files ride along.
# SPL-2692: a respawn of the SAME lane (SPAWN_REUSE_ID=1: a rotation with
# slug "rotate", a watchdog restart, a takeover) also keeps a branch with
# commits not on origin/<trunk>: a rotation moved c-594 off its brief branch
# and voided its pre-push gate (c-594 note 864cb54a). Counted against trunk,
# not an upstream: a lane pushes HEAD:master, its work is safe only there.
_spawn_reuse_branch() {
  local cur cand n ahead
  cur="$(_spawn_wt_git rev-parse --abbrev-ref HEAD 2>/dev/null)"
  if [ -n "$cur" ] && { [ "$cur" = "$BRANCH" ] || [[ "$cur" =~ ^${BRANCH}-[0-9]+$ ]]; }; then
    BRANCH="$cur"
    _sp_plan worktree "reuse ${WORKTREE_DIR} (branch ${BRANCH})"
    return 0
  fi
  ahead="$(_spawn_wt_git rev-list --count "origin/${DEFBRANCH}..HEAD" 2>/dev/null)"
  if [ "${SPAWN_REUSE_ID:-0}" = 1 ] && [ -n "$cur" ] && [ "$cur" != HEAD ] && [ "${ahead:-0}" -gt 0 ]; then
    BRANCH="$cur"
    _sp_plan worktree "reuse ${WORKTREE_DIR} (branch ${BRANCH}, ${ahead} unpushed commits kept)"
    return 0
  fi
  if [ -n "$(_spawn_wt_git status --porcelain --untracked-files=no 2>/dev/null)" ]; then
    echo "WARN: ${WORKTREE_DIR} has tracked changes on ${cur:-?}: kept on it, not moved to ${BRANCH}" >&2
    BRANCH="${cur:-$TITLE}"
    _sp_plan worktree "reuse ${WORKTREE_DIR} (branch ${BRANCH}, tracked changes kept)"
    return 0
  fi
  cand="$BRANCH"; n=1
  while git -C "$REPO" show-ref --verify --quiet "refs/heads/${cand}"; do
    n=$((n + 1)); cand="${BRANCH}-${n}"
  done
  BRANCH="$cand"
  _sp_plan worktree "reuse ${WORKTREE_DIR} (branch ${cur:-?} -> ${BRANCH} off origin/${DEFBRANCH})"
  _sp_live || return 0
  if _spawn_wt_git switch -q -c "$BRANCH" "origin/${DEFBRANCH}" 2>/dev/null; then
    echo "INFO: ${WORKTREE_DIR} moved from ${cur:-?} to ${BRANCH} off origin/${DEFBRANCH}"
  else
    echo "WARN: ${WORKTREE_DIR} would not switch to ${BRANCH}: kept on ${cur:-?}" >&2
    BRANCH="${cur:-$TITLE}"
  fi
}

# _spawn_sync_main: the fetch and main-ff steps of _spawn_worktree (reads REPO, DEFBRANCH).
_spawn_sync_main() {
  local main_br main_dirty
  # Keep the MAIN source in sync with trunk: fetch always, fast-forward only
  # when it is on trunk and clean. NEVER switch/reset it, never a merge commit.
  # git-fetch-fresh.sh: skipped when origin/<trunk> was fetched < 60 s ago.
  # SPL-2864: it runs in the new pane, and an https origin that wants a login
  # (a non-csi-spl seat's repo) printed "Username for ..." on the pane's tty
  # and held the launcher until the rotation's 120 s start wait failed. So:
  # never a prompt (GIT_TERMINAL_PROMPT=0), bounded (SPAWN_FETCH_TIMEOUT),
  # and a failed fetch is one WARN: the worktree starts from the last fetch.
  if _sp_live; then
    GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never timeout "${SPAWN_FETCH_TIMEOUT:-60}" \
      bash "${_SP_DIR}/git-fetch-fresh.sh" -C "$REPO" --branch "$DEFBRANCH" >/dev/null 2>&1 ||
      echo "WARN: spawn fetch: git fetch origin ${DEFBRANCH} in ${REPO} failed or timed out (exit $?, prompts off); the worktree starts from the last fetched origin/${DEFBRANCH}" >&2
  fi
  _sp_plan fetch "git-fetch-fresh.sh -C ${REPO} --branch ${DEFBRANCH}"
  main_br="$(git -C "$REPO" rev-parse --abbrev-ref HEAD 2>/dev/null)"
  main_dirty="$(git -C "$REPO" status --porcelain 2>/dev/null)"
  if [ "$main_br" = "$DEFBRANCH" ] && [ -z "$main_dirty" ]; then
    if _sp_live; then
      git -C "$REPO" merge --ff-only "origin/${DEFBRANCH}" >/dev/null 2>&1 \
        && echo "INFO: main source ${REPO} fast-forwarded to origin/${DEFBRANCH}" \
        || echo "WARN: main source ${REPO} would not fast-forward - left untouched" >&2
    fi
    _sp_plan main-ff "git -C ${REPO} merge --ff-only origin/${DEFBRANCH}"
  else
    _sp_plan main-ff "none: ${REPO} is on '${main_br:-?}' or has local changes"
  fi
}

# WORKTREE_DIR of TITLE (SPL-8353): <repo>-wt/<TITLE> when it is already
# there (a respawn reuses it: live lanes never move), else under this box's
# cnf root of REPO (env.box.lane_wt_root_by_box, spl_wt_root_cnf in
# lib/bash/funcs/spl-run-paths.func.sh), else <repo>-wt/<TITLE> as before.
_spawn_wt_dir() {
  local root=""
  WORKTREE_DIR="${REPO}-wt/${TITLE}"
  [ -e "$WORKTREE_DIR" ] && return 0
  declare -F spl_wt_root_cnf >/dev/null ||
    . "${_SP_DIR}/../../../../../lib/bash/funcs/spl-run-paths.func.sh" 2>/dev/null || return 0
  root="$(spl_wt_root_cnf "$REPO")"
  [ -n "$root" ] && WORKTREE_DIR="${root}/${TITLE}"
  return 0
}

# RUNDIR REPO BRANCH WORKTREE_DIR DEFBRANCH, creating the worktree when live.
# A WORKDIR in a checkout git REFUSES to read (dubious ownership: SPL-7907)
# fails the spawn with git's own message; only a dir with no .git at or
# above it runs in place (lib/git-refused.inc.sh).
_spawn_worktree() {
  local rv n cand safe_slug why hook_dir
  RUNDIR="$WORKDIR"
  REPO=""; BRANCH=""; WORKTREE_DIR=""; DEFBRANCH="master"

  # shellcheck source=../lib/git-refused.inc.sh
  . "${_SP_DIR}/../lib/git-refused.inc.sh" || _sp_fail "cannot load ${_SP_DIR}/../lib/git-refused.inc.sh"
  why="$(spool_git_refused "$WORKDIR")" || _sp_fail "$why"
  if ! spool_dir_open "$WORKDIR" && spool_agent_dir "$WORKDIR" >/dev/null; then
    _sp_plan worktree "none: ${WORKDIR} is closed to the box user; the session runs in it as ${SPOOL_AGENT_USER}"
    return 0
  fi
  REPO="$(_spawn_main_checkout "$WORKDIR")"
  if [ -z "$REPO" ] || ! git -C "$REPO" remote get-url origin >/dev/null 2>&1; then
    REPO=""
    _sp_plan worktree "none: ${WORKDIR} is not a git checkout with an origin; the session runs in it"
    return 0
  fi
  DEFBRANCH="$(git -C "$REPO" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)"
  DEFBRANCH="${DEFBRANCH#origin/}"
  [ -n "$DEFBRANCH" ] || DEFBRANCH="master"

  _spawn_sync_main

  _spawn_wt_dir
  safe_slug="$(printf '%s' "$SLUG" | tr '[:upper:]' '[:lower:]' | tr ' _/' '---' | tr -cd 'a-z0-9-')"
  safe_slug="$(printf '%s' "$safe_slug" | sed -E 's/-+/-/g; s/^-//; s/-$//')"
  if [ -n "$safe_slug" ]; then BRANCH="${TITLE}-${safe_slug}"; else BRANCH="$TITLE"; fi
  if _spawn_reusable "$WORKTREE_DIR"; then
    _spawn_reuse_branch
    RUNDIR="$WORKTREE_DIR"
    if _sp_live; then
      echo "INFO: reusing existing worktree ${WORKTREE_DIR}"
      # The hook lives in the common git dir: a worktree only the other user's
      # git reads gets it through REPO, which this user's git reads.
      hook_dir="$WORKTREE_DIR"; [ "${#_SP_WT_AS[@]}" = 0 ] || hook_dir="$REPO"
      bash "${_SP_DIR}/install-pre-push-hook.sh" "$hook_dir" >/dev/null 2>&1 || true
    fi
    # A respawn into a worktree made before SPAWN_AGENT_ACL gets it now.
    [ -z "${SPAWN_AGENT_ACL:-}" ] || _sp_agent_acl "$WORKTREE_DIR"
    return 0
  fi

  cand="$BRANCH"; n=1
  while git -C "$REPO" show-ref --verify --quiet "refs/heads/${cand}"; do
    n=$((n + 1)); cand="${BRANCH}-${n}"
  done
  BRANCH="$cand"

  if _sp_live; then
    if ! mkdir -p "$(dirname "$WORKTREE_DIR")" 2>/dev/null && [ "$WORKTREE_DIR" != "${REPO}-wt/${TITLE}" ]; then
      echo "WARN: cannot make the lane worktree root $(dirname "$WORKTREE_DIR") (cnf env.box.lane_wt_root_by_box): ${TITLE} goes to ${REPO}-wt" >&2
      WORKTREE_DIR="${REPO}-wt/${TITLE}"
    fi
    mkdir -p "$(dirname "$WORKTREE_DIR")" || _sp_fail "mkdir -p $(dirname "$WORKTREE_DIR") FAILED"
    git -C "$REPO" worktree add -b "$BRANCH" "$WORKTREE_DIR" "origin/${DEFBRANCH}"; rv=$?
    # what a refused start removes; a failed add can leave its branch alone
    _SP_MADE_WT=""; [ $rv -ne 0 ] || _SP_MADE_WT="$WORKTREE_DIR"
    _SP_MADE_SHA="$(git -C "$REPO" rev-parse -q --verify "refs/heads/${BRANCH}" 2>/dev/null)" && _SP_MADE_BRANCH="$BRANCH"
    [ $rv -eq 0 ] || _sp_fail "git worktree add FAILED (rv=$rv)"
    echo "INFO: created worktree ${WORKTREE_DIR} on branch ${BRANCH} off origin/${DEFBRANCH}"
    # SPL-1252: install the deploy-gate pre-push hook for THIS worktree only
    # (worktree-local core.hooksPath). Non-fatal: a spawn must not fail for it.
    bash "${_SP_DIR}/install-pre-push-hook.sh" "$WORKTREE_DIR" >/dev/null 2>&1 \
      || echo "WARN: pre-push hook not installed for ${WORKTREE_DIR} (non-fatal)"
  fi
  _sp_plan worktree "add ${WORKTREE_DIR} -b ${BRANCH} origin/${DEFBRANCH}"
  _sp_agent_acl "$WORKTREE_DIR"
  _sp_plan pre-push-hook "install-pre-push-hook.sh ${WORKTREE_DIR}"
  RUNDIR="$WORKTREE_DIR"
}

# _spawn_lane_topic FILE: the first HUB topic FILE names, written
# `topic:<id>`, `topic <id>`, `**Topic:** <id>`, `Discussion: <id>` or
# `/t/<id>` (a full uuid, or an 8-hex short id the hub resolves at put); never
# a bare uuid, which may be a spool task alias's; else (spec 153 v1.3 3.8) the
# 8 hex of the first `dispatch-<topic8>` task it names (a seat's `Task:` line
# or a lane's report task), which the hub resolves in the workspace that holds
# it; never a `dispatch-orc-<topic8>` relay task. Those two reads are
# li_discussion_from_brief, the placer's (spec 153 3.20, R7 c-343 W1: one
# reader, so a brief the placer lets through never lands with no topic);
# else (3.11, SPL-4457) the full uuid of
# the first report task it names, `task `<uuid>`` or `--task <uuid>` (a
# reviewer's brief names only that), never a version-5 one: that is a relay
# task's hash of its name (spool-fleet-relay.sh, uuid5 "spool-task:<name>"),
# not a discussion (R7 c-287 W1). Nothing for no file.
_spawn_lane_topic() {
  local f="${1:-}" t
  [ -n "$f" ] && [ -r "$f" ] || return 0
  declare -F li_discussion_from_brief >/dev/null ||
    . "$(dirname "${BASH_SOURCE[0]}")/../lib/lane-issue.inc.sh" 2>/dev/null || return 0
  t="$(li_discussion_from_brief "$f" 2>/dev/null)"
  [ -n "$t" ] || t="$(grep -oE '(^|[^0-9A-Za-z])-?-?task[ =]+`?[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}([^0-9A-Za-z-]|$)' "$f" 2>/dev/null |
    grep -oE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' | grep -vE '^[0-9a-f]{8}-[0-9a-f]{4}-5' | head -1)"
  printf '%s' "$t"
}

# _spawn_lane_named_topic FILE: only the discussion FILE names outright, on a
# `Discussion:` / `Topic:` line or a `/t/` link. The one read that may beat a
# version-5 uuid from the ask (SPL-5144, R7 c-437 W1). Nothing for no file.
_spawn_lane_named_topic() {
  local f="${1:-}"
  [ -n "$f" ] && [ -r "$f" ] || return 0
  declare -F li_discussion_named_in_brief >/dev/null ||
    . "$(dirname "${BASH_SOURCE[0]}")/../lib/lane-issue.inc.sh" 2>/dev/null || return 0
  li_discussion_named_in_brief "$f" 2>/dev/null
}

# _spawn_lane_relay_hash FILE: the version-5 uuid of the first report task
# FILE names (`task `<uuid>`` / `--task <uuid>`), a relay task's hash of its
# name. It is sent as the row's topic only when nothing else names one: the hub
# turns the hash of dispatch-<topic8> into that topic and stores nothing for
# any other (spec 153 3.12, laneTopicOfRelayHash), never the hash itself.
_spawn_lane_relay_hash() {
  local f="${1:-}"
  [ -n "$f" ] && [ -r "$f" ] || return 0
  grep -oE '(^|[^0-9A-Za-z])-?-?task[ =]+`?[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[0-9a-f]{4}-[0-9a-f]{12}([^0-9A-Za-z-]|$)' "$f" 2>/dev/null |
    grep -oE '[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[0-9a-f]{4}-[0-9a-f]{12}' | sed -n 1p
}

# A lane with no discussion (topic) or no issue: the hub refuses its row
# (rdb 0264, spec 153 3.21, SPL-4799) and the put runs in the background, so
# say it on the spawner's stderr and in <ID>/lane-unlinked.log, or the lane
# is missing from the lane map unseen. Rows that are no lane (a role seat
# 001..003, BOX-<n>, a role-rotation scope; store.LaneIsNotLane) store
# `unknown` and are not named. It never sends `unknown` for a lane itself.
_spawn_lane_unlinked_warn() {  # SCOPE TOPIC ISSUE
  local miss="" line
  { spl_is_role_seat "${TITLE:-}" || [[ "${TITLE:-}" == BOX-* ]]; } && return 0
  [[ "$1" =~ ^role\ [acgmoqu]-[0-9]{3}\ \(rotation\  ]] && return 0
  [ -n "$2" ] || miss="no discussion (topic)"
  [ -n "$3" ] || miss="${miss:+$miss and }no issue"
  [ -n "$miss" ] || return 0
  line="WARN: LANE ROW REFUSED: ${TITLE} has ${miss}: the hub refuses its lane-map row (spec 153 3.21), so lane-map --check will not see this lane. Name them: SPAWN_LANE_TOPIC=<discussion uuid>, SPAWN_ISSUE=<KEY-n> (or the brief's Issue: line)."
  echo "$line" >&2
  if _sp_live && [ -n "${SPOOL_ROOT:-}" ] && [ -d "${SPOOL_ROOT}/${TITLE}" ]; then
    echo "$line" >>"${SPOOL_ROOT}/${TITLE}/lane-unlinked.log" 2>/dev/null || true
  fi
  return 0
}

# _spawn_lane_fields: the lane row's topic, issue and origin issue, read as
# _spawn_lane_put describes below, into _SL_TOPIC, _SL_ISSUE and _SL_ORIGIN
# (a key the hub would refuse is left out). The one read of the spawn's put
# and of the restore's (do_spl_agent_identity_restore, SPL-9013), which
# refuses a lane with no issue or no topic. Needs TITLE, BRIEF, SPOOL_ROOT
# and _SP_DIR.
_spawn_lane_fields() {
  local topic="${SPAWN_LANE_TOPIC:-${LANE_ISSUE_TOPIC:-}}" issue="" origin="" asked_hash
  if [[ "$topic" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; then
    asked_hash="$topic"
    topic="$(_spawn_lane_named_topic "$BRIEF")"
    [ -n "$topic" ] || topic="$(_spawn_lane_named_topic "${SPOOL_ROOT:-}/${TITLE:-}/lifetime/brief.md")"
    [ -n "$topic" ] || topic="$asked_hash"
  fi
  [ -n "$topic" ] || topic="$(_spawn_lane_topic "$BRIEF")"
  [ -n "$topic" ] || topic="$(_spawn_lane_topic "${SPOOL_ROOT:-}/${TITLE:-}/lifetime/brief.md")"
  [ -n "$topic" ] || topic="$(_spawn_lane_relay_hash "$BRIEF")"
  [ -n "$topic" ] || topic="$(_spawn_lane_relay_hash "${SPOOL_ROOT:-}/${TITLE:-}/lifetime/brief.md")"
  if [ -n "$BRIEF" ] && . "${_SP_DIR}/../lib/lane-issue.inc.sh" 2>/dev/null; then
    issue="$(li_key_of_agent "$SPOOL_ROOT" "$TITLE")"
    [ -n "$issue" ] || issue="${SPAWN_ISSUE:-$(li_key_from_brief "$BRIEF")}"
    origin="$(li_origin_of_agent "$SPOOL_ROOT" "$TITLE")"
  fi
  [ -n "$issue" ] || issue="${SPAWN_ISSUE:-}"  # a lane with no brief (SPL-9316)
  [[ "$issue" =~ ^[A-Z][A-Z0-9]{1,9}-[0-9]{1,9}$ ]] || issue=""
  [[ "$origin" =~ ^[A-Z][A-Z0-9]{1,9}-[0-9]{1,9}$ ]] || origin=""
  _SL_TOPIC="$topic" _SL_ISSUE="$issue" _SL_ORIGIN="$origin"
}

# The agent's row in the fleet-wide lane map (CLE-77920, specs/058 N2):
# <TITLE>@<box>, repo, branch, scope, files, topic, state live. Best effort and
# in the background: a spawn never waits on, or fails for, the hub. Without a
# fleet configured it is a logged no-op. SPAWN_LANE_SCOPE (default the
# brief's first heading, else SLUG), SPAWN_LANE_FILES (comma-separated paths,
# default the brief's first `Files:` line, so `--check` sees the lane's files
# from spawn on) and SPAWN_LANE_TOPIC fill the row.
# Spec 153 3.4: the topic is SPAWN_LANE_TOPIC, else LANE_ISSUE_TOPIC, else the
# brief's first HUB topic (_spawn_lane_topic), else the same read of the
# lane's own task brief, $SPOOL_ROOT/<ID>/lifetime/brief.md: a rotation or a
# restart starts the lane again on a seed that names no topic, and its put
# would blank the row (spec 153 v1.3 3.8). The issue is lifetime/issue (written
# before this put), else SPAWN_ISSUE, else the brief's `Issue:` line; a key
# the hub would refuse is left out so the row still lands. Last for the topic,
# a report task's relay hash (_spawn_lane_relay_hash); the only other way a
# version-5 uuid reaches the row is a `Discussion:` line that names it (SPL-5099).
# A version-5 uuid in those two variables can be a relay task's hash, and the
# hub refuses the hash of a task that is no topic (dispatch-refactor-r27): the
# seat then has no row (SPL-5144). It can also be a real topic, so only a
# discussion the brief names outright (_spawn_lane_named_topic) beats it, never
# a stray `dispatch-<8hex>` or a report task.
# The origin issue is
# lifetime/origin-issue (spec 153 3.12, do_spl_lane_issue wrote it).
# SPAWN_LANE_PUT_WAIT=1 runs the live put in the foreground and returns its
# code (the restore, SPL-9013: a failed put is reported, never silent).
_spawn_lane_put() {
  local scope="${SPAWN_LANE_SCOPE:-}" repo="" log topic issue origin
  _spawn_lane_fields
  topic="$_SL_TOPIC" issue="$_SL_ISSUE" origin="$_SL_ORIGIN"
  if [ -z "$scope" ] && [ -n "$BRIEF" ] && [ -r "$BRIEF" ]; then
    scope="$(grep -m1 -E '^#+ ' "$BRIEF" 2>/dev/null | sed -E 's/^#+ +//; s/^Brief: *//')"
  fi
  if [ -z "${SPAWN_LANE_FILES:-}" ] && [ -n "$BRIEF" ] && [ -r "$BRIEF" ]; then
    SPAWN_LANE_FILES="$(grep -m1 -E '^Files: *' "$BRIEF" 2>/dev/null | sed -E 's/^Files: *//' |
      tr ',' '\n' | sed -E 's/^[ `]+//; s/[ `.]+$//' | grep -v '^$' | paste -sd, -)"
  fi
  scope="${scope:-$SLUG}"
  [ -n "$REPO" ] && repo="$(basename "$REPO")"
  _spawn_lane_unlinked_warn "$scope" "$topic" "$issue"
  if [ -z "$topic" ] && spl_is_role_seat "${TITLE:-}"; then
    _sp_plan lane "role seat: ROLE_SEAT=${TITLE} DRY_RUN=0 ./run -a do_spl_role_seat_discussion (its own discussion, then the put)"
  fi
  _sp_plan lane "lane-map.sh put --agent ${TITLE} --repo ${repo:-<none>} --branch ${BRANCH:-<none>} --scope '${scope}' --files '${SPAWN_LANE_FILES:-}' --topic '${topic}' --issue '${issue}' --origin-issue '${origin}'"
  _sp_live || return 0
  log="${SPOOL_ROOT}/${TITLE}/lane.log"
  if [ "${SPAWN_LANE_PUT_WAIT:-0}" = 1 ]; then
    _spawn_lane_put_live "$repo" "$scope" "$topic" "$issue" "$origin" "$log" </dev/null >/dev/null 2>&1
    return
  fi
  ( _spawn_lane_put_live "$repo" "$scope" "$topic" "$issue" "$origin" "$log" </dev/null >/dev/null 2>&1 & ) 2>/dev/null
}

# _spawn_lane_put_live REPO SCOPE TOPIC ISSUE ORIGIN LOG: the live put, in the
# background. A review-only lane's brief names its report task, not a
# discussion (c-845: `Topic:` = the relay hash of archived-seats-free), so
# the hub refuses the row (rdb 0264, SPL-5353). A put the hub refused for its
# topic (_SPAWN_LANE_TOPIC_REFUSED in its output) is tried once more with the
# discussion of the issue's other lane (_spawn_lane_issue_topic), never an
# archived one (SPL-8774); still refused (or no such lane), once more with
# the issue's own discussion (_spawn_lane_own_topic, SPL-9013); a hub that
# did not answer, or answered after the timeout, refused nothing, so its topic
# is never replaced (R7 c-053 B1). 1 when no row was written (the restore's
# SPAWN_LANE_PUT_WAIT=1 reads it). A row still not written is ONE WARN line in
# <ID>/lane-unlinked.log, not only lane.log; spawn-remote relays it when the
# put ended before the launcher returned (spec 153 3.26), else it stays there.
_SPAWN_LANE_TOPIC_REFUSED='names no single discussion|needs its discussion|topic is required'
_spawn_lane_put_live() {
  local repo="$1" scope="$2" topic="$3" issue="$4" origin="$5" log="$6" alt="" own="" out
  _spawn_role_seat_discussion "$repo" "$scope" "$topic" "$log" && return 0
  _spawn_lane_put_once "$repo" "$scope" "$topic" "$issue" "$origin" >"$log" 2>&1 && return 0
  grep -qE "$_SPAWN_LANE_TOPIC_REFUSED" "$log" 2>/dev/null || { _spawn_lane_put_warn "$topic" "" "$log"; return 1; }
  alt="$(_spawn_lane_issue_topic "$issue" "$topic" 2>>"$log")"
  if [ -n "$alt" ]; then
    echo "lane row of ${TITLE}: topic ${topic:-<none>} refused; again with ${alt}, the discussion of ${issue}'s other lane" >>"$log"
    out="$(_spawn_lane_put_once "$repo" "$scope" "$alt" "$issue" "$origin" 2>&1)" && { printf '%s\n' "$out" >>"$log"; return 0; }
    printf '%s\n' "$out" >>"$log"
    grep -qE "$_SPAWN_LANE_TOPIC_REFUSED" <<<"$out" || { _spawn_lane_put_warn "$topic" "$alt" "$log"; return 1; }
  fi
  own="$(_spawn_lane_own_topic "$issue" "$topic" "$alt")"
  if [ -n "$own" ]; then
    echo "lane row of ${TITLE}: topic ${topic:-<none>}${alt:+ and ${alt}} refused; again with ${own}, ${issue}'s own discussion" >>"$log"
    _spawn_lane_put_once "$repo" "$scope" "$own" "$issue" "$origin" >>"$log" 2>&1 && return 0
    alt="${alt:+$alt, nor with }$own"
  fi
  _spawn_lane_put_warn "$topic" "$alt" "$log"
  return 1
}

# The put's one WARN line in <ID>/lane-unlinked.log: the row is not written.
_spawn_lane_put_warn() {  # TOPIC TRIED LOG
  echo "WARN: LANE ROW REFUSED: ${TITLE}: the hub did not write its lane-map row with topic ${1:-<none>}${2:+, nor with ${2}} (${3}: $(tail -1 "$3" 2>/dev/null | cut -c1-200)), so lane-map --check will not see this lane. Name its discussion: SPAWN_LANE_TOPIC=<discussion uuid>." \
    >>"${SPOOL_ROOT}/${TITLE}/lane-unlinked.log" 2>/dev/null || true
}

# _spawn_lane_own_topic ISSUE TRIED...: ISSUE's own discussion (its task_id in
# #issues, li_issue_topic), the last topic a refused put tries (SPL-9013: 5 of
# 7 restored lanes named a spool task id the hub refuses; c-001 put them there
# by hand). Nothing for no issue, no answer, or a topic already tried.
# SPAWN_ISSUE_TOPIC_CMD (tests) answers in place of the hub: KEY -> uuid.
_spawn_lane_own_topic() {  # ISSUE TRIED...
  local issue="$1" t; shift
  [ -n "$issue" ] || return 0
  if [ -n "${SPAWN_ISSUE_TOPIC_CMD:-}" ]; then t="$(timeout 60 "$SPAWN_ISSUE_TOPIC_CMD" "$issue" 2>/dev/null | sed -n 1p)"
  else t="$(. "${_SP_DIR}/../lib/lane-issue.inc.sh" 2>/dev/null && li_issue_topic "$issue")"
  fi
  [[ "$t" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] || return 0
  case " $* " in *" $t "*) return 0 ;; esac
  printf '%s\n' "$t"
}

# _spawn_role_seat_discussion REPO SCOPE TOPIC LOG: a role seat whose put
# names no discussion gets its own (spec 153 3.38, SPL-7129; owner HUM-10, t1
# 7eb7ac4f: "each time a new role seat is seated it will get it's own
# discussion"): do_spl_role_seat_discussion finds it (the row, then the
# channel) or posts it, and puts the row with it, the spawn's fields kept.
# 1 for any other seat, or when that run failed: the plain put follows, and
# one WARN line goes to <ID>/lane-unlinked.log. SPAWN_ROLE_SEAT_DISCUSSION_CMD
# (tests) replaces the run; it gets the same env.
_spawn_role_seat_discussion() {
  local repo="$1" scope="$2" topic="$3" log="$4" orc
  [ -z "$topic" ] && spl_is_role_seat "${TITLE:-}" || return 1
  # shellcheck disable=SC2016 # $1 is the inner shell's, by design
  local -a run=(bash -c 'cd "$1" && exec ./run -a do_spl_role_seat_discussion' _)
  orc="$(cd "${_SP_DIR}/../../../../.." 2>/dev/null && pwd)"
  run+=("$orc")
  [ -z "${SPAWN_ROLE_SEAT_DISCUSSION_CMD:-}" ] || run=("$SPAWN_ROLE_SEAT_DISCUSSION_CMD")
  env ROLE_SEAT="$TITLE" LANE_REPO="$repo" LANE_BRANCH="${BRANCH:-}" LANE_SCOPE="$scope" LANE_FILES="${SPAWN_LANE_FILES:-}" DRY_RUN=0 \
    timeout 120 "${run[@]}" >"$log" 2>&1 && return 0
  echo "WARN: ROLE SEAT DISCUSSION: ${TITLE}: do_spl_role_seat_discussion failed (${log}: $(tail -1 "$log" 2>/dev/null | cut -c1-200)); its row is put with no discussion. Again: ROLE_SEAT=${TITLE} DRY_RUN=0 ./run -a do_spl_role_seat_discussion (csi-spl-orc)." \
    >>"${SPOOL_ROOT}/${TITLE}/lane-unlinked.log" 2>/dev/null || true
  return 1
}

_spawn_lane_put_once() {  # REPO SCOPE TOPIC ISSUE ORIGIN
  timeout 60 bash "${_SP_DIR}/lane-map.sh" put --agent "$TITLE" --repo "$1" --branch "$BRANCH" \
    --scope "$2" --files "${SPAWN_LANE_FILES:-}" --topic "$3" --issue "$4" --origin-issue "$5"
}

# _spawn_lane_issue_topic ISSUE REFUSED: the discussion of ISSUE's other lane
# in the fleet lane map, the one a review lane reviews: the row of the brief's
# `Author:` lane (on its box when the line names one, `c-815@<box>`: one id
# can hold a row on two boxes, R7 c-053 N2), its live row before a done one,
# else the one discussion every other row of ISSUE names. Only a discussion
# the hub reads as live counts (`lane-map.sh archived`, SPL-8774): a done
# lane's row keeps naming a discussion archived since (t1 feb11733: 316 done
# rows, two R7 seats put there on 2026-12-20), and a failed read counts none.
# "" for no issue, no such row, or two discussions with no Author: no guess.
# Each skipped discussion is one line on stderr (the caller's lane.log).
_spawn_lane_issue_topic() {
  local issue="$1" refused="$2" author="" abox="" b a rows ids t k rc
  local -A live=()
  [ -n "$issue" ] || return 0
  for b in "$BRIEF" "${SPOOL_ROOT:-}/${TITLE:-}/lifetime/brief.md"; do
    [ -z "$author" ] && [ -r "$b" ] || continue
    a="$(grep -m1 -iE '^Author:' "$b" | grep -oE '\b[acgmq]-[0-9]{3}(@[a-z0-9][a-z0-9-]{0,31})?' | grep -v "^${TITLE}\(@\|\$\)" | sed -n 1p)"
    author="${a%%@*}"; [[ "$a" == *@* ]] && abox="${a#*@}"
  done
  # A <topic> line per Author row (live first), then R <topic> per row
  rows="$(timeout 60 bash "${_SP_DIR}/lane-map.sh" list --all --json 2>/dev/null |
    jq -r --arg k "$issue" --arg me "$TITLE" --arg a "$author" --arg ab "$abox" --arg no "$refused" '
      [.lanes[]? | select(.issue_key == $k and .agent_id != $me and .topic != $no
        and (.topic // "" | test("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")))] as $r
      | ([$r[] | select(.agent_id == $a and ($ab == "" or .agent_box == $ab))]
          | sort_by(if .state == "live" then 0 else 1 end) | .[] | "A \(.topic)"),
        ($r[] | "R \(.topic)")' 2>/dev/null)"
  [ -n "$rows" ] || return 0
  ids="$(awk '{print $2}' <<<"$rows" | awk '!s[$0]++' | paste -sd,)"
  while IFS=$'\t' read -r t rc a; do
    if [ "$rc" = 1 ]; then live[$t]=1
    elif [ -n "$t" ]; then echo "lane row of ${TITLE}: ${t} not taken from ${issue}'s other lane: $([ "$rc" = 0 ] && echo "archived at ${a}" || echo "its archive state is unread (rc ${rc}: ${a})")" >&2
    fi
  done < <(timeout 60 bash "${_SP_DIR}/lane-map.sh" archived --topics "$ids" 2>/dev/null)
  while read -r k t; do
    [ "$k" = A ] && [ -n "${live[$t]+x}" ] && { printf '%s\n' "$t"; return 0; }
  done <<<"$rows"
  t="$(awk '$1 == "R" {print $2}' <<<"$rows" | while read -r t; do [ -n "${live[$t]+x}" ] && echo "$t"; done | sort -u)"
  [ -n "$t" ] && [ "$(wc -l <<<"$t")" -eq 1 ] && printf '%s\n' "$t"
  return 0
}

# The box's git user (box.env SPOOL_GIT_USER, SPL-8469): on a box where only
# the agent user holds the push credential, the git, ack, review-ready, push
# and ff-merge commands of _spawn_seed_blocks name that user; the first push
# no longer fails as the box user. Unset, the text names the box user as
# before. A value that is no user name stops the spawn (spool_git_user,
# SPL-8515). Guards: tests/test-seed-dev-guide.sh, tests/test-seed-git-user.sh.
_spawn_seed_git_user() {
  local gu
  gu="$(spool_git_user)" || return 1
  [ "$gu" != "$SPOOL_BOX_USER" ] || return 0
  INTEGRATION="${INTEGRATION//"sudo -u ${SPOOL_BOX_USER}"/"sudo -u ${gu}"}"
  DEV_GUIDE="${DEV_GUIDE//"sudo -u ${SPOOL_BOX_USER}"/"sudo -u ${gu}"}"
  DEPLOY_GATE="${DEPLOY_GATE//"sudo -u ${SPOOL_BOX_USER}"/"sudo -u ${gu}"}"
}

# SCOPE INTEGRATION SPOOL_PROTO — the seed-prompt blocks every kind receives.
_spawn_seed_blocks() {
SCOPE=""; INTEGRATION=""; DEPLOY_GATE=""; DEV_GUIDE=""
# NO_FORCE: the ONE home of the never-force-push rule (fleet-rules-index.md
# section 2). Every kind's seed renders it, worktree or not; owner HUM-10
# 2026-10-10 msgs 853a4084, 9c482b22, 1cdfa5ba ("all of the other agent types
# as well"), 097f9de3 (the why), 1ca01c83 + 3e095a04 (only with the owner's
# approval of that one push, often done by hand). Guard:
# tests/test-seed-no-force-push.sh.
NO_FORCE="NO FORCE-PUSH. No agent force-pushes master (\`--force\`, \`--force-with-lease\`, \`+ref\`) without the owner's explicit approval of that one push; even then the owner decides who does it, often by hand. Ask and wait; an approval is never permission to go ahead alone. A refused push means someone landed first: fetch, rebase onto origin/${DEFBRANCH:-master}, re-test, push again; never SPL_PREPUSH_OVERRIDE it through. Owner: \"Everyone respects the work of the others. We are team and not a bunch of selfish cawboys\" (2026-10-10). Your OWN feature branch only: --force-with-lease=<branch>:<the sha origin has> (owner msg 1e08fba6)."
# SEED_BOX_PKG: the ONE home of the package-install line (fleet-rules-index.md
# section 2; spec 142 row B8, owner t1 06871e35: agents keep the right to
# install, through one named action). Every kind, worktree or not.
# Guard: tests/test-seed-box-pkg.sh.
SEED_BOX_PKG="PACKAGES: install one with 'cd ${SPAWN_SCRIPTS_DIR%/csi-spl-orc/src/bash/features/spawn-agents/scripts}/csi-spl-iac && BOX_PKG=<pkg> BOX_PKG_REASON=\"<why>\" AGENT_ID=${TITLE} ./run -a do_box_pkg_install'; you keep sudo, the action records it."
if [ -n "$WORKTREE_DIR" ]; then
  # The rules only; why each one exists, with its measurements, is the doc
  # below (owner token plan, practice 02: a seed states rules, not history).
  _sp_rules_doc="${SPAWN_SCRIPTS_DIR%/csi-spl-orc/src/bash/features/spawn-agents/scripts}/csi-spl-doc/doc/md/lane-integration-rules.md"
  [ -d "${REPO}/csi-spl-doc" ] && _sp_rules_doc="csi-spl-doc/doc/md/lane-integration-rules.md"
  # git fetch origin <trunk>, skipped when fetched < 60 s ago by any worktree
  # (fleet-hot-commands-2026-10-07.md 3.6); --landed and --force never skip.
  _sp_ff="bash ${SPAWN_SCRIPTS_DIR}/git-fetch-fresh.sh"
  [ "$DEFBRANCH" = master ] || _sp_ff="${_sp_ff} --branch ${DEFBRANCH}"
  # Owner t1 37349c9b msg ec060ebc: a lane keeps its work after the push; the
  # retire lists it (workdir-register.sh), the disk sweep removes it after 24 h.
  _sp_teardown="TEAR DOWN after (7) is green: HEAD on origin/${DEFBRANCH}; KEEP ${WORKTREE_DIR} and its branch (a fix after the push needs them); the closer's --retire lists them for the disk sweep, which removes them after 24 h."
  declare -F spawn_teardown_how >/dev/null && _sp_teardown="$(spawn_teardown_how)"
  # REBASE_OFTEN: the ONE home of the rebase-often rule (its why:
  # lane-integration-rules.md rule (3b); owner HUM-10, t1 feb11733, msgs ef52136a, aa85a2c3, SPL-8224;
  # one box 2026-12-16: 27 of 84 worktrees held unlanded work, median 29
  # commits behind, max 220). lane-behind-report.sh counts it; every
  # 5 min scheduled-prompts.sh asks the lane. Guard: tests/test-seed-rebase-often.sh.
  REBASE_OFTEN="REBASE OFTEN: while this branch holds commits not on origin/${DEFBRANCH}, rebase onto it every 5 min (git fetch --all -p, git pull --rebase, git rebase origin/${DEFBRANCH}; identity of (6)); commit first, never stash; plain, never -i; no gate or push for it (at landing); a conflict: stop, git rebase --abort, post 'BLOCKED BY rebase conflict with <sha / lane> IN <your topic>, BECAUSE <files>', same line to the orchestrator."
  REBASE_OFTEN+=" The pre-push hook refuses a push that does not hold origin/${DEFBRANCH} (SPL-9517)."
  # LAND_RULE: the ONE home of the no-master-before-R7 rule (SPL-8463; owner
  # FINAL order 67117faf, Qto t1 item 43913d8e "WORKER: one change, push,
  # READY, exit at once"). The old (2) "after 20 min unpushed, land what is
  # green" landed unreviewed code (SPL-8459 50f35de20f, SPL-8449 5f3ff7ff9d,
  # 2026-12-18). The land, its CI and deploy duties go with the lander (the
  # land train or the seat named). Guard: tests/test-seed-no-master-before-r7.sh.
  LAND_RULE="Push your BRANCH CONTINUOUSLY, never ${DEFBRANCH}: every commit at once (4), never more than ONE unpushed; fast parts before slow ones; a failing item never holds back the passing ones. NEVER push ${DEFBRANCH} before an R7 PASS on your head AND the dispatch holder's GO."
  INTEGRATION="INTEGRATION / CLOSING STEPS (non-negotiable; the why: ${_sp_rules_doc}). Worktree ${WORKTREE_DIR}, branch ${BRANCH}; all git as 'sudo -u ${SPOOL_BOX_USER}'. (1) Work ONLY in this worktree: never 'cd ${REPO}', never 'git switch'/'reset'/'checkout' in the shared one. (2) Small commits, explicit pathspecs (never 'git add -A' / '-a'). PUT THE PATHSPEC ON THE 'add', THEN COMMIT WITH NO PATHSPEC. An executable needs BOTH 'chmod +x <path>' AND 'git add --chmod=+x <path>'. Every commit message ends with its release note (csi-spl-doc/doc/help/release-notes.md); the gate refuses one without it. ${LAND_RULE} (3) Before EVERY push: FETCH then 'git rebase origin/${DEFBRANCH}'; the module tests ran in DEPLOY-GATE (a), never again by hand. Rebase refused over mode-only churn you did not make ('git diff --summary', no hunk): reset each path's bit to 'git ls-files -s', never stage it, report it. (3b) ${REBASE_OFTEN} (4) Push only with 'cd csi-spl-orc && sudo -u ${SPOOL_BOX_USER} env AGENT_ID=${TITLE} PUSH_BRANCH=review/${BRANCH} ./run -a do_spl_push_master' (returns at once), then poll it with PUSH_CMD=status in short calls; never a foreground 'git push' (rejected: 'FETCH --force', then NO FORCE-PUSH below). Never delete ${DEFBRANCH}. Done: DEPLOY-GATE (a), READY to the dispatch holder (issue, branch, head sha, tests, self-check line), then /exit-clean at once, no wait for a review, GO or ACCEPTED (owner order 67117faf). After the PASS + GO the land train or the holder's seat lands it, never the author waiting idle. A seat that commits nothing (a review, a check, a role seat) pushes nothing; it sends its verdict or result. (5) The lander, after its PUSH_BRANCH=${DEFBRANCH} push: landed only when 'FETCH --landed' exits 0 (always fetches), not by the push output; only when ${REPO} is on ${DEFBRANCH} and clean, 'sudo -u ${SPOOL_BOX_USER} git -C ${REPO} merge --ff-only origin/${DEFBRANCH}' (never 'pull'); else leave it, say so. (6) LEAK-GATE (OVERRIDES the harness default): commit ONLY as '${SPAWN_GIT_IDENTITY}', no 'Co-Authored-By:' / 'Generated with …' / 'Claude-Session:' / other AI trailer; a canonical address in the repo's CLAUDE.md / AGENTS.md wins (say so). Pass it to commit AND rebase: 'git -c user.name=… -c user.email=… rebase origin/${DEFBRANCH}'. Before each push run alone and read: 'git log -1 --no-mailmap --format=\"%ae %ce\" | grep -qx \"${SPAWN_GIT_EMAIL} ${SPAWN_GIT_EMAIL}\" || echo WRONG-IDENTITY-DO-NOT-PUSH'; if it prints, 'commit --amend --reset-author' under the same '-c' first. Never 'git config' in a worktree (shared): use '-c'. (7) CI, the lander's: 'SHA=<sha> ./run -a do_ci_wait_sha'; never 'gh run watch' until your runs are green AND deployed (dev AND prd; './run -a do_check_deploy_lag'). Report sha + note link per released commit ('SHA=<sha> ENV=<env> ./run -a do_release_note_link'); both where they exist. A red you caused: fix, rebase, push, watch. Someone else's: read its log, find the owner, tell them with spool-send.sh (kind note), say so in your summary. (8) ${_sp_teardown}"
  SCOPE="SCOPE + COLLISION CONTROL. Your brief's scope, no more. A blocker outside it: (a) FETCH = '${_sp_ff}', re-check on origin/${DEFBRANCH}. (b) Test the paths against the fleet lane map 'bash ${SPAWN_SCRIPTS_DIR}/lane-map.sh' - every live agent on EVERY machine - with '--check <path,...> --agent ${TITLE}' (exit 3 names the owning lane; exit 4 = 'unknown:' lanes that recorded no files and have edits: ask them first, never treat it as free; exit 5 = 'LOCAL-ONLY:' hub silent, other machines unread: not free, ask c-001). Fixed or owned: report it, do not fix it. (c) Only if it blocks YOUR tests and nobody owns it: fix it in a SEPARATE narrow commit. (d) FETCH again during long work."
  declare -F spawn_scope_how >/dev/null && SCOPE="$(spawn_scope_how "$_sp_ff")"
  # Step 0 (owner t1 4e373f5d msg 56d7073e): read the developer guide and
  # confirm it; the pre-push hook refuses a push without the ack
  # (spawn-agents/lib/dev-guide-ack.inc.sh). Guard: tests/test-seed-dev-guide.sh.
  if [ -f "${REPO}/csi-spl-doc/doc/md/developer-guide.md" ]; then DEV_GUIDE="STEP 0, before any edit: read csi-spl-doc/doc/md/developer-guide.md, then confirm: 'cd csi-spl-orc && sudo -u ${SPOOL_BOX_USER} env AGENT_ID=${TITLE} DEV_GUIDE_ACK=yes ./run -a do_dev_guide_ack'. No ack, no push."; fi
  DEPLOY_GATE="DEPLOY-GATE (SPL-1250; detail: repo CLAUDE.md). (a) Once, after your last branch push and before READY: 'cd csi-spl-orc && sudo -u ${SPOOL_BOX_USER} env AGENT_ID=${TITLE} ./run -a do_spl_review_ready'; its 'self-check:' line goes in your READY. A lander: only if its patch changed. The push worker runs the land gate: never re-run the gate by hand after a rebase; lint only: './run -a do_check_pre_push_lint'; missing scanner: './run -a do_install_lint_tools'. The pre-push hook enforces it; SPL_PREPUSH_OVERRIDE only on the owner's go for that one push, never an agent's. After the land, the lander checks 'gh run list --commit <sha>': 61..67 and 85: a scanner red there is its red. (b) Store/hub/auth tests must run on POSTGRES: the gate adds them itself (part api-pg); never set PRE_PUSH_TIER=full. (c) No literal domain or host: read BASE_DOMAIN / the cnf. (d) INTEGRATION (3) and (6), every push. (e) NEVER run 'do_spl_desk_up' or any prd mutation your safety check REFUSES: send ${SPOOL_ORCHESTRATOR_ID} the exact command and wait. (f) Gate rc 42 = circuit breaker (spec 208 part 6): the same failure twice; stop retrying, the holder has your summary."
fi

# The spool protocol (spec 002 cli.md + trust-modes §2). The file is the
# record; the tmux poke is only the doorbell.
# SPAWN_ORC_DIR: the orc module the invoked scripts dir sits in (lease show).
SPAWN_ORC_DIR="${SPAWN_SCRIPTS_DIR%/src/bash/features/spawn-agents/scripts}"
# A lane reports to the seat that spawned it, as <requester>@<box> (spec 101
# R3); decisions and prd stay with the orchestrator. No requester ("-", a
# human shell): every report goes to the orchestrator, as before.
_sp_report="Report questions, blockers, status and your final summary to the orchestrator with spool-send.sh --to orchestrator (kind result for the final summary, note otherwise)"
if [ -n "${SPAWN_REQUESTER:-}" ] && [ "$SPAWN_REQUESTER" != "-" ]; then
  _sp_report="Report status, blockers and your final summary to your spawner: spool-send.sh --to $(spool_decorate "$SPAWN_REQUESTER") (kind result for the final summary, else note); decisions and prd go --to orchestrator"
fi
# BLOCKED line, both report branches (owner HUM-10, ask 55f9c253, SPL-7494):
# the orchestrator collects them, nobody stays blocked over 4 h
# (csi-spl-doc/doc/md/SPEC-spool-fleet-roles.md 1). Guard: tests/test-spawn-seed-size.sh.
_sp_blocked="BLOCKED? At once post in your discussion, kind blocker: 'BLOCKED BY <X> IN <channel / discussion / issue>, BECAUSE <explanation>'; send the same line --to orchestrator."
# The binary the AGENT USER runs, not the spawner's (lib/spool-env.inc.sh).
_sp_spool_bin="$(spool_agent_spool_bin)"
# SEED_NOTE: the adapter's own block (spawn_seed_note), worktree or not; a
# kind that declares none renders the shared seed byte for byte (SPL-2176).
SEED_NOTE=""
declare -F spawn_seed_note >/dev/null && SEED_NOTE="HARNESS NOTE (${SPAWN_KIND}): $(spawn_seed_note)"
SPOOL_PROTO="THE SPOOL MESSAGING PROTOCOL. Your spool agent id is ${TITLE}; the spool root is ${SPOOL_ROOT} and your dirs are ${MSGDIR}/{inbox,outbox,archive}. Messages are v:1 JSON, UNSIGNED locally: you never handle a key. The spool binary is ${_sp_spool_bin}, always run with SPOOL_ROOT=${SPOOL_ROOT}. READ: 'SPOOL_ROOT=${SPOOL_ROOT} ${_sp_spool_bin} recv --as ${TITLE}' prints your inbox (JSON); add '--ack' once acted on (to archive/). A topic is a task_id: 'SPOOL_ROOT=${SPOOL_ROOT} ${_sp_spool_bin} tail --task <task_id>' shows it oldest-first, all agents. SEND: 'bash ${SPAWN_SCRIPTS_DIR}/spool-send.sh --from ${TITLE} --to <PEER-ID> --kind <task|result|note|reject|blocker|msg> [--task <task_id>] --body \"<text>\"' writes the peer's inbox and your outbox and pokes its tmux window. Reply on the SAME --task as the message you answer. A poke line (': 'SPOOL ${TITLE}: ...'') is only a doorbell, the spool FILE is the message: run spool recv when poked, at breakpoints and before declaring done. ${_sp_report}: orchestrator = the fleet lease's orch holder, any machine (today ${SPOOL_ORCHESTRATOR_ID} here); a peer on another machine is relayed through the hub. ${_sp_blocked} OWNER TEXT (a post meant for the owner, e.g. in a t1 topic) goes to whoever holds the dispatch lease RIGHT NOW, read with 'cd ${SPAWN_ORC_DIR} && sudo -u ${SPOOL_BOX_USER} env SPOOL_ROOT=${SPOOL_ROOT} LEASE_CMD=show ./run -a do_spl_dispatch_lease', never to a fixed dispatcher id and never to the dispatcher that last posted in that topic. Message peers ONLY for your task, blocker handoffs and scope collisions, never open-ended chatter; never type message payloads into tmux windows. HOW TO WRITE A POST: markdown, no \`\`\`md fence; the one rule is csi-spl-doc/doc/help/how-to-post.md."
_spawn_issue_block
}

# ISSUE_BLOCK: the lane's issue in its seed (owner HUM-10, t1 5ea2e615 msg
# 346238a8; the rule's one home: csi-spl-doc/doc/md/lane-issue-and-docs.md).
# spawn-window.sh placed it (lifetime/issue) before this pane started; a dry
# run reads SPAWN_ISSUE or the brief's `Issue:` line. The recorded brief gets
# the `Issue:` line too. No key (a plain session, a respawn of a lane placed
# before the rule): no block. Guard: tests/test-lane-issue.sh.
_spawn_issue_block() {
  ISSUE_BLOCK="" ISSUE_KEY=""
  [ -n "$BRIEF" ] && [ -n "$WORKTREE_DIR" ] || return 0
  # shellcheck source=../lib/lane-issue.inc.sh
  . "${_SP_DIR}/../lib/lane-issue.inc.sh" || return 0
  ISSUE_KEY="$(li_key_of_agent "$SPOOL_ROOT" "$TITLE")"
  [ -n "$ISSUE_KEY" ] || ISSUE_KEY="${SPAWN_ISSUE:-$(li_key_from_brief "$BRIEF")}"
  [ -n "$ISSUE_KEY" ] || { _sp_plan issue "none: the seed names no issue"; return 0; }
  if _sp_live && [ -w "${MSGDIR}/lifetime/brief.md" ] && ! li_key_from_brief "${MSGDIR}/lifetime/brief.md" >/dev/null; then
    printf '\nIssue: %s\n' "$ISSUE_KEY" >>"${MSGDIR}/lifetime/brief.md" 2>/dev/null || true
  fi
  _sp_plan issue "${ISSUE_KEY} in the seed"
  ISSUE_BLOCK="YOUR ISSUE: ${ISSUE_KEY} (status wip), the tracked record of this task; rule: csi-spl-doc/doc/md/lane-issue-and-docs.md. Cite it in every commit subject scope, e.g. 'feat(orc, ${ISSUE_KEY}): ...'. What CLOSES it on landing, only these two forms: a fix|feat|perf|refactor subject with ${ISSUE_KEY} in its scope, or a 'Closes: ${ISSUE_KEY}' trailer in the body (docs/test/chore/ci subjects, reverts, 'Fixes:'/'Refs:' and bare mentions never close). DOCS: a commit that changes behaviour (code under csi-spl-api, -orc, -iac or -wui) lands with its csi-spl-doc/ change, or its message carries the line 'Docs: none (<why>)'. Ending without landing (dropped by a gate, superseded): '$(li_end_cmd "$TITLE")'. BEFORE YOU GO IDLE THE ISSUE SAYS WHERE THE TASK STANDS (SPL-7070: an ops lane sent its result with one part refused by an action's guard and one waiting on the owner's go, went idle, and its issue sat wip with nobody to close it). Pick the one that is true: (1) landed here: the closing commit above. (2) landed in another repo: '$(li_landed_cmd "$TITLE")'. (3) applied, no commit (an ops or prd action on the owner's go), after the ACCEPTED: '$(li_applied_cmd "$TITLE")'. (4) part done, the rest blocked outside your brief (an action's guard, another lane's code, the owner's answer): comment the condensed state on the issue with do_spl_issue_comment (done / not done and why / who unblocks it), ask the dispatch holder to file the rest as its own issue and name that key in the comment, then park yours: '$(li_blocked_cmd "$TITLE")' (blocked: waiting on code or a lane; onhold: waiting on the owner). (5) dropped or superseded: the diss command above. Never idle on a wip issue whose last comment does not say what is left. /exit-clean refuses a wip issue with no landed commit and no end reason, and a behaviour change with neither docs nor that line."
}

# One registry.tsv row. The requester is last so columns 1-5 stay put.
spawn_registry_line() {  # TITLE KIND PANE RUNDIR STAMP REQUESTER
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" "$6"
}

# A copy of the brief at <spool root>/<id>/lifetime/brief.md, so a restore
# hands the task back (restore-mistral.sh reads it; c-632 found no spawn
# recorded one). A copy, not a link: a dispatch brief may be moved later.
# A respawn of the id (SPAWN_REUSE_ID=1, the watchdog's restart) keeps the
# brief it has: its BRIEF is the restart seed, and a seed copied in nests in
# the next restart's seed (c-539@sat 2026-10-09: four reboots, four seeds
# deep, the real brief cut off; it read its handoff and stopped idle).
spawn_record_brief() {  # MSGDIR BRIEF
  [ -n "$2" ] && [ -r "$2" ] || return 0
  [ "${SPAWN_REUSE_ID:-0}" = 1 ] && [ -s "$1/lifetime/brief.md" ] && return 0
  mkdir -p "$1/lifetime" 2>/dev/null && chmod 0775 "$1/lifetime" 2>/dev/null
  cp -f "$2" "$1/lifetime/brief.md" 2>/dev/null && chmod 0664 "$1/lifetime/brief.md" 2>/dev/null
  return 0
}

# TOPIC TEXT (SPL-2107, owner HUM-10 topic e055195c): a brief that links an
# owner topic (https://<host>/t/<uuid>) gets a "Topic text" section with that
# topic's human posts, read through this box's desk (topic-text.sh), at the
# end of the recorded brief, and the seed then points at that copy. A lane
# seated elsewhere, or not at all, cannot open the link. Nothing to read: one
# line says so; never fails the spawn. A respawn keeps the brief it has.
# A lane that runs as a hosted workspace's user gets that workspace's topics
# only (_SP_WS_NAME, SPL-10384): its brief is copied into that home. Off
# switch SPAWN_TOPIC_TEXT=0; seam TOPIC_TEXT_READ_CMD (topic-text.sh).
# Guard: tests/test-spawn-topic-text.sh.
spawn_topic_text() {  # MSGDIR -> 0 when the section was added
  local f="$1/lifetime/brief.md" out
  [ "${SPAWN_TOPIC_TEXT:-1}" != 0 ] && [ "${SPAWN_REUSE_ID:-0}" != 1 ] && [ -w "$f" ] || return 1
  out="$(timeout "${SPAWN_TOPIC_TEXT_TIMEOUT:-60}" bash "${_SP_DIR}/topic-text.sh" --spool-root "$SPOOL_ROOT" ${_SP_WS_NAME:+--workspace "$_SP_WS_NAME"} "$f" 2>/dev/null)"
  [ -n "$out" ] || return 1
  printf '%s\n' "$out" >>"$f" 2>/dev/null
}

# The brief's copy (and its topic text); BRIEF_READ = the path the seed names.
_spawn_brief_step() {
  BRIEF_READ="$BRIEF"
  if _sp_live; then
    spawn_record_brief "$MSGDIR" "$BRIEF"
    ! spawn_topic_text "$MSGDIR" || BRIEF_READ="${MSGDIR}/lifetime/brief.md"
  fi
  [ -z "$_SP_WS_HOME" ] || BRIEF_READ="${MSGDIR}/lifetime/brief.md"
  _sp_plan brief "${BRIEF} -> ${MSGDIR}/lifetime/brief.md 0664"
  ! grep -qE 'https?://[A-Za-z0-9.-]+/t/[0-9a-f]{8}-' "$BRIEF" 2>/dev/null ||
    _sp_plan topictext "the linked topics' human posts -> ${MSGDIR}/lifetime/brief.md (section Topic text), the seed reads that copy"
}

# CHANNEL RULES (SPL-3500, owner HUM-10 msg 4501003a; lib/channel-rules.inc.sh):
# a seat whose brief names a mapped channel reads that channel's rules doc
# before it acts, at every seed. The channel is read BEFORE the record step:
# a rotation or restart hands a seed file as BRIEF, and lifetime/brief.md is
# still the task brief until spawn_record_brief copies BRIEF over it.
_spawn_channel_find() {
  _SP_CHANNEL=""
  [ -n "$BRIEF" ] || return 0
  # shellcheck source=../lib/channel-rules.inc.sh
  . "${_SP_DIR}/../lib/channel-rules.inc.sh" || return 0
  _SP_CHANNEL="$(cr_channel_of "$BRIEF" "${MSGDIR}/lifetime/brief.md")" || _SP_CHANNEL=""
  # another workspace's rules doc never goes into a hosted workspace's home
  [ -z "${_SP_WS_NAME:-}" ] || [ "${_SP_CHANNEL%% *}" = "$_SP_WS_NAME" ] || _SP_CHANNEL=""
}

# The export next to the seed (a dry run: into SPAWN_PLAN_DIR, else none) and
# CHANNEL_RULES, the seed's line. A failed or empty export stops the spawn.
_spawn_channel_rules() {
  CHANNEL_RULES=""
  [ -n "$_SP_CHANNEL" ] || { _sp_plan rules "none: the brief names no channel"; return 0; }
  local out="${MSGDIR}/lifetime/channel-rules.md" exp=1 rc=0
  if ! _sp_live; then
    if [ -n "${SPAWN_PLAN_DIR:-}" ]; then out="${SPAWN_PLAN_DIR}/channel-rules.md"; else exp=0; fi
  fi
  # shellcheck disable=SC2086 # "<tenant> <channel>", two words
  CR_EXPORT="$exp" cr_prepare "$out" $_SP_CHANNEL || rc=$?
  case "$rc" in
    0) CHANNEL_RULES="$CR_LINE"; _sp_plan rules "${_SP_CHANNEL}: its doc -> ${out}, the seed names it" ;;
    1) _sp_plan rules "none: no map row for ${_SP_CHANNEL} in $(cr_map)" ;;
    *) _sp_fail "channel rules for ${_SP_CHANNEL}: the FATAL above; no seed written" ;;
  esac
}

# The seed travels in a FILE; the CLI's argv carries only a pointer to it
# (c-698 2026-10-09: one 'pkill -f "git push"' matched the seed on 12
# seats' argv and killed them all; vibe, whose seed was not in argv, lived).
# Live: <spool root>/<id>/lifetime/prompt.txt. A dry run writes nothing here;
# with SPAWN_PLAN_DIR the pointer names <plan dir>/prompt.txt, written below.
# SPAWN_PROMPT_HEAD_FILE: lines the session must act on first, put ahead of
# the seed (a rotation's ACK-COMMAND: a pointer to it went unread, n=4 on
# 10-11). A file, not a string: spawn-window hands env to the pane through tmux.
# Sets SEED_FILE, PROMPT_ESC (the escaped pointer) and _sp_prompt_args.
_spawn_seed_file() {
  PROMPT_ESC=""; SEED_FILE="${MSGDIR}/lifetime/prompt.txt"
  [ -n "$PROMPT" ] || return 0
  if [ -s "${SPAWN_PROMPT_HEAD_FILE:-}" ]; then
    # the truth rule (SPL-2097) leads every seed, once: ahead of a head that
    # lacks it, and not a second time from the seed after the head
    local rule head
    rule="$(spool_truth_rule)"; head="$(cat "$SPAWN_PROMPT_HEAD_FILE")"
    [ -z "$rule" ] || [[ "$head" == "$rule"* ]] || head="${rule}"$'\n\n'"${head}"
    PROMPT="${head}"$'\n\n'"${PROMPT#"$rule "}"
  fi
  [ -z "$_SP_WS_HOME" ] || _spawn_ws_seed_text
  if ! _sp_live; then
    [ -n "${SPAWN_PLAN_DIR:-}" ] && SEED_FILE="${SPAWN_PLAN_DIR}/prompt.txt"
  else
    mkdir -p "${SEED_FILE%/*}" 2>/dev/null && chmod 0775 "${SEED_FILE%/*}" 2>/dev/null
    printf '%s' "$PROMPT" 2>/dev/null > "$SEED_FILE" || _sp_fail "cannot write the seed to ${SEED_FILE}"
    chmod 0664 "$SEED_FILE" 2>/dev/null || true
  fi
  _sp_plan seed "${#PROMPT} bytes -> ${SEED_FILE} 0664 (argv carries only its path)"
  if [ -n "$_SP_WS_HOME" ]; then
    SEED_FILE="${_SP_SROOT}/${TITLE}/lifetime/prompt.txt"
    ! _sp_live || ws_lane_put "${MSGDIR}/lifetime" "${_SP_SROOT}/${TITLE}" prompt.txt brief.md ${CHANNEL_RULES:+channel-rules.md} ||
      _sp_fail "cannot give '${SPOOL_AGENT_USER}' its seed and brief in ${_SP_SROOT}/${TITLE}"
    _sp_plan session "SPOOL_ROOT=${_SP_SROOT}, seed and brief copied to ${SEED_FILE%/*}"
  fi
  spool_dq_escape PROMPT_ESC "Read and follow your seed: ${SEED_FILE}"
  _sp_prompt_args=" ${SPAWN_PROMPT_FLAG:+${SPAWN_PROMPT_FLAG} }\"${PROMPT_ESC}\""
}

# 0 when ID is a KIND id, or a role seat (c-001/c-002/c-003) respawned
# under another vendor with SPAWN_REUSE_ID=1 (ROTATE_ROLE_VENDOR, SPL-1605).
_sp_kind_ok() {  # ID KIND
  [ "$(spl_kind_of_agent_id "$1")" = "$2" ] && return 0
  [ "${SPAWN_REUSE_ID:-0}" = 1 ] && spool_spawn_is_seat "$1"
}

# The model this seat starts with (spec 184 row L2, 4 steps 2 and 4):
# SPAWN_MODEL_USED (the model, or empty = the CLI's own default) and
# SPAWN_MODEL_FLAGS (" --model '<m>'", after the permission and extra flags);
# with SPAWN_MODEL_IN=exec-prefix the words go to SPAWN_EXEC_PREFIX instead.
# Empty model: nothing added, the launch line stays as it was. A model the
# resolver refuses, or a vendor with no model words yet, starts on the CLI
# default with one WARN.
_spawn_model_words() {
  local w
  SPAWN_MODEL_FLAGS=""
  # agy's quota fallback (spec 184 10) already put its own --model in the extra
  # flags: it wins over the cnf default, one --model on the line
  case " ${SPAWN_EXTRA_FLAGS:-} " in *" --model "*) SPAWN_MODEL_USED=""; return 0 ;; esac
  # SPL-7771: our settings' cells, never for a lane of another workspace
  spool_agent_model_map_load "${BRIEF:-}" "${SPOOL_ROOT}/${TITLE}"
  SPAWN_MODEL_USED="$(spool_agent_model "$SPAWN_KIND")" || {
    echo "WARN: ${TITLE}: no model for ${SPAWN_KIND} (above), it starts on the CLI default" >&2
    SPAWN_MODEL_USED=""
  }
  [ -n "$SPAWN_MODEL_USED" ] || return 0
  w="$(spool_model_args "$SPAWN_KIND" "$SPAWN_MODEL_USED")" || w=""
  if [ -z "$w" ]; then
    echo "WARN: ${TITLE}: ${SPAWN_KIND} has no model words yet (spec 184 7.1.3), model ${SPAWN_MODEL_USED} not passed, it starts on the CLI default" >&2
    SPAWN_MODEL_USED=""
  elif [ "${SPAWN_MODEL_IN:-}" = exec-prefix ]; then
    SPAWN_EXEC_PREFIX="${SPAWN_EXEC_PREFIX:-env} ${w}"
  else
    SPAWN_MODEL_FLAGS=" ${w}"
  fi
}

# spec 184 7.1.4: <spool root>/<id>/lifetime/model.txt, the model this start
# used or cli-default. A record, never an input (a restore re-resolves); a
# failed write is one WARN, never a failed spawn.
_spawn_model_record() {
  local f="${MSGDIR}/lifetime/model.txt" m="${SPAWN_MODEL_USED:-cli-default}"
  if _sp_live; then
    { mkdir -p "${f%/*}" && printf '%s\n' "$m" >"$f"; } 2>/dev/null ||
      echo "WARN: ${TITLE}: ${f} not written (model ${m})" >&2
  fi
  _sp_plan model "${m} -> ${f}"
}

# The seat's own extra flags (SPAWN_EXTRA_FLAGS_VAR, SPL-7686): the caller's,
# else on a respawn (SPAWN_REUSE_ID=1, a rotation) the recorded ones, so a
# rotated seat keeps e.g. its --mcp-config. Both pass the allow-list of
# spool_extra_flags_clean; a refused value fails the start: starting without
# them is the defect this fixes. No var: nothing changes. An inherited
# SPAWN_EXTRA_FLAGS never reaches such a kind: it is overwritten here.
# SPL-7718: claude's --mcp-config takes <configs...>, so a positional seed
# right after it is read as a second config file ("MCP config file not
# found: <cwd>/Read and follow ...") and claude exits; with extra flags the
# launch line ends its options with -- before the seed (SPAWN_EXTRA_END).
_spawn_extra_flags() {
  local v
  SPAWN_EXTRA_END=""
  [ -n "${SPAWN_EXTRA_FLAGS_VAR:-}" ] || return 0
  v="${!SPAWN_EXTRA_FLAGS_VAR:-}"
  if [ -z "${v// /}" ] && [ "${SPAWN_REUSE_ID:-0}" = 1 ]; then
    v="$(spool_extra_flags_read "$TITLE")" || _sp_fail "the recorded extra flags of ${TITLE} ($(spool_extra_flags_file "$TITLE")) are refused (above)"
  fi
  SPAWN_EXTRA_FLAGS="$(spool_extra_flags_clean "$v")" || _sp_fail "${SPAWN_EXTRA_FLAGS_VAR} refused (above)"
  [ -z "$SPAWN_EXTRA_FLAGS" ] || [ -n "${SPAWN_PROMPT_FLAG:-}" ] || SPAWN_EXTRA_END=" --"
}

# lifetime/launch/extra-flags: the flags this start used, or no file when
# none. The dir is the box user's, 0755, and the file 0644, written fresh
# (rm first), so spool_extra_flags_read accepts only what a spawn wrote. A
# failed write is one WARN, never a failed spawn.
_spawn_extra_flags_record() {
  local f d
  [ -n "${SPAWN_EXTRA_FLAGS_VAR:-}" ] || return 0
  f="$(spool_extra_flags_file "$TITLE")" d=""
  d="${f%/*}"
  _sp_plan extraflags "${SPAWN_EXTRA_FLAGS:-<none>} -> ${f}"
  _sp_live || return 0
  rm -f "$f" 2>/dev/null || true
  [ -n "${SPAWN_EXTRA_FLAGS:-}" ] || return 0
  { mkdir -p "$d" && chmod 0755 "$d" && printf '%s\n' "$SPAWN_EXTRA_FLAGS" >"$f" && chmod 0644 "$f"; } 2>/dev/null ||
    echo "WARN: ${TITLE}: ${f} not written (extra flags ${SPAWN_EXTRA_FLAGS})" >&2
}

# Step 1 of spawn_main: refuse a test sandbox, resolve the spool env, the
# permission flags and the identity, and validate TITLE and WORKDIR.
spawn_guards_env() {
  # A test sandbox (tests/lib.inc.sh t_sandbox) never launches a real agent:
  # without SPAWN_DRY_RUN=1 it is refused before any side effect (2026-10-01,
  # a debug run without the flag created a stray worktree + spool dir).
  if [ "${SPAWN_TEST_SANDBOX:-0}" = 1 ] && _sp_live; then
    echo "ERROR: spawn refused: SPAWN_TEST_SANDBOX=1 without SPAWN_DRY_RUN=1 (a test must never launch a real agent)" >&2
    exit 3
  fi

  # SPAWN_SCRIPTS_DIR: where the adapter was INVOKED from (what the prompt
  # quotes). _SP_DIR: its real directory, where the helpers are.
  SPAWN_SCRIPTS_DIR="$(cd "$(dirname "$SPAWN_ADAPTER")" && pwd)"
  _SP_DIR="$(cd "$(dirname "$(readlink -f "$SPAWN_ADAPTER")")" && pwd)"

  # shellcheck source=../lib/spool-env.inc.sh
  . "${_SP_DIR}/../lib/spool-env.inc.sh" || _sp_fail "cannot load ${_SP_DIR}/../lib/spool-env.inc.sh"
  # shellcheck source=../lib/agent-dir.inc.sh
  . "${_SP_DIR}/../lib/agent-dir.inc.sh" || _sp_fail "cannot load ${_SP_DIR}/../lib/agent-dir.inc.sh"
  spool_env_resolve
  # SPL-8515: a SPOOL_GIT_USER that is no user name stops before any side effect.
  spool_git_user >/dev/null || exit 2
  # An agent runs only in a tmux window (SPL-8341): no pane, no launch.
  if _sp_live; then
    # shellcheck source=../lib/seat-tree.inc.sh
    . "${_SP_DIR}/../lib/seat-tree.inc.sh" || _sp_fail "cannot load ${_SP_DIR}/../lib/seat-tree.inc.sh"
    _sp_why="$(seat_need_window)" || _sp_fail "$_sp_why"
  fi
  _spawn_ws_user
  # The permission flags come from the ONE helper (060 FR-061), never the adapter.
  SPAWN_PERM_FLAGS="$(spool_claude_perm_flags "$SPAWN_KIND")" || _sp_fail "no permission flags for ${SPAWN_KIND}"
  # The <P>_TMUX_PANE / _SOCK env names, and how a title of this kind looks.
  # A kind with no legacy prefix (specs/110 3.1) names them after itself.
  _sp_pane_env="${SPAWN_ID_PREFIX:-$(printf '%s' "$SPAWN_KIND" | tr '[:lower:]' '[:upper:]')}"
  _sp_id_eg="${SPAWN_ID_PREFIX}-07" _sp_id_mark="prefix ${SPAWN_ID_PREFIX}-"
  [ -n "${SPAWN_ID_PREFIX:-}" ] || { _sp_id_eg="${SPAWN_ID_LETTER}-004"; _sp_id_mark="letter ${SPAWN_ID_LETTER}-"; }

  # Guard: TITLE is the agent's spool id. An empty or garbled one would
  # collapse WORKTREE_DIR to "<repo>-wt/" and MSGDIR to the spool root itself.
  spool_valid_id "$TITLE" 2>/dev/null \
    || _sp_fail "invalid session TITLE '${TITLE}' — expected a spool agent id like ${_sp_id_eg} (${SPOOL_ID_RE}, never BOX-)."
  _sp_kind_ok "$TITLE" "$SPAWN_KIND" \
    || _sp_fail "TITLE '${TITLE}' does not carry the ${SPAWN_KIND} ${_sp_id_mark}"
  [ -n "$WORKDIR" ] || _sp_fail "usage: ${SPAWN_ADAPTER##*/} <TITLE> <WORKDIR> [BRIEF_FILE] [SLUG]"

  # spawn-window already resolved the caller and passed it in. A direct
  # launcher call resolves and refuses a lane here, before a spool dir or a
  # worktree exists. "-" is a shell with no agent id.
  if [ -z "${SPAWN_REQUESTER:-}" ]; then
    SPAWN_REQUESTER="$(spool_spawn_gate)" || exit $?
  fi

  _spawn_extra_flags
  _spawn_model_words
  _sp_plan adapter "kind=${SPAWN_KIND} prefix=${SPAWN_ID_PREFIX:-<none>} bin=${SPAWN_BIN} name-flag=${SPAWN_NAME_FLAG:-<none>} prompt-flag=${SPAWN_PROMPT_FLAG:-<positional>} resume=${SPAWN_RESUME_FLAG} <${SPAWN_RESUME_ID}> continue=${SPAWN_CONTINUE_FLAG} perm=${SPAWN_PERM_FLAGS}${SPAWN_EXTRA_FLAGS:+ extra=${SPAWN_EXTRA_FLAGS}}${SPAWN_EXEC_PREFIX:+ exec-prefix=${SPAWN_EXEC_PREFIX}} model=${SPAWN_MODEL_USED:-cli-default}"
  _sp_plan run-as "$(spool_agent_cmd_text) (SPOOL_RUN_AS_AGENT=${SPOOL_RUN_AS_AGENT})"
  _sp_plan spool "SPOOL_ROOT=${SPOOL_ROOT} SPOOL_BIN=${SPOOL_BIN} seed-bin=$(spool_agent_spool_bin)"

  # The identity the target repo already has, never a placeholder: a
  # placeholder author breaks blame and attribution for good.
  if [ -z "${SPAWN_GIT_IDENTITY:-}" ]; then
    _bgi_n="$(spool_dir_git "$WORKDIR" config user.name  2>/dev/null || true)"
    _bgi_e="$(spool_dir_git "$WORKDIR" config user.email 2>/dev/null || true)"
    if [ -n "$_bgi_n" ] && [ -n "$_bgi_e" ]; then
      SPAWN_GIT_IDENTITY="$_bgi_n <$_bgi_e>"
    else
      SPAWN_GIT_IDENTITY="the identity already configured in this repository (do NOT override it)"
    fi
    unset _bgi_n _bgi_e
  fi
  SPAWN_GIT_EMAIL="$(printf '%s' "$SPAWN_GIT_IDENTITY" | sed -n 's/.*<\(.*\)>.*/\1/p')"

  # $TITLE is the id (dirs, worktree, branch); $DISPLAY_NAME is what a human
  # reads in the tmux bar.
  DISPLAY_NAME="$(spool_decorate "$TITLE")"
}

# Step 2: the spool dirs, the brief, the worktree, the lane row and the seed text.
spawn_init_dirs() {
  # The agent's spool dirs. next-agent-id.sh normally claimed them already;
  # creating them again is idempotent (0775, local-folder-layout.md).
  MSGDIR="${SPOOL_ROOT}/${TITLE}"
  if _sp_live; then
    mkdir -p "${MSGDIR}/inbox" "${MSGDIR}/outbox" "${MSGDIR}/archive" 2>/dev/null || true
    chmod 0775 "$MSGDIR" "${MSGDIR}/inbox" "${MSGDIR}/outbox" "${MSGDIR}/archive" 2>/dev/null || true
    echo "INFO: spool dir ${MSGDIR} (inbox/ outbox/ archive/)"
  fi
  _sp_plan spooldir "${MSGDIR}/{inbox,outbox,archive} 0775"
  _spawn_channel_find
  if [ -n "$BRIEF" ]; then
    _spawn_brief_step
  fi

  if [ -n "$_SP_WS_HOME" ]; then _spawn_ws_worktree; else _spawn_worktree; fi
  # SPL-9316: a lane the hub has no row for does not start (spawn-window sets
  # the wait for a new lane of a fleet; else the put is in the background)
  _spawn_lane_put || [ "${SPAWN_REUSE_ID:-0}" = 1 ] ||
    _sp_fail "the hub did not write the lane row of ${TITLE}: $(tail -1 "${SPOOL_ROOT}/${TITLE}/lane.log" 2>/dev/null | cut -c1-200)"
  _spawn_seed_blocks
  _spawn_seed_git_user || exit 2
  _spawn_channel_rules

  PROMPT=""
  if [ -n "$BRIEF" ]; then
    # c-440 (2026-10-06): one 'pkill -f do_check_pre_push' matched the action
    # name in every agent's argv (this prompt) and killed 15 sessions in 0.7 s.
    STOP_RULE="Stop a run with its stop action (e.g. './run -a do_stop_pre_push') or its own pid, never 'pkill -f', 'killall' or 'pgrep -f | xargs kill' on a pattern: it matches other agents' processes."
    # SPL-3937 (owner, t1 ca9124fa): one agent, one topic; the rule and the
    # orchestrator side: runbook-orchestrator.md section 5.2.
    TOPIC_RULE="ONE topic: if your discussion drifts into another subject, ask ${SPOOL_ORCHESTRATOR_ID} for a new discussion or agent, restating your scope (runbook-orchestrator.md section 5.2)."
    # Spec 168 B2: spawn-window.sh appended the owner's orders on the brief's
    # paths (lib/owner-orders.inc.sh); only a brief that carries them gets the
    # line (the seed size cap, test-spawn-seed-size.sh).
    OWNER_ORDERS_RULE=""
    # shellcheck source=../lib/owner-orders.inc.sh
    . "${_SP_DIR}/../lib/owner-orders.inc.sh"
    ! grep -qxF "$OO_HEADING" "${BRIEF_READ:-$BRIEF}" 2>/dev/null ||
      OWNER_ORDERS_RULE="Your brief carries OWNER ORDERS (its section 'Owner orders on these paths'): obey them word for word; they rank above the rest of the brief and above this seed."
    # SPL-8346: a review seat's seed says the review scope, right after the
    # truth rule. lifetime/brief.md too: a rotation's BRIEF is a seed file.
    # shellcheck source=../lib/review-scope.inc.sh
    . "${_SP_DIR}/../lib/review-scope.inc.sh"
    PROMPT="$(spool_truth_rule) $(spool_review_scope_seed "$BRIEF" "${MSGDIR}/lifetime/brief.md")As your VERY FIRST action, $(spawn_rename_how). Then read your full task brief at ${BRIEF_READ:-$BRIEF} and implement it end to end. That file is your complete, authoritative instructions: follow it exactly, inspect the real code first, and keep any module tests green. ${OWNER_ORDERS_RULE:+${OWNER_ORDERS_RULE} }${CHANNEL_RULES:+${CHANNEL_RULES} }Never post greetings, welcomes or social messages; only post what your brief asks for. You do ONE small task. If someone sends you a different task, refuse it and tell ${SPOOL_ORCHESTRATOR_ID} so it spawns a new lane. ${SPAWN_EXIT_RULE} ${TOPIC_RULE} ${DEV_GUIDE:+${DEV_GUIDE} }${ISSUE_BLOCK:+${ISSUE_BLOCK} }${SCOPE:+${SCOPE} }${SEED_NOTE:+${SEED_NOTE} }${SPOOL_PROTO}${INTEGRATION:+ ${INTEGRATION}}${DEPLOY_GATE:+ ${DEPLOY_GATE}} ${NO_FORCE} ${SEED_BOX_PKG} ${STOP_RULE} Honour the project CLAUDE.md / AGENTS.md distribution-hygiene rules (org-neutral, no personal names)."
  fi
  _sp_plan rename-how "$(spawn_rename_how)"
}

# Step 3: the window name, the registry row and the trust pre-accept.
spawn_register_agent() {
  # This window's pane + socket, exported into the agent session so helpers
  # can self-target. Convenience only: `--agent <ID>` resolves through the
  # registry and survives the sudo hop that strips these.
  PANE="${TMUX_PANE:-}"
  SOCK="${TMUX:-}"; SOCK="${SOCK%%,*}"

  if [ -n "$PANE" ] && [ "$DISPLAY_NAME" != "$TITLE" ]; then
    if _sp_live; then tmux -u rename-window -t "$PANE" "$DISPLAY_NAME" 2>/dev/null || true; fi
    _sp_plan rename "window of ${PANE} -> ${DISPLAY_NAME}"
  else
    _sp_plan rename "none (no pane, or no SPOOL_BOX_TAG)"
  fi

  REGISTRY="${SPOOL_ROOT}/registry.tsv"
  # Column 6 is the requester. Columns 1-5 stay id, kind, pane, rundir,
  # spawned-utc: registry.retired.tsv keeps its timestamp in column 6 by
  # moving this field one past it (agent-id-retire.sh).
  if _sp_live; then
    spawn_registry_line "$TITLE" "$SPAWN_KIND" "${PANE}" "$RUNDIR" "$(date -u +%Y%m%dT%H%M%SZ)" "${SPAWN_REQUESTER:--}" >> "$REGISTRY" 2>/dev/null || true
    chmod a+rw "$REGISTRY" 2>/dev/null || true
  fi
  _sp_plan registry "${TITLE} ${SPAWN_KIND} ${PANE:-<no pane>} ${RUNDIR} requester=${SPAWN_REQUESTER:--} -> ${REGISTRY}"

  # Pre-accept the "do you trust this folder?" dialog, which would otherwise
  # block the agent in a pane nobody watches. --settle serialises it across a
  # parallel batch and VERIFIES it before the launch (a starting claude
  # rewrites ~/.claude.json unlocked and dropped a sibling's entry: 2 of 8
  # spawns stuck on the prompt, 2026-10-01). Unverified -> loud stop, never a
  # silently blocked pane.
  # SPL-8486: a claude under its own config folder reads ITS .claude.json, so
  # the trust goes there (a claude2 failover sat on the prompt, 2026-12-18)
  _spawn_claude_cfg
  _sp_trust_cfg=""; [ "$SPAWN_KIND" = claude ] && _sp_trust_cfg="${SPAWN_CLAUDE_CONFIG_DIR:-}"
  if _sp_live; then
    TRUST_CLAUDE_CONFIG_DIR="$_sp_trust_cfg" bash "${_SP_DIR}/trust-workdir.sh" --settle "$RUNDIR" "$SPOOL_AGENT_USER" "$SPAWN_KIND"
    _sp_trc=$?
    [ "$_sp_trc" -eq 3 ] && _sp_fail "trust for ${RUNDIR} did not verify -- ${SPAWN_KIND} would stop on its trust prompt"
  fi
  _sp_plan trust "${_sp_trust_cfg:+TRUST_CLAUDE_CONFIG_DIR=${_sp_trust_cfg} }trust-workdir.sh --settle ${RUNDIR} ${SPOOL_AGENT_USER} ${SPAWN_KIND}"
}

# SPL-2943: a claude seat under the second login (do_spl_role_failover
# claude2) runs with that account's own config folder
# SPL-5695: on a box in backup login mode (do_spl_claude_login_mode, spec 060
# add-on claude-account-failover.md) a new claude seat, and so a rotation,
# starts under the second folder; a caller's own folder wins.
# Resolved once, before the trust step (SPL-8486) and the launch read it.
_spawn_claude_cfg() {
  if [ "$SPAWN_KIND" = claude ] && [ -z "${SPAWN_CLAUDE_CONFIG_DIR:-}" ] &&
    . "${_SP_DIR}/../../../../../lib/bash/funcs/spl-claude-login.func.sh" 2>/dev/null; then
    SPAWN_CLAUDE_CONFIG_DIR="$(spl_claude_login_dir)"
  fi
  return 0
}

# SPL-8044: the lane runs in its own memory-limited scope; _sp_mem gets the
# words the launch line puts after its exec (lib/lane-mem.inc.sh), "" for no
# limit. A bad value refuses the spawn.
_spawn_mem_prefix() {
  # shellcheck source=../lib/lane-mem.inc.sh
  . "${_SP_DIR}/../lib/lane-mem.inc.sh"
  _sp_mem="$(spool_lane_mem_prefix "$TITLE")" || _sp_fail "lane memory limit: a bad value (see above)"
  _sp_plan memory "${_sp_mem:-<no limit>}"
}

# The session enters RUNDIR itself, as the agent user (LAUNCH). The launcher's
# shell goes there too when it may; a dir closed to the box user is no failure
# (SPL-7926: a takeover stopped here), one that neither user can enter is.
_spawn_enter_rundir() {
  cd "$RUNDIR" 2>/dev/null && return 0
  declare -F spool_agent_dir >/dev/null || . "${_SP_DIR}/../lib/agent-dir.inc.sh"
  spool_agent_dir "$RUNDIR" >/dev/null || _sp_fail "cd '$RUNDIR' FAILED"
  cd / || true
}

# Step 4: build the launch line; a dry run prints the plan, a live run
# execs the agent.
# The pane ends in `exec bash --norc`: the box user's ~/.bashrc may run
# `git config --global` (an identity loader); a rotation kills this pane a
# second later and left a stale ~/.gitconfig.lock that failed every agent's
# global git config (SPL-1898). The env keeps that shell from cutting the
# shared ~/.bash_history to bash's default 500 lines on exit (SPL-3892):
# unlimited sizes, and histappend so it appends instead of rewriting the file
# (BASHOPTS is readonly in bash, so it is set through env).
spawn_launch_session() {
  _sp_cli="${SPAWN_BIN##*/}"
  _sp_idl="${SPAWN_RESUME_ID,,}"; _sp_idl="${_sp_idl//_/ }"
  # The resume stub carries the same permission flags as the launch. A grok
  # resumed without them falls back to whatever config.toml says; claude's
  # own restore in the box engine repeats its own permission mode (auto for claude).
  RESTORE="$(spool_agent_cmd_text) -c 'cd \"${RUNDIR}\" ; ${SPAWN_UMASK:+umask ${SPAWN_UMASK} ; }${SPAWN_EXEC_PREFIX:+${SPAWN_EXEC_PREFIX} }${_sp_cli} ${SPAWN_PERM_FLAGS}${SPAWN_EXTRA_FLAGS:+ ${SPAWN_EXTRA_FLAGS}}${SPAWN_MODEL_FLAGS} ${SPAWN_RESUME_FLAG} "
  _sp_plan restore "${RESTORE}<${SPAWN_RESUME_ID}>'"

  # The pointer travels inside a double-quoted argument of the agent's login
  # shell, where " \ $ and ` are live: spool_dq_escape keeps every byte.
  [ -n "${SPAWN_NAME_FLAG:-}" ] && _sp_name_args="${SPAWN_NAME_FLAG} '${DISPLAY_NAME}' "
  _spawn_seed_file
  # specs/012 T013: the CLI starts THROUGH spool-harness (dirs, identity,
  # sidecar in hub mode, SPOOL_* env, and with --mirror the terminal mirror
  # hooks of specs/036), not with the env prepared inline here.
  # the claude config folder (_spawn_claude_cfg, resolved before the trust step)
  _spawn_claude_cfg
  _sp_cfg_env=""
  [ "$SPAWN_KIND" = claude ] && [ -n "${SPAWN_CLAUDE_CONFIG_DIR:-}" ] && _sp_cfg_env=" CLAUDE_CONFIG_DIR='${SPAWN_CLAUDE_CONFIG_DIR}'"
  _spawn_mem_prefix
  LAUNCH="export ${_sp_pane_env}_TMUX_PANE='${PANE}' ${_sp_pane_env}_TMUX_SOCK='${SOCK}' SPOOL_ROOT='${_SP_SROOT}' SPOOL_AGENT_ID='${TITLE}' SPOOL_SEAT_BOX_USER='${SPOOL_BOX_USER}' SPOOL_SEAT_TMUX_SOCKET='${SPOOL_TMUX_SOCKET}' ${SPOOL_CLI_ENV}${_sp_cfg_env}; cd '${RUNDIR}' && exec ${_sp_mem:+${_sp_mem} }${SPAWN_EXEC_PREFIX:+${SPAWN_EXEC_PREFIX} }bash '${SPAWN_SCRIPTS_DIR}/spool-harness.sh' --as '${TITLE}' --mirror ${SPAWN_UMASK:+--umask '${SPAWN_UMASK}' }-- '${SPAWN_BIN}' ${_sp_name_args}${SPAWN_PERM_FLAGS}${SPAWN_EXTRA_FLAGS:+ ${SPAWN_EXTRA_FLAGS}}${SPAWN_MODEL_FLAGS}${_sp_prompt_args:+${SPAWN_EXTRA_END:-}}${_sp_prompt_args}"

  _spawn_model_record
  _spawn_extra_flags_record

  if ! _sp_live; then
    _sp_plan launch "$(spool_agent_cmd_text) -c \"${LAUNCH}\""
    if [ -n "${SPAWN_PLAN_DIR:-}" ]; then
      printf '%s' "$LAUNCH" > "${SPAWN_PLAN_DIR}/launch.cmd"
      printf '%s' "$PROMPT" > "${SPAWN_PLAN_DIR}/prompt.txt"
    fi
    printf 'PROMPT-BEGIN\n%s\nPROMPT-END\n' "$PROMPT"
    return 0
  fi

  history -s "${RESTORE}" 2>/dev/null || true
  _spawn_enter_rundir
  echo
  echo "════════════════════════════════════════════════════════════════════"
  echo " ${TITLE} — launching ${SPAWN_KIND} as ${SPOOL_AGENT_USER} in ${RUNDIR}"
  echo " spool: ${MSGDIR}  (SPOOL_ROOT=${SPOOL_ROOT})"
  echo " Restore stub (append the ${_sp_idl}):"
  echo "   ${RESTORE}<${SPAWN_RESUME_ID}>'"
  echo "════════════════════════════════════════════════════════════════════"
  echo
  _sp_start_mark launched
  spool_agent_exec "$LAUNCH"

  echo
  echo "════════════════════════════════════════════════════════════════════"
  echo " ${SPAWN_KIND} session '${TITLE}' ended. Pane kept open so the window stays"
  echo " visible. Press Ctrl-b & to close this window, or scroll back to read."
  echo " Spool dir: ${MSGDIR} (inbox/ outbox/ archive/)"
  echo " To RESUME: ${RESTORE}<${SPAWN_RESUME_ID}>'"
  echo " Or the most recent session in this dir:"
  echo "   $(spool_agent_cmd_text) -c 'cd \"${RUNDIR}\" ; ${SPAWN_UMASK:+umask ${SPAWN_UMASK} ; }${SPAWN_EXEC_PREFIX:+${SPAWN_EXEC_PREFIX} }${_sp_cli} ${SPAWN_CONTINUE_FLAG}'"
  if [ -n "$WORKTREE_DIR" ]; then
    echo " Worktree: ${WORKTREE_DIR}  Branch: ${BRANCH} (off origin/${DEFBRANCH})"
    echo " Kept after the close: the retire lists it in workdirs.tsv, the disk sweep removes it after 24 h"
  fi
  echo "════════════════════════════════════════════════════════════════════"
  HIST_TARGET="${HISTFILE:-$HOME/.bash_history}"
  [ -n "$HIST_TARGET" ] && printf '%s\n' "${RESTORE}" >>"$HIST_TARGET" 2>/dev/null
  exec env HISTSIZE=-1 HISTFILESIZE=-1 BASHOPTS=histappend bash --norc
}

# An agy lane of a workspace hosted on this box runs on that workspace's own
# sign-in or not at all (lib/ws-lane-user.inc.sh, SPL-10374).
_spawn_ws_lane() {
  local why
  [ "$SPAWN_KIND" != agy ] || ! wr_ws_line_unreadable "$BRIEF" || _sp_fail "its Workspace: line cannot be read"
  why="$(ws_lane_refusal "$SPAWN_KIND" "$(wr_tenant_of_brief "$BRIEF")")" || _sp_fail "$why"
  [ -z "$_SP_WS_HOME" ] || [ -n "$SPAWN_BIN" ] || _sp_fail "'$SPOOL_AGENT_USER' has no agy CLI on this box"
}

# SPAWN_BIN, and for an agy lane of a workspace hosted on this box the OS user
# it starts as (SPL-10381): the brief names the workspace, the box's claim its
# user. The launcher stays the box user, in its tmux window, on the fleet's
# spool root; the session gets the workspace's own: _SP_SROOT, <home>/spool.
# _SP_WS_HOME is empty for every other lane, and nothing changes there.
# _SP_WS_NAME: the workspace by the box's claim, also for a start from that
# workspace's own spool root, whose brief may name none.
_spawn_ws_user() {
  local x t
  # shellcheck source=../lib/workspace-repo.inc.sh
  . "${_SP_DIR}/../lib/workspace-repo.inc.sh" || _sp_fail "cannot load workspace-repo.inc.sh"
  # shellcheck source=../lib/ws-lane-user.inc.sh
  . "${_SP_DIR}/../lib/ws-lane-user.inc.sh" || _sp_fail "cannot load ws-lane-user.inc.sh"
  _SP_WS_HOME="" _SP_WS_NAME="" _SP_SROOT="$SPOOL_ROOT" SPAWN_BIN="${!SPAWN_BIN_VAR}"
  t="$(wr_tenant_of_brief "$BRIEF")"
  x="$(ws_lane_user "$SPAWN_KIND" "${t:-${SPOOL_FLEET_TENANT:-}}")" || return 0
  _SP_WS_NAME="${x##*/}"
  [ -n "$t" ] && [ "$SPOOL_ROOT" != "${x#* }/spool" ] || return 0
  # the seed's git and push lines name no other user: the session is its own
  # shellcheck disable=SC2034  # SPOOL_GIT_USER is read by spool_git_user
  SPOOL_AGENT_USER="${x%% *}" SPOOL_GIT_USER=""
  _SP_WS_HOME="${x#* }" _SP_SROOT="${x#* }/spool"
  SPAWN_BIN="$(ws_lane_bin)"
}

# RUNDIR REPO BRANCH WORKTREE_DIR DEFBRANCH of such a lane (ws_lane_worktree).
_spawn_ws_worktree() {
  local out live=0 slug
  slug="$(printf '%s' "$SLUG" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed -E 's/^-//; s/-$//')"
  ! _sp_live || live=1
  out="$(ws_lane_worktree "$WORKDIR" "$_SP_WS_HOME" "$TITLE" "${TITLE}${slug:+-$slug}" "$live" "${SPAWN_REUSE_ID:-0}")" || _sp_fail "$out"
  { read -r RUNDIR; read -r REPO; read -r BRANCH; read -r DEFBRANCH; read -r WORKTREE_DIR; } <<<"$out"
  DEFBRANCH="${DEFBRANCH:-master}"
  _sp_plan worktree "as ${SPOOL_AGENT_USER}: ${WORKTREE_DIR:-none, the session runs in ${RUNDIR}}${BRANCH:+ -b ${BRANCH} origin/${DEFBRANCH}}"
}

# The seed of such a lane names the workspace's spool root and no sudo (its
# user has none); ws_lane_put copies it there with the brief.
_spawn_ws_seed_text() {
  PROMPT="${PROMPT//"$SPOOL_ROOT"/"$_SP_SROOT"}"
  PROMPT="${PROMPT//"; all git as 'sudo -u ${SPOOL_BOX_USER}'"/}"
  PROMPT="${PROMPT//"sudo -u ${SPOOL_BOX_USER} "/}"
}

# An adapter calls this with <TITLE> <WORKDIR> [BRIEF_FILE] [SLUG]. The steps
# share its locals (bash dynamic scope).
spawn_main() {
  TITLE="${1:-}"; WORKDIR="${2:-}"; BRIEF="${3:-}"; SLUG="${4:-}"
  local _sp_cli _sp_idl _sp_name_args="" _sp_prompt_args="" _sp_mem=""
  spawn_guards_env
  _spawn_ws_lane
  spawn_init_dirs
  spawn_register_agent
  spawn_launch_session
}
