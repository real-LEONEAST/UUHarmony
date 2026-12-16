// SPDX-License-Identifier: GPL-3.0-only
// Fallback signaling WebSocket owned by Rust (tokio-tungstenite). It is a dumb
// socket: ArkTS drives the Engine.IO/SignalCore protocol exactly as before; this
// module only opens the socket, queues received frames, and sends queued frames.
// Used only when the ArkTS @ohos.net.webSocket pre-upgrade fails with HTTP 400.
use base64::{engine::general_purpose::STANDARD as B64, Engine};
use futures_util::{SinkExt, StreamExt};
use serde_json::{json, Value};
use std::collections::{HashMap, VecDeque};
use std::sync::{Arc, Mutex, MutexGuard, OnceLock};
use std::time::Duration;
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::tungstenite::http::HeaderValue;
use tokio_tungstenite::tungstenite::protocol::WebSocketConfig;
use tokio_tungstenite::tungstenite::{Error as WsError, Message};
use zeroize::Zeroize;

const MAX_FRAME_BYTES: usize = 1048576;
const MAX_INBOX_ITEMS: usize = 128;
const MAX_CLOSED_HISTORY: usize = 128;
const CONNECT_TIMEOUT: Duration = Duration::from_secs(12);
const SEND_TIMEOUT: Duration = Duration::from_secs(10);
const CLOSE_TIMEOUT: Duration = Duration::from_secs(2);

enum Out {
    Text(String),
    Binary(Vec<u8>),
    Close,
}

enum In {
    Text(String),
    Binary(Vec<u8>),
    Closed,
    Error,
}

struct Status {
    state: u8, // 0 connecting, 1 open, 2 error, 3 closed
    http: u16,
    code: i32,
    detail: &'static str,
}

impl Status {
    fn connecting() -> Self {
        Status {
            state: 0,
            http: 0,
            code: 0,
            detail: "",
        }
    }

    fn name(&self) -> &'static str {
        match self.state {
            0 => "connecting",
            1 => "open",
            2 => "error",
            _ => "closed",
        }
    }
}

struct Handle {
    out: tokio::sync::mpsc::UnboundedSender<Out>,
    cancel: Arc<tokio::sync::Notify>,
    inbox: Arc<Mutex<VecDeque<In>>>,
    status: Arc<Mutex<Status>>,
}

struct Registry {
    active: HashMap<u32, Handle>,
    closed: VecDeque<u32>,
}

impl Registry {
    fn new() -> Self {
        Self {
            active: HashMap::new(),
            closed: VecDeque::new(),
        }
    }
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

fn registry() -> &'static Mutex<Registry> {
    static WS: OnceLock<Mutex<Registry>> = OnceLock::new();
    WS.get_or_init(|| Mutex::new(Registry::new()))
}

fn ensure_crypto_provider() {
    static CRYPTO: OnceLock<()> = OnceLock::new();
    CRYPTO.get_or_init(|| {
        let _ = rustls::crypto::ring::default_provider().install_default();
    });
}

fn valid_open_args(url: &str, token: &str) -> bool {
    let url_ok = (url.starts_with("wss://")
        || url == "ws://127.0.0.1:18763"
        || url.starts_with("ws://127.0.0.1:18763/"))
        && url.len() <= 4096
        && !url.chars().any(char::is_control)
        && !url.contains('@')
        && !url.contains('#');
    let token_ok = !token.is_empty() && token.len() <= 8192 && !token.chars().any(char::is_control);
    url_ok && token_ok
}

fn stop_handle(h: Handle) {
    if lock(&h.status).state == 0 {
        h.cancel.notify_one();
    }
    let _ = h.out.send(Out::Close);
}

fn set_error(status: &Arc<Mutex<Status>>, http: u16, code: i32, detail: &'static str) {
    let mut s = lock(status);
    s.state = 2;
    s.http = http;
    s.code = code;
    s.detail = detail;
}

fn push_inbox(inbox: &Arc<Mutex<VecDeque<In>>>, item: In) -> bool {
    let mut q = lock(inbox);
    if q.len() >= MAX_INBOX_ITEMS {
        return false;
    }
    q.push_back(item);
    true
}

fn classify_error(err: &WsError) -> (u16, &'static str) {
    match err {
        WsError::Http(resp) => (resp.status().as_u16(), "http"),
        WsError::Tls(_) => (0, "tls"),
        WsError::Io(io_err) => {
            if io_err
                .get_ref()
                .and_then(|inner| inner.downcast_ref::<rustls::Error>())
                .is_some()
            {
                return (0, "tls");
            }
            let detail = match io_err.kind() {
                std::io::ErrorKind::TimedOut => "timeout",
                std::io::ErrorKind::ConnectionRefused => "refused",
                std::io::ErrorKind::ConnectionReset
                | std::io::ErrorKind::BrokenPipe
                | std::io::ErrorKind::ConnectionAborted => "reset",
                std::io::ErrorKind::UnexpectedEof => "eof",
                _ => "io",
            };
            (0, detail)
        }
        WsError::Protocol(_) => (0, "protocol"),
        WsError::Url(_) => (0, "url"),
        WsError::Capacity(_) => (0, "limit"),
        _ => (0, "io"),
    }
}

