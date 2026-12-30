// Package action is the one verb layer behind both spool front ends: the CLI
// (cmd/spool) and the stdio MCP server (internal/mcp). Each function runs a verb
// and returns the value the CLI prints, so a tool and its verb cannot drift
// (Constitution VIII: one uniform API).
package action

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/files"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/spool"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// typedByRe is rdb 0006 humans.human_id: a typed_by claim names a human.
var typedByRe = regexp.MustCompile(`^HUM-[0-9]+$`)

// refRe is a ref_task_id claim: a topic uuid (the hub lower-cases it).
var refRe = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)

// channelRe is the hub's channel id (store.ValidChannelID, channels-v1 §1).
var channelRe = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{0,63}$`)

// Broadcast is the v:1 `to` of a channel post: no single recipient, every
// member of the channel reads it - the same `to` a human's post carries.
const Broadcast = "ALL-0"

// ChannelID normalizes a --channel value: trimmed, lower case, an optional
// leading '#' dropped (agents write "#spool-hub-devel" the way the WUI shows it).
func ChannelID(c string) string {
	return strings.TrimPrefix(strings.ToLower(strings.TrimSpace(c)), "#")
}

// PutResult is what put-file / put-dir return. Fields are in key order so the
// JSON matches the map the CLI printed before this layer existed.
type PutResult struct {
	Bytes  int64  `json:"bytes"`
	FileID string `json:"file_id"`
	Kind   string `json:"kind"`
	Name   string `json:"name"`
	SHA256 string `json:"sha256"`
}

// SendArgs are the inputs of send. Attachments are added in the CLI's order:
// file ids, put-file, dir blobs, file refs, dir refs. ToBox is hub-only
// (spec 003, OQ-01: an additive change to the box API).
type SendArgs struct {
	From, To, TaskID, Kind, Body string
	ToBox                        string
	FileIDs, FileRefs            []string
	DirBlobs, DirRefs            []string
	// PutFiles are blobbed and attached under their own base name (.png
	// stays .png), unlike FileIDs, which carry only the hash (SPL-1776).
	PutFiles []string
	// TypedBy is the HUM-* who typed this line at the agent's terminal
	// (specs/036 FR-009, `spool send --typed-by`). Hub mode only: it rides on
	// the send frame and the hub accepts it only for a bound box operator.
	TypedBy string
	// Ref is the channel topic (task_id) this DM is about (spec 067 3.3,
	// `spool send --ref`). Hub mode only: it rides on the send frame as
	// ref_task_id, never in the envelope, and the hub keeps it only when the
	// sender may read the topic.
	Ref string
	// ReplyTo is the msg_id this post replies to (spec 182 v0.19 section 11,
	// `spool send --reply-to`). Hub mode only: rides on the send frame as reply_to.
	ReplyTo string
	// Origin is the discussion (topic uuid) or issue (key) a --channel post
	// starts its new topic from (spec 150 3.3.3, `spool send --origin`): the
	// topic takes its priority; prio:N names the priority itself. Hub mode
	// only: rides on the send frame.
	Origin string
	// Answers makes the send the answer to that message (spec 068 4.2,
	// `spool send --answers <msg_id> [--if-gen <n>]`), from the seat that
	// holds it on responsible_gen IfGen. Hub mode only, never queued: the hub
	// stores it only from that seat and only once (exit ExitAnswered /
	// ExitNotResponsible otherwise).
	Answers string
	IfGen   int64
	// Accepts is the msg_id of the result this line accepts (spec 130
	// section 4, `spool send --kind result --accept <msg_id>`): the v:1 key
	// `accepts`, from which the hub labels the line's Flow events `ready`.
	// Local and hub mode; only on a result.
	Accepts string
	// RecordOf makes the send a record-only copy of the message with that
	// msg_id, already delivered on this box (spec 058 section 7, `spool
	// send --record-of <msg_id>`). Hub mode only: the copy keeps the msg_id,
	// names this box as to_box and is stored by the hub, never delivered.
	RecordOf string
	// Channel makes the send a POST INTO that channel (specs/038): a new
	// topic every member of the channel reads, exactly like a human's post -
	// to ALL-0, to_box box-wui, the channel signed into the envelope. Hub mode
	// only; the hub refuses it (unknown_channel, 404) unless From is a member.
	Channel string
	// Hub overrides the hub client (tests inject one with their transport).
	Hub *hubclient.Client
}

