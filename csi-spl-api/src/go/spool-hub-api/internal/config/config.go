// Package config loads the spool's runtime configuration from the environment,
// failing fast on a malformed value and resolving documented defaults. It
// uses caarlos0/env struct tags, scoped to the on-box spool.
package config

import (
	"crypto/ed25519"
	"encoding/base64"
	"errors"
	"fmt"
	"net"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/caarlos0/env/v10"

	"github.com/csitea/csi-spl/spool-hub-api/internal/cicdlogs"
	"github.com/csitea/csi-spl/spool-hub-api/internal/i18n"
	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
)

// Config is the resolved on-box spool configuration. Every value is an env var
// with a documented default (Constitution II/VI); nothing else is baked in.
type Config struct {
	// SpoolRoot is the on-box message tree: a pre-created system dir, separate
	// from any other tool's message tree (owner decision 2026-09-18).
	SpoolRoot string `env:"SPOOL_ROOT" envDefault:"/var/spool-hub"`
	// KeysDir holds the box PRIVATE key, strictly outside SpoolRoot. Empty here
	// means "$HOME/.spool/keys", resolved in Load.
	KeysDir string `env:"SPOOL_KEYS_DIR"`
	// PinsDir holds shared PUBLIC box pins. Empty here means "<SpoolRoot>/pins".
	PinsDir string `env:"SPOOL_PINS_DIR"`
	// BoxID names this box for its keypair and hub routing. No default: local
	// mode never needs it, and keygen/pin fail fast when it is unset.
	BoxID string `env:"SPOOL_BOX_ID"`
	// LogLevel is a zerolog level name (trace|debug|info|warn|error).
	LogLevel string `env:"SPOOL_LOG_LEVEL" envDefault:"info"`
	// LogFormat is "console" (CLI) or "json" (deployed).
	LogFormat string `env:"SPOOL_LOG_FORMAT" envDefault:"console"`
	// HubURL switches the box into hub mode (spec 003): the api host
	// https://api.<domain> (specs/026); a legacy https://<tenant>.<domain> still
	// works. Unset = the unchanged local 002 path.
	HubURL string `env:"SPOOL_HUB_URL"`
	// Tenant is the box's tenant, sent as X-Spool-Tenant (specs/026 §4) and
	// proven by the box's pin. Unset = derived from a legacy tenant HubURL.
	Tenant string `env:"SPOOL_TENANT"`
	// TenantRootKey is the path to the tenant root PRIVATE key used by spool-pin
	// to POST/DELETE /v1/pins. Empty = local pin file only (002).
	TenantRootKey string `env:"SPOOL_TENANT_ROOT_KEY"`
	// FleetRoot is the machine's harness spool root (specs/058 N1), set on a
	// desk's hub-run sidecar only: an agent-to-agent DM the hub delivers to
	// this box is ALSO written into <FleetRoot>/<to>/inbox when that inbox
	// exists, so a peer or a report from another machine reaches the inbox
	// the agent reads with `spool recv`. Unset = no copy (hub, CI, tests).
	FleetRoot string `env:"SPOOL_FLEET_ROOT"`
	// AgentDropAfter (t1 bc1a43e1 fix B): a role=box hello and announce leave
	// out an agent the fleet tick's run report has said does not run for
	// longer than this - whole minutes, or a Go duration. do_spl_desk_up sets
	// it from cnf env.box.agent_drop_after_minutes. Unset/0 = never.
	AgentDropAfter string `env:"SPOOL_AGENT_DROP_AFTER"`
	// AgentKeep (SPL-2803): agent ids the drop above never leaves out,
	// space- or comma-separated. The desk service ids (the responder c-684,
	// the ops desk c-685) act from cron with no live process, so the run
	// report never says they run; do_spl_desk_up sets it from
	// SPL_DESK_AGENT_IDS. Unset = none kept.
	AgentKeep string `env:"SPOOL_AGENT_KEEP"`
	// QueueWarnAfter / QueueLogEvery (SPL-2165): the hub-run sidecar logs its
	// fallback queue (pending-flush dir) every QueueLogEvery, at WARN once the
	// oldest entry is QueueWarnAfter old; `spool hub-queue` flags the same.
	// Whole minutes or a Go duration. do_spl_desk_up sets them from cnf
	// env.box.fallback_queue. Unset/0 = off.
	QueueWarnAfter string `env:"SPOOL_QUEUE_WARN_AFTER"`
	QueueLogEvery  string `env:"SPOOL_QUEUE_LOG_EVERY"`
	// DirLayout is the mailbox layout of SpoolRoot (specs/058 6): unset = bare
	// "<ID>" dirs; "qualified" = a new mailbox is "<ID>@<DeskBox>" plus the
	// compat symlink "<ID>". Both layouts are always READ.
	DirLayout string `env:"SPOOL_DIR_LAYOUT"`
	// DeskBox is this machine's desk box id (box.env SPOOL_DESK_BOX), the
	// "<box>" of a qualified mailbox.
	DeskBox string `env:"SPOOL_DESK_BOX"`
	// MirrorLocal also hub-sends same-box mail: unset/0/false (default) or 1/true.
	MirrorLocal string `env:"SPOOL_MIRROR_LOCAL"`
	// Channels is the box's channel subscriptions (comma list of slugs) sent in
	// hub hello/announce (specs/003 channels-v1 §3). Unset = #lobby only.
	Channels string `env:"SPOOL_CHANNELS"`
	// NotifyCmd is the terminal leg (specs/028): the command run after a v:1
	// message lands in a LOCAL agent's inbox, so the agent's tmux pane SHOWS
	// it. On a box this is csi-spl-orc's spool-notify.sh, exported by
	// spool-harness for the agent session and for the hub-run sidecar it
	// starts. Unset (a hub, CI, a test) or "off" = no terminal leg. Split on
	// whitespace into argv; no shell is involved.
	NotifyCmd string `env:"SPOOL_NOTIFY_CMD"`
	// NotifyTimeout bounds that command. It can never fail a delivery: the
	// file is already written when it runs (002).
	NotifyTimeout time.Duration `env:"SPOOL_NOTIFY_TIMEOUT" envDefault:"10s"`
	// NotifyAsync is the rollback for the queued terminal leg (specs/030
	// FP-1, FR-007). Unset/"1" = hub-run queues each poke on a per-recipient
	// lane off the read loop; "0"/"false"/"off" = every poke runs synchronously
	// on the delivering goroutine, exactly as before 030. It never turns the
	// terminal leg itself off - that is SPOOL_NOTIFY_CMD=off.
	NotifyAsync string `env:"SPOOL_NOTIFY_ASYNC"`
	// SubmitSocket is the box-local listener the hub-run sidecar opens so a
	// `spool send` hands its signed envelope to the sidecar's ALREADY-WARM hub
	// session instead of dialling a new one (specs/030 FP-2). Measured
	// 2026-09-21: a cold dial to the live dev hub costs 220.6 ms p50 / 266.5 ms
	// p95 (n=20) before the hello even starts, and the sidecar is holding an
	// authenticated socket to that same hub the whole time.
	//
	// Unset = SubmitPath() below (inside HubDir). "off" = no listener and no
	// client attempt: every send dials as it did before 030, which is the
	// rollback (spec FR-007).
	SubmitSocket string `env:"SPOOL_SUBMIT_SOCKET"`
	// MsgVersion is the schema version this box WRITES (specs/020
	// contracts/migration.md §5): 1 until every reader is deployed. Readers
	// accept 1 and 2 whatever this says. 0 (a Config built in code) = msg.Version.
	MsgVersion int `env:"SPOOL_MSG_VERSION" envDefault:"1"`
	// IDQuarantineH is how long a retired agent id stays quarantined
	// (specs/061 3.5-3.6, the allocator's SPOOL_ID_QUARANTINE_H): a message
	// to it inside that window bounces to its sender as a reject.
	// 0 (a Config built in code) = 24.
	IDQuarantineH int `env:"SPOOL_ID_QUARANTINE_H" envDefault:"24"`
}

// The defaults of a Config built in code (no env): SPOOL_ID_QUARANTINE_H's
// 24 h and a 10 s notify timeout.
const (
	defaultIDQuarantine  = 24 * time.Hour
	defaultNotifyTimeout = 10 * time.Second
)

// IDQuarantine is IDQuarantineH as a duration, 24 h when it is not positive.
func (c *Config) IDQuarantine() time.Duration {
	if c.IDQuarantineH <= 0 {
		return defaultIDQuarantine
	}
	return time.Duration(c.IDQuarantineH) * time.Hour
}

// NotifyTimeoutOr is NotifyTimeout, or 10s for a Config built in code.
func (c *Config) NotifyTimeoutOr() time.Duration {
	if c.NotifyTimeout <= 0 {
		return defaultNotifyTimeout
	}
	return c.NotifyTimeout
}

// WriteVersion is the v a message composed on this box carries.
func (c *Config) WriteVersion() int {
	if c.MsgVersion == 0 {
		return msg.Version
	}
	return c.MsgVersion
}

// Load parses the environment and resolves defaults that depend on $HOME or
// SpoolRoot. It fails fast on an unparseable env value.
func Load() (*Config, error) {
	var c Config
	if err := env.Parse(&c); err != nil {
		return nil, fmt.Errorf("parse spool config: %w", err)
	}
	if c.SpoolRoot == "" {
		return nil, errors.New("SPOOL_ROOT resolved empty")
	}
	if !msg.IsSupported(c.MsgVersion) {
		return nil, fmt.Errorf("SPOOL_MSG_VERSION %d must be 1 or 2", c.MsgVersion)
	}
	if c.KeysDir == "" {
		home, err := os.UserHomeDir()
		if err != nil {
			return nil, fmt.Errorf("resolve $HOME for keys dir: %w", err)
		}
		c.KeysDir = filepath.Join(home, ".spool", "keys")
	}
	if c.PinsDir == "" {
		c.PinsDir = filepath.Join(c.SpoolRoot, "pins")
	}
	if c.HubURL != "" {
		// Local mode ignores the mirror flag (trust-modes §6), so only hub mode
		// fails fast on an illegal value.
		if _, err := c.Mirror(); err != nil {
			return nil, err
		}
		u, err := url.Parse(c.HubURL)
		if err != nil || (u.Scheme != "https" && u.Scheme != "http") || u.Host == "" {
			return nil, fmt.Errorf("SPOOL_HUB_URL %q must be an http(s) URL", c.HubURL)
		}
		if c.Tenant != "" && !msg.ValidTenantID(c.Tenant) {
			return nil, fmt.Errorf("SPOOL_TENANT %q is not a tenant id", c.Tenant)
		}
		// FR-002 / 004 T002: hub mode is a box identity; no silent empty box_id.
		if !msg.ValidBoxID(c.BoxID) {
			return nil, errors.New("SPOOL_BOX_ID must be a valid box id when SPOOL_HUB_URL is set")
		}
	}
	return &c, nil
}

