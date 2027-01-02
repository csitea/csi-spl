# 058: the fleet on many machines (one to many)

Status: **analysis done; fixes F1-F5 + N1 on trunk; the rest is assigned** (2026-10-02; CLE-77913, N1 CLE-77919).
Owner decisions on topic t1 `2efb3e78` (19:50Z, 19:51Z) are folded in: names `<ID>@<box>`, satellite box `sat`, ids 001-003 reserved on every box.
Plan: [plan.md](plan.md). Related: [057 the satellite](../057-satellite/spec.md),
rdb `0094_fleet_leases.sql` (CLE-77911), the satellite ansible port (CLE-77912).

## 1. What the owner asked for (verbatim)

> "the final /goal is to have as many agents running exactly the same way as
> those running on those box, but on the vm in the cloud, this might mean also
> some kind of checks on the actual concurrency model we have in the code now,
> because till now the connection was one to one, and now it becomes one to
> many which is always problematic in architectural changes like this one"

and earlier: "slowly take the execution on them and remove it from the
<home box>".

Words used below: the **home box** is the box PC that runs the whole fleet
today; the **satellite** is the GCP VM of spec 057 (box tag `sat`). A
**machine** is one of them. A **box id** is what the hub sees (`box-desk`,
`box-wui`, ...). These are different things, and conflating them is the root
of most of the risks below.

## 2. The one-machine assumptions, measured

Tree: origin/master at `f7efacbf`. Each row was read in the code, and each
verdict cites a test or the code line. **SAFE** means it works with two machines
under the target model of section 3. **BROKEN** means it fails with two machines
today. **FIXED** means it was broken and is now fixed on trunk by this lane.

### 2.1 The hub (Go, `csi-spl-api/src/go/spool-hub-api/internal`)

| # | what | today | verdict | proof |
|---|---|---|---|---|
| H1 | one live socket per **(tenant, box id)** | `hub/server.go`: `boxes map[[2]string]*session`; `hub/ws.go` `register`: the last hello wins and the old socket is closed **4409 superseded**. The loser's `hub-run` yields 10 s and says hello again, so a one-shot `hub-sync` no longer takes the box offline; superseded again within 60 s of that re-hello, it exits (`hubclient/supersede.go` `ErrSuperseded`, SPL-2712) | **BROKEN** when both machines seat the same box id: they evict each other in a loop. On two Cloud Run revisions, though, BOTH sockets stay live, and `ClaimSent` splits the box's queue at random between the machines | `TestLastHelloWinsOnlyForBoxRole`; `TestTwoMachinesOneTenantOwnBoxIDs` (own ids: no eviction) |
| H2 | box pin = one key per (tenant, box id) (`0001_hub_core.sql` pins PK) | a second machine that mints its own key for `box-desk` gets `pin_conflict` (`hub/rest.go`); sharing the key leads straight to H1 | **SAFE with own box ids**, each with its own key and pin | `TestPinRevokeAndForce` |
| H3 | roster replaced per box on every hello | `store/postgres.go` `SetRoster`: `DELETE ... WHERE tenant_id AND box_id`, then insert | **BROKEN** with a shared box id: presence flaps between the two machines' agent lists. **SAFE** with own ids | code |
| H4 | an agent id is unique only per box (`roster` PK `(tenant, box, agent)`) | the same id on two boxes gives `ambiguous_to_box` 409 to a send without `to_box` and to WUI `@agent` dispatch | **FIXED by F1** (disjoint id bands per machine) | `TestTamperedAndAmbiguousAndMissingPin`, `TestWUIDispatchRefusals`; `test-next-agent-id.sh` (control: two fresh roots both hand out `QWN-01`) |
| H5 | delivery, dedup and queue | `messages` PK `(tenant, msg_id)`, `deliveries` PK `(tenant, msg_id, to_box)`, `Enqueue ... ON CONFLICT DO NOTHING`; the queue relay (`hub/relay.go`) is per box, and `push` claims (`state='queued'`) before it writes | **SAFE**: a message goes to exactly one box, once. With a box id moved serially it is also SAFE: nothing is lost or doubled | `TestTwoMachinesOneTenantOwnBoxIDs`, `TestBoxTakeoverMidMessageLosesNothing` (msgs before, during and after the move, plus probes sent while the socket closes), `TestOfflineQueueAndHubDownFlush`, `TestRelayDeliversReplyStoredOnAnotherProcess` |
| H6 | unheard human post -> fallback responder (rdb 0067) | picks ONE agent across all live boxes of the tenant (responders list, then longest online); `ClaimFallback` PK `(tenant, msg_id)` | **SAFE**. Residual: the post-time path writes before it records, so it could race a sweep in another hub process. The 15 s `relaySweepGrace` covers that | `TestFallbackLongestOnlineAndOldClientSkipped`, `TestRelaySweepFallsBackAcrossProcesses` |
| H7 | channel post | one delivery per **member box** (`hub/channels.go` `routeChannel`) | **by design**: when agents on both machines are seated in a channel, both machines get the post. "Handled once" therefore comes from WHO is seated where (section 3.4), not from the hub | code |
| H8 | channel back-fill (rdb 0066) | its in-flight guard is an in-process `sync.Map` keyed by box, and it stamps only after sending | **BROKEN** only with a shared box id on two hub processes. **SAFE** with own ids | code |
| H9 | catch-up / replay (`acd575ad`) | keyed by tenant + msg; it signs in place only while the row is still unsigned, then routes like a fresh post | **SAFE** | code |
| H10 | WUI revision reload | browser sockets only (`/v1/wui/revision`) | **not affected** | code |
| H11 | box operator binding (`box_operators`) | per (tenant, box, human) | **SAFE**; the satellite's box needs its own grant | code |

### 2.2 The harness and the run actions (`csi-spl-orc`)

| # | what | today | verdict | owner |
|---|---|---|---|---|
| O1 | agent id allocation (`next-agent-id.sh`) | floor = max(local registry, local tmux, local dirs). A fresh satellite starts at `CLE-01` | **FIXED by F1**: `SPOOL_AGENT_ID_RANGE=<lo>-<hi>` in box.env | this lane |
| O2 | desk box id | `${DESK_BOX:-box-desk}` in 27 actions/scripts; `spool-install` builds a unique id but saves it nowhere, and 057 bootstraps with `--no-seat` | **FIXED by F2**: `SPOOL_DESK_BOX` in box.env is the default everywhere (`lib/bash/funcs/spl-desk-box.func.sh`). It is still a literal in `spl-dispatch-lease.func.sh` and `spl-dispatch-setup.func.sh` | this lane; the 2 lease files: CLE-77911 |
| O3 | local-mode `spool send` to an agent that lives on the other machine | `internal/spool/spool.go` `ensureAgent` `MkdirAll`ed an orphan inbox and reported `delivery: local` | **FIXED by N1**: the binary refuses an unknown local id (exit 3); `spool-send.sh` / `agent-send.sh` relay it through this machine's desk and the hub, and the receiving sidecar copies it into that machine's `/var/spool-hub` inbox (`SPOOL_FLEET_ROOT`) | CLE-77919 |
| O4 | `SPOOL_ORCHESTRATOR_ID` (default `CLE-00`) | a satellite agent's reports landed in the satellite's own `CLE-00` dir | **FIXED by N1**: `--to orchestrator` resolves to the orch fleet-lease holder (`lease.orch`), relayed when it is on the other machine; the seed prompt uses it | CLE-77919 |
| O5 | dispatch lease | local `/proc` liveness check | being moved to the hub: `fleet_leases` (0094) | CLE-77911 |
| O6 | dispatch post-drop dir `$SPOOL_ROOT/dispatch/posts` | local | must follow the lease holder | CLE-77911 |
| O7 | unanswered sweep | local state, but reads the hub DB | **BROKEN** if installed on both machines: the same nags go out twice | CLE-77911 (gate on the lease holder) |
| O8 | gap feed | reads the local `/var/spool-hub/agents/<id>.json`, so a dispatcher on the other machine shows as a GAP | **BROKEN** across machines | CLE-77911 (read the hub roster) |
| O9 | desk-reconcile cron | its header says "It runs on ONE box". Seat up/retire is per machine | **SAFE** with own box ids. Its side-effect steps (dispatch tick, welcome, responder sweep) need the lease gate | CLE-77911 |
| O10 | lobby welcome ledger `<state>/welcome/...` | local claim file | **BROKEN** if a greeter is set on both machines: the same person is greeted twice | CLE-77911 (lease gate) |
| O11 | mirror hooks (036), `SPOOL_POKE` sidecar, tmux and notify paths | per machine (local glob, local socket) | **SAFE** with own box ids | — |
| O12 | box.env written by the satellite setup | — | the satellite must set `SPOOL_DESK_BOX` + `SPOOL_AGENT_ID_RANGE` (+ `SPOOL_AGENT_USER`) | CLE-77912 |

### 2.3 Git and deploys

| # | what | verdict |
|---|---|---|
| G1 | each machine has its own clone and worktrees (`satellite-bootstrap.func.sh`), and pushes go `HEAD:master` with the fetch + rebase + `merge-base --is-ancestor` loop | **SAFE**: the git remote is the lock, and trunk stays linear |
| G2 | the version tag is claimed by pushing it (`do_release_version`), and CI has its own concurrency groups | **SAFE**: the remote is the lock |
| G3 | pre-push green cache `~/.cache/csi-spl/pre-push.*` | **SAFE**, per machine (it just re-runs more often) |
| G4 | `git worktree list` is the "who owns what" map every brief tells agents to read | **FIXED by N2**: it saw one machine's lanes only. The fleet-wide lane map on the hub (rdb `0096_fleet_lanes`, `spool lane`) has one row per agent `<ID>@<box>` with repo, branch, scope, files, topic and state. The spawn writes it, exit-clean sets it done, and the seed prompt's scope check and `/spawn-an-agent` read it (`lane-map.sh`, `do_spl_lane_map`; `--check` exits 3 on an owned path). `lane-map.tst.sh` covers two simulated machines; its control shows the local-only map is blind |

### 2.4 Operations only the home box can run

