#!/bin/bash
#------------------------------------------------------------------------------
# @description ONE pre-push gate: the checks the deploy pipeline blocks on that
# @description are cheap enough to run before every push, for exactly the parts
# @description the push touches. A break is then caught in the lane that wrote
# @description it, not after it has stalled every deploy.
# @description PARTS (selected by the paths the push changes vs PRE_PUSH_BASE):
# @description   hygiene     always (~1 s)
# @description   stale-tree  always, every tier (well under 1 s a commit): an
# @description               outgoing commit that sets back or deletes 3 or
# @description               more paths of other commits, or 1 of another
# @description               lane's last 24 h, is REFUSED unless its subject
# @description               names a restore or its body 'Undoes: <sha>' --
# @description               check-pre-push-stale-tree.func.sh
# @description   owner-orders always, every tier (no ledger: ~ms): an outgoing
# @description               commit (PRE_PUSH_BASE..HEAD) that changes a path an
# @description               active go / content order of the owner-order ledger
# @description               covers, with no Owner-go trailer for it, is REFUSED
# @description               (spec 168 part c, SPL-4372; the orc action
# @description               ORDER_CMD=gate do_spl_owner_order)
# @description   commit-links always, every tier (one hub read): an outgoing
# @description               commit that cites no issue of cnf
# @description               hub.commit_issue_tenant, or whose issues link no
# @description               discussion of their own, is REFUSED (SPL-4789;
# @description               the orc action do_spl_commit_links_check, form
# @description               only without a prd SA key on the box)
# @description   arch        always, every tier (well under 1 s): a changed file
# @description               that imports across a layer boundary of
# @description               csi-spl-cnf/csi-spl/arch-boundaries.yaml (Go
# @description               internal/*, WUI src/*, Bash lib/ vs run/ vs
# @description               features/) and is not in its shrink-only baseline
# @description               is REFUSED (spec 208 section 1.1, SPL-8347) --
# @description               check-pre-push-arch.func.sh
# @description   diff-cap    always: over env.prepush.diff_cap_lines changed lines is
# @description               REFUSED (SPL-9256) -- check-pre-push-diff-cap.func.sh
# @description   iac         csi-spl-iac/ csi-spl-cnf/ .github/ .zap/ root scanner configs
# @description   wui-vendor  csi-spl-wui/ (the api's payment-vendor grep over WUI)
# @description   wui         csi-spl-wui/ minus edits to e2e/bench files, plus the
# @description               repo files the unit tests read (unit tests + typecheck)
# @description   wui-lang-review csi-spl-wui/i18n/locales/, every tier (~ms): an
# @description               outgoing commit that adds or changes a locale key
# @description               with no 'Lang-review: a-NNN <msg id>' line is
# @description               REFUSED (SPL-5551); never cached --
# @description               check-pre-push-lang-review.func.sh
# @description   wui-e2e    csi-spl-wui/: the browser e2e files the change maps
# @description               to, on a cached mock bundle, under a time cap --
# @description               check-pre-push-e2e.func.sh (spec 133 action 7)
# @description   api         csi-spl-api/ csi-spl-rdb/ .version
# @description   orc         csi-spl-orc/: the orc *.tst.sh that name a touched
# @description               file (run-all-tests.sh --changed) + bash-cleancode
# @description   orc-features csi-spl-orc/: the feature tests (wf 10 orc-features)
# @description               of the features the change maps to --
# @description               check-pre-push-features.func.sh (spec 133 F1)
# @description   cnf         INSTEAD of iac when every changed path is under
# @description               csi-spl-cnf/csi-spl/ (the env yaml + its rendered
# @description               tfvars/json): ENV=dev|prd do_tpl_gen must leave the
# @description               render unchanged. Any other path = the iac suite.
# @description   blog        csi-spl-doc/blog/ + the check itself: do_spl_blog_check
# @description               (csi-spl-orc, spec 111 4.4) on the post files the
# @description               push adds or changes, and the commit shape of
# @description               PRE_PUSH_BASE..HEAD; reads the ban-list secret
# @description               (fail closed) only when a post file changed
# @description   lint-*      the scanner workflows (61..67, 85) + syntax, on the
# @description               TOUCHED files only -- check-pre-push-lint.func.sh
# @description   A push that touches none of a part's paths never runs it (it is
# @description   logged SKIP-untouched), so a doc-only push runs hygiene.
# @description TIERS (CLE-77824, owner 2026-10-01): the hook runs the FAST tier,
# @description which leaves the slow checks to CI -- api: go test -race,
# @description build-stripped, hub-pg (the api-pg part below), hub-gcs; iac: every
# @description test marked '# pre-push-tier: slow' (terraform validate, tpl-gen
# @description renders). Workflow 10 (and the workflow 20 deploy gate) runs the
# @description FULL suites on every push and fails on any skip.
# @description THE POSTGRES TESTS (SPL-9248, owner HUM-10 2026-12-23): when the
# @description push touches csi-spl-rdb/, the hub store or the auth package
# @description (_PP_PG_PATHS), the fast tier ALSO runs the api-pg part, the
# @description hub Postgres gate as CI's hub-pg job runs it. The diff picks it,
# @description no variable does; nothing else of the full tier is added. With
# @description no Postgres on the box the part FAILs as a missing tool.
# @description VERDICT CACHE: a part's green verdict is keyed by the git tree of
# @description the paths that part reads (plus the tier), so a rebase over
# @description commits that only touch OTHER parts re-uses it instead of
# @description re-running; any change under the part's own paths re-runs it.
# @description CARRIED REVIEW VERDICT (SPL-9086): a land run re-uses the green
# @description orc / orc-features / api / api-pg / wui / wui-e2e verdict of the review run of the same patch, on any box,
# @description when master's new commits touch none of that part's inputs
# @description (_pp_carry_has); it is logged PASS-cached carry=<review head>.
# @description NO SILENT SKIPS: a part's tools are checked up front; a missing
# @description one is a FAIL that names the tool and the fix. A failure is
# @description re-run on PRE_PUSH_BASE and WARNs (does not block) only when it is
# @description red there too, so a fix still lands on a red trunk.
# @description Every part writes one line to PRE_PUSH_LOG: PASS, PASS-cached,
# @description WARN-pre-existing (with the trunk sha), FAIL or SKIP-untouched,
# @description with its duration.
# @param PRE_PUSH_MODE (optional) - fast (default: parts the push touches) | full (every part)
# @param PRE_PUSH_TIER (optional) - fast (default: the hook tier) | full (also the CI-only slow checks) |
# @param        auto = fast (what the push worker and the hook pass for master): the diff adds the
# @param        Postgres tests by itself, CI runs the full tier (SPL-7958, SPL-9248); full is only by hand
# @param PRE_PUSH_REF (optional) - review | master | other (default): the ref this run gates. Written on every
# @param        PART line as ref=, with lane=<AGENT_ID or SPOOL_AGENT_ID>; review = only PRE_PUSH_REVIEW_PARTS run
# @param PRE_PUSH_REVIEW_PARTS (optional) - the parts a PRE_PUSH_REF=review run keeps, default
# @param        "hygiene stale-tree owner-orders commit-links arch diff-cap lint-*" (a glob never keeps a gate-slot part,
# @param        an exact name does); all = every selected part (the undo); the rest log SKIP-review
# @param PRE_PUSH_BASE (optional) - diff base, default origin/master
# @param PRE_PUSH_PLAN (optional) - 1 = print the selected parts and exit 0
# @param PRE_PUSH_TREE (optional) - checkout root, default $APP_PATH
# @param PRE_PUSH_LOG (optional) - per-part verdict log, default ~/.cache/csi-spl/pre-push.log
# @param PRE_PUSH_CACHE (optional) - per-part green cache, default ~/.cache/csi-spl/pre-push.parts.green
# @param PRE_PUSH_PASS (optional) - whole-tree pass record, default pre-push.tree.pass beside PRE_PUSH_CACHE
# @param PRE_PUSH_CARRY (optional) - review-verdict carry records (SPL-9086), default PRE_PUSH_CACHE.carry
# @param PRE_PUSH_CARRY_PARTS (optional) - the parts whose green review verdict a land run (PRE_PUSH_REF=master)
# @param        re-uses on the same patch when master's new commits touch none of its inputs, default "orc orc-features api api-pg wui wui-e2e";
# @param        empty = none (the undo). Why a part ran instead: its "no-carry: <reason>" log line
# @param PRE_PUSH_FOLLOW (optional) - 1 (default): the push worker's land run rebases onto a moved master between two
# @param        test files of the orc part and re-runs only what the newer commits touch (SPL-10281); 0 = never
# @param PRE_PUSH_FOLLOW_MAX (optional) - at most this many such rebases a run, default 5
# @param PRE_PUSH_SKIP_PASSED (optional) - 1 = return PASS at once when this exact clean tree, parts set,
# @param        tier, merge-base and gate code already passed whole (the pre-push hook sets it)
# @param PRE_PUSH_NO_CACHE (optional) - 1 = ignore the green cache and the tree-pass record (always run)
# @param PRE_PUSH_PART_TIMEOUT (optional) - seconds per part, every part on both tiers, unless that
# @param        part's own variable is set: PRE_PUSH_{API,IAC,ORC}_FULL_TIMEOUT (full tier),
# @param        PRE_PUSH_WUI_TIMEOUT, PRE_PUSH_E2E_TIMEOUT, PRE_PUSH_FEATURES_TIMEOUT win over it
# @param        (unset keeps that part's row in the cnf table env.prepush.part_budget_s:
# @param        <part>_<tier>, else <part>, else default; do_report_pre_push_part_times)
# @param PRE_PUSH_BUDGET_CNF (optional) - the yaml holding env.prepush.part_budget_s, default csi-spl-cnf/csi-spl/all.env.yaml of this tree
# @param PRE_PUSH_API_FULL_TIMEOUT (optional) - seconds for the api part on the full tier; default row api_full x the load per cpu
# @param        (loadavg 1 min / nproc, when over 1), at most PRE_PUSH_API_FULL_CAP
# @param PRE_PUSH_API_FULL_CAP (optional) - seconds the load-scaled api full-tier default never exceeds, default row api_full_cap
# @param PRE_PUSH_IAC_FULL_TIMEOUT (optional) - seconds for the iac part on the full tier, default row iac_full
# @param PRE_PUSH_IAC_FAST_CAP (optional) - seconds the load-scaled iac fast-tier default never exceeds, default row iac_fast_cap
# @param PRE_PUSH_ORC_FULL_TIMEOUT (optional) - seconds for the orc part on the full tier; default row orc_full x the load per cpu
# @param        (when over 1), at most PRE_PUSH_ORC_FULL_CAP
# @param PRE_PUSH_ORC_FULL_CAP (optional) - seconds the load-scaled orc full-tier default never exceeds, default row orc_full_cap
# @param PRE_PUSH_ORC_FAST_CAP (optional) - seconds the load-scaled orc fast-tier default never exceeds, default row orc_fast_cap
# @param PRE_PUSH_WUI_TIMEOUT (optional) - seconds for the wui part, default row wui_<tier>
# @param PRE_PUSH_ONLY (optional) - lint = only the lint parts (do_check_pre_push_lint);
# @param        override = only the seconds-cheap correctness parts, hygiene + lint-migration
# @param        (what the hook still runs under SPL_PREPUSH_OVERRIDE=1; PRE_PUSH_LINT=0 cannot drop them)
# @param PRE_PUSH_PIDFILE (optional) - where the run records its pid for do_stop_pre_push, default ~/.cache/csi-spl/pre-push.<tree-hash>.pid
# @param PRE_PUSH_EXTRA_PATH (optional) - dirs appended to PATH before the tool check, default /usr/local/bin:/usr/bin:/bin:~/.local/bin
# @param SPL_GATE_SLOTS (optional) - heavy test runs at once on this box (SPL-7125), default box.env SPOOL_BOX_GATE_SLOTS, else cnf env.prepush.gate_slots_by_box.<box> (SPL-7913), else cnf env.prepush.gate_slots (2); 0 = no cap
# @param PRE_PUSH_SLOT_ON_MAX (optional) - refuse (default): a part that waited SPL_GATE_SLOT_WAIT_MAX (3600 s) for its
# @param        gate slot FAILs as SLOT-BUSY, never runs without one (SPL-7428); run = the old unslotted run
# @param PRE_PUSH_RUN_BUDGET (optional) - seconds of part time a whole run may spend (queue waits not counted); every
# @param        part's timeout is cut to what is left; default cnf env.prepush.run_budget_s.<tier>; 0 = none
# @param PRE_PUSH_SLOT_PARTS (optional) - the parts that take a gate slot, default api api-pg iac iac-cross orc orc-features wui wui-e2e lint-gosec
# @param PRE_PUSH_SLOT_SKIP_P50 (optional) - seconds: a slot part whose p50 run time in this box's gate log is under it
# @param        takes no slot (SPL-7705); default cnf env.prepush.slot_skip.p50_s (30); 0 = every slot part queues
# @example ./run -a do_check_pre_push
# @example PRE_PUSH_MODE=full PRE_PUSH_TIER=full ./run -a do_check_pre_push
# @example PRE_PUSH_PLAN=1 ./run -a do_check_pre_push
# @example PRE_PUSH_TIER=auto PRE_PUSH_REF=review ./run -a do_check_pre_push
# @description STOPPING A RUN: ./run -a do_stop_pre_push (by the pidfile above),
# @description never `pkill -f do_check_pre_push` -- the action name is on every
# @description agent's argv (2026-10-06: 15 claude sessions killed in 0.7 s).
#------------------------------------------------------------------------------

# The lint parts live beside this file; the run loader sources both, a test
# that sources only this one gets them too.
declare -F _ppl_plan >/dev/null 2>&1 \
  || . "$(dirname "${BASH_SOURCE[0]}")/check-pre-push-lint.func.sh"
declare -F _pp_part_stale_tree >/dev/null 2>&1 \
  || . "$(dirname "${BASH_SOURCE[0]}")/check-pre-push-stale-tree.func.sh"
declare -F _pp_part_arch >/dev/null 2>&1 \
  || . "$(dirname "${BASH_SOURCE[0]}")/check-pre-push-arch.func.sh"
declare -F _pp_carry_share >/dev/null 2>&1 \
  || . "$(dirname "${BASH_SOURCE[0]}")/check-pre-push-carry-share.func.sh"
# a gate copied without that file reads and writes this box's records only
declare -F _pp_carry_share >/dev/null 2>&1 || _pp_carry_share_on() { return 1; }
declare -F _ppw_step >/dev/null 2>&1 \
  || . "$(dirname "${BASH_SOURCE[0]}")/check-pre-push-follow.func.sh"
declare -F _ppw_finish >/dev/null 2>&1 \
  || . "$(dirname "${BASH_SOURCE[0]}")/check-pre-push-follow-gate.func.sh"
declare -F _pp_part_diff_cap >/dev/null 2>&1 \
  || . "$(dirname "${BASH_SOURCE[0]}")/check-pre-push-diff-cap.func.sh"
declare -F _ppe_plan >/dev/null 2>&1 \
  || . "$(dirname "${BASH_SOURCE[0]}")/check-pre-push-e2e.func.sh"
declare -F _pp_ls_take >/dev/null 2>&1 \
  || . "$(dirname "${BASH_SOURCE[0]}")/check-pre-push-lane-share.func.sh"
# a gate copied without that file runs with lane shares off (the slots)
declare -F _pp_ls_take >/dev/null 2>&1 || { _pp_ls_take() { return 1; }; _pp_ls_drop() { :; }; _pp_ls_wrap() { "$@"; }; }
declare -F _ppf_parts >/dev/null 2>&1 \
  || . "$(dirname "${BASH_SOURCE[0]}")/check-pre-push-features.func.sh"
declare -F _ppx_parts >/dev/null 2>&1 \
  || . "$(dirname "${BASH_SOURCE[0]}")/check-pre-push-cross.func.sh"
declare -F _pp_part_wui_lang_review >/dev/null 2>&1 \
  || . "$(dirname "${BASH_SOURCE[0]}")/check-pre-push-lang-review.func.sh"

