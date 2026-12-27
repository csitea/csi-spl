#!/bin/bash
#------------------------------------------------------------------------------
# @description The pre-push part `wui-e2e` (spec 133 action 7, L6): the browser
# @description e2e files a WUI change touches, run before the push against a
# @description generated mock bundle, under a time cap. Before it, a WUI
# @description change met its e2e only in CI, minutes after it had landed.
# @description THE MAP (change -> tests/e2e/*.test.mjs), read from the tree so
# @description it cannot go stale:
# @description   an edited e2e test           itself (score 100)
# @description   an edited tests/e2e helper   the tests that name its file
# @description   a WUI source file            the tests that name a testid it
# @description                                declares (data-testid="x",
# @description                                data-test="x", a testid prop, or
# @description                                the static prefix of a bound one:
# @description                                'pane-divider-'), weight 9 (a page:
# @description                                also its route); then the same for
# @description                                the files that use it (its exported
# @description                                names, its component name), weight
# @description                                3, and their users, weight 1
# @description   the shell (a layout,         also the data-* state attributes
# @description   app.vue, main.css)           it names, two words or more
# @description                                (data-mobile-level), weight 9: the
# @description                                phone tests select by them (SPL-4139)
# @description Never a ci-skip.txt file or a *.proof.mjs. First the best test of
# @description each changed source file (so one cannot starve another), then
# @description the direct tests (the score from weight-9 keys and the edited
# @description tests, SPL-3190),
# @description then the score, the CI weight (e2e-shard-weights.txt) as the
# @description tie-break;
# @description taken in that order while the summed CI seconds fit
# @description PRE_PUSH_E2E_BUDGET, a file that does not fit skipped for the
# @description next, under the hard count PRE_PUSH_E2E_MAX (the top file always
# @description runs). What is cut is printed with what cut it, cap or budget:
# @description CI still runs every file.
# @description THE RUN: the mock bundle (as wf 10 builds it) is cached by the
# @description WUI tree without e2e/bench contents, so an e2e-only edit and a
# @description rebase over non-WUI commits reuse it; the files run through
# @description csi-spl-orc's wui-e2e-mock-serve.sh, as wf 10 runs them. The
# @description whole part runs under _pp_budget: PRE_PUSH_E2E_TIMEOUT, else
# @description PRE_PUSH_PART_TIMEOUT, else cnf row wui_e2e_<tier> (SPL-5238, SPL-5574). The cache keeps the
# @description newest 3 bundles; a run holds its bundle (a shared flock on
# @description <cache>/.locks/<key>) until it ends, and the prune skips a held one.
# @param PRE_PUSH_E2E (optional) - 0 = never select the part, default 1
# @param PRE_PUSH_E2E_MAX (optional) - most files run, default 35 (_ppe_cap)
# @param PRE_PUSH_E2E_BUDGET (optional) - CI seconds the files may sum to, default 240
# @param PRE_PUSH_E2E_TIMEOUT (optional) - seconds for the whole part; wins over PRE_PUSH_PART_TIMEOUT, default cnf row wui_e2e_<tier>
# @param PRE_PUSH_E2E_BUNDLES (optional) - bundle cache dir, default ~/.cache/csi-spl/wui-e2e-bundle
# @param PRE_PUSH_E2E_GENERATE (optional) - the build command (tests), default the mock generate
# @param PRE_PUSH_E2E_RUNNER (optional) - the run command (tests), default mock-serve + run-e2e-tests.mjs
# @example WUI_E2E_CHANGED="csi-spl-wui/src/components/Foo.vue" ./run -a do_check_pre_push_e2e
# @example WUI_E2E_RANGE=origin/master..HEAD ./run -a do_check_pre_push_e2e
#------------------------------------------------------------------------------

# do_check_pre_push_e2e - print the e2e files a change selects, "<file> <score>
# <ci secs>" per line, then one "CUT ... cap|budget" line per file left out. The
# change: WUI_E2E_CHANGED (paths, space or newline separated) or the files of
# WUI_E2E_RANGE (a git range), in PRE_PUSH_TREE (default the checkout).
do_check_pre_push_e2e() {
  local tree="${PRE_PUSH_TREE:-$(git rev-parse --show-toplevel 2>/dev/null)}" changed
  if [[ -n "${WUI_E2E_RANGE:-}" ]]; then
    changed="$(git -C "$tree" diff --name-only "$WUI_E2E_RANGE" 2>/dev/null)" \
      || { do_log "FATAL wui-e2e: cannot diff $WUI_E2E_RANGE"; return 1; }
  else
    changed="$(tr ' ' '\n' <<<"${WUI_E2E_CHANGED:-}")"
  fi
  _ppe_select "$tree" "$changed"
}

