// SPDX-License-Identifier: GPL-3.0-only
// Desktop transport from pinned Linux viewer rtc.rs; RTP/AVCodec adapter from S2.6.
#[path="peer_identity.rs"] mod identity;
use serde_json::{json,Value};
use base64::{Engine,engine::general_purpose::STANDARD};
use webrtc::track::track_local::{TrackLocalWriter,track_local_static_rtp::TrackLocalStaticRTP};
use crate::input::{InputEvent,InputState};
use crate::port_mapping::{ActiveMapping, BoundMapping, MappingChannel};
use std::{sync::{Arc,Mutex,OnceLock,atomic::{AtomicBool,AtomicU64,Ordering}},time::{Duration,Instant}};
use tokio::{runtime::Runtime,sync::{mpsc,watch},task::JoinHandle};
use webrtc::{api::{APIBuilder,media_engine::MediaEngine,setting_engine::SettingEngine},peer_connection::{RTCPeerConnection,configuration::RTCConfiguration,policy::ice_transport_policy::RTCIceTransportPolicy,sdp::session_description::RTCSessionDescription},ice_transport::{ice_server::RTCIceServer,ice_candidate::RTCIceCandidateInit},data_channel::{RTCDataChannel,data_channel_init::RTCDataChannelInit,data_channel_state::RTCDataChannelState},rtp_transceiver::{rtp_codec::{RTPCodecType,RTCRtpCodecParameters,RTCRtpCodecCapability,RTCRtpHeaderExtensionCapability},rtp_transceiver_direction::RTCRtpTransceiverDirection,RTCRtpTransceiverInit}};
use crate::terminal_client::TerminalEnv;
#[derive(Default)]struct Observed {
 mac_watch:AtomicBool,
 settings:crate::setting_wait::SettingWait,disconnected:AtomicBool,hold:crate::input::HoldHeartbeat,legacy_capture:Mutex<Value>,link_stats:Mutex<Option<(Instant, Value)>>,tracks:AtomicU64,packets:AtomicU64,aus:AtomicU64,echo:AtomicBool,echo_sent:AtomicBool,security_queried:AtomicBool,video_requested:AtomicBool,fallback_switch:Mutex<Option<crate::advanced_controls::FallbackSwitch>>,messages:AtomicU64,input:AtomicU64,media_error:AtomicBool,touch_support:AtomicU64,catalog:Mutex<crate::app_catalog::Catalog>,center:Mutex<crate::center::Center>,traffic:Mutex<crate::center::Traffic>,advanced:Mutex<crate::advanced_controls::AdvancedControls>,clipboard:Mutex<crate::clipboard::Clipboard>,files:Mutex<crate::files::FileState>,microphone:Mutex<crate::microphone::Microphone>,terminal:Mutex<crate::terminal_client::TerminalClient>,terminal_env:Mutex<TerminalEnv>,terminal_privacy:Mutex<crate::terminal_privacy::TerminalPrivacy>,multi:Mutex<crate::multistream::Streams>,#[cfg(feature="rtp-diagnostics")] answer_diagnostics:Mutex<Value>,#[cfg(feature="rtp-diagnostics")] offer_diagnostics:Mutex<Value>}
struct PortraitAttempt {
    seq: u64,
    width: u32,
    height: u32,
    expected_width: u32,
    expected_height: u32,
    sent: bool,
    began: Instant,
    before: Value,
    error: Option<&'static str>,
}
#[derive(Default)]
struct IceTiming {
 checking: AtomicU64,
 connected: AtomicU64,
}
struct Peer {room_generation:u64,ending:bool,mac_target:bool,assist:bool,ice_timing:Arc<IceTiming>,port_mapping:std::collections::BTreeMap<u32,ActiveMapping>,mapping_only:bool,mapping_channel:Arc<MappingChannel>,direct_switch_active:bool,codec:u32,manual_scale_screens:crate::multistream::ManualScale,portrait_attempts:std::collections::BTreeMap<u32,PortraitAttempt>,multi_video:bool,initial_display_restores:usize,initial_display_failures:usize,identity_scope:Option<String>,identity_status:Mutex<Option<identity::Status>>,unlock_generation:Option<u64>,unlock_platform:u8,files_only:bool,catalog_only:bool,lock_only:bool,terminal_only:bool,microphone_track:Arc<TrackLocalStaticRTP>,microphone_sequence:u16,microphone_origin:u32,pc:Arc<RTCPeerConnection>,channels:Vec<Arc<RTCDataChannel>>,rx:mpsc::Receiver<Value>,early:Vec<RTCIceCandidateInit>,answered:bool,state:Arc<Observed>,overflow:Arc<AtomicU64>,readers:Arc<Mutex<Vec<JoinHandle<()>>>>,video_readers:Arc<Mutex<Vec<Vec<(u64,JoinHandle<()>)>>>>,stop:watch::Sender<bool>,processor:JoinHandle<()>,input:InputState,touch_active:bool,touch_screen:Option<u64>,touch_sequence:u64,touch_query_attempts:u8,touch_query_last:Option<Instant>,pointer_screen:Option<u64>,anchor_after_switch:bool,watch:bool,began:Instant}
struct Worker {rt:Runtime,peer:Option<Peer>}
static WORKER:OnceLock<Mutex<Worker>>=OnceLock::new();
// Only the short clipboard critical section is shared with the synchronous
// revoke path. Never wait for WORKER, account storage, or a data-channel send.
static CLIPBOARD_PEER:Mutex<Option<(u64,std::sync::Weak<Observed>)>>=Mutex::new(None);
#[no_mangle]
pub extern "C" fn s5_cancel_settings(generation:u64,revision:u64)->i32 {
 let state=CLIPBOARD_PEER.lock().ok().and_then(|entry|entry.as_ref()
     .filter(|(id,_)|generation!=0 && *id==generation).and_then(|(_,peer)|peer.upgrade()));
 let Some(state)=state else{return 0};
 state.settings.cancel(revision);
 1
}
#[no_mangle]
pub extern "C" fn s5_revoke_clipboard(generation:u64,revision:u64)->i32 {
 let state=CLIPBOARD_PEER.lock().ok().and_then(|entry|entry.as_ref()
     .filter(|(id,_)|generation!=0 && *id==generation).and_then(|(_,peer)|peer.upgrade()));
 let Some(state)=state else{return 0};
 let revoked=state.clipboard.lock().is_ok_and(|mut clip|clip.revoke(revision));
 i32::from(revoked)
}
#[cfg(feature="rtp-diagnostics")]
async fn diagnostic_snapshot(p:&Peer)->Value{
 let answer=p.state.answer_diagnostics.lock().unwrap().clone();
 let offer=p.state.offer_diagnostics.lock().unwrap().clone();
 let answer_available=answer.is_object();let offer_available=offer.is_object();
 let answer=if answer_available{answer}else{json!({"videoSections":[]})};
 let offer=if offer_available{offer}else{json!({"videoSections":[]})};
 let selected_pt=answer["videoSections"].as_array().and_then(|a|a.first())
  .and_then(|v|v["h264PayloadType"].as_u64()).and_then(|v|u8::try_from(v).ok());
 let negotiated:Vec<Value>=offer["videoSections"].as_array().zip(answer["videoSections"].as_array())
  .map(|(o,a)|o.iter().zip(a).map(|(x,y)|json!({
   "midExtension":x["midExtension"]==true&&y["midExtension"]==true,
   "ridExtension":x["ridExtension"]==true&&y["ridExtension"]==true,
   "repairedRidExtension":x["repairedRidExtension"]==true&&y["repairedRidExtension"]==true
  })).collect()).unwrap_or_default();
 let pt=selected_pt.unwrap_or(if p.codec==2{96}else{102});
 let Ok((srtp,demux))=tokio::time::timeout(Duration::from_millis(150),p.pc.rtp_diagnostics(pt)).await else {
  return json!({"directSwitchEnabled":cfg!(feature="direct-screen-setting"),"portraitScaleBypassed":cfg!(feature="portrait-no-scale-rpc"),"offer":offer,"answer":answer,"offerAvailable":offer_available,"answerAvailable":answer_available,"negotiatedVideoExtensions":negotiated,
   "selectedPayloadType":selected_pt,"sampledPayloadType":pt,"srtp":null,"demux":null,"diagnosticTimedOut":true});
 };
 json!({"directSwitchEnabled":cfg!(feature="direct-screen-setting"),"portraitScaleBypassed":cfg!(feature="portrait-no-scale-rpc"),"offer":offer,"answer":answer,"offerAvailable":offer_available,"answerAvailable":answer_available,"negotiatedVideoExtensions":negotiated,"selectedPayloadType":selected_pt,"sampledPayloadType":pt,
  "srtp":srtp.map(|v|json!({"packets":v[0],"nonemptyPackets":v[1],"payloadBytes":v[2],"paddingOnly":v[3],"selectedPayloadPackets":v[4],"selectedPayloadBytes":v[5],"invalidPadding":v[6],"rawPackets":v[7],"rawBytes":v[8],"authRejected":v[9],"replayRejected":v[10],"otherRejected":v[11],"selectedRawPackets":v[12],"selectedRawBytes":v[13],"selectedAuthRejected":v[14],"selectedReplayRejected":v[15],"selectedOtherRejected":v[16]})),
  "demux":{"unknownStreams":demux[0],"errors":demux[1],"missingMidExtension":demux[2],"missingRidExtension":demux[3],"noMatchingRid":demux[4],"probeFailed":demux[5],"unknownCodec":demux[6],"otherError":demux[7],"midPresent":demux[8],"ridPresent":demux[9],"midMatched":demux[10],"ridMatched":demux[11],"payloadTypeKnown":demux[12],"bound":demux[13],"probeOverflow":demux[14],"probePayloadPackets":demux[15],"probePayloadBytes":demux[16],"probePaddingOnly":demux[17],"probeSelectedPackets":demux[18],"probeSelectedBytes":demux[19]},"diagnosticTimedOut":false})
}
extern "C" {
    fn s5_video_progress(epoch: u64, rendered: *mut u32, need_idr: *mut bool) -> bool;
    fn s5_video_slot_progress(slot: u32, generation: u32, epoch: u64, rendered: *mut u32, need_idr: *mut bool) -> bool;
}

fn mac_video_pli_due(
    watchdog: &mut crate::keyframe::Watchdog, route: Option<crate::multistream::Route>,
    epoch: u64, loss: &mut bool, unlocked: bool,
) -> bool {
    let (mut rendered, mut need_idr) = (0, false);
    let active = unsafe {
        match route {
            Some(r) => s5_video_slot_progress(r.slot, r.generation, r.epoch, &mut rendered, &mut need_idr),
            None => s5_video_progress(epoch, &mut rendered, &mut need_idr),
        }
    };
    active && watchdog.poll(Instant::now(), rendered, need_idr, std::mem::take(loss), unlocked)
}

async fn send_video_pli(weak: std::sync::Weak<RTCPeerConnection>, ssrc: u32) -> bool {
    if let Some(pc) = weak.upgrade() {
        pc.write_rtcp(&[Box::new(webrtc::rtcp::payload_feedbacks::picture_loss_indication::PictureLossIndication {
            sender_ssrc: 0, media_ssrc: ssrc,
        })]).await.is_ok_and(|bytes| bytes > 0)
    } else { false }
}

