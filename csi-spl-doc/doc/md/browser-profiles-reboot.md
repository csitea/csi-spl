# Named browser profiles after a reboot: sign in once, keep it

How an agent's named Chromium profile (a mailbox, a bank, a portal the owner
signed in to) comes back after the box reboots, with its sign-ins, so the
agents can just carry on (SPL-9074, owner HUM-10, t1 a5cb0407: "each time when
I reboot the [...] box to be able to just prompt the agents and them to be able
to quickly just login").

The code: `csi-spl-orc/src/bash/features/mcp-bot/scripts/profiles-relaunch.sh`,
run as `cd csi-spl-orc && ./run -a do_spl_browser_profiles_relaunch`; after a
reboot by the box cron row `browser-profiles-boot`. The one-shot switch of the
existing profiles: `scripts/profiles-to-basic.sh`, run as
`./run -a do_spl_browser_profiles_to_basic`. The mcp-bot feature they belong
to: [mcp-bot README](../../../csi-spl-orc/src/bash/features/mcp-bot/README.md).

## 0. The owner's choice: no keyring

Every named profile runs with Chromium's built-in key
(`--password-store=basic`), never the desktop login keyring. The owner's
words (HUM-10, t1 a5cb0407, 2026-12-22):

- msg ae09d7c9: "I do not like this whole keyring thingy - this Linux box is
  mine - if somebody can hack the UI I am toast ANYWAY"
- msg 600288e5: "I do not like the idea of constantly having to type
  passwords, once I am in the ui desktop it MEANS I have authenticated"
- msg e03945a6, poll 592e7bbb, answer A: "Yes: switch all of them now, I sign
  in once more where asked"

The trade-off is deliberate: the built-in key is the same on every Chromium,
so anyone who can read the profile dir as the desktop user can read its
cookies. The keyring adds nothing against someone already inside the owner's
desktop session, which is the owner's point.

## 1. Why sign-ins were lost

Measured on the owner's desktop box after its reboot of 2026-12-22 17:02Z:

| question | answer | how |
|---|---|---|
| where do the named profiles live | `MCP_BOT_HOME` (`~/.local/mcp-bot/cr-<what>-<agent id>`), on the root ext4 disk, not tmpfs | `df -T` on the dir; `findmnt -T /tmp` is the only tmpfs |
| did they survive the reboot | yes: 13 named profiles, every one with its cookie store | a read-only, immutable sqlite count per profile (names and counts only) |
| did the browsers come back | no: a browser started by hand on a CDP port is relaunched by nothing | the profile's seat found port 9355 empty after the reboot |
| why was the relaunched profile signed out | the cookie key changed between starts, and Chromium deleted the cookies it could not unseal | the test below |

Chromium seals each cookie (and each saved password) with one of two keys:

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

So a profile can move from the keyring to basic only if its v11 rows are
re-sealed as v10 first (section 2).

## 2. Re-sealing v11 as v10 keeps the sign-ins

Chromium's Linux seal is AES-128-CBC with an IV of 16 spaces and the key
PBKDF2-HMAC-SHA1(password, `saltysalt`, 1 iteration, 16 bytes). The v10
password is the built-in `peanuts`; the v11 password is the keyring item
`application=chromium`, readable over the session bus while the desktop
session is unlocked. `scripts/profile-to-basic.py <profile dir> --apply`
reads that item once, unseals every v11 row of `Cookies`, `Login Data` and
`Login Data For Account`, and seals the same plaintext again as v10, one
sqlite transaction per file, and only once every v11 row of that file
unsealed. A row counts as unsealed when its padding is valid and, in a
`Cookies` store of meta version 24 or more, its plaintext starts with
sha256 of its `host_key`, as Chromium writes it: the padding alone lets a
wrong key through about 1 time in 256, and would re-seal garbage. It refuses a profile whose browser runs, prints counts only, and
never writes a value anywhere else.

It needs two python modules on the box, the Debian packages
`python3-secretstorage` (the keyring lookup) and `python3-cryptography`
(AES). Check with `python3 -c 'import secretstorage, cryptography'`; install
them with
`cd csi-spl-iac && BOX_PKG="python3-secretstorage python3-cryptography" BOX_PKG_REASON="SPL-9074 re-seal" AGENT_ID=<id> DRY_RUN=0 ./run -a do_box_pkg_install`.
Without one, the re-seal exits 6 and names the package: the relaunch and the
one-shot print `FAIL` and start nothing, and never mistake it for a locked
keyring (`WAIT`).

Measured 2026-12-22 on scratch profiles (two persistent cookies each, set
under the keyring, Chromium 156):

| profile | re-sealed | cookies a basic start sees (twice) | store after |
|---|---|---|---|
| p1 | 2 of 2 | 2, 2 | basic |
| p2 | 2 of 2 | 2, 2 | basic |
| p3, the control, not re-sealed | - | 0, 0 | empty (deleted) |

Then on the box's named profiles (none of the keyring ones had a running
browser): 10 of 11 re-sealed with 0 failures, every cookie host kept; one
throwaway profile (`cr-profile-g-301-headed`) did not unseal with the
keyring's key and needs a sign-in once more. A Gmail mailbox profile
re-sealed this way opened its inbox under basic (n=1, two starts).