# _ppe_select <tree> <changed-list> - the selection (see do_check_pre_push_e2e).
_ppe_select() {
  local tree="$1" changed="$2" wui="$1/csi-spl-wui"
  [[ -d "$wui/tests/e2e" ]] || return 0
  local tmp; tmp="$(mktemp -d "${TMPDIR:-/tmp}/csi-spl-ppe.XXXXXX")" || return 1
  _ppe_candidates "$wui" >"$tmp/cand"
  : >"$tmp/keys"; : >"$tmp/direct"; : >"$tmp/first"; : >"$tmp/edited"
  local f rel i=0
  while IFS= read -r f; do
    [[ "$f" == csi-spl-wui/* ]] || continue
    rel="${f#csi-spl-wui/}"
    case "$rel" in
      tests/e2e/*.test.mjs) grep -qxF "$rel" "$tmp/cand" && printf '%s\t100\n' "$rel" | tee -a "$tmp/edited" >>"$tmp/direct" ;;
      tests/e2e/*.proof.mjs|tests/e2e/ci-skip.txt) ;;
      tests/e2e/*)
        [[ -e "$wui/$rel" ]] || continue
        local base="${rel##*/}"
        local -a cand; mapfile -t cand <"$tmp/cand"
        while IFS= read -r t; do printf '%s\t50\n' "$t" >>"$tmp/direct"; done < <(
          cd "$wui" && grep -lF -- "$base" "${cand[@]}" 2>/dev/null) ;;
      src/*.vue|src/*.ts|src/*.js|src/*.mjs|src/*.tsx|src/*.css)
        [[ "$rel" == src/node/* || "$rel" == src/python/* || "$rel" == src/docker/* || "$rel" == *.d.ts ]] && continue
        [[ -e "$wui/$rel" ]] || continue
        i=$((i + 1)); mkdir "$tmp/f$i"; cp "$tmp/cand" "$tmp/f$i/cand"; : >"$tmp/f$i/direct"
        _ppe_closure "$wui" "$rel" | tee "$tmp/f$i/keys" >>"$tmp/keys"
        _ppe_score "$wui" "$tmp/f$i" | sort -t$'\t' -k3,3nr -k2,2nr -k1,1 | awk -F'\t' 'NR == 1 { print $1 }' >>"$tmp/first" ;;
    esac
  done <<<"$changed"
  _ppe_score "$wui" "$tmp" |
    awk -F'\t' -v ff="$tmp/first" -v ef="$tmp/edited" '
      BEGIN { while ((getline l < ff) > 0) p[l] = 1; while ((getline l < ef) > 0) { split(l, a, "\t"); p[a[1]] = 2 } }
      { print $0 "\t" (p[$1] + 0) }' |
    _ppe_cap "$wui"
  rm -rf "$tmp"
}

# _ppe_candidates <wui> - the tests the CI suite runs: tests/e2e/*.test.mjs
# minus the files ci-skip.txt names.
_ppe_candidates() {
  local skip="$1/tests/e2e/ci-skip.txt"
  ( cd "$1" && ls tests/e2e/*.test.mjs 2>/dev/null ) | while IFS= read -r t; do
    [[ -f "$skip" ]] && grep -qE "^${t##*/}([[:space:]]|$)" "$skip" && continue
    echo "$t"
  done
}

