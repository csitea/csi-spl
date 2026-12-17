package store

import (
	"context"
	"regexp"
	"sort"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

// ReadMarks keeps a member's read position per channel, thread and DM on the
// hub (rdb 0098, CLE-77930), so what they have seen follows them across
// devices and tabs instead of living in one browser's storage. A key is the
// WUI cursor key: ch:<channel>, t:<task_id> or dm:<peer>.
type ReadMarks interface {
	// ReadMarksOf is every mark the member has in the tenant.
	ReadMarksOf(ctx context.Context, tenant, humanID string) (map[string]ReadMark, error)
	// SaveReadMarks moves marks forward: a key's (At, MsgID) only ever grows
	// and Seen only ever rises, so an older device's write never rewinds a
	// newer one. The caller validated the keys (ValidReadMarkKey).
	SaveReadMarks(ctx context.Context, tenant, humanID string, marks map[string]ReadMark, now time.Time) error
}

var (
	_ ReadMarks = (*Memory)(nil)
	_ ReadMarks = (*Postgres)(nil)
)

// MaxReadMarks bounds one write: a sync sends the keys that moved.
const MaxReadMarks = 200

var (
	readMarkKeyRe = regexp.MustCompile(`^(ch|t|dm):[^\s]{1,200}$`)
	// f:rel:<version> takes releaseVersionRe's grammar (a store test pins it).
	flowMarkKeyRe = regexp.MustCompile(`^f:(seen|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}` +
		`|rel:[A-Za-z0-9][A-Za-z0-9._+-]{0,63})$`)
)

// ValidReadMarkKey: ch:/t:/dm: and 1..200 non-space characters (rdb 0098
// CHECK), or a Flow mark, f:seen or f:<msg_id> (rdb 0104, spec 062), or
// f:rel:<version>, an opened release line (spec 130 section 2.5).
func ValidReadMarkKey(k string) bool {
	return readMarkKeyRe.MatchString(k) || flowMarkKeyRe.MatchString(k)
}

// ThreadMarkKey is the read_marks key of a thread.
func ThreadMarkKey(taskID string) string { return "t:" + taskID }

// forward is mark b moved forward by a: the later (At, MsgID), the higher Seen.
func forward(b, a ReadMark) ReadMark {
	out := b
	if newer(a.At, a.MsgID, b.At, b.MsgID) {
		out.At, out.MsgID = a.At, a.MsgID
	}
	out.Seen = max(b.Seen, a.Seen)
	return out
}

func (s *Memory) ReadMarksOf(_ context.Context, tenant, humanID string) (map[string]ReadMark, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := map[string]ReadMark{}
	for k, m := range s.readMarks {
		if k[0] == tenant && k[1] == humanID {
			out[k[2]] = m
		}
	}
	return out, nil
}

func (s *Memory) SaveReadMarks(_ context.Context, tenant, humanID string, marks map[string]ReadMark, _ time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.readMarks == nil {
		s.readMarks = map[[3]string]ReadMark{}
	}
	moved := false
	for key, m := range marks {
		k := [3]string{tenant, humanID, key}
		if was, ok := s.readMarks[k]; ok {
			if m = forward(was, m); m == was {
				continue // moves nothing: no write, no wake (as Postgres' DO UPDATE WHERE)
			}
		}
		s.readMarks[k] = m
		moved = true
	}
	if moved {
		s.wake.notifyWUI(tenant, "f:"+humanID) // spec 062: as the Postgres statement announces it
	}
	return nil
}

// withStoredChannelMarksLocked is reads with the reader's stored ch: marks
// merged in, the later per channel (Postgres: channelMarksCTE).
func (s *Memory) withStoredChannelMarksLocked(tenant, reader string, reads map[string]ReadMark) map[string]ReadMark {
	out := make(map[string]ReadMark, len(reads))
	for k, m := range reads {
		out[k] = m
	}
	if reader == "" {
		return out
	}
	for k, m := range s.readMarks {
		id, ok := strings.CutPrefix(k[2], "ch:")
		if !ok || k[0] != tenant || k[1] != reader {
			continue
		}
		if was, ok := out[id]; !ok || newer(m.At, m.MsgID, was.At, was.MsgID) {
			out[id] = ReadMark{At: m.At, MsgID: m.MsgID}
		}
	}
	return out
}

// markedNewLocked: a line of a channel the reader has mark r for is new to
// them (SPL-2124, the CLE-77930 rule): after their t: mark for its topic, or
// - with no t: mark - after r. Own and archived lines are the caller's.
func (s *Memory) markedNewLocked(tenant, reader string, m *Message, r ReadMark) bool {
	if reader != "" && m.TaskID != "" {
		if tm, ok := s.readMarks[[3]string{tenant, reader, ThreadMarkKey(m.TaskID)}]; ok {
			return newer(m.ReceivedAt, m.MsgID, tm.At, tm.MsgID)
		}
	}
	return newer(m.ReceivedAt, m.MsgID, r.At, r.MsgID)
}

// threadReadSQL is the unread filter on alias a: unless the reader ($reader,
// NULL = none) has a
// thread mark at or past the line - read inside its thread, wherever that was
// opened (Flow, a link, another device). One PK probe per counted line.
func threadReadSQL(a, tenant, reader string) string {
	return ` AND (` + reader + `::text IS NULL OR NOT EXISTS (SELECT 1 FROM ` + markProbeSQL("tm", tenant, reader, `'t:' || `+a+`.task_id::text`) + `
		WHERE (` + a + `.received_at, ` + a + `.msg_id::text) <= (tm.at, tm.msg_id)))`
}

// markProbeSQL is the FROM items "mk(k) ... <alias>(at, msg_id)": the marks
// of member in tenant whose key is one of keys (SQL expressions over the
// outer row), each found by the whole primary key (SPL-7865). Written in the
// probe's qual, mark_key = 't:' || x.task_id is no index key on Postgres
// 16.16 (prd's Cloud SQL; 16.15 still took it): textcat is not leakproof, so
// row-level security keeps the qual behind the policy and read_marks_pkey
// seeks on (tenant_id, member_id) only, every probe reading all the member's
// marks. Here the key is mk.k, a parameter of the LATERAL scan, and texteq is
// leakproof. Both OFFSET 0 keep the subqueries as written: a join of mk and
// read_marks was free to scan the marks first (seen in the store tests).
func markProbeSQL(alias, tenant, member string, keys ...string) string {
	mk := `(SELECT ` + keys[0] + ` OFFSET 0) mk(k)`
	if len(keys) > 1 {
		mk = `(VALUES (` + strings.Join(keys, `), (`) + `)) mk(k)`
	}
	return mk + ` CROSS JOIN LATERAL (SELECT r.at, r.msg_id FROM read_marks r
		WHERE r.tenant_id = ` + tenant + ` AND r.member_id = ` + member + ` AND r.mark_key = mk.k OFFSET 0) ` + alias
}

func (s *Postgres) ReadMarksOf(ctx context.Context, tenant, humanID string) (map[string]ReadMark, error) {
	out := map[string]ReadMark{}
	err := s.queryTenant(ctx, tenant, `SELECT mark_key, at, msg_id, seen FROM read_marks WHERE tenant_id = $1 AND member_id = $2`,
		[]any{tenant, humanID}, func(r pgx.Rows) error {
			var k string
			var m ReadMark
			if err := r.Scan(&k, &m.At, &m.MsgID, &m.Seen); err != nil {
				return err
			}
			out[k] = m
			return nil
		})
	return out, err
}

func (s *Postgres) SaveReadMarks(ctx context.Context, tenant, humanID string, marks map[string]ReadMark, now time.Time) error {
	if len(marks) == 0 {
		return nil
	}
	// One lock order: two writes of one member (two devices, two tabs) that
	// share keys take their row locks in sorted key order, so one waits for
	// the other instead of deadlocking it (a Go map ranges in random order:
	// prd 2026-10-04, 47 x 40P01 in 24 h).
	keys := make([]string, 0, len(marks))
	for k := range marks {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	ats := make([]time.Time, 0, len(marks))
	ids := make([]string, 0, len(marks))
	seen := make([]int, 0, len(marks))
	for _, k := range keys {
		m := marks[k]
		ats, ids, seen = append(ats, m.At), append(ids, strings.TrimSpace(m.MsgID)), append(seen, max(0, m.Seen))
	}
	// One batch, one round trip: the tenant scope and the upsert run as one
	// implicit transaction (inTenant paid BEGIN, scope, upsert, COMMIT).
	// spec 062 FR-007: the write announces "<tenant>|f:<member>" on the
	// browser wake channel (sent on commit), so every hub process pushes that
	// member's sockets their new flow counts.
	// A key that moves nothing (the WUI re-sends unchanged marks every 5 s)
	// writes no row: the DO UPDATE WHERE skips it, so the change stamp
	// trigger (rdb 0103/0190) does not fire and the stamp settles, and no wake
	// is sent (perf round 5 P5-10, SPL-1761: prd 0 of 739 channels 304s).
	_, err := s.execTenant(ctx, tenant, `WITH up AS (INSERT INTO read_marks (tenant_id, member_id, mark_key, at, msg_id, seen, updated_at)
			SELECT $1, $2, k, a, i, n, $7 FROM unnest($3::text[], $4::timestamptz[], $5::text[], $6::int[]) AS u(k, a, i, n) ORDER BY k
			ON CONFLICT (tenant_id, member_id, mark_key) DO UPDATE SET
				at = CASE WHEN (EXCLUDED.at, EXCLUDED.msg_id) > (read_marks.at, read_marks.msg_id) THEN EXCLUDED.at ELSE read_marks.at END,
				msg_id = CASE WHEN (EXCLUDED.at, EXCLUDED.msg_id) > (read_marks.at, read_marks.msg_id) THEN EXCLUDED.msg_id ELSE read_marks.msg_id END,
				seen = GREATEST(read_marks.seen, EXCLUDED.seen),
				updated_at = EXCLUDED.updated_at
			WHERE (EXCLUDED.at, EXCLUDED.msg_id) > (read_marks.at, read_marks.msg_id) OR EXCLUDED.seen > read_marks.seen
			RETURNING 1)
			SELECT pg_notify('`+WUIWakeChannel+`', $1 || '|f:' || $2) WHERE EXISTS (SELECT 1 FROM up)`,
		tenant, humanID, keys, ats, ids, seen, now)
	return err
}
