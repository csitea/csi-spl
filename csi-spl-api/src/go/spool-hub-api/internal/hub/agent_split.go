package hub

import (
	"bytes"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The vendor split per task kind (spec 115 HUB-1, rdb 0163): Workspace
// settings -> Vendor split reads and edits it, and do_spl_agent_split_show
// --kind prints one kind's row for the picker. tenant.settings, like the
// five-column split of PATCH /v1/tenant/settings that it replaces.
//
//	GET   /v1/agent-split -> {tenant_id, vendors, kinds: [{kind, weights, backup, main, set, updated_by, updated_at}],
//	                         review_policy: {same_vendor_fallback, exception_hours, set, updated_by, updated_at}}
//	PATCH /v1/agent-split {kinds: {"<kind>": {weights: {"<vendor>": n}, backup} | null},
//	                       review_policy: {same_vendor_fallback, exception_hours} | null}
//
// Code reviews (spec 115 section 13, SPL-7253): the kind code_review is the
// reviewer shares and backup; review_policy is the rest of that section (the
// same-vendor fallback, the owner exception's hours), null = the default
// again. A PATCH names kinds, review_policy or both; both are checked before
// either is written.
//
// A kind in the PATCH replaces that kind's row whole (a vendor left out is
// 0); null drops the workspace's row, so the kind reads as the spec 115
// section 2 default again. A row outside the section 2 rules (sum 100, one
// main, the backup not the main, secret-class kinds on claude, grok,
// mistral or agy only) is 400 bad_split naming the rule, and nothing is
// written.

type splitKindJSON struct {
	Kind      string         `json:"kind"`
	Weights   map[string]int `json:"weights"`
	Backup    string         `json:"backup"`
	Main      string         `json:"main"`
	Set       bool           `json:"set"`
	UpdatedBy string         `json:"updated_by,omitempty"`
	UpdatedAt *time.Time     `json:"updated_at,omitempty"`
}

type agentSplitKindsBody struct {
	TenantID     string            `json:"tenant_id"`
	Vendors      []string          `json:"vendors"`
	Kinds        []splitKindJSON   `json:"kinds"`
	ReviewPolicy *reviewPolicyJSON `json:"review_policy,omitempty"`
}

type reviewPolicyJSON struct {
	SameVendorFallback bool       `json:"same_vendor_fallback"`
	ExceptionHours     int        `json:"exception_hours"`
	Set                bool       `json:"set"`
	UpdatedBy          string     `json:"updated_by,omitempty"`
	UpdatedAt          *time.Time `json:"updated_at,omitempty"`
}

// reviewPolicyPatchJSON is the PATCH's review_policy.
type reviewPolicyPatchJSON struct {
	SameVendorFallback *bool `json:"same_vendor_fallback"`
	ExceptionHours     *int  `json:"exception_hours"`
}

// splitKindPatchJSON is one kind of the PATCH.
type splitKindPatchJSON struct {
	Weights map[string]int `json:"weights"`
	Backup  string         `json:"backup"`
}

func (s *Server) splitKindsStore(w http.ResponseWriter) (store.SplitKinds, bool) {
	sk, ok := s.o.Store.(store.SplitKinds)
	if !ok {
		writeErr(w, http.StatusNotImplemented, "unsupported", "this hub's store keeps no agent split per kind")
	}
	return sk, ok
}

func (s *Server) writeSplitKinds(w http.ResponseWriter, r *http.Request, tenant string, sk store.SplitKinds) {
	rows, err := sk.SplitKinds(r.Context(), tenant)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "agent split unavailable")
		return
	}
	out := agentSplitKindsBody{TenantID: tenant, Vendors: store.AgentKinds, Kinds: make([]splitKindJSON, 0, len(rows))}
	for _, k := range rows {
		j := splitKindJSON{Kind: k.Kind, Weights: k.Weights, Backup: k.Backup, Main: k.Main(), Set: k.Set, UpdatedBy: k.UpdatedBy}
		if !k.UpdatedAt.IsZero() {
			at := k.UpdatedAt
			j.UpdatedAt = &at
		}
		out.Kinds = append(out.Kinds, j)
	}
	if rp, ok := sk.(store.ReviewPolicies); ok {
		p, err := rp.ReviewPolicy(r.Context(), tenant)
		if err != nil {
			writeErr(w, http.StatusInternalServerError, "internal", "review policy unavailable")
			return
		}
		out.ReviewPolicy = &reviewPolicyJSON{SameVendorFallback: p.SameVendorFallback, ExceptionHours: p.ExceptionHours, Set: p.Set, UpdatedBy: p.UpdatedBy}
		if !p.UpdatedAt.IsZero() {
			at := p.UpdatedAt
			out.ReviewPolicy.UpdatedAt = &at
		}
	}
	writeJSON(w, http.StatusOK, out)
}

