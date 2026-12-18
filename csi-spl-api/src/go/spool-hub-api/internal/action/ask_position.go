package action

import (
	"context"
	"encoding/json"
	"fmt"
	"sort"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The position op (spec 153 3.22.7, SPL-8454): the dispatch holder moves a
// queued ask on the owner's word. The hub's ask_op position takes the slot as
// the page sees it, BOTH neighbours: before = the ask directly above the
// moved one, after = the ask directly below it ("" = the top or the bottom),
// and refuses a pair that is not adjacent (409 stale_position). The holder
// names one anchor, --above or --below; the client reads the queue and
// fills in the anchor's neighbour on the other side.

// askPositionLower lowercases the ids of a position: the hub compares them
// lowercase, and a pasted id may not be.
func askPositionLower(in AskArgs) AskArgs {
	if in.Op != "position" {
		return in
	}
	for _, p := range []*string{&in.AskID, &in.Above, &in.Below, &in.OwnerMsg} {
		*p = strings.ToLower(strings.TrimSpace(*p))
	}
	return in
}

// askPositionCheck refuses, before dialling, what the hub would refuse or
// what cannot name one slot.
func askPositionCheck(in AskArgs) error {
	switch {
	case !store.ValidAskAgent(in.By) || in.By == "":
		return fmt.Errorf("ask: position needs --by, the dispatch holder <ID>@<box>")
	case !store.AskIDRe.MatchString(in.AskID):
		return fmt.Errorf("ask: --id must be the ask's id (a lowercase UUID)")
	case !store.AskIDRe.MatchString(in.OwnerMsg):
		return fmt.Errorf("ask: position needs --owner-msg, the owner message id that asked for the move (a UUID)")
	case (in.Above == "") == (in.Below == ""):
		return fmt.Errorf("ask: position needs exactly one of --above and --below")
	}
	flag, anchor := askPositionAnchor(in)
	if !store.AskIDRe.MatchString(anchor) || anchor == in.AskID {
		return fmt.Errorf("ask: --%s must be another queued ask's id (a UUID)", flag)
	}
	return nil
}

// askPositionAnchor answers the anchor's flag name and id.
func askPositionAnchor(in AskArgs) (string, string) {
	if in.Above != "" {
		return "above", in.Above
	}
	return "below", in.Below
}

// askQueueRow is what the slot needs of a listed ask.
type askQueueRow struct {
	AskID    string `json:"ask_id"`
	Role     string `json:"role"`
	State    string `json:"state"`
	Position int    `json:"position"`
}

// askPositionSlot answers the hub's {before, after} for moving in.AskID
// directly above or below its anchor, from the open asks as a list reads
// them: the moved ask and the anchor must be queued in one role.
func askPositionSlot(rows []askQueueRow, in AskArgs) (before, after string, err error) {
	flag, anchor := askPositionAnchor(in)
	role, found := "", map[string]bool{}
	for _, r := range rows {
		if r.State == "queued" && (r.AskID == in.AskID || r.AskID == anchor) {
			found[r.AskID] = true
			if r.AskID == in.AskID {
				role = r.Role
			}
		}
	}
	if !found[in.AskID] {
		return "", "", fmt.Errorf("ask: %s is not a queued ask of this fleet", in.AskID)
	}
	line := []askQueueRow{}
	for _, r := range rows {
		if r.State == "queued" && r.Role == role && r.AskID != in.AskID {
			line = append(line, r)
		}
	}
	sort.SliceStable(line, func(i, j int) bool { return line[i].Position < line[j].Position })
	at := -1
	for i, r := range line {
		if r.AskID == anchor {
			at = i
		}
	}
	if at < 0 {
		return "", "", fmt.Errorf("ask: --%s %s is not a queued ask of role %s", flag, anchor, role)
	}
	if flag == "above" {
		if at > 0 {
			before = line[at-1].AskID
		}
		return before, anchor, nil
	}
	if at+1 < len(line) {
		after = line[at+1].AskID
	}
	return anchor, after, nil
}

// askPosition reads the open asks, resolves the slot and sends ask_op
// position; the hub answers the moved row with its position and priority.
func askPosition(ctx context.Context, hc *hubclient.Client, in AskArgs) (json.RawMessage, error) {
	q, _ := json.Marshal(map[string]any{"role": "", "all": false, "free": false})
	raw, err := askListAll(ctx, hc, in.Fleet, q)
	if err != nil {
		return nil, err
	}
	var list struct {
		Asks []askQueueRow `json:"asks"`
	}
	if err := json.Unmarshal(raw, &list); err != nil {
		return nil, fmt.Errorf("ask position: the queue does not decode: %w", err)
	}
	before, after, err := askPositionSlot(list.Asks, in)
	if err != nil {
		return nil, err
	}
	null := func(s string) any {
		if s == "" {
			return nil
		}
		return s
	}
	body, err := json.Marshal(map[string]any{"ask_id": in.AskID, "by": in.By, "owner_msg": in.OwnerMsg,
		"before": null(before), "after": null(after)})
	if err != nil {
		return nil, err
	}
	return hc.Ask(ctx, "position", in.Fleet, body)
}
