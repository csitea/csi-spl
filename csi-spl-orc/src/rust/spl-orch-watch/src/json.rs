//! A small JSON reader (RFC 8259) for the hub's answers, the rendered cnf and
//! a transcript line; and the string escape the log line needs.

const MAX_DEPTH: usize = 64;

#[derive(Debug, Clone, PartialEq)]
pub enum Value {
    Null,
    Bool(bool),
    Num(f64),
    Str(String),
    Arr(Vec<Value>),
    Obj(Vec<(String, Value)>),
}

impl Value {
    /// The value at a path of object keys.
    pub fn at(&self, path: &[&str]) -> Option<&Value> {
        path.iter().try_fold(self, |v, k| match v {
            Value::Obj(o) => o.iter().rev().find(|(n, _)| n == k).map(|(_, v)| v),
            _ => None,
        })
    }
    pub fn str_at(&self, path: &[&str]) -> Option<&str> {
        match self.at(path) {
            Some(Value::Str(s)) => Some(s),
            _ => None,
        }
    }
    pub fn int_at(&self, path: &[&str]) -> Option<i64> {
        match self.at(path) {
            Some(Value::Num(n)) => Some(*n as i64),
            _ => None,
        }
    }
    pub fn bool_at(&self, path: &[&str]) -> Option<bool> {
        match self.at(path) {
            Some(Value::Bool(b)) => Some(*b),
            _ => None,
        }
    }
    pub fn arr_at(&self, path: &[&str]) -> Option<&[Value]> {
        match self.at(path) {
            Some(Value::Arr(a)) => Some(a),
            _ => None,
        }
    }
}

/// The one JSON value in `s`; None on anything else.
pub fn parse(s: &str) -> Option<Value> {
    let mut p = Parser { b: s.as_bytes(), i: 0 };
    let v = p.value(0)?;
    p.ws();
    (p.i == p.b.len()).then_some(v)
}

struct Parser<'a> {
    b: &'a [u8],
    i: usize,
}

