# A member connects her own computer, one line, no mesh (SPL-7851)

Owner HUM-10, csitea topic 3e76c2a4 (2026-12-13), msgs 875948ce ("Better to
create some kind of authentication endpoint to the API") and 32111db8 ("She
could simply access the API with a token and get a one-liner, which will
install everything on her computer"). No Tailscale, no mesh (5c7af31e).

## 1. What a member does

1. Settings -> Keys -> **Connect my computer**: optional name (default `pc`),
   **Make my line**.
2. The card shows ONE line; she pastes it into a terminal on her own Linux or
   macOS computer and presses Enter:

   `curl -fsSL https://<site>/agent-install.sh | SPOOL_JOIN_TOKEN='spj1.<ws>.<secret>' bash -s -- --hub https://<hub> --box <hum>-<name>-<4 hex>`

3. Success: the terminal says the box is seated and Claude Code got the spool
   tools. Her connected computers are listed on the card with **Disconnect**.

Her own Claude sign-in is used as it is: no credential crosses the hub, and
the fleet's login never reaches a member's machine.

## 2. The hub routes (`csi-spl-api/.../internal/hub/my_box_install.go`)

| route | does |
|---|---|
| `POST /v1/me/box-install {label?}` | mints a one-use join token (spec 073) for_human = created_by = the caller, bound to a fresh box id `<hum>-<label>-<4 hex>`; the token is in this answer only |
| `GET /v1/me/box-install` | her own unexpired tokens of this route, never a token; `enabled` = the switch |
| `DELETE /v1/me/box-install/{box_id}` | revokes the seat of a box under her own prefix `<hum>-`, closes its sessions; another id is 403 `not_your_box` |

- Who: any member with `self.keys` (every member role; not demo_user,
  channel_guest or the accountants); an act-as clone cannot write (403
  `person_only`). No `agents.join` needed: that stays the admin's route.
- Where: the workspace's `box_join_enabled` (spec 108 3.8, the operator's
  switch: `do_spl_box_join_switch`) must be on, else 403 `box_join_disabled`.
- Limits: 30 mints or revokes an hour per member (429); the token lives
  `SPOOL_HUB_JOIN_TOKEN_TTL` (1 h); the redeem keeps its per-address window.
- Audit: the hub log line and the Workspace log event of the join routes; the
  token is never logged or stored (its hash only).

## 3. The installer (`csi-spl-wui/src/public/agent-install.sh`)

- **Dedicated claim**: a workspace with the switch on takes dedicated boxes
  only, and `spool join` reads the box mode from `$SPL_WS_BASE/claim`
  (default `/var/spool-ws`, root's). The join writes `~/.spool/ws/claim`
  naming the workspace and joins with `SPL_WS_BASE` there, unless the machine
  has its own claim (`SPL_WS_BASE` set, or `/var/spool-ws/claim`). The same
  fix is in the admin's Connect-an-agent block (`connect-agent.ts`).
- **After a restart**: with a systemd user session, `spool hub-run` runs as
  the user unit `spool-hub-run.service` (enabled, restarted on failure);
  else one crontab `@reboot` line; with neither, a NOTE says to run the line
  again.
- **A second paste** of the same line changes nothing and exits 0: the box is
  seated (`~/.spool/seated`), the spent token is never used again.

## 4. Tests

- `internal/hub/my_box_install_test.go`: the member flow, the gates, own-box
  revoke, the rate limit; the openapi route gate.
- `csi-spl-orc/src/bash/tests/agent-install.tst.sh` cases 10-12.
- `csi-spl-wui/tests/unit/my-box-install.test.mjs` (the line),
  `connect-agent.test.mjs` (the admin block's claim).
