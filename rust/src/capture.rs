//! Live adapter around the RTP receiver. Bounded metadata; no video recording.
use crate::media;
use serde_json::{json,Value};
use std::time::Instant;
use webrtc::rtp::packet::Packet;
use std::collections::{HashSet,VecDeque};
extern "C" { fn s5_submit_oriented_epoch(data:*const u8,len:usize,ts:u32,flags:u32,epoch:u64,orientation:u32)->i32; fn s26_discontinuity(); fn s5_submit_slot_oriented_epoch(slot:u32,generation:u32,data:*const u8,len:usize,ts:u32,flags:u32,epoch:u64,orientation:u32)->i32; fn s5_video_slot_discontinuity(slot:u32,generation:u32); }

/// A discontinuity must drop the RTP timestamp baseline for every codec. Previously only
/// HEVC cleared it, so a single long H.264 pause (HarmonyOS PC VFR) permanently rejected
/// every following frame because `last_ts` stayed frozen at the pre-pause value.
fn reset_discontinuity_state(codec: u32, last_ts: &mut Option<u32>, ticks: &mut i64, nals: &mut crate::nal_policy::NalPolicy) {
    *last_ts = None;
    if codec == 2 {
        *nals = crate::nal_policy::NalPolicy::default();
        *ticks = 0;
    }
}

pub async fn wait_for_reorder_deadline(deadline: Option<Instant>) {
    match deadline {
        Some(deadline) => tokio::time::sleep_until(deadline.into()).await,
        None => std::future::pending().await,
    }
}

