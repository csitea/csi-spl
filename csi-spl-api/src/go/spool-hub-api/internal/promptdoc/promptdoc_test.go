package promptdoc

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"strings"
	"testing"
)

type parseLinkCase struct {
	Name string `json:"name"`
	In   string `json:"in"`
	Want string `json:"want"`
}

func loadParseLinkCases(t *testing.T) []parseLinkCase {
	t.Helper()
	raw, err := os.ReadFile("testdata/parse-link-cases.json")
	if err != nil {
		t.Fatal(err)
	}
	var f struct {
		Cases []parseLinkCase `json:"cases"`
	}
	if err := json.Unmarshal(raw, &f); err != nil {
		t.Fatal(err)
	}
	if len(f.Cases) < 67 {
		t.Fatalf("parse-link-cases.json holds %d cases, want >= 67", len(f.Cases))
	}
	return f.Cases
}

func assertErrCode(t *testing.T, err error, wantCode string) *Error {
	t.Helper()
	if err == nil {
		t.Fatalf("got nil error, want code %q", wantCode)
	}
	var pe *Error
	if !errors.As(err, &pe) {
		t.Fatalf("error %T (%v) is not *promptdoc.Error", err, err)
	}
	if pe.Code != wantCode {
		t.Fatalf("got error code %q (%s), want %q", pe.Code, pe.Message, wantCode)
	}
	if pe.Message == "" {
		t.Fatalf("error %q has empty Message", pe.Code)
	}
	if !strings.Contains(pe.Error(), wantCode) {
		t.Fatalf("Error() = %q does not contain code %q", pe.Error(), wantCode)
	}
	return pe
}

func TestErrorFormattingWithoutMessage(t *testing.T) {
	pe := &Error{Code: CodeEmpty}
	if got := pe.Error(); got != CodeEmpty {
		t.Fatalf("Error() = %q, want %q", got, CodeEmpty)
	}
}

func TestParseLinkValidForms(t *testing.T) {
	for _, tc := range loadParseLinkCases(t) {
		if tc.Want == "" {
			continue
		}
		t.Run(tc.Name, func(t *testing.T) {
			got, err := ParseLink(tc.In)
			if err != nil {
				t.Fatalf("ParseLink(%q) unexpected error: %v", tc.In, err)
			}
			if got != tc.Want {
				t.Fatalf("ParseLink(%q) = %q, want %q", tc.In, got, tc.Want)
			}
		})
	}
}

func TestParseLinkRefusals(t *testing.T) {
	for _, tc := range loadParseLinkCases(t) {
		if tc.Want != "" {
			continue
		}
		t.Run(tc.Name, func(t *testing.T) {
			got, err := ParseLink(tc.In)
			if got != "" {
				t.Fatalf("ParseLink(%q) returned docID %q on refusal", tc.In, got)
			}
			assertErrCode(t, err, CodeInvalidLink)
		})
	}
}