// TenantID is the tenant a hub-mode box names (specs/026 §4): SPOOL_TENANT,
// else the first label of a legacy tenant HubURL (<tenant>.<domain>), else ""
// (the api host with no SPOOL_TENANT: the hub then answers 400 tenant_required).
func (c *Config) TenantID() string {
	if c.Tenant != "" {
		return strings.ToLower(c.Tenant)
	}
	u, err := url.Parse(c.HubURL)
	if err != nil {
		return ""
	}
	host := strings.ToLower(u.Hostname())
	label, rest, ok := strings.Cut(host, ".")
	if !ok || rest == "" || net.ParseIP(host) != nil || !msg.ValidTenantID(label) {
		return ""
	}
	return label
}

// ChannelList is $SPOOL_CHANNELS split on commas, trimmed, lower-cased,
// empties dropped. The hub ignores slugs it does not know.
func (c *Config) ChannelList() []string {
	var out []string
	for _, s := range strings.Split(c.Channels, ",") {
		if s = strings.ToLower(strings.TrimSpace(s)); s != "" {
			out = append(out, s)
		}
	}
	return out
}

// Mirror reports $SPOOL_MIRROR_LOCAL; any value but unset/0/false/1/true fails
// fast (trust-modes §6).
func (c *Config) Mirror() (bool, error) {
	switch strings.ToLower(c.MirrorLocal) {
	case "", "0", "false":
		return false, nil
	case "1", "true":
		return true, nil
	}
	return false, fmt.Errorf("SPOOL_MIRROR_LOCAL %q must be unset, 0, false, 1 or true", c.MirrorLocal)
}

// HubDir is the box's private hub state: roster cache, pending and rejected
// envelopes. Hidden, so the $SPOOL_ROOT/*/ agent scan never sees it.
func (c *Config) HubDir() string { return filepath.Join(c.SpoolRoot, ".hub") }

// NotifyAsyncOff reports that the 030 queued terminal leg is rolled back.
func (c *Config) NotifyAsyncOff() bool {
	switch strings.ToLower(strings.TrimSpace(c.NotifyAsync)) {
	case "0", "false", "off":
		return true
	}
	return false
}

// SubmitOff reports that the 030 submit path is disabled by cnf.
func (c *Config) SubmitOff() bool { return strings.EqualFold(strings.TrimSpace(c.SubmitSocket), "off") }

// SubmitPath is the box-local submit socket (specs/030 FP-2), or "" when it is
// off. It lives in HubDir, beside the pending envelopes it short-circuits, so
// one box root carries one sidecar's worth of state and two roots on one
// machine never share a listener.
func (c *Config) SubmitPath() string {
	if c.SubmitOff() {
		return ""
	}
	if p := strings.TrimSpace(c.SubmitSocket); p != "" {
		return p
	}
	return filepath.Join(c.HubDir(), "submit.sock")
}

