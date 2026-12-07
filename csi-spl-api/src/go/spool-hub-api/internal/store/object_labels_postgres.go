package store

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"
)

// Postgres side of object_labels.go (rdb 0361, spec 187 row S11). Every read
// and write runs in the workspace's own scope (rdb 0361's tenant_scope
// policy); the change_stamp trigger moves the tenant's stamp on a change.

// AddTopicLabel implements ObjectLabelStore.
func (s *Postgres) AddTopicLabel(ctx context.Context, tenant, taskID, labelID, by string, at time.Time) error {
	return s.addObjectLabel(ctx, topicLabelKind, tenant, taskID, labelID, by, at)
}

// RemoveTopicLabel implements ObjectLabelStore.
func (s *Postgres) RemoveTopicLabel(ctx context.Context, tenant, taskID, labelID string) error {
	return s.removeObjectLabel(ctx, topicLabelKind, tenant, taskID, labelID)
}

// TopicLabels implements ObjectLabelStore.
func (s *Postgres) TopicLabels(ctx context.Context, tenant string, taskIDs []string) (map[string][]string, error) {
	return s.objectLabels(ctx, topicLabelKind, tenant, taskIDs)
}

// AddMessageLabel implements ObjectLabelStore.
func (s *Postgres) AddMessageLabel(ctx context.Context, tenant, msgID, labelID, by string, at time.Time) error {
	return s.addObjectLabel(ctx, messageLabelKind, tenant, msgID, labelID, by, at)
}

// RemoveMessageLabel implements ObjectLabelStore.
func (s *Postgres) RemoveMessageLabel(ctx context.Context, tenant, msgID, labelID string) error {
	return s.removeObjectLabel(ctx, messageLabelKind, tenant, msgID, labelID)
}

// MessageLabels implements ObjectLabelStore.
func (s *Postgres) MessageLabels(ctx context.Context, tenant string, msgIDs []string) (map[string][]string, error) {
	return s.objectLabels(ctx, messageLabelKind, tenant, msgIDs)
}

// addObjectLabel is one transaction: a lock per object, so two adds at once
// cannot both pass the cap, then the catalogue, the cap and the insert. A
// missing message is the foreign key's 23503 (ErrNotFound); the label's is
// read first, so it is ErrBadLabel.
func (s *Postgres) addObjectLabel(ctx context.Context, k objLabelKind, tenant, id, labelID, by string, at time.Time) error {
	key, label, err := checkObjectLabel(tenant, id, labelID)
	if err != nil {
		return err
	}
	return s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtextextended($1, 187))`, k.table+":"+tenant+":"+key); err != nil {
			return err
		}
		var known, has bool
		var n int
		err := tx.QueryRow(ctx, `SELECT
				EXISTS (SELECT 1 FROM issue_labels WHERE tenant_id = $1 AND label_id = $3),
				EXISTS (SELECT 1 FROM `+k.table+` WHERE tenant_id = $1 AND `+k.col+` = $2::uuid AND label_id = $3),
				(SELECT count(*)::int FROM `+k.table+` WHERE tenant_id = $1 AND `+k.col+` = $2::uuid)`,
			tenant, key, label).Scan(&known, &has, &n)
		switch {
		case err != nil:
			return err
		case !known:
			return ErrBadLabel
		case has:
			return nil
		case n >= ObjectLabelsMax:
			return ErrBadLabel
		}
		_, err = tx.Exec(ctx, `INSERT INTO `+k.table+` (tenant_id, `+k.col+`, label_id, set_by, set_at)
			VALUES ($1, $2::uuid, $3, $4, $5) ON CONFLICT DO NOTHING`, tenant, key, label, by, at.UTC())
		return mapFK(err)
	})
}

func (s *Postgres) removeObjectLabel(ctx context.Context, k objLabelKind, tenant, id, labelID string) error {
	key, label, err := checkObjectLabel(tenant, id, labelID)
	if err != nil {
		return err
	}
	_, err = s.execTenant(ctx, tenant, `DELETE FROM `+k.table+` WHERE tenant_id = $1 AND `+k.col+` = $2::uuid AND label_id = $3`,
		tenant, key, label)
	return err
}

// objectLabels is one probe of the primary key for the asked ids, none when
// no asked id is a uuid.
func (s *Postgres) objectLabels(ctx context.Context, k objLabelKind, tenant string, ids []string) (map[string][]string, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	keys := objectLabelKeys(ids)
	stored := map[string][]string{}
	if len(keys) == 0 {
		return map[string][]string{}, nil
	}
	err := s.queryTenant(ctx, tenant, `SELECT `+k.col+`::text, label_id FROM `+k.table+`
		WHERE tenant_id = $1 AND `+k.col+` = ANY ($2::uuid[])`, []any{tenant, keys},
		func(r pgx.Rows) error {
			var key, l string
			err := r.Scan(&key, &l)
			stored[key] = append(stored[key], l)
			return err
		})
	if err != nil {
		return nil, err
	}
	return foldObjectLabels(ids, stored), nil
}

// A channel move (spec 169) carries a moved topic's and message's labels:
// the labels they carry are created in <DST>'s catalogue first (rdb 0361's
// foreign key; <SRC>'s catalogue is kept), then the rows go as every other
// moved table's (spec 187 4.3.1). The delete is the default one.
func init() {
	mvParts["topic_labels"] = mvPart{copy: mvCopyObjectLabels}
	mvParts["message_labels"] = mvPart{copy: mvCopyObjectLabels}
}

func mvCopyObjectLabels(m *pgMove, t MoveTable) error {
	if err := m.copyObjectLabelCatalogue(); err != nil {
		return err
	}
	return m.copyDefault(t)
}

// copyObjectLabelCatalogue creates in <DST> each label a topic or message of
// the set carries that <DST>'s catalogue lacks, with its name and colour, as
// copyIssueLabels does for a moved issue. A move and a copy both call it.
func (m *pgMove) copyObjectLabelCatalogue() error {
	_, err := m.exec(`INSERT INTO issue_labels (tenant_id, label_id, name, color, created_by, created_at)
		SELECT $2, label_id, name, color, created_by, created_at FROM issue_labels
		WHERE tenant_id = $1 AND label_id IN (
			SELECT label_id FROM topic_labels WHERE tenant_id = $1 AND task_id = ANY($3::uuid[])
			UNION SELECT label_id FROM message_labels WHERE tenant_id = $1 AND msg_id = ANY($4::uuid[]))
		ON CONFLICT DO NOTHING`, m.req.Src, m.req.Dst, mpNonNil(m.b.Tasks), mpNonNil(m.b.Msgs))
	return err
}
