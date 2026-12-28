// Package search is the one grammar of GET /v1/view/search (specs/003
// contracts/search-v1.md): a Gmail-style query parsed server-side into an AST
// that the stores compile (Postgres: bind parameters only) or evaluate
// (memory, and the hub for robots / users / channels / boxes). The browser
// never parses a query.
package search

import (
	"fmt"
	"regexp"
	"strings"
	"time"
	"unicode"
	"unicode/utf16"
)

// Version is the grammar version published by the operators endpoint. 1.4
// (SPL-3337): type:doc, the Qto documents. 1.5 (spec 160 3.6, SPL-3888):
// type:file_line and in:file-streams, the box file stream lines. 1.6 (spec
// 154 row B5, SPL-4197): type:contact, the reader's own contacts. 1.7 (spec
// 100 section 15, SPL-6251): type:calendar, the workspace's calendar entries.
// 1.8 (spec 187 row S2, SPL-6568): idle: and changed: on topics and issues;
// key: and epic: on issues (spec 187 D23). 1.9 (spec 187 row S11,
// SPL-7443): label: on topics and messages too, from the one label
// catalogue (spec 187 D19). 1.10 (SPL-7627): is:paused, the paused topics
// and the on-hold issues. 1.11 (spec 196 section 8, SPL-7387): tag:, a
// workspace tag on any object kind (topics, discussions, issues). 1.12
// (spec 196 section 9, SPL-7830): tag: on Qto documents and calendar
// entries too; a tag: query also searches the calendar. 1.13 (spec 212
// 5.1, SPL-9441): tag: on messages too; issue:, the messages and topics that
// carry an issue's key as their tag, and the issue itself. 1.14 (spec 209
// 4.10, SPL-8762): has:poll, the messages with a poll form; is:unanswered,
// the messages to the reader with no later post of theirs in the topic.
const Version = "1.14"

// Limits (search-v1 §1, §2.1).
const (
	MaxQueryUnits = 512 // UTF-16 code units of q
	MaxTerms      = 32
	MaxDepth      = 8
)

// Type is an entity type (search-v1 §0).
type Type string

// The entity types.
const (
	TypeMessage Type = "message"
	TypeTopic   Type = "topic"
	TypeFile    Type = "file"
	TypeRobot   Type = "robot"
	TypeUser    Type = "user"
	TypeChannel Type = "channel"
	TypeBox     Type = "box"
	// TypeTenant: the reader's own memberships (owner, 2026-09-26: search
	// every object of the UI). TypeEvent: the reader's own event log (events-v1).
	TypeTenant Type = "tenant"
	TypeEvent  Type = "event"
	// TypeIssue (1.2, CLE-34992 for spec 039): the tenant's issues, readable
	// by every member (topics.read). Opt-in like tenant and event.
	TypeIssue Type = "issue"
	// TypeDoc (spec 100 section 14, SPL-3337): the workspace's own Qto
	// documents, a hit per section (the root section stands for the document
	// and its title), for a reader whose role grants docs.read. Default, so
	// a plain search finds a document's words (owner HUM-10, t1 4e06a219).
	TypeDoc Type = "doc"
	// TypeFileLine (spec 160 3.6, SPL-3888): the lines of the workspace's box
	// file streams, for its owner or admins only (the hub's gate). Opt-in:
	// in:file-streams or type:file_line; a plain search never reads them.
	TypeFileLine Type = "file_line"
	// TypeContact (spec 154 2.3, row B5): the reader's own contacts, the
	// person's one list (the same in every workspace), never another
	// person's. Default (spec 2.3, seat note N8: a deliberate choice), so a
	// plain search finds a contact with the members; the hub answers no
	// section where the contacts kill switch is off (spec 2.9).
	TypeContact Type = "contact"
	// TypeCalendar (spec 100 section 15, SPL-6251): the workspace's calendar
	// entries a reader may see on the calendar itself (GET
	// /v1/calendar/search's store query: private entries only for their
	// people, deleted never, a demo visitor workspace and public only).
	// Opt-in like event: a default search would pay its round trips. event
	// stays the event log (owner HUM-10, t1 317d37e1, poll answer B).
	TypeCalendar Type = "calendar"
)

// Types is every type in response order (search-v1 §4).
var Types = []Type{TypeMessage, TypeTopic, TypeFile, TypeRobot, TypeUser, TypeChannel, TypeBox, TypeTenant, TypeEvent, TypeIssue, TypeDoc, TypeFileLine, TypeContact, TypeCalendar}

// DefaultTypes are searched when no type: is given: content search (owner,
// 2026-09-26: "the normal search should be by content, but there should be a
// syntax to search by specific names"). tenant and event are opt-in with
// type: - they cost DB reads the default search's round-trip budget (spec
// 027 P2, TestRoundTripsPerRequest) does not carry. doc is default: the
// owner asked for a search that includes the Qto documents (SPL-3337), and
// its section is one batch. contact is default (spec 154 2.3); it reads the
// store only where the contacts kill switch is on (spec 2.9). issue is
// default for a query with a free-text word (SPL-7188, owner HUM-10 t1
// c5f2991a: the pane found nothing for an issue's exact title): one list
// read, matching key and title only; type:issue also reads the description.
var DefaultTypes = []Type{TypeMessage, TypeTopic, TypeFile, TypeRobot, TypeUser, TypeChannel, TypeBox, TypeIssue, TypeDoc, TypeContact}

// Group is the plural response key of t.
func (t Type) Group() string {
	if t == TypeBox {
		return "boxes"
	}
	return string(t) + "s"
}

