package store

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"

	"github.com/csitea/csi-spl/spool-hub-api/internal/i18n"
)

// Spec 202 row L1 (SPL-8868): Qto documents in several languages, on rdb
// 0410. A translation is its own workspace_doc, with its own items, rev, lock
// and rev log, linked to its source by one workspace_doc_translation row per
// (source, language). The hub (row L2) builds its routes on these calls;
// nothing here reads a request.
//
// What the database holds, so a store bug cannot break it: both doc columns
// carry the tenant (composite FKs, a tenant-a row cannot name tenant b's
// document), a translation is never a source and a source never a
// translation (trigger _no_chain), the translation's document goes with its
// row (trigger _drop_doc, so deleting the source deletes its translations),
// and tenants.doc_locales holds only the 19 codes (CHECK). What the store
// adds: the language is not the source's own and is turned on for the
// workspace, publish needs a check of the current text, confirm needs a
// person.
//
// Lock order of DocTranslationCreate: the source's lock 113 shared ->
// source doc FOR KEY SHARE, the text edit's order (workspace_docs.go), so
// the copy sees one structure: a structural op of the source waits for it.

// The translation errors, for the hub's answers (spec 202 section 4.2).
var (
	ErrDocTranslationNotFound = fmt.Errorf("%w: workspace doc translation", ErrNotFound)
	// ErrDocTranslationExists: the source already has one in that language (409 translation_exists).
	ErrDocTranslationExists = fmt.Errorf("%w: translation exists", ErrConflict)
	// ErrDocTranslationLocale: a code outside the 19, or the source's own language (400 bad_locale).
	ErrDocTranslationLocale = errors.New("bad locale")
	// ErrDocLocaleNotOn: a code the workspace did not turn on (400 locale_not_on).
	ErrDocLocaleNotOn = errors.New("locale not on")
	// ErrDocTranslationChain: the source is itself a translation (trigger _no_chain).
	ErrDocTranslationChain = errors.New("translation of a translation")
	// ErrDocTranslationCheckStale: publish without a check of the current text (409 check_stale).
	ErrDocTranslationCheckStale = fmt.Errorf("%w: check stale", ErrConflict)
	// ErrDocTranslationNeedsHuman: a confirm with no person on ctx (403 confirm_needs_human).
	ErrDocTranslationNeedsHuman = fmt.Errorf("%w: confirm needs a person", ErrNoPerson)
	// ErrDocTranslationField: made_by, state or a check field out of range (400).
	ErrDocTranslationField = errors.New("bad translation field")
)

// DocTranslation is one rdb 0410 row.
type DocTranslation struct {
	TenantID      string     `json:"-"`
	SourceDocID   string     `json:"source_doc_id"`
	Lang          string     `json:"lang"`
	DocID         string     `json:"doc_id"`
	SourceRev     int64      `json:"source_rev"`
	SourceItemRev int64      `json:"source_item_rev"`
	MadeBy        string     `json:"made_by"`
	State         string     `json:"state"`
	CheckRun      string     `json:"check_run"`
	CheckRev      int64      `json:"check_rev"`
	CheckItemRev  int64      `json:"check_item_rev"`
	ConfirmedBy   string     `json:"confirmed_by"`
	ConfirmedAt   *time.Time `json:"confirmed_at,omitempty"`
	CreatedAt     time.Time  `json:"created_at"`
	UpdatedAt     time.Time  `json:"updated_at"`
}

// DocTranslationNew is one translation to create. DefaultLang is the hub's
// default locale (cnf env.i18n.default_locale), "" = i18n.DefaultLocale: the
// source's language is workspace_doc.lang, else tenants.default_locale, else
// it (spec 202 section 2).
type DocTranslationNew struct {
	Source, Lang, MadeBy, Actor, DefaultLang string
}

// docTranslationCols is the read list of every call, in scanDocTranslation's order.
const docTranslationCols = `tenant_id, source_doc_id::text, lang, doc_id::text, source_rev, source_item_rev,
	made_by, state, check_run, check_rev, check_item_rev, confirmed_by, confirmed_at, created_at, updated_at`

func scanDocTranslation(row pgx.Row) (DocTranslation, error) {
	var t DocTranslation
	err := row.Scan(&t.TenantID, &t.SourceDocID, &t.Lang, &t.DocID, &t.SourceRev, &t.SourceItemRev,
		&t.MadeBy, &t.State, &t.CheckRun, &t.CheckRev, &t.CheckItemRev, &t.ConfirmedBy, &t.ConfirmedAt,
		&t.CreatedAt, &t.UpdatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return DocTranslation{}, ErrDocTranslationNotFound
	}
	return t, err
}

