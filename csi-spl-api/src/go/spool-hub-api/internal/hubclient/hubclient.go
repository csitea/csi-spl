// Package hubclient is the box side of the hub (spec 003): the WS hello over the
// hub's nonce, envelope signing with the one box key, recv-frame verification
// against locally synced pins, pin sync, file upload/fetch, tail, and the
// pending-flush queue with reconnect backoff (OQ-05, OQ-09, OQ-15). Agents
// never call it; the spool CLI/MCP does, and only when $SPOOL_HUB_URL is set.
package hubclient

import (
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/files"
	"github.com/csitea/csi-spl/spool-hub-api/internal/lockkey"
	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/sign"
	"github.com/csitea/csi-spl/spool-hub-api/internal/spool"
	"github.com/csitea/csi-spl/spool-hub-api/internal/trace"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// ErrUnreachable wraps every failure to reach the hub (dial, dropped socket,
// timeout). A send that hits it is kept pending-flush (delivery=pending).
var ErrUnreachable = errors.New("hub unreachable")

// ErrSuperseded is returned by Run when another hub-run holds the box (a
// newer role=box hello first makes Run yield and re-hello, supersede.go).
var ErrSuperseded = errors.New("session superseded by a newer hello for this box")

// HubError is a refusal from the hub: an error frame, a REST error body, or a
// 44xx close of the hello. Verify-class tokens unwrap to sign.ErrVerify, so
// the CLI maps them to exit 78.
type HubError struct {
	Token  string
	Status int
	Detail string
	// MsgID is the msg_id the error frame named, "" when it named none (a
	// refused announce, SPL-5644): only a named refusal proves that THIS
	// message was not stored (dropRefusedOutbox, SPL-7217).
	MsgID string
}

func (e *HubError) Error() string {
	if e.Detail != "" {
		return fmt.Sprintf("hub refused: %s (%s)", e.Token, e.Detail)
	}
	return "hub refused: " + e.Token
}

func (e *HubError) Unwrap() error {
	if wire.VerifyTokens[e.Token] {
		return sign.ErrVerify
	}
	return nil
}

// clientError reports a 4xx refusal (the envelope will never be accepted).
func (e *HubError) clientError() bool { return e.Status >= 400 && e.Status < 500 }

// Client talks to the hub named by cfg.HubURL as box cfg.BoxID.
type Client struct {
	Cfg *config.Config
	// HTTP carries both the WS upgrade and REST. nil = a default client that
	// also resolves *.localhost to loopback (lde).
	HTTP *http.Client
	Log  zerolog.Logger
	Now  func() time.Time
	// MovedDesk is this box's desk in a workspace, for the re-route of a post
	// to a moved topic (spec 169 T7b, reroute.go). nil = none: such a post is
	// refused and reported.
	MovedDesk func(tenant string) (*config.Config, error)
	// PinRefresh is the daemon's authorized_keys refresh interval.
	PinRefresh time.Duration
	// ReadyTimeout bounds each wait for a hub reply.
	ReadyTimeout time.Duration
	// KeepAlive is how often a role=box session pings the hub, and
	// KeepAliveTimeout how long it waits for the pong before deciding the
	// socket is dead and closing it so Run reconnects. 0 = the defaults below;
	// a negative KeepAlive turns it off (tests).
	//
	// specs/030: the hub has pinged since 017 FR-SEC-004, but the CLIENT never
	// did, so a socket that black-holes left the box waiting for ever on a
	// session it still believed was up. Measured on the dev desk 2026-09-21:
	// "hub session up" at 16:10:51, no further session line, and no delivery
	// after 16:19 - until a restart at 16:30:01, when the hub's queue drained
	// and every message from those 11 minutes arrived at once. Nothing was
	// lost; the box simply stopped listening and could not tell.
	KeepAlive        time.Duration
	KeepAliveTimeout time.Duration
	// keepaliveLost, when set, runs the instant keepalive has ended a
	// session, where the cancel wakes hold. A test seam: it lets a test run
	// hold's Close at exactly that point.
	keepaliveLost func(*Session)
	// SessionProbe is how often `spool hub-run` asks the hub, over REST with
	// the session's upload token, whether the process answering REST is still
	// the one holding its socket. 0 = defaultSessionProbe; negative = off.
	//
	// A ping cannot answer that. The hub keeps its live-socket map and upload
	// tokens in process memory (hub package doc, max-instances=1), and a Cloud
	// Run redeploy does not end the old revision's sockets: a WS is an
	// in-flight request, so the old instance lives on for up to the request
	// timeout (3600 s) and keeps ponging, while every NEW request - the
	// browser's post, another box's send, this box's pin refresh - lands on
	// the new revision, which has never seen this box. Measured on the dev
	// desk 2026-09-25: `hub session up` and then nothing, the hub roster
	// saying offline, ~50 min of accepted messages never delivered, and
	// `pin refresh ... door` every 5 min - the new process refusing a token
	// only the old one had minted. That refusal is the signal this probe
	// reads.
	SessionProbe time.Duration
	// RotateAfter is the session age at which `spool hub-run` swaps to a
	// new session, make before break (SPL-6514, rotate.go). 0 =
	// defaultRotateAfter, under the hub's earliest max-life close; negative
	// = off, and then a probe door ends the session as before.
	RotateAfter time.Duration
	// RESTTimeout bounds one REST call whose ctx carries no deadline of its
	// own. 0 = defaultRESTTimeout.
	//
	// The default client has no Timeout, and the daemon's ctx never ends, so
	// before this a REST call to a hub that silently stopped answering
	// (accepts the TCP connection, never replies) blocked for ever. Measured
	// on the prd t1 desk 2026-10-03 11:36Z: "did not answer a ping" was the
	// last line of hub-run.log, the process stayed up, and no "hub session up"
	// followed for 16 min until a watch script restarted it. The ping had
	// closed the socket, but hold was parked in a pin refresh (or the read
	// loop in an attachment fetch) and never saw the session end.
	RESTTimeout time.Duration
	// Warn receives the operator warnings (a private key loaded from inside
	// SPOOL_ROOT). nil = os.Stderr.
	Warn io.Writer
	// Host answers what this box runs on, for a role=box hello (host.go).
	// nil = the hello carries none (tests, and every non-daemon caller).
	Host func(context.Context) *wire.BoxHost
	// AgentRun answers which of the box's agents really run, for a role=box
	// hello and announce (agent_run.go). nil = the box reports none.
	AgentRun func(agents []string) map[string]bool
	// DropAfter leaves out of the hello and announce an agent the run report
	// has said does not run for longer than this (agent_drop.go, t1
	// bc1a43e1 fix B). 0 = never.
	DropAfter time.Duration
	// Keep is the agent ids DropAfter never leaves out: the desk service
	// ids, which run from cron with no live process (SPL-2803).
	Keep map[string]bool
	// QueueWarnAfter makes the fallback queue's periodic line a WARN once its
	// oldest pending envelope is this old; QueueLogEvery is that line's
	// period in hub-run (queue_health.go, SPL-2165). Both from cnf
	// env.box.fallback_queue; 0 = no WARN / no periodic line.
	QueueWarnAfter time.Duration
	QueueLogEvery  time.Duration
	// SupersedeYield is how long `spool hub-run` waits after a newer hello
	// took its box before it says hello again, and SupersedeFight how soon
	// after that re-hello a second supersede means another long-running
	// hub-run holds the box (supersede.go, SPL-2712). 0 = the defaults.
	SupersedeYield time.Duration
	SupersedeFight time.Duration
	// BoxSampler collects the sample a box_sample frame asks for
	// (box_sample_frame.go, spec 071 7.6.3); nil = the live box. Its Box is
	// always the session's box. BoxSampleMin is the box-side guard
	// (SPOOL_BOX_SAMPLE_MIN_S); 0 = DefaultBoxSampleMin. BoxDu runs the
	// fresh du of the answer (box_sample_v2.go, spec 071 8.4.1, row T14);
	// nil = the answer carries no top dirs.
	BoxSampler   *BoxSampler
	BoxSampleMin time.Duration
	BoxDu        *BoxFreshDu
	boxSample    boxSampleGuard
	boxLive      boxLiveSess
	// SigninRelay runs the signin_relay frames of spec 181 B11
	// (signin_relay_frame.go) on a private VM; nil = this box does not say
	// FeatureSigninRelay in its hello, so the hub never sends it one.
	SigninRelay SigninRelayer
	signinSeen  signinSeen

	// revokeMu serialises local revoke scans across socket rolls on this
	// Client; revokeRun (tests only) overrides spool.Store.RevokeContext.
	revokeMu  sync.Mutex
	revokeRun func(ctx context.Context, msgIDs []string) (int, error)

	dropMu    sync.Mutex
	stopSince map[string]time.Time // agent -> first report that it does not run

	keysDirWarned sync.Once

	// unlock is a sealed box's boot id and unlock ticket (unlock.go, spec
	// 025 box-owner-lock.md 4.4).
	unlock unlockState

	// defaultHTTP is the one default client (and so the one transport and
	// connection pool) of this Client; see http().
	defaultHTTP     *http.Client
	defaultHTTPOnce sync.Once
}

// Production defaults of a Client: the pin refresh period, the wait for the
// hub's welcome, and the TCP dial timeout of the default HTTP client.
const (
	defaultPinRefresh   = 5 * time.Minute
	defaultReadyTimeout = 30 * time.Second
	defaultDialTimeout  = 10 * time.Second
)

// The HTTP/2 health check of the default HTTP client (SPL-7909). All REST
// calls of a Client share one pooled h2 connection. When the box's address
// changes under it, nothing answers on it and nothing closes it, so without a
// check every call is put on it and times out until the kernel gives up on the
// unacknowledged bytes (tcp_retries2): ~16 min of no hub, measured on three
// hub-run processes 2026-12-14 02:09-02:25Z. A connection with no frame read
// for h2PingAfter is pinged, and closed when the pong takes over h2PingTimeout;
// the next call dials. The periods are the socket keepalive's, and their sum
// stays under defaultRESTTimeout, so a dead connection is closed before one
// call on it times out.
const (
	h2PingAfter   = defaultKeepAlive
	h2PingTimeout = defaultKeepAliveTimeout
)

// New returns a Client for cfg with production defaults.
func New(cfg *config.Config) *Client {
	return &Client{Cfg: cfg, Log: zerolog.Nop(), Now: utcNow, PinRefresh: defaultPinRefresh, ReadyTimeout: defaultReadyTimeout}
}

// utcNow is the default clock: UTC on any box (spec 207 rule 1).
func utcNow() time.Time { return time.Now().UTC() }

func (c *Client) now() time.Time {
	if c.Now == nil {
		return utcNow()
	}
	return c.Now()
}

// defaultRESTTimeout is generous for an attachment and still ends a stall
// well inside the time a desk notices a silent sidecar.
const defaultRESTTimeout = 60 * time.Second

func (c *Client) restTimeout() time.Duration {
	if c.RESTTimeout <= 0 {
		return defaultRESTTimeout
	}
	return c.RESTTimeout
}

// RESTContext bounds a REST call by RESTTimeout when ctx has no deadline of
// its own. HTTPClient() has no Timeout because it also does the WS upgrade,
// so a REST caller outside a Session (spool pin) takes its deadline here.
func (c *Client) RESTContext(ctx context.Context) (context.Context, context.CancelFunc) {
	if _, ok := ctx.Deadline(); ok {
		return ctx, func() {}
	}
	return context.WithTimeout(ctx, c.restTimeout())
}

func (c *Client) timeout() time.Duration {
	if c.ReadyTimeout <= 0 {
		return defaultReadyTimeout
	}
	return c.ReadyTimeout
}

// HTTPClient is the client used for the WS upgrade and REST calls.
func (c *Client) HTTPClient() *http.Client { return c.http() }

func (c *Client) http() *http.Client {
	if c.HTTP != nil {
		return c.HTTP
	}
	c.defaultHTTPOnce.Do(func() { c.defaultHTTP = newDefaultHTTP() })
	return c.defaultHTTP
}

// newDefaultHTTP is the default client: *.localhost resolves to loopback (lde).
// Built once per Client (CLE-35076): a fresh transport per call opened a new
// TCP + TLS connection for every REST call of a desk sidecar - the session
// probe every 30 s, each pin sync and file put - and left the old one idle
// until its 90 s timeout. One connection for every call is also why it needs
// the health check (h2PingAfter).
func newDefaultHTTP() *http.Client {
	tr, resolver := http.DefaultTransport.(*http.Transport).Clone(), net.DefaultResolver
	tr.DialContext = func(ctx context.Context, network, addr string) (net.Conn, error) {
		if h, p, err := net.SplitHostPort(addr); err == nil && strings.HasSuffix(h, ".localhost") {
			addr = net.JoinHostPort("127.0.0.1", p)
		}
		return hedgeDial(ctx, dialHedgeGap, func(ctx context.Context) (net.Conn, error) {
			d := net.Dialer{Timeout: defaultDialTimeout, Resolver: ownResolver(resolver)}
			return d.DialContext(ctx, network, addr)
		})
	}
	tr.HTTP2 = &http.HTTP2Config{SendPingTimeout: h2PingAfter, PingTimeout: h2PingTimeout}
	return &http.Client{Transport: tr, Timeout: 0}
}

// TenantHeader names the box's tenant to the hub (specs/026 §4; the hub's
// hub.TenantHeader, repeated here so the client does not import the server).
const TenantHeader = "X-Spool-Tenant"

// TenantHeader is the header set a request to the hub carries: the box's
// tenant when one is known, else none (a legacy tenant host decides).
func (c *Client) TenantHeader() http.Header {
	h := http.Header{}
	if t := c.Cfg.TenantID(); t != "" {
		h.Set(TenantHeader, t)
	}
	return h
}

func (c *Client) endpoint(path string) (string, error) {
	u, err := url.Parse(c.Cfg.HubURL)
	if err != nil || u.Host == "" {
		return "", fmt.Errorf("SPOOL_HUB_URL %q is not a URL", c.Cfg.HubURL)
	}
	path, query, _ := strings.Cut(path, "?")
	u.Path = strings.TrimSuffix(u.Path, "/") + path
	if query != "" {
		u.RawQuery = query
	}
	return u.String(), nil
}

func (c *Client) box() (string, ed25519.PrivateKey, error) {
	b := c.Cfg.BoxID
	if !msg.ValidBoxID(b) {
		return "", nil, fmt.Errorf("hub mode needs $SPOOL_BOX_ID (a valid box id)")
	}
	// A box sealed by the owner lock (spec 025 box-owner-lock.md 4.2) has
	// K_box only inside the unlocked holder, never as a clear file.
	var priv ed25519.PrivateKey
	var err error
	if c.sealed(b) {
		priv, err = lockkey.HolderBoxKey(c.Cfg.KeysDir)
	} else {
		priv, err = sign.LoadPrivate(c.Cfg.KeysDir, b)
	}
	if err != nil {
		return "", nil, err
	}
	if kerr := c.Cfg.CheckKeysDir(); kerr != nil {
		c.keysDirWarned.Do(func() { c.warnKeysDir(b, kerr) })
	}
	return b, priv, nil
}

// warnKeysDir tells the operator that box b's private key was loaded from a
// keys dir inside SPOOL_ROOT (002 NFR-002, a box keyed before keygen refused
// such a dir). The key still loads, so no box loses its identity; the warning
// names the repair action. Once per Client.
func (c *Client) warnKeysDir(b string, kerr error) {
	w := c.Warn
	if w == nil {
		w = os.Stderr
	}
	c.Log.Warn().Str("box", b).Str("keys_dir", c.Cfg.KeysDir).Str("spool_root", c.Cfg.SpoolRoot).
		Msg("private key loaded from inside SPOOL_ROOT (002 NFR-002)")
	fmt.Fprintf(w, "WARNING: the private key of box %s was loaded from SPOOL_KEYS_DIR %q, inside SPOOL_ROOT %q (002 NFR-002: whoever can read the spool root can read this key). It still loads, for now.\n"+
		"  Fix (csi-spl-orc): ./run -a do_repair_spool_keys           (dry run: prints the plan)\n"+
		"                     DRY_RUN=0 ./run -a do_repair_spool_keys (moves the key to $HOME/.spool/keys)\n"+
		"  then unset SPOOL_KEYS_DIR (or point it at the new dir) and restart this box's agents.\n"+
		"  (%v)\n", b, c.Cfg.KeysDir, c.Cfg.SpoolRoot, kerr)
}

// ---- session -----------------------------------------------------------------

// Session is one authenticated socket.
type Session struct {
	c    *Client
	conn *websocket.Conn
	box  string
	priv ed25519.PrivateKey
	role string
	// hubFeatures is the welcome's feature list: what this hub serves beyond
	// the base protocol (wire.FeatureRecordOnly, record.go).
	hubFeatures []string

	mu       sync.Mutex
	token    string
	tokenExp time.Time
	recvErrs []error
	// annErrs are the hub's announce refusals (SPL-5735): logged and kept
	// here, never handed to a request in flight.
	annErrs   []error
	delivered int
	// backfilled counts the inbox files a back-fill run wrote, per
	// (channel, agent), until its backfill_end rings the pane (backfill.go).
	// Touched by the read loop only.
	backfilled map[[2]string]int

	replies  chan wire.Frame
	queueEnd chan int
	done     chan struct{}
	closeErr error
	// ctx lives as long as the session: cancelled when the read loop ends,
	// when keepalive declares the socket dead, or on Close. Work done on the
	// session's behalf (the read loop's attachment fetches, hold's REST
	// calls) runs under it, so a dead socket can never strand that work -
	// and the work can never keep a dead session looking alive.
	ctx    context.Context
	cancel context.CancelFunc
	// dialCtx is the caller's context the session was dialled under. Once it
	// is cancelled (SIGTERM from `timeout`, Ctrl-C) Close skips the close
	// handshake: on a stalled link that handshake costs up to 10 s more
	// (SPL-4631).
	dialCtx context.Context
	// welcomed is when the hub's welcome was read, the start of the session's
	// age (Run, plannedMinUp).
	welcomed time.Time
	// pinConflict is a local pin the hub has rotated and this box refused to
	// overwrite. The daemon logs it and stays connected; hub-sync still
	// returns it (exit 78).
	pinConflict error

	// smu serialises one request/reply pair at a time on this socket. Replies
	// arrive on ONE channel and are matched by msg_id, so two concurrent
	// requests can consume each other's frame - harmless while only the CLI's
	// own goroutine sent, but the 030 submit listener answers callers
	// concurrently (submit.go). Held across the write AND the wait, which is
	// what makes the reply a caller gets the reply it asked for.
	smu sync.Mutex

	// revokeMu guards the per-session FIFO queue of TRevoke frames drained off
	// readLoop (revoke.go), keeping the websocket reader free for keepalive pongs.
	revokeMu    sync.Mutex
	revokeQueue []wire.Frame
	revokeBusy  bool
}

// Dial connects, answers the hub's challenge and waits for welcome. For
// role=box it then syncs pins BEFORE reading further frames, so the queued
// recv frames the hub pushes right after welcome verify against fresh pins.
func (c *Client) Dial(ctx context.Context, role string) (*Session, error) {
	return c.dial(ctx, role, dialRetries)
}

// dial is Dial with the single-shot retry budget for a busy upgrade answer.
func (c *Client) dial(ctx context.Context, role string, retries int) (*Session, error) {
	return c.dialAs(ctx, role, retries, false, websocket.CompressionDisabled)
}

// DialCompressed is Dial for a caller that reads large answers: it offers the
// hub permessage-deflate, so a lane list of every row crosses the link at
// about a quarter of its size (SPL-10312). A hub that does not know the offer
// answers plain frames, as before. Dial makes no offer: most sessions carry
// small frames, and each deflated one costs the hub a flate.Writer.
func (c *Client) DialCompressed(ctx context.Context, role string) (*Session, error) {
	return c.dialAs(ctx, role, dialRetries, false, websocket.CompressionNoContextTakeover)
}

// dialAs is dial; rotating marks a rotation's dial, whose pin sync is bounded
// and never fails it (syncPinsOnDial); comp is the compression it offers.
func (c *Client) dialAs(ctx context.Context, role string, retries int, rotating bool, comp websocket.CompressionMode) (*Session, error) {
	box, priv, err := c.box()
	if err != nil {
		return nil, err
	}
	wsURL, err := c.endpoint("/v1/ws")
	if err != nil {
		return nil, err
	}
	wsURL = "ws" + strings.TrimPrefix(wsURL, "http")
	var host *wire.BoxHost
	if role == wire.RoleBox && c.Host != nil {
		host = c.Host(ctx) // before the dial: the hub times the hello from its challenge
	}
	dctx, cancel := context.WithTimeout(ctx, c.timeout())
	defer cancel()
	conn, err := c.dialWS(dctx, wsURL, retries, comp)
	if err != nil {
		return nil, err
	}
	limit := int64(maxFrameBytes)
	if comp != websocket.CompressionDisabled {
		limit = maxCompressedFrameBytes
	}
	conn.SetReadLimit(limit)
	wel, err := c.handshake(dctx, conn, role, box, priv, host)
	if err != nil {
		conn.CloseNow() //nolint:errcheck
		c.forgetTicket(err)
		return nil, err
	}
	welcomed := time.Now()
	c.keepTicket(box, wel.UnlockTicket)
	s := &Session{
		c: c, conn: conn, box: box, priv: priv, role: role, hubFeatures: wel.Features,
		token: wel.UploadToken, replies: make(chan wire.Frame, 64), queueEnd: make(chan int, 1),
		done: make(chan struct{}), dialCtx: ctx, welcomed: welcomed,
	}
	s.ctx, s.cancel = context.WithCancel(context.Background())
	// A stamp that fails to parse leaves the zero time: uploadToken then
	// treats the token as expired and asks the hub for a fresh one.
	s.tokenExp, _ = time.Parse(time.RFC3339, wel.UploadTokenExpiresAt)
	c.saveRoster(wel.Roster)
	if role == wire.RoleBox {
		if err := s.syncPinsOnDial(ctx, rotating); err != nil {
			s.cancel()
			conn.CloseNow() //nolint:errcheck
			return nil, err
		}
	}
	go s.readLoop()
	if role == wire.RoleBox {
		go s.keepalive()
	}
	return s, nil
}

// maxFrameBytes caps one frame read from the hub socket; maxCompressedFrameBytes
// caps a compressed list session (DialCompressed, SPL-10312).
const (
	maxFrameBytes           = 1 << 20
	maxCompressedFrameBytes = 8 << 20
)

// ErrFrameTooLarge is a hub answer larger than maxFrameBytes: the client
// cut the read and closed the socket. The hub answered, so it is no outage
// and not ErrUnreachable (SPL-9286: a lane list of every row, ~1.18 MB, read
// "hub unreachable: socket closed" and raised the hub-down alert).
var ErrFrameTooLarge = errors.New("hub answer over the frame limit")

// closedErr is why a request ended on a closed socket: ErrFrameTooLarge
// when the read loop cut a frame over the limit, else ErrUnreachable.
func (s *Session) closedErr() error {
	s.mu.Lock()
	err := s.closeErr
	s.mu.Unlock()
	if errors.Is(err, websocket.ErrMessageTooBig) {
		return fmt.Errorf("%w (%d bytes): ask for less, or in pages", ErrFrameTooLarge, maxFrameBytes)
	}
	return fmt.Errorf("%w: socket closed", ErrUnreachable)
}

// handshake reads the challenge, answers it with a signed hello and answers
// the welcome frame. A hub refusal (close code >= 4000) is a *HubError.
func (c *Client) handshake(ctx context.Context, conn *websocket.Conn, role, box string, priv ed25519.PrivateKey, host *wire.BoxHost) (wire.Frame, error) {
	var ch wire.Frame
	if err := wsjson.Read(ctx, conn, &ch); err != nil {
		return wire.Frame{}, fmt.Errorf("%w: no challenge: %w", ErrUnreachable, err)
	}
	if ch.Type != wire.TChallenge {
		return wire.Frame{}, fmt.Errorf("%w: expected challenge, got %q", ErrUnreachable, ch.Type)
	}
	hello, err := c.hello(role, box, priv, ch.Nonce, host)
	if err != nil {
		return wire.Frame{}, err
	}
	if err := wsjson.Write(ctx, conn, hello); err != nil {
		return wire.Frame{}, fmt.Errorf("%w: %w", ErrUnreachable, err)
	}
	var wel wire.Frame
	if err := wsjson.Read(ctx, conn, &wel); err != nil {
		var ce websocket.CloseError
		if errors.As(err, &ce) && ce.Code >= 4000 {
			return wire.Frame{}, &HubError{Token: ce.Reason, Status: int(ce.Code)}
		}
		return wire.Frame{}, fmt.Errorf("%w: %w", ErrUnreachable, err)
	}
	if wel.Type != wire.TWelcome {
		return wire.Frame{}, fmt.Errorf("%w: expected welcome, got %q", ErrUnreachable, wel.Type)
	}
	return wel, nil
}

// hello is the signed answer to the challenge nonce. A box also announces
// its features, agents, channels and host.
func (c *Client) hello(role, box string, priv ed25519.PrivateKey, nonce string, host *wire.BoxHost) (wire.Frame, error) {
	ts := c.now().UTC().Format(time.RFC3339)
	payload, _ := wire.HelloPayload(box, nonce, ts)
	hello := wire.Frame{Type: wire.THello, BoxID: box, TS: ts, Nonce: nonce, Role: role, Sig: sign.Sign(priv, payload),
		MsgVersions: msg.Supported}
	if role != wire.RoleBox {
		return hello, nil
	}
	// SPL-987 backfill.go, SPL-997 fallback.go, spec 059 S2 commit (readLoop),
	// spec 033 K.4.3 kinds13 (this binary's msg.Validate takes the 13 kinds),
	// spec 071 7.6.1 box_sample (box_sample_frame.go) and 8.4.1 box_live_v2
	// (box_sample_v2.go), spec 053 S1 live_ack (live_ack.go: shown acks from
	// the agent hook, SPL-6517)
	hello.Features = []string{wire.FeatureBackfill, wire.FeatureFallback, wire.FeatureCommit, wire.FeatureKinds13,
		wire.FeatureBoxSample, wire.FeatureBoxLiveV2, wire.FeatureLiveAck}
	// spec 195 4.3 (D4): announce revoke capability so the hub sends TRevoke frames.
	hello.Caps = []string{wire.CapRevoke}
	if c.SigninRelay != nil { // spec 181 B11: only a box that runs the relay is asked
		hello.Features = append(hello.Features, wire.FeatureSigninRelay)
	}
	agents, run, err := c.rosterAgents() // t1 bc1a43e1 fix B: not a dead one
	if err != nil {
		return wire.Frame{}, err
	}
	hello.Agents = agents
	hello.Channels = c.Cfg.ChannelList()
	hello.Host = host
	hello.AgentRun = run
	if c.sealed(box) {
		c.addUnlock(&hello)
	}
	return hello, nil
}

// syncPinsOnDial syncs pins BEFORE the read loop starts, so the queued recv
// frames verify against fresh pins. A pin_conflict only warns: a stale pin
// for some other box used to fail this hello, and the daemon retried the
// same conflict forever. Measured on the dev desk 2026-09-23: box-e2e-a
// differed, so for 90 minutes no human message reached a desk agent and no
// reply could be flushed.
//
// On a rotation's dial (SPL-6514) the hub has already superseded the old
// session when this runs, so a pin sync that fails or stalls must not cost
// the link: it gets the ready timeout, and any failure only logs. The pins
// on disk were synced by the old session; the next refresh syncs them again.
func (s *Session) syncPinsOnDial(ctx context.Context, rotating bool) error {
	if rotating {
		pctx, cancel := context.WithTimeout(ctx, s.c.timeout())
		defer cancel()
		if err := s.SyncPins(pctx); err != nil {
			s.c.Log.Info().Err(err).Msg("pin sync on a rotation dial failed; the pins on disk stay, the next refresh syncs them")
		}
		return nil
	}
	err := s.SyncPins(ctx)
	var he *HubError
	if err != nil && errors.As(err, &he) && he.Token == "pin_conflict" {
		s.c.Log.Warn().Err(err).Msg("pin sync left a local pin unchanged; this box stays connected")
		return nil
	}
	if s.role == wire.RoleBox && s.c.rotates() && orphaned(err) {
		// SPL-6514: during a hub roll the pin REST lands on the other live
		// revision; the pins on disk stay, the next refresh syncs them.
		s.c.Log.Info().Err(err).Msg("pin sync refused by another hub revision; this box stays connected")
		return nil
	}
	return err
}

// orphaned reports a REST refusal that proves this session's socket is held by
// a hub process that no longer serves the tenant: the upload token the socket
// was given is unknown to the process answering REST. Only a hub redeploy (or
// restart) makes that happen while the socket still pongs.
func orphaned(err error) bool {
	var he *HubError
	return errors.As(err, &he) && he.Status == http.StatusUnauthorized && he.Token == "door"
}

// Probe makes one token-authenticated REST call (GET /v1/pins?probe=1: 204,
// no list read, SPL-1105; a hub before it answers the list, discarded). A
// nil error means the process answering REST knows this session's token.
func (s *Session) Probe(ctx context.Context) error {
	return s.rest(ctx, http.MethodGet, "/v1/pins?probe=1", nil, io.Discard)
}

// defaultSessionProbe bounds how long a redeploy can strand a box: the probe
// period plus one redial.
const defaultSessionProbe = 30 * time.Second

// defaultKeepAlive / defaultKeepAliveTimeout: often enough that a dead socket
// costs a box well under a minute of silence, rarely enough to be free.
const (
	defaultKeepAlive        = 30 * time.Second
	defaultKeepAliveTimeout = 10 * time.Second
)

// keepalive pings the hub until the session ends. A ping that is not ponged in
// time means the socket is dead however healthy it looks, so the conn is closed
// without a handshake - the read loop then fails, hold returns, and Run redials
// with its usual backoff. It can only ever END a session, never fail a message.
func (s *Session) keepalive() {
	every, wait := s.c.KeepAlive, s.c.KeepAliveTimeout
	if every == 0 {
		every = defaultKeepAlive
	}
	if every < 0 {
		return
	}
	if wait <= 0 {
		wait = defaultKeepAliveTimeout
	}
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		select {
		case <-s.done:
			return
		case <-t.C:
			// The session ctx, not Background: a ping in flight when Close
			// or the read loop ends the session stops at once.
			ctx, cancel := context.WithTimeout(s.ctx, wait)
			err := s.conn.Ping(ctx)
			cancel()
			if err != nil {
				if s.ctx.Err() != nil {
					return // the session was ended elsewhere; that path closes the socket
				}
				select {
				case <-s.done: // already ending; not our call to report
				default:
					s.c.Log.Warn().Err(err).Dur("after", wait).
						Msg("hub socket did not answer a ping; closing it so the session reconnects")
				}
				// CloseNow BEFORE cancel: the cancel wakes hold, whose
				// deferred Close would otherwise reach the conn first and
				// park in the close handshake for up to 5 s waiting on the
				// silent hub - CloseNow then only waits behind it.
				s.conn.CloseNow() //nolint:errcheck
				s.cancel()
				if f := s.c.keepaliveLost; f != nil {
					f(s)
				}
				return
			}
		}
	}
}

