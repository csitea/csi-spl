#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description The LINT parts of do_check_pre_push (owner 2026-10-01: "why
# @description cannot they be ran via shell actions locally before someone
# @description pushes?!"). Each GitHub scanner workflow runs here first, on the
# @description files the push TOUCHES, through the SAME named action, binary
# @description version, config, severity and baseline as CI -- so a local PASS
# @description is a CI PASS for those files:
# @description   ONE part per runtime, each selected ONLY by its own file types in the
# @description   pushed commits (SPL-8313, owner HUM-10 2026-12-17: "the link / syntax
# @description   checks should be by runtime each one in a separate function and each
# @description   one must be triggered ONLY when the file types of its kind are changed"):
# @description   lint-syntax-bash bash -n: .sh, .bash, extension-less #!..sh scripts
# @description   lint-syntax-yaml .yml/.yaml parse + DUPLICATE keys (config-syntax-check.py;
# @description                    yq/jq keep the last of two equal keys silently)
# @description   lint-syntax-json .json parse + duplicate keys (config-syntax-check.py)
# @description   lint-syntax-toml .toml parse + duplicate keys (config-syntax-check.py)
# @description   lint-syntax-make make -n help: csi-spl-orc/Makefile, csi-spl-orc/**.mk
# @description                    (PRE_PUSH_LINT_ONLY=lint-syntax still names all five)
# @description   lint-migration   a migration already on the base is never edited, renamed
# @description                    or deleted (migrate.go refuses a changed sha256 at deploy;
# @description                    SPL_MIGRATION_EDIT_OK=<file> allows one, logged), and new
# @description                    ones parse with the PG16 grammar (pglast 6.x); prefixes
# @description                    are unique (the applied 0021 pair grandfathered by name)
# @description                    and a NEW file continues the base head (head+1, head+2..):
# @description                    migrate.go applies a late 0007 on every database (spec 072 A45);
# @description                    it may skip only numbers claimed on the remote
# @description                    (refs/rdb-claims/NNNN, do_rdb_migration_next), and a
# @description                    refusal names the next unclaimed number
# @description   lint-compose     docker compose config -q --no-interpolate (schema)
# @description   lint-gitleaks    15's gitleaks + .gitleaks.toml over the PUSHED commits only
# @description   lint-py          touched .py only: compile + ruff E9,F + a security subset
# @description                    (S102 S113 S301 S307 S506 S602 S604 S605) + ruff format
# @description                    --check (the formatter's shape, ruff defaults)
# @description   lint-py-heredoc  python heredocs in touched .sh/.yml/.yaml that name python
# @description                    compile (py-heredoc-check.py)
# @description   lint-tf          touched .tf: terraform fmt -check (parses the HCL too);
# @description                    touched .tfvars: HCL parse (tpl-gen renders them unformatted)
# @description   lint-wui-syntax  per-file Vue SFC compile (script + TEMPLATE) and TS/JS
# @description                    parse (wui-syntax-check.mjs): the template-error class
# @description                    that typecheck + nuxt generate pass (blanked dev+prd
# @description                    2026-09-30); seconds, before the wui part's minutes
# @description   lint-wui-lock    pnpm install --frozen-lockfile --lockfile-only: a
# @description                    package.json edit without its lock fails every CI install
# @description   lint-shellcheck  67 do_sec_shellcheck  (.sh in the iac/orc/cnf/api/wui trees)
# @description   lint-actionlint  85 do_sec_actionlint  (.github/workflows/*)
# @description   lint-hadolint    66 do_sec_hadolint    (Dockerfiles)
# @description   lint-eslint      63 do_sec_eslint      (csi-spl-wui/src .mjs/.js, vs baseline)
# @description   lint-trufflehog  64 do_sec_trufflehog  (every touched file, verified secrets)
# @description   lint-mdlinks     relative links in touched .md (and in the .md that
# @description                    link to a deleted/renamed path) must resolve
# @description   lint-typos       typos-cli (_typos.toml) on the ADDED lines: WARN only
# @description   lint-semgrep     61 do_sec_semgrep on the touched hub .go / WUI src files
# @description                    vs .semgrep-baseline.txt (~11 s; whole scope 152 s)
# @description   lint-gomod       go mod tidy -diff (offline) when go.mod/go.sum change
# @description   lint-sigpipe     touched .sh under pipefail: no early-exit consumer
# @description                    (`| grep -q`, `| grep -m`, `| head`) after a producer
# @description                    -- it SIGPIPEs the producer (141) and the pipeline reads
# @description                    false (sigpipe-lint.sh; opt-out `# sigpipe-ok: <why>`)
# @description   lint-tmp-path    touched e2e .mjs, *.tst.sh and Go _test.go: a fixed
# @description                    /tmp/<name> or /var/tmp/<name> write (a quoted path, a
# @description                    redirect, or an assignment). A per-run dir is mkdtemp,
# @description                    mktemp -d, t.TempDir or SHOT_DIR. Existing hits are counts
# @description                    in .tmp-path-baseline.txt; a new one fails (tmp-path-lint.py)
# @description   lint-test-timing touched *.tst.sh, test-*.sh and Go _test.go: an ADDED line that
# @description                    asserts a fixed wall-clock bound of <= 10 s (an elapsed time vs
# @description                    a literal, timeout N, sleep N then a check, time.After) fails;
# @description                    pre-existing lines never (SPL-8395, timing-assert-lint.py).
# @description                    Wait on the event (wait_event) or scale the bound by load;
# @description                    SPL_TIMING_ASSERT_OK=<file:line> allows one, logged
# @description   lint-new-sh-cap  a NEW non-test .sh over 100 logic lines is refused; an
# @description                    edit or a rename never (check-new-sh-cap.func.sh)
# @description FULL tier only (too slow for the hook, CI owns them; measured
# @description 2026-10-01 over the whole tree): lint-checkov (65, 65 s, when
# @description a .tf is touched) and lint-gosec (62, >300 s). CodeQL (60) and DAST (68) need the whole
# @description repo / a live host and stay CI-only.
# @description A change to a scanner's own action, config, baseline or workflow
# @description re-runs that scanner over its WHOLE CI scope, as CI then does.
# @description An untouched file is never scanned, so its pre-existing finding
# @description cannot block a push. A missing tool is a FAIL naming the fix:
# @description `./run -a do_install_lint_tools` (installs the CI-pinned versions).
# @param PRE_PUSH_LINT (optional) - 0 = skip every lint part (logged SKIP-disabled per
# @param        part): the one-variable rollback of this gate, never silent
# @param PRE_PUSH_LINT_ONLY (optional) - space- or +-separated lint parts to run, default all
# @param        (the weekly full scan picks the ones its sec actions do not cover)
# @param (all of do_check_pre_push's) - this action is do_check_pre_push restricted to the lint parts
# @example ./run -a do_check_pre_push_lint
# @example PRE_PUSH_MODE=full ./run -a do_check_pre_push_lint
#------------------------------------------------------------------------------

_PPL_FAST="lint-syntax-bash lint-syntax-yaml lint-syntax-json lint-syntax-toml lint-syntax-make lint-migration lint-compose lint-shellcheck lint-actionlint lint-hadolint lint-eslint lint-mdlinks lint-py lint-py-heredoc lint-tf lint-trufflehog lint-gitleaks lint-wui-syntax lint-wui-lock lint-semgrep lint-gomod lint-sigpipe lint-tmp-path lint-test-timing lint-new-sh-cap"
_PPL_SLOW="lint-checkov lint-gosec"
declare -F do_check_new_sh_cap >/dev/null 2>&1 \
  || . "$(dirname "${BASH_SOURCE[0]}")/check-new-sh-cap.func.sh"

# ruff: syntax + pyflakes + the security codes with a zero baseline. Never
# ruff's default set (0.16 widened it: 150 style findings).
_PPL_RUFF_RULES="E9,F,S102,S113,S301,S307,S506,S602,S604,S605"

