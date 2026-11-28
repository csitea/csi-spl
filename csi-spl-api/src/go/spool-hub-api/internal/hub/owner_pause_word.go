package hub

import (
	"context"
	"regexp"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
)

// A post in the discussion pauses or resumes its agents (spec 179 3.2 Door B
// layer B1, 4.1 item 2, row B2; owner Q4 A, msg f88b925f: "the hub acts at
// once on an exact one-line directive"). In the incident no agent was in
// the topic yet, so the hub reads the post itself, with no agent and no
// model in between:
//   - a stored browser post (wuiAfterStore), not a note to self, not in the
//     lobby, by a member session;
//   - its first line of own text (prioOwnText: no code, no "> " quote) is
//     the whole directive sentence, ending at ".", "!" or the end of the
//     line, so a question or a condition never matches: "Pause agents?",
//     "Pause agents tomorrow" and "pause agents if CI is red" stay talk;
//   - the poster passes the pause's own doors (mayPauseTopic: "Who can
//     archive topics", spec 179 3.1); a demo visitor never.
// The rest of that line after the "." or "!", and the lines after it, are
// the pause's reason (the store cuts it to 500 characters). Any other
// phrasing is the dispatcher's to relay (box_topic_pause.go, layer B2).

var (
	pauseWordRe  = regexp.MustCompile(`(?i)^\s*(?:/pause(?:-agents)?|pause\s+(?:all\s+)?agents(?:\s+on\s+this\s+(?:discussion|topic))?)\s*(?:[.!]\s*(?P<reason>.*))?$`)
	resumeWordRe = regexp.MustCompile(`(?i)^\s*(?:/resume(?:-agents)?|(?:resume|unpause)\s+(?:all\s+)?agents(?:\s+on\s+this\s+(?:discussion|topic))?)\s*(?:[.!].*)?$`)
)

// The directives a post may carry.
const (
	pauseWordNone = iota
	pauseWordPause
	pauseWordResume
)

// pauseDirective is the directive body opens with and, for a pause, its
// reason; pauseWordNone when its first line of own text is not one.
func pauseDirective(body string) (int, string) {
	lines := strings.Split(prioOwnText(body), "\n")
	first := 0
	for first < len(lines) && strings.TrimSpace(lines[first]) == "" {
		first++
	}
	if first == len(lines) {
		return pauseWordNone, ""
	}
	line := strings.TrimRight(lines[first], "\r")
	if resumeWordRe.MatchString(line) {
		return pauseWordResume, ""
	}
	sm := pauseWordRe.FindStringSubmatch(line)
	if sm == nil {
		return pauseWordNone, ""
	}
	why := append([]string{sm[pauseWordRe.SubexpIndex("reason")]}, lines[first+1:]...)
	return pauseWordPause, strings.TrimSpace(strings.Join(why, "\n"))
}

// ownerPauseWord is wuiAfterStore's step: a directive post by a poster who
// may pause the topic pauses or resumes it, as the PUT / DELETE does.
func (s *Server) ownerPauseWord(ctx context.Context, c *wuiConn, rt wuiRouted, m *msg.Message) {
	task := strings.ToLower(m.TaskID)
	if rt.noteToSelf || c.member == "" || !uuidRe.MatchString(task) || strings.EqualFold(task, s.o.LobbyTaskID) {
		return
	}
	op, reason := pauseDirective(m.Body)
	if op == pauseWordNone || s.isDemoVisitor(ctx, c.tenant, c.member) {
		return
	}
	t, err := s.o.Store.GetTenant(ctx, c.tenant)
	if err != nil {
		return
	}
	card, found, err := s.openingCard(ctx, c.tenant, task)
	if err != nil || !found || !s.mayPauseTopic(ctx, t, c.member, c.from, card) {
		s.o.Log.Info().Str("tenant", c.tenant).Str("task", task).Str("by", c.from).Msg("pause word: not allowed, nothing paused")
		return
	}
	d := topicPauseDo{tenant: c.tenant, task: task, card: card, by: c.from, reason: reason, paused: op == pauseWordPause}
	if _, err := s.pauseTopic(ctx, d); err != nil {
		s.o.Log.Error().Err(err).Str("tenant", c.tenant).Str("task", task).Msg("pause word: not stored")
	}
}