// SendResult is what send returns. Delivery is always "local" in 002; hub
// mode adds "sent", "queued" and "pending" (trust-modes §8 + 003 OQ-09).
type SendResult struct {
	Delivery string `json:"delivery"`
	MsgID    string `json:"msg_id"`
	TaskID   string `json:"task_id"`
	TS       string `json:"ts"`
}

// GetResult is what get-file / get-dir return.
type GetResult struct {
	FileID string `json:"file_id"`
	Path   string `json:"path"`
}

// Put blobs a file (or, with dir, a directory) into the content-addressed store.
func Put(cfg *config.Config, path string, dir bool) (PutResult, error) {
	var a msg.Attachment
	var err error
	if dir {
		a, err = files.PutDir(cfg.FilesDir(), path)
	} else {
		a, err = files.PutFile(cfg.FilesDir(), path)
	}
	if err != nil {
		return PutResult{}, err
	}
	return PutResult{Bytes: a.Bytes, FileID: a.FileID, Kind: a.Kind, Name: a.Name, SHA256: a.SHA256}, nil
}

// SendCtx is Send with a context for the hub round trip.
func SendCtx(ctx context.Context, cfg *config.Config, in SendArgs) (SendResult, error) {
	if err := checkSend(cfg, &in); err != nil {
		return SendResult{}, err
	}
	atts, err := attachments(cfg, in)
	if err != nil {
		return SendResult{}, err
	}
	if cfg.HubURL == "" {
		m, err := spool.New(cfg).SendKnownAccepting(in.From, in.To, in.TaskID, in.Kind, in.Body, in.Accepts, atts)
		if err != nil {
			return SendResult{}, err
		}
		return SendResult{Delivery: "local", MsgID: m.MsgID, TaskID: m.TaskID, TS: m.TS}, nil
	}
	return sendHub(ctx, cfg, in, atts)
}

// checkAccepts refuses --accept on anything but a result, and a value that
// is not a msg_id, before anything is written (spec 130 section 4).
func checkAccepts(in SendArgs) error {
	switch {
	case in.Accepts == "":
		return nil
	case in.Kind != "result":
		return fmt.Errorf("--accept accepts a result: it needs --kind result, got %q", in.Kind)
	case !refRe.MatchString(in.Accepts):
		return fmt.Errorf("--accept must be the msg_id (a uuid) of the accepted result, got %q", in.Accepts)
	}
	return nil
}

// checkRecordOf refuses --record-of outside hub mode, with a value that is
// not a msg_id, or with a flag that routes or attaches (spec 058 section 7).
func checkRecordOf(cfg *config.Config, in SendArgs) error {
	switch {
	case in.RecordOf == "":
		return nil
	case cfg.HubURL == "":
		return fmt.Errorf("--record-of needs hub mode ($SPOOL_HUB_URL)")
	case !refRe.MatchString(in.RecordOf):
		return fmt.Errorf("--record-of must be the msg_id (a uuid) of the delivered message, got %q", in.RecordOf)
	case in.ToBox != "" || in.Channel != "" || in.Answers != "" || in.TypedBy != "" || in.Ref != "" || in.ReplyTo != "" || in.Origin != "":
		return fmt.Errorf("--record-of records a message of this box: no --to-box, --channel, --answers, --typed-by, --ref, --reply-to or --origin")
	case len(in.FileIDs)+len(in.FileRefs)+len(in.DirBlobs)+len(in.DirRefs)+len(in.PutFiles) > 0:
		return fmt.Errorf("--record-of carries no attachments")
	}
	return nil
}

// checkSend refuses the hub-only flags in local mode and a malformed channel
// post or typed_by claim. A channel post is normalized in place: the channel
// id, to ALL-0, kind note by default.
func checkSend(cfg *config.Config, in *SendArgs) error {
	if err := splitToBox(cfg, in); err != nil {
		return err
	}
	if err := checkPeers(cfg, in); err != nil {
		return err
	}
	if in.ToBox != "" && cfg.HubURL == "" {
		return fmt.Errorf("--to-box / to_box needs hub mode ($SPOOL_HUB_URL)")
	}
	if err := checkAnswers(cfg, *in); err != nil {
		return err
	}
	if err := checkAccepts(*in); err != nil {
		return err
	}
	if err := checkRecordOf(cfg, *in); err != nil {
		return err
	}
	if in.Channel != "" {
		in.Channel = ChannelID(in.Channel)
		switch {
		case cfg.HubURL == "":
			return fmt.Errorf("--channel needs hub mode ($SPOOL_HUB_URL)")
		case !channelRe.MatchString(in.Channel):
			return fmt.Errorf("--channel must match ^[a-z0-9][a-z0-9-]{0,63}$, got %q", in.Channel)
		case in.ToBox != "":
			return fmt.Errorf("--channel posts to every member of the channel: drop --to-box")
		case in.To != "" && in.To != Broadcast:
			return fmt.Errorf("--channel posts to every member of the channel: --to must be empty or %s, got %q", Broadcast, in.To)
		}
		in.To = Broadcast
		if in.Kind == "" {
			in.Kind = "note"
		}
	}
	if in.TypedBy != "" {
		if cfg.HubURL == "" {
			return fmt.Errorf("--typed-by needs hub mode ($SPOOL_HUB_URL)")
		}
		if !typedByRe.MatchString(in.TypedBy) {
			return fmt.Errorf("--typed-by must be a HUM-<n> id, got %q", in.TypedBy)
		}
	}
	if err := checkRef(cfg, *in); err != nil {
		return err
	}
	if err := checkReplyTo(cfg, *in); err != nil {
		return err
	}
	if err := checkOrigin(cfg, *in); err != nil {
		return err
	}
	return checkFiller(in)
}

