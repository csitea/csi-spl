package store

import (
	"encoding/json"
	"strings"
	"testing"
	"time"
)

// SPL-8615: a recurring trigger (no once time) marshals with no "at" key;
// a zero time.Time is a struct, which omitempty never drops, so the hub sent
// "at":"0001-01-01T00:00:00Z" for every recurring task.
func TestTaskTriggerSpecJSONOmitsZeroAt(t *testing.T) {
	cases := []struct {
		name string
		spec TaskTriggerSpec
	}{
		{"every_n_minutes", TaskTriggerSpec{IntervalMin: 15}},
		{"daily", TaskTriggerSpec{AtTime: "09:00"}},
		{"cron", TaskTriggerSpec{Cron: "*/15 * * * *"}},
		{"event", TaskTriggerSpec{On: "topic_created"}},
	}
	for _, c := range cases {
		b, err := json.Marshal(c.spec)
		if err != nil {
			t.Fatalf("%s: marshal: %v", c.name, err)
		}
		var m map[string]any
		if err := json.Unmarshal(b, &m); err != nil {
			t.Fatalf("%s: unmarshal: %v", c.name, err)
		}
		if _, ok := m["at"]; ok {
			t.Errorf("%s: %s carries an \"at\" key", c.name, b)
		}
		if strings.Contains(string(b), "0001-01-01") {
			t.Errorf("%s: %s carries the zero time", c.name, b)
		}
	}
}

// A once trigger still round-trips its at, and a stored row with no "at"
// key reads back as the zero time (readers test .At.IsZero()).
func TestTaskTriggerSpecJSONOnceRoundTrip(t *testing.T) {
	at := time.Date(2026, 12, 24, 18, 30, 0, 0, time.UTC)
	b, err := json.Marshal(TaskTriggerSpec{At: at})
	if err != nil {
		t.Fatal(err)
	}
	if string(b) != `{"at":"2026-12-24T18:30:00Z"}` {
		t.Fatalf("once: got %s", b)
	}
	var back TaskTriggerSpec
	if err := json.Unmarshal(b, &back); err != nil {
		t.Fatal(err)
	}
	if !back.At.Equal(at) {
		t.Fatalf("once: round trip %v, want %v", back.At, at)
	}
	var rec TaskTriggerSpec
	if err := json.Unmarshal([]byte(`{"interval_min":15}`), &rec); err != nil {
		t.Fatal(err)
	}
	if !rec.At.IsZero() || rec.IntervalMin != 15 {
		t.Fatalf("recurring: read back %+v", rec)
	}
}
