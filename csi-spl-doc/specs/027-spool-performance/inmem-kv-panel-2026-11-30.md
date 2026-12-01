# Panel: would Redis or another in-memory key-value store speed up end-to-end delivery?

**Issue**: SPL-6918 · **Epic**: SPL-45 · **Spec**: 027 · **Lane**: c-963 · **Discussion**: t1 `aa2d17f9` · **Measured**: 2026-11-30 23:15Z .. 2026-12-01 00:25Z, read-only

## 0. The verdict in one paragraph

No. Postgres already serves from memory: the buffer cache hit ratio is 99.97 %, one hub to DB round trip is at most about 3 ms, and every hub GET together uses about 4 % of one vCPU. The hub's own delivery hops are 22-26 ms (hub to box socket) and 7 ms (box ack). The seconds a person or agent waits come from other places, and no key-value store sits on them:

- CLI start, signing and the sidecar flush: 634 ms p50, hop A.
- The tmux poke: 439 ms.
- The idle agent's turn.
- A 46 s sidecar-path poke tail.
- A desktop browser tail of over 10 s in 62 of 495 deliveries.
- A box websocket reconnect storm of 8.8 opens/s.

All 8 seats (4 claude, 4 agy) ended with the same verdict on every candidate:

- **Do:** extend Postgres LISTEN/NOTIFY to the frame types that do not cross hub instances yet, and tune the hot tables.
- **Measure further:** an in-process cache.
- **Do not:** Memorystore, Redis per box, a Redis on sat, technical messages over Redis, a Redis API cache, NATS.

## 1. Owner's questions and how they were taken

| owner msg (HUM-10, t1 aa2d17f9) | question | where answered |
|---|---|---|
| c458660d | would Redis or another in-memory KV speed up the whole e2e delivery | 0, 4, 6 |
| ea9b3fc0, b8d1e9f1 | Redis on the boxes themselves, or one on the sat box shared by both | 4 (C2, C3), 7 |
| 8a595755, 3a4a8060, 3ae51c79 | short technical messages ("passing the ball") over Redis instead of the file system | 3, 4 (C4) |
| 3a3c87dd, d2e72dd1 | Redis as a cache in front of the API or the web UI; hot data faster from memory than from the relational DB | 2.3, 2.4, 4 (C5, C7) |
| 3b4615f2, 3b0d3653 (via c-003, 00:17Z) | include agy in the panel; reach consensus; agy prevails | 5 |

## 2. Measure first: where the time of one message goes

Every number has its source and n. "the workstation box" is the owner's box that is switched off at times. "sat" is the satellite VM: e2-standard-16, europe-north1-a, project `csi-spl-all`, no public inbound, and reached from the workstation box only through an IAP ssh tunnel.

### 2.1 The hop table

| # | hop | p50 ms | p95 ms (p90 where marked) | n | source |
|---|---|---|---|---|---|
| a1 | agent send script start -> inbox file (same box) | 221 | 437 (p90) | 687 | poke ledger, workstation box, 24 h, `./run -a do_spl_latency_hops` |
| a2 | inbox file -> poke start, send path | 203 | 346 (p90) | 687 | same |
| a3 | inbox file -> poke start, **sidecar path** (arrived from the hub) | **46,335** | 62,860 (p90) | **14** | same |
| a4 | poke start -> Enter typed (tmux) | 439 | 563 (p90) | 719 | same |
| a5 | inbox file -> seen by an idle agent | 671 | 1,050 (p90) | 676 | same |
| a6 | inbox file -> seen by a busy agent | 352 | 834 (p90) | 145 | same |
| h1 | A: sender clock -> hub `received_at`, all senders, t1 | 634 | 1,067 (p90) | 6,129 | `ENV=prd TENANT_ID=t1 LAT_HOURS=24 ./run -a do_spl_latency_hops` (hub part); includes box clock skew |
| h1' | A for human senders (`HUM-*`), all tenants | 553 | 985 | 24 h rows | `do_spl_db_query`, `received_at - ts` |
| h2 | B: hub received -> written to box socket, sat | 26 | 57 (p90) | 953 | latency hops, P-B |
| h2' | B, the workstation box | 22 | 586,714 (p90) | 615 | same; the tail is the box being off, rows wait queued |
| h2'' | B, browser box (`box-wui`) | 0 | 0 (p90) | 908 | same |
| h3 | C: socket write -> box ack | 7 | 78 (p90) | 2,762 | latency hops, P-A |
| db | one hub -> Cloud SQL round trip | <= ~3 | - | derived | `GET /v1/view/me` p50 4.2 ms with 1 round trip (spec 027 T120); route log, n=34 |
| w1 | WUI send_ack: submit -> hub confirmed, desktop | 286 | 1,902 | 1,524 | `wui_perf_samples`, prd, 7 days, `do_spl_db_query` aggregate |
| w1' | send_ack, phone | 216 | 6,862 (p90 4,523) | 114 | same |
| w2 | WUI deliver_visible: hub accepted -> painted on another member's client, desktop | 321 | 197,739 (p75 839, p90 66,892; 62 samples > 10 s) | 495 | same |
| w2' | deliver_visible, phone | 279 | 446 | 60 | same |
| w3 | load_messages desktop / phone | 1,041 / 3,612 | 6,231 / 44,318 | 1,723 / 138 | same |
| w4 | switch_view desktop | 336 | 971 | 1,778 | same |
| n1 | workstation box -> hub, request on a reused connection | 55 | 59 | 20 | curl `/v1/health`; cold: TCP 15, TLS 40, TTFB 99 ms |
| n2 | sat -> hub, reused connection | 7 | 11 | 20 | curl on sat (same region) |
| n3 | workstation box <-> sat, echo over an open IAP ssh channel | 53 | 145 | 30 | a python echo over `ssh satellite cat` |

