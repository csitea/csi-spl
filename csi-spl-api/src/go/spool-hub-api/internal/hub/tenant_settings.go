package hub

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/auth"
	"github.com/csitea/csi-spl/spool-hub-api/internal/i18n"
	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The Tenant settings area (SPL-1037, specs/046): General (display name,
// default locale), the fallback responder list (SPL-997), every channel of
// the tenant with its no-fallback flag and an admin archive, and the member
// edits the Users page lacked (name, locale, suspension). Every route checks
// its permission per request (046 §3); the WUI hiding the entry is
// convenience only.

func (s *Server) tenantSettingsStore(w http.ResponseWriter) (store.TenantSettings, store.Fallbacks, bool) {
	ts, ok1 := s.o.Store.(store.TenantSettings)
	fb, ok2 := s.o.Store.(store.Fallbacks)
	if !ok1 || !ok2 {
		writeErr(w, http.StatusNotImplemented, "unsupported", "this hub's store keeps no tenant settings")
		return nil, nil, false
	}
	return ts, fb, true
}

type agentSplitJSON struct {
	Claude  int `json:"claude"`
	Grok    int `json:"grok"`
	Agy     int `json:"agy"`
	Qwen    int `json:"qwen"`
	Mistral int `json:"mistral"`
	Codex   int `json:"codex"`
}

func agentSplitJSONFrom(a store.AgentSplit) agentSplitJSON {
	return agentSplitJSON{Claude: a.Claude, Grok: a.Grok, Agy: a.Agy, Qwen: a.Qwen, Mistral: a.Mistral, Codex: a.Codex}
}

type tenantSettingsBody struct {
	TenantID      string `json:"tenant_id"`
	DisplayName   string `json:"display_name"`
	DefaultLocale string `json:"default_locale"`
	// TopicArchivePolicy is "Who can archive topics" (CLE-77819): the value in
	// force (everyone | admins | starter), never "".
	TopicArchivePolicy string   `json:"topic_archive_policy"`
	Responders         []string `json:"responders"`
	MaxResponders      int      `json:"max_responders"`
	// IssuePrefix is the key prefix of the tenant's issues (W16, spec 047);
	// "" when this hub's store keeps no issues.
	IssuePrefix string `json:"issue_prefix"`
	// AgentSplit is the vendor guideline (rdb 0109). The hub does not enforce it.
	AgentSplit agentSplitJSON `json:"agent_split"`
	// DocLocales is the document languages turned on (spec 202 S1); [] = none.
	DocLocales []string `json:"doc_locales"`
	// Settings is every registered generic setting (rdb 0136, spec 098) with
	// the value in force: the stored one, else the registered default.
	Settings map[string]any `json:"settings"`
	// AgentModels is the workspace's model per vendor and task kind (spec
	// 184 H1, rdb 0309); [] = none set, the cnf env.box.agent_model applies.
	AgentModels []agentModelJSON `json:"agent_models"`
}

func (s *Server) writeTenantSettings(w http.ResponseWriter, r *http.Request, t store.Tenant, ts store.TenantSettings, fb store.Fallbacks) {
	cfg, err := ts.TenantConfig(r.Context(), t.ID)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "tenant settings unavailable")
		return
	}
	resp, err := fb.TenantResponders(r.Context(), t.ID)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "tenant settings unavailable")
		return
	}
	if resp == nil {
		resp = []string{}
	}
	var prefix string
	if is, ok := s.o.Store.(store.Issues); ok {
		if prefix, err = is.IssuePrefix(r.Context(), t.ID); err != nil {
			writeErr(w, http.StatusInternalServerError, "internal", "tenant settings unavailable")
			return
		}
	}
	docs := cfg.DocLocales
	if docs == nil {
		docs = []string{}
	}
	models, err := s.agentModelsOf(r.Context(), t.ID)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "tenant settings unavailable")
		return
	}
	writeJSON(w, http.StatusOK, tenantSettingsBody{TenantID: t.ID, DisplayName: cfg.DisplayName,
		DefaultLocale: cfg.DefaultLocale, TopicArchivePolicy: store.EffectiveArchivePolicy(cfg.TopicArchivePolicy),
		Responders: resp, MaxResponders: store.MaxResponders, IssuePrefix: prefix,
		AgentSplit: agentSplitJSONFrom(cfg.AgentSplit), DocLocales: docs, Settings: cfg.Settings.Effective(), AgentModels: models})
}