var typeAliases = map[string]Type{
	"message": TypeMessage, "msg": TypeMessage, "messages": TypeMessage,
	"topic": TypeTopic, "topics": TypeTopic, "thread": TypeTopic, "threads": TypeTopic, // thread = the pre-rename name
	"file": TypeFile, "files": TypeFile, "attachment": TypeFile,
	"robot": TypeRobot, "robots": TypeRobot, "agent": TypeRobot, "bot": TypeRobot,
	"user": TypeUser, "users": TypeUser, "human": TypeUser, "person": TypeUser, "people": TypeUser,
	"channel": TypeChannel, "channels": TypeChannel,
	"box": TypeBox, "boxes": TypeBox,
	"tenant": TypeTenant, "tenants": TypeTenant, "workspace": TypeTenant, "workspaces": TypeTenant,
	"event": TypeEvent, "events": TypeEvent, "log": TypeEvent, "error": TypeEvent, "errors": TypeEvent,
	"issue": TypeIssue, "issues": TypeIssue, "ticket": TypeIssue, "tickets": TypeIssue,
	"doc": TypeDoc, "docs": TypeDoc, "document": TypeDoc, "documents": TypeDoc, "qto": TypeDoc,
	"file_line": TypeFileLine, "file_lines": TypeFileLine,
	"contact": TypeContact, "contacts": TypeContact,
	"calendar": TypeCalendar, "calendars": TypeCalendar, "cal": TypeCalendar,
}

// Aliases are the type: spellings of t other than its own name, sorted.
func Aliases(t Type) []string {
	out := []string{}
	for _, a := range sortedKeys(typeAliases) {
		if typeAliases[a] == t && a != string(t) {
			out = append(out, a)
		}
	}
	return out
}

// Op names (the canonical name of each operator; "" is free text).
const (
	OpText     = ""
	OpType     = "type"
	OpFrom     = "from"
	OpTo       = "to"
	OpBox      = "box"
	OpIn       = "in"
	OpIs       = "is"
	OpHas      = "has"
	OpTopic    = "topic"
	OpBefore   = "before"
	OpAfter    = "after"
	OpOn       = "on"
	OpTitle    = "title"
	OpName     = "name"
	OpFilename = "filename"
	OpExt      = "ext"
	OpLarger   = "larger"
	OpSmaller  = "smaller"
	// 1.2: issue fields (spec 039), the semantics of GET /v1/issues' filter.
	OpStatus   = "status"
	OpPriority = "priority"
	OpAssignee = "assignee"
	OpLabel    = "label"
	// 1.8 (spec 187 7, row S2): idle: / changed: (a topic's last message, an
	// issue's last change); key: / epic: bind one issue or an epic's issues.
	OpIdle    = "idle"
	OpChanged = "changed"
	OpKey     = "key"
	OpEpic    = "epic"
	// 1.9 (spec 196 section 8): tag: is global, one tag list for every kind.
	OpTag = "tag"
	// 1.13 (spec 212 5.1): issue: one issue's key, as a tag or as the issue.
	OpIssue = "issue"
)

// IssueStatuses and IssuePriorityMax are the issue workflow's closed sets.
// store fills them from store.IssueStatuses / store.IssuePriorityMax in its
// init (store imports search, so search cannot import store): one source,
// no copy. Unset, status: and priority: refuse every value.
var (
	IssueStatuses    []string
	IssuePriorityMin = 0
	IssuePriorityMax = -1
	// IssueStatusNormalize maps an older status name to its successor
	// (store.NormalizeIssueStatus: in_progress -> wip ...), so a query typed
	// with the old names keeps working. nil = as typed.
	IssueStatusNormalize func(string) string
	// TopicTagNormalize is store.NormalizeTopicTag (spec 196 2.3): tag:#Q4
	// is the tag q4. nil: tag: refuses every value.
	TopicTagNormalize func(string) (string, error)
)

// Operator is one row of the operator table (search-v1 §3.2, §6).
type Operator struct {
	Name    string            `json:"name"`
	Aliases []string          `json:"aliases"`
	Values  string            `json:"values"`
	Enum    map[string][]Type `json:"enum,omitempty"`
	Applies []Type            `json:"applies_to"`
	Example string            `json:"example"`
	Doc     string            `json:"doc"`
}

var (
	msgTopicFile = []Type{TypeMessage, TypeTopic, TypeFile}
	presence     = []Type{TypeRobot, TypeUser, TypeBox}
	dated        = []Type{TypeMessage, TypeTopic, TypeFile, TypeEvent, TypeDoc, TypeFileLine}
)

