// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"

	"github.com/jackc/pgx/v5"
)

// Spec 212 4.3 (SPL-8921): a write that tags a message with the issues it
// names holds the message, the month's counter, the issues, the message's tag
// stamp and the tags; an issue, topic or channel delete holds the same rows
// from the other end. No one order fits every path (triggers and cascades
// take some of the locks), so none is kept by hand: a circle is let happen,
// Postgres ends one of its transactions (SQLSTATE 40P01, after
// deadlock_timeout, 1 s by default), and that one, rolled back whole, runs
// again behind the other. Every transaction that writes a tag, locks an issue
// or deletes a message runs through here; TestDeadlockRetryCoversEveryPath
// reads the source and fails on one that does not.
//
// fn runs again from its start, so it sets what it answers on every run: it
// never appends to, adds to or reads what an earlier run left.

// deadlockRuns bounds the runs of one call; a fifth failure is an error the
// caller sees.
const deadlockRuns = 5

// rerunLock is the first lock of a transaction that runs again: those of one
// workspace ($1) go one at a time, so calls that ended each other do not meet
// again. It is held by nothing else and taken with nothing in hand, so it
// closes no circle.
const rerunLock = `SELECT pg_advisory_xact_lock(hashtextextended('deadlock_rerun/' || $1, 0))`

// rerunFault, set by a test, ends the first run of each call once its work is
// done and not committed yet, as a deadlock at the commit would.
var rerunFault error

// isDeadlock reports a transaction Postgres ended to break a deadlock.
func isDeadlock(err error) bool { return sqlState(err) == "40P01" }

// onDeadlock runs fn, one whole transaction, again while it is the one ended.
func onDeadlock(ctx context.Context, fn func() error) error {
	err := fn()
	for run := 1; run < deadlockRuns && isDeadlock(err) && ctx.Err() == nil; run++ {
		err = fn()
	}
	return err
}

// retryTx is onDeadlock over scope, which opens the transaction fn runs in,
// for tenant ("" for the operator).
func retryTx(ctx context.Context, tenant string, scope func(func(pgx.Tx) error) error, fn func(pgx.Tx) error) error {
	fault, again := rerunFault, false
	return onDeadlock(ctx, func() error {
		return scope(func(tx pgx.Tx) error {
			if again {
				if _, err := tx.Exec(ctx, rerunLock, tenant); err != nil {
					return err
				}
			}
			again = true
			err := fn(tx)
			if err == nil {
				err, fault = fault, nil
			}
			return err
		})
	})
}

// inTenantRetry is inTenant, run again on a deadlock.
func (s *Postgres) inTenantRetry(ctx context.Context, tenant string, fn func(pgx.Tx) error) error {
	return retryTx(ctx, tenant, func(run func(pgx.Tx) error) error { return s.inTenant(ctx, tenant, run) }, fn)
}

// inChannelRetry is inChannel, run again on a deadlock.
func (s *Postgres) inChannelRetry(ctx context.Context, tenant, channel string, fn func(pgx.Tx) error) error {
	return retryTx(ctx, tenant, func(run func(pgx.Tx) error) error { return s.inChannel(ctx, tenant, channel, run) }, fn)
}

// queryRowTenantRetry is queryRowTenant, run again on a deadlock.
func (s *Postgres) queryRowTenantRetry(ctx context.Context, tenant, sql string, args []any, dest ...any) error {
	return onDeadlock(ctx, func() error { return s.queryRowTenant(ctx, tenant, sql, args, dest...) })
}
