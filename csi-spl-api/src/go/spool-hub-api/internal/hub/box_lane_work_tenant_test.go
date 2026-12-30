package hub_test

import (
	"context"
	"crypto/ed25519"
	"errors"
	"fmt"
	"net/http"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// downMemory and downPostgres fail the topic -> workspace lookup while down.
type downMemory struct {
	*store.Memory
	down *atomic.Bool
}

func (s downMemory) ListWorkspaces(ctx context.Context) ([]store.Workspace, error) {
	if s.down.Load() {
		return nil, errors.New("workspace list down")
	}
	return s.Memory.ListWorkspaces(ctx)
}

type downPostgres struct {
	*store.Postgres
	down *atomic.Bool
}

func (s downPostgres) ListWorkspaces(ctx context.Context) ([]store.Workspace, error) {
	if s.down.Load() {
		return nil, errors.New("workspace list down")
	}
	return s.Postgres.ListWorkspaces(ctx)
}

// Spec 199 2.4 (SPL-7152, row B1b part 1, rdb 0450): a lane put in the
// operator workspace stores the workspace whose topic it works on. RED
// CONTROLS: without putLane's stamp line the t1 step reads ""; without the
// stores' keep rule the "lookup down later" step reads "".
func TestLanePutStampsWorkTenant(t *testing.T) {
	down := &atomic.Bool{}
	_, key, _ := ed25519.GenerateKey(nil)
	r := newWSLanesRig(t, func(o *hub.Options) {
		o.WUIKey = key
		switch st := o.Store.(type) {
		case *store.Memory:
			o.Store = downMemory{st, down}
		case *store.Postgres:
			o.Store = downPostgres{st, down}
		}
	})
	check := func(step, tenant string, b *box, agent, topic, want string) {
		t.Helper()
		// The frame names a workspace of its own: ignored.
		if _, err := lanePut(t, b, fmt.Sprintf(`{"agent_id":%q,"agent_box":%q,"topic":%q,"issue_key":"SPL-7152","state":"live","work_tenant":"forged"}`,
			agent, b.id, topic)); err != nil {
			t.Fatalf("%s: %v", step, err)
		}
		ls, err := r.e.st.ListFleetLanes(context.Background(), tenant, "main", time.Now())
		if err != nil {
			t.Fatal(err)
		}
		got := "no row"
		for _, l := range ls {
			if l.AgentID == agent {
				got = l.WorkTenant
			}
		}
		if got != want {
			t.Errorf("%s: work tenant %q, want %q", step, got, want)
		}
	}

	down.Store(true)
	check("lookup down on the first put", r.op, r.opBox, "c-731", r.t1, "")
	down.Store(false)
	check("the next put", r.op, r.opBox, "c-731", r.t1, r.w1)
	check("moved to another topic", r.op, r.opBox, "c-731", r.t2, r.w2)
	check("moved to the operator's own topic", r.op, r.opBox, "c-731", r.opTopic, "")
	check("a topic nobody holds", r.op, r.opBox, "c-732", uid.New(), "")
	check("a put in another workspace", r.other, r.otherBox, "c-734", r.t1, "")

	if _, ok := r.e.st.(*store.Memory); ok { // on Postgres the tenants CHECK refuses such an id too
		if err := r.e.st.CreateTenant(context.Background(), store.Tenant{ID: "Bad_WS", RootPubKey: key.Public().(ed25519.PublicKey)}); err != nil {
			t.Fatal(err)
		}
		bad := uid.New()
		lobbyTopic(t, r.e, "Bad_WS", bad, "## No valid id")
		check("a workspace id the CHECK refuses", r.op, r.opBox, "c-733", bad, "")
	}

	// privTopic was never looked up, so no cache hides the failure: the row
	// is stamped through the store, then re-put while the lookup is down.
	if _, err := r.e.st.PutFleetLane(context.Background(), r.op, store.FleetLane{Fleet: "main", AgentID: "c-735", AgentBox: r.opBox.id,
		Topic: r.privTopic, IssueKey: "SPL-7152", State: "live", WorkTenant: r.w1}, r.opBox.id, time.Now()); err != nil {
		t.Fatal(err)
	}
	down.Store(true)
	check("lookup down later, same topic", r.op, r.opBox, "c-735", r.privTopic, r.w1)
	down.Store(false)

	// A pause between the read and the write makes putLane write twice.
	var once sync.Once
	r.e.srv.SetLanePutRace(func() {
		once.Do(func() {
			if code, out := call(t, r.e, r.w1, http.MethodPut, pausePath(r.t1), r.w1Admin, nil); code != http.StatusOK {
				t.Errorf("pause in the gap: %d %v", code, out)
			}
		})
	})
	check("written twice by a pause", r.op, r.opBox, "c-736", r.t1, r.w1)
	r.e.srv.SetLanePutRace(nil)
}
