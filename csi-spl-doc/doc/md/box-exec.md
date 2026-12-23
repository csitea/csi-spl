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

A request's task id is a v5 uuid (`new_task`, the form of spawn-remote.sh,
SPL-8593): spool-send.sh moves a random v4 task it cannot tell from an owner
topic to `dispatch-<8hex>` when it goes over the hub (SPL-8521), and the
sender then waited for a reply on a task it never came back on (exit 5,
SPL-8629). `--wait 0` prints that v5 id, the one the receiver answers on.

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

The rows on master (SPL-7994, form b63dcc24): `box-paths` (SPL-9202, spec 058
section 11.7), `disk-headroom`,
`disk-inventory`, `os-daily-check`, `tmux-health` and `restart-check`, each
a report with no args, so DRY_RUN stays at the action's default 1, and the
three tmux rows of section 2.1, whose args are their own switches.
`test-box-exec.sh` section 7 fails a row whose action does not exist in its
module, or one whose args would let a request set DRY_RUN.

A request naming another action, an arg the row does not list, or a value
its regex does not match is refused and answered with a reject. Nothing in
a request is evaluated: each `VAR=value` becomes one env var of
`./run -a <action>`, run under `timeout`. The receiver strips DRY_RUN from
the action's env (`env -u DRY_RUN`), so a `DRY_RUN=0` in its cron env or
`box.env` never reaches the action (SPL-8113).

### 2.1 The tmux rows: run as the socket owner (SPL-8231)

The box's tmux server socket belongs to the box owner's uid; the box-exec
user is another uid, so `tmux-health` answers `NOT_OWNER` there. Three rows
switch to the socket owner themselves (`sudo -n -u '#<socket uid>'`, no
password; without such a sudoers entry they print `NO_SUDO` and exit 2,
having read and changed nothing):

| row | action (csi-spl-utl) | args | does |
|---|---|---|---|
| `tmux-read` | `do_tmux_unhang` | none | probe (OK, HUNG, DOWN, ERROR), the server pid with its `/proc` State and wchan, every child of the server with etime and args, and the counts `hook_children` (window-sort hook children) and `tmux_sort` |
| `tmux-unhang` | `do_tmux_unhang` | `TMUX_UNHANG=1` | the read, then SIGTERM (SIGKILL after 2 s, same start time only) to each hook child of the server and its own children, by explicit pid, then probes again. Never the server, never any other child |
| `tmux-restart` | `do_tmux_restart` | `TMUX_RESTART=1`, `OWNER_GO=<uuid>` | on the owner's go only (both args, else refused and nothing done): logs the go, writes the pane list (`session_window window_name pane_pid pane_id cwd args`, from `tmux list-panes -a`, or from `/proc` when the server does not answer) to `<state dir>/tmux-restart/panes-<UTC>.tsv` and prints its path, stops the server pid (TERM, then KILL), starts a fresh server on the same socket (`new-session -d -s main`) and probes it |

A hook child is a direct child of the server whose argv is exactly
`sh -c 'bash <path> --hook >/dev/null 2>&1'` or `bash <path> --hook`, with
`<path>` the checkout's `tmux-sort-windows.sh`, the one in the owner's ~/.tmux.conf, or the one in the owner's
installed `tmux-agent-status.conf`. Every pane of a restarted server dies
with it; the agents come back with the identity restore, which reads the
pane list. The order is read, then unhang, then restart only when unhang
did not free the server.

The rows run the receiver's own checkout: a box picks them up when its
desk-cron checkout carries the commit. That checkout follows trunk on its
own: the box user's desk-cron lines run `git fetch origin master && git
checkout --detach origin/master` in it every few minutes.

The switch logs through `tmux_unhang_log`, which keeps run.sh's `do_log`
globals (`action`, `type_of_msg`, `rest_of_msg`, `msg`) local: `do_log`
sets `action` to the second word of each line, and before that fix the
switch ran `tmux-unhang` instead of the action (exit 127 on the first
real box).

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
cap) and `csi-spl-orc/src/bash/tests/box-exec-cron.tst.sh` (the cron line);
the tmux rows: `csi-spl-utl/src/bash/tests/tmux-unhang.tst.sh` and
`tmux-restart.tst.sh` (a stubbed tmux and a fake `/proc`, each with a red
control).