# _ppe_keys <wui> <rel> - the testids a source file declares (data-testid,
# a testid prop, data-test): "x" exact, or "x-" for the static prefix of a
# bound one. At least 4 characters. For the shell (a layout, app.vue,
# main.css) also its data-* state attributes of two words or more
# (data-mobile-level, not data-state): the tests of the shell's states select
# by them (ci-panel-20261028 3.4, SPL-4139).
_ppe_keys() {
  {
    grep -oE "(data-test|[Tt]est[Ii]d)[\"']?[[:space:]]*[=:][[:space:]]*\"?['\`\"][a-z0-9][a-z0-9-]{3,}" "$1/$2" 2>/dev/null |
      sed -E "s/.*['\`\"]([a-z0-9-]+)$/\1/"
    [[ "$2" == src/layouts/* || "$2" == src/app.vue || "$2" == src/assets/css/main.css ]] &&
      grep -oE "data-[a-z]+(-[a-z0-9]+)+" "$1/$2" 2>/dev/null | grep -vE '^data-(v|test)-'
  } | sort -u
}

# _ppe_names <wui> <rel> - the names other files use a source file by: its
# exported names (5+ chars), and for a .vue its component name, bare and
# prefixed by its directories under components/ (Nuxt's auto-import name).
# A page, a layout and the app shell are used by no name: nothing.
_ppe_names() {
  local wui="$1" rel="$2" b
  [[ "$rel" == src/pages/* || "$rel" == src/layouts/* || "$rel" == src/app.vue || "$rel" == src/error.vue ]] && return 0
  grep -oE 'export (default )?(async )?(function|const|let|class) [A-Za-z_][A-Za-z0-9_]{4,}' "$wui/$rel" 2>/dev/null |
    awk '{ print $NF }'
  grep -oE "defineStore\\(['\"][A-Za-z0-9_-]{3,}" "$wui/$rel" 2>/dev/null | sed -E "s/.*['\"]//"
  if [[ "$rel" == *.vue ]]; then
    b="${rel##*/}"; b="${b%.vue}"; echo "$b"
    if [[ "$rel" == src/components/*/* ]]; then
      local d="${rel#src/components/}"; d="${d%/*}"
      echo "$(sed -E 's#(^|/)([a-z])#\U\2#g; s#-([a-z])#\U\1#g' <<<"$d")$b"
    fi
  fi
  return 0
}

# _ppe_closure <wui> <rel> - "<key>\t<weight>": the file's own testids and,
# for a page, its route (weight 9), the testids of the files that use it (3),
# and of their users (1). The layouts and the app shell render every page, so
# they are no "user": through them a util would select the whole suite. At
# most 40 files per level.
_ppe_closure() {
  local wui="$1" rel="$2" lvl next names f d=0 r
  local -a wt=(9 3 1)
  local -A seen=(["$rel"]=1)
  if [[ "$rel" == src/pages/* ]]; then
    r="/${rel#src/pages/}"; r="${r%.vue}"; r="${r%/index}"; r="${r%%/[[]*}"
    [[ "${#r}" -ge 4 ]] && printf '%s\t9\n' "$r"
  fi
  lvl="$rel"
  while [[ -n "$lvl" && "$d" -lt 3 ]]; do
    next=""
    while IFS= read -r f; do
      [[ -n "$f" ]] || continue
      _ppe_keys "$wui" "$f" | sed "s/\$/\t${wt[$d]}/"
      names="$(_ppe_names "$wui" "$f" | sort -u | grep -E '.{5,}')" || continue
      while IFS= read -r u; do
        [[ -n "${seen[$u]:-}" ]] && continue
        seen["$u"]=1; next+="$u"$'\n'
      done < <(cd "$wui" && grep -rlwF -f <(printf '%s\n' "$names") --include='*.vue' --include='*.ts' --include='*.js' --include='*.mjs' \
                 src 2>/dev/null | grep -vE '^src/(node|python|docker|layouts)/|^src/(app|error)\.vue$|\.d\.ts$' | sort | sed -n '1,40p')
    done <<<"$lvl"
    lvl="$next"; d=$((d + 1))
  done
}

# _ppe_score <wui> <tmp> - "<test>\t<score>\t<direct>": the direct hits, plus
# per test the sum of the best weight of each distinct key it names; <direct>
# sums only the changed files' own keys and routes (weight 9) and the direct
# hits, so _ppe_cap keeps a component's covering tests first (SPL-3190).
_ppe_score() {
  local wui="$1" tmp="$2"
  if [[ -s "$tmp/keys" ]]; then
    sort -t$'\t' -k1,1 -k2,2nr "$tmp/keys" | awk -F'\t' '!s[$1]++' >"$tmp/kbest"
    # exact keys end at a non-testid character; a prefix key ("x-") need not
    awk -F'\t' '{ print ($1 ~ /-$/) ? $1 : $1 "([^a-z0-9/-]|$)" }' "$tmp/kbest" >"$tmp/pat"
    local -a cand; mapfile -t cand <"$tmp/cand"
    ( cd "$wui" && grep -oE -f "$tmp/pat" "${cand[@]}" 2>/dev/null ) |
      awk -F'\t' -v kb="$tmp/kbest" '
        BEGIN { while ((getline l < kb) > 0) { split(l, a, "\t"); w[a[1]] = a[2] } }
        { i = index($0, ":"); t = substr($0, 1, i - 1); m = substr($0, i + 1)
          sub(/[^a-z0-9\/-]$/, "", m)
          if (!(m in w)) { for (k in w) if (k ~ /-$/ && index(m, k) == 1) { m = k; break } }
          if ((m in w) && !seen[t SUBSEP m]++) { sc[t] += w[m]; if (w[m] >= 9) dc[t] += w[m] } }
        END { for (t in sc) print t "\t" sc[t] "\t" (dc[t] + 0) }' >>"$tmp/direct"
  fi
  awk -F'\t' '{ d = (NF > 2) ? $3 : $2; if ($2 > s[$1]) s[$1] = $2; if (d > dd[$1]) dd[$1] = d }
    END { for (t in s) print t "\t" s[t] "\t" (dd[t] + 0) }' "$tmp/direct"
}

# _ppe_cap <wui> - stdin "<test>\t<score>\t<direct>\t<pin>" -> the files that
# fit: the pinned ones first (an edited test 2, then each changed source
# file's best test 1, so one component cannot starve another's), then the highest direct score, then the
# score, "<test> <score> <ci secs>",
# then "CUT <test> <score> <ci secs> <cap|budget>" per file left out, the
# reason being what cut it. The CI weight of a file with no line is the median.
# The budget is filled: a file that does not fit is skipped for the next one.
# The hard cap, 35 files, is the budget over the wall time of one extra
# file on a warm mock bundle, the worst of n=3 on the first box (SPL-6271:
# 3.3, 3.8, 6.8 s at load 11..31 on 16 cores; 240 / 6.8 = 35): 35 files that
# cost CI 1 s each still spend no more than the budget's worth of wall time
# on their start-up alone. The old cap, 6, cut box-seat-counts.test.mjs at
# 133 of 240 s (SPL-6239 T9).
_ppe_cap() {
  local wts="$1/src/node/test/e2e-shard-weights.txt"
  awk -F'\t' -v wf="$wts" '
    BEGIN { n = 0
      while ((getline l < wf) > 0) { sub(/#.*/, "", l); if (split(l, a, " ") == 2) { w[a[1]] = a[2]; v[++n] = a[2] } }
      for (i = 1; i <= n; i++) for (j = i + 1; j <= n; j++) if (v[j] < v[i]) { x = v[i]; v[i] = v[j]; v[j] = x }
      med = n ? v[int((n + 1) / 2)] : 30 }
    { print ($4 + 0) "\t" ($3 + 0) "\t" $2 "\t" (($1 in w) ? w[$1] : med) "\t" $1 }' |
    sort -t$'\t' -k1,1nr -k2,2nr -k3,3nr -k4,4n -k5,5 |
    awk -F'\t' -v max="${PRE_PUSH_E2E_MAX:-35}" -v budget="${PRE_PUSH_E2E_BUDGET:-240}" '
      { if (k == 0 || (k < max && sum + $4 <= budget)) { print $5 " " $3 " " $4; k++; sum += $4 }
        else print "CUT " $5 " " $3 " " $4 " " ((k >= max) ? "cap" : "budget") }'
}

# The files this push selects, set by _ppe_plan for the part to run (the part
# runs in this shell, and the baseline re-run reads the same list).
_PPE_FILES=""

# _ppe_plan <changed-list> <tree> - 0 when the part is selected (sets
# _PPE_FILES and prints what the cap left out).
_ppe_plan() {
  _PPE_FILES=""
  [[ "${PRE_PUSH_E2E:-1}" == 1 ]] || return 1
  grep -q '^csi-spl-wui/' <<<"$1" || return 1
  local sel; sel="$(_ppe_select "$2" "$1")"
  _PPE_FILES="$(grep -v '^CUT ' <<<"$sel" | cut -d' ' -f1)"
  _PPE_CUT="$(grep '^CUT ' <<<"$sel" | cut -d' ' -f2)"
  [[ -n "$_PPE_FILES" ]]
}

# _ppe_parts <changed-list> <tree> - do_check_pre_push's `parts` gets
# wui-e2e only when the change maps to an e2e file, FULL mode too: the map
# needs a change, and CI runs every file anyway.
_ppe_parts() {
  _ppe_keep_heal "$2/csi-spl-wui"
  parts="${parts/ wui-e2e/}"
  _ppe_plan "$1" "$2" && parts+=" wui-e2e"
  return 0
}

# _ppe_keep_heal <wui> - the part moves .output to .output.ppe-keep and puts
# it back in its inner shell's EXIT trap, which a SIGKILL (timeout -k 10,
# do_stop_pre_push) skips (SPL-3090). Left behind, the keep fails the next
# gate's other parts. So, at plan time and again before the part moves
# .output: finish that trap (the bundle symlink goes), then the keep goes
# back to .output, or is removed when a .output is there. One line when it acts.
_ppe_keep_heal() {
  local w="$1"
  [[ -e "$w/.output.ppe-keep" ]] || return 0
  if [[ -L "$w/.output/public" ]]; then rm -f "$w/.output/public"; rmdir "$w/.output" 2>/dev/null || true; fi
  if [[ -e "$w/.output" ]]; then
    echo "wui-e2e: removed a stale .output.ppe-keep (a .output is there)"; rm -rf "$w/.output.ppe-keep"
  else
    echo "wui-e2e: restored .output from a stale .output.ppe-keep"; mv "$w/.output.ppe-keep" "$w/.output"
  fi
  return 0
}

# _ppe_bundle_key <tree> - the bundle's cache key: the WUI tree without
# e2e/bench contents (_pp_wui_tree_id), the node version and the stamp
# marker (bundles cached before the stamp carry no commit); empty when a
# WUI input is dirty (then HEAD is not what would be built).
_ppe_bundle_key() {
  local dirty
  dirty="$(git -C "$1" status --porcelain -- csi-spl-wui 2>/dev/null | awk '{ print $NF }' |
           grep -vE '^csi-spl-wui/tests/(e2e|bench)/' | grep -vE '^csi-spl-wui/(\.output|\.nuxt|node_modules)')"
  [[ -z "$dirty" ]] || return 0
  printf '%s' "$(_pp_wui_tree_id "$1") $(node -v 2>/dev/null) stamped" | sha1sum | cut -c1-40
}

