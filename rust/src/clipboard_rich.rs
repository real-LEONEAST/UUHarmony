// SPDX-License-Identifier: GPL-3.0-only
// From pinned uu-remote-linux 6bf05a6; platform backend deliberately excluded.
//! Clipboard format negotiation with bounded, format-aware block reassembly.
//! Only formats observed on the wire (Windows Unicode text id 13 and Mac
//! `public.utf8-plain-text` id 0) are offered by this client. Rich named
//! formats are negotiated only when the remote pasteboard offers them and
//! echoes the remote-provided numeric format id back; no private fields or
//! unverified format ids are invented.
use crate::clipboard::{decode_wire, MAX_CLIPBOARD_BYTES, MAX_TEXT};
use crate::clipboard_protocol::{nested,varint};
use crate::protocol::WireValue;
use std::collections::BTreeMap;
use std::time::{Duration,Instant};

pub(crate) const UNSOLICITED_BLOCK:&str="unsolicited clipboard block";
const UNICODE_TEXT:u64=13;
/// The official Mac host offers its pasteboard text as format id 0 named `public.utf8-plain-text` (observed live).
const MAC_TEXT:&str="public.utf8-plain-text";
const BLOCK_BYTES:usize=0x20000;
const MAX_BLOCKS:usize=64;
const MAX_WINDOWS_BYTES:usize=MAX_TEXT*2+2;
const REASSEMBLY_TIMEOUT:Duration=Duration::from_secs(10);

#[derive(Clone,Copy,PartialEq,Eq,Debug)]
enum TextFormat {Windows,Mac}
impl TextFormat {
    fn id(self)->u64{match self{Self::Windows=>UNICODE_TEXT,Self::Mac=>0}}
    fn name(self)->&'static str{match self{Self::Windows=>"CF_UNICODETEXT",Self::Mac=>MAC_TEXT}}
}
#[derive(Clone,Copy,PartialEq,Eq,Debug)]
pub enum FormatKind {WindowsText,MacText,Html,Rtf,Png,Jpeg,Tiff,Files}
impl FormatKind {
    fn of(id:u64,name:&str)->Option<Self>{
        if name.len()>128{return None;}
        let lower=name.to_ascii_lowercase();
        let kind=match lower.as_str(){
            ""|"cf_unicodetext" if id==UNICODE_TEXT=>Self::WindowsText,
            "public.utf8-plain-text"=>Self::MacText,
            "public.file-url"|"text/uri-list"=>Self::Files,
            "public.html"|"html format"|"cf_html"|"text/html"=>Self::Html,
            "public.rtf"|"rich text format"|"cf_rtf"|"text/rtf"=>Self::Rtf,
            "public.png"|"png"|"image/png"=>Self::Png,
            "public.jpeg"|"public.jpg"|"jpeg"|"jpg"|"jfif"|"image/jpeg"=>Self::Jpeg,
            "public.tiff"|"public.tif"|"tiff"|"image/tiff"=>Self::Tiff,
            _=>return None,
        };
        Some(kind)
    }
    fn is_image(self)->bool{matches!(self,Self::Png|Self::Jpeg|Self::Tiff)}
    fn rank(self)->u8{match self{
        Self::Files=>0,Self::Html=>1,Self::Png=>2,Self::Jpeg=>3,Self::Tiff=>4,
        Self::WindowsText=>5,Self::MacText=>6,Self::Rtf=>7,
    }}
    fn name(self)->&'static str{match self{
        Self::WindowsText=>"CF_UNICODETEXT",Self::MacText=>MAC_TEXT,
        Self::Files=>"public.file-url",
        Self::Html=>"public.html",Self::Rtf=>"public.rtf",Self::Png=>"public.png",
        Self::Jpeg=>"public.jpeg",Self::Tiff=>"public.tiff",
    }}
}
#[derive(Clone,PartialEq,Eq,Debug)]
pub enum RichContent {
    Files(Vec<String>),
    Text(String),
    Html(String),
    Rtf(Vec<u8>),
    Png(Vec<u8>),
    Jpeg(Vec<u8>),
    Tiff(Vec<u8>),
}
impl RichContent {
    pub fn is_image(&self)->bool{matches!(self,Self::Png(_)|Self::Jpeg(_)|Self::Tiff(_))}
    pub fn bytes_len(&self)->usize{match self{
        Self::Files(paths)=>paths.iter().map(String::len).sum(),
        Self::Text(v)|Self::Html(v)=>v.len(),
        Self::Rtf(v)|Self::Png(v)|Self::Jpeg(v)|Self::Tiff(v)=>v.len(),
    }}
    pub fn format(&self)->&'static str{match self{
        Self::Files(_)=>"files",
        Self::Text(_)=>"text",Self::Html(_)=>"html",Self::Rtf(_)=>"rtf",
        Self::Png(_)=>"png",Self::Jpeg(_)=>"jpeg",Self::Tiff(_)=>"tiff",
    }}
}
#[derive(Clone,Default)]
pub struct Payload {
    pub text:Option<String>,
    pub html:Option<String>,
    pub rtf:Option<Vec<u8>>,
    pub png:Option<Vec<u8>>,
    pub jpeg:Option<Vec<u8>>,
    pub tiff:Option<Vec<u8>>,
}
impl Payload {
    pub fn text(text:String)->Self{Self{text:Some(text),..Self::default()}}
    pub fn with_html(mut self,html:String)->Self{self.html=Some(html);self}
    pub fn with_rtf(mut self,rtf:Vec<u8>)->Self{self.rtf=Some(rtf);self}
    pub fn with_png(mut self,png:Vec<u8>)->Self{self.png=Some(png);self}
    pub fn with_jpeg(mut self,jpeg:Vec<u8>)->Self{self.jpeg=Some(jpeg);self}
    pub fn with_tiff(mut self,tiff:Vec<u8>)->Self{self.tiff=Some(tiff);self}
    fn serve(&self,kind:FormatKind)->Result<Option<Vec<u8>>,&'static str>{
        let data=match kind{
            FormatKind::WindowsText=>self.text.as_ref().filter(|text|text.len()<=MAX_TEXT&&!text.contains('\0')).map(|text|encode_windows(text.as_str())),
            FormatKind::MacText=>self.text.as_ref().filter(|text|text.len()<=MAX_CLIPBOARD_BYTES&&!text.contains('\0')).map(|text|text.as_bytes().to_vec()),
            FormatKind::Files=>None, // Never serve a local URI or fabricate an outbound format id.
            FormatKind::Html=>self.html.as_ref().filter(|text|text.len()<=MAX_CLIPBOARD_BYTES&&!text.contains('\0')).map(|text|text.as_bytes().to_vec()),
            FormatKind::Rtf=>self.rtf.clone().filter(|data|!data.is_empty()&&data.len()<=MAX_CLIPBOARD_BYTES&&!data.contains(&0)),
            FormatKind::Png=>self.png.clone().filter(|data|valid_image(data,kind)),
            FormatKind::Jpeg=>self.jpeg.clone().filter(|data|valid_image(data,kind)),
            FormatKind::Tiff=>self.tiff.clone().filter(|data|valid_image(data,kind)),
        };
        let limit=if kind==FormatKind::WindowsText{MAX_WINDOWS_BYTES}else{MAX_CLIPBOARD_BYTES};
        Ok(data.filter(|bytes|bytes.len()<=limit))
    }
}
pub struct ResultMessages {pub messages:Vec<(u32,Vec<u8>)>,pub text:Option<String>,pub rich:Option<RichContent>}
impl Default for ResultMessages {fn default()->Self{Self{messages:Vec::new(),text:None,rich:None}}}
#[derive(Clone,Debug)]
struct FormatEntry {id:u64,name:String,kind:FormatKind}
struct Pending {
    key:String,
    kind:FormatKind,
    count:Option<usize>,
    blocks:BTreeMap<usize,Vec<u8>>,
    started:Instant,
    candidates:Vec<FormatEntry>,
}
#[derive(Default)]
pub struct State {images_disabled:bool, local:Option<Payload>, pending:Option<Pending>, fallback:Option<FormatEntry> }
pub fn format_ids(rpc:&[u8])->Vec<u64>{
    let Ok(Some(clip))=bytes(rpc,9) else{return Vec::new();};
    let Ok(Some(list))=bytes(clip,1) else{return Vec::new();};
    let Ok(fields)=decode_wire(list) else{return Vec::new();};
    fields.iter().filter(|f|f.number==1).filter_map(|f|match f.value{WireValue::Bytes(format)=>number(format,1).ok(),_=>None}).take(32).collect()
}

