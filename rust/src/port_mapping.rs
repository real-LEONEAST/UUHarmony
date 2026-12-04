// SPDX-License-Identifier: GPL-3.0-only
//! Viewer-side Message 27, as used by the Windows UU port-mapping session.

use serde::Deserialize;
use serde_json::Value;
use std::{
    io,
    net::{Ipv4Addr, SocketAddrV4, TcpListener},
};

pub const CAPTURE_TYPE: u32 = 9;

#[derive(Deserialize)]
#[serde(default, deny_unknown_fields, rename_all = "camelCase")]
pub struct Config {
    rule_id: u32,
    local_port: u16,
    remote_host: String,
    remote_port: u16,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            rule_id: 1,
            local_port: 16768,
            remote_host: "127.0.0.1".into(),
            remote_port: 6768,
        }
    }
}

impl Config {
    pub fn parse(value: &Value) -> Result<Self, &'static str> {
        let mut config: Self =
            serde_json::from_value(value.clone()).map_err(|_| "invalid_port_mapping_options")?;
        config.remote_host = config.remote_host.trim().to_owned();
        if config.remote_host.is_empty()
            || config.remote_host.len() > 255
            || config.remote_host.chars().any(|c| c.is_control() || c.is_whitespace())
        {
            return Err("invalid_remote_host");
        }
        if config.rule_id == 0 { return Err("invalid_rule_id"); }
        if config.local_port == 0 || config.remote_port == 0 {
            return Err("invalid_port_mapping_port");
        }
        Ok(config)
    }

    pub fn bind(self) -> Result<BoundMapping, BindError> {
        let addr = SocketAddrV4::new(Ipv4Addr::LOCALHOST, self.local_port);
        let listener = TcpListener::bind(addr).map_err(|source| BindError {
            operation: "bind",
            addr,
            source,
        })?;
        listener.set_nonblocking(true).map_err(|source| BindError {
            operation: "set_nonblocking",
            addr,
            source,
        })?;
        Ok(BoundMapping { listener, config: self })
    }

    #[cfg(any(target_env = "ohos", test))]
    fn syn(&self) -> Vec<u8> {
        serde_json::json!({
            "version": 1,
            "target_host": self.remote_host,
            "target_port": self.remote_port,
        })
        .to_string()
        .into_bytes()
    }
}

pub struct BindError {
    operation: &'static str,
    addr: SocketAddrV4,
    pub source: io::Error,
}

impl std::fmt::Display for BindError {
    fn fmt(&self, output: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(output, "{} {}: {}", self.operation, self.addr, self.source)
    }
}

#[cfg_attr(not(any(target_env = "ohos", test)), allow(dead_code))]
pub struct BoundMapping {
    listener: TcpListener,
    config: Config,
}

#[cfg(target_env = "ohos")]
impl BoundMapping { pub fn rule_id(&self) -> u32 { self.config.rule_id } }

#[cfg(any(target_env = "ohos", test))]
mod protocol {
    use crate::{
        protocol::{decode_wire, WireValue},
        wire,
    };
    use serde::Deserialize;
    use serde_json::Value;

    const MESSAGE_FIELD: u32 = 27;
    // Stock Windows answers with session_id 1; rule and stream identify the forwarding socket.
    const SESSION_ID: u64 = 1;
    pub(super) const MAX_FRAME_SIZE: usize = 512 * 1024; // Local receive limit including envelope.

    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    #[repr(u64)]
    pub(super) enum Kind {
        Syn,
        Fin,
        Data,
        SynAck,
        DataAck,
    }

    #[derive(Debug, PartialEq, Eq)]
    pub(super) struct Frame {
        pub rule: u32,
        pub stream: u64,
        pub kind: Kind,
        pub payload: Vec<u8>,
    }

    #[cfg(test)]
    pub(super) fn encode(stream: u64, kind: Kind, payload: &[u8]) -> Vec<u8> { encode_for(1, stream, kind, payload) }

    pub(super) fn encode_for(rule: u32, stream: u64, kind: Kind, payload: &[u8]) -> Vec<u8> {
        let mut frame = Vec::new();
        wire::int(1, SESSION_ID, &mut frame);
        wire::int(2, u64::from(rule), &mut frame);
        wire::int(3, stream, &mut frame);
        if kind != Kind::Syn {
            wire::int(4, kind as u64, &mut frame);
        }
        if !payload.is_empty() {
            wire::bytes(5, payload, &mut frame);
        }
        wire::envelope(0, MESSAGE_FIELD, &frame)
    }

