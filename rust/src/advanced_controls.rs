// SPDX-License-Identifier: GPL-3.0-only
//! Single-Surface display selection, from farwing a87b8e7 stream_control/{tracks,wire}.
use serde_json::{json,Value};
use crate::protocol::{decode_wire,WireValue};
use std::time::{Duration,Instant};
pub(crate) const MAX_SCREENS:usize=32;
pub fn direct_switch_enabled(multi_video:bool)->bool{cfg!(feature="direct-screen-setting")&&!multi_video}
fn fields(d:&[u8])->Result<Vec<crate::protocol::WireField<'_>>,&'static str>{if d.len()>65536{return Err("screen_message_limit")}decode_wire(d).map_err(|_|"screen_invalid_wire")}
fn num(d:&[u8],n:u32)->Option<u64>{fields(d).ok()?.into_iter().find_map(|f|match f.value{WireValue::Varint(v)if f.number==n=>Some(v),_=>None})}
fn blob(d:&[u8],n:u32)->Option<&[u8]>{fields(d).ok()?.into_iter().find_map(|f|match f.value{WireValue::Bytes(v)if f.number==n=>Some(v),_=>None})}
fn rect(d:&[u8])->Option<Value>{let lw=num(d,3).or_else(||num(d,5))?;let lh=num(d,4).or_else(||num(d,6))?;let w=num(d,5).filter(|v|*v>0).unwrap_or(lw);let h=num(d,6).filter(|v|*v>0).unwrap_or(lh);if [lw,lh,w,h].iter().any(|v|*v==0||*v>32768){return None}Some(json!({"width":w,"height":h,"logicalWidth":lw,"logicalHeight":lh,"left":num(d,1).unwrap_or(0)as i64,"top":num(d,2).unwrap_or(0)as i64}))}
// Advertised resolution tiers must carry all four original wire dimensions.
// Never synthesize logical dimensions from pixels (or the reverse).
fn resolution_rect(d:&[u8])->Option<Value>{let dim=|n:u32|num(d,n).filter(|v|(1..=32768).contains(v));let lw=dim(3)?;let lh=dim(4)?;let w=dim(5)?;let h=dim(6)?;Some(json!({"width":w,"height":h,"logicalWidth":lw,"logicalHeight":lh,"left":num(d,1).unwrap_or(0)as i64,"top":num(d,2).unwrap_or(0)as i64}))}
// Read-only Screen metadata (Message 7). These helpers never reject a valid packet;
// unknown or malformed optional fields simply yield null/empty output.
fn fixed64(d:&[u8],n:u32)->Option<f64>{fields(d).ok()?.into_iter().find_map(|f|match f.value{WireValue::Fixed64(v)if f.number==n=>Some(f64::from_le_bytes(v)),_=>None})}
fn screen_resolutions(d:&[u8],mac:bool)->Vec<Value>{let mut out=vec![];if let Ok(fs)=fields(d){for f in fs{if let(3,WireValue::Bytes(b))=(f.number,f.value){if out.len()>=256{break}if let Some(r)=if mac{resolution_rect(b)}else{rect(b)}{out.push(r)}}}}out}
fn parse_screen_type(d:&[u8])->Option<u64>{
 let mut kinds=fields(d).ok()?.into_iter().filter(|f|f.number==5);
 let WireValue::Varint(kind)=kinds.next()?.value else{return None};
 (kind<=2&&kinds.next().is_none()).then_some(kind)
}
// Inspect the wire before filtering rows. A bad first row must not hide another
// active track. Keep only bounded counts, enum values and presence bits.
#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
struct MacInventoryRow {
 index: usize,
 screen_type: Option<i32>,
 primary: Option<i8>,
 track: Option<i8>,
 current: bool,
}

#[derive(Default,serde::Serialize)]
#[serde(rename_all="camelCase")]
struct MacInventory {
 screen_count:usize, screen_types:Vec<i32>, missing_type:usize, missing_track:usize,
 missing_dimensions:usize, missing_tiers:usize, has_current:bool, current_matched:bool,
 track_zero:usize, other_tracks:usize, current_on_zero:bool, malformed:bool,
 screen_rows:Vec<MacInventoryRow>,
 #[serde(skip)] invalid_ids:bool,
 #[serde(skip)] current_id:u64,
}
impl MacInventory {
 fn inspect(payload:&[u8])->Self{
  let mut info=Self::default();
  let Ok(rows)=fields(payload) else{return Self{malformed:true,..info}};
  let current=num(payload,2).unwrap_or(0);
  info.current_id=current;
  let mut ids=std::collections::BTreeSet::new();
  for row in rows{
   if row.number==2{
    info.malformed|=info.has_current||!matches!(row.value,WireValue::Varint(_));
    info.has_current=true;
   }
   if row.number!=1{continue}
   info.screen_count+=1;
   if info.screen_count>MAX_SCREENS{info.malformed=true;break}
   let WireValue::Bytes(s)=row.value else{info.malformed=true;continue};
   let Ok(fs)=fields(s) else{info.malformed=true;continue};
   let scalar=|n|{
    let mut values=fs.iter().filter(|f|f.number==n);
    match values.next().map(|f|&f.value){
     None=>Ok(None),
     Some(WireValue::Varint(v)) if values.next().is_none()=>Ok(Some(*v)),
     _=>Err(()),
    }
   };
   let (Ok(id),Ok(kind),Ok(track))=(scalar(1),scalar(5),scalar(12)) else{
    info.malformed=true;info.screen_types.push(-1);continue
   };
   // A row can fail geometry validation before parse_screens reaches a
   // duplicate ID. Such a list cannot establish even a single source.
   let id=id.unwrap_or(0);
   info.invalid_ids|=id>i32::MAX as u64 || !ids.insert(id);
   info.missing_type+=usize::from(kind.is_none());
   info.missing_track+=usize::from(track.is_none());
   let primary = match scalar(7) {
    Ok(None) => None,
    Ok(Some(value @ 0..=1)) => Some(value as i8),
    _ => Some(-1),
   };
   let track = track.map(|value| value as i64);
   let matches = id == current;
   info.screen_rows.push(MacInventoryRow {
    index: info.screen_count,
    screen_type: kind.map(|value| if value <= 255 { value as i32 } else { -1 }),
    primary,
    track: track.map(|index| if (-1..MAX_SCREENS as i64).contains(&index) { index as i8 } else { -2 }),
    current: matches,
   });
   // Proto3 defaults: physical screen, source 0 and negotiated track 0.
   let kind=kind.unwrap_or(0);
   info.screen_types.push(if kind<=255{kind as i32}else{-1});
   info.current_matched|=matches;
   match track.unwrap_or(0){
    0=>{info.track_zero+=1;info.current_on_zero|=matches;}
    -1=>{},
    _=>info.other_tracks+=1,
   }
   if blob(s,4).and_then(resolution_rect).is_none(){info.missing_dimensions+=1;}
   if !fs.iter().any(|f|matches!((f.number,&f.value),(3,WireValue::Bytes(b)) if resolution_rect(b).is_some())){info.missing_tiers+=1;}
  }
  info
 }
 // Assistance never infers a source from an empty or multi-display list.
 fn assist_source(&self)->bool{
  self.screen_count==1 && self.current_on_zero && self.single_stream()
 }
 fn explicit_physical_zero(&self)->bool{
  self.screen_count==1 && self.missing_type==0 && self.missing_track==0 &&
   self.current_on_zero && self.single_stream()
 }
 fn single_stream(&self)->bool{
  !self.malformed && !self.invalid_ids && self.other_tracks==0 && self.screen_types.iter().all(|t|*t==0) &&
   (self.screen_count==0 || (self.track_zero==1 && (self.screen_count==1 || self.current_on_zero)))
 }
 fn defaults_with_secondary_track(&self) -> bool {
  self.screen_count == 2 && self.missing_type == 2 && self.has_current &&
   self.current_on_zero && self.track_zero == 1 && self.other_tracks == 1
 }
 fn has_defaulted_topology(&self, allow_single_primary: bool) -> bool {
  let single_primary = allow_single_primary && self.screen_count == 1;
  if (!single_primary && (self.screen_count < 2 || !self.has_current)) ||
   !self.current_on_zero || self.track_zero != 1 ||
   self.missing_dimensions != 0 || self.screen_rows.len() != self.screen_count {
   return false;
  }
  let mut tracks = [false; MAX_SCREENS];
  let mut primary = None;
  for row in &self.screen_rows {
   let kind = row.screen_type.unwrap_or(0);
   if !(0..=2).contains(&kind) { return false; }
   match row.primary {
    None | Some(0) => {}
    Some(1) if kind == 0 && primary.is_none() => primary = Some(row.screen_type.is_none()),
    _ => return false,
   }
   let track = row.track.unwrap_or(0);
   if track == -1 { continue; }
   let Some(seen) = usize::try_from(track).ok().and_then(|index| tracks.get_mut(index)) else {
    return false;
   };
   if *seen { return false; }
   *seen = true;
  }
  primary == Some(true)
 }
}
fn parse_builtin_type(d:&[u8])->Option<u64>{num(d,13).filter(|v|*v<=2)}
fn screen_dpr(d:&[u8])->Option<f64>{fixed64(d,8).filter(|v|v.is_finite()&&*v>0.0&&*v<=16.0)}
fn dpi_entry(v:u64)->Option<i64>{let x=v as u32 as i32;(1..=10000).contains(&x).then_some(x as i64)}
fn parse_dpi_scale(d:&[u8])->Option<Value>{let fs=fields(d).ok()?;let mut current=None;let mut recommended=None;let mut dpis:Vec<i64>=vec![];for f in fs{match(f.number,f.value){(1,WireValue::Varint(v))=>current=dpi_entry(v),(2,WireValue::Varint(v))=>recommended=dpi_entry(v),(3,WireValue::Varint(v))=>{if dpis.len()<64{if let Some(x)=dpi_entry(v){dpis.push(x)}}},(3,WireValue::Bytes(b))=>{let mut off=0;while off<b.len()&&dpis.len()<64{match crate::protocol::varint(b,&mut off){Ok(v)=>{if let Some(x)=dpi_entry(v){dpis.push(x)}},Err(_)=>break}}},_=>{}}}Some(json!({"currentDpi":current,"recommendedDpi":recommended,"dpis":dpis}))}
struct Change{screen_type:Option<u64>,scale_seq:Option<u64>,registration_seq:Option<u64>,registration_ack:Option<bool>,id:u64,kind:&'static str,generation:u64,capture_generation:u64,sent:bool,reported:bool,frame:bool,matched:bool,target:Option<(u64,u64)>,began:Instant,error:Option<&'static str>}
struct PrivacyTransition { mode:u64, old:u64, screens:Vec<u64>, began:Instant }
struct MacSuperRequest {
 seq:u64, generation:u64, enter:bool, began:Instant,
 previous_primary:Option<u64>, candidate_primary:Option<u64>,
}
#[derive(Default,PartialEq)]
enum MacFallback {
 #[default] Available,
 // A failed RPC cannot establish a new physical target.
 PreviousPrimary(Option<u64>),
 Attempted,
}
impl Change {
 fn terminal_switch_error(&self)->Option<&'static str>{
  if self.kind!="switch"{return None}
  let error=self.error?;
  match error{
   "super_screen_rejected"|"screen_switch_report_or_frame_timeout"|"video_track_registration_rejected"|
   "screen_removed"|"display_send_incomplete"=>Some(error),
   "screen_track_not_negotiated" if self.began.elapsed()>=Duration::from_secs(2)=>Some(error),
   _=>None,
  }
 }
}
#[derive(Debug,PartialEq)]
pub struct FallbackSwitch{pub id:u64,pub seq:u64,pub epoch:u64,pub packet:Vec<u8>}
#[derive(Default)]pub struct AdvancedControls{
 // A partial list can disable display commands without revoking single-stream input.
 basic_input_only:bool, mapping_uncertain:bool, inventory_summary:Option<MacInventory>,
 first_inventory_anomaly:Option<Value>, inventory_reason:&'static str, inventory_blocked:bool,
 inventory_read_only:bool, rejected_inventories:u64, last_inventory_rejection:Option<&'static str>,
 interrupted_screen:Option<(u64,u64)>,
 // Both survive rejected lists, which clear the selectable rows and capture.
 pending_capture:Option<u64>, known_virtual_ids:std::collections::BTreeSet<u64>,
 mac_super_pending:Option<MacSuperRequest>, mac_super_restored_primary:Option<u64>,
 privacy_transition:Option<PrivacyTransition>,screens:Vec<Value>,current:Option<u64>,capture:Option<u64>,inventory_received:bool,generation:u64,capture_generation:u64,rejected:u64,epoch:u64,sequence:u64,change:Option<Change>,report_error:Option<Value>,capture_config_response:Option<Value>,message_fields:std::collections::BTreeMap<u32,u64>,mac_target:bool,mac_multi:bool,mac_assist:bool,mac_removal_origin:Option<u64>,conflicting_track:bool,screen_fallback:Option<Value>,fallback:MacFallback,pub(crate) virtual_ops:crate::virtual_display::VirtualDisplayOps}
