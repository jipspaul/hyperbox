//! Windows: the metered state is not read yet, so the connection never counts as metered.

pub async fn watch_network(_changed: impl Fn(bool, bool) + Send) {}
