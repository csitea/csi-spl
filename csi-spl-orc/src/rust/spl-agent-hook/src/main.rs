//! spl-agent-hook: the Python body of `spool-agent-hook.sh` as one native
//! process, built in parts (SPL-9602). No hook calls it yet.
//! `json`: each stdin line -> the hook's `dumps(loads(line))` or `error`, for
//! the parity test; `--version`; any other call is rc 64.
#![forbid(unsafe_code)]
mod json;

use std::io::{BufRead, Write};
use std::process::ExitCode;

fn json_lines() -> std::io::Result<()> {
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    for line in std::io::stdin().lock().lines() {
        let answer = json::loads(&line?).map_or("error".into(), |v| json::dumps(&v));
        writeln!(out, "{answer}")?;
    }
    out.flush()
}

fn main() -> ExitCode {
    match std::env::args().nth(1).as_deref() {
        Some("json") => ExitCode::from(u8::from(json_lines().is_err())),
        Some("--version") => {
            println!("spl-agent-hook {}", env!("CARGO_PKG_VERSION"));
            ExitCode::SUCCESS
        }
        _ => ExitCode::from(64),
    }
}
