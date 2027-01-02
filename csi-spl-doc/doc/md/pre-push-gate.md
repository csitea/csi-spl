# Pre-push gate — fast tier and lint parts

> Generated from qto doc `82ec98e2-5ad7-4561-bfc2-58c0856483f0`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

The reference for what `./run -a do_check_pre_push_lint` (and the lint leg of
the pre-push hook, `./run -a do_check_pre_push`) runs. The rule itself lives in
the repo [CLAUDE.md](../../../CLAUDE.md): run the cheap gate for the tree you
touched, before you push.

<a id="ws-doc-8fe59b6f-cef9-4409-8118-54818c89ff00"></a>
## 1. The hook's FAST tier

The pre-push HOOK runs `do_check_pre_push` in its FAST tier (CLE-77824,
owner 2026-10-01; it had grown to 16 min for iac and >10 min for api, so
pushes race-lost trunk for hours). It runs only the parts the push touches
(`origin/master...HEAD`), re-uses a part's green verdict while the paths that
part reads are unchanged (a rebase over other lanes' commits re-runs
nothing), FAILS on a missing tool instead of WARNing, and writes one
`PART <part> PASS|PASS-cached|WARN-pre-existing trunk=<sha>|WARN-trunk-slow|INCONCLUSIVE|FAIL|SKIP-untouched <secs>`
line per part to `~/.cache/csi-spl/pre-push.log`. A run that passed every
part on a clean tree records it in `pre-push.tree.pass` (key: `HEAD^{tree}`,
parts, tier, merge-base, the gate's own code); the hook then logs
`PART tree PASS-tree` and re-runs nothing on that tree. A pass whose only
WARN parts are WARN-pre-existing or WARN-trunk-slow is recorded the same way
(SPL-7924, SPL-8098: the push worker's gate passed with one, so the hook re-ran
the whole gate inside `git push` until GitHub closed the connection, git 141). That record is
written and honoured only while the tip of `origin/master` is the merge-base:
once master moves on, the red may be fixed there and the gate runs again. An
override or a lint-only run never records one. Moved to CI only, because
each costs minutes and workflow 10 (and the 20 deploy gate) already runs it
on every push and fails on a skip: api `go test -race` (plain `go test`
stays), `build-stripped`, `hub-pg` (but see 1.5: a store, auth or migration
change runs it here too, as part `api-pg`), `hub-gcs`; iac tests whose
header says `# pre-push-tier: slow` (terraform validate, tpl-gen renders).

<a id="ws-doc-4a16087d-2c47-4e27-829f-2ce3d0027f1c"></a>
### 1.1 Scope and verdict cache

- **Scope** is this push's own commits: `origin/master...HEAD` (from the
  merge-base), and only them (SPL-8313, owner HUM-10 2026-12-17: "commits -
  meaning the commits which are targeted to mergge into the master"). A
  staged, unstaged or untracked file selects no part and no lint part
  (before, the working tree counted too); the orc map is handed the same
  list. Commits other lanes landed on trunk never select a part, before or
  after the rebase. Test: `check-pre-push-by-type.tst.sh` case 7.
- **The blog part** (spec 111 4.4) runs when the push touches
  `csi-spl-doc/blog/` or the check itself: `do_spl_blog_check` (csi-spl-orc)
  on the post files this push adds or changes, plus the commit shape of
  `origin/master..HEAD`. With a post file it reads the release-note ban list
  through the per-env SA and fails closed when that list is unreadable or
  empty. On the trunk worktree nothing has changed, so a refused post is never
  waived as WARN-pre-existing.
- **The code parts fire only for their own file types** (SPL-8306, owner
  HUM-10: "all of those gates should fire ONLY for the changes of the
  specific file types they are supposed to check"). The wui parts are
  SPL-8306's other lane; the lint parts already scan only their own types.
  Measured 2026-12-17 in PLAN mode on `f5a035d131`, n=1 per row:

  | part | checks | selected by | over-selection, before | now |
  |---|---|---|---|---|
  | `iac` | iac code, tests, terraform, `.github`, root scanner configs | `_pp_paths iac` | `csi-spl-iac/README.md` alone ran the whole iac suite; a cnf env yaml + an orc `.sh` ran it too | a `.md` no iac file (a doc aside) names selects nothing; a `.md` only iac tests name runs only those tests (`IAC_TEST_ONLY`, plan line `PRE_PUSH_IAC_ONLY`); `csi-spl-cnf/csi-spl/**` selects the `cnf` part and, through `iac-cross`, the fast iac tests that read the cnf (below), in a mixed push as on a cnf-only one; conf-validator code (`csi-spl-cnf/src`) still selects iac. A doc counts as read when a file under `csi-spl-iac`, `csi-spl-cnf` or `.github` names it |
  | `api` | hub Go, migrations, `.version` | `csi-spl-api csi-spl-rdb .version` | `csi-spl-rdb/README.md` ran the api suite | a `.md` no api/rdb file names selects nothing; a `.md` under `testdata/` or `fixtures/` still does (test input) |
  | `orc` | orc shell code and its tests | `csi-spl-orc` + the map's outside paths | `csi-spl-orc/README.md` ran the always-run list + bash-cleancode; a step-030 `.tf` ran them too | a `.md` no orc file names selects nothing; with no orc code changed (outside paths or a named doc) only the mapped tests run, no always-run list, no bash-cleancode |
  | `orc-features` | feature tests | the touched features | none: a `.md` never selected it | a `.md` under `features/<f>/` (an asset, a template, a fixture) selects `<f>`, except `<f>/README.md` and `<f>/doc/**` (SPL-8650) |
  | `cnf` | the tpl-gen render + entry check | `csi-spl-cnf/csi-spl/**` | none | unchanged; when this box cannot render (no tpl-gen clone, a clone off the pin, a venv whose python does not import the packages, e.g. after a python upgrade) the part is a FAIL with the command that repairs it, never WARN-pre-existing: such a fault is red on trunk too (SPL-10022). `do_setup_tpl_gen` moves a venv like that aside to `.venv.broken[.N]` and builds a new one |
  | `blog` | post files | `csi-spl-doc/blog` + its check | none | unchanged |
  | `iac-cross` | iac tests that read other parts | its map, `.` rows on every push, plus the cnf readers | repo-wide by design (`gcloud-account-pinned`, `domain-single-source`, `no-key-material-in-tree`, ~2 s each); a cnf-only push ran none of the iac tests that read the cnf | a `csi-spl-cnf/csi-spl/**` path also selects every fast-tier iac test that reads the cnf (`_ppx_cnf_readers`: a path under it or an env file name, or the real tree handed to an action with an env, `APP_PATH="$APP_ROOT"` + `ENV=dev|prd`, which merges the cnf without naming it; 78 + 10 of 293 on 2026-12-17; the second form missed `gcp-hub-restart` and `spl-secret-version-disable-old`, R7 c-660, W1). Budget row `iac_cross` (470 s, load-scaled to 1550 s). The first cut of SPL-8306 (27a82d35bb) let a mixed push skip them: `SPOOL_HUB_VIEW_TIMEOUT: "0s"` + an orc `.sh` passed the gate while `hub-view-timeout-030` fails it (R7 c-655, W1). Cost: cnf + an orc `.sh` selects 82 files, 69 s at load 25.6 on 16 cores (n=1) |
  | `hygiene`, `stale-tree`, `owner-orders`, `commit-links` | the whole tree / the outgoing commits | every push | repo-wide by design | unchanged |
  | `arch` | the changed files under a rule's `from` | every push | none (new, spec 208 section 1.1, SPL-8347) | only the files of `origin/master...HEAD` are read |
  | `lint-*` | their file types (section 2) | `_ppl_select` | `lint-gitleaks` and `lint-trufflehog` take every touched file: secret scans are repo-wide by design | unchanged |

  "Names" is any of: the repo path, a trailing part down to
  `<parent>/<name>`, or the bare name when no other tracked file carries it.
  A name is enough, so a test that only writes a fixture of that name still
  selects (it fails safe to running). Nothing a part runs for its own file
  types was dropped, and CI workflow 10 still runs every suite. Tests:
  `csi-spl-iac/src/bash/tests/check-pre-push-file-types.tst.sh` (6 checks
  RED on the gate of `f5a035d131`, 3 RED on `df8fe68dcb`: the cnf readers and a doc only a workflow names).
- **Bash checks only for a bash change** (SPL-8313, owner HUM-10
  2026-12-17: "bash lint and checks should be done only when *.sh or yaml
  config files are changed in the cnf submodule"; python checks only for
  `*.py`, terraform checks only for `*.tf`). A shell file is `*.sh`,
  `*.bash` or a no-extension file with a sh/bash shebang
  (`_pp_is_shell`). On the fast tier, measured on `609496b4eb` in PLAN mode
  (n=1 per row):

  | push | before | now |
  |---|---|---|
  | a step `.tf` | the whole iac suite (294 files) + orc's always-run bash guards | iac: the 75 tests whose text names terraform or the file (`_pp_iac_type_readers`); orc: only the mapped `tf-030-import-existing-cloud-run.tst.sh` |
  | a `.github` workflow `.yml` | the whole iac suite | iac: the 66 tests that name `.github` / workflows or the file |
  | an iac `.sh` | the whole iac suite | the iac tests that name it (path, basename, stem, a function it defines) + the whole-tree shell guards `_PP_IAC_SHELL_ALWAYS` (`bash-cleancode`, `action-header-tags`, `param-required`, ...): `_pp_iac_shell_readers` |
  | an orc `.py` (or any non-shell orc file) | orc: the 8 always-run bash guards + the mapped tests + bash-cleancode | orc: only the mapped tests (plan `orc-scope=nosh`, in the cache key) |

  The whole iac suite still runs for the iac `./run` dispatcher, an iac
  lib, the runner or its test lib, a deleted file, an iac shell file no
  test names, and on the full tier. Test:
  `csi-spl-iac/src/bash/tests/check-pre-push-by-type.tst.sh` (6 checks RED
  on the gate of `609496b4eb`).
- **What the wui part reads** outside `csi-spl-wui` is taken from
  `tests/unit/*.mjs` and `src/node/**/*.mjs`. A `<dir>/...` literal counts
  when it names a FILE in the tree, when it names a directory on a line
  that reads it (`join(REPO, '.github/workflows', wf)`), or when it carries
  a template. A template becomes a glob: `csi-spl-cnf/csi-spl/${env}.env.json`
  is `csi-spl-cnf/csi-spl/*.env.json`, not the whole directory. A directory
  named only as fixture data or in a message is not an input. On 2026-10-04
  the `csi-spl-doc/specs` fixture in `docs.test.mjs` made every spec
  `tasks.md` tick select the 3..5 min wui part and miss its cache, and 4
  lanes lost the trunk ref lock to it within an hour. Print the list:
  `bash -c '. csi-spl-iac/src/bash/run/check-pre-push.func.sh; _pp_wui_external .'`.
- **What the wui part runs** follows the file types the push touched
  (SPL-8306, owner 2026-12-17: "the eslint should trigger ONLY for changes
  done in the csi-spl-wui js files"; "YAML FILES changes in the cnf module
  ... MUST NOT be checked by those linnt rules"; "NOR NY BASH files
  changes"). `_pp_wui_scope` in `check-pre-push.func.sh`, printed by
  `PRE_PUSH_PLAN=1` as `wui-scope=`:
  - `full`: a `csi-spl-wui` file eslint or typecheck reads changed (`.js
    .mjs .cjs .ts .mts .cts .vue .html .htm`, `tsconfig*.json`,
    `package.json`, `pnpm-lock.yaml`): the whole unit suite, `eslint-gate`
    included, and typecheck, as before.
  - `nolint`: only other `csi-spl-wui` files changed (a locale `.json`, a
    `.css`, a `.md`): the unit suite without `eslint-gate.test.mjs`, no
    typecheck.
  - `tests <files>`: only outside files a unit test reads changed: only the
    tests that read them, directly or through a build module they import; no
    eslint, no typecheck.
    A `csi-spl-cnf/**.yaml|.yml` or a `.sh`/`.bash` file outside
    `csi-spl-wui` is such an input too: it runs only its reader tests (e.g.
    `all.env.yaml` -> `agent-split-kinds.test.mjs`,
    `render-wui-firebase-json.sh` -> `hosting-cache.test.mjs`), never eslint
    or typecheck; one no test reads selects no wui part. Before, the
    cnf-only push 50396ab263 ran `PART wui PASS 109s` (n=1).
  A narrower run keys its own cache entry, never the full verdict. The full
  tier and CI workflow 10 still run the whole wui suite. Test:
  `check-pre-push-scope.tst.sh` case 22.
- **The wui-e2e part** (spec 133 action 7) runs the browser e2e files a
  WUI change maps to: an edited test itself, a helper's importers, and the
  tests that name a testid (or a page's route) of the changed file or of the
  files that use it, never through the layouts. First each changed source
  file's best test, then the tests that name the changed files' own
  testids (`data-test` too), then the score (SPL-3612). In that order the
  files fill `PRE_PUSH_E2E_BUDGET` CI seconds (240), a file that does not
  fit skipped for the next, under a hard cap of `PRE_PUSH_E2E_MAX` files
  (35); the rest print as `CUT <file> <score> <ci secs> cap|budget`, left to
  CI. The cap is the budget over the wall time of one extra file on a warm
  mock bundle, the worst of n=3 on the first box: 3.3, 3.8 and 6.8 s at load
  11..31 on 16 cores, 240 / 6.8 = 35 (SPL-6271). The old cap, 6, cut
  `box-seat-counts.test.mjs` at 133 of 240 s, red in CI after
  `5332dd943..0674db0a5`; the budget now selects it. Its limit: on
  `f074057b5..d2557fbc4` (SPL-6205) the 3 files red in CI score 37, 9 and 6
  among 386 candidates, files 61, 288 and 330 in score order, past the
  budget at 13 files; they print `CUT ... budget`, and only a scoring or
  budget change would run them. A change to a layout, `app.vue` or
  `main.css` also scores the tests by the shell's `data-*` state attributes
  it names (`data-mobile-level`), at weight 9 (SPL-4139): a shell change
  still cannot run all 31 data-mobile-level tests within the cap; the 4
  tests that went red after 46afd70ba stay CI-only; panel 3.4 is only partly
  fixed. The part also checks the bundle it builds against
  `perf-budgets.json`, as wf 10 does (SPL-4129): a route chunk over its
  ceiling fails, the first download over its ceiling is a warning (SPL-9763). The mock bundle is cached
  by the WUI tree without e2e contents: measured 2026-10-12 on the first
  box, 152 s cold (113 s build), 31 s warm, n=1 each, for 2 files. Print a
  selection:
  `WUI_E2E_RANGE=origin/master..HEAD ./run -a do_check_pre_push_e2e`.
  `PRE_PUSH_E2E=0` turns it off.
- **The same map in CI** (SPL-6385, `ci-volume-2026-11-24.md` section 3
  A2): on a wf 10 push the `wui-e2e-plan` job runs `_ppe_ci_plan`
  (`check-pre-push-e2e.func.sh`) on the wui part's base (classify's
  `wui_base`, the newest run whose every `wui:` job was green) to the pushed
  sha, and the `wui-e2e` shards run only the selected files, named
  `wui: mapped browser e2e ... <i>/<n>`. The selection fills
  `PRE_PUSH_E2E_CI_BUDGET` CI seconds (default 2 full-run shards' worth, no
  count cap); n is the selected seconds over one full-run shard's, rounded
  up. A file the CI budget cuts is printed in the job log and waits for the
  next full run, so "left to CI" above means the full run when the push is
  mapped. The budget cuts files the change DOES map to, not only files no
  mapping picks: in the GitHub control (run 46098598520) one `AgentBadge.vue`
  change mapped 235 files, 97 ran and 138 were cut. A cut file stays unrun
  for up to about 3 h (the scheduled run, cron `43 */3`) plus that run's own
  time, or longer when the scheduled run is red. The scheduled run reuses an
  earlier green gate on its head (`ci-doc-only.sh --reuse`, A1b) only when
  that gate had the full `wui: browser e2e` jobs; a mapped run never counts,
  so the scheduled run then runs the full suite. A green mapped run still
  counts as the next push's base (`_ppe_ci_base`): the files it cut are left
  to the scheduled full run, not carried into the next push's range, which
  keeps each mapped range to its own change.
  A `workflow_dispatch` with `express_base` maps
  `express_base..sha` the same way (the GitHub control on a throwaway
  branch: plant one component change on top of the branch head and pass the
  head as `express_base`). The full suite on 8 shards runs on the scheduled
  run, a dispatch without `express_base`,
  a pull request and wf 13, and on a push that touches a layout, `app.vue`,
  `error.vue`, `main.css`, `tests/e2e/lib`, `ci-skip.txt`, `src/node`
  (the runner and `e2e-shard-weights.txt`), `src/public`, a `.d.ts`,
  `nuxt.config.ts`, `package.json` or the lockfile, the blog, the e2e
  scripts of `csi-spl-orc`, wf 10 itself or this file; also when nothing in
  the push maps and some path is a WUI input (a locale alone, a unit test,
  a doc marked public, cnf `all.env.yaml`), the map selects nothing, or the
  plan errs or times out (`_ppe_ci_kind`). A locale
  catalogue, the i18n baselines and language-review reports ride with the
  component that changed beside them.
  **No e2e file** (SPL-9084): a push whose every path is outside every WUI
  input plans `files=-`, and its one `wui: no browser e2e needed` job skips
  every step but one and ends green (a skipped job would stop classify's
  `wui_base` from moving). Outside every WUI input means `_ppe_ci_kind out`:
  `.github/` other than wf 10, `csi-spl-api`, `-rdb`, `-iac`, `-orc`,
  `-utl`, `-cnf`, or a `*.md` outside `csi-spl-wui/` marked public neither
  at the base nor at the head (`_ppe_ci_md`; `sync-public-docs.mjs`
  publishes only a marked doc); and no WUI build module reads it
  (`_ppe_ci_reads`: the outside paths `_pp_wui_external_map` names for
  `csi-spl-wui/src/**`, today cnf `all.env.yaml`, the blog posts,
  `csi-spl-doc/doc/help` and `spl-spec-progress.func.sh`; unknown reads are
  the full suite). A path under `csi-spl-doc/specs/NNN-*/` (the roadmap
  `sync-roadmap.mjs` renders) maps to the e2e files that name the roadmap
  (`_ppe_ci_roadmap`). Replayed on the 4 full-suite push gates of 60 master
  push runs (2026-12-22) whose plan said "no changed file maps": each
  now plans 1 shard (5 roadmap files, 84 of 9332 CI s) instead of 8. Replayed on the 179 push gates of
  2026-11-21..27 that ran e2e, 18 map (1..2 shards each, 26 shard jobs
  instead of 144); 161 run the full suite, 52 of them touching no WUI file
  (a shared lib or the cnf, which the classifier sends to every part) and
  30 the shard weights. Gate: `csi-spl-iac/src/bash/tests/ci-wui-e2e-plan.tst.sh`.
- **The orc part**, fast tier, runs the orc `*.tst.sh` that name a touched
  file or a function it defines, plus the always-run list
  (`run-all-tests.sh --changed`; the map is
  `csi-spl-orc/src/bash/tests/changed-tests.sh`, the list its
  `ORC_TEST_ALWAYS`). The default always-run list is
  `require-cloud-env`, `run-eager-files` and the cheap whole-tree guards,
  which scan every orc shell file and name none, so no touched or new file
  selects them: `box-name-from-cnf`, `func-name-unique`,
  `no-legacy-id-default`, `enc-dirs-untouched`, `no-literal-paths`,
  `lease-conf-write` and `awk-no-intervals` (no `{n}` regex interval in an
  awk program, SPL-8323: [spec 142](../../specs/142-binaries-management/spec.md)
  section 5.7) (each under 2 s, n=3 at load ~60; SPL-7369: a new
  orc file broke `box-name-from-cnf` and wf 10 was red 6 h 40 min on
  2026-12-05, 9 runs). The slower guards stay in CI:
  `run-loader-convention` (17 s), `desk-agent-ids` (28 s),
  `qto-private-index` (12 s), `check-qto-doc-drift` (13 s) and
  `check-fleet-rules-drift` (112 s; the hygiene part runs the drift
  check). It is selected by `csi-spl-orc` and by the iac
  paths an orc test reads by a name no key carries: the map's outside rows
  (`ext`, printed by `changed-tests.sh --ext-paths`), today
  `csi-spl-iac/src/terraform/030-cloud-run-hub` (`tf-030-import-existing-cloud-run.tst.sh`,
  `check-hub-image-regress.tst.sh`) and
  `csi-spl-iac/src/terraform/040-cloud-sql-postgres` (`tf-import-existing.tst.sh`).
  Such a push runs the iac part too; another terraform step selects iac
  alone. Before it (SPL-6198), a push changing only a step-030 file ran no
  orc test and turned wf 10 red twice (ad950c0e8, 4baf28e8f).
  A doc name that several tracked `.md` files share
  (`spec.md`, `README.md`, `tasks.md`) keys by its path, never its basename:
  its repo path and each trailing part down to `<parent dir>/<name>`, so a
  test that writes a fixture `spec.md` is not selected by every spec edit
  (p16-01: 5,343 -> 4,026 selections over a week of orc commits). When the
  map answers `full` (a touched orc file that no test names), the whole suite is left to CI workflow 10 or
  `PRE_PUSH_TIER=full`, and the fast tier still runs the always-run list and
  prints it (`the fast tier still runs the always-run list: ...`); an empty
  list prints that no orc test runs (SPL-5607). Before it, a `full` plan ran
  no orc test: 33 of 150 orc commits (22%), and whole-tree guards such as
  `run-eager-files.tst.sh` reached trunk red
  ([ci-failures-50](ci-failures-50-2026-11-15.md) T2).
  **A shared lib keys by its changed functions** (SPL-7959, owner HUM-10
  t1 2d80425b: "we should not be running tests which are CLEARLY not
  related to the hot area"). The fast tier passes `ORC_TEST_FN_SCOPE=1`:
  a changed shell file whose change sits inside its functions selects only
  the tests that name a changed function or a caller of one in the same
  file, not every test that sources it; the run line says so
  (`changed-only: run <test> (calls <fn>, changed in <file>)`). It keeps
  the whole selection when the file is new or deleted, a line outside any
  function changed (comments and blank lines aside), only comments
  changed, a changed function's name is too short to key, or the scoped
  keys select no test. CI and the full tier are unchanged. Measured on the
  three libs of the slowest named runs of 2026-12-13/14 (tests, CI weight
  seconds of `orc-shard-weights.txt`): `spl-dispatch-lease.func.sh` 57 /
  2503 s -> 24 / 1003 s, `spool-env.inc.sh` 40 / 1480 s -> 5 / 322 s,
  `spl-spawn-place.func.sh` 25 / 830 s -> 10 / 432 s. A test that reaches
  the function only through a caller in another file is no longer
  selected by the lib's name; CI still runs it.
- **The orc map in CI** (SPL-6385, `ci-volume-2026-11-24.md` section 3
  A3): on a wf 10 push, classify runs
  `csi-spl-orc/src/bash/scripts/ci-orc-test-plan.sh` on the orc part's base
  (`--base`: the newest run whose every `orc:` job was green, the rule
  `ci-doc-only.sh --select` applies) to the pushed sha, and the `orc-suite`
  shards run only the planned files (`ORC_TEST_ONLY` of `run-all-tests.sh`,
  packed by `ORC_TEST_SHARD=<k>/<n>`), named
  `orc: hermetic (mapped) action tests ... <k>/<n>`. The plan is this
  part's map, `changed-tests.sh`, on the pushed range, plus two steps: the
  tests of the orc files that name a changed orc file (its dependents, one
  level, at most 30), and, for a file outside `csi-spl-orc` that no orc test
  names, the tests that name one of its parent dirs; and every mapped plan
  runs the tree guards, tests that scan the whole tree, which no file key
  reaches: the cheap ones are this part's default always-run list, read
  from `changed-tests.sh --always` (one list for the pre-push and CI,
  SPL-7404: CI's own copy had missed `box-name-from-cnf`,
  `enc-dirs-untouched`, `no-legacy-id-default` and `lease-conf-write`),
  and the slow ones the pre-push leaves to CI are `ORC_PLAN_TREE_GUARDS`
  (`qto-private-index`, `check-fleet-rules-drift`, `check-qto-doc-drift`).
  A guard missing from both runs on the full run only. n is the planned
  seconds (`orc-shard-weights.txt`) over one full-run shard's, rounded up,
  1..3. The full suite on 5 shards (4 until SPL-9413) runs on the
  scheduled run, a dispatch without a 40-hex `express_base`, a pull request and wf 13, and on a push
  whose range the classifier gates in full (`.github`, a dispatcher or
  `csi-spl-*/lib`, the cnf, `.version`, the runners and the test lib), or
  that touches any `lib/` dir under `csi-spl-orc` (a feature's too), a
  non-test file in `src/bash/tests` (a helper, the weights), a `*.tfvars`,
  Dockerfile, compose file or `csi-spl-orc/src/docker` file (the C4 shape:
  a pin another file's test reads), or the plan itself; also when a changed
  orc file is named by no test, there are more than 30 dependents, the
  selection needs more than 3 shards, or the plan errs, times out (120 s) or
  prints a line of any other shape. A test that reaches a changed file by a name no
  rule keys runs on the next full run, up to about 3 h later (cron
  `43 */3`). The scheduled run never reuses a mapped run as its head's full
  gate (`ci-doc-only.sh --reuse` needs the `orc: hermetic action tests`
  jobs); a green mapped run still counts as the next push's base, as in
  A2. A dispatch with `express_base` maps the same way (the GitHub control
  on a throwaway branch). Print a plan:
  `bash csi-spl-orc/src/bash/scripts/ci-orc-test-plan.sh <base> <sha>`;
  the map per file: `... ci-orc-test-plan.sh --map [<path>...]`.
  Replayed on the 324 push gates of 2026-11-21..27 that ran the orc
  hermetic suite (wf 10 on master, the job list classify would have read at
  each start): 211 map (198 on 1 shard, 10 on 2, 3 on 3), 113 run the full
  suite (75 the classifier's full gate, 15 a lib, 14 an orc file no test
  names, 6 over 30 dependents, 2 a test helper, 1 no base): 679 shard jobs
  instead of 1,296, an estimated ~10,800 of 19,440 billed minutes (a 1-min
  set-up per shard plus the planned weight at the full run's rate; not
  measured on GitHub). Of the 21 red orc runs with a failing test file, the
  plan runs the full suite or the file in 17; the 4 others are
  `dispatch-rotate.tst.sh` case 32 in 2 gates (a load flake, red in 4
  unrelated ranges until 7be64a8f2 fixed the test) and
  `qto-private-index.tst.sh` in 2 (a doc line, `bug-round-52-plan.md`): the
  reason the tree guards exist.
  Gate: `csi-spl-orc/src/bash/tests/ci-orc-test-plan.tst.sh`.
- **The CI parts by file type, a switch OFF by default** (SPL-8313, owner
  HUM-10 2026-12-17: bash checks only for `*.sh` or the cnf yaml, python only
  for `*.py`, terraform only for `*.tf`). With the repo variable
  `SPOOL_CI_PARTS_BY_TYPE=1`, a wf 10 PUSH run classifies with
  `CI_PARTS_BY_TYPE=1` (`ci-doc-only.sh` `typed_part_of`, before the dir
  rules): a `csi-spl-cnf/csi-spl/**` data file (`.yaml .yml .json .tfvars`)
  selects `cnf hub iac orc` (wui only when the file is on the wui list)
  instead of every part; a `csi-spl-orc` `.py` selects `orc iac`; a
  `csi-spl-iac/src/terraform` `.tf .tfvars .tftpl` selects `iac orc`; a
  workflow other than wf 10 selects `iac`. wf 10 itself, `.github/actions`
  and every other path keep today's rule. Unset (the default), every event
  but a push, and the scheduled full run are unchanged: it lowers per-commit
  coverage, so the owner switches it on. Effect on the step-2 rows: a cnf
  yaml from `all` to `cnf hub iac orc` (no `wui` unit and browser e2e jobs; the
  e2e shards were 45 % of the gate job minutes of the last 50 runs); a step `.tf` and an orc
  `.py` lose `cnf` (and the `.py` `hub`). Gate:
  `csi-spl-iac/src/bash/tests/ci-doc-only.tst.sh`.
- **The orc-features part** (spec 133 F1) runs wf 10's orc feature tests
  (`features/run-ci-tests.sh`) for the features a csi-spl-orc change maps
  to: a file under `features/<f>/` selects `<f>`, a file directly under
  `features/` selects all of them, and any other orc file selects the
  features whose `tests/test-*.sh` name its basename or stem as a whole
  word. A `.md` under `features/<f>/` is that feature's test input and
  selects `<f>` too; only `<f>/README.md` and `<f>/doc/**` select nothing,
  as does any other orc `.md` (SPL-8650: before, every `.md` selected
  nothing, so `0dabc0563` changed
  `spool-install/assets/claude/claude-md/20-spawn-an-agent.md` without
  `spool-install/tests/claude-md-today.fixture.md`, the part ran only
  spawn-agents, and master went red (reported 4.5 h) until `3441931fb`; the
  same red as [bug round 46](bug-round-46-plan.md)). Before it, a change there made the orc map fall back to `full`,
  which the fast tier leaves to CI. The orc map
  (`csi-spl-orc/src/bash/tests/changed-tests.sh`) therefore ignores a
  feature test file no orc test names (`features/<f>/tests/...`) instead
  of answering `full`, so the orc part still runs what the rest of the
  change selects, and `run-eager-files.tst.sh` (3 s, it names no file) is
  on its always-run list with `require-cloud-env.tst.sh` (SPL-5606: the
  feature test of 035dc1501 forced `full`, so `lane-restart.tst.sh`, which
  went red on trunk, ran only in CI). spawn-agents (80 files) took 85 s on
  the first box at load 15.7, n=1; the budget is the table rows
  `orc_features_fast` and `orc_features_full` (section 1.4), raised by
  `PRE_PUSH_FEATURES_TIMEOUT`. Print a selection:
  `FEATURES_RANGE=origin/master..HEAD ./run -a do_check_pre_push_features`.
  `PRE_PUSH_FEATURES=0` turns it off. In CI the same runner runs as two
  parts (SPL-9493), wf 10 jobs `orc: feature tests (...) 1/2` and `2/2`
  with `FEATURE_TEST_SHARD=<k>/2`: the files are packed longest first by
  the wall seconds of `features/ci-weights.txt` (a file it does not name
  weighs its `*` line), the perf budgets run in part 1 only, and
  `ci-orc-features-parts.tst.sh` proves every file runs in exactly one part.
  As one job it took p90 701 s of its 900 s (n=181, 2026-12-22..25). The
  local part sets no `FEATURE_TEST_SHARD` and runs every selected file; the
  weights only make its pool start the heaviest first. A feature test the selection cannot
  read fails closed: the plan names `ERROR orc-features` and the part runs
  every feature, so the unreadable test goes red instead of being skipped
  (SPL-5669); a path no test names still selects nothing.
- **One orc-features run per box** (SPL-8572: on one box 6 gate STOPs at
  load5 >= 20 in one day, each with both gate slots on orc-features): the
  part first takes its gate slot, then waits for the box lock
  `orc-features.lock` in the gate-slot dir (holding that slot while it
  waits; `waiting for orc-features held by pid N` once a minute), up to
  `PRE_PUSH_FEATURES_LOCK_WAIT_MAX` (default `SPL_GATE_SLOT_WAIT_MAX`),
  then gives the slot back and FAILs as SLOT-BUSY. Slot first (SPL-8972):
  the lock holder always runs, so a land turn takes its reserve slot and
  leads the lock's line, never stuck behind a plain run that held the lock
  while it waited hours for a plain slot (n=1, two land turns idle behind
  it while the reserve slot stood free); a lock whose holder
  is gone is taken over, the holder is never killed; `PRE_PUSH_FEATURES_LOCK=0`
  turns it off. The waiters keep the gate slots' line (SPL-8635: a land
  turn waited 4404 s while four later gates took the lock first): a ticket
  in `orc-features.q` in the same dir, first come first served, a land turn
  ahead of every plain gate, only the head of the line tries the lock, and
  the wait line names the place (`place 1 of 3 in line`); a land turn's wait
  max counts from its last step up the line (SPL-8110), in microseconds, so
  a cap of N s never refuses before N s have passed (SPL-8743: on whole
  seconds a 4 s cap refused after 3.2 s). Its tests run under
  `nice -n 19` and `ionice -c3` (nice alone, said in one line, where there
  is no ionice). Test `check-pre-push-features-lock.tst.sh`.
- **A suite started by hand runs niced, one file at a time** (SPL-8968:
  2026-12-22, n=2 in one hour, a hand api suite took one box to load5 20
  and a STOP, a hand orc run at nice 0 held 23 of another box's 32 cores).
  The api, iac and orc `run-all-tests.sh` started by hand re-run themselves,
  same pid, under `nice -n 19 ionice -c3` and say so in one line; then the
  iac and orc pools run one file at a time and the api suite sets
  `SPL_API_TEST_JOBS=1` (go `-p=1`, `HUB_PG_GROUP_JOBS=1`), unless the
  caller set `IAC_TEST_JOBS`, `ORC_TEST_JOBS` or `SPL_API_TEST_JOBS`. The
  gate's own runs are not re-run (its api parts have the limits of 1.5):
  `do_check_pre_push` exports
  `SPL_SUITE_CALLER=gate`, a gate slot exports `SPL_GATE_SLOT_HELD`, and CI
  sets `GITHUB_ACTIONS`. Run single tests by hand; the gate runs the
  suites. Code `csi-spl-iac/lib/bash/funcs/suite-hand-run.func.sh`, test
  `suite-hand-run.tst.sh`.
- **The test env**: the orc and orc-features parts run their tests without
  the caller's lane-only env, `SPOOL_*`, `REVIEW_READY_*`, `PRE_PUSH_*`,
  `PUSH_*`, `SPL_PUSH_MASTER_*`, `SPL_GATE_SLOT_PRIO` and `_AGENT`, as CI has none;
  `SPL_GATE_SLOT_HELD` stays (`_pp_test_env_drop`, SPL-8504, test
  `check-pre-push-test-env.tst.sh`).
- **A test never ends the gate around it** (SPL-8649): a seat close
  (`seat_top_of`, `spawn-agents/lib/seat-tree.inc.sh`) climbs from a CLI to
  its launcher, but never into the closer's own ancestors. Before, a
  windowless-close test whose fixture id was the running lane's own id
  climbed through the test and the gate to the lane's real
  `spawn-claude.sh <id>`, and ended its siblings: the gate's tee (the gate
  then died of SIGPIPE, rc 141, no `self-check:` line) and the feature
  runner's other jobs (no `.rc` file, read as rc 99). n=5 on one box.
  Test `spawn-agents/tests/test-seat-top-caller-chain.sh`.
- **The iac-cross part** runs the csi-spl-iac tests that read files of
  other parts, when a push touches those files but not the iac part's own
  paths (the whole iac suite runs them then). Each test has a row in
  `_PPX_MAP` (`csi-spl-iac/src/bash/run/check-pre-push-cross.func.sh`)
  naming what it reads; an orc file selects `comment-refs-exist`, the
  `gcp-*` scans and the satellite tests, a doc/help file selects
  `help-connect-agent`, and so on. Three rows read the whole tree
  (`domain-single-source`, `no-key-material-in-tree`,
  `gcloud-account-pinned`): they run on every such push, about 2 s.
  Before it, 16b39bb9f and 947ec0844 each changed only an orc file and
  its test, passed the gate, and turned wf 10's iac job red on
  `comment-refs-exist`. The key is the selected tests, their runner and
  the paths their rows name. A new iac test that reads another part's
  tree without a row fails `check-pre-push-scope.tst.sh` (case 18). Print
  a selection: `CROSS_RANGE=origin/master...HEAD ./run -a do_check_pre_push_cross`.
  The cnf, the WUI copy or the hub copy of the per-kind vendor split
  selects `agent-split-one-source` (under 1 s): both compiled copies must
  equal cnf `env.box.agent_split_by_kind` (SPL-4876, after e696477ab).
  `PRE_PUSH_CROSS=0` turns it off.
- **The cache key is content**: the git trees and blobs of what the part
  reads, plus the tier and the gate version. No commit sha and no base sha,
  so a re-push after a rebase that brought in only files the part does not
  read takes seconds. wui also keys on `node -v` and `pnpm -v`. lint-migration
  keys on the whole migration dir at HEAD and on the base, because its
  prefix rule reads both. Keyed on the touched files alone, a rebase over
  another lane's same-numbered migration re-used the old green.

- **Commit messages are swept too** (SPL-5613). csi-spl is public, and a
  push of any branch publishes its commit messages. `do_check_dist_hygiene`
  reads tracked files only, so on 2026-11-14 a wip push published a hidden
  workspace slug in a commit body with every gate green.
  `do_check_commit_msg_hygiene` (csi-spl-iac) writes each message as
  `<sha>.msg` and runs the same Sweep step of `10_ci-quality.yml` over them:
  one pattern list, no cnf allowances. A hit names `<sha>.msg:<line>` and the
  pattern label, never the matched text. Two places run it:
  - the `hygiene` part, over `PRE_PUSH_BASE..HEAD`. The tree-pass record keys
    on those messages, so a reword re-runs the gate.
  - the hook itself, uncached, over exactly what each pushed ref adds:
    `<remote sha>..<local sha>` less the commits already on
    `refs/remotes/<remote>/master` (b21-02: a lane that rebased its wip
    branch onto newer master commits does not re-sweep those landed
    messages, which it cannot reword; a push to master, or a repo with no
    such ref, sweeps the whole range), and for a new ref the commits not on
    `<remote>/master`. It runs before the poisoned-config guard, the wip
    skip and the override, so neither `SPL_PREPUSH_OVERRIDE=1` nor a
    wip-only push skips it. The tree that runs it is the first of the hook's
    cwd, `show-toplevel` and the repo's main checkout that has the
    action, so a `core.worktree` in the common config, even
    one pointing at another directory, does not skip it either. A tree with
    none of them (not the spool repo) is not swept.
  A refused watchdog wip push (`do_spl_lane_wip_push`) keeps the work local.
  It sends ONE blocker to the lane and the orchestrator, naming the sha:line
  and the pattern, on task `wip-hygiene-<id>`. The same hits are not sent
  again. To fix it, reword the commit (`git commit --amend` or
  `git rebase -i`). No CI job reads commit messages, and by the time CI runs,
  the push is already public.

<a id="ws-doc-72c4e586-63ed-4500-b316-5d48f5713b75"></a>
### 1.2 The override

It is used only on the owner's go for that one push, never an agent's
([fleet rules index](fleet-rules-index.md) section 2, "never force-push
master"): a refused push is fetch, rebase onto `origin/master`, re-test and
push again, and the hook's refusal says so.

`SPL_PREPUSH_OVERRIDE=1 git push` skips the slow parts but still runs
`hygiene` and `lint-migration` (`PRE_PUSH_ONLY=override`, seconds,
`PRE_PUSH_LINT=0` cannot drop them) and refuses the push when one fails.
On 2026-10-04 an override that skipped everything landed a duplicate
migration 0119. Only a poisoned shared git config (`core.worktree` in the
common config), which makes the gate read the wrong tree, skips them too
(audited) so whoever fixes it can push the fix. The commit-message sweep
(section 1.1) runs before that guard: it reads each message by sha and does
not take its tree from `show-toplevel` alone, so a poisoned config that points
`core.worktree` at the pushing repo or at another directory does not skip it.

<a id="ws-doc-0c7adbf7-0d0b-408b-be5a-fd5b40ff37da"></a>
### 1.3 Pre-existing on trunk: same failures, not the same exit code

A part that fails is re-run on `origin/master`, and it WARNs
(`WARN-pre-existing`, push allowed) only when **every** failing item on your
tree also fails on trunk. The gate compares failure signatures, not exit
codes: each part's output becomes a set of normalised items (`--- FAIL:`
test names, `go-pkg`, `gofmt` files, `file: message` diagnostics from vet,
tsc, shellcheck and hygiene with line:col dropped, bash `FAIL:` /
`FAILED: <file>` lines, TAP / node / playwright titles, the lint parts'
`SYNTAX` / `LOCKFILE` / `GO MOD` lines), with the tree root, `/tmp` paths,
hex ids, clock stamps and durations stripped: an ISO stamp,
`20261214T0212Z` and `HH:MM:SS` read `<time>`, `in|after|took 4s` and
`4s ago|old` read `<dur>` (SPL-7912; a bare `30s` may be a limit and stays).
Lines that become one such text are counted, `<text> (x2)`, so a case trunk
lacks is not merged away. An item trunk does not have FAILs the push
and is logged `NEW on your tree: <items>`, beside `pre-existing: <items>`.
A part whose output names no item FAILs too (fail closed). On 2026-10-05
c-304's new gofmt and `TestCleanCodeGate` failures passed as
"pre-existing" behind an unrelated trunk red, because both trees merely
exited non-zero. A suite that stops at its first failing step (the api
suite is `set -e`) can still hide a later new failure behind that step.
The wui-e2e re-run on trunk runs only the push's e2e files that trunk has:
one INFO line names the ones the push adds, which have no baseline and stay
NEW if they fail (SPL-5345; the runner used to die "file(s) not found" on
them, and every e2e red read NEW).
A `perf-*.sh` budget is report-only in the local gate too, as in CI
(`run-ci-tests.sh`): its section of the orc-features output, from
`=== perf, reported, not gating:` to its `PASS` / `OVER BUDGET` line (CI
prefixes that line with `::warning::`), yields no item (SPL-5330). A run
killed by the part's timeout prints no closing line; the runner's
`UNFINISHED` and the part's `FAILED:` lines then end the section and count.
A failing item inside a feature file's section (`=== <feature>/<file>.sh`)
also yields that file's `suite <feature>/<file>.sh` item (SPL-8482), so one
file reads the same at one granularity on both trees: a `FAILED:` line for
it on one tree is no NEW item when the other failed an assertion of that
file without one. Before it, c-999's land (n=1) read `NEW on your tree:
suite spawn-agents/test-spawn-window-dead-tmux.sh` while trunk failed the
same assertion, and c-054's (n=4 runs over 2 tries) let that row through on
its 1st try and refused it as NEW on its 2nd. A new assertion in that file
still reads NEW (`check-pre-push-baseline.tst.sh`, case 14).
The orc and iac re-runs on trunk run only the test files that failed on your
tree (their `suite <file>` / `timeout <file>` items, `_pp_sig_suites`), under
the same gate slot. An item that is no plain `*.tst.sh` name (the runner's
live-spool-root line reads `suite a`) makes trunk run the whole part again.
A bare number is skipped instead (SPL-7957): it is a test's own count line,
e.g. `git-prune-round-branches.tst.sh` prints `FAILED: 2` before the
runner's `FAILED: <file>`. Before it, that one line made trunk re-run the
whole full-tier orc suite (807 files, ~3500 s on 4 jobs): on one box on
2026-12-14, 4 of 5 failing full orc runs held their slot 7030..7338 s, the
5th, without that line, 4016 s (n=5; test
`check-pre-push-recheck-narrow.tst.sh`, cases 6e and 11). Since SPL-10075
such a count line (`FAILED: 0` of a test that passed) is no failing item at
all, so it never reads `NEW on your tree: suite 0`.
See `_pp_sig` in `csi-spl-iac/src/bash/run/check-pre-push.func.sh`.

<a id="ws-doc-caf371ff-0217-4092-b7c8-5f2bdc81e685"></a>
### 1.4 The part budgets: one cnf table

Every part runs under a budget in seconds, and every budget is a row of ONE
cnf table, `env.prepush.part_budget_s` in
`csi-spl-cnf/csi-spl/all.env.yaml` (SPL-5574; tpl-gen renders it into
`<env>.env.json`). No budget is a literal in code: `_pp_budget` in
`csi-spl-iac/src/bash/run/check-pre-push.func.sh` reads the table once per
gate run, and `csi-spl-iac/src/bash/tests/check-pre-push-budget-table.tst.sh`
fails a part that carries its own number. A part's row is `<part>_<tier>`,
else `<part>`, else `default` (`<part>` is the part function's name after
`_pp_part_`, e.g. `wui_e2e`, `lint_gosec`). A row with a `<row>_cap` is
load-scaled: the row times the box load per cpu (`load1 / nproc`, read once
per run) when that is over 1, never above the cap
(`PRE_PUSH_<ROW>_CAP`, e.g. `PRE_PUSH_API_FULL_CAP`, wins over it).

Each row is the measured p95 times 1.5, rounded up to 10 s, of the part's
last 50 runs that PASSed on that tier:

`cd csi-spl-iac && ./run -a do_report_pre_push_part_times`

It reads the gate's PART lines (`PRE_PUSH_TIMES_LOGS`, a space-separated
list of logs, one per box user; default the caller's
`~/.cache/csi-spl/pre-push.log`; `PRE_PUSH_TIMES_N`, default 50) and prints
per part and tier n, p50, p95, max, how many runs in that window TIMED OUT,
and the budget. A TIMED OUT run's real time is not in the log, so p95 is a
floor where that count is not 0. The table's comment holds the measurement
the rows came from; re-measure and update the rows there, never in code.
`default` (300 s) is kept above p95 times 1.5 of every part that reads it.

One rule sets every part's budget, on both tiers (`_pp_part_var` and
`_pp_budget`, SPL-5238): the part's own variable, when set, wins; else
`PRE_PUSH_PART_TIMEOUT`; else the part's row in the table. The own variables are
`PRE_PUSH_API_FULL_TIMEOUT`, `PRE_PUSH_IAC_FULL_TIMEOUT` and
`PRE_PUSH_ORC_FULL_TIMEOUT` (full tier only), `PRE_PUSH_WUI_TIMEOUT`,
`PRE_PUSH_E2E_TIMEOUT` (wui-e2e) and `PRE_PUSH_FEATURES_TIMEOUT`
(orc-features); every other part has none. Before SPL-5238 the wui and
wui-e2e parts ignored `PRE_PUSH_PART_TIMEOUT`: a push with 1500 still TIMED
OUT at 420 s and 600 s (c-463, n=1); the wui-e2e part's own `timeout` now
reads `_pp_budget` too (`check-pre-push-e2e.func.sh`). The rule cuts both
ways: a variable you set can also lower a budget, so
`PRE_PUSH_PART_TIMEOUT=100` gives wui 100 s instead of its row.
A part that runs out logs
`TIMED OUT after <n>s (<why>)`: the why names the variable that set the
budget, or, for a default budget, the default and the variable that raises
it (for a load-scaled one also the base, the load it read and the cap).
A part that TIMED OUT (rc 124 or 137) on your tree is never compared by
signature (SPL-5588): its output stops wherever the budget ran out, so it is
FAILed as "not proven your break; re-run it, or raise its timeout budget".
Its verdict reads `trunk=not-checked timed-out-not-compared`, with no `new=`
count: the part is not re-run on trunk and no base tree is built (p13-01,
SPL-5779). The verdict never depended on trunk, so that re-check was time
with no effect: 1,011 s and 2,708 s after the timeout (n=2, 2026-11-16). To
know whether trunk is red too, run the part on trunk by hand.
A go test that hits its own `-timeout` gets the same verdict (SPL-7270): Go
panics `panic: test timed out after <d>` and exits 1, not 124, so before it
a loaded box's timeout read as "a NEW failure your commits introduce"
(store group a at 1201 and 1202 s of 20m, n=2, 2026-12-04). The gate reads
that panic as TIMED OUT when no test FAILed by assertion (`--- FAIL:`); a
real red beside it is still compared with trunk. The red hub-pg group says
`FAIL - store group a after <n> s: go test TIMED OUT (-timeout 20m; raise it with SPOOL_TEST_GO_TIMEOUT)`,
and the note names each such group, its seconds and `SPOOL_TEST_GO_TIMEOUT`
(`_pp_go_timeout`; test `check-pre-push-go-timeout.tst.sh`).
A test FILE the iac runner kills on its own cap (`TIMED OUT (>Cs), killed:
<file>`) is no part timeout: the part exits 1 and the file is re-run alone
on trunk. When the tree's only failures are such files and trunk's re-run
passes them but takes more than 90% of the same cap (`--- <file> took Ns`),
the verdict is `WARN-trunk-slow` with both timings, e.g. `utl-suite.tst.sh
tree>300s trunk=276s/300s`, and the push goes on (SPL-7637, `_pp_trunk_slow`;
test `check-pre-push-trunk-slow.tst.sh`). Before it, that read "a NEW failure
your commits introduce": c-230's gate killed `utl-suite.tst.sh` at 300 s at
load1 27..52 on 16 cores while trunk re-ran it in 276 s. When trunk's
re-run passes them at 90% or less of the cap (or prints no time), the
verdict is `INCONCLUSIVE` (SPL-8278, `_pp_inconclusive`; test
`check-pre-push-timeout-inconclusive.tst.sh`): a timeout is not compared
like a failure, so it is never "a NEW failure your commits introduce". The
part FAILs as `TIMED OUT, INCONCLUSIVE: not proven your break` and the push
is refused, as for a part timeout; the log and the `PART` line name both
times per file and the box load, e.g. `check-pre-push-e2e.tst.sh tree>120s
trunk=113s/120s; utl-suite.tst.sh tree>300s trunk=243s/300s load1=38.5
nproc=16`, and say re-run the gate. Before it, c-660's push under a load
cordon read NEW with exactly those two files and no assertion failing.
A lane does not re-run it for ever: the 3rd `INCONCLUSIVE` with the same part
and killed files, no passed gate between, trips the lane circuit breaker
(spec 208 part 6, `spl-circuit-breaker.func.sh`): rc 42 and one summary to the
dispatch holder, which says it is a timeout and not a proven break, with the
cap, trunk's time and the load of the 3 runs. The first two keep rc 1. This
count and the one of real failures (2 in a row) do not touch each other; a
gate that passes whole clears both. No other timeout is counted.
Only an assertion failure on your tree that passes on trunk is NEW: any
other failure beside the killed file is still FAIL (NEW). `utl-suite.tst.sh` itself runs the csi-spl-utl test files
`UTL_TEST_JOBS` at a time (default 4; a file whose first 40 lines carry
`# serial` runs alone, after the pool), and each `PASS:` / `FAIL:` line
carries the file's seconds.
Before SPL-5588, only a green trunk got the timed-out verdict; on a red trunk the cut-off
run went to the signature compare, and one HEAD (5b647ab99, box sat,
2026-11-14) read `WARN-pre-existing` once and `new=1` 20 min later (n=2).
A test's planted control prints no `FAIL` line either: a killed unit run has
no runner summary, so every printed `FAIL` counts
(`auth-i18n-keys.test.mjs` now runs its control silently).
A lint part has no own variable and runs under that same timeout (SPL-5529): the budget is `PRE_PUSH_PART_TIMEOUT` when set, otherwise its table row (`lint_<scanner>_<tier>`, else `default`), a hang returns 124 or 137 so the gate logs `TIMED OUT` and the part's process group, including a scanner child, is killed, and because `PRE_PUSH_PART_TIMEOUT` also binds every other part with no more specific variable (full-tier orc, api and iac) it must not be set to cap a full-tier orc run (raise that with `PRE_PUSH_ORC_FULL_TIMEOUT`); the full-tier `lint-gosec` has its own row (`lint_gosec_full`).

A process a part leaves behind (a test's `setsid` child, a test daemon that
escaped its cleanup) can no longer hold the hook past the part's budget
(SPL-3907). Such an orphan kept the part's output pipe open, so the hook
waited forever: 2h10m and 65 min lost on 2026-10-27 (n=2). Once the part
returns, its output gets `PRE_PUSH_ORPHAN_GRACE` seconds (default 5) to
drain; every process still holding the pipe is then sent TERM, KILL after
the same grace, and the log names each one: `WARN pre-push: orphan pid <pid>
(<command>) still held the part's output pipe ...`. That line points at the
test that leaks a process; fix the test, the hook only cleans up after it.
The orc runner hands a test no fd beyond its own stdout and stderr.

A run stopped by a signal (INT, TERM or HUP: a closed or rotated pane, which
sudo relays to `./run`) ends with a verdict too (SPL-6213). Before, two
`PRE_PUSH_TIER=full` runs (n=2, 2026-11-21) stopped right after the orc
suite's `--- sum over ... files` line with no PART line and no summary: bash
runs the trap only once the running part returns, and the trap exited without
a word. Now `pre-push.log` gets `PART <part> INTERRUPTED <secs> signal=<SIG>`
for the part it stopped in, `PART <part> SKIP-interrupted 0s signal=<SIG>` for
every planned part not reached, and `PART tree INTERRUPTED <secs>
signal=<SIG> part=<part>` for the run; stdout gets the two part lines as
`PART <part> INTERRUPTED (signal <SIG>)` and `PART <part> SKIP-interrupted
(signal <SIG>)` (the tree line is log-only); then the summary, `FATAL
pre-push: INTERRUPTED (signal <SIG>) in part <part> ...`, and rc 128 + the
signal (130, 143, 129). The gate waits up to `PRE_PUSH_ORPHAN_GRACE` seconds
for these last lines to reach its output before it exits; a second signal does
not cut that short (SPL-10288). Such a run is no verdict on the tree: re-run it. A
part that fails with no signal still gets its own verdict, the remaining
parts that take no gate slot still run (SPL-9449), and the run ends with one overall verdict line. Test:
`csi-spl-iac/src/bash/tests/check-pre-push-interrupt.tst.sh`.

At most `env.prepush.gate_slots` (cnf, 2) heavy test runs go at once on a
box, across every tree and box user (SPL-7125): the heavy parts (`api`,
`iac`, `iac-cross`, `orc`, `orc-features`, `wui`, `wui-e2e`, `lint-gosec`)
and a direct run of the iac, orc or api `run-all-tests.sh` each take a slot
(`csi-spl-iac/lib/bash/funcs/gate-slot.func.sh`, slot files in
`/var/tmp/csi-spl-gate-slots`), and the rest wait. A waiting run prints
`gate-slot: all <n> gate slots of this box are busy` and names each holder
(agent, user, pid, part and tree, held seconds), again every minute and
whenever the line changes. Held back by the land slot reserve (below), it
prints `<h> of <n> gate slots of this box are busy, <r> kept for land turns`
instead (SPL-8648). The
cheap parts never wait, a suite run under a part that holds a slot takes no
second one, and the wait is not part time: the PART line carries it as
`slot-wait=<s>`. A slot whose holder died or released while a process it
started still holds the lock is reclaimed and logged. `SPL_GATE_SLOTS=<n>`
sets the count for one run, `0` turns it off; CI (`GITHUB_ACTIONS=true`)
never waits. A pre-push part that waited `SPL_GATE_SLOT_WAIT_MAX` seconds
(3600) is not run without a slot: it FAILs as `SLOT-BUSY` (box load, not
your break; re-run the gate), and every later slot part of the same run is
refused at once (SPL-7428; `PRE_PUSH_SLOT_ON_MAX=run` brings back the old
unslotted run). A direct `run-all-tests.sh` still goes on without a slot
after the wait. Measured before it on one box (2026-11-27..12-04, n=1676
heavy parts): 3 or more at once in 33% of the busy minutes, peak 11; the orc
part's median was 158 s alone and 540 s beside two others. Then, with the
slots (2026-12-07..12-10, n=1154 heavy parts): 3 or more at once in 4.1 h,
and 95% of that time (473 of 496 30-second samples) held a part that had
waited the 3600 s and run without a slot. Test:
`csi-spl-iac/src/bash/tests/gate-slot.tst.sh`.

One gate run takes one slot (SPL-9019): a `do_check_pre_push` run takes its
slot at its first slot part that runs, keeps it for every later part, and
frees it after its last slot part, at the end of the run, or when it is
stopped (INT, TERM, HUP); a killed run's slot is freed by the kernel or
reclaimed from its dead holder, as above. Before it each part freed its slot
and queued again behind later arrivals: on one box in 24 h, 37 of 141 gate
runs waited for a slot, 11.3 h in all, and 13 of them waited at 2 or 3
parts (c-934, SPL-9015). A cached, SKIP or short (`slot=skip-p50`) part
never waits: before the run has its slot it runs without one, after it under
the run's slot. The held slot's `.who` names the part that runs, so a
waiter's holder line reads that part. `orc-features` under the run's slot
waits for the box's `orc-features.lock` in that slot, slot first, then the
lock, as everywhere (SPL-8972): no deadlock, as every lock holder holds a
slot and runs. A lock refused past `PRE_PUSH_FEATURES_LOCK_WAIT_MAX` FAILs
`orc-features` as SLOT-BUSY and the run keeps its slot for its later parts. The slot count, the land slot reserve, the land waiter's
cap and the per-poll count are unchanged. Test:
`csi-spl-iac/src/bash/tests/check-pre-push-slot-hold.tst.sh`.

The run frees its slot at its first failed part (SPL-9449, owner HUM-10, msg
2764b70c), as CI stops a run at its first red job. Once a part ends with a
NEW failure (a FAIL the run counts, a timeout or a missing tool included; a
cheap part too), the run gives its slot back at once and starts no further
slot part, so the next waiter starts sooner. What takes no slot still gives
its verdict: the cheap parts, a cached or carried green, a missing tool and a
short (`slot=skip-p50`) part. Each part left out has no verdict on the tree:
`pre-push.log` gets `PART <part> NOT-RUN 0s ... stopped-after-FAIL=<part>`,
the summary `NRUN 0s <label> (NOT RUN: stopped after FAIL <part>)`, and the
run ends with `PRE_PUSH_NOT_RUN parts=<a,b> after=<part>`. It is never
cached green or carried, so it runs on the next gate run; the run is a FAIL
with rc 1 as before. `do_spl_review_ready` takes such a part out of its
`ran:` and names it in `read:`; `do_report_lane_shares` does not count it as
a run. A pre-existing or trunk-slow WARN and a refusal (`SLOT-BUSY`,
`RUN-BUDGET`) stop nothing. The cost: a change with two red heavy parts shows
the second one only on the next run. Test:
`csi-spl-iac/src/bash/tests/check-pre-push-first-fail.tst.sh`.

A box may have its own slot count (SPL-7913), so a small or crowded box runs
fewer full gates at once. The place to set it is the box's `box.env`
(`/var/spool-hub/box.env`): one line, `SPOOL_BOX_GATE_SLOTS=1`. The order,
first usable value wins:

1. `SPL_GATE_SLOTS` in the environment, for one run (`0` = no cap)
2. `SPOOL_BOX_GATE_SLOTS` in the box's `box.env`
3. cnf `env.prepush.gate_slots_by_box.<box>`, for a box id that may be named
   in this public repo
4. computed from the box's CPUs and RAM, when cnf `env.prepush.gate_slots_auto`
   is `true` (SPL-8236, below)
5. cnf `env.prepush.gate_slots`, else 2

`sudo` drops the caller's environment, so a value set only there is lost;
`box.env` is a file, so a run started through sudo reads it too. A set value
that does not fit is refused with a WARN and the next one is read: 1 needs a
whole number (`0` included), 2 and 3 a whole number from 1 to 99. A tree from before this rule reads only 1 and 4, so the cap of a box
holds once every tree that runs a gate there has it. Test: case 12 of
`gate-slot.tst.sh`.

The computed count (SPL-8236, owner order 2026-12-16: "codify this and put
it into some kind of setting"): with `gate_slots_auto: true` a box with no
count of its own (1 to 3 above) runs

`max(1, min(CPUs / cpus_per_check, free RAM GB / ram_gb_per_check))`

checks at once, never more than `gate_slots_max`. CPUs is `nproc`, free RAM
is `MemAvailable` of `/proc/meminfo`, read at each count, so a box short of
RAM gets fewer slots while it is. A waiter counts again at each poll
(SPL-8648): its line names that poll's `<n>` and every holder, one in a slot
above it too, and such a holder still takes one of the `<n>`. Before it, a
waiter kept the count it arrived with: on one box (n=1) its line read "all 2"
beside one holder with RAM for 1, and in a test it took a 2nd slot beside a
live holder after the count fell to 1 (case 13 of `gate-slot.tst.sh`). The cnf (`env.prepush`): `gate_slots_auto`
true, `cpus_per_check` 5, `ram_gb_per_check` 8, `gate_slots_max` 4. Why
those: one full orc check used 3.6 to 6 CPUs and up to 19 GB RSS (an upper
bound, shared pages counted per process; one box, 2026-12-16, n=3; PSS not
yet measured). Examples: 16 CPUs and 34 GB free -> 3; 25 CPUs and 7 GB free
-> 1 (RAM bound). An input that is missing or not a whole number above 0 is
a WARN, and `gate_slots` is read. `SPL_GATE_SLOT_NPROC` and
`SPL_GATE_SLOT_MEMINFO` replace the two inputs (tests). Test:
`csi-spl-iac/src/bash/tests/gate-slot-auto.tst.sh`.

A lane that owns a gate ticket or slot (a `q-*` or `slot-*.who` line naming its id, foreground or backgrounded, waiting or running) is never rotated: `do_spl_lane_rotate` logs `DEFER gate` until it ends or is `env.prepush.rotate_defer_max_s` (cnf, 14400) old, and a rotation that goes ahead stops the old session's gate runs and removes their tickets, never another lane's (SPL-7829; test: case 40 of `csi-spl-orc/src/bash/tests/lane-rotate.tst.sh`).

A short part takes no slot (SPL-7705): a slot part whose p50 run time in
the box user's gate log (`~/.cache/csi-spl/pre-push.log`, its last
`last_n` PASS lines of the run's tier, at least `min_n` of them; a FAIL
may be a 0 s missing tool, and a full run is 6x..10x a fast one) is under
`p50_s` runs at once, cnf `env.prepush.slot_skip` (p50_s 30, min_n 5,
last_n 50; `PRE_PUSH_SLOT_SKIP_P50` wins, `0` = every slot part queues).
It prints `pre-push: <part> takes no gate slot`, its PART line carries
`slot=skip-p50`, and the suite it starts (`iac-cross` runs the iac
`run-all-tests.sh`) takes no slot either; that suite's take ends the
`skip` marker, so a heavy run it starts in turn queues again. Measured before it on one box,
2026-12-01..12-11: `iac-cross` ran p50 5 s (n=1275) and waited 439970 s
for a slot in all, more than any heavy part; it costs ~20 CPU-seconds a
run (user 13.6 s + sys 6.9 s, n=3, load1 ~44 on 16 cpus). The heavy parts'
p50 there is 145..1212 s, so they still queue. Test:
`csi-spl-iac/src/bash/tests/check-pre-push-slot-skip.tst.sh`.

Lane shares instead of slots (SPL-8315, spec 206 F10; owner HUM-10: cap the
resources each test lane runs with, not the number of test runs). A switch,
default off: with it on, a slot part takes no gate slot. It runs in its own
cgroup v2 scope, `spool-part-<part>-<pid>.scope` in `spool-lanes.slice`,
made by the system manager (`sudo -n busctl ... StartTransientUnit`, the
part's subshell its one process; the scope goes when the part ends) with the
limits of cnf `env.prepush.lane_share`: `cpu_weight` (cpu.weight),
`cpu_pct` (CPU cap, % of the box's CPUs), `mem_high_pct` / `mem_max_pct`
(MemoryHigh / MemoryMax, % of RAM), `io_weight`; the slice gets
`slice_cpu_weight` (against `user.slice`, where the agents run) and
`slice_mem_max_pct` (all parts together). All parts run and the kernel
shares the box. A box guard stays: no part starts while PSI memory full
avg10 is over `guard_psi_mem_full_avg10` or `MemAvailable` is under
`guard_mem_avail_gb`; it polls every `guard_poll_s`, its wait is the part's
`slot-wait=`, and past `guard_wait_max_s` (`SPL_GATE_SLOT_WAIT_MAX` wins)
the part FAILs as `SLOT-BUSY`, as a slot refusal. The switch, first set
wins: `PRE_PUSH_LANE_SHARES` (on|off, one run), `SPOOL_BOX_LANE_SHARES` in
the box's `box.env`, cnf `env.prepush.lane_shares_by_box.<box>`, cnf
`env.prepush.lane_shares` (off). Off is the gate as before. On falls back to
the slots, with a WARN where it must, in CI, under a part that already holds
a slot or a share (its own suite), inside a test (the box.env / cnf switch),
or where root cannot make a scope (no cgroup v2, no `busctl`, no `sudo -n`).
Measured before it with `cd csi-spl-iac && ./run -a do_report_lane_shares`
(2026-12-10..12-17, two boxes of 16 CPUs and 62 GB, n = 10821 and 15217
PART lines): 57 h and 690 h of slot wait; while lanes waited 36..45 GB were
available but CPU was only 8.6..14.7 % idle, so on a CPU-bound box the
shares trade slot wait for shared CPU (watch the parts' p50 / p90). Tests:
`csi-spl-iac/src/bash/tests/check-pre-push-lane-share.tst.sh`,
`report-lane-shares.tst.sh`.

Every gate run also has a run budget (SPL-7428): the seconds of part time
it may spend, queue waits not counted, cnf `env.prepush.run_budget_s`
(fast 5400, full 10800; `PRE_PUSH_RUN_BUDGET` wins, `0` = none). Each
part's `timeout` is cut to what is left of it, and its TIMED OUT note then
names the run budget; a part that starts with nothing left FAILs as
`RUN-BUDGET` at once, before it would queue for a slot, and a failed
part's trunk re-check also runs inside it. Part
time per run on one box, 2026-12-07..12-10: fast n=534, p99 3265 s, max
5269 s; full n=85, p95 7591 s, p99 13419 s. Before it a load-scaled orc
full part alone could run 13830 s. Test:
`csi-spl-iac/src/bash/tests/check-pre-push-run-cap.tst.sh`.

A test never takes one of those real slots (SPL-7635): when the slot dir is
the box's real one and the run or one of its ancestors is a test script
(`*.tst.sh`, `test-*.sh`) run as the program or as a shell's script
operand, it goes on without a slot. A test name that is only an argument
(a `bash -c` string, a wrapper's parameter, a comment) never counts. Before it, 9 iac test
files reached the real queue through `do_check_pre_push` (97 slot calls in
one full iac suite run, 77 of them from `check-pre-push-scope.tst.sh`), and
one such run waited 79 min behind a land gate. A test that sets its own
`SPL_GATE_SLOT_DIR` still queues there; real gates queue as before. Test:
`csi-spl-iac/src/bash/tests/gate-slot-test-sandbox.tst.sh`.

Waiters are served in three classes, arrival order inside each: the land
turn, then priority 1 (SPL-9481, below), then the rest. The land turn goes
first (SPL-7731). A `do_spl_push_master` push to master runs both its own gate
before the push (SPL-7697) and the hook with `SPL_GATE_SLOT_PRIO=land`; its tickets (`q-<seq>-land` in the slot dir) go
ahead of every other waiting ticket and take the next free slot, land tickets
keep arrival order among themselves, and every other waiter stays behind
them. The mark counts only with that push's live token, so a hand
pre-gate that sets the variable still queues in arrival order; a push to any
other branch clears it. A slot already held is never taken back: the land
waits for the first part to end. A waiter from a tree that still has the old
`gate-slot.func.sh` and is already at the head of the queue does not yield:
it is still served before the land turn. Several land tickets can wait at
once; a non-land waiter's wait behind them ends at the land age cut (SPL-8277,
below), and in any case at
`SPL_GATE_SLOT_WAIT_MAX` (3600 s), after which the rule above applies
(`SLOT-BUSY` for a pre-push part, no slot for a direct suite run). That
wait max counts in microseconds (EPOCHREALTIME, SPL-8853), so a cap of N s
never refuses before N s have passed: on whole seconds a 2 s cap refused
after ~1.6 s (case 7b, n=5). Before
SPL-7731, the lane holding the land SLOT
queued its `orc-features` part 11th of 12 behind pre-gates of lanes that
land later, and nothing landed for 2.5 h (2026-12-11, n=1). The waiting line
reads `[land turn]` after the part. Test:
`csi-spl-iac/src/bash/tests/gate-slot-land-prio.tst.sh`.

A priority 1 lane's check goes next, ahead of every ordinary waiter
(SPL-9481): on one box, 2026-12-24 (n=1 reading), a priority 1 rewrite was
4th of 9 waiters behind less urgent checks. Its ticket is `q-<seq>-p1` and
its waiting line reads `[priority 1]`. The priority is the first `Priority:`
line (`1` or `PRIO-01`) of the brief the spawn recorded,
`<spool root>/<lane id>/lifetime/brief.md`, for the lane whose worktree the
gate runs from. No variable sets it: a forged mark or another lane's id queues
as an ordinary waiter, and so does a tree that is no lane's, a lane with no
brief and a brief with no such line. The record is the lane's own file, so
this stops a stray variable, not a lane that edits its brief; a priority
changed on the issue after the spawn is not read. A priority 1 check never
takes the reserved land slot (below), and a held slot is never taken back.
A tree with the lib from before it reads the ticket as an ordinary one.

An ordinary waiter does not starve behind priority 1 work: after A seconds in
line it renames its own ticket to `q-<seq>-p1` and keeps its arrival number,
so it goes ahead of every priority 1 ticket that joined after it, never of a
land turn. A = cnf `env.prepush.gate_slot_age_sec` (1800 s when the row is
absent; 0 = off; `SPL_GATE_SLOT_AGE_SEC` sets it in a test's own slot dir
only).

Nor does it starve behind land turns that arrive back to back (SPL-8277): on
one box, 2026-12-16 (n=10), checks of 4 lanes failed `SLOT-BUSY` after the full
3600 s while land turns took every freed slot. Any non-land waiter past a
second cut renames its ticket to `q-<seq>-aged-p1` and goes ahead of every land
turn that joined after it, never of one that joined before it. The cut is cnf
`env.prepush.gate_slot_land_age_sec` (1800 s when the row is absent; 0 = off;
`SPL_GATE_SLOT_LAND_AGE_SEC` sets it in a test's own slot dir only). The land
slot reserve (below) still holds against it, so on a box with more slots than
the reserve a land turn keeps R slots; on a 1-slot box a later land turn waits
for every aged check ahead of it. Test: `gate-slot-land-prio.tst.sh` cases
11 to 13. The line for the box's one `orc-features` lock keeps two classes, land
and the rest. Test: `csi-spl-iac/src/bash/tests/gate-slot-p1-prio.tst.sh`.

Land-first orders only the waiting line, and a held slot is never taken
back, so N slots held by review checks (each a full suite) still blocked
every land: on one box all 3 were held by review runs while 56 lanes with
PASS and GO waited (owner, t1 feb11733, msg db0598f2). So the box keeps a
land slot reserve (SPL-8230): a waiter that is not the land turn takes a
slot only while, after taking it, at most N - R slots are held by non-land
runs, R = cnf `env.prepush.gate_slot_land_reserve` (default 1;
`SPL_GATE_SLOT_LAND_RESERVE` wins, for one run; 0 = off, the old
behaviour). R slots thus stay free or held by a land turn, and a land waiter
takes any free slot at once. With N <= R (a 1-slot box) nothing is
reserved: the old behaviour, or review checks could never run there. A
review check held back by the reserve waits like any busy wait (the same
`all N gate slots ... busy` line, which then lists N - R holders) and counts
toward `SPL_GATE_SLOT_WAIT_MAX`. A holder counts as a land turn by the
`[land turn]` label in its `slot-<i>.who`. Test:
`csi-spl-iac/src/bash/tests/gate-slot-land-prio.tst.sh` case 8 (red
control 8c: reserve 0, the review waiter takes the free slot) and case 9.

The land slot (SPL-7602) is OFF by default since 2026-12-14 (owner order,
SPL-7958: git is the lock). A push to master never waits for a turn and never
reads `refs/land-slot/*`; a push refused by a moved master is fetched, rebased
and pushed again. `LAND_SLOT=1` on `do_spl_push_master` turns it back on, as
follows. It is the same idea one level up, across boxes: a lane
whose `do_spl_push_master` push was refused twice by a moved master claims the
slot (`refs/land-slot/<NNNNNN>` on origin), and every other push to master
waits before its next try until that lane landed, released, or reached the
60 min cap. No gate part is skipped; the slot only stops others moving master
under a running gate. Hand claims, the queue and the cap: `cd csi-spl-orc &&
./run -a do_spl_land_slot`; design and measurement:
[land slot](../../specs/016-spool-testability/land-slot-2026-12-10.md). Test:
`csi-spl-orc/src/bash/tests/spl-land-slot.tst.sh`.

The land lock (SPL-8236, owner order 2026-12-16, poll e8c4a026 A; per box
since SPL-8302): cnf `env.prepush.land_concurrency` 1 turns that slot into the
land lock for every push to master. The worker claims its place in line
(`refs/land-slot/<NNNNNN>`) at its first try, before its fetch, rebase and
gate, logs `land lock (land_concurrency 1, SPL-8236; <N> of this box at a
time, SPL-8302): in line as land slot <NNNNNN>`, waits until its place in its
box's line is free (`waiting for the land slot ...`), then rebases onto the
master the last land left, gates and
pushes, and releases at its verdict. A claim of the same lane that is still
live (a run that died) is reused, not doubled. A dead holder's claim ends at
its cap (`LAND_SLOT_CAP_MIN`, 60 min). A gate can outlast that cap (78 min
seen, SPL-10176): when master moved too and the push is refused, the retry
releases the ended place (`why: capped`), takes one new place at the back of
its box's line, or uses one given to the lane by hand meanwhile, and logs
`land lock: land slot <old> has ended before the push landed; in line anew as
land slot <new>`. The gate's PASS is still carried onto the new base when it
may be (SPL-9020, the rules are below), so that refusal then costs the wait
in line, the rebase and the push, not a second gate. The value is read from the cnf on
`origin/master`, so every box follows the one on master; `LAND_CONCURRENCY`
wins for one run, `0` = off (git is the lock, as SPL-7958), 2 or more is
read as 1 with a WARN. A `review/*` push never takes it. Each box has its
own line (SPL-8302, owner HUM-10 t1 feb11733, msgs eb8d2b60, 7f795690):
`env.prepush.land_concurrency_by_box.<box>` of its lands run at once (sat 3,
the other two desk boxes 4 and 5; a box not listed 1), FIFO within the box,
the boxes side by side. A key is the box tag the claims carry,
`box-<first 8 hex of sha256(box name)>`, or a box name the repo may carry;
`./run -a do_spl_land_slot` shows the schedule the same way, and so does
the land train's wait (it reads the lines from `origin/master` when its
caller set none): the train is one claim in its own box's line. N lands of
a box that check one base land one per round, so a refusal by a moved
master raises the push's tries (`PUSH_RETRIES`, 4) to the try + 1 + the
other claims holding then, logged as `land lock: <k> other claim(s) hold
now; tries <a> -> <b>`, while its own claim holds; a refusal after
the claim's cap adds none, nor does one from the run's 3rd new place on,
and with no tries left it ends `GAVE-UP`. One fleet-wide
line had made 1.8 landings an hour against 3.50 before it. Measured before it:
one box ran 6 land pushes at once on 3 gate slots and landed none in 1 h 40
min (2026-12-16); the why: [spec 206](../../specs/206-delivery-throughput/spec.md)
section 3a. Test: `csi-spl-orc/src/bash/tests/spl-land-lock.tst.sh`.

A fast-tier orc plan that cannot end in the orc part's time takes the path
of a `full` plan (SPL-10394, `_pp_orc_over`): one line in
`test-lib.inc.sh` had picked 578 of 1021 orc files, 11,930 s of weights;
256 of them took 66 min and the run could never end green (n=1,
2027-01-02). Before the part starts, the plan's seconds in
`orc-shard-weights.txt` (wall s on a CI runner) times
`PRE_PUSH_ORC_BOX_FACTOR` (default 3: those first 256 files weigh 5,154 s
and took 3,960 s at 4 jobs on a box, 3.07) over the jobs run side by side
are compared with `_pp_budget` (the run budget's seconds left included).
Over it, one line says files, estimate and budget; the part runs the
always-run list and the tests the map picks for the touched `csi-spl-orc`
files alone, and names the files it leaves to CI workflow 10. A land of such
a cut plan (`PRE_PUSH_REF=master`) passes only with a green workflow 10 run
on the change, read by the diff cap's `_ppd_ci`; a review push is told so.
No weights file, or over a quarter of the plan without a row: no estimate,
the part runs as before. The full tier and the base-ref re-check are never
cut. Test: `check-pre-push.tst.sh` case 13.

<a id="ws-doc-f17153d5-8498-4ca1-9fa9-6176df63cb52"></a>
### 1.5 Gate a change once: the auto tier and the review push

Spec 206 F1 (SPL-7810), row R01, the gate half: the heavy parts run once, at
the land, on the tree that is pushed; a push for review runs only the cheap
correctness parts. Three switches of `do_check_pre_push`:

- **The diff adds the Postgres tests** (SPL-9248, owner HUM-10 2026-12-23,
  t1 159bec58, msg 9f6eec1e: "The quick tests plus the database tests. The
  full set stays in CI"). When the change touches `csi-spl-rdb/`, the hub
  store (`csi-spl-api/src/go/spool-hub-api/internal/store`) or the auth
  package (`.../internal/auth`) (`_PP_PG_PATHS`), or when the change list
  cannot be computed (an unknown base ref, no merge base with `HEAD`, a failed
  git listing), the fast tier also runs the part `api-pg`: the hub Postgres
  tests and their coverage floors, the command of CI's `hub-pg` job
  (`HUB_SUITE_PART=pg`). No variable asks for it, and nothing else of the full
  tier comes with it: no whole orc suite. The run prints
  `PRE_PUSH_PG run|none|cut (<why>)`. It takes a gate slot, and its verdict is
  cached like the api part's. With neither PostgreSQL server binaries nor a
  cached `postgres:16-alpine` image on the box the part FAILs
  (`missing-tool=postgres`) and names the fix; it is never skipped.
  Before it, a lander set `PRE_PUSH_TIER=full` for such a change, which also
  ran the whole orc suite (894 files): 57 min in and not done, with every
  landing behind it waiting (SPL-9242, n=1).
  **Time of the Postgres tests, in CI only**: the whole job `hub: Postgres
  gate, pg coverage floor` on GitHub-hosted runners, `master`, 2026-12-23:
  median 859 s, 794..1102 s, n=7 green runs. That is not the time of a
  landing gate on a box, which is not measured yet, so it shows no speed-up
  of the landing. The part's limits (`env.prepush` `api_pg` 2700 s,
  `api_pg_cap` 4050 s) are estimates. The first landing that runs `api-pg`
  reports its real gate time on its issue; that number then replaces this
  paragraph and sets the two limits.
  **At most half the cores, at nice 19** (SPL-10028: one check ran 9
  `go test -race` at once at nice 0 on a 25-core box, load 45): on a box the
  parts `api` and `api-pg` run N go processes at once with `GOMAXPROCS` M,
  N x M at most half the cores and N at most 4 (16 cores: 4 x 2, 25: 4 x 3,
  1 or 2: 1 x 1). Every suite and the hub compile of `hub-pg.tst.sh` take a
  slot of the one pool; `HUB_PG_GROUP_JOBS` sets N by hand. CI
  (`GITHUB_ACTIONS=true`) keeps N = 4, no `GOMAXPROCS`, no nice. Code
  `csi-spl-api/src/bash/tests/hub-pg-pool.inc.sh`, test `hub-pg-pool.tst.sh`.
- `PRE_PUSH_TIER=auto`, what the push worker, the hook and the land train pass
  for `master`, is `fast`. `PRE_PUSH_TIER=full` is only a person's own choice,
  by hand: no rule, seed or review check asks a lane for it.
  **CI uses the same rule for its Postgres gate** (SPL-9085): on a push, wf
  10's `classify` runs `csi-spl-iac/src/bash/scripts/ci-hub-pg-need.sh
  --select`, which sources this gate's `_pp_pg_need` (the rule is not
  copied) over the files since the last run whose `hub: Postgres gate, pg
  coverage floor` job was green, plus that gate's own inputs (wf 10,
  `go.mod`/`go.sum`, `csi-spl-api/src/bash`). None touched ->
  `run_hub_pg=false` and the `hub-pg` job is skipped. A skipped job is no
  success, so wf 20's pg leg runs its own suite on a hub deploy, the 3-hourly
  run (`ci-doc-only.sh --reuse` passes over a run with a skipped part job)
  runs the gate, and a store change stays in the range until the gate is
  green on it. A schedule, a dispatch and a pull request always run it.
  Accepted risk: a test-only change outside store / auth / rdb that only
  fails on Postgres (an `internal/hub` `_test.go`, which wf 20 does not
  build) is found by the 3-hourly run, up to 3 h later.
  **A rightly skipped `hub-pg` keeps the hub base** (SPL-9525): in
  `ci-doc-only.sh --select`, a run whose other hub jobs passed and whose
  `hub-pg` job was skipped is a hub base when `ci-hub-pg-need.sh --select`
  on the same run list says `run_hub_pg=false` for this push, i.e. no
  store, auth or rdb path (nor the gate's own inputs) changed since the last
  run where `hub-pg` really passed. So a documents-only or web-only push
  after such a run skips the hub part instead of repeating it. A cancelled
  or failed hub job, a run whose only hub row is the skipped `hub-pg`, a
  skip with a store change in its range (a skip by an error) and a failed
  check keep the old rule: that run is no hub base. Before SPL-9525 the hub
  base stayed on the last run where `hub-pg` was green (replay of the 42
  finished pushes of 2026-12-24: 5 repeated the hub part for nothing).
  Tests: `ci-hub-pg-need.tst.sh`, `ci-doc-only.tst.sh`.
- `PRE_PUSH_REF=review|master|other` (default `other`) names the ref the run
  gates. Every PART line carries it with the lane, after `tier=`:
  `... tier=fast ref=review lane=c-338 <detail>`; the lane is `AGENT_ID`,
  else `SPOOL_AGENT_ID`, else `-`. Gate runs per lane and per stage can then
  be counted from `pre-push.log`.
- With `PRE_PUSH_REF=review` only the parts in `PRE_PUSH_REVIEW_PARTS` run,
  default `hygiene stale-tree owner-orders commit-links arch diff-cap lint-*`. A glob such
  as `lint-*` never keeps a gate-slot part (`PRE_PUSH_SLOT_PARTS`, e.g.
  `lint-gosec`); an exact name does. A part it drops logs `SKIP-review` and
  the run prints `PRE_PUSH_REVIEW cut=<parts>`. The undo:
  `PRE_PUSH_REVIEW_PARTS=all` runs every selected part again.
- `do_spl_review_ready` (csi-spl-orc, spec 206 F6) runs this gate as a
  review run on the fast tier: the cheap parts plus the changed area of
  every touched module, orc included. Since SPL-8239 it no longer runs the
  whole orc suite for an orc change; the full tier runs in CI after the
  land. It keeps `api-pg` on a store, auth or migration change, and its
  `self-check:` line says `pg-tests=run` or `pg-tests=none` (SPL-9248). An
  older brief that names `PRE_PUSH_TIER=full` is met by that, and an older
  self-check line with `PRE_PUSH_TIER=full` still counts. A brief that names
  `hub-pg.tst.sh` starts no run of it beside the gate: `read:` leaves it to
  the `api-pg` part, or says `NOT RUN` when the gate ran none (SPL-10075).

Test: `csi-spl-iac/src/bash/tests/check-pre-push-auto-tier.tst.sh`.

Row R02 (SPL-7831), who sets them: the pre-push hook (`_pp_gate` in
`csi-spl-orc/src/bash/features/spawn-agents/hooks/pre-push`) and the push
worker's own gate run before the push (`_spl_push_master_pregate_run` in
`csi-spl-orc/src/bash/run/spl-push-master.func.sh`) pass the same pair, so
the hook's run finds the worker's tree pass:

| the push | `PRE_PUSH_REF` | `PRE_PUSH_TIER` |
|---|---|---|
| any ref is `master` or `main` (bare or `refs/heads/`, exact lowercase: `MASTER` is `other`) | `master` | `auto` |
| every gated ref is `review/*` (`wip/*`, `refs/rdb-claims/*` and `refs/land-slot/*` are never gated and do not count) | `review` | `fast` |
| anything else (a lane branch, `review/*` beside another ref) | `other` | `fast` |

`SPL_PREPUSH_TIER` set by hand still wins on a `review` or `other` push. On
a `master` push it may only raise the tier: `full` gives `full`, and any
other value (`fast`, a typo) is ignored with a log line, so the land gate is
never lower than `auto` (R7 g-525, SPL-7831). `auto` is `fast` (SPL-7958),
with the Postgres tests on a store, auth or rdb change (SPL-9248); CI
(workflow 10) runs the full tier; `SPL_PREPUSH_TIER=full` runs it before the
push. The worker's master run also carries the land
priority (`SPL_GATE_SLOT_PRIO=land`) for `master`, `main` and their
`refs/heads/` forms. So a
`PUSH_BRANCH=review/<x>` push runs only the cheap parts and takes no gate
slot; the heavy parts run once, when the change lands on master. The lane
is `AGENT_ID` as before: the worker unsets it for the hook (SPL-1583), so a
worker push logs `lane=-` unless `SPOOL_AGENT_ID` is set. Tests:
`csi-spl-orc/src/bash/tests/spl-push-master-review-ref.tst.sh`,
`csi-spl-orc/src/bash/features/spawn-agents/tests/test-pre-push-review-ref.sh`.

A `review/<x>` ref that is already on origin is never rebased onto
(SPL-8526). The worker pushes the lane's own head on top of it when the ref
is an ancestor of `HEAD` (a next commit on the same review branch). When it
is not (the lane rebased onto a moved master after its last review push),
the worker ends `REFUSED origin/review/<x> (<sha>) is not an ancestor of
HEAD`: nothing is rebased, pushed or reset. Before, the rebase onto the old
review ref re-picked every new master commit onto it and reset the lane's
branch to that (c-452, c-462, c-473, c-486 on 2026-12-19: about 20 foreign
commits in each R7 range). Moving that ref back needs a force-with-lease
push, which no agent makes on its own: the dispatch holder decides. Or push
the head to a new name (`PUSH_BRANCH=review/<x>-r2`). A review ref that is
not on origin yet is rebased onto `origin/master` and created, as before;
master pushes are unchanged. Test: case 23 of
`csi-spl-orc/src/bash/tests/spl-push-master.tst.sh`.

The push worker's lock, `<state>/lock` (SPL-8514): "a push is already
running" means a process holds it. It is held by a holder process
(`flock -o ... tail --pid=<worker>`, `_spl_push_master_hold` in
`spl-push-master.func.sh`), never by an fd of the worker, so nothing the
rebase, the hook or the gate starts inherits it. Before, the worker held it
on fd 9 and every child did too: on 2026-12-19 a gate's leaked test stubs
(about 70, ppid 1) held it and the lane's next push was refused for up to
10 min. The holder ends within 0.2 s of the worker, so a killed worker
frees it too. Test: `csi-spl-orc/src/bash/tests/spl-push-master-pregate.tst.sh`
cases 8 and 9.

A push to master refused non-fast-forward after a PASSed gate keeps that
PASS on its next try (SPL-9020, spec 206 section 4f). Before, every
refusal cost a new gated run of about 45 min: SPL-8956 had 6 refusals over 2
push runs, every gate PASS. The worker fetches, rebases and then pushes the
rebased sha with no new gate only when (a) the rebase was clean (a conflict
still ends `REFUSED`), (b) the range is the same patch (`git patch-id
--verbatim` of the whole range, before and after) and (c) no commit new on
master since the gated base touches a path of the range; at most
`PUSH_CARRY_MAX` (3) carries per run. It logs `carry <n>/<max>: the gate pass
of <sha> carried onto <sha> (rebased onto <master sha>)` and writes
`<state>/carry`; the hook passes that push (`PASS-CARRIED` in its log) only
when it is the worker's marked push of exactly that sha
(`_spl_push_master_carried`). Any miss gates again as before, and the status
file says why (`no-carry: <reason> (onto <master sha>)`; a carry:
`carried=<n> last onto=<master sha>`). Test:
`csi-spl-orc/src/bash/tests/spl-push-master-carry.tst.sh`.

The land gate re-uses the review run's green verdicts
(SPL-9086, spec 206). Before, a change that `do_spl_review_ready` had gated
green ran both parts again at its land, on the same patch: on one box over
7 days, 74 orc and 53 orc-features land runs (37.1 h) repeated a review
PASS, and the content cache re-used none of them because the rebase had
brought in other lanes' orc files. Now a review run's PASS of a part in
`PRE_PUSH_CARRY_PARTS` (default `orc orc-features api api-pg wui wui-e2e`) writes a record to
`PRE_PUSH_CARRY` (default `<PRE_PUSH_CACHE>.carry`): the part, tier, orc
scope, gate code, merge-base, head, and the `git patch-id --verbatim` of
each commit. The land run (`PRE_PUSH_REF=master`) logs the part
`PASS-cached carry=<review head>[,...] base=<its base>[,...]`, with no gate
slot and no run, only when all of these hold:

- the working tree is clean and its commits, in order, are covered by records
  end to end, each one review run's exact commits (one lane, or each entry of
  a land train stack);
- the gate code and the tier are the same (or the record's tier is full);
- each record's merge-base is an ancestor of the land's;
- the other changes touch none of that entry's inputs. The other changes are
  master's new commits since the record's base and the stack's other entries.
  The inputs are a file of the entry under the part's paths, a test
  (`*.tst.sh`, `test-*.sh`) that names a non-`.md` file of the entry by its
  basename, its stem or a function it defines, and any other file of a
  `tests/` dir or directly under `features/`. Shared too: any part path
  outside `csi-spl-orc/` (the orc map's `--ext-paths`, orc-features'
  `csi-spl-api/src/bash/use-go-toolchain.sh`); for orc-features, another
  file of a `features/<f>/` the entry changes; and the other way round, a
  non-`.md` file of the entry that names a file the other changes touch
  (anywhere in the repo) or a function such a file defines;
- every git call of that check succeeds: a failed one runs the part, it is
  never read as "disjoint".

A function that a test file (`*.tst.sh`, `test-*.sh`)
defines is no name of that file: nothing else sees it unless it sources the
file by name.

`api`, `wui` and `wui-e2e` (SPL-9538) have no name map: any file of the other
changes under the part's paths (`_pp_paths`) or its outside inputs
(`_pp_carry_ext`, `_pp_carry_scanned`: what its tests read but no change selects
it by) runs the part. A `wui` or `wui-e2e` record also names node and pnpm, and
`wui`'s its scope: another one runs the part.

`api-pg`, the hub Postgres tests (SPL-10281), is carried by `api`'s rules:
the same paths and outside inputs. Before, it was in no list, so every land
that touched the store, auth or `csi-spl-rdb` ran it again after
`do_spl_review_ready` had run it green on the same patch: 2193 s of a 2825 s
land gate (SPL-7152, n=1). Test: `check-pre-push-carry-share.tst.sh` case 13.

Between two test files the land gate follows master (SPL-10281, owner HUM-10
msgs `7919a48a`, `8d01d30e`): the push worker's land run takes the orc part's
files in alphabetical order, a batch at a time, rebases onto master between two
batches when it moved and the tree is clean, and at the end runs again only the
files and parts the newer commits touch. Which files (SPL-10322): those the orc
map `changed-tests.sh` picks for the commits since the base the file ran on.
In doubt all of them: a failed git or map call, a file the map does not know, a
helper, runner, map or fixture of a `tests/` dir, a `csi-spl-rdb` path, or an
outside path that orc code names and no test does. The gate log says how many
and why (`<n> of <m> files that ran on an older master repeat: <reasons>`). Not
seen: a test that reaches a changed file only through another file; workflow 10
adds those one file away on the landed sha (`ci-orc-test-plan.sh`). The rule and its limits:
[spec 206 section 4o](../../specs/206-delivery-throughput/spec.md).

| part | paths | outside inputs, and who reads them |
|---|---|---|
| `api` | `csi-spl-api`, `csi-spl-rdb`, `.version` | `csi-spl-cnf/csi-spl` (cookie-secure-cnf, no-baked-host*); `docker-compose.yml` (cookie-secure-cnf); `example.env.yaml` (example_env_test); `.github/workflows/10_ci-quality.yml` (repodocs drift_test); `csi-spl-wui` (no-payment-vendor-wui scans all of it, Go tests read its utils, locales and dm-counts-parity.json); `csi-spl-orc/lib/bash/funcs` and `csi-spl-orc/src/bash/run` (channel_move_test sources every one) and the `spawn-agents/lib` files those source; `csi-spl-orc/src/bash/tests/fixtures/i18n-mask` (mask_test); `csi-spl-orc/cnf/public-dataset` (public_export_grants_test); `csi-spl-iac/lib/bash/funcs` (the suite's runner sources `suite-hand-run` and `gate-slot`; channel_move_test, through `spl-cloud-cnf` of csi-spl-orc, `spl-merged-cnf`, `spl-private-cnf` and `gcp-require-live-account`); any `csi-spl-*/src/bash` script that names `GOMODCACHE` (go-cache-throwaway) |
| `wui` | `csi-spl-wui` and the outside files its unit tests and build modules name (`_pp_wui_external`) | `csi-spl-cnf/csi-spl`; `example.env.yaml` (example-env); a run action of `csi-spl-iac` or `csi-spl-orc` that names a type check or `NODE_OPTIONS` (typecheck-heap); every public `*.md`, now or at the record's base (public-docs-sync); any file that is gone from the tree (the list of the paths column holds only files that exist) |
| `wui-e2e` | `csi-spl-wui`, `wui-e2e-mock-serve.sh` and `wui-e2e-mock-api.py` | `csi-spl-cnf/csi-spl`; in `csi-spl-orc/src/bash/scripts`: `wui-e2e-fonts.conf` (the mock serve), `perf-budget.py` (the bundle budget), `render-wui-firebase-json.sh` (csp-violations, docs, qto-dot-diagram); the hub's `openapi.json` (docs); what `pnpm run generate` puts in the bundle: `csi-spl-doc/blog`, `csi-spl-doc/specs` and `spl-spec-progress.func.sh` (the roadmap), every public `*.md` as for `wui` |

`check-pre-push-carry-share.tst.sh` has a case per outside input (11), and case
12 fails with the path when a test of the part names one that neither list covers. It
cannot see a file that a sourced script sources in turn: that is listed by hand.
No other part is carried, whatever the variable says.

A land often runs on another box than the review, so the boxes share their
records (SPL-9523): 2026-12-23..25 on one box, 38 of 49 orc and orc-features
land runs had no record there. A review run also appends its record to
`refs/gate-carry/box-<8 hex of sha256(host)>` on origin, an empty commit whose
message is the record line, pushed fast-forward only; a land run fetches all
of them once and checks each record as if it were its own. When origin does
not answer, only the records already on the box count, and the part runs.
`PRE_PUSH_CARRY_SHARE=0` turns the sharing off; it is off by itself for a run
with another `PRE_PUSH_CACHE` (a fix-only re-review, a test).
Code: `csi-spl-iac/src/bash/run/check-pre-push-carry-share.func.sh`.

A part that could be carried and runs instead writes one more log line,
`PART <part> no-carry: <reason>`:

| reason | what it means |
|---|---|
| `no review record for these commits` | no box recorded a green review run of this exact patch |
| `gate code differs`, `tier differs`, `<part> scope differs` | a record of the patch exists, from another gate, tier or scope (`wui`, `wui-e2e`: also node or pnpm) |
| `merge-base <sha> ... not an ancestor` | the record's base is not under this land's base |
| `input touched by <file>` | another change since the review touched an input |
| `git call failed`, `tree not clean`, `a merge or an empty commit in the change` | the check could not be made |
| `PRE_PUSH_NO_CACHE=1` | the caller asked for a real run |

Anything else runs the part as before. `PRE_PUSH_CARRY_PARTS=` turns it off.
CI workflow 10 still runs the mapped orc tests and the feature tests on the
landed sha. Tests: `csi-spl-iac/src/bash/tests/check-pre-push-carry.tst.sh`,
`csi-spl-iac/src/bash/tests/check-pre-push-carry-share.tst.sh`.

<a id="ws-doc-8ebe19f4-bd3c-41be-89da-ccbaccfb8f59"></a>
### 1.6 The Qto push check

The `hygiene` part compares each exported file that the push changes, and
only those, with its Qto doc on the hub (SPL-10442). The map check beside it
reads only the map and the generated-from lines, so it does not see a line
changed by hand.

| result | when |
|---|---|
| FAIL | the file is not the export of its doc: a hand edit, or a newer doc not exported yet. It names the file, the doc id and the two commands: edit the doc, export it |
| WARN | the file differs and is listed in `qto-docs-drift-known.tsv` |
| WARN `NOT RUN` | the hub or the box's desk gave no answer within `QTO_DRIFT_TIMEOUT` (60 s for all files), or there is no base to compare with |
| OK | the file equals the export, or no exported file changed (then the hub is not asked) |

It prints no text of a doc. A deleted file is left to the map check. CI
cannot reach the docs, so it does not run this check. Code: `_qdd_push` in
`csi-spl-orc/src/bash/run/check-qto-doc-drift.func.sh`; test:
`check-qto-doc-drift.tst.sh` case 12.

<a id="ws-doc-2a614fe9-783d-4d85-bc3f-8d6843822bcf"></a>
## 2. Lint parts

**Lint parts** (CLE-77829, owner 2026-10-01: "why cannot they be ran via
shell actions locally before someone pushes?!"). The hook runs each GitHub
scanner on the files the push TOUCHES, through the same `do_sec_*` action,
binary version (read from the workflow's pin), config, severity and
baseline as CI, so a local PASS is a CI PASS for those files. A file the
push does not touch is never scanned, so its old finding cannot block you.
Tools: `cd csi-spl-iac && ./run -a do_install_lint_tools` (sha-checked
against the workflow pins; `LINT_TOOLS_SYSTEM=1` also copies them
root-owned into `/usr/local/bin` for every user). A FAIL prints the exact
command that reproduces it.

| part | CI | checks | tier |
|---|---|---|---|
| `behind-master` | — | the hook itself, FIRST after the non-fast-forward guard and before every test part and the gate slot (SPL-9517, owner t1 91e93445 msg eede29f4: "enforce it ... a pre-push script hook ... rebased from master feature branch before even own push to own feature branch"): one `git fetch <remote> master` (timeout `SPL_PREPUSH_BEHIND_TIMEOUT`, default 60 s), then a pushed branch (`refs/heads/*`: master, `review/*`, a lane branch) whose sha does not hold `<remote>/master` is REFUSED with one line: how many commits behind and the command, `git fetch origin && git rebase origin/master`, then push again; a branch already on origin that the rebase rewrote goes again with `--force-with-lease=<branch>:<the sha origin has>`, own branch only. Passed, each named in the log line `PASS behind-master <ref> -- <why>`: a delete, a tag, `wip/*` (the watchdog's backup, spec 102 5.4), a non-branch ref (`refs/rdb-claims/*`, `refs/land-slot/*`, `refs/land-queue/*`), a sha already on `<remote>/master`, a remote with no master. A failed fetch is REFUSED (fail closed). `SPL_PREPUSH_OVERRIDE=1` does not skip it; only `SPL_PREPUSH_BEHIND_GO=<owner msg id>` (a uuid or 8+ hex) passes it, printed and logged `OWNER-GO behind-master`. `do_spl_push_master` reads its refusal as a moved master and rebases. lane-rebase-tick's throwaway replay runs with `core.hooksPath=/dev/null` and never reaches it. Before it, from a lane worktree, a push that rewrites a branch other than master/main (its remote sha is not an ancestor of the pushed sha) is REFUSED unless the branch is that lane's own, `review/<id>...`, `wip/<id>...` or `<id>-...`, the lane read from the worktree's name (`ppr_rewrite_check`, owner msg 1e08fba6; the rule: [lane integration rules](lane-integration-rules.md) section 3.2). Code: `csi-spl-orc/src/bash/features/spawn-agents/lib/pre-push-rebased.inc.sh` (`ppr_behind_check`) and `pre-push-own-branch.inc.sh` beside it (`ppr_rewrite_check`); test: `spawn-agents/tests/test-pre-push-rebased.sh` | hook |
| `stale-tree` | — | each outgoing non-merge commit: a path set back to a blob it held before one of its last 40 commits (not the parent's) counts, and so does a path it deletes that another commit (not outgoing, not citing the commit's own SPL-n) added or changed within the last 40 commits; renames (git `-M`) and adds never count. 3 or more -> REFUSED; a counted path whose current content came from another lane's commit of the last 24 h refuses ALONE. Each path is named with the commit it would undo. Exempt: a subject starting `Revert` or containing `restore`; a body line `Undoes: <sha>` drops the paths of that one commit (r6-05, after 8bb97690e set 26 paths back; SPL-2253, after m-260's stale copy would have deleted 3 files of other lanes, which the 3-path count missed). Every tier and mode, not the override; never cached. Alone: `STALE_TREE_RANGE=<a>..<b> ./run -a do_check_pre_push_stale_tree` | hook |
| `arch` | — | each changed file of `origin/master...HEAD` that a rule of `csi-spl-cnf/csi-spl/arch-boundaries.yaml` governs (Go non-test files of `internal/*`, WUI `src/*`, Bash `lib/`): an import (Go `import`, WUI `import ... from` / `import()` / `export ... from`, Bash `source` / `.`) whose target, resolved to a repo path, is under a `forbid` path and not under an `allow` path prints `ARCH-VIOLATION <file>:<line> <from> -> <to>` and REFUSES. The edges already on master are listed in `csi-spl-cnf/csi-spl/arch-boundaries-baseline.txt` (`<file> -> <to>`), which only shrinks: a push that adds a line to it prints `ARCH-BASELINE-GROWS <line>` and REFUSES. Fix an edge, then drop its line. Every tier and mode, not the override; a review push with the default `PRE_PUSH_REVIEW_PARTS`, and every land; never cached (spec 208 section 1.1, SPL-8347). `do_spl_review_ready` passes its own part list, which does not name `arch` yet. Alone: `./run -a do_check_pre_push_arch`; every governed file: `ARCH_ALL=1`; re-list the baseline: `ARCH_ALL=1 ARCH_LIST=1` | hook |
| `diff-cap` | — | the added + deleted lines of the push (`merge-base..HEAD`; a pure rename and a binary file are 0) against `env.prepush.diff_cap_lines` of the push base's cnf (200; 0 or no key = off; a value that is not a whole number REFUSES). Not counted: `*.tfvars`, `*.lock`, `pnpm-lock.yaml`, `go.sum`, `*.svg`, `csi-spl-wui/i18n/locales/*.json`, `csi-spl-doc/specs/`; tests, other docs and `<env>.env.json` count. Over it a review push is a WARN, for CI to run on the branch (SPL-9600), and any other push is REFUSED in one line with the count, the limit, the reason, the command that starts the CI run and how to split, unless every outgoing commit is a clean `git revert` (exactly the inverse patch of a commit it descends from) or is, as the same patch, on an `origin/review/*` branch that gives the pass: its merge-base with the base has no limit in its cnf (it predates the limit), or it holds no merge, its own `merge-base..head` is within that limit or carries a valid waiver, and the push carries it whole (each of its commits under HEAD or, as the same patch, in the push or on the base). A merge commit in the push gets no pass. **A green CI run** (owner, msg ec549b7f-0b26-4fe1-ab32-eea3e18ea2db): a push of any size passes when the newest finished run of workflow 10 on the change is green. On the change: its head is the pushed head, or a head of a review branch that holds exactly the push's commits as the same patches, so a rebase alone needs no new run and one more commit does. The run must have run every whole test set of the parts the push touches (`ci-doc-only.sh`; a mapped one does not count), read by the rule of `do_spl_review_line_check`. Both read the run with every job of its latest attempt from the API (`_spl_ci_run_read`: `gh api --paginate .../actions/runs/<id>/jobs?per_page=100`), since `gh run view --json jobs` of gh 2.23 gives only 30; fewer jobs than its `total_count` REFUSES (SPL-9652). No run, one still going, red, cancelled, on other commits, a skipped set and GitHub not reached REFUSE. Start it: `gh workflow run 10_ci-quality.yml --ref review/<branch> -f runner='"ubuntu-latest"'`; `do_spl_review_ready` does that by itself after its PASS (SPL-9672): one full run on the `review/` branch at HEAD, for the whole change also on a re-review, unless the change already passes here or a run on it is queued or running. Its `CI:` line and the self-check's `read:` name the run, or say why none was started, with the command to type; the verdict never changes. Off: `REVIEW_READY_CI=off`, else cnf `env.box.review_standing.ready_starts_ci: false`. **The owner's waiver**: with no pass the push still goes through with the trailer `Diff-cap-waiver: <full message uuid>` (or `PRE_PUSH_DIFF_CAP_WAIVER=<uuid>`; a lander needs the trailer) when that message is on the prd hub, neither a copy nor revoked, was sent by exactly the human in `env.prepush.diff_cap_waiver_from` of the push base's cnf, and says "diff cap" and an issue key of the push's commit subjects; a text that denies it ("no diff cap", "the diff cap stays"), a hub that cannot be read and a missing or malformed key REFUSE. No line shows the message's text or more than 8 characters of its id. No merge base: WARN; origin not reached: the local `origin/review/*` is read and a pass is a WARN. It does not read the review's verdict, the GO does. Every tier and mode, a review push, every land and `do_spl_review_ready`; never cached, and a review run's whole-tree pass never stands for a land (spec 208 section 3.1, SPL-9256). Alone: `./run -a do_check_pre_push_diff_cap` | hook |
| `wui-lang-review` | 10 (`wui-lang-review`) | each outgoing non-merge commit that touches `csi-spl-wui/i18n/locales/*.json` and adds a key or changes a value (`lang-review-keys.py` compares the file with its parent) carries its language check in a body or trailer line (SPL-5551, csitea weekly item 11: 15 language-fix commits followed a land, e.g. 15151a0e8, 8ad692de1). The check is Google Cloud Translation (SPL-6174, owner msg 36b3ff7f): `Lang-review: gct <run id>`, the run of `cd csi-spl-orc && ENV=dev ./run -a do_spl_lang_review_gct`. That action sends each new or changed non-English key and its en source through Cloud Translation v3 as the env's project SA (throwaway `CLOUDSDK_CONFIG`, the token on a file descriptor) and writes `csi-spl-wui/i18n/lang-review/<run id>.json` (run id `<yyyymmddThhmmssZ>-<8hex>`; for another repo's tree, `LANG_GCT_TREE=<tree>` with `LANG_GCT_FILES` in one locales dir, or `LANG_GCT_LOCALES=<dir>`, writes it under `<that dir's parent>/lang-review/`, SPL-6208): per key the text as written, a fresh en -> lang reference, a back translation and a mark, `match` (equal to the reference after NFC, case folding, whitespace and trailing punctuation) or `differs` (for the author to read and fold in by hand), or `placeholder` (its `{tokens}` differ from en: a failure, whatever the API says). The line holds only when that report is in the commit's tree, is the gct report of that run id, marks no `placeholder` row, has every row as the action writes it (`mark` `match` or `differs`; `en`, `text`, `reference` and `back` non-empty), and covers every non-English key the commit adds or changes, and every key it adds or changes in en.json for each locale holding it, with the en and the locale text as committed (a report made before an en edit no longer holds); the placeholders are checked again against en.json at the commit (`lang-review-gct-check.py`). An agy review still counts as `Lang-review: a-NNN <msg id>` (8+ hex), and so does the older Claude form with the owner's waiver, `Lang-review: c-NNN <msg id> waiver <owner msg id>` (SPL-5767); a bare `c-NNN` line, a waiver with no id and any other seat prefix do not count. Without a line that holds, the part fails with one line per commit naming the first key and how to run the check. Exempt: a commit that only removes keys; an en.json-only change of keys listed under `keys` of `csi-spl-wui/i18n/i18n-lang-review-exempt.json` (typo fixes); a landed commit listed by its full sha under `commits` there, which turns CI green again without rewriting history. The rule it checks lives in the fleet `CLAUDE.md` part `20-spawn-an-agent.md` ([fleet rules index](fleet-rules-index.md)). Selected when the push touches the locales, every tier and mode, not the override; never cached; the tree-pass key carries the outgoing commit messages. CI checks every commit since the commit that added the exempt list. Alone: `LANG_REVIEW_RANGE=origin/master..HEAD ./run -a do_check_pre_push_lang_review` | hook |
| `lint-syntax-bash` | — | `bash -n`: `.sh`, `.bash`, extension-less `#!..sh` scripts | hook |
| `lint-syntax-yaml` | — | `.yml`/`.yaml` parse + duplicate keys (`config-syntax-check.py`) | hook |
| `lint-syntax-json` | — | `.json` parse + duplicate keys (`config-syntax-check.py`) | hook |
| `lint-syntax-toml` | — | `.toml` parse + duplicate keys (`config-syntax-check.py`) | hook |
| `lint-syntax-make` | — | `make -n help` when `csi-spl-orc/Makefile` or a `csi-spl-orc/**.mk` changes | hook |
| `lint-migration` | — | a migration already on trunk is never edited/renamed/deleted (`SPL_MIGRATION_EDIT_OK=<file>` allows one, logged); a new one parses with the PG16 grammar (pglast 6.x). It runs in `PRE_PUSH_MODE=full` too, on the migrations that differ from the base (SPL-5379). A migration renamed or moved OUT of the dir counts by its old path: the change list is `git diff --no-renames`, so every part that reads that list sees a rename as a delete + add, and a push with any `csi-spl-cnf/csi-spl/` path runs the `cnf` part (SPL-5409); since SPL-8306 that path never selects `iac`, alone or in a mixed push. With an unknown base, full mode logs `WARN pre-push: cannot diff against '<base>'` and lint-migration checks none, never a silent `SKIP-untouched` (fast mode widens to full with the same WARN) | hook |
| `lint-compose` | — | `docker compose config -q --no-interpolate` | hook |
| `lint-gitleaks` | 15 | `do_sec_scan` secrets, `.gitleaks.toml`, over the PUSHED commits only | hook |
| `lint-py` | — | touched `.py` only: compile + ruff 0.16.9 `E9,F` + a zero-baseline security subset | hook |
| `lint-py-heredoc` | — | python heredocs in touched `.sh`/`.yml`/`.yaml` that name python compile (`py-heredoc-check.py`) | hook |
| `lint-tf` | — | touched `.tf`: `terraform fmt -check` (cnf's `terraform_version`); touched `.tfvars`: HCL parse. tflint / validate / trivy / render parity stay CI (wf10/70) + `PRE_PUSH_TIER=full` | hook |
| `lint-wui-syntax` | — | per-file Vue SFC compile (script + template) and TS/JS parse: the template error class typecheck and `nuxt generate` pass | hook |
| `lint-wui-lock` | — | `pnpm install --frozen-lockfile --lockfile-only` when `package.json`/lock change | hook |
| `lint-shellcheck` | 67 | `do_sec_shellcheck`: one -S warning pass, error gate + `.shellcheck-warning-baseline.txt` ratchet, iac/orc/cnf/api/wui bash trees, batches of 40. Each batch runs under `SEC_SHELLCHECK_TIMEOUT` (default 120 s) and `ulimit -v SEC_SHELLCHECK_MEM_KB` (default 8 GiB); a batch over a cap is re-run file by file, and a file over its cap alone fails the part with `shellcheck cap: <file>: over the ... cap`; a shellcheck whose runtime refuses to start under the cap ("resource limit for virtual memory ... is too low", exit 1) counts as over the memory cap, never as findings (SPL-8519: a source-following run grew to 8.2 GB over 3 h and held a gate slot) | hook |
| `lint-actionlint` | 85 | `do_sec_actionlint`, with a control proving its shellcheck leg ran | hook |
| `lint-hadolint` | 66 | `do_sec_hadolint` vs `.hadolint.yaml` | hook |
| `lint-eslint` | 63 | `do_sec_eslint` vs `.eslint-security-baseline.txt` | hook |
| `lint-trufflehog` | 64 | `do_sec_trufflehog` --only-verified, every touched file (`PRE_PUSH_MODE=full`: every tracked file). The list reaches the action as a file (`SEC_TRUFFLEHOG_FILES_FROM`), never one env var: the whole tree (~700 KB) is over the kernel's 128 KB cap on one env string, and every exec then failed with `Argument list too long` before the scanner started (SPL-7827). The list is a process substitution (`/dev/fd/N`), so a killed run leaves no temp file; an empty list file fails closed. The targets go to trufflehog in argv batches (`SEC_TRUFFLEHOG_BATCH`, default 1000); a batch that exits non-zero is a scanner error (a finding exits 0 without `--fail`) and fails the part, never a PASS by scanning less. The log says `listed N, scanned M, absent K` (absent: deleted in the range) | hook |
| `lint-mdlinks` | — | relative links in touched `.md`, and in the `.md` that link to a deleted/renamed path | hook |
| `lint-typos` | — | typos-cli 1.50.3 + root `_typos.toml`, ADDED lines only; WARN, never blocks (a real word goes in `_typos.toml`) | hook |
| `release-note` | 10 | every commit in the pushed range carries the six release-note trailers or a special form ([release-notes.md](../help/release-notes.md)); REFUSES the push when one lacks its note (spec 065 L11), naming the commit and the missing trailers; prints `RELEASE_NOTE_CHECK mode=refuse ... commits=<n> warn=<n>`; `PRE_PUSH_LINT=0` and the override skip it, and the CI job `release-note` of wf 10 is their backstop; alone: `./run -a do_check_release_note` | hook + CI |
| `lint-semgrep` | 61 | `do_sec_semgrep` vs `.semgrep-baseline.txt` on the touched hub `.go` / WUI src files (~11 s; whole scope 152 s) | hook |
| `lint-gomod` | — | `go mod tidy -diff` (offline) when `go.mod`/`go.sum` change | hook |
| `lint-sigpipe` | — | touched `.sh` under pipefail (it sets it, or is a `*.func.sh` run by `./run`): no early-exit consumer (`\| grep -q`, `\| grep -m`, `\| head`) after a producer -- the producer dies of SIGPIPE (141) and the pipeline reads false. Fix: `grep ... >/dev/null`, `sed -n 1p`, a here-string; a reviewed safe site carries `# sigpipe-ok: <why>` (`sigpipe-lint.sh --list-optouts` lists them) | hook |
| `lint-tmp-path` | — | touched e2e `.mjs`, `*.tst.sh` and Go `_test.go`: a fixed `/tmp/<name>` or `/var/tmp/<name>` write (a quoted path, a redirect, or an assignment). A per-run dir is `mkdtemp`, `mktemp -d`, `t.TempDir` or `SHOT_DIR`. Counts in `.tmp-path-baseline.txt`; a new one fails (`tmp-path-lint.py`) | hook |
| `lint-test-timing` | — | touched `*.tst.sh`, `test-*.sh` and Go `_test.go`: a line the push ADDS (`git diff -U0 -M <base>...HEAD`) that asserts a fixed wall-clock bound of 10 s or less -- an elapsed time (a variable set from `SECONDS`, `EPOCHSECONDS` or `date +%s`, or `time.Since`) against a literal upper bound (`-lt 10`, `(( el < 5 ))`, `d > 5*time.Second`), `timeout N`, `sleep N` followed by a check, `time.After(N)`. Pre-existing lines are never refused (the base tree has no added line, so a hit is always new). A load-scaled or non-literal bound and `wait_event` pass. Fix: wait on the event (`wait_event`, [developer guide](developer-guide.md) 2.12.6) or scale the bound by load; a reviewed one: `SPL_TIMING_ASSERT_OK='<file:line> ...'` (logged WARN). Count on a tree: `python3 csi-spl-iac/src/bash/scripts/timing-assert-lint.py $(git ls-files '*.tst.sh' '*/test-*.sh' '*_test.go')` (SPL-8395: `test-spawn-window-dead-tmux.sh` `-lt 10` refused two pushes at load 23) | hook |
| `lint-new-sh-cap` | 10 (`new-sh-cap`) | a NEW non-test `.sh` over 100 logic lines (not blank, not a `#` line) is REFUSED with its count, the limit and the way out (SPL-9759, decision D7 of [bash-thin-glue-analysis.md](bash-thin-glue-analysis.md)). New = added since the merge-base and not a rename (`git -M`); an edit of an old script, an old script put back unchanged, and tests (`tests/`, `*.tst.sh`, `test-*.sh`) pass. No skip variable of its own; never cached. CI reads every commit since the check landed. Alone: `./run -a do_check_new_sh_cap` | hook + CI |
| `lint-checkov` | 65 | the action over its whole scope (65 s), when a `csi-spl-iac/src/terraform/**.tf` changes | `PRE_PUSH_TIER=full` + CI |
| `lint-gosec` | 62 | `do_sec_gosec` on the hub packages the push changes (`SEC_GOSEC_PKGS`, SPL-5787): the dir of each changed `.go` under `csi-spl-api/src/go/spool-hub-api/`, a deleted file's dir while it still holds a `.go`; the gate compares only the `.gosec-baseline.txt` lines of the files in those packages. The whole module (>300 s) when `go.mod`/`go.sum`, `sec-gosec.func.sh`, `.gosec-baseline.txt` or `62_gosec.yml` change, in `PRE_PUSH_MODE=full`, in the weekly scan and in CI wf 62. VERDICT CACHE (SPL-9085, `_ppl_gosec`): a package gosec passed is recorded in `PRE_PUSH_GOSEC_CACHE` (default `~/.cache/csi-spl/pre-push.gosec.green`), keyed by its own `.go` files and those of every module package it imports (`go list -deps`), `go.mod` + `go.sum`, the baseline, `sec-gosec.func.sh`, the gosec version and binary sha256 and the go version; a run scans only the packages with no line, and a whole-module run becomes the module's package list (the same counts as `./...`). It stays `./...` when a baseline row names a file no package holds (its LOWER line), when the keys cannot be made, and with `PRE_PUSH_NO_CACHE=1`. A red scan records nothing. The G404 control runs once per gosec binary (`SEC_GOSEC_CONTROL_CACHE`, default `~/.cache/csi-spl/gosec-control.ok`, `-` = every run). Test: `lint-gosec-cache.tst.sh`. A finding that a change in one package makes gosec report in an unchanged package is found by wf 62 after the push | `PRE_PUSH_TIER=full` + CI |
| CodeQL / DAST | 60 / 68 | need the whole repo / a live host | CI only |

**Weekly full scan** (Friday 21:00 box time, the night of
[spec 166](../../specs/166-orchestrator-daily-rhythm/spec.md) row B7; owner
2026-10-01 had Friday 17:00): every one
of those scanners over the WHOLE scope, plus checkov, gosec, semgrep,
govulncheck, trivy, OSV, gitleaks history and pnpm audit, for csi-spl and
csi-web: `./run -a do_check_weekly_full_scan` (DRY_RUN=1 prints the plan).
The report is `~/.cache/csi-spl/weekly-scan/<date>.md`, and a short summary
goes to #spool-hub-ops of the hub in box.env `SPOOL_FLEET_ENV` (else prd).
Every machine may carry the cron line; only the box of the dispatch lease
holder scans and posts (SPL-9627), as `c-685` on the desk `box-ci` where the
box has it, else as the lease holder on the box's own desk. Any other box
leaves `<date>.other-box` in the report folder and checks last week too, after
a random wait of up to 15 min. Only the box's own report or the summary at the
hub (`do_spl_db_query`) proves that week's scan. Neither, or an unreadable
hub: one blocker in #alerts that says which, unless that week's alert is at
the hub already. With no readable `<id>@<box>` lease a box does not scan,
posts one blocker and exits 1. The cron line is
`./run -a do_install_weekly_full_scan_cron` (DRY_RUN=1 prints the crontab
diff; exact end-of-line tag `# csi-spl:weekly-full-scan`). GitHub keeps a
weekly schedule of these scanners only for CodeQL (60) and DAST (68). The
memory check of the WUI page build (`check:generate-heap`) also runs there,
Wednesdays 02:33 UTC (17).

**One part per runtime** (SPL-8313, owner HUM-10 2026-12-17: "the link /
syntax checks should be by runtime each one in a separate function and each
one must be triggered ONLY when the file types of its kind are changed in
the commits"). Until then `lint-syntax` ran bash, the config parsers and
make as one part on any of their types, and `lint-py` ran on every `.sh` or
`.yml` that named python (a cnf env yaml, a workflow). Each runtime is now
its own `_pp_part_lint_*` function, selected by its own file types only:

| part | selected by |
|---|---|
| `lint-syntax-bash` | `*.sh`, `*.bash`, extension-less `#!..sh` |
| `lint-syntax-yaml` | `*.yml`, `*.yaml` |
| `lint-syntax-json` | `*.json` |
| `lint-syntax-toml` | `*.toml` |
| `lint-syntax-make` | `csi-spl-orc/Makefile`, `csi-spl-orc/*.mk` |
| `lint-py` | `*.py` |
| `lint-py-heredoc` | `*.sh`, `*.yml`, `*.yaml` whose text names python |
| `lint-shellcheck`, `lint-sigpipe` | `*.sh` (shellcheck: in the CI 67 trees) |
| `lint-tf` | `*.tf`, `*.tfvars` |
| `lint-checkov` | `csi-spl-iac/src/terraform/**.tf` |
| `lint-actionlint` | `.github/workflows/*.yml` |
| `lint-hadolint` | `Dockerfile*`, `*.dockerfile` |
| `lint-compose` | `docker-compose*.yml` |
| `lint-eslint` | `csi-spl-wui/src/**.mjs`, `.js` |
| `lint-wui-syntax` | `csi-spl-wui/**.vue`, `.ts`, `.tsx`, `.mjs`, `.js` |
| `lint-wui-lock` | `csi-spl-wui/package.json`, `pnpm-lock.yaml` |
| `lint-semgrep` | hub `.go`, WUI src `.js`, `.mjs`, `.ts`, `.vue` |
| `lint-gomod`, `lint-gosec` | hub `go.mod`/`go.sum`, `.go` |
| `lint-migration` | `csi-spl-rdb/src/sql/postgres/spool-hub/*.sql` |
| `lint-mdlinks` | `*.md` (and the `.md` that link to a deleted path) |
| `lint-tmp-path` | `*.tst.sh`, `*_test.go`, WUI e2e `.mjs` |
| `lint-test-timing` | `*.tst.sh`, `test-*.sh`, `*_test.go` (added lines only) |
| `lint-new-sh-cap` | `*.sh` that is not a test |
| `lint-gitleaks`, `lint-trufflehog` | every pushed file: secret scans are repo-wide by design |

`PRE_PUSH_LINT_ONLY=lint-syntax` still names the five syntax parts. Test:
`check-pre-push-lint.tst.sh` cases 6o-6t (10 checks RED on the lint code of
`609496b4eb`).

A change to a scanner's own action, config, baseline or workflow re-runs it
over its whole CI scope. Rollback without a revert: `PRE_PUSH_LINT=0 git push`
(logged, every lint part SKIPPED; the CI scanners still run after the push).
