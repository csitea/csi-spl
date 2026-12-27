package store

import (
	"context"
	"errors"
	"maps"
	"reflect"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// Spec 203 row B3 (SPL-9508): the store half of the full workspace delete.
// Memory always, Postgres with a DSN. Synthetic ids and names only.
//
// The red controls stand in the tests as well: each one runs the same erase
// with one step taken out or done the naive way, in a transaction that is
// rolled back, and asserts that it goes wrong the way the spec says.

func wsdAct(tenant string) WorkspaceDeleteAct {
	return WorkspaceDeleteAct{Tenant: tenant, ActorTenant: "ops", ActorHum: "op@example.com", Env: "lde"}
}

// wsdPair is two workspaces, a solo member of A, a member of both, and rows
// of B and of nobody that name A.
type wsdPair struct {
	s                  Store
	a, b, solo, shared string
	soloNote           string
	keepNote, askNote  string // of shared: a link into A and B; added on an ask in A
	taskA, taskAB      string // instance tasks: for A alone, for A and B
	issueA, issueAB    int    // of B: linked to a topic of A alone, and of both
	now                time.Time
}

func (p *wsdPair) member(t *testing.T, tenant, email string) string {
	t.Helper()
	hum, _, err := p.s.(interface {
		ProvisionMember(context.Context, ProvisionInput, time.Time) (string, bool, error)
	}).ProvisionMember(context.Background(), ProvisionInput{Tenant: tenant, Email: email, DisplayName: "FirstName LastName",
		Role: "developer", OrderedBy: "HUM-1", OrderedVia: "test"}, p.now)
	if err != nil {
		t.Fatal(err)
	}
	return hum
}

func newWsdPair(t *testing.T, s Store) *wsdPair {
	t.Helper()
	ctx := context.Background()
	p := &wsdPair{s: s, now: time.Now().UTC().Truncate(time.Microsecond)}
	if pg, ok := s.(*Postgres); ok {
		p.a, p.b = seedTenantAll(t, pg).tenant, seedTenantAll(t, pg).tenant
	} else {
		p.a, p.b = newTenant(t, s), newTenant(t, s)
		for _, tn := range []string{p.a, p.b} {
			if err := s.(interface {
				SetTenantHost(context.Context, string, string, string, time.Time) error
			}).SetTenantHost(ctx, tn, "ready", "", p.now); err != nil {
				t.Fatal(err)
			}
		}
	}
	both := uid("both-") + "@example.com"
	p.solo, p.shared = p.member(t, p.a, uid("solo-")+"@example.com"), p.member(t, p.a, both)
	if again := p.member(t, p.b, both); again != p.shared {
		t.Fatalf("the shared member is %s in B, %s in A", again, p.shared)
	}
	p.seedRealm(t)
	p.seedRefs(t)
	p.now = time.Now().UTC().Truncate(time.Microsecond) // after seedTenantAll's own journal row
	return p
}

// seedRealm gives both people a profile whose primary workspace is A, and notes.
func (p *wsdPair) seedRealm(t *testing.T) {
	t.Helper()
	ctx := context.Background()
	notes := p.s.(Notes)
	link := func(ws string) NoteLink {
		return NoteLink{Kind: "topic", WorkspaceID: ws, Ref: uuid4(), Label: "Plan"}
	}
	for _, who := range []string{p.solo, p.shared} {
		if err := p.s.(Realm).PutRealmProfile(ctx, who, RealmProfile{TimeZone: "Europe/Helsinki", PrimaryWorkspaceID: p.a}, p.now); err != nil {
			t.Fatal(err)
		}
	}
	mk := func(who string, links ...NoteLink) string {
		n, err := notes.CreateNote(ctx, who, Note{Title: "Plan", Body: "text", Items: []NoteItem{{Text: "line"}}, Links: links}, p.now)
		if err != nil {
			t.Fatal(err)
		}
		return n.ID
	}
	p.soloNote, p.keepNote = mk(p.solo, link(p.a)), mk(p.shared, link(p.a), link(p.b))
	asked, err := notes.CreateNoteOnAsk(ctx, p.shared, NoteOnAsk{Title: "Asked", Agent: "c-004@box", AskMsgID: uuid4(), AskWorkspaceID: p.a}, p.now)
	if err != nil {
		t.Fatal(err)
	}
	p.askNote = asked.ID
}

// seedRefs writes the rows that name A and are not A's.
func (p *wsdPair) seedRefs(t *testing.T) {
	t.Helper()
	ctx := context.Background()
	task := func(targets ...string) string {
		x := (&taskFix{t0: p.now}).task()
		x.TenantID, x.Level, x.InstanceTenants = "", TaskLevelInstance, targets
		got, err := p.s.(ScheduledTaskStore).CreateTask(ctx, x)
		if err != nil {
			t.Fatal(err)
		}
		return got.TaskID
	}
	p.taskA, p.taskAB = task(p.a), task(p.a, p.b)
	is := p.s.(interface {
		CreateIssue(context.Context, Issue, time.Time) (Issue, error)
		LinkIssueOriginDiscussion(context.Context, string, int, string, string, string, time.Time) (bool, error)
	})
	issue := func(own string) int {
		i, err := is.CreateIssue(ctx, Issue{TenantID: p.b, Title: "seed", TaskID: own, Discussions: []string{own}, CreatedBy: "HUM-1"}, p.now)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := is.LinkIssueOriginDiscussion(ctx, p.b, i.Number, p.a, uuid4(), "HUM-1", p.now); err != nil {
			t.Fatal(err)
		}
		return i.Number
	}
	own := uuid4()
	p.issueA, p.issueAB = issue(own), issue(uuid4())
	// issueA keeps only its link into A.
	switch s := p.s.(type) {
	case *Memory:
		s.iss.links[p.b][p.issueA] = slices.DeleteFunc(s.iss.links[p.b][p.issueA], func(l IssueDiscussion) bool { return l.OriginTenant == "" })
	case *Postgres:
		p.seedRefsPG(t, s, own)
	}
}

func (p *wsdPair) seedRefsPG(t *testing.T, pg *Postgres, own string) {
	t.Helper()
	ctx := context.Background()
	// the export role's tests want the set to be theirs alone
	t.Cleanup(func() {
		if _, err := pg.pool.Exec(ctx, `DELETE FROM public_export_workspace WHERE workspace_id IN ($1, $2)`, p.a, p.b); err != nil {
			t.Error(err)
		}
	})
	for _, st := range []struct {
		sql  string
		args []any
	}{
		{`DELETE FROM issue_discussions WHERE tenant_id = $1 AND number = $2 AND task_id = $3::uuid`, []any{p.b, p.issueA, own}},
		{`INSERT INTO public_export_workspace (workspace_id) VALUES ($1), ($2)`, []any{p.a, p.b}},
		{`INSERT INTO release_notes (tenant_id, repo_slug, sha, committed_at, subject, state, issue_tenant, issue_keys)
			VALUES ($1, 'org/repo', $2, now(), 's', 'ok', $3, '{ABC-1}')`, []any{p.b, randSHA(), p.a}},
		{`INSERT INTO fleet_token_burn_events (box_tag, agent_id, vendor, minute_bucket, work_tenant)
			SELECT 'box-' || w, 'c-004', 'claude', date_trunc('minute', now()), w FROM unnest(ARRAY[$1, $2]) w`, []any{p.a, p.b}},
		{`INSERT INTO fleet_token_burn_daily (day_bucket, box_tag, agent_id, vendor, minutes, tokens_in, tokens_out, cache_read, cache_write, cost_micros, currency, is_metered, work_tenant)
			SELECT current_date, 'box-' || w, 'c-004', 'claude', 1, 1, 1, 0, 0, 0, 'EUR', false, w FROM unnest(ARRAY[$1, $2]) w`, []any{p.a, p.b}},
		{`INSERT INTO human_pending_emails (email, human_id, added_in, added_by) SELECT w || '-pending@example.com', $3, w, 'HUM-1' FROM unnest(ARRAY[$1, $2]) w`,
			[]any{p.a, p.b, p.shared}},
	} {
		if _, err := pg.asOperator2(ctx, st.sql, st.args...); err != nil {
			t.Fatalf("seed: %s: %v", st.sql, err)
		}
	}
	// the solo account's own rows go with it, so it has none of B
	for who, of := range map[string][]string{p.solo: {p.a}, p.shared: {p.a, p.b}} {
		tx := ownerTx(t, pg)
		if err := scope(ctx, tx, who, "", ""); err != nil {
			t.Fatal(err)
		}
		for _, sql := range []string{
			`INSERT INTO personal.hours_receipts (person_id, workspace_id, workspace_name, day, minutes, label, kind, period_start, period_end, approval_state, rev)
				SELECT $1, w, 'Workspace', '2026-09-07', 60, 'topic', 'work', '2026-09-07', '2026-09-13', 'open', 0 FROM unnest($2::text[]) w`,
			`INSERT INTO personal.receipt_due (person_id, workspace_id, reason) SELECT $1, w, 'removed' FROM unnest($2::text[]) w`,
		} {
			if _, err := tx.Exec(ctx, sql, who, of); err != nil {
				t.Fatalf("seed: %s: %v", sql, err)
			}
		}
		if err := tx.Commit(ctx); err != nil {
			t.Fatal(err)
		}
	}
}

func (p *wsdPair) deletes() WorkspaceDeletes { return p.s.(WorkspaceDeletes) }

func (p *wsdPair) inventory(t *testing.T, tenant string) WorkspaceInventory {
	t.Helper()
	inv, err := p.deletes().WorkspaceDeleteInventory(context.Background(), wsdAct(tenant))
	if err != nil {
		t.Fatal(err)
	}
	return inv
}

func (p *wsdPair) freeze(t *testing.T) {
	t.Helper()
	if _, err := p.deletes().FreezeWorkspace(context.Background(), wsdAct(p.a), p.now); err != nil {
		t.Fatal(err)
	}
}

func (p *wsdPair) erase(t *testing.T) WorkspaceDeletion {
	t.Helper()
	d, err := p.deletes().EraseWorkspace(context.Background(), wsdAct(p.a), p.now)
	if err != nil {
		t.Fatal(err)
	}
	return d
}

// hostRemoved is Phase 6: the deprovision has released the host.
func (p *wsdPair) hostRemoved(t *testing.T) {
	t.Helper()
	if err := p.s.(interface {
		SetTenantHost(context.Context, string, string, string, time.Time) error
	}).SetTenantHost(context.Background(), p.a, "removed", "", p.now); err != nil {
		t.Fatal(err)
	}
}

// above0 is the counts above 0 but for the names in skip.
func above0(m map[string]int64, skip ...string) map[string]int64 {
	out := maps.Clone(m)
	maps.DeleteFunc(out, func(k string, n int64) bool { return n == 0 || slices.Contains(skip, k) })
	return out
}

// TestWorkspaceDeleteInventory: the dry run counts every row that names the
// workspace, tells solo from shared accounts, and writes nothing.
func TestWorkspaceDeleteInventory(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			p := newWsdPair(t, s)
			inv := p.inventory(t, p.a)
			if !inv.Exists || !inv.SuspendedAt.IsZero() || inv.SoloAccounts < 1 || inv.SharedAccounts != 1 || inv.RoleRefs != 0 {
				t.Fatalf("inventory: %+v", inv)
			}
			for table, want := range map[string]int64{"tenants": 1, "scheduled_tasks.instance_tenants": 2, "issue_discussions.origin_tenant": 2,
				"personal.note_links": 2, "personal.profile.primary_workspace_id": 2, "personal.notes.ask_workspace_id": 1} {
				if inv.Counts[table] != want {
					t.Errorf("%s = %d, want %d", table, inv.Counts[table], want)
				}
			}
			if name == "postgres" {
				for table, want := range map[string]int64{"public_export_workspace.workspace_id": 1, "release_notes.issue_tenant": 1,
					"fleet_token_burn_events.work_tenant": 1,
					"fleet_token_burn_daily.work_tenant":  1, "human_pending_emails.added_in": 1, "personal.hours_receipts": 2, "personal.receipt_due": 2} {
					if inv.Counts[table] != want {
						t.Errorf("%s = %d, want %d", table, inv.Counts[table], want)
					}
				}
			}
			if again := p.inventory(t, p.a); !maps.Equal(again.Counts, inv.Counts) {
				t.Errorf("the inventory changed what it counts: %v, then %v", above0(inv.Counts), above0(again.Counts))
			}
			none := p.inventory(t, "t-none-"+uid("")[:8])
			if none.Exists || len(above0(none.Counts)) != 0 {
				t.Errorf("CONTROL: a workspace that is not there: %+v", none)
			}
		})
	}
}

