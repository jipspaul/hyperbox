//! Systems that do not have their own choices yet (the BSDs): Qt's defaults, and the trait's
//! bodies for everything else.

use super::Platform;

pub struct QtDefaults;

impl Platform for QtDefaults {
    fn qt_platform_theme(&self) -> Option<&'static str> {
        None
    }

    /// No release package updates itself here yet; About never shows this word.
    fn install_label(&self) -> &'static str {
        "self-updating app"
    }

    /// Usage data has no name for these systems: they count with Linux, the nearest.
    fn analytics_os(&self) -> hyperbox_analytics::Os {
        hyperbox_analytics::Os::Linux
    }

    fn analytics_install(&self) -> hyperbox_analytics::Install {
        hyperbox_analytics::Install::Source
    }
}