func TestExtractValidVariants(t *testing.T) {
	t.Run("standard_backtick_fence_ignores_prose_siblings_root_and_children", func(t *testing.T) {
		items := []Item{
			{ID: "root", ParentID: "", Title: "Prompt", Body: "Preamble prose ignored\n```\nroot block ignored\n```", Rev: 1},
			{ID: "s1", ParentID: "root", Title: "When to use", Body: "```\nsibling block ignored\n```", Rev: 2},
			{
				ID:       "p1",
				ParentID: "root",
				Title:    "  prompt  ",
				Body:     "Human note before.\n`inline` and ``double`` and ```triple```.\n\n```markdown\nLine one.\n    ```\nLine two: ä😀\n````\n\nHuman note after.",
				Attrs:    json.RawMessage(`{"tight":true}`),
				Rev:      7,
			},
			{ID: "c1", ParentID: "p1", Title: "Examples", Body: "```\nchild block ignored\n```", Rev: 3},
		}
		got, err := Extract(items, 8000, PromptDocMaxBytes)
		if err != nil {
			t.Fatalf("Extract failed: %v", err)
		}
		wantText := "Line one.\n    ```\nLine two: ä😀"
		if got.Text != wantText {
			t.Fatalf("Text = %q, want %q", got.Text, wantText)
		}
		if got.ItemID != "p1" || got.ItemRev != 7 {
			t.Fatalf("item provenance = (%q, %d), want (p1, 7)", got.ItemID, got.ItemRev)
		}
		if got.Chars != 30 {
			t.Fatalf("Chars = %d, want 30", got.Chars)
		}
		if got.Bytes != len(wantText) {
			t.Fatalf("Bytes = %d, want %d", got.Bytes, len(wantText))
		}
		sum := sha256.Sum256([]byte(wantText))
		wantSHA := hex.EncodeToString(sum[:])[:12]
		if got.ContentSHA != wantSHA {
			t.Fatalf("ContentSHA = %q, want %q", got.ContentSHA, wantSHA)
		}
	})

	t.Run("four_backtick_fence_containing_triple_backticks", func(t *testing.T) {
		items := []Item{
			{
				ID:       "p1",
				ParentID: "root",
				Title:    "Prompt",
				Body:     "````prompt\nRun this:\n```bash\necho hi\n```\n````",
				Rev:      2,
			},
		}
		got, err := Extract(items, 8000, PromptDocMaxBytes)
		if err != nil {
			t.Fatalf("Extract failed: %v", err)
		}
		want := "Run this:\n```bash\necho hi\n```"
		if got.Text != want {
			t.Fatalf("Text = %q, want %q", got.Text, want)
		}
	})

	t.Run("tilde_fence_crlf_and_leading_indent", func(t *testing.T) {
		items := []Item{
			{
				ID:       "p1",
				ParentID: "root",
				Title:    "PROMPT",
				Body:     "  ~~~text\r\n  line 1\r\n   line 2\r\n```\r\n  ~~~\t \r\n",
				Rev:      4,
			},
		}
		got, err := Extract(items, 8000, PromptDocMaxBytes)
		if err != nil {
			t.Fatalf("Extract failed: %v", err)
		}
		want := "line 1\n line 2\n```"
		if got.Text != want {
			t.Fatalf("Text = %q, want %q", got.Text, want)
		}
	})

	t.Run("qto_attrs_src_block", func(t *testing.T) {
		attrs, _ := json.Marshal(map[string]any{
			"src":  "Check every PR.\n```yaml\nkey: val\n```",
			"lang": "markdown",
		})
		items := []Item{
			{
				ID:       "p1",
				ParentID: "root",
				Title:    "Prompt",
				Body:     "Human explanation only, no fenced block here.",
				Attrs:    attrs,
				Rev:      9,
			},
		}
		got, err := Extract(items, 8000, PromptDocMaxBytes)
		if err != nil {
			t.Fatalf("Extract failed: %v", err)
		}
		want := "Check every PR.\n```yaml\nkey: val\n```"
		if got.Text != want {
			t.Fatalf("Text = %q, want %q", got.Text, want)
		}
		if got.ItemRev != 9 {
			t.Fatalf("ItemRev = %d, want 9", got.ItemRev)
		}
	})

	t.Run("four_space_indented_fence_and_malformed_attrs_ignored", func(t *testing.T) {
		items := []Item{
			{
				ID:       "p1",
				ParentID: "root",
				Title:    "Prompt",
				Body:     "    ```\n    indented\n    ```\n\n```\nreal prompt\n```",
				Attrs:    json.RawMessage(`not-json`),
				Rev:      1,
			},
		}
		got, err := Extract(items, 8000, PromptDocMaxBytes)
		if err != nil {
			t.Fatalf("Extract failed: %v", err)
		}
		if got.Text != "real prompt" {
			t.Fatalf("Text = %q, want %q", got.Text, "real prompt")
		}
	})
}

