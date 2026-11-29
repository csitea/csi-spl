package store

import (
	"context"
	"regexp"
	"slices"
	"strings"
	"time"
)

// The landed commits of an issue (spec 153 3.32, SPL-6827; owner HUM-10, t1
// e3ea5f2a, msg 97314c6b: "... get done and result into features"): the
// Lanes tab's done and feature stages read a lane's landing from the release
// notes, the one row per master commit that workflow 26 ingests on every
// push, with the keys its message cites and the first v-tag that carries it.

// LandedNotesMax caps one read: a window's lanes cite far fewer commits.
const LandedNotesMax = 500

// LandedNotes is the optional read of the Lanes route's done stage.
type LandedNotes interface {
	// LandedNotes is every release note of tenant (any repo) committed at or
	// after since whose issue_keys holds one of keys and whose issue
	// workspace is tenant, newest commit first, at most LandedNotesMax.
	LandedNotes(ctx context.Context, tenant string, keys []string, since time.Time) ([]ReleaseNote, error)
}

// landedCloseKinds are the subject types whose scope key closes an issue:
// the closer's rule (csi-spl-orc issue-close-landed.py TYPES).
var landedCloseKinds = []string{"fix", "feat", "perf", "refactor"}

var landedKeyWordRe = regexp.MustCompile(`\b[A-Z][A-Z0-9]{0,9}-[1-9][0-9]*\b`)

// ClosesIssue reports whether note n closes issue key by the subject half of
// the closer's rule: a fix|feat|perf|refactor subject with the key in its
// scope (the note's area). A "Closes:" trailer is not in the note, so a
// commit that closes only by its trailer is not counted.
func ClosesIssue(n ReleaseNote, key string) bool {
	return slices.Contains(landedCloseKinds, n.Kind) && slices.Contains(landedKeyWordRe.FindAllString(n.Area, -1), key)
}

// LandedNotes is the LandedNotes read over the memory rows.
func (s *Memory) LandedNotes(_ context.Context, tenant string, keys []string, since time.Time) ([]ReleaseNote, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	memReleaseMu.Lock()
	defer memReleaseMu.Unlock()
	out := []ReleaseNote{}
	for _, n := range s.repoReleases(tenant, "") {
		cites := slices.ContainsFunc(n.IssueKeys, func(k string) bool { return slices.Contains(keys, k) })
		if cites && n.IssueTenant == tenant && !n.CommittedAt.Before(since) {
			out = append(out, n)
		}
	}
	slices.SortFunc(out, func(a, b ReleaseNote) int {
		if c := b.CommittedAt.Compare(a.CommittedAt); c != 0 {
			return c
		}
		return strings.Compare(a.SHA, b.SHA)
	})
	return out[:min(len(out), LandedNotesMax)], nil
}

// LandedNotes is the LandedNotes read: one query, the tenant's rows by
// committed_at, the keys by array overlap.
func (s *Postgres) LandedNotes(ctx context.Context, tenant string, keys []string, since time.Time) ([]ReleaseNote, error) {
	if len(keys) == 0 {
		return []ReleaseNote{}, nil
	}
	return s.queryReleaseNotes(ctx, tenant, false, `SELECT `+releaseNoteCols+` FROM release_notes
		WHERE tenant_id = $1 AND committed_at >= $2 AND issue_keys && $3::text[] AND issue_tenant = $1
		ORDER BY committed_at DESC, sha LIMIT $4`, tenant, since, keys, LandedNotesMax)
}