// GET /v1/tenant/settings
func (s *Server) handleTenantSettings(w http.ResponseWriter, r *http.Request) {
	t, _, _, _, ok := s.membersActor(w, r, rbac.TenantSettings)
	if !ok {
		return
	}
	ts, fb, ok := s.tenantSettingsStore(w)
	if !ok {
		return
	}
	s.writeTenantSettings(w, r, t, ts, fb)
}

// tenantSettingsPatchBody is PATCH /v1/tenant/settings; every field optional.
type tenantSettingsPatchBody struct {
	DisplayName        *string          `json:"display_name"`
	DefaultLocale      *string          `json:"default_locale"`
	TopicArchivePolicy *string          `json:"topic_archive_policy"`
	Responders         *[]string        `json:"responders"`
	IssuePrefix        *string          `json:"issue_prefix"`
	AgentSplit         *agentSplitPatch `json:"agent_split"`
	// DocLocales replaces the document languages turned on; [] turns all off.
	DocLocales *[]string `json:"doc_locales"`
	// Settings: {"<key>": <value> | null}; null resets a key to its default.
	Settings map[string]json.RawMessage `json:"settings"`
	// AgentModels: {"<vendor>": {"<kind>|*": "<model>" | "" | null}} (agent_model.go).
	AgentModels map[string]map[string]*string `json:"agent_models"`
}

// PATCH /v1/tenant/settings {display_name?, default_locale?, responders?, issue_prefix?, agent_split?, doc_locales?, settings?, agent_models?}
func (s *Server) handlePatchTenantSettings(w http.ResponseWriter, r *http.Request) {
	t, a, _, _, ok := s.membersActor(w, r, rbac.TenantSettings)
	if !ok {
		return
	}
	ts, fb, ok := s.tenantSettingsStore(w)
	if !ok {
		return
	}
	var body tenantSettingsPatchBody
	if !decodeMembers(w, r, &body) {
		return
	}
	kv, ok := settingsPatch(w, body.Settings)
	if !ok || kv != nil && !s.taskSettingsPatchOK(w, r, t.ID, *kv) { // spec 187 5.2: a workspace only lowers a cap
		return
	}
	var list []string
	if body.Responders != nil {
		if list, ok = responderList(w, *body.Responders); !ok {
			return
		}
	}
	is, ok := s.issuePrefixStore(w, body.IssuePrefix)
	if !ok {
		return
	}
	split, okSplit := patchAgentSplit(w, body.AgentSplit)
	if !okSplit {
		return
	}
	if !docLocalesOK(w, body.DocLocales) {
		return
	}
	models, okModels := s.agentModelsPatch(w, body.AgentModels)
	if !okModels {
		return
	}
	if kv != nil && !s.saveSettings(w, r, t.ID, *kv) {
		return
	}
	if !s.saveTenantConfig(w, r, ts, t.ID, store.TenantConfigPatch{DisplayName: body.DisplayName, DefaultLocale: body.DefaultLocale,
		TopicArchivePolicy: body.TopicArchivePolicy, AgentSplit: split, DocLocales: body.DocLocales}) {
		return
	}
	if body.Responders != nil {
		if err := fb.SetTenantResponders(r.Context(), t.ID, list); err != nil {
			writeErr(w, http.StatusInternalServerError, "internal", "responders not saved")
			return
		}
	}
	if body.IssuePrefix != nil {
		if _, err := is.SetIssuePrefix(r.Context(), t.ID, *body.IssuePrefix); err != nil {
			writeErr(w, http.StatusInternalServerError, "internal", "issue prefix not saved")
			return
		}
	}
	if !s.saveAgentModels(w, r, t.ID, a.HumanID, models) {
		return
	}
	s.o.Log.Info().Str("tenant", t.ID).Str("by", a.HumanID).Bool("name", body.DisplayName != nil).
		Bool("locale", body.DefaultLocale != nil).Bool("archive_policy", body.TopicArchivePolicy != nil).
		Bool("responders", body.Responders != nil).
		Bool("issue_prefix", body.IssuePrefix != nil).
		Bool("agent_split", split != nil).Bool("agent_models", models != nil).Bool("doc_locales", body.DocLocales != nil).Bool("settings", kv != nil).
		Msg("tenant.settings_changed")
	s.writeTenantSettings(w, r, t, ts, fb)
}

