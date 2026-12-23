// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"regexp"
	"strconv"
	"strings"
	"time"

	uuid "github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Issue ids in a message become its tags (spec 212 sections 3.3 and 4, row
// M2, SPL-8921). Owner HUM-10 (t1 6e0c6a0c, msg f9e9d3d0): "each msg card
// when mentioning an workspace issue-id should add this msg ID as a msg card
// tag". On every message write and edit, agents' included, the body's keys
// of the workspace's own prefix whose issue exists and is not deleted become
// kind message links with source auto_issue (slug spl-12 for SPL-12). An
// edit drops the automatic links whose key left the body; a soft-deleted
// issue loses its automatic links; manual links are never touched. A key in
// a code fence, a markdown link or a url does not count; an inline code
// span counts only when it is the key alone (the WUI's linker,
// csi-spl-wui/src/utils/issue-key-links.mjs).

// issueKeyProtect is the linker's PROTECT_RE: closed fences, inline code,
// markdown links and bare urls.
var issueKeyProtect = regexp.MustCompile("(?i)```[\\s\\S]*?```|`{1,2}[^`\\n]+`{1,2}|\\[[^\\]\\n]+\\]\\([^)\\n]+\\)|https?://[^\\s<>)\\]]+|www\\.[^\\s<>)\\]]+")

// issueKeyPrefixRe is a valid workspace issue prefix (issueKeyPrefix, WUI).
var issueKeyPrefixRe = regexp.MustCompile(`^[A-Z][A-Z0-9]{0,9}$`)

// issueKeyHint is the cheap test a body passes before a write reads the
// workspace's prefix: a letter or digit, a dash, a digit.
var issueKeyHint = regexp.MustCompile(`[0-9A-Za-z]-[1-9]`)

// keyAlnum is [0-9A-Za-z]; keyWord adds _ and -.
const (
	keyAlnum = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
	keyWord  = keyAlnum + "_-"
)

// keyByteIn reports whether b is one of set's bytes.
func keyByteIn(b byte, set string) bool { return strings.IndexByte(set, b) >= 0 }

// issueKeyBounded applies spec 212 4.2's boundaries to the match s[a:z]:
// none of [0-9A-Za-z_-/.#@] before it; none of [0-9A-Za-z_-/@], and no "."
// with a letter or digit, after it.
func issueKeyBounded(s string, a, z int) bool {
	if a > 0 && keyByteIn(s[a-1], keyWord+"/.#@") {
		return false
	}
	if z < len(s) && keyByteIn(s[z], keyWord+"/@") {
		return false
	}
	return !(z+1 < len(s) && s[z] == '.' && keyByteIn(s[z+1], keyAlnum))
}

// issueKeyRanges is the body's protected ranges: an unclosed fence runs to
// the end; an inline code span that is one key alone is not protected.
func issueKeyRanges(s string, one *regexp.Regexp) [][2]int {
	var out [][2]int
	for _, m := range issueKeyProtect.FindAllStringIndex(s, -1) {
		span := s[m[0]:m[1]]
		if span[0] == '`' && !strings.HasPrefix(span, "```") && one.MatchString(strings.TrimSpace(strings.Trim(span, "`"))) {
			continue
		}
		out = append(out, [2]int{m[0], m[1]})
	}
	if at := strings.LastIndex(s, "```"); at >= 0 && !inIssueKeyRange(out, at, at) {
		out = append(out, [2]int{at, len(s)})
	}
	return out
}

// inIssueKeyRange reports whether [a, z] lies inside one of ranges (a single
// position when a == z: at or after its start, before its end).
func inIssueKeyRange(ranges [][2]int, a, z int) bool {
	for _, r := range ranges {
		if a >= r[0] && (z < r[1] || (a != z && z == r[1])) {
			return true
		}
	}
	return false
}

