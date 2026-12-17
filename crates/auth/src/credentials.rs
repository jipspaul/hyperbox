//! Account secrets in the Windows Credential Manager ([`Credentials`]): one generic credential for
//! each secret, named `<app ID>/<account id>/<kind>` (a dev profile has its own app ID, so it
//! never reads the release app's secrets), kept on this PC only (`CRED_PERSIST_LOCAL_MACHINE`,
//! never roamed). Credential Manager › Windows Credentials shows them. Windows encrypts them
//! for the signed-in user. Every call runs off the async runtime's threads.
//!
//! A credential holds at most 2,560 bytes, and a Microsoft refresh token can be longer. A longer
//! secret is split: the named credential holds `parts:<generation>:<n>`, and the parts are the
//! credentials `<name>#<generation>.1` to `<name>#<generation>.<n>`.
//!
//! A save never loses the secret it replaces: a write replaces a credential in place, a split
//! secret's parts go under a new generation before the named credential points to them, and the
//! old parts go last. A cut leaves unused parts at worst, never a missing token.

use hyperbox_core::contract::model::AccountId;
use hyperbox_core::contract::{BoxFuture, Error, Result};
use windows_sys::Win32::Foundation::{ERROR_NOT_FOUND, GetLastError};
use windows_sys::Win32::Security::Credentials::{
    CRED_MAX_CREDENTIAL_BLOB_SIZE, CRED_PERSIST_LOCAL_MACHINE, CRED_TYPE_GENERIC, CREDENTIALW,
    CredDeleteW, CredFree, CredReadW, CredWriteW,
};
use zeroize::Zeroizing;

use crate::secrets::{SecretKind, Secrets};

/// The first part of every name: the app ID of this profile.
const SERVICE: &str = hyperbox_core::profile::APP_ID;
/// The blob of a split secret's named credential: this, then the count of parts.
const PARTS: &str = "parts:";

pub struct Credentials;

impl Credentials {
    /// The Credential Manager is part of Windows: connecting cannot fail.
    pub async fn connect() -> Result<Self> {
        Ok(Self)
    }

    /// The user's credentials unlock with the session; nothing to check.
    pub async fn ready(&self) -> Result<()> {
        Ok(())
    }
}

/// The name of a secret's credential. Never change it: stored secrets use it.
fn target_name(account: AccountId, kind: SecretKind) -> String {
    format!("{SERVICE}/{}/{}", account.0, kind.name())
}

fn part_name(name: &str, generation: u32, part: usize) -> String {
    format!("{name}#{generation}.{part}")
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

fn failed(what: &str) -> Error {
    Error::Storage(format!(
        "the Credential Manager could not {what}: {}",
        std::io::Error::last_os_error()
    ))
}

/// Writes one credential, in place of one with the same name.
fn write(name: &str, blob: &[u8]) -> Result<()> {
    let mut target = wide(name);
    let credential = CREDENTIALW {
        Type: CRED_TYPE_GENERIC,
        TargetName: target.as_mut_ptr(),
        CredentialBlobSize: blob.len() as u32,
        CredentialBlob: blob.as_ptr().cast_mut(),
        Persist: CRED_PERSIST_LOCAL_MACHINE,
        // SAFETY: the other fields are flags, counts and pointers for which zero means none.
        ..unsafe { std::mem::zeroed() }
    };
    // SAFETY: the credential points to buffers that live through the call.
    if unsafe { CredWriteW(&credential, 0) } == 0 {
        return Err(failed("save the secret"));
    }
    Ok(())
}

/// Reads one credential's blob; `None` when there is none.
fn read(name: &str) -> Result<Option<Zeroizing<Vec<u8>>>> {
    let target = wide(name);
    let mut found: *mut CREDENTIALW = std::ptr::null_mut();
    // SAFETY: a NUL-terminated name, and a pointer that Windows fills.
    if unsafe { CredReadW(target.as_ptr(), CRED_TYPE_GENERIC, 0, &mut found) } == 0 {
        // SAFETY: no preconditions.
        return if unsafe { GetLastError() } == ERROR_NOT_FOUND {
            Ok(None)
        } else {
            Err(failed("read the secret"))
        };
    }
    // SAFETY: Windows filled `found` with a credential whose blob has the size it gives; it is
    // copied, then freed once.
    let blob = unsafe {
        let credential = &*found;
        let bytes = if credential.CredentialBlob.is_null() {
            Vec::new()
        } else {
            std::slice::from_raw_parts(
                credential.CredentialBlob,
                credential.CredentialBlobSize as usize,
            )
            .to_vec()
        };
        CredFree(found.cast());
        bytes
    };
    Ok(Some(Zeroizing::new(blob)))
}

/// Removes one credential; one that is not there is not an error.
fn remove(name: &str) -> Result<()> {
    let target = wide(name);
    // SAFETY: a NUL-terminated name.
    if unsafe { CredDeleteW(target.as_ptr(), CRED_TYPE_GENERIC, 0) } == 0
        // SAFETY: no preconditions.
        && unsafe { GetLastError() } != ERROR_NOT_FOUND
    {
        return Err(failed("remove the secret"));
    }
    Ok(())
}

/// A split secret, as its named credential gives it: the generation and the count of its parts.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Split {
    generation: u32,
    count: usize,
}

