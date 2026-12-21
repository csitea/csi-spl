package store

import (
	"context"
	"crypto/ed25519"
	"slices"
	"sort"
	"sync"
	"time"
)

// The Memory driver of rdb 0386 keeps its rows beside the store, like
// memVendorLogins; the same bounds as the table CHECKs.

type memAuthReplicaTenant struct {
	boxes map[string]AuthReplicaBox
	blobs map[string]AuthReplicaBlob
	audit []AuthReplicaAudit
}

var (
	memAuthReplicaMu sync.Mutex
	memAuthReplica   = map[*Memory]map[string]*memAuthReplicaTenant{}
)

// memAR is tenant's rows; the caller holds memAuthReplicaMu.
func (s *Memory) memAR(tenant string) *memAuthReplicaTenant {
	if memAuthReplica[s] == nil {
		memAuthReplica[s] = map[string]*memAuthReplicaTenant{}
	}
	t := memAuthReplica[s][tenant]
	if t == nil {
		t = &memAuthReplicaTenant{boxes: map[string]AuthReplicaBox{}, blobs: map[string]AuthReplicaBlob{}}
		memAuthReplica[s][tenant] = t
	}
	return t
}

// TrustAuthReplicaBox trusts a box (AuthReplica).
func (s *Memory) TrustAuthReplicaBox(_ context.Context, tenant, box, role, by string, at time.Time) error {
	if !validAuthReplicaTrust(box, role, by) {
		return ErrAuthReplicaRow
	}
	memAuthReplicaMu.Lock()
	defer memAuthReplicaMu.Unlock()
	t := s.memAR(tenant)
	if role == AuthReplicaSource {
		for id, b := range t.boxes {
			if id != box && b.Live() && b.Role == AuthReplicaSource {
				return ErrConflict
			}
		}
	}
	old := t.boxes[box]
	t.boxes[box] = AuthReplicaBox{Box: box, Role: role, TrustedBy: by, TrustedAt: at.UTC(),
		DeskRecipient: old.DeskRecipient, DeskPubKey: old.DeskPubKey}
	return nil
}

// RevokeAuthReplicaBox revokes a live trust (AuthReplica).
func (s *Memory) RevokeAuthReplicaBox(_ context.Context, tenant, box, by string, at time.Time) error {
	if !loginBoxRe.MatchString(box) || !loginActorRe.MatchString(by) {
		return ErrAuthReplicaRow
	}
	memAuthReplicaMu.Lock()
	defer memAuthReplicaMu.Unlock()
	t := s.memAR(tenant)
	b, ok := t.boxes[box]
	if !ok || !b.Live() {
		return ErrNotFound
	}
	b.RevokedBy, b.RevokedAt = by, at.UTC()
	t.boxes[box] = b
	return nil
}

// EnrollAuthReplicaBox records a trusted box's desk recipient (AuthReplica).
func (s *Memory) EnrollAuthReplicaBox(_ context.Context, tenant, box, recipient string, pub ed25519.PublicKey) error {
	if !validAuthReplicaEnroll(box, recipient, pub) {
		return ErrAuthReplicaRow
	}
	memAuthReplicaMu.Lock()
	defer memAuthReplicaMu.Unlock()
	t := s.memAR(tenant)
	b, ok := t.boxes[box]
	if !ok || !b.Live() {
		return ErrNotFound
	}
	b.DeskRecipient, b.DeskPubKey = recipient, slices.Clone(pub)
	t.boxes[box] = b
	return nil
}

// GetAuthReplicaBox is one trust (AuthReplica).
func (s *Memory) GetAuthReplicaBox(_ context.Context, tenant, box string) (AuthReplicaBox, error) {
	memAuthReplicaMu.Lock()
	defer memAuthReplicaMu.Unlock()
	b, ok := s.memAR(tenant).boxes[box]
	if !ok {
		return AuthReplicaBox{}, ErrNotFound
	}
	return b, nil
}

// ListAuthReplicaBoxes is every trust, by box (AuthReplica).
func (s *Memory) ListAuthReplicaBoxes(_ context.Context, tenant string) ([]AuthReplicaBox, error) {
	memAuthReplicaMu.Lock()
	defer memAuthReplicaMu.Unlock()
	out := []AuthReplicaBox{}
	for _, b := range s.memAR(tenant).boxes {
		out = append(out, b)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Box < out[j].Box })
	return out, nil
}

// PutAuthReplicaBlob replaces a sealed copy (AuthReplica).
func (s *Memory) PutAuthReplicaBlob(_ context.Context, tenant string, b AuthReplicaBlob, g AuthReplicaGuard) (int64, error) {
	if !b.valid() {
		return 0, ErrAuthReplicaRow
	}
	memAuthReplicaMu.Lock()
	defer memAuthReplicaMu.Unlock()
	var old *AuthReplicaBlob
	if o, ok := s.memAR(tenant).blobs[b.Kind]; ok {
		old = &o
	}
	if err := g.Check(old, &b); err != nil {
		return 0, err
	}
	b.Recipients = slices.Clone(b.Recipients)
	sort.Strings(b.Recipients)
	b.ExpiresAt, b.PublishedAt, b.SignedInAt = b.ExpiresAt.UTC(), b.PublishedAt.UTC(), b.SignedInAt.UTC()
	b.SignIn = nil
	s.memAR(tenant).blobs[b.Kind] = b
	return b.SigninGen, nil
}

// GetAuthReplicaBlob is a sealed copy (AuthReplica).
func (s *Memory) GetAuthReplicaBlob(_ context.Context, tenant, kind string) (AuthReplicaBlob, error) {
	memAuthReplicaMu.Lock()
	defer memAuthReplicaMu.Unlock()
	b, ok := s.memAR(tenant).blobs[kind]
	if !ok {
		return AuthReplicaBlob{}, ErrNotFound
	}
	b.Recipients = slices.Clone(b.Recipients)
	return b, nil
}

// ListAuthReplicaKinds is the kinds of the stored copies (AuthReplica).
func (s *Memory) ListAuthReplicaKinds(_ context.Context, tenant string) ([]string, error) {
	memAuthReplicaMu.Lock()
	defer memAuthReplicaMu.Unlock()
	out := []string{}
	for k := range s.memAR(tenant).blobs {
		out = append(out, k)
	}
	SortAuthReplicaKinds(out)
	return out, nil
}

// AddAuthReplicaAudit appends one audit row (AuthReplica).
func (s *Memory) AddAuthReplicaAudit(_ context.Context, tenant string, a AuthReplicaAudit) error {
	if !a.valid() {
		return ErrAuthReplicaRow
	}
	memAuthReplicaMu.Lock()
	defer memAuthReplicaMu.Unlock()
	a.At = a.At.UTC()
	t := s.memAR(tenant)
	t.audit = append(t.audit, a)
	return nil
}

// ListAuthReplicaAudit is the newest audit rows first (AuthReplica).
func (s *Memory) ListAuthReplicaAudit(_ context.Context, tenant string, limit int) ([]AuthReplicaAudit, error) {
	limit = authReplicaLimit(limit)
	memAuthReplicaMu.Lock()
	defer memAuthReplicaMu.Unlock()
	all := s.memAR(tenant).audit
	out := []AuthReplicaAudit{}
	for i := len(all) - 1; i >= 0 && len(out) < limit; i-- {
		out = append(out, all[i])
	}
	return out, nil
}