// issueKeysIn is the issue numbers of prefix's keys in body, each once, in
// first-appearance order (spec 212 4.1 rule 3 and 4.2). The prefix matches
// in any case; a prefix that is not one answers none.
func issueKeysIn(body, prefix string) []int {
	prefix = strings.ToUpper(strings.TrimSpace(prefix))
	if !issueKeyPrefixRe.MatchString(prefix) || !issueKeyHint.MatchString(body) {
		return nil
	}
	key := `(?i)` + prefix + `-([1-9][0-9]{0,8})`
	ranges := issueKeyRanges(body, regexp.MustCompile(`^`+key+`$`))
	seen, out := map[int]bool{}, []int(nil)
	for _, m := range regexp.MustCompile(key).FindAllStringSubmatchIndex(body, -1) {
		if !issueKeyBounded(body, m[0], m[1]) || inIssueKeyRange(ranges, m[0], m[1]) {
			continue
		}
		if n, _ := strconv.Atoi(body[m[2]:m[3]]); !seen[n] {
			seen[n] = true
			out = append(out, n)
		}
	}
	return out
}

// issueTagSlug is an issue's tag slug: SPL-12 -> spl-12.
func issueTagSlug(prefix string, n int) string {
	return strings.ToLower(strings.TrimSpace(prefix)) + "-" + strconv.Itoa(n)
}

// planIssueTags is one reconciliation: the automatic links whose key left
// the body go (drop), the wanted slugs not linked yet come (add), under the
// cap of 10 after the links that stay. A manual link of a wanted slug stays
// manual.
func planIssueTags(cur []MessageTag, wanted []string) (drop, add []string) {
	want, have := map[string]bool{}, map[string]bool{}
	for _, s := range wanted {
		want[s] = true
	}
	n := len(cur)
	for _, t := range cur {
		have[t.Slug] = true
		if t.Source != TagSourceManual && !want[t.Slug] {
			drop, n = append(drop, t.Slug), n-1
		}
	}
	for _, s := range wanted {
		if !have[s] && n < TopicTagsMax {
			add, n = append(add, s), n+1
		}
	}
	return drop, add
}

// ---- Memory driver -----------------------------------------------------------

// syncMessageIssueTagsLocked reconciles the message's automatic issue tags with
// body. The caller holds s.mu and has stored the message.
func (s *Memory) syncMessageIssueTagsLocked(tenant, msgID, body string, at time.Time) {
	k := [2]string{tenant, strings.ToLower(msgID)}
	tt := s.topicTagsLocked()
	if len(tt.msg.links[k]) == 0 && !issueKeyHint.MatchString(body) {
		return
	}
	prefix := s.iss.prefixOf(tenant)
	var wanted []string
	for _, n := range issueKeysIn(body, prefix) {
		_, live := s.iss.rows[tenant][n]
		_, arch := s.iss.archived[tenant][n]
		if live || arch {
			wanted = append(wanted, issueTagSlug(prefix, n))
		}
	}
	drop, add := planIssueTags(tt.msg.msgTags(k), wanted)
	if len(drop)+len(add) == 0 {
		return
	}
	for _, slug := range drop {
		delete(tt.msg.links[k], slug)
	}
	tt.prune(tenant, drop)
	if tt.msg.links[k] == nil {
		tt.msg.links[k] = map[string]MessageTag{}
	}
	for _, slug := range add {
		if _, ok := tt.tags[[2]string{tenant, slug}]; !ok {
			tt.tags[[2]string{tenant, slug}] = uuid.New()
		}
		tt.msg.links[k][slug] = MessageTag{Slug: slug, Source: TagSourceAutoIssue}
	}
	tt.msg.stamps[k] = at.UTC()
}

// dropIssueTagsLocked removes the automatic links of soft-deleted issues
// (spec 212 4.1 rule 2), manual ones kept. The caller holds s.mu.
func (s *Memory) dropIssueTagsLocked(tenant string, numbers []int) {
	tt, prefix := s.topicTagsLocked(), s.iss.prefixOf(tenant)
	var slugs []string
	for _, n := range numbers {
		slug := issueTagSlug(prefix, n)
		for k, links := range tt.msg.links {
			if t, ok := links[slug]; ok && k[0] == tenant && t.Source != TagSourceManual {
				delete(links, slug)
				slugs = append(slugs, slug)
			}
		}
	}
	tt.prune(tenant, slugs)
}
