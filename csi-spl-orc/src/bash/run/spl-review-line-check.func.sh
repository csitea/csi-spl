#!/bin/bash
#------------------------------------------------------------------------------
# @description Check an R7 review line against the reviewer's own session
# @description journal, read-only (refactor round 11 row 06; plan section 1:
# @description `review: <id>@<box> <vendor> PASS|FAIL <sha> ran: <commands> |
# @description read: <output> | log: <id>@<box>:<path>`). A commit message
# @description carries the box-free form (SPL-5634: the commit-message sweep bans
# @description a box shorthand and a /home/<user>/ path): `review: <id> <vendor>
# @description ... | log: <id>:~/<path>`. A bare <id> is on this box when this
# @description box's registry{,.retired}.tsv has a row of it and its log exists
# @description here, else on another box (exit 2 as for a named one); `~/<path>` is read under the first
# @description home (this user's, then each passwd user's, uid 1000..59999)
# @description holding it. Header and log: use the same form. The dispatcher read
# @description journals by hand 4 times in round 10; this is that read, named.
# @description A review a rotation split over sessions names each one, `| log:
# @description <id>[@<box>]:<path>` per session (SPL-6956): every log: is the
# @description header's id and box (any other is SYNTAX FAIL, exit 1), each is
# @description read as one log below, and a name counts when any of them has it.
# @description A FAIL line names its defects: no `W<n>` anywhere in REVIEW_LINE
# @description is `SYNTAX FAIL`, exit 1 (spec 157 Rule 1, SPL-4251).
# @description Every test the `ran:` part names (`*.tst.sh`, `test-*.sh` but
# @description not a `*.inc.sh` helper, a `run-all-tests.sh` suite, `*.test.mjs`,
# @description `*_test.go` by basename, `go test <pkg>`, `pnpm run <script>`,
# @description a mocha `*.spec.js` by basename, `mocha <file or dir>` per
# @description operand, also `npx mocha`; SPL-8961: csi-web's tests, a Python
# @description unittest: `test_*.py` by basename or `python3 -m unittest <test_*>`,
# @description one test in either form; its log command must RUN it, a cat or a
# @description grep of the file does not count, SPL-10210),
# @description and every action (`./run -a do_<x>`, `--actions do_<x>`) and
# @description other `*.py` / `*.sh` script it names (SPL-6852; checked, but no
# @description test: a ran: of actions alone still names no test; plain git, gh,
# @description ls reads stay unchecked; a name only inside a `( ... )` aside is
# @description no claim, and a `go test` claim matches a log command by its
# @description -run pattern, quotes stripped, and packages, whatever its other
# @description flags and their order, SPL-8944),
# @description needs a `"command"` value in the `log:` file that names it: a
# @description claude `.jsonl`, a vibe journal file or session dir or a grok
# @description `chat_history.jsonl` (with, once grok compacted the session, the
# @description `- command:` of each Assistant `[tool_request: ...]` in its
# @description `compaction/segment_*.md`, in order, SPL-7949; a segment's summary,
# @description its other turns, prose and outputs never count) or an agy `transcript.jsonl` /
# @description `transcript_full.jsonl` (`args.CommandLine` of a `run_command`
# @description tool call, JSON-quoted in `transcript.jsonl`); a dir is read whole (every `*.json` and
# @description `*.jsonl` under it), but only ONE session: a dir holding 2 or more
# @description session dirs (children with `CURRENT` or `journal/`, the vibe
# @description store root) is refused, exit 1. The command is found as a JSON key or inside a
# @description JSON-encoded arguments string. vibe compacts a session into
# @description `chunks/*.json` and deletes the journal file a line named: such a
# @description gone `<session>/journal/<n>.jsonl` is read as its session dir. Tool OUTPUT never counts:
# @description a `git diff --stat` that lists a test file is not its run.
# @description Nor does the review line's own text (SPL-5116): a `REVIEW_LINE=`
# @description value and `review: ... | log: ...` text are cut from each command
# @description before the match, so re-running this check clears nothing. What
# @description is proven is that the name is in a command, not that it ran: a
# @description name inside another command (an echo, a grep, a cat) still counts,
# @description but not inside a read of a `*.log` file (grep, sed, cat, tail,
# @description head, awk, jq, sort, cut, uniq, wc on it, and the pipeline it
# @description starts; SPL-6956: an R7 grep-ed another session's prepush-r2.log):
# @description that output is no run, nor is a command naming a `.log` that does
# @description not parse (an unbalanced quote). A quoted word of a command with
# @description a `.log` stays one word (`-run 'A|B'`, SPL-10319). Limit: a read of another output
# @description file (a `.txt`, `.out`) or by another tool (python3) still counts.
# @description Never fetches a log from another box: run it on the reviewer's,
# @description as a user who can read the reviewer's home, or as any user that
# @description may `sudo -n -u` the log's owner (the passwd user whose home the
# @description path is under, else the owner of its nearest existing parent):
# @description a log not readable as this user is read that way, with a
# @description `NOTE read as <owner> (sudo -n)` line.
# @description The log must be the reviewer's own session (bug round 8 row 01):
# @description an agent id found by (a) vibe `meta.json` (`environment.
# @description working_directory` or top-level `origin_directory`), looked up
# @description from the path up to the session dir, (b) a claude project slug
# @description `-opt-csi-csi-spl-wt-<id>`, (c) `/var/spool-hub/<id>/`, (d) an
# @description agy `/brain/<uuid>`: the seed's `spool agent id is <id>` (or its
# @description `/var/spool-hub/<id>/lifetime/` pointer) in the first user input,
# @description else its `cache/last_conversations.json` worktree row, and not
# @description the reviewer -> `FATAL log <path> belongs to agent <found>, not
# @description reviewer <id>`, exit 1. No rule matches (another repo's worktree,
# @description a seat outside a worktree): only the commands are checked.
# @description A ran: that names no test (`ran: none` included) is
# @description `MISSING ran: names no test`, exit 3, unless the line's sha
# @description is a docs-only commit in REVIEW_LINE_REPO (bug round 22 row 01,
# @description rulebook 2.7.4): its change set, merge-base(<master>,
# @description sha)..sha, or the commit's own once it is on master, touches
# @description only `*.md` and `csi-spl-doc/` paths, both sides of a rename
# @description -> `DOCS-ONLY <sha>`, and the log is still read (its owner
# @description checked, `OK 0 of 0`). Once landed (or with no origin/master)
# @description the change set is the commit's own: a docs head on top of
# @description code passes then, so the check before the land is the one
# @description that refuses that branch.
# @description Prints `MISSING <name>` per test not run (exit 3), else
# @description `OK <n> of <n>`, the names counted at its end. Exit 2: the log is on another box (named),
# @description with the exact command to run there. REVIEW_LINE_SYNTAX=1 then
# @description checks here what needs no log: the section 1 format, a 40-hex
# @description sha, reviewer = log: owner, the vendor is the id's and any
# @description registry.tsv row of it, ran: names a test or the sha is
# @description docs-only (`SYNTAX OK`, exit 0;
# @description `SYNTAX FAIL <why>`, exit 1); the run itself stays unchecked.
# @description The reviewer part (a `<[acgmoqu]-NNN>@<box>` id = the log: owner,
# @description the vendor of the id and of its registry row) is checked on
# @description both branches: on this box a failure is `SYNTAX FAIL`, exit 1.
# @description Exit 1: no line, no `log:`, or the log cannot be read, not even
# @description through `sudo -n -u <owner>` (the FATAL names the command to run
# @description as the owner).
# @description A whole test set may come from CI (SPL-9277, owner msg
# @description a1fe6f51): `CI <run id> job <job id>` in ran: is read with `gh run
# @description view` and holds only when the run is of the line's sha and green,
# @description and that job (every k/n shard of it) finished with success and
# @description runs a whole set (_SPL_RLC_CI_SUITES; a mapped job does not).
# @description Anything else is `MISSING CI ...` naming the job, exit 3 (SYNTAX
# @description FAIL with REVIEW_LINE_SYNTAX=1); gh not answering is FATAL, exit
# @description 1. A ran: of such runs alone names no box test: it holds only for
# @description a change that adds or touches no test file.
# @description A WUI commit (SPL-3438, CI failures panel I11): when the line's
# @description sha is a commit in REVIEW_LINE_REPO touching csi-spl-wui/, the
# @description e2e files the pre-push map selects for it (csi-spl-iac's
# @description check-pre-push-e2e.func.sh, its cap, on the commit's own tree;
# @description the change is merge-base(<master>, sha)..sha, or sha^..sha once
# @description it is on master) are printed as `E2E <sha> selects: ...`,
# @description and each one ran: does not name by a `tests/e2e/<file>` path (a
# @description `tests/unit/<file>` of the same basename is not it, SPL-6978) is
# @description `MISSING e2e <file>`, exit 3
# @description (`SYNTAX FAIL` with REVIEW_LINE_SYNTAX=1 for a log elsewhere); the
# @description path is a whole word (SPL-7010: not `.test.mjs.bak`, `.mjsx`,
# @description `my.tests/e2e/`), and the log must hold that path, not only its
# @description basename (a bare-basename ran: entry keeps the basename rule). A
# @description bare `<file>.test.mjs` operand of `run-e2e-tests.mjs` names it too
# @description (the runner filters tests/e2e/ by it, SPL-9067), when the log
# @description runs it as an operand of that runner. The
# @description CODE seat of a two-seat review (SPL-8794, spec 206
# @description two-reviewer-split.md section 5) leaves them to the TESTS seat: a
# @description selected file its read: names as `NOT RUN tests/e2e/<file>: TESTS
# @description half, <pair slug>` (or in a comma list before that colon) is
# @description printed as `E2E-HALF <file> ...`, not MISSING. The reviewer's
# @description brief here decides the half when it names the sha: only
# @description `Review-Half: CODE` with that slug as its Review-Pair: is let
# @description through, or a slug whose dispatch brief says `Review-Half:
# @description TESTS` and names the sha (a re-placed TESTS half, SPL-8918). No such brief: the line's word is taken, with a NOTE;
# @description do_spl_review_go still wants the pair's full run. A name in ran:
# @description that no command ran is MISSING in either half. A
# @description sha that is no commit in the repo is void (rulebook 2.7.4):
# @description FATAL, exit 1 (`SYNTAX FAIL` on the syntax path).
# @description <master> is origin's master as `git ls-remote origin` reads it
# @description now (fetched when its commit is not here), never this box's
# @description origin/master alone, so one sha has one change set and one e2e
# @description selection on every box (SPL-6852: a stale ref older than the
# @description fork point of b398c9e3a selected 5 files where a fresh one
# @description selected 11). No origin remote: origin/master. Origin not
# @description readable or not fetchable: this box's origin/master, with a
# @description `NOTE ... may be stale` line.
# @description An agy PASS (SPL-9576; a one-seat review or a CODE half) is
# @description also asked what the reviewer was shown: the harness cuts the
# @description middle of a command output over about 10 KB. A changed code line
# @description that stood only in such a cut, in no other tool output, is
# @description `MISSING SHOWN <file> lines <n>`, exit 3: read them and run the
# @description check again. Read from transcript_full.jsonl beside the named log
# @description (transcript.jsonl shortens every record by itself). Tests, docs,
# @description generated files, locales and comments are not counted; a line
# @description never printed at all is a NOTE. No full log, or one of an unknown
# @description form: a WARN, not refused. The code: spl-review-line-shown.func.sh.
# @param REVIEW_LINE (required) - the review line, as in the landing commit
# @param REVIEW_LINE_SYNTAX (optional) - 1: a log on another box gets the syntax check here
# @param REVIEW_LINE_BOX (optional) - this box; default SPOOL_BOX_TAG, else box.env, else hostname -s
# @param REVIEW_LINE_REPO (optional) - the repo the line's sha is read in; default this checkout
# @param REVIEW_LINE_E2E_KEEP (optional) - the folder that keeps the e2e selections, this user's own, mode 0700; default ~/.cache/csi-spl/review-e2e
# @example REVIEW_LINE='review: m-159@box-a mistral PASS <sha> ran: bash spl-review-line-check.tst.sh | read: 3 PASS | log: m-159@box-a:/path/journal' ./run -a do_spl_review_line_check
# @example REVIEW_LINE='review: m-159 mistral PASS <sha> ran: bash spl-review-line-check.tst.sh | read: 3 PASS | log: m-159:~/path/journal' ./run -a do_spl_review_line_check
# @example REVIEW_LINE='review: c-139 claude PASS <sha> ran: bash spl-review-line-check.tst.sh | read: 3 PASS | log: c-139:~/s1.jsonl | log: c-139:~/s2.jsonl' ./run -a do_spl_review_line_check
#------------------------------------------------------------------------------
do_spl_review_line_check() {
  local line="${REVIEW_LINE:-}" ran box path me names rid logs paths=() cmds rc
  [[ -n "$line" ]] || { echo "FATAL REVIEW_LINE must be set (the 'review: ...' line)"; return 1; }
  line="${line#"${line%%review: *}"}"
  [[ "$line" == "review: "* ]] || { echo "FATAL REVIEW_LINE holds no 'review: ' line"; return 1; }
  logs="$(_spl_review_line_logs "${line%%$'\n'*}")"
  [[ -n "$logs" ]] || { echo "FATAL the line has no '| log: <id>[@<box>]:<path>'"; return 1; }
  me="$(_spl_review_line_box)"
  _spl_review_line_owners "${line%%$'\n'*}" || return 1
  local _SPL_RLC_MASTER; _SPL_RLC_MASTER="$(_spl_review_line_master "$(_spl_review_line_repo)")"
  while IFS=$'\x1f' read -r rid box path; do
    path="$(_spl_review_line_tilde "$path")"
    [[ -n "$box" ]] || box="$(_spl_review_line_id_box "$rid" "$me" "$path")"
    [[ "$box" == "$me" ]] || { _spl_review_line_remote "$line" "${box:-the box of $rid (no registry row or no log of it here)}" "$me"; return $?; }
    paths+=("$path")
  done <<<"$logs"
  rid="${logs%%$'\x1f'*}"
  _spl_review_line_reviewer "${line%%$'\n'*}" || return 1
  _spl_review_line_defects "$line" || return 1
  ran="${line#* ran: }"
  [[ "$ran" != "$line" ]] || { echo "FATAL the line has no ' ran: '"; return 1; }
  ran="${ran%% | read: *}" ran="${ran%% | log: *}"
  names="$(_spl_review_line_names "$ran")"
  _spl_review_line_ci "$line" "$ran" || return $?
  local e2e=0
  if [[ -n "$(_spl_review_line_tests "$names")" ]] || _spl_review_line_ci_only "$line" "$ran"; then
    _spl_review_line_e2e "$line" "${SPOOL_ROOT:-/var/spool-hub}/$rid/lifetime/brief.md"
    case $? in 0) ;; 1) e2e=3 ;; *) return 1 ;; esac
  else
    _spl_review_line_docs_only "$line" ||
      { echo "MISSING ran: names no test (*.tst.sh, test-*.sh, *.test.mjs, *_test.go, go test, pnpm run, test_*.py, python3 -m unittest <test_*>): '$ran'"; return 3; }
  fi
  cmds="$(mktemp "${TMPDIR:-/tmp}/csi-spl-rlc.XXXXXX")" || return 1
  for path in "${paths[@]}"; do
    _spl_review_line_read "$path" "$rid" "$me" "$line" "$cmds" || { rc=$?; rm -f "$cmds"; return "$rc"; }
  done
  _spl_review_line_match "$cmds" <<<"$names"; rc=$?
  rm -f "$cmds"
  (( rc == 0 )) || return "$rc"
  declare -F _spl_review_line_shown >/dev/null || source "${BASH_SOURCE[0]%/*}/spl-review-line-shown.func.sh"
  _spl_review_line_shown "$line" "$rid" "${paths[@]}" || return $?
  return "$e2e"
}

