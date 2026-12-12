package store

import (
	"context"
	"errors"
	"strings"
	"time"
)

// Silent discussion loop run history (spec 182 v0.18 section 11, rdb 0368,
// SPL-7654). Every silent fire records one topic_loop_runs row keyed by its
// prompt msg_id (run_id = prompt_msg_id); the seat's reply closes it as ok
// (hidden) or failed (prompt revealed + reply visible).

// The outcomes of a silent loop run (topic_loop_runs.outcome).
const (
	// LoopRunRunning is a fired run whose seat has not replied yet.
	LoopRunRunning = "running"
	// LoopRunOK is a run whose reply closed it as ok; it stays hidden.
	LoopRunOK = "ok"
	// LoopRunFailed is a run whose reply closed it as failed; its prompt is revealed.
	LoopRunFailed = "failed"
	// LoopRunNoTarget is a run that found no seat to send the prompt to.
	LoopRunNoTarget = "no_target"
)

// The limits of the run history.
const (
	// LoopRunPromptMax is the most runes stored in prompt_text.
	LoopRunPromptMax = 2000
	// LoopRunReplyMax is the most runes stored in reply_text.
	LoopRunReplyMax = 2000
	// LoopRunsDefaultLimit is the rows a runs list returns when no limit is asked.
	LoopRunsDefaultLimit = 20
	// LoopRunsMaxLimit is the most rows a runs list returns.
	LoopRunsMaxLimit = 50
)

// ErrBadTopicLoopRun reports an invalid silent loop run write.
var ErrBadTopicLoopRun = errors.New("store: invalid topic loop run")

// TopicLoopRun is one topic_loop_runs row (spec 182 section 11.4).
type TopicLoopRun struct {
	TenantID    string
	RunID       string // uuid, lower case (same as PromptMsgID when minted by hub)
	LoopID      string // uuid, lower case
	TaskID      string // uuid, lower case
	AgentID     string
	PromptMsgID string // uuid, lower case
	ReplyMsgID  string // uuid, lower case; "" while running
	StartedAt   time.Time
	FinishedAt  time.Time // zero while running
	Outcome     string    // LoopRunRunning | LoopRunOK | LoopRunFailed
	Shown       bool
	PromptText  string
	ReplyText   string
}

// TopicLoopRunFinish closes a running silent run of (LoopID, AgentID) —
// specifically RunID when set, else the newest running run.
type TopicLoopRunFinish struct {
	RunID      string // optional uuid; when set, close this exact run
	LoopID     string
	AgentID    string
	Outcome    string // LoopRunOK | LoopRunFailed
	Shown      bool
	ReplyMsgID string
	ReplyText  string
	At         time.Time
}

// TopicLoopRunStore persists silent loop runs and reveals failed silent prompts.
// Implemented by Memory and Postgres; read by the hub as an optional interface.
type TopicLoopRunStore interface {
	// AddTopicLoopRun records a newly fired silent run (idempotent on RunID).
	AddTopicLoopRun(ctx context.Context, tenant string, r TopicLoopRun) (TopicLoopRun, error)
	// FindRunningTopicLoopRun looks up the running silent run on taskID whose
	// prompt_msg_id == promptMsgID and agent_id == agentID, returning true only
	// when its loop is silent and it is the newest running run of that loop
	// (regardless of the 30 min await window: spec 182 v0.19 W2/W3).
	FindRunningTopicLoopRun(ctx context.Context, tenant, taskID, promptMsgID, agentID string) (TopicLoopRun, bool, error)
	// FinishTopicLoopRun updates the targeted (or newest) running run for (LoopID, AgentID).
	// Returns (row, true, nil) when a running run was closed, else (zero, false, nil).
	FinishTopicLoopRun(ctx context.Context, tenant string, f TopicLoopRunFinish) (TopicLoopRun, bool, error)
	// ListTopicLoopRuns returns up to limit runs of (taskID, loopID), newest first.
	ListTopicLoopRuns(ctx context.Context, tenant, taskID, loopID string, limit int) ([]TopicLoopRun, error)
	// RevealTopicLoopMessage clears messages.loop_id on a hidden prompt row so it
	// becomes visible in topic views, topic heads, and browser fan-out.
	RevealTopicLoopMessage(ctx context.Context, tenant, msgID string) (Message, bool, error)
}

