# Workspace API calls vs the 2027-02-01 MCP rule: audit, 2026-11

Read-only audit for SPL-6962 (epic SPL-2750, spec 149). Source: the owner's
poll answer A in the csitea discussion `2ce67ae2` (msg 4a7bed57). No code,
cnf, GCP or key was touched to write it.

## 1. What was checked, and against what

- **Trees**: csi-spl `origin/master` at `6d70ad7b5` (2026-12-01), and the two
  sibling repos the holder already grepped, at the `HEAD` of their box
  checkouts: csi-web `45c536c` (2026-10-27) and csi-rel `af92ce98`
  (2026-11-08). Paths below are relative to each repo's root. Rows 15 and
  16 were added after the R7 review; `git diff --stat 6d70ad7b5 6f734125b`
  on their csi-spl files is empty, so they hold at both shas.
- **The rule** as summarised by the dispatch holder in `2ce67ae2` from
  Google's notice of 2026-11-25. This audit did **not** read Google's own
  text, so every verdict below holds only under that summary:
  - from 2027-02-01, "AI agents or similar access tools" must reach
    Workspace data (Gmail, Drive, Calendar first) through MCP, not through
    the Workspace REST APIs;
  - from 2026-11-24 the APIs have a Standard tier (free, rate limited) and a
    Scaled tier (paid above a free daily allowance from 2027-04-01);
  - the Workspace AI Tools Addendum forbids long-term storage of Workspace
    data and scraping through agents.

### 1.1 The greps

Every row below cites one of these as `G1`, `G2` and so on.

| id | command (run from the repo root) | what it found |
|---|---|---|
| G1 | `git grep -nIE 'googleapis\.com/(calendar\|drive\|gmail\|people\|sheets\|upload/drive\|admin\|directory\|docs\|tasks)\|people\.googleapis\|gmail\.googleapis\|sheets\.googleapis\|docs\.googleapis\|auth/(calendar\|contacts\|drive\|gmail\|spreadsheets\|documents\|directory)\|google\.golang\.org/api/(calendar\|drive\|gmail\|people\|sheets\|admin)' origin/master -- . ':!*.md'` (csi-spl) | Calendar and People endpoints and scopes in the cnf, `internal/gcal` and `internal/hub`; `sheets.googleapis.com` only in three iac API enable/disable lists; no Drive, Gmail or Docs |
| G2 | `git grep -nE '\.(CreateCalendar\|GetCalendar\|ListCalendars\|ListEvents\|InsertEvent\|PatchEvent\|DeleteEvent\|Watch\|StopChannel\|ListConnections\|GetPerson\|CreateContact\|UpdateContact\|DeleteContact\|Revoke\|Userinfo\|Refresh\|ExchangeFor\|Exchange)\(' origin/master -- csi-spl-api/src/go/spool-hub-api ':!*_test.go' ':!internal/gcal/fakegcal'` | every caller of the Google client, listed in section 2 |
| G3 | `git grep -nE 'Watch\(\|StopChannel\(' origin/master -- csi-spl-api/src/go/spool-hub-api` | only the definitions in `internal/gcal/client.go` and the fake: no caller |
| G4 | `git grep -nIE 'googleapis\.com' origin/master -- csi-spl-wui/src csi-spl-wui/nuxt.config.ts` | nothing: the WUI calls no Google API |
| G5 | `git grep -nE 'calendar\|contacts' origin/master -- csi-spl-api/src/go/spool-hub-api/internal/mcp/mcp.go`, and `git show origin/master:csi-spl-api/src/go/spool-hub-api/internal/mcp/testdata/tools.golden \| grep -cE '^\s*"name": "spool_'` | nothing, and 11: the hub's MCP tools are the `spool_*` message, issue, note and file tools; none reads calendar or contacts |
| G6 | `git grep -nIiE 'drive\.googleapis\|googleapis\.com/(drive\|upload/drive)\|gmail\.googleapis\|auth/drive\|auth/gmail' origin/master -- . ':!*.md'` | nothing in code; spec 194's `spec.md` line 4: "Doc only: nothing is built" |
| G7 | the G1 pattern plus `gspread\|googleapiclient`, as `git grep ... HEAD` in csi-web and csi-rel | Sheets (and `drive.readonly`) in the secrets sheet sync (both repos) and in the wholesaler product sync (csi-rel) |
| G8 | `grep -oE '"SPOOL_HUB_(GCAL_WORKSPACES\|CONTACTS_WORKSPACES\|CONTACTS_SCOPES\|GCAL_SCOPES\|CONTACTS_PHOTO_HOSTS)": "[^"]*"' csi-spl-cnf/csi-spl/<env>/tf/030-cloud-run-hub.vars.tfvars` | the same on dev and prd: both sync switches `all`; scopes `calendar.app.created` + `calendar.readonly` and `contacts.readonly`; photo hosts empty |
| G9 | `git grep -nIiE 'smtp\.gmail' ...` in all three repos | the mail relays of the hub, csi-web and csi-rel send over SMTP to Gmail |
| G10 | `git grep -nIiE 'imaplib\|imap\.gmail\|IMAP4_SSL\|X-GM-LABELS' origin/master -- . ':!*.md' ':!*.html'` (csi-spl), the same with `HEAD` in csi-web and csi-rel | csi-spl: the e2e mail readers `m3-e2e.py` and `invite-e2e.py`; csi-rel: four `csi-rel-orc/src/python/mail/verify_*.py` readers; csi-web: nothing |