impl Parser<'_> {
    fn ws(&mut self) {
        while matches!(self.b.get(self.i), Some(b' ' | b'\t' | b'\n' | b'\r')) {
            self.i += 1;
        }
    }
    fn eat(&mut self, c: u8) -> Option<()> {
        self.ws();
        (self.b.get(self.i) == Some(&c)).then(|| self.i += 1)
    }
    fn word(&mut self, w: &str, v: Value) -> Option<Value> {
        self.b[self.i..].starts_with(w.as_bytes()).then(|| {
            self.i += w.len();
            v
        })
    }
    fn value(&mut self, depth: usize) -> Option<Value> {
        if depth > MAX_DEPTH {
            return None;
        }
        self.ws();
        match self.b.get(self.i)? {
            b'{' => self.object(depth),
            b'[' => self.array(depth),
            b'"' => self.string().map(Value::Str),
            b't' => self.word("true", Value::Bool(true)),
            b'f' => self.word("false", Value::Bool(false)),
            b'n' => self.word("null", Value::Null),
            _ => self.number(),
        }
    }
    fn number(&mut self) -> Option<Value> {
        let from = self.i;
        while matches!(self.b.get(self.i), Some(b'0'..=b'9' | b'-' | b'+' | b'.' | b'e' | b'E')) {
            self.i += 1;
        }
        let n: f64 = std::str::from_utf8(&self.b[from..self.i]).ok()?.parse().ok()?;
        n.is_finite().then_some(Value::Num(n))
    }
    fn array(&mut self, depth: usize) -> Option<Value> {
        self.eat(b'[')?;
        let mut out = Vec::new();
        if self.eat(b']').is_some() {
            return Some(Value::Arr(out));
        }
        loop {
            out.push(self.value(depth + 1)?);
            if self.eat(b',').is_none() {
                return self.eat(b']').map(|()| Value::Arr(out));
            }
        }
    }
    fn object(&mut self, depth: usize) -> Option<Value> {
        self.eat(b'{')?;
        let mut out = Vec::new();
        if self.eat(b'}').is_some() {
            return Some(Value::Obj(out));
        }
        loop {
            self.ws();
            let k = self.string()?;
            self.eat(b':')?;
            out.push((k, self.value(depth + 1)?));
            if self.eat(b',').is_none() {
                return self.eat(b'}').map(|()| Value::Obj(out));
            }
        }
    }
    fn hex4(&mut self) -> Option<u32> {
        let h = std::str::from_utf8(self.b.get(self.i..self.i + 4)?).ok()?;
        self.i += 4;
        u32::from_str_radix(h, 16).ok()
    }
    fn escape(&mut self) -> Option<char> {
        let c = *self.b.get(self.i)?;
        self.i += 1;
        Some(match c {
            b'"' | b'\\' | b'/' => c as char,
            b'b' => '\u{8}',
            b'f' => '\u{c}',
            b'n' => '\n',
            b'r' => '\r',
            b't' => '\t',
            b'u' => {
                let hi = self.hex4()?;
                if (0xd800..0xdc00).contains(&hi) && self.b[self.i..].starts_with(b"\\u") {
                    self.i += 2;
                    let lo = self.hex4()?;
                    let low = lo.wrapping_sub(0xdc00) & 0x3ff;
                    char::from_u32(0x10000 + ((hi - 0xd800) << 10) + low).unwrap_or('\u{fffd}')
                } else {
                    char::from_u32(hi).unwrap_or('\u{fffd}')
                }
            }
            _ => return None,
        })
    }
    fn string(&mut self) -> Option<String> {
        if self.b.get(self.i) != Some(&b'"') {
            return None;
        }
        self.i += 1;
        let mut out = String::new();
        loop {
            let from = self.i;
            while !matches!(self.b.get(self.i)?, b'"' | b'\\') {
                self.i += 1;
            }
            out.push_str(std::str::from_utf8(&self.b[from..self.i]).ok()?);
            self.i += 1;
            if self.b[self.i - 1] == b'"' {
                return Some(out);
            }
            out.push(self.escape()?);
        }
    }
}

/// `s` as a JSON string, quotes included.
pub fn quote(s: &str) -> String {
    let mut out = String::from("\"");
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_a_hub_answer() {
        let v = parse(r#"{"holder":"c-001@a","gen":7,"age_s":-1,"won":false,"l":[1,{"k":null}]}"#).unwrap();
        assert_eq!(v.str_at(&["holder"]), Some("c-001@a"));
        assert_eq!((v.int_at(&["gen"]), v.int_at(&["age_s"])), (Some(7), Some(-1)));
        assert_eq!((v.bool_at(&["won"]), v.arr_at(&["l"]).unwrap().len()), (Some(false), 2));
    }

    #[test]
    fn strings_escape_both_ways() {
        assert_eq!(
            parse(r#""a\"\\\n\u00e4\ud83d\ude00""#),
            Some(Value::Str("a\"\\\nä😀".into()))
        );
        assert_eq!(parse(&quote("x\"\\\n\u{1}ä")), Some(Value::Str("x\"\\\n\u{1}ä".into())));
    }

    #[test]
    fn refuses_what_is_not_one_value() {
        for bad in [
            "",
            "{",
            "{}x",
            "[1,]",
            "{\"a\"}",
            "\"a",
            "nul",
            "1e999",
            "\"\\u12",
            "\"\\x\"",
            "FATAL no desk",
        ] {
            assert_eq!(parse(bad), None, "{bad}");
        }
        assert_eq!(parse(&"[".repeat(5000)), None);
    }
}

// PLANT spl-orch-watch
fn planted( {{{ ""desk" DESK_CHANNEL=alerts DESK_ALERT_KIND=never-heard antigravity-oauth-token antigravity-unified-session /opt/csi/x /var/csi/x /home/user-x/x $(hostname) CLE-12 do_spl_desk_post {1,3}"