pub fn open(handle: u32, url: &str, token: &str) {
    let old = {
        let mut reg = lock(registry());
        if let Some(pos) = reg.closed.iter().position(|&id| id == handle) {
            reg.closed.remove(pos);
            return;
        }
        reg.active.remove(&handle)
    };
    if let Some(prev) = old {
        stop_handle(prev);
    }

    let inbox = Arc::new(Mutex::new(VecDeque::<In>::new()));
    let status = Arc::new(Mutex::new(Status::connecting()));
    let cancel = Arc::new(tokio::sync::Notify::new());

    if !valid_open_args(url, token) {
        set_error(&status, 0, -1, "invalid");
        lock(registry()).active.insert(
            handle,
            Handle {
                out: dummy_tx(),
                cancel,
                inbox,
                status,
            },
        );
        return;
    }

    let (out_tx, mut out_rx) = tokio::sync::mpsc::unbounded_channel::<Out>();
    lock(registry()).active.insert(
        handle,
        Handle {
            out: out_tx,
            cancel: Arc::clone(&cancel),
            inbox: Arc::clone(&inbox),
            status: Arc::clone(&status),
        },
    );

    let url = url.to_string();
    let mut token = token.to_string();
    std::thread::spawn(move || {
        let rt = match tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
        {
            Ok(r) => r,
            Err(_) => {
                token.zeroize();
                set_error(&status, 0, -1, "io");
                return;
            }
        };
        rt.block_on(async move {
            let mut request = match url.into_client_request() {
                Ok(r) => r,
                Err(_) => {
                    token.zeroize();
                    set_error(&status, 0, -1, "url");
                    return;
                }
            };
            match HeaderValue::from_str(&token) {
                Ok(mut v) => {
                    v.set_sensitive(true);
                    request.headers_mut().insert("X-NRD-AUTH", v);
                    token.zeroize();
                }
                Err(_) => {
                    token.zeroize();
                    set_error(&status, 0, -1, "invalid");
                    return;
                }
            }

            ensure_crypto_provider();
            let mut ws_cfg = WebSocketConfig::default();
            ws_cfg.max_message_size = Some(MAX_FRAME_BYTES);
            ws_cfg.max_frame_size = Some(MAX_FRAME_BYTES);
            ws_cfg.max_write_buffer_size = 2 * MAX_FRAME_BYTES;

            let connect_result = tokio::select! {
                _ = cancel.notified() => {
                    let mut s = lock(&status);
                    s.state = 3;
                    s.detail = "closed";
                    return;
                }
                res = tokio::time::timeout(
                    CONNECT_TIMEOUT,
                    tokio_tungstenite::connect_async_with_config(request, Some(ws_cfg), false),
                ) => res,
            };

            let socket = match connect_result {
                Err(_) => {
                    set_error(&status, 0, 0, "timeout");
                    return;
                }
                Ok(Err(e)) => {
                    let (http, detail) = classify_error(&e);
                    set_error(&status, http, 0, detail);
                    return;
                }
                Ok(Ok((socket, _resp))) => socket,
            };

            {
                let mut s = lock(&status);
                s.state = 1;
                s.http = 101;
                s.code = 0;
                s.detail = "";
            }

            let (mut sink, mut stream) = socket.split();
            loop {
                tokio::select! {
                    incoming = stream.next() => {
                        match incoming {
                            Some(Ok(Message::Text(t))) => {
                                if t.len() > MAX_FRAME_BYTES || !push_inbox(&inbox, In::Text(t)) {
                                    set_error(&status, 0, 0, "limit");
                                    let _ = push_inbox(&inbox, In::Error);
                                    break;
                                }
                            }
                            Some(Ok(Message::Binary(b))) => {
                                if b.len() > MAX_FRAME_BYTES || !push_inbox(&inbox, In::Binary(b)) {
                                    set_error(&status, 0, 0, "limit");
                                    let _ = push_inbox(&inbox, In::Error);
                                    break;
                                }
                            }
                            Some(Ok(Message::Ping(p))) => {
                                match tokio::time::timeout(SEND_TIMEOUT, sink.send(Message::Pong(p))).await {
                                    Err(_) => {
                                        set_error(&status, 0, 0, "send_timeout");
                                        let _ = push_inbox(&inbox, In::Error);
                                        break;
                                    }
                                    Ok(Err(_)) => {
                                        set_error(&status, 0, 0, "send_failed");
                                        let _ = push_inbox(&inbox, In::Error);
                                        break;
                                    }
                                    Ok(Ok(())) => {}
                                }
                            }
                            Some(Ok(Message::Close(_))) | None => {
                                let _ = push_inbox(&inbox, In::Closed);
                                let mut s = lock(&status);
                                if s.state == 1 {
                                    s.state = 3;
                                    s.detail = "closed";
                                }
                                break;
                            }
                            Some(Ok(_)) => {}
                            Some(Err(e)) => {
                                let (http, detail) = classify_error(&e);
                                set_error(&status, http, 0, detail);
                                let _ = push_inbox(&inbox, In::Error);
                                break;
                            }
                        }
                    }
                    outgoing = out_rx.recv() => {
                        match outgoing {
                            Some(Out::Text(t)) => {
                                match tokio::time::timeout(SEND_TIMEOUT, sink.send(Message::Text(t))).await {
                                    Err(_) => {
                                        set_error(&status, 0, 0, "send_timeout");
                                        let _ = push_inbox(&inbox, In::Error);
                                        break;
                                    }
                                    Ok(Err(_)) => {
                                        set_error(&status, 0, 0, "send_failed");
                                        let _ = push_inbox(&inbox, In::Error);
                                        break;
                                    }
                                    Ok(Ok(())) => {}
                                }
                            }
                            Some(Out::Binary(b)) => {
                                match tokio::time::timeout(SEND_TIMEOUT, sink.send(Message::Binary(b))).await {
                                    Err(_) => {
                                        set_error(&status, 0, 0, "send_timeout");
                                        let _ = push_inbox(&inbox, In::Error);
                                        break;
                                    }
                                    Ok(Err(_)) => {
                                        set_error(&status, 0, 0, "send_failed");
                                        let _ = push_inbox(&inbox, In::Error);
                                        break;
                                    }
                                    Ok(Ok(())) => {}
                                }
                            }
                            Some(Out::Close) | None => {
                                let _ = tokio::time::timeout(CLOSE_TIMEOUT, sink.close()).await;
                                let mut s = lock(&status);
                                if s.state == 1 {
                                    s.state = 3;
                                    s.detail = "closed";
                                }
                                break;
                            }
                        }
                    }
                }
            }
            let mut s = lock(&status);
            if s.state == 1 {
                s.state = 3;
                s.detail = "closed";
            }
        });
    });
}