## 2. Every Workspace API call

All csi-spl rows run in the hub (Cloud Run, step 030) with **the member's
own OAuth token**, granted on the env's sign-in OAuth client. The APIs are
enabled on the env's project, `csi-spl-dev` / `csi-spl-prd` (cnf
`001-enable-gcp-services.gcp_services`: `calendar-json.googleapis.com`,
`people.googleapis.com`), so quota and any Scaled-tier charge land there.
The volumes are read from the constants in the code. How many members are
connected was **not** measured: that needs a prd DB read, which is outside
this brief.

| # | file:line (csi-spl `origin/master`, under `csi-spl-api/src/go/spool-hub-api/`) | API, scope | trigger | volume, from the code |
|---|---|---|---|---|
| 1 | `internal/hub/gcal_connect.go:340`, `:347` (`ExchangeFor`, `Userinfo`) | OAuth token endpoint, OpenID userinfo (`openid email`) | the member clicks Connect in the WUI | once per connect |
| 2 | `internal/hub/gcal_connect.go:443` (`Revoke`) | OAuth revoke | the member disconnects; or the sync drops a connection paused for 720 h (cnf `gcal.paused_drop_after`) | once per disconnect |
| 3 | `internal/hub/gcal_sync.go:377`, `contacts_sync.go:296`, `channel_move_steps.go:501` (`Refresh`) | OAuth token refresh | the sync cycles; an operator channel move | about once per access-token life per member (refreshed 5 min before expiry, `gcalRefreshAhead`, `gcal_sync.go:50`) |
| 4 | `internal/hub/gcal_sync.go:431` (`CreateCalendar`) | Calendar v3 `calendars.insert`, `calendar.app.created` | the first sync cycle after a connect | once per connection |
| 5 | `internal/hub/gcal_sync.go:550`, `:559`, `:580` (`PatchEvent`, `InsertEvent`, `DeleteEvent`) | Calendar v3 `events.patch`, `insert`, `delete` on the hub's own "Spool Hub" calendar, `calendar.app.created` | the sync cycle (out half), when a Spool event changed | one call per changed event |
| 6 | `internal/hub/gcal_sync_in.go:125` (`ListEvents`) | Calendar v3 `events.list` on the hub's own calendar, `calendar.app.created` | the sync cycle (in half) | at least 1 call per connection per cycle; a cycle is due every 60 s (`gcalSyncEvery`, `gcal_sync.go:44`, re-armed at `:231`): about 1,440 a day per connection |
| 7 | `internal/hub/gcal_sync_sources.go:170`, `:209` (`ListCalendars`, `ListEvents`) | Calendar v3 `calendarList.list` and `events.list` on **every calendar the member shows**, `calendar.readonly` | the sync cycle, only when the cnf scopes hold a read scope (they do, G8) | at least (1 + N shown calendars) calls per cycle: about 1,440 x (1 + N) a day per connection |
| 8 | `internal/hub/channel_move_steps.go:484`, `:492` (`DeleteEvent`) | Calendar v3 `events.delete`, `calendar.app.created` | an operator moves a channel between workspaces | one per mapped event moved |
| 9 | `internal/hub/contacts_sync.go:370` (`ListConnections`) | People v1 `people.connections.list`, `contacts.readonly` | the contacts sync cycle | at least 1 page per binding every 10 min (`contactsSyncEvery`, `contacts_sync.go:44`): about 144 a day per binding |
| 10 | `internal/hub/contacts_sync.go:478`, `:509`, `:529`, `:550` (`DeleteContact`, `GetPerson`, `UpdateContact`, `CreateContact`) | People v1 writes | the contacts out half, only when the grant holds a write scope (`cy.writable`, `contacts_sync.go:162`) | **none today**: the cnf scope is `contacts.readonly` (G8) |
| 11 | `internal/gcal/client.go:189`, `:211` (`Watch`, `StopChannel`) | Calendar v3 push channels | nobody (G3) | **none**: built, never called |

