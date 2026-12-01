package store

import (
	"context"
	"slices"
	"sort"
	"strings"
	"sync"
	"time"

	uuid "github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Memory side of channel_loop.go (rdb 0338, spec 182 row C1). The rows live
// beside the Memory value, as memTopicLoops does, under s.mu. Each rule is
// the shared one of channel_loop.go, so the two stores cannot drift.

// memChannelLoopSet is one Memory store's channel_loops and channel_loop_state.
type memChannelLoopSet struct {
	loops  map[[2]string]ChannelLoop           // (tenant, loop id)
	states map[[3]string]ChannelLoopTopicState // (tenant, loop id, task id)
}

// memChannelLoops is every Memory store's set; memChannelLoopsMu guards the
// map itself (two Memory values in parallel tests), s.mu each set.
var (
	memChannelLoops   = map[*Memory]*memChannelLoopSet{}
	memChannelLoopsMu sync.Mutex
)

// channelLoopsLocked is s's set, made on first use. The caller holds s.mu.
func (s *Memory) channelLoopsLocked() *memChannelLoopSet {
	memChannelLoopsMu.Lock()
	defer memChannelLoopsMu.Unlock()
	cl := memChannelLoops[s]
	if cl == nil {
		cl = &memChannelLoopSet{loops: map[[2]string]ChannelLoop{}, states: map[[3]string]ChannelLoopTopicState{}}
		memChannelLoops[s] = cl
	}
	return cl
}

// channelLoopCopy is l with its own slices.
func channelLoopCopy(l ChannelLoop) ChannelLoop {
	l.Triggers, l.Due = slices.Clone(l.Triggers), slices.Clone(l.Due)
	return l
}

// channelLoopLiveLocked reports a channel of tenant that is not archived
// (rdb 0092). The caller holds s.mu.
func (s *Memory) channelLoopLiveLocked(tenant, channel string) bool {
	s.ch.init()
	return !s.ch.archivedCh(tenant, channel)
}

// ofChannel is the loops of channel, SetAt then LoopID order, each passing
// keep. The caller holds s.mu.
func (cl *memChannelLoopSet) ofChannel(tenant, channel string, keep func(ChannelLoop) bool) []ChannelLoop {
	var out []ChannelLoop
	for k, l := range cl.loops {
		if k[0] == tenant && l.ChannelID == channel && (keep == nil || keep(l)) {
			out = append(out, channelLoopCopy(l))
		}
	}
	sortChannelLoops(out)
	return out
}

// ChannelLoops implements ChannelLoopStore.
func (s *Memory) ChannelLoops(_ context.Context, tenant, channel string) ([]ChannelLoop, error) {
	return s.channelLoops(tenant, channel, false)
}

// ChannelLoopsOn implements ChannelLoopStore.
func (s *Memory) ChannelLoopsOn(_ context.Context, tenant, channel string) ([]ChannelLoop, error) {
	return s.channelLoops(tenant, channel, true)
}

// channelLoops is channel's loops; with on only the on ones of a live channel.
func (s *Memory) channelLoops(tenant, channel string, on bool) ([]ChannelLoop, error) {
	ch, err := checkChannelLoopChannel(tenant, channel)
	if err != nil {
		return nil, ignoreNotFound(err)
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if on && !s.channelLoopLiveLocked(tenant, ch) {
		return nil, nil
	}
	return s.channelLoopsLocked().ofChannel(tenant, ch, func(l ChannelLoop) bool { return !on || l.State == TopicLoopOn }), nil
}

// AddChannelLoop implements ChannelLoopStore.
func (s *Memory) AddChannelLoop(_ context.Context, tenant string, l ChannelLoop) (ChannelLoop, error) {
	row, err := newChannelLoop(tenant, l)
	if err != nil {
		return ChannelLoop{}, err
	}
	if row.LoopID == "" {
		row.LoopID = uuid.New()
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.ch.init()
	k := [2]string{tenant, row.ChannelID}
	_, live := s.ch.rows[k]
	if _, ok := s.tenants[tenant]; !ok || (!live && !s.ch.archivedCh(tenant, row.ChannelID)) {
		return ChannelLoop{}, ErrNotFound
	}
	cl := s.channelLoopsLocked()
	if len(cl.ofChannel(tenant, row.ChannelID, nil)) >= ChannelLoopsMax {
		return ChannelLoop{}, ErrBadTopicLoop
	}
	if _, dup := cl.loops[[2]string{tenant, row.LoopID}]; dup {
		return ChannelLoop{}, ErrConflict
	}
	cl.loops[[2]string{tenant, row.LoopID}] = row
	return channelLoopCopy(row), nil
}

// EditChannelLoop implements ChannelLoopStore.
func (s *Memory) EditChannelLoop(_ context.Context, tenant, channel, loopID string, e TopicLoopEdit) (ChannelLoop, error) {
	ch, err := checkChannelLoopChannel(tenant, channel)
	if err != nil {
		return ChannelLoop{}, err
	}
	if channelLoopEditBad(e) {
		return ChannelLoop{}, ErrBadTopicLoop
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	cl := s.channelLoopsLocked()
	k := [2]string{tenant, strings.ToLower(loopID)}
	old, ok := cl.loops[k]
	if !ok || old.ChannelID != ch {
		return ChannelLoop{}, ErrNotFound
	}
	l, reset, clear, err := applyChannelLoopEdit(old, e)
	if err != nil {
		return ChannelLoop{}, err
	}
	cl.loops[k] = l
	for sk, st := range cl.states {
		if sk[0] == tenant && sk[1] == l.LoopID {
			cl.states[sk] = channelLoopStateReset(st, reset, clear)
		}
	}
	return channelLoopCopy(l), nil
}

// channelLoopStateReset is st after an edit: its hour counter reset with
// reset, its idle count cleared with clear.
func channelLoopStateReset(st ChannelLoopTopicState, reset, clear bool) ChannelLoopTopicState {
	if reset {
		st.HourStart, st.FiresInHour = time.Time{}, 0
	}
	if clear {
		st.IdleDueAt, st.IdlePost = time.Time{}, ""
	}
	return st
}

// DeleteChannelLoop implements ChannelLoopStore; its state rows go with it.
func (s *Memory) DeleteChannelLoop(_ context.Context, tenant, channel, loopID string) (bool, error) {
	ch, err := checkChannelLoopChannel(tenant, channel)
	if err != nil {
		return false, ignoreNotFound(err)
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	cl := s.channelLoopsLocked()
	k := [2]string{tenant, strings.ToLower(loopID)}
	if l, ok := cl.loops[k]; !ok || l.ChannelID != ch {
		return false, nil
	}
	cl.deleteLoop(k)
	return true, nil
}

// deleteLoop removes loop k and its state rows (the rdb 0338 cascade).
func (cl *memChannelLoopSet) deleteLoop(k [2]string) {
	delete(cl.loops, k)
	for sk := range cl.states {
		if sk[0] == k[0] && sk[1] == k[1] {
			delete(cl.states, sk)
		}
	}
}

// DeleteChannelLoops implements ChannelLoopStore.
func (s *Memory) DeleteChannelLoops(_ context.Context, tenant, channel string) (int, error) {
	ch, err := checkChannelLoopChannel(tenant, channel)
	if err != nil {
		return 0, ignoreNotFound(err)
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.channelLoopsLocked().deleteChannel(tenant, ch), nil
}

// deleteChannel removes every loop of channel and their state rows; the count.
func (cl *memChannelLoopSet) deleteChannel(tenant, channel string) int {
	n := 0
	for k, l := range cl.loops {
		if k[0] == tenant && l.ChannelID == channel {
			cl.deleteLoop(k)
			n++
		}
	}
	return n
}

// ChannelLoopStates implements ChannelLoopStore.
func (s *Memory) ChannelLoopStates(_ context.Context, tenant, taskID string, loopIDs []string) ([]ChannelLoopTopicState, error) {
	key, err := checkTopicLoopTask(tenant, taskID)
	if err != nil {
		return nil, err
	}
	ids := channelLoopIDs(loopIDs)
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []ChannelLoopTopicState
	for sk, st := range s.channelLoopsLocked().states {
		if sk[0] == tenant && sk[2] == key && (len(loopIDs) == 0 || slices.Contains(ids, sk[1])) {
			out = append(out, st)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].LoopID < out[j].LoopID })
	return out, nil
}

// CountChannelLoopFire implements ChannelLoopStore: channelLoopFireIn under s.mu.
func (s *Memory) CountChannelLoopFire(_ context.Context, tenant, loopID, taskID string, at time.Time, caps ChannelLoopCaps) (ChannelLoop, ChannelLoopTopicState, string, error) {
	if err := checkTenant(tenant); err != nil {
		return ChannelLoop{}, ChannelLoopTopicState{}, ChannelFireInactive, err
	}
	if !isUUID(loopID) || !isUUID(taskID) {
		return ChannelLoop{}, ChannelLoopTopicState{}, ChannelFireInactive, nil
	}
	at = followAt(at)
	sk := [3]string{tenant, strings.ToLower(loopID), strings.ToLower(taskID)}
	s.mu.Lock()
	defer s.mu.Unlock()
	cl := s.channelLoopsLocked()
	st, ok := cl.states[sk]
	if !ok {
		st = ChannelLoopTopicState{TenantID: sk[0], LoopID: sk[1], TaskID: sk[2]}
	}
	l, found := cl.loops[[2]string{tenant, sk[1]}]
	if !found {
		return ChannelLoop{}, st, ChannelFireInactive, nil
	}
	if !s.channelLoopLiveLocked(tenant, l.ChannelID) {
		return channelLoopCopy(l), st, ChannelFireInactive, nil
	}
	l, st, out := channelLoopFireIn(cl.ofChannel(tenant, l.ChannelID, nil), sk[1], st, at, caps)
	if out == ChannelFireOK {
		cl.loops[[2]string{tenant, sk[1]}] = l
		cl.states[sk] = st
	}
	return channelLoopCopy(l), st, out, nil
}

// ClaimDueChannelLoops implements ChannelLoopStore: every workspace's on
// loops of live channels with a time due <= at, in (tenant, channel, loop)
// order up to limit, each moved by channelLoopClaim.
func (s *Memory) ClaimDueChannelLoops(_ context.Context, at time.Time, limit int) ([]ChannelLoop, error) {
	if limit <= 0 {
		limit = channelLoopClaimDefault
	}
	at = followAt(at)
	s.mu.Lock()
	defer s.mu.Unlock()
	cl := s.channelLoopsLocked()
	var due []ChannelLoop
	for _, l := range cl.loops {
		if _, ok := channelLoopClaim(l, at); ok && s.channelLoopLiveLocked(l.TenantID, l.ChannelID) {
			due = append(due, l)
		}
	}
	sortChannelLoopsClaim(due)
	if len(due) > limit {
		due = due[:limit]
	}
	for i, old := range due {
		l, _ := channelLoopClaim(old, at)
		stored := l
		stored.Due, stored.DueAt = nil, time.Time{}
		cl.loops[[2]string{l.TenantID, l.LoopID}] = stored
		due[i] = channelLoopCopy(l)
	}
	return due, nil
}

// ClaimDueChannelLoopIdles implements ChannelLoopStore: the due idle counts
// of on no_reply_after_human loops of live channels, earliest first up to
// limit, each cleared.
func (s *Memory) ClaimDueChannelLoopIdles(_ context.Context, at time.Time, limit int) ([]ChannelLoopIdleDue, error) {
	if limit <= 0 {
		limit = channelLoopClaimDefault
	}
	at = followAt(at)
	s.mu.Lock()
	defer s.mu.Unlock()
	cl := s.channelLoopsLocked()
	var keys [][3]string
	for sk, st := range cl.states {
		l, ok := cl.loops[[2]string{sk[0], sk[1]}]
		if ok && !st.IdleDueAt.IsZero() && !st.IdleDueAt.After(at) && l.State == TopicLoopOn &&
			l.Has(LoopNoReplyAfterHuman) && s.channelLoopLiveLocked(sk[0], l.ChannelID) {
			keys = append(keys, sk)
		}
	}
	sort.Slice(keys, func(i, j int) bool {
		a, b := cl.states[keys[i]].IdleDueAt, cl.states[keys[j]].IdleDueAt
		if !a.Equal(b) {
			return a.Before(b)
		}
		return slices.Compare(keys[i][:], keys[j][:]) < 0
	})
	if len(keys) > limit {
		keys = keys[:limit]
	}
	out := make([]ChannelLoopIdleDue, 0, len(keys))
	for _, sk := range keys {
		st := cl.states[sk]
		l := channelLoopCopy(cl.loops[[2]string{sk[0], sk[1]}])
		l.Due = []string{LoopNoReplyAfterHuman}
		out = append(out, ChannelLoopIdleDue{Loop: l, TaskID: sk[2], IdlePost: st.IdlePost})
		st.IdleDueAt, st.IdlePost = time.Time{}, ""
		cl.states[sk] = st
	}
	sortChannelLoopIdles(out)
	return out, nil
}

// ArmChannelLoopIdle implements ChannelLoopStore.
func (s *Memory) ArmChannelLoopIdle(_ context.Context, tenant, channel, taskID, postID string, at time.Time) (int, error) {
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
	at = followAt(at)
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.channelLoopLiveLocked(tenant, ch) {
		return 0, nil
	}
	cl := s.channelLoopsLocked()
	n := 0
	for _, l := range cl.ofChannel(tenant, ch, func(l ChannelLoop) bool { return l.State == TopicLoopOn && l.Has(LoopNoReplyAfterHuman) }) {
		st := cl.state(tenant, l.LoopID, key)
		st.IdleDueAt, st.IdlePost = at.Add(time.Duration(l.IdleMin)*time.Minute), strings.ToLower(postID)
		cl.states[[3]string{tenant, l.LoopID, key}] = st
		n++
	}
	return n, nil
}

// state is the (loop, task) row, or a fresh one with its keys.
func (cl *memChannelLoopSet) state(tenant, loopID, taskID string) ChannelLoopTopicState {
	if st, ok := cl.states[[3]string{tenant, loopID, taskID}]; ok {
		return st
	}
	return ChannelLoopTopicState{TenantID: tenant, LoopID: loopID, TaskID: taskID}
}

// ClearChannelLoopIdle implements ChannelLoopStore.
func (s *Memory) ClearChannelLoopIdle(_ context.Context, tenant, taskID string) (int, error) {
	key, err := checkTopicLoopTask(tenant, taskID)
	if err != nil {
		return 0, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	n, cl := 0, s.channelLoopsLocked()
	for sk, st := range cl.states {
		if sk[0] == tenant && sk[2] == key && (!st.IdleDueAt.IsZero() || st.IdlePost != "") {
			cl.states[sk] = channelLoopStateReset(st, false, true)
			n++
		}
	}
	return n, nil
}

// SetChannelLoopAwaiting implements ChannelLoopStore.
func (s *Memory) SetChannelLoopAwaiting(_ context.Context, tenant, loopID, taskID, agent string, until time.Time) error {
	key, err := checkTopicLoopTask(tenant, taskID)
	if err != nil {
		return err
	}
	if len(agent) > 64 {
		return ErrBadTopicLoop
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	cl := s.channelLoopsLocked()
	id := strings.ToLower(loopID)
	if _, ok := cl.loops[[2]string{tenant, id}]; !ok {
		return ErrNotFound
	}
	st := cl.state(tenant, id, key)
	st.Awaiting, st.AwaitUntil = agent, time.Time{}
	if agent != "" && !until.IsZero() {
		st.AwaitUntil = followAt(until)
	}
	cl.states[[3]string{tenant, id, key}] = st
	return nil
}

// DeleteChannelLoopTopicState implements ChannelLoopStore.
func (s *Memory) DeleteChannelLoopTopicState(_ context.Context, tenant, taskID string) (int, error) {
	key, err := checkTopicLoopTask(tenant, taskID)
	if err != nil {
		return 0, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	n, cl := 0, s.channelLoopsLocked()
	for sk := range cl.states {
		if sk[0] == tenant && sk[2] == key {
			delete(cl.states, sk)
			n++
		}
	}
	return n, nil
}

// TenantHasChannelLoops implements ChannelLoopStore.
func (s *Memory) TenantHasChannelLoops(_ context.Context, tenant string) (bool, error) {
	if err := checkTenant(tenant); err != nil {
		return false, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	for k := range s.channelLoopsLocked().loops {
		if k[0] == tenant {
			return true, nil
		}
	}
	return false, nil
}

// reviveChannelLoopsLocked is UnarchiveChannel's part (9.5), the Memory
// twin of reviveChannelLoopsTx. The caller holds s.mu.
func (s *Memory) reviveChannelLoopsLocked(tenant, channel string, now time.Time) {
	cl := s.channelLoopsLocked()
	for _, l := range cl.ofChannel(tenant, channel, nil) {
		if l.State == TopicLoopOn {
			cl.loops[[2]string{tenant, l.LoopID}] = channelLoopRevive(l, now)
		}
		for sk, st := range cl.states {
			if sk[0] == tenant && sk[1] == l.LoopID {
				cl.states[sk] = channelLoopStateReset(st, false, true)
			}
		}
	}
}

// memOpenTopic is what ChannelOpenTopics reads of one task's rows.
type memOpenTopic struct {
	root, first *Message // its first card and its first row (the hub's channelOf)
	lastAt      time.Time
	inChannel   bool // a row (no loop prompt) in the channel, as topic_head_parts holds
}

// ChannelOpenTopics implements ChannelLoopStore: topic_head_parts' rule
// read off the messages (the channel's non-loop rows, the card's archived
// stamp, channelOf's canonical channel).
func (s *Memory) ChannelOpenTopics(_ context.Context, tenant, channel, lobbyTaskID string, beforeAt time.Time, beforeTaskID string, limit int) ([]ChannelOpenTopic, error) {
	ch, err := checkChannelLoopChannel(tenant, channel)
	if err != nil {
		return nil, ignoreNotFound(err)
	}
	if limit <= 0 {
		limit = ChannelOpenTopicsPage
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []ChannelOpenTopic
	for task, t := range s.openTopicsLocked(tenant, ch) {
		card := s.messages[[2]string{tenant, task}]
		after := beforeAt.IsZero() || t.lastAt.Before(beforeAt) || (t.lastAt.Equal(beforeAt) && task < strings.ToLower(beforeTaskID))
		if !t.inChannel || task == strings.ToLower(lobbyTaskID) || (card != nil && !card.ArchivedAt.IsZero()) || !after ||
			memCanonicalChannel(t) != ch {
			continue
		}
		out = append(out, ChannelOpenTopic{TaskID: task, LastAt: t.lastAt})
	}
	sort.Slice(out, func(i, j int) bool {
		if !out[i].LastAt.Equal(out[j].LastAt) {
			return out[i].LastAt.After(out[j].LastAt)
		}
		return out[i].TaskID > out[j].TaskID
	})
	if len(out) > limit {
		out = out[:limit]
	}
	return out, nil
}

// openTopicsLocked reads every task of tenant once: its first card, its
// first row and its newest non-loop row in channel. The caller holds s.mu.
func (s *Memory) openTopicsLocked(tenant, channel string) map[string]*memOpenTopic {
	by := map[string]*memOpenTopic{}
	first := func(a, b *Message) bool {
		return a == nil || b.ReceivedAt.Before(a.ReceivedAt) || (b.ReceivedAt.Equal(a.ReceivedAt) && b.MsgID < a.MsgID)
	}
	for k, m := range s.messages {
		if k[0] != tenant {
			continue
		}
		t := by[m.TaskID]
		if t == nil {
			t = &memOpenTopic{}
			by[m.TaskID] = t
		}
		if m.IsParent == 1 && first(t.root, m) {
			t.root = m
		}
		if first(t.first, m) {
			t.first = m
		}
		if m.Channel == channel && m.LoopID == "" && (!t.inChannel || m.ReceivedAt.After(t.lastAt)) {
			t.inChannel, t.lastAt = true, m.ReceivedAt.UTC()
		}
	}
	return by
}

// memCanonicalChannel is the hub's channelOf on t: the first card's
// channel, else the first row's.
func memCanonicalChannel(t *memOpenTopic) string {
	if t.root != nil && t.root.Channel != "" {
		return t.root.Channel
	}
	if t.first != nil {
		return t.first.Channel
	}
	return ""
}