# Bumped whenever what a part RUNS changes, so an old green cannot vouch for a
# new gate.
_PP_CACHE_V=8
# Where this gate's own code lives: its content is part of the tree-pass key.
_PP_SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# The repo files OUTSIDE csi-spl-wui that the wui unit tests read (hub Go
# sources, migrations, the firebase render script, cnf env JSON, workflows,
# help docs), taken from the tests (tests/unit/*.mjs) and the build modules
# they import (src/node/**/*.mjs) so the list cannot go stale. A line that
# builds a scratch repo (mkdirSync / writeFileSync) names paths it WRITES, not
# reads, so it is left out. A '<dir>/...' literal counts when:
#   - it carries a template ('csi-spl-cnf/csi-spl/${env}.env.json'): it is
#     the glob 'csi-spl-cnf/csi-spl/*.env.json', not the whole directory (the
#     dir form keyed the part on every <env>/tf tfvars);
#   - it names a FILE in the tree;
#   - it names a DIRECTORY as the literal argument of a read (join,
#     readFileSync, readdirSync, existsSync, statSync, cpSync), bare or
#     anchored at a checkout CONSTANT (an upper-case name: REPO, WUI):
#     join(REPO, '.github/workflows', wf), join(WUI, '../csi-spl-doc/doc/help').
# A directory named only as fixture data or in a message is NOT an input
# (2026-10-04: the 'csi-spl-doc/specs' fixture in docs.test.mjs made every
# spec tasks.md edit select the 5-min part and miss its cache; 4 lanes lost
# the trunk race to it within an hour), and neither is one read under a
# PARAMETER or a scratch dir (2026-10-10, c-786: sync-roadmap.mjs's
# existsSync(join(repo, 'csi-spl-doc/specs')) reads the real tree only in
# `pnpm run generate`, its unit test passes a throwaway repo; matched as "a
# line holding a read call" it re-selected the part for every spec-only
# change, 361 s each, 5 lost ref locks in a row). Before CLE-77946 none of them selected
# the wui part or keyed its cache, so a msg.go change re-used a green verdict
# the unit suite no longer gave.
_PP_WUI_EXT_RE='(csi-spl-(api|cnf|dat|doc|iac|orc|rdb|utl)|\.github)/[A-Za-z0-9_./-]*(\$\{[^}]*\}[A-Za-z0-9_./-]*)*'
_pp_wui_external() {  # <tree>
  _pp_wui_external_map "$1" | cut -f2 | sort -u | paste -sd' ' -
}
# <src>\t<path> per outside input: which test or build module (repo-relative)
# reads it, so a push touching only outside inputs runs only the tests that
# read them (_pp_wui_scope, SPL-8306).
_pp_wui_external_map() {  # <tree>
  local top="$1" wui="$1/csi-spl-wui" m src
  [[ -d "$wui/tests/unit" ]] || return 0
  local -a srcs=("$wui"/tests/unit/*.mjs)
  if [[ -d "$wui/src/node" ]]; then
    while IFS= read -r m; do srcs+=("$m"); done < <(find "$wui/src/node" -name '*.mjs' -not -path '*/node_modules/*' 2>/dev/null | sort)
  fi
  for src in "${srcs[@]}"; do
    _pp_wui_src_reads "$top" "$src" | sort -u | sed "s|^|${src#"$top"/}\t|"
  done
}
_pp_wui_src_reads() {  # <tree> <src file>
  local top="$1" src="$2" line m re q=$'[\'"`]'
  grep -vE '^[[:space:]]*(//|\*)|mkdirSync|writeFileSync' "$src" 2>/dev/null \
  | grep -E "$_PP_WUI_EXT_RE" | while IFS= read -r line; do
    while IFS= read -r m; do
      [[ -n "$m" && "$m" != *...* ]] || continue
      if [[ "$m" == *'${'* ]]; then
        sed -E 's/\$\{[^}]*\}/*/g' <<<"$m"
        continue
      fi
      while [[ "$m" == */ ]]; do m="${m%/}"; done
      if [[ -f "$top/$m" ]]; then echo "$m"; continue; fi
      [[ -d "$top/$m" ]] || continue
      re="(join|readFileSync|readdirSync|existsSync|statSync|cpSync)[(]([A-Z][A-Z0-9_]*,[[:space:]]*)?${q}([.][.]/)*${m//./[.]}/?${q}"
      [[ "$line" =~ $re ]] && _pp_wui_dir_narrow "$src" "$line" "$m"
    done < <(grep -oE "$_PP_WUI_EXT_RE" <<<"$line")
  done
}

# A dir read bound to a local name, `const api = join(WUI, '../<dir>')`, whose
# every other use in that file is `join(api, '<file>')`, reads only those files:
# they are the inputs, not the whole dir (SPL-7954: page-size.test.mjs's
# `internal` read made every hub Go change select the wui part; r20-07's
# comment-only gosec push ran it and failed on an unrelated box fault). Any
# other use (an export, a template, a bare `api`), or none, keeps the dir.
_pp_wui_dir_narrow() {  # <src file> <line> <dir>
  local src="$1" line="$2" d="$3" v n uses joined l q=$'[\'"`]'
  # the WHOLE binding is join([C, ]'<dir>'): a 3rd argument names a subdir
  local re="^[[:space:]]*(const|let|var)[[:space:]]+([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=[[:space:]]*join[(]([A-Z][A-Z0-9_]*,[[:space:]]*)?${q}([.][.]/)*${d//./[.]}/?${q}[)]"
  [[ "$line" =~ $re ]] || { echo "$d"; return 0; }
  v="${BASH_REMATCH[2]}"
  joined="$(grep -oE "join[(]${v},[[:space:]]*'[A-Za-z0-9_./-]+'[)]" "$src" | sed -E "s/^[^']*'//; s/'[)]\$//")"
  n="$(grep -c . <<<"$joined")"
  # every use, strings included (an extra count only keeps the dir); a path word
  # ('csi-spl-api', '/api', 'api-x') is not a use of `api` (nor a spaceless x-api)
  uses="$(grep -oP "(?<![\w.\$/-])${v}(?![\w\$-])" "$src" | wc -l)"
  # a literal git would not spell the same (./, .., //, a leading /) keeps the dir
  if (( n == 0 || uses != n + 1 )) || grep -qE '(^|/)[.]{1,2}(/|$)|//|^/' <<<"$joined"; then echo "$d"; return 0; fi
  while IFS= read -r l; do echo "$d/${l%/}"; done <<<"$joined"
}

# Within csi-spl-wui, the e2e and bench files are never RUN by the wui part:
# unit reads only the e2e file NAMES and ci-skip.txt (e2e-runner-coverage), and
# typecheck only parses them as JS (allowJs, no checkJs), which lint-wui-syntax
# already does for every touched one. So their CONTENT neither selects the part
# nor keys its cache; a name (an added, deleted or renamed file) still does.
_pp_wui_content_free() {  # <repo-relative path>
  [[ "$1" == csi-spl-wui/tests/e2e/ci-skip.txt ]] && return 1
  [[ "$1" == csi-spl-wui/tests/e2e/* || "$1" == csi-spl-wui/tests/bench/* ]]
}

# The changed files that count for the wui part: all of them, minus an edit to
# an e2e/bench file that exists on both sides (its name is unchanged). A cnf
# YAML or a bash file outside csi-spl-wui counts like any outside input: it
# selects only the unit tests that read it (_pp_wui_scope "tests <f>"), never
# eslint or typecheck (SPL-8306, owner 2026-12-17: "YAML FILES changes in the
# cnf module ( aka csi-spl-cnf ) MUST NOT be checked by those linnt rules
# checking", "NOR NY BASH files changes"; R7 c-688 W1/W2: dropping them
# skipped their reader tests).
_pp_wui_select() {  # <changed-list> <tree> <base>
  local changed="$1" tree="$2" base="$3" f mb
  mb="$(git -C "$tree" merge-base "$base" HEAD 2>/dev/null)" || mb="$base"
  while IFS= read -r f; do
    [[ -z "$f" ]] && continue
    if _pp_wui_content_free "$f" && [[ -e "$tree/$f" ]] \
       && git -C "$tree" cat-file -e "$mb:$f" 2>/dev/null; then
      continue
    fi
    printf '%s\n' "$f"
  done <<< "$changed"
}

# What the wui part runs for this push (SPL-8306, owner 2026-12-17: "the
# eslint should trigger ONLY for changes done in the csi-spl-wui js files";
# then: "did any js or html or whatever related to the eslint file changed, if
# not, none of the wui linting etc. should work"):
#   full          a csi-spl-wui file the linters read changed
#                 (_PP_WUI_LINT_RE: .js .mjs .cjs .ts .mts .cts .vue .html .htm,
#                 so eslint.config.mjs and nuxt.config.ts too; tsconfig*.json;
#                 package.json and pnpm-lock.yaml, which pin eslint, nuxt and
#                 their plugins): the whole unit suite + typecheck, as before
#   nolint        only other csi-spl-wui files changed (a locale .json, a .css,
#                 a .md): the unit suite minus tests/unit/eslint-gate.test.mjs,
#                 no typecheck (no file it reads changed)
#   tests <f>...  only files OUTSIDE csi-spl-wui that a unit test or a build
#                 module reads (_pp_wui_external_map): only the unit tests that
#                 read them, directly or through the build modules they import;
#                 no eslint, no typecheck (it reads csi-spl-wui only). When no
#                 test can be named, nolint.
# A .css/.scss/.svg is read by the nuxt build, not by eslint or typecheck: the
# build runs in the wui-e2e part and CI.
# CI workflow 10 still runs the whole suite on every push.
_PP_WUI_LINT_RE='^csi-spl-wui/(.*[.](js|mjs|cjs|ts|mts|cts|vue|html|htm)|(.*/)?tsconfig[^/]*[.]json|package[.]json|pnpm-lock[.]yaml)$'
_PP_WUI_LINT_TEST=eslint-gate.test.mjs
_pp_wui_scope() {  # <wui-selected changed-list> <tree>
  local changed="$1" tree="$2" f src p tests="" hit=""
  if grep -q '^csi-spl-wui/' <<<"$changed"; then
    grep -qE "$_PP_WUI_LINT_RE" <<<"$changed" && echo full || echo nolint
    return 0
  fi
  while IFS=$'\t' read -r src p; do
    [[ -n "$p" ]] || continue
    while IFS= read -r f; do
      [[ -n "$f" ]] || continue
      # shellcheck disable=SC2053 # a templated input is a glob
      if [[ "$f" == "$p" || "$f" == "$p"/* || ( "$p" == *'*'* && "$f" == $p ) ]]; then
        hit+="$src"$'\n'; break
      fi
    done <<<"$changed"
  done < <(_pp_wui_external_map "$tree")
  [[ -n "$hit" ]] && tests="$(_pp_wui_tests_of "$tree" "$(sort -u <<<"$hit")")"
  [[ -n "$tests" ]] && echo "tests $(paste -sd' ' - <<<"$tests")" || echo nolint
}
# The unit test files (base names) that are, or import, one of these sources:
# a test is itself; a helper or build module is followed to every file that
# names its base name, until a test is reached (a shared base name only adds
# tests, never drops one).
_pp_wui_tests_of() {  # <tree> <repo-relative srcs, one per line>
  local wui="$1/csi-spl-wui" todo="$2" seen="" s b out=""
  local -a pool=("$wui"/tests/unit/*.mjs)
  [[ -d "$wui/src/node" ]] && while IFS= read -r s; do pool+=("$s"); done < <(find "$wui/src/node" -name '*.mjs' -not -path '*/node_modules/*' 2>/dev/null)
  while [[ -n "$todo" ]]; do
    s="$(head -n1 <<<"$todo")"; todo="$(tail -n +2 <<<"$todo")"
    [[ -n "$s" ]] || continue
    grep -qxF "$s" <<<"$seen" && continue
    seen+="$s"$'\n'
    if [[ "$s" =~ ^csi-spl-wui/tests/unit/[^/]+[.]test[.]mjs$ ]]; then out+="${s##*/}"$'\n'; continue; fi
    b="${s##*/}"
    while IFS= read -r f; do
      [[ -n "$f" && "$f" != "$1/$s" ]] && todo+=$'\n'"${f#"$1"/}"
    done < <(grep -lF -- "$b" "${pool[@]}" 2>/dev/null)
  done
  sed '/^$/d' <<<"$out" | sort -u
}

# The cache id of csi-spl-wui at HEAD: its file list with blob ids, where an
# e2e/bench file contributes its name only.
_pp_wui_tree_id() {  # <tree>
  git -C "$1" ls-tree -r HEAD -- csi-spl-wui 2>/dev/null \
    | awk -F'\t' '{ p=$2; split($1, m, " ")
        if (p != "csi-spl-wui/tests/e2e/ci-skip.txt" && (p ~ /^csi-spl-wui\/tests\/e2e\// || p ~ /^csi-spl-wui\/tests\/bench\//)) print "name " p
        else print m[3] " " p }' \
    | sha1sum | cut -c1-40
}

# The code parts fire only for the file types they check (SPL-8306, owner
# HUM-10: "all of those gates should fire ONLY for the changes of the
# specific file types they are supposed to check"). Measured 2026-12-17 in
# PLAN mode (n=1 per row): the iac README alone planned the whole iac suite,
# the api and rdb READMEs the api suite, the orc README the orc part; and in
# a mixed push a cnf env yaml planned the whole iac suite, which a cnf-only
# push leaves to the cnf part.
# The tree each code part owns: a doc there is its input only when one of
# these files (a doc aside) names it.
_pp_code_dirs() {  # <part>
  case "$1" in
    iac) echo "csi-spl-iac csi-spl-cnf .github" ;; orc) echo "csi-spl-orc" ;; api) echo "csi-spl-api csi-spl-rdb" ;;
  esac
}
# The files of <dirs> (a doc aside) that name <file>, one per line; rc 1 when
# <file> is no doc. A doc is a *.md outside testdata/ and fixtures/ (test
# input). The names a reader would use: the repo path, each trailing part down
# to <parent>/<name>, and the bare name when no other tracked file carries it
# (README.md, spec.md: a fixture's name, not a read). A name is all it takes,
# so a test that only writes a fixture of that name still counts: it fails
# safe to running.
_pp_doc_readers() {  # <tree> <file> <dirs...>
  local tree="$1" f="$2" b p n; shift 2
  [[ "$f" == *.md && "/$f" != */testdata/* && "/$f" != */fixtures/* ]] || return 1
  local -a pats=(-e "$f"); p="$f"
  while [[ "$p" == */*/* ]]; do p="${p#*/}"; pats+=(-e "$p"); done
  b="${f##*/}"
  n="$(git -C "$tree" ls-files -- "*/$b" "$b" | /usr/bin/grep -c .)"
  (( n <= 1 )) && pats+=(-e "$b")
  git -C "$tree" grep -l --untracked -F "${pats[@]}" -- "$@" ':(exclude)*.md' 2>/dev/null
  return 0
}
# The changed files that count for a code part: all of them, minus a doc no
# file of the part names, and for iac the cnf data: csi-spl-cnf/csi-spl
# selects the cnf part (render + entry check) and, through iac-cross, the
# fast iac tests that read the cnf (_ppx_cnf_readers) in every push; a cnf-only
# push already left the iac suite out (6+ min for a 4-file workspace mapping,
# 2026-10-07; CI workflow 10 runs it anyway). Conf-validator code
# (csi-spl-cnf/src) still selects iac.
_pp_code_select() {  # <part> <changed-list> <tree>
  local part="$1" tree="$3" f r
  local -a dirs
  read -r -a dirs <<<"$(_pp_code_dirs "$part")"
  while IFS= read -r f; do
    [[ -z "$f" ]] && continue
    [[ "$part" == iac && "$f" == csi-spl-cnf/csi-spl/* ]] && continue
    if r="$(_pp_doc_readers "$tree" "$f" "${dirs[@]}")"; then [[ -n "$r" ]] || continue; fi
    printf '%s\n' "$f"
  done <<< "$2"
}
# A shell file: *.sh, *.bash, or a file with no extension whose first line is
# a sh/bash shebang (./run, a git hook); a deleted one with no extension counts
# as shell (it cannot be read: fail safe to the bash checks).
_pp_is_shell() {  # <tree> <repo-relative path>
  local b="${2##*/}"
  [[ "$b" == *.sh || "$b" == *.bash ]] && return 0
  [[ "$b" == *.* ]] && return 1
  [[ -f "$1/$2" ]] || return 0
  head -1 "$1/$2" 2>/dev/null | /usr/bin/grep -qE '^#!.*[/ ](ba)?sh( |$)'
}
# The bash checks run only for a bash change (SPL-8313, owner HUM-10
# 2026-12-17: "bash lint and checks should be done only when *.sh or yaml
# config files are changed in the cnf submodule", python checks only for
# *.py, terraform checks only for *.tf). On the fast tier a non-shell file
# of a typed rule selects only the iac tests whose text names that type
# (terraform, the workflows, python) plus the tests that name the file.
# Measured on 609496b4eb (n=1 each, PRE_PUSH_PLAN): a step .tf and a
# .github workflow each ran the whole iac suite (p50 252 s and 604 s on the two
# busiest boxes, 2026-12-10..17).
# rc 1 = no rule for this type: the whole suite.
_pp_iac_type_readers() {  # <tree> <repo-relative path>
  local re b="${2##*/}" stem
  case "$2" in
    *.tf|*.tfvars|*.tftpl|*.hcl)  re='terraform|[.]tf\b' ;;
    .github/*.yml|.github/*.yaml) re='[.]github|workflows' ;;
    *.py)                         re='[.]py\b' ;;
    *) return 1 ;;
  esac
  stem="${b%.*}"
  local -a pats=(-e "$2" -e "$b"); (( ${#stem} >= 5 )) && pats+=(-e "$stem")
  { git -C "$1" grep -l -E "$re" -- 'csi-spl-iac/src/bash/tests/*.tst.sh'
    git -C "$1" grep -l -F "${pats[@]}" -- 'csi-spl-iac/src/bash/tests/*.tst.sh'
  } 2>/dev/null | sort -u
  return 0
}
# The iac shell map (fast tier, SPL-8313): an iac shell file selects the iac
# tests that name it (repo path, basename, stem, a function it defines with a
# _ or - in its name, as the orc map keys), a changed iac test itself, plus
# the whole-tree shell guards below, which scan every shell file and so name
# none (a NEW file would select none of them). rc 1 = the whole suite: the
# ./run dispatcher, a lib, the runner or test lib, a deleted file, or a file
# no test names.
_PP_IAC_SHELL_ALWAYS="action-header-tags.tst.sh param-required.tst.sh func-sh-no-top-level-errexit.tst.sh"
_PP_IAC_SHELL_ALWAYS+=" no-box-path-source.tst.sh gcloud-account-pinned.tst.sh comment-refs-exist.tst.sh"
_PP_IAC_SHELL_ALWAYS+=" run-lazy-loader.tst.sh gcp-owner-login-bootstrap-only.tst.sh bash-cleancode.tst.sh"
_PP_IAC_SHELL_ALWAYS+=" no-host-binary-alias.tst.sh domain-single-source.tst.sh no-key-material-in-tree.tst.sh"
_PP_IAC_SHELL_ALWAYS+=" gcp-actions-isolated-config.tst.sh adhoc-harvest-gcp-actions.tst.sh"
_pp_iac_shell_readers() {  # <tree> <repo-relative path>
  local tree="$1" f="$2" b="${2##*/}" stem t hits fn
  local tdir=csi-spl-iac/src/bash/tests
  case "$f" in
    csi-spl-iac/run|csi-spl-iac/src/bash/run/run.sh|csi-spl-iac/lib/*|"$tdir"/run-all-tests.sh|"$tdir"/test-lib.inc.sh) return 1 ;;
  esac
  [[ -f "$tree/$f" ]] || return 1
  if [[ "$f" == "$tdir"/*.tst.sh && "${f#"$tdir"/}" != */* ]]; then hits="$f"
  else
    stem="${b%.func.sh}"; stem="${stem%.inc.sh}"; stem="${stem%.sh}"
    local -a pats=(-e "$f" -e "$b"); (( ${#stem} >= 5 )) && pats+=(-e "$stem")
    while IFS= read -r fn; do
      (( ${#fn} >= 5 )) && [[ "$fn" == *[_-]* ]] && pats+=(-e "$fn")
    done < <(sed -nE 's/^[[:space:]]*(function[[:space:]]+)?([A-Za-z_][A-Za-z0-9_:.-]*)[[:space:]]*\(\).*$/\2/p' "$tree/$f")
    hits="$(git -C "$tree" grep -lwF "${pats[@]}" -- "$tdir/*.tst.sh" 2>/dev/null)"
    [[ -n "$hits" ]] || return 1
  fi
  printf '%s\n' "$hits"
  for t in $_PP_IAC_SHELL_ALWAYS; do [[ -f "$tree/$tdir/$t" ]] && echo "$tdir/$t"; done
  return 0
}
# When every file that selects iac is a doc that only iac tests name, or (fast
# tier) a shell file the iac shell map maps (_pp_iac_shell_readers) or a
# non-shell file of a typed rule (_pp_iac_type_readers), the iac part
# runs just those tests (IAC_TEST_ONLY), not the suite: sets the caller's
# _PP_IAC_ONLY (empty = the whole suite). Never call it in $(...).
_pp_iac_doc_only() {  # <changed-list> <tree>
  local f r only=""
  _PP_IAC_ONLY=""
  while IFS= read -r f; do
    [[ -z "$f" ]] && continue
    if ! r="$(_pp_doc_readers "$2" "$f" csi-spl-iac csi-spl-cnf .github)"; then
      [[ "${_PP_TIER:-fast}" == fast ]] || return 0
      if _pp_is_shell "$2" "$f"; then r="$(_pp_iac_shell_readers "$2" "$f")" || return 0
      else r="$(_pp_iac_type_readers "$2" "$f")" && [[ -n "$r" ]] || return 0
      fi
    fi
    /usr/bin/grep -qv '^csi-spl-iac/src/bash/tests/[^/]*[.]tst[.]sh$' <<<"$r" && return 0
    only+=" $(sed 's|.*/||' <<<"$r" | paste -sd' ' -)"
  done <<<"$(_pp_code_select iac "$1" "$2")"
  _PP_IAC_ONLY="$(tr ' ' '\n' <<<"$only" | sed '/^$/d' | sort -u | paste -sd' ' -)"
}

# The orc map's outside paths (changed-tests.sh --ext-paths), space separated.
_pp_orc_external() {  # <tree>
  local m="$1/csi-spl-orc/src/bash/tests/changed-tests.sh"
  [[ -r "$m" ]] && bash "$m" --ext-paths 2>/dev/null | paste -sd' ' -
  return 0
}

# The paths each part reads: they select it AND key its green cache.
_pp_paths() {  # <part>
  case "$1" in
    # .github (not only workflows: actionlint.yaml, dependabot.yml), .zap and
    # the root scanner configs are read by iac tests: a .zap-only push once
    # selected NO part and reddened trunk 13 times (domain-single-source).
    iac)        echo "csi-spl-iac csi-spl-cnf .github .zap .hadolint.yaml .gitleaks.toml .trivyignore.yaml osv-scanner.toml docker-compose.yml" ;;
    wui)        echo "csi-spl-wui${_PP_TOP:+ $(_pp_wui_external "$_PP_TOP")}" ;;
    wui-vendor) echo "csi-spl-wui csi-spl-api/src/bash/tests/no-payment-vendor-wui.tst.sh" ;;
    wui-e2e)    echo "csi-spl-wui csi-spl-orc/src/bash/scripts/wui-e2e-mock-serve.sh csi-spl-orc/src/bash/scripts/wui-e2e-mock-api.py" ;;
    api|api-pg) echo "csi-spl-api csi-spl-rdb .version" ;;
    # orc: plus the paths outside it that an orc test reads by a name no key
    # of the orc map carries (a terraform step dir): the map's own list,
    # changed-tests.sh --ext-paths (SPL-6198: a step-030-only push ran no orc
    # test and turned wf 10 red on tf-030-import-existing-cloud-run, twice)
    orc)        echo "csi-spl-orc${_PP_TOP:+ $(_pp_orc_external "$_PP_TOP")}" ;;
    orc-features) echo "csi-spl-orc csi-spl-api/src/bash/use-go-toolchain.sh" ;;
    iac-cross)  _ppx_paths ;;
    cnf)        echo "csi-spl-cnf/csi-spl csi-spl-iac/src/tpl csi-spl-iac/cnf/tpl-gen.ref csi-spl-iac/src/bash/run/tpl-gen.func.sh csi-spl-iac/lib/bash/funcs/spl-merged-cnf.func.sh $_PP_TH_ENTRY_FN" ;;
    blog)       echo "csi-spl-doc/blog csi-spl-orc/src/bash/run/spl-blog-check.func.sh" ;;
    lint-*)     _ppl_paths "$1" ;;
    *)          echo "" ;;
  esac
}
_pp_label() {  # <part>
  case "$1" in
    hygiene)    echo "distribution-hygiene" ;;
    stale-tree) echo "stale-tree (outgoing commits that set paths back)" ;;
    owner-orders) echo "owner-orders (outgoing commits on paths an owner order covers)" ;;
    commit-links) echo "commit-links (outgoing commits cite an issue that links a discussion)" ;;
    arch)       echo "arch (changed files import across no layer boundary)" ;;
    diff-cap)   echo "diff-cap (the push changes at most env.prepush.diff_cap_lines lines)" ;;
    wui-lang-review) echo "wui-lang-review (outgoing locale key changes carry their agy language review)" ;;
    iac)        echo "csi-spl-iac suite" ;;
    iac-cross)  echo "csi-spl-iac tests that read the touched files of other parts" ;;
    wui-vendor) echo "csi-spl-wui payment-vendor gate" ;;
    wui)        echo "csi-spl-wui unit + typecheck" ;;
    wui-e2e)    echo "csi-spl-wui browser e2e the change maps to (capped)" ;;
    api)        echo "csi-spl-api suite" ;;
    api-pg)     echo "csi-spl-api Postgres tests (store, auth or rdb change)" ;;
    orc)        echo "csi-spl-orc suite (tests naming a touched file) + bash-cleancode" ;;
    orc-features) echo "csi-spl-orc feature tests of the touched features" ;;
    cnf)        echo "csi-spl-cnf tpl-gen render + tenant-host entry check (dev, prd)" ;;
    blog)       echo "blog post check (spec 111 4.4)" ;;
    lint-*)     echo "$1 (touched files, CI's version + baseline)" ;;
  esac
}

# What this push would carry: the files of its own commits, base...HEAD (from
# the merge-base, so commits other lanes landed never count). Only the commits
# that go to master select a check (SPL-8313, owner HUM-10 2026-12-17:
# "commits - meaning the commits which are targeted to mergge into the
# master"): a staged, unstaged or untracked file selects nothing (before, the
# working tree counted too). Returns 1 when the base ref is unknown or the
# listing fails (a base with no merge base: "fatal: no merge base", SPL-7810
# R7 W1), so the caller can widen to FULL; an empty list then never reads as
# "touches nothing". The git status is checked here, so this does not lean on
# the caller's pipefail; git's stderr is kept for the log.
# --no-renames: a rename lists its OLD path too, as a delete + add would, so a
# migration moved out of its dir is still selected (SPL-5409).
_pp_changed() {  # <tree> <base>
  local tree="$1" base="$2" ahead
  git -C "$tree" rev-parse --verify -q "$base^{commit}" >/dev/null 2>&1 || return 1
  ahead="$(git -C "$tree" diff --name-only --no-renames "$base"...HEAD)" || return 1
  printf '%s\n' "$ahead" | sed '/^$/d' | sort -u
}

