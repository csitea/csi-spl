// Package hub is the spool hub process (`spool serve`, spec 003): a stateless
// HTTPS + WebSocket server. Boxes authenticate with a challenge-response hello
// signed by their box key, send box-signed envelopes, and receive recv / tail
// frames on the same socket; REST carries files and pins (contracts/
// http-v1.md) and, when 008 is enabled, POST /v1/cicd-logs. State lives in internal/store (Postgres) and internal/blob
// (GCS); the live-socket map and upload tokens are per-process memory, which
// M1 makes sound by running with max-instances=1 (OQ-05).
package hub

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"errors"
	"fmt"
	"net/http"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/coder/websocket"
	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/auth"
	"github.com/csitea/csi-spl/spool-hub-api/internal/billing"
	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/cicdlogs"
	"github.com/csitea/csi-spl/spool-hub-api/internal/edge"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub/embedassets"
	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/topicpdf"
	"github.com/csitea/csi-spl/spool-hub-api/internal/vendorkey"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Options configures a Server. Every duration and limit comes from cnf
// (config.Hub); tests set them directly.
type Options struct {
	Store store.Store
	Blob  blob.Store
	// Docs is the docs bucket (docs.go): repo paths + tree.json. nil = off.
	Docs blob.Store
	// WorkspaceDocs resolves each workspace's own docs store (specs/075
	// Phase 2, workspace_docs.go). nil = the routes are off.
	WorkspaceDocs *WorkspaceDocs
	// DocMediaDeny is the extensions a Qto doc's media upload refuses (spec
	// 190 C3, cnf SPOOL_HUB_DOC_MEDIA_DENY); empty = DefaultDocMediaDeny.
	DocMediaDeny []string
	// RepoEdit switches on editing the Repo Docs (spec 075 repo-edit, T08,
	// repo_docs_edit.go): cnf env.docs.repo_edit. nil = off, every edit
	// route 404s; it also needs Docs and a store with the edit queue.
	RepoEdit *RepoEdit
	// RepoSync switches on the hub's own GitHub sync of workspace repos
	// (spec 143 releases-projects.md row B-6b, repo_sync.go). nil = off.
	RepoSync *RepoSync
	// RepoSyncWebhookSecret mounts POST /v1/webhooks/github when RepoSync
	// is on too (SPL-6006, repo_sync_routes.go); "" = not mounted.
	RepoSyncWebhookSecret string
	Log                   zerolog.Logger
	TenantHostPattern     string // "{tenant}.<fqdn>"
	// IssueAttrs: "required" (and "", the production default) makes
	// checkIssueAttrs refuse a new issue without its required attributes,
	// IssueAttrLines (SPL-8203, issue_required_attrs.go); "optional" lets it
	// through.
	IssueAttrs string
	// WUIApexTenant is the workspace served at the bare <fqdn>; "" = none.
	WUIApexTenant string
	HelloSkew     time.Duration
	HelloTimeout  time.Duration
	// HelloStoreTimeout bounds a hello's store work, pin check to welcome
	// (SPL-2238); 0 = helloStoreTimeoutDefault.
	HelloStoreTimeout time.Duration
	UploadTokenTTL    time.Duration
	// UploadTokenKey signs the upload tokens so every instance checks them,
	// a box's only on its own revision (SPL-1815, SPL-1826,
	// upload_token.go); nil = the per-process map only.
	UploadTokenKey []byte
	// InviteIDKey keys the opaque INV- id of an open invite (SPL-5706,
	// invited_members.go) so a masked caller cannot confirm a guessed
	// address; nil = a random key per process.
	InviteIDKey []byte
	// JoinTokenTTL is an agent join token's lifetime (spec 073 4.1, cnf
	// SPOOL_HUB_JOIN_TOKEN_TTL, bounds in config.checkLimits); 0 = the mint
	// route answers 503 join_tokens_off.
	JoinTokenTTL   time.Duration
	QueueTTL       time.Duration
	QueueMaxPerBox int
	// SPL-987 back-fill of a newly seated channel agent (backfill.go):
	// topics active within BackfillWindow, newest BackfillMax messages.
	// 0 window = the 168h default; BackfillMax 0 = no back-fill.
	BackfillWindow time.Duration
	BackfillMax    int
	// SPL-997: a human post that no agent it was meant for could hear goes to
	// ONE online fallback agent of the tenant (fallback.go). Zero = off, so a
	// rig that does not ask for it sees no extra frame.
	Fallback bool
	// Wake (spec 059 S1): listen for the store's wake-up (store.Waker) and
	// push a row another process queued for a box this process holds at
	// once, instead of at the next relay tick. false = off, so a rig that
	// asserts the relay tick sees no early delivery.
	Wake bool
	// RoleLeaseStale (spec 059 S5, role_group.go): a fleet lease not renewed
	// for this long no longer narrows a channel post to its holder's box.
	// 0 = DefaultRoleLeaseStale, the lease loops' LEASE_STALE.
	RoleLeaseStale time.Duration
	// WakeWUI (spec 059 S3): fan a message another process stored out to
	// the browser sockets this process holds (store.WUIWaker). false = off,
	// so a rig with two servers on one store sees each line once per socket.
	WakeWUI bool
	// HumanPostGuard (SPL-2584, human_post_guard.go): refuse a box send to a
	// person that is a non-blocker DM the person did not start, or a body
	// that person already got from an agent in the last 24 h. false = off
	// (the zero value: test rigs post agent DMs as fixtures).
	HumanPostGuard bool
	// TopicLoopCap (spec 182 5.1, topic_loop_fire.go): the fires per
	// discussion loop per hour (SPOOL_HUB_TOPIC_LOOP_CAP). 0 = 12.
	TopicLoopCap int
	// UnansweredGrace (SPL-1225): a signed human post that no agent replied to
	// in its topic within this grace is escalated to the tenant's responder by
	// the relay sweep, whatever the (stale) roster says about who is online.
	// 0 = off. See relay.go escalateUnanswered and store.UnansweredPosts.
	UnansweredGrace time.Duration
	// ReescalateEvery / ReescalateMax (SPL-1225 miss fix): a post escalated but
	// still unanswered is re-escalated (re-poke + rotate the responder) this
	// long after its last attempt, up to ReescalateMax attempts total. 0 /
	// <2 = off. See relay.go reescalate and store.ReescalatablePosts.
	ReescalateEvery time.Duration
	ReescalateMax   int

	RetentionAlerts   time.Duration
	RetentionChannels time.Duration
	AllowTextOnly     bool // hub.allow_text_only_when_file_missing (OQ-11)
	Version           string
	Commit            string // -ldflags main.commit; "unknown" in dev builds
	BuiltAt           string // -ldflags main.builtAt (RFC3339 UTC)
	// SchemaHead is the newest migration the image bundles (spec 072 A45);
	// serve refused to start on a database behind it. "" = not checked.
	SchemaHead string
	// Revision names the process a browser socket is on (bug B, 4ecb4b0d):
	// Cloud Run's $K_REVISION, else a per-process id. See revision.go.
	Revision string
	Env      string // lde | dev | prd; GET / shows it, the deploy record keeps it
	Now      func() time.Time
	// Quota: 0 = unlimited. Enforced on send / pin / PUT file (006 T012).
	QuotaMessagesPerMonth int
	QuotaPins             int
	QuotaFileBytes        int64
	CICD                  *cicdlogs.Service // nil = 008 route not registered (M1 default)
	// Viewer API (contracts/view-v1.md): door mode ("" = token) and the CORS
	// allow-list (empty = same-origin only).
	ViewDoor        string
	ViewCORSOrigins []string
	// OriginTenant (SPL-959): the WUI tenant hosts; nil = off (the session's
	// tenant, and only the exact CORS entries).
	OriginTenant *OriginTenant
	// LobbyTaskID is cnf SPOOL_HUB_LOBBY_TASK_ID (wui-live-ws.md §1); "" = lobby off.
	LobbyTaskID string
	// TopicHeads is SPOOL_HUB_TOPIC_HEADS (spec 099 5.1): off (""), shadow or
	// on; TopicHeadsSample shadows 1 topic list in that many (<1 = 1).
	TopicHeads       string
	TopicHeadsSample int
	// Auth is the social sign-in surface (spec 010, /api/v1/auth/*); nil = not
	// mounted. It is not tenant-scoped: the routes answer on any Host.
	Auth *auth.Handler
	// WUIKey is the box-wui signing key (specs/014); nil = no key: box-wui
	// cannot be pinned and nothing is dispatched. WUIDispatch signs and
	// delivers a browser send that names an agent (SPOOL_HUB_WUI_DISPATCH).
	WUIKey      ed25519.PrivateKey
	WUIDispatch bool
	// BoxWUIPinSweep is cnf hub.box_wui_pin_sweep (SPOOL_HUB_BOX_WUI_PIN_SWEEP,
	// spec 158 10.6 item 3): the retention sweep pins the hub's box-wui key in
	// every workspace with no box-wui pin row (SweepWUIPins). Default off.
	BoxWUIPinSweep bool
	// Payments is the M2 checkout surface (006 checkout-v1, /api/v1/checkout*
	// and /api/v1/webhooks/payment); nil = not mounted. Not tenant-scoped.
	Payments interface{ Register(mux *http.ServeMux) }
	// Edge is the in-app edge protection (017 FR-SEC-004, cnf
	// SPOOL_HUB_EDGE_* + SPOOL_HUB_TRUSTED_PROXY_HOPS); zero = every limit off.
	Edge edge.Limits
	// ClientIPProbe mounts GET /v1/debug/client-ip (SPOOL_HUB_CLIENT_IP_PROBE).
	ClientIPProbe bool
	// PingInterval / PingTimeout: socket liveness on /v1/ws and /v1/wui/ws. A
	// peer that misses a pong for PingTimeout is closed. 0 interval = no pings.
	PingInterval time.Duration
	PingTimeout  time.Duration
	// WSMaxLife closes a /v1/ws or /v1/wui/ws socket with 1012 max_life after
	// this long, less up to a fifth (SPOOL_HUB_WS_MAX_LIFE, ws_maxlife.go); the
	// peer redials. It bounds how long a retired Cloud Run instance holds a
	// max_instances slot. 0 = no cap.
	WSMaxLife time.Duration
	// UnroutedAfter closes every /v1/ws and /v1/wui/ws socket with 1012
	// unrouted once no request but the health probe came for this long
	// (SPOOL_HUB_WS_UNROUTED_AFTER, ws_unrouted.go): Cloud Run routes no more
	// to the instance, and its sockets would hold a max_instances slot until
	// their max life. 0 = off.
	UnroutedAfter time.Duration
	// BoxRefresh is the Refresh button's wait and limits (spec 071 7.5,
	// box_refresh.go; cnf SPOOL_HUB_BOX_REFRESH_*); a zero field is its default.
	BoxRefresh BoxRefreshLimits
	// MsgVersion is the v of the messages the hub composes itself (WUI posts,
	// dispatch), cnf SPOOL_HUB_MSG_VERSION (specs/020); 0 = msg.Version.
	MsgVersion int
	// Authorizer answers a human's permissions in a tenant (specs/025); nil =
	// the store-backed rbac.Authorizer. Set by code only (a test seam).
	Authorizer Authorizer
	// SessionID returns the member-session human id of a browser request; nil
	// = Auth.SessionForTenant. Set by code only (a test seam), never by env.
	SessionID func(r *http.Request, tenant string) (string, error)
	// SearchRatePerMin caps GET /v1/view/search per (tenant, reader) per
	// minute (search-v1 §5.1); 0 = 30. SearchBudget is the per-statement time
	// budget; 0 = 7 s.
	SearchRatePerMin int
	SearchBudget     time.Duration
	// ViewTimeout is the hard limit of one /v1/view/* request (SPL-2866,
	// view_deadline.go); 0 = none.
	ViewTimeout time.Duration
	// KeysWriteLimit is the per-human hourly ceiling on key writes (specs/023
	// FR-008); 0 = keysWritesPerHour.
	KeysWriteLimit int
	// EventsWriteLimit is the per-human hourly ceiling on event-log writes
	// (specs/005 events-v1); 0 = eventsWritesPerHour.
	EventsWriteLimit int
	// FileUsageTTL: how long a tenant's listed file bytes are trusted by the
	// upload quota (fileusage.go); 0 = defaultFileUsageTTL. Code only.
	FileUsageTTL time.Duration
	// InviteMail mails the invitation after POST /v1/members/invites stored
	// it (010 FR-016 via invitemail.Send); nil = the invite is stored, no mail.
	InviteMail InviteMailer
	// Operator invite surface (CLE-77780, operator.go): the box operator
	// creates/mails/revokes invites FROM the hub, so no box dials SMTP. The
	// routes act only when OperatorEmails is non-empty AND OperatorVerify is
	// set (else they answer 404). OperatorEmails is the allow-list of Google
	// service-account emails (the env SA) whose verified id token authorises a
	// call; OperatorAudience is the token audience the hub expects (the hub's
	// own URL; "" skips the audience check). OperatorVerify validates a bearer
	// token and OperatorMail sends the invite mail with the full result.
	OperatorEmails   []string
	OperatorAudience string
	OperatorVerify   OperatorVerify
	OperatorMail     OperatorMailer
	// OperatorTenant is the cnf operator workspace (spec 074, operator_workspaces.go):
	// only an ADMIN of the operator workspace, in a member session, may list,
	// create, change, suspend or archive the instance's workspaces. The
	// database flag (tenants.is_operator, rdb 0116) wins; this is the bootstrap
	// value claimed at start and used while no row is flagged. "" with no
	// flag = those routes are off.
	OperatorTenant string
	// NetvisorWorkspace is the one workspace that keeps Netvisor finance data
	// (spec 125 B5, netvisor.go; cnf SPOOL_HUB_NETVISOR_WORKSPACE): every
	// Netvisor route serves it only. "" = those routes are off (404).
	NetvisorWorkspace string
	// TaxWorkspace is the one workspace that keeps the main box's tax index
	// (spec 143 taxes-tab.md, SPL-6438, tax.go; cnf SPOOL_HUB_TAX_WORKSPACE):
	// the Costs > Taxes routes serve it only. "" = those routes are off
	// (404).
	TaxWorkspace string
	// DemoWorkspace is the one workspace a demo_user may act in (specs/077,
	// demo.go); "" = the demo is off (SPOOL_HUB_DEMO_ENABLED false, the
	// default): a demo_user membership grants nothing and GET /v1/demo is 404.
	DemoWorkspace string
	// CommunityWorkspace is the main workspace (t1), the one a
	// community_visitor sits in (specs/215, community_gate.go); "" = no gate,
	// and such a seat is no membership anywhere. CommunityEnabled false (no
	// setting feeds it yet) = the same for the seat, with the gate still up.
	CommunityWorkspace string
	CommunityEnabled   bool
	// MarketingWorkspaces is the outer marketing allow-list (spec 090,
	// marketing_switch.go): workspace ids, or the one entry "all". A
	// workspace outside it gets 404 on every /v1/marketing route; inside it,
	// its admin turns marketing on or off (tenants.marketing_enabled).
	MarketingWorkspaces []string
	// MarketingLinkedIn connects LinkedIn accounts and shares the blog with
	// them (spec 090, SPL-1634, marketing_channels.go); nil = not configured.
	MarketingLinkedIn *MarketingLinkedIn
	// MarketingMeta connects Facebook Pages and Instagram accounts (spec
	// 090 T033, SPL-4254, marketing_meta_channels.go); nil = not configured:
	// every /v1/marketing/facebook route answers 503 not_configured.
	MarketingMeta *MarketingMeta
	// MarketingX connects X accounts and posts on them (spec 090 X row,
	// SPL-5194, marketing_x_channels.go); nil = not configured: every
	// /v1/marketing/x route answers 503 not_configured.
	MarketingX *MarketingX
	// MarketingLinkedInOrg connects LinkedIn Company Pages and posts as them
	// (spec 090 T041, SPL-5258, marketing_linkedin_org_channels.go); nil = not
	// configured: every /v1/marketing/linkedin-org route answers 503
	// not_configured.
	MarketingLinkedInOrg *MarketingLinkedInOrg
	// Gcal connects a member's own Google Calendar (spec 149 B5, SPL-3208,
	// gcal_connect.go); nil = off: every /v1/me/google-calendar route is 404.
	Gcal *GcalConnect
	// ContactsWorkspaces is the contacts kill switch (spec 154 2.9, cnf
	// contacts.workspaces): workspace ids, or the one entry "all"; empty = off,
	// every /v1/me/contacts route answers 404 (contacts.go).
	ContactsWorkspaces []string
	// ContactsPhotos is the Google contacts picture fetch (spec 154 11.4,
	// cnf contacts.photo_hosts and contacts.photo_max_per_person,
	// contacts_photo.go); no Hosts = no picture is fetched.
	ContactsPhotos ContactsPhotoConfig
	// MemberCardNameOnlyWorkspaces are the workspaces whose member card
	// answers the name only, never the address (spec 154 section 12.4,
	// member_card.go); config defaults it to t1. Empty = the address in
	// every workspace but the demo.
	MemberCardNameOnlyWorkspaces []string
	// InstanceAdminWorkspace is the workspace whose admins are the instance
	// admins of scheduled tasks (spec 187 5.1, D10; operator_tasks.go);
	// config defaults it to t1. Empty = t1.
	InstanceAdminWorkspace string
	// DemoMaxStay is how long a demo seat lasts (specs/077 FR-005,
	// demo_stay.go); <= 0 = store.DefaultDemoMaxStay. GET /v1/demo shows it
	// and the stay sweep gives a seat admitted before T009 that end.
	DemoMaxStay time.Duration
	// DemoAgentTurns caps a demo_user's agent turns per visit (specs/077
	// 3.7, demo_quota.go); <= 0 = DefaultDemoAgentTurns.
	DemoAgentTurns int
	// DemoPostsPerMinute and DemoPostsPerDay cap a demo_user's posts
	// (specs/077 T012, demo_post_quota.go); <= 0 = the Default*.
	DemoPostsPerMinute int
	DemoPostsPerDay    int
	// NotesEnabled is the Notes kill switch, hub env SPOOL_HUB_NOTES_ENABLED
	// (spec 155 section 6): off, every /v1/me/realm/notes route answers 404
	// notes_off (realm_notes.go).
	NotesEnabled bool
	// NotesAgentAddEnabled is hub env SPOOL_HUB_NOTES_AGENT_ADD_ENABLED (spec
	// 155 2.11, section 6): off, or NotesEnabled off, the box-socket note_add
	// op answers 404 notes_off (notes_agent.go); the routes are untouched.
	NotesAgentAddEnabled bool
	// CalendarOutlookImportEnabled is hub env
	// SPOOL_HUB_CALENDAR_OUTLOOK_IMPORT_ENABLED (spec 180 FR-11): off, PUT
	// /v1/operator/calendar/import/outlook answers 404 (calendar_operator_import.go).
	CalendarOutlookImportEnabled bool
	// EmbedEnabled is cnf env.hub.embed.enabled (specs/121, off until T207):
	// off, every /v1/embed/* route answers as an unknown path.
	// EmbedTokenLife is the visitor token's sliding life and hard cap;
	// EmbedMessageMaxBytes the bytes of one visitor post (embed_visitor.go).
	EmbedEnabled         bool
	EmbedTokenLife       store.EmbedTokenLife
	EmbedMessageMaxBytes int
	// EmbedRelinkMail mails a visitor's relink link (specs/121 T206,
	// embed_relink.go); nil = no relay, nothing is mailed.
	EmbedRelinkMail EmbedRelinkMailer
	// VendorKeySealer seals a workspace's own vendor keys (spec 127 H1, spec
	// 159 T1, vendor_keys.go) under cnf vendor_keys.kms_key and the
	// fingerprint pepper. nil = every /v1/vendor-keys route answers 503
	// vendor_keys_off: there is no unsealed write.
	VendorKeySealer *vendorkey.Sealer
	// VendorKeyMail mails each key set, replace and remove to every admin
	// and biz owner (spec 159 3); nil = stored and audited, nobody mailed.
	VendorKeyMail VendorKeyMailer
	// SigninRelayKinds is hub env SPOOL_HUB_SIGNIN_RELAY_KINDS (spec 181
	// B11): the vendor kinds whose web-UI sign-in relay is on, one switch
	// per vendor, each only after that vendor's written OK (Q-14 A) or the
	// owner's own decision (agy, with no vendor OK: spec 159 4.3). Empty, the
	// default, = off for every vendor: the relay answers 403
	// signin_relay_off (signin_relay.go).
	SigninRelayKinds []string
	// OperatorSigninRelayKinds is hub env
	// SPOOL_HUB_OPERATOR_SIGNIN_RELAY_KINDS (spec 192 4.1, Q-3 B): the
	// switch of the operator workspace alone, which reads it in place of
	// SigninRelayKinds (signin_relay.go). The config default is "claude";
	// empty here = off.
	OperatorSigninRelayKinds []string
	// InvoiceReminderMail mails the day-15 reminder of an unpaid monthly
	// invoice to each biz owner (spec 181 B12, invoice_reminder.go); nil = no
	// relay, no reminder is claimed.
	InvoiceReminderMail InvoiceReminderMailer
	EmbedLimits         EmbedLimits // specs/121 T105: the section 6 limits (embed_abuse.go)
	// FileStreamLimits are spec 160 3.7's hub caps (file_streams.go); a zero
	// field is its default (store.FileStreamLimits.Norm).
	FileStreamLimits store.FileStreamLimits
	// TopicPDF is spec 183 7.1.5's renderer (topic_export.go): a
	// topicpdf.HTTPRenderer on SPOOL_PDF_URL, whose Timeout is cnf
	// hub.pdf.timeout. nil = GET /v1/topics/{task_id}/export.pdf answers 503
	// render_unavailable.
	TopicPDF topicpdf.Renderer
	// CostLabelTranslator drafts a cost label in the other locales (spec 123
	// 16.6.3, cost_labels_machine.go): a translate.Client on
	// SPOOL_HUB_COST_LABELS_TRANSLATE_URL. nil = no draft, the texts stay
	// missing for the night's fill. CostLabelsTranslateTimeout is the one
	// deadline of a label's calls (0 = 8 s).
	CostLabelTranslator        CostLabelTranslator
	CostLabelsTranslateTimeout time.Duration
}