// GET /v1/agent-split
func (s *Server) handleAgentSplit(w http.ResponseWriter, r *http.Request) {
	t, _, _, _, ok := s.membersActor(w, r, rbac.TenantSettings)
	if !ok {
		return
	}
	sk, ok := s.splitKindsStore(w)
	if !ok {
		return
	}
	s.writeSplitKinds(w, r, t.ID, sk)
}

// PATCH /v1/agent-split {kinds: {"<kind>": {weights, backup} | null}}
func (s *Server) handlePatchAgentSplit(w http.ResponseWriter, r *http.Request) {
	t, a, _, _, ok := s.membersActor(w, r, rbac.TenantSettings)
	if !ok {
		return
	}
	sk, ok := s.splitKindsStore(w)
	if !ok {
		return
	}
	var body struct {
		Kinds        map[string]json.RawMessage `json:"kinds"`
		ReviewPolicy json.RawMessage            `json:"review_policy"`
	}
	if !decodeMembers(w, r, &body) {
		return
	}
	pol, ok := reviewPolicyPatch(w, sk, body.ReviewPolicy)
	if !ok {
		return
	}
	if len(body.Kinds) > 0 || pol.rp == nil {
		if !s.patchSplitKinds(w, r, t.ID, a.HumanID, sk, body.Kinds) {
			return
		}
	}
	if !s.applyReviewPolicy(w, r, t.ID, a.HumanID, pol) {
		return
	}
	s.writeSplitKinds(w, r, t.ID, sk)
}

// reviewPolicyEdit is a checked review_policy of a PATCH: rp nil = none named.
type reviewPolicyEdit struct {
	rp    store.ReviewPolicies
	reset bool
	p     store.ReviewPolicy
}

// reviewPolicyPatch reads and checks the PATCH's review_policy (null resets
// it; both fields are required, unknown ones refused). ok=false: it already
// answered.
func reviewPolicyPatch(w http.ResponseWriter, sk store.SplitKinds, raw json.RawMessage) (reviewPolicyEdit, bool) {
	var e reviewPolicyEdit
	if len(bytes.TrimSpace(raw)) == 0 {
		return e, true
	}
	rp, ok := sk.(store.ReviewPolicies)
	if !ok {
		writeErr(w, http.StatusNotImplemented, "unsupported", "this hub's store keeps no review policy")
		return e, false
	}
	e.rp = rp
	if string(bytes.TrimSpace(raw)) == "null" {
		e.reset = true
		return e, true
	}
	var in reviewPolicyPatchJSON
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&in); err != nil || in.SameVendorFallback == nil || in.ExceptionHours == nil {
		writeErr(w, http.StatusBadRequest, "bad_split", "review_policy is {same_vendor_fallback: true|false, exception_hours: whole number 1..168} or null")
		return e, false
	}
	e.p = store.ReviewPolicy{SameVendorFallback: *in.SameVendorFallback, ExceptionHours: *in.ExceptionHours}
	if err := store.CheckReviewPolicy(e.p); err != nil {
		writeErr(w, http.StatusBadRequest, "bad_split", strings.TrimPrefix(err.Error(), store.ErrBadReviewPolicy.Error()+": "))
		return e, false
	}
	return e, true
}

// applyReviewPolicy writes a checked review_policy edit, if any. ok=false:
// it already answered.
func (s *Server) applyReviewPolicy(w http.ResponseWriter, r *http.Request, tenant, by string, e reviewPolicyEdit) bool {
	if e.rp == nil {
		return true
	}
	var err error
	if e.reset {
		err = e.rp.ResetReviewPolicy(r.Context(), tenant)
	} else {
		e.p.UpdatedBy = by
		err = e.rp.SetReviewPolicy(r.Context(), tenant, e.p, s.o.Now())
	}
	switch {
	case errors.Is(err, store.ErrBadReviewPolicy):
		writeErr(w, http.StatusBadRequest, "bad_split", strings.TrimPrefix(err.Error(), store.ErrBadReviewPolicy.Error()+": "))
		return false
	case err != nil:
		writeErr(w, http.StatusInternalServerError, "internal", "review policy not saved")
		return false
	}
	s.o.Log.Info().Str("tenant", tenant).Str("by", by).Bool("reset", e.reset).Bool("same_vendor_fallback", e.p.SameVendorFallback).
		Int("exception_hours", e.p.ExceptionHours).Msg("tenant.review_policy_changed")
	return true
}

