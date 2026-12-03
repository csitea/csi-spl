---
name: secret-teardown-on-disable
description: >
  Before you push a feature that stores a credential, token file, cron line or
  saved option and has an off switch: list everything the "on" path writes,
  make "off" remove each item, and add a test that turns it on, then off, and
  asserts each item is gone and nothing restarts.
---

# secret-teardown-on-disable: "off" removes what "on" wrote

> Generated from qto doc `e4e9054a-42c2-44c1-935f-7ddd4b2a0139`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

One secret lane got three FAIL or SEND-BACK messages for the same W1
(SPL-4881, spec 193 K2): turning the watchdog off left its token on disk and
its loop restarting.

<a id="ws-doc-7c483a33-4242-4fb1-9f05-e5d7b3bb515d"></a>
## 1. List what "on" writes

Read the enable path and write the inventory down, one line per item:

| kind | example |
|---|---|
| secret file | `$HOME/.config/<feature>/<TOKEN_FILE>` (0600) |
| cron / timer line | the `crontab -l` line, a systemd unit |
| saved option | a cnf key, an env file, a settings.json entry |
| running loop | the pid file and the process it names |
| derived copies | a rendered copy, a cache, a `.bak` |

An item you cannot name here will survive "off".

<a id="ws-doc-1c3002ba-f760-4c23-a6a1-ecdf161f1a9b"></a>
## 2. "off" removes each item, and is safe twice

The disable path deletes every row of the inventory, stops the loop by its
own pid (never `pkill -f` a pattern), and exits 0 when run a second time.
"Off" that only flips a flag while the token file stays is not off.

<a id="ws-doc-ad13e0db-9686-4eb3-9a5e-afcbf38650d2"></a>
## 3. The on-then-off test

Run it in a sandbox (`T=$(mktemp -d)`, `HOME=$T/home`, its own `SPOOL_ROOT`):

1. Turn it on; assert every inventory item EXISTS (the control: an assert on
   a path the code never writes proves nothing).
2. Turn it off; assert every item is GONE: `[[ ! -e <path> ]]`, no line in
   `crontab -l`, the pid not alive.
3. "Nothing restarts" waits for the event that makes it final: N more ticks
   of the loop's driver, or every process the sandbox started has ended
   (`wait_event` / `env_idle` in `{{HARNESS_DIR}}/../../tests/wait-event.inc.sh`),
   never a fixed `sleep`. Then assert the items are still gone.
4. Turn it off again: exit 0, nothing changes.

Red control: drop one removal from the off path and show the test FAIL on
that item, then PASS on the fix; both lines go in the commit body. The test
writes made-up values only (`<TOKEN>`), never a real credential or key path.
