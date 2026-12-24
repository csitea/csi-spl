// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"errors"
	"go/ast"
	"go/parser"
	"go/token"
	"os"
	"reflect"
	"regexp"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgconn"
)

// The retry of deadlock_retry.go (spec 212 4.3, SPL-8921).

var errTestDeadlock = &pgconn.PgError{Code: "40P01", Message: "planted"}

// With STORE_TX_TWICE=1 every retryTx transaction of the package does its
// work, is rolled back as on a deadlock at the commit, and runs again: a
// closure that is not safe to run twice then fails the tests it already has.
func init() {
	if os.Getenv("STORE_TX_TWICE") == "1" {
		rerunFault = errTestDeadlock
	}
}

// TestDeadlockRetryRuns: a deadlock is run again, deadlockRuns times at most;
// another error and a cancelled context are not.
func TestDeadlockRetryRuns(t *testing.T) {
	other := errors.New("other")
	for _, c := range []struct {
		name    string
		errs    []error
		cancel  bool
		want    error
		wantRun int
	}{
		{"none", []error{nil}, false, nil, 1},
		{"once", []error{errTestDeadlock, nil}, false, nil, 2},
		{"wrapped", []error{errors.Join(other, errTestDeadlock), nil}, false, nil, 2},
		{"other error", []error{other, nil}, false, other, 1},
		{"then other", []error{errTestDeadlock, other, nil}, false, other, 2},
		{"always", []error{errTestDeadlock}, false, errTestDeadlock, deadlockRuns},
		{"cancelled", []error{errTestDeadlock}, true, errTestDeadlock, 1},
	} {
		ctx, cancel := context.WithCancel(context.Background())
		if c.cancel {
			cancel()
		}
		runs := 0
		err := onDeadlock(ctx, func() error { runs++; return c.errs[min(runs, len(c.errs))-1] })
		cancel()
		if !errors.Is(err, c.want) || runs != c.wantRun {
			t.Errorf("%s: %v after %d runs, want %v after %d", c.name, err, runs, c.want, c.wantRun)
		}
	}
}

// contestedSQL is a statement that writes a tag, locks or stamps an issue, or
// deletes messages: the rows a message write that names an issue holds or
// waits for. topic_priorities: its trigger stamps issues (rdb 0390).
var contestedSQL = regexp.MustCompile(`(?is)\bDELETE FROM messages\b|\b(INTO|UPDATE|DELETE FROM) (topic_tags|topic_tag_links|message_tag_stamps|issues|topic_priorities)\b` +
	`|\bFROM topic_tags\b.*\bFOR (KEY SHARE|UPDATE)\b|\bFROM issues\b.*\bFOR (NO KEY UPDATE|UPDATE|SHARE)\b`)

// scopeOpeners start a transaction; each of the retry forms runs one again.
var scopeOpeners = map[string]bool{"inTenant": true, "inChannel": true, "inMember": true, "asOperator": true, "queryRowTenant": true,
	"execTenant": true, "tenantBatch": true, "BeginFunc": true, "Acquire": true}
var retryForms = map[string]bool{"inTenantRetry": true, "inChannelRetry": true, "queryRowTenantRetry": true, "retryTx": true, "onDeadlock": true}

// noDeadlockRetry are the contested transactions that do not run again, each
// with its reason.
var noDeadlockRetry = map[string]string{
	"ApplyChannelMove": "operator-run, one journaled batch at a time: its counters add up over a run, and a failed batch is applied again from the journal",
	"ApplyChannelCopy": "operator-run, one journaled batch at a time, as ApplyChannelMove",
}

// onMemory reports a method of the Memory driver, which has no transaction.
func onMemory(x *ast.FuncDecl) bool {
	if x.Recv == nil {
		return false
	}
	star, ok := x.Recv.List[0].Type.(*ast.StarExpr)
	if !ok {
		return false
	}
	id, ok := star.X.(*ast.Ident)
	return ok && id.Name == "Memory"
}

// contestedNames is every function, constant and variable of the package's
// non-test files whose own text holds a contested statement, and the names
// each refers to.
func contestedNames(t *testing.T) (map[string]bool, map[string]map[string]bool) {
	t.Helper()
	pkgs, err := parser.ParseDir(token.NewFileSet(), ".", func(i os.FileInfo) bool { return !strings.HasSuffix(i.Name(), "_test.go") }, 0)
	if err != nil {
		t.Fatal(err)
	}
	own, refs := map[string]bool{}, map[string]map[string]bool{}
	read := func(name string, n ast.Node) {
		if refs[name] == nil {
			refs[name] = map[string]bool{}
		}
		ast.Inspect(n, func(n ast.Node) bool {
			switch x := n.(type) {
			case *ast.Ident:
				refs[name][x.Name] = true
			case *ast.BasicLit:
				own[name] = own[name] || (x.Kind == token.STRING && contestedSQL.MatchString(x.Value))
			}
			return true
		})
	}
	for _, f := range pkgs["store"].Files {
		for _, d := range f.Decls {
			switch x := d.(type) {
			case *ast.FuncDecl:
				if x.Body != nil && !onMemory(x) {
					read(x.Name.Name, x.Body)
				}
			case *ast.GenDecl:
				for _, sp := range x.Specs {
					if v, ok := sp.(*ast.ValueSpec); ok && len(v.Values) > 0 {
						for _, n := range v.Names {
							for _, val := range v.Values {
								read(n.Name, val)
							}
						}
					}
				}
			}
		}
	}
	return own, refs
}

