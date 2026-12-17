//! The Outbox rows, how this run's Outbox Messages left, and recovered drafts, displayed in QML.
//! While a Message leaves, the app shows it as a message under a pending id ([`pending_id`]).

use hyperbox_core::contract::Error;
use hyperbox_core::contract::model::{
    AccountId, Address, Draft, MessageId, MessageMeta, Timestamp,
};
use hyperbox_sync::{OutboxEnd, OutboxId, OutboxItem, OutboxOutcome, OutboxState};
use serde::Serialize;

use crate::compose::{Field, Recipient};

/// An Outbox Message for QML. No field changes with time, so a read of an Outbox that did not
/// change gives the same JSON and QML hears of nothing.
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct OutboxView {
    id: i64,
    account: i64,
    /// Its Message-ID, without angle brackets: the server's copy has the same one.
    message_id: String,
    /// The local Message it answers, -1 for none.
    reply: i64,
    subject: String,
    to: Vec<String>,
    send_at: Timestamp,
    /// When it leaves (Unix ms). While its undo window is held, the time it had before the hold.
    send_at_ms: i64,
    /// It waits for the undo window of its send.
    undo_window: bool,
    /// The rest of its undo window (ms) while the window is held; null otherwise.
    held_ms: Option<i64>,
    /// The Date header (Unix seconds) of its last try in this run; null before the first.
    sent_date: Option<Timestamp>,
    state: &'static str,
    reason: String,
    /// What a failure means for people; null unless the state is failed.
    failure: Option<FailureView>,
    /// It waits for the time it was scheduled for (the Scheduled list), not for the undo window.
    scheduled: bool,
    /// A scheduled reply that goes back to the Drafts if someone replies first.
    cancel_on_reply: bool,
}

impl OutboxView {
    pub(crate) fn new(item: &OutboxItem) -> Self {
        let (state, reason) = match &item.state {
            OutboxState::Sending => ("sending", String::new()),
            OutboxState::Failed(reason) => ("failed", reason.clone()),
            _ => ("queued", String::new()),
        };
        Self {
            id: item.id.0,
            account: item.account.0,
            message_id: item.message_id.clone(),
            reply: item.reply.map_or(-1, |m| m.0),
            subject: item.subject.clone(),
            to: item
                .to
                .iter()
                .map(|a| Recipient::new(a, Field::To).name)
                .collect(),
            send_at: item.send_at,
            send_at_ms: item.send_at_ms,
            undo_window: item.undo_window,
            held_ms: item.held_ms,
            sent_date: item.sent_date,
            state,
            failure: matches!(item.state, OutboxState::Failed(_)).then(|| failure_view(&reason)),
            reason,
            scheduled: item.scheduled,
            cancel_on_reply: item.cancel_on_reply,
        }
    }
}

/// How an Outbox Message of this run left the Outbox, for QML.
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct OutcomeView {
    id: i64,
    account: i64,
    /// Its Message-ID, without angle brackets.
    message_id: String,
    /// sent | undone
    how: &'static str,
    /// When it left the Outbox (Unix ms).
    at_ms: i64,
    /// The Date header (Unix seconds) it left with; null when it was not sent.
    date: Option<Timestamp>,
    /// Where the sync stored the server's copy, once that is known.
    copy: Option<CopyView>,
}

#[derive(Serialize)]
struct CopyView {
    message: i64,
    thread: i64,
    /// Its body is not downloaded yet.
    loading: bool,
}

impl OutcomeView {
    pub(crate) fn new(outcome: &OutboxOutcome) -> Self {
        let (how, at_ms, date) = match outcome.how {
            OutboxEnd::Sent { at_ms, date } => ("sent", at_ms, Some(date)),
            OutboxEnd::Undone { at_ms } => ("undone", at_ms, None),
        };
        Self {
            id: outcome.id.0,
            account: outcome.account.0,
            message_id: outcome.message_id.clone(),
            how,
            at_ms,
            date,
            copy: outcome.copy.map(|copy| CopyView {
                message: copy.message.0,
                thread: copy.thread.0,
                loading: copy.body_missing,
            }),
        }
    }
}

/// What a failed send means for people, read from its reason: the engine's error text, which
/// can hold the server's own words.
#[derive(Debug, PartialEq, Eq, Serialize)]
pub(crate) struct FailureView {
    kind: FailureKind,
    /// The refused address as the server wrote it; empty when the server named none.
    address: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) enum FailureKind {
    /// The server refused a recipient: it does not exist, or its mailbox takes no mail.
    Recipient,
    /// The server refused the Message and named no recipient.
    Rejected,
    /// The Message is larger than the server takes.
    TooLarge,
    /// Anything else, such as a delivery that was not confirmed.
    Other,
}

