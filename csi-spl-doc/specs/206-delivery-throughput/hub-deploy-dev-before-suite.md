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
- **dev equals or leads prd**: on a guarded run (a push, or a dispatch with
  `environment=all`, as wf 21 sends) the prd leg rolls only a commit whose hub
  inputs dev already serves (`hub-deploy-guard.sh carries <dev served> <sha>`:
  dev on this commit, a later one, or an older one with the same hub inputs).
  Otherwise prd stands down, whatever the age of dev's build: dev held by its
  own hold, dev's roll failed, or dev's `/version` unreadable (an empty dev
  host in the cnf reads as unreadable). dev now runs
  about 20 min before prd's guard, so a hold that has ended by then would
  otherwise let prd roll, with its migrations, a commit dev does not serve
  (R7 W1 on b01f1391b9). wf 21's catch-up then dispatches trunk head on both,
  dev first. A dispatch naming one env is not guarded.
- `deploy-prd` also needs `deploy` and does not run when the dev leg failed
  (its roll or its verify); a skipped dev leg (a one-env prd dispatch) does
  not stop it.
- prd's own hold applies as before. dev's hold no longer counts for prd
  once dev serves this commit, so a fresh dev roll of this commit does not
  hold prd. SPL-8320 left the window at 2 h; SPL-8332 then set it to 30 min
  on dev and prd (`HUB_DEPLOY_COALESCE_MIN`, default 30; owner poll
  2af2880c, msg a276139c).
- `do_check_deploy_lag` reads the same rule: on prd it counts dev's hold only
  while dev lacks the commit under test. With dev already on it and prd not
  rolled (red suite, failed or cancelled prd leg), prd reads `lagging`, so wf
  21 re-dispatches, instead of `pending held_by=dev` until dev's hold ends.
- Unchanged: the forward guard, the mint, wf 21's catch-up, `pdf-image`
  (behind the suite).

### 2.1 A red commit on dev delays its own fix

dev now rolls a commit before its suite ends. When the suite then fails, dev
serves that red commit and its build starts dev's 30 min hold. The fix landed
after it is held on dev until that hold ends, and prd waits for dev. In the
29 finished push runs read for the review, 3 had a red suite.

The way out is an operator dispatch naming one env, which is never held:
`gh workflow run 20_hub-build-deploy.yml --ref master -f environment=dev`,
then the same with `environment=prd` once dev serves the fix.

## 3. Tests

- `csi-spl-iac/src/bash/tests/deploy-overlap-gate.tst.sh`: dev does not need
  test; prd needs test and a dev leg that did not fail; the bodies are equal.
  Controls: an ungated prd job, a prd job that ignores a failed dev leg, a dev
  job behind the suite again, and a prd body that drifts are each reported.
- `csi-spl-orc/src/bash/tests/hub-deploy-coalesce.tst.sh` section 2d runs
  the prd leg's real guard step and the real `carries` against a stub curl:
  - dev on this commit, a later one (with or without more hub inputs), or
    one with the same hub inputs: prd rolls; prd's own hold still holds;
  - controls, prd stands down: dev lacks a hub input of this commit (fresh,
    or past the window: the W1 case), dev's commit is unknown, dev's
    `/version` is unreadable, no dev host in the cnf.
  - Red on the reviewed b01f1391b9: the W1 case, the unreadable case and the
    same-hub-inputs case fail.
- `csi-spl-orc/src/bash/tests/hub-deploy-guard.tst.sh` section 3b: `carries`,
  including a served commit later than the sha with more hub inputs (red
  when its ancestor test is removed).
- `csi-spl-orc/src/bash/tests/check-deploy-lag.tst.sh` section 2c: dev on the
  commit under test does not make prd's lag pending (red on b01f1391b9).

## 4. Measure after

Land -> dev deployed and land -> prd deployed for the next 10 hub pushes that
roll, by the same job-time method as section 1.