// Operators is the table; the parser, the applicability check and the
// operators endpoint all read it.
var Operators = []Operator{
	{Name: OpType, Aliases: []string{"kind"}, Values: "type", Applies: Types, Example: "type:robot", Doc: "the sections to search: message, topic, file, robot, user, channel, box, tenant, event, issue, doc, file_line, contact, calendar (comma list)"},
	{Name: OpFrom, Values: "id", Applies: msgTopicFile, Example: "from:CLE-07", Doc: "sender: agent, agent@box, HUM-n or box"},
	{Name: OpTo, Values: "id", Applies: msgTopicFile, Example: "to:HUM-3", Doc: "recipient: agent, agent@box, HUM-n or box"},
	{Name: OpBox, Values: "box", Applies: []Type{TypeMessage, TypeTopic, TypeFile, TypeRobot, TypeBox, TypeFileLine}, Example: "box:box-a", Doc: "sent from or to this box; a robot on it; the box itself; a file stream line of this box"},
	{Name: OpIn, Aliases: []string{"channel"}, Values: "channel", Applies: []Type{TypeMessage, TypeTopic, TypeFile, TypeFileLine, TypeContact}, Example: "in:#lobby", Doc: "a channel (#name or name), dm for direct messages, archive for archived topics only (#archive is the channel of that name), file-streams for the box file stream lines (owner or admin; #file-streams is the channel of that name), or contacts for your own contacts (#contacts is the channel of that name)"},
	{Name: OpIs, Values: "enum", Enum: map[string][]Type{
		"task": {TypeMessage}, "note": {TypeMessage}, "result": {TypeMessage}, "reject": {TypeMessage},
		"blocker": {TypeMessage}, "msg": {TypeMessage}, "relay": {TypeMessage},
		// spec 033 K.2 (T022): the seven kinds of rdb 0300 / msg.KindList
		"feature": {TypeMessage}, "bug": {TypeMessage}, "alert": {TypeMessage}, "question": {TypeMessage},
		"idea": {TypeMessage}, "decision": {TypeMessage}, "docs": {TypeMessage},
		"root": {TypeTopic}, "online": presence, "offline": presence, "revoked": {TypeRobot, TypeBox},
		"paused":     {TypeTopic, TypeIssue}, // SPL-7627: a paused topic, an on-hold issue
		"unanswered": {TypeMessage},          // SPL-8762: to the reader, who has not posted in the topic since
	}, Applies: []Type{TypeMessage, TypeTopic, TypeRobot, TypeUser, TypeBox, TypeIssue}, Example: "is:task", Doc: "message kind, root topic, presence or revoked pin; is:paused: paused topics and on-hold issues; is:unanswered: messages to you (a DM, an @mention or a channel post to everyone) with no later post of yours in the topic, a poll form past its end time left out; is:relay: agent-to-agent mail, which a search leaves out unless it asks (is:relay, from:, to: or topic:)"},
	{Name: OpHas, Values: "enum", Enum: map[string][]Type{
		"file": {TypeMessage}, "attachment": {TypeMessage}, "code": {TypeMessage}, "poll": {TypeMessage},
	}, Applies: []Type{TypeMessage}, Example: "has:file", Doc: "messages with attachments, a fenced code block or a poll form"},
	{Name: OpTopic, Values: "uuid", Applies: msgTopicFile, Example: "topic:<task_id>", Doc: "one topic (task id)"},
	{Name: OpBefore, Values: "date", Applies: dated, Example: "before:2026-09-01", Doc: "received (a doc section: last edited) before a UTC day, or before an age (24h, 7d, 2w)"},
	{Name: OpAfter, Values: "date", Applies: dated, Example: "after:7d", Doc: "received (a doc section: last edited) on or after a UTC day, or within an age"},
	{Name: OpOn, Values: "date", Applies: dated, Example: "on:2026-09-19", Doc: "received (a doc section: last edited) on a UTC day"},
	{Name: OpTitle, Aliases: []string{"subject"}, Values: "text", Applies: []Type{TypeTopic, TypeDoc}, Example: "title:migration", Doc: "topic title words; a doc section's heading (the document's title for its top)"},
	{Name: OpName, Values: "text", Applies: []Type{TypeTopic, TypeFile, TypeRobot, TypeUser, TypeChannel, TypeBox, TypeTenant, TypeEvent, TypeIssue, TypeDoc, TypeFileLine, TypeCalendar}, Example: "name:ops", Doc: "the object's NAME contains this (a topic's title, an event's code, an issue's key and title, a document's title, a file stream's key, a calendar entry's title), never its content"},
	{Name: OpFilename, Values: "text", Applies: []Type{TypeFile}, Example: `filename:"q3 report"`, Doc: "attachment name contains this"},
	{Name: OpExt, Values: "ext", Applies: []Type{TypeFile}, Example: "ext:pdf", Doc: "attachment extension"},
	{Name: OpLarger, Values: "size", Applies: []Type{TypeFile}, Example: "larger:1M", Doc: "attachment larger than (bytes, K, M, G)"},
	{Name: OpSmaller, Values: "size", Applies: []Type{TypeFile}, Example: "smaller:10K", Doc: "attachment smaller than (bytes, K, M, G)"},
	{Name: OpStatus, Values: "status", Applies: []Type{TypeIssue}, Example: "status:wip", Doc: "issue status: one of the workflow's names (older names such as in_progress still work; paused = onhold)"},
	{Name: OpPriority, Aliases: []string{"prio"}, Values: "priority", Applies: []Type{TypeIssue}, Example: "prio:1", Doc: "issue priority, a number (prio=1 works too)"},
	{Name: OpAssignee, Values: "id", Applies: []Type{TypeIssue}, Example: "assignee:me", Doc: "issue assignee: a member or agent id, me, or none"},
	{Name: OpLabel, Values: "text", Applies: []Type{TypeMessage, TypeTopic, TypeIssue}, Example: "label:bug", Doc: "a label of the workspace's one label catalogue, on an issue, a topic or a message"},
	{Name: OpIdle, Values: "age", Applies: []Type{TypeTopic, TypeIssue}, Example: "idle:30d", Doc: "nothing new for this long (24h, 7d, 2w): a topic with no message since, an issue not changed since"},
	{Name: OpChanged, Values: "age", Applies: []Type{TypeTopic, TypeIssue}, Example: "changed:7d", Doc: "changed within this long (24h, 7d, 2w): a topic with a message since, an issue changed since; the inverse of idle:"},
	{Name: OpKey, Values: "issue", Applies: []Type{TypeIssue}, Example: "key:SPL-7", Doc: "exactly this issue, by its key (key:SPL-7 is not SPL-70)"},
	{Name: OpEpic, Values: "issue", Applies: []Type{TypeIssue}, Example: "epic:SPL-17", Doc: "the issues and subtasks under this level-1 row (an epic or feature), not the row itself (key: finds it)"},
	{Name: OpTag, Values: "tag", Applies: []Type{TypeMessage, TypeTopic, TypeIssue, TypeDoc, TypeCalendar}, Example: "tag:billing", Doc: "a workspace tag (#billing or billing), on any kind: the messages, the topics and discussions, the issues, the Qto documents and the calendar entries that carry it"},
	{Name: OpIssue, Values: "issue", Applies: []Type{TypeMessage, TypeTopic, TypeIssue}, Example: "issue:SPL-7", Doc: "one issue of this workspace, by its key: the messages that name it, the topics tagged with its key, and the issue itself (issue:SPL-7 is not SPL-70)"},
}