// Server is one hub process.
type Server struct {
	o      Options
	suffix string // TenantHostPattern without "{tenant}"

	mu    sync.Mutex
	boxes map[[2]string]*session // (tenant, box) → the role=box session
	// left: when this instance saw a box's own socket close (presence.go).
	left     map[[2]string]time.Time
	hosts    boxHosts              // box_facts.go: the OS and run-times each box said at hello
	locks    lockSnaps             // box_lock_view.go: the last box locks read per workspace, for the live fan-out
	sessions map[*session]struct{} // every live socket (both roles)
	tokens   map[string]uploadToken
	// tokenSweptAt: when mintToken last dropped expired tokens (CLE-34986:
	// it walked the whole map on EVERY mint, under mu).
	tokenSweptAt time.Time
	wui          map[*wuiConn]struct{} // browser live sockets (wui.go)
	fanned       fannedSet             // wui_wake.go (spec 059 S3), its own lock
	flowPushes   flowPushes            // flow_push.go: the members owed fresh Flow counts, its own lock
	wuiWaking    atomic.Bool           // the WUI wake worker runs: it pushes the flow mark frames (flow.go)
	repoHooks    sync.Map              // repo_sync_routes.go: the webhook syncs in flight, per (tenant, slug) (SPL-6006 C1)
	humans       humanIDs
	online       map[[2]string]int // (tenant, HUM-*) → open browser sockets (presence)
	closing      bool
	routedAt     atomic.Int64 // ws_unrouted.go: the last routed request, unix ns
	cicd         *cicdlogs.Service
	edge         *edge.Guard
	keysLim      *edge.Window // keys.go, per-human writes
	evLim        *edge.Window // events.go, per-human writes
	joinLim      *edge.Window // join_tokens.go, per-human mint / revoke
	redeemLim    *edge.Window // join_tokens.go, per-address redeems
	calWebLim    *edge.Window // calendar_web.go, per-address signed-out reads

	searchRate   *edge.Window  // search.go, per (tenant, reader)
	searchPlaces chan struct{} // search_place.go, the searches running now
	fileUsage    *fileUsage    // fileusage.go, per-tenant stored file bytes

	backfilling   sync.Map // backfill.go: [4]string seat -> in flight
	communityMiss sync.Map // community_gate.go: HUM-* -> until when "no community seat" holds

	statusSwept statusSweeps // human_status.go: last expiry sweep per tenant, its own lock
	relayDue    relayCadence // relay.go: when the slow relay sweeps last ran, its own lock
	samples     boxSamples   // box_refresh.go: the pending box_sample requests (spec 071 T5), its own lock
	refreshes   boxRefreshes // box_refresh.go: the Refresh runs in flight and the hour's starts per tenant (row T6)
	relays      signinRelays // signin_relay.go: the live sign-in relays (spec 181 B11), its own lock

	heads *headShadow // view.go: the topic-head shadow's sampler and counters (spec 099)

	// lanePutRace runs between a lane put's pause read and its store
	// write (box_lane_state.go putLane); nil but in the race test.
	lanePutRace func()
}

