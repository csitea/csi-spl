package search

import "strings"

// is:archived and is:archive mean exactly in:archive (SPL-7592, owner HUM-10
// msg 13965d7e: "/search wf-14 is:archived type:message" was refused). The
// documented filter stays in:archive; these are its spellings under is:.
var isArchiveAliases = map[string]bool{"archived": true, "archive": true}

// archiveAlias answers in: and "archive" for an is:archived / is:archive
// term, else name and val unchanged.
func archiveAlias(name, val string) (string, string) {
	if name == OpIs && isArchiveAliases[strings.ToLower(strings.TrimSpace(val))] {
		return OpIn, "archive"
	}
	return name, val
}

// enumHint names the closest valid filter for an unknown is: / has: value:
// an archive-like is: value points to in:archive, a near miss (one edit, two
// for a value over four letters) to the enum value it misses; "" when
// nothing is close.
func enumHint(o *Operator, lv string) string {
	if o.Name == OpIs && strings.HasPrefix(lv, "arch") {
		return "; use in:archive"
	}
	best, bestD := "", 2
	if len(lv) > 4 {
		bestD = 3
	}
	for _, k := range sortedKeys(o.Enum) {
		if d := editDistance(lv, k); d < bestD {
			best, bestD = k, d
		}
	}
	if best == "" {
		return ""
	}
	return "; did you mean " + o.Name + ":" + best + "?"
}

// editDistance is the Levenshtein distance of a and b, in runes.
func editDistance(a, b string) int {
	ra, rb := []rune(a), []rune(b)
	prev := make([]int, len(rb)+1)
	for j := range prev {
		prev[j] = j
	}
	for i := 1; i <= len(ra); i++ {
		cur := make([]int, len(rb)+1)
		cur[0] = i
		for j := 1; j <= len(rb); j++ {
			cost := 1
			if ra[i-1] == rb[j-1] {
				cost = 0
			}
			cur[j] = min(prev[j]+1, cur[j-1]+1, prev[j-1]+cost)
		}
		prev = cur
	}
	return prev[len(rb)]
}
