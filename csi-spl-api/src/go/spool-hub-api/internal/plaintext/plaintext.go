// SPDX-License-Identifier: AGPL-3.0-only

// Package plaintext turns a message's markdown into what a person reads: the
// Go port of csi-spl-wui/src/utils/plain-text.mjs, held to the same cases.
// A title or a card strips the marks first and cuts after, so a cut never
// leaves half a mark behind (SPL-9574).
package plaintext

import (
	"regexp"
	"slices"
	"strings"
	"unicode"
)

// sp is JavaScript's \s as a character class body.
const sp = `\s\x0b\p{Z}\x{feff}`

var (
	fenceRe   = regexp.MustCompile("^[" + sp + "]*(```|~~~)")
	quoteRe   = regexp.MustCompile(`^[` + sp + `]*(>[` + sp + `]?)+`)
	headRe    = regexp.MustCompile(`^[` + sp + `]{0,3}#{1,6}[` + sp + `]+`)
	headEndRe = regexp.MustCompile(`[` + sp + `]+#+[` + sp + `]*$`)
	bulletRe  = regexp.MustCompile(`^[` + sp + `]*([-*+]|\d+[.)])[` + sp + `]+(\[[ xX]\][` + sp + `]+)?`)

	escapeRe = regexp.MustCompile("\\\\[\\\\`*_{}[\\]()#+\\-.!>~|]")
	imageRe  = regexp.MustCompile(`!\[([^\]]*)\]\([^)]*\)`)
	linkRe   = regexp.MustCompile(`\[([^\]]+)\]\([^)]*\)`)
	autoRe   = regexp.MustCompile(`<((?:https?|mailto):[^>` + sp + `]+)>`)

	halfLinkRe = regexp.MustCompile(`(?m)!?\[([^\]\n]+)\]\((?:https?:|mailto:|/)[^)\n]*$`)
	halfMarkRe = regexp.MustCompile("(?m)^([ \\t]*)(?:\\*|_|~~|\\+\\+|`)+([^" + sp + "*_~+`])")
)

// park moves an escaped mark (`\*`) to a private-use character, so the
// emphasis rules never see it; unpark puts it back.
const park = 0xe000

// Rows is md's non-empty lines as plain text, trimmed. A pair of marks that
// spans lines goes from both.
func Rows(md string) []string {
	var lines, out []string
	for _, l := range strings.Split(md, "\n") {
		if l = plainLine(l); strings.TrimFunc(l, IsSpace) != "" {
			lines = append(lines, l)
		}
	}
	for _, l := range strings.Split(strip(strings.Join(lines, "\n")), "\n") {
		if l = strings.TrimFunc(l, IsSpace); l != "" {
			out = append(out, l)
		}
	}
	return out
}

// Line is md as plain text on one line, every whitespace run one space.
func Line(md string) string {
	lines := strings.Split(md, "\n")
	for i, l := range lines {
		lines[i] = plainLine(l)
	}
	return strings.Join(strings.FieldsFunc(strip(strings.Join(lines, " ")), IsSpace), " ")
}

// IsSpace is JavaScript's \s: unicode.IsSpace without U+0085, plus U+FEFF.
func IsSpace(r rune) bool {
	return (unicode.IsSpace(r) && r != '\u0085') || r == '\uFEFF'
}

// plainLine drops the line-start marks: fences, headings, quotes, bullets.
func plainLine(l string) string {
	if fenceRe.MatchString(l) {
		return ""
	}
	for _, re := range []*regexp.Regexp{quoteRe, headRe, headEndRe, bulletRe} {
		l = re.ReplaceAllString(l, "")
	}
	return l
}

// strip drops the inline marks, then the halves a cut left: a link without
// its ")" at a line's end, an opening mark at a line's start.
func strip(s string) string {
	s = escapeRe.ReplaceAllStringFunc(s, func(m string) string { return string(rune(park + int(m[1]))) })
	s = imageRe.ReplaceAllString(s, "$1")
	s = linkRe.ReplaceAllString(s, "$1")
	s = autoRe.ReplaceAllString(s, "$1")
	r := unwrap([]rune(s), codeMark)
	r = unwrap(r, func(r []rune, i int) int { return max(pair(r, i, "**"), pair(r, i, "__")) })
	r = unwrap(r, func(r []rune, i int) int { return single(r, i, '*') })
	r = unwrap(r, func(r []rune, i int) int { return single(r, i, '_') })
	r = unwrap(r, func(r []rune, i int) int { return pair(r, i, "++") })
	r = unwrap(r, func(r []rune, i int) int { return pair(r, i, "~~") })
	s = halfLinkRe.ReplaceAllString(string(r), "$1")
	s = halfMarkRe.ReplaceAllString(s, "$1$2")
	return strings.Map(func(c rune) rune {
		if c >= park && c < park+0x80 {
			return c - park
		}
		return c
	}, s)
}

// unwrap drops each pair that size finds: size answers the length of the mark
// that opens at i and closes later, 0 when none does.
func unwrap(r []rune, size func(r []rune, i int) int) []rune {
	out := make([]rune, 0, len(r))
	for i := 0; i < len(r); {
		n := size(r, i)
		if n == 0 {
			out = append(out, r[i])
			i++
			continue
		}
		end := closing(r, i, n)
		out = append(out, r[i+n:end]...)
		i = end + n
	}
	return out
}

// closing is where the n-long mark that opens at i closes, -1 when it does
// not. Code ticks close anywhere; another mark only after a non-space, a
// single * not before a second one, a single _ not before a word character.
func closing(r []rune, i, n int) int {
	mark := r[i : i+n]
	for j := i + n + 1; j+n <= len(r); j++ {
		if !slices.Equal(r[j:j+n], mark) || (mark[0] != '`' && IsSpace(r[j-1])) {
			continue
		}
		if n == 1 && j+1 < len(r) && (mark[0] == '*' && r[j+1] == '*' || mark[0] == '_' && isWord(r[j+1])) {
			continue
		}
		return j
	}
	return -1
}

func codeMark(r []rune, i int) int {
	n := 0
	for i+n < len(r) && r[i+n] == '`' {
		n++
	}
	for ; n > 0 && closing(r, i, n) < 0; n-- {
	}
	return n
}

func pair(r []rune, i int, mark string) int {
	n := len(mark)
	if i+n >= len(r) || string(r[i:i+n]) != mark || IsSpace(r[i+n]) || closing(r, i, n) < 0 {
		return 0
	}
	return n
}

func single(r []rune, i int, mark rune) int {
	if r[i] != mark || i+1 >= len(r) || IsSpace(r[i+1]) || (i > 0 && (isWord(r[i-1]) || r[i-1] == mark)) {
		return 0
	}
	if (mark == '*' && r[i+1] == '*') || closing(r, i, 1) < 0 {
		return 0
	}
	return 1
}

// isWord is JavaScript's \w.
func isWord(r rune) bool {
	return r == '_' || (r < 0x80 && (unicode.IsLetter(r) || unicode.IsDigit(r)))
}
