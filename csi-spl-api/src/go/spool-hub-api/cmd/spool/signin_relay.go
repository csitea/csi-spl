package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"io"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"time"

	"filippo.io/age"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/keydesk"
	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// The sidecar's sign-in relayer (spec 181 row B11) on a private VM: on
// with SPOOL_SIGNIN_RELAY_CMD, the command line (split on spaces, no
// shell) of the VM's relay action, e.g. `<orc>/run -a do_spl_ws_signin_relay`,
// run as this sidecar's user (the workspace's own OS user). Off (unset, the
// default) the hello carries no signin_relay feature and the hub sends no
// frame.
//
// Per frame it runs the command once with SIGNIN_RELAY_OP, SIGNIN_RELAY_KIND,
// SIGNIN_RELAY_ID and DRY_RUN=0 in its environment. An input frame's sealed
// text is opened here with the desk's X25519 identity (the key the pin's
// recipient names, rdb 0235) and handed to the command on its STDIN only:
// never in its argv or environment (both readable in /proc), never logged.
// The command's last stdout line `SIGNIN_RELAY state=<s> [url=<u>]
// [reason=<r>] [k=v...]` is the report; its stderr is dropped.
//
// Spec 192 row L2 adds the box ops of row L3: out (logout), renew, status
// and copy. A copy frame's Peers (box ids the hub checked are enrolled pins
// of the workspace, R5) reach the command as SIGNIN_RELAY_PEERS, comma
// separated; a peer that is no box id fails the frame (bad_peer). The
// report's non-secret fields are read too: account=acct-<8 hex>,
// peers=<box,...>, and a status answer's signed_in, plan, expires, weekly,
// reset (epoch seconds or "unknown") and relayable.

// signinRelayTimeout bounds one run of the relay command.
const signinRelayTimeout = 90 * time.Second

// signinRelayPrefix starts the command's report line.
const signinRelayPrefix = "SIGNIN_RELAY "

// cmdSigninRelayer is the relayer: the command and the desk identity.
type cmdSigninRelayer struct {
	argv []string
	id   age.Identity
	run  func(ctx context.Context, argv, env []string, stdin io.Reader) ([]byte, error)
}

// startSigninRelay sets c.SigninRelay when SPOOL_SIGNIN_RELAY_CMD is set and
// the desk identity loads; a relayer that cannot start is logged and left
// off, so the hub never sends this box a frame.
func startSigninRelay(cfg *config.Config, c *hubclient.Client) {
	argv := strings.Fields(os.Getenv("SPOOL_SIGNIN_RELAY_CMD"))
	if len(argv) == 0 {
		return
	}
	if err := os.MkdirAll(cfg.HubDir(), 0o700); err != nil {
		c.Log.Error().Err(err).Msg("sign-in relay not started")
		return
	}
	id, err := keydesk.LoadOrCreateIdentity(keydesk.IdentityPath(cfg.HubDir()))
	if err != nil {
		c.Log.Error().Err(err).Msg("sign-in relay not started: no desk identity")
		return
	}
	c.SigninRelay = cmdSigninRelayer{argv: argv, id: id, run: runRelayCmd}
	c.Log.Info().Str("cmd", argv[0]).Msg("sign-in relay on")
}

// runRelayCmd runs argv with env added and stdin, and returns its stdout.
func runRelayCmd(ctx context.Context, argv, env []string, stdin io.Reader) ([]byte, error) {
	cmd := exec.CommandContext(ctx, argv[0], argv[1:]...) // #nosec G204 -- the operator's own SPOOL_SIGNIN_RELAY_CMD
	cmd.Env = append(os.Environ(), env...)
	cmd.Stdin = stdin
	cmd.Stderr = io.Discard
	return cmd.Output()
}