fn physical_screen(s:&Value)->bool{s["screenType"].as_u64()==Some(0)}
fn mac_selectable_screen(s:&Value)->bool{matches!(s["screenType"].as_u64(),Some(0..=2))}
impl AdvancedControls{
 pub fn set_mac_target(&mut self,mac:bool){self.mac_target=mac;}
 pub fn set_mac_assist(&mut self,enabled:bool){self.mac_assist=enabled;}
 pub fn set_mac_multi(&mut self,enabled:bool){self.mac_multi=enabled;}
 pub fn waiting_for_mac_super(&self)->bool{self.mac_super_pending.is_some()}
 pub fn mac_topology_ready(&self)->Result<(),&'static str>{
  if self.mac_assist{return Err("mac_desktop_only")}
  if self.waiting_for_mac_super(){return Err("super_screen_pending")}
  if self.virtual_ops.pending(){return Err("virtual_display_pending")}
  if self.basic_input_only{return Err("screen_report_required")}
  Ok(())
 }
 pub fn begin_mac_virtual(&mut self,op:&crate::virtual_display::VirtualOpRequest,seq:u64,inventory:Option<u64>)->Result<(),&'static str>{
  self.mac_topology_ready()?;
  if !self.mac_target||self.mac_multi||self.mac_assist{return Err("mac_desktop_only")}
  if !op.create&&inventory!=Some(self.generation){return Err("virtual_display_inventory_changed")}
  if !op.create&&op.id==self.active_id()&&self.mac_primary().is_none(){return Err("virtual_display_physical_required")}
  let origin=op.id.filter(|id|self.active_id()==Some(*id));
  self.virtual_ops.begin(op,seq,&self.screens,self.super_screen_active(),self.input_blocked())?;
  self.mac_removal_origin=origin;
  Ok(())
 }
 pub fn watch_privacy(&mut self,mode:u64,previous:Option<u64>){
  self.privacy_transition=None;
  if mode!=3 && previous!=Some(3){return}
  if let Some(old)=self.active_id(){
   let screens:Vec<_>=self.screens.iter().filter_map(|s|s["id"].as_u64()).collect();
   if screens.contains(&old){self.privacy_transition=Some(PrivacyTransition{mode,old,screens,began:Instant::now()});}
  }
 }
 // Follow only a host-confirmed replacement already mapped to the single negotiated track.
 pub fn follow_privacy(&mut self,mode:Option<u64>)->Option<u64>{
  let pending=self.privacy_transition.as_ref()?;
  if pending.began.elapsed()>=Duration::from_secs(10){self.privacy_transition=None;return None}
  let id=self.current?;
  if mode!=Some(pending.mode)||self.capture.is_some_and(|c|c!=id)||pending.screens.contains(&id)||
     self.screens.iter().any(|s|s["id"]==pending.old)||
     self.screens.iter().filter(|s|!pending.screens.contains(&s["id"].as_u64().unwrap_or(u64::MAX))).count()!=1||
     self.screens.iter().filter(|s|s["videoTrackIndex"]==0).count()!=1||
     !self.screens.iter().any(|s|s["id"]==id&&s["videoTrackIndex"]==0){return None}
  self.privacy_transition=None;
  self.begin(id,"transport",None);
  self.mark_sent(true);
  Some(self.epoch)
 }
 // Called under the display lock on both CONTROL and TEXT. Publish to the
 // decoder before an RTP reader can obtain the new epoch.
 pub fn observe_channel(&mut self,d:&[u8],data_only:bool,begin_epoch:impl FnOnce(u64)){
  let before=self.epoch;
  self.observe(d);
  if self.mac_target && !self.mac_multi && !data_only && self.epoch!=before{begin_epoch(self.epoch);}
 }
 pub fn observe(&mut self,d:&[u8]){
  let ambiguous=self.mac_track_ambiguous();
  let uncertain=ambiguous||self.mapping_uncertain;
  let epoch=self.epoch;
  if let Ok(fields)=fields(d){for f in fields{if (3..=28).contains(&f.number){*self.message_fields.entry(f.number).or_default()+=1;}}}
  if self.parse(d).is_err(){self.rejected+=1;}
  self.reconcile_report();
  let now_ambiguous=self.mac_track_ambiguous();
  if !ambiguous && now_ambiguous{
   self.last_inventory_rejection=Some("screen_track_ambiguous");
   self.rejected_inventories+=1;
  }
  // Frames rendered while routing was ambiguous cannot acknowledge recovery,
  // even when the next mapping uses the same ID. A switch owns its own epoch.
  if uncertain && self.inventory_received && !self.mac_multi && self.epoch==epoch &&
     !now_ambiguous && self.change.as_ref().is_none_or(|c|c.kind=="transport"){
   if let Some(id)=self.active_id(){self.begin(id,"transport",None);self.mark_sent(true);}
  }
 }
 fn observe_capture(&mut self,id:u64){
  // A capture can precede its inventory, including a row filtered from the
  // previous list. A second capture alone cannot confirm the new mapping.
  if self.mac_target && !self.mac_multi &&
     (self.pending_capture.is_some() || self.active_id().is_some_and(|active|active!=id)){
   self.pending_capture=Some(id);
  }else if !self.screens.iter().any(|s|s["id"]==id){return}
  self.capture=Some(id);
  self.capture_generation+=1;
 }
 fn mac_track_ambiguous(&self)->bool{
  if !self.mac_target||self.mac_multi{return false}
  if self.pending_capture.is_some(){return true}
  if !self.inventory_received{return false}
  if self.inventory_summary.as_ref().is_some_and(|i|i.track_zero>1){return true}
  let Some(active)=self.active_id() else{return false};
  let mut mapped=self.screens.iter().filter(|s|s["videoTrackIndex"]==0);
  self.conflicting_track || mapped.next().is_none_or(|s|s["id"]!=active) || mapped.next().is_some()
 }
 fn stable_stream(&self)->bool{
  !self.mac_multi && !self.waiting_for_mac_super() && self.virtual_ops.removing_id().is_none() &&
   self.change.as_ref().is_none_or(|c|c.sent&&c.reported&&(c.frame||c.kind=="transport")&&c.error.is_none())
 }
 fn basic_input_available(&self) -> bool {
  self.stable_stream() && !matches!(self.active_screen(), Some((_, 1 | 2)))
 }
 fn can_use_single_stream(&self)->bool{
  self.basic_input_available() &&
   self.inventory_summary.as_ref().is_some_and(|info| if self.mac_assist { info.assist_source() } else { info.single_stream() })
 }
 // Capture the wire summary here, before a later Message 7 can replace it
 // between two UI samples. No screen identifiers or names cross this path.
 fn record_inventory(&mut self,error:Option<&'static str>){
  self.inventory_reason=error.unwrap_or_else(||if self.mac_track_ambiguous(){"screen_track_ambiguous"}else{""});
  self.inventory_blocked=self.input_blocked();
  if self.first_inventory_anomaly.is_none() && !self.inventory_reason.is_empty(){
   self.first_inventory_anomaly=Some(json!({"summary":self.inventory_summary,
    "reason":self.inventory_reason,"blocked":self.inventory_blocked}));
  }
 }
 pub fn inventory_diagnostics(&self)->Value{
  json!({"firstInventoryAnomaly":self.first_inventory_anomaly,"inventorySummary":self.inventory_summary,
   "inventoryReason":self.inventory_reason,"inventoryBlocked":self.inventory_blocked,"inventoryGeneration":self.generation})
 }
 fn reject_inventory(&mut self,err:&'static str){
     if let Some(request)=self.mac_super_pending.as_mut(){request.candidate_primary=None;}
     self.last_inventory_rejection=Some(err);
     // Repeated loginwindow updates must not invalidate queued keys or tear
     // down a held button. Only unsafe interruptions advance the input fence.
     // An empty follow-up cannot clear a real routing conflict. Conversely a
     // malformed envelope before the first usable single stream is not a latch.
     self.mapping_uncertain|=err=="screen_type_missing" || (self.mac_assist && err!="screen_geometry_missing") ||
      !self.stable_stream() || self.mac_track_ambiguous() ||
      self.inventory_summary.as_ref().is_some_and(|i|i.screen_count>0 && !i.single_stream());
     // loginwindow can omit all geometry. Only an explicit physical track 0
     // matching current may recover a latched conflict without a full list.
     // This never confirms a switch, changes topology or authorizes old frames.
     let rebind=self.mapping_uncertain && self.pending_capture.is_none() && err=="screen_geometry_missing" &&
      self.can_use_single_stream() && !self.virtual_ops.pending() &&
      self.change.as_ref().is_none_or(|c|c.kind=="transport") &&
      self.inventory_summary.as_ref().is_some_and(MacInventory::explicit_physical_zero);
     let bind_id=self.inventory_summary.as_ref().filter(|_|rebind).map(|i|i.current_id)
      .filter(|id|!self.basic_input_only || self.change.as_ref().is_none_or(|c|c.id!=*id));
     // A correct track never excuses malformed wire data, names or geometry.
     let compatible=!self.mac_assist || err=="screen_geometry_missing";
     self.basic_input_only=compatible && (rebind || (!self.mapping_uncertain && self.can_use_single_stream()));
     if !self.basic_input_only{self.rejected_inventories+=1;}
     // A completed mapping may continue to render while no screens are selectable.
     // Never bypass a pending switch, primary fallback, removal or super-screen RPC.
     self.inventory_read_only=self.stable_stream();
     let origin=self.active_screen();
     if self.inventory_read_only {
      // Remember identity only for recovery. Absolute input on a partial list
      // uses the live stream without a screen_id, never a stale selection.
      self.interrupted_screen=origin;
      // We discard capture below. A previously matching Message 8 must not
      // turn into a conflicting newer capture when the same mapping returns.
      if let Some(c)=self.change.as_mut(){
       if c.kind=="switch"&&self.capture==Some(c.id){c.capture_generation=self.capture_generation;}
      }
     } else {
      if !self.mac_multi && self.change.as_ref().is_none_or(|c|c.kind!="switch") {
       if let Some((id,1|2))=origin{self.begin(id,"switch",None);}
      }
      self.screen_fallback=None;
      if let Some(c)=self.change.as_mut(){c.reported=false;c.frame=false;c.matched=false;c.error=Some("screen_removed");}
     }
     self.screens.clear();self.current=None;self.capture=None;self.inventory_received=false;
     self.generation+=1;
     if let Some(id)=bind_id{
      self.begin(id,"transport",None);
      self.mark_sent(true);
     }
     self.record_inventory(Some(err));
 }
 fn parse(&mut self,d:&[u8])->Result<(),&'static str>{
  let packet=fields(d).inspect_err(|&err|{
   // A truncated length or oversized envelope can fail before parse_screens.
   // Identify the first payload tag after the optional sequence and timestamp.
   let mut pos=0;
   let mut tag=crate::protocol::varint(d,&mut pos).ok();
   for header in [8,16]{
    if tag==Some(header)&&crate::protocol::varint(d,&mut pos).is_ok(){
     tag=crate::protocol::varint(d,&mut pos).ok();
    }
   }
   if self.mac_target&&tag==Some(7<<3|2){
    self.inventory_summary=Some(MacInventory{malformed:true,..Default::default()});
    self.reject_inventory(err);
   }
  })?;
  for f in packet{
  if f.number==7 {
   if self.mac_target{
    self.inventory_summary=match &f.value{
     WireValue::Bytes(p)=>Some(MacInventory::inspect(p)),
     _=>Some(MacInventory{malformed:true,..Default::default()}),
    };
   }
   let result=match f.value {
    WireValue::Bytes(p)=>self.parse_screens(p),
    _ if self.mac_target=>Err("screen_invalid_wire"),
    _=>continue,
   };
   if let Err(err)=result{
    if self.mac_target{self.reject_inventory(err);}
    return Err(err);
   }
   if self.mac_target{
    self.virtual_ops.observe_inventory(&self.screens);
    self.record_inventory(None);
   }
   continue;
  }
  let WireValue::Bytes(p)=f.value else{continue};match f.number{
  12=>{fields(p)?;self.report_error=Some(json!({"revision":self.message_fields.get(&12),"action":num(p,1),"errorCode":num(p,2).map(|v|v as u32 as i32),"typeValue":num(p,4).map(|v|v as u32 as i32)}));},19=>{fields(p)?;self.capture_config_response=Some(json!({"requestSeq":num(p,1).map(|v|v as i64),"configFlag":num(p,2).map(|v|v as i64),"errorCode":num(p,3).map(|v|v as u32 as i32)}));},8=>{fields(p)?;if num(p,1).unwrap_or(0)==0{let id=num(p,2).unwrap_or(0);self.observe_capture(id);}},22=>{if let Some(c)=self.change.as_mut(){if c.registration_seq.is_some()&&blob(p,1).and_then(|h|num(h,1))==c.registration_seq{if let Some(r)=blob(p,11){fields(r)?;c.registration_ack=Some(num(r,1).unwrap_or(0)==0);}}}},_=>{}
 }}
 if self.mac_target{self.virtual_ops.observe_rpc(d,&self.screens);}
 Ok(())}
 fn active_screen(&self)->Option<(u64,u64)>{
  if self.interrupted_screen.is_some(){return self.interrupted_screen}
  let id=self.active_id()?;
  let kind=self.screens.iter().find(|s|s["id"]==id)?["screenType"].as_u64()?;
  Some((id,kind))
 }
 fn parse_screens(&mut self,p:&[u8])->Result<(),&'static str>{
   let mut default_physical=false;
   if let Some(info)=&self.inventory_summary{
    if info.screen_count>MAX_SCREENS{return Err("screen_inventory_limit")}
    if info.malformed{return Err("screen_invalid_wire")}
    if info.invalid_ids{return Err("screen_id_invalid_or_duplicate")}
    if self.mac_assist && (self.mac_multi || !info.assist_source()){return Err("screen_track_invalid")}
   }
   let current=num(p,2).unwrap_or(0);
    let previous_active = self.active_screen();
    let allow_restored_primary = self.mac_super_restored_primary == Some(current) ||
     self.mac_super_pending.as_ref().is_some_and(|request| !request.enter);
    // A complete, consistent inventory can establish a physical primary
    // using the proto3 default. Positive tracks never route the single stream.
    let defaulted_topology = self.mac_target && !self.mac_multi && !self.mac_assist &&
     self.inventory_summary.as_ref().is_some_and(|info| info.has_defaulted_topology(allow_restored_primary));
    // Single-window mode negotiates only track zero. A second display using
    // another track does not add a route when both types were omitted and the
    // reported current display is the unique match for track zero.
    let default_with_secondary = self.mac_target && !self.mac_assist && !defaulted_topology && self.basic_input_available() &&
     !self.virtual_ops.pending() && self.change.as_ref().is_none_or(|c| c.kind == "transport") &&
     self.capture.is_none_or(|id| id == current) &&
     self.inventory_summary.as_ref().is_some_and(MacInventory::defaults_with_secondary_track);
   let mut screens=vec![];let mut ids=std::collections::BTreeSet::new();for f in fields(p)?{if let(1,WireValue::Bytes(s))=(f.number,f.value){if screens.len()>=MAX_SCREENS{return Err("screen_inventory_limit")};let id=num(s,1).unwrap_or(0);if id>i32::MAX as u64||!ids.insert(id){return Err("screen_id_invalid_or_duplicate")};let name=blob(s,10).map(std::str::from_utf8).transpose().map_err(|_|"screen_name_utf8")?.unwrap_or("");if name.len()>512||name.chars().any(char::is_control){return Err("screen_name_limit")};
   // Check before geometry and before either default-type path. Rejection
   // clears self.screens, so the last selectable list is not type history.
   if self.mac_target && (self.known_virtual_ids.contains(&id) || self.virtual_ops.removing_id()==Some(id) ||
       (self.waiting_for_mac_super() && self.mac_removal_origin==Some(id))) &&
      !fields(s)?.iter().any(|f|f.number==5){
    return Err("screen_type_missing")
   }
   // init_resolution is the connection snapshot, not the first advertised mode.
   let reported_initial=blob(s,6).and_then(rect);
   let current_rect=blob(s,4);
   let current_size=current_rect.and_then(rect);
   let current_empty_proto=current_rect.is_some_and(|b|b.is_empty()||
    fields(b).is_ok_and(|fs|fs.iter().all(|f|matches!((f.number,&f.value),(1..=6,WireValue::Varint(0))))));
   if self.mac_assist {
    // Accept absent/default rectangles, but never reinterpret corrupt geometry as absent.
    let row=fields(s)?;
    for tag in [4,6] {
     let mut values=row.iter().filter(|f|f.number==tag);
     if let Some(field)=values.next(){
      let WireValue::Bytes(raw)=field.value else{return Err("screen_invalid_wire")};
      if values.next().is_some(){return Err("screen_invalid_wire")}
      let dims=fields(raw)?;
      if (1..=6).any(|n|dims.iter().filter(|f|f.number==n).count()>1) ||
         dims.iter().any(|f|f.number<=6 && !matches!(f.value,WireValue::Varint(_))) ||
         (rect(raw).is_none() && !dims.iter().all(|f|matches!(f.value,WireValue::Varint(0)))) {
       return Err("screen_invalid_wire")
      }
     }
    }
   }
   // A cached initial size cannot validate a malformed current report.
   if self.mac_target && current_size.is_none() && ((current_rect.is_some() && !current_empty_proto) || reported_initial.is_none()){
    return Err("screen_geometry_missing")
   }
   let initial=self.screens.iter().find(|s|s["id"]==id).and_then(|s|s.get("initial")).filter(|s|s.is_object()).cloned().or(reported_initial);let geometry=initial.clone().or_else(||current_size.clone()).ok_or("screen_geometry_missing")?;let track=num(s,12).unwrap_or(0)as i64;if !(-1..MAX_SCREENS as i64).contains(&track){return Err("screen_track_invalid")};
    let resolutions=screen_resolutions(s,self.mac_target);let mut screen_type=parse_screen_type(s);
    if defaulted_topology && screen_type.is_none() {
     screen_type = Some(0);
    }else if self.mac_target&&id==current&&screen_type.is_none()&&!fields(s)?.iter().any(|f|f.number==5){
     // A partial inventory only establishes basic input on the current stream.
      let single_default = self.can_use_single_stream() &&
       self.inventory_summary.as_ref().is_some_and(|i| i.screen_count == 1);
      if !single_default && !default_with_secondary {
      return Err("screen_type_missing")
     }
     screen_type=Some(0);
     default_physical=true;
    }
    let dpr=screen_dpr(s);let dpi=blob(s,9).and_then(parse_dpi_scale);let builtin=parse_builtin_type(s);
    screens.push(json!({"id":id,"name":name,"primary":num(s,7).unwrap_or(0)==1,"native":geometry,"initial":initial,"currentResolution":current_size,"fps":num(s,2),"resolutionType":num(s,11).filter(|v|*v<=4),"profileDimensionsReported":blob(s,4).is_some_and(|r|[3,4,5,6].iter().all(|f|num(r,*f).is_some_and(|v|(1..=32768).contains(&v)))),"videoTrackIndex":track,"resolutions":resolutions,"screenType":screen_type,"dpr":dpr,"dpiScale":dpi,"builtinScreenType":builtin}));}}
   // In single-window mode only track zero was negotiated. Count all active
   // tracks before filtering unsupported screen types.
    let conflicting_track=self.mac_target&&!self.mac_multi&&!defaulted_topology&&!default_with_secondary&&screens.iter().any(|s|
    (!mac_selectable_screen(s)&&s["videoTrackIndex"]==0) || s["videoTrackIndex"].as_i64().is_some_and(|t|t>0));
   if self.mac_target{
    // Filtering a still-listed target must never look like a confirmed removal.
    let removing=if self.waiting_for_mac_super(){self.mac_removal_origin}else{self.virtual_ops.removing_id()};
    if screens.iter().any(|s|!mac_selectable_screen(s)&&(s["id"]==current||removing.is_some_and(|id|s["id"]==id))){
     return Err("screen_current_filtered")
    }
    screens.retain(mac_selectable_screen);
   }
   if screens.is_empty(){return Err("screen_inventory_empty")}
   let removed_virtual=previous_active.filter(|(id,kind)|self.mac_target&&matches!(kind,1|2)&&
    !screens.iter().any(|s|s["id"]==*id&&s["screenType"]==*kind)).map(|(id,_)|id);
   let removed_request=self.change.as_ref().filter(|c|self.mac_target&&c.kind=="switch"&&c.id==current&&!ids.contains(&current));
   let current_valid=screens.iter().any(|s|s["id"]==current);
   if !current_valid&&removed_virtual!=Some(current)&&removed_request.is_none(){return Err("screen_current_not_in_inventory")}
   let partial_physical=self.mac_target && self.inventory_summary.as_ref()
    .is_some_and(|i|i.screen_count==1 && i.screen_types==[0] && i.missing_dimensions!=0);
   if partial_physical && !self.can_use_single_stream(){return Err("screen_geometry_missing")}
   let basic=self.mac_assist || default_physical || partial_physical;
   // A transport epoch fences frames, but must not pin a retired login screen.
   let retired=self.mac_target&&!self.mac_multi&&self.change.as_ref()
    .is_some_and(|c|c.kind=="transport"&&!screens.iter().any(|s|s["id"]==c.id));
   let rebind_defaulted = defaulted_topology && self.change.as_ref().is_none_or(|c| c.kind == "transport");
   let replaced=(self.inventory_read_only||self.basic_input_only||basic||retired||rebind_defaulted)&&self.change.as_ref().is_none_or(|c|c.kind!="switch")&&
    previous_active.is_some_and(|(id,kind)|id!=current||
     !screens.iter().any(|s|s["id"]==id&&s["screenType"]==kind));
    let capture_confirmed = self.pending_capture==Some(current) && current_valid && !conflicting_track &&
     self.inventory_summary.as_ref().is_some_and(|i|i.current_on_zero && i.track_zero==1);
    let rebind = (capture_confirmed && self.change.as_ref().is_none_or(|c|c.kind!="switch")) ||
     replaced || (rebind_defaulted && !self.inventory_received) ||
     (default_with_secondary && (!self.basic_input_only || !self.inventory_received));
    if rebind&&removed_virtual.is_none()&&(conflicting_track||
    screens.iter().filter(|s|s["videoTrackIndex"]==0).count()!=1||
    !screens.iter().any(|s|s["id"]==current&&s["videoTrackIndex"]==0)){
    return Err("screen_track_invalid")
   }
   self.inventory_read_only=false;
   self.mapping_uncertain=false;
   self.basic_input_only=basic;
   self.conflicting_track=conflicting_track;
   self.interrupted_screen=None;
   if capture_confirmed{self.capture=self.pending_capture.take();}
   if self.mac_target{
    self.known_virtual_ids.extend(screens.iter()
     .filter(|s|matches!(s["screenType"].as_u64(),Some(1|2))).filter_map(|s|s["id"].as_u64()));
   }
   let inferred=(defaulted_topology && screens.len()==1).then_some(current);
   if let Some(request)=self.mac_super_pending.as_mut().filter(|r|!r.enter){
    request.candidate_primary=inferred;
   }else if inferred!=self.mac_super_restored_primary{
    self.mac_super_restored_primary=None;
   }
   self.screens=screens;
   self.current=current_valid.then_some(current);
   self.inventory_received=true;
   self.generation+=1;
   if self.capture.is_some_and(|id|!self.screens.iter().any(|s|s["id"]==id)){self.capture=None;}
   // Hot unplug can happen on the initial virtual desktop or after a mode change.
   // Retain the new primary for recovery, never infer success from that same report.
   // Independent render slots recover through Streams, never through track zero.
   if let Some(id)=removed_virtual.filter(|_|!self.mac_multi&&self.change.as_ref().is_none_or(|c|c.kind!="switch")){
    self.begin(id,"switch",None);
    if let Some(c)=self.change.as_mut(){c.sent=true;c.error=Some("screen_removed");}
    }else if rebind{
    // The restored list points at a different source. Require a frame from
    // the new epoch before it can receive input.
    self.begin(current,"transport",None);
    self.mark_sent(true);
   }
   Ok(())
 }
 fn reconcile_report(&mut self){if self.inventory_read_only{return}let Some(c)=self.change.as_mut()else{return};if !c.sent{return;}let Some(s)=self.screens.iter().find(|s|s["id"]==c.id)else{c.reported=false;c.error=Some("screen_removed");return};if c.kind!="switch"{return;}if c.registration_ack==Some(false){c.reported=false;c.frame=false;c.error=Some("video_track_registration_rejected");return;}let fresh_capture=self.capture_generation>c.capture_generation&&self.capture==Some(c.id);let unique=self.screens.iter().filter(|s|s["videoTrackIndex"]==0).count()==1;if self.mac_target {
   // Mapping can change again during a hotplug. Never reuse a frame from
   // before a conflicting report, even when a later report reuses the ID.
   if c.error==Some("screen_removed"){return;}
   if s["screenType"].as_u64()!=c.screen_type || (self.fallback==MacFallback::Attempted && !c.frame && self.screen_fallback.is_some() &&
       (s["primary"]!=true || self.screens.iter().filter(|row|row["primary"]==true&&physical_screen(row)).count()!=1)){
    c.reported=false;c.frame=false;c.matched=false;c.error=Some("screen_removed");return;
   }
   let mapped=unique && !self.conflicting_track && self.pending_capture.is_none() && s["videoTrackIndex"]==0;
   if c.reported && (!mapped || (self.capture_generation>c.capture_generation && self.capture!=Some(c.id))) {
    c.reported=false;c.frame=false;c.matched=false;c.error=Some("screen_removed");return;
   }
   if mapped && self.generation>c.generation && (self.capture_generation==c.capture_generation || fresh_capture) {
    c.reported=true;
   }else if self.generation>c.generation && s["videoTrackIndex"].as_i64().is_some_and(|i|i>0) {
    c.error=Some("screen_track_not_negotiated");
   }
   return;
  }
  let fresh_mapping=self.generation>c.generation&&(self.current==Some(c.id)||unique);if s["videoTrackIndex"]==0&&(fresh_capture||fresh_mapping){c.reported=true;}else if(fresh_capture||fresh_mapping)&&s["videoTrackIndex"].as_i64().is_some_and(|i|i>0){c.error=Some("screen_track_not_negotiated");}}
 pub fn multi_inventory(&self)->Value{
  // A reused ordinary ID must not map a super screen into a multi-video slot.
  let mut display=self.snapshot();
  if self.mac_multi{if let Some(rows)=display["screens"].as_array_mut(){rows.retain(|row|row["screenType"]!=2);}}
  display
 }
 // Only the reported inventory establishes super-screen membership.
 pub fn super_screen_active(&self)->bool{self.screens.iter().any(|s|s["screenType"]==2)}
 pub fn active_id(&self)->Option<u64>{if let Some(c)=&self.change{if self.mac_target&&!self.screens.iter().any(|s|s["id"]==c.id){return None;}return if c.kind=="switch"{c.reported.then_some(c.id)}else{Some(c.id)}}
  // The host can publish the next capture before dropping the old row. Keep the
  // disappearing source pinned until a switch owns the mapping or the RPC fails.
  if let Some(id)=self.mac_removal_origin{
   if self.virtual_ops.removing_id()==Some(id)||self.waiting_for_mac_super(){return Some(id)}
  }
  self.capture.or(self.current)
 }
 pub fn resolution_target(&self,native:bool)->Result<(u64,Value),&'static str>{let id=self.active_id().ok_or("screen_report_required")?;let s=self.screens.iter().find(|s|s["id"]==id).ok_or("screen_removed")?;let size=s.get(if native{"initial"}else{"currentResolution"}).filter(|s|s.is_object()).ok_or(if native{"screen_initial_size_unknown"}else{"screen_current_size_unknown"})?;Ok((id,size.clone()))}
 pub fn epoch(&self)->u64{self.epoch}
 // A verified replacement reader keeps the selected screen and request state,
 // but no prior frame may authorize input for the replacement stream.
 pub fn transport_restart(&mut self)->u64{if self.change.is_none(){if let Some(id)=self.capture.or(self.current){self.begin(id,"transport",None);if let Some(c)=self.change.as_mut(){c.sent=true;}return self.epoch}}self.epoch+=1;if let Some(c)=self.change.as_mut(){c.frame=false;c.matched=false;}self.epoch}
 // Restore only a host-reported pre-connection/current physical-mode mismatch.
 pub fn initial_restorations(&self)->Option<Vec<(u64,Value)>>{
  if !self.inventory_received||self.screens.iter().any(|s|!s["initial"].is_object()||!s["currentResolution"].is_object()){return None;}Some(self.screens.iter().filter_map(|s|{let initial=s.get("initial").filter(|v|v.is_object())?;let current=s.get("currentResolution").filter(|v|v.is_object())?;["width","height","logicalWidth","logicalHeight"].iter().any(|k|initial[*k]!=current[*k]).then(||(s["id"].as_u64().unwrap(),initial.clone()))}).collect())
 }
 pub fn begin_initial_restoration(&mut self,id:u64){self.begin(id,"preserve",None);}

 pub fn accepts_media(&self)->bool{self.change.as_ref().is_none_or(|c|c.kind!="switch"||(c.sent&&c.reported))}
 pub fn needs_single_stream_frame(&self)->bool{
  self.mac_target && !self.mac_multi && (self.basic_input_only || (!self.mac_assist && !self.inventory_received))
 }
 // Peer input and the Mac heartbeat share this gate. The decoder rechecks
 // the live Surface and its epoch while obtaining the presented-frame count.
 pub fn peer_input_blocked(&self,rendered:impl FnOnce(u64)->bool)->bool{
  self.input_blocked() || (self.needs_single_stream_frame() && !rendered(self.epoch))
 }
 pub fn input_current(&self,command:&Value)->bool{
  !self.mac_target||self.mac_multi||
   (command["displayEpoch"].as_u64()==Some(self.epoch)&&
    command["rejectedInventories"].as_u64()==Some(self.rejected_inventories))
 }
 pub fn input_blocked(&self)->bool{
  (self.mac_target && (((self.mac_assist||self.generation>0)&&!self.inventory_received&&!self.basic_input_only) ||
    self.mac_track_ambiguous() || self.waiting_for_mac_super() ||
    self.virtual_ops.removing_id().is_some_and(|id|self.active_id()==Some(id)))) ||
    self.change.as_ref().is_some_and(|c|!c.sent||!c.reported||!c.frame)
 }
 fn begin(&mut self,id:u64,kind:&'static str,target:Option<(u64,u64)>){if kind!="transport"{self.privacy_transition=None;}self.epoch+=1;let screen_type=self.screens.iter().find(|s|s["id"]==id).and_then(|s|s["screenType"].as_u64());self.change=Some(Change{screen_type,scale_seq:None,registration_seq:None,registration_ack:None,id,kind,generation:self.generation,capture_generation:self.capture_generation,sent:false,reported:kind!="switch",frame:false,matched:false,target,began:Instant::now(),error:None});}
 pub fn begin_resolution(&mut self,id:u64,w:u64,h:u64){self.begin(id,"resolution",Some((w,h)));}
 pub fn begin_stream_scale(&mut self,id:u64,w:u64,h:u64){self.begin(id,"stream_scale",Some((w,h)));}
 pub fn stream_scale_source(&self)->Option<(u32,u32)>{let id=self.active_id()?;let s=self.screens.iter().find(|s|s["id"]==id)?;let size=s.get("currentResolution").filter(|v|v.is_object()).or_else(||s.get("initial").filter(|v|v.is_object()))?;Some((u32::try_from(size["width"].as_u64()?).ok()?,u32::try_from(size["height"].as_u64()?).ok()?))}
 pub fn set_stream_scale_seq(&mut self,seq:u64){if let Some(c)=self.change.as_mut(){c.scale_seq=Some(seq)}}
 pub fn stream_scale_seq(&self)->Option<u64>{self.change.as_ref().and_then(|c|c.scale_seq)}
 pub fn is_stream_scale(&self)->bool{self.change.as_ref().is_some_and(|c|c.kind=="stream_scale")}
 fn arm_switch(&mut self,id:u64)->(u64,Vec<u8>){self.begin(id,"switch",None);self.sequence+=1;let seq=4_000_000+self.sequence;if let Some(c)=self.change.as_mut(){c.registration_seq=Some(seq+100_000);}let mut action=vec![];crate::wire::int(1,8,&mut action);crate::wire::bytes(2,json!({"screen_id":id}).to_string().as_bytes(),&mut action);(seq,crate::wire::envelope(seq,3,&action))}
 fn reported_primary(&self)->Option<u64>{
  if self.basic_input_only{return None}
  let mut primary=self.screens.iter().filter(|s|s["primary"]==true&&physical_screen(s));
  let id=primary.next()?["id"].as_u64()?;
  primary.next().is_none().then_some(id)
 }
 pub fn mac_primary(&self)->Option<u64>{
  let id=self.reported_primary()?;
  if self.mac_super_pending.as_ref().is_some_and(|r|r.candidate_primary==Some(id)&&r.previous_primary!=Some(id)){
   return None
  }
  Some(id)
 }
 // A removed switch target leaves no selected screen. Check the wire
 // mapping directly, since mac_track_ambiguous needs a selection.
 fn unique_mac_route(&self)->bool{
  self.inventory_received && !self.conflicting_track && self.pending_capture.is_none() &&
   self.current.is_some_and(|id|self.capture.is_none_or(|capture|capture==id)) &&
   self.inventory_summary.as_ref().is_some_and(|i|i.current_on_zero && i.track_zero==1)
 }
 fn mac_super_exit_only(&self)->bool{
  self.mac_target && !self.mac_multi && !self.mac_assist && self.mac_topology_ready().is_ok() &&
   self.inventory_received && self.screens.iter().filter(|s|s["screenType"]==2).count()==1 &&
   self.change.as_ref().and_then(Change::terminal_switch_error).is_some()
 }
 pub fn mac_super_ready(&self, enter:bool, generation:Option<u64>) -> Result<(), &'static str> {
  self.mac_topology_ready()?;
  if enter && self.mac_primary().is_none() { return Err("mac_primary_required"); }
  if self.mac_multi || self.super_screen_active()==enter || generation!=Some(self.generation) ||
     (self.input_blocked() && (enter || !self.mac_super_exit_only())) {
   return Err("display_change_in_progress");
  }
  Ok(())
 }
 pub fn mac_super_started(&mut self,seq:u64,enter:bool){
  self.mac_removal_origin=self.active_id().filter(|id|self.screens.iter().any(|s|s["id"]==*id&&s["screenType"]==2));
  self.mac_super_pending=Some(MacSuperRequest{seq,generation:self.generation,enter,began:Instant::now(),
   previous_primary:self.mac_primary(),candidate_primary:None});
  self.fallback=MacFallback::Available;
  self.screen_fallback=None;
 }
 // An RPC ACK does not establish a new capture. Require a fresh inventory;
 // on rejection/timeout keep a working primary or re-register it once.
 pub fn resolve_mac_super(&mut self,reply:&mut Value){
  let Some(request)=self.mac_super_pending.as_ref() else{return};
  if reply["seq"]!=request.seq || reply["enter"].as_bool()!=Some(request.enter){return}
  let timed_out=request.began.elapsed()>=Duration::from_secs(15);
  if !timed_out && reply["state"]=="ok" && self.generation>request.generation && self.inventory_received &&
      self.screens.iter().filter(|s|s["screenType"]==2).count()==usize::from(request.enter) &&
      (request.enter || (self.unique_mac_route() && self.reported_primary().is_some())){
   self.mac_super_restored_primary=if request.enter{None}else{request.candidate_primary};
   self.mac_super_pending=None;
   return
  }
  if reply["state"]!="error"{
   if !timed_out{reply["state"]=json!("pending");return}
   reply["state"]=json!("error");reply["error"]=json!("super_screen_ack_timeout");
  }
  let previous=request.previous_primary;
  if request.candidate_primary.is_some(){
   // Retain only a primary verified before this exit. Its registration
   // still requires a new inventory and a frame from the fallback epoch.
   self.mac_super_restored_primary=previous.filter(|id|Some(*id)==request.candidate_primary);
   if self.mac_super_restored_primary.is_none(){self.basic_input_only=true;}
  }
  self.mac_super_pending=None;
  self.fallback=MacFallback::PreviousPrimary(previous);
  let Some(primary)=previous.filter(|id|self.mac_primary()==Some(*id)) else{return};
  if self.active_id()==Some(primary)&&!self.input_blocked(){return}
  let id=self.active_id().unwrap_or(primary);
  self.begin(id,"switch",None);
  if let Some(c)=self.change.as_mut(){c.sent=true;c.error=Some("super_screen_rejected");}
 }
 pub fn mac_display_request(&self,v:&Value,owned:bool)->Result<Value,&'static str>{
  if self.mac_assist{return Err("mac_desktop_only")}
  if self.basic_input_only{return Err("screen_report_required")}
  let id=v["screenId"].as_u64().ok_or("invalid_screen_id")?;
  let screen=self.screens.iter().find(|s|s["id"]==id).ok_or("screen_not_in_inventory")?;
  if screen["screenType"]==2&&!owned{return Err("mac_desktop_only")}
  if !v["dpiScale"].is_null(){
   if !owned{return Err("mac_desktop_only")}
   let dpi=v["dpiScale"].as_u64().filter(|n|(1..=10000).contains(n)).ok_or("invalid_dpi_scale")?;
   if ["resolutionType","width","height","logicalWidth","logicalHeight"].iter().any(|k|!v[*k].is_null())
       || !screen["dpiScale"]["dpis"].as_array().is_some_and(|list|list.iter().any(|n|*n==dpi)){
    return Err("mac_dpi_unsupported")
   }
   return Ok(json!({"screenId":id,"dpiScale":dpi}))
  }
  if v["resolutionType"]!=4{return Err("mac_resolution_tier_required")}
  if v["logicalWidth"].is_null()||v["logicalHeight"].is_null(){return Err("mac_logical_size_required")}
  let tier=self.published_resolution_tier(id,v["width"].as_u64(),v["height"].as_u64(),v["logicalWidth"].as_u64(),v["logicalHeight"].as_u64())?;
  Ok(json!({"screenId":id,"resolutionType":4,"width":tier["width"],"height":tier["height"],"logicalWidth":tier["logicalWidth"],"logicalHeight":tier["logicalHeight"]}))
 }
 pub fn prepare_switch(&mut self,v:&Value)->Result<(u64,Vec<u8>),&'static str>{self.prepare_owned_switch(v,false)}
 pub fn prepare_owned_switch(&mut self,v:&Value,owned:bool)->Result<(u64,Vec<u8>),&'static str>{self.mac_topology_ready()?;if v["confirmed"]!=true{return Err("explicit_screen_selection_required")};let id=v["id"].as_u64().filter(|id|*id<=i32::MAX as u64).ok_or("invalid_screen_id")?;if !self.screens.iter().any(|s|s["id"]==id){return Err("screen_not_in_inventory")};if self.mac_target&&!self.screens.iter().any(|s|s["id"]==id&&mac_selectable_screen(s)){return Err("mac_screen_unsupported")};

  if self.mac_target&&self.screens.iter().any(|s|s["id"]==id&&s["screenType"]==2){
   if !owned{return Err("mac_desktop_only")}
   if self.mac_primary().is_none(){return Err("mac_primary_required")}
  }
  self.screen_fallback=None;self.fallback=MacFallback::Available;Ok(self.arm_switch(id))}
 pub fn active_switch_seq(&self)->Option<u64>{self.change.as_ref().filter(|c|c.kind=="switch").and_then(|c|c.registration_seq).and_then(|seq|seq.checked_sub(100_000))}
 // Capture the generation immediately before action 8. Reports from the
 // previous source during stop / track registration cannot confirm a switch.
 pub fn start_switch_send(&mut self,seq:u64,epoch:u64)->bool{
  if self.epoch!=epoch||self.active_switch_seq()!=Some(seq){return false;}
  if self.mac_target&&self.screen_fallback.is_some()&&self.mac_primary()!=self.change.as_ref().map(|c|c.id){
   if let Some(c)=self.change.as_mut(){c.error=Some("screen_removed");}
   return false;
  }
  let Some(c)=self.change.as_mut()else{return false};
  if c.sent||c.error.is_some()||c.registration_ack==Some(false)||!self.screens.iter().any(|s|s["id"]==c.id&&(!self.mac_target||s["screenType"].as_u64()==c.screen_type)){return false;}
  c.generation=self.generation;c.capture_generation=self.capture_generation;
  true
 }
 pub fn fallback_failed_switch(&mut self)->Option<FallbackSwitch>{
  if self.fallback==MacFallback::Attempted||self.waiting_for_mac_super()||self.pending_capture.is_some(){return None}
  let c=self.change.as_ref()?;
  let requested=c.id;
  let error=c.terminal_switch_error()?;
  let fallback=self.mac_primary()?;
  if let MacFallback::PreviousPrimary(previous)=self.fallback{
   if previous!=Some(fallback)||!self.unique_mac_route(){return None}
  }
  self.fallback=MacFallback::Attempted;
  let(seq,packet)=self.arm_switch(fallback);
  let epoch=self.epoch;
  self.screen_fallback=Some(json!({"screenId":fallback,"requestedScreen":requested,"reason":error}));
  Some(FallbackSwitch{id:fallback,seq,epoch,packet})
 }
 pub fn published_resolution_tier(&self,id:u64,width:Option<u64>,height:Option<u64>,logical_width:Option<u64>,logical_height:Option<u64>)->Result<Value,&'static str>{
  if self.basic_input_only{return Err("screen_report_required")}
  let (Some(width),Some(height),Some(logical_width),Some(logical_height))=(width,height,logical_width,logical_height) else {return Err("resolution_not_published")};
  if ![width,height,logical_width,logical_height].iter().all(|v|(1..=32768).contains(v)){return Err("resolution_not_published")}
  let screen=self.screens.iter().find(|s|s["id"]==id).ok_or("screen_not_in_inventory")?;
  if self.mac_target&&!mac_selectable_screen(screen){return Err("mac_screen_unsupported")}
  let rows=screen["resolutions"].as_array().ok_or("resolution_not_published")?;
  let dim=|r:&Value,key:&str|r[key].as_u64().filter(|n|(1..=32768).contains(n));
  rows.iter().find(|r|{
   dim(r,"width")==Some(width)&&dim(r,"height")==Some(height)&&dim(r,"logicalWidth")==Some(logical_width)&&dim(r,"logicalHeight")==Some(logical_height)
  }).cloned().ok_or("resolution_not_published")
 }
 pub fn direct_switch_no_registration(&mut self){if let Some(c)=self.change.as_mut(){c.registration_seq=None;c.registration_ack=None;}}
 pub fn mark_sent(&mut self,sent:bool){if let Some(c)=&mut self.change{c.sent=sent;if !sent{c.error=Some("display_send_incomplete");}}self.reconcile_report();}
 pub fn target_size(&self)->Option<(u64,u64)>{self.change.as_ref().and_then(|c|c.target)}
 pub fn observe_frame(&mut self,new_frame:bool,size_matches:bool){
  // The latch survives until the decoder presents this binding. Another
  // empty/unsafe report in the meantime revokes the candidate.
  if new_frame && self.basic_input_only && self.change.as_ref().is_some_and(|c|c.kind=="transport"&&c.sent&&c.reported){
   self.mapping_uncertain=false;
  }
  if let Some(c)=&mut self.change{if c.sent&&c.reported&&new_frame{c.frame=true;c.matched=size_matches;if c.kind=="switch"||c.kind=="stream_scale"||size_matches{c.error=None;}}let pending=!c.frame||(c.kind!="stream_scale"&&!c.matched);if c.began.elapsed()>=Duration::from_secs(12)&&pending&&c.error.is_none(){c.error=Some(if c.kind=="switch"||c.kind=="stream_scale"{"screen_switch_report_or_frame_timeout"}else{"resolution_not_observed"});}}}
 pub fn snapshot(&self)->Value{let c=self.change.as_ref();json!({"screens":self.screens,"inventoryReceived":self.inventory_received,
 "inventoryReadOnly":self.inventory_read_only&&!self.basic_input_only,"basicInputOnly":self.basic_input_only,"trackAmbiguous":self.mac_track_ambiguous(),
 "superScreenExitOnly":self.mac_super_exit_only(),
 "firstInventoryAnomaly":self.first_inventory_anomaly,"inventoryReason":self.inventory_reason,"inventoryBlocked":self.inventory_blocked,
 "inventorySummary":self.inventory_summary,"rejectedInventories":self.rejected_inventories,"lastInventoryRejection":self.last_inventory_rejection,
 "inventoryGeneration":self.generation,"currentReported":self.current,"captureReported":self.capture,"selectedScreen":self.active_id(),"switchCommandSupported":self.inventory_received&&!self.basic_input_only,"switchCommandSent":c.is_some_and(|c|c.kind=="switch"&&c.sent),"requestedScreen":c.map(|c|c.id),"changeKind":c.map(|c|c.kind),"displayEpoch":self.epoch,"remoteSwitchConfirmed":c.filter(|c|c.kind=="switch").map(|c|c.reported),"videoFrameObserved":c.is_some_and(|c|c.frame),"resolutionMatched":c.is_some_and(|c|c.matched),"streamFrameCompatible":c.is_some_and(|c|c.kind=="stream_scale"&&c.frame),"displayPending":c.is_some_and(|c|(!c.frame||(c.kind!="stream_scale"&&!c.matched))&&c.error.is_none()),"inputBlocked":self.input_blocked(),"displayError":c.and_then(|c|c.error),"superScreenActive":self.super_screen_active(),"trackRegistrationAck":c.and_then(|c|c.registration_ack),"screenFallback":self.screen_fallback,"virtualDisplay":self.virtual_ops.snapshot(),"screenBlocker":"","touchMappingVerified":false,"privacy":{"supported":false,"requested":null,"reportedMode":null,"actualState":null,"error":null,"blocker":"Windows privacy controls remain unverified and disabled."},"reportError":self.report_error,"captureConfigResponse":self.capture_config_response,"messageFieldCounts":self.message_fields,"rejectedMessages":self.rejected})}
 pub fn command(&self,v:&Value)->Value{match v["action"].as_str(){Some("status")=>self.snapshot(),Some("privacy")=>json!({"error":"windows_privacy_protocol_unverified","sent":false,"remoteAck":null}),_=>json!({"error":"invalid_advanced_control_action","sent":false})}}
}
#[cfg(test)]mod tests{
 #[test]fn privacy_replaces_removed_screen_only_after_confirmed_unique_mapping(){
  let mut a=AdvancedControls::default();inv(&mut a,0,&[(0,1920,1080,0)]);
  a.begin_resolution(0,1920,1080);a.mark_sent(true);a.observe_frame(true,true);
  a.watch_privacy(3,Some(1));let before=a.epoch();
  inv(&mut a,7,&[(7,1920,1080,0),(8,1920,1080,-1)]);assert_eq!(a.follow_privacy(Some(3)),None);
  inv(&mut a,7,&[(7,1920,1080,-1)]);assert_eq!(a.follow_privacy(Some(3)),None);
  inv(&mut a,7,&[(7,1920,1080,0)]);assert_eq!(a.follow_privacy(Some(1)),None);
  assert!(a.follow_privacy(Some(3)).unwrap()>before);assert_eq!(a.active_id(),Some(7));
  assert!(a.accepts_media()&&a.input_blocked());a.observe_frame(true,true);assert!(!a.input_blocked());
  assert_eq!(a.follow_privacy(Some(3)),None);
  a.watch_privacy(1,Some(3));inv(&mut a,0,&[(0,1920,1080,0)]);
  assert!(a.follow_privacy(Some(1)).is_some());assert_eq!(a.active_id(),Some(0));
 }
 use super::*;fn screen(id:u64,w:u64,h:u64,t:i64)->Vec<u8>{let mut s=vec![];crate::wire::int(1,id,&mut s);let mut r=vec![];for(f,v)in[(3,w),(4,h),(5,w),(6,h)]{crate::wire::int(f,v,&mut r)}crate::wire::bytes(6,&r,&mut s);crate::wire::bytes(4,&r,&mut s);crate::wire::int(12,t as u64,&mut s);s}
 fn inv(a:&mut AdvancedControls,id:u64,rows:&[(u64,u64,u64,i64)]){let mut p=vec![];for&(id,w,h,t)in rows{crate::wire::bytes(1,&screen(id,w,h,t),&mut p)}crate::wire::int(2,id,&mut p);a.observe(&crate::wire::envelope(1,7,&p));}
 #[test]fn initial_display_guard_uses_only_original_physical_rectangles(){let mut a=AdvancedControls::default();assert!(a.initial_restorations().is_none());inv(&mut a,0,&[(0,2560,1600,0),(7,1920,1080,-1)]);assert!(a.initial_restorations().unwrap().is_empty());a.screens[1]["currentResolution"]["width"]=json!(1280);a.screens[1]["currentResolution"]["height"]=json!(720);let plans=a.initial_restorations().unwrap();assert_eq!(plans.len(),1);assert_eq!(plans[0].0,7);assert_eq!(plans[0].1["width"],1920);a.begin_initial_restoration(0);a.mark_sent(true);assert!(a.input_blocked());a.observe_frame(true,true);assert!(!a.input_blocked());a.screens[0]["initial"]=Value::Null;assert!(a.initial_restorations().is_none());}
 #[test]fn display_native_portrait_stable_ids(){let mut a=AdvancedControls::default();inv(&mut a,0,&[(0,2560,1600,0),(7,1600,2560,-1)]);assert_eq!(a.resolution_target(true).unwrap().1["width"],2560);let(_,p)=a.prepare_switch(&json!({"id":7,"confirmed":true})).unwrap();assert_eq!(num(blob(&p,3).unwrap(),1),Some(8));assert_eq!(serde_json::from_slice::<Value>(blob(blob(&p,3).unwrap(),2).unwrap()).unwrap()["screen_id"],7);a.mark_sent(true);assert!(!a.accepts_media());a.observe_frame(true,true);assert!(a.input_blocked());inv(&mut a,7,&[(7,1600,2560,0),(0,2560,1600,-1)]);assert!(a.accepts_media());assert!(a.input_blocked());a.observe_frame(true,true);assert!(!a.input_blocked());assert_eq!(a.resolution_target(true).unwrap().1["height"],2560);}
 #[test]fn replacement_transport_requires_new_epoch_frame_without_changing_screen(){let mut a=AdvancedControls::default();inv(&mut a,7,&[(7,1600,2560,0)]);let first=a.epoch();assert_eq!(a.active_id(),Some(7));let next=a.transport_restart();assert!(next>first);assert_eq!(a.active_id(),Some(7));assert!(a.input_blocked());a.observe_frame(true,true);assert!(!a.input_blocked());}
 #[test]fn display_unknown_and_stale_reports(){let mut a=AdvancedControls::default();inv(&mut a,0,&[(0,2560,1440,0),(4,1600,2560,-1)]);assert!(a.prepare_switch(&json!({"id":1,"confirmed":true})).is_err());a.prepare_switch(&json!({"id":4,"confirmed":true})).unwrap();a.mark_sent(true);inv(&mut a,0,&[(0,2560,1440,0),(4,1600,2560,-1)]);assert!(!a.accepts_media());a.change.as_mut().unwrap().began=Instant::now()-Duration::from_secs(13);a.observe_frame(false,false);assert!(a.snapshot()["displayError"].is_string());}
 #[test]fn display_initial_and_malformed_inventory(){let mut a=AdvancedControls::default();inv(&mut a,0,&[(0,2560,1600,0)]);inv(&mut a,0,&[(0,1280,800,0)]);assert_eq!(a.resolution_target(true).unwrap().1["width"],2560);inv(&mut a,0,&[(0,1920,1080,0),(0,1920,1080,0)]);let snap=a.snapshot();assert_eq!(snap["screens"].as_array().unwrap().len(),1);assert_eq!(snap["selectedScreen"],0);assert_eq!(snap["inventoryReceived"],true);assert_eq!(snap["rejectedMessages"],1);assert_eq!(a.command(&json!({"action":"privacy"}))["sent"],false);}
 #[test]fn display_requested_size_is_not_output(){let mut a=AdvancedControls::default();inv(&mut a,0,&[(0,2560,1600,0)]);a.begin_resolution(0,2560,1600);a.mark_sent(true);assert!(a.input_blocked());a.observe_frame(true,false);assert!(!a.input_blocked());assert_eq!(a.snapshot()["resolutionMatched"],false);}
 #[test]fn resolution_type_is_per_reported_screen_and_unknown_is_null(){
  let mut a=AdvancedControls::default();let mut first=screen(7,1600,2560,0);crate::wire::int(11,3,&mut first);
  let mut invalid=screen(9,1920,1080,-1);crate::wire::int(11,9,&mut invalid);
  let missing=screen(11,1280,720,-1);let mut p=vec![];
  for s in [&first,&invalid,&missing]{crate::wire::bytes(1,s,&mut p)}crate::wire::int(2,7,&mut p);
  a.observe(&crate::wire::envelope(1,7,&p));let rows=a.snapshot()["screens"].as_array().unwrap().clone();
  assert_eq!(rows[0]["resolutionType"],3);assert!(rows[1]["resolutionType"].is_null());assert!(rows[2]["resolutionType"].is_null());
  assert_eq!(rows[0]["currentResolution"]["width"],1600);assert_eq!(rows[0]["currentResolution"]["height"],2560);
  assert_eq!(rows[0]["currentResolution"]["logicalWidth"],1600);assert_eq!(rows[0]["currentResolution"]["logicalHeight"],2560);
 }
 #[test]fn profile_requires_all_four_actual_wire_dimensions(){
  let mut a=AdvancedControls::default();let mut s=vec![];crate::wire::int(1,7,&mut s);
  let mut r=vec![];crate::wire::int(5,1600,&mut r);crate::wire::int(6,2560,&mut r);
  crate::wire::bytes(4,&r,&mut s);crate::wire::bytes(6,&r,&mut s);crate::wire::int(11,3,&mut s);crate::wire::int(12,0,&mut s);
  let mut p=vec![];crate::wire::bytes(1,&s,&mut p);crate::wire::int(2,7,&mut p);a.observe(&crate::wire::envelope(1,7,&p));
  let status=a.snapshot();assert_eq!(status["screens"][0]["currentResolution"]["logicalWidth"],1600);
  assert_eq!(status["screens"][0]["profileDimensionsReported"],false);
 }
 #[test]fn direct_switch_is_opt_in_and_never_changes_multi(){assert_eq!(direct_switch_enabled(false),cfg!(feature="direct-screen-setting"));assert!(!direct_switch_enabled(true));}
 #[test]fn direct_switch_needs_fresh_mapping_and_frame(){let mut a=AdvancedControls::default();inv(&mut a,0,&[(0,1920,1080,0),(7,1600,2560,-1)]);a.prepare_switch(&json!({"id":7,"confirmed":true})).unwrap();a.direct_switch_no_registration();a.mark_sent(true);a.observe_frame(true,true);assert!(a.input_blocked());inv(&mut a,7,&[(0,1920,1080,-1),(7,1600,2560,0)]);assert!(a.input_blocked());a.observe_frame(false,false);assert!(a.input_blocked());a.observe_frame(true,true);assert!(!a.input_blocked());assert!(a.snapshot()["trackRegistrationAck"].is_null());}
 #[test]fn super_screen_state_follows_reported_inventory_only(){
  let mut a=AdvancedControls::default();inv(&mut a,0,&[(0,1920,1080,0)]);
  assert_eq!(a.snapshot()["superScreenActive"],false);
  let mut s=screen(7,2560,1600,0);crate::wire::int(5,2,&mut s);
  let mut p=vec![];crate::wire::bytes(1,&s,&mut p);crate::wire::int(2,7,&mut p);
  a.observe(&crate::wire::envelope(1,7,&p));
  assert_eq!(a.snapshot()["superScreenActive"],true);
  inv(&mut a,7,&[(7,2560,1600,0),(0,1920,1080,-1)]);
  assert_eq!(a.snapshot()["superScreenActive"],false);
 }
 #[test]fn stream_compatible_frame_does_not_claim_exact_size(){let mut a=AdvancedControls::default();inv(&mut a,7,&[(7,1600,2560,0)]);a.begin_stream_scale(7,800,1280);a.mark_sent(true);assert!(a.input_blocked());a.observe_frame(true,false);let status=a.snapshot();assert_eq!(status["streamFrameCompatible"],true);assert_eq!(status["resolutionMatched"],false);assert_eq!(status["displayPending"],false);assert_eq!(status["inputBlocked"],false);}
 #[test]fn display_registration_rejection_and_removed_target_block_input(){let mut a=AdvancedControls::default();inv(&mut a,0,&[(0,2560,1600,0),(7,1600,2560,-1)]);let(seq,_)=a.prepare_switch(&json!({"id":7,"confirmed":true})).unwrap();a.mark_sent(true);let mut h=vec![];crate::wire::int(1,seq+100_000,&mut h);let mut error=vec![];crate::wire::int(1,1,&mut error);let mut rpc=vec![];crate::wire::bytes(1,&h,&mut rpc);crate::wire::bytes(11,&error,&mut rpc);a.observe(&crate::wire::envelope(0,22,&rpc));inv(&mut a,7,&[(0,2560,1600,-1),(7,1600,2560,0)]);a.observe_frame(true,true);assert!(a.input_blocked());assert_eq!(a.snapshot()["displayError"],"video_track_registration_rejected");a.begin_resolution(7,1600,2560);a.mark_sent(true);assert_eq!(a.resolution_target(true).unwrap().0,7);inv(&mut a,0,&[(0,2560,1600,0)]);assert!(a.input_blocked());assert_eq!(a.snapshot()["displayError"],"screen_removed");}
  #[test]fn numeric_reports_are_bounded_and_do_not_record_messages(){let mut a=AdvancedControls::default();let mut report=vec![];crate::wire::int(1,2,&mut report);crate::wire::int(2,(-7i64)as u64,&mut report);crate::wire::int(4,3,&mut report);crate::wire::bytes(3,b"private",&mut report);a.observe(&crate::wire::envelope(0,12,&report));let mut response=vec![];crate::wire::int(1,55,&mut response);crate::wire::int(2,6,&mut response);crate::wire::int(3,(-2i64)as u64,&mut response);a.observe(&crate::wire::envelope(0,19,&response));let status=a.snapshot();assert_eq!(status["reportError"]["errorCode"],-7);assert_eq!(status["captureConfigResponse"]["requestSeq"],55);assert_eq!(status["captureConfigResponse"]["errorCode"],-2);assert!(!status.to_string().contains("private"));}
 #[test]fn screen_readonly_metadata_parses_resolutions_type_dpr_dpi_and_builtin(){
  use crate::wire::{int,bytes,varint};
  let mut s=vec![];int(1,7,&mut s);
  let mut r=vec![];for(f,v)in[(3,1920u64),(4,1080),(5,1920),(6,1080)]{int(f,v,&mut r)}
  bytes(4,&r,&mut s);bytes(6,&r,&mut s);int(12,0,&mut s);
  for(w,h)in[(1920u64,1080u64),(1280,720)]{let mut rr=vec![];int(1,0,&mut rr);int(2,0,&mut rr);int(3,w,&mut rr);int(4,h,&mut rr);int(5,w,&mut rr);int(6,h,&mut rr);bytes(3,&rr,&mut s);}
  int(5,1,&mut s);
  varint((8u64)<<3|1,&mut s);s.extend_from_slice(&2.0f64.to_le_bytes());
  let mut ds=vec![];int(1,150,&mut ds);int(2,125,&mut ds);
  let mut packed=vec![];for v in [100u64,125,150]{varint(v,&mut packed)}bytes(3,&packed,&mut ds);int(3,175,&mut ds);
  bytes(9,&ds,&mut s);
  int(13,1,&mut s);
  let mut p=vec![];bytes(1,&s,&mut p);int(2,7,&mut p);
  let mut a=AdvancedControls::default();a.observe(&crate::wire::envelope(1,7,&p));
  let row=&a.snapshot()["screens"][0];
  assert_eq!(row["resolutions"].as_array().unwrap().len(),2);
  assert_eq!(row["resolutions"][0]["width"],1920);assert_eq!(row["resolutions"][0]["height"],1080);assert_eq!(row["resolutions"][1]["width"],1280);
  assert_eq!(row["screenType"],1);assert_eq!(row["dpr"],2.0);
  assert_eq!(row["dpiScale"]["currentDpi"],150);assert_eq!(row["dpiScale"]["recommendedDpi"],125);
  let dpis:Vec<i64>=row["dpiScale"]["dpis"].as_array().unwrap().iter().filter_map(Value::as_i64).collect();
  assert_eq!(dpis,vec![100,125,150,175]);
  assert_eq!(row["builtinScreenType"],1);assert_eq!(a.snapshot()["rejectedMessages"],0);
 }
 #[test]fn screen_readonly_metadata_defaults_and_bounds_without_dropping_packet(){
  fn meta_screen(ty:Option<u64>,dpr:Option<f64>,ds:Option<&[u8]>,builtin:Option<u64>)->Vec<u8>{
   use crate::wire::{int,bytes,varint};
   let mut s=vec![];int(1,7,&mut s);
   let mut r=vec![];for(f,v)in[(3,1920u64),(4,1080),(5,1920),(6,1080)]{int(f,v,&mut r)}
   bytes(4,&r,&mut s);bytes(6,&r,&mut s);int(12,0,&mut s);
   if let Some(t)=ty{int(5,t,&mut s);}
   if let Some(d)=dpr{varint((8u64)<<3|1,&mut s);s.extend_from_slice(&d.to_le_bytes());}
   if let Some(b)=ds{bytes(9,b,&mut s);}
   if let Some(t)=builtin{int(13,t,&mut s);}
   let mut p=vec![];bytes(1,&s,&mut p);int(2,7,&mut p);p
  }
  let mut a=AdvancedControls::default();a.observe(&crate::wire::envelope(1,7,&meta_screen(None,None,None,None)));
  let row=&a.snapshot()["screens"][0];
  assert!(row["resolutions"].as_array().unwrap().is_empty());
  assert!(row["screenType"].is_null());assert!(row["dpr"].is_null());assert!(row["dpiScale"].is_null());assert!(row["builtinScreenType"].is_null());
  let invalid_dpi:[u8;1]=[0xFF];
  for d in [0.0f64,-1.0,f64::NAN,f64::INFINITY,99.0]{
   let mut a=AdvancedControls::default();a.observe(&crate::wire::envelope(1,7,&meta_screen(Some(9),Some(d),Some(invalid_dpi.as_slice()),Some(7))));
   let row=&a.snapshot()["screens"][0];
   assert!(row["screenType"].is_null(),"dpr {d}");assert!(row["dpr"].is_null(),"dpr {d}");assert!(row["dpiScale"].is_null(),"dpr {d}");assert!(row["builtinScreenType"].is_null(),"dpr {d}");
   assert_eq!(a.snapshot()["rejectedMessages"],0);
  }
  let empty:[u8;0]=[];
  let mut a=AdvancedControls::default();a.observe(&crate::wire::envelope(1,7,&meta_screen(Some(2),Some(1.5),Some(empty.as_slice()),Some(0))));
  let row=&a.snapshot()["screens"][0];
  assert_eq!(row["screenType"],2);assert_eq!(row["dpr"],1.5);assert_eq!(row["builtinScreenType"],0);
  assert!(row["dpiScale"].is_object());assert!(row["dpiScale"]["currentDpi"].is_null());assert!(row["dpiScale"]["dpis"].as_array().unwrap().is_empty());
  assert_eq!(a.snapshot()["rejectedMessages"],0);
 }

 fn rect_bytes(lw:u64,lh:u64,pw:u64,ph:u64)->Vec<u8>{let mut r=vec![];crate::wire::int(3,lw,&mut r);crate::wire::int(4,lh,&mut r);crate::wire::int(5,pw,&mut r);crate::wire::int(6,ph,&mut r);r}
 fn screen_with(id:u64,track:i64,ty:Option<u64>,modes:&[(u64,u64,u64,u64)])->Vec<u8>{
  let mut s=vec![];crate::wire::int(1,id,&mut s);
  let first=modes.first().copied().unwrap_or((1920,1080,1920,1080));
  let rect=rect_bytes(first.0,first.1,first.2,first.3);
  crate::wire::bytes(6,&rect,&mut s);crate::wire::bytes(4,&rect,&mut s);
  for &(lw,lh,pw,ph) in modes {crate::wire::bytes(3,&rect_bytes(lw,lh,pw,ph),&mut s);}
  if let Some(ty)=ty{crate::wire::int(5,ty,&mut s);}
  crate::wire::int(12,track as u64,&mut s);
  if id==0 {crate::wire::int(7,1,&mut s);}
  s
 }
 fn observe_screens(a:&mut AdvancedControls,rows:&[Vec<u8>],current:u64){let mut p=vec![];for row in rows{crate::wire::bytes(1,row,&mut p);}crate::wire::int(2,current,&mut p);a.observe(&crate::wire::envelope(1,7,&p));}
 fn primary_row(id:u64,track:i64,kind:Option<u64>)->Vec<u8>{
  let mut row=screen_with(id,track,kind,&[]);
  if id!=0{crate::wire::int(7,1,&mut row);}
  row
 }

 #[test]
 fn mac_conflicting_capture_revokes_commands_until_fresh_mapping_and_frame(){
  for restore in [7,8]{
   let mut mac=AdvancedControls::default();mac.set_mac_target(true);
   let mut primary=vec![];
   crate::wire::int(1,7,&mut primary);
   crate::wire::int(7,1,&mut primary);
   crate::wire::bytes(4,&rect_bytes(960,540,1920,1080),&mut primary);
   let rows=[primary,screen_with(8,1,None,&[])];
   observe_screens(&mut mac,&rows,7);
   mac.observe_frame(true,true);
   let old=json!({"displayEpoch":mac.epoch(),"rejectedInventories":mac.rejected_inventories});
   assert!(!mac.input_blocked()&&mac.input_current(&old));
   mac.observe(&crate::wire::envelope(2,8,&[16,8]));
   assert_eq!(mac.snapshot()["captureReported"],8);
   assert!(mac.input_blocked()&&mac.mac_track_ambiguous()&&!mac.input_current(&old));
   observe_screens(&mut mac,&rows,7);
   mac.observe_frame(true,true);
   assert!(mac.input_blocked());
   observe_screens(&mut mac,&[],0);
   observe_screens(&mut mac,&rows,7);
   mac.observe_frame(true,true);
   assert!(mac.input_blocked(),"an intervening rejection cannot forget capture 8");
   if restore==7{
    mac.observe(&crate::wire::envelope(3,8,&[16,7]));
    assert!(mac.input_blocked(),"Message 8 alone cannot restore input");
   }
   let before=mac.epoch();
   if restore==7{observe_screens(&mut mac,&rows,7);}
   else{observe_screens(&mut mac,&[primary_row(7,1,None),screen_with(8,0,None,&[])],8);}
   assert_eq!(mac.active_id(),Some(restore));
   assert!(mac.epoch()>before&&mac.input_blocked());
   mac.observe_frame(false,false);assert!(mac.input_blocked());
   mac.observe_frame(true,true);assert!(!mac.input_blocked()&&!mac.input_current(&old));
  }
 }

 #[test]
 fn mac_omissions_never_reclassify_a_known_virtual_or_super_id(){
  for kind in [1,2]{
   for interrupted in [false,true]{
    let mut mac=AdvancedControls::default();mac.set_mac_target(true);
    let good=[primary_row(7,0,Some(0)),screen_with(8,-1,Some(kind),&[])];
    observe_screens(&mut mac,&good,7);
    if interrupted{observe_screens(&mut mac,&[],0);}
    for (current,rows) in [
     (8,vec![screen_with(8,0,None,&[]),screen_with(7,1,None,&[])]),
     (8,vec![primary_row(8,0,None),screen_with(7,1,None,&[])]),
     (8,vec![primary_row(8,0,None)]),
     (7,vec![primary_row(7,0,None),screen_with(8,-1,None,&[])]),
    ]{
     observe_screens(&mut mac,&rows,current);
     mac.observe_frame(true,true);
     assert!(mac.input_blocked()&&!mac.basic_input_only);
     assert_eq!(mac.mac_primary(),None);
     assert_eq!(mac.snapshot()["switchCommandSupported"],false);
     assert!(mac.fallback_failed_switch().is_none());
    }
    observe_screens(&mut mac,&good,7);
    assert_eq!(mac.screens[1]["screenType"],kind);
    assert_eq!(mac.super_screen_active(),kind==2);
    assert_eq!(mac.mac_primary(),Some(7));
   }
  }
 }

 #[test]
 fn mac_secondary_switch_then_super_only_allows_exit_without_unlocking(){
  let mut mac=AdvancedControls::default();mac.set_mac_target(true);
  observe_screens(&mut mac,&[primary_row(7,0,Some(0)),screen_with(8,-1,Some(0),&[])],7);
  mac.prepare_owned_switch(&json!({"id":8,"confirmed":true}),true).unwrap();
  mac.mark_sent(true);
  observe_screens(&mut mac,&[primary_row(7,-1,Some(0)),screen_with(8,0,Some(0),&[])],8);
  mac.observe_frame(true,true);
  assert_eq!(mac.active_id(),Some(8));
  mac.mac_super_ready(true,Some(mac.generation)).unwrap();
  mac.mac_super_started(40,true);
  observe_screens(&mut mac,&[screen_with(9,0,Some(2),&[])],9);
  assert!(mac.mac_super_ready(false,Some(mac.generation)).is_err());
  mac.resolve_mac_super(&mut json!({"seq":40,"state":"ok","enter":true}));
  mac.observe_frame(true,true);
  assert_eq!(mac.snapshot()["displayError"],"screen_removed");
  assert_eq!(mac.snapshot()["superScreenExitOnly"],true);
  assert!(mac.input_blocked()&&mac.fallback_failed_switch().is_none());
  assert!(mac.mac_super_ready(true,Some(mac.generation)).is_err());
  assert!(mac.mac_super_ready(false,Some(mac.generation-1)).is_err());
  mac.set_mac_assist(true);assert!(mac.mac_super_ready(false,Some(mac.generation)).is_err());mac.set_mac_assist(false);
  mac.set_mac_multi(true);assert!(mac.mac_super_ready(false,Some(mac.generation)).is_err());mac.set_mac_multi(false);
  assert!(mac.prepare_owned_switch(&json!({"id":9,"confirmed":true}),true).is_err());
  mac.mac_super_ready(false,Some(mac.generation)).unwrap();
  assert!(mac.input_blocked());
  mac.mac_super_started(41,false);
  assert_eq!(mac.snapshot()["superScreenExitOnly"],false);
  observe_screens(&mut mac,&[primary_row(7,0,None)],7);
  mac.resolve_mac_super(&mut json!({"seq":41,"state":"ok","enter":false}));
  let fb=mac.fallback_failed_switch().unwrap();assert_eq!(fb.id,7);
  assert!(mac.input_blocked()&&mac.start_switch_send(fb.seq,fb.epoch));mac.mark_sent(true);
  observe_screens(&mut mac,&[primary_row(7,0,None)],7);
  assert!(mac.input_blocked());mac.observe_frame(true,true);assert!(!mac.input_blocked());
 }

 #[test]
 fn mac_failed_or_timed_out_exit_cannot_promote_a_candidate_primary(){
  for state in ["error","pending","ok"]{
   for previous in [None,Some(7),Some(6)]{
    let mut mac=AdvancedControls::default();mac.set_mac_target(true);
    let mut rows=vec![screen_with(9,0,Some(2),&[])];
    if let Some(id)=previous{rows.push(primary_row(id,-1,Some(0)));}
    observe_screens(&mut mac,&rows,9);
    mac.mac_super_started(52,false);
    let candidate=[primary_row(7,0,None)];
    observe_screens(&mut mac,&candidate,7);
    assert!(mac.input_blocked()&&mac.fallback_failed_switch().is_none());
    if state!="error"{mac.mac_super_pending.as_mut().unwrap().began=Instant::now()-Duration::from_secs(16);}
    let mut reply=json!({"seq":52,"enter":false,"state":state});
    mac.resolve_mac_super(&mut reply);
    assert_eq!(reply["state"],"error");
    if state!="error"{assert_eq!(reply["error"],"super_screen_ack_timeout");}
    assert!(!mac.waiting_for_mac_super());
    if previous==Some(7){
     let fb=mac.fallback_failed_switch().unwrap();assert_eq!(fb.id,7);
     assert!(mac.start_switch_send(fb.seq,fb.epoch));mac.mark_sent(true);
     observe_screens(&mut mac,&candidate,7);
     assert!(mac.input_blocked());mac.observe_frame(true,true);assert!(!mac.input_blocked());
    }else{
     assert_eq!(mac.mac_primary(),None);
     assert!(mac.fallback_failed_switch().is_none());
     observe_screens(&mut mac,&candidate,7);
     assert!(mac.mac_primary().is_none()&&mac.fallback_failed_switch().is_none());
     assert!(mac.input_blocked());
    }
   }
  }
 }

 #[test]
 fn mac_super_exit_does_not_spend_fallback_on_duplicate_zero_tracks(){
  let mut mac=AdvancedControls::default();mac.set_mac_target(true);
  observe_screens(&mut mac,&[screen_with(9,0,Some(2),&[])],9);
  mac.mac_super_started(53,false);
  let primary=primary_row(7,0,Some(0));
  let ack=json!({"seq":53,"state":"ok","enter":false});
  observe_screens(&mut mac,&[primary.clone(),screen_with(8,0,Some(0),&[])],7);
  assert_eq!(mac.inventory_diagnostics()["inventoryReason"],"screen_track_ambiguous");
  let mut reply=ack.clone();mac.resolve_mac_super(&mut reply);
  assert_eq!(reply["state"],"pending");
  assert!(mac.input_blocked()&&mac.waiting_for_mac_super()&&mac.fallback_failed_switch().is_none());
  observe_screens(&mut mac,&[primary.clone(),screen_with(8,-1,Some(0),&[])],7);
  let mut reply=ack;mac.resolve_mac_super(&mut reply);
  assert_eq!(reply["state"],"ok");
  let fb=mac.fallback_failed_switch().unwrap();assert_eq!(fb.id,7);
  assert!(mac.start_switch_send(fb.seq,fb.epoch));mac.mark_sent(true);
  observe_screens(&mut mac,&[primary],7);
  assert!(mac.input_blocked());mac.observe_frame(true,true);
  assert!(!mac.input_blocked()&&mac.fallback_failed_switch().is_none());
 }

 #[test]
 fn mac_normal_frame_wait_keeps_first_anomaly_for_a_real_track_conflict(){
  let mut mac=AdvancedControls::default();mac.set_mac_target(true);
  observe_screens(&mut mac,&[primary_row(7,0,None),screen_with(8,1,None,&[])],7);
  let initial=mac.inventory_diagnostics();
  assert_eq!(initial["inventoryReason"],"");assert_eq!(initial["inventoryBlocked"],true);
  assert!(initial["firstInventoryAnomaly"].is_null());
  observe_screens(&mut mac,&[primary_row(7,0,Some(0)),screen_with(8,0,Some(0),&[])],7);
  let first=&mac.inventory_diagnostics()["firstInventoryAnomaly"];
  assert_eq!(first["reason"],"screen_track_ambiguous");
  assert_eq!(first["summary"]["trackZero"],2);
  assert_eq!(first["summary"]["screenRows"][1]["track"],0);
 }

 #[test]fn mac_inventory_keeps_known_screens_and_requires_owned_switch_for_super(){
  let rows=[screen_with(0,0,Some(0),&[(800,1280,1600,2560)]),screen_with(4,-1,Some(1),&[(1920,1080,1920,1080)]),screen_with(7,-1,Some(2),&[(2560,1600,2560,1600)]),screen_with(9,-1,None,&[(1280,720,1280,720)])];
  let mut mac=AdvancedControls::default();mac.set_mac_target(true);observe_screens(&mut mac,&rows,0);
  let snap=mac.snapshot();let ids:Vec<u64>=snap["screens"].as_array().unwrap().iter().filter_map(|s|s["id"].as_u64()).collect();
  assert_eq!(ids,vec![0,4,7]);assert_eq!(snap["superScreenActive"],true);assert_eq!(snap["rejectedMessages"],0);
  assert_eq!(mac.prepare_switch(&json!({"id":7,"confirmed":true})).err(),Some("mac_desktop_only"));
  assert_eq!(mac.prepare_switch(&json!({"id":9,"confirmed":true})).err(),Some("screen_not_in_inventory"));
  // An ordinary virtual screen can still be switched independently.
  let rows_with_virtual=[screen_with(0,0,Some(0),&[(800,1280,1600,2560)]),screen_with(4,0,Some(1),&[(1920,1080,1920,1080)]),screen_with(7,1,Some(2),&[(2560,1600,2560,1600)])];
  let mut allowed=AdvancedControls::default();allowed.set_mac_target(true);observe_screens(&mut allowed,&rows_with_virtual,0);
  let snap=allowed.snapshot();let ids:Vec<u64>=snap["screens"].as_array().unwrap().iter().filter_map(|s|s["id"].as_u64()).collect();
  assert_eq!(ids,vec![0,4,7]);assert_eq!(snap["superScreenActive"],true);
  assert!(allowed.prepare_owned_switch(&json!({"id":7,"confirmed":true}),true).is_ok());
  assert_eq!(allowed.published_resolution_tier(4,Some(1920),Some(1080),Some(1920),Some(1080)).unwrap()["width"],1920);
  let(seq,_)=allowed.prepare_switch(&json!({"id":4,"confirmed":true})).unwrap();
  assert_eq!(seq,allowed.active_switch_seq().unwrap());allowed.mark_sent(true);
  observe_screens(&mut allowed,&[screen_with(0,-1,Some(0),&[]),screen_with(4,0,Some(1),&[]),screen_with(7,1,Some(2),&[])],4);
  allowed.observe_frame(true,true);assert!(allowed.input_blocked()&&!allowed.accepts_media());
  observe_screens(&mut allowed,&[screen_with(0,-1,Some(0),&[]),screen_with(4,0,Some(1),&[]),screen_with(7,-1,Some(2),&[])],4);
  assert_eq!(allowed.snapshot()["selectedScreen"],4);assert!(allowed.input_blocked());
  allowed.observe_frame(true,true);assert!(!allowed.input_blocked());
  // Failure switching to a virtual screen falls back to the physical primary, never another virtual.
  let mut fail=AdvancedControls::default();fail.set_mac_target(true);observe_screens(&mut fail,&rows_with_virtual,0);
  fail.prepare_switch(&json!({"id":4,"confirmed":true})).unwrap();fail.mark_sent(false);
  let fb=fail.fallback_failed_switch().unwrap();assert_eq!(fb.id,0);
  assert!(fail.input_blocked());
  fail.mark_sent(true);
  observe_screens(&mut fail,&[screen_with(0,0,Some(0),&[]),screen_with(4,-1,Some(1),&[]),screen_with(7,-1,Some(2),&[])],0);
  assert!(fail.input_blocked());
  fail.observe_frame(false,false);assert!(fail.input_blocked());
  fail.observe_frame(true,true);assert!(!fail.input_blocked());assert_eq!(fail.snapshot()["selectedScreen"],0);
  // A non-physical primary is never a fallback target.
  let mut no_phys_primary=AdvancedControls::default();no_phys_primary.set_mac_target(true);
  let mut svirt=vec![];crate::wire::int(1,4,&mut svirt);crate::wire::int(7,1,&mut svirt);crate::wire::int(5,1,&mut svirt);let g=rect_bytes(1920,1080,1920,1080);crate::wire::bytes(6,&g,&mut svirt);
  let mut p=vec![];crate::wire::bytes(1,&svirt,&mut p);let mut phys=rows[0].clone();crate::wire::int(7,0,&mut phys);let mut phys_clean=vec![];crate::wire::int(1,0,&mut phys_clean);crate::wire::int(5,0,&mut phys_clean);crate::wire::bytes(6,&g,&mut phys_clean);crate::wire::bytes(1,&phys_clean,&mut p);crate::wire::int(2,0,&mut p);
  no_phys_primary.observe(&crate::wire::envelope(1,7,&p));
  no_phys_primary.prepare_switch(&json!({"id":4,"confirmed":true})).unwrap();no_phys_primary.mark_sent(false);
  assert!(no_phys_primary.fallback_failed_switch().is_none(),"virtual primary is not a fallback");
  let mut win=AdvancedControls::default();observe_screens(&mut win,&rows,0);
  assert_eq!(win.snapshot()["screens"].as_array().unwrap().len(),4);
  let mut virtual_current=AdvancedControls::default();virtual_current.set_mac_target(true);
  let mut p=vec![];for row in &rows{crate::wire::bytes(1,row,&mut p);}crate::wire::int(2,4,&mut p);
  virtual_current.observe(&crate::wire::envelope(1,7,&p));
  assert_eq!(virtual_current.snapshot()["rejectedMessages"],0);
 }
 #[test]fn mac_multi_virtual_removal_does_not_block_an_independent_primary(){
  let mut a=AdvancedControls::default();a.set_mac_target(true);a.set_mac_multi(true);
  observe_screens(&mut a,&[screen_with(0,0,Some(0),&[]),screen_with(4,1,Some(1),&[])],4);
  observe_screens(&mut a,&[screen_with(0,0,Some(0),&[])],0);
  assert_eq!(a.active_id(),Some(0));
  assert!(!a.input_blocked());assert!(a.fallback_failed_switch().is_none());
 }
 #[test]fn mac_super_rejection_and_timeout_preserve_or_recover_only_a_verified_primary(){
  let mut a=AdvancedControls::default();a.set_mac_target(true);
  let primary=screen_with(0,0,Some(0),&[]);
  let super_row=screen_with(8,0,Some(2),&[]);
  observe_screens(&mut a,&[primary.clone()],0);
  a.mac_super_started(11,true);
  a.resolve_mac_super(&mut json!({"seq":11,"state":"error","enter":true}));
  assert!(!a.input_blocked());assert!(a.fallback_failed_switch().is_none());
  a.mac_super_started(12,true);
  let mut reply=json!({"seq":12,"state":"ok","enter":true});
  a.resolve_mac_super(&mut reply);assert_eq!(reply["state"],"pending");
  observe_screens(&mut a,&[screen_with(0,-1,Some(0),&[]),super_row.clone()],8);
  a.resolve_mac_super(&mut json!({"seq":12,"state":"ok","enter":true}));
  assert!(a.mac_super_pending.is_none());
  a.mac_super_started(13,false);
  a.mac_super_pending.as_mut().unwrap().began=Instant::now()-Duration::from_secs(16);
  let mut missing=json!({"seq":13,"state":"ok","enter":false});
  a.resolve_mac_super(&mut missing);assert_eq!(missing["error"],"super_screen_ack_timeout");
  let fb=a.fallback_failed_switch().unwrap();assert_eq!(fb.id,0);
  assert!(a.start_switch_send(fb.seq,fb.epoch));a.mark_sent(true);a.observe_frame(true,true);
  assert!(a.input_blocked());assert!(a.fallback_failed_switch().is_none());
  observe_screens(&mut a,&[primary],0);assert!(a.input_blocked());
  a.observe_frame(true,true);assert!(!a.input_blocked());
  let mut b=AdvancedControls::default();b.set_mac_target(true);
  observe_screens(&mut b,&[super_row],8);
  assert_eq!(b.prepare_owned_switch(&json!({"id":8,"confirmed":true}),true).unwrap_err(),"mac_primary_required");
 }
 #[test]
 fn mac_quit_super_screen_recovers_a_primary_that_was_hidden() {
  let mut mac = AdvancedControls::default();
  mac.set_mac_target(true);
  observe_screens(&mut mac, &[screen_with(8, 0, Some(2), &[])], 8);
  assert_eq!(mac.mac_primary(), None);
  assert_eq!(mac.mac_super_ready(true, Some(mac.generation)), Err("mac_primary_required"));
  assert_eq!(mac.mac_super_ready(false, Some(mac.generation - 1)), Err("display_change_in_progress"));
  assert!(mac.mac_super_ready(false, Some(mac.generation)).is_ok());

  mac.mac_super_started(42, false);
  let exit_ack = json!({"seq": 42, "state": "ok", "enter": false});
  let mut early = exit_ack.clone();
  mac.resolve_mac_super(&mut early);
  assert_eq!(early["state"], "pending");

  let geometry = rect_bytes(960, 540, 1920, 1080);
  let mut row = vec![];
  crate::wire::int(7, 1, &mut row);
  let mut partial = vec![];
  crate::wire::bytes(1, &row, &mut partial);
  mac.observe(&crate::wire::envelope(1, 7, &partial));
  let mut incomplete = exit_ack.clone();
  mac.resolve_mac_super(&mut incomplete);
  assert_eq!(incomplete["state"], "pending");
  assert_eq!(mac.mac_primary(), None);

  crate::wire::bytes(4, &geometry, &mut row);
  let mut restored = vec![];
  crate::wire::bytes(1, &row, &mut restored);
  let report = crate::wire::envelope(2, 7, &restored);
  mac.observe(&report);
  assert_eq!(mac.mac_primary(), None);
  assert!(mac.input_blocked());
  assert!(mac.fallback_failed_switch().is_none());
  let mut confirmed = exit_ack;
  mac.resolve_mac_super(&mut confirmed);
  assert_eq!(confirmed["state"], "ok");
  assert_eq!(mac.mac_primary(), Some(0));
  assert!(!mac.waiting_for_mac_super());
  let fallback = mac.fallback_failed_switch().unwrap();
  assert_eq!(fallback.id, 0);
  assert!(mac.start_switch_send(fallback.seq, fallback.epoch));
  mac.mark_sent(true);
  mac.observe_frame(true, true);
  assert!(mac.input_blocked());
  mac.observe(&report);
  assert!(mac.input_blocked() && mac.accepts_media());
  mac.observe_frame(true, true);
  assert_eq!(mac.active_id(), Some(0));
  assert!(!mac.input_blocked());
  assert!(mac.fallback_failed_switch().is_none());
 }

 #[test]fn mac_dpi_uses_only_published_values_and_rejects_assist_or_watch(){
  let mut a=AdvancedControls::default();a.set_mac_target(true);
  let mut s=screen_with(0,0,Some(0),&[]);let mut dpi=vec![];
  crate::wire::int(3,125,&mut dpi);crate::wire::bytes(9,&dpi,&mut s);
  observe_screens(&mut a,&[s],0);
  let v=json!({"screenId":0,"dpiScale":125});
  assert_eq!(a.mac_display_request(&v,false).unwrap_err(),"mac_desktop_only");
  assert_eq!(a.mac_display_request(&v,true).unwrap(),v);
  assert_eq!(a.mac_display_request(&json!({"screenId":0,"dpiScale":130}),true).unwrap_err(),"mac_dpi_unsupported");
  assert_eq!(a.mac_display_request(&json!({"screenId":0,"dpiScale":125,"width":800}),true).unwrap_err(),"mac_dpi_unsupported");
 }
 #[test]fn mac_virtual_removal_recovers_once_even_with_stale_current_and_requires_unambiguous_mapping(){
  for kind in [1,2]{
  for explicit in [false,true]{
   let mut mac=AdvancedControls::default();mac.set_mac_target(true);
   let phys=screen_with(0,0,Some(0),&[]);
   let virtual_row=screen_with(4,0,Some(kind),&[]);
   observe_screens(&mut mac,&[screen_with(0,-1,Some(0),&[]),virtual_row],4);
   if explicit{mac.prepare_owned_switch(&json!({"id":4,"confirmed":true}),true).unwrap();mac.mark_sent(true);}
   observe_screens(&mut mac,&[phys.clone()],4);
   let fb=mac.fallback_failed_switch().unwrap();
   assert_eq!(fb.id,0);assert!(mac.input_blocked());
   mac.mark_sent(true);
   observe_screens(&mut mac,&[phys.clone(),screen_with(2,0,Some(2),&[])],0);
   mac.observe_frame(true,true);assert!(mac.input_blocked());
   observe_screens(&mut mac,&[phys],0);
   assert!(mac.input_blocked());mac.observe_frame(true,true);assert!(!mac.input_blocked());
   assert!(mac.fallback_failed_switch().is_none());
  }
  }
 }
 #[test]fn mac_assistance_never_selects_virtual_and_multi_inventory_excludes_super(){
  let mut a=AdvancedControls::default();a.set_mac_target(true);a.set_mac_assist(true);
  observe_screens(&mut a,&[screen_with(0,0,Some(0),&[]),screen_with(4,-1,Some(1),&[]),screen_with(7,-1,Some(2),&[])],0);
  for id in [4,7]{
   assert_eq!(a.prepare_owned_switch(&json!({"id":id,"confirmed":true}),true).unwrap_err(),"mac_desktop_only");
   assert_eq!(a.mac_display_request(&json!({"screenId":id,"resolutionType":4}),true).unwrap_err(),"mac_desktop_only");
  }
  assert!(a.prepare_switch(&json!({"id":0,"confirmed":true})).is_err());
  assert!(a.input_blocked());
  a.set_mac_assist(false);a.set_mac_multi(true);
  observe_screens(&mut a,&[screen_with(0,0,Some(0),&[]),screen_with(4,-1,Some(1),&[]),screen_with(7,-1,Some(2),&[])],0);
  assert_eq!(a.multi_inventory()["screens"].as_array().unwrap().len(),2);
  assert!(a.super_screen_active());
 }
 #[test]fn mac_topology_serializes_super_and_ordinary_until_inventory_and_ack(){
  let mut a=AdvancedControls::default();a.set_mac_target(true);
  let inventory=[screen_with(0,-1,Some(0),&[]),screen_with(4,0,Some(1),&[])];
  observe_screens(&mut a,&inventory,4);
  let create=crate::virtual_display::VirtualOpRequest{create:true,id:None,width:1920,height:1080};
  let remove=crate::virtual_display::VirtualOpRequest{create:false,id:Some(4),width:0,height:0};
  a.mac_super_started(91,true);
  a.resolve_mac_super(&mut json!({"seq":91,"state":"ok","enter":true}));
  assert!(a.input_blocked());
  for op in [&create,&remove]{assert_eq!(a.begin_mac_virtual(op,92,Some(a.generation)),Err("super_screen_pending"));}
  observe_screens(&mut a,&[inventory[0].clone(),inventory[1].clone(),screen_with(8,-1,Some(2),&[])],4);
  a.resolve_mac_super(&mut json!({"seq":91,"state":"ok","enter":true}));
  assert_eq!(a.begin_mac_virtual(&remove,92,Some(a.generation)),Err("virtual_display_super_active"));
  observe_screens(&mut a,&inventory,4);
  a.begin_mac_virtual(&remove,92,Some(a.generation)).unwrap();
  assert!(a.input_blocked());assert_eq!(a.snapshot()["inputBlocked"],true);
  assert_eq!(a.mac_topology_ready(),Err("virtual_display_pending"));
  assert_eq!(a.prepare_owned_switch(&json!({"id":0,"confirmed":true}),true).unwrap_err(),"virtual_display_pending");
  a.virtual_ops.mark_sent(92,false);
  assert!(!a.input_blocked());assert!(a.mac_topology_ready().is_ok());
  a.begin_mac_virtual(&create,93,Some(a.generation)).unwrap();assert!(!a.input_blocked());
  assert_eq!(a.mac_topology_ready(),Err("virtual_display_pending"));
 }
 #[test]fn mac_virtual_removal_survives_early_capture_and_empty_inventory(){
  for kind in [1,2]{for empty in [false,true]{
   let mut a=AdvancedControls::default();a.set_mac_target(true);
   let first=[screen_with(0,-1,Some(0),&[]),screen_with(4,0,Some(kind),&[])];
   observe_screens(&mut a,&first,4);
   if kind==1{
    let remove=crate::virtual_display::VirtualOpRequest{create:false,id:Some(4),width:0,height:0};
    a.begin_mac_virtual(&remove,38,Some(a.generation)).unwrap();
   }else{a.mac_super_started(38,false);}
   let mut early=vec![];crate::wire::int(2,0,&mut early);
   a.observe(&crate::wire::envelope(2,8,&early));
   observe_screens(&mut a,&first,0);
   assert_eq!(a.active_id(),Some(4));assert!(a.input_blocked());
   if empty{
    observe_screens(&mut a,&[],0);
    assert!(a.active_id().is_none() && a.input_blocked());
    assert!(a.fallback_failed_switch().is_none());
   }
   let primary=[screen_with(0,0,Some(0),&[])];
   observe_screens(&mut a,&primary,0);
   if kind==2{a.resolve_mac_super(&mut json!({"seq":38,"state":"ok","enter":false}));}
   assert!(a.input_blocked());
   let fb=a.fallback_failed_switch().unwrap();
   assert_eq!(fb.id,0);assert!(a.start_switch_send(fb.seq,fb.epoch));a.mark_sent(true);
   a.observe_frame(true,true);assert!(a.input_blocked());
   observe_screens(&mut a,&primary,0);assert!(a.input_blocked());
   a.observe_frame(true,true);assert!(!a.input_blocked());
   assert!(a.fallback_failed_switch().is_none());
  }}
 }
 #[test]fn mac_deletion_requires_unique_primary_and_fallback_rechecks_identity(){
  let mut a=AdvancedControls::default();a.set_mac_target(true);
  let remove=crate::virtual_display::VirtualOpRequest{create:false,id:Some(4),width:0,height:0};
  let virtual_row=screen_with(4,0,Some(1),&[]);
  let primary=screen_with(0,-1,Some(0),&[]);
  let mut other=screen_with(3,-1,Some(0),&[]);
  observe_screens(&mut a,&[other.clone(),virtual_row.clone()],4);
  assert_eq!(a.begin_mac_virtual(&remove,20,Some(a.generation)),Err("virtual_display_physical_required"));
  crate::wire::int(7,1,&mut other);
  observe_screens(&mut a,&[primary.clone(),other.clone(),virtual_row.clone()],4);
  assert_eq!(a.begin_mac_virtual(&remove,20,Some(a.generation)),Err("virtual_display_physical_required"));
  observe_screens(&mut a,&[primary.clone(),virtual_row],4);
  assert_eq!(a.begin_mac_virtual(&remove,20,Some(a.generation-1)),Err("virtual_display_inventory_changed"));
  a.begin_mac_virtual(&remove,20,Some(a.generation)).unwrap();
  observe_screens(&mut a,&[primary],0);
  let fb=a.fallback_failed_switch().unwrap();assert_eq!(fb.id,0);
  observe_screens(&mut a,&[screen_with(0,0,Some(1),&[]),other],3);
  assert!(!a.start_switch_send(fb.seq,fb.epoch));
  assert!(a.input_blocked());assert!(a.fallback_failed_switch().is_none());
 }
 #[test]fn mac_virtual_create_and_remove_keep_fallback_and_super_screen_rules(){
  let base_rows=||vec![
   {let mut s=screen_with(0,0,Some(0),&[(1920,1080,1920,1080)]);crate::wire::int(7,1,&mut s);s},
   screen_with(4,-1,Some(1),&[(1920,1080,1920,1080)]),
   screen_with(7,2,Some(2),&[(2560,1600,2560,1600)]),
  ];
  let report_inventory=|a:&mut AdvancedControls,rows:&[Vec<u8>],current:u64|observe_screens(a,rows,current);
  let reply=|seq:u64,case:u32,code:u64|{let mut h=vec![];crate::wire::int(1,seq,&mut h);let mut r=vec![];crate::wire::int(1,code,&mut r);let mut rpc=vec![];crate::wire::bytes(1,&h,&mut rpc);crate::wire::bytes(case,&r,&mut rpc);crate::wire::envelope(seq,22,&rpc)};
  // Creating while already viewing an ordinary virtual screen never blocks input or switches.
  let mut a=AdvancedControls::default();a.set_mac_target(true);
  report_inventory(&mut a,&[base_rows()[0].clone(),base_rows()[1].clone()],0);
  // Bring active virtual 4 into confirmed view first.
  a.prepare_switch(&json!({"id":4,"confirmed":true})).unwrap();a.mark_sent(true);
  report_inventory(&mut a,&[screen_with(0,-1,Some(0),&[(1920,1080,1920,1080)]),screen_with(4,0,Some(1),&[(1920,1080,1920,1080)])],4);
  a.observe_frame(true,true);assert!(!a.input_blocked());
  let seq=5_000_001;
  let screens_a=a.screens.clone();
  assert!(a.virtual_ops.begin(&crate::virtual_display::VirtualOpRequest{create:true,id:None,width:1920,height:1080},seq,&screens_a,false,false).is_ok());
  a.virtual_ops.mark_sent(seq,true);
  assert!(!a.input_blocked());
  // Rejecting create is non-fatal and keeps viewing screen 4.
  a.observe(&reply(seq,8,3));
  assert!(!a.virtual_ops.pending());assert!(!a.input_blocked());
  assert_eq!(a.virtual_ops.snapshot()["error"],"virtual_display_rejected");
  // Deleting an unrelated virtual screen also does not block input.
  let other_seq=5_000_002;
  a.virtual_ops.begin(&crate::virtual_display::VirtualOpRequest{create:false,id:Some(9),width:0,height:0},other_seq,&a.screens.iter().cloned().chain(std::iter::once(json!({"id":9,"screenType":1}))).collect::<Vec<_>>(),false,false).unwrap();
  a.virtual_ops.mark_sent(other_seq,true);assert!(!a.input_blocked());

  // Deleting the current virtual screen: input blocks only while on the disappearing target,
  // falls back exactly once to the unique physical primary, and stays blocked until new mapping + first frame.
  let mut d=AdvancedControls::default();d.set_mac_target(true);
  let v4=base_rows()[1].clone(); // track -1 initially, switched to track 0 below
  report_inventory(&mut d,&[base_rows()[0].clone(),v4.clone()],0);
  d.prepare_switch(&json!({"id":4,"confirmed":true})).unwrap();d.mark_sent(true);
  let v4_on0=screen_with(4,0,Some(1),&[(1920,1080,1920,1080)]);
  report_inventory(&mut d,&[screen_with(0,-1,Some(0),&[(1920,1080,1920,1080)]),v4_on0.clone()],4);
  d.observe_frame(true,true);assert!(!d.input_blocked());
  assert_eq!(d.active_id(),Some(4));assert_eq!(d.screens.iter().find(|s|s["id"].as_u64()==Some(4)).map(|s|s["screenType"].as_u64()),Some(Some(1)));
  let rm_seq=5_000_003;
  let screens_d=d.screens.clone();
  d.virtual_ops.begin(&crate::virtual_display::VirtualOpRequest{create:false,id:Some(4),width:0,height:0},rm_seq,&screens_d,false,false).unwrap();
  d.virtual_ops.mark_sent(rm_seq,true);
  assert!(d.input_blocked());
  d.observe(&reply(rm_seq,9,0));
  // Removal of current screen from inventory triggers the removed_virtual fallback state.
  report_inventory(&mut d,&[screen_with(0,0,Some(0),&[(1920,1080,1920,1080)])],0);
  assert!(d.input_blocked());
  assert_eq!(d.snapshot()["displayError"],"screen_removed");
  let fb=d.fallback_failed_switch().unwrap();assert_eq!(fb.id,0);
  assert!(d.fallback_failed_switch().is_none(),"fallback attempted once");
  d.start_switch_send(fb.seq,fb.epoch);d.mark_sent(true);
  // Mapping to fallback is not enough; first frame is required.
  report_inventory(&mut d,&[base_rows()[0].clone()],0);
  d.observe_frame(false,false);assert!(d.input_blocked());
  d.observe_frame(true,true);assert!(!d.input_blocked());
  assert_eq!(d.snapshot()["selectedScreen"].as_u64(),Some(0));

  // A virtual primary is never used as fallback, and an absent super screen cannot be selected.
  let mut n=AdvancedControls::default();n.set_mac_target(true);
  let mut vp=screen_with(4,0,Some(1),&[(1920,1080,1920,1080)]);crate::wire::int(7,1,&mut vp);
  report_inventory(&mut n,&[vp.clone()],4);
  n.prepare_switch(&json!({"id":4,"confirmed":true})).unwrap();n.mark_sent(false);
  assert!(n.fallback_failed_switch().is_none());
  report_inventory(&mut n,&[vp],4);
  assert_eq!(n.snapshot()["screens"].as_array().unwrap().len(),1);
  assert_eq!(n.prepare_switch(&json!({"id":7,"confirmed":true})).err(),Some("screen_not_in_inventory"));

  // Windows regression: virtual ops field never alters Windows input or fallback behavior.
  let mut win=AdvancedControls::default();
  report_inventory(&mut win,&[base_rows()[0].clone(),v4],4);
  assert!(!win.input_blocked());
  assert_eq!(win.snapshot()["screens"].as_array().unwrap().len(),2);
 }
 #[test]fn mac_switch_uses_reported_screen_id_and_falls_back_to_primary_on_failure(){
  let rows=[screen_with(0,0,Some(0),&[(800,1280,1600,2560)]),screen_with(7,-1,Some(0),&[(960,540,1920,1080)])];
  let mut a=AdvancedControls::default();a.set_mac_target(true);observe_screens(&mut a,&rows,0);
  let(seq,packet)=a.prepare_switch(&json!({"id":7,"confirmed":true})).unwrap();
  assert_eq!(num(blob(&packet,3).unwrap(),1),Some(8));
  assert_eq!(serde_json::from_slice::<Value>(blob(blob(&packet,3).unwrap(),2).unwrap()).unwrap()["screen_id"],7);
  a.mark_sent(true);
  observe_screens(&mut a,&[screen_with(0,-1,Some(0),&[(800,1280,1600,2560)]),screen_with(7,0,Some(0),&[(960,540,1920,1080)])],7);
  assert_eq!(a.snapshot()["selectedScreen"],7);
  // A switch that never reports/frames times out and explicitly switches back to primary once.
  let mut b=AdvancedControls::default();b.set_mac_target(true);observe_screens(&mut b,&rows,0);
  let(_,_)=b.prepare_switch(&json!({"id":7,"confirmed":true})).unwrap();
  b.mark_sent(true);
  let before=b.epoch();
  b.change.as_mut().unwrap().began=Instant::now()-Duration::from_secs(13);
  b.observe_frame(false,false);
  let fb=b.fallback_failed_switch().unwrap();
  assert_eq!(fb.id,0);assert!(fb.epoch>before);assert_eq!(b.active_switch_seq(),Some(fb.seq));
  assert_eq!(serde_json::from_slice::<Value>(blob(blob(&fb.packet,3).unwrap(),2).unwrap()).unwrap()["screen_id"],0);
  let snap=b.snapshot();
  assert_eq!(snap["selectedScreen"],Value::Null);assert_eq!(snap["inputBlocked"],true);assert!(snap["displayError"].is_null());
  assert_eq!(snap["changeKind"],"switch");assert_eq!(snap["requestedScreen"],0);assert_eq!(snap["displayPending"],true);
  assert_eq!(snap["screenFallback"]["screenId"],0);assert_eq!(snap["screenFallback"]["requestedScreen"],7);assert_eq!(snap["screenFallback"]["reason"],"screen_switch_report_or_frame_timeout");
  assert_eq!(b.fallback_failed_switch(),None);
  b.mark_sent(true);
  observe_screens(&mut b,&[screen_with(0,0,Some(0),&[(800,1280,1600,2560)]),screen_with(7,-1,Some(0),&[(960,540,1920,1080)])],0);
  assert_eq!(b.snapshot()["selectedScreen"],0);assert_eq!(b.snapshot()["inputBlocked"],true);
  b.observe_frame(true,true);
  let recovered=b.snapshot();assert_eq!(recovered["inputBlocked"],false);assert_eq!(recovered["displayPending"],false);assert_eq!(recovered["changeKind"],"switch");
  let _=b.prepare_switch(&json!({"id":7,"confirmed":true})).unwrap();
  assert!(b.snapshot()["screenFallback"].is_null());
  // A send failure is terminal and arms the same explicit fallback once instead of hanging.
  let mut c=AdvancedControls::default();c.set_mac_target(true);observe_screens(&mut c,&rows,0);
  let(_,_)=c.prepare_switch(&json!({"id":7,"confirmed":true})).unwrap();
  c.mark_sent(false);
  let fb=c.fallback_failed_switch().unwrap();assert_eq!(fb.id,0);assert_eq!(c.snapshot()["changeKind"],"switch");assert_eq!(c.snapshot()["inputBlocked"],true);
  c.mark_sent(false);assert_eq!(c.fallback_failed_switch(),None);assert_eq!(c.snapshot()["displayError"],"display_send_incomplete");
  let _=seq;
 }
 #[test]fn mac_fallback_requires_unique_new_mapping_and_rejects_stale_epoch(){
  let mut a=AdvancedControls::default();a.set_mac_target(true);
  let rows=[screen_with(0,0,Some(0),&[]),screen_with(7,-1,Some(0),&[])];
  observe_screens(&mut a,&rows,0);
  a.prepare_switch(&json!({"id":7,"confirmed":true})).unwrap();a.mark_sent(false);
  let fb=a.fallback_failed_switch().unwrap();
  observe_screens(&mut a,&rows,0);
  assert!(a.start_switch_send(fb.seq,fb.epoch));a.mark_sent(true);
  a.observe_frame(true,true);assert!(a.input_blocked());assert!(!a.accepts_media());
  observe_screens(&mut a,&[rows[0].clone(),screen_with(7,0,Some(0),&[])],0);
  assert!(!a.accepts_media());
  observe_screens(&mut a,&rows,0);assert!(a.input_blocked());
  a.observe_frame(true,true);assert!(!a.input_blocked());
  observe_screens(&mut a,&[screen_with(0,-1,Some(0),&[]),screen_with(7,0,Some(0),&[])],7);
  assert!(a.input_blocked());assert_eq!(a.active_id(),None);assert!(a.fallback_failed_switch().is_none());
  a.prepare_switch(&json!({"id":7,"confirmed":true})).unwrap();
  assert!(!a.start_switch_send(fb.seq,fb.epoch));
 }
 #[test]fn mac_proto3_defaults_are_physical_for_input_but_not_topology_authority(){
  let mut mac=AdvancedControls::default();mac.set_mac_target(true);
  // Like host-rust::initialization: id, type, track and current all omit 0.
  let rect=rect_bytes(960,540,1920,1080);
  let mut row=vec![];
  for n in [3,4,6]{crate::wire::bytes(n,&rect,&mut row);}
  crate::wire::int(7,1,&mut row);
  crate::wire::bytes(10,b"private display",&mut row);
  let mut inventory=vec![];crate::wire::bytes(1,&row,&mut inventory);
  let wire=crate::wire::envelope(1,7,&inventory);
  mac.observe(&wire);
  let snap=mac.snapshot();
  assert_eq!(snap["inventoryReceived"],true);assert_eq!(snap["rejectedMessages"],0);
  assert_eq!(snap["screens"][0]["screenType"],0);assert_eq!(snap["screens"][0]["videoTrackIndex"],0);
  assert_eq!(snap["selectedScreen"],0);assert!(!mac.input_blocked()&&mac.needs_single_stream_frame());
  assert_eq!(snap["switchCommandSupported"],false);assert!(mac.mac_primary().is_none());
  assert!(mac.prepare_switch(&json!({"id":0,"confirmed":true})).is_err());
  assert!(mac.mac_display_request(&json!({"screenId":0,"resolutionType":4,"width":1920,"height":1080,"logicalWidth":960,"logicalHeight":540}),true).is_err());
  assert!(mac.begin_mac_virtual(&crate::virtual_display::VirtualOpRequest{create:true,id:None,width:1920,height:1080},1,None).is_err());
  let info=&snap["inventorySummary"];
  assert_eq!(info["screenTypes"],json!([0]));assert_eq!(info["missingType"],1);assert_eq!(info["missingTrack"],1);
  assert_eq!(info["hasCurrent"],false);assert_eq!(info["currentMatched"],true);assert_eq!(info["missingTiers"],0);
  assert!(!info.to_string().contains("private"));
  let mut non_mac=AdvancedControls::default();
  non_mac.observe(&wire);
  assert!(non_mac.screens[0]["screenType"].is_null()&&!non_mac.input_blocked()&&!non_mac.needs_single_stream_frame());
  for multi in [true,false]{
   let mut restricted=AdvancedControls::default();restricted.set_mac_target(true);
   restricted.set_mac_multi(multi);restricted.set_mac_assist(!multi);
   restricted.observe(&wire);
   assert_eq!(restricted.input_blocked(),multi);
   assert_eq!(restricted.basic_input_only,!multi);
   assert_eq!(restricted.needs_single_stream_frame(),!multi);
  }
 }
 #[test]fn mac_assist_real_single_screen_omitted_type_and_track(){
  let mut a=AdvancedControls::default();a.set_mac_target(true);a.set_mac_assist(true);
  assert!(a.input_blocked());
  let mut row=vec![];crate::wire::int(1,7,&mut row);
  let rect=rect_bytes(1440,900,2880,1800);
  for n in [3,4,6]{crate::wire::bytes(n,&rect,&mut row);}
  observe_screens(&mut a,&[row.clone()],7);
  let state=a.snapshot();
  assert_eq!(state["inventorySummary"],json!({"screenCount":1,"screenTypes":[0],"missingType":1,
   "missingTrack":1,"missingDimensions":0,"missingTiers":0,"hasCurrent":true,"currentMatched":true,
   "trackZero":1,"otherTracks":0,"currentOnZero":true,"malformed":false,
   "screenRows":[{"index":1,"screenType":null,"primary":null,"track":null,"current":true}]}));
  assert!(a.inventory_received && a.basic_input_only && !a.input_blocked() && a.needs_single_stream_frame());
  assert_eq!(state["switchCommandSupported"],false);
  assert_eq!(a.active_id(),Some(7));
  for ready in [false,true] {
   let blocked=a.peer_input_blocked(|epoch|ready && epoch==a.epoch());
   assert_eq!(blocked,!ready);
   assert_eq!(crate::input::mac_input_heartbeat_due(true,true,false,blocked,false,false),ready);
  }
  assert!(a.prepare_switch(&json!({"id":7,"confirmed":true})).is_err());
  assert!(a.mac_display_request(&json!({"screenId":7,"resolutionType":4}),true).is_err());
  assert!(a.begin_mac_virtual(&crate::virtual_display::VirtualOpRequest{create:true,id:None,width:1920,height:1080},1,None).is_err());
  let cmd=json!({"displayEpoch":a.epoch(),"rejectedInventories":a.rejected_inventories});
  assert!(a.input_current(&cmd));
  let mut missing=vec![];crate::wire::int(1,7,&mut missing);
  observe_screens(&mut a,&[missing.clone()],7);
  assert!(a.basic_input_only && !a.input_blocked() && a.needs_single_stream_frame());
  let mut corrupt=missing.clone();crate::wire::bytes(4,&[0xff],&mut corrupt);
  for rows in [vec![],vec![row.clone(),row.clone()],vec![row.clone(),screen_with(8,-1,Some(0),&[])],
               vec![screen_with(7,1,Some(0),&[])],vec![screen_with(7,-1,Some(0),&[])],
               vec![screen_with(7,0,Some(3),&[])],vec![screen_with(7,0,Some(1),&[])],
               vec![screen_with(8,0,Some(0),&[])],vec![corrupt]]{
   observe_screens(&mut a,&rows,7);
   assert!(a.input_blocked() && !a.basic_input_only && !a.input_current(&cmd));
  }
  observe_screens(&mut a,&[missing],7);
  assert!(a.input_blocked());
  observe_screens(&mut a,&[row],7);
  assert!(a.input_blocked() && a.epoch()>0);
  a.observe_frame(true,true);
  assert!(!a.input_blocked() && !a.input_current(&cmd));
  assert!(a.peer_input_blocked(|epoch|epoch==0));
 }

 #[test]
 fn mac_loginwindow_with_secondary_track_waits_for_a_frame_and_keeps_basic_input() {
  let mut mac = AdvancedControls::default();
  mac.set_mac_target(true);
  let mode = (960, 540, 1920, 1080);
  let geometry = rect_bytes(mode.0, mode.1, mode.2, mode.3);
  let mut active = vec![];
  crate::wire::int(1, 7, &mut active);
  for field in [3, 4, 6] {
   crate::wire::bytes(field, &geometry, &mut active);
  }
  let rows = [active, screen_with(8, 1, None, &[mode])];
  let initial_epoch = mac.epoch();
  observe_screens(&mut mac, &rows, 7);
  let epoch = mac.epoch();
  assert!(epoch > initial_epoch);
  assert!(mac.input_blocked() && mac.accepts_media());
  assert!(mac.basic_input_only && mac.needs_single_stream_frame());
  assert_eq!(mac.active_id(), Some(7));
  assert_eq!(mac.screens.len(), 1);
  let diagnostics = mac.inventory_diagnostics();
  let summary = &diagnostics["inventorySummary"];
  assert_eq!(summary["missingTrack"], 1);
  assert_eq!(summary["missingType"], 2);
  assert_eq!(summary["screenRows"], json!([
   {"index": 1, "screenType": null, "primary": null, "track": null, "current": true},
   {"index": 2, "screenType": null, "primary": null, "track": 1, "current": false}
  ]));

  mac.observe_frame(false, false);
  assert!(mac.input_blocked());
  mac.observe_frame(true, true);
  assert!(!mac.input_blocked());
  assert!(mac.prepare_switch(&json!({"id": 7, "confirmed": true})).is_err());
  assert!(mac.published_resolution_tier(7, Some(1920), Some(1080), Some(960), Some(540)).is_err());
  observe_screens(&mut mac, &rows, 7);
  assert_eq!(mac.epoch(), epoch);
  assert!(!mac.input_blocked());

  let complete = [screen_with(7, 0, Some(0), &[mode]), screen_with(8, -1, Some(0), &[mode])];
  observe_screens(&mut mac, &complete, 7);
  assert!(!mac.basic_input_only && !mac.input_blocked());
  assert!(mac.prepare_switch(&json!({"id": 8, "confirmed": true})).is_ok());
 }

 #[test]
 fn mac_defaulted_physical_primary_supports_virtual_displays_and_safe_fallback() {
  let mode = (960, 540, 1920, 1080);
  let geometry = rect_bytes(mode.0, mode.1, mode.2, mode.3);
  let mut primary = vec![];
  crate::wire::int(1, 7, &mut primary);
  for field in [3, 4, 6] {
   crate::wire::bytes(field, &geometry, &mut primary);
  }
  crate::wire::int(7, 1, &mut primary);
  let secondary = screen_with(8, 1, None, &[mode]);
  let physical_rows = [primary.clone(), secondary.clone()];
  let mut inactive_primary = primary;
  crate::wire::int(12, (-1_i64) as u64, &mut inactive_primary);

  for kind in [1, 2] {
   let mut mac = AdvancedControls::default();
   mac.set_mac_target(true);
   observe_screens(&mut mac, &physical_rows, 7);
   assert_eq!(mac.mac_primary(), Some(7));
   assert_eq!(mac.screens.len(), 2);
   assert!(mac.input_blocked());
   assert_eq!(mac.snapshot()["switchCommandSupported"], true);
   mac.observe_frame(true, true);
   assert!(!mac.input_blocked());

   let seq = 42;
   let mut super_reply = json!({"seq": seq, "state": "ok", "enter": true});
   if kind == 1 {
    let create = crate::virtual_display::VirtualOpRequest { create: true, id: None, width: 1920, height: 1080 };
    mac.begin_mac_virtual(&create, seq, Some(mac.generation)).unwrap();
    let mut header = vec![];
    crate::wire::int(1, seq, &mut header);
    let mut reply = vec![];
    crate::wire::bytes(1, &header, &mut reply);
    crate::wire::bytes(8, &[], &mut reply);
    mac.observe(&crate::wire::envelope(seq, 22, &reply));
    assert!(mac.virtual_ops.pending());
   } else {
    mac.mac_super_started(seq,true);
    mac.resolve_mac_super(&mut super_reply);
    assert_eq!(super_reply["state"], "pending");
   }

   let mut added = physical_rows.to_vec();
   added.push(screen_with(9, -1, Some(kind), &[mode]));
   observe_screens(&mut mac, &added, 7);
   if kind == 1 {
    assert_eq!(mac.virtual_ops.snapshot()["state"], "ok");
   } else {
    super_reply["state"] = json!("ok");
    mac.resolve_mac_super(&mut super_reply);
    assert!(!mac.waiting_for_mac_super() && mac.super_screen_active());
   }

   mac.prepare_owned_switch(&json!({"id": 9, "confirmed": true}), true).unwrap();
   mac.mark_sent(true);
   observe_screens(&mut mac, &added, 7);
   assert!(mac.input_blocked() && !mac.accepts_media());
   let switched = [inactive_primary.clone(), secondary.clone(), screen_with(9, 0, Some(kind), &[mode])];
   observe_screens(&mut mac, &switched, 9);
   assert!(mac.input_blocked() && mac.accepts_media());
   mac.observe_frame(true, true);
   assert_eq!(mac.active_id(), Some(9));
   assert!(!mac.input_blocked());

   observe_screens(&mut mac, &physical_rows, 7);
   let fallback = mac.fallback_failed_switch().unwrap();
   assert_eq!(fallback.id, 7);
   assert!(mac.start_switch_send(fallback.seq, fallback.epoch));
   mac.mark_sent(true);
   observe_screens(&mut mac, &physical_rows, 7);
   assert!(mac.input_blocked());
   mac.observe_frame(true, true);
   assert_eq!(mac.active_id(), Some(7));
   assert!(!mac.input_blocked());
  }
 }

 #[test]
 fn mac_defaulted_primary_does_not_grant_topology_with_duplicate_primary_or_tracks() {
  let mode = (960, 540, 1920, 1080);
  let primary = screen_with(0, 0, None, &[mode]);
  let secondary = screen_with(8, 1, None, &[mode]);
  let mut duplicate_primary = secondary.clone();
  crate::wire::int(7, 1, &mut duplicate_primary);
  for rows in [
   vec![primary.clone(), duplicate_primary],
   vec![primary.clone(), secondary.clone(), screen_with(9, 1, Some(1), &[mode])],
   vec![primary.clone(), screen_with(8, 0, None, &[mode])],
  ] {
   let mut mac = AdvancedControls::default();
   mac.set_mac_target(true);
   observe_screens(&mut mac, &rows, 0);
   mac.observe_frame(true, true);
   assert_eq!(mac.mac_primary(), None);
   assert_eq!(mac.snapshot()["switchCommandSupported"], false);
  }
 }

 #[test]
 fn mac_loginwindow_with_secondary_track_rejects_ambiguous_or_pending_routes() {
  let mode = (960, 540, 1920, 1080);
  let active = screen_with(7, 0, None, &[mode]);
  let secondary = screen_with(8, 1, None, &[mode]);
  for (rows, current) in [
   ([active.clone(), screen_with(8, 0, None, &[mode])], 7),
   ([active.clone(), screen_with(7, 1, None, &[mode])], 7),
   ([active.clone(), screen_with(8, MAX_SCREENS as i64, None, &[mode])], 7),
   ([active.clone(), screen_with(8, 1, Some(1), &[mode])], 7),
   ([active.clone(), secondary.clone()], 8),
  ] {
   let mut mac = AdvancedControls::default();
   mac.set_mac_target(true);
   observe_screens(&mut mac, &rows, current);
   mac.observe_frame(true, true);
   assert!(mac.input_blocked() && !mac.basic_input_only);
  }

  let rows = [active, secondary];
  for multi in [true, false] {
   let mut mac = AdvancedControls::default();
   mac.set_mac_target(true);
   mac.set_mac_multi(multi);
   mac.set_mac_assist(!multi);
   observe_screens(&mut mac, &rows, 7);
   assert!(mac.input_blocked() && !mac.basic_input_only);
  }
  let mut mac = AdvancedControls::default();
  mac.set_mac_target(true);
  observe_screens(&mut mac, &[screen_with(7, 0, Some(0), &[mode])], 7);
  mac.prepare_switch(&json!({"id": 7, "confirmed": true})).unwrap();
  mac.mark_sent(true);
  observe_screens(&mut mac, &rows, 7);
  mac.observe_frame(true, true);
  assert!(mac.input_blocked() && !mac.basic_input_only);
 }

 #[test]fn mac_loginwindow_repeated_minimal_lists_keep_input_without_selecting_a_screen(){
  let mut mac=AdvancedControls::default();mac.set_mac_target(true);
  let primary=screen_with(0,0,Some(0),&[]);
  let command=json!({"displayEpoch":mac.epoch(),"rejectedInventories":0});
  assert!(!mac.input_blocked()&&mac.needs_single_stream_frame()&&mac.input_current(&command));
  for (rows,current,reason) in [
   (vec![],0,"screen_inventory_empty"),
   (vec![],44,"screen_inventory_empty"),
   (vec![vec![]],0,"screen_geometry_missing"),
   (vec![screen_with(0,0,Some(0),&[(0,0,0,0)])],0,"screen_geometry_missing"),
   (vec![primary.clone()],8,"screen_current_not_in_inventory"),
  ]{
   let epoch=mac.epoch();
   for _ in 0..3{observe_screens(&mut mac,&rows,current);}
   let s=mac.snapshot();
   assert_eq!(s["lastInventoryRejection"],reason);
   assert_eq!(s["basicInputOnly"],true);assert_eq!(s["inventoryReceived"],false);
   assert!(!mac.input_blocked()&&mac.accepts_media()&&mac.active_id().is_none());
   assert!(mac.input_current(&command)&&mac.needs_single_stream_frame());
   assert!(mac.prepare_switch(&json!({"id":0,"confirmed":true})).is_err());
   assert!(mac.published_resolution_tier(0,Some(1920),Some(1080),Some(1920),Some(1080)).is_err());
   observe_screens(&mut mac,&[primary.clone()],0);
   assert_eq!(mac.epoch(),epoch);assert!(!mac.input_blocked()&&!mac.inventory_read_only);
  }
  assert_eq!(mac.snapshot()["rejectedInventories"],0);
 }
 #[test]fn mac_unknown_types_never_authorize_input_even_with_missing_geometry(){
  for ty in [3,99,256,u64::MAX]{
   let mut short=vec![];crate::wire::int(5,ty,&mut short);
   for row in [short,screen_with(0,0,Some(ty),&[])]{
    let mut a=AdvancedControls::default();a.set_mac_target(true);
    observe_screens(&mut a,&[row],0);
    assert!(a.input_blocked()&&!a.basic_input_only&&a.screens.is_empty());
    assert_eq!(a.snapshot()["inventorySummary"]["missingType"],0);
    assert_ne!(a.snapshot()["inventorySummary"]["screenTypes"][0],0);
    observe_screens(&mut a,&[],0);
    assert!(a.input_blocked());
   }
  }
 }
 #[test]fn mac_ambiguous_recovery_requires_a_new_epoch_even_for_the_same_screen(){
  for extra in [screen_with(4,0,Some(0),&[]),screen_with(4,1,Some(0),&[]),
                screen_with(4,1,Some(99),&[]),screen_with(4,0,None,&[])]{
   for interrupted in [false,true]{
    let mut a=AdvancedControls::default();a.set_mac_target(true);
    let primary=screen_with(0,0,Some(0),&[]);
    observe_screens(&mut a,&[primary.clone()],0);
    let epoch=a.epoch();
    observe_screens(&mut a,&[primary.clone(),extra.clone()],0);
    assert!(a.input_blocked()&&a.mac_track_ambiguous());
    a.observe_frame(true,true);
    if interrupted{observe_screens(&mut a,&[],0);assert!(a.input_blocked());}
    observe_screens(&mut a,&[primary.clone()],0);
    assert!(a.epoch()>epoch&&a.input_blocked());
    a.observe_frame(false,false);assert!(a.input_blocked());
    a.observe_frame(true,true);assert!(!a.input_blocked());
    let recovered=a.epoch();
    observe_screens(&mut a,&[primary],0);
    assert_eq!(a.epoch(),recovered);assert!(!a.input_blocked());
   }
  }
 }
 #[test]fn mac_text_rebind_publishes_epoch_before_accepting_frames(){
  let mut a=AdvancedControls::default();a.set_mac_target(true);
  let primary=screen_with(0,0,Some(0),&[]);
  observe_screens(&mut a,&[primary.clone(),screen_with(4,0,Some(0),&[])],0);
  assert!(a.input_blocked());
  let old=a.epoch();
  let mut payload=vec![];crate::wire::bytes(1,&primary,&mut payload);
  let text=crate::wire::envelope(2,7,&payload);
  let mut decoder_epoch=old;
  a.observe_channel(&text,false,|epoch|decoder_epoch=epoch);
  // video.cpp accepts frames only for the epoch published to the decoder.
  assert_ne!(decoder_epoch,old);
  assert_eq!(a.epoch(),decoder_epoch);
  assert!(a.input_blocked()&&a.accepts_media());
  a.observe_frame(old==decoder_epoch,true);assert!(a.input_blocked());
  a.observe_frame(a.epoch()==decoder_epoch,true);assert!(!a.input_blocked());
  a.observe_channel(&text,false,|_|panic!("unchanged epoch"));
 }
 #[test]fn mac_explicit_single_physical_zero_recovers_latched_login_without_geometry(){
  let mut a=AdvancedControls::default();a.set_mac_target(true);
  let primary=screen_with(0,0,Some(0),&[]);
  observe_screens(&mut a,&[primary,screen_with(4,0,Some(0),&[])],0);
  observe_screens(&mut a,&[],0);
  let old=a.epoch();
  let mut row=vec![];
  crate::wire::int(5,0,&mut row);crate::wire::int(12,0,&mut row);
  observe_screens(&mut a,&[row.clone()],0);
  let next=a.epoch();
  assert!(next>old&&a.input_blocked()&&a.accepts_media());
  observe_screens(&mut a,&[row.clone()],0);
  assert_eq!(a.epoch(),next);
  a.observe_frame(false,false);assert!(a.input_blocked()&&a.mapping_uncertain);
  observe_screens(&mut a,&[],0);a.observe_frame(true,true);
  assert!(a.input_blocked()&&a.mapping_uncertain);
  observe_screens(&mut a,&[row],0);
  assert!(a.input_blocked()&&a.epoch()>next);
  a.observe_frame(true,true);
  assert!(!a.input_blocked()&&!a.mapping_uncertain&&a.basic_input_only&&a.active_id().is_none());
  assert!(a.prepare_switch(&json!({"id":0,"confirmed":true})).is_err());
  assert!(!a.input_current(&json!({"displayEpoch":old,"rejectedInventories":a.rejected_inventories})));
 }
 #[test]fn mac_latched_login_rejects_uncertain_rows_and_in_flight_switch(){
  let row=|kind:Option<u64>,track:Option<u64>|{
   let mut r=vec![];if let Some(k)=kind{crate::wire::int(5,k,&mut r);}
   if let Some(t)=track{crate::wire::int(12,t,&mut r);}r
  };
  let clean=row(Some(0),Some(0));
  let primary=screen_with(0,0,Some(0),&[]);
  for (rows,current) in [(vec![row(None,Some(0))],0),(vec![row(Some(0),None)],0),
   (vec![row(Some(99),Some(0))],0),(vec![row(Some(0),Some(1))],0),
   (vec![clean.clone()],7),(vec![clean.clone(),screen_with(7,0,Some(0),&[])],0)]{
   let mut a=AdvancedControls::default();a.set_mac_target(true);
   observe_screens(&mut a,&[primary.clone(),screen_with(4,0,Some(0),&[])],0);
   observe_screens(&mut a,&rows,current);
   a.observe_frame(true,true);
   assert!(a.input_blocked()&&!a.basic_input_only);
  }
  let mut a=AdvancedControls::default();a.set_mac_target(true);
  observe_screens(&mut a,&[primary],0);
  a.prepare_switch(&json!({"id":0,"confirmed":true})).unwrap();a.mark_sent(true);
  observe_screens(&mut a,&[clean],0);a.observe_frame(true,true);
  assert!(a.input_blocked()&&!a.accepts_media());
 }
 #[test]fn mac_first_bad_message_survives_unsampled_recovery_without_identifiers(){
  let mut a=AdvancedControls::default();a.set_mac_target(true);
  let mut row=screen_with(87654321,0,Some(0),&[]);
  crate::wire::bytes(10,b"private name",&mut row);
  observe_screens(&mut a,&[row.clone()],87654321);
  observe_screens(&mut a,&[row.clone(),screen_with(1,0,Some(0),&[])],87654321);
  observe_screens(&mut a,&[],0);
  observe_screens(&mut a,&[row],87654321);
  let d=a.inventory_diagnostics();
  assert_eq!(d["firstInventoryAnomaly"]["reason"],"screen_track_ambiguous");
  assert_eq!(d["firstInventoryAnomaly"]["summary"]["trackZero"],2);
  assert_eq!(d["firstInventoryAnomaly"]["blocked"],true);
  assert_eq!(d["inventorySummary"]["screenCount"],1);
  assert_eq!(d["inventoryReason"],"");
  assert!(!d.to_string().contains("87654321")&&!d.to_string().contains("private name"));
 }
 #[test]fn mac_partial_row_must_not_confirm_switch_or_clear_conflict(){
  let mut short=vec![];crate::wire::int(5,0,&mut short);
  crate::wire::bytes(6,&rect_bytes(960,540,1920,1080),&mut short);
  let primary=screen_with(0,0,Some(0),&[]);
  let mut a=AdvancedControls::default();a.set_mac_target(true);
  observe_screens(&mut a,&[primary.clone()],0);
  a.prepare_switch(&json!({"id":0,"confirmed":true})).unwrap();a.mark_sent(true);
  observe_screens(&mut a,&[short],0);
  a.observe_frame(true,true);
  assert!(a.input_blocked()&&!a.accepts_media());
  let mut b=AdvancedControls::default();b.set_mac_target(true);
  observe_screens(&mut b,&[primary.clone(),screen_with(4,0,Some(0),&[])],0);
  observe_screens(&mut b,&[],0);
  observe_screens(&mut b,&[screen_with(0,0,None,&[])],0);
  assert!(b.input_blocked());
 }
 #[test]fn mac_basic_mapping_change_invalidates_queued_input_until_new_frame(){
  for (before,after) in [(None,Some(0)),(Some(0),None),(None,None)]{
   let mut a=AdvancedControls::default();a.set_mac_target(true);
   observe_screens(&mut a,&[screen_with(0,0,before,&[])],0);
   let command=json!({"displayEpoch":a.epoch(),"rejectedInventories":0});
   assert!(a.input_current(&command)&&!a.input_blocked());
   observe_screens(&mut a,&[screen_with(4,0,after,&[])],4);
   assert!(!a.input_current(&command)&&a.input_blocked());
   a.observe_frame(true,true);
   assert!(!a.input_blocked()&&a.active_id()==Some(4));
   let epoch=a.epoch();
   observe_screens(&mut a,&[screen_with(8,0,Some(0),&[])],8);
   assert!(a.input_blocked()&&a.epoch()>epoch);
   a.observe_frame(true,true);
   assert!(!a.input_blocked()&&a.active_id()==Some(8));
  }
 }
 #[test]fn mac_filtered_target_cannot_acknowledge_virtual_or_super_removal(){
  for kind in [1,2]{
   let mut a=AdvancedControls::default();a.set_mac_target(true);
   observe_screens(&mut a,&[screen_with(0,-1,Some(0),&[]),screen_with(4,0,Some(kind),&[])],4);
   let mut reply=json!({"seq":31,"state":"ok","enter":false});
   if kind==1{
    let op=crate::virtual_display::VirtualOpRequest{create:false,id:Some(4),width:0,height:0};
    a.begin_mac_virtual(&op,31,Some(a.generation)).unwrap();
    a.observe(&crate::wire::envelope(31,22,&[10,2,8,31,74,0]));
   }else{a.mac_super_started(31,false);}
   let primary=screen_with(0,0,Some(0),&[]);
   observe_screens(&mut a,&[primary.clone(),screen_with(4,-1,Some(99),&[])],0);
   a.resolve_mac_super(&mut reply);
   assert!(a.input_blocked()&&a.fallback_failed_switch().is_none());
   assert!(a.virtual_ops.pending()||a.waiting_for_mac_super());
   observe_screens(&mut a,&[primary],0);
   a.resolve_mac_super(&mut json!({"seq":31,"state":"ok","enter":false}));
   assert!(!a.virtual_ops.pending()&&!a.waiting_for_mac_super());
   assert!(a.input_blocked()&&a.fallback_failed_switch().is_some());
  }
 }
 #[test]fn mac_partial_dimensions_and_absent_tiers_never_supply_a_mode(){
  for dims in [vec![3,4],vec![5,6],vec![3,4,5],vec![3,4,5,6]]{
   let mut mac=AdvancedControls::default();mac.set_mac_target(true);
   let mut rect=vec![];
   for dim in &dims{crate::wire::int(*dim,if dim%2==0{1080}else{1920},&mut rect);}
   let mut row=vec![];crate::wire::int(5,0,&mut row);crate::wire::bytes(4,&rect,&mut row);
   if dims.len()<4{crate::wire::bytes(3,&rect,&mut row);}
   observe_screens(&mut mac,&[row],0);
   assert!(!mac.input_blocked());assert_eq!(mac.snapshot()["inventorySummary"]["missingTiers"],1);
   assert!(mac.published_resolution_tier(0,Some(1920),Some(1080),Some(1920),Some(1080)).is_err());
   assert!(mac.mac_display_request(&json!({"screenId":0,"resolutionType":4,"width":1920,"height":1080,"logicalWidth":1920,"logicalHeight":1080}),true).is_err());
  }
 }
 #[test]fn mac_empty_current_rect_falls_back_to_fresh_initial_rect_but_rejects_partial_current(){
  let valid_init=rect_bytes(960,540,1920,1080);
  // Empty bytes in field 4 with valid field 6 in same packet succeeds.
  let mut empty_cur=vec![];
  crate::wire::int(1,0,&mut empty_cur);
  crate::wire::int(5,0,&mut empty_cur);
  crate::wire::int(12,0,&mut empty_cur);
  crate::wire::bytes(4,&[],&mut empty_cur);
  crate::wire::bytes(6,&valid_init,&mut empty_cur);
  let mut a=AdvancedControls::default();a.set_mac_target(true);
  observe_screens(&mut a,&[empty_cur],0);
  assert!(!a.input_blocked()&&a.snapshot()["inventoryReceived"]==true);
  // All-zero field 4 with valid field 6 in same packet succeeds.
  let zero_rect=rect_bytes(0,0,0,0);
  let mut zero_cur=vec![];
  crate::wire::int(1,0,&mut zero_cur);
  crate::wire::int(5,0,&mut zero_cur);
  crate::wire::int(12,0,&mut zero_cur);
  crate::wire::bytes(4,&zero_rect,&mut zero_cur);
  crate::wire::bytes(6,&valid_init,&mut zero_cur);
  let mut b=AdvancedControls::default();b.set_mac_target(true);
  observe_screens(&mut b,&[zero_cur],0);
  assert!(!b.input_blocked()&&b.snapshot()["inventoryReceived"]==true);
  // Non-zero partial field 4 (malformed) is still rejected.
  let mut bad_rect=vec![];crate::wire::int(5,1920,&mut bad_rect);crate::wire::int(6,0,&mut bad_rect);
  let mut bad_cur=vec![];
  crate::wire::int(1,0,&mut bad_cur);
  crate::wire::int(5,0,&mut bad_cur);
  crate::wire::int(12,0,&mut bad_cur);
  crate::wire::bytes(4,&bad_rect,&mut bad_cur);
  crate::wire::bytes(6,&valid_init,&mut bad_cur);
  let mut c=AdvancedControls::default();c.set_mac_target(true);
  observe_screens(&mut c,&[bad_cur],0);
  assert_eq!(c.snapshot()["lastInventoryRejection"],"screen_geometry_missing");
 }
 #[test]fn mac_single_track_recovery_after_truncated_header_and_transport_restart(){
  let mut mac=AdvancedControls::default();mac.set_mac_target(true);
  mac.observe(&[8,1,16,1,58,5,0]);
  assert!(mac.input_blocked());assert_eq!(mac.snapshot()["inventorySummary"]["malformed"],true);
  observe_screens(&mut mac,&[],0);
  assert!(!mac.input_blocked()&&mac.needs_single_stream_frame());
  observe_screens(&mut mac,&[screen_with(0,0,Some(0),&[]),screen_with(4,-1,Some(0),&[])],0);
  mac.transport_restart();
  observe_screens(&mut mac,&[],0);
  assert!(mac.input_blocked());
  mac.observe_frame(true,true);
  assert!(!mac.input_blocked()&&mac.needs_single_stream_frame());
 }
 #[test]fn mac_ambiguous_tracks_and_unknown_current_cannot_fall_through_to_basic_input(){
  let primary=screen_with(0,0,Some(0),&[]);
  for (rows,current) in [
   (vec![primary.clone(),screen_with(7,-1,Some(99),&[])],7),
   (vec![primary.clone(),screen_with(7,0,Some(99),&[])],0),
   (vec![primary.clone(),screen_with(7,0,Some(0),&[])],0),
   (vec![primary.clone(),screen_with(0,-1,Some(0),&[])],0),
   (vec![primary.clone(),screen_with(7,1,Some(0),&[])],7),
   (vec![screen_with(0,-1,Some(0),&[])],0),
   (vec![vec![],screen_with(7,0,Some(0),&[])],0),
   (vec![vec![],screen_with(0,-1,Some(0),&[])],0),
  ]{
   let mut mac=AdvancedControls::default();mac.set_mac_target(true);
   observe_screens(&mut mac,&rows,current);
   assert!(mac.input_blocked()&&!mac.basic_input_only);
   assert!(!mac.input_current(&json!({"displayEpoch":0,"rejectedInventories":0})));
   observe_screens(&mut mac,&[],0);assert!(mac.input_blocked());
   observe_screens(&mut mac,&[primary.clone()],0);
   // Restoring a different physical mapping starts a new decoder epoch.
   if mac.epoch()>0{assert!(mac.input_blocked());mac.observe_frame(true,true);}
   assert!(!mac.input_blocked());
  }
 }
 #[test]fn mac_switch_cannot_be_confirmed_by_a_partial_or_implicit_list(){
  for rows in [vec![],vec![screen_with(0,0,None,&[])]]{
   let mut mac=AdvancedControls::default();mac.set_mac_target(true);
   observe_screens(&mut mac,&[screen_with(0,0,Some(0),&[])],0);
   mac.prepare_switch(&json!({"id":0,"confirmed":true})).unwrap();mac.mark_sent(true);
   observe_screens(&mut mac,&rows,0);mac.observe_frame(true,true);
   assert!(!mac.inventory_read_only&&!mac.accepts_media()&&mac.input_blocked());
  }
 }
 #[test]fn mac_virtual_capture_survives_bad_list_but_real_removal_requires_new_primary_and_frame(){
  for kind in [1,2]{for switched in [false,true]{
   let mut a=AdvancedControls::default();a.set_mac_target(true);
   let rows=[screen_with(0,-1,Some(0),&[]),screen_with(4,0,Some(kind),&[])];
   observe_screens(&mut a,&rows,4);
   if switched{
    a.prepare_owned_switch(&json!({"id":4,"confirmed":true}),true).unwrap();a.mark_sent(true);
    observe_screens(&mut a,&rows,4);
    a.observe(&crate::wire::envelope(1,8,&[16,4]));
    a.observe_frame(true,true);assert!(!a.input_blocked());
   }
   let epoch=a.epoch();
   for _ in 0..2 {observe_screens(&mut a,&[],4);assert!(a.input_blocked()&&a.accepts_media()&&a.inventory_read_only);}
   observe_screens(&mut a,&rows,4);assert!(!a.input_blocked());assert_eq!(a.epoch(),epoch);
   observe_screens(&mut a,&[],4);
   let primary=[screen_with(0,0,Some(0),&[])];
   observe_screens(&mut a,&primary,0);
   let fb=a.fallback_failed_switch().unwrap();assert_eq!(fb.id,0);assert!(fb.epoch>epoch);
   assert!(a.start_switch_send(fb.seq,fb.epoch));a.mark_sent(true);
   a.observe_frame(true,true);assert!(a.input_blocked());
   observe_screens(&mut a,&primary,0);assert!(a.input_blocked());
   a.observe_frame(true,true);assert!(!a.input_blocked());
  }}
 }
 #[test]fn mac_rejects_pre_interruption_input_even_if_the_list_has_already_recovered(){
  let mut a=AdvancedControls::default();a.set_mac_target(true);
  let rows=[screen_with(0,0,Some(0),&[])];
  observe_screens(&mut a,&rows,0);
  let mut command=json!({"displayEpoch":a.epoch(),"rejectedInventories":0});
  assert!(a.input_current(&command));
  a.observe(&[7<<3,1]); // Message 7 with the wrong wire type
  assert!(a.input_blocked()&&a.inventory_read_only);
  observe_screens(&mut a,&rows,0);
  assert!(!a.input_blocked()&&!a.input_current(&command));
  command["rejectedInventories"]=json!(1);
  assert!(a.input_current(&command));
  a.transport_restart();a.observe_frame(true,true);
  assert!(!a.input_blocked()&&!a.input_current(&command));
  command["displayEpoch"]=json!(a.epoch());
  assert!(a.input_current(&command));
  assert!(AdvancedControls::default().input_current(&json!({})));
 }
 #[test]fn mac_truncated_list_and_changed_physical_mapping_require_a_new_frame(){
  let mut a=AdvancedControls::default();a.set_mac_target(true);
  observe_screens(&mut a,&[screen_with(0,0,Some(0),&[])],0);
  let epoch=a.epoch();
  a.observe(&[8,1,58,5,0]);
  assert!(a.inventory_read_only&&a.input_blocked());
  observe_screens(&mut a,&[screen_with(1,-1,Some(0),&[])],1);
  assert!(a.input_blocked()&&a.active_id().is_none());
  observe_screens(&mut a,&[screen_with(1,0,Some(0),&[])],1);
  assert!(a.epoch()>epoch&&a.input_blocked());
  a.observe_frame(true,true);
  assert!(!a.input_blocked());assert_eq!(a.active_id(),Some(1));
 }
 #[test]fn mac_bad_inventory_revokes_capture_and_non_switch_selection(){
  let mut a=AdvancedControls::default();a.set_mac_target(true);
  observe_screens(&mut a,&[screen_with(7,0,Some(0),&[])],7);
  a.capture=Some(7);a.transport_restart();a.observe_frame(true,true);
  observe_screens(&mut a,&[screen_with(7,0,Some(99),&[]),screen_with(4,-1,Some(0),&[])],7);
  assert!(a.screens.is_empty()&&a.current.is_none()&&a.capture.is_none());
  assert!(a.active_id().is_none()&&a.input_blocked());
  let row=screen_with(7,0,Some(0),&[]);
  observe_screens(&mut a,&[row.clone()],7);
  a.prepare_switch(&json!({"id":7,"confirmed":true})).unwrap();a.mark_sent(false);
  assert!(a.fallback_failed_switch().is_none(),"no reported primary");
  let mut win=AdvancedControls::default();let mut partial=vec![];
  crate::wire::int(5,1280,&mut partial);crate::wire::int(6,720,&mut partial);
  let mut row=row;crate::wire::bytes(3,&partial,&mut row);observe_screens(&mut win,&[row],7);
  assert_eq!(win.screens[0]["resolutions"][0]["width"],1280);
 }
 #[test]fn mac_single_screen_keeps_control_and_unknown_switch_is_rejected_without_state_change(){
  let rows=[screen_with(0,0,Some(0),&[(800,1280,1600,2560)])];
  let mut a=AdvancedControls::default();a.set_mac_target(true);observe_screens(&mut a,&rows,0);
  let snap=a.snapshot();assert_eq!(snap["screens"].as_array().unwrap().len(),1);assert_eq!(snap["selectedScreen"],0);assert_eq!(snap["inputBlocked"],false);
  assert_eq!(a.prepare_switch(&json!({"id":7,"confirmed":true})).err(),Some("screen_not_in_inventory"));
  assert_eq!(a.snapshot()["selectedScreen"],0);assert_eq!(a.fallback_failed_switch(),None);
 }
 #[test]fn mac_published_resolution_tier_uses_only_reported_logical_and_pixel_dimensions(){
  let rows=[screen_with(0,0,Some(0),&[(800,1280,1600,2560),(640,360,1280,720)]),screen_with(4,-1,Some(1),&[(1920,1080,1920,1080)])];
  let mut a=AdvancedControls::default();a.set_mac_target(true);observe_screens(&mut a,&rows,0);
  let tier=a.published_resolution_tier(0,Some(1600),Some(2560),Some(800),Some(1280)).unwrap();
  assert_eq!((tier["logicalWidth"].as_u64(),tier["logicalHeight"].as_u64(),tier["width"].as_u64(),tier["height"].as_u64()),(Some(800),Some(1280),Some(1600),Some(2560)));
  assert_eq!(a.published_resolution_tier(0,Some(1600),Some(2560),None,None).err(),Some("resolution_not_published"));
  assert_eq!(a.published_resolution_tier(0,Some(1600),Some(2560),Some(800),None).err(),Some("resolution_not_published"));
  assert_eq!(a.published_resolution_tier(0,Some(1600),Some(2560),Some(1024),Some(768)).err(),Some("resolution_not_published"));
  assert_eq!(a.published_resolution_tier(0,Some(1440),Some(900),Some(720),Some(450)).err(),Some("resolution_not_published"));
  assert_eq!(a.published_resolution_tier(4,Some(1920),Some(1080),Some(1920),Some(1080)).unwrap()["width"],1920);
  let mut win=AdvancedControls::default();observe_screens(&mut win,&rows,0);
  assert_eq!(win.published_resolution_tier(4,Some(1920),Some(1080),Some(1920),Some(1080)).unwrap()["width"],1920);
  // A tier missing any of the four wire dimensions is never synthesized from another field.
  let mut row=vec![];crate::wire::int(3,800,&mut row);crate::wire::int(4,1280,&mut row);crate::wire::int(5,1600,&mut row);
  let geom=rect_bytes(800,1280,1600,2560);let mut s=vec![];crate::wire::int(1,0,&mut s);crate::wire::bytes(6,&geom,&mut s);crate::wire::bytes(4,&geom,&mut s);crate::wire::bytes(3,&row,&mut s);crate::wire::int(5,0,&mut s);crate::wire::int(12,0,&mut s);
  let mut p=vec![];crate::wire::bytes(1,&s,&mut p);crate::wire::int(2,0,&mut p);
  let mut miss=AdvancedControls::default();miss.set_mac_target(true);miss.observe(&crate::wire::envelope(1,7,&p));
  let miss_snap=miss.snapshot();assert_eq!(miss_snap["screens"][0]["resolutions"].as_array().unwrap().len(),0);
  assert_eq!(miss.published_resolution_tier(0,Some(1600),Some(2560),Some(800),Some(1280)).err(),Some("resolution_not_published"));
 }

}