func (s *Session) readLoop() {
	defer s.cancel() // runs after close(done): hold reads closeErr first
	defer close(s.done)
	for {
		var f wire.Frame
		// Background on purpose: closing the socket (keepalive's CloseNow,
		// Close's normal closure) is what ends this read. A cancelled s.ctx
		// must not abort a frame half-read while the hub is still talking.
		if err := wsjson.Read(context.Background(), s.conn, &f); err != nil {
			s.mu.Lock()
			s.closeErr = err
			s.mu.Unlock()
			return
		}
		if wire.IsAnnounceRefusal(f) {
			s.announceRefused(f)
			continue
		}
		switch f.Type {
		case wire.TRecv:
			var err error
			switch {
			case f.Backfill != "":
				err = s.receiveBackfill(s.ctx, f.Env, f.Agents, f.Backfill)
			case f.Fallback != "":
				err = s.receiveFallback(s.ctx, f.Env, f.Agents, f.Fallback)
			default:
				err = s.receive(s.ctx, f.Env, f.Agents)
				s.commit(f.Env, err)
			}
			if err != nil {
				s.c.Log.Warn().Err(err).Msg("recv frame refused")
				s.mu.Lock()
				s.recvErrs = append(s.recvErrs, err)
				s.mu.Unlock()
			}
		case wire.TBackfillEnd:
			s.backfillEnd(f)
		case wire.TRoster:
			s.c.saveRoster(f.Roster)
		case wire.TBoxSample:
			s.boxSampleFrame(f)
		case wire.TSigninRelay:
			s.signinRelayFrame(f)
		case wire.TRevoke:
			s.revokeFrame(f)
		case wire.TQueueEnd:
			select {
			case s.queueEnd <- f.Count:
			default:
			}
		default:
			select {
			case s.replies <- f:
			case <-time.After(s.c.timeout()):
			}
		}
	}
}