# _ppe_generate - the mock bundle, as wf 10's wui-generate job builds it.
# wf 10 stamps it with GITHUB_SHA; here HEAD does (build-watch.test.mjs needs
# a 40-hex window.__BUILD__.commit, else it fails on every tree).
_ppe_generate() {
  NUXT_PUBLIC_BUILD_COMMIT="$(git rev-parse HEAD 2>/dev/null)" \
  NUXT_PUBLIC_USE_MOCK=1 NUXT_PUBLIC_DEFAULT_LOCALE=en WUI_TEST_PAGES=1 \
  NUXT_PUBLIC_REPO_WEB_URL="https://git.example.org/acme/spool" NUXT_PUBLIC_REPO_COMMIT_PATH="/commit/" \
  NUXT_PUBLIC_REPO_CLONE_URL="https://git.example.org/acme/spool" NUXT_PUBLIC_REPO_HELP_PATH="/blob/master/csi-spl-doc/doc/help/" \
    "$(_pp_pnpm)" run generate
}

# _ppe_budget_margin <report> <budgets> - refuse a bundle this box reads within
# 0.3 KB under ci_initial_gzip_kb. Not a ceiling edit: CI's ceiling stays, this
# only stops a tree that passes here and reddens trunk. CI read 155.1 on a source
# this box read 154.8 (n=1, SPL-4978), so a reading of 154.8 is refused and 154.7
# passes. Tenths, as perf-budget.py rounds them.
_ppe_budget_margin() {
  python3 - "$1" "$2" <<'PY'
import json
import sys

MARGIN_TENTHS = 3
with open(sys.argv[1], encoding="utf-8") as f:
    got = json.load(f)["metrics"]["ci_initial_gzip_kb"]
with open(sys.argv[2], encoding="utf-8") as f:
    cap = json.load(f)["ceilings"]["ci_initial_gzip_kb"]
if round(got * 10) + MARGIN_TENTHS > round(cap * 10):
    print(f"FAIL ci_initial_gzip_kb {got:g} is within the local margin {MARGIN_TENTHS / 10:g} of the ceiling {cap:g}: CI reads above this box")
    sys.exit(1)
PY
}

# _ppe_budget <tree> <public> <report> - wf 10's perf-budget.py bundle check,
# then the local margin, on the bundle at <public>.
_ppe_budget() {
  local budgets="$1/csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json"
  python3 "$1/csi-spl-orc/src/bash/scripts/perf-budget.py" bundle --pub "$2" --budgets "$budgets" --out "$3" ||
    { echo "FAIL: wui-e2e: the bundle is over perf-budgets.json (wf 10 measures the same)"; return 1; }
  _ppe_budget_margin "$3" "$budgets" ||
    { echo "FAIL: wui-e2e: the bundle is inside the local margin under perf-budgets.json"; return 1; }
}

# _ppe_tree_lock <wui> - an exclusive flock on <git dir>/ppe-tree.lock, held
# by the calling shell until it exits (fd in _PPE_TREE_FD): two runs in one
# tree use the same .output, so they go one at a time (SPL-5347). Two builds at
# once wrote into one .output; a run that re-used the bundle the other built
# lost its .output/public to the other's EXIT trap. The second waits, then
# finds the first's bundle in the cache if it passed. The git dir is per
# worktree. Run the build and the runner with {_PPE_TREE_FD}>&-: a child left
# behind (a Chrome past the timeout) then cannot hold the lock. No git dir, or
# one it cannot write: no lock (the fd is /dev/null), as before.
_ppe_tree_lock() {
  local gd
  if gd="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)" && exec {_PPE_TREE_FD}>>"$gd/ppe-tree.lock"; then
    flock -n -x "$_PPE_TREE_FD" ||
      { echo "wui-e2e: another run uses this tree, waiting for it (the wait counts against this part's timeout)"; flock -x "$_PPE_TREE_FD"; }
  else
    exec {_PPE_TREE_FD}</dev/null
  fi 2>/dev/null
}

# _ppe_bundle_hold <dir> - hold the bundle <dir> for the rest of the calling
# shell: a shared flock on <cache>/.locks/<key>, on an fd the shell keeps open
# until it exits, so its children (the runner, Chrome) hold it too and a
# SIGKILL drops it. The lock lives outside <dir>: a prune's rm -rf of <dir>
# never unlinks the lock a run is about to take (SPL-4351 R7 W1). Fails, the
# fd closed, unless the lock is still the file at its path and <dir> still has
# its index.html (a prune won the race); else touches <dir>, so a re-used
# bundle counts as the newest.
_ppe_bundle_hold() {
  local fd lock="${1%/*}/.locks/${1##*/}"
  mkdir -p "${lock%/*}" && exec {fd}>>"$lock" || return 1
  if flock -s -w 30 "$fd" && [[ /proc/self/fd/$fd -ef "$lock" && -f "$1/public/index.html" ]]; then
    touch "$1"
  else
    exec {fd}>&-; return 1
  fi
}