func TestContentSHAChangesOnOneByteEdit(t *testing.T) {
	itemsA := []Item{{ID: "p1", ParentID: "root", Title: "Prompt", Body: "```\nSummarize today's updates.\n```", Rev: 1}}
	itemsB := []Item{{ID: "p1", ParentID: "root", Title: "Prompt", Body: "```\nSummarize today's updates!\n```", Rev: 2}}

	resA, err := Extract(itemsA, 8000, PromptDocMaxBytes)
	if err != nil {
		t.Fatalf("Extract A failed: %v", err)
	}
	resB, err := Extract(itemsB, 8000, PromptDocMaxBytes)
	if err != nil {
		t.Fatalf("Extract B failed: %v", err)
	}
	if len(resA.ContentSHA) != 12 || len(resB.ContentSHA) != 12 {
		t.Fatalf("ContentSHA lengths = (%d, %d), want (12, 12)", len(resA.ContentSHA), len(resB.ContentSHA))
	}
	if resA.ContentSHA == resB.ContentSHA {
		t.Fatalf("1-byte edit kept identical ContentSHA %q", resA.ContentSHA)
	}
	if resA.ContentSHA != ContentSHA(resA.Text) {
		t.Fatalf("ContentSHA mismatch: %q vs %q", resA.ContentSHA, ContentSHA(resA.Text))
	}
}

func TestExtractRefusals(t *testing.T) {
	t.Run("missing_heading_empty_doc", func(t *testing.T) {
		_, err := Extract(nil, 8000, PromptDocMaxBytes)
		assertErrCode(t, err, CodeMissingHeading)
	})

	t.Run("missing_heading_root_titled_prompt_only", func(t *testing.T) {
		items := []Item{
			{ID: "root", ParentID: "", Title: "Prompt", Body: "```\nhi\n```"},
			{ID: "s1", ParentID: "root", Title: "Context", Body: "notes"},
		}
		_, err := Extract(items, 8000, PromptDocMaxBytes)
		assertErrCode(t, err, CodeMissingHeading)
	})

	t.Run("ambiguous_heading_two_prompt_sections", func(t *testing.T) {
		items := []Item{
			{ID: "p1", ParentID: "root", Title: "Prompt", Body: "```\none\n```"},
			{ID: "p2", ParentID: "root", Title: "prompt", Body: "```\ntwo\n```"},
		}
		_, err := Extract(items, 8000, PromptDocMaxBytes)
		pe := assertErrCode(t, err, CodeAmbiguousHeading)
		if pe.Count != 2 {
			t.Fatalf("Count = %d, want 2", pe.Count)
		}
	})

	t.Run("missing_block_prose_only", func(t *testing.T) {
		items := []Item{
			{ID: "p1", ParentID: "root", Title: "Prompt", Body: "Just prose, no code block.", Attrs: json.RawMessage(`{"src":""}`)},
		}
		_, err := Extract(items, 8000, PromptDocMaxBytes)
		assertErrCode(t, err, CodeMissingBlock)
	})

	t.Run("multiple_blocks_two_fences", func(t *testing.T) {
		items := []Item{
			{ID: "p1", ParentID: "root", Title: "Prompt", Body: "```\nfirst\n```\n\n```\nsecond\n```"},
		}
		_, err := Extract(items, 8000, PromptDocMaxBytes)
		pe := assertErrCode(t, err, CodeMultipleBlocks)
		if pe.Count != 2 {
			t.Fatalf("Count = %d, want 2", pe.Count)
		}
	})

	t.Run("multiple_blocks_fence_plus_attrs_src", func(t *testing.T) {
		items := []Item{
			{
				ID:       "p1",
				ParentID: "root",
				Title:    "Prompt",
				Body:     "```\nfirst\n```",
				Attrs:    json.RawMessage(`{"src":"second"}`),
			},
		}
		_, err := Extract(items, 8000, PromptDocMaxBytes)
		pe := assertErrCode(t, err, CodeMultipleBlocks)
		if pe.Count != 2 {
			t.Fatalf("Count = %d, want 2", pe.Count)
		}
	})

	t.Run("unclosed_fence", func(t *testing.T) {
		items := []Item{
			{ID: "p1", ParentID: "root", Title: "Prompt", Body: "```markdown\nnever closed"},
		}
		_, err := Extract(items, 8000, PromptDocMaxBytes)
		assertErrCode(t, err, CodeUnclosedFence)
	})

	t.Run("unclosed_fence_shorter_closer_does_not_close", func(t *testing.T) {
		items := []Item{
			{ID: "p1", ParentID: "root", Title: "Prompt", Body: "````\ninner\n```\nstill open"},
		}
		_, err := Extract(items, 8000, PromptDocMaxBytes)
		assertErrCode(t, err, CodeUnclosedFence)
	})

	t.Run("unclosed_fence_closer_with_info_does_not_close", func(t *testing.T) {
		items := []Item{
			{ID: "p1", ParentID: "root", Title: "Prompt", Body: "```\ninner\n```text\nstill open"},
		}
		_, err := Extract(items, 8000, PromptDocMaxBytes)
		assertErrCode(t, err, CodeUnclosedFence)
	})

	t.Run("empty_fenced_block", func(t *testing.T) {
		items := []Item{
			{ID: "p1", ParentID: "root", Title: "Prompt", Body: "```\n```"},
		}
		_, err := Extract(items, 8000, PromptDocMaxBytes)
		assertErrCode(t, err, CodeEmpty)
	})

	t.Run("whitespace_only_fenced_block", func(t *testing.T) {
		items := []Item{
			{ID: "p1", ParentID: "root", Title: "Prompt", Body: "```\n  \t \n\n```"},
		}
		_, err := Extract(items, 8000, PromptDocMaxBytes)
		assertErrCode(t, err, CodeEmpty)
	})

	t.Run("whitespace_only_attrs_src", func(t *testing.T) {
		items := []Item{
			{ID: "p1", ParentID: "root", Title: "Prompt", Attrs: json.RawMessage(`{"src":"   \n\t  "}`)},
		}
		_, err := Extract(items, 8000, PromptDocMaxBytes)
		assertErrCode(t, err, CodeEmpty)
	})
}

