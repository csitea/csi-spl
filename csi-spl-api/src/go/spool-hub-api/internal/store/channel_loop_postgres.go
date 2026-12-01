package store

import (
	"context"
	"errors"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	uuid "github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Postgres side of channel_loop.go (rdb 0338, spec 182 row C1). Every read
// and write runs in the workspace's own scope, except the two claims, the
// ticker's over every workspace. The rule of each write is the shared Go
// one of channel_loop.go (newChannelLoop, applyChannelLoopEdit,
// channelLoopFireIn, channelLoopClaim, channelLoopRevive), run on rows read
// FOR UPDATE, so Memory answers alike.

// channelLoopCols are the columns scanChannelLoop reads, on alias c.
const channelLoopCols = `c.tenant_id, c.loop_id::text, c.channel_id, c.prompt, c.triggers, c.set_by, c.set_at, c.state,
	c.hour_start, c.fires_in_hour, c.fires_total, c.last_fired_at, coalesce(c.interval_min, 0), c.next_due_at,
	coalesce(c.keyword, ''), coalesce(c.idle_min, 0), coalesce(to_char(c.daily_at, 'HH24:MI'), ''), c.daily_tz, c.daily_due_at`

// channelLoopStateCols are the columns scanChannelLoopState reads, on alias s.
const channelLoopStateCols = `s.tenant_id, s.loop_id::text, s.task_id::text, s.hour_start, s.fires_in_hour, s.fires_total,
	s.last_fired_at, s.awaiting, s.awaiting_until, s.idle_due_at, coalesce(s.idle_post::text, '')`

// channelLoopNotArchived is the archived-channel skip (9.5) of every read
// that fires, on alias c: an archived channel keeps its loops and none of
// them fires until UnarchiveChannel. Its own tenant column, so the
// operator-scope claims use it too.
const channelLoopNotArchived = `NOT EXISTS (SELECT 1 FROM channels dc WHERE dc.tenant_id = c.tenant_id
	AND dc.channel_id = c.channel_id AND dc.archived_at IS NOT NULL)`

// scanChannelLoop reads one channelLoopCols row, after any lead columns.
func scanChannelLoop(row pgx.Row, lead ...any) (ChannelLoop, error) {
	var l ChannelLoop
	var hour, last, due, daily *time.Time
	if err := row.Scan(append(lead, &l.TenantID, &l.LoopID, &l.ChannelID, &l.Prompt, &l.Triggers, &l.SetBy, &l.SetAt,
		&l.State, &hour, &l.FiresInHour, &l.FiresTotal, &last, &l.IntervalMin, &due,
		&l.Keyword, &l.IdleMin, &l.DailyAt, &l.DailyTZ, &daily)...); err != nil {
		return ChannelLoop{}, err
	}
	l.SetAt = l.SetAt.UTC()
	l.HourStart, l.LastFiredAt, l.NextDueAt, l.DailyDueAt = utcOrZero(hour), utcOrZero(last), utcOrZero(due), utcOrZero(daily)
	return l, nil
}

// scanChannelLoopState reads one channelLoopStateCols row.
func scanChannelLoopState(row pgx.Row) (ChannelLoopTopicState, error) {
	var st ChannelLoopTopicState
	var hour, last, until, idle *time.Time
	if err := row.Scan(&st.TenantID, &st.LoopID, &st.TaskID, &hour, &st.FiresInHour, &st.FiresTotal,
		&last, &st.Awaiting, &until, &idle, &st.IdlePost); err != nil {
		return ChannelLoopTopicState{}, err
	}
	st.HourStart, st.LastFiredAt, st.AwaitUntil, st.IdleDueAt = utcOrZero(hour), utcOrZero(last), utcOrZero(until), utcOrZero(idle)
	return st, nil
}

// collectChannelLoops reads every channelLoopCols row of rows.
func collectChannelLoops(rows pgx.Rows, err error) ([]ChannelLoop, error) {
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(row pgx.CollectableRow) (ChannelLoop, error) { return scanChannelLoop(row) })
}