var opByName = func() map[string]*Operator {
	m := map[string]*Operator{}
	for i := range Operators {
		o := &Operators[i]
		m[o.Name] = o
		for _, a := range o.Aliases {
			m[a] = o
		}
	}
	return m
}()

// Term is one leaf: free text or an operator with its parsed value.
type Term struct {
	Op     string // canonical operator name; OpText for free text
	Value  string // the value as typed (phrase quotes removed)
	Phrase bool   // the value was "quoted"
	// Prefix: the last word matches as a prefix ("deplo*" finds deploy,
	// deployment); set by a trailing '*' on an unquoted text / title: value
	// (search-v1 §2.2, owner 2026-09-26 "the omnibox should be really smart").
	Prefix bool
	Pos    int    // UTF-16 offset of the term in q
	Raw    string // the term as typed

	Enum    string // is: / has: canonical value
	ID, Box string // from: / to: (<id>@<box> sets both; a bare value sets ID)
	Channel string // in: normalized slug; "" with DM, FileStreams or Contacts
	DM      bool   // in:dm
	// FileStreams: in:file-streams (no '#'), the file_line section only
	FileStreams bool
	// Contacts: in:contacts (no '#'), the contact section only (spec 154 2.3)
	Contacts bool
	// Archive: in:archive (no '#'), archived topics only (SPL-7280); the
	// term picks the scope and leaves the tree (Query.Archive)
	Archive bool      `json:",omitempty"`
	From    time.Time // before / after / on lower bound (zero = none)
	Until   time.Time // exclusive upper bound (zero = none)
	Size    int64     // larger / smaller; priority: the priority
	Types   []Type    // type:
	Lexemes []string  // text / title: lowercase words (Words of Value)
}

// NodeKind is the AST node kind.
type NodeKind int

// The node kinds: a leaf term and the three operators.
const (
	Leaf NodeKind = iota
	And
	Or
	Not
)

// Node is one AST node.
type Node struct {
	Kind NodeKind
	Kids []*Node
	Term *Term
}

// Warning is a non-fatal note on a term (search-v1 §5.2).
type Warning struct {
	Token  string `json:"token"`
	Pos    int    `json:"pos"`
	Detail string `json:"detail"`
}

// Error is a malformed query: 400 bad_query with a pointer (search-v1 §5.1).
type Error struct {
	Pos    int
	Token  string
	Detail string
}

func (e *Error) Error() string {
	return fmt.Sprintf("bad query at %d (%q): %s", e.Pos, e.Token, e.Detail)
}

// Query is a parsed query.
type Query struct {
	Raw      string
	Root     *Node  // nil = no condition (type: alone): everything of the types
	Types    []Type // the sections to search, response order
	Explicit bool   // type: was given
	Warnings []Warning
	Positive []*Term // text-bearing terms not under a Not (highlights, rank)
	// Relay: the query asks for agent-to-agent mail (search.Relay), which
	// every other search leaves out (owner, t1 c9beaa77: relayed SPAWN
	// REQUESTs filled his search). A positive is:relay, from:, to: or topic:.
	Relay bool
	// Archive: in:archive was a top-level term (SPL-7280). The message,
	// topic and file sections then search ONLY archived topics, which every
	// other search leaves out (specs/041 FR-TA-003); the term is not in Root.
	Archive bool `json:",omitempty"`
}

// IssuesOnly reports a query that searches issues and nothing else:
// type:issue, or an issue-field operator that narrowed the sections to
// issues ("status:wip scans", grammar 1.2). Such a query also matches the
// issue description; a plain query, where issue is one default section of
// many (SPL-7188), matches the key and title only.
func (q *Query) IssuesOnly() bool {
	return len(q.Types) == 1 && q.Types[0] == TypeIssue
}

// ---- tokenizer ------------------------------------------------------------------

type tokKind int

const (
	tWord tokKind = iota
	tPhrase
	tOpPhrase // name:"value"
	tLParen
	tRParen
	tNeg
)

type token struct {
	kind tokKind
	text string // word text; phrase content; op name for tOpPhrase
	val  string // tOpPhrase value
	pos  int    // UTF-16 offset
	raw  string
}

func u16len(s string) int { return len(utf16.Encode([]rune(s))) }

// Units is the length of s in UTF-16 code units (the offset unit of the API).
func Units(s string) int { return u16len(s) }

