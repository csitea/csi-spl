# mcp-bot — a browser for AI agents, one profile per agent

> Generated from qto doc `dbc7ebea-31d6-4baf-92fb-2197905f5ef4`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

`scripts/mcp-start-chrome.sh` (the agents' `chrome` MCP) and
`scripts/mcp-start.sh` (their `firefox` MCP) are the stdio entrypoints of a
Playwright MCP server (`@playwright/mcp`). Each agent gets its own browser
profile, so N agents can hold N browsers at once.

Ported from the box engine's mcp-bot feature, which is frozen for harness
work (the Firefox launcher and its profile reaper in spec 069 lane Y1). This
copy is canonical.

<a id="ws-doc-9f1ee716-1cdd-467b-b963-8f7f0eabdb73"></a>
## 1. Layout

| path | role |
|---|---|
| `scripts/mcp-start-chrome.sh` | the entrypoint: picks the profile, writes the per-agent config, runs the server behind the idle relay |
| `scripts/mcp-start.sh` | the Firefox entrypoint: clones the base profile `ff-profile` per agent, runs the server under the desktop session |
| `scripts/mcp-start-chromium-ext.sh` | the owner's browser seat: drives tabs of his running Chromium through the Playwright extension; refuses without `MCP_BOT_OWNER_BROWSER=1` (section 3) |
| `scripts/chromium-only.py` | makes a seat config run Chromium, never Google Chrome; run by `mcp-start-chrome.sh` and the install step y1 (section 3) |
| `scripts/cdp-port.sh` | picks a free CDP port for a browser started with `--remote-debugging-port`, or refuses a held one (section 6) |
| `scripts/profiles-relaunch.sh`, `scripts/cookie-store.py` | start every registered named profile again on its CDP port with its sign-ins, e.g. after a reboot; run by `do_spl_browser_profiles_relaunch` and the `@reboot` row `browser-profiles-boot` (section 7) |
| `scripts/profiles-to-basic.sh`, `scripts/profile-to-basic.py` | the one-shot switch of the named profiles from the keyring to the built-in key: re-seals their v11 rows as v10 so the sign-ins stay; run by `do_spl_browser_profiles_to_basic` (section 7) |
| `scripts/seat-headless.py` | rewrites the live configs headless and drops owner-browser entries from agent seat configs; run by `do_spl_mcp_seat_headless` (section 3) |
| `lib/headless.inc.sh` | `_mcp_bot_headless`, the one headless decision both launchers make |
| `scripts/reap-profiles.sh` | removes retired `ff-profile-<ID>` clones; run by `mcp-start.sh` on every start (`MCP_BOT_REAP=0` turns it off) |
| `assets/mcp-config-chrome.json`, `assets/mcp-config.json` | base `@playwright/mcp` configs; `__MCP_BOT_HOME__` is replaced at install |
| `tests/run-all-tests.sh` | every test; each builds its own `MCP_BOT_HOME` under a tmp dir |

Runtime state lives under `MCP_BOT_HOME` (default `~/.local/mcp-bot`) of the
desktop user and is never committed: `cr-profile-<ID>/` per agent,
`run/mcp-config-chrome-<ID>.json`, `run/chrome-activity-<PID>` stamps.

<a id="ws-doc-653b7c57-7cf1-4758-b7b3-8f6da8dc8cb8"></a>
## 2. Install

<a id="ws-doc-87007a51-ed3d-4338-bf00-93b00fec3979"></a>
### 2.1 Link the entrypoints and seed the configs

`spool-install/install.sh` does it, run as the desktop user (step
`spool-install/steps/y1-mcp-bot.sh`): `mcp-start.sh`, `mcp-start-chrome.sh`
and `reap-profiles.sh` in `MCP_BOT_HOME` become symlinks into this checkout
(a link pointing elsewhere is repointed, a regular file is left alone and
reported), and a missing base config is seeded from `assets/`. A live config
is never rewritten. `SPOOL_INSTALL_MCP_BOT=0` skips the step. The plan alone:

```bash
bash csi-spl-orc/src/bash/features/spool-install/install.sh --dry-run --no-seat --cli none
```

<a id="ws-doc-354768ad-de9b-4e6b-abc1-17d0cda00ddc"></a>
### 2.2 Harness entry

The agent user runs the entrypoint as the desktop user (`<BOX_USER>`) and
forwards its id, in the agent CLI's MCP config:

```json
"chrome": {"type": "stdio", "command": "sudo",
           "args": ["-u", "<BOX_USER>", "-H", "--preserve-env=MCP_BOT_AGENT_ID",
                    "<MCP_BOT_HOME>/mcp-start-chrome.sh"]}
```

The `firefox` entry is the same with `<MCP_BOT_HOME>/mcp-start.sh`.

A running agent picks up a changed entrypoint only when its CLI restarts.

<a id="ws-doc-2aa53021-5848-4d73-b9e5-62ffc6f53b9d"></a>
## 3. Profile per agent

First match wins: `MCP_BOT_CHROME_PROFILE` (explicit dir), `MCP_BOT_AGENT_ID`
(`cr-profile-<ID>`), an ancestor `claude --name <ID>` or `spawn-*.sh <ID>`,
else an ephemeral `cr-profile-pid<PID>` removed when the server exits.
`MCP_BOT_AGENT_ID=base` selects the base profile `cr-profile` itself.

Profiles start empty (no base-profile clone unless `cr-profile/` exists).
Every start removes `cr-profile-*` dirs unused for `MCP_BOT_CHROME_TTL_DAYS`
(default 14) that no live browser holds.

Every agent seat's browser is Chromium, never Google Chrome (owner HUM-10
msg 80caa015, 2026-12-21: "YOU MUST USE ONLY CHROMIUM MCP INSTANCES NOT
CHROME"; the rule's home: `csi-spl-doc/doc/md/fleet-rules-index.md` section
2). `scripts/chromium-only.py` makes every seat config run
`MCP_BOT_CHROMIUM_BIN` (default `/usr/bin/chromium`, the shipped base
config's `executablePath`): a Google Chrome or Edge `launchOptions.channel`
is dropped and an `executablePath` that is missing or names Google Chrome is
replaced, so a live base config still on `channel chrome` yields a Chromium
seat. `mcp-start-chrome.sh` runs it on every start and refuses to start the
server when the Chromium binary is Google Chrome (exit 8) or missing (exit
9); never a fallback to Google Chrome. The install step y1 rewrites a live
base config the same way (DRY=1 plans it) and refuses a Google Chrome
`MCP_BOT_CHROMIUM_BIN` (rc 8).
"Google Chrome" is a path (or its link target) under `/opt/google/` or a
binary named `google-chrome*`. A binary named just `chrome` elsewhere is a
Chromium build (the GitHub runner's `/usr/bin/chromium` links to
`/usr/local/share/chromium/chrome-linux/chrome`, Playwright ships
`chromium-*/chrome-linux/chrome`) and is accepted (SPL-8898). Tests never
reach a host browser: they set `MCP_BOT_CHROMIUM_BIN` to a stub in their tmp
dir.

Every agent seat's browser is headless and never drives the owner's browser
(SPL-8422, owner 2026-12-18: "WHY YOU KEEP STEALING MY FOCUS"). Both
launchers write `launchOptions.headless=true` into every config they write,
the base profile's included (`run/mcp-config-base.json`,
`run/mcp-config-chrome-base.json`), whatever the base config says; a headless
Firefox gets no Wayland session.

