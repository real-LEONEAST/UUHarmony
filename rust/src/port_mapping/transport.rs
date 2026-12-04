// SPDX-License-Identifier: GPL-3.0-only
use super::protocol::{decode, Frame, Kind, StreamAction, StreamState};
use std::{
    collections::HashMap,
    future::Future,
    io,
    pin::Pin,
    sync::{atomic::{AtomicU64, Ordering}, Arc, Mutex},
    time::Duration,
};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{TcpListener, TcpStream},
    sync::{mpsc, oneshot, watch, OwnedSemaphorePermit, Semaphore},
    task::JoinSet,
    time::{timeout, timeout_at, Instant},
};

#[path = "rules.rs"] mod rules;
use rules::RuleTable;

const MAX_CONNECTIONS: usize = 256; // per listener
const STREAM_QUEUE: usize = 128; // per TCP stream
const STREAM_INBOUND_BYTES: usize = 8 * 1024 * 1024; // includes the frame being written
const INBOUND_BYTES: usize = 32 * 1024 * 1024; // across all rules on this channel
const READ_CHUNK: usize = 16 * 1024;
const HALF_CLOSE_IDLE: Duration = Duration::from_secs(30);
const LOCAL_WRITE_TIMEOUT: Duration = Duration::from_secs(10);

#[derive(Default)]
struct Status {
    state: &'static str,
    active: usize,
    error: String,
    bytes_sent: u64,
    bytes_received: u64,
}

struct QueuedFrame {
    frame: Frame,
    _budget: (OwnedSemaphorePermit, OwnedSemaphorePermit),
}

struct StreamRoute {
    frames: mpsc::Sender<QueuedFrame>,
    budget: Arc<Semaphore>,
    overload: Option<oneshot::Sender<&'static str>>,
}

impl StreamRoute {
    fn enqueue(&self, frame: Frame, channel_budget: &Arc<Semaphore>) -> Result<(), &'static str> {
        use mpsc::error::TrySendError;

        let slot = match self.frames.try_reserve() {
            Ok(slot) => slot,
            Err(TrySendError::Closed(_)) => return Ok(()),
            Err(TrySendError::Full(_)) => return Err("Port mapping receive queue full"),
        };
        let bytes = frame.payload.len() as u32;
        let stream_budget = self.budget.clone().try_acquire_many_owned(bytes)
            .map_err(|_| "Port mapping stream receive budget exhausted")?;
        let channel_budget = channel_budget.clone().try_acquire_many_owned(bytes)
            .map_err(|_| "Port mapping channel receive budget exhausted")?;
        slot.send(QueuedFrame { frame, _budget: (stream_budget, channel_budget) });
        Ok(())
    }
}

struct Ingress {
    routes: Mutex<HashMap<u64, StreamRoute>>,
    budget: Arc<Semaphore>,
    failure: watch::Sender<Option<String>>,
}

impl Ingress {
    fn deliver(&self, frame: Frame) {
        let mut routes = self.routes.lock().unwrap();
        let Some(route) = routes.get_mut(&frame.stream).filter(|route| route.overload.is_some()) else { return; };
        if let Err(reason) = route.enqueue(frame, &self.budget) {
            // Keep the route until its worker has sent FIN or the rule cleans it up.
            if let Some(overload) = route.overload.take() {
                let _ = overload.send(reason);
            }
        }
    }
}

trait Relay: Send + Sync + 'static {
    fn send(&self, stream: u64, kind: Kind, payload: &[u8])
        -> impl Future<Output = Result<(), String>> + Send;
}

