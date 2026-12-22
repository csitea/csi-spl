#!/usr/bin/env python3
"""Classify the unanswered human posts for do_spl_unanswered_sweep.

Run by spl_sweep_classify <rows> <state> <outdir> (spl-unanswered-sweep.func.sh),
which passes its settings as environment (SWEEP_NOW, MIN_AGE, RESEND,
MAX_ITEMS, SKIP_T, SKIP_RE, SKIP_CH, SKIP_HUM, ACKS, SWEEP_TO_ID,
SWEEP_ORCH_ID, ENVN, ESC_AGE, DEFER_S, DEFER_MARGIN_S). Writes report.md, holder.md, orch.md (empty = nothing
to send), state.new and last into <outdir>.

A row is the topic's last message (13 columns) plus, from the hub, the time
and id of the OLDEST human post after its last agent reply (15 columns, M3
2026-10-11). An item is aged and keyed from that post, so a burst of human
posts every 2 min is listed SWEEP_MIN_AGE after its first post, not held as
fresh by its newest one. A 13-column row (an older export) is its own anchor.

SPL-1718: a topic whose last line is an agent's take line (do_spl_take,
column 9 'take') is not answered. The take opens a grace window of
TAKE_GRACE minutes ('taken'); after it the topic is open again, aged and
keyed from the same oldest human post as before the take, until a real
answer comes. A take row with no human anchor is counted as answered.

Spec 042 "Note to self": a topic whose last line is a note to self (column 9
'self', messages.note_to_self) is counted 'self' and never listed, unless a
real human post before it is still unanswered (columns 14/15, which never
anchor on a note): that post is listed as a human post.

Spec 179 (pause the agents of a discussion): column 10 is 'paused' while the
topic is paused; it is counted 'closed' like an archived one, so nothing in
it is listed, re-sent or escalated, and its state entry is pruned.

Spec 177 4.2 item 2 (SPL-7103): column 16 is the topic's priority (1..5,
topic_priorities, 3 when unset or on a 13/15-column row); every table lists
by priority (1 first), then the oldest unanswered post first. FORMAT
metadata-json also writes report.json: the same items as ids, times, seats,
ages and priorities, never a body, an excerpt or a take line, whatever the
workspace (spec 177 7.1).

SPL-8373: column 17 is the topic's seat, the dedicated agents bound to its
topic or its channel (spec 144, dedicated_agents) as space-separated
<agent>@<box>, topic bindings first; '' when none. A seated item is listed
like any other, and its NEW and AGAIN go to its seat (seat.<n>.to /
seat.<n>.md, one note per seat) instead of the lease holder: the seat is the
agent the topic waits on. Its escalation goes to the orchestrator as usual.
A topic in a flagged private scope is not in the rows at all (the read drops
it), so nothing of it reaches a seat note or the report.
"""

import json, os, re, sys, time

rows_f, state_f, out = sys.argv[1:4]
e = os.environ
now = int(e["SWEEP_NOW"])
min_age = int(e["MIN_AGE"]) * 60
resend = int(e["RESEND"])
esc_age = int(e.get("ESC_AGE") or 0) * 60
# SPL-5594 (owner poll answer B on SPL-5514): a post is listed and escalated
# only once the take / ack deferral (cnf env.box.desk_ack_defer_s, DEFER_S)
# plus DEFER_MARGIN_S has passed, so the deferred take line lands first.
# DEFER_S 0 (no cnf) keeps MIN_AGE and ESC_AGE as they are.
defer_floor = int(e.get("DEFER_S") or 0)
if defer_floor > 0:
    defer_floor += int(e.get("DEFER_MARGIN_S") or 0)
min_age = max(min_age, defer_floor)
if esc_age:
    esc_age = max(esc_age, defer_floor)
take_grace = int(e.get("TAKE_GRACE") or 30) * 60
max_items = int(e["MAX_ITEMS"])
skip_t = set(e["SKIP_T"].split())
skip_re = re.compile(e["SKIP_RE"], re.I) if e["SKIP_RE"] else None
skip_ch = set(e["SKIP_CH"].split())
skip_hum = set(e["SKIP_HUM"].split())