func tokenize(q string) ([]token, error) {
	rs := []rune(q)
	var out []token
	pos := 0 // UTF-16 offset of rs[i]
	i := 0
	for i < len(rs) {
		r := rs[i]
		var tok token
		var err error
		switch {
		case unicode.IsSpace(r):
			pos += runeUnits(r)
			i++
			continue
		case r == '(':
			tok = token{kind: tLParen, text: "(", pos: pos, raw: "("}
			pos++
			i++
		case r == ')':
			tok = token{kind: tRParen, text: ")", pos: pos, raw: ")"}
			pos++
			i++
		case r == '-' && startOfToken(rs, i) && i+1 < len(rs) && !unicode.IsSpace(rs[i+1]) && rs[i+1] != ')' && rs[i+1] != '-':
			// -word excludes. A '-' with no term stuck to it (alone, at the
			// end, before ')' or another '-') is plain text: the default
			// branch reads it as a word with no letter or digit, which is
			// dropped with a warning (owner 2026-10-16, SPL-2172).
			tok = token{kind: tNeg, text: "-", pos: pos, raw: "-"}
			pos++
			i++
		case r == '"':
			tok, i, pos, err = scanPhrase(rs, i, pos)
		default:
			tok, i, pos, err = scanWord(rs, i, pos)
		}
		if err != nil {
			return nil, err
		}
		out = append(out, tok)
	}
	return out, nil
}

// runeUnits is the length of r in UTF-16 code units (the offset unit).
func runeUnits(r rune) int {
	if r >= 0x10000 {
		return 2
	}
	return 1
}

// scanPhrase reads the "quoted phrase" opening at rs[i] (UTF-16 offset pos)
// and returns its token with the index and offset just past its closing '"'.
func scanPhrase(rs []rune, i, pos int) (tok token, ni, npos int, err error) {
	start, sp := i, pos
	pos++
	i++
	for i < len(rs) && rs[i] != '"' {
		pos += runeUnits(rs[i])
		i++
	}
	if i >= len(rs) {
		return token{}, i, pos, &Error{Pos: sp, Token: string(rs[start:]), Detail: "unterminated \""}
	}
	tok = token{kind: tPhrase, text: string(rs[start+1 : i]), pos: sp, raw: string(rs[start : i+1])}
	return tok, i + 1, pos + 1, nil
}

// scanWord reads the bare word starting at rs[i] (UTF-16 offset pos), with
// its "value" tail when the word opens an operator, and returns its token
// with the index and offset just past it.
func scanWord(rs []rune, i, pos int) (tok token, ni, npos int, err error) {
	start, sp := i, pos
	for i < len(rs) && !unicode.IsSpace(rs[i]) && rs[i] != '(' && rs[i] != ')' && rs[i] != '"' {
		pos += runeUnits(rs[i])
		i++
	}
	w := string(rs[start:i])
	// name:"value" is one operator term; so is name="value" for a
	// known operator (1.3).
	if !opQuoteStart(w) || i >= len(rs) || rs[i] != '"' {
		return token{kind: tWord, text: w, pos: sp, raw: w}, i, pos, nil
	}
	vs := i
	pos++
	i++
	for i < len(rs) && rs[i] != '"' {
		pos += runeUnits(rs[i])
		i++
	}
	if i >= len(rs) {
		return token{}, i, pos, &Error{Pos: sp, Token: string(rs[start:]), Detail: "unterminated \""}
	}
	tok = token{kind: tOpPhrase, text: w[:len(w)-1], val: string(rs[vs+1 : i]), pos: sp, raw: string(rs[start : i+1])}
	return tok, i + 1, pos + 1, nil
}

// startOfToken: '-' negates only at the start of a token (search-v1 §2.1).
func startOfToken(rs []rune, i int) bool {
	return i == 0 || unicode.IsSpace(rs[i-1]) || rs[i-1] == '('
}

var opNameRe = regexp.MustCompile(`^[A-Za-z]+$`)

// opQuoteStart: w is name: (any operator-shaped name, as before) or name=
// (a known operator only) right before an opening quote.
func opQuoteStart(w string) bool {
	if n, ok := strings.CutSuffix(w, ":"); ok {
		return opNameRe.MatchString(n)
	}
	if n, ok := strings.CutSuffix(w, "="); ok && opNameRe.MatchString(n) {
		_, known := opByName[strings.ToLower(n)]
		return known
	}
	return false
}

// ---- parser ---------------------------------------------------------------------

type parser struct {
	toks  []token
	i     int
	q     *Query
	terms int
	now   time.Time
	end   int // UTF-16 length of q
}

// Parse parses q at time now (relative dates). A malformed query is *Error.
func Parse(q string, now time.Time) (*Query, error) {
	if strings.TrimSpace(q) == "" {
		return nil, &Error{Pos: 0, Token: "", Detail: "q is required"}
	}
	if n := u16len(q); n > MaxQueryUnits {
		return nil, &Error{Pos: MaxQueryUnits, Token: "", Detail: fmt.Sprintf("q is %d characters; the limit is %d", n, MaxQueryUnits)}
	}
	toks, err := tokenize(q)
	if err != nil {
		return nil, err
	}
	p := &parser{toks: toks, q: &Query{Raw: q}, now: now.UTC(), end: u16len(q)}
	root, err := p.conj(0)
	if err != nil {
		return nil, err
	}
	if p.i < len(p.toks) { // only a stray ')' stops conj at depth 0
		t := p.toks[p.i]
		return nil, &Error{Pos: t.pos, Token: t.raw, Detail: "unbalanced ')'"}
	}
	if err := p.q.finish(root); err != nil {
		return nil, err
	}
	p.q.asYouType(p.end)
	return p.q, nil
}

func (p *parser) peek() *token {
	if p.i < len(p.toks) {
		return &p.toks[p.i]
	}
	return nil
}

func isWord(t *token, w string) bool { return t != nil && t.kind == tWord && t.text == w }

