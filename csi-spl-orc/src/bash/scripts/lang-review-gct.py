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
<json> is {"t": the translation, "s": its source}, each the hub's head and items.
A row per section, translated back: "match" when that equals the source, else
"differs", "added" (the source has none); a failure: "missing" (a source text
with no translation) or the kind of a token (lang_doc_tokens.py) changed in the
text or lost on the way back. A token is sent as a number, so no code leaves the
box. Not checked: a picture's caption (attrs.img_name).
With --translate nothing is checked: the source's text goes the other way, for
do_spl_doctree_translate, which writes it (doc_translate).
"""

import argparse
import collections
import datetime
import html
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
        self.enc, self.dec = to_html, from_html  # doc mode sends its own html

    def translate(self, texts, src, dst):
        """texts (plain, with placeholders) -> their translations, in order"""
        out, chunk, size = [], [], 0
        for t in texts:
            if chunk and (len(chunk) >= _CHUNK_ITEMS or size + len(t) > _CHUNK_CHARS):
                out += self._call(chunk, src, dst)
                chunk, size = [], 0
            chunk.append(t)
            size += len(t)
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
            self.dec(t.get("translatedText", ""))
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


_PIECE_CHARS = 4000
_UNIT_RX = re.compile(r"\n[ \t]*\n|\n|\S{1,500}|[^\S\n]{1,500}")
_STAND_IN_RX = re.compile(r'<span translate="no">\s*\{(\d{1,9})\}\s*</span>')
_KINDS = ("placeholder", "code", "link", "anchor")


def doc_section(item, read, own="", source=""):
    """a section as [(kind, text, target)]: the code of its attrs, its title, its
    body, its picture; in a link the document id own reads as source"""
    attrs = item.get("attrs") or {}
    parts = [[("code", attrs["src"], "")]] if attrs.get("src") else []
    parts += [read(item[f]) for f in ("title", "body") if (item.get(f) or "").strip()]
    if attrs.get("img_http_path"):
        parts.append([("link", attrs["img_http_path"], "")])
    out = []
    for part in parts:
        out += [("prose", "\n\n", "")] if out else []
        for kind, text, to in part:
            if own and kind == "link":
                text, to = text.replace(own, source), to.replace(own, source)
            out.append((kind, text, to))
    return out


def doc_pieces(tokens):
    """[[html, has it words]]: a paragraph, a long one in parts of at most
    _PIECE_CHARS; for token n stands "{n}", which the API leaves alone"""
    pieces, full = [], True
    for n, (kind, text, _) in enumerate(tokens):
        stand_in = f'<span translate="no">{{{n}}}</span>'
        for unit in _UNIT_RX.findall(text) if kind == "prose" else [""]:
            part = html.escape(unit, quote=False) if unit else stand_in
            if full or len(pieces[-1][0]) + len(part) > _PIECE_CHARS:
                pieces.append(["", False])
            pieces[-1][0] += part
            pieces[-1][1] |= any(c.isalpha() for c in unit)
            full = len(unit) > 1 and unit[0] == "\n"
    return pieces


def doc_back(sections, api, src, dst):
    """for each section its (back translation, the numbers of the tokens in it)"""
    pieces = [doc_pieces(tokens) for tokens in sections]
    sent = [p for ps in pieces for p in ps if p[1]]
    for p, got in zip(sent, api.translate([p[0] for p in sent], src, dst)):
        if not got.strip():
            raise ApiError(200, "an empty translation of a text")
        lead, _, tail = p[0].partition(p[0].strip())  # the API may trim a text
        p[0] = lead + got.strip() + tail
    out = []
    for tokens, ps in zip(sections, pieces):
        parts = _STAND_IN_RX.split("".join(p[0] for p in ps))
        kept = [int(n) for n in parts[1::2]]
        parts[::2] = map(html.unescape, parts[::2])
        parts[1::2] = [tokens[n][1] for n in kept]
        out.append(("".join(parts), set(kept)))
    return out


_LEAD_RX = re.compile(
    r"[ \t]*(?:(?:(?:[-*+]|\d{1,9}[.)]|#{1,6}|\[[ xX]\])(?=[ \t]|$)|>)[ \t]*)*"
)
_ALONE_RX = re.compile(r" {4}|\t|\W*$|[ \t]*(?:#|```|~~~|\[[^\]]*\]:)|.*(?:\||  $|\\$)")
_PIPE_RX = re.compile(r"(?<![ \t])[ \t]*\\?\|[ \t]*")


def doc_split(tokens):
    """tokens as [str or [token]]: a str lays the text out (line ends, markers of
    lists, headings and quotes, the | of a table) and is never sent: the API folds
    line ends. Only the lines of one paragraph stay together."""
    text = "".join(t[1] for t in tokens)
    fixed, at, open_above = bytearray(len(text)), 0, False
    for line in re.findall(r"[^\n]*\n|[^\n]+", text):
        body = line.rstrip("\r\n")
        lead, alone = _LEAD_RX.match(body).end(), _ALONE_RX.match(body)
        spans = [m.span() for m in _PIPE_RX.finditer(body)]
        if alone or body[:lead].strip() or not open_above:
            spans.append((-1 if at else 0, lead))
        for a, b in spans:
            fixed[at + a : at + b] = b"\x01" * (b - a)
        at, open_above = at + len(line), not alone
    out, at = [[]], 0
    for kind, part, to in tokens:
        runs = re.finditer(rb"\x00+|\x01+", fixed[at : at + len(part)])
        for a, b in [m.span() for m in runs] if kind == "prose" else [(0, len(part))]:
            if kind == "prose" and fixed[at + a]:
                out += [part[a:b], []]
            else:
                out[-1].append((kind, part[a:b], to))
        at += len(part)
    return out


def doc_translate(t, s, api, read, out):
    """the texts of s for the empty translation t: <out>/plan has a line per
    section (number, item id, outline), <out>/<number>.<title|body> its text"""
    src, rows = {i["id"]: i for i in s["items"]}, [("title", "", s)]
    for i in t["items"]:
        of = (i.get("attrs") or {}).get("translation_of")
        rows.append((i["id"], i.get("outline"), src.get(of, {})))
    with open(os.path.join(out, "plan"), "w", encoding="utf-8") as fh:
        for n, (item, outline, _) in enumerate(rows):
            fh.write(f"{n}\t{item}\t{outline or '-'}\n")
    texts = {
        f"{n}.{f}": doc_split(read(a[f]))
        for n, (_, _, a) in enumerate(rows)
        for f in ("title", "body")
        if (a.get(f) or "").strip()
    }
    sent = [p for parts in texts.values() for p in parts if isinstance(p, list)]
    got = iter(doc_back(sent, api, s["lang"], t["lang"]))
    for name, parts in texts.items():
        text = "".join(p if isinstance(p, str) else next(got)[0] for p in parts)
        with open(os.path.join(out, name), "w", encoding="utf-8", newline="") as fh:
            fh.write(text)
    return 0


def doc_mark(a, b, want, got, kept):
    """(mark, the tokens that differ) of section b, the translation of a"""
    if not a:
        return "added", []
    texts = [(a.get(f) or "", b.get(f) or "") for f in ("title", "body")]
    if any(x.strip() and not y.strip() for x, y in texts):
        return "missing", []
    keys = [(kind, to or text) for kind, text, to in got]
    lost = [k for n, k in enumerate(keys) if k[0] in _KINDS and n not in kept]
    want = collections.Counter((k, to or text) for k, text, to in want if k in _KINDS)
    have = collections.Counter(k for k in keys if k[0] in _KINDS)
    changed = [*(want - have), *(have - want), *lost]
    return (changed[0][0] if changed else ""), [value for _, value in changed]


def doc_rows(t, s, api, read):
    """a row for the title and each section of t, and of s when t has none"""
    src = {i["id"]: i for i in s["items"]}
    pairs = [tuple({"id": "title", "title": d["title"]} for d in (s, t))]
    for item in t["items"]:
        of = (item.get("attrs") or {}).get("translation_of")
        pairs.append((src.pop(of, {}), item))
    pairs += [(i, {}) for i in src.values() if doc_section(i, read)]
    texts = [doc_section(b, read, t["doc_id"], s["doc_id"]) for _, b in pairs]
    rows, backs = [], doc_back(texts, api, t["lang"], s["lang"])
    for (a, b), got, (back, kept) in zip(pairs, texts, backs):
        want = doc_section(a, read)
        source, text = ("".join(x[1] for x in tokens) for tokens in (want, got))
        mark, changed = doc_mark(a, b, want, got, kept)
        mark = mark or ("match" if normalise(back) == normalise(source) else "differs")
        row = {"section": (b or a).get("outline") or (b or a)["id"], "mark": mark}
        row.update(item=b.get("id"), source_item=a.get("id"), changed=changed)
        rows.append(dict(row, source=source, text=text, back=back))
    return rows


def doc_report(args, t, rows):
    """print the marks, write <out-dir>/<run id>.json; the exit code"""
    now = datetime.datetime.now(datetime.timezone.utc)
    run_id = f"{now:%Y%m%dT%H%M%SZ}-{secrets.token_hex(4)}"
    count = collections.Counter(r["mark"] for r in rows)
    failed = sum(count[m] for m in (*_KINDS, "missing"))
    report = {"v": 1, "engine": "gct", "kind": "doc", "run_id": run_id}
    report.update(created_at=f"{now:%Y-%m-%dT%H:%M:%SZ}", project=args.project)
    report.update({k: t[k] for k in ("doc_id", "source_doc_id", "lang", "rev")})
    report.update(item_rev=max(i["rev"] for i in t["items"]), rows=rows)
    report.update(summary=dict(count, rows=len(rows), failed=failed))
    data = json.dumps(report, ensure_ascii=False, indent=1).encode()
    for r in rows:  # no text of the document: it may be private
        print(f"LANG_GCT {r['mark']}\tsection {r['section']}")
    os.makedirs(args.out_dir, mode=0o700, exist_ok=True)
    out = os.path.join(args.out_dir, f"{run_id}.json")
    fd = os.open(out, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(data)
    except OSError:
        os.unlink(out)
        raise
    print(f"LANG_GCT run_id={run_id} doc={t['doc_id']} failed={failed} report={out}")
    return 1 if failed else 0


def doc_main(argv):
    ap = argparse.ArgumentParser()
    for opt in ("--doc", "--out-dir", "--project", "--endpoint"):
        ap.add_argument(opt, required=True)
    ap.add_argument("--translate", action="store_true")
    args = ap.parse_args(argv)
    try:
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # python3 -I
        from lang_doc_tokens import doc_tokens

        with os.fdopen(3, encoding="utf-8") as fd3:
            api = Api(args.endpoint, args.project, fd3.readline().strip())
        api.enc = api.dec = str
        d = work_json("", args.doc)
        if args.translate:
            return doc_translate(d["t"], d["s"], api, doc_tokens, args.out_dir)
        rows = doc_rows(d["t"], d["s"], api, doc_tokens)
        return doc_report(args, d["t"], rows)
    except ApiError as e:
        print(api_error_line(e))
    except OSError as e:
        print(f"lang-review-gct: FATAL {e}")
    except Exception as e:  # 1 says a report exists; its message may hold a text
        line = traceback.extract_tb(e.__traceback__)[-1].lineno
        print(f"lang-review-gct: FATAL {type(e).__name__} at line {line}")
    return 2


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
    try:
        with os.fdopen(3, encoding="utf-8") as fd3:
            header = fd3.readline().strip()
    except OSError:
        header = ""
    api = Api(args.endpoint, args.project, header)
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
    sys.exit((doc_main if sys.argv[1:2] == ["--doc"] else main)(sys.argv[1:]))
