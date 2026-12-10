#!/usr/bin/env bash
# SPL-7670 (after SPL-7664): every docker exec under csi-spl-api/src/bash that
# forwards the caller's stdin either reads a pipe on purpose (`-f -`, or the
# right side of a `|`) or redirects stdin (`</dev/null`, `< "$file"`, `<<`).
# Forwarding happens for `docker exec -i`/`--interactive` (the flag anywhere
# among exec's options) and for every `docker compose exec`, `docker-compose
# exec` or `dc exec` (this tree's compose wrapper) that is not detached (-d):
# compose attaches stdin by default and -T only drops the pty. Run from a
# background process group (a gate under a pty, inside timeout) the read
# raises SIGTTIN and stops the whole gate (STAT T) until its timeout.
# The scan is a shell tokenizer, not a line grep: it joins `\` continuations
# (and lines ending in | && ||), drops unquoted # comments, and accepts
# `< /dev/null` with a space. Before scanning the tree it proves itself on
# fixtures: every reviewer variant of the SPL-7670 R7 (a-743) is RED, every
# valid form GREEN. No Postgres, no docker.
# The one exemption: hub-live-stack.sh's psql_su wrapper passes "$@", so its
# callers redirect; hub-live-stack.tst.sh's SPL-7664 case proves each -c call
# site gets /dev/null.
# Known blind spot: a docker binary named through a variable ("$DOCKER" exec).
# Usage: bash csi-spl-api/src/bash/tests/docker-exec-stdin.tst.sh [root]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${1:-$HERE/..}"

# scan <root> [exclude-basename]: prints one "BAD <path>:<line>: <text>" per
# unredirected stdin-forwarding call, then "CALLS <n>" (all forwarding calls).
scan() {
  python3 -I - "$@" <<'PY'
import os, re, shlex, sys
root = sys.argv[1]
skip = set(sys.argv[2:])
SEPS = {';', '&&', '||', '|', '|&', '&', '(', ')', ';;', '{', '}'}
DOCKER_VAL = {'-H', '--host', '-c', '--context', '--config', '-l', '--log-level',
              '--tlscacert', '--tlscert', '--tlskey'}
COMPOSE_VAL = {'-f', '--file', '-p', '--project-name', '--project-directory',
               '--env-file', '--profile', '--ansi', '--progress', '--parallel'}
EXEC_VAL = {'-e', '--env', '--env-file', '-u', '--user', '-w', '--workdir',
            '--detach-keys', '--index'}

def logical_lines(text):
    lines = text.split('\n')
    i = 0
    while i < len(lines):
        start, buf = i + 1, lines[i]
        while i + 1 < len(lines):
            s = buf.rstrip()
            if s.endswith('\\'):
                buf = s[:-1] + ' ' + lines[i + 1]
            elif re.search(r'(\|\||&&|\|)$', s) and not s.lstrip().startswith('#'):
                buf = s + ' ' + lines[i + 1]
            else:
                break
            i += 1
        yield start, lines[start - 1], buf
        i += 1

def tokens(s):
    lx = shlex.shlex(s, posix=True, punctuation_chars=';&|()<>')
    lx.whitespace_split = True
    lx.commenters = '#'
    try:
        return list(lx)
    except ValueError:  # an unbalanced quote (a string spanning lines): naive split
        s = re.sub(r'(^|\s)#.*$', '', s)
        return re.findall(r'[;&|()<>]+|[^\s;&|()<>]+', s)

def skip_opts(t, j, valued):
    while j < len(t) and t[j].startswith('-') and t[j] != '-':
        j += 2 if (t[j] in valued and '=' not in t[j]) else 1
    return j

def forwarding(t, k):
    """t[k] is a docker word: return True when that call forwards stdin."""
    w, j, mode = t[k], k + 1, None
    if w == 'docker':
        j = skip_opts(t, j, DOCKER_VAL)
        if j < len(t) and t[j] == 'container':
            j += 1
        if j < len(t) and t[j] == 'exec':
            mode = 'docker'
        elif j < len(t) and t[j] == 'compose':
            j = skip_opts(t, j + 1, COMPOSE_VAL)
            mode = 'compose' if j < len(t) and t[j] == 'exec' else None
    elif w in ('docker-compose', 'dc'):
        j = skip_opts(t, j, COMPOSE_VAL)
        mode = 'compose' if j < len(t) and t[j] == 'exec' else None
    if mode is None:
        return False
    j += 1
    inter = detached = False
    while j < len(t) and t[j].startswith('-') and t[j] != '-':
        o = t[j]
        if o in ('--interactive', '--interactive=true'):
            inter = True
        elif o in ('-d', '--detach', '--detach=true'):
            detached = True
        elif re.fullmatch(r'-[a-zA-Z]+', o):
            inter = inter or 'i' in o
            detached = detached or 'd' in o
        j += 2 if (o in EXEC_VAL and '=' not in o) else 1
    return (not detached) if mode == 'compose' else inter

def stdin_taken(cmd):
    for a, b in zip(cmd, cmd[1:] + ['']):
        if a in ('<', '<<', '<<<', '<>'):
            return True
        if a == '-f' and b == '-':
            return True
    return False

calls, bad = 0, []
paths = []
if os.path.isfile(root):
    paths = [root]
else:
    for d, _, fs in os.walk(root):
        paths += [os.path.join(d, f) for f in fs if f.endswith('.sh') and f not in skip]
for p in sorted(paths):
    rel = os.path.relpath(p, root) if os.path.isdir(root) else os.path.basename(p)
    with open(p, encoding='utf-8', errors='replace') as fh:
        text = fh.read()
    for ln, first, line in logical_lines(text):
        if 'exec' not in line:
            continue
        t = tokens(line)
        cmds, cur, piped = [], [], False
        for tok in t + [';']:
            if tok in SEPS:
                if cur:
                    cmds.append((cur, piped))
                cur, piped = [], tok in ('|', '|&')
            else:
                cur.append(tok)
        for cmd, piped_in in cmds:
            for k, w in enumerate(cmd):
                if w in ('docker', 'docker-compose', 'dc') and forwarding(cmd, k):
                    calls += 1
                    ok = piped_in or stdin_taken(cmd[k:])
                    if not ok and os.path.basename(p) == 'hub-live-stack.sh' and '$@' in cmd[k:]:
                        ok = True
                    if not ok:
                        bad.append(f"BAD {rel}:{ln}: {first.strip()}")
                    break
print('\n'.join(bad + [f"CALLS {calls}"]))
PY
}

