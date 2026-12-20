package store

import (
	"context"
	"errors"
	"regexp"
	"strings"
	"testing"
	"time"
)

// 010 T012/T013, FR-012: registration is idempotent on (provider, subject),
// admission is member | invite | bootstrap, a refusal writes nothing.
func TestHumansAdmitAndMembership(t *testing.T) {
	ctx := context.Background()
	now := time.Now().UTC()
	boot := AdmitPolicy{BootstrapOwner: true}
	for name, s := range drivers(t) {
		h := s.(Humans)
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, s)
			// Per-run addresses: a verified address links identities across
			// tenants (CLE-3451), so a fixed one would meet the previous run's
			// (disabled) human on a shared test database.
			tag := uid("")
			mail := func(local string) string { return local + "-" + tag + "@example.com" }
			alice := Identity{Provider: "google", Subject: uid("sub-"), Email: "Alice-" + tag + "@Example.com", Name: "FirstName LastName"}

			// No tenant: registered, not a member of anything.
			a, err := h.Admit(ctx, alice, "", AdmitPolicy{}, now)
			if err != nil || !regexp.MustCompile(`^HUM-[0-9]+$`).MatchString(a) {
				t.Fatalf("first callback: %q %v", a, err)
			}
			if again, err := h.Admit(ctx, alice, "", AdmitPolicy{}, now); err != nil || again != a {
				t.Fatalf("idempotent on provider+subject: %q vs %q %v", again, a, err)
			}
			if _, err := h.MemberRole(ctx, a, tid); !errors.Is(err, ErrNotFound) {
				t.Fatalf("registered is not a member: %v", err)
			}
			// Without bootstrap and without an invite: refused.
			if _, err := h.Admit(ctx, alice, tid, AdmitPolicy{}, now); !errors.Is(err, ErrNotAdmitted) {
				t.Fatalf("no bootstrap, no invite: %v", err)
			}
			// Bootstrap: first human on a zero-member tenant is owner.
			if got, err := h.Admit(ctx, alice, tid, boot, now); err != nil || got != a {
				t.Fatalf("bootstrap: %q %v", got, err)
			}
			if r, err := h.MemberRole(ctx, a, tid); err != nil || r != RoleTenantOwner {
				t.Fatalf("bootstrap role: %q %v", r, err)
			}

			// A second human, bootstrap on: refused (tenant has a member), and
			// the refusal writes nothing: a later admit mints a NEW id only then.
			bob := Identity{Provider: "facebook", Subject: uid("fb-"), Email: mail("bob")}
			if _, err := h.Admit(ctx, bob, tid, boot, now); !errors.Is(err, ErrNotAdmitted) {
				t.Fatalf("second human without invite: %v", err)
			}
			// Invite for another address does not admit bob; an expired one neither.
			if err := h.PutInvite(ctx, Invite{TenantID: tid, Email: mail("other"), InvitedBy: a, ExpiresAt: now.Add(time.Hour)}, now); err != nil {
				t.Fatal(err)
			}
			if err := h.PutInvite(ctx, Invite{TenantID: tid, Email: strings.ToUpper("bob-"+tag) + "@example.com", InvitedBy: a, ExpiresAt: now.Add(-time.Second)}, now); err != nil {
				t.Fatal(err)
			}
			if _, err := h.Admit(ctx, bob, tid, boot, now); !errors.Is(err, ErrNotAdmitted) {
				t.Fatalf("expired invite admitted: %v", err)
			}
			if err := h.PutInvite(ctx, Invite{TenantID: tid, Email: mail("bob"), InvitedBy: a, ExpiresAt: now.Add(time.Hour)}, now); err != nil {
				t.Fatal(err)
			}
			b, err := h.Admit(ctx, bob, tid, AdmitPolicy{}, now)
			if err != nil || b == a {
				t.Fatalf("invited bob: %q %v", b, err)
			}
			if r, _ := h.MemberRole(ctx, b, tid); r != RoleDefault {
				t.Fatalf("invite role: %q", r)
			}
			// a password identity for bob's VERIFIED address IS bob,
			// not a second human - so it is admitted as the member he already
			// is, and the spent invite is not touched. Before the fix this
			// minted a second, unlinked human and ended 403 not_allowed.
			bob2 := Identity{Provider: "password", Subject: mail("bob"), Email: mail("bob")}
			if got, err := h.Admit(ctx, bob2, tid, AdmitPolicy{}, now); err != nil || got != b {
				t.Fatalf("password identity for bob's address: %q %v, want %q", got, err, b)
			}
			// The invite is single use: a DIFFERENT person, whose address no
			// live invite names, is still refused (bootstrap is spent too).
			carol := Identity{Provider: "google", Subject: uid("sub-"), Email: mail("carol")}
			if _, err := h.Admit(ctx, carol, tid, boot, now); !errors.Is(err, ErrNotAdmitted) {
				t.Fatalf("uninvited third human: %v", err)
			}
			// Membership is per tenant.
			other := newTenant(t, s)
			if _, err := h.MemberRole(ctx, a, other); !errors.Is(err, ErrNotFound) {
				t.Fatalf("owner of %s is not a member of %s: %v", tid, other, err)
			}
			// Unknown tenant: refused; invite for it: ErrNotFound.
			if _, err := h.Admit(ctx, alice, "t-nosuch", boot, now); !errors.Is(err, ErrNotAdmitted) {
				t.Fatalf("unknown tenant: %v", err)
			}
			if err := h.PutInvite(ctx, Invite{TenantID: "t-nosuch", Email: "x@example.com", InvitedBy: AdmittedOperator, ExpiresAt: now.Add(time.Hour)}, now); !errors.Is(err, ErrNotFound) {
				t.Fatalf("invite to unknown tenant: %v", err)
			}
			// A disabled human has no role and cannot sign in.
			s.(interface{ disableHuman(string) }).disableHuman(b)
			if _, err := h.MemberRole(ctx, b, tid); !errors.Is(err, ErrNotFound) {
				t.Fatalf("disabled human still a member: %v", err)
			}
			if _, err := h.Admit(ctx, bob, "", AdmitPolicy{}, now); !errors.Is(err, ErrNotAdmitted) {
				t.Fatalf("disabled human signed in: %v", err)
			}
			// Unlink (Meta data deletion): the next callback is a new human. Idempotent.
			if err := h.UnlinkIdentity(ctx, "google", alice.Subject); err != nil {
				t.Fatal(err)
			}
			if err := h.UnlinkIdentity(ctx, "google", alice.Subject); err != nil {
				t.Fatal(err)
			}
			if n, err := h.Admit(ctx, alice, "", AdmitPolicy{}, now); err != nil || n == a {
				t.Fatalf("after unlink: %q (was %q) %v", n, a, err)
			}
			// Bad identities are refused before any write.
			if _, err := h.Admit(ctx, Identity{Provider: "Google", Subject: "x"}, "", AdmitPolicy{}, now); err == nil {
				t.Fatal("upper-case provider accepted")
			}
			if _, err := h.Admit(ctx, Identity{Provider: "google"}, "", AdmitPolicy{}, now); err == nil {
				t.Fatal("empty subject accepted")
			}
		})
	}
}