// ChannelLoops implements ChannelLoopStore.
func (s *Postgres) ChannelLoops(ctx context.Context, tenant, channel string) ([]ChannelLoop, error) {
	return s.channelLoops(ctx, tenant, channel, "")
}

// ChannelLoopsOn implements ChannelLoopStore.
func (s *Postgres) ChannelLoopsOn(ctx context.Context, tenant, channel string) ([]ChannelLoop, error) {
	return s.channelLoops(ctx, tenant, channel, ` AND c.state = 'on' AND `+channelLoopNotArchived)
}

// channelLoops is channel's loops passing and: one probe of channel_loops_channel.
func (s *Postgres) channelLoops(ctx context.Context, tenant, channel, and string) ([]ChannelLoop, error) {
	ch, err := checkChannelLoopChannel(tenant, channel)
	if errors.Is(err, ErrNotFound) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	var out []ChannelLoop
	err = s.queryTenant(ctx, tenant, `SELECT `+channelLoopCols+` FROM channel_loops c
		WHERE c.tenant_id = $1 AND c.channel_id = $2`+and+` ORDER BY c.set_at, c.loop_id`, []any{tenant, ch},
		func(rows pgx.Rows) error {
			l, err := scanChannelLoop(rows)
			out = append(out, l)
			return err
		})
	return out, err
}

// channelLoopArgs are l's columns from prompt on, in channelLoopWriteCols order.
func channelLoopArgs(l ChannelLoop) []any {
	return []any{l.Prompt, l.Triggers, l.SetBy, l.SetAt, l.State, nullTime(l.HourStart), l.FiresInHour,
		nullInterval(l.IntervalMin), nullTime(l.NextDueAt), nullText(l.Keyword), nullInterval(l.IdleMin),
		nullText(l.DailyAt), l.DailyTZ, nullTime(l.DailyDueAt)}
}

// channelLoopWriteCols are channelLoopArgs' columns, $3..$16 after tenant and loop id.
const channelLoopWriteCols = `prompt, triggers, set_by, set_at, state, hour_start, fires_in_hour,
	interval_min, next_due_at, keyword, idle_min, daily_at, daily_tz, daily_due_at`

// channelLoopWriteVals are channelLoopWriteCols' placeholders (a func: as a
// const the list reads as a credential to gosec G101).
func channelLoopWriteVals() string {
	return `$3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14::time, $15, $16`
}

// AddChannelLoop implements ChannelLoopStore. The channel row is locked
// (FOR NO KEY UPDATE) before the count, so two adds cannot both pass
// ChannelLoopsMax.
func (s *Postgres) AddChannelLoop(ctx context.Context, tenant string, l ChannelLoop) (ChannelLoop, error) {
	row, err := newChannelLoop(tenant, l)
	if err != nil {
		return ChannelLoop{}, err
	}
	if row.LoopID == "" {
		row.LoopID = uuid.New()
	}
	var out ChannelLoop
	err = s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		if err := channelLoopRoomTx(ctx, tx, tenant, row.ChannelID); err != nil {
			return err
		}
		out, err = scanChannelLoop(tx.QueryRow(ctx, `INSERT INTO channel_loops AS c (tenant_id, loop_id, channel_id, `+
			channelLoopWriteCols+`) VALUES ($1, $2, $17, `+channelLoopWriteVals()+`) RETURNING `+channelLoopCols,
			append(append([]any{tenant, row.LoopID}, channelLoopArgs(row)...), row.ChannelID)...))
		return err
	})
	if isUniqueViolation(err) {
		return ChannelLoop{}, ErrConflict
	}
	if err != nil {
		return ChannelLoop{}, mapFK(err)
	}
	return out, nil
}

