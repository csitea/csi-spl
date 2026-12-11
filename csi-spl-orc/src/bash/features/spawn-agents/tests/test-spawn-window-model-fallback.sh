#!/usr/bin/env bash
# spec 184 section 11 (SPL-7759, owner 5d24fb2f; it replaces row L4, Q5 "fb"):
# a model the CLI refuses is a REFUSED start (exit 17), never a start on the
# CLI default: the line names the wanted id, the live list and the fix; it
# goes to the spawn log (stderr) and the lane journal (<id>/lifetime/
# journal.log), and raises ONE alert (SPOOL_MODEL_ALERT_CMD, a recorder here).
#   1. live list: a model the CLI's list does not hold is refused before any
#      window (dry run, a stub CLI whose --help names the aliases); an unread
#      list passes the model with one WARN;
#   2. start check: a stub launcher on a PRIVATE tmux server that quits (or
#      whose pane ends) when a model resolves is refused after ONE launch,
#      its window killed, no '<ID> <PANE>' line; CONTROL: one that does not
#      quit starts at once, no refusal, no alert.
# The stub launcher resolves the model with the real spool_agent_model from
# the env spawn-window hands the pane, as spawn-core does.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
SW="$T_SCRIPTS/spawn-window.sh"
WD="$T_TMP/plain"; mkdir -p "$WD" "$T_TMP/bin"
R="$SPOOL_ROOT"
export RETIRE_LANE=0 SPOOL_ID_REAP_H=6 SPOOL_BIN=/opt/x/spool
unset DRY_RUN SPAWN_MODEL SPAWN_MODEL_MAP SPAWN_TASK_KIND

# A claude CLI stub: --help names the aliases as claude 2.1.323 does.
cat >"$T_TMP/bin/claude" <<'EOS'
#!/usr/bin/env bash
case "${1:-}" in
  --help) printf '%s\n' "  --model <model>   Model for the current session. Provide an alias for" \
            "                    the latest model (e.g. 'opus' or 'sonnet') or a full name" ;;
  --version) echo "2.1.323 (Claude Code)" ;;
esac
EOS
chmod +x "$T_TMP/bin/claude"
export CLAUDE_BIN="$T_TMP/bin/claude"
cnf() { printf 'env:\n  box:\n    agent_model:\n      default: { claude: "%s" }\n      by_kind: {}\n' "$1" >"$T_TMP/model.yaml"; }
export SPOOL_AGENT_MODEL_CNF="$T_TMP/model.yaml"
# The dry runs plan on a private tmux server, against a stub lane map and a
# throwaway git checkout with an origin (as test-spawn-window-dry-run.sh).
t_tmux
ORC="$T_TMP/orc"; mkdir -p "$ORC"
printf '#!/usr/bin/env bash\nexit 0\n' >"$ORC/run"; chmod +x "$ORC/run"
export LANE_MAP_ORC="$ORC"
echo brief >"$T_TMP/brief.md"
git init -q --bare "$T_TMP/origin.git"
git init -q -b master "$T_TMP/repo"
git -C "$T_TMP/repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
git -C "$T_TMP/repo" remote add origin "$T_TMP/origin.git"
git -C "$T_TMP/repo" push -q origin master 2>/dev/null
printf '#!/usr/bin/env bash\ncat >>"%s"\n' "$T_TMP/alerts" >"$T_TMP/bin/alert"; chmod +x "$T_TMP/bin/alert"
export SPOOL_MODEL_ALERT_CMD="$T_TMP/bin/alert"
nalerts() { [ -s "$T_TMP/alerts" ] && wc -l <"$T_TMP/alerts" | tr -d ' ' || echo 0; }
dry() { SPAWN_DRY_RUN=1 timeout 60 bash "$SW" claude "$1" "$T_TMP/repo" "$T_TMP/brief.md" x 2>&1; }
REF_RE='claude model refused: wanted [^ ]+'

# --- 1. the live list ------------------------------------------------------------
cnf retired-x
: >"$T_TMP/alerts"
out="$(dry CLE-4801)"; rc=$?
eq "1. a model outside the live list: the spawn is refused (exit 17)" 17 "$rc"
hasnt "...nothing is launched" "PLAN launch" "$out"
eq "...one refusal line, the wanted id and the live list" 1 "$(grep -cE "claude model refused: wanted retired-x, its live list offers: opus sonnet\." <<<"$out")"
has "...it says what to do" "Fix: sign the claude CLI of the agent user in" "$out"
has "...and that the CLI default is not used" "not run on the CLI default" "$out"
eq "...a dry run raises no alert" 0 "$(nalerts)"
cnf sonnet
out="$(dry CLE-4802)"
has "1. CONTROL: a model the list holds is passed" "--model 'sonnet'" "$(grep '^PLAN launch' <<<"$out")"
eq "...and refuses nothing" 0 "$(grep -cE "$REF_RE" <<<"$out")"
cnf claude-full-name-1
out="$(dry CLE-4803)"
has "1. a full claude-* name passes on syntax alone (G8)" "--model 'claude-full-name-1'" "$(grep '^PLAN launch' <<<"$out")"
eq "...no refusal" 0 "$(grep -cE "$REF_RE" <<<"$out")"
mv "$T_TMP/bin/claude" "$T_TMP/bin/claude.off"; printf '#!/usr/bin/env bash\nexit 1\n' >"$T_TMP/bin/claude"; chmod +x "$T_TMP/bin/claude"
cnf retired-x
out="$(dry CLE-4804)"
has "1. a CLI whose list cannot be read: the model is passed" "--model 'retired-x'" "$(grep '^PLAN launch' <<<"$out")"
eq "...with one WARN that it is not checked" 1 "$(grep -cF "live model list is unread: retired-x is not checked" <<<"$out")"
mv "$T_TMP/bin/claude.off" "$T_TMP/bin/claude"

