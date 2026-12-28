package rbac

import (
	"reflect"
	"slices"
	"testing"
)

// specs/215 FR-01: community_visitor holds exactly docs.read, notes.send and
// topics.read, is no tenant owner, holds a role set alone and is not in
// RoleIDs, so neither the Users page nor the role x action list has it. The id
// is spelled out: on a tree without the role this is red, not uncompilable.
// CONTROL: tester, a member role, is in RoleIDs and shares a set.
func TestCommunityVisitorGrants(t *testing.T) {
	const visitor = "community_visitor"
	got, ok := DefaultRoles()[visitor]
	if !ok || got.TenantOwner || !reflect.DeepEqual(got.Perms, []string{DocsRead, NotesSend, TopicsRead}) {
		t.Errorf("community_visitor %+v (present %v), want docs.read, notes.send and topics.read only", got, ok)
	}
	if !Exclusive(visitor) || slices.Contains(RoleIDs, visitor) {
		t.Errorf("exclusive %v, in RoleIDs %v, want true, false", Exclusive(visitor), slices.Contains(RoleIDs, visitor))
	}
	if Exclusive(Tester) || !slices.Contains(RoleIDs, Tester) {
		t.Error("control void: tester is exclusive or not in RoleIDs")
	}
	// No lifecycle preset hands it an action.
	for _, id := range PresetIDs {
		p, _ := Preset(id)
		if after := Apply(DefaultRoles(), p)[visitor]; !reflect.DeepEqual(after, got) {
			t.Errorf("preset %s changed community_visitor to %v", id, after.Perms)
		}
	}
}
