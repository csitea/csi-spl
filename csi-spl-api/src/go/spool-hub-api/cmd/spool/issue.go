package main

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"net/url"
	"os"
	"strconv"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

const issueUsage = `usage: spool issue <list|get|moved|prio-sync|inherit-priority|move-open|create|update|comment|label|delete|archive|unarchive|link|unlink> --as <AGENT> [flags]
  list      [--epic SPL-1,..] [--kind epic|issue] [--status s,..] [--priority n,..] [--level n,..] [--assignee id|me|none,..] [--reviewer id|none,..]
            [--label l,..] [--deadline-before T] [--deadline-after T] [--sort priority|level|deadline|updated|created] [--limit N] [--cursor C]
            [--discussion <topic id>] (only the issues that topic links)
  get       --ref SPL-3
  moved     the issue keys a channel move took from this workspace: old_key, dst, new_key, expires_at, live
  prio-sync [--apply] every open issue takes the highest priority set on its discussions, unless its own change is newer; it sets no discussion (spec 150 3.4); a dry run without --apply
  inherit-priority --from <archived topic> --to <live topic>  the target takes the source's stored priority; never overwrites one
  move-open --from <old topic> --to <new topic>  the old topic's open issues (not done or diss) and its loops move to the new one; its opening post must link /t/<old> (re-incarnate, spec 034)
  create    --title T  --discussions <topic id or /t/ link>,..  --epic SPL-1 | --parent SPL-3 (subtask) | --kind epic|feature
            [--description D | --description-file F] [--status S]
            [--priority 1-5] [--level 1-3] [--assignee ID] [--reviewer ID] [--labels a,b] [--deadline 2026-10-01T15:00:00Z]
            [--context T] [--scope T] [--acceptance T] [--anchor T] [--type Feature|Bug|Chore]
            [--dod-ac T] [--dod-review T] [--dod-go T] [--dod-checks T] [--dod-trace T] [--dod-deploy T] (write these with do_spl_issue_dod)
  update    --ref SPL-3 [any create flag; only the flags given change; "" clears]
  comment   --ref SPL-3 --body TEXT | --body-file F
  label     --name N [--color #rrggbb]
  delete    --ref SPL-3 (only its creator; a soft delete)
  archive   --ref SPL-3 [--cascade]
  unarchive --ref SPL-3 [--cascade]
  link      --ref SPL-3 --discussion <topic id or /t/ link>
  unlink    --ref SPL-3 --discussion <topic id> (never the issue's last one)`

// cmdIssue is specs/039 FR-008: an agent files and advances its work as
// issues. The answer object is printed as JSON.
func cmdIssue(cfg *config.Config, args []string) int {
	if len(args) == 0 || strings.HasPrefix(args[0], "-") {
		fmt.Fprintln(os.Stderr, issueUsage)
		return 1
	}
	in, err := parseIssueArgs(args[0], args[1:])
	if err == errIssueFlags {
		return 1
	}
	if err != nil {
		return fail(err)
	}
	ctx, stop := interruptible()
	defer stop()
	out, err := action.Issue(ctx, cfg, in)
	if err != nil {
		return fail(err)
	}
	fmt.Println(string(out))
	return 0
}

var errIssueFlags = errors.New("bad flags")

// dodHow is how the Definition of Done is written, in every --dod-* help.
const dodHow = "; write it with do_spl_issue_dod (csi-spl-orc), not by hand"

// issueFieldFlags are the flags of the 11 issue fields (spec 135 section
// 14.1), in store.IssueFieldNames order; "" sends the field empty.
var issueFieldFlags = [11]struct{ name, help string }{
	{"context", "Context / Why: why the issue exists"},
	{"scope", "Scope & Non-Goals: what is in and what is not"},
	{"acceptance", "Acceptance Criteria: how done is checked"},
	{"anchor", "Traceability anchor: the spec, plan row or discussion it comes from"},
	{"type", "Type: Feature, Bug or Chore (the priority stays --priority)"},
	{"dod-ac", "Definition of Done, AC verified: the evidence" + dodHow},
	{"dod-review", "Definition of Done, Review passed: the evidence" + dodHow},
	{"dod-go", "Definition of Done, GO given: the evidence" + dodHow},
	{"dod-checks", "Definition of Done, Checks green: the evidence" + dodHow},
	{"dod-trace", "Definition of Done, Traceability complete: the evidence" + dodHow},
	{"dod-deploy", "Definition of Done, Deployed: the evidence" + dodHow},
}

