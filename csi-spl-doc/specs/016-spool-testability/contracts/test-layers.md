# Contract: test layers (what proves what, and where it runs)

**Feature**: `016-spool-testability` · **Spec**: `../spec.md`
**Pipeline YAML**: 008 `contracts/pipeline.md` (jobs, triggers). This file is the **coverage map**.

## 1. Layers

| Layer | Command | Proves | Must not skip-pass in CI |
|---|---|---|---|
| A. Go unit | `cd csi-spl-api/src/go/spool-hub-api && go test ./...` | packages, Memory store, fake IdP, billing map, MCP, msg schema | no skip path |
| B. Hub Postgres | `bash csi-spl-api/src/bash/tests/hub-pg.tst.sh` | migrate, store/hub/auth vs Postgres, `hub-e2e.tst.sh` two-box binary | skip → CI fail (008 FR-P03) |
| C. Fake GCS | `bash csi-spl-api/src/bash/tests/hub-gcs.tst.sh` | `internal/blob` | skip → CI fail |
| D. Local CLI | `bash csi-spl-api/src/bash/tests/spool-smoke.tst.sh` | 002 unsigned send/recv/files/mcp | no skip |
| E. WUI unit | `cd csi-spl-wui && pnpm run test:unit` | view-v1 client, avatars, live-ws fakes, auth-client | empty dir → fail |
| F. WUI typecheck | `pnpm run typecheck` | TS | no skip |
| G. WUI browser | `pnpm run test:e2e` (`run-e2e-tests.mjs`: every `tests/e2e/*.test.mjs`, minus the files `tests/e2e/ci-skip.txt` names with a reason); one file: `pnpm test:e2e <name>` | no-x-scroll at 390×844 / 1280×800; viewport must apply or the harness fails (`harness: viewport not applied`) | in CI (`wui-e2e`, 016 T021, widened by later jobs). Missing Chrome fails the job. |
| H. WUI live | `HUB_URL=… pnpm run test:live`; against a throwaway hub: `bash csi-spl-api/src/bash/hub-live-stack.sh pnpm -C csi-spl-wui run test:live` | two sockets vs a real hub | local unset `HUB_URL` exits 0. `CI=1` with `HUB_URL` unset exits 1 (T006). **CI** — wf 10 job `hub-live` (SPL-2167): temp Postgres + migrated hub in the runner; a stack that does not come up is exit 70 |
| I. IAC bash | `bash csi-spl-iac/src/bash/tests/run-all-tests.sh` | tfvars parity, 025/028/030/031/017/019/120, hygiene, no keys in tf | missing terraform = FAIL unless `SPL_TF_ALLOW_SKIP=1` |
| J. ORC bash | `bash csi-spl-orc/src/bash/tests/run-all-tests.sh` | lde stack, tenant-create, wui-actions, deploy-check, DNS helpers | skip → CI fail; needs a cached `postgres:16-alpine` + the `<ORG>/<ORG>-<APP>` checkout layout |
| K. CNF | `bash csi-spl-cnf/src/bash/tests/conf-validator-exit-codes.tst.sh` | validator 0/1/2; refuses to skip | in CI (`cnf-suite`); no skip path |
| L. Spawn-agents | `csi-spl-orc/src/bash/features/run-ci-tests.sh` (every `features/*/tests/test-*.sh`) | private tmux server, throwaway spool root | **CI** — wf 10 job `orc-features` |
| M. Hygiene sweep | `10_ci-quality.yml` `distribution-hygiene` | no personal names / hosts in the tree | a clean grep is a pass (008 FR-P07) |

## 2. CI today (`10_ci-quality.yml`)

Runs **A–F** (via hub-suite + wui-suite), **G** (`wui-e2e`: generate mock tenant, serve `.output/public`, then the scripts in row G), **I** (`iac-suite`), **J** (`orc-suite`, all files; checked out as `csi/csi-spl`), **K** (`cnf-suite`), **H** (`hub-live`, SPL-2167), **L** (`orc-features`) and **M**. In I and J a `SKIP:` line fails the job and gcloud/gsutil/bq are traps (any call fails the job).

Row L's private tmux server never outlives its test (SPL-8466): `t_sandbox` (`spawn-agents/tests/lib.inc.sh`) chains `t_cleanup` after any EXIT trap the test sets in the shell that ran it (a subshell's trap stays its own), so a normal exit, TERM, INT or HUP stops the server and every process its panes started, by pid; a SIGKILLed test's server is ended by its own home pane (SPL-8400). `spawn-agents/tests/test-fixture-reap.sh` proves it. A leftover the orphan advisory (`do_fleet_orphan_process_reap`) still finds under a test socket (`/tmp/ppf.*/…/tmux.sock`) or with `SPOOL_TEST=1` is reported as `kind=test-fixture`, not as a lane runner.

`20_hub-build-deploy.yml` `test` job = A–D again. `30_wui-build-deploy.yml` `test` job = E–F again. Browser e2e is the `10` `wui-e2e` job, not `30`.

## 3. Dual-driver rule (store)

`internal/store` tests call `drivers(t)`: Memory always; Postgres only when `$SPOOL_TEST_PG_DSN` is set. `hub-pg.tst.sh` uses **one database per package** (`store`, `hub`, `auth`) so `Sweep` in store cannot purge hub rows (comment in `hub-pg.tst.sh`, CI 35436333578). Inside a package, each sequential `store` and `hub` group (`store-pg-groups.inc.sh`, `hub-pg-groups.inc.sh`) runs on its **own freshly migrated database** (`spool_hub_store_<g>`, `spool_hub_hub_<g>`; SPL-5654): no group starts on the rows or sequences an earlier group left (T1/S1 in `csi-spl-doc/doc/md/ci-failures-50-2026-11-15.md`). Each group line prints the seconds its database took. New store tests MUST use `drivers(t)`, not Memory only.

## 4. Skip policy

| Suite | Local missing dep | CI |
|---|---|---|
| hub-pg / hub-gcs | exit 0 skip | **red** if the skip line appears |
| iac tf validate | FAIL, or PARTIAL if `SPL_TF_ALLOW_SKIP=1` | runs without that env; `SKIP:`/`PARTIAL:` → red |
| live-interop | exit 0 when `CI` is unset | fail-closed when `CI` is set (T006); wf 10 `hub-live` runs it against a throwaway hub (SPL-2167) |
| spawn-agents | local + CI | wf 10 `orc-features` |

<!-- version: 0.2.5 · updated: 2026-10-17 · last-edit: 2026-10-17T15:30:00Z -->