Sibling repos (G7):

| # | file:line | API, scope | runs as | trigger | volume |
|---|---|---|---|---|---|
| 12 | csi-web `csi-web-inf/src/python/gsheet-secrets-to-gcp/gsheet_secrets_to_gcp/gsheet_secrets_sync.py:121`, `:126`, `:141`; `gsheet_secrets_to_gcp.py:107`, `:130`; `gsheet_secrets_to_kdbx.py:189` | Sheets v4 via gspread, `spreadsheets.readonly` + `drive.readonly` | the app's `-all` service account (`csi-web-inf/src/bash/run/gcp-sync-secrets.func.sh:51`, by key name only) | an operator runs `do_gcp_sync_secrets` or `do_gcp_update_secrets` by hand, or an agent lane runs that action | a few calls per run (open the sheet, read the `all` and the env worksheets) |
| 13 | csi-rel `csi-rel-iac/src/python/gsheet-secrets-to-gcp/gsheet_secrets_to_gcp/gsheet_secrets_sync.py:122`, `:127`, `:142`; `gsheet_secrets_to_gcp.py:109`, `:132`; `gsheet_secrets_to_kdbx.py:189` | as 12 | the app's `-all` service account (`csi-rel-iac/src/bash/run/gcp-sync-secrets.func.sh:35`) | an operator or an agent runs `do_gcp_sync_secrets`, `do_gcp_update_secrets` or the orc `do_keepassxc_sync_secrets` | as 12 |
| 14 | csi-rel `csi-rel-orc/src/python/<wholesaler>-sync/sync_<wholesaler>.py:489`..`:494` (`git grep -n 'spreadsheets().values().get' HEAD` finds it) | Sheets v4 `spreadsheets.values.get`, `spreadsheets.readonly` | the `csi-rel-gsheets-sync` service account (terraform step `003-gcp-iam-users`) | an operator runs the product sync with a sheet id; no cron or CI job calls it live (`.github/workflows/10_ci-quality.yml:1269`..`:1276`: unit suite only, "Live per-env validation stays operator-run") | one call per run |

Gmail mailbox reads over IMAP (G10). They use IMAP, not a REST API, but
they read a Gmail mailbox, so they get a row too:

