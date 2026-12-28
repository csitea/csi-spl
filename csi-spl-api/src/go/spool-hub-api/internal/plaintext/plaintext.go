// SPDX-License-Identifier: AGPL-3.0-only

// Package plaintext turns a message's markdown into what a person reads: the
// Go port of csi-spl-wui/src/utils/plain-text.mjs, held to the same cases.
// A title or a card strips the marks first and cuts after, so a cut never
// leaves half a mark behind (SPL-9574).
package plaintext

import (
	"regexp"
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
	imageRe  = regexp.MustCompile(`!\[([^\]]*)\]\([^)\n]*\)`)
	linkRe   = regexp.MustCompile(`\[([^\]]+)\]\([^)\n]*\)`)
	autoRe   = regexp.MustCompile(`<((?:https?|mailto):[^>` + sp + `]+)>`)

	halfLinkRe = regexp.MustCompile(`(?m)!?\[([^\]\n]+)\]\((?:https?:|mailto:|/)[^)\n]*$`)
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

// Line is md as plain text on one line, every whitespace run one space. The
// line ends go last: a link cut before its ")" loses its own line's rest only.
func Line(md string) string {
	lines := strings.Split(md, "\n")
	for i, l := range lines {
		lines[i] = plainLine(l)
	}
	return strings.Join(strings.FieldsFunc(strip(strings.Join(lines, "\n")), IsSpace), " ")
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
// its ")" at a line's end, an opening mark at a word's start.
func strip(s string) string {
	s = escapeRe.ReplaceAllStringFunc(s, func(m string) string { return string(rune(park + int(m[1]))) })
	s = imageRe.ReplaceAllString(s, "$1")
	s = linkRe.ReplaceAllString(s, "$1")
	s = autoRe.ReplaceAllString(s, "$1")
	r := dropTicks([]rune(s))
	for _, marks := range [][]string{{"**", "__"}, {"*"}, {"_"}, {"++"}, {"~~"}} {
		r = dropPairs(r, marks...)
	}
	s = halfLinkRe.ReplaceAllString(string(r), "$1")
	return strings.Map(func(c rune) rune {
		if c >= park && c < park+0x80 {
			return c - park
		}
		return c
	}, string(dropOpen([]rune(s))))
}

// finder answers the first place at or after from where hit holds, n when
// there is none. Asked with a rising from, it reads the text once in all: a
// mark that never closes costs one pass, not one per mark (SPL-9574).
func finder(n int, hit func(i int) bool) func(from int) int {
	at := -1
	return func(from int) int {
		if at < from {
			for at = from; at < n && !hit(at); at++ {
			}
		}
		return at
	}
}

// dropTicks unwraps the code spans: the longest run of ticks that closes
// later. A tick inside one is its text, so it is parked.
func dropTicks(r []rune) []rune {
	run := make([]int, len(r)+1)     // the ticks from i on
	longest := make([]int, len(r)+1) // the longest run at or after i
	for i := len(r) - 1; i >= 0; i-- {
		if r[i] == '`' {
			run[i] = run[i+1] + 1
		}
		longest[i] = max(run[i], longest[i+1])
	}
	out := make([]rune, 0, len(r))
	for i := 0; i < len(r); {
		k := run[i]
		inner := (k - 1) / 2 // a run closes itself around one tick or more
		n := max(min(k, longest[i+k]), inner)
		if n == 0 {
			out = append(out, r[i])
			i++
			continue
		}
		end := i + n + 1
		if n > inner {
			for end = i + k; run[end] < n; end++ {
			}
		}
		for _, c := range r[i+n : end] {
			if c == '`' {
				c += park
			}
			out = append(out, c)
		}
		i = end + n
	}
	return out
}

// dropPairs drops each of marks that opens and closes later, left to right.
func dropPairs(r []rune, marks ...string) []rune {
	next := make([]func(int) int, len(marks))
	for k, m := range marks {
		next[k] = finder(len(r), func(j int) bool { return closes(r, j, m) })
	}
	out := make([]rune, 0, len(r))
scan:
	for i := 0; i < len(r); {
		for k, m := range marks {
			if !opens(r, i, m) {
				continue
			}
			if end := next[k](i + len(m) + 1); end < len(r) {
				out = append(out, r[i+len(m):end]...)
				i = end + len(m)
				continue scan
			}
		}
		out = append(out, r[i])
		i++
	}
	return out
}

func markAt(r []rune, i int, mark string) bool {
	return i+len(mark) <= len(r) && string(r[i:i+len(mark)]) == mark
}

// opens: a non-space follows the mark; a single one is not beside its twin,
// nor after a word character.
func opens(r []rune, i int, mark string) bool {
	n := len(mark)
	if !markAt(r, i, mark) || i+n >= len(r) || IsSpace(r[i+n]) {
		return false
	}
	return n > 1 || !(i > 0 && (isWord(r[i-1]) || r[i-1] == r[i]) || r[i] == '*' && r[i+1] == '*')
}

// closes: a non-space comes before the mark; a single * is not before a
// second one, a single _ not before a word character.
func closes(r []rune, j int, mark string) bool {
	if !markAt(r, j, mark) || IsSpace(r[j-1]) {
		return false
	}
	return len(mark) > 1 || j+1 >= len(r) || !(r[j] == '*' && r[j+1] == '*' || r[j] == '_' && isWord(r[j+1]))
}

// dropOpen drops the opening marks left at a word's start, their closing half
// cut away or never typed (SPL-9798): `2 ** 3` and snake_case stay.
func dropOpen(r []rune) []rune {
	out := make([]rune, 0, len(r))
	for i := 0; i < len(r); i++ {
		if i == 0 || IsSpace(r[i-1]) || strings.ContainsRune(`([{"'`, r[i-1]) {
			j := i
			for j < len(r) && (strings.ContainsRune("*_`", r[j]) || markAt(r, j, "~~")) {
				if r[j] == '~' {
					j++
				}
				j++
			}
			if j < len(r) && r[j] != '~' && !IsSpace(r[j]) {
				i = j
			}
		}
		out = append(out, r[i])
	}
	return out
}

// isWord is JavaScript's \w.
func isWord(r rune) bool {
	return r == '_' || (r < 0x80 && (unicode.IsLetter(r) || unicode.IsDigit(r)))
}
