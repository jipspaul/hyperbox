//! How each Outbox Message of this run left the Outbox. A view of a send reads it with the rows
//! ([`Engine::outbox_snapshot`](crate::Engine::outbox_snapshot)), so a Message that is no longer
//! in the Outbox is known as sent or taken back, also when its event was late or lost.
//!
//! It is kept in memory beside the rows (`Queue::outcomes`), and each change is made in the
//! store call that changes the row: no reader sees a row gone without its outcome.
//!
//! The sync names the server's copy of each sent Message ([`Outcomes::note_copies`]): by its
//! Message-ID, or, when a server gave the copy a new one, as your answer to the same Message with
//! the same subject, dated near the Date that left. Naming a copy only reads the store.

use std::collections::{HashMap, HashSet, VecDeque};

use hyperbox_core::contract::Result;
use hyperbox_core::contract::model::{AccountId, MessageId, ThreadId, Timestamp};

use crate::OutboxId;
use crate::clock::Clock;

// The newest outcomes are kept, from the last day: a view of a send waits that long at most
// for the server's copy.
const MOST: usize = 64;
const KEEP_MS: i64 = 24 * 60 * 60 * 1000;
/// A copy whose Message-ID a server rewrote is dated this near the Date that left (seconds).
const NEAR_SECS: i64 = 300;

/// How an Outbox Message of this run left the Outbox.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OutboxOutcome {
    pub id: OutboxId,
    pub account: AccountId,
    /// Its Message-ID header, without angle brackets.
    pub message_id: String,
    /// The Message-ID it answers (its In-Reply-To header), without angle brackets.
    pub replied_message_id: Option<String>,
    pub how: OutboxEnd,
    /// Where the sync stored the server's copy of a sent Message, once it is known.
    pub copy: Option<SyncedCopy>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OutboxEnd {
    /// It left Hyperbox at `at_ms` (Unix milliseconds) with the Date header `date` (Unix
    /// seconds).
    Sent { at_ms: i64, date: Timestamp },
    /// It left the Outbox unsent at `at_ms`: taken back, replaced by a newer answer to an
    /// invitation, or its Account was removed.
    Undone { at_ms: i64 },
}

/// The server's copy of a sent Message, as the sync stored it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SyncedCopy {
    pub message: MessageId,
    pub thread: ThreadId,
    /// Its body is not downloaded yet.
    pub body_missing: bool,
}

/// An Outbox row that leaves now.
pub(crate) struct Ending {
    pub id: OutboxId,
    pub account: AccountId,
    pub message_id: String,
    pub replied_message_id: Option<String>,
}

/// A Message that a sync page saved, as the store has it once the page is in: it may be the
/// server's copy of a sent Message.
#[derive(Debug, Clone)]
pub(crate) struct Landed {
    pub id: MessageId,
    pub thread: ThreadId,
    pub message_id: Option<String>,
    pub in_reply_to: Option<String>,
    /// Its sender's address.
    pub from: String,
    pub subject: String,
    pub date: Timestamp,
    /// A draft, or in the Drafts Folder: never a copy. A large Graph send goes through a hidden
    /// draft with the Message-ID of the Message, which the server then deletes.
    pub draft: bool,
    /// In the Account's Sent Folder.
    pub in_sent: bool,
    pub body_missing: bool,
}

/// What a saved Message must carry for [`Outcomes::note_copies`] to look at it: the Message-ID
/// of a Message the Account sent in this run, or the Message-ID such a Message answers.
pub(crate) struct Sought {
    message_ids: HashSet<String>,
    replied: HashSet<String>,
}

impl Sought {
    /// A Message with these Message-ID and In-Reply-To headers.
    pub(crate) fn wants(&self, message_id: Option<&str>, in_reply_to: Option<&str>) -> bool {
        message_id.is_some_and(|id| self.message_ids.contains(id))
            || in_reply_to.is_some_and(|id| self.replied.contains(id))
    }
}

/// How sure a copy is. A copy found by a weaker rule gives way to a stronger one.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum Found {
    /// The second matcher: your answer to the same Message, with the same subject, dated near
    /// the Date that left. A server that rewrites the Message-ID leaves no other way.
    Near,
    /// Its Message-ID, outside the Sent Folder (a Message you sent to yourself).
    Elsewhere,
    /// Its Message-ID, in the Sent Folder.
    Sent,
}