async fn forward_connections(
    listener: &TcpListener,
    relay: &Arc<impl Relay>,
    syn: Arc<[u8]>,
    ingress: &Ingress,
    streams: &mut JoinSet<(u64, Result<(), String>)>,
    next_stream: &AtomicU64,
    status: &Arc<Mutex<Status>>,
) -> Result<(), String> {
    loop {
        tokio::select! {
            accepted = listener.accept(), if streams.len() < MAX_CONNECTIONS => {
                let (socket, _) = accepted.map_err(|error| format!("Port mapping accept: {error}"))?;
                let stream = next_stream.fetch_add(1, Ordering::Relaxed);
                let (frames, receive) = mpsc::channel(STREAM_QUEUE);
                let (overload, overloaded) = oneshot::channel();
                ingress.routes.lock().unwrap().insert(stream, StreamRoute {
                    frames,
                    budget: Arc::new(Semaphore::new(STREAM_INBOUND_BYTES)),
                    overload: Some(overload),
                });
                let stats = status.clone();
                let relay = relay.clone();
                let syn = syn.clone();
                streams.spawn(async move {
                    let result = tokio::select! {
                        biased;
                        reason = overloaded => Err(reason.unwrap_or("Port mapping stream closed").into()),
                        result = forward_stream(&*relay, stream, socket, receive, &syn, &stats) => result,
                    };
                    let closed = relay.send(stream, Kind::Fin, &[]).await;
                    (stream, result.and(closed))
                });
                status.lock().unwrap().active = streams.len();
            }
            Some(finished) = streams.join_next() => {
                let (stream, result) = finished.map_err(|error| format!("Port mapping stream task: {error}"))?;
                ingress.routes.lock().unwrap().remove(&stream);
                let mut status = status.lock().unwrap();
                status.active = streams.len();
                if let Err(error) = result {
                    status.error = error;
                }
            }
        }
    }
}

async fn forward_stream(
    relay: &impl Relay,
    stream: u64,
    socket: TcpStream,
    mut incoming: mpsc::Receiver<QueuedFrame>,
    syn: &[u8],
    status: &Mutex<Status>,
) -> Result<(), String> {
    relay.send(stream, Kind::Syn, syn).await?;
    let mut state = StreamState::Opening;
    let ack = timeout(Duration::from_secs(12), incoming.recv()).await
        .map_err(|_| "Port mapping SYN_ACK timed out")?
        .ok_or("Port mapping stream closed before SYN_ACK")?;
    state.receive(ack.frame)?;
    drop(ack._budget);

    let (mut read, mut write) = socket.into_split();
    let progress = Mutex::new(Instant::now());
    let upload = async {
        let mut buffer = vec![0; READ_CHUNK];
        loop {
            match local_io(read.read(&mut buffer).await, "read")? {
                Some(0) => return Ok(StreamEnd::Eof),
                Some(size) => {
                    relay.send(stream, Kind::Data, &buffer[..size]).await?;
                    status.lock().unwrap().bytes_sent += size as u64;
                    *progress.lock().unwrap() = Instant::now();
                }
                None => return Ok(StreamEnd::LocalClosed),
            }
        }
    };
    let download = async {
        while let Some(QueuedFrame { frame, _budget }) = incoming.recv().await {
            match state.receive(frame)? {
                StreamAction::Write(bytes) => {
                    let written = timeout(LOCAL_WRITE_TIMEOUT, write.write_all(&bytes)).await
                        .map_err(|_| "Local TCP write timed out")?;
                    if local_io(written, "write")?.is_none() {
                        return Ok(StreamEnd::LocalClosed);
                    }
                    status.lock().unwrap().bytes_received += bytes.len() as u64;
                    *progress.lock().unwrap() = Instant::now();
                }
                StreamAction::Close => {
                    return Ok(match local_io(write.shutdown().await, "shutdown")? {
                        Some(()) => StreamEnd::Eof,
                        None => StreamEnd::LocalClosed,
                    });
                }
                StreamAction::Continue => {}
            }
        }
        Err("Port mapping stream closed".into())
    };
    tokio::pin!(upload, download);
    // Message 27 FIN closes the entire stream on Windows. Defer it after local
    // EOF so that ordered response data can still reach the client.
    tokio::select! {
        result = &mut upload => finish_half(result?, download, &progress).await,
        result = &mut download => finish_half(result?, upload, &progress).await,
    }
}

#[derive(PartialEq, Eq, Debug)]
enum StreamEnd {
    Eof,
    LocalClosed,
}

fn local_io<T>(result: io::Result<T>, operation: &str) -> Result<Option<T>, String> {
    match result {
        Ok(value) => Ok(Some(value)),
        Err(error) if matches!(error.kind(), io::ErrorKind::ConnectionReset |
            io::ErrorKind::BrokenPipe | io::ErrorKind::UnexpectedEof |
            io::ErrorKind::ConnectionAborted) => Ok(None),
        Err(error) => Err(format!("Local TCP {operation}: {error}")),
    }
}