fn dummy_tx() -> tokio::sync::mpsc::UnboundedSender<Out> {
    let (tx, rx) = tokio::sync::mpsc::unbounded_channel::<Out>();
    drop(rx);
    tx
}

pub fn send(handle: u32, kind: &str, data: &str) -> bool {
    if data.len() > 1_500_000 {
        return false;
    }
    let reg = lock(registry());
    let Some(h) = reg.active.get(&handle) else {
        return false;
    };
    let queued = if kind == "binary" {
        match B64.decode(data.as_bytes()) {
            Ok(b) if b.len() <= MAX_FRAME_BYTES => h.out.send(Out::Binary(b)),
            _ => return false,
        }
    } else if data.len() <= MAX_FRAME_BYTES {
        h.out.send(Out::Text(data.to_string()))
    } else {
        return false;
    };
    queued.is_ok()
}

pub fn poll(handle: u32) -> Value {
    let reg = lock(registry());
    let Some(h) = reg.active.get(&handle) else {
        return json!({"status": "none", "http": 0, "code": 0, "detail": "", "frames": []});
    };
    let (state, http, code, detail) = {
        let s = lock(&h.status);
        (s.name(), s.http, s.code, s.detail)
    };
    let mut frames: Vec<Value> = Vec::new();
    {
        let mut q = lock(&h.inbox);
        while let Some(item) = q.pop_front() {
            frames.push(match item {
                In::Text(t) => json!({"type": "text", "text": t}),
                In::Binary(b) => json!({"type": "binary", "base64": B64.encode(b)}),
                In::Closed => json!({"type": "close"}),
                In::Error => json!({"type": "error"}),
            });
        }
    }
    json!({"status": state, "http": http, "code": code, "detail": detail, "frames": frames})
}

pub fn close(handle: u32) {
    let removed = {
        let mut reg = lock(registry());
        let removed = reg.active.remove(&handle);
        if removed.is_none() && !reg.closed.contains(&handle) {
            if reg.closed.len() >= MAX_CLOSED_HISTORY {
                reg.closed.pop_front();
            }
            reg.closed.push_back(handle);
        }
        removed
    };
    if let Some(h) = removed {
        stop_handle(h);
    }
}

pub fn close_all() {
    let handles: Vec<Handle> = {
        let mut reg = lock(registry());
        reg.closed.clear();
        reg.active.drain().map(|(_, h)| h).collect()
    };
    for h in handles {
        stop_handle(h);
    }
}
