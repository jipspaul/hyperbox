//! An Outbox Message as the reader shows it, parsed from the bytes its send built: the app shows
//! the Message with it while it leaves. The parse runs after the send is queued, so the send
//! does not wait for it, and the preview outlives the Outbox row: with no undo window a fast
//! server takes the Message before the app asks.

use std::collections::VecDeque;
use std::sync::{Arc, Mutex, PoisonError};

use hyperbox_core::contract::model::{AccountId, MessageBody, MessageId, MessageMeta, ThreadId};
use tokio::sync::watch;

use crate::OutboxId;

// The previews of the newest sends are kept, from the last day.
const MOST: usize = 32;
const KEEP_MS: i64 = 24 * 60 * 60 * 1000;

/// An Outbox Message as the reader shows it ([`Engine::outbox_preview`](crate::Engine::outbox_preview)).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OutboxPreview {
    /// The local Message it answers.
    pub reply: Option<MessageId>,
    /// The Thread that `reply` is in now; `None` for a new Message, or when `reply` is gone.
    pub thread: Option<ThreadId>,
    /// As a download of the sent bytes stores it, without a local id or Folders. It lists the
    /// attachments; their bytes stay in the Outbox.
    pub meta: MessageMeta,
    pub body: MessageBody,
}

pub(crate) struct Parsed {
    pub reply: Option<MessageId>,
    pub meta: MessageMeta,
    pub body: MessageBody,
}

struct Entry {
    id: OutboxId,
    at_ms: i64,
    /// `None` while the parse runs.
    parsed: watch::Sender<Option<Arc<Parsed>>>,
}

#[derive(Default)]
pub(crate) struct Previews {
    entries: Mutex<VecDeque<Entry>>,
}

impl Previews {
    /// Parses `raw`, the bytes of the Outbox Message `id`, on a blocking thread. A request for
    /// the preview waits until the parse ends.
    pub(crate) fn make(
        self: &Arc<Self>,
        id: OutboxId,
        now_ms: i64,
        account: AccountId,
        reply: Option<MessageId>,
        raw: Vec<u8>,
    ) {
        self.start(id, now_ms, move || {
            match hyperbox_mime::parse(&raw, account, "", None) {
                Ok((meta, body)) => Some(Parsed { reply, meta, body }),
                Err(e) => {
                    log::warn!("account {}: the Outbox preview: {e}", account.0);
                    None
                }
            }
        });
    }

    /// Adds the preview `id` and runs `parse` for it on a blocking thread.
    fn start(
        self: &Arc<Self>,
        id: OutboxId,
        now_ms: i64,
        parse: impl FnOnce() -> Option<Parsed> + Send + 'static,
    ) {
        {
            let mut entries = self.lock();
            prune(&mut entries, now_ms);
            entries.push_back(Entry {
                id,
                at_ms: now_ms,
                parsed: watch::Sender::new(None),
            });
            if entries.len() > MOST {
                entries.pop_front();
            }
        }
        let parsing = Parsing {
            previews: Arc::clone(self),
            id,
            parsed: None,
        };
        tokio::task::spawn_blocking(move || parsing.run(parse));
    }

    /// The parse of `id` ended: `None` when it gave no preview.
    fn finish(&self, id: OutboxId, parsed: Option<Parsed>) {
        let mut entries = self.lock();
        let Some(at) = entries.iter().position(|e| e.id == id) else {
            // Forgotten, or pushed out by newer sends while it ran.
            return;
        };
        match parsed {
            Some(parsed) => {
                entries[at].parsed.send_replace(Some(Arc::new(parsed)));
            }
            // Its waiters see the sender go: there is no preview.
            None => {
                entries.remove(at);
            }
        }
    }

    /// The preview of `id`, once its parse ended. `None` when there is none.
    pub(crate) async fn get(&self, id: OutboxId, now_ms: i64) -> Option<Arc<Parsed>> {
        let mut parsed = {
            let mut entries = self.lock();
            prune(&mut entries, now_ms);
            entries.iter().find(|e| e.id == id)?.parsed.subscribe()
        };
        let ready = parsed.wait_for(Option::is_some).await.ok()?;
        ready.clone()
    }

    pub(crate) fn forget(&self, id: OutboxId) {
        self.lock().retain(|e| e.id != id);
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, VecDeque<Entry>> {
        self.entries.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// A parse in progress. It ends the parse when it goes, with what the parse gave: also when the
/// parse panics (a forward brings HTML and file names from other mail), so that no request for
/// the preview waits for good.
struct Parsing {
    previews: Arc<Previews>,
    id: OutboxId,
    parsed: Option<Parsed>,
}

impl Parsing {
    fn run(mut self, parse: impl FnOnce() -> Option<Parsed>) {
        self.parsed = parse();
    }
}

impl Drop for Parsing {
    fn drop(&mut self) {
        self.previews.finish(self.id, self.parsed.take());
    }
}

/// Drops the previews older than a day.
fn prune(entries: &mut VecDeque<Entry>, now_ms: i64) {
    let oldest = now_ms.saturating_sub(KEEP_MS);
    while entries.front().is_some_and(|e| e.at_ms < oldest) {
        entries.pop_front();
    }
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use super::*;

    /// A parse that panics ends all the same: the request for its preview gets none, at once.
    #[tokio::test]
    async fn a_parse_that_panics_ends_the_wait() {
        let previews = Arc::new(Previews::default());
        let id = OutboxId(1);
        previews.start(id, 0, || panic!("a parser bug"));
        let got = tokio::time::timeout(Duration::from_secs(10), previews.get(id, 0)).await;
        assert!(matches!(got, Ok(None)), "the request still waits");
        assert!(previews.lock().is_empty());
    }
}