// Close ends the session normally, with the close handshake: up to 5 s to
// write the close frame and 5 s for the hub's (coder/websocket close.go).
// When the caller's context is already cancelled nobody waits for that, so
// the socket is closed at once: a `timeout 4 spool lane` on a stalled link
// took 9 s to exit instead of 4, n=6 (SPL-4631).
func (s *Session) Close() {
	s.cancel()
	if s.dialCtx != nil && s.dialCtx.Err() != nil {
		s.conn.CloseNow() //nolint:errcheck
		return
	}
	s.conn.Close(websocket.StatusNormalClosure, "") //nolint:errcheck
}

// Done is closed when the socket ends; CloseCode then reports why.
func (s *Session) Done() <-chan struct{} { return s.done }

// CloseCode is the close status of an ended socket (-1 if none).
func (s *Session) CloseCode() websocket.StatusCode {
	s.mu.Lock()
	defer s.mu.Unlock()
	return websocket.CloseStatus(s.closeErr)
}

// RecvErrors returns the recv frames refused so far (e.g. an unsynced sender pin).
func (s *Session) RecvErrors() []error {
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([]error(nil), s.recvErrs...)
}

// announceRefused logs the hub's refusal of an announce and keeps it. An
// announce is fire and forget, so its refusal answers no request: an older
// hub wrote it as an error frame with no msg_id, which a send in flight took
// as its own answer and reported a post the hub had stored as refused
// (SPL-5735).
func (s *Session) announceRefused(f wire.Frame) {
	err := &HubError{Token: f.Error, Status: f.Status, Detail: f.Detail}
	s.c.Log.Warn().Err(err).Str("box", s.box).Msg("announce refused: roster not updated on the hub")
	s.mu.Lock()
	s.annErrs = append(s.annErrs, err)
	s.mu.Unlock()
}

