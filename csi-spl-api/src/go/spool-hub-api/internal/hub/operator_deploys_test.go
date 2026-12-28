package hub_test

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/rs/zerolog"
)

// Spec 143 T025 + T027 (SPL-2788): POST /v1/operator/deploys and the
// 2-minute reconcile check. On Postgres (hub-pg.tst.sh) the real store
// writes rdb 0202 estate_deploys; on the memory store deployRecorder stands
// in, since only the Postgres store keeps the deploy record.

type deployRecorder struct {
	*store.Memory
	mu   sync.Mutex
	rows []store.EstateDeploy
	n    int
	// readErr fails LatestEstateDeploy on a live context (a real read
	// failure); a context that ended fails it as Postgres does.
	readErr error
}

func (d *deployRecorder) add(r store.EstateDeploy, now time.Time) store.EstateDeploy {
	d.n++
	r.DeployID, r.DeployedAt = hex.EncodeToString([]byte{byte(d.n)}), now.Add(time.Duration(d.n)*time.Microsecond)
	d.rows = append(d.rows, r)
	return r
}

func (d *deployRecorder) PutEstateDeploy(_ context.Context, r store.EstateDeploy) (store.EstateDeploy, bool, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	for _, x := range d.rows {
		if r.WorkflowRunID != "" && x.Source == "ci" && x.Env == r.Env && x.Component == r.Component &&
			x.CommitSHA == r.CommitSHA && x.Status == r.Status && x.WorkflowRunID == r.WorkflowRunID {
			return x, false, nil
		}
	}
	r.Source = "ci"
	return d.add(r, time.Now()), true, nil
}

func (d *deployRecorder) latest(tenant, env, component string) (store.EstateDeploy, bool) {
	var best store.EstateDeploy
	ok := false
	for _, x := range d.rows {
		if x.TenantID == tenant && x.Env == env && x.Component == component && x.Status == "success" && (!ok || x.DeployedAt.After(best.DeployedAt)) {
			best, ok = x, true
		}
	}
	return best, ok
}

func (d *deployRecorder) LatestEstateDeploy(ctx context.Context, tenant, env, component string) (store.EstateDeploy, bool, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if err := ctx.Err(); err != nil {
		return store.EstateDeploy{}, false, err
	}
	if d.readErr != nil {
		return store.EstateDeploy{}, false, d.readErr
	}
	r, ok := d.latest(tenant, env, component)
	return r, ok, nil
}

func (d *deployRecorder) FillEstateDeploy(_ context.Context, tenant, env, component, version, sha string) (bool, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if r, ok := d.latest(tenant, env, component); ok && r.CommitSHA == sha {
		return false, nil
	}
	d.add(store.EstateDeploy{TenantID: tenant, Env: env, Component: component, Version: version, CommitSHA: sha, Status: "success",
		Source: "reconcile", WorkflowRunID: store.EstateDeployReconcileRun, DeployedBy: store.EstateDeployReconcileBy}, time.Now())
	return true, nil
}

type deployClock struct {
	mu  sync.Mutex
	now time.Time
}

func (c *deployClock) Now() time.Time { c.mu.Lock(); defer c.mu.Unlock(); return c.now }
func (c *deployClock) add(d time.Duration) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.now = c.now.Add(d)
}

// deployEnv: ed is the deploy record the hub writes (the recorder on the
// memory store, the Postgres store itself under SPOOL_TEST_PG_DSN).
func deployEnv(t *testing.T) (*env, string, store.EstateDeploys, *deployClock) {
	t.Helper()
	tid := presetTenant()
	e, _, ed, clk := deployEnvOf(t, tid)
	createTenant(t, e, tid)
	registerRepo(t, e, tid, repoOf(tid, "main"), true)
	return e, tid, ed, clk
}

// deployEnvNoOperator is deployEnv on a hub with no operator workspace.
func deployEnvNoOperator(t *testing.T) (*env, string, store.EstateDeploys, *deployClock) {
	t.Helper()
	return deployEnvOf(t, "")
}

func deployEnvOf(t *testing.T, operator string, opts ...func(*hub.Options)) (*env, string, store.EstateDeploys, *deployClock) {
	t.Helper()
	clk := &deployClock{now: time.Now()}
	var ed store.EstateDeploys
	e := rbacEnv(t, func(o *hub.Options) {
		o.OperatorTenant = operator
		if m, ok := o.Store.(*store.Memory); ok {
			o.Store = &deployRecorder{Memory: m}
		}
		ed, _ = o.Store.(store.EstateDeploys)
		o.Env = "dev"
		o.Now = clk.Now
		o.OperatorEmails = []string{operatorSA}
		o.OperatorAudience = "https://api.dev.example"
		o.OperatorVerify = func(_ context.Context, token, _ string) (string, error) {
			switch token {
			case "good":
				return operatorSA, nil
			case "stranger":
				return "someone@example.com", nil
			}
			return "", errors.New("token rejected")
		}
		for _, f := range opts {
			f(o)
		}
	})
	return e, operator, ed, clk
}

