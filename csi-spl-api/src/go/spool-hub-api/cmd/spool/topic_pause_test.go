package main

import (
	"encoding/json"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Spec 179 row B2 (SPL-6770): `spool topic-pause` sends one topic_pause frame
// naming the topic, the acting agent and the person's post that asked for
// it; --resume sends resume. `spool lane --paused` sends lane_op paused with
// --box and --topic in its lane object. Bad input reaches no hub.
func TestCLITopicPause(t *testing.T) {
	h := newOpsCLIHub(t)

	t.Run("pause and resume", func(t *testing.T) {
		h.reset(false)
		rc, got, errOut := fsRun(t, "topic-pause", "--task", strings.ToUpper(fsTask), "--as", "c-007", "--cause", fsMsg)
		if rc != 0 || got["paused"] != true || got["task_id"] != fsTask || got["cause"] != fsMsg {
			t.Fatalf("pause: rc %d got %v err %q", rc, got, errOut)
		}
		if rc, got, errOut = fsRun(t, "topic-pause", "--task", fsTask, "--as", "c-007", "--cause", fsMsg, "--resume"); rc != 0 || got["paused"] != false {
			t.Fatalf("resume: rc %d got %v err %q", rc, got, errOut)
		}
		fr := h.seen(wire.TTopicPause)
		if len(fr) != 2 || fr[0].PauseOp != "pause" || fr[1].PauseOp != "resume" || fr[0].As != "c-007" || fr[0].CauseMsgID != fsMsg {
			t.Fatalf("topic_pause frames %+v", fr)
		}
	})

	t.Run("lane --paused", func(t *testing.T) {
		h.reset(false)
		if rc, _, errOut := fsRun(t, "lane", "--fleet", "main", "--paused", "--box", "box-a", "--topic", fsTask[:8]); rc != 0 {
			t.Fatalf("lane --paused: rc %d err %q", rc, errOut)
		}
		fr := h.seen(wire.TLane)
		var want map[string]string
		if len(fr) != 1 || fr[0].LaneOp != "paused" || json.Unmarshal(fr[0].Lane, &want) != nil || want["agent_box"] != "box-a" || want["topic"] != fsTask[:8] {
			t.Fatalf("lane frames %+v", fr)
		}
	})

	t.Run("lane --archived-issues", func(t *testing.T) { // SPL-9613
		h.reset(false)
		rc, _, _ := fsRun(t, "lane", "--fleet", "main", "--archived-issues", "--box", "box-a")
		if fr := h.seen(wire.TLane); rc != 0 || len(fr) != 1 || fr[0].LaneOp != "archived_issues" || !strings.Contains(string(fr[0].Lane), `"agent_box":"box-a"`) {
			t.Fatalf("rc %d, frames %+v", rc, fr)
		}
	})

	t.Run("the hub refuses", func(t *testing.T) {
		fsRefused(t, h, [][]string{{"topic-pause", "--task", fsTask, "--as", "c-007", "--cause", fsMsg}})
	})

	t.Run("bad input sends nothing", func(t *testing.T) {
		fsBad(t, h, [][]string{
			{"topic-pause", "--task", "not-a-uuid", "--as", "c-007", "--cause", fsMsg},
			{"topic-pause", "--task", fsTask, "--as", "c-007"},
			{"topic-pause", "--task", fsTask, "--cause", fsMsg},
			{"topic-pause", "--no-such-flag"},
			{"lane", "--fleet", "main", "--paused", "--archived"},
			{"lane", "--fleet", "main", "--archived-issues"},
		})
	})
}

// SPL-9613: --archived-issues goes with --fleet and --box only. Any other lane
// flag that was given, an empty or default value included, is refused before
// the hub is dialled; a read the hub refuses prints nothing on stdout.
// RED CONTROL (529bea741c): --state, --files "" and the put flags answer rc 0.
func TestCLILaneArchivedIssuesRefusals(t *testing.T) {
	h := newOpsCLIHub(t)
	read := []string{"lane", "--fleet", "main", "--archived-issues", "--box", "box-a"}
	for _, extra := range [][]string{
		{"--agent", "c-007"}, {"--agent", ""}, {"--topic", fsTask}, {"--topics", fsTask}, {"--archived"}, {"--paused"},
		{"--state", "live"}, {"--state", "done"}, {"--repo", "csi-spl"}, {"--branch", "b"}, {"--scope", "s"},
		{"--files", "a,b"}, {"--files", ""}, {"--issue", "SPL-1"}, {"--origin-issue", "SPL-1"}, {"--phase", "build"},
	} {
		t.Run(strings.Join(extra, "="), func(t *testing.T) {
			h.reset(false)
			rc, out, errOut := captureRun(t, append(read[:len(read):len(read)], extra...))
			if fr := h.seen(""); rc == 0 || out != "" || len(fr) != 0 || !strings.Contains(errOut, "with --fleet and --box only") {
				t.Errorf("rc %d stdout %q stderr %q frames %+v", rc, out, errOut, fr)
			}
		})
	}
	t.Run("the hub refuses", func(t *testing.T) {
		h.reset(true)
		if rc, out, errOut := captureRun(t, read); rc == 0 || out != "" || !strings.Contains(errOut, "forbidden") {
			t.Errorf("rc %d stdout %q stderr %q", rc, out, errOut)
		}
	})
}