extern "C" {fn s5_audio_push(seq:u16,timestamp:u32,data:*const u8,size:usize);fn s5_audio_stop();}
extern "C" {fn s5_video_fps_for_size(w:u32,h:u32)->u32;fn s5_video_size_supported(w:u32,h:u32)->bool;fn s5_video_begin_epoch(epoch:u64);fn s5_video_observed(epoch:u64,w:u32,h:u32)->bool;fn s5_video_observed_size(epoch:u64,w:*mut u32,h:*mut u32)->bool;fn s5_video_sdp_level()->u32;fn s26_discontinuity();fn s5_video_rtp_queue_sample(ms:u64);fn s5_video_slot_ready_codec(slot:u32,generation:u32)->u32;fn s5_video_slot_size_supported(slot:u32,generation:u32,w:u32,h:u32)->bool;fn s5_video_slot_begin_epoch(slot:u32,generation:u32,epoch:u64);fn s5_video_slot_rtp_queue_sample(slot:u32,generation:u32,ms:u64);fn s5_video_slot_observed(slot:u32,generation:u32,epoch:u64,w:u32,h:u32)->bool;fn s5_video_slot_observed_size(slot:u32,generation:u32,epoch:u64,w:*mut u32,h:*mut u32)->bool;}
impl Observed {
 fn observe_display(&self,data:&[u8],mac_target:bool,multi_video:bool,data_only:bool){
  let mut display=self.advanced.lock().unwrap();
  display.observe_channel(data,data_only,|epoch|unsafe{s5_video_begin_epoch(epoch)});
  if mac_target&&display.input_blocked(){self.hold.stop();}
  if multi_video {
   let inventory=display.multi_inventory();
   drop(display);
   let mut multi=self.multi.lock().unwrap();
   multi.observe(data,&inventory);
   for (slot,generation,epoch) in multi.lanes(){
    unsafe{s5_video_slot_begin_epoch(slot,generation,epoch)}
   }
  }
 }
}
fn refresh_stream_fps(p:&Peer) {
 if p.multi_video || p.mapping_only || p.files_only || p.lock_only || p.catalog_only || p.terminal_only {return;}
 let fps=unsafe{s5_video_fps_for_size(0,0)};
 let epoch=p.state.advanced.lock().unwrap().epoch();
 let (mut width,mut height)=(0,0);
 let observed=unsafe{s5_video_observed_size(epoch,&mut width,&mut height)};
 let mut center=p.state.center.lock().unwrap();
 if fps>0{center.set_decoder_fps(fps);}
 center.set_observed_size(observed.then_some((width,height)));
}
 fn display_sample(p: &Peer) -> Value {
     let privacy=p.state.center.lock().unwrap().privacy_current;
     let mut super_screen=p.state.center.lock().unwrap().super_screen_snapshot();
     let display_mode=p.state.center.lock().unwrap().display_mode_status();
     let mut a = p.state.advanced.lock().unwrap();
     if let Some(next)=a.follow_privacy(privacy){unsafe{s5_video_begin_epoch(next)}}
    let epoch = a.epoch();
    let (w, h) = a.target_size().unwrap_or((0, 0));
    let observed = unsafe { s5_video_observed(epoch, 0, 0) };
    let matches = unsafe { s5_video_observed(epoch, w as u32, h as u32) };
    let portrait = if a.stream_scale_seq().is_some() { None } else { a.active_id().and_then(|id| p.portrait_attempts.get(&(id as u32))) };
    let ready = if a.is_stream_scale() {
        let (mut actual_w, mut actual_h) = (0, 0);
        let size_observed = unsafe { s5_video_observed_size(epoch, &mut actual_w, &mut actual_h) };
        let source = a.stream_scale_source().unwrap_or((0,0));
        let seq = portrait.map(|attempt| attempt.seq).or_else(|| a.stream_scale_seq());
        let sent = portrait.is_none_or(|attempt| attempt.sent);
        sent && seq.is_some_and(|seq| p.state.center.lock().unwrap().request_ack(seq) == Some(true)) &&
            size_observed && stream_aspect_matches(actual_w, actual_h, source.0, source.1)
    } else if p.direct_switch_active {
        let (mut actual_w,mut actual_h)=(0,0);
        let seen=unsafe{s5_video_observed_size(epoch,&mut actual_w,&mut actual_h)};
        let source=a.stream_scale_source().unwrap_or((0,0));
        seen && stream_aspect_matches(actual_w,actual_h,source.0,source.1)
    } else { true };
    a.observe_frame(observed && ready, matches);
    if p.mac_target && !p.multi_video {
  let was_ok=super_screen["state"]=="ok";
  a.resolve_mac_super(&mut super_screen);
  if was_ok && super_screen["state"]=="error"{p.state.center.lock().unwrap().mac_super_timeout();}
  a.virtual_ops.tick_timeout();
  if let Some(next)=a.fallback_failed_switch() {
   unsafe{s5_video_begin_epoch(next.epoch)};
   *p.state.fallback_switch.lock().unwrap()=Some(next);
  }
 }
    let mut status = a.snapshot();
    status["directScreenSetting"] = json!(crate::advanced_controls::direct_switch_enabled(p.multi_video));
    status["superScreen"] = super_screen;
    status["displayMode"] = display_mode;
    if let Some(attempt) = portrait {
        let (mut actual_w, mut actual_h) = (0, 0);
        let seen = unsafe { s5_video_observed_size(epoch, &mut actual_w, &mut actual_h) };
        status["streamRenderWidth"] = json!(seen.then_some(actual_w));
        status["streamRenderHeight"] = json!(seen.then_some(actual_h));
        status["streamMaxWidth"] = json!(attempt.width);
        status["streamMaxHeight"] = json!(attempt.height);
        status["streamWithinBudget"] = json!(seen.then_some(actual_w <= attempt.width && actual_h <= attempt.height));
    }
    if a.is_stream_scale() && portrait.is_none() {
        let (mut actual_w, mut actual_h) = (0, 0);
        let seen = unsafe { s5_video_observed_size(epoch, &mut actual_w, &mut actual_h) };
        status["streamRenderWidth"] = json!(seen.then_some(actual_w));
        status["streamRenderHeight"] = json!(seen.then_some(actual_h));
        status["streamMaxWidth"] = json!(w);
        status["streamMaxHeight"] = json!(h);
        status["streamWithinBudget"] = json!(seen.then_some(u64::from(actual_w) <= w && u64::from(actual_h) <= h));
    }
    // Handshake truth: what desktop_shape() advertises to the host (local screen
    // size vs decoder envelope). Logged every metrics tick via UUS5.
    let shape = crate::wire::desktop_shape();
    let decoder_limit = shape.decoders.first().map_or((0u32,0u32), |d|(d.width,d.height));
    status["desktopShapeSize"] = json!({"width":shape.width,"height":shape.height});
    status["decoderLimitSize"] = json!({"width":decoder_limit.0,"height":decoder_limit.1});
    status["desktopShapeCapability"] = json!({"fps":shape.fps,"chroma":shape.chroma,"decoders":shape.decoders,"codecs":shape.codecs});
    status
}
use crate::multistream::{portrait_size,portrait_aspect_matches,stream_aspect_matches};
fn portrait_status(p: &Peer) -> Value {
    let display = p.state.advanced.lock().unwrap().snapshot();
    let center = p.state.center.lock().unwrap();
    json!(p.portrait_attempts.iter().map(|(&id, a)| {
        let current = display["screens"].as_array()
            .and_then(|rows| rows.iter().find(|s| s["id"] == id))
            .map(|s| s["currentResolution"].clone()).unwrap_or(Value::Null);
        let ack = center.request_ack(a.seq);
        let (mut actual_w,mut actual_h)=(0,0);
        let observed=if p.multi_video {
            p.state.multi.lock().unwrap().route_for(id).is_some_and(|route|unsafe{
                s5_video_slot_observed_size(route.slot,route.generation,route.epoch,&mut actual_w,&mut actual_h)
            })
        } else {
            display["displayEpoch"].as_u64().is_some_and(|epoch|unsafe{s5_video_observed_size(epoch,&mut actual_w,&mut actual_h)})
        };
        let source_w=a.before["width"].as_u64().and_then(|v|u32::try_from(v).ok()).unwrap_or(0);
        let source_h=a.before["height"].as_u64().and_then(|v|u32::try_from(v).ok()).unwrap_or(0);
        let error = a.error.or_else(|| {
            if !a.sent { Some("portrait_setting_send_failed") }
            else if ack == Some(false) { Some("portrait_setting_rejected") }
            else if ack.is_none() && a.began.elapsed() >= Duration::from_secs(12) {
                Some("portrait_setting_ack_timeout")
            } else { None }
        });
        json!({"screenId": id, "width": a.width, "height": a.height, "seq": a.seq,
            "sent": a.sent, "ack": ack, "error": error,
            "beforeResolution": a.before, "currentResolution": current,
            "renderWidth":observed.then_some(actual_w),"renderHeight":observed.then_some(actual_h),
            "expectedWidth":a.expected_width,"expectedHeight":a.expected_height, "exactOutput":observed.then_some(actual_w==a.expected_width&&actual_h==a.expected_height),
            "withinBudget":observed.then_some(actual_w<=a.width&&actual_h<=a.height),
            "aspectCompatible":observed.then_some(portrait_aspect_matches(actual_w,actual_h,source_w,source_h))})
    }).collect::<Vec<_>>())
}
async fn portrait_advance(p: &mut Peer) {
    if cfg!(feature="portrait-no-scale-rpc") || p.direct_switch_active { return; }
    if p.files_only || p.catalog_only || p.lock_only || p.terminal_only || p.channels[1].ready_state() != RTCDataChannelState::Open { return; }
    let display = p.state.advanced.lock().unwrap().snapshot();
    let routes: Vec<(u32, Option<(u32, u32)>)> = if p.multi_video {
        p.state.multi.lock().unwrap().routes().into_iter()
            .map(|r| (r.screen, Some((r.slot, r.generation)))).collect()
    } else {
        display["selectedScreen"].as_u64().and_then(|id| u32::try_from(id).ok())
            .map(|id| vec![(id, None)]).unwrap_or_default()
    };
    let active_ids: Vec<u32> = if p.multi_video {
        p.state.multi.lock().unwrap().snapshot()["streams"].as_array()
            .map(|rows| rows.iter().filter(|s| s["open"] == true)
                .filter_map(|s| s["screenId"].as_u64().and_then(|v| u32::try_from(v).ok())).collect())
            .unwrap_or_default()
    } else {
        display["requestedScreen"].as_u64().or_else(|| display["selectedScreen"].as_u64())
            .and_then(|v| u32::try_from(v).ok()).into_iter().collect()
    };
    p.portrait_attempts.retain(|id, _| active_ids.contains(id));
    p.manual_scale_screens.retain_active(&active_ids);
    if p.multi_video {
        let center = p.state.center.lock().unwrap();
        let mut multi = p.state.multi.lock().unwrap();
        for (&id, a) in &p.portrait_attempts {
            multi.mark_configured(id, a.sent && center.request_ack(a.seq) == Some(true));
        }
    }
    for (id, slot) in routes {
        if p.portrait_attempts.contains_key(&id) || p.manual_scale_screens.active(id) { continue; }
        let Some(screen) = display["screens"].as_array().and_then(|rows| rows.iter().find(|s| s["id"] == id)) else { continue; };
        let size = screen.get("currentResolution").filter(|s| s.is_object())
            .or_else(|| screen.get("initial").filter(|s| s.is_object()));
        let Some(size) = size else { continue; };
        let (Some(w), Some(h)) = (
            size["width"].as_u64().and_then(|v| u32::try_from(v).ok()),
            size["height"].as_u64().and_then(|v| u32::try_from(v).ok()),
        ) else { continue; };
        if h <= w { continue; }
        let supported = |x, y| unsafe {
            if let Some((s, g)) = slot { s5_video_slot_size_supported(s, g, x, y) }
            else { s5_video_size_supported(x, y) }
        };
        if supported(w, h) { continue; }
        let output = portrait_size(w, h, supported);
        let Some((width, height)) = output else {
            p.portrait_attempts.insert(id, PortraitAttempt {
                seq: 0, width: 0, height: 0, expected_width: 0, expected_height: 0, sent: false, began: Instant::now(),
                before: size.clone(), error: Some("portrait_decoder_size_unsupported"),
            });
            continue;
        };
        if p.multi_video {
            let route = p.state.multi.lock().unwrap().set_size(id, width, height);
            if let Ok(route) = route {
                unsafe { s5_video_slot_begin_epoch(route.slot, route.generation, route.epoch) }
            } else { continue; }
        } else {
            let mut a = p.state.advanced.lock().unwrap();
            a.begin_stream_scale(u64::from(id), width as u64, height as u64);
            unsafe { s5_video_begin_epoch(a.epoch()) };
        }
        let profile_screen=display["screens"].as_array().and_then(|rows|rows.iter().find(|s|s["id"]==id)).unwrap_or(&Value::Null);
        let profile_enabled=cfg!(feature="reported-portrait-profile") && !p.multi_video && !p.direct_switch_active;
        let (seq, packet) = p.state.center.lock().unwrap().portrait_stream_with_report(id, width, height, profile_enabled, profile_screen);
        let ok = matches!(tokio::time::timeout(Duration::from_secs(2),
            p.channels[1].send_text_bytes(&bytes::Bytes::from(packet))).await, Ok(Ok(_)));
        p.state.center.lock().unwrap().sent(seq, usize::from(ok));
        if !p.multi_video { p.state.advanced.lock().unwrap().mark_sent(ok); }
        p.portrait_attempts.insert(id, PortraitAttempt {
            seq, width, height, expected_width: width, expected_height: height, sent: ok, began: Instant::now(), before: size.clone(), error: None,
        });
    }
}
fn now_ms()->u64{std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap_or_default().as_millis()as u64}
async fn send_files(state:&Arc<Observed>,channels:&[Arc<RTCDataChannel>],messages:Vec<crate::files::Outbound>){
 for mut item in messages {
  let Some(channel)=channels.get(item.channel) else{continue};
  let mut desktop=state.files.lock().unwrap().desktop_guard();
  let sent=tokio::select! {
   biased;
   _=item.revoked.changed()=>continue,
   _=async{if let Some(guard)=desktop.as_mut(){let _=guard.changed().await;}else{std::future::pending::<()>().await}}=>continue,
   result=async {
    channel.ready_state()==RTCDataChannelState::Open &&
     matches!(tokio::time::timeout(Duration::from_secs(2),channel.send(&bytes::Bytes::from(item.data))).await,Ok(Ok(_)))
   }=>result,
  };
  let mut files=state.files.lock().unwrap();
  if matches!(item.revoked.has_changed(),Ok(false))&&!files.desktop_revoked(){files.sent(item.request_id,sent,now_ms());}
 }
}

