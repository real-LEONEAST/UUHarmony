// SPDX-License-Identifier: GPL-3.0-only
use super::*;
use crate::port_mapping::{BoundMapping, Config as PortMappingConfig, CAPTURE_TYPE as PORT_MAPPING};
use crate::signal::SignalCore;
#[derive(Default)]
struct Lab { clipboard_watch:bool, assistance:bool, takeover_token:Option<String>, room_generation:u64, peer_config:Option<Value>, retry_leave:Option<(u64,RoomLeave)>, mac_target:bool, mac_watch:bool, client_type:Option<u32>,multi_video:bool,primary_generation:u32,preferred_fps:Option<u64>,cursor_capture:Option<bool>,decoder_envelope:Option<(u32,u32,u32,u32,u32)>,capture_type:u32, signal:SignalCore, desktop:crate::unlock_binding::BoundDesktop, mac_desktop:crate::unlock_binding::BoundDesktop, targets:Vec<Value>, selected:Option<String>, offline:bool, offer_delay:u64, assist_fallback:bool, assist_v2:bool, leave:Option<RoomLeave>, port_mapping:Option<BoundMapping>, borrowed_mapping:bool, mapping_stopping:bool }
impl Lab {
 fn joined(&self)->bool { self.room_generation!=0 || self.signal.active() }
 fn mac_tool_room(&self,c:&Core)->bool{
  self.mac_target && self.owned_tool_room(c)
 }
 fn desktop_file_room(&self,c:&Core)->bool{
  self.capture_type==1 && !self.clipboard_watch && self.owned_tool_room(c)
 }
 fn owned_tool_room(&self,c:&Core)->bool{
  !self.assistance && !self.mac_watch && !self.mapping_stopping
    && self.room_generation!=0 && self.signal.active() && c.logged() && !c.suspended
    && self.leave.as_ref().is_some_and(|room|room.accepted && room.source==LeaveSource::Owned
      && room.owner==c.account.user_id && room.client==c.id.client_id
      && self.targets.iter().any(|dev|dev["device_id"].as_str()==Some(&room.device)
        && (if self.mac_target {dev["platform"]==4 && crate::devices::mac_desktop(dev)}
            else {dev["platform"]==1 && !harmony_host(dev)})
        && desktop_allowed(dev,&c.id.device_id,&c.id.previous_mobile_device_id)))
 }
 fn mac_wallpaper_target(&self,c:&Core,v:&Value)->Option<&Value>{
  if self.capture_type!=1 || !self.mac_tool_room(c) || v["roomGeneration"].as_u64()!=Some(self.room_generation){return None}
  let room=self.leave.as_ref()?;
  self.targets.iter().find(|d|d["key"]==v["deviceKey"] && d["device_id"]==room.device
      && d["platform"]==4 && crate::devices::mac_desktop(d)
      && desktop_allowed(d,&c.id.device_id,&c.id.previous_mobile_device_id))
 }
 fn accept_room(&mut self) {
  static NEXT:std::sync::atomic::AtomicU64=std::sync::atomic::AtomicU64::new(1);
  self.room_generation=NEXT.fetch_add(1,std::sync::atomic::Ordering::Relaxed);
  self.peer_config=None;
  self.retry_leave=None;
 }
 fn authorize_peer(&mut self,v:&Value)->bool {
  if !self.signal.active() || self.room_generation==0 || v["roomGeneration"].as_u64()!=Some(self.room_generation)
      || !self.peer_config.as_ref().is_some_and(|config|config==&v["config"]) {return false}
  self.peer_config=None;
  true
 }
 fn stop_port_mapping(&mut self) -> Value {
  if self.capture_type==PORT_MAPPING {
   // A delayed attach must not restart forwarding while the list refreshes.
   self.mapping_stopping=true;
   if self.port_mapping.take().is_some(){return json!({"stopped":true,"remaining":0})}
  }
  let borrowed = std::mem::take(&mut self.borrowed_mapping);
  if (self.capture_type == PORT_MAPPING && self.room_generation!=0) || borrowed {
   return crate::peer::call(json!({"op":"peer_port_mapping_stop"}));
  }
  json!({"stopped":true,"remaining":0})
 }

 fn prepare_session_close(&mut self)->bool {
  #[cfg(target_env="ohos")]
  if self.mac_target && self.room_generation!=0 {crate::peer::revoke_mac_room(self.room_generation);}
  // Stop forwarding even on a lost signal or a failed UI stop. Room clear
  // still uses the live signaling connection before the final peer_close.
  let stopped=self.stop_port_mapping();
  stopped["stopped"]==true && stopped["remaining"]==0
 }
}
fn session_client_type(c:&Core)->Result<u32,&'static str>{match c.local_kind(){Some("mobile")=>Ok(2),Some("pc")=>Ok(3),_=>Err("local_device_type_unknown")}}
fn decoder_envelope(v:&Value,multi:bool)->Result<(u32,u32,u32,u32,u32),&'static str>{
 #[cfg(target_env="ohos")] {
  extern "C"{fn s5_video_slot_ready_details(slot:u32,generation:u32,w:*mut u32,h:*mut u32,codec:*mut u32,level:*mut u32,fps:*mut u32)->bool;fn s5_video_ready_details(w:*mut u32,h:*mut u32,codec:*mut u32,level:*mut u32,fps:*mut u32)->bool;}
  let(mut w,mut h,mut codec,mut level,mut fps)=(0,0,0,0,0);
  let ok=if multi{let slot=v["renderSlot"].as_u64().filter(|n|*n==0).ok_or("primary_renderer_required")? as u32;let generation=v["videoGeneration"].as_u64().and_then(|n|u32::try_from(n).ok()).filter(|n|*n>0).ok_or("primary_renderer_required")?;unsafe{s5_video_slot_ready_details(slot,generation,&mut w,&mut h,&mut codec,&mut level,&mut fps)}}else{unsafe{s5_video_ready_details(&mut w,&mut h,&mut codec,&mut level,&mut fps)}};
  if ok&&(2..=8192).contains(&w)&&(2..=8192).contains(&h)&&[1,2].contains(&codec)&&level>0&&level<=255&&fps>0{return Ok((w,h,codec,level,fps))}Err("primary_decoder_not_ready")
 }
 #[cfg(not(target_env="ohos"))] {if multi{let _slot=v["renderSlot"].as_u64().filter(|n|*n==0).ok_or("primary_renderer_required")?;let _generation=v["videoGeneration"].as_u64().and_then(|n|u32::try_from(n).ok()).filter(|n|*n>0).ok_or("primary_renderer_required")?;Err("primary_decoder_not_ready")}else{Ok((1280,720,1,31,30))}}
}
// Keep the accepted room's own controller identity independent of device refresh/selection.
// The by-device clear API is deliberately reserved for the explicit disconnect-all action.
#[derive(Clone,Copy,PartialEq)]
enum LeaveSource { Owned, Conflict, Assistance }
struct RoomLeave { source:LeaveSource, device:String, client:String, owner:String, accepted:bool, participant:Option<String> }
impl Drop for RoomLeave { fn drop(&mut self){self.device.zeroize();self.client.zeroize();self.owner.zeroize();if let Some(p)=self.participant.as_mut(){p.zeroize();}} }
impl RoomLeave {
 fn observe_participant(&mut self,c:&Core,devices:&[Value]){
  // An assistance room is bound by its own response, never by my_binded_devices.
  if self.source==LeaveSource::Assistance||!self.accepted||self.client!=c.id.client_id||self.owner!=c.account.user_id{return}
  if let Some(mut prior)=self.participant.take(){prior.zeroize();}
  let mut rows=devices.iter().filter(|d|d["device_id"].as_str()==Some(&self.device));
  let Some(row)=rows.next().filter(|_|rows.next().is_none())else{return};
  self.participant=crate::devices::unique_local_participant(c,row).map(str::to_owned);
 }
 fn request(&self,c:&Core)->Option<Value>{
  if !self.accepted||!c.logged()||self.owner!=c.account.user_id||self.client!=c.id.client_id||self.device.is_empty()||self.client.is_empty(){return None}
  // Official Android 4.45.0 Le9/C2.invokeSuspend: POST clear/{deviceId}/{clientId}.
  let participant=match self.participant.as_deref() {
   Some(route)=>route,
   None if self.source==LeaveSource::Owned=>&self.client,
   None=>return None,
  };
  let path=format!("/api/v1/room/clear/{}/{}",segment(&self.device),segment(participant));
  // This request must not replace Core.pending: account refresh and teardown have independent lifetimes.
  let binding=if self.participant.is_none(){"unobserved"}else if participant==self.client{"confirmed"}else{"registered_device"};
  Some(json!({"id":0,"url":format!("{BASE}{path}"),"headers":c.headers("POST",&path,"","room_leave"),"body":"","timeoutMs":2200,"participantBinding":binding}))
 }
}
use std::sync::Arc;
type Sessions = BTreeMap<u32,Arc<Mutex<Lab>>>;
fn labs()->&'static Mutex<Sessions>{
 static LABS:OnceLock<Mutex<Sessions>>=OnceLock::new();
 LABS.get_or_init(||Mutex::new(BTreeMap::new()))
}
fn account_lab(slot:u32)->Arc<Mutex<Lab>>{
 labs().lock().unwrap().entry(slot).or_default().clone()
}
#[cfg(test)]
fn lab()->Arc<Mutex<Lab>>{account_lab(0)}
pub(super) fn mac_unlock_context(c:&Core,room:Option<u64>)->Option<(String,u64)>{
    let handle=account_lab(c.slot);let l=handle.lock().unwrap();
    if l.capture_type!=1 || room.is_some_and(|r|r!=l.room_generation) || !l.mac_tool_room(c) ||
        l.mac_desktop.platform()!=crate::unlock_binding::PLATFORM_MAC {return None}
    l.mac_desktop.current(c).map(|(scope,epoch)|(scope.to_owned(),epoch))
}
pub(super) fn unlock_context_for(c:&Core,platform:u8)->Option<(String,u64)>{
    if platform==crate::unlock_binding::PLATFORM_MAC{return mac_unlock_context(c,None)}
    let handle=account_lab(c.slot);let l=handle.lock().unwrap();
    if !l.signal.active()||c.suspended||!c.logged()||l.assistance{return None}
    if l.mac_target{return None}
    l.desktop.current(c).map(|(scope,epoch)|(scope.to_owned(),epoch))
}
fn now(v:&Value)->u64{v["nowMs"].as_u64().unwrap_or(0)}
fn err(s:&str)->Value{json!({"error":s,"actions":[],"signal":{"state":"error","message":s}})}
fn allowed(dev:&Value,own:&str,previous_mobile:&str)->bool{dev["platform"]==1 && dev["status"]=="CONNECTED" && dev["device_id"].as_str().is_some_and(|s|!s.is_empty()&&s!=own&&s!=previous_mobile)}
// Basic desktop selection can use the OS fallback. Mac tools additionally
// require an explicit platform 4 on the authenticated room's device.
fn desktop_allowed(dev:&Value, own:&str, previous_mobile:&str)->bool {
    allowed(dev,own,previous_mobile) || (crate::devices::mac_desktop(dev)
        && dev["status"]=="CONNECTED" && dev["device_id"].as_str()
            .is_some_and(|id| !id.is_empty() && id!=own && id!=previous_mobile))
}

fn room_mac(selected_mac:bool, publisher:&Value, assistance:bool)->Result<bool,&'static str>{
    // The room is authoritative. Never silently change a confirmed device's
    // input protocol or reuse tool permissions on a mismatched publisher.
    if assistance {
        // Verification-code assistance only supports explicit Windows/macOS publishers.
        // Missing or unknown platforms are never guessed from the invitation code.
        return match publisher.as_i64() {
            Some(1) => Ok(false),
            Some(4) => Ok(true),
            _ => Err("publisher_platform_mismatch"),
        };
    }
    if publisher.is_null() { return Ok(selected_mac); }
    match publisher.as_i64() {
        Some(4) if selected_mac => Ok(true),
        Some(1) if !selected_mac => Ok(false),
        _ => Err("publisher_platform_mismatch"),
    }
}
#[derive(Clone,Copy,Debug,PartialEq,Eq)]
pub(crate) enum MacRole { Desktop, Watch, Assist }
pub(crate) fn mac_role(watch:bool,assist:bool)->MacRole { if assist {MacRole::Assist} else if watch {MacRole::Watch} else {MacRole::Desktop} }
// New controller operations must carry the active account's room, including
// calls made from another slot while the shared worker owns a Mac peer.
pub(crate) fn owned_mac_display(event:&Value)->bool {
    matches!(event["action"].as_str(),Some("super_screen"|"create_virtual_screen"|"delete_virtual_screen")) || (event["action"]=="set_display_mode" && !event["dpiScale"].is_null())
}
pub(crate) fn owned_mac_operation(v:&Value)->bool {
    match v["op"].as_str() {
        Some("peer_catalog"|"peer_multi") => true,
        Some("peer_setting") => matches!(v["event"]["kind"].as_str(),Some("host_mute"|"reboot"|"shutdown"|"fps")),
        Some("peer_advanced") => owned_mac_display(&v["event"]),
        _ => false,
    }
}
pub(crate) fn files_only_operation(op:&str)->bool {
    matches!(op,"peer_poll"|"peer_receive"|"peer_files_prepare"|"peer_files_status"|"peer_files_read"
        |"peer_close"|"peer_release_all"|"peer_end_media")
}
fn multi_cleanup(v:&Value)->bool {
    v["op"]=="peer_multi" && matches!(v["event"]["action"].as_str(),Some("snapshot"|"revoke"|"close"))
}
pub(crate) fn mac_operation_role(v:&Value,role:MacRole)->bool {
    // Toggling watch must never promote an assistance session to a tool role.
    if role==MacRole::Assist {
        match v["op"].as_str() {
            Some("peer_advanced") => return v["event"]["action"]=="status",
            Some("peer_setting") => return v["event"]["kind"]=="watch",
            _ => {}
        }
    }
    let watching=role==MacRole::Watch;
    if owned_mac_operation(v) {return role==MacRole::Desktop || (watching && multi_cleanup(v))}
    match v["op"].as_str() {
        Some("peer_poll"|"peer_receive"|"peer_close"|"peer_end_media"|"peer_video_request"
            |"peer_input"|"peer_input_batch"|"peer_release_all"|"peer_metrics") => true,
        // Owned, non-watch, non-assist Mac desktop only: TERM and Message 27 port mapping.
        Some("peer_terminal"|"peer_port_mapping_attach"|"peer_port_mapping_stop") => role==MacRole::Desktop,
        Some("peer_clipboard") => role==MacRole::Desktop || matches!(v["event"]["action"].as_str(),Some("disable"|"status")),
        Some("peer_setting") => match v["event"]["kind"].as_str() {
            // Independent role allowlist: lock/auto-lock 10/19 are owned-desktop only.
            Some("watch") => true,
            Some("auto_lock"|"lock_now") => role==MacRole::Desktop,
            // Mac only supports the privacy screensaver (2) and off (1); screen-off stays blocked.
            Some("privacy") => matches!(v["event"]["value"].as_u64(),Some(1|2)),
            _ => false,
        },
        Some("peer_advanced") => matches!(v["event"]["action"].as_str(),Some("status"|"switch_screen"|"set_display_mode")),
        Some("peer_files_prepare"|"peer_files_status"|"peer_files_read") => role==MacRole::Desktop,
        _ => false,
    }
}
pub(crate) fn mac_operation(v:&Value,watch:bool)->bool { mac_operation_role(v,mac_role(watch,false)) }
fn harmony_host(dev:&Value)->bool {
    dev["platform"] == 1 && dev["os"].as_str().is_some_and(is_harmony_os)
}
fn is_harmony_os(os:&str)->bool {
    let os = os.trim().to_ascii_lowercase();
    os == "harmonyos" || os.starts_with("harmonyos ") || os.starts_with("harmonyos-") || os.starts_with("openharmony")
}
fn windows_cursor_capture(dev:&Value,client_type:u32,requested:&Value)->(Option<bool>, &'static str){
    if !matches!(client_type,2|3) || dev["platform"]!=1 { return (None,"unsupported_platform"); }
    if client_type==2 && harmony_host(dev) { return (Some(false),"harmony_mobile"); }
    // Mobile switches between touch and a local pointer during the same session.
    // Never bake a second pointer into the Windows video when reconfiguring it.
    let enabled=client_type==3 && requested==true;
    // Owned PC entries may omit their OS while still accepting desktop capture settings.
    let Some(os)=dev["os"].as_str().map(str::trim).filter(|value|!value.is_empty()) else {
        return (Some(enabled),"os_missing");
    };
    let os=os.to_ascii_lowercase();
    if os=="windows" || os.starts_with("windows ") { (Some(enabled),"windows") }
    else { (None,"os_unrecognized") }
}
fn bind_port_mapping(c: &Core, dev: &Value, options: &Value, allow_mac: bool) -> Result<BoundMapping, Value> {
 let target=dev["platform"]==1 || (allow_mac && crate::devices::mac_desktop(dev));
 if !target || session_client_type(c) != Ok(3) || c.suspended || harmony_host(dev) {
  return Err(err("port_mapping_requires_pc_and_windows"));
 }
 let config = PortMappingConfig::parse(options).map_err(err)?;
 config.bind().map_err(|error| {
  let mut reply = err(&error.to_string());
  reply["osError"] = json!(error.source.raw_os_error());
  reply
 })
}
fn segment(s:&str)->String{s.bytes().map(|b|if b.is_ascii_alphanumeric()||b"-._~".contains(&b){(b as char).to_string()}else{format!("%{b:02X}")}).collect()}
fn join_rejection_reason(status:u64,b:&Value)->Option<&'static str>{
 if status!=400||b["code"].as_i64()!=Some(2007){return None}
 let msg=b["msg"].as_str().map(str::trim).unwrap_or("");
 if msg.is_empty(){return Some("empty_or_missing")}
 if matches!(msg,"当前客户端版本较低，请更新到最新版后再试"|"控制端版本较低，请更新到最新版后再试"){return Some("controller_version_too_low")}
 Some("unrecognized")
}
fn join_data(status:u64,b:&Value)->Result<Value,&'static str>{
 if b["code"]==2002{return Err("remote_session_busy")}
 if status==429{return Err("join_rate_limited")}
 if status>=500{return Err("join_service_unavailable")}
 if matches!(status,200|400){
  match b["code"].as_i64(){
   Some(2001)=>return Err("join_room_device_offline"),
   Some(1131)=>return Err("join_invalid_assistance_credentials"),
   Some(2007)=>return Err("join_room_rejected_2007"),
   _=>{}
  }
 }
 if status!=200{return Err("join_http_rejected")}
 if b["code"]!=0{return Err("join_service_rejected")}
 let d=&b["data"];
 if d["token"].as_str().is_none_or(|s|s.is_empty()||s.len()>8192) || d["signaling_list"].as_array().is_none_or(|a|a.is_empty()||a.len()>8||a.iter().any(|v|v.as_str().is_none_or(|s|!s.starts_with("wss://")||s.len()>4096))) || !d["report_token"].is_string() || !d["report_url"].is_string(){return Err("invalid_join_response")}
 Ok(d.clone())
}
#[cfg(target_env = "ohos")]
pub fn ws_dispatch(v: &Value) -> Value {
    ws_op(v).unwrap_or_else(|| json!({"ok": false}))
}
#[cfg(not(target_env = "ohos"))]
pub fn ws_dispatch(_v: &Value) -> Value { json!({"ok": false}) }