## 3. The rule the relaunch keeps

1. Every start is `--password-store=basic`, with no session bus and no
   desktop env in the browser's environment; nothing is left to Chromium's
   guess. The `libsecret` store is dropped: a row that names it is refused.
2. A profile that still holds v11 rows is re-sealed first, after its browser
   stopped (`PROFILES_RESTART=1`) so the rows it held in memory are on disk.
   The re-seal needs the unlocked keyring: until it answers, that row is
   `WAIT`. A profile with only v10 rows (every one, after section 5) never
   waits.
3. A row whose v11 rows did not unseal with the keyring's key (the re-seal's
   rc 5) is started anyway (`SIGNIN`): the owner signs in once more (answer
   A). One such row is enough: `profile-to-basic.py` writes a store file
   only when every v11 row in it unsealed, so that file keeps all its v11
   rows and the basic start drops every one of them, not only the bad one. Any other re-seal failure (a crash, a store it cannot read, a browser
   it sees running, a missing python module) is `FAIL` and the profile is
   NOT started: a basic start would delete the rows, and they stay on disk
   for a retry. So is a store that `cookie-store.py` cannot read: it
   is not taken for "no v11 rows". Both scripts count the v11 rows of all
   three sealed files (`Cookies`, `Login Data`, `Login Data For Account`):
   a profile whose cookies are all v10 but whose `Login Data` holds a v11
   row is `libsecret` and is re-sealed too (SPL-9101).
4. Headless, unless the row is `visible` AND the run carries
   `MCP_BOT_OWNER_BROWSER=1` (SPL-8422: an agent never steals the owner's
   focus). The boot run never carries it.
5. The CDP port listens on 127.0.0.1 only, and a port another process holds
   is refused (`scripts/cdp-port.sh`, SPL-8931).
6. A profile whose browser already runs AND listens on its registry port is
   left as it is (`UP`); one that runs on another port is refused.

## 4. Register a profile, once

The registry is box-local and never committed: `MCP_BOT_HOME/profiles.tsv`
of the desktop user (`MCP_BOT_PROFILES` names another file). One row per
profile, blank-separated, `#` starts a comment line:

```text
# profile                     port  mode      store account=<label>  urls
cr-mail-example-c-001         9361  visible   basic account=mail     https://mail.google.com/mail/u/0/#inbox
cr-portal-c-002               9362  headless
```

- `profile`: the dir name under `MCP_BOT_HOME`, `cr-<what>-<agent id>`.
- `port`: take a free one from `bash csi-spl-orc/src/bash/features/mcp-bot/scripts/cdp-port.sh`.
- `mode`: `visible` for a profile the owner signs in to by hand, `headless`
  otherwise.
- `store`: `basic`, or leave it out (`auto` reads as `basic`).
- `account=<label>`: the Google account the profile is signed in to, a short
  label (not the address).

Then check the plan, as the desktop user:

```bash
cd csi-spl-orc && ./run -a do_spl_browser_profiles_relaunch
```

### 4.1 One profile per Google account

The rule: **one profile per Google account**; the registry says which with
`account=<label>`, one row per profile.

The evidence, and its limit:

- 2026-12-22 a second Google account added in the window of a profile already
  signed in to one account failed, so that account got its own profile
  (CDP 9356).
- On the box, every profile that reached a Gmail inbox showed the same one
  account at `mail/u/0`, `u/1` and `u/2` (a hash of the account compared,
  n=2 starts): no profile held two accounts to measure.
- Whether one basic-store profile keeps two Google accounts across a restart
  is NOT measured: it needs the owner to sign a second account in to one
  profile. Until it is, two accounts are two profiles.

## 5. Switch the existing profiles to basic, once

As the desktop user, inside the unlocked desktop session (the keyring must
answer), after each profile's seat is idle:

```bash
cd csi-spl-orc && ./run -a do_spl_browser_profiles_to_basic
```

The dry run lists `PLAN` for each profile with v11 rows; then:

```bash
cd csi-spl-orc && DRY_RUN=0 ./run -a do_spl_browser_profiles_to_basic
```