fn error(s:&str)->Value{json!({"error":s})}
fn config(v:&Value)->Result<RTCConfiguration,&'static str>{
 let a=v["iceServers"].as_array().filter(|a|a.len()<=32).ok_or("invalid_ice_servers")?;let mut servers=vec![];
 for s in a {let urls=match &s["urls"]{Value::String(s)=>vec![s.clone()],Value::Array(a)if a.len()<=16=>a.iter().map(|v|v.as_str().map(str::to_owned).ok_or("invalid_ice_url")).collect::<Result<Vec<_>,_>>()?,_=>return Err("invalid_ice_urls")};
  if urls.is_empty()||urls.iter().any(|u|u.len()>4096||!["stun:","stuns:","turn:","turns:"].iter().any(|p|u.starts_with(p))){return Err("invalid_ice_scheme")}
  let string=|k|match s.get(k){Some(Value::String(s))if s.len()<=8192=>Ok(s.clone()),None=>Ok(String::new()),_=>Err("invalid_ice_auth")};
  servers.push(RTCIceServer{urls,username:string("username")?,credential:string("credential")?,credential_type:webrtc::ice_transport::ice_credential_type::RTCIceCredentialType::Password});
 }
 let relay=match v.get("force_relay"){Some(Value::Bool(b))=>*b,None=>false,_=>return Err("invalid_relay_policy")};if relay&&!servers.iter().any(|s|s.urls.iter().any(|u|u.starts_with("turn:")||u.starts_with("turns:"))){return Err("relay_without_turn")}
 Ok(RTCConfiguration{ice_servers:servers,ice_transport_policy:if relay{RTCIceTransportPolicy::Relay}else{RTCIceTransportPolicy::All},..Default::default()})
}
async fn open(c:RTCConfiguration,room_generation:u64,mac_target:bool,mac_watch:bool,assist:bool,files_only:bool,catalog_only:bool,lock_only:bool,terminal_only:bool,multi_video:bool,renderer_limit:usize,codec:u32,level:u32,decoder_width:u32,decoder_height:u32,decoder_fps:u32,initial_fps:u64,cursor_capture:bool,port_mapping:Option<BoundMapping>)->Result<(Peer,String),&'static str>{
 if terminal_only&&(files_only||catalog_only||lock_only||multi_video){return Err("conflicting_session_roles")}
 let mapping_only=port_mapping.is_some();
 if mapping_only&&(files_only||catalog_only||lock_only||terminal_only||multi_video){return Err("conflicting_session_roles")}
 let data_only=files_only||catalog_only||lock_only||terminal_only||mapping_only;
 let video_sections=if data_only{0}else if multi_video{renderer_limit}else{1};
 if multi_video&&video_sections==0{return Err("primary_decoder_not_ready");}
 let mut settings=SettingEngine::default();settings.set_network_types(vec![webrtc::ice::network_type::NetworkType::Udp4]);settings.set_ice_multicast_dns_mode(webrtc::ice::mdns::MulticastDnsMode::Disabled);
 // Give host candidates a head start. Only verified direct pairs can
 // be nominated earlier. Keep relay and failure timers unchanged.
 if !data_only {
  settings.set_srflx_acceptance_min_wait(Some(Duration::from_millis(180)));
  settings.set_prflx_acceptance_min_wait(Some(Duration::from_millis(350)));
 }
 let mut engine=MediaEngine::default();
 let hevc_fmtp=if codec==2{Some(crate::nal_policy::hevc_fmtp(level).ok_or("hevc_level_unverified")?)}else{None};let video_mime=if codec==2{"video/H265"}else{"video/H264"};let video_fmtp=hevc_fmtp.as_deref().unwrap_or(crate::wire::H264_FMTP);let video_pt=if codec==2{96}else{102};
 for (kind,mime,rate,channels,fmtp,pt) in [(RTPCodecType::Video,video_mime,90000,0,video_fmtp,video_pt),(RTPCodecType::Audio,"audio/opus",48000,2,"minptime=10;useinbandfec=1",111)]{engine.register_codec(RTCRtpCodecParameters{capability:RTCRtpCodecCapability{mime_type:mime.into(),clock_rate:rate,channels,sdp_fmtp_line:fmtp.into(),..Default::default()},payload_type:pt,..Default::default()},kind).map_err(|_|"codec_register_failed")?;}
 for uri in [crate::orientation::CVO_URI,"http://www.webrtc.org/experiments/rtp-hdrext/video-capture-index","http://www.webrtc.org/experiments/rtp-hdrext/video-frame-is-new-frame"]{engine.register_header_extension(RTCRtpHeaderExtensionCapability{uri:uri.into()},RTPCodecType::Video,None).map_err(|_|"rtp_extension_failed")?;}
 for (kind,uri) in [(RTPCodecType::Audio,"urn:ietf:params:rtp-hdrext:sdes:mid"),(RTPCodecType::Video,"urn:ietf:params:rtp-hdrext:sdes:mid"),(RTPCodecType::Video,"urn:ietf:params:rtp-hdrext:sdes:rtp-stream-id"),(RTPCodecType::Video,"urn:ietf:params:rtp-hdrext:sdes:repaired-rtp-stream-id")]{engine.register_header_extension(RTCRtpHeaderExtensionCapability{uri:uri.into()},kind,None).map_err(|_|"rtp_extension_failed")?;}
 let registry=webrtc::api::interceptor_registry::register_default_interceptors(webrtc::interceptor::registry::Registry::new(),&mut engine).map_err(|_|"interceptors_failed")?;
 let api=APIBuilder::new().with_media_engine(engine).with_setting_engine(settings).with_interceptor_registry(registry).build();let pc=Arc::new(api.new_peer_connection(c).await.map_err(|_|"peer_create_failed")?);
 let (tx,rx)=mpsc::channel(256);let overflow=Arc::new(AtomicU64::new(0));let over=overflow.clone();let weak=Arc::downgrade(&pc);
 pc.on_ice_candidate(Box::new(move|c|{let tx=tx.clone();let weak=weak.clone();let over=over.clone();Box::pin(async move{if let Some(c)=c{if let Ok(mut c)=c.to_json(){if let Some(pc)=weak.upgrade(){if let Some(local)=pc.local_description().await{if let Some(mid)=local.sdp.lines().find_map(|l|l.strip_prefix("a=mid:")){c.sdp_mid=Some(mid.trim().into());c.sdp_mline_index=Some(0);}}}if let Ok(v)=serde_json::to_value(c){if tx.try_send(v).is_err(){over.fetch_add(1,Ordering::Relaxed);}}}}})}));
 let state=Arc::new(Observed::default());
 state.mac_watch.store(mac_watch,Ordering::Release);
 state.clipboard.lock().unwrap().bind_target(mac_target);
 let ice_timing=Arc::new(IceTiming::default());
 if !data_only || mac_target {
  let observed=state.clone();
  let timing=ice_timing.clone();
  pc.on_ice_connection_state_change(Box::new(move |phase| {
   use webrtc::ice_transport::ice_connection_state::RTCIceConnectionState as Ice;
   if mac_target {
    match phase {
     Ice::Disconnected|Ice::Failed|Ice::Closed=>{
      observed.disconnected.store(true,Ordering::Release);
      observed.hold.stop();
      observed.clipboard.lock().unwrap().disable();
     }
     Ice::Connected|Ice::Completed=>observed.disconnected.store(false,Ordering::Release),
     _=>()
    }
   }
   let stamp=match phase {
    Ice::Checking=>Some(&timing.checking),
    Ice::Connected|Ice::Completed=>Some(&timing.connected),
    _=>None,
   };
   if let Some(field)=stamp {let _=field.compare_exchange(0,now_ms(),Ordering::Relaxed,Ordering::Relaxed);}
   Box::pin(async {})
  }));
 }
 if !data_only{crate::cursor_shape::reset_global();}{let mut center=state.center.lock().unwrap();center.set_codec(codec);center.set_decoder_size(decoder_width,decoder_height);center.set_decoder_fps(decoder_fps);center.set_initial_fps(initial_fps);center.set_cursor_capture(cursor_capture);center.set_mac_target(mac_target);}{
  let mut controls=state.advanced.lock().unwrap();
  controls.set_mac_target(mac_target);
  controls.set_mac_multi(mac_target&&multi_video);
  controls.set_mac_assist(mac_target&&assist);
 }{
  let mut files=state.files.lock().unwrap();
  files.set_mac_posix(mac_target);
  files.set_tools_blocked(mac_target&&(mac_watch||assist||(data_only&&!files_only)),now_ms());
 }if multi_video{*state.multi.lock().unwrap()=crate::multistream::Streams::new(video_sections);}if data_only{state.center.lock().unwrap().revoke_unlock();}let readers:Arc<Mutex<Vec<JoinHandle<()>>>>=Arc::default();let video_readers=Arc::new(Mutex::new((0..video_sections).map(|_|Vec::<(u64,JoinHandle<()>)>::new()).collect::<Vec<_>>()));
 let (packets,mut media)=mpsc::channel::<(u64,Instant,webrtc::rtp::packet::Packet,u8)>(512);let (multi_packets,mut multi_media)=mpsc::channel::<(crate::multistream::Route,Instant,webrtc::rtp::packet::Packet,u8)>(512);let (stop,mut done)=watch::channel(false);
 let st=state.clone();let weak=Arc::downgrade(&pc);
 let processor=tokio::spawn(async move {if multi_video{let mut caps:Vec<Option<(crate::multistream::Route,crate::capture::Capture)>>=(0..video_sections).map(|_|None).collect();let mut ssrc=vec![0u32;video_sections];let mut pli=vec![Instant::now()-Duration::from_secs(1);video_sections];let mut pli_attempts=vec![0u8;video_sections];let mut route_started=vec![Instant::now();video_sections];let mut watchdogs:Vec<_>=(0..video_sections).map(|_| crate::keyframe::Watchdog::default()).collect();
 let mut sampled=vec![Instant::now()-Duration::from_secs(1);video_sections];let mut tick=tokio::time::interval(Duration::from_millis(40));
 loop {
  let reorder_deadline = caps.iter().flatten().filter_map(|(_, cap)| cap.reorder_deadline()).min();
  tokio::select! {
   p=multi_media.recv()=>{let Some((route,queued,p,cvo_id))=p else{break};let guard=st.multi.lock().unwrap();if !guard.route_current(route){continue}let i=route.track;if caps[i].as_ref().map(|v|v.0)!=Some(route){unsafe{s5_video_slot_begin_epoch(route.slot,route.generation,route.epoch)};caps[i]=Some((route,crate::capture::Capture::for_slot(route.epoch,route.slot,route.generation,codec)));route_started[i]=Instant::now();pli_attempts[i]=0;watchdogs[i].reset_route();}unsafe{s5_video_slot_rtp_queue_sample(route.slot,route.generation,queued.elapsed().as_millis() as u64)};ssrc[i]=p.header.ssrc;st.packets.fetch_add(1,Ordering::Relaxed);caps[i].as_mut().unwrap().1.push(p,cvo_id,queued);drop(guard);},
   _=crate::capture::wait_for_reorder_deadline(reorder_deadline)=>{
    let now = Instant::now();
    let multi = st.multi.lock().unwrap();
    for active in &mut caps {
     let Some((route, cap)) = active else { continue };
     if !multi.route_current(*route) {
      *active = None;
     } else if cap.reorder_deadline().is_some_and(|deadline| deadline <= now) {
      cap.expire();
     }
    }
   },
   _=tick.tick()=>{
    let unlocked = mac_target && st.center.try_lock().is_ok_and(|mut c| c.take_video_unlock());
    for i in 0..video_sections {
     let (route,last_ssrc)={let m=st.multi.lock().unwrap();(m.route(i),m.stats[i].ssrc)};
     let Some(route)=route else { caps[i]=None; watchdogs[i].reset_route(); continue };
     if caps[i].as_ref().map(|v|v.0)!=Some(route) {
      unsafe{s5_video_slot_begin_epoch(route.slot,route.generation,route.epoch)};
      caps[i]=Some((route,crate::capture::Capture::for_slot(route.epoch,route.slot,route.generation,codec)));
      ssrc[i]=last_ssrc;
      pli_attempts[i]=0;
      route_started[i]=Instant::now();
      watchdogs[i].reset_route();
     }
     if !st.multi.lock().unwrap().route_current(route){caps[i]=None;continue}
     let cap=&mut caps[i].as_mut().unwrap().1;
     cap.expire();
     let (width,height)={let m=st.multi.lock().unwrap();m.preferences(route.screen).map(|(_,_,w,h)|(w,h)).unwrap_or((0,0))};
     let observed=if width==0||height==0 {
      unsafe{s5_video_slot_observed(route.slot,route.generation,route.epoch,0,0)}
     }else{
      let(mut w,mut h)=(0,0);
      (unsafe{s5_video_slot_observed_size(route.slot,route.generation,route.epoch,&mut w,&mut h)})&&portrait_aspect_matches(w,h,width,height)
     };
     if !mac_target {
      match watchdogs[i].finish() {
       Some(true)=>pli_attempts[i]=pli_attempts[i].saturating_add(1),
       Some(false)=>cap.request_pli=true,
       None=>(),
      }
     }
     let stats=(sampled[i].elapsed()>=Duration::from_millis(200)).then(|| cap.stats(&watchdogs[i]));
     {
      let mut m=st.multi.lock().unwrap();
      if !m.route_current(route){continue}
      m.mark_observed(route,observed);
      if let Some(stats)=stats {m.stats[i].capture=stats;sampled[i]=Instant::now();}
     }
     if ssrc[i]==0 {continue}
     let due=if mac_target {
      !st.disconnected.load(Ordering::Acquire) &&
       mac_video_pli_due(&mut watchdogs[i],Some(route),route.epoch,&mut cap.request_pli,unlocked)
     }else{
      (cap.request_pli&&pli[i].elapsed()>=Duration::from_millis(250))||
       crate::multistream::startup_pli_due(route_started[i].elapsed(),pli[i].elapsed(),cap.frames.accepted,pli_attempts[i])
     };
     if due && st.multi.lock().unwrap().route_current(route) &&
        watchdogs[i].send(done.clone(),send_video_pli(weak.clone(),ssrc[i])) {
      cap.request_pli=false;
      pli[i]=Instant::now();
     }
    }
   },
   _=done.changed()=>break
  }}
  return;
 }
 if data_only{let _=done.changed().await;return;}
 let mut cap=crate::capture::Capture::new(codec);let mut tick=tokio::time::interval(Duration::from_millis(40));let mut ssrc=0;let mut last_pli=Instant::now()-Duration::from_millis(250);let mut pli_attempts=0u8;let mut epoch=0;let mut recovering=false;
  let mut watchdog=crate::keyframe::Watchdog::default();
  let mut sampled=Instant::now()-Duration::from_secs(1);
  let mut sent_startup=false;
  let mut first_packet_at: Option<Instant> = None;
  let mut startup_rendered = false;
  loop {let current_epoch=st.advanced.lock().unwrap().epoch();if epoch!=current_epoch{epoch=current_epoch;cap=crate::capture::Capture::for_epoch(epoch,codec);pli_attempts=0;last_pli=Instant::now()-Duration::from_millis(250);recovering=true;watchdog.reset_route();}
   let mut video_tick=false;
   let reorder_deadline = cap.reorder_deadline();
   tokio::select!{p=media.recv()=>{let Some((packet_epoch,queued,p,cvo_id))=p else{break};unsafe{s5_video_rtp_queue_sample(queued.elapsed().as_millis().min(u64::MAX as u128) as u64)};let (current,allowed)={let a=st.advanced.lock().unwrap();(a.epoch(),a.accepts_media())};if !allowed||packet_epoch!=current{continue;}
    if epoch!=current||(ssrc!=0&&ssrc!=p.header.ssrc){epoch=current;cap=crate::capture::Capture::for_epoch(epoch,codec);unsafe{s26_discontinuity()};recovering=true;watchdog.reset_route();}
    first_packet_at.get_or_insert_with(Instant::now);
    ssrc=p.header.ssrc;st.packets.fetch_add(1,Ordering::Relaxed);st.traffic.lock().unwrap().packet(p.header.ssrc,p.header.sequence_number,p.payload.len());cap.push(p,cvo_id,queued);},
    _=crate::capture::wait_for_reorder_deadline(reorder_deadline)=>cap.expire(),
    _=tick.tick()=>{cap.expire();video_tick=true;},_=done.changed()=>{break}}
   st.aus.store(cap.frames.total(),Ordering::Relaxed);
   if video_tick && sampled.elapsed()>=Duration::from_millis(200) {
    let sample=cap.counters(&watchdog);
    *st.legacy_capture.lock().unwrap()=sample;
    sampled=Instant::now();
   }
   if mac_target {
    // Sample even with no incoming RTP. Never switch/restart capture or drop
    // the held picture just because a Mac reports a lock-state transition.
    if video_tick && ssrc!=0 && !st.disconnected.load(Ordering::Acquire) {
     let allowed={let a=st.advanced.lock().unwrap();a.epoch()==epoch && a.accepts_media()};
     if allowed {
      let unlocked=st.center.try_lock().is_ok_and(|mut c| c.take_video_unlock());
      if mac_video_pli_due(&mut watchdog,None,epoch,&mut cap.request_pli,unlocked) {
       watchdog.send(done.clone(),send_video_pli(weak.clone(),ssrc));
      }
     }
    }
    continue;
   }
   if cap.frames.accepted>0{recovering=false;}
   if video_tick {
    match watchdog.finish() {
     Some(true) if sent_startup=>pli_attempts=pli_attempts.saturating_add(1),
     Some(false)=>cap.request_pli=true,
     _=>(),
    }
   }
   // Receiving an access unit does not guarantee the decoder has rendered a frame.
   let startup_pli = !startup_rendered && first_packet_at.is_some_and(|started| {
       crate::multistream::startup_pli_due(started.elapsed(), last_pli.elapsed(), 0, pli_attempts)
   }) && {
       startup_rendered = unsafe { s5_video_observed(epoch, 0, 0) };
       !startup_rendered
   };
   if ssrc!=0&&(startup_pli||((cap.request_pli||recovering)&&last_pli.elapsed()>=Duration::from_millis(250))) &&
      watchdog.send(done.clone(),send_video_pli(weak.clone(),ssrc)) {
    cap.request_pli=false;last_pli=Instant::now();sent_startup=startup_pli;
   }
  }
 });
 let st=state.clone();let rs=readers.clone();let video_tasks=video_readers.clone();
 pc.on_track(Box::new(move|track,receiver,transceiver|{
  let tx=packets.clone();let mtx=multi_packets.clone();let st=st.clone();let rs=rs.clone();let video_tasks=video_tasks.clone();
  Box::pin(async move{
   if data_only{return;}
   st.tracks.fetch_add(1,Ordering::Relaxed);
   let video=track.kind()==RTPCodecType::Video;
   let cvo_id=if video{receiver.get_parameters().await.header_extensions.iter().find(|e|e.uri==crate::orientation::CVO_URI).and_then(|e|u8::try_from(e.id).ok()).unwrap_or(0)}else{0};
   if video&&!crate::nal_policy::mime_matches(codec,&track.codec().capability.mime_type) {st.media_error.store(true,Ordering::Release);return;}
   let binding=if video {
    let mid=transceiver.mid();
    let mut multi=st.multi.lock().unwrap();
    let bound=if multi_video{multi.bind_reader(&track.id(),mid.as_deref())}else{multi.bind_legacy_reader(&track.id(),mid.as_deref())};
    match bound {
     Ok(v)=>{
      let mut tasks=video_tasks.lock().unwrap();
      tasks[v.0].retain(|(token,handle)| {if multi.reader_current(v.0,*token){true}else{handle.abort();false}});
      Some(v)
     },Err(_)=>return
    }
   } else {None};
   let registry_state=st.clone();
   let task_handles=video_tasks.clone();
   let handle=tokio::spawn(async move {
    loop {match track.read_rtp().await {
     Ok((packet,_))=>{
      if video {
       if let Some((index,token,_))=binding {
        let (alive,promoted,route,legacy_epoch)={
         let mut multi=st.multi.lock().unwrap();
         let (alive,promoted,route)=multi.packet_from(index,token,packet.header.ssrc,packet.payload.len());
         let legacy_epoch=if !multi_video&&alive{let mut a=st.advanced.lock().unwrap();if promoted{unsafe{s5_video_begin_epoch(a.transport_restart())}}Some((a.epoch(),a.accepts_media()))}else{None};
         for(s,g,e)in multi.lanes(){unsafe{s5_video_slot_begin_epoch(s,g,e)}}
         (alive,promoted,route,legacy_epoch)
        };
        if !alive{break;}
        if promoted {
         let multi=st.multi.lock().unwrap();
         let mut tasks=task_handles.lock().unwrap();
         tasks[index].retain(|(other,handle)| {if multi.reader_current(index,*other){true}else{handle.abort();false}});
        }
        if multi_video {
         if let Some(route)=route {if mtx.send((route,Instant::now(),packet,cvo_id)).await.is_err(){break;}}
        } else {
         if let Some((epoch,true))=legacy_epoch{if tx.send((epoch,Instant::now(),packet,cvo_id)).await.is_err(){break;}}
        }
        continue;
       }
       let (epoch,allowed)={let a=st.advanced.lock().unwrap();(a.epoch(),a.accepts_media())};
       if allowed&&tx.send((epoch,Instant::now(),packet,cvo_id)).await.is_err(){break;}
      } else if track.codec().capability.mime_type.eq_ignore_ascii_case("audio/opus") {
       unsafe{s5_audio_push(packet.header.sequence_number,packet.header.timestamp,packet.payload.as_ptr(),packet.payload.len())}
      }
     },Err(_)=>break
    }}
   });
   if let Some((index,token,_))=binding {
    let multi=registry_state.multi.lock().unwrap();
    let mut tasks=video_tasks.lock().unwrap();
    tasks[index].retain(|(other,existing)| {if multi.reader_current(index,*other){true}else{existing.abort();false}});
    if multi.reader_current(index,token){tasks[index].push((token,handle));}else{handle.abort();}
   }
   else {rs.lock().unwrap().push(handle);}
  })
 }));
 let microphone_track=Arc::new(TrackLocalStaticRTP::new(RTCRtpCodecCapability{mime_type:"audio/opus".into(),clock_rate:48000,channels:2,sdp_fmtp_line:"minptime=10;stereo=1;useinbandfec=1".into(),..Default::default()},"audio_0".into(),"audio_0".into()));
 let mut random=[0u8;6];getrandom::getrandom(&mut random).map_err(|_|"microphone_random_failed")?;
 let microphone_sequence=u16::from_le_bytes([random[0],random[1]]);let microphone_origin=u32::from_le_bytes([random[2],random[3],random[4],random[5]]);
 let mut channels=vec![];
 let result=async {
  if !data_only {
   for _ in 0..video_sections {
    pc.add_transceiver_from_kind(RTPCodecType::Video,Some(RTCRtpTransceiverInit{direction:RTCRtpTransceiverDirection::Recvonly,send_encodings:vec![]})).await.map_err(|_|"transceiver_failed")?;
   }
  let microphone_transceiver=pc.add_transceiver_from_track(microphone_track.clone(),Some(RTCRtpTransceiverInit{direction:RTCRtpTransceiverDirection::Sendrecv,send_encodings:vec![]})).await.map_err(|_|"microphone_transceiver_failed")?;
  let sender=microphone_transceiver.sender().await;let mut stopped=stop.subscribe();let feedback=tokio::spawn(async move{loop{tokio::select!{r=sender.read_rtcp()=>{if r.is_err(){break}},_=stopped.changed()=>break}}});readers.lock().unwrap().push(feedback);}
  for name in crate::wire::CHANNELS{channels.push(pc.create_data_channel(name,Some(RTCDataChannelInit{ordered:Some(true),..Default::default()})).await.map_err(|_|"channel_create_failed")?);}
  let control = &channels[0];
  if mac_target {
    // Upstream #278: a Mac drops held buttons after 200ms. Run independently
    // of the UI/stats timer, scoped to the same peer as the control channel.
    let channel = control.clone();
    let mut held = state.hold.subscribe();
    let observed = Arc::downgrade(&state);
    let mut stopped = stop.subscribe();
    readers.lock().unwrap().push(tokio::spawn(async move {
        let packet = bytes::Bytes::from(InputEvent::Heartbeat.wire().to_string());
        let mut tick = tokio::time::interval(Duration::from_millis(30));
        tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        loop {
            tokio::select! { _=stopped.changed()=>break, _=tick.tick()=>() }
            if !*held.borrow_and_update() || channel.ready_state()!=RTCDataChannelState::Open {continue}
            if !observed.upgrade().is_some_and(|s|!s.disconnected.load(Ordering::Acquire)&&!display_input_blocked(&s.advanced.lock().unwrap())){continue}
            tokio::select! {
                biased;
                _=stopped.changed()=>break,
                _=held.changed()=>continue,
                _=tokio::time::timeout(Duration::from_millis(100),channel.send(&packet))=>()
            }
        }
    }));
  }
  if mac_target && !files_only && !catalog_only && !lock_only && !terminal_only && !mapping_only {
    // Official Mac 4.39.1 InputManager independently expects {"heartbeat":true} every 100ms
    // on CONTROL while open and unblocked (separate from hold kbd_heartbeat and protocol Echo).
    let channel = control.clone();
    let observed = Arc::downgrade(&state);
    let mut stopped = stop.subscribe();
    readers.lock().unwrap().push(tokio::spawn(async move {
        let packet = bytes::Bytes::from_static(crate::input::MAC_INPUT_HEARTBEAT_WIRE);
        let mut tick = tokio::time::interval(crate::input::MAC_INPUT_HEARTBEAT_INTERVAL);
        tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        loop {
            tokio::select! { _=stopped.changed()=>break, _=tick.tick()=>() }
            let Some(s) = observed.upgrade() else { break };
            let open = channel.ready_state() == RTCDataChannelState::Open;
            let disconnected = s.disconnected.load(Ordering::Acquire);
            let blocked = display_input_blocked(&s.advanced.lock().unwrap());
            let watch = s.mac_watch.load(Ordering::Acquire);
            if !crate::input::mac_input_heartbeat_due(true, open, disconnected, blocked, false, watch) {
                continue;
            }
            tokio::select! {
                biased;
                _=stopped.changed()=>break,
                _=tokio::time::timeout(Duration::from_millis(100),channel.send(&packet))=>()
            }
        }
    }));
  }
  let file = &channels[crate::file_protocol::FILE];
  let mapping_channel = MappingChannel::register(&pc, control, file);
  let weak = Arc::downgrade(control);
  let st = state.clone();
  let mapping = mapping_channel.clone();
  control.on_open(Box::new(move || {
   Box::pin(async move {
    if let Some(control) = weak.upgrade() {
      let echo = bytes::Bytes::from(crate::wire::echo_request_with_clipboard(1, !lock_only && !terminal_only && !mapping_only && !(mac_target && (files_only || catalog_only))));
     if matches!(tokio::time::timeout(Duration::from_secs(5), control.send(&echo)).await, Ok(Ok(_))) {
      st.echo_sent.store(true, Ordering::Release);
     } else if mapping_only {
      mapping.echo_failed();
     }
     if !data_only && control.send(&bytes::Bytes::from(crate::wire::request_video_track())).await.is_ok() {
      st.video_requested.store(true, Ordering::Release);
     }
    }
   })
  }));
  let weak = Arc::downgrade(control);
  let st = state.clone();
  let mapping = mapping_channel.clone();
  let file_channels = channels.iter().map(Arc::downgrade).collect::<Vec<_>>();
  control.on_message(Box::new(move |message| {
   let weak = weak.clone();
   let st = st.clone();
   let mapping = mapping.clone();
   let file_channels = file_channels.clone();
   Box::pin(async move {
    let data = &message.data;
    if crate::wire::echo_matches(data, 1) {
     st.echo.store(true, Ordering::Release);
     mapping.observe_echo();
    }
    if mac_target && !assist && !mapping_only && !files_only && (terminal_only||st.files.lock().unwrap().tools_allowed()) {
     if let Some(result)=crate::wire::terminal_check_env_result(data) {
      st.terminal_env.lock().unwrap().observe(result);
     }
    }
    if let (Some(seq), Some(control)) = (crate::wire::echo_request_seq(data), weak.upgrade()) {
      let echo = bytes::Bytes::from(crate::wire::echo_response_with_clipboard(seq.wrapping_add(1_000_000), seq, !lock_only && !terminal_only && !mapping_only && !(mac_target && (files_only || catalog_only))));
     let _ = tokio::time::timeout(Duration::from_secs(5), control.send(&echo)).await;
    }
    if mapping_only { return; }
    if !data_only { crate::cursor_shape::observe_global(data,mac_target); }
    st.messages.fetch_add(1, Ordering::Relaxed);
    if let Some(value) = crate::tablet_wire::support_touch(data) {
     st.touch_support.store(if value { 2 } else { 1 }, Ordering::Release);
    }
    if !(mac_target && files_only) {
    st.microphone.lock().unwrap().observe(data);
    st.catalog.lock().unwrap().observe(data);
    st.center.lock().unwrap().observe(data);
    st.terminal_privacy.lock().unwrap().observe(data);
    st.observe_display(data,mac_target,multi_video,data_only);
    }
    let outgoing = if lock_only || terminal_only || catalog_only || (mac_target && st.disconnected.load(Ordering::Acquire)) { vec![] } else {
     st.files.lock().unwrap().on_packet(0, data, now_ms()).unwrap_or_default()
    };
    let live_channels = file_channels.iter().filter_map(|c| c.upgrade()).collect::<Vec<_>>();
    if live_channels.len() == 5 { send_files(&st, &live_channels, outgoing).await; }
   })
  }));
  if !mapping_only {
  // Stock Windows returns FTP replies and download RPCs on TEXT, while other
  // hosts use FILE/CONTROL. Route all three through the same correlated state.
  let text=channels[1].clone();let weak_text=Arc::downgrade(&text);let file_channels=channels.iter().map(Arc::downgrade).collect::<Vec<_>>();let st=state.clone();text.on_message(Box::new(move|m|{let weak=weak_text.clone();let st=st.clone();let file_channels=file_channels.clone();Box::pin(async move{if let Some(value)=crate::tablet_wire::support_touch(&m.data){st.touch_support.store(if value{2}else{1},Ordering::Release);}let outgoing=if lock_only||terminal_only||catalog_only||(mac_target&&st.disconnected.load(Ordering::Acquire)){vec![]}else{st.files.lock().unwrap().on_packet(1,&m.data,now_ms()).unwrap_or_default()};let live_channels=file_channels.iter().filter_map(|c|c.upgrade()).collect::<Vec<_>>();if live_channels.len()==5{send_files(&st,&live_channels,outgoing).await;}if mac_target && files_only{return;}st.catalog.lock().unwrap().observe(&m.data);st.microphone.lock().unwrap().observe(&m.data);st.center.lock().unwrap().observe(&m.data);st.terminal_privacy.lock().unwrap().observe(&m.data);
   st.observe_display(&m.data,mac_target,multi_video,data_only);
   if !lock_only && !terminal_only && !(mac_target && (files_only || catalog_only)) && !assist {
    let (replies,mut generation)={
     let mut clipboard=st.clipboard.lock().unwrap();
     let replies=clipboard.receive(&m.data);
     (replies,clipboard.reply_generation())
    };
    if let Some(c)=weak.upgrade(){for data in replies{
     let packet=bytes::Bytes::from(data);
     tokio::select! {
      biased;
      _=generation.changed()=>break,
      sent=tokio::time::timeout(Duration::from_secs(2),c.send_text_bytes(&packet))=>{
       if !matches!(sent,Ok(Ok(_))){crate::clipboard::trace("reply_fail","rpc","transport",0);break}
      }
     }
    }}
   }})}));
  let terminal_mac=mac_target;let st=state.clone();channels[4].on_message(Box::new(move|m|{let st=st.clone();Box::pin(async move{
   if terminal_mac && (files_only||assist||st.disconnected.load(Ordering::Acquire)||(!terminal_only&&!st.files.lock().unwrap().tools_allowed())){return;}
   if terminal_mac&&!m.data.starts_with(b"TERM") {
    if let Some(result)=crate::wire::terminal_check_env_result(&m.data) {st.terminal_env.lock().unwrap().observe(result);return;}
   }
   st.terminal.lock().unwrap().observe(&m.data);
  })}));
  }
  let file_channels = channels.iter().map(Arc::downgrade).collect::<Vec<_>>();
  let st = state.clone();
  let mapping = mapping_channel.clone();
  file.on_message(Box::new(move |message| {
   let channels = file_channels.clone();
   let st = st.clone();
   let mapping = mapping.clone();
   Box::pin(async move {
    let mapping_handled=mapping.receive(&message.data);
    if mapping_handled || mapping_only || lock_only || terminal_only || catalog_only || (mac_target && st.disconnected.load(Ordering::Acquire)) { return; }
    let outgoing = st.files.lock().unwrap().on_packet(3, &message.data, now_ms()).unwrap_or_default();
    let channels = channels.iter().filter_map(|c| c.upgrade()).collect::<Vec<_>>();
    if channels.len() == 5 { send_files(&st, &channels, outgoing).await; }
   })
  }));
  let offer=pc.create_offer(None).await.map_err(|_|"offer_create_failed")?;#[cfg(feature="rtp-diagnostics")] {*state.offer_diagnostics.lock().unwrap()=crate::rtp_diagnostics::answer_summary(&offer.sdp);}let mut sdp=offer.sdp.clone();pc.set_local_description(offer).await.map_err(|_|"local_offer_failed")?;
  let mut mapping = std::collections::BTreeMap::new();
  if let Some(bound) = port_mapping { mapping.insert(bound.rule_id(), ActiveMapping::start(bound, &mapping_channel, file, true, mac_target)?); }
  Ok((crate::wire::offer_copy(&sdp), mapping, mapping_channel))
 }.await;
 match result {Ok((sdp,port_mapping,mapping_channel))=>{if !mapping_only{readers.lock().unwrap().push(spawn_link_stats(pc.clone(),state.clone(),stop.subscribe()));}Ok((Peer{room_generation,ending:false,mac_target,assist,ice_timing,port_mapping,mapping_only,mapping_channel,direct_switch_active:false,codec,manual_scale_screens:crate::multistream::ManualScale::default(),portrait_attempts:std::collections::BTreeMap::new(),multi_video,initial_display_restores:0,initial_display_failures:0,identity_scope:None,identity_status:Mutex::new(None),unlock_generation:None,unlock_platform:1,files_only,catalog_only,lock_only,terminal_only,microphone_track,microphone_sequence,microphone_origin,pc,channels,rx,early:vec![],answered:false,state,overflow,readers,video_readers,stop,processor,input:InputState::default(),touch_active:false,touch_screen:None,touch_sequence:2_000_000,touch_query_attempts:0,touch_query_last:None,pointer_screen:None,anchor_after_switch:false,watch:mac_watch,began:Instant::now()},sdp))},Err(e)=>{state.center.lock().unwrap().close_security();let _=pc.close().await;let _=stop.send(true);let _=processor.await;Err(e)}}
}
async fn multi_advance(p:&mut Peer){
 if !p.multi_video||(p.mac_target&&(p.watch||p.assist||p.ending||p.state.disconnected.load(Ordering::Acquire)))||!p.answered||p.channels[1].ready_state()!=RTCDataChannelState::Open||!p.state.echo.load(Ordering::Acquire){return}
 let registration=p.state.multi.lock().unwrap().plan_registration();
 if let Some(packet)=registration {
  if !matches!(tokio::time::timeout(Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from(packet))).await,Ok(Ok(_))) {
   p.state.multi.lock().unwrap().error=Some("registration_send_failed");
  }
 }
 {let mut m=p.state.multi.lock().unwrap();if m.registration_ack.is_none()&&m.registration_at.is_some_and(|t|t.elapsed()>=Duration::from_secs(10)){m.error=Some("registration_ack_timeout");}}
 let plans=p.state.multi.lock().unwrap().activation_plan();for(id,_,packet)in plans{p.state.multi.lock().unwrap().activation_start(id);let ok=matches!(tokio::time::timeout(Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from(packet))).await,Ok(Ok(_)));p.state.multi.lock().unwrap().activation_sent(id,ok);}
}
async fn multi_command(p:&mut Peer,v:&Value)->Value{
 if !p.multi_video{return error("multi_video_not_enabled")}
 if p.mac_target && v["action"]=="open" && p.state.advanced.lock().unwrap().snapshot()["screens"].as_array().is_some_and(|rows|rows.iter().any(|s|s["id"]==v["screenId"] && s["screenType"]==2)){return error("multi_advanced_not_supported")}
 let action=v["action"].as_str().unwrap_or("");
 if action=="snapshot"{multi_advance(p).await;let mut snapshot=p.state.multi.lock().unwrap().snapshot();let display=p.state.advanced.lock().unwrap().snapshot();#[cfg(feature="rtp-diagnostics")] {snapshot["rtpDiagnostics"]=diagnostic_snapshot(p).await;}snapshot["portraitSettings"]=portrait_status(p);snapshot["currentReported"]=display["currentReported"].clone();snapshot["captureReported"]=display["captureReported"].clone();snapshot["reportError"]=display["reportError"].clone();snapshot["captureConfigResponse"]=display["captureConfigResponse"].clone();return snapshot}
 if action=="claim"{let f=match crate::multistream::Streams::focus_request(v){Ok(f)=>f,Err(e)=>return error(e)};if let Err(e)=p.state.multi.lock().unwrap().prepare_claim(&f){return error(e)}let _=release_all(p).await;if p.input.held_count()>0||p.touch_active{return error("input_release_incomplete")}p.state.multi.lock().unwrap().revoke();let result=p.state.multi.lock().unwrap().claim(f);return match result{Ok(())=>json!({"claimed":true}),Err(e)=>error(e)}}
 if action=="revoke"{let matches=p.state.multi.lock().unwrap().matches_revoke(v);if matches{p.state.multi.lock().unwrap().invalidate_owner();let _=release_all(p).await;if p.input.held_count()>0||p.touch_active{return error("input_release_incomplete")}p.state.multi.lock().unwrap().revoke();}return json!({"revoked":matches})}
 let id=match crate::multistream::screen_id(v){Ok(id)=>id,Err(e)=>return error(e)};
 match action{
 "open"=>{let result=p.state.multi.lock().unwrap().open(id);if let Err(e)=result{return error(e)}multi_advance(p).await;json!({"opened":true})},
 "bind"=>{let slot=v["renderSlot"].as_u64().and_then(|x|u32::try_from(x).ok());let generation=v["generation"].as_u64().and_then(|x|u32::try_from(x).ok());let(Some(slot),Some(generation))=(slot,generation)else{return error("invalid_renderer_identity")};if !crate::nal_policy::codec_matches(p.codec,unsafe{s5_video_slot_ready_codec(slot,generation)}){return error("renderer_codec_mismatch_or_not_ready")};let mut multi=p.state.multi.lock().unwrap();match multi.bind(id,slot,generation){Ok(())=>{for(s,g,e)in multi.lanes(){unsafe{s5_video_slot_begin_epoch(s,g,e)}}json!({"bound":true})},Err(e)=>error(e)}},
 "close"=>{p.portrait_attempts.remove(&id);let owned=p.state.multi.lock().unwrap().owner.as_ref().is_some_and(|o|o.screen==id);if owned{p.state.multi.lock().unwrap().invalidate_owner();let _=release_all(p).await;if p.input.held_count()>0||p.touch_active{return error("input_release_incomplete")}p.state.multi.lock().unwrap().revoke();}let packet={let mut multi=p.state.multi.lock().unwrap();let packet=match multi.begin_close(id){Ok(p)=>p,Err(e)=>return error(e)};for(s,g,e)in multi.lanes(){unsafe{s5_video_slot_begin_epoch(s,g,e)}}packet};let ok=matches!(tokio::time::timeout(Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from(packet))).await,Ok(Ok(_)));p.state.multi.lock().unwrap().close_sent(id,ok);if ok{json!({"closed":true})}else{error("screen_stop_send_failed")}},
 _=>error("invalid_multi_action")}
}
async fn receive(p:&mut Peer,e:&Value)->Result<(),&'static str>{match e["type"].as_str(){
 Some("answer")=>{if p.answered{return Ok(())}let s=e["sdp"].as_str().filter(|s|s.len()<=1048576).ok_or("invalid_answer")?;let answer=RTCSessionDescription::answer(s.into()).map_err(|_|"invalid_answer")?;if p.codec==2&&!p.files_only&&!p.catalog_only&&!p.lock_only&&!p.terminal_only&&crate::orientation::answer_accepts_hevc(s)==Some(false){return Err("remote_hevc_unsupported");}if p.multi_video{p.state.multi.lock().unwrap().accept_answer(s)?;}p.pc.set_remote_description(answer).await.map_err(|_|"remote_answer_failed")?;#[cfg(feature="rtp-diagnostics")] { *p.state.answer_diagnostics.lock().unwrap()=crate::rtp_diagnostics::answer_summary(s); }p.state.microphone.lock().unwrap().configure(s);p.answered=true;for c in p.early.drain(..){p.pc.add_ice_candidate(c).await.map_err(|_|"early_candidate_failed")?;}Ok(())},
 Some("candidate")=>{let c=serde_json::from_value::<RTCIceCandidateInit>(e["candidate"].clone()).map_err(|_|"invalid_candidate")?;if p.answered{p.pc.add_ice_candidate(c).await.map_err(|_|"remote_candidate_failed")?;}else{if p.early.len()>=256{return Err("early_candidate_limit")};p.early.push(c);}Ok(())},_=>Err("invalid_peer_event")}}
