use super::*;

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
