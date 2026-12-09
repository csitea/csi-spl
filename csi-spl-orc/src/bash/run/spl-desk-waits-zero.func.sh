#!/bin/bash
#------------------------------------------------------------------------------
# spl_desk_waits_zero: a post that tells a person their topic is finished is
# refused unless the topic's card print says nothing waits there (SPL-7617;
# runbook-dispatcher.md section 3, "a status question"). On 2026-12-09 a
# status sweep told about 17 t1 topics "nothing waits on you" from the linked
# issues alone and offered an archive poll; 4 were wrong (a queued ask, a live
# lane, an unanswered poll, a held issue) and an "archive" answer paused a
# queued row (Reflection 2026-12-09, SPL-7613).
#
# The claim, read outside quotes ("...", `...`) and quoted "> " lines, so a
# post that cites the rule or the card's own "Not resolved: never tell ..."
# line claims nothing:
#   - an archive poll: a ```poll fence with an option `(X) Archive ...` or
#     `[X] Archive ...`
#   - "nothing (else) waits / is waiting on|for you", "nothing waits here"
#   - "(the|this) topic is (now) resolved", or a first line opening "Resolved"
# Such a post runs the card print of its topic and is sent only when its
# **Waits** line reads 0 open issues, 0 live lanes, 0 queued asks and 0 open
# forms. A non-zero count is named in the FATAL; a "?" count, a print that
# fails or prints no Waits line refuses too (the print says nothing off the
# dispatch lease box, or while a card tick holds its lock; the FATAL quotes
# its first line). Nothing is sent on a refusal.
# Env: DESK_WAITS_CMD - the card print, run with the topic uuid as its last
#   argument (tests); default
#   bash <orc>/src/bash/features/spawn-agents/scripts/topic-status-card.sh --print --topic
#------------------------------------------------------------------------------

# spl_desk_waits_claim <body>: 0 when the body offers an archive poll or says
# the topic is resolved / nothing waits on the person; the matched words on
# stdout. 1 when it claims neither.
spl_desk_waits_claim() {
  python3 -c '
import re, sys
body = sys.argv[1].replace("\r", "")
lines = [l for l in body.split("\n") if not l.lstrip().startswith(">")]
infence = False
for l in lines:
    if re.match(r"^\s*`{3,}poll\s*$", l):
        infence = True
        continue
    if infence and re.match(r"^\s*`{3,}\s*$", l):
        infence = False
        continue
    if infence and re.match(r"^\s*[(\[][A-Za-z0-9]+[)\]]\s*Archive\b", l, re.I):
        print("an archive poll option: " + l.strip())
        sys.exit(0)
text = "\n".join(lines)
text = re.sub(r"`[^`\n]*`", " ", text)
text = re.sub(r"\"[^\"\n]*\"|“[^”\n]*”", " ", text)
pats = [r"\bnothing\s+(?:else\s+)?(?:waits|is\s+waiting)\s+(?:on|for)\s+you\b",
        r"\bnothing\s+(?:else\s+)?waits\s+here\b",
        r"\b(?:the|this)\s+topic\s+is\s+(?:now\s+)?resolved\b"]
for p in pats:
    m = re.search(p, text, re.I)
    if m:
        print(" ".join(m.group(0).split()))
        sys.exit(0)
first = next((l for l in text.split("\n") if l.strip()), "")
m = re.match(r"^[\s*_#-]*(resolved)\b", first, re.I)
if m:
    print(m.group(1))
    sys.exit(0)
sys.exit(1)' "$1"
}

# spl_desk_waits_zero <body> <topic uuid>: 0 when the body claims nothing
# (spl_desk_waits_claim) or the topic's card print reads Waits 0 0 0 0; else
# one FATAL on stderr naming the claim and the counts, and 1.
spl_desk_waits_zero() {
  local body="$1" topic="$2" claim out rc=0 waits iss lanes asks forms bad=()
  claim="$(spl_desk_waits_claim "$body")" || return 0
  local cmd="${DESK_WAITS_CMD:-bash $PROJ_PATH/src/bash/features/spawn-agents/scripts/topic-status-card.sh --print --topic}"
  # shellcheck disable=SC2086 # the command line is words, the seam's form
  out="$(timeout 300 $cmd "$topic" 2>&1)" || rc=$?
  waits="$(grep -m1 -E '^\*\*Waits\*\*: ' <<<"$out")"
  if (( rc != 0 )) || ! [[ "$waits" =~ ^\*\*Waits\*\*:\ ([^ ]+)\ open\ issues,\ ([^ ]+)\ live\ lanes,\ ([^ ]+)\ queued\ asks,\ ([^ ]+)\ open\ forms ]]; then
    local head; head="$(grep -m1 . <<<"$out" | cut -c1-160)"
    do_log "FATAL nothing was sent: the post says '$claim' but the card print of topic $topic failed (rc $rc) or printed no Waits line ('$head'), so it cannot be checked; it prints on the dispatch lease box only, as the desk user: run topic-status-card.sh --print --topic $topic (runbook-dispatcher.md section 3, SPL-7617)" >&2
    return 1
  fi
  iss="${BASH_REMATCH[1]}" lanes="${BASH_REMATCH[2]}" asks="${BASH_REMATCH[3]}" forms="${BASH_REMATCH[4]}"
  [[ "$iss" == 0 ]] || bad+=("$iss open issues")
  [[ "$lanes" == 0 ]] || bad+=("$lanes live lanes")
  [[ "$asks" == 0 ]] || bad+=("$asks queued asks")
  [[ "$forms" == 0 ]] || bad+=("$forms open forms")
  (( ${#bad[@]} == 0 )) && return 0
  do_log "FATAL nothing was sent: the post says '$claim' but topic $topic still waits: $(printf '%s, ' "${bad[@]}" | sed 's/, $//') (\"?\" is not 0); answer from its card print, and offer no archive (runbook-dispatcher.md section 3, SPL-7617)" >&2
  return 1
}
