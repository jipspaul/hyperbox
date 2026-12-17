//! Energy saver (battery saver) stands in for the Linux power-saver profile: the background
//! calendar sync and attachment prefetch wait while it is on. Windows reports it in the power
//! status, which is read every 30 seconds: a notification of its changes needs a window.

use std::time::Duration;

use windows_sys::Win32::System::Power::{GetSystemPowerStatus, SYSTEM_POWER_STATUS};

/// How often the status is read.
const EVERY: Duration = Duration::from_secs(30);

fn saver_on() -> bool {
    // SAFETY: a zeroed struct is valid to fill.
    let mut status: SYSTEM_POWER_STATUS = unsafe { std::mem::zeroed() };
    // SAFETY: fills the struct, no other effect.
    let read = unsafe { GetSystemPowerStatus(&mut status) };
    read != 0 && status.SystemStatusFlag == 1
}

/// Reports the state now and at each change, for the life of the runtime.
pub async fn watch_power_saver(changed: impl Fn(bool) + Send) {
    let mut last = saver_on();
    changed(last);
    loop {
        tokio::time::sleep(EVERY).await;
        let now = saver_on();
        if now != last {
            last = now;
            changed(now);
        }
    }
}
