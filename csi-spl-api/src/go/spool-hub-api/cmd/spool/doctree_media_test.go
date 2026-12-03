package main

import (
	"net/http"
	"os"
	"path"
	"path/filepath"
	"strings"
	"testing"
)

// serveMedia is the hub's POST /{doc}/media?filename= route (internal/hub
// wsdoc_media_av.go) in memory: its deny list and caps, kind by the sent
// Content-Type, else "file"; it answers {name, bytes, kind, http_path}.
func (h *dtHub) serveMedia(w http.ResponseWriter, r *http.Request, doc string, body []byte) {
	if h.media == nil {
		h.media = map[string][2]string{}
	}
	name := r.URL.Query().Get("filename")
	ctype := r.Header.Get("Content-Type")
	ext := strings.TrimPrefix(strings.ToLower(path.Ext(name)), ".")
	kind, max := "file", 32<<20
	switch {
	case strings.HasPrefix(ctype, "image/"):
		kind, max = "image", 5<<20
	case strings.HasPrefix(ctype, "video/"):
		kind = "video"
	case strings.HasPrefix(ctype, "audio/"):
		kind = "audio"
	}
	if len(body) > max {
		writeJSON(w, http.StatusRequestEntityTooLarge, map[string]string{"error": "too_large", "detail": "this type is at most 5242880 bytes"})
		return
	}
	if kind == "file" && (ext == "exe" || ext == "sh" || ext == "js") {
		writeJSON(w, http.StatusUnsupportedMediaType, map[string]string{"error": "denied_type", "detail": "this file type is not allowed in a document: ." + ext})
		return
	}
	h.media[doc+"/"+name] = [2]string{ctype, string(body)}
	stored := "0123abcd." + ext
	writeJSON(w, http.StatusCreated, map[string]any{"name": stored, "bytes": len(body), "kind": kind,
		"http_path": "/v1/workspace/doc-images/" + doc + "/media/" + stored})
}

// TestDocTreeMediaPut (SPL-7171): media-put sends any file to the doc's
// media route under ?filename=, a pdf and an svg as application/octet-stream
// (kind file), a png as image/png; --name renames it; it prints the hub's
// stored name and kind. A denied type (415 denied_type) and a picture over
// the hub's cap (413 too_large) exit non-zero with the hub's code; a body of
// 32 MiB and up, an empty file and a missing --file fail before any hub call.
func TestDocTreeMediaPut(t *testing.T) {
	h := newDTHub(t)
	dir := t.TempDir()
	put := func(name string, data []byte) string {
		f := filepath.Join(dir, name)
		if err := os.WriteFile(f, data, 0o600); err != nil {
			t.Fatal(err)
		}
		return f
	}
	pdf := put("report.pdf", []byte("%PDF-1.7 synthetic"))
	svg := put("logo.svg", []byte("<svg xmlns='http://www.w3.org/2000/svg'/>"))
	png := put("flow.png", []byte("\x89PNG\r\n\x1a\nsynthetic"))
	for _, c := range []struct {
		args             []string
		key, ctype, kind string
	}{
		{[]string{"media-put", dtDocID, "--file", pdf}, "report.pdf", "application/octet-stream", "file"},
		{[]string{"media-put", dtDocID, "--file", svg, "--name", "Brand Logo.SVG"}, "Brand Logo.SVG", "application/octet-stream", "file"},
		{[]string{"media-put", dtDocID, "--file", png}, "flow.png", "image/png", "image"},
	} {
		out := dtOK(t, c.args...)
		got := h.media[dtDocID+"/"+c.key]
		if out["kind"] != c.kind || out["name"] == "" || got[0] != c.ctype || got[1] == "" {
			t.Errorf("%v: printed %v, hub got %q under %q (%d bytes), want kind %s sent as %s", c.args, out, got[0], c.key, len(got[1]), c.kind, c.ctype)
		}
	}
	exe := put("setup.exe", []byte("MZ synthetic"))
	big := put("huge.png", make([]byte, 6<<20))
	for _, c := range []struct {
		args []string
		want string
	}{
		{[]string{"media-put", dtDocID, "--file", exe}, "415: denied_type"},
		{[]string{"media-put", dtDocID, "--file", big}, "413: too_large"},
	} {
		if rc, _, errOut := captureRun(t, append([]string{"doctree"}, c.args...)); rc == 0 || !strings.Contains(errOut, c.want) {
			t.Errorf("%v: rc %d, stderr %q, want %q", c.args, rc, errOut, c.want)
		}
	}
	over := filepath.Join(dir, "over.pdf")
	if err := os.WriteFile(over, nil, 0o600); err != nil || os.Truncate(over, 32<<20) != nil {
		t.Fatal("over-cap fixture")
	}
	empty := put("empty.csv", nil)
	calls := len(h.calls)
	for _, c := range []struct {
		args []string
		want string
	}{
		{[]string{"media-put", dtDocID, "--file", over}, "over cap"},
		{[]string{"media-put", dtDocID, "--file", empty}, "not a non-empty regular file"},
		{[]string{"media-put", dtDocID}, "--file is required"},
		{[]string{"media-put", dtDocID, "--file", pdf, "--name", "a/b.pdf"}, "base name"},
		{[]string{"media-put", "--file", pdf}, "usage: spool doctree media-put"},
	} {
		if rc, _, errOut := captureRun(t, append([]string{"doctree"}, c.args...)); rc == 0 || !strings.Contains(errOut, c.want) {
			t.Errorf("%v: rc %d, stderr %q, want %q", c.args, rc, errOut, c.want)
		}
	}
	if len(h.calls) != calls {
		t.Errorf("a refused media-put called the hub: %v", h.calls[calls:])
	}
}
