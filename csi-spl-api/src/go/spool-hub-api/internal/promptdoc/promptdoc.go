// Package promptdoc parses Qto document links and extracts the single prompt
// code block from a document's Prompt section (Spec 204 §§2.2-2.4, OQ1=A).
package promptdoc

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/url"
	"regexp"
	"strings"
	"unicode/utf8"
)

// PromptDocMaxBytes is the hard UTF-8 byte ceiling for an extracted prompt so
// that loop and scheduled-task envelopes stay within msg.MaxBodyBytes (64 KiB)
// after header and quote overhead (Spec 204 §2.4, N5).
const PromptDocMaxBytes = 59 * 1024

// maxNamespaceDepth matches Spec 137 namespaces.md §2.1 (1..7 slug segments).
const maxNamespaceDepth = 7

// Machine-readable error tokens returned by ParseLink and Extract (Spec 204 §2.5).
const (
	CodeInvalidLink      = "prompt_doc_invalid_link"
	CodeMissingHeading   = "prompt_missing_heading"
	CodeAmbiguousHeading = "prompt_ambiguous_heading"
	CodeMissingBlock     = "prompt_missing_block"
	CodeMultipleBlocks   = "prompt_multiple_blocks"
	CodeUnclosedFence    = "prompt_unclosed_fence"
	CodeEmpty            = "prompt_empty"
	CodeTooLong          = "prompt_too_long"
)

var (
	uuidRe   = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
	localeRe = regexp.MustCompile(`^[a-z]{2}(?:-[a-zA-Z]{2,4})?$`)
	nsSlugRe = regexp.MustCompile(`^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$`)
)

// Error is a typed refusal from ParseLink or Extract.
type Error struct {
	Code    string
	Message string
	Count   int
}

// Error formats the refusal with its machine-readable token and reason.
func (e *Error) Error() string {
	if e.Message != "" {
		return e.Code + ": " + e.Message
	}
	return e.Code
}

// Item is the subset of a Qto document item that Extract inspects.
type Item struct {
	ID       string
	ParentID string
	Title    string
	Body     string
	Attrs    json.RawMessage
	Rev      int64
}

// Extracted is the prompt block extracted from a Qto document's Prompt section.
type Extracted struct {
	ItemID     string
	ItemRev    int64
	Text       string
	ContentSHA string
	Chars      int
	Bytes      int
}

func invalidLink() error {
	return &Error{
		Code:    CodeInvalidLink,
		Message: "Enter a valid Qto document link (or full document UUID).",
	}
}

func hasBadChar(s string) bool {
	for i := 0; i < len(s); i++ {
		if s[i] <= 0x20 || s[i] == 0x7f {
			return true
		}
	}
	return false
}

// ParseLink parses a Qto document link or bare full UUID into a lowercase
// canonical RFC 4122 UUID (Spec 204 §2.2). It never fetches the URL and never
// trusts the scheme or host for tenant identity.
func ParseLink(raw string) (string, error) {
	s := strings.TrimSpace(raw)
	if s == "" || hasBadChar(s) {
		return "", invalidLink()
	}
	if uuidRe.MatchString(s) {
		return strings.ToLower(s), nil
	}
	u, err := url.Parse(s)
	if err != nil || !validLinkSchemeHost(s, u) {
		return "", invalidLink()
	}
	if u.RawPath != "" || !validDocPath(u.Path) {
		return "", invalidLink()
	}
	return parseDocQuery(u.RawQuery)
}

func validLinkSchemeHost(raw string, u *url.URL) bool {
	if u.User != nil {
		return false
	}
	if u.Scheme == "" {
		return u.Host == "" && strings.HasPrefix(raw, "/") && !strings.HasPrefix(raw, "//")
	}
	return (u.Scheme == "https" || u.Scheme == "http") && u.Host != "" && u.Opaque == ""
}

