# Gate and CI test time measurement — top 3 savings (2026-12-22)

Part of [spec 206](spec.md), delivery throughput (Epic **SPL-2398**, issue **SPL-9082**,
discussion `/t/db3b180a-1584-4145-973a-a7c416fc9900`). Measure-first audit per
[lesson-speed-up-measure-first.md](../../doc/md/lesson-speed-up-measure-first.md):
no gate, test, or slot code was modified.

## 1. Measurement scope and tree

- **Tree / SHA**: `d91acc4e809c60ad3ccd15dede9b3069355f7434` (`origin/master` on `2026-12-22`).
- **Pre-push gate log (local box)**: `~/.cache/csi-spl/pre-push.log`
  (`673,485` lines from `2026-09-30T12:00:46Z` to `2026-12-22T17:55:43Z`;
  last 7 days `>= 2026-12-15`: `74,347` lines; last 3 days `>= 2026-12-20`
  post-`SPL-8313`/`SPL-8572` baseline).
- **Delivery throughput report (local box)**: `cd csi-spl-orc && env SPOOL_ROOT=/var/spool-hub ./run -a do_report_delivery_throughput`
  (`2026-12-15T17:57:39Z..2026-12-22T17:57:39Z`, `n=186` lanes, `runs=1788`,
  `slot_wait_h=20.75`).
- **CI gate (`10_ci-quality.yml` on `master`)**:
  - `cd csi-spl-iac && CI_GATE_RUNS=100 CI_GATE_SIGNATURES=1 ./run -a do_report_ci_gate`:
    last 100 runs (`2026-12-21T12:45:02Z..2026-12-22T17:49:36Z`): `56` success,
    `31` cancelled (`0` jobs started, replaced in pending queue), `12` failure,
    `1` running.
  - `gh run list --repo csitea/csi-spl --workflow 10_ci-quality.yml --branch master --limit 30`
    + `gh api repos/csitea/csi-spl/actions/runs/<id>/jobs?per_page=100` across
    the last `n=15` completed (`success`/`failure`) runs.
- **Limitation (peer boxes)**: the two peer boxes were not directly SSH-reachable
  from the local box (`ssh: Could not resolve peer hostnames`), so box-local
  `pre-push.log` and `slot-wait` numbers reflect the local box only; GitHub Actions
  numbers reflect the whole repo.

## 2. Where the wall time goes

### 2.1 Local pre-push gate (the local box, `~/.cache/csi-spl/pre-push.log`)

Last 7 days (`2026-12-15..2026-12-22`, `74,347` lines) and last 3 days (`2026-12-20..2026-12-22`):

| Part | 7d total | 7d `n` | 7d med / p95 | 3d total | 3d `n` | 3d med / p95 | 7d `slot-wait` |
|---|---|---|---|---|---|---|---|
| `orc` | `86.21h` | `515` | `371s` / `2756s` | `16.49h` | `128` | `435s` / `1729s` | `9.68h` (`n=100`) |
| `orc-features` | `38.16h` | `338` | `347s` / `881s` | `9.03h` | `85` | `365s` / `607s` | `7.66h` (`n=59`) |
| `api` | `17.06h` | `84` | `349s` / `2198s` | `7.61h` | `40` | `349s` / `2198s` | `0.86h` (`n=20`) |
| `iac` | `7.93h` | `97` | `262s` / `551s` | `1.00h` | `14` | `268s` / `352s` | `3.45h` (`n=37`) |
| `wui-e2e` | `4.36h` | `43` | `405s` / `617s` | `2.84h` | `27` | `408s` / `520s` | `0.11h` (`n=5`) |
| `lint-gosec` | `2.64h` | `27` | `299s` / `540s` | `1.27h` | `13` | `284s` / `540s` | `0.25h` (`n=8`) |
| `wui` | `2.30h` | `127` | `83s` / `154s` | `0.66h` | `31` | `84s` / `117s` | `2.18h` (`n=30`) |
| `iac-cross` | `2.12h` | `702` | `4s` / `64s` | `0.37h` | `217` | `3s` / `13s` | `0.50h` (`n=28`) |

Total `slot-wait` on the local box over the 7-day window: **`25.03h`** across `n=288`
waits (median `111s`, p95 `1191s`, max `3602s`), with `orc` + `orc-features`
accounting for **`17.34h` (69.3%)**.

### 2.2 CI gate (`10_ci-quality.yml`, `n=15` completed runs)