type uploadToken struct {
	tenant, box string
	member      string // the WUI socket's member session ("" = a box); specs/077 files.write
	expires     time.Time
}

// helloTimeoutDefault is how long a new socket has to say hello when
// Options.HelloTimeout is 0.
const helloTimeoutDefault = 10 * time.Second

// helloStoreTimeoutDefault bounds a hello's store work when
// Options.HelloStoreTimeout is 0 (SPL-2238: without it a hello on an
// exhausted pool waited forever, holding its connection).
const helloStoreTimeoutDefault = 10 * time.Second

// New returns a Server. It fails fast on a malformed option.
func New(o Options) (*Server, error) {
	if o.Store == nil || o.Blob == nil {
		return nil, errors.New("hub: store and blob are required")
	}
	if !strings.HasPrefix(o.TenantHostPattern, "{tenant}.") {
		return nil, fmt.Errorf("hub: tenant host pattern %q must start with %q", o.TenantHostPattern, "{tenant}.")
	}
	if o.Now == nil {
		o.Now = func() time.Time { return time.Now().UTC() }
	}
	if o.Authorizer == nil {
		o.Authorizer = defaultAuthorizer(o.Store)
	}
	switch o.ViewDoor {
	case "":
		o.ViewDoor = ViewDoorToken
	case ViewDoorToken, ViewDoorOff:
	case ViewDoorSession:
		if o.Auth == nil {
			return nil, errors.New("hub: view door session needs the sign-in surface (Options.Auth)")
		}
	default:
		return nil, fmt.Errorf("hub: view door %q must be token, session or off", o.ViewDoor)
	}
	if o.WUIDispatch && len(o.WUIKey) != ed25519.PrivateKeySize {
		return nil, errors.New("hub: WUI dispatch needs a box-wui ed25519 private key")
	}
	if o.SearchRatePerMin <= 0 {
		o.SearchRatePerMin = searchRateDefault
	}
	if o.SearchBudget <= 0 {
		o.SearchBudget = searchBudgetDefault
	}
	if o.HelloTimeout == 0 {
		o.HelloTimeout = helloTimeoutDefault
	}
	if o.HelloStoreTimeout == 0 {
		o.HelloStoreTimeout = helloStoreTimeoutDefault
	}
	if o.PingInterval > 0 && o.PingTimeout <= 0 {
		o.PingTimeout = writeTimeout
	}
	o.Revision = revisionOr(o.Revision)
	if err := topicHeadsOption(&o); err != nil {
		return nil, err
	}
	s := &Server{
		o: o, suffix: strings.ToLower(strings.TrimPrefix(o.TenantHostPattern, "{tenant}")),
		boxes: map[[2]string]*session{}, left: map[[2]string]time.Time{}, sessions: map[*session]struct{}{},
		tokens: map[string]uploadToken{}, wui: map[*wuiConn]struct{}{}, online: map[[2]string]int{},
		edge: edge.NewGuard(o.Edge, o.Log, o.Now), searchRate: edge.NewWindow(time.Minute, o.Now), searchPlaces: newSearchPlaces(o.Store),
		fileUsage: newFileUsage(o.FileUsageTTL), heads: newHeadShadow(o.TopicHeads, o.TopicHeadsSample),
	}
	s.routedAt.Store(o.Now().UnixNano()) // ws_unrouted.go: the watch counts from the start
	if o.WorkspaceDocs != nil {
		s.fileUsage.extra = s.docAssetBytes // spec 114 R3: a workspace's pictures count
	}
	if o.CICD != nil {
		o.CICD.Bus = s
		s.cicd = o.CICD
	}
	return s, nil
}