/// An outcome, with what the copy matchers need of it.
struct Ended {
    outcome: OutboxOutcome,
    /// The subject it was queued with; `None` for a row of an earlier run.
    subject: Option<String>,
    /// How its copy was found; `None` while it is not.
    found: Option<Found>,
}

/// The outcomes, and the Date header of each Outbox row's last claim in this run.
pub(crate) struct Outcomes {
    /// The engine's clock: a test that moves wall time ages the outcomes too.
    clock: Clock,
    ended: VecDeque<Ended>,
    /// The Date header (Unix seconds) that the last claim of each row built its Message with.
    /// It goes with the row.
    claims: HashMap<OutboxId, Timestamp>,
    /// The subject each row of this run was queued with, until the row leaves.
    subjects: HashMap<OutboxId, String>,
}

impl Outcomes {
    pub(crate) fn new(clock: Clock) -> Self {
        Self {
            clock,
            ended: VecDeque::new(),
            claims: HashMap::new(),
            subjects: HashMap::new(),
        }
    }

    /// The row `id` is new in this run, with a Message about `subject`.
    pub(crate) fn queued(&mut self, id: OutboxId, subject: &str) {
        self.subjects.insert(id, subject.to_string());
    }

    /// The row `id` is claimed: its Message is built with the Date header `date`.
    pub(crate) fn claimed(&mut self, id: OutboxId, date: Timestamp) {
        self.claims.insert(id, date);
    }

    pub(crate) fn claim_date(&self, id: OutboxId) -> Option<Timestamp> {
        self.claims.get(&id).copied()
    }

    /// The Message of `row` left Hyperbox with the Date header `date`. Recorded before its row
    /// goes, so it holds also when the store fails to drop the row.
    pub(crate) fn sent(&mut self, row: Ending, date: Timestamp) {
        let at_ms = self.clock.now_ms();
        self.push(row, OutboxEnd::Sent { at_ms, date });
    }

    /// The row is gone and its Message was not sent.
    pub(crate) fn undone(&mut self, row: Ending) {
        self.claims.remove(&row.id);
        let at_ms = self.clock.now_ms();
        self.push(row, OutboxEnd::Undone { at_ms });
    }

    /// The row of a sent Message is gone.
    pub(crate) fn left(&mut self, id: OutboxId) {
        self.claims.remove(&id);
        self.subjects.remove(&id);
    }

    /// The outcomes of the last day, oldest first.
    pub(crate) fn list(&self) -> Vec<OutboxOutcome> {
        self.kept().map(|e| e.outcome.clone()).collect()
    }

    /// The outcome of the Outbox row `id`, as [`Outcomes::list`] has it.
    pub(crate) fn get(&self, id: OutboxId) -> Option<OutboxOutcome> {
        self.kept()
            .find(|e| e.outcome.id == id)
            .map(|e| e.outcome.clone())
    }

    /// What a saved Message of `account` must carry to be the copy of one of its sent
    /// Messages; `None` when the Account sent none in the last day, and a page needs no look.
    pub(crate) fn looks_for(&self, account: AccountId) -> Option<Sought> {
        let mut sought = Sought {
            message_ids: HashSet::new(),
            replied: HashSet::new(),
        };
        for e in self.kept().filter(|e| sent_by(e, account)) {
            sought.message_ids.insert(e.outcome.message_id.clone());
            if let Some(replied) = &e.outcome.replied_message_id {
                sought.replied.insert(replied.clone());
            }
        }
        (!sought.message_ids.is_empty()).then_some(sought)
    }