fn display_input_blocked(display:&crate::advanced_controls::AdvancedControls)->bool{
 display.peer_input_blocked(|epoch|{
  let (mut rendered,mut need_idr)=(0,false);
  (unsafe{s5_video_progress(epoch,&mut rendered,&mut need_idr)}) && rendered>0
 })
}
async fn transmit_one(p:&mut Peer,event:&InputEvent,command:Option<&Value>)->Result<(),&'static str>{
 let c=&p.channels[0];if c.ready_state()!=RTCDataChannelState::Open{return Err("control_not_open")}
 let screen=if p.multi_video{p.state.multi.lock().unwrap().owner.as_ref().map(|o|o.screen as u64)}else{
  // Recheck after any awaited heartbeat/anchor. Resolve the screen under the
  // same lock as the input fence. Native release_all never needs a live list.
  let a=p.state.advanced.lock().unwrap();
  if let Some(cmd)=command{
   if !a.input_current(cmd)||!crate::center::input_allowed(display_input_blocked(&a),event){
    return Err("display_change_input_blocked")
   }
  }
  a.active_id()
 };
 if !p.input.before_send(event)?{return Ok(())}
 c.send(&bytes::Bytes::from(event.wire_for_screen(screen).to_string())).await.map_err(|_|"input_send_failed")?;
 if matches!(event,InputEvent::Absolute{..}){p.pointer_screen=screen;p.anchor_after_switch=false;}
 p.input.sent(event);if event.is_input(){p.state.input.fetch_add(1,Ordering::Relaxed);}Ok(())
}
async fn transmit(p:&mut Peer,event:&InputEvent,command:Option<&Value>)->Result<(),&'static str>{
 let screen=p.state.advanced.lock().unwrap().active_id();
 // A trackpad delta has no screen ID. Anchor only on the user's first mouse action
 // after changing screens; releases and keyboard/heartbeat never move the pointer.
 if p.anchor_after_switch&&screen.is_some()&&p.pointer_screen!=screen&&matches!(event,InputEvent::Relative{..}|InputEvent::Scroll{..}|InputEvent::Button{down:true,..}) {
  transmit_one(p,&InputEvent::Absolute{x:0.5,y:0.5},command).await?;
 }
 transmit_one(p,event,command).await
}
async fn input(p:&mut Peer,e:&Value,command:&Value)->Result<(),&'static str>{
 if (p.mac_target&&!p.multi_video||!command["roomGeneration"].is_null())&&
  command["roomGeneration"].as_u64()!=Some(p.room_generation){return Err("display_change_input_blocked")}
 if p.files_only||p.catalog_only||p.lock_only||p.terminal_only{return Err("files_only_input_blocked")}
 if p.multi_video{p.state.multi.lock().unwrap().accepts_input(e)?;}
 let Some(event)=p.input.for_target(InputEvent::parse(e)?,p.mac_target) else{return Ok(())};
 if !crate::center::input_allowed(p.watch||p.ending||p.state.disconnected.load(Ordering::Acquire),&event){return Err("watch_mode_input_blocked")}
 if !crate::center::input_allowed(p.state.advanced.lock().unwrap().input_blocked(),&event){return Err("display_change_input_blocked")}
 let hold=p.mac_target && matches!(event,InputEvent::Key{..}|InputEvent::Button{..});
 if hold && matches!(event,InputEvent::Key{down:false,..}|InputEvent::Button{down:false,..}){p.state.hold.stop();}
 // Prime the watchdog on the same ordered CONTROL channel before the first Down.
 // Waiting for the next 30 ms tick can let the previous drag's deadline fire.
 if p.input.starts_hold(&event,p.mac_target){transmit_one(p,&InputEvent::Heartbeat,Some(command)).await?;}
 transmit(p,&event,Some(command)).await?;
 if hold{
  let display=p.state.advanced.lock().unwrap();
  p.state.hold.sent(&p.input,!p.watch&&!p.ending&&!p.state.disconnected.load(Ordering::Acquire)
   &&!display_input_blocked(&display)&&display.input_current(command));
 }
 Ok(())
}
async fn touch_send(p:&mut Peer,kind:crate::tablet_wire::Kind,points:&[crate::tablet_wire::Point])->Result<(),&'static str>{
 use crate::tablet_wire::Kind;
 let final_event=matches!(kind,Kind::End|Kind::Cancel);
 if !final_event && (p.files_only||p.catalog_only||p.lock_only||p.terminal_only||p.watch||p.state.advanced.lock().unwrap().input_blocked()||p.state.touch_support.load(Ordering::Acquire)!=2){return Err("touch_input_blocked");}
 let screen=p.state.advanced.lock().unwrap().active_id();
 crate::tablet_wire::validate_transition(p.touch_active,p.touch_screen,screen,kind)?;
 p.touch_sequence=p.touch_sequence.wrapping_add(1);
 let packet=crate::tablet_wire::encode(p.touch_sequence,now_ms(),kind,points)?;
 if p.channels[0].ready_state()!=RTCDataChannelState::Open{return Err("control_not_open");}
 if matches!(kind,Kind::Start){p.touch_active=true;p.touch_screen=screen;}
 if !matches!(tokio::time::timeout(Duration::from_millis(500),p.channels[0].send(&bytes::Bytes::from(packet))).await,Ok(Ok(_))){return Err("touch_send_failed");}
 if final_event{p.touch_active=false;p.touch_screen=None;}Ok(())
}
async fn touch_input(p:&mut Peer,event:&Value)->Result<(),&'static str>{
 use crate::tablet_wire::{Kind,Point};
 let kind=match event["type"].as_str(){Some("start")=>Kind::Start,Some("move")=>Kind::Move,Some("end")=>Kind::End,Some("cancel")=>Kind::Cancel,_=>return Err("invalid_touch_event")};
 let list=event["points"].as_array().ok_or("invalid_touch_points")?;if list.len()>32{return Err("invalid_touch_points");}
 let mut points=Vec::new();for item in list{let id=item["id"].as_u64().filter(|v|*v<=u32::MAX as u64).ok_or("invalid_touch_id")?;let x=item["x"].as_f64().ok_or("invalid_touch_x")?;let y=item["y"].as_f64().ok_or("invalid_touch_y")?;if !x.is_finite()||!y.is_finite()||!(0.0..=1.0).contains(&x)||!(0.0..=1.0).contains(&y){return Err("invalid_touch_coordinates");}points.push(Point{id:id as u32,x:x as f32,y:y as f32});}
 touch_send(p,kind,&points).await
}
// All releases precede PC close. Keep unsuccessful entries for a later explicit
// release_all/close retry; one blocked send must not skip the remaining entries.
// At most 32 keys + 3 buttons, each bounded to 100ms (<=3.5s send wait total).
async fn release_all(p:&mut Peer)->(usize,usize){
 p.state.hold.stop();
 let touch=p.touch_active;let releases=p.input.releases();let attempted=releases.len()+usize::from(touch);let mut sent=0;
 if touch && touch_send(p,crate::tablet_wire::Kind::Cancel,&[]).await.is_ok(){sent+=1;}
 for event in releases{if matches!(tokio::time::timeout(Duration::from_millis(100),transmit(p,&event,None)).await,Ok(Ok(()))){sent+=1;}}
 (attempted,sent)
}
fn release_reply(p:&Peer,attempted:usize,sent:usize)->Value{
 let mut out=json!({"inputReleaseAttempted":attempted,"inputReleaseSent":sent,"inputUnreleased":p.input.held_count(),"pressedMouse":p.input.button_count(),"pressedKeys":p.input.key_count(),"inputSent":p.state.input.load(Ordering::Relaxed)});
 if p.touch_active{out["inputUnreleased"]=json!(p.input.held_count()+1);out["pressedTouch"]=json!(1);}
 if p.input.held_count()>0||p.touch_active{out["error"]=json!("input_release_incomplete");}out
}
fn close(w:&mut Worker)->Value{if let Some(mut p)=w.peer.take(){
 if p.mac_target{let _=p.stop.send(true);}
 p.state.hold.stop();p.state.clipboard.lock().unwrap().disable();if !p.mapping_only&&!p.files_only&&!p.catalog_only&&!p.lock_only&&!p.terminal_only{crate::cursor_shape::reset_global();}p.state.center.lock().unwrap().close_security();let weak=Arc::downgrade(&p.pc);let ((release_attempted,release_sent),result)=w.rt.block_on(async{for mapping in p.port_mapping.values_mut(){mapping.stop().await;}let released=if p.mapping_only{(0,0)}else{p.state.microphone.lock().unwrap().stop();p.state.files.lock().unwrap().disconnect();p.state.clipboard.lock().unwrap().disable();unsafe{s5_audio_stop();}release_all(&mut p).await};let closed=tokio::time::timeout(Duration::from_secs(4),p.pc.close()).await;let _=p.stop.send(true);let mut handles=std::mem::take(&mut *p.readers.lock().unwrap());{let mut video=p.video_readers.lock().unwrap();for lane in video.iter_mut(){for(_,handle)in lane.drain(..){handle.abort();handles.push(handle);}}}for mut h in handles{if tokio::time::timeout(Duration::from_secs(1),&mut h).await.is_err(){h.abort();let _=h.await;}}let joined=tokio::time::timeout(Duration::from_secs(2),&mut p.processor).await.is_ok();if !joined{p.processor.abort();let _=(&mut p.processor).await;}(released,matches!(closed,Ok(Ok(())))&&joined)});let pending_keys=p.input.key_count();let pending_mouse=p.input.button_count();let pending_touch=usize::from(p.touch_active);p.rx.close();p.channels.clear();p.early.clear();let st=p.state.clone();drop(p);let released=w.rt.block_on(async{for _ in 0..50{if weak.upgrade().is_none(){return true}tokio::time::sleep(Duration::from_millis(20)).await;}false});let mut reply=json!({"closed":result,"weakReleased":released,"tracksObserved":st.tracks.load(Ordering::Relaxed),"mediaPackets":st.packets.load(Ordering::Relaxed),"accessUnits":st.aus.load(Ordering::Relaxed),"inputSent":st.input.load(Ordering::Relaxed),"inputReleaseAttempted":release_attempted,"inputReleaseSent":release_sent,"inputUnreleased":pending_keys+pending_mouse+pending_touch,"pressedKeys":pending_keys,"pressedMouse":pending_mouse,"pressedTouch":pending_touch});
 let inventory=st.advanced.lock().unwrap().inventory_diagnostics();
 if !inventory["inventorySummary"].is_null(){reply["inventoryDiagnostics"]=inventory;}
 reply
 }else{json!({"closed":true,"weakReleased":true,"tracksObserved":0,"inputReleaseAttempted":0,"inputReleaseSent":0,"inputUnreleased":0,"pressedKeys":0,"pressedMouse":0})}}
