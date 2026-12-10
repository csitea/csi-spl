package promptdoc

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"strings"
	"testing"
)

const testDocUUID = "be6e6b23-420f-4866-b83a-8f3b9d6743c5"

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
	upper := strings.ToUpper(testDocUUID)
	cases := []struct {
		name string
		in   string
		want string
	}{
		{
			name: "1_full_qto_copy_link",
			in:   "https://example.com/workspace/docs?doc=" + testDocUUID + "&view=doc",
			want: testDocUUID,
		},
		{
			name: "2_grid_view_reordered_params_upper_uuid",
			in:   "https://example.com/workspace/docs?view=grid&in=root&doc=" + upper + "&q=ops",
			want: testDocUUID,
		},
		{
			name: "3a_section_anchored_form_a",
			in:   "https://example.com/workspace/docs?doc=" + testDocUUID + "&view=doc#ws-doc-11111111-2222-4333-8444-555555555555",
			want: testDocUUID,
		},
		{
			name: "3b_section_anchored_form_d",
			in:   "https://example.com/workspace/docs?doc=" + testDocUUID + "#1.2-prompt~3f2a91c0",
			want: testDocUUID,
		},
		{
			name: "4a_locale_prefixed_https",
			in:   "https://example.com/fi/workspace/docs?doc=" + testDocUUID + "&view=doc",
			want: testDocUUID,
		},
		{
			name: "4b_locale_prefixed_http_localhost",
			in:   "http://localhost:3000/bg/workspace/docs?doc=" + testDocUUID,
			want: testDocUUID,
		},
		{
			name: "5a_namespaced_link_https",
			in:   "https://example.com/workspace/docs/prompts?doc=" + testDocUUID,
			want: testDocUUID,
		},
		{
			name: "5b_locale_and_nested_namespace_relative",
			in:   "/en/workspace/docs/prompts/ops?doc=" + testDocUUID + "&view=doc",
			want: testDocUUID,
		},
		{
			name: "5c_max_7_namespace_segments",
			in:   "/workspace/docs/a/b/c/d/e/f/g?doc=" + testDocUUID,
			want: testDocUUID,
		},
		{
			name: "6a_relative_path",
			in:   "/workspace/docs?doc=" + testDocUUID,
			want: testDocUUID,
		},
		{
			name: "6b_relative_namespaced_trailing_slash_and_fs_workspace",
			in:   "/workspace/docs/prompts/?doc=" + testDocUUID + "&fs=workspace",
			want: testDocUUID,
		},
		{
			name: "7a_bare_uuid_lowercase",
			in:   testDocUUID,
			want: testDocUUID,
		},
		{
			name: "7b_bare_uuid_uppercase_trimmed",
			in:   "  " + upper + "  ",
			want: testDocUUID,
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got, err := ParseLink(tc.in)
			if err != nil {
				t.Fatalf("ParseLink(%q) unexpected error: %v", tc.in, err)
			}
			if got != tc.want {
				t.Fatalf("ParseLink(%q) = %q, want %q", tc.in, got, tc.want)
			}
		})
	}
}

func TestParseLinkRefusals(t *testing.T) {
	cases := []struct {
		name string
		in   string
	}{
		{"blank", ""},
		{"spaces_only", "   \t  "},
		{"short_8hex_bare", "be6e6b23"},
		{"short_8hex_in_url", "https://example.com/workspace/docs?doc=be6e6b23"},
		{"dashless_32hex", "be6e6b23420f4866b83a8f3b9d6743c5"},
		{"urn_uuid", "urn:uuid:" + testDocUUID},
		{"non_uuid_doc_param", "/workspace/docs?doc=not-a-uuid"},
		{"empty_doc_param", "/workspace/docs?doc="},
		{"missing_doc_param", "/workspace/docs?view=doc"},
		{"multiple_doc_params", "/workspace/docs?doc=" + testDocUUID + "&doc=11111111-1111-1111-1111-111111111111"},
		{"empty_path", "https://example.com?doc=" + testDocUUID},
		{"userinfo_in_url", "https://user:pass@example.com/workspace/docs?doc=" + testDocUUID},
		{"topic_path", "https://example.com/t/" + testDocUUID},
		{"message_path", "/m/" + testDocUUID},
		{"issues_path", "/issues?doc=" + testDocUUID},
		{"short_docs_path", "/docs?doc=" + testDocUUID},
		{"api_v1_path", "/v1/workspace/docs?doc=" + testDocUUID},
		{"non_locale_prefix", "/foo/workspace/docs?doc=" + testDocUUID},
		{"two_prefixes", "/en/fi/workspace/docs?doc=" + testDocUUID},
		{"repo_namespace_path", "/workspace/docs/repo?doc=" + testDocUUID},
		{"repo_nested_namespace_path", "https://example.com/workspace/docs/repo/sys?doc=" + testDocUUID},
		{"locale_repo_namespace_path", "/en/workspace/docs/repo?doc=" + testDocUUID},
		{"fs_repo_query", "/workspace/docs?doc=" + testDocUUID + "&fs=repo"},
		{"fs_repo_upper_query", "https://example.com/workspace/docs/prompts?doc=" + testDocUUID + "&fs=REPO"},
		{"fs_unknown_query", "/workspace/docs?doc=" + testDocUUID + "&fs=other"},
		{"encoded_repo_segment", "/workspace/docs/%72epo?doc=" + testDocUUID},
		{"encoded_slash_segment", "/workspace/docs/a%2Fb?doc=" + testDocUUID},
		{"dotdot_segment", "/workspace/docs/../t?doc=" + testDocUUID},
		{"file_extension_segment", "/workspace/docs/notes.md?doc=" + testDocUUID},
		{"double_slash_namespace", "/workspace/docs//prompts?doc=" + testDocUUID},
		{"too_many_namespace_segments", "/workspace/docs/a/b/c/d/e/f/g/h?doc=" + testDocUUID},
		{"javascript_scheme", "javascript:alert(1)"},
		{"data_scheme", "data:text/plain,/workspace/docs?doc=" + testDocUUID},
		{"ftp_scheme", "ftp://example.com/workspace/docs?doc=" + testDocUUID},
		{"file_scheme", "file:///workspace/docs?doc=" + testDocUUID},
		{"protocol_relative", "//example.com/workspace/docs?doc=" + testDocUUID},
		{"https_empty_host", "https:///workspace/docs?doc=" + testDocUUID},
		{"relative_without_leading_slash", "workspace/docs?doc=" + testDocUUID},
		{"multiline_prose_before", "Use this prompt:\nhttps://example.com/workspace/docs?doc=" + testDocUUID},
		{"multiline_prose_after", "https://example.com/workspace/docs?doc=" + testDocUUID + "\nExtra line"},
		{"single_line_prose", "See https://example.com/workspace/docs?doc=" + testDocUUID},
		{"invalid_query_escape", "/workspace/docs?doc=%ZZ"},
		{"control_char", "/workspace/docs?doc=" + testDocUUID + "\x00"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got, err := ParseLink(tc.in)
			if got != "" {
				t.Fatalf("ParseLink(%q) returned docID %q on refusal", tc.in, got)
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