    /// Names the server's copy of the Messages `account` sent among `landed`, the Messages a
    /// page saved, in page order. Returns each send that `landed` holds the copy of, also when
    /// its copy was already known: a page read again tells again. `own` says whether an
    /// address is one of the Account's.
    pub(crate) fn note_copies(
        &mut self,
        account: AccountId,
        landed: &[Landed],
        mut own: impl FnMut(&str) -> bool,
    ) -> Vec<(OutboxId, SyncedCopy)> {
        let oldest = self.oldest();
        let mut touched: Vec<OutboxId> = Vec::new();
        let mut touch = |id: OutboxId| {
            if !touched.contains(&id) {
                touched.push(id);
            }
        };
        // By Message-ID, the Sent Folder's copy before another; and a known copy saved again.
        for l in landed {
            for e in self.ended.iter_mut() {
                if at_ms(&e.outcome) < oldest || !sent_by(e, account) {
                    continue;
                }
                let same = e.outcome.copy.is_some_and(|c| c.message == l.id);
                let exact = (!l.draft
                    && l.message_id.as_deref() == Some(e.outcome.message_id.as_str()))
                .then_some(if l.in_sent {
                    Found::Sent
                } else {
                    Found::Elsewhere
                });
                e.found = match exact {
                    Some(found) if same || e.found < Some(found) => Some(found),
                    _ if same => e.found,
                    _ => continue,
                };
                e.outcome.copy = Some(copy_of(l));
                touch(e.outcome.id);
            }
        }
        // The second matcher, for the sends with no copy yet: the oldest candidate goes to the
        // oldest send. A Message with the Message-ID of a send is that send's copy only.
        let ids: HashSet<&str> = self
            .ended
            .iter()
            .map(|e| e.outcome.message_id.as_str())
            .collect();
        let taken: HashSet<MessageId> = (self.ended.iter())
            .filter_map(|e| e.outcome.copy.map(|c| c.message))
            .collect();
        let mut candidates: Vec<&Landed> = landed
            .iter()
            .filter(|l| l.in_sent && !l.draft && !taken.contains(&l.id))
            .filter(|l| !l.message_id.as_deref().is_some_and(|id| ids.contains(id)))
            .collect();
        candidates.sort_by_key(|l| (l.date, l.id));
        let mut waiting: Vec<usize> = (0..self.ended.len())
            .filter(|&i| {
                let e = &self.ended[i];
                at_ms(&e.outcome) >= oldest
                    && sent_by(e, account)
                    && e.outcome.copy.is_none()
                    && e.subject.is_some()
                    && e.outcome.replied_message_id.is_some()
            })
            .collect();
        waiting.sort_by_key(|&i| (sent_date(&self.ended[i].outcome), self.ended[i].outcome.id));
        let mut near: Vec<(usize, SyncedCopy)> = Vec::new();
        for i in waiting {
            let e = &self.ended[i];
            let date = sent_date(&e.outcome).unwrap_or_default();
            let pick = candidates.iter().position(|l| {
                l.in_reply_to == e.outcome.replied_message_id
                    && e.subject
                        .as_deref()
                        .is_some_and(|s| same_subject(s, &l.subject))
                    && (l.date - date).abs() <= NEAR_SECS
                    && own(&l.from)
            });
            if let Some(p) = pick {
                near.push((i, copy_of(candidates.remove(p))));
            }
        }
        for (i, copy) in near {
            let e = &mut self.ended[i];
            e.found = Some(Found::Near);
            e.outcome.copy = Some(copy);
            touch(e.outcome.id);
        }
        (touched.into_iter())
            .filter_map(|id| self.get(id).and_then(|o| o.copy.map(|c| (id, c))))
            .collect()
    }

    /// Reads each copy again: a body that had not downloaded when the sync saved the copy comes
    /// later, and threads can merge, also after the body is in. `look` gives a stored Message's
    /// Thread and whether its body is missing. A copy that is gone stays as it was.
    pub(crate) fn refresh_copies(
        &mut self,
        mut look: impl FnMut(MessageId) -> Result<(ThreadId, bool)>,
    ) {
        let oldest = self.oldest();
        for e in self.ended.iter_mut() {
            if at_ms(&e.outcome) < oldest {
                continue;
            }
            let Some(copy) = e.outcome.copy.as_mut() else {
                continue;
            };
            match look(copy.message) {
                Ok((thread, missing)) => {
                    copy.thread = thread;
                    copy.body_missing = missing;
                }
                Err(hyperbox_core::contract::Error::NotFound(_)) => {}
                Err(error) => log::warn!(
                    "account {}: the sent copy did not read: {error}",
                    e.outcome.account.0
                ),
            }
        }
    }

    fn oldest(&self) -> i64 {
        self.clock.now_ms().saturating_sub(KEEP_MS)
    }

    fn kept(&self) -> impl Iterator<Item = &Ended> {
        let oldest = self.oldest();
        self.ended
            .iter()
            .filter(move |e| at_ms(&e.outcome) >= oldest)
    }

