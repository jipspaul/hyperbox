#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
    }
    extern "RustQt" {
        #[qobject]
        #[qml_element]
        #[qml_singleton]
        #[qproperty(QString, rows_json, READ, NOTIFY, cxx_name = "rowsJson")]
        #[qproperty(QString, mail_json, READ, NOTIFY, cxx_name = "mailJson")]
        #[qproperty(QString, status, READ, NOTIFY)]
        #[qproperty(bool, busy, READ, NOTIFY)]
        #[qproperty(bool, ready, READ, NOTIFY)]
        type Subscriptions = super::SubscriptionsRust;

        #[qinvokable]
        fn scan(self: Pin<&mut Subscriptions>, restart: bool);
        #[qinvokable]
        fn cancel(self: &Subscriptions);
        #[qinvokable]
        fn refresh(self: Pin<&mut Subscriptions>);
    }
    impl cxx_qt::Initialize for Subscriptions {}
    impl cxx_qt::Threading for Subscriptions {}
}

use std::{
    collections::BTreeMap,
    io::Write,
    path::{Path, PathBuf},
    pin::Pin,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
};

use crate::service::service;
use cxx_qt::{CxxQtType, Threading};
use cxx_qt_lib::QString;
use hyperbox_core::contract::model::AccountId;
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, Default, Deserialize, Serialize)]
struct Cache {
    // A registry, not a view of current mail. Empty scans must not remove remembered lists.
    rows: Vec<Entry>,
    cursors: BTreeMap<i64, i64>,
}

impl Cache {
    fn for_scan(&self, restart: bool) -> Self {
        let mut scan = self.clone();
        if restart {
            scan.cursors.clear();
        }
        scan
    }
}

#[derive(Clone, Debug, Deserialize, Serialize)]
struct Entry {
    account: i64,
    key: String,
    address: String,
    identity: String,
    sender: String,
    last_seen: i64,
    website: String,
    email: String,
}

pub struct SubscriptionsRust {
    rows_json: QString,
    mail_json: QString,
    status: QString,
    busy: bool,
    ready: bool,
    cache: Cache,
    cancel: Arc<AtomicBool>,
    refresh_epoch: u64,
}

impl Default for SubscriptionsRust {
    fn default() -> Self {
        Self {
            rows_json: QString::from("[]"),
            mail_json: QString::from(r#"{"counts":null,"error":""}"#),
            status: QString::default(),
            busy: false,
            ready: false,
            cache: Cache::default(),
            cancel: Arc::new(AtomicBool::new(false)),
            refresh_epoch: 0,
        }
    }
}

fn cache_path() -> Option<PathBuf> {
    service()
        .subscription_profile()
        .map(|p| p.join("subscriptions.json"))
}

fn load(path: &Path) -> Result<Cache, String> {
    match std::fs::read(path) {
        Ok(bytes) => serde_json::from_slice(&bytes)
            .map_err(|_| "The saved subscriptions could not be read.".into()),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Cache::default()),
        Err(_) => Err("The saved subscriptions could not be opened.".into()),
    }
}

fn save(path: &Path, cache: &Cache) -> Result<(), String> {
    let write = || -> Result<(), Box<dyn std::error::Error>> {
        let mut file = tempfile::NamedTempFile::new_in(path.parent().ok_or("Missing profile")?)?;
        serde_json::to_writer(&mut file, cache)?;
        file.flush()?;
        file.as_file().sync_all()?;
        file.persist(path)?;
        Ok(())
    };
    write().map_err(|_| "The subscriptions could not be saved. Try the scan again.".into())
}

