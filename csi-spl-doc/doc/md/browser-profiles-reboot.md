# Named browser profiles after a reboot: sign in once, keep it

How an agent's named Chromium profile (a mailbox, a bank, a portal the owner
signed in to) comes back after the box reboots, with its sign-ins, so the
agents can just carry on (SPL-9074, owner HUM-10, t1 a5cb0407: "each time when
I reboot the [...] box to be able to just prompt the agents and them to be able
to quickly just login").

The code: `csi-spl-orc/src/bash/features/mcp-bot/scripts/profiles-relaunch.sh`,
run as `cd csi-spl-orc && ./run -a do_spl_browser_profiles_relaunch`; after a
reboot by the box cron row `browser-profiles-boot`. The mcp-bot feature it
belongs to: [mcp-bot README](../../../csi-spl-orc/src/bash/features/mcp-bot/README.md).

## 1. Why sign-ins were lost

Measured on the owner's desktop box after its reboot of 2026-12-22 17:02Z:

| question | answer | how |
|---|---|---|
| where do the named profiles live | `MCP_BOT_HOME` (`~/.local/mcp-bot/cr-<what>-<agent id>`), on the root ext4 disk, not tmpfs | `df -T` on the dir; `findmnt -T /tmp` is the only tmpfs |
| did they survive the reboot | yes: 13 named profiles, every one with its cookie store | a read-only, immutable sqlite count per profile (names and counts only) |
| did the browsers come back | no: a browser started by hand on a CDP port is relaunched by nothing | the profile's seat found port 9355 empty after the reboot |
| why was the relaunched profile signed out | the cookie key changed between starts, and Chromium deleted the cookies it could not unseal | the test below |

Chromium seals each cookie with one of two keys:

- **v11**, the desktop login keyring's key (`--password-store=gnome-libsecret`).
  Chromium picks it on its own when it starts inside the desktop session
  (session bus and desktop env set).
- **v10**, its built-in key (`--password-store=basic`). Chromium picks it on
  its own when it starts outside the desktop session: from `sudo`, cron, ssh,
  or with only `XDG_RUNTIME_DIR` and `WAYLAND_DISPLAY` set. It also falls back
  to v10 silently when the keyring is asked for and the bus does not answer.

The test (scratch profiles, a local test page that sets one persistent
cookie, headless, n=2 for the losing case, n=1 for the others):

| cookie set under | profile opened again under | cookie still there |
|---|---|---|
| basic | basic | yes |
| keyring | keyring | yes |
| basic | keyring | yes |
| keyring | basic | **no, and the row is deleted from disk**: a later keyring start finds nothing |

On the box at the time, 9 of the 13 named profiles held v11 cookies, 4 of
them mixed with v10 (`cookie-store.py` below counts the prefixes): every such
profile opened once the other way loses what it cannot read. The desktop
user's systemd lingers, so the session bus exists at boot, before the owner
logs in, while the login keyring is still locked: "the bus answers" is not
enough, the keyring must also be unlocked.

## 2. The rule the relaunch keeps

1. Every start pins `--password-store`; nothing is left to Chromium's guess.
2. The store is the profile's own: `libsecret` when it holds any v11 cookie
   (v10 cookies are read under it too), else `basic`
   (`scripts/cookie-store.py <profile dir>`, which reads only the 3-byte
   prefixes, never a value).
3. A `libsecret` profile starts only when the login keyring answers
   `Locked=false` on the session bus; until then its row is `WAIT`. A start
   now would delete its cookies.
4. `basic` written in the registry for a profile with v11 cookies is refused.
5. Headless, unless the row is `visible` AND the run carries
   `MCP_BOT_OWNER_BROWSER=1` (SPL-8422: an agent never steals the owner's
   focus). The boot run never carries it.
6. The CDP port listens on 127.0.0.1 only, and a port another process holds
   is refused (`scripts/cdp-port.sh`, SPL-8931).
7. A profile whose browser already runs is left as it is (`UP`).

## 3. Register a profile, once

The registry is box-local and never committed: `MCP_BOT_HOME/profiles.tsv`
of the desktop user (`MCP_BOT_PROFILES` names another file). One row per
profile, blank-separated, `#` starts a comment line:

```text
# profile                     port  mode      store  urls
cr-mail-example-c-001         9361  visible   auto   https://mail.google.com/mail/u/0/#inbox
cr-portal-c-002               9362  headless
```

- `profile`: the dir name under `MCP_BOT_HOME`, `cr-<what>-<agent id>`.
- `port`: take a free one from `bash csi-spl-orc/src/bash/features/mcp-bot/scripts/cdp-port.sh`.
- `mode`: `visible` for a profile the owner signs in to by hand, `headless`
  otherwise.
- `store`: leave it `auto`.

Then check the plan, as the desktop user:

```bash
cd csi-spl-orc && ./run -a do_spl_browser_profiles_relaunch
```

## 4. The owner signs in, once

The profile must run with a window for the sign-in. When a headless browser
of it already runs, `PROFILES_RESTART=1` stops that one first:

```bash
cd csi-spl-orc && MCP_BOT_OWNER_BROWSER=1 PROFILES_ONLY=cr-mail-example-c-001 PROFILES_RESTART=1 DRY_RUN=0 ./run -a do_spl_browser_profiles_relaunch
```

Sign in, tick "stay signed in" where the site offers it, and leave the
window open or close it. The cookies are now sealed with the key this start
pinned, and every later start pins the same one.

## 5. After a reboot

Nothing to do. The `@reboot` row `browser-profiles-boot`
(`csi-spl-orc/cnf/box-crons/box-crons.manifest`, installed by
`do_install_box_crons`) runs `src/bash/scripts/browser-profiles-boot-cron.sh`:

1. every `basic` profile starts headless at once;
2. every `libsecret` profile waits, polling every 30 s, until the owner logs
   in to the desktop (the login unlocks the keyring), then starts headless;
   it gives up after `BROWSER_PROFILES_BOOT_WAIT_SEC` (default 4 h) with rc 4;
3. the log is `<var>/browser-profiles/boot.log`, one `UP`, `START`, `WAIT`,
   `REFUSE` or `FAIL` line per profile.

The agents come back in tmux by their own boot path (`box-sessions-boot`) and
reach their browser on its CDP port. To start the profiles again by hand, at
any time:

```bash
cd csi-spl-orc && DRY_RUN=0 ./run -a do_spl_browser_profiles_relaunch
```

## 6. What survives a reboot, and what does not

| survives | does not |
|---|---|
| the profile dir: cookies, local storage, saved settings | open tabs and page state (the start opens the row's urls only) |
| persistent sign-ins (a cookie with an expiry): most webmail, portals with "stay signed in" | session-only sign-ins: a site that logs out when the browser closes (many banks, some admin consoles) signs in again after every reboot |
| sign-ins sealed with the key the profile is started with | cookies sealed with the other key, once the profile was opened the wrong way (section 1): they are gone, sign in once more |
| | a site's own idle or maximum session length |

## 7. Exit codes and lines

`do_spl_browser_profiles_relaunch` exits 0 when every row is up (or planned,
in a dry run), 1 when a row was refused or failed, 2 on a bad setting, 4 when
rows still wait for the keyring or the desktop. Its settings: the action's
header (`csi-spl-orc/src/bash/run/spl-browser-profiles-relaunch.func.sh`).
Tests: `csi-spl-orc/src/bash/features/mcp-bot/tests/test-profiles-relaunch.sh`
(a stub browser and a stub keyring, no real port).