pub struct Capture {
 cvo_id:u8, orientations:crate::orientation::Frames, cvo_packets:u64, cvo_rejected:u64, last_orientation:u32,
 slot:Option<(u32,u32)>, receiver:media::Receiver, pub frames:media::FrameCounts, cause:&'static str, pub errors:Vec<String>, pub pli:u64, epoch:u64,
 packets:u64,padding:u64,payload_bytes:u64,seen:HashSet<u64>,recent:VecDeque<u64>,first:Option<u64>,highest:u64,unique:u64,duplicates:u64,reordered:u64,
 complete_aus:u64,no_picture:u64,profile_rejected:u64,timestamp_rejected:u64,oversize_rejected:u64,other_nal_rejected:u64,metadata_rejected:u64,started:Instant,last_ts:Option<u32>,ticks:i64,codec:u32,nals:crate::nal_policy::NalPolicy,pub request_pli:bool,
}
impl Capture {
 pub fn new(codec:u32)->Self{Self{cvo_id:0,orientations:crate::orientation::Frames::default(),cvo_packets:0,cvo_rejected:0,last_orientation:0,slot:None,receiver:media::Receiver::new(if codec==2{media::Codec::H265}else{media::Codec::H264}),frames:media::FrameCounts::default(),cause:"start",errors:Vec::new(),pli:0,epoch:0,packets:0,padding:0,payload_bytes:0,seen:HashSet::new(),recent:VecDeque::new(),first:None,highest:0,unique:0,duplicates:0,reordered:0,complete_aus:0,no_picture:0,profile_rejected:0,timestamp_rejected:0,oversize_rejected:0,other_nal_rejected:0,metadata_rejected:0,started:Instant::now(),last_ts:None,ticks:0,codec,nals:crate::nal_policy::NalPolicy::default(),request_pli:false}}
 pub fn for_epoch(epoch:u64,codec:u32)->Self{let mut c=Self::new(codec);c.epoch=epoch;c.request_pli=true;c}
 pub fn for_slot(epoch:u64,slot:u32,generation:u32,codec:u32)->Self{let mut c=Self::for_epoch(epoch,codec);c.slot=Some((slot,generation));c}
 fn discontinuity(&mut self,cause:&'static str){self.cause=cause;self.request_pli=true;reset_discontinuity_state(self.codec,&mut self.last_ts,&mut self.ticks,&mut self.nals);unsafe{if let Some((s,g))=self.slot{s5_video_slot_discontinuity(s,g)}else{s26_discontinuity()}};}
 fn output(&mut self,o:media::Output){
  if o.pli{self.pli+=1;self.discontinuity("rtp");}
  if o.units.len()!=o.timestamps.len(){self.metadata_rejected+=1;self.errors.push("AU timestamp metadata mismatch".into());self.discontinuity("metadata");return;}
  for (data,ts) in o.units.into_iter().zip(o.timestamps){
   self.complete_aus+=1;
   let picture=match self.nals.picture(&data,self.codec){Ok(Some(v))=>v,Ok(None)=>{self.no_picture+=1;continue},Err(e)=>{if crate::nal_policy::is_unsupported_hevc_profile(e){self.profile_rejected+=1}else{self.other_nal_rejected+=1}if self.errors.len()<8{self.errors.push(e.into())}self.discontinuity("nal");continue;}};
   if let Some(last)=self.last_ts {let Some(delta)=crate::nal_policy::rtp_delta(self.codec,last,ts)else{self.timestamp_rejected+=1;self.discontinuity("timestamp");if self.errors.len()<8{self.errors.push("invalid AU timestamp/order".into())}continue;};self.ticks+=delta;}self.last_ts=Some(ts);
   let key=picture.key;let flags=(if key{2}else{0})|(if picture.ready{8}else{0});let normalized=picture.data;
   if !crate::nal_policy::fits_native_input(normalized.len()){self.oversize_rejected+=1;if self.errors.len()<8{self.errors.push("normalized_AU_exceeds_native_limit".into())}self.discontinuity("oversize");continue;}
   let orientation=match self.orientations.take(ts){Ok(value)=>value.packed(),Err(_)=>{self.cvo_rejected+=1;self.metadata_rejected+=1;self.request_pli=true;continue;}};self.last_orientation=orientation;
   let rc=unsafe{if let Some((s,g))=self.slot{s5_submit_slot_oriented_epoch(s,g,normalized.as_ptr(),normalized.len(),ts,flags,self.epoch,orientation)}else{s5_submit_oriented_epoch(normalized.as_ptr(),normalized.len(),ts,flags,self.epoch,orientation)}};
   self.frames.note(key, rc == 0);
   if rc == 1 { self.request_pli = true; }
  }
 }
 pub fn push(&mut self,p:Packet,cvo_id:u8,arrival:Instant){self.cvo_id=cvo_id;self.orientations.set_enabled(cvo_id!=0);let h=&p.header;self.packets+=1;self.payload_bytes+=p.payload.len() as u64;if h.padding&&p.payload.is_empty(){self.padding+=1;}
  if h.version!=2||(p.payload.is_empty()&&!h.padding){if self.errors.len()<8{self.errors.push("invalid RTP header/payload".into())}self.discontinuity("header");return;}
  let seq=h.sequence_number as u64;let base=self.highest&!65535;let mut ext=if self.first.is_none(){seq}else{base+seq};if self.first.is_some(){if ext+32768<self.highest{ext+=65536}else if ext>self.highest+32768&&ext>=65536{ext-=65536}}if !self.seen.insert(ext){self.duplicates+=1;return}else{self.unique+=1;self.recent.push_back(ext);if self.recent.len()>8192{if let Some(v)=self.recent.pop_front(){self.seen.remove(&v);}}}if self.first.is_some()&&ext<self.highest{self.reordered+=1}self.first.get_or_insert(ext);self.highest=self.highest.max(ext);
  if !p.payload.is_empty(){self.receiver.stats.arrival(arrival, h.timestamp);let ext=if cvo_id==0{None}else{h.get_extension(cvo_id)};if ext.is_some(){self.cvo_packets+=1;}self.orientations.note(h.timestamp,ext.as_deref());}
  let out=self.receiver.push(media::Packet{seq:h.sequence_number,timestamp:h.timestamp,marker:h.marker,payload:p.payload.to_vec(),padding_only:h.padding&&p.payload.is_empty()});self.output(out);
 }
 pub fn reorder_deadline(&self) -> Option<Instant> { self.receiver.reorder_deadline() }
 pub fn expire(&mut self){let out=self.receiver.expire();self.output(out)}
 /// Bounded numeric-only counters for the current media epoch. No payload or error text.
 pub fn counters(&self, feedback:&crate::keyframe::Watchdog)->Value{
  let stats = &self.receiver.stats;
  json!({"gapWaitMs":self.receiver.pending_ms(Instant::now()),"gapMaxMs":stats.max_wait_ms,
   "gapRepaired":stats.repaired,"gapSkipped":stats.skipped,"late":stats.late,"jitterMs":stats.jitter_ms,
   "cause":self.cause,"feedback":feedback.counters(), "missing":self.missing(),
   "cvoId":self.cvo_id,"cvoPackets":self.cvo_packets,"cvoRejected":self.cvo_rejected,"orientation":self.last_orientation,"epoch":self.epoch,"packets":self.packets,"padding":self.padding,"payloadBytes":self.payload_bytes,"completeAus":self.complete_aus,"accepted":self.frames.accepted,"queueRejected":self.frames.rejected,"noPicture":self.no_picture,"profileRejected":self.profile_rejected,"timestampRejected":self.timestamp_rejected,"oversizeRejected":self.oversize_rejected,"otherNalRejected":self.other_nal_rejected,"metadataRejected":self.metadata_rejected,"reassemblyPli":self.pli})}
 fn missing(&self)->u64{self.first.map(|f|(self.highest-f+1).saturating_sub(self.unique)).unwrap_or(0)}
 pub fn stats(&self,feedback:&crate::keyframe::Watchdog)->Value{json!({"performance":self.counters(feedback),"cvoId":self.cvo_id,"cvoPackets":self.cvo_packets,"cvoRejected":self.cvo_rejected,"orientation":self.last_orientation,"packets_received":self.packets,"padding_only_packets":self.padding,"unique_packets":self.unique,"missing_packets":self.missing(),"duplicates":self.duplicates,"reordered":self.reordered,"payload_bytes":self.payload_bytes,"access_units":self.frames.total(),"keyframes":self.frames.keyframes,"accepted":self.frames.accepted,"queue_rejected":self.frames.rejected,"reassembly_pli_events":self.pli,"errors":self.errors,"elapsed_ms":self.started.elapsed().as_millis() as u64})}
}
#[cfg(test)] mod tests {
 use super::*;
 #[test] fn discontinuity_clears_the_timestamp_baseline_for_every_codec() {
  let mut last=Some(1234u32);let mut ticks=9000i64;let mut nals=crate::nal_policy::NalPolicy::default();
  reset_discontinuity_state(1,&mut last,&mut ticks,&mut nals);
  assert_eq!(last,None);assert_eq!(ticks,9000);
  let mut last=Some(1u32);let mut ticks=5i64;let mut nals=crate::nal_policy::NalPolicy::default();
  reset_discontinuity_state(2,&mut last,&mut ticks,&mut nals);
  assert_eq!(last,None);assert_eq!(ticks,0);
 }
 #[test] fn h264_survives_a_ten_second_static_gap_and_recovers_after_anomaly() {
  let previous=100_000u32;
  let after_static=previous+90000*10;
  assert_eq!(crate::nal_policy::rtp_delta(1,previous,after_static),Some(900_000));
  assert_eq!(crate::nal_policy::rtp_delta(1,after_static,after_static-90000),None);
  // The rejected frame forces discontinuity(); the next frame then re-anchors from scratch.
  let mut last=Some(after_static);let mut ticks=900_000i64;let mut nals=crate::nal_policy::NalPolicy::default();
  reset_discontinuity_state(1,&mut last,&mut ticks,&mut nals);
  assert_eq!(last,None);
  last=Some(after_static-90000);
  assert_eq!(crate::nal_policy::rtp_delta(1,after_static-90000,after_static),Some(90_000));
 }
}