# Does a changed file fall under one of a part's paths?
_pp_touches() {  # <changed-list> <paths...>
  local changed="$1" f p; shift
  while IFS= read -r f; do
    [[ -z "$f" ]] && continue
    for p in "$@"; do
      [[ "$f" == "$p" || "$f" == "$p"/* ]] && return 0
      # shellcheck disable=SC2053 # a templated wui input is a glob (_pp_wui_external)
      [[ "$p" == *'*'* && "$f" == $p ]] && return 0
    done
  done <<< "$changed"
  return 1
}

# The cache key of a part: the git trees of its paths at HEAD, plus the tier and
# the gate version. Empty (= uncacheable) when any of those paths is dirty in
# the working tree, since then HEAD is not what was tested. It is a CONTENT
# key: no commit sha and no base sha, so a re-push after a rebase that only
# brought in files the part does not read re-uses the verdict in seconds.
# Two parts read more than their selecting paths, and key on it:
#   wui            node + pnpm versions (a tool upgrade re-runs it)
#   lint-migration the whole migration dir at HEAD AND on the base: its
#                  prefix rule (one file per NNNN, new = head+1) reads both,
#                  so keyed on the touched files alone a rebase over another
#                  lane's same-number file re-used the old green (0119, c-226)
_pp_key() {  # <tree> <part> <tier>
  local tree="$1" part="$2" tier="$3" p ids=""
  local -a paths; read -r -a paths <<< "$(_pp_paths "$part")"
  [[ "${#paths[@]}" -gt 0 ]] || return 0
  # "new" depends on the merge-base, not on the file: never cached, it takes ms
  [[ "$part" != lint-new-sh-cap ]] || return 0
  if [[ "$part" == lint-migration ]]; then
    paths+=("$_PPL_MIG_DIR")
    ids+="base=$(git -C "$tree" rev-parse -q --verify "${PRE_PUSH_BASE:-origin/master}:$_PPL_MIG_DIR" 2>/dev/null || echo -) "
  fi
  # iac: a doc-only run (_PP_IAC_ONLY) is not a verdict on the whole suite
  [[ "$part" == iac ]] && ids+="only=${_PP_IAC_ONLY:-} "
  # orc: a run without the bash guards (no orc shell file) never stands in for one with them
  [[ "$part" == orc && -n "${_PP_ORC_SCOPE:-}" ]] && ids+="scope=$_PP_ORC_SCOPE "
  if [[ "$part" == wui ]]; then
    local pn; pn="$(_pp_pnpm 2>/dev/null)" || pn=""
    ids+="node=$(node -v 2>/dev/null || echo -) pnpm=$([[ -n "$pn" ]] && "$pn" -v 2>/dev/null || echo -) "
    # a narrower run (SPL-8306) never stands in for the whole part
    [[ "${_PP_WUI_SCOPE:-full}" == full ]] || ids+="scope=$_PP_WUI_SCOPE "
  fi
  local dirty; dirty="$(git -C "$tree" status --porcelain -- "${paths[@]}" 2>/dev/null)"
  # wui: an edited (M) e2e/bench file is not an input -- see _pp_wui_content_free
  [[ "$part" == wui && -n "$dirty" ]] && dirty="$(while IFS= read -r l; do
      [[ "${l:0:2}" =~ ^(M.|.M)$ ]] && _pp_wui_content_free "${l:3}" || printf '%s\n' "$l"
    done <<< "$dirty")"
  [[ -z "$dirty" ]] || return 0
  for p in "${paths[@]}"; do
    # '.' (a whole-scope lint part) is the root tree: 'HEAD:.' does not
    # resolve, and its '-' made one constant key re-use a green verdict
    # across every tree.
    if [[ "$part" == wui && "$p" == csi-spl-wui ]]; then
      ids+="$p=$(_pp_wui_tree_id "$tree") "
    elif [[ "$p" == *'*'* ]]; then
      ids+="$p=$(git -C "$tree" ls-files -s -- "$p" 2>/dev/null | sha1sum | cut -c1-40) "
    elif [[ "$p" == . ]]; then
      ids+=".=$(git -C "$tree" rev-parse -q --verify "HEAD^{tree}" 2>/dev/null || echo -) "
    else
      ids+="$p=$(git -C "$tree" rev-parse -q --verify "HEAD:$p" 2>/dev/null || echo -) "
    fi
  done
  printf '%s' "v$_PP_CACHE_V $part $tier $ids" | sha1sum | cut -c1-40
}
_pp_cache_has() {  # <key>
  [[ -n "$1" && "${PRE_PUSH_NO_CACHE:-0}" != 1 && -f "$_PP_CACHE" ]] && grep -qxF "$1" "$_PP_CACHE" 2>/dev/null
}
_pp_cache_add() {  # <key>
  [[ -n "$1" ]] || return 0
  mkdir -p "$(dirname "$_PP_CACHE")" 2>/dev/null || return 0
  printf '%s\n' "$1" >>"$_PP_CACHE" 2>/dev/null || return 0
  # keep it bounded: the newest 2000 verdicts
  if [[ "$(wc -l <"$_PP_CACHE" 2>/dev/null || echo 0)" -gt 4000 ]]; then
    tail -n 2000 "$_PP_CACHE" >"$_PP_CACHE.tmp.$$" 2>/dev/null && mv -f "$_PP_CACHE.tmp.$$" "$_PP_CACHE"
  fi
}

# The TREE-PASS record (fleet-hot-commands 3.2): the hook re-ran the whole
# gate inside `git push` right after the lane ran it by hand on the same tree.
# One line per WHOLE run that passed every part it selected, so the hook
# (PRE_PUSH_SKIP_PASSED=1) can skip a run that would only repeat it. The key:
#   the commit tree (HEAD^{tree}); empty = never recorded nor matched unless the
#     working tree is clean, so the tree tested IS the tree pushed
#   the parts this run selected, the tier, and the merge-base with the base
#     (the parts set and lint-migration read it)
#   the gate's own code (_PP_SELF_DIR) and _PP_CACHE_V
#   node + pnpm when the wui part is selected (as _pp_key)
# Written only by a run with no FAIL (a WARN-pre-existing pass:
# _pp_tree_pass_record), never by an override, a lint-only run, PRE_PUSH_LINT=0
# or PRE_PUSH_LINT_ONLY (fewer parts than the hook would run), and only when
# the key still holds at the end.
_pp_gate_id() {
  cat "$_PP_SELF_DIR/check-pre-push.func.sh" "$_PP_SELF_DIR/check-pre-push-lint.func.sh" "$_PP_SELF_DIR/setup-tpl-gen.func.sh" \
    "$_PP_SELF_DIR/check-release-note.func.sh" "$_PP_SELF_DIR/check-pre-push-stale-tree.func.sh" \
    "$_PP_SELF_DIR/check-pre-push-e2e.func.sh" "$_PP_SELF_DIR/check-pre-push-features.func.sh" \
    "$_PP_SELF_DIR/check-pre-push-cross.func.sh" "$_PP_SELF_DIR/check-pre-push-lang-review.func.sh" \
    "$_PP_SELF_DIR/check-pre-push-arch.func.sh" "$_PP_SELF_DIR/check-pre-push-carry-share.func.sh" \
    "$_PP_SELF_DIR/check-pre-push-diff-cap.func.sh" "$_PP_SELF_DIR/check-new-sh-cap.func.sh" \
    2>/dev/null | sha1sum | cut -c1-40
}
_pp_tree_key() {  # <tree> <tier> <parts> <base>
  local tree="$1" tier="$2" parts="$3" base="$4" st t mb ids=""
  st="$(git -C "$tree" status --porcelain 2>/dev/null)" || return 0
  [[ -z "$st" ]] || return 0
  t="$(git -C "$tree" rev-parse -q --verify 'HEAD^{tree}' 2>/dev/null)" || return 0
  mb="$(git -C "$tree" merge-base "$base" HEAD 2>/dev/null)" || mb=-
  if [[ " $parts " == *" wui "* ]]; then
    local pn; pn="$(_pp_pnpm 2>/dev/null)" || pn=""
    ids="node=$(node -v 2>/dev/null || echo -) pnpm=$([[ -n "$pn" ]] && "$pn" -v 2>/dev/null || echo -)"
  fi
  # wui-lang-review, hygiene (SPL-5613) and release-note (spec 065 L11) read
  # the commit messages, which the tree does not hold: a reword (a dropped
  # Lang-review line or release note, a banned literal added) must not re-use
  # the pass
  [[ " $parts " == *" wui-lang-review "* || " $parts " == *" hygiene "* ]] \
    && ids+=" msgs=$(git -C "$tree" log --format=%B "$base..HEAD" 2>/dev/null | sha1sum | cut -c1-40)"
  # a review pass never stands for a land: diff-cap only warns there (SPL-9600)
  [[ "${_PP_REF:-}" == review ]] && ids+=" ref=review"
  printf '%s' "tree-pass v$_PP_CACHE_V gate=$(_pp_gate_id) tree=$t tier=$tier base=$mb parts=$parts $ids" \
    | sha1sum | cut -c1-40
}
_pp_tree_pass_has() {  # <key>
  [[ -n "$1" && "${PRE_PUSH_NO_CACHE:-0}" != 1 && -f "$_PP_PASS" ]] && grep -qxF "$1" "$_PP_PASS" 2>/dev/null
}
# Would this run, if green, vouch for the whole tree? (see the record above)
_pp_tree_pass_eligible() {  # <only>
  [[ -z "$1" && "${PRE_PUSH_LINT:-1}" != 0 && -z "${PRE_PUSH_LINT_ONLY:-}" ]]
}
# A pass with WARN parts is recorded too when each one is WARN-pre-existing
# (SPL-7924) or WARN-trunk-slow (SPL-8098): the push worker's gate passed that
# way, recorded nothing, and the hook re-ran the whole gate inside `git push`
# until GitHub hung up (git 141). Its line is "<key> warn", written AND
# honoured only while the base's tip IS the merge-base: the key names the
# merge-base, so the red or the slow files must be proven on that commit, and
# once the base moves on it may be fixed there (R7 W1).
_pp_tree_base_is_tip() {  # <tree> <base>
  local tip
  tip="$(git -C "$1" rev-parse -q --verify "$2^{commit}" 2>/dev/null)" || return 1
  [[ "$(git -C "$1" merge-base "$2" HEAD 2>/dev/null)" == "$tip" ]]
}
# Does a record vouch for this tree now? A clean pass always, a WARN pass as above.
_pp_tree_pass_vouches() {  # <key> <tree> <base>
  _pp_tree_pass_has "$1" && return 0
  [[ -n "$1" ]] && _pp_tree_pass_has "$1 warn" && _pp_tree_base_is_tip "$2" "$3"
}
# Records this run's pass; reads _PP_PREEXIST (WARN-pre-existing and WARN-trunk-slow parts).
_pp_tree_pass_record() {  # <key> <tree> <base>
  [[ "${_PP_PREEXIST:-0}" -eq 0 ]] && { _pp_tree_pass_add "$1"; return 0; }
  _pp_tree_base_is_tip "$2" "$3" && _pp_tree_pass_add "$1 warn"
  return 0
}
_pp_tree_pass_add() {  # <key>
  [[ -n "$1" ]] || return 0
  local _PP_CACHE="$_PP_PASS"
  _pp_cache_add "$1"
}

# The CARRIED review verdict (SPL-9086, spec 206; SPL-9020 carries a land's
# own pass across a refused push, this carries the REVIEW run's): a change
# gated green on its review ref ran orc and orc-features (review-ready keeps
# them), then the land gate ran them again on the rebased tree: 7 days on one
# box, 74 orc + 53 orc-features land runs (37.1 h) re-ran a part already green
# on the same patch. The content key (_pp_key) re-used none of them: the
# rebase brought in other lanes' orc files. A review PASS of a part of
# PRE_PUSH_CARRY_PARTS (default: _PP_CARRY_PARTS_DEFAULT) writes one record beside
# the part cache: part, tier, orc scope, gate code, merge-base, head and the
# patch-id (git patch-id --verbatim) of each commit of the change. A land run
# (PRE_PUSH_REF=master) re-uses them, as PASS-cached with carry=<review
# head(s)>, only when
#   (a) the working tree is clean and its commits, in order, are covered by
#       records end to end, each the same commits (patch-ids) as one review
#       run: one lane, or each entry of a land train stack,
#   (b) the gate code is the same, the tier the same (or the record's full),
#   (c) each record's merge-base is an ancestor of the land's, and
#   (d) the other changes (master's new commits since that record's base,
#       and the stack's other entries) touch none of that entry's part
#       inputs (_pp_carry_shared): a file of the entry under the part's
#       paths, a test that names one, a test helper or runner, a part path
#       outside csi-spl-orc/, (orc-features) a file of a features/<f>/ the
#       entry changes, or a file or function an entry file names, and
#   (e) every git call of (d) succeeds: a failed one runs the part.
# Anything else runs the part as before. CI workflow 10 still runs the
# mapped orc and the feature tests on the landed sha.
# The records of every box count (check-pre-push-carry-share.func.sh,
# SPL-9523): a review often runs on another one.
# api, wui, wui-e2e (SPL-9538): any file of the other changes under the part's
# paths or outside inputs (_pp_carry_ext, _pp_carry_scanned) runs it; there is
# no name map. A wui or wui-e2e record names node and pnpm, wui's its scope too.
# api-pg (SPL-10281, owner HUM-10 t1 0cf29e1b): api's rules, its paths and
# outside inputs; it was in no list, so every land re-ran it (2193 s of a
# 2825 s land gate, SPL-7152) after review-ready had run it green.
_PP_CARRY_PARTS_DEFAULT="orc orc-features api api-pg wui wui-e2e"
# hygiene, commit-links, arch, iac-cross and lint-* are never carried,
# whatever PRE_PUSH_CARRY_PARTS says: only a part named here can be
_pp_carry_on() {  # <part>
  case "$1" in orc|orc-features|api|api-pg|wui|wui-e2e) ;; *) return 1 ;; esac
  [[ " ${PRE_PUSH_CARRY_PARTS-$_PP_CARRY_PARTS_DEFAULT} " == *" $1 "* ]]
}
_pp_carry_file() { printf '%s' "${PRE_PUSH_CARRY:-$_PP_CACHE.carry}"; }
_pp_carry_scope() {  # <part> -> one word: the record is split at spaces
  local pn s=""
  case "$1" in
    orc) printf '%s' "${_PP_ORC_SCOPE:--}" ;;
    wui|wui-e2e)
      [[ "$1" == wui ]] && s="${_PP_WUI_SCOPE:-full}+"
      pn="$(_pp_pnpm 2>/dev/null)" || pn=""
      s+="node=$(node -v 2>/dev/null || echo -)+pnpm=$([[ -n "$pn" ]] && "$pn" -v 2>/dev/null || echo -)"
      printf '%s' "${s//[[:space:]]/_}" ;;
    *) printf -- - ;;
  esac
}
# <tree> <base> -> the merge-base, then "<patch-id> <sha>" per commit of a
# clean tree's change, oldest first; rc 1 = not carryable (dirty, a merge,
# an empty commit, no change)
_pp_carry_pids() {
  local mb n out st
  st="$(git -C "$1" status --porcelain 2>/dev/null)" && [[ -z "$st" ]] || return 1
  mb="$(git -C "$1" merge-base "$2" HEAD 2>/dev/null)" || return 1
  [[ -z "$(git -C "$1" rev-list --merges "$mb..HEAD" 2>/dev/null)" ]] || return 1
  n="$(git -C "$1" rev-list --count "$mb..HEAD" 2>/dev/null)" || return 1
  (( n > 0 )) || return 1
  out="$(git -C "$1" log --reverse -p --format='commit %H' "$mb..HEAD" 2>/dev/null | git -C "$1" patch-id --verbatim 2>/dev/null)"
  [[ "$(grep -c . <<<"$out")" == "$n" ]] || return 1
  printf '%s\n%s\n' "$mb" "$out"
}
_pp_carry_add() {  # <tree> <base> <part>
  [[ "${_PP_REF:-}" == review && "${PRE_PUSH_NO_CACHE:-0}" != 1 ]] && _pp_carry_on "$3" || return 0
  local l f csv rec share=0
  l="$(_pp_carry_pids "$1" "$2")" || return 0
  csv="$(sed 1d <<<"$l" | cut -d' ' -f1 | paste -sd, -)"
  f="$(_pp_carry_file)"
  rec="v1 $3 ${_PP_TIER:-fast} $(_pp_carry_scope "$3") $(_pp_gate_id) $(head -n1 <<<"$l") $(git -C "$1" rev-parse HEAD) $csv"
  _pp_carry_share_on && share=1
  local _PP_CACHE="$f"
  _pp_cache_add "$rec"
  (( share == 0 )) || grep -qxF "$rec" <<<"$(_pp_carry_shared_recs "$1")" || _pp_carry_share "$1" "$rec"
}
# <tree> <base> <part> -> "carry=<sha12>[,..] base=<sha12>[,..]", rc 0 when
# review records carry onto this land run (the rules above); rc 1 with the
# reason on stdout when they do not (SPL-9523: _pp_run_carried logs it)
_pp_carry_has() {
  local f l mb recs e i=0 heads="" bases="" from to k omb osha sh
  [[ "${PRE_PUSH_NO_CACHE:-0}" != 1 ]] || { echo "PRE_PUSH_NO_CACHE=1"; return 1; }
  l="$(_pp_carry_pids "$1" "$2")" || { _pp_carry_pids_why "$1" "$2"; return 1; }
  mb="$(head -n1 <<<"$l")"
  local -a lp ls ent
  mapfile -t lp < <(sed 1d <<<"$l" | cut -d' ' -f1)
  mapfile -t ls < <(sed 1d <<<"$l" | cut -d' ' -f2)
  f="$(_pp_carry_file)"
  recs="$( { _pp_carry_share_on && _pp_carry_shared_recs "$1"; cat "$f" 2>/dev/null; } | awk -v p="$3" '$1 == "v1" && $2 == p && NF == 8' | tac)"
  while (( i < ${#lp[@]} )); do
    e="$(_pp_carry_match "$1" "$mb" "$i" "$recs" "$3")" || { echo "$e (commit ${ls[i]:0:12}, $(( i + 1 )) of ${#lp[@]})"; return 1; }
    ent+=("$e"); i=$(( i + ${e%% *} ))
  done
  i=0
  for e in "${ent[@]}"; do
    read -r k omb osha <<<"$e"
    if (( i == 0 )); then from="$mb"; else from="${ls[i-1]}"; fi
    to="${ls[i+k-1]}"
    sh="$(_pp_carry_shared "$1" "$3" "$omb" "$mb" "$from" "$to")" || { echo "git call failed: ${sh##*git-error: }"; return 1; }
    [[ -z "$sh" ]] || { echo "input touched by $(sort -u <<<"$sh" | awk 'NR == 1 { f = $0 } END { printf "%s", f; if (NR > 1) printf " and %d more", NR - 1 }')"; return 1; }
    heads+="${heads:+,}${osha:0:12}"; bases+="${bases:+,}${omb:0:12}"; i=$(( i + k ))
  done
  printf 'carry=%s base=%s' "$heads" "$bases"
}
# <tree> <base> -> why _pp_carry_pids refused this tree
_pp_carry_pids_why() {
  local st mb
  st="$(git -C "$1" status --porcelain 2>/dev/null)" || { echo "git call failed: status"; return 0; }
  [[ -z "$st" ]] || { echo "tree not clean"; return 0; }
  mb="$(git -C "$1" merge-base "$2" HEAD 2>/dev/null)" || { echo "git call failed: merge-base"; return 0; }
  [[ "$(git -C "$1" rev-list --count "$mb..HEAD" 2>/dev/null)" != 0 ]] || { echo "no commit of its own"; return 0; }
  echo "a merge or an empty commit in the change"
}
# <tree> <land base> <index> <records> <part> -> "<k> <record base> <record
# head>" of the longest record whose commits are the land's lp[index..index+k-1]
# (the caller's lp array), of this gate code, tier (or full) and scope, whose
# base is an ancestor of the land's; rc 1 = none, with the reason: what the
# record that came closest failed on
_pp_carry_match() {
  local v p t s g omb osha csv k j best="" bk=0 gate scope tier="${_PP_TIER:-fast}" rank=0
  local why="no review record for these commits"
  local -a rp
  gate="$(_pp_gate_id)"; scope="$(_pp_carry_scope "$5")"
  while read -r v p t s g omb osha csv; do
    IFS=, read -r -a rp <<<"$csv"; k=${#rp[@]}
    (( k > bk && $3 + k <= ${#lp[@]} )) || continue
    for (( j = 0; j < k; j++ )); do [[ "${rp[j]}" == "${lp[$3 + j]}" ]] || continue 2; done
    if [[ "$g" != "$gate" ]]; then (( rank >= 1 )) || { rank=1; why="gate code differs from record ${osha:0:12}"; }; continue; fi
    if [[ "$t" != "$tier" && "$t" != full ]]; then (( rank >= 2 )) || { rank=2; why="tier differs: record ${osha:0:12} is $t, this run $tier"; }; continue; fi
    if [[ "$s" != "$scope" ]]; then (( rank >= 3 )) || { rank=3; why="$5 scope differs: record ${osha:0:12} has $s, this run $scope"; }; continue; fi
    git -C "$1" merge-base --is-ancestor "$omb" "$2" 2>/dev/null || { rank=4; why="merge-base ${omb:0:12} of record ${osha:0:12} not an ancestor"; continue; }
    best="$k $omb $osha"; bk=$k
  done <<<"$4"
  [[ -n "$best" ]] && { printf '%s' "$best"; return 0; }
  printf '%s' "$why"; return 1
}
# <tree> <part> <record base> <land base> <from> <to> -> the part's inputs of
# the entry <from>..<to> that the other changes touch, one per line; nothing
# = disjoint. rc 1 (and a "git-error:" line) when any git call fails: the
# caller then runs the part, it never reads a failed call as "disjoint"
# (SPL-9086 W1). The other changes: <record base>..<land base> (master's new
# commits) and the stack around the entry, <land base>..<from> and
# <to>..HEAD. Shared, each one line:
#   - a file of the entry under the part's paths;
#   - any part path outside csi-spl-orc/ (the orc map's --ext-paths, the go
#     toolchain of orc-features): nothing maps it to a test, so it is shared;
#   - orc-features: a file in a features/<f>/ the entry also changes;
#   - a test file (*.tst.sh, test-*.sh) that names a non-.md file of the
#     entry by its basename, its stem or a function it defines (5+
#     characters: the orc map's and the feature map's keys);
#   - any other file of a tests/ dir or directly under features/ (helpers,
#     runners, maps: every test reads them);
#   - the other way round (SPL-9086 W2a): a non-.md file of the entry under
#     the part's paths that names a file the other changes touch, anywhere
#     in the repo, or a function such a file defines. It runs also when none
#     of the other changes is under the part's paths (round 3 W1): only "the
#     other changes touch nothing at all" returns disjoint before it.
# api, wui and wui-e2e have no name map: each file of the other changes under
# the part's paths (globs too) or its outside inputs is shared, whatever the
# entry changed.
_pp_carry_shared() {
  local tree="$1" mine all theirs ef f keys
  local -a paths; read -r -a paths <<<"$(_pp_paths "$2")"
  (( ${#paths[@]} )) || return 0
  ef="$(git -C "$tree" diff --name-only --no-renames "$5" "$6")" || { echo "git-error: diff $5 $6"; return 1; }
  mine="$(_pp_carry_under "$ef" "${paths[@]}")"
  all="$(_pp_carry_theirs "$tree" "$3" "$4" "$5" "$6")" || { echo "git-error: the other changes"; return 1; }
  [[ -n "$all" ]] || return 0
  if [[ "$2" != orc && "$2" != orc-features ]]; then
    local -a ext; read -r -a ext <<<"$(_pp_carry_ext "$2")"
    while IFS= read -r f; do
      if _pp_touches "$f" "${paths[@]}" "${ext[@]}" || _pp_carry_scanned "$tree" "$2" "$3" "$f"; then echo "$f"; fi
    done <<<"$all"
    return 0
  fi
  theirs="$(_pp_carry_under "$all" "${paths[@]}")"
  [[ -z "$theirs" ]] || _pp_carry_shared_theirs "$tree" "$2" "$mine" "$theirs" "$ef"
  [[ -n "$mine" ]] || return 0
  keys="$(_pp_carry_keys "$tree" "$all")"
  [[ -n "$keys" ]] || return 0
  while IFS= read -r f; do
    [[ -n "$f" && "$f" != *.md && -f "$tree/$f" ]] || continue
    grep -qwFf <(printf '%s\n' "$keys") "$tree/$f" 2>/dev/null && echo "$f"
  done <<<"$mine"
  return 0
}
# The files a part's verdict reads outside its _pp_paths (SPL-9538): no change
# selects the part by them, so only the carry check asks. Who reads what: the
# table in csi-spl-doc/doc/md/pre-push-gate.md. A new outside path in a
# test of the part fails check-pre-push-carry-share.tst.sh case 12 until it is
# here; a file that a sourced script sources in turn is found by hand only.
_pp_carry_ext() {  # <part>
  local orc=csi-spl-orc/src/bash
  case "$1" in
    api|api-pg) echo "csi-spl-cnf/csi-spl docker-compose.yml example.env.yaml .github/workflows/10_ci-quality.yml csi-spl-wui" \
      "csi-spl-orc/lib/bash/funcs $orc/run $orc/features/spawn-agents/lib $orc/tests/fixtures/i18n-mask csi-spl-orc/cnf/public-dataset" \
      "csi-spl-iac/lib/bash/funcs" ;;
    wui) echo "csi-spl-cnf/csi-spl example.env.yaml" ;;
    wui-e2e) echo "csi-spl-cnf/csi-spl csi-spl-doc/blog csi-spl-doc/specs $orc/run/spl-spec-progress.func.sh" \
      "$orc/scripts/wui-e2e-fonts.conf $orc/scripts/perf-budget.py $orc/scripts/render-wui-firebase-json.sh" \
      "csi-spl-api/src/go/spool-hub-api/internal/hub/openapi.json" \
      "csi-spl-api/src/go/spool-hub-api/internal/auth/testdata/sign_in_landing.json" ;;
  esac
}
# <tree> <part> <record base> <file> -> rc 0 when a test of the part scans
# whole trees for a text and this file holds it (listing the trees would run
# the part at nearly every land). A file that is there but cannot be read
# counts as holding it.
#   api: go-cache-throwaway.tst.sh reads each script that names GOMODCACHE;
#   wui: typecheck-heap.test.mjs reads the iac and orc run actions for a direct
#     type check or a NODE_OPTIONS (the bracket keeps this line out of its scan);
#   wui: a file that is gone: _pp_wui_external lists only what is in the tree;
#   wui, wui-e2e: the bundle and public-docs-sync.test.mjs hold every public *.md.
_pp_carry_scanned() {
  local re
  case "$2:$4" in
    wui:*.md|wui-e2e:*.md) _pp_carry_md_public "$1" "$3" "$4" && return 0 ;;&
    wui:*) [[ -e "$1/$4" ]] || return 0 ;;&
    api:csi-spl-*/src/bash/*.sh|api-pg:csi-spl-*/src/bash/*.sh) re=GOMODCACHE ;;
    wui:csi-spl-iac/src/bash/run/*.sh|wui:csi-spl-orc/src/bash/run/*.sh) re='typecheck|vue-ts[c]|NODE_OPTIONS' ;;
    *) return 1 ;;
  esac
  [[ -e "$1/$4" ]] || return 1
  grep -qE "$re" "$1/$4" 2>/dev/null; (( $? != 1 ))
}
# <tree> <record base> <file.md> -> rc 0 when the doc is marked public in the
# tree or was at the record's base (sync-public-docs.mjs; any such line counts,
# which only runs the part more often), or when either cannot be read.
_pp_carry_md_public() {
  local re='^[[:space:]]*(<!--[[:space:]]*)?public:[[:space:]]*true' was
  if [[ -e "$1/$3" ]]; then grep -qE "$re" "$1/$3" 2>/dev/null; (( $? == 1 )) || return 0; fi
  was="$(git -C "$1" ls-tree "$2" -- "$3" 2>/dev/null)" || return 0
  [[ -n "$was" ]] || return 1
  was="$(git -C "$1" cat-file blob "$2:$3" 2>/dev/null)" || return 0
  grep -qE "$re" <<<"$was"
}
# <tree> <part> <mine> <theirs> <entry files> -> _pp_carry_shared's checks of
# the other changes under the part's paths (<theirs>, not empty)
_pp_carry_shared_theirs() {
  local tree="$1" mine="$3" theirs="$4" f keys feat=csi-spl-orc/src/bash/features/
  [[ -z "$mine" ]] || comm -12 <(sort -u <<<"$mine") <(printf '%s\n' "$theirs")
  grep -v '^csi-spl-orc/' <<<"$theirs"
  [[ "$2" == orc-features ]] && _pp_carry_feat_dirs "$mine" "$theirs"
  keys="$(_pp_carry_keys "$tree" "$5")"
  while IFS= read -r f; do
    case "${f##*/}" in
      *.tst.sh|test-*.sh)
        [[ -n "$keys" && -f "$tree/$f" ]] && grep -qwFf <(printf '%s\n' "$keys") "$tree/$f" 2>/dev/null && echo "$f" ;;
      *) [[ "$f" == */tests/* || ( "$f" == "$feat"* && "${f#"$feat"}" != */* ) ]] && echo "$f" ;;
    esac
  done <<<"$theirs"
  return 0
}
# <files> <path...> -> the files (newline list) under one of the paths
_pp_carry_under() {
  local files="$1"; shift
  awk -v ps="$*" 'BEGIN { n = split(ps, p, " ") }
    NF { for (i = 1; i <= n; i++) if ($0 == p[i] || index($0, p[i] "/") == 1) { print; next } }' <<<"$files"
}
# <tree> <record base> <land base> <from> <to> -> every file the other changes
# touch, sorted; rc 1 when a git call fails
_pp_carry_theirs() {
  local t="$1" r out acc
  acc="$(git -C "$t" diff --name-only --no-renames "$2" "$3")" || return 1
  for r in "$2..$3" "$3..$4" "$5..HEAD"; do
    out="$(git -C "$t" log --no-merges --format= --name-only --no-renames "$r")" || return 1
    acc+=$'\n'"$out"
  done
  sed '/^$/d' <<<"$acc" | sort -u
}
# <mine> <theirs> -> each file of theirs in a features/<f>/ dir mine changes too
_pp_carry_feat_dirs() {
  local feat=csi-spl-orc/src/bash/features/ f d fdirs=""
  while IFS= read -r f; do
    [[ "$f" == "$feat"*/* ]] || continue
    d="${f#"$feat"}"; fdirs+=" ${d%%/*} "
  done <<<"$1"
  [[ -n "$fdirs" ]] || return 0
  while IFS= read -r f; do
    [[ "$f" == "$feat"*/* ]] || continue
    d="${f#"$feat"}"; [[ "$fdirs" == *" ${d%%/*} "* ]] && echo "$f"
  done <<<"$2"
  return 0
}
# <tree> <files> -> the names a test would select those files by, one per line
# A test file (*.tst.sh, test-*.sh) gives its file name and stem only: no other
# file sees the functions it defines unless it sources it, by that name. Its
# local helpers (do_log, check, refused, state) read as a shared input in 9 of
# 9 land runs that had a review record (SPL-9523).
_pp_carry_keys() {
  local f b s
  while IFS= read -r f; do
    [[ -n "$f" && "$f" != *.md ]] || continue
    b="${f##*/}"; s="${b%.func.sh}"; s="${s%.inc.sh}"; s="${s%.tst.sh}"; s="${s%.sh}"; s="${s%.*}"
    printf '%s\n' "$b"; (( ${#s} >= 5 )) && printf '%s\n' "$s"
    [[ "$b" == *.tst.sh || "$b" == test-*.sh ]] && continue
    [[ "$b" == *.sh && -f "$1/$f" ]] && sed -nE 's/^[[:space:]]*(function[[:space:]]+)?([A-Za-z_][A-Za-z0-9_:-]{4,})[[:space:]]*\(\)[[:space:]]*\{?.*$/\2/p' "$1/$f"
  done <<<"$2"
  return 0
}

# One verdict line per part, so an audit of a push answers itself.
# Builtins only: date + dirname + mkdir on every line were about half the
# execs of a gate test run, and a fork costs most on a loaded CI runner.
# Guard: tests/check-pre-push-verdict-forks.tst.sh.
_pp_verdict() {  # <part> <VERDICT> <secs> [detail]
  local who="${SPOOL_AGENT_ID:-${USER:-$(id -un 2>/dev/null)}}"
  local now dir="${_PP_LOG%/*}"
  TZ=UTC printf -v now '%(%FT%TZ)T' -1
  [[ -z "$dir" || "$dir" == "$_PP_LOG" || -d "$dir" ]] || mkdir -p "$dir" 2>/dev/null || true
  local sw=""; [[ "${_PP_SLOT_WAIT:-0}" -gt 0 ]] && sw=" slot-wait=${_PP_SLOT_WAIT}s"
  [[ -n "${_PP_SLOT_SKIP:-}" ]] && sw+=" slot=skip-p50"
  [[ "$2" == FAIL || "$2" == INCONCLUSIVE ]] && [[ -n "${_PP_CB_LANE:-}" ]] && _pp_cb_note "$1" "${4:-}" "$2"
  printf '%s\n' "$now $who PART $1 $2 ${3}s tree=$_PP_TOP HEAD=$_PP_HEAD tier=${_PP_TIER:-fast}${_PP_REF:+ ref=$_PP_REF lane=${_PP_LANE:--}}${4:+ $4}$sw" >>"$_PP_LOG" 2>/dev/null || true
}

# The Postgres rule (spec 206 F1, SPL-7810; SPL-9248): a change these paths
# hold runs the hub Postgres tests, here as the fast tier's api-pg part and in
# CI as the hub-pg job (ci-hub-pg-need.sh reads this same rule). Before
# SPL-9248 they ran before a land only under PRE_PUSH_TIER=full set by hand,
# which ran the whole orc suite too: 57 min and not done (SPL-9242, n=1).
_PP_PG_PATHS="csi-spl-rdb csi-spl-api/src/go/spool-hub-api/internal/store csi-spl-api/src/go/spool-hub-api/internal/auth"
_PP_REVIEW_PARTS_DEFAULT="hygiene stale-tree owner-orders commit-links arch diff-cap lint-*"
_pp_pg_need() {  # <tree> <base> -> "run <why>" | "none <why>"
  local ch p
  ch="$(_pp_changed "$1" "$2")" || { echo "run cannot diff against '$2' (unknown ref, no merge base or a failed git listing)"; return 0; }
  for p in $_PP_PG_PATHS; do
    _pp_touches "$ch" "$p" && { echo "run touches $p"; return 0; }
  done
  echo "none touches no store, auth or rdb path"
}
# After the plan: one line on the Postgres tests, read by do_spl_review_ready.
_pp_pg_line() {
  [[ "$_PP_TIER" != full && -n "$_PP_PG" ]] || return 0
  if [[ " $_PP_REVIEW_CUT " == *" api-pg "* ]]; then echo "PRE_PUSH_PG cut (${_PP_PG#* }; the land gate runs them)"
  else echo "PRE_PUSH_PG ${_PP_PG%% *} (${_PP_PG#* })"; fi
}
# Sets the caller's _PP_TIER (auto resolved), _PP_REF and _PP_LANE; rc 2 on a bad value.
_pp_ref_tier_setup() {
  _PP_REF="${PRE_PUSH_REF:-other}"
  case "$_PP_REF" in review|master|other) ;; *) do_log "FATAL pre-push: PRE_PUSH_REF must be review, master or other (got '$_PP_REF')"; return 2 ;; esac
  _PP_LANE="${AGENT_ID:-${SPOOL_AGENT_ID:--}}"
  [[ "$_PP_LANE" =~ ^[A-Za-z0-9@._-]+$ ]] || _PP_LANE=-
  case "$_PP_TIER" in fast|full) return 0 ;; auto) ;; *) do_log "FATAL pre-push: PRE_PUSH_TIER must be fast, full or auto (got '$_PP_TIER')"; return 2 ;; esac
  # The quick tests of the changed area, plus the Postgres tests when the diff
  # asks for them (_pp_pg_need); CI runs the full tier (owner HUM-10
  # 2026-12-14, SPL-7958; 2026-12-23, SPL-9248). PRE_PUSH_TIER=full by hand
  # still runs it here.
  _PP_TIER=fast
  do_log "INFO pre-push: PRE_PUSH_TIER=auto -> fast (quick tests of the changed area, the Postgres tests on a store, auth or rdb change; CI runs the full tier, SPL-7958, SPL-9248)"
}
# A review push keeps only the cheap correctness parts (PRE_PUSH_REVIEW_PARTS);
# the land gate runs the rest on the tree that is pushed. Sets the caller's
# parts and _PP_REVIEW_CUT (the parts it dropped, logged SKIP-review).
_pp_review_cut() {
  local keep="${PRE_PUSH_REVIEW_PARTS:-$_PP_REVIEW_PARTS_DEFAULT}" p k kept=""
  _PP_REVIEW_CUT=""
  [[ "$_PP_REF" == review && "$keep" != all ]] || return 0
  for p in $parts; do
    for k in $keep; do
      # shellcheck disable=SC2053 # k may be a glob (lint-*)
      if [[ "$p" == "$k" ]] || { [[ "$k" == *'*'* && "$p" == $k ]] && [[ " ${PRE_PUSH_SLOT_PARTS-$_PP_SLOT_PARTS} " != *" $p "* ]]; }; then
        kept+=" $p"; continue 2
      fi
    done
    _PP_REVIEW_CUT+=" $p"
  done
  parts="${kept# }"; _PP_REVIEW_CUT="${_PP_REVIEW_CUT# }"
  [[ -z "$_PP_REVIEW_CUT" ]] || echo "PRE_PUSH_REVIEW cut=${_PP_REVIEW_CUT// /,} -- the land gate runs them (PRE_PUSH_REVIEW_PARTS=all keeps them)"
}

