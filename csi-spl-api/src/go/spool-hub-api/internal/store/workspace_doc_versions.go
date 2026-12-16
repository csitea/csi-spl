package store

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"sort"
	"strings"
	"sync/atomic"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"
)

// Spec 205 row V2 (SPL-7671): the version history of a Qto document, on rdb
// 0391. A version is one editing session (owner HUM-10 poll 7df222c0, B):
// the edits of one actor until 10 minutes idle, another actor, a restore or
// a name. While a session is OPEN its tree is NULL and the live
// workspace_doc_item rows are its state, so an edit folds in O(1) (a few
// counters). On the SEAL the tree is written once: every item's parent, ord
// and content_sha, the section texts stored once per content in
// workspace_doc_item_snap through the one SQL hash workspace_doc_content_sha.
//
// Lock order (spec 205 section 3.3), every path that writes a version:
//
//	structural op, restore   lock(113 excl) -> doc FOR UPDATE -> lock(205)
//	text edit, label seal    lock(113 shared) -> doc FOR KEY SHARE -> item -> lock(205)
//
// The FOR KEY SHARE comes before any item row and before 205, so a DELETE of
// the doc row outside lock 113 (channel move, namespace and folder delete,
// the orc purge) and a sealing save take the doc row and the items in the
// same order: no 40P01 (control 7 in workspace_doc_versions_test.go).

// docOperationalRootAttrs are the hidden root's attrs keys that are not
// content (spec 205 section 2.2): the discussion link, the asset map and the
// roadmap goal. The one list, used three times: stripped before the hash and
// the snapshot, a root attrs write changing only these opens no version, and
// a restore keeps the live values.
var docOperationalRootAttrs = []string{"topic_id", "assets", "goal"}

// DocVersionIdleDefault is the idle gap that ends an editing session.
const DocVersionIdleDefault = 10 * time.Minute

var docVersionIdleUs atomic.Int64

// SetDocVersionIdle sets the idle gap that ends a session (cnf
// SPOOL_HUB_DOC_VERSION_IDLE, row V3); d <= 0 restores the default.
func SetDocVersionIdle(d time.Duration) {
	if d <= 0 {
		d = DocVersionIdleDefault
	}
	docVersionIdleUs.Store(d.Microseconds())
}

func docVersionIdle() int64 {
	if us := docVersionIdleUs.Load(); us > 0 {
		return us
	}
	return DocVersionIdleDefault.Microseconds()
}

// The version errors: no such version (404), a version too big to restore
// (413), a section restore of an item the version does not hold (422).
var (
	ErrDocVersionNotFound  = fmt.Errorf("%w: workspace doc version", ErrNotFound)
	ErrDocTooLarge         = errors.New("doc too large")
	ErrDocItemNotInVersion = errors.New("item not in version")
)

// wsDocVersionPlant holds the V2 controls: planted bugs the version tests
// must catch (only tests set them, SPOOL_TEST_WSDOC_VERSION_PLANT).
var wsDocVersionPlant wsDocVersionPlants

type wsDocVersionPlants struct {
	noRecordEdit  bool // a text edit that records no version (control 1)
	noEditCount   bool // a head_token check on doc.rev only (control 2)
	dropGoal      bool // goal left off docOperationalRootAttrs (control 3)
	noLock205     bool // versions written without lock 205 (control 4)
	restoreNoPark bool // a whole-doc restore that does not park kept items (control 5)
	shaNoStrip    bool // the seal hashes the root's operational attrs (control 6)
	noKeyShare    bool // a text edit without the doc FOR KEY SHARE (control 7)
}

// docOpRootAttrs is docOperationalRootAttrs as the SQL gets it.
func docOpRootAttrs() []string {
	if wsDocVersionPlant.dropGoal {
		return docOperationalRootAttrs[:2]
	}
	return docOperationalRootAttrs
}

type docActorKey struct{}

// WithDocActor marks ctx with the actor a version records for a text edit:
// the box or agent id of the caller (row V3 sets it in docTreeCaller).
func WithDocActor(ctx context.Context, actor string) context.Context {
	if strings.TrimSpace(actor) == "" {
		return ctx
	}
	return context.WithValue(ctx, docActorKey{}, actor)
}

// DocActorOf is the actor WithDocActor put on ctx, "" when none.
func DocActorOf(ctx context.Context) string {
	a, _ := ctx.Value(docActorKey{}).(string)
	return a
}

// docVersionActor is a write's version actor: given, else DocActorOf, else
// HumanOf, else "hub"; at most 200 characters (the column's CHECK).
func docVersionActor(ctx context.Context, given string) string {
	a := strings.TrimSpace(given)
	if a == "" {
		a = DocActorOf(ctx)
	}
	if a == "" {
		a = HumanOf(ctx)
	}
	if a == "" {
		a = "hub"
	}
	return docVerCut(a, 200)
}

// DocVersionSealEvent is the doc.version.seal log line (spec 205 2.3.1):
// trigger is idle, actor_switch, restore, label or baseline (bg_idle and
// repair are row V4's).
type DocVersionSealEvent struct {
	DocID     string
	VersionNo int64
	Items     int
	SealMs    float64
	Trigger   string
}

// DocVersionSealLog emits one seal; the hub may replace it with its own
// logger before it serves.
var DocVersionSealLog = func(e DocVersionSealEvent) {
	slog.Info("doc.version.seal", "doc_id", e.DocID, "version_no", e.VersionNo,
		"items", e.Items, "seal_ms", e.SealMs, "trigger", e.Trigger)
}

// --- recording --------------------------------------------------------------

// docSnapOverride is the pre-edit content of the one item a text edit has
// already written: a seal or a baseline in that edit uses it for the item.
type docSnapOverride struct {
	id, title, body string
	attrs           []byte
	updatedAt       time.Time
}

// args is the override as the four SQL arguments (all NULL for none).
func (ov *docSnapOverride) args() []any {
	if ov == nil {
		return []any{nil, nil, nil, nil}
	}
	return []any{ov.id, ov.title, ov.body, string(ov.attrs)}
}

// docVerLatestRow is the latest version as the session decision reads it.
type docVerLatestRow struct {
	no        int64
	actor     string
	open      bool
	idle      bool
	editCount int64
}

// docVerPlan is what a write does after its change: fold into version no,
// or open version no.
type docVerPlan struct {
	fold     bool
	no       int64
	actor    string
	startRev int64 // -1 = the doc rev at the open
}