var docTranslationMadeBy = map[string]bool{"gct": true, "agent": true, "human": true}

// docItemRevSumSQL is the sum of document d's item revs: what source_item_rev
// and check_item_rev hold (SPL-7156). A text edit raises only its own item's
// rev, so the highest one misses an edit of any other item. The sum can fall
// or stay only when an item goes, and every op that adds, moves, deletes or
// restores items raises d.rev, which is always compared with it.
const docItemRevSumSQL = `(SELECT COALESCE(sum(i.rev), 0)::bigint FROM workspace_doc_item i WHERE i.doc_id = d.id)`

// docTranslationSource is what a create reads of the source, under its lock.
type docTranslationSource struct {
	lang         string
	locales      []string
	rev, itemRev int64
}

// DocTranslationCreate makes the translation of n.Source into n.Lang (spec
// 202 section 4.2, POST): a new document with no tree node (section 3.1 rule
// 1), the source's title, namespace and restricted_to_human, a copy of the
// source's item structure with empty text, each item's attrs.translation_of
// set to the source item it renders (rule 5; the root's operational attrs
// are not copied), state draft. It records the source revs it was made from.
func (s *Postgres) DocTranslationCreate(ctx context.Context, tenant string, n DocTranslationNew) (DocTranslation, error) {
	if !docTranslationMadeBy[n.MadeBy] {
		return DocTranslation{}, ErrDocTranslationField
	}
	if !i18n.IsSupported(n.Lang) {
		return DocTranslation{}, ErrDocTranslationLocale
	}
	if !isUUID(n.Source) {
		return DocTranslation{}, ErrDocNotFound
	}
	var out DocTranslation
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		src, err := docTranslationReadSource(ctx, tx, n)
		if err != nil {
			return err
		}
		if n.Lang == src.lang {
			return ErrDocTranslationLocale
		}
		if !docLocaleOn(src.locales, n.Lang) {
			return ErrDocLocaleNotOn
		}
		doc, err := docTranslationCopy(ctx, tx, tenant, n)
		if err != nil {
			return err
		}
		out, err = scanDocTranslation(tx.QueryRow(ctx, `INSERT INTO workspace_doc_translation
			(tenant_id, source_doc_id, lang, doc_id, source_rev, source_item_rev, made_by)
			VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING `+docTranslationCols,
			tenant, n.Source, n.Lang, doc, src.rev, src.itemRev, n.MadeBy))
		return err
	})
	return out, docTranslationErr(err)
}

// docTranslationReadSource takes the source's lock 113 shared and its row
// FOR KEY SHARE, and reads its language, the workspace's turned-on languages
// and the source revs. ErrDocNotFound when the source is gone, another
// tenant's or locked to another human (RLS reads 0 rows).
func docTranslationReadSource(ctx context.Context, tx pgx.Tx, n DocTranslationNew) (docTranslationSource, error) {
	if err := wsDocAdvisory(ctx, tx, n.Source, true); err != nil {
		return docTranslationSource{}, err
	}
	def := n.DefaultLang
	if def == "" {
		def = i18n.DefaultLocale
	}
	var src docTranslationSource
	err := tx.QueryRow(ctx, `SELECT COALESCE(d.lang, t.default_locale, $2), t.doc_locales, d.rev,
			`+docItemRevSumSQL+`
		FROM workspace_doc d JOIN tenants t ON t.tenant_id = d.tenant_id
		WHERE d.id = $1 FOR KEY SHARE OF d`, n.Source, def).
		Scan(&src.lang, &src.locales, &src.rev, &src.itemRev)
	if errors.Is(err, pgx.ErrNoRows) {
		return docTranslationSource{}, ErrDocNotFound
	}
	return src, err
}

