package main

import (
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"math"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"runtime/debug"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/auth"
	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/cicdlogs"
	"github.com/csitea/csi-spl/spool-hub-api/internal/cloud"
	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/edge"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/invitemail"
	"github.com/csitea/csi-spl/spool-hub-api/internal/logging"
	"github.com/csitea/csi-spl/spool-hub-api/internal/mail"
	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/notify"
	"github.com/csitea/csi-spl/spool-hub-api/internal/payments"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/sign"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/topicpdf"
	"github.com/csitea/csi-spl/spool-hub-api/internal/translate"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
	"google.golang.org/api/idtoken"
)

// Serve limits of the hub process. The blob cache is sized for one 512 MiB
// Cloud Run instance using ~80 MiB; the http limits are the
// slow-client defence (017 FR-SEC-004).
const (
	blobCacheBytes     = 64 << 20
	blobCacheItemBytes = 4 << 20
	maxHeaderBytes     = 64 << 10
)

// applyRuntimeLimits sets GOMAXPROCS and the soft memory limit from cnf
// (SPOOL_HUB_GOMAXPROCS / SPOOL_HUB_GOMEMLIMIT) before anything starts; unset
// leaves the runtime's own. The "hub listening" line reports what is in force.
func applyRuntimeLimits(hc *config.Hub) error {
	procs, bytes, err := hc.RuntimeLimits()
	if err != nil {
		return err
	}
	if procs > 0 {
		runtime.GOMAXPROCS(procs)
	}
	if bytes > 0 {
		debug.SetMemoryLimit(bytes)
	}
	return nil
}

// cmdServe runs the hub until SIGINT/SIGTERM, then drains: sockets get 1001,
// in-flight HTTP finishes within SPOOL_HUB_GRACEFUL_SHUTDOWN (a
// runUntilShutdown pattern).
func cmdServe() int {
	hc, err := config.LoadHub()
	if err != nil {
		return fail(err)
	}
	if err := applyRuntimeLimits(hc); err != nil {
		return fail(err)
	}
	log, evHook := hubLogger(hc)
	ctx, stop := interruptible()
	defer stop()

	cf, err := cloud.New(cloud.OSEnv()) // spec 076: SPOOL_CLOUD_PROVIDER, unset = gcp
	if err != nil {
		return fail(err)
	}
	dsn, err := cf.Database().DSN(hc.DBDSN)
	if err != nil {
		return fail(err)
	}
	st, err := openHubStore(ctx, dsn, hc, log)
	if err != nil {
		return fail(err)
	}
	defer st.Close()
	schemaHead, err := checkSchemaHead(ctx, log, st, hc.MigrationsDir)
	if err != nil {
		return fail(err)
	}
	if err := expectBoxLocks(ctx, log, st, hc.BoxLocksExpected); err != nil {
		return fail(err)
	}
	enforceClusterShare(ctx, log, st, hc)
	bs, err := openBlobStore(ctx, cf, hc)
	if err != nil {
		return fail(err)
	}
	defer bs.Close()

	opts, err := hubOptions(ctx, hc, log, st, bs)
	if err != nil {
		return fail(err)
	}
	opts.Revision = cf.Compute().Revision()
	if opts.Docs, err = openDocsStore(ctx, cf, hc); err != nil {
		return fail(err)
	}
	if opts.Docs != nil {
		defer opts.Docs.Close()
	}
	opts.RepoEdit = repoEdit(ctx, hc, log, st, opts.Docs) // spec 075 repo-edit T08; nil = off
	repoSyncOptions(&opts, hc, log)                       // spec 143 releases-projects.md B-6b; nil = off
	if opts.WorkspaceDocs, err = workspaceDocs(cf, hc); err != nil {
		return fail(err)
	}
	if opts.WorkspaceDocs != nil {
		defer opts.WorkspaceDocs.Close()
	}
	opts.SchemaHead = schemaHead
	srv, err := hub.New(opts)
	if err != nil {
		return fail(err)
	}
	ctx = superviseEvlog(ctx, log, srv, evHook)
	store.CommittedRetention = hc.CommittedRetention // spec 059 S4, read by Sweep
	claimOperatorWorkspace(ctx, log, srv)
	srv.LogHubStarted(ctx) // spec 162 3.3: each start shows in the System log
	superviseCore(ctx, log, srv, hc)
	superviseMarketing(ctx, log, srv)
	superviseReleases(ctx, log, srv)
	return serveUntilDone(ctx, hc, log, srv)
}

// hubLogger is the serving hub's logger, with the hook that makes every
// other ERROR line a sighting of the backend error log (spec 162 10.4.2;
// attached to the server by superviseEvlog). Its own facts sit under keys no
// other hub line writes (hub_env, hub_version; "service" names the process),
// so a part logger's "component" or a deploy line's "env" / "version" stands
// alone: zerolog appends a repeated key and Cloud Logging joins the values
// ("hubauth", "prddev"; SPL-6340).
func hubLogger(hc *config.Hub) (zerolog.Logger, *hub.EvlogHook) {
	h := hub.NewEvlogHook()
	return logging.New(&config.Config{LogLevel: hc.LogLevel, LogFormat: hc.LogFormat}).
		With().Str("hub_env", hc.Env).Str("hub_version", version).Logger().Hook(h), h
}

// superviseEvlog starts source (a) of the backend error log (spec 162
// 10.4.2, SPL-5882): the hook counts into srv's sightings, the trace field
// names the cnf project, the loops' context carries the sightings (a loop
// panic is one), and the evlog-flush loop writes them every
// SPOOL_HUB_EVLOG_FLUSH_S seconds (cnf hub.env, default 30). The shutdown
// flush is serveUntilDone's, after the drain.
func superviseEvlog(ctx context.Context, log zerolog.Logger, srv *hub.Server, h *hub.EvlogHook) context.Context {
	e := srv.Evlog()
	h.Attach(e)
	e.SetTraceProject(strings.TrimSpace(os.Getenv("SPOOL_HUB_GCP_PROJECT")))
	ctx = hub.WithEvlog(ctx, e)
	every := evlogFlushEvery(os.Getenv("SPOOL_HUB_EVLOG_FLUSH_S"))
	go hub.Supervise(ctx, log, "evlog-flush", func(ctx context.Context) { srv.RunEvlogFlush(ctx, every) })
	return ctx
}

// evlogFlushEvery reads SPOOL_HUB_EVLOG_FLUSH_S (whole seconds); unset, not a
// number or <= 0 is hub.EvlogFlushDefault.
func evlogFlushEvery(v string) time.Duration {
	n, err := strconv.Atoi(strings.TrimSpace(v))
	if err != nil || n <= 0 {
		return hub.EvlogFlushDefault
	}
	return time.Duration(n) * time.Second
}

// superviseReleases starts the spec 143 release loops, each supervised
// (SPL-2128); each returns at once while it is off.
func superviseReleases(ctx context.Context, log zerolog.Logger, srv *hub.Server) {
	go hub.Supervise(ctx, log, "deploy-reconcile", srv.RunDeployReconcile) // spec 143 T027, SPL-2788
	go hub.Supervise(ctx, log, "repo-sync", srv.RunRepoSync)               // releases-projects.md B-6b, SPL-5808
}

// superviseCore starts the hub's own loops. SPL-2128: each loop runs
// supervised; a panic restarts that loop, the hub serves on.
func superviseCore(ctx context.Context, log zerolog.Logger, srv *hub.Server, hc *config.Hub) {
	go hub.Supervise(ctx, log, "sweeper", func(ctx context.Context) { srv.RunSweeper(ctx, SweepInterval) })
	go hub.Supervise(ctx, log, "relay", func(ctx context.Context) { srv.RunRelay(ctx, hc.QueueRelay) }) // SPL-1004
	go hub.Supervise(ctx, log, "wake", srv.RunWake)                                                     // spec 059 S1 + S3
	go hub.Supervise(ctx, log, "blocker-issues", func(ctx context.Context) { srv.RunBlockerIssues(ctx, BlockerInterval) })
	go hub.Supervise(ctx, log, "unrouted", srv.RunUnroutedWatch) // SPL-7025: free a slot Cloud Run stopped routing to
}

// superviseMarketing starts the spec 090 loops, each supervised (SPL-2128);
// each returns at once while its platform is not configured.
func superviseMarketing(ctx context.Context, log zerolog.Logger, srv *hub.Server) {
	go hub.Supervise(ctx, log, "marketing-share", srv.RunMarketingShare)                      // spec 090 T015, SPL-1634
	go hub.Supervise(ctx, log, "marketing-meta", srv.RunMarketingMetaDispatch)                // spec 090 T034, SPL-4424
	go hub.Supervise(ctx, log, "marketing-x", srv.RunMarketingXDispatch)                      // spec 090 X row, SPL-5194
	go hub.Supervise(ctx, log, "marketing-linkedin-org", srv.RunMarketingLinkedInOrgDispatch) // spec 090 T041, SPL-5258
}

// claimOperatorWorkspace records the cnf operator workspace in the database
// while no row is flagged (rdb 0116, spec 074 phase 1b) and logs the one in
// force. A failure is logged, never fatal: the hub then reads the flag per
// request and falls back to the cnf.
func claimOperatorWorkspace(ctx context.Context, log zerolog.Logger, srv *hub.Server) {
	op, err := srv.ClaimOperatorWorkspace(ctx)
	if err != nil {
		log.Error().Err(err).Msg("operator workspace not claimed")
		return
	}
	log.Info().Str("operator_workspace", op).Msg("operator workspace")
}

// checkSchemaHead refuses to serve a database behind the migrations this image
// bundles (spec 072 A45): such a hub starts, then fails per request. Ahead (an
// older image on a newer schema) is a warning. Returns the bundled head for
// /version. Off for the memory store and when SPOOL_HUB_MIGRATIONS_DIR is
// unset; a head it cannot read is a warning, never a refusal.
func checkSchemaHead(ctx context.Context, log zerolog.Logger, st store.Store, dir string) (string, error) {
	pg, ok := st.(interface{ Pool() *pgxpool.Pool })
	if !ok || dir == "" {
		return "", nil
	}
	h, err := store.ReadSchemaHead(ctx, pg.Pool(), dir)
	if err != nil {
		log.Warn().Err(err).Str("migrations_dir", dir).Msg("db.schema_head_unread")
		return h.Bundled, nil
	}
	ev := log.Info()
	switch {
	case h.Behind():
		return "", h.BehindError()
	case h.Ahead():
		ev = log.Warn()
	}
	ev.Str("applied", h.Applied).Str("bundled", h.Bundled).Bool("ahead", h.Ahead()).Msg("db.schema_head")
	return h.Bundled, nil
}

