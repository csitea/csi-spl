package store

import (
	"context"
	"sort"
	"time"
)

// memChannels is Memory's copy of channels / channel_subscriptions; zero value
// is empty. Guarded by Memory.mu.
type memChannels struct {
	rows map[[2]string]Channel             // (tenant, channel)
	subs map[[2]string]map[string][]string // (tenant, box) → channel → agents
	// humans is the 0028 half: (tenant, channel) → human → added_by.
	humans map[[2]string]map[string]string
	// invited is (tenant, channel, box, agent) added from Properties.
	// SetSubscriptions replaces subs and does not touch this.
	invited map[[4]string]struct{}
	// removed is the same key for an agent a member took out. Announce
	// must not put that agent back into that channel.
	removed map[[4]string]struct{}
	// archived holds the rows ArchiveChannel took out of rows (rdb 0092).
	// humans, subs and invited keep their entries for UnarchiveChannel; every
	// live read skips them through archivedCh().
	archived map[[2]string]Channel
	// backfilled is the rdb 0066 stamp per invited seat (backfill_memory.go).
	// It survives a remove and a re-invite, as the column does.
	backfilled map[[4]string]time.Time
	// ai is the rdb 0189 switch per (tenant, channel); absent = follow the
	// workspace default (channel_ai_agents.go).
	ai map[[2]string]bool
	// humansOnly is the rdb 0206 mark per (tenant, channel)
	// (channel_humans_only.go).
	humansOnly map[[2]string]bool
	// defPrio is the rdb 0332 default priority per (tenant, channel); absent
	// = unset (channel_default_priority.go).
	defPrio map[[2]string]ChannelDefaultPrio
}

// archivedCh reports an archived channel of tenant. Caller holds Memory.mu.
func (c *memChannels) archivedCh(tenant, channel string) bool {
	_, ok := c.archived[[2]string{tenant, channel}]
	return ok
}

func (c *memChannels) init() {
	if c.rows == nil {
		c.rows = map[[2]string]Channel{}
		c.subs = map[[2]string]map[string][]string{}
		c.invited = map[[4]string]struct{}{}
		c.removed = map[[4]string]struct{}{}
	}
	if c.invited == nil {
		c.invited = map[[4]string]struct{}{}
	}
	if c.removed == nil {
		c.removed = map[[4]string]struct{}{}
	}
	if c.archived == nil {
		c.archived = map[[2]string]Channel{}
	}
	if c.backfilled == nil {
		c.backfilled = map[[4]string]time.Time{}
	}
	if c.ai == nil {
		c.ai = map[[2]string]bool{}
	}
	if c.humansOnly == nil {
		c.humansOnly = map[[2]string]bool{}
	}
	if c.defPrio == nil {
		c.defPrio = map[[2]string]ChannelDefaultPrio{}
	}
}

// seedLocked adds the default channel rows of tenant (CreateTenant).
func (c *memChannels) seedLocked(tenant string, now time.Time) {
	c.init()
	for _, d := range DefaultChannels {
		k := [2]string{tenant, d}
		if _, ok := c.rows[k]; !ok {
			c.rows[k] = Channel{TenantID: tenant, ChannelID: d, Name: d, CreatedBy: "hub", CreatedAt: now}
		}
	}
}

