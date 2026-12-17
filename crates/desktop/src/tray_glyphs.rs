//! The tray glyph in white, one PNG per size (16, 20, 22, 24, 32, 40, 44, 48 and 64 px), for
//! the Linux tray (StatusNotifierItem pixmaps) and the Windows notification area. A light panel
//! or taskbar gets it in black: the coverage (alpha) stays, the color changes.

/// The size in px of each PNG in [`WAITS`] and [`CLEAR`].
pub const SIZES: [u32; 9] = [16, 20, 22, 24, 32, 40, 44, 48, 64];

/// The white glyph, one pixmap per size, for a bar without the icon name (the app is not
/// installed, or the bar takes pixmaps only); `crates/desktop/data/icons/build.py` makes them
/// from the brand files: the flat glyph below 20 px, the depth glyph from 20 px.
pub const WAITS: [&[u8]; 9] = [
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-waits-16.png"),
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-waits-20.png"),
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-waits-22.png"),
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-waits-24.png"),
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-waits-32.png"),
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-waits-40.png"),
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-waits-44.png"),
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-waits-48.png"),
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-waits-64.png"),
];
pub const CLEAR: [&[u8]; 9] = [
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-clear-16.png"),
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-clear-20.png"),
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-clear-22.png"),
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-clear-24.png"),
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-clear-32.png"),
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-clear-40.png"),
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-clear-44.png"),
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-clear-48.png"),
    include_bytes!("../../ui/images/tray/email.hyperbox.Hyperbox-tray-clear-64.png"),
];