// channelLoopRoomTx seeds a default channel's row, locks the channel row
// and refuses a channel that already holds ChannelLoopsMax loops;
// ErrNotFound when there is no such channel.
func channelLoopRoomTx(ctx context.Context, tx pgx.Tx, tenant, channel string) error {
	if err := seedDefault(ctx, tx, tenant, channel); err != nil {
		return err
	}
	var one int
	err := tx.QueryRow(ctx, `SELECT 1 FROM channels WHERE tenant_id = $1 AND channel_id = $2 FOR NO KEY UPDATE`,
		tenant, channel).Scan(&one)
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrNotFound
	}
	if err != nil {
		return err
	}
	var n int
	if err := tx.QueryRow(ctx, `SELECT count(*) FROM channel_loops WHERE tenant_id = $1 AND channel_id = $2`,
		tenant, channel).Scan(&n); err != nil {
		return err
	}
	if n >= ChannelLoopsMax {
		return ErrBadTopicLoop
	}
	return nil
}

// EditChannelLoop implements ChannelLoopStore: the row is read FOR UPDATE,
// the edit applied by applyChannelLoopEdit and written back, and its state
// rows' counters and idle counts reset as the edit says, in one transaction.
func (s *Postgres) EditChannelLoop(ctx context.Context, tenant, channel, loopID string, e TopicLoopEdit) (ChannelLoop, error) {
	ch, err := checkChannelLoopChannel(tenant, channel)
	if err != nil {
		return ChannelLoop{}, err
	}
	if channelLoopEditBad(e) {
		return ChannelLoop{}, ErrBadTopicLoop
	}
	if !isUUID(loopID) {
		return ChannelLoop{}, ErrNotFound
	}
	var out ChannelLoop
	err = s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		old, err := scanChannelLoop(tx.QueryRow(ctx, `SELECT `+channelLoopCols+` FROM channel_loops c
			WHERE c.tenant_id = $1 AND c.channel_id = $2 AND c.loop_id = $3 FOR UPDATE`, tenant, ch, strings.ToLower(loopID)))
		if err != nil {
			return err
		}
		l, reset, clear, err := applyChannelLoopEdit(old, e)
		if err != nil {
			return err
		}
		out, err = scanChannelLoop(tx.QueryRow(ctx, `UPDATE channel_loops c SET (`+channelLoopWriteCols+`) =
			ROW(`+channelLoopWriteVals()+`) WHERE c.tenant_id = $1 AND c.loop_id = $2 RETURNING `+channelLoopCols,
			append([]any{tenant, l.LoopID}, channelLoopArgs(l)...)...))
		if err != nil || !(reset || clear) {
			return err
		}
		_, err = tx.Exec(ctx, `UPDATE channel_loop_state SET
				hour_start = CASE WHEN $3 THEN NULL ELSE hour_start END,
				fires_in_hour = CASE WHEN $3 THEN 0 ELSE fires_in_hour END,
				idle_due_at = CASE WHEN $4 THEN NULL ELSE idle_due_at END,
				idle_post = CASE WHEN $4 THEN NULL ELSE idle_post END
			WHERE tenant_id = $1 AND loop_id = $2`, tenant, l.LoopID, reset, clear)
		return err
	})
	if errors.Is(err, pgx.ErrNoRows) {
		return ChannelLoop{}, ErrNotFound
	}
	return out, err
}

// DeleteChannelLoop implements ChannelLoopStore; its state rows cascade.
func (s *Postgres) DeleteChannelLoop(ctx context.Context, tenant, channel, loopID string) (bool, error) {
	ch, err := checkChannelLoopChannel(tenant, channel)
	if err != nil || !isUUID(loopID) {
		return false, ignoreNotFound(err)
	}
	tag, err := s.execTenant(ctx, tenant, `DELETE FROM channel_loops WHERE tenant_id = $1 AND channel_id = $2 AND loop_id = $3`,
		tenant, ch, strings.ToLower(loopID))
	return err == nil && tag.RowsAffected() == 1, err
}

