# AI automation of your own browser: Playwright MCP, the Playwright Extension and Claude (Linux and Windows)

This guide starts from a laptop with nothing installed, running Linux or
Windows. It ends with Claude Code or Claude Desktop driving the tabs of
the Chrome you already use. Every step comes from the official sources
listed in section 10, read on 2026-12-10. A step the sources do not cover
is marked **(unverified)**.

## 1. Benefits of this setup

- **Automate any browser session.** You can ask the AI in plain language
  to open pages, click, fill in and submit forms, read what a page shows,
  compare pages and take screenshots. Any site you can use in Chrome works
  the same way.
- **Your own logged-in browser.** In extension mode the AI works in the
  Chrome you already have open, with your sign-ins, cookies and open tabs.
  It does not start a new, empty browser. You do not hand the AI a
  password, and you do not log in again for each task.
- **You decide what it may touch.** On the first connection you pick the
  tabs, or the tab group, that the AI may control. Each AI client gets its
  own tab group, so you can always see what it is doing.
- **It saves time.** Repetitive web work becomes one request: checking
  dashboards, copying data between web apps, testing your own site,
  filling the same form again. You can watch it and stop it at any time.
- **Works with both Claude apps.** The same server and the same extension
  serve Claude Code (in a terminal) and Claude Desktop (the desktop app).

## 2. What it is

Three parts work together:

| part | what it does | where it runs |
|---|---|---|
| Claude Code or Claude Desktop | the AI client; it asks for browser actions | your laptop |
| `@playwright/mcp` | the Playwright MCP server from Microsoft; started by the client through `npx` with the `--extension` flag | your laptop (Node.js) |
| Playwright Extension | a Chrome extension from Microsoft that connects the server to your open Chrome tabs | your Chrome |

MCP (Model Context Protocol) is the open standard Claude uses to talk to
tools such as this server. The Chrome Web Store lists the extension as
**Playwright Extension**, offered by the Playwright Team, developer
Microsoft, version 0.7.0, updated December 8, 2026. In use it also shows
the name Playwright MCP Bridge **(not in the store listing; seen in use)**.

The flow, as a Graphviz DOT diagram:

```dot
digraph playwright_extension_flow {
  rankdir=LR;
  node [shape=box, style="rounded,filled", fillcolor="#eef3fb", fontname="Helvetica"];
  edge [fontname="Helvetica", fontsize=10];

  client  [label="Claude Code\nor Claude Desktop"];
  server  [label="@playwright/mcp\n(npx, --extension)"];
  ext     [label="Playwright Extension\n(in Chrome)"];
  tabs    [label="Your Chrome tabs\n(your sign-ins)"];
  you     [label="You", shape=ellipse, fillcolor="#fff4d6"];
  token   [label="PLAYWRIGHT_MCP_EXTENSION_TOKEN\n(optional)", shape=note, fillcolor="#f3f3f3"];

  client -> server [label="MCP (stdio)"];
  server -> ext    [label="connect"];
  ext    -> you    [label="first time: approve,\npick tabs", style=dashed];
  you    -> ext    [label="approve", style=dashed];
  ext    -> tabs   [label="controls only\nthe chosen tabs"];
  token  -> server [label="skips the approval\nprompt", style=dotted];
}
```

## 3. Prerequisites

You need:

- A laptop with 64-bit Linux or Windows. Claude Code supports Windows 10
  1809 or later, Ubuntu 20.04 or later, Debian 10 or later and Alpine
  Linux 3.19 or later, with 4 GB of RAM or more.
- Google Chrome (Microsoft Edge or Chromium also work with the extension).
- Node.js 20 or newer: `@playwright/mcp` requires it (version 0.0.86 on
  npm on 2026-12-10). The current Node.js LTS is v26.15.0.
- A Claude account. Claude Code needs a Pro, Max, Ultra, Team or
  Enterprise plan; chat in Claude Desktop is available on every plan.

### 3.1 Node.js on Windows

Download the Windows Installer (`.msi`) of the LTS version from
https://nodejs.org/en/download and run it. Node.js recommends the `.msi`
for a system-wide install. Then open a new PowerShell window and check
the version:

```powershell
node --version
```

The answer must be `v20` or higher.