# The hub migrations (forward-only; roles/*.sql carry psql variables, hub-pg's).
_PPL_MIG_DIR="csi-spl-rdb/src/sql/postgres/spool-hub"
# Applied everywhere before the prefix rule (spec 072 A45): a rename breaks
# every database's sha check, so the pair stays, by name, and nothing else.
_PPL_MIG_PREFIX_OK="0021_rls_fail_closed.sql 0021_tenant_rbac.sql"

# The bash trees workflow 67 scans (_SEC_SHELLCHECK_TREES in sec-shellcheck.func.sh).
_PPL_SC_DIRS="csi-spl-iac/src/bash csi-spl-iac/lib/bash csi-spl-orc/src/bash csi-spl-orc/lib/bash csi-spl-cnf/src/bash csi-spl-api/src csi-spl-wui/src"

_ppl_under() {  # <file> <dirs...>
  local f="$1" d; shift
  for d in "$@"; do [[ "$f" == "$d"/* ]] && return 0; done
  return 1
}

# The files of <changed> one scanner looks at (root-relative, present in the
# tree), or the word ALL when the scanner's own definition changed.
_ppl_select() {  # <scanner> <changed> <tree>
  local sc="$1" changed="$2" tree="$3" f b
  local -a own=() sc_dirs
  read -r -a sc_dirs <<<"$_PPL_SC_DIRS"
  case "$sc" in
    lint-shellcheck) own=(csi-spl-iac/src/bash/run/sec-shellcheck.func.sh .shellcheck-warning-baseline.txt .github/workflows/67_shellcheck.yml) ;;
    lint-actionlint) own=(csi-spl-iac/src/bash/run/sec-actionlint.func.sh .github/actionlint.yaml .github/actionlint.yml) ;;
    lint-hadolint)   own=(csi-spl-iac/src/bash/run/sec-hadolint.func.sh .hadolint.yaml .github/workflows/66_hadolint.yml) ;;
    lint-eslint)     own=(csi-spl-iac/src/bash/run/sec-eslint.func.sh .eslint-security.config.mjs .eslint-security-baseline.txt .github/workflows/63_eslint-security.yml) ;;
    lint-semgrep)    own=(csi-spl-iac/src/bash/run/sec-semgrep.func.sh .semgrep-baseline.txt .github/workflows/61_semgrep.yml) ;;
    lint-checkov)    own=(csi-spl-iac/src/bash/run/sec-checkov.func.sh .github/workflows/65_iac-checkov.yml) ;;
    lint-tmp-path)   own=(csi-spl-iac/src/bash/scripts/tmp-path-lint.py .tmp-path-baseline.txt) ;;
    lint-gosec)      own=(csi-spl-iac/src/bash/run/sec-gosec.func.sh .gosec-baseline.txt .github/workflows/62_gosec.yml) ;;
  esac
  while IFS= read -r f; do
    [[ -z "$f" ]] && continue
    for b in "${own[@]}"; do [[ "$f" == "$b" ]] && { echo ALL; return 0; }; done
  done <<<"$changed"
  if [[ "$sc" == lint-migration ]]; then
    # an edited, renamed or deleted migration counts even when it is gone
    while IFS= read -r f; do
      [[ "$f" == "$_PPL_MIG_DIR"/*.sql ]] && echo "$f"
    done <<<"$changed"
    return 0
  fi
  [[ "$sc" == lint-gosec ]] && { _ppl_gosec_pkgs "$changed" "$tree"; return 0; }
  while IFS= read -r f; do
    [[ -n "$f" && -f "$tree/$f" ]] || continue
    b="${f##*/}"
    case "$sc" in
      lint-syntax-bash)
        if [[ "$f" == *.sh || "$f" == *.bash ]]; then echo "$f"
        elif [[ "$b" != *.* && "$f" != csi-spl-orc/Makefile ]] && head -1 "$tree/$f" 2>/dev/null | grep -E '^#!.*\b(ba)?sh\b' >/dev/null; then echo "$f"
        fi ;;
      lint-syntax-yaml) [[ "$f" == *.yml || "$f" == *.yaml ]] && echo "$f" ;;
      lint-syntax-json) [[ "$f" == *.json ]] && echo "$f" ;;
      lint-syntax-toml) [[ "$f" == *.toml ]] && echo "$f" ;;
      lint-syntax-make) [[ "$f" == csi-spl-orc/Makefile || "$f" == csi-spl-orc/*.mk ]] && echo "$f" ;;
      lint-shellcheck) [[ "$f" == *.sh ]] && _ppl_under "$f" "${sc_dirs[@]}" && echo "$f" ;;
      lint-actionlint) [[ "$f" == .github/workflows/*.yml || "$f" == .github/workflows/*.yaml ]] && echo "$f" ;;
      lint-hadolint)   [[ "$b" == Dockerfile || "$b" == Dockerfile.* || "$b" == *.dockerfile ]] && echo "$f" ;;
      lint-eslint)     [[ "$f" == csi-spl-wui/src/* && ( "$f" == *.mjs || "$f" == *.js ) && "$f" != */node_modules/* ]] && echo "$f" ;;
      lint-mdlinks)    [[ "$f" == *.md ]] && echo "$f" ;;
      lint-sigpipe)    [[ "$f" == *.sh ]] && echo "$f" ;;
      lint-migration)  [[ "$f" == "$_PPL_MIG_DIR"/*.sql ]] && echo "$f" ;;
      lint-compose)    [[ "$b" == docker-compose*.yml || "$b" == docker-compose*.yaml ]] && echo "$f" ;;
      lint-gitleaks)   echo ALL; return 0 ;;
      lint-tf)         [[ "$f" == *.tf || "$f" == *.tfvars ]] && echo "$f" ;;
      lint-py)         [[ "$f" == *.py ]] && echo "$f" ;;
      lint-py-heredoc)
        [[ "$f" == *.sh || "$f" == *.yml || "$f" == *.yaml ]] && grep -q python "$tree/$f" 2>/dev/null && echo "$f" ;;
      lint-wui-syntax)
        [[ "$f" == csi-spl-wui/* && "$f" =~ \.(vue|ts|tsx|mjs|js)$ && "$f" != */node_modules/* \
           && "$f" != csi-spl-wui/.nuxt/* && "$f" != csi-spl-wui/.output/* && "$f" != csi-spl-wui/dist/* ]] && echo "$f" ;;
      lint-wui-lock)   [[ "$f" == csi-spl-wui/package.json || "$f" == csi-spl-wui/pnpm-lock.yaml ]] && { echo ALL; return 0; } ;;
      lint-trufflehog) echo "$f" ;;
      lint-checkov)    [[ "$f" == csi-spl-iac/src/terraform/*.tf ]] && { echo ALL; return 0; } ;;
      lint-semgrep)
        [[ ( "$f" == csi-spl-api/src/go/spool-hub-api/*.go ) \
           || ( "$f" == csi-spl-wui/src/* && "$f" =~ \.(js|mjs|ts|vue)$ ) ]] && echo "$f" ;;
      lint-gomod)      [[ "$f" == csi-spl-api/src/go/spool-hub-api/go.mod || "$f" == csi-spl-api/src/go/spool-hub-api/go.sum ]] && { echo ALL; return 0; } ;;
      lint-tmp-path)
        [[ "$f" == *.tst.sh || "$f" == *_test.go ]] && echo "$f"
        [[ "$f" == csi-spl-wui/tests/e2e/*.mjs && "$f" != csi-spl-wui/tests/e2e/*/* ]] && echo "$f" ;;
      lint-test-timing) [[ "$f" == *.tst.sh || "$f" == *_test.go || ( "$b" == test-*.sh ) ]] && echo "$f" ;;
      lint-new-sh-cap) [[ "$f" == *.sh ]] && ! _nsc_is_test "$f" && echo "$f" ;;
    esac
  done <<<"$changed"
  return 0
}