// expectBoxLocks hands cnf hub.box_locks_expected to the store and checks
// each listed box once (spec 025 box-owner-lock.md 6.4, row B6): a listed box
// with no verified lock row under its listed key is refused (locked to
// nobody, its hello sealed) from the first request, and logged here. A
// malformed list stops the start: a typo must never leave a box unchecked.
// A lock read error is logged; the store refuses on each request then.
func expectBoxLocks(ctx context.Context, log zerolog.Logger, st store.Store, raw string) error {
	exp, err := store.ParseExpectedBoxLocks(raw)
	if err != nil {
		return err
	}
	ex, ok1 := st.(store.BoxLockExpecter)
	ls, ok2 := st.(store.BoxLockStore)
	if len(exp) == 0 {
		return nil
	}
	if !ok1 || !ok2 {
		return errors.New("box_locks_expected is set but this store keeps no box locks")
	}
	ex.ExpectBoxLocks(exp)
	refused, err := store.CheckExpectedBoxLocks(ctx, ls, exp)
	if err != nil {
		log.Error().Err(err).Int("expected", len(exp)).Msg("box_lock.expected_unread")
		return nil
	}
	for _, x := range refused {
		log.Error().Str("tenant", x.TenantID).Str("box", x.BoxID).
			Msg("box_lock.expected_missing: no verified lock row under the listed key; box refused")
	}
	log.Info().Int("expected", len(exp)).Int("refused", len(refused)).Msg("box_lock.expected")
	return nil
}

// hubOptions wires every dependency of the hub in boot order: the base
// options, the box-wui key, CI logs, auth (OIDC + native), payments and the
// invite mailer (SPL-1036: one named step each). Any error is fatal.
func hubOptions(ctx context.Context, hc *config.Hub, log zerolog.Logger, st store.Store, bs blob.Store) (hub.Options, error) {
	var originTenant *hub.OriginTenant // SPL-959; nil = tenant hosts off
	if hc.WUITenantHosts {
		originTenant = hub.NewOriginTenant(hc.TenantHostPattern, hc.WUIApexTenant)
	}
	opts := baseOptions(hc, log, st, bs, originTenant)
	err := wuiKeyOptions(&opts, hc, log)
	if err != nil {
		return opts, err
	}
	if opts.CICD, err = cicdService(hc); err != nil {
		return opts, err
	}
	ac, nc, err := loadAuthConfig(hc)
	if err != nil {
		return opts, err
	}
	opts.UploadTokenKey = auth.UploadTokenKey(ac) // SPL-1815: any instance checks the upload token
	opts.InviteIDKey = auth.InviteIDKey(ac)       // SPL-5706: invite ids keyed, same on every instance
	logCookiePosture(log, ac, nc)
	if err := checkRLSPosture(ctx, log, st, hc.Env, os.Getenv(allowRLSBypassEnv) == "1"); err != nil {
		return opts, err
	}
	opts.Auth = auth.New(ac, log, authOptions(hc, log, st, bs, originTenant))
	log.Info().Str("default_locale", hc.DefaultLocale).Msg("i18n")
	if err := enableNativeSignIn(opts.Auth, nc, st, log); err != nil {
		return opts, err
	}
	pmc, err := wirePayments(&opts, hc, log, st)
	if err != nil {
		return opts, err
	}
	if err := mailPreflight(ctx, hc, log, pmc); err != nil {
		return opts, err
	}
	mailOptions(ctx, &opts, hc, log, st, pmc, ac)
	err = operatorInviteOptions(&opts, hc, log, st, pmc, ac.AppURL)
	return opts, err
}

// wuiKeyOptions loads the box-wui signing key (specs/014) and logs its public half.
func wuiKeyOptions(opts *hub.Options, hc *config.Hub, log zerolog.Logger) error {
	wuiKey, err := hc.WUIPrivateKey() // specs/014; the private key is never logged
	if err != nil {
		return err
	}
	opts.WUIKey, opts.WUIDispatch, opts.BoxWUIPinSweep = wuiKey, hc.WUIDispatch, hc.BoxWUIPinSweep
	if wuiKey != nil {
		log.Info().Str("box_wui_pubkey", base64.StdEncoding.EncodeToString(wuiKey.Public().(ed25519.PublicKey))).
			Bool("dispatch", hc.WUIDispatch).Bool("ephemeral", strings.TrimSpace(hc.WUIKey) == "").Msg("box-wui key loaded")
	}
	return nil
}

// authOptions is what auth.New gets: the store-backed sign-in hooks and the
// session wiring around them.
func authOptions(hc *config.Hub, log zerolog.Logger, st store.Store, bs blob.Store, originTenant *hub.OriginTenant) auth.Options {
	// Registration + membership are store-backed (010 T012/T013, rdb 0006).
	// The IdP picture lands in the same tenant blob store (010 T044).
	// The open demo admission (specs/077 T007, T008 cap) is on only with the demo flag.
	hooks := store.AuthHooks{H: st.(store.Humans), Policy: store.AdmitPolicy{BootstrapOwner: hc.AuthBootstrapOwner,
		OpenWorkspace: hc.DemoTenant(), OpenProviders: hc.DemoProviders, OpenMaxLive: hc.DemoMaxLive,
		OpenMaxStay: hc.DemoMaxStay, OpenVisitsPerDay: hc.DemoVisitsPerDay, OpenSignupsPerIP: hc.DemoSignupsPerIP},
		Blob: bs, AvatarErr: func(hum string, err error) {
			log.Warn().Err(err).Str("human_id", hum).Msg("auth.avatar_not_stored")
		}, AccessEnded: func(hum, tenant string) {
			log.Warn().Str("human_id", hum).Str("tenant", tenant).Msg("auth.signin_refused_access_ended")
		}}
	// preferred_locale lives on the human (rdb 0017); the default
	// locale is cnf, validated by LoadHub.
	return auth.Options{Registrar: hooks, Membership: hooks, Unlinker: hooks, Avatars: hooks,
		Preferences: hooks, Federated: hooks, DefaultLocale: hc.DefaultLocale, PageTenant: originTenant.Request, MainTenant: authMainTenant(hc),
		DemoWorkspace: hc.DemoTenant(),          // specs/077 §3.8: fenced demo seats name no tenant
		Impersonation: hub.NewActAs(st, 0, nil), // specs/054 act-as; nil under the memory store
		// CLE-77799: record sign-in / sign-out to member_activity for the
		// per-person Activity log; the same trusted-proxy hops as the edge.
		Audit: hub.AuthActivityRecorder(st), TrustedProxyHops: hc.TrustedProxyHops,
		// the admin password reset's "sign out everywhere" (rdb 0148)
		Revocations: sessionRevoker(st)}
}

// mailOptions wires the mailers and connects that ride the relay: invites,
// LinkedIn, Google Calendar, the embed relink and the vendor keys.
func mailOptions(ctx context.Context, opts *hub.Options, hc *config.Hub, log zerolog.Logger, st store.Store, pmc *mail.Config, ac *auth.Config) {
	opts.InviteMail = inviteMailer(hc, log, st, pmc, ac.AppURL)
	// spec 090 (SPL-1634): connect LinkedIn, share the blog
	opts.MarketingLinkedIn = marketingLinkedIn(ctx, hc, log, pmc, ac.AppURL)
	// spec 090 T033 (SPL-4254): connect Facebook Pages + Instagram
	opts.MarketingMeta = marketingMeta(ctx, hc, log, pmc, ac.AppURL)
	opts.MarketingX = marketingX(ctx, hc, log, pmc, ac.AppURL)
	opts.MarketingLinkedInOrg = marketingLinkedInOrg(ctx, hc, log, pmc, ac.AppURL) // spec 090 T041: LinkedIn Company Pages
	opts.Gcal = gcalConnect(ctx, hc, ac, log)                                      // spec 149 B5: a member's Google Calendar
	opts.EmbedRelinkMail = embedRelinkMailer(log, pmc)                             // specs/121 T206
	opts.VendorKeySealer = vendorKeySealer(ctx, hc, log)                           // spec 127 H1 + spec 159 T1: a workspace's own vendor keys
	opts.VendorKeyMail = vendorKeyMailer(log, pmc)                                 // spec 159 3: every admin and biz owner is told
	// spec 181 B12: the day-15 reminder of an unpaid invoice to each biz owner
	opts.InvoiceReminderMail = invoiceReminderMailer(log, pmc)
	log.Info().Bool("invite_mail", opts.InviteMail != nil).Msg("members api")
}

// operatorInviteOptions turns on the operator invite routes (CLE-77780): the
// box creates and mails invites FROM the hub (no box SMTP). Off unless
// SPOOL_HUB_OPERATOR_EMAILS is set.
func operatorInviteOptions(opts *hub.Options, hc *config.Hub, log zerolog.Logger, st store.Store, pmc *mail.Config, appURL string) error {
	opEmails, opAud, err := operatorInviteConfig()
	if err != nil {
		return err
	}
	if len(opEmails) > 0 {
		opts.OperatorEmails, opts.OperatorAudience = opEmails, opAud
		opts.OperatorVerify = googleOperatorVerify
		opts.OperatorMail = operatorMailer(hc, log, st, pmc, appURL)
		log.Info().Int("operator_emails", len(opEmails)).Bool("operator_mail", opts.OperatorMail != nil).Msg("operator invite routes")
	}
	return nil
}

// mailPreflight checks the relay at start (spec 047 W7). require: before
// the hub listens, and a failure stops the start; warn: in the background,
// so a dead relay costs one CRITICAL log line and never the boxes' hub.
func mailPreflight(ctx context.Context, hc *config.Hub, log zerolog.Logger, mc *mail.Config) error {
	if mc.Preflight == mail.PreflightRequire {
		return mail.Preflight(ctx, mc, hc.Env, log)
	}
	go hub.Supervise(ctx, log, "mail-preflight", func(ctx context.Context) { _ = mail.Preflight(ctx, mc, hc.Env, log) })
	return nil
}