| CI job | `n` | Total runner-min | Median | Max |
|---|---|---|---|---|
| `hub: gofmt, go vet, go test, smoke, GCS gate` | `14` | `214.1m` | `14.9m` | `18.0m` |
| `hub: Postgres gate, pg coverage floor` | `14` | `185.7m` | `13.6m` | `15.4m` |
| `orc: hermetic action tests 1/4..4/4` (4 shards) | `7` | `573.1m` | `14.4m..24.5m` | `29.9m` |
| `orc: feature tests (spawn-agents, graft, mcp-bot, ...)` | `14` | `142.6m` | `9.9m` | `12.0m` |
| `wui: browser e2e (mock, generated) 1/8..8/8` (8 shards) | `6` | `1033.6m` | `20.0m..23.4m` | `25.1m` |
| `iac: tfvars parity, step contracts, terraform validate` | `14` | `79.9m` | `5.1m` | `7.3m` |

## 3. Ranked top 3 savings

### Rank 1 (SPL-9086) — Eliminate `orc` + `orc-features` `review`->`master` double-gating and split top heavy `orc` tests

- **Estimated saving**: **~480–600 min/day (8–10h/day)** on the local box local gates, and
  **~12–15 min per affected land** (`6.2m` `orc` + `5.8m` `orc-features` + `~2m`
  slot-wait).
- **Evidence (`n`, SHA, command)**:
  - Over 7 days (`2026-12-15..2026-12-22`, `n=515` `orc` runs and `n=338`
    `orc-features` runs on the local box), `orc` spent `51.56h` (`n=240`) on `ref=review`
    and `28.65h` (`n=265`) on `ref=master`; `orc-features` spent `17.66h`
    (`n=151`) on `ref=review` and `17.69h` (`n=162`) on `ref=master`, plus
    `17.34h` combined `slot-wait`.
  - In the last 3 days (`2026-12-20..2026-12-22`), `orc` (`16.49h`, `n=128`,
    med `435s`) + `orc-features` (`9.03h`, `n=85`, med `365s`) still consumed
    `8.51h/day` + `0.60h/day` `slot-wait`.
  - `orc-shard-weights.txt` on `d91acc4e809c60ad3ccd15dede9b3069355f7434` shows
    the top 5 tests alone take `228s–324s` each (`spl-lane-mix.tst.sh` `324s`,
    `fleet-lease.tst.sh` `308s`, `spl-spawn-queue.tst.sh` `246s`,
    `doctree-export-md.tst.sh` `234s`, `wd-situations.tst.sh` `228s`).
  - Command: `awk '$3=="PART" && ($4=="orc" || $4=="orc-features") && $1>="2026-12-15"' ~/.cache/csi-spl/pre-push.log | wc -l`
    and `sort -k2 -nr csi-spl-orc/src/bash/tests/orc-shard-weights.txt | head -n 5`.
- **Lever**: Reuse `review` green verdicts for `orc`/`orc-features` across
  path-disjoint rebases (extending `SPL-9020` verdict reuse beyond non-ff
  retries) or keep `orc`/`orc-features` out of `PRE_PUSH_REVIEW_PARTS=all`, and
  split the top 5 `orc` tests / relax the 1-per-box `orc-features.lock` where
  tests are isolated.

### Rank 2 (SPL-9084) — Narrow CI `wui: browser e2e` 8-shard full runs on non-WUI / `cnf` pushes

- **Estimated saving**: **~22 min CI critical-path wall time** and **~150+
  runner-min per avoided full 8-shard run** (**~300–600 runner-min/day** at
  current push rate).
- **Evidence (`n`, SHA, command)**:
  - Across `n=15` completed `10_ci-quality.yml` runs on `master` (sampled from
    the last 30 runs up to `d91acc4e809c60ad3ccd15dede9b3069355f7434`), `wui:
    browser e2e (mock, generated) 1/8..8/8` ran in `n=6` runs (`40%`), taking
    `20.0m–23.4m` median per shard (`1033.6m` total across the 6 runs =
    `~172.3 runner-min` per run) and `25.1m` max wall time.
  - As documented in [pre-push-gate.md](../../doc/md/pre-push-gate.md)
    (`_ppe_ci_kind`), pushes touching `csi-spl-cnf`, shared libs, or
    `.github/` trigger all 8 full e2e shards instead of mapped shards.
  - Command: `gh run list --repo csitea/csi-spl --workflow 10_ci-quality.yml --branch master --limit 30 --json databaseId,conclusion,headSha`.
- **Lever**: Exclude non-WUI `cnf`/`.github/` changes from triggering the full
  8-shard `wui: browser e2e` suite (use mapped or unit-reader checks instead,
  leaving the full 8-shard sweep to the 3h scheduled run) and cache the mock
  Nuxt generate bundle across CI runs.