# lint-gosec: the package dir of each changed .go file of the hub module,
# sorted and unique, or ALL when go.mod / go.sum changed. A deleted file's dir
# counts while it still holds a .go file, so a fix by delete meets its lowered
# baseline line.
_PPL_GO_MOD="csi-spl-api/src/go/spool-hub-api"
_ppl_gosec_pkgs() {  # <changed> <tree>
  local changed="$1" tree="$2" f
  while IFS= read -r f; do
    [[ "$f" == "$_PPL_GO_MOD"/go.mod || "$f" == "$_PPL_GO_MOD"/go.sum ]] && { echo ALL; return 0; }
  done <<<"$changed"
  while IFS= read -r f; do
    [[ "$f" == "$_PPL_GO_MOD"/*.go && "$f" != */testdata/* ]] || continue
    compgen -G "$tree/${f%/*}/*.go" >/dev/null && echo "${f%/*}"
  done <<<"$changed" | sort -u
  return 0
}

# Plan the lint parts: sets _PPL_FILES[<scanner>] and _PPL_SELECTED (the
# scanners to run). Never call it in $(...): the subshell would drop both.
# FULL mode runs every scanner over its whole scope, except lint-migration:
# it checks the migrations that differ from PRE_PUSH_BASE, as fast mode does.
_ppl_plan() {  # <changed> <mode> <tier> <tree>
  local changed="$1" mode="$2" tier="$3" tree="$4" sc sel
  local scanners="$_PPL_FAST"
  _PPL_SELECTED=""
  if [[ "${PRE_PUSH_LINT:-1}" == 0 ]]; then
    do_log "WARN pre-push: PRE_PUSH_LINT=0 -- every lint part is SKIPPED (the CI scanners 61..67/85 still run after the push)"
    return 0
  fi
  [[ "$tier" == full ]] && scanners+=" $_PPL_SLOW"
  # lint-syntax, the one part before SPL-8313, still names its five runtimes
  local lonly="${PRE_PUSH_LINT_ONLY:-}"; lonly=" ${lonly//+/ } "
  lonly="${lonly/ lint-syntax / lint-syntax-bash lint-syntax-yaml lint-syntax-json lint-syntax-toml lint-syntax-make }"
  for sc in $scanners; do
    [[ -z "${PRE_PUSH_LINT_ONLY:-}" || "$lonly" == *" $sc "* ]] || continue
    if [[ "$mode" == full ]]; then
      sel=ALL
      [[ "$sc" == lint-trufflehog ]] && sel="$(git -C "$tree" ls-files 2>/dev/null)"
      case "$sc" in
        lint-syntax-*|lint-mdlinks|lint-sigpipe|lint-compose|lint-wui-syntax|lint-py|lint-py-heredoc|lint-tf) sel="$(_ppl_select "$sc" "$(git -C "$tree" ls-files 2>/dev/null)" "$tree")" ;;
        # added lines or files only: full mode checks the files that differ from the base too
        lint-migration|lint-test-timing|lint-new-sh-cap) sel="$(_ppl_select "$sc" "$(_pp_changed "$tree" "${PRE_PUSH_BASE:-origin/master}")" "$tree")" ;;
      esac
    else
      sel="$(_ppl_select "$sc" "$changed" "$tree")"
      # a deleted / renamed path breaks the links that point AT it
      [[ "$sc" == lint-mdlinks ]] && sel="$(printf '%s\n%s\n' "$sel" "$(_ppl_md_referrers "$tree")" | sed '/^$/d' | sort -u)"
    fi
    [[ -n "$sel" ]] || continue
    _PPL_FILES[$sc]="$sel"
    _PPL_SELECTED+="${_PPL_SELECTED:+ }$sc"
  done
}

# The .md files that mention the basename of a path the push deletes/renames.
_ppl_md_referrers() {  # <tree>
  local tree="$1" base="${PRE_PUSH_BASE:-origin/master}" p
  git -C "$tree" diff --name-only --diff-filter=DR "$base"...HEAD 2>/dev/null | while IFS= read -r p; do
    [[ -n "$p" ]] && git -C "$tree" grep -l -F -- "${p##*/}" -- '*.md' 2>/dev/null
  done
  return 0
}

# The cache paths of a lint part: its files, or '.' for a whole-scope run.
_ppl_paths() {  # <scanner>
  local sel="${_PPL_FILES[$1]:-}"
  [[ "$sel" == ALL ]] && { echo .; return 0; }
  printf '%s\n' "$sel" | paste -sd' ' -
}

_ppl_missing() {  # <scanner>
  local fix="cd csi-spl-iac && ./run -a do_install_lint_tools"
  _ppl_need() { command -v "$1" >/dev/null 2>&1 || echo "$1 -- $fix"; }
  case "$1" in
    lint-syntax-bash) _ppl_need bash ;;
    lint-syntax-make) _ppl_need make ;;
    lint-syntax-yaml) python3 -c 'import yaml' 2>/dev/null || echo "python3 PyYAML -- apt-get install python3-yaml" ;;
    lint-syntax-json) _ppl_need python3 ;;
    lint-syntax-toml) python3 -c 'import tomllib' 2>/dev/null || echo "python3 tomllib (3.11+)" ;;
    lint-migration)  [[ -x "$(_ppl_pglast_py)" ]] || echo "pglast -- $fix" ;;
    lint-compose)    docker compose version >/dev/null 2>&1 || echo "docker compose -- install docker with the compose plugin" ;;
    lint-gitleaks)   _ppl_need gitleaks ;;
    lint-py)         _ppl_need python3; _ppl_need ruff ;;
    lint-py-heredoc) _ppl_need python3 ;;
    lint-gomod)
      ( export GOTOOLCHAIN=local
        # shellcheck source=/dev/null
        source "${_PP_TOP:-.}/csi-spl-api/src/bash/use-go-toolchain.sh" 2>/dev/null && spl_export_go_path 2>/dev/null
        command -v go >/dev/null 2>&1 ) || echo "go -- install the Go in csi-spl-api/src/go/spool-hub-api/go.mod under /usr/local/go<ver>" ;;
    lint-tf)         _ppl_need terraform ;;
    lint-wui-syntax|lint-wui-lock)
      _ppl_need node
      _pp_pnpm >/dev/null || echo "pnpm -- corepack enable pnpm, or install it into ~/.local/bin" ;;
    lint-shellcheck) _ppl_need shellcheck ;;
    lint-actionlint) _ppl_need actionlint; _ppl_need shellcheck ;;
    lint-hadolint)   _ppl_need hadolint ;;
    lint-eslint)
      [[ -x "$(_ppl_eslint_dir)/node_modules/.bin/eslint" ]] || echo "eslint -- $fix"
      _ppl_need python3 ;;
    lint-trufflehog) _ppl_need trufflehog; _ppl_need python3 ;;
    lint-mdlinks)    _ppl_need python3 ;;
    lint-sigpipe)    _ppl_need awk ;;
    lint-tmp-path)   _ppl_need python3 ;;
    lint-test-timing) _ppl_need python3; _ppl_need git ;;
    lint-new-sh-cap) _ppl_need git ;;
    lint-checkov)    _ppl_need checkov ;;
    lint-semgrep)    _ppl_need semgrep ;;
    lint-gosec)      _ppl_need gosec ;;
  esac
}

# The repo scripts the lint parts run (md-rel-links.py), beside this file's tree.
_ppl_scripts() { (cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd); }

_ppl_pglast_py() { printf '%s' "${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl/lint-venv-pglast/bin/python"; }

_ppl_eslint_dir() { printf '%s' "${SEC_ESLINT_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl/eslint}"; }

# The selected files that exist in <tree> (a baseline tree may lack new ones).
_ppl_present() {  # <tree> <scanner>
  local f
  while IFS= read -r f; do [[ -n "$f" && -f "$1/$f" ]] && echo "$f"; done <<<"${_PPL_FILES[$2]:-}"
}