async fn terminal_privacy(p:&mut Peer,action:&str)->Value{
 if !p.terminal_only{return error("terminal_only_required")}
 if !p.state.security_queried.load(Ordering::Acquire)&&query_security(p,None).await{p.state.security_queried.store(true,Ordering::Release);}
 let support=p.state.center.lock().unwrap().privacy_support;
 let desired={let mut privacy=p.state.terminal_privacy.lock().unwrap();match action{"privacy_enable" if privacy.enable(support)=>Some(3),"privacy_restore" if privacy.restore()=>Some(1),_=>None}};
 if let Some(mode)=desired{let result=setting(p,&json!({"kind":"privacy","value":mode,"confirmed":true}),None).await;if mode==3{p.state.terminal_privacy.lock().unwrap().sent(result["sent"]==true);}else if result["sent"]==true{let until=Instant::now()+Duration::from_millis(800);while p.state.terminal_privacy.lock().unwrap().restore()&&Instant::now()<until{tokio::time::sleep(Duration::from_millis(20)).await;}}}
 let mut out=p.state.terminal_privacy.lock().unwrap().snapshot(support);let security=p.state.center.lock().unwrap().snapshot();if out["privacyProtected"]!=true&&security["privacyError"].is_string(){out["privacyState"]=json!("failed");out["privacyErrorCode"]=security["privacyReplyError"].clone();}if desired==Some(1){out["privacyRestoreConfirmed"]=json!(out["privacyCurrent"]==1&&out["privacyOwned"]==false);}out
}
async fn revoke_mac_tools(p:&mut Peer){
 p.state.catalog.lock().unwrap().revoke();
 let cancel=p.state.files.lock().unwrap().set_tools_blocked(true,now_ms());
 let terminal=p.state.terminal.lock().unwrap().prepare(&json!({"action":"detach_selected"})).ok().flatten();
 let mappings=std::mem::take(&mut p.port_mapping);
 // Signal every listener immediately, even if one FIN or an FTP ACK is blocked.
 let stop=futures_util::future::join_all(mappings.into_values().map(|mut mapping|async move{mapping.stop().await}));
 let cleanup=async{
  if let Some(packet)=terminal {
   let _=tokio::time::timeout(Duration::from_millis(300),p.channels[4].send(&bytes::Bytes::from(packet))).await;
  }
  send_files(&p.state,&p.channels,cancel).await;
 };
 tokio::join!(stop,tokio::time::timeout(Duration::from_secs(2),cleanup)).1.ok();
}
async fn setting(p:&mut Peer,e:&Value,revision:Option<u64>)->Value{
 if p.state.settings.stale(revision){return error("setting_cancelled")}
 if p.multi_video&&matches!(e["kind"].as_str(),Some("resolution"|"quality"|"fps"|"chroma")){return error("multi_screen_setting_unavailable")}
 if matches!(e["kind"].as_str(),Some("lock_now"|"auto_lock"))&&(p.watch||p.assist||p.ending){return error("lock_setting_role_forbidden")}
 if p.mac_target && matches!(e["kind"].as_str(),Some("host_mute"|"reboot"|"shutdown"|"fps")) {
  if p.watch||p.assist||p.ending||p.state.disconnected.load(Ordering::Acquire){return error("mac_desktop_only")}
  if !p.state.echo.load(Ordering::Acquire){return error("control_echo_required")}
 }
 if p.lock_only{if let Err(reason)=p.state.center.lock().unwrap().tool_lock_allowed(e){return error(reason)}}
 if e["kind"]=="watch"{let Some(on)=e["enabled"].as_bool()else{return error("invalid_watch")};p.watch=on;
  if p.mac_target {p.state.mac_watch.store(on,Ordering::Release);}
  if on{
  p.state.hold.stop();
  p.state.clipboard.lock().unwrap().disable();
  p.state.center.lock().unwrap().revoke_unlock();
  if !p.mac_target {let _=microphone(p,&json!({"action":"stop"})).await;}
  else {revoke_mac_tools(p).await;}
 }else if p.mac_target&&!p.assist&&!p.ending {
  p.state.files.lock().unwrap().set_tools_blocked(false,now_ms());
 }if on&&p.multi_video{p.state.multi.lock().unwrap().invalidate_owner();}let (attempted,sent)=if on{release_all(p).await}else{(0,0)};if on&&p.multi_video&&p.input.held_count()==0&&!p.touch_active{p.state.multi.lock().unwrap().revoke();}return json!({"watch":on,"localApplied":true,"sentMessages":0,"remoteAck":null,"inputReleaseAttempted":attempted,"inputReleaseSent":sent,"inputUnreleased":p.input.held_count()});}
 if p.channels[0].ready_state()!=RTCDataChannelState::Open{return error("control_not_open")}
 refresh_stream_fps(p);
 let mut target_fps=None;
 let privacy=e["kind"]=="privacy";if privacy&&p.mac_target&&e["value"]==3{return error("mac_privacy_screenoff_unsupported")}if privacy&&!p.state.echo.load(Ordering::Acquire){return error("control_echo_required")}if privacy&&p.channels[1].ready_state()!=RTCDataChannelState::Open{return error("text_channel_not_open")}let resolution=e["kind"]=="resolution";let mut request=e.clone();
 if resolution{
  if p.channels[1].ready_state()!=RTCDataChannelState::Open{return error("text_channel_not_open")}
  let target=p.state.advanced.lock().unwrap().resolution_target(e["value"]=="remote");let(id,size)=match target{Ok(t)=>t,Err(e)=>return error(e)};
  request["screenId"]=json!(id);
  if e["value"]=="remote"{request["width"]=size["width"].clone();request["height"]=size["height"].clone();request["logicalWidth"]=size["logicalWidth"].clone();request["logicalHeight"]=size["logicalHeight"].clone();}
  let Some(w)=request["width"].as_u64().filter(|v|*v>=2&&*v<=8192&&v%2==0)else{return error("invalid_width")};let Some(h)=request["height"].as_u64().filter(|v|*v>=2&&*v<=8192&&v%2==0)else{return error("invalid_height")};
  if !unsafe{s5_video_size_supported(w as u32,h as u32)}{return error("active_decoder_size_unsupported")}
  let rate=unsafe{s5_video_fps_for_size(w as u32,h as u32)};
  target_fps=Some(if rate>0{rate}else{30});
 }
 if matches!(e["kind"].as_str(),Some("lock_now"|"reboot"|"shutdown"|"privacy")){if !p.state.echo.load(Ordering::Acquire){return error("control_echo_required")}if e["confirmed"]!=true{return error("explicit_remote_state_confirmation_required")}let restoring_privacy=privacy&&e["value"]==1;if !restoring_privacy{let _=release_all(p).await;if p.input.held_count()>0||p.touch_active{return error("input_release_incomplete")}if p.multi_video{p.state.multi.lock().unwrap().revoke();}}}
 let prepared=p.state.center.lock().unwrap().prepare_for_size(&request,target_fps);let(seq,packets)=match prepared{Ok(p)=>p,Err(e)=>return error(e)};let total=packets.len();let mut sent=0;let mut saver_failed=false;
 let cursor_capture_wire=if matches!(e["kind"].as_str(),Some("resolution"|"quality"|"fps"|"chroma")) {
  packets.iter().find_map(|packet| {
   crate::file_protocol::blob(packet,21).and_then(|rpc|crate::file_protocol::blob(rpc,2)).map(crate::wire::cursor_capture_field)
  })
 }else{None};
 if resolution{p.manual_scale_screens.select(request["screenId"].as_u64().unwrap() as u32);p.portrait_attempts.remove(&(request["screenId"].as_u64().unwrap() as u32));let(_,_) = release_all(p).await;if p.input.held_count()>0||p.touch_active{return error("input_release_incomplete")};let mut a=p.state.advanced.lock().unwrap();a.begin_stream_scale(request["screenId"].as_u64().unwrap(),request["width"].as_u64().unwrap(),request["height"].as_u64().unwrap());a.set_stream_scale_seq(seq);unsafe{s5_video_begin_epoch(a.epoch())};}
 let watch_display=privacy&&!p.multi_video&&!p.terminal_only;
 if watch_display{
  let previous=p.state.center.lock().unwrap().privacy_current;
  p.state.advanced.lock().unwrap().watch_privacy(request["value"].as_u64().unwrap_or(0),previous);
 }
 for bytes in packets{let payload=bytes::Bytes::from(bytes);let stream=matches!(e["kind"].as_str(),Some("resolution"|"quality"|"fps"|"privacy"|"chroma"));let ok=if stream{matches!(p.state.settings.wait_cancellable(revision,Duration::from_secs(2),p.channels[1].send_text_bytes(&payload)).await,Some(Ok(_)))}else{matches!(p.state.settings.wait_cancellable(revision,Duration::from_secs(2),p.channels[0].send(&payload)).await,Some(Ok(_)))};if !ok{break;}sent+=1;p.state.center.lock().unwrap().sent(seq,sent);
  if privacy&&request["value"]==2&&sent==1&&total==2{let until=Instant::now()+Duration::from_secs(3);loop{if p.state.settings.stale(revision){saver_failed=true;break;}match p.state.center.lock().unwrap().screensaver_response(seq){Some(true)=>break,Some(false)=>{saver_failed=true;break},None=>{}}if Instant::now()>=until{saver_failed=true;break;}tokio::time::sleep(Duration::from_millis(20)).await;}if saver_failed{break;}}
 }
 if watch_display&&sent!=total{p.state.advanced.lock().unwrap().watch_privacy(0,None);}
 if resolution{p.state.advanced.lock().unwrap().mark_sent(sent==total);}
 if sent==total&&matches!(e["kind"].as_str(),Some("auto_lock"|"privacy"))&&!p.state.settings.stale(revision){let _=query_security(p,revision).await;}
 let mut out=json!({"seq":seq,"localApplied":true,"sentMessages":sent,"totalMessages":total,"sent":sent==total,"remoteAck":null});
 if let Some(flag)=cursor_capture_wire{out["cursorCaptureWire"]=json!(flag);}
 if resolution{out["display"]=display_sample(p);}if sent!=total{out["error"]=json!(if saver_failed{"privacy_screensaver_unconfirmed"}else{"control_send_incomplete"})}out
}
fn desktop_files_permitted(p:&Peer,v:&Value)->bool{
 !p.files_only&&!p.watch&&!p.assist&&!p.ending&&!p.state.disconnected.load(Ordering::Acquire)&&
 v["toolRoom"].as_u64()==Some(p.room_generation)&&v["roomGeneration"].as_u64()==Some(p.room_generation)
}
fn peer_files_permitted(p:&Peer)->bool{
 !p.catalog_only&&!p.lock_only&&!p.terminal_only&&!p.mapping_only&&
 (!p.mac_target||(!p.watch&&!p.assist&&!p.ending&&!p.state.disconnected.load(Ordering::Acquire)))
}
fn mac_virtual_op_permitted(p:&Peer)->bool{
 p.mac_target&&!p.multi_video&&!p.mapping_only&&!p.files_only&&!p.catalog_only&&!p.lock_only&&!p.terminal_only&&
 !p.watch&&!p.assist&&!p.ending&&!p.state.disconnected.load(Ordering::Acquire)
}
async fn virtual_screen(p:&mut Peer,e:&Value)->Value{
 if e["action"]!="create_virtual_screen"&&e["action"]!="delete_virtual_screen"{return error("invalid_virtual_display_action")}
 if !mac_virtual_op_permitted(p){return error("mac_desktop_only")}
 if e["confirmed"]!=true{return error("explicit_virtual_display_confirmation_required")}
 let create=e["action"]=="create_virtual_screen";
 // Strictly ordinary screenType 1 only. Never accept screenType / super-screen flags.
 if e["screenType"].as_u64()!=Some(1){return error("virtual_display_target_not_ordinary")}
 let op=if create{
  let (Some(width),Some(height))=(e["width"].as_u64(),e["height"].as_u64())else{return error("invalid_virtual_display_size")};
  crate::virtual_display::VirtualOpRequest{create:true,id:None,width,height}
 }else{
  let Some(id)=e["id"].as_u64().filter(|id|*id<=i32::MAX as u64)else{return error("invalid_screen_id")};
  crate::virtual_display::VirtualOpRequest{create:false,id:Some(id),width:0,height:0}
 };
 if p.channels[1].ready_state()!=RTCDataChannelState::Open{return error("text_channel_not_open")}
 // Release held keys/buttons before the screen topology may change; bounded and non-fatal.
 let _=release_all(p).await;if p.input.held_count()>0||p.touch_active{return error("input_release_incomplete")}
 if !mac_virtual_op_permitted(p){return error("mac_desktop_only")}
 let (seq,packet)={
  // Validate against the live inventory, never a snapshot taken before releasing input.
  let mut a=p.state.advanced.lock().unwrap();
  let mut center=p.state.center.lock().unwrap();
  if center.super_screen_pending(){return error("super_screen_pending")}
  let seq=center.next;
  if let Err(err)=a.begin_mac_virtual(&op,seq,e["inventoryGeneration"].as_u64()){return error(err)}
  center.next+=1;
  let packet=match op.id{None=>crate::virtual_display::create_rpc(seq,op.width,op.height),Some(id)=>crate::virtual_display::remove_rpc(seq,id)};
  (seq,packet)
 };
 let sent=matches!(tokio::time::timeout(Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from(packet))).await,Ok(Ok(_)));
 p.state.advanced.lock().unwrap().virtual_ops.mark_sent(seq,sent);
 let mut out=display_sample(p);
 out["seq"]=json!(seq);out["sent"]=json!(sent);out["virtualDisplay"]=p.state.advanced.lock().unwrap().virtual_ops.snapshot();
 if !sent{out["error"]=json!("display_send_incomplete");}
 out
}
async fn advanced(p:&mut Peer,e:&Value,owned:bool)->Value{
 if p.mac_target && e["action"]!="status" {
  if let Err(reason)=p.state.advanced.lock().unwrap().mac_topology_ready(){return error(reason)}
  if crate::session::owned_mac_display(e){
   if !owned{return error("mac_desktop_only")}
   if !p.state.echo.load(Ordering::Acquire){return error("control_echo_required")}
  }
 }
 if p.mac_target&&(e["action"]=="create_virtual_screen"||e["action"]=="delete_virtual_screen"){return virtual_screen(p,e).await;}
 if e["action"]=="set_display_mode"{return set_display_mode(p,e,owned).await;}
 if e["action"]=="super_screen"{return set_super_screen(p,e).await;}
 if e["action"]!="switch_screen"{if e["action"]=="status"{return display_sample(p)}return p.state.advanced.lock().unwrap().command(e)}
 if p.state.center.lock().unwrap().super_screen_pending(){return error("super_screen_pending")}
 if p.channels[1].ready_state()!=RTCDataChannelState::Open{return error("text_channel_not_open")}
 let _=release_all(p).await;if p.input.held_count()>0||p.touch_active{return error("input_release_incomplete")}
 if !p.mac_target && crate::advanced_controls::direct_switch_enabled(p.multi_video) {
  if e["confirmed"]!=true{return error("explicit_screen_selection_required")}
  let Some(id)=e["id"].as_u64().and_then(|v|u32::try_from(v).ok()).filter(|v|*v<=i32::MAX as u32) else{return error("invalid_screen_id")};
  if !p.state.advanced.lock().unwrap().snapshot()["screens"].as_array().is_some_and(|rows|rows.iter().any(|s|s["id"]==id)){return error("screen_not_in_inventory")}
  let (seq,packet)=match p.state.center.lock().unwrap().direct_screen_setting(id){Ok(v)=>v,Err(e)=>return error(e)};
  p.portrait_attempts.clear();
  let prepared=p.state.advanced.lock().unwrap().prepare_switch(e);
  if let Err(e)=prepared{return error(e)}
  let epoch={let mut a=p.state.advanced.lock().unwrap();a.direct_switch_no_registration();a.epoch()};
  p.direct_switch_active=true;p.pointer_screen=None;p.anchor_after_switch=true;unsafe{s5_video_begin_epoch(epoch)};
  let sent=matches!(tokio::time::timeout(Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from(packet))).await,Ok(Ok(_)));
  p.state.center.lock().unwrap().sent(seq,usize::from(sent));
  let mut a=p.state.advanced.lock().unwrap();a.mark_sent(sent);let mut out=a.snapshot();out["seq"]=json!(seq);out["sent"]=json!(sent);out["remoteAck"]=Value::Null;if !sent{out["error"]=json!("display_send_incomplete");}return out;
 }
 p.portrait_attempts.clear();let prepared=p.state.advanced.lock().unwrap().prepare_owned_switch(e,owned);let(seq,packet)=match prepared{Ok(v)=>v,Err(e)=>return error(e)};
 let epoch=p.state.advanced.lock().unwrap().epoch();p.pointer_screen=None;p.anchor_after_switch=true;unsafe{s5_video_begin_epoch(epoch)};
 // One negotiated video track cannot capture a second screen while its old source owns it.
 // Stop this connection's capture before reassigning track zero to the selected source.
 let mut stop_action=vec![];crate::wire::int(1,7,&mut stop_action);crate::wire::bytes(2,b"{\"screen_id\":-1}",&mut stop_action);
 let stopped=matches!(tokio::time::timeout(Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from(crate::wire::envelope(seq+200_000,3,&stop_action)))).await,Ok(Ok(_)));
 let registered=matches!(tokio::time::timeout(Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from(crate::wire::register_video_track_zero(seq+100_000)))).await,Ok(Ok(_)));
 let ready=stopped&&registered&&(!p.mac_target||p.state.advanced.lock().unwrap().start_switch_send(seq,epoch));
 let sent=ready&&matches!(tokio::time::timeout(Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from(packet))).await,Ok(Ok(_)));
 let mut a=p.state.advanced.lock().unwrap();a.mark_sent(sent);let mut out=a.snapshot();out["seq"]=json!(seq);out["sent"]=json!(sent);out["remoteAck"]=Value::Null;if !sent{out["error"]=json!("display_send_incomplete");}out
}
// Super-screen entry/exit is an RPC lifecycle change, separate from physical
// resolution/DPI and from capture_snapshot/f14-f15 scaling. The host owns the
// resulting screen inventory; success is never inferred from the send alone.
async fn set_super_screen(p:&mut Peer,e:&Value)->Value{
 if p.mac_target {
  if p.watch||p.assist||p.ending{return error("mac_desktop_only")}
  if !p.state.echo.load(Ordering::Acquire){return error("control_echo_required")}
 }
 if p.channels[1].ready_state()!=RTCDataChannelState::Open{eprintln!("super_screen_blocked reason=text_channel_not_open");return error("text_channel_not_open")}
 if e["confirmed"]!=true{return error("explicit_super_screen_confirmation_required")}
 let Some(enter)=e["enter"].as_bool()else{return error("invalid_super_screen_action")};
 if p.state.center.lock().unwrap().super_screen_pending(){eprintln!("super_screen_blocked reason=pending enter={enter}");return error("super_screen_pending")}
 let display=p.state.advanced.lock().unwrap().snapshot();
 if display["displayPending"].as_bool()==Some(true){eprintln!("super_screen_blocked reason=display_change_in_progress enter={enter}");return error("display_change_in_progress")}
 let active=display["superScreenActive"].as_bool()==Some(true);
 if enter&&active{return error("super_screen_already_active")}
 if !enter&&!active{return error("super_screen_not_active")}
 let inventory=display["inventoryGeneration"].as_u64();
 if p.mac_target {
  if let Err(reason)=p.state.advanced.lock().unwrap().mac_super_ready(enter,inventory){return error(reason)}
 }
 let sel_screen=display["selectedScreen"].as_u64()
  .and_then(|id|display["screens"].as_array().and_then(|rows|rows.iter().find(|s|s["id"].as_u64()==Some(id))))
  .or_else(||display["screens"].as_array().and_then(|rows|rows.first()));
 let (w,h,computed_dpi)=if let Some(s)=sel_screen {
  let r=s.get("currentResolution").filter(|v|v.is_object()).or_else(||s.get("native").filter(|v|v.is_object()));
  let w=r.and_then(|r|r["width"].as_u64()).and_then(|v|u32::try_from(v).ok()).filter(|&v|v>0).unwrap_or(1920);
  let h=r.and_then(|r|r["height"].as_u64()).and_then(|v|u32::try_from(v).ok()).filter(|&v|v>0).unwrap_or(1080);
  let dpi=s.get("dpiScale").and_then(|d|d["currentDpi"].as_u64().or_else(||d["recommendedDpi"].as_u64())).and_then(|v|u32::try_from(v).ok()).filter(|&v|v>0).unwrap_or(100);
  (w,h,dpi)
 } else {(1920,1080,100)};
 // Prefer an explicitly remembered super-screen DPI (client memory) when entering;
 // it overrides the inventory value but must stay within the wire-accepted range.
 let dpi=if enter && !p.mac_target {
  e["dpiScale"].as_u64().and_then(|v|u32::try_from(v).ok()).filter(|v|(1..=10000).contains(v)).unwrap_or(computed_dpi)
 } else {computed_dpi};
 if p.mac_target {
  let _=release_all(p).await;
  if p.input.held_count()>0||p.touch_active{return error("input_release_incomplete")}
 }
 let (seq,packet)=if p.mac_target {
  if !mac_virtual_op_permitted(p){return error("mac_desktop_only")}
  let mut a=p.state.advanced.lock().unwrap();
  if let Err(reason)=a.mac_super_ready(enter,inventory){return error(reason)}
  let request=p.state.center.lock().unwrap().super_screen_request(enter,w,h,dpi);
  a.mac_super_started(request.0,enter);
  request
 }else{p.state.center.lock().unwrap().super_screen_request(enter,w,h,dpi)};
 let sent=matches!(tokio::time::timeout(Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from(packet))).await,Ok(Ok(_)));
 eprintln!("super_screen_sent seq={seq} enter={enter} sent={sent}");
 p.state.center.lock().unwrap().sent(seq,usize::from(sent));
 p.state.center.lock().unwrap().super_screen_sent(seq,sent);
 let mut out=display_sample(p);
 out["seq"]=json!(seq);out["sent"]=json!(sent);out["remoteAck"]=Value::Null;
 if !sent{out["error"]=json!("display_send_incomplete");}
 out
}
// Display mode (physical resolution / DPI) never restarts the decoder and never forwards screen_id -2.
async fn set_display_mode(p:&mut Peer,e:&Value,owned:bool)->Value{
 if p.mac_target{return set_mac_display_mode(p,e,owned).await;}
 if p.state.center.lock().unwrap().super_screen_pending(){return error("super_screen_pending")}
 if p.channels[1].ready_state()!=RTCDataChannelState::Open{return error("text_channel_not_open")}
 let Some(id)=e["screenId"].as_u64().and_then(|v|u32::try_from(v).ok()).filter(|v|*v<=i32::MAX as u32) else{return error("invalid_screen_id")};
 if !p.state.advanced.lock().unwrap().snapshot()["screens"].as_array().is_some_and(|rows|rows.iter().any(|s|s["id"]==id)){return error("screen_not_in_inventory")}
 let (seq,packet)=match p.state.center.lock().unwrap().set_screen_display_mode(e){Ok(v)=>v,Err(reason)=>return error(reason)};
 let sent=matches!(tokio::time::timeout(Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from(packet))).await,Ok(Ok(_)));
 p.state.center.lock().unwrap().sent(seq,usize::from(sent));
 let mut out=json!({"seq":seq,"sent":sent,"sentMessages":usize::from(sent),"totalMessages":1,"screenId":id,"remoteAck":Value::Null});
 if !sent{out["error"]=json!("display_send_incomplete");}
 out
}
async fn set_mac_display_mode(p:&mut Peer,e:&Value,owned:bool)->Value{
 if p.state.center.lock().unwrap().super_screen_pending(){return error("super_screen_pending")}
 if p.channels[1].ready_state()!=RTCDataChannelState::Open{return error("text_channel_not_open")}
 let request=match p.state.advanced.lock().unwrap().mac_display_request(e,owned){Ok(v)=>v,Err(reason)=>return error(reason)};
 let id=&request["screenId"];
 let (seq,packet)=match p.state.center.lock().unwrap().set_screen_display_mode(&request){Ok(v)=>v,Err(reason)=>return error(reason)};
 let sent=matches!(tokio::time::timeout(Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from(packet))).await,Ok(Ok(_)));
 p.state.center.lock().unwrap().sent(seq,usize::from(sent));
 let mut out=json!({"seq":seq,"sent":sent,"sentMessages":usize::from(sent),"totalMessages":1,"screenId":id,"remoteAck":Value::Null,"displayMode":p.state.center.lock().unwrap().display_mode_status()});
 if !sent{out["error"]=json!("display_send_incomplete");}
 out
}
async fn query_security(p:&Peer,revision:Option<u64>)->bool{
 if p.files_only||p.catalog_only||p.lock_only||!p.state.echo.load(Ordering::Acquire)||p.channels[1].ready_state()!=RTCDataChannelState::Open{return false;}
 let packet=p.state.center.lock().unwrap().security_query();
 matches!(p.state.settings.wait_cancellable(revision,Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from(packet))).await,Some(Ok(_)))
}
async fn identity_continuity(p:&Peer)->Value {
 let dtls=p.pc.sctp().transport();
 let connected=p.answered&&p.pc.connection_state()==webrtc::peer_connection::peer_connection_state::RTCPeerConnectionState::Connected
  &&dtls.state()==webrtc::dtls_transport::dtls_transport_state::RTCDtlsTransportState::Connected;
 let mut result=identity::Status::UNAVAILABLE;
 if connected { if let Some(scope)=p.identity_scope.as_deref() {
  if let Some(cached)=*p.identity_status.lock().unwrap() { return json!({"leaf":cached.leaf,"spki":cached.spki}); }
  // Vendor stores the DER before verification; Connected is essential here.
  let der=dtls.get_remote_certificate().await;
  if dtls.state()==webrtc::dtls_transport::dtls_transport_state::RTCDtlsTransportState::Connected {
   let mut status=p.identity_status.lock().unwrap();
   if status.is_none() { let observed=identity::observe(scope,&der); if observed.leaf!="unavailable" { *status=Some(observed); } }
   result=status.unwrap_or(identity::Status::UNAVAILABLE);
  }
 } }
 json!({"leaf":result.leaf,"spki":result.spki})
}
fn spawn_link_stats(pc:Arc<RTCPeerConnection>, state:Arc<Observed>, mut stopped:watch::Receiver<bool>)->JoinHandle<()> {
 tokio::spawn(async move {
  use webrtc::stats::StatsReportType as T;
  let mut tick=tokio::time::interval(Duration::from_secs(1));
  tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
  loop {
   tokio::select! { _=stopped.changed()=>break, _=tick.tick()=>() }
   let sample=tokio::select! {
    _=stopped.changed()=>break,
    result=tokio::time::timeout(Duration::from_millis(500),pc.get_stats())=>result
   };
   let Ok(report)=sample else {continue};
   let pair=report.reports.values().filter_map(|r| match r {T::CandidatePair(p) if p.nominated=>Some(p),_=>None}).max_by_key(|p|p.bytes_received);
   let mut nack=0;let mut pli=0;let mut has_rtp=false;
   for entry in report.reports.values(){
    if let T::InboundRTP(rtp)=entry {
     if rtp.kind=="video" {has_rtp=true;nack+=rtp.nack_count;pli+=rtp.pli_count.unwrap_or(0);}
    }
   }
   let sample=json!({
    "rttMs":pair.and_then(|p| (p.current_round_trip_time>0.0).then_some(p.current_round_trip_time*1000.0)),
    "bytesIn":pair.map(|p|p.bytes_received),"bytesOut":pair.map(|p|p.bytes_sent),
    "nack":has_rtp.then_some(nack),"pli":has_rtp.then_some(pli)
   });
   *state.link_stats.lock().unwrap()=Some((Instant::now(),sample));
  }
 })
}
async fn flush_fallback_switch(p:&Peer){
 let pending={p.state.fallback_switch.lock().unwrap().take()};
 let Some(fb)=pending else{return};
 {
  let mut a=p.state.advanced.lock().unwrap();
  if !a.start_switch_send(fb.seq,fb.epoch){return;}
  if p.channels[1].ready_state()!=RTCDataChannelState::Open{a.mark_sent(false);return;}
 }
 let mut stop_action=vec![];crate::wire::int(1,7,&mut stop_action);crate::wire::bytes(2,b"{\"screen_id\":-1}",&mut stop_action);
 let stopped=matches!(tokio::time::timeout(Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from(crate::wire::envelope(fb.seq+200_000,3,&stop_action)))).await,Ok(Ok(_)));
 let registered=matches!(tokio::time::timeout(Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from(crate::wire::register_video_track_zero(fb.seq+100_000)))).await,Ok(Ok(_)));
 let ready=stopped&&registered&&p.state.advanced.lock().unwrap().start_switch_send(fb.seq,fb.epoch);
 let sent=ready&&matches!(tokio::time::timeout(Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from(fb.packet))).await,Ok(Ok(_)));
 let mut a=p.state.advanced.lock().unwrap();
 if a.epoch()==fb.epoch&&a.active_switch_seq()==Some(fb.seq){a.mark_sent(sent);}
}
async fn metrics(p:&Peer)->Value{
 let identity_continuity=identity_continuity(p).await;
 flush_fallback_switch(p).await;
 if !p.files_only&&!p.catalog_only&&!p.lock_only&&p.state.echo.load(Ordering::Acquire)&&p.channels[1].ready_state()==RTCDataChannelState::Open
     && !p.state.security_queried.swap(true,Ordering::AcqRel){
  let channel=Arc::downgrade(&p.channels[1]);let state=p.state.clone();
  let packet=state.center.lock().unwrap().security_query();
  tokio::spawn(async move{
   if let Some(channel)=channel.upgrade() {
    if !matches!(tokio::time::timeout(Duration::from_secs(2),channel.send_text_bytes(&bytes::Bytes::from(packet))).await,Ok(Ok(_))){
     state.security_queried.store(false,Ordering::Release);
    }
   }
  });
 }
 let link=p.state.link_stats.lock().unwrap().as_ref().filter(|(at,_)|at.elapsed()<Duration::from_secs(4)).map(|(_,sample)|sample.clone()).unwrap_or(Value::Null);
 let display=display_sample(p);
 refresh_stream_fps(p);
 let settings_channel_open=p.channels[1].ready_state()==RTCDataChannelState::Open;
 let unlock_available=p.unlock_platform==1&&p.unlock_generation.is_some_and(|generation|unlock_transport(p,generation));
 let mut security=p.state.center.lock().unwrap();
 if p.mac_target {security.expire_mac_unlock();}
 let mut center=security.snapshot();
 drop(security);
 center["autoUnlockAvailable"]=json!(unlock_available);
 let t=p.state.traffic.lock().unwrap();
 json!({"initialDisplayRestores":p.initial_display_restores,"initialDisplayRestoreFailures":p.initial_display_failures,"peerIdentityContinuity":identity_continuity,"elapsedMs":p.began.elapsed().as_millis()as u64,"videoRtpBytesApprox":t.bytes,"videoPackets":t.packets,"loss":t.loss(),"rttMs":link["rttMs"],"link":link,"watch":p.watch,"inputSent":p.state.input.load(Ordering::Relaxed),"center":center,"settingsChannelOpen":settings_channel_open,"display":display})
}
async fn microphone(p:&mut Peer,e:&Value)->Value{
 let action=e["action"].as_str().unwrap_or("");
 let connected=p.answered&&p.pc.connection_state()==webrtc::peer_connection::peer_connection_state::RTCPeerConnectionState::Connected&&p.channels[0].ready_state()==RTCDataChannelState::Open&&p.channels[1].ready_state()==RTCDataChannelState::Open;
 p.state.microphone.lock().unwrap().tick(now_ms());
 if action=="stop"||(!connected&&p.state.microphone.lock().unwrap().enabled){
  let packet=p.state.microphone.lock().unwrap().stop();
  if p.channels[1].ready_state()==RTCDataChannelState::Open{let _=tokio::time::timeout(Duration::from_millis(300),p.channels[1].send_text_bytes(&bytes::Bytes::from(packet))).await;}
  return p.state.microphone.lock().unwrap().snapshot();
 }
 if action=="status"{return p.state.microphone.lock().unwrap().snapshot()}
 if !connected{return error("microphone_active_session_required")}
 if action=="request"{
  let prepared=p.state.microphone.lock().unwrap().request(e["permissionGranted"]==true,e["foreground"]==true,p.watch,now_ms());
  let(seq,packet)=match prepared{Ok(v)=>v,Err(e)=>return error(e)};
  let sent=matches!(tokio::time::timeout(Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from(packet))).await,Ok(Ok(_)));
  let mut mic=p.state.microphone.lock().unwrap();mic.sent(seq,sent);return mic.snapshot();
 }
 if action=="packet"{
  if p.watch{return error("microphone_watch_mode")}
  let Some(generation)=e["generation"].as_u64()else{return error("invalid_microphone_generation")};
  let Some(timestamp)=e["timestamp"].as_u64().and_then(|v|u32::try_from(v).ok())else{return error("invalid_microphone_timestamp")};
  let Some(encoded)=e["base64"].as_str().filter(|s|s.len()<=5336)else{return error("invalid_microphone_packet")};
  let Ok(data)=STANDARD.decode(encoded)else{return error("invalid_microphone_base64")};
  if let Err(e)=p.state.microphone.lock().unwrap().packet(generation,timestamp,data.len()){return error(e)}
  let packet=webrtc::rtp::packet::Packet{header:webrtc::rtp::header::Header{version:2,sequence_number:p.microphone_sequence,timestamp:timestamp.wrapping_add(p.microphone_origin),marker:timestamp==0,..Default::default()},payload:bytes::Bytes::from(data)};
  // The SRTP track owns SSRC/PT binding; no audio is sent on a data-channel tunnel.
  match tokio::time::timeout(Duration::from_millis(300),p.microphone_track.write_rtp(&packet)).await{
   Ok(Ok(_))=>{p.microphone_sequence=p.microphone_sequence.wrapping_add(1);let mut m=p.state.microphone.lock().unwrap();m.sent_packets+=1;m.snapshot()},
   _=>{p.state.microphone.lock().unwrap().stop();error("microphone_rtp_send_failed")}
  }
 }else{error("invalid_microphone_action")}
}
// Independent live-peer check for the signed wallpaper API. Never enroll,
 // inspect or reuse a Windows vault identity on this path.
