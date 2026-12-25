package action

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"regexp"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// ViewArgs is one saved-view request (spec 209 section 8, row C1): the verb
// `spool view` and the MCP tool spool_view share. The views are this box's
// (box:<box>, Q5 = B): every agent on the box shares them, and a person's view
// is not_found here.
type ViewArgs struct {
	Op    string            `json:"op"`              // list | save | run | delete
	View  string            `json:"view,omitempty"`  // run, delete: the view's name or view_id
	Name  string            `json:"name,omitempty"`  // save
	Q     string            `json:"q,omitempty"`     // save: the search line
	Sort  string            `json:"sort,omitempty"`  // save: newest (default) | relevance
	Types string            `json:"types,omitempty"` // save: a comma list of search kinds
	Hub   *hubclient.Client `json:"-"`               // nil = hubclient.New(cfg)
}

func (in ViewArgs) check() error {
	switch in.Op {
	case "list":
	case "save":
		if strings.TrimSpace(in.Name) == "" || strings.TrimSpace(in.Q) == "" {
			return errors.New("save needs a name and a search line (q)")
		}
	case "run", "delete":
		if strings.TrimSpace(in.View) == "" {
			return fmt.Errorf("%s needs the view's name or id", in.Op)
		}
	default:
		return errors.New("op must be list, save, run or delete")
	}
	return nil
}

// View runs one op and returns the answer object: list {"views": [...]}, save
// {"view": {...}}, run the search's own answer (search-v1), delete
// {"deleted": "<view_id>"}. Hub mode only.
func View(ctx context.Context, cfg *config.Config, in ViewArgs) (json.RawMessage, error) {
	if cfg.HubURL == "" {
		return nil, errors.New("saved views need hub mode ($SPOOL_HUB_URL is not set)")
	}
	if err := in.check(); err != nil {
		return nil, err
	}
	hc := in.Hub
	if hc == nil {
		hc = hubclient.New(cfg)
	}
	sess, err := hc.ViewsSession(ctx)
	if err != nil {
		return nil, err
	}
	defer sess.Close()
	switch in.Op {
	case "list":
		return sess.ListViews(ctx)
	case "save":
		return sess.SaveView(ctx, hubclient.SavedViewIn{Name: in.Name, Q: in.Q, Sort: in.Sort, Types: in.Types})
	}
	v, err := findView(ctx, sess, in.View)
	if err != nil {
		return nil, err
	}
	if in.Op == "run" {
		out, err := sess.Search(ctx, viewLine(v), v.Sort)
		return out, searchRefusal(v, err)
	}
	if err := sess.DeleteView(ctx, v.ViewID); err != nil {
		return nil, err
	}
	return json.Marshal(map[string]string{"deleted": v.ViewID})
}

// searchRefusal says a closed search door in plain words: GET /v1/view/search
// takes a person's session only, so an agent token is refused there (the gap
// of spec 209 section 8; what an agent may search is the owner's decision).
func searchRefusal(v hubclient.SavedView, err error) error {
	var he *hubclient.HubError
	if errors.As(err, &he) && he.Token == "view_door" {
		return fmt.Errorf("view %q was not run: the hub's search takes a signed-in person only, not an agent yet; its line is %q: %w",
			v.Name, viewLine(v), err)
	}
	return err
}

// findView is this box's view that ref names: its view_id, else its name as
// the hub compares names (store.ViewNameKey: case and accents folded). None is
// the hub's own 404 not_found, a person's view included.
func findView(ctx context.Context, sess *hubclient.Session, ref string) (hubclient.SavedView, error) {
	raw, err := sess.ListViews(ctx)
	if err != nil {
		return hubclient.SavedView{}, err
	}
	var l struct {
		Views []hubclient.SavedView `json:"views"`
	}
	if err := json.Unmarshal(raw, &l); err != nil {
		return hubclient.SavedView{}, fmt.Errorf("views answer: %w", err)
	}
	ref = strings.TrimSpace(ref)
	for _, v := range l.Views {
		if strings.EqualFold(v.ViewID, ref) {
			return v, nil
		}
	}
	for _, v := range l.Views {
		if store.ViewNameKey(v.Name) == store.ViewNameKey(ref) {
			return v, nil
		}
	}
	return hubclient.SavedView{}, &hubclient.HubError{Token: "not_found", Status: http.StatusNotFound,
		Detail: fmt.Sprintf("this box has no view %q", ref)}
}

var orWord = regexp.MustCompile(`\sOR\s`)

// viewLine is the line a view runs: its kinds join q as the type: term, the
// only place the hub reads them, exactly as the web UI does (withType in
// csi-spl-wui/src/utils/search-url.ts). type: must sit at the top level, so a
// line with an OR goes in brackets.
func viewLine(v hubclient.SavedView) string {
	if v.Types == "" {
		return v.Q
	}
	if orWord.MatchString(v.Q) {
		return "type:" + v.Types + " (" + v.Q + ")"
	}
	return "type:" + v.Types + " " + v.Q
}