async fn finish_half(
    first: StreamEnd,
    mut remaining: Pin<&mut impl Future<Output = Result<StreamEnd, String>>>,
    progress: &Mutex<Instant>,
) -> Result<(), String> {
    if first == StreamEnd::LocalClosed {
        return Ok(());
    }
    let mut last_progress = Instant::now();
    loop {
        match timeout_at(last_progress + HALF_CLOSE_IDLE, remaining.as_mut()).await {
            Ok(result) => return result.map(|_| ()),
            Err(_) => {
                let latest = *progress.lock().unwrap();
                if latest <= last_progress {
                    return Ok(());
                }
                last_progress = latest;
            }
        }
    }
}

#[cfg(target_env = "ohos")]
mod rtc {
    use super::*;
    use super::super::{protocol::encode_for, BoundMapping};
    use bytes::Bytes;
    use serde_json::{json, Value};
    use tokio::{task::JoinHandle, time::sleep};
    use webrtc::{
        data_channel::{data_channel_state::RTCDataChannelState, RTCDataChannel},
        peer_connection::{peer_connection_state::RTCPeerConnectionState, RTCPeerConnection},
    };

    const MAX_BUFFERED: usize = 8 * 1024 * 1024;
    const SEND_TIMEOUT: Duration = Duration::from_secs(10);
    const STOP_TIMEOUT: Duration = Duration::from_secs(2);

    #[derive(Default)]
    struct Link {
        echo: bool,
        file_open: bool,
        error: Option<String>,
    }

    fn fail_link(link: &watch::Sender<Link>, reason: String) {
        link.send_if_modified(|state| {
            if state.error.is_some() {
                return false;
            }
            state.error = Some(reason);
            true
        });
    }

    pub struct MappingChannel {
        rules: RuleTable,
        budget: Arc<Semaphore>,
        send_order: Arc<tokio::sync::Mutex<()>>,
        next_stream: AtomicU64,
        link: watch::Sender<Link>,
    }

    impl MappingChannel {
        pub fn register(peer: &RTCPeerConnection, control: &RTCDataChannel, file: &RTCDataChannel) -> Arc<Self> {
            let (link, _) = watch::channel(Link::default());
            let signal = link.clone();
            file.on_open(Box::new(move || {
                Box::pin(async move { signal.send_modify(|state| state.file_open = true); })
            }));
            for (channel, reason) in [
                (control, "Port mapping CONTROL_DATA_CHANNEL closed"),
                (file, "Port mapping FILE_DATA_CHANNEL closed"),
            ] {
                let signal = link.clone();
                channel.on_close(Box::new(move || {
                    fail_link(&signal, reason.into());
                    Box::pin(async {})
                }));
            }
            let signal = link.clone();
            file.on_error(Box::new(move |error| {
                fail_link(&signal, format!("Port mapping FILE_DATA_CHANNEL receive error: {error}"));
                Box::pin(async {})
            }));
            let signal = link.clone();
            peer.on_peer_connection_state_change(Box::new(move |state| {
                let reason = match state {
                    RTCPeerConnectionState::Disconnected => "Port mapping peer disconnected",
                    RTCPeerConnectionState::Failed => "Port mapping peer connection failed",
                    RTCPeerConnectionState::Closed => "Port mapping peer closed",
                    _ => return Box::pin(async {}),
                };
                fail_link(&signal, reason.into());
                Box::pin(async {})
            }));
            Arc::new(Self { rules: RuleTable::default(), budget: Arc::new(Semaphore::new(INBOUND_BYTES)), send_order: Arc::new(tokio::sync::Mutex::new(())), next_stream: AtomicU64::new(1), link })
        }

        pub fn observe_echo(&self) {
            self.link.send_modify(|state| state.echo = true);
        }

        pub fn echo_failed(&self) {
            fail_link(&self.link, "Port mapping CONTROL echo send failed".into());
        }

        pub fn receive(&self, message: &[u8]) -> bool {
            self.rules.receive(message)
        }
    }