| # | what | verdict |
|---|---|---|
| P1 | the tenant root key (`ROOT_KEY_JSON`), needed for a box's first pin | **SAFE without moving it**: `do_spl_desk_pin` admin mode (`BOX_PUBKEY` + `ROOT_KEY_JSON`) pins the satellite's public key FROM the home box. The root key never leaves it |
| P2 | per-env SA keys, GitHub token | copied by `do_satellite_creds_push` (057) |
| P3 | Cloud SQL proxy ports | per machine |
| P4 | the operator role of the orchestrator (prd mutations, owner-gated) | follows the fleet lease's orchestrator role. The owner's go is still per call |

## 3. The target model

### 3.0 Naming (owner, t1 2efb3e78)

> "so let's change the naming convention of the sessions names to be
> CLE-<<id>>@<<box> where box shold be preferably a 3 letter ... aka the new
> boxname should be just sat"
>
> "let's establish the rule that the 001 , 002 and 003 id's will "special" for
> now for the orchestrator and for the master and the fail-over dispatchers"

| thing | format | where it is enforced |
|---|---|---|
| an agent, everywhere (address, tmux window, claude `--name`, lease holder) | `<ID>@<box>`, e.g. `CLE-002@sat` | windows/sessions: `spool_decorate`, `an_decorate`, `agent-identity.py want_name` (F5); lease: rdb 0095 (CLE-77911); WUI commands: F3 |
| `<ID>` | `^[A-Z]{2,4}-[0-9]+$`, unchanged | `msg.ValidID`, `spool_valid_id` |
| `<box>` | the machine's desk box id, `^[a-z0-9][a-z0-9-]{0,31}$`, 3 letters preferred, from box.env `SPOOL_DESK_BOX` | `spl_desk_box_default` (F2), `box-config.sh` |
| this box's name anywhere else (an `<ID>@<box>` sender, a beat, a note, a record's box column) | the configured name, never the OS hostname (a machine's hostname need not be its box name; SPL-4201): `SPOOL_DESK_BOX`, then `SPOOL_BOX_TAG`, from the environment, then box.env; `hostname -s` only on a machine with neither | `spl_box_name` (`lib/bash/funcs/spl-desk-box.func.sh`); gate `csi-spl-orc/src/bash/tests/box-name-from-cnf.tst.sh` (a stub hostname, and a ratchet on any new `$(hostname` in the shell) |
| reserved on every box | `CLE-001` orchestrator, `CLE-002` master dispatcher, `CLE-003` failover | the allocator never hands out 1-3 (F4); they are only `--claim`ed |

Every parser reads both `<ID>@<box>` and the older `<tag>: <ID>` during the
switch. `SPOOL_NAME_STYLE=colon` writes the old shape.

The owner's point, "the cle<<n>> will never have collision", holds for the hub:
it routes on `(box, ID)`. A send or WUI command that NAMES the box (`--to-box`,
`to_box`, `@ID@box`) reaches exactly that agent (`TestWUIDispatchToBoxPinsTheSameIDOnTwoBoxes`).
What still keys on the bare id:
1. a send or WUI `@ID` command WITHOUT a box. When the id is live on two
   boxes it is refused with `ambiguous_to_box` (409), never delivered to the
   wrong agent. The reserved ids 001-003 are such ids by design, so commands
   to them must name the box.
2. each machine's local spool dirs (`$SPOOL_ROOT/<ID>`). These are per
   machine, so a bare id is enough there.
Lane ids therefore keep the per-machine band (F1) during the switch, so that
older tools sending a bare id still find exactly one agent.

### 3.1 One machine = one box id per tenant

- Each machine answers from its own desk box. During the switch the home box
  keeps its hub box `box-desk`, so no live DM URL, pin or seat changes; its
  3-letter name goes into its own box.env at migration step M5. The
  satellite's box is `sat`. It is set once in the machine's box.env
  (`SPOOL_DESK_BOX`, F2), with its own key minted on the satellite and pinned
  from the home box (P1).
- A box id is never live on two machines at once. It moves only as a serial
  takeover (3.5).

### 3.2 Per-machine vs hub-shared

| per machine (local disk) | shared (the hub) |
|---|---|
| `$SPOOL_ROOT`, registry.tsv, the identity map `agents/`, box.env | messages, deliveries, queue (per box id) |
| desk state + box keys (`~/.local/share/<org>-<app>/cloud/<env>/desk/<tenant>/<box>`) | pins, roster, presence, box operators |
| tmux, notifier, mirror hooks, the hub-run sidecar | fleet leases (0094): orchestrator, dispatcher, and every cron that has a side effect |
| clones, worktrees, the pre-push cache | git trunk, version tags |

### 3.3 Agent ids

**The bands below ENDED with the legacy ids (specs/061 §3.3, owner
2026-10-02).** Every machine now numbers `004-999` on its own (`c-004`...),
from a per-machine cursor that rolls `999 -> 004`, and an agent is unique as
`<ID>@<box>`: the hub keys agents on (id, box) (061 §3.3.1).
`next-agent-id.sh` ignores `SPOOL_AGENT_ID_RANGE`; a box.env line that still
sets it is harmless and may be dropped. Kept for the history of the legacy ids:

Every machine allocated fresh ids inside its own **band**
(`SPOOL_AGENT_ID_RANGE`, F1). Bands were written in this spec and were disjoint:

| machine | band | note |
|---|---|---|
| home box | `1-99999` | the current floor is in the 77000s; raise it here when it nears 99999 |
| satellite | `100000-199999` | |
| next machine | `200000-299999` | one line per machine |

The role ids `CLE-001`/`002`/`003` exist on EVERY box (section 3.0). The
allocator never hands out the numbers 1-3; the role ids are claimed
explicitly (`--claim`), and an explicit claim outside the band works but warns.
The fleet lease decides which machine's trio acts.

A hub-issued id (one counter per tenant) was considered and not chosen. It
needs a hub round trip on every spawn, and a spawn while the hub is down would
fail. Bands keep spawning offline and need no new table.

### 3.4 One post, handled once fleet-wide

1. A DM / `agent@box` send goes to exactly one box (H5). A WUI command names
   the box with the frame's `to_box` or an `@ID@box` mention (F3).
2. An unheard human post goes to ONE responder across all boxes (H6).
3. A channel post fans out per seated box (H7). So the rule is that a role
   which ACTS on posts (orchestrator, dispatcher, greeter, sweeps) is
   seated and run **only on the machine holding that role's fleet lease**.
   Lane agents are seated only on their own machine's box.
4. Crons with side effects (O7-O10) run their step only where
   `fleet_leases` names this machine as the holder. Every machine still runs
   its own seat reconcile.

### 3.5 Handover

- **A role** (orchestrator, dispatcher): moves by the fleet lease (CAS on
  `gen`, hub clock). The new holder seats the role's agent on its own box. The
  old holder's loop sees that it lost and stops acting.
- **A lane agent** moving machines: on the new machine, `--claim <its id>`
  (outside the band, so it warns, by design) and `--resume`. Seat it on the new
  box, then `do_spl_desk_down` it on the old one. Messages already queued for
  `<id>@<old box>` stay with the old box until that box drains them, so finish
  the move BEFORE retiring the old box.
- **A whole box id** (retiring the home box while keeping `box-desk`):
  stop the old machine's sidecar FIRST, copy the desk key, then the new machine
  says hello. The queue drains to it, and nothing is lost or doubled.
  `TestBoxTakeoverMidMessageLosesNothing` proves this, including a takeover
  while the old socket is still live (it gets 4409). Two live holders are what
  H1 forbids: never run both sidecars.

### 3.6 Migration: satellite primary, home box retired

| step | what | gate |
|---|---|---|
| M0 | now: the home box is primary; the satellite runs the standby trio under the fleet lease | CLE-77911 |
| M1 | satellite box.env: `SPOOL_DESK_BOX=sat`, `SPOOL_AGENT_ID_RANGE=100000-199999`, `SPOOL_AGENT_USER`; key minted on the satellite; pin from the home box via `do_spl_desk_pin` admin mode, per tenant and env; box operator grant | box.env: done by CLE-77912 (`0fda3b8f`, playbook role 08); owner go for each prd pin |
| M2 | the side-effect crons are gated on the lease holder (O6-O10); new lanes spawn on the satellite | CLE-77911 |
| M3 | cross-machine reports via the hub (O3, O4: done, N1), plus the lane map on the hub (G4) | N1 done (CLE-77919); N2 open. Live needs M1 (the satellite desk pinned) and `SPOOL_FLEET_ENV`/`SPOOL_FLEET_TENANT` (or `LEASE_ENV`/`LEASE_TENANT`) on each machine |
| M4 | the roles flip: the fleet lease is handed to the satellite | owner go |
| M5 | home box retired: its lanes finish or move (3.5); then EITHER `box-desk` is taken over serially by the satellite, OR the home box re-seats under its own 3-letter box and `box-desk` is unpinned | owner choice |

## 4. Fixes made in this lane

| id | fix | commit | test |
|---|---|---|---|
| F1 | per-machine agent-id band `SPOOL_AGENT_ID_RANGE` (box.env); allocator floor, band full = exit 1, explicit claims outside the band warn | `d8905f7a` | `spawn-agents/tests/test-next-agent-id.sh` (two simulated machines: no common id; the control shows the collision without bands) |
| F2 | per-machine desk box `SPOOL_DESK_BOX` (box.env) is the default of every `DESK_BOX`/`AGENT_BOX` | `f7efacbf` | `spawn-agents/tests/test-desk-box-default.sh` |
| N1 | cross-machine sends and reports: unknown local id refused (`unknown_local_agent`, exit 3); `spool-send.sh` relays a non-local id via the desk sidecar + hub roster (`spool-fleet-relay.sh`); the receiving sidecar copies agent DMs into `SPOOL_FLEET_ROOT`; `--to orchestrator` = the orch lease holder. Details: `SPEC-spool-fleet-roles.md` 4.2 | CLE-77919 | `internal/hub/fleet_send_test.go` (two machines, both ways, reports while the lease flips), `internal/spool/fleet_test.go`, `spawn-agents/tests/test-fleet-send.sh` |
| F3 | a WUI command names its agent's box: frame `to_box` or `@ID@box` pins the route; a bare id on two boxes stays `ambiguous_to_box` | `d02b84d3` | `TestWUIDispatchToBoxPinsTheSameIDOnTwoBoxes` |
| F4 | the allocator never hands out 1-3 (reserved role ids) | `761ddac9` | `test-next-agent-id.sh` |
| F5 | windows and claude sessions are named `<ID>@<box>`; every parser reads both shapes; `SPOOL_NAME_STYLE=colon` | `94ced000` | `test-agent-top.sh`, `test-restore.sh`, `test-spawn-window-riname.sh`, `test-tmux-close-window.sh`, `test-agent-identity*.sh` |
| T1 | hub tests for the one-to-many cases | `d5b5a8bd` | `internal/hub/multimachine_test.go`: two machines seated in one tenant, routed once; takeover mid-message loses nothing (memory, `-race` x15, Postgres x5) |
| N2 | the fleet-wide lane map (G4): hub table + `lane` frame + `spool lane` (a list is read over one connection, compressed with permessage-deflate and up to 4 MiB per page when both the box binary and the hub know it (256 KiB plain otherwise): SPL-9286, SPL-10070, SPL-10312); `do_spl_lane_map` (read, joined with this machine's worktrees; `LANE_CHECK` = the collision check) and `do_spl_lane_put` (spawn: live, exit-clean: done); the seed prompt SCOPE block and the spawn commands read it instead of `git worktree list`. Shared once the machine has a fleet (`LANE_FLEET`, else lease.conf `LEASE_FLEET` / `LEASE_ENV` / `LEASE_TENANT`); without one it is the local worktrees. A local row with a live pane on this box shows unless this box's own hub row is live (SPL-5003; other boxes still read the hub rows). SPL-10013: a hub dial with no connection after 1 s starts another beside it (4 at most, the first connection wins), because one lost DNS answer cost 5 s; tries that time out in the name lookup, TCP or TLS while the hub answers plain https say `slow network of <box>`, not `check the hub` | CLE-77920 `6f9f50ac` (hub) + the orc commit | `internal/hub/box_lane_test.go`, `internal/store/fleet_lane_test.go` (memory + Postgres), `csi-spl-orc/src/bash/tests/lane-map.tst.sh`, `spawn-agents/tests/test-spawn-dry-run.sh` |
| N1b | a bare role id (`c-001`, `c-002`, `c-003`, any vendor letter, no `@<box>`) sent with `spool-send.sh` by a sender that is NOT a role seat goes to its role's CURRENT holder, any box: 001 the orch lease (`lease.orch`), 002 and 003 the dispatch lease (`dispatch/lease`); before, it stayed on the sender's own same-named seat, standby or not (2026-12-21: an R7 PASS sat in a standby `c-002` for ~30 min). Unchanged: `<ID>@<box>`, a role seat's own bare send (same-box siblings), `--poke-only`, a non-role id. A mirror that names no holder: sent locally as before, with one `to: WARN` line. `send_role_route`, `spool_fleet_role_holder` | SPL-8894 | `spawn-agents/tests/test-spool-send-role-route.sh` |

## 5. Out of scope

- Changing the hub's one-socket-per-box rule (H1). It is the right rule. The
  fix is to never share a box id, not to fan out to two sockets.
- Any GCP or prd mutation (pins, operator grants, lease handover): owner go per call.

## 6. `<ID>@<box>` through the local stack (CLE-77924)

Owner, t1 `2efb3e78` (01:25Z): "we must rewrite also he local code to avoid
collisions , the whole stack". This section is the plan. No live path changes
until CLE-001 schedules the cut-over (6.4).

### 6.1 Inventory: every local place keyed by the bare id

Measured on the home box, 2026-10-02: `/var/spool-hub` has 198 entries and 134
identity-map files, and `dispatch/lease` already reads `CLE-002@box-desk`.
The **shared?** column says whether two machines can ever write the same
name. That is the only way a bare id can collide, because F1 bands keep lane
ids unique per machine and the role trio 001-003 is unique per machine too.

| # | place | today | shared? | new shape | migration | rollback | live agents hit |
|---|---|---|---|---|---|---|---|
| L1 | agent mailbox `$SPOOL_ROOT/<ID>/{inbox,outbox,archive,.pokes,.mirror}` | dir `<ID>` | no, but the N1 fleet bridge and an agent moving machines (3.5) both write here by id | real dir `<ID>@<box>`, compat symlink `<ID>` -> `<ID>@<box>` | `do_spl_naming_migrate`: one `renameat2(RENAME_EXCHANGE)` per agent (6.2) | the same exchange back, then remove the qualified self-loop | every agent; none has to stop (6.2) |
| L2 | the `$SPOOL_ROOT/*/` scans: `spool tail`, `next-agent-id.sh` floor 3; and the same rule in each desk root (`hubclient.scanAgents`: hello, re-announce, fallback, back-fill) | count a DIR named exactly `<ID>` | — | count `<ID>` and `<ID>@<box>` dirs, each id once; a symlink is never counted | code (6.3 C2/C3), lands BEFORE any dir moves | — | the hub-run sidecars scan their own desk roots (`<state>/desk/<tenant>/<box>/spool`), NOT `/var/spool-hub`, so the roster does not depend on this move (measured: every sidecar's `SPOOL_ROOT`). An older `spool` reads a migrated `/var/spool-hub` as empty in `spool tail` only. Hence the binary gate in 6.4 |
| L3 | creating a mailbox: `next-agent-id.sh` claim (`mkdir`), `spool` `ensureAgent` | `mkdir <ID>` | — | with `SPOOL_DIR_LAYOUT=qualified` (box.env): `mkdir <ID>@<box>` (the atomic claim) + symlink `<ID>`; a claim refuses when either name exists | code (C2/C3); the satellite sets it in box.env from day one | drop the box.env line: new agents get `<ID>` again, and existing ones stay readable by both names | none |
| L4 | every reader/writer by path: `spool send/recv`, `spool-send.sh`, `agent-send.sh`, `spool-notify*.sh`, `agent-watch.sh`, `kill-your-self-report.sh`, mirror hooks, poke retry, the fleet bridge | `$SPOOL_ROOT/<ID>/...` | — | unchanged: the bare symlink resolves | none | — | none |
| L5 | identity map `$SPOOL_ROOT/agents/<ID>.json` | one file per id, written tmp + rename | no (per machine) | **unchanged**. A symlinked file would be replaced by the writer's rename and go stale | none | — | — |
| L6 | `registry.tsv` column 1 | bare id | no | unchanged; its readers already strip `<tag>: ` and `@<box>` (`KnownLocal`, F5) | none | — | — |
| L7 | dispatch `lease` / `lease.orch` | `<ID>@<box>` | hub (0095) | done (CLE-77911) | — | — | — |
| L8 | dispatch `posts/`, `unanswered.*`, `gaps.<env>.state`, `renew.<ID>.pid`, welcome ledger | per machine, bare id inside | no; the side-effect steps are gated on the lease holder (O6-O10) | unchanged | — | — | CLE-77911's lane |
| L9 | worktrees `/opt/csi/<repo>-wt/<ID>` | per clone | no | unchanged: the lane map (N2) already shows them as `<ID>@<box>` | none | — | — |
| L10 | branches `<ID>-<scope>` | local to each clone | **yes, once pushed**: trunk-only pushes never push them, but a throwaway gate branch (`gh workflow run --ref`) does, and `CLE-002-*` exists on every box | a branch pushed to the shared remote carries the box: `<ID>-<box>-<scope>` | rule only; local branches unchanged | — | — |
| L11 | tmux windows, claude `--name` | `<ID>@<box>` | — | done (F5) | — | — | — |
| L12 | crons (desk reconcile, lease renew, unanswered, weekly scan) | no agent id in the cron line; the id comes from lease.conf | no | unchanged | — | — | — |
| L13 | desk state `~/.local/share/<org>-<app>/cloud/<env>/desk/<tenant>/<box>` | already box-keyed | — | unchanged | — | — | — |
| L14 | hub addresses (`to`, `from`) | bare id + `to_box` | hub | done (F3, N1) | — | — | — |

So the one local namespace that changes is L1, plus the code that reads it
(L2, L3). Everything else is already `<ID>@<box>`, private to one machine,
or a file whose writer would break a symlink (L5).

A desk seat is a real dir, never a link to another id (SPL-8483). The L2
scan skips links in each desk root too, so a seat behind one is never
announced. On prd sat (2026-12-18, n=8 customer workspaces) `a-001` and
`a-003` were links to `c-001` / `c-003`; `do_spl_desk_up` took them for
seated dirs and every reconcile tick waited out `spl_desk_wait_roster`
(about 100 s) per workspace. `do_spl_desk_up` now replaces such a link with
a real dir before it starts the sidecar (`spl_desk_seat_real` in
`csi-spl-orc/src/bash/run/spl-desk-up.func.sh`) and logs a WARN naming the
target, whose dir and mail it leaves as they are. The L3 compat link
`<ID>` -> `<ID>@<box>` is kept: the scan counts its target dir. Only a
relative link to a real dir in the same desk root counts as that compat
link; a link out of the root whose target is named `<ID>@<box>`
(`/var/spool-hub/a-001@sat`) is replaced like any other, and nothing is
written into its target.
`do_spl_desk_up_all` still seats an agent whose desk entry is such a link,
so the reconcile repairs it on its next tick. Test:
`csi-spl-orc/src/bash/tests/desk-up-symlink-seat.tst.sh`.

### 6.2 Why no message can be lost

- After the move both names reach the SAME directory. A writer that still
  uses `<ID>` (an old binary, a script, a running agent's `spool recv`) writes
  where the new reader reads. There is no second tree to reconcile, so the
  symlink IS the dual read.
- The move is one syscall per agent. The action first creates the symlink
  `<ID>@<box>` -> `<ID>@<box>` (a self-loop that nothing resolves), then
  `renameat2(RENAME_EXCHANGE)` swaps it with the dir `<ID>`. Before the call
  `<ID>` is the dir; after it, `<ID>` is the symlink that resolves to the dir
  now at `<ID>@<box>`. There is no instant where `<ID>` is missing, so no
  writer can `mkdir` an orphan `<ID>` in a gap. A plain `mv` + `ln -s` has
  that gap, and the test control shows it.
- Rollback is the same exchange back, then the self-loop at `<ID>@<box>` is
  removed. It is gap-free too.
- Idempotent: an agent that is already `<ID>@<box>` (dir) + `<ID>` (symlink to
  it) is skipped; a self-loop left by a killed run is finished or removed.

### 6.3 The code (lands first; changes nothing live)

| commit | what | test |
|---|---|---|
| C1 `9ee2efc8` | this plan | — |
| C2 `cd969882` | Go: `ScanAgents` (the roster scan) and `Tail` count `<ID>@<box>` dirs and never a symlink; `ensureAgent` honours `SPOOL_DIR_LAYOUT=qualified` + `SPOOL_DESK_BOX`; `spool layout` prints the scanned ids | `internal/spool/layout_test.go` (control: the old scan reads a migrated root as an EMPTY roster) |
| C3 `c936bda9` | orc: `next-agent-id.sh` reads and claims both shapes (`SPOOL_DIR_LAYOUT` from box.env); `do_spl_naming_migrate` (`DRY_RUN=1` default, `ROLLBACK=1`, `ONLY`/`SKIP`, idempotent, role ids 003/002/001 last, refuses `box-desk` and a `spool` without `layout`, rolls itself back when the id set changes) | `naming-migrate.tst.sh`: 5 writers x 600 deliveries by the bare path DURING the move, zero lost, no orphan dir; rollback; re-run = no-op; control: `mv` + `ln -s` leaves an orphan dir. `test-next-agent-id.sh` (qualified claims, races) |
| C4 `b7bc281b` | the desk cron honours `<spool root>/.desk-reconcile.<env>.pause` (fresh: seat steps skipped, lease + dispatch still run; older than 30 min: ignored with a WARN) | `desk-cron-trunk.tst.sh` section 5 |
| C5 `8d742c0a` | `do_spl_desk_rebox` (6.5) | `desk-rebox.tst.sh` |

Live dry run, 2026-10-02: `NAMING_BOX=<box> ./run -a do_spl_naming_migrate` plans 192 mailboxes and touches nothing.

### 6.4 Decisions (CLE-001, topic `2efb3e78`, 2026-10-02)

1. The mailboxes are renamed ONCE, straight to the machine's own 3-letter box. There is no interim `<ID>@box-desk`, and `do_spl_naming_migrate` refuses `box-desk`. So the home box first gets its own box id (M5, 6.5), and only then do its folders move.
2. One cut-over window, after the satellite trio is seated and CLE-77911's takeover drill passes. The satellite holds the lease during the home box's switch, so dispatch has no routing gap. Order in the window: the satellite takes the lease, the home box re-seats on its own box (6.5), the mailboxes move (6.2), and then the home box takes the lease back.
3. The satellite starts on the new layout (`<ID>@sat` folders: `SPOOL_DIR_LAYOUT=qualified` in its box.env before its first spawn).

### 6.5 The home box's desks: `box-desk` -> its own box (M5)

The hub keys four things on the box id: pins, the roster, `channel_subscriptions` and `box_operators` (rdb 0001/0002/0040). A queued delivery is keyed on the box too, and it **cannot be re-pointed**: the envelope is signed with its `to_box`, and a box refuses a frame for another box (`hubclient.receive`). So the old box drains its own queue. `do_spl_desk_rebox` does one step per call, per env and tenant:

| step | what | goes offline? |
|---|---|---|
| `pin` | mint the new box's key, pin it with the tenant root key (`do_spl_desk_pin` self mode) | no |
| `copy` | copy `box_operators` + `channel_subscriptions` + `agent_id_aliases` rows to the new box, `backfilled_at` set (no back-fill burst; removals and legacy-id aliases carry over too), and move the LIVE `fleet_lanes` rows to it | no |
| `drain` | cron pause; old sidecar down; the seated agents recorded in `<desk>/rebox-seated.txt` and their dirs parked; ONE `spool hub-sync` as the old box: its hello announces an EMPTY roster, and it pulls every delivery still queued for it into the inboxes (fleet copy + pane notice) | yes, until `seat` |
| `seat` | the recorded agents seated on the new box, seated-only, mutes kept | back online |
| `resume` | remove the cron pause | — |
| `verify` | READ-ONLY, runs under the DRY_RUN default: per box the pin, roster, channel seats and unacked deliveries; fails while a drained old box still has an unacked delivery | — |
| `retire` | drain again (a WUI DM from an old `<ID>@box-desk` page queues for the old box), delete its subscription/operator rows, revoke its pin | — |

`TENANT_ID=all` runs one step for every tenant whose old-box desk is pinned on this machine, stopping at the first failure.

Lessons of the home box's `box-desk` -> `<box>` window (2026-10-02, dev first):

- **Write the pause one cron tick (3 min) BEFORE `drain`.** `drain` writes it, but a desk cron tick that started seconds earlier still re-seated the old box (dev t1, 21:51Z): the roster then shows the agents on BOTH boxes and a DM to a bare id is refused `ambiguous_to_box`. Re-running `drain` with the pause in place cleared it.
- **`drain` may exit 1 on a stale local pin** of an unrelated box in the desk's `pins/` cache (`pin_conflict (local pin for box-orc-probe ...)`) after the sync itself completed (`"pending":0` in `rebox-drain.log`, roster empty). `verify` is the check that counts.
- **Run the steps from the shared checkout, not a worktree:** `seat` starts the new sidecar with `SPOOL_NOTIFY_CMD` under `$APP_PATH`, so a worktree path dies with the worktree.
- `box.env SPOOL_DESK_BOX` is also the lease machine and the orch rotation's box (`ROTATE_BOX`): flip it only between rotations, never while one is open.

Between `drain` and `seat` an agent is on no roster for seconds. A box send to it is refused loudly, not queued and lost. After `retire`, a DM from an old `<ID>@box-desk` page is refused (`unpinned_box`); the DM list shows the `<ID>@<new box>` peers.

Desks on the home box today (2026-10-02, `<state>/desk/<tenant>/box-desk`): dev `t1`, `w12live1`; prd `t1`, `csi-rel`, `csitea`, `e2e`, `ws-a`, `ws-c`, `sibling-prj`. The other boxes there (`box-rsp`, `box-ci`, `box-lat`, `box-mirror`) are not `box-desk` and are not touched.

Outside this lane, for the window: `dispatch/lease.conf` names `LEASE_MACHINE` / `LEASE_DESK_BOX` / `LEASE_PRIORITY` with `box-desk` (CLE-77911's file), and the dispatcher seats come over through `copy`.

### 6.6 The window runbook

Owner go needed: prd `pin`, `copy`, `drain`, `seat` and `retire` (pins and DB rows), as for every prd mutation.

| # | what | duration |
|---|---|---|
| 0 | pre-checks: the satellite trio seated, the takeover drill green (CLE-77911); trunk carries C2-C5; each step's DRY_RUN read | — |
| 1 | the satellite takes the fleet lease (CLE-77911's handover) | ~1 min |
| 2 | per env and tenant: `pin`, then `copy` (no one offline yet) | ~10 s each |
| 3 | append `SPOOL_DESK_BOX=<box>` to `/var/spool-hub/box.env` | — |
| 4 | per env and tenant: `drain`, then at once `seat` | ~30 s each; that tenant's agents are offline in between |
| 5 | rebuild the host `spool` and each agent user's tool `spool` (`spool layout` must answer), then `DRY_RUN=0 NAMING_BOX=<box> ./run -a do_spl_naming_migrate`, then append `SPOOL_DIR_LAYOUT=qualified` to box.env | seconds |
| 6 | per env: `resume`; check `spool layout`, the WUI roster shows `<ID>@<box>` online, one probe each to CLE-002 and CLE-001 | ~5 min |
| 7 | the lease goes back to the home box | ~1 min |
| 8 | later, after a quiet day: per env and tenant `retire` | ~10 s each |
| R | rollback: `ROLLBACK=1` naming migrate + drop the box.env lines; move `<desk>/rebox-retired/<ts>/<ID>` back into the `box-desk` desk root and re-seat with `do_spl_desk_up_all DESK_BOX=box-desk DESK_SEATED_ONLY=1` (its pin stays until `retire`) | minutes |

## 7. Same-box messages reach the hub as a record (SPL-6513, latency action 3)

Owner HUM-10, t1 `e3b16fea`, form `ae452613`: a hub record plus a box file
within 10 s, same box first. The latency panel measured 0 % of about 3,700
same-box messages a day on the hub (lat-hub, lat-box, 2026-11-25), so the
owner saw none of them.

### 7.1 The path

1. `spool-send.sh` delivers locally as before: the inbox file, the outbox
   copy and the poke. Nothing on that path waits on the hub.
2. On a local delivery (`delivery: local`, not a probe line) it starts
   `scripts/spool-record-forward.sh` detached, with the message's msg_id.
3. The forwarder calls `spool-fleet-relay.sh --record-of <msg_id>`. Through
   this machine's desk sidecar, that runs
   `spool send --record-of <msg_id>`. The desk signs the copy to its own box
   (`to_box` = the sending box) and sends it on a one-shot session with the
   send-frame flag `record_only`.
4. The hub (`internal/hub/record_only.go`) stores the row once and shows it
   to the browsers. It writes no deliveries row, pushes to no box, and runs
   no channel fan-out and no tail frame. It answers `delivery: recorded`.

### 7.2 Rules

| case | what happens |
|---|---|
| a msg_id the hub already holds (a retry, a replay with a new ts, a cross-box message) | `recorded`, nothing stored, nothing delivered |
| a `record_only` frame whose `to_box` is not the sending box | refused, `record_not_local` |
| a hub whose welcome does not announce `record_only` (one deployed before SPL-6513) | sent nothing; the copy waits in `.hub/pending-record/` until a hub that announces it takes it, and the 10 s scan of that session neither reads that queue nor flushes for it |
| the record queue past 5000 copies (no hub has taken records for about a day and a third at ~3,700 same-box sends a day) | the oldest copy is deleted, one WARN line each: the hub then lacks the record of a message its receivers already have; no delivery is lost |
| hub down | the signed copy waits in the desk's `.hub/pending-record/`, and the sidecar flushes it on its 10 s scan |
| no fleet desk, or no live sidecar | not recorded; one line in `$SPOOL_ROOT/.record/forward.log` |
| attachments | the copy carries the body only |

The record queue is its own directory, beside `pending/`. An older sidecar
flushes only `pending/`, and an older hub ignores `record_only`, so either
one would deliver a record as a normal message.

So the box sends a record only to a hub whose `welcome` frame lists the
feature `record_only` (`wire.FeatureRecordOnly`); the roll-out order no
longer matters. It did matter before this check: on 2026-11-25 the box
scripts went live at 20:12Z while both hubs still ran `20a235b7`. On one box,
21 of 21 copies (20:13Z to 20:23Z) were answered `sent`, not `recorded`,
and the receivers got such messages twice under one msg_id: 7 on a second box from
20:14Z (counted in one inbox archive), and one on the first.

Each record is a row of the 006 message quota, like any stored message.
The ts of the record is the time of the copy, at most a few seconds after
the local one.

### 7.3 Tests

- `internal/hub/record_only_test.go`, on the memory store and on Postgres
  (`SPOOL_TEST_PG_DSN`). n = 20 same-box sends give 20 inbox files, 20 hub
  rows and no deliveries row. A replay and a cross-box msg_id store
  nothing. With the hub down the copy waits in the record queue, and the
  flush sends it once. With the hub's `record_only` feature taken off the
  welcome, all three fail (the red control).
- `internal/hubclient/record_test.go` `TestRecordNeverSentToAnOldHub`: a hub
  whose welcome lacks the feature gets no send frame; the copy stays queued,
  and the first session on a hub that announces it sends it once. With the
  check forced open, it fails with `delivery "sent"` (the red control).
  The scan of a session on such a hub does not count the queue (red control:
  counted, it fails). `TestRecordNotSentAfterARollbackToAnOldHub`: a box that
  reconnects from a new hub to an old one sends the old one nothing.
  `TestRecordQueueIsBounded`: with the cap at 3, five copies to an old hub
  leave the three newest, and `spool hub-queue` shows `records: 3` (red
  control: without the trim all five stay).
- `spawn-agents/tests/test-spool-record-forward.sh`: one inbox file, one
  poke and one forward per send (n = 20), each forward with its msg_id. A
  probe line starts no forward. A hub leg that hangs for 8 s does not delay
  the send. It also checks the forwarder and relay arguments.

## 8. The Auth Replicator (SPL-7854)

A trusted box takes the fleet's Claude Code sign-in from the hub, sealed to
its own desk key; the source box publishes each renewal, and a replica
publishes a renewal of its own back (both ways, owner msg 57d3813f):
[auth-replicator.md](auth-replicator.md).

## 9. Login peers: the refresher renews early (SPL-7898)

The fleet shares one Claude login. A box whose box.env names
`SPOOL_LOGIN_PEERS` is the **one refresher**: its login-check
(`csi-spl-orc do_spl_agent_login_check`, every minute) pushes its credential
to each peer over ssh. A peer keeps the refresh token. Every claude process
refreshes the login on its own when the token is about 5 min from expiry,
and before it does, it re-reads the file.

### 9.1 What broke (the peer box, 2026-12-13 and 2026-12-14)

Read from the peer's `cred.log`, `cron.log` and the `.bak-login-<UTC>` names
(the time of each push). The refresher minted the new token 8 h before its
expiry:

| cycle | old token expires | refresher minted | push landed on the peer | lag | the peer |
|---|---|---|---|---|---|
| 12-13 a | 01:15:48Z | 01:10:50Z | 01:11:33Z | 43 s | ok |
| 12-13 b | 09:10:50Z | 09:05:51Z | 09:06:12Z | 21 s | ok |
| 12-13 c | 17:05:51Z | 17:00:53Z | 17:15:37Z | 14 m 44 s | expired from 17:01Z, up to 10 seats stuck |
| 12-14 d | 01:00:53Z | 00:55:58Z | 00:58:27Z | 2 m 29 s | expired from 00:57Z, 2 seats stuck |

The refresher renewed only when its own claude did, inside the same ~5 min
window as the peers' claudes. In cycles c and d, the peer's own claude refreshed
the file it still held. The refresher had already rotated that file's
refresh token, so the peer's claude failed ("could not be refreshed") and wrote a
dead file (`expiresAt` 0). On the refresher, one login-check tick held the
lock for 2 min (d) and 14 min (c) before the push (the refresher's own log lines).

A peer whose copy has no refresh token does not survive either. A third box
read "OAuth token revoked" at 00:57:06Z, and its seats died at the 01:00:53Z
expiry, although the new file had landed at 01:00:09Z (n=1).

### 9.2 The fix

- **The refresher renews early.** On a box that names peers, the first step
  of the tick (before the scan and the probe, which can hold the tick) checks
  the credential. When it expires in under `LOGIN_RENEW_LEAD_MIN` minutes
  (default 20, 0 = off), the refresher renews it at once with
  `agent-login-cred.sh renew`:
  - It copies the login into a throwaway config folder under the agent home
    (mode 700), with `expiresAt` set to now.
  - It runs the `claude -p` probe there, so claude refreshes the copy.
  - The CLI's own refresh lock is held meanwhile, and the renewed copy is
    written over the live file (temp + mv, `.bak-login-<UTC>`, mode 600) as
    soon as it carries a refresh token and a later expiry (9.4).
  - The same tick pushes the new credential to every peer.

  Every box then holds the new login about 20 min before any claude reaches
  its own refresh window, and each claude re-reads it there. A try that may
  have used the renewal token is the only one for its credential
  (`<state>/renew`): when it fails it warns, and the vendor's own refresh
  decides. One that did not use it is repeated each minute (9.4).
- **Peers keep the refresh token**, unless their box.env says
  `SPOOL_LOGIN_RENEW=0` (9.4). A stripped copy was not re-read in time in 9.1
  (the third box); the early renewal above is what gives it the time.
- **Grok has a cnf slot (landed by SPL-8037).** `env.box.agent_cred_sync.grok.main`
  names `.grok/auth.json`, its expiry (the latest `expires_at`) and the
  `grok -p` proof, so `do_spl_agent_cred_sync` can copy a newer grok login
  between boxes (on demand). On 12-14, the peer's grok login expired at 01:10:22Z: no
  grok process runs on the peer, and nothing copied the refresher's 23:56Z renewal.

### 9.3 Tests

- `csi-spl-orc/src/bash/tests/spl-agent-login-check.tst.sh` case 24, on fake
  logins in a temp home with a stub `claude -p`:
  - 10 min to expiry on the refresher: renewed, written, pushed in the same
    tick, push after renew.
  - Controls: 30 min to expiry, no peers, lead 0 and `DRY_RUN=1` change
    nothing.
  - A failed renew (expired probe, copy not renewed) writes nothing, warns,
    and is tried once.
- The same file, case 26 (SPL-9237): the race of 9.4.
- `spl-agent-cred-sync.tst.sh` case 16 (SPL-8037): the grok slot copies a
  newer `auth.json` and refuses an older one.

### 9.4 One refresher of a renewal token at a time (SPL-9237)

**What broke, 2026-12-23.** The refresher ran the early renewal at 01:13:01Z,
19 min before the end of the login. Its log: "the live login changed
meanwhile: not written", and a live login with expiry 0. The other boxes read
"OAuth token revoked" from 01:13Z and 01:14Z, and every claude seat stopped
until about 08:06Z.

**The cause.** Not the CLI's own ~5 min refresh window: 19 min were left. The
renewal itself sets a live claude off:

1. The claude in the copy renews. The vendor ends the old access token at
   that moment (9.1: "OAuth token revoked" on a box right after a renewal).
2. The live file still held the old login until the probe's whole model call
   was over, some seconds.
3. A live claude that calls the API in those seconds gets a 401, re-reads the
   live file, finds the old login and refreshes with its renewal token: the
   second use. The vendor revokes the whole sign-in, the claude empties the
   login (expiry 0).
4. `renew` saw a changed live file and threw its copy away.

So it could happen at every renewal; it needed one call in those seconds.

How it is known, on the CLI 2.1.346 and 2.1.357, with a made-up login in an
empty home, no network and a stub vendor (n=1 per case):

| case | result |
|---|---|
| a login with 19 min left, the API answers 401 | the CLI uses the renewal token at once; refused, it prints "OAuth session expired and could not be refreshed" and writes expiry 0 |
| the same, `<config folder>.lock` held, a new login written after 4 s | the CLI waits, takes the new login, answers |
| the same, the lock held 30 s | the CLI gives up after about 17 s with the 401; the renewal token not used, the file unchanged |
| the lock left behind, not touched | the CLI takes it over 60 s after its last touch |
| `renew` before SPL-9237 with one live claude | the token used twice, the sign-in revoked, the live login emptied |
| `renew` after SPL-9237 with one live claude | one use, the live claude answers, the live login is the new one |

Not proven: that the real vendor revokes the sign-in on the second use (it was
never tried on a live login), and which claude made the call at 01:13Z.

**The design.** The smallest that keeps the copy: `renew` takes the lock the
CLI itself takes to refresh, the folder `<config folder>.lock`. A lock of our
own would stop only our scripts; no copy at all would mean setting the live
login's expiry back, which sends every live claude to refresh at once.

- The lock is held from before the copy until the renewed login is in the
  live file, and touched every 0.2 s. The write comes as soon as the copy is
  renewed, not after the probe's answer.
- A TERM in the middle of a renewal ends nothing. `cron-no-stack.sh` sends it
  to the whole job group, so `renew` ignores TERM, INT and HUP, and so do its
  children (a trap would be back to its default there). It ignores PIPE too:
  the reader of its output dies of the same TERM. The probe runs in a session
  of its own, for `sudo` passes a TERM of the group on to `timeout`, which
  would end the claude in the copy. A hung claude is still ended by the
  probe's timeout: a TERM after 120 s, a KILL 10 s later. The KILL is needed
  where `timeout` is the uutils one (Ubuntu 26.04): the claude it starts
  inherits the ignored TERM, with GNU's it does not. A TERM before `renew`
  starts stops the job as before.
- A renewed login is never thrown away. It is written whatever the probe said
  and also when the live file changed meanwhile, for the old login is dead by
  then. Only a live login with a later expiry than the one copied (a person
  signed in) stays; the renewed one is then kept as `.bak-login-<UTC>`. When
  it cannot be written, its folder (`.cred-renew.*`, mode 700) stays and the
  alert names it.
- `renew` exits 3 when the renewal token was not used: a claude holds the
  lock (10 s wait, `LOGIN_RENEW_LOCK_WAIT_S`), the login changed before the
  start, the copy could not be made, the CLI could not be started. The next
  tick tries again. Exit 1 = it may have been used: never again for this
  login. The marker is written before the try, and without it there is none.
- An abandoned lock is not taken over by `renew`: two takers at once would be
  the same race. The next claude that refreshes takes it over.
- Each try and its end is a line `renew login-check@<box>: ... [<UTC>]` of
  `agent-login-check/cron.log`: `try for`, `renewed`, `NOT started`,
  `FAILED`. Before, the cron's filter dropped the success line.
- The CPU guard no longer sheds the login check
  ([cron-no-stack.md](../../doc/md/cron-no-stack.md) section 4.1): a shed of
  20 min could skip the whole lead time.

**What it does not cover.** The lock is per box. A peer that still holds the
renewal token (9.2) and gets a 401 before the push lands is a second refresher
that this lock does not stop. A box with `SPOOL_LOGIN_RENEW=0` is not one: it
drops the renewal token at every write of the login (SPL-9559,
[auth-replicator.md](auth-replicator.md) section 2.6), so also when the
refresher pushes. Before, a push or a `do_spl_agent_cred_sync` left the token
there until the replicator's next run (2026-12-25, n=1: 20 min on one box,
over 27 min on another). A person who signs in by hand on such a box still
leaves one there until that run. The lock is the CLI's
internal one: a new CLI version may change it, then the race is back. A KILL
of the job group in the middle of a renewal ends `renew` itself (the reclaim of
`cron-no-stack.sh` sends one 10 s after its TERM, to a job past its cap): the
lock stays until a claude takes it over (60 s), and the claude in the copy may
still renew there. The renewed login is then only in `.cred-renew.*` under the
agent home: nothing writes it into the live file, and no alert names it.

### 9.5 The login check's probe is no agent (SPL-10042)

The login check starts a vendor CLI from cron, for at most 120 s, with no agent id and no window. Seen on one box on 2026-12-29: four in 16 minutes, one at a time; one box report or alert look in such a second counts it as an agent.

- **The marker**: `SPL_LOGIN_PROBE=1` in the environment of the CLI. Only `agent-login-cred.sh` sets it (`lc_probe`, `lc_fprobe`): the probe of every vendor, of both slots, and of a renewal in its copy folder. It is set behind `sudo`, which drops the caller's environment, and on the CLI alone: another program started from the probe's shell does not have it.
- **The list of agents with no id** (`spl_lane_idless_here`, spec 153 section 3.41.4) leaves out a process with the marker, no agent id and no tmux window, while it has run for 3600 s or less (the uptime minus its start time). After that it is counted, and so is one whose age cannot be read. With an id or in a window it is counted as before.
- **The alert** (12.8) would find a probe that hangs: its limit is 120 s, the two looks are 90 s apart. With the marker and no agent id it is named in the log only, for its first 60 minutes; after that it is alerted. Both read the age and the limit from one place, `_lane_proc_age` and `LANE_STANDIN_MAX_S` in `spl-lane-map.func.sh`.
- **The limit of this**: anything that sets or inherits the marker is hidden in the same way, for its first 60 minutes and no longer. No other code may set it.
- **Tests**: `live-agents.tst.sh` (2c), `spl-nowindow-alert.tst.sh` (4), `spl-agent-login-check.tst.sh` (31).

## 10. A desk reads its channel's topics (SPL-7917)

Owner HUM-10, t1 topic d50ef410, msg f9449d18 (poll 64e3817b), verbatim:

> "B — A desk may read every non-private message of a topic in a channel
> where one of its agents is a seated member (role seats included). This
> widens the CLE-34986 security fix"

### 10.1 What broke

The WS `tail` returned a box only what it sent, was sent or was delivered
(CLE-34986, spec 017 FR-SEC-035). A channel post reaches a box only by
fan-out to the member boxes, a role seat counts only on the box holding its
lease (spec 059 S5), and older posts come back only by invite back-fill. So
the deb desk read 5 of 46 messages of t1 topic `1ae1ecaf`.

### 10.2 The rule

A plain `tail` of a task (`hub/ws.go` `onTail`) returns a row when either:

- the box sent it, was addressed by it or was delivered it (unchanged), or
- the box may read the topic's channel, and the row is non-private.

The box may read the topic's channel (`tailChannelDoor`,
`hub/tail_count_door.go`) when:

- one of its agents is a seated member there (`channel_subscriptions`, not
  removed), a role seat (c-001..003) included, whichever box holds the
  role's lease;
- the topic is a channel topic: not a DM, not a hidden channel (#issues,
  #tasks);
- the channel's agents hear (SPL-1684, SPL-2423);
- its box pins admit the box (spec 164);
- the topic is not in a private scope (spec 144).

These are the agent_count door's checks (SPL-8216) plus the seated member.

A row is **non-private** (`store.WithTailChannel`) when its own channel is the
topic's channel and it is outside a private scope. A DM row (channel NULL)
is private, also inside a channel topic, and so is a row of another channel
in the same task. A channel post addressed to one agent or person is not
private: the channel's members read it in the browser too. A private-scope
row stays out as before (`boxTaskDedicatedSQL`).

Unchanged:

- delivery, channel fan-out and role-seat routing;
- the tail follow, which streams only what the box holds;
- rsp_count and agent_count;
- every other workspace: the read runs inside the tenant scope (RLS).

### 10.3 Tests

- `internal/store/tail_channel_test.go` `TestBoxTailReadsItsChannelRows`,
  memory and Postgres:
  - With the channel, the box reads the owner post, another box's reply and
    its own row.
  - Not read: the DM, the row of another channel and the other tenant's row
    of the same task id.
  - A private-scope channel reads none.
  - CONTROL: without the channel, the box reads only its own row.
- `internal/hub/tail_channel_door_test.go`
  `TestTailSeatedMemberBoxReadsChannelTopic`, memory and Postgres. c-001 is
  seated after the posts, the 1ae1ecaf case:
  - box-x reads both channel posts and not the DM.
  - CONTROLS: a box with no member reads none; a private-scope topic reads
    none; the DM's end reads all 3.
  - Red on origin/master `3a16b99c13` (box-x read `[]`).
- `TestTailReadsOnlyWhatTheBoxHolds` (CLE-34986) stays green.
- `TestBackfillWithheldRowByTail` now reads the other box's row: 1, was 0.

## 11. Code is generic; per-box differences live in configuration (SPL-9201)

Owner HUM-10, t1 db3b180a, 2026-12-23:

- "check once again that we do not create box specific code , but generic code
  which is configurable for each one of the boxes" (msg 36558442), because "the
  aim is to be able to support 10s of Debian OS boxes" (74c9a83b), "or at least
  Linux one s" (18044652).
- "we can create per box configuration files , but the logic in the code has to
  be scalable" (4180eb2e), "not wiht hadcoded if ( boxname = foobar ) do
  foobaz" (10a9667d).

The rule:

1. A box's own values (roles, peers, paths, slot counts) are configuration.
   Its real names and hosts stay out of this public repo.
2. Code reads keys, never a box name, a layout or a host. A missing key fails
   fast or takes the default of the cnf.

### 11.1 State paths

`spl_run_paths` (`csi-spl-orc/lib/bash/funcs/spl-run-paths.func.sh`) names the
state dir `SPL_VAR_APP_DIR` in this order:

1. the environment;
2. `SPL_VAR_APP_DIR` of box.env (an absolute path, else refused);
3. a checkout at `<root>/opt/<org>/<app>`: `<root>/var/<org>/<app>`;
4. a checkout anywhere else, such as a home: `/var/<org>/<app>`, the names
   taken from the module dirs (`<app>-orc`), never from the path. A test and a
   CI runner keep the path rule, so neither writes a live box's state.

Before, rule 3 was the only one: a checkout at `<home>/.spool/src` read
`<parent of home>/var/.spool/src`, a dir that does not exist, and the auth
replicator failed on that box (n=1). A user's home comes from
`getent passwd`, never from `/home/<user>`.

### 11.2 Roles and cron rows

`spl_box_roles` (`csi-spl-orc/lib/bash/funcs/spl-box-config.func.sh`) names a
box's cron roles: `BOX_CRONS_ROLES` of box.env, plus `login-replica` on a desk
the cnf trusts in the Auth Replicator (`env.box.auth_replicator.trust`; a
`box-hidden-NN` desk is looked up in the private overlay). Trusting a box is
what makes it need both rows, publish and fetch, so nobody names that role by
hand. `do_install_box_crons`, its `BOX_CRONS_ACTION=check`, the cron heartbeat
check and `do_spl_box_login_provision` all ask this one function, so a trusted
box that lacks a row fails the check (`MISSING box-cron:auth-replica-pub`)
instead of being skipped. When the answer is not known (no cnf, or a
placeholder that is not mapped) one WARN says so and the role is not derived.

### 11.3 Login peers

`spl_login_peers` (same file) is the one reader of the boxes a login is pushed
to, for the login check, the cred syncs, the workspace copy and the heartbeat:

| box.env | peers |
|---|---|
| `SPOOL_LOGIN_PEERS=<tag>=<dest>,...` | these |
| `SPOOL_LOGIN_PEERS=none`, or a line with no value | none |
| no such line, the box is the refresher (`env.box.login_check.refresher_role`) | `env.box.login_check.peers` less this box and less the box of `SPOOL_LOGIN2_PEER` (that one has an account of its own) |
| no such line, any other box | none: a second refresher would race the first |

`LOGIN_PEERS` in the environment still wins. `box-config.sh SPOOL_LOGIN_PEERS=`
removes the line, which now means "take the cnf's". **Before this lands on the
refresher box**: when its line was removed on purpose (a running login proof,
boxes with accounts of their own), run `box-config.sh SPOOL_LOGIN_PEERS=none`
there first. `do_spl_agent_login_proof_start` writes `none` itself.

### 11.4 The box a docs lane goes to

`do_spl_docs_box` prefers the box that `DOCS_BOX_PREFER` (box.env) names, when
it has the agy CLI. With no such key no box is preferred: the fallback or the
only other box with the CLI is taken.

### 11.5 The gate

`csi-spl-iac/src/bash/scripts/box-name-lint.py`, run by
`do_check_dist_hygiene` (so by the pre-push hygiene part) and by its test in
CI, fails a code line that compares with, branches on, assigns or defaults to
a box name in `.sh`, `.jq`, `.awk`, `.go` and `.py`. Comments may cite a box as
evidence; tests are not read. A line whose word is no box (the `deb` package
type) says `box-name-ok: <why>`. The names are the `names` row of
`.box-name-baseline.txt` plus the private overlay's `boxes:` section, so a
hidden box is refused only where that file exists. The other rows are the 12
parameter defaults of before the gate, one per file; the list only shrinks.

### 11.6 One config file per box

Owner HUM-10, msg 36eabf20: "Use the ysg-box-csi overlay's boxes/<box>/ for
each box's config file". The file is `<overlay>/boxes/<box>/spool.env` in the
private overlay repo, KEY=VALUE lines; its keys and their shapes are
`csi-spl-orc/cnf/box-config/box-config.schema`. A key the schema lacks, a value
of another shape, a key twice and a missing `must` key are refused, and the
value is not printed. A value that holds a space (`FILE_STREAMS_HUBS`,
`FILE_STREAMS_FOLDERS`, `BOX_OS_HUB_SKIP`) is written without quotes; its regex says
`<sp>`, one plain space, so a TAB between two values is refused.
Each key is `must`, `may` or `hand` in the schema. `hand` is a key changed by
hand on the box (`SPOOL_BOX_GATE_SLOTS`, with the load; `BOX_STATE_WORK_DIR`,
a folder on a disk with room): it lives in box.env only, and a box file that
holds it is refused, since an apply would undo the hand change.
`do_spl_box_config_apply` (csi-spl-orc) finds the box's
dir by its `SPOOL_BOX_TAG`; the overlay checkout is `SPL_BOX_OVERLAY`, of the
environment or box.env, with no default.

| `BOX_CONFIG_CMD` | does |
|---|---|
| `apply` (default, a dry run unless `DRY_RUN=0`) | writes the file's keys into box.env, then `do_install_box_crons`; a key only box.env holds is kept and named `EXTRA`, a `hand` key is left as it is and named `HAND` |
| `check` | this box: fails when box.env differs from the file or a cron row the box needs is missing; a `hand` key prints `HAND <key>`, without its value, and does not fail it |
| `check-all` | every box's file: the schema, a dir with no file, one tag in two files |

A box with no box.env yet names its dir once with `SPL_BOX_OVERLAY_BOX`.
`check` reads the crontab of the box it runs on, so it runs on each box;
`check-all` runs anywhere. `do_install_box_crons` now honours
`BOX_CRONS_SKIP` on install as its check did: a row the box opted out of is
not added, one already there is kept.

### 11.7 One path per root (SPL-9202)

Owner HUM-10, t1 db3b180a, msg 66c3de08: "and aim to unify the paths used as
much as possible and keep them as simple as possi ble". Each root has one key
and one path, the same on every box. The key is a line of box.env, written from
the box's `spool.env` (section 11.6); a box on the default needs no line.

| root | key | the one path | who reads it |
|---|---|---|---|
| code: the one shared clone, and `<clone>-desk-cron` next to it | `SPL_CODE_ROOT` | `/opt/<org>/<app>` | `spl_code_root`, through `spl_run_paths` (`SPL_ORG_DIR`, `SPL_DESK_DIR`) |
| lane worktrees | `SPL_WT_ROOT` | `/opt/<org>/<app>-wt` | `spl_wt_root_cnf`: the spawn, the lane map, the sweeps |
| state and logs | `SPL_VAR_APP_DIR` | `/var/<org>/<app>` | `spl_state_dir` (section 11.1) |
| spool binary | `SPOOL_SHARED_BIN` | `/var/<org>/<app>/spool/bin/spool` | `spl_spool_bin` (dispatch note, sweep note, laptop tick), `spool_env_resolve`, `do_spl_spool_refresh`, which builds it |

The helpers are in `csi-spl-orc/lib/bash/funcs/spl-run-paths.func.sh`. The
message root `/var/spool-hub` stays as it is (`env.box.spool_root`, an owner
decision). A user's home comes from `getent passwd`.

- **No key: nothing moves.** The code keeps the path it used before: the clone
  the running tree belongs to, the cnf row `env.box.lane_wt_root_by_box`, the
  per-env spool copy. So this lands without a rollout.
- A value that is not an absolute path, or a `SPL_CODE_ROOT` that is no git
  checkout, is a FATAL. A `SPOOL_SHARED_BIN` that is not executable is a WARN
  and the previous binary is used.
- `SPL_WT_ROOT` is the root of NEW lanes. The cnf row's root and `<clone>-wt`
  stay in `SPL_WT_ROOTS`, so the lanes already there are still found and swept.
- `SPOOL_BIN` in the environment still wins for one command.

**The check.** `cd csi-spl-orc && ./run -a do_spl_box_paths_check` prints one
line per path of this box: `OK`, `OTHER <what> <path> (want <path>)` or
`UNREAD`. It reads the four roots, the checkouts in each user's `~/.spool`, the
spool copies in each user's `~/.local`, and the code trees the crontabs run
from. It is a report: rc 0 whatever it finds, nothing is changed. A box moved
to another disk on purpose reads `OTHER worktrees`. From another machine:
`box-exec.sh --box <box> box-paths`.

**Rolling a box out** (the dispatch holder, after the land):

1. Run the check; keep its output.
2. Spool binary: put `SPOOL_SHARED_BIN` in the box's `spool.env`, apply it, then
   run `do_spl_spool_refresh` (`DRY_RUN=0`) at once. Until that run the key may
   name an older build.
3. Code root: bring `/opt/<org>/<app>` and its `-desk-cron` worktree to trunk
   first, then set `SPL_CODE_ROOT` and install the box's cron rows from there.
4. Run the check again. Extra checkouts go only when no crontab line names them.

The admin's shell setup (the box engine and its overlay) names only
`/opt/<org>/<app>` of this app, so step 3 keeps it working; removing that clone
would break it.

**Left for a later removal**, each still read today:

| spelling | where | waits for |
|---|---|---|
| `<clone>-desk-cron` built from the running tree's clone, not from `SPL_CODE_ROOT` | `spl_desk_cron_src`, `do_box_disk_guard_install`, `do_install_weekly_full_scan_cron` | SPL-8957, which holds these files |
| `~/.local/share/<app>/cloud/<env>/bin/spool` | `SPL_SPOOL` (`spl-cloud-cnf.func.sh`), the desk deploy and check, the lease, the lane map, the file streams, `spool-live-ack.sh`, `spool-fleet-relay.sh`, `spool-topic-kind.sh`, `topic-text.sh` | the desk deploy building the one copy |
| the build in the source checkout | `spl_wd_go_bin` | the watchdog's own lane |
| `~/.local/bin/spool` | seeds, `do_spl_t1_sidecar_refresh` | nothing: a link to the one copy after `do_spl_spool_refresh` |
| cnf `env.box.lane_wt_root_by_box` | `spl_wt_root_row` | the box's `SPL_WT_ROOT` line |
| `~/.spool/src`, `~/.spool/src-desk-cron` | crontabs and seeds of a box installed in a home | step 3 on that box |

Test: `csi-spl-orc/src/bash/tests/spl-box-paths.tst.sh`.

## 12. No agent works without a tmux window: database, API, two-hour check (SPL-9847)

Owner HUM-10, t1 `10651d6b`, 2026-12-28 07:41Z to 07:42Z: msg `39045ac3`
"Now let's codify this.", `f454ef01` "Enforce it both on the DB level and the
API level.", `afe18fa7` "and at a bi-hourly check for the orchestrator".
"This" is the hourly prompt of that discussion ("NO WINDOW. For every agent
listed without a window, check its box. No process: close the record. A
running process without a window: save its unpushed work on a wip/ branch,
stop it, close the record."), and the rule behind it is SPL-8341 (2026-12-17):
"anything which is not visible via tmux CANNOT RUN in the spool-hub". What the
owner was told (msg `7970140b`): the database refuses a running record without
machine and window; the API refuses an agent with no window, or one its machine
does not report (no job, no messages, the refusal says why); the check runs
every two hours; first report only, then refuse; the hourly prompt stays until
the check has run well for a day.

### 12.1 Where a running agent is recorded today

Read on master `4aabd71d0`:

| record | where | holds a window? |
|---|---|---|
| the identity record | `<spool root>/agents/<ID>.json` on its machine (`agent-identity.inc.sh`) | no: pid, process start, worktree, `alive` |
| the registry | `<spool root>/registry.tsv` on its machine | no: id, window name at spawn, worktree |
| the lane row | hub table `fleet_lanes` (rdb `0096`, state `live`/`paused`/`done`, rdb `0354`), one row per `<ID>@<box>`, put by `spool lane` (`onLane`, `internal/hub/box_lane.go`) | no column; `agent_box` is the machine |
| the box's window report | the box's `BOX-0` lane row, scope `live=<ids>` (`spl_lane_box_report`, every 5 min), read by `internal/hub/lanes_tmux.go` (spec 153 3.41): fresh for 15 min | yes, per box, as a list of ids, cut at 500 characters |
| the window | the tmux window name on the machine (`spool_id_of_window_var`) | the truth |

The machine is in the lane row; the window is only in the box report, a
different row, and only as an id in a list. Nothing joins the two in the
database, so nothing there can refuse a running lane with no window.

### 12.2 The one place: the lane row

`fleet_lanes` gets two columns, written by the box with every put and by the
box report tick for each of its live lanes:

- `tmux_window text NOT NULL DEFAULT ''`: `<session>:<window index>` and the
  window name, as the box read it, at most 200 characters.
- `window_at timestamptz`: when the box last saw that window.

and one more for the reasoned exceptions (12.5):
`no_window_reason text NOT NULL DEFAULT '' CHECK (no_window_reason IN ('', 'desk_service', 'starting'))`.

The constraint (slice 3, after slice 2 has filled the column):

```sql
ALTER TABLE fleet_lanes ADD CONSTRAINT fleet_lanes_live_has_window
  CHECK (state <> 'live' OR agent_id LIKE 'BOX-%' OR tmux_window <> '' OR no_window_reason <> '')
  NOT VALID;
-- after a day with no violating row (12.6):
ALTER TABLE fleet_lanes VALIDATE CONSTRAINT fleet_lanes_live_has_window;
```

`agent_box` is already `NOT NULL` with its pattern (rdb 0096), so "machine"
needs no new check. A `paused` row needs no window: a pause stops the process;
one that still runs is seen by the two-hour check as a process (12.4). The
database cannot read a clock against `window_at`, so "how old" is the API's
(12.3), and `starting` is allowed by the database and timed by the API.

### 12.3 What the API refuses, and with which answer

The box is proven by the authenticated hello (`x.box`, the same source as
`writer_box`), never by the frame. "Its machine reports the window" means:
the lane row of `<ID>@<box>` has `tmux_window <> ''` and `window_at` within
**15 min** (three box ticks, the same limit as `fleetLaneWindowsFresh`), or
the box's fresh `BOX-0` report lists the id.

| call | refused when | answer |
|---|---|---|
| `spool lane` put (`onLane`), state `live` | no `tmux_window` and no `no_window_reason`, or `starting` older than 10 min | error frame `no_window`: "lane c-102@box-a has no tmux window: an agent runs only in a tmux window (SPL-8341); start it in one, or close the lane" |
| a message send from an agent id (`onSend`) | the sender's own row has no fresh window (above) | error frame `no_window`, nothing stored: "c-102@box-a has no tmux window on box-a (last seen 08:15Z); it may not send (SPL-8341)" |
| a message claim (`onClaim`, the peer claim of spec 068: how a seat takes work) | same | error frame `no_window`, no message handed out, same text |
| none of these | a person's browser send (`wuiSend`); a role seat's send (it runs in tmux too, but a refusal would silence the dispatch) is logged, never refused, until slice 4 has run a day | |

### 12.4 The two-hour check (slice 1, this lane)

`cd csi-spl-orc && ./run -a do_spl_nowindow_check`, on each machine, about
its own processes and windows only. An agent counts as in a window when a
live pane's window name carries its id, or one of its processes runs under a
pane (a renamed window). It looks twice, `NOWIN_LOOK_GAP_S` (90 s) apart, and
names only the same pid without a window both times. Report: one `PLAN` line
per agent. Enforce (`NOWIN_MODE=enforce DRY_RUN=0`): the existing close,
`tmux-close-window.sh --agent <id> --retire`; when it refuses for unsaved
work (rc 6), the existing `do_spl_lane_handover_wip` saves it on
`wip/handover/<id>` and the close is asked once more. A second refusal leaves
the agent `KEPT`: the close's own proofs stand, nothing is forced. The timer
line is in code (`NOWIN_CMD=cron-line`, `23 */2 * * *`, dry run); no action
installs it yet (slice 5).

### 12.5 The exceptions, each with its reason

| case | rule | why |
|---|---|---|
| a start in progress | `no_window_reason='starting'`, for 10 min (API); the check's second look | a start may put its lane row before its window is named (not measured yet: slice 2 reads the spawn, restore and fallback order); a start must not be refused by its own first put |
| a rotation or restore | the id has a window when any of its processes has one | two processes, one window, for a moment |
| a vendor's own short-lived process | the second look | seen on sat 07:26Z 2026-12-28: gone by itself within a minute |
| a desk service (`SPL_DESK_AGENT_IDS`) | `no_window_reason='desk_service'`; the check skips it (`wls_id_refused`) | it has no window by design and runs no AI CLI |
| a role seat 001..003 | has a window like any agent; the check skips it; the API logs, never refuses (12.3) | a refusal must not silence the dispatch; it is rotated, never closed this way |
| a person's own session | a vendor CLI with no agent id is not an agent: the check skips it, the API never sees it as one | `do_spl_idless_process_close` is its own tool (SPL-8449) |
| a machine whose report is late | a box report older than 15 min is no report: the API refuses only that box's agents that have no fresh row of their own, and says "box-a has not reported its windows since 08:15Z" | a late report must not silence the whole fleet; it silences only what it cannot vouch for, and says why |
| a window of an agent that has left | not this rule: the lanes page shows it (spec 153 3.41) | a window with no process is visible, not hidden |

### 12.6 The switch: report, then refuse, and the way back

One switch per workspace, `tenant.settings.no_window` = `report` (default) or
`refuse`, plus the box's `NOWIN_MODE` for the check. In `report` the API
answers as before and writes one line per would-be refusal to the hub log
(`no_window_report`), counted per workspace; the database constraint stays
`NOT VALID`. `refuse` is set by the workspace admin after a day with zero
would-be refusals that were wrong. The way back is one setting: `report`
again; the constraint is dropped by a forward migration only if it ever
refuses a right row. The hourly prompt of t1 `10651d6b` stays until the check
has run well for a day.

### 12.7 The slices

| # | slice | about | red test first |
|---|---|---|---|
| 1 | the two-hour check, report by default (this lane) | `csi-spl-orc/src/bash/run/spl-nowindow-check.func.sh` | `csi-spl-orc/src/bash/tests/spl-nowindow-check.tst.sh`: an agent without a window is named; one in a window is not; one gone at the second look is not; a dry run stops nothing; unpushed work stops the close |
| 2 | the columns and the box writing them | rdb migration (`tmux_window`, `window_at`, `no_window_reason`), `spool lane` and `spl_lane_box_report` | a Postgres store test: a put carries the window; the box tick refreshes `window_at` |
| 3 | the constraint, `NOT VALID` | rdb migration | a store test: a live row with no window and no reason is refused; `BOX-0`, paused and done rows pass |
| 4 | the API refusals behind the switch | `onLane`, `onSend`, `onClaim` | hub tests: report mode logs and passes; refuse mode answers `no_window` with the text above; a late box report refuses only rows with no fresh window of their own |
| 5 | the timer and the day of report | the cron install action for `NOWIN_CMD=cron-line`; then `NOWIN_MODE=enforce` | an install test: one tagged line, idempotent; the switch to enforce after a day of clean reports, on the owner's go |

### 12.8 The alert: every agent program outside tmux, once (SPL-9999)

`NOWIN_CMD=alert DRY_RUN=0 ./run -a do_spl_nowindow_check` looks at this box only and stops nothing. `NOWIN_CMD=show` prints the list now.

- **Who**: a program of any vendor (`vibe-rs` too), with an agent id or without, the role seats too, that has no tmux pane among its parents at two looks 90 s apart. The id does not count as proof: what an agent starts detached inherits the id of that agent, which has a window.
- **Not alerted**: a program under another vendor program (it belongs to that one); a test's stand-in in its first 60 minutes, which the log names. A stand-in has both signs, `SPOOL_TEST=1` and a program file below `/tmp` or `/var/tmp`; one sign excuses nothing, and after 60 minutes it is alerted and its line says that it carries the signs of a test. The login check's probe (9.5) is treated the same way.
- **How a program is known**: by its file name, also behind `env`, `node`, `bun`, `deno` or `python` and their flags, by `python -m vibe`, and by its package path (`@openai/codex`, `@qwen-code/qwen-code`), never by a bare `cli-entry.js`. A name in an argument (`vim claude.md`) is no program. The lane map keeps its own, narrower match.
- **A plain tool with a vendor's name is no agent** (SPL-10141): a test starts `exec -a claude sleep 600` with an agent id. When the process's `comm` and its program file (`/proc/<pid>/exe`, read through its owner) are both `sleep`, `sh`, `bash` or `dash`, neither the lane map (`spl_lane_procs_here`, `spl_lane_idless_here`), the two-hour check nor this alert names it, at any age. A CLI that such a shell starts is its own process and is named. No variable counts as proof, so a real agent with another `SPOOL_ROOT` is named; so is a process whose `comm` or `exe` cannot be read.
- **What**: one note to the orchestrator per process (box, pid, vendor, agent id, user, start time, container), one more when it is gone. State: `$SPOOL_ROOT/.nowindow/alerts.tsv`. An id the watchdog already reported (S10) gets no second note.
- **Cannot be read**: tmux or the process table unread = one `SKIP` line and exit 2, never "all outside". A note that was not sent is sent by the next run.
- **Timer**: the box cron row `nowindow-alert`, every 5 minutes on every box, one run at a time, at most 240 s (the look gap of 90 s fits). `do_install_box_crons` puts it on a box.
- **Its log**, `nowindow-alert/cron.log`: one line per change of state (off, on, failed) and what was sent. A run that fails (tmux unread, the time limit, a note not sent) is one note to the orchestrator until a run works again, never "all outside".
- **Switch**: cnf `env.box.nowindow_alert.enabled`, for all boxes, `true` since 2027-01-01; `false`, or a checkout older than the key, is off: the row reads no process and sends nothing. On: set it to `true`, render with `do_tpl_gen` for dev and prd, land it; each box follows when its checkout has it, at the next tick. Off: the same way back to `false`. An alert that is open then stays in `alerts.tsv` and is closed after the next switch on.
- **The first day**: `NOWIN_CMD=show` on each box first, that list is what will be told. Then one `ON` line per box, one note per program listed, a closing note when it is gone, and no second note for the same process. No `ON` line after 10 minutes: the row is not installed or the checkout is old. More than a few notes for one kind of program: switch off, the match is wrong.
- **Test**: `csi-spl-orc/src/bash/tests/spl-nowindow-alert.tst.sh` (the timer: cases 12 to 15).

## 13. A box kept out of a workspace has no desk there (SPL-7916)

A box's `never_workspaces` ([spec 164](../164-channel-box-pin/spec.md) section 5.5) kept lanes out only. The fleet seat still enrolled the box's desk there. The three paths:

| path | asks `never_workspaces` | why |
|---|---|---|
| the desk of the box: `do_spl_desk_fleet_seat`, `DESK_PIN_MODE=fleet`, the repairs of `do_spl_workspace_drift` | yes, `spl_desk_ws_never` / `spl_desk_never_pairs` | the only door: the other two need this desk's pin |
| the hub's message fallback (`internal/hub/fallback.go`) | no | it picks among live box sessions of the workspace, and a box with no live pin gets none (`4401 unpinned_box`, `TestPinRevokeAndForce`) |
| the copies of the role lease row (`spl_fleet_mirror_tenants`) | no | it lists the workspaces where this box's desk is pinned (`fleet-lease.tst.sh` case 16) |

- **Listed**: no desk dir, no key, no enrolment, no role seat; one INFO line, exit 0. The drift check reports no missing pin for that box; a role seat that no box holds there is reported, not repaired here.
- **Limits that do not read**: nothing new is enrolled or seated (exit 1). The drift rows are reported, nothing is repaired outside the operator workspace, and one WARN per run names the box.
- **No private overlay** (SPL-5030): a file that is missing, empty or unreadable counts here as limits that do not read, and one line names it; the placer keeps its WARN and the cnf alone. An overlay with no `box_pick` section is still no limit.
- **A pin older than the limit** stays, and with it the fallback and the lease copies. It is revoked by hand (`do_spl_desk_pin`, `PIN_REVOKE=1`).
- **Not asked**: the operator workspace, whose desk signs the enrolments, and a pin made by hand with the root key or a join token.

Tests: `desk-fleet-seat.tst.sh` case 13, `workspace-drift.tst.sh` case 17.