// docLocalesOK checks an optional doc_locales of PATCH /v1/tenant/settings
// before any write. ok=false: it already answered bad_setting.
func docLocalesOK(w http.ResponseWriter, codes *[]string) bool {
	if codes == nil {
		return true
	}
	if _, err := store.CheckDocLocales(*codes); err != nil {
		writeErr(w, http.StatusBadRequest, "bad_setting", "doc_locales is a list of supported locales: "+strings.Join(i18n.Supported, ", "))
		return false
	}
	return true
}

// saveTenantConfig writes the tenants columns of PATCH /v1/tenant/settings;
// an empty patch writes nothing. ok=false: it already answered.
func (s *Server) saveTenantConfig(w http.ResponseWriter, r *http.Request, ts store.TenantSettings, tenant string, p store.TenantConfigPatch) bool {
	if p == (store.TenantConfigPatch{}) {
		return true
	}
	err := ts.SetTenantConfig(r.Context(), tenant, p)
	switch {
	case errors.Is(err, store.ErrBadTenantConfig):
		writeErr(w, http.StatusBadRequest, "bad_setting", "display_name is one line of at most 200 characters; default_locale is a supported locale or empty; topic_archive_policy is everyone, admins or starter")
		return false
	case err != nil:
		writeErr(w, http.StatusInternalServerError, "internal", "tenant settings not saved")
		return false
	}
	return true
}

// issuePrefixStore checks an optional issue_prefix of PATCH
// /v1/tenant/settings and returns the issues store that will write it (nil
// when prefix is nil). ok=false: it already answered.
func (s *Server) issuePrefixStore(w http.ResponseWriter, prefix *string) (store.Issues, bool) {
	if prefix == nil {
		return nil, true
	}
	is, has := s.o.Store.(store.Issues)
	if !has {
		writeErr(w, http.StatusNotImplemented, "unsupported", "this hub's store keeps no issues")
		return nil, false
	}
	if _, err := store.CheckIssuePrefix(*prefix); err != nil {
		writeErr(w, http.StatusBadRequest, "bad_setting", "issue_prefix is 1..10 of A-Z and 0-9, starting with a letter")
		return nil, false
	}
	return is, true
}

// settingsPatch reads the optional settings object of PATCH /v1/tenant/settings
// into a store patch: null resets a key, anything else sets it. The store
// checks every key and value. A nil patch: no settings object. ok=false: it
// already answered bad_setting.
func settingsPatch(w http.ResponseWriter, in map[string]json.RawMessage) (*store.TenantSettingsPatch, bool) {
	if len(in) == 0 {
		return nil, true
	}
	p := store.TenantSettingsPatch{Set: map[string]any{}}
	for k, raw := range in {
		if string(raw) == "null" {
			p.Unset = append(p.Unset, k)
			continue
		}
		dec := json.NewDecoder(strings.NewReader(string(raw)))
		dec.UseNumber()
		var v any
		if err := dec.Decode(&v); err != nil {
			writeErr(w, http.StatusBadRequest, "bad_setting", "settings."+k+" is not a JSON value")
			return nil, false
		}
		p.Set[k] = v
	}
	if err := p.Check(); err != nil {
		writeErr(w, http.StatusBadRequest, "bad_setting", badSettingDetail(err))
		return nil, false
	}
	return &p, true
}

// badSettingDetail is the store's rule text without its package prefix.
func badSettingDetail(err error) string {
	return strings.TrimPrefix(err.Error(), store.ErrBadTenantSetting.Error()+": ")
}

// saveSettings writes the generic settings (rdb 0136). ok=false: it answered.
func (s *Server) saveSettings(w http.ResponseWriter, r *http.Request, tenant string, p store.TenantSettingsPatch) bool {
	kv, ok := s.o.Store.(store.TenantKV)
	if !ok {
		writeErr(w, http.StatusNotImplemented, "unsupported", "this hub's store keeps no workspace settings")
		return false
	}
	_, err := kv.SetTenantSettings(r.Context(), tenant, p)
	switch {
	case errors.Is(err, store.ErrBadTenantSetting):
		writeErr(w, http.StatusBadRequest, "bad_setting", badSettingDetail(err))
		return false
	case errors.Is(err, store.ErrTenantSettingsUnavailable):
		writeErr(w, http.StatusServiceUnavailable, "settings_unavailable", "workspace settings are not available until the database is migrated")
		return false
	case err != nil:
		writeErr(w, http.StatusInternalServerError, "internal", "workspace settings not saved")
		return false
	}
	return true
}

