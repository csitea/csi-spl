# Spec 187 stopgap: the 2-hourly orchestrator prompt (TEMPORARY)

Issue **SPL-7089**, epic **SPL-2398**. Discussion `topic:a344d18a-3df3-4329-84b9-9cfe64b6aa78`
(`t1`), task `dispatch-a344d18a`.

The owner (HUM-10, t1 a344d18a, 2026-12-02) asked for a prompt that runs for
the orchestrator every 2 hours (msg 5e112147), chose a small box cron action
for it (poll 6e68f855, answer msg 2f262166) and said it is temporary
(msg 3cb3d632). The lasting form is a spec 187 scheduled task whose action
fires a prompt ([tasks.md](tasks.md) row T005, S5, not built yet). When that
lands, switch this off (section 3) and delete it.

## 1. What runs

- Cron row `orch-prompt-tick` of `csi-spl-orc/cnf/box-crons/box-crons.manifest`,
  schedule `13 */2 * * *`, marked `desk`, installed like every row by
  `cd csi-spl-orc && DRY_RUN=0 ./run -a do_install_box_crons`.
- It runs `csi-spl-orc/src/bash/scripts/orch-prompt-tick-cron.sh`, which runs
  `DRY_RUN=0 ./run -a do_spl_orch_prompt_tick`
  (`csi-spl-orc/src/bash/run/spl-orch-prompt-tick.func.sh`).
- The action reads the fleet lease mirror `<spool root>/dispatch/lease.orch`.
  Only the box it names sends, and only while the mirror is at most 180 s old,
  so the fleet sends one prompt per tick, not one per box.
- It exports the Qto doc "Orchestrator: 2-hourly spawn-queue review"
  (`/prompts/sys`, id `be6e6b23-420f-4866-b83a-8f3b9d6743c5`, override
  `ORCH_PROMPT_DOC`) with `do_spl_desk_doctree export` under the holder's
  seat, and sends it to the holder with `spool-send.sh --kind task --task
  orch-2h-queue-review --no-ask`. No ask: a prompt every 2 hours must not
  pile up open asks.
- An empty export is refused and nothing is sent. Each run logs one line in
  `<var>/orch-prompt-tick/cron.log`.

## 2. Check it

- `cd csi-spl-orc && ./run -a do_spl_orch_prompt_tick` (a dry run: it reads
  the doc and prints the send).
- `SPOOL_ROOT=<spool root> spool tail --task orch-2h-queue-review` on the
  holder's box shows each prompt sent.
- Test: `bash csi-spl-orc/src/bash/tests/spl-orch-prompt-tick.tst.sh`.

## 3. Switch it off

- At once, on every box, no code change: add `ORCH_PROMPT_TICK=0` to
  `<spool root>/dispatch/lease.conf` of the holder's box. The action then
  logs `off` and sends nothing.
- For good: delete the manifest row, the action, the cron script and the
  test in one commit, then on each box run
  `cd csi-spl-orc && DRY_RUN=0 ./run -a do_install_box_crons`; the install
  drops a tagged line whose row is gone.