#[cfg(target_env = "ohos")]
fn ws_op(v: &Value) -> Option<Value> {
    let op = v["op"].as_str().unwrap_or("");
    if !op.starts_with("ws_") { return None; }
    let handle = v["handle"].as_u64().unwrap_or(0).min(u32::MAX as u64) as u32;
    Some(match op {
        "ws_open" => { let url = v["url"].as_str().unwrap_or(""); let token = v["token"].as_str().unwrap_or(""); crate::signal_ws::open(handle, url, token); json!({"ok": true}) }
        "ws_send" => { let kind = v["kind"].as_str().unwrap_or("text"); let data = v["data"].as_str().unwrap_or(""); json!({"ok": crate::signal_ws::send(handle, kind, data)}) }
        "ws_poll" => crate::signal_ws::poll(handle),
        "ws_close" => { crate::signal_ws::close(handle); json!({"ok": true}) }
        _ => json!({"ok": false}),
    })
}
#[cfg(not(target_env = "ohos"))]
fn ws_op(_v: &Value) -> Option<Value> { None }

pub fn dispatch(c:&mut Core,v:Value)->Value{
 let op=v["op"].as_str().unwrap_or("");
 if let Some(result)=ws_op(&v){return result;}
 if op.starts_with("peer_"){
    // A Mac capture-5 room has no desktop, even before the peer has opened.
    if op!="peer_start" && !files_only_operation(op) {
        let handle=account_lab(c.slot);let l=handle.lock().unwrap();
        if l.mac_target && l.capture_type==5{return err("mac_desktop_only")}
    }
    match op {
      "peer_start" => {
        let handle=account_lab(c.slot);let mut l=handle.lock().unwrap();
        // Publisher metadata may be missing, so leave routing cannot define the session role.
        let assist=l.assistance;
        if assist && (v["multiVideo"]==true || l.multi_video) {return err("assistance_multi_video_unsupported")}
        if !c.logged() || !l.authorize_peer(&v) {return err("unverified_peer_generation")}
        if l.mac_target && (matches!(l.capture_type,5|7|8|PORT_MAPPING)||l.multi_video) && !l.mac_tool_room(c){return err("mac_desktop_only")}
        if l.mac_target && (v["lockOnly"]==true
            || !matches!(l.capture_type,1|5|7|8|PORT_MAPPING)
            || (l.capture_type==7)!=(v["catalogOnly"]==true)
            || l.multi_video!=(v["multiVideo"]==true)
            || (l.capture_type==8)!=(v["terminalOnly"]==true)
            || (l.capture_type==5)!=(v["filesOnly"]==true)
            || ((l.capture_type==5 || l.capture_type==8 || l.capture_type==PORT_MAPPING || v["terminalOnly"]==true) && (l.mac_watch || l.assistance))
            || !l.signal.active()) {return err("mac_desktop_only")}
        if l.capture_type == PORT_MAPPING {
          if !c.logged() || !l.signal.active() { return err("port_mapping_room_required"); }
          let Some(mapping) = l.port_mapping.take() else { return err("port_mapping_listener_required"); };
          #[cfg(target_env="ohos")]
          {
           let mut request=v;
           request["macTarget"]=json!(l.mac_target);
           request["macWatch"]=json!(false);
           request["assist"]=json!(false);
           return crate::peer::start_mapping(request,mapping);
          }
          #[cfg(not(target_env="ohos"))]
          { drop(mapping); return err("port_mapping_peer_unavailable"); }
        }
        if v["filesOnly"]!=true&&v["catalogOnly"]!=true&&v["lockOnly"]!=true&&v["terminalOnly"]!=true&&l.decoder_envelope.is_none(){return err("primary_decoder_not_ready")}
        l.desktop.peer_start(&v["config"]);
        if l.mac_tool_room(c) && l.capture_type==1 { l.mac_desktop.peer_start(&v["config"]); }
        let mut request=v;
        request["decoderCodec"]=json!(l.decoder_envelope.map(|d|d.2).unwrap_or(1));
        request["decoderLevel"]=json!(l.decoder_envelope.map(|d|d.3).unwrap_or(31));
        request["decoderWidth"]=json!(l.decoder_envelope.map(|d|d.0).unwrap_or(1280));
        request["decoderHeight"]=json!(l.decoder_envelope.map(|d|d.1).unwrap_or(720));
        request["decoderFps"]=json!(l.decoder_envelope.map(|d|d.4).unwrap_or(30));
        request["initialFps"]=json!(l.signal.initial_fps());
        request["cursorCapture"]=json!(l.signal.cursor_capture());
        request["multiVideo"]=json!(l.multi_video);
        request["macTarget"]=json!(l.mac_target);
        request["macWatch"]=json!(l.mac_target && l.mac_watch);
        request["assist"]=json!(assist);
        #[cfg(target_env="ohos")]
        if l.multi_video {
          extern "C" {fn s5_video_slot_max_instances(slot:u32,generation:u32)->u32;}
          request["rendererLimit"]=json!(unsafe{s5_video_slot_max_instances(0,l.primary_generation)}.min(crate::advanced_controls::MAX_SCREENS as u32));
        }
        let result=crate::peer::call(request);
        if !result["offer"].is_string(){l.desktop=Default::default();l.mac_desktop=Default::default()}
        return result;
      }
      "peer_receive" if v["event"]["type"]=="answer" => {
        let result=crate::peer::call(v.clone());
        let handle=account_lab(c.slot);let mut l=handle.lock().unwrap();
        if result["answered"]==true && result.get("error").is_none() {
          l.desktop.peer_answer(v["event"]["sdp"].as_str().unwrap_or(""));
          l.mac_desktop.peer_answer(v["event"]["sdp"].as_str().unwrap_or(""));
        } else {l.desktop=Default::default();l.mac_desktop=Default::default()}
        return result;
      }
      "peer_clipboard"=>{
        let handle=account_lab(c.slot);let l=handle.lock().unwrap();
        let cleanup=matches!(v["event"]["action"].as_str(),Some("disable"|"status"));
        if l.capture_type!=1 || l.room_generation==0 || v["roomGeneration"].as_u64()!=Some(l.room_generation)
           || (!cleanup && (l.assistance || l.clipboard_watch || l.mac_watch || !l.signal.active() || !c.logged() || c.suspended)) {
            return err("clipboard_desktop_required")
        }
        let mut request=v;
        request["allowFileOffers"]=json!(l.desktop_file_room(c));
        return crate::peer::call(request)
      }
      "peer_terminal"|"peer_files_prepare"|"peer_files_status"|"peer_files_read"=>{
        let handle=account_lab(c.slot);let l=handle.lock().unwrap();
        let mut request=v;
        // The peer worker is shared by slots. Never trust a bridge-supplied generation.
        let desktop=request["event"].get("desktopSource").is_some();
        let owned=if desktop{l.desktop_file_room(c)}else{l.mac_tool_room(c)};
        request["toolRoom"]=json!(if owned{l.room_generation}else{0});
        if desktop &&
           (!owned||
            request["roomGeneration"].as_u64()!=Some(l.room_generation)){
          return err("mac_desktop_only")
        }
        if l.mac_target && (request["toolRoom"]==0 ||
            (request["op"]!="peer_terminal" && request["roomGeneration"].as_u64()!=Some(l.room_generation)) ||
            !(l.capture_type==1 || (request["op"]=="peer_terminal"&&l.capture_type==8)
              || (l.capture_type==5 && matches!(request["op"].as_str(),Some("peer_files_prepare"|"peer_files_status"|"peer_files_read"))))){
         return err("mac_desktop_only")
        }
        return crate::peer::call(request);
      }
      _ if owned_mac_operation(&v) || (op=="peer_advanced" && matches!(v["event"]["action"].as_str(),Some("switch_screen"|"set_display_mode")))=>{
        let handle=account_lab(c.slot);let l=handle.lock().unwrap();
        let scoped=l.mac_tool_room(c) && (l.capture_type==1 ||
            (op=="peer_catalog" && l.capture_type==7 && v["event"]["action"]!="launch"));
        // An existing multi-window desktop must still be able to release slots in watch mode.
        let cleanup=l.mac_target && l.multi_video && !l.assistance && l.capture_type==1 && l.room_generation!=0 &&
            l.mac_watch && l.signal.active() && c.logged() && !c.suspended && multi_cleanup(&v);
        if l.mac_target && owned_mac_operation(&v) && ((!scoped && !cleanup)
            || v["roomGeneration"].as_u64()!=Some(l.room_generation)
            || (op=="peer_multi" && !l.multi_video)) {return err("mac_desktop_only")}
        let mut request=v;
        request["toolRoom"]=json!(if scoped||cleanup{l.room_generation}else{0});
        return crate::peer::call(request);
      }
      "peer_setting" if v["event"]["kind"]=="watch"=>{
        let handle=account_lab(c.slot);let mut l=handle.lock().unwrap();
        let mut request=v;
        request["toolRoom"]=json!(l.room_generation);
        let result=crate::peer::call(request);
        if result["localApplied"]==true{l.clipboard_watch=result["watch"]==true;}
        if l.mac_target && result["localApplied"]==true{
         l.mac_watch=result["watch"]==true;
         if l.mac_watch{l.borrowed_mapping=false;l.mac_desktop=Default::default();}
        }
        return result;
      }
      "peer_close"|"peer_end_media" => {
        let handle=account_lab(c.slot);let mut l=handle.lock().unwrap();
        l.desktop=Default::default();l.mac_desktop=Default::default();
        if l.mac_target{l.mapping_stopping=true;}
      }
      _=>()
    }
    return crate::peer::call(v)
 }
 let handle=account_lab(c.slot);let mut l=handle.lock().unwrap();
 if op.starts_with("signal_"){
    let was_active = l.signal.active();
    let mut result=l.signal.call(v);
    if l.room_generation!=0 && l.signal.active() && result["peerConfig"].is_object() {
      l.peer_config=Some(result["peerConfig"].clone());
      result["roomGeneration"]=json!(l.room_generation);
    }
    if l.signal.active(){l.desktop.observe_signal(&result);if l.mac_tool_room(c){l.mac_desktop.observe_signal(&result)}else{l.mac_desktop=Default::default()}}else{l.desktop=Default::default();l.mac_desktop=Default::default();if was_active{l.prepare_session_close();}}
    return result
 }
 match op {
  "port_mapping_start"=>{
   let mac_owned=l.mac_tool_room(c);
   if (l.mac_target && !mac_owned) || ((l.capture_type==PORT_MAPPING || l.mac_target) && l.mapping_stopping) || v["confirmed"]!=true || !c.logged() || !l.signal.active() || !matches!(l.capture_type, 1 | PORT_MAPPING) {
    return err("port_mapping_desktop_required");
   }
   let Some(room)=l.leave.as_ref().filter(|room|room.accepted && room.owner==c.account.user_id && room.client==c.id.client_id
       && (!l.mac_target || (room.source==LeaveSource::Owned && !l.assistance)))
    else{return err("port_mapping_desktop_required")};
   let target_ok=|dev:&Value| if l.mac_target {
       crate::devices::mac_desktop(dev) && desktop_allowed(dev,&c.id.device_id,&c.id.previous_mobile_device_id)
   } else { dev["platform"]==1 };
   let Some(dev)=l.targets.iter().find(|dev|v["deviceKey"].is_string() && dev["key"]==v["deviceKey"] &&
       dev["device_id"].as_str()==Some(&room.device) && target_ok(dev))
    else{return err("port_mapping_device_mismatch")};
   let bound=match bind_port_mapping(c,dev,&v["portMapping"],mac_owned){Ok(bound)=>bound,Err(reply)=>return reply};
   #[cfg(target_env="ohos")]
   {
    let result=crate::peer::attach_mapping(bound,l.room_generation);
    if l.capture_type==1 && result["portMapping"].is_object(){l.borrowed_mapping=true;}
    result
   }
   #[cfg(not(target_env="ohos"))]
   { drop(bound); err("port_mapping_peer_unavailable") }
  },
  "port_mapping_stop"=>{
    if let Some(id)=v.get("ruleId") {
      let result=crate::peer::call(json!({"op":"peer_port_mapping_stop","ruleId":id}));
      if result["remaining"]==0{l.borrowed_mapping=false;} result
    }else{l.stop_port_mapping()}
  },
  "privacy_wallpaper_request"=>{
   // Wallpaper selection never creates or reads a Windows password binding.
   let denied=||json!({"error":"owned_desktop_required"});
   if l.assistance || l.mac_watch {return denied()}
   if l.mac_target {
    let Some(target)=l.mac_wallpaper_target(c,&v) else{return denied()};
    if !crate::peer::mac_wallpaper_ready(l.room_generation){return denied()}
    // Recheck the live room after the ticket round trip, before sending bytes.
    if v["action"]=="check_upload" {return json!({"allowed":true})}
    return crate::privacy_wallpaper::request(c,target,&v);
   }
   if !matches!(v["action"].as_str(),Some("list"|"select")){return denied()}
   // The one-use selection is consumed by join; use the authenticated active
   // desktop binding for settings made after the connection has been opened.
   if !c.logged()||c.suspended||!l.signal.active()||l.capture_type!=1||!v["deviceKey"].as_str().is_some_and(|key|l.desktop.owns_current(c,key)){return err("owned_desktop_required")}
   let Some(target)=l.targets.iter().find(|d|d["key"]==v["deviceKey"]&&allowed(d,&c.id.device_id,&c.id.previous_mobile_device_id))else{return err("owned_desktop_required")};
   return crate::privacy_wallpaper::request(c,target,&v);
  },
  // Foreground account/list refresh must not steal the request id of an in-flight room join.
  "refresh"|"resume" if c.pending.as_ref().is_some_and(|(_,kind)|kind=="join"||kind=="assist_join")=>c.reply(None),
  "offline_start" if l.joined()||c.pending.is_some()=>err("session_already_active"),
  "offline_start"=>{l.desktop=Default::default();l.offline=false;l.signal.start(json!({"client_type":3,"token":"synthetic-room","signaling_list":["ws://127.0.0.1:18763"],"ws_connect_timeout_ms":12000}),"synthetic-client","synthetic-viewer-device",now(&v))},
  "offline_pass"=>{l.offline=true;json!({"offlinePassed":true})},
  "clear_device_control"=>{
   if v["confirmed"]!=true||!c.logged()||c.suspended||c.pending.is_some()||!c.devices_fresh()||l.signal.active(){return err("clear_control_unavailable")}
   let Some(key)=v["deviceKey"].as_str() else{return err("invalid_device_identity")};
   let Some(row)=c.devices.iter().find(|d|d["key"]==key&&d["current"]==false) else{return err("device_changed")};
   if row["participantToken"].as_str().is_none_or(|t|t.is_empty()||Some(t)!=v["participantToken"].as_str()){return err("control_session_changed")}
   let Some(dev)=l.targets.iter().find(|d|d["key"]==key&&allowed(d,&c.id.device_id,&c.id.previous_mobile_device_id)) else{return err("device_changed")};
   let path=format!("/api/v1/room/clear/by_device/{}",segment(dev["device_id"].as_str().unwrap()));
   c.devices_refresh_failed=true;let mut result=c.request("clear_control",&path,None);result["request"]["timeoutMs"]=json!(12000);return result;
  },
  "select_device"=>{
   if !c.logged(){return err("authentication_required")}
   if c.pending.is_some(){return err("auth_busy")}
   if !c.has_device_snapshot(){return err("device_list_unavailable")}
   let Some(key)=v["deviceKey"].as_str().filter(|s|s.len()==64&&s.bytes().all(|b|b.is_ascii_hexdigit()))else{return err("invalid_device_identity")};
   let Some(device)=l.targets.iter().find(|d|d["key"]==key&&desktop_allowed(d,&c.id.device_id,&c.id.previous_mobile_device_id))else{return err("select_own_online_windows_required")};
   let harmony=harmony_host(device);
   let mac=crate::devices::mac_desktop(device);
   let mac_tools=mac&&device["platform"]==4;
   l.takeover_token=v["participantToken"].as_str().map(str::to_owned);
   l.selected=Some(key.into());json!({"selectedKey":key,"selectionValid":true,"harmonyHost":harmony,"macTarget":mac,"macTools":mac_tools})
  },
  "assist_join"=>{
   if l.joined(){return err("session_already_active")}
   if v["confirmed"]!=true || !c.logged() || c.pending.is_some(){return err("explicit_assistance_confirmation_required")}
   if let Err(e)=crate::wire::local_display(v["viewerWidth"].as_u64().unwrap_or(0),v["viewerHeight"].as_u64().unwrap_or(0),v["viewerRefresh"].as_u64().unwrap_or(0)){return err(e)}
   let Some(id)=v["connectId"].as_str().filter(|s|!s.trim().is_empty()&&s.len()<=256&&!s.chars().any(char::is_control))else{return err("invalid_assistance_id")};
   let Some(code)=v["connectCode"].as_str().filter(|s|!s.trim().is_empty()&&s.len()<=1024&&!s.chars().any(char::is_control))else{return err("invalid_assistance_code")};
   let legacy=v["legacy"]==true;
   if legacy&&!l.assist_fallback{return err("assistance_fallback_not_authorized")}
   if v["multiVideo"]==true {return err("assistance_multi_video_unsupported")}
   if v["filesOnly"]==true {return err("assistance_file_transfer_forbidden")}
   if ["terminalOnly","catalogOnly","lockOnly"].iter().any(|k|v[*k]==true)||v.get("portMapping").is_some(){return err("assistance_tool_forbidden")}
   let client_type=match session_client_type(c){Ok(t)=>t,Err(e)=>return err(e)};
   let decoder=match decoder_envelope(&v,false){Ok(d)=>Some(d),Err(e)=>return err(e)};
   l.clipboard_watch=true;
   l.assistance=true;l.cursor_capture=None;l.mac_target=false;l.mac_watch=false;
   l.client_type=Some(client_type);l.leave=None;l.desktop=Default::default();l.mac_desktop=Default::default();l.multi_video=false;l.preferred_fps=None;l.decoder_envelope=decoder;l.capture_type=1;l.assist_fallback=false;l.assist_v2=!legacy;l.selected=None;l.offer_delay=v["offerDelayMs"].as_u64().unwrap_or(0).min(3000);
   let path=if legacy{"/api/v1/room/join/share/by_code"}else{"/api/v2/room/join/share/by_code"};
   let mut r=c.request("assist_join",path,Some(json!({"connect_id":id,"connect_code":code})));
   // Only an opaque comparison key survives clearing the invitation credentials.
   // This is never a publisher ID or a route for a room clear.
   r["assistanceTarget"]=json!(crate::devices::key(c,&json!({"device_id":id})).map(|key|format!("assistance:{key}")));
   r["request"]["timeoutMs"]=json!(12000);r
  },
  "join"=>{
   let mapping = v.get("portMapping");
   let tool_roles = ["filesOnly","catalogOnly","lockOnly","terminalOnly"].iter().filter(|k|v[**k]==true).count();
   let data_only = tool_roles > 0 || mapping.is_some();
   // Data-only entry points have no desktop Surface or viewer display yet.
   if !data_only&&v.get("viewerWidth").is_some(){if let Err(e)=crate::wire::local_display(v["viewerWidth"].as_u64().unwrap_or(0),v["viewerHeight"].as_u64().unwrap_or(0),v["viewerRefresh"].as_u64().unwrap_or(0)){return err(e)}}
   if v["confirmed"]!=true{return err("explicit_device_confirmation_required")}
   let force_join = v["forceJoin"] == true;
   let force_confirmed = v["forceJoinConfirmed"] == true;
   if force_join && (!force_confirmed || data_only) { return err("explicit_takeover_confirmation_required") }
   if tool_roles + usize::from(mapping.is_some()) > 1 || (mapping.is_some() && v["multiVideo"]==true){return err("conflicting_session_roles")}
   if !c.logged(){return err("authentication_required")}
   if let Some((_,kind))=&c.pending{return err(if kind=="join"||kind=="assist_join"{"join_request_pending"}else{"auth_busy"})}
   if l.joined(){return err("session_already_active")}
   if !c.has_device_snapshot(){return err("device_list_unavailable")}
   let Some(key)=l.selected.clone() else{return err("device_selection_required")};
   if v["deviceKey"].as_str()!=Some(key.as_str()){return err("selection_confirmation_mismatch")}
   let Some(dev)=l.targets.iter().find(|d|d["key"]==key&&desktop_allowed(d,&c.id.device_id,&c.id.previous_mobile_device_id))else{return err("device_no_longer_online")};
   let mac=crate::devices::mac_desktop(dev);
   if mac&&v.get("watch").is_some_and(|watch|!watch.is_boolean()){return err("invalid_watch")}
   let mac_owner=dev["platform"]==4&&!c.suspended&&v["watch"]!=true;
   let mac_tool_ok=mac_owner&&(mapping.is_some() || v["terminalOnly"]==true || v["catalogOnly"]==true || v["filesOnly"]==true);
   if mac && ((data_only && !mac_tool_ok) || (v["multiVideo"]==true &&
       (!mac_owner || data_only || force_join || session_client_type(c)!=Ok(3)))) {return err("mac_desktop_only")}
   let client_type=match session_client_type(c){Ok(t)=>t,Err(e)=>return err(e)};
   // A refresh can land while the renderer is being prepared. Check the projected
   // participant identity at the last local point before creating the join POST.
   if force_join && (mac || l.takeover_token.is_some()) {
    let token=c.devices.iter().find(|row|row["key"]==key).and_then(|row|row["participantToken"].as_str());
    if !c.devices_fresh() || token.is_none_or(str::is_empty) || token!=l.takeover_token.as_deref() {
     return err("control_session_changed")
    }
   }
   let multi=v["multiVideo"]==true&&!data_only;
   let decoder=if !data_only{match decoder_envelope(&v,multi){Ok(d)=>Some(d),Err(e)=>return err(e)}}else{None};
   let port_mapping = if let Some(options) = mapping {
    match bind_port_mapping(c, dev, options, mac && mac_tool_ok) {
     Ok(bound) => Some(bound),
     Err(reply) => return reply,
    }
   } else { None };
   let path=format!("/api/v1/room/join/by_device/{}",segment(dev["device_id"].as_str().unwrap()));
   let (cursor_capture,cursor_target)=if mac{(None,"mac")}else if data_only{(None,"data_only")}else{windows_cursor_capture(dev,client_type,&v["captureWindowsCursor"])};
   let leave=RoomLeave{source:LeaveSource::Owned,device:dev["device_id"].as_str().unwrap().into(),client:c.id.client_id.clone(),owner:c.account.user_id.clone(),accepted:false,participant:None};
   let mac_platform=dev["platform"]==4;
   l.desktop=if !mac && v["watch"]==false && !data_only {
     crate::unlock_binding::BoundDesktop::for_device(c,&key)
   }else{Default::default()};
   l.mac_desktop=if mac && mac_platform && v["watch"]==false && !data_only {
     crate::unlock_binding::BoundDesktop::for_mac_device(c,&key)
   }else{Default::default()};
   l.clipboard_watch=v["watch"]==true;
   l.assistance=false;l.mac_target=mac;l.mac_watch=mac && v["watch"]==true;
   l.cursor_capture=cursor_capture;
   l.leave=Some(leave);
   l.capture_type=if port_mapping.is_some(){PORT_MAPPING}else if v["filesOnly"]==true||v["lockOnly"]==true{5}else if v["catalogOnly"]==true{7}else if v["terminalOnly"]==true{8}else{1};
   l.mapping_stopping=false;l.port_mapping=port_mapping;l.client_type=Some(client_type);l.multi_video=multi;l.primary_generation=if multi{v["videoGeneration"].as_u64().unwrap_or(0) as u32}else{0};l.preferred_fps=if !multi&&!data_only{v["preferredFps"].as_u64().filter(|fps|crate::center::FPS_TIERS.contains(fps))}else{None};l.decoder_envelope=decoder;
   l.offer_delay=v["offerDelayMs"].as_u64().unwrap_or(0).min(3000);
   l.selected=None;let mut r=c.request("join",&path,Some(json!({"force_join": force_join && force_confirmed})));r["request"]["timeoutMs"]=json!(12000);
   if !data_only {r["cursorTarget"]=json!(cursor_target);}
   r
  },
  "join_response"=>{
   let kind=c.pending.as_ref().filter(|(id,k)|Some(*id)==v["id"].as_u64()&&["join","assist_join"].contains(&k.as_str())).map(|(_,k)|k.clone());
   let Some(kind)=kind else{return err("stale_join_response")};
   let cursor_capture=l.cursor_capture.take();
   if kind=="assist_join"&&l.assist_v2&&matches!(v["httpStatus"].as_u64(),Some(404|405)){c.pending=None;l.client_type=None;l.assist_fallback=true;return json!({"assistFallback":true})}
   c.pending=None;c.last_http=v["httpStatus"].as_i64().unwrap_or(0);
   let b=serde_json::from_str::<Value>(v["body"].as_str().filter(|s|s.len()<=1048576).unwrap_or("")).unwrap_or(Value::Null);c.last_code=b["code"].as_i64().unwrap_or(-1);
   if c.last_code==1120||c.last_http==401{l.stop_port_mapping();l.client_type=None;l.leave=None;c.account=Account::default();l.targets.clear();return err("authentication_expired")}
   // The server can already have allocated a participant even if the
   // platform or signaling data below is rejected locally.
   let accepted=c.last_http==200&&c.last_code==0;
   if accepted {
     l.accept_room();
     let room=&b["data"];
     if kind=="assist_join" {
       // Only a server-reported publisher can identify the room. The assistance
       // code is not a device ID. Never clear every participant on a publisher.
       l.leave=room["publisher_device_id"].as_str()
         .filter(|id|!id.trim().is_empty()&&id.len()<=1024&&!id.chars().any(char::is_control))
         .map(|id|RoomLeave{source:LeaveSource::Assistance,device:id.into(),client:c.id.client_id.clone(),owner:c.account.user_id.clone(),
              accepted:true,participant:crate::devices::unique_local_participant(c,room).map(str::to_owned)});
     }
     if let Some(leave)=l.leave.as_mut(){leave.accepted=true;}
     // Classify the accepted room before validating the signaling response.
     match room_mac(l.mac_target,&room["publisher_platform"],kind=="assist_join") {
       Ok(mac)=>l.mac_target=mac,
       Err(reason)=>{
         if kind=="join" {if let Some(leave)=l.leave.as_mut(){leave.source=LeaveSource::Conflict;}}
         l.desktop=Default::default();l.mac_desktop=Default::default();l.port_mapping=None;l.client_type=None;l.decoder_envelope=None;
         let mut out=err(reason);
         out["roomJoined"]=json!(true);
         return out;
       }
     }
   }
   match join_data(c.last_http as u64,&b){
    Ok(mut room)=>{
     room["client_type"]=json!(l.client_type.take());
     room["multi_video"]=json!(l.multi_video);
     room["primary_generation"]=json!(l.primary_generation);
     room["decoder_envelope"]=json!(l.decoder_envelope);
     room["preferred_fps"]=json!(l.preferred_fps.take());
     room["cursor_capture"]=json!(cursor_capture);
     room["offer_delay_ms"]=json!(l.offer_delay);
     room["capture_type"]=json!(if l.capture_type==0{1}else{l.capture_type});
     let mut out=l.signal.start(room,&c.id.client_id,&c.id.device_id,now(&v));
     if l.capture_type==PORT_MAPPING&&!l.signal.active(){
      l.port_mapping=None;
      out["error"]=out["signal"]["message"].clone();
     }
     if l.mac_target {
      out["cursorTarget"]=json!("mac");
      out["macPublisher4"]=json!(b["data"]["publisher_platform"]==4);
     }
     out["roomJoined"]=json!(true);out["joinHttp"]=json!(c.last_http);out["joinCode"]=json!(c.last_code);out["joinPassed"]=json!(true);out
    },
    Err(e)=>{
     l.port_mapping=None;l.client_type=None;l.decoder_envelope=None;
     if !accepted {l.leave=None;}
     let mut out=err(e);out["roomJoined"]=json!(accepted);out["joinHttp"]=json!(c.last_http);out["joinCode"]=json!(c.last_code);out["joinReason"]=json!(join_rejection_reason(c.last_http as u64,&b));out
    }
   }
  },
  "session_cancel"=>{let mapping_stopped=l.prepare_session_close();l.client_type=None;l.cursor_capture=None;l.desktop=Default::default();l.mac_desktop=Default::default();l.decoder_envelope=None;
   let generation=std::mem::take(&mut l.room_generation);
   l.peer_config=None;
   let room=l.leave.take();
   if c.pending.as_ref().is_some_and(|(_,k)|["join","assist_join"].contains(&k.as_str())){c.pending=None;}l.assist_fallback=false;l.selected=None;let mut result=l.signal.call(json!({"op":"signal_cancel"}));
   if l.capture_type==PORT_MAPPING||l.mac_target {result["mappingStopped"]=json!(mapping_stopped);}
   if generation!=0 {result["roomJoined"]=json!(true);}
   if let Some(mut room)=room.filter(|r|r.accepted){
    if let Some(request)=room.request(c){result["leaveRequest"]=request;}
    c.devices_refresh_failed=true;
    let assistance=room.source==LeaveSource::Assistance;
    if generation!=0 && v["allowLeaveRetry"]==true && (!assistance || room.participant.is_some()) {
     result["leaveGeneration"]=json!(generation);
     result["assistanceLeave"]=json!(assistance);
     if !assistance {
      // A retry requires a new device-list response, even after a verified first clear.
      if let Some(mut previous)=room.participant.take(){previous.zeroize();}
     }
     l.retry_leave=Some((generation,room));
    }
   }
   result
  },
  "finish_leave"=>{
   if l.joined() || !l.retry_leave.as_ref().is_some_and(|(g,_)|Some(*g)==v["leaveGeneration"].as_u64()){
    return err("stale_room_leave")
   }
   // Issuing a signed POST is not an acknowledgement. Retain the generation
   // until the caller confirms success, but consume each verified route once.
   if v["retry"]==false && v["acknowledged"]==true {
    l.retry_leave=None;
    return json!({"leaveConfirmed":true});
   }
   let (_,room)=l.retry_leave.as_mut().unwrap();
   if v["retry"]!=true || room.participant.is_none(){return json!({"leaveUnconfirmed":true});}
   let Some(request)=room.request(c) else {
    l.retry_leave=None;
    return err("stale_room_leave")
   };
   if let Some(mut used)=room.participant.take(){used.zeroize();}
   json!({"leaveRequest":request})
  },
  "response"=>{
   let devices=c.pending.as_ref().is_some_and(|(id,k)|k=="devices"&&Some(*id)==v["id"].as_u64());
   let incoming=if devices{v["body"].as_str().filter(|s|s.len()<=1048576).and_then(|s|serde_json::from_str::<Value>(s).ok()).and_then(|b|b["data"]["my_binded_devices"].as_array().filter(|a|a.len()<=512).cloned()).unwrap_or_default()}else{Vec::new()};
   let revision=c.refreshes;
   let r=c.call(v);
   if devices && c.refreshes>revision {
    if let Some(leave)=l.leave.as_mut(){leave.observe_participant(c,&incoming);}
    if let Some((_,leave))=l.retry_leave.as_mut(){leave.observe_participant(c,&incoming);}
    // A refresh may update a registration between confirmation and join.
    // Require a new confirmation if its keyboard protocol changes.
    let selected_platform=l.selected.as_ref().and_then(|key|l.targets.iter()
        .find(|d|d["key"]==key.as_str()).map(|d|(crate::devices::mac_desktop(d),harmony_host(d))));
    l.targets=c.devices.iter().filter_map(|row|{
     let dev=incoming.iter().find(|d|crate::devices::key(c,d).as_deref()==row["key"].as_str())?;
     Some(json!({"key":row["key"],"device_id":dev["device_id"],"platform":row["fields"]["platform"],"status":row["fields"]["status"],"os":row["fields"]["os"],"device_type":row["fields"]["device_type"],"type":row["fields"]["type"],"model":row["fields"]["model"],"device_model":row["fields"]["device_model"]}))
    }).collect();
    if !l.selected.as_ref().is_some_and(|key|l.targets.iter().any(|d|d["key"]==key.as_str()
      && selected_platform==Some((crate::devices::mac_desktop(d),harmony_host(d)))
      && desktop_allowed(d,&c.id.device_id,&c.id.previous_mobile_device_id))){l.selected=None;}
    if l.mac_target && !l.mac_tool_room(c){l.mac_desktop=Default::default();}
   } else if devices { l.selected=None; }
   if !c.logged(){l.stop_port_mapping();l.leave=None;l.desktop=Default::default();l.mac_desktop=Default::default();l.targets.clear();l.selected=None;}r
  },
  "logout"=>{l.prepare_session_close();l.retry_leave=None;l.room_generation=0;l.peer_config=None;l.stop_port_mapping();l.leave=None;l.desktop=Default::default();l.mac_desktop=Default::default();l.targets.clear();l.selected=None;c.call(v)},
  _=>c.call(v)
 }
}
pub fn clear_account(slot:u32){
 if let Some(handle)=labs().lock().unwrap().remove(&slot){
  let mut room=handle.lock().unwrap();
  room.prepare_session_close();
  room.signal.call(json!({"op":"signal_cancel"}));
 }
}
pub fn cleanup(){
 #[cfg(target_env = "ohos")] crate::signal_ws::close_all();
 let _=crate::peer::call(json!({"op":"peer_close"}));
 let all=std::mem::take(&mut *labs().lock().unwrap());
 for handle in all.into_values(){handle.lock().unwrap().signal.call(json!({"op":"signal_cancel"}));}
}
// Tests share the production singleton; hold this guard across each complete test scenario.
#[cfg(test)] static TEST_LAB_SCENARIO: Mutex<()> = Mutex::new(());
#[cfg(test)] mod tests {use super::*;
 #[test]
 fn credential_slots_survive_reload_and_independent_logout() {
    let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
    fn import(slot:u32, asset:u32, value:&Value) {
        let bytes=CString::new(value.to_string()).unwrap();
        assert_eq!(unsafe{crate::s3a_import(slot,asset,bytes.as_ptr())},0);
    }
    fn take(p:*mut c_char)->String {
        unsafe {
            let text=CStr::from_ptr(p).to_str().unwrap().to_owned();
            crate::s3a_free(p);
            text
        }
    }
    fn call(slot:u32, value:Value)->Value {
        let command=CString::new(value.to_string()).unwrap();
        let reply=take(unsafe{crate::s3a_call(slot,command.as_ptr())});
        serde_json::from_str(&reply).unwrap()
    }
    // Exercise the same native entry point as both login pages, not just Core::call.
    let boot_pc=json!({"op":"boot","deviceProfile":{"name":"Test PC","deviceType":"2in1"}});
    let saved_id=|slot| serde_json::from_str::<Value>(&take(crate::s3a_export(slot,0))).unwrap();
    for slot in 0..3 {crate::s3a_clear(slot);call(slot,boot_pc.clone());}
    let mut primary=saved_id(0);
    let second_id=saved_id(1);
    for field in ["client_id","system_id","machine_guid"] {
        assert_ne!(primary[field],second_id[field]);
    }
    primary["device_id"]=json!("same-device");
    for slot in 0..3 {import(slot,0,&primary);}
    import(0,1,&json!({"user_id":"a","token":"a-fixture","csrf":"a-fixture"}));
    let before=take(crate::s3a_export(0,1));
    let request=call(1,json!({"op":"begin"}))["request"].clone();
    assert_eq!(request["kind"],"init");
    let body:Value=serde_json::from_str(request["body"].as_str().unwrap()).unwrap();
    for field in ["client_id","system_id","machine_guid"] {assert_ne!(primary[field],body[field]);}
    assert_eq!(request["headers"]["x-param-client-id"],body["client_id"]);
    assert_eq!(request["headers"]["x-param-system-id"],body["system_id"]);
    assert!(request["headers"].get("x-param-device-id").is_none());
    let answer=|request:&Value,device:&str| json!({"op":"response","id":request["id"],"httpStatus":200,
        "body":json!({"code":0,"data":{"device_id":device}}).to_string()});
    let refused=call(1,answer(&request,"same-device"));
    assert_eq!(refused["view"]["state"],"identity_conflict");
    assert!(refused["request"].is_null());
    let staging=saved_id(1);
    assert_eq!(staging["device_id"],"same-device");
    crate::s3a_clear(1);
    import(1,0,&staging);
    assert!(crate::s3a_validate_restore(1,true));
    call(1,boot_pc.clone());
    let retry=call(1,json!({"op":"begin"}))["request"].clone();
    assert_eq!(request["body"],retry["body"]);
    let qr=call(1,answer(&retry,"new-device"));
    assert_eq!(qr["request"]["kind"],"generate");
    assert_eq!(qr["request"]["headers"]["x-param-device-id"],"new-device");
    assert_eq!(qr["request"]["headers"]["x-param-client-id"],body["client_id"]);
    assert!(saved_id(1).get("split_ids").is_none());
    assert_eq!(saved_id(0),primary);
    assert_eq!(take(crate::s3a_export(0,1)),before);
    assert_eq!(call(1,json!({"op":"begin"}))["request"]["kind"],"generate");
    let identity=json!({"client_id":"installation","machine_guid":"machine",
                        "system_id":"system","device_id":"registered"});
    for slot in 0..3 {
        crate::s3a_clear(slot);
        import(slot,0,&identity);
        let account=json!({"user_id":format!("user-{slot}"),"token":format!("fixture-{slot}"),"csrf":"fixture"});
        import(slot,1,&account);
        assert!(crate::s3a_validate_restore(slot,true));
        let saved=take(crate::s3a_export(slot,1));
        crate::s3a_clear(slot);
        import(slot,0,&identity);
        import(slot,1,&serde_json::from_str(&saved).unwrap());
        let boot=call(slot,json!({"op":"boot","accountSlot":2-slot,"deviceProfile":{"deviceType":"phone"}}));
        assert_eq!(boot["view"]["loggedIn"],true);
        assert_eq!(crate::cores().lock().unwrap()[&slot].slot,slot);
    }
    let third=take(crate::s3a_export(2,1));
    let second=take(crate::s3a_export(1,1));
    assert_ne!(third,second);
    assert_ne!(take(crate::s3a_export(0,1)),second);
    call(0,json!({"op":"logout"}));
    assert!(take(crate::s3a_export(0,1)).is_empty());
    assert_eq!(take(crate::s3a_export(1,1)),second);
    assert_eq!(take(crate::s3a_export(2,1)),third);
    assert!(crate::s3a_validate_restore(0,true));
    for slot in 0..3 {crate::s3a_clear(slot);}
 }
 #[test]fn room_leave_is_own_controller_only_one_use_and_independent_of_auth_pending(){let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
  let mut c=Core::default();c.accept_device_profile(&json!({"name":"synthetic","deviceType":"pc"}));c.id.client_id="synthetic/controller".into();c.account.user_id="synthetic-owner".into();c.account.token="synthetic-token".into();
  let handle=lab();let mut l=handle.lock().unwrap();*l=Lab::default();
  l.leave=Some(RoomLeave{source:LeaveSource::Owned,device:"synthetic/device".into(),client:c.id.client_id.clone(),owner:c.account.user_id.clone(),accepted:true,participant:None});drop(l);
  c.pending=Some((88,"devices".into()));
  let ended=dispatch(&mut c,json!({"op":"session_cancel"}));let req=&ended["leaveRequest"];
  assert_eq!(req["url"],format!("{BASE}/api/v1/room/clear/synthetic%2Fdevice/synthetic%2Fcontroller"));
  assert_eq!(req["timeoutMs"],2200);assert!(req["headers"]["X-Param-SIGN"].is_string());assert!(!req.to_string().contains("clear/by_device"));
  assert_eq!(c.pending,Some((88,"devices".into())));
  assert!(dispatch(&mut c,json!({"op":"session_cancel"}))["leaveRequest"].is_null());
  for (accepted,owner,client) in [(false,"synthetic-owner","synthetic/controller"),(true,"another-account","synthetic/controller"),(true,"synthetic-owner","another-controller")]{
   lab().lock().unwrap().leave=Some(RoomLeave{source:LeaveSource::Owned,device:"synthetic-device".into(),client:client.into(),owner:owner.into(),accepted,participant:None});
   assert!(dispatch(&mut c,json!({"op":"session_cancel"}))["leaveRequest"].is_null());
  }
  *lab().lock().unwrap()=Lab::default();
 }
 #[test]
 fn room_leave_resolves_the_cloud_participant_for_only_the_local_registration(){
  let mut c=Core::default();
  c.id.device_id="local-registration".into();
  c.id.client_id="local-installation".into();
  c.account=Account{user_id:"owner".into(),token:"token".into(),csrf:"csrf".into()};
  let mut room=RoomLeave{source:LeaveSource::Owned,device:"remote-target".into(),client:c.id.client_id.clone(),owner:c.account.user_id.clone(),accepted:true,participant:None};
  let other=json!({"device_id":"other-registration","client_id":"other-controller"});
  let same=json!({"device_id":"local-registration","client_id":"current-session-route"});
  room.observe_participant(&c,&[json!({"device_id":"remote-target","participants_info":[other.clone(),same.clone()]})]);
  assert_eq!(room.request(&c).unwrap()["url"],format!("{BASE}/api/v1/room/clear/remote-target/current-session-route"));
  room.observe_participant(&c,&[json!({"device_id":"remote-target","participants_info":[other.clone(),same.clone(),same]})]);
  assert_eq!(room.request(&c).unwrap()["url"],format!("{BASE}/api/v1/room/clear/remote-target/local-installation"));
  room.observe_participant(&c,&[json!({"device_id":"remote-target","participants_info":[other]})]);
  assert_eq!(room.request(&c).unwrap()["participantBinding"],"unobserved");
 }
 #[test]
 fn other_refresh_and_logout_preserve_the_selected_target(){
  let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
  let mut a=Core::default();
  let mut b=Core::default();
  b.secondary=true;b.slot=1;
  for (c,device) in [(&mut a,"one"),(&mut b,"two")] {
   clear_account(c.slot);
   c.accept_device_profile(&json!({"name":"local","deviceType":"pc"}));
   c.id.client_id="same-installation".into();
   c.account.user_id=device.into();
   c.account.token="fixture".into();
   c.pending=Some((1,"devices".into()));
   let row=json!({"device_id":device,"platform":1,"status":"CONNECTED"});
   let body=json!({"code":0,"data":{"my_binded_devices":[row]}}).to_string();
   dispatch(c,json!({"op":"response","id":1,"httpStatus":200,"body":body}));
   let key=crate::devices::key(c,&row).unwrap();
   assert_eq!(dispatch(c,json!({"op":"select_device","deviceKey":key}))["selectionValid"],true);
  }
  let first=a.devices[0]["key"].as_str().unwrap().to_owned();
  assert_eq!(account_lab(0).lock().unwrap().selected.as_ref(),Some(&first));
  dispatch(&mut b,json!({"op":"logout"}));
  assert_eq!(account_lab(0).lock().unwrap().selected.as_ref(),Some(&first));
  assert!(account_lab(1).lock().unwrap().selected.is_none());
  clear_account(0);
 }
 #[test]fn ui1_selection_tracks_identity_across_refresh_and_rejects_retargeting(){let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
  let mut c=Core::default();c.accept_device_profile(&json!({"name":"synthetic","deviceType":"pc"}));c.id.client_id="synthetic-install".into();c.account.token="synthetic-token".into();
  *lab().lock().unwrap()=Lab::default();
  let a=json!({"device_id":"synthetic-a","platform":1,"name":"Same","status":"CONNECTED"});
  let b=json!({"device_id":"synthetic-b","platform":1,"name":"Same","status":"CONNECTED"});
  let load=|c:&mut Core,id:u64,items:Vec<Value>|{c.pending=Some((id,"devices".into()));dispatch(c,json!({"op":"response","id":id,"httpStatus":200,"body":json!({"code":0,"data":{"my_binded_devices":items}}).to_string()}));};
  load(&mut c,1,vec![a.clone(),b.clone()]);let key=crate::devices::key(&c,&a).unwrap();
  assert_eq!(dispatch(&mut c,json!({"op":"select_device","deviceKey":key}))["selectionValid"],true);
  load(&mut c,2,vec![b.clone(),a.clone()]);
  let other=crate::devices::key(&c,&b).unwrap();assert_eq!(dispatch(&mut c,json!({"op":"join","deviceKey":other,"confirmed":true}))["error"],"selection_confirmation_mismatch");
  let join=dispatch(&mut c,json!({"op":"join","deviceKey":key,"confirmed":true}));assert!(join["request"]["url"].as_str().unwrap().ends_with("synthetic-a"));assert_eq!(join["request"]["body"],"{\"force_join\":false}");
  dispatch(&mut c,json!({"op":"session_cancel"}));load(&mut c,3,vec![a.clone(),b.clone()]);dispatch(&mut c,json!({"op":"select_device","deviceKey":key}));load(&mut c,4,vec![b]);
  assert_eq!(dispatch(&mut c,json!({"op":"join","deviceKey":key,"confirmed":true}))["error"],"device_selection_required");
  c.devices_clock=Some(std::time::Instant::now()-crate::devices::FRESH_FOR);assert_eq!(dispatch(&mut c,json!({"op":"select_device","deviceKey":other}))["selectionValid"],true);assert_eq!(dispatch(&mut c,json!({"op":"select_device","deviceKey":key}))["error"],"select_own_online_windows_required");
  assert!(dispatch(&mut c,json!({"op":"select_device","index":1}))["error"].is_string());*lab().lock().unwrap()=Lab::default();
 }
 #[test]fn join_gate_never_forces_and_cancel_rejects_late_room(){let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
  let mut c=Core::default();c.accept_device_profile(&json!({"name":"synthetic","deviceType":"pc"}));c.account=Account{token:"synthetic-token".into(),csrf:"synthetic-csrf".into(),user_id:"synthetic-user".into()};c.devices_clock=Some(std::time::Instant::now());
  {let handle=lab();let mut l=handle.lock().unwrap();*l=Lab::default();l.targets=vec![json!({"key":"a".repeat(64),"device_id":"synthetic/a","platform":1,"status":"CONNECTED"})];l.selected=Some("a".repeat(64));}
  assert!(dispatch(&mut c,json!({"op":"join","deviceKey":"a".repeat(64),"confirmed":false}))["error"].is_string());
  {lab().lock().unwrap().offline=true;}
  assert!(dispatch(&mut c,json!({"op":"join","deviceKey":"a".repeat(64),"confirmed":false}))["error"].is_string());
  let r=dispatch(&mut c,json!({"op":"join","deviceKey":"a".repeat(64),"confirmed":true}));assert_eq!(r["request"]["body"],"{\"force_join\":false}");assert_eq!(r["request"]["method"],"POST");assert!(r["request"]["url"].as_str().unwrap().ends_with("synthetic%2Fa"));let id=r["request"]["id"].clone();
  dispatch(&mut c,json!({"op":"session_cancel"}));assert!(c.pending.is_none());let late=dispatch(&mut c,json!({"op":"join_response","id":id,"httpStatus":200,"body":"{}"}));assert_eq!(late["error"],"stale_join_response");*lab().lock().unwrap()=Lab::default();
 }
 #[test]fn join_force_requires_explicit_takeover_confirmation_and_desktop_role(){let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
  let mut c=Core::default();c.accept_device_profile(&json!({"name":"synthetic","deviceType":"pc"}));c.account=Account{token:"synthetic-token".into(),csrf:"synthetic-csrf".into(),user_id:"synthetic-user".into()};c.devices_clock=Some(std::time::Instant::now());
  let key="a".repeat(64);
  {let handle=lab();let mut l=handle.lock().unwrap();*l=Lab::default();l.targets=vec![json!({"key":key,"device_id":"synthetic/a","platform":1,"status":"CONNECTED"})];l.selected=Some(key.clone());}
  assert_eq!(dispatch(&mut c,json!({"op":"join","deviceKey":key,"confirmed":true,"forceJoin":true}))["error"],"explicit_takeover_confirmation_required");
  for role in ["filesOnly","lockOnly","terminalOnly"]{
   assert_eq!(dispatch(&mut c,json!({"op":"join","deviceKey":key,"confirmed":true,"forceJoin":true,"forceJoinConfirmed":true,role:true}))["error"],"explicit_takeover_confirmation_required");
  }
  let forced=dispatch(&mut c,json!({"op":"join","deviceKey":key,"confirmed":true,"forceJoin":true,"forceJoinConfirmed":true}));
  assert_eq!(forced["request"]["body"],"{\"force_join\":true}");
  dispatch(&mut c,json!({"op":"session_cancel"}));
  lab().lock().unwrap().selected=Some(key.clone());
  let normal=dispatch(&mut c,json!({"op":"join","deviceKey":key,"confirmed":true}));
  assert_eq!(normal["request"]["body"],"{\"force_join\":false}");
  *lab().lock().unwrap()=Lab::default();
 }
  #[test]fn join_response_requires_https_room_and_required_report_fields(){let mut b=json!({"code":0,"msg":"","data":{"token":"synthetic","signaling_list":["wss://synthetic.invalid"],"report_token":"synthetic","report_url":"https://synthetic.invalid"}});assert!(join_data(200,&b).is_ok());assert!(join_data(503,&b).is_err());b["code"]=json!(2002);assert!(join_data(200,&b).is_err());b["code"]=json!(0);b["data"]["signaling_list"]=json!(["ws://unsafe.invalid"]);assert!(join_data(200,&b).is_err());}
  #[test]fn assist_join_errors_respect_transport_failures(){
   for (code,reason) in [(2001,"join_room_device_offline"),(1131,"join_invalid_assistance_credentials")]{
    for (status,expected) in [(200,reason),(400,reason),(429,"join_rate_limited"),(503,"join_service_unavailable")]{
     assert_eq!(join_data(status,&json!({"code":code,"msg":"untrusted"})),Err(expected));
    }
   }
  }
  #[test]fn join_rejection_reason_matches_only_the_bounded_whitelist(){
   let known=["当前客户端版本较低，请更新到最新版后再试","控制端版本较低，请更新到最新版后再试"];
   for msg in known{let b=json!({"code":2007,"msg":msg});assert_eq!(join_rejection_reason(400,&b),Some("controller_version_too_low"));let padded=json!({"code":2007,"msg":format!("  {msg}\n")});assert_eq!(join_rejection_reason(400,&padded),Some("controller_version_too_low"));}
   assert_eq!(join_rejection_reason(400,&json!({"code":2007,"msg":""})),Some("empty_or_missing"));
   assert_eq!(join_rejection_reason(400,&json!({"code":2007})),Some("empty_or_missing"));
   assert_eq!(join_rejection_reason(400,&json!({"code":2007,"msg":"synthetic-server-secret"})),Some("unrecognized"));
   assert_eq!(join_rejection_reason(400,&json!({"code":2007,"msg":"当前客户端版本较低，请更新到最新版后再试 extra"})),Some("unrecognized"));
   assert_eq!(join_rejection_reason(400,&json!({"code":7777,"msg":known[0]})),None);
   assert_eq!(join_rejection_reason(500,&json!({"code":2007,"msg":known[0]})),None);
   assert_eq!(join_rejection_reason(200,&json!({"code":2007,"msg":known[0]})),None);
  }
  #[test]fn join_code_2007_is_distinct_and_never_masks_rate_limit_or_service_failures(){for(status,expected)in[(400,"join_room_rejected_2007"),(200,"join_room_rejected_2007"),(429,"join_rate_limited"),(500,"join_service_unavailable"),(503,"join_service_unavailable")]{let b=json!({"code":2007,"msg":"synthetic","data":{"token":"synthetic-secret"}});assert_eq!(join_data(status,&b),Err(expected));}assert_eq!(join_data(400,&json!({"code":7777})),Err("join_http_rejected"));assert_eq!(join_data(200,&json!({"code":2002})),Err("remote_session_busy"));}

 #[test]fn only_own_online_windows_selection_and_encoded_path(){assert!(allowed(&json!({"device_id":"a","platform":1,"status":"CONNECTED"}),"self",""));for d in [json!({"device_id":"self","platform":1,"status":"CONNECTED"}),json!({"device_id":"a","platform":4,"status":"CONNECTED"}),json!({"device_id":"a","platform":1,"status":"DISCONNECTED"})]{assert!(!allowed(&d,"self",""));}assert!(!allowed(&json!({"device_id":"old","platform":1,"status":"CONNECTED"}),"new","old"));assert_eq!(segment("a/b?c"),"a%2Fb%3Fc");}
 #[test]fn harmony_host_requires_reported_pc_platform_and_os(){
    assert!(harmony_host(&json!({"platform":1,"os":"HarmonyOS"})));
    assert!(harmony_host(&json!({"platform":1,"os":"HarmonyOS 6"})));
    assert!(harmony_host(&json!({"platform":1,"os":"HarmonyOS-7.0.0"})));
    assert!(harmony_host(&json!({"platform":1,"os":"OpenHarmony-7.0.0.130"})));
    assert!(!harmony_host(&json!({"platform":2,"os":"HarmonyOS"})));
    assert!(!harmony_host(&json!({"platform":2,"os":"OpenHarmony-7.0.0.130"})));
    assert!(!harmony_host(&json!({"platform":1,"name":"HarmonyOS"})));
    assert!(!harmony_host(&json!({"platform":1,"os":"Windows 11"})));
 }
 #[test]
 fn windows_cursor_capture_preserves_the_choice_when_an_owned_pc_has_no_os() {
    let windows=json!({"platform":1,"os":" Windows 11 "});
    assert_eq!(windows_cursor_capture(&windows,3,&Value::Null),(Some(false),"windows"));
    assert_eq!(windows_cursor_capture(&windows,3,&json!(true)),(Some(true),"windows"));
    assert_eq!(windows_cursor_capture(&windows,3,&json!("true")),(Some(false),"windows"));
    assert_eq!(windows_cursor_capture(&windows,2,&json!(true)),(Some(false),"windows"));
    assert_eq!(windows_cursor_capture(&windows,2,&Value::Null),(Some(false),"windows"));
    assert_eq!(windows_cursor_capture(&json!({"platform":1,"os":"HarmonyOS 6"}),2,&json!(true)),(Some(false),"harmony_mobile"));
    assert_eq!(windows_cursor_capture(&json!({"platform":1}),2,&Value::Null),(Some(false),"os_missing"));
    for device in [
        json!({"platform":1}),
        json!({"platform":1,"os":"   "}),
        json!({"platform":1,"os":null}),
    ] {
        assert_eq!(windows_cursor_capture(&device,3,&Value::Null),(Some(false),"os_missing"));
        assert_eq!(windows_cursor_capture(&device,3,&json!(false)),(Some(false),"os_missing"));
        assert_eq!(windows_cursor_capture(&device,3,&json!(true)),(Some(true),"os_missing"));
    }
    for (device,why) in [
        (json!({"platform":1,"os":"HarmonyOS 6"}),"os_unrecognized"),
        (json!({"platform":1,"os":"Linux"}),"os_unrecognized"),
        (json!({"platform":2,"os":"Windows 11"}),"unsupported_platform"),
    ] {
        assert_eq!(windows_cursor_capture(&device,3,&json!(true)),(None,why));
    }
 }
}