// contestedIn walks from root and names a contested statement in reach, "" for
// none. A function that opens a transaction of its own (stop) is a path of
// its own and is not entered.
func contestedIn(own map[string]bool, refs map[string]map[string]bool, root string, stop func(string) bool) string {
	seen, todo := map[string]bool{root: true}, []string{root}
	for len(todo) > 0 {
		fn := todo[len(todo)-1]
		todo = todo[:len(todo)-1]
		if own[fn] {
			return fn
		}
		for n := range refs[fn] {
			if !seen[n] && !stop(n) {
				seen[n] = true
				todo = append(todo, n)
			}
		}
	}
	return ""
}

// TestDeadlockRetryCoversEveryPath: a function that opens a transaction and
// reaches a contested statement opens it through a retry form, or stands in
// noDeadlockRetry with its reason. A new path is covered or named, never
// forgotten.
// RED CONTROL: MergeMessages with a plain inTenant: "MergeMessages opens a
// transaction ... without a retry".
func TestDeadlockRetryCoversEveryPath(t *testing.T) {
	own, refs := contestedNames(t)
	opens, retries := map[string]bool{}, map[string]bool{}
	for name, r := range refs {
		for n := range r {
			opens[name] = opens[name] || scopeOpeners[n]
			retries[name] = retries[name] || retryForms[n]
		}
	}
	covered := map[string]bool{}
	for name := range refs {
		if scopeOpeners[name] || retryForms[name] || !(opens[name] || retries[name]) {
			continue
		}
		why := contestedIn(own, refs, name, func(n string) bool { return opens[n] || retries[n] })
		_, listed := noDeadlockRetry[name]
		switch {
		case why == "":
		case retries[name]:
			covered[name] = true
		case !listed:
			t.Errorf("%s opens a transaction and reaches the contested statement of %s without a retry (deadlock_retry.go)", name, why)
		}
	}
	for name := range noDeadlockRetry {
		if refs[name] == nil || retries[name] {
			t.Errorf("noDeadlockRetry names %s, which is gone or covered: delete its line", name)
		}
	}
	for _, want := range []string{"insertMessageRow", "InsertMirrored", "ApplyEdit", "MergeMessages", "DeleteMessage", "DeleteTopic", "DeleteChannel",
		"DeleteIssue", "cascadeStamp", "UpdateIssue", "CreateIssue", "AddMessageTag", "RemoveMessageTag", "Sweep"} {
		if !covered[want] {
			t.Errorf("CONTROL: the walk does not see %s as a covered path", want)
		}
	}
}

// TestDeadlockRetryAnswersAfresh: each covered call whose answer is filled in
// field by field answers after a rolled back run what a single run answers.
// RED CONTROL: SetArchived appending to c.Followed: "archive: [.. 2] after a
// rolled back run, [.. 1] in one".
func TestDeadlockRetryAnswersAfresh(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	type step struct {
		name string
		run  func(f issueTagFixture, card string) (any, error)
	}
	pause := func(on bool) func(issueTagFixture, string) (any, error) {
		return func(f issueTagFixture, _ string) (any, error) {
			st, err := pg.SetTopicPaused(ctx, f.a, f.disc[0], "HUM-1", "why", f.at, on)
			return []any{st.Changed, len(st.Followed)}, err
		}
	}
	archive := func(on bool) func(issueTagFixture, string) (any, error) {
		return func(f issueTagFixture, card string) (any, error) {
			c, err := pg.SetArchived(ctx, f.a, card, "HUM-1", f.at, on)
			return []any{c.ArchivedAt, c.ArchivedBy, len(c.Followed)}, err
		}
	}
	steps := []step{{"pause", pause(true)}, {"pause again", pause(true)}, {"resume", pause(false)},
		{"archive", archive(true)}, {"unarchive", archive(false)}, {"archive again", archive(true)},
		{"unarchive the topic", func(f issueTagFixture, card string) (any, error) {
			c, err := pg.SetTopicArchived(ctx, f.a, f.disc[0], card, "HUM-1", f.at, false)
			return []any{c.ArchivedAt, c.ArchivedBy, len(c.Followed)}, err
		}},
		{"delete", func(f issueTagFixture, card string) (any, error) {
			set, err := pg.DeleteTopic(ctx, f.a, card, f.disc[0], "HUM-1", f.at)
			return []any{len(set.MsgIDs), len(set.Followed)}, err
		}}}
	answers := func(fault error) []any {
		f := newIssueTagFixture(t, pg)
		f.at = time.Date(2026, 12, 1, 0, 0, 0, 0, time.UTC)
		card := f.insert(t, f.msgIn(f.disc[0], "SPL-1"))
		old := rerunFault
		rerunFault = fault
		defer func() { rerunFault = old }()
		var out []any
		for _, s := range steps {
			got, err := s.run(f, card)
			if err != nil {
				t.Fatalf("%s: %v", s.name, err)
			}
			out = append(out, got)
		}
		return out
	}
	once, twice := answers(nil), answers(errTestDeadlock)
	for i, s := range steps {
		if !reflect.DeepEqual(once[i], twice[i]) {
			t.Errorf("%s: %v after a rolled back run, %v in one", s.name, twice[i], once[i])
		}
	}
}