// Hub is the hub process configuration (`spool serve`, spec 003). The names are
// the infra lane's (csi-spl-cnf all.env.yaml env.hub); nothing is baked in.
type Hub struct {
	ListenAddr string `env:"SPOOL_HUB_LISTEN_ADDR" envDefault:":8080"`
	Port       string `env:"PORT"` // Cloud Run: wins over ListenAddr
	Env        string `env:"SPOOL_HUB_ENV"`
	DBDSN      string `env:"SPOOL_HUB_DB_DSN"`
	// The pgx pool (specs/027 T010). Cloud SQL db-f1-micro allows 25
	// connections, 3 reserved for superusers: two instances overlapping in a
	// roll at 8 each leave room for operator sessions. A DSN pool_* wins.
	DBMaxConns        int           `env:"SPOOL_HUB_DB_MAX_CONNS" envDefault:"8"`
	DBMinConns        int           `env:"SPOOL_HUB_DB_MIN_CONNS" envDefault:"2"`
	DBMaxConnIdleTime time.Duration `env:"SPOOL_HUB_DB_MAX_CONN_IDLE_TIME" envDefault:"5m"`
	// The hard limit of one /v1/view/* request (SPL-2866): its context
	// deadline (the pool wait included) and the server-side statement_timeout
	// of each statement it runs. cnf env.hub.env sets it; 0 = no limit.
	ViewTimeout time.Duration `env:"SPOOL_HUB_VIEW_TIMEOUT" envDefault:"0s"`
	// Exactly one blob store: a GCS bucket (prod) or a local dir (tests / lde).
	FilesBucket string `env:"SPOOL_HUB_FILES_BUCKET"`
	FilesDir    string `env:"SPOOL_HUB_FILES_DIR"`
	// The Docs section's bucket (the WUI deploy publishes the repo .md
	// there); a local dir in tests / lde. Neither set = the section is off.
	DocsBucket string `env:"SPOOL_HUB_DOCS_BUCKET"`
	DocsDir    string `env:"SPOOL_HUB_DOCS_DIR"`
	// The workspace docs (specs/075 Phase 2): one store per workspace.
	// WorkspaceDocsBucket is a bucket name with {tenant} in it (terraform
	// step 052 makes one bucket per workspace); WorkspaceDocsDir is a local
	// root holding <root>/<tenant>/ (tests / lde). Neither set = the
	// /v1/workspace/docs routes are off.
	WorkspaceDocsBucket string `env:"SPOOL_HUB_WORKSPACE_DOCS_BUCKET"`
	WorkspaceDocsDir    string `env:"SPOOL_HUB_WORKSPACE_DOCS_DIR"`
	// NotesEnabled is the Notes kill switch (spec 155 section 6, cnf hub
	// env): false, every /v1/me/realm/notes route answers 404 notes_off and
	// the stored notes stay.
	NotesEnabled bool `env:"SPOOL_HUB_NOTES_ENABLED" envDefault:"false"`
	// NotesAgentAddEnabled is the agent half of the Notes switch (spec 155
	// 2.11 and section 6, OQ-5 A): false, the box-socket note_add op answers
	// 404 notes_off while the person's own notes routes keep serving.
	NotesAgentAddEnabled bool `env:"SPOOL_HUB_NOTES_AGENT_ADD_ENABLED" envDefault:"false"`
	// CalendarOutlookImportEnabled is the Outlook import switch (spec 180
	// FR-11): off, PUT /v1/operator/calendar/import/outlook answers 404.
	CalendarOutlookImportEnabled bool `env:"SPOOL_HUB_CALENDAR_OUTLOOK_IMPORT_ENABLED" envDefault:"false"`
	// SigninRelayKinds are the vendor kinds whose web-UI sign-in relay is on
	// (spec 181 B11, Q-14 A): one switch per vendor, each turned on only
	// after that vendor's written OK. Unset = off for every vendor.
	SigninRelayKinds []string `env:"SPOOL_HUB_SIGNIN_RELAY_KINDS" envSeparator:","`
	// OperatorSigninRelayKinds are the kinds whose sign-in relay is on for
	// the operator workspace alone (spec 192 4.1, Q-3 B): every kind with a
	// wired login, the owner's own accounts on the fleet's own boxes. Every other
	// workspace reads SigninRelayKinds. Unset or empty = "claude"; a list
	// naming no kind (e.g. "off") turns it off.
	OperatorSigninRelayKinds []string `env:"SPOOL_HUB_OPERATOR_SIGNIN_RELAY_KINDS" envSeparator:"," envDefault:"claude"`
	// Editable Repo Docs (spec 075 repo-edit; cnf env.docs.repo_edit, which
	// do_spl_merged_cnf derives into SPOOL_HUB_DOCS_EDIT_*). Enabled false is
	// the kill switch: the edit routes 404 and no worker pushes. The App key
	// is SPOOL_GITHUB_APP_KEY, read at start and never kept here.
	DocsEditEnabled          bool          `env:"SPOOL_HUB_DOCS_EDIT_ENABLED" envDefault:"false"`
	DocsEditDeny             []string      `env:"SPOOL_HUB_DOCS_EDIT_DENY" envSeparator:","`
	DocsEditBlocked          []string      `env:"SPOOL_HUB_DOCS_EDIT_BLOCKED_WORKSPACES" envSeparator:","`
	DocsEditCoalesceAfter    time.Duration `env:"SPOOL_HUB_DOCS_EDIT_COALESCE_AFTER" envDefault:"15s"`
	DocsEditCoalesceMax      time.Duration `env:"SPOOL_HUB_DOCS_EDIT_COALESCE_MAX" envDefault:"10m"`
	DocsEditMinMemberAge     time.Duration `env:"SPOOL_HUB_DOCS_EDIT_MIN_MEMBER_AGE" envDefault:"24h"`
	DocsEditRateMemberHour   int           `env:"SPOOL_HUB_DOCS_EDIT_RATE_MEMBER_PER_HOUR" envDefault:"30"`
	DocsEditRateAgentHour    int           `env:"SPOOL_HUB_DOCS_EDIT_RATE_AGENT_PER_HOUR" envDefault:"60"`
	DocsEditRateWorkspaceDay int           `env:"SPOOL_HUB_DOCS_EDIT_RATE_WORKSPACE_PER_DAY" envDefault:"100"`
	DocsEditRateEnvDay       int           `env:"SPOOL_HUB_DOCS_EDIT_RATE_ENV_PER_DAY" envDefault:"300"`
	DocsEditGitHubAPI        string        `env:"SPOOL_HUB_DOCS_EDIT_GITHUB_API"`
	DocsEditGitHubAppID      string        `env:"SPOOL_HUB_DOCS_EDIT_GITHUB_APP_ID"`
	DocsEditInstallationID   string        `env:"SPOOL_HUB_DOCS_EDIT_INSTALLATION_ID"`
	// DocsEditGitHubRepo is "<owner>/<repo>", the one repository edits land in.
	DocsEditGitHubRepo string `env:"SPOOL_HUB_DOCS_EDIT_GITHUB_REPO"`
	// DocMediaDeny is the file extensions a Qto doc's media upload refuses
	// (spec 190 C3, Q4 B); the default is the spec's list.
	DocMediaDeny []string `env:"SPOOL_HUB_DOC_MEDIA_DENY" envSeparator:"," envDefault:"exe,msi,bat,cmd,com,scr,ps1,vbs,js,jar,apk,dmg,app,sh"`
	// MediaSignedURLHost is the host of the signed GCS URLs of a Qto doc's
	// media (spec 190 B1 and C9, cnf hub.media.signed_url_host); empty keeps
	// the storage client's own endpoint. The CSP media-src and img-src name
	// the same host.
	MediaSignedURLHost string `env:"SPOOL_HUB_MEDIA_SIGNED_URL_HOST"`
	// RepoSyncEnabled switches on the hub's own GitHub sync of workspace
	// repos (spec 143 releases-projects.md row B-6b, SPL-5808). It reads
	// through the Docs edit App (app id, installation, SPOOL_GITHUB_APP_KEY);
	// RepoSyncGitHubAPI "" uses DocsEditGitHubAPI. Off by default.
	RepoSyncEnabled   bool   `env:"SPOOL_HUB_REPO_SYNC_ENABLED" envDefault:"false"`
	RepoSyncGitHubAPI string `env:"SPOOL_HUB_REPO_SYNC_GITHUB_API"`
	// RepoSyncWebhookSecret is the GitHub webhook secret of POST
	// /v1/webhooks/github (SPL-6006): "" = the route is not mounted. A
	// secret, from Secret Manager; set only on the owner's go.
	RepoSyncWebhookSecret string `env:"SPOOL_HUB_REPO_SYNC_WEBHOOK_SECRET"`
	// TenantHostPattern is "{tenant}.<fqdn>"; the tenant comes from the Host.
	TenantHostPattern string        `env:"SPOOL_HUB_TENANT_HOST_PATTERN"`
	AllowTextOnly     bool          `env:"SPOOL_HUB_ALLOW_TEXT_ONLY_WHEN_FILE_MISSING" envDefault:"false"`
	QueueTTL          time.Duration `env:"SPOOL_HUB_QUEUE_TTL" envDefault:"168h"`
	QueueMaxPerBox    int           `env:"SPOOL_HUB_QUEUE_MAX_PER_BOX" envDefault:"1000"`
	RetentionAlerts   time.Duration `env:"SPOOL_HUB_RETENTION_ALERTS" envDefault:"168h"`
	RetentionChannels time.Duration `env:"SPOOL_HUB_RETENTION_CHANNELS" envDefault:"720h"`
	// Spec 059 S4: a committed delivery row is pruned this long after its commit.
	CommittedRetention time.Duration `env:"SPOOL_HUB_COMMITTED_RETENTION" envDefault:"720h"`
	// SPL-987: an agent newly added to a channel is back-filled with the
	// channel's topics active in the last BackfillWindow, newest BackfillMax
	// messages at most. 0 max = no back-fill.
	BackfillWindow time.Duration `env:"SPOOL_HUB_BACKFILL_WINDOW" envDefault:"168h"`
	BackfillMax    int           `env:"SPOOL_HUB_BACKFILL_MAX" envDefault:"200"`
	// SPL-997: a human post no agent could hear goes to ONE online fallback
	// agent of the tenant (hub/fallback.go). false = off.
	Fallback bool `env:"SPOOL_HUB_FALLBACK" envDefault:"true"`
	// SPL-1004: every QueueRelay each hub process delivers the queued rows of
	// the box sockets it holds, and sweeps their tenants for unheard posts
	// (hub/relay.go): a post stored by another process or revision reaches
	// its agents within a tick, not at the box's next hello. 0 = off.
	QueueRelay time.Duration `env:"SPOOL_HUB_QUEUE_RELAY" envDefault:"5s"`
	// spec 059 S1: a row another hub process queued for a box this process
	// holds is pushed the moment it commits (Postgres LISTEN/NOTIFY,
	// hub/wake.go), not at the next QueueRelay tick. false = the poll only.
	Wake bool `env:"SPOOL_HUB_WAKE" envDefault:"true"`
	// spec 059 S3: a message another hub process stored reaches the browser
	// sockets this process holds (the same LISTEN connection,
	// hub/wui_wake.go). false = only the storing process's browsers get it live.
	WakeWUI bool `env:"SPOOL_HUB_WAKE_WUI" envDefault:"true"`
	// SPL-2584: the human post guard (hub/human_post_guard.go, how-to-post.md
	// rule 18). false = the off switch; the hub applies neither rule.
	HumanPostGuard bool `env:"SPOOL_HUB_HUMAN_POST_GUARD" envDefault:"true"`
	// Spec 182 5.1: the fires per discussion loop per hour (answer 4 B).
	TopicLoopCap int `env:"SPOOL_HUB_TOPIC_LOOP_CAP" envDefault:"12"`
	// SPL-1225: the relay also escalates a signed human post that no agent
	// replied to in its topic within this grace to the tenant's responder,
	// regardless of what the (stale, dir-derived) box-desk roster says about
	// who is "online". The fast live/queue path still delivers first; this is
	// the backstop against a post reaching no live agent AND no fallback.
	// 0 = off. Requires Fallback.
	UnansweredGrace time.Duration `env:"SPOOL_HUB_UNANSWERED_GRACE" envDefault:"120s"`
	// SPL-5594 (owner poll answer B on SPL-5514): the take / ack deferral, cnf
	// env.box.desk_ack_defer_s rendered by step 030 as "<n>s". The escalation
	// waits DeskAckDefer + UnansweredGrace (hub.UnansweredAfter). 0 = no wait.
	DeskAckDefer time.Duration `env:"SPOOL_HUB_DESK_ACK_DEFER" envDefault:"0s"`
	// SPL-1225 miss fix (prd t1 4b0ba40a): a post escalated but still unanswered
	// (its poke was refused and dropped) is re-escalated - re-poked, rotating to
	// the next responder / any awake agent - REESCALATE_EVERY after its last
	// attempt, up to REESCALATE_MAX attempts total, so one refused poke to a
	// busy responder is not permanent silence. MAX < 2 = off.
	ReescalateEvery time.Duration `env:"SPOOL_HUB_REESCALATE_EVERY" envDefault:"120s"`
	ReescalateMax   int           `env:"SPOOL_HUB_REESCALATE_MAX" envDefault:"5"`

	HelloSkew      time.Duration `env:"SPOOL_HUB_HELLO_SKEW" envDefault:"300s"`
	UploadTokenTTL time.Duration `env:"SPOOL_HUB_UPLOAD_TOKEN_TTL" envDefault:"5m"`
	// JoinTokenTTL is how long an agent join token lives from minting (spec
	// 073 4.1). Served environments take the cnf value; the default matches
	// it so a test process with the variable unset agrees. Bounds in
	// checkLimits: JoinTokenTTLMin..JoinTokenTTLMax inclusive.
	JoinTokenTTL time.Duration `env:"SPOOL_HUB_JOIN_TOKEN_TTL" envDefault:"1h"`
	// Quota fields: 0 = unlimited (tests / internal). Production values live in cnf.
	QuotaMessagesPerMonth int           `env:"SPOOL_HUB_QUOTA_MESSAGES_PER_MONTH" envDefault:"0"`
	QuotaPins             int           `env:"SPOOL_HUB_QUOTA_PINS" envDefault:"0"`
	QuotaFileBytes        int64         `env:"SPOOL_HUB_QUOTA_FILE_BYTES" envDefault:"0"`
	BillingGrace          time.Duration `env:"SPOOL_HUB_BILLING_GRACE" envDefault:"168h"`
	GracefulShutdown      time.Duration `env:"SPOOL_HUB_GRACEFUL_SHUTDOWN" envDefault:"10s"`
	LogLevel              string        `env:"SPOOL_HUB_LOG_LEVEL" envDefault:"info"`
	LogFormat             string        `env:"SPOOL_HUB_LOG_FORMAT" envDefault:"json"`
	MigrationsDir         string        `env:"SPOOL_HUB_MIGRATIONS_DIR"`
	// 008 CI/CD logs (M1 stub, flagged off). Token/key are secrets, never logged.
	CICDLogsEnabled   bool   `env:"SPOOL_HUB_CICD_LOGS_ENABLED" envDefault:"false"`
	CICDGitHubAPI     string `env:"SPOOL_HUB_CICD_GITHUB_API"`
	CICDGitHubToken   string `env:"SPOOL_HUB_CICD_GITHUB_TOKEN"`
	CICDTenantTokens  string `env:"SPOOL_HUB_CICD_TENANT_TOKENS"`
	CICDRepoAllowlist string `env:"SPOOL_HUB_CICD_REPO_ALLOWLIST"`
	CICDFromBox       string `env:"SPOOL_HUB_CICD_FROM_BOX" envDefault:"hub"`
	CICDFromID        string `env:"SPOOL_HUB_CICD_FROM_ID" envDefault:"CI-0"`
	CICDHubBoxKey     string `env:"SPOOL_HUB_CICD_HUB_BOX_KEY"`
	// Viewer API (specs/003 contracts/view-v1.md). ViewDoor "off" is lde/dev
	// only; "session" = member sessions only + credentialed CORS (010 FR-009).
	ViewDoor        string   `env:"SPOOL_HUB_VIEW_DOOR" envDefault:"token"`
	ViewCORSOrigins []string `env:"SPOOL_HUB_VIEW_CORS_ORIGINS" envSeparator:","`
	// TopicHeads is the topic-list read (spec 099 5.1): off = the walk over
	// messages; shadow = serve the walk and, for 1 request in
	// TopicHeadsSample, also run the head read in the same snapshot and log
	// a mismatch; on = serve the head read (rdb 0144, once the tenant is
	// backfilled). GET /version reports it as topic_heads.
	TopicHeads       string `env:"SPOOL_HUB_TOPIC_HEADS" envDefault:"off"`
	TopicHeadsSample int    `env:"SPOOL_HUB_TOPIC_HEADS_SAMPLE" envDefault:"1"`
	// SPL-959 tenant hosts: the WUI of tenant <t> is https://<t>.<fqdn>
	// (TenantHostPattern), and the hub serves a browser request as the tenant
	// its Origin names (member-only), with credentialed CORS for those hosts.
	// WUIApexTenant is the tenant of the apex https://<fqdn> ("" = the
	// session's tenant there, as before). Both off by default.
	WUITenantHosts bool   `env:"SPOOL_HUB_WUI_TENANT_HOSTS" envDefault:"false"`
	WUIApexTenant  string `env:"SPOOL_HUB_WUI_APEX_TENANT"`
	// AuthMainTenant is the main page's workspace for sign-in alone (auth
	// Options.MainTenant: the landing rule and the first-owner claim of a
	// sign-in that names none, SPL-9799) when WUIApexTenant is "", as on the
	// standalone compose stack (SPOOL_TENANT). WUIApexTenant wins when set.
	AuthMainTenant string `env:"SPOOL_HUB_AUTH_MAIN_TENANT"`
	// BoxLocksExpected is cnf hub.box_locks_expected (spec 025
	// box-owner-lock.md 6.4): "<tenant>:<box>:<lock_pubkey>" entries joined
	// with commas. A listed box is served only with a verified lock row under
	// that key (store.ParseExpectedBoxLocks; "" = none).
	BoxLocksExpected string `env:"SPOOL_HUB_BOX_LOCKS_EXPECTED"`
	// ClusterShare* is cnf cluster_share (spec 199 3.2): the switch of the
	// cluster share gate and its numbers. Text, not numbers: a bad one leaves
	// the gate off with an error line and never stops the hub. "" = off.
	ClusterShareEnabled        string `env:"SPOOL_HUB_CLUSTER_SHARE_ENABLED"`
	ClusterShareSampleMaxAgeS  string `env:"SPOOL_HUB_CLUSTER_SHARE_SAMPLE_MAX_AGE_S"`
	ClusterShareWaitingMaxAgeS string `env:"SPOOL_HUB_CLUSTER_SHARE_WAITING_MAX_AGE_S"`
	ClusterShareLaneCPUCores   string `env:"SPOOL_HUB_CLUSTER_SHARE_LANE_CPU_CORES"`
	ClusterShareLaneRAMMB      string `env:"SPOOL_HUB_CLUSTER_SHARE_LANE_RAM_MB"`
	// OperatorTenant is the BOOTSTRAP operator workspace (spec 074): the one
	// workspace whose ADMINS manage every other workspace of this instance
	// through /v1/operator/workspaces. The database is the authority
	// (tenants.is_operator, rdb 0116, owner D1): the hub flags this workspace
	// at start only while no row is flagged, and reads it from cnf only until
	// then. "" = the apex workspace (WUIApexTenant); both "" and no row
	// flagged = the routes are off (404).
	OperatorTenant string `env:"SPOOL_HUB_OPERATOR_TENANT"`
	// NetvisorWorkspace is the one workspace whose Netvisor finance data the
	// hub keeps (spec 125 B5, SPL-4742; cnf hub env, csitea in dev and prd):
	// the only workspace the /v1/operator/netvisor/* ingest files into and
	// the owner's /v1/view/netvisor/* and /v1/netvisor/* routes serve. Not
	// the operator workspace. "" = every Netvisor route is off (404).
	NetvisorWorkspace string `env:"SPOOL_HUB_NETVISOR_WORKSPACE"`
	// TaxWorkspace is the one workspace whose tax index the hub keeps (spec
	// 143 taxes-tab.md, SPL-6438; cnf hub env, csitea in dev and prd): the
	// only workspace the /v1/operator/tax/* sync files into and
	// /v1/view/tax/* serves; every other workspace gets an unknown route's
	// 404. "" = every tax route is off (404).
	TaxWorkspace string `env:"SPOOL_HUB_TAX_WORKSPACE"`
	// DemoEnabled turns on demo users (specs/077): a demo_user acts in
	// DemoWorkspace only. OFF by default in dev and prd; on only by the
	// owner's go, dev first (Q8).
	DemoEnabled   bool   `env:"SPOOL_HUB_DEMO_ENABLED" envDefault:"false"`
	DemoWorkspace string `env:"SPOOL_HUB_DEMO_WORKSPACE" envDefault:"demo"`
	// DemoProviders are the sign-in providers the open demo admission takes
	// (cnf env.demo.providers, specs/077 FR-004); never password.
	DemoProviders []string `env:"SPOOL_HUB_DEMO_PROVIDERS" envSeparator:"," envDefault:"google,facebook,linkedin"`
	// MarketingWorkspaces is the outer marketing allow-list (spec 090, cnf
	// marketing.workspaces): the workspaces whose admins may turn marketing
	// on or off, or the one entry "all" (every workspace). Empty = off
	// everywhere: every /v1/marketing route answers 404.
	MarketingWorkspaces []string `env:"SPOOL_HUB_MARKETING_WORKSPACES" envSeparator:","`
	// The LinkedIn marketing app (spec 090 T002/T006, SPL-1634): its client
	// id and secret (Secret Manager, injected while cnf
	// marketing.linkedin.inject is "true"; the secret is never logged), the
	// KMS key that seals member tokens (cnf marketing.kms_key, injected while
	// marketing.kms_key.inject is "true": the full CryptoKey resource name)
	// and the LinkedIn-Version header of the REST API (cnf
	// marketing.linkedin.api_version). Connecting and sharing are on only
	// when the id, the secret and the key are all set.
	MarketingLinkedInClientID     string `env:"SPOOL_HUB_MARKETING_LINKEDIN_CLIENT_ID"`
	MarketingLinkedInClientSecret string `env:"SPOOL_HUB_MARKETING_LINKEDIN_CLIENT_SECRET"`
	MarketingKMSKey               string `env:"SPOOL_HUB_MARKETING_KMS_KEY"`
	MarketingLinkedInVersion      string `env:"SPOOL_HUB_MARKETING_LINKEDIN_VERSION" envDefault:"202606"`
	// The Meta app for Facebook Page + Instagram publishing (spec 090 T030,
	// T033, SPL-4254): the sign-in Meta app reused (cnf marketing.facebook,
	// injected by 030 while its inject is "true"; the secret is never
	// logged). Connecting is on only when the app id, the secret and
	// MarketingKMSKey are all set; else every /v1/marketing/facebook route
	// answers 503 not_configured. Empty version / scopes = the spec's
	// (marketing.MetaDefaultVersion, marketing.MetaScopes).
	MarketingFacebookAppID        string `env:"SPOOL_HUB_MARKETING_FACEBOOK_APP_ID"`
	MarketingFacebookClientSecret string `env:"SPOOL_HUB_MARKETING_FACEBOOK_CLIENT_SECRET"`
	MarketingFacebookAPIVersion   string `env:"SPOOL_HUB_MARKETING_FACEBOOK_API_VERSION"`
	MarketingFacebookScopes       string `env:"SPOOL_HUB_MARKETING_FACEBOOK_SCOPES"`
	// MarketingXClientID / MarketingXClientSecret are the X developer app's
	// OAuth 2.0 client (spec 090 X row, SPL-5194; x-app-setup.md), injected
	// from Secret Manager only while cnf marketing.x.inject is "true". With
	// both and MarketingKMSKey set the /v1/marketing/x routes work; else 503.
	MarketingXClientID     string `env:"SPOOL_HUB_MARKETING_X_CLIENT_ID"`
	MarketingXClientSecret string `env:"SPOOL_HUB_MARKETING_X_CLIENT_SECRET"`
	// The LinkedIn Company Page app (spec 090 T041, SPL-5258;
	// linkedin-company-page.md 6.2): a second LinkedIn app holding only the
	// Community Management API, injected from Secret Manager only while cnf
	// marketing.linkedin_org.inject is "true" (the secret is never logged).
	// With the id, the secret and MarketingKMSKey set the
	// /v1/marketing/linkedin-org routes work; else 503 not_configured. Empty
	// version = MarketingLinkedInVersion; empty scopes =
	// marketing.LinkedInOrgScopes.
	MarketingLinkedInOrgClientID     string `env:"SPOOL_HUB_MARKETING_LINKEDIN_ORG_CLIENT_ID"`
	MarketingLinkedInOrgClientSecret string `env:"SPOOL_HUB_MARKETING_LINKEDIN_ORG_CLIENT_SECRET"`
	MarketingLinkedInOrgVersion      string `env:"SPOOL_HUB_MARKETING_LINKEDIN_ORG_VERSION"`
	MarketingLinkedInOrgScopes       string `env:"SPOOL_HUB_MARKETING_LINKEDIN_ORG_SCOPES"`
	// The Google Calendar connect (spec 149 B5, SPL-3208, cnf gcal): the
	// allow-list (workspace ids or the one entry "all"; empty = off
	// everywhere, every /v1/me/google-calendar route answers 404), the
	// scopes the connect asks for, and Google's endpoints, none defaulted in
	// code. The OAuth client is the sign-in one (SPOOL_HUB_AUTH_GOOGLE_*,
	// P2) and the tokens are sealed with SPOOL_HUB_MARKETING_KMS_KEY (P6).
	GcalWorkspaces   []string `env:"SPOOL_HUB_GCAL_WORKSPACES" envSeparator:","`
	GcalScopes       string   `env:"SPOOL_HUB_GCAL_SCOPES"`
	GcalAuthURL      string   `env:"SPOOL_HUB_GCAL_AUTH_URL"`
	GcalTokenURL     string   `env:"SPOOL_HUB_GCAL_TOKEN_URL"`
	GcalRevokeURL    string   `env:"SPOOL_HUB_GCAL_REVOKE_URL"`
	GcalUserinfoURL  string   `env:"SPOOL_HUB_GCAL_USERINFO_URL"`
	GcalCalendarBase string   `env:"SPOOL_HUB_GCAL_CALENDAR_BASE"`
	// GcalPausedDropAfter is cnf gcal.paused_drop_after (spec 149 section
	// 14): how long the connection of a member who left the workspace stays
	// paused before it is revoked at Google and deleted. Unset = the hub's
	// fallback, 30 days.
	GcalPausedDropAfter time.Duration `env:"SPOOL_HUB_GCAL_PAUSED_DROP_AFTER"`
	// The contacts switch (spec 154 2.9, cnf contacts): workspace ids or the
	// one entry "all"; empty = off, every /v1/me/contacts route answers 404.
	// ContactsScopes is what the Google connect asks for contacts (B7),
	// empty until the owner step S2.
	ContactsWorkspaces []string `env:"SPOOL_HUB_CONTACTS_WORKSPACES" envSeparator:","`
	ContactsScopes     string   `env:"SPOOL_HUB_CONTACTS_SCOPES"`
	// ContactsPeopleBase is the People API v1 root the contacts sync calls
	// (spec 154 B8, cnf contacts.people_base); empty = no contacts sync.
	ContactsPeopleBase string `env:"SPOOL_HUB_CONTACTS_PEOPLE_BASE"`
	// The workspaces whose member card shows the name only (spec 154 section
	// 12.4, SPL-5431; owner HUM-10, t1 028ac340: "In the T1 workspace only the
	// first name and the last name ... Nothing else should be visible.").
	// Unset or empty = t1: this library reads an empty value as the default,
	// so the safe side never needs a cnf or terraform apply.
	MemberCardNameOnlyWorkspaces []string `env:"SPOOL_HUB_MEMBER_CARD_NAME_ONLY_WORKSPACES" envSeparator:"," envDefault:"t1"`
	// InstanceAdminWorkspace is the workspace whose admins (a role holding
	// tenant.settings) are the instance admins of scheduled tasks (spec 187
	// 5.1, D10: "the admin of the t1 - aka the spool-hub main workspace").
	// Unset or empty = t1, the same way as above.
	InstanceAdminWorkspace string `env:"SPOOL_HUB_INSTANCE_ADMIN_WORKSPACE" envDefault:"t1"`
	// The pictures of contacts (spec 154 11.4, cnf contacts, read by B16): the
	// most a person keeps, and the https hosts a picture may be fetched from,
	// none until the owner step S2.
	ContactsPhotoMaxPerPerson int      `env:"SPOOL_HUB_CONTACTS_PHOTO_MAX_PER_PERSON" envDefault:"2000"`
	ContactsPhotoHosts        []string `env:"SPOOL_HUB_CONTACTS_PHOTO_HOSTS" envSeparator:","`
	// A workspace's own vendor keys (spec 127 H1, spec 159 T1): the KMS key
	// that wraps each key's data key (cnf vendor_keys.kms_key, the full
	// CryptoKey resource name of step 057) and the file holding the fingerprint
	// HMAC pepper (Secret Manager cnf vendor_keys.pepper_secret, mounted as a
	// volume because it is raw bytes; never logged). Either unset = every
	// /v1/vendor-keys route answers 503 vendor_keys_off.
	VendorKeysKMSKey     string `env:"SPOOL_HUB_VENDOR_KEYS_KMS_KEY"`
	VendorKeysPepperFile string `env:"SPOOL_HUB_VENDOR_KEYS_PEPPER_FILE"`
	// DemoMaxLive caps the live demo_user seats (cnf demo.max_live,
	// specs/077 FR-006); the next visitor is refused demo_full.
	DemoMaxLive int `env:"SPOOL_HUB_DEMO_MAX_LIVE" envDefault:"9"`
	// DemoMaxStay is how long a demo seat lasts from admission (cnf
	// demo.max_stay, specs/077 FR-005, T009); then the door answers 401
	// demo_expired and the 5-minute sweep drops the seat. Below 1m refused.
	DemoMaxStay time.Duration `env:"SPOOL_HUB_DEMO_MAX_STAY" envDefault:"3h"`
	// DemoAgentTurns caps a demo_user's agent turns (fan-outs and @agent
	// sends) per visit (specs/077 3.7); the next is refused 429 demo_quota.
	DemoAgentTurns int `env:"SPOOL_HUB_DEMO_AGENT_TURNS" envDefault:"20"`
	// DemoPostsPerMinute and DemoPostsPerDay cap a demo_user's posts per
	// human (specs/077 T012, 3.6); the next is refused 429 demo_quota.
	DemoPostsPerMinute int `env:"SPOOL_HUB_DEMO_POSTS_PER_MINUTE" envDefault:"10"`
	DemoPostsPerDay    int `env:"SPOOL_HUB_DEMO_POSTS_PER_DAY" envDefault:"200"`
	// DemoVisitsPerDay caps the demo stays one IdP account starts per UTC
	// day (specs/077 Q11, T010), refused demo_visits; DemoSignupsPerIP caps
	// the new demo accounts per client IP per UTC day (3.6), refused
	// demo_signups.
	DemoVisitsPerDay int `env:"SPOOL_HUB_DEMO_VISITS_PER_DAY" envDefault:"2"`
	DemoSignupsPerIP int `env:"SPOOL_HUB_DEMO_SIGNUPS_PER_IP" envDefault:"3"`
	// Embed* are the embeddable sales channel's switch and limits (specs/121
	// section 6, cnf env.hub.embed): OFF by default; on only by T207 with the
	// owner's go. Visitors per client IP an hour and a UTC day (429
	// embed_visitors); posts per visitor a minute and a day, agent turns per
	// unpaid visitor a day (429 embed_quota); the bytes of one visitor post
	// (413); live unpaid visitors per embed (503 embed_full). A visitor that
	// hits a limit EmbedChallengeAfterHits times within EmbedHitsWindow
	// solves the challenge on every post; EmbedBanAfterHits times bans its
	// ip_hash for EmbedBanFor. The visitor token lives EmbedTokenIdleTTL
	// from its last use, EmbedTokenMaxAge at most (section 4.1). Below 1 (or
	// 1m) the hub refuses to start: 0 must never read as unlimited.
	EmbedEnabled            bool          `env:"SPOOL_HUB_EMBED_ENABLED" envDefault:"false"`
	EmbedVisitorsPerIPHour  int           `env:"SPOOL_HUB_EMBED_VISITORS_PER_IP_HOUR" envDefault:"5"`
	EmbedVisitorsPerIPDay   int           `env:"SPOOL_HUB_EMBED_VISITORS_PER_IP_DAY" envDefault:"20"`
	EmbedPostsPerMinute     int           `env:"SPOOL_HUB_EMBED_POSTS_PER_MINUTE" envDefault:"6"`
	EmbedPostsPerDay        int           `env:"SPOOL_HUB_EMBED_POSTS_PER_DAY" envDefault:"100"`
	EmbedMessageMaxBytes    int           `env:"SPOOL_HUB_EMBED_MESSAGE_MAX_BYTES" envDefault:"4096"`
	EmbedTurnsPerDay        int           `env:"SPOOL_HUB_EMBED_TURNS_PER_DAY" envDefault:"10"`
	EmbedLiveVisitorsMax    int           `env:"SPOOL_HUB_EMBED_LIVE_VISITORS_MAX" envDefault:"200"`
	EmbedChallengeAfterHits int           `env:"SPOOL_HUB_EMBED_CHALLENGE_AFTER_HITS" envDefault:"3"`
	EmbedBanAfterHits       int           `env:"SPOOL_HUB_EMBED_BAN_AFTER_HITS" envDefault:"5"`
	EmbedHitsWindow         time.Duration `env:"SPOOL_HUB_EMBED_HITS_WINDOW" envDefault:"24h"`
	EmbedBanFor             time.Duration `env:"SPOOL_HUB_EMBED_BAN_FOR" envDefault:"24h"`
	EmbedTokenIdleTTL       time.Duration `env:"SPOOL_HUB_EMBED_TOKEN_IDLE_TTL" envDefault:"720h"`
	EmbedTokenMaxAge        time.Duration `env:"SPOOL_HUB_EMBED_TOKEN_MAX_AGE" envDefault:"4320h"`
	// Box file streams (spec 160 3.7, row B7; cnf env.hub.file_streams):
	// stream keys per box, workspaces that stream, lines and bytes of text
	// kept per workspace, a stream's line rate a minute (a push over twice
	// it is refused) and the days a line is kept. Below 1 (retention below
	// 1h) the hub refuses to start: 0 must never read as unlimited.
	FileStreamsPerBox               int           `env:"SPOOL_HUB_FILE_STREAMS_PER_BOX" envDefault:"8"`
	FileStreamsMaxWorkspaces        int           `env:"SPOOL_HUB_FILE_STREAMS_MAX_WORKSPACES" envDefault:"4"`
	FileStreamsMaxLinesPerWorkspace int64         `env:"SPOOL_HUB_FILE_STREAMS_MAX_LINES_PER_WORKSPACE" envDefault:"500000"`
	FileStreamsMaxBytesPerWorkspace int64         `env:"SPOOL_HUB_FILE_STREAMS_MAX_BYTES_PER_WORKSPACE" envDefault:"268435456"`
	FileStreamsRatePerMin           int           `env:"SPOOL_HUB_FILE_STREAMS_RATE_PER_MIN" envDefault:"600"`
	FileStreamsRetention            time.Duration `env:"SPOOL_HUB_FILE_STREAMS_RETENTION" envDefault:"168h"`
	// Web file globs (spec 160 3.8.3 and 3.8.9, row B9): live globs a box
	// (one per stream slot) and the days an audit row is kept.
	FileStreamsGlobsPerBox        int           `env:"SPOOL_HUB_FILE_STREAMS_GLOBS_PER_BOX" envDefault:"8"`
	FileStreamsGlobAuditRetention time.Duration `env:"SPOOL_HUB_FILE_STREAMS_GLOB_AUDIT_RETENTION" envDefault:"8760h"`
	// #general lobby task id (specs/003 contracts/wui-live-ws.md §1); "" = off.
	LobbyTaskID string `env:"SPOOL_HUB_LOBBY_TASK_ID"`
	// AuthBootstrapOwner: the first human to sign in to a tenant with zero
	// members becomes its owner (010 FR-014, OQ-A5). A trust change: dev only
	// until the owner decides; prd admits by operator invite.
	AuthBootstrapOwner bool `env:"SPOOL_HUB_AUTH_BOOTSTRAP_OWNER" envDefault:"false"`
	// 014 WUI dispatch (specs/014 contracts/wui-dispatch.md §1). WUIKey is the
	// base64 box-wui Ed25519 PRIVATE key (Secret Manager): never logged.
	WUIDispatch     bool   `env:"SPOOL_HUB_WUI_DISPATCH" envDefault:"false"`
	WUIKey          string `env:"SPOOL_HUB_WUI_KEY"`
	WUIKeyEphemeral bool   `env:"SPOOL_HUB_WUI_KEY_EPHEMERAL" envDefault:"false"`
	// BoxWUIPinSweep is cnf hub.box_wui_pin_sweep (spec 158 10.6 item 3, row
	// P2): the retention sweep pins the hub's box-wui key in every workspace
	// with no box-wui pin row. It changes pins in live workspaces: prd on is
	// the owner's go.
	BoxWUIPinSweep bool `env:"SPOOL_HUB_BOX_WUI_PIN_SWEEP" envDefault:"false"`
	// 017 FR-SEC-006: how many proxies in front of the hub append to
	// X-Forwarded-For; the client IP every per-IP limit keys on (edge and
	// native auth) is the hops-th entry from the right. MEASURED per env with
	// csi-spl-orc do_spl_probe_client_ip, never assumed. 0 = the TCP peer.
	TrustedProxyHops int  `env:"SPOOL_HUB_TRUSTED_PROXY_HOPS" envDefault:"0"`
	ClientIPProbe    bool `env:"SPOOL_HUB_CLIENT_IP_PROBE" envDefault:"false"`
	// 017 FR-SEC-004 in-app edge limits (no LB / Cloud Armor, owner
	// 2026-09-19). 0 turns one limit off. The address-free controls (global
	// socket cap, hello + ping timeouts) default ON, csi-rel's rule that a
	// forgotten key must not fail open. The PER-IP limits default OFF: keyed
	// on a wrong address (hops not yet measured, so every caller shares the
	// front end's) they would be an outage, not a limit; cnf sets them
	// together with SPOOL_HUB_TRUSTED_PROXY_HOPS.
	EdgeWindow            time.Duration `env:"SPOOL_HUB_EDGE_WINDOW" envDefault:"1m"`
	EdgeWSConnsPerIP      int           `env:"SPOOL_HUB_EDGE_WS_CONNS_PER_IP" envDefault:"0"`
	EdgeWSConnsTotal      int           `env:"SPOOL_HUB_EDGE_WS_CONNS_TOTAL" envDefault:"900"`
	EdgeWSHandshakesPerIP int           `env:"SPOOL_HUB_EDGE_WS_HANDSHAKES_PER_IP" envDefault:"0"`
	EdgeAuthPerIP         int           `env:"SPOOL_HUB_EDGE_AUTH_PER_IP" envDefault:"0"`
	HelloTimeout          time.Duration `env:"SPOOL_HUB_HELLO_TIMEOUT" envDefault:"10s"`
	WSPingInterval        time.Duration `env:"SPOOL_HUB_WS_PING_INTERVAL" envDefault:"30s"`
	WSPingTimeout         time.Duration `env:"SPOOL_HUB_WS_PING_TIMEOUT" envDefault:"15s"`
	// WSMaxLife (SPL-1981): a socket is closed with 1012 max_life after this
	// long and its peer redials, so a retired Cloud Run instance holds a
	// max_instances slot for at most this long, not the 3600 s request
	// timeout. 0 = no cap.
	WSMaxLife time.Duration `env:"SPOOL_HUB_WS_MAX_LIFE" envDefault:"5m"`
	// WSUnroutedAfter (SPL-7025, SPL-6957): every socket is closed with 1012
	// unrouted once no request but the health probe reached the instance for
	// this long, so an instance Cloud Run no longer routes to frees its
	// max_instances slot well before the max life. 0 = off.
	WSUnroutedAfter time.Duration `env:"SPOOL_HUB_WS_UNROUTED_AFTER" envDefault:"60s"`
	// The Refresh button of Monitoring > Boxes (spec 071 7.5, 8.7.1, row T6):
	// the hub's wait for the asked boxes' answers (8.3.4: 45 s, a fresh du
	// included), the age under which a box's newest sample is recent and the
	// box is not asked, and the refreshes one workspace may start per rolling
	// hour (the next answers 429). All positive.
	BoxRefreshWait time.Duration `env:"SPOOL_HUB_BOX_REFRESH_WAIT" envDefault:"45s"`
	BoxRefreshMinS int           `env:"SPOOL_HUB_BOX_REFRESH_MIN_S" envDefault:"60"`
	BoxRefreshPerH int           `env:"SPOOL_HUB_BOX_REFRESH_PER_H" envDefault:"12"`
	// PDFURL is the topic PDF renderer service (spec 183 7.1.6, cnf
	// hub.pdf.url); "" = GET /v1/topics/{task_id}/export.pdf answers 503.
	PDFURL string `env:"SPOOL_PDF_URL"`
	// PDFTimeout is the hub's wait for one render, cold start included (cnf
	// hub.pdf.timeout): above the renderer's SPOOL_PDF_RENDER_TIMEOUT (115 s),
	// under the hub's request timeout. Must be positive.
	PDFTimeout time.Duration `env:"SPOOL_PDF_TIMEOUT" envDefault:"120s"`
	// The cost labels' machine draft (spec 123 16.6.3, row L3): the Google
	// Cloud Translation v3 parent the hub calls as its runtime SA,
	// https://translation.googleapis.com/v3/projects/<project>/locations/global
	// ("" = no call, a new label waits for the night's fill); the one
	// deadline of a label's calls (cnf env.cost.labels_translate_timeout_s;
	// measured on dev, p95 5.3 s per call); the characters sent per UTC day
	// (cnf env.cost.labels_translate_daily_chars; 0 = no cap).
	CostLabelsTranslateURL        string        `env:"SPOOL_HUB_COST_LABELS_TRANSLATE_URL"`
	CostLabelsTranslateTimeout    time.Duration `env:"SPOOL_HUB_COST_LABELS_TRANSLATE_TIMEOUT" envDefault:"8s"`
	CostLabelsTranslateDailyChars int           `env:"SPOOL_HUB_COST_LABELS_TRANSLATE_DAILY_CHARS" envDefault:"200000"`
	// MsgVersion is the schema version the hub WRITES for the messages it
	// composes itself (WUI posts, dispatch, CI-logs notes), specs/020
	// contracts/migration.md §5: 1 until every reader is deployed.
	MsgVersion int `env:"SPOOL_HUB_MSG_VERSION" envDefault:"1"`
	// DefaultLocale is the locale a request that names none gets
	// (X-Locale > Accept-Language > this), the mail locale of last resort, and
	// the one locale WUI links carry no /<loc> prefix for. cnf env.i18n, the
	// same value the WUI builds with; one of the 19 i18n.Supported codes.
	DefaultLocale string `env:"SPOOL_HUB_DEFAULT_LOCALE" envDefault:"en"`
	// The Go runtime's view of the instance (CLE-35076). On Cloud Run the
	// hub saw 2 CPUs under a 1-vCPU limit (GOMAXPROCS 2, logged 2026-09-28)
	// and no memory limit under a 512 Mi cap. 0 / "" = the runtime's own
	// default; cnf sets them from hub.cloud_run cpu and memory.
	GoMaxProcs int    `env:"SPOOL_HUB_GOMAXPROCS" envDefault:"0"`
	GoMemLimit string `env:"SPOOL_HUB_GOMEMLIMIT"`
}

