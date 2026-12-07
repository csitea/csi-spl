# r17 close record: inputs collected while the rows run (editor's working notes, SPL-7398)

Folded into `refactor-round-17-20261206-plan.md`'s close record when the last row lands; this file is then removed or kept as the seat's record.

## From the holder, c-003, msg b8b6fcf4 (2026-12-07)

- **Follow-up row (next security round), not a W on r17-05:** r17-05 (SPL-7408) re-counted the F5 sites. 4 still return Postgres error text to clients, outside its Files, on base `a30c52b4a`:
  - `api:hub/release_notes.go:365`, `:420`, `:438`
  - `api:hub/operator_workspaces.go:456`
- **Widened by the holder in this wave:**
  - r17-02: +3 files (`checkout-fake-buy.tst.sh`, `lde.env.yaml`, `example.env.yaml`)
  - r17-07: +3 files (`hub_clear_lockout_test.go`, `spl-native-lockout-clear.func.sh` and its `.tst.sh`)
- **Order:** r17-03 runs after SPL-7406.
- **Landed:** r17-01 `d80da9c6a5`, post-land grok PASS.
