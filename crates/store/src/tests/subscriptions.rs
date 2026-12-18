use super::*;
use hyperbox_core::contract::query::{Query, State, Term};

#[test]
fn subscription_filter_matches_sender_and_account_with_other_filters() {
    let mut f = fixture();
    let other = f.store.add_account(&imap_account(2)).unwrap();
    for (account, remote, sender, seen) in [
        (f.account, "news", "News@Example.org", false),
        (f.account, "read", "news@example.org", true),
        (f.account, "different", "other@example.org", false),
        (other, "wrong-account", "news@example.org", false),
        (other, "other-news", "digest@example.org", false),
    ] {
        let mut meta = message(account, remote);
        meta.from = person("Sender", sender);
        meta.flags.seen = seen;
        f.add_with(&meta, "hello");
    }
    let filter = Term::SubscriptionSenders(vec![
        (f.account, "news@example.org".into()),
        (other, "digest@example.org".into()),
    ]);
    let query = Query::default().and(filter).and(Term::Is(State::Unread));
    let mut ids: Vec<_> = f
        .rows(&query)
        .iter()
        .flat_map(|row| f.store.thread(row.id).unwrap())
        .map(|(message, _)| message.remote_id)
        .collect();
    ids.sort();
    assert_eq!(ids, vec!["news", "other-news"]);
    assert_eq!(f.store.count(&query).unwrap().threads, 2);
    assert!(
        f.rows(&Query::default().and(Term::SubscriptionSenders(vec![])))
            .is_empty()
    );
}

#[test]
fn subscription_mail_counts_follow_trash_and_deletion_without_crossing_accounts() {
    let mut f = fixture();
    let other = f.store.add_account(&imap_account(2)).unwrap();
    let folders = f
        .store
        .set_folders(
            f.account,
            &[
                folder("INBOX", "Inbox", Some(FolderRole::Inbox)),
                folder("Trash", "Trash", Some(FolderRole::Trash)),
            ],
        )
        .unwrap();
    let trash = folders
        .iter()
        .find(|f| f.role == Some(FolderRole::Trash))
        .unwrap()
        .id;
    for (account, remote, draft) in [
        (f.account, "kept", false),
        (f.account, "deleted", false),
        (f.account, "draft", true),
        (other, "other-account", false),
    ] {
        let mut meta = message(account, remote);
        meta.from = person("News", "News@Example.org");
        meta.flags.draft = draft;
        f.store.upsert_message(&meta, &text("hello")).unwrap();
    }
    f.store
        .set_message_folders(f.account, "deleted", &[trash])
        .unwrap();
    let counts = f.store.subscription_sender_counts().unwrap();
    assert_eq!(
        counts,
        vec![
            (f.account.0, "news@example.org".into(), 1),
            (other.0, "news@example.org".into(), 1)
        ]
    );
    f.store
        .set_message_folders(f.account, "kept", &[trash])
        .unwrap();
    assert!(
        f.store
            .subscription_sender_counts()
            .unwrap()
            .iter()
            .all(|(id, _, _)| *id != f.account.0)
    );
    f.store.delete_message(f.account, "kept").unwrap();
    f.store.delete_message(f.account, "deleted").unwrap();
    assert_eq!(
        f.store.subscription_sender_counts().unwrap(),
        vec![(other.0, "news@example.org".into(), 1)]
    );
}

#[test]
fn subscription_scan_pages_are_bounded_and_account_scoped() {
    let mut f = fixture();
    let other = f.store.add_account(&imap_account(2)).unwrap();
    for n in 0..103 {
        let mut meta = message(f.account, &format!("scan-{n}"));
        meta.flags.draft = n == 102;
        f.store.upsert_message(&meta, &text("hello")).unwrap();
    }
    let other_message = message(other, "other-account");
    f.store
        .upsert_message(&other_message, &text("hello"))
        .unwrap();
    let first = f
        .store
        .subscription_candidates(f.account, i64::MAX)
        .unwrap();
    assert_eq!(first.len(), 100);
    assert!(first.windows(2).all(|p| p[0].0 > p[1].0));
    assert!(
        !first
            .iter()
            .any(|r| r.1 == "scan-102" || r.1 == "other-account")
    );
    let second = f
        .store
        .subscription_candidates(f.account, first.last().unwrap().0)
        .unwrap();
    assert_eq!(second.len(), 2);
    assert!(second.iter().all(|r| !first.iter().any(|p| p.0 == r.0)));
    assert!(
        f.store
            .subscription_candidates(f.account, second.last().unwrap().0)
            .unwrap()
            .is_empty()
    );
}