// patchSplitKinds checks and writes the PATCH's kinds. ok=false: it already
// answered.
func (s *Server) patchSplitKinds(w http.ResponseWriter, r *http.Request, tenant, by string, sk store.SplitKinds, kinds map[string]json.RawMessage) bool {
	p, ok := splitKindPatch(w, kinds)
	if !ok {
		return false
	}
	p.By = by
	err := sk.SetSplitKinds(r.Context(), tenant, p, s.o.Now())
	switch {
	case errors.Is(err, store.ErrBadSplitKind):
		writeErr(w, http.StatusBadRequest, "bad_split", strings.TrimPrefix(err.Error(), store.ErrBadSplitKind.Error()+": "))
		return false
	case err != nil:
		writeErr(w, http.StatusInternalServerError, "internal", "agent split not saved")
		return false
	}
	set := make([]string, 0, len(p.Set))
	for _, k := range p.Set {
		set = append(set, k.Kind+"="+k.Main()+"/"+k.Backup)
	}
	s.o.Log.Info().Str("tenant", tenant).Str("by", by).Strs("set", set).Strs("reset", p.Reset).
		Msg("tenant.agent_split_changed")
	return true
}

// splitKindPatch reads the kinds object: null resets a kind, an object sets
// it (unknown fields refused). The store checks the rules. ok=false: it
// already answered.
func splitKindPatch(w http.ResponseWriter, in map[string]json.RawMessage) (store.SplitKindPatch, bool) {
	var p store.SplitKindPatch
	if len(in) == 0 {
		writeErr(w, http.StatusBadRequest, "bad_split", "kinds names at least one of "+strings.Join(store.SplitTaskKinds, ", "))
		return p, false
	}
	for kind, raw := range in {
		if string(bytes.TrimSpace(raw)) == "null" {
			p.Reset = append(p.Reset, kind)
			continue
		}
		var k splitKindPatchJSON
		dec := json.NewDecoder(bytes.NewReader(raw))
		dec.DisallowUnknownFields()
		if err := dec.Decode(&k); err != nil || k.Weights == nil {
			writeErr(w, http.StatusBadRequest, "bad_split", "kinds."+kind+" is {weights: {<vendor>: whole number 0..100}, backup: <vendor>} or null")
			return p, false
		}
		p.Set = append(p.Set, store.SplitKind{Kind: kind, Weights: k.Weights, Backup: k.Backup})
	}
	return p, true
}

// boxSplitKindJSON is one kind of the box read: the row only, no member
// name and no time.
type boxSplitKindJSON struct {
	Kind    string         `json:"kind"`
	Weights map[string]int `json:"weights"`
	Backup  string         `json:"backup"`
	Set     bool           `json:"set"`
}

// GET /v1/boxes/{box}/agent-split -> {kinds: [{kind, weights, backup, set}]}
// (SPL-10431, spec 115 section 14): the rows of the token's own workspace,
// read-only, for the box's vendor picker (spool agent-split get). set=false
// is the section 2 default, not a saved row. One token, one workspace: the
// tenant is the token's, never one the caller names.
func (s *Server) handleBoxAgentSplit(w http.ResponseWriter, r *http.Request) {
	tenant, _, ok := s.ownBox(w, r)
	if !ok {
		return
	}
	sk, ok := s.splitKindsStore(w)
	if !ok {
		return
	}
	rows, err := sk.SplitKinds(r.Context(), tenant)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "agent split unavailable")
		return
	}
	out := make([]boxSplitKindJSON, 0, len(rows))
	for _, k := range rows {
		out = append(out, boxSplitKindJSON{Kind: k.Kind, Weights: k.Weights, Backup: k.Backup, Set: k.Set})
	}
	writeJSON(w, http.StatusOK, map[string]any{"kinds": out})
}

func (s *Server) agentSplitPreflight(w http.ResponseWriter, r *http.Request) {
	if s.allowOrigin(w, r) {
		h := w.Header()
		h.Set("Access-Control-Allow-Methods", "GET, PATCH")
		h.Set("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Locale")
		h.Set("Access-Control-Max-Age", corsMaxAge)
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) routeAgentSplit(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/agent-split", s.handleAgentSplit)
	mux.HandleFunc("PATCH /v1/agent-split", s.handlePatchAgentSplit)
	mux.HandleFunc("OPTIONS /v1/agent-split", s.agentSplitPreflight)
	mux.HandleFunc("GET /v1/boxes/{box}/agent-split", s.handleBoxAgentSplit)
}