fn split(blob: &[u8]) -> Option<Split> {
    let (generation, count) = std::str::from_utf8(blob)
        .ok()?
        .strip_prefix(PARTS)?
        .split_once(':')?;
    Some(Split {
        generation: generation.parse().ok()?,
        count: count.parse().ok()?,
    })
}

fn remove_parts(name: &str, split: Split) -> Result<()> {
    for part in 1..=split.count {
        remove(&part_name(name, split.generation, part))?;
    }
    Ok(())
}

/// Removes a secret, then its parts: a cut between leaves unused parts, not a broken secret.
fn remove_all(name: &str) -> Result<()> {
    let old = read(name)?.as_deref().and_then(|blob| split(blob));
    remove(name)?;
    match old {
        Some(old) => remove_parts(name, old),
        None => Ok(()),
    }
}

fn store(name: &str, secret: &[u8]) -> Result<()> {
    let old = read(name)?.as_deref().and_then(|blob| split(blob));
    let size = CRED_MAX_CREDENTIAL_BLOB_SIZE as usize;
    if secret.len() <= size && split(secret).is_none() {
        write(name, secret)?;
    } else {
        let generation = old.map_or(1, |old| old.generation.wrapping_add(1));
        let chunks: Vec<&[u8]> = secret.chunks(size).collect();
        for (at, chunk) in chunks.iter().enumerate() {
            write(&part_name(name, generation, at + 1), chunk)?;
        }
        write(
            name,
            format!("{PARTS}{generation}:{}", chunks.len()).as_bytes(),
        )?;
    }
    // The new secret is in place: the old parts go.
    match old {
        Some(old) => remove_parts(name, old),
        None => Ok(()),
    }
}

fn load(name: &str) -> Result<Option<Zeroizing<Vec<u8>>>> {
    let Some(blob) = read(name)? else {
        return Ok(None);
    };
    let Some(split) = split(&blob) else {
        return Ok(Some(blob));
    };
    let count = split.count;
    let mut secret = Zeroizing::new(Vec::new());
    for part in 1..=count {
        let Some(chunk) = read(&part_name(name, split.generation, part))? else {
            return Err(Error::Storage(format!(
                "a part of the secret is missing from the Credential Manager ({part} of {count})"
            )));
        };
        secret.extend_from_slice(&chunk);
    }
    Ok(Some(secret))
}

/// One operation at a time: a split secret's parts and its named credential change together,
/// and two saves (or a save and a read) of one secret must not mix their parts.
static ONE_AT_A_TIME: std::sync::Mutex<()> = std::sync::Mutex::new(());

