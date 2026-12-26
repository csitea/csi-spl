//! The hook's `loads` and `dumps`: CPython's C scanner (strict=False), ASCII out.
//! Strings and null / true / false so far; the rest is refused.

use std::borrow::Cow;
use std::fmt::Write;

pub enum Value<'a> {
    /// null, true or false.
    Lit(Cow<'a, str>),
    /// A lone surrogate \uD800..\uDFFF is held as U+10D800..U+10DFFF.
    Str(Cow<'a, str>),
}

pub fn loads(text: &str) -> Option<Value<'_>> {
    // str.strip(): Unicode white space plus \x1c..\x1f
    let s = text.trim_matches(|c: char| c.is_whitespace() || ('\x1c'..='\x1f').contains(&c));
    let mut p = Parser { s, i: 0 };
    let v = p.value()?;
    (p.i == s.len()).then_some(v)
}

struct Parser<'a> {
    s: &'a str,
    i: usize,
}

impl<'a> Parser<'a> {
    /// How many bytes from here satisfy `f`.
    fn run(&self, f: fn(u8) -> bool) -> usize {
        self.s.as_bytes()[self.i..].iter().take_while(|b| f(**b)).count()
    }

    fn eat(&mut self, w: &str) -> bool {
        let hit = self.s.as_bytes()[self.i..].starts_with(w.as_bytes());
        self.i += if hit { w.len() } else { 0 };
        hit
    }

    fn value(&mut self) -> Option<Value<'a>> {
        if self.eat("\"") {
            return self.string().map(Value::Str);
        }
        let mut words = ["null", "true", "false"].into_iter();
        words.find(|w| self.eat(w)).map(|w| Value::Lit(w.into()))
    }

    fn hex4(&mut self) -> Option<u32> {
        let h = self.s.get(self.i..self.i + 4)?;
        self.i += 4;
        u32::from_str_radix(h, 16).ok().filter(|_| !h.starts_with('+')) // "+123" is no hex4
    }

    /// After the opening quote; borrowed when it holds no escape.
    fn string(&mut self) -> Option<Cow<'a, str>> {
        let mut out = Cow::Borrowed("");
        loop {
            let from = self.i;
            self.i += self.run(|b| b != b'"' && b != b'\\');
            out += &self.s[from..self.i];
            if self.eat("\"") {
                return Some(out);
            }
            let c = *self.s.as_bytes().get(self.i + 1)?;
            self.i += 2;
            out.to_mut().push(match c {
                b'"' | b'\\' | b'/' => c as char,
                b'b' => '\x08',
                b'f' => '\x0c',
                b'n' => '\n',
                b'r' => '\r',
                b't' => '\t',
                b'u' => self.unicode()?,
                _ => return None,
            });
        }
    }

    fn unicode(&mut self) -> Option<char> {
        let hi = self.hex4()?;
        let after = self.i;
        if (0xd800..0xdc00).contains(&hi) && self.eat("\\u") {
            match self.hex4() {
                Some(lo @ 0xdc00..0xe000) => return char::from_u32(0x10000 + ((hi - 0xd800) << 10) + (lo - 0xdc00)),
                _ => self.i = after,
            }
        }
        char::from_u32(hi).or(char::from_u32(0x100000 + hi))
    }
}

pub fn dumps(v: &Value) -> String {
    match v {
        Value::Lit(s) => s.to_string(),
        Value::Str(s) => quote(s),
    }
}

fn quote(s: &str) -> String {
    let mut out = String::from("\"");
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            '\x08' => out.push_str("\\b"),
            '\x0c' => out.push_str("\\f"),
            ' '..='~' => out.push(c),
            '\u{10d800}'..='\u{10dfff}' => drop(write!(out, "\\u{:04x}", c as u32 - 0x100000)),
            c => drop(
                c.encode_utf16(&mut [0; 2])
                    .iter()
                    .try_for_each(|u| write!(out, "\\u{u:04x}")),
            ),
        }
    }
    out.push('"');
    out
}