pub fn mac_wallpaper_ready(room:u64)->bool {
 let Some(cell)=WORKER.get()else{return false};let Ok(w)=cell.lock()else{return false};
 w.peer.as_ref().is_some_and(|p|p.mac_target && p.room_generation==room && p.answered &&
    !p.assist&&!p.watch&&!p.ending&&!p.files_only&&!p.catalog_only&&!p.lock_only&&!p.terminal_only&&!p.mapping_only &&
    !p.state.disconnected.load(Ordering::Acquire)&&p.state.echo.load(Ordering::Acquire) &&
    p.channels[0].ready_state()==RTCDataChannelState::Open)
}
/// Invoked only by the authenticated native own-device session binding code.
/// There is deliberately no JSON operation that installs an unlock generation.
pub fn bind_unlock(generation:u64,identity_scope:&str,platform:u8)->bool {
 let Some(cell)=WORKER.get()else{return false};let Ok(mut w)=cell.lock()else{return false};
 let Some(p)=w.peer.as_mut()else{return false};
 if identity_scope.is_empty()||generation==0||p.unlock_generation.is_some()||p.files_only||p.catalog_only||p.lock_only||p.terminal_only||p.mapping_only{return false}
 if platform==4 {
  // Mac (platform=4): only owned, online desktop Mac sessions. Never assistance or watch.
  if !p.mac_target||p.assist||p.watch{return false}
 } else if platform==1 {
  if p.mac_target{return false}
 } else { return false; }
 p.identity_scope=Some(identity_scope.to_owned());p.unlock_generation=Some(generation);p.unlock_platform=platform;true
}
fn unlock_transport(p:&Peer,generation:u64)->bool {
 p.unlock_generation==Some(generation)&&p.unlock_platform==if p.mac_target{4}else{1}&&!p.assist&&!p.files_only&&!p.catalog_only&&!p.lock_only&&!p.terminal_only&&!p.mapping_only&&!p.watch&&p.answered
 &&p.pc.connection_state()==webrtc::peer_connection::peer_connection_state::RTCPeerConnectionState::Connected
 &&p.pc.sctp().transport().state()==webrtc::dtls_transport::dtls_transport_state::RTCDtlsTransportState::Connected
 &&p.state.center.lock().unwrap().unlock_active()
 &&p.state.echo.load(Ordering::Acquire)&&p.channels[1].ready_state()==RTCDataChannelState::Open
}
pub fn unlock_ready(generation:u64)->bool {
 let Some(cell)=WORKER.get()else{return false};let Ok(w)=cell.lock()else{return false};
 w.peer.as_ref().is_some_and(|p|unlock_transport(p,generation))
}
pub fn unlock_permitted(generation:u64)->bool {
 let Some(cell)=WORKER.get()else{return false};let Ok(w)=cell.lock()else{return false};
 let Some(p)=w.peer.as_ref()else{return false};
 unlock_transport(p,generation)&&p.state.center.lock().unwrap().unlock_permitted()
}
pub fn unlock_observed_unlocked(generation:u64)->bool {
 let Some(cell)=WORKER.get()else{return false};let Ok(w)=cell.lock()else{return false};
 let Some(p)=w.peer.as_ref()else{return false};
 unlock_transport(p,generation)&&p.state.center.lock().unwrap().unlock_observed_unlocked()
}
pub fn unlock_send(generation:u64,password:&[u8])->Value {
 let Some(cell)=WORKER.get()else{return error("no_active_peer")};let Ok(mut w)=cell.lock()else{return error("peer_worker_unavailable")};
 let Worker{rt,peer}=&mut *w;let Some(p)=peer.as_mut()else{return error("no_active_peer")};
 if !unlock_transport(p,generation){return error("unlock_bound_desktop_required")}
 // Lock state is revalidated and one use is consumed immediately before the
 // fixed send. Peer replacement/close is serialized by the same Worker lock.
 let packet=match p.state.center.lock().unwrap().prepare_unlock(password){Ok(v)=>v,Err(e)=>return error(e)};
 let sent=rt.block_on(async{tokio::time::timeout(Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from_owner(packet))).await});
 let sent=matches!(sent,Ok(Ok(_)));
 if sent{p.state.center.lock().unwrap().unlock_submitted();}
 let mut out=json!({"attempted":true,"sent":sent,"sentMessages":if sent{1}else{0},"remoteAck":null,"actualUnlocked":null});
 if !sent{out["error"]=json!("unlock_send_failed");}out
}
fn mac_unlock_transport(p:&Peer,generation:u64)->bool {
 unlock_transport(p,generation)&&p.unlock_platform==4&&p.mac_target&&!p.assist&&!p.watch&&!p.ending&&!p.state.disconnected.load(Ordering::Acquire)
  &&p.channels[0].ready_state()==RTCDataChannelState::Open
}
pub fn mac_unlock_permitted(generation:u64)->bool {
 let Some(cell)=WORKER.get()else{return false};let Ok(w)=cell.lock()else{return false};
 let Some(p)=w.peer.as_ref()else{return false};
 mac_unlock_transport(p,generation)&&p.state.center.lock().unwrap().mac_unlock_permitted()
}
pub fn mac_unlock_observed_unlocked(generation:u64)->bool {
 let Some(cell)=WORKER.get()else{return false};let Ok(w)=cell.lock()else{return false};
 let Some(p)=w.peer.as_ref()else{return false};
 mac_unlock_transport(p,generation)&&p.state.center.lock().unwrap().mac_unlock_observed_unlocked()
}
pub fn mac_unlock_send(generation:u64,password:&[u8])->Value {
 let Some(cell)=WORKER.get()else{return error("no_active_peer")};let Ok(mut w)=cell.lock()else{return error("peer_worker_unavailable")};
 let Worker{rt,peer}=&mut *w;let Some(p)=peer.as_mut()else{return error("no_active_peer")};
 if !mac_unlock_transport(p,generation){return json!({"ok":false,"sent":false,"error":"mac_unlock_desktop_required"})}
 let (seq,packet)=match p.state.center.lock().unwrap().prepare_mac_unlock(password){Ok(v)=>v,Err(e)=>return json!({"ok":false,"sent":false,"error":e})};
 // Fixed action-15 binary packet on TEXT; password never enters logs or bridge state.
 let sent=rt.block_on(async{tokio::time::timeout(Duration::from_secs(2),p.channels[1].send_text_bytes(&bytes::Bytes::from_owner(packet))).await});
 let sent=matches!(sent,Ok(Ok(_)));
 p.state.center.lock().unwrap().mac_unlock_transport_result(seq,sent);
 if sent {json!({"ok":true,"sent":true,"pendingConfirmation":true})}
 else {json!({"ok":false,"sent":false,"error":"unlock_send_failed"})}
}
// Cancellation can precede the UI receiving peer_start's response. Only revoke
// the peer of the accepted room, never a replacement belonging to another slot.
pub fn revoke_mac_room(generation:u64){
 let Some(cell)=WORKER.get()else{return};
 let Ok(mut w)=cell.lock()else{return};

 let Worker{rt,peer}=&mut *w;
 if let Some(p)=peer.as_mut().filter(|p|p.mac_target && p.room_generation==generation&&!p.ending){
  p.ending=true;
  let _=p.stop.send(true);
  p.state.hold.stop();
  p.state.clipboard.lock().unwrap().disable();
  rt.block_on(revoke_mac_tools(p));
 }
}
pub fn call(v:Value)->Value{
 call_inner(v, None)
}
pub fn start_mapping(v:Value, mapping:BoundMapping)->Value{
 call_inner(v, Some(mapping))
}
pub fn attach_mapping(mapping: BoundMapping,generation:u64) -> Value {
 call_inner(json!({"op":"peer_port_mapping_attach","toolRoom":generation}), Some(mapping))
}