// Two concurrent first sign-ins of a fresh tenant: exactly one owner.
func TestHumansBootstrapIsSingleOwner(t *testing.T) {
	ctx := context.Background()
	for name, s := range drivers(t) {
		h := s.(Humans)
		t.Run(name, func(t *testing.T) {
			tid := newTenant(t, s)
			errs := make(chan error, 8)
			for i := 0; i < 8; i++ {
				go func() {
					_, err := h.Admit(ctx, Identity{Provider: "google", Subject: uid("c-")}, tid, AdmitPolicy{BootstrapOwner: true}, time.Now())
					errs <- err
				}()
			}
			ok := 0
			for i := 0; i < 8; i++ {
				if err := <-errs; err == nil {
					ok++
				} else if !errors.Is(err, ErrNotAdmitted) {
					t.Fatal(err)
				}
			}
			if ok != 1 {
				t.Fatalf("owners admitted by bootstrap = %d, want 1", ok)
			}
		})
	}
}

// 010 T044, rdb 0010: a human carries at most one avatar file_id (a sha256
// hex digest); anything else is refused, an unknown human is ErrNotFound.
func TestHumansAvatar(t *testing.T) {
	ctx := context.Background()
	fid := strings.Repeat("ab", 32)
	for name, s := range drivers(t) {
		h := s.(Humans)
		t.Run(name, func(t *testing.T) {
			hum, err := h.Admit(ctx, Identity{Provider: "google", Subject: uid("pic-")}, "", AdmitPolicy{}, time.Now().UTC())
			if err != nil {
				t.Fatal(err)
			}
			if got, err := h.Avatar(ctx, hum); err != nil || got != "" {
				t.Fatalf("new human has avatar %q %v", got, err)
			}
			for _, bad := range []string{"", "https://idp.example.com/p.png", strings.Repeat("AB", 32), fid + "0"} {
				if err := h.SetAvatar(ctx, hum, bad); err == nil {
					t.Fatalf("SetAvatar accepted %q", bad)
				}
			}
			if err := h.SetAvatar(ctx, hum, fid); err != nil {
				t.Fatal(err)
			}
			if got, err := h.Avatar(ctx, hum); err != nil || got != fid {
				t.Fatalf("avatar %q %v", got, err)
			}
			if err := h.SetAvatar(ctx, "HUM-999999999", fid); !errors.Is(err, ErrNotFound) {
				t.Fatalf("unknown human: %v", err)
			}
			if _, err := h.Avatar(ctx, "HUM-999999999"); !errors.Is(err, ErrNotFound) {
				t.Fatalf("unknown human avatar: %v", err)
			}

			// TenantAvatars (view-v1 §4.1): members of that tenant only, "" =
			// no picture; a non-member (hum) and another tenant's member never
			// appear, and a disabled human drops out.
			tid, other := newTenant(t, s), newTenant(t, s)
			boot := AdmitPolicy{BootstrapOwner: true}
			m1, err := h.Admit(ctx, Identity{Provider: "google", Subject: uid("pic-")}, tid, boot, time.Now().UTC())
			if err != nil {
				t.Fatal(err)
			}
			m2, err := h.Admit(ctx, Identity{Provider: "google", Subject: uid("pic-")}, other, boot, time.Now().UTC())
			if err != nil {
				t.Fatal(err)
			}
			if err := h.SetAvatar(ctx, m1, fid); err != nil {
				t.Fatal(err)
			}
			if got, err := h.TenantAvatars(ctx, tid); err != nil || len(got) != 1 || got[m1] != fid {
				t.Fatalf("tenant avatars %v %v", got, err)
			}
			if got, err := h.TenantAvatars(ctx, other); err != nil || len(got) != 1 || got[m2] != "" {
				t.Fatalf("other tenant avatars %v %v", got, err)
			}
			s.(interface{ disableHuman(string) }).disableHuman(m1)
			if got, err := h.TenantAvatars(ctx, tid); err != nil || len(got) != 0 {
				t.Fatalf("disabled human listed: %v %v", got, err)
			}
		})
	}
}