// AnnounceRefusals returns the hub's announce refusals so far (SPL-5735).
func (s *Session) AnnounceRefusals() []error {
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([]error(nil), s.annErrs...)
}

// Delivered counts recv frames written into local inboxes.
func (s *Session) Delivered() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.delivered
}

// WaitQueueEnd waits for the hub's queue_end after a role=box welcome.
func (s *Session) WaitQueueEnd(ctx context.Context) (int, error) {
	select {
	case n := <-s.queueEnd:
		return n, nil
	case <-s.done:
		return 0, fmt.Errorf("%w: socket closed before queue_end", ErrUnreachable)
	case <-ctx.Done():
		return 0, ctx.Err()
	case <-time.After(s.c.timeout()):
		return 0, fmt.Errorf("%w: no queue_end", ErrUnreachable)
	}
}

func (s *Session) request(ctx context.Context, f wire.Frame, want string, match func(wire.Frame) bool) (wire.Frame, error) {
	s.smu.Lock()
	defer s.smu.Unlock()
	wctx, cancel := context.WithTimeout(ctx, s.c.timeout())
	defer cancel()
	if err := wsjson.Write(wctx, s.conn, f); err != nil {
		return wire.Frame{}, fmt.Errorf("%w: %w", ErrUnreachable, err)
	}
	return s.await(wctx, want, match)
}

