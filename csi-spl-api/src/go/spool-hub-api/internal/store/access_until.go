package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

// A membership that expires (rdb 0113 tenant_memberships.access_until, spec
// 072 A27, guest rule R1). At or past access_until the membership grants
// nothing: MemberRole answers ErrNotFound (the door's 403, sign-in included)
// and Memberships leaves the tenant out, exactly as for a suspended one. The
// row stays: MemberState still finds it and ListMembers still lists it, so an
// admin can extend, clear or remove it.

// ErrAccessUntilUnavailable: this database has no access_until column yet
// (rdb 0113 not applied). The hub answers 503 not_migrated.
var ErrAccessUntilUnavailable = errors.New("store: membership expiry needs rdb 0113")

// MemberAccess is implemented by Memory and Postgres.
type MemberAccess interface {
	// SetMemberAccessUntil sets (non-nil) or clears (nil) the instant the
	// membership stops granting access. The last-owner and last-admin guards
	// apply to a set as to a suspension. ErrNotFound: not a member.
	SetMemberAccessUntil(ctx context.Context, tenant, humanID string, until *time.Time) error
	// EndedHuman is the human a (provider, subject) identity names when their
	// membership in tenant is past its access_until, else "" (SPL-9978).
	EndedHuman(ctx context.Context, tenant, provider, subject string) (string, error)
}

var (
	_ MemberAccess = (*Memory)(nil)
	_ MemberAccess = (*Postgres)(nil)
)

// lapsed reports whether a membership ending at until (zero = never) has
// ended at now.
func lapsed(until, now time.Time) bool {
	return !until.IsZero() && !now.Before(until)
}

// accessLive is the WHERE clause fragment (memberships aliased m) that keeps
// a membership whose access has not ended; "" before rdb 0113.
func accessLive(withAccess bool) string {
	if !withAccess {
		return ""
	}
	return ` AND (m.access_until IS NULL OR m.access_until > now())`
}

// liveSeat is the door's rule for a membership (aliased m, its human joined as
// h): neither suspended, nor past its access_until. MemberRole and admission
// (s077 LEAK-1) both use it, so a seat the door refuses never re-admits.
func liveSeat(withAccess bool) string {
	return ` AND h.disabled_at IS NULL AND m.disabled_at IS NULL` + accessLive(withAccess)
}

// live is the memory store's liveSeat: hm the member's human (nil = none).
func (m memMember) live(hm *memHuman, now time.Time) bool {
	return hm != nil && !hm.disabled && !m.disabled && !lapsed(m.accessUntil, now)
}

// accessUntilCol is the select-list column for the end of access: NULL before
// rdb 0113, so one scan target serves both shapes.
func accessUntilCol(withAccess bool) string {
	if !withAccess {
		return "NULL::timestamptz"
	}
	return "m.access_until"
}

// hasAccessUntil is the catalogue probe for rdb 0113. The hub may roll before
// the migration reaches its database (a trunk push deploys dev and prd
// together), so until the column is there memberships are read without it:
// never a 500. Same re-check cadence as the agent_seats probe.
func (s *Postgres) hasAccessUntil(ctx context.Context) bool {
	return s.access.present(ctx, func(ctx context.Context) (ok bool, err error) {
		err = s.pool.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM pg_attribute
			WHERE attrelid = to_regclass('tenant_memberships') AND attname = 'access_until' AND NOT attisdropped)`).Scan(&ok)
		return ok, err
	}, s.now())
}

// EndedHuman implements MemberAccess.
func (s *Memory) EndedHuman(_ context.Context, tenant, provider, subject string) (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.hum.init()
	id := s.hum.identities[[2]string{provider, subject}]
	if id == nil || !lapsed(s.hum.members[[2]string{tenant, id.human}].accessUntil, s.now()) {
		return "", nil
	}
	return id.human, nil
}

// EndedHuman implements MemberAccess.
func (s *Postgres) EndedHuman(ctx context.Context, tenant, provider, subject string) (hum string, err error) {
	if !s.hasAccessUntil(ctx) {
		return "", nil
	}
	err = s.queryRowTenant(ctx, tenant, `SELECT m.human_id FROM tenant_memberships m
		JOIN human_identities i ON i.human_id = m.human_id
		WHERE m.tenant_id = $1 AND i.provider = $2 AND i.subject = $3 AND m.access_until <= now()`,
		[]any{tenant, provider, subject}, &hum)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", nil
	}
	return hum, err
}

func (s *Memory) SetMemberAccessUntil(_ context.Context, tenant, humanID string, until *time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.hum.init()
	k := [2]string{tenant, humanID}
	m, ok := s.hum.members[k]
	if !ok {
		return ErrNotFound
	}
	if until != nil {
		if err := s.memLockoutGuard(tenant, humanID, m.roleSet()); err != nil {
			return err
		}
		m.accessUntil = until.UTC()
	} else {
		m.accessUntil = time.Time{}
	}
	s.hum.members[k] = m
	return nil
}

func (s *Postgres) SetMemberAccessUntil(ctx context.Context, tenant, humanID string, until *time.Time) error {
	if !s.hasAccessUntil(ctx) {
		return ErrAccessUntilUnavailable
	}
	defer s.hot.forget() // the door cache must not outlive a shortened access
	return s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		_, owner, err := memberTx(ctx, tx, tenant, humanID)
		if err != nil {
			return err
		}
		var at any
		if until != nil {
			if err := lockoutGuardTx(ctx, tx, tenant, humanID, owner); err != nil {
				return err
			}
			at = until.UTC()
		}
		if _, err = tx.Exec(ctx, `UPDATE tenant_memberships SET access_until = $3::timestamptz
			WHERE tenant_id = $1 AND human_id = $2`, tenant, humanID, at); err != nil {
			return err
		}
		// SPL-9978: the live act-as clones this member made end with them; a
		// cleared end clears theirs, and SweepClones still ends each at its hour.
		_, err = tx.Exec(ctx, `UPDATE tenant_memberships m SET access_until = $3::timestamptz FROM member_clones c
			WHERE c.tenant_id = $1 AND c.created_by = $2 AND c.ended_at IS NULL
			AND m.tenant_id = $1 AND m.human_id = c.clone_hum`, tenant, humanID, at)
		return err
	})
}
