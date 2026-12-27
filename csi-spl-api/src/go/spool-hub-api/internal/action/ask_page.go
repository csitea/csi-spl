package action

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
)

// askListPages caps the pages one list reads: 4000 x 256 KiB is ~1 GB.
const askListPages = 4000

// askListAll is a list read page by page (SPL-4018): the whole book in one
// frame crossed the CLI's 1 MiB read limit on prd (1644 asks, ~1.56 MB) and
// the socket closed. It asks for a stream (SPL-9765): the hub reads the book
// once and sends every page on the one socket. A hub that does not stream
// answers one page and its next, which is asked for as before; so is the rest
// of a stream whose socket ends halfway (a hub restart). A hub without paging
// answers the whole book with no next.
// A row answered twice (it closed between two reads) keeps its later copy.
// The answer is the hub's first page with every page's asks and no next.
func askListAll(ctx context.Context, hc *hubclient.Client, fleet string, body json.RawMessage) (json.RawMessage, error) {
	var req map[string]any
	if err := json.Unmarshal(body, &req); err != nil {
		return nil, err
	}
	req["page"], req["stream"] = true, true
	b := &askBook{rows: []json.RawMessage{}, at: map[string]int{}}
	for {
		q, err := json.Marshal(req)
		if err != nil {
			return nil, err
		}
		had := b.pages
		err = hc.AskEach(ctx, "list", fleet, q, b.add)
		if err != nil && (b.pages == had || !errors.Is(err, hubclient.ErrUnreachable)) {
			return nil, err
		}
		if b.next == "" {
			b.head["asks"], _ = json.Marshal(compactAsks(b.rows))
			delete(b.head, "next")
			return json.Marshal(b.head)
		}
		req["after"] = b.next
	}
}

// askBook is the list as its pages come in.
type askBook struct {
	head  map[string]json.RawMessage // the first page's answer
	rows  []json.RawMessage
	at    map[string]int // ask_id -> its row
	next  string         // the last page's next; "" = it was the last
	pages int
}

// add takes one page and says whether the hub sends the next one unasked.
func (b *askBook) add(raw json.RawMessage) (bool, error) {
	if b.pages++; b.pages > askListPages {
		return false, fmt.Errorf("ask list: more than %d pages", askListPages)
	}
	page, err := askListPage(raw)
	if err != nil {
		return false, err
	}
	if page.next != "" && page.next == b.next {
		return false, fmt.Errorf("ask list: the hub answered the same page twice (next %q)", page.next)
	}
	if b.head == nil {
		b.head = page.head
	}
	for _, r := range page.asks {
		b.rows = keepLastAsk(b.rows, b.at, r)
	}
	b.next = page.next
	return page.more && page.next != "", nil
}

type askListAnswer struct {
	head map[string]json.RawMessage
	asks []json.RawMessage
	next string
	more bool
}

func askListPage(raw json.RawMessage) (askListAnswer, error) {
	var out askListAnswer
	if err := json.Unmarshal(raw, &out.head); err != nil {
		return askListAnswer{}, fmt.Errorf("ask list: the hub's answer does not decode: %w", err)
	}
	for k, v := range map[string]any{"asks": &out.asks, "next": &out.next, "more": &out.more} {
		if a := out.head[k]; len(a) > 0 {
			if err := json.Unmarshal(a, v); err != nil {
				return askListAnswer{}, fmt.Errorf("ask list: %s do not decode: %w", k, err)
			}
		}
	}
	delete(out.head, "more")
	return out, nil
}

// keepLastAsk appends r, blanking an earlier copy of the same ask_id.
func keepLastAsk(rows []json.RawMessage, at map[string]int, r json.RawMessage) []json.RawMessage {
	var id struct {
		AskID string `json:"ask_id"`
	}
	if json.Unmarshal(r, &id) == nil && id.AskID != "" {
		if i, ok := at[id.AskID]; ok {
			rows[i] = nil
		}
		at[id.AskID] = len(rows)
	}
	return append(rows, r)
}

func compactAsks(rows []json.RawMessage) []json.RawMessage {
	out := []json.RawMessage{}
	for _, r := range rows {
		if r != nil {
			out = append(out, r)
		}
	}
	return out
}