// DeleteChannelLoops implements ChannelLoopStore.
func (s *Postgres) DeleteChannelLoops(ctx context.Context, tenant, channel string) (int, error) {
	ch, err := checkChannelLoopChannel(tenant, channel)
	if err != nil {
		return 0, ignoreNotFound(err)
	}
	tag, err := s.execTenant(ctx, tenant, `DELETE FROM channel_loops WHERE tenant_id = $1 AND channel_id = $2`, tenant, ch)
	if err != nil {
		return 0, err
	}
	return int(tag.RowsAffected()), nil
}

// ignoreNotFound is err, nil for ErrNotFound (an id no channel can hold
// has nothing to delete).
func ignoreNotFound(err error) error {
	if errors.Is(err, ErrNotFound) {
		return nil
	}
	return err
}

// ChannelLoopStates implements ChannelLoopStore.
func (s *Postgres) ChannelLoopStates(ctx context.Context, tenant, taskID string, loopIDs []string) ([]ChannelLoopTopicState, error) {
	key, err := checkTopicLoopTask(tenant, taskID)
	if err != nil {
		return nil, err
	}
	var ids any
	if len(loopIDs) > 0 {
		ids = channelLoopIDs(loopIDs)
	}
	var out []ChannelLoopTopicState
	err = s.queryTenant(ctx, tenant, `SELECT `+channelLoopStateCols+` FROM channel_loop_state s
		WHERE s.tenant_id = $1 AND s.task_id = $2 AND ($3::uuid[] IS NULL OR s.loop_id = ANY ($3::uuid[]))
		ORDER BY s.loop_id`, []any{tenant, key, ids},
		func(rows pgx.Rows) error {
			st, err := scanChannelLoopState(rows)
			out = append(out, st)
			return err
		})
	return out, err
}

// CountChannelLoopFire implements ChannelLoopStore: the channel's loops
// are locked in loop id order, the topic's state row read, channelLoopFireIn
// decides, and only an OK writes both counters, in one transaction; a
// concurrent fire on the same channel waits on the first lock.
func (s *Postgres) CountChannelLoopFire(ctx context.Context, tenant, loopID, taskID string, at time.Time, caps ChannelLoopCaps) (ChannelLoop, ChannelLoopTopicState, string, error) {
	if err := checkTenant(tenant); err != nil {
		return ChannelLoop{}, ChannelLoopTopicState{}, ChannelFireInactive, err
	}
	if !isUUID(loopID) || !isUUID(taskID) {
		return ChannelLoop{}, ChannelLoopTopicState{}, ChannelFireInactive, nil
	}
	at = followAt(at)
	st := ChannelLoopTopicState{TenantID: tenant, LoopID: strings.ToLower(loopID), TaskID: strings.ToLower(taskID)}
	var l ChannelLoop
	out := ChannelFireInactive
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		loops, live, err := channelLoopsLockTx(ctx, tx, tenant, st.LoopID)
		if err != nil || loops == nil {
			return err
		}
		if st, err = channelLoopStateTx(ctx, tx, st); err != nil {
			return err
		}
		if !live { // an archived channel keeps its loops silent (9.5)
			l, _ = channelLoopByID(loops, st.LoopID)
			return nil
		}
		if l, st, out = channelLoopFireIn(loops, st.LoopID, st, at, caps); out != ChannelFireOK {
			return nil
		}
		return channelLoopCountTx(ctx, tx, l, st)
	})
	if err != nil {
		return ChannelLoop{}, ChannelLoopTopicState{}, ChannelFireInactive, err
	}
	return l, st, out, nil
}