var (
	_ TopicLoopRunStore = (*Memory)(nil)
	_ TopicLoopRunStore = (*Postgres)(nil)
)

func clipLoopRunText(s string, maxRunes int) string {
	s = strings.TrimSpace(s)
	if r := []rune(s); len(r) > maxRunes {
		return string(r[:maxRunes])
	}
	return s
}

func normLoopRunLimit(limit int) int {
	if limit <= 0 {
		return LoopRunsDefaultLimit
	}
	if limit > LoopRunsMaxLimit {
		return LoopRunsMaxLimit
	}
	return limit
}

func normTopicLoopRun(tenant string, r TopicLoopRun) (TopicLoopRun, error) {
	if err := checkTenant(tenant); err != nil {
		return TopicLoopRun{}, err
	}
	if !isUUID(r.LoopID) || !isUUID(r.TaskID) {
		return TopicLoopRun{}, ErrBadTopicLoopRun
	}
	if r.Outcome == "" {
		r.Outcome = LoopRunRunning
	}
	if r.Outcome != LoopRunRunning && r.Outcome != LoopRunOK && r.Outcome != LoopRunFailed && r.Outcome != LoopRunNoTarget {
		return TopicLoopRun{}, ErrBadTopicLoopRun
	}
	if r.Outcome == LoopRunNoTarget {
		if (r.PromptMsgID != "" && !isUUID(r.PromptMsgID)) || !isUUID(r.RunID) || len(r.AgentID) > 64 {
			return TopicLoopRun{}, ErrBadTopicLoopRun
		}
	} else {
		if !isUUID(r.PromptMsgID) {
			return TopicLoopRun{}, ErrBadTopicLoopRun
		}
		if r.RunID == "" {
			r.RunID = r.PromptMsgID
		}
		if !isUUID(r.RunID) || r.AgentID == "" || len(r.AgentID) > 64 {
			return TopicLoopRun{}, ErrBadTopicLoopRun
		}
	}
	if r.ReplyMsgID != "" && !isUUID(r.ReplyMsgID) {
		return TopicLoopRun{}, ErrBadTopicLoopRun
	}
	r.TenantID = tenant
	r.RunID = strings.ToLower(r.RunID)
	r.LoopID = strings.ToLower(r.LoopID)
	r.TaskID = strings.ToLower(r.TaskID)
	r.PromptMsgID = strings.ToLower(r.PromptMsgID)
	r.ReplyMsgID = strings.ToLower(r.ReplyMsgID)
	r.StartedAt = followAt(r.StartedAt)
	if !r.FinishedAt.IsZero() {
		r.FinishedAt = r.FinishedAt.UTC()
	}
	r.PromptText = clipLoopRunText(r.PromptText, LoopRunPromptMax)
	r.ReplyText = clipLoopRunText(r.ReplyText, LoopRunReplyMax)
	return r, nil
}

func normTopicLoopRunFinish(tenant string, f TopicLoopRunFinish) (TopicLoopRunFinish, error) {
	if err := checkTenant(tenant); err != nil {
		return TopicLoopRunFinish{}, err
	}
	if !isUUID(f.LoopID) || f.AgentID == "" || len(f.AgentID) > 64 || (f.RunID != "" && !isUUID(f.RunID)) {
		return TopicLoopRunFinish{}, ErrBadTopicLoopRun
	}
	if f.Outcome != LoopRunOK && f.Outcome != LoopRunFailed {
		return TopicLoopRunFinish{}, ErrBadTopicLoopRun
	}
	if f.ReplyMsgID != "" && !isUUID(f.ReplyMsgID) {
		return TopicLoopRunFinish{}, ErrBadTopicLoopRun
	}
	f.RunID = strings.ToLower(f.RunID)
	f.LoopID = strings.ToLower(f.LoopID)
	f.ReplyMsgID = strings.ToLower(f.ReplyMsgID)
	f.ReplyText = clipLoopRunText(f.ReplyText, LoopRunReplyMax)
	f.At = followAt(f.At)
	return f, nil
}
