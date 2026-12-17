//! The report that the crash handler writes (a fatal signal on Unix, an unhandled exception on
//! Windows) and the next start reads (`stack::read_native`). Written with no allocation: the
//! handler gives a function that writes bytes to its open file.

use crate::crumbs;

/// The most frames kept of a stack.
pub(crate) const MAX_FRAMES: usize = 128;

/// Writes the report of a crash: `signal` is the signal number, or the exception code on
/// Windows (as its signed 32-bit value, so it reads back as an `i32`).
pub(crate) fn write(sink: &mut dyn FnMut(&[u8]), signal: i64, gui_thread: bool, frames: &[u64]) {
    let mut out = Out(sink);
    out.text(b"hyperbox stack 1\nkind signal\nsignal ");
    if signal < 0 {
        out.text(b"-");
    }
    out.dec(signal.unsigned_abs());
    out.text(if gui_thread {
        b"\nthread gui\ntime "
    } else {
        b"\nthread other\ntime "
    });
    out.dec(crumbs::now_ms());
    out.text(b"\n");
    crumbs::each(|at, name| {
        out.text(b"crumb ");
        out.dec(at);
        out.text(b" ");
        out.text(name);
        out.text(b"\n");
    });
    for frame in frames {
        out.text(b"frame ");
        out.hex(*frame);
        out.text(b"\n");
    }
    out.text(b"end\n");
}

/// Numbers as text with no allocation.
struct Out<'a>(&'a mut dyn FnMut(&[u8]));

impl Out<'_> {
    fn text(&mut self, bytes: &[u8]) {
        (self.0)(bytes);
    }

    fn dec(&mut self, mut n: u64) {
        let mut buf = [0u8; 20];
        let mut at = buf.len();
        loop {
            at -= 1;
            buf[at] = b'0' + (n % 10) as u8;
            n /= 10;
            if n == 0 {
                break;
            }
        }
        self.text(&buf[at..]);
    }

    fn hex(&mut self, n: u64) {
        let mut buf = [0u8; 16];
        let mut at = buf.len();
        let mut n = n;
        loop {
            at -= 1;
            buf[at] = b"0123456789abcdef"[(n & 15) as usize];
            n >>= 4;
            if n == 0 {
                break;
            }
        }
        self.text(&buf[at..]);
    }
}