// agentSplitPatch is the optional agent_split object on PATCH /v1/tenant/settings.
type agentSplitPatch struct {
	Claude  *int `json:"claude"`
	Grok    *int `json:"grok"`
	Agy     *int `json:"agy"`
	Qwen    *int `json:"qwen"`
	Mistral *int `json:"mistral"`
	// Codex is optional (SPL-5454): a five-number PATCH from a WUI built
	// before rdb 0283 sets codex 0, so the sum still has to reach 100.
	Codex *int `json:"codex"`
}

// patchAgentSplit checks the five shares (spec 110: a 4-number PATCH from an
// old WUI is refused). A nil patch leaves the stored
// split. ok=false: it already wrote bad_split.
func patchAgentSplit(w http.ResponseWriter, in *agentSplitPatch) (*store.AgentSplit, bool) {
	if in == nil {
		return nil, true
	}
	if in.Claude == nil || in.Grok == nil || in.Agy == nil || in.Qwen == nil || in.Mistral == nil {
		writeErr(w, http.StatusBadRequest, "bad_split", "agent_split needs claude, grok, agy, qwen and mistral (codex optional, 0 when left out), whole numbers from 0 to 100 that sum to 100")
		return nil, false
	}
	got := store.AgentSplit{Claude: *in.Claude, Grok: *in.Grok, Agy: *in.Agy, Qwen: *in.Qwen, Mistral: *in.Mistral}
	if in.Codex != nil {
		got.Codex = *in.Codex
	}
	if !got.Valid() {
		writeErr(w, http.StatusBadRequest, "bad_split", "agent_split needs claude, grok, agy, qwen and mistral (codex optional, 0 when left out), whole numbers from 0 to 100 that sum to 100")
		return nil, false
	}
	return &got, true
}

// responderList dedupes the PATCH responder ids in order and checks each is
// an agent id (never a HUM-*), at most MaxResponders. ok=false: it answered.
func responderList(w http.ResponseWriter, ids []string) ([]string, bool) {
	var list []string
	seen := map[string]bool{}
	for _, id := range ids {
		id = strings.TrimSpace(id)
		// spec 061 3.3.1: a responder may name its box (c-004@box-desk).
		bare, box, at := strings.Cut(id, "@")
		if !isAgentID(bare) || (at && !msg.ValidBoxID(box)) {
			writeErr(w, http.StatusBadRequest, "bad_responder", "responders must be agent ids (c-004, c-004@<box>, CLE-01)")
			return nil, false
		}
		if !seen[id] {
			seen[id] = true
			list = append(list, id)
		}
	}
	if len(list) > store.MaxResponders {
		writeErr(w, http.StatusBadRequest, "bad_responder", "at most 20 responders")
		return nil, false
	}
	return list, true
}

type tenantChannelRow struct {
	Channel     string  `json:"channel"`
	Name        string  `json:"name"`
	Description string  `json:"description"`
	Visibility  string  `json:"visibility"` // "default" (every member) | "members"
	Members     int     `json:"members"`    // human members; 0 for a default channel (no rows)
	Agents      int     `json:"agents"`
	Messages    int     `json:"messages"`
	NoFallback  bool    `json:"no_fallback"`
	CreatedBy   string  `json:"created_by"`
	CreatedAt   *string `json:"created_at"`
	LastTS      *string `json:"last_ts"`
	Archivable  bool    `json:"archivable"`
	// BoxPins is the boxes the channel is pinned to (spec 164 4.2.3); []
	// = unpinned, any box of the workspace.
	BoxPins []string `json:"box_pins"`
	// DefaultPriority is a new topic's priority (spec 150 v1.8 B18): 1..5,
	// null = unset; EffectiveDefaultPriority reads an unset one as 3.
	DefaultPriority          *int `json:"default_priority"`
	EffectiveDefaultPriority int  `json:"effective_default_priority"`
}

