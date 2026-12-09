package store

import (
	"context"
	"errors"
	"fmt"
	"maps"
	"slices"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// The vendor split per task kind (spec 115 sections 2 and 3.2, rdb 0163,
// 0178, 0344): for each of eight task kinds, how new agent work of that kind is shared
// across the vendors of AgentKinds, out of 100, and the backup vendor
// that takes over after two failed tries of the main. The main is the one
// vendor with the highest weight.
//
// A workspace sets a kind or leaves it unset; an unset kind reads as the
// spec 115 section 2 row (DefaultSplitKinds), which is also the cnf
// env.box.agent_split_by_kind row. CheckSplitKind applies rdb 0163's CHECKs
// and deferred trigger first, so a bad PATCH is a 400 that names the rule;
// the database stays the last word.

// SplitTaskKinds are the nine task kinds, in the order the WUI shows them.
// The picker's aliases (spec, hard, default) are never stored. reporting
// (spec 177 5.3, rdb 0344) is the Reporter's round: no code, no secrets.
// code_review (SplitReviewKind, spec 115 section 13, rdb 0352) is who
// reviews code: the WUI shows it in its own Code reviews section.
var SplitTaskKinds = []string{"specs_and_docs", "tests", "simple_coding", "complex_coding", "i18n", "secret", "orchestration", "reporting", SplitReviewKind}

// SplitReviewKind is the code reviews row (spec 115 section 13, SPL-7253):
// the shares a reviewer is drawn from, the author's own vendor left out, and
// the backup when none of them can take it. Mistral sits on no review
// (owner HUM-10, t1 91992830, msgs 65a45673 and 591ca574): 0, never the
// backup (rdb 0352).
const SplitReviewKind = "code_review"

// splitSecretKinds are the secret-class kinds: secret, and orchestration
// (dispatching and orchestrating sees every lane's data). They may weigh or
// name as the backup only splitSecretVendors (the data rule, owner msgs
// 803c3b38, 26117740, 474f32a0; orchestration a1e5c678, ff1baf01; agy
// HUM-10 t1 bc110159, msgs 6bc5e849, b846aec4, rdb 0364). qwen and codex
// never.
var (
	splitSecretKinds   = []string{"secret", "orchestration"}
	splitSecretVendors = []string{"claude", "grok", "mistral", "agy"}
)

// SplitKind is one task kind's row.
type SplitKind struct {
	Kind    string
	Weights map[string]int // every vendor of AgentKinds; one left out is 0
	Backup  string
	// Set is false when the workspace has no row for the kind: Weights and
	// Backup are then the default (spec 115 section 2).
	Set       bool
	UpdatedBy string
	UpdatedAt time.Time
}

// Main is the vendor with the strict maximum weight ("" on a tie).
func (k SplitKind) Main() string {
	main, top, tie := "", -1, false
	for _, v := range AgentKinds {
		switch w := k.Weights[v]; {
		case w > top:
			main, top, tie = v, w, false
		case w == top:
			tie = true
		}
	}
	if tie {
		return ""
	}
	return main
}

// DefaultSplitKinds is the spec 115 section 2 table plus the section 13 code_review row (cnf
// env.box.agent_split_by_kind), in SplitTaskKinds order, each Set false.
// Mistral writes no code (owner HUM-10 msg 91bf8278, 2026-10-17): 0 and
// never the backup outside specs_and_docs. agy takes grok's share and backup
// in the coding kinds (owner HUM-10 msg dc673043, SPL-4826). codex takes 15
// of claude's share in tests and simple_coding (owner msg ea50c4b0, spec 161
// Q3 Option B; SPL-5454) and is 0 elsewhere, never in a secret-class kind.
// reporting is agy 100, backup claude: the owner's order agy, claude, grok,
// codex, mistral (spec 177 5.1) is a preference, not a share; the rest of it
// is the takeover ladder (DefaultTakeoverLadder).
func DefaultSplitKinds() []SplitKind {
	row := func(kind, backup string, w map[string]int) SplitKind {
		return SplitKind{Kind: kind, Weights: fullWeights(w), Backup: backup}
	}
	return []SplitKind{
		row("specs_and_docs", "claude", map[string]int{"agy": 80, "mistral": 15, "claude": 5}),
		row("tests", "agy", map[string]int{"claude": 70, "agy": 15, "codex": 15}),
		row("simple_coding", "agy", map[string]int{"claude": 44, "agy": 41, "codex": 15}),
		row("complex_coding", "agy", map[string]int{"claude": 90, "agy": 10}),
		row("i18n", "claude", map[string]int{"agy": 100}),
		row("secret", "grok", map[string]int{"claude": 100}),
		row("orchestration", "grok", map[string]int{"claude": 100}),
		row("reporting", "claude", map[string]int{"agy": 100}),
		// today's cross-vendor rule (owner msg 10ce89de, answer T): agy
		// reviews, claude reviews an agy author (the author's vendor is
		// never drawn, so it falls to the backup)
		row("code_review", "claude", map[string]int{"agy": 100}), // SplitReviewKind
	}
}

// ErrBadSplitKind: a row outside the spec 115 section 2 rules. The wrapped
// text names the rule.
var ErrBadSplitKind = errors.New("store: bad agent split kind")

func badSplitKind(format string, a ...any) error {
	return fmt.Errorf("%w: %s", ErrBadSplitKind, fmt.Sprintf(format, a...))
}

// CheckSplitKind applies the rdb 0163 rules to one row: a known kind and
// known vendors, every weight 0..100 summing to 100, one strict main, a
// backup that is a vendor other than the main, and only claude, grok,
// mistral or agy in a secret-class kind. agy may code (owner HUM-10 msg
// dc673043, rdb 0262) and take secrets (msgs 6bc5e849, b846aec4, rdb 0364).
func CheckSplitKind(k SplitKind) error {
	if !slices.Contains(SplitTaskKinds, k.Kind) {
		return badSplitKind("kind %q is not one of %s", k.Kind, strings.Join(SplitTaskKinds, ", "))
	}
	sum := 0
	for v, w := range k.Weights {
		if !slices.Contains(AgentKinds, v) {
			return badSplitKind("%s: vendor %q is not one of %s", k.Kind, v, strings.Join(AgentKinds, ", "))
		}
		if w < 0 || w > 100 {
			return badSplitKind("%s: %s is %d, want 0..100", k.Kind, v, w)
		}
		sum += w
	}
	if sum != 100 {
		return badSplitKind("%s: the weights sum to %d, want 100", k.Kind, sum)
	}
	main := k.Main()
	if main == "" {
		return badSplitKind("%s: two vendors tie for the highest weight, want one main", k.Kind)
	}
	if !slices.Contains(AgentKinds, k.Backup) {
		return badSplitKind("%s: backup %q is not one of %s", k.Kind, k.Backup, strings.Join(AgentKinds, ", "))
	}
	if k.Backup == main {
		return badSplitKind("%s: the backup is the main (%s)", k.Kind, main)
	}
	if k.Kind == SplitReviewKind && (k.Weights["mistral"] > 0 || k.Backup == "mistral") {
		return badSplitKind("%s: mistral sits on no review, as a share or the backup", k.Kind)
	}
	if slices.Contains(splitSecretKinds, k.Kind) {
		for v, w := range k.Weights {
			if w > 0 && !slices.Contains(splitSecretVendors, v) {
				return badSplitKind("%s: only claude, grok, mistral and agy take secret-class work, %s is %d", k.Kind, v, w)
			}
		}
		if !slices.Contains(splitSecretVendors, k.Backup) {
			return badSplitKind("%s: the backup must be claude, grok, mistral or agy, not %s", k.Kind, k.Backup)
		}
	}
	return nil
}

// fullWeights is w with every vendor of AgentKinds present.
func fullWeights(w map[string]int) map[string]int {
	out := make(map[string]int, len(AgentKinds))
	for _, v := range AgentKinds {
		out[v] = w[v]
	}
	return out
}

// SplitKindPatch replaces the kinds of Set (each whole) and drops the
// workspace's rows of the kinds of Reset, which then read as the default.
type SplitKindPatch struct {
	Set   []SplitKind
	Reset []string
	By    string // the human who changed it
}

// check applies CheckSplitKind to every Set row and refuses an unknown or
// twice-named kind, and an empty patch.
func (p *SplitKindPatch) check() error {
	seen := map[string]bool{}
	for i, k := range p.Set {
		if err := CheckSplitKind(k); err != nil {
			return err
		}
		if seen[k.Kind] {
			return badSplitKind("%s is named twice", k.Kind)
		}
		seen[k.Kind] = true
		p.Set[i].Weights = fullWeights(k.Weights)
	}
	for _, kind := range p.Reset {
		if !slices.Contains(SplitTaskKinds, kind) {
			return badSplitKind("kind %q is not one of %s", kind, strings.Join(SplitTaskKinds, ", "))
		}
		if seen[kind] {
			return badSplitKind("%s is named twice", kind)
		}
		seen[kind] = true
	}
	if len(seen) == 0 {
		return badSplitKind("name at least one kind")
	}
	return nil
}

// SplitKinds is implemented by Memory and Postgres.
type SplitKinds interface {
	// SplitKinds is every kind of SplitTaskKinds, in that order: the
	// workspace's row, or the default with Set false. ErrNotFound: no tenant
	// (Memory; Postgres reads an unknown tenant as all defaults).
	SplitKinds(ctx context.Context, tenant string) ([]SplitKind, error)
	// SetSplitKinds applies p in one transaction; ErrBadSplitKind names a
	// broken rule and nothing is written.
	SetSplitKinds(ctx context.Context, tenant string, p SplitKindPatch, now time.Time) error
}

var (
	_ SplitKinds = (*Memory)(nil)
	_ SplitKinds = (*Postgres)(nil)
)

// mergeSplitKinds lays the stored rows over the defaults.
func mergeSplitKinds(stored map[string]SplitKind) []SplitKind {
	out := DefaultSplitKinds()
	for i, d := range out {
		if k, ok := stored[d.Kind]; ok {
			k.Weights = fullWeights(k.Weights)
			k.Set = true
			out[i] = k
		}
	}
	return out
}

// ---- Memory -----------------------------------------------------------------

func (s *Memory) SplitKinds(_ context.Context, tenant string) ([]SplitKind, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.tenants[tenant]; !ok {
		return nil, ErrNotFound
	}
	stored := map[string]SplitKind{}
	for k, v := range s.splitKinds[tenant] {
		v.Weights = maps.Clone(v.Weights)
		stored[k] = v
	}
	return mergeSplitKinds(stored), nil
}

func (s *Memory) SetSplitKinds(_ context.Context, tenant string, p SplitKindPatch, now time.Time) error {
	if err := p.check(); err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.tenants[tenant]; !ok {
		return ErrNotFound
	}
	if s.splitKinds == nil {
		s.splitKinds = map[string]map[string]SplitKind{}
	}
	if s.splitKinds[tenant] == nil {
		s.splitKinds[tenant] = map[string]SplitKind{}
	}
	for _, k := range p.Set {
		k.Weights = maps.Clone(k.Weights)
		k.UpdatedBy, k.UpdatedAt = p.By, now.UTC()
		s.splitKinds[tenant][k.Kind] = k
	}
	for _, kind := range p.Reset {
		delete(s.splitKinds[tenant], kind)
	}
	return nil
}

// ---- Postgres ---------------------------------------------------------------

func (s *Postgres) SplitKinds(ctx context.Context, tenant string) ([]SplitKind, error) {
	stored := map[string]SplitKind{}
	err := s.queryTenant(ctx, tenant, `SELECT kind, vendor, weight, is_backup, updated_by, updated_at
		FROM tenant_agent_split_kind WHERE tenant_id = $1`, []any{tenant}, func(rows pgx.Rows) error {
		var kind, vendor, by string
		var w int16
		var backup bool
		var at time.Time
		if err := rows.Scan(&kind, &vendor, &w, &backup, &by, &at); err != nil {
			return err
		}
		k, ok := stored[kind]
		if !ok {
			k = SplitKind{Kind: kind, Weights: map[string]int{}}
		}
		k.Weights[vendor] = int(w)
		if backup {
			k.Backup = vendor
		}
		if at.After(k.UpdatedAt) {
			k.UpdatedBy, k.UpdatedAt = by, at.UTC()
		}
		stored[kind] = k
		return nil
	})
	if err != nil {
		return nil, err
	}
	return mergeSplitKinds(stored), nil
}

// SetSplitKinds rewrites the named kinds' rows (one per vendor, zeros
// included) in one transaction; rdb 0163's deferred trigger checks each kind
// at commit, and a CHECK it raises is ErrBadSplitKind.
func (s *Postgres) SetSplitKinds(ctx context.Context, tenant string, p SplitKindPatch, now time.Time) error {
	if err := p.check(); err != nil {
		return err
	}
	kinds := slices.Clone(p.Reset)
	for _, k := range p.Set {
		kinds = append(kinds, k.Kind)
	}
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `DELETE FROM tenant_agent_split_kind WHERE tenant_id = $1 AND kind = ANY($2)`,
			tenant, kinds); err != nil {
			return err
		}
		for _, k := range p.Set {
			for _, v := range AgentKinds {
				if _, err := tx.Exec(ctx, `INSERT INTO tenant_agent_split_kind
					(tenant_id, kind, vendor, weight, is_backup, updated_by, updated_at)
					VALUES ($1, $2, $3, $4, $5, $6, $7)`,
					tenant, k.Kind, v, k.Weights[v], v == k.Backup, p.By, now.UTC()); err != nil {
					return err
				}
			}
		}
		return nil
	})
	var pe *pgconn.PgError
	switch {
	case errors.As(err, &pe) && pe.Code == "23503": // tenant_id REFERENCES tenants
		return ErrNotFound
	case errors.As(err, &pe) && pe.Code == "23514":
		return badSplitKind("%s", pe.Message)
	}
	return err
}