func validDocPath(p string) bool {
	if !strings.HasPrefix(p, "/") {
		return false
	}
	if len(p) > 1 && strings.HasSuffix(p, "/") {
		p = strings.TrimSuffix(p, "/")
	}
	segs := strings.Split(strings.TrimPrefix(p, "/"), "/")
	if len(segs) >= 3 && segs[0] != "workspace" && localeRe.MatchString(segs[0]) {
		segs = segs[1:]
	}
	if len(segs) < 2 || segs[0] != "workspace" || segs[1] != "docs" {
		return false
	}
	ns := segs[2:]
	if len(ns) > maxNamespaceDepth {
		return false
	}
	if len(ns) > 0 && strings.EqualFold(ns[0], "repo") {
		return false
	}
	for _, seg := range ns {
		if !nsSlugRe.MatchString(seg) {
			return false
		}
	}
	return true
}

func parseDocQuery(rawQuery string) (string, error) {
	q, err := url.ParseQuery(rawQuery)
	if err != nil {
		return "", invalidLink()
	}
	for _, fs := range q["fs"] {
		if fs != "" && !strings.EqualFold(fs, "workspace") {
			return "", invalidLink()
		}
	}
	docs := q["doc"]
	if len(docs) != 1 || !uuidRe.MatchString(docs[0]) {
		return "", invalidLink()
	}
	return strings.ToLower(docs[0]), nil
}

// ContentSHA returns the first 12 lowercase hex characters of SHA-256(text).
func ContentSHA(text string) string {
	sum := sha256.Sum256([]byte(text))
	return hex.EncodeToString(sum[:6])
}

// Extract extracts the single code block from the single non-root Prompt
// section of a Qto document (Spec 204 §§2.3-2.4, OQ1=A), computes ContentSHA,
// and enforces maxChars (when > 0) and maxBytes (always capped at
// PromptDocMaxBytes).
func Extract(items []Item, maxChars, maxBytes int) (Extracted, error) {
	promptItem, err := findPromptItem(items)
	if err != nil {
		return Extracted{}, err
	}
	blocks, err := extractBlocks(promptItem)
	if err != nil {
		return Extracted{}, err
	}
	if len(blocks) == 0 {
		return Extracted{}, &Error{
			Code:    CodeMissingBlock,
			Message: "The 'Prompt' section has no code block. Put the prompt in one fenced code block.",
		}
	}
	if len(blocks) > 1 {
		return Extracted{}, &Error{
			Code:    CodeMultipleBlocks,
			Count:   len(blocks),
			Message: fmt.Sprintf("The 'Prompt' section has %d code blocks; a prompt document must have exactly one.", len(blocks)),
		}
	}
	return buildExtracted(promptItem, blocks[0], maxChars, maxBytes)
}

func buildExtracted(it Item, text string, maxChars, maxBytes int) (Extracted, error) {
	if strings.TrimSpace(text) == "" {
		return Extracted{}, &Error{
			Code:    CodeEmpty,
			Message: "The 'Prompt' code block is empty.",
		}
	}
	chars := utf8.RuneCountInString(text)
	if maxChars > 0 && chars > maxChars {
		return Extracted{}, &Error{
			Code:    CodeTooLong,
			Count:   chars,
			Message: fmt.Sprintf("The extracted prompt is %d characters, exceeding the limit of %d characters.", chars, maxChars),
		}
	}
	byteCap := maxBytes
	if byteCap <= 0 || byteCap > PromptDocMaxBytes {
		byteCap = PromptDocMaxBytes
	}
	nbytes := len(text)
	if nbytes > byteCap {
		return Extracted{}, &Error{
			Code:    CodeTooLong,
			Count:   nbytes,
			Message: fmt.Sprintf("The extracted prompt is %d bytes, exceeding the limit of %d bytes.", nbytes, byteCap),
		}
	}
	return Extracted{
		ItemID:     it.ID,
		ItemRev:    it.Rev,
		Text:       text,
		ContentSHA: ContentSHA(text),
		Chars:      chars,
		Bytes:      nbytes,
	}, nil
}

