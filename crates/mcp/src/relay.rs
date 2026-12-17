//! `hyperbox mcp --key <key>`: the command an agent runs. It speaks MCP on its standard input and
//! output and relays both ways to the running Hyperbox's agent socket. When no Hyperbox runs,
//! it starts one in the background and waits for it. The key goes only to the socket: never to
//! a log or an error text.

use std::io::{BufRead, BufReader, Read, Write};
/// The connection to Hyperbox: a Unix socket, or on Windows a named pipe opened as a file.
#[cfg(unix)]
type Stream = std::os::unix::net::UnixStream;
#[cfg(windows)]
type Stream = std::fs::File;
use std::path::Path;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

#[cfg(unix)]
use hyperbox_core::ipc::SocketPath;

use crate::server::{BAD_KEY, HELLO, OFF, OK, SOCKET};

/// How long the relay waits for a Hyperbox it started.
const START_WAIT: Duration = Duration::from_secs(60);

/// The key from `mcp --key <key>` (or `--key=<key>`) in the arguments after the binary.
pub fn key_argument(args: &[String]) -> Option<String> {
    let mut args = args.iter();
    while let Some(arg) = args.next() {
        if arg == "--key" {
            return args.next().cloned();
        }
        if let Some(key) = arg.strip_prefix("--key=") {
            return Some(key.to_owned());
        }
    }
    None
}

/// Runs the relay; the exit code. `start`: the command that starts Hyperbox in the background.
pub fn run(home: &Path, key: &str, start: Command) -> i32 {
    match relay(home, key, start) {
        Ok(()) => 0,
        Err(text) => {
            eprintln!("hyperbox mcp: {text}");
            1
        }
    }
}

fn relay(home: &Path, key: &str, start: Command) -> Result<(), String> {
    let stream = connect(home, start)?;
    let mut hello = stream
        .try_clone()
        .map_err(|e| format!("Hyperbox did not answer: {e}"))?;
    hello
        .write_all(format!("{HELLO} {key}\n").as_bytes())
        .map_err(|e| format!("Hyperbox did not answer: {e}"))?;
    let mut answer = String::new();
    BufReader::new(
        stream
            .try_clone()
            .map_err(|e| format!("Hyperbox did not answer: {e}"))?,
    )
    .take(64)
    .read_line(&mut answer)
    .map_err(|e| format!("Hyperbox did not answer: {e}"))?;
    match answer.trim_end() {
        OK => {}
        OFF => {
            return Err(
                "agent access is off. Turn on “Allow agents to connect” in Hyperbox › \
                 Settings › AI, then start the agent again."
                    .into(),
            );
        }
        BAD_KEY => {
            return Err(
                "Hyperbox does not know this key: it is wrong, or the agent was \
                 removed or got a new key. Make a new command in Hyperbox › Settings › AI."
                    .into(),
            );
        }
        _ => return Err("Hyperbox did not answer as expected.".into()),
    }
    forward(stream)
}

/// The agent's input to Hyperbox, and Hyperbox's output to the agent, until Hyperbox ends the
/// session. When the agent closes its input, the relay closes its direction of the socket, and
/// Hyperbox answers what it has, then ends.
#[cfg(unix)]
fn forward(stream: Stream) -> Result<(), String> {
    let mut to_hyperbox = stream
        .try_clone()
        .map_err(|e| format!("Hyperbox did not answer: {e}"))?;
    std::thread::spawn(move || {
        let _ = std::io::copy(&mut std::io::stdin().lock(), &mut to_hyperbox);
        let _ = to_hyperbox.shutdown(std::net::Shutdown::Write);
    });
    let mut from_hyperbox = stream;
    let mut out = std::io::stdout().lock();
    let mut buffer = [0u8; 16 * 1024];
    loop {
        match from_hyperbox.read(&mut buffer) {
            Ok(0) => return Ok(()),
            Ok(n) => {
                if out
                    .write_all(&buffer[..n])
                    .and_then(|()| out.flush())
                    .is_err()
                {
                    return Ok(());
                }
            }
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => {}
            Err(e) => return Err(format!("the connection to Hyperbox ended: {e}")),
        }
    }
}