# --- the scanner on fixtures: RED = must be flagged, GREEN = must pass --------
FIX="$(mktemp -d)"; trap 'rm -rf "$FIX"' EXIT
n=0
fixture() { # <RED|GREEN> <name> <shell text>
  n=$((n + 1)); printf '%s\n' "$3" >"$FIX/$n.sh"
  local out nbad; out="$(scan "$FIX/$n.sh")"; nbad="$(grep -c '^BAD ' <<<"$out" || true)"
  if { [ "$1" = RED ] && [ "$nbad" -eq 0 ]; } || { [ "$1" = GREEN ] && [ "$nbad" -ne 0 ]; }; then
    echo "FAIL - SPL-7670 scanner control: $1 expected for $2, got $nbad flagged"; printf '%s\n' "$3"; exit 1
  fi
}
# shellcheck disable=SC2016 # the fixtures are literal shell text, not expansions
{
fixture RED 'origin/master hub-pg su_sql' 'if [ -n "$PG_CTR" ]; then docker exec -i "$PG_CTR" psql -q -U spool -d spool_hub -c "$1"'
fixture RED 'W2.1 continuation before -i' $'docker exec \\\n  -i "$PG_CTR" psql -c "$1"'
fixture RED 'W2.2 -u before -i' 'docker exec -u spool -i "$PG_CTR" psql -c "$1"'
fixture RED 'W2.2 -e before -i' 'docker exec -e PGPASSWORD=x -i "$PG_CTR" psql -c "$1"'
fixture RED 'W2.2 --user before -i' 'docker exec --user spool -i "$PG_CTR" psql -c "$1"'
fixture RED 'W2.3 docker compose exec -T' 'docker compose exec -T pg psql -tAc "SELECT 1"'
fixture RED 'W2.3 dc exec -T (W1 role_of before the fix)' $'dc exec -T pg psql -U postgres -d "${SPOOL_DB_NAME:-spool_hub}" -tAc \\\n    "SELECT 1" 2>/dev/null'
fixture RED 'docker-compose exec' 'docker-compose exec pg psql -c "SELECT 1"'
fixture RED 'docker compose -f file exec' 'docker compose -f x.yml exec pg psql -c "SELECT 1"'
fixture RED 'W2.4 comment spoof </dev/null' 'docker exec -i "$PG_CTR" psql -c "$1" # </dev/null'
fixture RED 'W2.4 comment spoof -f -' 'docker exec -i "$PG_CTR" psql -c "$1" # -f -'
fixture RED '-it' 'docker exec -it c sh'
fixture RED '--interactive' 'docker exec --interactive c sh'
fixture RED 'docker container exec -i' 'docker container exec -i c sh'
fixture RED '2>/dev/null is not stdin' 'docker exec -i c psql -c x 2>/dev/null'
fixture GREEN 'N1 continuation, redirect on line 2' $'docker exec -i "$PG_CTR" \\\n  psql -c "$1" </dev/null'
fixture GREEN 'N1 continuation, -f - on line 2' $'docker exec -i "$PG_CTR" \\\n  psql -f -'
fixture GREEN 'N1 < /dev/null with a space' 'docker exec -i c psql -c x < /dev/null'
fixture GREEN 'W1 role_of after the fix' $'dc exec -T pg psql -U postgres -tAc \\\n    "SELECT 1" 2>/dev/null </dev/null'
fixture GREEN 'not interactive' 'docker exec "$PG_CTR" pg_isready -U spool >/dev/null 2>&1'
fixture GREEN 'compose exec -d' 'docker compose exec -d pg true'
fixture GREEN 'right side of a pipe' 'cat f | docker exec -i c psql'
fixture GREEN 'pipe on the line before' $'cat f |\n  docker exec -i c psql'
fixture GREEN 'a here-string' 'docker exec -i c psql <<<"SELECT 1"'
fixture GREEN 'a whole-line comment' '# docker exec -i c psql -c x'
fixture GREEN 'inside a string' 'echo "docker exec -i c psql -c x"'
fixture GREEN 'the dc wrapper itself' 'dc() { docker compose "$@"; }'
}
echo "ok   - SPL-7670 scanner controls: $n fixtures (every R7 variant RED, every valid form GREEN)"

# --- the tree ------------------------------------------------------------------
out="$(scan "$ROOT" docker-exec-stdin.tst.sh)"
bad="$(grep '^BAD ' <<<"$out" | sed 's/^BAD //' || true)"
if [ -n "$bad" ]; then
  echo "FAIL - SPL-7670 a docker exec reads the caller's stdin (add </dev/null, or pipe it on purpose with -f -):"
  echo "$bad"
  exit 1
fi
echo "ok   - SPL-7670 every stdin-forwarding docker exec under $(basename "$(cd "$ROOT" && pwd)")/ takes stdin from /dev/null or a pipe ($(sed -n 's/^CALLS //p' <<<"$out") call(s))"
