# Hub deploy: dev before the suite, prd behind it (SPL-8320)

Part of [spec 206](spec.md), delivery throughput. Epic SPL-2398, issue
SPL-8320, lane c-677. Workflow: `.github/workflows/20_hub-build-deploy.yml`.

## 1. Today (measured before the change)

Workflow 20 ran the hub suite (`test`, legs `plain` and `pg`) before the one
`deploy` matrix job (dev and prd). The land gate and wf 10 had already run
the same suite on that sha. Its wf 10 verdict reuse looks once and finds wf
10 not yet done.

Measured on the last 30 wf 20 push runs (49575986329..50047274108,
2026-12-15..17). Land is the run's `created_at`; each time is a job's
`completed_at` minus that:

| | value |
|---|---|
| wf 10 verdict reused | 0 of 60 legs |
| prebuild (image built and pushed) done | median 7.1 min (5.8..9.0) |
| both suite legs done | median 26.1 min |
| runs that rolled (mint and roll ran) | 7 of 30: 10 held by the 2 h hold (SPL-5641), 10 stood down because the env already served a later head, 3 had a red suite |
| land -> dev deployed, rolled runs | median 25.0 min (23.1..33.1) |
| land -> prd deployed, rolled runs | median 31.1 min (28.7..38.6) |

## 2. The change

- `deploy` is the **dev** job: it needs `prepare-deploy` and `prebuild`, not
  `test`. dev rolls as soon as the image is built.
- `deploy-prd` is the **prd** job: it needs `test`, with both legs green, as
  before. prd never ships a red tree.
- Both jobs have the same body, step for step. `deploy-overlap-gate.tst.sh`
  fails when they differ in anything but `needs`, `if` and the env. Edit both.
- The post-deploy dev checks (`invite-e2e`, `evlog-new-groups`) follow the
  dev deploy. `invite-e2e-prd` follows `deploy-prd`. `verify` (dev and prd)
  waits for both. A job that this run does not target is skipped, and
  `verify` counts a skipped job as done.
- **The prd hold**: the prd leg also holds while dev's served build is
  younger than the 2 h window (dev equals or leads prd). Now that dev rolls
  this commit about 15 min before prd, that hold would stop every prd leg.
  So the prd leg ignores dev's hold when dev already serves this commit or a
  later one (`git merge-base --is-ancestor <sha> <dev served>`). A fresh dev
  build that does not contain this commit still holds prd. The 2 h hold itself
  is unchanged.
- Unchanged: the forward guard, the mint, wf 21's catch-up, `pdf-image`
  (behind the suite).

## 3. Tests

- `csi-spl-iac/src/bash/tests/deploy-overlap-gate.tst.sh`: dev does not need
  test, prd does, the bodies are equal. Controls: an ungated prd job, a dev
  job behind the suite again, and a prd body that drifts are each reported.
- `csi-spl-orc/src/bash/tests/hub-deploy-coalesce.tst.sh` section 2d runs
  the prd leg's real guard step against a stub curl:
  - dev serving this commit or a later one does not hold prd;
  - a fresh dev build without this commit holds prd (control);
  - an unknown dev commit holds prd (control).

## 4. Measure after

Land -> dev deployed and land -> prd deployed for the next 10 hub pushes that
roll, by the same job-time method as section 1.