// topicHeadsOption checks o.TopicHeads ("" = off) and switches a store that
// can read topic heads (rdb 0144, store.Postgres) to them only for on.
func topicHeadsOption(o *Options) error {
	switch o.TopicHeads {
	case "":
		o.TopicHeads = TopicHeadsOff
	case TopicHeadsOff, TopicHeadsShadow, TopicHeadsOn:
	default:
		return fmt.Errorf("hub: topic heads %q must be off, shadow or on", o.TopicHeads)
	}
	if o.TopicHeadsSample < 1 {
		o.TopicHeadsSample = 1
	}
	if hs, ok := o.Store.(interface{ SetTopicHeads(on bool) }); ok {
		hs.SetTopicHeads(o.TopicHeads == TopicHeadsOn)
	}
	return nil
}

// Handler returns the HTTP surface (http-v1.md §1) behind the shared middleware.
func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	// GET / is a public hello so the product hosts show something at the root.
	mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		w.WriteHeader(http.StatusOK)
		fmt.Fprintf(w, "%s ok\n", strings.TrimSpace("spool-hub "+s.o.Env))
	})
	health := func(w http.ResponseWriter, _ *http.Request) {
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
	}
	// /healthz for local use; /v1/health because Cloud Run reserves some paths
	// ending in "z" and the LB health check needs one it will pass (FR-023).
	mux.HandleFunc("GET /healthz", health)
	mux.HandleFunc("GET /v1/health", health)
	mux.HandleFunc("GET /version", s.handleVersion)
	mux.HandleFunc("GET /v1/ws", s.handleWS)
	mux.HandleFunc("POST /v1/files", s.handlePutFile)
	mux.HandleFunc("GET /v1/files/{file_id}", s.handleGetFile)
	s.routePins(mux) // + spec 073 join tokens
	if s.cicd != nil {
		mux.HandleFunc("POST /v1/cicd-logs", s.handleCICDLogs)
	}
	s.routeView(mux)
	mux.HandleFunc("GET /v1/wui/ws", s.handleWUIWS)
	mux.HandleFunc("GET /v1/wui/revision", s.handleWUIRevision) // bug B, revision.go
	mux.HandleFunc("GET /v1/wui/pubkey", s.handleWUIPubkey)
	mux.HandleFunc("DELETE /v1/files/{file_id}", s.handleDeleteFile)
	mux.HandleFunc("POST /v1/channels", s.handleCreateChannel)
	s.routeMessages(mux) // edit, delete, merge, kind, issue, archive, topic
	s.routeMoves(mux)    // specs/045 + 714c7028
	s.routePromote(mux)  // 8f588edd
	s.routeMe(mux)       // SPL-1034, spec 096
	s.routeTeamHours(mux)
	mux.HandleFunc("DELETE /v1/messages/{msg_id}/reactions", s.handleDeleteReaction)
	mux.HandleFunc("OPTIONS /v1/messages/{msg_id}/reactions", s.reactionPreflight)
	mux.HandleFunc("OPTIONS /v1/channels", s.channelsPreflight)
	s.routeChannelMembers(mux)
	s.routeChannelAIAgents(mux)        // SPL-1684
	s.routeChannelDefaultPriority(mux) // spec 150 v1.8 B18, SPL-6776
	s.routeMembers(mux)
	s.routeOperator(mux)       // CLE-77780: backend invite create/mail/revoke
	s.routeTenantSettings(mux) // specs/046
	s.routeWorkItems(mux)      // specs/039 issues, specs/089 calendar
	s.routeSections(mux)       // perf, release notes, docs, box stats, the embed
	mux.HandleFunc("OPTIONS /v1/files", s.filesPreflight)
	if s.o.Auth != nil {
		s.o.Auth.Register(mux)
		s.registerKeys(mux)
		s.registerEvents(mux)
	}
	if s.o.Payments != nil {
		s.o.Payments.Register(mux)
	}
	s.routeClientIPProbe(mux)
	// The edge limits sit inside authCORS so a 429 on /api/v1/auth/* still
	// carries the CORS headers the WUI needs to read it.
	// frameGuard: no hub response may be framed, bar an embed's chat page
	// (specs/121 T201, embed_serve.go).
	inner := frameGuard(etagViews(s.viewDeadline(s.edge.Wrap(s.communityGate(mux)))))
	if s.o.Auth != nil {
		return s.middleware(compressJSON(s.authCORS(inner)))
	}
	return s.middleware(compressJSON(inner))
}