    fn push(&mut self, row: Ending, how: OutboxEnd) {
        let subject = self.subjects.remove(&row.id);
        // A Message that left stays sent: a row the store failed to drop after the send can
        // still be removed later (with its Account), and that does not make it undone.
        if self.ended.iter().any(|e| e.outcome.id == row.id) {
            return;
        }
        let oldest = self.oldest();
        while self
            .ended
            .front()
            .is_some_and(|e| at_ms(&e.outcome) < oldest)
        {
            self.ended.pop_front();
        }
        let sent = matches!(how, OutboxEnd::Sent { .. });
        self.ended.push_back(Ended {
            outcome: OutboxOutcome {
                id: row.id,
                account: row.account,
                message_id: row.message_id,
                replied_message_id: row.replied_message_id,
                how,
                copy: None,
            },
            subject: subject.filter(|_| sent),
            found: None,
        });
        if self.ended.len() > MOST {
            self.ended.pop_front();
        }
    }
}

fn at_ms(outcome: &OutboxOutcome) -> i64 {
    match outcome.how {
        OutboxEnd::Sent { at_ms, .. } | OutboxEnd::Undone { at_ms } => at_ms,
    }
}

fn sent_date(outcome: &OutboxOutcome) -> Option<Timestamp> {
    match outcome.how {
        OutboxEnd::Sent { date, .. } => Some(date),
        OutboxEnd::Undone { .. } => None,
    }
}

fn sent_by(e: &Ended, account: AccountId) -> bool {
    e.outcome.account == account && sent_date(&e.outcome).is_some()
}

fn copy_of(l: &Landed) -> SyncedCopy {
    SyncedCopy {
        message: l.id,
        thread: l.thread,
        body_missing: l.body_missing,
    }
}

/// The same subject, also when a header was folded at another space.
fn same_subject(a: &str, b: &str) -> bool {
    a.split_whitespace().eq(b.split_whitespace())
}

#[cfg(test)]
mod tests {
    use super::*;

    const ACCOUNT: AccountId = AccountId(1);
    const DATE: Timestamp = 1_800_000_000;

    fn ending(id: i64, message_id: &str, replied: Option<&str>) -> Ending {
        Ending {
            id: OutboxId(id),
            account: ACCOUNT,
            message_id: message_id.into(),
            replied_message_id: replied.map(Into::into),
        }
    }

    /// Outcomes with these sent Messages: (row, Message-ID, the Message-ID it answers), each
    /// about "Q4 offsite", with the Date header `DATE`.
    fn sent(rows: &[(i64, &str, Option<&str>)]) -> Outcomes {
        let mut outcomes = Outcomes::new(Clock::new());
        for &(id, message_id, replied) in rows {
            outcomes.queued(OutboxId(id), "Re: Q4 offsite");
            outcomes.sent(ending(id, message_id, replied), DATE);
        }
        outcomes
    }

    /// The copy of "c1@example.org" as Gmail stores it: in Sent, from you, a day of the Date.
    fn landed(id: i64, message_id: &str) -> Landed {
        Landed {
            id: MessageId(id),
            thread: ThreadId(7),
            message_id: Some(message_id.into()),
            in_reply_to: Some("lina-1@example.com".into()),
            from: "omar@example.org".into(),
            subject: "Re: Q4 offsite".into(),
            date: DATE,
            draft: false,
            in_sent: true,
            body_missing: false,
        }
    }

    fn own(address: &str) -> bool {
        address == "omar@example.org"
    }

    fn copies(outcomes: &Outcomes) -> Vec<(i64, Option<i64>)> {
        (outcomes.list().iter())
            .map(|o| (o.id.0, o.copy.map(|c| c.message.0)))
            .collect()
    }

    #[test]
    fn a_copy_is_named_by_its_message_id_and_the_sent_folder_wins() {
        let mut outcomes = sent(&[(1, "c1@example.org", Some("lina-1@example.com"))]);
        let elsewhere = Landed {
            in_sent: false,
            ..landed(40, "c1@example.org")
        };
        let noted = outcomes.note_copies(ACCOUNT, std::slice::from_ref(&elsewhere), own);
        assert_eq!(noted.len(), 1);
        assert_eq!(
            copies(&outcomes),
            [(1, Some(40))],
            "a copy you sent yourself"
        );

        let in_sent = landed(41, "c1@example.org");
        outcomes.note_copies(ACCOUNT, &[in_sent], own);
        assert_eq!(copies(&outcomes), [(1, Some(41))], "the Sent copy wins");
        outcomes.note_copies(ACCOUNT, &[elsewhere], own);
        assert_eq!(copies(&outcomes), [(1, Some(41))], "and keeps it");

        // In one page too, whatever the order.
        let mut outcomes = sent(&[(1, "c1@example.org", None)]);
        let elsewhere = Landed {
            in_sent: false,
            ..landed(40, "c1@example.org")
        };
        let noted = outcomes.note_copies(ACCOUNT, &[landed(41, "c1@example.org"), elsewhere], own);
        assert_eq!(copies(&outcomes), [(1, Some(41))]);
        assert_eq!(noted.len(), 1, "once per send");
        assert_eq!(noted[0].1.message, MessageId(41));
    }