// t1 ccaee528, rdb 0150: an uploaded picture is shown and survives the IdP
// picture of a later sign-in; clearing it goes back to the last IdP picture.
// CONTROLS: a bad file_id is refused, an unknown human is ErrNotFound, a clear
// with nothing uploaded changes nothing, another human is untouched.
func TestHumansOwnAvatar(t *testing.T) {
	ctx := context.Background()
	idp, idp2, own := strings.Repeat("ab", 32), strings.Repeat("cd", 32), strings.Repeat("ef", 32)
	for name, s := range drivers(t) {
		h := s.(Humans)
		t.Run(name, func(t *testing.T) {
			hum, err := h.Admit(ctx, Identity{Provider: "google", Subject: uid("own-")}, "", AdmitPolicy{}, time.Now().UTC())
			if err != nil {
				t.Fatal(err)
			}
			other, err := h.Admit(ctx, Identity{Provider: "google", Subject: uid("own-")}, "", AdmitPolicy{}, time.Now().UTC())
			if err != nil {
				t.Fatal(err)
			}
			avatar := func(who, want, why string) {
				t.Helper()
				if got, err := h.Avatar(ctx, who); err != nil || got != want {
					t.Fatalf("%s: avatar %q %v, want %q", why, got, err, want)
				}
			}
			for _, bad := range []string{"https://idp.example.com/p.png", strings.Repeat("AB", 32)} {
				if err := h.SetOwnAvatar(ctx, hum, bad); err == nil {
					t.Fatalf("SetOwnAvatar accepted %q", bad)
				}
			}
			if err := h.SetOwnAvatar(ctx, "HUM-999999999", own); !errors.Is(err, ErrNotFound) {
				t.Fatalf("unknown human: %v", err)
			}
			if err := h.SetAvatar(ctx, hum, idp); err != nil {
				t.Fatal(err)
			}
			if err := h.SetAvatar(ctx, other, idp); err != nil {
				t.Fatal(err)
			}
			if err := h.SetOwnAvatar(ctx, hum, ""); err != nil {
				t.Fatal(err)
			}
			avatar(hum, idp, "clear with nothing uploaded")
			if err := h.SetOwnAvatar(ctx, hum, own); err != nil {
				t.Fatal(err)
			}
			avatar(hum, own, "upload")
			avatar(other, idp, "the other human")
			if err := h.SetAvatar(ctx, hum, idp2); err != nil {
				t.Fatal(err)
			}
			avatar(hum, own, "sign-in after the upload")
			if err := h.SetOwnAvatar(ctx, hum, ""); err != nil {
				t.Fatal(err)
			}
			avatar(hum, idp2, "clear")
			if err := h.SetAvatar(ctx, hum, idp); err != nil {
				t.Fatal(err)
			}
			avatar(hum, idp, "sign-in after the clear")
			// A human with no IdP picture: clearing an upload leaves none.
			if err := h.SetOwnAvatar(ctx, other, own); err != nil {
				t.Fatal(err)
			}
			nopic, err := h.Admit(ctx, Identity{Provider: "google", Subject: uid("own-")}, "", AdmitPolicy{}, time.Now().UTC())
			if err != nil {
				t.Fatal(err)
			}
			if err := h.SetOwnAvatar(ctx, nopic, own); err != nil {
				t.Fatal(err)
			}
			if err := h.SetOwnAvatar(ctx, nopic, ""); err != nil {
				t.Fatal(err)
			}
			avatar(nopic, "", "clear with no IdP picture")
			avatar(other, own, "the other human's own upload")
		})
	}
}