// TestWorkspaceDeleteProtected: t1, csitea, system, the flagged operator and
// a configured workspace are refused by all four calls. Red control 5 (the
// guard bypassed): the case then sees a nil or another error.
func TestWorkspaceDeleteProtected(t *testing.T) {
	ctx := context.Background()
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			d, now := s.(WorkspaceDeletes), time.Now()
			calls := map[string]func(WorkspaceDeleteAct) error{
				"inventory": func(a WorkspaceDeleteAct) error { _, err := d.WorkspaceDeleteInventory(ctx, a); return err },
				"freeze":    func(a WorkspaceDeleteAct) error { _, err := d.FreezeWorkspace(ctx, a, now); return err },
				"erase":     func(a WorkspaceDeleteAct) error { _, err := d.EraseWorkspace(ctx, a, now); return err },
				"verify":    func(a WorkspaceDeleteAct) error { _, err := d.VerifyWorkspaceDelete(ctx, a, now); return err },
			}
			conf := newTenant(t, s)
			for call, do := range calls {
				// W2: any spelling of a protected id is that id
				for _, id := range []string{"t1", "csitea", "system", "T1", " t1 ", "CSITEA", " system "} {
					if err := do(wsdAct(id)); !errors.Is(err, ErrProtectedWorkspace) {
						t.Errorf("%s %q: %v, want ErrProtectedWorkspace", call, id, err)
					}
				}
				for _, spell := range [][2]string{{conf, conf}, {conf, " " + strings.ToUpper(conf)}, {strings.ToUpper(conf), conf}} {
					act := wsdAct(spell[1])
					act.Protected = []string{spell[0]}
					if err := do(act); !errors.Is(err, ErrProtectedWorkspace) {
						t.Errorf("%s of configured %q as %q: %v, want ErrProtectedWorkspace", call, spell[0], spell[1], err)
					}
				}
				// not protected, not canonical: refused before any query, never rewritten
				for _, id := range []string{" " + conf, conf + " ", strings.ToUpper(conf)} {
					if err := do(wsdAct(id)); !errors.Is(err, ErrWorkspaceIDNotCanonical) {
						t.Errorf("%s %q: %v, want ErrWorkspaceIDNotCanonical", call, id, err)
					}
				}
				if err := do(WorkspaceDeleteAct{Tenant: conf}); err == nil || errors.Is(err, ErrProtectedWorkspace) {
					t.Errorf("%s with no actor: %v, want a refusal", call, err)
				}
			}
			if _, err := d.WorkspaceDeleteInventory(ctx, wsdAct(conf)); err != nil {
				t.Errorf("CONTROL: the same workspace, not configured as protected: %v", err)
			}
			if _, err := s.GetTenant(ctx, conf); err != nil {
				t.Errorf("the refused workspace is gone: %v", err)
			}
		})
	}
	if err := wsdAct("ws-op").check("ws-op"); !errors.Is(err, ErrProtectedWorkspace) {
		t.Errorf("the flagged operator workspace: %v, want ErrProtectedWorkspace", err)
	}
	if err := wsdAct("WS-OP").check(" ws-op"); !errors.Is(err, ErrProtectedWorkspace) {
		t.Errorf("the flagged operator workspace, spelled otherwise: %v, want ErrProtectedWorkspace", err)
	}
	if err := wsdAct("ws-other").check("ws-op"); err != nil {
		t.Errorf("CONTROL: another workspace: %v", err)
	}
}

