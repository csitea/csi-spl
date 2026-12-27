# Bash as thin process glue: analysis of every `*.sh`

- **Issue:** `SPL-8498` (Epic `SPL-2402`)
- **Spec:** `csi-spl-doc/specs/011-spool-project-refactor`
- **Discussion:** `/t/61260ef8-afec-42bd-ab3c-3214234da67c`
- **Owner orders:** msg `8759a796` (the rules, 2026-12-18 16:45:26Z),
  `4a37fa24` ("use these instructions for the next refactoring rounds"),
  `f4e63d0f` ("move the majority to Perl, not Python whenever possible"),
  `e534ea6c` (reuse the existing Perl code, `do_log` and the rest)
- **Measured on:** `c5e3c97a00cb38e72d6e24e2976b1b8f05e3d77b` (`origin/master`),
  2026-12-19 02:27Z to 02:35Z UTC, shellcheck 0.10.0, perl 5.40.1
- **Owner decisions (D1-D7):** poll `2f33b041`, msg `beb7a309-1a02-4aa2-8d8d-2f7b9439bd4f`
  (HUM-10, t1 `61260ef8`, 2026-12-19 10:47Z), recorded in section 6.3.
- **Status:** analysis only. No `.sh`, gate or workflow is changed by it; every
  gate below was a proposal; built since: `lint-new-sh-cap` (section 5).
- **Full table:** [bash-thin-glue-analysis.tsv](bash-thin-glue-analysis.tsv),
  one row per tracked `*.sh` (n = 2935), sorted by score.

## 0. The Perl code that already runs

The owner's main box holds working Perl in four places that matter (read
directly on that box's `/opt` tree by this lane, as the build user; not
relayed through another seat). A `find /opt -name '*.pm' -o -name '*.pl'`
that prunes `.git`, `node_modules` and worktrees lists 240 files; most are
copies of two generator scripts in many repos. The ones a port builds on:

| where | what | size | tests |
|---|---|---|---|
| the sync engine (`<box-link repo>/src/bash/run/<name>/<name>-sync.pl`; a separate repo of the org, named here neutrally per the SPL-1910 hygiene rule) | the box-link engine: sync, signed URLs, zip, gzip, HMAC, PBKDF2, a parallel transfer pool (`xfer_*`), the log ring | 5529 lines, 262 subs | 78 `*.tst.sh` suites in that repo's `src/bash/tests/`, run by `run-all-tests.sh`; they call the engine as `perl "$ENGINE" <verb>` and assert stdout and exit codes |
| same dir, `<name>-boot.pl`, `<name>-upgrade.pl` | the box bootstrap and self-update | 143 + 80 lines | `otp-boot-*.tst.sh`, `perl-modules-offline.tst.sh` |
| `csi-spl-orc/src/bash/scripts/agent-log-strip-ansi.pl` (this repo) | the stream filter of an agent's pane log | 12 lines | `csi-spl-orc/src/bash/tests/spl-agent-log-pipe.tst.sh` |
| the owner's Qto app, `src/perl/qto/lib/Qto/App/Utils/Logger.pm` | the Qto logger (`doLogMsg`, `doLogFatalMsg`, `info`, `warn`, `error`, file append) | 681 lines; 84 modules under `lib/Qto` | 43 `*.t` files (`prove`) |

What a port reuses, and from where:

- **`do_log` in Perl already exists.** the sync engine's `_logm_line` / `logm`
  print the same line as `run.sh` `do_log` (`csi-spl-orc/src/bash/run/run.sh:613`):
  glyph and colour per level (`OK`, `INFO`, `WARN`, `DEBUG`, `ERROR [NOK]`,
  `FATAL`), `[LEVEL]` padded to 7, timestamp, `[PROJ][@HOST] [PID]`. Its own
  comment says so ("emit the same line format and colours as run.sh's
  do_log"). It is the seed of one shared module, proposed as
  `csi-spl-orc/lib/perl/Spl/Log.pm`. It must also honour `RUN_STDOUT_IS_DATA`
  (lines to stderr) and `RUN_LOG_COMPACT`, which `do_log` has and `logm` does
  not.
- **Small helpers to lift as they are:** `fatal`, `slurp`, `spit`,
  `file_sha256`, `env_num`, `run` (an `IPC::Open3` runner with exit code and
  captured output), into `Spl::Util`.
- **The module check:** `perl-modules-offline.tst.sh` proves that every
  `use Module` line of an engine is installed before it runs (`perl "$ENGINE"
  modules`, `modules-ready`). Ported scripts get the same check, so a box that
  lacks a module says so instead of going silent (the 2026-10-29 `Time::HiRes`
  case).
- **Core modules only, measured on this box** (`perl -MX -e1`): `JSON::PP`,
  `HTTP::Tiny`, `IO::Socket::SSL`, `Digest::SHA`, `Time::HiRes`, `Test::More`
  load; `YAML::XS`, `YAML::PP` and `Perl::Critic` do not (decision D6 installs `YAML::XS` on every box and CI runner). The Qto logger
  depends on `Data::Printer` and Qto's own `Timer`; it is a reference for the
  file-append and level API, not a module to copy.
- **The test style is already proven:** the box-link suites call the Perl
  engine through its CLI and assert stdout and exit codes. That is the
  characterization pattern of section 4 (using the repo's `*.tst.sh` style only, decision D2).

## 1. Inventory

Command: `git ls-files '*.sh'` on the sha above, n = 2935. Per file:

- **logic** = lines that are not blank and do not start with `#` after
  whitespace (heredoc bodies count).
- **churn90** = commits touching the path in
  `git log --since='90 days ago' --no-renames origin/master` (13,003 commits,
  2026-09-20 to 2026-12-19). One commit (`5467bfffc3`) touched 339 `.sh`
  files at once; no other touched more than 55.
- **fix90** = those commits whose subject starts with `fix` or `revert` (the
  proxy for "frequently breaks").
- **sc_warn** = lines of `shellcheck -S warning -f gcc <file>` (no `-x`).
- **score** = logic x churn90 x (sc_warn + 1), the owner's formula.

Kind: `test` = under a `tests/` dir, `*.tst.sh` or `test-*.sh`; `lib` =
`*.func.sh`, `*.inc.sh`, `*.lib.sh` or under a `lib/` dir (sourced); else
`script`.

| kind | files | logic lines | > 100 logic | < 80 logic | shellcheck warnings |
|---|---|---|---|---|---|
| script | 314 | 29,108 | 83 | 215 | 140 |
| lib | 1163 | 123,555 | 370 | 664 | 45 |
| test | 1458 | 194,661 | 682 | 574 | 20 |
| all | 2935 | 347,324 | 1135 | 1453 | 205 (in 71 files) |

By sub-project (non-test / test files): orc 1182 / 1085, iac 215 / 304,
utl 55 / 34, api 8 / 28, doc 14 / 3, wui 2 / 0, cnf 0 / 2, rdb 0 / 2,
root 1 / 0.

Top 12 non-test files by score (the whole ranking is the `.tsv`):

| # | path | logic | churn90 | fix90 | sc_warn | score | triggers | verdict |
|---|---|---|---|---|---|---|---|---|
| 1 | `csi-spl-orc/src/bash/run/spl-dispatch-lease.func.sh` | 2014 | 97 | 66 | 1 | 390,716 | T1,T2eval,T2arr,T3,T4 | Perl |
| 2 | `csi-spl-orc/src/bash/run/spl-spawn-place.func.sh` | 1867 | 135 | 95 | 0 | 252,045 | T1,T2arr,T3,T4 | Perl |
| 3 | `csi-spl-iac/src/bash/run/run.sh` | 778 | 25 | 9 | 9 | 194,500 | T1,T2eval,T2arr,T4 | Bash, the loader (D3) |
| 4 | `csi-spl-orc/src/bash/run/run.sh` | 778 | 25 | 9 | 9 | 194,500 | T1,T2eval,T2arr,T4 | Bash, the loader (D3) |
| 5 | `csi-spl-iac/src/bash/run/check-pre-push.func.sh` | 1409 | 107 | 65 | 0 | 150,763 | T1,T2eval,T2arr,T3,T4 | Perl |
| 6 | `csi-spl-utl/src/bash/run/run.sh` | 778 | 18 | 6 | 9 | 140,040 | T1,T2eval,T2arr,T4 | Bash, the loader (D3) |
| 7 | `csi-spl-orc/src/bash/features/spawn-agents/lib/spool-env.inc.sh` | 771 | 59 | 25 | 2 | 136,467 | T1,T2eval,T2arr,T3,T4 | Perl |
| 8 | `csi-spl-orc/src/bash/run/spl-watchdog.func.sh` | 1596 | 83 | 56 | 0 | 132,468 | T1,T2arr,T3,T4 | Perl |
| 9 | `csi-spl-orc/src/bash/run/spl-rotate-lib.func.sh` | 1491 | 72 | 50 | 0 | 107,352 | T1,T2arr,T3,T4 | Perl |
| 10 | `csi-spl-orc/src/bash/run/spl-review-go.func.sh` | 1344 | 77 | 64 | 0 | 103,488 | T1,T2arr,T3,T4 | Perl |
| 11 | `csi-spl-orc/src/bash/features/spool-install/install.sh` | 808 | 53 | 14 | 1 | 85,648 | T1,T2eval,T2arr,T3,T4 | Perl |
| 12 | `csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-core.inc.sh` | 611 | 107 | 49 | 0 | 65,377 | T1,T4 | Perl |

Three things the numbers say:

- **shellcheck barely moves the score.** 2864 of 2935 files have 0 warnings,
  so (sc_warn + 1) is 1 almost everywhere and the score is logic x churn. The
  existing warning ratchet (`.shellcheck-warning-baseline.txt`) has done its
  job.
- **The four `run.sh` copies are byte-identical** (`cmp` of the iac, orc, utl
  and root `src/bash/run/run.sh`: no difference), 778 logic lines each.
- **Tests are the biggest share:** 194,661 of 347,324 logic lines (56 %).
  The top test by score is `csi-spl-orc/src/bash/tests/spl-spawn-queue.tst.sh`
  (3031 lines, churn 117, score 354,627).

## 2. Rules check

Counted on the comment-stripped text of each file; one column each in the
`.tsv`.

| rule (owner msg 8759a796) | how counted | non-test files (of 1477) | test files (of 1458) |
|---|---|---|---|
| `set -Eeuo pipefail` | that exact flag set | 0 | 0 |
| any `pipefail` | the word | 254 | 1420 |
| `IFS=$'\n\t'` | that literal | 0 | 0 |
| `trap ... EXIT` | `trap` and `EXIT` on one line | 68 | 760 |
| `main "$@"` | a line starting `main "$@"` | 7 | 3 |
| functions that use `local` | a `local` between a function header and the next | 6974 of 9918 functions | 2020 of 10956 |
| `jq` | calls | 337 files (218 with more than 2) | 323 (187) |
| `declare -A` / `local -A` | uses | 103 | 42 |
| `eval` | uses | 63 | 214 |
| HTTP | `curl` or `wget` calls | 141 | 138 |
| grep/sed/awk over JSON/YAML/CSV | a line with grep, sed or awk that names `.json`, `.yaml`, `.csv`, `.tsv`, `json`, `yaml` or a `"key":` | 102 | 401 |
| nested `$( $( ) )` | files with 3 or more sites | 88 | 159 |
| inline Python | the word `python` / `python3` | 355 | 341 |

Read with care:

- **Strict mode differs from the repo's own rule, by design.** The repo
  standard is `set -uo pipefail` (developer guide 2.4.3: "a function returns
  a code instead of exiting the caller's shell"). `git ls-files '*.sh' | xargs
  grep -hoE '^\s*set -[a-zA-Z]+( -o pipefail| pipefail)?'` counts 2165
  `set -uo pipefail`, 63 `set -euo pipefail`, 129 `set -e`. The `.func.sh`
  actions inherit `set -u -o pipefail` and the ERR trap from `run.sh`
  (`run.sh:855`, `:191`), which is why only 254 non-test files name
  `pipefail` themselves. The owner's `-Eeuo` + `IFS` is applied nowhere yet; decision D1 sets
  `set -Eeuo pipefail`, `IFS` (written here as `IFS=$'\n\t'`, the analysis's choice) and an `EXIT` trap on standalone scripts,
  while sourced actions keep `set -uo pipefail`.
- **Python is already the escape hatch.** 696 `.sh` files name python; 226
  non-test files carry a python heredoc or `python3 -c`
  (`git grep -lE '<<.?PY|python3? -c|python3? - ' -- '*.sh'`, tests
  excluded), and the repo tracks 136 `.py` files. 650 `.sh` files name `yq`.
- **No Python-only library is used** from any `.sh`: 0 files import
  `langgraph`, `langchain`, `anthropic`, `openai`, `google.cloud`,
  `psycopg`, `playwright`, `pandas` or `numpy` (column `py_only_lib`).
- **One shellcheck error-level finding outside the CI gate:**
  `csi-spl-utl/src/bash/run/orphan-process-reap.func.sh:287` SC2071 (`>` in
  `[[ ]]`). It compares two fixed-width `YYYYMMDDTHHMMSSZ` stamps, so the
  string compare is correct; it is reported, not changed (analysis only). It
  shows that `csi-spl-utl` is outside `_SEC_SHELLCHECK_TREES`
  (`csi-spl-iac/src/bash/run/sec-shellcheck.func.sh`).

## 3. Verdict per script

The owner's matrix, Perl first (msg f4e63d0f). Hard triggers, as measured:

| trigger | owner's words | measured as | non-test files hit |
|---|---|---|---|
| T1 | exceeds ~100 lines of logic | logic > 100 | 453 |
| T2eval | uses `eval` | `eval` > 0 | 63 |
| T2arr | nested subshells, complex arrays | `declare -A` > 0, or 3+ nested `$( $( ) )` | 167 |
| T3 | calls external HTTP APIs, parses structured payloads | `curl`/`wget` > 0, or `jq` > 2, or grep/sed/awk over JSON/YAML/CSV | 356 |
| T4 | frequently breaks in CI, agent retry loops | fix90 >= 3 | 311 |

The thresholds for "nested" (3 sites) and "frequently breaks" (3 fix
commits in 90 days) are this analysis's choice; the owner's text gives none.

Rules, in order:

1. a test file: **follows its subject's verdict** (decision D4); it stays `*.tst.sh`
   (D2) to characterize the Bash version first, then is ported alongside its
   subject when the subject is ported (Perl or Go), or stays Bash when its
   subject stays Bash (676 + 77 rows, plus the 4 `run.sh` loader rows);
2. one of the four identical `run.sh`: kept in Bash as the `./run` loader
   (decision D3);
3. no trigger and logic < 80: **Bash**;
4. no trigger and 80..100 logic: **Bash (watch)**;
5. any trigger, and a hub-HTTP / ask / desk JSON / `spool` messaging action in
   `csi-spl-orc/` (decision D5): **Go (`spool`)**;
6. any other trigger: **Perl**; **Python** only when the script needs a
   Python-only library (none today, section 2).

D5 selection rule (56 rows, 8,258 logic lines; 16 in wave 1, 40 outside wave 1):
from the 720 Perl rows (non-loader triggered non-test rows), select paths under `csi-spl-orc/` whose
basename matches `^(spl-)?asks?[-_.]` | `^spool-asks` | `^spl-owner-ask-` |
`^spl-paused-asks-` | `^spl-desk-` | `^desk-` | `^spl-fleet-desk-` |
`^spool-send` | `^(spl-)?lane-map` | `^spl-gc\.func\.sh$` | `^spl-hub-` |
`^spl-channel-`, excluding local service/container/doc-export lifecycle
matched as whole tokens `-(up|down|install-service|doctree|wsdoc|cron-lock|reconcile-cron)\b`
on the basename (so `spl-channel-move-pickup.func.sh` is included, not excluded by `up`).
`spl-desk-live-proof-render.func.sh` (renders from git, served builds and CI without a hub call), `spl-desk-waits-zero.func.sh`, and `spl-desk-lease-gate.func.sh` are kept under `Go (spool)` so the whole `spl-desk-*` family moves together under D5.

| verdict | files | logic lines |
|---|---|---|
| Perl | 664 | 111,699 |
| Go (`spool`) | 56 | 8,258 |
| Bash | 676 | 22,648 |
| Bash (watch: 80-100) | 77 | 6,946 |
| Bash, the `./run` loader | 4 | 3,112 |
| test, port with subject | 1458 | 194,661 |
| Python | 0 | 0 |

Why Perl fits every trigger here: `JSON::PP` and `HTTP::Tiny` are core and
load on the box (section 0), so the `jq` and `curl` work needs nothing new.
The gap is **YAML**: 650 files name `yq`, and Perl has no core YAML module;
decision D6 installs `YAML::XS` (`libyaml-libyaml-perl`) on every box and CI
runner.

A `*.func.sh` action that turns Perl keeps its Bash function as a stub of a
few lines (`do_x() { perl "$PROJ_PATH/src/perl/run/x.pl" "$@"; }`). The
header tags stay on it (`action-header-tags.tst.sh`, `param-required.tst.sh`),
`./run -a do_x` and every `@param` env var keep working, and the logic moves
out. That is the strangler step for the 1163 sourced files.

This does not silently replace an earlier recommendation:
`csi-spl-doc/specs/011-spool-project-refactor/rust-candidates-analysis.md`
(v1.0) put the actions that speak hub HTTP, signing or ask/desk JSON
(`spool-send.sh`, lane-map, asks, desk-reply, gc) into the Go `spool`
binary, and Rust only into stateless guards. Decision D5 settles it in favour of the Go `spool` binary for those 56 rows.

## 4. First wave

The top 10 % of the 1477 non-test files by score: **148 files**, 59,039 of
152,663 non-test logic lines (39 %) and 89.5 % of the total non-test score
(lowest score in the wave: 1,740). 128 are Perl, 16 are Go (`spool`, D5), and 4 are the `run.sh` loader
copies (D3). The 16 wave-1 Go (`spool`) rows are `spl-desk-reply.func.sh`,
`spl-lane-map.func.sh`, `spool-send.sh`, `spl-gc.func.sh`,
`spl-asks-tick.func.sh`, `spl-channel-workspace-move.func.sh`,
`spl-desk-move.func.sh`, `spl-desk-welcome.func.sh`, `spl-asks-open.func.sh`,
`spl-desk-issue.func.sh`, `spl-desk-check.func.sh`, `spl-desk-pin.func.sh`,
`spl-channel-agent-add-op.func.sh`, `spl-desk-rebox.func.sh`,
`spl-desk-post.func.sh`, and `spl-desk-poll-ack.func.sh`. Column `wave1 = 1` in the `.tsv`; for each wave row it also holds
the contract columns:

- `entry`: the `./run -a do_*` actions the file defines (`^do_x()`), or its
  path when it is run directly, or `sourced: <file>`;
- `params`: its `@param` env vars (first 8);
- `exit_codes`: every `exit N` / `return N` literal in it;
- `callers`, `ci_callers`, `test_callers`: tracked files (not `.md`) that
  name its basename or one of its actions (a substring match, so an upper
  bound).

The top 10 without the loader copies (rows 3, 4 and 6 are kept, not ported):

| # | file | entrypoint | args / env | stdout / stderr | exit codes | callers (all / CI / tests) | characterization first |
|---|---|---|---|---|---|---|---|
| 1 | `spl-dispatch-lease.func.sh` | `./run -a do_spl_dispatch_lease` | `LEASE_CMD` (show, renew, watch, ensure, stop), 36 `@param` vars | `do_log` lines; `LEASE_CMD=show` prints the holder | 0, 1, 2 | 88 / 0 / 48 | one case per `LEASE_CMD` verb on a throwaway `SPOOL_ROOT`: stdout of `show`, the lease file after `renew`, the exit code of a refused take |
| 2 | `spl-spawn-place.func.sh` | `./run -a do_spl_spawn_place` | `SPAWN_PLACE_*`, `SPAWN_AFTER_*`, `ASKS_FLEET` | `do_log` lines; placement rows | 0, 1, 2, 3, 5, 8, 10, 11, 13 | 52 / 0 / 30 | one case per exit code (9), the placed row for a fixed queue; 147 `jq` calls: assert the JSON it writes |
| 5 | `check-pre-push.func.sh` | `./run -a do_check_pre_push` | `PRE_PUSH_*`, `PART` | the gate summary on stdout, the part logs | 0, 1, 2, 3 | 101 / 1 / 69 | the plan for a fixed touched-file list, the summary line and the exit code per tier |
| 7 | `spool-env.inc.sh` | sourced by every spool script | `SPOOL_*` | none of its own | 0, 1, 2, 3, 9, 96 | 282 / 0 / 81 | the env it exports for a fixed root, and the 96 refusal under `SPOOL_TEST=1` on the live root |
| 8 | `spl-watchdog.func.sh` | `./run -a do_spl_watchdog` | `WD_*`, `DRY_RUN`, `RESTART_MAX_PER_HOUR` | `do_log` lines, the tick log | 0, 1, 2 | 43 / 0 / 30 | a dry-run tick over a fixture `/proc` and a tmux stub: the decision lines and the restart count |
| 9 | `spl-rotate-lib.func.sh` | sourced by the rotate actions | the caller's | none of its own | 0, 1, 2, 3, 4, 124 | 36 / 0 / 21 | its functions one by one (`spl_rotate_age` and the rest): stdout for a fixture pid table |
| 10 | `spl-review-go.func.sh` | `./run -a do_spl_review_go` | `REVIEW_GO_*`, `REVIEW_DEPTH_*`, `DRY_RUN` | `do_log` lines; the GO or refusal line | 18 distinct (0..18 except 6) | 13 / 0 / 7 | one case per refusal code: the line and the code |

Next in the wave: `spool-install/install.sh`, `spawn-core.inc.sh`, the root
`src/bash/run/run.sh` (the fourth loader copy), `spawn-window.sh`,
`spl-cloud-cnf.func.sh`, `spl-dispatch-rotate.func.sh`, and on (the `.tsv`).

For every wave row the existing `*.tst.sh` suites that already call it
(`test_callers`) run unchanged and must stay green during the port, and under
D4 each subject's own `*.tst.sh` test file is then ported with its subject. The
new characterization suite (`*.tst.sh`, D2) pins what they do not: every exit
code in `exit_codes`, the exact stdout of the read verbs, and stderr. A port
lands only when both stay green on the ported version (section 6).

## 5. Gates

What runs for shell today (`csi-spl-doc/doc/md/pre-push-gate.md`,
`csi-spl-iac/src/bash/run/check-pre-push-lint.func.sh`):

| part | what | where |
|---|---|---|
| `lint-syntax-bash` | `bash -n` on touched shell files | hook |
| `lint-shellcheck` | `do_sec_shellcheck`: error-level gate plus the warning ratchet `.shellcheck-warning-baseline.txt`, over the iac, orc, cnf, api and wui bash trees (not utl, not the root `src/`) | hook (touched files) and `.github/workflows/67_shellcheck.yml` |
| `lint-sigpipe` | no early-exit consumer under pipefail | hook |
| `lint-py-heredoc` | python heredocs in `.sh` compile | hook |
| `lint-tmp-path` | no fixed `/tmp/<name>` in tests | hook |
| `lint-new-sh-cap` | a NEW non-test `.sh` holds at most 100 logic lines, counted as in section 1 (D7, SPL-9759, `check-new-sh-cap.func.sh`). New = added since the merge-base, not a rename and not an old file put back unchanged; the merge-base is the baseline, so there is no list of old files | hook, and CI 10 (`new-sh-cap`) |
| `bash-cleancode.tst.sh` | a function is at most 75 lines (`MAX_LINES=75`, the `LONG` list only shrinks) | iac suite |
| `action-header-tags.tst.sh`, `param-required.tst.sh` | header tags and the `(required)` form | iac suite |

Not present: `shfmt` (no config and no tool; refactor round 5 plan:
"one format wave over every live lane's files"), `perlcritic` (not installed).

Proposed (each a lint part on touched files plus a baseline that only
shrinks, the pattern the repo already uses; none is built by this lane):

1. **shellcheck:** add `csi-spl-utl/src/bash` and the root `src/bash` to
   `_SEC_SHELLCHECK_TREES`; keep the error gate and the warning ratchet, and
   hold a NEW `.sh` to zero findings at `-S warning`.
2. **shfmt -d:** a part `lint-shfmt` on touched `.sh` only, `shfmt -i 2 -ci`;
   no repo-wide format wave (it would collide with every live lane).
3. **characterization suites (`*.tst.sh`, D2):** written in the repo's
   `*.tst.sh` style in `<module>/src/bash/tests/`, run by the existing module
   test runner (`run-all-tests.sh` / push gate); no `.bats` and no `bats-core`.
4. **Perl and Go (`spool`):** for every Perl-ported script, `perl -c`,
   `perlcritic --severity 4` (with `use strict; use warnings;`) and its
   characterization suite; `perlcritic` and `YAML::XS` (`libyaml-libyaml-perl`,
   D6) are installed through `do_box_pkg_install` and CI setup. For every Go
   `spool` port (D5), `go test ./...` and its `*.tst.sh` characterization
   suite.

Strict mode for what stays in Bash (decision D1): standalone scripts use
`set -Eeuo pipefail`, `IFS` (written here as `IFS=$'\n\t'`, the analysis's choice) and an `EXIT` trap; sourced actions keep
`set -uo pipefail`.

## 6. How the next refactor rounds use it

Owner msg 4a37fa24: these rules drive the next rounds. A round planner takes
the next rows of `wave1 = 1` in score order, skips rows a live lane holds
(`lane-map.sh --check`), and copies this row template into the round plan
(the columns of the existing round plans, plus the port columns):

| # | script | score (logic x churn90 x (sc_warn+1)) | triggers | target | CLI contract kept | callers (`git grep -l <basename or action>`, n) | characterization suite (written and green BEFORE the port) | port gate | subject test (ported with subject, D4) | box | vendor | kind | batch |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 01 `refactor(rNN-01-<module>-<lang>-<stem>)` | `<path>` | `<n>` on `<sha>` | `T1,T3,...` | Perl or Go (`spool`, D5) (Python only with the library named) | entry `./run -a do_x`; env `<@param list>`; stdout `<what>`; stderr `do_log`; exits `<codes>` | `<n>` (CI `<n>`, tests `<n>`) | `<module>/src/bash/tests/<stem>.tst.sh` (repo `*.tst.sh` style only, D2; no `.bats`): one case per exit code and per read verb; red control: a case fails on a planted change of one output line | Perl: `perl -c`, `perlcritic -4`; Go `spool`: `go test ./...`; plus `<stem>.tst.sh` and existing `*.tst.sh` green on the ported version; Bash stub keeps its header tags | `<module>/src/bash/tests/<subject>.tst.sh` ported with its subject (D4) | | claude | complex_coding | |

Three steps per script, in this order, each its own push (with the subject
test port folded into `(b)` when small): (a) the characterization suite in
`*.tst.sh` against the Bash version (`test(...)`, D2), (b) the port behind
the same entrypoint (`refactor(...)`, Perl or Go `spool` per D5), (c) port the
subject's `*.tst.sh` test file with it (D4). Re-measure the score on the
round's base sha (6.4); a port that lands drops its row.

### 6.1 Order inside the wave

1. `Spl::Log` and `Spl::Util` (section 0) first, with their own tests, and
   `YAML::XS` (`libyaml-libyaml-perl`, D6) installed on every box and CI runner;
   every Perl port uses them.
2. Go `spool` subcommands (`spool send`, `spool lane map`, `spool gc`,
   `spool ask`, `spool desk ...`, `spool hub ...`, `spool channel ...`) for the
   56 D5 rows (16 in wave 1) land in `csi-spl-api/src/go/spool-hub-api` with
   `go test` before their Bash wrappers become thin stubs.
3. Leaf libraries before the actions that source them (e.g.
   `spl-rotate-lib.func.sh` before the rotate actions).
4. The four `run.sh` copies: one shared copy, not ported (decision D3).
5. Each ported subject carries its own `*.tst.sh` test file port with it (D4)
   after the `*.tst.sh` characterization (D2) is green.

### 6.2 What a port must not change

The entrypoint, every `@param` env var and flag, stdout byte for byte, the
exit codes, and the files it writes. The callers (CI YAML, hooks, cron
lines, other agents' commands) change nothing.

### 6.3 Owner decisions

Answered by HUM-10 in t1 `61260ef8` on `2026-12-19 10:47Z` (msg
`beb7a309-1a02-4aa2-8d8d-2f7b9439bd4f`) to poll `2f33b041` (`c-003`, 02:37Z):

- **D1:** `A` — `set -Eeuo pipefail`, `IFS` and an `EXIT` trap on standalone
  scripts; sourced actions keep `set -uo pipefail`.
- **D2:** `B` — the repo's `*.tst.sh` style only (no `bats-core`, no `.bats`).
- **D3:** `A` — Keep in Bash, fold the 4 copies into 1.
- **D4:** `B` — Port them with their subjects (a test follows its subject's
  verdict: ported when its subject is Perl or Go, kept in Bash when its subject
  stays Bash).
- **D5:** `B` — The Go `spool` binary (hub-HTTP / ask / desk JSON actions go to
  `spool`, not Perl).
- **D6:** `A` — Install `YAML::XS` on every box and CI runner.
- **D7:** `A` — 100 logic lines (new-`.sh` cap).

### 6.4 Re-measuring

The measurement is a read-only pass: `git ls-files '*.sh'`, the comment
strip, `git log --since='90 days ago' --no-renames --name-only`, and
`shellcheck -S warning -f gcc` per file (14 in parallel: 75 s for 2935
files). It is not a `./run` action yet; the round that needs it again turns
it into one (`do_spl_sh_refactor_score`) with its test, per the repo rule
that nothing runs ad hoc.
