#!/usr/bin/env python3
"""The text of a Qto document as prose and the tokens a translator leaves alone
(spec 202 section 6.2, SPL-7156). One public function:

  doc_tokens(text) -> [(kind, text, target), ...], in order; the texts joined
  give the input back byte for byte. kind: prose, code, link, anchor,
  placeholder. target: where a link goes, as written (its escapes and entities
  read, "http://" or "mailto:" added to a bare name or address), else "".

A link token is the part that holds the target: "](u1)" (its label is prose),
"][a]" with the target of the definition of a, a whole <...>, a bare URL, a
definition "[a]: u1", an html tag up to its href or src. A title is prose.

Two passes, both the rules of markdown-it 15 as md() of
csi-spl-wui/src/utils/markdown.mjs sets it up (html off, linkify on), so what
the page draws as code or as a link is a token here. Blocks reads the lines
(quotes, lists, fences, indented code, tables, definitions), Inline the text
of one block, from left to right.

Not covered, by name:
- html <code> and <pre> are prose; an html comment or block is read as text,
  so markdown in it gives tokens the page may not draw
- a URL that is the label of a link is prose, the link's own target is kept
- what markdown-it does not link is prose: https://{host}/a, https://$HOST/a
- a placeholder or {#anchor} with another token in its braces is prose
- code or a <...> link in the label of a picture is a token, the page draws
  the label as plain text
- a table cell behind the last column of its head is prose: no page draws it
- a bare name or address (www.e.com) next to a *, _, ~~ or ++ may end otherwise
  than on the page; footnotes "[^1]" are prose
- quotes and lists nested over 20 deep are read line by line; a definition
  over 8 lines, a label over 999 characters is none
"""

import bisect
import html
import importlib.util
import pathlib
import re
import unicodedata

_KEYS_PY = (
    pathlib.Path(__file__).resolve().parents[4]
    / "csi-spl-iac/src/bash/scripts/lang-review-keys.py"
)
_spec = importlib.util.spec_from_file_location("lang_review_keys", _KEYS_PY)
keys_lib = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(keys_lib)

_MAX_LEVEL = 20  # maxNesting of md()
_DEF_LINES = 8
_KINDS = ("code", "link", "anchor")
_SPACE = re.compile(r"[ \t\n]*")
_LINE = re.compile(r"([^\r\n]*)(\r\n?|\n|\Z)")
_OPEN = re.compile(
    r"(?P<fence>`{3,}(?=[^`]*\Z)|~{3,})|(?P<quote>>)"
    r"|(?P<rule>(?P<r>[-*_])[ \t]*(?:(?P=r)[ \t]*){2,}\Z)"
    r"|(?P<item>(?:[-*+]|[0-9]{1,9}[.)])(?=[ \t]|\Z))|(?P<head>#{1,6}(?=[ \t]|\Z))"
)
_CLOSE = re.compile(r"(`+|~+)[ \t]*\Z")
_UNDERLINE = re.compile(r"(?:=+|-+)[ \t]*\Z")
_DELIMS = re.compile(
    r"(?!-[ \t]|.\Z)\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*\Z"
)
_TITLE = (
    r"""(?:[ \t\n]+(?P<title>"[^"\\]*(?:\\.[^"\\]*)*"|'[^'\\]*(?:\\.[^'\\]*)*'"""
    r"""|\([^()\\]*(?:\\.[^()\\]*)*\)))?"""
)
_LABEL = re.compile(r"\[((?:[^\[\]\\]|\\.){0,999})\]", re.S)
_ANGLE = re.compile(r"<((?:[^<>\n\\]|\\.)*)>")
_PARENS = re.compile(r"\\[^\x00-\x20\x7f]|[()]|[\x00-\x20\x7f]+|\Z")
_DEF_LINE = re.compile(r"\[[^\[\]\\]+\]:[ \t]*[^ \t]")
_DEF_END = re.compile(_TITLE + r"[ \t]*(\n|\Z)", re.S)
_LINK_END = re.compile(_TITLE + r"[ \t\n]*\)", re.S)
_ENTITY = r"&(?:#x[0-9a-f]{1,6}|#[0-9]{1,7}|[a-z][a-z0-9]{1,31});"
_ESCAPED = re.compile(r"\\([!-/:-@\[-`{-~])|" + _ENTITY, re.I)


