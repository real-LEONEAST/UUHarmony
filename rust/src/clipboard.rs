// SPDX-License-Identifier: GPL-3.0-only
//! Manual, session-scoped text/rich clipboard. No OS access or payload logging.
use serde_json::{json,Value};
use sha2::{Digest,Sha256};
use std::time::{Duration,Instant};
use base64::{engine::general_purpose::STANDARD,Engine};
use crate::{clipboard_protocol as text,clipboard_rich as rich,protocol::WireValue};
// Diagnostics accept only fixed labels and counters. In particular, format
// names, block keys, payloads and remote errors never reach HiLog.
#[cfg(test)]
thread_local! {
    pub(crate) static CLIP_LOG: std::cell::RefCell<Vec<String>> = const {std::cell::RefCell::new(Vec::new())};
}
// Bound warning volume independently for each fixed stage. The live status
// snapshot is updated on every packet, even if a repeated warning is dropped.
#[cfg(any(test,target_env="ohos"))]
#[derive(Default)]
struct TraceGate(std::collections::HashMap<&'static str,(Instant,u8)>);
#[cfg(any(test,target_env="ohos"))]
impl TraceGate {
    fn admit(&mut self,stage:&'static str,now:Instant)->bool {
        let window=self.0.entry(stage).or_insert((now,0));
        if now.saturating_duration_since(window.0)>=Duration::from_secs(1){*window=(now,0);}
        if window.1>=2{return false;}
        window.1+=1;
        true
    }
}
#[cfg(all(target_env="ohos",not(test)))]
fn trace_allowed(stage:&'static str)->bool {
    use std::sync::{LazyLock,Mutex};
    static GATE:LazyLock<Mutex<TraceGate>>=LazyLock::new(Default::default);
    GATE.lock().is_ok_and(|mut gate|gate.admit(stage,Instant::now()))
}
#[cfg(test)]
fn trace_allowed(stage:&'static str)->bool {
    thread_local!{static GATE:std::cell::RefCell<TraceGate>=Default::default();}
    GATE.with(|gate|gate.borrow_mut().admit(stage,Instant::now()))
}
pub(crate) fn trace(stage:&'static str,kind:&'static str,skip:&'static str,count:u64) {
    #[cfg(any(test,target_env="ohos"))]
    if !trace_allowed(stage){return;}
    #[cfg(any(test,target_env="ohos"))]
    let line=format!("stage={stage} kind={kind} skip_reason={skip} count={count}");
    #[cfg(any(test,target_env="ohos"))]
    emit_warning(line);
    #[cfg(not(any(test,target_env="ohos")))]
    let _=(stage,kind,skip,count);
}
// Rate limit whole advertisements, never the individual formats within one.
// At most 32 items, each containing only a numeric ID, static labels and a bool.
pub(crate) fn trace_formats(items:&[rich::FormatDiagnostic]) {
    #[cfg(any(test,target_env="ohos"))]
    if !items.is_empty() && trace_allowed("format_items") {
        use std::fmt::Write;
        let mut line=String::from("stage=format_items");
        for item in items { let _=write!(line," [{item}]"); }
        emit_warning(line);
    }
    #[cfg(not(any(test,target_env="ohos")))]
    let _=items;
}
#[cfg(any(test,target_env="ohos"))]
fn emit_warning(line:String) {
    #[cfg(test)]
    CLIP_LOG.with(|log|log.borrow_mut().push(line.clone()));
    #[cfg(target_env="ohos")]
    {
        unsafe extern "C" {
            fn OH_LOG_Print(ty:i32,level:i32,domain:u32,tag:*const std::ffi::c_char,
                            fmt:*const std::ffi::c_char,...)->i32;
        }
        if let Ok(msg)=std::ffi::CString::new(line) {
            // LOG_APP, LOG_WARN. The format string is a constant.
            unsafe { OH_LOG_Print(0,5,0x0303,c"UUClip".as_ptr(),c"%{public}s".as_ptr(),msg.as_ptr()); }
        }
    }
}
pub(crate) fn decode_wire(input:&[u8])->Result<Vec<crate::protocol::WireField<'_>>,crate::protocol::WireError>{
 crate::protocol::decode_wire_limited(input,128)
}
/// Legacy single-message budget kept for Windows case-10 and the old 65535-byte
/// WebRTC reader (UTF-16 expansion plus protobuf framing).
pub const MAX_TEXT:usize=30*1024;
/// Hard per-transfer cap for chunked/rich negotiation. Bounds memory and reassembly.
pub const MAX_CLIPBOARD_BYTES:usize=1024*1024;
fn hash(s:&str)->[u8;32]{
 // Match the text normalization used by the system pasteboard and paste proxy.
 if s.contains("\r\n"){Sha256::digest(s.replace("\r\n","\n")).into()}else{Sha256::digest(s.as_bytes()).into()}
}
fn hash_tagged(tag:u8,bytes:&[u8])->[u8;32]{let mut h=Sha256::new();h.update([tag]);h.update(bytes);h.finalize().into()}
fn content_hash(content:&rich::RichContent)->[u8;32]{
 match content{
  rich::RichContent::Text(value)=>hash(value),
  rich::RichContent::Virtual(file)=>hash_tagged(8,&file.consent.to_le_bytes()),
  rich::RichContent::Files(paths)=>hash_tagged(6,paths.join("\n").as_bytes()),
  rich::RichContent::Html(value)=>hash_tagged(1,value.as_bytes()),
  rich::RichContent::Rtf(value)=>hash_tagged(2,value),
  rich::RichContent::Png(value)=>hash_tagged(3,value),
  rich::RichContent::Jpeg(value)=>hash_tagged(4,value),
  rich::RichContent::Tiff(value)=>hash_tagged(5,value),
  rich::RichContent::Bmp(value)=>hash_tagged(7,value),
 }
}
fn field(data:&[u8],n:u32)->Option<&[u8]>{decode_wire(data).ok()?.into_iter().find_map(|f|match f.value{WireValue::Bytes(b)if f.number==n=>Some(b),_=>None})}
fn number(data:&[u8],n:u32)->Option<u64>{decode_wire(data).ok()?.into_iter().find_map(|f|match f.value{WireValue::Varint(v)if f.number==n=>Some(v),_=>None})}
fn valid_local(s:&str,mac:bool)->bool{!s.contains('\0')&&s.len()<=if mac{MAX_CLIPBOARD_BYTES}else{MAX_TEXT}}
fn valid_content(content:&rich::RichContent)->bool{
 match content{
  rich::RichContent::Virtual(file)=>file.size<=MAX_CLIPBOARD_BYTES&&file.bytes.as_ref().is_none_or(|b|b.len()==file.size),
  rich::RichContent::Files(paths)=>!paths.is_empty()&&paths.len()<=crate::mac_desktop_files::MAX_FILES,
  rich::RichContent::Text(value)|rich::RichContent::Html(value)=>value.len()<=MAX_CLIPBOARD_BYTES&&!value.contains('\0'),
  rich::RichContent::Rtf(value)|rich::RichContent::Png(value)|rich::RichContent::Jpeg(value)|rich::RichContent::Tiff(value)|rich::RichContent::Bmp(value)=>
   !value.is_empty()&&value.len()<=MAX_CLIPBOARD_BYTES,
 }
}
struct Incoming {content:rich::RichContent,version:u64,header:Option<Vec<u8>>}
pub struct Clipboard {
 case9_count:u64,case10_count:u64,
 file_offers:bool,
 #[cfg(any(test,target_env="ohos"))]
 desktop_revocation:tokio::sync::watch::Sender<()>,
 #[cfg(any(test,target_env="ohos"))]
 copy_revocation:tokio::sync::watch::Sender<()>,
 #[cfg(any(test,target_env="ohos"))]
 replies:tokio::sync::watch::Sender<()>,
 mac_target:bool,revision:u64,seq:u64,window:Option<Instant>,persistent:bool,assembly:text::Assembly,rpc_assembly:text::Assembly,rich:rich::State,incoming:Option<Incoming>,version:u64,last_sent:Option<[u8;32]>,last_applied:Option<[u8;32]>,pending:Option<(u64,[u8;32])>,sent:bool,ack:Option<bool>,received:u64,rejected:u64,remote_revision:u64}
