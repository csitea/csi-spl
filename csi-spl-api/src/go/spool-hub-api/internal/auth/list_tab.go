package auth

import (
	"context"
	"encoding/json"
	"slices"
	"strings"
)

// A person's left panel list tab, PER TENANT (SPL-7385). Owner HUM-10, t1
// 4aebdaf5 (2026-12-06): "There should be three tabs on the left panel",
// poll 325d9800 answer A (msg db3bcad1): "Three: Channels | Tags | Recent".
// The tab last picked is remembered per user. Kept ONLY in the membership
// override (rdb 0078, like page_size):
// no humans column, no DDL. Null / never picked = the WUI's default
// (Channels).

// ListTabs are the tabs list_tab may name, in the strip's order.
var ListTabs = []string{"channels", "tags", "recent"}

const listTabHint = "list_tab must be channels, tags, recent or null"

// parseListTab reads PUT preferences' list_tab: one of ListTabs sets it, null
// clears it. A refusal is (code, detail).
func parseListTab(raw json.RawMessage) (v *string, has bool, code, detail string) {
	s := strings.TrimSpace(string(raw))
	if s == "" {
		return nil, false, "", ""
	}
	if s == "null" {
		return nil, true, "", ""
	}
	var tab string
	if json.Unmarshal(raw, &tab) != nil || !slices.Contains(ListTabs, tab) {
		return nil, true, "unsupported_list_tab", listTabHint
	}
	return &tab, true, "", ""
}

// listTab is the session human's list tab for the active tenant, nil when
// never picked. It reads the overlaid snapshot, so it costs no store round trip.
func (h *Handler) listTab(ctx context.Context, s Session) *string {
	if s.HumanID == "" || h.prefs == nil {
		return nil
	}
	if snap, ok := h.settingsSnap(ctx, s.HumanID); ok && snap.ListTab != nil {
		v := *snap.ListTab
		return &v
	}
	return nil
}

// nilStrPtr answers a cleared string setting as JSON null (the SQL merge strips it).
func nilStrPtr(v *string) any {
	if v == nil {
		return nil
	}
	return *v
}