// docVerLock is lock 205, the version lock: exclusive, after lock 113.
func docVerLock(ctx context.Context, tx pgx.Tx, doc string) error {
	if wsDocVersionPlant.noLock205 {
		return nil
	}
	if wsDocLockWaits != nil {
		var got bool
		err := tx.QueryRow(ctx, `SELECT pg_try_advisory_xact_lock(hashtextextended($1, 205))`, doc).Scan(&got)
		if err != nil || got {
			return err
		}
		wsDocLockWaits.Add(1)
	}
	_, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtextextended($1, 205))`, doc)
	return err
}

// docVerKeyShare is a text edit's doc row lock, FOR KEY SHARE, before any
// item row: 0 rows is a deleted (or hidden) doc, a 404.
func docVerKeyShare(ctx context.Context, tx pgx.Tx, doc string) error {
	if wsDocVersionPlant.noKeyShare {
		return nil
	}
	tag, err := tx.Exec(ctx, `SELECT 1 FROM workspace_doc WHERE id = $1 FOR KEY SHARE`, doc)
	if err == nil && tag.RowsAffected() != 1 {
		err = ErrDocNotFound
	}
	return err
}

func docVerLatest(ctx context.Context, tx pgx.Tx, doc string) (docVerLatestRow, bool, error) {
	var l docVerLatestRow
	err := tx.QueryRow(ctx, `SELECT version_no, actor, closed_at IS NULL,
			now() - last_edit_at > $2::bigint * interval '1 microsecond', edit_count
		FROM workspace_doc_version WHERE doc_id = $1 ORDER BY version_no DESC LIMIT 1`,
		doc, docVersionIdle()).Scan(&l.no, &l.actor, &l.open, &l.idle, &l.editCount)
	if errors.Is(err, pgx.ErrNoRows) {
		return l, false, nil
	}
	return l, err == nil, err
}

// docVerPrepare takes lock 205 and runs the session decision (spec 205
// 3.1) up to the change: a baseline for a doc with no version, a seal of an
// open session that is idle or another actor's. ov is a text edit's
// pre-edit item (nil for a structural op, which prepares before it writes).
func docVerPrepare(ctx context.Context, tx pgx.Tx, doc, actor string, ov *docSnapOverride) (docVerPlan, error) {
	if err := docVerLock(ctx, tx, doc); err != nil {
		return docVerPlan{}, err
	}
	l, ok, err := docVerLatest(ctx, tx, doc)
	switch {
	case err != nil:
		return docVerPlan{}, err
	case !ok:
		return docVerPlan{no: 2, actor: actor, startRev: -1}, docVerBaseline(ctx, tx, doc, ov)
	case l.open && l.actor == actor && !l.idle:
		return docVerPlan{fold: true, no: l.no}, nil
	case l.open:
		trigger := "actor_switch"
		if l.actor == actor {
			trigger = "idle"
		}
		if err := docVerSealTx(ctx, tx, doc, docVerSeal{no: l.no, trigger: trigger, ov: ov}); err != nil {
			return docVerPlan{}, err
		}
	}
	return docVerPlan{no: l.no + 1, actor: actor, startRev: -1}, nil
}

// docVerApply is the session decision after the change: fold or open.
func docVerApply(ctx context.Context, tx pgx.Tx, doc string, p docVerPlan) error {
	if !p.fold {
		return docVerInsert(ctx, tx, doc, docVerNew{no: p.no, actor: p.actor, kind: "edit", startRev: p.startRev, editCount: 1})
	}
	_, err := tx.Exec(ctx, `UPDATE workspace_doc_version v SET last_edit_at = now(), end_doc_rev = d.rev,
			edit_count = v.edit_count + 1, doc_title = `+docVerTitleSQL+`, doc_description = left(d.description, 1000)
		FROM workspace_doc d WHERE v.doc_id = $1 AND v.version_no = $2 AND v.closed_at IS NULL AND d.id = v.doc_id`,
		doc, p.no)
	return err
}

// docVerRecordEdit is a text edit's whole recording, after its UPDATE.
func docVerRecordEdit(ctx context.Context, tx pgx.Tx, doc, actor string, ov *docSnapOverride) error {
	p, err := docVerPrepare(ctx, tx, doc, actor, ov)
	if err != nil {
		return err
	}
	return docVerApply(ctx, tx, doc, p)
}

// verPrepare is a structural op's prepare, after d.lock and before it
// writes: the open session starts at the rev the op found.
func (d *wsDocTx) verPrepare(ctx context.Context, actor string) (docVerPlan, error) {
	p, err := docVerPrepare(ctx, d.tx, d.doc, docVersionActor(ctx, actor), nil)
	p.startRev = d.rev
	return p, err
}

// verDone records the op after its bump (rev, err are the bump's).
func (d *wsDocTx) verDone(ctx context.Context, p docVerPlan, rev int64, err error) (int64, error) {
	if err != nil {
		return rev, err
	}
	return rev, docVerApply(ctx, d.tx, d.doc, p)
}

// docVerTitleSQL is the doc's title as a version stores it (1..500).
const docVerTitleSQL = `left(coalesce(nullif(btrim(d.title), ''), '` + DocUntitled + `'), 500)`

// docVerNew is one version row to insert, open.
type docVerNew struct {
	no           int64
	actor, kind  string
	startRev     int64 // -1 = the doc's rev
	editCount    int
	restoredFrom int64  // 0 = none
	restoredItem string // "" = none
}

func docVerInsert(ctx context.Context, tx pgx.Tx, doc string, n docVerNew) error {
	tag, err := tx.Exec(ctx, `INSERT INTO workspace_doc_version (tenant_id, doc_id, version_no, actor, kind,
			start_doc_rev, end_doc_rev, edit_count, doc_title, doc_description, restored_from_version, restored_item_id)
		SELECT d.tenant_id, d.id, $2, $3, $4, CASE WHEN $5::bigint < 0 THEN d.rev ELSE $5::bigint END, d.rev, $6,
			`+docVerTitleSQL+`, left(d.description, 1000), nullif($7::bigint, 0), nullif($8::text, '')::uuid
		FROM workspace_doc d WHERE d.id = $1`,
		doc, n.no, n.actor, n.kind, n.startRev, n.editCount, n.restoredFrom, n.restoredItem)
	if err == nil && tag.RowsAffected() != 1 {
		err = ErrDocNotFound
	}
	return err
}

// docVerOpenCreate opens a new document's version 1 (kind create), in the
// create's transaction: nobody else sees the doc yet, so no lock 205.
func docVerOpenCreate(ctx context.Context, tx pgx.Tx, doc, actor string) error {
	return docVerInsert(ctx, tx, doc, docVerNew{no: 1, actor: docVersionActor(ctx, actor), kind: "create", startRev: 0, editCount: 1})
}

// docVerBaseline is a pre-existing doc's version 1 (spec 205 2.4): the doc
// as it was before this first recorded write, sealed at its last change,
// greatest(doc.updated_at, max(item.updated_at)) with ov's pre-edit time.
func docVerBaseline(ctx context.Context, tx pgx.Tx, doc string, ov *docSnapOverride) error {
	var ovID, ovAt any
	if ov != nil {
		ovID, ovAt = ov.id, ov.updatedAt
	}
	_, err := tx.Exec(ctx, `INSERT INTO workspace_doc_version (tenant_id, doc_id, version_no, actor, kind,
			started_at, last_edit_at, start_doc_rev, end_doc_rev, edit_count, doc_title, doc_description)
		SELECT d.tenant_id, d.id, 1, left(coalesce(nullif(d.created_by, ''), 'system'), 200), 'baseline',
			b.at, b.at, d.rev, d.rev, 0, `+docVerTitleSQL+`, left(d.description, 1000)
		FROM workspace_doc d CROSS JOIN LATERAL (SELECT greatest(d.updated_at, coalesce((
			SELECT max(CASE WHEN i.id = $2::uuid THEN $3::timestamptz ELSE i.updated_at END)
			FROM workspace_doc_item i WHERE i.doc_id = d.id), d.updated_at)) AS at) b
		WHERE d.id = $1`, doc, ovID, ovAt)
	if err != nil {
		return err
	}
	return docVerSealTx(ctx, tx, doc, docVerSeal{no: 1, trigger: "baseline", ov: ov})
}

// --- the seal ---------------------------------------------------------------

// docVerNode is one item of a version: its place, its content hash, and
// what its outline needs (the title, numbered, attrs.outline_author).
type docVerNode struct {
	ID, Parent string // Parent "" = the hidden root
	Ord        int
	Sha        string
	Title      string
	Numbered   bool
	Author     string
}

// docVerContentCTE is the live items as a seal hashes them: ov's pre-edit
// content for its item ($2..$5), the root's operational attrs stripped ($6).
const docVerContentCTE = `WITH c AS (
		SELECT i.tenant_id, i.id, i.parent_id, i.ord,
			CASE WHEN i.id = $2::uuid THEN $3::text ELSE i.title END AS title,
			CASE WHEN i.id = $2::uuid THEN $4::text ELSE i.body END AS body,
			CASE WHEN i.parent_id IS NULL THEN a.attrs - $6::text[] ELSE a.attrs END AS attrs
		FROM workspace_doc_item i
		CROSS JOIN LATERAL (SELECT CASE WHEN i.id = $2::uuid THEN $5::jsonb ELSE i.attrs END AS attrs) a
		WHERE i.doc_id = $1),
	h AS (SELECT c.tenant_id, c.id, c.parent_id, c.ord, c.title, c.body, c.attrs,
		workspace_doc_content_sha(c.title, c.body, c.attrs) AS sha FROM c)`

// docVerNodeCols are a node's columns from h.
const docVerNodeCols = `SELECT h.id::text, coalesce(h.parent_id::text, ''), h.ord, h.sha, h.title,
	coalesce(h.attrs->>'numbered', '') <> 'false',
	CASE WHEN jsonb_typeof(h.attrs->'outline_author') = 'string' THEN h.attrs->>'outline_author' ELSE '' END FROM h`

// docVerSealSQL hashes the live items, stores each new content once, and
// returns the nodes.
const docVerSealSQL = docVerContentCTE + `,
	ins AS (INSERT INTO workspace_doc_item_snap (tenant_id, doc_id, content_sha, title, body, attrs)
		SELECT DISTINCT ON (h.sha) h.tenant_id, $1::uuid, h.sha, h.title, h.body, h.attrs FROM h
		WHERE NOT EXISTS (SELECT 1 FROM workspace_doc_item_snap s
			WHERE s.tenant_id = h.tenant_id AND s.doc_id = $1 AND s.content_sha = h.sha)
		ON CONFLICT DO NOTHING) ` + docVerNodeCols

// docVerLiveSQL is the same nodes, read only (an open version's state).
const docVerLiveSQL = docVerContentCTE + ` ` + docVerNodeCols

// docVerLiveNodes reads the live items as nodes; seal also stores them.
func docVerLiveNodes(ctx context.Context, tx pgx.Tx, doc string, ov *docSnapOverride, seal bool) (map[string]docVerNode, error) {
	strip := docOpRootAttrs()
	if wsDocVersionPlant.shaNoStrip {
		strip = []string{}
	}
	sql := docVerLiveSQL
	if seal {
		sql = docVerSealSQL
	}
	rows, err := tx.Query(ctx, sql, append(append([]any{doc}, ov.args()...), strip)...)
	if err != nil {
		return nil, err
	}
	out := map[string]docVerNode{}
	var n docVerNode
	_, err = pgx.ForEachRow(rows, []any{&n.ID, &n.Parent, &n.Ord, &n.Sha, &n.Title, &n.Numbered, &n.Author}, func() error {
		out[n.ID] = n
		return nil
	})
	return out, err
}

// docVerSeal is one seal: the open version no, why, ov for a text edit's
// item, and a label to set with it (nil = none).
type docVerSeal struct {
	no      int64
	trigger string
	ov      *docSnapOverride
	label   *docVerLabel
}

type docVerLabel struct{ text, by string }

// docVerTreeNode is one tree entry as rdb 0391 stores it.
type docVerTreeNode struct {
	P string `json:"p"`
	O int    `json:"o"`
	S string `json:"s"`
}

// docVerSealTx seals open version s.no from the live items (with s.ov):
// the snapshots stored, the tree and the summary written once, closed_at =
// last_edit_at, and the doc.version.seal line emitted.
func docVerSealTx(ctx context.Context, tx pgx.Tx, doc string, s docVerSeal) error {
	start := time.Now()
	cur, err := docVerLiveNodes(ctx, tx, doc, s.ov, true)
	if err != nil {
		return err
	}
	sum, err := docVerSummaryFor(ctx, tx, doc, s.no, cur)
	if err != nil {
		return err
	}
	tree := make(map[string]docVerTreeNode, len(cur))
	for id, n := range cur {
		tree[id] = docVerTreeNode{P: n.Parent, O: n.Ord, S: n.Sha}
	}
	treeJSON, err := json.Marshal(tree)
	if err != nil {
		return err
	}
	sumJSON, err := json.Marshal(sum)
	if err != nil {
		return err
	}
	var lab docVerLabel
	if s.label != nil {
		lab = *s.label
	}
	tag, err := tx.Exec(ctx, `UPDATE workspace_doc_version v SET closed_at = v.last_edit_at, tree = $3, summary = $4,
			doc_title = `+docVerTitleSQL+`, doc_description = left(d.description, 1000),
			label = CASE WHEN $5 THEN $6 ELSE v.label END,
			label_by = CASE WHEN $5 THEN $7 ELSE v.label_by END,
			label_at = CASE WHEN $5 THEN now() ELSE v.label_at END
		FROM workspace_doc d WHERE v.doc_id = $1 AND v.version_no = $2 AND v.closed_at IS NULL AND d.id = v.doc_id`,
		doc, s.no, treeJSON, sumJSON, s.label != nil, lab.text, lab.by)
	if err == nil && tag.RowsAffected() != 1 {
		err = fmt.Errorf("doc version %d of %s: not open at its seal", s.no, doc)
	}
	if err != nil {
		return err
	}
	DocVersionSealLog(DocVersionSealEvent{DocID: doc, VersionNo: s.no, Items: len(cur),
		SealMs: float64(time.Since(start).Microseconds()) / 1000, Trigger: s.trigger})
	return nil
}

// docVerSummaryFor is version no's summary against version no - 1.
func docVerSummaryFor(ctx context.Context, tx pgx.Tx, doc string, no int64, cur map[string]docVerNode) (DocVersionSummary, error) {
	var title string
	if err := tx.QueryRow(ctx, `SELECT `+docVerTitleSQL+` FROM workspace_doc d WHERE d.id = $1`, doc).Scan(&title); err != nil {
		return DocVersionSummary{}, err
	}
	if no <= 1 {
		return docVerSummarize(nil, cur, "", title), nil
	}
	var prevTitle string
	var raw []byte
	err := tx.QueryRow(ctx, `SELECT doc_title, tree FROM workspace_doc_version WHERE doc_id = $1 AND version_no = $2`,
		doc, no-1).Scan(&prevTitle, &raw)
	if errors.Is(err, pgx.ErrNoRows) || (err == nil && raw == nil) {
		return docVerSummarize(nil, cur, "", title), nil
	}
	if err != nil {
		return DocVersionSummary{}, err
	}
	prev, err := docVerParseTree(raw)
	if err != nil {
		return DocVersionSummary{}, err
	}
	return docVerSummarize(prev, cur, prevTitle, title), nil
}

func docVerParseTree(raw []byte) (map[string]docVerNode, error) {
	var tree map[string]docVerTreeNode
	if err := json.Unmarshal(raw, &tree); err != nil {
		return nil, err
	}
	out := make(map[string]docVerNode, len(tree))
	for id, t := range tree {
		out[id] = docVerNode{ID: id, Parent: t.P, Ord: t.O, Sha: t.S, Numbered: true}
	}
	return out, nil
}

// --- classification -----------------------------------------------------------

// The six states of a section between two versions (spec 205 4.3).
const (
	DocSecUnchanged        = "unchanged"
	DocSecModified         = "modified"
	DocSecMoved            = "moved"
	DocSecMovedAndModified = "moved_and_modified"
	DocSecAdded            = "added"
	DocSecDeleted          = "deleted"
)

// DocVersionSummary is a version's summary against the one before it.
type DocVersionSummary struct {
	TitleChanged    bool     `json:"title_changed"`
	PreambleChanged bool     `json:"preamble_changed"`
	Added           int      `json:"added"`
	Modified        int      `json:"modified"`
	Deleted         int      `json:"deleted"`
	Moved           int      `json:"moved"`
	SampleTitles    []string `json:"sample_titles"`
}

// docVerRoot is a node set's hidden root id ("" when empty).
func docVerRoot(nodes map[string]docVerNode) string {
	for id, n := range nodes {
		if n.Parent == "" {
			return id
		}
	}
	return ""
}

// docVerKids is each parent's children in ord order.
func docVerKids(nodes map[string]docVerNode) map[string][]docVerNode {
	kids := map[string][]docVerNode{}
	for _, n := range nodes {
		if n.Parent != "" {
			kids[n.Parent] = append(kids[n.Parent], n)
		}
	}
	for _, k := range kids {
		sort.Slice(k, func(a, b int) bool { return k[a].Ord < k[b].Ord })
	}
	return kids
}

// docVerPlaced is a node in document order with its depth and outline.
type docVerPlaced struct {
	docVerNode
	Depth   int
	Outline string
}

// docVerWalk is the nodes in document order, the root first, each with its
// outline as the reader derives it (spec 137 T012a numbered, SPL-2024
// outline_author: outlineOf and authorOutline).
func docVerWalk(nodes map[string]docVerNode) []docVerPlaced {
	root := docVerRoot(nodes)
	if root == "" {
		return nil
	}
	kids := docVerKids(nodes)
	out := []docVerPlaced{{docVerNode: nodes[root]}}
	var walk func(id string, path []int32)
	walk = func(id string, path []int32) {
		k := int32(0)
		for _, c := range kids[id] {
			num := int32(0)
			if c.Numbered {
				k++
				num = k
			}
			p := append(append([]int32{}, path...), num)
			out = append(out, docVerPlaced{docVerNode: c, Depth: len(p), Outline: docVerOutline(outlineOf(p), c.Author)})
			walk(c.ID, p)
		}
	}
	walk(root, nil)
	return out
}

func docVerOutline(derived, author string) string {
	if author == "" {
		return derived
	}
	raw, err := json.Marshal(map[string]string{"outline_author": author})
	if err != nil {
		return derived
	}
	return authorOutline(derived, raw)
}

// docVerRanks is each common item's rank among its siblings that are also
// common: a move is a new parent or a new rank, never a shift by an insert
// or a delete next to it.
func docVerRanks(nodes map[string]docVerNode, common map[string]bool) map[string]int {
	out := map[string]int{}
	for _, k := range docVerKids(nodes) {
		r := 0
		for _, n := range k {
			if common[n.ID] {
				r++
				out[n.ID] = r
			}
		}
	}
	return out
}

// docVerClassify is every section's state from old to cur (the root, the
// preamble, is not a section).
func docVerClassify(old, cur map[string]docVerNode) map[string]string {
	common := map[string]bool{}
	for id := range cur {
		if _, ok := old[id]; ok {
			common[id] = true
		}
	}
	ro, rc := docVerRanks(old, common), docVerRanks(cur, common)
	out := map[string]string{}
	for id, n := range cur {
		o, ok := old[id]
		switch {
		case n.Parent == "":
		case !ok:
			out[id] = DocSecAdded
		default:
			out[id] = docVerStatus(o.Parent != n.Parent || ro[id] != rc[id], o.Sha != n.Sha)
		}
	}
	for id, o := range old {
		if _, ok := cur[id]; !ok && o.Parent != "" {
			out[id] = DocSecDeleted
		}
	}
	return out
}

func docVerStatus(moved, modified bool) string {
	switch {
	case moved && modified:
		return DocSecMovedAndModified
	case moved:
		return DocSecMoved
	case modified:
		return DocSecModified
	}
	return DocSecUnchanged
}

// docVerSummarize counts cur against prev (nil = no version before it).
func docVerSummarize(prev, cur map[string]docVerNode, prevTitle, title string) DocVersionSummary {
	s := DocVersionSummary{SampleTitles: []string{}}
	if prev != nil {
		s.TitleChanged = prevTitle != title
		s.PreambleChanged = prev[docVerRoot(prev)].Sha != cur[docVerRoot(cur)].Sha
	}
	st := docVerClassify(prev, cur)
	for _, n := range docVerWalk(cur) {
		switch st[n.ID] {
		case DocSecAdded:
			s.Added++
		case DocSecModified:
			s.Modified++
		case DocSecMovedAndModified:
			s.Modified++
			s.Moved++
		case DocSecMoved:
			s.Moved++
			continue
		default:
			continue
		}
		if len(s.SampleTitles) < 2 {
			s.SampleTitles = append(s.SampleTitles, docVerCut(n.Title, 60))
		}
	}
	for _, v := range st {
		if v == DocSecDeleted {
			s.Deleted++
		}
	}
	return s
}

func docVerCut(s string, n int) string {
	if utf8.RuneCountInString(s) <= n {
		return s
	}
	return string([]rune(s)[:n])
}

// --- reading -----------------------------------------------------------------

// DocVersionMeta is one version as the list and the compare show it. An
// open version past the idle gap reads IsOpen false with EffectiveClosedAt
// = LastEditAt: the next write seals it there.
type DocVersionMeta struct {
	VersionNo           int64
	Actor, Kind         string
	Label, LabelBy      string
	LabelAt             *time.Time
	StartedAt           time.Time
	LastEditAt          time.Time
	ClosedAt            *time.Time
	IsOpen              bool
	EffectiveClosedAt   *time.Time
	EditCount           int64
	StartDocRev         int64
	EndDocRev           int64
	DocTitle            string
	DocDescription      string
	Summary             json.RawMessage
	RestoredFromVersion int64  // 0 = not a restore
	RestoredItemID      string // "" = not a section restore
}

// docVerMetaCols are DocVersionMeta's columns; $2 is the idle gap in us.
const docVerMetaCols = `version_no, actor, kind, label, label_by, label_at, started_at, last_edit_at, closed_at,
	closed_at IS NULL AND now() - last_edit_at <= $2::bigint * interval '1 microsecond',
	edit_count, start_doc_rev, end_doc_rev, doc_title, doc_description, summary,
	coalesce(restored_from_version, 0), coalesce(restored_item_id::text, '')`

type docVerScanner interface{ Scan(dest ...any) error }

func scanDocVerMeta(r docVerScanner, extra ...any) (DocVersionMeta, error) {
	var m DocVersionMeta
	dst := []any{&m.VersionNo, &m.Actor, &m.Kind, &m.Label, &m.LabelBy, &m.LabelAt, &m.StartedAt, &m.LastEditAt,
		&m.ClosedAt, &m.IsOpen, &m.EditCount, &m.StartDocRev, &m.EndDocRev, &m.DocTitle, &m.DocDescription,
		&m.Summary, &m.RestoredFromVersion, &m.RestoredItemID}
	err := r.Scan(append(dst, extra...)...)
	switch {
	case m.ClosedAt != nil:
		m.EffectiveClosedAt = m.ClosedAt
	case !m.IsOpen:
		at := m.LastEditAt
		m.EffectiveClosedAt = &at
	}
	return m, err
}

// docVerToken is the head_token: "<doc.rev>:<latest version>:<its edit
// count>" (spec 205 5.4): a text edit moves the third part only.
func docVerToken(rev, no, edits int64) string { return fmt.Sprintf("%d:%d:%d", rev, no, edits) }

// docVerHead is the doc's rev and its head_token; 404 when the doc is gone.
func docVerHead(ctx context.Context, tx pgx.Tx, doc string) (int64, string, error) {
	var rev, no, edits int64
	err := tx.QueryRow(ctx, `SELECT d.rev, coalesce(v.version_no, 0), coalesce(v.edit_count, 0)
		FROM workspace_doc d LEFT JOIN LATERAL (SELECT version_no, edit_count FROM workspace_doc_version
			WHERE doc_id = d.id ORDER BY version_no DESC LIMIT 1) v ON true
		WHERE d.id = $1`, doc).Scan(&rev, &no, &edits)
	if errors.Is(err, pgx.ErrNoRows) {
		return 0, "", ErrDocNotFound
	}
	return rev, docVerToken(rev, no, edits), err
}

// DocVersionListReq is one page of a doc's versions, newest first: Limit
// 1..200 (0 = 50), Before a version_no (0 = from the newest), NamedOnly
// the "Named only" filter (Q2 A).
type DocVersionListReq struct {
	DocID     string
	Limit     int
	Before    int64
	NamedOnly bool
}

// DocVersionList is one page. HasBaseline is false while the doc has no
// version yet (a pre-existing doc never written since V2).
type DocVersionList struct {
	Rev         int64
	HeadToken   string
	Total       int64
	HasMore     bool
	HasBaseline bool
	Versions    []DocVersionMeta
}

// docVerLiveSummaryMax is the largest doc whose open version's summary is
// computed live on a list; a bigger one says {"live": true, "edit_count"}.
const docVerLiveSummaryMax = 2000

// DocVersionsList is one page of doc's versions (spec 205 6.1 GET versions).
func (s *Postgres) DocVersionsList(ctx context.Context, tenant string, q DocVersionListReq) (DocVersionList, error) {
	if !isUUID(q.DocID) {
		return DocVersionList{}, ErrDocNotFound
	}
	if q.Limit <= 0 {
		q.Limit = 50
	}
	q.Limit = min(q.Limit, 200)
	var out DocVersionList
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		var err error
		if out.Rev, out.HeadToken, err = docVerHead(ctx, tx, q.DocID); err != nil {
			return err
		}
		var all int64
		if err := tx.QueryRow(ctx, `SELECT count(*) FILTER (WHERE NOT $2 OR label <> ''), count(*)
			FROM workspace_doc_version WHERE doc_id = $1`, q.DocID, q.NamedOnly).Scan(&out.Total, &all); err != nil {
			return err
		}
		out.HasBaseline = all > 0
		if out.Versions, err = docVerPage(ctx, tx, q); err != nil {
			return err
		}
		if out.HasMore = len(out.Versions) > q.Limit; out.HasMore {
			out.Versions = out.Versions[:q.Limit]
		}
		return docVerLiveSummaries(ctx, tx, q.DocID, out.Versions)
	})
	return out, err
}

func docVerPage(ctx context.Context, tx pgx.Tx, q DocVersionListReq) ([]DocVersionMeta, error) {
	rows, err := tx.Query(ctx, `SELECT `+docVerMetaCols+` FROM workspace_doc_version
		WHERE doc_id = $1 AND ($3::bigint = 0 OR version_no < $3) AND (NOT $4 OR label <> '')
		ORDER BY version_no DESC LIMIT $5`, q.DocID, docVersionIdle(), q.Before, q.NamedOnly, q.Limit+1)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (DocVersionMeta, error) { return scanDocVerMeta(r) })
}

// docVerLiveSummaries fills the open version's summary (none is stored
// before its seal): live against the version before it, or the edit count
// on a doc over docVerLiveSummaryMax items.
func docVerLiveSummaries(ctx context.Context, tx pgx.Tx, doc string, vs []DocVersionMeta) error {
	for i := range vs {
		if vs[i].ClosedAt != nil {
			continue
		}
		var n int
		if err := tx.QueryRow(ctx, `SELECT count(*) FROM workspace_doc_item WHERE doc_id = $1`, doc).Scan(&n); err != nil {
			return err
		}
		var sum any = map[string]any{"live": true, "edit_count": vs[i].EditCount}
		if n <= docVerLiveSummaryMax {
			cur, err := docVerLiveNodes(ctx, tx, doc, nil, false)
			if err != nil {
				return err
			}
			if sum, err = docVerSummaryFor(ctx, tx, doc, vs[i].VersionNo, cur); err != nil {
				return err
			}
		}
		raw, err := json.Marshal(sum)
		if err != nil {
			return err
		}
		vs[i].Summary = raw
	}
	return nil
}

// docVerState is one version's items: from its tree, or live when open.
type docVerState struct {
	meta  DocVersionMeta
	live  bool
	nodes map[string]docVerNode
}

// docVerRow is version no's meta and tree (nil while open).
func docVerRow(ctx context.Context, tx pgx.Tx, doc string, no int64) (DocVersionMeta, []byte, error) {
	var tree []byte
	m, err := scanDocVerMeta(tx.QueryRow(ctx, `SELECT `+docVerMetaCols+`, tree FROM workspace_doc_version
		WHERE doc_id = $1 AND version_no = $3`, doc, docVersionIdle(), no), &tree)
	if errors.Is(err, pgx.ErrNoRows) {
		return m, nil, ErrDocVersionNotFound
	}
	return m, tree, err
}

// docVerLoad is version no's state. An open version (only ever the latest)
// is the live items and the live title, never a lagging copy.
func docVerLoad(ctx context.Context, tx pgx.Tx, doc string, no int64) (docVerState, error) {
	m, tree, err := docVerRow(ctx, tx, doc, no)
	if err != nil {
		return docVerState{}, err
	}
	st := docVerState{meta: m, live: tree == nil}
	if st.live {
		if err := tx.QueryRow(ctx, `SELECT `+docVerTitleSQL+`, d.description FROM workspace_doc d WHERE d.id = $1`, doc).
			Scan(&st.meta.DocTitle, &st.meta.DocDescription); err != nil {
			return st, err
		}
		st.nodes, err = docVerLiveNodes(ctx, tx, doc, nil, false)
		return st, err
	}
	if st.nodes, err = docVerParseTree(tree); err != nil {
		return st, err
	}
	return st, docVerFillSealed(ctx, tx, doc, st.nodes)
}

// docVerSnapWhere is the snapshot rows of doc $1 with shas $2 (the PK's
// tenant first, so the lookup is an index probe).
const docVerSnapWhere = `FROM workspace_doc_item_snap s
	WHERE s.tenant_id = (SELECT d.tenant_id FROM workspace_doc d WHERE d.id = $1) AND s.doc_id = $1
		AND s.content_sha = ANY($2::text[])`

// docVerFillSealed reads each sealed node's title, numbered and
// outline_author from its snapshot.
func docVerFillSealed(ctx context.Context, tx pgx.Tx, doc string, nodes map[string]docVerNode) error {
	rows, err := tx.Query(ctx, `SELECT s.content_sha, s.title, coalesce(s.attrs->>'numbered', '') <> 'false',
		CASE WHEN jsonb_typeof(s.attrs->'outline_author') = 'string' THEN s.attrs->>'outline_author' ELSE '' END
		`+docVerSnapWhere, doc, docVerShas(nodes, nil))
	if err != nil {
		return err
	}
	got := map[string]docVerNode{}
	var sha string
	var n docVerNode
	if _, err := pgx.ForEachRow(rows, []any{&sha, &n.Title, &n.Numbered, &n.Author}, func() error {
		got[sha] = n
		return nil
	}); err != nil {
		return err
	}
	for id, x := range nodes {
		g, ok := got[x.Sha]
		if !ok {
			return fmt.Errorf("doc %s: version item %s has no snapshot %s", doc, id, x.Sha)
		}
		x.Title, x.Numbered, x.Author = g.Title, g.Numbered, g.Author
		nodes[id] = x
	}
	return nil
}

// docVerShas is the shas of ids (nil = every node).
func docVerShas(nodes map[string]docVerNode, ids []string) []string {
	var out []string
	if ids == nil {
		for _, n := range nodes {
			out = append(out, n.Sha)
		}
		return out
	}
	for _, id := range ids {
		out = append(out, nodes[id].Sha)
	}
	return out
}

// DocVersionText is a section's content in one version.
type DocVersionText struct {
	Title string
	Body  string
	Attrs json.RawMessage
}

// docVerTexts reads the content of ids in st: from the snapshots, or the
// live items (the root's operational attrs stripped) when st is open.
func docVerTexts(ctx context.Context, tx pgx.Tx, doc string, st docVerState, ids []string) (map[string]DocVersionText, error) {
	out := map[string]DocVersionText{}
	if len(ids) == 0 {
		return out, nil
	}
	sql, args := `SELECT s.content_sha, s.title, s.body, s.attrs `+docVerSnapWhere, []any{doc, docVerShas(st.nodes, ids)}
	if st.live {
		sql, args = `SELECT i.id::text, i.title, i.body, CASE WHEN i.parent_id IS NULL THEN i.attrs - $3::text[] ELSE i.attrs END
			FROM workspace_doc_item i WHERE i.doc_id = $1 AND i.id = ANY($2::uuid[])`, []any{doc, ids, docOpRootAttrs()}
	}
	rows, err := tx.Query(ctx, sql, args...)
	if err != nil {
		return nil, err
	}
	byKey := map[string]DocVersionText{}
	var key string
	var t DocVersionText
	if _, err := pgx.ForEachRow(rows, []any{&key, &t.Title, &t.Body, &t.Attrs}, func() error {
		byKey[key] = DocVersionText{Title: t.Title, Body: t.Body, Attrs: append(json.RawMessage{}, t.Attrs...)}
		return nil
	}); err != nil {
		return nil, err
	}
	for _, id := range ids {
		key := st.nodes[id].Sha
		if st.live {
			key = id
		}
		out[id] = byKey[key]
	}
	return out, nil
}

// DocVersionView is one version's whole document (GET versions/{v}).
type DocVersionView struct {
	Meta           DocVersionMeta
	DocTitle       string
	DocDescription string
	Items          []DocItem // the hidden root first, in document order
}

// DocVersionGet reads version no of doc with every item and its outline.
func (s *Postgres) DocVersionGet(ctx context.Context, tenant, doc string, no int64) (DocVersionView, error) {
	if !isUUID(doc) {
		return DocVersionView{}, ErrDocNotFound
	}
	var v DocVersionView
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		st, err := docVerLoad(ctx, tx, doc, no)
		if err != nil {
			return err
		}
		v.Meta, v.DocTitle, v.DocDescription = st.meta, st.meta.DocTitle, st.meta.DocDescription
		placed := docVerWalk(st.nodes)
		ids := make([]string, len(placed))
		for i, p := range placed {
			ids[i] = p.ID
		}
		texts, err := docVerTexts(ctx, tx, doc, st, ids)
		for _, p := range placed {
			t := texts[p.ID]
			v.Items = append(v.Items, DocItem{ID: p.ID, ParentID: p.Parent, Ord: p.Ord, Outline: p.Outline,
				Depth: p.Depth, Title: t.Title, Body: t.Body, Attrs: t.Attrs})
		}
		return err
	})
	return v, err
}

// --- compare ------------------------------------------------------------------

// DocVersionCompareReq compares two versions; From > To is swapped, so Old
// is always the older (spec 205 D1). Unchanged true also returns the text
// of unchanged sections.
type DocVersionCompareReq struct {
	DocID     string
	From, To  int64
	Unchanged bool
}

// DocCompareSection is one section between the two versions. Old is nil
// for an added section, New for a deleted one; both are nil for an
// unchanged section unless the request asked for them.
type DocCompareSection struct {
	ItemID     string
	Status     string
	OldOutline string
	NewOutline string
	OldParent  string
	NewParent  string
	Title      string
	Old, New   *DocVersionText
}

// DocVersionComparison is GET versions/compare's answer.
type DocVersionComparison struct {
	HeadToken          string
	From, To           DocVersionMeta
	TitleOld, TitleNew string
	DescOld, DescNew   string
	PreambleChanged    bool
	PreambleOld        string
	PreambleNew        string
	Stats              map[string]int
	Sections           []DocCompareSection
}

// DocVersionCompare compares two versions section by section, aligned by
// item id, in the newer version's document order with each deleted section
// after its old predecessor. The head_token is read first, so a write that
// lands during the read makes a restore from this answer a 412.
func (s *Postgres) DocVersionCompare(ctx context.Context, tenant string, q DocVersionCompareReq) (DocVersionComparison, error) {
	if !isUUID(q.DocID) {
		return DocVersionComparison{}, ErrDocNotFound
	}
	if q.From == q.To || q.From < 1 || q.To < 1 {
		return DocVersionComparison{}, fmt.Errorf("%w: compare two different versions", ErrDocRefused)
	}
	if q.From > q.To {
		q.From, q.To = q.To, q.From
	}
	var out DocVersionComparison
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		var err error
		if _, out.HeadToken, err = docVerHead(ctx, tx, q.DocID); err != nil {
			return err
		}
		old, err := docVerLoad(ctx, tx, q.DocID, q.From)
		if err != nil {
			return err
		}
		cur, err := docVerLoad(ctx, tx, q.DocID, q.To)
		if err != nil {
			return err
		}
		out.From, out.To = old.meta, cur.meta
		out.TitleOld, out.TitleNew = old.meta.DocTitle, cur.meta.DocTitle
		out.DescOld, out.DescNew = old.meta.DocDescription, cur.meta.DocDescription
		return docVerCompareFill(ctx, tx, q, old, cur, &out)
	})
	return out, err
}

// docVerCompareFill classifies the sections and reads the texts they show.
func docVerCompareFill(ctx context.Context, tx pgx.Tx, q DocVersionCompareReq, old, cur docVerState, out *DocVersionComparison) error {
	st := docVerClassify(old.nodes, cur.nodes)
	po, pc := docVerWalk(old.nodes), docVerWalk(cur.nodes)
	oo, oc := docVerOutlines(po), docVerOutlines(pc)
	ro, rc := docVerRoot(old.nodes), docVerRoot(cur.nodes)
	needOld, needNew := []string{ro}, []string{rc}
	out.Stats = map[string]int{}
	for _, id := range docVerCompareOrder(po, pc, st) {
		sec := DocCompareSection{ItemID: id, Status: st[id], OldOutline: oo[id], NewOutline: oc[id],
			OldParent: old.nodes[id].Parent, NewParent: cur.nodes[id].Parent, Title: cur.nodes[id].Title}
		if sec.Status == DocSecDeleted {
			sec.Title = old.nodes[id].Title
		}
		out.Stats[sec.Status]++
		if sec.Status != DocSecUnchanged || q.Unchanged {
			if sec.Status != DocSecAdded {
				needOld = append(needOld, id)
			}
			if sec.Status != DocSecDeleted {
				needNew = append(needNew, id)
			}
		}
		out.Sections = append(out.Sections, sec)
	}
	to, err := docVerTexts(ctx, tx, q.DocID, old, needOld)
	if err != nil {
		return err
	}
	tn, err := docVerTexts(ctx, tx, q.DocID, cur, needNew)
	if err != nil {
		return err
	}
	out.PreambleChanged = old.nodes[ro].Sha != cur.nodes[rc].Sha
	out.PreambleOld, out.PreambleNew = to[ro].Body, tn[rc].Body
	for i, sec := range out.Sections {
		if t, ok := to[sec.ItemID]; ok {
			out.Sections[i].Old = &t
		}
		if t, ok := tn[sec.ItemID]; ok {
			out.Sections[i].New = &t
		}
	}
	return nil
}

func docVerOutlines(placed []docVerPlaced) map[string]string {
	out := make(map[string]string, len(placed))
	for _, p := range placed {
		out[p.ID] = p.Outline
	}
	return out
}

// docVerCompareOrder is the section ids: the newer version's document
// order, each deleted section right after the old section before it.
func docVerCompareOrder(old, cur []docVerPlaced, st map[string]string) []string {
	if len(cur) == 0 {
		return nil
	}
	after := map[string][]string{}
	anchor := cur[0].ID
	for _, p := range old {
		switch {
		case p.Parent == "":
		case st[p.ID] == DocSecDeleted:
			after[anchor] = append(after[anchor], p.ID)
		default:
			anchor = p.ID
		}
	}
	var out []string
	for i, p := range cur {
		if i > 0 {
			out = append(out, p.ID)
		}
		out = append(out, after[p.ID]...)
	}
	return out
}

// --- name ---------------------------------------------------------------------

// DocVersionLabelReq names version Version (Q2 A): Label up to 120
// characters, trimmed; "" clears it. Actor "" = the context's.
type DocVersionLabelReq struct {
	DocID   string
	Version int64
	Label   string
	Actor   string
}

// DocVersionLabelResult is the version's name after the write.
type DocVersionLabelResult struct {
	VersionNo int64
	Label     string
	LabelBy   string
	LabelAt   *time.Time
	ClosedAt  *time.Time
}

// DocVersionLabelMax is a version name's limit, in characters.
const DocVersionLabelMax = 120

// DocVersionSetLabel sets, renames or clears a version's name, stamping
// label_by and label_at on every write. Naming the open version seals it
// (spec 205 3.1) under the text edit's lock order; a sealed version takes
// lock 205 only.
func (s *Postgres) DocVersionSetLabel(ctx context.Context, tenant string, q DocVersionLabelReq) (DocVersionLabelResult, error) {
	if !isUUID(q.DocID) {
		return DocVersionLabelResult{}, ErrDocNotFound
	}
	label := strings.TrimSpace(q.Label)
	if utf8.RuneCountInString(label) > DocVersionLabelMax {
		return DocVersionLabelResult{}, fmt.Errorf("%w: a version name is at most %d characters", ErrDocRefused, DocVersionLabelMax)
	}
	lab := docVerLabel{text: label, by: docVersionActor(ctx, q.Actor)}
	var res DocVersionLabelResult
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		if err := docVerLabelTx(ctx, tx, q.DocID, q.Version, lab); err != nil {
			return err
		}
		return tx.QueryRow(ctx, `SELECT version_no, label, label_by, label_at, closed_at FROM workspace_doc_version
			WHERE doc_id = $1 AND version_no = $2`, q.DocID, q.Version).
			Scan(&res.VersionNo, &res.Label, &res.LabelBy, &res.LabelAt, &res.ClosedAt)
	})
	return res, err
}

func docVerLabelTx(ctx context.Context, tx pgx.Tx, doc string, no int64, lab docVerLabel) error {
	closed, err := docVerClosed(ctx, tx, doc, no)
	if err != nil {
		return err
	}
	if !closed {
		if err := wsDocAdvisory(ctx, tx, doc, true); err != nil {
			return err
		}
		if err := docVerKeyShare(ctx, tx, doc); err != nil {
			return err
		}
	}
	if err := docVerLock(ctx, tx, doc); err != nil {
		return err
	}
	if closed, err = docVerClosed(ctx, tx, doc, no); err != nil {
		return err
	}
	if !closed && lab.text != "" {
		return docVerSealTx(ctx, tx, doc, docVerSeal{no: no, trigger: "label", label: &lab})
	}
	_, err = tx.Exec(ctx, `UPDATE workspace_doc_version SET label = $3, label_by = $4, label_at = now()
		WHERE doc_id = $1 AND version_no = $2`, doc, no, lab.text, lab.by)
	return err
}

func docVerClosed(ctx context.Context, tx pgx.Tx, doc string, no int64) (bool, error) {
	var closed bool
	err := tx.QueryRow(ctx, `SELECT closed_at IS NOT NULL FROM workspace_doc_version WHERE doc_id = $1 AND version_no = $2`,
		doc, no).Scan(&closed)
	if errors.Is(err, pgx.ErrNoRows) {
		return false, ErrDocVersionNotFound
	}
	return closed, err
}

// --- restore ------------------------------------------------------------------

// The two restore scopes (spec 205 5.2, 5.3).
const (
	DocRestoreDoc     = "doc"
	DocRestoreSection = "section"
)

// DocVersionRestoreReq restores the document (Scope doc) or one section
// (Scope section, ItemID) to version Version. HeadToken is the token the
// caller read; HeadToken "" with Rev 0 is the explicit no-precondition,
// Rev alone checks the doc rev only. MaxItems > 0 refuses a version with
// more items (413). Actor "" = the context's.
type DocVersionRestoreReq struct {
	DocID     string
	Version   int64
	Scope     string
	ItemID    string
	Rev       int64
	HeadToken string
	Actor     string
	MaxItems  int
}

// DocVersionRestoreResult is a committed restore: the doc rev and the
// sealed version it made, and where a deleted section went back when its
// parent is gone (ReattachedUnder, "" = its own parent).
type DocVersionRestoreResult struct {
	Rev                 int64
	VersionNo           int64
	HeadToken           string
	RestoredFromVersion int64
	Scope               string
	ItemID              string
	ReattachedUnder     string
}

// DocVersionRestore restores to a version, never rewriting history: under
// lock 113 exclusive, the doc row FOR UPDATE and lock 205 it checks the
// head_token, seals the open session, writes the items, bumps the doc rev
// and appends a sealed restore version. restricted_to_human, namespace_id
// and the root's operational attrs keep their live values.
func (s *Postgres) DocVersionRestore(ctx context.Context, tenant string, q DocVersionRestoreReq) (DocVersionRestoreResult, error) {
	switch {
	case !isUUID(q.DocID):
		return DocVersionRestoreResult{}, ErrDocNotFound
	case q.Scope == DocRestoreSection && !isUUID(q.ItemID):
		return DocVersionRestoreResult{}, ErrDocItemNotInVersion
	case q.Scope != DocRestoreDoc && q.Scope != DocRestoreSection:
		return DocVersionRestoreResult{}, fmt.Errorf("%w: restore scope %q", ErrDocRefused, q.Scope)
	}
	actor := docVersionActor(ctx, q.Actor)
	var res DocVersionRestoreResult
	err := s.inDoc(ctx, tenant, q.DocID, func(d *wsDocTx) (err error) {
		res, err = d.restore(ctx, q, actor)
		return err
	})
	return res, err
}

func (d *wsDocTx) restore(ctx context.Context, q DocVersionRestoreReq, actor string) (DocVersionRestoreResult, error) {
	if err := d.lock(ctx, 0); err != nil {
		return DocVersionRestoreResult{}, err
	}
	l, err := d.restoreStart(ctx, q)
	if err != nil {
		return DocVersionRestoreResult{}, err
	}
	v, err := docVerLoad(ctx, d.tx, d.doc, q.Version)
	if err != nil {
		return DocVersionRestoreResult{}, err
	}
	if q.MaxItems > 0 && len(v.nodes)-1 > q.MaxItems {
		return DocVersionRestoreResult{}, ErrDocTooLarge
	}
	pre := d.rev
	res := DocVersionRestoreResult{RestoredFromVersion: q.Version, Scope: q.Scope, ItemID: q.ItemID, VersionNo: l.no + 1}
	op := map[string]any{"kind": "restore_" + q.Scope, "from_version": q.Version}
	if q.Scope == DocRestoreDoc {
		res.ItemID = ""
		op["items"], err = d.restoreDoc(ctx, v)
	} else {
		op["item"] = q.ItemID
		res.ReattachedUnder, err = d.restoreSection(ctx, v, q.ItemID)
	}
	if err != nil {
		return DocVersionRestoreResult{}, err
	}
	if res.Rev, err = d.bump(ctx, actor, op); err != nil {
		return DocVersionRestoreResult{}, err
	}
	n := docVerNew{no: res.VersionNo, actor: actor, kind: "restore_" + q.Scope, startRev: pre, editCount: 1,
		restoredFrom: q.Version, restoredItem: res.ItemID}
	if err := docVerInsert(ctx, d.tx, d.doc, n); err != nil {
		return DocVersionRestoreResult{}, err
	}
	res.HeadToken = docVerToken(res.Rev, res.VersionNo, 1)
	return res, docVerSealTx(ctx, d.tx, d.doc, docVerSeal{no: res.VersionNo, trigger: "restore"})
}

// restoreStart takes lock 205, checks the precondition and that the
// version exists, and seals the open session from the pre-restore items.
func (d *wsDocTx) restoreStart(ctx context.Context, q DocVersionRestoreReq) (docVerLatestRow, error) {
	if err := docVerLock(ctx, d.tx, d.doc); err != nil {
		return docVerLatestRow{}, err
	}
	l, ok, err := docVerLatest(ctx, d.tx, d.doc)
	if err != nil {
		return l, err
	}
	if err := docVerPrecondition(d.rev, l, q); err != nil {
		return l, err
	}
	if !ok || q.Version < 1 || q.Version > l.no {
		return l, ErrDocVersionNotFound
	}
	if l.open {
		err = docVerSealTx(ctx, d.tx, d.doc, docVerSeal{no: l.no, trigger: "restore"})
	}
	return l, err
}

// docVerPrecondition is the spec 205 5.4 check: 412 when the doc rev or
// the latest version and its edit count moved since the caller read them.
func docVerPrecondition(rev int64, l docVerLatestRow, q DocVersionRestoreReq) error {
	if q.Rev != 0 && q.Rev != rev {
		return ErrDocStale
	}
	if q.HeadToken == "" {
		return nil
	}
	live, got := docVerToken(rev, l.no, l.editCount), q.HeadToken
	if wsDocVersionPlant.noEditCount {
		live, _, _ = strings.Cut(live, ":")
		got, _, _ = strings.Cut(got, ":")
	}
	if got != live {
		return ErrDocStale
	}
	return nil
}

// liveIDs is the live items: every id, and the root's.
func (d *wsDocTx) liveIDs(ctx context.Context) (map[string]bool, string, error) {
	rows, err := d.tx.Query(ctx, `SELECT id::text, parent_id IS NULL FROM workspace_doc_item WHERE doc_id = $1`, d.doc)
	if err != nil {
		return nil, "", err
	}
	live, root := map[string]bool{}, ""
	var id string
	var isRoot bool
	_, err = pgx.ForEachRow(rows, []any{&id, &isRoot}, func() error {
		live[id] = true
		if isRoot {
			root = id
		}
		return nil
	})
	return live, root, err
}

// restoreDoc is spec 205 5.2: the kept items parked under the root, the
// items V lacks deleted, the items only V has inserted with their own ids,
// then every V item (the root included) written to V's place and content,
// and the doc's title and description. It returns V's section count.
func (d *wsDocTx) restoreDoc(ctx context.Context, v docVerState) (int, error) {
	live, root, err := d.liveIDs(ctx)
	if err != nil {
		return 0, err
	}
	var keep, add []docVerNode
	var keepIDs, drop []string
	for id, n := range v.nodes {
		if n.Parent == "" {
			n.ID, n.Parent = root, ""
			keep = append(keep, n)
			continue
		}
		if live[id] {
			keep, keepIDs = append(keep, n), append(keepIDs, id)
		} else {
			add = append(add, n)
		}
	}
	for id := range live {
		if _, ok := v.nodes[id]; !ok && id != root {
			drop = append(drop, id)
		}
	}
	if err := d.deferSiblingOrd(ctx); err != nil {
		return 0, err
	}
	if err := d.restoreClear(ctx, root, keepIDs, drop); err != nil {
		return 0, err
	}
	if err := d.insertItems(ctx, add); err != nil {
		return 0, err
	}
	if err := d.writeItems(ctx, keep, true); err != nil {
		return 0, err
	}
	_, err = d.tx.Exec(ctx, `UPDATE workspace_doc SET title = $2, description = $3 WHERE id = $1`,
		d.doc, v.meta.DocTitle, v.meta.DocDescription)
	return len(v.nodes) - 1, err
}

// restoreClear parks the kept items under the root, so no survivor points
// at an item about to go, then deletes the items V does not hold.
func (d *wsDocTx) restoreClear(ctx context.Context, root string, keep, drop []string) error {
	if !wsDocVersionPlant.restoreNoPark {
		if _, err := d.tx.Exec(ctx, `UPDATE workspace_doc_item SET parent_id = $2
			WHERE doc_id = $1 AND parent_id IS NOT NULL AND id = ANY($3::uuid[])`, d.doc, root, keep); err != nil {
			return err
		}
	}
	_, err := d.tx.Exec(ctx, `DELETE FROM workspace_doc_item WHERE doc_id = $1 AND id = ANY($2::uuid[])`, d.doc, drop)
	return err
}

// docVerCols is nodes as the four unnest arrays (id, parent, ord, sha);
// pgx range-checks each ord into the int[] parameter.
func docVerCols(nodes []docVerNode) (ids, parents []string, ords []int, shas []string) {
	for _, n := range nodes {
		ids, parents = append(ids, n.ID), append(parents, n.Parent)
		ords, shas = append(ords, n.Ord), append(shas, n.Sha)
	}
	return ids, parents, ords, shas
}

// insertItems inserts nodes with their own ids and their snapshots' content
// (one statement: a parent inserted in it satisfies the FK at its end).
func (d *wsDocTx) insertItems(ctx context.Context, nodes []docVerNode) error {
	if len(nodes) == 0 {
		return nil
	}
	ids, parents, ords, shas := docVerCols(nodes)
	tag, err := d.tx.Exec(ctx, `INSERT INTO workspace_doc_item (id, tenant_id, doc_id, parent_id, ord, title, body, attrs)
		SELECT t.id::uuid, d.tenant_id, d.id, nullif(t.parent, '')::uuid, t.ord, s.title, s.body, s.attrs
		FROM unnest($2::text[], $3::text[], $4::int[], $5::text[]) AS t(id, parent, ord, sha)
		JOIN workspace_doc d ON d.id = $1
		JOIN workspace_doc_item_snap s ON s.tenant_id = d.tenant_id AND s.doc_id = d.id AND s.content_sha = t.sha`,
		d.doc, ids, parents, ords, shas)
	if err == nil && tag.RowsAffected() != int64(len(nodes)) {
		err = fmt.Errorf("doc %s: restore inserted %d of %d items (a snapshot is missing)", d.doc, tag.RowsAffected(), len(nodes))
	}
	return err
}

// writeItems writes each live node's content from its snapshot, and with
// place its parent and ord too. The root keeps its live operational attrs.
// An item's rev moves only when its content changed.
func (d *wsDocTx) writeItems(ctx context.Context, nodes []docVerNode, place bool) error {
	ids, parents, ords, shas := docVerCols(nodes)
	tag, err := d.tx.Exec(ctx, `WITH ops AS (SELECT coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) AS a
			FROM workspace_doc_item r CROSS JOIN LATERAL jsonb_each(r.attrs) e
			WHERE r.doc_id = $1 AND r.parent_id IS NULL AND e.key = ANY($7::text[])),
		n AS (SELECT t.id::uuid AS id, nullif(t.parent, '')::uuid AS parent, t.ord, s.title, s.body,
			CASE WHEN t.parent = '' THEN (s.attrs - $7::text[]) || ops.a ELSE s.attrs END AS attrs
			FROM unnest($2::text[], $3::text[], $4::int[], $5::text[]) AS t(id, parent, ord, sha)
			JOIN workspace_doc_item_snap s ON s.tenant_id = (SELECT d.tenant_id FROM workspace_doc d WHERE d.id = $1)
				AND s.doc_id = $1 AND s.content_sha = t.sha
			CROSS JOIN ops)
		UPDATE workspace_doc_item i SET
			parent_id = CASE WHEN $6 THEN n.parent ELSE i.parent_id END,
			ord = CASE WHEN $6 THEN n.ord ELSE i.ord END,
			title = n.title, body = n.body, attrs = n.attrs,
			rev = i.rev + CASE WHEN (i.title, i.body, i.attrs) IS DISTINCT FROM (n.title, n.body, n.attrs) THEN 1 ELSE 0 END,
			updated_at = CASE WHEN (i.title, i.body, i.attrs) IS DISTINCT FROM (n.title, n.body, n.attrs) THEN now() ELSE i.updated_at END
		FROM n WHERE i.doc_id = $1 AND i.id = n.id`, d.doc, ids, parents, ords, shas, place, docOpRootAttrs())
	if err == nil && tag.RowsAffected() != int64(len(nodes)) {
		err = fmt.Errorf("doc %s: restore wrote %d of %d items (a snapshot is missing)", d.doc, tag.RowsAffected(), len(nodes))
	}
	return err
}

// restoreSection is spec 205 5.3: the preamble or a live section gets V's
// content in its live place; a deleted section comes back with its own id
// and its deleted descendants, under V's parent when it lives, else under
// the nearest living ancestor (returned), else the root.
func (d *wsDocTx) restoreSection(ctx context.Context, v docVerState, item string) (string, error) {
	n, ok := v.nodes[item]
	if !ok {
		return "", ErrDocItemNotInVersion
	}
	live, root, err := d.liveIDs(ctx)
	if err != nil {
		return "", err
	}
	if live[item] {
		return "", d.writeItems(ctx, []docVerNode{n}, false)
	}
	parent, direct := docVerPlace(v.nodes, live, n, root)
	last, err := d.maxOrd(ctx, parent)
	if err != nil {
		return "", err
	}
	ord := last + 1
	if direct && n.Ord <= last {
		ord = n.Ord
		if err := d.shift(ctx, parent, ord, wsOrdTop, 1, ""); err != nil {
			return "", err
		}
	}
	sub := docVerAbsent(v.nodes, live, n)
	sub[0].Parent, sub[0].Ord = parent, ord
	if err := d.insertItems(ctx, sub); err != nil || direct {
		return "", err
	}
	return parent, nil
}

// docVerPlace is where a deleted section n goes back: its V parent when it
// lives (direct), else the nearest living ancestor in V, else the root.
func docVerPlace(nodes map[string]docVerNode, live map[string]bool, n docVerNode, root string) (string, bool) {
	direct := true
	for p := n.Parent; p != ""; p = nodes[p].Parent {
		if live[p] {
			return p, direct
		}
		direct = false
	}
	return root, false
}

// docVerAbsent is top and its V descendants that are not live (a live one,
// moved elsewhere, is not duplicated, nor anything under it), parents
// first, each sibling list renumbered 1..k in V's order.
func docVerAbsent(nodes map[string]docVerNode, live map[string]bool, top docVerNode) []docVerNode {
	kids := docVerKids(nodes)
	out := []docVerNode{top}
	for i := 0; i < len(out); i++ {
		k := 0
		for _, c := range kids[out[i].ID] {
			if live[c.ID] {
				continue
			}
			k++
			c.Ord = k
			out = append(out, c)
		}
	}
	return out
}