/// The same on Windows, where a pipe cannot close one direction. MCP runs as one JSON-RPC message
/// per line, so the relay counts the agent's requests and Hyperbox's answers; once the agent's
/// input is closed and every request has its answer, the relay ends, and its end of the pipe
/// with it.
#[cfg(windows)]
fn forward(stream: Stream) -> Result<(), String> {
    use std::sync::Arc;
    use std::sync::atomic::{AtomicBool, AtomicI64, Ordering};

    let pending = Arc::new(AtomicI64::new(0));
    let closed = Arc::new(AtomicBool::new(false));
    let mut to_hyperbox = stream
        .try_clone()
        .map_err(|e| format!("Hyperbox did not answer: {e}"))?;
    {
        let (pending, closed) = (Arc::clone(&pending), Arc::clone(&closed));
        std::thread::spawn(move || {
            let mut input = std::io::stdin().lock();
            let mut line = Vec::new();
            loop {
                line.clear();
                match input.read_until(b'\n', &mut line) {
                    Ok(0) | Err(_) => break,
                    Ok(_) => {
                        pending.fetch_add(requests(&line), Ordering::AcqRel);
                        if to_hyperbox.write_all(&line).is_err() {
                            break;
                        }
                    }
                }
            }
            closed.store(true, Ordering::Release);
            if pending.load(Ordering::Acquire) <= 0 {
                std::process::exit(0);
            }
        });
    }
    let mut from_hyperbox = BufReader::new(stream);
    let mut out = std::io::stdout().lock();
    let mut line = Vec::new();
    loop {
        line.clear();
        match from_hyperbox.read_until(b'\n', &mut line) {
            Ok(0) => return Ok(()),
            Ok(_) => {
                if out.write_all(&line).and_then(|()| out.flush()).is_err() {
                    return Ok(());
                }
                pending.fetch_sub(answers(&line), Ordering::AcqRel);
                // The count after the input closed: a request can come in between.
                if closed.load(Ordering::Acquire) && pending.load(Ordering::Acquire) <= 0 {
                    return Ok(());
                }
            }
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => {}
            Err(e) => return Err(format!("the connection to Hyperbox ended: {e}")),
        }
    }
}

/// The JSON-RPC messages of one line (one message, or a batch).
#[cfg(any(windows, test))]
fn messages(line: &[u8]) -> Vec<serde_json::Value> {
    match serde_json::from_slice(line) {
        Ok(serde_json::Value::Array(batch)) => batch,
        Ok(message) => vec![message],
        Err(_) => Vec::new(),
    }
}

/// How many requests a line holds: messages with a method and an id (a notification has none).
#[cfg(any(windows, test))]
fn requests(line: &[u8]) -> i64 {
    messages(line)
        .iter()
        .filter(|m| m.get("method").is_some() && m.get("id").is_some())
        .count() as i64
}

/// How many answers a line holds: messages with an id and no method.
#[cfg(any(windows, test))]
fn answers(line: &[u8]) -> i64 {
    messages(line)
        .iter()
        .filter(|m| m.get("method").is_none() && m.get("id").is_some())
        .count() as i64
}

#[cfg(unix)]
fn open(home: &Path) -> Result<impl FnMut() -> Option<Stream>, String> {
    let endpoint =
        SocketPath::new(home, SOCKET).map_err(|e| format!("the profile's folder: {e}"))?;
    Ok(move || Stream::connect(&endpoint.path).ok())
}

/// The pipe opens as a file. A pipe whose instances are all in use opens on a later try.
#[cfg(windows)]
fn open(home: &Path) -> Result<impl FnMut() -> Option<Stream>, String> {
    let name = hyperbox_core::ipc::pipe_name(home, SOCKET);
    Ok(move || {
        std::fs::OpenOptions::new()
            .read(true)
            .write(true)
            .open(&name)
            .ok()
    })
}

fn connect(home: &Path, mut start: Command) -> Result<Stream, String> {
    std::fs::create_dir_all(home).map_err(|e| format!("the profile's folder: {e}"))?;
    let mut open = open(home)?;
    if let Some(stream) = open() {
        return Ok(stream);
    }
    start
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("Hyperbox is not running, and it did not start: {e}"))?;
    let deadline = Instant::now() + START_WAIT;
    loop {
        if let Some(stream) = open() {
            return Ok(stream);
        }
        if Instant::now() > deadline {
            return Err(
                "Hyperbox did not start in time. Open Hyperbox, then start the agent \
                 again."
                    .into(),
            );
        }
        std::thread::sleep(Duration::from_millis(100));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_relay_counts_requests_and_answers() {
        let request = br#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#;
        let notice = br#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#;
        let answer = br#"{"jsonrpc":"2.0","id":1,"result":{}}"#;
        let error = br#"{"jsonrpc":"2.0","id":2,"error":{"code":-1,"message":"x"}}"#;
        let batch =
            br#"[{"jsonrpc":"2.0","id":3,"method":"a"},{"jsonrpc":"2.0","id":4,"method":"b"}]"#;
        assert_eq!((requests(request), answers(request)), (1, 0));
        assert_eq!((requests(notice), answers(notice)), (0, 0));
        assert_eq!((requests(answer), answers(answer)), (0, 1));
        assert_eq!((requests(error), answers(error)), (0, 1));
        assert_eq!(requests(batch), 2);
        assert_eq!((requests(b"not json\n"), answers(b"not json\n")), (0, 0));
    }

    #[test]
    fn the_key_comes_from_either_spelling() {
        let args = |list: &[&str]| list.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        assert_eq!(
            key_argument(&args(&["mcp", "--key", "hbk_a"])),
            Some("hbk_a".into())
        );
        assert_eq!(
            key_argument(&args(&["mcp", "--key=hbk_b"])),
            Some("hbk_b".into())
        );
        assert_eq!(key_argument(&args(&["mcp"])), None);
    }
}