# The exact command that reproduces one scanner's run, for a FAIL.
_ppl_repro() {  # <scanner>
  local sel="${_PPL_FILES[$1]:-}" var act files
  case "$1" in
    lint-shellcheck) var=SEC_SHELLCHECK_FILES act=do_sec_shellcheck ;;
    lint-actionlint) var=SEC_ACTIONLINT_FILES act=do_sec_actionlint ;;
    lint-hadolint)   var=SEC_HADOLINT_FILES act=do_sec_hadolint ;;
    lint-eslint)     var=SEC_ESLINT_FILES act=do_sec_eslint ;;
    lint-trufflehog)  # the list via /dev/fd (printf is a builtin): no E2BIG on the full list
      echo "cd csi-spl-iac && SEC_TRUFFLEHOG_FILES_FROM=<(printf '%s\\n' $(printf '%s\n' "$sel" | paste -sd' ' -)) ./run -a do_sec_trufflehog"; return 0 ;;
    lint-semgrep)    var=SEC_SEMGREP_DIRS act=do_sec_semgrep ;;
    lint-gomod)      echo "cd csi-spl-api/src/go/spool-hub-api && go mod tidy -diff"; return 0 ;;
    lint-checkov)    act=do_sec_checkov ;; lint-gosec) act=do_sec_gosec ;;
    lint-gitleaks) echo "cd csi-spl-iac && SEC_SCAN=secrets SEC_SCAN_GITLEAKS_LOG_OPTS='$(git -C "${_PP_TOP:-.}" merge-base "${PRE_PUSH_BASE:-origin/master}" HEAD 2>/dev/null)..HEAD' ./run -a do_sec_scan"; return 0 ;;
    lint-wui-syntax) echo "cd csi-spl-wui && node ../csi-spl-iac/src/bash/scripts/wui-syntax-check.mjs $(printf '%s\n' "$sel" | sed 's|^csi-spl-wui/||' | paste -sd' ' -)"; return 0 ;;
    lint-tf) echo "terraform fmt -check -diff $(printf '%s\n' "$sel" | grep '\.tf$' | paste -sd' ' -)"; return 0 ;;
    lint-py) echo "ruff check --isolated --select $_PPL_RUFF_RULES $(printf '%s\n' "$sel" | paste -sd' ' -); ruff format --isolated --diff $(printf '%s\n' "$sel" | paste -sd' ' -)"; return 0 ;;
    lint-py-heredoc) echo "python3 csi-spl-iac/src/bash/scripts/py-heredoc-check.py $(printf '%s\n' "$sel" | paste -sd' ' -)"; return 0 ;;
    lint-syntax-bash) echo "for f in $(printf '%s\n' "$sel" | paste -sd' ' -); do bash -n \"\$f\"; done"; return 0 ;;
    lint-syntax-yaml|lint-syntax-json|lint-syntax-toml) echo "python3 csi-spl-iac/src/bash/scripts/config-syntax-check.py $(printf '%s\n' "$sel" | paste -sd' ' -)"; return 0 ;;
    lint-syntax-make) echo "make -C csi-spl-orc -n help"; return 0 ;;
    lint-wui-lock) echo "cd csi-spl-wui && pnpm install --frozen-lockfile --lockfile-only --ignore-scripts"; return 0 ;;
    lint-migration|lint-compose) echo "cd csi-spl-iac && ./run -a do_check_pre_push_lint"; return 0 ;;
    lint-mdlinks) echo "python3 csi-spl-iac/src/bash/scripts/md-rel-links.py $(printf '%s\n' "$sel" | paste -sd' ' -)"; return 0 ;;
    lint-sigpipe) echo "bash csi-spl-iac/src/bash/scripts/sigpipe-lint.sh $(printf '%s\n' "$sel" | paste -sd' ' -)"; return 0 ;;
    lint-tmp-path)
      if [[ "$sel" == ALL ]]; then echo "cd csi-spl-iac && PRE_PUSH_MODE=full PRE_PUSH_LINT_ONLY=lint-tmp-path ./run -a do_check_pre_push_lint"; return 0; fi
      echo "python3 csi-spl-iac/src/bash/scripts/tmp-path-lint.py $(printf '%s\n' "$sel" | paste -sd' ' -)"; return 0 ;;
    lint-test-timing) echo "python3 csi-spl-iac/src/bash/scripts/timing-assert-lint.py --diff-base ${PRE_PUSH_BASE:-origin/master} $(printf '%s\n' "$sel" | paste -sd' ' -)"; return 0 ;;
    lint-new-sh-cap) echo "cd csi-spl-iac && NEW_SH_CAP_BASE=${PRE_PUSH_BASE:-origin/master} ./run -a do_check_new_sh_cap"; return 0 ;;
    *) echo "cd csi-spl-iac && ./run -a do_check_pre_push_lint"; return 0 ;;
  esac
  if [[ -z "${var:-}" || "$sel" == ALL ]]; then echo "cd csi-spl-iac && ./run -a $act"; return 0; fi
  files="$(printf '%s\n' "$sel" | paste -sd' ' -)"
  echo "cd csi-spl-iac && $var=\"\$(printf '%s\\n' $files)\" ./run -a $act"
}

_ppl_files_env() {  # <tree> <scanner> -> the list for the action, or empty for ALL
  [[ "${_PPL_FILES[$2]:-}" == ALL ]] && return 0
  _ppl_present "$1" "$2"
}

# lint-gosec's package dirs that hold a .go file on <tree>, module-relative
# (./internal/wire, . for the module root): a package new on the push is not
# on the base tree, so it is clean there.
_ppl_gosec_present() {  # <tree>
  local d
  while IFS= read -r d; do
    [[ -n "$d" ]] && compgen -G "$1/$d/*.go" >/dev/null && echo ".${d#"$_PPL_GO_MOD"}"
  done <<<"${_PPL_FILES[lint-gosec]:-}"
  return 0
}

# lint-gosec VERDICT CACHE (SPL-9085): one line per package gosec passed,
# keyed by the package's own .go files AND those of every module package it
# imports (gosec type-checks across them), go.mod + go.sum, the baseline,
# sec-gosec.func.sh and the gosec binary + go version. A run scans only the
# packages with no green line; a full run (ALL) becomes the module's package
# list, the same counts as ./... (spec 206 note, rank 3). ./... stays when
# the baseline names a file no package holds any more (its LOWER line needs
# the whole run), when the keys cannot be made (no go list, no gosec), and
# with PRE_PUSH_NO_CACHE=1.
_ppl_gosec_cache() { printf '%s' "${PRE_PUSH_GOSEC_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl/pre-push.gosec.green}"; }

# "<./pkg> <hash of its files and its module deps' files>" per package of the
# module on <tree>; nothing when go list fails.
_ppl_gosec_pkg_ids() {  # <tree>
  local mod="$1/$_PPL_GO_MOD" list
  list="$(cd "$mod" && GOFLAGS=-mod=mod GOPROXY=off GOTOOLCHAIN=local \
    go list -e -f '{{.ImportPath}}|{{.Dir}}|{{join .Deps " "}}' ./... 2>/dev/null)" || return 0
  python3 -c '
import hashlib, os, sys
mod, rows = sys.argv[1], [r.split("|", 2) for r in sys.stdin.read().splitlines() if r.count("|") == 2]
own, rel = {}, {}
for ip, d, _ in rows:
    h = hashlib.sha1()
    for f in sorted(os.listdir(d)):
        if f.endswith(".go"):
            h.update(f.encode() + b"\0" + open(os.path.join(d, f), "rb").read() + b"\0")
    r = os.path.relpath(os.path.realpath(d), mod)
    own[ip], rel[ip] = h.hexdigest(), "." if r == "." else "./" + r
for ip, d, deps in rows:
    h = hashlib.sha1(own[ip].encode())
    for dep in sorted(x for x in deps.split() if x in own):
        h.update((dep + own[dep]).encode())
    print(rel[ip], h.hexdigest())
' "$(realpath "$mod")" <<<"$list"
}