// TestWorkspaceDeleteAtomic: freeze, erase, verify, and the re-runs.
func TestWorkspaceDeleteAtomic(t *testing.T) {
	ctx := context.Background()
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			p := newWsdPair(t, s)
			d := p.deletes()
			if _, err := d.EraseWorkspace(ctx, wsdAct(p.a), p.now); !errors.Is(err, ErrWorkspaceNotFrozen) {
				t.Fatalf("erase before the freeze: %v, want ErrWorkspaceNotFrozen", err)
			}
			none := wsdAct("t-none-" + uid("")[:8])
			if _, err := d.FreezeWorkspace(ctx, none, p.now); !errors.Is(err, ErrNotFound) {
				t.Fatalf("freeze of no workspace: %v, want ErrNotFound", err)
			}
			if _, err := d.EraseWorkspace(ctx, none, p.now); !errors.Is(err, ErrNotFound) {
				t.Fatalf("erase of no workspace: %v, want ErrNotFound", err)
			}
			if _, err := d.VerifyWorkspaceDelete(ctx, none, p.now); !errors.Is(err, ErrNotFound) {
				t.Fatalf("verify of no workspace: %v, want ErrNotFound", err)
			}
			p.freeze(t)
			again, err := d.FreezeWorkspace(ctx, wsdAct(p.a), p.now.Add(time.Hour))
			if err != nil || !again.SuspendedAt.Equal(p.now) || len(again.RevokedBoxes)+again.RevokedTokens != 0 {
				t.Fatalf("freeze replay: %+v %v, want the first time and nothing more revoked", again, err)
			}
			before := p.inventory(t, p.a).Counts
			first := p.erase(t)
			if !maps.Equal(first.Before, before) || first.Status != DeletionInProgress ||
				!first.OffsiteScrubDueAt.Equal(p.now.AddDate(0, 0, DeleteScrubDays)) {
				t.Errorf("journal: %+v\nwant the frozen inventory %v", first, above0(before))
			}
			if _, err := s.GetTenant(ctx, p.a); !errors.Is(err, ErrNotFound) {
				t.Errorf("the workspace after the erase: %v, want ErrNotFound", err)
			}
			// the host stays until Phase 6, and only it
			if want := map[string]int64{"tenant_hosts": 1}; !maps.Equal(first.Leftover, want) {
				t.Errorf("leftover %v, want %v", first.Leftover, want)
			}
			if v, err := d.VerifyWorkspaceDelete(ctx, wsdAct(p.a), p.now); err != nil || v.Status != DeletionIncomplete {
				t.Errorf("verify before the host is removed: %+v %v, want incomplete", v, err)
			}
			p.hostRemoved(t)
			second := p.erase(t)
			if second.Status != DeletionInProgress || !second.FinishedAt.IsZero() {
				t.Errorf("the re-run: %s finished %v, want in_progress and not finished", second.Status, second.FinishedAt)
			}
			if second.ID != first.ID || !maps.Equal(second.Before, first.Before) {
				t.Errorf("the re-run opened another journal row: %s, then %s", first.ID, second.ID)
			}
			v, err := d.VerifyWorkspaceDelete(ctx, wsdAct(p.a), p.now.Add(time.Minute))
			if err != nil || v.ID != first.ID || v.Status != DeletionVerifiedZero || len(v.Leftover) != 0 || !v.FinishedAt.Equal(p.now.Add(time.Minute)) {
				t.Errorf("verify: %+v %v, want verified_zero", v, err)
			}
			trail, err := s.(OperatorWorkspaces).OperatorAuditOf(ctx, p.a, 10)
			if err != nil || len(trail) != 1 || trail[0].Action != AuditDeleteWorkspace {
				t.Errorf("operator audit: %+v %v, want one delete_workspace row", trail, err)
			}
			if err := s.CreateTenant(ctx, Tenant{ID: p.a, RootPubKey: pubkey()}); err != nil {
				t.Errorf("D8: with no paid billing the id is free again, got %v", err)
			}
		})
	}
}