/// Words of a reason that name a refused recipient, in lower case.
const RECIPIENT_WORDS: [&str; 9] = [
    "recipient address rejected",
    "recipient rejected",
    "recipient not found",
    "recipientnotfound",
    "unknown recipient",
    "invalid recipient",
    "invalidrecipients",
    "user unknown",
    "no such user",
];

/// Words of a reason that blame the sender or the connection, not a recipient, also when the
/// server says them in its answer to a recipient (Postfix checks the sender at RCPT).
const SENDER_WORDS: [&str; 6] = [
    "sender address rejected",
    "sender rejected",
    "client host rejected",
    "helo command rejected",
    "relay access denied",
    "relaying denied",
];

/// Words of a reason that say the Message is too large, in lower case.
const TOO_LARGE_WORDS: [&str; 7] = [
    "too large",
    "too big",
    "too much mail data",
    "size exceeds",
    "exceeds the maximum",
    "size limit",
    "messagesizeexceeded",
];

/// A 552 to MAIL FROM, to DATA or to the data that follows is the size limit (RFC 1870). The SMTP
/// client names the answer to the data "message".
const SIZE_REFUSALS: [&str; 3] = ["smtp mail: 552", "smtp data: 552", "smtp message: 552"];

/// Reads a failed send's reason. It never fails: a reason it does not know is `Other`, and an
/// address is given only when the text holds one that mail can go to.
pub(crate) fn failure_view(reason: &str) -> FailureView {
    let kind = failure_kind(reason);
    let address = match kind {
        FailureKind::Recipient => named_address(reason).unwrap_or_default().to_owned(),
        _ => String::new(),
    };
    FailureView { kind, address }
}

fn failure_kind(reason: &str) -> FailureKind {
    let text = reason.to_ascii_lowercase();
    let says = |words: &[&str]| words.iter().any(|w| text.contains(w));
    // The answer to MAIL FROM is never about a recipient.
    let blames_sender = text.contains("smtp mail:") || says(&SENDER_WORDS);
    // An enhanced status code (RFC 3463) says what was refused, when the server gives one.
    match enhanced_status(&text) {
        Some((3, 4) | (2, 3)) => return FailureKind::TooLarge,
        Some((1, 1 | 2 | 3 | 6 | 10) | (2, 1 | 2)) if !blames_sender => {
            return FailureKind::Recipient;
        }
        // The sender's address, or the server's policy (spam, relaying, authentication).
        Some((1, 7 | 8) | (7, _)) => return FailureKind::Rejected,
        _ => {}
    }
    if !blames_sender && (text.contains("smtp rcpt:") || says(&RECIPIENT_WORDS)) {
        return FailureKind::Recipient;
    }
    if says(&TOO_LARGE_WORDS) || says(&SIZE_REFUSALS) {
        return FailureKind::TooLarge;
    }
    let refused = Error::Rejected(String::new()).to_string();
    if text.starts_with(refused.trim_end()) {
        return FailureKind::Rejected;
    }
    FailureKind::Other
}

/// The (subject, detail) of the first enhanced status code of a failure (`5.1.1`, `4.2.2`).
fn enhanced_status(text: &str) -> Option<(u16, u16)> {
    text.split(|c: char| c.is_whitespace() || matches!(c, '(' | ')' | '[' | ']' | ';' | ',' | '-'))
        .map(|word| word.trim_end_matches([':', '.']))
        .find_map(|word| {
            let mut parts = word.split('.');
            let class = parts.next()?;
            let subject = number(parts.next()?)?;
            let detail = number(parts.next()?)?;
            (parts.next().is_none() && matches!(class, "4" | "5")).then_some((subject, detail))
        })
}

/// A number of one to three digits.
fn number(text: &str) -> Option<u16> {
    if !matches!(text.len(), 1..=3) || !text.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    text.parse().ok()
}

/// The first address a reason names: one in angle brackets, else a bare one.
fn named_address(reason: &str) -> Option<&str> {
    let bracketed = reason
        .split('<')
        .skip(1)
        .filter_map(|rest| rest.split_once('>').map(|(inside, _)| inside));
    let bare = reason
        .split(|c: char| {
            c.is_whitespace() || matches!(c, '<' | '>' | '(' | ')' | '[' | ']' | '"' | ',' | ';')
        })
        .map(|word| word.trim_matches(['.', ':', '\'']));
    bracketed.chain(bare).find(|a| is_address(a))
}