fn int(field:u32,value:u64,out:&mut Vec<u8>){varint(u64::from(field)<<3,out);varint(value,out);}
fn string(field:u32,value:&str,out:&mut Vec<u8>){nested(field,value.as_bytes(),out);}
fn number(data:&[u8],field:u32)->Result<u64,&'static str>{
    let fields=decode_wire(data).map_err(|_|"invalid clipboard message")?;
    let mut matching=fields.iter().filter(|f|f.number==field);
    let first=matching.next();
    if matching.next().is_some(){return Err("duplicate clipboard field");}
    match first.map(|f|&f.value){
        Some(WireValue::Varint(v))=>Ok(*v),None=>Ok(0),_=>Err("invalid clipboard integer"),
    }
}
fn bytes(data:&[u8],field:u32)->Result<Option<&[u8]>,&'static str>{
    let fields=decode_wire(data).map_err(|_|"invalid clipboard message")?;
    let mut matching=fields.iter().filter(|f|f.number==field);
    let first=matching.next();
    if matching.next().is_some(){return Err("duplicate clipboard field");}
    match first.map(|f|&f.value){
        Some(WireValue::Bytes(v))=>Ok(Some(*v)),None=>Ok(None),_=>Err("invalid clipboard bytes"),
    }
}
fn text_field(data:&[u8],field:u32)->Result<&str,&'static str>{
    std::str::from_utf8(bytes(data,field)?.unwrap_or(&[])).map_err(|_|"invalid clipboard string")
}
fn header(data:&[u8])->Result<&[u8],&'static str>{
    let h=bytes(data,1)?.ok_or("missing clipboard request header")?;
    if h.len()>32{return Err("clipboard header exceeds limit");}
    number(h,1)?;Ok(h)
}
fn request(id:u64,kind:u32,body:&[u8])->Vec<u8>{
    let mut h=Vec::new();int(1,id,&mut h);
    let mut clip=Vec::new();nested(kind,body,&mut clip);
    let mut rpc=Vec::new();nested(1,&h,&mut rpc);nested(9,&clip,&mut rpc);rpc
}
fn response(h:&[u8],kind:u32,body:&[u8])->Vec<u8>{
    let mut clip=Vec::new();nested(kind,body,&mut clip);
    let mut rpc=Vec::new();nested(1,h,&mut rpc);nested(5,&clip,&mut rpc);rpc
}
fn encode_windows(text:&str)->Vec<u8>{
    text.replace("\r\n","\n").replace('\n',"\r\n").encode_utf16().chain(std::iter::once(0)).flat_map(u16::to_le_bytes).collect()
}
fn decode_windows(data:&[u8])->Result<String,&'static str>{
    if data.len()>MAX_WINDOWS_BYTES||data.len()%2!=0{return Err("invalid Unicode clipboard length");}
    let mut chars:Vec<u16>=data.chunks_exact(2).map(|v|u16::from_le_bytes([v[0],v[1]])).collect();
    if chars.last()==Some(&0){chars.pop();}
    if chars.contains(&0){return Err("embedded NUL in clipboard text");}
    let text=String::from_utf16(&chars).map_err(|_|"invalid Unicode clipboard text")?.replace("\r\n","\n");
    if text.len()>MAX_TEXT{return Err("clipboard text exceeds limit");}Ok(text)
}
fn decode_mac_text(data:&[u8])->Result<String,&'static str>{
    let data=data.strip_suffix(&[0]).unwrap_or(data);
    if data.len()>MAX_CLIPBOARD_BYTES{return Err("clipboard text exceeds limit");}
    let text=std::str::from_utf8(data).map_err(|_|"invalid UTF-8 clipboard text")?;
    if text.contains('\0'){return Err("embedded NUL in clipboard text");}
    Ok(text.to_owned())
}
fn strip_nul(data:&[u8])->&[u8]{data.strip_suffix(&[0]).unwrap_or(data)}
// Inspect only frame zero, without inflating pixels or following linked IFDs.
// ImageKit independently checks the decoded dimensions and MIME before paste.
fn jpeg_size(data:&[u8])->Option<(u32,u32)>{
    let mut rest=data.strip_prefix(&[0xff,0xd8])?;
    while let Some((&0xff,tail))=rest.split_first(){
        rest=tail;
        while rest.first()==Some(&0xff){rest=rest.get(1..)?;}
        let (&marker,segment)=rest.split_first()?;
        if matches!(marker,0x00|0xd8..=0xda){return None;}
        let len=u16::from_be_bytes(segment.get(..2)?.try_into().ok()?) as usize;
        let body=segment.get(2..len)?;
        if matches!(marker,0xc0..=0xc3|0xc5..=0xc7|0xc9..=0xcb|0xcd..=0xcf){
            let height=u16::from_be_bytes(body.get(1..3)?.try_into().ok()?);
            let width=u16::from_be_bytes(body.get(3..5)?.try_into().ok()?);
            return Some((width.into(),height.into()));
        }
        rest=segment.get(len..)?;
    }
    None
}
fn tiff_size(data:&[u8])->Option<(u32,u32)>{
    let little=match data.get(..4)?{b"II*\0"=>true,b"MM\0*"=>false,_=>return None};
    let short=|v:[u8;2]|if little{u16::from_le_bytes(v)}else{u16::from_be_bytes(v)};
    let long=|v:[u8;4]|if little{u32::from_le_bytes(v)}else{u32::from_be_bytes(v)};
    let offset=long(data.get(4..8)?.try_into().ok()?) as usize;
    if offset<8{return None;}
    let ifd=data.get(offset..)?;
    let count=short(ifd.get(..2)?.try_into().ok()?) as usize;
    let mut dims=[None,None];
    for tag in ifd.get(2..2+12*count)?.chunks_exact(12){
        let id=short([tag[0],tag[1]]);
        if !(256..=257).contains(&id){continue;}
        let slot=&mut dims[(id-256) as usize];
        if slot.is_some()||long(tag[4..8].try_into().ok()?)!=1{return None;}
        *slot=Some(match short([tag[2],tag[3]]){
            3=>short([tag[8],tag[9]]).into(),
            4=>long(tag[8..12].try_into().ok()?),
            _=>return None,
        });
    }
    Some((dims[0]?,dims[1]?))
}
fn valid_image(data:&[u8],kind:FormatKind)->bool{
    if data.len()>MAX_CLIPBOARD_BYTES{return false;}
    let size=match kind{
        FormatKind::Png=>data.strip_prefix(b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR").and_then(|header|{
            Some((u32::from_be_bytes(header.get(..4)?.try_into().ok()?),
                  u32::from_be_bytes(header.get(4..8)?.try_into().ok()?)))
        }),
        FormatKind::Jpeg=>jpeg_size(data),
        FormatKind::Tiff=>tiff_size(data),
        _=>None,
    };
    size.is_some_and(|(w,h)| (1..=8192).contains(&w)&&(1..=8192).contains(&h)&&w*h<=8*1024*1024)
}
#[cfg(test)]
pub const PNG_HEADER:&[u8]=b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR\0\0\0\x01\0\0\0\x01";
fn decode_content(kind:FormatKind,data:&[u8])->Result<RichContent,&'static str>{
    if data.len()>MAX_CLIPBOARD_BYTES{return Err("clipboard transfer exceeds limit");}
    match kind{
        FormatKind::WindowsText=>Ok(RichContent::Text(decode_windows(data)?)),
        FormatKind::MacText=>Ok(RichContent::Text(decode_mac_text(data)?)),
        FormatKind::Files=>crate::mac_desktop_files::parse_list(data).map(RichContent::Files),
        FormatKind::Html=>{
            let data=strip_nul(data);
            if data.len()>MAX_CLIPBOARD_BYTES{return Err("clipboard text exceeds limit");}
            let text=std::str::from_utf8(data).map_err(|_|"invalid UTF-8 clipboard HTML")?;
            if text.is_empty()||text.contains('\0'){return Err("invalid clipboard HTML");}
            Ok(RichContent::Html(text.to_owned()))
        }
        FormatKind::Rtf=>{
            let data=strip_nul(data);
            if !data.starts_with(b"{\\rtf")||data.contains(&0){return Err("invalid clipboard RTF");}
            Ok(RichContent::Rtf(data.to_vec()))
        }
        FormatKind::Png|FormatKind::Jpeg|FormatKind::Tiff=>{
            if !valid_image(data,kind){return Err("invalid clipboard image");}
            Ok(match kind{
                FormatKind::Png=>RichContent::Png(data.to_vec()),
                FormatKind::Jpeg=>RichContent::Jpeg(data.to_vec()),
                FormatKind::Tiff=>RichContent::Tiff(data.to_vec()),
                _=>unreachable!(),
            })
        }
    }
}
fn parse_formats(list:&[u8],mac:bool)->Result<Vec<FormatEntry>,&'static str>{
    // Truncating the list before seeing the file UTI could select its path
    // text instead. Reject ambiguous Mac advertisements as a whole.
    let fields=crate::protocol::decode_wire_limited(list,if mac{32}else{usize::MAX})
        .map_err(|_|"invalid clipboard format list")?;
    let mut entries=Vec::new();
    // Inspect the entire advertisement before filtering unsupported formats.
    // An unknown Office/vector type must not leave its bitmap preview as the
    // only candidate (including on refusal, timeout or failed decoding).
    let mut image=false;
    let mut other=false;
    for field in fields{
        if field.number!=1{continue;}
        let WireValue::Bytes(format)=field.value else{other=true;continue;};
        let id=match number(format,1){Ok(id)=>id,Err(e) if mac=>return Err(e),Err(_)=>continue};
        let a=text_field(format,2);
        let b=text_field(format,3);
        let (a,b)=if mac{(a?,b?)}else{(a.unwrap_or(""),b.unwrap_or(""))};
        let name=if a.is_empty(){b}else{a};
        let kind=FormatKind::of(id,name);
        if mac&&!a.is_empty()&&!b.is_empty()&&!a.eq_ignore_ascii_case(b){
            let alternate=FormatKind::of(id,b);
            if kind==Some(FormatKind::Files)||alternate==Some(FormatKind::Files){
                return Err("ambiguous clipboard file format");
            }
            if alternate!=kind&&(kind.is_some_and(FormatKind::is_image)||alternate.is_some_and(FormatKind::is_image)){
                image=true;other=true;
            }
        }
        if kind.is_some_and(FormatKind::is_image){image=true;}else{other=true;}
        if name.len()>128{continue;}
        if let Some(kind)=kind{entries.push(FormatEntry{id,name:name.to_owned(),kind});}
        if entries.len()>=32{break;}
    }
    if mac&&image&&other{
        // Files retain their separate explicit confirmation path. Never use
        // an object's plain-text or HTML preview to replace the original either.
        entries.retain(|e|e.kind==FormatKind::Files);
    }
    Ok(entries)
}
fn choose_candidates(entries:&[FormatEntry])->(Option<FormatEntry>,Vec<FormatEntry>){
    let mut ordered=entries.to_vec();
    ordered.sort_by_key(|entry|entry.kind.rank());
    let mut unique=Vec::new();
    for entry in ordered{
        if unique.iter().any(|existing:&FormatEntry|existing.kind==entry.kind){continue;}
        unique.push(entry);
    }
    if unique.is_empty(){(None,Vec::new())}else{
        let first=unique.remove(0);(Some(first),unique)
    }
}
fn make_key(id:u64)->String{
    let epoch=std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap_or_default().as_secs() as u32;
    format!("{epoch:08x}-0000-4000-8000-{:012x}",id & 0xffffffffffff)
}
fn ask_message(next:&mut impl FnMut()->u64,entry:&FormatEntry)->(Vec<u8>,Pending){
    let id=next();
    let key=make_key(id);
    let name=if entry.name.is_empty(){entry.kind.name().to_owned()}else{entry.name.clone()};
    let mut ask=Vec::new();int(1,entry.id,&mut ask);string(2,&key,&mut ask);string(3,&name,&mut ask);
    let pending=Pending{key,kind:entry.kind,count:None,blocks:BTreeMap::new(),started:Instant::now(),candidates:Vec::new()};
    (request(id,2,&ask),pending)
}
impl State{
    /// Replace the local provider payload without sending an offer (used when
    /// the caller advertises explicit named formats).
    pub fn set_local(&mut self,payload:Payload){self.local=Some(payload);}
    pub fn offer(&mut self,id:u64,text:String)->Result<Vec<u8>,&'static str>{self.offer_formats(id,Payload::text(text),&[TextFormat::Windows])}
    /// Viewer offers: Windows hosts pick CF_UNICODETEXT, the official Mac host its UTF-8 type.
    pub fn offer_any_host(&mut self,id:u64,text:String)->Result<Vec<u8>,&'static str>{self.offer_formats(id,Payload::text(text),&[TextFormat::Windows,TextFormat::Mac])}
    fn offer_formats(&mut self,id:u64,payload:Payload,formats:&[TextFormat])->Result<Vec<u8>,&'static str>{
        let text=payload.text.as_deref().ok_or("missing clipboard text")?;
        let mac=formats.contains(&TextFormat::Mac);
        if !mac&&text.len()>MAX_TEXT{return Err("clipboard text exceeds limit");}
        if text.len()>MAX_CLIPBOARD_BYTES{return Err("clipboard text exceeds limit");}
        if text.contains('\0'){return Err("clipboard encoded text exceeds limit");}
        // CRLF expansion can exceed the legacy Windows UTF-16 budget even when
        // the Mac UTF-8 bytes fit. Advertise only formats that can be served.
        let windows_fits=text.len()<=MAX_TEXT&&encode_windows(text).len()<=MAX_WINDOWS_BYTES;
        if !windows_fits&&!mac{return Err("clipboard encoded text exceeds limit");}
        self.local=Some(payload);
        let mut list=Vec::new();
        for kind in formats {if *kind==TextFormat::Windows&&!windows_fits{continue;}let mut format=Vec::new();int(1,kind.id(),&mut format);string(2,kind.name(),&mut format);nested(1,&format,&mut list);}
        Ok(request(id,1,&list))
    }
    fn switch_to_next(&mut self,out:&mut ResultMessages,next:&mut impl FnMut()->u64){
        if let Some(mut pending)=self.pending.take(){
            if !pending.candidates.is_empty(){
                let entry=pending.candidates.remove(0);
                let rest=pending.candidates;
                let (ask,mut replacement)=ask_message(next,&entry);
                replacement.candidates=rest;
                self.pending=Some(replacement);
                out.messages.push((21,ask));
            }
        }
    }
    pub fn clear_incoming(&mut self){self.pending=None;self.fallback=None;}
    pub fn set_image_sync(&mut self,enabled:bool){
        self.images_disabled=!enabled;
        if !enabled{self.clear_image_request();}
    }
    pub fn clear_image_request(&mut self){
        if self.pending.as_ref().is_some_and(|p|p.kind.is_image()){self.clear_incoming();}
    }
    pub fn clear_file_request(&mut self){
        if self.pending.as_ref().is_some_and(|p|p.kind==FormatKind::Files){self.clear_incoming();}
    }
    pub fn receiving(&self)->bool{self.pending.is_some()}
    pub fn has_fallback(&self)->bool{self.fallback.is_some()}
    pub fn fallback(&mut self,next:&mut impl FnMut()->u64)->Option<Vec<u8>>{
        let plain=self.fallback.take()?;
        let (ask,pending)=ask_message(next,&plain);
        self.pending=Some(pending);
        Some(ask)
    }
    pub fn expire(&mut self,next:&mut impl FnMut()->u64)->Option<Vec<u8>>{
        if !self.pending.as_ref().is_some_and(|p|p.started.elapsed()>=REASSEMBLY_TIMEOUT){return None;}
        self.fallback=self.pending.take()?.candidates.into_iter().find(|entry|matches!(entry.kind,FormatKind::MacText|FormatKind::WindowsText));
        self.fallback(next)
    }
    pub fn request(&mut self,rpc:&[u8],next:&mut impl FnMut()->u64)->Result<ResultMessages,&'static str>{
        self.request_for_target(rpc,next,true,false)
    }
    pub fn request_for_target(&mut self,rpc:&[u8],next:&mut impl FnMut()->u64,mac:bool,allow_files:bool)->Result<ResultMessages,&'static str>{
        if rpc.len()>MAX_CLIPBOARD_BYTES+1024{return Err("clipboard RPC exceeds limit");}
        if self.pending.as_ref().is_some_and(|pending|pending.started.elapsed()>=REASSEMBLY_TIMEOUT){self.pending=None;}
        let Some(clip)=bytes(rpc,9)? else{return Ok(ResultMessages::default());};
        let h=header(rpc)?;
        if decode_wire(clip).map_err(|_|"invalid clipboard request")?.iter().filter(|f|matches!(f.number,1..=3)).count()>1{
            return Err("ambiguous clipboard request");
        }
        let mut out=ResultMessages::default();
        if let Some(list)=bytes(clip,1)?{
            out.messages.push((22,response(h,1,&[])));
            let mut entries=parse_formats(list,mac)?;
            if self.images_disabled{entries.retain(|e|!e.kind.is_image());}
            if !mac {entries.retain(|e|matches!(e.kind,FormatKind::WindowsText|FormatKind::MacText));}
            // A file offer must never fall back to syncing paths as ordinary text.
            if entries.iter().any(|e|e.kind==FormatKind::Files){
                entries.retain(|e|allow_files&&e.kind==FormatKind::Files);
            }
            self.fallback=None;
            let (chosen,candidates)=choose_candidates(&entries);
            self.pending=None;
            if let Some(entry)=chosen{
                let (ask,mut pending)=ask_message(next,&entry);
                pending.candidates=candidates;
                self.pending=Some(pending);
                out.messages.push((21,ask));
            }
        }else if let Some(ask)=bytes(clip,2)?{
            let key=text_field(ask,2)?;
            if key.len()>256||key.is_empty(){return Err("invalid clipboard block key");}
            let id=number(ask,1)?;
            let name=text_field(ask,3).unwrap_or("");
            let kind=FormatKind::of(id,name);
            let data=match (kind,self.local.as_ref()){
                (Some(kind),Some(local))=>local.serve(kind).ok().flatten().filter(|data|data.len()<=MAX_CLIPBOARD_BYTES&&data.chunks(BLOCK_BYTES).len()<=MAX_BLOCKS),
                _=>None,
            };
            let mut confirm=Vec::new();int(1,if data.is_some(){1}else{2},&mut confirm);string(2,key,&mut confirm);
            if let Some(data)=&data{int(3,data.chunks(BLOCK_BYTES).len() as u64,&mut confirm);}
            out.messages.push((22,response(h,2,&confirm)));
            if let Some(data)=data{
                for (index,part) in data.chunks(BLOCK_BYTES).enumerate(){
                    let mut block=Vec::new();string(1,key,&mut block);int(2,index as u64,&mut block);nested(3,part,&mut block);
                    out.messages.push((21,request(next(),3,&block)));
                }
            }
        }else if let Some(block)=bytes(clip,3)?{
            let key=text_field(block,1)?;
            let index=usize::try_from(number(block,2)?).map_err(|_|"invalid clipboard block index")?;
            let data=bytes(block,3)?.unwrap_or(&[]);
            let Some(pending)=self.pending.as_mut() else{return Err(UNSOLICITED_BLOCK);};
            if key!=pending.key{return Ok(out);} // late block from a superseded format
            if index>MAX_BLOCKS||data.len()>BLOCK_BYTES{
                self.switch_to_next(&mut out,next);
                if self.pending.is_none(){return Err("clipboard block exceeds limit");}
                return Ok(out);
            }
            if let Some(existing)=pending.blocks.get(&index){
                if existing!=data{self.pending=None;return Err("conflicting clipboard block");}
            }else if pending.blocks.values().map(Vec::len).sum::<usize>()+data.len()>
              (if pending.kind==FormatKind::Files{crate::mac_desktop_files::MAX_LIST_BYTES}else{MAX_CLIPBOARD_BYTES}){
                self.switch_to_next(&mut out,next);
                if self.pending.is_none(){return Err("clipboard transfer exceeds limit");}
                return Ok(out);
            }else{
                pending.blocks.insert(index,data.to_vec());
            }
            let mut confirm=Vec::new();string(1,key,&mut confirm);int(2,index as u64,&mut confirm);int(3,1,&mut confirm);
            out.messages.push((22,response(h,3,&confirm)));
            self.complete(&mut out,next)?;
        }
        Ok(out)
    }
    pub fn response(&mut self,rpc:&[u8],next:&mut impl FnMut()->u64)->Result<ResultMessages,&'static str>{
        if self.pending.as_ref().is_some_and(|pending|pending.started.elapsed()>=REASSEMBLY_TIMEOUT){self.pending=None;}
        let Some(clip)=bytes(rpc,5)? else{return Ok(ResultMessages::default());};
        let Some(confirm)=bytes(clip,2)? else{return Ok(ResultMessages::default());};
        let Some(pending)=self.pending.as_mut() else{return Ok(ResultMessages::default());};
        if text_field(confirm,2)?!=pending.key{return Ok(ResultMessages::default());}
        let mut out=ResultMessages::default();
        let status=number(confirm,1)?;
        if status!=1{self.switch_to_next(&mut out,next);return Ok(out);}
        let count=usize::try_from(number(confirm,3)?).map_err(|_|"invalid clipboard block count")?;
        if count==0||count>MAX_BLOCKS{self.switch_to_next(&mut out,next);return Ok(out);}
        if pending.count.is_some_and(|previous|previous!=count){
            self.pending=None;
            return Err("conflicting clipboard block count");
        }
        pending.count=Some(count);
        self.complete(&mut out,next)?;
        Ok(out)
    }
    fn complete(&mut self,out:&mut ResultMessages,next:&mut impl FnMut()->u64)->Result<(),&'static str>{
        let Some(pending)=&self.pending else{return Ok(());};
        // A peer may number from zero or one. Never accept a mixture or
        // silently drop surplus indices, even when the confirm arrives last.
        let max=pending.count.unwrap_or(MAX_BLOCKS);
        if pending.blocks.len()>max || pending.blocks.keys().any(|i|*i>max) ||
           (pending.blocks.contains_key(&0)&&pending.blocks.contains_key(&max)) {
            self.pending=None;
            return Err("invalid clipboard block range");
        }
        let Some(count)=pending.count else{return Ok(());};
        let first=if (0..count).all(|i|pending.blocks.contains_key(&i)){0}
            else if (1..=count).all(|i|pending.blocks.contains_key(&i)){1}
            else{return Ok(());};
        let data:Vec<u8>=(first..first+count).flat_map(|i|pending.blocks[&i].iter().copied()).collect();
        let kind=pending.kind;
        match decode_content(kind,&data){
            Ok(content)=>{
                self.fallback=if matches!(content,RichContent::Text(_)){None}else{
                    pending.candidates.iter().find(|e|matches!(e.kind,FormatKind::MacText|FormatKind::WindowsText)).cloned()
                };
                self.pending=None;
                match content{
                    RichContent::Text(text)=>{out.text=Some(text);out.rich=None;}
                    rich=>{out.text=None;out.rich=Some(rich);}
                }
                Ok(())
            }
            Err(reason)=>{
                self.switch_to_next(out,next);
                if self.pending.is_none(){Err(reason)}else{Ok(())}
            }
        }
    }
}