def _chars(*kinds):
    """the characters of these Unicode categories, as the inside of a [...]"""
    return "".join(
        f"\\u{c:04x}"
        for c in range(0x10000)
        if unicodedata.category(chr(c))[:2] in kinds
    )


# the patterns of linkify-it 6 (build/index.mjs), under the same names
_ZC = _chars("Zs", "Zl", "Zp", "Cc")
_ZPC = _ZC + _chars("Pc", "Pd", "Ps", "Pe", "Pi", "Pf", "Po")
_SEP = "><\uff5c"
_LETTER = f"[^{_ZPC}{_SEP}]"
_NAME = f"(?:xn--[a-z0-9-]{{1,59}}|{_LETTER}(?:(?:-|{_LETTER}){{0,61}}{_LETTER})?)"
_ROOT = f"(?:xn--[a-z0-9-]{{1,59}}|{_LETTER}{{1,63}})"
_TLD = (
    "(?:biz|com|edu|gov|net|org|pro|web|xxx|aero|asia|coop|info|museum|name|shop|рф"
    "|a[cdefgilmnoqrstuwxz]|b[abdefghijmnorstvwyz]|c[acdfghiklmnoruvwxyz]|d[ejkmoz]"
    "|e[cegrstu]|f[ijkmor]|g[abdefghilmnpqrstuwy]|h[kmnrtu]|i[delmnoqrst]|j[emop]"
    "|k[eghimnprwyz]|l[abcikrstuvy]|m[acdeghklmnopqrstuvwxyz]|n[acefgilopruz]|om"
    "|p[aefghklmnrstwy]|qa|r[eosuw]|s[abcdeghijklmnortuvxyz]|t[cdfghjklmnortvwz]"
    "|u[agksyz]|v[aceginu]|w[fs]|y[et]|z[amw]|xn--[a-z0-9-]{1,59})"
)
_PORT = "(?::[0-9]{1,5})?"
_END = rf"(?=\Z|[{_ZPC}{_SEP}])(?!-|_|:\d|\.-|\.(?!\Z|[{_ZPC}]))"
_IP6 = r"\[[0-9a-f:.]*:[0-9a-f:.]*\]"


def _pair(a, z, depth=4):
    """a ... z with no space in it, and pairs of the same in it"""
    run = f"[^{_ZC}\\{a}\\{z}]{{0,1000}}"
    inner = f"\\{a}{run}\\{z}"
    for _ in range(depth - 1):
        inner = f"\\{a}{run}(?:{inner}{run}){{0,1000}}\\{z}"
    return inner


_PATH = (
    f"(?:[/?#](?:{_pair('[', ']')}|{_pair('(', ')')}|{_pair('{', '}')}"
    f"|\"[^{_ZC}\"]{{1,100}}\"|'[^{_ZC}']{{1,100}}'|'(?={_LETTER}|-)"
    rf"|\.{{2,20}}:?[a-z0-9%/&]|\.(?![{_ZC}.]|\Z)|-{{1,20}}|[,;](?![{_ZC}]|\Z)"
    rf"|!{{1,20}}(?![{_ZC}!]|\Z)|\?(?![{_ZC}?]|\Z)|[\\/:%@#&=_~*]|{_LETTER}"
    "){1,10000}|/)?"
)
_WEB = f"//(?:{_IP6}|(?:{_NAME}\\.){{0,10}}{_NAME}){_PORT}{_END}{_PATH}"
_MAIL = r"[-!#$%&'*+/=?^_`{|}~a-z0-9]"
_MAIL = rf"{_MAIL}(?:{_MAIL}|\.(?={_MAIL})){{0,63}}"
_SCHEMED = re.compile(
    rf"(?<![^{_ZPC}{_SEP}]|_)(?:(?:https?|ftp):{_WEB}"
    rf"|mailto:{_MAIL}@(?:{_NAME}\.){{0,4}}{_NAME}{_END}"
    rf"|(?<![:/])//(?:localhost|{_IP6}|(?:{_NAME}\.){{1,10}}{_ROOT}){_PORT}{_END}{_PATH})",
    re.I,
)
_HOST = re.compile(
    rf"(?<![^{_ZPC}$+<=>^`|\uff5c]|[.:/_@-])(?![$+=^`|])"
    rf"(?:{_NAME}\.){{1,10}}{_TLD}{_END}{_PATH}",
    re.I,
)
_AT = re.compile(rf"@(?:{_NAME}\.){{1,4}}{_ROOT}{_END}", re.I)
_BEFORE_AT = re.compile(rf"(?:\A|[{_ZC}{_SEP}\"(])({_MAIL})\Z", re.I)