func randSHA(t *testing.T) string {
	t.Helper()
	b := make([]byte, 20)
	if _, err := rand.Read(b); err != nil {
		t.Fatal(err)
	}
	return hex.EncodeToString(b)
}

// TestOperatorDeploysIngest (T025 GATE): the env's operator SA reports a
// deploy and the row is stored (source ci, the tag as sent);
// the same run's re-post returns that row, stored=false. RED CONTROL: no
// token is 401, a stranger's token 403, an unknown env or a short sha 400,
// and none of them writes a row.
func TestOperatorDeploysIngest(t *testing.T) {
	e, tid, ed, _ := deployEnv(t)
	sha := randSHA(t)
	body := map[string]any{"env": "dev", "component": "hub", "version": "3.2.5", "commit_sha": sha, "workflow_run_id": "185623910"}
	for _, c := range []struct {
		name, token string
		body        map[string]any
		want        int
	}{
		{"no token", "", body, http.StatusUnauthorized},
		{"bad token", "forged", body, http.StatusUnauthorized},
		{"stranger", "stranger", body, http.StatusForbidden},
		{"unknown env", "good", map[string]any{"env": "stg", "component": "hub", "version": "3.2.5", "commit_sha": sha}, http.StatusBadRequest},
		{"short sha", "good", map[string]any{"env": "dev", "component": "hub", "version": "3.2.5", "commit_sha": sha[:7]}, http.StatusBadRequest},
		{"unknown field", "good", map[string]any{"env": "dev", "component": "hub", "version": "3.2.5", "commit_sha": sha, "x": 1}, http.StatusBadRequest},
	} {
		if code, out := opCall(t, e, tid, http.MethodPost, "/v1/operator/deploys", c.token, c.body); code != c.want {
			t.Errorf("RED CONTROL %s: %d %v, want %d", c.name, code, out, c.want)
		}
	}
	if r, ok, _ := ed.LatestEstateDeploy(context.Background(), tid, "dev", "hub"); ok && r.CommitSHA == sha {
		t.Fatalf("a refused request wrote a row: %+v", r)
	}
	code, out := opCall(t, e, tid, http.MethodPost, "/v1/operator/deploys", "good", body)
	row, _ := out["deploy"].(map[string]any)
	if code != http.StatusOK || out["stored"] != true || row["commit_sha"] != sha || row["version"] != "3.2.5" ||
		row["source"] != "ci" || row["status"] != "success" || row["deployed_by"] != operatorSA {
		t.Fatalf("GATE: the operator's report: %d %v", code, out)
	}
	r, ok, err := ed.LatestEstateDeploy(context.Background(), tid, "dev", "hub")
	if err != nil || !ok || r.CommitSHA != sha || r.DeployID != row["deploy_id"] {
		t.Fatalf("GATE: the stored row: %+v %v %v", r, ok, err)
	}
	code, again := opCall(t, e, tid, http.MethodPost, "/v1/operator/deploys", "good", body)
	if row2, _ := again["deploy"].(map[string]any); code != http.StatusOK || again["stored"] != false || row2["deploy_id"] != row["deploy_id"] {
		t.Fatalf("the same run's re-post: %d %v, want stored=false and deploy_id %v", code, again, row["deploy_id"])
	}
}