// GET /v1/tenant/channels: every channel, the private ones the caller is
// not in too (names and counts only, never a message).
func (s *Server) handleTenantChannels(w http.ResponseWriter, r *http.Request) {
	t, _, _, _, ok := s.membersActor(w, r, rbac.TenantSettings)
	if !ok {
		return
	}
	_, fb, ok := s.tenantSettingsStore(w)
	if !ok {
		return
	}
	rows, err := s.o.Store.ViewChannelStats(r.Context(), t.ID, s.o.Now(), nil, "", s.o.LobbyTaskID)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "channels unavailable")
		return
	}
	set := s.channelSettings(r.Context(), t.ID, rows, fb)
	pins, err := s.o.Store.ListChannelBoxPins(r.Context(), t.ID)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "channel box pins unavailable")
		return
	}
	out := []tenantChannelRow{}
	for _, c := range rows {
		v := tenantChannelRow{Channel: c.ChannelID, Name: c.Name, Description: c.Description, Visibility: "members",
			Agents: c.Agents, Messages: c.Count, CreatedBy: c.CreatedBy, Archivable: !store.ChannelPublic(c.ChannelID),
			Members: set[c.ChannelID].Humans, NoFallback: set[c.ChannelID].NoFallback, BoxPins: pins[c.ChannelID],
			DefaultPriority: set[c.ChannelID].DefaultPriority}
		v.EffectiveDefaultPriority = store.ChannelDefaultPrio{Priority: v.DefaultPriority}.Effective()
		if v.BoxPins == nil {
			v.BoxPins = []string{}
		}
		if store.ChannelPublic(c.ChannelID) {
			v.Visibility = "default"
			v.Members = 0
		}
		if !c.CreatedAt.IsZero() {
			at := rfc(c.CreatedAt)
			v.CreatedAt = &at
		}
		if !c.LastAt.IsZero() {
			at := rfc(c.LastAt)
			v.LastTS = &at
		}
		out = append(out, v)
	}
	writeJSON(w, http.StatusOK, map[string]any{"tenant_id": t.ID, "channels": out})
}

// channelSettings is every listed channel's members + no_fallback (perf r4
// G2): one store batch, where the loop read both once per channel. A store
// without store.SetReads, or a failed batch, gets the per-channel reads; a
// failed one of those reads the zero value, as the list always did.
func (s *Server) channelSettings(ctx context.Context, tenant string, rows []store.ChannelStat, fb store.Fallbacks) map[string]store.ChannelSetting {
	ids := make([]string, 0, len(rows))
	for _, c := range rows {
		ids = append(ids, c.ChannelID)
	}
	if sr, ok := s.o.Store.(store.SetReads); ok {
		if set, err := sr.ChannelSettings(ctx, tenant, ids); err == nil {
			return set
		}
	}
	set := make(map[string]store.ChannelSetting, len(ids))
	for _, ch := range ids {
		var v store.ChannelSetting
		if !store.ChannelPublic(ch) {
			if ms, err := s.o.Store.ChannelHumanMembers(ctx, tenant, ch); err == nil {
				v.Humans = len(ms)
			}
		}
		if off, err := fb.ChannelNoFallback(ctx, tenant, ch); err == nil {
			v.NoFallback = off
		}
		if dp, ok := s.o.Store.(store.ChannelDefaultPriority); ok { // spec 150 v1.8 B18
			if got, err := dp.ChannelDefaultPriority(ctx, tenant, ch); err == nil {
				v.DefaultPriority = got.Priority
			}
		}
		set[ch] = v
	}
	return set
}

// tenantChannel resolves {channel} for an admin route: any channel of the
// tenant, membership or not. ok=false means it already answered.
func (s *Server) tenantChannel(w http.ResponseWriter, r *http.Request, tenant string) (string, bool) {
	ch := store.NormalizeChannel(r.PathValue("channel"))
	if !store.ValidChannelID(ch) {
		writeErr(w, http.StatusNotFound, "unknown_channel", "no channel "+r.PathValue("channel")+" in this tenant")
		return "", false
	}
	switch known, err := s.o.Store.ChannelKnown(r.Context(), tenant, ch); {
	case err != nil:
		writeErr(w, http.StatusInternalServerError, "internal", "channel lookup failed")
		return "", false
	case !known:
		writeErr(w, http.StatusNotFound, "unknown_channel", "no channel "+r.PathValue("channel")+" in this tenant")
		return "", false
	}
	return ch, true
}