// baseOptions maps the hub cnf onto hub.Options; the dependencies that need
// loading or checking are added by hubOptions.
func baseOptions(hc *config.Hub, log zerolog.Logger, st store.Store, bs blob.Store, originTenant *hub.OriginTenant) hub.Options {
	// attachment reads served from memory after the first; the
	// hub is one instance of 512 MiB (hub.cloud_run), ~80 MiB in use.
	cached := blob.NewCached(bs, blobCacheBytes, blobCacheItemBytes, BlobCacheTTL)
	return hub.Options{
		Store: st, Blob: cached, Log: log, TenantHostPattern: hc.TenantHostPattern,
		WUIApexTenant: hubWUIApex(hc),
		HelloSkew:     hc.HelloSkew, UploadTokenTTL: hc.UploadTokenTTL, JoinTokenTTL: hc.JoinTokenTTL, QueueTTL: hc.QueueTTL,
		QueueMaxPerBox: hc.QueueMaxPerBox, RetentionAlerts: hc.RetentionAlerts,
		RetentionChannels: hc.RetentionChannels, BackfillWindow: hc.BackfillWindow, BackfillMax: hc.BackfillMax,
		Fallback:        hc.Fallback,
		Wake:            hc.Wake,
		WakeWUI:         hc.WakeWUI,
		HumanPostGuard:  hc.HumanPostGuard,
		TopicLoopCap:    hc.TopicLoopCap,
		UnansweredGrace: hub.UnansweredAfter(hc.UnansweredGrace, hc.DeskAckDefer),
		ReescalateEvery: hc.ReescalateEvery,
		ReescalateMax:   hc.ReescalateMax,
		AllowTextOnly:   hc.AllowTextOnly, Version: version, Commit: commit, BuiltAt: builtAt,
		QuotaMessagesPerMonth: hc.QuotaMessagesPerMonth, QuotaPins: hc.QuotaPins, QuotaFileBytes: hc.QuotaFileBytes,
		DocMediaDeny: nonEmpty(hc.DocMediaDeny), ViewDoor: hc.ViewDoor, ViewCORSOrigins: hc.ViewCORSOrigins, Env: hc.Env, LobbyTaskID: hc.LobbyTaskID, // spec 190 C3
		ViewTimeout: hc.ViewTimeout, TopicHeads: hc.TopicHeads, TopicHeadsSample: hc.TopicHeadsSample, // SPL-2866; spec 099 5.1
		OriginTenant: originTenant, OperatorTenant: hc.OperatorWorkspace(), NetvisorWorkspace: hc.NetvisorWorkspace, TaxWorkspace: hc.TaxWorkspace, DemoWorkspace: hc.DemoTenant(), CommunityWorkspace: authMainTenant(hc), DemoAgentTurns: hc.DemoAgentTurns,
		DemoMaxStay: hc.DemoMaxStay, DemoPostsPerMinute: hc.DemoPostsPerMinute, DemoPostsPerDay: hc.DemoPostsPerDay,
		EmbedEnabled: hc.EmbedEnabled, EmbedMessageMaxBytes: hc.EmbedMessageMaxBytes, // specs/121 T104, and:
		EmbedTokenLife: store.EmbedTokenLife{Sliding: hc.EmbedTokenIdleTTL, Cap: hc.EmbedTokenMaxAge}, HelloTimeout: hc.HelloTimeout,
		EmbedLimits: hub.EmbedLimits{VisitorsPerIPHour: hc.EmbedVisitorsPerIPHour, VisitorsPerIPDay: hc.EmbedVisitorsPerIPDay, // T105
			PostsPerMinute: hc.EmbedPostsPerMinute, PostsPerDay: hc.EmbedPostsPerDay, TurnsPerDay: hc.EmbedTurnsPerDay,
			LiveVisitorsMax: hc.EmbedLiveVisitorsMax, ChallengeAfterHits: hc.EmbedChallengeAfterHits,
			BanAfterHits: hc.EmbedBanAfterHits, HitsWindow: hc.EmbedHitsWindow, BanFor: hc.EmbedBanFor},
		BoxRefresh:   hub.BoxRefreshLimits{Wait: hc.BoxRefreshWait, MinAge: time.Duration(hc.BoxRefreshMinS) * time.Second, PerHour: hc.BoxRefreshPerH}, // spec 071 7.5
		PingInterval: hc.WSPingInterval, PingTimeout: hc.WSPingTimeout, WSMaxLife: hc.WSMaxLife, UnroutedAfter: hc.WSUnroutedAfter,
		TopicPDF:            topicpdf.HTTPRenderer{URL: hc.PDFURL, Timeout: hc.PDFTimeout},                      // spec 183 7.1.5, 7.1.6
		CostLabelTranslator: costLabelTranslator(hc), CostLabelsTranslateTimeout: hc.CostLabelsTranslateTimeout, // spec 123 16.6.3
		ClientIPProbe: hc.ClientIPProbe, MsgVersion: hc.MsgVersion, MarketingWorkspaces: hc.MarketingWorkspaces,
		NotesEnabled:                 hc.NotesEnabled,                 // spec 155 section 6
		NotesAgentAddEnabled:         hc.NotesAgentAddEnabled,         // spec 155 2.11 (OQ-5)
		CalendarOutlookImportEnabled: hc.CalendarOutlookImportEnabled, // spec 180 FR-11
		SigninRelayKinds:             hc.SigninRelayKinds,             // spec 181 B11: one switch per vendor, default off
		OperatorSigninRelayKinds:     hc.OperatorSigninRelayKinds,     // spec 192 4.1: the operator workspace's own switch
		ContactsWorkspaces:           hc.ContactsWorkspaces,           // spec 154 2.9 B3
		ContactsPhotos: hub.ContactsPhotoConfig{Hosts: hc.ContactsPhotoHosts, // spec 154 11.4 B16
			MaxPerPerson: hc.ContactsPhotoMaxPerPerson},
		MemberCardNameOnlyWorkspaces: hc.MemberCardNameOnlyWorkspaces, // spec 154 12.4
		InstanceAdminWorkspace:       hc.InstanceAdminWorkspace,       // spec 187 5.1 (D10)
		FileStreamLimits: store.FileStreamLimits{PerBox: hc.FileStreamsPerBox, MaxWorkspaces: hc.FileStreamsMaxWorkspaces, // spec 160 3.7
			MaxLines: hc.FileStreamsMaxLinesPerWorkspace, MaxBytes: hc.FileStreamsMaxBytesPerWorkspace,
			RatePerMin: hc.FileStreamsRatePerMin, Retention: hc.FileStreamsRetention,
			GlobsPerBox: hc.FileStreamsGlobsPerBox, GlobAuditRetention: hc.FileStreamsGlobAuditRetention}, // spec 160 3.8, B9
		Edge: edge.Limits{TrustedProxyHops: hc.TrustedProxyHops, Window: hc.EdgeWindow,
			WSConnsPerIP: hc.EdgeWSConnsPerIP, WSConnsTotal: hc.EdgeWSConnsTotal,
			WSHandshakesPerIP: hc.EdgeWSHandshakesPerIP, AuthPerIP: hc.EdgeAuthPerIP},
	}
}

// openBlobStore is the tenant file store from the provider: under gcp the GCS
// bucket when one is set, else a local dir; under none the SPOOL_S3_* service.
// costLabelTranslator is the cost labels' machine draft client (spec 123
// 16.6.3) as the runtime SA, nil when the hub's cnf names no translate URL.
func costLabelTranslator(hc *config.Hub) hub.CostLabelTranslator {
	if hc.CostLabelsTranslateURL == "" {
		return nil
	}
	return &translate.Client{URL: hc.CostLabelsTranslateURL, Token: translate.MetadataToken(),
		HTTP: &http.Client{Timeout: hc.CostLabelsTranslateTimeout}, DailyChars: hc.CostLabelsTranslateDailyChars}
}

func openBlobStore(ctx context.Context, cf cloud.Factory, hc *config.Hub) (blob.Store, error) {
	bs, err := cf.BlobStore().Files(ctx, hc.FilesBucket, hc.FilesDir)
	if err != nil {
		return nil, err
	}
	if bs == nil {
		return nil, fmt.Errorf("no file store: set SPOOL_HUB_FILES_DIR or SPOOL_HUB_FILES_BUCKET")
	}
	return bs, nil
}

// openDocsStore is the Docs section's store from the provider, nil when
// neither bucket nor dir is set: the section is off.
func openDocsStore(ctx context.Context, cf cloud.Factory, hc *config.Hub) (blob.Store, error) {
	return cf.BlobStore().Docs(ctx, hc.DocsBucket, hc.DocsDir)
}

// workspaceDocs is the per-workspace docs resolver (specs/075 T007), nil
// when neither SPOOL_HUB_WORKSPACE_DOCS_BUCKET nor _DIR is set: the routes
// are off. Config.Validate has already refused a bucket name without {tenant}.
func workspaceDocs(cf cloud.Factory, hc *config.Hub) (*hub.WorkspaceDocs, error) {
	switch {
	case hc.WorkspaceDocsBucket != "":
		return hub.NewWorkspaceDocs(hc.WorkspaceDocsBucket, func(ctx context.Context, bucket string) (blob.Store, error) {
			st, err := cf.BlobStore().Docs(ctx, bucket, "")
			if g, ok := st.(*blob.GCS); ok && err == nil {
				g.SignHost(hc.MediaSignedURLHost) // spec 190 B1: the signed media URLs' host
			}
			return st, err
		})
	case hc.WorkspaceDocsDir != "":
		return hub.NewWorkspaceDocs(filepath.Join(hc.WorkspaceDocsDir, "{tenant}"), func(ctx context.Context, dir string) (blob.Store, error) {
			return cf.BlobStore().Docs(ctx, "", dir)
		})
	}
	return nil, nil
}