// conj = disj { [AND] disj }
func (p *parser) conj(depth int) (*Node, error) {
	var kids []*Node
	var lastAnd *token
	for {
		t := p.peek()
		if t == nil || t.kind == tRParen {
			break
		}
		if isWord(t, "AND") {
			if len(kids) == 0 && lastAnd == nil {
				return nil, &Error{Pos: t.pos, Token: "AND", Detail: "AND with nothing on its left"}
			}
			if lastAnd != nil {
				return nil, &Error{Pos: t.pos, Token: "AND", Detail: "AND AND"}
			}
			lastAnd = t
			p.i++
			continue
		}
		if isWord(t, "OR") {
			return nil, &Error{Pos: t.pos, Token: "OR", Detail: "OR with nothing on its left"}
		}
		n, err := p.disj(depth)
		if err != nil {
			return nil, err
		}
		lastAnd = nil
		if n != nil {
			kids = append(kids, n)
		}
	}
	if lastAnd != nil {
		return nil, &Error{Pos: lastAnd.pos, Token: "AND", Detail: "AND with nothing on its right"}
	}
	return mk(And, kids), nil
}

// disj = unary { OR unary }
func (p *parser) disj(depth int) (*Node, error) {
	first, err := p.unary(depth)
	if err != nil {
		return nil, err
	}
	kids := []*Node{first}
	for isWord(p.peek(), "OR") {
		or := p.peek()
		p.i++
		t := p.peek()
		if t == nil || t.kind == tRParen || isWord(t, "OR") || isWord(t, "AND") {
			return nil, &Error{Pos: or.pos, Token: "OR", Detail: "OR with nothing on its right"}
		}
		n, err := p.unary(depth)
		if err != nil {
			return nil, err
		}
		kids = append(kids, n)
	}
	var keep []*Node
	for _, k := range kids {
		if k != nil {
			keep = append(keep, k)
		}
	}
	return mk(Or, keep), nil
}

func (p *parser) unary(depth int) (*Node, error) {
	t := p.peek()
	if t != nil && t.kind == tNeg {
		p.i++
		if nt := p.peek(); nt == nil || nt.kind == tRParen || nt.kind == tNeg || isWord(nt, "OR") || isWord(nt, "AND") {
			return nil, &Error{Pos: t.pos, Token: "-", Detail: "'-' must be followed by a term"}
		}
		n, err := p.atom(depth, true)
		if err != nil || n == nil {
			return n, err
		}
		return &Node{Kind: Not, Kids: []*Node{n}}, nil
	}
	return p.atom(depth, false)
}

func (p *parser) atom(depth int, neg bool) (*Node, error) {
	t := p.peek()
	p.i++
	switch t.kind {
	case tLParen:
		if depth+1 > MaxDepth {
			return nil, &Error{Pos: t.pos, Token: "(", Detail: fmt.Sprintf("parentheses nest deeper than %d", MaxDepth)}
		}
		if nt := p.peek(); nt != nil && nt.kind == tRParen {
			return nil, &Error{Pos: t.pos, Token: "()", Detail: "empty parentheses"}
		}
		n, err := p.conj(depth + 1)
		if err != nil {
			return nil, err
		}
		if c := p.peek(); c == nil || c.kind != tRParen {
			return nil, &Error{Pos: t.pos, Token: "(", Detail: "unbalanced '('"}
		}
		p.i++
		return n, nil
	case tPhrase:
		return p.leaf(&Term{Op: OpText, Value: t.text, Phrase: true, Pos: t.pos, Raw: t.raw}, neg)
	case tOpPhrase:
		return p.operator(t, strings.ToLower(t.text), t.val, true, neg)
	case tWord:
		// 1.3 (owner 2026-09-26: "/search type:issue prio=1"): op=value is
		// op:value, for a KNOWN operator only; any other a=b stays text.
		if name, val, ok := strings.Cut(t.text, "="); ok && opNameRe.MatchString(name) && !strings.Contains(name, ":") {
			if _, known := opByName[strings.ToLower(name)]; known {
				return p.operator(t, strings.ToLower(name), val, false, neg)
			}
		}
		if name, val, ok := strings.Cut(t.text, ":"); ok && opNameRe.MatchString(name) {
			if _, known := opByName[strings.ToLower(name)]; known {
				return p.operator(t, strings.ToLower(name), val, false, neg)
			}
			if !strings.HasPrefix(val, "//") && val != "" {
				p.q.Warnings = append(p.q.Warnings, Warning{Token: t.raw, Pos: t.pos, Detail: "unknown operator " + name + ": searched as text"})
			}
		}
		v, prefix := prefixWord(t.text)
		return p.leaf(&Term{Op: OpText, Value: v, Prefix: prefix, Pos: t.pos, Raw: t.raw}, neg)
	}
	return nil, &Error{Pos: t.pos, Token: t.raw, Detail: "unexpected token"}
}

func (p *parser) leaf(t *Term, neg bool) (*Node, error) {
	p.terms++
	if p.terms > MaxTerms {
		return nil, &Error{Pos: t.Pos, Token: t.Raw, Detail: fmt.Sprintf("more than %d terms", MaxTerms)}
	}
	if t.Op == OpText {
		t.Lexemes = Words(t.Value)
		if len(t.Lexemes) == 0 {
			p.q.Warnings = append(p.q.Warnings, Warning{Token: t.Raw, Pos: t.Pos, Detail: "no letter or digit: ignored"})
			p.terms--
			return nil, nil
		}
	}
	return &Node{Kind: Leaf, Term: t}, nil
}

func mk(k NodeKind, kids []*Node) *Node {
	switch len(kids) {
	case 0:
		return nil
	case 1:
		return kids[0]
	}
	return &Node{Kind: k, Kids: kids}
}