# _ppe_bundle_prune <cache> - the newest 3 bundles only (~4 MB each); one that
# a live run holds (_ppe_bundle_hold) stays, whatever its age (SPL-4351: a
# re-used bundle went under a run that still served it, every page 404). The
# dir goes first, then its lock, both under the exclusive lock: a run waiting
# on it then finds no index.html, and one that opens the path afresh finds no
# dir either.
_ppe_bundle_prune() {
  local d
  mkdir -p "$1/.locks" || return 0
  # shellcheck disable=SC2012 # by mtime; the dirs are 40-hex keys
  ls -1dt "$1"/*/ 2>/dev/null | tail -n +4 | while IFS= read -r d; do
    _ppe_bundle_drop "${d%/}" || true
  done
}

# _ppe_bundle_drop <dir> - remove the bundle <dir>, then its lock, under the
# exclusive lock (see _ppe_bundle_prune); rc 1 and one line when a run holds it.
_ppe_bundle_drop() {
  local lock="${1%/*}/.locks/${1##*/}"
  mkdir -p "${lock%/*}" || return 1
  # shellcheck disable=SC2094 # the lock is removed while held, on purpose (see above)
  ( flock -n -x 9 || { echo "wui-e2e: kept $1: a run holds it"; exit 1; }; rm -rf "$1"; rm -f "$lock" ) 9>>"$lock"
}

# _ppe_bundle_reuse <tree> <cache> <key> <report> - rc 0 when the cached bundle
# passes the budget and this run holds it. A cached bundle that fails the
# budget (cached before SPL-5347, or the budgets moved) is dropped, so this
# run builds a fresh one: re-used, the hold made it the newest and the prune
# never dropped it. Its FAIL lines print prefixed: the verdict is the build's.
# rc 2 when a run holds it and it stays: build, but do not cache.
_ppe_bundle_reuse() {
  local dir="$2/$3" out
  [[ -n "$3" && -f "$dir/public/index.html" ]] || return 1
  if out="$(_ppe_budget "$1" "$dir/public" "$4")"; then
    echo "$out"; _ppe_bundle_hold "$dir"; return
  fi
  sed 's/^/wui-e2e: the cached bundle: /' <<<"$out"
  echo "wui-e2e: the cached bundle ($2/${3:0:12}) fails the budget: dropped, building a fresh one"
  _ppe_bundle_drop "$dir" || return 2
  return 1
}

# _pp_part_wui_e2e <tree> - build or reuse the bundle, run the files.
# Only the selected files on <tree> run: the baseline re-run (_pp_run, on the
# base ref) gets the push's list, and a file the push adds is not there. The
# runner dies "file(s) not found" on one before it runs any, so the base
# signature was empty and a red trunk shares read NEW (SPL-5345). A left-out
# file has no baseline: if it fails on the push's tree it stays NEW. None
# left: rc 1, the verdict it got before.
_pp_part_wui_e2e() {
  local tree="$1"
  [[ -n "$_PPE_FILES" ]] || { echo "wui-e2e: no e2e file maps to this change"; return 0; }
  local files="" t missing=""
  for t in $_PPE_FILES; do
    if [[ -f "$tree/csi-spl-wui/$t" ]]; then files+="${files:+ }$t"; else missing+=" $t"; fi
  done
  [[ -z "$missing" ]] || echo "INFO wui-e2e: not on this tree, left out of this run (new in the push, no baseline):$missing"
  [[ -n "$files" ]] || { echo "wui-e2e: no selected e2e file is on this tree, nothing to run"; return 1; }
  echo "wui-e2e: runs $(wc -w <<<"$files") file(s): $files"
  [[ -n "${_PPE_CUT:-}" ]] && echo "wui-e2e: left to CI by the cap or the budget (PRE_PUSH_E2E_MAX / _BUDGET): $(paste -sd' ' <<<"$_PPE_CUT")"
  export -f _pp_pnpm _pp_wui_tree_id _ppe_bundle_key _ppe_generate _ppe_keep_heal _ppe_bundle_hold _ppe_bundle_prune _ppe_budget_margin _ppe_budget _ppe_tree_lock _ppe_bundle_drop _ppe_bundle_reuse
  timeout -k 10 "$(_pp_budget _pp_part_wui_e2e)" bash -c '
    set -uo pipefail
    tree="$1" files="$2"
    wui="$tree/csi-spl-wui"; cd "$wui" || exit 1
    export PATH="$HOME/.local/bin:$PATH"
    run_dir="$(mktemp -d "${TMPDIR:-/tmp}/csi-spl-ppe-run.XXXXXX")" || exit 1
    trap '\''rm -rf "$run_dir"; [[ -L .output/public ]] && rm -f .output/public && rmdir .output 2>/dev/null
             [[ -d .output.ppe-keep ]] && { rm -rf .output; mv .output.ppe-keep .output; }; true'\'' EXIT
    _ppe_tree_lock .
    if [[ ! -d node_modules ]] || ! cmp -s pnpm-lock.yaml node_modules/.pnpm/lock.yaml; then
      [[ -L node_modules ]] && rm -f node_modules
      echo "wui-e2e: pnpm install --frozen-lockfile"
      CI=1 "$(_pp_pnpm)" install --frozen-lockfile </dev/null || exit 1
    fi
    key="$(_ppe_bundle_key "$tree")"
    cache="${PRE_PUSH_E2E_BUNDLES:-${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl/wui-e2e-bundle}"
    _ppe_keep_heal .
    [[ -e .output ]] && mv .output .output.ppe-keep
    # wf 10 step "Initial JS gzip stays within the performance budget", same
    # script, same budgets, same bundle: a budget only CI measured made 8 red
    # runs on 10-27 (ci-panel-20261028 3.3, SPL-4129). A re-used bundle is
    # measured too (_ppe_bundle_reuse): the budgets are not in its key.
    _ppe_bundle_reuse "$tree" "$cache" "$key" "$run_dir/perf-budget.json"; rc=$?
    if [[ "$rc" == 0 ]]; then
      echo "wui-e2e: bundle re-used ($cache/${key:0:12}): no WUI input changed since it was built"
    else
      [[ "$rc" == 1 ]] || key=""
      echo "wui-e2e: building the mock bundle"
      start=$SECONDS
      # the build also writes ignored outputs into the tree (.nuxt, dist,
      # src/public/roadmap.json, docs-public ...): the iac suite scans the
      # tree, so the ones this build made are removed again below
      git ls-files --others --ignored --exclude-standard --directory . | grep -v "^node_modules/" | sort >"$run_dir/before"
      ${PRE_PUSH_E2E_GENERATE:-_ppe_generate} {_PPE_TREE_FD}>&- || { echo "FAIL: wui-e2e: the mock bundle did not build"; exit 1; }
      [[ -f .output/public/index.html ]] || { echo "FAIL: wui-e2e: no .output/public/index.html after the build"; exit 1; }
      echo "wui-e2e: bundle built in $((SECONDS - start)) s"
      git ls-files --others --ignored --exclude-standard --directory . | grep -v "^node_modules/" | sort |
        comm -13 "$run_dir/before" - | grep -v "^\.output/" | while IFS= read -r p; do rm -rf -- "./$p"; done
      # the budget before the cache: a bundle that fails it is not cached,
      # else every later push of this tree re-used it and failed (SPL-5347)
      _ppe_budget "$tree" .output/public "$run_dir/perf-budget.json" || { rm -rf .output; exit 1; }
      if [[ -n "$key" ]]; then
        mkdir -p "$cache/$key" && rm -rf "$cache/$key/public" && mv .output/public "$cache/$key/public" && rm -rf .output
        _ppe_bundle_hold "$cache/$key" ||
          { echo "FAIL: wui-e2e: the bundle was pruned before this run could hold it ($cache/${key:0:12})"; exit 1; }
        _ppe_bundle_prune "$cache"
      fi
    fi
    if [[ -n "$key" ]]; then mkdir -p .output && ln -s "$cache/$key/public" .output/public; fi
    export CHROME_PATH="${CHROME_PATH:-$(command -v google-chrome || command -v chromium || command -v chromium-browser)}"
    export TMPDIR="$run_dir" SHOT_DIR="$run_dir/shots"; mkdir -p "$SHOT_DIR"
    # shellcheck disable=SC2086 # files: one word each
    if [[ -n "${PRE_PUSH_E2E_RUNNER:-}" ]]; then
      $PRE_PUSH_E2E_RUNNER $files {_PPE_TREE_FD}>&-
    else
      bash "$tree/csi-spl-orc/src/bash/scripts/wui-e2e-mock-serve.sh" node src/node/test/run-e2e-tests.mjs $files {_PPE_TREE_FD}>&-
    fi
  ' _ "$tree" "$files"
}