// issueFlags are every flag of every issue op; each op reads its own.
type issueFlags struct {
	as, ref, title, desc, descFile, status, priority, level, assignee, labels, label, from, to string
	deadline, parent, epic, kind, before, after, sortBy, body, bodyFile, name, color           string
	limit, cursor, discussions, discussion, reviewer                                           string
	fields                                                                                     [11]string // issueFieldFlags order
	cascade, apply                                                                             bool
	set                                                                                        map[string]bool // the flags given
}

func newIssueFlagSet(op string, f *issueFlags) *flag.FlagSet {
	fs := flag.NewFlagSet("issue "+op, flag.ContinueOnError)
	for _, d := range []struct {
		p          *string
		name, help string
	}{
		{&f.as, "as", "the acting agent id (one this box announced)"},
		{&f.ref, "ref", "issue key, e.g. SPL-3"},
		{&f.title, "title", "title"},
		{&f.desc, "description", "description (markdown)"},
		{&f.descFile, "description-file", "read the description from this file"},
		{&f.status, "status", "eval|todo|wip|diss|blocked|onhold|qas|done (01-eval .. 09-done; paused = onhold; list: comma list)"},
		{&f.priority, "priority", "prio 1 (highest) .. 5 (lowest) (list: comma list)"},
		{&f.level, "level", "1 epic or feature, 2 issue, 3 subtask: derived from the tree, only checked (list: comma list)"},
		{&f.assignee, "assignee", "member HUM-* or agent id; list also takes me and none"},
		{&f.reviewer, "reviewer", "who reviews it: a member HUM-n, or the R7 seat, an agent id or <ID>@<box> (\"\" clears); list: comma list, none = no reviewer"},
		{&f.labels, "labels", "label ids, comma separated"},
		{&f.label, "label", "list: label ids, comma separated"},
		{&f.deadline, "deadline", "RFC 3339 with a zone; none on create = created + 7 days, empty is refused on update"},
		{&f.parent, "parent", "the parent: an epic / feature, or a level-2 issue (the new one is its subtask); list: comma list"},
		{&f.epic, "epic", "the parent epic's key (optional since W16: an issue may stand alone); list: comma list"},
		{&f.kind, "kind", "epic | feature | issue (create / update); list: epic,feature,issue,subtask"},
		{&f.before, "deadline-before", "list: RFC 3339"},
		{&f.after, "deadline-after", "list: RFC 3339"},
		{&f.sortBy, "sort", "list: priority|level|deadline|updated|created"},
		{&f.body, "body", "comment text"},
		{&f.bodyFile, "body-file", "read the comment from this file"},
		{&f.name, "name", "label name"},
		{&f.color, "color", "label colour #rrggbb"},
		{&f.limit, "limit", "list: page size 1..500 (no --limit is the whole list)"},
		{&f.cursor, "cursor", "list: the next_cursor of the page before"},
		{&f.discussions, "discussions", "create: the discussions it links, topic ids or /t/<id> links, comma separated (at least one)"},
		{&f.discussion, "discussion", "link / unlink: one topic id or /t/<id> link; list: a topic id, only the issues it links"},
		{&f.from, "from", "inherit-priority: the archived topic id; move-open: the old topic id"},
		{&f.to, "to", "inherit-priority: the live topic id; move-open: the new topic id"},
	} {
		fs.StringVar(d.p, d.name, "", d.help)
	}
	for k, d := range issueFieldFlags {
		fs.StringVar(&f.fields[k], d.name, "", "create / update: "+d.help)
	}
	fs.BoolVar(&f.apply, "apply", false, "prio-sync: write the changes (default: a dry run that only lists them)")
	fs.BoolVar(&f.cascade, "cascade", false, "archive/unarchive: include descendants; update: confirm closing an epic with open issues (they are closed and archived)")
	return fs
}

