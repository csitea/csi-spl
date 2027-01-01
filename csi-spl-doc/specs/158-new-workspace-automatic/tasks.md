# Spec 158 tasks: a new workspace works automatically

Issue SPL-3504, epic SPL-2398. Each row is one commit, tests red first. Each
row goes review branch -> non-claude R7 -> GO -> land -> dev AND prd
deployed. Store rows run `PRE_PUSH_TIER=full`.

## 1. Small rows first

| row | what | files | test |
|---|---|---|---|
| T1 | C: `ReadRootKey` says a missing file does not exist, never echoes the value | `csi-spl-api/src/go/spool-hub-api/internal/action/pin.go` | `internal/action/rootkey_test.go` `TestReadRootKeyMissingFile` (red on the old code) |
| T2 | B: `do_spl_workspace_seat_alarm`, one blocker to the orchestrator for workspaces with member posts and 0 agent seats; re-alert hourly; lease holder only | `csi-spl-orc/src/bash/run/spl-workspace-seat-alarm.func.sh` | `csi-spl-orc/src/bash/tests/workspace-seat-alarm.tst.sh` (planted rows; red control: 1 seat sends nothing) |
| T3 | B: the sweep's cron script runs the alarm every minute | `csi-spl-orc/src/bash/scripts/unanswered-sweep-cron.sh` | T2's test drives the cron script with stubs |
| T3b | Interim A-store (spec 4.1): `do_spl_desk_store_seat` in the desk-reconcile cron seats every workspace with a kept create JSON and no desk dir; dry run by default; built only on its own GO; first prd `DRY_RUN=0` is c-001's with the owner's go | `csi-spl-orc/src/bash/run/spl-desk-store-seat.func.sh` | orc test: a store file with no desk dir -> `do_spl_desk_up` called with it; control: a desk dir present -> nothing; a test workspace skipped |

## 2. Hub rows (A-fleet, spec section 4.2)

| row | what | test |
|---|---|---|
| T4 | rdb: `tenants.fleet_seating` (default false) + `fleet_desk_boxes`, RLS / operator-only | migration lint; `rls_test.go` covers the new table |
| T5 | every create sets `fleet_seating` true in the insert (`store.CreateTenant`; request field / `hub-tenant --fleet-seating`, default true); PATCH flips it; audited. Fix SPL-4295: the first build set it only on the operator route, so `do_spl_tenant_create` (a prd workspace, 2026-10-29) left it false | `operator_workspaces_test.go`, `store/create_tenant_fleet_test.go` |
| T6 | `PUT/DELETE /v1/operator/fleet-desks/{box}` + `do_spl_fleet_desk_box` | hub test: a box with no live operator pin is refused |
| T7 | `GET /v1/fleet/workspaces` and `POST /v1/fleet/enrol` (two signatures, `box_mode = 'fleet'`, audit row) | hub tests: unlisted box 403, bad `sig_new` 401, replayed `ts` 409, `fleet_seating` false 403; enrol succeeds with `box_join_enabled` false and no `agents.join` holder (spec 4.5); Postgres twin |

## 3. Box rows (A-fleet, spec section 4.3)

| row | what | test |
|---|---|---|
| T8 | `spool fleet-workspaces`, `spool fleet-enrol` | `cmd/spool` tests against a fake hub |
| T9 | `do_spl_desk_up` `DESK_PIN_MODE=fleet` + `do_spl_desk_fleet_seat` in the desk-reconcile cron | orc test: a listed new workspace gets a desk dir and a pin with no `ROOT_KEY_JSON` |
| T10 | R2 proof: the dispatch tick subscribes the role seats in the new workspace's channels | orc test on `spl-dispatch-subscribe` with the new tenant |
| T10b | R3 seats part (M13): the dispatcher brief names `do_spl_dispatch_tenants` instead of a list rendered once; the fleet seat seats every role seat | orc test: a desk dir added after setup is printed by `do_spl_dispatch_tenants`, a workspace listed by the hub with no local desk dir is printed too, and the rendered brief carries no workspace list; control: the old template rendered the list frozen |
| T11 | e2e on dev: create -> seated (R1) -> channels (R2) -> member post answered within 180 s (R4) | dev run, numbers in the commit body |

## 4. Rollout rows

