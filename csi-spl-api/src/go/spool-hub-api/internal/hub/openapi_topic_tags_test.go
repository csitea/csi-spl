package hub_test

import (
	"encoding/json"
	"slices"
	"strings"
	"testing"
)

// The topic tag listing reference gate (SPL-8665, follow-up N1 of SPL-8627):
// topicTagKinds (topic_tags.go) reads kinds= on GET /v1/view/topic-tags,
// where only "all" is taken and any other value is 400 bad_kinds (spec 209
// section 9, A3 note). The route gate checks that the path is documented,
// not what it takes; this one checks the kinds parameter and the 400.

type topicTagsOp struct {
	Parameters []struct {
		In       string `json:"in"`
		Name     string `json:"name"`
		Required bool   `json:"required"`
		Schema   struct {
			Type string   `json:"type"`
			Enum []string `json:"enum"`
		} `json:"schema"`
	} `json:"parameters"`
	Responses map[string]struct {
		Ref         string `json:"$ref"`
		Description string `json:"description"`
	} `json:"responses"`
}

func topicTagsGet(t *testing.T) topicTagsOp {
	t.Helper()
	var doc struct {
		Paths map[string]map[string]topicTagsOp `json:"paths"`
	}
	if err := json.Unmarshal(openapiJSON, &doc); err != nil {
		t.Fatal(err)
	}
	op, ok := doc.Paths["/v1/view/topic-tags"]["get"]
	if !ok {
		t.Fatal("openapi.json has no GET /v1/view/topic-tags")
	}
	return op
}

func TestOpenAPITopicTagsKinds(t *testing.T) {
	op := topicTagsGet(t)
	found := false
	for _, p := range op.Parameters {
		if p.In != "query" || p.Name != "kinds" {
			continue
		}
		found = true
		if p.Required {
			t.Error("GET /v1/view/topic-tags: kinds is required, want optional (absent = channel topics only)")
		}
		if p.Schema.Type != "string" || !slices.Equal(p.Schema.Enum, []string{"all"}) {
			t.Errorf("GET /v1/view/topic-tags: kinds schema = %s %v, want string enum [all]", p.Schema.Type, p.Schema.Enum)
		}
	}
	if !found {
		t.Fatal("GET /v1/view/topic-tags: no query parameter kinds")
	}
}

func TestOpenAPITopicTagsBadKinds(t *testing.T) {
	r, ok := topicTagsGet(t).Responses["400"]
	if !ok {
		t.Fatal("GET /v1/view/topic-tags: no 400 response")
	}
	if r.Ref != "" || !strings.Contains(r.Description, "bad_kinds") {
		t.Errorf("GET /v1/view/topic-tags 400: want its own description naming bad_kinds, got ref %q description %q", r.Ref, r.Description)
	}
}