# The heavy parts take one of the box's gate slots (SPL-7125,
# csi-spl-iac/lib/bash/funcs/gate-slot.func.sh): at most N of them run at once
# on a box, across every tree and user; the rest wait, and a waiting run names
# the holders. The cheap parts (hygiene, the lint scanners but gosec) never
# wait. The wait is not part time: the PART line carries it as slot-wait=<s>.
# A part never runs without its slot (SPL-7428): past SPL_GATE_SLOT_WAIT_MAX
# the take is refused (rc 3, PRE_PUSH_SLOT_ON_MAX=run restores the old
# unslotted run) and _pp_run FAILs the part as SLOT-BUSY; every later slot
# part of the same run is refused at once instead of waiting again.
# One slot per run (SPL-9019): a gate run (_pp_run_parts) takes its slot at
# its first slot part that runs and keeps it for every later part, then frees
# it after its last slot part, at its first failed part (SPL-9449, _pp_stopped),
# at the end of the run, or on INT/TERM/HUP (_pp_interrupted).
# Measured before it (c-934, one box, 24 h): 37 of 141 gate
# runs waited for a slot, 11.3 h in all, and 13 of them waited at 2..3 parts,
# as each part freed its slot and queued again behind later arrivals. A
# cached, SKIP or skip-p50 part never waits: it runs before the run has its
# slot without one, or after it under the run's slot. The held slot's .who
# names the part it runs (gate_slot_relabel). _pp_run alone (the part tests)
# frees its slot after its part, as before.
_PP_SLOT_PARTS="api api-pg iac iac-cross orc orc-features wui wui-e2e lint-gosec"
# orc-features takes its gate slot FIRST, then the box's orc-features lock
# (SPL-8572, check-pre-push-features.func.sh: one orc-features run per box at
# a time). The other order inverted the priorities (SPL-8972, n=1): a plain
# run took the lock, then waited hours for a plain slot, and two land turns
# queued behind it on the lock while the land-reserve slot stood free. Slot
# first, the lock holder always holds a slot and is running, so a lock wait
# is at most one orc-features run, a land turn takes its reserve slot and then
# leads the lock's line, and nothing deadlocks (the holder waits for nothing).
# The cost: a run waiting for the lock holds its slot meanwhile. The lock wait
# counts as slot wait; a lock refused past its wait max FAILs the part as
# SLOT-BUSY like a refused slot.
# Under the run's held slot (SPL-9019, _PP_HOLD_FD) the order is the same:
# _pp_slot_take_gs returns at once on the held slot, then the part waits for
# the lock while it holds that slot. That cannot deadlock either: every lock
# holder took its slot before the lock and drops the lock after its part
# (_pp_slot_drop in _pp_run), so it never waits for a slot. (The SPL-9019
# take freed the held slot to queue for the lock, then queued for a slot
# again: lock-then-slot, the inversion above.)
# On lock rc 3 _pp_slot_drop runs, never _pp_slot_hold_end: _pp_slot_drop
# frees a slot this part took for itself (_pp_run alone, or a run that holds
# none) and keeps the run's held slot, as the refusal is the lock's, not the
# slot's: the run's later slot parts go on in that slot without a new wait,
# and _pp_run_parts ends the hold after its last slot part, as for any part.
_pp_slot_take() {  # <part> <tree>; rc 3 = refused, no slot, do not run
  local rc=0 sw
  _PPF_LOCK_REFUSED=""
  _pp_slot_take_gs "$@" || return $?
  [[ "$1" == orc-features ]] || return 0
  declare -F _ppf_lock_take >/dev/null || return 0
  sw="${_PP_SLOT_WAIT:-0}"
  _ppf_lock_take "$2" || rc=$?
  _PP_WAIT_SUM=$(( ${_PP_WAIT_SUM:-0} + ${_PPF_LOCK_WAITED:-0} ))
  if (( rc == 3 )); then
    _pp_slot_drop
    _PPF_LOCK_REFUSED=1
  fi
  _PP_SLOT_WAIT=$(( sw + ${_PPF_LOCK_WAITED:-0} ))
  return "$rc"
}
_pp_slot_take_gs() {  # <part> <tree>; the gate-slot take (SPL-7125)
  local rc=0
  _PP_SLOT_WAIT=0
  _PP_SLOT_SKIP=""
  [[ -n "$1" && " ${PRE_PUSH_SLOT_PARTS-$_PP_SLOT_PARTS} " == *" $1 "* ]] || return 0
  if [[ -n "${_PP_HOLD_FD:-}" ]]; then  # the run's slot (SPL-9019): no second wait
    export SPL_GATE_SLOT_HELD="$_PP_HOLD_FILE"
    declare -F gate_slot_relabel >/dev/null && gate_slot_relabel "$_PP_HOLD_FILE" "pre-push $1 ${2##*/}"
    return 0
  fi
  _pp_ls_take "$1"; rc=$?; (( rc == 1 )) || return "$rc"; rc=0  # lane shares ON: no slot (SPL-8315)
  _pp_slot_skip "$1" && return 0
  [[ -n "${_PP_SLOT_REFUSED:-}" ]] && return 3
  if ! declare -F gate_slot_acquire >/dev/null; then
    # shellcheck source=../../../lib/bash/funcs/gate-slot.func.sh
    . "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && cd ../../.. && pwd)/lib/bash/funcs/gate-slot.func.sh"
  fi
  SPL_GATE_SLOT_ON_MAX="${PRE_PUSH_SLOT_ON_MAX:-refuse}" gate_slot_acquire "pre-push $1 ${2##*/}" || rc=$?
  _PP_SLOT_WAIT="${GATE_SLOT_WAITED:-0}"
  _PP_WAIT_SUM=$(( ${_PP_WAIT_SUM:-0} + _PP_SLOT_WAIT ))
  [[ "$rc" -eq 3 ]] && { _PP_SLOT_REFUSED=1; return 3; }
  # a gate run keeps it for its next parts (SPL-9019); a capped run holds none
  [[ -n "${_PP_SLOT_HOLD:-}" && -n "${GATE_SLOT_FD:-}" ]] && _PP_HOLD_FD="$GATE_SLOT_FD" _PP_HOLD_FILE="$GATE_SLOT_FILE"
  return 0
}
# Frees the slot the gate run holds (SPL-9019); a no-op when it holds none.
# The run's own fd and file, as a part run in this shell may have reset
# GATE_SLOT_FD with an acquire of its own.
_pp_slot_hold_end() {
  [[ -n "${_PP_HOLD_FD:-}" ]] || return 0
  GATE_SLOT_FD="$_PP_HOLD_FD" GATE_SLOT_FILE="$_PP_HOLD_FILE"
  _PP_HOLD_FD="" _PP_HOLD_FILE=""
  declare -F gate_slot_release >/dev/null && gate_slot_release
  return 0
}
_pp_slot_drop() {
  declare -F _ppf_lock_drop >/dev/null && _ppf_lock_drop
  _pp_ls_drop
  [[ -n "${_PP_HOLD_FD:-}" ]] || { declare -F gate_slot_release >/dev/null && gate_slot_release; }
  _PP_SLOT_WAIT=0
  [[ -n "${_PP_SLOT_SKIP:-}" ]] && unset SPL_GATE_SLOT_HELD
  _PP_SLOT_SKIP=""
}
# The first failed part frees the slot (SPL-9449, owner HUM-10 msg 2764b70c):
# once a part of a gate run ends with a NEW failure (one _PP_FAILED counts: the
# run is a FAIL whatever follows), _pp_run_parts sets _PP_STOP to it, frees the
# run's slot and starts no further slot part. A refusal (SLOT-BUSY, RUN-BUDGET:
# the part did not run) and a WARN (pre-existing, trunk slow) stop nothing.
# Each slot part left out is recorded NRUN / NOT-RUN: never a pass, never
# cached, never carried, so it runs next time. A part that takes no slot still
# gives its verdict: a cheap one, a cached or carried green, a missing tool, a
# skip-p50 part.
_pp_stopped() {  # <part> -> rc 0 when the stopped run leaves it out
  [[ -n "${_PP_STOP:-}" && -n "$1" && " ${PRE_PUSH_SLOT_PARTS-$_PP_SLOT_PARTS} " == *" $1 "* ]] || return 1
  ! ( _pp_slot_skip "$1" ) >/dev/null  # a subshell: the take itself sets the skip
}
_pp_not_run() {  # <label> <part>
  _pp_record "$1 (NOT RUN: stopped after FAIL $_PP_STOP)" "NRUN" 0
  _pp_verdict "$2" NOT-RUN 0 "stopped-after-FAIL=$_PP_STOP"
  _PP_NOT_RUN+="${_PP_NOT_RUN:+,}$2"
  do_log "WARN pre-push: NOT RUN $1: stopped after FAIL $_PP_STOP -- no verdict on it, it runs on the next gate run"
}
# A short part takes no slot (SPL-7705): a slot part whose p50 run time in
# this box user's gate log (_PP_LOG, its last slot_skip.last_n PASS lines of
# this run's tier, at least slot_skip.min_n of them) is under
# slot_skip.p50_s runs at once. Only PASS counts: a FAIL may be a 0 s
# missing tool or a syntax error, and 5 of them made wui read p50 0 s (R7
# a-827 W1). Only the same tier counts: full runs 6x..10x longer (W2). Measured before it on one box, 2026-12-01..12-11: iac-cross ran p50
# 5 s (n=1275) and waited 439970 s for a slot in all, more than any heavy
# part; its CPU is ~20 s a run (user 13.6 + sys 6.9, n=3, load1 ~44 on 16
# cpus). The cnf is env.prepush.slot_skip; PRE_PUSH_SLOT_SKIP_P50 wins, 0 =
# every slot part queues. The PART line carries slot=skip-p50. It exports
# SPL_GATE_SLOT_HELD=skip, so the suite the part starts (iac-cross runs the
# iac run-all-tests.sh) does not queue inside it; _pp_slot_drop unsets it.
# The first gate_slot_acquire under it consumes the marker (R7 a-827 N2),
# so a heavy run that suite starts in turn still queues.
_pp_slot_skip() {  # <part> -> rc 0 when it runs without a slot
  local k v max=0 min=5 last=50 p50 n
  [[ -z "${SPL_GATE_SLOT_HELD:-}" ]] || return 1  # an outer holder: no queue anyway
  while read -r k v; do
    case "$k" in p50_s) max="$v" ;; min_n) min="$v" ;; last_n) last="$v" ;; esac
  done < <(_pp_budget_table "$(_pp_budget_cnf)" slot_skip)
  max="${PRE_PUSH_SLOT_SKIP_P50:-$max}"
  [[ "$max" =~ ^[1-9][0-9]*$ && "$min" =~ ^[1-9][0-9]*$ && "$last" =~ ^[1-9][0-9]*$ ]] || return 1
  read -r p50 n < <(_pp_part_p50 "$1" "$last")
  [[ "${n:-}" =~ ^[0-9]+$ && "$n" -ge "$min" && "$p50" -lt "$max" ]] || return 1
  _PP_SLOT_SKIP=1
  export SPL_GATE_SLOT_HELD=skip
  echo "pre-push: $1 takes no gate slot: its p50 here is ${p50}s over its last $n runs, under ${max}s (cnf env.prepush.slot_skip.p50_s)"
}
_pp_part_p50() {  # <part> <last n> -> "<p50 s> <n>" of its PASS lines of this tier in _PP_LOG
  [[ -r "${_PP_LOG:-}" ]] || return 1
  tail -n 20000 "$_PP_LOG" 2>/dev/null | awk -v p="$1" -v w="$2" -v tier="tier=${_PP_TIER:-fast}" '
    $3 == "PART" && $4 == p && $5 == "PASS" && $6 ~ /^[0-9]+s$/ && (" " $0 " ") ~ (" " tier " ") { a[n++ % w] = $6 + 0 }
    END { m = n < w ? n : w; for (i = 0; i < m; i++) print a[i] }' \
    | sort -n | awk '{ v[NR] = $1 } END { if (NR) print v[int((NR + 1) / 2)], NR }'
}

# pnpm is often a user-local install (~/.local/bin) not on the minimal PATH a
# git hook or a `sudo -u <box-user> env` shell sees, so resolve it explicitly
# before deciding it is missing.
_pp_pnpm() {
  local c; c="$(command -v pnpm 2>/dev/null)" && { printf '%s' "$c"; return 0; }
  local p
  for p in "$HOME/.local/bin/pnpm" /usr/local/bin/pnpm /usr/bin/pnpm; do
    [[ -x "$p" ]] && { printf '%s' "$p"; return 0; }
  done
  return 1
}

# The tools a part needs, checked BEFORE it runs. A missing tool used to fail
# the part on HEAD and on trunk alike, which read as "pre-existing" and let the
# push through untested (rc=127 'yq: command not found', CLE-77820). Prints one
# "<tool> -- <fix>" line per missing tool.
_pp_missing_tools() {  # <part> <tree>
  local part="$1" tree="$2"
  _pp_need() { command -v "$1" >/dev/null 2>&1 || echo "$1 -- $2"; }
  case "$part" in
    hygiene|arch|diff-cap)
      _pp_need yq "install mikefarah yq v4 (https://github.com/mikefarah/yq) into /usr/local/bin" ;;
    iac|iac-cross)
      _pp_need yq "install mikefarah yq v4 (https://github.com/mikefarah/yq) into /usr/local/bin"
      _pp_need jq "apt-get install jq"
      _pp_need python3 "apt-get install python3" ;;
    orc)
      _pp_need yq "install mikefarah yq v4 (https://github.com/mikefarah/yq) into /usr/local/bin"
      _pp_need jq "apt-get install jq"
      _pp_need timeout "apt-get install coreutils" ;;
    wui-vendor) _pp_need grep "install grep" ;;
    wui-lang-review)
      _pp_need jq "apt-get install jq"
      _pp_need python3 "apt-get install python3" ;;
    blog)
      _pp_need yq "install mikefarah yq v4 (https://github.com/mikefarah/yq) into /usr/local/bin"
      _pp_need jq "apt-get install jq"
      _pp_need perl "apt-get install perl" ;;
    cnf)
      _pp_need yq "install mikefarah yq v4 (https://github.com/mikefarah/yq) into /usr/local/bin"
      _pp_need jq "apt-get install jq"
      _pp_tpl_gen_fault "$tree" ;;
    wui)
      _pp_pnpm >/dev/null || echo "pnpm -- corepack enable pnpm, or install it into ~/.local/bin"
      _pp_need node "install Node (the version in csi-spl-wui/package.json engines)" ;;
    orc-features) _pp_need tmux "apt-get install tmux (the spawn-agents tests drive a private tmux server)" ;;
    wui-e2e)
      _pp_pnpm >/dev/null || echo "pnpm -- corepack enable pnpm, or install it into ~/.local/bin"
      _pp_need node "install Node (the version in csi-spl-wui/package.json engines)"
      _pp_need python3 "apt-get install python3 (the mock api)"
      _pp_need curl "apt-get install curl"
      [[ -n "${CHROME_PATH:-}" ]] || command -v google-chrome >/dev/null 2>&1 || command -v chromium >/dev/null 2>&1 \
        || echo "google-chrome -- install Chrome (the CI runners use /usr/bin/google-chrome), or set CHROME_PATH" ;;
    api|api-pg)
      _pp_need yq "install mikefarah yq v4 (https://github.com/mikefarah/yq) into /usr/local/bin"
      ( export GOTOOLCHAIN=local
        # shellcheck source=/dev/null
        source "$tree/csi-spl-api/src/bash/use-go-toolchain.sh" 2>/dev/null && spl_export_go_path 2>/dev/null
        command -v go >/dev/null 2>&1 ) \
        || echo "go -- install the Go in csi-spl-api/src/go/spool-hub-api/go.mod under /usr/local/go<ver>"
      [[ "${_PP_TIER:-fast}" == full || "$part" == api-pg ]] && { _pp_need gcc "apt-get install gcc (go test -race needs cgo)"; }
      # never a silent skip (SPL-9248): hub-pg.tst.sh itself says whether it has a Postgres
      if [[ "$part" == api-pg ]]; then
        bash "$tree/csi-spl-api/src/bash/tests/hub-pg.tst.sh" --have-postgres >/dev/null 2>&1 \
          || echo "postgres -- this change needs the Postgres tests: install the server binaries (apt-get install postgresql), or docker pull ${SPOOL_TEST_PG_IMAGE:-postgres:16-alpine}"
        return 0
      fi
      [[ "${_PP_TIER:-fast}" == full ]] && { _pp_need docker "install docker and pull postgres:16-alpine (hub-pg)"; } ;;
    lint-*) _ppl_missing "$part" ;;
  esac
  return 0
}