// cicdService is the CI-logs service, or nil when it is off.
func cicdService(hc *config.Hub) (*cicdlogs.Service, error) {
	if !hc.CICDLogsEnabled {
		return nil, nil
	}
	stt, err := cicdlogs.ParseSettings(cicdlogs.HubEnv{
		Enabled: true, Env: hc.Env, Token: hc.CICDGitHubToken, TenantTokens: hc.CICDTenantTokens,
		Allowlist: hc.CICDRepoAllowlist, API: hc.CICDGitHubAPI, FromBox: hc.CICDFromBox, FromID: hc.CICDFromID,
	})
	if err != nil {
		return nil, err
	}
	svc := &cicdlogs.Service{Settings: stt, Fetch: cicdlogs.HTTPFetcher{}, Now: time.Now, MsgVersion: hc.MsgVersion}
	if k := strings.TrimSpace(hc.CICDHubBoxKey); k != "" {
		raw, err := base64.StdEncoding.DecodeString(k)
		if err != nil || len(raw) != ed25519.PrivateKeySize {
			return nil, fmt.Errorf("SPOOL_HUB_CICD_HUB_BOX_KEY is not a base64 ed25519 private key")
		}
		svc.Signer = ed25519.PrivateKey(raw)
	}
	return svc, nil
}

// loadAuthConfig loads the OIDC and native sign-in cnf and cross-checks them
// with the hub cnf.
func loadAuthConfig(hc *config.Hub) (*auth.Config, *auth.NativeConfig, error) {
	ac, err := auth.Load(hc.Env) // fails fast on a bad SPOOL_HUB_AUTH_*; no providers = auth off
	if err != nil {
		return nil, nil, err
	}
	nc, err := auth.LoadNative(hc.Env) // spec 015; off unless SPOOL_HUB_AUTH_NATIVE_ENABLED=true
	if err != nil {
		return nil, nil, err
	}
	// 017 FR-SEC-006: one hops value for every per-IP limit. The retired
	// native-only knob may stay set only if it agrees.
	if v, ok := os.LookupEnv("SPOOL_HUB_AUTH_NATIVE_TRUSTED_PROXY_HOPS"); ok && strings.TrimSpace(v) != strconv.Itoa(hc.TrustedProxyHops) {
		return nil, nil, fmt.Errorf("SPOOL_HUB_AUTH_NATIVE_TRUSTED_PROXY_HOPS=%q disagrees with SPOOL_HUB_TRUSTED_PROXY_HOPS=%d: set only SPOOL_HUB_TRUSTED_PROXY_HOPS", v, hc.TrustedProxyHops)
	}
	nc.TrustedProxyHops = hc.TrustedProxyHops
	if hc.ViewDoor == hub.ViewDoorSession && len(ac.Enabled()) == 0 && !nc.Enabled {
		return nil, nil, fmt.Errorf("SPOOL_HUB_VIEW_DOOR=session needs SPOOL_HUB_AUTH_PROVIDERS or SPOOL_HUB_AUTH_NATIVE_ENABLED (nobody could sign in)")
	}
	return ac, nc, nil
}

// logCookiePosture warns when a sign-in is on and its session cookie is not
// Secure off localhost (SPL-2152). It only logs.
func logCookiePosture(log zerolog.Logger, ac *auth.Config, nc *auth.NativeConfig) {
	if len(ac.Enabled()) == 0 && !nc.Enabled {
		return
	}
	if w := ac.CookieSecureWarning(); w != "" {
		log.Warn().Str("severity", "WARNING").Str("app_url", ac.AppURL).Msg("auth.cookie_not_secure: " + w)
	}
}

// allowRLSBypassEnv lets an lde hub start on a role that row level security
// does not bind (017 FR-SEC-013/014, r17-02). Any other env ignores it.
const allowRLSBypassEnv = "SPOOL_HUB_ALLOW_RLS_BYPASS" // #nosec G101 -- an env-var name, not a secret

// rlsProber is what the start guard reads from the Postgres store; a fake
// in the tests.
type rlsProber interface {
	RLSBypassed(ctx context.Context) (bool, error)
	HubRoleCanLiftRLS(ctx context.Context) ([]string, error)
}

// checkRLSPosture says whether tenant row level security binds this hub's
// database role (017 FR-SEC-013/014) and refuses the start when it does not:
// a superuser or BYPASSRLS role, or one that could lift FORCE itself. Only an
// lde hub with SPOOL_HUB_ALLOW_RLS_BYPASS=1 goes on, with a warning. A probe
// that fails only warns; a store that is not Postgres is silent.
func checkRLSPosture(ctx context.Context, log zerolog.Logger, st any, env string, allow bool) error {
	pg, ok := st.(rlsProber)
	if !ok {
		return nil
	}
	var refuse []string
	// rdb 0014 row level security binds only a role that is neither
	// superuser nor BYPASSRLS; say which one this hub got.
	if by, err := pg.RLSBypassed(ctx); err != nil {
		log.Warn().Err(err).Msg("db.rls_role_unknown")
	} else if by {
		log.Warn().Str("severity", "WARNING").Msg("db.rls_bypassed: the hub role is superuser or BYPASSRLS, tenant RLS policies do not apply")
		refuse = append(refuse, "the hub role is superuser or BYPASSRLS")
	} else {
		log.Info().Msg("db.rls_role_bound: the hub role is subject to row level security")
	}
	// A role that owns the tables can lift FORCE itself.
	if why, err := pg.HubRoleCanLiftRLS(ctx); err != nil {
		log.Warn().Err(err).Msg("db.rls_lift_unknown")
	} else if len(why) > 0 {
		log.Warn().Str("severity", "WARNING").Int("paths", len(why)).Str("first", why[0]).
			Msg("db.rls_liftable: the hub role could switch tenant row level security off (it should not own the tables)")
		refuse = append(refuse, "the hub role could switch it off: "+why[0])
	} else {
		log.Info().Msg("db.rls_not_liftable: the hub role cannot switch row level security off")
	}
	if len(refuse) == 0 {
		return nil
	}
	if allow && env == config.LocalDevEnv {
		log.Warn().Str("severity", "WARNING").Str("env", env).
			Msg("db.rls_bypass_allowed: " + allowRLSBypassEnv + "=1 on lde, starting on a role row level security does not bind")
		return nil
	}
	return fmt.Errorf("tenant row level security does not bind the hub's database role (%s): connect as the runtime login, not the owner or a superuser (%s=1 is honoured on lde only, this env is %q)",
		strings.Join(refuse, "; "), allowRLSBypassEnv, env)
}

// sessionRevoker is the store's per-human session cut-offs; nil when it
// keeps none (then a revoke binds this instance only).
func sessionRevoker(st store.Store) auth.SessionRevoker {
	if r, ok := st.(auth.SessionRevoker); ok {
		return r
	}
	return nil
}

// enableNativeSignIn turns on e-mail + password sign-in (spec 015) when its
// cnf says so, with credentials in Postgres (memory for a memory store).
func enableNativeSignIn(a *auth.Handler, nc *auth.NativeConfig, st store.Store, log zerolog.Logger) error {
	if !nc.Enabled {
		return nil
	}
	mc, err := mail.Load() // SPOOL_HUB_MAIL_*: no default relay host
	if err != nil {
		return err
	}
	var cs auth.CredStore = auth.NewMemoryCredStore()
	if pg, ok := st.(*store.Postgres); ok {
		cs = auth.PgCredStore{Pool: pg.Pool()}
	}
	if err := a.EnableNative(nc, auth.NativeDeps{Store: cs, Sender: mc.Sender(log), Delivers: mc.Delivers()}); err != nil {
		return err
	}
	log.Info().Str("mail_transport", mc.Transport).Bool("verify_required", nc.VerifyRequired).Msg("native sign-in on")
	return nil
}

// wirePayments sets opts.Payments (006 M2 checkout) and returns the mail cnf
// it loaded, which the invite mailer shares. It fails fast on an unknown
// rail, a rail it cannot run, or fake-pay outside lde/dev (T018); no rail =
// checkout 503, hub up.
func wirePayments(opts *hub.Options, hc *config.Hub, log zerolog.Logger, st store.Store) (*mail.Config, error) {
	pc, err := payments.Load(hc.Env)
	if err != nil {
		return nil, err
	}
	pmc, err := mail.Load() // the one welcome mail (T021); same relay as spec 015
	if err != nil {
		return nil, err
	}
	plog := log.With().Str("component", "payments").Logger()
	if g := pc.Guard(); g != "" {
		// csi-rel F-17: the hub stays up for the boxes; checkout answers 503.
		plog.Error().Str("severity", "CRITICAL").Str("event", "payment_secret_invalid").Str("problem", g).
			Msg("card rail keys unusable: checkout fail-closes with 503 until they are provisioned")
	}
	ph, err := payments.NewWired(pc, payments.Deps{Store: st, Log: plog,
		Mail: pmc.Sender(log), MailDelivers: pmc.Delivers(), TenantHostPattern: hc.TenantHostPattern,
		DefaultLocale: hc.DefaultLocale, Sessions: opts.Auth})
	if err != nil {
		return nil, err
	}
	opts.Payments = ph
	log.Info().Str("rail", pc.Rail()).Strs("methods", pc.Methods()).Bool("fake_pay", pc.FakePayMounted()).
		Str("card_key_mode", pc.CardKeyMode()).Str("plan_id", pc.PlanID).
		Int("plan_cents", pc.PlanCents).Str("mail_transport", pmc.Transport).Msg("payment rail")
	return pmc, nil
}

// inviteMailer is the admin's in-app invite mail, through the
// same relay and invitemail.Send as `spool hub-invite` (010 FR-016); nil when
// the store, the relay or the app URL cannot send one.
func inviteMailer(hc *config.Hub, log zerolog.Logger, st store.Store, pmc *mail.Config, appURL string) hub.InviteMailer {
	om := operatorMailer(hc, log, st, pmc, appURL)
	if om == nil {
		return nil
	}
	return func(ctx context.Context, tenant, email, locale string) (string, error) {
		res, err := om(ctx, tenant, email, locale)
		return res.Outcome, err
	}
}