func findPromptItem(items []Item) (Item, error) {
	var found Item
	count := 0
	for _, it := range items {
		if it.ParentID == "" {
			continue
		}
		if strings.EqualFold(strings.TrimSpace(it.Title), "Prompt") {
			found = it
			count++
		}
	}
	if count == 0 {
		return Item{}, &Error{
			Code:    CodeMissingHeading,
			Message: "Document has no 'Prompt' heading. Add a section titled 'Prompt' with one code block.",
		}
	}
	if count > 1 {
		return Item{}, &Error{
			Code:    CodeAmbiguousHeading,
			Count:   count,
			Message: fmt.Sprintf("Document has %d 'Prompt' headings; a prompt document must have exactly one.", count),
		}
	}
	return found, nil
}

func extractBlocks(it Item) ([]string, error) {
	blocks, err := parseFencedBlocks(it.Body)
	if err != nil {
		return nil, err
	}
	if src := attrSrc(it.Attrs); src != "" {
		blocks = append(blocks, src)
	}
	return blocks, nil
}

func parseFencedBlocks(body string) ([]string, error) {
	norm := strings.ReplaceAll(body, "\r\n", "\n")
	norm = strings.ReplaceAll(norm, "\r", "\n")
	lines := strings.Split(norm, "\n")

	var blocks []string
	var cur []string
	inFence := false
	var fenceChar byte
	fenceLen, fenceIndent := 0, 0

	for _, line := range lines {
		if !inFence {
			ch, n, indent, ok := parseFenceOpen(line)
			if ok {
				inFence, fenceChar, fenceLen, fenceIndent = true, ch, n, indent
				cur = nil
			}
			continue
		}
		if isFenceClose(line, fenceChar, fenceLen) {
			blocks = append(blocks, strings.Join(cur, "\n"))
			inFence = false
			cur = nil
			continue
		}
		cur = append(cur, stripIndent(line, fenceIndent))
	}
	if inFence {
		return nil, &Error{
			Code:    CodeUnclosedFence,
			Message: "The 'Prompt' section has an unclosed code fence.",
		}
	}
	return blocks, nil
}

func leadingSpaces(line string) int {
	n := 0
	for n < len(line) && line[n] == ' ' {
		n++
	}
	return n
}

func parseFenceOpen(line string) (ch byte, n, indent int, ok bool) {
	indent = leadingSpaces(line)
	if indent > 3 {
		return 0, 0, 0, false
	}
	rest := line[indent:]
	if len(rest) < 3 || (rest[0] != '`' && rest[0] != '~') {
		return 0, 0, 0, false
	}
	ch = rest[0]
	for n < len(rest) && rest[n] == ch {
		n++
	}
	if n < 3 {
		return 0, 0, 0, false
	}
	if ch == '`' && strings.ContainsRune(rest[n:], '`') {
		return 0, 0, 0, false
	}
	return ch, n, indent, true
}

func isFenceClose(line string, ch byte, minLen int) bool {
	indent := leadingSpaces(line)
	if indent > 3 {
		return false
	}
	rest := line[indent:]
	n := 0
	for n < len(rest) && rest[n] == ch {
		n++
	}
	if n < minLen {
		return false
	}
	return strings.Trim(rest[n:], " \t") == ""
}

func stripIndent(line string, maxSpaces int) string {
	n := 0
	for n < maxSpaces && n < len(line) && line[n] == ' ' {
		n++
	}
	return line[n:]
}

func attrSrc(raw json.RawMessage) string {
	if len(raw) == 0 {
		return ""
	}
	var attrs map[string]any
	if err := json.Unmarshal(raw, &attrs); err != nil {
		return ""
	}
	src, _ := attrs["src"].(string)
	return src
}