// TestOperatorDeploysPackage (SPL-9763 GATE): a WUI deploy carries the size of
// its package and the stored row gives it back; a deploy without one has none.
// RED CONTROL: a part missing, a zero, or a package on a hub deploy is 400 and
// writes nothing.
func TestOperatorDeploysPackage(t *testing.T) {
	e, tid, ed, _ := deployEnv(t)
	post := func(component, sha string, pkg map[string]any) (int, map[string]any) {
		body := map[string]any{"env": "dev", "component": component, "version": "v2.0.8-c5", "commit_sha": sha}
		if pkg != nil {
			body["package"] = pkg
		}
		return opCall(t, e, tid, http.MethodPost, "/v1/operator/deploys", "good", body)
	}
	good := map[string]any{"files": 4211, "kb": 98765, "first_gzip_kb": 153.2, "home_gzip_kb": 347.1}
	for name, c := range map[string]struct {
		component string
		pkg       map[string]any
	}{
		"a part missing":   {"wui", map[string]any{"files": 4211, "kb": 98765, "first_gzip_kb": 153.2}},
		"zero files":       {"wui", map[string]any{"files": 0, "kb": 98765, "first_gzip_kb": 153.2, "home_gzip_kb": 347.1}},
		"on a hub deploy":  {"hub", good},
		"an unknown field": {"wui", map[string]any{"files": 1, "kb": 1, "first_gzip_kb": 1, "home_gzip_kb": 1, "x": 1}},
	} {
		if code, out := post(c.component, randSHA(t), c.pkg); code != http.StatusBadRequest {
			t.Errorf("RED CONTROL %s: %d %v, want 400", name, code, out)
		}
	}
	if r, ok, _ := ed.LatestEstateDeploy(context.Background(), tid, "dev", "wui"); ok {
		t.Fatalf("a refused package wrote a row: %+v", r)
	}
	sha := randSHA(t)
	if code, out := post("wui", sha, good); code != http.StatusOK {
		t.Fatalf("GATE: %d %v", code, out)
	}
	want := store.DeployPackage{Files: 4211, KB: 98765, FirstGzipKB: 153.2, HomeGzipKB: 347.1}
	if r, ok, err := ed.LatestEstateDeploy(context.Background(), tid, "dev", "wui"); err != nil || !ok || r.CommitSHA != sha || r.Package == nil || *r.Package != want {
		t.Fatalf("GATE: the stored package: %+v %v %v", r.Package, ok, err)
	}
	if code, out := post("wui", randSHA(t), nil); code != http.StatusOK || out["deploy"].(map[string]any)["package"] != nil {
		t.Fatalf("a deploy without a package: %d %v", code, out)
	}
}

// TestOperatorDeploysOtherEnv (SPL-2848 GATE): the hub keeps the estate's
// deploys, so the dev hub stores a prd deploy the workflow reports to it
// (and the prd hub a dev one). RED CONTROL: before SPL-2848 the hub answered
// 400 wrong_env, so the other env's count stayed 0 ("Deploys 0 on dev" on
// the prd Reporting page). The reconcile check still fills only its own env.
func TestOperatorDeploysOtherEnv(t *testing.T) {
	e, tid, ed, clk := deployEnv(t)
	ctx := context.Background()
	sha := randSHA(t)
	body := map[string]any{"env": "prd", "component": "wui", "version": "3.2.6", "commit_sha": sha, "workflow_run_id": "185623911"}
	code, out := opCall(t, e, tid, http.MethodPost, "/v1/operator/deploys", "good", body)
	if row, _ := out["deploy"].(map[string]any); code != http.StatusOK || out["stored"] != true || row["env"] != "prd" || row["source"] != "ci" {
		t.Fatalf("RED CONTROL: the dev hub refused the prd deploy, so the other env's count stays 0: %d %v", code, out)
	}
	if r, ok, err := ed.LatestEstateDeploy(ctx, tid, "prd", "wui"); err != nil || !ok || r.CommitSHA != sha {
		t.Fatalf("GATE: the prd row on the dev hub: %+v %v %v", r, ok, err)
	}
	if code, again := opCall(t, e, tid, http.MethodPost, "/v1/operator/deploys", "good", body); code != http.StatusOK || again["stored"] != false {
		t.Fatalf("the same run's re-post: %d %v, want stored=false", code, again)
	}
	r := e.srv.NewDeployReconciler()
	if r == nil {
		t.Fatal("no reconciler on a dev hub with a deploy store")
	}
	r.Probe = func(context.Context, string) (hub.DeployServed, error) {
		return hub.DeployServed{Version: "3.2.7", Commit: randSHA(t)}, nil
	}
	r.Grace = 0
	r.Tick(ctx)
	clk.add(time.Minute)
	r.Tick(ctx)
	if p, ok, _ := ed.LatestEstateDeploy(ctx, tid, "prd", "wui"); !ok || p.CommitSHA != sha || p.Source != "ci" {
		t.Fatalf("RED CONTROL: the dev hub's reconcile check wrote a prd row: %+v", p)
	}
}

