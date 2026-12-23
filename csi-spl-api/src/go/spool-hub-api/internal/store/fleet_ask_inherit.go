package store

import (
	"regexp"
	"strings"
)

// Priority inheritance of an After: blocker (spec 206, SPL-8996). A queued
// row the placer holds on its brief's After: line carries the hold reason
// "held: waiting on <target>: ..." (spl_spawn_after_state), the target an
// issue key, a row slug, or "<slug> (<key>)". A queued land, rebase or
// takeover row, or a review seat (SPL-9148), that such a row waits on ranks
// at the best priority of its waiters, so the re-land of SPL-8919 no longer
// sits at P3 position 34 behind the two P2 rows it unblocks (c-838,
// 2026-12-22).
//
// The inherited priority is never 1: a priority-1 waiter's prerequisite is
// already exempt from the PRIO-01 hold (spl_spawn_place_p1_hold), and the
// set of priority-1 rows that hold the queue stays the owner's alone.

// AskPrioInherited prefixes an inherited PrioritySource: "inherited:<ask>",
// the waiter whose priority it took.
const AskPrioInherited = "inherited:"

// askInheritFloor is the best priority a row inherits.
const askInheritFloor = TopicPriorityMin + 1

var (
	askWaitOnRe   = regexp.MustCompile(`held: waiting on ([^:;]+)`)
	askWaitKeyRe  = regexp.MustCompile(`^SPL-[0-9]+$`)
	askWaitPairRe = regexp.MustCompile(`^(\S+) \((SPL-[0-9]+)\)$`)
	// a land, rebase or takeover row: a slug word (c003-spl8073-land,
	// c003-spl8919-r3-rebase, hand-box-a-c002-spl8611-takeover-r2)
	askBlockerSlugRe = regexp.MustCompile(`(^|-)(re-?)?(land|rebase|takeover)(-|$)`)
	// a review seat: the placer's rule, spl_spawn_place_review_row_jq's seatrow
	// (spl-spawn-place.func.sh, SPL-8926), a panel seat by the slug pattern of
	// spl_lane_mix_review_target (so not -panel-seat-no-ui-swap; the hub reads
	// no brief, so not by its Kind:). TestAskReviewSlugMatchesPlacer keeps the
	// lists equal. SPL-9148: agy:c003-spl8205-reviewer sat at P3, position 55
	// of 69, behind the P2 rows it unblocks.
	askReviewSlugRe = regexp.MustCompile(`(-reviewer|-r7)$|^hand-[A-Za-z0-9._-]+-review-standing$|-panel-seat(-[0-9]+|-(agy|claude|grok|mistral|qwen|codex)(-[0-9a-z]+)?)?$`)
	askSlugKeyRe    = regexp.MustCompile(`(^|-)spl([0-9]+)(-|$)`)
)

// askWaitTarget is the issue key and the row slug a hold reason waits on;
// both "" when it is no After: hold.
func askWaitTarget(reason string) (key, slug string) {
	m := askWaitOnRe.FindStringSubmatch(reason)
	if m == nil {
		return "", ""
	}
	t, _, _ := strings.Cut(strings.TrimSpace(m[1]), ",")
	if p := askWaitPairRe.FindStringSubmatch(t); p != nil {
		return p[2], p[1]
	}
	if askWaitKeyRe.MatchString(t) {
		return t, ""
	}
	return "", t
}

// askSlug is the slug of a row's "<vendor>:<slug>" placement.
func askSlug(a FleetAsk) string {
	_, s, _ := strings.Cut(a.Placement, ":")
	return s
}

// askBlocks reports whether queued row b is a land, rebase or takeover row
// or a review seat that a hold on (key, slug) waits on: by its slug, its issue
// key, or the spl<n> word of its slug.
func askBlocks(b FleetAsk, key, slug string) bool {
	s := askSlug(b)
	if b.State != "queued" || !(askBlockerSlugRe.MatchString(s) || askReviewSlugRe.MatchString(s)) {
		return false
	}
	if slug != "" && s == slug {
		return true
	}
	if key == "" {
		return false
	}
	if b.IssueKey == key {
		return true
	}
	m := askSlugKeyRe.FindStringSubmatch(s)
	return m != nil && "SPL-"+m[2] == key
}

// askInheritPriorities sets Blocks on each queued land, rebase or takeover
// row and review seat (the queued rows of its role that wait on it) and lifts
// its Priority to the best of its waiters (never above askInheritFloor), its
// source "inherited:<waiter ask>". A chain passes it on: it runs until nothing
// changes, at most once per row.
func askInheritPriorities(as []FleetAsk) {
	waits := map[int][]int{} // blocker -> its waiters
	for w := range as {
		if as[w].State != "queued" {
			continue
		}
		key, slug := askWaitTarget(as[w].HoldReason)
		if key == "" && slug == "" {
			continue
		}
		for b := range as {
			if b != w && as[b].Role == as[w].Role && askBlocks(as[b], key, slug) {
				waits[b] = append(waits[b], w)
			}
		}
	}
	for b, ws := range waits {
		as[b].Blocks = len(ws)
	}
	for range as {
		if !askInheritPass(as, waits) {
			return
		}
	}
}

// askInheritPass lifts each blocker once to its best waiter; false when
// nothing changed.
func askInheritPass(as []FleetAsk, waits map[int][]int) bool {
	changed := false
	for b, ws := range waits {
		for _, w := range ws {
			if p := max(askPrio(as[w]), askInheritFloor); p < askPrio(as[b]) {
				as[b].Priority, as[b].PrioritySource = p, AskPrioInherited+as[w].AskID
				changed = true
			}
		}
	}
	return changed
}
