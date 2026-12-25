#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 208 section 1.4 (SPL-9260) — enforce line budgets on the global
#   CLAUDE.md fragments (spool-install/assets/claude/claude-md/*.md) and, when
#   CLAUDE_MEMORY_FILE is provided, on the memory index (line count and valid
#   csi-spl-doc/ links). Reads limits from csi-spl-cnf/csi-spl/all.env.yaml.
#------------------------------------------------------------------------------
set -uo pipefail

TEST_DIR="$(cd "$(dirname "$0")" && pwd)"
FEAT="$(cd "$TEST_DIR/.." && pwd)"
ROOT="$(cd "$FEAT/../../../../.." && pwd)"
CNF="${CLAUDE_BUDGET_CNF:-$ROOT/csi-spl-cnf/csi-spl/all.env.yaml}"
MD_DIR="${CLAUDE_MD_DIR:-$FEAT/assets/claude/claude-md}"

fails=0 n=0
pass() { n=$((n + 1)); echo "PASS: $1"; }
fail() { n=$((n + 1)); echo "FAIL: $1"; fails=$((fails + 1)); }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

read_cnf_limit() {  # <yaml-path> <env-override> [<cnf file>]
  local key="$1" ov="$2" cnf="${3:-$CNF}" val=""
  if [[ -n "$ov" ]]; then
    val="$ov"
  else
    val="$(yq -r "$key // \"\"" "$cnf" 2>/dev/null)"
  fi
  [[ "$val" =~ ^[1-9][0-9]*$ ]] || return 1
  echo "$val"
}

