#!/usr/bin/env python3
"""The language check of new WUI text through Google Cloud Translation v3
(SPL-6174, owner HUM-10 msg 36b3ff7f: "google translationd Api 's are now
available - use them - better and cheaper"). Called by
do_spl_lang_review_gct (csi-spl-orc/src/bash/run/spl-lang-review-gct.func.sh).

Usage: lang-review-gct.py --tree <checkout> --locales <dir> --base <rev>
         --out-dir <dir> --project <gcp project> --endpoint <url> [file...]

The "Authorization: Bearer <token>" header line is read ONCE from fd 3 and
kept in memory only: never in argv, the env, a file or the output.

For each non-English locale file (the named ones, else every one that
differs from <base>), the keys it adds or changes against <base>, and the
keys whose en.json source changed, are checked:

- placeholders: the {tokens} of the locale string must equal those of its
  en source. A missing or an extra one is a failure, whatever the API says
  (mark "placeholder").
- reference: a fresh translation en -> <lang> (the placeholders wrapped as
  translate="no", so {name} never comes back as {nimi}).
- back: the written text translated <lang> -> en, for a reader who does not
  know the language.
- mark: "match" when the written text equals the reference after
  normalisation (Unicode NFC, case folded, whitespace collapsed, trailing
  . ! ? : ; ... dropped), else "differs". An exact compare against a fresh
  translation from en is deterministic and needs no similarity threshold,
  which a back-translation compare would; "differs" is a prompt to read the
  row, not a refusal. The author folds the references in by hand.

The report <out-dir>/<run id>.json holds one row per key (file, lang, key,
why, en, text, reference, back, mark) and the summary; the run id is
<UTC yyyymmddThhmmssZ>-<8 hex>. Exit 0 with no placeholder failure, 1 with
one (the report is still written), 2 for a bad call or an API error (no
report; the API's own status and message are printed).

Doc mode (spec 202 section 6.2, SPL-7156), one translated Qto document:
  lang-review-gct.py --doc <json> --out-dir <dir> --project .. --endpoint ..
<json> is {"t": the translation, "s": its source}, as the action read them, the
hidden root item included. One row per section, translated back: "match" when
that equals the source after the normalisation above, else "differs" ("added":
the source has no such section). A failure: a {placeholder}, code, link target
or anchor changed in the text or lost in its back translation (the mark names
it), or a source section with no translation ("missing"). No fence is sent.
Not covered: a code block marked by its indent only is read as prose.
"""

import argparse
import collections
import datetime
import html
import http.client
import importlib.util
import json
import os
import pathlib
import re
import secrets
import subprocess
import sys
import traceback
import unicodedata
import urllib.error
import urllib.parse
import urllib.request

_KEYS_PY = (
    pathlib.Path(__file__).resolve().parents[4]
    / "csi-spl-iac/src/bash/scripts/lang-review-keys.py"
)
_spec = importlib.util.spec_from_file_location("lang_review_keys", _KEYS_PY)
keys_lib = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(keys_lib)

# per request: the API takes at most 1024 strings and about 30k code points
_CHUNK_ITEMS = 100
_CHUNK_CHARS = 20000
_NOTRANSLATE_RX = re.compile(r'<span translate="no">(.*?)</span>', re.S)
_TRAILING_PUNCT = ".!?:;…。"

# doc mode: the text of a section, unit by unit. The named ones a translator
# leaves alone; a fence runs to its closing fence, else to the end. A link is
# its target, whatever stands around it. Every run stops at a character that
# can start the same unit again, so a hostile text costs no quadratic time
_PIECE_CHARS = 4000
_UNIT_RX = re.compile(
    r"(?P<fence>^(?:[ \t>]|(?:[-*+]|\d{1,9}[.)])[ \t])*"
    r"(?P<f>`{3,}(?!`)(?![^\n`]*`)|~{3,})"
    r"[^\n]*(?:\n.*?(?:^[ \t>]*(?P=f)[`~]*[ \t]*$|\Z)|\Z))"
    r"|(?P<gap>\n\s*\n)"
    r"|(?P<code>(?<!`)(?P<t>`+)(?!`)(?:(?!\n[ \t]*\n).)+?(?<!`)(?P=t)(?!`))"
    r"|(?P<anchor><a\s+(?:id|name)=[^<>]*>(?:\s*</a>)?|\{#[^{}\s]+\})"
    r"|(?P<link>\]\(\s*(?P<to><[^<>\n]*>|(?:[^\s()]|\([^\s()]*\))+)"
    r"|^[ ]{0,3}\[[^\]\n]+\]:[ \t]*\S+"
    r"|(?:href|src)\s*=\s*(?:\"(?P<dq>[^\"<>]+)|'(?P<sq>[^'<>]+))"
    r"|https?://(?:[A-Za-z0-9_.~:/?#@!$&*+,;=%-]|\([A-Za-z0-9_.~:/?#@!$&*+,;=%-]*\))*"
    r"(?:[A-Za-z0-9_~/#=&%+*$@-]|\([A-Za-z0-9_.~:/?#@!$&*+,;=%-]*\)))"
    r"|(?P<placeholder>"
    + keys_lib._PLACEHOLDER_RX.pattern
    + r")|(?:(?!https?://)\w){1,200}|.",
    re.S | re.M,
)
_KEEP = {k: k for k in ("placeholder", "code", "link", "anchor")} | {"fence": "code"}