// routeMessages mounts the per-message routes (and the attachment remove),
// in the order Handler registered them before r59-01 (SPL-5485).
func (s *Server) routeMessages(mux *http.ServeMux) {
	mux.HandleFunc("PATCH /v1/messages/{msg_id}", s.handleEditMessage) // specs/032
	mux.HandleFunc("DELETE /v1/messages/{msg_id}", s.handleDeleteMessage)
	mux.HandleFunc("OPTIONS /v1/messages/{msg_id}", s.editPreflight)
	mux.HandleFunc("DELETE /v1/attachments/{file_id}", s.handleRemoveAttachment) // SPL-1560
	mux.HandleFunc("OPTIONS /v1/attachments/{file_id}", s.attachmentPreflight)
	mux.HandleFunc("POST /v1/messages/{msg_id}/merge", s.handleMergeMessage)
	mux.HandleFunc("OPTIONS /v1/messages/{msg_id}/merge", s.mergePreflight)
	mux.HandleFunc("PATCH /v1/messages/{msg_id}/kind", s.handleSetMessageKind) // SPL-952
	mux.HandleFunc("OPTIONS /v1/messages/{msg_id}/kind", s.kindPreflight)
	mux.HandleFunc("POST /v1/messages/{msg_id}/issue", s.handleMakeBlockerIssue) // t1 5ea2e615: the owner decides
	mux.HandleFunc("OPTIONS /v1/messages/{msg_id}/issue", s.makeIssuePreflight)
	mux.HandleFunc("PUT /v1/messages/{msg_id}/reactions", s.handlePutReaction)
	mux.HandleFunc("PUT /v1/messages/{msg_id}/archive", s.handleArchiveTopic) // specs/041
	mux.HandleFunc("DELETE /v1/messages/{msg_id}/archive", s.handleArchiveTopic)
	mux.HandleFunc("DELETE /v1/messages/{msg_id}/topic", s.handleDeleteTopic)
	mux.HandleFunc("OPTIONS /v1/messages/{msg_id}/archive", s.topicPreflight)
	mux.HandleFunc("OPTIONS /v1/messages/{msg_id}/topic", s.topicPreflight)
}