The one exception is the owner's: **`MCP_BOT_OWNER_BROWSER=1`** in the
server's env, set only when the owner asks for a browser he can see. With it,
`MCP_BOT_CHROME_HEADLESS=0` or `MCP_BOT_FIREFOX_HEADLESS=0` opens a window,
and `scripts/mcp-start-chromium-ext.sh` (the owner-Chrome Playwright seat,
`--extension`) starts; without it a headed switch runs headless and logs why,
and the extension launcher exits 7. No agent seat config carries the switch.

Configs already on a box are rewritten by a named action, dry run by
default: `cd csi-spl-orc && AGENT_USER=<agent user> ./run -a do_spl_mcp_seat_headless`
prints one line per headed config and per owner-browser entry (an
`--extension` server, the extension launcher, or the owner's Chrome or
Chromium profile) in the agent user's CLI configs, then the before and after
counts; `DRY_RUN=0` writes them and keeps each changed agent config as
`<file>.bak-<ts>`. A running agent CLI picks the change up on its restart.
`install.sh --fleet`, run as the agent user, drops the same owner-browser
entries from agy's, claude's and qwen's MCP configs on every run
(`spool-install/steps/y21-agent-browser-mcp.sh`, SPL-8554; owner
2026-12-19: an agent opens Chromium, "NOT chrome"), so a hand-added
`--extension` relay does not outlive the next install.

<a id="ws-doc-6372ff4a-f784-49b6-bac8-f05bfa9f15e4"></a>
## 4. Idle timeout

A browser nobody drives is closed. Measured 2026-10-01: an agent's headless
Chrome sat on a page with a WebGL animation for 3h43m after its last tool
call, rendering in software on ~5 cores (19.6 CPU-hours), and the box ran at
load 159 on 16 cores.

The agent's stdio is a socket, which keeps no last-write time, so a relay in
front of the server stamps `run/chrome-activity-<PID>` on every client
request. A watchdog closes this profile's main Chrome process once the stamp
is older than the limit. The MCP server stays up and starts a new browser on
the next tool call: the profile (cookies, logins) survives, open tabs and
page state do not.

| variable | default | meaning |
|---|---|---|
| `MCP_BOT_CHROME_IDLE_MIN` | 15 | idle minutes before the browser is closed; 0 disables the watchdog |
| `MCP_BOT_CHROME_IDLE_SEC` | from `_MIN` | the same in seconds, wins over `_MIN` |
| `MCP_BOT_CHROME_IDLE_POLL_SEC` | 60 | how often the watchdog checks |

