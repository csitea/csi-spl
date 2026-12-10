package store

import (
	"context"
	"regexp"
	"slices"
	"sort"
	"strconv"
	"sync"
	"time"
)

// The WUI usage counter (SPL-7607, spec 027 lazy-load study row L0, rdb
// 0365): how often each allow-listed part of the web UI was opened, per
// workspace and day. No personal data: the tenant and the day come from the
// hub, every key is one of UIFeatureKeys, every count a small number.

// UIFeatureKeys is the allow-list: the ONLY keys the hub stores. The WUI's
// copy (csi-spl-wui/src/utils/ui-usage-keys.mjs) must name the same set
// (csi-spl-wui/tests/unit/ui-usage-counter.test.mjs reads this list).
// Adding a key is a change here and there; rdb 0365's CHECK holds the shape.
var UIFeatureKeys = []string{
	// route:* the first path segment of a page the tab showed.
	"route:home", "route:lobby", "route:login", "route:channel", "route:dm", "route:topic",
	"route:issues", "route:calendar", "route:notes", "route:roadmap", "route:search",
	"route:settings", "route:tenant_settings", "route:monitoring", "route:reporting",
	"route:expenses", "route:users", "route:people", "route:archive", "route:events",
	"route:docs", "route:workspace", "route:help", "route:releases", "route:agents",
	"route:boxes", "route:goals", "route:blog", "route:tag", "route:checkout", "route:other",
	// dialog:* a modal opened by a click.
	"dialog:channel_create", "dialog:hours_timer", "dialog:users_invite", "dialog:operator_create",
	"dialog:logo",
	// panel:* a menu, picker or side panel opened by a click.
	"panel:user_menu", "panel:sidebar_row_menu", "panel:msg_menu", "panel:emoji_picker",
	"panel:search", "panel:search_syntax_help", "panel:theme_picker", "panel:operator_console",
	"panel:debug", "panel:status_picker", "panel:help", "panel:tenant_switcher",
	"panel:tenant_sheet", "panel:shortcuts_help", "panel:sidebar_channels", "panel:sidebar_dm",
	"panel:sidebar_flow", "panel:sidebar_issues", "panel:sidebar_people", "panel:qto",
	"panel:notes",
	// action:* a rare flow started.
	"action:channel_move", "action:topic_pause", "action:topic_tag_add", "action:drag_move",
	"action:md_block_toggle", "action:code_open", "action:topic_archive", "action:sign_out",
	// composer:* the message composer's extras.
	"composer:send", "composer:attach", "composer:mention",
}

// uiFeatureKeyRe is rdb 0365's feature_key CHECK (TestUIFeatureKeysPinRdbCheck).
var uiFeatureKeyRe = regexp.MustCompile(`^(dialog|panel|action|composer|route):[a-z0-9_]{1,40}$`)

// UI usage counter limits.
const (
	// UIFeatureCountRetention is how long the daily counts live; the hub's
	// retention sweep prunes older days. 90 days spans several lazy-load
	// rounds; the counts are a few hundred small rows per workspace.
	UIFeatureCountRetention = 90 * 24 * time.Hour
	UIFeatureKeysMax        = 100  // keys in one request
	UIFeatureOpensMax       = 1000 // opens of one key in one request
)

// UIFeatureCount is one key's opens summed over a window, and on how many
// days it was opened at all.
type UIFeatureCount struct {
	Key   string `json:"key"`
	Opens int64  `json:"opens"`
	Days  int    `json:"days"`
}

// CheckUIFeatureCounts names the first entry a batch may not carry ("" =
// fine): an unknown key, or a count outside 1..UIFeatureOpensMax.
func CheckUIFeatureCounts(counts map[string]int) string {
	if len(counts) > UIFeatureKeysMax {
		return "at most " + strconv.Itoa(UIFeatureKeysMax) + " keys per request"
	}
	keys := make([]string, 0, len(counts))
	for k := range counts {
		keys = append(keys, k)
	}
	sort.Strings(keys) // the first refused key is the same on every call
	for _, k := range keys {
		if !uiFeatureKeyRe.MatchString(k) || !slices.Contains(UIFeatureKeys, k) {
			return "unknown feature key"
		}
		if n := counts[k]; n < 1 || n > UIFeatureOpensMax {
			return "count of " + k + " must be 1.." + strconv.Itoa(UIFeatureOpensMax)
		}
	}
	return ""
}