// finish checks type: placement, applies it, and computes the sections.
// finish checks where type: stands, then narrows the sections to the types
// every operator applies to, and collects the positive terms.
func (q *Query) finish(root *Node) error {
	typeTerm, rest, err := splitTypeTerm(root)
	if err != nil {
		return err
	}
	arch, rest, err := splitArchiveTerm(rest)
	if err != nil {
		return err
	}
	q.Root = mk(And, rest)
	scope := q.Root // the root plus in:archive, which narrows the sections
	if arch != nil {
		q.Archive = true
		scope = mk(And, append(append([]*Node{}, rest...), &Node{Kind: Leaf, Term: arch}))
	}
	cand := defaultTypes(scope)
	if typeTerm != nil {
		q.Explicit = true
		cand = typeSet(typeTerm.Types)
	}
	cand, fail := narrowTypes(scope, cand)
	if fail != nil {
		d := fail.Raw + " does not apply to any type the rest of the query searches"
		if typeTerm != nil {
			d = fail.Raw + " does not apply to " + typeTerm.Raw
		}
		return &Error{Pos: fail.Pos, Token: fail.Raw, Detail: d}
	}
	for _, t := range Types {
		if cand[t] {
			q.Types = append(q.Types, t)
		}
	}
	q.Positive = positives(q.Root, false, nil)
	q.Relay = asksRelay(q.Root, false)
	return nil
}

// asksRelay reports a term not under a Not that names agent mail: is:relay,
// or a party or topic the reader picked (from:c-001 finds c-001's relays).
func asksRelay(n *Node, neg bool) bool {
	if n == nil {
		return false
	}
	if n.Kind == Leaf {
		t := n.Term
		return !neg && (t.Op == OpFrom || t.Op == OpTo || t.Op == OpTopic || (t.Op == OpIs && t.Enum == "relay"))
	}
	for _, k := range n.Kids {
		if asksRelay(k, neg != (n.Kind == Not)) {
			return true
		}
	}
	return false
}

// splitTypeTerm takes the one type: term off the top-level conjuncts
// (search-v1 §3.1) and answers the rest; a second type:, or one anywhere
// deeper, is an error.
func splitTypeTerm(root *Node) (*Term, []*Node, error) {
	var typeTerm *Term
	top := []*Node{root}
	if root != nil && root.Kind == And {
		top = root.Kids
	}
	var rest []*Node
	for _, n := range top {
		if n != nil && n.Kind == Leaf && n.Term.Op == OpType {
			if typeTerm != nil {
				return nil, nil, &Error{Pos: n.Term.Pos, Token: n.Term.Raw, Detail: "at most one type:"}
			}
			typeTerm = n.Term
			continue
		}
		if n != nil {
			rest = append(rest, n)
		}
	}
	var bad *Term
	walk(mk(And, rest), func(n *Node) {
		if bad == nil && n.Kind == Leaf && n.Term.Op == OpType {
			bad = n.Term
		}
	})
	if bad != nil {
		return nil, nil, &Error{Pos: bad.Pos, Token: bad.Raw, Detail: "type: must be a top-level term (not negated, not inside OR or parentheses)"}
	}
	return typeTerm, rest, nil
}

// splitArchiveTerm takes the in:archive terms off the top-level conjuncts
// (SPL-7280): it is a scope, as type: is, so one deeper (inside OR or
// parentheses) is an error; channelValue already refuses a negated one.
func splitArchiveTerm(top []*Node) (*Term, []*Node, error) {
	var arch *Term
	var rest []*Node
	for _, n := range top {
		if n != nil && n.Kind == Leaf && n.Term.Op == OpIn && n.Term.Archive {
			arch = n.Term
			continue
		}
		rest = append(rest, n)
	}
	var bad *Term
	walk(mk(And, rest), func(n *Node) {
		if bad == nil && n.Kind == Leaf && n.Term.Op == OpIn && n.Term.Archive {
			bad = n.Term
		}
	})
	if bad != nil {
		return nil, nil, &Error{Pos: bad.Pos, Token: bad.Raw, Detail: "in:archive must be a top-level term (not inside OR or parentheses)"}
	}
	return arch, rest, nil
}

func typeSet(ts []Type) map[Type]bool {
	set := map[Type]bool{}
	for _, t := range ts {
		set[t] = true
	}
	return set
}

// defaultTypes are the sections searched without a type:. 1.2: an operator
// that applies only to opt-in types (status: and the other issue fields)
// names its type, so "status:done" searches issues without a type:issue.
// SPL-7188: issue is a default section only for a query with a free-text
// word, so an operator-only query ("idle:30d") keeps its sections; a tag:
// term searches issues too (spec 196 section 8: tags are global), and the
// calendar entries, an opt-in section otherwise (section 9); issue: names
// one, so it searches issues too (spec 212 5.1).
func defaultTypes(root *Node) map[Type]bool {
	cand := typeSet(DefaultTypes)
	if !hasText(root) && !hasLabelTerm(root) && !hasIsPaused(root) && !hasTag(root) && !hasOp(root, OpIssue) {
		delete(cand, TypeIssue)
	}
	if hasTag(root) {
		cand[TypeCalendar] = true
	}
	implied := map[Type]bool{}
	walk(root, func(n *Node) {
		if n.Kind != Leaf {
			return
		}
		ap := applies(n.Term)
		if ap == nil {
			return
		}
		for _, t := range ap {
			if cand[t] {
				return
			}
		}
		for _, t := range ap {
			implied[t] = true
		}
	})
	if len(implied) > 0 {
		return implied
	}
	return cand
}

