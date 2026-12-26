#!/usr/bin/env bash
#------------------------------------------------------------------------------
# What spl-review-go.tst.sh loads (SPL-9478). run() used to source every lib
# and run file, 904 of them, on each of its about 600 calls: about 0.85 s a
# call, and each fork of the action then copied that large shell. Not a test.
#
# RG_SOURCES: the files do_spl_review_go reaches in these cases, from a trace
# of every case. A call of a function of a file that is not listed is written
# to $T/unlisted and fails the test (rg_unlisted), so a case never passes
# because a function was missing: add the file here.
#------------------------------------------------------------------------------
# shellcheck disable=SC2034 # the test passes it to run()
RG_SOURCES="lib/bash/funcs/require-bin lib/bash/funcs/spl-cloud-cnf lib/bash/funcs/spl-desk-box
  lib/bash/funcs/spl-run-paths src/bash/run/spl-asks-open src/bash/run/spl-dispatch-lease
  src/bash/run/spl-lane-map src/bash/run/spl-lane-phase src/bash/run/spl-n-notes-queue
  src/bash/run/spl-review-go src/bash/run/spl-review-go-hand src/bash/run/spl-review-go-lander
  src/bash/run/spl-review-go-lost src/bash/run/spl-review-line-check src/bash/run/spl-review-line-shown
  src/bash/run/spl-review-verdict src/bash/run/spl-risk-tier src/bash/run/spl-spawn-place"

# rg_unlisted: one fail per called function that only an unlisted file defines
rg_unlisted() {
  local fn
  while read -r fn; do
    grep -qsE "^[[:space:]]*(function[[:space:]]+)?${fn//./\\.}[[:space:]]*\\(\\)" "$PROJ_ROOT"/lib/bash/funcs/*.func.sh "$PROJ_ROOT"/src/bash/run/*.func.sh &&
      fail "RG_SOURCES (spl-review-go.inc.sh) does not list the file that defines $fn"
  done < <(sort -u "$T/unlisted" 2>/dev/null)
}
