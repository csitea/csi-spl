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
`/login`. The tick then starts the probe detached, outside its own lock: no
process it starts keeps the tick's lock or its output open (SPL-9303). A probe
that still finds `tick.lock` held after its wait ends with exit 75 and `NOT
done`, never `PROBE-DONE 0`.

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

The probe itself, after its locks, probes the box login again (the login may
have expired while it waited for `tick.lock`, and a run by hand or through
box-exec never passed the kick's check). Not ok: no seat is stopped or
restarted and the lease is not touched; every seat to repair reads `left
alone: the box login probes '<verdict>'`, and the last line carries
`box_login=<verdict>`.

The probe claude runs in ONE window of the box user's tmux server (the socket
of the next paragraphs), named `renewal-probe@<tag>`, in its attached session
(else its first), opened by the restore's own window helper
(`_ai_restore_window`). There the admins see it, can type into it and stop it
(C-c: the shell probe runs instead); the window closes when the claude ends,
and the probe closes it at its time cap (`PROBE_CLAUDE_TIMEOUT` + 30 s). Its
output and exit code come back through `<probe state>/claude/out`. The window
carries no agent id: it is no seat, never counted, never stopped. No tmux
session on that socket, or no window opened: no claude is started, never a
detached one (owner 2026-12-17, SPL-8335: no agent the admins cannot reach
through tmux); the shell probe runs and its report says why (SPL-9360).

`PROBE_VIA=claude` runs as the agent user through `sudo -u`, which resets the
environment, so the command the claude runs names `SPOOL_ROOT`,
`SPOOL_TMUX_SOCKET`, `LOGIN_STATE_DIR` and `PROBE_STATE_DIR` when they are set. Under `SPOOL_TEST=1`
the kick starts no real probe unless a test stubs it
(`LOGIN_PROBE_KICK_CMD`).

The probe reads the terminals on the box user's tmux socket, however it was
started: `SPOOL_TMUX_SOCKET`, else the box config's, else the box user's own
(`_arr_socket`, as the Auth Replicator's resume); the stop and the restore use
the same one. When no pane can be read there while a seat is alive, the probe
is blind and stops nothing: no restart, the lease not touched, one line `NOT
done, it could not see the terminals ...` (stdout, `probe.log`, the note to the
dispatch holder), exit 76. On 2026-12-26 it looked at the agent user's own,
absent socket, called every live seat `nopane` and stopped 12 healthy ones on
two boxes (SPL-9360).

## 3. The seats

Every record of the identity map (`$SPOOL_ROOT/agents/<id>.json`; a retired
one has moved to `agents/retired/`):

| class | when | action |
|---|---|---|
| ok | process proven alive (`ai_alive_fast`), pane present, not stuck, no dialog | none |
| login, limit | login-check's two signals: the pane footer AND the transcript's last answer an API error | stop, resume |
| dialog | a known dialog, read twice `PROBE_DIALOG_SETTLE` s apart: `spl_lease_modal_hit`; `LEASE_BLOCK_RE` (login method, trust, text style) in the CLI's own rows (`spl_lease_footer`); the auto-mode offer's title as a dialog line below the last idle prompt (as the watchdog's S7). The same words in the seat's transcript, a diff or a quote are no dialog | stop, resume |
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
   transcript in the agent user's home): `do_spl_agent_restart
   CAUSE=login-reset` (no situation re-run; the probe's finding is its
   evidence; no requester, the caller's `SPOOL_AGENT_ID` / `REQ_FROM`
   cleared), a NEW session from its handoff, said so in the report.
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
  before it by compare-and-set (reason `handback`), only when that holder is
  on this box and runs after the repairs (ok, or restarted by this run). A
  remote holder is still stale (its box's probe is only asked, not waited
  for) and a gone or failed one is dead: a hand-back would reset its age to
  0 and hide that from the fleet loop, so the lease stays with this box's
  orch seat (`kept(remote ... still stale)`, `kept(... not running here)`)
  and the fleet loop's own failover goes on. The same holder string is kept
  as it is.
- A lost compare-and-set (another writer) = no take; on the way back = no
  hand-back: a newer writer is never overwritten.
- A probe that dies holding the lease lets it go stale; the fleet loop fails
  over as usual.

A box whose own claude cannot start is repaired from a box that can: the
box-exec request runs the probe there in its shell path. Not yet live: the
allow-list row `post-renewal-probe` in cnf `env.box.exec_allow`, and box-exec
strips `DRY_RUN` (SPL-8113), so the remote run is a dry run (a plan) until a
row that may act is decided. The request goes with `--wait 0`: the report
carries only what box-exec answers at once (`task <id>`, or a refusal it
makes before queueing, such as an unknown box). A refusal on the remote box
(no allow-list row) shows in that box-exec task's own result on the hub,
not in this report.

## 5. Report and tests

One line per seat on stdout and in `<probe state>/probe.log`, one spool note
per run to the dispatch lease holder (task `dispatch-post-renewal-probe`),
and the last line:
`post-renewal-probe@<tag>: seats=.. ok=.. login=.. limit=.. dialog=.. nopane=.. dead=.. gone=.. held=.. self=.. stopped=.. restored=.. failed=.. lease=.. box_login=..`.

`bash csi-spl-orc/src/bash/tests/spl-post-renewal-probe.tst.sh`: a healthy
box restarts nothing; a dead seat resumes its own session; a dialog or login
stuck seat is stopped and resumed; the orch dead = lease taken, the orch seat
first, handed back only to a holder running here; a live orch is never taken; two probes, one runs; the
probe claude cannot start = the shell probe; the cool-down; held and self;
a session that cannot resume (`CAUSE=login-reset`, no requester); the dry
run; the kick; the box login not ok = nothing restarted; dialog words in the
transcript = ok; the probe claude's env; the tmux socket found without `TMUX`
or `SPOOL_TMUX_SOCKET`; no pane to read = nothing stopped; no real probe under `SPOOL_TEST`;
the probe claude in its own window, closed when it ends or at its time cap,
not counted as a seat, and no claude at all without a tmux server (also
`spl-agent-login-check.tst.sh` case 28, the kick's real start).
Red controls: `PROBE_RED=all`, `PROBE_RED=lease`, `PROBE_RED=nolock`,
`PROBE_RED=login`.
