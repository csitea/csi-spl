package main

import (
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"flag"
	"fmt"
	"os"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
)

// spool fleet-workspaces and spool fleet-enrol (spec 158 section 4.3.1,
// build row T8). Both are signed with the operator-workspace desk key this
// process already holds. Enrol also needs the per-workspace private key the
// desk already made (spec 158 section 4.2 item 4 and section 4.3.2), passed
// as --new-key. This verb does not generate that key, and it takes no root
// key and no join token.

const fleetEnrolUsage = `usage: spool fleet-enrol --tenant <ws> --new-key <file>
--new-key is the per-workspace private key the desk already made`

// cmdFleetWorkspaces prints each listed workspace, with "pinned" when this
// box already holds a pin there. An empty list prints nothing.
func cmdFleetWorkspaces(cfg *config.Config, args []string) int {
	fs := flag.NewFlagSet("fleet-workspaces", flag.ContinueOnError)
	fs.SetOutput(os.Stderr)
	fs.Usage = func() { fmt.Fprintln(fs.Output(), "usage: spool fleet-workspaces") }
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if fs.NArg() != 0 {
		fs.Usage()
		return 1
	}
	items, err := hubclient.New(cfg).FleetWorkspaces(context.Background())
	if err != nil {
		return fail(err)
	}
	for _, it := range items {
		fmt.Println(fleetWorkspaceLine(it))
	}
	return 0
}

func fleetWorkspaceLine(it hubclient.FleetWorkspace) string {
	if it.Pinned {
		return it.Tenant + " pinned"
	}
	return it.Tenant
}

// cmdFleetEnrol enrols --new-key's public half in --tenant as this box.
func cmdFleetEnrol(cfg *config.Config, args []string) int {
	fs := flag.NewFlagSet("fleet-enrol", flag.ContinueOnError)
	fs.SetOutput(os.Stderr)
	fs.Usage = func() { fmt.Fprintln(fs.Output(), fleetEnrolUsage) }
	tenant := fs.String("tenant", "", "workspace to enrol into")
	newKey := fs.String("new-key", "", "path of the per-workspace private key")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if *tenant == "" || *newKey == "" || fs.NArg() != 0 {
		fs.Usage()
		return 1
	}
	priv, err := readFleetNewKey(*newKey)
	if err != nil {
		return fail(err)
	}
	if err := hubclient.New(cfg).FleetEnrol(context.Background(), *tenant, priv); err != nil {
		return fail(err)
	}
	fmt.Printf("enrolled %s on %s\n", cfg.BoxID, *tenant)
	return 0
}

// readFleetNewKey reads a base64 ed25519 private key from path, the same
// bytes a box-<id>.key file holds. The path is the desk's file, not a box id.
func readFleetNewKey(path string) (ed25519.PrivateKey, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("--new-key %s: %w", path, err)
	}
	dec, err := base64.StdEncoding.DecodeString(strings.TrimSpace(string(raw)))
	if err != nil {
		return nil, fmt.Errorf("--new-key %s: %w", path, err)
	}
	if len(dec) != ed25519.PrivateKeySize {
		return nil, fmt.Errorf("--new-key %s: wrong size", path)
	}
	return ed25519.PrivateKey(dec), nil
}