# Every part runs under a hard timeout so the hook can never block a push
# forever: `timeout` returns 124, reported as "TIMED OUT", never a hang.
# The budgets are cnf, not code (SPL-5574): see "The part budgets" below.
# hygiene is ~2 s and cannot hang, so it runs directly (no timeout, no subshell).
# The fleet rules drift check (csi-spl-orc, csi-spl-doc/doc/md/fleet-rules-index.md)
# rides along: read-only, 1.0..1.7 s, red when two rule copies disagree.
# So does the qto doc map check (SPL-2164): read-only, 0.5..0.7 s, red when an
# exported md file and the qto doc map disagree. For the exported files this
# push changes, and only those, it also compares the text with the qto doc on
# the hub (SPL-10442): red on a hand edit, a WARN "NOT RUN" when the hub or the
# desk does not answer (QTO_DRIFT_TIMEOUT, 60 s), no hub call when none changed.
# The three run at once (perf round 11, row 03): three reads of one tree, and
# none reads another's result. The two drift checks run in the background,
# each into its own file (never the part's stdout: that is _pp_capture's tee
# pipe, SPL-3907), beside do_check_dist_hygiene in the foreground. Their
# outputs are printed after it, in the old order, and fold into rc as before.
# The part runs in-process, inside _pp_run_parts' INT/TERM/HUP traps: a signal
# stops both jobs' whole trees, removes their dir, then goes to those traps.
# The commit messages too (SPL-5613): a push publishes them, the file sweep
# never reads them: PRE_PUSH_BASE..HEAD, handed to do_check_dist_hygiene as
# HYGIENE_MSG_RANGES (it runs do_check_commit_msg_hygiene over them).
# The pre-push hook also sweeps the exact pushed ranges itself, on every push
# path (wip and override included), so this part covers the hand run.
_pp_part_hygiene() {
  local rc=0 drift="$1/csi-spl-orc/src/bash/run/check-fleet-rules-drift.func.sh"
  local qto="$1/csi-spl-orc/src/bash/run/check-qto-doc-drift.func.sh"
  local mr="${PRE_PUSH_BASE:-origin/master}..HEAD" hyg_d hyg_j1="" hyg_j2="" hyg_traps
  git -C "$1" rev-parse -q --verify "${PRE_PUSH_BASE:-origin/master}^{commit}" >/dev/null 2>&1 ||
    { echo "hygiene: WARN unknown base '${PRE_PUSH_BASE:-origin/master}' -- no outgoing commit messages swept"; mr=""; }
  hyg_d="$(mktemp -d)" || return 1
  hyg_traps="$(trap -p HUP INT TERM)"
  trap '_pp_hygiene_signal HUP' HUP
  trap '_pp_hygiene_signal INT' INT
  trap '_pp_hygiene_signal TERM' TERM
  if [[ -r "$drift" ]]; then
    # shellcheck source=/dev/null
    { ( source "$drift" && FLEET_RULES_TREE="$1" do_check_fleet_rules_drift )
      echo "$?" >"$hyg_d/fleet.rc"; } >"$hyg_d/fleet.out" 2>&1 </dev/null &
    hyg_j1=$!
  fi
  if [[ -r "$qto" ]]; then
    # shellcheck source=/dev/null
    { ( unset QTO_DRIFT_FILES
        if chg="$(_pp_changed "$1" "${PRE_PUSH_BASE:-origin/master}")"; then export QTO_DRIFT_FILES="$chg"
        else echo "hygiene: WARN qto push check NOT RUN: no list of changed files against '${PRE_PUSH_BASE:-origin/master}'"; fi
        source "$qto" && QTO_DRIFT_TREE="$1" QTO_DRIFT_LIVE=0 do_check_qto_doc_drift )
      echo "$?" >"$hyg_d/qto.rc"; } >"$hyg_d/qto.out" 2>&1 </dev/null &
    hyg_j2=$!
  fi
  HYGIENE_TREE="$1" HYGIENE_MSG_RANGES="$mr" do_check_dist_hygiene || rc=$?
  [[ -z "$hyg_j1" ]] || { wait "$hyg_j1"; _pp_hygiene_verdict "$hyg_d/fleet" || rc=1; }
  [[ -z "$hyg_j2" ]] || { wait "$hyg_j2"; _pp_hygiene_verdict "$hyg_d/qto" || rc=1; }
  rm -rf "$hyg_d"
  trap - HUP INT TERM
  [[ -z "$hyg_traps" ]] || eval "$hyg_traps"
  return "$rc"
}
# A drift job's verdict: its output, then 0 only for a recorded rc of 0 (a
# missing rc file is a failure, as a failed check was before).
_pp_hygiene_verdict() {  # <dir>/<name>
  cat "$1.out" 2>/dev/null
  [[ "$(cat "$1.rc" 2>/dev/null)" == 0 ]]
}
# The hygiene part's HUP/INT/TERM handler. It stops each drift job's whole
# tree (a kill of the job pid alone leaves the python3 of
# check-qto-doc-drift.func.sh running), removes the dir, puts the caller's
# traps back and sends itself the signal, so the caller's handler (or the
# default action) runs. Reads the part's hyg_* locals.
_pp_hygiene_signal() {  # <HUP|INT|TERM>
  local p pids=""
  # shellcheck source=/dev/null
  declare -F _pp_proc_tree >/dev/null || . "$(dirname "${BASH_SOURCE[0]}")/stop-pre-push.func.sh"
  for p in $hyg_j1 $hyg_j2; do pids+=" $(_pp_proc_tree "$p")"; done
  for p in $pids; do kill -TERM "$p" 2>/dev/null; done
  for p in $hyg_j1 $hyg_j2; do wait "$p" 2>/dev/null; done
  rm -rf "$hyg_d"
  trap - HUP INT TERM
  [[ -z "$hyg_traps" ]] || eval "$hyg_traps"
  kill -s "$1" "$BASHPID"
}
# The part budgets (s) are ONE cnf table, env.prepush.part_budget_s in
# csi-spl-cnf/csi-spl/all.env.yaml (rendered into <env>.env.json by tpl-gen),
# each the measured p95 x 1.5 of do_report_pre_push_part_times; the table's
# comment holds the measurement. Their history (the hand-measured bases of
# SPL-5238, SPL-5411, SPL-3748) is in git log. A part's row is
# <part>_<tier>, else <part>, else default (<part> is the part function's name
# after _pp_part_). A load-scaled part also has <row>_cap: its budget is the
# row x max(1, load1 / nproc), rounded up, at most the cap
# (PRE_PUSH_<ROW>_CAP wins), never under the row. The table is read once per
# gate run into _pp_b_<row>; a variable already set (a test's plant) is kept.
# Guard: tests/check-pre-push-budget-table.tst.sh (no part carries a literal).
_pp_budget_cnf() {
  # -P: a test tree that symlinks src/bash/run still finds this repo's cnf
  local here; here="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && cd ../../../.. && pwd)"
  echo "${PRE_PUSH_BUDGET_CNF:-$here/csi-spl-cnf/csi-spl/all.env.yaml}"
}
# <yaml> -> "<row> <seconds>" lines of env.prepush.part_budget_s (awk: no yq
# needed in a git hook; the guard compares it with yq).
_pp_budget_table() {  # <yaml> [<key under env.prepush>, default part_budget_s]
  awk -v key="${2:-part_budget_s}" '
    /^[^ #]/ { e = ($0 ~ /^env:/); p = 0; t = 0; next }
    e && /^  [^ #]/ { p = ($0 ~ /^  prepush:/); t = 0; next }
    p && /^    [^ #]/ { t = ($0 ~ "^    " key ":"); next }
    t && /^      [a-z0-9_]+:[ ]*[0-9]+[ ]*(#.*)?$/ { k = $1; sub(/:$/, "", k); print k, $2 }
  ' "$1" 2>/dev/null
}
_pp_budgets_load() {
  [[ -n "${_PP_BUDGETS_LOADED:-}" ]] && return 0
  local row s v
  while read -r row s; do
    [[ "$row" =~ ^[a-z0-9_]+$ && "$s" =~ ^[1-9][0-9]*$ ]] || continue
    v="_pp_b_$row"; [[ -n "${!v:-}" ]] || printf -v "$v" '%s' "$s"
  done < <(_pp_budget_table "$(_pp_budget_cnf)")
  # the run budget per tier (SPL-7428), the same reader on its own key
  while read -r row s; do
    [[ "$row" =~ ^(fast|full)$ && "$s" =~ ^[0-9]+$ ]] || continue
    v="_pp_rb_$row"; [[ -n "${!v:-}" ]] || printf -v "$v" '%s' "$s"
  done < <(_pp_budget_table "$(_pp_budget_cnf)" run_budget_s)
  _PP_BUDGETS_LOADED=1
}
_pp_budget_row() {  # <part-fn> -> its table row on this tier; rc 1 when the table has none
  local part="${1#_pp_part_}" r v
  _pp_budgets_load
  for r in "${part}_${_PP_TIER:-fast}" "$part" default; do
    v="_pp_b_$r"; [[ -n "${!v:-}" ]] && { echo "$r"; return 0; }
  done
  echo "pre-push: no budget for $part: env.prepush.part_budget_s.default missing in $(_pp_budget_cnf)" >&2
  return 1
}
# One rule for every part, on both tiers (SPL-5238): the part's own variable
# (_pp_part_var), when set, wins; else PRE_PUSH_PART_TIMEOUT; else the part's
# row in the table. wui and wui-e2e used to read only their own variable, so a
# push with PRE_PUSH_PART_TIMEOUT=1500 still TIMED OUT at 420 s and 600 s (c-463).
_pp_part_var() {  # <part-fn> -> the variable that sets this part's budget on this tier, if any
  local full=""; [[ "${_PP_TIER:-fast}" == full ]] && full=1
  case "$1" in
    _pp_part_api) [[ -n "$full" ]] && echo PRE_PUSH_API_FULL_TIMEOUT ;;
    _pp_part_iac) [[ -n "$full" ]] && echo PRE_PUSH_IAC_FULL_TIMEOUT ;;
    _pp_part_orc) [[ -n "$full" ]] && echo PRE_PUSH_ORC_FULL_TIMEOUT ;;
    _pp_part_wui) echo PRE_PUSH_WUI_TIMEOUT ;;
    _pp_part_wui_e2e) echo PRE_PUSH_E2E_TIMEOUT ;;
    _pp_part_orc_features) echo PRE_PUSH_FEATURES_TIMEOUT ;;
  esac
  return 0
}
# The budget a part runs under: the ONE source both the part's `timeout` and
# the TIMED OUT note read. The note used to print the shared 300 s for every
# part, so lanes whose api (900 s) or wui (420 s) budget ran out raised the
# wrong number (c-448, c-464, c-465, 2026-10-07).
_pp_budget() {  # <part-fn> [<seconds left>]
  # never past what the run budget left at the part's start (SPL-7428), nor
  # past <seconds left> (a follow batch: the part's deadline, SPL-10281 W3)
  local b; b="$(_pp_budget_part "$1")" || return 1
  if [[ -n "${_PP_RUN_LEFT:-}" && "$_PP_RUN_LEFT" -gt 0 && "$_PP_RUN_LEFT" -lt "$b" ]]; then b="$_PP_RUN_LEFT"; fi
  if [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] && (( $2 < b )); then b="$2"; fi
  echo "$b"
}
_pp_budget_part() {  # <part-fn> -> the part's own budget, before the run budget
  local var row base cap
  var="$(_pp_part_var "$1")"
  if [[ -n "$var" && -n "${!var:-}" ]]; then echo "${!var}"; return 0; fi
  if [[ -n "${PRE_PUSH_PART_TIMEOUT:-}" ]]; then echo "$PRE_PUSH_PART_TIMEOUT"; return 0; fi
  _pp_budgets_load  # here: _pp_budget_row runs in a subshell
  row="$(_pp_budget_row "$1")" || return 1
  base="_pp_b_$row"; cap="$(_pp_budget_cap "$row")"
  if [[ -n "$cap" ]]; then _pp_load_scaled "${!base}" "$cap"; else echo "${!base}"; fi
}
_pp_budget_cap() {  # <row> -> its cap (PRE_PUSH_<ROW>_CAP wins), empty when the row is not load-scaled
  local c="_pp_b_${1}_cap" env="PRE_PUSH_${1^^}_CAP"
  [[ -n "${!c:-}" ]] || return 0
  echo "${!env:-${!c}}"
}
# The load is read ONCE per gate run (_PP_LOAD), so the part's `timeout` and
# its TIMED OUT note show the same number; _pp_budget_why names the budget and
# the load it came from.
_pp_load_read() {  # sets _PP_LOAD="<load1> <nproc>", once
  [[ -n "${_PP_LOAD:-}" ]] && return 0
  local l1 np
  l1="$(cut -d' ' -f1 /proc/loadavg 2>/dev/null || true)"
  np="$(nproc 2>/dev/null || true)"
  [[ "$l1" =~ ^[0-9]+(\.[0-9]+)?$ ]] || l1=0
  [[ "$np" =~ ^[1-9][0-9]*$ ]] || np=1
  _PP_LOAD="$l1 $np"
}
_pp_load_scaled() {  # <base s> <cap s> -> base x max(1, load1/nproc), rounded up, in [base, cap]
  local l1 np; _pp_load_read; read -r l1 np <<<"$_PP_LOAD"
  awk -v b="$1" -v c="$2" -v l="$l1" -v n="$np" 'BEGIN {
    f = l / n; if (f < 1) f = 1
    x = b * f; if (x > int(x)) x = int(x) + 1
    if (x > c) x = c; if (x < b) x = b
    print x }'
}
_pp_budget_why() {  # <part-fn> -> where its budget came from, and the variable that raises it
  local own row base cap b
  b="$(_pp_budget_part "$1" 2>/dev/null)"
  if [[ -n "${_PP_RUN_LEFT:-}" && "$_PP_RUN_LEFT" -gt 0 && "$_PP_RUN_LEFT" -lt "${b:-0}" ]]; then
    echo "the run budget's ${_PP_RUN_LEFT}s left of $(_pp_run_budget)s, below the part's ${b}s; raise it with PRE_PUSH_RUN_BUDGET"; return 0
  fi
  own="$(_pp_part_var "$1")"
  if [[ -n "$own" && -n "${!own:-}" ]]; then echo "$own"; return 0; fi
  if [[ -n "${PRE_PUSH_PART_TIMEOUT:-}" ]]; then echo "PRE_PUSH_PART_TIMEOUT"; return 0; fi
  _pp_budgets_load
  row="$(_pp_budget_row "$1")" || return 0
  base="_pp_b_$row"; cap="$(_pp_budget_cap "$row")"
  if [[ -z "$cap" ]]; then
    echo "part default ${!base}s; raise it with ${own:-PRE_PUSH_PART_TIMEOUT}"; return 0
  fi
  _pp_load_read
  # FAST rows have no own variable: their raise knob is PRE_PUSH_PART_TIMEOUT.
  echo "${1#_pp_part_} ${_PP_TIER:-fast} default ${!base}s x load ${_PP_LOAD% *}/${_PP_LOAD#* } cpus, cap ${cap}s; raise it with ${own:-PRE_PUSH_PART_TIMEOUT}"
}
_pp_part_api() {
  _pp_load_read
  SPL_API_TEST_TIER="${_PP_TIER:-fast}" timeout -k 10 "$(_pp_budget _pp_part_api)" bash "$1/csi-spl-api/src/bash/tests/run-all-tests.sh"
}
# The hub Postgres gate and its coverage floors, the command of CI's hub-pg
# job. HUB_PG_REQUIRED=1: a Postgres that went away after the tool check ends
# rc 127 (FAIL, never "pre-existing on trunk"), not the suite's own skip.
_pp_part_api_pg() {
  _pp_load_read
  HUB_PG_REQUIRED=1 HUB_SUITE_PART=pg SPL_API_TEST_TIER=full timeout -k 10 "$(_pp_budget _pp_part_api_pg)" \
    bash "$1/csi-spl-api/src/bash/tests/run-all-tests.sh"
}
# On the base-ref tree it runs only the files that failed on the tree
# (_PP_BASE_ONLY, from _pp_run) through the runner's IAC_TEST_ONLY: the verdict
# compares only the tree's failures, and the whole suite again cost 189..203 s
# for them (p12-02). The runner exits 2 on a name with no file, so a file the
# tree added is dropped (it reads NEW, right: it cannot fail on trunk). With no
# such file left it runs the whole suite, as before.
_pp_part_iac() {
  local t="$1/csi-spl-iac/src/bash/tests" only="" f
  local -a envv=(env)
  # Read the load in this shell. $(_pp_budget) is a subshell, so a read there
  # never reaches the TIMED OUT note (api and orc already read here).
  _pp_load_read
  if [[ -n "${_PP_BASE_ONLY:-}" && "$1" != "${_PP_TOP:-}" ]]; then
    for f in $_PP_BASE_ONLY; do [[ -f "$t/$f" ]] && only+="${only:+ }$f"; done
    if [[ -n "$only" ]]; then
      echo "pre-push iac: the trunk re-check runs only the files that failed on your tree: $only"
      envv+=(IAC_TEST_ONLY="$only")
    fi
  elif [[ -n "${_PP_IAC_ONLY:-}" ]]; then
    echo "pre-push iac: no iac shell code changed, only docs or typed files (.tf, workflows, .py) the tests below read -- runs only those tests: $_PP_IAC_ONLY"
    envv+=(IAC_TEST_ONLY="$_PP_IAC_ONLY")
  fi
  IAC_TEST_TIER="${_PP_TIER:-fast}" timeout -k 10 "$(_pp_budget _pp_part_iac)" "${envv[@]}" bash "$t/run-all-tests.sh"
}
# An orc-only push ran no orc test, and orc was the real red in 7 of the 19 red
# workflow 10 runs among the last 100 on master (refactor round 5, action 07).
# FAST tier: the orc *.tst.sh that name a touched file or a function it
# defines, plus the always-run list (run-all-tests.sh --changed; the map is
# changed-tests.sh). When a touched orc file is named by no test the map falls
# back to every file (~10 min): the fast tier says so, leaves the whole suite to
# CI and still runs the always-run list (_pp_orc_always). Before SPL-5607 a
# `full` plan ran no orc test at all: 22% of orc pushes (n=150, SPL-5587 T2).
# The fast tier sets ORC_TEST_FN_SCOPE=1 (SPL-7959): a change inside the
# functions of a shared lib selects only the tests that name a changed
# function or its caller in that file, not every test that sources the lib
# (spl-dispatch-lease.func.sh: 52 tests, 883 s, for one function); the map's
# header says when it keeps the whole selection. Each picked test's reason
# is in the run-all-tests.sh "changed-only: run" line.
# FULL tier: every file, as CI runs it. Both then run bash-cleancode.
# The caller's lane-only env (SPOOL_*, REVIEW_READY_*, PRE_PUSH_*, ...) is
# dropped: CI has none (_pp_test_env_drop, SPL-8504). On the base-ref tree nothing has changed, so it is
# handed the files that failed on the tree (_PP_BASE_ONLY, from _pp_run) and
# runs only those, without the always-run list: the verdict compares only the
# tree's failures, and the whole plan again cost 415..672 s for them (n=3,
# p12-01). With no such file (only bash-cleancode failed) it is handed this
# push's change list and re-runs the same plan. bash-cleancode runs either way.
# <base> is _pp_run's own (bash scoping).
# On a `full` plan the fast tier runs the always-run list only: the map is
# asked again with a change set that names no orc file (_PP_ORC_ALWAYS_ONLY,
# a path outside csi-spl-orc that no test names), so only ORC_TEST_ALWAYS
# (changed-tests.sh's default when unset) joins the plan. It adds that change
# set to the caller's envv and returns 0 when the list is not empty; 1 (run
# nothing) when it is empty or the map still answers `full`.
# <tree> <orc tests dir>; envv is _pp_part_orc's own (bash scoping).
_PP_ORC_ALWAYS_ONLY="pre-push-always-run-only"
_pp_orc_always() {
  local plan list
  plan="$(cd "$1" && "${envv[@]}" ORC_TEST_FILES="$_PP_ORC_ALWAYS_ONLY" bash "$2/changed-tests.sh")"
  if grep -q '^full' <<<"$plan"; then
    echo "pre-push orc: the always-run list cannot be planned either ($(grep '^full' <<<"$plan" | cut -f2)): no orc test runs"
    return 1
  fi
  list="$(awk -F'\t' '$1 == "run" { printf "%s ", $2 }' <<<"$plan")"
  if [[ -z "$list" ]]; then
    echo "pre-push orc: the always-run list (ORC_TEST_ALWAYS) is empty: no orc test runs"
    return 1
  fi
  echo "pre-push orc: the fast tier still runs the always-run list: ${list% }"
  envv+=(ORC_TEST_FILES="$_PP_ORC_ALWAYS_ONLY")
}
# SPL-10394: a plan that cannot end in the part's time takes the path of a
# `full` plan (one line in test-lib.inc.sh picked 578 files, 11,930 s of
# weights; 256 of them took 66 min, the rest could never fit). Estimate: the
# plan's orc-shard-weights.txt seconds (wall s on a CI runner; '*' for a file
# with no row) x PRE_PUSH_ORC_BOX_FACTOR / the jobs run side by side, against
# _pp_budget (the run budget's seconds left included). Factor 3: those first
# 256 files weigh 5,154 s and took 3,960 s at 4 jobs on a box (3.07, n=1).
# No weights file, or over a quarter of the plan without a row: no estimate.
_pp_orc_over() {  # <tree> <tests dir> <plan>; rc 0 = over, the line printed
  local w="$2/orc-shard-weights.txt" f="${PRE_PUSH_ORC_BOX_FACTOR:-3}" jobs b n est
  [[ -r "$w" && "$f" =~ ^[0-9]+([.][0-9]+)?$ ]] || return 1
  jobs="$(cd "$1" && "${envv[@]}" bash "$2/run-all-tests.sh" --print-jobs 2>/dev/null)"
  [[ "$jobs" =~ ^[1-9][0-9]*$ ]] && b="$(_pp_budget _pp_part_orc)" || return 1
  read -r n est < <(awk -v f="$f" -v j="$jobs" 'NR == FNR { if ($1 == "*") d = $2; else if ($1 !~ /^#/ && NF >= 2) w[$1] = $2; next }
    $1 == "run" { n++; if ($2 in w) s += w[$2]; else { miss++; s += d } }
    END { e = s * f / j; if (!n || miss * 4 > n) print 0, 0; else print n, (e > int(e) ? int(e) + 1 : e) }' "$w" - <<<"$3")
  [[ "$n" =~ ^[1-9][0-9]*$ && "$est" =~ ^[0-9]+$ ]] && (( est > b )) || return 1
  echo "pre-push orc: the plan cannot end in the part's time: $n files, estimate ${est}s (weights x $f / $jobs jobs), budget ${b}s ($(_pp_budget_why _pp_part_orc)) -- it takes the path of a full plan"
}
# The short list of an over plan: the always-run list plus the tests the map
# picks for the touched csi-spl-orc files alone (a test naming one, or a
# touched test itself); it names what it leaves to CI workflow 10. rc 1 = run
# nothing. envv is _pp_part_orc's own (bash scoping).
_pp_orc_short() {  # <tree> <tests dir> <plan> <changed files>
  local own short left n
  own="$(grep '^csi-spl-orc/' <<<"$4" | paste -sd' ')"
  envv+=(ORC_TEST_FILES="${own:-$_PP_ORC_ALWAYS_ONLY}")
  short="$(cd "$1" && "${envv[@]}" bash "$2/changed-tests.sh")"
  left="$(comm -23 <(awk -F'\t' '$1 == "run" { print $2 }' <<<"$3" | sort) <(awk -F'\t' '$1 == "run" { print $2 }' <<<"$short" | sort))"
  n="$(grep -c . <<<"$left")"
  echo "pre-push orc: runs the always-run list and the tests of the touched orc files ($(grep -c '^run' <<<"$short") files); left to CI workflow 10: $n files: $(head -8 <<<"$left" | paste -sd' ')$( (( n > 8 )) && echo ' ...')"
  grep -q '^run' <<<"$short"
}
# A land of a cut plan needs what the diff cap asks of a change over its limit
# (check-pre-push-diff-cap.func.sh): a green workflow 10 run on this change,
# read by _ppd_ci. A review push is told so. <base> is _pp_run's own.
_pp_orc_cut_ci() {  # <tree>
  local mb ci; local -a fl
  [[ "${_PP_REF:-other}" == master ]] || { echo "pre-push orc: WARN a cut plan lands only with a green CI workflow 10 run on this change"; return 0; }
  mb="$(git -C "$1" merge-base "$base" HEAD 2>/dev/null)" || { echo "pre-push orc: FAIL no merge base with $base for the CI check"; return 1; }
  timeout 120 git -C "$1" fetch -q origin '+refs/heads/review/*:refs/remotes/origin/review/*' 2>/dev/null || true
  mapfile -d '' -t fl < <(git -C "$1" diff --name-only --no-renames -z "$mb" HEAD)
  _PPD_HAVE="$(_ppd_pids "$1" --full-diff --remotes='origin/review/*' --not "$mb" -- "${fl[@]/#/:(top,literal)}")"
  ci="$(_ppd_ci "$1" "$mb" "$base")" && { echo "pre-push orc: the left files: $ci"; return 0; }
  echo "pre-push orc: FAIL a cut plan lands only with a green CI workflow 10 run on this change: $ci; start it: gh workflow run 10_ci-quality.yml --ref review/<branch> -f runner='\"ubuntu-latest\"'"
  return 1
}
# rc 0 when <changed-list> holds an orc shell file (_pp_is_shell).
_pp_orc_shell_changed() {  # <changed-list> <tree>
  local f
  while IFS= read -r f; do
    [[ "$f" == csi-spl-orc/* ]] && _pp_is_shell "$2" "$f" && return 0
  done <<<"$1"
  return 1
}
_pp_part_orc() {  # <tree>
  local t="$1/csi-spl-orc/src/bash/tests" rc=0 plan="" files="" f ext_only=0 cut=0
  _pp_load_read
  local -a envv=(env) args=()
  _pp_test_env_drop
  if [[ -n "${_PP_BASE_ONLY:-}" && "$1" != "${_PP_TOP:-}" ]]; then
    for f in $_PP_BASE_ONLY; do files+="${files:+ }csi-spl-orc/src/bash/tests/$f"; done
    echo "pre-push orc: the trunk re-check runs only the files that failed on your tree: $_PP_BASE_ONLY"
    envv+=(ORC_TEST_BASE="$base" ORC_TEST_FILES="$files" ORC_TEST_ALWAYS=) args=(--changed)
  elif [[ "${_PP_TIER:-fast}" != full ]]; then
    # the map's own default adds the working tree: hand it the commits' files
    files="$(_pp_changed "$_PP_TOP" "$base")" || files=""
    envv+=(ORC_TEST_BASE="$base" ORC_TEST_FN_SCOPE=1) args=(--changed)
    # selected only by the outside map or an orc doc a test names (no orc
    # code changed): only the tests that read those files run, not the
    # always-run list or bash-cleancode (both check orc code; the iac part
    # runs bash-cleancode on its own)
    if ! /usr/bin/grep -v '[.]md$' <<<"$(_pp_changed "$_PP_TOP" "$base" 2>/dev/null)" | /usr/bin/grep '^csi-spl-orc/' >/dev/null; then
      echo "pre-push orc: no orc code changed (outside paths or docs only) -- only the orc tests that read them run"
      envv+=(ORC_TEST_ALWAYS=) ext_only=1
    elif [[ "${_PP_ORC_SCOPE:-}" == nosh ]]; then
      # SPL-8313: the always-run list and bash-cleancode check shell files
      echo "pre-push orc: no orc shell file changed (.py, .json, ...) -- only the orc tests that name them run, no always-run bash guards, no bash-cleancode"
      envv+=(ORC_TEST_ALWAYS=) ext_only=1
    fi
    [[ -n "$files" ]] && envv+=(ORC_TEST_FILES="$files")
    plan="$(cd "$1" && "${envv[@]}" bash "$t/changed-tests.sh")"
    if grep -q '^full' <<<"$plan"; then
      echo "pre-push orc: $(grep '^full' <<<"$plan" | cut -f2) -- the orc map falls back to every file: the whole suite is left to CI workflow 10 (or PRE_PUSH_TIER=full)"
      if (( ext_only )); then args=(); else _pp_orc_always "$1" "$t" || args=(); fi
    elif _pp_orc_over "$1" "$t" "$plan"; then
      cut=1; _pp_orc_short "$1" "$t" "$plan" "$files" || args=()
    fi
  fi
  if (( ! cut )) && [[ "${#args[@]}" -gt 0 && -n "$plan" && "$1" == "${_PP_TOP:-}" ]] && ! grep -q '^full' <<<"$plan" && _ppw_on; then
    _pp_orc_follow "$1" "$t" "$plan" || rc=$?
  elif [[ "${_PP_TIER:-fast}" == full || "${#args[@]}" -gt 0 ]]; then
    ( cd "$1" && timeout -k 10 "$(_pp_budget _pp_part_orc)" "${envv[@]}" bash "$t/run-all-tests.sh" "${args[@]}" ) || rc=$?
  fi
  (( cut )) && { _pp_orc_cut_ci "$1" || { (( rc )) || rc=1; }; }
  (( rc == 3 || rc == 4 )) && return "$rc"
  (( ext_only )) && return "$rc"
  bash "$1/csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh" || { [[ "$rc" -ne 0 ]] || rc=1; }
  return "$rc"
}
# The orc part file by file (SPL-10281, check-pre-push-follow.func.sh): the
# planned files in alphabetical order, ORC_TEST_JOBS at a time, master
# followed between two batches; then a file master's new tests would add.
_pp_orc_follow() {  # <tree> <tests dir> <plan>
  local files jobs plan2 extra rc=0 _PPW_DEADLINE
  _PPW_DEADLINE=$(( SECONDS + $(_pp_budget _pp_part_orc) ))
  files="$(awk -F'\t' '$1 == "run" { print "csi-spl-orc/src/bash/tests/" $2 }' <<<"$3")"
  jobs="$(cd "$1" && bash "$2/run-all-tests.sh" --print-jobs 2>/dev/null)" || jobs=4
  _ppw_loop "$1" orc "$files" _pp_orc_batch "$jobs" || rc=$?
  (( rc == 3 || rc == 4 )) || [[ -z "$(_ppw_get n)" ]] && return "$rc"
  plan2="$(cd "$1" && "${envv[@]}" ORC_TEST_FILES="$(_pp_changed "$1" "$_PPW_BASE")" bash "$2/changed-tests.sh")"
  grep -q '^full' <<<"$plan2" && { echo "pre-push follow: the orc map falls back to every file on the new base: left to CI workflow 10"; return "$rc"; }
  extra="$(comm -13 <(sort -u <<<"$files") <(awk -F'\t' '$1 == "run" { print "csi-spl-orc/src/bash/tests/" $2 }' <<<"$plan2" | sort -u))"
  [[ -z "$extra" ]] && return "$rc"
  echo "pre-push follow: the new base maps the change to more orc tests: $(paste -sd' ' <<<"$extra")"
  _pp_orc_batch "$1" $extra || { (( rc )) || rc=1; }
  return "$rc"
}
_pp_orc_batch() {  # <tree> <repo-relative test files...>; reads _pp_part_orc's envv
  local tree="$1" names="" f left=$(( ${_PPW_DEADLINE:-SECONDS + 600} - SECONDS )); shift
  for f; do names+="${names:+ }${f##*/}"; done
  (( left > 0 )) || return 124
  ( cd "$tree" && timeout -k 10 "$(_pp_budget _pp_part_orc "$left")" "${envv[@]}" ORC_TEST_ONLY="$names" bash "$tree/csi-spl-orc/src/bash/tests/run-all-tests.sh" )
}
# The payment-vendor gate READS csi-spl-wui (it greps it) but LIVES in the api
# suite, so a WUI-only change used to skip it and a vendor word ("stripe") in a
# .vue comment reached trunk and failed hub deploy 20 twice. It is a fast,
# tree-relative grep, so run it whenever WUI changed -- selected by the tree it
# reads, not the tree it lives in.
_pp_part_wui_vendor() { bash "$1/csi-spl-api/src/bash/tests/no-payment-vendor-wui.tst.sh"; }
_pp_part_wui() {
  local wui="$1/csi-spl-wui" pn
  [[ -d "$wui" ]] || { do_log "FATAL pre-push: no csi-spl-wui at $wui"; return 1; }
  pn="$(_pp_pnpm)" || { do_log "FATAL pre-push: pnpm not found (checked PATH, ~/.local/bin, /usr/local/bin)"; return 1; }
  # unit (57 s) + typecheck (77..134 s) + a re-install (52 s) measured past the
  # 300 s default on a loaded box (CLE-77831): the wui part gets its own.
  timeout -k 10 "$(_pp_budget _pp_part_wui)" bash -c '
    cd "$1/csi-spl-wui" || exit 1
    export PATH="$HOME/.local/bin:$PATH"
    # A node_modules SYMLINK into another checkout (the stale shared one) made
    # a lane FAIL on packages its lockfile has (2026-10-01): replace the LINK
    # (never its target) with an install of its own. Re-install too when
    # the installed lock (pnpm keeps a copy) is not this pnpm-lock.yaml.
    if [[ -L node_modules ]]; then
      echo "pre-push: WUI node_modules is a symlink to $(readlink node_modules) -- replacing the link with an install of its own"
      rm -f node_modules || exit 1
    fi
    if [[ ! -d node_modules ]] || ! cmp -s pnpm-lock.yaml node_modules/.pnpm/lock.yaml; then
      echo "pre-push: WUI node_modules absent or built from another lockfile -- pnpm install --frozen-lockfile"
      # CI=1 + </dev/null: after a lockfile bump pnpm asks "The modules directory
      # will be removed ... Proceed?" and the hook waited on it unseen (SPL-1935).
      CI=1 "$2" install --frozen-lockfile </dev/null || exit 1
    fi
    case "$3" in
      full)   "$2" run test:unit || exit 1 ;;
      tests*) echo "pre-push: wui scope: only the unit tests that read the touched outside files (SPL-8306): ${3#tests }"
              # shellcheck disable=SC2086 # the test names are words
              "$2" run test:unit ${3#tests } || exit 1
              exit 0 ;;
      *)      echo "pre-push: wui scope: no csi-spl-wui code changed -- the unit suite without $4 (SPL-8306)"
              # the runner runs exactly tests/unit/*.test.mjs; its name filter
              # is a substring match, so a name that is a substring of $4
              # would still bring it in (a slower run, never a dropped test)
              names=()
              for f in tests/unit/*.test.mjs; do [[ "${f##*/}" == "$4" ]] || names+=("${f##*/}"); done
              [[ "${#names[@]}" -gt 0 ]] || exit 1
              "$2" run test:unit "${names[@]}" || exit 1
              exit 0 ;;
    esac
    "$2" run typecheck  || exit 1
  ' _ "$1" "$pn" "${_PP_WUI_SCOPE:-full}" "$_PP_WUI_LINT_TEST"
}
# The blog post check (spec 111 4.4) on the post files THIS push adds or
# changes, plus the commit shape of <base>..HEAD, through the orc action. On
# the base-ref worktree nothing has changed, so it checks nothing and passes:
# a refused post is always this push's, never waived as "pre-existing".
# <base> is _pp_run's own (bash scoping).
_pp_part_blog() {  # <tree>
  local f files=""
  while IFS= read -r f; do
    [[ "$f" =~ ^csi-spl-doc/blog/posts/[^/]+/[^/]+\.md$ && -f "$1/$f" ]] && files+="$f "
  done < <(_pp_changed "$1" "$base")
  ( cd "$1/csi-spl-orc" && BLOG_TREE="$1" BLOG_FILES="${files:-none}" BLOG_CHECK_REF="$base" \
      BLOG_CHECK_RANGE="$base..HEAD" timeout -k 10 "$(_pp_budget _pp_part_blog)" ./run -a do_spl_blog_check )
}
# The tpl-gen clone whose venv can render (_tpl_gen_venv_ok): TPL_GEN_PATH, the
# tree's own, else the main checkout's (a lane worktree carries none; it is
# git-ignored). None: rc 1 and "<clone>: <why>".
_pp_tpl_gen_dir() {  # <tree>
  local c main why bad=""
  # shellcheck source=/dev/null
  declare -F _tpl_gen_venv_ok >/dev/null || . "$_PP_SELF_DIR/setup-tpl-gen.func.sh"
  main="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null | xargs -r dirname)"
  for c in "${TPL_GEN_PATH:-}" "$1/tpl-gen" "${main:+$main/tpl-gen}"; do
    [[ -n "$c" && -d "$c" ]] || continue
    why="$(_tpl_gen_venv_ok "$c/src/python/tpl-gen/.venv")" && { printf '%s' "$c"; return 0; }
    bad="${bad:-$c: $why}"
  done
  printf '%s' "${bad:-${TPL_GEN_PATH:-${main:-$1}/tpl-gen}: no tpl-gen clone}"
  return 1
}
# Why this box cannot render, with the command that repairs it; nothing when it
# can. Asked before the part runs: a fault of the box is red on trunk too, and
# the trunk compare then called it WARN-pre-existing (SPL-10022).
_pp_tpl_gen_fault() {  # <tree>
  local d want have
  d="$(_pp_tpl_gen_dir "$1")" || {
    echo "tpl-gen -- $d; repair it: cd csi-spl-iac && TPL_GEN_PATH=${d%%: *} TPL_GEN_REPO_URL=https://github.com/csitea/tpl-gen.git ./run -a do_setup_tpl_gen"
    return 0
  }
  want="$(cat "$1/csi-spl-iac/cnf/tpl-gen.ref" 2>/dev/null)" have="$(git -C "$d" rev-parse HEAD 2>/dev/null)"
  [[ -z "$want" || "$want" == "$have" ]] ||
    echo "tpl-gen -- $d is at ${have:-no commit}, not the pinned $want; repair it: git -C $d fetch origin && git -C $d checkout $want"
}
# The content id of an env's rendered files in the working tree.
_pp_cnf_render_id() {  # <tree> <env>
  ( cd "$1/csi-spl-cnf/csi-spl" 2>/dev/null && find "$2/tf" "$2.env.json" -type f 2>/dev/null | sort | xargs -r sha1sum | sha1sum | cut -c1-40 )
}
# The tenant-host reconcile's own entry check (SPL-3568): every WUI entry
# point of the env cnf (steps.052 workspaces, the enabled demo) is in
# env.dns.mapped_tenants. Sourced from the orc file, never copied: the
# reconcile (40_tenant-host-reconcile.yml) and this part run one function.
_PP_TH_ENTRY_FN=csi-spl-orc/src/bash/run/spl-tenant-host-reconcile.func.sh
# Run it on the tree's live dev and prd cnf. A tree with no all.env.yaml is no
# spool cnf (a test fixture): nothing to check. A spool cnf tree whose orc file
# lacks the function FAILS, so a rename cannot turn the check off quietly.
_pp_cnf_entry_check() {  # <tree>
  local tree="$1" d="$1/csi-spl-cnf/csi-spl" env rc=0
  [[ -f "$d/all.env.yaml" ]] || return 0
  for env in dev prd; do
    [[ -f "$d/$env.env.yaml" ]] || continue
    # shellcheck source=/dev/null
    ( . "$tree/$_PP_TH_ENTRY_FN" && declare -F spl_th_entry_check >/dev/null &&
        ENV="$env" spl_th_entry_check "$d/$env.env.yaml" ) ||
      { echo "FAIL: tenant-host entry check $env -- every WUI entry point must be in env.dns.mapped_tenants (spl_th_entry_check, $_PP_TH_ENTRY_FN)"; rc=1; }
  done
  return "$rc"
}
# Re-render both envs in place (ENV=<env> do_tpl_gen): the render must not
# change, i.e. the committed tfvars/json are what the yaml renders to. A stale
# render is left re-rendered in the tree, ready to commit. Then the entry check.
_pp_part_cnf() {  # <tree>
  local tree="$1" tg env before rc=0
  tg="$(_pp_tpl_gen_dir "$tree")" || { echo "FAIL: tpl-gen render -- $tg"; return 1; }
  for env in dev prd; do
    before="$(_pp_cnf_render_id "$tree" "$env")"
    if ! ( APP_PATH="$tree" PROJ_PATH="$tree/csi-spl-iac" ENV="$env" TPL_GEN_PATH="$tg" do_tpl_gen ); then
      echo "FAIL: tpl-gen render $env -- do_tpl_gen failed"; rc=1; continue
    fi
    if [[ "$(_pp_cnf_render_id "$tree" "$env")" != "$before" ]]; then
      echo "FAIL: tpl-gen render $env -- csi-spl-cnf/csi-spl/$env is stale: commit what ENV=$env ./run -a do_tpl_gen just wrote"
      git -C "$tree" status --short -- "csi-spl-cnf/csi-spl/$env" "csi-spl-cnf/csi-spl/$env.env.json"
      rc=1
    fi
  done
  _pp_cnf_entry_check "$tree" || rc=1
  return "$rc"
}
# The owner-orders part (spec 168 part c, SPL-4372): the commits this push
# carries, PRE_PUSH_BASE..HEAD, through the ONE gate (oog_range in the tree's
# owner-order-guard.inc.sh, which runs ORDER_CMD=gate of do_spl_owner_order).
# A tree without that lib, or a repo with no ledger, passes and says so; the
# pre-push hook runs the same gate per pushed ref, before every override.
_pp_part_owner_orders() {  # <tree>
  local tree="$1" base="${PRE_PUSH_BASE:-origin/master}"
  local lib="$tree/csi-spl-orc/src/bash/features/spawn-agents/lib/owner-order-guard.inc.sh"
  [[ -r "$lib" ]] || { echo "owner-orders: PASS no gate in this tree ($lib)"; return 0; }
  git -C "$tree" rev-parse -q --verify "$base^{commit}" >/dev/null 2>&1 ||
    { echo "owner-orders: WARN unknown base '$base' -- no outgoing commits to check"; return 0; }
  ( # shellcheck source=/dev/null
    . "$lib" && OOG_ORC_DIR="${OOG_ORC_DIR:-$tree/csi-spl-orc}" oog_range "$tree" "$base..HEAD" )
}

# The commit-links part (SPL-4789): the commits this push carries,
# PRE_PUSH_BASE..HEAD, through the tree's do_spl_commit_links_check. A tree
# without that action passes and says so; CI (workflow 25) holds it too.
# A hub that does not answer only WARNs here (COMMIT_LINKS_HARD=0): CI is the
# hard gate for the links.
_pp_part_commit_links() {  # <tree>
  local tree="$1" base="${PRE_PUSH_BASE:-origin/master}"
  [[ -r "$tree/csi-spl-orc/src/bash/run/spl-commit-links-check.func.sh" ]] ||
    { echo "commit-links: PASS no gate in this tree"; return 0; }
  git -C "$tree" rev-parse -q --verify "$base^{commit}" >/dev/null 2>&1 ||
    { echo "commit-links: WARN unknown base '$base' -- no outgoing commits to check"; return 0; }
  ( cd "$tree/csi-spl-orc" && COMMIT_LINKS_HARD=0 COMMIT_LINKS_REPO="$tree" COMMIT_LINKS_RANGE="$base..HEAD" ./run -a do_spl_commit_links_check )
}

# stale-tree, owner-orders, commit-links and arch have no _pp_paths: they read the
# outgoing commits or files, so they are selected on every tier and mode, right
# after hygiene, and never cached.
_pp_fn() {  # <part>
  case "$1" in
    hygiene) echo _pp_part_hygiene ;; iac) echo _pp_part_iac ;; api) echo _pp_part_api ;; api-pg) echo _pp_part_api_pg ;; cnf) echo _pp_part_cnf ;;
    orc) echo _pp_part_orc ;; stale-tree) echo _pp_part_stale_tree ;; owner-orders) echo _pp_part_owner_orders ;;
    commit-links) echo _pp_part_commit_links ;; arch) echo _pp_part_arch ;; diff-cap) echo _pp_part_diff_cap ;; wui-lang-review) echo _pp_part_wui_lang_review ;;
    wui) echo _pp_part_wui ;; wui-vendor) echo _pp_part_wui_vendor ;; blog) echo _pp_part_blog ;;
    wui-e2e) echo _pp_part_wui_e2e ;; orc-features) echo _pp_part_orc_features ;;
    iac-cross) echo _pp_part_iac_cross ;;
    lint-*) echo "_pp_part_${1//-/_}" ;;
  esac
}

