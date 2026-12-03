package store

// How long a paused discussion's busy lane may run before its box stops the
// agent's process (spec 179 3.3.2 step 5; owner HUM-10, t1 8ed88c16,
// 2026-12-03: "after that the agent to be simply sent with a stop process",
// "let's put 17 minutes", "configurable in the workspace settings level").
// The box action do_spl_paused_seats_free reads it from each row of the
// lane_op paused answer (pause_stop_after_min, the paused topic's workspace).
//
// No migration: a registered tenants.settings key (spec 098, rdb 0136), so
// GET / PATCH /v1/tenant/settings read and set it like every other key.

// PauseStopKey is the minutes after a pause that a still-running lane of the
// paused topic is stopped.
const PauseStopKey = "pause_stop_after_min"

// The range of PauseStopKey: one minute up to a day.
const (
	PauseStopMinutesDefault = 17
	PauseStopMinutesMin     = 1
	PauseStopMinutesMax     = 1440
)

func init() {
	RegisterTenantSetting(TenantSettingDef{Key: PauseStopKey, Kind: SettingInt,
		Default: PauseStopMinutesDefault, Min: PauseStopMinutesMin, Max: PauseStopMinutesMax})
}
