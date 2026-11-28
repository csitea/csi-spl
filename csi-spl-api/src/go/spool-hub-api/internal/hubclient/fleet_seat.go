package hubclient

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/sign"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// Fleet seating from the box (spec 158 section 4.3.1, build row T8). Neither
// call uses a session, a member, or a root key. The operator-workspace desk
// key is the one this process already holds (Client.box). Enrol's second
// signature is a key the desk already made (spec 158 section 4.2 item 4 and
// section 4.3.2): the caller passes that private key. This file does not
// generate one.

// FleetWorkspace is one row of GET /v1/fleet/workspaces.
type FleetWorkspace struct {
	Tenant string `json:"tenant"`
	Pinned bool   `json:"pinned"`
}

// FleetWorkspaces lists the workspaces marked for fleet seating. The
// signature is the operator-workspace box key over wire.FleetWorkspacesPayload,
// carried in the three fleet headers.
func (c *Client) FleetWorkspaces(ctx context.Context) ([]FleetWorkspace, error) {
	box, priv, err := c.box()
	if err != nil {
		return nil, err
	}
	ts := msg.Now(c.now())
	payload, err := wire.FleetWorkspacesPayload(box, ts)
	if err != nil {
		return nil, err
	}
	hdr := http.Header{}
	hdr.Set(wire.FleetBoxHeader, box)
	hdr.Set(wire.FleetTSHeader, ts)
	hdr.Set(wire.FleetSigHeader, sign.Sign(priv, payload))
	var out struct {
		Items []FleetWorkspace `json:"items"`
	}
	if err := c.fleetDo(ctx, http.MethodGet, "/v1/fleet/workspaces", nil, hdr, &out); err != nil {
		return nil, err
	}
	return out.Items, nil
}

// FleetEnrol pins the public half of newPriv in tenant as this box. sig_op
// is the operator-workspace box key. sig_new is newPriv. Both cover the same
// wire.FleetEnrolPayload, which names the workspace. 200 and 201 are success.
func (c *Client) FleetEnrol(ctx context.Context, tenant string, newPriv ed25519.PrivateKey) error {
	if !msg.ValidTenantID(tenant) {
		return fmt.Errorf("tenant %q is not a workspace id", tenant)
	}
	if len(newPriv) != ed25519.PrivateKeySize {
		return fmt.Errorf("the new key has the wrong size")
	}
	box, op, err := c.box()
	if err != nil {
		return err
	}
	pubB64 := base64.StdEncoding.EncodeToString(newPriv.Public().(ed25519.PublicKey))
	ts := msg.Now(c.now())
	payload, err := wire.FleetEnrolPayload(tenant, box, pubB64, ts)
	if err != nil {
		return err
	}
	body, err := json.Marshal(wire.FleetEnrolRequest{
		Tenant: tenant, BoxID: box, PubKey: pubB64, TS: ts,
		SigOp: sign.Sign(op, payload), SigNew: sign.Sign(newPriv, payload),
	})
	if err != nil {
		return err
	}
	return c.fleetDo(ctx, http.MethodPost, "/v1/fleet/enrol", body, nil, nil)
}

// fleetDo calls a fleet route with no session bearer. A 4xx is a HubError
// (an empty token becomes the status text). A 5xx or a dial failure wraps
// ErrUnreachable.
func (c *Client) fleetDo(ctx context.Context, method, path string, body []byte, hdr http.Header, out any) error {
	u, err := c.endpoint(path)
	if err != nil {
		return err
	}
	ctx, cancel := c.RESTContext(ctx)
	defer cancel()
	req, err := fleetRequest(ctx, method, u, body, hdr)
	if err != nil {
		return err
	}
	resp, err := c.http().Do(req)
	if err != nil {
		return fmt.Errorf("%w: %w", ErrUnreachable, err)
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 8<<10))
	if err != nil {
		return err
	}
	if resp.StatusCode >= 300 {
		return fleetStatusError(method, path, resp.StatusCode, raw)
	}
	if out == nil || len(raw) == 0 {
		return nil
	}
	return json.Unmarshal(raw, out)
}

func fleetRequest(ctx context.Context, method, u string, body []byte, hdr http.Header) (*http.Request, error) {
	var rdr io.Reader
	if body != nil {
		rdr = bytes.NewReader(body)
	}
	req, err := http.NewRequestWithContext(ctx, method, u, rdr)
	if err != nil {
		return nil, err
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	for k, vs := range hdr {
		req.Header[k] = append([]string(nil), vs...)
	}
	return req, nil
}

func fleetStatusError(method, path string, status int, raw []byte) error {
	var eb wire.ErrorBody
	_ = json.Unmarshal(raw, &eb)
	if eb.Error == "" {
		eb.Error = http.StatusText(status)
	}
	if status >= 500 {
		return fmt.Errorf("%w: %s %s -> %d %s", ErrUnreachable, method, path, status, eb.Error)
	}
	return &HubError{Token: eb.Error, Status: status, Detail: eb.Detail}
}