def normalise(text):
    t = unicodedata.normalize("NFC", text).casefold()
    t = " ".join(t.split())
    return t.rstrip(_TRAILING_PUNCT).rstrip()


def to_html(text):
    """text -> html with every {placeholder} marked translate="no" """
    out, pos = [], 0
    for m in keys_lib._PLACEHOLDER_RX.finditer(text):
        out.append(html.escape(text[pos : m.start()], quote=False))
        out.append(
            '<span translate="no">' + html.escape(m.group(0), quote=False) + "</span>"
        )
        pos = m.end()
    out.append(html.escape(text[pos:], quote=False))
    return "".join(out)


def from_html(text):
    return html.unescape(_NOTRANSLATE_RX.sub(r"\1", text))


def git_json(tree, rev, path):
    """the JSON of <rev>:<path>, {} when the file is not there"""
    r = subprocess.run(
        ["git", "-C", tree, "show", f"{rev}:{path}"], capture_output=True
    )
    if r.returncode != 0:
        return {}
    return json.loads(r.stdout)


def work_json(tree, path):
    with open(os.path.join(tree, path), encoding="utf-8") as fh:
        return json.load(fh)


def rows_for(tree, base, path, en_base, en_now):
    """the rows of one locale file: (key, why, en, text) for each key the file
    adds or changes, and each key whose en source changed"""
    old, new = git_json(tree, base, path), work_json(tree, path)
    rows, seen = [], set()
    for k in keys_lib.added_or_changed(old, new):
        seen.add(k)
        why = "new" if keys_lib.lookup(old, k) is keys_lib._MISSING else "changed"
        rows.append((k, why, keys_lib.lookup(en_now, k), keys_lib.lookup(new, k)))
    for k in keys_lib.added_or_changed(en_base, en_now):
        if k in seen:
            continue
        text = keys_lib.lookup(new, k)
        if text is not keys_lib._MISSING:
            rows.append((k, "en-changed", keys_lib.lookup(en_now, k), text))
    return rows


def fatal(line):
    """no report: print the reason, exit 2 (1 is the placeholder failure)"""
    print(line)
    sys.exit(2)