// TestWorkspaceDeletePaidBilling is D8: the paid rows and one tombstone
// stay, the unpaid ones go, and the id is not given out again.
func TestWorkspaceDeletePaidBilling(t *testing.T) {
	ctx := context.Background()
	month := time.Date(2026, 9, 1, 0, 0, 0, 0, time.UTC)
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			p := newWsdPair(t, s)
			if err := s.(PricePlans).PutPricePlan(ctx, p.a, PrivateVMPlan()); err != nil {
				t.Fatal(err)
			}
			for _, m := range []time.Time{month, month.AddDate(0, -1, 0)} {
				if _, _, err := s.(Invoices).IssueInvoice(ctx, p.a, m, 1, 0, invoiceNow); err != nil {
					t.Fatal(err)
				}
			}
			if err := s.(Invoices).MarkInvoicePaid(ctx, p.a, month, invoiceNow); err != nil {
				t.Fatal(err)
			}
			// the second buyer never named a language, nor org and app codes (rdb 0016: both or neither)
			paid := []Checkout{p.seedCheckout(t, CheckoutPaid, "fi", "abc", "xyz"), p.seedCheckout(t, CheckoutPaid, "", "", "")}
			if c := paid[0]; c.Email == "" || c.Locale == "" || c.Org == "" || c.App == "" || len(c.RootPubKey) != 32 || c.ClaimHash == nil {
				t.Fatalf("CONTROL: the paid checkout before the erase: %+v, want every buyer value", c)
			}
			p.freeze(t)
			p.erase(t)
			p.hostRemoved(t)
			p.erase(t)
			v, err := p.deletes().VerifyWorkspaceDelete(ctx, wsdAct(p.a), p.now)
			if err != nil || v.Status != DeletionVerifiedZero {
				t.Fatalf("verify: %+v %v, want verified_zero", v, err)
			}
			if v.Retained["private_workspace_invoices"] != 1 || v.Retained["workspace_cancellations"] != 1 ||
				v.Retained["payment_checkouts"] != 2 {
				t.Errorf("retained %v, want the paid invoice, both paid checkouts and one tombstone", v.Retained)
			}
			for _, before := range paid {
				p.checkBlankCheckout(t, before)
			}
			if _, err := s.(Invoices).Invoice(ctx, p.a, month); err != nil {
				t.Errorf("the paid invoice: %v", err)
			}
			if _, err := s.(Invoices).Invoice(ctx, p.a, month.AddDate(0, -1, 0)); !errors.Is(err, ErrNotFound) {
				t.Errorf("the unpaid invoice: %v, want ErrNotFound", err)
			}
			if err := s.CreateTenant(ctx, Tenant{ID: p.a, RootPubKey: pubkey()}); err == nil {
				t.Error("the id of a workspace with paid billing was given out again")
			}
		})
	}
}

// checkBlankCheckout: of a kept paid checkout every buyer value is gone, every
// other one is as it was, and the hub still reads the row.
func (p *wsdPair) checkBlankCheckout(t *testing.T, before Checkout) {
	t.Helper()
	ctx, pay := context.Background(), p.s.(Payments)
	want := before
	want.Email, want.Locale, want.Org, want.App = "", "", "", ""
	want.RootPubKey, want.ClaimHash, want.MailClaimHash = nil, nil, nil
	if got, err := pay.GetCheckout(ctx, before.ID); err != nil || !reflect.DeepEqual(got, want) {
		t.Errorf("the paid checkout after the erase: %v\n got %+v\nwant %+v", err, got, want)
	}
	if pg, ok := p.s.(*Postgres); ok {
		var nulls int
		if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
			return tx.QueryRow(ctx, `SELECT num_nulls(email, buyer_locale, org, app, root_pubkey, claim_hash, mail_claim_hash, sealed_root_key)
				FROM payment_checkouts WHERE intent_id = $1`, before.ID).Scan(&nulls)
		}); err != nil || nulls != 8 {
			t.Errorf("the paid checkout after the erase: %d of the 8 buyer columns are NULL (%v)", nulls, err)
		}
	}
	for kind, want := range map[string]string{PayEventPaid: PayOutcomeAlreadyPaid, PayEventRefund: PayOutcomeRefund} {
		ev := PaymentEvent{Provider: "test", EventID: uid("ev-"), Kind: kind, CheckoutID: before.ID}
		if got, err := pay.ApplyPayment(ctx, ev, p.now); err != nil || got != want {
			t.Errorf("a late %s event on the blank checkout: %q %v, want %q", kind, got, err, want)
		}
	}
	if _, err := pay.ClaimCheckout(ctx, before.ID, make([]byte, 32), p.now, pubkey()); !errors.Is(err, ErrNotFound) {
		t.Errorf("a claim of the blank checkout: %v, want ErrNotFound", err)
	}
}

// seedCheckout writes a checkout of A with a buyer's email, claim hash and
// root key straight into the store, since HoldCheckout refuses a workspace
// that exists already, and answers it as the store reads it.
func (p *wsdPair) seedCheckout(t *testing.T, status, locale, org, app string) Checkout {
	t.Helper()
	ctx := context.Background()
	id, email, claim := uid("pi-wsd-"), uid("buyer-")+"@example.com", make([]byte, 32)
	switch st := p.s.(type) {
	case *Postgres:
		if _, err := st.asOperator2(ctx, `INSERT INTO payment_checkouts (intent_id, tenant_id, provider, amount_cents,
			currency, status, root_pubkey, paid_at, email, claim_hash, buyer_locale, org, app)
			VALUES ($1, $2, 'test', 100, 'EUR', $3, $4, $5, $6, $7, NULLIF($8, ''), NULLIF($9, ''), NULLIF($10, ''))`,
			id, p.a, status, []byte(pubkey()), p.now, email, claim, locale, org, app); err != nil {
			t.Fatal(err)
		}
	case *Memory:
		st.mu.Lock()
		st.pay.init()
		st.pay.checkouts[id] = &Checkout{ID: id, TenantID: p.a, Provider: "test", AmountCents: 100, Currency: "EUR", Status: status,
			Email: email, RootPubKey: pubkey(), ClaimHash: claim, CreatedAt: p.now, PaidAt: p.now, Locale: locale, Org: org, App: app}
		st.mu.Unlock()
	}
	c, err := p.s.(Payments).GetCheckout(ctx, id)
	if err != nil {
		t.Fatal(err)
	}
	return c
}