# _spl_review_line_logs <first line> - one `<id>\x1f<box>\x1f<path>` per
# `| log: <id>[@<box>]:<path>` part, in order (<box> empty for the box-free
# form). A review that a rotation split over two sessions names each one
# (SPL-6956: R7 of SPL-6896 crossed the 20:01Z rotation).
_spl_review_line_logs() {
  local rest="$1" rx='\| log: ([^[:space:]@:]+)(@([^[:space:]:]+))?:([^[:space:]]+)(.*)$'
  while [[ "$rest" =~ $rx ]]; do
    printf '%s\x1f%s\x1f%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]}"
    rest="${BASH_REMATCH[5]}"
  done
}

# _spl_review_line_read <path> <rid> <me> <line> <cmds file> - one log: read
# as this user, else through `sudo -n -u <owner>` (a NOTE says so); its owner
# checked and its commands appended to <cmds file> as one JSON line. rc 1 with
# a FATAL when it cannot be read or is not the reviewer's one session.
_spl_review_line_read() {
  local path owner='' out rc line
  path="$(_spl_review_line_vibe_session "$1")"
  if [[ ! -r "$path" ]]; then
    owner="$(_spl_review_line_owner "$path")"
    [[ -n "$owner" && "$owner" != "$(id -un)" ]] || { echo "FATAL log $path is not readable on $3 as $(id -un)"; return 1; }
    path="$(_spl_review_line_vibe_session "$path" "$owner")"
    _spl_review_line_as "$owner" test -r "$path" 2>/dev/null || {
      line="${4%%$'\n'*}"
      echo "FATAL log $path is not readable on $3 as $(id -un), nor through sudo -n -u $owner: run it as $owner: sudo -u $owner env REVIEW_LINE=${line@Q} ./run -a do_spl_review_line_check"
      return 1
    }
    echo "NOTE read as $owner (sudo -n)"
  fi
  spl_run_paths >/dev/null 2>&1 || true
  out="$(_spl_review_line_as "$owner" python3 -I -c "$_SPL_REVIEW_LINE_PY" read "$path" "$2" "${SPOOL_WT_ROOT:-${SPL_WT_ROOTS:-${SPL_WT_ROOT:-}}}")"; rc=$?
  (( rc == 0 )) || { echo "$out"; return "$rc"; }
  printf '%s\n' "$out" >>"$5"
}

# _spl_review_line_e2e <line> - for a sha that touches csi-spl-wui/, print the
# map's e2e selection and `MISSING e2e <file>` per file the ran: part does not
# name by a `tests/e2e/<file>` path (SPL-6978: a bare basename let
# tests/unit/<file> stand in for the e2e file) outside a `( ... )` aside
# (SPL-8944); rc 1 when one is missing, rc 2
# with a FATAL when the sha is no commit in the repo (or the map is gone),
# else 0 (no WUI change, no sha in the line: nothing asked). A file left to the
# TESTS seat (_spl_review_line_half_ok, given the [reviewer's brief]) is
# printed as E2E-HALF instead.
_spl_review_line_e2e() {
  local sha want f miss=0 ran ranE2e half slug
  [[ "$1" =~ \ (PASS|FAIL)\ ([0-9a-f]{7,40})\  ]] || return 0
  sha="${BASH_REMATCH[2]}"
  want="$(_spl_review_line_e2e_files "$sha")" || { echo "$want"; return 2; }
  [[ -n "$want" ]] || return 0
  echo "E2E ${sha:0:12} selects: $(paste -sd' ' <<<"$want")"
  ran="${1#* ran: }" ran="${ran%% | read: *}" ran="${ran%% | log: *}"
  ran="$(_spl_review_line_unparen "$ran")"
  ranE2e="$(_spl_review_line_e2e_paths "$ran" | sed 's#.*/##'; _spl_review_line_e2e_bare "$ran")"
  half="$(_spl_review_line_half "$1")"
  if [[ -n "$half" ]]; then _spl_review_line_half_ok "$half" "$sha" "${2:-}" || half=''; fi
  while IFS= read -r f; do
    grep -qxF "$f" <<<"$ranE2e" && continue
    slug="$(awk -F'\t' -v f="$f" '$1 == f {print $2; exit}' <<<"$half")"
    [[ -z "$slug" ]] || { echo "E2E-HALF $f not run by this CODE seat: left to the TESTS seat $slug"; continue; }
    echo "MISSING e2e $f: the e2e map selects it for ${sha:0:12}; run it and name it in ran: (only a CODE half may say in read: 'NOT RUN tests/e2e/$f: TESTS half, <pair slug>')"
    miss=1
  done <<<"$want"
  return "$miss"
}