# ---------------------------------------------------------------------------
# THE CI ENTRY POINT (SPL-6385, ci-volume-2026-11-24.md section 3 A2): on a wf
# 10 PUSH the wui-e2e job runs only the files this same map selects, on as few
# shards as they need; the full run keeps every file on 8 shards. The pre-push
# part above is unchanged: nothing above calls these functions.
#   _ppe_ci_base <jobs.tsv>            the wui part's base sha (job classify)
#   _ppe_ci_plan <tree> <base> <head>  the matrix (job wui-e2e-plan)
# FAILS SAFE to the full suite: no base, a base that is not an ancestor, a
# merge in the range, a git error, a changed file every e2e file reads
# (_ppe_ci_kind full: the shell, tests/e2e/lib, ci-skip.txt, the runner and
# its weights, the bundle's build inputs, wf 10, this file), no mapped
# file, a selection that fails or selects nothing, or one that needs all 8
# shards anyway.
# NO E2E FILE (SPL-9084, spec 206 gate-savings-measure-2026-12-22.md rank 2):
# a range whose EVERY path is `out` (_ppe_ci_kind: a tree the browser never
# renders, .github other than wf 10, api, rdb, iac, orc, utl, cnf; or a *.md
# outside csi-spl-wui/ that _ppe_ci_md finds unmarked at base and head) and
# that no WUI build module reads (_ppe_ci_reads) plans `files=-`: one
# wui-e2e job whose steps all skip, so the run's wui jobs stay green (a
# skipped job would end classify's wui base). A spec dir path (`roadmap`:
# sync-roadmap renders every csi-spl-doc/specs/NNN-*/) maps to the e2e files
# that name the roadmap (_ppe_ci_roadmap) instead of all 8.
# ---------------------------------------------------------------------------
_PPE_CI_SHARDS=8

# _ppe_ci_base <jobs.tsv> - the head sha of the newest run whose every `wui:`
# job concluded success: the rule of ci-doc-only.sh --select for the wui part,
# on the same rows (`<run> TAB <sha> TAB <job> TAB <conclusion>`, newest run
# first). Nothing when no run qualifies (the plan is then the full suite).
_ppe_ci_base() {
  awk -F'\t' '
    $3 ~ /^wui:/ { if (!($1 in sha)) { sha[$1] = $2; order[++n] = $1 } if ($4 != "success") bad[$1] = 1 }
    END { for (i = 1; i <= n; i++) if (!(order[i] in bad)) { print sha[order[i]]; exit } }' "$1" 2>/dev/null
}

