//! The decision alone: facts in, verdict out, no I/O.

/// One box of the order.
#[derive(Debug, Clone, PartialEq)]
pub struct BoxView {
    pub name: String,
    /// Its newest hub beat is inside the limit.
    pub up: bool,
    /// The age of its orchestrator seat's own heartbeat row; None = never written.
    pub seat_beat_age: Option<i64>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Facts {
    pub me: String,
    /// The orch lease row: the box in its holder ("" = nobody), its age.
    pub holder_box: String,
    pub lease_age: i64,
    /// A live orchestrator session on this box.
    pub local_seat: bool,
    /// The age of the oldest open ask that nobody ever acked.
    pub unacked_ask_age: Option<i64>,
    /// In the order of election.
    pub boxes: Vec<BoxView>,
}

pub struct Limits {
    pub beat_s: i64,
    pub ask_s: i64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum State {
    Running,
    NotRunning,
    /// A seat lives, but an ask waits past the limit with no ack. A held
    /// (acked) ask is an answer: on 2026-12-15 four acked asks read as dead
    /// in the ask book while their orchestrator worked.
    NotAnswering,
    /// The lease is fresh, but nothing proves a session behind it.
    Unproven,
}

impl State {
    pub fn word(self) -> &'static str {
        match self {
            State::Running => "running",
            State::NotRunning => "not_running",
            State::NotAnswering => "not_answering",
            State::Unproven => "unproven",
        }
    }
    /// The states in which another box would take over.
    pub fn down(self) -> bool {
        matches!(self, State::NotRunning | State::NotAnswering)
    }
}

#[derive(Debug, PartialEq)]
pub struct Verdict {
    pub state: State,
    pub why: String,
    /// The box that would take over; None while nobody has to, or nobody can.
    pub elect: Option<String>,
}

pub fn decide(f: &Facts, l: &Limits) -> Verdict {
    let (state, why) = state(f, l);
    let elect = state.down().then(|| elect(f)).flatten();
    Verdict { state, why, elect }
}

fn state(f: &Facts, l: &Limits) -> (State, String) {
    let h = f.holder_box.as_str();
    if h.is_empty() {
        return (State::NotRunning, "nobody holds the orch lease".into());
    }
    if f.lease_age > l.beat_s {
        return (
            State::NotRunning,
            format!("{h} renewed the orch lease {}s ago", f.lease_age),
        );
    }
    let proven = if h == f.me {
        if !f.local_seat {
            return (
                State::NotRunning,
                format!("{h} holds the lease, but no orchestrator session runs on it"),
            );
        }
        true
    } else {
        match f.boxes.iter().find(|b| b.name == h).and_then(|b| b.seat_beat_age) {
            Some(a) if a > l.beat_s => {
                return (
                    State::NotRunning,
                    format!("{h} holds the lease, but its seat's last heartbeat is {a}s old"),
                );
            }
            beat => beat.is_some(),
        }
    };
    match f.unacked_ask_age {
        Some(a) if a > l.ask_s => (State::NotAnswering, format!("an ask waits {a}s with no ack from {h}")),
        _ if proven => (State::Running, format!("a live session on {h}")),
        _ => (
            State::Unproven,
            format!("{h} renews the lease, but has never sent a seat heartbeat"),
        ),
    }
}

/// The first box of the order that is up and is not the one that failed.
fn elect(f: &Facts) -> Option<String> {
    f.boxes
        .iter()
        .find(|b| b.up && b.name != f.holder_box)
        .map(|b| b.name.clone())
}

#[cfg(test)]
mod tests {
    use super::*;

    const L: Limits = Limits {
        beat_s: 120,
        ask_s: 180,
    };

    fn facts(me: &str, holder: &str) -> Facts {
        let boxes = ["one", "two", "three"]
            .map(|n| BoxView {
                name: n.into(),
                up: true,
                seat_beat_age: (n == holder).then_some(10),
            })
            .to_vec();
        let (me, holder_box) = (me.into(), holder.into());
        Facts {
            me,
            holder_box,
            lease_age: 5,
            local_seat: false,
            unacked_ask_age: None,
            boxes,
        }
    }
    fn got(f: &Facts) -> (State, Option<String>) {
        let v = decide(f, &L);
        (v.state, v.elect)
    }
    fn down(b: &str) -> (State, Option<String>) {
        (State::NotRunning, Some(b.into()))
    }

    #[test]
    fn a_renewed_lease_with_no_session_is_not_running() {
        let mut f = facts("one", "one");
        assert_eq!(got(&f), down("two"));
        f.local_seat = true;
        assert_eq!(got(&f), (State::Running, None));
        // seen from another box: the seat's own heartbeat, not the lease
        let mut f = facts("two", "one");
        assert_eq!(got(&f), (State::Running, None));
        f.boxes[0].seat_beat_age = Some(121);
        assert_eq!(got(&f), down("two"));
    }

    #[test]
    fn the_order_is_kept_and_a_dead_box_is_skipped() {
        let mut f = facts("three", "one");
        f.lease_age = 121;
        f.boxes[0].up = false;
        assert_eq!(got(&f), down("two"));
        f.boxes[1].up = false;
        assert_eq!(got(&f), down("three"));
        f.boxes[2].up = false;
        assert_eq!(got(&f), (State::NotRunning, None));
        let mut f = facts("one", "three");
        f.lease_age = 121;
        assert_eq!(got(&f), down("one"));
    }

    #[test]
    fn the_limits_are_inclusive() {
        let mut f = facts("two", "one");
        (f.lease_age, f.unacked_ask_age, f.boxes[0].seat_beat_age) = (120, Some(180), Some(120));
        assert_eq!(got(&f).0, State::Running);
    }

    #[test]
    fn an_unacked_ask_is_not_answering() {
        let mut f = facts("two", "one");
        f.unacked_ask_age = Some(181);
        assert_eq!(got(&f), (State::NotAnswering, Some("two".into())));
    }

    #[test]
    fn a_fresh_lease_with_no_heartbeat_yet_is_unproven_and_elects_nobody() {
        let mut f = facts("two", "one");
        f.boxes[0].seat_beat_age = None;
        assert_eq!(got(&f), (State::Unproven, None));
    }

    #[test]
    fn nobody_holds_it() {
        assert_eq!(got(&facts("two", "")), down("one"));
    }
}

// PLANT spl-orch-watch
fn planted( {{{ ""desk" DESK_CHANNEL=alerts DESK_ALERT_KIND=never-heard antigravity-oauth-token antigravity-unified-session /opt/csi/x /var/csi/x /home/user-x/x $(hostname) CLE-12 do_spl_desk_post {1,3}"
