#!/bin/bash
#------------------------------------------------------------------------------
# spl_desk_waits_zero: a post that tells a person their topic is finished is
# refused unless the topic's card print says nothing waits there (SPL-7621,
# the redo of 7de804e037 / SPL-7617 after a-276's R7; runbook-dispatcher.md
# section 3, "a status question"). On 2026-12-09 a status sweep told about 17
# t1 topics "nothing waits on you" from the linked issues alone and offered
# an archive poll; 4 were wrong (a queued ask, a live lane, an unanswered
# poll, a held issue) and an "archive" answer paused a queued row
# (Reflection 2026-12-09, SPL-7613).
#
# The claim (spl_desk_waits_claim), read only in the post's own prose: fenced
# code, inline code, "...", '...' and curly-quoted spans, "> " blockquotes and
# "|" table rows (a status card's own rows) are dropped first, and so are the
# leading @<id> mentions of the first line:
#   - an archive poll of THIS topic: a ```poll option "(X) Archive this topic"
#     (or discussion / thread), or a bare "(X) Archive" whose question names
#     the topic; "(A) Archive them to Coldline" is no claim
#   - "nothing (else) waits / is waiting on|for you", "nothing waits here",
#     "(the|this) topic is (now) resolved", each skipped in a question, after
#     a negation in its clause ("It is not true that nothing waits on you")
#     and in a conditional sentence ("Once X lands, this topic is resolved")
#   - "Resolved" as the status lead of the first line: "Resolved:",
#     "**Resolved**:", a bare "Resolved." line; never "Resolved the merge
#     conflict ..." or "Resolved? No, ..."
#
# Where it is checked (W1): only where the card can be read, the tenant and
# env of the dispatch lease (lease.conf LEASE_TENANT / LEASE_ENV, t1 prd):
# another tenant (csitea), another env (dev) or a box with no lease.conf is
# sent with one WARN, unchecked. The print runs read-only and fast
# (topic-status-card.sh --print --waits-only --topic, CARD_FETCH=0, no lock,
# timeout -k 5 60). Only a real non-zero count refuses (FATAL naming the
# counts, nothing sent); a print that fails, times out or prints no Waits line
# (off the lease box, an unreadable or DM topic) and a "?" count are a WARN,
# and the post is sent. A matcher error (python rc > 1) is a FATAL (N1).
# Env: DESK_WAITS_CMD - the card print, run with the topic uuid as its last
#   argument (tests); default bash <orc>/src/bash/features/spawn-agents/
#   scripts/topic-status-card.sh --print --waits-only --topic
#   DESK_WAITS_LEASE_CONF - the lease.conf read for the scope (tests);
#   default <SPOOL_ROOT>/dispatch/lease.conf
#------------------------------------------------------------------------------

# spl_desk_waits_claim <body>: 0 when the body offers an archive poll of its
# topic or says the topic is resolved / nothing waits on the person, the
# matched words on stdout; 1 when it claims neither; 2 on a matcher error.
spl_desk_waits_claim() {
  python3 -c '
import re, sys
body = sys.argv[1].replace("\r", "")
lines = body.split("\n")
# 1. any CommonMark fence, closed by its char at least as long (W3); a ```poll
# fence (info exactly poll) read like poll.mjs: blank lines, long questions (W4)
fence, q, prose, opts = None, "", [], False
for l in lines:
    if fence is None:
        m = re.match(r"^ {0,3}(`{3,}|~{3,})\s*([^\s`]*)", l)
        if m:
            fence = (m.group(1)[0], len(m.group(1)), m.group(2) == "poll")
            q, opts = "", False
            continue
    else:
        c = re.match(r"^ {0,3}(`{3,}|~{3,})\s*$", l)
        if c and c.group(1)[0] == fence[0] and len(c.group(1)) >= fence[1]:
            fence = None
            continue
    if fence is not None and fence[2]:
        if not l.strip():
            continue
        o = re.match(r"^\s*(?:[-*]\s+)?(?:\[[ xX]?\]\s+)?[(\[]\s*[A-Za-z0-9]{1,8}\s*[)\]]\s+(.*)$", l)
        if not o:
            q = l if opts or not q else q + " " + l
            opts = False
            continue
        opts = True
        t = re.sub(r"[*_]", "", o.group(1)).strip()
        if re.match(r"archive\s+(?:this|the)\s+(?:topic|discussion|thread)\b", t, re.I) or \
           (re.match(r"archive(?:\s+it)?\s*(?:[.!]|\(.*\)|[-:\u2014\u2013]\s.*)?\s*$", t, re.I) and re.search(r"\b(?:topic|discussion|thread)\b", q, re.I)):
            print("an archive poll option: " + l.strip())
            sys.exit(0)
        continue
    if fence is not None:
        continue
    s = l.lstrip()
    if s.startswith(">") or s.startswith("|"):
        continue
    prose.append(l)
text = "\n".join(prose)
# a quoted span becomes a token, so a leading `KEY` never leaves "resolved" first (W2)
Q = " \u00a7 "
text = re.sub(r"`[^`\n]*`", Q, text)
text = re.sub(r"\"[^\"\n]*\"|\u201c[^\u201d\n]*\u201d|\u2018[^\u2019\n]*\u2019", Q, text)
text = re.sub(r"(?<![\w])\x27[^\x27\n]+?\x27(?![\w])", Q, text)
# 2. the status lead of the first line, its @<id> mentions dropped
first = next((l for l in text.split("\n") if l.strip()), "")
first = re.sub(r"^\s*(?:@[A-Za-z0-9_.-]+[\s,:]*)+", "", first)
lead = re.sub(r"[*_]", "", first).strip()
lead = re.sub(r"^#+\s*", "", lead)
if re.match(r"resolved\s*(?::|\u2014|\u2013|-\s|\.(?:\s|$)|$)", lead, re.I):
    print("Resolved (the status lead)")
    sys.exit(0)
# 3. the phrases, per sentence: not in a question, a conditional or after a negation
pats = [r"\bnothing\s+(?:else\s+)?(?:waits|is\s+waiting|is\s+left)\s+(?:on|for)\s+you\b",
        r"\bnothing\s+(?:else\s+)?waits\s+here\b",
        r"\b(?:the|this)\s+topic\s+is\s+(?:now\s+)?resolved\b"]
neg = re.compile(r"\b(?:not|never|no\s+longer|cannot|until)\b|n\x27t\b", re.I)
cond = re.compile(r"^\W*(?:once|when|whenever|if|after|as\s+soon\s+as|until|unless)\b", re.I)
# a conditional right after the phrase only (N2): "Nothing waits on you once X lands"
condafter = re.compile(r"^\s+(?:once|when|whenever|if|as\s+soon\s+as|until|unless)\b", re.I)
for sent in re.split(r"(?<=[.;!?])\s+|\n", text):
    if not sent.strip() or sent.rstrip().endswith("?") or cond.match(sent):
        continue
    for p in pats:
        for m in re.finditer(p, sent, re.I):
            clause = re.split(r"[,:\u2014\u2013]", sent[:m.start()])[-1]
            if neg.search(clause) or condafter.match(sent[m.end():]):
                continue
            print(" ".join(m.group(0).split()))
            sys.exit(0)
sys.exit(1)' "$1" || return $?
}