// channelLoopsLockTx locks every loop of loopID's channel, loop id order
// (9.6), and reports whether the channel is live (not archived); nil loops
// when loopID is gone.
func channelLoopsLockTx(ctx context.Context, tx pgx.Tx, tenant, loopID string) ([]ChannelLoop, bool, error) {
	var channel string
	var live bool
	err := tx.QueryRow(ctx, `SELECT c.channel_id, `+channelLoopNotArchived+` FROM channel_loops c
		WHERE c.tenant_id = $1 AND c.loop_id = $2`, tenant, loopID).Scan(&channel, &live)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, false, nil
	}
	if err != nil {
		return nil, false, err
	}
	loops, err := collectChannelLoops(tx.Query(ctx, `SELECT `+channelLoopCols+` FROM channel_loops c
		WHERE c.tenant_id = $1 AND c.channel_id = $2 ORDER BY c.loop_id FOR UPDATE`, tenant, channel))
	return loops, live, err
}

// channelLoopStateTx is st's stored row, or st itself when it has none.
func channelLoopStateTx(ctx context.Context, tx pgx.Tx, st ChannelLoopTopicState) (ChannelLoopTopicState, error) {
	got, err := scanChannelLoopState(tx.QueryRow(ctx, `SELECT `+channelLoopStateCols+` FROM channel_loop_state s
		WHERE s.tenant_id = $1 AND s.loop_id = $2 AND s.task_id = $3`, st.TenantID, st.LoopID, st.TaskID))
	if errors.Is(err, pgx.ErrNoRows) {
		return st, nil
	}
	return got, err
}

// channelLoopCountTx writes a counted fire: the loop's counter and the
// topic's state row (made when it is the first).
func channelLoopCountTx(ctx context.Context, tx pgx.Tx, l ChannelLoop, st ChannelLoopTopicState) error {
	if _, err := tx.Exec(ctx, `UPDATE channel_loops SET hour_start = $3, fires_in_hour = $4, fires_total = $5, last_fired_at = $6
		WHERE tenant_id = $1 AND loop_id = $2`, l.TenantID, l.LoopID, l.HourStart, l.FiresInHour, l.FiresTotal, l.LastFiredAt); err != nil {
		return err
	}
	_, err := tx.Exec(ctx, `INSERT INTO channel_loop_state (tenant_id, loop_id, task_id, hour_start, fires_in_hour, fires_total, last_fired_at)
		VALUES ($1, $2, $3, $4, $5, $6, $7)
		ON CONFLICT (tenant_id, loop_id, task_id) DO UPDATE SET hour_start = EXCLUDED.hour_start,
			fires_in_hour = EXCLUDED.fires_in_hour, fires_total = EXCLUDED.fires_total, last_fired_at = EXCLUDED.last_fired_at`,
		st.TenantID, st.LoopID, st.TaskID, st.HourStart, st.FiresInHour, st.FiresTotal, st.LastFiredAt)
	return err
}

// ClaimDueChannelLoops implements ChannelLoopStore, in the operator scope:
// the due on loops of live channels are locked SKIP LOCKED (a second hub
// instance claims others or none), moved by channelLoopClaim, and written
// back in one statement.
func (s *Postgres) ClaimDueChannelLoops(ctx context.Context, at time.Time, limit int) ([]ChannelLoop, error) {
	if limit <= 0 {
		limit = channelLoopClaimDefault
	}
	at = followAt(at)
	var out []ChannelLoop
	err := s.asOperator(ctx, func(tx pgx.Tx) error {
		due, err := collectChannelLoops(tx.Query(ctx, `SELECT `+channelLoopCols+` FROM channel_loops c
			WHERE c.state = 'on' AND least(c.next_due_at, c.daily_due_at) <= $1 AND `+channelLoopNotArchived+`
			ORDER BY c.tenant_id, c.channel_id, c.loop_id LIMIT $2 FOR UPDATE OF c SKIP LOCKED`, at, limit))
		if err != nil {
			return err
		}
		for _, l := range due {
			if moved, ok := channelLoopClaim(l, at); ok {
				out = append(out, moved)
			}
		}
		return setChannelLoopDueTx(ctx, tx, out)
	})
	if err != nil {
		return nil, err
	}
	sortChannelLoopsClaim(out)
	return out, nil
}