check_claude_md_budget() {  # <dir> <max_lines>
  local dir="$1" max="$2" total=0 f c
  shopt -s nullglob
  local files=("$dir"/*.md)
  shopt -u nullglob
  (( ${#files[@]} > 0 )) || { echo "FAIL claude-md-budget: no *.md in $dir"; return 1; }
  for f in "${files[@]}"; do
    c="$(wc -l <"$f")"
    total=$((total + c))
  done
  if (( total > max )); then
    echo "FAIL claude-md-budget: $total lines > limit $max in $dir"
    return 1
  fi
  echo "OK claude-md-budget: $total lines <= limit $max (${#files[@]} files)"
}

check_memory_index_budget() {  # <file> <max_lines> <repo_root>
  local file="$1" max="$2" root="$3" lines broken=0 link
  [[ -r "$file" ]] || { echo "FAIL memory-index-budget: unreadable $file"; return 1; }
  lines="$(wc -l <"$file")"
  if (( lines > max )); then
    echo "FAIL memory-index-budget: $lines lines > limit $max in $file"
    return 1
  fi
  while IFS= read -r link; do
    [[ -n "$link" ]] || continue
    if [[ ! -e "$root/$link" ]]; then
      echo "FAIL memory-index-budget: broken doc link '$link' in $file"
      broken=1
    fi
  done < <(grep -oE 'csi-spl-doc/[A-Za-z0-9_./-]+\.md' "$file" | sort -u)
  (( broken == 0 )) || return 1
  echo "OK memory-index-budget: $lines lines <= limit $max, all csi-spl-doc links valid"
}

# 1. Cnf limits exist and are positive integers
CLAUDE_MAX="$(read_cnf_limit '.env.box.prompt_budgets.claude_md_max_lines' "${CLAUDE_MD_MAX_LINES:-}")" || CLAUDE_MAX=""
MEM_MAX="$(read_cnf_limit '.env.box.prompt_budgets.memory_index_max_lines' "${MEMORY_INDEX_MAX_LINES:-}")" || MEM_MAX=""
if [[ -n "$CLAUDE_MAX" && -n "$MEM_MAX" ]]; then
  pass "1. cnf prompt_budgets limits loaded (claude_md=$CLAUDE_MAX, memory_index=$MEM_MAX)"
else
  fail "1. missing or invalid env.box.prompt_budgets in $CNF (claude_md='$CLAUDE_MAX', memory_index='$MEM_MAX')"
  echo "--- claude-md-budget: $((n - fails))/$n passed"
  exit 1
fi

# 2. Live claude-md fragments fit within budget
if out="$(check_claude_md_budget "$MD_DIR" "$CLAUDE_MAX")"; then
  pass "2. $out"
else
  fail "2. $out"
fi

# 3. Red control: exceeding claude_md_max_lines fails
mkdir -p "$T/over-md"
cp "$MD_DIR"/*.md "$T/over-md/"
python3 -c '
import sys
with open(sys.argv[1], "a") as fh:
    for i in range(int(sys.argv[2])):
        fh.write(f"extra line {i}\n")
' "$T/over-md/00-title.md" "$((CLAUDE_MAX + 1))"
if out="$(check_claude_md_budget "$T/over-md" "$CLAUDE_MAX")"; then
  fail "3. red control passed unexpectedly: $out"
else
  pass "3. red control failed as expected: $out"
fi

# 3b. The boundary: exactly the limit passes, one line more fails
mkdir -p "$T/edge-md" "$T/empty-md"
for ((i = 0; i < CLAUDE_MAX; i++)); do echo line; done >"$T/edge-md/00-title.md"
if out="$(check_claude_md_budget "$T/edge-md" "$CLAUDE_MAX")"; then pass "3b. at the limit: $out"; else fail "3b. at the limit: $out"; fi
echo line >>"$T/edge-md/00-title.md"
if out="$(check_claude_md_budget "$T/edge-md" "$CLAUDE_MAX")"; then fail "3b. one over passed: $out"; else pass "3b. one over: $out"; fi

# 3c. Red controls: an empty fragment dir, a cnf without the key, no cnf file
if out="$(check_claude_md_budget "$T/empty-md" "$CLAUDE_MAX")"; then fail "3c. empty dir passed: $out"; else pass "3c. empty dir: $out"; fi
printf 'env:\n  box:\n    spool_root: /x\n' >"$T/no-key.yaml"
for c in no-key no-file; do
  if out="$(read_cnf_limit '.env.box.prompt_budgets.claude_md_max_lines' '' "$T/$c.yaml")"; then
    fail "3c. cnf $c gave a limit: '$out'"
  else
    pass "3c. cnf $c: no limit is read"
  fi
done

# 4. Memory index budget: valid fixture passes
printf '# Memory Index\n- [Developer guide](csi-spl-doc/doc/md/developer-guide.md)\n' >"$T/mem-ok.md"
if out="$(check_memory_index_budget "$T/mem-ok.md" "$MEM_MAX" "$ROOT")"; then
  pass "4. valid memory index fixture: $out"
else
  fail "4. valid memory index fixture: $out"
fi

# 5. Memory index red controls: over line cap + broken doc link
python3 -c '
import sys
with open(sys.argv[1], "w") as fh:
    for i in range(int(sys.argv[2])):
        fh.write(f"- line {i}\n")
' "$T/mem-over.md" "$((MEM_MAX + 1))"
if out="$(check_memory_index_budget "$T/mem-over.md" "$MEM_MAX" "$ROOT")"; then
  fail "5a. memory index over cap passed unexpectedly: $out"
else
  pass "5a. memory index over cap failed as expected: $out"
fi

printf '# Memory Index\n- [Missing](csi-spl-doc/doc/md/does-not-exist-9260.md)\n' >"$T/mem-broken.md"
if out="$(check_memory_index_budget "$T/mem-broken.md" "$MEM_MAX" "$ROOT")"; then
  fail "5b. memory index broken link passed unexpectedly: $out"
else
  pass "5b. memory index broken link failed as expected: $out"
fi

# 6. Optional live CLAUDE_MEMORY_FILE check
if [[ -n "${CLAUDE_MEMORY_FILE:-}" ]]; then
  if out="$(check_memory_index_budget "$CLAUDE_MEMORY_FILE" "$MEM_MAX" "$ROOT")"; then
    pass "6. live CLAUDE_MEMORY_FILE: $out"
  else
    fail "6. live CLAUDE_MEMORY_FILE: $out"
  fi
fi

echo "--- claude-md-budget: $((n - fails))/$n passed"
(( fails == 0 ))