- **Outcome (SPL-9084, lane c-042)**: re-measured on `origin/master`
  `31a7ed046`: of the `n=60` newest completed master push runs of wf 10
  (2026-12-22, `gh api .../workflows/10_ci-quality.yml/runs?branch=master&event=push&status=completed&per_page=60`,
  then each run's jobs and its `wui: e2e plan` log), 12 ran the full 8
  shards (median 168.5 runner-min each); 4 of the 12 only because "no
  changed file maps to an e2e file" (orc/api/iac code, shared libs,
  `go.mod`, spec and doc `.md`: 678.2 runner-min, 23.5..25.1 min max shard
  wall). The other 8 changed a WUI input (6 `e2e-shard-weights.txt`, 1
  `main.css`, 1 `help-md`) and keep the full suite. The rule and the files
  that still force the full run: [pre-push-gate.md](../../doc/md/pre-push-gate.md)
  "No e2e file". Replayed through the new `_ppe_ci_plan`, each of the 4
  plans 1 shard (5 roadmap e2e files, 84 of 9332 CI s) instead of 8. A
  push of only non-WUI paths (cnf env yaml, `.github/` other than wf 10)
  plans `files=-`: one green job with every step skipped but one; none of
  the 13 of the 60 that ran e2e was such a push, so that saving is not
  counted here. The bundle
  cache (lever 2) was not built: not measured.

### Rank 3 (SPL-9085) — Cache `lint-gosec` per package and scope `api` / `hub` CI runs

- **Estimated saving**: **~4.5 min per `lint-gosec` run (~20–25 min/day)** on
  the local box, plus **~5–10 min per `api` land (~60–100 min/day on the local box)** and
  **~14–28 runner-min per non-store CI run**.
- **Evidence (`n`, SHA, command)**:
  - On the local box over the last 3 days (`2026-12-20..2026-12-22`), `lint-gosec` ran
    `n=13` times (`1.27h`, median `284s`, p95 `540s`) with **`PASS-cached=0`**
    (every `tier=full` run re-compiled the G404 control module and re-scanned
    packages); over 7 days, `n=27` runs (`2.64h`, median `299s`).
  - `api` consumed `17.06h` over 7 days (`n=84`, median `349s`, p95 `2198s`) and
    `7.61h` over the last 3 days (`n=40`, median `349s`).
  - In CI (`10_ci-quality.yml`, `n=15` completed runs), `hub: gofmt, go vet, go
    test, smoke, GCS gate` (`14.9m` median) and `hub: Postgres gate, pg
    coverage floor` (`13.6m` median) ran in `n=14` (`93%`) of runs.
  - Command: `grep 'PART lint-gosec ' ~/.cache/csi-spl/pre-push.log | tail -n 20`
    and `grep 'PART api ' ~/.cache/csi-spl/pre-push.log | tail -n 20`.
- **Lever**: Cache `lint-gosec` verdicts per `(package tree hash, .gosec-baseline.txt, gosec version)`
  and skip the G404 control-module compile once verified for the installed
  `gosec` binary; scope `hub: Postgres gate` in CI to pushes touching `store`,
  `auth`, or `csi-spl-rdb` (matching local `PRE_PUSH_TIER=auto`).
- **Outcome (SPL-9085, lane c-185)**, re-measured on `origin/master`
  `76124c21a7`:
  - **CI hub Postgres gate**: of the 200 newest completed master runs of wf 10
    (2026-12-20T12:45Z..12-23, the 140 not cancelled, each run's jobs via
    `gh api`), `hub-pg` ran on `n=106` push runs with an older green `hub-pg`
    run listed (1428 job-min). Replayed through the new rule
    (`ci-hub-pg-need.sh`, which reuses `_pp_tier_auto`), 77 of the 106 touch
    no store, auth or rdb path nor the gate's own inputs since that green
    run: 1009 job-min not run. The cost: 3 of the 120 finished push runs that
    skipped the hub part would now run it (~50 runner-min), because a run
    that skips `hub-pg` no longer moves `classify`'s hub base. 6 of the 13
    `hub-pg` reds fell in the skipped ranges: 4 fail-fast stops for orc/iac
    reds, 2 store timing tests on ranges with no store change.
  - **`lint-gosec`**: on the local box since 2026-12-16 it ran `n=25` times
    (2.41 h, median 292 s, `PASS-cached` 3). The new per-package cache,
    replayed over those 25 heads, scans 396 of 1675 package scans (24 %);
    the usual rescan is a store change, which re-scans store and its 10
    importers. Measured (nice 19, load ~10, `n=1` each): the whole module
    464 s, its 67-package list 434 s (the same 0 findings), the 11 packages
    of a store change 381 s, one leaf package 1 s, a full cache hit no scan.
    So the time saving is small on a store change (~15 %) and nearly all of
    it on a run that touches only leaf packages (3 of the 25). The G404
    control costs 0.12 s a run: caching it saves nothing measurable.
