//! The registry values that the desktop modules read and write.

use windows_sys::Win32::System::Registry::{
    HKEY, REG_SZ, RRF_RT_REG_DWORD, RRF_RT_REG_SZ, RegDeleteKeyValueW, RegDeleteTreeW,
    RegGetValueW, RegSetKeyValueW,
};

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

/// A `REG_DWORD` value of `key` under `root`.
pub(crate) fn dword(root: HKEY, key: &str, value: &str) -> Option<u32> {
    let (key, value) = (wide(key), wide(value));
    let mut data = 0u32;
    let mut size = std::mem::size_of::<u32>() as u32;
    // SAFETY: NUL-terminated names, and a buffer of the size given.
    let status = unsafe {
        RegGetValueW(
            root,
            key.as_ptr(),
            value.as_ptr(),
            RRF_RT_REG_DWORD,
            std::ptr::null_mut(),
            (&raw mut data).cast(),
            &mut size,
        )
    };
    (status == 0).then_some(data)
}

/// A `REG_SZ` value of `key` under `root`.
pub(crate) fn string(root: HKEY, key: &str, value: &str) -> Option<String> {
    let (key, value) = (wide(key), wide(value));
    let mut buffer = [0u16; 1024];
    let mut size = std::mem::size_of_val(&buffer) as u32;
    // SAFETY: NUL-terminated names, and a buffer of the size given.
    let status = unsafe {
        RegGetValueW(
            root,
            key.as_ptr(),
            value.as_ptr(),
            RRF_RT_REG_SZ,
            std::ptr::null_mut(),
            buffer.as_mut_ptr().cast(),
            &mut size,
        )
    };
    if status != 0 {
        return None;
    }
    let len = (size as usize / 2).saturating_sub(1);
    Some(String::from_utf16_lossy(&buffer[..len]))
}

/// Writes a `REG_SZ` value (`""` is the key's default value), making the key when it is new.
pub(crate) fn set_string(root: HKEY, key: &str, value: &str, data: &str) -> Result<(), String> {
    let (key, value, data) = (wide(key), wide(value), wide(data));
    // SAFETY: NUL-terminated names and data; the size counts the data's terminator.
    let status = unsafe {
        RegSetKeyValueW(
            root,
            key.as_ptr(),
            value.as_ptr(),
            REG_SZ,
            data.as_ptr().cast(),
            (data.len() * 2) as u32,
        )
    };
    if status == 0 {
        Ok(())
    } else {
        Err(format!("the registry did not take a value ({status})"))
    }
}

/// Removes a value; one that is not there is not an error.
pub(crate) fn delete(root: HKEY, key: &str, value: &str) -> Result<(), String> {
    const ERROR_FILE_NOT_FOUND: u32 = 2;
    let (key, value) = (wide(key), wide(value));
    // SAFETY: NUL-terminated names.
    let status = unsafe { RegDeleteKeyValueW(root, key.as_ptr(), value.as_ptr()) };
    if status == 0 || status == ERROR_FILE_NOT_FOUND {
        Ok(())
    } else {
        Err(format!("the registry did not remove a value ({status})"))
    }
}

/// Removes a key with all its keys and values; one that is not there is not an error.
pub(crate) fn delete_key(root: HKEY, key: &str) -> Result<(), String> {
    const ERROR_FILE_NOT_FOUND: u32 = 2;
    let key = wide(key);
    // SAFETY: a NUL-terminated name.
    let status = unsafe { RegDeleteTreeW(root, key.as_ptr()) };
    if status == 0 || status == ERROR_FILE_NOT_FOUND {
        Ok(())
    } else {
        Err(format!("the registry did not remove a key ({status})"))
    }
}