// UIFeatureCounts is the store half of SPL-7607. Optional: a store without
// it keeps no counts and the routes answer as off.
type UIFeatureCounts interface {
	// AddUIFeatureCounts adds counts (checked by CheckUIFeatureCounts) to the
	// tenant's row of day (UTC date) for each key.
	AddUIFeatureCounts(ctx context.Context, tenantID string, day time.Time, counts map[string]int) error
	// ListUIFeatureCounts is the tenant's counts of the days at or after
	// since, summed per key, most opened first (ties by key).
	ListUIFeatureCounts(ctx context.Context, tenantID string, since time.Time) ([]UIFeatureCount, error)
	// PruneUIFeatureCounts deletes every tenant's days before before (the
	// retention sweep; operator scope).
	PruneUIFeatureCounts(ctx context.Context, before time.Time) (int, error)
}

// uiDay is t's UTC date at midnight.
func uiDay(t time.Time) time.Time {
	y, m, d := t.UTC().Date()
	return time.Date(y, m, d, 0, 0, 0, 0, time.UTC)
}

// sortUIFeatureCounts orders most opened first, ties by key.
func sortUIFeatureCounts(out []UIFeatureCount) {
	sort.Slice(out, func(i, j int) bool {
		if out[i].Opens != out[j].Opens {
			return out[i].Opens > out[j].Opens
		}
		return out[i].Key < out[j].Key
	})
}

// Memory side: a per-store map beside the Memory struct, as the perf
// samples keep their own.
var (
	memUIMu     sync.Mutex
	memUICounts = map[*Memory]map[string]map[time.Time]map[string]int64{}
)

// AddUIFeatureCounts adds the batch to the tenant's counts for the day of
// day, the in-memory twin of the Postgres upsert.
func (s *Memory) AddUIFeatureCounts(_ context.Context, tenant string, day time.Time, counts map[string]int) error {
	memUIMu.Lock()
	defer memUIMu.Unlock()
	byTenant := memUICounts[s]
	if byTenant == nil {
		byTenant = map[string]map[time.Time]map[string]int64{}
		memUICounts[s] = byTenant
	}
	if byTenant[tenant] == nil {
		byTenant[tenant] = map[time.Time]map[string]int64{}
	}
	d := uiDay(day)
	if byTenant[tenant][d] == nil {
		byTenant[tenant][d] = map[string]int64{}
	}
	for k, n := range counts {
		byTenant[tenant][d][k] += int64(n)
	}
	return nil
}

// ListUIFeatureCounts sums one tenant's opens per feature key from the
// day of since on, in the same order as the Postgres store.
func (s *Memory) ListUIFeatureCounts(_ context.Context, tenant string, since time.Time) ([]UIFeatureCount, error) {
	memUIMu.Lock()
	defer memUIMu.Unlock()
	sum := map[string]*UIFeatureCount{}
	from := uiDay(since)
	for d, keys := range memUICounts[s][tenant] {
		if d.Before(from) {
			continue
		}
		for k, n := range keys {
			if sum[k] == nil {
				sum[k] = &UIFeatureCount{Key: k}
			}
			sum[k].Opens += n
			sum[k].Days++
		}
	}
	out := make([]UIFeatureCount, 0, len(sum))
	for _, c := range sum {
		out = append(out, *c)
	}
	sortUIFeatureCounts(out)
	return out, nil
}

// PruneUIFeatureCounts drops every tenant's days before the day of before
// and returns how many (day, key) counts it removed.
func (s *Memory) PruneUIFeatureCounts(_ context.Context, before time.Time) (int, error) {
	memUIMu.Lock()
	defer memUIMu.Unlock()
	n := 0
	cut := uiDay(before)
	for _, days := range memUICounts[s] {
		for d, keys := range days {
			if d.Before(cut) {
				n += len(keys)
				delete(days, d)
			}
		}
	}
	return n, nil
}
