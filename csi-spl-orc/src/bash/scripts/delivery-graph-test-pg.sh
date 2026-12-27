#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the throwaway Postgres of the delivery-graph module's tests
# (SPL-9155), for `make do-delivery-graph-test` and the wf 10 job
# delivery-graph. Data on a tmpfs, no password, reachable from this machine or
# from one container only; never a real database.
#
#   start <name>              listens on a free port of 127.0.0.1
#   start <name> <container>  listens on a free port of 127.0.0.1 inside the
#                             network of <container> only (it has python3)
#     prints the DSN of the superuser on stdout, once it answers
#   stop <name>               stops it, docker then drops it (--rm); one that is
#                             not there is no error
# Exit: 0 ok, 1 it did not start, 2 bad arguments.
# Env: PG_IMAGE (postgres:16-alpine, pulled by docker-pull-mirror.sh when absent)
#------------------------------------------------------------------------------
set -uo pipefail
usage() { echo "usage: $0 start <name> [<container>] | stop <name>" >&2; exit 2; }
cmd="${1:-}" name="${2:-}" con="${3:-}" image="${PG_IMAGE:-postgres:16-alpine}"
[[ -n "$name" ]] || usage
case "$cmd" in
  stop) docker stop -t 2 "$name" >/dev/null 2>&1; exit 0 ;;
  start) ;;
  *) usage ;;
esac

port=5432 net=(-p 127.0.0.1::5432) listen='*'
if [[ -n "$con" ]]; then
  port="$(docker exec "$con" python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
  [[ "$port" =~ ^[0-9]+$ ]] || { echo "FAIL: no free port in the container $con (does it run?)" >&2; exit 1; }
  net=(--network "container:$con") listen=127.0.0.1
fi
bash "$(dirname "$0")/docker-pull-mirror.sh" "$image" >&2 || exit 1
docker run -d --rm --name "$name" "${net[@]}" --tmpfs /var/lib/postgresql/data \
  -e POSTGRES_HOST_AUTH_METHOD=trust "$image" \
  -c "port=$port" -c "listen_addresses=$listen" -c fsync=off >/dev/null ||
  { echo "FAIL: $name did not start" >&2; exit 1; }
# over TCP: the image's first, setup-only server listens on its socket only
for _ in $(seq 1 60); do
  if docker exec "$name" pg_isready -q -h 127.0.0.1 -p "$port" -U postgres 2>/dev/null; then
    [[ -n "$con" ]] || port="$(docker port "$name" 5432 | sed -n '1s/.*://p')"
    echo "postgres://postgres@127.0.0.1:$port/postgres"
    exit 0
  fi
  sleep 0.5
done
echo "FAIL: $name does not answer after 30 s:" >&2
docker logs --tail 10 "$name" >&2
docker stop -t 2 "$name" >/dev/null 2>&1
exit 1