| # | file:line | protocol, mailbox | runs as | trigger | volume |
|---|---|---|---|---|---|
| 15 | csi-spl `csi-spl-orc/src/bash/scripts/m3-e2e.py:262`..`:264` (`imaplib.IMAP4_SSL(IMAP_HOST, 993)`, then `select('"[Gmail]/All Mail"', readonly=True)`; host default `imap.gmail.com`, `:84`); `invite-e2e.py:142` reuses it (`m3.imap_open()`) and reads Gmail labels (`X-GM-LABELS`, `:149`) | IMAP, read-only, the hub's mail relay mailbox | the relay's own login, its password read from Secret Manager; the host comes from cnf `SPOOL_HUB_MAIL_SMTP_HOST` (`smtp.gmail.com`, `dev.env.yaml:460`, `prd.env.yaml:465`) as `imap.${host#smtp.}` | the CI jobs `invite-e2e` and `invite-e2e-prd` after every hub deploy (`.github/workflows/20_hub-build-deploy.yml:1079`, `:1129`); and agent lanes and probes that run the actions `spl-invite-e2e.func.sh:79`, `spl-invite-native-e2e.func.sh:86`, `spl-m3-e2e.func.sh:195`, `spl-mail-verify-token.func.sh:33`, `spl-native-auth-e2e.func.sh:56`, `spl-paid-owner-probe.func.sh:49`, `spl-probe-member-seat.func.sh:105` (all under `csi-spl-orc/src/bash/run/`) | a few searches and fetches per run; at least two runs per hub deploy |
| 16 | csi-rel `csi-rel-orc/src/python/mail/verify_relay_e2e.py:56`, `verify_ops_paid_mail.py:58`, `verify_customer_receipt_mail.py:150`, `verify_order_confirmation_eta.py:105` (each `imaplib.IMAP4_SSL("imap.gmail.com", 993)`) | IMAP, csi-rel's relay mailbox | the relay's login | an operator or an agent runs `csi-rel-orc/src/bash/run/alert-relay-drill.func.sh` or `csi-rel-orc/src/bash/scripts/smoke-paid-receipt-mail.sh` | a few calls per run |

These are not Workspace API calls. They are listed so nobody has to
re-grep them:

- the sign-in with Google (`SPOOL_HUB_AUTH_GOOGLE_SCOPES`
  `openid email profile`): identity only, no Workspace data;
- the mail relays' **sending** in the hub, csi-web and csi-rel (G9): SMTP
  submission to Gmail, no REST API. Reading those mailboxes is rows 15 and
  16;
- `sheets.googleapis.com` in
  `csi-spl-iac/src/bash/run/gcp-modify-project-apis-enable.func.sh:11` and
  its two disable twins: an API on the enable list with no caller in csi-spl
  (G1);
- the WUI (G4), the hub's MCP server (G5) and Drive (G6: spec 194 is not
  built).

## 3. Verdict per call

The question for each call is whether the caller is "an AI agent or similar
access tool". Rows 1..11 are deterministic server code in the hub. The
member's own connect starts them, and the mapping is fixed. No model
decides what is read, and no agent receives the Workspace data:

- an imported Google event is stored as the member's **private** event
  (`GcalSpoolOf`, `internal/hub/gcal_sync_in.go:286`..`:290`:
  `Audience: CalendarPrivate`, `CreatorID: human`, and no mentions). The
  store returns a private event only to its creator or to a mentioned
  principal (`calendarPrivateSQL`,
  `internal/store/calendar_postgres.go:35`). So an agent token that reads
  `/v1/calendar/events` does not get it. Not checked: whether any other hub
  route (search, exports, the public dataset of spec 091) reads the
  calendar table without that filter.
- no MCP tool reads calendar or contacts (G5).

| # | verdict | why, and what would settle it |
|---|---|---|
| 1, 2, 3 | OK | OAuth plumbing: no Workspace data |
| 4, 5, 6, 8 | OK | the hub's own app-created calendar, synced by server code after the member connects |
| 7 | OK on the access rule; **unclear on storage** | reads every calendar the member shows and keeps the events in Spool (see 3.1) |
| 9 | OK on the access rule; **unclear on storage** | keeps the member's Google contacts in `personal.contacts` (see 3.1) |
| 10, 11 | not called | nothing to move |
| 12, 13 | **unclear** | a fixed script, but an agent lane can run it. Settled by Google's own definition of "similar access tool", and by whether a service account reading a sheet shared with it counts as access to a user's Workspace data |
| 14 | **unclear** | as 12 and 13; operator-run today |
| 15, 16 | **unclear** | CI and agent lanes read a Gmail mailbox, but over IMAP, not a REST API. Settled by whether Google's text covers IMAP at all, and whether the relay mailbox is a Workspace account or a consumer one |

Under the summarised rule, no row is a clear "must move to MCP by
2027-02-01". Rows 1..11 would have to move under one reading only: that
Google counts the **product** (an agent-messaging hub) as an "AI tool",
whatever code path makes the call. Only Google's own text settles that.

