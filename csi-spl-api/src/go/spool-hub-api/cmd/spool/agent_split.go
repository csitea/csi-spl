package main

import (
	"errors"
	"flag"
	"fmt"
	"net/http"
	"os"
	"slices"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// splitLineVendors is the vendor order of do_spl_agent_split_show --kind's
// line, the form LANE_MIX_SPLIT_KIND takes.
var splitLineVendors = []string{"claude", "grok", "agy", "qwen", "mistral", "codex"}

// splitKindAliases are the picker's names do_spl_agent_split_show reads too.
var splitKindAliases = map[string]string{"spec": "specs_and_docs", "hard": "complex_coding", "default": "simple_coding"}

// cmdAgentSplit is the box's read of its workspace's vendor split per task
// kind (SPL-10431, spec 115 section 14), on the box's own upload token:
//
//	agent-split get                 the rows as JSON {"kinds": [...]}
//	agent-split get --kind <k>      one line, as do_spl_agent_split_show --kind:
//	                                claude=N grok=N agy=N qwen=N mistral=N codex=N backup=<vendor>
//
// Exit 0 a saved row printed; 4 the workspace saved no row for the kind: it
// prints "default" and the picker keeps its own default; 3 off (no hub mode,
// or a hub without the route: 404 / 405); 1 refused, unreachable, or a row
// outside the line's rules (a share on a vendor the line has no column for,
// a sum other than 100, no backup): it goes into a shell line later.
func cmdAgentSplit(cfg *config.Config, args []string) int {
	if len(args) == 0 || args[0] != "get" {
		return fail(errors.New("usage: spool agent-split get [--kind <k>]"))
	}
	fs := flag.NewFlagSet("agent-split get", flag.ContinueOnError)
	kind := fs.String("kind", "", "one task kind: "+strings.Join(store.SplitTaskKinds, ", ")+" (or spec, hard, default)")
	if err := fs.Parse(args[1:]); err != nil {
		return 1
	}
	k := *kind
	if a, ok := splitKindAliases[k]; ok {
		k = a
	}
	if k != "" && !slices.Contains(store.SplitTaskKinds, k) {
		return fail(fmt.Errorf("agent-split get: --kind is one of %s, got %q", strings.Join(store.SplitTaskKinds, ", "), *kind))
	}
	if cfg.HubURL == "" {
		fmt.Fprintln(os.Stderr, "spool: agent-split get: off, no hub mode ($SPOOL_HUB_URL is not set)")
		return 3
	}
	ctx, stop := interruptible()
	defer stop()
	rows, err := hubclient.New(cfg).AgentSplit(ctx)
	var he *hubclient.HubError
	if errors.As(err, &he) && (he.Status == http.StatusNotFound || he.Status == http.StatusMethodNotAllowed) {
		fmt.Fprintf(os.Stderr, "spool: agent-split get: off, the hub has no agent-split route (%d)\n", he.Status)
		return 3
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "spool: agent-split get: "+err.Error())
		return 1
	}
	if k == "" {
		return printJSON(map[string]any{"kinds": rows})
	}
	return printSplitKind(rows, k)
}

// printSplitKind prints kind k's line, "default" (exit 4) when not saved.
func printSplitKind(rows []hubclient.SplitKindRow, k string) int {
	i := slices.IndexFunc(rows, func(r hubclient.SplitKindRow) bool { return r.Kind == k })
	if i < 0 {
		fmt.Fprintln(os.Stderr, "spool: agent-split get: the hub answered no row for "+k)
		return 1
	}
	if !rows[i].Set {
		fmt.Println("default")
		fmt.Fprintln(os.Stderr, "spool: agent-split get: "+k+" has no saved row, the default applies")
		return 4
	}
	line, err := splitKindLine(rows[i])
	if err != nil {
		fmt.Fprintln(os.Stderr, "spool: agent-split get: refused, "+err.Error())
		return 1
	}
	fmt.Println(line)
	return 0
}

// splitKindLine is the row in the line's form, checked as
// _spl_agent_split_kind_line checks it: 0..100, sum 100, a known backup.
func splitKindLine(r hubclient.SplitKindRow) (string, error) {
	sum := 0
	for v, n := range r.Weights {
		if n < 0 || n > 100 || (n > 0 && !slices.Contains(splitLineVendors, v)) {
			return "", fmt.Errorf("%s has a bad share %s=%d", r.Kind, v, n)
		}
		sum += n
	}
	if sum != 100 {
		return "", fmt.Errorf("%s sums to %d, not 100", r.Kind, sum)
	}
	if !slices.Contains(splitLineVendors, r.Backup) {
		return "", fmt.Errorf("%s has the backup %q, not one of %s", r.Kind, r.Backup, strings.Join(splitLineVendors, ", "))
	}
	parts := make([]string, 0, len(splitLineVendors)+1)
	for _, v := range splitLineVendors {
		parts = append(parts, fmt.Sprintf("%s=%d", v, r.Weights[v]))
	}
	return strings.Join(append(parts, "backup="+r.Backup), " "), nil
}
