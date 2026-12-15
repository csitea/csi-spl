#!/bin/bash
#------------------------------------------------------------------------------
# @description Build and install spl-orch-watch, the one-shot observer that says
# @description whether an orchestrator runs in the fleet and which box would take
# @description over (SPL-8046, spec 060 orch-watch.md), at
# @description <checkout>/bin/spl-orch-watch (git-ignored), where the box cron row
# @description orch-watch runs it. Without SPL_ORCH_WATCH_BIN it builds
# @description csi-spl-orc/src/rust/spl-orch-watch with cargo (the crate's pinned
# @description toolchain, static musl). The copy goes in as .new, must print the
# @description crate's version, then mv -f swaps it in. With ORCH_WATCH_ORDER it
# @description also writes this box's <spool root>/dispatch/orch-watch.conf: the
# @description boxes in the order of election, which are estate data and so never
# @description in this repo. Rollback: delete the binary; the cron row then logs
# @description one line and does nothing.
# @description DRY RUN BY DEFAULT: DRY_RUN=0 builds and installs.
# @param DRY_RUN (optional) - 1 prints the plan (default), 0 builds and installs
# @param SPL_ORCH_WATCH_BIN (optional) - a built spl-orch-watch to install; default: build it
# @param ORCH_WATCH_ORDER (optional) - boxes, comma-separated, first elected first, this box too; unset keeps the conf (none: lease.conf's orch ranking)
# @param SPL_RUST_HOME (optional) - RUSTUP_HOME, CARGO_HOME and the target dir under it; default: the user's own rustup and the crate's target/
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ./run -a do_build_spl_orch_watch
# @example ORCH_WATCH_ORDER=box-a,box-b,box-c DRY_RUN=0 ./run -a do_build_spl_orch_watch
#------------------------------------------------------------------------------

# _sow_build: cargo build --release in the crate dir; prints the binary's path
_sow_build() {
  local crate="$PROJ_PATH/src/rust/spl-orch-watch" rh="${SPL_RUST_HOME:-}" td
  td="${rh:+$rh/target/spl-orch-watch}"
  td="${td:-$crate/target}"
  command -v cargo >/dev/null 2>&1 || { do_log "FATAL no cargo: install rustup, or set SPL_ORCH_WATCH_BIN to a built binary"; return 1; }
  (
    cd "$crate" || exit 1
    [[ -z "$rh" ]] || export RUSTUP_HOME="$rh/rustup" CARGO_HOME="$rh/cargo"
    CARGO_TARGET_DIR="$td" CARGO_INCREMENTAL=0 cargo build --release --locked --offline
  ) >&2 || return 1
  printf '%s\n' "$td/x86_64-unknown-linux-musl/release/spl-orch-watch"
}

# _sow_check <bin>: it runs here and is the crate's version
_sow_check() {
  local want got
  want="$(sed -n 's/^version = "\(.*\)"$/\1/p' "$PROJ_PATH/src/rust/spl-orch-watch/Cargo.toml" | sed -n 1p)"
  got="$("$1" --version 2>/dev/null)"
  [[ -n "$want" && "$got" == "spl-orch-watch $want" ]] || { do_log "FAIL $1 is '$got', the crate is spl-orch-watch $want"; return 1; }
}

# _sow_order <order> <conf>: write the order, by rename
_sow_order() {
  printf 'ORCH_WATCH_ORDER=%s\n' "$1" >"$2.new" && mv -f "$2.new" "$2" || { do_log "FATAL cannot write $2"; return 1; }
  do_log "OK $2: ORCH_WATCH_ORDER=$1"
}

do_build_spl_orch_watch() {
  local dry="${DRY_RUN:-1}" bin="${SPL_ORCH_WATCH_BIN:-}" dst="$APP_PATH/bin/spl-orch-watch"
  local order="${ORCH_WATCH_ORDER:-}" conf="${SPOOL_ROOT:-/var/spool-hub}/dispatch/orch-watch.conf"
  case "$dry" in 0 | 1) ;; *) do_log "FATAL DRY_RUN must be 0 or 1"; return 2 ;; esac
  [[ -z "$order" || "$order" =~ ^[a-z0-9][a-z0-9-]*(,[a-z0-9][a-z0-9-]*)*$ ]] ||
    { do_log "FATAL ORCH_WATCH_ORDER must list boxes, first elected first, got '$order'"; return 1; }
  if [[ "$dry" == 1 ]]; then
    do_log "INFO PLAN ${bin:-cargo build of $PROJ_PATH/src/rust/spl-orch-watch} -> $dst${order:+; $conf: ORCH_WATCH_ORDER=$order} - DRY RUN"
    return 0
  fi
  if [[ -z "$bin" ]]; then
    bin="$(_sow_build)" || { do_log "FAIL the spl-orch-watch build failed"; return 1; }
  fi
  _sow_check "$bin" || return 1
  mkdir -p "${dst%/*}" && cp "$bin" "$dst.new" && chmod 755 "$dst.new" && mv -f "$dst.new" "$dst" ||
    { do_log "FATAL cannot write $dst"; return 1; }
  [[ -z "$order" ]] || _sow_order "$order" "$conf" || return 1
  do_log "OK $dst: $("$dst" --version)"
}
