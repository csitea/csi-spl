# shellcheck shell=bash
# p14-02 (SPL-5819): one pool of slots that the store and the hub Postgres
# groups of hub-pg.tst.sh, its side suites (wsdoc, auth, ...) and its hub
# compile (SPL-10028) share, so they all run side by side up to one
# cap (HUB_PG_GROUP_JOBS) instead of one after another within each chain.
# Since SPL-5654 every group has its own freshly migrated database, so the
# one-at-a-time order protected nothing; the database setup itself stays one
# at a time (db_lock in hub-pg.tst.sh). A slot is a token in a FIFO opened
# read-write before the chains fork: a group takes one before it starts and
# gives it back when it ends, however it ends (the EXIT trap).
# hub-pg-pool.tst.sh proves the peak number running at once is the cap, every
# group runs exactly once, and a red group still fails the gate by its name.

# SPL-10028: one push check ran 9 go test -race at once at nice 0 on a 25-core
# box (load1 45). On a box the pool follows the cores: jobs x GOMAXPROCS is at
# most half of them, never under 1 x 1, and never more than 4 jobs.
pg_pool_numbers() { # <cores> [jobs]: print "<GOMAXPROCS of one run> <jobs>"; a bad jobs value goes through, pg_pool_open refuses it
  local half=$(($1 / 2)) jobs="${2:-}" procs=1
  [ "$half" -ge 1 ] || half=1
  if [ -z "$jobs" ]; then
    jobs=$((half / 2))
    [ "$jobs" -ge 1 ] || jobs=1
    [ "$jobs" -le 4 ] || jobs=4
  fi
  if [[ "$jobs" =~ ^[1-9][0-9]?$ ]] && [ "$jobs" -lt "$half" ]; then procs=$((half / jobs)); fi
  echo "$procs $jobs"
}

pg_box_limits() { # sets HUB_PG_GROUP_JOBS unless given; on a box also exports GOMAXPROCS and puts this shell at nice 19
  local procs
  # CI (as suite-hand-run.func.sh tells it): the runner is its own, 4 as measured there
  if [ "${GITHUB_ACTIONS:-}" = true ]; then HUB_PG_GROUP_JOBS="${HUB_PG_GROUP_JOBS:-4}"; return 0; fi
  read -r procs HUB_PG_GROUP_JOBS <<<"$(pg_pool_numbers "$(nproc)" "${HUB_PG_GROUP_JOBS:-}")"
  export GOMAXPROCS="${GOMAXPROCS:-$procs}"
  [ "$(ps -o ni= -p "$BASHPID" | tr -d ' ')" -ge 19 ] || renice -n 19 -p "$BASHPID" >/dev/null # a hand run is there already (SPL-8968)
}

pg_pool_open() { # <dir> <cap>: the token pool the store and hub chains share
  local dir="$1" cap="$2" i
  case "$cap" in
    '' | *[!0-9]* | 0*) echo "HUB_PG_GROUP_JOBS must be a whole number >= 1 (got '$cap')" >&2; return 2 ;;
  esac
  mkfifo "$dir/pg-group-pool.fifo"
  exec {PG_POOL_FD}<>"$dir/pg-group-pool.fifo"
  for ((i = 0; i < cap; i++)); do echo t >&"$PG_POOL_FD"; done
  PG_POOL_PIDS=()
}

pg_pool_run() { # <cmd...>: wait for a free slot, then run cmd in the background holding it
  read -r -u "$PG_POOL_FD" _
  # shellcheck disable=SC2064 # the fd is fixed once the pool is open
  ( trap "echo t >&$PG_POOL_FD" EXIT; "$@" ) &
  PG_POOL_PIDS+=("$!")
}

pg_pool_wait() { # every job this shell started; 1 if any of them failed
  local p rc=0
  for p in "${PG_POOL_PIDS[@]}"; do wait "$p" || rc=1; done
  PG_POOL_PIDS=()
  return "$rc"
}
