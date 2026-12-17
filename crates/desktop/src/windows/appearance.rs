//! The Windows appearance: light or dark (`AppsUseLightTheme`), the accent (DWM's
//! `AccentColor`, the color the person picked in Settings › Personalization › Colors) and the
//! window animations (`SPI_GETCLIENTAREAANIMATION`, off with "Animation effects" off).

use windows_sys::Win32::System::Registry::{
    HKEY, HKEY_CURRENT_USER, KEY_NOTIFY, REG_NOTIFY_CHANGE_LAST_SET, RegCloseKey,
    RegNotifyChangeKeyValue, RegOpenKeyExW,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    SPI_GETCLIENTAREAANIMATION, SystemParametersInfoW,
};

use super::registry;
use crate::Appearance;
use hyperbox_tokens::system::Scheme;

const PERSONALIZE: &str = r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";
const DWM: &str = r"Software\Microsoft\Windows\DWM";

/// The window background of each appearance, as Windows 11's Settings draws it.
fn window(scheme: Scheme) -> [f64; 3] {
    match scheme {
        Scheme::Dark => [32.0 / 255.0; 3],
        Scheme::Light => [243.0 / 255.0; 3],
    }
}

/// Windows reads no files: a change comes from the registry ([`watch`]).
pub fn watched_files() -> Vec<std::path::PathBuf> {
    Vec::new()
}

/// The appearance now.
pub fn read() -> Appearance {
    let light = registry::dword(HKEY_CURRENT_USER, PERSONALIZE, "AppsUseLightTheme");
    let scheme = light.map(|v| if v == 0 { Scheme::Dark } else { Scheme::Light });
    // 0xAABBGGRR.
    let accent = registry::dword(HKEY_CURRENT_USER, DWM, "AccentColor").map(|abgr| {
        [abgr & 0xff, (abgr >> 8) & 0xff, (abgr >> 16) & 0xff].map(|c| f64::from(c) / 255.0)
    });
    let mut animate = 1i32;
    // SAFETY: fills a BOOL, no other effect.
    let read = unsafe {
        SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, (&raw mut animate).cast(), 0)
    };
    let motion_scale = (read != 0).then_some(if animate != 0 { 1.0 } else { 0.0 });
    let mut sources = Vec::new();
    if scheme.is_some() {
        sources.push("scheme: AppsUseLightTheme".into());
    }
    if accent.is_some() {
        sources.push("accent: DWM AccentColor".into());
    }
    Appearance {
        scheme,
        accent,
        neutral: scheme.map(window),
        motion_scale,
        sources,
        origin: accent.map(|_| "From Windows".into()),
    }
}

/// Calls `f` each time the light or dark choice or the accent changes, until `f` returns
/// false. One thread waits on each registry key.
pub fn watch(f: impl Fn() -> bool + Send + Sync + 'static) {
    let f = std::sync::Arc::new(f);
    for key in [PERSONALIZE, DWM] {
        let f = f.clone();
        std::thread::Builder::new()
            .name("appearance".into())
            .spawn(move || watch_key(key, &*f))
            .ok();
    }
}

fn watch_key(key: &str, f: &dyn Fn() -> bool) {
    let name: Vec<u16> = key.encode_utf16().chain([0]).collect();
    let mut handle: HKEY = std::ptr::null_mut();
    // SAFETY: a NUL-terminated name and a handle to fill.
    if unsafe { RegOpenKeyExW(HKEY_CURRENT_USER, name.as_ptr(), 0, KEY_NOTIFY, &mut handle) } != 0 {
        return;
    }
    loop {
        // SAFETY: waits on the key opened above; no event, so the call blocks until a change.
        let status = unsafe {
            RegNotifyChangeKeyValue(
                handle,
                0,
                REG_NOTIFY_CHANGE_LAST_SET,
                std::ptr::null_mut(),
                0,
            )
        };
        if status != 0 || !f() {
            break;
        }
    }
    // SAFETY: closes the key opened above.
    unsafe { RegCloseKey(handle) };
}
