#!/usr/bin/env bash
# y4-claude-config.sh — install.sh step (spec 069 lane Y4): the fleet's
# standing orders into ~/.claude/CLAUDE.md and its fleet settings into
# ~/.claude/settings.json, rendered from spool-install/assets/claude.
#
#   CLAUDE.md: the fragments of assets/claude/claude-md/NN-<slug>.md, joined
#     in NN order, go into ONE block between
#       <!-- spool-install: begin claude-md ... -->
#       <!-- spool-install: end claude-md sha256=<hex> -->
#     Everything outside the block (the owner's personal fragments: Slack,
#     HTML docs, doc-hub - spec 069 Q4) is never touched, except that a
#     fragment an older renderer wrote under the SAME NN
#     (`<!-- fragment <layer>/NN-<slug> -->` ... `<!-- /fragment -->`) is
#     taken over: removed and named, so no rule is there twice. A re-run
#     rewrites the block only while its sha256 still matches (untouched); a
#     hand-edited block is left alone and named (--force-skills replaces it,
#     the old file first kept as CLAUDE.md.bak-spool-install-<UTC stamp>,
#     a new file each time: an older backup is never overwritten).
#   settings.json: assets/claude/settings/NN-<slug>.json deep-merged in NN
#     order over the current file (other keys kept, ours win), and the marker
#     env.SPOOL_INSTALL_SETTINGS=sha256=<hex of the merged fragments>.
#     The mirror hooks are step 5 of install.sh, not this step.
#     00-fleet.json sets skillOverrides.auto-mode-setup to "off" so a seat
#     is not offered "Teach auto mode about your environment?" (Claude Code
#     docs, auto-mode-config, "Turn off /auto-mode-setup", read 2026-10-04,
#     https://code.claude.com/docs/en/auto-mode-config). That page documents
#     no environment variable for the offer. disableBundledSkills does not
#     turn the command off.
#     00-fleet.json also sets permissions.disableAutoMode to "disable": a
#     seat whose user defaultMode is bypassPermissions is otherwise offered
#     "Make auto mode your default permission mode?" at start-up and waits
#     on it (Claude Code 2.1.290 changelog; settings schema "Disable auto
#     mode"). Reproduced 2026-10-07 on 2.1.292: 4/4 fresh seats stopped on
#     it without the key, 0/3 with it, bypass still on. It turns auto mode
#     off, never bypass (that is disableBypassPermissionsMode).
#     00-fleet.json also puts "AskUserQuestion" in permissions.deny: an
#     unattended seat that calls it waits on a pane dialog nobody answers
#     until the watchdog's S9 kill (SPL-6499; vibe's twin is install.sh's
#     ask_user_question). Checked 2026-11-25 on 2.1.311, two hermetic panes
#     under bypass: without the entry the dialog opened, with it the tool
#     was absent. A list merges as a union (theirs first, ours once), so
#     y13's deny globs and ours survive each other's re-run. It is spelled
#     "AskUserQuestion(*)", never the bare word (SPL-8863): grok applies
#     ~/.claude deny rules and reads a bare word as a FILE rule, and under
#     always-approve a file rule holds every shell command with a variable
#     redirect (`> "$f"`) for a person, so a bypass grok seat waited until
#     the watchdog's S4 restart. claude 2.1.323 drops a `Tool(*)` deny from
#     the tool list as it does the bare name. The step removes the bare
#     word an older run wrote (RETIRED_DENY in y4-claude-config.py).
#   the BOX_USER's settings.json (the human's, when it is another file):
#     ONLY permissions.defaultMode, permissions.disableAutoMode,
#     skipDangerousModePermissionPrompt, skillOverrides.auto-mode-setup and
#     env.DISABLE_AUTOUPDATER, valued from the merged fragments, plus the
#     marker env.SPOOL_INSTALL_BOX_SETTINGS=sha256=<hex of those 5>. Every
#     other key of the human's (allow lists, statusLine, theme, hooks) is
#     kept as it is; owner and mode kept, the previous file first copied to
#     settings.json.bak-spool-install-box. A file in a home closed to this
#     user (sat: 700) is retried once through `sudo -n -u BOX_USER`, every
#     step as the box user, the backup too; no sudo -> named, left alone. A
#     missing, unwritable or non-JSON file is named and left alone. Never
#     fatal.
#
# Placeholders ({{KEY}}) and where their values come from - never a literal:
#   AGENT_USER    SPOOL_AGENT_USER, else the user running install.sh
#   AGENT_HOME    that user's home (passwd)
#   BOX_USER      SPOOL_BOX_USER, else the owner of this checkout
#   BOX_HOME      that user's home (passwd)
#   TMUX_SOCKET   SPOOL_TMUX_SOCKET, else /tmp/tmux-<uid of BOX_USER>/default
#   BOX_TAG       SPOOL_BOX_TAG (env, else the spool-agent config), else <tag>
#   AGENT_CEILING SPOOL_AGENT_CEILING, else 40
#
# Settings-only mode (SPL-8965): SPOOL_INSTALL_Y4_ONLY=settings writes ONLY
#   the running agent user's ~/.claude/settings.json (HOME's: the fleet merge
#   and the retired bare deny above). CLAUDE.md is not read or written, the
#   BOX_USER's settings.json is not touched (no sudo), skills are never this
#   step's. For a box that takes a settings fix without a CLAUDE.md render.
#   DRY=1 (as the rest of y4) writes nothing and prints the one file it would
#   change and its unified diff. Unset = the full step, as before; any other
#   value refuses the step (rc 2), nothing written. Alone, as the agent user:
#     cd csi-spl-orc/src/bash/features/spool-install
#     DRY=1 SPOOL_INSTALL_Y4_ONLY=settings bash -c '. steps/y4-claude-config.sh && spool_install_claude_config'
#   then the same without DRY=1.
#
# Env: SPOOL_INSTALL_CLAUDE_CONFIG=0 skips the step;
#      SPOOL_INSTALL_SUDO overrides the sudo of that retry (tests);
#      SPOOL_INSTALL_BOX_SETTINGS_FILE overrides the BOX_USER's settings.json path
#      (tests; default BOX_HOME/.claude/settings.json). Not the marker's
#      name: Claude Code exports a settings.json env key into every process
#      it starts, so a seat carries SPOOL_INSTALL_BOX_SETTINGS=sha256=...;
#      SPOOL_INSTALL_CLAUDE_ASSETS overrides the assets dir (tests).
# Reads install.sh's DRY, FORCE_SKILLS and ROOT when set.