// embedRelinkMailer sends the embed visitor's relink mail (specs/121 T206)
// through the invite mail's relay; nil when the relay sends nothing.
func embedRelinkMailer(log zerolog.Logger, pmc *mail.Config) hub.EmbedRelinkMailer {
	if pmc.Transport == mail.TransportNone {
		return nil
	}
	sender := pmc.Sender(log)
	return func(ctx context.Context, to, link string, ttl time.Duration) error {
		return invitemail.SendEmbedRelink(ctx, sender, to, link, ttl)
	}
}

// operatorMailer is the invite mailer that returns the full result
// (message_id, delivered): the operator route (CLE-77780) and the shell proof
// need delivered:true, not just the outcome word. It sends through the same
// relay and invitemail.Send as the WUI/CLI invite. nil when the store, the
// relay or the app URL cannot send one.
func operatorMailer(hc *config.Hub, log zerolog.Logger, st store.Store, pmc *mail.Config, appURL string) hub.OperatorMailer {
	im, ok := st.(store.InviteMails)
	if !ok || pmc.Transport == mail.TransportNone || appURL == "" {
		return nil
	}
	ilog := log.With().Str("component", "invitemail").Logger()
	sender, delivers := pmc.Sender(log), pmc.Delivers()
	return func(ctx context.Context, tenant, email, locale string) (invitemail.Result, error) {
		return invitemail.Send(ctx, invitemail.Deps{Store: im, Sender: sender, Delivers: delivers, Log: ilog,
			AppURL: appURL, Locale: locale, DefaultLocale: hc.DefaultLocale,
			Limits: store.InviteMailLimits{MinGap: invitemail.DefaultMinGap, MaxSends: invitemail.DefaultMaxSends}}, tenant, email)
	}
}

// googleOperatorVerify validates a Google-signed ID token minted by the env
// service account and returns its verified email (CLE-77780). The audience
// binds the token to this hub; the issuer must be Google. It is the production
// hub.OperatorVerify; tests pass a seam.
func googleOperatorVerify(ctx context.Context, token, audience string) (string, error) {
	p, err := idtoken.Validate(ctx, token, audience)
	if err != nil {
		return "", err
	}
	if iss, _ := p.Claims["iss"].(string); iss != "https://accounts.google.com" && iss != "accounts.google.com" {
		return "", fmt.Errorf("operator: unexpected token issuer %q", iss)
	}
	email, _ := p.Claims["email"].(string)
	verified, _ := p.Claims["email_verified"].(bool)
	if email == "" || !verified {
		return "", fmt.Errorf("operator: token carries no verified email")
	}
	return strings.ToLower(email), nil
}

// operatorInviteConfig reads the operator invite surface cnf (CLE-77780):
// SPOOL_HUB_OPERATOR_EMAILS (space/comma-separated service-account emails) and
// SPOOL_HUB_OPERATOR_AUDIENCE (the id-token audience the hub expects, its own
// URL). An empty emails list leaves the routes off. Audience is required when
// emails are set, so a token is always bound to this hub.
func operatorInviteConfig() (emails []string, audience string, err error) {
	for _, f := range strings.FieldsFunc(os.Getenv("SPOOL_HUB_OPERATOR_EMAILS"), func(r rune) bool { return r == ',' || r == ' ' || r == '\t' || r == '\n' }) {
		if f = strings.TrimSpace(f); f != "" {
			emails = append(emails, strings.ToLower(f))
		}
	}
	audience = strings.TrimSpace(os.Getenv("SPOOL_HUB_OPERATOR_AUDIENCE"))
	if len(emails) > 0 && audience == "" {
		return nil, "", fmt.Errorf("SPOOL_HUB_OPERATOR_EMAILS is set but SPOOL_HUB_OPERATOR_AUDIENCE is empty (the id-token audience the hub expects)")
	}
	return emails, audience, nil
}

// serveUntilDone binds, serves until ctx ends or the server fails, then
// drains within SPOOL_HUB_GRACEFUL_SHUTDOWN.
func serveUntilDone(ctx context.Context, hc *config.Hub, log zerolog.Logger, srv *hub.Server) int {
	// IdleTimeout closes an idle keep-alive connection; a hijacked socket is
	// not governed by it (keepalive pings do that, 017 FR-SEC-004).
	hs := &http.Server{Handler: srv.Handler(), ReadHeaderTimeout: ReadHeaderTimeout,
		IdleTimeout: IdleTimeout, MaxHeaderBytes: maxHeaderBytes}
	// Bind BEFORE claiming to listen, and log the address the kernel actually
	// gave us. ListenAndServe binds inside the goroutine, so the old line
	// announced "hub listening" for a socket that might never have bound --
	// a failed bind and a healthy hub read identically in the log, which is
	// why run 35604372799 was undiagnosable. Logging ln.Addr() also lets a
	// harness ask for port 0 and read back the port it got, instead of
	// guessing one out of the ephemeral range and racing the kernel for it.
	ln, err := net.Listen("tcp", hc.ListenAddr)
	if err != nil {
		return fail(fmt.Errorf("listen on %s: %w", hc.ListenAddr, err))
	}
	errc := make(chan error, 1)
	go func() { errc <- hs.Serve(ln) }()
	// The runtime's view of the instance (CLE-35076): Cloud Run gives 1 vCPU,
	// and a GOMAXPROCS above what the quota allows is CPU throttling in the
	// tail latency. Logged once, so it can be read rather than assumed.
	log.Info().Str("addr", ln.Addr().String()).Int("gomaxprocs", runtime.GOMAXPROCS(0)).
		Int("num_cpu", runtime.NumCPU()).Int64("gomemlimit", debug.SetMemoryLimit(-1)).Msg("hub listening")
	select {
	case err := <-errc:
		return fail(err)
	case <-ctx.Done():
	}
	log.Info().Msg("hub draining")
	sctx, cancel := context.WithTimeout(context.Background(), hc.GracefulShutdown)
	defer cancel()
	srv.Shutdown()
	if err := hs.Shutdown(sctx); err != nil {
		log.Error().Err(err).Msg("http shutdown")
	}
	srv.FlushEvlog(context.Background()) // spec 162 10.4.2: the sightings of the drain, before exit
	return 0
}

// openHubStore opens the serving hub's store: its pool limits from the hub
// config, retried within SPOOL_HUB_DB_OPEN_WITHIN (openStoreWithin).
func openHubStore(ctx context.Context, dsn string, hc *config.Hub, log zerolog.Logger) (store.Store, error) {
	within, err := openStoreWithin()
	if err != nil {
		return nil, err
	}
	return openStore(ctx, dsn, store.PoolLimits{MaxConns: poolSize(hc.DBMaxConns),
		MinConns: poolSize(hc.DBMinConns), MaxConnIdleTime: hc.DBMaxConnIdleTime}, within, log)
}

// poolSize is a pool limit as pgxpool's int32, clamped to [0, math.MaxInt32];
// config.Hub already refuses a negative one, so a valid value passes as is.
func poolSize(n int) int32 {
	if n < 0 {
		return 0
	}
	if n > math.MaxInt32 {
		return math.MaxInt32
	}
	return int32(n)
}

// openStoreBackoff is the wait after the first failed open; it doubles per
// try (1, 2, 4, 8 s ...). A var so a test can shrink it.
var openStoreBackoff = time.Second

// openStoreWithin reads SPOOL_HUB_DB_OPEN_WITHIN, how long the hub keeps
// retrying its first Postgres open (default 60 s). It must stay below the
// 120 s startup probe (terraform step 030) so a dead database still fails the
// revision; 0 means one try.
func openStoreWithin() (time.Duration, error) {
	v := os.Getenv("SPOOL_HUB_DB_OPEN_WITHIN")
	if v == "" {
		return 60 * time.Second, nil
	}
	d, err := time.ParseDuration(v)
	if err != nil || d < 0 || d >= 120*time.Second {
		return 0, fmt.Errorf("SPOOL_HUB_DB_OPEN_WITHIN=%q: want a duration from 0s to below 120s (the startup probe)", v)
	}
	return d, nil
}

// openStore opens Postgres; the literal DSN "memory:" is an in-process store
// for tests and throwaway lde runs only (state dies with the process).
//
// CI panel 2026-10-28 row F5: one failed Cloud SQL dial exited dev revision
// 01128-muv with 110 s of its startup probe left. So a failed open is retried
// with a doubling backoff while `within` lasts, one WARN line per failed try;
// within 0 (the one-shot CLI verbs) is a single try.
func openStore(ctx context.Context, dsn string, limits store.PoolLimits, within time.Duration, log zerolog.Logger) (store.Store, error) {
	if dsn == "memory:" {
		return store.NewMemory(), nil
	}
	deadline := time.Now().Add(within)
	wait := openStoreBackoff
	for try := 1; ; try++ {
		st, err := store.OpenPostgres(ctx, dsn, limits)
		if err == nil || within <= 0 {
			return st, err
		}
		left := time.Until(deadline)
		log.Warn().Err(err).Int("try", try).Dur("retry_in", min(wait, left)).Dur("left", left).Msg("open store")
		if left <= 0 || ctx.Err() != nil {
			return nil, err
		}
		select {
		case <-ctx.Done():
			return nil, err
		case <-time.After(min(wait, left)):
		}
		wait *= 2
	}
}

// cmdHubTenant seeds a tenant row (006 owns tenant creation; this is the
// operator bootstrap for M1). Idempotent for the same root key. Like the other
// hub-* admin verbs it runs on interruptible(), so Ctrl-C or SIGTERM cancels
// the DB open and the insert instead of waiting on a slow or dead database.
func cmdHubTenant(args []string) int {
	fs := flag.NewFlagSet("hub-tenant", flag.ContinueOnError)
	tenant := fs.String("tenant", "", "tenant id")
	root := fs.String("root-pubkey", "", "base64 tenant root public key")
	billing := fs.String("billing-status", "", "active|grace|unpaid|internal|manual (default internal)")
	fleet := fs.Bool("fleet-seating", true, "spec 158 fleet seating switch of a NEW tenant (false = off)")
	dsn := fs.String("db", os.Getenv("SPOOL_HUB_DB_DSN"), "postgres DSN (default $SPOOL_HUB_DB_DSN)")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	pub, err := base64.StdEncoding.DecodeString(*root)
	if !msg.ValidTenantID(*tenant) || err != nil || len(pub) != ed25519.PublicKeySize || *dsn == "" {
		return fail(fmt.Errorf("--tenant (valid, non-reserved slug), --root-pubkey (base64 32-byte key) and --db / $SPOOL_HUB_DB_DSN are required"))
	}
	ctx, stop := interruptible()
	defer stop()
	st, err := store.OpenPostgres(ctx, *dsn)
	if err != nil {
		return fail(err)
	}
	defer st.Close()
	row := store.Tenant{ID: *tenant, RootPubKey: pub, BillingStatus: *billing, FleetSeatingOff: !*fleet}
	if err := st.CreateTenant(ctx, row); err != nil {
		if errors.Is(err, store.ErrConflict) {
			return fail(fmt.Errorf("tenant %s exists with a different root key: %w", *tenant, sign.ErrVerify))
		}
		return fail(err)
	}
	fmt.Println(action.JSON(map[string]string{"tenant": *tenant, "status": "ok"}))
	return 0
}