/// An address mail can go to, as RFC 5321 bounds it: a local part of at most 64 bytes, a domain
/// of two labels or more, 254 bytes in all. Letters of any script are allowed (RFC 6531);
/// spaces, control and format characters (such as a direction override) are not.
fn is_address(text: &str) -> bool {
    let Some((local, domain)) = text.rsplit_once('@') else {
        return false;
    };
    let label = |part: &str| {
        (1..=63).contains(&part.len())
            && !part.starts_with('-')
            && !part.ends_with('-')
            && part.chars().all(|c| c.is_alphanumeric() || c == '-')
    };
    text.len() <= 254
        && (1..=64).contains(&local.len())
        && !local.starts_with('.')
        && !local.ends_with('.')
        && local
            .chars()
            .all(|c| c.is_alphanumeric() || "!#$%&'*+/=?^_`{|}~.-".contains(c))
        && domain.split('.').count() >= 2
        && domain.split('.').all(label)
}

/// The id of an Outbox Message where the app shows it as a message (the outgoing card): it is
/// not stored yet. -(outbox+1), so -1 stays "no message".
pub(crate) fn pending_id(outbox: OutboxId) -> i64 {
    -1 - outbox.0
}

/// The Outbox Message of a pending id ([`pending_id`]): -2 and below.
pub(crate) fn pending_outbox(id: i64) -> Option<OutboxId> {
    (id <= -2).then(|| OutboxId(-1 - id))
}

/// The Outbox Message `outbox` as the app shows and answers it while it leaves, from the meta of
/// its preview (`Engine::outbox_preview`): under its pending id, and read, as it is the person's
/// own.
pub(crate) fn pending_meta(outbox: OutboxId, mut meta: MessageMeta) -> MessageMeta {
    meta.id = MessageId(pending_id(outbox));
    meta.flags.seen = true;
    meta
}

/// An Outbox Message's content, for the Outbox reader: the people it goes to, its text and
/// its files (name and bytes).
#[derive(Serialize)]
pub(crate) struct OutboxBody {
    /// `Name <address>`, or the address alone.
    from: String,
    to: Vec<String>,
    text: String,
    files: Vec<OutboxFile>,
}

#[derive(Serialize)]
struct OutboxFile {
    name: String,
    size: usize,
}

impl OutboxBody {
    pub(crate) fn new(draft: &Draft) -> Self {
        let from = draft
            .from
            .as_ref()
            .map_or(String::new(), |f| match &f.name {
                Some(name) => format!("{name} <{}>", f.email),
                None => f.email.clone(),
            });
        Self {
            from,
            to: draft
                .to
                .iter()
                .chain(&draft.cc)
                .map(|a| Recipient::new(a, Field::To).name)
                .collect(),
            text: draft.text.clone(),
            files: draft
                .attachments
                .iter()
                .filter(|f| f.content_id.is_none())
                .map(|f| OutboxFile {
                    name: f.name.clone(),
                    size: f.data.len(),
                })
                .collect(),
        }
    }
}

/// A draft taken back from the Outbox, for the composer.
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct DraftView {
    account: i64,
    /// The address it is from.
    from: Option<String>,
    recipients: Vec<Recipient>,
    subject: String,
    text: String,
}

