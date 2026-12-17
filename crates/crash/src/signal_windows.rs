//! Windows: an unhandled exception (an access violation, an illegal instruction, a division by
//! zero, a stack overflow) writes the faulting thread's stack to a file before the process
//! ends. The exception filter runs on the faulting thread, so its stack walk reaches the frame
//! that faulted through the exception dispatcher; the frames before it are cut. The filter then
//! lets the search go on, so Windows Error Reporting still sees the crash.
//!
//! A hung thread cannot be sampled yet: [`sample`] answers `None`.

use std::ffi::c_int;
use std::io;
use std::os::windows::ffi::OsStrExt;
use std::path::Path;
use std::sync::OnceLock;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::time::Duration;

use windows_sys::Win32::Foundation::{
    CloseHandle, EXCEPTION_ACCESS_VIOLATION, EXCEPTION_BREAKPOINT, EXCEPTION_ILLEGAL_INSTRUCTION,
    EXCEPTION_IN_PAGE_ERROR, EXCEPTION_INT_DIVIDE_BY_ZERO, EXCEPTION_PRIV_INSTRUCTION,
    EXCEPTION_STACK_OVERFLOW, GENERIC_WRITE, INVALID_HANDLE_VALUE, STATUS_STACK_BUFFER_OVERRUN,
};
use windows_sys::Win32::Storage::FileSystem::{
    CREATE_ALWAYS, CreateFileW, FILE_ATTRIBUTE_NORMAL, WriteFile,
};
use windows_sys::Win32::System::Diagnostics::Debug::{
    EXCEPTION_POINTERS, SetUnhandledExceptionFilter,
};
use windows_sys::Win32::System::Threading::GetCurrentThreadId;

use crate::report::{self, MAX_FRAMES};
use crate::unwind;

/// `EXCEPTION_CONTINUE_SEARCH`: the next filter, then Windows Error Reporting, handles it.
const CONTINUE_SEARCH: i32 = 0;

/// The report file as a NUL-terminated UTF-16 path.
static PATH: OnceLock<Vec<u16>> = OnceLock::new();
static CRASHING: AtomicBool = AtomicBool::new(false);
/// The watched thread's ID, 0 before [`watch_thread`].
static WATCHED: AtomicU32 = AtomicU32::new(0);

/// The name of a fatal exception, as reports name it.
pub fn signal_name(signal: c_int) -> Option<&'static str> {
    let name = match signal {
        EXCEPTION_ACCESS_VIOLATION => "EXCEPTION_ACCESS_VIOLATION",
        EXCEPTION_IN_PAGE_ERROR => "EXCEPTION_IN_PAGE_ERROR",
        EXCEPTION_ILLEGAL_INSTRUCTION => "EXCEPTION_ILLEGAL_INSTRUCTION",
        EXCEPTION_PRIV_INSTRUCTION => "EXCEPTION_PRIV_INSTRUCTION",
        EXCEPTION_INT_DIVIDE_BY_ZERO => "EXCEPTION_INT_DIVIDE_BY_ZERO",
        EXCEPTION_STACK_OVERFLOW => "EXCEPTION_STACK_OVERFLOW",
        EXCEPTION_BREAKPOINT => "EXCEPTION_BREAKPOINT",
        STATUS_STACK_BUFFER_OVERRUN => "STATUS_STACK_BUFFER_OVERRUN",
        _ => return None,
    };
    Some(name)
}

/// Whether the calling thread is the one [`watch_thread`] named.
pub fn on_watched_thread() -> bool {
    let watched = WATCHED.load(Ordering::Acquire);
    // SAFETY: GetCurrentThreadId has no preconditions.
    watched != 0 && watched == unsafe { GetCurrentThreadId() }
}

/// Writes the stack of an unhandled exception to `path` from now on. Call once, early in
/// `main`.
pub fn install(path: &Path) -> io::Result<()> {
    let wide: Vec<u16> = path.as_os_str().encode_wide().chain([0]).collect();
    if PATH.set(wide).is_err() {
        return Ok(());
    }
    // SAFETY: installs a filter with the expected signature; it lives as long as the process.
    unsafe { SetUnhandledExceptionFilter(Some(on_crash)) };
    Ok(())
}

/// Names the calling thread as the GUI thread of reports. Call it from that thread.
pub fn watch_thread() -> io::Result<()> {
    // SAFETY: GetCurrentThreadId has no preconditions.
    WATCHED.store(unsafe { GetCurrentThreadId() }, Ordering::Release);
    Ok(())
}

/// A hung thread's stack: not on Windows yet.
pub fn sample(_wait: Duration) -> Option<Vec<u64>> {
    None
}

unsafe extern "system" fn on_crash(info: *const EXCEPTION_POINTERS) -> i32 {
    // A second exception (in this filter, or on another thread at the same time) leaves the
    // first report as it is.
    if !CRASHING.swap(true, Ordering::AcqRel) {
        // SAFETY: Windows passes valid exception pointers to the filter.
        let (code, pc) = unsafe {
            let record = &*(*info).ExceptionRecord;
            (record.ExceptionCode, record.ExceptionAddress as u64)
        };
        write_report(code, pc);
    }
    CONTINUE_SEARCH
}

fn write_report(code: i32, pc: u64) {
    let Some(path) = PATH.get() else {
        return;
    };
    let mut frames = [0u64; MAX_FRAMES];
    let len = unwind::here(&mut frames);
    // The filter's own frames and the dispatcher's come first: start at the faulting address.
    let start = frames[..len].iter().position(|&ip| ip == pc).unwrap_or(0);
    // SAFETY: a NUL-terminated path; no security attributes, no template.
    let file = unsafe {
        CreateFileW(
            path.as_ptr(),
            GENERIC_WRITE,
            0,
            std::ptr::null(),
            CREATE_ALWAYS,
            FILE_ATTRIBUTE_NORMAL,
            std::ptr::null_mut(),
        )
    };
    if file == INVALID_HANDLE_VALUE {
        return;
    }
    report::write(
        &mut |mut bytes: &[u8]| {
            while !bytes.is_empty() {
                let mut written = 0u32;
                let chunk = bytes.len().min(u32::MAX as usize) as u32;
                // SAFETY: writes from a valid slice to the file opened above.
                let ok = unsafe {
                    WriteFile(
                        file,
                        bytes.as_ptr(),
                        chunk,
                        &mut written,
                        std::ptr::null_mut(),
                    )
                };
                if ok == 0 || written == 0 {
                    return;
                }
                bytes = &bytes[written as usize..];
            }
        },
        i64::from(code),
        on_watched_thread(),
        &frames[start..len],
    );
    // SAFETY: closes the file opened above.
    unsafe { CloseHandle(file) };
}
