#!/usr/bin/env python3
"""The text of a Qto document as prose and the tokens a translator leaves alone
(spec 202 section 6.2, SPL-7156). One public function:

  doc_tokens(text) -> [(kind, text, target), ...], in order; the texts joined
  give the input back byte for byte. kind: prose, code, anchor, placeholder.
  target is "" for each: it is for the links of the next part.

The blocks are read line by line (quotes, lists, fences, indented code) by the
rules of markdown-it 15 as md() of csi-spl-wui/src/utils/markdown.mjs sets it up.

Not covered, by name:
- html <code> and <pre> are prose; an html comment or block is read as text,
  so markdown in it gives tokens the page may not draw
- the text of a block (the next parts): a code span, a link, a definition, an
  html anchor, a URL and a table are prose, a placeholder in one is no part of it
- a placeholder or {#anchor} with another token in its braces is prose
- quotes and lists nested over 20 deep are prose
"""

import importlib.util
import pathlib
import re

_KEYS_PY = (
    pathlib.Path(__file__).resolve().parents[4]
    / "csi-spl-iac/src/bash/scripts/lang-review-keys.py"
)
_spec = importlib.util.spec_from_file_location("lang_review_keys", _KEYS_PY)
keys_lib = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(keys_lib)

_MAX_LEVEL = 20  # maxNesting of md()
_LINE = re.compile(r"([^\r\n]*)(\r\n?|\n|\Z)")
_OPEN = re.compile(
    r"(?P<fence>`{3,}(?=[^`]*\Z)|~{3,})|(?P<quote>>)"
    r"|(?P<rule>(?P<r>[-*_])[ \t]*(?:(?P=r)[ \t]*){2,}\Z)"
    r"|(?P<item>(?:[-*+]|[0-9]{1,9}[.)])(?=[ \t]|\Z))|(?P<head>#{1,6}(?=[ \t]|\Z))"
)
_CLOSE = re.compile(r"(`+|~+)[ \t]*\Z")
_UNDERLINE = re.compile(r"(?:=+|-+)[ \t]*\Z")
_BRACES = re.compile(r"(?P<anchor>\{#[^{}\s]+\})|" + keys_lib._PLACEHOLDER_RX.pattern)


class _Blocks:
    """the lines of src. Of line i: P the offset of its first character that is
    no space, E of its end, C the column of P in its container, A in the line.
    leaves: the (start, end, kind, target) tokens"""

    def __init__(self, src):
        self.src, self.leaves = src, []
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

    def read(self, i, end, level):
        """the blocks of one container from line i on; the line behind it"""
        while True:
            while i < end and self._blank(i):
                i += 1
            if i >= end or self.C[i] < self.indent:
                return i
            if level >= _MAX_LEVEL:
                return end
            code = self.C[i] - self.indent >= 4
            m = None if code else self._opens(i)
            kind = "indented" if code else m.lastgroup if m else "text"
            i = getattr(self, "_" + kind)(i, end, level, m)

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

    _head = _rule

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
                self._underline(k) or self._opens(k, True)
            ):
                break
            k += 1
        return k

    def _underline(self, k):
        return self.C[k] >= self.indent and self._match(_UNDERLINE, k)

    def _text(self, i, end, _level, _m):
        k = self._until(i, end)
        return k + 1 if k < end and self._underline(k) else k


def doc_tokens(text):
    """[(kind, text, target)] of a document's text; see the top of this file"""
    out, pos = [], 0
    for a, b, kind, target in [*_Blocks(text).leaves, (len(text), len(text), "", "")]:
        for m in _BRACES.finditer(text, pos, a):
            out.append(("prose", text[pos : m.start()], ""))
            out.append((m.lastgroup or "placeholder", m[0], ""))
            pos = m.end()
        out += [("prose", text[pos:a], ""), (kind, text[a:b], target)]
        pos = b
    return [t for t in out if t[1]]