    pub struct ActiveMapping {
        rule: u32,
        stop: Option<oneshot::Sender<()>>,
        worker: JoinHandle<()>,
        status: Arc<Mutex<Status>>,
    }

    impl ActiveMapping {
        pub fn start(
            bound: BoundMapping,
            channel: &Arc<MappingChannel>,
            file: &Arc<RTCDataChannel>,
            mapping_only: bool,
        ) -> Result<Self, &'static str> {
            let rule = bound.rule_id();
            let listener = TcpListener::from_std(bound.listener).map_err(|_| "port_mapping_listener_register_failed")?;
            let ingress = channel.rules.register(rule, channel.budget.clone())?;
            let channel = channel.clone();
            let (stop, mut cancelled) = oneshot::channel();
            let status = Arc::new(Mutex::new(Status { state: "connecting", ..Status::default() }));
            let report = status.clone();
            let relay = Arc::new(WebRtcRelay { rule, file: file.clone(), order: channel.send_order.clone() });
            let worker = tokio::spawn(async move {
                let mut active = JoinSet::new();
                let mut ready = channel.link.subscribe();
                let mut failed = channel.link.subscribe();
                let mut bad_frame = ingress.failure.subscribe();
                let result: Result<(), String> = tokio::select! {
                    biased;
                    _ = &mut cancelled => Ok(()),
                    state = failed.wait_for(|state| state.error.is_some()) => {
                        Err(state.ok().and_then(|state| state.error.clone()).unwrap_or_else(|| "Port mapping transport closed".into()))
                    }
                    error = bad_frame.wait_for(Option::is_some) => {
                        Err(error.ok().and_then(|error| error.clone()).unwrap_or_else(|| "Port mapping transport closed".into()))
                    }
                    result = async {
                        timeout(Duration::from_secs(30), ready.wait_for(|state| state.echo && state.file_open))
                            .await.map_err(|_| "Port mapping data channel handshake timed out")?
                            .map_err(|_| "Port mapping transport closed")?;
                        report.lock().unwrap().state = "listening";
                        let syn = Arc::<[u8]>::from(bound.config.syn());
                        forward_connections(&listener, &relay, syn, &ingress, &mut active, &channel.next_stream, &report).await
                    } => result,
                };
                // Close the listener first, then finish the streams that have not already sent FIN.
                drop(listener);
                active.abort_all();
                while let Some(finished) = active.join_next().await {
                    if let Ok((stream, _)) = finished {
                        ingress.routes.lock().unwrap().remove(&stream);
                    }
                }
                let streams = std::mem::take(&mut *ingress.routes.lock().unwrap());
                channel.rules.remove(rule);
                if relay.file.ready_state() == RTCDataChannelState::Open {
                    let cleanup = timeout(STOP_TIMEOUT, async {
                        for stream in streams.keys() {
                            relay.send(*stream, Kind::Fin, &[]).await?;
                        }
                        if mapping_only && channel.rules.empty() {
                            while relay.file.ready_state() == RTCDataChannelState::Open && relay.file.buffered_amount().await != 0 {
                                sleep(Duration::from_millis(5)).await;
                            }
                        }
                        Ok::<_, String>(())
                    }).await;
                    if !matches!(cleanup, Ok(Ok(()))) && result.is_ok() {
                        report.lock().unwrap().error = "Port mapping stream shutdown did not finish".into();
                    }
                }
                let mut status = report.lock().unwrap();
                status.active = 0;
                if let Err(error) = result {
                    status.state = "error";
                    status.error = error;
                } else {
                    status.state = "idle";
                }
            });
            Ok(Self { rule, stop: Some(stop), worker, status })
        }

        pub fn snapshot(&self) -> Value {
            let status = self.status.lock().unwrap();
            json!({
                "ruleId": self.rule, "state": status.state, "activeConnections": status.active, "lastError": status.error,
                "bytesSent": status.bytes_sent, "bytesReceived": status.bytes_received,
            })
        }

