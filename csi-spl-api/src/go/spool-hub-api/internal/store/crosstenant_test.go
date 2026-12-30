package store

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Cross-tenant suite, store half (specs/017 FR-SEC-015). Postgres
// only (hub-pg.tst.sh, 10 ci hub job). Two tenants hold data in EVERY table
// that carries tenant_id - the list comes from the catalogue, and a table the
// seed does not fill fails the suite, so a new tenant table (RBAC, search,
// keys, M2/M4, ...) must be seeded here before it can ship. The hub half,
// the HTTP / WS / files / search paths, is internal/hub crosstenant_test.go.

// crossSeed is what seedTenantAll wrote for one tenant.
type crossSeed struct {
	tenant, marker, msgID, taskID, channelID, humanID, checkoutID string
}

// seedTenantAll fills every tenant table for a fresh tenant, through the
// store API where one exists (so through inTenant) and as the operator only
// for the rows the paid webhook writes.
func seedTenantAll(t *testing.T, pg *Postgres) crossSeed {
	t.Helper()
	ctx := context.Background()
	now := time.Now().UTC().Truncate(time.Microsecond)
	s := crossSeed{tenant: uid("t-")}
	co := testCheckout(t, s.tenant) // payment_checkouts: a hold comes before its tenant
	co.Email = "buyer-" + s.tenant + "@example.com"
	if err := pg.HoldCheckout(ctx, co, now, time.Hour); err != nil {
		t.Fatal(err)
	}
	s.checkoutID = co.ID
	if err := pg.CreateTenant(ctx, Tenant{ID: s.tenant, RootPubKey: pubkey()}); err != nil { // tenants + tenant_hosts (0015 trigger)
		t.Fatal(err)
	}
	s.marker = "secret" + strings.ReplaceAll(s.tenant, "-", "")
	s.taskID = uuid4()
	s.channelID = uid("ch-")
	if err := pg.PutPin(ctx, s.tenant, "box-a", pubkey(), false, now, now); err != nil { // pins
		t.Fatal(err)
	}
	if err := pg.PutPin(ctx, s.tenant, "box-old", pubkey(), false, now, now); err != nil {
		t.Fatal(err)
	}
	if err := pg.RevokePin(ctx, s.tenant, "box-old", now.Add(time.Second), now.Add(time.Second)); err != nil { // pins_history
		t.Fatal(err)
	}
	if err := pg.TouchBox(ctx, s.tenant, "box-a", now); err != nil { // boxes
		t.Fatal(err)
	}
	// roster + agent_seats (rdb 0107): CLE-01 enters box-a's roster, so
	// SetRoster seats it - the one agent_seats row of the catalogue gate.
	if err := pg.SetRoster(ctx, s.tenant, "box-a", []string{"CLE-01"}, now); err != nil {
		t.Fatal(err)
	}
	m := msgFor(s.tenant, s.taskID, "box-a", now, now, "env-"+s.tenant) // messages
	m.Body = "the " + s.marker + " plan"
	if _, err := pg.InsertMessage(ctx, m); err != nil {
		t.Fatal(err)
	}
	s.msgID = m.MsgID
	if err := pg.Enqueue(ctx, s.tenant, m.MsgID, "box-a", now, now.Add(time.Hour), 0); err != nil { // deliveries
		t.Fatal(err)
	}
	// message_revisions (rdb 0026): one edit writes revisions 1 and 2, so the
	// register holds rows for both tenants. The marker stays in the body, so
	// the search leak checks below are unaffected by the rewrite.
	if _, err := pg.ApplyEdit(ctx, s.tenant, m.MsgID, Edit{Body: "the " + s.marker + " plan, revised",
		Msg: m.Msg, Env: m.Env, EditedBy: "CLE-01", EditedAt: now.Add(time.Second)}); err != nil {
		t.Fatal(err)
	}
	// message_kind_changes (rdb 0060): one kind change, so the register holds
	// rows for both tenants.
	if _, err := pg.SetKind(ctx, s.tenant, m.MsgID, "blocker", "CLE-01", now.Add(time.Second)); err != nil {
		t.Fatal(err)
	}
	// fallback_deliveries (rdb 0067, SPL-997): the message went to a
	// fallback agent, so the table holds a row for both tenants.
	if err := pg.RecordFallback(ctx, FallbackDelivery{TenantID: s.tenant, MsgID: m.MsgID, Channel: "",
		Box: "box-a", Agent: "CLE-01", DeliveredAt: now}); err != nil {
		t.Fatal(err)
	}
	// delivery_live_acks (rdb 0186, spec 053 S1): the message sent to box-b,
	// whose CLE-02 was poked live, so the table holds a row for both tenants.
	// box-a's delivery stays queued (the ClaimSent check below reads it).
	if err := pg.Enqueue(ctx, s.tenant, m.MsgID, "box-b", now, now.Add(time.Hour), 0); err != nil {
		t.Fatal(err)
	}
	if ok, err := pg.ClaimSent(ctx, s.tenant, m.MsgID, "box-b", now); err != nil || !ok {
		t.Fatalf("claim box-b: %v %v", ok, err)
	}
	if ok, err := pg.RecordLiveAck(ctx, LiveAck{TenantID: s.tenant, MsgID: m.MsgID, Agent: "CLE-02", Box: "box-b",
		Outcome: LiveAckShown, AckedAt: now}); err != nil || !ok {
		t.Fatalf("live ack: %v %v", ok, err)
	}
	// message_reactions (rdb 0037): one emoji on the message, so the table
	// holds a row for both tenants. The glyph is not the search marker.
	if err := pg.AddReaction(ctx, s.tenant, m.MsgID, "HUM-1", "👍", now.Add(2*time.Second)); err != nil {
		t.Fatal(err)
	}
	// message_moderation (rdb 0128, specs/077 T016): the message hidden, so
	// the table holds a row for both tenants.
	if err := pg.SetHidden(ctx, s.tenant, m.MsgID, true, "HUM-1", now.Add(2*time.Second)); err != nil {
		t.Fatal(err)
	}
	// fleet_leases (rdb 0094, CLE-77911): one lease row per tenant.
	if _, err := pg.CASFleetLease(ctx, s.tenant, FleetLeaseCASReq{Fleet: "main", Role: "dispatch", Holder: "CLE-02@pc", Box: "box-a", IfGen: 0, Now: now}); err != nil {
		t.Fatal(err)
	}
	// fleet_lanes (rdb 0096, CLE-77920): one lane row per tenant.
	if _, err := pg.PutFleetLane(ctx, s.tenant, FleetLane{Fleet: "main", AgentID: "CLE-02", AgentBox: "box-a", Topic: "t-2", IssueKey: "SPL-2", State: "live"}, "box-a", now); err != nil {
		t.Fatal(err)
	}
	// shared_memory_lessons (rdb 0146, spec 102 T020): one lesson per tenant.
	if _, _, err := pg.AddLesson(ctx, s.tenant, "lesson", "a trap", "box-a", now); err != nil {
		t.Fatal(err)
	}
	// agent_id_aliases (rdb 0101, spec 061): one alias per tenant.
	if _, _, err := pg.PutAgentAlias(ctx, s.tenant, AgentAlias{OldID: "CLE-02", NewID: "c-004", Kind: "claude", BoxID: "box-a"}, now); err != nil {
		t.Fatal(err)
	}
	// fleet_asks (rdb 0097, CLE-77929): one open ask per tenant, and one
	// queued spawn request (rdb 0180: enqueued_at, placement) per tenant.
	if _, _, err := pg.PutFleetAsk(ctx, s.tenant, FleetAsk{Fleet: "main", AskID: uuid4(), Role: "orch", Kind: "blocker", From: "CLE-02"}, "box-a", now); err != nil {
		t.Fatal(err)
	}
	queued := uuid4()
	if _, _, err := pg.PutFleetAsk(ctx, s.tenant, FleetAsk{Fleet: "main", AskID: queued, Role: "orch", Kind: "task", From: "c-002", Discussion: uuid4()}, "box-a", now); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.UpdateFleetAsk(ctx, s.tenant, AskUpdate{Fleet: "main", AskID: queued, Op: AskQueue, By: "c-001", Class: "bug", IssueKey: "SPL-1", Placement: "claude:x-" + s.marker[:8]}, "box-a", now); err != nil {
		t.Fatal(err)
	}
	// od_pool and an od job (rdb 0185, spec 134): one pool row and one open
	// job per tenant.
	if _, err := pg.PutOdPool(ctx, s.tenant, OdPool{Fleet: "main", ClaudeN: 2, GrokN: 2, MinBoxes: 2, Kinds: []string{"spawn"}}, "c-002", "box-a", now); err != nil {
		t.Fatal(err)
	}
	if _, _, err := pg.EnqueueOdJob(ctx, s.tenant, FleetAsk{Fleet: "main", AskID: uuid4(), Kind: "spawn", From: "c-002", DedupeKey: "x:" + s.marker[:8]}, false, "box-a", now); err != nil {
		t.Fatal(err)
	}
	// message_answers (rdb 0111, spec 068 4.2): the message is to CLE-07, so
	// rdb 0110 made CLE-07@box-a responsible on gen 0; one answer per tenant.
	if _, err := pg.ClaimAnswer(ctx, s.tenant, Answer{Answers: m.MsgID, AnswerMsgID: uuid4(), Seat: "CLE-07@box-a", AnsweredAt: now}); err != nil {
		t.Fatal(err)
	}
	if err := pg.CreateChannel(ctx, Channel{TenantID: s.tenant, ChannelID: s.channelID, Name: "c" + s.marker[:12], CreatedBy: "CLE-01", CreatedAt: now}); err != nil { // channels
		t.Fatal(err)
	}
	if err := pg.InviteChannelAgent(ctx, s.tenant, s.channelID, "box-a", "CLE-01", now); err != nil { // channel_subscriptions
		t.Fatal(err)
	}
	if err := pg.SetChannelBoxPins(ctx, s.tenant, s.channelID, []string{"box-a"}, "HUM-1"); err != nil { // channel_box_pins (rdb 0246)
		t.Fatal(err)
	}
	if err := pg.SetTopicBoxPins(ctx, s.tenant, s.taskID, []string{"box-a"}, "HUM-1"); err != nil { // topic_box_pins (rdb 0448)
		t.Fatal(err)
	}
	hum, err := pg.Admit(ctx, Identity{Provider: "google", Subject: "sub-" + s.tenant, Email: s.tenant + "@example.com", Name: "FirstName LastName"},
		s.tenant, AdmitPolicy{BootstrapOwner: true}, now) // tenant_memberships
	if err != nil {
		t.Fatal(err)
	}
	s.humanID = hum
	if err := pg.GrantBoxOperator(ctx, s.tenant, "box-a", hum, hum, now); err != nil { // box_operators (rdb 0040)
		t.Fatal(err)
	}
	// agent_sender_lists + agent_sender_allow (rdb 0188, SPL-1018): CLE-01
	// takes messages from this tenant's member only.
	if err := pg.SetSenderList(ctx, s.tenant, "CLE-01", []string{hum}, hum, now); err != nil {
		t.Fatal(err)
	}
	if err := pg.AddChannelHumans(ctx, s.tenant, s.channelID, []string{hum}, hum, now); err != nil { // channel_humans
		t.Fatal(err)
	}
	if _, _, err := pg.TakeQuota(ctx, s.tenant, hum, "agent_turn", now, 20); err != nil { // quota_counts (rdb 0127, specs/077 T013)
		t.Fatal(err)
	}
	// demo_bans (rdb 0130, specs/077 T016 part B): a second member, banned,
	// so the table holds rows for both tenants.
	banned := "ban-" + s.tenant + "@example.com"
	if err := pg.PutInvite(ctx, Invite{TenantID: s.tenant, Email: banned, Role: "developer", InvitedBy: hum,
		ExpiresAt: now.Add(24 * time.Hour)}, now); err != nil {
		t.Fatal(err)
	}
	banHum, err := pg.Admit(ctx, Identity{Provider: "google", Subject: "sub-" + banned, Email: banned}, s.tenant, AdmitPolicy{}, now)
	if err != nil {
		t.Fatal(err)
	}
	if err := pg.BanMember(ctx, s.tenant, banHum, hum, now); err != nil {
		t.Fatal(err)
	}
	if err := pg.AppendDemoAudit(ctx, DemoAudit{TenantID: s.tenant, At: now, Action: DemoAuditPost, HumanID: hum,
		MsgID: m.MsgID, Body: "audited"}); err != nil { // demo_post_audit (rdb 0131, specs/077 T025)
		t.Fatal(err)
	}
	if err := pg.PutInvite(ctx, Invite{TenantID: s.tenant, Email: "inv-" + s.tenant + "@example.com", Role: "developer", InvitedBy: hum,
		ExpiresAt: now.Add(24 * time.Hour)}, now); err != nil { // tenant_invites
		t.Fatal(err)
	}
	// channel_invites (rdb 0231, spec 025 section 11): that invite, pending in
	// the seeded channel.
	if err := pg.AddChannelInvite(ctx, s.tenant, s.channelID, "inv-"+s.tenant+"@example.com", hum, now); err != nil {
		t.Fatal(err)
	}
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error { // tenant_seat_periods: the paid webhook's row
		_, err := tx.Exec(ctx, `INSERT INTO tenant_seat_periods (tenant_id, period_start, seats_users, seats_bots, checkout_id, amount_cents, paid_at)
			VALUES ($1, date_trunc('month', now())::date, 1, 1, $2, 100, now())`, s.tenant, co.ID)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error { // rbac_roles: a tenant's own role (025 phase 2 shape)
		_, err := tx.Exec(ctx, `INSERT INTO rbac_roles (role_id, tenant_id, description) VALUES ($1, $2, 'cross-tenant seed')`,
			"r_"+strings.ReplaceAll(s.tenant, "-", "_"), s.tenant)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// issue_labels, issues, issue_counters (rdb 0047): one labelled issue.
	bug, err := pg.CreateIssueLabel(ctx, IssueLabel{TenantID: s.tenant, Name: "bug", CreatedBy: hum}, now)
	if err != nil {
		t.Fatal(err)
	}
	// topic_labels, message_labels (rdb 0361, spec 187 S11): the same label
	// on the seeded topic and its message, through the store API.
	if err := pg.AddTopicLabel(ctx, s.tenant, s.taskID, bug.LabelID, hum, now); err != nil {
		t.Fatal(err)
	}
	if err := pg.AddMessageLabel(ctx, s.tenant, s.msgID, bug.LabelID, hum, now); err != nil {
		t.Fatal(err)
	}
	iss, err := pg.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: s.tenant, Title: "issue " + s.tenant, Labels: []string{"bug"},
		TaskID: uuid4(), CreatedBy: hum, Parent: testEpic(t, pg, s.tenant, now)}, now)
	if err != nil {
		t.Fatal(err)
	}
	// issue_opens (rdb 0185, SPL-1559): the member opened that issue.
	if err := pg.MarkIssueOpened(ctx, s.tenant, hum, iss.Number, now); err != nil {
		t.Fatal(err)
	}
	// issue_discussion_closes (rdb 0282, SPL-5284): the kept status of an
	// issue its discussion's archive closed. A raw row under inTenant: the
	// census needs the row, not the issue's status change.
	if err := pg.inTenant(ctx, s.tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO issue_discussion_closes (tenant_id, number, task_id, op, prev_status, closed_at, closed_by)
			VALUES ($1, $2, $3::uuid, 'archive', 'wip', $4, $5)`, s.tenant, iss.Number, uuid4(), now, hum)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// workspace_use_minutes (rdb 0289, SPL-5709): one counted minute.
	if _, err := pg.RecordUseMinute(ctx, s.tenant, hum, now); err != nil {
		t.Fatal(err)
	}
	// member_clones (rdb 0088, specs/054): a technical clone human of the
	// seeded member and its act-as row, so the table holds a row for both
	// tenants. humans is hub-wide (no RLS); the clone row is tenant-scoped.
	var cloneHum string
	if err := pg.pool.QueryRow(ctx, `INSERT INTO humans (display_name, technical, created_at)
		VALUES ($1, true, $2) RETURNING human_id`, "clone of "+hum, now).Scan(&cloneHum); err != nil {
		t.Fatal(err)
	}
	if err := pg.inTenant(ctx, s.tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO member_clones
			(clone_hum, tenant_id, target_hum, created_by, role, expires_at)
			VALUES ($1, $2, $3, $4, 'developer', $5)`,
			cloneHum, s.tenant, hum, hum, now.Add(time.Hour))
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// agent_join_tokens (rdb 0119, specs/073): one open token minted by the
	// seeded member for itself; the hash is unique per tenant.
	if err := pg.inTenant(ctx, s.tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO agent_join_tokens (token_hash, tenant_id, created_by, for_human, expires_at)
			VALUES (encode(sha256(convert_to($1, 'UTF8')), 'hex'), $1, $2, $2, $3)`, s.tenant, hum, now.Add(time.Hour))
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// member_activity (rdb 0091, CLE-77799): one audit row for the seeded
	// member, so the every-table cross-tenant gate holds a row for both tenants.
	if err := pg.AppendMemberActivity(ctx, MemberActivity{TenantID: s.tenant, SubjectHum: hum, ActorHum: hum, Kind: "role_changed", Detail: "developer", CreatedAt: now}); err != nil {
		t.Fatal(err)
	}
	// read_marks (rdb 0098, CLE-77930): one channel mark of the seeded member.
	if err := pg.SaveReadMarks(ctx, s.tenant, hum, map[string]ReadMark{"ch:lobby": {At: now, MsgID: "m"}}, now); err != nil {
		t.Fatal(err)
	}
	// flow_watches + flow_events (rdb 0104, spec 062): the seeded member
	// watches the seeded thread and has one event on the seeded message.
	if err := pg.inTenant(ctx, s.tenant, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `INSERT INTO flow_watches (tenant_id, task_id, member_id, since) VALUES ($1, $2, $3, $4)`,
			s.tenant, s.taskID, hum, now); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `INSERT INTO flow_events (tenant_id, member_id, msg_id, task_id, kind, at, expires_at)
			VALUES ($1, $2, $3, $4, 'reply', $5, $6) ON CONFLICT DO NOTHING`, s.tenant, hum, s.msgID, s.taskID, now, now.Add(time.Hour))
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// agent_lifecycle_config + agent_lifecycle_events (rdb 0105, spec 063):
	// one patched key (which also appends the config_change event).
	if _, _, err := pg.PatchAgentLifecycleConfig(ctx, s.tenant, LifecyclePatch{"notes_tail_lines": 20}, hum, now); err != nil {
		t.Fatal(err)
	}
	// wui_perf_samples (rdb 0106, spec 066): one sample.
	if err := pg.InsertPerfSamples(ctx, s.tenant, []PerfSample{{At: now, SessionID: uuid4(), Metric: "inp",
		ValueMs: 1, Device: "phone", Outcome: "ok"}}); err != nil {
		t.Fatal(err)
	}
	// wui_ui_feature_counts (rdb 0365, SPL-7607): one day's count.
	if err := pg.AddUIFeatureCounts(ctx, s.tenant, now, map[string]int{"route:home": 1}); err != nil {
		t.Fatal(err)
	}
	// box_stats (rdb 0117): one load + memory sample; box_snapshots (rdb
	// 0317, spec 071 T10): its snapshot, one du directory.
	if err := pg.AppendBoxStatSnapshot(ctx, s.tenant, BoxStat{Box: "sat", WriterBox: "box-seed", At: now, CPUs: 1},
		&BoxSnapshot{TopDirs: []BoxDir{{"/var/log", "/", 1, false}}}); err != nil {
		t.Fatal(err)
	}
	// box_beats (rdb 0147, spec 102 10.2): one beat.
	if err := pg.AppendBoxBeat(ctx, s.tenant, BoxBeat{Box: "sat", BeatAt: now, PID: 1}); err != nil {
		t.Fatal(err)
	}
	// box_facts (rdb 0140): one box's fact sheet.
	if err := pg.PutBoxFacts(ctx, s.tenant, BoxFactSheet{Box: "sat", ReportedAt: now, Sheet: []byte(`{"os":{"name":"Debian GNU/Linux"}}`)}); err != nil {
		t.Fatal(err)
	}
	// human_status (rdb 0141, spec 096 L1): the seeded member is Unavailable
	// with a note. No store API yet (L2), so a row under inTenant.
	if err := pg.inTenant(ctx, s.tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO human_status (tenant_id, human_id, status, note, until_at, set_by)
			VALUES ($1, $2, 'unavailable', $3, $4, $2)`, s.tenant, hum, "in a meeting", now.Add(time.Hour))
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// calendar_events (rdb 0125, spec 089 T003): one public event of the
	// seeded member.
	ev, err := pg.CreateCalendarEvent(ctx, s.tenant, CalendarEvent{Title: "release", Kind: "release", StartsAt: now,
		EndsAt: now.Add(time.Hour), CreatorType: "human", CreatorID: hum}, now)
	if err != nil {
		t.Fatal(err)
	}
	// calendar_guests (rdb 0139, spec 097 T002): the seeded member is the
	// guest of that event. No store API yet (T007), so a row under inTenant.
	if err := pg.inTenant(ctx, s.tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO calendar_guests (tenant_id, event_id, guest_type, guest_id, invited_by)
			VALUES ($1, $2, 'human', $3, $3)`, s.tenant, ev.ID, hum)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// calendar_tags (rdb 0296, spec 097 11.3 row T1, SPL-5883): one tag of
	// the workspace's catalogue. No store API yet (T2), so a row under inTenant.
	if err := pg.inTenant(ctx, s.tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO calendar_tags (tenant_id, tag_id, name, color, created_by)
			VALUES ($1, '0000000a', $2, 'sage', $3)`, s.tenant, "tag "+s.marker, hum)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// operator_audit (rdb 0115, spec 074): one operator action on this workspace.
	if err := pg.AppendOperatorAudit(ctx, OperatorAudit{At: now, TenantID: s.tenant, ActorTenant: "op-seed",
		ActorHum: hum, Action: AuditCreate}); err != nil {
		t.Fatal(err)
	}
	// tenant_agent_caps (rdb 0212, spec 147): one vendor cap, set by the operator.
	capOne := 1
	if _, err := pg.SetAgentCaps(ctx, s.tenant, map[string]*int{"claude": &capOne},
		AgentCapActor{Tenant: "op-seed", Hum: hum}, now); err != nil {
		t.Fatal(err)
	}
	// workspace_cluster_shares, cluster_share_waiting (rdb 0450, spec 199), written by the operator.
	if _, err := pg.asOperator2(ctx, `WITH w AS (INSERT INTO cluster_share_waiting (tenant_id, published_at) VALUES ($1, now()))
		INSERT INTO workspace_cluster_shares (tenant_id, updated_by) VALUES ($1, 'HUM-1')`, s.tenant); err != nil {
		t.Fatal(err)
	}
	// software_projects, workspace_repos (rdb 0266, spec 143 row B-1): one of
	// each, written by the operator. The slug is per tenant: it is unique
	// across workspaces.
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `INSERT INTO software_projects (tenant_id, project_slug, name, is_default)
			VALUES ($1, 'web-shop', 'Web shop', true)`, s.tenant); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `INSERT INTO workspace_repos (tenant_id, repo_slug, project_slug, repo_web_url)
			VALUES ($1, $2, 'web-shop', 'https://example.com/repo')`, s.tenant, "csitea/repo-"+s.tenant)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// release_notes, estate_deploys (the contract, spec 143 row B-3): one commit of
	// that repo and one deploy of it, written by the operator.
	noteSHA := randSHA()
	if err := pg.PutReleaseNotes(ctx, s.tenant, "csitea/repo-"+s.tenant, []ReleaseNote{noteOK(noteSHA, "", now)}, now); err != nil {
		t.Fatal(err)
	}
	// commit_human_time (rdb 0295, spec 107 T071): that commit's human
	// minutes of one day, written by the operator (the hours sweep, T075).
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO commit_human_time (tenant_id, repo_slug, sha, day_bucket, currency, issue_key, minutes, amount_micros)
			VALUES ($1, $2, $3, $4::date, 'EUR', 'SPL-1', 30, 30000000)`, s.tenant, "csitea/repo-"+s.tenant, noteSHA, now.Format("2006-01-02"))
		if err != nil {
			return err
		}
		// commit_token_burn (rdb 0449, spec 143 T070): that commit's tokens
		_, err = tx.Exec(ctx, insertBurn, s.tenant, "csitea/repo-"+s.tenant, noteSHA, "claude", "slice", 1, 0, now, "push_log")
		return err
	}); err != nil {
		t.Fatal(err)
	}
	if _, _, err := pg.PutEstateDeploy(ctx, EstateDeploy{TenantID: s.tenant, RepoSlug: "csitea/repo-" + s.tenant,
		Env: "dev", Component: "hub", Version: "v1.0.0", CommitSHA: randSHA(), Status: "success"}); err != nil {
		t.Fatal(err)
	}
	// box_locks, box_lock_audit (rdb 0213, spec 025 box owner lock): one
	// signed lock of the seeded member, and its created audit row.
	if err := pg.CreateBoxLock(ctx, newBoxLock(s.tenant, "box-a", testLockKey(t), hum), hum, now); err != nil {
		t.Fatal(err)
	}
	// topic_priorities (rdb 0215, spec 150 row B1): the seeded topic at 2.
	if _, err := pg.SetTopicPriority(ctx, s.tenant, s.taskID, 2, hum, now); err != nil {
		t.Fatal(err)
	}
	// topic_tags, topic_tag_links, topic_tag_stamps (rdb 0328, spec 196 T1):
	// one tag on the seeded topic writes all three.
	if _, err := pg.AddTopicTag(ctx, s.tenant, s.taskID, "release-notes", hum, now); err != nil {
		t.Fatal(err)
	}
	// message_tag_stamps (rdb 0423, spec 212 M1): one tag on the seeded
	// message writes its lock row (and a kind 'message' link).
	if _, err := pg.AddMessageTag(ctx, MessageTagWrite{Tenant: s.tenant, MsgID: s.msgID, Raw: "release-notes", By: hum, At: now}); err != nil {
		t.Fatal(err)
	}
	// topic_free_requests (rdb 0356, spec 186 7.1.9): one free-up request
	// through the store API (topic_free_test.go).
	if _, err := pg.SetTopicFree(ctx, s.tenant, s.taskID, TopicFreeAll, hum, now); err != nil {
		t.Fatal(err)
	}
	// topic_pauses, topic_pause_issues (rdb 0297, spec 179 row B1): a paused
	// topic and an issue it holds. Raw rows under inTenant: the census needs
	// the rows, not the issue's status change.
	if err := pg.inTenant(ctx, s.tenant, func(tx pgx.Tx) error {
		pausedTask := uuid4()
		if _, err := tx.Exec(ctx, `INSERT INTO topic_pauses (tenant_id, task_id, paused_by, paused_at)
			VALUES ($1, $2::uuid, $3, $4)`, s.tenant, pausedTask, hum, now); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `INSERT INTO topic_pause_issues (tenant_id, number, task_id, prev_status, paused_at, paused_by)
			VALUES ($1, $2, $3::uuid, 'todo', $4, $5)`, s.tenant, iss.Number, pausedTask, now, hum)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// topic_loops (rdb 0301, spec 182 row L1) and topic_loop_runs (rdb 0368, spec 182 v0.18):
	// one silent loop and one silent run on the seeded topic.
	tloop, err := pg.AddTopicLoop(ctx, s.tenant, TopicLoop{TaskID: s.taskID, Prompt: "p", Triggers: []string{LoopAfterAgentReply},
		Silent: true, SetBy: hum, SetAt: now})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := pg.AddTopicLoopRun(ctx, s.tenant, TopicLoopRun{LoopID: tloop.LoopID, TaskID: s.taskID,
		AgentID: "c-9", PromptMsgID: uuid4(), StartedAt: now, PromptText: "p"}); err != nil {
		t.Fatal(err)
	}
	// channel_loops, channel_loop_state (rdb 0338, spec 182 row C1): one
	// loop on the seeded channel and its awaited agent on the seeded topic.
	cloop, err := pg.AddChannelLoop(ctx, s.tenant, ChannelLoop{ChannelID: ChannelLobby, Prompt: "p",
		Triggers: []string{LoopAfterAgentReply}, SetBy: hum, SetAt: now})
	if err != nil {
		t.Fatal(err)
	}
	if err := pg.SetChannelLoopAwaiting(ctx, s.tenant, cloop.LoopID, s.taskID, "c-9", now.Add(time.Hour)); err != nil {
		t.Fatal(err)
	}
	// dm_agents (rdb 0228, spec 151 T001): one agent the seeded member added
	// to their DM with another person.
	dmPair, err := NewDMPair(DMEnd{hum, "box-wui"}, DMEnd{"HUM-dm-peer", "box-wui"})
	if err != nil {
		t.Fatal(err)
	}
	if err := pg.AddDMAgent(ctx, s.tenant, dmPair, DMEnd{"c-9", "box-a"}, hum, now); err != nil {
		t.Fatal(err)
	}
	// repo_doc_edits, repo_doc_authors, repo_doc_author_notices (rdb 0142,
	// spec 075 repo-edit T02): one queued edit of the seeded member, their
	// git identity and its consent. No store API yet (T06), so rows under inTenant.
	if err := pg.inTenant(ctx, s.tenant, func(tx pgx.Tx) error {
		email := hum + "@example.com"
		if _, err := tx.Exec(ctx, `INSERT INTO repo_doc_edits (edit_id, tenant_id, human_id, actor_kind, path, base_blob,
			overlay_key, text_sha256, author_name, author_email, author_source, status, next_try_at, first_saved_at)
			VALUES ($1::uuid, $2, $3, 'member', 'README.md', 'blob0', '.edits/README.md/' || $1 || '.md', 'sha0',
			'FirstName LastName', $4, 'signin', 'queued', $5, $5)`, uuid4(), s.tenant, hum, email, now); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `INSERT INTO repo_doc_authors (tenant_id, human_id, git_name, git_email)
			VALUES ($1, $2, 'FirstName LastName', $3)`, s.tenant, hum, email); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `INSERT INTO repo_doc_author_notices (tenant_id, human_id, git_name, git_email)
			VALUES ($1, $2, 'FirstName LastName', $3)`, s.tenant, hum, email)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// topic_heads, topic_head_parts (rdb 0144, spec 099): the triggers write
	// them from the messages above. topic_head_tenants is the backfill mark,
	// which only topic_head_backfill sets: one row under inTenant.
	if _, err := pg.execTenant(ctx, s.tenant, `INSERT INTO topic_head_tenants (tenant_id, backfilled_at) VALUES ($1, $2)`,
		s.tenant, now); err != nil {
		t.Fatal(err)
	}
	// hours_minutes, hours_entries, hours_periods (rdb 0151, spec 107): one
	// row of each for the seeded member (hours_rls_test.go).
	if err := seedHours(ctx, pg, s.tenant, hum, now); err != nil {
		t.Fatal(err)
	}
	// member_hourly_prices (rdb 0295, spec 107 T071): the seeded member's
	// price, set by the biz owner. No store API yet (T072).
	if _, err := pg.execTenant(ctx, s.tenant, `INSERT INTO member_hourly_prices (tenant_id, member_id, valid_from, amount_micros, currency, set_by)
		VALUES ($1, $2, $3::date, 60000000, 'EUR', 'HUM-owner')`, s.tenant, hum, now.Format("2006-01-02")); err != nil {
		t.Fatal(err)
	}
	// hours_days, hours_changes, hours_adjustments, hours_ops (rdb 0215,
	// spec 107 v2 T022): one row of each for the seeded member
	// (hours_record_rls_test.go).
	if err := seedHoursRecord(ctx, pg, s.tenant, hum, now); err != nil {
		t.Fatal(err)
	}
	// hours_standard_days, hours_jobs, hours_crews, hours_crew_members,
	// hours_plan, hours_holidays (rdb 0215, spec 107 v2 T021): one row of
	// each (hours_v2_rls_test.go).
	if err := seedHoursV2Plan(ctx, pg, s.tenant, hum, now); err != nil {
		t.Fatal(err)
	}
	// hours_terminals, hours_member_pins (rdb 0222, spec 107 v2 T065): one
	// terminal and the seeded member's PIN (hours_terminals_rls_test.go).
	if err := seedHoursTerminals(ctx, pg, s.tenant, hum); err != nil {
		t.Fatal(err)
	}
	// tenant_role_grants (rdb 0223, spec 152 row B1): one changed cell. No
	// store API yet (B3), so a raw row under inTenant.
	if err := pg.inTenant(ctx, s.tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO tenant_role_grants (tenant_id, role_id, permission_id, granted, set_by)
			VALUES ($1, 'developer', 'agents.start', false, $2)`, s.tenant, hum)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// workspace_doc, workspace_doc_item, workspace_doc_rev_log (rdb 0157,
	// spec 113 T001): a doc with its root and one rev-log entry, then its
	// workspace_doc_node pair. No store API
	// yet (T002), so raw rows under inTenant.
	if err := pg.inTenant(ctx, s.tenant, func(tx pgx.Tx) error {
		var doc string
		ns := testDocNS(ctx, t, tx, s.tenant)
		if err := tx.QueryRow(ctx, `INSERT INTO workspace_doc (tenant_id, namespace_id, title, rev) VALUES ($1, $2, 'seed', 1) RETURNING id::text`,
			s.tenant, ns).Scan(&doc); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `INSERT INTO workspace_doc_item (tenant_id, doc_id, parent_id, ord) VALUES ($1, $2, NULL, 1)`,
			s.tenant, doc); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `INSERT INTO workspace_doc_rev_log (tenant_id, doc_id, rev, op, actor) VALUES ($1, $2, 1, '{"kind":"create"}', $3)`,
			s.tenant, doc, hum); err != nil {
			return err
		}
		// workspace_doc_node (rdb 0165, spec 120): the hidden root (1, 4) and
		// the doc's node (2, 3). No store API yet, so raw rows.
		if _, err := tx.Exec(ctx, `WITH r AS (INSERT INTO workspace_doc_node (tenant_id, namespace_id, lft, rgt, kind) VALUES ($1, $3, 1, 4, 'root') RETURNING id)
			INSERT INTO workspace_doc_node (tenant_id, namespace_id, lft, rgt, parent_id, parent_kind, kind, doc_id) SELECT $1, $3, 2, 3, r.id, 'root', 'doc', $2::uuid FROM r`,
			s.tenant, doc, ns); err != nil {
			return err
		}
		// workspace_doc_acl (rdb 0192, spec 137 T021): one grant on the doc's
		// node. No store API yet, so a raw row.
		if _, err := tx.Exec(ctx, `INSERT INTO workspace_doc_acl (tenant_id, node_id, subject, action)
			SELECT $1, id, 'role:tester', 'read' FROM workspace_doc_node WHERE tenant_id = $1 AND doc_id = $2::uuid`,
			s.tenant, doc); err != nil {
			return err
		}
		// workspace_doc_media, workspace_doc_gone (rdb 0306, spec 190 D1):
		// one media row of the doc and one deleted doc's tombstone (no FK).
		if _, err := tx.Exec(ctx, `INSERT INTO workspace_doc_media (tenant_id, doc_id, sha256, ext, kind, bytes, created_by)
			VALUES ($1, $2, repeat('a', 64), 'mp4', 'video', 1, $3)`, s.tenant, doc, hum); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `INSERT INTO workspace_doc_gone (tenant_id, doc_id) VALUES ($1, gen_random_uuid())`, s.tenant); err != nil {
			return err
		}
		// workspace_doc_item_snap, workspace_doc_version (rdb 0391, spec 205
		// V1): one section snapshot and one sealed version pointing at it.
		// No store API yet (V2), so raw rows.
		if err := seedDocVersion(ctx, tx, s.tenant, doc); err != nil {
			return err
		}
		// workspace_doc_translation (rdb 0410, spec 202 L1): a Finnish
		// translation of the doc, itself a node-less doc. Raw rows, as the
		// store call needs doc_locales and a human session.
		var tr string
		if err := tx.QueryRow(ctx, `INSERT INTO workspace_doc (tenant_id, namespace_id, title, rev, lang) VALUES ($1, $2, 'seed fi', 1, 'fi') RETURNING id::text`,
			s.tenant, ns).Scan(&tr); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `INSERT INTO workspace_doc_item (tenant_id, doc_id, parent_id, ord) VALUES ($1, $2, NULL, 1)`,
			s.tenant, tr); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `INSERT INTO workspace_doc_translation (tenant_id, source_doc_id, lang, doc_id, source_rev, source_item_rev, made_by)
			VALUES ($1, $2, 'fi', $3, 1, 0, 'gct')`, s.tenant, doc, tr); err != nil {
			return err
		}
		// workspace_doc_namespace (rdb 0349, spec 137 namespaces.md): the doc
		// insert above made the default namespace; one old-slug redirect to it.
		_, err := tx.Exec(ctx, `INSERT INTO workspace_doc_namespace_alias (tenant_id, old_path, namespace_id)
			SELECT $1, 'old-slug', id FROM workspace_doc_namespace WHERE tenant_id = $1 AND is_default`, s.tenant)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// spec_sync_map (rdb 0208, spec 145 T002): one row linked to the seeded
	// issue and doc. No store API yet (T031, T041), so a raw row under
	// inTenant (spec_sync_schema_test.go).
	var seedDoc string
	if err := pg.inTenant(ctx, s.tenant, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, `SELECT id::text FROM workspace_doc WHERE tenant_id = $1 AND title = 'seed'`, s.tenant).Scan(&seedDoc)
	}); err != nil {
		t.Fatal(err)
	}
	if err := seedSpecSync(ctx, pg, s.tenant, iss.Number, seedDoc); err != nil {
		t.Fatal(err)
	}
	// dedicated_agents (rdb 0219, spec 144 T001): one agent bound to the
	// seeded channel. No store API yet (T002), so a raw row under inTenant
	// (csi-spl-rdb/src/bash/tests/dedicated-agents-rls.tst.sh).
	if err := pg.inTenant(ctx, s.tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO dedicated_agents (tenant_id, agent_id, box_id, scope_type, scope_id, bound_by)
			VALUES ($1, 'c-100', 'box-a', 'channel', $2, 'HUM-1')`, s.tenant, s.channelID)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// tenant_agent_split_kind (rdb 0163, spec 115 RDB-1): the secret kind,
	// claude 100 with mistral the backup. No store API yet (HUB-1), so raw
	// rows under inTenant.
	if err := pg.inTenant(ctx, s.tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO tenant_agent_split_kind (tenant_id, kind, vendor, weight, is_backup)
			VALUES ($1, 'secret', 'claude', 100, false), ($1, 'secret', 'mistral', 0, true)`, s.tenant)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// tenant_review_policy (rdb 0352, spec 115 section 13, SPL-7253): one
	// workspace policy row through the store API.
	if err := pg.SetReviewPolicy(ctx, s.tenant, ReviewPolicy{SameVendorFallback: true, ExceptionHours: 12, UpdatedBy: "HUM-1"}, now); err != nil {
		t.Fatal(err)
	}
	// cost_lines (rdb 0166, spec 123 lane 1): one workspace row. No store
	// API yet (lane 2), so a raw row under inTenant (cost_lines_rls_test.go).
	if err := seedCostLine(ctx, pg, s.tenant, "2026-10-01", "hand"); err != nil {
		t.Fatal(err)
	}
	// embed_customers, embed_visitors (rdb 0169, spec 121 T101): one embed
	// and one visitor in the seeded channel. No store API yet (T102), so raw
	// rows under inTenant (channel_scope_rls_test.go).
	if err := seedEmbedVisitor(ctx, pg, s.tenant, s.channelID); err != nil {
		t.Fatal(err)
	}
	// usage_events, token_budgets (rdb 0171, spec 121 T301): one ledger row
	// and the workspace budget. No store API yet (T302, T304), so raw rows
	// under inTenant (usage_rls_test.go).
	if err := seedUsage(ctx, pg, s.tenant); err != nil {
		t.Fatal(err)
	}
	// price_plans, price_plan_lines (rdb 0302, spec 181 B1): the private-VM
	// plan through the store API (price_plans_test.go).
	if err := seedPricePlan(ctx, pg, s.tenant); err != nil {
		t.Fatal(err)
	}
	// workspace_orders (rdb 0314, spec 181 B2): one order row. The store
	// API makes its own tenant, so a raw row under inTenant
	// (payments_order_test.go).
	if err := seedWorkspaceOrder(ctx, pg, s.tenant); err != nil {
		t.Fatal(err)
	}
	// private_workspace_invoices (rdb 0315, spec 181 B12): one month's
	// invoice through the store API (invoices_test.go).
	if err := seedInvoice(ctx, pg, s.tenant); err != nil {
		t.Fatal(err)
	}
	// workspace_cancellations (rdb 0319, spec 181 B9): one row, raw in the
	// operator scope: the store cancel would revoke the seeded pins.
	if err := seedWorkspaceCancel(ctx, pg, s.tenant); err != nil {
		t.Fatal(err)
	}
	// workspace_deletion_journal (rdb 0414, spec 203 3.5): one journal row,
	// raw in the operator scope, the only scope that reads or writes it.
	if err := seedDeletionJournal(ctx, pg, s.tenant); err != nil {
		t.Fatal(err)
	}
	// workspace_vendor_keys, _boxes, _audit (rdb 0174, spec 127 D1): one fake
	// key, one approved box, one audit row. No store API yet (H1, H2), so raw
	// rows under inTenant (vendor_keys_rls_test.go).
	if err := seedVendorKeys(ctx, pg, s.tenant); err != nil {
		t.Fatal(err)
	}
	// workspace_vendor_login_audit, _labels, _pending (rdb 0336, spec 192
	// L2): one row each through the store API (vendor_logins_test.go).
	if err := seedVendorLogins(ctx, pg, s.tenant, now); err != nil {
		t.Fatal(err)
	}
	// auth_replica_boxes, _blobs, _audit (rdb 0386, SPL-7854): one trust,
	// one sealed copy of fake bytes, one audit row through the store API
	// (auth_replica_test.go).
	if err := seedAuthReplica(ctx, pg, s.tenant, now); err != nil {
		t.Fatal(err)
	}
	// workspace_kind_pauses (rdb 0341, spec 192 L5): one box pause through
	// the store API (fleet_load_test.go).
	if _, err := pg.SetFleetLoad(ctx, s.tenant, FleetLoadPatch{Now: now, BoxPauses: map[string]map[string]*KindPause{
		"claude": {"box-a": {Until: now.Add(time.Hour), Reason: "seed", Box: "box-a"}}}}); err != nil {
		t.Fatal(err)
	}
	// sql_query_audit (rdb 0203, spec 143 T002): one audit row. No store API
	// yet (T03x), so a raw row under inTenant (reporting_schema_test.go).
	if err := seedSQLAudit(ctx, pg, s.tenant); err != nil {
		t.Fatal(err)
	}
	// marketing_channels, _channel_tokens, _posts, _post_events (rdb 0187,
	// spec 090, SPL-1634): one connected channel with one scheduled post.
	if _, err := seedMarketing(ctx, pg, s.tenant); err != nil {
		t.Fatal(err)
	}
	// a linkedin_page channel (rdb 0277, spec 090 T041, SPL-5258): a LinkedIn
	// Company Page with its sealed bundle, through the store API.
	if _, err := pg.ConnectMarketingChannel(ctx, MarketingChannel{Tenant: s.tenant, Platform: MarketingPlatformLinkedInPage,
		AccountRef: "1001", AccountType: "page", AccountName: "Page " + s.marker, DelegatedBy: hum},
		MarketingToken{Ciphertext: "v1.sealed.page." + s.tenant, KMSKeyID: "kms/key/1"}, now); err != nil {
		t.Fatal(err)
	}
	// marketing_drafts (rdb 0274, spec 090 section 22, SPL-5240): one draft
	// carrying the marker, through the store API.
	if _, err := pg.CreateMarketingDraft(ctx, MarketingDraft{Tenant: s.tenant, AuthorID: hum, Body: "draft " + s.marker}, now); err != nil {
		t.Fatal(err)
	}
	// gcal_connections, gcal_event_map (rdb 0217, spec 149 B1, SPL-3123): the
	// seeded member's Google connection and the calendar event it synced. No
	// store API yet (B2), so raw rows under inTenant.
	if err := seedGcal(ctx, pg, s.tenant, hum, ev.ID); err != nil {
		t.Fatal(err)
	}
	// contacts_sync (rdb 0226, spec 154 B1): the seeded member's binding on
	// that Google connection (its FKs: gcal_connections and the membership
	// Admit wrote). No store API yet (B2), so a raw row under inTenant.
	if err := pg.inTenant(ctx, s.tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO contacts_sync (human_id, tenant_id) VALUES ($1, $2)`, hum, s.tenant)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// file_streams, file_stream_lines (rdb 0237, spec 160 B2, SPL-3888): box-a
	// (pinned above) announces one stream and pushes one line carrying the
	// marker, through the store API.
	if err := seedFileStreams(ctx, pg, s.tenant, s.marker, now); err != nil {
		t.Fatal(err)
	}
	// workspace_events (rdb 0240, spec 162 B3, SPL-4167): one row carrying
	// the marker, through the store API.
	if _, err := pg.AddWorkspaceEvent(ctx, s.tenant, LogEvent{Kind: LogKindMemberInvited, Message: "invited " + s.marker}, now); err != nil {
		t.Fatal(err)
	}
	// marketing_metric_samples, _definitions (rdb 0244, spec 163 B1,
	// SPL-4250): one sample and one definition, through the store API.
	if _, err := pg.AddMarketingMetricSample(ctx, s.tenant, mktSample("impressions", "1", now), now); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.AddMarketingMetricDefinition(ctx, s.tenant, MarketingMetricDefinition{Metric: "ctr", Formula: s.marker}, now); err != nil {
		t.Fatal(err)
	}
	// income_invoices (rdb 0259, SPL-4697): one invoice, through the store API.
	inc := IncomeInvoice{InvoiceNo: s.marker, Payer: "ACME", Period: "2026-01", IssueDate: "2026-01-31", DueDate: "2026-01-31",
		Hours: 1, UnitPrice: 1, Net: 1, VatPct: 0, Vat: 0, Total: 1, Currency: "EUR"}
	if _, _, err := pg.UpsertIncomeInvoices(ctx, s.tenant, []IncomeInvoice{inc}); err != nil {
		t.Fatal(err)
	}
	// channel_move_journal, channel_move_steps (rdb 0249, spec 169 T2,
	// SPL-4580): one journal row and its P1 step. No store API yet (T5),
	// so raw rows under inTenant.
	if err := seedChannelMove(ctx, pg, s.tenant, s.channelID, s.marker); err != nil {
		t.Fatal(err)
	}
	// netvisor_settings, _snapshots, _forecast_items, _card_cost_lines (rdb
	// 0255, spec 125 B4, SPL-4721): the seeded member owns the workspace's
	// Netvisor data and one snapshot, through the store API.
	if err := pg.NetvisorSetOwner(ctx, s.tenant, hum, "operator", now); err != nil {
		t.Fatal(err)
	}
	snap := nvsSnap(now)
	snap.Items[0].Label = s.marker
	if _, err := pg.NetvisorIngest(ctx, s.tenant, snap); err != nil {
		t.Fatal(err)
	}
	// tax_snapshots, tax_documents (rdb 0326, spec 143 taxes-tab.md S1,
	// SPL-6438): one invented snapshot of one document, through the store API.
	if _, err := pg.TaxIngest(ctx, s.tenant, taxSnap(now, s.marker)); err != nil {
		t.Fatal(err)
	}
	// saved_views (rdb 0407, spec 209 R2, SPL-8626): one view of svOwner. No
	// store API yet (row A2), so a raw row in the owner's scope.
	if err := crossScope(ctx, pg, "saved_views", s.tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, svInsert, s.tenant, svOwner, uuid4(), s.marker)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// account_transactions (rdb 0443, spec 125 section 12, SPL-9927): one
	// invented row of atOwner, raw in the owner's scope (no store API).
	if err := crossScope(ctx, pg, "account_transactions", s.tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, atInsert, s.tenant, atOwner, s.marker)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// drive_uploads, drive_upload_events (rdb 0428, spec 194 B3, SPL-9141):
	// one queued upload of an invented file, through the store API (it
	// writes the queue event too).
	if _, _, err := pg.QueueDriveUpload(ctx, s.tenant, driveQueueReq(driveFile(s.marker), ""), now); err != nil {
		t.Fatal(err)
	}
	// milestones (rdb 0451, spec 112 13.3.1): one milestone carrying the
	// marker. No store API yet (STORE-2), so a raw row under inTenant.
	if err := pg.inTenant(ctx, s.tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, msInsert, s.tenant, s.marker)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	// tenant_agent_model and agent_model_reading (rdb 0309, spec 184 row H1):
	// one default-model cell and one box reading per tenant.
	if err := pg.SetAgentModels(ctx, s.tenant, AgentModelPatch{By: "HUM-1",
		Set: []AgentModel{{Vendor: "claude", Kind: "*", Model: "opus"}}}, now); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.PutAgentModelReading(ctx, s.tenant, AgentModelReading{Box: "box-a", Vendor: "claude",
		CLIVersion: "1.0.0", Models: []string{"opus"}, ReadAt: now}); err != nil {
		t.Fatal(err)
	}
	// scheduled_tasks, scheduled_task_runs (rdb 0331, spec 187 S1, SPL-6560):
	// one daily task named with the marker and one run of it, through the
	// store API.
	task, err := pg.CreateTask(ctx, ScheduledTask{TenantID: s.tenant, Level: TaskLevelWorkspace, Name: s.marker,
		OwnerID: hum, Template: "stale_issues", ScopeObject: "issue", ScopeQuery: "status:wip", TriggerKind: "daily",
		Trigger: TaskTriggerSpec{AtTime: "09:00"}, TZ: "Europe/Helsinki", ActionKind: "notify",
		Action: TaskActionSpec{MentionAssignee: true}, NextDueAt: now, CreatedBy: hum, CreatedAt: now})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := pg.StartRun(ctx, TaskRun{TenantID: s.tenant, TaskID: task.TaskID, Cause: now.Format(time.RFC3339),
		StartedAt: now}); err != nil {
		t.Fatal(err)
	}
	// message_revocations, box_revokes (rdb 0388, spec 195 T1, SPL-7646):
	// one revoke audit row and one queued box revoke row; no store API yet (T2, T4).
	if err := pg.inTenant(ctx, s.tenant, func(tx pgx.Tx) error {
		revID := uuid4()
		if _, err := tx.Exec(ctx, `INSERT INTO message_revocations (tenant_id, revoke_id, scope, root_msg_id, n_rows, by, at, reason)
			VALUES ($1, $2, 'card', $3, 1, $4, $5, 'seed revoke')`, s.tenant, revID, s.msgID, hum, now); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `INSERT INTO box_revokes (tenant_id, revoke_id, to_box, state, created_at)
			VALUES ($1, $2, 'box-a', 'queued', $3)`, s.tenant, revID, now)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	return s
}

// seedChannelMove writes one move journal for channel into tenant (the
// <DST>), its frozen ids carrying marker, and the journal's P1 step.
func seedChannelMove(ctx context.Context, pg *Postgres, tenant, channel, marker string) error {
	return pg.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		move := uuid4()
		if _, err := tx.Exec(ctx, `INSERT INTO channel_move_journal
			(tenant_id, move_id, mode, src_tenant_id, src_channel_id, channel_id, frozen, go_msg_id, started_by)
			VALUES ($1, $2, 'move', 't-src', $3, $3, jsonb_build_object('channel', $4::text), $5, 'HUM-10')`,
			tenant, move, channel, marker, uuid4()); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `INSERT INTO channel_move_steps (tenant_id, move_id, channel_id, step) VALUES ($1, $2, $3, 'P1')`,
			tenant, move, channel)
		return err
	})
}

// seedFileStreams announces stream "app" of box-a in tenant and records one
// line of text there; then box-a's folder and one web glob (rdb 0242).
func seedFileStreams(ctx context.Context, pg *Postgres, tenant, text string, now time.Time) error {
	lim := FileStreamLimits{MaxWorkspaces: 1 << 20} // the test database keeps other runs' streams
	in := []wire.FileStreamAnnounced{{StreamKey: "app", Path: "/var/log/app.log", State: wire.FileStreamFollowing}}
	if _, err := pg.AnnounceFileStreams(ctx, tenant, "box-a", in, lim, now); err != nil {
		return err
	}
	if _, err := pg.RecordFileStreamLines(ctx, tenant, "box-a", wire.FileStreamsPushFrame{StreamKey: "app",
		Lines: []wire.FileStreamLine{{Seq: 1, At: now, Text: "file line " + text}}}, lim, now); err != nil {
		return err
	}
	// file_stream_globs, file_stream_glob_audit, file_stream_folders (rdb
	// 0242, spec 160 B9, SPL-4294): box-a's folder, one glob and its add row.
	folders := []wire.FileStreamFolderReport{{Path: "/var/log", State: wire.FileStreamFolderAllowed}}
	if err := pg.ReportFileStreamGlobs(ctx, tenant, "box-a", folders, nil, now); err != nil {
		return err
	}
	if _, err := pg.AddFileStreamGlob(ctx, tenant, FileStreamGlobAdd{Box: "box-a", Key: "app", Glob: "/var/log/app*.log", Actor: "HUM-1", Max: 8}, now); err != nil {
		return err
	}
	// lane_console (rdb 0263, spec 153 3.20, SPL-4810): one watched lane of
	// box-a and its masked screen.
	if _, err := pg.DemandLaneConsole(ctx, tenant, "box-a", "c-001", "HUM-1", now.Add(time.Minute), now); err != nil {
		return err
	}
	return pg.PutLaneConsole(ctx, tenant, "box-a", LaneConsoleShot{AgentID: "c-001", Screen: "console " + text, Lines: 1}, now)
}

// seedGcal writes one Google connection for human and one map row for the
// calendar event eventID, under tenant's scope. The sealed columns hold fake
// text: no token is ever stored plain, and no test reaches Google.
func seedGcal(ctx context.Context, pg *Postgres, tenant, human, eventID string) error {
	return pg.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		var conn string
		if err := tx.QueryRow(ctx, `INSERT INTO gcal_connections (tenant_id, human_id, google_email, calendar_id,
			access_sealed, refresh_sealed, kms_key_id, access_expiry)
			VALUES ($1, $2, $3, 'cal-seed', 'sealed-a', 'sealed-r', 'fake-kms', now() + interval '1 hour')
			RETURNING connection_id::text`, tenant, human, "gcal-"+tenant+"@example.com").Scan(&conn); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `INSERT INTO gcal_event_map (connection_id, tenant_id, event_id, google_id, sync_hash)
			VALUES ($1::uuid, $2, $3::uuid, 'g-seed', repeat('0', 64))`, conn, tenant, eventID)
		return err
	})
}

// TestCrossTenantGcal: spec 149 C1 and C2. C1: rdb 0217 applied, both
// tables carry RLS, forced, and the two 0187-shape policies each. C2: tenant
// A's scope reads 0 of B's gcal rows; CONTROL (the twin): B's scope reads
// its own row, so the 0 is not an empty table.
func TestCrossTenantGcal(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	for _, tb := range []string{"gcal_connections", "gcal_event_map"} {
		var rls, forced bool
		var pols []string
		if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
			return tx.QueryRow(ctx, `SELECT c.relrowsecurity, c.relforcerowsecurity,
				ARRAY(SELECT polname::text FROM pg_policy WHERE polrelid = c.oid ORDER BY 1)
				FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
				WHERE n.nspname = current_schema() AND c.relname = $1`, tb).Scan(&rls, &forced, &pols)
		}); err != nil {
			t.Fatalf("C1 %s: %v", tb, err)
		}
		if !rls || !forced || strings.Join(pols, ",") != "operator_scope,tenant_scope" {
			t.Errorf("C1 %s: rls=%v forced=%v policies=%v, want true true [operator_scope tenant_scope]", tb, rls, forced, pols)
		}
	}
	a := seedTenantAll(t, pg)
	b := seedTenantAll(t, pg)
	read := func(scope, owner, tb string) int {
		var n int
		if err := pg.inTenant(ctx, scope, func(tx pgx.Tx) error {
			return tx.QueryRow(ctx, `SELECT count(*) FROM `+pgx.Identifier{tb}.Sanitize()+` WHERE tenant_id = $1`, owner).Scan(&n)
		}); err != nil {
			t.Fatalf("%s as %s: %v", tb, scope, err)
		}
		return n
	}
	for _, tb := range []string{"gcal_connections", "gcal_event_map"} {
		if n := read(a.tenant, b.tenant, tb); n != 0 {
			t.Errorf("C2 %s: tenant A reads %d of B's row(s), want 0", tb, n)
		}
		if n := read(b.tenant, b.tenant, tb); n != 1 {
			t.Errorf("C2 control %s: tenant B reads %d of its own row(s), want 1", tb, n)
		}
	}
}

// tenantTables lists every table with a tenant_id column, from the catalogue.
func tenantTables(t *testing.T, pg *Postgres) []string {
	t.Helper()
	var out []string
	rows, err := pg.pool.Query(context.Background(), `SELECT c.relname FROM pg_class c
		JOIN pg_namespace n ON n.oid = c.relnamespace
		JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped
		WHERE n.nspname = current_schema() AND c.relkind IN ('r', 'p') ORDER BY 1`)
	if err != nil {
		t.Fatal(err)
	}
	if err := scanRows(rows, func(r pgx.Rows) error {
		var n string
		if err := r.Scan(&n); err != nil {
			return err
		}
		out = append(out, n)
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if len(out) == 0 {
		t.Fatal("no tenant_id table in the catalogue")
	}
	return out
}

// operatorBlindTables carry no operator_scope policy, so the operator reads
// 0 of their rows (rdb 0174 workspace_vendor_keys, spec 127 4.2).
var operatorBlindTables = map[string]bool{"workspace_vendor_keys": true}

// ownerScopedTables show their rows to the workspace's Netvisor owner human
// alone (rdb 0255, spec 125 B4): the operator and the tenant alone read 0.
var ownerScopedTables = map[string]bool{"netvisor_settings": true, "netvisor_snapshots": true,
	"netvisor_forecast_items": true, "netvisor_card_cost_lines": true}

// taxTables are read by a person seat and written in the tax ingest scope
// alone (rdb 0326, spec 143 taxes-tab.md): the operator and the tenant
// alone read 0, so the census reads and writes them in the ingest scope.
var taxTables = map[string]bool{"tax_snapshots": true, "tax_documents": true}

// viewOwnerTables show a row to its owner alone (rdb 0407, spec 209 R2):
// the operator and the tenant alone read 0, so the census reads and writes
// them in the scope of svOwner, the owner seedTenantAll files them under.
var viewOwnerTables = map[string]bool{"saved_views": true}

// humanOwnerTables show a row to the human named on it alone (rdb 0443
// account_transactions): the census reads and writes them as atOwner.
var humanOwnerTables = map[string]bool{"account_transactions": true}

// humanReadTables show a row to its author alone, the operator reads all
// (rdb 0445 sql_query_audit): the census reads them as the author it seeds.
var humanReadTables = map[string]string{"sql_query_audit": "HUM-1"}

// nvsOwnerOf is tenant's Netvisor owner, read in the ingest scope.
func nvsOwnerOf(ctx context.Context, pg *Postgres, tenant string) (owner string, err error) {
	err = pg.inNetvisorIngest(ctx, tenant, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, `SELECT owner_human_id FROM netvisor_settings`).Scan(&owner)
	})
	return owner, err
}

// crossScope runs fn in tenant's scope for table tb: the owner's scope for
// an owner-scoped table, else inTenant.
func crossScope(ctx context.Context, pg *Postgres, tb, tenant string, fn func(pgx.Tx) error) error {
	if taxTables[tb] {
		return pg.inTaxIngest(ctx, tenant, fn)
	}
	if viewOwnerTables[tb] {
		return pgx.BeginFunc(ctx, pg.pool, func(tx pgx.Tx) error {
			if _, err := tx.Exec(ctx, svScopeOwner, tenant, svOwner); err != nil {
				return err
			}
			return fn(tx)
		})
	}
	if h, ok := humanReadTables[tb]; ok || humanOwnerTables[tb] {
		if !ok {
			h = atOwner
		}
		return pgx.BeginFunc(ctx, pg.pool, func(tx pgx.Tx) error {
			if _, err := tx.Exec(ctx, atScopeHuman, tenant, h); err != nil {
				return err
			}
			return fn(tx)
		})
	}
	if !ownerScopedTables[tb] {
		return pg.inTenant(ctx, tenant, fn)
	}
	owner, err := nvsOwnerOf(ctx, pg, tenant)
	if err != nil {
		return err
	}
	return pg.inNetvisorOwner(ctx, tenant, owner, fn)
}

// countOf counts tenant's rows in tb as the operator (the ground truth), or
// in the tenant's own scope for a table the operator cannot read.
func countOf(t *testing.T, pg *Postgres, tb, tenant string) int {
	t.Helper()
	var n int
	run := pg.asOperator
	if operatorBlindTables[tb] || ownerScopedTables[tb] || taxTables[tb] || viewOwnerTables[tb] || humanOwnerTables[tb] {
		run = func(ctx context.Context, fn func(pgx.Tx) error) error { return crossScope(ctx, pg, tb, tenant, fn) }
	}
	if err := run(context.Background(), func(tx pgx.Tx) error {
		return tx.QueryRow(context.Background(), `SELECT count(*) FROM `+pgx.Identifier{tb}.Sanitize()+` WHERE tenant_id = $1`, tenant).Scan(&n)
	}); err != nil {
		t.Fatal(err)
	}
	return n
}

// systemReadTables let every scope READ the system tenant's rows, the repo
// docs (rdb 0191, 0192, spec 137 T020): the read census does not count them
// as another tenant's. Writes stay scoped: the write census covers them.
var systemReadTables = map[string]bool{"workspace_doc": true, "workspace_doc_item": true, "workspace_doc_node": true,
	"workspace_doc_rev_log": true, "workspace_doc_acl": true,
	"workspace_doc_namespace": true, "workspace_doc_namespace_alias": true, // rdb 0349
	"workspace_doc_version": true, "workspace_doc_item_snap": true, // rdb 0391
	"workspace_doc_translation": true} // rdb 0410

// appendOnlyTables refuse every UPDATE and DELETE outside their purge
// (rdb 0131 demo_post_audit), a tenant delete (rdb 0171 usage_events,
// rdb 0174 workspace_vendor_key_audit, rdb 0187 marketing_post_events,
// rdb 0203 sql_query_audit, rdb 0244 marketing_metric_samples and
// _definitions, rdb 0336 workspace_vendor_login_audit, rdb 0386
// auth_replica_audit, rdb 0388 message_revocations) or the retention
// prune (rdb 0215 hours_changes).
var appendOnlyTables = map[string]bool{"demo_post_audit": true, "usage_events": true, "workspace_vendor_key_audit": true,
	"marketing_post_events": true, "sql_query_audit": true, "hours_changes": true,
	"marketing_metric_samples": true, "marketing_metric_definitions": true, "workspace_vendor_login_audit": true,
	"auth_replica_audit": true, "message_revocations": true, "drive_upload_events": true}

// tenantReadOnlyTables are read in a tenant's scope and written only in the
// operator scope: their tenant_scope policy is FOR SELECT (rdb 0212
// tenant_agent_caps, spec 147 P2; rdb 0266 software_projects, workspace_repos;
// row B-3 release_notes, estate_deploys; rdb 0295 commit_human_time; rdb 0319
// workspace_cancellations). A's unscoped UPDATE / DELETE reaches
// NONE of its own rows: stronger than reaching only A's.
var tenantReadOnlyTables = map[string]bool{"tenant_agent_caps": true, "software_projects": true, "workspace_repos": true,
	"release_notes": true, "estate_deploys": true, "commit_human_time": true, "workspace_cancellations": true,
	"workspace_cluster_shares": true} // rdb 0450, spec 199

// operatorOnlyTables have an operator_scope policy and no tenant_scope one
// (rdb 0414 workspace_deletion_journal, spec 203 3.5; rdb 0449
// commit_token_burn, spec 143 8.7): A's scope reads none of its own rows
// either, and its unscoped writes reach none.
var operatorOnlyTables = map[string]bool{"workspace_deletion_journal": true, "commit_token_burn": true,
	"cluster_share_waiting": true} // rdb 0450, spec 199 2.6

// TestCrossTenantEveryTable: with A and B seeded in every tenant table, A's
// scope sees none of B's rows in any of them, and A's unscoped UPDATE /
// DELETE / a B-stamped INSERT change none of them. CONTROL: B's rows are
// there (counted as the operator), and A sees its own.
func TestCrossTenantEveryTable(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	a := seedTenantAll(t, pg)
	b := seedTenantAll(t, pg)
	tables := tenantTables(t, pg)
	before := map[string]int{}
	for _, tb := range tables {
		before[tb] = countOf(t, pg, tb, b.tenant)
		if before[tb] == 0 {
			t.Errorf("%s: seedTenantAll wrote no row for tenant B - a new tenant table must be seeded in crosstenant_test.go", tb)
		}
		if countOf(t, pg, tb, a.tenant) == 0 {
			t.Errorf("%s: no row for tenant A", tb)
		}
	}
	if t.Failed() {
		t.FailNow()
	}
	for _, tb := range tables {
		id := pgx.Identifier{tb}.Sanitize()
		err := crossScope(ctx, pg, tb, a.tenant, func(tx pgx.Tx) error {
			var other, own int
			if err := tx.QueryRow(ctx, `SELECT count(*) FILTER (WHERE tenant_id <> $1 AND NOT ($2 AND tenant_id = $3)),
				count(*) FILTER (WHERE tenant_id = $1) FROM `+id, a.tenant, systemReadTables[tb], SystemTenant).Scan(&other, &own); err != nil {
				return err
			}
			if other != 0 {
				t.Errorf("%s: A's scope reads %d row(s) of other tenants", tb, other)
			}
			if operatorOnlyTables[tb] {
				if own != 0 {
					t.Errorf("%s: A's scope reads %d of its own row(s), want 0 (operator-only table)", tb, own)
				}
			} else if own == 0 {
				t.Errorf("%s: A's scope reads none of its own rows (control)", tb)
			}
			return nil
		})
		if err != nil {
			t.Fatalf("%s read: %v", tb, err)
		}
		// Writes that forget WHERE tenant_id touch only A's rows: RETURNING
		// names every row the statement reached. Each runs in a transaction
		// that is rolled back, so A's seed stays for the next table.
		for _, w := range []string{
			`UPDATE ` + id + ` SET tenant_id = tenant_id RETURNING tenant_id`,
			`DELETE FROM ` + id + ` RETURNING tenant_id`,
		} {
			var reached, foreign int
			rolledBack := errors.New("rollback")
			err := crossScope(ctx, pg, tb, a.tenant, func(tx pgx.Tx) error {
				if err := tx.QueryRow(ctx, `WITH w AS (`+w+`) SELECT count(*), count(*) FILTER (WHERE tenant_id IS DISTINCT FROM $1) FROM w`, a.tenant).Scan(&reached, &foreign); err != nil {
					return err
				}
				return rolledBack
			})
			// rdb 0349: a workspace's default namespace is never deleted, so
			// the unscoped DELETE is refused outright, as an append-only one.
			if tb == "workspace_doc_namespace" && strings.HasPrefix(w, "DELETE") {
				if err == nil || errors.Is(err, rolledBack) || !strings.Contains(err.Error(), "workspace_doc_namespace_default") {
					t.Errorf("%s: %s from A's scope: %v, want the default namespace refusal", tb, w, err)
				}
				continue
			}
			if appendOnlyTables[tb] { // refused outright: stronger than reaching only A's rows
				if err == nil || errors.Is(err, rolledBack) || !strings.Contains(err.Error(), "append-only") {
					t.Errorf("%s: %s from A's scope: %v, want the append-only refusal", tb, w, err)
				}
				continue
			}
			if !errors.Is(err, rolledBack) {
				t.Errorf("%s: %s: %v", tb, w, err)
				continue
			}
			if tenantReadOnlyTables[tb] || operatorOnlyTables[tb] {
				if reached != 0 {
					t.Errorf("%s: %s from A's scope reached %d row(s), want 0 (operator-written table)", tb, w, reached)
				}
				continue
			}
			if foreign != 0 || reached == 0 {
				t.Errorf("%s: %s from A's scope reached %d row(s), %d not A's (want >0 and 0)", tb, w, reached, foreign)
			}
		}
		if n := countOf(t, pg, tb, b.tenant); n != before[tb] {
			t.Errorf("%s: B had %d row(s), now %d", tb, before[tb], n)
		}
		// A B-stamped row from A's scope: refused by WITH CHECK.
		var restamped int64
		err = crossScope(ctx, pg, tb, a.tenant, func(tx pgx.Tx) error {
			tag, err := tx.Exec(ctx, `UPDATE `+id+` SET tenant_id = $1 WHERE tenant_id = $2`, b.tenant, a.tenant)
			restamped = tag.RowsAffected()
			return err
		})
		if (tenantReadOnlyTables[tb] || operatorOnlyTables[tb]) && err == nil && restamped == 0 {
			continue // no tenant write reaches the table at all
		}
		if err == nil {
			t.Errorf("%s: A re-stamped its own row(s) as B's", tb)
		}
	}
}

// TestCrossTenantStoreAPI: every tenant-scoped store read called with A's
// tenant and B's ids returns nothing of B's. CONTROL: B's own call finds it.
func TestCrossTenantStoreAPI(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	now := time.Now().UTC()
	a := seedTenantAll(t, pg)
	b := seedTenantAll(t, pg)

	if ok, err := pg.HasMessage(ctx, b.tenant, b.msgID); err != nil || !ok {
		t.Fatalf("control: B's own message: %v %v", ok, err)
	}
	if ok, err := pg.HasMessage(ctx, a.tenant, b.msgID); err != nil || ok {
		t.Errorf("HasMessage(A, B's msg) = %v %v", ok, err)
	}
	if _, err := pg.NetvisorLatest(ctx, b.tenant, b.humanID, "test"); err != nil {
		t.Errorf("control: NetvisorLatest(B, B's owner) = %v", err)
	}
	if _, err := pg.NetvisorLatest(ctx, a.tenant, b.humanID, "test"); !errors.Is(err, ErrNotFound) {
		t.Errorf("NetvisorLatest(A, B's owner) = %v, want ErrNotFound", err)
	}
	if _, err := pg.NetvisorLatest(ctx, b.tenant, a.humanID, "test"); !errors.Is(err, ErrNotFound) {
		t.Errorf("NetvisorLatest(B, A's owner) = %v, want ErrNotFound", err)
	}
	if env, err := pg.TaskEnvelopes(ctx, a.tenant, b.taskID); err != nil || len(env) != 0 {
		t.Errorf("TaskEnvelopes(A, B's task) = %d %v", len(env), err)
	}
	if msgs, err := pg.ViewTopic(ctx, a.tenant, TopicMsgQuery{TaskID: b.taskID, Limit: 50, Now: now}); err != nil || len(msgs) != 0 {
		t.Errorf("ViewTopic(A, B's task) = %d %v", len(msgs), err)
	}
	if got, err := pg.ReactionsFor(ctx, a.tenant, []string{b.msgID}); err != nil || len(got) != 0 {
		t.Errorf("ReactionsFor(A, B's msg) = %v %v", got, err)
	}
	if got, err := pg.ReactionsFor(ctx, b.tenant, []string{b.msgID}); err != nil || len(got[b.msgID]) != 1 {
		t.Errorf("control: ReactionsFor(B, B's msg) = %v %v", got, err)
	}
	if st, err := pg.DeliveryState(ctx, a.tenant, b.msgID, "box-a"); err == nil && st != "" {
		t.Errorf("DeliveryState(A, B's msg) = %q", st)
	}
	if ok, err := pg.ClaimSent(ctx, a.tenant, b.msgID, "box-a", now); err == nil && ok {
		t.Error("ClaimSent(A, B's msg) claimed B's delivery")
	}
	if got, err := pg.LiveAcksOf(ctx, a.tenant, b.msgID); err != nil || len(got) != 0 {
		t.Errorf("LiveAcksOf(A, B's msg) = %v %v", got, err)
	}
	if got, err := pg.LiveAcksOf(ctx, b.tenant, b.msgID); err != nil || len(got) != 1 {
		t.Errorf("control: LiveAcksOf(B, B's msg) = %v %v", got, err)
	}
	if ok, err := pg.RecordLiveAck(ctx, LiveAck{TenantID: a.tenant, MsgID: b.msgID, Agent: "CLE-02", Box: "box-b",
		Outcome: "refused", AckedAt: now}); err == nil && ok {
		t.Error("RecordLiveAck(A, B's msg) wrote a row")
	}
	if st, _ := pg.DeliveryState(ctx, b.tenant, b.msgID, "box-a"); st != "queued" {
		t.Errorf("B's delivery after A's claim attempt: %q", st)
	}
	if ok, err := pg.ChannelKnown(ctx, a.tenant, b.channelID); err != nil || ok {
		t.Errorf("ChannelKnown(A, B's channel) = %v %v", ok, err)
	}
	if mem, err := pg.ChannelMembers(ctx, a.tenant, b.channelID); err != nil || len(mem) != 0 {
		t.Errorf("ChannelMembers(A, B's channel) = %v %v", mem, err)
	}
	if role, err := pg.MemberRole(ctx, b.humanID, a.tenant); err == nil && role != "" {
		t.Errorf("MemberRole(B's human, A) = %q", role)
	}
	if hs, err := pg.TenantHumans(ctx, a.tenant); err != nil {
		t.Fatal(err)
	} else {
		for _, h := range hs {
			if h.HumanID == b.humanID {
				t.Errorf("TenantHumans(A) lists B's human %s", b.humanID)
			}
		}
	}
	// spec 100 T6: on the index path (rdb 0143's probe) and the scan path
	// (the kill switch), as SPOOL_HUB_SEARCH_INDEX on and off.
	if !pg.hasSearchIndex(ctx) {
		t.Error("rdb 0143 spool_search_candidates not found: T6 would run the scan path twice")
	}
	for _, scanOnly := range []bool{false, true} {
		qa, qb := sq(t, b.marker, now), sq(t, b.marker, now)
		qa.ScanOnly, qb.ScanOnly = scanOnly, scanOnly
		if rs, err := pg.SearchMessages(ctx, a.tenant, qa); err != nil || len(rs) != 0 {
			t.Errorf("SearchMessages(A, B's marker) scanOnly=%v = %d %v", scanOnly, len(rs), err)
		}
		if rs, err := pg.SearchTopics(ctx, a.tenant, qa); err != nil || len(rs) != 0 {
			t.Errorf("SearchTopics(A, B's marker) scanOnly=%v = %d %v", scanOnly, len(rs), err)
		}
		if rs, err := pg.SearchMessages(ctx, b.tenant, qb); err != nil || len(rs) != 1 {
			t.Errorf("control: SearchMessages(B, B's marker) scanOnly=%v = %d %v", scanOnly, len(rs), err)
		}
	}
	if ps, err := pg.SeatPeriods(ctx, a.tenant); err != nil || len(ps) != 1 {
		t.Errorf("SeatPeriods(A) = %d %v, want A's own 1", len(ps), err)
	}
	if pins, err := pg.ListPins(ctx, a.tenant); err != nil {
		t.Fatal(err)
	} else if len(pins) != 1 {
		t.Errorf("ListPins(A) = %d pins, want A's own 1", len(pins))
	}
	if r, err := pg.Roster(ctx, a.tenant); err != nil || len(r) != 1 {
		t.Errorf("Roster(A) = %v %v", r, err)
	}
	if n, err := pg.CountMembers(ctx, a.tenant); err != nil || n != 1 {
		t.Errorf("CountMembers(A) = %d %v, want 1", n, err)
	}
	// Writes through the API with A's tenant and B's ids change nothing of B.
	if err := pg.RevokePin(ctx, a.tenant, "box-a", now.Add(time.Minute), now.Add(time.Minute)); err != nil {
		t.Fatal(err) // A revokes its OWN box-a; B's box-a must survive
	}
	if _, err := pg.GetPin(ctx, b.tenant, "box-a"); err != nil {
		t.Errorf("B's box-a pin after A revoked its own box-a: %v", err)
	}
	if err := pg.Unclaim(ctx, a.tenant, b.msgID, "box-a"); err != nil && !errors.Is(err, ErrNotFound) {
		t.Errorf("Unclaim(A, B's msg): %v", err)
	}
}
