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

/// The maker of the GPU that drives the main display, from its PCI vendor ID (the adapter's
/// `PCI\VEN_10DE&DEV_…`): `nvidia`, `amd`, `intel` or `other`.
pub fn gpu_vendor() -> Option<&'static str> {
    use windows_sys::Win32::Graphics::Gdi::{
        DISPLAY_DEVICE_PRIMARY_DEVICE, DISPLAY_DEVICEW, EnumDisplayDevicesW,
    };
    let mut device = DISPLAY_DEVICEW {
        cb: size_of::<DISPLAY_DEVICEW>() as u32,
        ..Default::default()
    };
    for index in 0.. {
        // SAFETY: a buffer of the size `cb` gives; a null name lists the adapters.
        if unsafe { EnumDisplayDevicesW(std::ptr::null(), index, &mut device, 0) } == 0 {
            return None;
        }
        if device.StateFlags & DISPLAY_DEVICE_PRIMARY_DEVICE != 0 {
            let end = device.DeviceID.iter().position(|&c| c == 0).unwrap_or(128);
            return Some(vendor_name(&String::from_utf16_lossy(
                &device.DeviceID[..end],
            )));
        }
    }
    None
}

fn vendor_name(device_id: &str) -> &'static str {
    let vendor = device_id
        .to_ascii_uppercase()
        .split_once("VEN_")
        .map(|(_, rest)| rest.chars().take(4).collect::<String>());
    match vendor.as_deref() {
        Some("10DE") => "nvidia",
        Some("1002") => "amd",
        Some("8086") => "intel",
        _ => "other",
    }
}

/// The desktop is Windows', and the session Qt's `windows` platform.
pub fn desktop_session() -> (String, String) {
    ("Windows".into(), "windows".into())
}

/// No report reads the thread list on Windows yet.
pub fn threads() -> String {
    "(not available on this system)\n".into()
}

#[cfg(test)]
mod tests {
    #[test]
    fn the_vendor_comes_from_the_pci_id() {
        use super::vendor_name;
        assert_eq!(
            vendor_name(r"PCI\VEN_10DE&DEV_2684&SUBSYS_16F31043"),
            "nvidia"
        );
        assert_eq!(vendor_name(r"pci\ven_1002&dev_744c"), "amd");
        assert_eq!(vendor_name(r"PCI\VEN_8086&DEV_A7A0"), "intel");
        // The VM's basic display adapter.
        assert_eq!(vendor_name(r"ROOT\BasicDisplay"), "other");
    }
}