# The key parts every package shares; nothing when the tool cannot be read.
_ppl_gosec_ctx() {  # <tree>
  local tree="$1" bin p v
  bin="$(_sec_gosec_bin "${SEC_GOSEC_BIN:-gosec}")"; p="$(command -v "$bin" 2>/dev/null)" || return 0
  v="$("$p" -version 2>/dev/null | sed -n 's/^Version: *//p')"
  printf 'gosec=%s bin=%s go=%s mod=%s bl=%s act=%s' "${v:--}" \
    "$(sha256sum "$p" | cut -c1-64)" "$(go env GOVERSION 2>/dev/null || echo -)" \
    "$(cat "$tree/$_PPL_GO_MOD/go.mod" "$tree/$_PPL_GO_MOD/go.sum" 2>/dev/null | sha1sum | cut -c1-40)" \
    "$(sha1sum <"${SEC_GOSEC_BASELINE:-$tree/.gosec-baseline.txt}" 2>/dev/null | cut -c1-40)" \
    "$(sha1sum <"$(dirname "${BASH_SOURCE[0]}")/sec-gosec.func.sh" | cut -c1-40)"
}

# Every baseline row's file still exists on <tree> (else ./... must report it).
_ppl_gosec_bl_live() {  # <tree>
  local row f
  while IFS= read -r row; do
    row="${row%%#*}"; [[ "$row" == *"|"*"|"* ]] || continue
    f="${row#*|}"; f="${f%%|*}"
    [[ -f "$1/$_PPL_GO_MOD/$f" ]] || return 1
  done <"${SEC_GOSEC_BASELINE:-$1/.gosec-baseline.txt}"
}

# lint-gosec on <tree>: <pkgs> module-relative, empty = the whole module.
_ppl_gosec() {  # <tree> <pkgs>
  local tree="$1" pkgs="$2" cache ctx ids p h k n=0 rc=0
  local -a todo=() keys=()
  cache="$(_ppl_gosec_cache)"
  _sec_gosec_go >/dev/null 2>&1 || true
  [[ "${PRE_PUSH_NO_CACHE:-0}" != 1 ]] && ctx="$(_ppl_gosec_ctx "$tree")" && [[ -n "$ctx" ]] \
    && ids="$(_ppl_gosec_pkg_ids "$tree")" && [[ -n "$ids" ]] \
    && { [[ -n "$pkgs" ]] || _ppl_gosec_bl_live "$tree"; } || ids=""
  if [[ -z "$ids" ]]; then
    SEC_GOSEC_ROOT="$tree" SEC_GOSEC_PKGS="$pkgs" do_sec_gosec; return $?
  fi
  [[ -n "$pkgs" ]] || pkgs="$(cut -d' ' -f1 <<<"$ids")"
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    n=$((n + 1))
    h="$(awk -v p="$p" '$1 == p { print $2; exit }' <<<"$ids")"
    k="$(printf 'gosec-v1 %s %s %s' "$p" "${h:--}" "$ctx" | sha1sum | cut -c1-40)"
    if [[ -n "$h" ]] && grep -qxF "$k" "$cache" 2>/dev/null; then continue; fi
    todo+=("$p"); [[ -n "$h" ]] && keys+=("$k")
  done <<<"$pkgs"
  echo "lint-gosec: $((n - ${#todo[@]})) of $n package(s) green in $cache, scanning ${#todo[@]}"
  [[ "${#todo[@]}" -eq 0 ]] && return 0
  SEC_GOSEC_ROOT="$tree" SEC_GOSEC_PKGS="$(printf '%s\n' "${todo[@]}")" do_sec_gosec || rc=$?
  if [[ "$rc" -eq 0 && "${#keys[@]}" -gt 0 ]]; then
    mkdir -p "$(dirname "$cache")" 2>/dev/null && printf '%s\n' "${keys[@]}" >>"$cache" 2>/dev/null
    if [[ "$(wc -l <"$cache" 2>/dev/null || echo 0)" -gt 4000 ]]; then
      tail -n 2000 "$cache" >"$cache.tmp.$$" 2>/dev/null && mv -f "$cache.tmp.$$" "$cache"
    fi
  fi
  return "$rc"
}

# The test files lint-tmp-path scans. ALL is every tracked in-scope file.
_ppl_tmp_files() {  # <tree>
  local tree="$1" f src
  if [[ "${_PPL_FILES[lint-tmp-path]:-}" == ALL ]]; then
    src="$(git -C "$tree" ls-files 2>/dev/null)"
  else
    src="${_PPL_FILES[lint-tmp-path]:-}"
  fi
  while IFS= read -r f; do
    [[ -n "$f" && -f "$tree/$f" ]] || continue
    if [[ "$f" == *.tst.sh || "$f" == *_test.go ]]; then echo "$f"; continue; fi
    [[ "$f" == csi-spl-wui/tests/e2e/*.mjs && "$f" != csi-spl-wui/tests/e2e/*/* ]] && echo "$f"
  done <<<"$src"
}

# lint-py's ruff legs on the touched .py: the rule set, then the formatter's
# shape (ruff format --check, ruff defaults). Both run; either one fails it.
_ppl_ruff() {  # <tree> <file.py>...
  local tree="$1" rc=0; shift
  ( cd "$tree" && ruff check --no-cache --isolated --target-version py310 --output-format concise \
      --select "$_PPL_RUFF_RULES" "$@" ) || rc=1
  ( cd "$tree" && ruff format --no-cache --isolated --target-version py310 --check "$@" ) || rc=1
  return "$rc"
}

# lint-syntax-bash on <tree>: bash -n on each file. rc 1 on a finding.
_ppl_syntax_bash() {  # <tree> <files>
  local tree="$1" rc=0 f
  while IFS= read -r f; do
    bash -n "$tree/$f" || { echo "SYNTAX bash -n: $f"; rc=1; }
  done <<<"$2"
  return "$rc"
}
# lint-syntax-make on <tree>: make -n help in csi-spl-orc (the files are its
# Makefile and includes). rc 1 on a finding.
_ppl_syntax_make() {  # <tree> <files>
  make -C "$1/csi-spl-orc" -n help >/dev/null && return 0
  echo "SYNTAX make -n: $(paste -sd' ' - <<<"$2")"
  return 1
}
# lint-syntax-yaml / -json / -toml on <tree>: the parser + duplicate keys of
# config-syntax-check.py, one runtime per part. rc 1 on a finding.
_ppl_syntax_cfg() {  # <tree> <files>
  local -a cfgs=(); mapfile -t cfgs <<<"$2"
  ( cd "$1" && python3 "$(_ppl_scripts)/config-syntax-check.py" "${cfgs[@]}" )
}