class Api:
    def __init__(self, endpoint, project, header):
        u = urllib.parse.urlsplit(endpoint)
        if u.scheme != "https" and not (
            u.scheme == "http" and u.hostname in ("127.0.0.1", "localhost")
        ):
            fatal(
                f"lang-review-gct: FATAL endpoint {endpoint!r} is not https (http only on 127.0.0.1): the token goes to it"
            )
        self.url = f"{endpoint.rstrip('/')}/v3/projects/{project}/locations/global:translateText"
        name, _, value = header.partition(":")
        if name.strip().lower() != "authorization" or not value.strip():
            fatal(
                "lang-review-gct: FATAL no 'Authorization: Bearer <token>' line on fd 3"
            )
        self.auth = value.strip()
        self.enc, self.size = to_html, len  # of a text; doc mode has its own

    def translate(self, texts, src, dst):
        """texts (plain, with placeholders) -> their translations, in order"""
        out, chunk, size = [], [], 0
        for t in texts:
            if chunk and (
                len(chunk) >= _CHUNK_ITEMS or size + self.size(t) > _CHUNK_CHARS
            ):
                out += self._call(chunk, src, dst)
                chunk, size = [], 0
            chunk.append(t)
            size += self.size(t)
        if chunk:
            out += self._call(chunk, src, dst)
        return out

    def _call(self, chunk, src, dst):
        body = json.dumps(
            {
                "contents": [self.enc(t) for t in chunk],
                "sourceLanguageCode": src,
                "targetLanguageCode": dst,
                "mimeType": "text/html",
            }
        ).encode()
        req = urllib.request.Request(
            self.url,
            data=body,
            headers={"Content-Type": "application/json", "Authorization": self.auth},
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                answer = json.load(r)
        except urllib.error.HTTPError as e:
            raise ApiError(e.code, e.read().decode("utf-8", "replace"))
        except urllib.error.URLError as e:
            raise ApiError(0, str(e.reason))
        got = [
            from_html(t.get("translatedText", ""))
            for t in answer.get("translations", [])
        ]
        if len(got) != len(chunk):
            raise ApiError(200, f"{len(got)} translations for {len(chunk)} strings")
        return got


class ApiError(Exception):
    def __init__(self, code, text):
        super().__init__(f"http {code}")
        self.code, self.text = code, text


def api_error_line(e):
    msg = e.text
    try:
        err = json.loads(e.text).get("error", {})
        msg = f"{err.get('status', '')} {err.get('message', '')}".strip()
    except (ValueError, AttributeError):
        pass
    line = f"lang-review-gct: FATAL Cloud Translation refused: http {e.code}: {msg}"
    if e.code == 403:
        line += (
            " -- the identity needs roles/cloudtranslate.user on the project"
            " (a terraform grant, applied only on the owner's go) and the API"
            " translate.googleapis.com enabled; never another account"
        )
    return line


def changed_locales(tree, base, locales):
    r = subprocess.run(
        ["git", "-C", tree, "diff", "--name-only", base, "--", locales],
        capture_output=True,
        text=True,
        check=True,
    )
    names = [f for f in r.stdout.split() if f.endswith(".json")]
    if f"{locales}/en.json" in names:  # an en change asks every locale
        names = sorted(
            f"{locales}/{n}"
            for n in os.listdir(os.path.join(tree, locales))
            if n.endswith(".json")
        )
    return [f for f in names if not f.endswith("/en.json")]


def check(args, api):
    en_path = f"{args.locales}/en.json"
    en_base, en_now = (
        git_json(args.tree, args.base, en_path),
        work_json(args.tree, en_path),
    )
    files = args.files or changed_locales(args.tree, args.base, args.locales)
    report_rows = []
    for path in files:
        lang = pathlib.Path(path).stem
        rows = [
            r
            for r in rows_for(args.tree, args.base, path, en_base, en_now)
            if isinstance(r[2], str) and isinstance(r[3], str)
        ]
        if not rows:
            continue
        refs = api.translate([r[2] for r in rows], "en", lang)
        backs = api.translate([r[3] for r in rows], lang, "en")
        for (k, why, en, text), ref, back in zip(rows, refs, backs):
            if keys_lib.placeholders(text) != keys_lib.placeholders(en):
                mark = "placeholder"
            elif normalise(text) == normalise(ref):
                mark = "match"
            else:
                mark = "differs"
            report_rows.append(
                {
                    "file": path,
                    "lang": lang,
                    "key": k,
                    "why": why,
                    "en": en,
                    "text": text,
                    "reference": ref,
                    "back": back,
                    "mark": mark,
                }
            )
    return files, report_rows


def doc_html(text):
    def unit(m):
        u = html.escape(m.group(0), quote=False)
        return f'<span translate="no">{u}</span>' if m.lastgroup in _KEEP else u

    return _UNIT_RX.sub(unit, text)


def doc_token(m):
    """(kind, value) of a unit: a fence without its list or quote mark, a link
    as its target, so it counts the same in each form (a definition: whole)"""
    if m.lastgroup == "fence":
        return "code", m.string[m.start("f") : m.end()].strip()
    value = m["to"] or m["dq"] or m["sq"] or m.group(0)
    return _KEEP[m.lastgroup], " ".join(value.split())


def doc_tokens(text):
    """what a translator leaves alone in text: {(kind, value): count}"""
    return collections.Counter(
        doc_token(m) for m in _UNIT_RX.finditer(text) if m.lastgroup in _KEEP
    )


def doc_pieces(text):
    """text cut into [send, piece]: a paragraph, a long one in parts of at most
    _PIECE_CHARS of html; a fence, a gap and a piece with no word stay here"""
    out, size = [], _PIECE_CHARS
    for m in _UNIT_RX.finditer(text):
        u, kind = m.group(0), m.lastgroup
        if kind in ("fence", "gap"):
            out.append([False, u])
            size = _PIECE_CHARS
            continue
        n = len(html.escape(u)) + (29 if kind else 0)  # 29: its span
        if size + n > _PIECE_CHARS:
            out.append([False, ""])
            size = 0
        out[-1][0] |= kind is None and any(c.isalpha() for c in u)
        out[-1][1] += u
        size += n
    return out


def doc_text(item):
    """a section as one markdown text, with the code and picture of its attrs"""
    a = item.get("attrs") or {}
    code, img = a.get("src") or "", a.get("img_http_path") or ""
    # the code first, its fence longer than any in it: no open fence of the
    # body and no line of the code can end it
    fence = "~" * (1 + max([4, *map(len, re.findall("~+", code))]))
    parts = [f"{fence}\n{code}\n{fence}"] if code else []
    parts += [item.get("title") or "", item.get("body") or ""]
    parts += [f"![]({img})"] if img else []
    return "\n\n".join(p for p in parts if p.strip())


def doc_mark(row, src, item):
    """the mark of a section; row gets the tokens that differ, "changed" """
    if not src:
        return "added"
    for f in ("title", "body"):
        if (src.get(f) or "").strip() and not (item.get(f) or "").strip():
            return "missing"
    want, got = doc_tokens(row["source"]), doc_tokens(row["text"])
    changed = list((want - got) + (got - want))
    changed += list(got - doc_tokens(row["back"]))
    row["changed"] = [value for _, value in changed]
    if changed:
        return changed[0][0]
    return "match" if normalise(row["back"]) == normalise(row["source"]) else "differs"


def doc_back(texts, t, s, api):
    """the texts of translation t in the language of its source s"""
    pieces = [doc_pieces(text) for text in texts]
    sent = [p for ps in pieces for p in ps if p[0]]
    got = api.translate([p[1] for p in sent], t["lang"], s["lang"])
    for p, back in zip(sent, got):
        if not back.strip():
            raise ApiError(200, "an empty translation of a text")
        lead, _, tail = p[1].partition(p[1].strip())  # the API may trim a piece
        p[1] = lead + back.strip() + tail
    return ["".join(p[1] for p in ps) for ps in pieces]


def doc_rows(t, s, api):
    """a row for the title and each section of t or, untranslated, of s"""
    src = {i["id"]: i for i in s["items"]}
    pairs = [
        ({"id": "title", "title": s["title"]}, {"id": "title", "title": t["title"]})
    ]
    for it in t["items"]:
        pairs.append((src.pop((it.get("attrs") or {}).get("translation_of"), {}), it))
    pairs += [(i, {}) for i in src.values() if doc_text(i)]
    # a picture's path names its document: the copy's own id is no change
    texts = [doc_text(i).replace(t["doc_id"], s["doc_id"]) for _, i in pairs]
    rows = []
    for (a, b), text, back in zip(pairs, texts, doc_back(texts, t, s, api)):
        row = {"section": (b or a).get("outline") or (b or a)["id"]}
        row.update(item=b.get("id"), source_item=a.get("id"), source=doc_text(a))
        row.update(text=text, back=back)
        rows.append(dict(row, mark=doc_mark(row, a, b)))
    return rows


def doc_report(args, t, rows):
    """write <out-dir>/<run id>.json and print the marks; the exit code"""
    now = datetime.datetime.now(datetime.timezone.utc)
    run_id = f"{now:%Y%m%dT%H%M%SZ}-{secrets.token_hex(4)}"
    count = collections.Counter(r["mark"] for r in rows)
    failed = sum(n for m, n in count.items() if m in _KEEP or m == "missing")
    report = {"v": 1, "engine": "gct", "kind": "doc", "run_id": run_id}
    report.update(created_at=f"{now:%Y-%m-%dT%H:%M:%SZ}", project=args.project)
    report.update({k: t[k] for k in ("doc_id", "source_doc_id", "lang", "rev")})
    report.update(item_rev=max(i["rev"] for i in t["items"]))
    report.update(rows=rows, summary=dict(count, rows=len(rows), failed=failed))
    os.makedirs(args.out_dir, exist_ok=True)
    out = os.path.join(args.out_dir, f"{run_id}.json")
    with open(out, "w", encoding="utf-8") as fh:
        json.dump(report, fh, ensure_ascii=False, indent=1)
    for r in rows:  # no text here: a document may be private
        print(f"LANG_GCT {r['mark']}\tsection {r['section']}")
    print(f"LANG_GCT run_id={run_id} rows={len(rows)} failed={failed} report={out}")
    return 1 if failed else 0


def doc_main(argv):
    ap = argparse.ArgumentParser()
    for opt in ("--doc", "--out-dir", "--project", "--endpoint"):
        ap.add_argument(opt, required=True)
    args = ap.parse_args(argv)
    api = Api(args.endpoint, args.project, read_header())
    api.enc, api.size = doc_html, lambda text: len(doc_html(text))
    try:
        d = work_json("", args.doc)
        return doc_report(args, d["t"], doc_rows(d["t"], d["s"], api))
    except ApiError as e:
        print(api_error_line(e))
    except (OSError, ValueError, KeyError, http.client.HTTPException) as e:
        print(f"lang-review-gct: FATAL {type(e).__name__}: {e}")
    except Exception as e:  # 1 says a report exists; its text may be private
        line = traceback.extract_tb(e.__traceback__)[-1].lineno
        print(f"lang-review-gct: FATAL {type(e).__name__} at line {line}")
    return 2


def read_header():
    """the Authorization line on fd 3, "" when there is none"""
    try:
        with os.fdopen(3, encoding="utf-8") as fd3:
            return fd3.readline().strip()
    except OSError:
        return ""


def main(argv):
    ap = argparse.ArgumentParser()
    for opt in (
        "--tree",
        "--locales",
        "--base",
        "--out-dir",
        "--project",
        "--endpoint",
    ):
        ap.add_argument(opt, required=True)
    ap.add_argument("files", nargs="*")
    args = ap.parse_args(argv)
    args.locales = args.locales.rstrip("/")
    api = Api(args.endpoint, args.project, read_header())
    try:
        base_sha = subprocess.run(
            [
                "git",
                "-C",
                args.tree,
                "rev-parse",
                "--verify",
                f"{args.base}^{{commit}}",
            ],
            capture_output=True,
            text=True,
            check=True,
        ).stdout.strip()
        files, rows = check(args, api)
    except ApiError as e:
        print(api_error_line(e))
        return 2
    except (subprocess.CalledProcessError, OSError, ValueError) as e:
        print(f"lang-review-gct: FATAL {e}")
        return 2
    now = datetime.datetime.now(datetime.timezone.utc)
    run_id = f"{now:%Y%m%dT%H%M%SZ}-{secrets.token_hex(4)}"
    summary = {
        m: sum(r["mark"] == m for r in rows)
        for m in ("match", "differs", "placeholder")
    }
    summary["rows"] = len(rows)
    report = {
        "v": 1,
        "engine": "gct",
        "run_id": run_id,
        "created_at": f"{now:%Y-%m-%dT%H:%M:%SZ}",
        "api": "Cloud Translation v3 translateText",
        "project": args.project,
        "identity": "project-sa",
        "base": args.base,
        "base_sha": base_sha,
        "files": files,
        "judge": "reference = fresh en -> lang translation; match = equal after NFC, casefold, "
        "whitespace collapse, trailing punctuation dropped; placeholder = the {tokens} "
        "differ from en (a failure)",
        "rows": rows,
        "summary": summary,
    }
    os.makedirs(args.out_dir, exist_ok=True)
    out = os.path.join(args.out_dir, f"{run_id}.json")
    with open(out, "w", encoding="utf-8") as fh:
        json.dump(report, fh, ensure_ascii=False, indent=1)
        fh.write("\n")
    for r in rows:
        print(
            f"LANG_GCT {r['mark']}\t{r['file']}\t{r['key']}\ttext={r['text']}\treference={r['reference']}\tback={r['back']}"
        )
    print(
        f"LANG_GCT run_id={run_id} rows={summary['rows']} match={summary['match']} "
        f"differs={summary['differs']} placeholder={summary['placeholder']} report={out}"
    )
    if summary["placeholder"]:
        print(
            "lang-review-gct: FAIL a placeholder differs from en in the rows marked 'placeholder': fix them and run again"
        )
        return 1
    print(f"Lang-review: gct {run_id}")
    return 0


if __name__ == "__main__":
    sys.exit((doc_main if "--doc" in sys.argv else main)(sys.argv[1:]))