# spl_desk_waits_zero <body> <topic uuid> <tenant> <env>: 0 when the body
# claims nothing (spl_desk_waits_claim), when the topic is out of the card's
# scope or its print cannot tell (one WARN), or when the print reads no
# non-zero count; else one FATAL on stderr naming the claim and the counts, 1.
spl_desk_waits_zero() {
  local body="$1" topic="$2" tenant="$3" env="$4" claim crc=0 out rc=0 iss lanes asks forms bad=() unk=() c
  claim="$(spl_desk_waits_claim "$body")" || crc=$?
  (( crc == 1 )) && return 0
  if (( crc != 0 )); then
    do_log "FATAL nothing was sent: the Waits-0 claim check failed (rc $crc), so the post cannot be checked (SPL-7621)" >&2
    return 1
  fi
  local conf="${DESK_WAITS_LEASE_CONF:-${SPOOL_ROOT:-/var/spool-hub}/dispatch/lease.conf}" lt le
  lt="$(sed -n 's/^LEASE_TENANT=\([a-z0-9-]*\)$/\1/p' "$conf" 2>/dev/null | tail -1)"
  le="$(sed -n 's/^LEASE_ENV=\([a-z0-9-]*\)$/\1/p' "$conf" 2>/dev/null | tail -1)"
  if [[ -z "$lt" || -z "$le" || "$tenant" != "$lt" || "$env" != "$le" ]]; then
    do_log "WARN the post says '$claim' in $tenant/$env, but the status card covers ${lt:-?}/${le:-?} only (the dispatch lease, $conf): sent unchecked; check the topic's Waits by hand (runbook-dispatcher.md section 3, SPL-7621)" >&2
    return 0
  fi
  local cmd="${DESK_WAITS_CMD:-bash $PROJ_PATH/src/bash/features/spawn-agents/scripts/topic-status-card.sh --print --waits-only --topic}"
  # shellcheck disable=SC2086 # the command line is words, the seam's form
  out="$(CARD_FETCH=0 timeout -k 5 60 $cmd "$topic" 2>&1)" || rc=$?
  if (( rc != 0 )) || ! [[ "$(grep -m1 -E '^\*\*Waits\*\*: ' <<<"$out")" =~ ^\*\*Waits\*\*:\ ([^ ]+)\ open\ issues,\ ([^ ]+)\ live\ lanes,\ ([^ ]+)\ queued\ asks,\ ([^ ]+)\ open\ forms ]]; then
    do_log "WARN the post says '$claim', but the card print of topic $topic gave no usable Waits line (rc $rc: '$(grep -v -m1 -E '^(## |\s*$)' <<<"$out" | cut -c1-160)'): sent unchecked; it prints on the dispatch lease box only (runbook-dispatcher.md section 3, SPL-7621)" >&2
    return 0
  fi
  iss="${BASH_REMATCH[1]}" lanes="${BASH_REMATCH[2]}" asks="${BASH_REMATCH[3]}" forms="${BASH_REMATCH[4]}"
  for c in "$iss open issues" "$lanes live lanes" "$asks queued asks" "$forms open forms"; do
    if [[ "${c%% *}" =~ ^[0-9]+$ ]]; then (( ${c%% *} == 0 )) || bad+=("$c"); else unk+=("$c"); fi
  done
  if (( ${#bad[@]} )); then
    do_log "FATAL nothing was sent: the post says '$claim' but topic $topic still waits: $(printf '%s, ' "${bad[@]}" | sed 's/, $//'); answer from its card print, and offer no archive (runbook-dispatcher.md section 3, SPL-7621)" >&2
    return 1
  fi
  (( ${#unk[@]} )) && do_log "WARN the post says '$claim'; topic $topic's card could not count: $(printf '%s, ' "${unk[@]}" | sed 's/, $//'): sent, that count unchecked (SPL-7621)" >&2
  return 0
}