async fn blocking<T: Send + 'static>(
    work: impl FnOnce() -> Result<T> + Send + 'static,
) -> Result<T> {
    tokio::task::spawn_blocking(move || {
        let _only = ONE_AT_A_TIME.lock().unwrap_or_else(|e| e.into_inner());
        work()
    })
    .await
    .map_err(|e| Error::Storage(format!("the Credential Manager call did not finish: {e}")))?
}

impl Secrets for Credentials {
    fn store<'a>(
        &'a self,
        account: AccountId,
        kind: SecretKind,
        secret: &'a str,
    ) -> BoxFuture<'a, Result<()>> {
        let name = target_name(account, kind);
        let secret = Zeroizing::new(secret.as_bytes().to_vec());
        Box::pin(blocking(move || store(&name, &secret)))
    }

    fn load(&self, account: AccountId, kind: SecretKind) -> BoxFuture<'_, Result<Option<String>>> {
        let name = target_name(account, kind);
        Box::pin(blocking(move || {
            load(&name)?
                .map(|bytes| {
                    String::from_utf8(bytes.to_vec()).map_err(|_| {
                        Error::Storage(format!(
                            "the {} in the Credential Manager is not text",
                            kind.name()
                        ))
                    })
                })
                .transpose()
        }))
    }

    fn delete(&self, account: AccountId, kind: SecretKind) -> BoxFuture<'_, Result<()>> {
        let name = target_name(account, kind);
        Box::pin(blocking(move || remove_all(&name)))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_name_holds_the_app_the_account_and_the_kind() {
        assert_eq!(
            target_name(AccountId(7), SecretKind::Password),
            format!("{SERVICE}/7/password")
        );
        assert_eq!(part_name("a/7/password", 3, 2), "a/7/password#3.2");
    }

    #[test]
    fn only_a_parts_line_is_a_split_secret() {
        assert_eq!(
            split(b"parts:4:3"),
            Some(Split {
                generation: 4,
                count: 3
            })
        );
        assert_eq!(split(b"parts:3"), None);
        assert_eq!(split(b"parts:x:1"), None);
        assert_eq!(split(b"a-real-token"), None);
    }

    /// A round trip through this user's Credential Manager, a short and a split secret, under
    /// the dev profile's app ID. Ignored: it writes to the person's credentials. Run it once by
    /// hand on Windows: `cargo test -p hyperbox-auth credentials -- --ignored`.
    #[test]
    #[ignore]
    fn a_secret_goes_in_and_comes_out_of_the_credential_manager() {
        let runtime = tokio::runtime::Runtime::new().unwrap();
        runtime.block_on(async {
            let store = Credentials::connect().await.unwrap();
            let account = AccountId(999_999);
            let long = "t".repeat(CRED_MAX_CREDENTIAL_BLOB_SIZE as usize * 2 + 7);
            let name = target_name(account, SecretKind::Password);
            for secret in ["not-a-real-password", long.as_str()] {
                store.delete(account, SecretKind::Password).await.unwrap();
                assert_eq!(
                    store.load(account, SecretKind::Password).await.unwrap(),
                    None
                );
                store
                    .store(account, SecretKind::Password, secret)
                    .await
                    .unwrap();
                assert_eq!(
                    store
                        .load(account, SecretKind::Password)
                        .await
                        .unwrap()
                        .as_deref(),
                    Some(secret)
                );
            }
            // A second long secret goes under a new generation; the first one's parts go.
            let other = "u".repeat(long.len());
            store
                .store(account, SecretKind::Password, &other)
                .await
                .unwrap();
            assert_eq!(
                store.load(account, SecretKind::Password).await.unwrap(),
                Some(other)
            );
            assert!(read(&part_name(&name, 1, 1)).unwrap().is_none());
            assert!(read(&part_name(&name, 2, 1)).unwrap().is_some());
            // A short secret replaces it in place; the parts go after it.
            store
                .store(account, SecretKind::Password, "short")
                .await
                .unwrap();
            assert!(read(&part_name(&name, 2, 1)).unwrap().is_none());
            store.delete(account, SecretKind::Password).await.unwrap();
            store.delete(account, SecretKind::Password).await.unwrap();
        });
    }
}