// cmdHubTenantBilling is the owner's billing lever until M2 webhooks exist
// (006 T013b): a payment event becomes tenants.billing_status through the
// same billing.MapEvent table the webhooks will use.
func cmdHubTenantBilling(args []string) int {
	fs := flag.NewFlagSet("hub-tenant-billing", flag.ContinueOnError)
	tenant := fs.String("tenant", "", "tenant id")
	event := fs.String("event", "", "paid|unpaid|failed|refund|cancel")
	dsn := fs.String("db", os.Getenv("SPOOL_HUB_DB_DSN"), "postgres DSN (default $SPOOL_HUB_DB_DSN)")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if !msg.ValidTenantID(*tenant) || *event == "" || *dsn == "" {
		return fail(fmt.Errorf("--tenant (valid slug), --event and --db / $SPOOL_HUB_DB_DSN are required"))
	}
	ctx, stop := interruptible()
	defer stop()
	st, err := store.OpenPostgres(ctx, *dsn)
	if err != nil {
		return fail(err)
	}
	defer st.Close()
	status, err := billing.Apply(ctx, st, *tenant, *event)
	if err != nil {
		return fail(err)
	}
	fmt.Println(action.JSON(map[string]string{"tenant": *tenant, "event": *event, "billing_status": status}))
	return 0
}

// cmdHubInvite is the operator's way to seat a tenant's first owner where
// bootstrap is off (prd, 010 FR-014 / OQ-A5): the first sign-in whose
// VERIFIED email matches is admitted with --role, once, before --ttl ends.
// It then mails the invitation once (010 FR-016) through the relay named by
// SPOOL_HUB_MAIL_* (transport none = no mail, said in the JSON); --no-mail
// skips it.
// cmdHubProvisionMember seats a member by email for a person who has never
// signed in (CLE-77781, "added, not invited"). With --password-stdin it also
// creates a native email+password credential from a password read on STDIN
// (never argv/env: one trailing newline is stripped, empty is refused), email
// pre-verified so no mail is sent; an existing credential takes the new
// password, becomes verified and its sessions end. Without a password it is
// idempotent. The JSON says what changed (SPL-6182). store.ProvisionMemberReport
// does the one-transaction work; a later Google/native sign-in links to this human.
func cmdHubProvisionMember(args []string) int {
	fs := flag.NewFlagSet("hub-provision-member", flag.ContinueOnError)
	tenant := fs.String("tenant", "", "tenant id")
	email := fs.String("email", "", "the member's email (lower-cased)")
	name := fs.String("name", "", "the member's display name")
	role := fs.String("role", "", "a role id (specs/025): "+strings.Join(rbac.RoleIDs, "|")+"; legacy owner|member map to biz_owner|developer")
	orderedBy := fs.String("ordered-by", "", "the human who ordered this seat (a HUM-* id, CLE-77778 provenance)")
	orderedVia := fs.String("ordered-via", "", "the agent or channel that carried the order, e.g. [terminal] (optional)")
	dsn := fs.String("db", os.Getenv("SPOOL_HUB_DB_DSN"), "postgres DSN (default $SPOOL_HUB_DB_DSN)")
	pwStdin := fs.Bool("password-stdin", false, "read a native password from STDIN (one trailing newline stripped, empty refused); the member gets a verified email+password credential, no mail")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if !msg.ValidTenantID(*tenant) || *email == "" || *role == "" || *dsn == "" {
		return fail(fmt.Errorf("--tenant (valid slug), --email, --role and --db / $SPOOL_HUB_DB_DSN are required"))
	}
	pwHash := ""
	if *pwStdin {
		var err error
		if pwHash, err = passwordHashFromStdin(); err != nil {
			return fail(err)
		}
	}
	ctx, stop := interruptible()
	defer stop()
	st, err := store.OpenPostgres(ctx, *dsn)
	if err != nil {
		return fail(err)
	}
	defer st.Close()
	now := time.Now().UTC()
	res, err := st.ProvisionMemberReport(ctx, store.ProvisionInput{
		Tenant: *tenant, Email: *email, DisplayName: *name, Role: rbac.Legacy(strings.TrimSpace(*role)),
		OrderedBy: *orderedBy, OrderedVia: *orderedVia, PasswordHash: pwHash}, now)
	if err != nil {
		if errors.Is(err, store.ErrNotFound) {
			return fail(fmt.Errorf("tenant %s does not exist", *tenant))
		}
		if errors.Is(err, store.ErrUnknownRole) {
			return fail(fmt.Errorf("role %q is not a role of tenant %s", *role, *tenant))
		}
		return fail(err)
	}
	// What the transaction changed, never what was asked (SPL-6182).
	out := map[string]any{"tenant": *tenant, "email": strings.ToLower(strings.TrimSpace(*email)),
		"human_id": res.HumanID, "role": rbac.Legacy(strings.TrimSpace(*role)), "created_human": res.CreatedHuman,
		"member_added": res.MemberAdded, "credential": provisionCredential(res), "status": "provisioned"}
	if res.Credential != "" {
		out["email_verified_now"] = res.VerifiedNow
		out["sessions_revoked"] = res.Credential == store.CredReplaced
	}
	if *orderedBy != "" {
		out["ordered_by"] = *orderedBy
	}
	fmt.Println(action.JSON(out))
	return 0
}

// provisionCredential names the credential outcome of one seat: "none"
// without --password-stdin, else created or replaced.
func provisionCredential(res store.ProvisionResult) string {
	if res.Credential == "" {
		return "none"
	}
	return res.Credential
}

// passwordHashFromStdin reads a native password from STDIN (never argv or
// env: one trailing newline is stripped, empty is refused) and hashes it with
// Argon2id at the deployed floor (native_config minArgon2*): the stored PHC
// string carries its own params, so login verifies regardless.
func passwordHashFromStdin() (string, error) {
	raw, err := io.ReadAll(io.LimitReader(os.Stdin, 4096))
	if err != nil {
		return "", fmt.Errorf("read password from stdin: %w", err)
	}
	pw := strings.TrimSuffix(string(raw), "\n") // exactly one trailing newline
	if pw == "" {
		return "", fmt.Errorf("--password-stdin was set but STDIN was empty")
	}
	h, err := auth.HashPassword(pw, auth.Argon2Params{MemoryKiB: 19456, Iterations: 2})
	if err != nil {
		return "", fmt.Errorf("hash password: %w", err)
	}
	return h, nil
}

// cmdHubResetPassword replaces a forgotten native password from the
// operator's terminal (SPL-1635): the local private hub has no mail, so the
// reset link (auth.AdminPasswordReset) cannot reach the owner. The new
// password comes on STDIN only (--password-stdin is required); in one
// transaction the credential's hash is replaced and every session of its
// human revoked. --tenant limits it to a member of that tenant. An email with
// no password credential exits 1 and changes nothing.
func cmdHubResetPassword(args []string) int {
	fs := flag.NewFlagSet("hub-reset-password", flag.ContinueOnError)
	tenant := fs.String("tenant", "", "only reset a member of this tenant (optional)")
	email := fs.String("email", "", "the password credential's email (lower-cased)")
	dsn := fs.String("db", os.Getenv("SPOOL_HUB_DB_DSN"), "postgres DSN (default $SPOOL_HUB_DB_DSN)")
	pwStdin := fs.Bool("password-stdin", false, "required: read the new password from STDIN (one trailing newline stripped, empty refused)")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if strings.TrimSpace(*email) == "" || !*pwStdin || *dsn == "" || (*tenant != "" && !msg.ValidTenantID(*tenant)) {
		return fail(fmt.Errorf("--email, --password-stdin and --db / $SPOOL_HUB_DB_DSN are required (--tenant, when given, a valid slug)"))
	}
	pwHash, err := passwordHashFromStdin()
	if err != nil {
		return fail(err)
	}
	ctx, stop := interruptible()
	defer stop()
	st, err := openStore(ctx, *dsn, store.PoolLimits{}, 0, zerolog.Nop())
	if err != nil {
		return fail(err)
	}
	defer st.Close()
	r, ok := st.(store.PasswordResetter)
	if !ok {
		return fail(fmt.Errorf("this store cannot reset a password"))
	}
	hum, err := r.ResetNativePassword(ctx, *tenant, *email, pwHash, time.Now().UTC())
	switch {
	case errors.Is(err, auth.ErrCredNotFound):
		return fail(fmt.Errorf("no password credential for that email: nothing changed"))
	case errors.Is(err, store.ErrNotTenantMember):
		return fail(fmt.Errorf("that email is no member of tenant %s: nothing changed", *tenant))
	case err != nil:
		return fail(err)
	}
	fmt.Println(action.JSON(map[string]any{"human_id": hum, "status": "reset", "email_verified": true, "sessions_revoked": true}))
	return 0
}