// RuntimeLimits returns the validated SPOOL_HUB_GOMAXPROCS and
// SPOOL_HUB_GOMEMLIMIT: procs 0 and bytes -1 mean "leave the runtime's own".
func (h *Hub) RuntimeLimits() (procs int, bytes int64, err error) {
	if h.GoMaxProcs < 0 {
		return 0, 0, fmt.Errorf("SPOOL_HUB_GOMAXPROCS must be 0 (runtime default) or positive, got %d", h.GoMaxProcs)
	}
	bytes = -1
	if strings.TrimSpace(h.GoMemLimit) != "" {
		if bytes, err = ParseMemLimit(h.GoMemLimit); err != nil {
			return 0, 0, fmt.Errorf("SPOOL_HUB_GOMEMLIMIT: %w", err)
		}
	}
	return h.GoMaxProcs, bytes, nil
}

// ParseMemLimit reads a GOMEMLIMIT-style size: an integer with an optional
// B, KiB, MiB, GiB or TiB suffix; it must be positive.
func ParseMemLimit(s string) (int64, error) {
	s = strings.TrimSpace(s)
	mult := int64(1)
	for _, u := range []struct {
		suffix string
		mult   int64
	}{{"KiB", 1 << 10}, {"MiB", 1 << 20}, {"GiB", 1 << 30}, {"TiB", 1 << 40}, {"B", 1}} {
		if strings.HasSuffix(s, u.suffix) {
			s, mult = strings.TrimSuffix(s, u.suffix), u.mult
			break
		}
	}
	n, err := strconv.ParseInt(s, 10, 64)
	if err != nil || n <= 0 || n > (1<<62)/mult {
		return 0, fmt.Errorf("%q is not a positive size like 460MiB", s)
	}
	return n * mult, nil
}