# The wf 10 jobs that run a whole test set, by the start of their name; a
# mapped job (`orc: hermetic (mapped) ...`, `wui: mapped browser e2e`) runs
# only the files a base selects, and the run does not say which base.
_SPL_RLC_CI_SUITES='^(hub: (gofmt|Postgres gate|live tests)|wui: (unit tests|browser e2e)|iac: tfvars|orc: (hermetic action|feature|delivery-graph)|rust: |cnf: )'

# _spl_ci_run_read <run id> - run it in the repo: the run as `gh run view
# --json headSha,status,conclusion,jobs` gives it, but with EVERY job of its
# latest attempt: gh 2.23 gives only the first 30. rc 1 and the reason when
# GitHub does not answer or the jobs read are fewer than its total_count.
_spl_ci_run_read() {
  local run jobs
  run="$(timeout 60 gh api "repos/{owner}/{repo}/actions/runs/$1" 2>&1)" || { echo "${run:0:200}"; return 1; }
  jobs="$(timeout 120 gh api --paginate "repos/{owner}/{repo}/actions/runs/$1/jobs?per_page=100" 2>&1)" || { echo "${jobs:0:200}"; return 1; }
  # shellcheck disable=SC2016
  printf '%s\n%s' "$run" "$jobs" | jq -cs '.[0] as $r | [.[1:][].jobs[]] as $j | (.[1].total_count // -1) as $n
    | if ($j | length) != $n then "job list cut: \($j | length) of \($n) jobs read\n" | halt_error(1) else
      {headSha: $r.head_sha, status: $r.status, conclusion: ($r.conclusion // ""),
       jobs: [$j[] | {databaseId: .id, name, status, conclusion: (.conclusion // "")}]} end' 2>&1
}

# _spl_review_line_ci <line> <ran> - reads each `CI <run id> job <job id>` of
# the ran: part from GitHub: `CI-OK <run> <job name>` per one that holds, else
# `MISSING CI <run> job <id>: <job name>: <why>` and rc 3; rc 1 when gh does
# not answer; rc 0 with no output when ran: cites none. A run id with no job
# id is refused too: it says nothing about which set ran.
_spl_review_line_ci() {
  local sha run job json out rc=0
  [[ "$1" =~ \ (PASS|FAIL)\ ([0-9a-f]{7,40})\  ]] && sha="${BASH_REMATCH[2]}" || return 0
  while read -r _ run _ job; do
    [[ -n "$job" ]] || { echo "MISSING CI $run: name the job, 'CI $run job <job id>'"; rc=3; continue; }
    json="$(cd "$(_spl_review_line_repo)" && _spl_ci_run_read "$run")" &&
      out="$(jq -r --arg sha "$sha" --argjson job "$job" --arg suites "$_SPL_RLC_CI_SUITES" "$_SPL_RLC_CI_JQ" <<<"$json" 2>/dev/null)" && [[ -n "$out" ]] ||
      { echo "FATAL CI $run job $job: GitHub gives no whole run here: ${json:0:200}"; return 1; }
    if [[ "$out" == "OK "* ]]; then echo "CI-OK $run ${out#OK }"; else echo "MISSING CI $run job $job: $out"; rc=3; fi
  done < <(grep -oE '\bCI (run )?[0-9]{6,}( job [0-9]+)?' <<<"$2" | sed 's/^CI run /CI /' | sort -u)
  return "$rc"
}

# shellcheck disable=SC2016
_SPL_RLC_CI_JQ='
def st: if .status != "completed" then .status else .conclusion end;
def base: sub(" [0-9]+/[0-9]+$"; "");
. as $r | [.jobs[] | select(.databaseId == $job)][0] as $c
| if $c == null then "no such job in the run"
  elif ($r.headSha | startswith($sha) | not) then "\($c.name): the run is of \($r.headSha[0:12]), not \($sha[0:12])"
  elif ($c.name | test($suites) | not) then "\($c.name): this job runs no whole test set"
  else [$r.jobs[] | select((.name | base) == ($c.name | base))] as $set
  | ([$c.name | capture(" [0-9]+/(?<n>[0-9]+)$").n | tonumber][0] // 1) as $n
  | ([$set[] | select(st != "success")] + [$r.jobs[] | select(st | IN("success", "skipped", "neutral") | not)])[0] as $bad
  | if $bad != null then "\($bad.name): \($bad | st)"
    elif ($set | length) != $n then "\($c.name): \($set | length) of \($n) shards in the run"
    elif ($r | st) != "success" then "\($c.name): the run is \($r | st)"
    else "OK \($c.name | base)" end
  end'

# _spl_review_line_ci_only <line> <ran> - rc 0 when ran: cites a CI run (each
# one checked by _spl_review_line_ci before) and the change adds or touches no
# test file, so there is nothing to run on the box; else rc 1, with a NOTE
# naming the touched test files.
_spl_review_line_ci_only() {
  local repo sha new
  [[ "$2" =~ (^|[^A-Za-z0-9_])CI\ (run\ )?[0-9]{6,}\ job\ [0-9] && "$1" =~ \ (PASS|FAIL)\ ([0-9a-f]{7,40})\  ]] || return 1
  sha="${BASH_REMATCH[2]}" repo="$(_spl_review_line_repo)"
  new="$(git -C "$repo" diff --name-only --diff-filter=d "$(_spl_review_line_base "$repo" "$sha")" "$sha" 2>/dev/null)" || return 1
  new="$(grep -E '(\.tst\.sh|\.test\.mjs|_test\.go|\.spec\.js|(^|/)test[-_][^/]*\.(sh|py))$' <<<"$new")" || return 0
  echo "NOTE a cited CI run alone is not enough: run the test files this change touches on the box: $(paste -sd' ' <<<"$new")"
  return 1
}

# _spl_review_line_half <line> - one `<file>\t<pair slug>` per e2e path the
# read: part leaves to the other seat of a two-seat review: `NOT RUN
# <names>: TESTS half, <pair slug>` (SPL-8794). No slug, no `TESTS half` or a
# name that is no tests/e2e/ path: nothing.
_spl_review_line_half() {
  local rest="${1%%$'\n'*}" slug f
  local rx='NOT RUN ([^:;|]+): TESTS half, ([A-Za-z0-9][A-Za-z0-9._-]*)(.*)$'
  [[ "$rest" == *" | read: "* ]] || return 0
  rest="${rest#* | read: }" rest="${rest%% | log: *}"
  # leftmost entry first: the greedy (.*) keeps the ones after it
  while [[ "$rest" =~ $rx ]]; do
    rest="${BASH_REMATCH[3]}" slug="${BASH_REMATCH[2]%.}"
    while IFS= read -r f; do
      [[ -z "$f" ]] || printf '%s\t%s\n' "${f##*/}" "$slug"
    done < <(_spl_review_line_e2e_paths "${BASH_REMATCH[1]}")
  done
}

# _spl_review_line_half_ok <half rows> <sha> <reviewer's brief> - rc 0 when the
# line may leave e2e files to a TESTS seat: the brief, when it is readable and
# names the sha (an id is reused, so another seat's brief is not it), says
# `Review-Half: CODE` and its Review-Pair: is each row's slug; without such a
# brief the line's word, with a NOTE. Else rc 1 with a NOTE saying why.
_spl_review_line_half_ok() {
  local half pair
  if [[ -z "$3" || ! -r "$3" ]] || ! grep -qF -- "${2:0:12}" "$3"; then
    echo "NOTE no brief of the reviewer naming ${2:0:12} here: the CODE half is the line's own word; do_spl_review_go waits for the TESTS seat's run"
    return 0
  fi
  half="$(sed -nE 's/^Review-Half:[[:space:]]*(CODE|TESTS)([^A-Za-z].*)?$/\1/p' "$3" | sed -n 1p)"
  pair="$(sed -nE 's/^Review-Pair:[[:space:]]*([A-Za-z0-9._-]+).*$/\1/p' "$3" | sed -n 1p)"
  [[ "$half" == CODE ]] ||
    { echo "NOTE 'TESTS half' is refused: the reviewer's brief says Review-Half: ${half:-none (a one-seat review)}"; return 1; }
  local s
  while IFS= read -r s; do
    [[ "$s" == "$pair" ]] || _spl_review_line_tests_half "$s" "$2" ||
      { echo "NOTE 'TESTS half' is refused: the brief's Review-Pair: is ${pair:-missing}, not the slug the line names, and no TESTS-half brief $s names ${2:0:12}"; return 1; }
  done < <(cut -f2 <<<"$1" | sort -u)
}

# _spl_review_line_tests_half <slug> <sha> - rc 0 when the dispatch brief of
# <slug> (<spool root>/dispatch/briefs/<slug>.md or hand-<box>-<slug>.md) says
# `Review-Half: TESTS` and names the sha: the TESTS half was re-placed under a
# new slug while the CODE brief's Review-Pair: kept the first one (SPL-8918).
_spl_review_line_tests_half() {
  local f d="${SPOOL_ROOT:-/var/spool-hub}/dispatch/briefs"
  [[ "$1" =~ ^[A-Za-z0-9._-]+$ ]] || return 1
  for f in "$d/$1.md" "$d"/hand-*-"$1".md; do
    [[ -f "$f" ]] && grep -qF -- "${2:0:12}" "$f" &&
      grep -qE '^Review-Half:[[:space:]]*TESTS([^A-Za-z]|$)' "$f" && return 0
  done
  return 1
}

# _spl_review_line_e2e_paths <text> - one `tests/e2e/<file>.test.mjs` per
# e2e path in it: the path is a whole word (SPL-7010 N1: `.test.mjs.bak`,
# `.test.mjsx` and `my.tests/e2e/` passed the e2e column) that is
# `tests/e2e/<file>.test.mjs` or ends in `/tests/e2e/<file>.test.mjs`.
_spl_review_line_e2e_paths() {
  tr -c 'A-Za-z0-9._/-' '\n' <<<"$1" | sed -nE 's#^(.*/)?(tests/e2e/[A-Za-z0-9._-]+\.test\.mjs)$#\2#p'
}

# _spl_review_line_e2e_bare <text> - one bare `<file>.test.mjs` (no folder)
# per operand of a `run-e2e-tests.mjs` call in it, up to the end of that call
# (`;`, `|`, `&`, `(`, `)`). The runner takes a name with no `/` as a filter
# on tests/e2e/ alone, so it runs tests/e2e/<file> (SPL-9067: SPL-8976 and
# SPL-9005 held a PASS whose log ran `run-e2e-tests.mjs ... doc-path-links.test.mjs`).
# A bare name anywhere else (`node --test <file>`) is none: tests/unit/<file>
# would stand in for it (SPL-6978). The log must show it as an operand of
# that runner too (`e2eop`, _spl_review_line_names).
_spl_review_line_e2e_bare() {
  tr ';|&()' '\n\n\n\n\n' <<<"$1" | awk '{ on = 0
    for (i = 1; i <= NF; i++) { b = $i; sub(/.*\//, "", b)
      if (on && $i ~ /^[A-Za-z0-9._-]+\.test\.mjs$/) print $i
      if (b == "run-e2e-tests.mjs") on = 1 } }' | awk '!seen[$0]++'
}

# _spl_review_line_e2e_files <sha> - the basenames of the e2e files the
# pre-push map selects for the commit, read on its own tree (git archive of
# csi-spl-wui/src and tests/e2e into a temp dir); rc 1 with a FATAL line when
# the sha is no commit in the repo or the map file is missing.
_spl_review_line_e2e_files() {
  local repo map="${BASH_SOURCE[0]%/*}/../../../../csi-spl-iac/src/bash/run/check-pre-push-e2e.func.sh"
  local sha="$1" base changed tmp out files kept rc=0
  repo="$(_spl_review_line_repo)"
  git -C "$repo" cat-file -e "$sha^{commit}" 2>/dev/null ||
    { echo "FATAL $sha is no commit in ${repo:-this checkout}: a line whose sha does not resolve is void (fetch it, or set REVIEW_LINE_REPO)"; return 1; }
  base="$(_spl_review_line_base "$repo" "$sha")"
  changed="$(git -C "$repo" diff --name-only "$base" "$sha" -- csi-spl-wui 2>/dev/null)"
  [[ -n "$changed" ]] || return 0
  [[ -r "$map" ]] || { echo "FATAL the e2e map $map is missing"; return 1; }
  kept="$(_spl_review_line_kept_path "$repo" "$sha" "$base" "$map" "$changed")" || kept=""
  [[ -z "$kept" ]] || ! _spl_review_line_kept_read "$kept" || return 0
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/csi-spl-rlc.XXXXXX")" || return 1
  git -C "$repo" archive "$sha" -- csi-spl-wui/src csi-spl-wui/tests/e2e 2>/dev/null | tar -x -C "$tmp" 2>/dev/null
  [[ "${PIPESTATUS[*]}" == "0 0" ]] || kept=""
  # the map's errors come marked "! ": a full disk shows only there, its exit code stays 0
  # shellcheck source=/dev/null
  out="$( ( source "$map" && _ppe_select "$tmp" "$changed" ) 2> >(sed 's/^/! /') )" || rc=$?
  rm -rf "$tmp"
  grep '^! ' <<<"$out" | cut -c3- >&2
  files="$(grep -vE '^(CUT|!) ' <<<"$out" | cut -d' ' -f1 | sed 's#.*/##')"
  [[ -z "$kept" || "$rc" != 0 || $'\n'"$out" == *$'\n! '* ]] || _spl_review_line_kept_write "$kept" "$files"
  [[ -z "$files" ]] || printf '%s\n' "$files"
}

# _spl_review_line_kept_path <repo> <sha> <base> <map> <changed files> - the
# file that keeps this selection (SPL-10462: do_spl_review_go asks for the same
# one each minute while a PASS waits, 56 CPU-s each). Its name is the hash of
# all that decides it: the two commits, the changed files, the map, its two
# limits, the locale (sort order) and the code here. Its folder is this user's
# own, closed to others: the answer guards landings. rc 1: keep nothing.
_spl_review_line_kept_path() {
  local d="${REVIEW_LINE_E2E_KEEP:-${XDG_CACHE_HOME:-${HOME:-/nonexistent}/.cache}/csi-spl/review-e2e}" ids key mode
  ids="$(git -C "$1" rev-parse --verify "$2^{commit}" 2>/dev/null && git -C "$1" rev-parse --verify "$3^{commit}" 2>/dev/null)" || return 1
  [[ -d "$d" ]] || ( umask 077 && mkdir -p "$d" ) 2>/dev/null || return 1
  mode="$(stat -c %a "$d" 2>/dev/null)" || return 1
  [[ ! -L "$d" && -O "$d" ]] && (( (8#$mode & 8#77) == 0 )) || return 1
  key="$(set -o pipefail; { printf '%s\n' "$ids" "$5" "max=${PRE_PUSH_E2E_MAX:-}" "budget=${PRE_PUSH_E2E_BUDGET:-}" \
    "locale=${LC_ALL:-}|${LC_COLLATE:-}|${LC_CTYPE:-}|${LANG:-}" &&
    declare -f _spl_review_line_e2e_files && cat -- "$4"; } | sha256sum)" || return 1
  printf '%s/%s' "$d" "${key%% *}"
}

# _spl_review_line_kept_read <file> - the kept selection on stdout; rc 1, with
# nothing printed, when it is missing, a link, another user's or not whole: a
# whole one is `none` or test file names, then `end`.
_spl_review_line_kept_read() {
  local t
  [[ -f "$1" && ! -L "$1" && -O "$1" ]] && t="$(cat -- "$1" 2>/dev/null)" || return 1
  [[ "$t" == *$'\nend' ]] || return 1
  t="${t%$'\nend'}"
  [[ "$t" != none ]] || return 0
  ! grep -qvE '^[A-Za-z0-9._-]+\.test\.mjs$' <<<"$t" || return 1
  printf '%s\n' "$t"
}

# _spl_review_line_kept_write <file> <selection> - keeps it: a temporary name,
# then the rename. Files of 7 days and older go here, so no job has to.
_spl_review_line_kept_write() {
  local t
  find "${1%/*}" -maxdepth 1 -type f -mtime +6 -delete 2>/dev/null
  t="$(mktemp "$1.XXXXXX" 2>/dev/null)" || return 0
  { printf '%s\nend\n' "${2:-none}" >"$t" && mv -f "$t" "$1"; } 2>/dev/null || rm -f "$t"
}

# _spl_review_line_repo - the repo the line's sha is read in:
# REVIEW_LINE_REPO, else this checkout.
_spl_review_line_repo() {
  printf '%s' "${REVIEW_LINE_REPO:-$(git -C "${BASH_SOURCE[0]%/*}" rev-parse --show-toplevel 2>/dev/null)}"
}

# _spl_review_line_base <repo> <sha> - where the sha's change set starts:
# merge-base(<master>, sha) for a review branch, `<sha>^` once the sha is on
# master (or there is no master ref). <master> is _spl_review_line_master's
# tip, not this box's origin/master: a stale ref older than the branch's fork
# point put upstream commits into the range (SPL-6852: b398c9e3a selected 11
# e2e files on one box and 5 on another).
_spl_review_line_base() {
  local base tip="${_SPL_RLC_MASTER:-}"
  [[ -n "$tip" ]] || tip="$(_spl_review_line_master "$1")"
  base="$(git -C "$1" merge-base "$tip" "$2" 2>/dev/null)"
  [[ -n "$base" && "$base" != "$(git -C "$1" rev-parse "$2^{commit}")" ]] || base="$2^"
  printf '%s' "$base"
}

# _spl_review_line_master <repo> - the master tip every box measures from:
# origin's refs/heads/master as `git ls-remote` reads it now, when that commit
# is here (else after one `git fetch origin master`); a repo with no origin
# remote: its origin/master. Remote unreadable or the tip not fetchable: this
# box's origin/master, with a NOTE on stderr (the range may then differ by box).
_spl_review_line_master() {
  local tip
  git -C "$1" remote get-url origin >/dev/null 2>&1 || { printf 'origin/master'; return 0; }
  tip="$(timeout 30 git -C "$1" ls-remote origin refs/heads/master 2>/dev/null | awk 'NR == 1 {print $1}')"
  if [[ "$tip" =~ ^[0-9a-f]{40}$ ]] && ! git -C "$1" cat-file -e "$tip^{commit}" 2>/dev/null; then
    timeout 120 git -C "$1" fetch --quiet origin master >/dev/null 2>&1 || true
  fi
  if [[ "$tip" =~ ^[0-9a-f]{40}$ ]] && git -C "$1" cat-file -e "$tip^{commit}" 2>/dev/null; then
    printf '%s' "$tip"; return 0
  fi
  echo "NOTE origin's master is not readable or fetchable here: the change set is measured from this box's origin/master $(git -C "$1" rev-parse --short origin/master 2>/dev/null), which may be stale" >&2
  printf 'origin/master'
}

# _spl_review_line_docs_only <line> - rc 0 with a `DOCS-ONLY <sha>` line when
# the line's sha is a commit whose change set (_spl_review_line_base..sha; a
# root commit against the empty tree) is not empty and touches only `*.md` and
# `csi-spl-doc/` paths, both sides of a rename (bug round 22 row 01: rulebook
# 2.7.4 asks `ran: none` there); rc 1 otherwise, a sha that is no commit
# included.
_spl_review_line_docs_only() {
  local repo sha base changed
  [[ "$1" =~ \ (PASS|FAIL)\ ([0-9a-f]{7,40})\  ]] || return 1
  sha="${BASH_REMATCH[2]}" repo="$(_spl_review_line_repo)"
  git -C "$repo" cat-file -e "$sha^{commit}" 2>/dev/null || return 1
  base="$(_spl_review_line_base "$repo" "$sha")"
  if [[ "$base" == "$sha^" ]]; then
    changed="$(git -C "$repo" diff-tree --no-renames --root -r --no-commit-id --name-only "$sha" 2>/dev/null)"
  else
    changed="$(git -C "$repo" diff --no-renames --name-only "$base" "$sha" 2>/dev/null)"
  fi
  [[ -n "$changed" ]] || return 1
  awk '!/\.md$/ && !/^csi-spl-doc\// {f = 1} END {exit f}' <<<"$changed" || return 1
  echo "DOCS-ONLY ${sha:0:12} touches only docs (*.md, csi-spl-doc/): ran: needs no test"
}

# _spl_review_line_id_box <id> <this box> <log path> - this box when its
# registry (live or retired) has a row of the bare <id> AND the log path
# exists here (as is or through `sudo -n -u` its owner), else empty (another
# box). Ids are reused across boxes: g-314 of the other box has retired rows
# here, and the row alone read its line as local (FATAL, not exit 2).
_spl_review_line_id_box() {
  local owner
  awk -F'\t' -v i="$1" '{k = $1; sub(/@.*/, "", k)} k == i {f = 1} END {exit !f}' \
    "${SPOOL_ROOT:-/var/spool-hub}"/registry{,.retired}.tsv 2>/dev/null || return 0
  if [[ ! -e "$3" ]]; then
    owner="$(_spl_review_line_owner "$3")"
    [[ -n "$owner" && "$owner" != "$(id -un)" ]] && _spl_review_line_as "$owner" test -e "$3" 2>/dev/null || return 0
  fi
  printf '%s' "$2"
}

# _spl_review_line_tilde <path> - a `~/<rest>` log path as the first home
# holding <rest>: this user's, then each passwd user's (uid 1000..59999), read
# as is or through `sudo -n -u <user>`; none holds it: this user's. Any other
# path as is.
_spl_review_line_tilde() {
  [[ $1 == \~/* ]] || { printf '%s' "$1"; return 0; }
  local rest="${1#\~/}" u h
  [[ -e "$HOME/$rest" ]] && { printf '%s' "$HOME/$rest"; return 0; }
  while IFS=: read -r u h; do
    [[ -n "$h" && "$h" != "$HOME" && -d "$h" ]] || continue
    { [[ -e "$h/$rest" ]] || sudo -n -u "$u" test -e "$h/$rest"; } 2>/dev/null && { printf '%s' "$h/$rest"; return 0; }
  done < <(getent passwd 2>/dev/null | awk -F: '$3 >= 1000 && $3 < 60000 {print $1 ":" $6}')
  printf '%s' "$HOME/$rest"
}

# _spl_review_line_owner <path> - the user whose passwd home the path is under
# (the longest home that prefixes it), else the owner of its nearest existing
# parent; empty when neither is found.
_spl_review_line_owner() {
  local p="$1" u
  u="$(getent passwd 2>/dev/null | awk -F: -v p="$1" 'length($6) > 1 && index(p, $6 "/") == 1 && length($6) > n {n = length($6); u = $1} END {print u}')"
  while [[ -z "$u" && -n "$p" ]]; do
    [[ -e "$p" ]] && u="$(stat -c %U -- "$p" 2>/dev/null)"
    [[ "$p" == */* ]] && p="${p%/*}" || p=
  done
  printf '%s' "$u"
}

# _spl_review_line_as <owner> <cmd>... - the command as is for an empty owner,
# else through `sudo -n -u <owner>` (its argv, never a shell string).
_spl_review_line_as() {
  local u="$1"; shift
  if [[ -n "$u" ]]; then sudo -n -u "$u" "$@"; else "$@"; fi
}

# _spl_review_line_remote <line> <box> <me> - a log on another box: exit 2
# with the query to run there, or with REVIEW_LINE_SYNTAX=1 the line's syntax
# and reviewer checked here (rc 0 OK, rc 1 FAIL), the query still printed.
_spl_review_line_remote() {
  local first="${1%%$'\n'*}" q
  q="on $2: REVIEW_LINE=${first@Q} ./run -a do_spl_review_line_check"
  if [[ "${REVIEW_LINE_SYNTAX:-0}" != 1 ]]; then
    echo "REFUSED the log is on box '$2', this is '$3': run it on $2 (never fetched), or REVIEW_LINE_SYNTAX=1 for the syntax here"
    echo "$q"
    return 2
  fi
  _spl_review_line_syntax "$first" || return 1
  _spl_review_line_defects "$1" || return 1
  [[ ! "$first" =~ ^review:\ a-[^\ ]+\ [a-z]+\ PASS\  ]] || echo "WARN SHOWN not checked here: what the reviewer was shown is in the log on $2"
  echo "SYNTAX OK the line's format and reviewer check on $3; the run is not (the log is on $2): $q"
}

# _spl_review_line_defects <line> - a FAIL verdict names at least one defect
# `W<n>` in the line or the lines after it (the body); PASS needs none.
_spl_review_line_defects() {
  [[ "${1%%$'\n'*}" =~ ^review:\ [^[:space:]]+\ [a-z]+\ FAIL\  ]] || return 0
  grep -qE '(^|[^A-Za-z0-9])W[0-9]+([^A-Za-z0-9]|$)' <<<"$1" && return 0
  echo "SYNTAX FAIL a FAIL names no defect: list each as W<n> with file:line"
  return 1
}

# _spl_review_line_env - loads the agent id letters' one home, spool-env.inc.sh
# (SPOOL_AGENT_ID_NEW_RX, spl_kind_of_agent_id; SPL-5576: o- codex was refused).
# Call it directly, never in $(...): the source must reach the caller.
_spl_review_line_env() {
  declare -F spl_kind_of_agent_id >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
}

# _spl_review_line_syntax <line> - the plan section 1 format (or its box-free
# commit-message form, SPL-5634), header id[@box] = log: id[@box], the vendor
# is the id's (spl_kind_of_agent_id) and any registry row of the id here, ran:
# names a test (or the sha is docs-only, _spl_review_line_docs_only).
_spl_review_line_syntax() {
  _spl_review_line_env
  local rx='^review: ('"${SPOOL_AGENT_ID_NEW_RX%%-*}"'-[0-9]{3,})(@[A-Za-z0-9._-]+)? ([a-z]+) (PASS|FAIL) [0-9a-f]{40} ran: .+ \| read: .+ \| log: ([^[:space:]@:]+)(@[^[:space:]:]+)?:(/|~/)[^[:space:]]+$'
  [[ "$1" =~ $rx ]] ||
    { echo "SYNTAX FAIL not 'review: <id>[@<box>] <vendor> PASS|FAIL <40-hex sha> ran: ... | read: ... | log: <id>[@<box>]:/<path> or ~/<path>'"; return 1; }
  _spl_review_line_reviewer "$1" || return 1
  local names out ran="${1#* ran: }"
  names="$(_spl_review_line_names "$ran")"
  ran="${ran%% | read: *}"
  out="$(_spl_review_line_ci "$1" "$ran")" || { echo "SYNTAX FAIL ${out#FATAL }"; return 1; }
  [[ -z "$out" ]] || echo "$out"
  if [[ -z "$(_spl_review_line_tests "$names")" ]] && ! _spl_review_line_ci_only "$1" "$ran"; then
    _spl_review_line_docs_only "$1" && return 0
    echo "SYNTAX FAIL ran: names no test (*.tst.sh, test-*.sh, *.test.mjs, *_test.go, go test, pnpm run, test_*.py, python3 -m unittest <test_*>)"; return 1
  fi
  out="$(_spl_review_line_e2e "$1")"
  case $? in
    0) ;;
    1) echo "SYNTAX FAIL ran: lacks an e2e file the map selects"; echo "$out"; return 1 ;;
    *) echo "SYNTAX FAIL ${out#FATAL }"; return 1 ;;
  esac
  [[ -z "$out" ]] || echo "$out"
}

# _spl_review_line_reviewer <line> - the header reviewer is an agent id
# <[acgmoqu]-NNN>, with or without @<box>, the same as every log: owner (in
# the same form; SPL-6956: a rotated review names each session), and the vendor is the id's (spl_kind_of_agent_id: o codex too)
# and any registry row of it here. One exception (owner HUM-10, t1 6a27166d,
# msg d3d760e2, SPL-6757): an agy seat that started on a claude-* model
# (spec 184 section 10) names claude, when its record on this box says so.
_spl_review_line_reviewer() {
  local id vendor reg want who
  local rx='^review: ([^[:space:]@]+)(@[^[:space:]]+)? ([a-z]+) (PASS|FAIL) .* \| log: ([^[:space:]@:]+)(@[^[:space:]:]+)?:'
  [[ "$1" =~ $rx ]] || { echo "SYNTAX FAIL no 'review: <id>[@<box>] <vendor> PASS|FAIL ... | log: <id>[@<box>]:<path>'"; return 1; }
  id="${BASH_REMATCH[1]}" vendor="${BASH_REMATCH[3]}"
  who="$id${BASH_REMATCH[2]}"
  _spl_review_line_env
  local ids="${SPOOL_AGENT_ID_NEW_RX%%-*}"
  [[ "$id" =~ ^${ids}-[0-9]{3,}$ ]] || { echo "SYNTAX FAIL reviewer '$who' is not an agent id <${ids}-NNN>[@<box>]"; return 1; }
  _spl_review_line_owners "$1" || return 1
  want="$(spl_kind_of_agent_id "$id")"
  reg="$(awk -F'\t' -v i="$id" '{k = $1; sub(/@.*/, "", k)} k == i {v = $2} END {print v}' \
    "${SPOOL_ROOT:-/var/spool-hub}"/registry{,.retired}.tsv 2>/dev/null)"
  if [[ "$want" == agy && "$vendor" == claude && "$(_spl_review_line_fallback_vendor "$id")" == claude ]]; then
    want=claude; [[ "$reg" != agy ]] || reg=claude
  fi
  [[ "$vendor" == "$want" ]] || { echo "SYNTAX FAIL vendor '$vendor' is not $id's ($want)"; return 1; }
  [[ -z "$reg" || "$reg" == "$vendor" ]] || { echo "SYNTAX FAIL $id is registered here as $reg, not $vendor"; return 1; }
}

# _spl_review_line_owners <first line> - every `| log:` part names the header
# reviewer, id and box in the same form, else SYNTAX FAIL rc 1. Checked before
# any box is read, so a log on another box is a SYNTAX FAIL here, not a
# REFUSED rc 2 (SPL-6956 R7 W1). A line with no header is left to the caller.
_spl_review_line_owners() {
  local who lid lbox
  [[ "$1" =~ ^review:\ ([^[:space:]]+)\  ]] || return 0
  who="${BASH_REMATCH[1]}"
  while IFS=$'\x1f' read -r lid lbox _; do
    [[ "$who" == "$lid${lbox:+@$lbox}" ]] ||
      { echo "SYNTAX FAIL reviewer $who is not the log: owner $lid${lbox:+@$lbox}"; return 1; }
  done < <(_spl_review_line_logs "$1")
}

# _spl_review_line_fallback_vendor <id> - the effective_vendor of the agy
# fallback record of seat <id> on this box (<spool root>/<id>/lifetime/
# agy-fallback.json, spec 184 section 10) when it names a model, else nothing.
_spl_review_line_fallback_vendor() {
  jq -r 'select((.model // "") != "") | .effective_vendor // empty' \
    "${SPOOL_ROOT:-/var/spool-hub}/$1/lifetime/agy-fallback.json" 2>/dev/null
}

# _spl_review_line_box - this box's tag.
_spl_review_line_box() {
  local v="${REVIEW_LINE_BOX:-${SPOOL_BOX_TAG:-}}" f="${SPOOL_BOX_ENV-/var/spool-hub/box.env}"
  [[ -z "$v" && -n "$f" && -r "$f" ]] && v="$(sed -n 's/^SPOOL_BOX_TAG=["'\'']\{0,1\}\([A-Za-z0-9._-]*\).*/\1/p' "$f" | tail -n1)"
  printf '%s' "${v:-$(hostname -s)}"
}

# _spl_review_line_vibe_session <path> [owner] - the path, or for a vibe
# journal file the store compacted away (`<session>/journal/<n>.jsonl` gone,
# the session dir holding CURRENT or chunks/) that session dir, with a NOTE on
# stderr; with an owner the tests run through `sudo -n -u <owner>`.
_spl_review_line_vibe_session() {
  local d="${1%/*}" u="${2:-}"
  if ! _spl_review_line_as "$u" test -e "$1" 2>/dev/null && [[ "${d##*/}" == journal ]] &&
    { _spl_review_line_as "$u" test -e "${d%/*}/CURRENT" || _spl_review_line_as "$u" test -d "${d%/*}/chunks"; } 2>/dev/null; then
    echo "NOTE $1 is gone (vibe compacted the session): reading the session dir ${d%/*}" >&2
    printf '%s' "${d%/*}"
  else
    printf '%s' "$1"
  fi
}

# _spl_review_line_mocha_names <ran> - csi-web's mocha tests (SPL-8961):
# `file <basename>` per `*.spec.js` (a whole word: not `.spec.js.bak`,
# `.spec.jsx`), and `mocha <operand>` per file or dir a `mocha` (or `npx
# mocha`) call names, up to the end of that call (`;`, `|`, `&`, `)`, `,` or
# a ` + ` list joiner). Flags and the value of a value flag (`--reporter dot`,
# `-g <pattern>`, `--timeout 5000`) are no operand; a bare `mocha` names none.
_spl_review_line_mocha_names() {
  grep -oE '[A-Za-z0-9._/-]+\.spec\.js([^A-Za-z0-9_.-]|$)' <<<"$1" | sed -E 's/[^A-Za-z0-9_]$//; s#.*/##; s/^/file /'
  grep -oE '(^|[^A-Za-z0-9_.-])mocha( +[^ ;|&)+,]+)*' <<<"$1" | awk '
    { sub(/^[^m]*mocha/, ""); skip = 0
      for (i = 1; i <= NF; i++) {
        if (skip) { skip = 0; continue }
        if ($i ~ /^--?(R|reporter|t|timeout|g|grep|f|fgrep|r|require|u|ui|s|slow|config|reporter-option|O|ignore|extension|package|retries|j|jobs)$/) { skip = 1; continue }
        if ($i ~ /^-/) continue
        gsub(/^["\047]|["\047]$/, "", $i); if ($i != "") print "mocha " $i
      } }'
}

# _spl_review_line_unittest_names <ran> - `pyunit <module>` per `test_*` module
# a `-m unittest` call names (SPL-10210): of a dotted name the last `test_*`
# part before its class (`tests.test_x.TestA.test_b` -> test_x). Flags and the
# value of `-k`, `-s`, `-t` are no module; a word that names none ends the list.
_spl_review_line_unittest_names() {
  grep -oE -- '-m +unittest( +[^ ;|&)+,]+)*' <<<"$1" | awk '
    { for (i = 3; i <= NF; i++) {
        if ($i ~ /^(-k|-s|-t|--start-directory|--top-level-directory|--durations)$/) { i++; continue }
        if ($i ~ /^-/ || $i == "discover") continue
        gsub(/["\047]/, "", $i); sub(/[.:]+$/, "", $i); sub(/\.py$/, "", $i)
        n = split($i, p, /[.\/]/); m = ""
        for (j = 1; j <= n && p[j] !~ /^[A-Z]/; j++) if (p[j] ~ /^test_[A-Za-z0-9_]+$/) m = p[j]
        if (m != "") { print "pyunit " m; seen = 1 } else if (seen) break
      }
      seen = 0 }'
}

# _spl_review_line_names <ran> - one `<kind> <name>` per name the ran: part
# holds that the log must show as a command, deduplicated. Tests:
# `file <basename>` (`*.tst.sh`, `*.test.mjs`, `*_test.go`, `test-*.sh`, a
# `run-all-tests.sh` suite), `e2e tests/e2e/<file>` per e2e path (SPL-7010
# N2: the log must hold that path, not only its basename; it prints as the
# basename), `e2eop <file>` per bare e2e runner operand (SPL-9067,
# _spl_review_line_e2e_bare: the log must run it as an operand of
# run-e2e-tests.mjs, not only name its basename), `go <flags and pkgs>` (the
# text after `go test`, matched by its -run pattern and packages, SPL-8944),
# `pnpm <script>`, `pyunit <module>` per Python unittest, named as `test_*.py`
# or as a module (SPL-10210). A name only inside a `( ... )` aside is no claim (SPL-8944:
# c-486 named hub-pg.tst.sh as the source of a GRANT, never as a run).
# Commands checked
# like a test but no test (SPL-6852: a docs-only line with an invented ran:
# printed OK 0 of 0): `cmd <do_x>` per `./run -a do_x` / `--actions do_x`
# action and `cmd <basename>` per other `*.py` / `*.sh` script. Plain reads
# (git, gh, ls, grep ...) stay unchecked.
_spl_review_line_names() {
  local e2e bare; set -- "$(_spl_review_line_unparen "$1")"
  e2e="$(_spl_review_line_e2e_paths "$1")" bare="$(_spl_review_line_e2e_bare "$1")"
  {
    sed '/^$/d; s/^/e2e /' <<<"$e2e"
    sed '/^$/d; s/^/e2eop /' <<<"$bare"
    grep -oE '[A-Za-z0-9._/-]+(\.tst\.sh|\.test\.mjs|_test\.go)' <<<"$1" |
      awk -v e="$e2e" -v b="$bare" 'BEGIN { n = split(e, a, "\n"); for (i = 1; i <= n; i++) k[a[i]]
          n = split(b, a, "\n"); for (i = 1; i <= n; i++) bk[a[i]] }
        $0 in bk { next }
        match($0, /(^|\/)tests\/e2e\/[^\/]+$/) && (substr($0, RSTART + (substr($0, RSTART, 1) == "/")) in k) { next }
        { sub(/.*\//, ""); print "file " $0 }'
    grep -oE '[A-Za-z0-9._/-]+\.sh' <<<"$1" | sed -nE '/\.inc\.sh$/!s#^(.*/)?(test-[^/]*|run-all-tests\.sh)$#file \2#p'
    grep -oE 'go test( +('\''[^'\'']*'\''|"[^"]*"|[^ ;|&)'\''"])+)+' <<<"$1" | sed -E 's/^go test +/go /'
    grep -oE 'pnpm( +[^ ;|&]+)* +run +[A-Za-z0-9:_.-]+' <<<"$1" | awk '{print "pnpm " $NF}'
    grep -oE '(^|[^A-Za-z0-9_-])(-a|--actions)[ =]+do_[A-Za-z0-9_]+(,do_[A-Za-z0-9_]+)*' <<<"$1" |
      grep -oE 'do_[A-Za-z0-9_]+' | sed 's/^/cmd /'
    sed -E 's/\.(py|sh)\.( |$)/.\1 \2/g' <<<"$1" | grep -oE '[A-Za-z0-9._/-]+\.(py|sh)([^A-Za-z0-9_]|$)' |
      sed -E 's#^(.*/)?(test_[A-Za-z0-9_]+)\.py[^A-Za-z0-9_.-]?$#pyunit \2#; t; s/[^A-Za-z0-9_]$//; s#.*/##; s/^/cmd /' |
      grep -vE '(\.tst\.sh|\.inc\.sh)$|^cmd (test-.*|run-all-tests)\.sh$'
    _spl_review_line_unittest_names "$1"
    _spl_review_line_mocha_names "$1"
  } | awk '!seen[$0]++'
}

# _spl_review_line_unparen <ran> - the ran: text with every `( ... )` aside
# cut, innermost first (a `$( ... )` substitution stays): a test named only
# there is no run claim (SPL-8944).
_spl_review_line_unparen() {
  sed -E ':a; s/(^|[^$])\([^()]*\)/\1/; ta' <<<"$1"
}

# _spl_review_line_tests <names> - the test names among them (every kind but
# `cmd`): a ran: needs at least one, unless the sha is docs-only.
_spl_review_line_tests() {
  grep -v '^cmd ' <<<"$1"
}

# _spl_review_line_match <cmds file> < names - prints MISSING per name that no
# "command" of any log read (_spl_review_line_read, one JSON line per log)
# names, then the count; exit 0 all found, 3 any missing. A command, or the
# pipeline it starts, that only reads a `*.log` file (grep, sed, cat, tail,
# head, awk, jq ...) is no run, nor is one naming a `.log` that does not parse (SPL-6956: R7 r2 of SPL-6898 grep-ed another
# session's prepush-r2.log). Python `read` mode: exit 1 when the log belongs
# to another agent than the reviewer or holds 2+ sessions, else its commands.
# The worktree root a log's cwd must sit in is SPOOL_WT_ROOT, else derived
# (SPL_WT_ROOTS, spl_run_paths, SPL-5527; colon separated, SPL-8353: a lane
# may sit under this box's cnf root or the old <main checkout>-wt).
declare -F spl_run_paths >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-run-paths.func.sh"
_spl_review_line_match() {
  python3 -I -c "$_SPL_REVIEW_LINE_PY" match "$1"
}

# shellcheck disable=SC2016
_SPL_REVIEW_LINE_PY='
import json, os, re, shlex, sys
mode = sys.argv[1]
path = sys.argv[2]
rid = sys.argv[3] if len(sys.argv) > 3 else ""
wt_roots = [r.rstrip("/") for r in (sys.argv[4] if len(sys.argv) > 4 else "").split(":") if r.rstrip("/")]
cmds = []
def agy(v):
    a = v.get("args") if v.get("name") == "run_command" else None
    c = a.get("CommandLine") if isinstance(a, dict) else None
    if isinstance(c, str) and c[:1] == "\"":
        try:
            c = json.loads(c)
        except ValueError:
            pass
    if isinstance(c, str):
        cmds.append(c)
def walk(v):
    if isinstance(v, dict):
        agy(v)
        for k, x in v.items():
            if k == "command" and isinstance(x, str):
                cmds.append(x)
            walk(x)
    elif isinstance(v, list):
        for x in v:
            walk(x)
    elif isinstance(v, str) and v[:1] in "{[" and "command" in v:
        try:
            walk(json.loads(v))
        except ValueError:
            pass
TURN = re.compile(r"^### Turn (\d+) \((\w+)\)$")
ARG = re.compile(r"^- (\w+): ?(.*)$")
def segment(f):
    with open(f, encoding="utf-8", errors="replace") as fh:
        lines = fh.read().split("\n")
    if "## Verbatim turns" not in lines:
        return
    turn, role, cur = None, None, None
    for l in lines[lines.index("## Verbatim turns") + 1:] + ["[tool_request: end]"]:
        m = TURN.match(l)
        m = m if m and (turn is None or int(m.group(1)) == turn + 1) else None
        a = ARG.match(l) if role == "Tool" else None
        if m or a or l.startswith("[tool_request: "):
            if cur is not None:
                cmds.append("\n".join(cur).rstrip("\n"))
            cur = [a.group(2)] if a and a.group(1) == "command" else None
        if m:
            turn, role = int(m.group(1)), m.group(2)
        elif l.startswith("[tool_request: ") and role in ("Assistant", "Tool"):
            role = "Tool"
        elif cur is not None and not a:
            cur.append(l)
def segments(p):
    d = p if os.path.isdir(p) else os.path.dirname(p)
    if os.path.basename(p) != "chat_history.jsonl" and not os.path.isfile(os.path.join(d, "chat_history.jsonl")):
        return []
    c = os.path.join(d, "compaction")
    fs = [x for x in (os.listdir(c) if os.path.isdir(c) else ()) if re.fullmatch(r"segment_[0-9]+\.md", x)]
    return [os.path.join(c, x) for x in sorted(fs, key=lambda x: int(x[8:-3]))]
ID = r"([acgmq]-[0-9]{3,})(?![0-9])"
WT = ("(?:" + "|".join(re.escape(r) for r in wt_roots) + ")" if wt_roots else "-wt") + "/" + ID
def load(f):
    try:
        with open(f, encoding="utf-8", errors="replace") as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return None
def meta(p):
    d = p if os.path.isdir(p) else os.path.dirname(p)
    for _ in range(3):
        m = load(os.path.join(d, "meta.json"))
        if isinstance(m, dict):
            e = m.get("environment")
            for w in (e.get("working_directory") if isinstance(e, dict) else None, m.get("origin_directory")):
                x = re.search(WT, w) if isinstance(w, str) else None
                if x:
                    return x.group(1)
            return None
        if os.path.exists(os.path.join(d, "CURRENT")) or os.path.isdir(os.path.join(d, "chunks")):
            return None
        d = os.path.dirname(d)
    return None
def seed(t):
    try:
        with open(t, encoding="utf-8", errors="replace") as fh:
            for raw in fh:
                try:
                    r = json.loads(raw)
                except ValueError:
                    continue
                if isinstance(r, dict) and r.get("type") == "USER_INPUT":
                    c = str(r.get("content", ""))
                    x = re.search("spool agent id is " + ID, c, re.I) or re.search("/var/spool-hub/" + ID + "/lifetime/", c)
                    return x.group(1) if x else None
    except OSError:
        pass
    return None
def brain(home, u):
    for t in ("transcript.jsonl", "transcript_full.jsonl"):
        s = seed(os.path.join(home, "brain", u, ".system_generated", "logs", t))
        if s:
            return s
    rows = load(os.path.join(home, "cache", "last_conversations.json"))
    for ws, v in (rows.items() if isinstance(rows, dict) else ()):
        x = re.search(WT, ws) if v == u else None
        if x:
            return x.group(1)
    return None
def seat(p):
    s = meta(p)
    for rx in ("-opt-csi-csi-spl-wt-" + ID, "/var/spool-hub/" + ID + "/"):
        x = None if s else re.search(rx, p)
        s = x.group(1) if x else s
    x = None if s else re.search(r"^(.*)/brain/([0-9a-f-]{36})(?:/|$)", p)
    return brain(x.group(1), x.group(2)) if x else s
def read():
    who = seat(os.path.abspath(path)) if rid else None
    if who and who != rid:
        print("FATAL log %s belongs to agent %s, not reviewer %s" % (path, who, rid))
        sys.exit(1)
    try:
        if os.path.isdir(path):
            subs = [os.path.join(path, c) for c in os.listdir(path)]
            n = sum(1 for c in subs if os.path.isdir(c) and (os.path.exists(os.path.join(c, "CURRENT")) or os.path.isdir(os.path.join(c, "journal"))))
            if n >= 2:
                print("FATAL log %s holds %d sessions: name the session dir of the reviewer alone" % (path, n))
                sys.exit(1)
        for f in segments(path):
            segment(f)
        files = sorted(os.path.join(r, f) for r, _, fs in os.walk(path) for f in fs if f.endswith((".json", ".jsonl"))) if os.path.isdir(path) else [path]
        for f in files:
            with open(f, encoding="utf-8", errors="replace") as fh:
                text = fh.read()
            try:
                walk(json.loads(text))
            except ValueError:
                for raw in text.splitlines():
                    try:
                        walk(json.loads(raw))
                    except ValueError:
                        pass
    except OSError as e:
        print("FATAL cannot read the log: %s" % e)
        sys.exit(1)
    print(json.dumps({"path": path, "cmds": cmds}))
if mode == "read":
    read()
    sys.exit(0)
logs = []
with open(path, encoding="utf-8") as fh:
    for raw in fh:
        if raw.strip():
            logs.append(json.loads(raw))
cmds = [c for g in logs for c in g["cmds"]]
names = [l.split(" ", 1) for l in sys.stdin.read().splitlines() if " " in l]
READERS = {"grep", "egrep", "fgrep", "zgrep", "rg", "sed", "cat", "zcat", "tail", "head", "awk", "gawk", "less", "more", "jq", "sort", "cut", "uniq", "wc", "tac", "nl"}
SHELLS = {"bash", "sh", "zsh", "dash"}
def head(ws):
    i = 0
    while i < len(ws) and (re.match(r"^\w+=", ws[i]) or ws[i] in ("sudo", "env", "command", "nice", "time", "stdbuf", "timeout")
                           or ws[i].startswith("-") or re.fullmatch(r"[0-9]+[smhd]?", ws[i])):
        i += 2 if ws[i] in ("-u", "-g") else 1
    return i
def reads_log(ws):
    i = head(ws)
    if i >= len(ws) or os.path.basename(ws[i]) not in READERS:
        return False
    return any(re.search(r"\.log$", w) and ">" not in p for p, w in zip(ws[i:], ws[i + 1:]))
def requote(w):
    # quoted again when a reader of the joined line would split the word; an
    # operator, and a command line handed on in one word (su -c "go test ..."), stay
    if w and set(w) <= set(";&|()<>\n") or re.search(r"\s", w) and re.search(r"\bgo\s+test\b|\bmocha\b|\brun-e2e-tests\.mjs\b", w):
        return w
    return shlex.quote(w) if not w or re.search(r"[\s;&|()<>\x27\"\\]", w) else w
def unshell(ws):
    i = head(ws)
    qs = [requote(w) for w in ws]
    if i < len(ws) and os.path.basename(ws[i]) in SHELLS:
        for j in range(i + 1, len(ws) - 1):
            if re.fullmatch(r"-[a-z]*c", ws[j]):
                qs[j + 1] = no_log_reads(ws[j + 1])
                break
    return " ".join(qs)
def no_log_reads(c):
    if ".log" not in c:
        return c
    try:
        lx = shlex.shlex(c, posix=True, punctuation_chars=";&|()<>\n")
        lx.whitespace, lx.whitespace_split, lx.commenters = " \t\r", True, ""
        ws = list(lx)
    except ValueError:
        return ""
    out, pipe, cmd = [], [], []
    for w in ws + [";"]:
        if w in ("|", "|&") or (w and set(w) <= set(";&|()\n")):
            pipe.append(cmd)
            cmd = []
            if w in ("|", "|&"):
                continue
            if pipe and not reads_log(pipe[0]):
                out.extend(unshell(x) for x in pipe if x and not reads_log(x))
            pipe = []
        else:
            cmd.append(w)
    return " ; ".join(out)
REVIEW_VAR = r"\bREVIEW_LINE=(?:\x27[^\x27]*\x27|\"(?:\\[\s\S]|[^\"\\])*\"|\S+)"
REVIEW_TEXT = r"\breview:\s+\S+\s+[a-z]+\s+(?:PASS|FAIL)\s[^\n]*?\bran:(?:[^\n]*?\|\s*log:\s*[^\s\x27\"\\]+|[^\x27\"\n]*)"
cut = [re.sub(REVIEW_VAR, "\0", re.sub(REVIEW_TEXT, "\0", c)) for c in cmds]
runs = [no_log_reads(c) for c in cut]
GOVAL = {"run", "skip", "count", "p", "timeout", "tags", "bench", "benchtime", "cpu", "parallel", "o", "exec", "list",
         "shuffle", "coverprofile", "covermode", "coverpkg", "cpuprofile", "memprofile", "blockprofile", "mutexprofile",
         "trace", "outputdir", "fuzz", "fuzztime", "ldflags", "gcflags", "mod", "vet"}
def gowords(t):
    for tail in ("", "\x27", "\""):
        try:
            lx = shlex.shlex(t + tail, posix=True, punctuation_chars=";&|()<>\n")
            lx.whitespace, lx.whitespace_split, lx.commenters = " \t\r", True, ""
            ws = list(lx)
            break
        except ValueError:
            ws = t.split()
    out = []
    for w in ws:
        if w and set(w) <= set(";&|()<>\n"):
            break
        out.append(w)
    return out
def goparse(ws):
    run, pkgs, bare, i = None, [], None, 0
    while i < len(ws) and ws[i] != "-args":
        w = ws[i]
        if w.startswith("-") and len(w) > 1:
            k, eq, v = w.lstrip("-").partition("=")
            if not eq and k in GOVAL:
                i += 1
                v = ws[i] if i < len(ws) else ""
            run = v if k == "run" else run
        elif re.search(r"/|^\.\.?$|\.\.\.$", w):
            pkgs.append(w)
        else:
            bare = w if run is None and not pkgs else None
            break
        i += 1
    return run, pkgs, bare
def gopkg(p):
    return p if p in ("/", "./", "../") else p.rstrip("/")
def go_found(name):
    run, pkgs, bare = goparse(gowords(name))
    if bare is not None:
        rx = r"\bgo\s+test\b.*(?<!\S)" + re.escape(bare) + r"(?!\S)"
        return any(re.search(rx, c, re.S) for c in runs)
    want = {gopkg(p) for p in pkgs}
    for c in runs:
        for m in re.finditer(r"\bgo\s+test\b", c):
            r, ps, _ = goparse(gowords(c[m.end():]))
            if (run is None or r == run) and want <= {gopkg(p) for p in ps}:
                return True
    return False
def found(kind, name):
    if kind == "pyunit":
        return any(name in pyran(c) for c in cut)
    if kind == "mocha":
        return mocha_found(name)
    if kind == "e2eop":
        return e2eop_found(name)
    n = re.escape(name)
    if kind in ("file", "cmd", "e2e"):
        rx = r"(?<![\w.-])" + n + r"(?![\w.-])"
    elif kind == "go":
        return go_found(name)
    else:
        rx = r"\bpnpm\b.*\brun\s+" + n + r"(?![\w:.-])"
    return any(re.search(rx, c, re.S) for c in runs)
def e2eop_found(name):
    # an operand of a run-e2e-tests.mjs call: the bare name or a tests/e2e/ path of it
    for c in runs:
        for part in re.split(r"[;&|()\n]+", c):
            try:
                ws = shlex.split(part)
            except ValueError:
                ws = part.split()
            for i, w in enumerate(ws):
                if os.path.basename(w) == "run-e2e-tests.mjs" and any(
                        x == name or re.search(r"(^|/)tests/e2e/" + re.escape(name) + "$", x) for x in ws[i + 1:]):
                    return True
    return False
MOCHA_LEAD = {"npx", "pnpm", "yarn", "exec", "node"}
def mocha_found(name):
    # a mocha call (npx / pnpm exec / node <path>/mocha) whose operand is the
    # name, a path ending in it, or that stem of a file (x -> x.spec.js)
    rx = r"(?:^|/)" + re.escape(name.rstrip("/")) + r"(?:$|[./])"
    for c in runs:
        for part in re.split(r"[;&|()\n]+", c):
            try:
                ws = shlex.split(part)
            except ValueError:
                ws = part.split()
            i = head(ws)
            while i < len(ws) and ws[i] in MOCHA_LEAD:
                i += 1
            if i < len(ws) and os.path.basename(ws[i]) in ("mocha", "_mocha"):
                if any(re.search(rx, w) for w in ws[i + 1:] if not w.startswith("-")):
                    return True
    return False
def pymod(w):
    # the test_* module an operand names: tests/test_x.py, tests.test_x.TestA.test_b
    m = None
    for p in re.split(r"[./]", re.sub(r"\.py$", "", w)):
        if p[:1].isupper():
            break
        m = p if re.fullmatch(r"test_\w+", p) else m
    return m
def pyargs(ws):
    # the test_* modules a python call with these arguments runs
    i, mod = 0, None
    while i < len(ws) and ws[i].startswith("-"):
        if ws[i] == "-m":
            mod, i = (ws[i + 1] if i + 1 < len(ws) else ""), i + 2
            break
        if ws[i] in ("-c", "-"):
            return set()
        i += 2 if ws[i] in ("-W", "-X") else 1
    rest = ws[i:]
    if mod is None:
        return {pymod(w) for w in rest[:1] if w.endswith(".py")}
    if mod == "pytest":
        return {pymod(w.split("::")[0]) for p, w in zip([""] + rest, rest)
                if re.search(r"\.py(::|$)", w) and w[0] != "-" and p not in ("--ignore", "--deselect", "-k")}
    if mod != "unittest":
        return set()
    if rest[:1] == ["discover"]:
        return {pymod(re.sub(r"^--pattern=", "", w)) for p, w in zip(rest, rest[1:]) if p in ("-p", "--pattern") or w.startswith("--pattern=")}
    return {pymod(w) for p, w in zip([""] + rest, rest) if w[:1] != "-" and p not in ("-k", "--durations")}
def pycall(ws):
    # one simple command, its redirections cut; bash -c and $( ... ) are read too
    redir = re.compile(r"[<>&|]*[<>][<>&|]*")
    out, ws = set(), [w for p, w in zip([""] + ws, ws) if not redir.fullmatch(p) and not redir.fullmatch(w)]
    for w in ws:
        if "$(" in w:
            out |= pyran(w.split("$(", 1)[1])
    while ws and ws[0] in ("do", "then", "else", "if", "while", "until", "!", "{"):
        ws = ws[1:]
    ws = ws[head(ws):]
    exe = os.path.basename(ws[0]) if ws else ""
    if exe in SHELLS | {"su"}:
        for f, w in zip(ws[1:], ws[2:]):
            if re.fullmatch(r"-[a-z]*c", f):
                return out | pyran(w)
    elif re.fullmatch(r"python[0-9.]*", exe):
        out |= pyargs(ws[1:])
    elif exe in ("pytest", "py.test"):
        out |= pyargs(["-m", "pytest"] + ws[1:])
    elif re.fullmatch(r"test_\w+\.py", exe):
        out.add(pymod(exe))
    return out
def pyran(c):
    # the test_* modules this command line runs; a here-document is no command
    c = re.sub(r"(?<!<)<<-?[ ]*[\x27\"]?(\w+)[\x27\"]?([^\n]*)\n(?:[\s\S]*?\n)??[ \t]*\1(?=\n|$)", r"\2", c.replace("\\\n", " "))
    try:
        lx = shlex.shlex(c, posix=True, punctuation_chars=";&|()<>\n")
        lx.whitespace, lx.whitespace_split, lx.commenters = " \t\r", True, ""
        ws = list(lx)
    except ValueError:
        ws = re.sub(r"([;&|()<>\n]+)", r" \1 ", re.sub(r"[\x27\"]", "", c)).replace("\n", " ; ").split()
    out, cmd = set(), []
    for w in ws + [";"]:
        if w and set(w) <= set(";&|()\n"):
            out |= pycall(cmd)
            cmd = []
        else:
            cmd.append(w)
    return out
label = {"go": "go test ", "pnpm": "pnpm run "}
def goshow(n):
    run, pkgs, bare = goparse(gowords(n))
    return bare if bare is not None else " ".join((["-run", run] if run is not None else []) + pkgs)
def show(k, n):
    return label.get(k, "") + (os.path.basename(n) if k == "e2e" else goshow(n) if k == "go" else n + ".py" if k == "pyunit" else n)
miss = [show(k, n) for k, n in names if not found(k, n)]
for m in miss:
    print("MISSING %s" % m)
n = len(names)
counted = ", ".join(show(k, x) for k, x in names)
print("%s %d of %d named in ran: are commands in %s (%d commands read): %s" % ("FAIL" if miss else "OK", n - len(miss), n, " + ".join(g["path"] for g in logs), len(cmds), counted))
sys.exit(3 if miss else 0)
'