    pub(super) fn decode(message: &[u8]) -> Result<Option<Frame>, String> {
        // The same channel also carries FTP messages when attached to a desktop session.
        let Some(raw) = crate::file_protocol::blob(message, MESSAGE_FIELD) else {
            return Ok(None);
        };
        if message.len() > MAX_FRAME_SIZE {
            return Err(format!("Port mapping frame is {} bytes (limit {MAX_FRAME_SIZE})", message.len()));
        }
        let (mut session, mut rule, mut stream, mut kind, mut payload) = (0, 0, 0, 0, &[][..]);
        for field in decode_wire(raw).map_err(|_| "Invalid port mapping frame")? {
            match (field.number, field.value) {
                (1, WireValue::Varint(value)) => session = value,
                (2, WireValue::Varint(value)) => rule = value,
                (3, WireValue::Varint(value)) => stream = value,
                (4, WireValue::Varint(value)) => kind = value,
                (5, WireValue::Bytes(value)) => payload = value,
                (1..=5, _) => return Err("Invalid port mapping frame field type".into()),
                _ => {}
            }
        }
        if session != SESSION_ID || rule == 0 || rule > u32::MAX as u64 {
            return Ok(None);
        }
        if stream == 0 {
            return Err("Port mapping frame has no stream ID".into());
        }
        let kind = match kind {
            0 => Kind::Syn,
            1 => Kind::Fin,
            2 => Kind::Data,
            3 => Kind::SynAck,
            4 => Kind::DataAck,
            _ => return Err(format!("Unknown port mapping frame type {kind}")),
        };
        Ok(Some(Frame { rule: rule as u32, stream, kind, payload: payload.to_vec() }))
    }

    #[derive(Deserialize)]
    struct SynAck {
        ok: bool,
        error: Option<Value>,
    }

    #[derive(Clone, Copy)]
    pub(super) enum StreamState {
        Opening,
        Forwarding,
        Closed,
    }

    #[derive(Debug, PartialEq, Eq)]
    pub(super) enum StreamAction {
        Continue,
        Write(Vec<u8>),
        Close,
    }

    impl StreamState {
        pub(super) fn receive(&mut self, frame: Frame) -> Result<StreamAction, String> {
            match (*self, frame.kind) {
                (Self::Opening, Kind::SynAck) => {
                    let ack: SynAck = serde_json::from_slice(&frame.payload)
                        .map_err(|_| "Invalid port mapping SYN_ACK")?;
                    if !ack.ok {
                        *self = Self::Closed;
                        let error = match ack.error {
                            Some(Value::String(text)) => text,
                            Some(value) => value.to_string(),
                            None => String::new(),
                        };
                        return Err(if error.is_empty() { "Remote target rejected the connection".into() } else { error });
                    }
                    *self = Self::Forwarding;
                    Ok(StreamAction::Continue)
                }
                (Self::Opening, Kind::Fin) => {
                    *self = Self::Closed;
                    Err("Remote target closed before SYN_ACK".into())
                }
                (Self::Forwarding, Kind::Data) => Ok(StreamAction::Write(frame.payload)),
                (Self::Forwarding, Kind::DataAck) => Ok(StreamAction::Continue),
                (Self::Forwarding, Kind::Fin) => {
                    *self = Self::Closed;
                    Ok(StreamAction::Close)
                }
                _ => Err(format!("Unexpected port mapping frame: {:?}", frame.kind)),
            }
        }
    }
}

#[cfg(any(target_env = "ohos", test))]
mod transport;
#[cfg(target_env = "ohos")]
pub use transport::{ActiveMapping, MappingChannel};

#[cfg(test)]
mod tests {
    use super::protocol::{decode, encode, Kind, StreamAction, StreamState};
    use super::*;
    use crate::{file_protocol, wire};
    use serde_json::json;

    #[test]
    fn binds_loopback_and_reports_the_system_error_on_conflict() {
        let bound = Config { local_port: 0, ..Config::default() }.bind().ok().unwrap();
        let addr = bound.listener.local_addr().unwrap();
        assert_eq!(addr.ip(), Ipv4Addr::LOCALHOST);
        assert_eq!(bound.config.remote_port, 6768);
        let config = || Config { local_port: addr.port(), ..Config::default() };
        let error = config().bind().err().unwrap();
        assert!(error.source.raw_os_error().is_some());
        assert!(error.to_string().starts_with(&format!("bind {addr}: ")));
        assert!(error.to_string().ends_with(&error.source.to_string()));
        drop(bound);
        assert!(config().bind().is_ok());
    }