// routeSections mounts the self-contained sections, one routeX each, so
// Handler stays within its 80-line longFuncs ceiling (maxFuncLinesListed in the
// clean-code gate; any function not listed gets 75) (SPL-1036).
func (s *Server) routeSections(mux *http.ServeMux) {
	s.routePerfIngest(mux)      // spec 066 L2: POST /v1/perf/samples, fire-and-forget
	s.routePerfSummary(mux)     // spec 066 L3: GET /v1/admin/perf/summary
	s.routeUICounts(mux)        // SPL-7607: POST /v1/perf/ui-counts + GET /v1/admin/perf/ui-counts
	s.routeReleaseNotes(mux)    // spec 065 L4: /v1/release-notes + the operator ingest
	s.routeDocs(mux)            // the Docs section: GET /v1/docs/{path...}
	s.routeOpenAPI(mux)         // spec 104 §4.2: GET /v1/openapi.json
	s.routeWorkspaceDocs(mux)   // specs/075 Phase 2: /v1/workspace/docs/{path...}
	s.routeDocTree(mux)         // spec 113 T004: /v1/workspace/doctree (outline + grid)
	s.routeBoxStats(mux)        // rdb 0117: GET /v1/tenant/box-stats
	s.routeVendorLimits(mux)    // SPL-9190: GET /v1/vendor-limits, vendor_limits.go
	s.routeBoxRefresh(mux)      // spec 071 T6: POST /v1/tenant/box-stats/refresh
	s.routeBoxLocks(mux)        // spec 025 box owner lock 6.2: /v1/boxes/{box}/lock, box_lock_routes.go
	s.routeCostRead(mux)        // spec 123 lane 4b: GET /v1/tenant/costs, cost_read.go
	s.routeCostCloudDays(mux)   // SPL-4187: GET /v1/tenant/costs/cloud, cost_cloud_days.go
	s.routeCostProject(mux)     // spec 123 P01: GET /v1/tenant/costs/project, cost_project.go
	s.routeFXRates(mux)         // SPL-2108, rdb 0200: the costs' second-currency rates, fx_rates.go
	s.routeFleetTokens(mux)     // spec 140, rdb 0199: GET /v1/operator/fleet-tokens
	s.routeFleetLanes(mux)      // spec 153 3.3, rdb 0221: GET /v1/operator/fleet-lanes, fleet_lanes_view.go
	s.routeFleetQueue(mux)      // spec 153 3.22.3, row Q3: GET /v1/operator/fleet-queue, fleet_queue_view.go
	s.routeFleetAskOrder(mux)   // spec 153 3.22.6-7, rdb 0323: PUT /v1/operator/fleet-asks/{ask_id}/{priority,position}, fleet_ask_order.go
	s.routeFleetRoster(mux)     // spec 153 3.18, SPL-4786: GET /v1/operator/fleet-roster, operator_roster_view.go
	s.routeZombieTopics(mux)    // spec 166 3.2 row B5: GET /v1/operator/zombie-topics, zombie_topics.go
	s.routeLanesView(mux)       // spec 153 3.6, B6: GET /v1/view/lanes, a workspace's own, workspace_lanes_view.go
	s.routeLogEvents(mux)       // spec 162 3.2, B3: the Workspace and System logs, log_events.go
	s.routeFileStreams(mux)     // spec 160 3.4, B3: GET /v1/view/file-streams, file_streams_view.go
	s.routeFleetPaid(mux)       // SPL-2342, rdb 0205: paid items + effective price, fleet_token_paid.go
	s.routeCostEntries(mux)     // SPL-4383, rdb 0245: Cloud infra + HR cost entries, cost_entries.go
	s.routeHRCosts(mux)         // SPL-5433, rdb 0280: hr people, components, the month lock, hr_costs.go
	s.routeHRPayroll(mux)       // SPL-5433 step c, rdb 0284: hr rates, the employer side, book, hr_payroll.go
	s.routeHRWorker(mux)        // SPL-5433 step d, rdb 0286: worker shares, tax cards, payslips, hr_worker.go
	s.routeCostAllocations(mux) // SPL-5291, rdb 0275: an estate cost split to workspaces, cost_allocations.go
	s.routeCostSplits(mux)      // SPL-5768, rdb 0293: the token and person splits, cost_splits.go
	s.routeUseMinutes(mux)      // SPL-5709, rdb 0289: hours of use per person and workspace, use_minutes.go
	s.routeFleetDesks(mux)      // spec 158 4.2.2, rdb 0230: PUT/DELETE /v1/operator/fleet-desks/{box}, operator_fleet_desks.go
	s.routeFleet(mux)           // spec 158 4.2.3-4, rdb 0243: GET /v1/fleet/workspaces, POST /v1/fleet/enrol, fleet_workspaces.go
	s.routeReportingSQL(mux)    // spec 143 3: POST /v1/reporting/sql, the owner and admins, reporting_sql.go
	s.routeCategories(mux)      // spec 143 4.5, rdb 0204: activity categories + token rollup, categories.go
	s.routeEmbedVisitor(mux)    // specs/121 T104: /v1/embed/{embed_id}/*, off unless EmbedEnabled
	s.routeEmbedPow(mux)        // specs/121 T105: /v1/embed/{embed_id}/challenge, off unless EmbedEnabled
	s.routeEmbedAdmin(mux)      // specs/121 T203: /v1/tenant/embeds*, owner only, off unless EmbedEnabled
	s.routeEmbedSignIn(mux)     // specs/121 T205: POST /v1/embed/{embed_id}/signin, off unless EmbedEnabled
	// specs/121 T201: /embed/*, per-embed frame-ancestors; T202 passes its assets.
	s.routeEmbedServe(mux, s.o.EmbedEnabled, embedassets.FS)
	s.routeEmbedStaff(mux)  // specs/121 T106: /v1/tenant/embed-visitors*, staff, off unless EmbedEnabled
	s.routeEmbedRelink(mux) // specs/121 T206: the e-mail relink, off unless EmbedEnabled
	// spec 143 T025: POST /v1/operator/deploys, operator_deploys.go
	s.routeOperatorDeploys(mux)
	s.routeReportingReleases(mux) // spec 143 T020/T021: /v1/reporting/releases/{daily,commits}
	s.routeContacts(mux)          // spec 154 B3: /v1/me/contacts*, contacts.go
	// spec 163 B1: GET /v1/reporting/marketing, owner + admins, reporting_marketing.go
	s.routeReportingMarketing(mux)
	s.routeNetvisor(mux) // spec 125 B5: /v1/view/netvisor/*, /v1/netvisor/*, the Netvisor owner only, netvisor.go
	s.routeTax(mux)      // spec 143 taxes-tab.md S2: /v1/view/tax/overview, persons of the tax workspace, tax.go
	// SPL-4697: /v1/reporting/incomes (owner) + PUT /v1/operator/incomes, reporting_incomes.go
	s.routeReportingIncomes(mux)
	s.routeChannelBoxPins(mux) // spec 164 B2: /v1/channels/{channel}/box-pins + the operator PUT, channel_box_pins.go
	s.routeTopicBoxPins(mux)   // spec 164 D2: /v1/topics/{task_id}/box-pins, topic_box_pins.go
	s.routeRepoSync(mux)       // spec 143 B-6b part 2: "Sync now" + the GitHub webhook, repo_sync_routes.go
	s.routeTopicExport(mux)    // spec 183 7.1.1: GET /v1/topics/{task_id}/export.pdf, topic_export.go
	// spec 158 10.8 row V1: GET /v1/operator/workspaces/{id}/readiness, operator_readiness.go
	s.routeOperatorReadiness(mux)
	s.routeOperatorClusterShare(mux)
	s.routeWorkspaceCancel(mux)  // spec 181 B9: POST /v1/operator/workspaces/{id}/cancel, workspace_cancel.go
	s.routeWorkspaceDelete(mux)  // spec 203 B4: delete-inventory, freeze, delete, delete-verify, workspace_delete.go
	s.routeOperatorInvoices(mux) // spec 181 B13: the overdue invoices and mark paid, operator_invoices.go
	s.routeTasks(mux)            // spec 187 S7: /v1/tasks, the workspace scheduled tasks, tasks_routes.go
	s.routeOperatorTasks(mux)    // spec 187 S6: /v1/operator/task*, the instance level, operator_tasks.go
	s.routeObjectLabels(mux)     // spec 187 S11: PUT/DELETE /v1/{topics,messages}/{id}/labels/{label_id}, object_labels.go
	s.routeMessageTags(mux)      // spec 212 M1: GET/POST/DELETE /v1/messages/{msg_id}/tags, message_tags.go
	s.routeViews(mux)            // spec 209 A2: /v1/views, the saved searches, views.go
}

// handleVersion is public, like /healthz: the deploy acceptance check (T037),
// plus the schema head serve checked at start (spec 072 A45) and the topic
// list read (topic_heads, spec 099: the triggers action refuses unless off).
func (s *Server) handleVersion(w http.ResponseWriter, _ *http.Request) {
	v := map[string]string{"version": s.o.Version, "commit": s.o.Commit, "built_at": s.o.BuiltAt}
	if s.o.SchemaHead != "" {
		v["schema_head"] = s.o.SchemaHead
	}
	v["topic_heads"] = s.o.TopicHeads // spec 099 5.1: off | shadow | on
	writeJSON(w, http.StatusOK, v)
}

// routeClientIPProbe mounts GET /v1/debug/client-ip when cnf asks for it.
func (s *Server) routeClientIPProbe(mux *http.ServeMux) {
	if s.o.ClientIPProbe {
		mux.HandleFunc("GET "+edge.PathProbe, s.edge.Probe)
		mux.HandleFunc("GET "+edge.PathProbeAuth, s.edge.Probe)
	}
}

// Shutdown closes every live socket with 1001 (graceful drain); the caller
// shuts the http.Server down separately (hijacked sockets are not tracked there).
// All sockets close together: a peer that never answers the close frame holds
// its Close for up to the library's 5 s handshake wait, so one after another a
// few such browsers outlasted Cloud Run's 10 s SIGTERM grace (SPL-4522).
func (s *Server) Shutdown() {
	s.mu.Lock()
	s.closing = true
	all := make([]*session, 0, len(s.sessions))
	for x := range s.sessions {
		all = append(all, x)
	}
	var browsers []*wuiConn
	for c := range s.wui {
		browsers = append(browsers, c)
	}
	s.mu.Unlock()
	var wg sync.WaitGroup
	for _, c := range browsers {
		wg.Add(1)
		go func(c *wuiConn) {
			defer wg.Done()
			c.close(websocket.StatusGoingAway, "shutdown")
		}(c)
	}
	for _, x := range all {
		wg.Add(1)
		go func(x *session) {
			defer wg.Done()
			x.close(websocket.StatusGoingAway, "shutdown")
		}(x)
	}
	wg.Wait()
}