#[cfg(test)]
mod tests{
    use super::*;
    fn mac_offer(entries:&[(u64,&str)])->Vec<u8>{
        let mut list=Vec::new();
        for (id,name) in entries{
            let mut format=Vec::new();int(1,*id,&mut format);string(2,name,&mut format);nested(1,&format,&mut list);
        }
        request(1,1,&list)
    }
    fn ask_of(messages:&[(u32,Vec<u8>)])->Option<(u64,String,String)>{
        for (kind,message) in messages{
            if *kind!=21{continue;}
            let Ok(Some(clip))=bytes(message,9) else{continue;};
            let Ok(Some(ask))=bytes(clip,2) else{continue;};
            let id=number(ask,1).unwrap_or(u64::MAX);
            let key=text_field(ask,2).unwrap_or("").to_owned();
            let name=text_field(ask,3).unwrap_or("").to_owned();
            return Some((id,key,name));
        }
        None
    }
    #[test] fn mac_utf8_budget_independent_of_windows_crlf_expansion(){
        let text="A\n".repeat(MAX_TEXT/2);
        let mut viewer=State::default();
        assert!(viewer.offer(1,text.clone()).is_err());
        let offer=viewer.offer_any_host(2,text.clone()).unwrap();
        assert_eq!(format_ids(&offer),vec![0]);
        for kind in [TextFormat::Windows,TextFormat::Mac] {
            let mut ask=Vec::new();
            int(1,kind.id(),&mut ask);string(2,"k",&mut ask);string(3,kind.name(),&mut ask);
            let replies=viewer.request(&request(3,2,&ask),&mut||4).unwrap();
            if kind==TextFormat::Windows{assert_eq!(replies.messages.len(),1);continue;}
            let data=bytes(&replies.messages[1].1,9).unwrap().unwrap();
            let block=bytes(data,3).unwrap().unwrap();
            assert_eq!(bytes(block,3).unwrap().unwrap(),text.as_bytes());
        }
        assert!(viewer.offer_any_host(5,"a".repeat(MAX_CLIPBOARD_BYTES+1)).is_err());
    }
    #[test] fn mac_utf8_text_round_trips_both_directions(){
        let mut mac=Vec::new();int(1,0,&mut mac);string(2,MAC_TEXT,&mut mac);
        let mut list=Vec::new();nested(1,&mac,&mut list);
        let mut viewer=State::default();let mut id=200;let mut next=||{id+=1;id};
        let asked=viewer.request(&request(7,1,&list),&mut next).unwrap();
        assert_eq!(asked.messages.len(),2);
        let ask_rpc=&asked.messages[1].1;let clip=bytes(ask_rpc,9).unwrap().unwrap();let ask=bytes(clip,2).unwrap().unwrap();
        assert_eq!(number(ask,1),Ok(0));assert_eq!(text_field(ask,3),Ok(MAC_TEXT));
        let key=text_field(ask,2).unwrap().to_owned();
        let mut confirm=Vec::new();int(1,1,&mut confirm);string(2,&key,&mut confirm);int(3,1,&mut confirm);
        assert!(viewer.response(&response(header(ask_rpc).unwrap(),2,&confirm),&mut next).unwrap().text.is_none());
        let mut block=Vec::new();string(1,&key,&mut block);int(2,0,&mut block);nested(3,"中文 text\n".as_bytes(),&mut block);
        assert_eq!(viewer.request(&request(8,3,&block),&mut next).unwrap().text.as_deref(),Some("中文 text\n"));
        let offer=viewer.offer_any_host(9,"hi".into()).unwrap();
        assert_eq!(format_ids(&offer),vec![13,0]);
        let mut ask=Vec::new();int(1,0,&mut ask);string(2,"k",&mut ask);string(3,MAC_TEXT,&mut ask);
        let out=viewer.request(&request(10,2,&ask),&mut next).unwrap();
        let data=bytes(bytes(bytes(&out.messages[1].1,9).unwrap().unwrap(),3).unwrap().unwrap(),3).unwrap().unwrap();
        assert_eq!(data,b"hi");
        assert_eq!(format_ids(&State::default().offer(1,"hi".into()).unwrap()),vec![13]);
    }
    #[test] fn large_mac_text_over_30kib_round_trips_in_bounded_blocks(){
        let text="大文本🙂\n".repeat(12000);
        assert!(text.len()>MAX_TEXT);
        let mut provider=State::default();
        let offer=provider.offer_any_host(1,text.clone()).unwrap();
        let mut receiver=State::default();let mut id=10;let mut next=||{id+=1;id};
        let asked=receiver.request(&offer,&mut next).unwrap();
        let (_,_,name)=ask_of(&asked.messages).unwrap();
        assert_eq!(name,MAC_TEXT);
        let sent=provider.request(&asked.messages[1].1,&mut next).unwrap();
        assert!(sent.messages.len()>2,"expected multiple 128KiB blocks");
        let receiver_confirm=&sent.messages[0].1;
        for (_,block) in sent.messages.iter().skip(1).rev(){
            let partial=receiver.request(block,&mut next).unwrap();
            assert!(partial.text.is_none());
        }
        let done=receiver.response(receiver_confirm,&mut next).unwrap();
        assert_eq!(done.text.as_deref(),Some(text.as_str()));
    }
    #[test] fn rich_named_formats_negotiate_or_fall_back_to_plain_text(){
        let mut host=State::default();
        host.local=Some(Payload::text("plain fallback".into()).with_html("<b>rich</b>".into()));
        let mut viewer=State::default();let mut id=100;let mut next=||{id+=1;id};
        let asked=viewer.request(&mac_offer(&[(4,"public.utf8-plain-text"),(7,"public.html")]),&mut next).unwrap();
        let (format_id,_,name)=ask_of(&asked.messages).unwrap();
        assert_eq!(format_id,7);
        assert_eq!(name,"public.html");
        let sent=host.request(&asked.messages[1].1,&mut next).unwrap();
        viewer.response(&sent.messages[0].1,&mut next).unwrap();
        let done=viewer.request(&sent.messages[1].1,&mut next).unwrap();
        assert_eq!(done.rich,Some(RichContent::Html("<b>rich</b>".into())));
        // Unsupported rich offer falls back to plain text.
        let mut viewer=State::default();
        let asked=viewer.request(&mac_offer(&[(9,"public.unsupported"),(4,"public.utf8-plain-text")]),&mut next).unwrap();
        let (_,_,name)=ask_of(&asked.messages).unwrap();
        assert_eq!(name,"public.utf8-plain-text");
        // A peer that refuses the selected rich format triggers an automatic plain-text ask.
        host.local=Some(Payload::text("fallback text".into()));
        let mut viewer=State::default();
        let asked=viewer.request(&mac_offer(&[(7,"public.html"),(4,"public.utf8-plain-text")]),&mut next).unwrap();
        let refused=host.request(&asked.messages[1].1,&mut next).unwrap();
        assert_eq!(number(bytes(bytes(&refused.messages[0].1,5).unwrap().unwrap(),2).unwrap().unwrap(),1),Ok(2));
        let fallback=viewer.response(&refused.messages[0].1,&mut next).unwrap();
        assert_eq!(fallback.messages.len(),1);
        let (_,_,name)=ask_of(&fallback.messages).unwrap();
        assert_eq!(name,"public.utf8-plain-text");
        let sent=host.request(&fallback.messages[0].1,&mut next).unwrap();
        viewer.response(&sent.messages[0].1,&mut next).unwrap();
        let done=viewer.request(&sent.messages[1].1,&mut next).unwrap();
        assert_eq!(done.text.as_deref(),Some("fallback text"));
    }
    #[test] fn rich_images_and_rtf_decode_and_fallback_when_unsupported(){
        for (name,bytes,expected) in [
            ("public.png",PNG_HEADER.to_vec(),"png"),
            ("public.jpeg",vec![0xff,0xd8,0xff,0xc0,0,7,8,0,2,0,3],"jpeg"),
            ("public.tiff",b"II*\0\x08\0\0\0\x02\0\0\x01\x03\0\x01\0\0\0\x02\0\0\0\x01\x01\x04\0\x01\0\0\0\x03\0\0\0".to_vec(),"tiff"),
        ]{
            let mut host=State::default();host.local=Some(Payload::default().with_png(bytes.clone()).with_jpeg(bytes.clone()).with_tiff(bytes.clone()));
            let mut viewer=State::default();let mut id=300;let mut next=||{id+=1;id};
            let asked=viewer.request(&mac_offer(&[(3,name)]),&mut next).unwrap();
            let (_,_,asked_name)=ask_of(&asked.messages).unwrap();
            assert_eq!(asked_name,name);
            let sent=host.request(&asked.messages[1].1,&mut next).unwrap();
            viewer.response(&sent.messages[0].1,&mut next).unwrap();
            let done=viewer.request(&sent.messages[1].1,&mut next).unwrap();
            assert_eq!(done.rich.as_ref().map(RichContent::format),Some(expected));
            assert_eq!(done.rich.as_ref().map(RichContent::bytes_len),Some(bytes.len()));
        }
        let mut host=State::default();host.local=Some(Payload::default().with_rtf(b"{\\rtf1 hello}".to_vec()));
        let mut viewer=State::default();let mut next=||1;
        let asked=viewer.request(&mac_offer(&[(5,"public.rtf")]),&mut next).unwrap();
        let sent=host.request(&asked.messages[1].1,&mut next).unwrap();
        viewer.response(&sent.messages[0].1,&mut next).unwrap();
        let done=viewer.request(&sent.messages[1].1,&mut next).unwrap();
        assert_eq!(done.rich,Some(RichContent::Rtf(b"{\\rtf1 hello}".to_vec())));
        // Only a second raster encoding can be used as a screenshot fallback.
        let mut host=State::default();
        host.set_local(Payload::default().with_png(vec![0]).with_jpeg(vec![0xff,0xd8,0xff,0xc0,0,7,8,0,2,0,3]));
        let mut viewer=State::default();
        let asked=viewer.request(&mac_offer(&[(3,"public.png"),(4,"public.jpeg")]),&mut next).unwrap();
        let sent=host.request(&asked.messages[1].1,&mut next).unwrap();
        assert_eq!(number(bytes(bytes(&sent.messages[0].1,5).unwrap().unwrap(),2).unwrap().unwrap(),1),Ok(2));
        let fallback=viewer.response(&sent.messages[0].1,&mut next).unwrap();
        assert_eq!(ask_of(&fallback.messages).unwrap().2,"public.jpeg");
    }
    #[test]
    fn bitmap_previews_never_become_candidates_even_after_filtering_or_failure(){
        let mut viewer=State::default();
        let mut id=100;let mut next=||{id+=1;id};
        for extra in ["com.microsoft.PowerPoint.Slide.12","application/vnd.ms-office",
                      "application/x-wps-presentation","org.openxmlformats.presentationml",
                      "text/html","public.rtf","image/svg+xml","public.pdf","CF_ENHMETAFILE",
                      "unknown",MAC_TEXT,"",&"x".repeat(129)]{
            for entries in [vec![(3,"public.png"),(4,extra)],vec![(4,extra),(5,"image/jpeg"),(3,"public.tiff")]]{
                let out=viewer.request(&mac_offer(&entries),&mut next).unwrap();
                assert_eq!(out.messages.len(),1);
                assert!(ask_of(&out.messages).is_none());
                assert!(!viewer.receiving()&&!viewer.has_fallback());
            }
        }
        // A single format may carry aliases in both name fields. A private
        // alternate must not disappear behind a recognized first name.
        for (a,b) in [("public.png","WPS"),("PowerPoint","image/png")]{
            let mut f=vec![];string(2,a,&mut f);string(3,b,&mut f);
            let mut list=vec![];nested(1,&f,&mut list);
            let out=viewer.request(&request(2,1,&list),&mut next).unwrap();
            assert!(ask_of(&out.messages).is_none());
        }
        let files=viewer.request_for_target(&mac_offer(&[(1,"public.file-url"),(3,"public.png")]),&mut next,true,true).unwrap();
        assert_eq!(ask_of(&files.messages).unwrap().2,"public.file-url");
    }
    #[test]
    fn invalid_or_oversized_image_headers_are_rejected_before_imagekit(){
        for (kind,data) in [
            (FormatKind::Png,&PNG_HEADER[..20]),
            (FormatKind::Jpeg,&b"\xff\xd8\xff\xe0\xff\xff"[..]),
            (FormatKind::Jpeg,&b"\xff\xd8\xff\xc0\0\x07\x08\xff\xff\xff\xff"[..]),
            (FormatKind::Tiff,&b"MM\0*\xff\xff\xff\xff"[..]),
            (FormatKind::Tiff,&b"II*\0\x08\0\0\0\xff\xff"[..]),
        ] {assert!(decode_content(kind,data).is_err());}
        for (width,height) in [(0u32,1u32),(8193,1),(4096,4096),(u32::MAX,u32::MAX)]{
            let mut header=PNG_HEADER.to_vec();
            header[16..20].copy_from_slice(&width.to_be_bytes());
            header[20..24].copy_from_slice(&height.to_be_bytes());
            assert!(!valid_image(&header,FormatKind::Png));
        }
    }
    #[test] fn desktop_clipboard_negotiates_and_buffers_unicode_until_confirmation(){
        let text="UU-test-中文🙂\n".repeat(900);
        let mut provider=State::default();let mut receiver=State::default();let mut id=10;let mut next=||{id+=1;id};
        let offer=provider.offer(1,text.clone()).unwrap();
        let result=receiver.request(&offer,&mut next).unwrap();assert_eq!(result.messages.len(),2);
        let send=provider.request(&result.messages[1].1,&mut next).unwrap();assert_eq!(send.messages.len(),2);
        for (_,block) in send.messages.iter().skip(1).rev(){assert!(receiver.request(block,&mut next).unwrap().text.is_none());}
        assert_eq!(receiver.response(&send.messages[0].1,&mut next).unwrap().text,Some(text));
    }
    #[test]
    fn rejects_invalid_unicode_unsolicited_blocks_and_unknown_formats(){
        assert!(decode_windows(&[0,0xd8,0,0]).is_err());
        assert!(decode_windows(&[1]).is_err());
        let mut s=State::default();let mut block=Vec::new();string(1,"unknown",&mut block);nested(3,&[0,0],&mut block);
        assert!(s.request(&request(1,3,&block),&mut||2).is_err());
        let mut format=Vec::new();int(1,15,&mut format);let mut list=Vec::new();nested(1,&format,&mut list);
        let out=s.request(&request(1,1,&list),&mut||2).unwrap();assert_eq!(out.messages.len(),1);assert!(s.pending.is_none());
    }
    #[test]
    fn block_cap_timeout_sequence_and_conflict_are_enforced(){
        let offer=mac_offer(&[(7,"public.html"),(4,"public.utf8-plain-text")]);
        let mut receiver=State::default();let mut id=10;let mut next=||{id+=1;id};
        let asked=receiver.request(&offer,&mut next).unwrap();
        let (_,key,_)=ask_of(&asked.messages).unwrap();
        let mut confirm=Vec::new();int(1,1,&mut confirm);string(2,&key,&mut confirm);int(3,2,&mut confirm);
        let pending_confirm=response(header(&asked.messages[1].1).unwrap(),2,&confirm);
        let mut b0=Vec::new();string(1,&key,&mut b0);int(2,0,&mut b0);nested(3,b"first",&mut b0);
        let mut b2=Vec::new();string(1,&key,&mut b2);int(2,2,&mut b2);nested(3,b"third",&mut b2);
        receiver.response(&pending_confirm,&mut next).unwrap();
        assert!(receiver.request(&request(11,3,&b0),&mut next).unwrap().text.is_none());
        assert!(receiver.request(&request(12,3,&b2),&mut next).is_err());
        assert!(receiver.pending.is_none());
        let asked=receiver.request(&offer,&mut next).unwrap();
        let (_,key,_)=ask_of(&asked.messages).unwrap();
        let mut b0=Vec::new();string(1,&key,&mut b0);int(2,0,&mut b0);nested(3,b"first",&mut b0);
        receiver.request(&request(12,3,&b0),&mut next).unwrap();
        // Conflicting duplicate block is rejected.
        let mut conflict=Vec::new();string(1,&key,&mut conflict);int(2,0,&mut conflict);nested(3,b"other",&mut conflict);
        assert!(receiver.request(&request(13,3,&conflict),&mut next).is_err());
        // Timeout drops a stale transfer before a later block arrives.
        let mut viewer=State::default();let mut next=||2;
        let asked=viewer.request(&offer,&mut next).unwrap();
        let (_,stale_key,_)=ask_of(&asked.messages).unwrap();
        let mut stale=Vec::new();string(1,&stale_key,&mut stale);int(2,0,&mut stale);nested(3,b"late",&mut stale);
        viewer.pending.as_mut().unwrap().started=Instant::now()-REASSEMBLY_TIMEOUT-Duration::from_secs(1);
        assert!(viewer.request(&request(14,3,&stale),&mut next).is_err());
        assert!(viewer.pending.is_none());
        // Over-limit accumulation falls back to the plain-text candidate instead of growing memory.
        let mut viewer=State::default();let mut id=50;let mut next=||{id+=1;id};
        let asked=viewer.request(&offer,&mut next).unwrap();
        let (_,key,_)=ask_of(&asked.messages).unwrap();
        let mut confirm=Vec::new();int(1,1,&mut confirm);string(2,&key,&mut confirm);int(3,16,&mut confirm);
        let pending_confirm=response(header(&asked.messages[1].1).unwrap(),2,&confirm);
        viewer.response(&pending_confirm,&mut next).unwrap();
        let mut fallback=None;
        for index in 0..=8usize{
            let mut block=Vec::new();string(1,&key,&mut block);int(2,index as u64,&mut block);nested(3,&vec![b'a';BLOCK_BYTES],&mut block);
            let reply=viewer.request(&request(60+index as u64,3,&block),&mut next).unwrap();
            if index==8{fallback=ask_of(&reply.messages);}
        }
        let (_,new_key,name)=fallback.expect("plain-text fallback ask");
        assert_eq!(name,"public.utf8-plain-text");
        assert_ne!(new_key,key);
        assert_eq!(viewer.pending.as_ref().unwrap().kind,FormatKind::MacText);
    }
    #[test]
    fn conflicting_count_and_expired_rich_never_deliver_a_partial_item(){
        let offer=mac_offer(&[(7,"public.html"),(0,MAC_TEXT)]);
        let mut s=State::default();let mut id=100;let mut next=||{id+=1;id};
        let asked=s.request(&offer,&mut next).unwrap();
        let (_,key,_)=ask_of(&asked.messages).unwrap();
        let confirm=|count|{let mut c=vec![];int(1,1,&mut c);string(2,&key,&mut c);int(3,count,&mut c);response(&[],2,&c)};
        s.response(&confirm(2),&mut next).unwrap();
        assert!(s.response(&confirm(1),&mut next).is_err());
        assert!(s.pending.is_none());
        s.request(&offer,&mut next).unwrap();
        s.pending.as_mut().unwrap().started-=REASSEMBLY_TIMEOUT;
        let ask=s.expire(&mut next).unwrap();
        assert_eq!(ask_of(&[(21,ask)]).unwrap().2,MAC_TEXT);
        assert!(s.expire(&mut next).is_none());
    }
    #[test]
    fn accepts_one_based_wire_blocks_without_breaking_zero_based_provider(){
        let mut source=State::default();let mut target=State::default();let mut id=10;let mut next=||{id+=1;id};
        let offer=source.offer(1,"中文🙂".into()).unwrap();
        let offered=target.request(&offer,&mut next).unwrap();
        let sent=source.request(&offered.messages[1].1,&mut next).unwrap();
        let mut no_next=||100;
        assert!(target.response(&sent.messages[0].1,&mut no_next).unwrap().text.is_none());
        let clip=bytes(&sent.messages[1].1,9).unwrap().unwrap();
        let original=bytes(clip,3).unwrap().unwrap();
        let mut block=Vec::new();string(1,text_field(original,1).unwrap(),&mut block);int(2,1,&mut block);nested(3,bytes(original,3).unwrap().unwrap(),&mut block);
        assert_eq!(target.request(&request(99,3,&block),&mut next).unwrap().text,Some("中文🙂".into()));
    }
}