### 3.2 Node.js on Linux

Node.js shows nvm (the Node Version Manager) for Linux. Install nvm:

```bash
curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.41.0/install.sh | bash
```

Load it in the current shell, without restarting it:

```bash
\. "$HOME/.nvm/nvm.sh"
```

Install Node.js 26, the current LTS:

```bash
nvm install 26
```

Check the version:

```bash
node --version
```

The answer must be `v20` or higher. `npx` comes with Node.js; check it too:

```bash
npx --version
```

### 3.3 Chrome on Windows

Download Chrome from https://www.google.com/chrome/, open the downloaded
file and follow the instructions. If asked, select **Run** and then
**Yes**.

### 3.4 Chrome on Linux

Download Chrome from https://www.google.com/chrome/. Chrome for Linux
needs 64-bit Ubuntu 18.04+, Debian 10+, openSUSE 15.5+ or Fedora Linux
39+. Pick the `.deb` package for Debian or Ubuntu, or the `.rpm` package
for Fedora or openSUSE, and open it with your software installer. You
need the administrator password. Chrome adds itself to your package
manager, so it stays up to date.

## 4. Install the extension in Chrome

The steps are the same on Linux and Windows.

1. Open the extension's page in the Chrome Web Store:
   https://chromewebstore.google.com/detail/playwright-extension/mmlmfjhmonkocbjadbfplnigmagldckm
2. Check that it is **Playwright Extension** by Microsoft. Other
   extensions with similar names are not Microsoft's.
3. Select **Add to Chrome**, then **Add extension** if Chrome asks.
4. Pin the extension: select the puzzle-piece icon to the right of the
   address bar, then the pin next to Playwright Extension. Its icon opens
   the **Manage clients** page (section 8). **(The pin steps are Chrome's
   usual menu, not in the sources above: unverified.)**

## 5. Connect Claude Desktop

### 5.1 Install Claude Desktop on Windows

Download Claude Desktop for Windows from https://claude.com/download and
run the installer.

### 5.2 Install Claude Desktop on Linux

Claude Desktop for Linux is in beta. It supports Debian-based
distributions: Ubuntu 22.04 or later, or Debian 12 or later, on x86_64 or
arm64. On Fedora, RHEL or Arch, use Claude Code (section 6) instead.

Install curl and gnupg if they are missing:

```bash
sudo apt install curl gnupg
```

Download Anthropic's package signing key:

```bash
sudo curl -fsSLo /usr/share/keyrings/claude-desktop-archive-keyring.asc https://downloads.claude.ai/claude-desktop/key.asc
```

Show the key. Its only fingerprint must be
`31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE`:

```bash
gpg --show-keys /usr/share/keyrings/claude-desktop-archive-keyring.asc
```

Add the package repository:

```bash
echo "deb [arch=amd64,arm64 signed-by=/usr/share/keyrings/claude-desktop-archive-keyring.asc] https://downloads.claude.ai/claude-desktop/apt/stable stable main" | sudo tee /etc/apt/sources.list.d/claude-desktop.list
```

Install Claude Desktop:

```bash
sudo apt update && sudo apt install claude-desktop
```

Start it from your applications menu (**Claude**) or with
`claude-desktop`. It does not update itself on Linux: run
`sudo apt update && sudo apt upgrade` from time to time.

### 5.3 Add the server to the config file

In Claude Desktop, open **Settings**, then the **Developer** tab, then
**Edit Config**. This creates the file `claude_desktop_config.json` if it
does not exist and shows where it is:

| system | config file |
|---|---|
| Windows | `%APPDATA%\Claude\claude_desktop_config.json` |
| Linux | `~/.config/Claude/claude_desktop_config.json` |

The Linux path comes from the MCP documentation. The Claude Desktop Linux
beta page does not mention MCP or this file **(unverified on the Linux
beta)**.

Put this in the file. If the file already has an `mcpServers` block, add
only the `playwright-extension` entry to it:

```json
{
  "mcpServers": {
    "playwright-extension": {
      "command": "npx",
      "args": [
        "@playwright/mcp@latest",
        "--extension"
      ]
    }
  }
}
```

Save the file, then quit Claude Desktop completely (from the menu, not
only by closing the window) and start it again. The server appears in the
app's connector or tool list **(the exact place in the app: unverified)**.