func (s *Memory) CreateChannel(_ context.Context, c Channel) error {
	if !ValidChannelID(c.ChannelID) || ChannelReserved(c.ChannelID) {
		return ErrConflict
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.tenants[c.TenantID]; !ok {
		return ErrNotFound
	}
	s.ch.init()
	k := [2]string{c.TenantID, c.ChannelID}
	if _, ok := s.ch.rows[k]; ok || s.ch.archivedCh(c.TenantID, c.ChannelID) || IsDefaultChannel(c.ChannelID) {
		return ErrConflict
	}
	s.ch.rows[k] = c
	return nil
}

func (s *Memory) Channel(_ context.Context, tenant, id string) (Channel, error) {
	id = NormalizeChannel(id)
	s.mu.Lock()
	defer s.mu.Unlock()
	s.ch.init()
	if c, ok := s.ch.rows[[2]string{tenant, id}]; ok {
		return c, nil
	}
	if IsDefaultChannel(id) {
		return Channel{TenantID: tenant, ChannelID: id, Name: id, CreatedBy: "hub"}, nil
	}
	return Channel{}, ErrNotFound
}

func (s *Memory) SetMembersOpenInvite(_ context.Context, tenant, id string, open bool) error {
	id = NormalizeChannel(id)
	if ChannelPublic(id) {
		return ErrConflict
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.ch.init()
	k := [2]string{tenant, id}
	c, ok := s.ch.rows[k]
	if !ok {
		return ErrNotFound
	}
	c.MembersOpenInvite = open
	s.ch.rows[k] = c
	return nil
}

func (s *Memory) ChannelKnown(_ context.Context, tenant, id string) (bool, error) {
	if IsDefaultChannel(id) || id == ChannelIssues { // the issue discussions have no row
		return true, nil
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.ch.init()
	_, ok := s.ch.rows[[2]string{tenant, id}]
	return ok, nil
}

// DeleteChannel HARD-deletes a channel (live or archived): its row, its
// membership rows and its messages are all removed, so the slug is free.
func (s *Memory) DeleteChannel(_ context.Context, tenant, id, by string, now time.Time) ([]IssueFollow, error) {
	id = NormalizeChannel(id)
	if IsDefaultChannel(id) {
		return nil, ErrConflict
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.ch.init()
	k := [2]string{tenant, id}
	c, archived := s.ch.rows[k], false
	if _, ok := s.ch.rows[k]; !ok {
		if c, archived = s.ch.archived[k]; !archived {
			return nil, ErrNotFound
		}
	}
	if len(c.CreatedBy) < 4 || c.CreatedBy[:4] != "HUM-" { // the 0092 CHECK
		return nil, ErrConflict
	}
	delete(s.ch.rows, k)
	delete(s.ch.archived, k)
	delete(s.ch.humans, k)
	delete(s.ch.ai, k)
	delete(s.ch.defPrio, k)
	// rdb 0338: the channel_loops FK cascade
	s.channelLoopsLocked().deleteChannel(tenant, id)
	for key := range s.ch.invited { // channel_subscriptions / backfill rows
		if key[0] == tenant && key[1] == id {
			delete(s.ch.invited, key)
			delete(s.ch.removed, key)
			delete(s.ch.backfilled, key)
		}
	}
	for key := range s.ch.removed {
		if key[0] == tenant && key[1] == id {
			delete(s.ch.removed, key)
		}
	}
	for sk, bag := range s.ch.subs {
		if sk[0] == tenant {
			delete(bag, id)
		}
	}
	followed := s.followLocked(tenant, s.channelTasksLocked(tenant, id), IssueFollowDelete, by, now) // SPL-5284
	for mk, m := range s.messages {                                                                  // its messages and the rows that reference them
		if mk[0] == tenant && m.Channel == id {
			delete(s.messages, mk)
			s.dropMessageTagsLocked(tenant, []string{mk[1]}) // rdb 0423's message_tags_drop
			delete(s.revisions, mk)
			delete(s.kindChanges, mk)
			delete(s.reactions, mk)
			for dk := range s.deliveries {
				if dk[0] == tenant && dk[1] == mk[1] {
					delete(s.deliveries, dk)
				}
			}
		}
	}
	return followed, nil
}

// firstOfTaskLocked reports whether m is its task's opening card (no earlier
// is_parent=1 row of the same task). Caller holds Memory.mu.
func (s *Memory) firstOfTaskLocked(tenant string, m *Message) bool {
	for k, o := range s.messages {
		if k[0] == tenant && o.TaskID == m.TaskID && parentBit(o.IsParent) == 1 &&
			newer(m.ReceivedAt, m.MsgID, o.ReceivedAt, o.MsgID) {
			return false
		}
	}
	return true
}

// ArchiveChannel hides a channel, reserves its slug and stamps its topic
// cards (rdb 0092). The cards it stamps carry the channel's archived_at, so
// UnarchiveChannel can tell them from cards archived on their own before.
// Its channel loops are kept and stay silent while it is archived (spec 182
// 9.5): every read that fires checks channelLoopLiveLocked.
func (s *Memory) ArchiveChannel(_ context.Context, tenant, id, by string, now time.Time) ([]IssueFollow, error) {
	id = NormalizeChannel(id)
	if IsDefaultChannel(id) {
		return nil, ErrConflict
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.ch.init()
	k := [2]string{tenant, id}
	c, ok := s.ch.rows[k]
	if !ok { // absent or already archived
		return nil, ErrNotFound
	}
	if len(c.CreatedBy) < 4 || c.CreatedBy[:4] != "HUM-" { // the 0092 CHECK
		return nil, ErrConflict
	}
	c.ArchivedAt, c.ArchivedBy = now, by
	delete(s.ch.rows, k)
	s.ch.archived[k] = c
	var tasks []string
	for _, m := range s.messages {
		if m.TenantID == tenant && m.Channel == id && parentBit(m.IsParent) == 1 &&
			m.ArchivedAt.IsZero() && s.firstOfTaskLocked(tenant, m) {
			m.ArchivedAt, m.ArchivedBy = now, by
			tasks = append(tasks, m.TaskID)
		}
	}
	return s.followLocked(tenant, tasks, IssueFollowArchive, by, now), nil // SPL-5284
}

// channelTasksLocked is the distinct tasks of channel id's messages.
func (s *Memory) channelTasksLocked(tenant, id string) []string {
	seen := map[string]bool{}
	var out []string
	for _, m := range s.messages {
		if m.TenantID == tenant && m.Channel == id && !seen[m.TaskID] {
			seen[m.TaskID] = true
			out = append(out, m.TaskID)
		}
	}
	return out
}

// UnarchiveChannel restores the channel and only the cards this archive
// stamped (same archived_at). Cards archived individually before keep theirs.
func (s *Memory) UnarchiveChannel(_ context.Context, tenant, id, by string) ([]IssueFollow, error) {
	id = NormalizeChannel(id)
	s.mu.Lock()
	defer s.mu.Unlock()
	s.ch.init()
	k := [2]string{tenant, id}
	c, ok := s.ch.archived[k]
	if !ok {
		return nil, ErrNotFound
	}
	at := c.ArchivedAt
	c.ArchivedAt, c.ArchivedBy = time.Time{}, ""
	delete(s.ch.archived, k)
	s.ch.rows[k] = c
	s.reviveChannelLoopsLocked(tenant, id, followAt(time.Time{})) // spec 182 9.5
	var tasks []string
	for _, m := range s.messages {
		if m.TenantID == tenant && m.Channel == id && !m.ArchivedAt.IsZero() && m.ArchivedAt.Equal(at) {
			m.ArchivedAt, m.ArchivedBy = time.Time{}, ""
			tasks = append(tasks, m.TaskID)
		}
	}
	return s.unfollowLocked(tenant, tasks, followBy(by), time.Time{}), nil // SPL-5284
}

func (s *Memory) ArchivedChannel(_ context.Context, tenant, id string) (Channel, bool, error) {
	id = NormalizeChannel(id)
	s.mu.Lock()
	defer s.mu.Unlock()
	s.ch.init()
	c, ok := s.ch.archived[[2]string{tenant, id}]
	if !ok {
		return Channel{}, false, nil
	}
	return c, true, nil
}

// SetSubscriptions records one box announce.
//
// an announce seats nobody (see the Postgres store); it only
// clears what an older announce seated.
func (s *Memory) SetSubscriptions(_ context.Context, tenant, box string, _, _ []string, _ time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.ch.init()
	delete(s.ch.subs, [2]string{tenant, box})
	return nil
}

// InviteChannelAgent keeps the agent in the channel across later announces.
func (s *Memory) InviteChannelAgent(_ context.Context, tenant, channel, box, agent string, _ time.Time) error {
	if !ValidChannelID(channel) {
		return ErrConflict
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.ch.init()
	if _, ok := s.ch.rows[[2]string{tenant, channel}]; !ok && !IsDefaultChannel(channel) {
		return ErrNotFound
	}
	key := [4]string{tenant, channel, box, agent}
	delete(s.ch.removed, key)
	s.ch.invited[key] = struct{}{}
	return nil
}

// RemoveChannelAgent records that this agent must stay out, including
// across a later announce of the same channel.
func (s *Memory) RemoveChannelAgent(_ context.Context, tenant, channel, box, agent string, _ time.Time) error {
	if !ValidChannelID(channel) {
		return ErrConflict
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.ch.init()
	if _, ok := s.ch.rows[[2]string{tenant, channel}]; !ok && !IsDefaultChannel(channel) {
		return ErrNotFound
	}
	key := [4]string{tenant, channel, box, agent}
	delete(s.ch.invited, key)
	if bag := s.ch.subs[[2]string{tenant, box}]; bag != nil {
		src := append([]string(nil), bag[channel]...)
		kept := make([]string, 0, len(src))
		for _, id := range src {
			if id != agent {
				kept = append(kept, id)
			}
		}
		bag[channel] = kept
	}
	s.ch.removed[key] = struct{}{}
	return nil
}

func (s *Memory) ChannelMembers(_ context.Context, tenant, channel string) (map[string][]string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.ch.init()
	out := map[string][]string{}
	if s.ch.archivedCh(tenant, channel) {
		return out, nil
	}
	for k, m := range s.ch.subs {
		if k[0] != tenant {
			continue
		}
		for _, id := range m[channel] {
			if _, gone := s.ch.removed[[4]string{tenant, channel, k[1], id}]; gone {
				continue
			}
			out[k[1]] = append(out[k[1]], id)
		}
	}
	for key := range s.ch.invited {
		if key[0] != tenant || key[1] != channel {
			continue
		}
		box, agent := key[2], key[3]
		if _, out := s.ch.removed[[4]string{tenant, channel, box, agent}]; out {
			continue
		}
		have := false
		for _, id := range out[box] {
			if id == agent {
				have = true
				break
			}
		}
		if !have {
			out[box] = append(out[box], agent)
		}
	}
	for box, ids := range out {
		sort.Strings(ids)
		out[box] = ids
	}
	return out, nil
}

func (s *Memory) ViewChannelStats(_ context.Context, tenant string, now time.Time, reads map[string]ReadMark, reader, lobby string) ([]ChannelStat, error) {
	return s.viewChannelStats(tenant, ChannelStatsQuery{Now: now, Reads: reads, Reader: reader, Lobby: lobby}, false), nil
}

// ViewChannelStatsIssues is ViewChannelStats plus the #issues row (SPL-9231).
func (s *Memory) ViewChannelStatsIssues(_ context.Context, tenant string, now time.Time, reads map[string]ReadMark, reader, lobby string) ([]ChannelStat, error) {
	return s.viewChannelStats(tenant, ChannelStatsQuery{Now: now, Reads: reads, Reader: reader, Lobby: lobby}, true), nil
}

func (s *Memory) viewChannelStats(tenant string, q ChannelStatsQuery, issues bool) []ChannelStat {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.ch.init()
	q.Reads = s.withStoredChannelMarksLocked(tenant, q.Reader, q.Reads)
	by := s.seedChannelStatsLocked(tenant)
	posters := s.tallyChannelStatsLocked(by, tenant, q)
	s.channelStatMembersLocked(by, tenant, posters)
	return s.visibleChannelStatsLocked(by, tenant, issues)
}

// channelStatSet is ViewChannelStats' working set: one stat per channel id.
type channelStatSet struct {
	tenant string
	by     map[string]*ChannelStat
}

// get returns the stat of channel id, adding an empty one on first use.
func (b *channelStatSet) get(id string) *ChannelStat {
	st := b.by[id]
	if st == nil {
		st = &ChannelStat{Channel: Channel{TenantID: b.tenant, ChannelID: id, Name: id}, Default: IsDefaultChannel(id)}
		if st.Default {
			st.CreatedBy = "hub"
		}
		b.by[id] = st
	}
	return st
}

// seedChannelStatsLocked starts the set with DefaultChannels and the tenant's stored channel rows.
func (s *Memory) seedChannelStatsLocked(tenant string) *channelStatSet {
	by := &channelStatSet{tenant: tenant, by: map[string]*ChannelStat{}}
	for _, d := range DefaultChannels {
		by.get(d)
	}
	for k, c := range s.ch.rows {
		if k[0] == tenant {
			st := by.get(k[1])
			st.Name, st.Description, st.CreatedBy, st.CreatedAt, st.MembersOpenInvite = c.Name, c.Description, c.CreatedBy, c.CreatedAt, c.MembersOpenInvite
		}
	}
	return by
}

// tallyChannelStatsLocked counts the live messages per channel (count, last, unread) and returns each channel's posters.
func (s *Memory) tallyChannelStatsLocked(by *channelStatSet, tenant string, q ChannelStatsQuery) map[string]map[string]bool {
	posters := map[string]map[string]bool{}
	for _, m := range s.liveLocked(tenant, q.Now) { // oldest first
		if m.Channel == "" || m.LoopID != "" || q.Skip.skips(m) { // spec 182 5.2
			continue
		}
		st := by.get(m.Channel)
		st.Count++
		st.LastAt, st.LastMsgID = m.ReceivedAt, m.MsgID
		if r, ok := q.Reads[m.Channel]; (!ok || s.markedNewLocked(tenant, q.Reader, m, r)) && !OwnLine(m.FromID, m.TypedBy, q.Reader, ok) && !s.archivedHiddenLocked(tenant, m, q.Lobby) {
			st.Unread++
		}
		if posters[m.Channel] == nil {
			posters[m.Channel] = map[string]bool{}
		}
		posters[m.Channel][m.FromID] = true
	}
	return posters
}

// channelStatMembersLocked sets each channel's Posters, Agents and Boxes from the posters, subs and open invites.
func (s *Memory) channelStatMembersLocked(by *channelStatSet, tenant string, posters map[string]map[string]bool) {
	for id, st := range by.by {
		st.Posters = len(posters[id])
		boxes := map[string]bool{}
		for k, m := range s.ch.subs {
			if k[0] == tenant && len(m[id]) > 0 {
				st.Agents += len(m[id])
				boxes[k[1]] = true
			}
		}
		for k := range s.ch.invited {
			if k[0] != tenant || k[1] != id {
				continue
			}
			if _, gone := s.ch.removed[k]; gone {
				continue
			}
			announced := false
			for _, a := range s.ch.subs[[2]string{tenant, k[2]}][id] {
				announced = announced || a == k[3]
			}
			if !announced {
				st.Agents++
				boxes[k[2]] = true
			}
		}
		st.Boxes = len(boxes)
	}
}

// visibleChannelStatsLocked drops hidden and archived channels and sorts the rest.
// issues keeps the #issues row (SPL-9231, issueChannelRow).
func (s *Memory) visibleChannelStatsLocked(by *channelStatSet, tenant string, issues bool) []ChannelStat {
	out := make([]ChannelStat, 0, len(by.by)+1)
	if issues {
		issueChannelRow(by.get(ChannelIssues))
	}
	for id, st := range by.by {
		if (!ChannelHidden(id) || (issues && id == ChannelIssues)) && !s.ch.archivedCh(tenant, id) { // issue discussions are not a channel; rdb 0052
			out = append(out, *st)
		}
	}
	SortChannelStats(out) // newest activity first
	return out
}