# dispatcher acks (do_spl_unanswered_ack): <epoch> \t <topic or prefix> \t <by> \t <reason>
done_acks = []
try:
    for line in open(e["ACKS"], encoding="utf-8"):
        f = line.rstrip("\n").split("\t")
        if len(f) >= 2 and f[0].isdigit() and re.fullmatch(r"[0-9a-f-]{8,36}", f[1]):
            done_acks.append((int(f[0]), f[1]))
except OSError:
    pass


def acked(task, ts):
    return any(task.startswith(p) and at >= ts for at, p in done_acks)


to, orch, envn = e["SWEEP_TO_ID"], e["SWEEP_ORCH_ID"], e["ENVN"]

# "ok", "thanks", "thank you", "got it", "👍" ... and nothing else. "yes" is
# NOT here: a yes to an agent's question asks it to act.
ACK = {
    "ok",
    "okay",
    "okey",
    "k",
    "kk",
    "thanks",
    "thank",
    "you",
    "thx",
    "ty",
    "tnx",
    "tx",
    "great",
    "cool",
    "nice",
    "perfect",
    "good",
    "fine",
    "got",
    "it",
    "noted",
    "roger",
    "a",
    "lot",
    "much",
    "so",
    "very",
    "super",
    "awesome",
    "excellent",
}


def is_ack(body, files):
    if files == "files":
        return False
    words = re.findall(r"[^\W_]+", body.lower())
    if not words:
        return body.strip() != ""  # emoji / punctuation only
    return len(words) <= 4 and all(w in ACK for w in words)