## 6. Connect Claude Code

### 6.1 Install Claude Code on Windows

In PowerShell:

```powershell
irm https://claude.ai/install.ps1 | iex
```

Or, in CMD:

```bat
curl -fsSL https://claude.ai/install.cmd -o install.cmd && install.cmd && del install.cmd
```

Git for Windows (https://git-scm.com/downloads/win) is recommended, so
Claude Code can use its Bash tool. Without it, Claude Code uses
PowerShell.

### 6.2 Install Claude Code on Linux

```bash
curl -fsSL https://claude.ai/install.sh | bash
```

### 6.3 Check the install

Open a new terminal, then:

```bash
claude --version
```

### 6.4 Add the server

This adds the server for all your projects (`--scope user`). The `--`
separates Claude Code's own options from the command that starts the
server. The command is the same on Linux and Windows:

```bash
claude mcp add --scope user playwright-extension -- npx @playwright/mcp@latest --extension
```

Without `--scope user` the server is added to the current project only
(scope `local`, the default). To share it with a project's team instead,
use `--scope project`: Claude Code then writes it to `.mcp.json` in the
project's root, in the same `mcpServers` format as section 5.3.

Check that it connects:

```bash
claude mcp list
```

The line for `playwright-extension` should say `Connected`. Inside a
Claude Code session, the `/mcp` command shows the same.

## 7. First test

1. Open Chrome and a tab you are happy to let the AI use, for example
   https://example.com.
2. In Claude Code or Claude Desktop, ask: *Use the playwright-extension
   tools to tell me the title of the page open in my browser.*
3. On the first connection the extension opens a page in Chrome. There
   you approve the connection and pick what the client may control: a
   whole tab group or some tabs. If you pick nothing, the client gets a
   new blank tab. The approval is one click; in extension 0.7.0 the button
   reads **Allow** **(the label is not in the documentation; seen in
   use)**.
4. Claude answers with the page title. The tabs it controls are in a tab
   group of their own.

If it works, try a real task, for example: *Open my web mail in a new tab
and list the subjects of the five newest messages.*

## 8. The token (optional) and security

### 8.1 What the AI can see and do

Read this before you approve a connection. **Full automation of your
logged-in browser gives the AI your sessions.** In the tabs you grant, it
acts as you: it can read what you can read, and click, send, buy or
delete what you can.

- A client can reach only the tabs it owns: the tabs you selected, the
  tabs it opened, and tabs you drag into its group.
- A client **can read browser-wide data, such as cookies**. It cannot
  change browser-wide state: adding or clearing cookies and granting
  permissions are refused.
- The server's `--allowed-origins` and `--blocked-origins` options are
  **not a security boundary**, per the Playwright MCP documentation.

### 8.2 When to allow, and how to limit it

- Approve only a connection you started yourself, from a client you
  trust, for a task you asked for.
- Give it the fewest tabs the task needs, or let it start from a new
  blank tab.
- Stay with the browser and watch the tab group while it works. Ask it to
  stop, or disconnect it (8.4), if it does something you did not ask for.
- Best: use a separate Chrome profile for automation, signed in only to
  the sites the AI needs. The extension and its token are per profile. The
  server connects to the profile named `Default` unless you add
  `--profile-dir-name "<profile directory>"` to its arguments.

### 8.3 The token: skip the approval prompt

Without a token you approve each new connection by hand. With a token,
the extension accepts the client without asking.

1. Select the extension's icon. The **Manage clients** page opens.
2. Copy the `PLAYWRIGHT_MCP_EXTENSION_TOKEN` value shown there.
3. Give it to the server. For Claude Desktop, add an `env` block next to
   `args` in `claude_desktop_config.json`, then restart the app:

```json
{
  "mcpServers": {
    "playwright-extension": {
      "command": "npx",
      "args": [
        "@playwright/mcp@latest",
        "--extension"
      ],
      "env": {
        "PLAYWRIGHT_MCP_EXTENSION_TOKEN": "<YOUR_TOKEN>"
      }
    }
  }
}
```

For Claude Code, remove the server and add it again with the token:

```bash
claude mcp remove playwright-extension
```

```bash
claude mcp add --scope user --env PLAYWRIGHT_MCP_EXTENSION_TOKEN=<YOUR_TOKEN> playwright-extension -- npx @playwright/mcp@latest --extension
```

The token is a password to your browser. Anyone who has it can connect a
client without being asked. Keep it out of shared files: never put it in
a project's `.mcp.json` that goes into version control.

### 8.4 How to revoke

- **One client:** on the **Manage clients** page, disconnect it. Its tab
  group stays, greyed out.
- **The token:** on the same page, rotate the token. The old one stops
  working; give the new one only to the clients that should keep it.
- **The server:** in Claude Code, `claude mcp remove playwright-extension`;
  in Claude Desktop, delete its entry from `claude_desktop_config.json`
  and restart the app.
- **Everything:** in Chrome, open the menu (three dots) > **Extensions** >
  **Manage extensions** and turn the Playwright Extension off, or
  **Remove** it.

## 9. Troubleshooting

| problem | what to do |
|---|---|
| `node` or `npx` is not found | Install Node.js (3.1 or 3.2) and open a **new** terminal. On Linux with nvm, run `\. "$HOME/.nvm/nvm.sh"` first. |
| Node.js is older than 20 | `@playwright/mcp` needs Node.js 20 or newer. Install the LTS (3.1 or 3.2). |
| Claude Desktop does not show the server | Check the JSON (commas, brackets). Quit the app completely and start it again. Read the logs (below). |
| `claude mcp list` says `Failed to connect` | Run `npx @playwright/mcp@latest --version` in the same terminal to see whether npx can start it **(the `--version` flag: unverified)**. |
| On native Windows, Claude Code cannot start `npx` | Try `cmd /c` before the command: `claude mcp add --scope user playwright-extension -- cmd /c npx @playwright/mcp@latest --extension` **(unverified: not found in the current Claude Code docs)**. |
| No approval page opens in Chrome | Chrome must be running, with the Playwright Extension on, in the profile the server connects to (`Default` unless `--profile-dir-name` is set). |
| A page cannot be controlled | Chrome cannot debug a page that holds a frame with a restricted address (`chrome://`, `chrome-extension://` or a custom scheme). Another extension that adds frames to every page can cause it: turn that extension off for the site, or use a profile without it. |
| The token stopped working | It was rotated, or it belongs to another Chrome profile. Copy the current one from **Manage clients** (8.3). |

The Claude Desktop logs: `mcp.log` holds the MCP connection log, and
`mcp-server-<name>.log` each server's error output.

| system | log folder |
|---|---|
| Windows | `%APPDATA%\Claude\logs` |
| Linux | `~/.config/Claude/logs` |

On Windows, show the MCP logs in PowerShell:

```powershell
type "$env:AppData\Claude\logs\mcp*.log"
```

On Linux:

```bash
cat ~/.config/Claude/logs/mcp*.log
```

## 10. Sources

Read on 2026-12-10:

- Playwright MCP server (README, `--extension`): https://github.com/microsoft/playwright-mcp
- Playwright Extension (install, token, Manage clients, security, troubleshooting): https://github.com/microsoft/playwright/tree/main/packages/extension
- The extension in the Chrome Web Store: https://chromewebstore.google.com/detail/playwright-extension/mmlmfjhmonkocbjadbfplnigmagldckm
- `@playwright/mcp` version and Node.js requirement: https://registry.npmjs.org/@playwright/mcp/latest
- Claude Code install and requirements: https://code.claude.com/docs/en/setup
- Claude Code and MCP (`claude mcp add`, scopes, `.mcp.json`): https://code.claude.com/docs/en/mcp
- Claude Desktop and local MCP servers (config file, logs): https://modelcontextprotocol.io/docs/develop/connect-local-servers
- Claude Desktop download and plans: https://claude.com/download
- Claude Desktop on Linux (beta): https://code.claude.com/docs/en/desktop-linux
- Node.js download and LTS: https://nodejs.org/en/download
- nvm: https://github.com/nvm-sh/nvm
- Install Chrome: https://support.google.com/chrome/answer/95346
- Add, turn off and remove Chrome extensions: https://support.google.com/chrome_webstore/answer/2664769

<!-- public: true -->