// docTranslationCopy inserts the translation's document and its items and
// opens its first rev and version, as docCreateTx does, minus the node.
// Two statements, not one CTE: the items' human_lock reads the document
// (docCreateTx says why). The items go in one statement, so each parent_id
// FK is checked once every row is in.
func docTranslationCopy(ctx context.Context, tx pgx.Tx, tenant string, n DocTranslationNew) (string, error) {
	var doc string
	err := tx.QueryRow(ctx, `INSERT INTO workspace_doc (tenant_id, namespace_id, title, description, rev, created_by, restricted_to_human)
		SELECT tenant_id, namespace_id, title, '', 0, $2, restricted_to_human FROM workspace_doc WHERE id = $1
		RETURNING id::text`, n.Source, n.Actor).Scan(&doc)
	if err != nil {
		return "", err
	}
	_, err = tx.Exec(ctx, `WITH src AS (
			SELECT id, parent_id, ord, attrs FROM workspace_doc_item WHERE doc_id = $1),
		m AS (SELECT id, gen_random_uuid() AS nid FROM src)
		INSERT INTO workspace_doc_item (id, tenant_id, doc_id, parent_id, ord, attrs)
		SELECT m.nid, $3, $2, pm.nid, s.ord,
			(s.attrs - $4::text[]) || jsonb_build_object('translation_of', s.id::text)
		FROM src s JOIN m ON m.id = s.id LEFT JOIN m pm ON pm.id = s.parent_id`,
		n.Source, doc, tenant, docOperationalRootAttrs)
	if err != nil {
		return "", err
	}
	d := &wsDocTx{tx: tx, doc: doc, locked: true}
	if _, err := d.bump(ctx, n.Actor, map[string]any{"kind": "translation_create", "source": n.Source, "lang": n.Lang}); err != nil {
		return "", err
	}
	return doc, docVerOpenCreate(ctx, tx, doc, n.Actor)
}

func docLocaleOn(locales []string, lang string) bool {
	for _, l := range locales {
		if l == lang {
			return true
		}
	}
	return false
}

// docTranslationErr maps the database's refusals to the store's errors.
func docTranslationErr(err error) error {
	var pe *pgconn.PgError
	if !errors.As(err, &pe) {
		return err
	}
	switch {
	case pe.Code == "23505" && pe.ConstraintName == "workspace_doc_translation_pk":
		return ErrDocTranslationExists
	case pe.Code == "23514" && strings.HasPrefix(pe.Message, "workspace_doc_translation_no_chain:"):
		return ErrDocTranslationChain
	case pe.Code == "23514":
		return fmt.Errorf("%w: %s", ErrDocTranslationField, pe.ConstraintName)
	}
	return err
}

// DocTranslations lists the translations of source, by language (spec 202
// section 4.2, GET .../translations). Every state: the hub filters what a
// reader may see (section 6.2).
func (s *Postgres) DocTranslations(ctx context.Context, tenant, source string) ([]DocTranslation, error) {
	if !isUUID(source) {
		return nil, nil
	}
	var out []DocTranslation
	err := s.queryTenant(ctx, tenant, `SELECT `+docTranslationCols+` FROM workspace_doc_translation
		WHERE source_doc_id = $1 ORDER BY lang`, []any{source}, func(rows pgx.Rows) error {
		t, err := scanDocTranslation(rows)
		out = append(out, t)
		return err
	})
	return out, err
}

// DocTranslationGet is the translation of source into lang.
func (s *Postgres) DocTranslationGet(ctx context.Context, tenant, source, lang string) (DocTranslation, error) {
	if !isUUID(source) {
		return DocTranslation{}, ErrDocTranslationNotFound
	}
	var out DocTranslation
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) (err error) {
		out, err = scanDocTranslation(tx.QueryRow(ctx, `SELECT `+docTranslationCols+` FROM workspace_doc_translation
			WHERE source_doc_id = $1 AND lang = $2`, source, lang))
		return err
	})
	return out, err
}

// DocTranslationByDoc is the row whose translation document is doc:
// ErrDocTranslationNotFound when doc is no translation (a source, or gone).
// The hub uses it to send a translation id to its source (section 4.1).
func (s *Postgres) DocTranslationByDoc(ctx context.Context, tenant, doc string) (DocTranslation, error) {
	if !isUUID(doc) {
		return DocTranslation{}, ErrDocTranslationNotFound
	}
	var out DocTranslation
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) (err error) {
		out, err = scanDocTranslation(tx.QueryRow(ctx, `SELECT `+docTranslationCols+` FROM workspace_doc_translation
			WHERE doc_id = $1`, doc))
		return err
	})
	return out, err
}

// docTranslationUpdate runs one UPDATE of the (source, lang) row in tenant's
// scope after pre (nil = none) read the row FOR UPDATE, and returns the row.
func (s *Postgres) docTranslationUpdate(ctx context.Context, tenant, source, lang string,
	pre func(pgx.Tx) error, set string, args ...any) (DocTranslation, error) {
	if !isUUID(source) {
		return DocTranslation{}, ErrDocTranslationNotFound
	}
	var out DocTranslation
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) (err error) {
		if pre != nil {
			if err := pre(tx); err != nil {
				return err
			}
		}
		out, err = scanDocTranslation(tx.QueryRow(ctx, `UPDATE workspace_doc_translation SET `+set+`, updated_at = now()
			WHERE source_doc_id = $1 AND lang = $2 RETURNING `+docTranslationCols, append([]any{source, lang}, args...)...))
		return err
	})
	return out, docTranslationErr(err)
}