Each close is logged to stderr (the CLI's MCP server log) as
`idle <N>s >= <limit>s: closing browser pid <PID>`.

<a id="ws-doc-549241b2-a879-474b-87a7-3f87cc38ce8f"></a>
## 5. Tests

`tests/test-install-links.sh` runs the install step in a sandbox `HOME`
seeded with links into a stand-in engine, and checks that all three
entrypoints end up resolving into this checkout. `tests/test-reap-profiles.sh`
is the reaper's suite (master guard, liveness, age).
`tests/test-seat-headless.sh` proves a generated seat config is headless and
runs no `--extension` server, that only `MCP_BOT_OWNER_BROWSER=1` opens a
window or starts the extension launcher, and the dry run and the write of
`do_spl_mcp_seat_headless`. The install half, the spool-install step
`y21-agent-browser-mcp.sh`, is gated by
`../spool-install/tests/test-y21-agent-browser-mcp.sh`.

`tests/test-chromium-only.sh` proves the shipped config and every seat
config run Chromium, that a base config on Google Chrome is rewritten, that a
config already on Chromium is left byte for byte, and the refusals of the
launcher and of y1.

`tests/test-cdp-port.sh` holds a port with its own listener on 127.0.0.1
only and on [::1] only (ephemeral ports, stopped by pid at exit) and checks
that `scripts/cdp-port.sh` refuses both, names the holder pid and accepts a
free port; fixture tables cover the wildcard and v4-mapped listeners, IPv6
off, an unreadable table and a PATH with no `ss` or `lsof`.

`tests/test-chrome-idle.sh` needs no browser: a fake `npx` records the bytes
the server is sent, and sleeping processes carrying `--user-data-dir` stand in
for Chrome. It checks byte-exact relaying, activity keeping the browser up,
the idle close and its scope (main process of this profile only), clean exit
on stdin EOF and on SIGTERM, and that `IDLE_SEC=0` starts no watchdog.

```bash
bash csi-spl-orc/src/bash/features/mcp-bot/tests/run-all-tests.sh
```

<a id="ws-doc-6b19379f-5eb4-4fc2-a8c5-4634c45b5fdb"></a>
## 6. A CDP port for a browser started by hand

The MCP seats above talk to their browser over a pipe and open no port. A
seat that starts Chromium itself with `--remote-debugging-port` (a visible
browser the owner signs in to, then driven with `connectOverCDP`) takes its
port from `scripts/cdp-port.sh`, never from a number it chose:

```bash
PORT=$(bash csi-spl-orc/src/bash/features/mcp-bot/scripts/cdp-port.sh) || exit 1
chromium --user-data-dir=<its own profile> --remote-debugging-port="$PORT" ...
```

Why (SPL-8931, 2026-12-21, n=1): a seat started Chromium on port 9355 while
another seat's Chromium already listened on 127.0.0.1:9355. The new browser
bound only [::1]:9355, and the seat's `GET /json/list` on 127.0.0.1 read the
other seat's tabs, so it could have driven that browser and its signed-in
profile.

A port is free only when nothing listens on it on 127.0.0.1 AND on [::1]; a
wildcard (`0.0.0.0`, `[::]`) or v4-mapped (`::ffff:127.0.0.1`) listener holds
it too. With no argument the helper prints the first free port of
`MCP_BOT_CDP_PORT_MIN`..`MCP_BOT_CDP_PORT_MAX` (default 9300..9399); with a
port it prints that port when free, else one `ERROR` line naming the address
and the holder pid (when readable) and exits 2. Exit 3: no free port in the
range; 4: a bad argument; 5: `/proc/net/tcp` is unreadable, so it refuses
rather than hand out an unchecked port. It only reads the kernel's listen
tables (`/proc/net/tcp`, `/proc/net/tcp6`): it never binds or connects to a
port and needs neither `ss` nor `lsof`. With no `tcp6` table (IPv6 off)
nothing can listen on [::1], so that half counts as free and it says so in
one `INFO` line.

<a id="ws-doc-66e43d79-d91e-4259-a887-6c9e9e089c71"></a>
## 7. Named profiles after a reboot

A browser started by hand (section 6) is not relaunched by anything after a
reboot, and a profile started again the wrong way loses its sign-ins:
Chromium seals cookies with the desktop keyring's key or its built-in one,
and deletes the ones it cannot unseal (measured 2026-12-22, SPL-9074). The
owner runs every profile without the keyring (msgs ae09d7c9, 600288e5):
`do_spl_browser_profiles_to_basic` re-seals the keyring rows once, and every
start is `--password-store=basic`. Register a profile once in
`MCP_BOT_HOME/profiles.tsv`; `do_spl_browser_profiles_relaunch` starts it
again, and the `@reboot` row `browser-profiles-boot` does it after every
reboot. How to register a profile,
how the owner signs in once, and what survives a reboot:
[browser-profiles-reboot.md](../../../../../csi-spl-doc/doc/md/browser-profiles-reboot.md).