// OperatorWorkspace is the bootstrap operator workspace: SPOOL_HUB_OPERATOR_TENANT,
// else the apex workspace, else "". The one in force is the database's
// tenants.is_operator row (rdb 0116); this names it only while none is flagged.
func (h *Hub) OperatorWorkspace() string {
	if h.OperatorTenant != "" {
		return h.OperatorTenant
	}
	return h.WUIApexTenant
}

// DemoTenant is the open demo workspace, "" while the demo is off (specs/077).
func (h *Hub) DemoTenant() string {
	if !h.DemoEnabled {
		return ""
	}
	return h.DemoWorkspace
}

// WUIPrivateKey returns the box-wui signing key: decoded from SPOOL_HUB_WUI_KEY,
// freshly generated when SPOOL_HUB_WUI_KEY_EPHEMERAL (lde/dev), else nil.
func (h *Hub) WUIPrivateKey() (ed25519.PrivateKey, error) {
	if k := strings.TrimSpace(h.WUIKey); k != "" {
		raw, err := base64.StdEncoding.DecodeString(k)
		if err != nil || len(raw) != ed25519.PrivateKeySize {
			return nil, errors.New("SPOOL_HUB_WUI_KEY is not a base64 ed25519 private key")
		}
		return ed25519.PrivateKey(raw), nil
	}
	if h.WUIKeyEphemeral {
		_, priv, err := ed25519.GenerateKey(nil)
		return priv, err
	}
	return nil, nil
}