// setChannelLoopDueTx writes each loop's NextDueAt and DailyDueAt, one
// statement for all.
func setChannelLoopDueTx(ctx context.Context, tx pgx.Tx, loops []ChannelLoop) error {
	if len(loops) == 0 {
		return nil
	}
	tenants, ids := make([]string, len(loops)), make([]string, len(loops))
	next, daily := make([]*time.Time, len(loops)), make([]*time.Time, len(loops))
	for i, l := range loops {
		tenants[i], ids[i], next[i], daily[i] = l.TenantID, l.LoopID, nullTime(l.NextDueAt), nullTime(l.DailyDueAt)
	}
	_, err := tx.Exec(ctx, `UPDATE channel_loops c SET next_due_at = u.next, daily_due_at = u.daily
		FROM unnest($1::text[], $2::uuid[], $3::timestamptz[], $4::timestamptz[]) AS u(tn, id, next, daily)
		WHERE c.tenant_id = u.tn AND c.loop_id = u.id`, tenants, ids, next, daily)
	return err
}

// channelLoopIdleClaimSQL claims and clears the due idle counts of on
// no_reply_after_human loops of live channels (SKIP LOCKED), answering each
// with its pre-clear idle_post and its loop.
const channelLoopIdleClaimSQL = `WITH due AS (
		SELECT s.tenant_id, s.loop_id, s.task_id, s.idle_post FROM channel_loop_state s
		JOIN channel_loops c ON c.tenant_id = s.tenant_id AND c.loop_id = s.loop_id
		WHERE s.idle_due_at <= $1 AND c.state = 'on' AND 'no_reply_after_human' = ANY (c.triggers) AND ` + channelLoopNotArchived + `
		ORDER BY s.idle_due_at, s.tenant_id, s.loop_id, s.task_id LIMIT $2 FOR UPDATE OF s SKIP LOCKED),
	cleared AS (
		UPDATE channel_loop_state t SET idle_due_at = NULL, idle_post = NULL FROM due
		WHERE t.tenant_id = due.tenant_id AND t.loop_id = due.loop_id AND t.task_id = due.task_id
		RETURNING t.tenant_id, t.loop_id, t.task_id, due.idle_post)
	SELECT cl.task_id::text, coalesce(cl.idle_post::text, ''), ` + channelLoopCols + `
	FROM cleared cl JOIN channel_loops c ON c.tenant_id = cl.tenant_id AND c.loop_id = cl.loop_id`

// ClaimDueChannelLoopIdles implements ChannelLoopStore, in the operator scope.
func (s *Postgres) ClaimDueChannelLoopIdles(ctx context.Context, at time.Time, limit int) ([]ChannelLoopIdleDue, error) {
	if limit <= 0 {
		limit = channelLoopClaimDefault
	}
	var out []ChannelLoopIdleDue
	err := s.asOperator(ctx, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, channelLoopIdleClaimSQL, followAt(at), limit)
		if err != nil {
			return err
		}
		return scanRows(rows, func(rows pgx.Rows) error {
			var d ChannelLoopIdleDue
			l, err := scanChannelLoop(rows, &d.TaskID, &d.IdlePost)
			d.Loop = l
			d.Loop.Due = []string{LoopNoReplyAfterHuman}
			out = append(out, d)
			return err
		})
	})
	if err != nil {
		return nil, err
	}
	sortChannelLoopIdles(out)
	return out, nil
}

