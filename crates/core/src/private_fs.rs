//! Files and folders that only this user can read. On Unix that is their mode (0600, 0700), set
//! when they are made and checked when they exist. Windows has no mode bits: a file or folder in
//! the person's profile inherits the profile's access list, which gives it to this user (and to
//! the system and administrators) only.

use std::fs::{DirBuilder, Metadata, OpenOptions};

/// Options for a file that only this user can read; set `write`, `create` and the rest as usual.
pub fn file_options() -> OpenOptions {
    #[allow(unused_mut)]
    let mut options = OpenOptions::new();
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o600);
    options
}

/// A builder of folders that only this user can enter.
pub fn dir_builder() -> DirBuilder {
    #[allow(unused_mut)]
    let mut builder = DirBuilder::new();
    #[cfg(unix)]
    std::os::unix::fs::DirBuilderExt::mode(&mut builder, 0o700);
    builder
}

/// Whether only this user can read the file or folder of `meta`. Always true on Windows.
#[cfg(unix)]
pub fn owner_only(meta: &Metadata) -> bool {
    std::os::unix::fs::PermissionsExt::mode(&meta.permissions()) & 0o077 == 0
}

#[cfg(windows)]
pub fn owner_only(_: &Metadata) -> bool {
    true
}