#[cfg(test)] mod assistance_tests {
 use super::*;
 #[test] fn assistance_confirmation_fallback_and_cancel_are_scoped(){let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
  let mut c=Core::default();c.accept_device_profile(&json!({"name":"synthetic","deviceType":"pc"}));c.account.token="synthetic-token".into();*lab().lock().unwrap()=Lab::default();
  let mut request=json!({"op":"assist_join","connectId":"synthetic-partner","connectCode":"synthetic-code","viewerWidth":1920,"viewerHeight":1080,"viewerRefresh":60});
  assert_eq!(dispatch(&mut c,request.clone())["error"],"explicit_assistance_confirmation_required");request["confirmed"]=json!(true);
  let mut bad=request.clone();bad["legacy"]=json!(true);assert_eq!(dispatch(&mut c,bad.clone())["error"],"assistance_fallback_not_authorized");
  let first=dispatch(&mut c,request.clone());assert!(first["request"]["url"].as_str().unwrap().ends_with("/api/v2/room/join/share/by_code"));assert_eq!(serde_json::from_str::<Value>(first["request"]["body"].as_str().unwrap()).unwrap(),json!({"connect_id":"synthetic-partner","connect_code":"synthetic-code"}));
  assert_eq!(dispatch(&mut c,json!({"op":"join_response","id":first["request"]["id"],"httpStatus":404}))["assistFallback"],true);
  let fallback=dispatch(&mut c,bad);assert!(fallback["request"]["url"].as_str().unwrap().ends_with("/api/v1/room/join/share/by_code"));
  assert_ne!(dispatch(&mut c,json!({"op":"join_response","id":fallback["request"]["id"],"httpStatus":404}))["assistFallback"],true);
  let last=dispatch(&mut c,request);dispatch(&mut c,json!({"op":"session_cancel"}));assert_eq!(dispatch(&mut c,json!({"op":"join_response","id":last["request"]["id"],"httpStatus":200}))["error"],"stale_join_response");*lab().lock().unwrap()=Lab::default();
 }
 #[test] fn assistance_rejects_multi_video_before_join_or_peer_start(){let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
  let mut c=Core::default();c.accept_device_profile(&json!({"name":"synthetic","deviceType":"pc"}));c.id.client_id="synthetic-install".into();c.id.device_id="synthetic-viewer".into();c.account=Account{token:"synthetic-token".into(),csrf:"synthetic-csrf".into(),user_id:"synthetic-user".into()};*lab().lock().unwrap()=Lab::default();
  let mut request=json!({"op":"assist_join","confirmed":true,"connectId":"partner","connectCode":"sample","viewerWidth":1280,"viewerHeight":720,"viewerRefresh":60});request["multiVideo"]=json!(true);request["renderSlot"]=json!(0);request["videoGeneration"]=json!(1);
  let rejected=dispatch(&mut c,request);assert_eq!(rejected["error"],"assistance_multi_video_unsupported");assert!(rejected.get("request").is_none());assert!(c.pending.is_none());assert!(!lab().lock().unwrap().joined());
  let issued=dispatch(&mut c,json!({"op":"assist_join","confirmed":true,"connectId":"partner","connectCode":"sample","viewerWidth":1280,"viewerHeight":720,"viewerRefresh":60}));
  let room=json!({"token":"fixture","signaling_list":["wss://synthetic.invalid"],"report_token":"fixture","report_url":"https://synthetic.invalid","publisher_platform":4,"publisher_device_id":"remote","participants_info":[{"device_id":"other","client_id":"unrelated"},{"device_id":"synthetic-viewer","client_id":"local-route"}]});
  let joined=dispatch(&mut c,json!({"op":"join_response","id":issued["request"]["id"],"httpStatus":200,"body":json!({"code":0,"data":room}).to_string()}));assert_eq!(joined["joinPassed"],true);
  {let handle=lab();let mut l=handle.lock().unwrap();l.peer_config=Some(json!({"synthetic":true}));}
  // Even an accepted room with no usable leave route is still assistance.
  lab().lock().unwrap().leave=None;
  let mut peer=json!({"op":"peer_start","roomGeneration":lab().lock().unwrap().room_generation,"config":json!({"synthetic":true}),"multiVideo":true});
  let denied=dispatch(&mut c,peer.clone());assert_eq!(denied["error"],"assistance_multi_video_unsupported");
  assert_eq!(lab().lock().unwrap().peer_config,Some(json!({"synthetic":true})));peer["multiVideo"]=json!(false);let started=dispatch(&mut c,peer);assert!(started.get("error").is_none(),"{started}");assert!(lab().lock().unwrap().peer_config.is_none());
  *lab().lock().unwrap()=Lab::default();
 }
}

