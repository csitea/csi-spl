# Box hub units: the hub connections start at boot, with nobody logged in

SPL-7885, [spec 058](../../specs/058-multi-machine-fleet/spec.md). A box is
reachable in the fleet only while its hub connection (`spool hub-run`) is up.
Two systemd system units hold it, so it starts at boot without a login and
comes back 10 s after a crash, with no limit on the tries.

| unit | runs | connects |
|---|---|---|
| `spool-<tenant>-hub.service` | `/usr/local/bin/spool-<tenant>-hub` | the box's own workspace (`SPOOL_FLEET_TENANT` in `box.env`) |
| `spool-ws-hubs.service` | `/usr/local/bin/spool-ws-hubs` | every other workspace the box is pinned in, looked up every 30 s |

Both run as the agents' OS user (`SPOOL_AGENT_USER` in `box.env`) and read
that user's `~/.spool/env`. The scripts are root-owned copies of
`csi-spl-orc/src/bash/features/box-hub-units/`, so a checkout that moves or
breaks does not stop a box from connecting at boot. The ring at a window
(`SPOOL_NOTIFY_CMD`) does run from the checkout: while that is broken,
messages still arrive in the inbox, but no window is rung. It is not copied on
purpose: it needs four library files beside it and shares its queue files with
the sender in the checkout, so a frozen copy would drift from the sender.

## Install and check

From the box's main checkout, `csi-spl-orc`:

```bash
./run -a do_install_box_hub_units                                       # check: OK / MISSING / DRIFT, rc 3 when one differs
BOX_HUB_UNITS_CMD=apply ./run -a do_install_box_hub_units               # the plan
BOX_HUB_UNITS_CMD=apply DRY_RUN=0 ./run -a do_install_box_hub_units     # write, enable, start what is not running
```

- **Nothing running is restarted.** A changed unit or script counts from its
  next start (`systemctl restart <unit>`, or the next boot).
- `WS_HUBS_SKIP="<workspace> <workspace>"` names workspaces the second unit
  never touches. The installed unit keeps the list, so later runs do not need
  it. A unit this action did not write is refused until the list is named.
- A second `hub-run` for the own workspace is never started: while another
  one is alive the unit exits 1 and tries again every 10 s.

## Read it on a box

```bash
systemctl status spool-ws-hubs.service 'spool-*-hub.service'
journalctl -u spool-ws-hubs.service --since today
```

The connection's own log is `<spool root>/.hub/hub-run.log`.