        pub async fn stop(&mut self) {
            if let Some(stop) = self.stop.take() {
                let _ = stop.send(());
                let _ = (&mut self.worker).await;
            }
        }
    }

    struct WebRtcRelay {
        rule: u32,
        file: Arc<RTCDataChannel>,
        order: Arc<tokio::sync::Mutex<()>>,
    }

    impl Relay for WebRtcRelay {
        async fn send(&self, stream: u64, kind: Kind, payload: &[u8]) -> Result<(), String> {
            timeout(SEND_TIMEOUT, async {
                let _guard = self.order.lock().await;
                while self.file.ready_state() == RTCDataChannelState::Open {
                    // FIN is small and must be queued behind any outstanding DATA.
                    if kind == Kind::Fin || self.file.buffered_amount().await <= MAX_BUFFERED {
                        return self.file.send(&Bytes::from(encode_for(self.rule, stream, kind, payload)))
                            .await.map(|_| ()).map_err(|error| format!("Port mapping send: {error}"));
                    }
                    sleep(Duration::from_millis(5)).await;
                }
                Err("Port mapping FILE_DATA_CHANNEL closed".into())
            }).await.map_err(|_| "Port mapping FILE_DATA_CHANNEL send timed out")?
        }
    }
}

#[cfg(target_env = "ohos")]
pub use rtc::{ActiveMapping, MappingChannel};

#[cfg(test)]
mod tests {
    use super::*;
    use super::super::protocol::encode_for;
    use tokio::task::JoinHandle;

    struct TestRelay(mpsc::UnboundedSender<Frame>, u32);

    impl Relay for TestRelay {
        async fn send(&self, stream: u64, kind: Kind, payload: &[u8]) -> Result<(), String> {
            self.0.send(Frame { rule: self.1, stream, kind, payload: payload.to_vec() })
                .map_err(|_| "test peer closed".into())
        }
    }

    struct Mapping {
        addr: std::net::SocketAddr,
        rules: Arc<RuleTable>,
        id: u32,
        status: Arc<Mutex<Status>>,
        from_viewer: mpsc::UnboundedReceiver<Frame>,
        worker: JoinHandle<()>,
    }

    impl Mapping {
        async fn start() -> Self {
            Self::on_rules(Arc::new(RuleTable::default()), 1, Arc::new(Semaphore::new(INBOUND_BYTES))).await
        }
        async fn on_rules(rules: Arc<RuleTable>, id: u32, budget: Arc<Semaphore>) -> Self {
            let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
            let addr = listener.local_addr().unwrap();
            let ingress = rules.register(id, budget).unwrap();
            let status = Arc::new(Mutex::new(Status::default()));
            let (sender, from_viewer) = mpsc::unbounded_channel();
            let routes = ingress.clone();
            let stats = status.clone();
            let worker = tokio::spawn(async move {
                forward_connections(
                    &listener, &Arc::new(TestRelay(sender, id)), Arc::from(&b"{}"[..]), &routes,
                    &mut JoinSet::new(), &AtomicU64::new(1), &stats,
                ).await.unwrap();
            });
            Self { addr, rules, id, status, from_viewer, worker }
        }

        async fn receive(&mut self, kind: Kind) -> Frame {
            let frame = timeout(Duration::from_secs(5), self.from_viewer.recv()).await.unwrap().unwrap();
            assert_eq!(frame.kind, kind);
            frame
        }

        fn send(&self, stream: u64, kind: Kind, payload: &[u8]) {
            assert!(self.rules.receive(&encode_for(self.id, stream, kind, payload)));
        }

        async fn open(&mut self) -> (TcpStream, u64) {
            let client = TcpStream::connect(self.addr).await.unwrap();
            let stream = self.receive(Kind::Syn).await.stream;
            self.send(stream, Kind::SynAck, br#"{"ok":true}"#);
            (client, stream)
        }
    }

    impl Drop for Mapping {
        fn drop(&mut self) {
            self.worker.abort();
            self.rules.remove(self.id);
        }
    }