// checkRef refuses a --ref the hub could not store: it names the topic a DM
// is about, so it needs hub mode, a uuid, and a DM (not a channel post or an
// answer, which have no ref_task_id).
func checkRef(cfg *config.Config, in SendArgs) error {
	switch {
	case in.Ref == "":
		return nil
	case cfg.HubURL == "":
		return fmt.Errorf("--ref needs hub mode ($SPOOL_HUB_URL)")
	case !refRe.MatchString(in.Ref):
		return fmt.Errorf("--ref must be a topic uuid (task_id), got %q", in.Ref)
	case in.Channel != "":
		return fmt.Errorf("--ref names the topic a DM is about: drop --channel and reply in the topic with --task")
	case in.Answers != "":
		return fmt.Errorf("--ref names the topic a DM is about: drop --answers")
	}
	return nil
}

// originRe is a --origin: a topic uuid, an issue key <PREFIX>-<n>, or the
// priority itself, prio:1..prio:5 (SPL-10195).
var originRe = regexp.MustCompile(`^([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}|[A-Za-z][A-Za-z0-9]{0,9}-[1-9][0-9]{0,8}|prio:[1-5])$`)

// checkOrigin refuses a --origin the hub could not use: it names where a new
// channel topic starts from (spec 150 3.3.3), so it needs hub mode and --channel.
func checkOrigin(cfg *config.Config, in SendArgs) error {
	switch {
	case in.Origin == "":
		return nil
	case cfg.HubURL == "":
		return fmt.Errorf("--origin needs hub mode ($SPOOL_HUB_URL)")
	case !originRe.MatchString(in.Origin):
		return fmt.Errorf("--origin must be a topic uuid (task_id), an issue key (SPL-123) or prio:1..prio:5, got %q", in.Origin)
	case in.Channel == "":
		return fmt.Errorf("--origin names where a new channel topic starts from: it needs --channel")
	}
	return nil
}

// checkReplyTo refuses a malformed --reply-to (spec 182 v0.19 section 11).
func checkReplyTo(cfg *config.Config, in SendArgs) error {
	switch {
	case in.ReplyTo == "":
		return nil
	case cfg.HubURL == "":
		return fmt.Errorf("--reply-to needs hub mode ($SPOOL_HUB_URL)")
	case !refRe.MatchString(in.ReplyTo):
		return fmt.Errorf("--reply-to must be a message uuid (msg_id), got %q", in.ReplyTo)
	case in.Channel != "":
		return fmt.Errorf("--reply-to replies to a message in a topic: drop --channel and use --task")
	case in.Answers != "":
		return fmt.Errorf("--reply-to cannot be combined with --answers")
	}
	return nil
}

// checkPeers routes a send to the peer seats (spec 068 4.1, --to peers): hub
// mode only, since a seat claims it on the hub, and signed to the hub's box,
// msg.PeersToBox, so no box inbox receives it.
func checkPeers(cfg *config.Config, in *SendArgs) error {
	if in.To != msg.PeersID {
		return nil
	}
	switch {
	case cfg.HubURL == "":
		return fmt.Errorf("--to %s needs hub mode ($SPOOL_HUB_URL): a peer seat claims it on the hub", msg.PeersID)
	case in.ToBox != "" && in.ToBox != msg.PeersToBox:
		return fmt.Errorf("--to %s reaches no box (a seat claims it): drop --to-box %s", msg.PeersID, in.ToBox)
	}
	in.ToBox = msg.PeersToBox
	return nil
}