// PATCH /v1/tenant/channels/{channel} {no_fallback}
func (s *Server) handlePatchTenantChannel(w http.ResponseWriter, r *http.Request) {
	t, a, _, _, ok := s.membersActor(w, r, rbac.TenantSettings)
	if !ok {
		return
	}
	_, fb, ok := s.tenantSettingsStore(w)
	if !ok {
		return
	}
	ch, ok := s.tenantChannel(w, r, t.ID)
	if !ok {
		return
	}
	var body struct {
		NoFallback *bool `json:"no_fallback"`
	}
	if !decodeMembers(w, r, &body) {
		return
	}
	if body.NoFallback == nil {
		writeErr(w, http.StatusBadRequest, "bad_json", "no_fallback is required")
		return
	}
	switch err := fb.SetChannelNoFallback(r.Context(), t.ID, ch, *body.NoFallback); {
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "unknown_channel", "no channel "+ch+" in this tenant")
		return
	case err != nil:
		writeErr(w, http.StatusInternalServerError, "internal", "channel not changed")
		return
	}
	s.o.Log.Info().Str("tenant", t.ID).Str("channel", ch).Str("by", a.HumanID).Bool("no_fallback", *body.NoFallback).Msg("tenant.channel_fallback")
	writeJSON(w, http.StatusOK, map[string]any{"channel": ch, "no_fallback": *body.NoFallback})
}

// DELETE /v1/tenant/channels/{channel}: an admin archives a channel without
// being its creator (rdb 0092). It is hidden and its slug reserved, and its
// topics and messages move to the Archive view; PUT /v1/channels/{channel}/
// unarchive brings it back. (A hard delete that frees the name is the
// creator's DELETE /v1/channels/{channel}.)
func (s *Server) handleArchiveTenantChannel(w http.ResponseWriter, r *http.Request) {
	t, a, _, _, ok := s.membersActor(w, r, rbac.TenantSettings)
	if !ok {
		return
	}
	ch, ok := s.tenantChannel(w, r, t.ID)
	if !ok {
		return
	}
	if store.ChannelPublic(ch) {
		writeErr(w, http.StatusConflict, "channel_public", "#"+ch+" is a default channel: it cannot be archived")
		return
	}
	members := s.channelMemberSet(r.Context(), t.ID, ch)
	followed, err := s.o.Store.ArchiveChannel(r.Context(), t.ID, ch, a.HumanID, s.o.Now().UTC())
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeErr(w, http.StatusNotFound, "unknown_channel", "no channel "+ch+" in this tenant")
		return
	case errors.Is(err, store.ErrConflict):
		writeErr(w, http.StatusConflict, "channel_public", "#"+ch+" cannot be archived")
		return
	case err != nil:
		writeErr(w, http.StatusInternalServerError, "internal", "channel not archived")
		return
	}
	s.fanoutChannelFrame(r.Context(), t.ID, members, map[string]any{"type": "channel_deleted", "channel": ch})
	s.o.Log.Info().Str("tenant", t.ID).Str("channel", ch).Str("by", a.HumanID).Msg("tenant.channel_archived")
	s.afterIssueFollow(r.Context(), t.ID, a.HumanID, followed) // SPL-5284
	w.WriteHeader(http.StatusNoContent)
}

// memberRoleAny is the member's role, a suspended membership included (an
// admin restores or removes it); ErrNotFound when not a member.
func (s *Server) memberRoleAny(ctx context.Context, h store.Humans, tenant, humanID string) (string, error) {
	if ts, ok := s.o.Store.(store.TenantSettings); ok {
		role, _, err := ts.MemberState(ctx, tenant, humanID)
		return role, err
	}
	return h.MemberRole(ctx, humanID, tenant)
}

// memberPatchBody is the PATCH /v1/members/{human_id} request.
type memberPatchBody struct {
	DisplayName *string `json:"display_name"`
	Locale      *string `json:"locale"`
	Disabled    *bool   `json:"disabled"`
	// AccessUntil: RFC 3339 = the membership ends then; null = no end
	// (rdb 0113, spec 072 A27). Absent = unchanged.
	AccessUntil json.RawMessage `json:"access_until"`
}