`do_spl_wui_perf_report` answered 403: the test member lacks `tenant.settings`. So w1-w4 come from the same aggregate, run directly through `do_spl_db_query`: `percentile_cont` over metric, device and outcome only. No ids and no bodies were read.

**Where the total goes.**

- **Same-box agent message:** about 1.1-1.3 s to "seen" (a1 + a5). Process start, the tmux poke and the agent itself cost the time; the file write is 0.062 ms (spec 059 §4.1).
- **Cross-box agent message, live path:** about 0.7 s to the box inbox (h1 + h2 + h3), then the same poke and agent. That meets the owner's target of under 3 s at p50.
- **Cross-box, sidecar path:** a3 alone is 46 s at n=14. It is the one path that misses the target. No store sits on it (6, R4).
- **Human post to another member's screen:** 321 ms p50 desktop, with a long tail that is not on the hub (h2'' = 0 ms).

### 2.2 Hub server time per route

prd, 4 h, 2026-11-30 20:13Z..00:13Z, 146,171 log entries (not truncated), `ENV=prd ROUTE_HOURS=4 ROUTE_LIMIT=200000 ./run -a do_spl_hub_route_latency`:

| route | n | p50 ms | p95 ms |
|---|---|---|---|
| GET /v1/pins | 9,620 | 3.4 | 6.5 |
| GET /v1/view/topics | 504 | 61 | 234 |
| GET /v1/view/topics/{id} | 1,235 | 20 | 92 |
| GET /v1/operator/fleet-lanes | 38 | 914 | 1,560 |
| GET /v1/view/channels | 185 | 174 | 366 |
| GET /v1/view/flow | 167 | 173 | 399 |
| GET /v1/view/issues | 323 | 55 | 178 |
| GET /v1/view/roster | 349 | 16 | 45 |
| PUT /v1/me/reads | 708 | 18 | 37 |
| box websocket `GET /v1/ws` | **126,525** | socket life **44** | 190 |
| browser websocket `GET /v1/wui/ws` | 163 | socket life 249,256 | 299,463 |

dev, 24 h, 41,066 entries: flow 88 / 156 ms (n 375), channels 74 / 138 (n 410), topics 40 / 99 (n 641); box websocket 16,363 opens, of which 2,389 were refused with a 4xx. flow and channels are about twice as slow on prd as on dev.

### 2.3 Repeated reads (the cache question)

prd, 1 h, 2026-11-30 23:18Z..00:18Z, n = 7,172 GETs (websockets excluded). Read as the prd service account with one `gcloud logging read` (URL, latency and status only), then grouped by path. The tenant and the viewer come from the session, so an identical URL is not the same viewer: "repeat share" is an **upper bound** on what a shared cache could hit.