// checkAnswers refuses an --answers / --if-gen the hub could not guard.
func checkAnswers(cfg *config.Config, in SendArgs) error {
	switch {
	case in.Answers == "" && in.IfGen == 0:
		return nil
	case in.Answers == "":
		return fmt.Errorf("--if-gen needs --answers <msg_id>")
	case cfg.HubURL == "":
		return fmt.Errorf("--answers needs hub mode ($SPOOL_HUB_URL): the hub guards the answer")
	case in.IfGen < 0:
		return fmt.Errorf("--if-gen must be >= 0 (the responsible_gen the seat claimed)")
	case in.Channel != "":
		return fmt.Errorf("--answers replies to one message: drop --channel")
	}
	return nil
}

// splitToBox takes the box out of a qualified recipient (spec 061 3.3.1:
// agents are unique as <ID>@<box>, so --to c-004@box-desk names one agent).
// Hub mode: the box becomes to_box, and a different --to-box is refused. Local
// mode reaches only this machine, so the box must be its own.
func splitToBox(cfg *config.Config, in *SendArgs) error {
	id, box, qualified := strings.Cut(in.To, "@")
	if !qualified {
		return nil
	}
	switch {
	case !msg.ValidID(id) || !msg.ValidBoxID(box):
		return fmt.Errorf("--to %q is not <agent id>@<box id>", in.To)
	case cfg.HubURL == "" && box != cfg.DeskBox && box != cfg.BoxID:
		return fmt.Errorf("--to %q names box %s; local mode reaches only this machine (no $SPOOL_HUB_URL)", in.To, box)
	case cfg.HubURL != "" && in.ToBox != "" && in.ToBox != box:
		return fmt.Errorf("--to %q and --to-box %q name different boxes", in.To, in.ToBox)
	}
	in.To = id
	if cfg.HubURL != "" {
		in.ToBox = box
	}
	return nil
}

// attachments builds the message's files in a fixed order: blob ids, the
// put files, dir blobs, file refs, dir refs.
func attachments(cfg *config.Config, in SendArgs) ([]msg.Attachment, error) {
	var atts []msg.Attachment
	for _, id := range in.FileIDs {
		atts = append(atts, files.RefBlob(cfg.FilesDir(), id))
	}
	for _, src := range []struct {
		paths []string
		make  func(string) (msg.Attachment, error)
	}{
		{in.PutFiles, func(p string) (msg.Attachment, error) { return files.PutFile(cfg.FilesDir(), p) }},
		{in.DirBlobs, func(p string) (msg.Attachment, error) { return files.PutDir(cfg.FilesDir(), p) }},
		{in.FileRefs, files.RefFile},
		{in.DirRefs, files.RefDir},
	} {
		for _, p := range src.paths {
			a, err := src.make(p)
			if err != nil {
				return nil, err
			}
			atts = append(atts, a)
		}
	}
	return atts, nil
}

// sendHub signs the composed message into the box envelope and sends it:
// into a channel, or to one recipient.
func sendHub(ctx context.Context, cfg *config.Config, in SendArgs, atts []msg.Attachment) (SendResult, error) {
	m, err := spool.New(cfg).Compose(in.From, in.To, in.TaskID, in.Kind, in.Body, atts)
	if err != nil {
		return SendResult{}, err
	}
	if in.Accepts != "" {
		m.Accepts = in.Accepts
		if err := m.Validate(); err != nil {
			return SendResult{}, err
		}
	}
	hc := in.Hub
	if hc == nil {
		hc = hubclient.New(cfg)
		hc.MovedDesk = MovedDesk(cfg)
	}
	var d string
	switch {
	case in.RecordOf != "":
		m.MsgID = in.RecordOf
		if err = m.Validate(); err == nil {
			d, err = hc.SendRecord(ctx, m)
		}
	case in.Answers != "":
		d, err = hc.SendAnswerMessage(ctx, m, in.ToBox, in.Answers, in.IfGen)
	case in.Channel != "":
		d, err = hc.SendChannelClaims(ctx, m, in.Channel, hubclient.Claims{TypedBy: in.TypedBy, Origin: in.Origin})
	default:
		d, err = hc.SendMessageClaims(ctx, m, in.ToBox, hubclient.Claims{TypedBy: in.TypedBy, RefTaskID: in.Ref, ReplyTo: in.ReplyTo})
	}
	if err != nil {
		return SendResult{}, err
	}
	return SendResult{Delivery: d, MsgID: m.MsgID, TaskID: m.TaskID, TS: m.TS}, nil
}