_STOP = re.compile(
    rf"\\[^ \n]?|`+|<|!?\[|\]|{_ENTITY}"
    rf"|(?:(?<![a-z0-9.+-])|(?<=\+\+)|(?<=\\[a-z0-9.+-]))(?:https?|ftp):{_WEB}",
    re.I,
)
_AUTO = re.compile(
    r"<(?:([a-z][a-z0-9+.-]{1,31}:[^<>\x00-\x20]*)"
    r"|([a-z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-z0-9-]+(?:\.[a-z0-9-]+)*))>",
    re.I,
)
_TAG = re.compile(r"<[a-z][^<>]*>", re.I)
_ATTR = re.compile(
    r"\s(?:(?:id|name)|(href|src))\s*=\s*(\"[^\"]*\"|'[^']*'|[^\s\"'>]+)", re.I
)
_END_A = re.compile(r"\s*</a>", re.I)
_BRACES = re.compile(r"(?P<anchor>\{#[^{}\s]+\})|" + keys_lib._PLACEHOLDER_RX.pattern)


def _plain(s):
    """a link target with its escapes and entities read"""
    return _ESCAPED.sub(lambda m: m[1] or html.unescape(m[0]), s)


def _key(label):
    return " ".join(label.split()).lower().upper()


def _ends(text, start=0):
    """{offset: where a link destination ends that starts there}, for each
    offset behind a "(" or a space (and start); none for one that ends inside
    a pair of parentheses"""
    ends, opened = {}, []
    for m in _PARENS.finditer(text, start):
        if m[0] == "(":
            opened.append(m.end())
        elif m[0] == ")" and opened:
            ends[opened.pop()] = m.start()
        elif m[0][:1] != "\\":
            ends.setdefault(opened[-1] if opened else start, m.start())
            if m[0] != ")":
                opened, start = [], m.end()
    return ends


def _destination(text, pos, ends):
    """(end, target) of the link destination at pos, None when there is none"""
    if text.startswith("<", pos):
        m = _ANGLE.match(text, pos)
        return m and (m.end(), _plain(m[1]))
    end = ends.get(pos, pos)
    return (end, _plain(text[pos:end])) if end > pos else None


