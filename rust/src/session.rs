// SPDX-License-Identifier: GPL-3.0-only
use super::*;
use crate::port_mapping::{BoundMapping, Config as PortMappingConfig, CAPTURE_TYPE as PORT_MAPPING};
use crate::signal::SignalCore;
#[derive(Default)]
struct Lab { client_type:Option<u32>,multi_video:bool,primary_generation:u32,preferred_fps:Option<u64>,cursor_capture:Option<bool>,decoder_envelope:Option<(u32,u32,u32,u32,u32)>,capture_type:u32, signal:SignalCore, desktop:crate::unlock_binding::BoundDesktop, targets:Vec<Value>, selected:Option<String>, offline:bool, offer_delay:u64, assist_fallback:bool, assist_v2:bool, leave:Option<RoomLeave>, port_mapping:Option<BoundMapping>, borrowed_mapping:bool }
impl Lab {
 fn stop_port_mapping(&mut self) -> Value {
  self.port_mapping = None;
  let borrowed = std::mem::take(&mut self.borrowed_mapping);
  if self.capture_type == PORT_MAPPING || borrowed {
   return crate::peer::call(json!({"op":"peer_port_mapping_stop"}));
  }
  json!({"stopped":true})
 }

 fn prepare_session_close(&mut self) {
  if self.capture_type == PORT_MAPPING {
   // Release any reserved listener. The peer stops active forwarding after room clear.
   self.port_mapping = None;
  } else {
   self.stop_port_mapping();
  }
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
struct RoomLeave { device:String, client:String, owner:String, accepted:bool, participant:Option<String> }
impl Drop for RoomLeave { fn drop(&mut self){self.device.zeroize();self.client.zeroize();self.owner.zeroize();if let Some(p)=self.participant.as_mut(){p.zeroize();}} }
impl RoomLeave {
 fn observe_participant(&mut self,c:&Core,devices:&[Value]){
  if !self.accepted||self.client!=c.id.client_id||self.owner!=c.account.user_id{return}
  let mut rows=devices.iter().filter(|d|d["device_id"].as_str()==Some(&self.device));
  let Some(row)=rows.next().filter(|_|rows.next().is_none())else{return};
  if let Some(prior)=self.participant.as_mut(){prior.zeroize();}
  self.participant=crate::devices::unique_local_participant(c,row).map(str::to_owned);
 }
 fn request(&self,c:&Core)->Option<Value>{
  if !self.accepted||!c.logged()||self.owner!=c.account.user_id||self.client!=c.id.client_id||self.device.is_empty()||self.client.is_empty(){return None}
  // Official Android 4.45.0 Le9/C2.invokeSuspend: POST clear/{deviceId}/{clientId}.
  let participant=self.participant.as_deref().unwrap_or(&self.client);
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
pub(super) fn unlock_context(c:&Core)->Option<(String,u64)>{
    let handle=account_lab(c.slot);let l=handle.lock().unwrap();
    if !l.signal.active(){return None}
    l.desktop.current(c).map(|(scope,epoch)|(scope.to_owned(),epoch))
}
fn now(v:&Value)->u64{v["nowMs"].as_u64().unwrap_or(0)}
fn err(s:&str)->Value{json!({"error":s,"actions":[],"signal":{"state":"error","message":s}})}
fn allowed(dev:&Value,own:&str,previous_mobile:&str)->bool{dev["platform"]==1 && dev["status"]=="CONNECTED" && dev["device_id"].as_str().is_some_and(|s|!s.is_empty()&&s!=own&&s!=previous_mobile)}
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
fn bind_port_mapping(c: &Core, dev: &Value, options: &Value) -> Result<BoundMapping, Value> {
 if session_client_type(c) != Ok(3) || c.suspended || harmony_host(dev) {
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
 if matches!(status,200|400)&&b["code"]==2007{return Err("join_room_rejected_2007")}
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
    match op {
      "peer_start" => {
        let handle=account_lab(c.slot);let mut l=handle.lock().unwrap();
        if l.capture_type == PORT_MAPPING {
          if !c.logged() || !l.signal.active() { return err("port_mapping_room_required"); }
          let Some(mapping) = l.port_mapping.take() else { return err("port_mapping_listener_required"); };
          #[cfg(target_env="ohos")]
          return crate::peer::start_mapping(v, mapping);
          #[cfg(not(target_env="ohos"))]
          { drop(mapping); return err("port_mapping_peer_unavailable"); }
        }
        if v["filesOnly"]!=true&&v["catalogOnly"]!=true&&v["lockOnly"]!=true&&v["terminalOnly"]!=true&&l.decoder_envelope.is_none(){return err("primary_decoder_not_ready")}
        l.desktop.peer_start(&v["config"]);
        let mut request=v;
        request["decoderCodec"]=json!(l.decoder_envelope.map(|d|d.2).unwrap_or(1));
        request["decoderLevel"]=json!(l.decoder_envelope.map(|d|d.3).unwrap_or(31));
        request["decoderWidth"]=json!(l.decoder_envelope.map(|d|d.0).unwrap_or(1280));
        request["decoderHeight"]=json!(l.decoder_envelope.map(|d|d.1).unwrap_or(720));
        request["decoderFps"]=json!(l.decoder_envelope.map(|d|d.4).unwrap_or(30));
        request["initialFps"]=json!(l.signal.initial_fps());
        request["cursorCapture"]=json!(l.signal.cursor_capture());
        request["multiVideo"]=json!(l.multi_video);
        #[cfg(target_env="ohos")]
        if l.multi_video {
          extern "C" {fn s5_video_slot_max_instances(slot:u32,generation:u32)->u32;}
          request["rendererLimit"]=json!(unsafe{s5_video_slot_max_instances(0,l.primary_generation)}.min(crate::advanced_controls::MAX_SCREENS as u32));
        }
        let result=crate::peer::call(request);
        if !result["offer"].is_string(){l.desktop=Default::default()}
        return result;
      }
      "peer_receive" if v["event"]["type"]=="answer" => {
        let result=crate::peer::call(v.clone());
        let handle=account_lab(c.slot);let mut l=handle.lock().unwrap();
        if result["answered"]==true && result.get("error").is_none() {
          l.desktop.peer_answer(v["event"]["sdp"].as_str().unwrap_or(""));
        } else {l.desktop=Default::default()}
        return result;
      }
      "peer_close"|"peer_end_media" => account_lab(c.slot).lock().unwrap().desktop=Default::default(),
      _=>()
    }
    return crate::peer::call(v)
 }
 let handle=account_lab(c.slot);let mut l=handle.lock().unwrap();
 if op.starts_with("signal_"){
    let was_active = l.signal.active();
    let result=l.signal.call(v);
    if l.signal.active(){l.desktop.observe_signal(&result)}else{l.desktop=Default::default();if was_active{l.prepare_session_close();}}
    return result
 }
 match op {
  "port_mapping_start"=>{
   if v["confirmed"]!=true || !c.logged() || !l.signal.active() || !matches!(l.capture_type, 1 | PORT_MAPPING) {
    return err("port_mapping_desktop_required");
   }
   let Some(room)=l.leave.as_ref().filter(|room|room.accepted && room.owner==c.account.user_id && room.client==c.id.client_id)
    else{return err("port_mapping_desktop_required")};
   let Some(dev)=l.targets.iter().find(|dev|v["deviceKey"].is_string() && dev["key"]==v["deviceKey"] &&
       dev["device_id"].as_str()==Some(&room.device) && dev["platform"]==1)
    else{return err("port_mapping_device_mismatch")};
   let bound=match bind_port_mapping(c,dev,&v["portMapping"]){Ok(bound)=>bound,Err(reply)=>return reply};
   #[cfg(target_env="ohos")]
   {
    let result=crate::peer::attach_mapping(bound);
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
   // The one-use selection is consumed by join; use the authenticated active
   // desktop binding for settings made after the connection has been opened.
   if !c.logged()||c.suspended||!l.signal.active()||l.capture_type!=1||!v["deviceKey"].as_str().is_some_and(|key|l.desktop.owns_current(c,key)){return err("owned_desktop_required")}
   let Some(target)=l.targets.iter().find(|d|d["key"]==v["deviceKey"]&&allowed(d,&c.id.device_id,&c.id.previous_mobile_device_id))else{return err("owned_desktop_required")};
   return crate::privacy_wallpaper::request(c,target,&v);
  },
  // Foreground account/list refresh must not steal the request id of an in-flight room join.
  "refresh"|"resume" if c.pending.as_ref().is_some_and(|(_,kind)|kind=="join"||kind=="assist_join")=>c.reply(None),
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
   let Some(device)=l.targets.iter().find(|d|d["key"]==key&&allowed(d,&c.id.device_id,&c.id.previous_mobile_device_id))else{return err("select_own_online_windows_required")};
   let harmony=harmony_host(device);
   l.selected=Some(key.into());json!({"selectedKey":key,"selectionValid":true,"harmonyHost":harmony})
  },
  "assist_join"=>{
   if v["confirmed"]!=true || !c.logged() || c.pending.is_some(){return err("explicit_assistance_confirmation_required")}
   if let Err(e)=crate::wire::local_display(v["viewerWidth"].as_u64().unwrap_or(0),v["viewerHeight"].as_u64().unwrap_or(0),v["viewerRefresh"].as_u64().unwrap_or(0)){return err(e)}
   let Some(id)=v["connectId"].as_str().filter(|s|!s.trim().is_empty()&&s.len()<=256&&!s.chars().any(char::is_control))else{return err("invalid_assistance_id")};
   let Some(code)=v["connectCode"].as_str().filter(|s|!s.trim().is_empty()&&s.len()<=1024&&!s.chars().any(char::is_control))else{return err("invalid_assistance_code")};
   let legacy=v["legacy"]==true;
   if legacy&&!l.assist_fallback{return err("assistance_fallback_not_authorized")}
   let client_type=match session_client_type(c){Ok(t)=>t,Err(e)=>return err(e)};
   let decoder=match decoder_envelope(&v,v["multiVideo"]==true){Ok(d)=>Some(d),Err(e)=>return err(e)};
   l.cursor_capture=None;
   l.client_type=Some(client_type);l.leave=None;l.desktop=Default::default();l.multi_video=v["multiVideo"]==true;l.preferred_fps=None;l.decoder_envelope=decoder;l.capture_type=1;l.assist_fallback=false;l.assist_v2=!legacy;l.selected=None;l.offer_delay=v["offerDelayMs"].as_u64().unwrap_or(0).min(3000);
   let path=if legacy{"/api/v1/room/join/share/by_code"}else{"/api/v2/room/join/share/by_code"};
   let mut r=c.request("assist_join",path,Some(json!({"connect_id":id,"connect_code":code})));r["request"]["timeoutMs"]=json!(12000);r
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
   if l.signal.active(){return err("session_already_active")}
   if !c.has_device_snapshot(){return err("device_list_unavailable")}
   let Some(key)=l.selected.as_deref() else{return err("device_selection_required")};
   if v["deviceKey"].as_str()!=Some(key){return err("selection_confirmation_mismatch")}
   let Some(dev)=l.targets.iter().find(|d|d["key"]==key&&allowed(d,&c.id.device_id,&c.id.previous_mobile_device_id))else{return err("device_no_longer_online")};
   let client_type=match session_client_type(c){Ok(t)=>t,Err(e)=>return err(e)};
   let multi=v["multiVideo"]==true&&!data_only;
   let decoder=if !data_only{match decoder_envelope(&v,multi){Ok(d)=>Some(d),Err(e)=>return err(e)}}else{None};
   let port_mapping = if let Some(options) = mapping {
    match bind_port_mapping(c, dev, options) {
     Ok(bound) => Some(bound),
     Err(reply) => return reply,
    }
   } else { None };
   let path=format!("/api/v1/room/join/by_device/{}",segment(dev["device_id"].as_str().unwrap()));
   let (cursor_capture,cursor_target)=if data_only{(None,"data_only")}else{windows_cursor_capture(dev,client_type,&v["captureWindowsCursor"])};
   let leave=RoomLeave{device:dev["device_id"].as_str().unwrap().into(),client:c.id.client_id.clone(),owner:c.account.user_id.clone(),accepted:false,participant:None};
   l.desktop=if v["watch"]==false && !data_only {
     crate::unlock_binding::BoundDesktop::for_device(c,key)
   }else{Default::default()};
   l.cursor_capture=cursor_capture;
   l.leave=Some(leave);
   l.capture_type=if port_mapping.is_some(){PORT_MAPPING}else if v["filesOnly"]==true||v["lockOnly"]==true{5}else if v["catalogOnly"]==true{7}else if v["terminalOnly"]==true{8}else{1};
   l.port_mapping=port_mapping;l.client_type=Some(client_type);l.multi_video=multi;l.primary_generation=if multi{v["videoGeneration"].as_u64().unwrap_or(0) as u32}else{0};l.preferred_fps=if !multi&&!data_only{v["preferredFps"].as_u64().filter(|fps|crate::center::FPS_TIERS.contains(fps))}else{None};l.decoder_envelope=decoder;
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
   match join_data(c.last_http as u64,&b){
    Ok(mut room)=>{
     if let Some(leave)=l.leave.as_mut(){leave.accepted=true;}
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
     out["joinHttp"]=json!(c.last_http);out["joinCode"]=json!(c.last_code);out["joinPassed"]=json!(true);out
    },
    Err(e)=>{
     l.port_mapping=None;l.client_type=None;l.leave=None;l.decoder_envelope=None;
     let mut out=err(e);out["joinHttp"]=json!(c.last_http);out["joinCode"]=json!(c.last_code);out["joinReason"]=json!(join_rejection_reason(c.last_http as u64,&b));out
    }
   }
  },
  "session_cancel"=>{l.prepare_session_close();l.client_type=None;l.cursor_capture=None;l.desktop=Default::default();l.decoder_envelope=None;let leave=l.leave.take().and_then(|room|room.request(c));if c.pending.as_ref().is_some_and(|(_,k)|["join","assist_join"].contains(&k.as_str())){c.pending=None;}l.assist_fallback=false;l.selected=None;let mut result=l.signal.call(json!({"op":"signal_cancel"}));if let Some(request)=leave{result["leaveRequest"]=request;c.devices_refresh_failed=true;}result},
  "response"=>{
   let devices=c.pending.as_ref().is_some_and(|(id,k)|k=="devices"&&Some(*id)==v["id"].as_u64());
   let incoming=if devices{v["body"].as_str().filter(|s|s.len()<=1048576).and_then(|s|serde_json::from_str::<Value>(s).ok()).and_then(|b|b["data"]["my_binded_devices"].as_array().filter(|a|a.len()<=512).cloned()).unwrap_or_default()}else{Vec::new()};
   let revision=c.refreshes;
   let r=c.call(v);
   if devices && c.refreshes>revision {
    if let Some(leave)=l.leave.as_mut(){leave.observe_participant(c,&incoming);}
    l.targets=c.devices.iter().filter_map(|row|{
     let dev=incoming.iter().find(|d|crate::devices::key(c,d).as_deref()==row["key"].as_str())?;
     Some(json!({"key":row["key"],"device_id":dev["device_id"],"platform":row["fields"]["platform"],"status":row["fields"]["status"],"os":row["fields"]["os"]}))
    }).collect();
    if !l.selected.as_ref().is_some_and(|key|l.targets.iter().any(|d|d["key"]==key.as_str()&&allowed(d,&c.id.device_id,&c.id.previous_mobile_device_id))){l.selected=None;}
   } else if devices { l.selected=None; }
   if !c.logged(){l.stop_port_mapping();l.leave=None;l.desktop=Default::default();l.targets.clear();l.selected=None;}r
  },
  "logout"=>{l.stop_port_mapping();l.leave=None;l.desktop=Default::default();l.targets.clear();l.selected=None;c.call(v)},
  _=>c.call(v)
 }
}
pub fn clear_account(slot:u32){
 if let Some(handle)=labs().lock().unwrap().remove(&slot){
  handle.lock().unwrap().signal.call(json!({"op":"signal_cancel"}));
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
  l.leave=Some(RoomLeave{device:"synthetic/device".into(),client:c.id.client_id.clone(),owner:c.account.user_id.clone(),accepted:true,participant:None});drop(l);
  c.pending=Some((88,"devices".into()));
  let ended=dispatch(&mut c,json!({"op":"session_cancel"}));let req=&ended["leaveRequest"];
  assert_eq!(req["url"],format!("{BASE}/api/v1/room/clear/synthetic%2Fdevice/synthetic%2Fcontroller"));
  assert_eq!(req["timeoutMs"],2200);assert!(req["headers"]["X-Param-SIGN"].is_string());assert!(!req.to_string().contains("clear/by_device"));
  assert_eq!(c.pending,Some((88,"devices".into())));
  assert!(dispatch(&mut c,json!({"op":"session_cancel"}))["leaveRequest"].is_null());
  for (accepted,owner,client) in [(false,"synthetic-owner","synthetic/controller"),(true,"another-account","synthetic/controller"),(true,"synthetic-owner","another-controller")]{
   lab().lock().unwrap().leave=Some(RoomLeave{device:"synthetic-device".into(),client:client.into(),owner:owner.into(),accepted,participant:None});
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
  let mut room=RoomLeave{device:"remote-target".into(),client:c.id.client_id.clone(),owner:c.account.user_id.clone(),accepted:true,participant:None};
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


}
