# Keep a signed-in browser tab alive

Owner order, 2026-12-30 (HUM-10, msgs a5c54efc, 584ef054): a site that signs
the owner out for inactivity gets a real click and F5 every minute, until the
owner says to sign out. SPL-10112.

**Rule:** an agent that holds a session of the owner (a signed-in tab of a
bank, an insurer or any portal) keeps it alive with this action, never with a
script of its own. The rule's line: `fleet-rules-index.md` section 2.

## 1. What it does

`do_spl_browser_keepalive` (`csi-spl-orc/src/bash/run/spl-browser-keepalive.func.sh`,
engine `spl-browser-keepalive.py` beside it) drives ONE tab of a running
Chromium over its DevTools port. Every `KEEPALIVE_INTERVAL` seconds (60), and
never paused:

1. the tab is brought to the front when it is not visible (only then, so a
   window already in front is never raised again);
2. a session warning (`KEEPALIVE_WARN_RE`) inside a VISIBLE dialog
   (`dialog[open]`, `[role=dialog]`, `[role=alertdialog]`,
   `[aria-modal=true]`) gets that dialog's own continue button
   (`KEEPALIVE_CONTINUE_RE`) pressed; the same words anywhere else on the
   page, next to a form's "Continue", are never acted on, HOLD fresh or not;
3. a trusted click (CDP `Input.dispatchMouseEvent`) on a free spot: no link,
   button, field, menu, dialog or pointer cursor under it; a hidden dialog
   does not count as open;
4. proof: the page's own capture listener counted one more trusted
   `mousedown`;
5. F5, then a wait for the page's load event; while the HOLD file was
   touched less than `KEEPALIVE_HOLD_MAX_AGE` (120 s) ago, click only.

One log line per tick in `<state dir>/keepalive.log`:

    2026-12-30T12:00:00Z tick click=(31,49) trusted=yes f5=yes
    2026-12-30T12:01:00Z tick click=(31,49) trusted=yes f5=no(hold-fresh-12s)

It never opens, closes or navigates a tab, never types, and never signs in or
out. Outside `KEEPALIVE_INSIDE` (the sign-in page, another address) it gives
no input at all.

## 2. Alerts

One spool message (kind blocker) to `KEEPALIVE_ALERT_TO` per fault; the same
fault alerts again only after a tick without it:

| fault | when |
|---|---|
| `no-click` | no free spot, or a visible dialog covers the page |
| `click-lost` | the click did not arrive as a trusted event |
| `late` | a tick ran more than `KEEPALIVE_LATE` (90 s) after the one before |
| `session-warning` | a session warning was shown (its button pressed, or none found) |
| `outside` | the tab is outside `KEEPALIVE_INSIDE`, before or after F5 |
| `tab-gone` | the tab is closed |
| `error` | a tick failed (the loop goes on) |

## 3. Commands

### 3.1 Start it as a systemd user unit

Find the tab id first (`curl -s http://127.0.0.1:<port>/json/list`), or give
an address prefix that matches exactly one tab. Dry run unless `DRY_RUN=0`.

```bash
cd csi-spl-orc && KEEPALIVE_CMD=start KEEPALIVE_NAME=<name> KEEPALIVE_PORT=<port> KEEPALIVE_TAB=<tab id> KEEPALIVE_INSIDE=https://<host>/<signed-in path>/ KEEPALIVE_HOLD=/var/tmp/<dir>/HOLD KEEPALIVE_ALERT_TO=<holder>@<box> KEEPALIVE_ALERT_FROM=<your id> DRY_RUN=0 ./run -a do_spl_browser_keepalive
```

Run it as the user whose browser it is (its `systemctl --user`).

### 3.2 Hold F5 while a chat or a form is open

Touch the HOLD file, and touch it again at least every 2 minutes while it is
needed; the click goes on.

```bash
touch /var/tmp/<dir>/HOLD
```

### 3.3 The 5-minute look

One line and the last ticks; exit 0 healthy, 2 not. Healthy needs all three:
a tick within `KEEPALIVE_LATE`, no open fault, and a live loop (`loop=alive`:
the unit is active, or the pid in `state.json` is alive and still the
engine). A fresh `state.json` of a stopped unit or a dead loop reads
`loop=dead health=FAULT`.

```bash
cd csi-spl-orc && KEEPALIVE_NAME=<name> ./run -a do_spl_browser_keepalive
```

### 3.4 Stop it

Only on the owner's word.

```bash
cd csi-spl-orc && KEEPALIVE_CMD=stop KEEPALIVE_NAME=<name> DRY_RUN=0 ./run -a do_spl_browser_keepalive
```

## 4. Tests

`csi-spl-orc/src/bash/tests/spl-browser-keepalive.tst.sh`, against a headless
Chromium of its own and local pages. Each fault of 2026-12-30 is a case with
a red control (the engine with that one fix taken out fails it):

| # | fault | fix |
|---|---|---|
| 1 | the refresh was paused while an agent read the page | the loop never pauses; HOLD stops only F5 |
| 2 | `element.click()` is no user activity | CDP input events, counted trusted by the page |
| 3 | a hidden dialog read as open: no click, nobody told | only a visible dialog counts |
| 4 | no free spot: F5 only, silently | `no-click` alert |
| 5 | the tab stood behind another one | brought to the front |
| 6 | the session lives in one tab (sessionStorage) | the tab is pinned by id at start; a prefix must match one tab |
| 7 | F5 destroyed a chat or a half-typed form | a fresh HOLD file: click only |

Cases 12 to 18 (review round 1 of SPL-10112), each with its red control:

| # | case | red control |
|---|---|---|
| 12 | warning words outside a dialog, next to a form's "Continue" (HOLD fresh and not): never pressed | the warning searched in the whole page |
| 13 | a fault that clears and comes back is alerted again | alerts never cleared |
| 14 | the tab gone: logged each tick, one alert, the loop goes on | the `tab-gone` alert dropped |
| 15 | a lost DevTools connection fails one tick, never the loop | the tick's error not caught |
| 16 | `status` on a stale `state.json` (loop alive): exit 2 | the freshness check removed |
| 17 | `status` of a live loop: exit 0; the loop dead, `state.json` fresh: exit 2 | the live-loop check removed |
| 18 | the free spot avoids links, menus, `cursor:pointer`, iframes; a visible dialog stops the click | the avoid checks removed |

A new tab is opened blank and sent to its page from inside, then waited for
until it stands at that address with `readyState` complete: a new tab reads
`about:blank complete` before it navigates, and the first tab after the
browser starts may never navigate by itself.

A missing browser fails the test; `KEEPALIVE_TEST_BROWSER` names one.
