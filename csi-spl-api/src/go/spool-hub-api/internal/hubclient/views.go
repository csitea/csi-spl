package hubclient

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/url"

	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// SavedView is one saved search of this box (spec 209, contract views-v1
// section 2): the parts the box verbs read.
type SavedView struct {
	ViewID string `json:"view_id"`
	Name   string `json:"name"`
	Q      string `json:"q"`
	Sort   string `json:"sort"`
	Types  string `json:"types"` // "" when the hub sends null
}

// SavedViewIn is the body of a save (POST /v1/views); an empty Sort or Types is
// left out, so the hub's default holds.
type SavedViewIn struct {
	Name  string `json:"name"`
	Q     string `json:"q"`
	Sort  string `json:"sort,omitempty"`
	Types string `json:"types,omitempty"`
}

// ViewsSession dials a one-shot role=cli session for the views calls below;
// the caller closes it. They carry the session's box bearer, so the hub
// answers with the views of this box (box:<box>), never a person's.
func (c *Client) ViewsSession(ctx context.Context) (*Session, error) {
	return c.Dial(ctx, wire.RoleCLI)
}

// ListViews is the hub's {"views": [...]} for this box. A refusal of any call
// here is a *HubError with the route's token.
func (s *Session) ListViews(ctx context.Context) (json.RawMessage, error) {
	var out json.RawMessage
	err := s.rest(ctx, http.MethodGet, "/v1/views", nil, &out)
	return out, err
}

// SaveView stores v at the end of this box's list: the hub's {"view": {...}}.
func (s *Session) SaveView(ctx context.Context, v SavedViewIn) (json.RawMessage, error) {
	body, err := json.Marshal(v)
	if err != nil {
		return nil, err
	}
	var out json.RawMessage
	err = s.rest(ctx, http.MethodPost, "/v1/views", bytes.NewReader(body), &out)
	return out, err
}

// DeleteView removes this box's view id.
func (s *Session) DeleteView(ctx context.Context, id string) error {
	return s.rest(ctx, http.MethodDelete, "/v1/views/"+url.PathEscape(id), nil, nil)
}

// Search is GET /v1/view/search (search-v1 section 1) with this session's box
// bearer: the hub's answer object as it is.
func (s *Session) Search(ctx context.Context, q, sort string) (json.RawMessage, error) {
	v := url.Values{"q": {q}}
	if sort != "" {
		v.Set("sort", sort)
	}
	var out json.RawMessage
	err := s.rest(ctx, http.MethodGet, "/v1/view/search?"+v.Encode(), nil, &out)
	return out, err
}
