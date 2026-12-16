package store

import (
	"context"
	"errors"
	"fmt"

	"github.com/jackc/pgx/v5"
)

// The structural ops of spec 113 section 3.3 and the text edit. Each public op
// is one transaction; its wsDocTx method is the nested form a multi-op caller
// (T005's import) runs on a doc lock it already holds.

// DocItemAdd adds one item next to r.Anchor (sibling | parent | child).
func (s *Postgres) DocItemAdd(ctx context.Context, tenant string, r DocItemAddReq) (DocOpResult, error) {
	var res DocOpResult
	err := s.inDoc(ctx, tenant, r.DocID, func(d *wsDocTx) (err error) {
		res, err = d.add(ctx, r)
		return err
	})
	return res, err
}

// DocItemMove moves r.ItemID and its subtree under r.Parent at r.Ord.
func (s *Postgres) DocItemMove(ctx context.Context, tenant string, r DocItemMoveReq) (DocOpResult, error) {
	var res DocOpResult
	err := s.inDoc(ctx, tenant, r.DocID, func(d *wsDocTx) (err error) {
		res, err = d.move(ctx, r)
		return err
	})
	return res, err
}

// DocItemDeleteSubtree deletes item and everything under it; never the root.
func (s *Postgres) DocItemDeleteSubtree(ctx context.Context, tenant, doc string, rev int64, item, actor string) (DocOpResult, error) {
	var res DocOpResult
	err := s.inDoc(ctx, tenant, doc, func(d *wsDocTx) (err error) {
		res, err = d.deleteSubtree(ctx, rev, item, actor)
		return err
	})
	return res, err
}

// add: lock, anchor position, the new slot, the shift, the insert, the bump.
func (d *wsDocTx) add(ctx context.Context, r DocItemAddReq) (DocOpResult, error) {
	if err := docAttrsCheck(r.Attrs); err != nil {
		return DocOpResult{}, err
	}
	if err := d.lock(ctx, r.Rev); err != nil {
		return DocOpResult{}, err
	}
	parent, ord, err := d.addSlot(ctx, r)
	if err != nil {
		return DocOpResult{}, err
	}
	plan, err := d.verPrepare(ctx, r.Actor)
	if err != nil {
		return DocOpResult{}, err
	}
	if r.Where == DocParent {
		err = d.deferSiblingOrd(ctx)
	} else {
		err = d.shift(ctx, parent, ord, wsOrdTop, 1, "")
	}
	if err != nil {
		return DocOpResult{}, err
	}
	var id string
	err = d.tx.QueryRow(ctx, `INSERT INTO workspace_doc_item (tenant_id, doc_id, parent_id, ord, title, body, attrs)
		SELECT tenant_id, id, $2, $3, $4, $5, coalesce(nullif($6, '')::jsonb, '{}') FROM workspace_doc WHERE id = $1 RETURNING id::text`,
		d.doc, parent, ord, r.Title, r.Body, r.Attrs).Scan(&id)
	if errors.Is(err, pgx.ErrNoRows) {
		return DocOpResult{}, ErrDocNotFound
	}
	if err != nil {
		return DocOpResult{}, err
	}
	if r.Where == DocParent {
		if _, err = d.tx.Exec(ctx, `UPDATE workspace_doc_item SET parent_id = $3, ord = 1
			WHERE doc_id = $1 AND id = $2`, d.doc, r.Anchor, id); err != nil {
			return DocOpResult{}, err
		}
	}
	rev, err := d.bump(ctx, r.Actor, map[string]any{"kind": "add", "where": string(r.Where),
		"item": id, "anchor": r.Anchor, "to_parent": parent, "to_ord": ord})
	rev, err = d.verDone(ctx, plan, rev, err)
	return DocOpResult{Rev: rev, ItemID: id}, err
}

// addSlot is the new item's parent and ord, read after the lock.
func (d *wsDocTx) addSlot(ctx context.Context, r DocItemAddReq) (string, int, error) {
	ap, ao, err := d.pos(ctx, r.Anchor)
	if err != nil {
		return "", 0, err
	}
	switch r.Where {
	case DocChild:
		last, err := d.maxOrd(ctx, r.Anchor)
		if err != nil {
			return "", 0, err
		}
		return r.Anchor, clampOrd(r.Ord, last+1), nil
	case DocSibling, DocParent:
		if ap == "" {
			return "", 0, fmt.Errorf("%w: the root has no %s", ErrDocRefused, r.Where)
		}
		if r.Where == DocSibling {
			return ap, ao + 1, nil
		}
		return ap, ao, nil
	}
	return "", 0, fmt.Errorf("%w: add where %q", ErrDocRefused, r.Where)
}

// clampOrd is ord within 1..top; 0 or out of range is top (append).
func clampOrd(ord, top int) int {
	if ord < 1 || ord > top {
		return top
	}
	return ord
}

