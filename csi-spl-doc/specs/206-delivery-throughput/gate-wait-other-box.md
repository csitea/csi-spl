# Gate wait offload to another box — estimate (SPL-9527)

Part of [spec 206](spec.md) (Epic **SPL-2398**, `a3a2d5e163`). Estimate only; no code or cnf changed.

## 1. Measurement since 2026-12-25 12:00Z

| Box | Window (UTC) | Runs > 15m wait (before / after `SPL-9526`) | Hours lost (before / after) | Load vs band (`BOX_PICK_SINCE=18h`) | Source |
|---|---|---:|---:|---|---|
| box A (local, 16 CPUs) | `12:00Z..04:09Z` | `n=0` (`0` / `0`; `448` parts, max `3s`) | `0.00h` (`0.00h` / `0.00h`) | `31%` under `70..80` | `do_report_lane_shares` on box owner + agent user logs (`04:09Z`) |
| box B (25 CPUs) | `12:00Z..04:15Z` | `n=11` (`11` / `0`; `10586` parts, max `3161s`) | `6.33h` (`6.33h` / `0.00h`) | `15%` under `70..85` | peer `c-001` read-only awk (`04:15Z`, `123` parts after `03:33Z`) |
| box C (16 CPUs) | `12:00Z..04:15Z` | `n=3` (`3` / `0`; `5970` parts, max `2823s`) | `1.56h` (`1.56h` / `0.00h`) | `24%` under `70..90` | peer `c-001` read-only awk (`04:15Z`, ~42m after `03:33Z`) |
| **Total (3 boxes)** | `12:00Z..04:15Z` | **`n=14`** (`14` / `0`) | **`7.89h`** (`7.89h` / `0.00h`) | all under band | box A direct; boxes B & C via `c-001` (`pre-push.log`) |

**Recommendation — hold / re-measure 24h, then close if >15m waits stay zero:** `SPL-9449` (free slot on first fail, `23:24Z`), `SPL-9538` part a (carry `api`/`wui`/`wui-e2e`, `18:34Z..20:51Z`), and `SPL-9526` (lend kept land slot, `03:33Z`) landed inside or at the end of this window. All `n=14` waits > 15m (`7.89h`) happened *before* `SPL-9526`; after `03:33Z` all three boxes show `n=0` (`0.00h`), though ~40 min (`123` parts on box B) is too small a sample to prove absence. Re-measure 24h after `SPL-9526` (`2026-12-27 03:33Z`); close `SPL-9527` if >15m waits stay near zero, and build only if hours are still lost.

## 2. Smallest design with what exists today (if built)

1. **Exact tree on the other box:** `do_spl_review_ready` runs after `PUSH_BRANCH=review/<branch>` pushes `HEAD` to `origin`. The remote action creates a detached worktree (`git worktree add --detach` + `spl_wt_drop` in `csi-spl-orc/lib/bash/funcs/spl-wt-drop.func.sh`) at that exact `HEAD` sha.
2. **Start inside a tmux window:** `gate_slot_acquire` (`csi-spl-iac/lib/bash/funcs/gate-slot.func.sh`) detects wait > `900s` (configurable, `SPL_GATE_SLOT_OFFLOAD_WAIT=900`) for a `review` run and asks `do_spl_box_pick` for a box under its load band with a free slot. A `box-exec.sh` allow-listed action (`gate-review`, `env.box.exec_allow`) runs on the target box as the box owner, opens a detached tmux window (`tmux -S "$SPOOL_TMUX_SOCKET" new-window -d`) running `do_spl_review_ready`, and waits for it (or polls its exit/log).
3. **Verdict back to land gate:** `check-pre-push-carry-share.func.sh` (`_pp_carry_share`, `SPL-9523`) already pushes every green part record to `refs/gate-carry/box-<hash>` on `origin`, which `_pp_carry_has` on the landing box fetches. `box-exec.sh` returns `exec-reply v1` with `exit` and the `self-check:` tail to the caller.
4. **Target fills up or dies:** Target `gate_slot_acquire` keeps `SPL_GATE_SLOT_ON_MAX=refuse`; if it fills up (`rc 3`) or `box-exec.sh` expires (`expires: <epoch>`) / times out (`rc 5`), the caller keeps its local queue ticket and runs locally when a slot frees.

## 3. Estimated size and ~200-line parts

Total ~420–530 changed lines across 3 parts (each <= 200 lines):

1. **Part 1 — Target runner & allow-list (~160–190 lines):** new `csi-spl-orc/src/bash/run/spl-gate-remote.func.sh` (fetch sha into detached worktree, launch `tmux new-window -d` running `do_spl_review_ready`, wait + `spl_wt_drop`), `exec_allow` row in `csi-spl-cnf/csi-spl/all.env.yaml` (+ `do_tpl_gen`), unit test.
2. **Part 2 — Waiter offload hook & fallback (~140–180 lines):** `csi-spl-iac/lib/bash/funcs/gate-slot.func.sh` (900s trigger while keeping local ticket), `csi-spl-orc/src/bash/run/spl-review-ready.func.sh` (invoke `box-exec.sh` when `gate_slot_acquire` signals offload, fall back on rc != 0), unit test.
3. **Part 3 — Box-pick gate-slot awareness & docs (~120–160 lines):** `box_stats` or `spl-box-pick.func.sh` free-slot check so a full box is skipped before `box-exec.sh` is sent, plus `csi-spl-doc/doc/md/pre-push-gate.md`.

## 4. What would make it wrong

- **Box-dependent tests:** tests reading live `/var/spool-hub`, `/etc/csi-spl-satellite.env`, local `box.env`, or local `pre-push.log` fail or test the wrong box; `refs/gate-carry/` already keys on `node`/`pnpm` version, but OS/Go/Postgres drift across boxes can still invalidate cached verdicts.
- **Secrets:** `review/` branches are public and `box-exec.sh` carries no secrets, but any test needing box-local GCP keys (`~/.gcp/.csi/key-csi-spl-<env>.json`) or hub tokens fails if absent on the target.
- **Added load:** `box_stats` ticks every 300s (`15m` average); a burst of offloaded `orc`/`wui-e2e`/`api-pg` runs can push a quiet box past its load band before `do_spl_box_pick` sees it unless capped (at most 1 remote run per box).