// These are manual actions, not proof of RFC 8058 authentication. Never fetch them in a scan.
fn destination(text: &str) -> Option<(bool, String)> {
    if text.len() > 4096 || text.chars().any(char::is_control) {
        return None;
    }
    let mut url = url::Url::parse(text).ok()?;
    match url.scheme() {
        "https" => {
            let host = url.host_str()?.trim_end_matches('.').to_ascii_lowercase();
            if !url.username().is_empty()
                || url.password().is_some()
                || url.port().is_some()
                || host.parse::<std::net::IpAddr>().is_ok()
                || !host.contains('.')
                || host.ends_with(".localhost")
                || host.ends_with(".local")
                || host.ends_with(".internal")
            {
                return None;
            }
            url.set_fragment(None);
            Some((true, url.to_string()))
        }
        "mailto" => {
            let encoded = format!("to={}", url.path().replace('+', "%2B"));
            let address = url::form_urlencoded::parse(encoded.as_bytes())
                .next()?
                .1
                .into_owned();
            if !hyperbox_mime::is_address(&address) || address.chars().any(char::is_control) {
                return None;
            }
            let mut fields = Vec::new();
            for (key, value) in url.query_pairs() {
                let key = key.to_ascii_lowercase();
                if !matches!(key.as_str(), "subject" | "body")
                    || fields.iter().any(|(k, _)| k == &key)
                    || value.contains('\0')
                    || key == "subject" && value.chars().any(char::is_control)
                {
                    return None;
                }
                fields.push((key, value.into_owned()));
            }
            url.set_query(None);
            url.set_fragment(None);
            if !fields.is_empty() {
                let query = url::form_urlencoded::Serializer::new(String::new())
                    .extend_pairs(fields)
                    .finish()
                    .replace('+', "%20");
                url.set_query(Some(&query));
            }
            Some((false, url.to_string()))
        }
        _ => None,
    }
}

fn entry(raw: &[u8], account: i64, address: &str, date: i64) -> Option<Entry> {
    let headers = hyperbox_mime::subscription_headers(raw)?;
    let mut website = String::new();
    let mut email = String::new();
    let mut rest = headers.unsubscribe.as_str();
    while let Some((_, tail)) = rest.split_once('<') {
        let Some((link, tail)) = tail.split_once('>') else {
            break;
        };
        rest = tail;
        if let Some((web, link)) = destination(link.trim()) {
            if web && website.is_empty() {
                website = link;
            } else if !web && email.is_empty() {
                email = link;
            }
        }
    }
    Some(Entry {
        account,
        key: headers
            .list_id
            .as_ref()
            .map(|id| format!("list:{id}"))
            .unwrap_or_else(|| {
                format!(
                    "sender:{}\n{website}\n{email}",
                    headers.sender.to_ascii_lowercase()
                )
            }),
        address: address.into(),
        identity: headers.list_id.unwrap_or_else(|| headers.sender.clone()),
        sender: headers.sender,
        last_seen: date,
        website,
        email,
    })
}

fn merge(cache: &mut Cache, row: Entry) {
    if let Some(old) = cache
        .rows
        .iter_mut()
        .find(|r| r.account == row.account && r.key == row.key)
    {
        if row.last_seen >= old.last_seen {
            *old = row;
        }
    } else {
        cache.rows.push(row);
    }
}

impl cxx_qt::Initialize for qobject::Subscriptions {
    fn initialize(self: Pin<&mut Self>) {
        let qt = self.qt_thread();
        service().spawn(async move {
            let result = tokio::task::spawn_blocking(|| {
                cache_path().map_or_else(|| Ok(Cache::default()), |p| load(&p))
            })
            .await;
            let (cache, error) = match result {
                Ok(Ok(cache)) => (cache, String::new()),
                Ok(Err(e)) => (Cache::default(), e),
                Err(_) => (Cache::default(), "Subscriptions did not load.".into()),
            };
            let _ = qt.queue(move |mut q| {
                q.as_mut().publish(cache);
                q.as_mut().set_status(QString::from(error.as_str()));
                // A failed load must not overwrite the old cache with an empty scan.
                q.as_mut().set_ready(error.is_empty());
            });
        });
    }
}