// HasTag reports a tag: term in q: a section that matches tag: in the hub
// reads the tags only then (no round trip on any other search).
func (q *Query) HasTag() bool { return hasTag(q.Root) }

// HasIssue reports an issue: term in q, negated too: only then is the
// workspace's own issue prefix read for a match in memory.
func (q *Query) HasIssue() bool { return hasOp(q.Root, OpIssue) }

// hasTag reports a tag: term anywhere (negated too: -tag:wip still asks
// every kind a tag can be on).
func hasTag(root *Node) bool { return hasOp(root, OpTag) }

// hasOp reports a term of the operator op anywhere, negated too.
func hasOp(root *Node, op string) bool {
	found := false
	walk(root, func(n *Node) {
		found = found || (n.Kind == Leaf && n.Term.Op == op)
	})
	return found
}

// hasLabelTerm reports a label: term anywhere (negated too): label: reaches
// issues, topics and messages alike (1.9, spec 187 D19), so a label-only
// query keeps the issue section it searched before 1.9.
func hasLabelTerm(root *Node) bool { return hasOp(root, OpLabel) }

// hasText reports a free-text word not under a Not.
func hasText(root *Node) bool {
	for _, t := range positives(root, false, nil) {
		if t.Op == OpText {
			return true
		}
	}
	return false
}

// narrowTypes keeps the candidate types every operator term applies to; the
// first term that leaves none is answered as fail.
func narrowTypes(root *Node, cand map[Type]bool) (map[Type]bool, *Term) {
	var fail *Term
	walk(root, func(n *Node) {
		if n.Kind != Leaf || fail != nil {
			return
		}
		ap := applies(n.Term)
		if ap == nil { // text: every type
			return
		}
		next := map[Type]bool{}
		for _, t := range ap {
			if cand[t] {
				next[t] = true
			}
		}
		if len(next) == 0 {
			fail = n.Term
			return
		}
		cand = next
	})
	return cand, fail
}

// StatusDoc is the status: operator's doc with the workflow's CURRENT names,
// read from IssueStatuses (which store fills), so the operators endpoint
// never lists a stale set when the workflow grows (SPL-966: blocked, onhold).
// Without a workflow wired it is the static row's doc.
func StatusDoc() string {
	if len(IssueStatuses) == 0 {
		return opByName[OpStatus].Doc
	}
	return "issue status: " + strings.Join(IssueStatuses, ", ") + " (older names such as in_progress still work; paused = onhold)"
}

// asYouType makes the query's last bare word a prefix when nothing follows it
// (1.1): "deplo" finds deploy while it is being typed; "deplo "
// (a space typed after it) does not, and neither does a negated word.
func (q *Query) asYouType(end int) {
	var last *Term
	for _, t := range q.Positive {
		if last == nil || t.Pos > last.Pos {
			last = t
		}
	}
	if last != nil && last.Op == OpText && !last.Phrase && last.Pos+Units(last.Raw) == end {
		last.Prefix = true
	}
}

// applies is the set of types a term applies to; nil = every type (text).
func applies(t *Term) []Type {
	if t.Op == OpText {
		return nil
	}
	if t.Op == OpIn { // a channel or dm is a message's; file-streams a line's; contacts a contact's
		if t.FileStreams {
			return []Type{TypeFileLine}
		}
		if t.Contacts {
			return []Type{TypeContact}
		}
		return msgTopicFile
	}
	o := opByName[t.Op]
	if o.Enum != nil {
		return o.Enum[t.Enum]
	}
	return o.Applies
}

func walk(n *Node, f func(*Node)) {
	if n == nil {
		return
	}
	f(n)
	for _, k := range n.Kids {
		walk(k, f)
	}
}

// positives are the text-bearing terms (text, title:, name:, filename:) not
// under a Not: what highlights mark and relevance ranks.
func positives(n *Node, neg bool, out []*Term) []*Term {
	if n == nil {
		return out
	}
	switch n.Kind {
	case Leaf:
		switch n.Term.Op {
		case OpText, OpTitle, OpName, OpFilename:
			if !neg {
				out = append(out, n.Term)
			}
		}
	case Not:
		return positives(n.Kids[0], !neg, out)
	default:
		for _, k := range n.Kids {
			out = positives(k, neg, out)
		}
	}
	return out
}

// prefixWord strips ONE trailing '*' from an unquoted word that has a letter
// or digit before it: "deplo*" -> ("deplo", true). A bare "*" stays text.
func prefixWord(w string) (string, bool) {
	if len(w) > 1 && strings.HasSuffix(w, "*") && len(Words(strings.TrimSuffix(w, "*"))) > 0 {
		return strings.TrimSuffix(w, "*"), true
	}
	return w, false
}

// Words splits s the way the Postgres spool_search configuration (the
// 'simple' parser behind unaccent) roughly does: runs of letters and digits,
// folded (Fold: lower case, no accents).
func Words(s string) []string {
	var out []string
	for _, sp := range wordSpans(s) {
		out = append(out, Fold(s[sp[0]:sp[1]]))
	}
	return out
}

// wordSpans are the byte ranges of the letter/digit runs of s.
func wordSpans(s string) [][2]int {
	var out [][2]int
	start := -1
	for i, r := range s {
		if unicode.IsLetter(r) || unicode.IsDigit(r) || unicode.Is(unicode.Mn, r) {
			if start < 0 {
				start = i
			}
			continue
		}
		if start >= 0 {
			out = append(out, [2]int{start, i})
			start = -1
		}
	}
	if start >= 0 {
		out = append(out, [2]int{start, len(s)})
	}
	return out
}