// await is the next answer of a request already written: the first frame of
// type want that match accepts, or its refusal as a *HubError.
func (s *Session) await(wctx context.Context, want string, match func(wire.Frame) bool) (wire.Frame, error) {
	for {
		r, err := s.nextReply(wctx, want)
		if err != nil {
			return wire.Frame{}, err
		}
		if r.Type == wire.TError && (match == nil || match(r)) {
			return r, &HubError{Token: r.Error, Status: r.Status, Detail: r.Detail, MsgID: r.MsgID}
		}
		if r.Type == want && (match == nil || match(r)) {
			return r, nil
		}
	}
}

// nextReply is the next frame the read loop queued. A queued frame goes before
// the socket's end and before wctx's: the hub may write its last frames and
// close at once, and a select over ready channels picks any of them, which
// lost a reply that had arrived (SPL-9765). The read loop queues a frame
// before it closes done, so an empty queue after done stays empty.
func (s *Session) nextReply(wctx context.Context, want string) (wire.Frame, error) {
	var ended error
	select {
	case r := <-s.replies:
		return r, nil
	case <-s.done:
		ended = s.closedErr()
	case <-wctx.Done():
		ended = fmt.Errorf("%w: no %s reply", ErrUnreachable, want)
	}
	select {
	case r := <-s.replies:
		return r, nil
	default:
		return wire.Frame{}, ended
	}
}

// Send sends one signed envelope and returns the hub's sent frame.
func (s *Session) Send(ctx context.Context, env *wire.Envelope) (wire.Frame, error) {
	return s.SendTyped(ctx, env, "")
}