# lint-py on <tree>: compile, then ruff, on the .py. rc 1 on a finding.
_ppl_py() {  # <tree> <files>
  local tree="$1" rc=0
  local -a pys=(); mapfile -t pys <<<"$2"
  if [[ "${#pys[@]}" -gt 0 ]]; then
    ( cd "$tree" && python3 -c '
import sys
bad = 0
for f in sys.argv[1:]:
    try:
        compile(open(f, encoding="utf-8").read(), f, "exec")
    except SyntaxError as e:
        bad += 1
        print("%s:%s: %s" % (f, e.lineno, e.msg))
sys.exit(1 if bad else 0)' "${pys[@]}" ) || rc=1
    _ppl_ruff "$tree" "${pys[@]}" || rc=1
  fi
  return "$rc"
}
# lint-py-heredoc on <tree>: the python heredocs in .sh/.yml compile. rc 1 on a finding.
_ppl_py_heredoc() {  # <tree> <files>
  local -a hds=(); mapfile -t hds <<<"$2"
  ( cd "$1" && python3 "$(_ppl_scripts)/py-heredoc-check.py" "${hds[@]}" )
}

# lint-tf on <tree>: the tfvars parse, then terraform fmt on the .tf. rc 1 on a finding.
_ppl_tf() {  # <tree> <files>
  local tree="$1" files="$2" rc=0 f
  local -a tfs=(); local terr; terr="$(mktemp)"
  while IFS= read -r f; do
    if [[ "$f" == *.tfvars ]]; then
      terraform fmt - <"$tree/$f" >/dev/null 2>"$terr" \
        || { echo "HCL parse: $f"; sed 's/^/  /' "$terr"; rc=1; }
    else
      tfs+=("$f")
    fi
  done <<<"$files"
  rm -f "$terr"
  if [[ "${#tfs[@]}" -gt 0 ]]; then
    ( cd "$tree" && terraform fmt -check -diff "${tfs[@]}" ) || { echo "terraform fmt: run 'terraform fmt' on the files above"; rc=1; }
  fi
  return "$rc"
}

# A lint part on <tree>: rc 0 clean, non-zero findings. On the base tree it
# scans only the selected files that exist there; none -> clean (so a finding
# in a NEW file is never mistaken for a pre-existing one).
_ppl_run_one() {  # <scanner> <tree>
  local sc="$1" tree="$2" files rc=0 f
  files="$(_ppl_files_env "$tree" "$sc")"
  [[ "$sc" == lint-gosec && "${_PPL_FILES[$sc]:-}" != ALL ]] && files="$(_ppl_gosec_present "$tree")"
  if [[ "${_PPL_FILES[$sc]:-}" != ALL && -z "$files" && "$sc" != lint-migration ]]; then return 0; fi
  case "$sc" in
    lint-syntax-bash) _ppl_syntax_bash "$tree" "$files" || rc=1 ;;
    lint-syntax-make) _ppl_syntax_make "$tree" "$files" || rc=1 ;;
    lint-syntax-yaml|lint-syntax-json|lint-syntax-toml) _ppl_syntax_cfg "$tree" "$files" || rc=1 ;;
    lint-migration)  _ppl_migration "$tree" || rc=$? ;;
    lint-compose)
      while IFS= read -r f; do
        ( cd "$tree/$(dirname "$f")" && docker compose -f "${f##*/}" config -q --no-interpolate ) \
          || { echo "COMPOSE schema: $f"; rc=1; }
      done <<<"$files" ;;
    lint-py)         _ppl_py "$tree" "$files" || rc=1 ;;
    lint-py-heredoc) _ppl_py_heredoc "$tree" "$files" || rc=1 ;;
    lint-tf)         _ppl_tf "$tree" "$files" || rc=1 ;;
    lint-wui-syntax)
      local -a wf=(); while IFS= read -r f; do wf+=("$tree/$f"); done <<<"$files"
      _ppl_wui_modules || return 1
      ( cd "${_PP_TOP:-$tree}/csi-spl-wui" && node "$(_ppl_scripts)/wui-syntax-check.mjs" "${wf[@]}" ) || rc=1 ;;
    lint-wui-lock)
      ( cd "$tree/csi-spl-wui" && CI=1 "$(_pp_pnpm)" install --frozen-lockfile --lockfile-only --ignore-scripts --reporter=silent </dev/null ) \
        || { echo "LOCKFILE csi-spl-wui/pnpm-lock.yaml does not match package.json -- run pnpm install and commit the lock"; rc=1; } ;;
    lint-gitleaks)
      local gbase; gbase="$(git -C "$tree" merge-base "${PRE_PUSH_BASE:-origin/master}" HEAD 2>/dev/null)"
      if [[ -n "$gbase" && "$gbase" != "$(git -C "$tree" rev-parse HEAD)" ]]; then
        SEC_SCAN_ROOT="$tree" SEC_SCAN_GITLEAKS_LOG_OPTS="$gbase..HEAD" _sec_scan_secrets || rc=$?
      fi ;;
    lint-shellcheck) SEC_SHELLCHECK_ROOT="$tree" SEC_SHELLCHECK_FILES="$files" do_sec_shellcheck || rc=$? ;;
    lint-actionlint) SEC_ACTIONLINT_ROOT="$tree" SEC_ACTIONLINT_FILES="$files" do_sec_actionlint || rc=$? ;;
    lint-hadolint)   SEC_HADOLINT_ROOT="$tree" SEC_HADOLINT_FILES="$files" do_sec_hadolint || rc=$? ;;
    lint-eslint)     SEC_ESLINT_DIR="$(_ppl_eslint_dir)" SEC_ESLINT_ROOT="$tree" SEC_ESLINT_FILES="$files" do_sec_eslint || rc=$? ;;
    lint-trufflehog)
      # The list goes through a file: full mode's whole-tree list in one env
      # var is over the 128 KB cap of an env string, and every exec then fails
      # with E2BIG ("Argument list too long") before the scanner starts. A
      # process substitution (/dev/fd/N), not a temp file: a killed run leaves
      # nothing behind in TMPDIR.
      SEC_TRUFFLEHOG_ROOT="$tree" SEC_TRUFFLEHOG_FILES_FROM=<(printf '%s\n' "$files") do_sec_trufflehog || rc=$? ;;
    lint-mdlinks)
      local -a mds=(); mapfile -t mds <<<"$files"
      ( cd "$tree" && python3 "$(_ppl_scripts)/md-rel-links.py" "${mds[@]}" ) || rc=$? ;;
    lint-sigpipe)
      local -a scripts=(); mapfile -t scripts <<<"$files"
      ( cd "$tree" && bash "$(_ppl_scripts)/sigpipe-lint.sh" "${scripts[@]}" ) || rc=1 ;;
    lint-tmp-path)
      local -a tf=()
      mapfile -t tf < <(_ppl_tmp_files "$tree")
      [[ ${#tf[@]} -eq 0 ]] && return 0
      ( cd "$tree" && python3 "$(_ppl_scripts)/tmp-path-lint.py" "${tf[@]}" ) || rc=1 ;;
    lint-test-timing) _ppl_test_timing "$tree" "$files" || rc=1 ;;
    lint-new-sh-cap) [[ "$tree" != "${_PP_TOP:-}" ]] || NEW_SH_CAP_TREE="$tree" NEW_SH_CAP_BASE="" do_check_new_sh_cap || rc=1 ;;
    lint-checkov)    SEC_CHECKOV_ROOT="$tree" do_sec_checkov || rc=$? ;;
    lint-semgrep)
      if [[ "${_PPL_FILES[$sc]:-}" == ALL ]]; then SEC_SEMGREP_ROOT="$tree" do_sec_semgrep || rc=$?
      else SEC_SEMGREP_ROOT="$tree" SEC_SEMGREP_DIRS="$(printf '%s\n' "$files" | paste -sd' ' -)" do_sec_semgrep || rc=$?
      fi ;;
    lint-gomod)
      ( cd "$tree/csi-spl-api/src/go/spool-hub-api" || exit 1
        export GOFLAGS=-mod=mod GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local
        # shellcheck source=/dev/null
        source ../../bash/use-go-toolchain.sh && spl_export_go_path || exit 127
        go mod tidy -diff ) || { echo "GO MOD: go.mod/go.sum are not tidy -- run 'go mod tidy' in csi-spl-api/src/go/spool-hub-api"; rc=1; } ;;
    lint-gosec)      _ppl_gosec "$tree" "$files" || rc=$? ;;
  esac
  [[ "$rc" -eq 0 ]] && return 0
  # rc 127 stays 127 so the gate reports an environment gap, never "pre-existing".
  [[ "$rc" -eq 127 ]] && return 127
  if [[ "$tree" == "${_PP_TOP:-}" ]]; then
    do_log "ERROR pre-push: $sc found something -- reproduce it with: $(_ppl_repro "$sc")"
  fi
  return 1
}