// memberPatch is a checked member change: the body plus its valid name,
// trimmed locale and parsed end time.
type memberPatch struct {
	body  memberPatchBody
	name  string
	loc   string
	until *time.Time
}

// PATCH /v1/members/{human_id} {display_name?, locale?, disabled?, access_until?}
func (s *Server) handleMemberPatch(w http.ResponseWriter, r *http.Request) {
	t, a, roles, h, ok := s.membersActor(w, r, rbac.MembersInvite)
	if !ok {
		return
	}
	ts, _, ok := s.tenantSettingsStore(w)
	if !ok {
		return
	}
	var body memberPatchBody
	if !decodeMembers(w, r, &body) {
		return
	}
	if body.DisplayName == nil && body.Locale == nil && body.Disabled == nil && body.AccessUntil == nil {
		writeErr(w, http.StatusBadRequest, "bad_json", "nothing to change")
		return
	}
	target, _, ok := s.targetRole(w, r, h, t, a, roles)
	if !ok {
		return
	}
	p, ok := s.memberPatchChecks(w, r, a, t.ID, target, body)
	if !ok || !s.memberPatchApply(w, r, ts, h, t.ID, target, p) {
		return
	}
	s.o.Log.Info().Str("tenant", t.ID).Str("by", a.HumanID).Str("member", target).Bool("name", body.DisplayName != nil).
		Bool("locale", body.Locale != nil).Bool("disabled_set", body.Disabled != nil).
		Bool("access_until_set", body.AccessUntil != nil).Msg("member.updated")
	w.WriteHeader(http.StatusNoContent)
}

// memberPatchChecks validates each requested change before any write: the
// display name, the locale, the not-self rule for disabled and access_until,
// and that the profile is editable here. False when it answered an error.
func (s *Server) memberPatchChecks(w http.ResponseWriter, r *http.Request, a rbac.Access, tenant, target string, body memberPatchBody) (memberPatch, bool) {
	p := memberPatch{body: body}
	if body.DisplayName != nil {
		n, valid := auth.ValidDisplayName(*body.DisplayName)
		if !valid {
			writeErr(w, http.StatusBadRequest, "bad_name", "display_name must be 1..200 characters")
			return p, false
		}
		p.name = n
	}
	if body.Locale != nil {
		p.loc = strings.TrimSpace(*body.Locale)
	}
	if body.Disabled != nil && *body.Disabled && !notSelf(w, a, target) {
		return p, false
	}
	until, ok := parseAccessUntil(w, body.AccessUntil)
	if !ok || (body.AccessUntil != nil && !notSelf(w, a, target)) {
		return p, false
	}
	p.until = until
	if (body.DisplayName != nil || body.Locale != nil) && !s.profileEditable(w, r, target, tenant) {
		return p, false
	}
	return p, true
}

// memberPatchApply writes a checked change in order: disabled, access_until,
// display name, locale. False when it answered an error.
func (s *Server) memberPatchApply(w http.ResponseWriter, r *http.Request, ts store.TenantSettings, h store.Humans, tenant, target string, p memberPatch) bool {
	if p.body.Disabled != nil {
		if err := ts.SetMemberDisabled(r.Context(), tenant, target, *p.body.Disabled, s.o.Now()); err != nil {
			writeMemberErr(w, err)
			return false
		}
	}
	if p.body.AccessUntil != nil && !s.setAccessUntil(w, r, tenant, target, p.until) {
		return false
	}
	if p.body.DisplayName != nil {
		if err := h.SetDisplayName(r.Context(), target, p.name); err != nil {
			writeMemberErr(w, err)
			return false
		}
	}
	if p.body.Locale != nil {
		if err := h.SetPreferredLocale(r.Context(), target, p.loc); err != nil {
			writeErr(w, http.StatusBadRequest, "bad_locale", "locale must be a supported locale or empty")
			return false
		}
	}
	return true
}

// profileEditable: the profile (name, locale) is the person's own across
// every tenant, so a tenant admin edits it only for an account that is in this
// tenant alone (046 §3). False when it answered an error.
func (s *Server) profileEditable(w http.ResponseWriter, r *http.Request, target, tenant string) bool {
	shared, err := s.sharedAccount(r.Context(), target, tenant)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "member lookup failed")
		return false
	}
	if shared {
		writeErr(w, http.StatusConflict, "shared_account", "this person is in other tenants too: only they can change their name and language")
		return false
	}
	return true
}

