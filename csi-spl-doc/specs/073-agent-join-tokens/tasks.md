# 073 agent join tokens: tasks

Authority for what is built (`spec.md` holds the behaviour). Each task names
its lane, the files it owns and its done check. Status vocabulary:
`../README.md` §2.3. Owner decisions are `spec.md` section 8 (Q1-Q4, msg
`b30cc1ef`). Tasks build those decisions.

- [x] T001 **spec** (c-179, spec 072 T012 / L17): `spec.md` and this file.
      Decisions folded in v0.2 (g-242).
- [x] T002 **rdb** (c-231, rdb `0119_agent_join_tokens.sql`): the `agent_join_tokens` migration (next free prefix),
      including `for_human` (spec 4.2), RLS, `pins_history.reason` += `join`,
      `wui-revoke`, `membership-end`, and the `agents.join` permission granted
      to `admin` only (spec 4.7; `rbac.Permissions` and `rbac.Defaults` in the
      same commit). Done: the migration lint and the postgres store tests are
      green, including `TestRBACSeedMatchesDefaults`.
- [x] T003 **hub** (c-547, after T002): store methods, the five routes of spec 4.3
      gated as that table (`agents.join` on the four session routes, not
      `keys.manage`), `wire.JoinPayload`, the refusal table, the redeem
      window, `config.Hub.JoinTokenTTL` (`SPOOL_HUB_JOIN_TOKEN_TTL`,
      `envDefault` `1h`, bounds in `checkLimits`, spec 4.1) and the cnf key
      `env.hub.env.SPOOL_HUB_JOIN_TOKEN_TTL: "1h"` in
      `csi-spl-cnf/csi-spl/all.env.yaml` (then `ENV=dev` and `ENV=prd`
      `./run -a do_tpl_gen` with `git diff --exit-code`). No duration literal
      in the mint handler. Done: AC1-AC7, AC10 and AC12 green on postgres
      (`PRE_PUSH_TIER=full ./run -a do_check_pre_push`).
      Built: `internal/hub/join_tokens.go`, `internal/store/join_tokens*.go`,
      `wire.JoinPayload` (signs `{box_id,op:"join",pubkey,token_hash,ts}`).
      Checks: `internal/hub/join_tokens_test.go` (AC1-AC7, AC10, the refusal
      table, and spec 108 3.1 / 3.2 pairs (b) and (c): a key live in one
      workspace is `pin_conflict` in another, enforced on the join path) and
      `internal/config/join_token_ttl_test.go` (AC12), green on memory and
      postgres. A revoked pin is re-seated by a new token. The root-key
      `POST /v1/pins` checks (c) too since spec 108 T007 (c-562,
      94bba9535): same `pin_conflict`, never naming the workspace. FR-007
      holds: its wire shape and every earlier answer are unchanged; the one
      new refusal is a pin rdb 0154 already refused as a 500.
- [x] T004 **CLI** (c-561, d72e0654e, after T003): `spool join`, token from env / stdin, usage
      line. Done: a CLI test against a test hub seats a box with no root key.
- [x] T005 **orc** (after T004): `do_spl_desk_pin` join mode and its test in
      `desk-pin.tst.sh`; then `install.sh --join` with the lane that holds the
      installer. Done: hermetic suite seats via a stub `spool join`.
      **Built**: the desk-pin join mode 002bec9a4 (spec 108 T004),
      `desk-pin.tst.sh` case 9 / 9b. `install.sh --join <token>` (or
      `SPOOL_JOIN_TOKEN`) by c-897 (SPL-907): the token reaches
      `do_spl_desk_pin` in its environment only, never argv, output or the
      saved config; a token of another tenant or one next to `ROOT_KEY_JSON`
      is exit 2. Check: `spool-install/tests/test-install.sh` case 6b, 111/111
      (control: the old installer -> 4 FAIL, `unknown option --join`).
