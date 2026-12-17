//! What a report says about this PC: the Windows edition and build, and the desktop.

use windows_sys::Win32::System::Registry::HKEY_LOCAL_MACHINE;

use super::registry;

const CURRENT_VERSION: &str = r"SOFTWARE\Microsoft\Windows NT\CurrentVersion";

fn build() -> Option<u32> {
    registry::string(HKEY_LOCAL_MACHINE, CURRENT_VERSION, "CurrentBuildNumber")?
        .parse()
        .ok()
}

/// "Windows 11 24H2", or "Windows" when the registry does not say. Windows 11 still names
/// itself "Windows 10" in `ProductName`: its builds start at 22000.
pub fn os_name() -> String {
    let release = match build() {
        Some(build) if build >= 22_000 => "Windows 11",
        Some(_) => "Windows 10",
        None => return "Windows".into(),
    };
    match registry::string(HKEY_LOCAL_MACHINE, CURRENT_VERSION, "DisplayVersion") {
        Some(display) => format!("{release} {display}"),
        None => release.into(),
    }
}

/// The version as `10.0.<build>`.
pub fn os_version() -> Option<String> {
    build().map(|build| format!("10.0.{build}"))
}

/// The GPU's maker is not read yet.
pub fn gpu_vendor() -> Option<&'static str> {
    None
}

/// The desktop is Windows', and the session Qt's `windows` platform.
pub fn desktop_session() -> (String, String) {
    ("Windows".into(), "windows".into())
}

/// No report reads the thread list on Windows yet.
pub fn threads() -> String {
    "(not available on this system)\n".into()
}
