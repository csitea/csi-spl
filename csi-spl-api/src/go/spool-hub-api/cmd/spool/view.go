package main

import (
	"errors"
	"flag"
	"fmt"
	"os"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
)

const viewUsage = `usage: spool view <list|save|run|rm> [flags]      (hub mode)
  The saved searches (views) of this box: every agent on the box shares them (spec 209).
  list
  save  --name N --q LINE [--sort newest|relevance] [--types message,topic,..]
  run   <name|id>   search with the saved line; prints the search's answer
  rm    <name|id>`

// cmdView is spec 209 section 8 (row C1). The answer object is printed as JSON.
func cmdView(cfg *config.Config, args []string) int {
	if len(args) == 0 || strings.HasPrefix(args[0], "-") {
		fmt.Fprintln(os.Stderr, viewUsage)
		return 1
	}
	in, err := parseViewArgs(args[0], args[1:])
	if err != nil {
		if !errors.Is(err, flag.ErrHelp) {
			fmt.Fprintln(os.Stderr, "spool: view: "+err.Error())
		}
		fmt.Fprintln(os.Stderr, viewUsage)
		return 1
	}
	ctx, stop := interruptible()
	defer stop()
	out, err := action.View(ctx, cfg, in)
	if err != nil {
		return fail(err)
	}
	fmt.Println(string(out))
	return 0
}

// parseViewArgs turns `spool view <op> ...` into the request; the ops are
// those of the MCP tool, rm being its delete.
func parseViewArgs(op string, args []string) (action.ViewArgs, error) {
	in := action.ViewArgs{Op: op}
	fs := flag.NewFlagSet("view "+op, flag.ContinueOnError)
	fs.SetOutput(new(strings.Builder)) // cmdView prints the error once, with the usage
	want := 0
	switch op {
	case "list":
	case "save":
		fs.StringVar(&in.Name, "name", "", "the view's name, 1..80 characters")
		fs.StringVar(&in.Q, "q", "", "the search line")
		fs.StringVar(&in.Sort, "sort", "", "newest (default) or relevance")
		fs.StringVar(&in.Types, "types", "", "search kinds, a comma list; only when the line has no type: term")
	case "run", "rm":
		want = 1
	default:
		return in, fmt.Errorf("no such subcommand %q", op)
	}
	if err := fs.Parse(args); err != nil {
		return in, err
	}
	if fs.NArg() != want {
		return in, fmt.Errorf("%s takes %d argument(s), got %d (quote a name with spaces)", op, want, fs.NArg())
	}
	in.View = fs.Arg(0)
	if op == "rm" {
		in.Op = "delete"
	}
	return in, nil
}