- [~] T006 **WUI** (after T003): New join token, optional `for_human`, open
      tokens list, Revoke seat. Shown only when the session holds
      `agents.join` (spec 4.6). The connect guide is T009, not this task.
      Done: typecheck + e2e for mint / copy / revoke, and a `biz_owner`
      session does not see the controls; then AC8 live on dev and prd.
      **Built** db323e02b (c-563, spec 108 T010), WUI v3.6.6 on dev + prd:
      `JoinTokensPanel.vue` (lazy), typecheck rc 0, e2e
      `tenant-settings.test.mjs` 8g..8l + 17 35/35 on the mock bundle
      (control `PROVE_RED=biz-sees-join` -> 17 FAIL). Live n=1 each: dev t1
      `developer` and prd e2e `biz_owner` see the Agents list and no
      join-token control. **AC8 open**: needs T004 `spool join` (108 T003)
      and an admin test session on dev / prd e2e (both test members lack
      `agents.join`).
- [x] T007 **close 037 T005** and 072 A5 once AC8 is green.
      **Green** 2026-10-14, wf 23 run 38523130851 (da617d3f8), t1 switch on
      (spec 108, owner msg 2786d0f5): dev and prd each joined in 6 s, every
      step 1-6 PASS. https://github.com/csitea/csi-spl/actions/runs/38523130851
      **Check** (c-916, SPL-907): workflow 23 (`23_join-check.yml`, daily,
      dispatch, and a push to the check or the installer) runs
      `do_spl_join_check` per env: the admin member of cnf
      `env.box.join_check_email` / `join_check_tenant` signs in, mints a
      token bound to a throwaway box, the box joins with `install.sh --join`
      (seat < 60 s enforced, AC8), the token lists as used, the seat is
      removed (200 revoked; a second DELETE is the hub's no-op 200 revoked,
      a never-seated box id 404). Password: the secret
      `SPL_PROBE_ADMIN_PW_<ENV>` only. Test `csi-spl-orc` `join-check.tst.sh`
      (fake hub + fake installer).
- [ ] T008 **membership end** (after T003): spec 4.8. On `RemoveMember`, in
      that transaction, revoke open tokens and seated pins with this
      `for_human` (`pins_history.reason = membership-end`) and close those
      boxes after commit. On `access_until` at or before now, the same revoke
      runs in the PATCH that writes a past time, and on the join-token
      sweeper when a future `access_until` passes. A null `for_human` is not
      touched. Disable is not a trigger. Done: AC11 green on postgres.
- [ ] T009 **connect guide** (after T004): spec 4.9. Default steps are the
      join line; the root-key line is only inside a closed Advanced
      disclosure ("Advanced: I hold the tenant root key"). Owns
      `csi-spl-wui/src/components/ConnectAgentGuide.vue`,
      `csi-spl-wui/src/utils/connect-agent.mjs`,
      `csi-spl-doc/doc/help/connect-an-agent.md` and the help-md copy
      (`node src/node/help/sync-help.mjs` in `csi-spl-wui`). Does not edit
      `README.md`. Done: AC13; `help-sync` and
      `csi-spl-iac/src/bash/tests/help-connect-agent.tst.sh` green.
- [~] T010 **the token seats the agent in its channels** (c-833, SPL-7289,
      spec 4.10, owner msg `852a4473`). rdb `0355_join_token_channels.sql`
      (`agent_id`, `channels`); the mint takes `agent_id` + `channels`
      (checked as `POST /v1/channels/{channel}/agents` would), the redeem adds
      the agent on the redeemed box to them and answers them, `spool join`
      prints them, the join line carries `--box`. WUI: Connect an agent mints
      the block (bound box id, channels default `lobby`), the root-key block
      under Advanced. Checks: `internal/hub/join_token_channels_test.go`
      (AC14, red control: no seat at redeem -> FAIL),
      `internal/action/join_test.go` `TestJoinAnswersTheSeat`,
      `tests/unit/connect-agent.test.mjs`, `tests/e2e/connect-agent.test.mjs`.
      Open: the help export to its Qto doc at land, and the live run on dev.

<!-- version: 0.2.3 · updated: 2026-12-05 · last-edit: 2026-12-05T01:30:00Z -->
