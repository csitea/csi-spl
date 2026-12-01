package store

import (
	"context"
	"sort"
	"sync"
	"time"
)

// The Memory driver of rdb 0336 keeps its rows beside the store, like
// memBoxFacts; the same bounds as the table CHECKs.

type memVendorLoginTenant struct {
	audit   []VendorLoginAudit
	labels  map[string]string
	pending map[[2]string]VendorLoginPending // (kind, box)
}

var (
	memVendorLoginsMu sync.Mutex
	memVendorLogins   = map[*Memory]map[string]*memVendorLoginTenant{}
)

// memVL is tenant's rows; the caller holds memVendorLoginsMu.
func (s *Memory) memVL(tenant string) *memVendorLoginTenant {
	if memVendorLogins[s] == nil {
		memVendorLogins[s] = map[string]*memVendorLoginTenant{}
	}
	t := memVendorLogins[s][tenant]
	if t == nil {
		t = &memVendorLoginTenant{labels: map[string]string{}, pending: map[[2]string]VendorLoginPending{}}
		memVendorLogins[s][tenant] = t
	}
	return t
}

// AddVendorLoginAudit appends one audit row (VendorLogins).
func (s *Memory) AddVendorLoginAudit(_ context.Context, tenant string, a VendorLoginAudit) error {
	if !a.valid() {
		return ErrVendorLoginRow
	}
	memVendorLoginsMu.Lock()
	defer memVendorLoginsMu.Unlock()
	a.At = a.At.UTC()
	t := s.memVL(tenant)
	t.audit = append(t.audit, a)
	return nil
}

// ListVendorLoginAudit is the newest audit rows first (VendorLogins).
func (s *Memory) ListVendorLoginAudit(_ context.Context, tenant string, limit int) ([]VendorLoginAudit, error) {
	if limit <= 0 || limit > VendorLoginAuditMax {
		limit = VendorLoginAuditMax
	}
	memVendorLoginsMu.Lock()
	defer memVendorLoginsMu.Unlock()
	all := s.memVL(tenant).audit
	out := []VendorLoginAudit{}
	for i := len(all) - 1; i >= 0 && len(out) < limit; i-- {
		out = append(out, all[i])
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].At.After(out[j].At) })
	return out, nil
}

// PutVendorLoginLabel names one account label (VendorLogins).
func (s *Memory) PutVendorLoginLabel(_ context.Context, tenant, label, name, by string, _ time.Time) error {
	if !ValidAccountLabel(label) || !ValidLabelName(name) || !loginActorRe.MatchString(by) {
		return ErrVendorLoginRow
	}
	memVendorLoginsMu.Lock()
	defer memVendorLoginsMu.Unlock()
	s.memVL(tenant).labels[label] = name
	return nil
}

// ListVendorLoginLabels is label -> name (VendorLogins).
func (s *Memory) ListVendorLoginLabels(_ context.Context, tenant string) (map[string]string, error) {
	memVendorLoginsMu.Lock()
	defer memVendorLoginsMu.Unlock()
	out := map[string]string{}
	for k, v := range s.memVL(tenant).labels {
		out[k] = v
	}
	return out, nil
}

// PutVendorLoginPending sets (kind, box)'s waiting op (VendorLogins).
func (s *Memory) PutVendorLoginPending(_ context.Context, tenant string, p VendorLoginPending) error {
	if !p.valid() {
		return ErrVendorLoginRow
	}
	memVendorLoginsMu.Lock()
	defer memVendorLoginsMu.Unlock()
	p.At = p.At.UTC()
	s.memVL(tenant).pending[[2]string{p.Kind, p.Box}] = p
	return nil
}

// ListVendorLoginPending is a box's waiting ops (VendorLogins).
func (s *Memory) ListVendorLoginPending(_ context.Context, tenant, box string) ([]VendorLoginPending, error) {
	memVendorLoginsMu.Lock()
	defer memVendorLoginsMu.Unlock()
	out := []VendorLoginPending{}
	for _, p := range s.memVL(tenant).pending {
		if box == "" || p.Box == box {
			out = append(out, p)
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Box != out[j].Box {
			return out[i].Box < out[j].Box
		}
		return out[i].Kind < out[j].Kind
	})
	return out, nil
}

// DeleteVendorLoginPending drops (kind, box)'s waiting op put at at (VendorLogins).
func (s *Memory) DeleteVendorLoginPending(_ context.Context, tenant, kind, box string, at time.Time) error {
	memVendorLoginsMu.Lock()
	defer memVendorLoginsMu.Unlock()
	k := [2]string{kind, box}
	if p, ok := s.memVL(tenant).pending[k]; ok && p.At.UnixMicro() == at.UnixMicro() {
		delete(s.memVL(tenant).pending, k)
	}
	return nil
}
