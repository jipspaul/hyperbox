# 0028: The Windows platform layer and the build from Linux

Date: 2026-12-16. Status: accepted. Extends 0005 (system theme), 0009 (launcher), 0010 (notifications), 0017 (distribution; replaces its "builds run on each system" for Windows), 0021 (the macOS layer, the same pattern).

## Context
The owner asked what Windows needs, then asked to build it (2026-12-16) and to test it as a person who downloads `Setup.exe`, not on a Windows build machine. 0017 said Windows builds on Windows, because Qt WebEngine needs MSVC there. WebEngine is gone (0022), and the rest of the app is Rust, C++ through cxx-qt, and C (SQLite, litehtml, ring).

## Decision

### The build: cross from Linux
- Rust's `x86_64-pc-windows-msvc` target, with `clang-cl`, `lld-link` and the Windows SDK and MSVC libraries that `cargo-xwin` downloads. The app links the MSVC C++ runtime, as Qt for Windows does.
- Qt 6.12 for Windows (MSVC), from Qt's online repository, beside the Linux Qt of the same version. cxx-qt finds Qt through `qmake`: a `qmake-cross` script answers with the Linux tools (`QT_HOST_LIBEXECS`: moc, rcc, qmlcachegen) and the Windows headers, libraries, plugins and QML modules (`QT_INSTALL_*`). `rcc` runs with `--no-zstd`: Qt for Windows has no zstd.
- `packaging/windows/cross-setup.sh` makes the toolchain, `packaging/windows/deploy.py` puts Qt next to the binary (as `windeployqt` does, which is a Windows program), and `packaging/windows/build.sh` makes the release with `vpk [win] pack`.
- The Windows VM is a person's PC: it installs and runs the release; it builds nothing.

### The platform layer
One choice per concern, behind the interfaces that Linux and macOS use. Windows code is in `windows` modules (`crates/desktop/src/windows`, `crates/app/src/platform/windows.rs`); the Win32 calls go through `windows-sys`, the toasts through the `windows` crate (WinRT).

| Concern | Windows |
| --- | --- |
| Secrets (`SystemSecrets`) | `Credentials`: one generic credential per secret in the Credential Manager, named `<app ID>/<account id>/<kind>`, kept on this PC (`CRED_PERSIST_LOCAL_MACHINE`). A credential holds at most 2,560 bytes: a longer secret (a Microsoft refresh token can be) is split into parts. |
| Owner-only files | `hyperbox_core::private_fs`: a file in the person's profile inherits its owner-only access list, so Windows sets no mode. |
| One instance (0009) | The profile lock is a lock file (`launcher.lock`, `LockFileEx`): Windows cannot lock a folder. A second start sends its launch (the same payload as the Unix socket) over a local named pipe (`ipc::pipe_name`). |
| Agents (0023) | The agents' socket is a local named pipe: remote clients refused, the key checked as on Unix. |
| Tray (0009) | The notification-area icon (`Shell_NotifyIcon`, `cpp/taskbar.cpp`): the brand glyph in the taskbar's color (white or black, from `SystemUsesLightTheme`), the inbox state as its tooltip, a click shows or hides the window, a native menu with Open, New message and Quit. The window hides on close while it shows, as on Linux. |
| New-mail count | An overlay icon on the taskbar button (`ITaskbarList3`), put back each time the button is made again. |
| Notifications (0010) | Toasts (`Windows.UI.Notifications`) under the app's identity (AppUserModelID = the app ID; its name and icon in `HKCU\Software\Classes\AppUserModelId`). A toast's tag is its number, so a replace and a close work as on Linux. |
| Appearance (0005) | Light or dark (`AppsUseLightTheme`), the accent (DWM `AccentColor`), "Animation effects" for reduced motion; the registry keys are watched. |
| Start at login | The `Run` key, with `--background`. |
| `mailto:` | Registered for Default apps (`RegisteredApplications`, a `Capabilities` key, a class); Windows lets only its Settings make an app the default, so Hyperbox opens that page. The app's link scheme (`hyperbox:`) is registered too. |
| Registrations | Written at each start (so an update or a move points to the new path), removed before an uninstall (Velopack's hook). |
| Crash reports (0018) | An unhandled-exception filter writes the same report file as the Unix signal handler (`crash/src/report.rs`). Hang stacks are not sampled yet. |
| AI runs (0024) | A job object ends the backend's whole process tree; no console window opens. |
| Relative times | ICU's C API on every system: Windows ships ICU (`icu.dll`, Windows 10 1903 and later) with the C API only. |
| Controls style | Fusion, as on Linux: Qt's Windows styles draw the stock controls in the system's look and need Qt Widgets in the package. |
| Media previews | Windows Media Foundation, not FFmpeg (60 MB of DLLs). |

- **The release is a GUI program** (`windows_subsystem = "windows"`): no console window. Its standard handles still reach a parent that gives it pipes (`hyperbox mcp`). A debug build keeps its console.
- **The icon** is `IDI_ICON1` in the executable (`crates/desktop/data/icons/windows/hyperbox.ico`, from the brand PNGs): Explorer, the taskbar and Qt's windows show it. A dev profile gets the dev icon.
- **The oldest Windows** is Windows 10 1903 (the system ICU).

## Consequences
- A Windows release needs no Windows machine; the release workflow can build it in the Linux job's image.
- Code signing is still open: without a certificate (Azure Trusted Signing), SmartScreen warns before the first start.
- Not yet on Windows: hang stacks, the accounts of other mail apps (0027), the terminal for a text editor that needs one, the metered-connection check. Each falls back to the "nothing here" path that a desktop without it takes.