def age(s):
    s = max(0, s)
    if s < 3600:
        return "%dm" % (s // 60)
    if s < 86400:
        return "%dh%02dm" % (s // 3600, s % 3600 // 60)
    return "%dd%02dh" % (s // 86400, s % 86400 // 3600)


def cell(s):
    return s.replace("\\", "\\\\").replace("|", "\\|")


def utc(t):
    return time.strftime("%Y-%m-%dT%H:%MZ", time.gmtime(t))


counts, items, acks, nobody = {}, [], [], []
for line in open(rows_f, encoding="utf-8", errors="replace"):
    f = line.rstrip("\n").split("\t")
    if len(f) < 13:
        continue
    tenant, tname, chan, task, msg, ts, who, to_id, by, topic, cstate, files = f[:12]
    ts = int(ts)
    first_ts, first_msg, prio, seat = ts, msg, 3, []
    if len(f) in (15, 16, 17):
        body = f[12]
        if f[13].isdigit() and f[14]:
            first_ts, first_msg = int(f[13]), f[14]
        if len(f) >= 16 and f[15] in ("1", "2", "3", "4", "5"):
            prio = int(f[15])
        if len(f) == 17:
            seat = [
                x
                for x in f[16].split()
                if re.fullmatch(r"[A-Za-z0-9._-]+@[a-z0-9][a-z0-9-]{0,31}", x)
            ]
    else:
        body = "\t".join(f[12:])
    c = counts.setdefault(
        tenant,
        {
            k: 0
            for k in (
                "open",
                "ack",
                "fresh",
                "closed",
                "answered",
                "taken",
                "terminal",
                "handled",
                "test",
                "to-human",
                "nobody",
                "channel",
                "human",
                "self",
            )
        },
    )
    if tenant in skip_t or (
        skip_re and (skip_re.search(tenant) or (tname and skip_re.search(tname)))
    ):
        c["test"] += 1
        continue
    if by == "terminal":
        c["terminal"] += 1
        continue
    if by == "self":  # spec 042: a note to self; listed only from a real anchor
        if len(f) < 15 or not f[14]:
            c["self"] += 1
            continue
        by, body = "human", "(asked before a note to self)"
    take = by == "take"
    if take and first_msg == msg:
        c["answered"] += 1  # no human post before the take: nothing to answer
        continue
    if take and now - ts < take_grace:
        c["taken"] += 1  # the taker's grace window: its answer is due
        continue
    if by not in ("human", "take"):
        c["answered"] += 1
        continue
    # Spec 179 5.2 row 7: a paused topic (column 10 'paused') is closed too:
    # never listed, re-sent or escalated, and as it is not an item its state
    # entry is not carried into state.new. On Resume it is a new item.
    if topic in ("archived", "paused") or cstate in ("archived", "deleted"):
        c["closed"] += 1
        continue
    # Addressed to a person: that person reads it, no agent has to. A take
    # line is addressed to the human who asked, by design.
    if not take and re.match(r"(HUM|GST)-", to_id):
        c["to-human"] += 1
        continue
    # A null-channel ALL-0 in a topic no agent has posted in (cstate dm) is
    # read by its writer ALONE: the read door shows a channel-less row to its
    # from and its to, and ALL-0 is no seat (spec 117 1.3). It used to be
    # counted as to-human; it is listed in its own table, ids only, never
    # sent (do_spl_msg_unreadable alerts on it). cstate thread is that null
    # channel once an agent has posted: the follow-up is open, as before.
    if cstate == "dm" and to_id == "ALL-0":
        c["nobody"] += 1
        nobody.append(
            dict(tenant=tenant, task=task, msg=msg, ts=ts, who=who, prio=prio)
        )
        continue
    # SPL-1684: the channel's AI agents switch is off and the post names no
    # agent (cstate ai_off): no agent is meant to answer it.
    if chan in skip_ch or cstate == "ai_off":
        c["channel"] += 1
        continue
    if not take and who in skip_hum:
        c["human"] += 1
        continue
    if now - first_ts < min_age:
        c["fresh"] += 1
        continue
    if acked(task, ts):
        c["handled"] += 1
        continue
    where = "#" + chan if chan else "dm " + to_id
    if seat:
        where += ", seat " + " ".join(seat)
    row = dict(
        tenant=tenant,
        where=where,
        task=task,
        msg=msg,
        ts=ts,
        first_ts=first_ts,
        first_msg=first_msg,
        who=who,
        prio=prio,
        seat=seat,
        take=take,
        text=body[:120] if body else ("(files)" if files == "files" else "(empty)"),
    )
    if take:
        row["text"] = "(taken by %s %s ago, no answer since)" % (who, age(now - ts))
    # an ack after an unanswered question does not answer it
    if first_msg == msg and is_ack(body, files):
        c["ack"] += 1
        acks.append(row)
    else:
        c["open"] += 1
        items.append(row)
items.sort(key=lambda r: (r["prio"], r["first_ts"], r["ts"]))
acks.sort(key=lambda r: (r["prio"], r["first_ts"], r["ts"]))
nobody.sort(key=lambda r: (r["prio"], r["ts"]))

# state: key \t stage \t first-sent \t last-sent ; stage 1 sent, 2 re-sent, 3 escalated
state = {}
try:
    for line in open(state_f, encoding="utf-8"):
        f = line.rstrip("\n").split("\t")
        if len(f) == 4 and f[1] in ("1", "2", "3"):
            state[f[0]] = [int(f[1]), int(f[2]), int(f[3])]
except OSError:  # no state yet (no file, or no dispatch dir on a report-only box)
    pass

new_state, send_new, send_again, escalate = {}, [], [], []
for r in items:
    k = r["key"] = "%s|%s|%s" % (r["tenant"], r["task"], r["first_msg"])
    st = state.get(k)
    if st is None:
        send_new.append(r)
        new_state[k] = [1, now, now]
        r["stage"] = "new"
    elif esc_age and st[0] < 3 and now - r["first_ts"] >= esc_age:
        escalate.append(r)
        new_state[k] = [3, st[1], now]
        r["stage"] = "escalate"
    elif st[0] == 1 and now - st[2] >= resend:
        send_again.append(r)
        new_state[k] = [2, st[1], now]
        r["stage"] = "again"
    elif st[0] == 2 and now - st[2] >= resend:
        escalate.append(r)
        new_state[k] = [3, st[1], now]
        r["stage"] = "escalate"
    else:
        new_state[k] = st
        r["stage"] = "held"
    r["first"] = new_state[k][1]

HDR = "| | workspace | channel | topic | last human | age | who | first 120 chars |\n|---|---|---|---|---|---|---|---|\n"


def table(rows, tag, limit=None):
    s = ""
    for r in rows[:limit]:
        s += "| %s | %s | %s | %s | %s | %s | %s | %s |\n" % (
            r.get("tag", tag),
            cell(r["tenant"]),
            cell(r["where"]),
            r["task"],
            utc(r["ts"]),
            age(now - r["first_ts"]),
            cell(r["who"]),
            cell(r["text"]),
        )
    if limit is not None and len(rows) > limit:
        s += (
            "\n... and %d more, due again in the next sweep (the full list: ENV=%s ./run -a do_spl_unanswered_sweep)\n"
            % (len(rows) - limit, envn)
        )
    return s


stamp = utc(now)
rep = "## Unanswered sweep %s %s\n\n" % (envn, stamp)
rep += (
    "Topics whose last message is a human's, the oldest unanswered one older than %d min,"
    " or a take line older than %d min with no answer after it"
    " (age: since that post; sent to %s; escalation %s).\n\n"
    % (min_age // 60, take_grace // 60, to, orch)
)
rep += HDR + (table(items, "open") if items else "| - | (none) | | | | | | |\n")
rep += (
    "\n### Acknowledgements only (listed, never sent)\n\n"
    + HDR
    + (table(acks, "ack") if acks else "| - | (none) | | | | | | |\n")
)
rep += (
    "\n### Reached nobody (read by their writer alone: no channel, to ALL-0, no agent in the topic; "
    "listed, never sent)\n\n| workspace | topic | msg | posted | age | who |\n|---|---|---|---|---|---|\n"
)
rep += (
    "".join(
        "| %s | %s | %s | %s | %s | %s |\n"
        % (
            cell(r["tenant"]),
            r["task"],
            r["msg"],
            utc(r["ts"]),
            age(now - r["ts"]),
            cell(r["who"]),
        )
        for r in nobody
    )
    or "| (none) | | | | | |\n"
)
COLS = (
    "open",
    "ack",
    "handled",
    "fresh",
    "closed",
    "answered",
    "taken",
    "terminal",
    "to-human",
    "nobody",
    "channel",
    "human",
    "self",
    "test",
)
rep += (
    "\n### Per workspace\n\n| workspace | "
    + " | ".join(COLS)
    + " |\n|"
    + "---|" * (len(COLS) + 1)
    + "\n"
)
for t in sorted(counts):
    rep += "| %s | " % cell(t) + " | ".join(str(counts[t][k]) for k in COLS) + " |\n"
n_open = sum(c["open"] for c in counts.values())
n_ack = sum(c["ack"] for c in counts.values())
rep += "\nSUM open=%d ack=%d nobody=%d new=%d resend=%d escalate=%d\n" % (
    n_open,
    n_ack,
    len(nobody),
    len(send_new),
    len(send_again),
    len(escalate),
)
open(os.path.join(out, "report.md"), "w").write(rep)


def meta(r):
    """An item without its text: the keys a reader may hold (spec 177 7.1)."""
    return dict(
        workspace=r["tenant"],
        where=r["where"],
        task_id=r["task"],
        msg_id=r["msg"],
        first_msg_id=r["first_msg"],
        last_human_at=utc(r["ts"]),
        first_unanswered_at=utc(r["first_ts"]),
        age_s=now - r["first_ts"],
        who=r["who"],
        priority=r["prio"],
        taken=r["take"],
        seat=r["seat"],
        stage=r.get("stage", ""),
    )


if e.get("FORMAT") == "metadata-json":
    doc = dict(
        format="metadata-json",
        env=envn,
        as_of=stamp,
        open=[meta(r) for r in items],
        acks=[meta(r) for r in acks],
        nobody=[
            dict(
                workspace=r["tenant"],
                task_id=r["task"],
                msg_id=r["msg"],
                posted_at=utc(r["ts"]),
                age_s=now - r["ts"],
                who=r["who"],
                priority=r["prio"],
            )
            for r in nobody
        ],
        per_workspace={t: counts[t] for t in sorted(counts)},
        sum=dict(
            open=n_open,
            ack=n_ack,
            nobody=len(nobody),
            new=len(send_new),
            resend=len(send_again),
            escalate=len(escalate),
        ),
    )
    with open(os.path.join(out, "report.json"), "w") as fh:
        json.dump(doc, fh, sort_keys=True)
        fh.write("\n")

# SPL-8373: a seated item's NEW / AGAIN goes to its seat, not the holder
seat_rows = {}
for tag, rows in (("NEW", send_new), ("AGAIN", send_again)):
    for r in rows:
        for a in r["seat"]:
            seat_rows.setdefault(a, []).append(dict(r, tag=tag))
send_new_h = [r for r in send_new if not r["seat"]]
send_again_h = [r for r in send_again if not r["seat"]]

holder = ""
if send_new_h or send_again_h:
    holder = (
        "**Unanswered sweep** (%s, %s): %d new, %d still unanswered after %s.\n\n"
        % (envn, stamp, len(send_new_h), len(send_again_h), age(resend))
    )
    holder += (
        "A human posted last in each topic below and no agent answered. Answer or route each one "
        "(one discussion per lane). Taking one posts its take line in the topic first: "
        "`./run -a do_spl_take DESK_AGENT=<you> DESK_TO=<HUM-n> DESK_TASK=<uuid> TAKE_PLAN=<plan>`. "
        "An item that needs no agent reply: "
        "`./run -a do_spl_unanswered_ack TOPIC=<uuid> REASON=<why>` and it is not sent again. "
    )
    holder += (
        "An item is escalated to %s once its oldest unanswered post is %s old.\n\n"
        % (orch, age(esc_age))
        if esc_age
        else "An item still open %s after this note is sent once more, then escalated to %s.\n\n"
        % (age(resend), orch)
    )
    holder += HDR + table(
        [dict(r, tag="NEW") for r in send_new_h]
        + [dict(r, tag="AGAIN") for r in send_again_h],
        "",
        max_items,
    )
open(os.path.join(out, "holder.md"), "w").write(holder)

for i, a in enumerate(sorted(seat_rows)):
    rows = seat_rows[a]
    note = (
        "**Unanswered sweep, your seat** (%s, %s): %d topic(s) you are dedicated to have a human post "
        "no agent answered.\n\n" % (envn, stamp, len(rows))
    )
    note += (
        "Answer each one in its topic. An item that needs no agent reply: "
        "`./run -a do_spl_unanswered_ack TOPIC=<uuid> REASON=<why>`. "
        + (
            "Still open %s after its oldest unanswered post, it is escalated to %s.\n\n"
            % (age(esc_age), orch)
            if esc_age
            else "Still open, it is sent once more after %s, then escalated to %s.\n\n"
            % (age(resend), orch)
        )
    )
    note += HDR + table(rows, "", max_items)
    open(os.path.join(out, "seat.%d.to" % i), "w").write(a + "\n")
    open(os.path.join(out, "seat.%d.md" % i), "w").write(note)

esc = ""
if escalate:
    esc = (
        "**Unanswered sweep ESCALATION** (%s, %s): %d topic(s) still unanswered %s.\n\n"
        % (
            envn,
            stamp,
            len(escalate),
            "%s after their oldest unanswered post" % age(esc_age)
            if esc_age
            else "after two notes to %s" % to,
        )
    )
    esc += HDR + table(escalate, "ESC", max_items)
open(os.path.join(out, "orch.md"), "w").write(esc)

# SPL-8963: a note shows at most MAX_ITEMS rows ("... and N more"). An item
# cut from a note it was due in was never sent, so it keeps its old state and
# is due again on the next sweep. Recorded as sent, it was never listed again:
# prd 2026-12-20 23:55Z, "94 new", 40 rows, "... and 54 more"; t1 a2e64d82
# (a multicast owner post, then a later owner post) was in no note.
cut = set()
for rows in [send_new_h + send_again_h, escalate] + list(seat_rows.values()):
    cut.update(r["key"] for r in rows[max_items:])
for k in cut:
    if k in state:
        new_state[k] = state[k]
    else:
        new_state.pop(k, None)

with open(os.path.join(out, "state.new"), "w") as fh:
    for k in sorted(new_state):
        fh.write("%s\t%d\t%d\t%d\n" % (k, *new_state[k]))
per = ",".join(
    "%s=%d" % (t, counts[t]["open"]) for t in sorted(counts) if counts[t]["open"]
)
with open(os.path.join(out, "last"), "w") as fh:
    fh.write(
        "ts=%d\nopen=%d\nack=%d\nnew=%d\nresend=%d\nescalate=%d\nper=%s\n"
        % (now, n_open, n_ack, len(send_new), len(send_again), len(escalate), per)
    )
