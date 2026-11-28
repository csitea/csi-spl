package main

import (
	"flag"
	"fmt"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
)

// cmdTopicState is a topic's archive or pause verb by its name.
func cmdTopicState(cfg *config.Config, cmd string, args []string) int {
	if cmd == "topic-pause" {
		return cmdTopicPause(cfg, args)
	}
	return cmdArchive(cfg, args)
}

// cmdTopicPause relays a person's pause of the agents of a discussion as an
// agent of this box (spec 179 3.2 layer B2, do_spl_topic_pause): --cause is
// the person's message in the topic that asked for it. --resume resumes.
// Prints the hub's answer {task_id, paused, paused_at, paused_by,
// pause_reason}.
func cmdTopicPause(cfg *config.Config, args []string) int {
	fs := flag.NewFlagSet("topic-pause", flag.ContinueOnError)
	task := fs.String("task", "", "the topic's task id (the ?topic= of the WUI URL)")
	as := fs.String("as", "", "the acting agent (one this box announced)")
	cause := fs.String("cause", "", "the msg id of the person's post in the topic that asked for it")
	resume := fs.Bool("resume", false, "resume the topic's agents")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	ctx, stop := interruptible()
	defer stop()
	out, err := action.TopicPause(ctx, cfg, action.TopicPauseArgs{TaskID: *task, As: *as, Cause: *cause, Resume: *resume})
	if err != nil {
		return fail(err)
	}
	fmt.Println(string(out))
	return 0
}