// TestWorkspaceDeleteUnpaidCheckouts: a workspace that never paid keeps none.
func TestWorkspaceDeleteUnpaidCheckouts(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			p := newWsdPair(t, s)
			c := p.seedCheckout(t, CheckoutCancelled, "fi", "abc", "xyz")
			p.freeze(t)
			d := p.erase(t)
			if _, err := s.(Payments).GetCheckout(context.Background(), c.ID); !errors.Is(err, ErrNotFound) || d.After["payment_checkouts"] != 0 {
				t.Errorf("the cancelled checkout: %v, %d left, want none", err, d.After["payment_checkouts"])
			}
		})
	}
}

// TestWorkspaceDeletePreservesSibling is red control 1 (W5): workspace B and
// the person in both keep everything; the solo account goes with its realm.
func TestWorkspaceDeletePreservesSibling(t *testing.T) {
	ctx := context.Background()
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			p := newWsdPair(t, s)
			before := p.inventory(t, p.b)
			p.freeze(t)
			p.erase(t)
			after := p.inventory(t, p.b)
			// issueA's link into A became one to B's own backlog; issueAB lost its own
			if name == "postgres" {
				after.Counts["issue_discussions"]++
			}
			if !maps.Equal(before.Counts, after.Counts) {
				for k, n := range before.Counts {
					if after.Counts[k] != n {
						t.Errorf("workspace B: %s %d, then %d", k, n, after.Counts[k])
					}
				}
			}
			p.checkPeople(t)
			p.checkRefs(t)
			if _, err := s.(Notes).NoteOf(ctx, p.shared, p.keepNote); err != nil {
				t.Errorf("the shared person's note: %v", err)
			}
		})
	}
}

func (p *wsdPair) checkPeople(t *testing.T) {
	t.Helper()
	ctx := context.Background()
	prefs := p.s.(interface {
		DisplayName(context.Context, string) (string, error)
	})
	if n, err := prefs.DisplayName(ctx, p.shared); err != nil || n == "" {
		t.Errorf("the shared account: %q %v, want kept", n, err)
	}
	if n, err := prefs.DisplayName(ctx, p.solo); err == nil && n != "" {
		t.Errorf("the solo account is still there")
	}
	if _, err := p.s.(Notes).NoteOf(ctx, p.solo, p.soloNote); !errors.Is(err, ErrNotFound) {
		t.Errorf("the solo account's note: %v, want ErrNotFound", err)
	}
	keep, err := p.s.(Notes).NoteOf(ctx, p.shared, p.keepNote)
	if err != nil || keep.Body != "text" || len(keep.Items) != 1 || len(keep.Links) != 1 || keep.Links[0].WorkspaceID != p.b {
		t.Errorf("the shared note: %+v %v, want its text, its line and its link into B", keep, err)
	}
	ask, err := p.s.(Notes).NoteOf(ctx, p.shared, p.askNote)
	if err != nil || ask.Title != "Asked" || ask.AskWorkspaceID+ask.AskMsgID+ask.AddedByAgent != "" {
		t.Errorf("the note of an ask in A: %+v %v, want it kept with no reference to A", ask, err)
	}
	prof, err := p.s.(Realm).RealmProfileOf(ctx, p.shared)
	if err != nil || prof.PrimaryWorkspaceID != "" || prof.TimeZone != "Europe/Helsinki" {
		t.Errorf("the shared profile: %+v %v, want its zone and no primary workspace", prof, err)
	}
}

func (p *wsdPair) checkRefs(t *testing.T) {
	t.Helper()
	ctx := context.Background()
	ts := p.s.(ScheduledTaskStore)
	if x, err := ts.GetTask(ctx, "", p.taskA); !errors.Is(err, ErrNotFound) {
		t.Errorf("the instance task for A alone: targets %v %v, want it gone (an empty list is every workspace)", x.InstanceTenants, err)
	}
	if x, err := ts.GetTask(ctx, "", p.taskAB); err != nil || !slices.Equal(x.InstanceTenants, []string{p.b}) {
		t.Errorf("the instance task for A and B: targets %v %v, want [B]", x.InstanceTenants, err)
	}
	ls, err := p.s.(interface {
		IssueDiscussionLinks(context.Context, string, []int) (map[int][]IssueDiscussion, error)
	}).IssueDiscussionLinks(ctx, p.b, []int{p.issueA, p.issueAB})
	if err != nil || len(ls[p.issueA]) != 1 || ls[p.issueA][0].TaskID != IssueDiscussionDefault(p.b) || ls[p.issueA][0].OriginTenant != "" {
		t.Errorf("B's issue linked to A alone: %+v %v, want its own backlog", ls[p.issueA], err)
	}
	if len(ls[p.issueAB]) != 1 || ls[p.issueAB][0].OriginTenant != "" {
		t.Errorf("B's issue linked to both: %+v, want its own topic alone", ls[p.issueAB])
	}
}

// TestWorkspaceDeleteAccounts: D10 asks for a membership row, not an active
// one. A member of A who is suspended in B keeps the account; one whose only
// membership is a suspended one in A loses it, with every login it has.
func TestWorkspaceDeleteAccounts(t *testing.T) {
	ctx := context.Background()
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			p := newWsdPair(t, s)
			inB, inA := uid("paused-b-")+"@example.com", uid("paused-a-")+"@example.com"
			kept, gone := p.member(t, p.a, inB), p.member(t, p.a, inA)
			p.member(t, p.b, inB)
			off := s.(interface {
				SetMemberDisabled(context.Context, string, string, bool, time.Time) error
			})
			if err := errors.Join(off.SetMemberDisabled(ctx, p.b, kept, true, p.now), off.SetMemberDisabled(ctx, p.a, gone, true, p.now)); err != nil {
				t.Fatal(err)
			}
			for _, hum := range []string{kept, gone} {
				p.addLogin(t, "google", hum)
				p.addLogin(t, "github", hum)
				if n := p.logins(t, hum); n < 2 {
					t.Fatalf("CONTROL: %d logins before the erase, want both", n)
				}
			}
			had := p.logins(t, kept)
			p.freeze(t)
			p.erase(t)
			names := s.(interface {
				DisplayName(context.Context, string) (string, error)
			})
			if n, err := names.DisplayName(ctx, kept); err != nil || n == "" || p.logins(t, kept) != had {
				t.Errorf("suspended in B: %q %v, %d logins, want the account and its %d", n, err, p.logins(t, kept), had)
			}
			if n, err := names.DisplayName(ctx, gone); (err == nil && n != "") || p.logins(t, gone) != 0 {
				t.Errorf("suspended in A, nowhere else: %q %v, %d logins, want none of it", n, err, p.logins(t, gone))
			}
		})
	}
}