// TestDeployReconcileProbe (T027 GATE): what the env serves and a ci row
// already names is matched and nothing is written; a served sha no row
// names is pending first and, once it stayed unrecorded for the grace,
// filled in once as deployed_by hub-reconcile, workflow_run_id reconcile.
// RED CONTROL: the ci row is never overwritten (its re-post still returns
// it), a second tick writes nothing more, and a probe failure fills nothing.
func TestDeployReconcileProbe(t *testing.T) {
	e, tid, ed, clk := deployEnv(t)
	ctx := context.Background()
	shaCI, shaMissed := randSHA(t), randSHA(t)
	ciBody := map[string]any{"env": "dev", "component": "hub", "version": "v3.2.5", "commit_sha": shaCI, "workflow_run_id": "7"}
	code, out := opCall(t, e, tid, http.MethodPost, "/v1/operator/deploys", "good", ciBody)
	ciRow, _ := out["deploy"].(map[string]any)
	if code != http.StatusOK {
		t.Fatalf("CONTROL: the ci report: %d %v", code, out)
	}
	served := map[string]hub.DeployServed{
		"https://api.dev.example/version": {Version: "3.2.5", Commit: shaCI},
		"https://hub.test/build.json":     {Version: "3.2.6", Commit: shaMissed},
	}
	var probeErr error
	r := e.srv.NewDeployReconciler()
	if r == nil {
		t.Fatal("no reconciler on a dev hub with a deploy store")
	}
	r.Probe = func(_ context.Context, url string) (hub.DeployServed, error) {
		if probeErr != nil {
			return hub.DeployServed{}, probeErr
		}
		s, ok := served[url]
		if !ok {
			t.Errorf("probed an unexpected url %q", url)
		}
		return s, nil
	}
	wuiLatest := func() (store.EstateDeploy, bool) {
		w, ok, err := ed.LatestEstateDeploy(ctx, tid, "dev", "wui")
		if err != nil {
			t.Fatal(err)
		}
		return w, ok && w.CommitSHA == shaMissed
	}

	if res := r.Tick(ctx); res.Matched != 1 || res.Pending != 1 || res.Filled != 0 {
		t.Fatalf("first tick: %+v, want hub matched, wui pending", res)
	}
	clk.add(2 * time.Minute)
	if res := r.Tick(ctx); res.Pending != 1 || res.Filled != 0 {
		t.Fatalf("RED CONTROL: a tick inside the grace: %+v, want wui still pending", res)
	}
	if _, filled := wuiLatest(); filled {
		t.Fatal("RED CONTROL: filled in before the grace")
	}
	probeErr = errors.New("network down")
	clk.add(3 * time.Minute)
	if res := r.Tick(ctx); res.Errors != 2 || res.Filled != 0 {
		t.Fatalf("RED CONTROL: a failed probe: %+v, want 2 errors and nothing filled", res)
	}
	probeErr = nil
	if res := r.Tick(ctx); res.Filled != 1 || res.Matched != 1 {
		t.Fatalf("GATE: the tick after the grace: %+v, want the wui deploy filled", res)
	}
	w, filled := wuiLatest()
	if !filled || w.Source != "reconcile" || w.DeployedBy != "hub-reconcile" || w.WorkflowRunID != "reconcile" ||
		w.Version != "v3.2.6" || w.Status != "success" {
		t.Fatalf("GATE: the filled-in row: %+v", w)
	}
	clk.add(2 * time.Minute)
	if res := r.Tick(ctx); res.Filled != 0 || res.Matched != 2 {
		t.Fatalf("RED CONTROL: a second tick: %+v, want both matched and nothing written", res)
	}
	if h, ok, _ := ed.LatestEstateDeploy(ctx, tid, "dev", "hub"); !ok || h.DeployID != ciRow["deploy_id"] || h.Source != "ci" {
		t.Fatalf("RED CONTROL: the ci row was overwritten: %+v", h)
	}
	if code, again := opCall(t, e, tid, http.MethodPost, "/v1/operator/deploys", "good", ciBody); code != http.StatusOK ||
		again["stored"] != false || again["deploy"].(map[string]any)["deploy_id"] != ciRow["deploy_id"] {
		t.Fatalf("RED CONTROL: the ci row is gone: %d %v", code, again)
	}
}

