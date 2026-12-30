package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"os"
	"regexp"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/i18n"
)

// A Qto document in other languages (spec 202 section 4.3, row C1, SPL-7156),
// over the hub's translation routes (internal/hub/wsdoc_translation.go).

const dtTranslationsUsage = "usage: spool doctree translations <doc>"
const dtTranslationAddUsage = "usage: spool doctree translation-add <doc> <lang> [made_by]"
const dtTranslationSetUsage = "usage: spool doctree translation-set <doc> <lang> state=<s> | check=<run id>:<rev>:<item rev> | confirm"

// dtReadVerbs send $SPOOL_DOCTREE_LOCALE. By verb, not by method: edit and add
// first read the item they write, from the document named, not a translation.
var dtReadVerbs = map[string]bool{"list": true, "nodes": true, "head": true, "read": true, "export": true,
	"asset-get": true, "tags": true, "translations": true}

type dtReadKey struct{}

// dtLocale is $SPOOL_DOCTREE_LOCALE on a read verb, "" on a write verb; a
// code the hub does not have is an error on both.
func dtLocale(ctx context.Context) (string, error) {
	v := os.Getenv("SPOOL_DOCTREE_LOCALE")
	lang, err := dtLang(v)
	if err != nil && v != "" {
		return "", fmt.Errorf("SPOOL_DOCTREE_LOCALE: %w", err)
	}
	if ctx.Value(dtReadKey{}) == nil {
		return "", nil
	}
	return lang, nil // "" when it is unset
}

// dtLang is code as the hub spells it (fi-FI -> fi).
func dtLang(code string) (string, error) {
	if lang := i18n.Normalize(code); lang != "" {
		return lang, nil
	}
	return "", fmt.Errorf("%q is not a language code, one of %s", code, strings.Join(i18n.Supported, ", "))
}

func dtTranslations(ctx context.Context, cfg *config.Config, args []string) error {
	pos, err := newDTFlags("translations", dtTranslationsUsage).parse(args, 1, 1)
	if err != nil {
		return err
	}
	return dtRun(ctx, cfg, func(c *dtClient) ([]byte, error) {
		return c.json(ctx, http.MethodGet, dtDoc(pos[0])+"/translations", nil, nil)
	})
}

// dtTranslationAdd: without made_by the hub takes the caller's kind.
func dtTranslationAdd(ctx context.Context, cfg *config.Config, args []string) error {
	pos, err := newDTFlags("translation-add", dtTranslationAddUsage).parse(args, 2, 3)
	if err != nil {
		return err
	}
	lang, err := dtLang(pos[1])
	if err != nil {
		return err
	}
	in := map[string]any{"lang": lang}
	if len(pos) == 3 {
		in["made_by"] = pos[2]
	}
	return dtRun(ctx, cfg, func(c *dtClient) ([]byte, error) {
		return c.json(ctx, http.MethodPost, dtDoc(pos[0])+"/translations", in, nil)
	})
}

func dtTranslationSet(ctx context.Context, cfg *config.Config, args []string) error {
	pos, err := newDTFlags("translation-set", dtTranslationSetUsage).parse(args, 3, 3)
	if err != nil {
		return err
	}
	lang, err := dtLang(pos[1])
	if err != nil {
		return err
	}
	in, err := dtTranslationChange(pos[2])
	if err != nil {
		return err
	}
	return dtRun(ctx, cfg, func(c *dtClient) ([]byte, error) {
		return c.json(ctx, http.MethodPatch, dtDoc(pos[0])+"/translations/"+url.PathEscape(lang), in, nil)
	})
}

// dtCheckRe is check=<run id>:<rev>:<item rev>; the run id may hold colons.
var dtCheckRe = regexp.MustCompile(`^check=(.+):(0|[1-9][0-9]{0,17}):(0|[1-9][0-9]{0,17})$`)

// dtTranslationChange is the PATCH body of translation-set's last argument.
func dtTranslationChange(arg string) (map[string]any, error) {
	if arg == "confirm" {
		return map[string]any{"confirm": true}, nil
	}
	if state, ok := strings.CutPrefix(arg, "state="); ok && state != "" {
		return map[string]any{"state": state}, nil
	}
	if m := dtCheckRe.FindStringSubmatch(arg); m != nil {
		return map[string]any{"check_run": m[1], "check_rev": json.Number(m[2]), "check_item_rev": json.Number(m[3])}, nil
	}
	return nil, fmt.Errorf("translation-set: %q is not a change; %s", arg, dtTranslationSetUsage)
}
