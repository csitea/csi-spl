#!/bin/bash
#------------------------------------------------------------------------------
# The one definition of a gate run: a command no deadline and no tool cap cuts
# while it runs under an agent. No action lives here.
#
#   spl_gate_re      the lane rotation's deadline gate (ROTATE_LANE_GATE_RE,
#                    SPL-4820): the pre-push gate and a push; the paused-seat
#                    drain reads it too
#   spl_wd_gate_re   the box watchdog's (SPL-7950): spl_gate_re plus a module
#                    suite run by hand (a reviewer's named tests) and the
#                    review-ready self-check; while one runs under an agent,
#                    its tool caps (S1, S4, S9) hold at any age. g-836, an R7,
#                    was cut mid-gate at the 900 s cap and restarted; the iac
#                    suite alone takes up to 1470 s. The rotation keeps its
#                    narrower set: there a suite run by hand is a busy child
#                    (ROTATE_LANE_BUSY_RE), deferred only until the deadline
#                    (lane-rotate.tst.sh cases 7 and 32b).
# ROTATE_LANE_GATE_RE and WD_GATE_RE, when set, win.
#------------------------------------------------------------------------------

# Functions only, no top-level code: ./run's lazy loader stubs this file.
spl_gate_re() { echo "${ROTATE_LANE_GATE_RE:-do_check_pre_push|git push}"; }

spl_wd_gate_re() { echo "${WD_GATE_RE:-$(spl_gate_re)|run-all-tests|do_spl_review_ready}"; }
