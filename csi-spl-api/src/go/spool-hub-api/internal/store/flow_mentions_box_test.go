package store

import (
	"reflect"
	"testing"
)

// MentionedIDBoxes (SPL-8814): each mention's id with the box its @box names.
func TestMentionedIDBoxes(t *testing.T) {
	cases := []struct {
		body string
		want [][2]string
	}{
		{"report to the @c-001@box-a.", [][2]string{{"c-001", "box-a"}}},
		{"@c-002 and @HUM-10, then @c-001@box-b", [][2]string{{"c-002", ""}, {"HUM-10", ""}, {"c-001", "box-b"}}},
		{"@c-0011 is no agent id", nil},
		{"no mention", nil},
	}
	for _, c := range cases {
		if got := MentionedIDBoxes(c.body); !reflect.DeepEqual(got, c.want) {
			t.Errorf("MentionedIDBoxes(%q) = %v, want %v", c.body, got, c.want)
		}
	}
}
