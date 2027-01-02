# Plan: a sign-in link that reaches HUM-10 on his phone

SPL-10416, epic SPL-2398. A plan: nothing here is built. HUM-10, 2027-01-02 (t1, msg `76fb7bce`): "can we implement some kind of renewal so that the sat will send me a link on the app , so that I could perform the renewal on the phone , or will it happen automaticlly".

**In short.** The renewal happens by itself, about every 8 hours. When it fails, nothing tells HUM-10 today, and the page with the sign-in button does not work for the shared machines: main and sat show "re-join needed" and have no button. The page itself is fine on a phone. Three small jobs (J1 to J3) and one trial close the gap; section 6 asks three questions.

**Words.** *Main machine*: renews the Claude login for all (`csi-spl-cnf/csi-spl/prd.env.yaml:291`). *Trusted machines*: main, sat, the third box, the member's PC (`:291-292`). *Token*: the one-time key inside a login that renews it. *Our page*: Settings, AI vendors (`/tenant-settings/ai-vendors`). *Relay*: one sign-in started from our page. *Auth Replicator*: sends a new login from one trusted machine to the others through the hub.

Code lines are of master `47372aa027`: `HUB` = `csi-spl-api/src/go/spool-hub-api/internal/hub`, `RUN` = `csi-spl-orc/src/bash/run`, `LC` = `RUN/spl-agent-login-check.func.sh`, `WSR` = `RUN/spl-ws-signin-relay.func.sh`, `ALL` = `csi-spl-cnf/csi-spl/all.env.yaml`, `AR` = [auth-replicator.md](../058-multi-machine-fleet/auth-replicator.md), `SB` = [login-standby-plan.md](../058-multi-machine-fleet/login-standby-plan.md). `DB` = read-only queries on prd, 2027-01-02. `LOG` = the third box's own login-check logs, 2026-12-30 to 2027-01-02. "By code" = read, not tried.

## 1. Does the page work for the shared machines today? No

| question | answer | from |
|---|---|---|
| Hub switch on for the operator workspace? | yes, for claude, grok and agy; customers: off | `ALL:552`; the live prd hub service has the same value |
| Machine switch on? | in the cnf yes, but it works only where the desk start hands the relay command to the machine's hub connection | `ALL:1931`, `RUN/spl-desk-up.func.sh:582`, `:612` |
| ... on the third box? | **no**: its hub connection is started by another script, which sets no relay command; none of its running connections has one | `csi-spl-iac/cnf/box-os/hub-own.sh:26`; the processes' setting names |
| ... on main, sat, the member's PC? | **not read** (no access from here) | |
| Which machines are listed? | every machine with a live key in the workspace: 9 | `DB`, `HUB/vendor_logins.go:109-122` |
| Which can be signed in from there? | only the 3 that gave a sealing key when they joined: the third box, the member's PC and one more. **Main and sat did not** (a shared machine's join sends none), so they read "re-join needed", without a button | `DB`; `internal/action/join.go:179-182`; `csi-spl-wui/src/utils/vendor-logins.mjs:108` |
| Which OS user? | the one in the machine's `SPOOL_AGENT_USER`, and its main login: **the login the fleet's agents use**. On a machine claimed by one workspace, that workspace's own user instead | `WSR:94-144` |
| Was it ever used on prd? | no: 0 rows in its audit table | `DB` |

Three more faults, by code:
- **A machine without the relay command gives no answer.** The hub sends it nothing (`HUB/signin_relay.go:581-584`), and the page waits until the relay ends after 10 minutes (`:64`). "Log in on every box" may pick such a machine, for the hub does not look at it (`HUB/vendor_logins.go:574-594`).
- **"Log in" and "Switch account" are refused while a login file is there, also an ended one** (`WSR:269-271`; both are sent as `start`, `HUB/vendor_logins.go:63`). "Renew" would work, but shows only when the page knows that the login ended (`AiVendorBoxRow.vue:58`).
- **The page does not know the state.** No machine reports it on its own, and the page never asks (op `status` has no caller in `csi-spl-wui/src`). `DB` holds no state for any machine, so a signed-in machine reads "not signed in".

## 2. After a sign-in: does it spread, and who holds the token?

**It spreads by itself.** The machine sends its changed login to the hub within 5 minutes, and the others fetch it within 5 minutes (`csi-spl-orc/cnf/box-crons/box-crons.manifest:143-144`; `AR` 2.5). The page's own copy is not needed for this: it works over ssh, only from a machine that names peers (`prd.env.yaml:276-283`: only main, and only sat), and for each machine it did not reach it opens **one more sign-in** (`HUB/vendor_logins.go:725-753`). So: one machine's own "Log in", not "Log in on every box".

**The token is on one machine only if he signs in on main.** The places where two could renew:

| place | why | closed by |
|---|---|---|
| he signs in on sat, the third box or the member's PC while main is on | the vendor's program writes the token there; the hub does not give a machine its own copy back (`HUB/auth_replica.go:389-390`), so it stays until the next renewal, up to 8 hours, and main gets it too | sign in on main; else `SB` J3 |
| a trusted machine without `SPOOL_LOGIN_RENEW=0` | the default is 1: it keeps the token of each copy (`ALL:1656`; `AR` table at `SPL-8436`). The third box has 0; **the others: not read** | one read per machine, before the trial |
| main's renewal job and an agent on main | both may renew near the end | the vendor's own lock (`csi-spl-orc/src/bash/scripts/agent-login-cred.sh:27-32`, `:475-481`) |
| "Log in on every box" | opens separate sign-ins; the newest one wins on the hub | J5 |