// move: refusals first (the root, a target in its own subtree, I3), then the
// old gap closed and the new one opened under the deferred overlap key.
func (d *wsDocTx) move(ctx context.Context, r DocItemMoveReq) (DocOpResult, error) {
	var early movePlan
	if wsDocPlant.positionsBeforeLock {
		early, _ = d.planMove(ctx, r)
	}
	if err := d.lock(ctx, r.Rev); err != nil {
		return DocOpResult{}, err
	}
	p, err := d.planMove(ctx, r)
	if err != nil {
		return DocOpResult{}, err
	}
	if wsDocPlant.positionsBeforeLock && early.fromParent != "" {
		p = early
	}
	plan, err := d.verPrepare(ctx, r.Actor)
	if err != nil {
		return DocOpResult{}, err
	}
	if err := d.deferSiblingOrd(ctx); err != nil {
		return DocOpResult{}, err
	}
	if err := d.moveShifts(ctx, p, r); err != nil {
		return DocOpResult{}, err
	}
	if _, err := d.tx.Exec(ctx, `UPDATE workspace_doc_item SET parent_id = $3, ord = $4
		WHERE doc_id = $1 AND id = $2`, d.doc, r.ItemID, r.Parent, p.toOrd); err != nil {
		return DocOpResult{}, err
	}
	rev, err := d.bump(ctx, r.Actor, map[string]any{"kind": "move", "item": r.ItemID,
		"from_parent": p.fromParent, "from_ord": p.fromOrd, "to_parent": r.Parent, "to_ord": p.toOrd})
	rev, err = d.verDone(ctx, plan, rev, err)
	return DocOpResult{Rev: rev, ItemID: r.ItemID}, err
}

// moveShifts makes room: across parents, the old gap closed and a new one
// opened; within one parent, only the run between the two positions shifts.
func (d *wsDocTx) moveShifts(ctx context.Context, p movePlan, r DocItemMoveReq) error {
	switch {
	case p.fromParent != r.Parent:
		if err := d.shift(ctx, p.fromParent, p.fromOrd+1, wsOrdTop, -1, r.ItemID); err != nil {
			return err
		}
		return d.shift(ctx, r.Parent, p.toOrd, wsOrdTop, 1, r.ItemID)
	case p.toOrd < p.fromOrd:
		return d.shift(ctx, r.Parent, p.toOrd, p.fromOrd-1, 1, r.ItemID)
	case p.toOrd > p.fromOrd:
		return d.shift(ctx, r.Parent, p.fromOrd+1, p.toOrd, -1, r.ItemID)
	}
	return nil
}

type movePlan struct {
	fromParent string
	fromOrd    int
	toOrd      int
}

// planMove reads the positions a move needs and refuses what it must.
func (d *wsDocTx) planMove(ctx context.Context, r DocItemMoveReq) (movePlan, error) {
	fromParent, fromOrd, err := d.pos(ctx, r.ItemID)
	if err != nil {
		return movePlan{}, err
	}
	if fromParent == "" {
		return movePlan{}, fmt.Errorf("%w: the root does not move", ErrDocRefused)
	}
	if _, _, err := d.pos(ctx, r.Parent); err != nil {
		return movePlan{}, err
	}
	var inside bool
	if err := d.tx.QueryRow(ctx, `WITH RECURSIVE up AS (
			SELECT id, parent_id, 0 AS n FROM workspace_doc_item WHERE doc_id = $1 AND id = $2
			UNION ALL
			SELECT p.id, p.parent_id, up.n + 1 FROM workspace_doc_item p JOIN up ON p.id = up.parent_id
			WHERE p.doc_id = $1 AND up.n < 100000)
		SELECT EXISTS (SELECT 1 FROM up WHERE id = $3)`, d.doc, r.Parent, r.ItemID).Scan(&inside); err != nil {
		return movePlan{}, err
	}
	if inside {
		return movePlan{}, fmt.Errorf("%w: a move into its own subtree", ErrDocRefused)
	}
	last, err := d.maxOrd(ctx, r.Parent)
	if err != nil {
		return movePlan{}, err
	}
	if r.Parent == fromParent {
		last-- // the item leaves this list before it re-enters it
	}
	return movePlan{fromParent: fromParent, fromOrd: fromOrd, toOrd: clampOrd(r.Ord, last+1)}, nil
}

// deleteSubtree deletes item's subtree in one statement, then closes its gap.
func (d *wsDocTx) deleteSubtree(ctx context.Context, rev int64, item, actor string) (DocOpResult, error) {
	if err := d.lock(ctx, rev); err != nil {
		return DocOpResult{}, err
	}
	parent, ord, err := d.pos(ctx, item)
	if err != nil {
		return DocOpResult{}, err
	}
	if parent == "" {
		return DocOpResult{}, fmt.Errorf("%w: the root is not deleted", ErrDocRefused)
	}
	plan, err := d.verPrepare(ctx, actor)
	if err != nil {
		return DocOpResult{}, err
	}
	tag, err := d.tx.Exec(ctx, `WITH RECURSIVE sub AS (
			SELECT id, 0 AS n FROM workspace_doc_item WHERE doc_id = $1 AND id = $2
			UNION ALL
			SELECT c.id, sub.n + 1 FROM workspace_doc_item c JOIN sub ON c.parent_id = sub.id
			WHERE c.doc_id = $1 AND sub.n < 100000)
		DELETE FROM workspace_doc_item WHERE doc_id = $1 AND id IN (SELECT id FROM sub)`, d.doc, item)
	if err != nil {
		return DocOpResult{}, err
	}
	if !wsDocPlant.skipGapClose {
		if err := d.shift(ctx, parent, ord+1, wsOrdTop, -1, ""); err != nil {
			return DocOpResult{}, err
		}
	}
	rev, err = d.bump(ctx, actor, map[string]any{"kind": "delete", "item": item,
		"from_parent": parent, "from_ord": ord, "items": tag.RowsAffected()})
	rev, err = d.verDone(ctx, plan, rev, err)
	return DocOpResult{Rev: rev, ItemID: item}, err
}

