// SPDX-License-Identifier: AGPL-3.0-only

package topicpdf

import (
	"github.com/csitea/csi-spl/spool-hub-api/internal/plaintext"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// TitleChars is how many characters of the opening a title keeps: the WUI's
// TOPIC_TITLE_CHARS (csi-spl-wui/src/utils/plain-text.mjs).
const TitleChars = 100

// titleRawMax is how much of a body a title reads: its first 100 visible
// characters, never a whole long post.
const titleRawMax = 4000

// Opening is the Go port of the WUI's topicOpening (plain-text.mjs): the text
// as plain text on one line; one longer than TitleChars characters keeps that
// many and ends with "...". The markdown goes before the cut (SPL-9574).
func Opening(text string) string {
	if r := []rune(text); len(r) > titleRawMax {
		text = string(r[:titleRawMax])
	}
	flat := plaintext.Line(text)
	chars := []rune(flat)
	if len(chars) <= TitleChars {
		return flat
	}
	return string(chars[:TitleChars]) + "..."
}

// Title is the PDF's title (spec 183 7.1.3): the Go port of the WUI's
// topicTitleFromRows without a pinned root, the Opening of the oldest row's
// body (the first of equal times wins, as there); "" when there is no text,
// as there (the PDF's heading then prints "topic", and Slug("") is "topic").
func Title(rows []store.EditableMessage) string {
	var root *store.EditableMessage
	for i := range rows {
		if root == nil || rows[i].TS.Before(root.TS) {
			root = &rows[i]
		}
	}
	if root == nil {
		return ""
	}
	return Opening(root.Body)
}
