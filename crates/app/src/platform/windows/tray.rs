//! The notification-area icon on Windows, the Windows form of the tray (`crate::tray`): the
//! brand's glyph (paper in the box while mail waits) in the taskbar's color, the inbox state as
//! its tooltip, a click shows or hides the window, and its menu opens the window, starts a new
//! message or quits. The new-mail count is an overlay on the taskbar button (`cpp/taskbar.cpp`).

use std::sync::OnceLock;

use cxx_qt::CxxQtThread;
use cxx_qt_lib::QString;
use hyperbox_desktop::tray_glyphs::{CLEAR, SIZES, WAITS};
use windows_sys::Win32::UI::WindowsAndMessaging::{GetSystemMetrics, SM_CXSMICON};

use super::ffi;
use crate::tray::qobject::Tray;
use crate::tray::{Action, Icon, TrayBackend, Words};

/// The choices' tags (cpp/taskbar.cpp).
const TOGGLE: u8 = 0;
const OPEN: u8 = 1;
const COMPOSE: u8 = 2;
const QUIT: u8 = 3;

static TRAY: OnceLock<CxxQtThread<Tray>> = OnceLock::new();

fn on_action(tag: u8) {
    let Some(tray) = TRAY.get() else { return };
    let action = match tag {
        TOGGLE => Action::Toggle,
        OPEN => Action::Open,
        COMPOSE => Action::Compose,
        QUIT => Action::Quit,
        _ => return,
    };
    let _ = tray.queue(move |tray| tray.chose(action));
}

/// The glyph at the notification area's icon size (16 px at 100%, 24 at 150%, 32 at 200%): the
/// smallest PNG that is not smaller.
fn glyph(mail_waits: bool) -> &'static [u8] {
    // SAFETY: a plain query, no preconditions.
    let size = unsafe { GetSystemMetrics(SM_CXSMICON) }.max(16) as u32;
    let at = SIZES
        .iter()
        .position(|s| *s >= size)
        .unwrap_or(SIZES.len() - 1);
    if mail_waits { WAITS[at] } else { CLEAR[at] }
}

#[derive(Default)]
pub struct NotificationArea {
    started: bool,
    title: String,
    mail_waits: bool,
    state: String,
}

impl NotificationArea {
    fn show(&self) {
        let tip = if self.state.is_empty() {
            self.title.clone()
        } else {
            format!("{}\n{}", self.title, self.state)
        };
        ffi::hyperbox_app_tray_show(glyph(self.mail_waits), &QString::from(&tip));
    }
}

impl TrayBackend for NotificationArea {
    fn start(&mut self, tray: CxxQtThread<Tray>, words: Words, icon: Icon) -> bool {
        let _ = TRAY.set(tray);
        self.title = words.title;
        self.mail_waits = icon.mail_waits;
        self.show();
        self.started = ffi::hyperbox_app_tray_start(
            &QString::from(&words.open),
            &QString::from(&words.compose),
            &QString::from(&words.quit),
            on_action,
        );
        self.started
    }

    /// The glyph follows `mail_waits`; its color follows the taskbar, not the app.
    fn set_icon(&mut self, icon: Icon) {
        self.mail_waits = icon.mail_waits;
        if self.started {
            self.show();
        }
    }

    fn set_badge(&mut self, count: u32) {
        ffi::hyperbox_app_taskbar_badge(count, &QString::from(count.to_string().as_str()));
    }

    /// The tooltip's second line: "3 new in Unified Inbox", "Inbox clear".
    fn set_status(&mut self, state: &QString, _description: &QString) {
        self.state = state.to_string();
        if self.started {
            self.show();
        }
    }
}
