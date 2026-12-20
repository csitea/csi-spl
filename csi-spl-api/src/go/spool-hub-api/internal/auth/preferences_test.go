package auth_test

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/auth"
	"github.com/csitea/csi-spl/spool-hub-api/internal/mail"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// fakePrefs keeps preferred_locale per HUM-*, resolving identities through
// the rig's recording Registrar (store.AuthHooks in the hub).
type fakePrefs struct {
	mu    sync.Mutex
	reg   *recReg
	loc   map[string]string
	theme map[string]string
	key   map[string]string         // SPL-976 submit_key, nil until first set
	rail  map[string][]string       // SPL-979 rail_order, nil until first set
	view  map[string]string         // topic c6994436, keyed "<HUM>/<key>", nil until first set
	cols  map[string]map[string]int // SPL-1132 issues_columns, nil until first set
	diag  map[string]bool           // CLE-34963 "Debug pane", nil until first set
	name  map[string]string         // CLE-34968 display name, nil until first set
	inter map[string]string         // CLE-77794 interests, nil until first set
	fail  error                     // non-nil: DiagnosticsEnabled answers it
}

func (p *fakePrefs) known(hum string) bool {
	p.reg.mu.Lock()
	defer p.reg.mu.Unlock()
	for _, h := range p.reg.ids {
		if h == hum {
			return true
		}
	}
	return false
}