// TestWorkspaceDeleteLoginAndUse: D10 on the rows no foreign key ties to
// humans, password_credentials (rdb 0009) and hub_use_minutes (rdb 0289). They
// go with a solo account; a member of two workspaces keeps both.
func TestWorkspaceDeleteLoginAndUse(t *testing.T) {
	ctx := context.Background()
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			p := newWsdPair(t, s)
			use, day := s.(UseMinutes), p.now.Format("2006-01-02")
			people := []string{p.solo, p.shared}
			for _, hum := range people {
				p.addPassword(t, hum)
				if _, err := use.RecordUseMinute(ctx, p.a, hum, p.now); err != nil {
					t.Fatal(err)
				}
			}
			check := func(when string, solo int64) {
				t.Helper()
				hub, err := use.HubUseMinutesOf(ctx, people, day, day)
				if err != nil || hub[p.solo] != solo || hub[p.shared] != 1 {
					t.Errorf("%s: hub minutes %v %v, want %d of the solo account and 1 of the shared one", when, hub, err, solo)
				}
				if ws, err := use.WorkspaceUseMinutes(ctx, p.a, day, day); err != nil || ws[p.solo] != solo || ws[p.shared] != solo {
					t.Errorf("%s: minutes in A %v %v, want %d of each account", when, ws, err, solo)
				}
				if a, b := p.passwords(t, p.solo), p.passwords(t, p.shared); a != solo || b != 1 {
					t.Errorf("%s: %d password login(s) of the solo account, %d of the shared one, want %d and 1", when, a, b, solo)
				}
			}
			check("CONTROL before the erase", 1)
			p.freeze(t)
			p.erase(t)
			check("after the erase", 0)
			p.hostRemoved(t)
			p.erase(t)
			check("after a second erase", 0)
		})
	}
}

// addPassword gives hum a password login, its subject made from the id.
func (p *wsdPair) addPassword(t *testing.T, hum string) {
	t.Helper()
	subject := strings.ToLower(hum) + "-pw@example.com"
	switch st := p.s.(type) {
	case *Postgres:
		wsdCredential(t, st, subject)
		wsdIdentity(t, st, "password", subject, hum, subject, true)
	case *Memory: // the store keeps no credentials, only the identity
		st.mu.Lock()
		defer st.mu.Unlock()
		st.hum.identities[[2]string{"password", subject}] = &memIdent{human: hum, email: subject, verified: true}
	}
}

func (p *wsdPair) passwords(t *testing.T, hum string) (n int64) {
	t.Helper()
	subject := strings.ToLower(hum) + "-pw@example.com"
	switch st := p.s.(type) {
	case *Postgres:
		n = wsdCredentials(t, st, subject)
	case *Memory:
		st.mu.Lock()
		defer st.mu.Unlock()
		if st.hum.identities[[2]string{"password", subject}] != nil {
			n = 1
		}
	}
	return n
}

// wsdCredential writes one password credential with a reset token.
func wsdCredential(t *testing.T, pg *Postgres, subject string) {
	t.Helper()
	ctx := context.Background()
	if _, err := pg.pool.Exec(ctx, `INSERT INTO password_credentials (subject, password_hash) VALUES ($1, '$argon2id$fixture')`, subject); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.pool.Exec(ctx, `INSERT INTO password_reset_tokens (token_hash, provider, subject, expires_at)
		VALUES (encode(sha256($1::text::bytea), 'hex'), 'password', $1, now())`, subject); err != nil {
		t.Fatal(err)
	}
}

// wsdCredentials counts subject's credential, and fails on a token without one.
func wsdCredentials(t *testing.T, pg *Postgres, subject string) (n int64) {
	t.Helper()
	var tokens int64
	if err := pg.pool.QueryRow(context.Background(), `SELECT (SELECT count(*) FROM password_credentials WHERE subject = $1),
		(SELECT count(*) FROM password_reset_tokens WHERE subject = $1)`, subject).Scan(&n, &tokens); err != nil {
		t.Fatal(err)
	}
	if tokens != n {
		t.Errorf("%d credential(s) with %d reset token(s), want the same", n, tokens)
	}
	return n
}

func wsdIdentity(t *testing.T, pg *Postgres, provider, subject, hum, email string, verified bool) {
	t.Helper()
	if _, err := pg.pool.Exec(context.Background(), `INSERT INTO human_identities (provider, subject, human_id, email, email_verified)
		VALUES ($1, $2, $3, $4, $5)`, provider, subject, hum, email, verified); err != nil {
		t.Fatal(err)
	}
}

// TestWorkspaceDeleteWhoseCredential: a credential goes when it is the solo
// account's, by its password identity or a verified address of it nobody
// else has; an address alone, unverified, takes nobody's login.
func TestWorkspaceDeleteWhoseCredential(t *testing.T) {
	pg := wsdPG(t)
	p := newWsdPair(t, pg)
	at := func(what string) string { return uid(what+"-") + "@example.com" }
	verified, claimed, theirs, both := at("verified"), at("claimed"), at("theirs"), at("both")
	for _, subject := range []string{verified, claimed, theirs, both} {
		wsdCredential(t, pg, subject)
		wsdIdentity(t, pg, "google", uid("sub-"), p.solo, subject, subject != claimed)
	}
	wsdIdentity(t, pg, "password", theirs, p.shared, theirs, true)
	wsdIdentity(t, pg, "github", uid("sub-"), p.shared, both, true)
	p.freeze(t)
	p.erase(t)
	for _, c := range []struct {
		what, subject string
		want          int64
	}{
		{"registered at the solo account's verified address, never used", verified, 0},
		{"at an address the solo account only claims", claimed, 1},
		{"the shared account's own", theirs, 1},
		{"at a verified address of both accounts", both, 1},
	} {
		if n := wsdCredentials(t, pg, c.subject); n != c.want {
			t.Errorf("the credential %s: %d left, want %d", c.what, n, c.want)
		}
	}
}