fn call_inner(v:Value, port_mapping:Option<BoundMapping>)->Value{
 let cell=WORKER.get_or_init(||Mutex::new(Worker{rt:tokio::runtime::Builder::new_multi_thread().worker_threads(2).max_blocking_threads(2).enable_all().build().expect("runtime"),peer:None}));let Ok(mut w)=cell.lock()else{return error("peer_worker_unavailable")};
  if matches!(v["op"].as_str(),Some("peer_catalog"|"peer_advanced"|"peer_multi")) &&
     v["roomGeneration"].as_u64().is_some_and(|room|w.peer.as_ref().is_none_or(|p|p.room_generation!=room)){
    return error("session_changed")
  }
  if let Some(p)=w.peer.as_ref().filter(|p|p.mac_target) {
    let tool=crate::session::owned_mac_operation(&v)||matches!(v["op"].as_str(),Some("peer_terminal"|"peer_files_prepare"|"peer_files_status"|"peer_files_read"|"peer_port_mapping_attach"))
      || (v["op"]=="peer_setting"&&v["event"]["kind"]=="watch");
    if tool&&v["toolRoom"].as_u64()!=Some(p.room_generation){return error("mac_desktop_only")}
    let role=crate::session::mac_role(p.watch||p.ending||p.state.disconnected.load(Ordering::Acquire),p.assist);
    let cleanup_stop=v["op"].as_str()==Some("peer_port_mapping_stop")&&!p.watch&&!p.assist&&!p.files_only&&!p.terminal_only;
    if !cleanup_stop&&!crate::session::mac_operation_role(&v,role){return error("mac_desktop_only")}
  }
 if w.peer.as_ref().is_some_and(|p|p.mapping_only) && !matches!(v["op"].as_str(), Some("peer_poll"|"peer_receive"|"peer_close"|"peer_port_mapping_stop"|"peer_port_mapping_attach")) {
  return error("port_mapping_only_operation_blocked");
 }
 if w.peer.as_ref().is_some_and(|p|p.terminal_only)&&!matches!(v["op"].as_str(),Some("peer_poll"|"peer_receive"|"peer_terminal"|"peer_close"|"peer_release_all"|"peer_end_media")){return error("terminal_only_operation_blocked")}
 if w.peer.as_ref().is_some_and(|p|p.catalog_only)&&!matches!(v["op"].as_str(),Some("peer_poll"|"peer_receive"|"peer_catalog"|"peer_close"|"peer_release_all"|"peer_end_media")){return error("catalog_only_operation_blocked")}
 if w.peer.as_ref().is_some_and(|p|p.files_only)&&!crate::session::files_only_operation(v["op"].as_str().unwrap_or("")){return error("files_only_operation_blocked")}
 if w.peer.as_ref().is_some_and(|p|p.lock_only)&&!matches!(v["op"].as_str(),Some("peer_poll"|"peer_receive"|"peer_setting"|"peer_close"|"peer_release_all"|"peer_end_media")){return error("lock_only_operation_blocked")}
 match v["op"].as_str(){
 Some("peer_start")=>{if w.peer.is_some(){return error("peer_already_active")};let c=match config(&v["config"]){Ok(c)=>c,Err(e)=>return error(e)};let r=w.rt.block_on(async{tokio::time::timeout(Duration::from_secs(8),open(c,v["roomGeneration"].as_u64().unwrap_or_default(),v["macTarget"]==true,v["macWatch"]==true,v["assist"]==true,v["filesOnly"].as_bool().unwrap_or(false),v["catalogOnly"].as_bool().unwrap_or(false),v["lockOnly"].as_bool().unwrap_or(false),v["terminalOnly"].as_bool().unwrap_or(false),v["multiVideo"].as_bool().unwrap_or(false),v["rendererLimit"].as_u64().filter(|n|(1..=crate::advanced_controls::MAX_SCREENS as u64).contains(n)).unwrap_or(0) as usize,v["decoderCodec"].as_u64().filter(|c|[1,2].contains(c)).unwrap_or(1) as u32,v["decoderLevel"].as_u64().and_then(|n|u32::try_from(n).ok()).unwrap_or(31),v["decoderWidth"].as_u64().and_then(|n|u32::try_from(n).ok()).unwrap_or(1280),v["decoderHeight"].as_u64().and_then(|n|u32::try_from(n).ok()).unwrap_or(720),v["decoderFps"].as_u64().and_then(|n|u32::try_from(n).ok()).filter(|n|*n>0).unwrap_or(30),v["initialFps"].as_u64().filter(|fps|crate::center::FPS_TIERS.contains(fps)).unwrap_or(30),v["cursorCapture"].as_bool().unwrap_or(true),port_mapping)).await});match r{Ok(Ok((p,sdp)))=>{let files=p.files_only||p.catalog_only||p.lock_only||p.terminal_only||p.mapping_only;let video_sections=p.video_readers.lock().unwrap().len();
 if !files {*CLIPBOARD_PEER.lock().unwrap()=Some((p.room_generation,Arc::downgrade(&p.state)));}
 w.peer=Some(p);json!({"offer":sdp,"offerVideoSections":video_sections,"offerAudioSections":if files{0}else{1},"offerApplicationOnly":files})},Ok(Err(e))=>error(e),Err(_)=>error("peer_start_timeout")}},
 Some("peer_port_mapping_attach")=>{
  let Worker{rt,peer}=&mut *w;
  let Some(p)=peer.as_mut() else{return error("port_mapping_desktop_required")};
  if !p.answered || !p.state.echo.load(Ordering::Acquire) ||
     p.pc.connection_state() != webrtc::peer_connection::peer_connection_state::RTCPeerConnectionState::Connected ||
     p.channels[crate::file_protocol::FILE].ready_state() != RTCDataChannelState::Open {
   return error("port_mapping_desktop_not_ready");
  }
  let Some(bound)=port_mapping else{return error("port_mapping_listener_required")};
  let id=bound.rule_id();
  if p.port_mapping.contains_key(&id){return error("port_mapping_rule_active")}
  match rt.block_on(async { ActiveMapping::start(bound, &p.mapping_channel, &p.channels[crate::file_protocol::FILE], p.mapping_only, p.mac_target) }) {
   Ok(mapping)=>{let status=mapping.snapshot();p.port_mapping.insert(id,mapping);json!({"portMapping":status})},
   Err(e)=>error(e),
  }
 },
 Some("peer_port_mapping_stop")=>{
  let Worker{rt,peer}=&mut *w;
  if let Some(p)=peer.as_mut(){
   if let Some(raw)=v.get("ruleId") {
    let Some(id)=raw.as_u64().and_then(|n|u32::try_from(n).ok()).filter(|n|*n!=0) else{return error("invalid_rule_id")};
    if let Some(mut mapping)=p.port_mapping.remove(&id){rt.block_on(mapping.stop());}
   }else{ for (_,mut mapping) in std::mem::take(&mut p.port_mapping){rt.block_on(mapping.stop());} }
   return json!({"stopped":true,"remaining":p.port_mapping.len()});
  }
  json!({"stopped":true,"remaining":0})
 },
 Some("peer_poll")=>{let Worker{rt,peer}=&mut *w;let Some(p)=peer.as_mut()else{return error("no_active_peer")};
  if p.mac_target {p.state.clipboard.lock().unwrap().expire();}
  if p.mapping_only{
  if p.overflow.load(Ordering::Relaxed)>0{return error("candidate_queue_limit")}
  let mut candidates=vec![];
  while let Ok(candidate)=p.rx.try_recv(){candidates.push(candidate);}
  return json!({"candidates":candidates,"portMappings":p.port_mapping.values().map(ActiveMapping::snapshot).collect::<Vec<_>>()});
 }refresh_stream_fps(p);if p.mac_target&&!p.multi_video&&!p.files_only&&!p.catalog_only&&!p.terminal_only&&!p.lock_only{let _=display_sample(p);rt.block_on(flush_fallback_switch(p));}rt.block_on(multi_advance(p));if !p.mac_target{rt.block_on(portrait_advance(p));}if !p.mac_target&&!p.files_only&&!p.catalog_only&&!p.lock_only&&!p.terminal_only&&p.state.echo.load(Ordering::Acquire)&&p.state.touch_support.load(Ordering::Acquire)==0&&p.touch_query_attempts<3&&p.touch_query_last.map_or(true,|t|t.elapsed()>=Duration::from_secs(5)){p.touch_query_attempts+=1;p.touch_query_last=Some(Instant::now());let packet=crate::tablet_wire::metrics_request(1_900_000+u64::from(p.touch_query_attempts));let _=rt.block_on(async{tokio::time::timeout(Duration::from_millis(500),p.channels[0].send(&bytes::Bytes::from(packet))).await});}if peer_files_permitted(p){let messages=p.state.files.lock().unwrap().tick(now_ms());rt.block_on(send_files(&p.state,&p.channels,messages));}if p.overflow.load(Ordering::Relaxed)>0{return error("candidate_queue_limit")};let mut candidates=vec![];while let Ok(c)=p.rx.try_recv(){candidates.push(c)}#[cfg(feature="rtp-diagnostics")] let diagnostics=if v["collectDiagnostics"]!=false{rt.block_on(diagnostic_snapshot(p))}else{Value::Null};let st=&p.state;let mut out=json!({"portraitSettings":portrait_status(p),"legacyCapture":p.state.legacy_capture.lock().unwrap().clone(),"candidates":candidates,"iceState":p.pc.ice_connection_state().to_string(),"connectionState":p.pc.connection_state().to_string(),"dtlsState":p.pc.sctp().transport().state().to_string(),"answered":p.answered,"tracksObserved":st.tracks.load(Ordering::Relaxed),"fileChannelOpen":p.channels[3].ready_state()==RTCDataChannelState::Open,"dataChannelsOpen":p.channels.iter().filter(|c|c.ready_state()==RTCDataChannelState::Open).count(),"controlOpen":p.channels[0].ready_state()==RTCDataChannelState::Open,"touchSupport":p.state.touch_support.load(Ordering::Acquire),"touchQueryExhausted":p.touch_query_attempts>=3&&p.state.touch_support.load(Ordering::Acquire)==0,"pressedTouch":usize::from(p.touch_active),"echoReceived":st.echo.load(Ordering::Acquire),"echoSent":st.echo_sent.load(Ordering::Acquire),"videoRequested":st.video_requested.load(Ordering::Acquire),"controlMessages":st.messages.load(Ordering::Relaxed),"mediaPackets":st.packets.load(Ordering::Relaxed),"accessUnits":st.aus.load(Ordering::Relaxed),"inputSent":st.input.load(Ordering::Relaxed),"pressedMouse":p.input.button_count(),"pressedKeys":p.input.key_count(),"mediaError":st.media_error.load(Ordering::Relaxed)});#[cfg(feature="rtp-diagnostics")] {out["rtpDiagnostics"]=diagnostics;}
  if !p.files_only && !p.catalog_only && !p.lock_only && !p.terminal_only {
   let info = rt.block_on(async {
    tokio::time::timeout(Duration::from_millis(100), crate::connection_info::selected_connection(&p.pc))
        .await.ok().flatten()
   });
   out["connectionInfo"] = json!(info);
   #[cfg(feature="rtp-diagnostics")]
   {out["nackWrites"]=json!(p.pc.dtls_transport().nack_writes());}
   let connected=p.ice_timing.connected.load(Ordering::Relaxed);
   if connected>0 && connected!=u64::MAX {
    out["iceCheckingAt"]=json!(p.ice_timing.checking.load(Ordering::Relaxed));
    out["iceConnectedAt"]=json!(connected);
    p.ice_timing.connected.store(u64::MAX,Ordering::Relaxed);
   }
  }
  if !p.port_mapping.is_empty(){out["portMappings"]=json!(p.port_mapping.values().map(ActiveMapping::snapshot).collect::<Vec<_>>());}
  out},
 Some("peer_input_batch")=>{let Worker{rt,peer}=&mut *w;let Some(p)=peer.as_mut()else{return error("no_active_peer")};let Some(list)=v["events"].as_array().filter(|a|!a.is_empty()&&a.len()<=256)else{return error("invalid_input_batch")};let result=rt.block_on(async{tokio::time::timeout(Duration::from_secs(6),async{for e in list{input(p,e,&v).await?;}Ok::<(),&'static str>(())}).await});let mut reply=json!({"answered":p.answered,"inputSent":p.state.input.load(Ordering::Relaxed),"pressedMouse":p.input.button_count(),"pressedKeys":p.input.key_count()});match result{Ok(Ok(()))=>{},Ok(Err(e))=>reply["error"]=json!(e),Err(_)=>reply["error"]=json!("peer_operation_timeout")};reply},
 Some("peer_receive"|"peer_input")=>{let is_input=v["op"]=="peer_input";let Worker{rt,peer}=&mut *w;let Some(p)=peer.as_mut()else{return error("no_active_peer")};let result=rt.block_on(async{tokio::time::timeout(Duration::from_secs(6),async{if is_input{input(p,&v["event"],&v).await}else{receive(p,&v["event"]).await}}).await});let mut reply=json!({"answered":p.answered,"inputSent":p.state.input.load(Ordering::Relaxed),"pressedMouse":p.input.button_count(),"pressedKeys":p.input.key_count()});match result{Ok(Ok(()))=>(),Ok(Err(e))=>reply["error"]=json!(e),Err(_)=>reply["error"]=json!("peer_operation_timeout")};reply},
 Some("peer_multi")=>{let Worker{rt,peer}=&mut *w;let Some(p)=peer.as_mut()else{return error("no_active_peer")};rt.block_on(multi_command(p,&v["event"]))},
 Some("peer_touch")=>{if w.peer.as_ref().is_some_and(|p|p.multi_video){return error("multi_touch_not_supported")}let Worker{rt,peer}=&mut *w;let Some(p)=peer.as_mut()else{return error("no_active_peer")};match rt.block_on(touch_input(p,&v["event"])) {Ok(())=>json!({"sent":true}),Err(e)=>error(e)}},
 Some("peer_release_all")=>{let Worker{rt,peer}=&mut *w;if let Some(p)=peer.as_mut(){
  if v["revokeClipboard"]==true {p.state.hold.stop();p.state.clipboard.lock().unwrap().disable();}
  if p.multi_video{p.state.multi.lock().unwrap().invalidate_owner();}let (attempted,sent)=rt.block_on(release_all(p));if p.multi_video&&p.input.held_count()==0&&!p.touch_active{p.state.multi.lock().unwrap().revoke();}release_reply(p,attempted,sent)}else{json!({"inputReleaseAttempted":0,"inputReleaseSent":0,"inputUnreleased":0,"pressedMouse":0,"pressedKeys":0})}},
 Some("peer_setting")=>{if w.peer.as_ref().is_some_and(|p|p.multi_video)&&matches!(v["event"]["kind"].as_str(),Some("quality"|"fps"|"resolution"|"chroma")){return error("multi_stream_setting_not_supported")}let Worker{rt,peer}=&mut *w;let Some(p)=peer.as_mut()else{return error("no_active_peer")};let revision=v["settingRevision"].as_u64();
  if revision.is_some()&&v["roomGeneration"].as_u64()!=Some(p.room_generation){return error("session_changed")}
  rt.block_on(setting(p,&v["event"],revision))},
 Some("peer_terminal")=>{let Worker{rt,peer}=&mut *w;let Some(p)=peer.as_mut()else{return error("no_active_peer")};
  if matches!(v["event"]["action"].as_str(),Some("privacy_enable"|"privacy_status"|"privacy_restore")){return error("terminal_privacy_not_used")}
  if p.channels[4].ready_state()!=RTCDataChannelState::Open||!p.state.echo.load(Ordering::Acquire){return error("terminal_channel_not_ready")}
  let action=v["event"]["action"].as_str().unwrap_or("");
  if p.watch&&!matches!(action,"close"|"detach"|"detach_selected"|"status"|"read"){return error("terminal_watch_mode")}
  if p.mac_target&&!matches!(action,"close"|"detach"|"detach_selected") {
   // Probe on demand, including after an initially watch-only viewer resumes.
   if p.state.terminal_env.lock().unwrap().begin(){
    let request=bytes::Bytes::from(crate::wire::terminal_check_env_request(2_000_002));
    let sent=rt.block_on(async{tokio::time::timeout(Duration::from_secs(2),p.channels[0].send(&request)).await});
    if !matches!(sent,Ok(Ok(_))){p.state.terminal_env.lock().unwrap().observe(Err(String::new()));}
   }
   if let Err(code)=p.state.terminal_env.lock().unwrap().ready(){return error(code)}
  }
  if v["event"]["action"]=="read"{return match p.state.terminal.lock().unwrap().read(&v["event"]){Ok(v)=>v,Err(e)=>error(e)}}
  if v["event"]["action"]=="raw_read"{return match p.state.terminal.lock().unwrap().read_v2(&v["event"]){Ok(v)=>v,Err(e)=>error(e)}}
  let prepared=p.state.terminal.lock().unwrap().prepare(&v["event"]);let packet=match prepared{Ok(p)=>p,Err(e)=>return error(e)};
  let sent=if let Some(packet)=packet{matches!(rt.block_on(async{tokio::time::timeout(Duration::from_secs(2),p.channels[4].send(&bytes::Bytes::from(packet))).await}),Ok(Ok(_)))}else{true};
  if !sent{p.state.terminal.lock().unwrap().send_failed(v["event"]["action"].as_str().unwrap_or(""),v["event"]["session"].as_u64().and_then(|n|u32::try_from(n).ok()));}let mut out=p.state.terminal.lock().unwrap().snapshot();out["sent"]=json!(sent);out},
 Some("peer_metrics")=>{let Worker{rt,peer}=&mut *w;let Some(p)=peer.as_ref()else{return error("no_active_peer")};rt.block_on(metrics(p))},
 Some("peer_end_media")=>{
   // Cloud leave may take seconds. Stop feedback at local teardown, including
   // when no more RTP arrives and the silence watchdog would otherwise retry.
   if let Some(p)=w.peer.as_ref().filter(|p|p.mac_target){let _=p.stop.send(true);}
   if w.peer.as_ref().is_some_and(|p|p.terminal_only){
    let Worker{rt,peer}=&mut *w;
    if let Some(p)=peer.as_mut().filter(|p|p.mac_target){p.ending=true;rt.block_on(revoke_mac_tools(p));}
    return json!({"terminalOnly":true,"privacyChanged":false})
   }
   let Worker{rt,peer}=&mut *w;
   if let Some(p)=peer.as_mut().filter(|p|p.files_only||p.catalog_only||p.lock_only){
    if p.mac_target{
     p.ending=true;
     let cancel=p.state.files.lock().unwrap().set_tools_blocked(true,now_ms());
     p.state.catalog.lock().unwrap().revoke();
     rt.block_on(send_files(&p.state,&p.channels,cancel));
    }
    return json!({"sent":false,"reason":"files_only"})
   }
   let Worker{rt,peer}=&mut *w;
   let Some(p)=peer.as_mut()else{return json!({"sent":false,"reason":"no_active_peer"})};
   p.state.hold.stop();p.state.clipboard.lock().unwrap().disable();p.ending=p.mac_target;
   if !p.state.center.lock().unwrap().begin_end_media(){return json!({"sent":false,"alreadyEnded":true,"remoteAck":null,"operation":"prepare_disconnect"})}
   if p.mac_target{rt.block_on(revoke_mac_tools(p));return json!({"sent":false,"prepared":true,"privacyChanged":false})}
   let terminal_close=p.state.terminal.lock().unwrap().prepare(&json!({"action":"detach_selected"})).ok().flatten();
   if let Some(packet)=terminal_close{let _=rt.block_on(async{tokio::time::timeout(Duration::from_millis(300),p.channels[4].send(&bytes::Bytes::from(packet))).await});}
   // Leave session cleanup to the host. Mode 1 is an explicit opt-out, not a disconnect command.
   json!({"sent":false,"prepared":true,"remoteAck":null,"operation":"prepare_disconnect","privacyChanged":false})},
 Some("peer_video_request")=>{let Worker{rt,peer}=&mut *w;let Some(p)=peer.as_mut()else{return error("no_active_peer")};if p.channels[0].ready_state()!=RTCDataChannelState::Open{return json!({"sent":false,"reason":"control_channel_closed"})}let sent=rt.block_on(async{tokio::time::timeout(Duration::from_secs(2),p.channels[0].send(&bytes::Bytes::from(crate::wire::request_video_track()))).await});match sent{Ok(Ok(_))=>{p.state.video_requested.store(true,Ordering::Release);json!({"sent":true})}Ok(Err(_))=>json!({"sent":false,"reason":"send_failed"}),Err(_)=>json!({"sent":false,"reason":"send_timeout"})}},
 Some("peer_microphone")=>{let Worker{rt,peer}=&mut *w;let Some(p)=peer.as_mut()else{return error("no_active_peer")};rt.block_on(microphone(p,&v["event"]))},
 Some("peer_advanced")=>{if w.peer.as_ref().is_some_and(|p|p.multi_video){return error("multi_advanced_not_supported")}let Worker{rt,peer}=&mut *w;let Some(p)=peer.as_mut()else{return error("no_active_peer")};let _=display_sample(p);rt.block_on(flush_fallback_switch(p));let owned=!p.watch&&!p.assist&&!p.ending&&!p.state.disconnected.load(Ordering::Acquire)&&v["toolRoom"]==p.room_generation&&v["roomGeneration"]==p.room_generation;
 rt.block_on(advanced(p,&v["event"],owned))},
  Some("peer_clipboard")=>{let Worker{rt,peer}=&mut *w;let Some(p)=peer.as_mut()else{return error("no_active_peer")};let prepared={
   let mut clip=p.state.clipboard.lock().unwrap();
   if v["roomGeneration"].as_u64()!=Some(p.room_generation) || !clip.current(v["clipboardRevision"].as_u64()){
    return error("stale_clipboard_command")
   }
   if !matches!(v["event"]["action"].as_str(),Some("disable"|"status")) &&
      (p.assist||p.watch||p.ending||p.state.disconnected.load(Ordering::Acquire)){
    return error("clipboard_desktop_required")
   }
   clip.allow_file_offers(v["allowFileOffers"]==true&&!p.watch&&!p.assist&&!p.ending);
   let (out,messages)=match clip.command_for_target(&v["event"],p.mac_target){Ok(r)=>r,Err(e)=>return error(e)};
   (out,messages,clip.reply_generation())
  };
  let (mut out,messages,generation)=prepared;
  let total=messages.len();
  let sent=rt.block_on(crate::clipboard::send_packets(messages,generation,|channel,data|{
   let sender=&p.channels[channel];
   async move {
    let payload=bytes::Bytes::from(data);
    if channel==1 {sender.send_text_bytes(&payload).await.is_ok()} else {sender.send(&payload).await.is_ok()}
   }
  }));
  if let Some(seq)=out["seq"].as_u64(){p.state.clipboard.lock().unwrap().mark_sent(seq,sent==total);}
  if total>0{out["sentMessages"]=json!(sent);out["totalMessages"]=json!(total);out["sent"]=json!(sent==total);if sent!=total{out["error"]=json!("clipboard_send_incomplete");}}
  out
 },
 Some("peer_files_prepare")=>{let Worker{rt,peer}=&mut *w;let Some(p)=peer.as_mut()else{return error("no_active_peer")};if !peer_files_permitted(p){return error("mac_desktop_only")}let event=&v["event"];if matches!(event["op"].as_str(),Some("list"|"upload"|"download")) && (p.channels[0].ready_state()!=RTCDataChannelState::Open || p.channels[3].ready_state()!=RTCDataChannelState::Open || !p.state.echo.load(Ordering::Acquire)){return error("file_channels_not_ready")}
  let prepared=if event.get("desktopSource").is_some(){
   if !desktop_files_permitted(p,&v){return error("mac_desktop_only")}
   // Never make synchronous clipboard revocation wait on the FTP lock or IO.
   let (paths,guard)={
    let mut clip=p.state.clipboard.lock().unwrap();
    if !clip.desktop_current(event){return error("stale_clipboard_command")}
    let paths=if event["desktopSource"]=="copy"&&matches!(event["op"].as_str(),Some("list"|"download")){
     clip.file_paths(event["clipboardVersion"].as_u64()).map(<[_]>::to_vec)
    }else{None};
    (paths,if event["desktopSource"]=="copy"{clip.copy_guard()}else{clip.desktop_guard()})
   };
   let mut files=p.state.files.lock().unwrap();
   let prepared=files.prepare_desktop(event,paths.as_deref(),now_ms());
   if prepared.is_ok(){files.bind_desktop_guard(guard);}
   prepared
  }else{p.state.files.lock().unwrap().prepare(event,now_ms())};
  match prepared{Ok(messages)=>{rt.block_on(send_files(&p.state,&p.channels,messages));p.state.files.lock().unwrap().snapshot()},Err(e)=>json!({"error":e})}},
 Some("peer_catalog")=>{
  let Worker{rt,peer}=&mut *w;
  let Some(p)=peer.as_mut() else {return error("no_active_peer")};
  let event=&v["event"];
  let action=event["action"].as_str().unwrap_or("");
  if p.mac_target && action=="cancel_scan"{p.state.catalog.lock().unwrap().cancel_scan();return json!({"cancelled":true})}
  if p.mac_target && !p.state.echo.load(Ordering::Acquire){return error("catalog_channel_opening")}
  if p.files_only || (action=="launch" && (p.catalog_only || p.watch || event["confirmed"]!=true)) {return error("catalog_action_unavailable")}
  let channel=&p.channels[1];
  if channel.ready_state()!=RTCDataChannelState::Open {return error("catalog_channel_opening")}
  let packet=p.state.catalog.lock().unwrap().command(action,event["id"].as_str().unwrap_or(""));
  match packet {
   Err(e)=>error(e),
   Ok(Some(packet))=>{let sent=rt.block_on(async{matches!(tokio::time::timeout(Duration::from_secs(3),channel.send_text_bytes(&bytes::Bytes::from(packet))).await,Ok(Ok(_)))});if sent{json!({"sent":true})}else{p.state.catalog.lock().unwrap().send_failed();error("catalog_send_failed")}},
   Ok(None)=>p.state.catalog.lock().unwrap().status(event["list"]==true)
  }
 },
 Some("peer_files_status")=>{
  let Some(p)=w.peer.as_ref()else{return error("no_active_peer")};
  if !peer_files_permitted(p){return error("mac_desktop_only")}
  let event=&v["event"];
  if event.get("desktopSource").is_some()&&(!desktop_files_permitted(p,&v)||!p.state.clipboard.lock().unwrap().desktop_current(event)){
   return error("stale_clipboard_command")
  }
  p.state.files.lock().unwrap().status_for(event)
 },
 Some("peer_files_read")=>{let Some(p)=w.peer.as_ref()else{return error("no_active_peer")};if !peer_files_permitted(p){return error("mac_desktop_only")}
  let event=&v["event"];
  if event.get("desktopSource").is_some(){
   if !desktop_files_permitted(p,&v)||!p.state.clipboard.lock().unwrap().desktop_current(event){
    return error("stale_clipboard_command")
   }
   return p.state.files.lock().unwrap().read_desktop_chunk(event)
  }
  let files=p.state.files.lock().unwrap();
  if files.desktop_active(){return error("file_operation_busy")}
  files.read_chunk()},
 Some("peer_close")=>{close(&mut w)},_=>error("invalid_peer_operation")}
}