// parseAccessUntil reads a PATCH's access_until: nil for JSON null (no end),
// the instant for an RFC 3339 string. Anything else is a 400 (ok false).
func parseAccessUntil(w http.ResponseWriter, raw json.RawMessage) (*time.Time, bool) {
	if raw == nil || string(raw) == "null" {
		return nil, true
	}
	var v string
	if err := json.Unmarshal(raw, &v); err == nil {
		if at, err := time.Parse(time.RFC3339, strings.TrimSpace(v)); err == nil {
			at = at.UTC()
			return &at, true
		}
	}
	writeErr(w, http.StatusBadRequest, "bad_access_until", "access_until must be an RFC 3339 time or null")
	return nil, false
}

// setAccessUntil writes a membership's end of access (spec 072 A27); false
// when it answered an error.
func (s *Server) setAccessUntil(w http.ResponseWriter, r *http.Request, tenant, target string, until *time.Time) bool {
	ma, ok := s.o.Store.(store.MemberAccess)
	if !ok {
		writeErr(w, http.StatusNotImplemented, "unsupported", "this hub's store keeps no membership expiry")
		return false
	}
	err := ma.SetMemberAccessUntil(r.Context(), tenant, target, until)
	if errors.Is(err, store.ErrAccessUntilUnavailable) {
		writeErr(w, http.StatusServiceUnavailable, "not_migrated", "membership expiry needs rdb 0113 on this hub's database")
		return false
	}
	if err != nil {
		writeMemberErr(w, err)
		return false
	}
	return true
}

// sharedAccount reports whether humanID holds a membership in a tenant other
// than tenant (Memberships reads across tenants under the operator scope).
func (s *Server) sharedAccount(ctx context.Context, humanID, tenant string) (bool, error) {
	ml, ok := s.o.Store.(store.MembershipLister)
	if !ok {
		return true, nil // cannot tell: refuse the edit
	}
	ms, err := ml.Memberships(ctx, humanID)
	if err != nil {
		return false, err
	}
	for _, m := range ms {
		if m.TenantID != tenant {
			return true, nil
		}
	}
	return false, nil
}

func (s *Server) tenantSettingsPreflight(w http.ResponseWriter, r *http.Request) {
	if s.allowOrigin(w, r) {
		h := w.Header()
		h.Set("Access-Control-Allow-Methods", "GET, PATCH, DELETE")
		h.Set("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Locale")
		h.Set("Access-Control-Max-Age", corsMaxAge)
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) routeTenantSettings(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/tenant/settings", s.handleTenantSettings)
	mux.HandleFunc("PATCH /v1/tenant/settings", s.handlePatchTenantSettings)
	mux.HandleFunc("GET /v1/tenant/channels", s.handleTenantChannels)
	mux.HandleFunc("PATCH /v1/tenant/channels/{channel}", s.handlePatchTenantChannel)
	mux.HandleFunc("DELETE /v1/tenant/channels/{channel}", s.handleArchiveTenantChannel)
	mux.HandleFunc("PATCH /v1/members/{human_id}", s.handleMemberPatch)
	mux.HandleFunc("OPTIONS /v1/tenant/settings", s.tenantSettingsPreflight)
	mux.HandleFunc("OPTIONS /v1/tenant/channels", s.tenantSettingsPreflight)
	mux.HandleFunc("OPTIONS /v1/tenant/channels/{channel}", s.tenantSettingsPreflight)
	s.routeAgentLifecycle(mux) // spec 063 sections 11 + 12: Workspace settings -> Agents
	s.routeMarketing(mux)      // spec 090 §15: Workspace settings -> General, the marketing switch
	s.routeAgentSplit(mux)     // spec 115 HUB-1: Workspace settings -> Vendor split, per task kind
	s.routeAgentModels(mux)    // spec 184 H1: the model per agent kind and the boxes' readings
	s.routeVendorKeys(mux)     // spec 127 H1 + spec 159 T1: a workspace's own vendor keys
	s.routeTakeoverLadder(mux) // SPL-2115: Workspace settings -> Agent takeover
	s.routeSenderAllow(mux)    // SPL-1018 (spec 044 FR-OS-017): Workspace settings -> Agents, who may message an agent
}