// channelOpenTopicsSQL is ChannelOpenTopics' keyset page: the channel's
// topic_head_parts rows (topic_head_parts_channel, newest first) of
// topics whose card is not archived, whose canonical channel is $2 (the
// hub's channelOf: the first card's channel, else the first row's), not
// the lobby container $3, strictly after the cursor ($4, $5) when $4 is set.
const channelOpenTopicsSQL = `SELECT p.task_id::text, p.last_at FROM topic_head_parts p
	JOIN topic_heads h ON h.tenant_id = p.tenant_id AND h.task_id = p.task_id
	WHERE p.tenant_id = $1 AND p.channel = $2 AND NOT h.card_archived AND p.task_id::text <> $3
		AND ($4::timestamptz IS NULL OR (p.last_at, p.task_id) < ($4::timestamptz, $5::uuid))
		AND coalesce(
			(SELECT m.channel FROM messages m WHERE m.tenant_id = p.tenant_id AND m.task_id = p.task_id AND m.is_parent = 1
				ORDER BY m.received_at, m.msg_id LIMIT 1),
			(SELECT m.channel FROM messages m WHERE m.tenant_id = p.tenant_id AND m.task_id = p.task_id
				ORDER BY m.received_at, m.msg_id LIMIT 1)) = $2
	ORDER BY p.last_at DESC, p.task_id DESC LIMIT $6`

// ChannelOpenTopics implements ChannelLoopStore.
func (s *Postgres) ChannelOpenTopics(ctx context.Context, tenant, channel, lobbyTaskID string, beforeAt time.Time, beforeTaskID string, limit int) ([]ChannelOpenTopic, error) {
	ch, err := checkChannelLoopChannel(tenant, channel)
	if err != nil {
		return nil, ignoreNotFound(err)
	}
	if limit <= 0 {
		limit = ChannelOpenTopicsPage
	}
	var at any
	cursor := uuidZero
	if !beforeAt.IsZero() {
		at = beforeAt.UTC()
	}
	if isUUID(beforeTaskID) {
		cursor = strings.ToLower(beforeTaskID)
	}
	var out []ChannelOpenTopic
	err = s.queryTenant(ctx, tenant, channelOpenTopicsSQL, []any{tenant, ch, strings.ToLower(lobbyTaskID), at, cursor, limit},
		func(rows pgx.Rows) error {
			var t ChannelOpenTopic
			err := rows.Scan(&t.TaskID, &t.LastAt)
			t.LastAt = t.LastAt.UTC()
			out = append(out, t)
			return err
		})
	return out, err
}

// ArmChannelLoopIdle implements ChannelLoopStore: one upsert of taskID's
// state rows of the channel's on no_reply_after_human loops.
func (s *Postgres) ArmChannelLoopIdle(ctx context.Context, tenant, channel, taskID, postID string, at time.Time) (int, error) {
	key, err := checkTopicLoopTask(tenant, taskID)
	if err != nil {
		return 0, err
	}
	ch, err := checkChannelLoopChannel(tenant, channel)
	if err != nil {
		return 0, ignoreNotFound(err)
	}
	if !isUUID(postID) {
		return 0, ErrBadTopicLoop
	}
	tag, err := s.execTenant(ctx, tenant, `INSERT INTO channel_loop_state (tenant_id, loop_id, task_id, idle_due_at, idle_post)
		SELECT c.tenant_id, c.loop_id, $3::uuid, $5::timestamptz + make_interval(mins => c.idle_min), $4::uuid FROM channel_loops c
		WHERE c.tenant_id = $1 AND c.channel_id = $2 AND c.state = 'on' AND 'no_reply_after_human' = ANY (c.triggers)
			AND `+channelLoopNotArchived+`
		ON CONFLICT (tenant_id, loop_id, task_id) DO UPDATE SET idle_due_at = EXCLUDED.idle_due_at, idle_post = EXCLUDED.idle_post`,
		tenant, ch, key, strings.ToLower(postID), followAt(at))
	if err != nil {
		return 0, err
	}
	return int(tag.RowsAffected()), nil
}