// SendTyped is Send with a typed_by claim on the frame (specs/036 FR-009),
// outside the signed envelope; "" sends the plain frame.
func (s *Session) SendTyped(ctx context.Context, env *wire.Envelope, typedBy string) (wire.Frame, error) {
	return s.SendClaims(ctx, env, Claims{TypedBy: typedBy})
}

// Claims are a send frame's fields outside the signed envelope: a box decodes
// the inner msg strictly, so a claim an older box would refuse rides the
// frame instead. A zero Claims sends the plain frame.
type Claims struct {
	// TypedBy is the HUM-* who typed the line at the terminal (specs/036 FR-009).
	TypedBy string
	// RefTaskID is the channel topic a DM is about (spec 067 3.3,
	// `spool send --ref`). The hub keeps it only when the sender may read
	// the topic, and never sets it on msg.Message (internal/hub/dm_ref.go).
	RefTaskID string
	// ReplyTo is the msg_id this post replies to (spec 182 v0.19 section 11,
	// `spool send --reply-to`). Rides outside the signed envelope like RefTaskID.
	ReplyTo string
	// Origin is the discussion (topic uuid) or issue (key) a new topic is
	// started from (spec 150 3.3.3, `spool send --origin`): the topic takes
	// its priority. Rides outside the signed envelope like RefTaskID.
	Origin string
	// TurnID is the turn this post closes, the msg_id of the delivered
	// message it answers, and Usage the model's own usage record of that
	// turn (specs/121 section 7, internal/spool/usage_report.go). A turn
	// without Usage is metered as "unmetered" by the hub.
	TurnID string
	Usage  *wire.UsageReport
	// Rerouted is the workspace that refused this post as moved (spec 169
	// T7b); set, a second topic_moved stops here. Box-local, never on the frame.
	Rerouted string
}

// SendClaims is Send with cl on the frame.
func (s *Session) SendClaims(ctx context.Context, env *wire.Envelope, cl Claims) (wire.Frame, error) {
	return s.sendFrame(ctx, env, wire.Frame{TypedBy: cl.TypedBy, RefTaskID: cl.RefTaskID, ReplyTo: cl.ReplyTo, Origin: cl.Origin, TurnID: cl.TurnID, Usage: cl.Usage})
}

// SendAnswer is Send for a post that answers msg answers (spec 068 4.2),
// from the seat that holds it on gen; a second answer is a 409 HubError.
func (s *Session) SendAnswer(ctx context.Context, env *wire.Envelope, answers string, gen int64) (wire.Frame, error) {
	return s.sendFrame(ctx, env, wire.Frame{Answers: answers, IfGen: gen})
}

// sendFrame sends env on a send frame carrying extra's typed_by /
// ref_task_id / answers / turn_id / usage / record_only.
func (s *Session) sendFrame(ctx context.Context, env *wire.Envelope, extra wire.Frame) (wire.Frame, error) {
	raw, err := env.Marshal()
	if err != nil {
		return wire.Frame{}, err
	}
	m, err := env.Inner()
	if err != nil {
		return wire.Frame{}, err
	}
	id := m.MsgID
	send := func() (wire.Frame, error) {
		return s.request(ctx, wire.Frame{Type: wire.TSend, Env: raw, TypedBy: extra.TypedBy, RefTaskID: extra.RefTaskID, ReplyTo: extra.ReplyTo, Origin: extra.Origin, Answers: extra.Answers, IfGen: extra.IfGen,
			TurnID: extra.TurnID, Usage: extra.Usage, RecordOnly: extra.RecordOnly}, wire.TSent,
			func(r wire.Frame) bool { return r.MsgID == id || (r.Type == wire.TError && r.MsgID == "") })
	}
	f, err := send()
	if s.fromNotYetAnnounced(err, m.From) {
		// A new agent's first line beat the 10 s announce scan: announce
		// the dir scan (it holds m.From: the outbox was written first) and
		// resend once. The hub reads the two frames in order. A dead one
		// that sends lives again (t1 bc1a43e1 fix B).
		s.c.revive(m.From)
		if aerr := s.Announce(ctx); aerr == nil {
			f, err = send()
		}
	}
	return f, err
}

// fromNotYetAnnounced reports whether err is the hub's from_not_announced for
// an agent THIS box hosts, on a session that may announce (role=box).
func (s *Session) fromNotYetAnnounced(err error, from string) bool {
	var he *HubError
	if s.role != wire.RoleBox || !errors.As(err, &he) || he.Token != wire.TokenFromNotAnnounced {
		return false
	}
	local, serr := s.c.scanAgents()
	return serr == nil && slices.Contains(local, from)
}

// RSPCount asks the hub how many of a task's messages an RSP-* responder
// sent, from any box (c-082): the cross-machine half of the responder's "at
// most one Seen per topic". An error when the hub cannot answer, including an
// older hub whose tail_end does not echo rsp_count - never a guessed 0.
func (s *Session) RSPCount(ctx context.Context, taskID string) (int, error) {
	return s.tailCount(ctx, wire.Frame{Type: wire.TTail, TaskID: taskID, RSPCount: true}, "rsp_count",
		func(r wire.Frame) bool { return r.RSPCount })
}

// AgentCount asks the hub how many of a task's messages an agent (not a
// HUM-* person, not a responder) sent, from any box (SPL-4444): the desk's
// first-reply lease gate reads it when its own box's tail holds no agent
// post. An error when the hub cannot answer, including an older hub whose
// tail_end does not echo agent_count - never a guessed 0.
func (s *Session) AgentCount(ctx context.Context, taskID string) (int, error) {
	return s.tailCount(ctx, wire.Frame{Type: wire.TTail, TaskID: taskID, AgentCount: true}, "agent_count",
		func(r wire.Frame) bool { return r.AgentCount })
}

// tailCount sends a count-only tail frame f and waits for the tail_end that
// echoes it (echoed); name is the count in the errors.
func (s *Session) tailCount(ctx context.Context, f wire.Frame, name string, echoed func(wire.Frame) bool) (int, error) {
	wctx, cancel := context.WithTimeout(ctx, s.c.timeout())
	err := wsjson.Write(wctx, s.conn, f)
	cancel()
	if err != nil {
		return 0, fmt.Errorf("%w: %w", ErrUnreachable, err)
	}
	timeout := time.After(s.c.timeout())
	for {
		select {
		case r := <-s.replies:
			switch r.Type {
			case wire.TTailMsg:
				return 0, errors.New("the hub streamed the tail: it does not answer " + name)
			case wire.TTailEnd:
				if !echoed(r) {
					return 0, errors.New("the hub does not answer " + name)
				}
				return r.Count, nil
			case wire.TError:
				return 0, &HubError{Token: r.Error, Status: r.Status, Detail: r.Detail}
			}
		case <-s.done:
			// A caller that cancelled sees its own ctx error: cancelling a
			// write ctx closes the socket (coder/websocket), and the hub can
			// hold the frame before that write returns, so the cancel can
			// end the session too and both arms are ready at once.
			if err := ctx.Err(); err != nil {
				return 0, err
			}
			return 0, s.closedErr()
		case <-ctx.Done():
			return 0, ctx.Err()
		case <-timeout:
			return 0, fmt.Errorf("%w: no tail_end", ErrUnreachable)
		}
	}
}