impl DraftView {
    pub(crate) fn new(account: AccountId, draft: &Draft) -> Self {
        let field = |list: &[Address], field| -> Vec<Recipient> {
            list.iter().map(|a| Recipient::new(a, field)).collect()
        };
        let mut recipients = field(&draft.to, Field::To);
        recipients.extend(field(&draft.cc, Field::Cc));
        recipients.extend(field(&draft.bcc, Field::Bcc));
        Self {
            account: account.0,
            from: draft.from.as_ref().map(|f| f.email.clone()),
            recipients,
            subject: draft.subject.clone(),
            text: draft.text.clone(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use hyperbox_core::contract::model::ThreadId;
    use hyperbox_sync::SyncedCopy;
    use serde_json::{Value, json};

    fn item(state: OutboxState) -> OutboxItem {
        OutboxItem {
            id: OutboxId(7),
            account: AccountId(2),
            message_id: "a1b2@hyperbox.email".into(),
            reply: Some(MessageId(40)),
            subject: "Re: Flight change".into(),
            to: vec![Address {
                name: Some("Lina Haddad".into()),
                email: "lina@example.com".into(),
            }],
            send_at: 1_800_000_010,
            send_at_ms: 1_800_000_010_250,
            undo_window: true,
            held_ms: Some(4_200),
            sent_date: Some(1_800_000_011),
            state,
            scheduled: false,
            cancel_on_reply: false,
        }
    }

    fn row(item: &OutboxItem) -> Value {
        serde_json::to_value(OutboxView::new(item)).unwrap()
    }

    /// A row holds what a view of the send reads, and nothing that changes with time: a read of
    /// an Outbox that did not change must be the same JSON.
    #[test]
    fn rows_carry_the_send_facts_and_no_clock() {
        let queued = row(&item(OutboxState::Queued));
        let mut keys: Vec<&str> = queued
            .as_object()
            .unwrap()
            .keys()
            .map(String::as_str)
            .collect();
        keys.sort_unstable();
        assert_eq!(
            keys,
            [
                "account",
                "cancelOnReply",
                "failure",
                "heldMs",
                "id",
                "messageId",
                "reason",
                "reply",
                "scheduled",
                "sendAt",
                "sendAtMs",
                "sentDate",
                "state",
                "subject",
                "to",
                "undoWindow",
            ]
        );
        assert_eq!(
            queued,
            json!({
                "id": 7, "account": 2, "messageId": "a1b2@hyperbox.email", "reply": 40,
                "subject": "Re: Flight change", "to": ["Lina Haddad"], "sendAt": 1_800_000_010_i64,
                "sendAtMs": 1_800_000_010_250_i64, "undoWindow": true, "heldMs": 4200,
                "sentDate": 1_800_000_011_i64, "state": "queued", "reason": "", "failure": null,
                "scheduled": false, "cancelOnReply": false,
            })
        );

        let fresh = OutboxItem {
            reply: None,
            held_ms: None,
            sent_date: None,
            ..item(OutboxState::Sending)
        };
        let sending = row(&fresh);
        assert_eq!(
            (&sending["reply"], &sending["heldMs"], &sending["sentDate"]),
            (&json!(-1), &Value::Null, &Value::Null)
        );
        assert_eq!(sending["state"], "sending");

        let refused = "refused by the server: SMTP RCPT: 550 5.1.1 <lina@example.com>: \
                       Recipient address rejected: User unknown";
        let failed = row(&item(OutboxState::Failed(refused.into())));
        assert_eq!(failed["state"], "failed");
        assert_eq!(failed["reason"], refused);
        assert_eq!(
            failed["failure"],
            json!({ "kind": "recipient", "address": "lina@example.com" })
        );
    }

    #[test]
    fn outcomes_say_how_each_send_left() {
        let outcome = |how, copy| OutboxOutcome {
            id: OutboxId(3),
            account: AccountId(1),
            message_id: "c3@hyperbox.email".into(),
            replied_message_id: Some("lina-1@example.com".into()),
            how,
            copy,
        };
        let view = |o: &OutboxOutcome| serde_json::to_value(OutcomeView::new(o)).unwrap();
        let sent = outcome(
            OutboxEnd::Sent {
                at_ms: 1_800_000_020_500,
                date: 1_800_000_020,
            },
            Some(SyncedCopy {
                message: MessageId(91),
                thread: ThreadId(12),
                body_missing: true,
            }),
        );
        assert_eq!(
            view(&sent),
            json!({
                "id": 3, "account": 1, "messageId": "c3@hyperbox.email", "how": "sent",
                "atMs": 1_800_000_020_500_i64, "date": 1_800_000_020_i64,
                "copy": { "message": 91, "thread": 12, "loading": true },
            })
        );
        let undone = outcome(
            OutboxEnd::Undone {
                at_ms: 1_800_000_030_000,
            },
            None,
        );
        assert_eq!(
            view(&undone),
            json!({
                "id": 3, "account": 1, "messageId": "c3@hyperbox.email", "how": "undone",
                "atMs": 1_800_000_030_000_i64, "date": null, "copy": null,
            })
        );
    }

    fn read(reason: &str) -> (FailureKind, String) {
        let view = failure_view(reason);
        (view.kind, view.address)
    }

    /// Real refusals of a recipient are read as such, with the address when the server named one.
    #[test]
    fn a_refused_recipient_is_named() {
        use FailureKind::Recipient;
        let cases = [
            (
                "refused by the server: SMTP RCPT: 550 5.1.1 <sara@example.com>: Recipient \
                 address rejected: User unknown in virtual mailbox table",
                "sara@example.com",
            ),
            // Gmail names no address; the client keeps the enhanced code of each line.
            (
                "refused by the server: SMTP RCPT: 550 5.1.1 The email account that you tried to \
                 reach does not exist. Please try\n5.1.1 double-checking the recipient's email \
                 address for typos or\n5.1.1 unnecessary spaces. For more information, go to\n\
                 5.1.1  https://support.google.com/mail/?p=NoSuchUser 41be03b00d2f7-2b3c5e1a1 - \
                 gsmtp",
                "",
            ),
            (
                "refused by the server: SMTP RCPT: 550 5.1.10 RESOLVER.ADR.RecipientNotFound; \
                 Recipient omar@example.org not found by SMTP address lookup",
                "omar@example.org",
            ),
            // A full mailbox is the recipient's, also in the answer to the data.
            (
                "refused by the server: SMTP message: 552 5.2.2 The recipient's inbox is out of \
                 storage space. Please direct the recipient to\n5.2.2  \
                 https://support.google.com/mail/?p=OverQuotaPerm",
                "",
            ),
            (
                "refused by the server: Microsoft Graph answered 400 Bad Request \
                 (ErrorInvalidRecipients)",
                "",
            ),
            (
                "refused by the server: SMTP RCPT: 550 <lina@example.com>... User unknown",
                "lina@example.com",
            ),
            (
                "refused by the server: SMTP RCPT: 553 5.1.3 <сара@пример.рф>: Recipient \
                 address rejected",
                "сара@пример.рф",
            ),
            (
                "refused by the server: SMTP RCPT: 550 5.4.1 Recipient address rejected: Access \
                 denied. AS(201806281) [x.prod.outlook.com]",
                "",
            ),
        ];
        for (reason, address) in cases {
            assert_eq!(read(reason), (Recipient, address.to_owned()), "{reason}");
        }
    }

    /// A refusal of the sender, of the connection or of the Message is no refused recipient, even
    /// when it names an address or comes as the answer to RCPT.
    #[test]
    fn other_refusals_name_no_recipient() {
        use FailureKind::{Other, Rejected, TooLarge};
        let unconfirmed = Error::SendUnconfirmed.to_string();
        let cases = [
            (
                "refused by the server: SMTP RCPT: 554 5.7.1 <me@example.com>: Sender address \
                 rejected: Access denied",
                Rejected,
            ),
            (
                "refused by the server: SMTP RCPT: 550 5.1.0 <me@example.com>: Sender address \
                 rejected: User unknown in local recipient table",
                Rejected,
            ),
            (
                "refused by the server: SMTP RCPT: 554 <sara@example.net>: Relay access denied",
                Rejected,
            ),
            (
                "refused by the server: SMTP MAIL: 553 5.1.8 <me@example.com>: Sender address \
                 rejected: Domain not found",
                Rejected,
            ),
            (
                "refused by the server: SMTP MAIL: 550 <me@example.com>: user unknown",
                Rejected,
            ),
            (
                "refused by the server: SMTP message: 550 5.7.1 Message rejected as spam",
                Rejected,
            ),
            (
                "refused by the server: Gmail answered 400 Bad Request",
                Rejected,
            ),
            (
                "refused by the server: the message has no recipients",
                Rejected,
            ),
            (
                "refused by the server: SMTP MAIL: 552 5.3.4 Message size exceeds fixed limit",
                TooLarge,
            ),
            (
                "refused by the server: SMTP message: 552 5.3.4 Your message exceeded Google's \
                 message size limits.",
                TooLarge,
            ),
            (
                "refused by the server: SMTP message: 552 Too much mail data",
                TooLarge,
            ),
            // A bare 552 (RFC 5321's own words) in the answer to the data.
            (
                "refused by the server: SMTP message: 552 Requested mail action aborted: \
                 exceeded storage allocation",
                TooLarge,
            ),
            ("refused by the server: SMTP MAIL: 552 Error", TooLarge),
            ("refused by the server: SMTP DATA: 552 Error", TooLarge),
            (
                "refused by the server: message too large to send through Microsoft",
                TooLarge,
            ),
            (
                "This message is too large to send through Microsoft (4 MB at most). It was not \
                 sent.",
                TooLarge,
            ),
            (
                "refused by the server: Gmail answered 413 Payload Too Large",
                TooLarge,
            ),
            (unconfirmed.as_str(), Other),
            ("storage: database is locked", Other),
            ("", Other),
        ];
        for (reason, kind) in cases {
            assert_eq!(read(reason), (kind, String::new()), "{reason}");
        }
    }

    /// Server text is untrusted: any text reads without a panic, the same each time, and the
    /// address the banner would show is a plain address out of that text, or nothing.
    #[test]
    fn hostile_reasons_never_panic_and_give_only_plain_addresses() {
        const PIECES: [&str; 45] = [
            "@",
            "<",
            ">",
            ".",
            " ",
            "\n",
            ":",
            ";",
            "-",
            "'",
            "\"",
            "(",
            ")",
            "[",
            "]",
            ",",
            "\0",
            "\u{202E}",
            "\u{200B}",
            "\u{2066}",
            "é",
            "сара",
            "مرحبا",
            "😀",
            "%+",
            "sara",
            "example.com",
            "x.",
            "-a.",
            "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
            "5.1.1 ",
            "5.3.4",
            "4.",
            "5.7.1 ",
            "5.1.10",
            "552 ",
            "SMTP RCPT: ",
            "SMTP MAIL: ",
            "SMTP DATA: 552 ",
            "SMTP message: 552 ",
            "refused by the server: ",
            "too large",
            "Recipient address rejected",
            "user unknown",
            "Sender address rejected",
        ];
        const HIDDEN: [char; 7] = [
            '\u{200B}', '\u{200E}', '\u{200F}', '\u{202A}', '\u{202E}', '\u{2066}', '\u{FEFF}',
        ];
        let check = |reason: &str| {
            let view = failure_view(reason);
            assert_eq!(view, failure_view(reason), "{reason:?}");
            let address = &view.address;
            if view.kind != FailureKind::Recipient {
                assert!(address.is_empty(), "{reason:?} gave {address:?}");
            }
            if address.is_empty() {
                return;
            }
            assert!(
                reason.contains(address.as_str()),
                "{reason:?} gave {address:?}"
            );
            assert!(address.len() <= 254, "{address:?}");
            assert!(
                !address.chars().any(|c| c.is_whitespace()
                    || c.is_control()
                    || HIDDEN.contains(&c)
                    || "<>()[]\",;:\\".contains(c)),
                "{reason:?} gave {address:?}"
            );
            let (local, domain) = address.split_once('@').expect("an address has an @");
            assert!(!local.is_empty() && local.len() <= 64, "{address:?}");
            assert!(!domain.contains('@') && domain.contains('.'), "{address:?}");
            assert!(domain.split('.').all(|l| !l.is_empty()), "{address:?}");
        };
        let mut seed: u64 = 0x9e37_79b9_7f4a_7c15;
        let mut next = || {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            seed
        };
        for _ in 0..8000 {
            let mut reason = String::new();
            for _ in 0..(next() % 24) {
                reason.push_str(PIECES[(next() % PIECES.len() as u64) as usize]);
            }
            check(&reason);
        }
        // Long answers stay linear and bounded.
        for reason in [
            "@".repeat(1 << 16),
            "<".repeat(1 << 16),
            "<a@b.c>".repeat(10_000),
            "5.1.1 ".repeat(10_000),
            format!("SMTP RCPT: 550 5.1.1 <{}@example.com>", "a".repeat(65)),
            format!("SMTP RCPT: 550 5.1.1 <a@{}.com>", "b".repeat(64)),
            format!("SMTP RCPT: 550 5.1.1 <a@{}.com>", "b.".repeat(130)),
        ] {
            check(&reason);
        }
        assert_eq!(
            read(&format!(
                "SMTP RCPT: 550 5.1.1 <{}@example.com>",
                "a".repeat(65)
            ))
            .1,
            ""
        );
    }

    #[test]
    fn a_pending_id_names_its_outbox_message_and_never_a_stored_one() {
        assert_eq!(pending_id(OutboxId(1)), -2);
        assert_eq!(pending_id(OutboxId(41)), -42);
        for id in [1, 2, 41, 1 << 40, i64::MAX] {
            assert_eq!(pending_outbox(pending_id(OutboxId(id))), Some(OutboxId(id)));
        }
        assert_eq!(pending_outbox(i64::MIN), Some(OutboxId(i64::MAX)));
        for stored in [-1, 0, 1, 99] {
            assert_eq!(pending_outbox(stored), None);
        }
    }
}