| row | what | who |
|---|---|---|
| T12 | R5 backfill (spec 7.2): `do_spl_fleet_seating_switch` (dry run default), one workspace or `ALL=1` for every non-test, non-suspended, non-archived one; orc test: three planted workspaces switched, a test one skipped; control: a second run changes nothing | lane builds it; c-001 runs it on prd with the owner's go |
| T13 | the first case workspace: switch on, desk cron seats it | c-001, owner's go |
| T14 | DevOps guide: a fleet seating section | lane, with T9 |

## 5. Drift rows (R6, spec section 7)

| row | what | test |
|---|---|---|
| T15 | `spl_workspace_baseline` (7.1 items 1-4) + `do_spl_workspace_drift` in the desk-reconcile cron: repairs this box's own items, one blocker per run for the rest, hourly repeats, lease holder only, `DRY_RUN=1` default | orc test with planted drift: a role seat missing from one channel -> repaired; another box's seat missing and `fleet_seating` off -> one blocker; red control: the same rows on the baseline send nothing |
| T16 | 7.1 item 5: measure what the host report's spool version holds and which release it must equal; then add the version item to the baseline | n and tree in the commit body; orc test: a desk box one release behind -> reported; control: on the newest -> nothing |

## 6. Usable with no agent step (spec section 10), in order

One lane per row. Every row gets its issue under SPL-2398 when this amendment
lands, status `todo` (spec 10.3). `go` names the owner's go that the row's run
needs; `-` needs none beyond the review and landing rules.