// Tail streams a task's stored envelopes to fn, oldest first; with follow it
// keeps streaming live ones until ctx ends.
func (s *Session) Tail(ctx context.Context, taskID string, follow bool, fn func(*wire.Envelope)) (int, error) {
	wctx, cancel := context.WithTimeout(ctx, s.c.timeout())
	err := wsjson.Write(wctx, s.conn, wire.Frame{Type: wire.TTail, TaskID: taskID, Follow: follow})
	cancel()
	if err != nil {
		return 0, fmt.Errorf("%w: %w", ErrUnreachable, err)
	}
	n := 0
	ended := false
	for {
		var timeout <-chan time.Time
		if !ended {
			timeout = time.After(s.c.timeout())
		}
		select {
		case r := <-s.replies:
			switch r.Type {
			case wire.TTailMsg:
				if e, err := wire.ParseEnvelope(r.Env); err == nil {
					fn(e)
					n++
				}
			case wire.TTailEnd:
				ended = true
				if !follow {
					return n, nil
				}
			case wire.TError:
				return n, &HubError{Token: r.Error, Status: r.Status, Detail: r.Detail}
			}
		case <-s.done:
			return n, s.closedErr()
		case <-ctx.Done():
			if follow && ended {
				return n, nil
			}
			return n, ctx.Err()
		case <-timeout:
			return n, fmt.Errorf("%w: no tail_end", ErrUnreachable)
		}
	}
}

// Announce re-sends this box's agent roster (role=box).
func (s *Session) Announce(ctx context.Context) error {
	agents, run, err := s.c.rosterAgents() // t1 bc1a43e1 fix B: not a dead one
	if err != nil {
		return err
	}
	s.smu.Lock()
	defer s.smu.Unlock()
	wctx, cancel := context.WithTimeout(ctx, s.c.timeout())
	defer cancel()
	return wsjson.Write(wctx, s.conn, wire.Frame{Type: wire.TAnnounce, Agents: agents, Channels: s.c.Cfg.ChannelList(),
		AgentRun: run})
}

// uploadToken returns a live upload token, asking the hub for a fresh one
// when the welcome token is about to expire.
func (s *Session) uploadToken(ctx context.Context) (string, error) {
	s.mu.Lock()
	tok, exp := s.token, s.tokenExp
	s.mu.Unlock()
	if tok != "" && s.c.now().Add(30*time.Second).Before(exp) {
		return tok, nil
	}
	r, err := s.request(ctx, wire.Frame{Type: wire.TToken}, wire.TToken, nil)
	if err != nil {
		return "", err
	}
	s.mu.Lock()
	s.token = r.UploadToken
	// A bad stamp leaves the zero time, so the next call refreshes again.
	s.tokenExp, _ = time.Parse(time.RFC3339, r.UploadTokenExpiresAt)
	s.mu.Unlock()
	return r.UploadToken, nil
}

// ---- recv --------------------------------------------------------------------

// wuiBox is the hub-held browser signer (specs/014): its tenant-root-signed
// pin verifies like any box, but its role is restricted to kind task|note.
const wuiBox = "box-wui"

// receive verifies one recv frame against the LOCALLY synced pin of from_box
// and writes the inner v:1 into the recipient's inbox. A missing pin or bad
// sig refuses the frame (exit 78 class) and writes nothing.
//
// A frame whose to_box is another box is accepted only as a channel delivery
// (specs/003 channels-v1 §4.5): the envelope carries a signed channel and the
// hub lists the addressed agents; one inbox copy is written per listed agent
// this box hosts.
//
// A channel frame addressed to THIS box carries that list too, and the copies
// are written as well as msg.to's (owner rule 2026-09-22: every member of the
// channel receives the post). Before it, a browser "@CLE-66 do X" in a channel
// reached CLE-66 and nobody else on its box, however many members sat there.
func (s *Session) receive(ctx context.Context, raw []byte, agents []string) error {
	e, err := wire.ParseEnvelope(raw)
	if err != nil {
		return err
	}
	var targets []string
	own := e.ToBox == s.box
	if !own && (e.Channel == "" || len(agents) == 0) {
		return fmt.Errorf("frame for to_box %q arrived at box %q", e.ToBox, s.box)
	}
	if e.Channel != "" && len(agents) > 0 {
		if targets, err = s.hosted(agents); err != nil {
			return err
		}
		if !own && len(targets) == 0 {
			return fmt.Errorf("channel frame for agents %v hosts none of them at box %q", agents, s.box)
		}
	}
	m, err := s.open(e)
	if err != nil {
		return err
	}
	// The first instant this box can name the message. Everything
	// before it - the hub's work and two network legs - is measured from the
	// sender's clock instead; everything after it is this clock's to subtract.
	trace.Mark(trace.Event{Stage: trace.StageWSRecv, MsgID: m.MsgID, To: m.To})
	if err := checkWUIKind(e, m); err != nil {
		return err
	}
	// The relayed sender's own <ID>@<box> (gaps 1-3 of HOWTO-satellite-work
	// §4), bound to the box whose pin signed the envelope.
	m = spool.WithFromAgent(m, e.FromBox)
	s.fetchBlobs(ctx, m)
	// SPL-6700: a channel frame that names m.To among its agents and found it
	// not hosted here writes no copy for it either; the own leg used to mint
	// <root>/<m.To>/ for a retired id the hub still listed (a move notice).
	if own && !slices.Contains(targets, m.To) && (e.Channel == "" || !slices.Contains(agents, m.To)) {
		targets = append(targets, m.To)
	}
	for _, id := range targets {
		wrote, err := spool.New(s.c.Cfg).FromBox(e.FromBox).DeliverTo(m, id)
		if err != nil {
			return fmt.Errorf("%w: %w", errInboxWrite, err)
		}
		if wrote {
			s.mu.Lock()
			s.delivered++
			s.mu.Unlock()
		}
	}
	return nil
}

// hosted is the subset of agents this box hosts, in the frame's order.
func (s *Session) hosted(agents []string) ([]string, error) {
	local, err := s.c.scanAgents()
	if err != nil {
		return nil, err
	}
	var out []string
	for _, a := range agents {
		if slices.Contains(local, a) {
			out = append(out, a)
		}
	}
	return out, nil
}

// open verifies e against its sender box's pin and returns the message it
// carries.
func (s *Session) open(e *wire.Envelope) (*msg.Message, error) {
	pub, err := sign.LoadPin(s.c.Cfg.PinsDir, e.FromBox)
	if err != nil {
		return nil, fmt.Errorf("sender box %s: %w", e.FromBox, err)
	}
	if err := e.Verify(pub); err != nil {
		return nil, fmt.Errorf("envelope from %s: %w", e.FromBox, err)
	}
	return e.Inner()
}

// checkWUIKind: the WUI box may only send a task or a note (what a person
// types); anything else from it is refused as a verification failure.
func checkWUIKind(e *wire.Envelope, m *msg.Message) error {
	if e.FromBox == wuiBox && m.Kind != "task" && m.Kind != "note" {
		return fmt.Errorf("envelope from %s with kind %q: %w", wuiBox, m.Kind, sign.ErrVerify)
	}
	return nil
}

// fetchBlobs pulls m's blob attachments into this box's file store; a failed
// fetch is logged and the message is delivered anyway.
func (s *Session) fetchBlobs(ctx context.Context, m *msg.Message) {
	for _, a := range m.Files {
		if a.Mode == "blob" {
			if err := s.fetchFile(ctx, a.FileID); err != nil {
				s.c.Log.Warn().Err(err).Str("file_id", a.FileID).Msg("attachment not fetched")
			}
		}
	}
}

// ---- REST: pins and files ------------------------------------------------------

