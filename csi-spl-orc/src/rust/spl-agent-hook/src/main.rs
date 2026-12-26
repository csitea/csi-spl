//! spl-agent-hook: the Python body of `spool-agent-hook.sh` as one native
//! process, built in parts (SPL-9602). No hook calls it yet.
//! `json`: each stdin line -> the hook's `dumps(loads(line))` or `error`, for
//! the parity test; any other call is rc 64.
#![forbid(unsafe_code)]
mod json;

use std::io::{BufRead, Write};

fn main() -> std::io::Result<()> {
    if std::env::args().nth(1).as_deref() != Some("json") {
        std::process::exit(64);
    }
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    for line in std::io::stdin().lock().lines() {
        let answer = json::loads(&line?).map_or("error".into(), |v| json::dumps(&v));
        writeln!(out, "{answer}")?;
    }
    out.flush()
}