# A single base-ref worktree, built lazily on the first failure and reused, so
# a FAILED part can be re-run against trunk: a failure that ALSO fails on trunk
# is pre-existing (someone else's red) and must NOT block this push -- that is
# the mutual-hook deadlock that stopped a fix from ever landing.
_PP_BASE_WT=""
# Sets _PP_BASE_WT; call it directly, never in $(...): the subshell dropped
# the variable, so the end-of-run cleanup never saw the worktree and EVERY
# pre-existing re-check leaked one into the shared .git (132 by 2026-10-01).
_pp_baseline_tree() {  # <tree> <base>
  [[ -n "$_PP_BASE_WT" ]] && return 0
  git -C "$1" rev-parse --verify -q "$2^{commit}" >/dev/null 2>&1 || return 1
  _pp_baseline_stable_tree "$1" "$2" && return 0
  # Busy (a concurrent run of this tree) or no lock: named for this process,
  # so a later run can tell a dead run's leftover (_pp_baseline_reap) from a
  # live one's.
  local tmp; tmp="$(mktemp -d "${TMPDIR:-/tmp}/csi-spl-pre-push-base.$$.XXXXXX" 2>/dev/null)" || return 1
  if git -C "$1" worktree add --detach -q "$tmp" "$2" >/dev/null 2>&1; then
    _PP_BASE_WT="$tmp"; return 0
  fi
  rmdir "$tmp" 2>/dev/null; return 1
}
# The base tree's path is STABLE per lane tree and user (SPL-3128): Go's build
# cache keys hold the source dir (no -trimpath), so a fresh random path made
# every re-check write its whole build again, never read back (sat, c-050,
# 2026-10-23: 1.23 GB in 2 re-checks). Re-created at the same path it re-uses
# them. A flock on <path>.lock, held until _pp_baseline_cleanup, keeps two
# concurrent runs of one tree apart: the second falls back to a pid path. The
# holder unlinks the lock file before it lets go, so none piles up in /tmp; a
# lock taken on an unlinked file is not the path's (-ef) and counts as busy.
_PP_BASE_LOCK_FD="" _PP_BASE_LOCK_FILE=""
_pp_baseline_stable() {  # <tree> -> the stable base-tree path
  local h; h="$(printf '%s' "$1" | sha1sum | cut -c1-12)"
  echo "${TMPDIR:-/tmp}/csi-spl-pre-push-base.u$(id -u)-$h"
}
_pp_baseline_stable_tree() {  # <tree> <base>; sets _PP_BASE_WT, or returns 1
  command -v flock >/dev/null 2>&1 || return 1
  local wt fd; wt="$(_pp_baseline_stable "$1")"
  exec {fd}>>"$wt.lock" 2>/dev/null || return 1
  { flock -n "$fd" && [[ "/dev/fd/$fd" -ef "$wt.lock" ]]; } || { exec {fd}>&-; return 1; }
  _PP_BASE_LOCK_FD="$fd" _PP_BASE_LOCK_FILE="$wt.lock"
  # a SIGKILLed run's leftover at this path is ours now, under the lock
  _pp_wt_drop "$1" "$wt"
  if git -C "$1" worktree add --detach -q "$wt" "$2" >/dev/null 2>&1; then
    _PP_BASE_WT="$wt"; return 0
  fi
  _pp_baseline_unlock; return 1
}
_pp_baseline_unlock() {
  [[ -n "$_PP_BASE_LOCK_FD" ]] || return 0
  rm -f "$_PP_BASE_LOCK_FILE"
  exec {_PP_BASE_LOCK_FD}>&-
  _PP_BASE_LOCK_FD="" _PP_BASE_LOCK_FILE=""
}
# Remove this user's OWN worktree <path>: folder and entry, never a repo-wide
# prune, which also drops the entry of every live worktree whose folder this
# user cannot see (SPL-8365). The second remove takes the entry of a broken
# tree once its folder is gone. (orc twin: spl_wt_drop; the gate stands alone.)
_pp_wt_drop() {  # <tree> <path>
  git -C "$1" worktree remove -f -f "$2" >/dev/null 2>&1 && return 0
  rm -rf -- "$2" || true
  git -C "$1" worktree remove -f -f "$2" >/dev/null 2>&1 || true
}
_pp_wt_own() {  # <tree> <path>: 0 when this user made the entry of <path>
  local g f
  g="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  for f in "$g"/worktrees/*/gitdir; do
    [[ -O "$f" && "$(cat "$f" 2>/dev/null)" == "$2/.git" ]] && return 0
  done
  return 1
}
# A killed hook (timeout, Ctrl-C, a closed pane) used to leave its baseline
# worktree registered in the SHARED .git: 132 /tmp/tmp.* entries piled up by
# 2026-10-01. The trap in do_check_pre_push removes it on INT/TERM/HUP; this
# reaps the ones a SIGKILL left, i.e. whose owning pid is gone.
_pp_baseline_reap() {  # <tree>
  local wt pid
  git -C "$1" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p' \
    | grep -E '/csi-spl-pre-push-base\.[0-9]+\.[^/]+$' | while IFS= read -r wt; do
      pid="${wt##*/csi-spl-pre-push-base.}"; pid="${pid%%.*}"
      kill -0 "$pid" 2>/dev/null && continue
      _pp_wt_own "$1" "$wt" || continue  # kill -0 fails on another user's live pid too
      _pp_wt_drop "$1" "$wt"
    done || true  # no leftover: grep exits 1, which errexit + pipefail made fatal (SPL-2315)
  # this user's stable ones: dead when nobody holds their lock
  local u fd; u="${TMPDIR:-/tmp}/csi-spl-pre-push-base.u$(id -u)-"
  if command -v flock >/dev/null 2>&1; then
    git -C "$1" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p' \
      | grep -F "$u" | while IFS= read -r wt; do
        [[ "$wt" =~ -[0-9a-f]{12}$ ]] || continue
        exec {fd}>>"$wt.lock" 2>/dev/null || continue
        if flock -n "$fd" && [[ "/dev/fd/$fd" -ef "$wt.lock" ]]; then
          _pp_wt_drop "$1" "$wt"
          rm -f "$wt.lock"
        fi
        exec {fd}>&-
      done || true
  fi
}
_pp_baseline_cleanup() {  # <tree>
  [[ -n "$_PP_BASE_WT" ]] || return 0
  _pp_wt_drop "$1" "$_PP_BASE_WT"
  _PP_BASE_WT=""
  _pp_baseline_unlock
}

# The pidfile of the run gating <tree>: one per checkout, so a stop in one lane
# never reaches another lane's run on the same box and user.
_pp_pidfile() {  # <tree>
  local h; h="$(printf '%s' "$1" | sha1sum | cut -c1-12)"
  echo "${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl/pre-push.$h.pid"
}
# Start time of <pid> in clock ticks (/proc stat field 22): a pid plus its start
# time names one process even after the pid is re-used.
_pp_starttime() {  # <pid>
  local s; s="$(cat "/proc/$1/stat" 2>/dev/null)" || return 1
  s="${s##*) }"; awk '{ print $20 }' <<<"$s"
}
# Remove the pidfile only while it still names this run (a newer run on the same
# tree may have replaced it), and this run's busy marker of the tree.
_pp_pidfile_drop() {
  [[ -z "${_PP_BUSY_TREE:-}" ]] || { tree_busy_drop "$_PP_BUSY_TREE"; _PP_BUSY_TREE=""; }
  [[ -n "${_PP_PIDFILE:-}" ]] || return 0
  local pid; read -r pid _ <"$_PP_PIDFILE" 2>/dev/null || return 0
  [[ "$pid" == "$_PP_PID" ]] && rm -f "$_PP_PIDFILE"
  return 0
}
# Marks <tree> busy for this run (lib/bash/funcs/tree-busy.func.sh, SPL-8458):
# the lane rebase tick skips a tree while its gate runs. Never fails the gate.
_pp_busy_mark() {  # <tree>
  declare -F tree_busy_mark >/dev/null || {
    # shellcheck source=../../../lib/bash/funcs/tree-busy.func.sh
    . "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && cd ../../.. && pwd)/lib/bash/funcs/tree-busy.func.sh"
  } || return 0
  tree_busy_mark "$1" "pre-push gate" && _PP_BUSY_TREE="$1"
  return 0
}

# The verdict line's name for a failure: its first 3 signature items, as
# failing=<kind>:<item>,...,+<more> (blanks read '_', so the line still splits
# on blanks), or nothing for an empty signature. Without it a FAIL line in
# pre-push.log names no test, and a load flake that passes on the next run
# (sat api part, c-001@sat 5f972333, 2026-10-24) leaves nothing to chase.
_pp_sig_names() {  # <sig, one item per line> -> stdout
  local item out="" n=0
  while IFS= read -r item; do
    [[ -n "$item" ]] || continue
    n=$((n + 1)); [[ "$n" -le 3 ]] || continue
    item="${item/ /:}"; out+="${out:+,}${item// /_}"
  done <<<"$1"
  [[ "$n" -gt 3 ]] && out+=",+$((n - 3))"
  [[ -n "$out" ]] && printf 'failing=%s' "$out"
  return 0
}

_pp_record() {  # <label> <STAT> <secs>
  _PP_NAMES+=("$1"); _PP_STAT+=("$2"); _PP_SECS+=("$3")
}

# The suite files a tree signature names (its `suite <file>` items, and the
# iac runner's `timeout <file>`: a file it killed prints no FAILED: line),
# space separated, for the base re-check to run alone (_PP_BASE_ONLY). Empty
# when it names none, or names one that is not a plain *.tst.sh name (the
# runner's live-spool-root line reads `suite a`): then the base runs the whole part.
# A bare number is skipped (SPL-7957): it is a test's own count line, e.g.
# git-prune-round-branches.tst.sh's `FAILED: 2`, printed just before the
# runner's `FAILED: <file>`. It emptied the hand-over, and the base re-ran the
# whole full-tier orc suite (807 files, ~3500 s) under the slot.
_pp_sig_suites() {  # <tree-sig>
  local item f out=""
  while IFS= read -r item; do
    [[ "$item" == "suite "* || "$item" == "timeout "* ]] || continue
    f="${item#* }"
    [[ "$item" == "suite "* && "$f" =~ ^[0-9]+$ ]] && continue
    [[ "$f" =~ ^[A-Za-z0-9._-]+\.tst\.sh$ ]] || return 0
    out+="${out:+ }$f"
  done <<<"$1"
  printf '%s' "$out"
}