func (s *Session) rest(ctx context.Context, method, path string, body io.Reader, out any) error {
	u, err := s.c.endpoint(path)
	if err != nil {
		return err
	}
	ctx, cancel := s.c.RESTContext(ctx)
	defer cancel()
	tok, err := s.uploadToken(ctx)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, method, u, body)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+tok)
	if t := s.c.Cfg.TenantID(); t != "" {
		req.Header.Set(TenantHeader, t)
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/octet-stream")
	}
	resp, err := s.c.http().Do(req)
	if err != nil {
		return fmt.Errorf("%w: %w", ErrUnreachable, err)
	}
	defer func() {
		// read to the end so an HTTP/1.1 connection goes back to the pool
		io.Copy(io.Discard, io.LimitReader(resp.Body, 64<<10)) //nolint:errcheck
		resp.Body.Close()
	}()
	if resp.StatusCode >= 300 {
		var eb wire.ErrorBody
		json.NewDecoder(io.LimitReader(resp.Body, 8<<10)).Decode(&eb) //nolint:errcheck
		if resp.StatusCode >= 500 {
			return fmt.Errorf("%w: %s %s -> %d %s", ErrUnreachable, method, path, resp.StatusCode, eb.Error)
		}
		return &HubError{Token: eb.Error, Status: resp.StatusCode, Detail: eb.Detail}
	}
	if w, ok := out.(io.Writer); ok {
		_, err = io.Copy(w, resp.Body)
		return err
	}
	if out != nil {
		return json.NewDecoder(resp.Body).Decode(out)
	}
	return nil
}

// SyncPins installs the tenant's box pubkeys as $SPOOL_ROOT/pins/box-<id>.pub
// (authorized_keys refresh, trust-modes §4). A local pin that differs from the
// hub is not overwritten: pin_conflict, exit 78 on spool hub-sync (004 T008).
// The loop does not stop at the first conflict, so every other pin is still
// installed. Dial keeps the session up; the returned error is for the CLI.
func (s *Session) SyncPins(ctx context.Context) error {
	var list wire.PinList
	if err := s.rest(ctx, http.MethodGet, "/v1/pins", nil, &list); err != nil {
		return err
	}
	var conflict *HubError
	for _, p := range list.Pins {
		if !msg.ValidBoxID(p.BoxID) {
			continue
		}
		err := s.installPin(p.BoxID, p.PubKey)
		if err == nil {
			continue
		}
		var he *HubError
		if errors.As(err, &he) && he.Token == "pin_conflict" {
			if conflict == nil {
				conflict = he
			}
			continue
		}
		return err
	}
	if conflict != nil {
		s.pinConflict = conflict
		return conflict
	}
	return nil
}

// installPin writes a missing pin. Same key is a no-op. Different key refuses
// without clobbering the local file.
func (s *Session) installPin(boxID, pubB64 string) error {
	existing, err := sign.LoadPin(s.c.Cfg.PinsDir, boxID)
	if err == nil {
		if base64.StdEncoding.EncodeToString(existing) != pubB64 {
			return &HubError{Token: "pin_conflict", Status: http.StatusConflict,
				Detail: "local pin for " + boxID + " differs from hub; not clobbering"}
		}
		return nil
	}
	if !errors.Is(err, sign.ErrUnpinned) {
		return err
	}
	return sign.Pin(s.c.Cfg.PinsDir, boxID, pubB64, false)
}

// UploadFile puts the local blob file_id to the hub (POST /v1/files).
func (s *Session) UploadFile(ctx context.Context, fileID string) error {
	f, err := os.Open(filepath.Join(s.c.Cfg.FilesDir(), fileID))
	if err != nil {
		return fmt.Errorf("blob %s is not in the local store: %w", fileID, err)
	}
	defer f.Close()
	var res wire.FileResult
	if err := s.rest(ctx, http.MethodPost, "/v1/files", f, &res); err != nil {
		return err
	}
	if res.FileID != fileID {
		return fmt.Errorf("hub stored %s for local blob %s: %w", res.FileID, fileID, files.ErrHashMismatch)
	}
	return nil
}

// fetchFile downloads file_id into the local blob store unless present,
// re-hashing before it is kept (never a partial file).
func (s *Session) fetchFile(ctx context.Context, fileID string) error {
	dst := filepath.Join(s.c.Cfg.FilesDir(), fileID)
	if _, err := os.Stat(dst); err == nil {
		return nil
	}
	return s.FetchFile(ctx, fileID)
}

// FetchFile always downloads file_id from the hub (GET /v1/files/{id}, the
// file read door) into the local blob store, re-hashing before it is kept.
// A refusal is the hub's 404 not_found, whether the file is absent or not
// this box's to read (spool hub-get-file).
func (s *Session) FetchFile(ctx context.Context, fileID string) error {
	if err := os.MkdirAll(s.c.Cfg.FilesDir(), 0o775); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(s.c.Cfg.FilesDir(), ".fetch-*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	err = s.rest(ctx, http.MethodGet, "/v1/files/"+url.PathEscape(fileID), nil, tmp)
	tmp.Close()
	if err != nil {
		return err
	}
	a, err := files.PutFile(s.c.Cfg.FilesDir(), tmp.Name())
	if err != nil {
		return err
	}
	if a.FileID != fileID {
		os.Remove(filepath.Join(s.c.Cfg.FilesDir(), a.FileID))
		return fmt.Errorf("fetched %s: %w", fileID, files.ErrHashMismatch)
	}
	return nil
}

// ---- roster ------------------------------------------------------------------

// scanAgents is the $SPOOL_ROOT/*/ dir scan (trust-modes §4.2): "<ID>" and
// "<ID>@<box>" dirs, each id once (specs/058 6).
func (c *Client) scanAgents() ([]string, error) { return spool.ScanAgents(c.Cfg.SpoolRoot) }

func (c *Client) rosterPath() string { return filepath.Join(c.Cfg.HubDir(), "roster.json") }

func (c *Client) saveRoster(r map[string][]string) {
	if r == nil {
		r = map[string][]string{}
	}
	raw, err := json.Marshal(r)
	if err != nil {
		return
	}
	if err := writeAtomic(c.rosterPath(), raw); err != nil {
		c.Log.Warn().Err(err).Msg("roster cache not written")
	}
}

func (c *Client) loadRoster() map[string][]string {
	r := map[string][]string{}
	raw, err := os.ReadFile(c.rosterPath())
	if err == nil {
		json.Unmarshal(raw, &r) //nolint:errcheck
	}
	return r
}

// ResolveToBox picks to_box for agent to BEFORE signing (OQ-03a): explicit wins;
// else a local inbox dir with no other box announcing to → this box; else the
// single announcing box in the cached tenant roster; ambiguity is refused.
func (c *Client) ResolveToBox(to, explicit string) (string, error) {
	if explicit != "" {
		if !msg.ValidBoxID(explicit) {
			return "", fmt.Errorf("--to-box %q is not a valid box id", explicit)
		}
		return explicit, nil
	}
	own := c.Cfg.BoxID
	var remote []string
	for b, agents := range c.loadRoster() {
		if b == own {
			continue
		}
		for _, a := range agents {
			if a == to {
				remote = append(remote, b)
			}
		}
	}
	sort.Strings(remote)
	fi, err := os.Stat(filepath.Join(c.Cfg.SpoolRoot, to))
	local := err == nil && fi.IsDir()
	switch {
	case local && len(remote) == 0:
		return own, nil
	case !local && len(remote) == 1:
		return remote[0], nil
	case local || len(remote) > 1:
		if local {
			remote = append(remote, own)
		}
		return "", &HubError{Token: "ambiguous_to_box", Status: http.StatusConflict,
			Detail: fmt.Sprintf("%s is on boxes %s; pass --to-box", to, strings.Join(remote, ", "))}
	}
	return "", fmt.Errorf("cannot resolve to_box for %s: no box announces it (run `spool hub-sync`, or pass --to-box)", to)
}

func writeAtomic(path string, data []byte) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o775); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(filepath.Dir(path), ".tmp-*")
	if err != nil {
		return err
	}
	if _, err := tmp.Write(data); err != nil {
		tmp.Close()
		os.Remove(tmp.Name())
		return err
	}
	if err := tmp.Close(); err != nil {
		os.Remove(tmp.Name())
		return err
	}
	return os.Rename(tmp.Name(), path)
}
