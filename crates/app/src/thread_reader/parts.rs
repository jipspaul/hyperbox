//! The images a page shows by `cid:` (RFC 2392): parts of the mail itself. A reply or a forward
//! quotes the HTML of an earlier mail with its `cid:` names, and not every client sends those
//! parts again: a part this mail does not carry is looked up in the earlier mails of the thread.
//! The store keeps no part bytes, so the parts come with the whole message from the server, once
//! per message while it is in the cache.

use std::collections::VecDeque;
use std::sync::{Arc, Mutex};

use hyperbox_core::contract::Error;
use hyperbox_core::contract::model::{MessageId, MessageMeta};
use hyperbox_mime::ContentPart;
use tokio::sync::OnceCell;

use crate::service::Service;

/// Messages whose parts stay in memory: the open thread's mails with images, and a few more.
const KEPT: usize = 8;
/// The earlier mails a missing part is looked up in, nearest first. With the page's own mail they
/// fit in the cache: the next missing part of the page downloads nothing again.
const EARLIER: usize = KEPT - 2;

type Parts = Arc<Vec<ContentPart>>;

/// The bytes of the part `url` (`cid:<id>`) names for the page of `message`, or none.
pub(super) async fn image(s: &Service, message: MessageId, url: &str) -> Option<Vec<u8>> {
    let id = content_id(url)?;
    let (thread, meta, _) = s.read(move |store| store.message(message)).await.ok()?;
    let own = parts(s, &meta).await;
    if let Some(part) = own.as_deref().and_then(|parts| by_id(parts, &id)) {
        return Some(part.data.clone());
    }
    // The quoted mails: the newest first, as a quote of a quote is the oldest.
    let mut earlier: Vec<MessageMeta> = s
        .read(move |store| store.thread(thread))
        .await
        .ok()?
        .into_iter()
        .map(|(m, _)| m)
        .filter(|m| m.id != message && m.date <= meta.date && carries_parts(m))
        .collect();
    earlier.sort_by_key(|m| std::cmp::Reverse(m.date));
    for m in earlier.iter().take(EARLIER) {
        if let Some(part) = parts(s, m).await.as_deref().and_then(|p| by_id(p, &id)) {
            return Some(part.data.clone());
        }
    }
    // Only in the page's own mail: Outlook names the images of every mail image001.png, so a
    // name means one image only inside one mail.
    own.as_deref()
        .and_then(|parts| by_name(parts, &id))
        .map(|part| part.data.clone())
}

/// The Content-ID a `cid:` URL names, percent-decoded (RFC 2392); none for another URL.
fn content_id(url: &str) -> Option<String> {
    let (scheme, id) = url.split_once(':')?;
    let id = crate::themes::percent_decode(id.trim());
    (scheme.eq_ignore_ascii_case("cid") && !id.is_empty()).then_some(id)
}

/// Whether the mail lists a part a page can show by `cid:`.
fn carries_parts(meta: &MessageMeta) -> bool {
    meta.attachments
        .iter()
        .any(|a| a.inline || a.mime_type.starts_with("image/"))
}

fn by_id<'a>(parts: &'a [ContentPart], id: &str) -> Option<&'a ContentPart> {
    parts
        .iter()
        .find(|p| p.id.as_deref() == Some(id))
        .or_else(|| {
            parts.iter().find(|p| {
                p.id.as_deref()
                    .is_some_and(|own| own.eq_ignore_ascii_case(id))
            })
        })
}

/// The one image whose file name is the id's local part (`image001.png` of
/// `image001.png@01DB1234.56789AB0`): a client that sent the part again with a new id. Two parts
/// of that name are no answer.
fn by_name<'a>(parts: &'a [ContentPart], id: &str) -> Option<&'a ContentPart> {
    let name = id.split('@').next().unwrap_or(id);
    let mut named = parts.iter().filter(|p| {
        p.name
            .as_deref()
            .is_some_and(|n| n.eq_ignore_ascii_case(name))
    });
    let first = named.next()?;
    named.next().is_none().then_some(first)
}

/// The parts of one message, from the server once: the pages of a mail ask for their images
/// together, and they wait for the one download. A failed download (offline) is not kept.
async fn parts(s: &Service, meta: &MessageMeta) -> Option<Parts> {
    static CACHE: Mutex<VecDeque<(MessageId, Arc<OnceCell<Parts>>)>> = Mutex::new(VecDeque::new());
    let cell = {
        let mut cache = CACHE.lock().unwrap_or_else(|e| e.into_inner());
        match cache.iter().position(|(id, _)| *id == meta.id) {
            Some(at) => {
                let entry = cache.remove(at).expect("the position is in the cache");
                cache.push_back(entry);
            }
            None => {
                cache.push_back((meta.id, Arc::default()));
                if cache.len() > KEPT {
                    cache.pop_front();
                }
            }
        }
        Arc::clone(&cache.back().expect("the entry was just pushed").1)
    };
    let (account, remote) = (meta.account, meta.remote_id.clone());
    cell.get_or_try_init(|| async move {
        let raw = s.engine.raw_message(account, &remote).await?;
        tokio::task::spawn_blocking(move || Arc::new(hyperbox_mime::content_parts(&raw)))
            .await
            .map_err(|_| Error::Storage("Could not read the message.".into()))
    })
    .await
    .map_err(|e: Error| log::debug!("the parts of a message did not load: {e}"))
    .ok()
    .cloned()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn part(id: Option<&str>, name: Option<&str>, data: &[u8]) -> ContentPart {
        ContentPart {
            id: id.map(Into::into),
            name: name.map(Into::into),
            data: data.to_vec(),
        }
    }

    #[test]
    fn a_cid_url_names_its_content_id() {
        assert_eq!(
            content_id("cid:image001.png@01DB1234.56789AB0").as_deref(),
            Some("image001.png@01DB1234.56789AB0")
        );
        assert_eq!(
            content_id("CID:part%201@example.com").as_deref(),
            Some("part 1@example.com")
        );
        for url in [
            "cid:",
            "https://example.com/a.png",
            "data:image/png;base64,AA",
            "",
        ] {
            assert_eq!(content_id(url), None, "{url}");
        }
    }

    #[test]
    fn a_part_is_found_by_its_id_before_any_case_insensitive_match() {
        let parts = [
            part(Some("LOGO@example.com"), None, b"upper"),
            part(Some("logo@example.com"), None, b"exact"),
        ];
        assert_eq!(by_id(&parts, "logo@example.com").unwrap().data, b"exact");
        assert_eq!(by_id(&parts, "Logo@Example.com").unwrap().data, b"upper");
        assert!(by_id(&parts, "other@example.com").is_none());
    }

    #[test]
    fn a_name_answers_only_when_one_image_has_it() {
        let one = [
            part(Some("ii_abc"), Some("image001.png"), b"one"),
            part(None, Some("image002.png"), b"two"),
        ];
        assert_eq!(
            by_name(&one, "image001.png@01DB1234.56789AB0")
                .unwrap()
                .data,
            b"one"
        );
        assert_eq!(by_name(&one, "IMAGE002.PNG@x").unwrap().data, b"two");
        assert!(by_name(&one, "image003.png@x").is_none());
        let two = [
            part(None, Some("image001.png"), b"a"),
            part(None, Some("image001.png"), b"b"),
        ];
        assert!(by_name(&two, "image001.png@x").is_none());
    }
}