    #[tokio::test]
    async fn local_eof_preserves_large_delayed_response_until_remote_fin() {
        let mut mapping = Mapping::start().await;
        let (mut client, stream) = mapping.open().await;
        client.write_all(b"request").await.unwrap();
        client.shutdown().await.unwrap();
        assert_eq!(mapping.receive(Kind::Data).await.payload, b"request");
        assert!(timeout(Duration::from_millis(50), mapping.from_viewer.recv()).await.is_err());

        let expected = vec![0x5a; 192 * 1024];
        mapping.send(stream, Kind::Data, &expected);
        mapping.send(stream, Kind::Fin, &[]);
        let mut actual = Vec::new();
        timeout(Duration::from_secs(5), client.read_to_end(&mut actual)).await.unwrap().unwrap();
        assert_eq!(actual, expected);
        assert_eq!(mapping.receive(Kind::Fin).await.stream, stream);
        let status = mapping.status.lock().unwrap();
        assert_eq!(status.bytes_sent, 7);
        assert_eq!(status.bytes_received, expected.len() as u64);
        assert!(status.error.is_empty());
    }

    #[tokio::test]
    async fn remote_fin_shuts_down_only_the_local_write_half() {
        let mut mapping = Mapping::start().await;
        let (mut client, stream) = mapping.open().await;
        mapping.send(stream, Kind::Data, b"response");
        mapping.send(stream, Kind::Fin, &[]);
        let mut response = Vec::new();
        timeout(Duration::from_secs(5), client.read_to_end(&mut response)).await.unwrap().unwrap();
        assert_eq!(response, b"response");
        client.write_all(b"remaining upload").await.unwrap();
        client.shutdown().await.unwrap();
        assert_eq!(mapping.receive(Kind::Data).await.payload, b"remaining upload");
        assert_eq!(mapping.receive(Kind::Fin).await.stream, stream);
    }

    #[tokio::test]
    async fn local_connection_reset_releases_the_stream_without_recording_an_error() {
        use io::ErrorKind::{BrokenPipe, ConnectionReset, UnexpectedEof};
        for kind in [ConnectionReset, BrokenPipe, UnexpectedEof] {
            assert_eq!(local_io::<()>(Err(kind.into()), "read"), Ok(None));
        }
        let mut mapping = Mapping::start().await;
        let (client, stream) = mapping.open().await;
        client.set_zero_linger().unwrap();
        drop(client);
        assert_eq!(mapping.receive(Kind::Fin).await.stream, stream);
        timeout(Duration::from_secs(5), async {
            while mapping.status.lock().unwrap().active != 0 {
                tokio::task::yield_now().await;
            }
        }).await.unwrap();
        assert!(mapping.status.lock().unwrap().error.is_empty());
    }

    #[tokio::test]
    async fn rule_accepts_256_connections_and_backpressures_the_next_accept() {
        assert_eq!(MAX_CONNECTIONS, 256);
        let mut mapping = Mapping::start().await;
        let mut clients = Vec::new();
        for _ in 0..MAX_CONNECTIONS {
            clients.push(mapping.open().await);
        }
        let (mut first, stream) = clients.pop().unwrap();
        let _waiting = TcpStream::connect(mapping.addr).await.unwrap();
        assert!(timeout(Duration::from_millis(50), mapping.from_viewer.recv()).await.is_err());
        assert_eq!(mapping.status.lock().unwrap().active, 256);
        first.shutdown().await.unwrap();
        mapping.send(stream, Kind::Fin, &[]);
        assert_eq!(mapping.receive(Kind::Fin).await.stream, stream);
        assert_eq!(mapping.receive(Kind::Syn).await.stream, 257);
        assert!(mapping.status.lock().unwrap().error.is_empty());
    }

    #[tokio::test]
    async fn simultaneous_listeners_demux_and_stop_independently() {
        let rules = Arc::new(RuleTable::default());
        let budget = Arc::new(Semaphore::new(INBOUND_BYTES));
        let mut a = Mapping::on_rules(rules.clone(), 1, budget.clone()).await;
        let mut b = Mapping::on_rules(rules.clone(), 2, budget.clone()).await;
        let (mut ca, sa) = a.open().await;
        let (mut cb, sb) = b.open().await;
        assert_eq!(sa, sb); // exercise overlapping stream IDs on different rules
        assert!(rules.register(1, budget).is_err());
        a.send(sa, Kind::Data, b"a");
        b.send(sb, Kind::Data, b"b");
        assert_eq!(ca.read_u8().await.unwrap(), b'a');
        assert_eq!(cb.read_u8().await.unwrap(), b'b');
        drop(a);
        assert!(rules.receive(&encode_for(1, sa, Kind::Data, b"stale")));
        b.send(sb, Kind::Data, b"c");
        assert_eq!(cb.read_u8().await.unwrap(), b'c');
    }