    #[test]
    fn a_draft_is_never_the_copy() {
        let mut outcomes = sent(&[(1, "c1@example.org", Some("lina-1@example.com"))]);
        let hidden = Landed {
            draft: true,
            in_sent: false,
            ..landed(40, "c1@example.org")
        };
        assert!(
            outcomes
                .note_copies(ACCOUNT, std::slice::from_ref(&hidden), own)
                .is_empty()
        );
        let in_sent = Landed {
            in_sent: true,
            ..hidden
        };
        assert!(outcomes.note_copies(ACCOUNT, &[in_sent], own).is_empty());
        assert_eq!(copies(&outcomes), [(1, None)]);
    }

    #[test]
    fn a_rewritten_message_id_matches_your_answer_with_the_subject_near_the_date() {
        let rewritten = |id: i64| Landed {
            date: DATE + 4,
            ..landed(id, &format!("rewritten-{id}@outlook.example"))
        };
        let mut outcomes = sent(&[(1, "c1@example.org", Some("lina-1@example.com"))]);
        for (miss, why) in [
            (
                Landed {
                    in_reply_to: Some("other@example.com".into()),
                    ..rewritten(40)
                },
                "another answered Message",
            ),
            (
                Landed {
                    from: "lina@example.com".into(),
                    ..rewritten(40)
                },
                "from someone else",
            ),
            (
                Landed {
                    subject: "Re: Q4 offsite, again".into(),
                    ..rewritten(40)
                },
                "another subject",
            ),
            (
                Landed {
                    date: DATE + NEAR_SECS + 1,
                    ..rewritten(40)
                },
                "too late",
            ),
            (
                Landed {
                    in_sent: false,
                    ..rewritten(40)
                },
                "not in Sent",
            ),
            (
                Landed {
                    draft: true,
                    ..rewritten(40)
                },
                "a draft",
            ),
        ] {
            assert!(
                outcomes.note_copies(ACCOUNT, &[miss], own).is_empty(),
                "{why}"
            );
        }
        let folded = Landed {
            subject: "Re:  Q4\r\n offsite".into(),
            ..rewritten(40)
        };
        assert_eq!(outcomes.note_copies(ACCOUNT, &[folded], own).len(), 1);
        assert_eq!(copies(&outcomes), [(1, Some(40))]);

        // The copy with the Message-ID still wins when it comes.
        outcomes.note_copies(ACCOUNT, &[landed(41, "c1@example.org")], own);
        assert_eq!(copies(&outcomes), [(1, Some(41))]);
    }

    #[test]
    fn near_copies_go_to_the_sends_in_their_order() {
        let mut outcomes = sent(&[
            (1, "c1@example.org", Some("lina-1@example.com")),
            (2, "c2@example.org", Some("lina-1@example.com")),
        ]);
        let later = Landed {
            date: DATE + 30,
            ..landed(51, "x51@outlook.example")
        };
        let earlier = Landed {
            date: DATE + 10,
            ..landed(50, "x50@outlook.example")
        };
        outcomes.note_copies(ACCOUNT, &[later, earlier], own);
        assert_eq!(copies(&outcomes), [(1, Some(50)), (2, Some(51))]);

        // A Message with the Message-ID of a send is never another send's near copy.
        let mut outcomes = sent(&[
            (1, "c1@example.org", Some("lina-1@example.com")),
            (2, "c2@example.org", Some("lina-1@example.com")),
        ]);
        outcomes.note_copies(ACCOUNT, &[landed(60, "c2@example.org")], own);
        assert_eq!(copies(&outcomes), [(1, None), (2, Some(60))]);
    }