// ClearChannelLoopIdle implements ChannelLoopStore: only the armed rows are
// written, so an agent reply in a topic with none moves no stamp.
func (s *Postgres) ClearChannelLoopIdle(ctx context.Context, tenant, taskID string) (int, error) {
	key, err := checkTopicLoopTask(tenant, taskID)
	if err != nil {
		return 0, err
	}
	tag, err := s.execTenant(ctx, tenant, `UPDATE channel_loop_state SET idle_due_at = NULL, idle_post = NULL
		WHERE tenant_id = $1 AND task_id = $2 AND (idle_due_at IS NOT NULL OR idle_post IS NOT NULL)`, tenant, key)
	if err != nil {
		return 0, err
	}
	return int(tag.RowsAffected()), nil
}

// SetChannelLoopAwaiting implements ChannelLoopStore: one upsert; the loop
// FK answers ErrNotFound for a loop that is gone.
func (s *Postgres) SetChannelLoopAwaiting(ctx context.Context, tenant, loopID, taskID, agent string, until time.Time) error {
	key, err := checkTopicLoopTask(tenant, taskID)
	if err != nil {
		return err
	}
	if len(agent) > 64 {
		return ErrBadTopicLoop
	}
	if !isUUID(loopID) {
		return ErrNotFound
	}
	var due any
	if agent != "" && !until.IsZero() {
		due = followAt(until)
	}
	_, err = s.execTenant(ctx, tenant, `INSERT INTO channel_loop_state (tenant_id, loop_id, task_id, awaiting, awaiting_until)
		VALUES ($1, $2, $3, $4, $5)
		ON CONFLICT (tenant_id, loop_id, task_id) DO UPDATE SET awaiting = EXCLUDED.awaiting, awaiting_until = EXCLUDED.awaiting_until`,
		tenant, strings.ToLower(loopID), key, agent, due)
	return mapFK(err)
}

// DeleteChannelLoopTopicState implements ChannelLoopStore.
func (s *Postgres) DeleteChannelLoopTopicState(ctx context.Context, tenant, taskID string) (int, error) {
	key, err := checkTopicLoopTask(tenant, taskID)
	if err != nil {
		return 0, err
	}
	tag, err := s.execTenant(ctx, tenant, `DELETE FROM channel_loop_state WHERE tenant_id = $1 AND task_id = $2`, tenant, key)
	if err != nil {
		return 0, err
	}
	return int(tag.RowsAffected()), nil
}

// TenantHasChannelLoops implements ChannelLoopStore: one index probe.
func (s *Postgres) TenantHasChannelLoops(ctx context.Context, tenant string) (bool, error) {
	if err := checkTenant(tenant); err != nil {
		return false, err
	}
	var ok bool
	err := s.queryRowTenant(ctx, tenant, `SELECT EXISTS (SELECT 1 FROM channel_loops WHERE tenant_id = $1)`, []any{tenant}, &ok)
	return ok, err
}

// reviveChannelLoopsTx is UnarchiveChannel's part (9.5), in its
// transaction: each on loop of channel gets its due times afresh from now
// (channelLoopRevive) and every idle count of the channel's loops is
// cleared, so a revived channel fires no missed tick and no stale idle.
func reviveChannelLoopsTx(ctx context.Context, tx pgx.Tx, tenant, channel string, now time.Time) error {
	loops, err := collectChannelLoops(tx.Query(ctx, `SELECT `+channelLoopCols+` FROM channel_loops c
		WHERE c.tenant_id = $1 AND c.channel_id = $2 AND c.state = 'on' ORDER BY c.loop_id FOR UPDATE`, tenant, channel))
	if err != nil {
		return err
	}
	for i, l := range loops {
		loops[i] = channelLoopRevive(l, now)
	}
	if err := setChannelLoopDueTx(ctx, tx, loops); err != nil {
		return err
	}
	_, err = tx.Exec(ctx, `UPDATE channel_loop_state s SET idle_due_at = NULL, idle_post = NULL
		FROM channel_loops c WHERE c.tenant_id = s.tenant_id AND c.loop_id = s.loop_id
			AND c.tenant_id = $1 AND c.channel_id = $2 AND (s.idle_due_at IS NOT NULL OR s.idle_post IS NOT NULL)`, tenant, channel)
	return err
}
