package hub_test

import (
	"encoding/json"
	"go/ast"
	"go/parser"
	"go/token"
	"path/filepath"
	"reflect"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"testing"
)

// The fleet load reference gate (spec 074 section 14 item 4, SPL-7496): the
// route gate checks that /v1/operator/fleet-load is documented, not what it
// carries. This one reads the source: every field of the PATCH request
// (fleetLoadPatchReq) is a property of the documented request body, and every
// field of the answer (store.FleetLoad, plus source / stored / defaults) is
// named in the 200 description of GET and PATCH, so a new field (slots, slot)
// cannot ship undocumented.

// jsonTags answers the json names of the fields of struct typ in the non-test
// files of dir, in source order.
func jsonTags(t *testing.T, dir, typ string) []string {
	t.Helper()
	names, err := filepath.Glob(filepath.Join(dir, "*.go"))
	if err != nil {
		t.Fatal(err)
	}
	fset := token.NewFileSet()
	for _, n := range names {
		if strings.HasSuffix(n, "_test.go") {
			continue
		}
		f, err := parser.ParseFile(fset, n, nil, parser.SkipObjectResolution)
		if err != nil {
			t.Fatal(err)
		}
		var out []string
		found := false
		ast.Inspect(f, func(x ast.Node) bool {
			ts, ok := x.(*ast.TypeSpec)
			if !ok || ts.Name.Name != typ {
				return true
			}
			st, ok := ts.Type.(*ast.StructType)
			if !ok {
				return false
			}
			found = true
			for _, fl := range st.Fields.List {
				if fl.Tag == nil {
					continue
				}
				raw, _ := strconv.Unquote(fl.Tag.Value)
				name, _, _ := strings.Cut(reflect.StructTag(raw).Get("json"), ",")
				if name != "" && name != "-" {
					out = append(out, name)
				}
			}
			return false
		})
		if found {
			return out
		}
	}
	t.Fatalf("type %s not found in %s", typ, dir)
	return nil
}

type fleetLoadOp struct {
	RequestBody struct {
		Content map[string]struct {
			Schema struct {
				Properties map[string]json.RawMessage `json:"properties"`
			} `json:"schema"`
		} `json:"content"`
	} `json:"requestBody"`
	Responses map[string]struct {
		Description string `json:"description"`
	} `json:"responses"`
}

func fleetLoadOps(t *testing.T) map[string]fleetLoadOp {
	t.Helper()
	var doc struct {
		Paths map[string]map[string]fleetLoadOp `json:"paths"`
	}
	if err := json.Unmarshal(openapiJSON, &doc); err != nil {
		t.Fatal(err)
	}
	ops := doc.Paths["/v1/operator/fleet-load"]
	if ops == nil {
		t.Fatal("openapi.json has no /v1/operator/fleet-load")
	}
	return ops
}

func TestOpenAPIFleetLoadPatchBody(t *testing.T) {
	props := fleetLoadOps(t)["patch"].RequestBody.Content["application/json"].Schema.Properties
	for _, f := range jsonTags(t, ".", "fleetLoadPatchReq") {
		if _, ok := props[f]; !ok {
			t.Errorf("PATCH /v1/operator/fleet-load: request field %q is not a property of the documented body", f)
		}
	}
	var slots struct {
		Type  string `json:"type"`
		Items struct {
			Required   []string                   `json:"required"`
			Properties map[string]json.RawMessage `json:"properties"`
		} `json:"items"`
	}
	if err := json.Unmarshal(props["slots"], &slots); err != nil || slots.Type != "array" {
		t.Fatalf("PATCH body slots: want an array schema, got %s (%v)", props["slots"], err)
	}
	for _, f := range jsonTags(t, filepath.Join("..", "store"), "FleetLoadSlot") {
		if _, ok := slots.Items.Properties[f]; !ok {
			t.Errorf("PATCH body slots[]: slot field %q is not documented", f)
		}
	}
	for _, f := range []string{"name", "from", "to"} {
		if !slices.Contains(slots.Items.Required, f) {
			t.Errorf("PATCH body slots[]: %q is not required", f)
		}
	}
}

func TestOpenAPIFleetLoadAnswer(t *testing.T) {
	ops := fleetLoadOps(t)
	fields := append(jsonTags(t, filepath.Join("..", "store"), "FleetLoad"), "source", "stored", "defaults")
	for _, m := range []string{"get", "patch"} {
		d := ops[m].Responses["200"].Description
		for _, f := range fields {
			if !regexp.MustCompile(`\b` + regexp.QuoteMeta(f) + `\b`).MatchString(d) {
				t.Errorf("%s /v1/operator/fleet-load 200: answer field %q is not named in the description", m, f)
			}
		}
	}
}