// closeTenantBoxes closes every live box socket of tenant (both roles) with
// 4401 unpinned_box; it returns how many. They leave the live maps at once, so
// nothing more is routed to them and their end announces no presence. Each
// close runs on its own: a silent peer holds its Close for up to 5 s.
func (s *Server) closeTenantBoxes(tenant string) int {
	var gone []*session
	s.mu.Lock()
	for x := range s.sessions {
		if x.tenant == tenant {
			gone = append(gone, x)
			delete(s.sessions, x)
		}
	}
	for k := range s.boxes {
		if k[0] == tenant {
			delete(s.boxes, k)
		}
	}
	s.mu.Unlock()
	for _, x := range gone {
		go x.close(wire.CloseUnauthorized, "unpinned_box")
	}
	return len(gone)
}

// closeTenantWUI is closeTenantBoxes for tenant's browser sockets, closed
// with 4401 reason.
func (s *Server) closeTenantWUI(tenant, reason string) int {
	var gone []*wuiConn
	s.mu.Lock()
	for c := range s.wui {
		if c.tenant == tenant {
			gone = append(gone, c)
			delete(s.wui, c)
		}
	}
	for k := range s.online {
		if k[0] == tenant {
			delete(s.online, k)
		}
	}
	s.mu.Unlock()
	for _, c := range gone {
		go c.close(wire.CloseUnauthorized, reason)
	}
	return len(gone)
}

// keepalive pings conn every PingInterval until ctx ends; a missed pong within
// PingTimeout closes the socket (017 FR-SEC-004: a half-open or unread socket does not
// keep its slot until the Cloud Run request timeout). It closes without a
// close handshake: a peer that ignores pings would not answer one either. The
// pong is read by the handler's own read loop, which every socket has.
func (s *Server) keepalive(ctx context.Context, conn *websocket.Conn) {
	if s.o.PingInterval <= 0 {
		return
	}
	go func() {
		t := time.NewTicker(s.o.PingInterval)
		defer t.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-t.C:
				pctx, cancel := context.WithTimeout(ctx, s.o.PingTimeout)
				err := conn.Ping(pctx)
				cancel()
				if err != nil {
					if ctx.Err() == nil {
						conn.CloseNow() //nolint:errcheck
					}
					return
				}
			}
		}
	}()
}

// RunSweeper applies retention every interval until ctx ends, and deletes
// the blobs no retained message carries every fileSweepEvery (SweepFiles).
func (s *Server) RunSweeper(ctx context.Context, interval time.Duration) {
	t := time.NewTicker(interval)
	defer t.Stop()
	ft := time.NewTicker(fileSweepEvery)
	defer ft.Stop()
	dt := time.NewTicker(demoSweepEvery) // specs/077 T009: the stay sweep
	defer dt.Stop()
	bt := time.NewTicker(backfillEvery)
	defer bt.Stop()
	s.PostPublicNotices(ctx)      // rdb 0173: the #public notice of every existing tenant
	s.PostIssueBacklogs(ctx)      // rdb 0194: the "Issue backlog" topic the backfill linked
	go s.runGcalSync(ctx)         // spec 149 B6a: the Google Calendar sync, its own ticker
	go s.runContactsSync(ctx)     // spec 154 B8: the Google Contacts sync, its own ticker
	go s.runTopicLoopTimer(ctx)   // spec 182 4.2 step 5: the time loops, its own ticker
	go s.runInvoiceReminders(ctx) // spec 181 B12: the day-15 invoice reminder, its own ticker
	go s.runWorkspacePurge(ctx)   // spec 181 B9: a cancelled workspace's hub data, 30 days on
	go s.runScheduledTasks(ctx)   // spec 187 8.2: the scheduled task runner, its own ticker
	for {
		select {
		case <-ctx.Done():
			return
		case <-bt.C:
			s.backfillLive(ctx)
		case <-dt.C:
			s.SweepDemo(ctx)
		case <-ft.C:
			r, err := s.SweepFiles(ctx, s.o.Now())
			if err != nil {
				s.o.Log.Error().Err(err).Int("deleted", r.Deleted).Msg("file retention sweep")
				continue
			}
			if r.Deleted > 0 {
				s.o.Log.Info().Int("scanned", r.Scanned).Int("deleted", r.Deleted).Msg("file retention sweep")
			}
		case <-t.C:
			if !s.sweepRetention(ctx) {
				continue
			}
			s.sweepClones(ctx)
			s.SweepEmbed(ctx)          // specs/121 T105: expired visitor tokens, stale embed counters
			s.sweepMemberActivity(ctx) // CLE-77799: Activity-log auth-row retention
			s.sweepUseMinutes(ctx)     // SPL-5709, rdb 0289: 400-day hours-of-use rows
			s.sweepAgentLifecycle(ctx) // spec 063 section 12: 90-day event log
			s.sweepPerfSamples(ctx)    // spec 066 section 4: 30-day WUI perf samples
			s.sweepUICounts(ctx)       // SPL-7607, rdb 0365: 90-day WUI usage counts
			s.sweepBoxStats(ctx)       // rdb 0117: 30-day box load + memory history
			s.sweepBoxBeats(ctx)       // rdb 0147: 2-day box beats (spec 102 10.2)
			s.sweepFleetTokens(ctx)    // spec 140 3.6, rdb 0199: 30-day minutes, 365-day rollups
			s.sweepFileStreams(ctx)    // spec 160 3.7 row B6, rdb 0237: 7-day lines, the workspace caps
			s.sweepHours(ctx)          // spec 107 4.2: hours freeze + 45-day minutes
			s.sweepEmbedRetention(ctx) // specs/121 4.4: visitor channels, 30 days after the last message
			s.SweepContacts(ctx)       // spec 154 2.6 B3: soft-deleted contacts, 30 days
			s.SweepChannelMoves(ctx)   // spec 169 T17 (8.5.6): a move no box picked up in 15 min
			s.PostPublicNotices(ctx)   // rdb 0173: a tenant made outside the hub gets its notice
			s.SweepWUIPins(ctx)        // spec 158 P2: a workspace with no box-wui pin row is pinned
			s.PostIssueBacklogs(ctx)   // rdb 0194: a relink to a tenant's backlog topic
			s.SweepScheduledTasks(ctx) // spec 187 4.4: deleted tasks and their runs, 30 days on
		}
	}
}

// sweepRetention applies retention once; false when the sweep failed. A
// failure because ctx ended (the hub shuts down) is one INFO line with
// stopped=true, not ERROR (SPL-8721).
func (s *Server) sweepRetention(ctx context.Context) bool {
	r, err := s.o.Store.Sweep(ctx, s.o.Now())
	if err != nil {
		errOrStopped(ctx, &s.o.Log).Err(err).Msg("retention sweep")
		return false
	}
	if r.Expired+r.Purged+r.Pruned > 0 {
		s.o.Log.Info().Int("expired", r.Expired).Int("purged", r.Purged).Int("pruned", r.Pruned).Msg("retention sweep")
	}
	return true
}

func (s *Server) mintToken(tenant, box, member string) (string, time.Time) {
	if len(s.o.UploadTokenKey) > 0 { // SPL-1815, SPL-1826: upload_token.go
		exp := s.o.Now().Add(s.o.UploadTokenTTL)
		return signUploadToken(s.o.UploadTokenKey, s.o.Revision, uploadToken{tenant: tenant, box: box, member: member, expires: exp}), exp
	}
	b := make([]byte, 32)
	// crypto/rand.Read never returns an error since Go 1.24: a failed read fatals inside.
	rand.Read(b) //nolint:errcheck
	tok := base64.RawURLEncoding.EncodeToString(b)
	exp := s.o.Now().Add(s.o.UploadTokenTTL)
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.o.Now()
	if now.Sub(s.tokenSweptAt) >= tokenSweepEvery { // lazy cleanup, at most once a sweep period
		s.tokenSweptAt = now
		for k, v := range s.tokens {
			if now.After(v.expires) {
				delete(s.tokens, k)
			}
		}
	}
	s.tokens[tok] = uploadToken{tenant: tenant, box: box, member: member, expires: exp}
	return tok, exp
}

