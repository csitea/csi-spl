package hub

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Labels on topics and messages (spec 187 section 4.3.1 and 9.1.5, decision
// D19, row S11, SPL-7443; the store is store/object_labels.go, rdb 0361).
// A topic or a message carries labels of the workspace's one catalogue, the
// issue labels, so a label means the same on all three.
//
//	PUT    /v1/topics/{task_id}/labels/{label_id}
//	DELETE /v1/topics/{task_id}/labels/{label_id}
//	PUT    /v1/messages/{msg_id}/labels/{label_id}
//	DELETE /v1/messages/{msg_id}/labels/{label_id}
//
// In order: a member session, billing, a demo visitor never (403), the
// issues.edit permit (the permission that edits an issue's labels, rdb
// 0223), then the object's read door (404 as for a missing id, never 403),
// then the store: 204 on success, 400 bad_label for a label not in the
// catalogue or the 21st on one object. A PUT of a label the object carries
// and a DELETE of one it does not carry are 204 too (idempotent).

func (s *Server) routeObjectLabels(mux *http.ServeMux) {
	mux.HandleFunc("PUT /v1/topics/{task_id}/labels/{label_id}", s.handleTopicLabel)
	mux.HandleFunc("DELETE /v1/topics/{task_id}/labels/{label_id}", s.handleTopicLabel)
	mux.HandleFunc("OPTIONS /v1/topics/{task_id}/labels/{label_id}", s.topicPreflight)
	mux.HandleFunc("PUT /v1/messages/{msg_id}/labels/{label_id}", s.handleMessageLabel)
	mux.HandleFunc("DELETE /v1/messages/{msg_id}/labels/{label_id}", s.handleMessageLabel)
	mux.HandleFunc("OPTIONS /v1/messages/{msg_id}/labels/{label_id}", s.reactionPreflight)
}

// objLabelReq is one resolved label call: who asks and what.
type objLabelReq struct {
	tenant, hum, from string
	id, label         string
	add               bool
	now               time.Time
}

func (s *Server) handleTopicLabel(w http.ResponseWriter, r *http.Request) {
	q, ok := s.labelCaller(w, r)
	if !ok {
		return
	}
	q.id = strings.ToLower(r.PathValue("task_id"))
	may, found, err := false, false, error(nil)
	if uuidRe.MatchString(q.id) {
		may, found, err = s.canReadTopic(r.Context(), q.tenant, q.id, q.hum)
	}
	switch {
	case err != nil:
		s.o.Log.Error().Err(err).Str("task", q.id).Msg("topic label door")
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return
	case !found || !may:
		writeErr(w, http.StatusNotFound, "not_found", "no such topic")
		return
	}
	s.storeObjectLabel(w, r, q, "topic")
}

func (s *Server) handleMessageLabel(w http.ResponseWriter, r *http.Request) {
	q, ok := s.labelCaller(w, r)
	if !ok {
		return
	}
	q.id = strings.ToLower(r.PathValue("msg_id"))
	if !uuidRe.MatchString(q.id) {
		writeErr(w, http.StatusNotFound, "not_found", "no such message")
		return
	}
	if _, ok := s.reactionTarget(w, r, q.tenant, q.id, q.now); !ok { // GetEditable, then the message door
		return
	}
	s.storeObjectLabel(w, r, q, "message")
}

// labelCaller is who may change a label: the member session, billing, not a
// demo visitor, then issues.edit. false has answered.
func (s *Server) labelCaller(w http.ResponseWriter, r *http.Request) (objLabelReq, bool) {
	s.allowOrigin(w, r)
	q := objLabelReq{add: r.Method == http.MethodPut, now: s.o.Now()}
	t, hum, ok := s.humanTenant(w, r)
	if !ok {
		return q, false
	}
	from, ok := s.editorID(r, t.ID)
	if !ok || hum == "" {
		writeForbidden(w, rbac.IssuesEdit, "changing a label needs a signed-in member session")
		return q, false
	}
	if !billing.AllowsWrite(t.BillingStatus) {
		writeUnpaid(w)
		return q, false
	}
	if s.isDemoVisitor(r.Context(), t.ID, hum) {
		writeErr(w, http.StatusForbidden, "demo_read_only", "a demo visit reads labels but does not change them")
		return q, false
	}
	q.tenant, q.hum, q.from = t.ID, hum, from
	q.label = strings.ToLower(r.PathValue("label_id"))
	return q, s.permit(w, r, t.ID, hum, rbac.IssuesEdit)
}

// storeObjectLabel makes the change on kind ("topic" or "message") and
// answers 204, 400 bad_label or 404.
func (s *Server) storeObjectLabel(w http.ResponseWriter, r *http.Request, q objLabelReq, kind string) {
	ls, ok := s.o.Store.(store.ObjectLabelStore)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "labels not stored")
		return
	}
	err := objectLabelWrite(r.Context(), ls, kind, q)
	switch {
	case errors.Is(err, store.ErrBadLabel):
		writeErr(w, http.StatusBadRequest, "bad_label", "the label is not in this workspace's label list, or the "+kind+" has 20 labels")
		return
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "not_found", "no such "+kind)
		return
	case err != nil:
		s.o.Log.Error().Err(err).Str(kind, q.id).Msg("object label store")
		writeErr(w, http.StatusInternalServerError, "internal", "label not stored")
		return
	}
	s.o.Log.Info().Str("tenant", q.tenant).Str(kind, q.id).Str("label", q.label).Bool("add", q.add).Str("by", q.from).Msg("object label")
	w.WriteHeader(http.StatusNoContent)
}

// objectLabelWrite is the one store call of a label change on kind.
func objectLabelWrite(ctx context.Context, ls store.ObjectLabelStore, kind string, q objLabelReq) error {
	switch {
	case kind == "topic" && q.add:
		return ls.AddTopicLabel(ctx, q.tenant, q.id, q.label, q.from, q.now)
	case kind == "topic":
		return ls.RemoveTopicLabel(ctx, q.tenant, q.id, q.label)
	case q.add:
		return ls.AddMessageLabel(ctx, q.tenant, q.id, q.label, q.from, q.now)
	}
	return ls.RemoveMessageLabel(ctx, q.tenant, q.id, q.label)
}

// taskObjectLabel is the `label` fixed action on a topic or a message (spec
// 187 4.3, plan 2.4 N4 d): the routes' store write under the run owner's
// issues.edit. The objects come from the owner's own search, so the read
// door is already passed. A label the object carries is left as it is.
func taskObjectLabel(ctx context.Context, s *Server, rc taskRunCtx, o *taskObject) error {
	if !s.taskMayEditIssue(ctx, rc) {
		return errTaskNotAllowed
	}
	ls, ok := s.o.Store.(store.ObjectLabelStore)
	if !ok {
		return errors.New("labels_not_stored")
	}
	err := objectLabelWrite(ctx, ls, o.Kind, objLabelReq{tenant: rc.tenant, from: rc.actor.id, id: o.ID,
		label: rc.t.Action.Label, add: true, now: rc.now})
	if errors.Is(err, store.ErrBadLabel) {
		return errors.New("bad_label")
	}
	return err
}