// docFieldSQL is the text-edit allow-list: one fixed statement per column,
// never a column name from the caller in the SQL (spec 3.6 D7). Each returns
// the new rev, the item's old content (a version seal in this edit records
// the doc as it was before it, spec 205 2.4) and exempt: a root write that
// changed only docOperationalRootAttrs ($5), which opens no version.
var docFieldSQL = map[string]string{
	"title": docFieldUpdate(`title = $3`),
	"body":  docFieldUpdate(`body = $3`),
	"attrs": docFieldUpdate(`attrs = $3::jsonb`),
}

func docFieldUpdate(set string) string {
	return `UPDATE workspace_doc_item n SET ` + set + `, rev = n.rev + 1, updated_at = now()
		FROM workspace_doc_item o
		WHERE n.doc_id = $1 AND n.id = $2 AND n.rev = $4 AND o.id = n.id
		RETURNING n.rev, o.title, o.body, o.attrs, o.updated_at,
			n.parent_id IS NULL AND n.title = o.title AND n.body = o.body
				AND (n.attrs - $5::text[]) = (o.attrs - $5::text[])`
}

// DocItemUpdateField is a text edit: one allow-listed column, WHERE id AND
// rev, the item's rev bumped. It changes no structure, so it takes the doc
// lock shared (wsDocAdvisory), not exclusive: text edits never wait for each
// other, but each waits for a structural op and the lock order is the doc
// lock, then the item (spec 3.3). Without it an edit's new index entry in
// sibling_ord waited for a move's uncommitted row with the same key while the
// move waited for the edited row: a deadlock (CI 38013321963). Then the doc
// row FOR KEY SHARE, before the item: the version it records (spec 205 3.1,
// DocActorOf -> HumanOf -> "hub") inserts under the doc FK, and a DELETE of
// the doc outside the doc lock must find the row taken first (spec 205 3.3).
// 0 rows is 404 when the item is gone and 412 when only its rev differs. It
// returns the item's new rev.
func (s *Postgres) DocItemUpdateField(ctx context.Context, tenant, doc, item, field, value string, rev int64) (int64, error) {
	sql, ok := docFieldSQL[field]
	if !ok {
		return 0, fmt.Errorf("%w: field %q is not editable", ErrDocRefused, field)
	}
	if field == "attrs" {
		if value == "" {
			return 0, fmt.Errorf("%w: attrs is not a JSON object", ErrDocRefused)
		}
		if err := docAttrsCheck(value); err != nil {
			return 0, err
		}
	}
	if !isUUID(doc) || !isUUID(item) {
		return 0, ErrDocItemNotFound
	}
	var next int64
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		if err := editDocLock(ctx, tx, doc); err != nil {
			return err
		}
		if err := docVerKeyShare(ctx, tx, doc); err != nil {
			return err
		}
		ov := docSnapOverride{id: item}
		var exempt bool
		err := tx.QueryRow(ctx, sql, doc, item, value, rev, docOpRootAttrs()).
			Scan(&next, &ov.title, &ov.body, &ov.attrs, &ov.updatedAt, &exempt)
		if errors.Is(err, pgx.ErrNoRows) {
			return docEditMiss(ctx, tx, doc, item)
		}
		if err != nil || exempt || wsDocVersionPlant.noRecordEdit {
			return err
		}
		return docVerRecordEdit(ctx, tx, doc, docVersionActor(ctx, ""), &ov)
	})
	return next, err
}

// docEditMiss is a text edit's 0 rows: 412 when the item is there (its rev
// moved), else 404.
func docEditMiss(ctx context.Context, tx pgx.Tx, doc, item string) error {
	var there bool
	if err := tx.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM workspace_doc_item
		WHERE doc_id = $1 AND id = $2)`, doc, item).Scan(&there); err != nil {
		return err
	}
	if there {
		return ErrDocStale
	}
	return ErrDocItemNotFound
}

// editDocLock is a text edit's doc lock: shared; the doc row FOR KEY SHARE
// under the rowLocks control, none under editNoDocLock.
func editDocLock(ctx context.Context, tx pgx.Tx, doc string) error {
	switch {
	case wsDocPlant.editNoDocLock:
		return nil
	case wsDocPlant.rowLocks:
		_, err := tx.Exec(ctx, `SELECT 1 FROM workspace_doc WHERE id = $1 FOR KEY SHARE`, doc)
		return err
	}
	return wsDocAdvisory(ctx, tx, doc, true)
}