func (p *fakePrefs) PreferredLocale(_ context.Context, hum string) (string, error) {
	if !p.known(hum) {
		return "", auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.loc[hum], nil
}

func (p *fakePrefs) SetPreferredLocale(_ context.Context, hum, loc string) error {
	if !p.known(hum) {
		return auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	p.loc[hum] = loc
	return nil
}

func (p *fakePrefs) PreferredTheme(_ context.Context, hum string) (string, error) {
	if !p.known(hum) {
		return "", auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.theme[hum], nil
}

func (p *fakePrefs) SetPreferredTheme(_ context.Context, hum, theme string) error {
	if !p.known(hum) {
		return auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.theme == nil {
		p.theme = map[string]string{}
	}
	p.theme[hum] = theme
	return nil
}

func (p *fakePrefs) SubmitKey(_ context.Context, hum string) (string, error) {
	if !p.known(hum) {
		return "", auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.key[hum], nil
}

func (p *fakePrefs) SetSubmitKey(_ context.Context, hum, key string) error {
	if !p.known(hum) {
		return auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.key == nil {
		p.key = map[string]string{}
	}
	p.key[hum] = key
	return nil
}

func (p *fakePrefs) RailOrder(_ context.Context, hum string) ([]string, error) {
	if !p.known(hum) {
		return nil, auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.rail[hum], nil
}

func (p *fakePrefs) SetRailOrder(_ context.Context, hum string, order []string) error {
	if !p.known(hum) {
		return auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.rail == nil {
		p.rail = map[string][]string{}
	}
	p.rail[hum] = order
	return nil
}

func (p *fakePrefs) ViewPref(_ context.Context, hum, key string) (string, error) {
	if !p.known(hum) {
		return "", auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.view[hum+"/"+key], nil
}

func (p *fakePrefs) SetViewPref(_ context.Context, hum, key, value string) error {
	if !p.known(hum) {
		return auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.view == nil {
		p.view = map[string]string{}
	}
	p.view[hum+"/"+key] = value
	return nil
}

func (p *fakePrefs) IssueColumns(_ context.Context, hum string) (map[string]int, error) {
	if !p.known(hum) {
		return nil, auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.cols[hum], nil
}

func (p *fakePrefs) SetIssueColumns(_ context.Context, hum string, cols map[string]int) error {
	if !p.known(hum) {
		return auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.cols == nil {
		p.cols = map[string]map[string]int{}
	}
	p.cols[hum] = cols
	return nil
}

func (p *fakePrefs) DiagnosticsEnabled(_ context.Context, hum string) (bool, error) {
	if !p.known(hum) {
		return false, auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.fail != nil {
		return true, p.fail
	}
	return p.diag[hum], nil
}

func (p *fakePrefs) SetDiagnosticsEnabled(_ context.Context, hum string, on bool) error {
	if !p.known(hum) {
		return auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.diag == nil {
		p.diag = map[string]bool{}
	}
	p.diag[hum] = on
	return nil
}

func (p *fakePrefs) DisplayName(_ context.Context, hum string) (string, error) {
	if !p.known(hum) {
		return "", auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.name[hum], nil
}

func (p *fakePrefs) SetDisplayName(_ context.Context, hum, name string) error {
	if !p.known(hum) {
		return auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.name == nil {
		p.name = map[string]string{}
	}
	p.name[hum] = name
	return nil
}

func (p *fakePrefs) Interests(_ context.Context, hum string) (string, error) {
	if !p.known(hum) {
		return "", auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.inter[hum], nil
}

func (p *fakePrefs) SetInterests(_ context.Context, hum, interests string) error {
	if !p.known(hum) {
		return auth.ErrNoHuman
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.inter == nil {
		p.inter = map[string]string{}
	}
	p.inter[hum] = interests
	return nil
}

func (p *fakePrefs) IdentityLocale(_ context.Context, provider, subject string) (string, error) {
	p.reg.mu.Lock()
	hum := p.reg.ids[provider+"/"+subject]
	p.reg.mu.Unlock()
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.loc[hum], nil
}

// newPRig is newNRig with Preferences and a configurable default locale.
func newPRig(t *testing.T, defLocale string, withRegistrar bool) (*nrig, *fakePrefs) {
	t.Helper()
	return newPRigWrapped(t, defLocale, withRegistrar, nil)
}

// newPRigWrapped is newPRig whose hub reads the fake through wrap (nil = as is).
func newPRigWrapped(t *testing.T, defLocale string, withRegistrar bool, wrap func(*fakePrefs) auth.Preferences) (*nrig, *fakePrefs) {
	t.Helper()
	r := &nrig{box: &mail.Recorder{}, reg: &recReg{}, store: auth.NewMemoryCredStore(),
		t: time.Date(2026, 9, 19, 6, 0, 0, 0, time.UTC)}
	prefs := &fakePrefs{reg: r.reg, loc: map[string]string{}}
	var hubH http.Handler
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, q *http.Request) { hubH.ServeHTTP(w, q) }))
	t.Cleanup(srv.Close)
	r.url = srv.URL
	cfg, err := auth.LoadFrom("lde", map[string]string{
		"SPOOL_HUB_AUTH_SESSION_KEY":   strings.Repeat("k", 32),
		"SPOOL_HUB_AUTH_APP_URL":       "http://app.example.test",
		"SPOOL_HUB_AUTH_COOKIE_SECURE": "false",
	})
	if err != nil {
		t.Fatal(err)
	}
	nc, err := auth.LoadNativeFrom("lde", nativeBase)
	if err != nil {
		t.Fatal(err)
	}
	o := auth.Options{Preferences: prefs, DefaultLocale: defLocale, Now: r.now}
	if wrap != nil {
		o.Preferences = wrap(prefs)
	}
	if withRegistrar {
		o.Registrar = r.reg
	}
	r.h = auth.New(cfg, zerolog.Nop(), o)
	if err := r.h.EnableNative(nc, auth.NativeDeps{Store: r.store, Sender: r.box, Delivers: true}); err != nil {
		t.Fatal(err)
	}
	hubH = r.h
	return r, prefs
}

// call sends one request with optional headers ("K", "V", ...).
func (r *nrig) call(t *testing.T, c *http.Client, method, path, body string, hdr ...string) resp {
	t.Helper()
	req, _ := http.NewRequest(method, r.url+"/api/v1/auth/"+path, strings.NewReader(body))
	if body != "" {
		req.Header.Set("Content-Type", "application/json")
	}
	for i := 0; i+1 < len(hdr); i += 2 {
		req.Header.Set(hdr[i], hdr[i+1])
	}
	if c == nil {
		c = http.DefaultClient
	}
	res, err := c.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	raw, _ := io.ReadAll(res.Body)
	out := resp{code: res.StatusCode, hdr: res.Header, raw: string(raw)}
	_ = json.Unmarshal(raw, &out.body)
	return out
}

func jsonBody(v any) string { b, _ := json.Marshal(v); return string(b) }

func (r *nrig) lastMail(t *testing.T, template string) mail.Message {
	t.Helper()
	msgs := r.box.Messages()
	for i := len(msgs) - 1; i >= 0; i-- {
		if msgs[i].Template == template {
			return msgs[i]
		}
	}
	t.Fatalf("no %s mail", template)
	return mail.Message{}
}

// signedIn registers, verifies and logs email in on c; returns the session.
func (r *nrig) signedIn(t *testing.T, c *http.Client, email string) {
	t.Helper()
	r.registerVerified(t, email, pwA)
	if got := r.post(t, c, "login", map[string]string{"email": email, "password": pwA, "tenant": "acme"}); got.code != http.StatusOK {
		t.Fatalf("login: %d %s", got.code, got.raw)
	}
}

func TestPreferencesSetReflectsInSession(t *testing.T) {
	r, _ := newPRig(t, "", true)
	c := browser(t)
	r.signedIn(t, c, "person@example.com")

	got := r.call(t, c, http.MethodGet, "session", "")
	if v, ok := got.body["preferred_locale"]; got.code != http.StatusOK || !ok || v != nil || got.body["hum"] == nil {
		t.Fatalf("session before: %d %s", got.code, got.raw)
	}
	got = r.call(t, c, http.MethodPut, "preferences", `{"preferred_locale":"fi"}`)
	if got.code != http.StatusOK || got.body["preferred_locale"] != "fi" || got.hdr.Get("Cache-Control") != "no-store" {
		t.Fatalf("put: %d %s", got.code, got.raw)
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); got.body["preferred_locale"] != "fi" {
		t.Fatalf("session after: %s", got.raw)
	}
	// null clears it again
	if got = r.call(t, c, http.MethodPut, "preferences", `{"preferred_locale":null}`); got.code != http.StatusOK || got.body["preferred_locale"] != nil {
		t.Fatalf("clear: %d %s", got.code, got.raw)
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); got.body["preferred_locale"] != nil {
		t.Fatalf("session after clear: %s", got.raw)
	}
}

// the palette picker keeps the choice on the account, so an
// operator default (do_spl_human_theme) and the person's own pick share one
// field, and the session answers it back.
func TestPreferencesTheme(t *testing.T) {
	r, prefs := newPRig(t, "", true)
	c := browser(t)
	r.signedIn(t, c, "person@example.com")
	if got := r.call(t, c, http.MethodGet, "session", ""); got.body["preferred_theme"] != nil {
		t.Fatalf("session before: %s", got.raw)
	}
	for _, id := range auth.ThemeIDs {
		got := r.call(t, c, http.MethodPut, "preferences", jsonBody(map[string]string{"preferred_theme": id}))
		if got.code != http.StatusOK || got.body["preferred_theme"] != id || len(got.body) != 1 {
			t.Fatalf("put %s: %d %s", id, got.code, got.raw)
		}
		if got = r.call(t, c, http.MethodGet, "session", ""); got.body["preferred_theme"] != id {
			t.Fatalf("session after %s: %s", id, got.raw)
		}
	}
	// the native login answer carries it too: the WUI adopts that answer with
	// no second probe, so without it the stored theme never applied
	c2 := browser(t)
	if got := r.post(t, c2, "login", map[string]string{"email": "person@example.com", "password": pwA, "tenant": "acme"}); got.code != http.StatusOK ||
		got.body["preferred_theme"] != auth.ThemeIDs[len(auth.ThemeIDs)-1] {
		t.Fatalf("login answer: %d %s", got.code, got.raw)
	}
	if got := r.call(t, c, http.MethodPut, "preferences", `{"preferred_theme":null}`); got.code != http.StatusOK || got.body["preferred_theme"] != nil {
		t.Fatalf("clear: %d %s", got.code, got.raw)
	}
	if got := r.call(t, c, http.MethodGet, "session", ""); got.body["preferred_theme"] != nil {
		t.Fatalf("session after clear: %s", got.raw)
	}
	if got := r.post(t, browser(t), "login", map[string]string{"email": "person@example.com", "password": pwA, "tenant": "acme"}); got.code != http.StatusOK {
		t.Fatalf("login after clear: %d %s", got.code, got.raw)
	} else if v, ok := got.body["preferred_theme"]; !ok || v != nil {
		t.Fatalf("login after clear must answer preferred_theme null: %s", got.raw)
	}
	before := map[string]string{}
	for k, v := range prefs.theme {
		before[k] = v
	}
	for _, body := range []string{`{"preferred_theme":"navy"}`, `{"preferred_theme":"Light"}`, `{"preferred_theme":""}`,
		`{"preferred_theme":7}`, `{"preferred_theme":"light","preferred_locale":"de"}`} {
		if got := r.call(t, c, http.MethodPut, "preferences", body); got.code != http.StatusBadRequest {
			t.Errorf("%s: %d %s", body, got.code, got.raw)
		}
	}
	if got := r.call(t, c, http.MethodPut, "preferences", `{"preferred_theme":"navy"}`); got.body["error"] != "unsupported_theme" {
		t.Errorf("error token: %s", got.raw)
	}
	for k, v := range prefs.theme {
		if before[k] != v {
			t.Fatalf("a refused PUT stored a theme: %v", prefs.theme)
		}
	}
	// no session, no write
	if got := r.call(t, nil, http.MethodPut, "preferences", `{"preferred_theme":"light"}`); got.code != http.StatusUnauthorized {
		t.Fatalf("no session: %d %s", got.code, got.raw)
	}
}

// SPL-976: Settings -> Behaviour "Text fields" is kept on the account like
// the theme, answered by the session and the native login, and only the two
// ids are admitted.
func TestPreferencesSubmitKey(t *testing.T) {
	r, prefs := newPRig(t, "", true)
	c := browser(t)
	r.signedIn(t, c, "person@example.com")
	if got := r.call(t, c, http.MethodGet, "session", ""); got.body["submit_key"] != nil {
		t.Fatalf("session before: %s", got.raw)
	}
	for _, id := range auth.SubmitKeys {
		got := r.call(t, c, http.MethodPut, "preferences", jsonBody(map[string]string{"submit_key": id}))
		if got.code != http.StatusOK || got.body["submit_key"] != id || len(got.body) != 1 {
			t.Fatalf("put %s: %d %s", id, got.code, got.raw)
		}
		if got = r.call(t, c, http.MethodGet, "session", ""); got.body["submit_key"] != id {
			t.Fatalf("session after %s: %s", id, got.raw)
		}
	}
	if got := r.post(t, browser(t), "login", map[string]string{"email": "person@example.com", "password": pwA, "tenant": "acme"}); got.code != http.StatusOK ||
		got.body["submit_key"] != "ctrl-enter" {
		t.Fatalf("login answer: %d %s", got.code, got.raw)
	}
	if got := r.call(t, c, http.MethodPut, "preferences", `{"submit_key":null}`); got.code != http.StatusOK || got.body["submit_key"] != nil {
		t.Fatalf("clear: %d %s", got.code, got.raw)
	}
	if got := r.call(t, c, http.MethodGet, "session", ""); got.body["submit_key"] != nil {
		t.Fatalf("session after clear: %s", got.raw)
	}
	if err := prefs.SetSubmitKey(context.Background(), firstHum(prefs), "enter"); err != nil {
		t.Fatal(err)
	}
	for _, body := range []string{`{"submit_key":"ctrl"}`, `{"submit_key":"Enter"}`, `{"submit_key":""}`,
		`{"submit_key":true}`, `{"submit_key":"ctrl-enter","preferred_theme":"navy"}`} {
		if got := r.call(t, c, http.MethodPut, "preferences", body); got.code != http.StatusBadRequest {
			t.Errorf("%s: %d %s", body, got.code, got.raw)
		}
	}
	if got := r.call(t, c, http.MethodPut, "preferences", `{"submit_key":"cmd-enter"}`); got.body["error"] != "unsupported_submit_key" {
		t.Errorf("error token: %s", got.raw)
	}
	if got := r.call(t, c, http.MethodGet, "session", ""); got.body["submit_key"] != "enter" {
		t.Fatalf("a refused PUT stored a key: %s", got.raw)
	}
	if got := r.call(t, nil, http.MethodPut, "preferences", `{"submit_key":"enter"}`); got.code != http.StatusUnauthorized {
		t.Fatalf("no session: %d %s", got.code, got.raw)
	}
}

// SPL-979: the left-rail order is kept on the account; only a permutation of
// auth.RailTabs is admitted, null clears it, and both answers carry it.
func TestPreferencesRailOrder(t *testing.T) {
	r, _ := newPRig(t, "", true)
	c := browser(t)
	r.signedIn(t, c, "person@example.com")
	if got := r.call(t, c, http.MethodGet, "session", ""); got.body["rail_order"] != nil {
		t.Fatalf("session before: %s", got.raw)
	}
	want := `["archive","events","flow","topics","issues","channels","dm"]`
	got := r.call(t, c, http.MethodPut, "preferences", `{"rail_order":`+want+`}`)
	if got.code != http.StatusOK || len(got.body) != 1 {
		t.Fatalf("put: %d %s", got.code, got.raw)
	}
	if b, _ := json.Marshal(got.body["rail_order"]); string(b) != want {
		t.Fatalf("put echo %s", b)
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); true {
		if b, _ := json.Marshal(got.body["rail_order"]); string(b) != want {
			t.Fatalf("session after: %s", got.raw)
		}
	}
	if got := r.post(t, browser(t), "login", map[string]string{"email": "person@example.com", "password": pwA, "tenant": "acme"}); got.code != http.StatusOK {
		t.Fatalf("login: %d %s", got.code, got.raw)
	} else if b, _ := json.Marshal(got.body["rail_order"]); string(b) != want {
		t.Fatalf("login answer: %s", got.raw)
	}
	for _, body := range []string{
		`{"rail_order":["dm","channels","issues","topics","flow"]}`,
		`{"rail_order":["dm","dm","issues","topics","flow","events"]}`,
		`{"rail_order":["dm","channels","issues","topics","flow","users"]}`,
		`{"rail_order":["dm","channels","issues","topics","flow","events","events"]}`,
		`{"rail_order":["dm","channels","issues","topics","flow","archive"]}`,
		`{"rail_order":["dm","channels","issues","topics","flow","events","archive","archive"]}`,
		`{"rail_order":"dm,channels"}`, `{"rail_order":[]}`, `{"rail_order":7}`,
	} {
		if got := r.call(t, c, http.MethodPut, "preferences", body); got.code != http.StatusBadRequest || got.body["error"] != "unsupported_rail_order" {
			t.Errorf("%s: %d %s", body, got.code, got.raw)
		}
	}
	if got := r.call(t, c, http.MethodGet, "session", ""); true {
		if b, _ := json.Marshal(got.body["rail_order"]); string(b) != want {
			t.Fatalf("a refused PUT changed the order: %s", got.raw)
		}
	}
	// SPL-983: an order from before archive existed (a cached WUI) still stores
	legacy := `["events","flow","topics","issues","channels","dm"]`
	if got := r.call(t, c, http.MethodPut, "preferences", `{"rail_order":`+legacy+`}`); got.code != http.StatusOK {
		t.Fatalf("legacy six: %d %s", got.code, got.raw)
	}
	// CLE-77794: the seven with archive (a WUI cached before People/Agents) still
	// stores, and the nine (People + Agents) stores as a legacy order too.
	legacy9 := `["agents","people","events","archive","flow","topics","issues","channels","dm"]`
	if got := r.call(t, c, http.MethodPut, "preferences", `{"rail_order":["dm","channels","issues","topics","flow","archive","events"]}`); got.code != http.StatusOK {
		t.Fatalf("legacy seven: %d %s", got.code, got.raw)
	}
	if got := r.call(t, c, http.MethodPut, "preferences", `{"rail_order":`+legacy9+`}`); got.code != http.StatusOK {
		t.Fatalf("legacy nine: %d %s", got.code, got.raw)
	}
	// CLE-77799: the ten (People + Agents + Boxes) stores as a legacy order too.
	ten := `["boxes","agents","people","events","archive","flow","topics","issues","channels","dm"]`
	if got := r.call(t, c, http.MethodPut, "preferences", `{"rail_order":`+ten+`}`); got.code != http.StatusOK {
		t.Fatalf("legacy ten: %d %s", got.code, got.raw)
	}
	// spec 089 T007: the full eleven (+ Calendar) is a valid new order.
	eleven := `["calendar","boxes","agents","people","events","archive","flow","topics","issues","channels","dm"]`
	if got := r.call(t, c, http.MethodPut, "preferences", `{"rail_order":`+eleven+`}`); got.code != http.StatusOK {
		t.Fatalf("eleven tabs: %d %s", got.code, got.raw)
	}
	// SPL-1990: the twelve (+ Monitoring) is a valid new order, read back by the
	// session; the eleven above stays valid (a WUI cached from before it).
	twelve := `["monitoring","calendar","boxes","agents","people","events","archive","flow","topics","issues","channels","dm"]`
	if got := r.call(t, c, http.MethodPut, "preferences", `{"rail_order":`+twelve+`}`); got.code != http.StatusOK {
		t.Fatalf("twelve tabs: %d %s", got.code, got.raw)
	}
	if got := r.call(t, c, http.MethodGet, "session", ""); true {
		if b, _ := json.Marshal(got.body["rail_order"]); string(b) != twelve {
			t.Fatalf("session after twelve: %s", got.raw)
		}
	}
	// SPL-2587: the thirteen (+ Reporting) is a valid new order, read back by the
	// session; an unknown thirteenth tab is still refused.
	thirteen := `["reporting",` + twelve[1:]
	if got := r.call(t, c, http.MethodPut, "preferences", `{"rail_order":`+thirteen+`}`); got.code != http.StatusOK {
		t.Fatalf("thirteen tabs: %d %s", got.code, got.raw)
	}
	if got := r.call(t, c, http.MethodGet, "session", ""); true {
		if b, _ := json.Marshal(got.body["rail_order"]); string(b) != thirteen {
			t.Fatalf("session after thirteen: %s", got.raw)
		}
	}
	if got := r.call(t, c, http.MethodPut, "preferences", `{"rail_order":["gauges",`+twelve[1:]+`}`); got.code != http.StatusBadRequest {
		t.Fatalf("thirteen with an unknown: %d %s", got.code, got.raw)
	}
	// SPL-3223 (spec 155 B1): the fourteen (+ Notes) is a valid new order, read
	// back by the session; an unknown fourteenth tab is still refused.
	fourteen := `["notes",` + thirteen[1:]
	if got := r.call(t, c, http.MethodPut, "preferences", `{"rail_order":`+fourteen+`}`); got.code != http.StatusOK {
		t.Fatalf("fourteen tabs: %d %s", got.code, got.raw)
	}
	if got := r.call(t, c, http.MethodGet, "session", ""); true {
		if b, _ := json.Marshal(got.body["rail_order"]); string(b) != fourteen {
			t.Fatalf("session after fourteen: %s", got.raw)
		}
	}
	if got := r.call(t, c, http.MethodPut, "preferences", `{"rail_order":["gauges",`+thirteen[1:]+`}`); got.code != http.StatusBadRequest {
		t.Fatalf("fourteen with an unknown: %d %s", got.code, got.raw)
	}
	// SPL-4382 (spec 143 costs-redesign.md 3.8): the fifteen (+ Expenses) is a
	// valid new order, read back by the session; an unknown fifteenth is refused.
	fifteen := `["expenses",` + fourteen[1:]
	if got := r.call(t, c, http.MethodPut, "preferences", `{"rail_order":`+fifteen+`}`); got.code != http.StatusOK {
		t.Fatalf("fifteen tabs: %d %s", got.code, got.raw)
	}
	if got := r.call(t, c, http.MethodGet, "session", ""); true {
		if b, _ := json.Marshal(got.body["rail_order"]); string(b) != fifteen {
			t.Fatalf("session after fifteen: %s", got.raw)
		}
	}
	if got := r.call(t, c, http.MethodPut, "preferences", `{"rail_order":["gauges",`+fourteen[1:]+`}`); got.code != http.StatusBadRequest {
		t.Fatalf("fifteen with an unknown: %d %s", got.code, got.raw)
	}
	// ten ids with Calendar but without Boxes is no set the hub admits
	if got := r.call(t, c, http.MethodPut, "preferences", `{"rail_order":["calendar","agents","people","events","archive","flow","topics","issues","channels","dm"]}`); got.code != http.StatusBadRequest {
		t.Fatalf("ten with calendar, no boxes: %d %s", got.code, got.raw)
	}
	if got := r.call(t, c, http.MethodPut, "preferences", `{"rail_order":null}`); got.code != http.StatusOK || got.body["rail_order"] != nil {
		t.Fatalf("clear: %d %s", got.code, got.raw)
	}
	if got := r.call(t, c, http.MethodGet, "session", ""); got.body["rail_order"] != nil {
		t.Fatalf("session after clear: %s", got.raw)
	}
	if got := r.call(t, nil, http.MethodPut, "preferences", `{"rail_order":null}`); got.code != http.StatusUnauthorized {
		t.Fatalf("no session: %d %s", got.code, got.raw)
	}
}

// Topic c6994436: message_order and composer_position are kept on the
// account, each admits only its own values, null clears, the two keys are
// independent, and GET /session plus the native login answer carry both.
func TestPreferencesViewPrefs(t *testing.T) {
	r, _ := newPRig(t, "", true)
	c := browser(t)
	r.signedIn(t, c, "person@example.com")
	got := r.call(t, c, http.MethodGet, "session", "")
	for _, k := range []string{"message_order", "composer_position"} {
		if v, ok := got.body[k]; !ok || v != nil {
			t.Fatalf("session before: %s must answer %s null", got.raw, k)
		}
	}
	got = r.call(t, c, http.MethodPut, "preferences", `{"message_order":"newest-last"}`)
	if got.code != http.StatusOK || len(got.body) != 1 || got.body["message_order"] != "newest-last" {
		t.Fatalf("put order: %d %s", got.code, got.raw)
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); got.body["message_order"] != "newest-last" || got.body["composer_position"] != nil {
		t.Fatalf("the order must not set the position: %s", got.raw)
	}
	got = r.call(t, c, http.MethodPut, "preferences", `{"composer_position":"bottom","message_order":"newest-first"}`)
	if got.code != http.StatusOK || got.body["composer_position"] != "bottom" || got.body["message_order"] != "newest-first" {
		t.Fatalf("put both: %d %s", got.code, got.raw)
	}
	if got := r.post(t, browser(t), "login", map[string]string{"email": "person@example.com", "password": pwA, "tenant": "acme"}); got.code != http.StatusOK ||
		got.body["composer_position"] != "bottom" || got.body["message_order"] != "newest-first" {
		t.Fatalf("login answer: %d %s", got.code, got.raw)
	}
	for body, code := range map[string]string{
		`{"message_order":"oldest-first"}`:                           "unsupported_message_order",
		`{"message_order":"top"}`:                                    "unsupported_message_order",
		`{"message_order":""}`:                                       "unsupported_message_order",
		`{"message_order":true}`:                                     "unsupported_message_order",
		`{"composer_position":"newest-last"}`:                        "unsupported_composer_position",
		`{"composer_position":"Bottom"}`:                             "unsupported_composer_position",
		`{"composer_position":"top","message_order":"sideways"}`:     "unsupported_message_order",
		`{"message_order":"newest-last","composer_position":"left"}`: "unsupported_composer_position",
	} {
		if got := r.call(t, c, http.MethodPut, "preferences", body); got.code != http.StatusBadRequest || got.body["error"] != code {
			t.Errorf("%s: %d %s", body, got.code, got.raw)
		}
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); got.body["message_order"] != "newest-first" || got.body["composer_position"] != "bottom" {
		t.Fatalf("a refused PUT stored something: %s", got.raw)
	}
	got = r.call(t, c, http.MethodPut, "preferences", `{"message_order":null,"composer_position":null}`)
	if got.code != http.StatusOK || got.body["message_order"] != nil || got.body["composer_position"] != nil || len(got.body) != 2 {
		t.Fatalf("clear: %d %s", got.code, got.raw)
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); got.body["message_order"] != nil || got.body["composer_position"] != nil {
		t.Fatalf("session after clear: %s", got.raw)
	}
	if got := r.call(t, nil, http.MethodPut, "preferences", `{"message_order":"newest-last"}`); got.code != http.StatusUnauthorized {
		t.Fatalf("no session: %d %s", got.code, got.raw)
	}
	// Defaults are the first value of each list: today's layout.
	if auth.ViewPrefs[auth.PrefMessageOrder][0] != "newest-first" || auth.ViewPrefs[auth.PrefComposerPosition][0] != "top" ||
		auth.ViewPrefs[auth.PrefIssuesView][0] != "list" {
		t.Fatalf("defaults drifted: %v", auth.ViewPrefs)
	}
}

// CLE-77794: a human's free-text interests is kept on the account (humans.interests):
// the PUT stores and echoes it, null clears it, and a too-long or control-laden
// value is refused with invalid_interests. It is global (humans row), not a
// per-tenant override, so the WUI reads it from /v1/view/roster, not the claim.
func TestPreferencesInterests(t *testing.T) {
	r, _ := newPRig(t, "", true)
	c := browser(t)
	r.signedIn(t, c, "person@example.com")
	got := r.call(t, c, http.MethodPut, "preferences", `{"interests":"Go, Postgres, mountain biking"}`)
	if got.code != http.StatusOK || len(got.body) != 1 || got.body["interests"] != "Go, Postgres, mountain biking" {
		t.Fatalf("put interests: %d %s", got.code, got.raw)
	}
	// null clears it back to none (echoed as null).
	if got = r.call(t, c, http.MethodPut, "preferences", `{"interests":null}`); got.code != http.StatusOK || got.body["interests"] != nil || len(got.body) != 1 {
		t.Fatalf("clear: %d %s", got.code, got.raw)
	}
	// over MaxInterestsLen, and a control character, are both refused.
	long := `{"interests":"` + strings.Repeat("x", auth.MaxInterestsLen+1) + `"}`
	for _, body := range []string{long, `{"interests":"a\u0007b"}`, `{"interests":7}`} {
		if got := r.call(t, c, http.MethodPut, "preferences", body); got.code != http.StatusBadRequest || got.body["error"] != "invalid_interests" {
			t.Errorf("%s: %d %s", body, got.code, got.raw)
		}
	}
	if got := r.call(t, nil, http.MethodPut, "preferences", `{"interests":"x"}`); got.code != http.StatusUnauthorized {
		t.Fatalf("no session: %d %s", got.code, got.raw)
	}
}

// SPL-1028: issues_view is kept on the account like the other layout keys:
// only list / status, null clears, independent of the others, and GET
// /session plus the native login answer carry it.
func TestPreferencesIssuesView(t *testing.T) {
	r, _ := newPRig(t, "", true)
	c := browser(t)
	r.signedIn(t, c, "person@example.com")
	if got := r.call(t, c, http.MethodGet, "session", ""); got.body["issues_view"] != nil {
		t.Fatalf("session before: %s", got.raw)
	} else if _, ok := got.body["issues_view"]; !ok {
		t.Fatalf("session must answer issues_view null: %s", got.raw)
	}
	got := r.call(t, c, http.MethodPut, "preferences", `{"issues_view":"status"}`)
	if got.code != http.StatusOK || len(got.body) != 1 || got.body["issues_view"] != "status" {
		t.Fatalf("put: %d %s", got.code, got.raw)
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); got.body["issues_view"] != "status" || got.body["message_order"] != nil {
		t.Fatalf("session after: %s", got.raw)
	}
	if got := r.post(t, browser(t), "login", map[string]string{"email": "person@example.com", "password": pwA, "tenant": "acme"}); got.code != http.StatusOK || got.body["issues_view"] != "status" {
		t.Fatalf("login answer: %d %s", got.code, got.raw)
	}
	for _, body := range []string{`{"issues_view":"board"}`, `{"issues_view":"Status"}`, `{"issues_view":""}`, `{"issues_view":"top"}`} {
		if got := r.call(t, c, http.MethodPut, "preferences", body); got.code != http.StatusBadRequest || got.body["error"] != "unsupported_issues_view" {
			t.Errorf("%s: %d %s", body, got.code, got.raw)
		}
	}
	got = r.call(t, c, http.MethodPut, "preferences", `{"issues_view":null}`)
	if got.code != http.StatusOK || got.body["issues_view"] != nil || len(got.body) != 1 {
		t.Fatalf("clear: %d %s", got.code, got.raw)
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); got.body["issues_view"] != nil {
		t.Fatalf("session after clear: %s", got.raw)
	}
}

// SPL-1132: issues_columns is kept on the account: an object of known sheet
// columns -> whole px, null or {} clears, independent of the other keys, and
// GET /session plus the native login answer carry it.
func TestPreferencesIssuesColumns(t *testing.T) {
	r, _ := newPRig(t, "", true)
	c := browser(t)
	r.signedIn(t, c, "person@example.com")
	if got := r.call(t, c, http.MethodGet, "session", ""); got.body["issues_columns"] != nil {
		t.Fatalf("session before: %s", got.raw)
	} else if _, ok := got.body["issues_columns"]; !ok {
		t.Fatalf("session must answer issues_columns null: %s", got.raw)
	}
	got := r.call(t, c, http.MethodPut, "preferences", `{"issues_columns":{"key":96,"title":420,"status":140}}`)
	if got.code != http.StatusOK || len(got.body) != 1 || jsonBody(got.body["issues_columns"]) != `{"key":96,"status":140,"title":420}` {
		t.Fatalf("put: %d %s", got.code, got.raw)
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); jsonBody(got.body["issues_columns"]) != `{"key":96,"status":140,"title":420}` || got.body["issues_view"] != nil {
		t.Fatalf("session after: %s", got.raw)
	}
	if got := r.post(t, browser(t), "login", map[string]string{"email": "person@example.com", "password": pwA, "tenant": "acme"}); got.code != http.StatusOK ||
		jsonBody(got.body["issues_columns"]) != `{"key":96,"status":140,"title":420}` {
		t.Fatalf("login answer: %d %s", got.code, got.raw)
	}
	for _, body := range []string{
		`{"issues_columns":{"epic":100}}`, `{"issues_columns":{"key":10}}`, `{"issues_columns":{"key":2001}}`,
		`{"issues_columns":{"key":96.5}}`, `{"issues_columns":{"key":"96"}}`, `{"issues_columns":[96]}`,
		`{"issues_columns":"key"}`, `{"issues_columns":{"Key":96}}`,
	} {
		if got := r.call(t, c, http.MethodPut, "preferences", body); got.code != http.StatusBadRequest || got.body["error"] != "unsupported_issues_columns" {
			t.Errorf("%s: %d %s", body, got.code, got.raw)
		}
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); jsonBody(got.body["issues_columns"]) != `{"key":96,"status":140,"title":420}` {
		t.Fatalf("a refused PUT changed the widths: %s", got.raw)
	}
	for _, clear := range []string{`{"issues_columns":{}}`, `{"issues_columns":null}`} {
		got = r.call(t, c, http.MethodPut, "preferences", clear)
		if got.code != http.StatusOK || got.body["issues_columns"] != nil || len(got.body) != 1 {
			t.Fatalf("clear %s: %d %s", clear, got.code, got.raw)
		}
		if got = r.call(t, c, http.MethodGet, "session", ""); got.body["issues_columns"] != nil {
			t.Fatalf("session after clear %s: %s", clear, got.raw)
		}
	}
}

// SPL-1133: close_buttons is kept on the account like the other layout keys:
// only mac / windows, null clears, independent of the others, and GET
// /session plus the native login answer carry it. Mac is the default.
func TestPreferencesCloseButtons(t *testing.T) {
	if auth.ViewPrefs[auth.PrefCloseButtons][0] != "mac" {
		t.Fatalf("default drifted: %v", auth.ViewPrefs[auth.PrefCloseButtons])
	}
	r, _ := newPRig(t, "", true)
	c := browser(t)
	r.signedIn(t, c, "person@example.com")
	if got := r.call(t, c, http.MethodGet, "session", ""); got.body["close_buttons"] != nil {
		t.Fatalf("session before: %s", got.raw)
	} else if _, ok := got.body["close_buttons"]; !ok {
		t.Fatalf("session must answer close_buttons null: %s", got.raw)
	}
	got := r.call(t, c, http.MethodPut, "preferences", `{"close_buttons":"windows"}`)
	if got.code != http.StatusOK || len(got.body) != 1 || got.body["close_buttons"] != "windows" {
		t.Fatalf("put: %d %s", got.code, got.raw)
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); got.body["close_buttons"] != "windows" || got.body["issues_view"] != nil {
		t.Fatalf("session after: %s", got.raw)
	}
	if got := r.post(t, browser(t), "login", map[string]string{"email": "person@example.com", "password": pwA, "tenant": "acme"}); got.code != http.StatusOK || got.body["close_buttons"] != "windows" {
		t.Fatalf("login answer: %d %s", got.code, got.raw)
	}
	for _, body := range []string{`{"close_buttons":"linux"}`, `{"close_buttons":"Mac"}`, `{"close_buttons":""}`, `{"close_buttons":"list"}`} {
		if got := r.call(t, c, http.MethodPut, "preferences", body); got.code != http.StatusBadRequest || got.body["error"] != "unsupported_close_buttons" {
			t.Errorf("%s: %d %s", body, got.code, got.raw)
		}
	}
	got = r.call(t, c, http.MethodPut, "preferences", `{"close_buttons":null}`)
	if got.code != http.StatusOK || got.body["close_buttons"] != nil || len(got.body) != 1 {
		t.Fatalf("clear: %d %s", got.code, got.raw)
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); got.body["close_buttons"] != nil {
		t.Fatalf("session after clear: %s", got.raw)
	}
}

// firstHum is the one HUM-* the rig registered.
func firstHum(p *fakePrefs) string {
	p.reg.mu.Lock()
	defer p.reg.mu.Unlock()
	for _, h := range p.reg.ids {
		return h
	}
	return ""
}

func TestPreferencesRejectsBadInput(t *testing.T) {
	r, prefs := newPRig(t, "", true)
	c := browser(t)
	r.signedIn(t, c, "person@example.com")
	for body, want := range map[string]int{
		`{"preferred_locale":"de"}`:    http.StatusBadRequest,
		`{"preferred_locale":"FI"}`:    http.StatusBadRequest,
		`{"preferred_locale":"fi-FI"}`: http.StatusBadRequest,
		`{"preferred_locale":""}`:      http.StatusBadRequest,
		`{"preferred_locale":7}`:       http.StatusBadRequest,
		`{}`:                           http.StatusBadRequest,
		`not json`:                     http.StatusBadRequest,
	} {
		if got := r.call(t, c, http.MethodPut, "preferences", body); got.code != want {
			t.Errorf("%s: %d %s", body, got.code, got.raw)
		}
	}
	if got := r.call(t, c, http.MethodPut, "preferences", `{"preferred_locale":"de"}`); got.body["error"] != "unsupported_locale" {
		t.Errorf("error token: %s", got.raw)
	}
	// JSON only: a form post is 415 (the CSRF posture of the native POSTs)
	req, _ := http.NewRequest(http.MethodPut, r.url+"/api/v1/auth/preferences", bytes.NewReader([]byte("preferred_locale=fi")))
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	if res, err := c.Do(req); err != nil || res.StatusCode != http.StatusUnsupportedMediaType {
		t.Fatalf("form: %v %v", res, err)
	}
	if len(prefs.loc) != 0 {
		t.Fatalf("a refused PUT stored something: %v", prefs.loc)
	}
}

func TestPreferencesNeedSession(t *testing.T) {
	r, prefs := newPRig(t, "", true)
	if got := r.call(t, nil, http.MethodPut, "preferences", `{"preferred_locale":"fi"}`); got.code != http.StatusUnauthorized {
		t.Fatalf("no session: %d %s", got.code, got.raw)
	}
	// a forged cookie is no session either
	req, _ := http.NewRequest(http.MethodPut, r.url+"/api/v1/auth/preferences", strings.NewReader(`{"preferred_locale":"fi"}`))
	req.Header.Set("Content-Type", "application/json")
	req.AddCookie(&http.Cookie{Name: "spool_session", Value: "eyJ2IjoxfQ.forged", HttpOnly: true, Secure: true})
	if res, err := http.DefaultClient.Do(req); err != nil || res.StatusCode != http.StatusUnauthorized {
		t.Fatalf("forged: %v %v", res, err)
	}
	if len(prefs.loc) != 0 {
		t.Fatalf("stored without a session: %v", prefs.loc)
	}
	// CONTROL: the same request with a real session is accepted.
	c := browser(t)
	r.signedIn(t, c, "person@example.com")
	if got := r.call(t, c, http.MethodPut, "preferences", `{"preferred_locale":"fi"}`); got.code != http.StatusOK {
		t.Fatalf("control: %d %s", got.code, got.raw)
	}
}

// A session with no registered human (no Registrar wired) has nowhere to keep it.
func TestPreferencesWithoutHumanIs409(t *testing.T) {
	r, _ := newPRig(t, "", false)
	c := browser(t)
	r.signedIn(t, c, "person@example.com")
	if got := r.call(t, c, http.MethodPut, "preferences", `{"preferred_locale":"fi"}`); got.code != http.StatusConflict || got.body["error"] != "no_human" {
		t.Fatalf("%d %s", got.code, got.raw)
	}
	if got := r.call(t, c, http.MethodGet, "session", ""); got.code != http.StatusOK || got.body["preferred_locale"] != nil {
		t.Fatalf("session: %d %s", got.code, got.raw)
	}
}

// The verify link carries the request locale as a prefix, except the default.
func TestRegisterMailFollowsRequestLocale(t *testing.T) {
	r, _ := newPRig(t, "", true) // default en (cnf / i18n.DefaultLocale)
	cases := []struct {
		email  string
		hdr    []string
		locale string
		prefix string
	}{
		{"a@example.com", nil, "en", ""},
		{"b@example.com", []string{"X-Locale", "fi"}, "fi", "/fi"},
		{"c@example.com", []string{"Accept-Language", "sv-SE,sv;q=0.9"}, "sv", "/sv"},
		{"d@example.com", []string{"X-Locale", "he", "Accept-Language", "sv-SE"}, "he", "/he"},
		{"e@example.com", []string{"Accept-Language", "de-DE"}, "en", ""},
	}
	for _, c := range cases {
		got := r.call(t, nil, http.MethodPost, "register", jsonBody(map[string]string{"email": c.email, "password": pwA}), c.hdr...)
		if got.code != http.StatusAccepted {
			t.Fatalf("%s: %d %s", c.email, got.code, got.raw)
		}
		m := r.lastMail(t, mail.TemplateEmailVerification)
		if m.To != c.email || m.Locale != c.locale || !strings.Contains(m.TextBody, "\nhttp://app.example.test"+c.prefix+"/verify-email?token=") {
			t.Errorf("%s: locale=%s body:\n%s", c.email, m.Locale, m.TextBody)
		}
		cred, _ := r.store.GetCredential(context.Background(), c.email)
		if cred.Locale != c.locale {
			t.Errorf("%s: stored registration locale %q", c.email, cred.Locale)
		}
	}
}

// DefaultLocale is cnf: with "en" the English link has no prefix and bg has one.
func TestDefaultLocaleIsConfigurable(t *testing.T) {
	r, _ := newPRig(t, "en", true)
	r.call(t, nil, http.MethodPost, "register", jsonBody(map[string]string{"email": "a@example.com", "password": pwA}))
	if m := r.lastMail(t, mail.TemplateEmailVerification); m.Locale != "en" || !strings.Contains(m.TextBody, "\nhttp://app.example.test/verify-email?token=") {
		t.Fatalf("en default: %s %s", m.Locale, m.TextBody)
	}
	r.call(t, nil, http.MethodPost, "register", jsonBody(map[string]string{"email": "b@example.com", "password": pwA}), "X-Locale", "bg")
	if m := r.lastMail(t, mail.TemplateEmailVerification); m.Locale != "bg" || !strings.Contains(m.TextBody, "\nhttp://app.example.test/bg/verify-email?token=") {
		t.Fatalf("bg under en default: %s %s", m.Locale, m.TextBody)
	}
}

// Reset mail: the human's pick > the registration locale > the request.
func TestResetMailLocalePrecedence(t *testing.T) {
	r, _ := newPRig(t, "", true)
	c := browser(t)
	// registered in fi
	if got := r.call(t, nil, http.MethodPost, "register", jsonBody(map[string]string{"email": "p@example.com", "password": pwA}), "X-Locale", "fi"); got.code != http.StatusAccepted {
		t.Fatal(got.raw)
	}
	if got := r.post(t, nil, "email/verify", map[string]string{"token": r.lastToken(t, mail.TemplateEmailVerification), "password": pwA}); got.code != http.StatusOK {
		t.Fatal(got.raw)
	}
	// 1) no human pick yet: the registration locale beats the request's
	r.call(t, nil, http.MethodPost, "password/forgot", `{"email":"p@example.com"}`, "X-Locale", "en")
	if m := r.lastMail(t, mail.TemplatePasswordReset); m.Locale != "fi" || !strings.Contains(m.TextBody, "/fi/reset-password?token=") {
		t.Fatalf("registration locale: %s\n%s", m.Locale, m.TextBody)
	}
	// 2) the human picks uk on the settings page: it wins
	if got := r.post(t, c, "login", map[string]string{"email": "p@example.com", "password": pwA, "tenant": "acme"}); got.code != http.StatusOK {
		t.Fatal(got.raw)
	}
	if got := r.call(t, c, http.MethodPut, "preferences", `{"preferred_locale":"uk"}`); got.code != http.StatusOK {
		t.Fatal(got.raw)
	}
	r.advance(2 * time.Minute) // past the per-account mail floor
	r.call(t, nil, http.MethodPost, "password/forgot", `{"email":"p@example.com"}`, "X-Locale", "en")
	if m := r.lastMail(t, mail.TemplatePasswordReset); m.Locale != "uk" || !strings.Contains(m.TextBody, "/uk/reset-password?token=") {
		t.Fatalf("human pick: %s\n%s", m.Locale, m.TextBody)
	}
	// 3) a credential with no stored locale (registered before rdb 0017) follows the request
	_, _ = r.store.CreateCredential(context.Background(), auth.Credential{Subject: "old@example.com", PasswordHash: mustHash(t, pwA)}, r.now())
	r.call(t, nil, http.MethodPost, "password/forgot", `{"email":"old@example.com"}`, "X-Locale", "lt")
	if m := r.lastMail(t, mail.TemplatePasswordReset); m.To != "old@example.com" || m.Locale != "lt" || !strings.Contains(m.TextBody, "/lt/reset-password?token=") {
		t.Fatalf("request locale: %s\n%s", m.Locale, m.TextBody)
	}
}

// Topic e1f8f797: link_previews is the person's own switch for the preview
// card under a message that links a topic or a message. Kept on the account
// like the other layout keys: only on / off, null clears, independent of
// the others; GET /session and the native login answer carry it. On is the
// default (null = never picked = on).
func TestPreferencesLinkPreviews(t *testing.T) {
	if auth.ViewPrefs[auth.PrefLinkPreviews][0] != "on" {
		t.Fatalf("default drifted: %v", auth.ViewPrefs[auth.PrefLinkPreviews])
	}
	r, _ := newPRig(t, "", true)
	c := browser(t)
	r.signedIn(t, c, "person@example.com")
	if got := r.call(t, c, http.MethodGet, "session", ""); got.body["link_previews"] != nil {
		t.Fatalf("session before: %s", got.raw)
	} else if _, ok := got.body["link_previews"]; !ok {
		t.Fatalf("session must answer link_previews null: %s", got.raw)
	}
	got := r.call(t, c, http.MethodPut, "preferences", `{"link_previews":"off"}`)
	if got.code != http.StatusOK || len(got.body) != 1 || got.body["link_previews"] != "off" {
		t.Fatalf("put: %d %s", got.code, got.raw)
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); got.body["link_previews"] != "off" || got.body["close_buttons"] != nil {
		t.Fatalf("session after: %s", got.raw)
	}
	if got := r.post(t, browser(t), "login", map[string]string{"email": "person@example.com", "password": pwA, "tenant": "acme"}); got.code != http.StatusOK || got.body["link_previews"] != "off" {
		t.Fatalf("login answer: %d %s", got.code, got.raw)
	}
	for _, body := range []string{`{"link_previews":"no"}`, `{"link_previews":"On"}`, `{"link_previews":""}`, `{"link_previews":true}`} {
		if got := r.call(t, c, http.MethodPut, "preferences", body); got.code != http.StatusBadRequest || got.body["error"] != "unsupported_link_previews" {
			t.Errorf("%s: %d %s", body, got.code, got.raw)
		}
	}
	got = r.call(t, c, http.MethodPut, "preferences", `{"link_previews":null}`)
	if got.code != http.StatusOK || got.body["link_previews"] != nil || len(got.body) != 1 {
		t.Fatalf("clear: %d %s", got.code, got.raw)
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); got.body["link_previews"] != nil {
		t.Fatalf("session after clear: %s", got.raw)
	}
}

// SPL-1609 (owner HUM-10 t1 51363151): email_client and phone_app are the
// person's own choice of the app an email address or a phone number in a
// message opens. Kept on the account like the other layout keys: only their
// listed values, null clears, independent of each other; GET /session and the
// native login answer carry them. Never picked = null = the WUI default
// (Gmail in the browser, WhatsApp), the first value of each list.
func TestPreferencesContactLinks(t *testing.T) {
	if auth.ViewPrefs[auth.PrefEmailClient][0] != "gmail" || auth.ViewPrefs[auth.PrefPhoneApp][0] != "whatsapp" {
		t.Fatalf("defaults drifted: %v %v", auth.ViewPrefs[auth.PrefEmailClient], auth.ViewPrefs[auth.PrefPhoneApp])
	}
	r, _ := newPRig(t, "", true)
	c := browser(t)
	r.signedIn(t, c, "person@example.com")
	got := r.call(t, c, http.MethodGet, "session", "")
	for _, k := range []string{"email_client", "phone_app"} {
		if v, ok := got.body[k]; !ok || v != nil {
			t.Fatalf("session must answer %s null: %s", k, got.raw)
		}
	}
	got = r.call(t, c, http.MethodPut, "preferences", `{"email_client":"outlook-web"}`)
	if got.code != http.StatusOK || len(got.body) != 1 || got.body["email_client"] != "outlook-web" {
		t.Fatalf("put email: %d %s", got.code, got.raw)
	}
	got = r.call(t, c, http.MethodPut, "preferences", `{"phone_app":"viber"}`)
	if got.code != http.StatusOK || len(got.body) != 1 || got.body["phone_app"] != "viber" {
		t.Fatalf("put phone: %d %s", got.code, got.raw)
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); got.body["email_client"] != "outlook-web" || got.body["phone_app"] != "viber" || got.body["link_previews"] != nil {
		t.Fatalf("session after: %s", got.raw)
	}
	if got := r.post(t, browser(t), "login", map[string]string{"email": "person@example.com", "password": pwA, "tenant": "acme"}); got.code != http.StatusOK ||
		got.body["email_client"] != "outlook-web" || got.body["phone_app"] != "viber" {
		t.Fatalf("login answer: %d %s", got.code, got.raw)
	}
	for k, bad := range map[string][]string{
		"email_client": {`"Gmail"`, `"proton"`, `""`, `true`},
		"phone_app":    {`"WhatsApp"`, `"skype"`, `""`, `1`},
	} {
		for _, v := range bad {
			body := `{"` + k + `":` + v + `}`
			if got := r.call(t, c, http.MethodPut, "preferences", body); got.code != http.StatusBadRequest || got.body["error"] != "unsupported_"+k {
				t.Errorf("%s: %d %s", body, got.code, got.raw)
			}
		}
	}
	got = r.call(t, c, http.MethodPut, "preferences", `{"email_client":null,"phone_app":null}`)
	if got.code != http.StatusOK || got.body["email_client"] != nil || got.body["phone_app"] != nil || len(got.body) != 2 {
		t.Fatalf("clear: %d %s", got.code, got.raw)
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); got.body["email_client"] != nil || got.body["phone_app"] != nil {
		t.Fatalf("session after clear: %s", got.raw)
	}
}

// Spec 097 section 11.8.2, row T16: the remembered Calendar filter is kept per
// member AND workspace (tenant_memberships.settings, rdb 0078), never on the
// humans row. PUT then GET session returns it in that workspace and not in
// another; null clears it; a bad shape is 400 unsupported_calendar_filter; a
// session with no active workspace stores nothing. On memory and, with
// SPOOL_TEST_PG_DSN, Postgres. RED CONTROL: write it for the human instead of
// the membership and the other-workspace case fails.
func TestPreferencesCalendarFilter(t *testing.T) {
	for name, st := range fenceStores(t) {
		t.Run(name, func(t *testing.T) { calendarFilterCase(t, st) })
	}
}

func calendarFilterCase(t *testing.T, st fenceStore) {
	ctx, now := context.Background(), time.Now()
	id := func() string {
		b := make([]byte, 4)
		rand.Read(b) //nolint:errcheck
		return hex.EncodeToString(b)
	}
	wsA, wsB, wsC := "t"+id(), "t"+id(), "t"+id()
	for _, tid := range []string{wsA, wsB, wsC} {
		pub, _, _ := ed25519.GenerateKey(nil)
		if err := st.CreateTenant(ctx, store.Tenant{ID: tid, RootPubKey: pub}); err != nil {
			t.Fatal(err)
		}
	}
	hooks := store.AuthHooks{H: st, Policy: store.AdmitPolicy{BootstrapOwner: true}}
	h := calendarFilterHandler(t, hooks)
	who := auth.Identity{Provider: "google", Subject: "cal-" + id()}
	who.Email = who.Subject + "@example.com"
	cookie := func(tenant string) *http.Cookie {
		t.Helper()
		hum, err := hooks.Register(ctx, who, tenant)
		if err != nil {
			t.Fatalf("register %q: %v", tenant, err)
		}
		return auth.MintSessionCookie(h, auth.Session{V: 1, Provider: who.Provider, Subject: who.Subject,
			Email: who.Email, HumanID: hum, Tenant: tenant, IssuedAt: now.Unix(), Exp: now.Add(time.Hour).Unix()})
	}
	filter := func(ck *http.Cookie) string {
		t.Helper()
		code, body := fenceCall(h, ck, http.MethodGet, "/api/v1/auth/session", "")
		var out map[string]json.RawMessage
		if code != http.StatusOK || json.Unmarshal([]byte(body), &out) != nil {
			t.Fatalf("session: %d %s", code, body)
		}
		if v, ok := out["calendar_filter"]; ok {
			return string(v)
		}
		t.Fatalf("session has no calendar_filter claim: %s", body)
		return ""
	}
	put := func(ck *http.Cookie, body string) (int, string) {
		return fenceCall(h, ck, http.MethodPut, "/api/v1/auth/preferences", body)
	}

	// No active workspace (no membership yet): answered, but not stored.
	noWS := cookie("")
	if code, body := put(noWS, `{"calendar_filter":{"tags":["1a2b3c4d"]}}`); code != http.StatusOK || strings.Contains(body, "calendar_filter") {
		t.Fatalf("no workspace: %d %s, want 200 and no calendar_filter echoed", code, body)
	}
	ckA, ckB, ckC := cookie(wsA), cookie(wsB), cookie(wsC)
	if got := filter(ckC); got != "null" {
		t.Fatalf("a filter put with no active workspace was stored: %s", got)
	}

	const want = `{"tags":["1a2b3c4d","5e6f7a8b"],"labels":["bug"]}`
	if code, body := put(ckA, `{"calendar_filter":`+want+`}`); code != http.StatusOK || !strings.Contains(body, want) {
		t.Fatalf("put in A: %d %s", code, body)
	}
	if got := filter(ckA); got != want {
		t.Fatalf("session in A: %s, want %s", got, want)
	}
	if got := filter(ckB); got != "null" {
		t.Fatalf("the filter of A leaked into workspace B: %s", got)
	}
	// "none" alone, a missing list is empty.
	if code, body := put(ckB, `{"calendar_filter":{"tags":["none"]}}`); code != http.StatusOK {
		t.Fatalf("put none in B: %d %s", code, body)
	}
	if got := filter(ckB); got != `{"tags":["none"],"labels":[]}` {
		t.Fatalf("session in B: %s", got)
	}
	if got := filter(ckA); got != want {
		t.Fatalf("B's put moved A: %s", got)
	}

	for _, bad := range []string{`[]`, `"x"`, `{"tags":["none","1a2b3c4d"]}`, `{"tags":["1A2B3C4D"]}`,
		`{"tags":["1a2b3c4d","1a2b3c4d"]}`, `{"labels":["Bug"]}`, `{"labels":[""]}`, `{"tag":["1a2b3c4d"]}`,
		`{"tags":"1a2b3c4d"}`, `{"tags":[` + strings.Repeat(`"1a2b3c4d",`, 20) + `"00000000"]}`} {
		code, body := put(ckA, `{"calendar_filter":`+bad+`}`)
		if code != http.StatusBadRequest || !strings.Contains(body, `"unsupported_calendar_filter"`) {
			t.Errorf("%.60s: %d %s, want 400 unsupported_calendar_filter", bad, code, body)
		}
	}
	if got := filter(ckA); got != want {
		t.Fatalf("a refused put changed A: %s", got)
	}

	// null forgets it, in A only.
	if code, body := put(ckA, `{"calendar_filter":null}`); code != http.StatusOK || !strings.Contains(body, `"calendar_filter":null`) {
		t.Fatalf("clear in A: %d %s", code, body)
	}
	if got := filter(ckA); got != "null" {
		t.Fatalf("session in A after null: %s", got)
	}
	if got := filter(ckB); got != `{"tags":["none"],"labels":[]}` {
		t.Fatalf("A's clear moved B: %s", got)
	}
}

// calendarFilterHandler is a native-enabled hub over the real store hooks.
func calendarFilterHandler(t *testing.T, hooks store.AuthHooks) *auth.Handler {
	t.Helper()
	cfg, err := auth.LoadFrom("lde", map[string]string{"SPOOL_HUB_AUTH_SESSION_KEY": strings.Repeat("k", 32),
		"SPOOL_HUB_AUTH_APP_URL": "http://app.example.test", "SPOOL_HUB_AUTH_COOKIE_SECURE": "false"})
	if err != nil {
		t.Fatal(err)
	}
	h := auth.New(cfg, zerolog.Nop(), auth.Options{Registrar: hooks, Membership: hooks, Preferences: hooks})
	nc, err := auth.LoadNativeFrom("lde", map[string]string{"SPOOL_HUB_AUTH_NATIVE_ENABLED": "true"})
	if err != nil {
		t.Fatal(err)
	}
	if err := h.EnableNative(nc, auth.NativeDeps{Store: auth.NewMemoryCredStore()}); err != nil {
		t.Fatal(err)
	}
	return h
}

// spec 039 FR-014 (SPL-7363, plan row T017d): issues_epics_sort is the Issues
// left panel's epic sort, kept per workspace in the membership override like
// calendar_filter: {col: manual|title|priority|updated|created, dir: asc|desc}
// or null; anything else is 400 unsupported_issues_epics_sort, and the session
// claim answers the stored value (memory and Postgres stores).
func TestPreferencesIssuesEpicsSort(t *testing.T) {
	for name, st := range fenceStores(t) {
		t.Run(name, func(t *testing.T) { issuesEpicsSortCase(t, st) })
	}
}

func issuesEpicsSortCase(t *testing.T, st fenceStore) {
	ctx, now := context.Background(), time.Now()
	id := func() string {
		b := make([]byte, 4)
		rand.Read(b) //nolint:errcheck
		return hex.EncodeToString(b)
	}
	wsA, wsB := "t"+id(), "t"+id()
	for _, tid := range []string{wsA, wsB} {
		pub, _, _ := ed25519.GenerateKey(nil)
		if err := st.CreateTenant(ctx, store.Tenant{ID: tid, RootPubKey: pub}); err != nil {
			t.Fatal(err)
		}
	}
	hooks := store.AuthHooks{H: st, Policy: store.AdmitPolicy{BootstrapOwner: true}}
	h := calendarFilterHandler(t, hooks)
	who := auth.Identity{Provider: "google", Subject: "eps-" + id()}
	who.Email = who.Subject + "@example.com"
	cookie := func(tenant string) *http.Cookie {
		t.Helper()
		hum, err := hooks.Register(ctx, who, tenant)
		if err != nil {
			t.Fatalf("register %q: %v", tenant, err)
		}
		return auth.MintSessionCookie(h, auth.Session{V: 1, Provider: who.Provider, Subject: who.Subject,
			Email: who.Email, HumanID: hum, Tenant: tenant, IssuedAt: now.Unix(), Exp: now.Add(time.Hour).Unix()})
	}
	claim := func(ck *http.Cookie) string {
		t.Helper()
		code, body := fenceCall(h, ck, http.MethodGet, "/api/v1/auth/session", "")
		var out map[string]json.RawMessage
		if code != http.StatusOK || json.Unmarshal([]byte(body), &out) != nil {
			t.Fatalf("session: %d %s", code, body)
		}
		if v, ok := out["issues_epics_sort"]; ok {
			return string(v)
		}
		t.Fatalf("session has no issues_epics_sort claim: %s", body)
		return ""
	}
	put := func(ck *http.Cookie, body string) (int, string) {
		return fenceCall(h, ck, http.MethodPut, "/api/v1/auth/preferences", body)
	}
	ckA, ckB := cookie(wsA), cookie(wsB)
	if got := claim(ckA); got != "null" {
		t.Fatalf("never picked: %s, want null (manual)", got)
	}
	for _, col := range auth.IssuesEpicsSortColumns {
		for _, dir := range auth.IssuesSortDirs {
			want := `{"col":"` + col + `","dir":"` + dir + `"}`
			if code, body := put(ckA, `{"issues_epics_sort":`+want+`}`); code != http.StatusOK || !strings.Contains(body, `"issues_epics_sort":`+want) {
				t.Fatalf("put %s: %d %s", want, code, body)
			}
			if got := claim(ckA); got != want {
				t.Fatalf("session after %s: %s", want, got)
			}
		}
	}
	const kept = `{"col":"priority","dir":"asc"}`
	if code, body := put(ckA, `{"issues_epics_sort":`+kept+`}`); code != http.StatusOK {
		t.Fatalf("put kept: %d %s", code, body)
	}
	if got := claim(ckB); got != "null" {
		t.Fatalf("A's epic sort leaked into workspace B: %s", got)
	}
	// The C2 red control: "rank" is no epic sort.
	for _, bad := range []string{`{"col":"rank","dir":"asc"}`, `{"col":"key","dir":"asc"}`, `{"col":"manual","dir":"up"}`,
		`{"col":"manual"}`, `{"col":"title","dir":"asc","x":1}`, `{"col":"Title","dir":"asc"}`, `[]`, `"manual"`, `{}`} {
		code, body := put(ckA, `{"issues_epics_sort":`+bad+`}`)
		if code != http.StatusBadRequest || !strings.Contains(body, `"unsupported_issues_epics_sort"`) {
			t.Errorf("%s: %d %s, want 400 unsupported_issues_epics_sort", bad, code, body)
		}
	}
	if got := claim(ckA); got != kept {
		t.Fatalf("a refused put changed A: %s", got)
	}
	// It is its own key: issues_sort does not move it, nor it issues_sort.
	if code, body := put(ckA, `{"issues_sort":{"col":"key","dir":"desc"}}`); code != http.StatusOK || strings.Contains(body, "issues_epics_sort") {
		t.Fatalf("put issues_sort: %d %s", code, body)
	}
	if got := claim(ckA); got != kept {
		t.Fatalf("issues_sort moved issues_epics_sort: %s", got)
	}
	// null forgets it (back to manual), in A only.
	if code, body := put(ckA, `{"issues_epics_sort":null}`); code != http.StatusOK || !strings.Contains(body, `"issues_epics_sort":null`) {
		t.Fatalf("clear: %d %s", code, body)
	}
	if got := claim(ckA); got != "null" {
		t.Fatalf("session after null: %s", got)
	}
}

// The native login answer carries the issues_epics_sort claim too (null when
// never picked), like GET /session.
func TestPreferencesIssuesEpicsSortNativeLogin(t *testing.T) {
	r, _ := newPRig(t, "", true)
	r.signedIn(t, browser(t), "person@example.com")
	got := r.post(t, browser(t), "login", map[string]string{"email": "person@example.com", "password": pwA, "tenant": "acme"})
	if got.code != http.StatusOK {
		t.Fatalf("login: %d %s", got.code, got.raw)
	}
	if v, ok := got.body["issues_epics_sort"]; !ok || v != nil {
		t.Fatalf("login answer must carry issues_epics_sort null: %s", got.raw)
	}
}

// SPL-8708 (owner HUM-10 t1 5cf02e4f, spec 078 section 3.6): pane_arrangement
// is the person's default for where the topic pane sits on a desktop, beside
// the list (side) or below it (stacked). Kept on the account like the other
// layout keys: only its listed values, null clears; GET /session and the
// native login answer carry it. Never picked = null = side.
func TestPreferencesPaneArrangement(t *testing.T) {
	if got := auth.ViewPrefs[auth.PrefPaneArrangement]; len(got) != 2 || got[0] != "side" || got[1] != "stacked" {
		t.Fatalf("values drifted: %v", got)
	}
	r, _ := newPRig(t, "", true)
	c := browser(t)
	r.signedIn(t, c, "person@example.com")
	got := r.call(t, c, http.MethodGet, "session", "")
	if v, ok := got.body["pane_arrangement"]; !ok || v != nil {
		t.Fatalf("session must answer pane_arrangement null: %s", got.raw)
	}
	got = r.call(t, c, http.MethodPut, "preferences", `{"pane_arrangement":"stacked"}`)
	if got.code != http.StatusOK || len(got.body) != 1 || got.body["pane_arrangement"] != "stacked" {
		t.Fatalf("put: %d %s", got.code, got.raw)
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); got.body["pane_arrangement"] != "stacked" || got.body["composer_position"] != nil {
		t.Fatalf("session after: %s", got.raw)
	}
	if got := r.post(t, browser(t), "login", map[string]string{"email": "person@example.com", "password": pwA, "tenant": "acme"}); got.code != http.StatusOK ||
		got.body["pane_arrangement"] != "stacked" {
		t.Fatalf("login answer: %d %s", got.code, got.raw)
	}
	for _, v := range []string{`"Stacked"`, `"bottom"`, `"right"`, `""`, `true`, `1`} {
		body := `{"pane_arrangement":` + v + `}`
		if got := r.call(t, c, http.MethodPut, "preferences", body); got.code != http.StatusBadRequest || got.body["error"] != "unsupported_pane_arrangement" {
			t.Errorf("%s: %d %s", body, got.code, got.raw)
		}
	}
	got = r.call(t, c, http.MethodPut, "preferences", `{"pane_arrangement":null}`)
	if got.code != http.StatusOK || got.body["pane_arrangement"] != nil || len(got.body) != 1 {
		t.Fatalf("clear: %d %s", got.code, got.raw)
	}
	if got = r.call(t, c, http.MethodGet, "session", ""); got.body["pane_arrangement"] != nil {
		t.Fatalf("session after clear: %s", got.raw)
	}
}