spool_install_claude_config() {
  [ "${SPOOL_INSTALL_CLAUDE_CONFIG:-1}" = 0 ] && return 0
  local only="${SPOOL_INSTALL_Y4_ONLY:-}"
  case "$only" in
    '' | settings) ;;
    *) echo "spool-install: claude-config: SPOOL_INSTALL_Y4_ONLY=$only: only 'settings' is known: nothing written" >&2
       return 2 ;;
  esac
  local here assets root agent_user box_user box_tag box_home
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  assets="${SPOOL_INSTALL_CLAUDE_ASSETS:-$here/../assets/claude}"
  root="${ROOT:-$(cd "$here/../../../../.." && pwd)}"
  agent_user="${SPOOL_AGENT_USER:-$(id -un)}"
  box_user="${SPOOL_BOX_USER:-$(stat -c %U "$root" 2>/dev/null || id -un)}"
  box_tag="${SPOOL_BOX_TAG:-}"
  if [ -z "$box_tag" ] && declare -F cfg_get >/dev/null; then box_tag="$(cfg_get SPOOL_BOX_TAG)"; fi
  box_home="$(getent passwd "$box_user" | cut -d: -f6)"
  python3 "$here/y4-claude-config.py" "$assets" "$HOME" "${DRY:-0}" "${FORCE_SKILLS:-0}" \
    "AGENT_USER=$agent_user" \
    "AGENT_HOME=$(getent passwd "$agent_user" | cut -d: -f6)" \
    "BOX_USER=$box_user" \
    "BOX_HOME=$box_home" \
    "BOX_SETTINGS=${SPOOL_INSTALL_BOX_SETTINGS_FILE:-${box_home:+$box_home/.claude/settings.json}}" \
    "SUDO=${SPOOL_INSTALL_SUDO:-sudo}" \
    "TMUX_SOCKET=${SPOOL_TMUX_SOCKET:-/tmp/tmux-$(id -u "$box_user" 2>/dev/null)/default}" \
    "BOX_TAG=${box_tag:-<tag>}" \
    "AGENT_CEILING=${SPOOL_AGENT_CEILING:-40}" \
    ${only:+"ONLY=$only"}
}
