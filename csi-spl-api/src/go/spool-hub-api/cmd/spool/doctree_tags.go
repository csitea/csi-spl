package main

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
)

// The tags of a Qto document (spec 196 section 9.4, SPL-9483), over the hub's
// /v1/workspace/doctree/{doc}/tags routes (internal/hub/wsdoc_tags.go):
//
//	doctree tags <doc>                GET    .../tags          {"doc", "tags"}
//	doctree tag-add <doc> <tag>       POST   .../tags {"tag"}  {"doc", "tags", "added", ...}
//	doctree tag-remove <doc> <slug>   DELETE .../tags/{slug}   {"doc", "tags", "removed", ...}
//
// The hub makes the slug ("#Q4 Plan" -> q4-plan) and holds the limit. A tag
// the document already has, or has not, changes nothing and is no error. A
// refusal exits non-zero with the hub's status and code (dtStatusError), e.g.
// `spool: 400: too_many_tags (...)`.

func dtTags(ctx context.Context, cfg *config.Config, args []string) error {
	fs := newDTFlags("tags", "usage: spool doctree tags <doc>")
	pos, err := fs.parse(args, 1, 1)
	if err != nil {
		return err
	}
	return dtRun(ctx, cfg, func(c *dtClient) ([]byte, error) {
		return c.json(ctx, http.MethodGet, dtDoc(pos[0])+"/tags", nil, nil)
	})
}

func dtTagAdd(ctx context.Context, cfg *config.Config, args []string) error {
	fs := newDTFlags("tag-add", "usage: spool doctree tag-add <doc> <tag>")
	pos, err := fs.parse(args, 2, 2)
	if err != nil {
		return err
	}
	if strings.TrimSpace(pos[1]) == "" {
		return errors.New("tag-add: the tag is empty")
	}
	return dtRun(ctx, cfg, func(c *dtClient) ([]byte, error) {
		return c.json(ctx, http.MethodPost, dtDoc(pos[0])+"/tags", map[string]any{"tag": pos[1]}, nil)
	})
}

// dtTagRemove refuses "", "." and ".." itself: as the last step of the path
// they name another route, never a tag.
func dtTagRemove(ctx context.Context, cfg *config.Config, args []string) error {
	fs := newDTFlags("tag-remove", "usage: spool doctree tag-remove <doc> <slug>")
	pos, err := fs.parse(args, 2, 2)
	if err != nil {
		return err
	}
	switch slug := strings.TrimSpace(pos[1]); slug {
	case "", ".", "..":
		return fmt.Errorf("tag-remove: %q is not a tag", slug)
	}
	return dtRun(ctx, cfg, func(c *dtClient) ([]byte, error) {
		return c.json(ctx, http.MethodDelete, dtDoc(pos[0])+"/tags/"+url.PathEscape(pos[1]), nil, nil)
	})
}
