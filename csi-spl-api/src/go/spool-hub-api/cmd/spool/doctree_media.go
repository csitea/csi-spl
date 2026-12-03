package main

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
)

// Any file into a document (spec 190 row H1, the lane side, SPL-7171):
//
//	doctree media-put <doc> --file f [--name n]
//	  POST /v1/workspace/doctree/{doc}/media?filename=<n>, the raw bytes
//
// The hub keeps a picture, video or audio under its own kind when the bytes
// are sent as that type; anything else (pdf, office, svg, csv ...) is kind
// "file", served as an attachment. So the Content-Type here comes from the
// stored name's extension through dtMediaTypes, else it is
// application/octet-stream, and the hub picks the kind. It prints the hub's
// answer: {name, bytes, kind, http_path}. A refusal (415 denied_type,
// 415 bad_media, 413 too_large) exits non-zero with the hub's status and
// code in the message (dtStatusError), e.g. `spool: 415: denied_type (...)`.

// dtMediaTypes is the hub's media table (internal/hub docMediaTypes) by
// extension: only these are sent as their own type.
var dtMediaTypes = map[string]string{
	".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".gif": "image/gif", ".webp": "image/webp",
	".mp4": "video/mp4", ".webm": "video/webm",
	".mp3": "audio/mpeg", ".m4a": "audio/mp4", ".ogg": "audio/ogg", ".wav": "audio/wav",
}

// dtMediaMax is the largest body sent: the hub's DocMediaMax is 32 MiB, and
// Cloud Run answered its own 413 to a body of exactly 32 MiB (measured on
// dev 2026-11-21, gap G8, wsdoc_media_av.go), so 32 MiB and up is refused
// here as "over cap", before any hub call.
const dtMediaMax = 32<<20 - 1

// dtMediaType is the Content-Type the stored name's extension sends.
func dtMediaType(name string) string {
	if t := dtMediaTypes[strings.ToLower(filepath.Ext(name))]; t != "" {
		return t
	}
	return "application/octet-stream"
}

func dtMediaPut(ctx context.Context, cfg *config.Config, args []string) error {
	fs := newDTFlags("media-put", "usage: spool doctree media-put <doc> --file f [--name n]")
	file := fs.String("file", "", "the file's bytes")
	name := fs.String("name", "", "the name it is stored under (default the file's base name)")
	pos, err := fs.parse(args, 1, 1)
	if err != nil {
		return err
	}
	if *file == "" {
		return errors.New("media-put: --file is required")
	}
	n := strings.TrimSpace(*name)
	if n == "" {
		n = filepath.Base(*file)
	}
	if strings.ContainsAny(n, `/\`) {
		return fmt.Errorf("media-put: --name %q is a base name, no / or \\", n)
	}
	st, err := os.Stat(*file)
	if err != nil {
		return err
	}
	if !st.Mode().IsRegular() || st.Size() == 0 {
		return fmt.Errorf("media-put: %s is not a non-empty regular file", *file)
	}
	if st.Size() > dtMediaMax {
		return fmt.Errorf("media-put: over cap: %d bytes, a file is at most %d bytes", st.Size(), dtMediaMax)
	}
	data, err := os.ReadFile(*file)
	if err != nil {
		return err
	}
	route := dtDoc(pos[0]) + "/media?filename=" + url.QueryEscape(n)
	return dtRun(ctx, cfg, func(c *dtClient) ([]byte, error) {
		return c.do(ctx, http.MethodPost, route, dtMediaType(n), data, nil)
	})
}