class _Blocks:
    """the first pass. Of line i: P the offset of its first character that is
    no space, E of its end, C the column of P in its container, A in the line.
    leaves: a (start, end, kind, target) token or the [(start, end)] lines of
    a text; refs: the definitions"""

    def __init__(self, src):
        self.src, self.leaves, self.refs = src, [], {}
        self.P, self.E, self.C, self.A = [], [], [], []
        for i, m in enumerate(_LINE.finditer(src)):
            self.P.append(m.start())
            self.E.append(m.end(1))
            self.A.append(0)
            self.C.append(0)
            self.C[i] = self._step(i, 0)
        self.indent, self.outer = 0, -1
        self.read(0, len(self.P), 0)

    def _step(self, i, n):
        """over a mark of n characters and the space behind it; its width"""
        pos, a = self.P[i] + n, self.A[i] + n
        col = a
        while pos < self.E[i] and self.src[pos] in " \t":
            col += 4 - col % 4 if self.src[pos] == "\t" else 1
            pos += 1
        self.P[i], self.A[i] = pos, col
        return col - a

    def _match(self, rx, i):
        return rx.match(self.src, self.P[i], self.E[i])

    def _blank(self, i):
        return self.P[i] >= self.E[i]

    def _opens(self, i, in_text=False):
        """the match of the block that opens on line i, None for a text; in_text:
        only one that ends a paragraph"""
        m = self._match(_OPEN, i)
        if not m or m.lastgroup != "item":
            return m
        if self.outer >= 0 and self.outer + 4 <= self.C[i] < self.indent:
            return None
        if in_text and self.C[i] >= self.indent:
            empty = not self.src[m.end() : self.E[i]].strip(" \t")
            if empty or (m[0][0].isdigit() and int(m[0][:-1]) != 1):
                return None
        return m

    def _cells(self, i):
        """the (start, end) of the cells of a table row"""
        line = self.src[self.P[i] : self.E[i]].rstrip(" \t")
        cuts = [-1] + [m.start() for m in re.finditer(r"(?<!\\)\|", line)] + [len(line)]
        cells = [(a + 1, b) for a, b in zip(cuts, cuts[1:])]
        cells = cells[cells[0][0] == cells[0][1] :]
        if cells and cells[-1][0] == cells[-1][1]:
            cells.pop()
        return [(self.P[i] + a, self.P[i] + b) for a, b in cells]

    def _table(self, i, end):
        if i + 1 >= end or not 0 <= self.C[i + 1] - self.indent < 4:
            return False
        m = self._match(_DELIMS, i + 1)
        if not m or self.src.find("|", self.P[i], self.E[i]) < 0:
            return False
        return len(re.findall("-+", m[0])) == len(self._cells(i))

    def read(self, i, end, level):
        """the blocks of one container from line i on; the line behind it"""
        while True:
            while i < end and self._blank(i):
                i += 1
            if i >= end or self.C[i] < self.indent:
                return i
            if level >= _MAX_LEVEL:
                self.leaves += [[(self.P[k], self.E[k])] for k in range(i, end)]
                return end
            code = self.C[i] - self.indent >= 4
            if not code and self._table(i, end):
                i = self._rows(i, end)
                continue
            m = None if code else self._opens(i)
            kind = "indented" if code else m.lastgroup if m else "text"
            i = getattr(self, "_" + kind)(i, end, level, m)

    def _rows(self, i, end):
        head = self._cells(i)
        self.leaves += [[c] for c in head]
        i += 2
        while i < end and not self._blank(i) and 0 <= self.C[i] - self.indent < 4:
            if self._opens(i):
                break
            self.leaves += [[c] for c in self._cells(i)[: len(head)]]
            i += 1
        return i

    def _code(self, i, last):
        self.leaves.append((self.P[i], self.E[last], "code", ""))
        return last + 1

    def _indented(self, i, end, _level, _m):
        last = k = i
        while k < end and (self._blank(k) or self.C[k] - self.indent >= 4):
            last = last if self._blank(k) else k
            k += 1
        return self._code(i, last)

    def _fence(self, i, end, _level, m):
        for k in range(i + 1, end):
            if not self._blank(k) and self.C[k] < self.indent:
                return self._code(i, k - 1)
            c = self._match(_CLOSE, k)
            if c and c[1].startswith(m[0]) and self.C[k] - self.indent < 4:
                return self._code(i, k)
        return self._code(i, end - 1)

    def _rule(self, i, _end, _level, _m):
        return i + 1

    def _head(self, i, _end, _level, m):
        self.leaves.append([(m.end(), self.E[i])])
        return i + 1

    def _quote(self, i, end, level, _m):
        saved, k, empty = [], i, False
        while k < end and not self._blank(k):
            old = (self.P[k], self.C[k], self.A[k])
            if self.src[self.P[k]] == ">" and self.C[k] >= self.indent:
                self.C[k] = max(self._step(k, 1) - 1, 0)
                empty = self._blank(k)
            elif empty or (self.C[k] - self.indent < 4 and self._opens(k)):
                break
            else:
                self.C[k] = -1  # it goes on with the paragraph, if one is open
            saved.append(old)
            k += 1
        indent, self.indent = self.indent, 0
        k = self.read(i, k, level + 1)
        self.indent = indent
        for n, old in enumerate(saved, i):
            self.P[n], self.C[n], self.A[n] = old
        return k

    def _item(self, i, end, level, m):
        mark = m[0][-1]
        while m and m.lastgroup == "item" and m[0][-1] == mark:
            old, indents = (self.P[i], self.C[i], self.A[i]), (self.indent, self.outer)
            n = len(m[0])
            gap = self._step(i, n)
            self.C[i] += n + gap
            wide = 1 if self._blank(i) or gap > 4 else gap
            self.outer, self.indent = self.indent, old[1] + n + wide
            if self._blank(i) and (i + 1 >= end or self._blank(i + 1)):
                k = min(i + 2, end)
            else:
                k = self.read(i, end, level + 2)
            self.indent, self.outer = indents
            self.P[i], self.C[i], self.A[i] = old
            i = k
            if i >= end or not 0 <= self.C[i] - self.indent < 4:
                break
            m = None if self._blank(i) else self._opens(i)
        return i

    def _until(self, i, end):
        """the line behind the paragraph that starts on line i"""
        k = i + 1
        while k < end and not self._blank(k):
            if 0 <= self.C[k] < self.indent + 4 and (
                self._underline(k) or self._opens(k, True) or self._table(k, end)
            ):
                break
            k += 1
        return k

    def _underline(self, k):
        return self.C[k] >= self.indent and self._match(_UNDERLINE, k)

    def _lines(self, i, k):
        return [(self.P[n], self.E[n]) for n in range(i, k)]

    def _text(self, i, end, _level, _m):
        if self.src[self.P[i]] == "[":
            k = i + 1  # one line is enough, but for a title on the next one
            if not self._match(_DEF_LINE, i) or self._title_on(k, end):
                k = self._until(i, min(end, i + _DEF_LINES))
            lines = self._lines(i, k)
            used = self._definition(_Text(self.src, lines))
            if used:
                return i + used
        k = self._until(i, end)
        self.leaves.append(self._lines(i, k))
        return k + 1 if k < end and self._underline(k) else k

    def _title_on(self, k, end):
        return k < end and self.src[self.P[k] : self.P[k] + 1] in ("'", '"', "(")

    def _definition(self, t):
        """the lines that "[label]: target title" takes, 0 when t starts with none"""
        m = _LABEL.match(t.text)
        if not m or not m[1].strip() or t.text[m.end() : m.end() + 1] != ":":
            return 0
        pos = _SPACE.match(t.text, m.end() + 1).end()
        found = _destination(t.text, pos, _ends(t.text, pos))
        stop = found and _DEF_END.match(t.text, found[0])
        if not stop:
            return 0
        self.refs.setdefault(_key(m[1]), found[1])
        self.leaves.append((*t.span(0, found[0]), "link", found[1]))
        return t.text.count("\n", 0, stop.end()) + (not stop[2])