// (rdb 0017): a human's picked locale, and the lookup the native
// mails use to reach it from a (provider, subject) sign-in.
func TestHumansPreferredLocale(t *testing.T) {
	ctx := context.Background()
	for name, s := range drivers(t) {
		h := s.(Humans)
		t.Run(name, func(t *testing.T) {
			sub := uid("loc-")
			hum, err := h.Admit(ctx, Identity{Provider: "password", Subject: sub}, "", AdmitPolicy{}, time.Now().UTC())
			if err != nil {
				t.Fatal(err)
			}
			if got, err := h.PreferredLocale(ctx, hum); err != nil || got != "" {
				t.Fatalf("new human has locale %q %v", got, err)
			}
			for _, bad := range []string{"de", "FI", "fi-FI", " fi"} {
				if err := h.SetPreferredLocale(ctx, hum, bad); err == nil {
					t.Fatalf("SetPreferredLocale accepted %q", bad)
				}
			}
			if err := h.SetPreferredLocale(ctx, hum, "fi"); err != nil {
				t.Fatal(err)
			}
			if got, err := h.PreferredLocale(ctx, hum); err != nil || got != "fi" {
				t.Fatalf("locale %q %v", got, err)
			}
			if got, err := h.IdentityLocale(ctx, "password", sub); err != nil || got != "fi" {
				t.Fatalf("identity locale %q %v", got, err)
			}
			// CONTROL: another identity is not this human's.
			if got, err := h.IdentityLocale(ctx, "password", uid("nobody-")); err != nil || got != "" {
				t.Fatalf("unknown identity locale %q %v", got, err)
			}
			if err := h.SetPreferredLocale(ctx, hum, ""); err != nil {
				t.Fatal(err)
			}
			if got, _ := h.PreferredLocale(ctx, hum); got != "" {
				t.Fatalf("cleared locale %q", got)
			}
			if err := h.SetPreferredLocale(ctx, "HUM-999999999", "fi"); !errors.Is(err, ErrNotFound) {
				t.Fatalf("unknown human: %v", err)
			}
			if _, err := h.PreferredLocale(ctx, "HUM-999999999"); !errors.Is(err, ErrNotFound) {
				t.Fatalf("unknown human locale: %v", err)
			}
			if err := h.SetPreferredTheme(ctx, hum, "navy"); err == nil {
				t.Fatal("SetPreferredTheme accepted navy")
			}
			for _, id := range []string{"light", "light-orange", "light-red"} {
				if err := h.SetPreferredTheme(ctx, hum, id); err != nil {
					t.Fatal(id, err)
				}
				if got, err := h.PreferredTheme(ctx, hum); err != nil || got != id {
					t.Fatalf("theme %s got %q %v", id, got, err)
				}
			}
			if err := h.SetPreferredTheme(ctx, hum, ""); err != nil {
				t.Fatal(err)
			}
			if got, _ := h.PreferredTheme(ctx, hum); got != "" {
				t.Fatalf("cleared theme %q", got)
			}
			// SPL-976 submit_key (rdb 0062)
			if got, err := h.SubmitKey(ctx, hum); err != nil || got != "" {
				t.Fatalf("unset submit key %q %v", got, err)
			}
			if err := h.SetSubmitKey(ctx, hum, "shift-enter"); err == nil {
				t.Fatal("SetSubmitKey accepted shift-enter")
			}
			for _, id := range []string{"ctrl-enter", "enter", ""} {
				if err := h.SetSubmitKey(ctx, hum, id); err != nil {
					t.Fatal(id, err)
				}
				if got, err := h.SubmitKey(ctx, hum); err != nil || got != id {
					t.Fatalf("submit key %q got %q %v", id, got, err)
				}
			}
			if err := h.SetSubmitKey(ctx, "HUM-999999999", "enter"); !errors.Is(err, ErrNotFound) {
				t.Fatalf("unknown human submit key: %v", err)
			}
			// SPL-979 rail_order (rdb 0063)
			if got, err := h.RailOrder(ctx, hum); err != nil || got != nil {
				t.Fatalf("unset rail order %v %v", got, err)
			}
			if err := h.SetRailOrder(ctx, hum, []string{"dm", "dm", "issues", "topics", "flow", "events"}); err == nil {
				t.Fatal("SetRailOrder accepted a duplicate")
			}
			// SPL-983 (rdb 0064): the legacy six still store, and so do all seven
			if err := h.SetRailOrder(ctx, hum, []string{"events", "flow", "topics", "issues", "channels", "dm"}); err != nil {
				t.Fatal("legacy six", err)
			}
			if err := h.SetRailOrder(ctx, hum, []string{"archive", "flow", "topics", "issues", "channels", "dm"}); err == nil {
				t.Fatal("SetRailOrder accepted six without events")
			}
			rev := []string{"archive", "events", "flow", "topics", "issues", "channels", "dm"}
			if err := h.SetRailOrder(ctx, hum, rev); err != nil {
				t.Fatal(err)
			}
			if got, err := h.RailOrder(ctx, hum); err != nil || strings.Join(got, ",") != strings.Join(rev, ",") {
				t.Fatalf("rail order got %v %v", got, err)
			}
			// SPL-1990 (rdb 0198): the twelve with monitoring store; the eleven still do
			eleven := []string{"calendar", "boxes", "agents", "people", "archive", "events", "flow", "topics", "issues", "channels", "dm"}
			if err := h.SetRailOrder(ctx, hum, eleven); err != nil {
				t.Fatal("eleven", err)
			}
			twelve := append([]string{"monitoring"}, eleven...)
			if err := h.SetRailOrder(ctx, hum, twelve); err != nil {
				t.Fatal("twelve with monitoring", err)
			}
			if got, err := h.RailOrder(ctx, hum); err != nil || strings.Join(got, ",") != strings.Join(twelve, ",") {
				t.Fatalf("rail order with monitoring got %v %v", got, err)
			}
			if err := h.SetRailOrder(ctx, hum, append([]string{"monitoring"}, eleven[1:]...)); err == nil {
				t.Fatal("SetRailOrder accepted monitoring without calendar")
			}
			// SPL-2587 (rdb 0209): the thirteen with reporting store and read back; the
			// twelve above still does, and reporting without monitoring is refused
			thirteen := append([]string{"reporting"}, twelve...)
			if err := h.SetRailOrder(ctx, hum, thirteen); err != nil {
				t.Fatal("thirteen with reporting", err)
			}
			if got, err := h.RailOrder(ctx, hum); err != nil || strings.Join(got, ",") != strings.Join(thirteen, ",") {
				t.Fatalf("rail order with reporting got %v %v", got, err)
			}
			if err := h.SetRailOrder(ctx, hum, append([]string{"reporting"}, eleven...)); err == nil {
				t.Fatal("SetRailOrder accepted reporting without monitoring")
			}
			if err := h.SetRailOrder(ctx, hum, append([]string{"gauges"}, twelve...)); err == nil {
				t.Fatal("SetRailOrder accepted an unknown thirteenth tab")
			}
			// SPL-3223 (spec 155 B1, case C2; rdb 0224): the fourteen with notes store
			// and read back; notes without reporting and a 15th unknown id are refused
			fourteen := append([]string{"notes"}, thirteen...)
			if err := h.SetRailOrder(ctx, hum, fourteen); err != nil {
				t.Fatal("fourteen with notes", err)
			}
			if got, err := h.RailOrder(ctx, hum); err != nil || strings.Join(got, ",") != strings.Join(fourteen, ",") {
				t.Fatalf("rail order with notes got %v %v", got, err)
			}
			if err := h.SetRailOrder(ctx, hum, append([]string{"notes"}, twelve...)); err == nil {
				t.Fatal("SetRailOrder accepted notes without reporting")
			}
			if err := h.SetRailOrder(ctx, hum, append([]string{"gauges"}, fourteen...)); err == nil {
				t.Fatal("SetRailOrder accepted an unknown fifteenth tab")
			}
			// SPL-4382 (rdb 0268): the fifteen with expenses store and read back;
			// expenses without notes and a 16th unknown id are refused
			fifteen := append([]string{"expenses"}, fourteen...)
			if err := h.SetRailOrder(ctx, hum, fifteen); err != nil {
				t.Fatal("fifteen with expenses", err)
			}
			if got, err := h.RailOrder(ctx, hum); err != nil || strings.Join(got, ",") != strings.Join(fifteen, ",") {
				t.Fatalf("rail order with expenses got %v %v", got, err)
			}
			if err := h.SetRailOrder(ctx, hum, append([]string{"expenses"}, thirteen...)); err == nil {
				t.Fatal("SetRailOrder accepted expenses without notes")
			}
			if err := h.SetRailOrder(ctx, hum, append([]string{"gauges"}, fifteen...)); err == nil {
				t.Fatal("SetRailOrder accepted an unknown sixteenth tab")
			}
			if err := h.SetRailOrder(ctx, hum, nil); err != nil {
				t.Fatal(err)
			}
			if got, _ := h.RailOrder(ctx, hum); got != nil {
				t.Fatalf("cleared rail order %v", got)
			}
			if err := h.SetRailOrder(ctx, "HUM-999999999", rev); !errors.Is(err, ErrNotFound) {
				t.Fatalf("unknown human rail order: %v", err)
			}
			// topic c6994436 message_order / composer_position (rdb 0070)
			for key, vals := range map[string][]string{
				"message_order":     {"newest-last", "newest-first", ""},
				"composer_position": {"bottom", "top", ""},
				"issues_view":       {"status", "list", ""},       // SPL-1028, rdb 0072
				"close_buttons":     {"windows", "mac", ""},       // SPL-1133, rdb 0077
				"link_previews":     {"off", "on", ""},            // topic e1f8f797, rdb 0120
				"email_client":      {"outlook-web", "gmail", ""}, // SPL-1609, rdb 0193
				"phone_app":         {"viber", "whatsapp", ""},    // SPL-1609, rdb 0193
				"pane_arrangement":  {"stacked", "side", ""},      // SPL-8708, rdb 0408
			} {
				if got, err := h.ViewPref(ctx, hum, key); err != nil || got != "" {
					t.Fatalf("unset %s %q %v", key, got, err)
				}
				for _, v := range vals {
					if err := h.SetViewPref(ctx, hum, key, v); err != nil {
						t.Fatal(key, v, err)
					}
					if got, err := h.ViewPref(ctx, hum, key); err != nil || got != v {
						t.Fatalf("%s %q got %q %v", key, v, got, err)
					}
				}
				if err := h.SetViewPref(ctx, "HUM-999999999", key, vals[0]); !errors.Is(err, ErrNotFound) {
					t.Fatalf("unknown human %s: %v", key, err)
				}
			}
			// SPL-1132 issues_columns (rdb 0076): nil until sized, a copy out, {} / nil clear to SQL NULL
			if got, err := h.IssueColumns(ctx, hum); err != nil || got != nil {
				t.Fatalf("unset issues columns %v %v", got, err)
			}
			cols := map[string]int{"key": 96, "title": 420}
			if err := h.SetIssueColumns(ctx, hum, cols); err != nil {
				t.Fatal(err)
			}
			cols["key"] = 1
			if got, err := h.IssueColumns(ctx, hum); err != nil || len(got) != 2 || got["key"] != 96 || got["title"] != 420 {
				t.Fatalf("issues columns got %v %v", got, err)
			}
			for _, bad := range []map[string]int{{"epic": 100}, {"key": 1}, {"title": 5000}} {
				if err := h.SetIssueColumns(ctx, hum, bad); err == nil {
					t.Fatalf("SetIssueColumns accepted %v", bad)
				}
			}
			for _, clear := range []map[string]int{{}, nil} {
				if err := h.SetIssueColumns(ctx, hum, map[string]int{"status": 140}); err != nil {
					t.Fatal(err)
				}
				if err := h.SetIssueColumns(ctx, hum, clear); err != nil {
					t.Fatal(err)
				}
				if got, err := h.IssueColumns(ctx, hum); err != nil || got != nil {
					t.Fatalf("cleared (%v) issues columns %v %v", clear, got, err)
				}
			}
			if err := h.SetIssueColumns(ctx, "HUM-999999999", map[string]int{"key": 96}); !errors.Is(err, ErrNotFound) {
				t.Fatalf("unknown human issues columns: %v", err)
			}
			if _, err := h.IssueColumns(ctx, "HUM-999999999"); !errors.Is(err, ErrNotFound) {
				t.Fatalf("unknown human issues columns read: %v", err)
			}
			if err := h.SetViewPref(ctx, hum, "message_order", "bottom"); err == nil {
				t.Fatal("SetViewPref accepted another key's value")
			}
			if err := h.SetViewPref(ctx, hum, "submit_key = 'enter', display_name", "top"); err == nil {
				t.Fatal("SetViewPref accepted an unknown key (it names a column)")
			}
			if _, err := h.ViewPref(ctx, hum, "display_name"); err == nil {
				t.Fatal("ViewPref read a column that is not a view preference")
			}
			if err := h.SetViewPref(ctx, hum, "message_order", "newest-last"); err != nil {
				t.Fatal(err)
			}
			if got, _ := h.ViewPref(ctx, hum, "composer_position"); got != "" {
				t.Fatalf("message_order leaked into composer_position: %q", got)
			}
		})
	}
}