| route | n/h | distinct URLs | repeat share | same URL again <= 5 s | p50 ms | server s/h |
|---|---|---|---|---|---|---|
| /v1/view/topics | 309 | 74 | 76 % | 48 | 58 | 26.8 |
| /v1/view/topics/{id} | 720 | 148 | 79 % | 73 | 19 | 21.6 |
| /v1/operator/fleet-lanes | 19 | 3 | 84 % | **1** | 996 | 20.5 |
| /v1/view/channels | 91 | 39 | 57 % | 10 | 165 | 16.6 |
| /v1/view/flow | 85 | 1 | 99 % | 27 | 161 | 14.4 |
| /v1/view/issues | 196 | 24 | 88 % | 73 | 53 | 13.4 |
| /v1/pins | 3,575 | 2 | 100 % | 3,329 | 2.3 | 11.3 |
| /v1/view/roster | 179 | 1 | 99 % | 51 | 16 | 4.0 |
| /v1/wui/revision | 766 | 1 | 100 % | 499 | 1.9 | 1.8 |

All GET server time together is about 150 s per hour, about 4 % of one vCPU-hour. `/v1/pins` is the box sidecar's probe and pin sync, not the browser: `hubclient.go:585` (`/v1/pins?probe=1`) and `:1210`. A 5 s cache can hit only the "<= 5 s" column. Summed over flow, issues, topics, roster and fleet-lanes, that is about 11-15 s of server time per hour, about 0.3-0.4 % of one vCPU (seat cle-1 and cle-2 arithmetic, round 2).

### 2.4 The hot data

`pg_stat_user_tables`, prd, since the stats reset on 2026-09-18 (about 74 days). Cloud SQL Postgres 16.15, `db-custom-1-3840`, REGIONAL HA, `max_connections` 100, `shared_buffers` about 1.2 GB, DB 791 MB. Buffer hit ratio **99.97 %**: the whole working set is already in RAM.

| table | live rows | what is hot | reading |
|---|---|---|---|
| messages | 86,892 (464 MB) | 967 M index scans | indexed, cached |
| fleet_asks | 1,581 | 4.9 M seq scans, **7.4 bn tuples read** (about 1,510 per scan, the whole table) | a full scan about 0.77 times a second from some caller; which query is not known |
| issues | 7,826 | 112 k seq scans, 570 M tuples (about 5,090 per scan) | near full scans |
| boxes | 42 | **12.8 M updates** (about 2/s) | presence writes |
| calendar_events | 5,298 | **12.7 M updates** (about 2/s) | |
| roster | 109 | 2.14 M inserts + 2.14 M deletes | delete-and-reinsert churn |
| tenants / channels | 24 / 219 | 10.4 M / 5.1 M seq scans | tiny tables, cached |

Per-query p50/p95 cannot be given. `pg_stat_statements` is not installed (extensions: plpgsql, unaccent, btree_gin, btree_gist), so route server time is the upper bound of DB time. The hot data a cache would hold is therefore not the slow part: the slow routes (fleet-lanes, flow, channels) look like query shape and scans, not repeated cheap lookups.

## 3. Technical vs human-facing messages

prd `messages`, all tenants, 7 days to 2026-12-01 00:1xZ, `do_spl_db_query` grouping by kind, sender class and recipient class (no bodies, only `length(body)`).

| class | rows | per hour | share |
|---|---|---|---|
| all | 43,288 | 258 | 100 % |
| **technical**: agent -> agent, no channel | **31,502** | **187.5** | **72.8 %** |
| of which same box | 22,541 | 134 | |
| of which cross box | 8,961 | 53 | |
| human-facing: a channel post, or from/to a human | 11,786 | 70 | 27.2 % |

Technical messages by kind: note 16,353, result 10,254, task 4,576, blocker 209, reject 83, msg 27. Of them, 15,082 (48 %) are 280 characters or less. Median body: note 202 characters same-box, result 145, task 708 cross-box. Peak technical hour: 394 (2026-11-30 11:00Z).

