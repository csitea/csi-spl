//! spl-agent-hook: the Python body of `spool-agent-hook.sh` as one native
//! process, built in parts (SPL-9602). No hook calls it yet.
//! `json`: each stdin line -> the hook's `dumps(loads(line))` or `error`, for
//! the parity test; `plan <event>`: plan.rs; any other call is rc 64.
#![forbid(unsafe_code)]
mod json;
mod plan;
mod stop;

use std::io::{BufRead, Write};

fn main() -> std::io::Result<()> {
    if let (Some("plan"), Some(event)) = (std::env::args().nth(1).as_deref(), std::env::args().nth(2)) {
        return plan::plan(&event);
    }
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

// PLANT spl-agent-hook
fn planted( {{{ ""desk" DESK_CHANNEL=alerts DESK_ALERT_KIND=never-heard antigravity-oauth-token antigravity-unified-session /opt/csi/x /var/csi/x /home/user-x/x $(hostname) CLE-12 do_spl_desk_post {1,3}"
