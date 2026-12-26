#!/usr/bin/env bash
# gh-run-stub.sh <run json> <gh args>... - answers a read of one CI run as gh
# 2.23 does (SPL-9652): `run view <id> --json ...` gives only the first 30 jobs,
# `api .../actions/runs/<id>` the run, `api --paginate .../runs/<id>/jobs?per_page=100`
# every job, 100 a page (GH_CUT=1 drops the last page). <run json> is what a
# whole `run view` gives: {headSha, status, conclusion, jobs: [{databaseId, name,
# status, conclusion}]}. Exit 3: the args read no run.
f="$1"; shift
case "$1 $2" in
  "run view") jq -c '.jobs |= .[:30]' "$f" ;;
  "api --paginate")
    [[ "$3" =~ /actions/runs/[0-9]+/jobs\?per_page=100$ ]] || exit 3
    jq -c --arg cut "${GH_CUT:-}" '. as $r | ($r.jobs | length) as $n | [range(0; ([$n, 1] | max); 100)]
      | if $cut == "" then . else .[:-1] end | .[] as $o | {total_count: $n, jobs: [$r.jobs[$o:$o + 100][]
      | {id: .databaseId, name, status, conclusion: (if .conclusion | IN("", "-") then null else .conclusion end)}]}' "$f" ;;
  api\ *)
    [[ "$2" =~ /actions/runs/[0-9]+$ ]] || exit 3
    jq -c '{head_sha: .headSha, status, conclusion: (if .conclusion | IN("", "-") then null else .conclusion end)}' "$f" ;;
  *) exit 3 ;;
esac