// (rdb 0038): a human's own "Debug pane" setting. It starts off,
// flips both ways, belongs to one human only, and an unknown human is ErrNotFound.
func TestHumansDiagnosticsEnabled(t *testing.T) {
	ctx := context.Background()
	for name, s := range drivers(t) {
		h := s.(Humans)
		t.Run(name, func(t *testing.T) {
			hum, err := h.Admit(ctx, Identity{Provider: "password", Subject: uid("diag-")}, "", AdmitPolicy{}, time.Now().UTC())
			if err != nil {
				t.Fatal(err)
			}
			other, err := h.Admit(ctx, Identity{Provider: "password", Subject: uid("diag-")}, "", AdmitPolicy{}, time.Now().UTC())
			if err != nil {
				t.Fatal(err)
			}
			if on, err := h.DiagnosticsEnabled(ctx, hum); err != nil || on {
				t.Fatalf("new human has the panel: %v %v", on, err)
			}
			if err := h.SetDiagnosticsEnabled(ctx, hum, true); err != nil {
				t.Fatal(err)
			}
			if on, err := h.DiagnosticsEnabled(ctx, hum); err != nil || !on {
				t.Fatalf("after tick: %v %v", on, err)
			}
			// CONTROL: the other human is untouched.
			if on, err := h.DiagnosticsEnabled(ctx, other); err != nil || on {
				t.Fatalf("tick leaked to another human: %v %v", on, err)
			}
			if err := h.SetDiagnosticsEnabled(ctx, hum, false); err != nil {
				t.Fatal(err)
			}
			if on, _ := h.DiagnosticsEnabled(ctx, hum); on {
				t.Fatal("untick did not stick")
			}
			if err := h.SetDiagnosticsEnabled(ctx, "HUM-999999999", true); !errors.Is(err, ErrNotFound) {
				t.Fatalf("unknown human: %v", err)
			}
			if _, err := h.DiagnosticsEnabled(ctx, "HUM-999999999"); !errors.Is(err, ErrNotFound) {
				t.Fatalf("unknown human read: %v", err)
			}
		})
	}
}