class _Text:
    """the second pass: the text of one block, its lines without the marks of
    their containers"""

    def __init__(self, src, lines):
        self.lines, self.offsets, n = lines, [], 0
        for a, b in lines:
            self.offsets.append(n)
            n += b - a + 1
        self.text = "\n".join(src[a:b] for a, b in lines)

    def span(self, a, b):
        """text[a:b] as offsets in the source"""
        i = bisect.bisect_right(self.offsets, a) - 1
        k = bisect.bisect_right(self.offsets, b - 1) - 1
        first, last = self.lines[i][0], self.lines[k][0]
        return first + a - self.offsets[i], last + b - self.offsets[k]

    def tokens(self, refs):
        """the tokens but the braces, in order, as leaves of _Blocks"""
        self.refs, self.found, self.labels = refs, [], []
        self.open, self.dead = [], 0  # the "[" seen, how many no link may use
        self.ticks, self.ends = {}, _ends(self.text)
        for m in re.finditer("`+", self.text):
            self.ticks.setdefault(len(m[0]), []).append(m.start())
        pos = 0
        while m := _STOP.search(self.text, pos):
            pos = self._at(m)
        self._names()
        return [(*self.span(a, b), k, t) for a, b, k, t in self.found if k in _KINDS]

    def _add(self, a, b, kind, target=""):
        """a token, or an escape: only a cut in the text"""
        self.found.append((a, b, kind, target))
        return b

    def _at(self, m):
        """read what starts at m; where to go on"""
        a, b, c = m.start(), m.end(), m[0][0]
        if c == "`":
            runs = self.ticks.get(b - a, [])
            k = bisect.bisect_left(runs, b)
            return self._add(a, runs[k] + b - a, "code") if k < len(runs) else b
        if c == "<":
            return self._angle(a)
        if c in "![":
            self.open.append((a, b, c == "!"))
            return b
        if c == "]":
            return self._close(a)
        if c in "\\&":
            return self._add(a, b, "escape") if a + 1 < len(self.text) else b
        end = b - len(m[0]) + len(m[0].rstrip("*"))
        return self._add(a, end, "url", m[0].rstrip("*"))

    def _angle(self, a):
        m = _AUTO.match(self.text, a)
        if m:
            return self._add(a, m.end(), "link", m[1] or "mailto:" + m[2])
        m = _TAG.match(self.text, a)
        attrs = list(_ATTR.finditer(m[0])) if m else []
        if not attrs:
            return a + 1
        end = m.end()
        if not any(t[1] for t in attrs) and (e := _END_A.match(self.text, end)):
            end = e.end()
        cuts = [a] + [a + t.end() for t in attrs[:-1]] + [end]
        for t, b, e in zip(attrs, cuts, cuts[1:]):
            to = _plain(t[2].strip("\"'")) if t[1] else ""
            self._add(b, e, "link" if t[1] else "anchor", to)
        return end

    def _close(self, p):
        """the "]" at p: a link when its "[" is one's and a target follows"""
        if not self.open:
            return p + 1
        a, label, image = self.open.pop()
        usable = image or len(self.open) >= self.dead
        self.dead = min(self.dead, len(self.open))
        tail = self._tail(label, p) if usable else None
        if not tail:
            return p + 1
        end, target, whole = tail
        if not image:
            self.dead = len(self.open)
        while self.labels and self.labels[-1][0] >= a:
            self.labels.pop()
        self.labels.append((a, p))
        if whole and not (self.found and self.found[-1][1] > a):
            p = a  # the label is the name of the definition: no prose
        return self._add(p, end, "link", target)

    def _tail(self, label, p):
        """(end, target, is the label the name) of the link closed at p"""
        text, q = self.text, p + 1
        if text.startswith("(", q):
            to = _SPACE.match(text, q + 1).end()
            if text.startswith(")", to):
                return to + 1, "", False
            found = _destination(text, to, self.ends)
            m = found and _LINK_END.match(text, found[0])
            if m:
                return found[0] if m["title"] else m.end(), found[1], False
        if not self.refs:
            return None
        m = _LABEL.match(text, q)
        named = m and m[1]
        if not named and p - label > 999:
            return None
        key = _key(named or text[label:p])
        if key not in self.refs:
            return None
        return m.end() if m else q, self.refs[key], not named

    def _names(self):
        """the bare URLs, names and addresses in what is left between the
        tokens; none in the label of a link"""
        out, pos = [], 0
        any_bare = next(_bare(self.text), None)  # as markdown-it asks first
        for a, b, kind, target in [*self.found, (len(self.text),) * 2 + ("", "")]:
            # none right behind an escape or an entity, as markdown-it has it
            cut = bool(out) and out[-1][1:3] == (pos, "escape")
            for x, y, to in _bare(self.text[pos:a]) if any_bare else ():
                if x + (not cut) and not self._in_label(pos + x):
                    out.append((pos + x, pos + y, "link", to))
            pos = b
            if kind != "url":
                out.append((a, b, kind, target))
            elif not self._in_label(a):
                out.append((a, b, "link", target))
        self.found = out

    def _in_label(self, pos):
        k = bisect.bisect_right(self.labels, (pos, len(self.text))) - 1
        return k >= 0 and pos < self.labels[k][1]


