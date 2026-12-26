package hub

import (
	"encoding/json"
	"reflect"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// TestFleetLoadPatchDecode pins how PATCH /v1/operator/fleet-load turns its
// JSON into a store patch (SPL-9684): an absent field is left, null marks it
// set with no value, a value is decoded, and the two pause maps only lift.
func TestFleetLoadPatchDecode(t *testing.T) {
	forty, on := 40, true
	lift := func(kind, box string) map[string]map[string]*store.KindPause {
		return map[string]map[string]*store.KindPause{kind: {box: nil}}
	}
	allSet := store.FleetLoadPatch{LowSet: true, HighSet: true, OrderSet: true, BoxesSet: true, KindsOffSet: true,
		RunnerCPUSet: true, CIOverflowSet: true, RunnerCPUsSet: true, SlotsSet: true}
	for body, want := range map[string]store.FleetLoadPatch{
		`{}`: {},
		`{"low":null,"high":null,"box_order":null,"boxes":null,"agent_kinds_off":null,"runner_cpu_pct":null,
		  "ci_overflow":null,"runner_cpus":null,"slots":null,"agent_kinds_paused":null,"agent_kind_box_pauses":null}`: allSet,
		`{"low":40}`:                {LowSet: true, Low: &forty},
		`{"high":40}`:               {HighSet: true, High: &forty},
		`{"box_order":["a","b"]}`:   {OrderSet: true, BoxOrder: []string{"a", "b"}},
		`{"boxes":{}}`:              {BoxesSet: true, Boxes: map[string]store.BoxBand{}},
		`{"agent_kinds_off":["x"]}`: {KindsOffSet: true, AgentKindsOff: []string{"x"}}, // the store checks the kind
		`{"runner_cpu_pct":40}`:     {RunnerCPUSet: true, RunnerCPUPct: &forty},
		`{"ci_overflow":true}`:      {CIOverflowSet: true, CIOverflow: &on},
		`{"runner_cpus":40}`:        {RunnerCPUsSet: true, RunnerCPUs: &forty},
		`{"slots":[]}`:              {SlotsSet: true, Slots: []store.FleetLoadSlot{}},
		`{"agent_kinds_paused":{}}`: {Pauses: map[string]*store.KindPause{}},
		`{"agent_kinds_paused":{"grok":null}}`: {Pauses: map[string]*store.KindPause{"grok": nil},
			BoxPauses: lift("grok", store.AllBoxes)},
		`{"agent_kind_box_pauses":{"grok":{"box-a":null}}}`: {BoxPauses: lift("grok", "box-a")},
		`{"agent_kinds_paused":{"agy":null},"agent_kind_box_pauses":{"agy":{"box-a":null}}}`: {
			Pauses:    map[string]*store.KindPause{"agy": nil},
			BoxPauses: map[string]map[string]*store.KindPause{"agy": {store.AllBoxes: nil, "box-a": nil}}},
	} {
		if got, ok := decodePatch(t, body); !ok || !reflect.DeepEqual(got, want) {
			t.Errorf("%s\n got %+v ok=%v\nwant %+v ok=true", body, got, ok, want)
		}
	}
}

// Every field refuses a value that is not its JSON type or shape.
func TestFleetLoadPatchRefuses(t *testing.T) {
	for _, body := range []string{
		`{"low":"x"}`, `{"high":1.5}`, `{"box_order":"a"}`, `{"boxes":{"a":{"low":1}}}`, `{"agent_kinds_off":"grok"}`,
		`{"runner_cpu_pct":"x"}`, `{"ci_overflow":1}`, `{"runner_cpus":[]}`, `{"slots":{}}`,
		`{"agent_kinds_paused":[]}`, `{"agent_kinds_paused":{"grok":{}}}`, `{"agent_kinds_paused":{"gpt":null}}`,
		`{"agent_kind_box_pauses":[]}`, `{"agent_kind_box_pauses":{"gpt":{"box-a":null}}}`,
		`{"agent_kind_box_pauses":{"grok":{"box-a":1}}}`, `{"agent_kind_box_pauses":{"grok":{"Box A":null}}}`,
	} {
		if got, ok := decodePatch(t, body); ok {
			t.Errorf("%s was taken: %+v", body, got)
		}
	}
}

func decodePatch(t *testing.T, body string) (store.FleetLoadPatch, bool) {
	t.Helper()
	var q fleetLoadPatchReq
	if err := json.Unmarshal([]byte(body), &q); err != nil {
		t.Fatalf("%s: %v", body, err)
	}
	return q.patch()
}
