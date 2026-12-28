package store

import (
	"context"
	"errors"
	"reflect"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/jackc/pgx/v5"
)

// The id is spelled out: on a tree without the role these tests are red, not
// uncompilable.
const communityVisitor = "community_visitor"

// specs/215 FR-01, both stores: a set naming community_visitor next to another
// role is refused and changes nothing; alone, it grants its three permissions
// and nothing else. CONTROL: two member roles share a set.
func TestCommunityVisitorHoldsASetAlone(t *testing.T) {
	ctx := context.Background()
	for name, s := range drivers(t) {
		h := s.(Humans)
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, s)
			admitAs(t, h, tid, rbac.BizOwner)
			hum := admitAs(t, h, tid, rbac.Tester)
			if err := h.SetMemberRoles(ctx, tid, hum, []string{rbac.Tester, communityVisitor}, rbac.Tester, nil); !errors.Is(err, ErrBadRole) {
				t.Errorf("community_visitor next to tester: %v, want ErrBadRole", err)
			}
			if set, err := h.MemberRoles(ctx, hum, tid); err != nil || !reflect.DeepEqual(set, []string{rbac.Tester}) {
				t.Errorf("after the refusal: set %v %v, want [tester]", set, err)
			}
			if err := h.SetMemberRoles(ctx, tid, hum, []string{rbac.Tester, rbac.RegularUser}, rbac.Tester, nil); err != nil {
				t.Errorf("CONTROL: tester + regular_user: %v", err)
			}
			if err := h.SetMemberRoles(ctx, tid, hum, []string{communityVisitor}, "", nil); err != nil {
				t.Fatalf("community_visitor alone: %v", err)
			}
			a, err := (&rbac.Authorizer{Src: RBACSource{H: h}}).Access(ctx, hum, tid)
			if want := []string{rbac.DocsRead, rbac.NotesSend, rbac.TopicsRead}; err != nil || !reflect.DeepEqual(a.List(), want) {
				t.Errorf("community_visitor grants %v %v, want %v", a.List(), err, want)
			}
		})
	}
}

// specs/215 FR-01 (POSTGRES): rdb 0441 teaches the exclusive-role trigger the
// role, so raw SQL (the operator shell actions) cannot mix it either: 23514
// both ways on a member's set and on an invite's. CONTROLS: a member role joins
// each set, and demo_user and channel_guest are still refused.
func TestCommunityVisitorExclusiveTrigger(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	tid := newTenant(t, pg)
	admitAs(t, pg, tid, rbac.BizOwner)
	member, visitor := admitAs(t, pg, tid, rbac.Tester), admitAs(t, pg, tid, communityVisitor)
	add := func(hum, role string) error {
		return pg.inTenant(ctx, tid, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, `INSERT INTO tenant_member_roles (tenant_id, human_id, role_id) VALUES ($1, $2, $3)`, tid, hum, role)
			return err
		})
	}
	addInvite := func(first, second string) error {
		email := uid("cv-") + "@example.com"
		return pg.inTenant(ctx, tid, func(tx pgx.Tx) error {
			if _, err := tx.Exec(ctx, `INSERT INTO tenant_invites (tenant_id, email, role, invited_by, expires_at)
				VALUES ($1, $2, $3, 'operator', now() + interval '1 hour')`, tid, email, first); err != nil {
				return err
			}
			_, err := tx.Exec(ctx, `INSERT INTO tenant_invite_roles (tenant_id, email, role_id) VALUES ($1, $2, $3)`, tid, email, second)
			return err
		})
	}
	for _, c := range []struct {
		what    string
		err     error
		refused bool
	}{
		{"community_visitor onto a tester", add(member, communityVisitor), true},
		{"developer onto a community_visitor", add(visitor, rbac.Developer), true},
		{"invite tester + community_visitor", addInvite(rbac.Tester, communityVisitor), true},
		{"invite community_visitor + tester", addInvite(communityVisitor, rbac.Tester), true},
		{"demo_user onto a tester", add(member, rbac.DemoUser), true},
		{"channel_guest onto a tester", add(member, rbac.ChannelGuest), true},
		{"CONTROL: regular_user onto a tester", add(member, rbac.RegularUser), false},
		{"CONTROL: invite tester + developer", addInvite(rbac.Tester, rbac.Developer), false},
	} {
		if isExclusiveRoleViolation(c.err) != c.refused || (!c.refused && c.err != nil) {
			t.Errorf("%s: %v, want refused %v", c.what, c.err, c.refused)
		}
	}
}