def _bare(s):
    """the (start, end, target) of the links linkify-it finds in s"""
    found = []
    if "//" in s or "ailto:" in s.lower():
        found += [(m.start(), -m.end(), m[0]) for m in _SCHEMED.finditer(s)]
    if "." in s:
        found += [(m.start(), -m.end(), "http://" + m[0]) for m in _HOST.finditer(s)]
    for m in _AT.finditer(s) if "@" in s else ():
        at = m.start()
        name = _BEFORE_AT.search(s[max(at - 65, 0) : at])
        if name:
            a = at - len(name[1])
            found.append((a, -m.end(), "mailto:" + s[a : m.end()]))
    pos = 0
    for a, b, target in sorted(found):
        if a >= pos:
            yield a, -b, target
            pos = -b


def doc_tokens(text):
    """[(kind, text, target)] of a document's text; see the top of this file"""
    blocks, out, pos = _Blocks(text), [], 0
    for leaf in [*blocks.leaves, (len(text), len(text), "", "")]:
        found = [leaf]
        if isinstance(leaf, list):
            found = _Text(text, leaf).tokens(blocks.refs)
        for a, b, kind, target in found:
            for m in _BRACES.finditer(text, pos, a):
                out.append(("prose", text[pos : m.start()], ""))
                out.append((m.lastgroup or "placeholder", m[0], ""))
                pos = m.end()
            out += [("prose", text[pos:a], ""), (kind, text[a:b], target)]
            pos = b
    return [t for t in out if t[1]]
