# box-exec: run an allow-listed action on another box

SPL-7994 (owner HUM-10, t1 4fda43ba). One box (the sender) runs named
`./run` actions on another box (the receiver, which polls) that it cannot
reach by ssh. The command rides the spool hub relay, which already carries
messages both ways and binds each relayed `from` to the box that sent it.
No new key, no bucket, and never a free shell.

## 1. The pieces

| piece | where | what it does |
|---|---|---|
| `box-exec.sh --box <box> <NAME> [VAR=value ...]` | the sender | sends an `exec-request v1` task, waits for the reply (`--wait`, default 600 s; `--wait 0` prints `task <id>` and returns) |
| `box-exec.sh --serve` | the receiver, every minute | runs the allow-listed action of each new request and replies with `exec-reply v1` |
| `do_spl_box_exec_install_cron` | the receiver | installs, checks or removes that cron line (dry run unless `DRY_RUN=0`) |
| cnf `env.box.exec_allow` | `csi-spl-cnf/csi-spl/all.env.yaml` | the allow-list; absent or empty = every request is refused |

Code: `csi-spl-orc/src/bash/features/spawn-agents/scripts/box-exec.sh` (its
header is the full contract) and
`csi-spl-orc/src/bash/run/spl-box-exec-install-cron.func.sh`.

## 2. The allow-list

One row per action the sender may ask for:

    env:
      box:
        exec_allow:
          <name>:
            module: orc            # runs in <checkout>/csi-spl-<module>
            action: do_<verb>_<noun>
            timeout: 300           # seconds, 1-9999
            args:                  # the only env vars a request may set
              <VAR>: '<regex>'     # the value must match it in full

The rows on master (SPL-7994, form b63dcc24): `disk-headroom`,
`disk-inventory`, `os-daily-check`, `tmux-health` and `restart-check`, each
a report with no args, so DRY_RUN stays at the action's default 1.
`test-box-exec.sh` section 7 fails a row whose action does not exist in its
module, or one other than `agent-restart` whose args would let a request
set DRY_RUN.

The one write row, `agent-restart` (SPL-7994, owner go f31d2c31), runs
`do_spl_agent_restart` with `ID` (`[a-z]-[0-9]{3}`), `CAUSE` (only
`login-reset`) and `DRY_RUN` (`0` or `1`), timeout 1200 s. No arg names
`REQ_FROM` or `SPOOL_AGENT_ID`, so a request never sets the requester the
action's rule 6.3 checks; who may send it is the sender gate above.
`test-box-exec.sh` section 9 runs the real row and refuses a bad `ID`,
`CAUSE`, `DRY_RUN` or a `REQ_FROM` arg.

A request naming another action, an arg the row does not list, or a value
its regex does not match is refused and answered with a reject. Nothing in
a request is evaluated: each `VAR=value` becomes one env var of
`./run -a <action>`, run under `timeout`. The receiver strips DRY_RUN from
the action's env (`env -u DRY_RUN`), so a `DRY_RUN=0` in its cron env or
`box.env` never reaches the action (SPL-8113).

## 3. Who may ask

Only the fleet's orch lease holder (`<spool root>/dispatch/lease.orch`), or
a role seat of a box named in `BOX_EXEC_FROM_BOXES` (the env, else that line
of the receiver's `<spool root>/box.env`; box-local, never in git). Every
request carries an expiry (at most a day ahead) and is run at most once
(`<spool root>/box-exec/seen`, marked before the run).

## 4. Output and logs

The full output goes to `<spool root>/box-exec/out/<msg_id>.log` (0600, kept
7 days) on the receiver; the reply carries the exit, the seconds, that path
and the last 16 KiB. `<spool root>/box-exec/serve.log` holds one line per
request, never the output.

## 5. Turn it on, turn it off

1. Add the rows to `env.box.exec_allow` and land them.
2. On the receiver: `cd csi-spl-orc && DRY_RUN=0 ./run -a do_spl_box_exec_install_cron`.
3. On the sender: `bash csi-spl-orc/src/bash/features/spawn-agents/scripts/box-exec.sh --box <receiver box> <name> VAR=value`.

Off: `CRON_REMOVE=1 DRY_RUN=0 ./run -a do_spl_box_exec_install_cron` on the
receiver, or empty the allow-list. Both alone make it inert.

## 6. Tests

`csi-spl-orc/src/bash/features/spawn-agents/tests/test-box-exec.sh` (two
spool roots and a fake hub: a run, each refusal, replay, expiry, the output
cap) and `csi-spl-orc/src/bash/tests/box-exec-cron.tst.sh` (the cron line).
