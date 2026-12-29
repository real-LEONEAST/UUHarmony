// SPDX-License-Identifier: GPL-3.0-only
// Fallback signaling WebSocket owned by Rust (reqwest HTTP/1.1 upgrade with dual
// system + Mozilla CA roots + tokio-tungstenite frame codec). It is a dumb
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
use tokio_tungstenite::tungstenite::Message;
use crate::signal_ws_error::classify_error_with_alert;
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
    close_code: Option<u16>,
    detail: &'static str,
    alert: &'static str,
    dir: &'static str,
}

impl Status {
    fn connecting() -> Self {
        Status {
            state: 0,
            http: 0,
            code: 0,
            close_code: None,
            detail: "",
            alert: "",
            dir: "",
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

fn set_error(
    status: &Arc<Mutex<Status>>,
    http: u16,
    code: i32,
    detail: &'static str,
    alert: &'static str,
    dir: &'static str,
) {
    let mut s = lock(status);
    s.state = 2;
    s.http = http;
    s.code = code;
    s.detail = detail;
    s.alert = alert;
    s.dir = dir;
}

fn push_inbox(inbox: &Arc<Mutex<VecDeque<In>>>, item: In) -> bool {
    let mut q = lock(inbox);
    if q.len() >= MAX_INBOX_ITEMS {
        return false;
    }
    q.push_back(item);
    true
}

fn set_send_error(
    status: &Arc<Mutex<Status>>,
    error: &tokio_tungstenite::tungstenite::Error,
    secure: bool,
    dir: &'static str,
) {
    let (http, detail, alert) = classify_error_with_alert(error, secure);
    set_error(status, http, 0, if detail == "io" { "send_failed" } else { detail }, alert, dir);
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
        set_error(&status, 0, -1, "invalid", "", "connect");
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

    let secure = url.starts_with("wss://");
    let mut url = url.to_string();
    let mut token = token.to_string();
    std::thread::spawn(move || {
        let rt = match tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
        {
            Ok(r) => r,
            Err(_) => {
                url.zeroize();
                token.zeroize();
                set_error(&status, 0, -1, "io", "", "connect");
                return;
            }
        };
        rt.block_on(async move {
            let mut request = match url.as_str().into_client_request() {
                Ok(r) => {
                    url.zeroize();
                    r
                }
                Err(_) => {
                    url.zeroize();
                    token.zeroize();
                    set_error(&status, 0, -1, "url", "", "connect");
                    return;
                }
            };
            match HeaderValue::from_str(&token) {
                Ok(mut v) => {
                    v.set_sensitive(true);
                    request.headers_mut().insert("X-NRD-AUTH", v);
                    request.headers_mut().insert(
                        "X-NRD-CONTROLLING",
                        HeaderValue::from_static(crate::signal::SIGNAL_HEADER_CONTROLLING),
                    );
                    request.headers_mut().insert(
                        "streamer_version",
                        HeaderValue::from_static(crate::signal::SIGNAL_HEADER_STREAMER_VERSION),
                    );
                    request.headers_mut().insert(
                        "streamer_flag",
                        HeaderValue::from_static(crate::signal::SIGNAL_HEADER_STREAMER_FLAG),
                    );
                    token.zeroize();
                }
                Err(_) => {
                    token.zeroize();
                    set_error(&status, 0, -1, "invalid", "", "connect");
                    return;
                }
            }

            ensure_crypto_provider();
            let http_client = match crate::signal_ws_http::build_client(CONNECT_TIMEOUT) {
                Ok(c) => c,
                Err((http, detail, alert)) => {
                    set_error(&status, http, 0, detail, alert, "connect");
                    return;
                }
            };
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
                    crate::signal_ws_http::connect_with_client(&http_client, request, ws_cfg),
                ) => res,
            };

            let socket = match connect_result {
                Err(_) => {
                    set_error(&status, 0, 0, "timeout", "", "connect");
                    return;
                }
                Ok(Err((http, detail, alert))) => {
                    set_error(&status, http, 0, detail, alert, "connect");
                    return;
                }
                Ok(Ok(socket)) => socket,
            };

            {
                let mut s = lock(&status);
                s.state = 1;
                s.http = 101;
                s.code = 0;
                s.detail = "";
                s.alert = "";
                s.dir = "";
            }

            let (mut sink, mut stream) = socket.split();
            loop {
                tokio::select! {
                    incoming = stream.next() => {
                        match incoming {
                            Some(Ok(Message::Text(t))) => {
                                if t.len() > MAX_FRAME_BYTES || !push_inbox(&inbox, In::Text(t)) {
                                    set_error(&status, 0, 0, "limit", "", "recv");
                                    let _ = push_inbox(&inbox, In::Error);
                                    break;
                                }
                            }
                            Some(Ok(Message::Binary(b))) => {
                                if b.len() > MAX_FRAME_BYTES || !push_inbox(&inbox, In::Binary(b)) {
                                    set_error(&status, 0, 0, "limit", "", "recv");
                                    let _ = push_inbox(&inbox, In::Error);
                                    break;
                                }
                            }
                            Some(Ok(Message::Ping(p))) => {
                                match tokio::time::timeout(SEND_TIMEOUT, sink.send(Message::Pong(p))).await {
                                    Err(_) => {
                                        set_error(&status, 0, 0, "send_timeout", "", "pong");
                                        let _ = push_inbox(&inbox, In::Error);
                                        break;
                                    }
                                    Ok(Err(e)) => {
                                        set_send_error(&status, &e, secure, "pong");
                                        let _ = push_inbox(&inbox, In::Error);
                                        break;
                                    }
                                    Ok(Ok(())) => {}
                                }
                            }
                            frame @ (Some(Ok(Message::Close(_))) | None) => {
                                let (detail, code) = crate::signal_ws_error::received_close(frame.and_then(Result::ok));
                                {
                                    let mut s = lock(&status);
                                    if s.state == 1 {
                                        s.state = 3;
                                        s.detail = detail;
                                        s.close_code = code;
                                        s.dir = "recv";
                                    }
                                }
                                let _ = push_inbox(&inbox, In::Closed);
                                break;
                            }
                            Some(Ok(_)) => {}
                            Some(Err(e)) => {
                                let (http, detail, alert) = classify_error_with_alert(&e, secure);
                                set_error(&status, http, 0, detail, alert, "recv");
                                let _ = push_inbox(&inbox, In::Error);
                                break;
                            }
                        }
                    }
                    outgoing = out_rx.recv() => {
                        match outgoing {
                            Some(Out::Text(t)) => {
                                let dir = if t == "40" { "send_40" } else if t.starts_with("451-11[") { "send_control" } else { "send" };
                                match tokio::time::timeout(SEND_TIMEOUT, sink.send(Message::Text(t))).await {
                                    Err(_) => {
                                        set_error(&status, 0, 0, "send_timeout", "", dir);
                                        let _ = push_inbox(&inbox, In::Error);
                                        break;
                                    }
                                    Ok(Err(e)) => {
                                        set_send_error(&status, &e, secure, dir);
                                        let _ = push_inbox(&inbox, In::Error);
                                        break;
                                    }
                                    Ok(Ok(())) => {}
                                }
                            }
                            Some(Out::Binary(b)) => {
                                // SignalCore only sends binary for the control attachment.
                                let dir = "send_control";
                                match tokio::time::timeout(SEND_TIMEOUT, sink.send(Message::Binary(b))).await {
                                    Err(_) => {
                                        set_error(&status, 0, 0, "send_timeout", "", dir);
                                        let _ = push_inbox(&inbox, In::Error);
                                        break;
                                    }
                                    Ok(Err(e)) => {
                                        set_send_error(&status, &e, secure, dir);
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
    if lock(&h.status).state > 1 {
        return false;
    }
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
        return json!({"status": "none", "http": 0, "code": 0, "detail": "", "alert": "", "dir": "", "frames": []});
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
    // Read status after draining: an error frame is queued after its detail is set.
    let (state, http, code, close_code, detail, alert, dir) = {
        let s = lock(&h.status);
        (s.name(), s.http, s.code, s.close_code, s.detail, s.alert, s.dir)
    };
    json!({"status": state, "http": http, "code": code, "closeCode": close_code, "detail": detail, "alert": alert, "dir": dir, "frames": frames})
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
