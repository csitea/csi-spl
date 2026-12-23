package rbac

import (
	"reflect"
	"slices"
	"testing"
)

// 025 §14 (SPL-9220): architect is developer plus docs.namespaces,
// issues.prioritise and results.accept (owner msg a87d03c6); visitor holds
// exactly topics.read and docs.read. Both are grantable member roles.
func TestArchitectAndVisitorGrants(t *testing.T) {
	roles := DefaultRoles()
	want := append([]string(nil), roles[Developer].Perms...)
	for _, p := range []string{DocsNamespaces, IssuesPrioritise, ResultsAccept} {
		if !slices.Contains(want, p) {
			want = append(want, p)
		}
	}
	if got := roles[Architect]; !reflect.DeepEqual(got.Perms, sorted(want...)) || got.TenantOwner {
		t.Errorf("architect %+v, want %v", got, want)
	}
	if got := roles[Visitor]; !reflect.DeepEqual(got.Perms, []string{DocsRead, TopicsRead}) || got.TenantOwner {
		t.Errorf("visitor %+v, want docs.read and topics.read only", got)
	}
	for _, id := range []string{Architect, Visitor} {
		if !slices.Contains(RoleIDs, id) || Exclusive(id) {
			t.Errorf("%s: in RoleIDs %v, exclusive %v", id, slices.Contains(RoleIDs, id), Exclusive(id))
		}
	}
	// §3.4: the two roles that hold members.roles cover both.
	for _, by := range []string{BizOwner, Admin} {
		a := accessOf("hum", []string{by}, roles)
		if !a.Covers(roles[Architect]) || !a.Covers(roles[Visitor]) {
			t.Errorf("%s does not cover architect and visitor", by)
		}
	}
	// CONTROL: every other role lacks members.roles and members.invite.
	for _, id := range RoleIDs {
		a := accessOf("hum", []string{id}, roles)
		if manages := a.Can(MembersRoles) || a.Can(MembersInvite); manages != (id == BizOwner || id == Admin) {
			t.Errorf("%s manages members = %v", id, manages)
		}
	}
}

// A preset gives the architect the developer's column plus the two rights
// the owner named, and the visitor nothing.
func TestPresetsArchitectAndVisitor(t *testing.T) {
	for _, id := range PresetIDs {
		p, _ := Preset(id)
		for _, a := range Catalogue {
			want := p.Get(a.ID, Developer) || a.ID == IssuesPrioritise || a.ID == ResultsAccept
			if got := p.Get(a.ID, Architect); got != want {
				t.Errorf("%s architect %s = %v, want %v", id, a.ID, got, want)
			}
			if p.Get(a.ID, Visitor) {
				t.Errorf("%s gives the visitor %s", id, a.ID)
			}
		}
	}
	// CONTROL: strict takes both from the developer, so the two are a difference.
	if p, _ := Preset(PresetStrict); p.Get(IssuesPrioritise, Developer) || p.Get(ResultsAccept, Developer) {
		t.Error("control void: strict leaves the developer both")
	}
}

// ReadOnly is a visitor alone; next to any other role the member is not.
func TestReadOnlyIsVisitorAlone(t *testing.T) {
	roles := DefaultRoles()
	for _, c := range []struct {
		set  []string
		want bool
	}{{[]string{Visitor}, true}, {[]string{Visitor, Tester}, false}, {[]string{Tester, Visitor}, false},
		{[]string{InternalAccountant}, false}, {[]string{DemoUser}, false}, {nil, false}} {
		if got := accessOf("hum", c.set, roles).ReadOnly(); got != c.want {
			t.Errorf("ReadOnly(%v) = %v, want %v", c.set, got, c.want)
		}
	}
}
