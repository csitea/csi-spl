# mcp-bot: Playwright extension mode on a running Chromium

Spec 069 adds a fourth browser entrypoint to `csi-spl-orc/src/bash/features/mcp-bot`.
`scripts/mcp-start-chromium-ext.sh` runs `@playwright/mcp` in `--extension`
mode against a Chromium that a person started and is signed in to. The
Playwright Extension in that browser connects the server to the person's
tabs, and each client gets its own tab group. This works the same way as the
extension setup in Google Chrome, and nothing is restarted.

## 1. Why a shim is needed

Read in `@playwright/mcp` 0.0.79 (`playwright-core/lib/coreBundle.js`,
`CDPRelayServer._openConnectPageInBrowser`): in extension mode the server
starts no browser. It spawns `<executable> [--no-sandbox] chrome-extension://<id>/connect.html?...`
and waits for the extension to dial back. It passes no `--user-data-dir`,
and the extension options come only from `--browser`, `--executable-path`
or their `PLAYWRIGHT_MCP_*` env twins. The config file is not used for them.
With plain `chromium` as the executable, the connect page would open in the
user's default profile and miss the browser the agent is meant to drive.

`scripts/chromium-ext-open.sh` is given as `--executable-path`. It:

1. refuses (exit 3) unless a live main browser process (no `--type=`) holds
   `--user-data-dir=$MCP_BOT_EXT_USER_DATA_DIR`. It never starts a browser
   on someone's profile.
2. drops every switch and keeps only the URLs.
3. runs `$MCP_BOT_EXT_BROWSER --user-data-dir=<dir> <url>`. Chromium's
   single-instance handoff opens the URL as a new tab in the running window.

## 2. What it does not do

The launcher creates, clones and reaps no profile, and it has no idle
watchdog. `mcp-start-chrome.sh` closes an idle browser it owns, but this
browser belongs to a person, so closing it would close their window.

## 3. Use

1. In the running Chromium, install the Playwright Extension from the Chrome
   Web Store (id `mmlmfjhmonkocbjadbfplnigmagldckm`). A Debian `chromium` must
   run with `--enable-remote-extensions` for the store to install it.
2. Add the harness entry. Run it as the user that owns the browser:

```json
"chromium-ext": {"type": "stdio", "command": "sudo",
  "args": ["-u", "<BOX_USER>", "-H",
           "--preserve-env=MCP_BOT_OWNER_BROWSER,MCP_BOT_EXT_USER_DATA_DIR,PLAYWRIGHT_MCP_EXTENSION_TOKEN",
           "<MCP_BOT_HOME>/mcp-start-chromium-ext.sh"]}
```

3. Set `MCP_BOT_OWNER_BROWSER=1` and set `MCP_BOT_EXT_USER_DATA_DIR` to that
   browser's `--user-data-dir`. The launcher refuses to start without either
   one. Without `MCP_BOT_OWNER_BROWSER=1` it exits 7 (SPL-8422): this seat
   drives a browser the owner sees, so only the owner sets the switch, for
   a seat the owner asked for. No agent seat config carries it, and
   `do_spl_mcp_seat_headless` removes every `--extension` entry from agent
   seat configs. Every `install.sh --fleet` run as the agent user drops them
   too (step `y21-agent-browser-mcp.sh`, SPL-8554), with any entry on the
   owner's Chrome or Chromium profile: an agent that needs a browser opens
   its own headless Chromium profile (`cr-profile-<ID>`), never the owner's
   Chrome (owner, 2026-12-19).
4. Without a `PLAYWRIGHT_MCP_EXTENSION_TOKEN`, the person clicks **Allow** in
   the browser on each new connection and picks the tab group the agent may
   use. A token skips that prompt. It is a secret, so keep it only in the
   relay's environment. Use one client per token at a time.

| variable | default | meaning |
|---|---|---|
| `MCP_BOT_OWNER_BROWSER` | unset, required | `1` = the owner asked for this seat; anything else exits 7 |
| `MCP_BOT_EXT_USER_DATA_DIR` | none, required | the running browser's profile dir |
| `MCP_BOT_EXT_BROWSER` | `/usr/bin/chromium` | the browser binary the shim hands the URL to |
| `PLAYWRIGHT_MCP_EXTENSION_TOKEN` | unset | skips the Allow prompt |
| `PLAYWRIGHT_MCP_VERSION` | `0.0.79` | the server version |

`spool-install` step `y1-mcp-bot.sh` links the launcher into `MCP_BOT_HOME`
like the other entrypoints.

## 4. Tests

`csi-spl-orc/src/bash/features/mcp-bot/tests/test-chromium-ext.sh` needs no
browser and no server. A fake `npx` and a fake browser record their
arguments, and sleeping processes that carry `--user-data-dir` stand in for
Chromium. It checks:

- the launcher refuses without the profile dir;
- the server arguments and env;
- the token value is never logged;
- the shim refuses when only a child process or another profile's browser
  is running;
- the shim passes only the URL, with the profile added.

It runs with `MCP_BOT_OWNER_BROWSER=1` set. The refusal without it (exit 7,
no server started) is checked in
`csi-spl-orc/src/bash/features/mcp-bot/tests/test-seat-headless.sh`.