// a human's own display name. The IdP name seeds it at the first
// sign-in; a name set in Settings survives the next sign-in (which, before,
// replaced it with the IdP's), belongs to one human only, and an unknown
// human is ErrNotFound.
func TestHumansDisplayName(t *testing.T) {
	ctx := context.Background()
	for name, s := range drivers(t) {
		h := s.(Humans)
		t.Run(name, func(t *testing.T) {
			id := Identity{Provider: "google", Subject: uid("dn-"), Name: "Idp Name"}
			hum, err := h.Admit(ctx, id, "", AdmitPolicy{}, time.Now().UTC())
			if err != nil {
				t.Fatal(err)
			}
			other, err := h.Admit(ctx, Identity{Provider: "google", Subject: uid("dn-"), Name: "Other Idp"}, "", AdmitPolicy{}, time.Now().UTC())
			if err != nil {
				t.Fatal(err)
			}
			if got, err := h.DisplayName(ctx, hum); err != nil || got != "Idp Name" {
				t.Fatalf("seeded from the IdP: %q %v", got, err)
			}
			if err := h.SetDisplayName(ctx, hum, "Chosen Name"); err != nil {
				t.Fatal(err)
			}
			if got, _ := h.DisplayName(ctx, hum); got != "Chosen Name" {
				t.Fatalf("after set: %q", got)
			}
			// The next sign-in carries the IdP name again: it must not win.
			if again, err := h.Admit(ctx, id, "", AdmitPolicy{}, time.Now().UTC()); err != nil || again != hum {
				t.Fatalf("re-sign-in: %s %v", again, err)
			}
			if got, _ := h.DisplayName(ctx, hum); got != "Chosen Name" {
				t.Fatalf("a sign-in replaced the chosen name: %q", got)
			}
			// CONTROL: the other human keeps its own.
			if got, _ := h.DisplayName(ctx, other); got != "Other Idp" {
				t.Fatalf("set leaked to another human: %q", got)
			}
			if err := h.SetDisplayName(ctx, "HUM-999999999", "x"); !errors.Is(err, ErrNotFound) {
				t.Fatalf("unknown human: %v", err)
			}
			if _, err := h.DisplayName(ctx, "HUM-999999999"); !errors.Is(err, ErrNotFound) {
				t.Fatalf("unknown human read: %v", err)
			}
		})
	}
}
