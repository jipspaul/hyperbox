//! `Platform`: a QML singleton with the operating system's choices, read from
//! [`crate::platform::current`], so QML never asks `Qt.platform.os` for them. `Qt.platform.os`
//! stays for the windowing system only (a saved window position on Wayland, the offscreen test
//! platform).

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
        include!("cxx-qt-lib/qqmlapplicationengine.h");
        type QQmlApplicationEngine = cxx_qt_lib::QQmlApplicationEngine;
        include!("quit.h");
        /// Qt's own quit: what `Qt.quit()` does.
        pub fn hyperbox_app_qt_quit();
        /// Ends the event loop when a component of `engine` fails to load (`quit.cpp`).
        pub fn hyperbox_app_exit_on_failed_load(engine: Pin<&mut QQmlApplicationEngine>);
    }

    extern "RustQt" {
        #[qobject]
        #[qml_element]
        #[qml_singleton]
        /// The system draws the app's menu bar (macOS): Main makes MacMenuBar.
        #[qproperty(bool, native_menu_bar, READ, CONSTANT, cxx_name = "nativeMenuBar")]
        /// The window's content can run under the system's title bar, which keeps only its
        /// buttons (macOS): WindowChrome then makes the title bar's work the app's.
        #[qproperty(
            bool,
            content_under_title_bar,
            READ,
            CONSTANT,
            cxx_name = "contentUnderTitleBar"
        )]
        /// The menu word for a new message: "Compose", or "New Message" where the system's
        /// menus say so.
        #[qproperty(QString, compose_word, READ, CONSTANT, cxx_name = "composeWord")]
        /// The system's name for reports ("Fedora Linux 43", "macOS 26.1").
        #[qproperty(QString, system_name, READ, CONSTANT, cxx_name = "systemName")]
        /// What About calls a release install that updates itself ("AppImage", "macOS app").
        #[qproperty(QString, install_label, READ, CONSTANT, cxx_name = "installLabel")]
        /// The person chooses whether the tray item shows (the macOS menu bar).
        #[qproperty(bool, tray_optional, READ, CONSTANT, cxx_name = "trayOptional")]
        type Platform = super::PlatformRust;

        /// Ends the app at the end of the quit flow (Main's `quitApp`). In place of `Qt.quit()`:
        /// on macOS that goes through the system, which asks Hyperbox to quit again while it
        /// waits for the flow's answer, and the app never ended from a hidden start.
        #[qinvokable]
        fn quit(self: &Platform);
        /// The quit flow did not end the app (the person kept working at its question): a quit
        /// from the system that waits for the flow gets its answer, no.
        #[qinvokable]
        #[cxx_name = "cancelQuit"]
        fn cancel_quit(self: &Platform);
        /// The main window's flags changed: its content moved under the title bar or out of it.
        #[qinvokable]
        #[cxx_name = "titleBarChanged"]
        fn title_bar_changed(self: &Platform);
        /// What a double click on the window's top edge does: "zoom", "minimize" or "none".
        #[qinvokable]
        #[cxx_name = "titleBarDoubleClick"]
        fn title_bar_double_click(self: &Platform) -> QString;
    }
}

use cxx_qt_lib::QString;

pub struct PlatformRust {
    native_menu_bar: bool,
    content_under_title_bar: bool,
    compose_word: QString,
    system_name: QString,
    install_label: QString,
    tray_optional: bool,
}

impl qobject::Platform {
    fn quit(&self) {
        crate::platform::current().quit();
    }

    fn cancel_quit(&self) {
        crate::platform::current().cancel_quit();
    }

    fn title_bar_changed(&self) {
        crate::platform::current().title_bar_changed();
    }

    fn title_bar_double_click(&self) -> QString {
        use crate::platform::TitleBarClick;
        QString::from(match crate::platform::current().title_bar_double_click() {
            TitleBarClick::Nothing => "none",
            TitleBarClick::Zoom => "zoom",
            TitleBarClick::Minimize => "minimize",
        })
    }
}

impl Default for PlatformRust {
    fn default() -> Self {
        let platform = crate::platform::current();
        Self {
            native_menu_bar: platform.native_menu_bar(),
            content_under_title_bar: platform.content_under_title_bar(),
            compose_word: QString::from(platform.compose_word()),
            system_name: QString::from(hyperbox_desktop::info::os_name().as_str()),
            install_label: QString::from(platform.install_label()),
            tray_optional: platform.tray_optional(),
        }
    }
}