### 3.1 Long-term storage of Workspace data

If the AI Tools Addendum applies to the hub at all, it would catch these:

- **Calendar**: every event of the hub's calendar and of every calendar the
  member shows (row 7) is upserted into the hub's calendar table. It is kept
  until Google cancels it or the member hides the calendar
  (`gcal_sync_sources.go` header). A full list reaches back 30 days
  (`gcalInWindow`, `gcal_sync_in.go:43`). On disconnect the member chooses
  whether the imports are removed
  (`DELETE /v1/me/google-calendar?remove_imported=0|1`, `gcal_connect.go`
  header).
- **Contacts**: the member's connections are kept in `personal.contacts`:
  names, emails, phones, organisations, birthdays, biographies and photo
  metadata (`PeoplePersonFields`, `internal/gcal/people.go:41`). Photo bytes
  are not fetched today: cnf `contacts.photo_hosts` is empty on both envs
  (G8).
- **OAuth tokens**: sealed with KMS (cnf `gcal` comment, purpose
  `spool-gcal-token/v1`). A token is a credential, not Workspace content.

### 3.2 Standard and Scaled tiers

Rows 6 and 7 poll every 60 s per connection. Calendar calls therefore grow
at about 1,440 x (2 + N calendars) a day per connected member, whether or
not anything changed. Push channels (row 11) would replace most of that
polling, but they are not wired. Whether this crosses the Standard tier's
limits, or the Scaled tier's free allowance from 2027-04-01, depends on the
connection count and on Google's published numbers. This audit read
neither.

## 4. Conclusion

- csi-spl calls two Workspace APIs, Calendar v3 and People v1, on both dev
  and prd. It calls them only from the hub's server code, with each
  member's own OAuth grant. No agent, MCP tool or model reads that data, and
  the WUI calls no Google API. Drive (spec 194) is not used, and Gmail's
  REST API is not used.
- Gmail **is** read over IMAP: csi-spl's e2e mail checks (CI after every
  hub deploy, and agent-run probes) and csi-rel's mail verifiers read the
  relay mailboxes (rows 15, 16). Whether the rule covers IMAP is open.
- Under the holder's summary of the rule, none of it must move to MCP. The
  open risk is storage: the hub keeps imported calendar events and contacts
  long-term. The AI Tools Addendum forbids that **if** it applies to the
  hub.
- The sibling repos read Google Sheets with service accounts in operator
  scripts (secrets, the product list). Those reads become "agent access"
  only when an agent lane runs them.
- Volume is a nearer cost than the MCP rule: the 60 s Calendar poll scales
  with members times calendars.

## 5. Follow-up lanes it suggests (not queued)

1. **Read Google's own text** (the notice of 2026-11-25, the AI Tools
   Addendum, the tier limits) and re-check sections 3 and 3.2 against it.
   The owner decides whether the hub is an "AI tool" (specs_and_docs).
2. **Measure the connection count** on prd, read-only: members with a
   Google Calendar connection, the calendars each shows, and the contacts
   bindings. Turn 3.2 into a daily call figure.
3. **Calendar push channels** (spec 149 B7, row 11): wire `Watch` so the
   sync stops polling every 60 s.
4. **A storage policy for imports**: decide a retention for imported events
   and contacts, and whether `remove_imported` should default to 1 on
   disconnect.
5. **Check the other readers of the calendar table** (search, exports, the
   public dataset of spec 091): do they apply the private filter to `gcal:`
   imports?
6. **Drop `sheets.googleapis.com`** from csi-spl's iac API enable list, or
   say what needs it (no caller, G1).
7. **An agent rule for the sheet scripts** (rows 12..14): keep them
   operator-run, or move the sheet data to a non-Workspace source. Do it
   before 2027-02-01 if Google's text counts an agent-run script as agent
   access.
8. **The IMAP mail reads** (rows 15, 16): find out whether the rule covers
   IMAP and whether the relay mailboxes are Workspace accounts. Then either
   keep the e2e and verifier reads on IMAP, or move them to a non-Gmail
   test mailbox.
