# Post-renewal probe: every seat running and operational after a login renewal

SPL-8162, epic SPL-2398. Owner HUM-10, t1 45c362c9:

- a95e3e9a: "always after the renewal of the auth a new fresh claude agent
  should be started to check that all of the other agents are running and
  operational, and if they are not he must elect himself as the
  orchestrator and reboot them"
- 3daa84d5: "There must be always one pure claude instance spawned after the
  renewal to check that the agents are unstuck, if they are stuck to restart
  them and exit"
- f444589e: "all of the edge cases - and not only the happy scenarios must be
  taken into consideration"

It builds on the [Auth Replicator](auth-replicator.md) (SPL-8156: its resume of
the login-stuck seats) and reuses login-check's parts
(`csi-spl-orc/src/bash/run/spl-agent-login-check.func.sh`).

## 1. The pieces

| piece | where | what it does |
|---|---|---|
| `do_spl_post_renewal_probe` | `csi-spl-orc/src/bash/run/spl-post-renewal-probe.func.sh` | checks every seat of the box, restarts the dead and stuck ones, the orch lease step, the report |
| `_lc_probe_kick` | `spl-agent-login-check.func.sh`, step 7 of its tick | starts the probe detached when the login's sha12 changed |
| test | `csi-spl-orc/src/bash/tests/spl-post-renewal-probe.tst.sh` | the cases of section 5, with red controls |

## 2. When it runs

Every login-check tick (box cron, every minute) compares this box's agent
login sha12 with `<login-check state>/probe.sha`. A different sha, while the
login probes ok, is a renewal, whichever path made it: the Auth Replicator,
login-check's own early renew or peer pull, the login2 sync, or a hand
`/login`. The tick then starts the probe detached, outside its own lock.

- The first sha ever seen is recorded only, so the rollout restarts nothing.
- A login that does not probe ok starts nothing and keeps the sha unseen: a
  restart into a dead login comes back dead. The next ok tick starts it.
- `PROBE_VIA=claude`: one plain `claude -p` as the agent user runs the probe
  and answers `PROBE-DONE <rc>`. It is also the proof that the new login
  works. No answer (no claude, a failure, the timeout) = the shell runs the
  same probe, no model in that path, so a spent limit still heals.
- The Auth Replicator starts its own checker claude after its renewal. So the
  kick uses `PROBE_VIA=shell` when the sha is the replicator's
  (`<auth-replica state>/fetched.sha`) or its `checker.lock` is held: never
  two claudes for one renewal.

By hand: `cd csi-spl-orc && ./run -a do_spl_post_renewal_probe` (a dry run:
the plan per seat), `DRY_RUN=0` to act.

## 3. The seats

Every record of the identity map (`$SPOOL_ROOT/agents/<id>.json`; a retired
one has moved to `agents/retired/`):

| class | when | action |
|---|---|---|
| ok | process proven alive (`ai_alive_fast`), pane present, not stuck, no dialog | none |
| login, limit | login-check's two signals: the pane footer AND the transcript's last answer an API error | stop, resume |
| dialog | a known dialog in the pane, read twice `PROBE_DIALOG_SETTLE` s apart: `spl_lease_modal_hit`, `LEASE_BLOCK_RE` (login method, trust, text style), the auto-mode offer | stop, resume |
| nopane | alive, its pane gone: nothing can poke it | stop, resume |
| dead | no process while the record says alive, or while a tmux window still carries the id | resume |
| gone | no process, the record says not alive, no window: it exited on its own | none |
| held | `<id>/lifetime/heldout` (the watchdog's restart limit) | none: the admin clears it |
| self | the caller's own id | none |

An unknown screen is never a reason to restart: only the patterns above are.

Each seat to repair, one at a time, under login-check's `tick.lock` (so the
probe never races login-check or the replicator's resume):

1. Left alone inside the cool-down: a `restored.<id>` mark under
   `env.box.login_check.cooldown_min` (shared with login-check and the
   resume), or its claude started that recently.
2. Its session cannot resume (no session id, worktree gone, no adapter, no
   transcript in the agent user's home): `do_spl_agent_restart`, a NEW
   session from its handoff, said so in the report.
3. A live seat is read again right before the stop: recovered = left alone;
   its claude exited to a bare shell = resumed without a stop.
4. Stop: its pane, then its own pid (TERM, KILL after `LOGIN_STOP_WAIT` s).
5. `do_spl_agent_identity_restore` with `IDENTITY_RESTORE_IDS=<id>`: the same
   session id, its worktree, its tmux window.

## 4. The orchestrator

Only through the fleet orch lease (SPEC-spool-fleet-roles.md 4.1), read on the
hub with the fleet loop's own call:

- Holder fresher than `LEASE_STALE` s (180): never written.
- Stale on the hub, but its seat runs fine on this box: never written (the
  fleet loop renews it).
- No row: never claimed by the probe.
- Stale: the probe writes `<LEASE_ORCH>@<this box>` by compare-and-set
  (`--if-gen`, reason `failover`), restarts this box's orch seat FIRST, asks
  the stale holder's box for its own probe through box-exec (allow-list row
  `post-renewal-probe`, no wait), then hands the lease back to the holder
  before it by compare-and-set (reason `handback`). The same holder string
  is kept as it is.
- A lost compare-and-set (another writer) = no take; on the way back = no
  hand-back: a newer writer is never overwritten.
- A probe that dies holding the lease lets it go stale; the fleet loop fails
  over as usual.

A box whose own claude cannot start is repaired from a box that can: the
box-exec request runs the probe there in its shell path. Not yet live: the
allow-list row `post-renewal-probe` in cnf `env.box.exec_allow`, and box-exec
strips `DRY_RUN` (SPL-8113), so the remote run is a dry run (a plan) until a
row that may act is decided. Until then the request's answer names the
refusal in the report.

## 5. Report and tests

One line per seat on stdout and in `<probe state>/probe.log`, one spool note
per run to the dispatch lease holder (task `dispatch-post-renewal-probe`),
and the last line:
`post-renewal-probe@<tag>: seats=.. ok=.. login=.. limit=.. dialog=.. nopane=.. dead=.. gone=.. held=.. self=.. stopped=.. restored=.. failed=.. lease=..`.

`bash csi-spl-orc/src/bash/tests/spl-post-renewal-probe.tst.sh`: a healthy
box restarts nothing; a dead seat resumes its own session; a dialog or login
stuck seat is stopped and resumed; the orch dead = lease taken, the orch seat
first, handed back; a live orch is never taken; two probes, one runs; the
probe claude cannot start = the shell probe; the cool-down; held and self;
a session that cannot resume; the dry run; the kick. Red controls:
`PROBE_RED=all`, `PROBE_RED=lease`, `PROBE_RED=nolock`.