// LoadHub parses the hub environment and fails fast on a missing or
// contradictory value.
func LoadHub() (*Hub, error) {
	var h Hub
	if err := env.Parse(&h); err != nil {
		return nil, fmt.Errorf("parse hub config: %w", err)
	}
	if h.Port != "" {
		h.ListenAddr = ":" + h.Port
	}
	for _, check := range []func() error{h.checkStorage, h.checkLimits, h.checkViews, h.checkInstanceAdmin, h.checkWUIKey, h.checkLeak} {
		if err := check(); err != nil {
			return nil, err
		}
	}
	return &h, nil
}

// checkStorage validates the database, the file store and the tenant host pattern.
func (h *Hub) checkStorage() error {
	if h.DBDSN == "" {
		return errors.New("SPOOL_HUB_DB_DSN must be set (no default)")
	}
	if h.DBMaxConns < 1 || h.DBMinConns < 0 || h.DBMinConns > h.DBMaxConns || h.DBMaxConnIdleTime <= 0 {
		return errors.New("SPOOL_HUB_DB_MAX_CONNS must be >= 1, SPOOL_HUB_DB_MIN_CONNS 0..MAX_CONNS, SPOOL_HUB_DB_MAX_CONN_IDLE_TIME positive")
	}
	if h.ViewTimeout < 0 {
		return errors.New("SPOOL_HUB_VIEW_TIMEOUT must be 0 (off) or positive")
	}
	if (h.FilesBucket == "") == (h.FilesDir == "") {
		return errors.New("exactly one of SPOOL_HUB_FILES_BUCKET or SPOOL_HUB_FILES_DIR must be set")
	}
	if h.DocsBucket != "" && h.DocsDir != "" {
		return errors.New("at most one of SPOOL_HUB_DOCS_BUCKET or SPOOL_HUB_DOCS_DIR may be set")
	}
	if err := h.validateWorkspaceDocs(); err != nil {
		return err
	}
	if err := h.validateMarketing(); err != nil {
		return err
	}
	if !strings.HasPrefix(h.TenantHostPattern, "{tenant}.") || len(h.TenantHostPattern) <= len("{tenant}.") {
		return fmt.Errorf("SPOOL_HUB_TENANT_HOST_PATTERN %q must look like {tenant}.<fqdn> (no default)", h.TenantHostPattern)
	}
	return nil
}