    #[tokio::test]
    async fn concurrent_browser_responses_deliver_all_116_large_assets() {
        let mut mapping = Mapping::start().await;
        let mut clients = JoinSet::new();
        let mut streams = Vec::new();
        for _ in 0..116 {
            let (mut client, stream) = mapping.open().await;
            client.shutdown().await.unwrap();
            streams.push(stream);
            clients.spawn(async move {
                let mut actual = Vec::new();
                client.read_to_end(&mut actual).await.unwrap();
                assert_eq!(actual, vec![stream as u8; 72 * 1024]);
            });
        }
        timeout(Duration::from_secs(10), async {
            for stream in streams {
                mapping.send(stream, Kind::Data, &vec![stream as u8; 72 * 1024]);
                mapping.send(stream, Kind::Fin, &[]);
            }
            while let Some(result) = clients.join_next().await {
                result.unwrap();
            }
        }).await.unwrap();
        let status = mapping.status.lock().unwrap();
        assert_eq!(status.bytes_received, 116 * 72 * 1024);
        assert!(status.error.is_empty());
    }

    #[tokio::test]
    async fn full_receive_queue_only_closes_its_stream_and_keeps_file_dispatch_live() {
        let rules = Arc::new(RuleTable::default());
        let budget = Arc::new(Semaphore::new(INBOUND_BYTES));
        let mut first = Mapping::on_rules(rules.clone(), 1, budget.clone()).await;
        let mut second = Mapping::on_rules(rules.clone(), 2, budget).await;
        let (mut slow_client, slow) = first.open().await;
        let (mut same_rule_client, same_rule) = first.open().await;
        let (mut other_rule_client, other_rule) = second.open().await;

        // Drain nothing while dispatching this burst on the current-thread runtime.
        for _ in 0..=STREAM_QUEUE {
            first.send(slow, Kind::Data, b"queued");
        }
        let file_reply = crate::file_protocol::rpc(1, true, 1, b"");
        assert!(!rules.receive(&file_reply)); // FILE must pass this packet to its file handler.
        first.send(same_rule, Kind::Data, b"a");
        second.send(other_rule, Kind::Data, b"b");

        timeout(Duration::from_secs(2), async {
            assert_eq!(same_rule_client.read_u8().await.unwrap(), b'a');
            assert_eq!(other_rule_client.read_u8().await.unwrap(), b'b');
            assert_eq!(first.receive(Kind::Fin).await.stream, slow);
            assert_eq!(slow_client.read(&mut [0]).await.unwrap(), 0);
        }).await.unwrap();
    }

    #[tokio::test]
    async fn one_stream_cannot_exhaust_the_shared_receive_budget() {
        let rules = Arc::new(RuleTable::default());
        let budget = Arc::new(Semaphore::new(INBOUND_BYTES));
        let mut first = Mapping::on_rules(rules.clone(), 1, budget.clone()).await;
        let mut second = Mapping::on_rules(rules, 2, budget.clone()).await;
        let (mut slow_client, slow) = first.open().await;
        slow_client.write_all(b"ready").await.unwrap();
        assert_eq!(first.receive(Kind::Data).await.stream, slow);
        let (mut client, stream) = second.open().await;

        let payload = vec![0x5a; 256 * 1024];
        let before = budget.available_permits();
        for _ in 0..=STREAM_INBOUND_BYTES / payload.len() {
            first.send(slow, Kind::Data, &payload);
        }
        assert_eq!(budget.available_permits(), before - STREAM_INBOUND_BYTES);
        second.send(stream, Kind::Data, b"b");

        timeout(Duration::from_secs(2), async {
            assert_eq!(client.read_u8().await.unwrap(), b'b');
            assert_eq!(first.receive(Kind::Fin).await.stream, slow);
        }).await.unwrap();
        assert_eq!(budget.available_permits(), INBOUND_BYTES);
    }
}