// DocTranslationSetState publishes (published) or unpublishes (draft) the
// translation (section 6.2). Publish is ErrDocTranslationCheckStale unless a
// check ran and read the translation as it is now: check_rev equal to its
// doc rev and check_item_rev to the sum of its item revs (Q3 = E).
func (s *Postgres) DocTranslationSetState(ctx context.Context, tenant, source, lang, state string) (DocTranslation, error) {
	if state != "draft" && state != "published" {
		return DocTranslation{}, ErrDocTranslationField
	}
	pre := func(tx pgx.Tx) error {
		if state != "published" {
			return nil
		}
		var fresh bool
		err := tx.QueryRow(ctx, `SELECT t.check_run <> '' AND t.check_rev = d.rev
				AND t.check_item_rev = `+docItemRevSumSQL+`
			FROM workspace_doc_translation t JOIN workspace_doc d ON d.id = t.doc_id
			WHERE t.source_doc_id = $1 AND t.lang = $2 FOR UPDATE OF t`, source, lang).Scan(&fresh)
		switch {
		case errors.Is(err, pgx.ErrNoRows):
			return ErrDocTranslationNotFound
		case err != nil:
			return err
		case !fresh:
			return ErrDocTranslationCheckStale
		}
		return nil
	}
	return s.docTranslationUpdate(ctx, tenant, source, lang, pre, `state = $3`, state)
}

// DocTranslationRecordCheck records a passed GCT check (section 6.2, row
// T2): its run id and the translation's doc rev and sum of item revs it read.
func (s *Postgres) DocTranslationRecordCheck(ctx context.Context, tenant, source, lang, run string, rev, itemRev int64) (DocTranslation, error) {
	run = strings.TrimSpace(run)
	if run == "" || len(run) > 200 || rev < 0 || itemRev < 0 {
		return DocTranslation{}, ErrDocTranslationField
	}
	return s.docTranslationUpdate(ctx, tenant, source, lang, nil,
		`check_run = $3, check_rev = $4, check_item_rev = $5`, run, rev, itemRev)
}

// DocTranslationConfirm sets (on) the person who confirmed the translation,
// HumanOf(ctx), or clears it (off: a machine pass changed its text, section
// 6.2). on needs a person: ErrDocTranslationNeedsHuman for an agent token or
// an act-as clone, which the hub never marks with WithHuman.
func (s *Postgres) DocTranslationConfirm(ctx context.Context, tenant, source, lang string, on bool) (DocTranslation, error) {
	if !on {
		return s.docTranslationUpdate(ctx, tenant, source, lang, nil, `confirmed_by = '', confirmed_at = NULL`)
	}
	hum := HumanOf(ctx)
	if hum == "" {
		return DocTranslation{}, ErrDocTranslationNeedsHuman
	}
	return s.docTranslationUpdate(ctx, tenant, source, lang, nil, `confirmed_by = $3, confirmed_at = now()`, hum)
}

// DocTranslationDelete deletes the translation of source into lang, its row
// and its document (rdb 0410 trigger _drop_doc).
func (s *Postgres) DocTranslationDelete(ctx context.Context, tenant, source, lang string) error {
	if !isUUID(source) {
		return ErrDocTranslationNotFound
	}
	return s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		tag, err := tx.Exec(ctx, `DELETE FROM workspace_doc_translation WHERE source_doc_id = $1 AND lang = $2`, source, lang)
		if err != nil {
			return err
		}
		if tag.RowsAffected() != 1 {
			return ErrDocTranslationNotFound
		}
		return nil
	})
}

// DocLocales is the workspace's turned-on document languages,
// tenants.doc_locales (spec 202 Q1 = B): the hub refuses a translation in
// any other (400 locale_not_on). Empty = none turned on.
func (s *Postgres) DocLocales(ctx context.Context, tenant string) ([]string, error) {
	var out []string
	err := s.queryRowTenant(ctx, tenant, `SELECT doc_locales FROM tenants WHERE tenant_id = $1`, []any{tenant}, &out)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrNotFound
	}
	return out, err
}