# Run one part: cached green -> PASS-cached; missing tool -> FAIL (never a
# pre-existing WARN); else run it, and on failure re-run it on the base ref and
# BLOCK only when it passes there. The base re-check is handed the suite files
# the tree run named FAILED: (_PP_BASE_ONLY, unset again after it), and a part
# that reads it runs only those there: the verdict compares only the tree's
# failures, so the base's other files add minutes and change nothing (p12-01).
# Optional <part> keys the cache and the log; without it (the tests' stub
# parts) neither is touched.
_PP_BASE_ONLY=""
_pp_run() {  # <label> <fn> <tree> <base> [<part>]
  local label="$1" fn="$2" tree="$3" base="$4" part="${5:-}"
  local key="" missing=""
  if [[ -n "$part" ]]; then
    key="$(_pp_key "$tree" "$part" "$_PP_TIER")"
    if _pp_cache_has "$key"; then
      _pp_record "$label (green verdict re-used: its paths are unchanged)" "PASS" 0
      _pp_verdict "$part" PASS-cached 0 "key=${key:0:12}"
      do_log "INFO pre-push: PASS $label (cached: nothing under $(_pp_paths "$part") changed since it was green)"
      _pp_carry_add "$tree" "$base" "$part"
      return 0
    fi
    _pp_run_carried "$label" "$tree" "$base" "$part" && return 0
    missing="$(_pp_missing_tools "$part" "$tree")"
    if [[ -n "$missing" ]]; then
      _pp_record "$label (MISSING TOOL: $(cut -d' ' -f1 <<<"$missing" | paste -sd, -))" "FAIL" 0
      _PP_FAILED=$((_PP_FAILED + 1))
      _pp_verdict "$part" FAIL 0 "missing-tool=$(cut -d' ' -f1 <<<"$missing" | paste -sd, -)"
      while IFS= read -r m; do do_log "FATAL pre-push: $label cannot run -- missing tool: $m"; done <<<"$missing"
      return 0
    fi
  fi
  _pp_stopped "$part" && { _pp_not_run "$label" "$part"; return 0; }
  # a spent run budget refuses before the slot queue, never after a wait
  _PP_RUN_LEFT="$(_pp_run_left)"
  if [[ -n "$_PP_RUN_LEFT" && "$_PP_RUN_LEFT" -le 0 ]]; then
    _pp_refused_budget "$label" "$part"; return 0
  fi
  # the part's time starts once it holds its slot: a queue wait is no part time
  if ! _pp_slot_take "$part" "$tree"; then
    local why="no gate slot of this box after ${_PP_SLOT_WAIT}s (SPL_GATE_SLOT_WAIT_MAX)"
    [[ "${_PP_SLOT_WAIT:-0}" -gt 0 ]] || why="an earlier part of this run got no gate slot of this box (SPL_GATE_SLOT_WAIT_MAX)"
    [[ -n "${_PPF_LOCK_REFUSED:-}" ]] && why="another orc-features run held the box's orc-features lock for ${_PP_SLOT_WAIT}s (PRE_PUSH_FEATURES_LOCK_WAIT_MAX)"
    _pp_refused "$label" "$part" SLOT-BUSY "" "$why, not run: box load, not your break -- re-run the gate"
    _PP_SLOT_WAIT=0
    return 0
  fi
  _PP_RUN_LEFT="$(_pp_run_left)"
  if [[ -n "$_PP_RUN_LEFT" && "$_PP_RUN_LEFT" -le 0 ]]; then
    _pp_slot_drop
    _pp_refused_budget "$label" "$part"; return 0
  fi
  _pp_run_exec "$label" "$fn" "$tree" "$base" "$part" "$key" "$SECONDS"
  _pp_slot_drop
  _PP_RUN_LEFT=""
}
# A land run's part re-uses the review run's green (_pp_carry_has, SPL-9086):
# no slot, no run, logged PASS-cached with carry=<review head> base=<its base>.
_pp_run_carried() {  # <label> <tree> <base> <part>; rc 0 = carried
  local c
  [[ "${_PP_REF:-}" == master ]] && _pp_carry_on "$4" || return 1
  if [[ -z "${_PP_CARRY_FETCHED:-}" ]] && _pp_carry_share_on; then
    _PP_CARRY_FETCHED=1  # once per run
    _pp_carry_fetch "$2" || do_log "WARN pre-push: the other boxes' review verdicts were not fetched; only the ones fetched before count"
  fi
  c="$(_pp_carry_has "$2" "$3" "$4")" || { _pp_no_carry "$4" "$c"; return 1; }
  _pp_record "$1 (green review verdict carried: same patch, master's new commits touch none of its inputs)" "PASS" 0
  _pp_verdict "$4" PASS-cached 0 "$c"
  do_log "INFO pre-push: PASS $1 (carried from the review run, $c: same patch, master's new commits touch none of its inputs, SPL-9086)"
}
# Why this land run runs a part instead of carrying it (SPL-9523), one line
# "PART <part> no-carry: <reason>": a count per reason then says what to fix.
# No secs field, so no reader takes it for a verdict (they want "$6 ~ ^[0-9]+s$").
_pp_no_carry() {  # <part> <reason>
  local now who="${SPOOL_AGENT_ID:-${USER:-$(id -un 2>/dev/null)}}"
  TZ=UTC printf -v now '%(%FT%TZ)T' -1
  printf '%s\n' "$now $who PART $1 no-carry: ${2//$'\n'/ } tree=$_PP_TOP HEAD=$_PP_HEAD tier=${_PP_TIER:-fast} ref=$_PP_REF lane=${_PP_LANE:--}" >>"$_PP_LOG" 2>/dev/null || true
  do_log "INFO pre-push: $1 runs, its review verdict is not carried: ${2//$'\n'/ }"
}
# A part the run did not start (SPL-7428): FAIL, never cached, never compared
# with trunk.
_pp_refused() {  # <label> <part> <VERDICT> <detail> <why>
  _pp_record "$1 ($3)" "FAIL" 0
  _PP_FAILED=$((_PP_FAILED + 1)) _PP_REFUSED=1
  [[ -n "$2" ]] && _pp_verdict "$2" "$3" 0 "$4"
  do_log "FATAL pre-push: $3 $1 -- $5"
}
_pp_refused_budget() {  # <label> <part>
  _pp_refused "$1" "$2" RUN-BUDGET "run-budget=$(_pp_run_budget)s" \
    "this run spent its $(_pp_run_budget)s run budget (PRE_PUSH_RUN_BUDGET, cnf env.prepush.run_budget_s.${_PP_TIER:-fast}), not run -- re-run the gate"
}
# The run budget (SPL-7428): the seconds of PART time a whole gate run may
# spend, queue waits not counted. PRE_PUSH_RUN_BUDGET wins, else cnf
# env.prepush.run_budget_s.<tier>; 0 or none = no run budget.
_pp_run_budget() {
  local b="${PRE_PUSH_RUN_BUDGET:-}" v
  if [[ -z "$b" ]]; then
    _pp_budgets_load
    v="_pp_rb_${_PP_TIER:-fast}"; b="${!v:-0}"
  fi
  [[ "$b" =~ ^[0-9]+$ ]] || b=0
  echo "$b"
}
# <- the seconds left of the run budget now; empty when there is none or no
# run started (_pp_run called alone, as the part tests do)
_pp_run_left() {
  local b; b="$(_pp_run_budget)"
  [[ "$b" -gt 0 && -n "${_PP_T0:-}" ]] || return 0
  echo $(( b - (SECONDS - _PP_T0 - ${_PP_WAIT_SUM:-0}) ))
}
# The part itself, after _pp_run's cache and tool checks: the run, and on a
# failure the re-check of the same part on the base ref (under the same slot).
_pp_run_exec() {  # <label> <fn> <tree> <base> <part> <cache key> <start>
  local label="$1" fn="$2" tree="$3" base="$4" part="$5" key="$6" start="$7" rc=0 el
  do_log "INFO pre-push: ==> $label"
  local out; out="$(mktemp "${TMPDIR:-/tmp}/csi-spl-pre-push-out.XXXXXX")"
  _pp_capture "$out" "$fn" "$tree" || rc=$?
  el=$((SECONDS - start))
  if [[ "$rc" -ne 0 ]] && _ppw_halt; then rm -f "$out"; return 0; fi
  if [[ "$rc" -eq 0 ]]; then
    rm -f "$out"
    _pp_record "$label" "PASS" "$el"
    [[ -n "$part" ]] && { _pp_cache_add "$key"; _pp_carry_add "$tree" "$base" "$part"; _pp_verdict "$part" PASS "$el"; }
    do_log "INFO pre-push: PASS $label (${el}s)"
    return 0
  fi
  local note="rc=$rc" why gto=""
  if [[ "$rc" -eq 124 || "$rc" -eq 137 ]]; then
    why="$(_pp_budget_why "$fn")"; note="TIMED OUT after $(_pp_budget "$fn")s${why:+ ($why)}"
  elif gto="$(_pp_go_timeout "$out")"; then
    note="$gto"
  fi
  if [[ "$rc" -eq 127 ]]; then
    # command not found: an environment gap, never "pre-existing on trunk"
    _pp_record "$label (rc=127: a command was not found)" "FAIL" "$el"; _PP_FAILED=$((_PP_FAILED + 1))
    [[ -n "$part" ]] && _pp_verdict "$part" FAIL "$el" "rc=127-command-not-found"
    do_log "FATAL pre-push: FAIL $label -- rc=127, a command it needs is not installed (see the output above)"
    rm -f "$out"; return 0
  fi
  if [[ "$rc" -eq 124 || "$rc" -eq 137 || -n "$gto" ]]; then
    # TIMED OUT: FAIL whatever trunk does (SPL-5588), so trunk is not re-run (p13-01)
    rm -f "$out"; _pp_timed_out "$label" "$part" "$el" "$note"; return 0
  fi
  # Pre-existing on trunk? Re-run the SAME part against the base ref.
  local bwt="" brc=0 bsha bout="" tsig bsig=""
  bsha="$(git -C "$tree" rev-parse --short "$base" 2>/dev/null || echo '?')"
  tsig="$(_pp_sig "$out" "$tree")"
  # the trunk re-check runs inside what is left of the run budget (SPL-7428)
  [[ -n "${_PP_RUN_LEFT:-}" ]] && _PP_RUN_LEFT="$(_pp_run_left)"
  if [[ -n "${_PP_RUN_LEFT:-}" && "$_PP_RUN_LEFT" -le 0 ]]; then
    do_log "WARN pre-push: the run budget is spent -- no re-check of $label on $base; treating the failure as NEW"
  elif _pp_baseline_tree "$tree" "$base"; then
    bwt="$_PP_BASE_WT"
    bout="$(mktemp "${TMPDIR:-/tmp}/csi-spl-pre-push-out.XXXXXX")"
    do_log "INFO pre-push: $label failed ($note) -- re-checking it on $base ($bsha) to see if it is your break or trunk's"
    # only the tree's failed suites: a timeout never reaches here (p13-01)
    _PP_BASE_ONLY="$(_pp_sig_suites "$tsig")"
    _pp_capture "$bout" "$fn" "$bwt" || brc=$?
    _PP_BASE_ONLY=""
    bsig="$(_pp_sig "$bout" "$bwt")"
  else
    do_log "WARN pre-push: could not build a $base baseline for $label -- treating the failure as NEW"
  fi
  local slow="" inc=""
  if [[ "$brc" -eq 0 && -n "$bout" ]]; then
    slow="$(_pp_trunk_slow "$out" "$bout" "$tsig")"
    [[ -n "$slow" ]] || inc="$(_pp_timeout_times "$out" "$bout" "$tsig")"
  fi
  rm -f "$out" ${bout:+"$bout"}
  el=$((SECONDS - start))
  if [[ -n "$slow" ]]; then
    _pp_record "$label (TRUNK SLOW: $slow)" "WARN" "$el"; _PP_PREEXIST=$((${_PP_PREEXIST:-0} + 1))
    [[ -n "$part" ]] && _pp_verdict "$part" WARN-trunk-slow "$el" "$note trunk=$bsha-slow $slow"
    do_log "WARN pre-push: $label ($note) -- only files killed on their cap, and $base $bsha took over 90% of that cap on them too ($slow): box load or a slow test, not your break -- NOT blocking your push"
    return 0
  fi
  [[ -n "$inc" ]] && { _pp_inconclusive "$label" "$part" "$el" "$note" "$base $bsha" "$inc"; return 0; }
  if [[ "$brc" -eq 0 ]]; then
    _pp_record "$label" "FAIL" "$el"; _PP_FAILED=$((_PP_FAILED + 1))
    [[ -n "$part" ]] && _pp_verdict "$part" FAIL "$el" "$note trunk=$bsha-green $(_pp_sig_names "$tsig")"
    do_log "FATAL pre-push: FAIL $label ($note) -- a NEW failure your commits introduce"
    return 0
  fi
  _pp_compare "$label" "$part" "$el" "$note" "$base" "$bsha" "$tsig" "$bsig"
}

# TRUNK SLOW (SPL-7637): the tree's only failures are files the iac runner
# killed on their cap (`timeout <file>` items, 'TIMED OUT (>Cs), killed: f'),
# and trunk's re-run of those files passed but took over 90% of that cap
# ('--- f took Ns'). That read "a NEW failure your commits introduce" (c-230:
# utl-suite killed at 300 s, trunk 276 s, load1 27..52 on 16 cores); it is a
# WARN with both timings. Prints "f tree>Cs trunk=Ns/Cs[; ...]"; 1 = not that.
_pp_trunk_slow() {  # <tree-out> <base-out> <tree-sig>
  local f cap secs out="" times
  times="$(_pp_kill_times "$1" "$2" "$3")" || return 1
  while read -r f cap secs; do
    [[ "$cap" =~ ^[0-9]+$ && "$secs" =~ ^[0-9]+$ ]] && (( cap > 0 && secs * 10 > cap * 9 )) || return 1
    out+="${out:+; }$f tree>${cap}s trunk=${secs}s/${cap}s"
  done <<<"$times"
  printf '%s' "$out"
}
# "<file> <cap> <trunk secs>" per `timeout <file>` item of <tree-sig>: the cap
# from the tree's 'TIMED OUT (>Cs), killed: f', the time from trunk's
# '--- f took Ns' ('?' when either is missing). 1 = an item is not a timeout,
# or there is none.
_pp_kill_times() {  # <tree-out> <base-out> <tree-sig>
  local item f cap secs
  [[ -n "$3" ]] || return 1
  while IFS= read -r item; do
    [[ "$item" == "timeout "* ]] || return 1
    f="${item#timeout }"
    cap="$(awk -v f="$f" 'index($0, "TIMED OUT (>") == 1 && substr($0, index($0, "killed: ") + 8) == f {
      s = substr($0, 13); sub(/s\).*/, "", s); v = s } END { print v }' "$1")"
    secs="$(awk -v f="--- $f took " 'index($0, f) == 1 { s = substr($0, length(f) + 1); sub(/s$/, "", s); v = s } END { print v }' "$2")"
    echo "$f ${cap:-?} ${secs:-?}"
  done <<<"$3"
}

# INCONCLUSIVE (SPL-8278): the tree's only failures are files the iac runner
# killed on their per-test cap, and trunk's re-run of those files passed in
# 90% of the cap or less, or printed no time. A timeout is not compared like
# a failure: the tree run did not finish, so trunk finishing them proves
# nothing about the lane (c-660, SPL-7844, under a box load cordon:
# check-pre-push-e2e.tst.sh >120 s and utl-suite.tst.sh >300 s, trunk 113 s
# and 243 s, no assertion failing, read "a NEW failure your commits
# introduce"; c-001 ruling 1119d4f1). Prints "f tree>Cs trunk=Ns/Cs[; ...]" (trunk=?s when trunk
# printed no time); 1 = some item is not a timeout, so the compare decides.
_pp_timeout_times() {  # <tree-out> <base-out> <tree-sig>
  local f cap secs out="" times
  times="$(_pp_kill_times "$1" "$2" "$3")" || return 1
  while read -r f cap secs; do
    out+="${out:+; }$f tree>${cap}s trunk=${secs}s/${cap}s"
  done <<<"$times"
  printf '%s' "$out"
}
# The verdict: FAIL, the push is refused like any timed-out part ("not
# proven your break", _pp_timed_out), never cached; the log names both times
# and the box load (load1 on nproc, the reading the budgets were scaled by)
# and says re-run the gate. Never "a NEW failure your commits introduce".
_pp_inconclusive() {  # <label> <part> <secs> <note> <base sha> <times>
  local l1 np; _pp_load_read; read -r l1 np <<<"$_PP_LOAD"
  _pp_record "$1 (TIMED OUT, INCONCLUSIVE: not proven your break)" "FAIL" "$3"; _PP_FAILED=$((_PP_FAILED + 1))
  [[ -n "$2" ]] && _pp_verdict "$2" INCONCLUSIVE "$3" "$4 TIMED OUT trunk=${5##* }-green $6 load1=$l1 nproc=$np"
  do_log "FATAL pre-push: INCONCLUSIVE $1 ($4) -- only files killed on their per-test cap on your tree, and $5 finished them ($6) at load1 $l1 on $np cores: a timeout is not compared like a failure, so this is box load or a slow test, not proven your break; re-run the gate"
  return 0
}

# A go test that hits its -timeout panics "panic: test timed out after <d>"
# and exits 1, not 124, so a loaded box's timeout read as "a NEW failure your
# commits introduce" (SPL-7270: c-606 and a-627, 2026-12-04, store group a at
# 1201 and 1202 s of a 20m -timeout, n=2). Such a part is TIMED OUT, like rc
# 124. Only when no test FAILed by assertion ('--- FAIL: '): a real red beside
# it still goes to the trunk compare. The note names the hub-pg groups that
# timed out (their 'FAIL - <kind> group <g> after <n> s: go test TIMED OUT'
# line) and SPOOL_TEST_GO_TIMEOUT, the knob that raises the -timeout.
_pp_go_timeout() {  # <output-file> -> the TIMED OUT note; 1 (no output) when it is no go test timeout
  local d groups
  [[ -s "$1" ]] || return 1
  d="$(sed -n 's/^[[:space:]]*panic: test timed out after \([^ ]*\).*/\1/p' "$1" | sed -n 1p)"
  [[ -n "$d" ]] || return 1
  grep -q -e '--- FAIL: ' "$1" && return 1
  groups="$(sed -n 's/^[[:space:]]*FAIL - \(.* group [^ ]*\) after \([0-9]*\) s: go test TIMED OUT.*/\1 at \2 s/p' "$1" | paste -sd, - | sed 's/,/, /g')"
  echo "go test TIMED OUT after $d${groups:+ ($groups)}; raise it with SPOOL_TEST_GO_TIMEOUT"
}

# A part that TIMED OUT on the tree is refused, never blamed on the lane
# (SPL-3115, SPL-5588): its output was cut wherever the budget ran out, so its
# signature is not comparable with the base's, and on a red base the verdict
# read NEW or pre-existing by where the cut fell (one HEAD read both, n=2).
# The verdict is FAIL with no new= / failing= field whatever trunk would do,
# so trunk is not re-run and no base tree is built (p13-01, SPL-5779: that
# re-check took 1,011 s and 2,708 s, n=2): trunk=not-checked. The log says
# re-run it or raise its budget (the note names the variable that raises it).
_pp_timed_out() {  # <label> <part> <secs> <note>
  local label="$1" part="$2" el="$3" note="$4"
  _pp_record "$label (TIMED OUT: not proven your break)" "FAIL" "$el"; _PP_FAILED=$((_PP_FAILED + 1))
  [[ -n "$part" ]] && _pp_verdict "$part" FAIL "$el" "$note trunk=not-checked timed-out-not-compared"
  do_log "FATAL pre-push: FAIL $label ($note) -- it timed out on your tree, so it is not compared with trunk: box load or a slower test, not proven your break; re-run it, or raise its timeout budget"
  return 0
}