// cmdHubClearLockout ends the native sign-in lockout of one email (spec 015
// FR-006b, SPL-6182): it drops the address's counted wrong sign-ins (rdb
// 0311 native_login_failures), from every client address, on every hub
// instance at once, with no redeploy. The verdict carries the count, never
// the email. An address with nothing counted exits 0 with cleared 0.
func cmdHubClearLockout(args []string) int {
	fs := flag.NewFlagSet("hub-clear-lockout", flag.ContinueOnError)
	email := fs.String("email", "", "the locked email (lower-cased)")
	dsn := fs.String("db", os.Getenv("SPOOL_HUB_DB_DSN"), "postgres DSN (default $SPOOL_HUB_DB_DSN)")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	subj := strings.ToLower(strings.TrimSpace(*email))
	if !strings.Contains(subj, "@") || *dsn == "" {
		return fail(fmt.Errorf("--email (an address) and --db / $SPOOL_HUB_DB_DSN are required"))
	}
	ctx, stop := interruptible()
	defer stop()
	pg, err := store.OpenPostgres(ctx, *dsn)
	if err != nil {
		return fail(err)
	}
	defer pg.Close()
	n, err := (auth.PgCredStore{Pool: pg.Pool()}).ClearLoginFailures(ctx, subj)
	if err != nil {
		return fail(err)
	}
	fmt.Println(action.JSON(map[string]any{"status": "cleared", "cleared": n}))
	return 0
}

func cmdHubInvite(args []string) int {
	fs := flag.NewFlagSet("hub-invite", flag.ContinueOnError)
	tenant := fs.String("tenant", "", "tenant id")
	email := fs.String("email", "", "the invitee's verified sign-in email")
	role := fs.String("role", store.RoleTenantOwner, "a role id (specs/025): "+strings.Join(rbac.RoleIDs, "|")+"; legacy owner|member map to biz_owner|developer")
	ttl := fs.Duration("ttl", 7*24*time.Hour, "how long the invite stays open")
	dsn := fs.String("db", os.Getenv("SPOOL_HUB_DB_DSN"), "postgres DSN (default $SPOOL_HUB_DB_DSN)")
	orderedBy := fs.String("ordered-by", "", "the human who ordered this invite (a HUM-* id, CLE-77778); recorded as provenance")
	orderedVia := fs.String("ordered-via", "", "the agent or channel that carried the order, e.g. CLE-34967 (optional)")
	noMail := fs.Bool("no-mail", false, "write the invite only, send no invitation email")
	mf := inviteMailFlags(fs)
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if !msg.ValidTenantID(*tenant) || *email == "" || *ttl <= 0 || *dsn == "" {
		return fail(fmt.Errorf("--tenant (valid slug), --email, a positive --ttl and --db / $SPOOL_HUB_DB_DSN are required"))
	}
	ctx, stop := interruptible()
	defer stop()
	st, err := store.OpenPostgres(ctx, *dsn)
	if err != nil {
		return fail(err)
	}
	defer st.Close()
	now := time.Now().UTC()
	in := store.Invite{TenantID: *tenant, Email: *email, Role: *role, InvitedBy: store.AdmittedOperator,
		ExpiresAt: now.Add(*ttl), OrderedBy: *orderedBy, OrderedVia: *orderedVia}
	if err := st.PutInvite(ctx, in, now); err != nil {
		if errors.Is(err, store.ErrNotFound) {
			return fail(fmt.Errorf("tenant %s does not exist (or --ordered-by names no human)", *tenant))
		}
		if errors.Is(err, store.ErrUnknownRole) {
			return fail(fmt.Errorf("role %q is not a role of tenant %s", *role, *tenant))
		}
		return fail(err)
	}
	out := map[string]any{"tenant": *tenant, "role": rbac.Legacy(*role), "expires_at": in.ExpiresAt.UTC().Format(time.RFC3339), "status": "invited"}
	if in.OrderedBy != "" {
		out["ordered_by"] = in.OrderedBy
	}
	if in.OrderedVia != "" {
		out["ordered_via"] = in.OrderedVia
	}
	if *noMail {
		out["mail"] = map[string]any{"outcome": "skipped_no_mail_flag"}
		fmt.Println(action.JSON(out))
		return 0
	}
	res, err := mf.send(ctx, st, *tenant, *email)
	out["mail"] = res
	fmt.Println(action.JSON(out))
	if err != nil {
		return fail(err)
	}
	return 0
}

// cmdHubInviteMail (re)sends the invitation email for an existing invite
// (010 FR-016): open invites only, --min-gap / --max-sends enforced in the
// DB. Exit 0 = sent; 3 = not sent (accepted, expired, rate limited, not
// found, or transport none); 1 = error.
func cmdHubInviteMail(args []string) int {
	fs := flag.NewFlagSet("hub-invite-mail", flag.ContinueOnError)
	tenant := fs.String("tenant", "", "tenant id")
	email := fs.String("email", "", "the invitee's email (the invite key)")
	dsn := fs.String("db", os.Getenv("SPOOL_HUB_DB_DSN"), "postgres DSN (default $SPOOL_HUB_DB_DSN)")
	mf := inviteMailFlags(fs)
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if !msg.ValidTenantID(*tenant) || *email == "" || *dsn == "" {
		return fail(fmt.Errorf("--tenant (valid slug), --email and --db / $SPOOL_HUB_DB_DSN are required"))
	}
	ctx, stop := interruptible()
	defer stop()
	st, err := store.OpenPostgres(ctx, *dsn)
	if err != nil {
		return fail(err)
	}
	defer st.Close()
	res, err := mf.send(ctx, st, *tenant, *email)
	fmt.Println(action.JSON(map[string]any{"tenant": *tenant, "mail": res}))
	if err != nil {
		return fail(err)
	}
	if res.Outcome != invitemail.Sent && res.Outcome != invitemail.Logged {
		return 3
	}
	return 0
}

type inviteMailOpts struct {
	appURL, locale, defLocale *string
	minGap                    *time.Duration
	maxSends                  *int
}

func inviteMailFlags(fs *flag.FlagSet) inviteMailOpts {
	return inviteMailOpts{
		appURL:    fs.String("app-url", os.Getenv("SPOOL_HUB_AUTH_APP_URL"), "the env's WUI origin https://<fqdn> (default $SPOOL_HUB_AUTH_APP_URL)"),
		locale:    fs.String("locale", "", "mail locale (default: --default-locale; the invitee has none stored)"),
		defLocale: fs.String("default-locale", envOr("SPOOL_HUB_DEFAULT_LOCALE", "en"), "the WUI's unprefixed locale (default $SPOOL_HUB_DEFAULT_LOCALE)"),
		minGap:    fs.Duration("min-gap", invitemail.DefaultMinGap, "least time between two sends of one invite"),
		maxSends:  fs.Int("max-sends", invitemail.DefaultMaxSends, "most sends per invite since it was (re)created"),
	}
}

func envOr(k, def string) string {
	if v := strings.TrimSpace(os.Getenv(k)); v != "" {
		return v
	}
	return def
}

// send mails through the SPOOL_HUB_MAIL_* relay. Transport none sends
// nothing and claims nothing ("skipped_no_relay").
func (o inviteMailOpts) send(ctx context.Context, st *store.Postgres, tenant, email string) (invitemail.Result, error) {
	res := invitemail.Result{To: mail.Digest(email)}
	mc, err := mail.Load()
	if err != nil {
		return res, err
	}
	if mc.Transport == mail.TransportNone {
		res.Outcome = "skipped_no_relay"
		return res, nil
	}
	sender, log := cliInviteMailLoggers(mc, logging.New(&config.Config{LogLevel: "info", LogFormat: "json"}))
	return invitemail.Send(ctx, invitemail.Deps{Store: st, Sender: sender, Delivers: mc.Delivers(), Log: log,
		AppURL: *o.appURL, Locale: *o.locale, DefaultLocale: *o.defLocale,
		Limits: store.InviteMailLimits{MinGap: *o.minGap, MaxSends: *o.maxSends}}, tenant, email)
}

// cliInviteMailLoggers pairs send's two loggers: the mail Sender gets base,
// to which its log sink adds component=mail, and the CLI's own lines get
// component=cli. One component key per line (the b42-01 rule).
func cliInviteMailLoggers(mc *mail.Config, base zerolog.Logger) (mail.Sender, zerolog.Logger) {
	return mc.Sender(base), base.With().Str("component", "cli").Logger()
}

// cmdRootKeygen creates a tenant ROOT keypair (the renter's key; it pins and
// revokes box keys). The private key is written 0600 and never printed.
func cmdRootKeygen(args []string) int {
	fs := flag.NewFlagSet("root-keygen", flag.ContinueOnError)
	out := fs.String("out", "", "path for the private key (0600)")
	force := fs.Bool("force", false, "overwrite an existing key")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if *out == "" {
		return fail(fmt.Errorf("--out is required"))
	}
	if _, err := os.Stat(*out); err == nil && !*force {
		return fail(fmt.Errorf("%s exists (use --force to overwrite)", *out))
	}
	pub, priv, err := ed25519.GenerateKey(nil)
	if err != nil {
		return fail(err)
	}
	if err := os.WriteFile(*out, []byte(base64.StdEncoding.EncodeToString(priv)+"\n"), 0o600); err != nil {
		return fail(err)
	}
	fmt.Println(base64.StdEncoding.EncodeToString(pub))
	return 0
}

// cmdHubPin pins (or with --revoke unpins) a box key at the hub, signed by the
// tenant root key (POST / DELETE /v1/pins).
func cmdHubPin(cfg *config.Config, args []string) int {
	fs := flag.NewFlagSet("hub-pin", flag.ContinueOnError)
	box := fs.String("box", "", "box id")
	pubkey := fs.String("pubkey", "", "base64 box public key (not with --revoke)")
	rootKey := fs.String("root-key", cfg.TenantRootKey, "the tenant root private key: a file, the key text, or - for stdin (default $SPOOL_TENANT_ROOT_KEY)")
	force := fs.Bool("force", false, "replace a different existing key")
	revoke := fs.Bool("revoke", false, "revoke the box's pin")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	out, err := action.PublishPin(cfg, action.PinArgs{Box: *box, PubKey: *pubkey, RootKey: *rootKey, Force: *force, Revoke: *revoke})
	if err != nil {
		return fail(err)
	}
	fmt.Println(strings.TrimSpace(string(out)))
	return 0
}