## 3. From a phone

Tried on 2027-01-02 on a generated bundle with the mock hub, Chrome at 390 x 844 with touch, n=1. **Not tried:** a real phone, a real vendor page. Pictures of the mock are in the lane's report folder.

| step | result |
|---|---|
| open our page, tap "Log in" | works; button 44 px high, no sideways scroll |
| open the vendor's page | opens in a new tab; our page stays behind it. One scroll is needed to see the link |
| come back, paste the code, send | field and button are still there; the paste works. Link (27 px) and field (30 px) are low for a thumb |
| state shown | "Signed in, signed in here"; the second machine "copied from ..." |
| phone drops our tab meanwhile | by code the link comes back for the person who started it (`HUB/signin_relay.go:224`); the mock cannot show it |
| signed out of our page (a session lasts 12 hours, `ALL:916`) | by code: sign-in first, then back to this page (`signed-out-redirect.global.ts:75`) |

**The phone is his only device:** enough; the code is copied between two tabs. **The link runs out after 10 minutes:** only the vendor's link does. He taps "Log in" again and gets a new one; our link in the message does not run out.

## 4. "The link comes to me": what exists

| exists | tells HUM-10? |
|---|---|
| Login check, each minute on each machine: warns under 60 minutes (`LC:530-547`), and when main's renewal, 20 minutes before the end, fails (`LC:487-518`) | **no**: one message to the agent that holds dispatch (`LC:694`). On the third box it also warns before normal renewals: the new login came 16 to 19 minutes before the end at 8 of 11 changes since 12-30 17:03Z (`LOG`) |
| Hub: a post in #alerts with no agent (`HUB/fleet_tokens.go:408`); mail to a workspace's admins (`HUB/vendor_keys.go:346`); mail is on for prd (`prd.env.yaml:508`). Also a machine's own script (`RUN/spl-bench-page.func.sh`), which needs that machine on | not for a login |
| Message to a phone with the app closed (web push) | does not exist; so the mail is what reaches him |

**Better than "sat sends it": the hub sends it.** The hub already keeps the end time of the newest login, in the clear beside the sealed copy (rdb `0386_auth_replica.sql:50`), and is always on (`ALL:478`). **All Claude agents stopped:** the hub, its mail, our page, and on each running machine the minute jobs and the hub connection still run; messages to Claude agents reach nobody.

**The message:** "The Claude login ends at 16:20 and was not renewed. Sign in on main (sat if main is off)", with a link to **our page**, which asks for our sign-in first. Never the vendor's one-time address: it runs out in 10 minutes, and a mail can be read by others. **When:** 10 minutes before the end: after main's try at 20, and after the stand-by's at 12 (`SB`), if it is built. Agents stop at the end, so he is told before it, not long before.

**It does not cover:** a login the vendor ends early, one machine that fails to fetch, or the hub being down. The login check sees the first two, and still tells only an agent (J7).

## 5. Jobs, the smallest useful first (each at most about 200 lines)

| job | red test | way back |
|---|---|---|
| **J1. The hub tells him**: newest login under 10 minutes from its end: one #alerts post and one mail with the link, once per login | 9 minutes left: one of each; 11 minutes, or a newer login: none; two hub instances: still one | setting to 0 |
| **J2. Main and sat get their button**: with no key from the join, the page uses the key the machine already gave the Auth Replicator (`HUB/auth_replica.go:166`; main and sat have one, `DB`) | live trust and key: listed, a code can be sealed; trust revoked or machine key changed: "re-join needed" | revert |
| **J3. "Log in" works when it is needed**: an ended login, or one under 20 minutes from its end, no longer refuses; "Switch account" always opens | ended file: a link comes; file good for hours: refused as today; the old file stays until the new login is there | revert |
| **Trial** with HUM-10 at hand, after J1 to J3: first read on main and sat the relay command and `SPOOL_LOGIN_RENEW`, then one sign-in on main from his phone | the other machines have the new login within 10 minutes; no token on them | none needed: a normal sign-in |
| J4. A machine without the relay says so at once, and is never picked | such a machine: "not possible here", no 10 minutes of waiting | revert |
| J5. No second sign-in on machines the Auth Replicator serves | copy not reached, machine trusted: no new relay | revert |
| J6. The page shows the real state and end time, from what the machines already send for the Token limits page (`HUB/vendor_limits.go:24`) | signed in: "Signed in"; ended: "Renew" shown | revert |
| J7. The login check posts to #alerts when a login has ended for 10 minutes on one machine, and is quiet in a normal renewal | 47 minutes left: quiet; ended 10 minutes: one post | setting to 0 |

J1 alone already tells him in time, but until J2 and J3 are live he needs a terminal on a trusted machine. The token after a sign-in on sat is `SB` J3, not a new job.

## 6. What HUM-10 decides

1. **Who gets the mail and the post** (J1)? Recommended: only HUM-10 by mail, also at night, plus one post in #alerts.
2. **Main and sat may be signed in from the page** (J2)? This lets an admin of the operator workspace change the login all agents use, from a browser. Recommended: yes.
3. **Where does he sign in?** Recommended: main; sat only when main is off. The third box and the member's PC stay without the relay, as they are. J3 to J7 need no decision.