One line per profile: `BASIC` (nothing to do), `MIGRATE` (counts before and
after: cookie hosts, hosts a basic start reads, v10 and v11 rows), `SKIP`
(its browser runs: stop it once its seat is idle and run again; a registered
profile is restarted, re-sealed and started basic by
`PROFILES_ONLY=<it> PROFILES_RESTART=1 DRY_RUN=0 ./run -a do_spl_browser_profiles_relaunch`),
`WAIT` (keyring locked), `SIGNIN` (did not unseal with the keyring's key:
the owner signs in once more) or `FAIL` (the re-seal failed otherwise:
nothing re-sealed, fix the cause and run again). A profile with no cookie
prints no line; `DONE` counts it.

## 6. The owner signs in, once

The profile must run with a window for the sign-in. When a headless browser
of it already runs, `PROFILES_RESTART=1` stops that one first:

```bash
cd csi-spl-orc && MCP_BOT_OWNER_BROWSER=1 PROFILES_ONLY=cr-mail-example-c-001 PROFILES_RESTART=1 DRY_RUN=0 ./run -a do_spl_browser_profiles_relaunch
```

Sign in, tick "stay signed in" where the site offers it, and leave the
window open or close it. The cookies are sealed with the built-in key, the
same key every later start uses.

## 7. After a reboot

Nothing to do. The `@reboot` row `browser-profiles-boot`
(`csi-spl-orc/cnf/box-crons/box-crons.manifest`, installed by
`do_install_box_crons`) runs `src/bash/scripts/browser-profiles-boot-cron.sh`:

1. every registered profile starts headless at once, with the basic store;
2. a profile that still holds v11 rows (none, after section 5) waits,
   polling every 30 s, until the owner logs in to the desktop (the login
   unlocks the keyring), is re-sealed, then starts; it gives up after
   `BROWSER_PROFILES_BOOT_WAIT_SEC` (default 4 h) with rc 4;
3. the log is `<var>/browser-profiles/boot.log`, one `UP`, `START`,
   `MIGRATE`, `SIGNIN`, `WAIT`, `REFUSE` or `FAIL` line per profile.

**Install the cron row as the desktop user** (the user who owns
`MCP_BOT_HOME` and the profiles): the row lands in the crontab of whoever
runs `do_install_box_crons`, and run as another user it reads that user's
empty `MCP_BOT_HOME` and does nothing (`NONE`, rc 0).

The agents come back in tmux by their own boot path (`box-sessions-boot`) and
reach their browser on its CDP port. To start the profiles again by hand, at
any time:

```bash
cd csi-spl-orc && DRY_RUN=0 ./run -a do_spl_browser_profiles_relaunch
```

## 8. What survives a reboot, and what does not

| survives | does not |
|---|---|
| the profile dir: cookies, local storage, saved settings | open tabs and page state (the start opens the row's urls only) |
| persistent sign-ins (a cookie with an expiry): most webmail, portals with "stay signed in" | session-only sign-ins: a site that logs out when the browser closes (many banks, some admin consoles) signs in again after every reboot |
| sign-ins sealed with the built-in key | every v11 row of a file in which one row did not re-seal (`SIGNIN`): sign in once more |
| web sign-ins (cookies) and saved passwords, re-sealed | the browser's own Google account sign-in (Sync), see below |
| | a site's own idle or maximum session length |

The re-seal covers `Cookies`, `Login Data` and `Login Data For Account`.
It does not cover `Web Data`, whose `token_service.encrypted_token` (the
browser-level Google account sign-in, the one Sync uses) is sealed with the
same keyring key: under basic that token cannot be unsealed, so the browser
may show its account as signed out and ask for it once more. The web
sign-ins to Google sites are cookies and stay. Not measured on the box
(which profiles hold such a token is not counted); a profile that loses it
gets that one sign-in again by hand (section 6).

## 9. Exit codes and lines

`do_spl_browser_profiles_relaunch` exits 0 when every row is up (or planned,
in a dry run), 1 when a row was refused or failed, 2 on a bad setting, 4 when
rows still wait. `do_spl_browser_profiles_to_basic` exits 0 when every
profile is basic (or planned), 1 when one was skipped, failed or needs a sign-in, 2
on a bad setting, 4 when the keyring was locked. Their settings: the
actions' headers (`csi-spl-orc/src/bash/run/spl-browser-profiles-relaunch.func.sh`,
`spl-browser-profiles-to-basic.func.sh`). Tests:
`csi-spl-orc/src/bash/features/mcp-bot/tests/test-profiles-relaunch.sh` (a
stub browser and a stub re-seal, no real port) and `test-profile-to-basic.sh`
(a real re-seal round trip on a fixture, the one-shot, the boot cron
script).
