use mail_parser::MessageParser;

/// List headers only: receipts and links in a message body are not subscriptions.
#[derive(Debug, PartialEq, Eq)]
pub struct SubscriptionHeaders {
    pub list_id: Option<String>,
    pub sender: String,
    pub unsubscribe: String,
}

pub fn subscription_headers(raw: &[u8]) -> Option<SubscriptionHeaders> {
    let message = MessageParser::default().parse_headers(raw)?;
    let one = |name: &str| {
        let mut values = message
            .headers_raw()
            .filter(|(n, _)| n.eq_ignore_ascii_case(name))
            .map(|(_, v)| v.replace("\r\n", "").replace('\n', ""));
        let value = values.next()?;
        (values.next().is_none() && value.len() <= 8192).then_some(value)
    };
    let unsubscribe = one("List-Unsubscribe")?;
    let sender = message
        .from()?
        .iter()
        .next()?
        .address
        .as_deref()?
        .to_owned();
    let list_id = one("List-Id").and_then(|v| {
        let (_, rest) = v.split_once('<')?;
        let (id, tail) = rest.split_once('>')?;
        (tail.trim().is_empty()
            && !id.is_empty()
            && id.len() <= 255
            && id
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || ".-_@".contains(c)))
        .then(|| id.to_ascii_lowercase())
    });
    Some(SubscriptionHeaders {
        list_id,
        sender,
        unsubscribe,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn subscriptions_need_one_top_level_unsubscribe_header() {
        assert!(
            subscription_headers(b"From: shop@example.org\r\nSubject: Receipt\r\n\r\nunsubscribe")
                .is_none()
        );
        let raw = b"From: News <news@example.org>\r\nList-Id: News <news.example.org>\r\nList-Unsubscribe: <https://example.org/out>,\r\n <mailto:out@example.org>\r\n\r\n";
        let list = subscription_headers(raw).unwrap();
        assert_eq!(list.list_id.as_deref(), Some("news.example.org"));
        assert!(list.unsubscribe.contains("mailto:out@example.org"));
        assert!(subscription_headers(b"From: news@example.org\r\nList-Unsubscribe: <https://a.org>\r\nList-Unsubscribe: <https://b.org>\r\n\r\n").is_none());
        for n in 0..raw.len() {
            let _ = subscription_headers(&raw[..n]);
        }
    }
}