// parseIssueArgs turns `spool issue <op> [flags]` into the request for the
// hub; errIssueFlags when the flags do not parse (the flag package has
// already said why).
func parseIssueArgs(op string, args []string) (action.IssueArgs, error) {
	f := &issueFlags{set: map[string]bool{}}
	fs := newIssueFlagSet(op, f)
	if err := fs.Parse(args); err != nil {
		return action.IssueArgs{}, errIssueFlags
	}
	fs.Visit(func(fl *flag.Flag) { f.set[fl.Name] = true })
	f.status = normalizeStatusList(f.status)
	in := action.IssueArgs{Op: op, As: f.as, Ref: f.ref}
	var err error
	switch op {
	case "list":
		in.Query = f.listQuery()
	case "prio-sync":
		if f.apply {
			in.Query = "dry_run=0"
		}
	case "inherit-priority", "move-open":
		in.Query = url.Values{"from": {f.from}, "to": {f.to}}.Encode()
	case "create", "update":
		in.Issue, err = f.issueObject(op == "update" && f.cascade)
	case "comment":
		in.Body, err = f.commentBody()
	case "link", "unlink":
		in.Body = f.discussion
	case "label":
		in.Issue, _ = json.Marshal(map[string]string{"name": f.name, "color": f.color})
	case "archive", "unarchive":
		if f.ref == "" {
			return action.IssueArgs{}, fmt.Errorf("--ref is required")
		}
		if f.cascade {
			in.Query = "cascade=1"
		}
	}
	if err != nil {
		return action.IssueArgs{}, err
	}
	return in, nil
}

// normalizeStatusList maps each name of a --status value through the
// store's normalisation, so paused is sent as onhold (SPL-6895) even to a
// hub that predates the alias.
func normalizeStatusList(v string) string {
	if v == "" {
		return v
	}
	parts := strings.Split(v, ",")
	for k, p := range parts {
		parts[k] = store.NormalizeIssueStatus(strings.TrimSpace(p))
	}
	return strings.Join(parts, ",")
}

// listQuery is the list filter as a query string; empty flags are left out.
func (f *issueFlags) listQuery() string {
	q := url.Values{}
	for k, v := range map[string]string{"status": f.status, "priority": f.priority, "level": f.level, "assignee": f.assignee,
		"reviewer": f.reviewer, "label": f.label, "deadline_before": f.before, "deadline_after": f.after, "sort": f.sortBy, "epic": f.epic, "kind": f.kind, "parent": f.parent,
		"limit": f.limit, "cursor": f.cursor, "discussion": f.discussion} {
		if v != "" {
			q.Set(k, v)
		}
	}
	return q.Encode()
}

// issueObject is the create / update body: only the flags given, so an
// update changes those and "" clears.
func (f *issueFlags) issueObject(cascade bool) (json.RawMessage, error) {
	obj := map[string]any{}
	if cascade { // SPL-1643: the confirmation of an epic close
		obj["cascade"] = true
	}
	if f.set["description-file"] {
		b, err := os.ReadFile(f.descFile)
		if err != nil {
			return nil, err
		}
		f.desc, f.set["description"] = string(b), true
	}
	for key, v := range map[string]string{"title": f.title, "description": f.desc, "status": f.status,
		"assignee": f.assignee, "reviewer": f.reviewer, "deadline": f.deadline, "parent": f.parent, "epic": f.epic, "kind": f.kind} {
		if f.set[key] {
			obj[key] = v
		}
	}
	for k, d := range issueFieldFlags { // SPL-9355: only the flags given
		if f.set[d.name] {
			obj[store.IssueFieldNames[k]] = f.fields[k]
		}
	}
	for key, v := range map[string]string{"priority": f.priority, "level": f.level} {
		if f.set[key] {
			n, err := strconv.Atoi(v)
			if err != nil {
				return nil, fmt.Errorf("--%s must be a number", key)
			}
			obj[key] = n
		}
	}
	if f.set["labels"] {
		ls := []string{}
		for _, l := range strings.Split(f.labels, ",") {
			if l = strings.TrimSpace(l); l != "" {
				ls = append(ls, l)
			}
		}
		obj["labels"] = ls
	}
	if f.set["discussions"] {
		ds := []string{}
		for _, d := range strings.Split(f.discussions, ",") {
			if d = strings.TrimSpace(d); d != "" {
				ds = append(ds, d)
			}
		}
		obj["discussions"] = ds
	}
	return json.Marshal(obj)
}

// commentBody is --body, or the --body-file contents when that is given.
func (f *issueFlags) commentBody() (string, error) {
	if !f.set["body-file"] {
		return f.body, nil
	}
	b, err := os.ReadFile(f.bodyFile)
	return string(b), err
}