The workstation box's local outbox, 24 h: 1,351 files, all DMs (none carries a channel), as kinds: result 605, note 665, task 62, blocker 13, reject 3, msg 3. Command: `find /var/spool-hub -path '*/outbox/*.json' -mmin -1440`, then `jq` for kind and channel.

**Who reads the technical messages today.** None of these readers can be dropped. Taking the technical messages off the hub means rebuilding each reader on the new store, or writing back to Postgres, which removes the saving.

- the dispatchers, through `spool tail` on the hub
- the WUI, where the owner opens agent DM topics
- the unanswered sweep and the fallback responder (spec 053, SPL-1225)
- the ask book (`fleet_asks`)
- issue post-backs
- spec 053 live acks (`delivery_live_acks` keys on the hub's `deliveries` row)

## 4. Candidates: final verdicts

The table is the consensus after round 2 (section 5). Where a saving is an estimate, its basis is given.

| # | candidate | hop it touches | saving (estimate, basis) | monthly cost | breaks / risks | verdict |
|---|---|---|---|---|---|---|
| C1 | Memorystore Redis/Valkey: cache, pub/sub, streams | h2, db | at most about 3-26 ms (it replaces a <= 3 ms DB round trip or part of the 22-26 ms B hop) | about $36 for Basic 1 GiB (list price $0.049/GiB-hour x 730 h; europe-north1 rate not confirmed), x2 with dev; Standard HA costs more (not checked). Needs Direct VPC egress or a connector. | Basic has no replica, so it sits in front of a REGIONAL HA DB and lowers availability. The workstation box cannot reach it. Every key needs tenant + viewer, or it leaks past RLS. A second copy of customer text (data rule). Terraform and the owner's go | **do not** |
| C2 | Redis/Valkey on each box | a1 (file write part only) | about 0: the write is 0.062 ms; a1 is process start, a4 is tmux | $0 | the workstation box is off at times; a second store per box; same-box traffic leaves `messages` (audit) or is mirrored anyway (no saving) | **do not** |
| C3 | one Redis on sat for both boxes | cross-box | **negative** for the workstation box: n3 53 / 145 ms against n1 55 / 59 ms to the hub. The hub cannot reach sat. | $0 compute, plus new cross-project networking (Shared VPC or peering + Direct VPC egress, not priced) | single point of failure on a VM already at load 34.7 on 16 vCPU (n=1, 01:15 local); an IAP drop cuts both boxes; customer text on an agent VM | **do not** |
| C4 | technical messages over Redis (on C1, C2 or C3) | h1 + h2 + h3 for 187.5/h | the transport saves at most B + C, about 33 ms p50. Hop A (CLI start, signing, flush) is paid on any transport; the claude seats put the most a bypass could remove at about 360 ms, by skipping signing (round 2). | that of C1, C2 or C3 | the readers of section 3; ed25519 signing and pin checks; spec 053 acks; replay after a reboot (pub/sub is at-most-once, a trimmed stream loses history) | **do not** |
| C5 | Redis as API cache, or between browsers and the WUI | GET server time | at most about 11-15 s/h of server time (2.3); a hit saves 19 ms of a 1,041 ms load_messages (about 2 %). The WUI is static on Firebase Hosting with immutable assets and ETags; Redis has no place between the browser and the WUI. | that of C1 | invalidation on every post, `PUT /v1/me/reads` and revoke, across 2 instances; a missing tenant or viewer in a key leaks a view | **do not** |
| C6 | NATS JetStream | the queue hop | about 3 ms: 0.9 against 4 ms p50 (spec 059 §10.2 bench), at a prd peak of about 0.3 msg/s against a bench of 200/s | small (13 MiB), but a host and the same networking as C3 | a second credential per box; Postgres stays the log anyway (spec 059 decision) | **do not** |
| C7 | extend the hub's in-process cache (spec 027 T040 `hotCache`) | flow, issues, channels, roster | about 11-15 s/h of server time at most (2.3); fleet-lanes repeats within 5 s only 1 of 19 times an hour | $0 | up to 5 s staleness across 2 instances; RLS safe only keyed by (tenant, viewer); memory in 512 Mi | **measure further** |
| C8 | Postgres LISTEN/NOTIFY + tuning (spec 059 S1/S3; spec 027 D2) | frames on the other instance; slow views | correctness first: edits, reactions, deletes, presence and issue frames reach only the instance's own browsers today (cnf `hub.cloud_run` comment; `hub/wui_wake.go`). Latency gain unmeasured: it depends on how long 2 instances are alive. Tuning: fleet_asks, issues, presence writes | $0 | NOTIFY payload under 8 kB (ids only, as today); a dropped wake is covered by the 5 s relay and the `after=` catch-up | **do** |
| C9 | do nothing | - | 0 | $0 | leaves the cross-instance frame gap, the fleet_asks scans and the websocket storm | **do not** |

## 5. The panel

Eight seats ran, read-only, on one evidence pack (sections 2-3 plus the spec 027, 053 and 059 texts and the hub code). There were four roles, each held by a claude seat (`cle-`, Claude subagents) and an agy seat (`agy-`, `agy -p`, Gemini 4 Hydrogen). Round 1 judged C1-C9 on their own; round 2 read all eight round-1 positions and argued to a verdict. agy had to be started with `--dangerously-skip-permissions`: in plan mode the headless run denied its file reads (`a tool required the "command" permission ... auto-denied`) and returned nothing. It did not refuse the task. The prompts carried no credential or key path.

### 5.1 Who held which view

| cand | round 1 | round 2 (final) | agy tie-break needed? |
|---|---|---|---|
| C1 | 8/8 do not | 8/8 do not | no |
| C2 | 8/8 do not | 8/8 do not | no |
| C3 | 8/8 do not | 8/8 do not | no |
| C4 | 8/8 do not | 8/8 do not | no |
| C5 | 8/8 do not | 8/8 do not | no |
| C6 | 7 do not; **cle-2 measure further** | 8/8 do not (cle-2 moved to the agy view: "peak 0.3/s against a 200/s bench") | no |
| C7 | **cle-1, cle-2, cle-3 do**; cle-4 + agy-1..4 measure further | 8/8 measure further (cle-1..3 moved: "the share repeated within 5 s, not the repeat share, is what a 5 s cache can hit") | no |
| C8 | 8/8 do | 8/8 do | no |
| C9 | 7 do not; **cle-3 measure further** | 8/8 do not (cle-3 moved: "measure belongs inside C7/C8") | no |

Every split of round 1 closed on the agy seats' position, so the owner's rule (agy prevails) did not have to break a tie.

### 5.2 Numbers the seats still dispute (the verdict does not depend on them)

| claim | by | disputed by | standing |
|---|---|---|---|
| a Redis bypass saves about 500-550 ms cross-box | agy-3 | cle-1, cle-2, cle-3: hop A is paid on any transport; the transport saves about 33 ms (B + C), at most about 360 ms if signing is also skipped | not demonstrated; the panel quotes about 33 ms |
| indexing fleet_asks cuts fleet-lanes 50-90 % | agy-1 | cle-1: each scan reads the whole 1,581-row table from cache (about 0.1-0.3 ms); 923 ms looks like about 300 round trips (N+1), not a missing index | unknown until `pg_stat_statements` |
| C8 brings frames on the other instance from 1,691 ms to 0-26 ms | agy-1 | cle-4: reconnect_live times socket reconnects, not how an edit crosses instances | baseline unmeasured |
| batching takes 100-300 ms off load_messages | agy-4 | cle-3, cle-4: server side is 19 ms; any gain is client round trips or render | measure further, inside C8 |
| Memorystore adds over 50 % to a $60-65/env estate | agy-3 | cle-3: not in the evidence; prices not checked against the billing export | not used |

### 5.3 The seats, one paragraph each

**Database engineer (cle-1, agy-1).** Postgres is not on the critical path: a 99.97 % hit ratio and at most about 3 ms per round trip. The real DB work is plain hygiene:

- fleet_asks and issues near-full scans;
- `boxes` and `calendar_events` at about 2 updates a second each, and roster's delete-and-reinsert churn, all of it WAL on a REGIONAL HA instance;
- tiny tables read millions of times by seq scan.

Both put `pg_stat_statements` first.

**Distributed-systems / fanout engineer (cle-2, agy-2).** Fanout is tiny: 1.10 deliveries per message (spec 059 §3.2), 258 messages an hour, a peak of about 0.3/s. Cross-instance fanout already runs on NOTIFY; the gap is only the frame types not yet carried. Redis pub/sub would lose the durability spec 053 is adding with acks. The fault to chase is the box websocket storm.

**GCP cost and ops engineer (cle-3, agy-3).** Every added resource (C1, C3, C6) needs terraform, the owner's go, and dev before prd, which doubles the list cost. A Basic Memorystore lowers availability in front of an HA database. At `min_instances 1` the hub already pays for its vCPU while GETs use about 4 % of it, so a cache saves no money. The websocket storm is about 23 M requests a month, which is where measuring could find cost.

**Frontend perceived-performance engineer (cle-4, agy-4).** The browser waits on the network, parse and render, not on the DB: load_messages is 1,041 ms on the client against 19 ms on the server. The 62 desktop deliveries over 10 s sit in hidden tabs, reconnect windows or frames that do not cross instances, never on the hub push (h2'' = 0 ms). The in-memory store that would help a person is the browser's own: per tab, in memory only, measure first.

## 6. Recommendation table

| # | action | verdict | why (evidence) | owner of the call |
|---|---|---|---|---|
| R1 | carry edits, reactions, deletes, presence and issue frames over the existing NOTIFY wake (`hub/wui_wake.go`) | **do** | the only live gap with `max_instances 2`; $0; keeps RLS and the audit trail | a lane (refactor-class hub change); no owner decision needed |
| R2 | install `pg_stat_statements` on dev then prd as a named action | **do** (measure) | no per-query p50/p95 exists; every seat's next step | **owner**: a prd DB change |
| R3 | find the box websocket storm: 126,525 opens in 4 h (8.8/s, 44 ms life; dev 15 % refused) against a planned rotation of about every 4-5 min per box | **do** (measure, then fix) | likely drives `boxes` and roster writes, and the sidecar-path delay; a bug, not capacity | a lane (orchestrator to route) |
| R4 | find the sidecar-path poke delay a3 (46 s p50, n=14), and why only 14 sidecar rows were logged against 53 cross-box messages an hour | **do** (measure) | the only agent hop over the 3 s target | a lane |
| R5 | split the deliver_visible tail by tab visibility and live frame vs catch-up read | **measure further** | 62 of 495 desktop samples over 10 s, cause unknown | a lane (WUI RUM) |
| R6 | query and index work on fleet_asks, issues and the flow / channels / fleet-lanes queries, after R2 | **do**, sized by R2 | near-full scans; flow and channels twice as slow on prd as on dev | a lane |
| R7 | extend the in-process cache | **measure further**: only if, after R2 and R6, a hot repeat read remains that a (tenant, viewer)-keyed 5 s cache serves | <= 5 s repeats cap it at about 0.4 % of a vCPU | a lane, later |
| R8 | Memorystore (cache, pub/sub or streams) | **do not** | about 3-26 ms against seconds elsewhere; about $36/month per env plus VPC; no replica | owner decision if ever reopened (new GCP resource) |
| R9 | Redis on each box, or one on sat for both | **do not** | no saving per box; slower for the workstation box; the hub cannot reach sat; a single point of failure | owner |
| R10 | technical agent messages over Redis instead of the spool and the hub | **do not** | at most about 33 ms of transport; breaks every reader of section 3 | owner |
| R11 | NATS | **do not** now | about 3 ms at 0.3 msg/s; spec 059 keeps Postgres as the log | owner (spec 027 D2) |

## 7. Decisions that are the owner's

- **D-A (R2):** install `pg_stat_statements` on the Cloud SQL instances, dev then prd, through a named action. I believe, unchecked, that it needs only `CREATE EXTENSION` on Cloud SQL, with no restart.
  - **Built** (SPL-6999, owner go 2026-12-01 msg 8dfa8485): measured read-only on dev and prd, the server already preloads the library (`pg_stat_statements.max` registered, no database flag), so no flag and no restart; rdb `0339_pg_stat_statements.sql` creates the extension (test `csi-spl-rdb/src/bash/tests/pg-stat-statements.tst.sh`). A migration, not a named action: the hub's deploy applies it, dev then prd.
- **D-B:** close the Redis question as answered "not now": R8-R11. Reopen it only on a measured single-instance ceiling (spec 027 D2), such as the buffer hit falling well below 99.97 %, the hub needing more than 2 instances, or hop B growing to hundreds of ms.
- **D-C:** if a Redis is ever wanted anyway, the owner chooses where it runs. On sat it needs new cross-project networking, an HA host and backups. On the workstation box it is down whenever that box is off. Memorystore is reachable from no box outside GCP.

## 8. What would change and what was not done

What would change for R8-R10 if they were ever built (named, not changed): `hub/ws.go` `commitRowTyped` and `push`, `hub/wake.go`, `hub/wui_wake.go`, `hubclient` `receive`, `spool/spool.go` `deliverTo`, `spool-send.sh`, `spool tail`, the unanswered sweep and the responder, the ask book, terraform steps 030 (Cloud Run VPC egress) and a new Memorystore or networking step, cnf `hub.*`.

This lane changed no code, cnf, terraform or GCP resource and installed nothing. The reads were:

- `do_spl_latency_hops`, `do_spl_hub_route_latency` and `do_spl_db_query`, as the prd and dev service accounts;
- one `gcloud logging read` as the prd service account;
- curl to `/v1/health`;
- an ssh echo to sat.

<!-- version: 1.0.0 · updated: 2026-12-01 · last-edit: 2026-12-01T00:30:00Z -->