// addLogin ties one more sign-in identity to hum.
func (p *wsdPair) addLogin(t *testing.T, provider, hum string) {
	t.Helper()
	subject := uid("sub-")
	switch st := p.s.(type) {
	case *Postgres:
		if _, err := st.pool.Exec(context.Background(), `INSERT INTO human_identities (provider, subject, human_id, email)
			VALUES ($1, $2, $3, $2 || '@example.com')`, provider, subject, hum); err != nil {
			t.Fatal(err)
		}
	case *Memory:
		st.mu.Lock()
		defer st.mu.Unlock()
		st.hum.identities[[2]string{provider, subject}] = &memIdent{human: hum, email: subject + "@example.com"}
	}
}

func (p *wsdPair) logins(t *testing.T, hum string) (n int) {
	t.Helper()
	switch st := p.s.(type) {
	case *Postgres:
		if err := st.pool.QueryRow(context.Background(), `SELECT count(*) FROM human_identities WHERE human_id = $1`, hum).Scan(&n); err != nil {
			t.Fatal(err)
		}
	case *Memory:
		st.mu.Lock()
		defer st.mu.Unlock()
		for _, i := range st.hum.identities {
			if i.human == hum {
				n++
			}
		}
	}
	return n
}

// wsdWithout is the erase's steps less the ones named name.
func wsdWithout(name string) []wsDelStep {
	return slices.DeleteFunc(wsDelSteps(), func(s wsDelStep) bool { return s.name == name })
}