// dropTenantTokens forgets every upload token of tenant this process minted
// into its map; it returns how many. A signed token (UploadTokenKey) is in no
// map: loadTenant refuses it, the workspace being suspended or gone.
func (s *Server) dropTenantTokens(tenant string) int {
	s.mu.Lock()
	defer s.mu.Unlock()
	n := 0
	for k, t := range s.tokens {
		if t.tenant == tenant {
			delete(s.tokens, k)
			n++
		}
	}
	return n
}

// tokenSweepEvery bounds how often a mint walks the token map.
const tokenSweepEvery = time.Minute

// tokenSlot is one connection's current upload token. A `token`
// frame minted a NEW token every time and each mint walked the whole map
// under the hub-wide mutex, so one socket looping {"type":"token"} grew the
// map without bound and stalled routing for every tenant. A connection now
// gets its current token back while more than half its TTL remains; only
// then is a new one minted.
type tokenSlot struct {
	mu  sync.Mutex
	tok string
	exp time.Time
}

// slotToken answers slot's token, minting one when none is left or it is in
// the second half of its life.
func (s *Server) slotToken(slot *tokenSlot, tenant, box, member string) (string, time.Time) {
	slot.mu.Lock()
	defer slot.mu.Unlock()
	if slot.tok != "" && slot.exp.Sub(s.o.Now()) > s.o.UploadTokenTTL/2 {
		return slot.tok, slot.exp
	}
	slot.tok, slot.exp = s.mintToken(tenant, box, member)
	return slot.tok, slot.exp
}

func (s *Server) retention(channel string) time.Duration {
	if channel == "alerts" {
		return s.o.RetentionAlerts
	}
	return s.o.RetentionChannels
}

func (s *Server) skewOK(ts string) bool {
	t, err := time.Parse(time.RFC3339, ts)
	if err != nil {
		return false
	}
	d := s.o.Now().Sub(t)
	return d <= s.o.HelloSkew && d >= -s.o.HelloSkew
}

func writeJSON(w http.ResponseWriter, status int, v any) { wire.WriteJSON(w, status, v) }

// writeErr answers status with the wire error body. A 5xx also records its
// cause on the request's statusWriter, and the middleware turns that into
// the one ERROR line a 5xx leaves (availability plan R05: I-06 answered 99 x
// 500 with no line saying why). The response body does not change.
func writeErr(w http.ResponseWriter, status int, token, detail string) {
	if status >= 500 {
		noteCause(w, token, detail, nil)
	}
	wire.WriteError(w, status, token, detail)
}

// writeErrCause is writeErr for a handler that holds the error it answers
// with a 5xx: the ERROR line then carries it (err), not only the site.
func writeErrCause(w http.ResponseWriter, status int, token, detail string, err error) {
	if status >= 500 {
		noteCause(w, token, detail, err)
	}
	wire.WriteError(w, status, token, detail)
}

// noteCause records the first 5xx cause on the statusWriter under w (every
// writer in the chain unwraps to it). site is the handler line that
// answered, two frames up: writeErr or writeErrCause, then its caller.
func noteCause(w http.ResponseWriter, token, detail string, err error) {
	for w != nil {
		if sw, ok := w.(*statusWriter); ok {
			if sw.token == "" {
				sw.token, sw.detail, sw.err = token, detail, err
				if _, file, line, ok := runtime.Caller(2); ok {
					sw.site = filepath.Base(file) + ":" + strconv.Itoa(line)
				}
			}
			return
		}
		u, ok := w.(interface{ Unwrap() http.ResponseWriter })
		if !ok {
			return
		}
		w = u.Unwrap()
	}
}

func writeUnpaid(w http.ResponseWriter) {
	writeErr(w, billing.HTTPUnpaid, billing.TokenUnpaid, "tenant billing is unpaid")
}

func writeQuota(w http.ResponseWriter, detail string) {
	writeErr(w, billing.HTTPQuota, billing.TokenQuota, detail)
}

func (s *Server) quota() billing.Quota {
	return billing.Quota{
		MessagesPerMonth: s.o.QuotaMessagesPerMonth,
		Pins:             s.o.QuotaPins,
		FileBytes:        s.o.QuotaFileBytes,
	}
}

// ---- middleware: recover, request id, access log ----------------------------

type statusWriter struct {
	http.ResponseWriter
	status int
	// The 5xx cause writeErr noted (noteCause); empty for any other answer.
	token, detail, site string
	err                 error
}

func (w *statusWriter) WriteHeader(c int) {
	if w.status == 0 {
		w.status = c
	}
	w.ResponseWriter.WriteHeader(c)
}

func (w *statusWriter) Unwrap() http.ResponseWriter { return w.ResponseWriter }

func (s *Server) middleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := s.o.Now()
		s.noteRouted(r) // ws_unrouted.go
		rid := r.Header.Get("X-Request-ID")
		if rid == "" {
			rid = newRequestID()
		}
		w.Header().Set("X-Request-ID", rid)
		sw := &statusWriter{ResponseWriter: w}
		defer func() {
			rec := recover()
			var stack string
			if rec != nil { // spec 162 10.4.2: the stack before it unwinds further, for TopFrame
				stack = panicStack()
			}
			if rec != nil && sw.status == 0 {
				writeErrCause(sw, http.StatusInternalServerError, "internal", "internal error", fmt.Errorf("panic: %v", rec))
			}
			trace := s.Evlog().traceField(r) // Cloud Logging's trace (10.4.2); "" = none
			if sw.status >= 500 || rec != nil {
				s.logServerError(r, rid, sw, rec, stack, trace)
			}
			// Path only: no query string, no Authorization, no token (Constitution VII).
			ev := s.o.Log.Info().Str("request_id", rid).Str("method", r.Method).Str("path", r.URL.Path).
				Str("host", r.Host).Int("status", sw.status).Dur("dur", s.o.Now().Sub(start))
			if trace != "" {
				ev = ev.Str(evlogTraceKey, trace)
			}
			ev.Msg("http")
		}()
		next.ServeHTTP(sw, r)
	})
}

// logServerError writes the one ERROR line a 5xx (or a panic) leaves: the
// request id, method, route and the cause writeErr noted. Same redaction as
// the access log: the path and the mux pattern only, never the query string,
// a header, the body or a token (Constitution VII). Then one sighting of
// the backend error log (spec 162 10.4.2): an in-memory add, flushed by the
// evlog-flush loop; with the person of the session cookie, read without
// the store. trace is Cloud Logging's trace field, "" = none.
func (s *Server) logServerError(r *http.Request, rid string, sw *statusWriter, rec any, stack, trace string) {
	route := r.Pattern
	if route == "" {
		route = r.Method + " " + r.URL.Path
	}
	ev := s.o.Log.Error().Str("request_id", rid).Str("method", r.Method).Str("route", route).
		Str("path", r.URL.Path).Int("status", sw.status)
	if trace != "" {
		ev = ev.Str(evlogTraceKey, trace)
	}
	if sw.token != "" {
		ev = ev.Str("token", sw.token).Str("detail", sw.detail).Str("site", sw.site)
	}
	if sw.err != nil {
		ev = ev.Err(sw.err)
	}
	if rec != nil {
		ev.Interface("panic", rec).Msg(handlerPanicMsg)
	} else {
		// The literal, not httpServerErrMsg: monitoring-incident-070.tst.sh reads it
		// from this source to keep the hub_errors metric filter off this line.
		ev.Msg("http 5xx")
	}
	s.serverErrSighting(r, sw, rec, stack)
}

// writeVersion is the v the hub stamps on a message it composes (specs/020).
func (s *Server) writeVersion() int {
	if s.o.MsgVersion == 0 {
		return msg.Version
	}
	return s.o.MsgVersion
}