| order | row | what | files | test | go | status |
|---|---|---|---|---|---|---|
| 1 | H1 | M20: wf 40 masks every hidden and open slug before its first log line; fix `private-overlay.md` section 5 | `spl-tenant-host-reconcile.func.sh`, the overlay doc's Qto source | orc test: a planted hidden slug is absent from the output; control: without the mask it is there | - | todo |
| 2 | H2 | M19: print the dev plan's error, measure, then the fix (expected: the prd job writes the dev key) | `40_tenant-host-reconcile.yml`, `tenant-host-workflow-40.tst.sh` | contract test; then one real wf 40 prd run past the gate, n and sha in the body | - | todo |
| 3 | H3 | 10.5: a `wait` list; one stuck row holds no other; `HOST_WAIT_LIMIT` | `spl-tenant-host-reconcile.func.sh`, `tenant-host.tst.sh` | orc test: a hidden row with no placeholder plus a visible add -> the add goes, the run is green; control: past the limit -> `failed` | - | landed b918bbdf8 (SPL-5016) |
| 4 | H4 | 10.4 + 10.11: `do_spl_tenant_host_reserve` (cron every minute) + `do_spl_private_overlay_install_cron` on the master box + a lock in `spl_private_add`; past the hold it dispatches wf 40 | `spl-tenant-host-reserve.func.sh`, `spl-private-overlay-install-cron.func.sh`, `spl-private-cnf.func.sh` | `tenant-host-reserve.tst.sh` (stub `gh`: order line, sync, secret, read back, detail; refused on another box; no token -> fail fast; controls: a visible, `e2e*`, unpaid, suspended or placed row -> nothing; dispatch once past the hold), `spl-private-overlay-install-cron.tst.sh`, `spl-private-cnf.tst.sh` 5b-5c (the lock) | OD2, the token; the cron install | landed (SPL-6411) e78666720 + review fix ac53314e4; open: the cron install and the owner's token (OD2) |
| 5 | H5 | M27 + 10.11: the overlay pull cron on every other box (every 2 min, `do_spl_private_overlay_install_cron`); wf 40 takes a reservation only at `HOST_RESERVE_HOLD` minutes old (default 5) | `spl-private-overlay-pull.func.sh`, `spl-private-overlay-install-cron.func.sh`, `spl-tenant-host-reconcile.func.sh` | `tenant-host.tst.sh` 5f: 3 min waits, 6 min adds; with `HOST_RESERVE_HOLD=10` a 5-minute-old reservation waits, an 11-minute-old one is an add; control: a line with no stamp adds at once | the cron install | landed (SPL-6411) e78666720; open: the cron install on every other box |
| 6 | P1 | 10.6 items 1-2: `ensureWUIPin` in the operator create, `box_wui_pin` in the 201 body, audit row; amend spec 014 2.2; read spec 136's case first | `hub/operator_workspaces.go`, a new `hub/wui_pin.go`, `openapi.json` | hub + Postgres tests: generated key and operator's key both pinned; control: a revoked row and a foreign key stay | - | landed (SPL-5019): `wui_pin.go`, `wui_pin_test.go`; the audit row is action `update` (the rdb 0319 CHECK), detail `box_wui_pin`; spec 136: no change (spec 10.6) |
| 7 | P2 | 10.6 items 3-4: the sweep behind `hub.box_wui_pin_sweep`; `system` exempt in the check | `hub/wui_pin.go`, store, cnf, `spl-check-box-wui-pins.func.sh` | hub test: the same controls; dev: the switch on -> `do_spl_check_box_wui_pins` reads 0 gaps | dev: -. **prd: owner's go**, then the check reads 0 gaps | landed (SPL-5020): `SweepWUIPins` + `store/wui_pin_sweep.go`, `wui_pin_sweep_test.go` (memory and Postgres), `check-box-wui-pins.tst.sh` case 4, `hub-box-wui-pin-sweep-030.tst.sh`; shipped off in dev and prd; open: dev on, then prd on with the owner's go |
| 8 | P3 | M24: `paidTx` sets `fleet_seating`, per OD1 | `store/payments_postgres.go` | Postgres test: a paid create -> true | OD1 | landed (SPL-5021): `TestPaidCreateFleetSeating`, memory and Postgres; the private-workspace order submit (spec 181 B2) shares the insert and still writes false |
| 9 | S1 | T8 | as T8 | as T8 | - | todo |
| 10 | S2 | T9, with spec 10.7's three additions | as T9 | as T9, plus: a moved desk is skipped; a claimed box seats nothing; a new dir seats the role seats | - | landed (SPL-5023) 90e12f495 + review fix 711bbaf13 + 63c8d581a: `spl-desk-fleet-seat.func.sh`, `DESK_PIN_MODE=fleet` in `spl-desk-up.func.sh`, `desk-fleet-seat.tst.sh`; the desk-reconcile cron step ships off (`DESK_FLEET_SEAT=1` turns it on, c-001 ruling 517093bf); open: switching it on is the owner's go (S3) |
| 11 | S3 | List the desk boxes on dev; run S2 there | `do_spl_fleet_desk_box`; the switch `DESK_FLEET_SEAT` of `do_spl_desk_install_service` (`spl-desk-install-service.func.sh`, `desk-install-service-envs.tst.sh` case 9) | the roster holds the role seats within 5 minutes | **owner's go** | done on dev (SPL-5024): one dev desk box is listed (`do_spl_fleet_desk_box`, live pin) and its desk-reconcile cron runs with `DESK_FLEET_SEAT=1`; the roster held the three role seats 2 min 46 s after the switch (2026-11-30, n=1) and again on 2026-12-02 (box-presence and the local roster agree, n=1; three ticks in a row `do_spl_desk_fleet_seat` exit 0, n=3), one fleet-seating workspace on dev; the second dev desk box has no live dev pin and is skipped on the owner's answer N (poll 80fc838f, msg e37919de: prove S3 on one box only); prd is S6. The switch landed (SPL-5024) 2ffe69fa1; the switch is `ENV=dev DESK_FLEET_SEAT=1 DRY_RUN=0 ./run -a do_spl_desk_install_service`, which bakes it into the desk-reconcile cron line and its @reboot twin (SPL-5024; unset leaves the line as before) |
| 11b | S3b | The seat on a box whose desk connections a service holds and that runs no desk reconcile (spec 10.7, "Two ways") | `desk-fleet-seat-cron.sh`, the row `desk-fleet-seat` (role `fleet-seat`) of `box-crons.manifest`, `DESK_SIDECAR=service` in `spl-desk-up.func.sh` | `desk-fleet-seat.tst.sh` cases 14 to 17: the real service script holds the one connection, no relay; control: unset starts our sidecar | owner's yes (msg 5d2e0dfe); the role is set per box | built (SPL-5030), on no box yet; open: the role on the box, then a new workspace seated there |
| 12 | S4 | T10 | as T10 | as T10 | - | landed (SPL-5025) 7fcd7fb12: `dispatch-subscribe.tst.sh` case 11, test only (spec 4.3 item 3: no new code); a newly pinned desk dir is ticked with no `DISPATCH_TENANTS` and its role seats go into every channel, a later channel on the next tick; red control `DISPATCH_SKIP_TENANTS=ws-new` -> 3 failures |
| 13 | S5 | T10b | as T10b | as T10b | - | landed (SPL-5026) 2ccc2380a: `do_spl_dispatch_tenants` (`spl-dispatch-tenants.func.sh`, hub fleet list union this box's pinned desks), the brief's `{TENANTS}` is that command, the rotation seed keeps it; `dispatch-tenants.tst.sh`; the fleet seat already seated every live role seat (S2); open: the Qto edits (6bca1500, 026e6c59) and the per-box `DISPATCH_STEPS=3` re-render |
| 14 | V1 | 10.8: the readiness route | a new `hub/operator_readiness.go`, `openapi.json` | hub + Postgres tests: each state of each step; control: a workspace admin gets 403 | - | landed (SPL-5027): `GET /v1/operator/workspaces/{id}/readiness`, steps invite, host, docs, pin, seats, first_answer; `unknown` names its row (host reason H3, seats S2) |
| 15 | V2 | 10.8: the operator page row; every locale; agy's final word | `OperatorPane.vue`, `operator-console.mjs`, locale files | `pnpm run typecheck`, unit, an e2e with the mock's states, a Chrome screenshot | - | landed 9b246c4f8..e2a4d9aa7 (SPL-5028): the operator page shows the six steps and the reason a stuck step names; typecheck, unit and the browser test passed |
| 16 | E1 | 10.8: the e2e on dev, U1..U6; sets U3's target from its measured time | a new orc action + its test | one dev run with each step's time in the body; control: the reserve cron off -> stops at U3, V2 names it | - | open (SPL-5029): the action `do_spl_workspace_ready_e2e` and `workspace-ready-e2e.tst.sh` are built; the last dev run (2026-12-03, n=1) passed U1 to U5, U3's host ready at 21.4 min (24.8 and 28.5 min on 2026-11-30), and failed U6, no answer in 180 s. Why: the one listed desk box seated its role seats (first seen at +50 s), but another box, not listed and with no live dev pin, held the dispatch lease, and a standby seat does not post: the post reached the inbox of all three seated role seats, and one noted it as "not taken here (standby)"; whether their prompts were rung within the 180 s is not proven. Open: one dev run while the listed box holds the lease (dispatch holder, 2026-12-30). A pass proves only the case where the lease holder's box is the listed box, not a holder on an unlisted box |
| 17 | S6 | List the desk boxes on prd | `do_spl_fleet_desk_box`, no code | a new workspace is seated | **owner's go** | todo |
| 18 | T12 | The backfill (section 4) | as T12 | as T12 | **owner's go** | todo |
| 19 | T13 | The 10-26 workspace's switch, if T12 has not covered it (spec 10.7) | as T13 | as T13 | **owner's go** | todo |
| 20 | T14 | The guide section | as T14 | - | - | landed (SPL-5033) 9e5cb31b1: DevOps guide section 8.4 "Fleet seating" (Qto 78e51717 item 3f27a139, rev 92; `devops-guide.md` is its export); every name it cites exists on master (20 of 20, red control 3 planted names) |
| 21 | T15, T16 | Drift, as in section 5; the pin and the host join the baseline's list (spec 7.1) | as T15, T16 | as T15, T16, plus: a missing pin and a stuck host -> reported | - | landed (SPL-5034) aea94e49d + review fix 1677a8a70; open: R7 N1 (no lease file still sends), N6 (an empty release skips the version check), the cron step ships off (DESK_WORKSPACE_DRIFT=1) |

Status of the earlier rows: T1, T2, T3, T4, T5 (with its fix), T6, T7 landed. T8,
T9, T10, T10b are S1, S2, S4, S5 above. T11 is replaced by E1. T3b is dropped once
S3 lands, unless the holder objects.

N1: `spl-private-cnf.func.sh` is at `csi-spl-iac/lib/bash/funcs/`, so row H4 touches iac too.
N3 (open, from the H4/H5 R7 review): the hold is judged twice, on two clocks:
  the reserve's `HOST_RESERVE_HOLD` on the master box and wf 40's in CI. If the
  two values differ or the clocks skew, the one dispatch can land inside CI's
  hold, and the 15-minute schedule then adds the row (worst case ~22 min, not ~7).
N4 (open, from the same review): `<state>/dispatched` only grows, so a reused
  `ws-hidden-NN` (the highest removed, then a new one added) is never
  dispatched again; the 15-minute schedule still adds it.
N2: rows H1 and H2 are bound to the queued asks c3f1f4c1 and 5d3eeae2: no duplicate lanes.
