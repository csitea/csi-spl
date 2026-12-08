package hub

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The settings of the two levels (spec 187 v0.7 sections 5.1 and 5.2, row
// S6, SPL-7515).
//
// The instance's (5.1) are rows of hub_settings (rdb 0331), one row per key
// of the 5.1 table, so a write of one key never loses another admin's
// write of the next (S5 already reads tasks.agent_run_timeout_min that
// way). The per-workspace overrides of the two caps are the one key
// tasks.overrides, a JSON object {tenant: {runs_per_day, tokens_per_month}}:
// a workspace id may hold a dash, which a hub_settings key may not. A key
// never set, or a stored value its check now refuses, reads as its default.
//
// The workspace's (5.2) are registered workspace settings (spec 098,
// RegisterTenantSetting). tasks.runs_per_day and tasks.tokens_per_month
// read 0 = "the instance's value"; PATCH /v1/tenant/settings refuses one
// above the instance's cap for that workspace and an action the instance
// switched off (taskSettingsPatchOK). taskEffective
// (scheduled_task_limits.go) applies 5.3 over both.

// The instance keys of 5.1.
const (
	taskKeyEnabled      = "tasks.enabled"
	taskKeyRunsDefault  = "tasks.runs_per_day.default"
	taskKeyQuotaDefault = "tasks.tokens_per_month.default"
	taskKeyOverrides    = "tasks.overrides"
	taskKeyInstRuns     = "tasks.instance.runs_per_day"
	taskKeyInstQuota    = "tasks.instance.tokens_per_month"
	taskKeyMaxPerWS     = "tasks.max_per_workspace"
	taskKeyMinInterval  = "tasks.min_interval_min"
	taskKeyMaxChain     = "tasks.max_chain_depth"
	taskKeyActions      = "tasks.allowed_actions"
	taskKeyHistoryDays  = "tasks.history_days"
)

// The workspace keys of 5.2 (tasks.enabled and tasks.allowed_actions share
// the instance's names; the two stores never meet).
const (
	taskWSKeyEnabled = taskKeyEnabled
	taskWSKeyMembers = "tasks.members_may_create"
	taskWSKeyRuns    = "tasks.runs_per_day"
	taskWSKeyQuota   = "tasks.tokens_per_month"
	taskWSKeyActions = taskKeyActions
)

// taskRunsMax and taskTokensMax bound a cap at either level; a workspace
// setting is a 32-bit int (spec 098).
const (
	taskRunsMax   = 1_000_000
	taskTokensMax = 2_000_000_000
)

func init() {
	store.RegisterTenantSetting(store.TenantSettingDef{Key: taskWSKeyEnabled, Kind: store.SettingBool, Default: true})
	store.RegisterTenantSetting(store.TenantSettingDef{Key: taskWSKeyMembers, Kind: store.SettingBool, Default: true})
	store.RegisterTenantSetting(store.TenantSettingDef{Key: taskWSKeyRuns, Kind: store.SettingInt, Default: 0, Min: 0, Max: taskRunsMax})
	store.RegisterTenantSetting(store.TenantSettingDef{Key: taskWSKeyQuota, Kind: store.SettingInt, Default: 0, Min: 0, Max: taskTokensMax})
	store.RegisterTenantSetting(store.TenantSettingDef{Key: taskWSKeyActions, Kind: store.SettingString, Default: "",
		Valid:     func(v string) bool { _, ok := taskActionList(v); return ok },
		ValidHint: "a comma list of " + strings.Join(store.TaskActions, ", ") + ", or empty for the instance's set"})
}

// taskActionList splits a workspace's tasks.allowed_actions: nil for ""
// (the instance's set), false for an unknown or repeated action.
func taskActionList(v string) ([]string, bool) {
	if strings.TrimSpace(v) == "" {
		return nil, true
	}
	var out []string
	for _, a := range strings.Split(v, ",") {
		a = strings.TrimSpace(a)
		if !slices.Contains(store.TaskActions, a) || slices.Contains(out, a) {
			return nil, false
		}
		out = append(out, a)
	}
	return out, true
}

// taskCapOverride is one workspace's entry of tasks.overrides (5.1): a nil
// field keeps the instance default.
type taskCapOverride struct {
	RunsPerDay     *int64 `json:"runs_per_day,omitempty"`
	TokensPerMonth *int64 `json:"tokens_per_month,omitempty"`
}

// taskSettingDef is one instance key: its default (bool, int64, []string
// or map[string]taskCapOverride) and, for an int64, its inclusive range.
type taskSettingDef struct {
	key      string
	def      any
	min, max int64
}

// taskInstanceDefs is the 5.1 table, in its order.
var taskInstanceDefs = []taskSettingDef{
	{key: taskKeyEnabled, def: true},
	{key: taskKeyRunsDefault, def: int64(store.TaskRunsPerDayDefault), min: 0, max: taskRunsMax},
	{key: taskKeyQuotaDefault, def: int64(store.TaskTokensPerMonthDefault), min: 0, max: taskTokensMax},
	{key: taskKeyOverrides, def: map[string]taskCapOverride{}},
	{key: taskKeyInstRuns, def: int64(store.TaskRunsPerDayDefault), min: 0, max: taskRunsMax},
	{key: taskKeyInstQuota, def: int64(store.TaskTokensPerMonthDefault), min: 0, max: taskTokensMax},
	{key: taskKeyMaxPerWS, def: int64(taskMaxPerWorkspace), min: 1, max: 10_000},
	{key: taskKeyMinInterval, def: int64(taskMinIntervalDefault), min: 1, max: store.TaskIntervalMax},
	{key: taskKeyMaxChain, def: int64(store.TaskChainMax), min: 1, max: store.TaskChainMax},
	{key: taskKeyActions, def: slices.Clone(store.TaskActions)},
	{key: taskAgentTimeoutKey, def: int64(taskAgentTimeoutDefault / time.Minute), min: 1, max: 24 * 60},
	{key: taskKeyHistoryDays, def: int64(90), min: 1, max: 3650},
}

// taskSettingDefOf is the def of an instance key.
func taskSettingDefOf(key string) (taskSettingDef, bool) {
	i := slices.IndexFunc(taskInstanceDefs, func(d taskSettingDef) bool { return d.key == key })
	if i < 0 {
		return taskSettingDef{}, false
	}
	return taskInstanceDefs[i], true
}

// parse checks raw against d and answers its value in d.def's type.
func (d taskSettingDef) parse(raw json.RawMessage) (any, error) {
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.UseNumber()
	dec.DisallowUnknownFields()
	switch d.def.(type) {
	case bool:
		var b bool
		if err := dec.Decode(&b); err != nil {
			return nil, fmt.Errorf("%s is true or false", d.key)
		}
		return b, nil
	case int64:
		var n json.Number
		v, err := int64(0), dec.Decode(&n)
		if err == nil {
			v, err = n.Int64()
		}
		if err != nil || v < d.min || v > d.max {
			return nil, fmt.Errorf("%s is a whole number from %d to %d", d.key, d.min, d.max)
		}
		return v, nil
	case []string:
		var list []string
		if err := dec.Decode(&list); err != nil {
			return nil, fmt.Errorf("%s is a list of actions", d.key)
		}
		got, ok := taskActionList(strings.Join(list, ","))
		if !ok || got == nil && len(list) > 0 {
			return nil, fmt.Errorf("%s holds each of %s at most once", d.key, strings.Join(store.TaskActions, ", "))
		}
		if got == nil {
			got = []string{}
		}
		return got, nil
	}
	return parseTaskOverrides(d.key, dec)
}

// parseTaskOverrides is tasks.overrides: workspace ids to caps in range.
func parseTaskOverrides(key string, dec *json.Decoder) (any, error) {
	var m map[string]taskCapOverride
	if err := dec.Decode(&m); err != nil {
		return nil, fmt.Errorf("%s is an object of workspace ids to {runs_per_day, tokens_per_month}", key)
	}
	if m == nil {
		m = map[string]taskCapOverride{}
	}
	for ws, o := range m {
		switch {
		case !msg.ValidTenantID(ws):
			return nil, fmt.Errorf("%s: %q is not a workspace id", key, ws)
		case o.RunsPerDay == nil && o.TokensPerMonth == nil:
			return nil, fmt.Errorf("%s: %s overrides nothing", key, ws)
		case o.RunsPerDay != nil && (*o.RunsPerDay < 0 || *o.RunsPerDay > taskRunsMax):
			return nil, fmt.Errorf("%s: %s runs_per_day is from 0 to %d", key, ws, taskRunsMax)
		case o.TokensPerMonth != nil && (*o.TokensPerMonth < 0 || *o.TokensPerMonth > taskTokensMax):
			return nil, fmt.Errorf("%s: %s tokens_per_month is from 0 to %d", key, ws, taskTokensMax)
		}
	}
	return m, nil
}

// taskInstanceValues is every instance key with the value in force.
type taskInstanceValues map[string]any

func (v taskInstanceValues) flag(key string) bool { b, _ := v[key].(bool); return b }
func (v taskInstanceValues) num(key string) int64 { n, _ := v[key].(int64); return n }
func (v taskInstanceValues) actions() []string    { a, _ := v[taskKeyActions].([]string); return a }

func (v taskInstanceValues) overrides() map[string]taskCapOverride {
	m, _ := v[taskKeyOverrides].(map[string]taskCapOverride)
	return m
}

// caps are the instance's caps for tenant (5.3 item 2's first half): its
// override, else the default (D18).
func (v taskInstanceValues) caps(tenant string) (runs, tokens int64) {
	runs, tokens = v.num(taskKeyRunsDefault), v.num(taskKeyQuotaDefault)
	if o, ok := v.overrides()[tenant]; ok {
		if o.RunsPerDay != nil {
			runs = *o.RunsPerDay
		}
		if o.TokensPerMonth != nil {
			tokens = *o.TokensPerMonth
		}
	}
	return runs, tokens
}

// taskInstance reads every instance key (one primary-key read each); a key
// never set, or one its check refuses, reads as its default. A store with
// no scheduled tasks answers the defaults.
func (s *Server) taskInstance(ctx context.Context) (taskInstanceValues, error) {
	out := make(taskInstanceValues, len(taskInstanceDefs))
	ts := s.taskStore()
	for _, d := range taskInstanceDefs {
		out[d.key] = d.def
		if ts == nil {
			continue
		}
		raw, ok, err := ts.HubSetting(ctx, d.key)
		if err != nil {
			return nil, err
		}
		if !ok {
			continue
		}
		v, err := d.parse(raw)
		if err != nil {
			s.o.Log.Warn().Str("key", d.key).Msg("scheduled task: a stored instance setting is refused; its default applies")
			continue
		}
		out[d.key] = v
	}
	return out, nil
}

// taskWorkspaceSettings is tenant's 5.2 values (the cached tenant row).
func (s *Server) taskWorkspaceSettings(ctx context.Context, tenant string) (store.TenantSettingValues, error) {
	t, err := s.o.Store.GetTenant(ctx, tenant)
	if errors.Is(err, store.ErrNotFound) {
		return nil, nil // no row: every key its default
	}
	return t.Settings, err
}

// taskSettingsPatchOK is 5.2's "never higher" on PATCH /v1/tenant/settings:
// a tasks.runs_per_day or tasks.tokens_per_month above the instance's cap
// for tenant, or a tasks.allowed_actions naming an action the instance
// switched off, is 400 bad_setting. false has answered.
func (s *Server) taskSettingsPatchOK(w http.ResponseWriter, r *http.Request, tenant string, p store.TenantSettingsPatch) bool {
	_, runs := p.Set[taskWSKeyRuns]
	_, tokens := p.Set[taskWSKeyQuota]
	_, acts := p.Set[taskWSKeyActions]
	if !runs && !tokens && !acts {
		return true
	}
	iv, err := s.taskInstance(r.Context())
	if err != nil {
		writeErrCause(w, http.StatusInternalServerError, "internal", "the instance's task settings were not read", err)
		return false
	}
	if why := taskSettingsAbove(iv, tenant, p.Set); why != "" {
		writeErr(w, http.StatusBadRequest, "bad_setting", why)
		return false
	}
	return true
}

// taskSettingsAbove is the first value of set that 5.2 refuses, or "".
func taskSettingsAbove(iv taskInstanceValues, tenant string, set map[string]any) string {
	maxRuns, maxTokens := iv.caps(tenant)
	for key, of := range map[string]int64{taskWSKeyRuns: maxRuns, taskWSKeyQuota: maxTokens} {
		v, ok := set[key]
		if !ok {
			continue
		}
		if n, err := strconv.ParseInt(fmt.Sprint(v), 10, 64); err == nil && n > of {
			return fmt.Sprintf("%s is at most %d, the instance's cap for this workspace; a workspace may only lower it (spec 187 5.2)", key, of)
		}
	}
	v, ok := set[taskWSKeyActions].(string)
	if !ok {
		return ""
	}
	list, _ := taskActionList(v)
	for _, a := range list {
		if !slices.Contains(iv.actions(), a) {
			return fmt.Sprintf("%s: %s is switched off for the instance; a workspace allows a subset of the instance's set (spec 187 5.2)", taskWSKeyActions, a)
		}
	}
	return ""
}
