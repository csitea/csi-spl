package auth

import (
	"context"
	"encoding/json"
	"regexp"
	"strconv"
	"strings"
)

// A person's page size, PER TENANT (SPL-6933). Owner HUM-10, t1 07de163f msg
// 31c9bdc6: "we should have a default setting for page size in the personal
// settings of the users ... the default should be 30 ... , but options should
// be any number between 1 and 999". It is the rows a paged WUI list (a feed,
// a topic list, Issues, Flow, Events) shows first and adds on each Load more.
// Kept ONLY in the membership override (rdb 0078, like hours_reading): no
// humans column, no DDL. Null / never picked = DefaultPageSize.

// DefaultPageSize is the page size nobody picked (the owner's default).
const DefaultPageSize = 30

// pageSizeRe is a whole number from 1 to 999 written as plain JSON digits: 0,
// 1000, 1.5, 1e2, -1, 007 and "5" all fail it.
var pageSizeRe = regexp.MustCompile(`^[1-9][0-9]{0,2}$`)

const pageSizeHint = "page_size must be a whole number from 1 to 999, or null"

// parsePageSize reads PUT preferences' page_size: a whole number 1..999 sets
// it, null clears it (back to DefaultPageSize). A refusal is (code, detail).
func parsePageSize(raw json.RawMessage) (v *int, has bool, code, detail string) {
	s := strings.TrimSpace(string(raw))
	if s == "" {
		return nil, false, "", ""
	}
	if s == "null" {
		return nil, true, "", ""
	}
	if !pageSizeRe.MatchString(s) {
		return nil, true, "unsupported_page_size", pageSizeHint
	}
	n, _ := strconv.Atoi(s) // the pattern holds 1..999
	return &n, true, "", ""
}

// pageSize is the session human's page size for the active tenant, nil when
// never picked (the WUI then uses DefaultPageSize). Like hoursReading it reads
// the overlaid snapshot, so it costs no store round trip.
func (h *Handler) pageSize(ctx context.Context, s Session) *int {
	if s.HumanID == "" || h.prefs == nil {
		return nil
	}
	if snap, ok := h.settingsSnap(ctx, s.HumanID); ok && snap.PageSize != nil {
		v := *snap.PageSize
		return &v
	}
	return nil
}

// nilInt answers a cleared int setting as JSON null (the SQL merge strips it).
func nilInt(v *int) any {
	if v == nil {
		return nil
	}
	return *v
}