# A part's output is tee'd to <file> as it streams (stdout + stderr), and the
# part runs in THIS shell (a process substitution, not a pipeline), so its rc
# is its own and nothing it sets is lost.
# tee ends only when every writer of its pipe has closed it, and a process the
# part left behind (a test's `setsid` child, a test daemon that escaped its
# cleanup) inherits that write end. Such an orphan held the hook past the part's
# budget for 2h10m and 65 min (n=2, 2026-10-27, SPL-3907). So once the part has
# returned, tee gets PRE_PUSH_ORPHAN_GRACE seconds (default 5) to drain; every
# process still holding the pipe's write end is then the part's orphan: TERM,
# KILL after the same grace, and one WARN line names each (the leaking test).
# A process group would not catch it: `setsid` leaves the group by design.
# The part runs with RUN_LOG_COMPACT empty, so every ./run inside it decides
# its log form by its OWN stdout. From a terminal this hook's ./run exports
# RUN_LOG_COMPACT=0, and a test's `out=$(./run ...)` inherited it: full
# `[REFUSED] <date> ...` lines in place of the compact `REFUSED ...` its
# asserts read (iac-cross, customer-box-role-set.tst.sh, 76 FAILs, n=2,
# SPL-7139). The hook's own log keeps its form: the empty value is set for
# this call only.
_pp_capture() {  # <file> <fn> <tree>
  local f="$1" fn="$2" rc=0 _PP_TEE=""; shift 2
  RUN_LOG_COMPACT='' _pp_capture_part "$fn" "$@" > >(tee "$f") 2>&1 || rc=$?
  _pp_drain "$_PP_TEE" || _pp_orphans_reap "$_PP_TEE"
  wait "$_PP_TEE" 2>/dev/null || true
  [[ -n "${_PP_CB_LANE:-}" && "${1:-}" == "$_PP_TOP" ]] && _PP_CB_TAIL="$(tail -n 20 "$f" 2>/dev/null)"
  return "$rc"
}
# _PP_TEE is set before the part runs: a signal's trap fires inside the call
_pp_capture_part() { _PP_TEE=$!; _pp_ls_wrap "$@"; }
# The trap's last lines went into the part's tee (SPL-10288): close every copy
# of the pipe this shell holds (1, 2 and the one bash keeps for the call), then
# give tee the grace to write them. A 2nd signal does not cut that short.
_pp_capture_flush() {
  local l fd
  [[ -n "${_PP_TEE:-}" ]] || return 0
  trap '' INT TERM HUP
  for l in "/proc/$BASHPID/fd/"*; do
    [[ "$l" -ef "/proc/$_PP_TEE/fd/0" ]] && { fd="${l##*/}"; exec {fd}>&-; }
  done
  _pp_drain "$_PP_TEE" 2>/dev/null || true
}
_pp_alive() {  # <pid>: running (a zombie is not)
  local s; s="$(ps -o stat= -p "$1" 2>/dev/null)" && [[ -n "$s" && "$s" != Z* ]]
}
_pp_drain() {  # <pid>: 0 when it ends within PRE_PUSH_ORPHAN_GRACE seconds
  local i n=$(( ${PRE_PUSH_ORPHAN_GRACE:-5} * 10 ))
  for (( i = 0; i <= n; i++ )); do
    _pp_alive "$1" || return 0
    sleep 0.1
  done
  return 1
}
# The pids (but <tee> and this shell) holding the write end of <tee>'s stdin
# pipe: an fd that links to its pipe:[inode] with O_WRONLY in its fdinfo flags.
_pp_pipe_writers() {  # <tee pid>
  local ino pat l p fd fl
  ino="$(readlink "/proc/$1/fd/0" 2>/dev/null)" || return 0
  [[ "$ino" == pipe:* ]] || return 0
  pat="${ino//[/\\[}"; pat="${pat//]/\\]}"
  find /proc/[0-9]*/fd -maxdepth 1 -lname "$pat" 2>/dev/null | while IFS= read -r l; do
    p="${l#/proc/}"; p="${p%%/*}"; fd="${l##*/}"
    [[ "$p" == "$1" || "$p" == "$BASHPID" || "$p" == "$$" ]] && continue
    fl="$(awk '/^flags:/ { print $2 }' "/proc/$p/fdinfo/$fd" 2>/dev/null)"
    [[ -n "$fl" ]] && (( (8#$fl & 3) == 1 )) && echo "$p"
  done | sort -un
}
_pp_orphans_reap() {  # <tee pid>
  local tee="$1" g="${PRE_PUSH_ORPHAN_GRACE:-5}" p sig
  for sig in TERM KILL; do
    for p in $(_pp_pipe_writers "$tee"); do
      do_log "WARN pre-push: orphan pid $p ($(ps -o args= -p "$p" 2>/dev/null | cut -c1-160)) still held the part's output pipe ${g}s after the part ended -- sending $sig; the test that started it leaks a process"
      kill "-$sig" "$p" 2>/dev/null || true
    done
    _pp_drain "$tee" && return 0
  done
  do_log "WARN pre-push: the part's output pipe is still held after TERM and KILL -- ending its tee (pid $tee) so the hook goes on"
  kill "$tee" 2>/dev/null || true
}

# The FAILURE SIGNATURE of a part's output: one normalised item per failing
# thing, sorted, unique. "Pre-existing" is decided on these, never on the rc
# alone: c-304's new gofmt + TestCleanCodeGate failures (2026-10-05) hid
# behind an unrelated trunk red because both trees merely exited non-zero.
#   go-test <Name>         '--- FAIL: <Name>'          go-pkg <pkg>  'FAIL<tab><pkg> ...'
#   gofmt <file>           the list after 'gofmt needed on:'
#   diag <file>: <msg>     'file.ext:L[:C]: msg' (vet, compile, shellcheck,
#                          hygiene, ruff), 'file.ts(L,C): error ...',
#                          'file.vue:L:C - error ...' -- line:col dropped,
#                          so an edit above a trunk finding does not "move" it
#   fail <desc>            bash 'FAIL: <desc> -- <detail>' / 'FAIL - <desc>' (detail dropped)
#   suite <file>           'FAILED: <file>' (the iac/orc suite runners; never
#                          'FAILED: <number>', a test's own count, SPL-10075); also
#                          every <feature>/<file>.sh of run-ci-tests.sh (its
#                          '=== <feature>/<file>.sh' header) whose section holds
#                          a failing item, so the file reads the same on both
#                          trees at one granularity: one tree's FAILED: line
#                          for it is no NEW item when the other tree failed an
#                          assertion of that file but printed no FAILED: line
#                          (SPL-8482, c-999's and c-054's land gates)
#   timeout <file>         'TIMED OUT ... killed: <file>'
#   test <title>           TAP 'not ok N - <title>', node '✖ <title>'
#   e2e <spec> › <title>   playwright '✘ ... › <spec> › <title>'
#   e2e-file <path>        wui e2e runner '  FAIL tests/e2e/<file>.test.mjs (exit ...)'
#   e2e <check>            wui e2e check '  FAIL <check>: <detail>' (detail dropped:
#                          its JSON boxes and px numbers differ per run and font)
#   unit-file <file>       wui unit runner '  FAIL <file>.test.mjs (exit|signal ...)'
#   unit <file> › <check>  wui unit check '  FAIL <check> <why>' under the runner's
#                          '──[i/n] <file>.test.mjs' header: the whole text, as
#                          ': ' is inside check names ('mock: ...'); a trailing
#                          JSON token is dropped (SPL-5094); only for a file
#                          the runner's summary lists as failed, so a passing
#                          file's planted control FAIL is no item (SPL-5320);
#                          no summary (a killed run): every such line counts
#   check <text>           any other indented 'FAIL <text>' with no ': '
#   lint <line>            'SYNTAX ...:', 'COMPOSE schema:', 'HCL parse:',
#                          'LOCKFILE', 'GO MOD:', 'terraform fmt:'
#   panic <msg>            'panic: <msg>'
# No item: a report-only perf-*.sh run (run-ci-tests.sh), every line from
# '=== perf, reported, not gating: <f>' to its '=== perf <f>: PASS|OVER
# BUDGET' line; its FAIL carries the measured ms, so it read NEW every run.
# A killed run prints no closing line: the runner's 'UNFINISHED ' and the
# part's 'FAILED: ' / 'TIMED OUT ' lines end the section and still count.
# Normalised: the tree root (a bare mention reads <tree>), /tmp and $TMPDIR
# paths (CI's TMPDIR is not /tmp), hex ids and digit runs (7+, so epoch
# seconds too), colour codes and a trailing duration are stripped, so the same
# failure reads the same on both trees. So is the clock (SPL-7912): an ISO
# stamp, 20261214T0212Z and HH:MM:SS read <time>; the span in 'in|after|took
# 4s' and '4s ago|old' reads <dur> (a bare '30s' may be a limit: kept). The
# 2nd, 3rd ... line that ends up as one such text reads '<text> (x2)', (x3),
# so a case trunk lacks is never merged away.
# An output with no such line yields an EMPTY signature.
_pp_sig() {  # <output-file> <tree-root>
  [[ -s "$1" ]] || return 0
  local tmpd="${TMPDIR:-/tmp}"
  awk -v root="${2%/}" -v tmpd="${tmpd%/}" '
    function lit(s, a, b,   i, o) { o = ""; if (a == "" || a == "/tmp") return s
      while ((i = index(s, a)) > 0) { o = o substr(s, 1, i - 1) b; s = substr(s, i + length(a)) }
      return o s }
    BEGIN { D = "[0-9][0-9]"; HM = "[0-2][0-9]:[0-5][0-9]"; F = "([.,][0-9]+)?"; Z = "(Z|[+-]" D ":?" D ")?"
      T = "(" D D "-" D "-" D "[T ]" HM "(:" D F ")?" Z "|" D D D D "T" D D "(" D ")?" Z "|" HM ":[0-5][0-9]" F Z ")"
      U = "[0-9]+(\\.[0-9]+)? ?(ms|s|sec|m|min|h)"; U = U "( ?" U ")*" }
    # each v between a and z, on its own (no letter, digit or digit: beside it), reads w
    function vol(s, a, v, z, w,   o, t) { o = ""
      while (match(s, "(^|[^A-Za-z0-9:]|[^0-9]:|^:)" a v z "([^A-Za-z0-9:]|:[^0-9]|:?$)")) {
        t = substr(s, RSTART, RLENGTH); sub(v, w, t); o = o substr(s, 1, RSTART - 1) t; s = substr(s, RSTART + RLENGTH) }
      return o s }
    function norm(s) {
      s = lit(s, root "/", ""); s = lit(s, root, "<tree>"); s = lit(s, tmpd "/", "/tmp/")
      gsub(/\033\[[0-9;]*[A-Za-z]/, "", s); gsub(/\r/, "", s)
      gsub(/\/tmp\/[^ \t:\047")]*/, "<tmp>", s)
      s = vol(s, "", T, "", "<time>"); s = vol(s, "(in|after|took) ", U, "", "<dur>"); s = vol(s, "", U, " (ago|old)", "<dur>")
      gsub(/[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]*/, "<sha>", s)
      sub(/[ \t]*\(?[0-9]+(\.[0-9]+)?m?s\)?[ \t]*$/, "", s)
      gsub(/[ \t]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s)
      return s }
    function emit(kind, s) { s = norm(s); if (s == "") return
      if (sect != "" && kind != "suite" && kind != "timeout") own[sect] = 1
      s = kind " " s; if (s ~ /<(time|dur)>/ && ++seen[s] > 1) s = s " (x" seen[s] ")"; print s }
    function nojson(s) { sub(/[ \t]+[[{][^ \t]*[ \t]*$/, "", s); return s }
    function after(s, re) { if (match(s, re)) return substr(s, RSTART + RLENGTH); return s }
    { line = $0; gsub(/\033\[[0-9;]*[A-Za-z]/, "", line) }
    line ~ /^=== perf, reported, not gating: / { perf = 1; sect = ""; next }
    line ~ /^(::warning::)?=== perf [^ ]+: (PASS|OVER BUDGET)/ { perf = 0; next }
    perf && line ~ /^(FAILED: |UNFINISHED |TIMED OUT )/ { perf = 0 }
    perf { next }
    line ~ /^=== [^ \/]+\/[^ \/]+\.sh[ \t]*$/ { sect = line; sub(/^=== /, "", sect); sub(/[ \t]+$/, "", sect); next }
    line ~ /^===/ { sect = "" }
    fmt && line ~ /^[ \t]*[^ \t]+\.go[ \t]*$/ { emit("gofmt", line); next }
    { fmt = 0 }
    line ~ /^gofmt needed on:/ { fmt = 1; next }
    line ~ /--- FAIL: / { s = after(line, "--- FAIL: "); sub(/ .*/, "", s); emit("go-test", s); next }
    line ~ /^[ \t]*FAIL(:| -) / { s = after(line, "FAIL(:| -) "); sub(/ -- .*/, "", s); emit("fail", s); next }
    line ~ /^[ \t]*FAIL tests\/e2e\/[^ ]+\.test\.mjs/ { s = after(line, "FAIL "); sub(/ .*/, "", s); emit("e2e-file", s); next }
    line ~ /^──\[[0-9]+\/[0-9]+\] [^ \/]+\.test\.mjs[ \t]*$/ { ufile = line; sub(/^[^\]]*\] /, "", ufile); next }
    line ~ /^unit runner: / { if (line ~ / file\(s\) (passed|FAILED)/) usum = 1; ufile = ""; next }
    line ~ /^[ \t]+FAIL [^ \t:\/]+\.test\.mjs \((exit|signal) / { s = after(line, "FAIL "); sub(/ .*/, "", s); ufail[s] = 1; emit("unit-file", s); next }
    ufile != "" && line ~ /^[ \t]+FAIL [^ \t]/ { un++; ukf[un] = ufile; ukc[un] = nojson(after(line, "FAIL ")); next }
    line ~ /^[ \t]+FAIL [^ \t]/ && index(line, ": ") { s = after(line, "FAIL "); s = substr(s, 1, index(s, ": ") - 1); emit("e2e", s); next }
    line ~ /^[ \t]+FAIL [^ \t]/ { emit("check", nojson(after(line, "FAIL "))); next }
    line ~ /^FAIL[ \t]+[^ \t]+/ { split(line, f, /[ \t]+/); emit("go-pkg", f[2]); next }
    line ~ /^FAILED: [0-9]+([ \t]|$)/ { next }
    line ~ /^FAILED: / { s = after(line, "^FAILED: "); sub(/ .*/, "", s); emit("suite", s); next }
    line ~ /TIMED OUT .*killed: / { s = after(line, "killed: "); emit("timeout", s); next }
    line ~ /^[ \t]*not ok [0-9]+ / { s = after(line, "not ok [0-9]+ (- )?"); sub(/ # .*/, "", s); emit("test", s); next }
    line ~ /^[ \t]*✖ / { emit("test", after(line, "✖ ")); next }
    line ~ /✘/ && line ~ /›/ { s = after(line, "\\] › "); gsub(/:[0-9]+:[0-9]+/, "", s); emit("e2e", s); next }
    line ~ /^[ \t]*panic: / { emit("panic", after(line, "panic: ")); next }
    line ~ /^(SYNTAX [^:]*|COMPOSE schema|HCL parse|LOCKFILE|GO MOD|terraform fmt):? / { emit("lint", line); next }
    line ~ /^[^ \t]+\([0-9]+,[0-9]+\): / {
      s = line; p = index(s, "("); f1 = substr(s, 1, p - 1); emit("diag", f1 ": " after(s, "\\([0-9]+,[0-9]+\\): ")); next }
    line ~ /^[ \t]*(vet: )?[^ \t:]+\.[A-Za-z0-9]+:[0-9]+(:[0-9]+)?(:| - )/ {
      s = line; sub(/^[ \t]*(vet: )?/, "", s); f1 = s; sub(/:.*/, "", f1); sub(/^\.\//, "", f1)
      emit("diag", f1 ": " after(s, ":[0-9]+(:[0-9]+)?(:| - )[ \\t]*")); next }
    END { sect = ""; for (i = 1; i <= un; i++) if (!usum || (ukf[i] in ufail)) emit("unit", ukf[i] " › " ukc[i])
      for (o in own) emit("suite", o) }
  ' "$1" | sort -u
}

# Block or WARN on two failure signatures: WARN-pre-existing only when every
# item failing on the tree also fails on the base; an empty tree signature
# (nothing parseable) BLOCKS -- fail closed, never "pre-existing" by default.
_pp_compare() {  # <label> <part> <secs> <note> <base> <bsha> <tree-sig> <base-sig>
  local label="$1" part="$2" el="$3" note="$4" base="$5" bsha="$6" tsig="$7" bsig="$8" new old
  if [[ -z "$tsig" ]]; then
    _pp_record "$label (no parseable failure to compare with $base $bsha)" "FAIL" "$el"; _PP_FAILED=$((_PP_FAILED + 1))
    [[ -n "$part" ]] && _pp_verdict "$part" FAIL "$el" "$note trunk=$bsha-red unparseable"
    do_log "FATAL pre-push: FAIL $label ($note) -- it fails on $base $bsha too, but its output names no failing item to compare (fail closed: blocked, not pre-existing)"
    return 0
  fi
  new="$(comm -23 <(printf '%s\n' "$tsig") <(printf '%s\n' "$bsig" | sed '/^$/d') | paste -sd';' -)"
  old="$(comm -12 <(printf '%s\n' "$tsig") <(printf '%s\n' "$bsig" | sed '/^$/d') | paste -sd';' -)"
  if [[ -n "$new" ]]; then
    _pp_record "$label (NEW on your tree: $new)" "FAIL" "$el"; _PP_FAILED=$((_PP_FAILED + 1))
    [[ -n "$part" ]] && _pp_verdict "$part" FAIL "$el" "$note trunk=$bsha-red new=$(tr ';' '\n' <<<"$new" | wc -l) $(_pp_sig_names "$(tr ';' '\n' <<<"$new")")"
    do_log "FATAL pre-push: FAIL $label ($note) -- $base $bsha is red too, but NOT with these: NEW on your tree: $new"
    [[ -n "$old" ]] && do_log "INFO pre-push: $label pre-existing: $old"
    return 0
  fi
  _pp_record "$label (PRE-EXISTING on $base $bsha)" "WARN" "$el"; _PP_PREEXIST=$((${_PP_PREEXIST:-0} + 1))
  [[ -n "$part" ]] && _pp_verdict "$part" WARN-pre-existing "$el" "trunk=$bsha $note"
  do_log "WARN pre-push: $label fails on your tree AND on $base $bsha ($note) with the same failures -- pre-existing: $old -- NOT blocking your push"
  return 0
}

# The parts this run plans: sets the caller's changed, mode, parts, all and
# lint (and, through _ppl_plan and _pp{e,f,x}_parts, the _PPL_/_PPE_/_PPF_/
# _PPX_ locals do_check_pre_push declares). The lint parts run right after
# hygiene: seconds, and the likeliest red.
_pp_plan_parts() {  # <tree> <base> <only>
  local tree="$1" base="$2" only="$3" p sel lint_all
  all="hygiene blog iac orc orc-features wui-vendor wui-lang-review wui wui-e2e api" parts="hygiene" changed=""
  _PP_WUI_SCOPE="" _PP_ORC_SCOPE="" _PP_PG="$(_pp_pg_need "$tree" "$base")"
  if [[ "$mode" == full ]]; then
    parts="$all"
    # full mode still diffs for lint-migration: say so, never a silent SKIP-untouched (SPL-5409)
    _pp_changed "$tree" "$base" >/dev/null \
      || do_log "WARN pre-push: cannot diff against '$base' (unknown ref?) -- full mode: lint-migration cannot tell which migrations changed and checks NONE"
  elif ! changed="$(_pp_changed "$tree" "$base")"; then
    do_log "WARN pre-push: cannot diff against '$base' (unknown ref?) -- widening to FULL so no gate is skipped silently"
    mode=full; parts="$all"
  else
    for p in blog iac orc wui-vendor wui api; do
      sel="$changed"
      # wui: an edit to an existing e2e/bench file is not a wui input (CLE-77946:
      # an e2e-only lane re-ran the 150..260 s part after every rebase and lost
      # the trunk race 12 times in a row)
      [[ "$p" == wui ]] && sel="$(_pp_wui_select "$changed" "$tree" "$base")"
      [[ -n "$(_pp_code_dirs "$p")" ]] && sel="$(_pp_code_select "$p" "$changed" "$tree")"
      # shellcheck disable=SC2046
      _pp_touches "$sel" $(_pp_paths "$p") || continue
      parts+=" $p"
      # the full tier keeps the whole wui part
      [[ "$p" == wui && "$_PP_TIER" != full ]] && _PP_WUI_SCOPE="$(_pp_wui_scope "$sel" "$tree")"
    done
    [[ " $parts " == *" iac "* ]] && _pp_iac_doc_only "$changed" "$tree"
    # orc on the fast tier with no orc shell file in the push: no bash guards
    [[ " $parts " == *" orc "* && "$_PP_TIER" != full ]] && ! _pp_orc_shell_changed "$changed" "$tree" && _PP_ORC_SCOPE=nosh
    # reads the outgoing commits, not paths (no _pp_paths: never cached)
    _pp_touches "$changed" "$_PPR_LOCALES" && parts+=" wui-lang-review"
    # a cnf path selects the cnf render check, alone or in a mixed push (the
    # iac fast tier skips the slow render-parity tests, and a rename into cnf
    # from outside lists both paths, SPL-5409); it no longer selects iac
    _pp_touches "$changed" csi-spl-cnf/csi-spl && parts+=" cnf"
  fi; _ppe_parts "$changed" "$tree"; _ppf_parts "$changed" "$tree"; _ppx_parts "$changed" "$tree"
  # the full tier's api part runs the Postgres tests itself
  [[ "$_PP_TIER" != full && "$_PP_PG" == run\ * ]] && parts+=" api-pg"
  if [[ "$only" == override ]]; then
    # The override skips the slow parts, never these: c-226's override landed
    # a duplicate migration 0119 that lint-migration refuses in a second.
    PRE_PUSH_LINT=1 PRE_PUSH_LINT_ONLY=lint-migration _ppl_plan "$changed" "$mode" "$_PP_TIER" "$tree"
    lint="$_PPL_SELECTED"
    parts="hygiene${lint:+ $lint}"; all="hygiene lint-migration"; _PP_WUI_SCOPE=""
  else
    _ppl_plan "$changed" "$mode" "$_PP_TIER" "$tree"; lint="$_PPL_SELECTED"
    lint_all="$_PPL_FAST"; [[ "$_PP_TIER" == full ]] && lint_all+=" $_PPL_SLOW"
    all="hygiene stale-tree owner-orders commit-links arch diff-cap $lint_all blog cnf iac iac-cross orc orc-features wui-vendor wui-lang-review wui wui-e2e api"; [[ "$_PP_TIER" == full ]] || all+=" api-pg"
    parts="${parts/hygiene/hygiene stale-tree owner-orders commit-links arch diff-cap${lint:+ $lint}}"
    [[ "$only" == lint ]] && { parts="$lint"; all="$lint_all"; _PP_WUI_SCOPE=""; }
  fi
  return 0
}

# Runs every planned part (a SKIP verdict for the rest), the advisory typos and
# release-note checks, then prints the summary. Sets the caller's _PP_NAMES,
# _PP_STAT, _PP_SECS, _PP_FAILED and _PP_PREEXIST through _pp_run.
_pp_run_parts() {  # <tree> <base> <only> <changed>
  local tree="$1" base="$2" only="$3" changed="$4" p i
  _pp_baseline_reap "$tree"
  # Record this run so do_stop_pre_push can stop it by pid -- never by a
  # pattern (`pkill -f do_check_pre_push` also matches every agent's argv).
  local _PP_PID="$BASHPID" _PP_PIDFILE="${PRE_PUSH_PIDFILE:-$(_pp_pidfile "$tree")}"
  mkdir -p "$(dirname "$_PP_PIDFILE")" 2>/dev/null || true
  printf '%s %s %s %s\n' "$_PP_PID" "$(ps -o pgid= -p "$_PP_PID" 2>/dev/null | tr -d ' ')" \
    "$(_pp_starttime "$_PP_PID")" "$tree" >"$_PP_PIDFILE" 2>/dev/null \
    || do_log "WARN pre-push: cannot write $_PP_PIDFILE -- do_stop_pre_push will not find this run"
  local _PP_BUSY_TREE=""
  _pp_busy_mark "$tree"
  # a kill mid-run must not leave the baseline worktree (or the pidfile)
  # behind, nor end the run with no verdict (_pp_interrupted)
  local _pp_old_traps; _pp_old_traps="$(trap -p INT TERM HUP)"
  local _PP_CUR="" _PP_CUR_T0="$SECONDS" _PP_T0="$SECONDS" _PP_WAIT_SUM=0 _PP_SLOT_REFUSED="" _PP_RUN_LEFT=""
  # one gate slot for the whole run (SPL-9019): left = its planned slot parts
  local _PP_SLOT_HOLD=1 _PP_HOLD_FD="" _PP_HOLD_FILE="" left=" "
  # the first part with a new failure, and the slot parts left out after it (SPL-9449)
  local _PP_STOP="" _PP_NOT_RUN="" _PP_REFUSED="" failed
  for p in $all; do
    [[ " $parts " == *" $p "* && " ${PRE_PUSH_SLOT_PARTS-$_PP_SLOT_PARTS} " == *" $p "* ]] && left+="$p "
  done
  # shellcheck disable=SC2064
  trap "_pp_interrupted INT 130 '$tree'" INT
  # shellcheck disable=SC2064
  trap "_pp_interrupted TERM 143 '$tree'" TERM
  # shellcheck disable=SC2064
  trap "_pp_interrupted HUP 129 '$tree'" HUP
  for p in $all; do
    if [[ " $parts " == *" $p "* ]]; then
      _PP_CUR="$p" _PP_CUR_T0="$SECONDS" _PP_REFUSED="" failed="$_PP_FAILED"
      _pp_run "$(_pp_label "$p")" "$(_pp_fn "$p")" "$tree" "$base" "$p"
      _pp_follow_after "$p" "$tree" "$base" && break
      left="${left/ $p / }"
      [[ -z "$_PP_STOP" && -z "$_PP_REFUSED" && "$_PP_FAILED" -gt "$failed" ]] && _PP_STOP="$p"
      [[ -n "${left// /}" && -z "$_PP_STOP" ]] || _pp_slot_hold_end
    elif [[ " ${_PP_REVIEW_CUT:-} " == *" $p "* ]]; then
      _pp_verdict "$p" SKIP-review 0
    else
      _pp_verdict "$p" SKIP-untouched 0
    fi
  done
  _PP_CUR=""
  _pp_slot_hold_end
  _pp_follow_again "$tree" "$base"

  [[ -n "$changed" && "${PRE_PUSH_LINT:-1}" != 0 && "$only" != override ]] && _ppl_typos "$changed" "$tree"
  # spec 065 L11: every pushed commit carries its release note, or the push is
  # refused; the override and PRE_PUSH_LINT=0 skip it like the lint parts, and
  # the CI job release-note (workflow 10) is their backstop (spec 065 5.1)
  [[ "${PRE_PUSH_LINT:-1}" != 0 && "$only" != override ]] && _pp_release_note_load && _pp_release_note "$tree" "$base"

  _pp_baseline_cleanup "$tree"
  _pp_pidfile_drop
  trap - INT TERM HUP
  [[ -n "$_pp_old_traps" ]] && eval "$_pp_old_traps"

  _pp_summary
  # machine-readable, for do_spl_review_ready: these parts have no verdict
  [[ -z "$_PP_NOT_RUN" ]] || echo "PRE_PUSH_NOT_RUN parts=$_PP_NOT_RUN after=$_PP_STOP"
  return 0
}
# Sources check-release-note.func.sh unless _pp_release_note is already defined.
_pp_release_note_load() {
  declare -F _pp_release_note >/dev/null && return 0
  # shellcheck source=check-release-note.func.sh
  . "$(dirname "${BASH_SOURCE[0]}")/check-release-note.func.sh"
}

_pp_summary() {
  local i
  echo ""
  echo "============ pre-push summary (mode=$mode tier=$_PP_TIER) ============"
  for i in "${!_PP_NAMES[@]}"; do
    printf '  %-4s %5ss  %s\n' "${_PP_STAT[$i]}" "${_PP_SECS[$i]}" "${_PP_NAMES[$i]}"
  done
  echo "======================================================================"
}

# The INT/TERM/HUP handler of _pp_run_parts (SPL-6213). A rotated pane's
# signal (sudo relays it to ./run) used to end a full-tier run right after the
# orc suite's last line: bash runs a trap only when the foreground child
# returns, and the old trap cleaned up and exited with no line anywhere, so
# the run read as a gate that stopped mid-way (n=2, 2026-11-21). Now the part
# it stopped in reads INTERRUPTED, every part not reached SKIP-interrupted, and
# one overall `tree INTERRUPTED` verdict: the part lines on stdout and in
# pre-push.log, the tree line in pre-push.log only; then the summary; the rc
# stays 128 + the signal. Reads _pp_run_parts' locals.
_pp_interrupted() {  # <INT|TERM|HUP> <rc> <tree>
  local sig="$1" rc="$2" p seen=""
  trap - INT TERM HUP
  for p in $all; do
    [[ -n "$_PP_CUR" && " $parts " == *" $p "* ]] || continue
    if [[ "$p" == "$_PP_CUR" ]]; then
      seen=1
      echo "PART $p INTERRUPTED (signal $sig)"
      _pp_verdict "$p" INTERRUPTED "$((SECONDS - _PP_CUR_T0))" "signal=$sig"
      _pp_record "$(_pp_label "$p") (INTERRUPTED: signal $sig)" "INTR" "$((SECONDS - _PP_CUR_T0))"
      _PP_SLOT_SKIP=""  # its slot=skip-p50 is not the later lines'
    elif [[ -n "$seen" ]]; then
      echo "PART $p SKIP-interrupted (signal $sig)"
      _pp_verdict "$p" SKIP-interrupted 0 "signal=$sig"
    fi
  done
  _pp_verdict tree INTERRUPTED "$((SECONDS - _PP_T0))" "signal=$sig${_PP_CUR:+ part=$_PP_CUR}"
  _pp_slot_hold_end
  _pp_baseline_cleanup "$3"
  _pp_pidfile_drop
  _pp_summary
  do_log "FATAL pre-push: INTERRUPTED (signal $sig)${_PP_CUR:+ in part $_PP_CUR} -- no verdict for this tree, do not push on it; re-run the gate (rc=$rc)"
  _pp_capture_flush
  exit "$rc"
}

# The lane circuit breaker (spec 208 part 6, SPL-9253) lives in csi-spl-orc:
# a lane's 2nd identical counted FAIL in a row, or 3rd identical INCONCLUSIVE
# (SPL-8278), returns 42 and sends the dispatch holder one failure summary. No
# such file (an iac-only copy of the gate): no-op stubs, the gate runs as before.
_pp_cb_load() {
  declare -F _pp_cb_end >/dev/null && return 0
  local f; f="$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-orc/src/bash/run/spl-circuit-breaker.func.sh"
  # shellcheck source=/dev/null
  [[ -r "$f" ]] && . "$f" && return 0
  _pp_cb_setup() { _PP_CB_LANE=""; }; _pp_cb_note() { :; }; _pp_cb_end() { return "$1"; }
}

# ./run sources every *.func.sh into one shell: a top-level `set -e` in any of
# them (a lane's file, 2026-10-17) killed this gate at its first false command,
# with no PART line and no summary. The gate runs with errexit off and puts it
# back on return; func-sh-no-top-level-errexit.tst.sh refuses such a file.
do_check_pre_push() {
  [[ $- == *e* ]] && { set +e; trap 'set -e; trap - RETURN' RETURN; do_log "WARN pre-push: errexit (set -e) leaked in from a sourced file -- off for this gate, back on when it returns"; }
  local tree="${PRE_PUSH_TREE:-$APP_PATH}"
  local mode="${PRE_PUSH_MODE:-fast}" base="${PRE_PUSH_BASE:-origin/master}"
  local _PP_TIER="${PRE_PUSH_TIER:-fast}" _PP_REF _PP_LANE _PP_REVIEW_CUT=""
  # the parts' suites are the gate's own: no hand-run re-exec (SPL-8968, suite-
  # hand-run.func.sh), and never in the box's zone (spec 207 rule 4, SPL-7988)
  local -x SPL_SUITE_CALLER=gate TZ=UTC
  case "$mode" in fast|full) ;; *) do_log "FATAL pre-push: PRE_PUSH_MODE must be fast or full (got '$mode')"; return 2 ;; esac
  git -C "$tree" rev-parse --git-dir >/dev/null 2>&1 \
    || { do_log "FATAL pre-push: $tree is not a git checkout"; return 2; }
  _pp_ref_tier_setup || return 2
  _pp_budgets_load  # once, so every part's $(_pp_budget) subshell reads it, not the cnf
  local _PP_CB_LANE _PP_CB_SIGS _PP_CB_TMOS _PP_CB_TAIL _PP_CB_TAILF SPL_CB_NESTED="${SPL_CB_NESTED:-}"; _pp_cb_load; _pp_cb_setup
  # A git hook can inherit a stripped PATH (measured 2026-10-01: a lane's push
  # FAILed missing-tool=yq with yq in /usr/local/bin). APPEND the usual install
  # dirs, as _pp_pnpm does, so a present tool is found; an absent one still FAILs.
  local extra="${PRE_PUSH_EXTRA_PATH-/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin}"
  [[ -n "$extra" ]] && export PATH="$PATH:$extra"
  local cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl"
  local _PP_LOG="${PRE_PUSH_LOG:-$cache_dir/pre-push.log}"
  local _PP_CACHE="${PRE_PUSH_CACHE:-$cache_dir/pre-push.parts.green}"
  local _PP_PASS="${PRE_PUSH_PASS:-$(dirname "$_PP_CACHE")/pre-push.tree.pass}" _PP_SKIP="${PRE_PUSH_SKIP_PASSED:-0}"
  # Not inherited by the parts: the iac suite's own tests run this gate on
  # throwaway trees, and must neither skip on nor write to the caller's record.
  export -n PRE_PUSH_SKIP_PASSED PRE_PUSH_PASS 2>/dev/null || true
  local _PP_TOP="$tree" _PP_HEAD _PP_CARRY_FETCHED=""
  _PP_HEAD="$(git -C "$tree" rev-parse --short HEAD 2>/dev/null || echo '?')"

  local only="${PRE_PUSH_ONLY:-}"
  case "$only" in ''|lint|override) ;; *) do_log "FATAL pre-push: PRE_PUSH_ONLY must be empty, lint or override (got '$only')"; return 2 ;; esac
  local all parts changed lint
  local -A _PPL_FILES=()
  local _PPL_SELECTED="" _PPE_FILES="" _PPE_CUT="" _PPF_FEATS="" _PPX_TESTS="" _PP_IAC_ONLY="" _PP_ORC_SCOPE="" _PP_PG=""
  _pp_plan_parts "$tree" "$base" "$only"
  [[ -n "$only" ]] || _pp_review_cut

  # A machine-readable plan line (also the whole of PLAN mode's output).
  echo "PRE_PUSH_PLAN mode=$mode tier=$_PP_TIER parts=$parts${_PP_WUI_SCOPE:+ wui-scope=$_PP_WUI_SCOPE}${_PP_ORC_SCOPE:+ orc-scope=$_PP_ORC_SCOPE}"
  [[ -n "$_PP_IAC_ONLY" ]] && echo "PRE_PUSH_IAC_ONLY $_PP_IAC_ONLY"
  [[ -n "$only" ]] || _pp_pg_line
  if [[ "${PRE_PUSH_PLAN:-0}" == 1 ]]; then
    do_log "INFO pre-push PLAN only (mode=$mode tier=$_PP_TIER): $parts"
    return 0
  fi

  # The hook's second run on a tree this gate already passed whole: skip it.
  local tkey=""
  _pp_tree_pass_eligible "$only" && tkey="$(_pp_tree_key "$tree" "$_PP_TIER" "$parts" "$base")"
  if [[ "$_PP_SKIP" == 1 ]] && _pp_tree_pass_vouches "$tkey" "$tree" "$base"; then
    _pp_verdict tree PASS-tree 0 "key=${tkey:0:12} parts=${parts// /,}"
    do_log "INFO pre-push: PASS -- this exact tree ($(git -C "$tree" rev-parse --short 'HEAD^{tree}' 2>/dev/null)) already passed every part above (key ${tkey:0:12}); nothing re-run"
    return 0
  fi

  do_log "INFO pre-push: mode=$mode tier=$_PP_TIER base=$base parts: $parts"
  [[ "$_PP_TIER" == fast ]] && do_log "INFO pre-push: fast tier -- go test -race, hub-pg (api-pg here on a store, auth or rdb change), hub-gcs, build-stripped and the slow iac tests (terraform validate, tpl-gen renders) run in CI workflow 10/20, not here"

  local -a _PP_NAMES=() _PP_STAT=() _PP_SECS=()
  local _PP_FAILED=0 _PP_PREEXIST=0 _PPW_BASE="$base" _PPW_DONE="" _PPW_STATE="" _PPW_RC=0
  _ppw_start "$tree"; _pp_run_parts "$tree" "$base" "$only" "$changed"; _ppw_finish "$tree" && return "$_PPW_RC"

  if [[ "$_PP_FAILED" -gt 0 ]]; then
    do_log "FATAL pre-push: $_PP_FAILED part(s) FAILED -- do not push until green"
    _pp_cb_end 1; return
  fi
  # Record the whole-tree pass: every part PASS or a red trunk has too
  # (_pp_tree_pass_record; the advisory typos WARNs do not count), and the
  # tree unchanged since the plan (a part such as cnf can rewrite it).
  if [[ -n "$tkey" && "$(_pp_tree_key "$tree" "$_PP_TIER" "$parts" "$base")" == "$tkey" ]]; then
    _pp_tree_pass_record "$tkey" "$tree" "$base"
  fi
  do_log "INFO pre-push: all parts PASSED -- safe to push"
  _pp_cb_end 0
}