func boxClient(cfg *config.Config) (*hubclient.Client, error) {
	if cfg.HubURL == "" {
		return nil, fmt.Errorf("$SPOOL_HUB_URL is not set (hub verbs need hub mode)")
	}
	c := hubclient.New(cfg)
	c.Log = logging.New(cfg).With().Str("component", "hubclient").Str("box", cfg.BoxID).Logger()
	c.MovedDesk = action.MovedDesk(cfg) // spec 169 T7b: a queued post to a moved topic
	// role=box hellos only: the box's fact sheet, collected once a day (the
	// Boxes page). The v2 file name: a v1 sheet lacks the agent user's CLIs
	// and swap 0, and would hide them for up to a day after an upgrade.
	c.Host = hubclient.HostFacts(filepath.Join(cfg.HubDir(), "host-facts-v2.json"), version, hubclient.AgentUser(cfg.FleetRoot))
	// t1 bc1a43e1: which agents really run, from the fleet tick's report
	c.AgentRun = hubclient.AgentRunReport(cfg.FleetRoot, time.Now)
	// t1 bc1a43e1 fix B: an agent not running for this long leaves the roster
	drop, err := hubclient.ParseDropAfter(cfg.AgentDropAfter)
	if err != nil {
		return nil, fmt.Errorf("$SPOOL_AGENT_DROP_AFTER: %w", err)
	}
	c.DropAfter = drop
	c.Keep = hubclient.ParseKeep(cfg.AgentKeep) // SPL-2803: desk service ids stay seated
	// spec 071 8.7.1: the box answers at most one box_sample per this period
	if c.BoxSampleMin, err = hubclient.ParseBoxSampleMin(os.Getenv("SPOOL_BOX_SAMPLE_MIN_S")); err != nil {
		return nil, fmt.Errorf("$SPOOL_BOX_SAMPLE_MIN_S: %w", err)
	}
	// spec 071 8.4.1 (row T14): a Refresh runs a fresh du into the cron's
	// cache; no $SPL_VAR_APP_DIR = the answer carries no top dirs
	if d := boxStatsDir(""); d != "" {
		c.BoxDu = &hubclient.BoxFreshDu{Dir: d}
	}
	if err := setQueueDurations(cfg, c); err != nil {
		return nil, err
	}
	return c, nil
}

// setQueueDurations sets the fallback queue's cnf durations on c (SPL-2165).
func setQueueDurations(cfg *config.Config, c *hubclient.Client) error {
	var err error
	if c.QueueWarnAfter, err = hubclient.ParseMinutes(cfg.QueueWarnAfter); err != nil {
		return fmt.Errorf("$SPOOL_QUEUE_WARN_AFTER: %w", err)
	}
	if c.QueueLogEvery, err = hubclient.ParseMinutes(cfg.QueueLogEvery); err != nil {
		return fmt.Errorf("$SPOOL_QUEUE_LOG_EVERY: %w", err)
	}
	return nil
}

// cmdHubQueue prints the box's fallback queue (hubclient.QueueHealth) from
// disk, so it answers with the sidecar up or down and needs no hub. Exit 3
// when the oldest pending envelope is past $SPOOL_QUEUE_WARN_AFTER (SPL-2165).
func cmdHubQueue(cfg *config.Config) int {
	c := hubclient.New(cfg)
	if err := setQueueDurations(cfg, c); err != nil {
		return fail(err)
	}
	h, err := c.QueueHealth()
	if err != nil {
		return fail(err)
	}
	fmt.Println(action.JSON(h))
	if h.Warn {
		return 3
	}
	return 0
}

// cmdHubSync runs one role=box session and prints what it did.
func cmdHubSync(cfg *config.Config) int {
	c, err := boxClient(cfg)
	if err != nil {
		return fail(err)
	}
	ctx, stop := interruptible()
	defer stop()
	r, err := c.Sync(ctx)
	fmt.Println(action.JSON(r))
	if err != nil {
		return fail(err)
	}
	return 0
}

// cmdHubBox runs the box's own hub verbs: sync, run, queue.
func cmdHubBox(cfg *config.Config, cmd string) int {
	switch cmd {
	case "hub-run":
		return cmdHubRun(cfg)
	case "hub-queue":
		return cmdHubQueue(cfg)
	}
	return cmdHubSync(cfg)
}

// cmdHubRun holds the box session until signalled.
func cmdHubRun(cfg *config.Config) int {
	c, err := boxClient(cfg)
	if err != nil {
		return fail(err)
	}
	// The daemon is the one caller that outlives its deliveries, so it is the
	// one that can take the terminal leg off the read loop. Stop
	// drains what is queued before the process leaves.
	// SPOOL_NOTIFY_ASYNC=0 is the rollback (specs/030 FR-007): no queue, so
	// notify.Deliver falls back to the synchronous path. Stop takes a nil.
	var q *notify.Queue
	if !cfg.NotifyAsyncOff() {
		q = notify.Start(cfg)
	}
	defer q.Stop()
	ctx, stop := interruptible()
	defer stop()
	startKeyDesk(ctx, cfg, c) // spec 127 X1: SPOOL_KEY_DESK=1 only
	startSigninRelay(cfg, c)  // spec 181 B11: SPOOL_SIGNIN_RELAY_CMD set only
	if err := c.Run(ctx); err != nil {
		return fail(err)
	}
	return 0
}

// cmdHubGetFile downloads one file by id from the hub into the local blob
// store, even when it is already held: a live proof of the file read door
// (do_spl_file_door_probe). Prints {"file_id","fetched"}; a refusal fails
// with the hub's not_found.
func cmdHubGetFile(cfg *config.Config, args []string) int {
	fs := flag.NewFlagSet("hub-get-file", flag.ContinueOnError)
	id := fs.String("file-id", "", "sha256 file id")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if *id == "" {
		return fail(fmt.Errorf("--file-id is required"))
	}
	c, err := boxClient(cfg)
	if err != nil {
		return fail(err)
	}
	c.Log = zerolog.Nop()
	ctx, stop := interruptible()
	defer stop()
	sess, err := c.Dial(ctx, wire.RoleCLI)
	if err != nil {
		return fail(err)
	}
	defer sess.Close()
	if err := sess.FetchFile(ctx, *id); err != nil {
		return fail(err)
	}
	fmt.Println(action.JSON(map[string]any{"file_id": *id, "fetched": true}))
	return 0
}

// cmdHubRSP prints {"task_id", "rsp"}: how many of the task's messages an
// RSP-* responder sent, from any box (c-082). Exit 1 when the hub cannot say.
func cmdHubRSP(cfg *config.Config, args []string) int {
	fs := flag.NewFlagSet("hub-rsp", flag.ContinueOnError)
	task := fs.String("task", "", "task id")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if *task == "" {
		return fail(fmt.Errorf("--task is required"))
	}
	c, err := boxClient(cfg)
	if err != nil {
		return fail(err)
	}
	c.Log = zerolog.Nop()
	ctx, stop := interruptible()
	defer stop()
	sess, err := c.Dial(ctx, wire.RoleCLI)
	if err != nil {
		return fail(err)
	}
	defer sess.Close()
	n, err := sess.RSPCount(ctx, *task)
	if err != nil {
		return fail(err)
	}
	fmt.Println(action.JSON(map[string]any{"task_id": *task, "rsp": n}))
	return 0
}

// cmdHubTail prints a task's hub topic (human lines, or --json NDJSON of the
// inner v:1); --follow keeps printing new messages until signalled.
// withEnvelopeChannel puts the envelope's channel first in an inner v:1
// object: {"channel":"<c>",...}. The channel is a hub-envelope field, never a
// v:1 one, so plain --json leaves it out; a reader that must know where a post
// was made (do_spl_take_auto, SPL-3542) asks for it. "" is a DM.
func withEnvelopeChannel(inner []byte, channel string) []byte {
	if len(inner) < 2 || inner[0] != '{' {
		return inner
	}
	ch, _ := json.Marshal(channel)
	out := append([]byte(`{"channel":`), ch...)
	if string(inner) != "{}" {
		out = append(out, ',')
	}
	return append(out, inner[1:]...)
}

func cmdHubTail(cfg *config.Config, args []string) int {
	fs := flag.NewFlagSet("hub-tail", flag.ContinueOnError)
	task := fs.String("task", "", "task id")
	follow := fs.Bool("follow", false, "keep streaming new messages")
	asJSON := fs.Bool("json", false, "emit the inner v:1 objects as NDJSON")
	withChannel := fs.Bool("with-channel", false, `--json plus the envelope's "channel" on each line ("" = a DM)`)
	agentCount := fs.Bool("agent-count", false, `print only {"task_id","agents"}: how many of the task's messages an agent sent, from ANY box (SPL-4444)`)
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if *task == "" {
		return fail(fmt.Errorf("--task is required"))
	}
	if *agentCount && (*follow || *asJSON || *withChannel) {
		return fail(fmt.Errorf("--agent-count prints a count: no --follow, --json or --with-channel"))
	}
	c, err := boxClient(cfg)
	if err != nil {
		return fail(err)
	}
	c.Log = zerolog.Nop()
	ctx, stop := interruptible()
	defer stop()
	sess, err := c.Dial(ctx, wire.RoleCLI)
	if err != nil {
		return fail(err)
	}
	defer sess.Close()
	if *agentCount {
		n, err := sess.AgentCount(ctx, *task)
		if err != nil {
			return fail(err)
		}
		fmt.Println(action.JSON(map[string]any{"task_id": *task, "agents": n}))
		return 0
	}
	_, err = sess.Tail(ctx, *task, *follow, func(e *wire.Envelope) {
		m, err := e.Inner()
		if err != nil {
			return
		}
		if *asJSON || *withChannel {
			raw, _ := msg.Marshal(m)
			if *withChannel {
				raw = withEnvelopeChannel(raw, e.Channel)
			}
			fmt.Println(string(raw))
			return
		}
		fmt.Printf("%s  %s@%s -> %s@%s  [%s]  %s\n", m.TS, m.From, e.FromBox, m.To, e.ToBox, m.Kind, m.Body)
	})
	if err != nil {
		return fail(err)
	}
	return 0
}

// authMainTenant is the workspace of the main page for sign-in (SPL-9799):
// the apex tenant, else SPOOL_HUB_AUTH_MAIN_TENANT (the standalone stack's
// one workspace), else "" (no main workspace).
func authMainTenant(hc *config.Hub) string {
	if hc.WUIApexTenant != "" {
		return hc.WUIApexTenant
	}
	return hc.AuthMainTenant
}