#[cfg(test)] mod repeated_connection_tests {
 use super::*;
 fn refresh(c:&mut Core)->String{
  let dev=json!({"device_id":"synthetic-repeat","platform":1,"name":"Synthetic repeat","status":"CONNECTED"});
  c.pending=Some((9000,"devices".into()));dispatch(c,json!({"op":"response","id":9000,"httpStatus":200,"body":json!({"code":0,"data":{"my_binded_devices":[dev.clone()]}}).to_string()}));crate::devices::key(c,&dev).unwrap()
 }
 fn core()->Core{let mut c=Core::default();c.accept_device_profile(&json!({"name":"synthetic","deviceType":"pc"}));c.id.client_id="synthetic-install".into();c.id.device_id="synthetic-viewer".into();c.account=Account{token:"synthetic-token".into(),csrf:"synthetic-csrf".into(),user_id:"synthetic-user".into()};c}
 fn select(c:&mut Core,key:&str){assert_eq!(dispatch(c,json!({"op":"select_device","deviceKey":key}))["selectionValid"],true);}
 fn join(c:&mut Core,key:&str)->Value{dispatch(c,json!({"op":"join","deviceKey":key,"confirmed":true}))}
 fn assist()->Value{
    json!({"op":"assist_join","confirmed":true,"connectId":"partner","connectCode":"sample",
           "viewerWidth":1280,"viewerHeight":720,"viewerRefresh":60})
 }
 fn reply(c:&mut Core,issued:&Value,platform:Option<Value>)->Value{
    edited_reply(c,issued,platform,|_|{})
 }
 fn edited_reply(c:&mut Core,issued:&Value,platform:Option<Value>,edit:impl FnOnce(&mut Value))->Value{
    let mut room=json!({"signaling_list":["wss://synthetic.invalid"],"publisher_device_id":"remote",
                       "report_url":"https://synthetic.invalid","participants_info":[
                       {"device_id":"other","client_id":"unrelated"},{"device_id":"synthetic-viewer","client_id":"local-route"}]});
    room["token"]=json!("fixture");
    room["report_token"]=json!("fixture");
    if let Some(os)=platform {room["publisher_platform"]=os;}
    edit(&mut room);
    dispatch(c,json!({"op":"join_response","id":issued["request"]["id"],"httpStatus":200,
                       "body":json!({"code":0,"data":room}).to_string()}))
 }
 #[test]
 fn assistance_requires_numeric_supported_publisher_and_leaves_only_our_route(){
    let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
    *lab().lock().unwrap()=Lab::default();
    let mut c=core();
    for platform in [None,Some(Value::Null),Some(json!("4")),Some(json!(4)),Some(json!("1")),Some(json!(99)),Some(json!(2)),Some(json!(1))]{
      let ok=platform==Some(json!(1))||platform==Some(json!(4));
      let issued=dispatch(&mut c,assist());
      let out=reply(&mut c,&issued,platform);
      assert_eq!(out["roomJoined"],true);
      assert_eq!(out["joinPassed"]==true,ok);
      assert_eq!(lab().lock().unwrap().signal.active(),ok);
      if !ok{assert_eq!(out["error"],"publisher_platform_mismatch");}
      assert_eq!(dispatch(&mut c,assist())["error"],"session_already_active");
      let ended=dispatch(&mut c,json!({"op":"session_cancel"}));
      assert_eq!(ended["leaveRequest"]["url"],format!("{BASE}/api/v1/room/clear/remote/local-route"));
    }
    *lab().lock().unwrap()=Lab::default();
 }
 #[test]
 fn assistance_targets_are_opaque_and_scoped_to_the_partner_not_the_invitation(){
    let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
    *lab().lock().unwrap()=Lab::default();
    let mut c=core();
    let mut targets=Vec::new();
    for (id,code) in [("first","one"),("second","one"),("first","two")] {
      let mut req=assist();
      req["connectId"]=json!(id);req["connectCode"]=json!(code);
      let result=dispatch(&mut c,req);
      let key=result["assistanceTarget"].as_str().unwrap();
      assert!(key.starts_with("assistance:")&&!key.contains(id));
      targets.push(key.to_owned());
      dispatch(&mut c,json!({"op":"session_cancel"}));
    }
    assert_eq!(targets[0],targets[2]);
    assert_ne!(targets[0],targets[1]);
    *lab().lock().unwrap()=Lab::default();
 }
 #[test]
 fn assistance_routes_survive_owned_refresh_and_never_guess_missing_bindings(){
    let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
    *lab().lock().unwrap()=Lab::default();
    let mut c=core();
    for publisher in [1,4] {
      for case in ["missing_device","missing_route","blank_route","shared_route","duplicate","valid"] {
        let issued=dispatch(&mut c,assist());
        let out=edited_reply(&mut c,&issued,Some(json!(publisher)),|room|{
          match case {
           "missing_device"=>room["publisher_device_id"]=Value::Null,
           "missing_route"=>room["participants_info"]=json!([]),
           "blank_route"=>room["participants_info"][1]["client_id"]=json!(" "),
           "shared_route"=>room["participants_info"][0]["client_id"]=json!("local-route"),
           "duplicate"=>room["participants_info"]=json!([room["participants_info"][1],room["participants_info"][1]]),
           _=>{}
          }
        });
        assert_eq!(out["roomJoined"],true);
        assert_eq!(out["joinPassed"],true);
        assert_eq!(lab().lock().unwrap().mac_target,publisher==4);
        let room_generation=lab().lock().unwrap().room_generation;
        assert_eq!(dispatch(&mut c,json!({"op":"peer_start","roomGeneration":room_generation,"config":{}}))["error"],"unverified_peer_generation");
        // 自有列表刷新既不能覆盖协助退房路由，也不能把协助会话变成 Mac 自有列表设备。
        refresh(&mut c);
        {
          let guard=lab();let lab_ref=guard.lock().unwrap();
          if case=="missing_device" {
            assert!(lab_ref.leave.is_none());
          } else {
            let leave_ref=lab_ref.leave.as_ref().unwrap();
            assert!(leave_ref.source==LeaveSource::Assistance);
            assert_eq!(leave_ref.device,"remote");
            let expected_participant=if case=="valid"{Some("local-route")}else{None};
            assert_eq!(leave_ref.participant.as_deref(),expected_participant);
          }
          assert_eq!(lab_ref.mac_target,publisher==4);
        }
        let pm=dispatch(&mut c,json!({"op":"port_mapping_start","confirmed":true,"deviceKey":""}));
        assert!(pm["error"].is_string()&&pm["request"].is_null());
        for role in ["filesOnly","catalogOnly","lockOnly","terminalOnly","multiVideo"] {
          let other=json!({"op":"join","deviceKey":"a".repeat(64),"confirmed":true,role:true});
          assert_eq!(dispatch(&mut c,other)["error"],"session_already_active");
        }
        assert_eq!(dispatch(&mut c,json!({"op":"join","deviceKey":"a".repeat(64),"confirmed":true,"forceJoin":true,"forceJoinConfirmed":true}))["error"],"session_already_active");
        let ended=dispatch(&mut c,json!({"op":"session_cancel","allowLeaveRetry":true}));
        assert_eq!(ended["roomJoined"],true);
        if case!="valid"{
          assert!(ended["leaveRequest"].is_null()&&ended["leaveGeneration"].is_null());
          continue;
        }
        assert_eq!(ended["assistanceLeave"],true);
        refresh(&mut c);
        let retry=dispatch(&mut c,json!({"op":"finish_leave","retry":true,"leaveGeneration":ended["leaveGeneration"]}));
        for result in [ended,retry]{
          assert_eq!(result["leaveRequest"]["url"],format!("{BASE}/api/v1/room/clear/remote/local-route"));
          assert_ne!(result["leaveRequest"]["url"],format!("{BASE}/api/v1/room/clear/by_device/remote"));
        }
      }
    }
    *lab().lock().unwrap()=Lab::default();
 }
 #[test]
 fn malformed_conflicting_room_still_requires_a_verified_participant(){
    let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
    *lab().lock().unwrap()=Lab::default();
    let mut c=core();
    let key=refresh(&mut c);select(&mut c,&key);let req=join(&mut c,&key);
    let out=edited_reply(&mut c,&req,Some(json!(4)),|room|{room.as_object_mut().unwrap().remove("report_token");});
    assert_eq!(out["error"],"publisher_platform_mismatch");
    assert_eq!(out["roomJoined"],true);
    refresh(&mut c);
    let ended=dispatch(&mut c,json!({"op":"session_cancel","allowLeaveRetry":true}));
    assert!(ended["leaveRequest"].is_null());
    let finish=json!({"op":"finish_leave","retry":true,"leaveGeneration":ended["leaveGeneration"]});
    assert_eq!(dispatch(&mut c,finish.clone())["leaveUnconfirmed"],true);
    refresh(&mut c);
    assert_eq!(dispatch(&mut c,finish),json!({"leaveUnconfirmed":true}));
    *lab().lock().unwrap()=Lab::default();
 }
 #[test]
 fn peer_requires_the_current_verified_room_and_one_signal_config(){
    let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
    *lab().lock().unwrap()=Lab::default();
    let mut c=core();
    let mut previous=0;
    for _ in 0..2{
      let dev=json!({"device_id":"mac","platform":4,"status":"CONNECTED"});
      c.pending=Some((9900,"devices".into()));
      dispatch(&mut c,json!({"op":"response","id":9900,"httpStatus":200,
        "body":json!({"code":0,"data":{"my_binded_devices":[dev]}}).to_string()}));
      let key=crate::devices::key(&c,&dev).unwrap();
      select(&mut c,&key);
      let req=join(&mut c,&key);
      assert_eq!(reply(&mut c,&req,Some(json!(4)))["joinPassed"],true);
      assert_eq!(dispatch(&mut c,assist())["error"],"session_already_active");
      assert!(lab().lock().unwrap().mac_target);
      assert_eq!(dispatch(&mut c,json!({"op":"peer_start","config":{}}))["error"],"unverified_peer_generation");
      for msg in [r#"0{"sid":"s","pingInterval":4000,"pingTimeout":3000}"#,"40"] {
        dispatch(&mut c,json!({"op":"signal_text","text":msg}));
      }
      let ack=dispatch(&mut c,json!({"op":"signal_text","text":r#"4311["success",{"client_id":"remote","iceServers":[]}]"#}));
      let current=ack["roomGeneration"].as_u64().unwrap();
      assert_ne!(current,previous);
      let mut start=json!({"op":"peer_start","roomGeneration":previous,"config":ack["peerConfig"]});
      assert_eq!(dispatch(&mut c,start.clone())["error"],"unverified_peer_generation");
      start["roomGeneration"]=json!(current);
      let mut forged=start.clone();forged["config"]=json!({});
      assert_eq!(dispatch(&mut c,forged)["error"],"unverified_peer_generation");
      assert_eq!(dispatch(&mut c,start.clone())["hostProtocolOnly"],true);
      assert_eq!(dispatch(&mut c,start)["error"],"unverified_peer_generation");
      assert!(dispatch(&mut c,json!({"op":"session_cancel"}))["leaveRequest"].is_object());
      previous=current;
    }
    *lab().lock().unwrap()=Lab::default();
 }
 #[test]
 fn conflict_before_peer_start_refreshes_and_retries_only_the_bound_participant(){
    let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
    *lab().lock().unwrap()=Lab::default();
    let mut c=core();
    for (ambiguous,delayed) in [(false,false),(true,false),(false,true)] {
     let key=refresh(&mut c);select(&mut c,&key);let req=join(&mut c,&key);
     let conflict=reply(&mut c,&req,Some(json!(4)));
     assert_eq!(conflict["roomJoined"],true);
     assert_eq!(conflict["error"],"publisher_platform_mismatch");
     assert!(!lab().lock().unwrap().signal.active());
     let refresh_route=|c:&mut Core,route:&str,duplicate:bool|{
       let mut participants=vec![json!({"device_id":"other","client_id":"other-route"}),
                                json!({"device_id":"synthetic-viewer","client_id":route})];
       if duplicate{participants.push(participants[1].clone());}
       c.pending=Some((9900,"devices".into()));
       dispatch(c,json!({"op":"response","id":9900,"httpStatus":200,"body":json!({"code":0,
            "data":{"my_binded_devices":[{"device_id":"synthetic-repeat","participants_info":participants}]}}).to_string()}));
     };
     if !delayed {refresh_route(&mut c,"mine",false);}
     let out=dispatch(&mut c,json!({"op":"session_cancel","allowLeaveRetry":true}));
     if delayed {assert!(out["leaveRequest"].is_null());}
     else{assert_eq!(out["leaveRequest"]["url"],format!("{BASE}/api/v1/room/clear/synthetic-repeat/mine"));}
     refresh_route(&mut c,"new-route",ambiguous);
     let finish=json!({"op":"finish_leave","retry":true,"leaveGeneration":out["leaveGeneration"]});
     assert_eq!(dispatch(&mut c,json!({"op":"finish_leave","retry":true,"leaveGeneration":0}))["error"],"stale_room_leave");
     let retry=dispatch(&mut c,finish.clone());
     if ambiguous {assert!(retry["leaveRequest"].is_null());}
     else{assert_eq!(retry["leaveRequest"]["url"],format!("{BASE}/api/v1/room/clear/synthetic-repeat/new-route"));}
     // Missing route or failed POST: a replay cannot reuse the last binding.
     assert_eq!(dispatch(&mut c,finish.clone())["leaveUnconfirmed"],true);
     refresh_route(&mut c,"third-route",false);
     let recovered=dispatch(&mut c,finish.clone());
     assert_eq!(recovered["leaveRequest"]["url"],format!("{BASE}/api/v1/room/clear/synthetic-repeat/third-route"));
     assert_eq!(dispatch(&mut c,finish.clone())["leaveUnconfirmed"],true);
     let mut confirm=json!({"op":"finish_leave","retry":false,"leaveGeneration":out["leaveGeneration"]});
     assert_eq!(dispatch(&mut c,confirm.clone())["leaveUnconfirmed"],true);
     confirm["acknowledged"]=json!(true);
     assert_eq!(dispatch(&mut c,confirm)["leaveConfirmed"],true);
     assert_eq!(dispatch(&mut c,finish)["error"],"stale_room_leave");
    }
    *lab().lock().unwrap()=Lab::default();
 }
 #[test]
 fn mac_desktop_uses_owned_online_single_screen_and_room_platform() {
  let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
  for watch in [true,false] {
   for publisher in [Value::Null,json!(4),json!(1)] {
    *lab().lock().unwrap()=Lab::default();
    let mut c=core();
    let dev=json!({"device_id":"synthetic-mac","platform":4,"status":"CONNECTED"});
    let shared=json!({"device_id":"synthetic-shared","platform":4,"status":"CONNECTED"});
    c.pending=Some((9900,"devices".into()));
    dispatch(&mut c,json!({"op":"response","id":9900,"httpStatus":200,
      "body":json!({"code":0,"data":{"my_binded_devices":[dev],"others_shared_devices":[shared]}}).to_string()}));
    let key=crate::devices::key(&c,&dev).unwrap();
    let other=crate::devices::key(&c,&shared).unwrap();
    assert_ne!(dispatch(&mut c,json!({"op":"select_device","deviceKey":other}))["selectionValid"],true);
    let selection=dispatch(&mut c,json!({"op":"select_device","deviceKey":key}));
    assert_eq!(selection["macTarget"],true);
    assert_eq!(selection["harmonyHost"],false);
    let request=json!({"op":"join","deviceKey":key,"confirmed":true,"watch":watch,"captureWindowsCursor":true});
    for role in ["lockOnly","multiVideo"] {
     let mut tool=request.clone();
     tool[role]=json!(true);
     let expected=if role=="multiVideo"&&!watch{"primary_renderer_required"}else{"mac_desktop_only"};
     assert_eq!(dispatch(&mut c,tool)["error"],expected);
     assert!(c.pending.is_none());
    }
    // Owned Mac filesOnly is an independent data-only room, never watch mode.
    let mut files=request.clone();files["filesOnly"]=json!(true);
    if watch {
     assert_eq!(dispatch(&mut c,files)["error"],"mac_desktop_only");
     assert!(c.pending.is_none());
    } else {
     let issued_files=dispatch(&mut c,files);
     assert!(issued_files["request"].is_object(),"{issued_files}");
     assert_eq!(lab().lock().unwrap().capture_type,5);
     assert!(!lab().lock().unwrap().mac_watch);
     assert!(!lab().lock().unwrap().assistance);
     dispatch(&mut c,json!({"op":"session_cancel"}));
     assert_eq!(dispatch(&mut c,json!({"op":"select_device","deviceKey":key}))["selectionValid"],true);
    }
    for role in ["terminalOnly","portMapping","catalogOnly"] {
     let mut tool=request.clone();
     tool[role]=if role=="portMapping"{json!({})}else{json!(true)};
     if watch {
      assert_eq!(dispatch(&mut c,tool)["error"],"mac_desktop_only");
      assert!(c.pending.is_none());
     } else {
      if role=="portMapping" {
       let port={let listener=std::net::TcpListener::bind(("127.0.0.1",0)).unwrap();listener.local_addr().unwrap().port()};
       tool["portMapping"]=json!({"localPort":port});
      }
      let accepted=dispatch(&mut c,tool);
      assert!(accepted["request"].is_object(),"{role}: {accepted}");
      assert_eq!(lab().lock().unwrap().capture_type,if role=="portMapping"{PORT_MAPPING}else if role=="catalogOnly"{7}else{8});
      dispatch(&mut c,json!({"op":"session_cancel"}));
      assert_eq!(dispatch(&mut c,json!({"op":"select_device","deviceKey":key}))["selectionValid"],true);
     }
    }
    let issued=dispatch(&mut c,request);
    assert_eq!(issued["cursorTarget"],"mac");
    assert_eq!(lab().lock().unwrap().client_type,Some(3));
    assert_eq!(lab().lock().unwrap().mac_watch,watch);
    assert_eq!(lab().lock().unwrap().cursor_capture,None);
    let response=json!({"code":0,"data":{"publisher_platform":publisher,"token":"synthetic",
      "signaling_list":["wss://synthetic.invalid"],"report_token":"","report_url":""}});
    let joined=dispatch(&mut c,json!({"op":"join_response","id":issued["request"]["id"],
      "httpStatus":200,"body":response.to_string()}));
    if publisher==1 {
     assert_eq!(joined["error"],"publisher_platform_mismatch");
     assert!(!lab().lock().unwrap().signal.active());
    } else {
     assert_eq!(joined["joinPassed"],true);
     assert_eq!(joined["cursorTarget"],"mac");
     assert_eq!(joined["macPublisher4"],publisher==4);
     assert!(lab().lock().unwrap().signal.active());
    }
    assert!(unlock_context_for(&c,1).is_none()&&unlock_context_for(&c,4).is_none());
    assert_eq!(dispatch(&mut c,json!({"op":"privacy_wallpaper_request","deviceKey":key}))["error"],"owned_desktop_required");
    let start=dispatch(&mut c,json!({"op":"port_mapping_start","confirmed":true,"deviceKey":key}));
    assert_eq!(start["error"],if !watch&&publisher!=1{"invalid_port_mapping_options"}else{"port_mapping_desktop_required"});
    let cancelled=dispatch(&mut c,json!({"op":"session_cancel","allowLeaveRetry":true}));
    if publisher==1 {
     assert!(cancelled["leaveRequest"].is_null());
     assert!(cancelled["leaveGeneration"].is_number());
    }else{assert!(cancelled["leaveRequest"].is_object());}
   }
  }
  *lab().lock().unwrap()=Lab::default();
 }

 #[test]
 fn mac_files_only_uses_owned_platform4_room_and_blocks_watch_assist_and_desktop_tools() {
  let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
  *lab().lock().unwrap()=Lab::default();
  let mut c=core();
  let dev=json!({"device_id":"synthetic-mac-files","platform":4,"status":"CONNECTED"});
  c.pending=Some((9900,"devices".into()));
  dispatch(&mut c,json!({"op":"response","id":9900,"httpStatus":200,
    "body":json!({"code":0,"data":{"my_binded_devices":[dev]}}).to_string()}));
  let key=crate::devices::key(&c,&dev).unwrap();
  let selected=dispatch(&mut c,json!({"op":"select_device","deviceKey":key}));
  assert_eq!(selected["macTarget"],true);
  assert_eq!(selected["macTools"],true);
  let join_files=|watch:bool|json!({"op":"join","deviceKey":key,"confirmed":true,"watch":watch,
    "filesOnly":true,"viewerWidth":0,"viewerHeight":0,"viewerRefresh":0});
  // Watch mode never gains an independent filesOnly room.
  assert_eq!(dispatch(&mut c,join_files(true))["error"],"mac_desktop_only");
  assert!(c.pending.is_none());
  // Assistance-by-code never accepts filesOnly either.
  let assist=json!({"op":"assist_join","confirmed":true,"connectId":"partner","connectCode":"sample",
    "filesOnly":true,"viewerWidth":1280,"viewerHeight":720,"viewerRefresh":60});
  assert_eq!(dispatch(&mut c,assist)["error"],"assistance_file_transfer_forbidden");
  assert!(c.pending.is_none());
  // A Mac identified only by OS text (no platform=4) stays excluded from owned filesOnly.
  let other=json!({"device_id":"synthetic-macos-text","os":"macOS","status":"CONNECTED"});
  c.pending=Some((9901,"devices".into()));
  dispatch(&mut c,json!({"op":"response","id":9901,"httpStatus":200,
    "body":json!({"code":0,"data":{"my_binded_devices":[dev,other]}}).to_string()}));
  let other_key=crate::devices::key(&c,&other).unwrap();
  assert_eq!(dispatch(&mut c,json!({"op":"select_device","deviceKey":other_key}))["selectionValid"],true);
  assert_eq!(dispatch(&mut c,json!({"op":"join","deviceKey":other_key,"confirmed":true,"filesOnly":true}))["error"],"mac_desktop_only");
  assert!(c.pending.is_none());
  assert_eq!(dispatch(&mut c,json!({"op":"select_device","deviceKey":key}))["selectionValid"],true);
  // Owned online platform=4 joins a data-only room with NO viewer/desktop setup.
  let issued=dispatch(&mut c,join_files(false));
  assert!(issued["request"].is_object(),"{issued}");
  assert_eq!(lab().lock().unwrap().capture_type,5);
  assert!(!lab().lock().unwrap().mac_watch);
  assert!(!lab().lock().unwrap().assistance);
  assert!(!lab().lock().unwrap().mac_tool_room(&c));
  let room=json!({"code":0,"data":{"publisher_platform":4,"token":"fixture",
    "signaling_list":["wss://synthetic.invalid"],"report_token":"fixture","report_url":"https://synthetic.invalid"}});
  let joined=dispatch(&mut c,json!({"op":"join_response","id":issued["request"]["id"],"httpStatus":200,"body":room.to_string()}));
  assert_eq!(joined["joinPassed"],true);
  assert_eq!(joined["cursorTarget"],"mac");
  let generation={let l=lab();let l=l.lock().unwrap();assert!(l.mac_tool_room(&c));assert_eq!(l.capture_type,5);assert!(!l.mac_desktop.enrolled());l.room_generation};
  // peer_start accepts only the matching filesOnly role of this owned room.
  {let handle=lab();let mut l=handle.lock().unwrap();l.peer_config=Some(json!({"synthetic":true}));}
  let mut start=json!({"op":"peer_start","roomGeneration":generation,"config":{"synthetic":true},"filesOnly":true});
  let desktop_start=dispatch(&mut c,start.clone());
  assert!(desktop_start.get("error").is_none(),"{desktop_start}");
  // The peer config is consumed once; re-arm for negative role assertions.
  {let handle=lab();let mut l=handle.lock().unwrap();l.peer_config=Some(json!({"synthetic":true}));}
  start["filesOnly"]=json!(false);
  assert_eq!(dispatch(&mut c,start)["error"],"mac_desktop_only");
  {let handle=lab();let mut l=handle.lock().unwrap();l.mac_watch=true;l.peer_config=Some(json!({"synthetic":true}));}
  let watch_start=json!({"op":"peer_start","roomGeneration":generation,"config":{"synthetic":true},"filesOnly":true});
  assert_eq!(dispatch(&mut c,watch_start)["error"],"mac_desktop_only");
  {let handle=lab();let mut l=handle.lock().unwrap();l.mac_watch=false;}
  // Only peer_files_* reach the peer; terminal stays closed for the filesOnly capture type.
  for source in ["paste","copy","drop"]{
   let request=json!({"op":"peer_files_prepare","roomGeneration":generation,"event":{"desktopSource":source,"op":"list"}});
   assert_eq!(dispatch(&mut c,request)["error"],"mac_desktop_only");
  }
  for op in ["peer_files_prepare","peer_files_status","peer_files_read"] {
   assert_eq!(dispatch(&mut c,json!({"op":op,"roomGeneration":generation+1,"toolRoom":generation}))["error"],"mac_desktop_only");
   let result=dispatch(&mut c,json!({"op":op,"toolRoom":0,"roomGeneration":generation}));
   assert!(result.get("error").is_none(),"{op}: {result}");
  }
  let terminal=dispatch(&mut c,json!({"op":"peer_terminal","toolRoom":generation,"event":{"action":"open"}}));
  assert_eq!(terminal["error"],"mac_desktop_only");
  for op in ["peer_input","peer_input_batch","peer_touch","peer_catalog","peer_multi","peer_advanced",
      "peer_setting","peer_microphone","peer_clipboard","peer_port_mapping_attach","peer_video_request","peer_metrics"] {
   let command=json!({"op":op,"roomGeneration":generation,"toolRoom":generation,"event":{"confirmed":true,"action":"super_screen","kind":"shutdown"}});
   assert_eq!(dispatch(&mut c,command)["error"],"mac_desktop_only","{op}");
  }
  for action in ["list","select","upload_ticket","check_upload","bind_custom"] {
   let command=json!({"op":"privacy_wallpaper_request","deviceKey":key,"action":action,"roomGeneration":generation});
   assert_eq!(dispatch(&mut c,command)["error"],"owned_desktop_required","{action}");
  }
  assert_eq!(dispatch(&mut c,json!({"op":"port_mapping_start","confirmed":true,"deviceKey":key}))["error"],"port_mapping_desktop_required");
  // Cancellation clears the room and late file calls cannot reuse it.
  let cancelled=dispatch(&mut c,json!({"op":"session_cancel"}));
  assert!(cancelled["leaveRequest"].is_object());
  assert_eq!(dispatch(&mut c,json!({"op":"peer_files_status"}))["error"],"mac_desktop_only");
  *lab().lock().unwrap()=Lab::default();
 }

 #[test]
 fn windows_desktop_files_require_accepted_live_owner_and_non_harmony_host() {
  let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
  *lab().lock().unwrap()=Lab::default();
  let mut c=core();
  let key=refresh(&mut c);
  select(&mut c,&key);
  let issued=join(&mut c,&key);
  assert_eq!(reply(&mut c,&issued,Some(json!(1)))["joinPassed"],true);
  let generation=lab().lock().unwrap().room_generation;
  assert!(lab().lock().unwrap().desktop_file_room(&c));
  assert!(!lab().lock().unwrap().mac_tool_room(&c));
  for source in ["copy","paste","drop"] {
   let mut event=json!({"op":"peer_files_prepare","roomGeneration":generation,
     "event":{"desktopSource":source,"op":"list"}});
   assert_ne!(dispatch(&mut c,event.clone())["error"],"mac_desktop_only");
   event["roomGeneration"]=json!(generation+1);
   assert_eq!(dispatch(&mut c,event.clone())["error"],"mac_desktop_only");
   event["roomGeneration"]=json!(generation);
   for mode in ["watch","assist","file","harmony","owner"] {
    {let h=lab();let mut l=h.lock().unwrap();
     l.clipboard_watch=mode=="watch";l.assistance=mode=="assist";l.capture_type=if mode=="file"{5}else{1};
     for dev in &mut l.targets{dev["os"]=json!(if mode=="harmony"{"HarmonyOS"}else{"Windows"});}
     l.leave.as_mut().unwrap().owner=if mode=="owner"{"other".into()}else{c.account.user_id.clone()};}
    assert_eq!(dispatch(&mut c,event.clone())["error"],"mac_desktop_only");
   }
   lab().lock().unwrap().leave.as_mut().unwrap().owner=c.account.user_id.clone();
  }
  *lab().lock().unwrap()=Lab::default();
 }

 #[test]
 fn windows_files_only_keeps_watch_flag_and_ct5_after_mac_files_only_changes() {
  let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
  *lab().lock().unwrap()=Lab::default();
  let mut c=core();
  let key=refresh(&mut c);
  select(&mut c,&key);
  let issued=dispatch(&mut c,json!({"op":"join","deviceKey":key,"confirmed":true,"watch":true,"filesOnly":true}));
  assert!(issued["request"].is_object(),"{issued}");
  assert_eq!(lab().lock().unwrap().capture_type,5);
  assert!(lab().lock().unwrap().mac_target==false);
  assert_eq!(issued.get("cursorTarget"),None);
  let room=json!({"code":0,"data":{"token":"fixture","signaling_list":["wss://synthetic.invalid"],
    "report_token":"fixture","report_url":"https://synthetic.invalid"}});
  let joined=dispatch(&mut c,json!({"op":"join_response","id":issued["request"]["id"],"httpStatus":200,"body":room.to_string()}));
  assert_eq!(joined["joinPassed"],true);
  let generation=lab().lock().unwrap().room_generation;
  {let handle=lab();let mut l=handle.lock().unwrap();l.peer_config=Some(json!({"synthetic":true}));}
  let started=dispatch(&mut c,json!({"op":"peer_start","roomGeneration":generation,"config":{"synthetic":true},"filesOnly":true}));
  assert!(started.get("error").is_none(),"{started}");
  assert!(dispatch(&mut c,json!({"op":"peer_files_status"})).get("error").is_none());
  dispatch(&mut c,json!({"op":"session_cancel"}));
  *lab().lock().unwrap()=Lab::default();
 }

 #[test]
 fn mac_force_join_never_implicit_and_keeps_2002_single_screen_boundaries() {
  let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
  *lab().lock().unwrap()=Lab::default();
  let mut c=core();
  let dev=json!({"device_id":"synthetic-mac","platform":4,"status":"CONNECTED","participants_info":[{"client_id":"controller","device_id":"controller-device","user_join_type":1}]});
  c.pending=Some((9900,"devices".into()));
  dispatch(&mut c,json!({"op":"response","id":9900,"httpStatus":200,
    "body":json!({"code":0,"data":{"my_binded_devices":[dev]}}).to_string()}));
  let key=crate::devices::key(&c,&dev).unwrap();
  select(&mut c,&key);
  // Missing forceJoinConfirmed never issues a force_join request for Mac.
  assert_eq!(dispatch(&mut c,json!({"op":"join","deviceKey":key,"confirmed":true,"forceJoin":true}))["error"],
    "explicit_takeover_confirmation_required");
  assert!(c.pending.is_none());
  for role in ["filesOnly","catalogOnly","lockOnly","terminalOnly"] {
   let tool=json!({"op":"join","deviceKey":key,"confirmed":true,"forceJoin":true,"forceJoinConfirmed":true,role:true});
   assert_eq!(dispatch(&mut c,tool)["error"],"explicit_takeover_confirmation_required");
   assert!(c.pending.is_none());
  }
  let multi=json!({"op":"join","deviceKey":key,"confirmed":true,"forceJoin":true,"forceJoinConfirmed":true,"multiVideo":true});
  assert_eq!(dispatch(&mut c,multi)["error"],"mac_desktop_only");
  assert!(c.pending.is_none());
  // A normal Mac join always sends force_join:false and 2002 never escalates it.
  let normal=join(&mut c,&key);
  assert_eq!(normal["request"]["body"],"{\"force_join\":false}");
  let busy=dispatch(&mut c,json!({"op":"join_response","id":normal["request"]["id"],"httpStatus":200,
    "body":json!({"code":2002}).to_string()}));
  assert_eq!(busy["joinCode"],2002);
  assert!(!busy["joinPassed"].as_bool().unwrap_or(false));
  dispatch(&mut c,json!({"op":"session_cancel"}));
  select(&mut c,&key);
  let retry=join(&mut c,&key);
  assert_eq!(retry["request"]["body"],"{\"force_join\":false}");
  dispatch(&mut c,json!({"op":"session_cancel"}));
  // Missing or stale confirmations must not displace a new participant.
  let request=json!({"op":"join","deviceKey":key,"confirmed":true,"forceJoin":true,"forceJoinConfirmed":true});
  for stale in [Value::Null,json!("old")] {
   dispatch(&mut c,json!({"op":"select_device","deviceKey":key,"participantToken":stale}));
   assert_eq!(dispatch(&mut c,request.clone())["error"],"control_session_changed");assert!(c.pending.is_none());
  }
  let token=crate::devices::participant_token(&c,&dev).unwrap();
  dispatch(&mut c,json!({"op":"select_device","deviceKey":key,"participantToken":token}));
  let forced=dispatch(&mut c,json!({"op":"join","deviceKey":key,"confirmed":true,"forceJoin":true,"forceJoinConfirmed":true}));
  assert_eq!(forced["request"]["body"],"{\"force_join\":true}");
  assert_eq!(forced["cursorTarget"],"mac");
  let room=json!({"code":0,"data":{"publisher_platform":4,"token":"fixture",
    "signaling_list":["wss://synthetic.invalid"],"report_token":"fixture","report_url":"https://synthetic.invalid",
    "participants_info":[{"device_id":"synthetic-viewer","client_id":"local-route"}]}});
  let joined=dispatch(&mut c,json!({"op":"join_response","id":forced["request"]["id"],"httpStatus":200,"body":room.to_string()}));
  assert_eq!(joined["joinPassed"],true);
  assert!(lab().lock().unwrap().mac_target);
  assert_eq!(joined["cursorTarget"],"mac");
  assert_eq!(dispatch(&mut c,json!({"op":"join","deviceKey":key,"confirmed":true,"forceJoin":true,"forceJoinConfirmed":true}))["error"],"session_already_active");
  let ended=dispatch(&mut c,json!({"op":"session_cancel","allowLeaveRetry":true}));
  assert_eq!(ended["assistanceLeave"],json!(false));
  // Owned Mac uses its own installation route when unobserved by my_binded_devices.
  assert_eq!(ended["leaveRequest"]["url"],format!("{BASE}/api/v1/room/clear/synthetic-mac/synthetic-install"));
  // After leaving, a subsequent normal join is still non-force.
  select(&mut c,&key);
  assert_eq!(join(&mut c,&key)["request"]["body"],"{\"force_join\":false}");
  dispatch(&mut c,json!({"op":"session_cancel"}));
  *lab().lock().unwrap()=Lab::default();
 }

 #[test]
 fn refresh_cannot_retarget_a_confirmed_keyboard_protocol() {
  let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
  *lab().lock().unwrap()=Lab::default();
  let mut c=core();
  let key=refresh(&mut c);
  select(&mut c,&key);
  let dev=json!({"device_id":"synthetic-repeat","platform":4,"status":"CONNECTED"});
  c.pending=Some((9901,"devices".into()));
  dispatch(&mut c,json!({"op":"response","id":9901,"httpStatus":200,
     "body":json!({"code":0,"data":{"my_binded_devices":[dev]}}).to_string()}));
  assert_eq!(join(&mut c,&key)["error"],"device_selection_required");
  select(&mut c,&key);
  refresh(&mut c);
  assert_eq!(join(&mut c,&key)["error"],"device_selection_required");
  select(&mut c,&key);
  let changed=json!({"device_id":"synthetic-repeat","platform":1,"os":"HarmonyOS","status":"CONNECTED"});
  c.pending=Some((9902,"devices".into()));
  dispatch(&mut c,json!({"op":"response","id":9902,"httpStatus":200,
     "body":json!({"code":0,"data":{"my_binded_devices":[changed]}}).to_string()}));
  assert_eq!(join(&mut c,&key)["error"],"device_selection_required");
  *lab().lock().unwrap()=Lab::default();
 }

 #[test]
 fn mac_selection_and_active_tool_guards_are_fail_closed() {
  let dev=json!({"device_id":"mac","platform":4,"status":"CONNECTED"});
  assert!(desktop_allowed(&dev,"self","old"));
  assert!(!allowed(&dev,"self","old"));
  assert!(!desktop_allowed(&dev,"mac","old"));
  assert!(!desktop_allowed(&dev,"self","mac"));
  let mut offline=dev.clone();
  offline["status"]=json!("DISCONNECTED");
  assert!(!desktop_allowed(&offline,"self","old"));
  assert_eq!(room_mac(false,&json!(1),false),Ok(false));
  assert_eq!(room_mac(false,&Value::Null,false),Ok(false));
  assert!(room_mac(false,&json!(4),false).is_err());
  assert_eq!(room_mac(false,&json!(4),true),Ok(true));
  for invalid in [json!("4"),json!(true),json!(2),json!(99)] {
   assert!(room_mac(true,&invalid,false).is_err());
   assert!(room_mac(false,&invalid,true).is_err());
  }
  assert!(room_mac(true,&Value::Null,false).is_ok()); // 自有设备缺 publisher_platform 沿用已选设备
  assert!(room_mac(true,&Value::Null,true).is_err());
  for op in ["peer_microphone","peer_unknown"] {
   assert!(!mac_operation(&json!({"op":op}),false));
  }
  for op in ["peer_terminal","peer_port_mapping_attach","peer_port_mapping_stop"] {
   assert!(mac_operation(&json!({"op":op}),false),"desktop {op}");
   for role in [MacRole::Watch,MacRole::Assist] {
    assert!(!mac_operation_role(&json!({"op":op}),role),"role {op}");
   }
  }
  for op in ["peer_files_prepare","peer_files_status","peer_files_read"] {
   assert!(mac_operation(&json!({"op":op}),false),"{op}");
   for role in [MacRole::Watch,MacRole::Assist] {
    assert!(!mac_operation_role(&json!({"op":op}),role),"{op} role {role:?}");
   }
  }
  assert_eq!(mac_role(false,true),MacRole::Assist);
  assert_eq!(mac_role(true,true),MacRole::Assist);
  for kind in ["resolution","quality","chroma","unlock"] {
   assert!(!mac_operation(&json!({"op":"peer_setting","event":{"kind":kind}}),false),"{kind}");
  }
  assert!(mac_operation(&json!({"op":"peer_setting","event":{"kind":"privacy","value":2}}),false));
  assert!(mac_operation(&json!({"op":"peer_setting","event":{"kind":"privacy","value":1}}),false));
  assert!(!mac_operation(&json!({"op":"peer_setting","event":{"kind":"privacy","value":3}}),false));
  assert!(!mac_operation(&json!({"op":"peer_setting","event":{"kind":"privacy"}}),false));
  for kind in ["auto_lock","lock_now","reboot","shutdown","host_mute","fps"] {
   assert!(mac_operation(&json!({"op":"peer_setting","event":{"kind":kind}}),false),"kind {kind}");
   for role in [MacRole::Watch,MacRole::Assist] {
    assert!(!mac_operation_role(&json!({"op":"peer_setting","event":{"kind":kind}}),role),"role lock {kind}");
   }
  }
  for role in [MacRole::Watch,MacRole::Assist] {
   assert_eq!(mac_operation_role(&json!({"op":"peer_setting","event":{"kind":"privacy","value":2}}),role),role==MacRole::Watch);
   assert!(mac_operation_role(&json!({"op":"peer_setting","event":{"kind":"watch"}}),role));
  }
  for watch in [false,true] {
   let role=mac_role(watch,true);
   for action in ["status","switch_screen","set_display_mode","super_screen","create_virtual_screen","delete_virtual_screen"] {
    assert_eq!(mac_operation_role(&json!({"op":"peer_advanced","event":{"action":action}}),role),action=="status");
   }
   for op in ["peer_input","peer_input_batch","peer_release_all","peer_video_request","peer_poll","peer_metrics"] {
    assert!(mac_operation_role(&json!({"op":op}),role));
   }
   for op in ["peer_files_prepare","peer_files_status","peer_files_read","peer_terminal","peer_port_mapping_attach","peer_multi","peer_catalog"] {
    assert!(!mac_operation_role(&json!({"op":op}),role));
   }
  }
  let watch_assist=mac_role(true,true);
  assert!(!mac_operation_role(&json!({"op":"peer_clipboard","event":{"action":"send"}}),watch_assist));
  assert!(!mac_operation_role(&json!({"op":"peer_setting","event":{"kind":"lock_now"}}),watch_assist));
  for req in [
   json!({"op":"peer_advanced","event":{"action":"super_screen"}}),
   json!({"op":"peer_advanced","event":{"action":"set_display_mode","dpiScale":125}}),
   json!({"op":"peer_multi","event":{"action":"open","screenId":4}}),
   json!({"op":"peer_multi","event":{"action":"claim"}}),
   json!({"op":"peer_catalog","event":{"action":"scan"}}),
   json!({"op":"peer_catalog","event":{"action":"launch"}}),
  ] {
   assert!(mac_operation_role(&req,MacRole::Desktop));
   for role in [MacRole::Watch,MacRole::Assist]{assert!(!mac_operation_role(&req,role));}
  }
  for action in ["status","switch_screen","set_display_mode"] {
   assert!(mac_operation(&json!({"op":"peer_advanced","event":{"action":action}}),false));
  }
  for action in ["create_virtual_screen","delete_virtual_screen"] {
   assert!(mac_operation(&json!({"op":"peer_advanced","event":{"action":action}}),false),"desktop {action}");
   for role in [MacRole::Watch,MacRole::Assist] {
    assert!(!mac_operation_role(&json!({"op":"peer_advanced","event":{"action":action}}),role),"{action} role {role:?}");
   }
  }
  for op in ["peer_input","peer_input_batch","peer_release_all","peer_clipboard","peer_close"] {
   assert!(mac_operation(&json!({"op":op}),false));
  }
  for action in ["send","listen","peek","applied","fallback"] {
    assert!(!mac_operation_role(&json!({"op":"peer_clipboard","event":{"action":action}}),MacRole::Assist));
    assert!(!mac_operation(&json!({"op":"peer_clipboard","event":{"action":action}}),true));
  }
  assert!(mac_operation(&json!({"op":"peer_clipboard","event":{"action":"disable"}}),true));
  assert!(mac_operation(&json!({"op":"peer_setting","event":{"kind":"watch"}}),false));
 }

 #[test]
 fn standalone_mapping_binds_before_join_and_clears_only_its_own_room_on_cancel() {
  use std::net::{Ipv4Addr, TcpListener};
  let _scenario = TEST_LAB_SCENARIO.lock().unwrap_or_else(|e| e.into_inner());
  *lab().lock().unwrap() = Lab::default();
  let mut c = core();
  let key = refresh(&mut c);
  select(&mut c, &key);
  let occupied = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
  let addr = occupied.local_addr().unwrap();
  let request = json!({
   "op":"join","deviceKey":key,"confirmed":true,"viewerWidth":0,
   "portMapping":{"localPort":addr.port()}
  });
  let blocked = dispatch(&mut c, request.clone());
  assert!(blocked["error"].as_str().unwrap().starts_with(&format!("bind {addr}: ")));
  assert!(blocked["osError"].is_number());
  assert!(c.pending.is_none());
  drop(occupied);

  let mut conflicting = request.clone();
  conflicting["filesOnly"] = json!(true);
  assert_eq!(dispatch(&mut c, conflicting)["error"], "conflicting_session_roles");
  let issued = dispatch(&mut c, request);
  assert!(issued["request"].is_object());
  assert_eq!(lab().lock().unwrap().capture_type, PORT_MAPPING);
  assert!(TcpListener::bind(addr).is_err());
  let accepted = dispatch(&mut c,json!({"op":"join_response","id":issued["request"]["id"],"httpStatus":200,
   "body":json!({"code":0,"data":{"token":"synthetic-room","signaling_list":["wss://synthetic.invalid"],
     "report_token":"synthetic","report_url":"https://synthetic.invalid"}}).to_string()}));
  assert_eq!(accepted["joinPassed"],true);
  // The listener closes before the list request. The accepted room survives
  // for the scoped clear, but a late attach cannot revive its stopped rules.
  let stopped=dispatch(&mut c,json!({"op":"port_mapping_stop"}));
  assert_eq!(stopped,json!({"stopped":true,"remaining":0}));
  assert!(TcpListener::bind(addr).is_ok());
  assert!(lab().lock().unwrap().signal.active());
  let late=dispatch(&mut c,json!({"op":"port_mapping_start","confirmed":true,"deviceKey":key,
     "portMapping":{"localPort":addr.port()}}));
  assert_eq!(late["error"],"port_mapping_desktop_required");
  let dev=json!({"device_id":"synthetic-repeat","platform":1,"name":"Synthetic repeat","status":"CONNECTED",
   "participants_info":[{"device_id":"other-viewer","client_id":"other-session"},
     {"device_id":"synthetic-viewer","client_id":"mapping/session"}]});
  c.pending=Some((9001,"devices".into()));
  dispatch(&mut c,json!({"op":"response","id":9001,"httpStatus":200,
   "body":json!({"code":0,"data":{"my_binded_devices":[dev]}}).to_string()}));
  let ended = dispatch(&mut c, json!({"op":"session_cancel"}));
  assert_eq!(ended["leaveRequest"]["url"],format!("{BASE}/api/v1/room/clear/synthetic-repeat/mapping%2Fsession"));
  assert_eq!(ended["leaveRequest"]["participantBinding"],"registered_device");
  assert_eq!(ended["actions"][0]["text"], "41");
  assert!(TcpListener::bind(addr).is_ok());
  assert!(c.pending.is_none());
  assert!(dispatch(&mut c, json!({"op":"session_cancel"}))["leaveRequest"].is_null());
  *lab().lock().unwrap() = Lab::default();
 }
  #[test]
  fn mac_tools_bind_platform_owner_and_live_desktop() {
   let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
   for platform in [Value::Null,json!(4)]{
    *lab().lock().unwrap()=Lab::default();
    let mut c=core();
    let mut dev=json!({"device_id":"mac-scope","status":"CONNECTED","os":"macOS"});
    if !platform.is_null(){dev["platform"]=platform.clone();}
    c.pending=Some((1234,"devices".into()));
    dispatch(&mut c,json!({"op":"response","id":1234,"httpStatus":200,
      "body":json!({"code":0,"data":{"my_binded_devices":[dev]}}).to_string()}));
    let key=crate::devices::key(&c,&dev).unwrap();
    let selected=dispatch(&mut c,json!({"op":"select_device","deviceKey":key}));
    assert_eq!(selected["macTarget"],true);assert_eq!(selected["macTools"],platform==4);
    assert_eq!(dispatch(&mut c,json!({"op":"join","confirmed":true,"deviceKey":key,"terminalOnly":true,"watch":"false"}))["error"],"invalid_watch");
    if platform.is_null(){
     for role in ["portMapping","terminalOnly","catalogOnly","multiVideo"]{
      let mut request=json!({"op":"join","confirmed":true,"deviceKey":key,"watch":false});
      request[role]=if role=="portMapping"{json!({})}else{json!(true)};
      assert_eq!(dispatch(&mut c,request)["error"],"mac_desktop_only");
     }
    }
    let issued=dispatch(&mut c,json!({"op":"join","confirmed":true,"deviceKey":key,"watch":false}));
    let room=json!({"publisher_platform":4,"token":"fixture","signaling_list":["wss://synthetic.invalid"],"report_token":"","report_url":""});
    let joined=dispatch(&mut c,json!({"op":"join_response","id":issued["request"]["id"],"httpStatus":200,
     "body":json!({"code":0,"data":room}).to_string()}));
    assert_eq!(joined["joinPassed"],true);
    assert_eq!(lab().lock().unwrap().mac_tool_room(&c),platform==4);
    for source in ["paste","copy","drop"]{
     let generation=lab().lock().unwrap().room_generation;
     let event=json!({"op":"peer_files_prepare","roomGeneration":generation,"event":{"desktopSource":source,"op":"list"}});
     assert_eq!(dispatch(&mut c,event.clone())["error"]=="mac_desktop_only",platform.is_null());
     lab().lock().unwrap().clipboard_watch=true;
     assert_eq!(dispatch(&mut c,event.clone())["error"],"mac_desktop_only");
     lab().lock().unwrap().clipboard_watch=false;
     lab().lock().unwrap().assistance=true;
     assert_eq!(dispatch(&mut c,event)["error"],"mac_desktop_only");
     lab().lock().unwrap().assistance=false;
    }
    for op in ["peer_terminal","peer_files_read","peer_files_status","peer_files_prepare"]{
     let generation=lab().lock().unwrap().room_generation;
     let request=json!({"op":op,"toolRoom":777,"roomGeneration":generation});
     assert_eq!(dispatch(&mut c,request.clone())["error"]=="mac_desktop_only",platform.is_null());
     lab().lock().unwrap().mac_watch=true;
     assert_eq!(dispatch(&mut c,request.clone())["error"],"mac_desktop_only");
     lab().lock().unwrap().mac_watch=false;
     lab().lock().unwrap().assistance=true;
     assert_eq!(dispatch(&mut c,request.clone())["error"],"mac_desktop_only");
     lab().lock().unwrap().assistance=false;
    }
    let handle=lab();let mut l=handle.lock().unwrap();
    l.targets[0]["status"]=json!("DISCONNECTED");assert!(!l.mac_tool_room(&c));
    l.targets[0]["status"]=json!("CONNECTED");
    l.leave.as_mut().unwrap().owner="another-account".into();assert!(!l.mac_tool_room(&c));
   }
   *lab().lock().unwrap()=Lab::default();
  }
  #[test]
  fn mac_catalog_wallpaper_and_settings_are_scoped_to_the_accepted_room() {
   let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
   for catalog in [true,false] {
    *lab().lock().unwrap()=Lab::default();
    let mut c=core();
    let dev=json!({"device_id":"mac-catalog","platform":4,"status":"CONNECTED"});
    c.pending=Some((5678,"devices".into()));
    dispatch(&mut c,json!({"op":"response","id":5678,"httpStatus":200,
      "body":json!({"code":0,"data":{"my_binded_devices":[dev]}}).to_string()}));
    let key=crate::devices::key(&c,&dev).unwrap();
    dispatch(&mut c,json!({"op":"select_device","deviceKey":key}));
    let issued=dispatch(&mut c,json!({"op":"join","deviceKey":key,"confirmed":true,"watch":false,"catalogOnly":catalog}));
    let room=json!({"publisher_platform":4,"token":"fixture","signaling_list":["wss://synthetic.invalid"],"report_token":"","report_url":""});
    let joined=dispatch(&mut c,json!({"op":"join_response","id":issued["request"]["id"],"httpStatus":200,
       "body":json!({"code":0,"data":room}).to_string()}));
    assert_eq!(joined["joinPassed"],true);
    let generation=lab().lock().unwrap().room_generation;
    let mut wallpaper=json!({"deviceKey":key,"roomGeneration":generation,"action":"list"});
    // No live OHOS peer in host tests. A refusal must be local to the
    // wallpaper action, with neither a signed request nor a signal error.
    let handle=lab();
    for action in ["upload_ticket","check_upload","bind_custom"] {
     let upload=json!({"op":"privacy_wallpaper_request","action":action,"deviceKey":key,"roomGeneration":generation});
     for (assist,watch) in [(true,false),(false,true),(false,false)] {
      {let mut l=handle.lock().unwrap();l.assistance=assist;l.mac_watch=watch;
       assert_eq!(l.mac_wallpaper_target(&c,&upload).is_some(),!catalog&&!assist&&!watch);}
      assert_eq!(dispatch(&mut c,upload.clone()),json!({"error":"owned_desktop_required"}));
      let l=handle.lock().unwrap();assert!(l.signal.active());assert_eq!(l.room_generation,generation);
     }
    }
    {
     let mut l=handle.lock().unwrap();
     assert_eq!(l.mac_wallpaper_target(&c,&wallpaper).is_some(),!catalog);
     if !catalog {
      let target=l.mac_wallpaper_target(&c,&wallpaper).unwrap();
      assert_eq!(crate::privacy_wallpaper::request(&c,target,&wallpaper)["request"]["method"],"GET");
      for kind in ["preset","custom"]{
       let select=json!({"action":"select","selectedType":kind,"presetId":if kind=="custom"{""}else{"1"}});
       assert_eq!(crate::privacy_wallpaper::request(&c,target,&select)["request"]["method"],"PUT");
      }
     }
     wallpaper["roomGeneration"]=json!(generation+1);assert!(l.mac_wallpaper_target(&c,&wallpaper).is_none());
     wallpaper["roomGeneration"]=json!(generation);wallpaper["deviceKey"]=json!("wrong");assert!(l.mac_wallpaper_target(&c,&wallpaper).is_none());
     wallpaper["deviceKey"]=json!(key);
     if !catalog {
      wallpaper["action"]=json!("upload_ticket");
      for (field,value) in [("status",json!("DISCONNECTED")),("device_id",json!(c.id.device_id)),("platform",json!(1)),("platform",Value::Null)]{
       let before=l.targets[0][field].clone();l.targets[0][field]=value;
       assert!(l.mac_wallpaper_target(&c,&wallpaper).is_none());l.targets[0][field]=before;
      }
      let owner=c.account.user_id.clone();c.account.user_id="other-account".into();
      assert!(l.mac_wallpaper_target(&c,&wallpaper).is_none());c.account.user_id=owner;
      assert!(l.mac_wallpaper_target(&c,&wallpaper).is_some());
     }
    }
    assert!(unlock_context_for(&c,1).is_none()&&unlock_context_for(&c,4).is_none());
    for mut req in [
     json!({"op":"peer_catalog","event":{"action":"scan"}}),
     json!({"op":"peer_catalog","event":{"action":"launch","confirmed":true}}),
     json!({"op":"peer_setting","event":{"kind":"host_mute","confirmed":true,"enabled":true}}),
     json!({"op":"peer_setting","event":{"kind":"reboot","confirmed":true}}),
     json!({"op":"peer_setting","event":{"kind":"shutdown","confirmed":true}}),
     json!({"op":"peer_advanced","event":{"action":"super_screen","confirmed":true}}),
     json!({"op":"peer_advanced","event":{"action":"create_virtual_screen","confirmed":true}}),
     json!({"op":"peer_advanced","event":{"action":"delete_virtual_screen","confirmed":true,"id":4}}),
    ] {
     req["roomGeneration"]=json!(generation+1);req["toolRoom"]=json!(generation);
     assert_eq!(dispatch(&mut c,req.clone())["error"],"mac_desktop_only");
     req["roomGeneration"]=json!(generation);
     let allowed=!catalog||req["event"]["action"]=="scan";
     assert_eq!(dispatch(&mut c,req.clone())["hostProtocolOnly"]==true,allowed);
     for (assist,watch) in [(true,false),(false,true)]{
      {let handle=lab();let mut l=handle.lock().unwrap();l.assistance=assist;l.mac_watch=watch;
       assert!(l.mac_wallpaper_target(&c,&wallpaper).is_none());}
      assert_eq!(dispatch(&mut c,req.clone())["error"],"mac_desktop_only");
     }
     let handle=lab();let mut l=handle.lock().unwrap();l.assistance=false;l.mac_watch=false;
    }
    dispatch(&mut c,json!({"op":"session_cancel"}));
   }
  }
  #[test]
  fn mac_owned_terminal_and_port_mapping_stop_before_refresh_and_reject_watch_assist() {
   use std::net::{Ipv4Addr, TcpListener};
   let _scenario = TEST_LAB_SCENARIO.lock().unwrap_or_else(|e| e.into_inner());
   *lab().lock().unwrap() = Lab::default();
   let mut c = core();
   let dev=json!({"device_id":"synthetic-mac-term","platform":4,"status":"CONNECTED"});
   c.pending=Some((9500,"devices".into()));
   dispatch(&mut c,json!({"op":"response","id":9500,"httpStatus":200,
     "body":json!({"code":0,"data":{"my_binded_devices":[dev]}}).to_string()}));
   let key=crate::devices::key(&c,&dev).unwrap();
   assert_eq!(dispatch(&mut c,json!({"op":"select_device","deviceKey":key}))["macTarget"],true);
   let free_port=||{let listener=TcpListener::bind((Ipv4Addr::LOCALHOST,0)).unwrap();let port=listener.local_addr().unwrap().port();drop(listener);port};
   // Watch mode never opens terminal or port mapping, even for an owned Mac.
   for tool in [
     json!({"op":"join","deviceKey":key,"confirmed":true,"watch":true,"terminalOnly":true}),
     json!({"op":"join","deviceKey":key,"confirmed":true,"watch":true,"portMapping":{"localPort":free_port()}}),
   ] {
    assert_eq!(dispatch(&mut c,tool)["error"],"mac_desktop_only");
    assert!(c.pending.is_none());
   }
   // Owned Mac terminal-only joins with TERM capture type, never a video session.
   let terminal=dispatch(&mut c,json!({"op":"join","deviceKey":key,"confirmed":true,"viewerWidth":0,"viewerHeight":0,"viewerRefresh":0,"terminalOnly":true}));
   assert!(terminal["request"].is_object(),"{terminal}");
   assert_eq!(lab().lock().unwrap().capture_type,8);
   let room=json!({"token":"fixture","signaling_list":["wss://synthetic.invalid"],"report_token":"fixture","report_url":"https://synthetic.invalid","publisher_platform":4});
   let joined=dispatch(&mut c,json!({"op":"join_response","id":terminal["request"]["id"],"httpStatus":200,"body":json!({"code":0,"data":room}).to_string()}));
   assert_eq!(joined["joinPassed"],true);
   dispatch(&mut c,json!({"op":"session_cancel"}));
   assert_eq!(dispatch(&mut c,json!({"op":"select_device","deviceKey":key}))["selectionValid"],true);
   // Owned Mac standalone mapping binds, stops before refresh, rejects a late rule.
   let port=free_port();
   let issued=dispatch(&mut c,json!({"op":"join","deviceKey":key,"confirmed":true,"viewerWidth":0,"portMapping":{"localPort":port}}));
   assert!(issued["request"].is_object(),"{issued}");
   assert_eq!(lab().lock().unwrap().capture_type,PORT_MAPPING);
   assert!(TcpListener::bind((Ipv4Addr::LOCALHOST,port)).is_err());
   let accepted=dispatch(&mut c,json!({"op":"join_response","id":issued["request"]["id"],"httpStatus":200,"body":json!({"code":0,"data":room}).to_string()}));
   assert_eq!(accepted["joinPassed"],true);
   let stopped=dispatch(&mut c,json!({"op":"port_mapping_stop"}));
   assert_eq!(stopped,json!({"stopped":true,"remaining":0}));
   assert!(TcpListener::bind((Ipv4Addr::LOCALHOST,port)).is_ok());
   assert!(lab().lock().unwrap().signal.active());
   let late=dispatch(&mut c,json!({"op":"port_mapping_start","confirmed":true,"deviceKey":key,"portMapping":{"localPort":port}}));
   assert_eq!(late["error"],"port_mapping_desktop_required");
   let ended=dispatch(&mut c,json!({"op":"session_cancel","allowLeaveRetry":true}));
   assert_eq!(ended["leaveRequest"]["url"],format!("{BASE}/api/v1/room/clear/synthetic-mac-term/synthetic-install"));
   assert!(c.pending.is_none());
   // HarmonyOS hosts stay excluded from port mapping while their terminal path is unchanged.
   let harmony=json!({"device_id":"synthetic-harmony","platform":1,"os":"HarmonyOS 6","status":"CONNECTED"});
   c.pending=Some((9501,"devices".into()));
   dispatch(&mut c,json!({"op":"response","id":9501,"httpStatus":200,
     "body":json!({"code":0,"data":{"my_binded_devices":[harmony]}}).to_string()}));
   let hkey=crate::devices::key(&c,&harmony).unwrap();
   assert_eq!(dispatch(&mut c,json!({"op":"select_device","deviceKey":hkey}))["selectionValid"],true);
   assert_eq!(dispatch(&mut c,json!({"op":"join","deviceKey":hkey,"confirmed":true,"portMapping":{"localPort":free_port()}}))["error"],"port_mapping_requires_pc_and_windows");
   assert!(c.pending.is_none());
   *lab().lock().unwrap() = Lab::default();
  }
  #[cfg(not(target_env="ohos"))]
  #[test]
  fn borrowed_mapping_requires_the_same_accepted_desktop_and_preserves_its_room() {
  let _scenario = TEST_LAB_SCENARIO.lock().unwrap_or_else(|e| e.into_inner());
  *lab().lock().unwrap() = Lab::default();
  let mut c = core();
  let key = refresh(&mut c);
  select(&mut c, &key);
  let desktop = join(&mut c, &key);
  let mut attach = json!({"op":"port_mapping_start","deviceKey":key,"confirmed":true,"portMapping":{}});
  assert_eq!(dispatch(&mut c,attach.clone())["error"],"port_mapping_desktop_required");
  let accepted = dispatch(&mut c,json!({"op":"join_response","id":desktop["request"]["id"],"httpStatus":200,
   "body":json!({"code":0,"data":{"token":"synthetic-room","signaling_list":["wss://synthetic.invalid"],
     "report_token":"synthetic","report_url":"https://synthetic.invalid"}}).to_string()}));
  assert_eq!(accepted["joinPassed"],true);
  attach["deviceKey"]=json!("other");
  assert_eq!(dispatch(&mut c,attach.clone())["error"],"port_mapping_device_mismatch");
  attach["deviceKey"]=json!(key);
  attach["portMapping"]["localPort"]=json!(0);
  assert_eq!(dispatch(&mut c,attach)["error"],"invalid_port_mapping_port");
  lab().lock().unwrap().borrowed_mapping=true;
  let stopped=dispatch(&mut c,json!({"op":"port_mapping_stop"}));
  assert!(stopped["leaveRequest"].is_null());
  assert!(stopped["actions"].is_null());
  {
   let handle=lab();let lab=handle.lock().unwrap();
   assert!(!lab.borrowed_mapping);
   assert!(lab.signal.active());
   assert!(lab.leave.as_ref().unwrap().accepted);
  }
  let ended=dispatch(&mut c,json!({"op":"session_cancel"}));
  assert_eq!(ended["leaveRequest"]["url"],format!("{BASE}/api/v1/room/clear/synthetic-repeat/synthetic-install"));
  *lab().lock().unwrap()=Lab::default();
 }
 #[test]fn room_client_type_follows_validated_device_profile_and_cancel(){
  let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());*lab().lock().unwrap()=Lab::default();
  let mut c=core();let key=refresh(&mut c);
  for (kind,expected) in [("phone",2),("tablet",2),("pc",3),("2in1",3)] {
   c.accept_device_profile(&json!({"name":"synthetic","deviceType":kind}));select(&mut c,&key);
   let r=join(&mut c,&key);assert!(r["request"].is_object());assert_eq!(lab().lock().unwrap().client_type,Some(expected));
   dispatch(&mut c,json!({"op":"session_cancel"}));assert_eq!(lab().lock().unwrap().client_type,None);
  }
  c.accept_device_profile(&json!({"name":"synthetic","deviceType":"unknown"}));select(&mut c,&key);
  let r=join(&mut c,&key);assert_eq!(r["error"],"local_device_type_unknown");assert!(r.get("request").is_none());assert_eq!(lab().lock().unwrap().client_type,None);
  *lab().lock().unwrap()=Lab::default();
 }
 #[test]fn multi_join_requires_matching_ready_primary_before_request(){let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());*lab().lock().unwrap()=Lab::default();let mut c=core();let key=refresh(&mut c);select(&mut c,&key);for fields in [json!({}),json!({"renderSlot":1,"videoGeneration":1}),json!({"renderSlot":0,"videoGeneration":0})]{let mut v=json!({"op":"join","deviceKey":key,"confirmed":true,"multiVideo":true});for(k,val)in fields.as_object().unwrap(){v[k]=val.clone();}let result=dispatch(&mut c,v);assert_eq!(result["error"],"primary_renderer_required");assert!(result.get("request").is_none());assert!(c.pending.is_none());}*lab().lock().unwrap()=Lab::default();}
 #[test]fn repeated_confirmed_join_requests_survive_third_and_later_cancelled_attempts(){let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
  *lab().lock().unwrap()=Lab::default();let mut c=core();let key=refresh(&mut c);let mut ids=std::collections::BTreeSet::new();
  // Every controller entry uses this same select/join/cancel dispatch. Keep the Core/Lab alive
  // across more than two complete cycles, including cancellation after a successful room response.
  for entry in ["desktop","watch","files","detail-preview","detail-lock","desktop","watch","files","detail-preview","detail-lock"]{
   select(&mut c,&key);assert_eq!(dispatch(&mut c,json!({"op":"join","deviceKey":key,"confirmed":false}))["error"],"explicit_device_confirmation_required");
   let request=join(&mut c,&key);let r=&request["request"];assert!(r.is_object(),"{entry}: {request}");assert!(ids.insert(r["id"].as_u64().unwrap()));assert_eq!(r["method"],"POST");assert_eq!(r["body"],"{\"force_join\":false}");
   for op in ["refresh","resume"]{let refresh=dispatch(&mut c,json!({"op":op}));assert!(refresh["request"].is_null());assert_eq!(c.pending.as_ref().map(|(id,_)|*id),r["id"].as_u64());}
   assert_eq!(join(&mut c,&key)["error"],"join_request_pending");
   if ids.len()%2==0{
    let response=dispatch(&mut c,json!({"op":"join_response","id":r["id"],"httpStatus":200,"body":json!({"code":0,"data":{"token":"synthetic-room","signaling_list":["wss://synthetic.invalid"],"report_token":"synthetic","report_url":"https://synthetic.invalid"}}).to_string()}));assert_eq!(response["joinPassed"],true);assert_eq!(response["actions"][0]["kind"],"connect");
    assert_eq!(join(&mut c,&key)["error"],"session_already_active");
   }
   dispatch(&mut c,json!({"op":"session_cancel"}));assert!(c.pending.is_none());assert!(!lab().lock().unwrap().signal.active());
   assert_eq!(dispatch(&mut c,json!({"op":"join_response","id":r["id"],"httpStatus":200,"body":"{}"}))["error"],"stale_join_response");
  }
  assert_eq!(ids.len(),10);*lab().lock().unwrap()=Lab::default();
 }
 #[test]fn real_auth_busy_service_and_freshness_errors_remain_distinct_without_a_quota(){let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
  *lab().lock().unwrap()=Lab::default();let mut c=core();let key=refresh(&mut c);
  for(status,code,expected)in[(200,2002,"remote_session_busy"),(503,0,"join_service_unavailable"),(429,0,"join_rate_limited"),(403,0,"join_http_rejected"),(200,7777,"join_service_rejected")]{select(&mut c,&key);let request=join(&mut c,&key);let response=dispatch(&mut c,json!({"op":"join_response","id":request["request"]["id"],"httpStatus":status,"body":json!({"code":code}).to_string()}));assert_eq!(response["error"],expected);assert_eq!(response["joinHttp"],status);assert_eq!(response["joinCode"],code);assert!(c.logged());dispatch(&mut c,json!({"op":"session_cancel"}));}
  select(&mut c,&key);c.devices_clock=Some(std::time::Instant::now()-crate::devices::FRESH_FOR*100);assert!(!c.devices_fresh());assert!(join(&mut c,&key)["request"].is_object());dispatch(&mut c,json!({"op":"session_cancel"}));
  c.pending=Some((9900,"devices".into()));dispatch(&mut c,json!({"op":"network_error","id":9900}));assert!(c.devices_refresh_failed);select(&mut c,&key);assert!(join(&mut c,&key)["request"].is_object());dispatch(&mut c,json!({"op":"session_cancel"}));
  c.pending=Some((9901,"devices".into()));dispatch(&mut c,json!({"op":"response","id":9901,"httpStatus":200,"body":json!({"code":0,"data":{"my_binded_devices":[{"device_id":"synthetic-repeat","platform":1,"status":"DISCONNECTED"}]}}).to_string()}));assert_eq!(dispatch(&mut c,json!({"op":"select_device","deviceKey":key}))["error"],"select_own_online_windows_required");let key=refresh(&mut c);
  select(&mut c,&key);let request=join(&mut c,&key);assert_eq!(dispatch(&mut c,json!({"op":"join_response","id":request["request"]["id"],"httpStatus":401,"body":"{\"code\":1120}"}))["error"],"authentication_expired");assert!(!c.logged());assert_eq!(join(&mut c,&key)["error"],"authentication_required");*lab().lock().unwrap()=Lab::default();
 }
 #[test]fn data_only_entries_join_without_a_viewer_display(){let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());*lab().lock().unwrap()=Lab::default();let mut c=core();let key=refresh(&mut c);for mode in ["filesOnly","catalogOnly","lockOnly","terminalOnly"]{select(&mut c,&key);let mut request=json!({"op":"join","deviceKey":key,"confirmed":true,"viewerWidth":0,"viewerHeight":0,"viewerRefresh":0});request[mode]=json!(true);let r=dispatch(&mut c,request);assert!(r["request"].is_object(),"{mode}: {r}");dispatch(&mut c,json!({"op":"session_cancel"}));}*lab().lock().unwrap()=Lab::default();}
  #[test]fn detail_lock_is_ct5_and_cancellation_never_falls_back_to_desktop(){let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());*lab().lock().unwrap()=Lab::default();let mut c=core();let key=refresh(&mut c);for _ in 0..4{select(&mut c,&key);let r=dispatch(&mut c,json!({"op":"join","deviceKey":key,"confirmed":true,"lockOnly":true}));assert!(r["request"].is_object());assert_eq!(lab().lock().unwrap().capture_type,5);dispatch(&mut c,json!({"op":"session_cancel"}));assert_eq!(dispatch(&mut c,json!({"op":"join_response","id":r["request"]["id"],"httpStatus":200,"body":"{}"}))["error"],"stale_join_response");}select(&mut c,&key);assert!(join(&mut c,&key)["request"].is_object());assert_eq!(lab().lock().unwrap().capture_type,1);dispatch(&mut c,json!({"op":"session_cancel"}));*lab().lock().unwrap()=Lab::default();}
  #[test]fn http_400_code_2007_is_a_clean_rejection_without_signaling_leave_or_retry(){let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
   *lab().lock().unwrap()=Lab::default();let mut c=core();let key=refresh(&mut c);select(&mut c,&key);
   let secret="synthetic-server-secret-msg";
   let body=json!({"code":2007,"msg":secret,"data":{"token":secret,"signaling_list":["wss://synthetic.invalid"],"report_token":secret,"report_url":secret}}).to_string();
   let request=join(&mut c,&key);let response=dispatch(&mut c,json!({"op":"join_response","id":request["request"]["id"],"httpStatus":400,"body":body}));
   assert_eq!(response["error"],"join_room_rejected_2007");assert_eq!(response["joinHttp"],400);assert_eq!(response["joinCode"],2007);
   assert!(response["joinPassed"].is_null());assert_eq!(response["actions"],json!([]));
   assert!(!response.to_string().contains(secret),"{response}");
   assert!(c.logged());assert_eq!(c.account.token,"synthetic-token");assert_eq!(c.account.csrf,"synthetic-csrf");
   assert_eq!(c.id.device_id,"synthetic-viewer");assert_eq!(c.id.client_id,"synthetic-install");assert!(!c.devices.is_empty());
   assert!(c.pending.is_none());
   {let handle=lab();let l=handle.lock().unwrap();assert!(l.leave.is_none());assert!(!l.signal.active());assert!(l.selected.is_none());}
   let cancel=dispatch(&mut c,json!({"op":"session_cancel"}));assert!(cancel["leaveRequest"].is_null());
   assert_eq!(join(&mut c,&key)["error"],"device_selection_required");
   select(&mut c,&key);assert!(join(&mut c,&key)["request"].is_object());
   dispatch(&mut c,json!({"op":"session_cancel"}));*lab().lock().unwrap()=Lab::default();
  }



 #[test]
 fn mac_unlock_binding_role_and_platform_gates_are_strict_and_wallpaper_is_untouched(){
  let _scenario=TEST_LAB_SCENARIO.lock().unwrap_or_else(|e|e.into_inner());
  for (platform,watch,catalog,terminal,allowed) in [
   (json!(4),false,false,false,true),(json!(1),false,false,false,false),(json!(4),true,false,false,false),
   (json!(4),false,true,false,false),(json!(4),false,false,true,false),
   (json!(1),true,false,false,false),
   (Value::Null,false,false,false,false)
  ]{
   *lab().lock().unwrap()=Lab::default();
   let mut c=core();c.id.device_id="synthetic-viewer".into();
   let dev=json!({"device_id":"mac-target","platform":platform,"status":"CONNECTED","os":"macOS"});
   c.pending=Some((777,"devices".into()));
   dispatch(&mut c,json!({"op":"response","id":777,"httpStatus":200,"body":json!({"code":0,"data":{"my_binded_devices":[dev]}}).to_string()}));
   let key=crate::devices::key(&c,&dev).unwrap();
   dispatch(&mut c,json!({"op":"select_device","deviceKey":key}));
   let mut req=json!({"op":"join","deviceKey":key,"confirmed":true,"watch":watch,"catalogOnly":catalog,"terminalOnly":terminal});
   if catalog||terminal{req["viewerWidth"]=Value::Null;}
   let issued=dispatch(&mut c,req);
   assert!(issued["request"].is_object(),"{issued}");
   let publisher=if platform.is_null(){json!(4)}else{platform.clone()};
   let joined=dispatch(&mut c,json!({"op":"join_response","id":issued["request"]["id"],"httpStatus":200,"body":json!({"code":0,"data":{"publisher_platform":publisher,"token":"t","signaling_list":["wss://synthetic.invalid"],"report_token":"","report_url":""}}).to_string()}));
   assert_eq!(joined["joinPassed"],true,"{joined}");
   {let handle=lab();let l=handle.lock().unwrap();
    assert_eq!(l.mac_desktop.enrolled(),allowed,"mac_desktop {platform} {watch}");
    assert_eq!(l.desktop.enrolled(),platform==json!(1)&&!watch,"windows desktop binding only for Windows");
   }
   if watch {
    let room=lab().lock().unwrap().room_generation;
    for action in ["send","listen","peek","applied","fallback"]{
     let reply=dispatch(&mut c,json!({"op":"peer_clipboard","roomGeneration":room,"event":{"action":action}}));
     assert_eq!(reply["error"],"clipboard_desktop_required");
    }
   }
   assert!(unlock_context_for(&c,4).is_none());
   dispatch(&mut c,json!({"op":"session_cancel"}));
  }
  *lab().lock().unwrap()=Lab::default();
  let mut c=core();
  let ass=dispatch(&mut c,json!({"op":"assist_join","confirmed":true,"connectId":"cid","connectCode":"code","viewerWidth":1920,"viewerHeight":1080,"viewerRefresh":60}));
  assert!(ass["request"].is_object());
  dispatch(&mut c,json!({"op":"join_response","id":ass["request"]["id"],"httpStatus":200,"body":json!({"code":0,"data":{"publisher_platform":4,"publisher_device_id":"pub","token":"t","signaling_list":["wss://synthetic.invalid"],"report_token":"","report_url":""}}).to_string()}));
  assert!(!lab().lock().unwrap().mac_desktop.enrolled());
  assert!(unlock_context_for(&c,4).is_none());
  dispatch(&mut c,json!({"op":"session_cancel"}));
  *lab().lock().unwrap()=Lab::default();
 }

}