# --- 2. the start check ----------------------------------------------------------
# The stub launcher: records the model like spawn-core's _spawn_model_record,
# counts its launches, then per $T_TMP/mode: on-model = quits (the session
# ended banner, the pane kept) when a model resolved; die-on-model = its
# process ends (the pane dead) when a model resolved; always = quits anyway;
# never = draws an input box and stays.
cat >"$T_TMP/stub-launch.sh" <<EOS
#!/usr/bin/env bash
. "$T_FEAT/lib/spool-env.inc.sh"
m="\$(spool_agent_model claude 2>/dev/null)"
mkdir -p "\$SPOOL_ROOT/\$1/lifetime"; printf '%s\n' "\${m:-cli-default}" >"\$SPOOL_ROOT/\$1/lifetime/model.txt"
printf '%s %s\n' "\${m:-cli-default}" "\${SPAWN_REUSE_ID:-0}" >>"$T_TMP/launches"
case "\$(cat "$T_TMP/mode")" in
  on-model) [ -z "\$m" ] || { echo " claude session '\$1' ended. Pane kept open so the window stays"; exec sleep 600; } ;;
  die-on-model) [ -z "\$m" ] || exit 1 ;;
  always) echo " claude session '\$1' ended. Pane kept open so the window stays"; exec sleep 600 ;;
esac
printf '%s\n' '────────' '❯ ' '────────'; exec sleep 600
EOS
L="$(readlink -f "$T_SCRIPTS")/spawn-claude.sh"
REAL_TMUX="$(command -v tmux)"
# tmux shim: new-window and respawn-pane run the stub in place of the launcher.
cat >"$T_TMP/bin/tmux" <<EOS
#!/usr/bin/env bash
case " \$* " in
  *" new-window "*|*" respawn-pane "*) c="\${@: -1}"; p='$L' r='$T_TMP/stub-launch.sh'; set -- "\${@:1:\$#-1}" "\${c//"\$p"/"\$r"}" ;;
esac
exec "$REAL_TMUX" "\$@"
EOS
chmod +x "$T_TMP/bin/tmux"
sw() { : >"$T_TMP/launches"; PATH="$T_TMP/bin:$PATH" SPAWN_START_CHECK=1 SPAWN_START_CHECK_WAIT=10 START_CHECK_POLL=0.2 bash "$SW" claude "$1" "$WD" 2>&1; }
echo on-model >"$T_TMP/mode"; cnf sonnet; : >"$T_TMP/alerts"
out="$(sw CLE-4811)"; rc=$?
eq "2. a CLI that quits on --model: the start is refused (exit 17)" 17 "$rc"
eq "...after ONE launch, none on the CLI default" "sonnet 0" "$(paste -sd'|' "$T_TMP/launches")"
eq "...one refusal in the spawn log" 1 "$(grep -cE "claude model refused: wanted sonnet, the CLI quit at start" <<<"$out")"
eq "...one line in the lane journal" 1 "$(grep -cE "$REF_RE" "$R/CLE-4811/lifetime/journal.log" 2>/dev/null)"
eq "...one alert" 1 "$(nalerts)"
check "...no '<ID> <PANE>' line" bash -c '! grep -qE "^CLE-4811 %[0-9]+$" <<<"$1"' _ "$out"
check "...its window is gone" bash -c '! "$1" -S "$2" list-windows -a -F "#{window_name}" 2>/dev/null | grep -q CLE-4811' _ "$REAL_TMUX" "${SPOOL_TMUX_SOCKET:-}"

echo die-on-model >"$T_TMP/mode"; : >"$T_TMP/alerts"
out="$(sw CLE-4815)"; rc=$?
eq "2. a pane that ends on --model (start check rc 5): refused, exit 17" 17 "$rc"
eq "...one launch" "sonnet 0" "$(paste -sd'|' "$T_TMP/launches")"
eq "...one refusal" 1 "$(grep -cE "$REF_RE" <<<"$out")"
eq "...one alert" 1 "$(nalerts)"

echo always >"$T_TMP/mode"; cnf ""
out="$(sw CLE-4813)"; rc=$?
eq "2. no model set and the CLI quits: no relaunch" "cli-default 0" "$(paste -sd'|' "$T_TMP/launches")"
eq "...a failed start (exit 11)" 11 "$rc"
eq "...no refusal" 0 "$(grep -cE "$REF_RE" <<<"$out")"

echo never >"$T_TMP/mode"; cnf sonnet; : >"$T_TMP/alerts"
out="$(sw CLE-4814)"; rc=$?
eq "2. CONTROL: a CLI that does not quit starts at once (exit 0)" 0 "$rc"
eq "...no relaunch: one launch, on the model" "sonnet 0" "$(paste -sd'|' "$T_TMP/launches")"
eq "...no refusal in the spawn log" 0 "$(grep -cE "$REF_RE" <<<"$out")"
eq "...no alert" 0 "$(nalerts)"
check "...no lane journal line" test ! -e "$R/CLE-4814/lifetime/journal.log"
eq "...lifetime/model.txt keeps the model" sonnet "$(cat "$R/CLE-4814/lifetime/model.txt" 2>/dev/null)"

t_done
