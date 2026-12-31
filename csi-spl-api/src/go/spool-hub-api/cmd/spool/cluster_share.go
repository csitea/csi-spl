package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"strings"

	"google.golang.org/api/idtoken"
)

// clusterShareUsage: cluster-share (spec 199 5.2, SPL-7152) is one call of the
// operator route /v1/operator/workspaces/{id}/cluster-share per verb. The route
// refuses a box's upload token, so the caller is the env's service account, as
// in csi-spl-orc spl_hub_operator_call; no other account is a fallback.
const clusterShareUsage = `usage: spool cluster-share get|delete --tenant <ws>
       spool cluster-share set --tenant <ws> --file <schedule.json>
operator only: $SPOOL_HUB_OPERATOR_AUDIENCE is the hub's API URL, $GOOGLE_APPLICATION_CREDENTIALS
the env's service account key file. status and check are not there yet.
A window without max_pct is stored with max_pct 0 (no new shared work in it), not 100.
exit codes: 0 done, 1 refused by the hub or no answer, 2 wrong use (nothing sent)`

// operatorIDToken mints the operator's id token for audience; tests replace it.
var operatorIDToken = func(ctx context.Context, audience, keyFile string) (string, error) {
	ts, err := idtoken.NewTokenSource(ctx, audience, idtoken.WithAuthCredentialsFile(idtoken.ServiceAccount, keyFile))
	if err != nil {
		return "", err
	}
	tok, err := ts.Token()
	if err != nil {
		return "", err
	}
	return tok.AccessToken, nil
}

func cmdClusterShare(args []string) int {
	method, tenant, body, err := clusterShareArgs(args)
	hub, key := strings.TrimRight(os.Getenv("SPOOL_HUB_OPERATOR_AUDIENCE"), "/"), os.Getenv("GOOGLE_APPLICATION_CREDENTIALS")
	if err == nil && (hub == "" || key == "") {
		err = errors.New("$SPOOL_HUB_OPERATOR_AUDIENCE and $GOOGLE_APPLICATION_CREDENTIALS must be set")
	}
	if err != nil {
		fmt.Fprintf(os.Stderr, "spool: cluster-share: %v\n%s\n", err, clusterShareUsage)
		return 2
	}
	status, answer, err := clusterShareCall(method, hub, key, tenant, body)
	switch {
	case err != nil:
		return fail(fmt.Errorf("cluster-share: %w", err))
	case status/100 != 2:
		fmt.Fprintf(os.Stderr, "spool: cluster-share: the hub answered %d\n%s\n", status, answer)
		return 1
	case len(answer) == 0: // 204, a delete
		return 0
	}
	return writeStdout(answer, true)
}

// clusterShareArgs reads the command line and the schedule file.
func clusterShareArgs(args []string) (method, tenant string, body []byte, err error) {
	verb := strings.Join(args[:min(1, len(args))], "")
	method = map[string]string{"get": http.MethodGet, "set": http.MethodPut, "delete": http.MethodDelete}[verb]
	if method == "" {
		return "", "", nil, fmt.Errorf("no verb %q here", verb)
	}
	fs := flag.NewFlagSet(verb, flag.ContinueOnError)
	fs.SetOutput(io.Discard) // the caller prints the error and the usage
	fs.StringVar(&tenant, "tenant", "", "")
	file := fs.String("file", "", "")
	if err = fs.Parse(args[1:]); err != nil {
		return "", "", nil, err
	}
	if fs.NArg() > 0 || tenant == "" || (*file != "") != (verb == "set") {
		return "", "", nil, errors.New("--tenant is needed, --file with set only, and no other word")
	}
	if verb == "set" {
		if body, err = os.ReadFile(*file); err == nil && !json.Valid(body) {
			err = fmt.Errorf("%s is empty or not JSON", *file)
		}
	}
	return method, tenant, body, err
}

// clusterShareCall sends the one request; a redirect is an answer, not followed.
func clusterShareCall(method, hub, key, tenant string, body []byte) (int, []byte, error) {
	ctx, stop := interruptible()
	defer stop()
	ctx, cancel := context.WithTimeout(ctx, docRESTTimeout)
	defer cancel()
	target := hub + "/v1/operator/workspaces/" + url.PathEscape(tenant) + "/cluster-share"
	req, err := http.NewRequestWithContext(ctx, method, target, bytes.NewReader(body))
	if err != nil {
		return 0, nil, err
	}
	tok, err := operatorIDToken(ctx, hub, key)
	if err != nil {
		return 0, nil, fmt.Errorf("no operator id token: %w", err)
	}
	req.Header.Set("Authorization", "Bearer "+tok)
	req.Header.Set("Content-Type", "application/json")
	c := http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	resp, err := c.Do(req)
	if err != nil {
		return 0, nil, fmt.Errorf("the hub did not answer: %w", err)
	}
	defer resp.Body.Close()
	answer, err := readLimited(resp.Body, docMaxBytes)
	return resp.StatusCode, bytes.TrimSpace(answer), err
}