    #[test]
    fn a_page_read_again_tells_again_and_another_account_is_not_looked_at() {
        let mut outcomes = sent(&[(1, "c1@example.org", None)]);
        assert!(outcomes.looks_for(AccountId(2)).is_none());
        assert!(
            (outcomes.note_copies(AccountId(2), &[landed(40, "c1@example.org")], own)).is_empty()
        );
        let copy = Landed {
            body_missing: true,
            ..landed(40, "c1@example.org")
        };
        assert_eq!(
            outcomes
                .note_copies(ACCOUNT, std::slice::from_ref(&copy), own)
                .len(),
            1
        );
        let again = outcomes.note_copies(ACCOUNT, &[copy], own);
        assert_eq!(again.len(), 1, "told again");
        assert!(again[0].1.body_missing);
        let merged = Landed {
            thread: ThreadId(8),
            body_missing: false,
            ..landed(40, "c1@example.org")
        };
        let again = outcomes.note_copies(ACCOUNT, &[merged], own);
        assert_eq!(
            (again[0].1.thread, again[0].1.body_missing),
            (ThreadId(8), false)
        );
    }

    #[test]
    fn the_copy_sought_is_of_a_sent_message_of_the_last_day() {
        let mut outcomes = Outcomes::new(Clock::new());
        outcomes.queued(OutboxId(1), "Taken back");
        outcomes.undone(ending(1, "c1@example.org", Some("lina-1@example.com")));
        assert!(outcomes.looks_for(ACCOUNT).is_none(), "taken back");
        assert!(outcomes.subjects.is_empty());
        outcomes.queued(OutboxId(2), "Re: Q4 offsite");
        outcomes.sent(
            ending(2, "c2@example.org", Some("lina-1@example.com")),
            DATE,
        );
        outcomes.left(OutboxId(2));
        let sought = outcomes.looks_for(ACCOUNT).unwrap();
        assert!(sought.wants(Some("c2@example.org"), Some("x@example.com")));
        assert!(sought.wants(Some("rewritten@example.org"), Some("lina-1@example.com")));
        assert!(!sought.wants(Some("c1@example.org"), Some("x@example.com")));
        assert!(!sought.wants(None, None));
        assert!(
            outcomes.subjects.is_empty(),
            "the subject went with the row"
        );

        outcomes
            .clock
            .advance(std::time::Duration::from_millis(KEEP_MS as u64 + 1));
        assert!(outcomes.looks_for(ACCOUNT).is_none(), "older than a day");
        assert!((outcomes.note_copies(ACCOUNT, &[landed(40, "c2@example.org")], own)).is_empty());
    }

    /// A copy's body and Thread can change after the sync saved it: each read takes them again,
    /// also once the body is in (a later Message can merge its Thread).
    #[test]
    fn each_copy_reads_its_body_and_thread_again() {
        let mut outcomes = sent(&[(1, "c1@example.org", None), (2, "c2@example.org", None)]);
        let missing = |id, message_id| Landed {
            body_missing: true,
            ..landed(id, message_id)
        };
        outcomes.note_copies(
            ACCOUNT,
            &[missing(40, "c1@example.org"), landed(41, "c2@example.org")],
            own,
        );
        let mut asked = Vec::new();
        outcomes.refresh_copies(|id| {
            asked.push(id.0);
            Ok((ThreadId(9), false))
        });
        asked.sort();
        assert_eq!(asked, [40, 41], "every copy");
        let copy = outcomes.get(OutboxId(1)).unwrap().copy.unwrap();
        assert_eq!((copy.thread, copy.body_missing), (ThreadId(9), false));
        // The body is in, and a later Message merged the Thread into another.
        outcomes.refresh_copies(|_| Ok((ThreadId(12), false)));
        let copy = outcomes.get(OutboxId(1)).unwrap().copy.unwrap();
        assert_eq!(copy.thread, ThreadId(12), "the merged Thread");

        let mut outcomes = sent(&[(1, "c1@example.org", None)]);
        outcomes.note_copies(ACCOUNT, &[missing(40, "c1@example.org")], own);
        outcomes.refresh_copies(|_| Err(hyperbox_core::contract::Error::NotFound("gone".into())));
        assert!(
            outcomes
                .get(OutboxId(1))
                .unwrap()
                .copy
                .unwrap()
                .body_missing
        );
    }
}
