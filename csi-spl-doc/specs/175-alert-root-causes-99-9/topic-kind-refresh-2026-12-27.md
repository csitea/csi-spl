# 2026-12-27, the topic-kind refresh asked the hub about 20 old topics per send (SPL-9755)

What started the 503 `view_timeout` answers of 2026-12-27 is not found. This
is load that was found on the way, not a proven cause; what it costs the
database was not measured.

A send on a topic whose cached kind is over 600 s old starts one detached
refresh (spec 030). It asked the hub about that topic, then about the 20 oldest
other stale topics, each one `hub-tail` per live desk. It could not catch up:
one fleet box held 4 928 agent topics, 4 804 of them stale (n=1, 14:26Z). A
refresh now asks about the needed topic only (`SPOOL_TOPIC_KIND_REFRESH_MAX`
default 0): 1 probe where the test counted 21, warming off.

The price: the sweep also kept the owner-topic guard fresh (the oldest agent
answer on that box was 13.5 h old). Without it an answer could be of any age,
and the first send on a topic a person has joined since would go through. So an
answer older than a day is asked again before the send, one time-bounded probe.
On that box 26 of the 4 336 uuid sends of 24 h came a day or more after the
previous one on their topic. For an answer younger than a day the first send
still goes and the refresh catches the next, as before.

The same refresh warms the index with up to 40 inbox topics it does not hold.
A topic with no definite answer was stored nowhere and asked again by the next
refresh: 30 of 31 topics seen asked in a 45 s sample were first in line again
(n=1), and the other 290 or so never got a turn. Now a topic answered `unknown`
is left out of the warming for a day, one with no answer for 15 minutes; the
topic a send needs is always asked.

Test: `test-spool-topic-kind-refresh-cap.sh` (`spawn-agents/tests/`).