# _ppe_ci_kind <path> - how a changed path enters the plan: `full` (every file
# runs), `map` (the selection reads it), `roadmap` (a spec dir: the roadmap
# e2e files), `out` (a tree the browser never renders: alone, it runs no e2e
# file, see NO E2E FILE above), `md` (a *.md outside csi-spl-wui/:
# _ppe_ci_md decides) or `none` (no e2e file reads it, yet alone it still
# runs the full suite: the unit tests, the live proofs, the i18n gates'
# baselines and language-review reports). A locale catalogue is
# `none` too: its text rides with the component that renders it, which maps;
# a push of catalogues alone maps nothing and so runs the full suite.
_ppe_ci_kind() {
  case "$1" in
    csi-spl-wui/i18n/locales/*.json|csi-spl-wui/i18n/lang-review/*|csi-spl-wui/i18n/i18n-*.json) echo none ;;
    .github/workflows/10_ci-quality.yml|csi-spl-iac/src/bash/run/check-pre-push-e2e.func.sh|csi-spl-doc/blog/*) echo full ;;
    csi-spl-orc/src/bash/scripts/wui-e2e-*|csi-spl-orc/src/bash/scripts/gate-fail-fast.sh) echo full ;;
    csi-spl-orc/src/bash/scripts/ci-disk-guard.sh|csi-spl-orc/src/bash/scripts/render*.sh) echo full ;;
    csi-spl-wui/tests/e2e/lib/*|csi-spl-wui/tests/e2e/ci-skip.txt) echo full ;;
    csi-spl-wui/tests/e2e/*.proof.mjs|csi-spl-wui/tests/unit/*|csi-spl-wui/tests/bench/*) echo none ;;
    csi-spl-wui/README.md|csi-spl-wui/src/docker/*) echo none ;;
    csi-spl-wui/tests/e2e/*) echo map ;;
    csi-spl-wui/src/layouts/*|csi-spl-wui/src/app.vue|csi-spl-wui/src/error.vue|csi-spl-wui/src/assets/css/main.css) echo full ;;
    csi-spl-wui/src/node/*|csi-spl-wui/src/python/*|csi-spl-wui/src/*.d.ts) echo full ;;
    csi-spl-wui/src/*.vue|csi-spl-wui/src/*.ts|csi-spl-wui/src/*.js|csi-spl-wui/src/*.mjs|csi-spl-wui/src/*.tsx|csi-spl-wui/src/*.css) echo map ;;
    csi-spl-wui/*) echo full ;;
    csi-spl-doc/specs/[0-9][0-9][0-9]-*/*) echo roadmap ;;
    *.md) echo md ;;
    .github/*|csi-spl-api/*|csi-spl-rdb/*|csi-spl-iac/*|csi-spl-orc/*|csi-spl-utl/*|csi-spl-cnf/*) echo out ;;
    *) echo none ;;
  esac
}

# _ppe_ci_md <tree> <base> <head> <path> - `out` when the doc is no public
# doc at <base> nor at <head> (sync-public-docs publishes only a marked one:
# a `<!-- public: true -->` line or a `public: true` frontmatter key, read
# here loosely so a near-miss counts as marked), else `none`. A side where
# git lists the path but cannot show it is `none`.
_ppe_ci_md() {
  local r body
  for r in "$2" "$3"; do
    [[ -n "$(git -C "$1" ls-tree --name-only "$r" -- "$4" 2>/dev/null)" ]] || continue
    body="$(git -C "$1" show "$r:$4" 2>/dev/null)" || { echo none; return 0; }
    grep -qiE '<!--[[:space:]]*public:[[:space:]]*true|^public:[[:space:]]*true' <<<"$body" && { echo none; return 0; }
  done
  echo out
}

# _ppe_ci_roadmap <tree> - the CI e2e files that name the roadmap, as
# csi-spl-wui/tests/e2e/... paths (the edited-test form _ppe_select pins);
# rc 1 when there is none.
_ppe_ci_roadmap() {
  local t out=""
  while IFS= read -r t; do
    grep -qi roadmap "$1/csi-spl-wui/$t" 2>/dev/null && out+="csi-spl-wui/$t"$'\n'
  done < <(_ppe_candidates "$1/csi-spl-wui")
  [[ -n "$out" ]] || return 1
  printf '%s' "$out"
}

# _ppe_ci_reads <tree> - the repo paths (globs allowed) outside csi-spl-wui/
# that a WUI build module reads (csi-spl-wui/src/**: sync-blog and sync-help
# read cnf all.env.yaml, sync-roadmap runs spl-spec-progress.func.sh), from
# the pre-push map _pp_wui_external_map (one source of truth). rc 1 and
# nothing when that map is unreadable or names no src module.
_ppe_ci_reads() {
  local pp="$1/csi-spl-iac/src/bash/run/check-pre-push.func.sh" reads
  [[ -f "$pp" ]] || return 1
  # shellcheck source=/dev/null
  reads="$( (. "$pp" >/dev/null 2>&1 && _pp_wui_external_map "$1") 2>/dev/null |
    awk -F'\t' '$1 ~ /^csi-spl-wui\/src\// && $2 != "" { print $2 }' | sort -u)"
  [[ -n "$reads" ]] || return 1
  printf '%s\n' "$reads"
}

# _ppe_ci_unread <tree> <paths> - rc 0 when no WUI build module reads any of
# <paths> (one per line); rc 1, the reason on stdout, when one does or the
# reads are unknown.
_ppe_ci_unread() {
  local reads f e
  reads="$(_ppe_ci_reads "$1")" || { echo "the WUI build's outside inputs are unknown (_ppe_ci_reads)"; return 1; }
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    while IFS= read -r e; do
      # shellcheck disable=SC2053 # an entry may be a glob
      [[ "$f" == $e || "$f" == "$e"/* ]] && { echo "$f is read by the WUI build ($e)"; return 1; }
    done <<<"$reads"
  done <<<"$2"
  return 0
}

# _ppe_ci_full <reason> - the full-suite plan: n=8, shards 1..8, no file list
# (the runner then discovers every file, as before A2). The reason to stderr.
_ppe_ci_full() {
  echo "wui-e2e plan: the full suite on $_PPE_CI_SHARDS shards: $1" >&2
  printf 'n=%s\nshards=[%s]\nfiles=\n' "$_PPE_CI_SHARDS" "$(seq -s, 1 "$_PPE_CI_SHARDS")"
}

# _ppe_ci_none <reason> - the no-e2e-file plan: n=1, shards=[1], files=- (wf
# 10 then skips every step of its one wui-e2e job). The reason to stderr.
_ppe_ci_none() {
  echo "wui-e2e plan: no e2e file: $1" >&2
  printf 'n=1\nshards=[1]\nfiles=-\n'
}

# _ppe_ci_changed <tree> <base> <head> - the changed paths of kind map, one per
# line; rc 1, the reason on stdout, when the range or one of its paths needs
# the full suite; rc 2, the reason on stdout, when every path is `out` and no
# WUI build module reads one (no e2e file).
_ppe_ci_changed() {
  local tree="$1" base="$2" head="$3" merges changed f map="" outs="" rest="" rm=""
  [[ -n "$base" && ! "$base" =~ ^0+$ ]] || { echo "no green wui gate to diff from"; return 1; }
  git -C "$tree" merge-base --is-ancestor "$base" "$head" 2>/dev/null \
    || { echo "base ${base:0:12} is not an ancestor of ${head:0:12} (or unreadable)"; return 1; }
  merges="$(git -C "$tree" rev-list --min-parents=2 "$base..$head" 2>/dev/null)" || { echo "git rev-list failed"; return 1; }
  [[ -z "$merges" ]] || { echo "a merge commit in ${base:0:12}..${head:0:12}"; return 1; }
  changed="$(git -C "$tree" diff --no-renames --name-only "$base" "$head" 2>/dev/null)" || { echo "git diff failed"; return 1; }
  [[ -n "$changed" ]] || { echo "an empty diff ${base:0:12}..${head:0:12}"; return 1; }
  while IFS= read -r f; do
    case "$(_ppe_ci_kind "$f")" in
      full) echo "$f is a path every e2e file may read (_ppe_ci_kind)"; return 1 ;;
      map) map+="$f"$'\n' ;;
      out) outs+="$f"$'\n' ;;
      roadmap) rm=1 ;;
      md) if [[ "$(_ppe_ci_md "$tree" "$base" "$head" "$f")" == out ]]; then outs+="$f"$'\n'; else rest=1; fi ;;
      *) rest=1 ;;
    esac
  done <<<"$changed"
  if [[ -n "$rm" ]]; then
    f="$(_ppe_ci_roadmap "$tree")" || { echo "a spec dir changed and no e2e file names the roadmap"; return 1; }
    map+="$f"
  fi
  [[ -z "$map" ]] || { printf '%s' "$map"; return 0; }
  [[ -z "$rest" && -n "$outs" ]] || { echo "no changed file maps to an e2e file"; return 1; }
  _ppe_ci_unread "$tree" "$outs" || return 1
  echo "${base:0:12}..${head:0:12}: $(grep -c . <<<"$outs") path(s), each outside every WUI input (_ppe_ci_kind out, no WUI build module reads it)"
  return 2
}

# _ppe_ci_total <tree> - the CI seconds of every file the full run runs (the
# weights _ppe_cap reads; the median for a file with none).
_ppe_ci_total() {
  _ppe_candidates "$1/csi-spl-wui" | awk '{ print $1 "\t0\t0\t0" }' |
    PRE_PUSH_E2E_MAX=1000000 PRE_PUSH_E2E_BUDGET=1000000000 _ppe_cap "$1/csi-spl-wui" |
    awk '{ s += $3 } END { print s + 0 }'
}

# _ppe_ci_plan <tree> <base> <head> - the wui-e2e matrix for <base>..<head> on
# the checkout <tree> (at <head>): three lines for GITHUB_OUTPUT, n=<shards>,
# shards=[1..n], files=<tests/e2e/... space-separated> (empty: the full suite;
# `-`: no e2e file, see _ppe_ci_none).
# The selection is _ppe_select's, under PRE_PUSH_E2E_CI_BUDGET CI seconds
# (default: 2 full-run shards' worth), no count cap; a file it CUTs waits for
# the next full run and is named on stderr. n = the selected seconds over one
# full-run shard's, rounded up, at most the file count; 8 is the full suite.
_ppe_ci_plan() {
  local tree="$1" base="$2" head="$3" map sel files cut total per sum n k rc
  map="$(_ppe_ci_changed "$tree" "$base" "$head")"; rc=$?
  [[ "$rc" != 2 ]] || { _ppe_ci_none "$map"; return 0; }
  [[ "$rc" == 0 ]] || { _ppe_ci_full "$map"; return 0; }
  total="$(_ppe_ci_total "$tree")"
  per=$(( (total + _PPE_CI_SHARDS - 1) / _PPE_CI_SHARDS ))
  (( per > 0 )) || { _ppe_ci_full "no e2e file to weigh"; return 0; }
  sel="$(PRE_PUSH_E2E_MAX=1000000 PRE_PUSH_E2E_BUDGET="${PRE_PUSH_E2E_CI_BUDGET:-$((2 * per))}" _ppe_select "$tree" "$map")" \
    || { _ppe_ci_full "the selection failed"; return 0; }
  files="$(grep -v '^CUT ' <<<"$sel" | cut -d' ' -f1 | grep . | paste -sd' ' -)"
  [[ -n "$files" ]] || { _ppe_ci_full "the map selects no e2e file"; return 0; }
  sum="$(grep -v '^CUT ' <<<"$sel" | awk '{ s += $3 } END { print s + 0 }')"
  k=$(wc -w <<<"$files"); n=$(( (sum + per - 1) / per ))
  (( n >= 1 )) || n=1
  (( n <= k )) || n=$k
  (( n < _PPE_CI_SHARDS )) || { _ppe_ci_full "the mapped files fill $_PPE_CI_SHARDS shards"; return 0; }
  cut="$(grep -c '^CUT ' <<<"$sel")"
  echo "wui-e2e plan: ${base:0:12}..${head:0:12}: $k mapped file(s), $sum of $total CI s, on $n of $_PPE_CI_SHARDS shard(s); $cut more past the budget wait for the full run" >&2
  grep '^CUT ' <<<"$sel" | sed 's/^/wui-e2e plan: /' >&2
  printf 'n=%s\nshards=[%s]\nfiles=%s\n' "$n" "$(seq -s, 1 "$n")" "$files"
}