impl Default for Clipboard {fn default()->Self{Self{
 case9_count:0,case10_count:0,
 file_offers:false,
 #[cfg(any(test,target_env="ohos"))]
 desktop_revocation:tokio::sync::watch::channel(()).0,
 #[cfg(any(test,target_env="ohos"))]
 copy_revocation:tokio::sync::watch::channel(()).0,
 #[cfg(any(test,target_env="ohos"))]
 replies:tokio::sync::watch::channel(()).0,
 mac_target:false,revision:0,seq:4_000_000,window:None,persistent:false,assembly:Default::default(),rpc_assembly:Default::default(),rich:Default::default(),incoming:None,version:0,last_sent:None,last_applied:None,pending:None,sent:false,ack:None,received:0,rejected:0,remote_revision:0}}}
impl Clipboard {
 // The UI revokes synchronously, independently of the transport queue. An older
 // listen/send waiting behind a blocked transport must never repopulate the cache.
 pub fn revoke(&mut self,revision:u64)->bool {
  if revision<=self.revision{return false;}
  self.revision=revision;
  self.disable();
  true
 }
 pub fn current(&self,revision:Option<u64>)->bool {revision==Some(self.revision)}
 pub fn bind_target(&mut self,mac:bool){
  if self.mac_target!=mac {self.disable();self.mac_target=mac;}
 }
 pub fn allow_file_offers(&mut self,allowed:bool){
  if self.file_offers&&!allowed{
   self.invalidate_replies();
   self.rich.clear_file_request();
   // On Windows the same owned-room proof gates all non-text offers.
   if !self.mac_target {
    self.rich.clear_image_request();
    if self.incoming.as_ref().is_some_and(|i|i.content.is_image()){self.incoming=None;}
   }
   self.invalidate_copy();
  }
  self.file_offers=allowed;
  if !allowed&&self.file_version().is_some(){self.incoming=None;}
 }
 fn file_version(&self)->Option<u64>{
  self.incoming.as_ref().filter(|i|matches!(i.content,rich::RichContent::Files(_)|rich::RichContent::Virtual(_))).map(|i|i.version)
 }
 fn invalidate_copy(&self){
  #[cfg(any(test,target_env="ohos"))]
  self.copy_revocation.send_replace(());
 }
 #[cfg(any(test,target_env="ohos"))]
 pub fn desktop_guard(&self)->tokio::sync::watch::Receiver<()>{self.desktop_revocation.subscribe()}
 #[cfg(any(test,target_env="ohos"))]
 pub fn copy_guard(&self)->tokio::sync::watch::Receiver<()>{self.copy_revocation.subscribe()}
 pub fn desktop_current(&mut self,event:&Value)->bool{
  self.expire();
  self.current(event["clipboardRevision"].as_u64()) &&
   (event["desktopSource"]!="copy"||event["op"]=="cancel"||self.file_paths(event["clipboardVersion"].as_u64()).is_some())
 }
 pub fn file_paths(&mut self,version:Option<u64>)->Option<&[String]>{
  self.expire();
  let incoming=self.incoming.as_ref()?;
  if !self.file_offers||!self.listening()||version!=Some(incoming.version){return None}
  match &incoming.content{rich::RichContent::Files(paths)=>Some(paths),_=>None}
 }
 fn next(&mut self)->u64{self.seq+=1;self.seq}
 fn listening(&self)->bool{self.persistent||self.window.is_some()}
 pub fn expire(&mut self){if !self.persistent&&self.window.is_some_and(|until|Instant::now()>=until){self.disable();}}
 // Each peer owns a separate sender. A watch transition, shutdown or a new
 // offer invalidates both queued blocks and a send already waiting for capacity.
 #[cfg(any(test,target_env="ohos"))]
 pub fn reply_generation(&self)->tokio::sync::watch::Receiver<()> {self.replies.subscribe()}
 fn invalidate_replies(&self) {
  #[cfg(any(test,target_env="ohos"))]
  self.replies.send_replace(());
 }
 pub fn disable(&mut self){
  self.case9_count=0;self.case10_count=0;
  self.invalidate_copy();
  #[cfg(any(test,target_env="ohos"))]
  self.desktop_revocation.send_replace(());
  self.invalidate_replies();self.last_sent=None;self.last_applied=None;self.window=None;self.persistent=false;self.incoming=None;self.assembly=Default::default();self.rpc_assembly=Default::default();self.rich=Default::default();self.pending=None;self.ack=None;self.sent=false;}
 pub fn snapshot(&mut self)->Value{self.expire();json!({
  // Local diagnostics only. Nothing here is added to peer packets.
  "case9Count":self.case9_count,"case10Count":self.case10_count,"lastCase9":self.rich.diagnostic,
  "manualOnly":true,"listening":self.listening(),"persistent":self.persistent,"receiving":self.assembly.receiving()||self.rpc_assembly.receiving()||self.rich.receiving(),"incomingAvailable":self.incoming.is_some(),"incomingBytes":self.incoming.as_ref().map(|v|v.content.bytes_len()),"incomingFormat":self.incoming.as_ref().map(|v|v.content.format()),"incomingVersion":self.incoming.as_ref().map(|v|v.version),"localMessageSent":self.sent,"remoteAck":self.ack,"pendingSeq":self.pending.as_ref().map(|p|p.0),"receivedTexts":self.received,"rejectedMessages":self.rejected,"remoteRevision":self.remote_revision,"windowsCompatibility":"offline_protocol_only","maxTextBytes":MAX_TEXT,"maxClipboardBytes":MAX_CLIPBOARD_BYTES})}
 #[cfg(test)]
 pub fn command(&mut self,v:&Value)->Result<(Value,Vec<(usize,Vec<u8>)>),&'static str>{
    self.command_for_target(v,self.mac_target)
 }
 // All senders (manual, automatic and paste proxy) use the bound peer.
 pub fn command_for_target(&mut self,v:&Value,mac:bool)->Result<(Value,Vec<(usize,Vec<u8>)>),&'static str>{self.expire();let mut out=vec![];
  self.bind_target(mac);
  let previous=self.file_version();
  if let Some(enabled)=v["imageSync"].as_bool(){
   self.rich.set_image_sync(enabled);
   if !enabled&&self.incoming.as_ref().is_some_and(|i|i.content.is_image()){
    self.incoming=None;
   }
  }
  if v["action"]=="status" {
   if let Some(ask)=self.expire_incoming(){out.push((1,ask));}
  }
  let response=match v["action"].as_str(){
   // Extending a live window must preserve pending text, rich blocks and versions.
   Some("listen")=>{if v["persistent"].as_bool()==Some(true){self.persistent=true;self.window=None;}else if !self.persistent{self.window=Some(Instant::now()+Duration::from_secs(60));}out.push((0,crate::wire::echo_request_with_clipboard(1,true)));self.snapshot()},
   Some("disable")=>{self.disable();out.push((0,crate::wire::echo_request_with_clipboard(1,false)));self.snapshot()},
   // A remote copy during an asynchronous auto-read supersedes that read,
   // even if the new offer was a composite we intentionally did not request.
   Some("send") if v["expectedRemoteRevision"].as_u64().is_some_and(|r|r!=self.remote_revision)=>
    return Err("stale_clipboard_read"),
   Some("send")=>{let s=v["text"].as_str().filter(|s|valid_local(s,mac)).ok_or("clipboard_text_invalid_or_over_limit")?;let h=hash(s);if v["force"]!=true&&(self.last_sent==Some(h)||self.last_applied==Some(h)){json!({"deduplicated":true,"sent":false})}else{self.invalidate_replies();self.rich.clear_image_request();let id=self.next();let rich_offer=mac;self.pending=Some((id,h));self.sent=false;self.ack=None;self.window=Some(Instant::now()+Duration::from_secs(60));out.push((0,crate::wire::echo_request_with_clipboard(1,true)));if rich_offer{let offer=self.rich.offer_any_host(id,s.to_owned())?;out.push((1,crate::wire::envelope(id,21,&offer)));}else{out.push((1,crate::wire::envelope(id,21,&text::text_request(id,s))));}json!({"seq":id,"sent":false,"remoteAck":null,"queuedMessages":out.len(),"textBytes":s.len(),"richOffer":rich_offer})}},
   // Local UI command only. The second AskData uses exactly the original
   // FileContents ID/name and the standard key. No wire index is invented.
   Some("confirm_virtual")=>{
    let version=v["version"].as_u64().ok_or("clipboard_version_required")?;
    if mac||!self.file_offers||!self.listening()||v["confirmed"]!=true||self.file_version()!=Some(version){
     return Err("stale_clipboard_version");
    }
    let Some(Incoming{content:rich::RichContent::Virtual(file),..})=&self.incoming else{return Err("virtual_file_required")};
    if file.bytes.is_some()||file.consent!=0{return Err("virtual_file_required");}
    let file=file.clone();
    self.incoming=None;
    let seq=&mut self.seq;
    let ask=self.rich.request_contents(file,version,&mut||{*seq+=1;*seq});
    out.push((1,crate::wire::envelope(self.next(),21,&ask)));
    json!({"requested":true})
   }
   Some("peek")=>{if let Some(i)=&self.incoming{let mut out=json!({"version":i.version,"hasFallback":self.rich.has_fallback(),"textBytes":i.content.bytes_len(),"format":i.content.format()});match &i.content{
     rich::RichContent::Text(value)=>{out["text"]=json!(value);}
     rich::RichContent::Files(paths)=>{out["paths"]=json!(paths);}
     rich::RichContent::Virtual(file)=>{
      if mac||!self.file_offers||!self.listening(){return Err("clipboard_desktop_required");}
      if let Some(bytes)=&file.bytes {
       if file.consent==0||v["version"].as_u64()!=Some(file.consent){return Err("stale_clipboard_version");}
       out["leaf"]=json!(file.leaf);
       out["dataBase64"]=json!(STANDARD.encode(bytes));
      }
     }
     rich::RichContent::Html(value)=>{out["text"]=json!("");out["html"]=json!(value);}
     rich::RichContent::Rtf(value)|rich::RichContent::Png(value)|rich::RichContent::Jpeg(value)|rich::RichContent::Tiff(value)|rich::RichContent::Bmp(value)=>{
      out["text"]=json!("");out["dataBase64"]=json!(STANDARD.encode(value));}
    }out}else{json!({"error":"no_remote_clipboard_text"})}},
   // A protected local object or a newer local copy wins. Drop precisely
   // this version without claiming an OS write or requesting any fallback.
   Some("discard")=>{
    let version=v["version"].as_u64().ok_or("clipboard_version_required")?;
    if !self.incoming.as_ref().is_some_and(|i|i.version==version&&!matches!(i.content,rich::RichContent::Files(_))){
     return Err("stale_clipboard_version")
    }
    self.incoming=None;
    self.rich.clear_incoming();
    json!({"discarded":true})
   }
   Some("fallback")=>{
    let version=v["version"].as_u64().ok_or("clipboard_version_required")?;
    if !self.incoming.as_ref().is_some_and(|i|i.version==version&&!matches!(i.content,rich::RichContent::Text(_))){
     return Err("stale_clipboard_version")
    }
    self.incoming=None;
    let seq=&mut self.seq;
    if let Some(ask)=self.rich.fallback(&mut ||{*seq+=1;*seq}){
     out.push((1,crate::wire::envelope(self.next(),21,&ask)));
    }
    json!({"fallbackRequested":!out.is_empty()})
   }
   Some("applied")=>{let version=v["version"].as_u64().ok_or("clipboard_version_required")?;if !self.incoming.as_ref().is_some_and(|i|i.version==version){return Err("stale_clipboard_version")};let i=self.incoming.take().unwrap();self.last_sent=None;self.pending=None;self.last_applied=Some(content_hash(&i.content));if let Some(header)=i.header{let seq=self.next();out.push((1,crate::wire::envelope(seq,22,&text::text_response(&header))));}json!({"localPasteboardApplied":true,"version":version,"remoteAckSent":false})},
   Some("status")=>self.snapshot(),_=>return Err("invalid_clipboard_action")
  };
  if previous.is_some()&&previous!=self.file_version(){self.invalidate_copy();}
  Ok((response,out))
 }
 pub fn mark_sent(&mut self,seq:u64,sent:bool){if let Some((id,h))=self.pending{if id==seq{self.sent=sent;if sent{if self.file_version().is_some(){self.invalidate_copy();}self.last_applied=None;self.incoming=None;self.last_sent=Some(h)}else{self.pending=None;}}}}
 fn expire_incoming(&mut self)->Option<Vec<u8>> {
  self.assembly.expire();self.rpc_assembly.expire();
  let seq=&mut self.seq;
  let ask=self.rich.expire(&mut ||{*seq+=1;*seq})?;
  Some(crate::wire::envelope(self.next(),21,&ask))
 }
 fn trace_request(&mut self,direct:bool,offer:bool,reason:&'static str){
  if direct {self.case10_count+=1;trace("case10_recv","text",reason,self.case10_count);}
  if offer {
   self.case9_count+=1;
   self.rich.diagnostic=rich::OfferDiagnostic{skip_reason:if reason=="none"{"invalid"}else{reason},..Default::default()};
   trace("case9_recv","formats",reason,self.case9_count);
  }
 }
 fn receive_inner(&mut self,data:&[u8])->Result<Vec<Vec<u8>>,&'static str>{
  if data.len()>MAX_CLIPBOARD_BYTES+4096{return Err("clipboard_message_too_large")};let fields=decode_wire(data).map_err(|_|"clipboard_invalid_envelope")?;let mut replies=vec![];let mut remote_change=false;
  if fields.iter().filter(|f|matches!(f.number,17|21|22)).count()>1{return Err("ambiguous_clipboard_envelope");}
  if let Some(ask)=self.expire_incoming(){replies.push(ask);}
  for f in fields{let WireValue::Bytes(payload)=f.value else{continue};let mut incoming_content:Option<rich::RichContent>=None;let mut header=None;
   match f.number {
    17=>{remote_change=true;if self.rich.requesting_contents(){self.invalidate_replies();}self.rich.clear_incoming();self.rpc_assembly.reject_tail();self.incoming=None;if let Some(text)=self.assembly.accept(payload)?{incoming_content=Some(rich::RichContent::Text(text));}},
    21=>{
     let fields=decode_wire(payload).map_err(|_|"invalid clipboard RPC")?;
     if fields.iter().filter(|f|matches!(f.number,9|10)).count()>1{return Err("ambiguous_clipboard_rpc");}
     let direct=field(payload,10).is_some();
     let offer=field(payload,9).and_then(|clip|field(clip,1)).is_some();
     self.trace_request(direct,offer,"none");
     if direct||offer {
      if self.rich.requesting_contents(){self.invalidate_replies();}
      remote_change=true;self.incoming=None;self.assembly.reject_tail();
      if direct {self.rich.clear_incoming();}else{self.rpc_assembly.reject_tail();}
     }
     let mut next=self.seq;
     let result=self.rich.request_for_target(payload,&mut||{next+=1;next},self.mac_target,self.file_offers)?;self.seq=next;if let Some(value)=result.rich{incoming_content=Some(value);}else if let Some(value)=result.text{incoming_content=Some(rich::RichContent::Text(value));}for(kind,body)in result.messages{let id=self.next();replies.push(crate::wire::envelope(id,kind,&body));}if let Some((h,s))=text::read_text_request(&mut self.rpc_assembly,payload)?{incoming_content=Some(rich::RichContent::Text(s));header=Some(h);}},
    22=>{if let Some((seq,_))=self.pending{if field(payload,1).and_then(|h|number(h,1))==Some(seq){if let Some(status)=field(payload,6){if let Some(err)=number(status,1){self.ack=Some(err==1);}}}}let mut next=self.seq;let result=self.rich.response(payload,&mut||{next+=1;next})?;self.seq=next;for(kind,body)in result.messages{let id=self.next();replies.push(crate::wire::envelope(id,kind,&body));}if let Some(value)=result.rich{incoming_content=Some(value);}else if let Some(value)=result.text{incoming_content=Some(rich::RichContent::Text(value));}},_=>{}
   }
   if let Some(content)=incoming_content{
    remote_change=true;
    if (!self.file_offers&&matches!(content,rich::RichContent::Files(_)|rich::RichContent::Virtual(_)))||!valid_content(&content)||
       (!self.mac_target&&matches!(content,rich::RichContent::Text(_))&&content.bytes_len()>MAX_TEXT){return Err("clipboard_invalid_text");}
    if matches!(&content,rich::RichContent::Text(value) if value.is_empty())&&header.is_none(){continue;}
    // A peer can echo a local send before the transport completes mark_sent.
    // Neither an echo nor a repeated applied image is a fresh OS clipboard write.
    let digest=content_hash(&content);
    if matches!(content,rich::RichContent::Text(_))&&
       (self.last_sent==Some(digest)||self.pending.is_some_and(|(_,h)|h==digest)){trace("skip","text","echo",0);continue;}
    if matches!(content,rich::RichContent::Files(_)|rich::RichContent::Virtual(_))||self.last_applied!=Some(digest)||self.incoming.is_some(){
     self.last_sent=None;self.pending=None;self.version+=1;
     trace("incoming",content.format(),"none",self.received+1);
     self.incoming=Some(Incoming{content,version:self.version,header});self.received+=1;
    }else{trace("skip",content.format(),"already_applied",0);}
   }
  }if remote_change{self.remote_revision+=1;}Ok(replies)
 }
 pub fn receive(&mut self,data:&[u8])->Vec<Vec<u8>>{
  self.expire();if !self.listening(){
   if data.len()<=MAX_CLIPBOARD_BYTES+4096 {
    if let Some(rpc)=field(data,21){
     self.trace_request(field(rpc,10).is_some(),field(rpc,9).and_then(|c|field(c,1)).is_some(),"not_listening");
    }
   }
   return vec![];
  }
  let previous=self.file_version();
  let out=match self.receive_inner(data){
   Ok(v)=>v,
   // Late blocks from a cancelled image must not erase a newer text transfer.
   Err(rich::UNSOLICITED_BLOCK)=>{self.rejected+=1;trace("chunk_fail","block","unsolicited",self.rejected);vec![]}
   Err(_)=>{self.rejected+=1;trace("reject","rpc","invalid",self.rejected);self.incoming=None;self.assembly.reject_tail();self.rpc_assembly.reject_tail();self.rich.clear_incoming();vec![]}};
  if previous.is_some()&&previous!=self.file_version(){self.invalidate_copy();}
  out
 }
}
// Subscribe immediately after command_for_target under the same clipboard lock.
// Poll cancellation before every packet, including when transport capacity and
// revocation become ready together. Already submitted bytes cannot be recalled.
#[cfg(any(test,target_env="ohos"))]
pub async fn send_packets<F,Fut>(
    packets:Vec<(usize,Vec<u8>)>, mut generation:tokio::sync::watch::Receiver<()>, mut send:F,
)->usize
where F:FnMut(usize,Vec<u8>)->Fut, Fut:std::future::Future<Output=bool> {
    let mut sent=0;
    for (channel,data) in packets {
        tokio::select! {
            biased;
            _=generation.changed()=>break,
            result=tokio::time::timeout(Duration::from_secs(2),async{send(channel,data).await})=>{
                if !matches!(result,Ok(true)){break}
                sent+=1;
            }
        }
    }
    sent
}
#[cfg(test)]mod tests{
 use super::*;
 #[test]
 fn clip_warning_gate_limits_bursts_without_suppressing_other_stages(){
    let mut gate=TraceGate::default();
    let now=Instant::now();
    assert!(gate.admit("case9_recv",now));
    assert!(gate.admit("case9_recv",now));
    assert!(!gate.admit("case9_recv",now+Duration::from_millis(999)));
    assert!(gate.admit("chunk_fail",now));
    assert!(gate.admit("case9_recv",now+Duration::from_secs(1)));
    for _ in 0..8{trace("case9_recv","formats","none",3);}
    CLIP_LOG.with(|lines|assert_eq!(lines.borrow().len(),2));
 }
 fn envelope_field(envelope:&[u8],n:u32)->Vec<u8>{field(envelope,n).unwrap().to_vec()}
 fn envelope_rpc(envelope:&[u8])->Vec<u8>{envelope_field(envelope,21)}
 #[test]
 fn desktop_poll_expires_a_manual_file_window_without_clipboard_ui(){
   let mut c=Clipboard::default();
   c.command_for_target(&json!({"action":"listen"}),true).unwrap();
   c.allow_file_offers(true);
   c.incoming=Some(Incoming{content:rich::RichContent::Files(vec!["/Users/m/a".into()]),version:1,header:None});
   let command=json!({"desktopSource":"copy","clipboardRevision":0,"clipboardVersion":1,"op":"status"});
   assert!(c.desktop_current(&command));
   let guard=c.copy_guard();
   c.window=Some(Instant::now()-Duration::from_secs(1));
   assert!(!c.desktop_current(&command));
   assert!(guard.has_changed().unwrap());
   assert!(c.incoming.is_none());
 }
 #[test]
 fn revoke_before_first_poll_never_starts_transport(){
   let mut c=Clipboard::default();
   let (_,packets)=c.command(&json!({"action":"send","text":"queued"})).unwrap();
   let generation=c.reply_generation();
   c.disable();
   let rt=tokio::runtime::Builder::new_current_thread().enable_time().build().unwrap();
   assert_eq!(rt.block_on(send_packets(packets,generation,|_,_|async{panic!("revoked send was polled")})),0);
 }
 #[tokio::test]
 async fn revocation_wins_while_control_or_text_is_blocked(){
   for mac in [false,true] {
     for blocked in [0,1] {
       let mut c=Clipboard::default();
       let (_,packets)=c.command_for_target(&json!({"action":"send","text":"queued"}),mac).unwrap();
       let generation=c.reply_generation();
       let started=tokio::sync::Notify::new();
       let resume=tokio::sync::Notify::new();
       let attempts=std::cell::RefCell::new(Vec::new());
       let delivered=std::cell::RefCell::new(Vec::new());
       let sending=send_packets(packets,generation,|channel,_|{
         let (attempts,delivered,started,resume)=(&attempts,&delivered,&started,&resume);
         async move {
           attempts.borrow_mut().push(channel);
           if channel==blocked {started.notify_one();resume.notified().await;}
           delivered.borrow_mut().push(channel);
           true
         }
       });
       let revoke=async {
         started.notified().await;
         assert!(c.revoke(1));
         resume.notify_one();
       };
       let (sent,())=tokio::join!(sending,revoke);
       assert_eq!(sent,blocked);
       assert_eq!(attempts.into_inner(),(0..=blocked).collect::<Vec<_>>());
       assert_eq!(delivered.into_inner(),(0..blocked).collect::<Vec<_>>());
       assert_eq!(c.snapshot()["listening"],false);
     }
   }
 }
 #[test]
 fn revoke_invalidates_block_replies_and_old_offers_across_generations(){
   let mut c=Clipboard::default();
   let (_,packets)=c.command_for_target(&json!({"action":"send","text":"first"}),true).unwrap();
   let mut host=rich::State::default();
   let mut host_next=||42;
   let asked=host.request(field(&packets[1].1,21).unwrap(),&mut host_next).unwrap();
   let ask=crate::wire::envelope(43,21,&asked.messages[1].1);
   assert_eq!(c.receive(&ask).len(),2);
   let generation=c.reply_generation();
   assert!(!generation.has_changed().unwrap());
   assert!(c.current(Some(0)));
   assert!(c.revoke(2));
   assert!(!c.current(Some(0)) && !c.current(None));
   assert!(!c.revoke(1));
   assert!(c.current(Some(2)));
   assert!(generation.has_changed().unwrap());
   assert!(c.receive(&ask).is_empty());
   c.command(&json!({"action":"listen"})).unwrap();
   assert_eq!(c.receive(&ask).len(),1); // refusal only, no block
   let next=c.reply_generation();
   assert!(!next.has_changed().unwrap());
   assert!(generation.has_changed().unwrap());
 }
 #[test]
 fn upgrading_live_manual_window_keeps_unread_text_and_its_version(){
   let mut c=Clipboard::default();
   c.command(&json!({"action":"listen"})).unwrap();
   c.receive(&crate::wire::envelope(42,21,&text::text_request(42,"in flight")));
   let before=c.snapshot();
   assert_eq!(before["persistent"],false);
   assert_eq!(before["incomingAvailable"],true);
   for persistent in [true,false,true] {
    let (status,_)=c.command(&json!({"action":"listen","persistent":persistent})).unwrap();
    assert_eq!(status["persistent"],true);
    assert_eq!(status["incomingVersion"],before["incomingVersion"]);
    assert_eq!(c.command(&json!({"action":"peek"})).unwrap().0["text"],"in flight");
   }
   c.command(&json!({"action":"disable"})).unwrap();
   assert_eq!(c.snapshot()["incomingAvailable"],false);
 }
 #[test]
 fn newest_text_supersedes_previous_applied_and_sent_hashes(){
   for mac in [true,false]{
    let mut c=Clipboard::default();
    let send=|c:&mut Clipboard,s:&str|{
     let (r,p)=c.command_for_target(&json!({"action":"send","text":s}),mac).unwrap();
     assert!(!p.is_empty());
     c.mark_sent(r["seq"].as_u64().unwrap(),true);
    };
    let incoming=|c:&mut Clipboard,s:&str|{
     c.receive(&crate::wire::envelope(42,21,&text::text_request(42,s)));
     let (peek,_)=c.command(&json!({"action":"peek"})).unwrap();
     assert_eq!(peek["text"],s);
     c.command(&json!({"action":"applied","version":peek["version"]})).unwrap();
    };
    send(&mut c,"A");incoming(&mut c,"B");send(&mut c,"A");
    incoming(&mut c,"B");send(&mut c,"A");incoming(&mut c,"B");
    let (duplicate,p)=c.command_for_target(&json!({"action":"send","text":"B"}),mac).unwrap();
    assert_eq!(duplicate["deduplicated"],true);assert!(p.is_empty());
   }
 }
 #[test]fn disabled_never_collects_or_replies(){let mut c=Clipboard::default();let msg=crate::wire::envelope(1,21,&text::text_request(1,"private"));assert!(c.receive(&msg).is_empty());assert_eq!(c.snapshot()["incomingAvailable"],false);}
 #[test]fn windows_outbound_uses_only_case10_not_rich_offer(){let mut c=Clipboard::default();let(r,p)=c.command(&json!({"action":"send","text":"中文\nEnglish"})).unwrap();assert!(r["remoteAck"].is_null());assert_eq!(r["richOffer"],false);assert_eq!(p.len(),2);assert_eq!(p[1].0,1);let rpc=field(&p[1].1,21).unwrap();let mut assembly=text::Assembly::default();assert_eq!(text::read_text_request(&mut assembly,rpc).unwrap().unwrap().1,"中文\nEnglish");assert!(field(rpc,9).is_none());c.mark_sent(r["seq"].as_u64().unwrap(),true);assert_eq!(c.snapshot()["localMessageSent"],true);assert!(c.snapshot()["remoteAck"].is_null());}
 #[test]
  fn bound_mac_auto_and_manual_sends_use_only_rich_text() {
     for event in [json!({"action":"send","text":"Mac"}),json!({"action":"send","text":"Mac","force":true,"richOffer":false}),json!({"action":"send","text":"Mac","richOffer":true})] {
         for mac in [false,true] {
             let mut c=Clipboard::default();
             let (reply,packets)=c.command_for_target(&event,mac).unwrap();
             assert_eq!(reply["richOffer"],mac);
             assert_eq!(packets.len(),2);
             let rpc=field(&packets[1].1,21).unwrap();
             assert_eq!(field(rpc,9).is_some(),mac);
             assert_eq!(field(rpc,10).is_some(),!mac);
             if mac { assert_eq!(rich::format_ids(rpc),vec![13,0]); }
         }
     }
  }
 #[test]fn mac_outbound_offers_rich_and_completes_ask(){let mut c=Clipboard::default();let(r,p)=c.command_for_target(&json!({"action":"send","text":"中文\nEnglish","richOffer":true}),true).unwrap();assert_eq!(r["richOffer"],true);assert_eq!(p.len(),2);assert_eq!(p[1].0,1);let offer_rpc=field(&p[1].1,21).unwrap();assert_eq!(rich::format_ids(offer_rpc),vec![13,0]);let mut assembly=text::Assembly::default();assert!(text::read_text_request(&mut assembly,offer_rpc).unwrap().is_none());let mut mac_host=rich::State::default();let mut hid=100;let asked=mac_host.request(offer_rpc,&mut||{hid+=1;hid}).unwrap();assert_eq!(asked.messages.len(),2);let ask_env=crate::wire::envelope(501,asked.messages[1].0,&asked.messages[1].1);let replies=c.receive(&ask_env);assert_eq!(replies.len(),2);let confirm_rpc=field(&replies[0],22).unwrap();let block_rpc=field(&replies[1],21).unwrap();let mut re_next=||900;assert!(mac_host.response(confirm_rpc,&mut re_next).unwrap().text.is_none());let mut ask_next=||901;assert_eq!(mac_host.request(block_rpc,&mut ask_next).unwrap().text.as_deref(),Some("中文\nEnglish"));}
 #[test]fn mac_over_30kib_send_chunks_and_revoke_cancels_in_flight_blocks(){
   let mut c=Clipboard::default();
   let text="大文本🙂\n".repeat(12000);
   assert!(text.len()>MAX_TEXT);
   let (r,p)=c.command_for_target(&json!({"action":"send","text":text,"force":true}),true).unwrap();
   assert_eq!(r["richOffer"],true);assert_eq!(r["textBytes"],text.len());assert_eq!(p.len(),2);
   let offer_rpc=envelope_rpc(&p[1].1);assert!(field(&p[1].1,10).is_none());assert_eq!(rich::format_ids(&offer_rpc),vec![0]);
   let mut host=rich::State::default();let mut hid=500;let asked=host.request(&offer_rpc,&mut||{hid+=1;hid}).unwrap();
   let ask_env=crate::wire::envelope(501,21,&asked.messages[1].1);
   let replies=c.receive(&ask_env);assert!(replies.len()>2,"expected confirm plus multiple 128KiB blocks");
   assert!(replies.iter().all(|packet|field(packet,21).is_some()||field(packet,22).is_some()));
   // Revocation interrupts queued/in-flight reply blocks before the first poll.
   let generation=c.reply_generation();
   assert!(c.revoke(1));
   let queued:Vec<(usize,Vec<u8>)>=replies.into_iter().map(|packet|(1,packet)).collect();
   let rt=tokio::runtime::Builder::new_current_thread().enable_time().build().unwrap();
   assert_eq!(rt.block_on(send_packets(queued,generation,|_,_|async{panic!("revoked block was polled")})),0);
   // A new listen window must not resurrect the old provider content.
   c.command(&json!({"action":"listen"})).unwrap();
   let stale=c.receive(&ask_env);assert_eq!(stale.len(),1);
   // A fresh send completes the full >30KiB block round trip.
   let (_,fresh_packets)=c.command_for_target(&json!({"action":"send","text":text,"force":true}),true).unwrap();
   let fresh_offer=envelope_rpc(&fresh_packets[1].1);
   let mut host=rich::State::default();
   let mut hid=700;let asked=host.request(&fresh_offer,&mut||{hid+=1;hid}).unwrap();
   let replies=c.receive(&crate::wire::envelope(701,21,&asked.messages[1].1));
   let mut n=800;let mut next=||{n+=1;n};
   let confirm=envelope_field(&replies[0],22);let confirmation=host.response(&confirm,&mut next).unwrap();assert!(confirmation.text.is_none());
   let mut done=None;
   for reply in replies.iter().skip(1){
     let block=envelope_rpc(reply);let out=host.request(&block,&mut next).unwrap();if out.text.is_some(){done=out.text;}
   }
   assert!(done.is_some());
   assert_eq!(done.unwrap(),text);
   // Oversized Mac text is rejected at the hard cap.
   assert!(c.command_for_target(&json!({"action":"send","text":"a".repeat(MAX_CLIPBOARD_BYTES+1),"force":true}),true).is_err());
 }
 #[test]fn incoming_mac_large_text_and_rich_content_negotiate_and_apply(){
   for (payload,expect_format,expect_text,expect_html,expect_base64) in [
     (rich::Payload::text("中".repeat(40000)),"text",Some("中".repeat(40000)),None,None),
     (rich::Payload::text("fallback".into()).with_html("<b>html</b>".into()),"html",None,Some("<b>html</b>".to_string()),None),
     (rich::Payload::default().with_png(rich::PNG_HEADER.to_vec()),"png",None,None,Some(STANDARD.encode(rich::PNG_HEADER))),
   ]{
     let mut c=Clipboard::default();
     c.command_for_target(&json!({"action":"listen"}),true).unwrap();
     let mut host=rich::State::default();
     let mut hid=1000;let offer=host.offer_any_host(900,if expect_format=="text"{"中".repeat(40000)}else{"fallback".into()}).unwrap();
     host.set_local(payload);
     // HTML has a text alternative. A screenshot has only raster formats.
     let offer=if expect_format=="html"||expect_format=="png"{
       let mut list=Vec::new();
       for (id,name) in [(7u64,if expect_format=="html"{"public.html"}else{"public.png"}),(4,"public.utf8-plain-text")]{
         if expect_format=="png"&&id==4{continue;}
         let mut format=Vec::new();
         rich_tests_int(1,id,&mut format);rich_tests_string(2,name,&mut format);rich_tests_nested(1,&format,&mut list);
       }
       let mut h=Vec::new();rich_tests_int(1,901,&mut h);let mut clip=Vec::new();rich_tests_nested(1,&list,&mut clip);let mut rpc=Vec::new();rich_tests_nested(1,&h,&mut rpc);rich_tests_nested(9,&clip,&mut rpc);rpc
     }else{offer};
     let offer_env=crate::wire::envelope(902,21,&offer);
     let replies=c.receive(&offer_env);assert_eq!(replies.len(),2,"format ack plus data ask");
     let ask=envelope_rpc(&replies[1]);
     let asked=host.request(&ask,&mut||{hid+=1;hid}).unwrap();
     assert!(asked.messages.len()>=2);
     let _=c.receive(&crate::wire::envelope(1099,asked.messages[0].0,&asked.messages[0].1));
     for (index,(kind,block)) in asked.messages.iter().skip(1).enumerate(){
       let block_env=crate::wire::envelope(1100+index as u64,*kind,block);
       let _=c.receive(&block_env);
     }
     let (peek,_)=c.command(&json!({"action":"peek"})).unwrap();
     assert_eq!(peek["format"],expect_format);
     assert!(peek["textBytes"].as_u64().unwrap()>0);
     if let Some(text)=expect_text{assert_eq!(peek["text"],text);}else{assert_eq!(peek["text"],"");}
     if let Some(html)=expect_html{assert_eq!(peek["html"],html);}
     if let Some(base64)=expect_base64{assert_eq!(peek["dataBase64"],base64);}
     let (applied,replies)=c.command(&json!({"action":"applied","version":peek["version"]})).unwrap();
     assert_eq!(applied["localPasteboardApplied"],true);assert!(replies.is_empty());
     assert_eq!(c.snapshot()["incomingAvailable"],false);
   }
 }
 // Small protobuf helpers for the rich test offer above (no production API exposure).
 fn rich_tests_int(field:u32,value:u64,out:&mut Vec<u8>){text::varint(u64::from(field)<<3,out);text::varint(value,out);}
 fn rich_tests_string(field:u32,value:&str,out:&mut Vec<u8>){text::nested(field,value.as_bytes(),out);}
 fn rich_tests_nested(field:u32,payload:&[u8],out:&mut Vec<u8>){text::nested(field,payload,out);}
 #[test]
 fn local_send_echo_is_ignored_before_and_after_transport_and_after_crlf_conversion(){
   for mac in [false,true]{
    let mut c=Clipboard::default();
    let (receipt,_)=c.command_for_target(&json!({"action":"send","text":"sensitive\r\ntext"}),mac).unwrap();
    let echo=crate::wire::envelope(1,21,&text::text_request(1,"sensitive\ntext"));
    for sent in [false,true]{
     if sent{c.mark_sent(receipt["seq"].as_u64().unwrap(),true);}
     assert!(c.receive(&echo).is_empty());
     assert_eq!(c.snapshot()["incomingAvailable"],false);
     assert!(!c.snapshot().to_string().contains("sensitive"));
    }
    c.receive(&crate::wire::envelope(2,21,&text::text_request(2,"other")));
    assert_eq!(c.command(&json!({"action":"peek"})).unwrap().0["text"],"other");
   }
 }
 fn screenshot_offer()->Vec<u8>{
   let mut f=vec![];rich_tests_int(1,7,&mut f);rich_tests_string(2,"public.png",&mut f);
   let mut list=vec![];text::nested(1,&f,&mut list);
   let mut clip=vec![];text::nested(1,&list,&mut clip);
   let mut rpc=vec![];text::nested(1,&[8,1],&mut rpc);text::nested(9,&clip,&mut rpc);
   crate::wire::envelope(1,21,&rpc)
 }
 #[test]
 fn large_screenshot_is_bounded_redacted_and_never_reapplied_or_resurrected(){
  for mac in [true,false]{
   let mut c=Clipboard::default();
   c.allow_file_offers(true);
   c.command_for_target(&json!({"action":"listen","imageSync":true}),mac).unwrap();
   let mut bytes=rich::PNG_HEADER.to_vec();
   bytes.extend_from_slice(b"sensitive-private-pixels");
   bytes.resize(150*1024,42);
   let mut provider=rich::State::default();
   provider.set_local(rich::Payload::default().with_png(bytes.clone()));
   let mut id=20;
   let mut deliver=|c:&mut Clipboard|{
    let ask=c.receive(&screenshot_offer()).pop().unwrap();
    let sent=provider.request(&envelope_rpc(&ask),&mut||{id+=1;id}).unwrap();
    assert_eq!(sent.messages.len(),3);
    for (kind,msg) in sent.messages{c.receive(&crate::wire::envelope(2,kind,&msg));}
   };
   deliver(&mut c);
   let status=c.snapshot();
   assert_eq!(status["incomingFormat"],"png");
   assert!(!status.to_string().contains("sensitive")&&!status.to_string().contains("dataBase64"));
   let peek=c.command(&json!({"action":"peek"})).unwrap().0;
   assert_eq!(peek["dataBase64"],STANDARD.encode(&bytes));
   assert_eq!(peek["hasFallback"],false);
   assert!(c.command(&json!({"action":"discard","version":0})).is_err());
   let (discarded,out)=c.command(&json!({"action":"discard","version":peek["version"]})).unwrap();
   assert!(out.is_empty()&&discarded["localPasteboardApplied"].is_null());
   assert_eq!(c.snapshot()["incomingAvailable"],false);
   deliver(&mut c);
   let version=c.snapshot()["incomingVersion"].clone();
   c.command(&json!({"action":"applied","version":version})).unwrap();
   deliver(&mut c);
   assert_eq!(c.snapshot()["incomingAvailable"],false);
  }
 }
 #[test]
 fn newer_remote_offer_wins_over_a_queued_local_read(){
   let mut c=Clipboard::default();
   c.command_for_target(&json!({"action":"listen","imageSync":false}),true).unwrap();
   let revision=c.snapshot()["remoteRevision"].clone();
   assert_eq!(c.receive(&screenshot_offer()).len(),1);
   let queued=json!({"action":"send","text":"old local","expectedRemoteRevision":revision});
   assert_eq!(c.command(&queued).unwrap_err(),"stale_clipboard_read");
   assert!(!c.sent&&c.pending.is_none());
   assert!(c.command(&json!({"action":"send","text":"new","expectedRemoteRevision":c.remote_revision})).is_ok());
 }
 #[test]
 fn image_switch_cancels_pending_and_unread_images_without_touching_text(){
   for pending in [true,false]{
    let mut c=Clipboard::default();
    c.command_for_target(&json!({"action":"listen","persistent":true}),true).unwrap();
    let mut provider=rich::State::default();
    provider.set_local(rich::Payload::default().with_png(rich::PNG_HEADER.to_vec()));
    let ask=c.receive(&screenshot_offer()).pop().unwrap();
    let sent=provider.request(&envelope_rpc(&ask),&mut||22).unwrap();
    if pending{assert!(c.rich.receiving());}
    else{for (kind,msg) in &sent.messages{c.receive(&crate::wire::envelope(2,*kind,msg));}
         assert_eq!(c.snapshot()["incomingFormat"],"png");}
    let (status,_)=c.command(&json!({"action":"status","imageSync":false})).unwrap();
    assert_eq!(status["persistent"],true);
    assert_eq!(status["receiving"],false);
    assert_eq!(status["incomingAvailable"],false);
    assert_eq!(c.receive(&screenshot_offer()).len(),1); // format ACK only
    let text="a".repeat(MAX_TEXT+100);
    let chunks=text::chunks(&text).unwrap();
    for (i,chunk) in chunks.iter().enumerate(){
     let data=text::text_chunk_request(10+i as u64,chunk,i+1<chunks.len());
     c.receive(&crate::wire::envelope(3,21,&data));
    }
    if pending{for (kind,msg) in sent.messages{c.receive(&crate::wire::envelope(4,kind,&msg));}}
    assert_eq!(c.command(&json!({"action":"peek"})).unwrap().0["text"],text);
    c.command(&json!({"action":"status","imageSync":true})).unwrap();
    assert_eq!(c.receive(&screenshot_offer()).len(),2);
   }
 }
 #[test]
 fn local_rich_decode_failure_requests_plain_once_and_only_for_the_live_version(){
   let mut c=Clipboard::default();
   c.command_for_target(&json!({"action":"listen"}),true).unwrap();
   let mut list=vec![];
   for (id,name) in [(7,"public.html"),(0,"public.utf8-plain-text")] {
    let mut f=vec![];rich_tests_int(1,id,&mut f);rich_tests_string(2,name,&mut f);text::nested(1,&f,&mut list);
   }
   let mut clip=vec![];text::nested(1,&list,&mut clip);
   let mut rpc=vec![];text::nested(1,&[8,1],&mut rpc);text::nested(9,&clip,&mut rpc);
   let mut provider=rich::State::default();
   provider.set_local(rich::Payload::text("plain".to_string()).with_html("<p>plain</p>".into()));
   let mut ask=c.receive(&crate::wire::envelope(1,21,&rpc)).pop().unwrap();
   let mut id=20;
   for format in ["html","text"] {
    assert_eq!(c.snapshot()["receiving"],true);
    let sent=provider.request(&envelope_rpc(&ask),&mut||{id+=1;id}).unwrap();
    for (kind,msg) in sent.messages{c.receive(&crate::wire::envelope(2,kind,&msg));}
    let peek=c.command(&json!({"action":"peek"})).unwrap().0;
    assert_eq!(peek["format"],format);
    let fallback=json!({"action":"fallback","version":peek["version"]});
    if format=="html"{
     assert_eq!(peek["hasFallback"],true);
     assert!(c.command(&json!({"action":"fallback","version":0})).is_err());
     let (_,packets)=c.command(&fallback).unwrap();
     assert_eq!(packets.len(),1);ask=packets[0].1.clone();
    }else{assert_eq!(peek["text"],"plain");}
    assert!(c.command(&fallback).is_err());
   }
 }
 #[test]fn incoming_chunked_case10_over_30kib_reassembles_and_caps_are_enforced(){
   let mut c=Clipboard::default();c.command_for_target(&json!({"action":"listen"}),true).unwrap();
   let text="分块🙂\n".repeat(6000);assert!(text.len()>MAX_TEXT);
   let parts=text::chunks(&text).unwrap();assert!(parts.len()>1);
   for (index,part) in parts.iter().enumerate(){
     let rpc=text::text_chunk_request(300+index as u64,part,index+1<parts.len());
     let env=crate::wire::envelope(400+index as u64,21,&rpc);
     c.receive(&env);
   }
   let (peek,_)=c.command(&json!({"action":"peek"})).unwrap();
   assert_eq!(peek["text"],text);assert_eq!(peek["format"],"text");
   // A fresh chunked transfer that would exceed the hard cap is rejected and clears incoming.
   let part="a".repeat(8192);
   let count=MAX_CLIPBOARD_BYTES/8192+1;
   for index in 0..count{
     let rpc=text::text_chunk_request(500+index as u64,&part,index+1<count);
     let env=crate::wire::envelope(600+index as u64,21,&rpc);
     c.receive(&env);
   }
   assert_eq!(c.snapshot()["incomingAvailable"],false);
   assert!(c.snapshot()["rejectedMessages"].as_u64().unwrap()>=1);
 }
 #[test]
 fn windows_receive_stays_legacy_and_one_envelope_cannot_amplify_replies(){
   let mut c=Clipboard::default();
   c.command(&json!({"action":"listen"})).unwrap();
   for n in [MAX_TEXT,MAX_TEXT+1]{
    let rpc=text::text_request(1,&"a".repeat(n));
    c.receive(&crate::wire::envelope(1,21,&rpc));
    assert_eq!(c.snapshot()["incomingAvailable"],n==MAX_TEXT);
   }
   let mut msg=crate::wire::envelope(1,21,&text::text_request(1,"one"));
   msg.extend(crate::wire::envelope(2,21,&text::text_request(2,"two")));
   assert!(c.receive(&msg).is_empty());
   assert_eq!(c.snapshot()["incomingAvailable"],false);
   assert!(decode_wire(&[8,0].repeat(129)).is_err());
 }
 #[tokio::test]
 async fn revoke_during_a_large_reply_stops_mid_block_and_all_later_blocks(){
   let mut c=Clipboard::default();
   let (_,packets)=c.command_for_target(&json!({"action":"send","text":"a".repeat(MAX_CLIPBOARD_BYTES)}),true).unwrap();
   let mut host=rich::State::default();
   let ask=host.request(&envelope_rpc(&packets[1].1),&mut||8).unwrap();
   let replies=c.receive(&crate::wire::envelope(1,21,&ask.messages[1].1));
   assert_eq!(replies.len(),9);
   let generation=c.reply_generation();
   let blocked=tokio::sync::Notify::new();
   let resume=tokio::sync::Notify::new();
   let attempts=std::cell::Cell::new(0);
   let sending=send_packets(replies.into_iter().map(|v|(1,v)).collect(),generation,|_,_|async{
    attempts.set(attempts.get()+1);
    if attempts.get()==4 {blocked.notify_one();resume.notified().await;}
    true
   });
   let revoke=async{blocked.notified().await;assert!(c.revoke(1));resume.notify_one();};
   let (sent,())=tokio::join!(sending,revoke);
   assert_eq!(sent,3);assert_eq!(attempts.get(),4);
 }
 #[test]fn incoming_ack_waits_for_native_pasteboard_commit(){let mut c=Clipboard::default();c.command(&json!({"action":"listen"})).unwrap();let msg=crate::wire::envelope(1,21,&text::text_request(88,"多行\ntext"));assert!(c.receive(&msg).is_empty());let (peek,_)=c.command(&json!({"action":"peek"})).unwrap();assert_eq!(peek["text"],"多行\ntext");assert!(c.command(&json!({"action":"applied","version":0})).is_err());let (_,replies)=c.command(&json!({"action":"applied","version":peek["version"]})).unwrap();assert_eq!(replies.len(),1);assert_eq!(c.snapshot()["incomingAvailable"],false);assert!(c.receive(&msg).is_empty());}
 #[test]fn no_payload_in_status_and_no_echo_loop(){let mut c=Clipboard::default();c.command(&json!({"action":"listen"})).unwrap();let msg=crate::wire::envelope(1,21,&text::text_request(1,"sensitive-value"));c.receive(&msg);assert!(!c.snapshot().to_string().contains("sensitive-value"));let(peek,_)=c.command(&json!({"action":"peek"})).unwrap();c.command(&json!({"action":"applied","version":peek["version"]})).unwrap();let(r,p)=c.command(&json!({"action":"send","text":"sensitive-value"})).unwrap();assert_eq!(r["deduplicated"],true);assert!(p.is_empty());}
  #[test]fn utf8_byte_limit_nul_and_window_expiry(){let mut c=Clipboard::default();assert!(c.command(&json!({"action":"send","text":"中".repeat(MAX_TEXT/3+1)})).is_err());assert!(c.command(&json!({"action":"send","text":"a\0b"})).is_err());c.command(&json!({"action":"listen"})).unwrap();c.window=Some(Instant::now()-Duration::from_secs(1));assert_eq!(c.snapshot()["listening"],false);}
 #[test]fn persistent_listen_survives_expiry_and_disable_closes(){let mut c=Clipboard::default();let(r,_)=c.command(&json!({"action":"listen","persistent":true})).unwrap();assert_eq!(r["listening"],true);assert_eq!(r["persistent"],true);c.window=Some(Instant::now()-Duration::from_secs(1));assert_eq!(c.snapshot()["listening"],true);let msg=crate::wire::envelope(1,21,&text::text_request(1,"persist"));c.receive(&msg);assert_eq!(c.snapshot()["incomingAvailable"],true);let(r2,_)=c.command(&json!({"action":"disable"})).unwrap();assert_eq!(r2["listening"],false);assert_eq!(r2["persistent"],false);assert!(c.receive(&msg).is_empty());}
 #[test]fn remote_changes_bump_revision_and_empty_text_keeps_local_pasteboard(){let mut c=Clipboard::default();c.command(&json!({"action":"listen"})).unwrap();let before=c.snapshot()["remoteRevision"].as_u64().unwrap();assert!(c.receive(&crate::wire::envelope(1,17,&text::encode(1,"",false))).is_empty());let snap=c.snapshot();assert_eq!(snap["remoteRevision"].as_u64().unwrap(),before+1);assert_eq!(snap["incomingAvailable"],false);assert!(c.receive(&crate::wire::envelope(2,17,&text::encode(2,"remote",false))).is_empty());let snap=c.snapshot();assert_eq!(snap["remoteRevision"].as_u64().unwrap(),before+2);assert_eq!(snap["incomingAvailable"],true);}
 }