// The bounds of SPOOL_HUB_JOIN_TOKEN_TTL (spec 073 4.1): no shorter than the
// shortest capability the hub issues a person (the upload token), no longer
// than a day so a leaked token is not valid for days.
const (
	JoinTokenTTLMin = 5 * time.Minute
	JoinTokenTTLMax = 24 * time.Hour
)

// checkLimits validates durations, edge limits, quotas, the message version, the locale and the CI/CD logs settings.
func (h *Hub) checkLimits() error {
	if h.QueueTTL <= 0 || h.HelloSkew <= 0 || h.UploadTokenTTL <= 0 || h.QueueMaxPerBox <= 0 ||
		h.RetentionAlerts <= 0 || h.RetentionChannels <= 0 || h.CommittedRetention <= 0 || h.BillingGrace <= 0 {
		return errors.New("hub durations and SPOOL_HUB_QUEUE_MAX_PER_BOX must be positive")
	}
	if h.TrustedProxyHops < 0 || h.EdgeWSConnsPerIP < 0 || h.EdgeWSConnsTotal < 0 ||
		h.EdgeWSHandshakesPerIP < 0 || h.EdgeAuthPerIP < 0 || h.WSPingInterval < 0 || h.WSMaxLife < 0 || h.WSUnroutedAfter < 0 {
		return errors.New("SPOOL_HUB_TRUSTED_PROXY_HOPS, SPOOL_HUB_EDGE_*, SPOOL_HUB_WS_PING_INTERVAL, SPOOL_HUB_WS_MAX_LIFE and SPOOL_HUB_WS_UNROUTED_AFTER must be zero (off) or positive")
	}
	if h.EdgeWindow <= 0 || h.HelloTimeout <= 0 || h.WSPingTimeout <= 0 {
		return errors.New("SPOOL_HUB_EDGE_WINDOW, SPOOL_HUB_HELLO_TIMEOUT and SPOOL_HUB_WS_PING_TIMEOUT must be positive")
	}
	if h.BoxRefreshWait <= 0 || h.BoxRefreshMinS <= 0 || h.BoxRefreshPerH <= 0 {
		return errors.New("SPOOL_HUB_BOX_REFRESH_WAIT, SPOOL_HUB_BOX_REFRESH_MIN_S and SPOOL_HUB_BOX_REFRESH_PER_H must be positive (spec 071 7.5)")
	}
	if h.PDFTimeout <= 0 {
		return errors.New("SPOOL_PDF_TIMEOUT must be positive (spec 183 7.1.6, e.g. 120s)")
	}
	if h.JoinTokenTTL < JoinTokenTTLMin || h.JoinTokenTTL > JoinTokenTTLMax {
		return fmt.Errorf("SPOOL_HUB_JOIN_TOKEN_TTL %s must be %s..%s", h.JoinTokenTTL, JoinTokenTTLMin, JoinTokenTTLMax)
	}
	if !msg.IsSupported(h.MsgVersion) {
		return fmt.Errorf("SPOOL_HUB_MSG_VERSION %d must be 1 or 2", h.MsgVersion)
	}
	if err := i18n.Validate("SPOOL_HUB_DEFAULT_LOCALE", h.DefaultLocale); err != nil {
		return err
	}
	if h.QuotaMessagesPerMonth < 0 || h.QuotaPins < 0 || h.QuotaFileBytes < 0 {
		return errors.New("hub quotas must be zero (unlimited) or positive")
	}
	if err := cicdlogs.ValidateHubEnv(cicdlogs.HubEnv{
		Enabled: h.CICDLogsEnabled, Env: h.Env, Token: h.CICDGitHubToken, TenantTokens: h.CICDTenantTokens,
		Allowlist: h.CICDRepoAllowlist, API: h.CICDGitHubAPI, FromBox: h.CICDFromBox, FromID: h.CICDFromID,
	}); err != nil {
		return err
	}
	return nil
}

// checkViews runs the checks of the viewer side in order; the first bad
// setting is the answer.
func (h *Hub) checkViews() error {
	for _, check := range []func() error{h.checkViewDoor, h.checkTopicHeads, h.checkViewIDs, h.checkDemo, h.checkEmbed, h.checkFileStreams, h.checkCORSOrigins} {
		if err := check(); err != nil {
			return err
		}
	}
	return nil
}

// checkViewDoor validates who may read: token, session, or off in lde and dev.
func (h *Hub) checkViewDoor() error {
	switch h.ViewDoor {
	case "token", "session":
	case "off":
		// Open reads in lde and dev (ORC decision 2026-09-18); prd, and any
		// unnamed env, stay fail-closed.
		if h.Env != "lde" && h.Env != "dev" {
			return fmt.Errorf("SPOOL_HUB_VIEW_DOOR=off is allowed only with SPOOL_HUB_ENV=lde or dev (got %q)", h.Env)
		}
	default:
		return fmt.Errorf("SPOOL_HUB_VIEW_DOOR %q must be token, session or off", h.ViewDoor)
	}
	return nil
}

// checkTopicHeads validates the topic-list read mode and its sample (spec 099 5.1).
func (h *Hub) checkTopicHeads() error {
	switch h.TopicHeads {
	case "off", "shadow", "on":
	default:
		return fmt.Errorf("SPOOL_HUB_TOPIC_HEADS %q must be off, shadow or on", h.TopicHeads)
	}
	if h.TopicHeadsSample < 1 {
		return fmt.Errorf("SPOOL_HUB_TOPIC_HEADS_SAMPLE must be 1 or more (1 = every request), got %d", h.TopicHeadsSample)
	}
	return nil
}

// checkViewIDs validates the lobby task, the apex tenant and the workspaces
// with a role of their own; an empty one is off.
func (h *Hub) checkViewIDs() error {
	if h.LobbyTaskID != "" && !uuidRe.MatchString(h.LobbyTaskID) {
		return fmt.Errorf("SPOOL_HUB_LOBBY_TASK_ID %q must be a lowercase UUID", h.LobbyTaskID)
	}
	if h.WUIApexTenant != "" && (!h.WUITenantHosts || !tenantIDRe.MatchString(h.WUIApexTenant)) {
		return fmt.Errorf("SPOOL_HUB_WUI_APEX_TENANT %q needs SPOOL_HUB_WUI_TENANT_HOSTS=true and a tenant id", h.WUIApexTenant)
	}
	for _, w := range []struct{ name, id string }{
		{"OPERATOR_TENANT", h.OperatorTenant}, {"NETVISOR_WORKSPACE", h.NetvisorWorkspace}, {"TAX_WORKSPACE", h.TaxWorkspace},
	} {
		if w.id != "" && !tenantIDRe.MatchString(w.id) {
			return fmt.Errorf("SPOOL_HUB_%s %q must be a tenant id", w.name, w.id)
		}
	}
	return nil
}

// checkDemo validates the demo workspace, its limits (also while the demo is
// off) and its providers.
func (h *Hub) checkDemo() error {
	if h.DemoEnabled && !tenantIDRe.MatchString(h.DemoWorkspace) {
		return fmt.Errorf("SPOOL_HUB_DEMO_WORKSPACE %q must be a tenant id", h.DemoWorkspace)
	}
	if h.DemoMaxLive < 1 {
		return fmt.Errorf("SPOOL_HUB_DEMO_MAX_LIVE %d must be at least 1", h.DemoMaxLive)
	}
	if h.DemoMaxStay < time.Minute {
		return fmt.Errorf("SPOOL_HUB_DEMO_MAX_STAY %v must be at least 1m", h.DemoMaxStay)
	}
	if h.DemoAgentTurns < 1 {
		return fmt.Errorf("SPOOL_HUB_DEMO_AGENT_TURNS %d must be at least 1", h.DemoAgentTurns)
	}
	if h.DemoPostsPerMinute < 1 || h.DemoPostsPerDay < 1 {
		return fmt.Errorf("SPOOL_HUB_DEMO_POSTS_PER_MINUTE %d and SPOOL_HUB_DEMO_POSTS_PER_DAY %d must be at least 1",
			h.DemoPostsPerMinute, h.DemoPostsPerDay)
	}
	if h.DemoVisitsPerDay < 1 || h.DemoSignupsPerIP < 1 {
		return fmt.Errorf("SPOOL_HUB_DEMO_VISITS_PER_DAY %d and SPOOL_HUB_DEMO_SIGNUPS_PER_IP %d must be at least 1",
			h.DemoVisitsPerDay, h.DemoSignupsPerIP)
	}
	for _, p := range h.DemoProviders {
		if !slices.Contains(demoProviderAllow, p) {
			return fmt.Errorf("SPOOL_HUB_DEMO_PROVIDERS %q: only %s may open the demo", p, strings.Join(demoProviderAllow, ", "))
		}
	}
	return nil
}