// wsdPlant runs steps for p.a in a transaction it rolls back, then look in it.
func wsdPlant(t *testing.T, pg *Postgres, p *wsdPair, steps []wsDelStep, look func(pgx.Tx) error) error {
	t.Helper()
	ctx := context.Background()
	return wsdRolledBack(ctx, t, pg, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT set_config('app.workspace_delete', 'on', true)`); err != nil {
			return err
		}
		if err := wsDelRows(ctx, tx, p.a, steps); err != nil {
			return err
		}
		return look(tx)
	})
}

// TestWorkspaceDeleteControls plants red controls 1 to 4 on Postgres, one
// at a time, each beside the same run with nothing planted.
func TestWorkspaceDeleteControls(t *testing.T) {
	pg := wsdPG(t)
	ctx := context.Background()
	p := newWsdPair(t, pg)
	p.freeze(t)
	count := func(tx pgx.Tx, sql string, args ...any) (n int64) {
		t.Helper()
		if err := tx.QueryRow(ctx, sql, args...).Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n
	}
	left := func(tx pgx.Tx) map[string]int64 {
		t.Helper()
		m, err := wsDelNumbers(ctx, tx, wsDelCountsSQL, p.a)
		if err != nil {
			t.Fatal(err)
		}
		return above0(m, "tenant_hosts")
	}
	wide := func(tx pgx.Tx) int64 {
		return count(tx, `SELECT count(*) FROM scheduled_tasks WHERE task_id = $1::uuid AND instance_tenants = '{}'`, p.taskA)
	}
	const ofB = `SELECT count(*) FROM messages WHERE tenant_id = $1`

	if err := wsdPlant(t, pg, p, wsDelSteps(), func(tx pgx.Tx) error {
		if m := left(tx); len(m) != 0 {
			t.Errorf("CONTROL, nothing planted: left %v", m)
		}
		if wide(tx) != 0 || count(tx, ofB, p.b) == 0 {
			t.Errorf("CONTROL, nothing planted: %d widened task(s), %d message(s) of B", wide(tx), count(tx, ofB, p.b))
		}
		return nil
	}); err != nil {
		t.Fatalf("CONTROL, nothing planted: %v", err)
	}

	// 1: a delete with no WHERE tenant_id = $1 reaches B
	noWhere := append(wsDelSteps(), wsDelStep{"messages", `DELETE FROM messages WHERE $1::text IS NOT NULL`})
	if err := wsdPlant(t, pg, p, noWhere, func(tx pgx.Tx) error {
		if n := count(tx, ofB, p.b); n != 0 {
			t.Errorf("red 1: B still has %d message(s): the sibling test cannot see this plant", n)
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	// 2: without the post-delete the document trigger's rows stay
	if err := wsdPlant(t, pg, p, wsdWithout("workspace_doc_gone"), func(tx pgx.Tx) error {
		if m := left(tx); len(m) != 1 || m["workspace_doc_gone"] == 0 {
			t.Errorf("red 2: left %v, want workspace_doc_gone alone", m)
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	// 3: without the pre-delete the root delete fails
	var pe *pgconn.PgError
	if err := wsdPlant(t, pg, p, wsdWithout("public_export_workspace"), func(pgx.Tx) error { return nil }); !errors.As(err, &pe) || pe.Code != "23503" {
		t.Errorf("red 3: %v, want 23503", err)
	}
	// 4: a bare array_remove widens the task to every workspace
	naive := append([]wsDelStep{{"scheduled_tasks", `UPDATE scheduled_tasks SET instance_tenants = array_remove(instance_tenants, $1) WHERE $1 = ANY (instance_tenants)`}},
		wsdWithout("scheduled_tasks")...)
	if err := wsdPlant(t, pg, p, naive, func(tx pgx.Tx) error {
		if wide(tx) != 1 {
			t.Error("red 4: the naive array_remove did not widen the task to '{}'")
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
}

// TestWorkspaceDeleteDocTree: an open and a restricted document 3 levels
// deep go in the one root delete, though workspace_doc_item's parent key is
// ON DELETE RESTRICT and the operator scope cannot read the restricted one.
func TestWorkspaceDeleteDocTree(t *testing.T) {
	pg := wsdPG(t)
	ctx := context.Background()
	p := newWsdPair(t, pg)
	asSolo := WithHuman(ctx, p.solo)
	open, _, err := pg.DocCreateIn(asSolo, p.a, "", "open", "", p.solo)
	if err != nil {
		t.Fatal(err)
	}
	locked, _, err := pg.DocCreateRestricted(asSolo, p.a, "", "locked", "", p.solo)
	if err != nil {
		t.Fatal(err)
	}
	for _, doc := range []string{open, locked} {
		if err := pg.inTenant(asSolo, p.a, func(tx pgx.Tx) error { return seedDocDepth3(ctx, tx, doc) }); err != nil {
			t.Fatal(err)
		}
	}
	p.freeze(t)
	d := p.erase(t)
	if d.Before["workspace_doc_item"] < 6 {
		t.Errorf("before: %d section(s) counted, want the 6 of both trees at least", d.Before["workspace_doc_item"])
	}
	if left := above0(d.Leftover, "tenant_hosts"); len(left) != 0 {
		t.Errorf("left %v", left)
	}
}

// seedDocDepth3 adds a child under doc's deepest section until it is 3 deep.
func seedDocDepth3(ctx context.Context, tx pgx.Tx, doc string) error {
	const deepest = `WITH RECURSIVE r AS (SELECT id, 1 AS d FROM workspace_doc_item WHERE doc_id = $1::uuid AND parent_id IS NULL
		UNION ALL SELECT c.id, r.d + 1 FROM workspace_doc_item c JOIN r ON c.parent_id = r.id) SELECT id::text, d FROM r ORDER BY d DESC LIMIT 1`
	for {
		var id string
		var depth int
		if err := tx.QueryRow(ctx, deepest, doc).Scan(&id, &depth); err != nil {
			return err
		}
		if depth >= 3 {
			return nil
		}
		if _, err := tx.Exec(ctx, `INSERT INTO workspace_doc_item (tenant_id, doc_id, parent_id, ord)
			SELECT tenant_id, doc_id, id, 1 FROM workspace_doc_item WHERE id = $1::uuid`, id); err != nil {
			return err
		}
	}
}

// TestWorkspaceDeleteRoleRefs is N5: a role of A in use in B stops the erase.
func TestWorkspaceDeleteRoleRefs(t *testing.T) {
	pg := wsdPG(t)
	ctx := context.Background()
	p := newWsdPair(t, pg)
	role := "r" + strings.ReplaceAll(uid(""), "-", "")[:8]
	for _, st := range []struct {
		sql  string
		args []any
	}{
		{`INSERT INTO rbac_roles (role_id, tenant_id, description) VALUES ($1, $2, 'custom')`, []any{role, p.a}},
		{`INSERT INTO tenant_member_roles (tenant_id, human_id, role_id, granted_by) VALUES ($1, $2, $3, 'HUM-1')`, []any{p.b, p.shared, role}},
	} {
		if _, err := pg.asOperator2(ctx, st.sql, st.args...); err != nil {
			t.Fatalf("%s: %v", st.sql, err)
		}
	}
	p.freeze(t)
	if n := p.inventory(t, p.a).RoleRefs; n != 1 {
		t.Errorf("inventory role refs %d, want 1", n)
	}
	if _, err := pg.EraseWorkspace(ctx, wsdAct(p.a), p.now); !errors.Is(err, ErrWorkspaceRolesShared) {
		t.Fatalf("erase: %v, want ErrWorkspaceRolesShared", err)
	}
	if _, err := pg.asOperator2(ctx, `DELETE FROM tenant_member_roles WHERE tenant_id = $1 AND role_id = $2`, p.b, role); err != nil {
		t.Fatal(err)
	}
	p.erase(t) // CONTROL: with the grant gone the erase goes through
}

// TestWorkspaceDeleteRuntimeLogin runs the whole delete as the hub's own
// login, so a grant it lacks shows here and not on dev.
func TestWorkspaceDeleteRuntimeLogin(t *testing.T) {
	p := newWsdPair(t, wsdPG(t))
	conn, _ := runtimeSession(t)
	rt, err := OpenPostgres(context.Background(), conn.Config().ConnString())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(rt.Close)
	p.s = rt
	p.freeze(t)
	p.erase(t)
	p.hostRemoved(t)
	p.erase(t)
	if v, err := rt.VerifyWorkspaceDelete(context.Background(), wsdAct(p.a), p.now); err != nil || v.Status != DeletionVerifiedZero {
		t.Fatalf("verify as the runtime login: %+v %v, want verified_zero", v, err)
	}
}

// TestWorkspaceDeleteRealmDoors: both doors refuse every scope but theirs.
func TestWorkspaceDeleteRealmDoors(t *testing.T) {
	pg := wsdPG(t)
	ctx := context.Background()
	for _, c := range []struct{ name, set, call, code string }{
		{"counts with no scope", `SELECT set_config('app.rls_scope', '', true)`, `SELECT count(*) FROM personal.workspace_ref_counts('ws-x')`, "42501"},
		{"erase with no scope", `SELECT set_config('app.rls_scope', '', true), set_config('app.workspace_delete', 'on', true)`, `SELECT count(*) FROM personal.erase_workspace_refs('ws-x')`, "42501"},
		{"erase outside a workspace delete", `SELECT 1`, `SELECT count(*) FROM personal.erase_workspace_refs('ws-x')`, "42501"},
		{"CONTROL erase in one", `SELECT set_config('app.workspace_delete', 'on', true)`, `SELECT count(*) FROM personal.erase_workspace_refs('ws-x')`, ""},
	} {
		err := wsdRolledBack(ctx, t, pg, func(tx pgx.Tx) error {
			if _, err := tx.Exec(ctx, c.set); err != nil {
				return err
			}
			_, err := tx.Exec(ctx, c.call)
			return err
		})
		var pe *pgconn.PgError
		code := ""
		if errors.As(err, &pe) {
			code = pe.Code
		}
		if code != c.code || (c.code == "" && err != nil) {
			t.Errorf("%s: %v, want %q", c.name, err, c.code)
		}
	}
}

// TestWorkspaceDeleteLock: while one call on the workspace runs, another
// waits (spec 203 3.3 item 6). CONTROL: another workspace's call does not.
func TestWorkspaceDeleteLock(t *testing.T) {
	pg := wsdPG(t)
	a, b := newTenant(t, pg), newTenant(t, pg)
	short := func(tenant string) error {
		ctx, stop := context.WithTimeout(context.Background(), 2*time.Second)
		defer stop()
		_, err := pg.WorkspaceDeleteInventory(ctx, wsdAct(tenant))
		return err
	}
	if err := pg.wsDelTx(context.Background(), wsdAct(a), func(pgx.Tx) error {
		if err := short(a); !errors.Is(err, context.DeadlineExceeded) {
			t.Errorf("a second call on the same workspace: %v, want it to wait", err)
		}
		if err := short(b); err != nil {
			t.Errorf("CONTROL: a call on another workspace: %v", err)
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if err := short(a); err != nil {
		t.Errorf("after the first call ended: %v", err)
	}
}
