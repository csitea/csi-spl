package store

import (
	"context"
	"errors"
	"slices"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// SPL-8295 (owner HUM-10 2026-12-17): the system tenant opens to sign-in by
// its admins only. A non-admin seat of it is no membership (memberRead, the
// memberships list) and is refused at admission; no invite and no bootstrap
// admits to it. On the memory store, and on Postgres when SPOOL_TEST_PG_DSN
// is set (rdb 0398 has cleared its suspension there).
//
//	go test ./internal/store -run SystemTenantAdmins -v

// ensureSystemTenant makes the system tenant on a store that lacks it (the
// memory store; Postgres has it from rdb 0191).
func ensureSystemTenant(t *testing.T, s Store) {
	t.Helper()
	if _, err := s.GetTenant(context.Background(), SystemTenant); err == nil {
		return
	}
	if err := s.CreateTenant(context.Background(), Tenant{ID: SystemTenant, RootPubKey: pubkey()}); err != nil {
		t.Fatal(err)
	}
}

// sysSeat signs a fresh human in to a workspace through an invite, then
// seats them on the system tenant with role as the operator does
// (do_spl_tenant_member_add): the human id and their sign-in identity.
func sysSeat(t *testing.T, s Store, role string, now time.Time) (string, Identity) {
	t.Helper()
	ctx := context.Background()
	h := s.(Humans)
	tid := newTenant(t, s)
	email := uid("sys-") + "@example.com"
	if err := h.PutInvite(ctx, Invite{TenantID: tid, Email: email, Role: rbac.Developer,
		InvitedBy: AdmittedOperator, ExpiresAt: now.Add(time.Hour)}, now); err != nil {
		t.Fatal(err)
	}
	id := Identity{Provider: "google", Subject: "s-" + email, Email: email}
	hum, err := h.Admit(ctx, id, tid, AdmitPolicy{}, now)
	if err != nil {
		t.Fatal(err)
	}
	got, _, err := s.(MemberProvisioner).ProvisionMember(ctx, ProvisionInput{Tenant: SystemTenant, Email: email,
		DisplayName: "FirstName LastName", Role: role}, now)
	if err != nil || got != hum {
		t.Fatalf("seat %s on system: %s %v, want %s", role, got, err, hum)
	}
	return hum, id
}

func inMemberships(t *testing.T, s Store, hum, tenant string) bool {
	t.Helper()
	ms, err := s.(MembershipLister).Memberships(context.Background(), hum)
	if err != nil {
		t.Fatal(err)
	}
	return slices.ContainsFunc(ms, func(m Membership) bool { return m.TenantID == tenant })
}

func TestSystemTenantAdminsOnly(t *testing.T) {
	ctx := context.Background()
	now := time.Now()
	for drv, s := range drivers(t) {
		t.Run(drv, func(t *testing.T) {
			ensureSystemTenant(t, s)
			h := s.(Humans)
			admin, adminID := sysSeat(t, s, rbac.Admin, now)
			dev, devID := sysSeat(t, s, rbac.Developer, now)

			if role, err := h.MemberRole(ctx, admin, SystemTenant); err != nil || role != rbac.Admin {
				t.Errorf("admin MemberRole = %q %v, want admin", role, err)
			}
			if !inMemberships(t, s, admin, SystemTenant) {
				t.Error("the admin's memberships miss system")
			}
			if _, err := h.Admit(ctx, adminID, SystemTenant, AdmitPolicy{}, now); err != nil {
				t.Errorf("admin sign-in to system: %v, want admitted", err)
			}

			// A developer seat is no membership, and its sign-in is refused.
			if _, err := h.MemberRole(ctx, dev, SystemTenant); !errors.Is(err, ErrNotFound) {
				t.Errorf("developer MemberRole: %v, want ErrNotFound", err)
			}
			if _, err := h.MemberRoles(ctx, dev, SystemTenant); !errors.Is(err, ErrNotFound) {
				t.Errorf("developer MemberRoles: %v, want ErrNotFound", err)
			}
			if inMemberships(t, s, dev, SystemTenant) {
				t.Error("the developer's memberships list system")
			}
			if _, err := h.Admit(ctx, devID, SystemTenant, AdmitPolicy{}, now); !errors.Is(err, ErrNotAdmitted) {
				t.Errorf("developer sign-in to system: %v, want ErrNotAdmitted", err)
			}

			// No invite (even an admin one) and no bootstrap admits a stranger.
			email := uid("sysinv-") + "@example.com"
			if err := h.PutInvite(ctx, Invite{TenantID: SystemTenant, Email: email, Role: rbac.Admin,
				InvitedBy: AdmittedOperator, ExpiresAt: now.Add(time.Hour)}, now); err != nil {
				t.Fatal(err)
			}
			stranger := Identity{Provider: "google", Subject: "s-" + email, Email: email}
			if _, err := h.Admit(ctx, stranger, SystemTenant, AdmitPolicy{BootstrapOwner: true}, now); !errors.Is(err, ErrNotAdmitted) {
				t.Errorf("invited stranger sign-in to system: %v, want ErrNotAdmitted", err)
			}

			// CONTROL: the same developer seat in an ordinary workspace is a membership.
			other := newTenant(t, s)
			if _, _, err := s.(MemberProvisioner).ProvisionMember(ctx, ProvisionInput{Tenant: other, Email: devID.Email,
				DisplayName: "FirstName LastName", Role: rbac.Developer}, now); err != nil {
				t.Fatal(err)
			}
			if role, err := h.MemberRole(ctx, dev, other); err != nil || role != rbac.Developer {
				t.Errorf("control: developer in %s = %q %v", other, role, err)
			}
		})
	}
}

func TestSystemTenantNotInSweeps(t *testing.T) {
	for drv, s := range drivers(t) {
		t.Run(drv, func(t *testing.T) {
			ensureSystemTenant(t, s)
			ids, err := s.(BlockerIssues).BlockerTenants(context.Background())
			if err != nil {
				t.Fatal(err)
			}
			if slices.Contains(ids, SystemTenant) {
				t.Errorf("BlockerTenants lists %s: the blocker and file retention sweeps would walk it", SystemTenant)
			}
		})
	}
}