// checkCORSOrigins refuses a viewer origin that is not a bare origin.
func (h *Hub) checkCORSOrigins() error {
	for _, o := range h.ViewCORSOrigins {
		if err := checkOrigin(o); err != nil {
			return err
		}
	}
	return nil
}

// checkInstanceAdmin: the instance-admin workspace (spec 187 5.1, D10) is a
// tenant id.
func (h *Hub) checkInstanceAdmin() error {
	if !tenantIDRe.MatchString(h.InstanceAdminWorkspace) {
		return fmt.Errorf("SPOOL_HUB_INSTANCE_ADMIN_WORKSPACE %q must be a tenant id", h.InstanceAdminWorkspace)
	}
	return nil
}

// checkEmbed refuses an embed limit below 1 (a duration below 1m), a ban
// threshold below the challenge threshold and a token idle lifetime above its
// hard cap (specs/121 sections 4.1, 6).
func (h *Hub) checkEmbed() error {
	for _, l := range []struct {
		name string
		v    int
	}{
		{"VISITORS_PER_IP_HOUR", h.EmbedVisitorsPerIPHour}, {"VISITORS_PER_IP_DAY", h.EmbedVisitorsPerIPDay},
		{"POSTS_PER_MINUTE", h.EmbedPostsPerMinute}, {"POSTS_PER_DAY", h.EmbedPostsPerDay},
		{"MESSAGE_MAX_BYTES", h.EmbedMessageMaxBytes}, {"TURNS_PER_DAY", h.EmbedTurnsPerDay},
		{"LIVE_VISITORS_MAX", h.EmbedLiveVisitorsMax},
		{"CHALLENGE_AFTER_HITS", h.EmbedChallengeAfterHits}, {"BAN_AFTER_HITS", h.EmbedBanAfterHits},
	} {
		if l.v < 1 {
			return fmt.Errorf("SPOOL_HUB_EMBED_%s %d must be at least 1", l.name, l.v)
		}
	}
	for _, d := range []struct {
		name string
		v    time.Duration
	}{
		{"HITS_WINDOW", h.EmbedHitsWindow}, {"BAN_FOR", h.EmbedBanFor},
		{"TOKEN_IDLE_TTL", h.EmbedTokenIdleTTL}, {"TOKEN_MAX_AGE", h.EmbedTokenMaxAge},
	} {
		if d.v < time.Minute {
			return fmt.Errorf("SPOOL_HUB_EMBED_%s %v must be at least 1m", d.name, d.v)
		}
	}
	if h.EmbedBanAfterHits < h.EmbedChallengeAfterHits {
		return fmt.Errorf("SPOOL_HUB_EMBED_BAN_AFTER_HITS %d must not be below SPOOL_HUB_EMBED_CHALLENGE_AFTER_HITS %d",
			h.EmbedBanAfterHits, h.EmbedChallengeAfterHits)
	}
	if h.EmbedTokenIdleTTL > h.EmbedTokenMaxAge {
		return fmt.Errorf("SPOOL_HUB_EMBED_TOKEN_IDLE_TTL %v must not exceed SPOOL_HUB_EMBED_TOKEN_MAX_AGE %v",
			h.EmbedTokenIdleTTL, h.EmbedTokenMaxAge)
	}
	return nil
}

// checkFileStreams refuses a file streams limit below 1 and a retention
// below 1h (spec 160 3.7).
func (h *Hub) checkFileStreams() error {
	for _, l := range []struct {
		name string
		v    int64
	}{
		{"PER_BOX", int64(h.FileStreamsPerBox)}, {"MAX_WORKSPACES", int64(h.FileStreamsMaxWorkspaces)},
		{"MAX_LINES_PER_WORKSPACE", h.FileStreamsMaxLinesPerWorkspace},
		{"MAX_BYTES_PER_WORKSPACE", h.FileStreamsMaxBytesPerWorkspace},
		{"RATE_PER_MIN", int64(h.FileStreamsRatePerMin)}, {"GLOBS_PER_BOX", int64(h.FileStreamsGlobsPerBox)},
	} {
		if l.v < 1 {
			return fmt.Errorf("SPOOL_HUB_FILE_STREAMS_%s %d must be at least 1", l.name, l.v)
		}
	}
	if h.FileStreamsRetention < time.Hour {
		return fmt.Errorf("SPOOL_HUB_FILE_STREAMS_RETENTION %v must be at least 1h", h.FileStreamsRetention)
	}
	if h.FileStreamsGlobAuditRetention < time.Hour {
		return fmt.Errorf("SPOOL_HUB_FILE_STREAMS_GLOB_AUDIT_RETENTION %v must be at least 1h", h.FileStreamsGlobAuditRetention)
	}
	return nil
}

// checkWUIKey validates the WUI signing key against the env and the dispatch switch.
func (h *Hub) checkWUIKey() error {
	if h.WUIKeyEphemeral && h.Env != "lde" && h.Env != "dev" {
		return fmt.Errorf("SPOOL_HUB_WUI_KEY_EPHEMERAL=true is allowed only with SPOOL_HUB_ENV=lde or dev (got %q)", h.Env)
	}
	if strings.TrimSpace(h.WUIKey) != "" {
		if _, err := h.WUIPrivateKey(); err != nil {
			return err
		}
	}
	if h.WUIDispatch && strings.TrimSpace(h.WUIKey) == "" && !h.WUIKeyEphemeral {
		return errors.New("SPOOL_HUB_WUI_DISPATCH=true needs SPOOL_HUB_WUI_KEY (or SPOOL_HUB_WUI_KEY_EPHEMERAL=true in lde/dev)")
	}
	return nil
}

// CheckKeysDir refuses a KeysDir that is SpoolRoot or lies inside it (FR-009,
// NFR-002: the box private key never enters the shared root). Both paths are
// made absolute and symlinks are resolved on their longest existing prefix, so
// neither `..` nor a symlink hides a key dir inside the root.
func (c *Config) CheckKeysDir() error {
	root, err := resolvePath(c.SpoolRoot)
	if err != nil {
		return fmt.Errorf("resolve SPOOL_ROOT: %w", err)
	}
	keys, err := resolvePath(c.KeysDir)
	if err != nil {
		return fmt.Errorf("resolve SPOOL_KEYS_DIR: %w", err)
	}
	rel, err := filepath.Rel(root, keys)
	if err != nil {
		return nil // different volumes: outside
	}
	if rel == "." || (rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator))) {
		return fmt.Errorf("SPOOL_KEYS_DIR %q is inside SPOOL_ROOT %q: the box private key must live outside the spool root (default $HOME/.spool/keys)", c.KeysDir, c.SpoolRoot)
	}
	return nil
}

// resolvePath returns p absolute and cleaned, with symlinks resolved on its
// longest existing prefix (the rest need not exist yet).
func resolvePath(p string) (string, error) {
	abs, err := filepath.Abs(p)
	if err != nil {
		return "", err
	}
	rest := ""
	for cur := abs; ; {
		if real, err := filepath.EvalSymlinks(cur); err == nil {
			return filepath.Join(real, rest), nil
		}
		parent := filepath.Dir(cur)
		if parent == cur {
			return abs, nil
		}
		rest = filepath.Join(filepath.Base(cur), rest)
		cur = parent
	}
}

// FilesDir is the shared content-addressed blob store.
func (c *Config) FilesDir() string { return filepath.Join(c.SpoolRoot, "files") }

// checkOrigin accepts a bare browser origin: http(s)://host[:port], no path,
// no wildcard (FR-021).
func checkOrigin(o string) error {
	u, err := url.Parse(o)
	if err != nil || (u.Scheme != "https" && u.Scheme != "http") || u.Host == "" ||
		strings.Contains(o, "*") || (u.Path != "" && u.Path != "/") || u.RawQuery != "" || u.User != nil ||
		strings.HasSuffix(o, "/") {
		return fmt.Errorf("SPOOL_HUB_VIEW_CORS_ORIGINS entry %q must be http(s)://host[:port] (no path, no wildcard)", o)
	}
	return nil
}

// demoProviderAllow are the only IdPs that may open the demo (specs/077
// FR-004; linkedin by the owner, t1 msg fafec44f): each one verifies the
// identity it hands over. Password and every other provider stay refused.
var demoProviderAllow = []string{"google", "facebook", "linkedin"}

var tenantIDRe = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{0,31}$`)

var uuidRe = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)

// workspaceDocsBucketRe is a GCS bucket name with no dot (a dotted name needs
// domain verification, specs/075 4.1): 3..63 of [a-z0-9_-].
var workspaceDocsBucketRe = regexp.MustCompile(`^[a-z0-9][a-z0-9_-]{1,61}[a-z0-9]$`)

// validateMarketing fails fast on an allow-list entry that is not a
// workspace id, or on "all" mixed with ids (spec 090).
func (h *Hub) validateMarketing() error {
	for _, w := range h.MarketingWorkspaces {
		switch {
		case w == "all" && len(h.MarketingWorkspaces) == 1:
		case w == "all":
			return errors.New("SPOOL_HUB_MARKETING_WORKSPACES: \"all\" stands alone")
		case !tenantIDRe.MatchString(w):
			return fmt.Errorf("SPOOL_HUB_MARKETING_WORKSPACES entry %q must be a tenant id or all", w)
		}
	}
	return nil
}

// validateWorkspaceDocs fails fast on a workspace docs store that is set but
// cannot name one bucket per workspace.
func (h *Hub) validateWorkspaceDocs() error {
	b := h.WorkspaceDocsBucket
	switch {
	case b != "" && h.WorkspaceDocsDir != "":
		return errors.New("at most one of SPOOL_HUB_WORKSPACE_DOCS_BUCKET or SPOOL_HUB_WORKSPACE_DOCS_DIR may be set")
	case b == "":
		return nil
	case strings.Count(b, "{tenant}") != 1:
		return fmt.Errorf("SPOOL_HUB_WORKSPACE_DOCS_BUCKET %q must contain {tenant} exactly once (one bucket per workspace)", b)
	}
	for _, t := range []string{"t1", strings.Repeat("t", 32)} {
		if n := strings.Replace(b, "{tenant}", t, 1); !workspaceDocsBucketRe.MatchString(n) {
			return fmt.Errorf("SPOOL_HUB_WORKSPACE_DOCS_BUCKET %q gives %q, not a dot-free bucket name", b, n)
		}
	}
	return nil
}