func TestExtractCharAndByteCaps(t *testing.T) {
	t.Run("exact_char_cap_accepted_and_plus_one_refused", func(t *testing.T) {
		exact := strings.Repeat("ä", 4000)
		items := []Item{{ID: "p1", ParentID: "root", Title: "Prompt", Body: "```\n" + exact + "\n```"}}
		got, err := Extract(items, 4000, PromptDocMaxBytes)
		if err != nil {
			t.Fatalf("exact 4000 runes refused: %v", err)
		}
		if got.Chars != 4000 || got.Bytes != 8000 {
			t.Fatalf("got (%d chars, %d bytes), want (4000, 8000)", got.Chars, got.Bytes)
		}

		over := strings.Repeat("ä", 4001)
		itemsOver := []Item{{ID: "p1", ParentID: "root", Title: "Prompt", Body: "```\n" + over + "\n```"}}
		_, err = Extract(itemsOver, 4000, PromptDocMaxBytes)
		assertErrCode(t, err, CodeTooLong)
	})

	t.Run("exact_59KiB_accepted_and_59KiB_plus_1_refused", func(t *testing.T) {
		if PromptDocMaxBytes != 59*1024 {
			t.Fatalf("PromptDocMaxBytes = %d, want %d", PromptDocMaxBytes, 59*1024)
		}
		// 15,104 four-byte runes = 60,416 bytes == 59 KiB exactly (under 20,000 runes)
		exactEmoji := strings.Repeat("😀", PromptDocMaxBytes/4)
		itemsExact := []Item{{ID: "p1", ParentID: "root", Title: "Prompt", Body: "```\n" + exactEmoji + "\n```"}}
		got, err := Extract(itemsExact, 20000, PromptDocMaxBytes)
		if err != nil {
			t.Fatalf("exact 59 KiB refused: %v", err)
		}
		if got.Bytes != PromptDocMaxBytes {
			t.Fatalf("Bytes = %d, want %d", got.Bytes, PromptDocMaxBytes)
		}

		// 1 byte over 59 KiB -> must fail even if caller passes 0 or >59 KiB for maxBytes
		overBytes := exactEmoji + "a"
		itemsOver := []Item{{ID: "p1", ParentID: "root", Title: "Prompt", Body: "```\n" + overBytes + "\n```"}}
		for _, capBytes := range []int{PromptDocMaxBytes, 0, 64 * 1024} {
			_, err := Extract(itemsOver, 20000, capBytes)
			assertErrCode(t, err, CodeTooLong)
		}
	})

	t.Run("smaller_custom_byte_cap_enforced", func(t *testing.T) {
		items := []Item{{ID: "p1", ParentID: "root", Title: "Prompt", Body: "```\n" + strings.Repeat("a", 101) + "\n```"}}
		_, err := Extract(items, 8000, 100)
		assertErrCode(t, err, CodeTooLong)
	})
}