impl qobject::Subscriptions {
    fn refresh(mut self: Pin<&mut Self>) {
        if !self.ready {
            return;
        }
        self.as_mut().rust_mut().refresh_epoch += 1;
        let epoch = self.refresh_epoch;
        let qt = self.qt_thread();
        service().spawn(async move {
            let result = if service().is_demo() {
                let counts = service().accounts().first().map(|a| (a.id.0, "news@example.org".into(), 1)).into_iter().collect();
                Ok(counts)
            } else {
                service().store_read(|s| s.subscription_sender_counts()).await
                    .unwrap_or_else(|| Err(hyperbox_core::contract::Error::Storage("Mail store is unavailable.".into())))
            };
            let json = match result {
                Ok(counts) => {
                    let counts: BTreeMap<String, u32> = counts.into_iter()
                        .map(|(account, sender, count)| (format!("{account}\n{}", sender.trim().to_ascii_lowercase()), count))
                        .collect();
                    serde_json::json!({"counts":counts,"error":""})
                }
                Err(_) => serde_json::json!({"counts":null,"error":"Saved mail counts could not be refreshed. Try again."}),
            }.to_string();
            let _ = qt.queue(move |mut q| {
                if q.refresh_epoch != epoch {
                    return;
                }
                q.as_mut().rust_mut().mail_json = QString::from(json.as_str());
                q.mail_json_changed();
            });
        });
    }

    fn set_status(mut self: Pin<&mut Self>, value: QString) {
        self.as_mut().rust_mut().status = value;
        self.status_changed();
    }

    fn set_ready(mut self: Pin<&mut Self>, value: bool) {
        self.as_mut().rust_mut().ready = value;
        self.ready_changed();
    }

    fn set_busy(mut self: Pin<&mut Self>, value: bool) {
        self.as_mut().rust_mut().busy = value;
        self.busy_changed();
    }

    fn set_rows_json(mut self: Pin<&mut Self>, value: QString) {
        self.as_mut().rust_mut().rows_json = value;
        self.rows_json_changed();
    }

    fn publish(mut self: Pin<&mut Self>, mut cache: Cache) {
        cache
            .rows
            .retain(|r| service().has_account(AccountId(r.account)));
        cache
            .rows
            .sort_by_key(|row| std::cmp::Reverse(row.last_seen));
        let json = serde_json::to_string(&cache.rows).expect("subscription rows serialize");
        self.as_mut().rust_mut().cache = cache;
        self.set_rows_json(QString::from(json.as_str()));
    }

    fn cancel(&self) {
        self.cancel.store(true, Ordering::Release);
    }