# The SFC check resolves typescript + vue from the pushing tree's WUI
# node_modules; a fresh worktree has none, so install them (the wui part
# would install them anyway, a few lines later).
_ppl_wui_modules() {
  local wui="${_PP_TOP:-.}/csi-spl-wui" pn
  [[ -d "$wui/node_modules/typescript" && -d "$wui/node_modules/vue" ]] && return 0
  pn="$(_pp_pnpm)" || { echo "pnpm not found"; return 127; }
  echo "pre-push: WUI node_modules absent -- pnpm install --frozen-lockfile (once per worktree)"
  ( cd "$wui" && export PATH="$HOME/.local/bin:$PATH" && CI=1 "$pn" install --frozen-lockfile --reporter=silent </dev/null )
}

# Forward-only + PG16 parse. On the BASE tree there is no edit to refuse and
# a new file is absent, so it passes there: a finding is always "new".
_ppl_migration() {  # <tree>
  local tree="$1" base="${PRE_PUSH_BASE:-origin/master}" f rc=0 ok="${SPL_MIGRATION_EDIT_OK:-}"
  [[ "$tree" == "${_PP_TOP:-}" ]] || return 0
  local -a parse=()
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    if git -C "$tree" cat-file -e "$base:$f" 2>/dev/null; then
      if [[ -f "$tree/$f" ]] && git -C "$tree" diff --quiet "$base" -- "$f" 2>/dev/null; then continue; fi
      if [[ -n "$ok" && " $ok " == *" $f "* ]]; then
        do_log "WARN pre-push: SPL_MIGRATION_EDIT_OK -- the edit of $f (already on $base) is ALLOWED by the pusher"
        [[ -f "$tree/$f" ]] && parse+=("$f")
        continue
      fi
      echo "MIGRATION $f is already on $base and was edited, renamed or deleted -- add a NEW NNNN file instead (migrate.go refuses a changed sha256 at deploy)"
      rc=1
    elif [[ -f "$tree/$f" && "$f" != */spool-hub-roles/* ]]; then
      parse+=("$f")
    fi
  done <<<"${_PPL_FILES[lint-migration]:-}"
  if [[ "${#parse[@]}" -gt 0 ]]; then
    ( cd "$tree" && "$(_ppl_pglast_py)" -c '
import sys, pglast
bad = 0
for f in sys.argv[1:]:
    try:
        pglast.parse_sql(open(f, encoding="utf-8").read())
    except Exception as exc:
        bad += 1
        print("MIGRATION %s: PG16 parse: %s" % (f, " ".join(str(exc).split())))
sys.exit(1 if bad else 0)' "${parse[@]}" ) || rc=1
  fi
  _ppl_migration_prefixes "$tree" "$base" || rc=1
  return "$rc"
}

# Prefix rules over the whole dir (spec 072 A45): NNNN_<name>.sql, one file per
# prefix (_PPL_MIG_PREFIX_OK excepted), and the files new against <base> take
# head+1, head+2, .. in order: migrate.go applies files in name order and
# skips none, so a new 0007 would run on databases already at the head. A new
# file may skip numbers that are all claimed on the remote (another lane's
# do_rdb_migration_next, not landed yet, SPL-5515): a hole is harmless.
_ppl_migration_prefixes() {  # <tree> <base>
  local tree="$1" base="$2" f n p head=0 rc=0 next claims=- free
  local -A seen=() onbase=()
  local -a news=()
  [[ -d "$tree/$_PPL_MIG_DIR" ]] || return 0
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    n="${f##*/}"; onbase[$n]=1
    [[ "$n" =~ ^([0-9]{4})_ ]] && p=$((10#${BASH_REMATCH[1]})) && ((p > head)) && head=$p
  done < <(git -C "$tree" ls-tree --name-only "$base" -- "$_PPL_MIG_DIR/" 2>/dev/null)
  for f in "$tree/$_PPL_MIG_DIR"/*.sql; do
    [[ -f "$f" ]] || continue
    n="${f##*/}"
    if [[ ! "$n" =~ ^([0-9]{4})_[a-z0-9_]+\.sql$ ]]; then
      echo "MIGRATION $_PPL_MIG_DIR/$n: the name is not NNNN_<lower_snake>.sql"; rc=1; continue
    fi
    p="${BASH_REMATCH[1]}"
    seen[$p]+="${seen[$p]:+ }$n"
    [[ -n "${onbase[$n]:-}" ]] || news+=("$n")
  done
  for p in $(printf '%s\n' "${!seen[@]}" | sort); do
    [[ "${seen[$p]}" == *" "* && "${seen[$p]}" != "$_PPL_MIG_PREFIX_OK" ]] || continue
    [[ "$claims" != - ]] || claims="$(_ppl_mig_claims "$tree" "$base")"
    free="$(_ppl_mig_free "$head" "$claims")"
    echo "MIGRATION prefix $p is taken by more than one file: ${seen[$p]} -- renumber the new one to $free, the next unclaimed number ($(_ppl_mig_hint))"
    rc=1
  done
  next=$((head + 1))
  for n in $(printf '%s\n' "${news[@]}" | sort); do
    p=$((10#${n:0:4}))
    if ((p > next)); then
      [[ "$claims" != - ]] || claims="$(_ppl_mig_claims "$tree" "$base")"
      _ppl_mig_all_claimed "$claims" "$next" "$((p - 1))" && next=$p
    fi
    if ((p != next)); then
      [[ "$claims" != - ]] || claims="$(_ppl_mig_claims "$tree" "$base")"
      free="$(_ppl_mig_free "$head" "$claims")"
      echo "MIGRATION $_PPL_MIG_DIR/$n is new but its prefix is not $(printf '%04d' "$next") (the head on $base is $(printf '%04d' "$head"); the next unclaimed number is $free) -- migrate.go would apply it out of order on every database ($(_ppl_mig_hint))"
      rc=1
    fi
    next=$((p + 1))
  done
  return "$rc"
}

_ppl_mig_hint() { echo "claim one: cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next"; }

# The NNNN claimed on the remote by do_rdb_migration_next (refs/rdb-claims/),
# one per line. The remote: PRE_PUSH_MIG_REMOTE, else the remote part of
# <base> (origin/master -> origin), else origin. Unreadable -> nothing claimed,
# so the rules fall back to strict head+1. Read only when a rule needs it.
_ppl_mig_claims() {  # <tree> <base>
  local remote="${PRE_PUSH_MIG_REMOTE:-}" out
  if [[ -z "$remote" ]]; then
    if [[ "$2" == */* ]]; then remote="${2%%/*}"; else remote=origin; fi
  fi
  out="$(timeout 20 git -C "$1" ls-remote "$remote" 'refs/rdb-claims/*' 2>/dev/null)" || out=""
  sed -nE 's#.*[[:space:]]refs/rdb-claims/([0-9]{4})$#\1#p' <<<"$out"
}

# _ppl_mig_all_claimed <claims> <from> <to> -> 0 when every number from..to is claimed
_ppl_mig_all_claimed() {
  local i
  for ((i = $2; i <= $3; i++)); do
    grep -qx "$(printf '%04d' "$i")" <<<"$1" || return 1
  done
}

# _ppl_mig_free <head> <claims> -> max(head, highest claim) + 1, as NNNN
_ppl_mig_free() {
  local c m="$1"
  while IFS= read -r c; do [[ -n "$c" ]] && ((10#$c > m)) && m=$((10#$c)); done <<<"$2"
  printf '%04d' "$((m + 1))"
}

# Bound one lint part. timeout cannot run a shell function, and a fresh bash
# drops _PPL_FILES, _PP_TOP and this file's BASH_SOURCE (the scanners resolve
# their scripts and baselines from it), so the part runs in a forked subshell
# in its own process group. GNU timeout bounds the wait; 124/137 kills that
# group (TERM, then KILL after 10s, timeout's -k) and is the part's rc, so
# the gate logs TIMED OUT. rc 0, 1 and 127 pass through.
_ppl_run_timed() {  # <scanner> <tree>  caller is _pp_part_lint_*
  local sc="$1" tree="$2" pg tw rc=0 trc=0 i
  set -m
  ( set +m; _ppl_run_one "$sc" "$tree" ) &
  pg=$!
  set +m
  timeout -k 10 "$(_pp_budget "${FUNCNAME[1]}")" tail --pid="$pg" -f /dev/null >/dev/null 2>&1 &
  tw=$!
  while kill -0 "$pg" 2>/dev/null && kill -0 "$tw" 2>/dev/null; do sleep 0.1; done
  if ! kill -0 "$pg" 2>/dev/null; then
    wait "$pg" 2>/dev/null || rc=$?
    kill "$tw" 2>/dev/null || true
    wait "$tw" 2>/dev/null || true
    return "$rc"
  fi
  wait "$tw" 2>/dev/null || trc=$?
  kill -TERM -- "-$pg" 2>/dev/null || true
  for ((i = 0; i < 100; i++)); do
    kill -0 "$pg" 2>/dev/null || break
    sleep 0.1
  done
  kill -KILL -- "-$pg" 2>/dev/null || true
  wait "$pg" 2>/dev/null || true
  [[ "$trc" -eq 137 ]] && return 137
  return 124
}

# One function per lint part, the shape _pp_run calls: <fn> <tree>.
_pp_part_lint_syntax_bash() { _ppl_run_timed lint-syntax-bash "$1"; }
_pp_part_lint_syntax_yaml() { _ppl_run_timed lint-syntax-yaml "$1"; }
_pp_part_lint_syntax_json() { _ppl_run_timed lint-syntax-json "$1"; }
_pp_part_lint_syntax_toml() { _ppl_run_timed lint-syntax-toml "$1"; }
_pp_part_lint_syntax_make() { _ppl_run_timed lint-syntax-make "$1"; }
_pp_part_lint_shellcheck() { _ppl_run_timed lint-shellcheck "$1"; }
_pp_part_lint_actionlint() { _ppl_run_timed lint-actionlint "$1"; }
_pp_part_lint_hadolint()   { _ppl_run_timed lint-hadolint "$1"; }
_pp_part_lint_eslint()     { _ppl_run_timed lint-eslint "$1"; }
_pp_part_lint_trufflehog() { _ppl_run_timed lint-trufflehog "$1"; }
_pp_part_lint_mdlinks()    { _ppl_run_timed lint-mdlinks "$1"; }
_pp_part_lint_migration()  { _ppl_run_timed lint-migration "$1"; }
_pp_part_lint_compose()    { _ppl_run_timed lint-compose "$1"; }
_pp_part_lint_gitleaks()   { _ppl_run_timed lint-gitleaks "$1"; }
_pp_part_lint_py()         { _ppl_run_timed lint-py "$1"; }
_pp_part_lint_py_heredoc() { _ppl_run_timed lint-py-heredoc "$1"; }
_pp_part_lint_tf()         { _ppl_run_timed lint-tf "$1"; }
_pp_part_lint_wui_syntax() { _ppl_run_timed lint-wui-syntax "$1"; }
_pp_part_lint_wui_lock()   { _ppl_run_timed lint-wui-lock "$1"; }
_pp_part_lint_checkov()    { _ppl_run_timed lint-checkov "$1"; }
_pp_part_lint_semgrep()    { _ppl_run_timed lint-semgrep "$1"; }
_pp_part_lint_gomod()      { _ppl_run_timed lint-gomod "$1"; }
_pp_part_lint_gosec()      { _ppl_run_timed lint-gosec "$1"; }
_pp_part_lint_sigpipe()    { _ppl_run_timed lint-sigpipe "$1"; }
_pp_part_lint_tmp_path()   { _ppl_run_timed lint-tmp-path "$1"; }
_pp_part_lint_test_timing() { _ppl_run_timed lint-test-timing "$1"; }
_pp_part_lint_new_sh_cap() { _ppl_run_timed lint-new-sh-cap "$1"; }

# lint-test-timing (SPL-8395): the lines the push ADDS to its test files may
# not assert a fixed wall-clock bound of <= 10 s. On the BASE tree there is no
# added line, so it passes there: a finding is always new. A hit named in
# SPL_TIMING_ASSERT_OK (<file:line>, space-separated) is allowed and logged.
_ppl_test_timing() {  # <tree> <files>
  local tree="$1" base="${PRE_PUSH_BASE:-origin/master}" rc=0 out line
  [[ "$tree" == "${_PP_TOP:-}" ]] || return 0
  local -a tf=(); mapfile -t tf <<<"$2"
  out="$(cd "$tree" && python3 "$(_ppl_scripts)/timing-assert-lint.py" --diff-base "$base" \
    --ok "${SPL_TIMING_ASSERT_OK:-}" "${tf[@]}" 2>&1)" || rc=$?
  while IFS= read -r line; do
    if [[ "$line" == ALLOWED\ * ]]; then
      do_log "WARN pre-push: SPL_TIMING_ASSERT_OK -- the fixed timing bound ${line#ALLOWED } is ALLOWED by the pusher"
    elif [[ -n "$line" ]]; then
      echo "$line"
    fi
  done <<<"$out"
  return "$rc"
}

# Spelling: WARN only (owner: no CI gate yet). typos-cli with the repo-root
# _typos.toml on the touched whole files, reporting only the lines the push
# ADDS, so old debt never shows. One verdict line; a missing typos is a WARN
# too, never a block.
_ppl_typos() {  # <changed> <tree>
  local changed="$1" tree="$2" f start="$SECONDS" out n added base mb
  base="${PRE_PUSH_BASE:-origin/master}"
  local -a files=()
  while IFS= read -r f; do
    [[ -n "$f" && -f "$tree/$f" ]] && files+=("$f")
  done <<<"$changed"
  [[ "${#files[@]}" -gt 0 ]] || { _pp_verdict lint-typos SKIP-untouched 0; return 0; }
  if ! command -v typos >/dev/null 2>&1; then
    _pp_verdict lint-typos WARN-missing-tool 0 "typos -- cd csi-spl-iac && ./run -a do_install_lint_tools"
    do_log "WARN pre-push: typos not installed, spelling check skipped (WARN only) -- cd csi-spl-iac && ./run -a do_install_lint_tools"
    return 0
  fi
  mb="$(git -C "$tree" merge-base "$base" HEAD 2>/dev/null)"
  # <file>:<line> of every added line: committed + working tree vs the merge
  # base, and every line of an untracked file.
  added="$( { [[ -n "$mb" ]] && git -C "$tree" diff -U0 "$mb" -- "${files[@]}" 2>/dev/null | awk '
      /^\+\+\+ b\//{f=substr($0,7)} /^@@/{split($3,a,/[+,]/); s=a[2]; c=(a[3]==""?1:a[3]); for(i=0;i<c;i++) print f":"s+i}'
    git -C "$tree" ls-files --others --exclude-standard -- "${files[@]}" 2>/dev/null | while IFS= read -r f; do
      awk -v f="$f" '{print f":"NR}' "$tree/$f"; done; } )"
  out="$(cd "$tree" && typos --format brief --force-exclude -- "${files[@]}" 2>/dev/null \
    | awk -F: 'NR==FNR{ok[$1":"$2]=1; next} ($1":"$2) in ok' <(printf '%s\n' "$added") -)"
  n="$(printf '%s' "$out" | grep -c . || true)"
  if [[ "$n" -gt 0 ]]; then
    _pp_verdict lint-typos WARN-typos "$((SECONDS - start))" "n=$n"
    do_log "WARN pre-push: $n possible typo(s) on lines this push adds (WARN only; fix, or add a real word to _typos.toml):"
    printf '%s\n' "$out" | sed 's/^/  /'
  else
    _pp_verdict lint-typos PASS "$((SECONDS - start))"
  fi
  _pp_record "typos (added lines, WARN only: $n)" "$([[ "$n" -gt 0 ]] && echo WARN || echo PASS)" "$((SECONDS - start))"
}

do_check_pre_push_lint() {
  PRE_PUSH_ONLY=lint do_check_pre_push
}
