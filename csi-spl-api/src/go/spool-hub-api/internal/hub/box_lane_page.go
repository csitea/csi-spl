package hub

import (
	"cmp"
	"encoding/json"
	"net/http"
	"slices"
	"strings"
)

// SPL-9286: a lane list of every row (LANE_ALL=1) on prd answered 2005 done
// rows, ~1.18 MB in one frame, past the CLI's 1 MiB read limit (hubclient
// maxFrameBytes): the client closed the socket and every such read failed as
// "hub unreachable: socket closed". A list with page set answers at most
// lanePageBytes of rows, in key order (agent_id, then agent_box), and names
// the next page; the CLI reads every page (action.laneList).

// lanePageBytes bounds one page's rows for older clients (1 MiB limit);
// maxLanePageBytes caps page_bytes requested by a compressed list session (SPL-10312).
const (
	lanePageBytes    = 256 << 10
	maxLanePageBytes = 4 << 20
)

// laneListReq is a list frame's lane object.
type laneListReq struct {
	State     string `json:"state"`
	Page      bool   `json:"page"`       // answer one page, Next names the rest
	After     string `json:"after"`      // page: the Next of the page before
	PageBytes int    `json:"page_bytes"` // optional cap from a compressed client
}

// laneKey is a row's page cursor, "<agent_id>@<agent_box>": both are slugs
// without an '@', and the pair is the row's key, so it never moves when the
// row is written between two pages.
func laneKey(r LaneRow) string { return r.AgentID + "@" + r.AgentBox }

func laneKeyCmp(a, b LaneRow) int {
	return cmp.Or(cmp.Compare(a.AgentID, b.AgentID), cmp.Compare(a.AgentBox, b.AgentBox))
}

// lanePage answers the rows after the cursor in key order, up to
// lanePageBytes, and the cursor of the next page ("" when none is left).
// A row opened after the read began may be missed; every row of the read's
// start is answered once.
func laneFitsPage(rows []LaneRow, limit int) (bool, *issueErr) {
	size := 0
	for i, r := range rows {
		raw, err := json.Marshal(r)
		if err != nil {
			return false, &issueErr{http.StatusInternalServerError, "internal", "reply does not encode"}
		}
		if i > 0 && size+len(raw) > limit {
			return false, nil
		}
		size += len(raw) + 1
	}
	return true, nil
}

func lanePage(rows []LaneRow, after string, pageBytes int) ([]LaneRow, string, *issueErr) {
	limit := lanePageBytes
	if pageBytes > 0 {
		limit = min(max(pageBytes, lanePageBytes), maxLanePageBytes)
	}
	if after == "" {
		if fits, ae := laneFitsPage(rows, limit); ae != nil || fits {
			return rows, "", ae
		}
	}
	var cur LaneRow
	if after != "" {
		id, box, ok := strings.Cut(after, "@")
		if !ok || id == "" || strings.Contains(box, "@") {
			return nil, "", &issueErr{http.StatusBadRequest, "bad_frame", "after must be the next of a list page"}
		}
		cur = LaneRow{AgentID: id, AgentBox: box}
	}
	rows = slices.Clone(rows)
	slices.SortFunc(rows, laneKeyCmp)
	out, size := []LaneRow{}, 0
	for _, r := range rows {
		if after != "" && laneKeyCmp(r, cur) <= 0 {
			continue
		}
		raw, err := json.Marshal(r)
		if err != nil {
			return nil, "", &issueErr{http.StatusInternalServerError, "internal", "reply does not encode"}
		}
		if len(out) > 0 && size+len(raw) > limit {
			return out, laneKey(out[len(out)-1]), nil
		}
		out, size = append(out, r), size+len(raw)+1
	}
	return out, "", nil
}