    fn scan(mut self: Pin<&mut Self>, restart: bool) {
        if self.busy || !self.ready {
            return;
        }
        self.as_mut().set_busy(true);
        self.as_mut().set_status(QString::from(""));
        self.cancel.store(false, Ordering::Release);
        let cancel = Arc::clone(&self.cancel);
        let mut cache = self.cache.for_scan(restart);
        let qt = self.qt_thread();
        service().spawn(async move {
            let mut checked = 0;
            let mut error = String::new();
            if service().is_demo() {
                for a in service().accounts() {
                    if let Some(row) = entry(b"From: news@example.org\r\nList-Id: News <news.example.org>\r\nList-Unsubscribe: <https://example.org/preferences>, <mailto:leave@example.org?subject=Unsubscribe>\r\n\r\n", a.id.0, &a.address, 1800000000) {
                        merge(&mut cache, row);
                        checked += 1;
                    }
                }
            } else {
                'accounts: for a in service().accounts() {
                    let before = cache.cursors.get(&a.id.0).copied().unwrap_or(i64::MAX);
                    let page = service().store_read(move |s| s.subscription_candidates(a.id, before)).await;
                    let page = match page {
                        Some(Ok(page)) => page,
                        _ => { error = "Saved messages could not be read.".into(); break; }
                    };
                    for (id, remote, date) in page {
                        if cancel.load(Ordering::Acquire) { break 'accounts; }
                        let raw = tokio::select! {
                            result = tokio::time::timeout(std::time::Duration::from_secs(30), service().engine.raw_message(a.id, &remote)) => result,
                            _ = async { while !cancel.load(Ordering::Acquire) { tokio::time::sleep(std::time::Duration::from_millis(100)).await; } } => break 'accounts,
                        };
                        let raw = match raw {
                            Ok(Ok(raw)) => raw,
                            _ => { error = "The scan stopped. Check your connection and account sign-in, then continue.".into(); break 'accounts; }
                        };
                        let account = a.id.0;
                        let address = a.address.clone();
                        let parsed = tokio::task::spawn_blocking(move || entry(&raw, account, &address, date)).await;
                        match parsed {
                            Ok(Some(row)) => merge(&mut cache, row),
                            Ok(None) => {}
                            Err(_) => { error = "A message could not be inspected. The scan stopped.".into(); break 'accounts; }
                        }
                        checked += 1;
                        cache.cursors.insert(a.id.0, id);
                        let _ = qt.queue(move |q| q.set_status(QString::from(format!("Checked {checked} messages…").as_str())));
                    }
                }
            }
            if let Some(path) = cache_path() {
                let saved = cache.clone();
                match tokio::task::spawn_blocking(move || save(&path, &saved)).await {
                    Ok(Ok(())) => {}
                    _ => error = "The subscriptions could not be saved. Try the scan again.".into(),
                }
            }
            let canceled = cancel.load(Ordering::Acquire);
            let status = if !error.is_empty() { error }
                else if canceled { format!("Scan stopped. {checked} messages checked; results kept.") }
                else if checked == 0 { "No older saved messages to scan. Start again to check for new mail.".into() }
                else { format!("{checked} messages checked this time. Continue to scan older saved mail, or start again for new mail.") };
            let _ = qt.queue(move |mut q| {
                q.as_mut().publish(cache);
                q.as_mut().set_status(QString::from(status.as_str()));
                q.set_busy(false);
            });
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_empty_rescan_and_restart_keep_remembered_subscriptions() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("subscriptions.json");
        let raw = b"From: news@example.org\r\nList-Id: News <news.example.org>\r\nList-Unsubscribe: <https://example.org/out>\r\n\r\n";
        let mut registry = Cache::default();
        merge(&mut registry, entry(raw, 1, "one@example.org", 2).unwrap());
        registry.cursors.insert(1, 42);
        save(&path, &registry).unwrap();

        let rescan = load(&path).unwrap().for_scan(true);
        assert!(rescan.cursors.is_empty());
        // All source mail was deleted: the next scan adds no new records.
        save(&path, &rescan).unwrap();
        let reopened = load(&path).unwrap();
        assert_eq!(reopened.rows.len(), 1);
        assert_eq!(reopened.rows[0].identity, "news.example.org");
        assert_eq!(reopened.rows[0].website, "https://example.org/out");
    }

    #[test]
    fn destinations_are_manual_and_restricted() {
        for bad in [
            "http://example.org/out",
            "https://localhost/out",
            "https://127.0.0.1/out",
            "https://user:pass@example.org",
            "https://host.local/out",
            "mailto:a@example.org?bcc=other@example.org",
            "mailto:a@example.org?subject=ok%0d%0aBcc:other@example.org",
            "javascript:alert(1)",
        ] {
            assert!(destination(bad).is_none(), "{bad}");
        }
        assert!(
            destination("https://example.org/unsubscribe?token=abc")
                .unwrap()
                .0
        );
        assert!(
            !destination("mailto:out@example.org?subject=Unsubscribe&body=Please%20remove%20me")
                .unwrap()
                .0
        );
        assert_eq!(
            destination("mailto:out+news@example.org?body=Please%20remove%20me")
                .unwrap()
                .1,
            "mailto:out+news@example.org?body=Please%20remove%20me"
        );
    }

    #[test]
    fn lists_are_separate_per_account_and_keep_newest_destination() {
        let raw = b"From: news@example.org\r\nList-Id: News <news.example.org>\r\nList-Unsubscribe: <https://example.org/out>\r\n\r\n";
        let mut cache = Cache::default();
        merge(&mut cache, entry(raw, 1, "one@example.org", 2).unwrap());
        merge(&mut cache, entry(raw, 1, "one@example.org", 1).unwrap());
        merge(&mut cache, entry(raw, 2, "two@example.org", 1).unwrap());
        assert_eq!(cache.rows.len(), 2);
        assert_eq!(cache.rows[0].last_seen, 2);
        let without_id =
            b"From: news@example.org\r\nList-Unsubscribe: <https://example.org/other-list>\r\n\r\n";
        merge(
            &mut cache,
            entry(without_id, 1, "one@example.org", 3).unwrap(),
        );
        assert_eq!(cache.rows.len(), 3);
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("subscriptions.json");
        save(&path, &cache).unwrap();
        assert_eq!(load(&path).unwrap().rows.len(), 3);
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            assert_eq!(
                std::fs::metadata(path).unwrap().permissions().mode() & 0o777,
                0o600
            );
        }
    }
}
