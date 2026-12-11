package store

import (
	"context"
	"sort"
	"strings"
)

// Memory side of topic_loop_runs.go (spec 182 v0.18, SPL-7654).

var memTopicLoopRuns = map[*Memory]map[[2]string]TopicLoopRun{}

func (s *Memory) topicLoopRunsLocked() map[[2]string]TopicLoopRun {
	m := memTopicLoopRuns[s]
	if m == nil {
		m = map[[2]string]TopicLoopRun{}
		memTopicLoopRuns[s] = m
	}
	return m
}

func (s *Memory) deleteTopicLoopRunsByLoopLocked(tenant, loopID string) {
	runs := memTopicLoopRuns[s]
	for k, r := range runs {
		if k[0] == tenant && r.LoopID == loopID {
			delete(runs, k)
		}
	}
}

// AddTopicLoopRun implements TopicLoopRunStore.
func (s *Memory) AddTopicLoopRun(_ context.Context, tenant string, r TopicLoopRun) (TopicLoopRun, error) {
	row, err := normTopicLoopRun(tenant, r)
	if err != nil {
		return TopicLoopRun{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.topicLoopsLocked()[[2]string{tenant, row.LoopID}]; !ok {
		return TopicLoopRun{}, ErrNotFound
	}
	runs := s.topicLoopRunsLocked()
	k := [2]string{tenant, row.RunID}
	if prev, exists := runs[k]; exists {
		return prev, nil
	}
	runs[k] = row
	return row, nil
}

// FindRunningTopicLoopRun implements TopicLoopRunStore.
func (s *Memory) FindRunningTopicLoopRun(_ context.Context, tenant, taskID, promptMsgID, agentID string) (TopicLoopRun, bool, error) {
	if err := checkTenant(tenant); err != nil {
		return TopicLoopRun{}, false, err
	}
	if !isUUID(taskID) || !isUUID(promptMsgID) || agentID == "" {
		return TopicLoopRun{}, false, nil
	}
	tid, pid := strings.ToLower(taskID), strings.ToLower(promptMsgID)
	s.mu.Lock()
	defer s.mu.Unlock()
	runs := s.topicLoopRunsLocked()
	r, ok := runs[[2]string{tenant, pid}]
	if !ok || r.TaskID != tid || r.PromptMsgID != pid || r.AgentID != agentID || r.Outcome != LoopRunRunning {
		return TopicLoopRun{}, false, nil
	}
	l, hasLoop := s.topicLoopsLocked()[[2]string{tenant, r.LoopID}]
	if !hasLoop || !l.Silent {
		return TopicLoopRun{}, false, nil
	}
	for k, other := range runs {
		if k[0] != tenant || other.LoopID != r.LoopID || other.Outcome != LoopRunRunning {
			continue
		}
		if other.StartedAt.After(r.StartedAt) || (other.StartedAt.Equal(r.StartedAt) && other.RunID > r.RunID) {
			return TopicLoopRun{}, false, nil
		}
	}
	return r, true, nil
}

// FinishTopicLoopRun implements TopicLoopRunStore.
func (s *Memory) FinishTopicLoopRun(_ context.Context, tenant string, f TopicLoopRunFinish) (TopicLoopRun, bool, error) {
	nf, err := normTopicLoopRunFinish(tenant, f)
	if err != nil {
		return TopicLoopRun{}, false, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	runs := s.topicLoopRunsLocked()
	var bestKey [2]string
	var best TopicLoopRun
	found := false
	for k, r := range runs {
		if k[0] != tenant || r.LoopID != nf.LoopID || r.AgentID != nf.AgentID || r.Outcome != LoopRunRunning {
			continue
		}
		if nf.RunID != "" && r.RunID != nf.RunID {
			continue
		}
		if !found || r.StartedAt.After(best.StartedAt) || (r.StartedAt.Equal(best.StartedAt) && r.RunID > best.RunID) {
			bestKey, best, found = k, r, true
		}
	}
	if !found {
		return TopicLoopRun{}, false, nil
	}
	best.Outcome = nf.Outcome
	best.Shown = nf.Shown
	best.ReplyMsgID = nf.ReplyMsgID
	best.ReplyText = nf.ReplyText
	best.FinishedAt = nf.At
	runs[bestKey] = best
	return best, true, nil
}

// ListTopicLoopRuns implements TopicLoopRunStore.
func (s *Memory) ListTopicLoopRuns(_ context.Context, tenant, taskID, loopID string, limit int) ([]TopicLoopRun, error) {
	task, err := checkTopicLoopTask(tenant, taskID)
	if err != nil {
		return nil, err
	}
	if !isUUID(loopID) {
		return nil, ErrNotFound
	}
	lid := strings.ToLower(loopID)
	lim := normLoopRunLimit(limit)
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []TopicLoopRun
	for k, r := range s.topicLoopRunsLocked() {
		if k[0] == tenant && r.TaskID == task && r.LoopID == lid {
			out = append(out, r)
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if !out[i].StartedAt.Equal(out[j].StartedAt) {
			return out[i].StartedAt.After(out[j].StartedAt)
		}
		return out[i].RunID > out[j].RunID
	})
	if len(out) > lim {
		out = out[:lim]
	}
	return out, nil
}

// RevealTopicLoopMessage implements TopicLoopRunStore.
func (s *Memory) RevealTopicLoopMessage(_ context.Context, tenant, msgID string) (Message, bool, error) {
	if err := checkTenant(tenant); err != nil {
		return Message{}, false, err
	}
	if !isUUID(msgID) {
		return Message{}, false, nil
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	m, ok := s.messages[[2]string{tenant, msgID}]
	if !ok {
		m, ok = s.messages[[2]string{tenant, strings.ToLower(msgID)}]
	}
	if !ok || m.LoopID == "" {
		return Message{}, false, nil
	}
	m.LoopID = ""
	return *m, true, nil
}