// Recv returns the well-formed messages of as's inbox. The slice is non-nil
// whenever the inbox was read, even alongside an error for malformed files (the
// good messages are still returned, and acked when ack is set); it is nil when
// nothing was read.
func Recv(cfg *config.Config, as string, ack bool) ([]*msg.Message, error) {
	res, err := spool.New(cfg).Recv(as, ack)
	if res == nil {
		return nil, err
	}
	if res.Messages == nil {
		return []*msg.Message{}, err
	}
	return res.Messages, err
}

// Get copies a blob (or, with dir, unpacks a dir blob) to dest, verifying its hash.
func Get(cfg *config.Config, fileID, dest string, dir bool) (GetResult, error) {
	var err error
	if dir {
		err = files.GetDir(cfg.FilesDir(), fileID, dest)
	} else {
		err = files.GetFile(cfg.FilesDir(), fileID, dest)
	}
	if err != nil {
		return GetResult{}, err
	}
	return GetResult{FileID: fileID, Path: dest}, nil
}

// Tail renders a topic oldest-first: one human line per message, or with
// asJSON one raw v:1 object per line (NDJSON). Every line ends in a newline.
// A topic with no message this spool can see is an error naming who asked
// (as, "" = this box) and where (SPL-2105): an empty list read as "the topic
// is empty" when the topic lived in a workspace this seat has no seat in.
//
// A message this box gave up on (its envelope is in .hub/rejected/) was not
// stored by the hub, though its outbox copy may remain (SPL-7230). Its human
// line reads "REFUSED <token>:" before the body, so the sender sees it and
// why; --json leaves it out, as a v:1 line has no field for the mark and its
// readers take every line as stored.
func Tail(cfg *config.Config, as, taskID string, asJSON bool) (string, error) {
	if taskID == "" {
		return "", fmt.Errorf("--task is required")
	}
	st := spool.New(cfg)
	msgs, err := st.Tail(taskID)
	if err != nil {
		return "", err
	}
	if len(msgs) == 0 {
		return "", errTailUnseen(cfg, as, taskID)
	}
	refused := st.Refused()
	var b strings.Builder
	for _, m := range msgs {
		why, isRefused := refused[m.MsgID]
		switch {
		case isRefused && asJSON:
			continue
		case isRefused:
			fmt.Fprintf(&b, "%s  %s -> %s  [%s]  REFUSED %s: %s\n", m.TS, m.From, m.To, m.Kind, why, m.Body)
		case asJSON:
			raw, err := msg.Marshal(m)
			if err != nil {
				return "", fmt.Errorf("tail %s: encode %s: %w", taskID, m.MsgID, err)
			}
			b.Write(raw)
			b.WriteByte('\n')
		default:
			fmt.Fprintf(&b, "%s  %s -> %s  [%s]  %s\n", m.TS, m.From, m.To, m.Kind, m.Body)
		}
	}
	return b.String(), nil
}

// errTailUnseen says why a tail is empty. The spool holds only what this
// seat sent or was sent, so it cannot tell a topic of another workspace from
// one it was never part of; it names both instead of guessing.
func errTailUnseen(cfg *config.Config, as, taskID string) error {
	who := as
	if who == "" {
		who = "this box"
		if cfg.BoxID != "" {
			who = "box " + cfg.BoxID
		}
	}
	where := "the local spool " + cfg.SpoolRoot
	if t := cfg.TenantID(); t != "" {
		where = "workspace " + t
	}
	return fmt.Errorf("topic %s: no messages visible to %s in %s; if the link is from another workspace, this seat cannot read it: open it with a seat there", taskID, who, where)
}

// JSON renders a verb result exactly as the CLI prints it (without the newline).
func JSON(v any) string {
	out, _ := json.Marshal(v)
	return string(out)
}

// Exit codes of `spool send --answers` (spec 068 4.2): the hub refused the
// answer because the message is already answered, or because this seat is
// not its responsible on --if-gen. A shell caller branches on them.
const (
	ExitAnswered       = 5
	ExitNotResponsible = 6
)

// ExitCode maps an error to the CLI convention: 0 ok, 78 verify/refuse
// (unpinned author, bad signature, hash mismatch), 5 answered, 6
// not_responsible, 1 other.
func ExitCode(err error) int {
	if errors.Is(err, files.ErrHashMismatch) {
		return 78
	}
	var he *hubclient.HubError
	if errors.As(err, &he) {
		switch he.Token {
		case wire.TokenAnswered:
			return ExitAnswered
		case wire.TokenNotResponsible:
			return ExitNotResponsible
		}
	}
	return spool.ExitCode(err)
}