    #[test]
    fn validates_options_and_encodes_the_official_syn() {
        let config = Config::parse(&json!({})).unwrap();
        assert_eq!(config.local_port, 16768);
        assert_eq!(serde_json::from_slice::<Value>(&config.syn()).unwrap(), json!({
            "version": 1, "target_host": "127.0.0.1", "target_port": 6768
        }));
        assert!(Config::parse(&json!({"remoteHost": " ", "remotePort": 6768})).is_err());
        assert!(Config::parse(&json!({"remotePort": 0})).is_err());
        assert!(Config::parse(&json!({"localPort": 65536})).is_err());
        let syn = encode(300, Kind::Syn, &config.syn());
        let body = file_protocol::blob(&syn, 27).unwrap();
        assert!(crate::protocol::decode_wire(body).unwrap().iter().all(|field| field.number != 4));
        assert_eq!(decode(&syn).unwrap().unwrap().stream, 300);
    }

    #[test]
    fn decodes_windows_frames_only_for_this_session_and_rule() {
        let body = b"\x08\x01\x10\x01\x18\xac\x02\x20\x02\x2a\x03\x00\xff\x07";
        let frame = decode(&wire::envelope(12, 27, body)).unwrap().unwrap();
        assert_eq!(frame.kind, Kind::Data);
        assert_eq!(frame.stream, 300);
        assert_eq!(frame.payload, [0, 255, 7]);
        assert_eq!(decode(&encode(300, Kind::Data, &[0, 255, 7])).unwrap(), Some(frame));
        assert!(decode(&wire::envelope(12, 28, body)).unwrap().is_none());
        let mut wrong_route = *body;
        wrong_route[1] = 2;
        assert!(decode(&wire::envelope(12, 27, &wrong_route)).unwrap().is_none());
        wrong_route[1] = 1;
        wrong_route[3] = 2;
        assert_eq!(decode(&wire::envelope(12, 27, &wrong_route)).unwrap().unwrap().rule, 2);
        assert!(decode(&wire::envelope(12, 27, &body[..body.len() - 1])).is_err());
    }

    #[test]
    fn decodes_exactly_512_kib_including_envelope_and_rejects_one_more_byte() {
        let limit = 512 * 1024;
        let overhead = encode(300, Kind::Data, &vec![0; limit]).len() - limit;
        let mut payload = vec![0xa5; limit - overhead];
        let message = encode(300, Kind::Data, &payload);
        assert_eq!(message.len(), limit);
        assert_eq!(decode(&message).unwrap().unwrap().payload, payload);
        payload.push(0);
        let oversized = encode(300, Kind::Data, &payload);
        assert_eq!(oversized.len(), limit + 1);
        assert_eq!(decode(&oversized), Err(format!(
            "Port mapping frame is {} bytes (limit 524288)", oversized.len()
        )));
    }

    #[test]
    fn requires_syn_ack_and_preserves_remote_rejection() {
        let frame = |kind, payload| decode(&encode(1, kind, payload)).unwrap().unwrap();
        let mut state = StreamState::Opening;
        assert!(state.receive(frame(Kind::Data, b"early")).is_err());
        assert!(state.receive(frame(Kind::SynAck, b"{}")).is_err());
        assert_eq!(
            state.receive(frame(Kind::SynAck, br#"{"version":1,"ok":false,"error":"connect refused"}"#)),
            Err("connect refused".into())
        );
        assert!(state.receive(frame(Kind::Data, b"late")).is_err());

        let mut state = StreamState::Opening;
        assert_eq!(state.receive(frame(Kind::SynAck, br#"{"version":1,"ok":true,"error":0}"#)), Ok(StreamAction::Continue));
        assert_eq!(state.receive(frame(Kind::DataAck, b"")), Ok(StreamAction::Continue));
        assert_eq!(state.receive(frame(Kind::Data, b"test")), Ok(StreamAction::Write(b"test".to_vec())));
        assert_eq!(state.receive(frame(Kind::Fin, b"")), Ok(StreamAction::Close));
        assert!(state.receive(frame(Kind::Data, b"late")).is_err());
    }
}
