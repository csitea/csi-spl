package hub

import (
	"encoding/json"
	"strconv"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The fleet load slots of PATCH /v1/operator/fleet-load (rdb 0362, spec 074
// section 14): the read of the request and the audit line.

// slotKeys are the fields a slot may carry; anything else is a 400.
var slotKeys = map[string]bool{"name": true, "from": true, "to": true, "low": true, "high": true,
	"runner_cpu_pct": true, "runner_cpus": true, "boxes": true}

// decodeSlots is a strict read of the slots list: each slot an object of
// slotKeys with a string name / from / to, integer (or null) marks and a
// boxes map read as decodeBoxBands, so a typo is a 400, not a 0. The store
// checks the ranges and that the slots tile the day.
func decodeSlots(raw json.RawMessage, out *[]store.FleetLoadSlot) bool {
	var list []map[string]json.RawMessage
	if json.Unmarshal(raw, &list) != nil {
		return false
	}
	*out = make([]store.FleetLoadSlot, 0, len(list))
	for _, f := range list {
		s, ok := decodeSlot(f)
		if !ok {
			return false
		}
		*out = append(*out, s)
	}
	return true
}

// decodeSlot reads one slot of decodeSlots.
func decodeSlot(f map[string]json.RawMessage) (store.FleetLoadSlot, bool) {
	var s store.FleetLoadSlot
	for k := range f {
		if !slotKeys[k] {
			return s, false
		}
	}
	if json.Unmarshal(f["name"], &s.Name) != nil || json.Unmarshal(f["from"], &s.From) != nil || json.Unmarshal(f["to"], &s.To) != nil {
		return s, false
	}
	for k, dst := range map[string]**int{"low": &s.Low, "high": &s.High, "runner_cpu_pct": &s.RunnerCPUPct, "runner_cpus": &s.RunnerCPUs} {
		if v, ok := f[k]; ok && json.Unmarshal(v, dst) != nil {
			return s, false
		}
	}
	if b, ok := f["boxes"]; ok && string(b) != "null" {
		if !decodeBoxBands(b, &s.Boxes) {
			return s, false
		}
		if len(s.Boxes) == 0 {
			s.Boxes = nil
		}
	}
	return s, true
}

// slotsAudit is the slots as one "name@from-to=low..high/cpu:cpus[boxes]"
// string per slot, in order; a value the slot leaves out is "-".
func slotsAudit(slots []store.FleetLoadSlot) string {
	n := func(p *int) string {
		if p == nil {
			return "-"
		}
		return strconv.Itoa(*p)
	}
	parts := make([]string, 0, len(slots))
	for _, s := range slots {
		part := s.Name + "@" + s.From + "-" + s.To + "=" + n(s.Low) + ".." + n(s.High) + "/" + n(s.RunnerCPUPct) + ":" + n(s.RunnerCPUs)
		if len(s.Boxes) > 0 {
			part += "[" + boxBandsAudit(s.Boxes) + "]"
		}
		parts = append(parts, part)
	}
	return strings.Join(parts, ";")
}