// Run runs one frame: opens an input's sealed text, runs the command,
// reads its report.
func (r cmdSigninRelayer) Run(ctx context.Context, relay string, lane wire.SigninRelayLane) wire.SigninRelayOutLane {
	failed := func(why string) wire.SigninRelayOutLane {
		return wire.SigninRelayOutLane{State: wire.SigninStateFailed, Reason: why}
	}
	var stdin io.Reader = strings.NewReader("")
	env := []string{"SIGNIN_RELAY_OP=" + lane.Op, "SIGNIN_RELAY_KIND=" + lane.Kind, "SIGNIN_RELAY_ID=" + relay, "DRY_RUN=0"}
	switch lane.Op {
	case wire.SigninOpStart, wire.SigninOpEnd, wire.SigninOpLogout, wire.SigninOpRenew, wire.SigninOpStatus:
	case wire.SigninOpCopy:
		if !relayPeersOK(lane.Peers) {
			return failed("bad_peer")
		}
		env = append(env, "SIGNIN_RELAY_PEERS="+strings.Join(lane.Peers, ","))
	case wire.SigninOpInput:
		input, ok := openSigninInput(r.id, relay, lane.Sealed)
		if !ok {
			return failed("seal_mismatch")
		}
		stdin = strings.NewReader(input + "\n")
	default:
		return failed("bad_op")
	}
	ctx, cancel := context.WithTimeout(ctx, signinRelayTimeout)
	defer cancel()
	out, err := r.run(ctx, r.argv, env, stdin)
	rep, ok := parseRelayReport(out)
	if !ok {
		if err != nil {
			return failed("relay_cmd_failed")
		}
		return failed("no_report")
	}
	return rep
}

// openSigninInput opens sealed (base64 age) with id and returns its input
// when it names this relay; false for anything else.
func openSigninInput(id age.Identity, relay, sealed string) (string, bool) {
	raw, err := base64.StdEncoding.DecodeString(sealed)
	if err != nil {
		return "", false
	}
	rd, err := age.Decrypt(bytes.NewReader(raw), id)
	if err != nil {
		return "", false
	}
	pt, err := io.ReadAll(io.LimitReader(rd, 4096))
	if err != nil {
		return "", false
	}
	var p wire.SigninRelaySealed
	dec := json.NewDecoder(bytes.NewReader(pt))
	dec.DisallowUnknownFields()
	if dec.Decode(&p) != nil || p.Relay != relay || p.Input == "" || strings.ContainsAny(p.Input, "\r\n") {
		return "", false
	}
	return p.Input, true
}

// parseRelayReport reads the last `SIGNIN_RELAY k=v ...` line of out.
func parseRelayReport(out []byte) (wire.SigninRelayOutLane, bool) {
	var last string
	sc := bufio.NewScanner(bytes.NewReader(out))
	for sc.Scan() {
		if l := sc.Text(); strings.HasPrefix(l, signinRelayPrefix) {
			last = l
		}
	}
	if last == "" {
		return wire.SigninRelayOutLane{}, false
	}
	var o wire.SigninRelayOutLane
	var st wire.VendorLogin
	for _, kv := range strings.Fields(strings.TrimPrefix(last, signinRelayPrefix)) {
		k, v, _ := strings.Cut(kv, "=")
		switch k {
		case "state":
			o.State = v
		case "url":
			o.URL = v
		case "reason":
			o.Reason = v
		case "account":
			o.Account = known(v)
		case "peers":
			o.Peers = relayPeerList(v)
		default:
			statusField(&st, k, v)
		}
	}
	if o.State == wire.SigninStateStatus {
		st.Account = o.Account
		o.Status = &st
	}
	return o, o.State != ""
}

// statusField reads one k=v of a status line into st; "unknown" is unset.
func statusField(st *wire.VendorLogin, k, v string) {
	v = known(v)
	switch k {
	case "signed_in":
		st.SignedIn = v
	case "plan":
		st.Plan = v
	case "relayable":
		st.Relayable = v
	case "expires":
		st.ExpiresAt = epochRFC(v)
	case "reset":
		st.WeeklyReset = epochRFC(v)
	case "weekly":
		if n, err := strconv.Atoi(v); err == nil && n >= 0 && n <= 100 {
			st.WeeklyPct = &n
		}
	}
}

// known is v, or "" for the box's "unknown".
func known(v string) string {
	if v == "unknown" {
		return ""
	}
	return v
}

// epochRFC is epoch seconds as RFC3339 UTC, "" when it is none.
func epochRFC(v string) string {
	n, err := strconv.ParseInt(v, 10, 64)
	if err != nil || n <= 0 {
		return ""
	}
	return time.Unix(n, 0).UTC().Format(time.RFC3339)
}

// relayPeerList splits a peers=a,b value, keeping only box ids.
func relayPeerList(v string) []string {
	var out []string
	for _, p := range strings.Split(v, ",") {
		if msg.ValidBoxID(p) {
			out = append(out, p)
		}
	}
	return out
}

// relayPeersOK: 1..64 peers, each a box id.
func relayPeersOK(peers []string) bool {
	if len(peers) == 0 || len(peers) > 64 {
		return false
	}
	for _, p := range peers {
		if !msg.ValidBoxID(p) {
			return false
		}
	}
	return true
}