// TestDeployReconcileStopped (SPL-8159): hub shutdown cancels the tick's
// context mid-pass, so the deploy-record read returns context.Canceled (or
// DeadlineExceeded when the parent's deadline passed). That is the stop, not
// a failed read: it logs deploy.reconcile_stopped at Info and nothing at
// Error, which opened a new error group on dev and turned wf 20 red.
// RED CONTROL (memory store, where a read can be made to fail): a read
// that fails on a live context still logs deploy.reconcile_read_failed at
// Error and counts as an error.
func TestDeployReconcileStopped(t *testing.T) {
	var logs strings.Builder
	var mu sync.Mutex
	e, tid, ed, _ := deployEnvOf(t, presetTenant(), func(o *hub.Options) { o.Log = zerolog.New(lockedWriter{mu: &mu, b: &logs}) })
	createTenant(t, e, tid)
	registerRepo(t, e, tid, repoOf(tid, "main"), true)
	r := e.srv.NewDeployReconciler()
	if r == nil {
		t.Fatal("no reconciler on a dev hub with a deploy store")
	}
	var stop func()
	r.Probe = func(ctx context.Context, _ string) (hub.DeployServed, error) {
		stop()
		<-ctx.Done()
		return hub.DeployServed{Version: "3.2.5", Commit: randSHA(t)}, nil
	}
	readLogs := func() string { mu.Lock(); defer mu.Unlock(); s := logs.String(); logs.Reset(); return s }
	for _, c := range []struct {
		name     string
		deadline bool
	}{{"canceled", false}, {"deadline", true}} {
		name := c.name
		ctx, cancel := context.WithCancel(context.Background())
		stop = cancel
		if c.deadline {
			cancel()
			ctx, cancel = context.WithTimeout(context.Background(), time.Millisecond)
			stop = func() {}
		}
		res := r.Tick(ctx)
		cancel()
		out := readLogs()
		if res.Errors != 0 || strings.Contains(out, `"level":"error"`) || !strings.Contains(out, "deploy.reconcile_stopped") {
			t.Errorf("GATE %s: a tick stopped mid-pass: %+v, logs:\n%s", name, res, out)
		}
		if want := map[bool]error{false: context.Canceled, true: context.DeadlineExceeded}[c.deadline]; !errors.Is(ctx.Err(), want) {
			t.Fatalf("CONTROL %s: the tick's context ended with %v, want %v", name, ctx.Err(), want)
		}
	}
	rec, ok := ed.(*deployRecorder)
	if !ok {
		t.Log("Postgres store: a read cannot be made to fail on a live context; the RED CONTROL runs on the memory store")
		return
	}
	r.Probe = func(context.Context, string) (hub.DeployServed, error) {
		return hub.DeployServed{Version: "3.2.5", Commit: randSHA(t)}, nil
	}
	// The read's own context.Canceled or DeadlineExceeded (a driver's or a
	// child context's) on a live tick is a failed read too, not the stop.
	for _, readErr := range []error{
		errors.New("db down"),
		fmt.Errorf("read: %w", context.Canceled),
		fmt.Errorf("read: %w", context.DeadlineExceeded),
	} {
		rec.readErr = readErr
		res := r.Tick(context.Background())
		out := readLogs()
		if res.Errors != 2 || !strings.Contains(out, `"level":"error"`) || !strings.Contains(out, "deploy.reconcile_read_failed") ||
			strings.Contains(out, "deploy.reconcile_stopped") {
			t.Errorf("RED CONTROL %v: a read failure on a live context: %+v, want 2 errors logged at Error, logs:\n%s", readErr, res, out)
		}
	}
}

// TestDeployReconcileOff: a hub that records no env (lde) or whose store
// keeps no record runs no check. CONTROL: a dev hub does (the test above).
func TestDeployReconcileOff(t *testing.T) {
	if srv := newEnv(t, func(o *hub.Options) { o.Env = "lde" }).srv; srv.NewDeployReconciler() != nil {
		t.Error("an lde hub runs the reconcile check")
	}
	if srv := newEnv(t, func(o *hub.Options) { o.Env = "dev"; o.Store = store.NewMemory() }).srv; srv.NewDeployReconciler() != nil {
		t.Error("a store without the deploy record runs the reconcile check")
	}
}

// A posted tag is stored as sent, so a repo's deploy and its release note read
// as one version (spec 171 section 3.3.2 step 3; R7 W1 of SPL-5108).
func TestOperatorDeployStoresTheTagAsSent(t *testing.T) {
	e, tid, _, _ := deployEnv(t)
	for _, tag := range []string{"2026.11.05", "release-7", "3.2.5", "v3.2.5"} {
		body := map[string]any{"env": "dev", "component": "hub", "version": tag, "commit_sha": randSHA(t)}
		code, out := opCall(t, e, tid, http.MethodPost, "/v1/operator/deploys", "good", body)
		if row, _ := out["deploy"].(map[string]any); code != http.StatusOK || row["version"] != tag {
			t.Errorf("%s: %d %v", tag, code, out)
		}
	}
}
