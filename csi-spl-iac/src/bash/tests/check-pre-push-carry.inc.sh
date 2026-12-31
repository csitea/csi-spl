#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the fixture of the carried-verdict tests (check-pre-push-carry.tst.sh,
#          check-pre-push-carry-share.tst.sh): a throwaway repo with a trunk
#          and a lane, a private copy of the gate, and stub parts that count
#          their runs. Sourced, never run alone.
#------------------------------------------------------------------------------
unset PRE_PUSH_NO_CACHE PRE_PUSH_MODE PRE_PUSH_SKIP_PASSED PRE_PUSH_ONLY PRE_PUSH_LINT PRE_PUSH_LINT_ONLY PRE_PUSH_CROSS PRE_PUSH_E2E PRE_PUSH_FEATURES 2>/dev/null || true
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
unset PRE_PUSH_REF PRE_PUSH_REVIEW_PARTS PRE_PUSH_CARRY PRE_PUSH_CARRY_PARTS PRE_PUSH_CARRY_SHARE PRE_PUSH_CARRY_REMOTE PRE_PUSH_CARRY_BOX PRE_PUSH_TIER 2>/dev/null || true
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
RUN_DIR=$(cd "$TEST_DIR/../run" && pwd)

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
eq() { [ "$2" = "$3" ] && pass "$1" || fail "$1" "want '$2' got '$3'"; }

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT

# A private copy of the gate's code, so case 8 can change it.
GD="$ROOT/gate"; mkdir -p "$GD"
cp "$RUN_DIR"/check-pre-push*.func.sh "$RUN_DIR/check-release-note.func.sh" "$GD/"
FUNC="$GD/check-pre-push.func.sh"
R="$ROOT/repo"; LOG="$ROOT/pp.log"; CACHE="$ROOT/parts.green"; RUNS="$ROOT/runs"
O=csi-spl-orc/src/bash

# A fresh repo: trunk holds an orc lib, its test, a helper, a feature; the lane
# changes the lib (case 11: the feature's script).
fresh() {  # [lib|feat]
  rm -rf "$R" "$CACHE" "$CACHE.carry"; : >"$RUNS"
  git init -q -b trunk "$R"
  mkdir -p "$R/$O/run" "$R/$O/tests" "$R/$O/features/f1/tests" "$R/$O/features/f1/scripts" "$R/csi-spl-doc"
  printf 'good\n' >"$R/csi-spl-orc/flag"
  printf 'spl_carry_lib_fn() {\n  echo one\n}\n\n\n\n\nspl_carry_lib_two() {\n  echo two\n}\n' >"$R/$O/run/carry-lib.func.sh"
  printf 'echo carry-lib.func.sh\n' >"$R/$O/tests/carry-lib.tst.sh"
  printf 'echo other\n' >"$R/$O/run/carry-other.sh"
  printf 'wait_x() { :; }\n' >"$R/$O/tests/helper.inc.sh"
  printf 'echo f1\n' >"$R/$O/features/f1/scripts/f1-tool.sh"
  printf 'echo f1-tool.sh\n' >"$R/$O/features/f1/tests/test-f1.sh"
  printf 'f1\n' >"$R/$O/features/ci-serial.txt"
  printf 'doc\n' >"$R/csi-spl-doc/a.md"
  git -C "$R" add -A; git -C "$R" commit -qm seed; git -C "$R" checkout -q -b lane
  if [ "${1:-lib}" = feat ]; then echo 'echo f1b' >>"$R/$O/features/f1/scripts/f1-tool.sh"
  else sed -i 's/echo one/echo ONE/' "$R/$O/run/carry-lib.func.sh"; fi
  git -C "$R" add -A; git -C "$R" commit -qm "lane: change"
}
# A trunk commit, then the lane rebased onto it (as the land does).
trunk() {  # <path> <line>
  git -C "$R" checkout -q trunk
  mkdir -p "$(dirname "$R/$1")"; printf '%s\n' "$2" >>"$R/$1"
  git -C "$R" add -A; git -C "$R" commit -qm "trunk: $1"
  git -C "$R" checkout -q lane; git -C "$R" rebase -q trunk >/dev/null 2>&1 || fail "rebase onto trunk ($1)"
}

# One gate run in a fresh shell (as ./run does). Stubs: orc and orc-features
# count runs and pass iff the flag is good; no lint parts, no tool preflight,
# no gate slot.
gate() {  # [env...] -> rc; this run's verdict lines in $LOG
  : >"$LOG"
  ( env PRE_PUSH_SLOT_PARTS= SPL_GATE_SLOTS=0 "$@" PRE_PUSH_TREE="$R" PRE_PUSH_BASE=trunk PRE_PUSH_LOG="$LOG" \
      PRE_PUSH_CACHE="$CACHE" PRE_PUSH_PASS="$ROOT/tree.pass" PRE_PUSH_EXTRA_PATH='' RUNS="$RUNS" \
      bash -c '. "$0"
        do_log() { :; }
        do_check_dist_hygiene() { :; }
        _pp_missing_tools() { :; }; _ppl_plan() { _PPL_SELECTED=""; }; _ppl_typos() { :; }; _pp_release_note() { :; }
        _pp_part_orc() { echo orc >>"$RUNS"; grep -q good "$1/csi-spl-orc/flag"; }
        _pp_part_orc_features() { echo orc-features >>"$RUNS"; grep -q good "$1/csi-spl-orc/flag"; }
        _pp_part_api() { echo api >>"$RUNS"; }
        _pp_part_api_pg() { echo api-pg >>"$RUNS"; }
        _pp_part_wui() { echo wui >>"$RUNS"; }
        _pp_part_wui_e2e() { echo wui-e2e >>"$RUNS"; }
        [[ -z "${E2E_STUB:-}" ]] || _ppe_parts() { parts+=" wui-e2e"; }
        # case 14: CARRY_GIT_FAIL=diff|log|keys makes the carry check'"'"'s git calls fail
        git() {
          local a="$*"
          case "${CARRY_GIT_FAIL:-}" in
            diff) [[ "$a" == *"diff --name-only --no-renames"* && "$a" != *...* ]] && return 128 ;;
            log)  [[ "$a" == *"log --no-merges --format= --name-only"* ]] && return 128 ;;
            keys) [[ "$a" == *"diff --name-only --no-renames"* && "$a" != *...* && "$a" != *" -- "* ]] && return 128 ;;
          esac
          command git "$@"
        }
        do_check_pre_push' "$FUNC" ) >/dev/null 2>&1
}
review() { gate PRE_PUSH_REF=review PRE_PUSH_REVIEW_PARTS="hygiene orc orc-features"; }
land() { gate PRE_PUSH_REF=master "$@"; }
runs() { grep -cx "${1:-orc}" "$RUNS" 2>/dev/null; }
verdict() { awk -v p=orc '$3 == "PART" && $4 == p { print $5; exit }' "$LOG"; }
carried() { grep -qE " PART ${1:-orc} PASS-cached 0s .* carry=[0-9a-f]{12} base=[0-9a-f]{12}" "$LOG" && echo yes || echo no; }
why() { sed -nE "s/.* PART ${1:-orc} no-carry: (.*) tree=.*/\1/p" "$LOG"; }
