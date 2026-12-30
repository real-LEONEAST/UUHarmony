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
pub enum FormatKind {WindowsText,MacText,Html,Rtf,Png,Jpeg,Tiff,Dib,Files,WindowsUris,Hdrop,Descriptor,Contents}
impl FormatKind {
    fn label(self)->&'static str{
        match self {
            Self::MacText|Self::WindowsText=>"text",Self::Html=>"html",Self::Rtf=>"rtf",
            Self::Png=>"png",Self::Jpeg=>"jpeg",Self::Tiff=>"tiff",Self::Dib=>"dib",
            Self::Files|Self::WindowsUris=>"uri",Self::Hdrop=>"hdrop",
            Self::Descriptor=>"fgd_w",Self::Contents=>"file_contents",
        }
    }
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
    fn is_file(self)->bool{matches!(self,Self::Files|Self::WindowsUris|Self::Hdrop|Self::Descriptor|Self::Contents)}
    fn is_image(self)->bool{matches!(self,Self::Png|Self::Jpeg|Self::Tiff|Self::Dib)}
    fn rank(self)->u8{match self{
        Self::Files|Self::WindowsUris|Self::Hdrop|Self::Descriptor|Self::Contents=>0,Self::Dib=>5,Self::Html=>1,Self::Png=>2,Self::Jpeg=>3,Self::Tiff=>4,
        Self::WindowsText=>5,Self::MacText=>6,Self::Rtf=>7,
    }}
    fn name(self)->&'static str{match self{
        Self::WindowsText=>"CF_UNICODETEXT",Self::MacText=>MAC_TEXT,
        Self::Files=>"public.file-url",Self::WindowsUris|Self::Hdrop|Self::Descriptor|Self::Contents|Self::Dib=>"",
        Self::Html=>"public.html",Self::Rtf=>"public.rtf",Self::Png=>"public.png",
        Self::Jpeg=>"public.jpeg",Self::Tiff=>"public.tiff",
    }}
}
#[derive(Clone,PartialEq,Eq,Debug)]
pub enum RichContent {
    Files(Vec<String>),
    Virtual(VirtualFile),
    Text(String),
    Html(String),
    Rtf(Vec<u8>),
    Png(Vec<u8>),
    Jpeg(Vec<u8>),
    Tiff(Vec<u8>),
    Bmp(Vec<u8>),
}
impl RichContent {
    pub fn is_image(&self)->bool{matches!(self,Self::Png(_)|Self::Jpeg(_)|Self::Tiff(_)|Self::Bmp(_))}
    pub fn bytes_len(&self)->usize{match self{
        Self::Virtual(file)=>file.size,
        Self::Files(paths)=>paths.iter().map(String::len).sum(),
        Self::Text(v)|Self::Html(v)=>v.len(),
        Self::Rtf(v)|Self::Png(v)|Self::Jpeg(v)|Self::Tiff(v)|Self::Bmp(v)=>v.len(),
    }}
    pub fn format(&self)->&'static str{match self{
        Self::Files(_)=>"files",
        Self::Virtual(file)=>if file.bytes.is_some(){"file_contents"}else{"fgd_w"},
        Self::Text(_)=>"text",Self::Html(_)=>"html",Self::Rtf(_)=>"rtf",
        Self::Png(_)=>"png",Self::Jpeg(_)=>"jpeg",Self::Tiff(_)=>"tiff",Self::Bmp(_)=>"bmp",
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
            FormatKind::Files|FormatKind::WindowsUris|FormatKind::Hdrop|FormatKind::Descriptor|FormatKind::Contents|FormatKind::Dib=>None, // Never serve a local URI or fabricate an outbound format id.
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
#[derive(Clone,PartialEq,Eq)]
struct FormatEntry {id:u64,name:String,kind:FormatKind}
// FILEGROUPDESCRIPTORW is a DWORD count followed by packed, fixed-size
// FILEDESCRIPTORW records (shlobj_core.h). These are leaf names, never paths.
// The only content request we can express without inventing a file index is
// a single, confirmed, size-bounded file using the original registration.
#[derive(Clone,PartialEq,Eq)]
pub struct VirtualFile {
    contents:FormatEntry,
    pub(crate) leaf:String,
    pub(crate) size:usize,
    pub(crate) consent:u64,
    pub(crate) bytes:Option<Vec<u8>>,
}
impl std::fmt::Debug for VirtualFile {
    fn fmt(&self,f:&mut std::fmt::Formatter<'_>)->std::fmt::Result{f.write_str("VirtualFile(redacted)")}
}
fn virtual_kind(name:&str)->Option<FormatKind>{
    if name.eq_ignore_ascii_case("FileGroupDescriptorW"){Some(FormatKind::Descriptor)}
    else if name.eq_ignore_ascii_case("FileContents"){Some(FormatKind::Contents)}
    else{None}
}
fn parse_descriptor(data:&[u8],contents:FormatEntry)->Result<VirtualFile,&'static str>{
    use crate::mac_desktop_files::{MAX_FILES,MAX_BYTES};
    const RECORD:usize=592;
    const INVALID:&str="descriptor_invalid";
    if data.len()<4{return Err(INVALID);}
    let word=|buf:&[u8],n:usize|u32::from_le_bytes(buf[n..n+4].try_into().unwrap());
    let count=word(data,0) as usize;
    if !(1..=MAX_FILES).contains(&count)||data.len()!=4+count*RECORD{return Err(INVALID);}
    let mut total=0u64;
    let mut leaves:Vec<String>=Vec::new();
    for record in data[4..].chunks_exact(RECORD){
        let flags=word(record,0);
        // Require FD_FILESIZE, reject unknown flags, FD_LINKUI, directories,
        // devices and reparse points. Only interpret attributes when supplied.
        if flags&0x40==0||flags&!0x8000_407f!=0||
           (flags&4!=0&&word(record,36)&(0x10|0x40|0x400)!=0){return Err(INVALID);}
        let size=(u64::from(word(record,64))<<32)|u64::from(word(record,68));
        if size>MAX_BYTES-total{return Err("file_size_limit");}
        total+=size;
        let words:Vec<_>=record[72..].chunks_exact(2).map(|w|u16::from_le_bytes([w[0],w[1]])).collect();
        let end=words.iter().position(|&w|w==0).ok_or(INVALID)?;
        let leaf=String::from_utf16(&words[..end]).map_err(|_|INVALID)?;
        let stem=leaf.split('.').next().unwrap_or_default().trim_end().to_ascii_uppercase();
        if crate::file_protocol::name(&leaf).is_err()||leaf.starts_with(".uu-partial-")||
           leaf.chars().any(|c|matches!(c,'%'|'\u{202a}'..='\u{202e}'|'\u{2066}'..='\u{2069}'))||
           matches!(stem.as_str(),"CONIN$"|"CONOUT$")||(!stem.is_empty()&&crate::file_protocol::name(&stem).is_err())||
           ["COM","LPT"].iter().any(|p|matches!(stem.strip_prefix(p),Some("¹"|"²"|"³")))||
           leaves.iter().any(|n|n.to_lowercase()==leaf.to_lowercase()){return Err(INVALID);}
        leaves.push(leaf);
    }
    if count!=1{return Err("index_unverified");}
    if total>MAX_CLIPBOARD_BYTES as u64{return Err("contents_limit");}
    Ok(VirtualFile{contents,leaf:leaves.remove(0),size:total as usize,consent:0,bytes:None})
}

struct Pending {
    contents:Option<FormatEntry>,
    confirmed:Option<VirtualFile>,
    key:String,
    kind:FormatKind,
    count:Option<usize>,
    blocks:BTreeMap<usize,Vec<u8>>,
    started:Instant,
    candidates:Vec<FormatEntry>,
}
// Windows standard clipboard IDs (WinUser.h). The official Windows peer's
// predefined_13 spelling is documented by uu-remote-linux issue #151. Only
// bind this spelling to the *same* advertised standard ID, never a dynamic ID.
fn standard_name(id:u64)->Option<&'static str>{
    Some(match id {
        1=>"cf_text", 2=>"cf_bitmap", 3=>"cf_metafilepict", 4=>"cf_sylk", 5=>"cf_dif",
        6=>"cf_tiff", 7=>"cf_oemtext", 8=>"cf_dib", 9=>"cf_palette", 10=>"cf_pendata",
        11=>"cf_riff", 12=>"cf_wave", 13=>"cf_unicodetext", 14=>"cf_enhmetafile",
        15=>"cf_hdrop", 16=>"cf_locale", 17=>"cf_dibv5", _=>return None,
    })
}
fn predefined_id(name:&str)->Option<u64>{
    const PREFIX:&str="predefined_";
    if !name.get(..PREFIX.len())?.eq_ignore_ascii_case(PREFIX){return None;}
    let digits=&name[PREFIX.len()..];
    if digits.starts_with('0')||digits.len()>20||!digits.bytes().all(|b|b.is_ascii_digit()){return None;}
    digits.parse().ok()
}
fn standard_alias(id:u64,name:&str)->bool{
    standard_name(id).is_some_and(|cf|name.is_empty()||cf.eq_ignore_ascii_case(name)||predefined_id(name)==Some(id))
}
// Only a numeric format ID and fixed categories may cross the diagnostic
// boundary. Names, keys, paths, hashes and payload bytes never enter it.
#[derive(serde::Serialize)]
pub(crate) struct FormatDiagnostic {
    fmt_id:u64,
    field2:&'static str,
    field3:&'static str,
    is_predefined_match:bool,
}
impl std::fmt::Display for FormatDiagnostic {
    fn fmt(&self,f:&mut std::fmt::Formatter<'_>)->std::fmt::Result{
        write!(f,"fmt_id={} field2={} field3={} is_predefined_match={}",
               self.fmt_id,self.field2,self.field3,self.is_predefined_match)
    }
}
fn field_label(id:u64,name:Option<&str>)->&'static str{
    let Some(name)=name else{return "absent";};
    if name.is_empty(){return "empty";}
    if name.len()>128{return "other";}
    if predefined_id(name).is_some(){return "predefined";}
    if let Some(kind)=virtual_kind(name){return kind.label();}
    if let Some(label)=(1..=17).filter_map(standard_name).find(|cf|cf.eq_ignore_ascii_case(name)){
        return label;
    }
    FormatKind::of(id,name).map_or("other",FormatKind::label)
}
// Session-local status for the most recent case 9 advertisement.
#[derive(Default,serde::Serialize)]
pub(crate) struct OfferDiagnostic {
    pub(crate) formats:Vec<FormatDiagnostic>,
    pub(crate) format_count:u64,
    pub(crate) unknown_count:u64,
    pub(crate) kind:&'static str,
    pub(crate) skip_reason:&'static str,
    pub(crate) chunk:&'static str,
    pub(crate) received:usize,
    pub(crate) expected:usize,
}
impl OfferDiagnostic {
    fn request(&mut self,kind:FormatKind){
        self.kind=kind.label();
        self.skip_reason="none";
        self.chunk="waiting";
        self.received=0;
        self.expected=0;
    }
    fn fail(&mut self,reason:&'static str){
        self.chunk="fail";
        self.skip_reason=reason;
        trace("chunk_fail",self.kind,reason,self.received as u64);
    }
}
#[derive(Default)]
pub struct State {pub(crate) diagnostic:OfferDiagnostic,images_disabled:bool, local:Option<Payload>, pending:Option<Pending>, fallback:Option<FormatEntry> }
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
// A packed Windows DIB has no BITMAPFILEHEADER. Only accept bounded
// uncompressed RGB pixels or standard BGR masks, without palettes/profiles.
fn dib_bitmap(data:&[u8])->Option<Vec<u8>> {
    if data.len()<40 || data.len()+14>MAX_CLIPBOARD_BYTES {return None;}
    let word=|i:usize|u32::from_le_bytes(data[i..i+4].try_into().unwrap());
    let header=word(0) as usize;
    let (width,height)=(word(4),(word(8) as i32).unsigned_abs());
    let bits=u16::from_le_bytes([data[14],data[15]]);
    if !matches!(header,40|108|124)||data.len()<header||data[12..14]!=[1,0]||
        !matches!(bits,24|32)||!(1..=8192).contains(&width)||!(1..=8192).contains(&height)||
        width*height>8*1024*1024||word(32)!=0||(header==124&&(word(112)!=0||word(116)!=0)){return None;}
    let offset=match word(16) {
        0=>header,
        3 if bits==32&&data.len()>=52&&word(40)==0xff0000&&word(44)==0xff00&&word(48)==0xff=>header.max(52),
        _=>return None,
    };
    let pixels=(width*u32::from(bits)).div_ceil(32)*4*height;
    if data.len()!=offset+pixels as usize || (word(20)!=0&&word(20)!=pixels){return None;}
    let mut bmp=b"BM".to_vec();
    bmp.extend_from_slice(&((data.len()+14) as u32).to_le_bytes());
    bmp.extend_from_slice(&[0;4]);
    bmp.extend_from_slice(&((offset+14) as u32).to_le_bytes());
    bmp.extend_from_slice(data);
    Some(bmp)
}

fn decode_content(kind:FormatKind,data:&[u8])->Result<RichContent,&'static str>{
    if data.len()>MAX_CLIPBOARD_BYTES{return Err("clipboard transfer exceeds limit");}
    match kind{
        FormatKind::WindowsText=>Ok(RichContent::Text(decode_windows(data)?)),
        FormatKind::MacText=>Ok(RichContent::Text(decode_mac_text(data)?)),
        FormatKind::Files=>crate::mac_desktop_files::parse_list(data).map(RichContent::Files),
        FormatKind::WindowsUris|FormatKind::Hdrop=>crate::mac_desktop_files::windows_list(data,kind==FormatKind::Hdrop).map(RichContent::Files),
        FormatKind::Descriptor|FormatKind::Contents=>Err("missing_virtual_context"),
        FormatKind::Dib=>dib_bitmap(data).map(RichContent::Bmp).ok_or("invalid clipboard bitmap"),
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
use crate::clipboard::trace;
fn parse_formats(list:&[u8],mac:bool,diag:&mut OfferDiagnostic)->Result<Vec<FormatEntry>,&'static str>{
    // Truncating the list before seeing the file UTI could select its path
    // text instead. Reject ambiguous advertisements as a whole.
    let fields=crate::protocol::decode_wire_limited(list,32)
        .map_err(|_|"invalid clipboard format list")?;
    let mut entries=Vec::new();
    // Inspect the entire advertisement before filtering unsupported formats.
    // An unknown Office/vector type must not leave its bitmap preview as the
    // only candidate (including on refusal, timeout or failed decoding).
    let count=fields.iter().filter(|f|f.number==1).count() as u64;
    diag.format_count=count;
    let mut unknown=0;
    let mut image=false;
    let mut other=false;
    let mut ambiguous=false;
    for field in fields{
        if field.number!=1{continue;}
        let WireValue::Bytes(format)=field.value else{other=true;continue;};
        let id=number(format,1)?;
        let field_name=|n|bytes(format,n)?.map(|v|std::str::from_utf8(v)
            .map_err(|_|"invalid clipboard string")).transpose();
        let first=field_name(2)?;
        let second=field_name(3)?;
        let (a,b)=(first.unwrap_or_default(),second.unwrap_or_default());
        diag.formats.push(FormatDiagnostic{
            fmt_id:id,field2:field_label(id,first),field3:field_label(id,second),
            is_predefined_match:standard_name(id).is_some()&&
                (predefined_id(a)==Some(id)||predefined_id(b)==Some(id)),
        });
        let name=if a.is_empty(){b}else{a};
        let kind=if mac {FormatKind::of(id,name)}
        else if standard_alias(id,a)&&standard_alias(id,b){
            match id {
                // Bitmap and palette are handles. Neither is a transferable
                // image. They can accompany a real packed bitmap or PNG.
                2=>{image=true;continue;},
                9=>continue,
                8|17=>Some(FormatKind::Dib),
                15=>Some(FormatKind::Hdrop),
                6=>Some(FormatKind::Tiff),
                UNICODE_TEXT=>Some(FormatKind::WindowsText),
                // No code page, vector or application-specific conversions.
                _=>None,
            }
        }else{
            if !a.is_empty()&&!b.is_empty()&&!a.eq_ignore_ascii_case(b){
                // Reject the whole advertisement, after collecting the other
                // entries' fixed diagnostic categories.
                ambiguous=true;
                continue;
            }
            match virtual_kind(name).or_else(||FormatKind::of(id,name)) {
                Some(FormatKind::Files)=>Some(FormatKind::WindowsUris),
                kind=>kind,
            }
        };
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
        if kind.is_none(){unknown+=1;}
        if name.len()>128{continue;}
        if let Some(kind)=kind{entries.push(FormatEntry{id,name:name.to_owned(),kind});}
        if entries.len()>=32{break;}
    }
    if ambiguous{return Err("ambiguous clipboard format");}
    diag.unknown_count=unknown;
    diag.kind=if image{"image"}else{"formats"};
    diag.skip_reason=if image&&other{"composite"}else{"no_candidate"};
    trace("format_count",if image{"image"}else{"formats"},if image&&other{"composite"}else{"none"},count);
    if unknown>0{trace("unknown_count","formats","unsupported",unknown);}
    if image&&other{
        // Files retain their separate explicit confirmation path. Never use
        // an object's plain-text or HTML preview to replace the original either.
        entries.retain(|e|e.kind.is_file());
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
    let name=if entry.name.is_empty()&&!entry.kind.is_image()&&!entry.kind.is_file(){entry.kind.name().to_owned()}else{entry.name.clone()};
    let mut ask=Vec::new();int(1,entry.id,&mut ask);string(2,&key,&mut ask);if !name.is_empty(){string(3,&name,&mut ask);}
    let pending=Pending{key,contents:None,confirmed:None,kind:entry.kind,count:None,blocks:BTreeMap::new(),started:Instant::now(),candidates:Vec::new()};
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
                self.diagnostic.request(entry.kind);
                let (ask,mut replacement)=ask_message(next,&entry);
                replacement.candidates=rest;
                self.pending=Some(replacement);
                out.messages.push((21,ask));
            }
        }
    }
    pub fn request_contents(&mut self,mut file:VirtualFile,version:u64,next:&mut impl FnMut()->u64)->Vec<u8>{
        let (ask,mut pending)=ask_message(next,&file.contents);
        file.consent=version;
        pending.confirmed=Some(file);
        self.pending=Some(pending);
        self.diagnostic.request(FormatKind::Contents);
        trace("ask_data","file_contents","none",0);
        ask
    }
    pub fn clear_incoming(&mut self){
        if self.pending.is_some()&&self.diagnostic.chunk!="fail"{self.diagnostic.fail("cancelled");}
        self.pending=None;self.fallback=None;
    }
    pub fn set_image_sync(&mut self,enabled:bool){
        self.images_disabled=!enabled;
        if !enabled{self.clear_image_request();}
    }
    pub fn clear_image_request(&mut self){
        if self.pending.as_ref().is_some_and(|p|p.kind.is_image()){self.clear_incoming();}
    }
    pub fn clear_file_request(&mut self){
        if self.pending.as_ref().is_some_and(|p|p.kind.is_file()){self.clear_incoming();}
    }
    pub fn requesting_contents(&self)->bool{self.pending.as_ref().is_some_and(|p|p.kind==FormatKind::Contents)}
    pub fn receiving(&self)->bool{self.pending.is_some()}
    pub fn has_fallback(&self)->bool{self.fallback.is_some()}
    pub fn fallback(&mut self,next:&mut impl FnMut()->u64)->Option<Vec<u8>>{
        let plain=self.fallback.take()?;
        self.diagnostic.request(plain.kind);
        let (ask,pending)=ask_message(next,&plain);
        self.pending=Some(pending);
        Some(ask)
    }
    pub fn expire(&mut self,next:&mut impl FnMut()->u64)->Option<Vec<u8>>{
        if !self.pending.as_ref().is_some_and(|p|p.started.elapsed()>=REASSEMBLY_TIMEOUT){return None;}
        self.diagnostic.fail("timeout");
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
            self.diagnostic=OfferDiagnostic{skip_reason:"invalid",..Default::default()};
            let parsed=parse_formats(list,mac,&mut self.diagnostic);
            crate::clipboard::trace_formats(&self.diagnostic.formats);
            let mut entries=parsed?;
            // FileContents must never become a candidate or a fallback on its own.
            // Descriptors and contents need distinct, unambiguous registered IDs.
            let mut contents=None;
            if !mac&&entries.iter().any(|e|matches!(e.kind,FormatKind::Descriptor|FormatKind::Contents)){
                let descriptors:Vec<_>=entries.iter().filter(|e|e.kind==FormatKind::Descriptor).collect();
                let streams:Vec<_>=entries.iter().filter(|e|e.kind==FormatKind::Contents).collect();
                let unique=|id| (0xc000..=0xffff).contains(&id)&&
                    self.diagnostic.formats.iter().filter(|f|f.fmt_id==id).count()==1;
                if let ([desc],[stream])=(descriptors.as_slice(),streams.as_slice()){
                    if unique(desc.id)&&unique(stream.id){
                        contents=Some((*stream).clone());
                    }
                }
                if contents.is_some(){entries.retain(|e|e.kind==FormatKind::Descriptor);}
                else{
                    self.diagnostic.kind="fgd_w";
                    self.diagnostic.skip_reason="pair_invalid";
                    entries.retain(|e|matches!(e.kind,FormatKind::Hdrop|FormatKind::WindowsUris));
                }
            }
            if let Some(image)=entries.iter().find(|e|e.kind.is_image()){
                if self.images_disabled||(!mac&&!allow_files){
                    self.diagnostic.kind=image.kind.label();
                    self.diagnostic.skip_reason=if self.images_disabled{"images_off"}else{"scope"};
                }
            }
            if self.images_disabled{entries.retain(|e|!e.kind.is_image());}
            if !mac {entries.retain(|e|matches!(e.kind,FormatKind::WindowsText|FormatKind::MacText)||e.kind.is_file()||(allow_files&&e.kind.is_image()));}
            // A file offer must never fall back to syncing paths as ordinary text.
            if entries.iter().any(|e|e.kind.is_file()){
                if !allow_files{self.diagnostic.kind="files";self.diagnostic.skip_reason="scope";}
                entries.retain(|e|allow_files&&e.kind.is_file());
            }
            self.fallback=None;
            let (chosen,candidates)=choose_candidates(&entries);
            self.pending=None;
            if let Some(entry)=chosen{
                self.diagnostic.request(entry.kind);
                trace("ask_data",entry.kind.label(),"none",0);
                let (ask,mut pending)=ask_message(next,&entry);
                pending.contents=contents;
                pending.candidates=candidates;
                self.pending=Some(pending);
                out.messages.push((21,ask));
            }else{trace("skip",self.diagnostic.kind,self.diagnostic.skip_reason,0);}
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
            if key!=pending.key{trace("chunk_fail","block","stale",0);return Ok(out);} // late block from a superseded format
            if index>MAX_BLOCKS||data.len()>BLOCK_BYTES{
                self.diagnostic.fail("block_limit");
                self.switch_to_next(&mut out,next);
                if self.pending.is_none(){return Err("clipboard block exceeds limit");}
                return Ok(out);
            }
            if let Some(existing)=pending.blocks.get(&index){
                if existing!=data{self.diagnostic.fail("conflict");self.pending=None;return Err("conflicting clipboard block");}
            }else if pending.blocks.values().map(Vec::len).sum::<usize>()+data.len()>
              pending.confirmed.as_ref().map_or(if pending.kind.is_file(){crate::mac_desktop_files::MAX_LIST_BYTES}else{MAX_CLIPBOARD_BYTES},|file|file.size){
                self.diagnostic.fail("transfer_limit");
                self.switch_to_next(&mut out,next);
                if self.pending.is_none(){return Err("clipboard transfer exceeds limit");}
                return Ok(out);
            }else{
                pending.blocks.insert(index,data.to_vec());
                self.diagnostic.received=pending.blocks.len();
                self.diagnostic.chunk="receiving";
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
        if status!=1{self.diagnostic.fail("refused");self.switch_to_next(&mut out,next);return Ok(out);}
        let count=usize::try_from(number(confirm,3)?).map_err(|_|"invalid clipboard block count")?;
        if count==0||count>MAX_BLOCKS{self.diagnostic.fail("count_limit");self.switch_to_next(&mut out,next);return Ok(out);}
        if pending.count.is_some_and(|previous|previous!=count){
            self.diagnostic.fail("conflict");
            self.pending=None;
            return Err("conflicting clipboard block count");
        }
        trace("data_confirm",pending.kind.label(),"none",count as u64);
        self.diagnostic.expected=count;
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
            self.diagnostic.fail("range");
            self.pending=None;
            return Err("invalid clipboard block range");
        }
        let Some(count)=pending.count else{return Ok(());};
        let first=if (0..count).all(|i|pending.blocks.contains_key(&i)){0}
            else if (1..=count).all(|i|pending.blocks.contains_key(&i)){1}
            else{return Ok(());};
        let data:Vec<u8>=(first..first+count).flat_map(|i|pending.blocks[&i].iter().copied()).collect();
        let kind=pending.kind;
        let decoded=match kind{
            FormatKind::Descriptor=>parse_descriptor(&data,pending.contents.clone().ok_or("missing_contents")?).map(RichContent::Virtual),
            FormatKind::Contents=>{
                let mut file=pending.confirmed.clone().ok_or("missing_consent")?;
                if data.len()!=file.size{Err("contents_size")}else{
                    file.bytes=Some(data);
                    Ok(RichContent::Virtual(file))
                }
            }
            _=>decode_content(kind,&data),
        };
        match decoded{
            Ok(content)=>{
                self.diagnostic.chunk="ok";
                trace("chunk_ok",kind.label(),"none",count as u64);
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
                self.diagnostic.fail(match reason{
                    "descriptor_invalid"|"file_size_limit"|"index_unverified"|"contents_limit"|"contents_size"=>reason,
                    _=>"decode",
                });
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
    #[test]
    fn clipboard_trace_uses_fixed_labels_and_counts_only(){
        use crate::clipboard::{Clipboard,CLIP_LOG};
        let mut c=Clipboard::default();
        let secret="private-marker://dummy/file";
        let text=crate::wire::envelope(1,21,&crate::clipboard_protocol::text_request(2,secret));
        let offer=|formats:&[(u64,&str)]|crate::wire::envelope(3,21,&mac_offer(formats));
        c.receive(&text);
        c.command(&serde_json::json!({"action":"listen","persistent":true})).unwrap();
        c.receive(&text);
        c.receive(&offer(&[(49157,"PNG"),(49158,secret)]));
        c.receive(&offer(&[(15,"")]));
        c.allow_file_offers(true);
        c.receive(&offer(&[(15,"")]));
        c.receive(&offer(&[(49157,"PNG")]));
        let log=CLIP_LOG.with(|lines|lines.borrow().join("\n"));
        for stage in ["case10_recv kind=text skip_reason=not_listening","case10_recv kind=text skip_reason=none count=2",
                     "case9_recv","format_count kind=image skip_reason=composite count=2","unknown_count",
                     "skip kind=files skip_reason=scope","ask_data kind=hdrop","ask_data kind=png"] {
            assert!(log.contains(stage),"missing {stage}");
        }
        assert!(!log.contains("private-marker")&&!log.contains("dummy")&&!log.contains("PNG"));
        assert!(log.contains("fmt_id=49157 field2=png field3=absent is_predefined_match=false"));
        assert!(log.contains("fmt_id=49158 field2=other field3=absent is_predefined_match=false"));
    }
    #[test]
    fn panel_diagnostics_track_latest_offer_and_blocks_independent_of_log_limit(){
        use crate::clipboard::Clipboard;
        let mut c=Clipboard::default();
        let offer=|entries:&[(u64,&str)]|crate::wire::envelope(1,21,&mac_offer(entries));
        let hidden="private-marker://dummy/file";
        c.receive(&offer(&[(48150,hidden)]));
        assert_eq!(c.snapshot()["lastCase9"]["skip_reason"],"not_listening");
        c.command(&serde_json::json!({"action":"listen","persistent":true})).unwrap();
        c.allow_file_offers(true);
        for _ in 0..5{c.receive(&offer(&[(49157,"PNG"),(49158,hidden)]));}
        let s=c.snapshot();
        assert_eq!(s["case9Count"],6);
        assert_eq!(s["lastCase9"]["format_count"],2);
        assert_eq!(s["lastCase9"]["unknown_count"],1);
        assert_eq!(s["lastCase9"]["skip_reason"],"composite");
        assert!(!s.to_string().contains(hidden));
        c.receive(&offer(&[(15,"CF_HDROP")]));
        assert_eq!(c.snapshot()["lastCase9"]["kind"],"hdrop");
        let s=c.snapshot();
        assert_eq!(s["lastCase9"]["chunk"],"waiting");
        assert_eq!(s["lastCase9"]["skip_reason"],"none");
        c.receive(&crate::wire::envelope(2,21,&crate::clipboard_protocol::text_request(3,hidden)));
        assert_eq!(c.snapshot()["case10Count"],1);
        assert_eq!(c.snapshot()["lastCase9"]["skip_reason"],"cancelled");
        c.disable();
        assert_eq!(c.snapshot()["case9Count"],0);
        assert_eq!(c.snapshot()["lastCase9"]["format_count"],0);

        let mut viewer=State::default();
        let mut host=State::default();
        let mut png=PNG_HEADER.to_vec();png.resize(BLOCK_BYTES+1,0);
        host.set_local(Payload::default().with_png(png));
        let mut seq=1;let mut next=||{seq+=1;seq};
        let ask=viewer.request_for_target(&mac_offer(&[(49157,"PNG")]),&mut next,false,true).unwrap();
        let sent=host.request(&ask.messages[1].1,&mut next).unwrap();
        viewer.response(&sent.messages[0].1,&mut next).unwrap();
        assert_eq!(viewer.diagnostic.expected,2);
        viewer.request(&sent.messages[1].1,&mut next).unwrap();
        assert_eq!((viewer.diagnostic.chunk,viewer.diagnostic.received),("receiving",1));
        viewer.request(&sent.messages[2].1,&mut next).unwrap();
        assert_eq!((viewer.diagnostic.kind,viewer.diagnostic.chunk,viewer.diagnostic.received),("png","ok",2));
        host.set_local(Payload::default());
        let ask=viewer.request_for_target(&mac_offer(&[(49157,"PNG")]),&mut next,false,true).unwrap();
        let sent=host.request(&ask.messages[1].1,&mut next).unwrap();
        viewer.response(&sent.messages[0].1,&mut next).unwrap();
        assert_eq!((viewer.diagnostic.chunk,viewer.diagnostic.skip_reason),("fail","refused"));
        assert_eq!(viewer.diagnostic.received,0);
    }
    fn descriptor(name:&str,size:u64)->Vec<u8>{
        let mut buf=vec![0;4+592];buf[0]=1;
        let f=&mut buf[4..];
        f[0]=0x44;f[36]=0x20;
        f[64..68].copy_from_slice(&((size>>32) as u32).to_le_bytes());
        f[68..72].copy_from_slice(&(size as u32).to_le_bytes());
        for (slot,u) in f[72..].chunks_exact_mut(2).zip(name.encode_utf16()){slot.copy_from_slice(&u.to_le_bytes());}
        buf
    }
    #[test]
    fn windows_virtual_descriptors_reject_unsafe_or_unbound_items(){
        let parse=|data:&[u8]|parse_descriptor(data,FormatEntry{id:50000,name:"FileContents".into(),kind:FormatKind::Contents});
        let valid=descriptor("测试.bin",257);
        assert_eq!(parse(&valid).unwrap().size,257);
        for n in [0,1,3,4,591,595]{assert!(parse(&valid[..n]).is_err());}
        for n in [0u32,2,9,u32::MAX]{
            let mut d=valid.clone();d[..4].copy_from_slice(&n.to_le_bytes());assert!(parse(&d).is_err());
        }
        let mut d=valid.clone();d.push(0);assert!(parse(&d).is_err());
        let mut d=valid.clone();d[0]=2;d.extend_from_slice(&descriptor("b",123)[4..]);
        assert_eq!(parse(&d).unwrap_err(),"index_unverified");
        for (offset,value) in [(4,0),(5,1),(5,128),(40,16),(41,4)]{
            let mut d=valid.clone();d[offset]=value;assert!(parse(&d).is_err());
        }
        let mut d=valid.clone();d[76..].fill(1);assert!(parse(&d).is_err());
        let mut d=valid.clone();d[76..78].copy_from_slice(&0xd800u16.to_le_bytes());assert!(parse(&d).is_err());
        for bad in ["","..","../a","a/b",r"..\a",r"C:\a","a:b","a\u{0001}","a\u{202e}","nul.txt","CONIN$","a%2fb","a.","a ",".uu-partial-x"]{
            assert!(parse(&descriptor(bad,3)).is_err());
        }
        assert_eq!(parse(&descriptor("a",1<<32)).unwrap_err(),"file_size_limit");
        assert_eq!(parse(&descriptor("a",MAX_CLIPBOARD_BYTES as u64+1)).unwrap_err(),"contents_limit");
    }
    #[test]
    fn windows_virtual_requires_pair_and_owner_preserves_office_and_mac(){
        let mut s=State::default();
        let a=(50222,"FileGroupDescriptorW");let b=(50777,"FileContents");
        for formats in [vec![a],vec![b],vec![a,b,b],vec![a,(50222,b.1)],vec![a,(13,b.1)],
                        vec![a,(50777,"FileContentsX")],vec![a,b,(50222,"PNG")]]{
            let r=s.request_for_target(&mac_offer(&formats),&mut||1,false,true).unwrap();
            assert!(ask_of(&r.messages).is_none());
        }
        for (mac,allowed) in [(true,true),(false,false)]{
            let r=s.request_for_target(&mac_offer(&[a,b]),&mut||2,mac,allowed).unwrap();
            assert!(ask_of(&r.messages).is_none());
        }
        let office=(52001,"PowerPoint 12.0 Internal Shapes");
        let png=(52002,"PNG");
        let r=s.request_for_target(&mac_offer(&[a,b,office,png]),&mut||3,false,true).unwrap();
        assert_eq!(ask_of(&r.messages).unwrap().0,a.0);
        let r=s.request_for_target(&mac_offer(&[a,office,png]),&mut||4,false,true).unwrap();
        assert!(ask_of(&r.messages).is_none());
    }
    fn send_payload(c:&mut crate::clipboard::Clipboard,key:&str,data:&[u8]){
        let mut confirm=Vec::new();int(1,1,&mut confirm);string(2,key,&mut confirm);
        int(3,data.chunks(BLOCK_BYTES).len() as u64,&mut confirm);
        c.receive(&crate::wire::envelope(1,22,&response(&[8,1],2,&confirm)));
        for (i,part) in data.chunks(BLOCK_BYTES).enumerate(){
            let mut b=Vec::new();string(1,key,&mut b);int(2,i as u64,&mut b);nested(3,part,&mut b);
            c.receive(&crate::wire::envelope(2,21,&request(2,3,&b)));
        }
    }
    #[test]
    fn windows_virtual_dynamic_offer_confirmation_and_exact_size(){
        use crate::clipboard::{Clipboard,CLIP_LOG};
        use serde_json::json;
        for (id,delta) in [(51333,0),(60222,1),(52000,-1),(51000,2)]{
            let mut c=Clipboard::default();
            c.command(&json!({"action":"listen","persistent":true})).unwrap();
            c.allow_file_offers(true);
            let offer=offer_fields(&[(id+1,"","fiLEContents"),(id,"fIlEgroupdescriptorW","")]);
            let replies=c.receive(&crate::wire::envelope(1,21,&offer));
            let rpc=bytes(&replies[1],21).unwrap().unwrap();
            let (asked,key,name)=ask_of(&[(21,rpc.to_vec())]).unwrap();
            assert_eq!((asked,name.as_str()),(id,"fIlEgroupdescriptorW"));
            let size=BLOCK_BYTES+19;
            send_payload(&mut c,&key,&descriptor("private-marker.bin",size as u64));
            let peek=c.command(&json!({"action":"peek"})).unwrap().0;
            assert_eq!(peek["format"],"fgd_w");
            assert!(!peek.to_string().contains("private-marker"));
            assert!(!c.snapshot()["receiving"].as_bool().unwrap());
            let version=peek["version"].as_u64().unwrap();
            let confirm=json!({"action":"confirm_virtual","version":version,"confirmed":true});
            assert!(c.command(&json!({"action":"confirm_virtual","version":version})).is_err());
            assert!(c.command(&json!({"action":"confirm_virtual","version":version+1,"confirmed":true})).is_err());
            let (_,messages)=c.command(&confirm).unwrap();
            assert!(c.command(&confirm).is_err());
            let rpc=bytes(&messages[0].1,21).unwrap().unwrap();
            let (asked,key,name)=ask_of(&[(21,rpc.to_vec())]).unwrap();
            assert_eq!((asked,name.as_str()),(id+1,"fiLEContents"));
            let body=bytes(bytes(rpc,9).unwrap().unwrap(),2).unwrap().unwrap();
            assert_eq!(decode_wire(body).unwrap().len(),3);
            if delta==2{c.allow_file_offers(false);}
            send_payload(&mut c,&key,&vec![1;(size as isize+delta) as usize]);
            let snap=c.snapshot();
            assert!(!snap.to_string().contains("private-marker"));
            if delta==0{
                assert_eq!(snap["incomingFormat"],"file_contents");
                assert!(c.command(&json!({"action":"peek"})).is_err());
                let data=c.command(&json!({"action":"peek","version":version})).unwrap().0;
                assert_eq!(data["textBytes"],size);
                assert_eq!(data["leaf"],"private-marker.bin");
                assert!(data["paths"].is_null());
                c.allow_file_offers(false);
                assert_eq!(c.snapshot()["incomingAvailable"],false);
            }else{assert_eq!(snap["incomingAvailable"],false);}
        }
        let log=CLIP_LOG.with(|l|l.borrow().join("\n"));
        assert!(log.contains("field2=fgd_w")&&log.contains("field3=file_contents"));
        assert!(!log.contains("private-marker")&&!log.contains("fiLEContents")&&!log.contains("fIlEgroupdescriptorW"));
    }
    fn offer_fields(entries:&[(u64,&str,&str)])->Vec<u8>{
        let mut list=Vec::new();
        for (id,a,b) in entries{
            let mut f=Vec::new();
            int(1,*id,&mut f);
            string(2,a,&mut f);
            string(3,b,&mut f);
            nested(1,&f,&mut list);
        }
        request(1,1,&list)
    }
    #[test]
    fn windows_standard_names_require_exact_ids_in_both_fields(){
        let mut s=State::default();
        for (id,kind) in [(6,"tiff"),(8,"dib"),(17,"dib"),(13,"text"),(15,"hdrop")] {
            let alias=format!("predefined_{id}");
            let cf=standard_name(id).unwrap();
            for (a,b) in [(alias.as_str(),""),("",alias.as_str()),(cf,&alias),(&alias,cf)]{
                let result=s.request_for_target(&offer_fields(&[(id,a,b)]),&mut||9,false,true).unwrap();
                let (asked,_,name)=ask_of(&result.messages).unwrap();
                assert_eq!((asked,name.as_str()),(id,if a.is_empty(){b}else{a}));
                assert_eq!(s.diagnostic.kind,kind);
                assert!(s.diagnostic.formats[0].is_predefined_match);
            }
        }
        for (id,name) in [(8,"predefined_17"),(17,"predefined_8"),(8,"predefined_08"),(15,"predefined_15x"),
            (8,"predefined_+8"),(13,"predefined_1"),(49154,"predefined_8"),(49154,"predefined_49154"),
            (2,"predefined_2"),(9,"cf_palette"),(1,"predefined_1"),(14,"predefined_14"),(8,"任意字符串")] {
            let r=s.request_for_target(&mac_offer(&[(id,name)]),&mut||10,false,true).unwrap();
            assert!(ask_of(&r.messages).is_none()&&!s.receiving());
        }
        for b in ["predefined_17","private-marker","CF_HDROP"]{
            let bad=offer_fields(&[(8,"predefined_8",b),(15,"","CF_HDROP")]);
            assert!(s.request_for_target(&bad,&mut||11,false,true).is_err());
            assert_eq!(s.diagnostic.formats.len(),2);
        }
        let a=mac_offer(&[(8,"predefined_8")]);
        assert!(ask_of(&s.request_for_target(&a,&mut||12,true,true).unwrap().messages).is_none());
        assert!(ask_of(&s.request_for_target(&a,&mut||12,false,false).unwrap().messages).is_none());
        s.set_image_sync(false);
        assert!(ask_of(&s.request_for_target(&a,&mut||12,false,true).unwrap().messages).is_none());
        assert_eq!(s.diagnostic.skip_reason,"images_off");
    }
    #[test]
    fn windows_predefined_preserves_composite_protection_and_file_scope(){
        let mut s=State::default();
        let mut entries=vec![(2,"predefined_2"),(9,"predefined_9"),(17,"predefined_17")];
        let r=s.request_for_target(&mac_offer(&entries),&mut||9,false,true).unwrap();
        assert_eq!(ask_of(&r.messages).unwrap().0,17);
        assert_eq!(s.diagnostic.unknown_count,0);
        for extra in [(14,"predefined_14"),(13,"predefined_13"),(3,"predefined_3"),
                      (49158,"PowerPoint 12.0 Internal Shapes"),(49159,"WPS Presentation"),
                      (49160,"HTML Format"),(49161,"Rich Text Format"),(49162,"private-marker"),(8,"predefined_9")]{
            entries.push(extra);
            let r=s.request_for_target(&mac_offer(&entries),&mut||10,false,true).unwrap();
            assert!(ask_of(&r.messages).is_none()&&!s.receiving());
            assert_eq!(s.diagnostic.skip_reason,"composite");
            entries.pop();
        }
        let files=mac_offer(&[(13,"predefined_13"),(15,"predefined_15")]);
        assert!(ask_of(&s.request_for_target(&files,&mut||11,false,false).unwrap().messages).is_none());
        assert_eq!(s.diagnostic.skip_reason,"scope");
        assert_eq!(ask_of(&s.request_for_target(&files,&mut||12,false,true).unwrap().messages).unwrap().0,15);
    }
    #[test]
    fn windows_predefined_dib_and_dropfiles_decode_using_the_advertised_id(){
        let mut s=State::default();
        let mut drop=vec![0;20];drop[0]=20;drop[16]=1;
        for u in "D:\\Docs\\sample\0\0".encode_utf16(){drop.extend(u.to_le_bytes());}
        let mut dib=vec![0;40+4*256*160];
        dib[0]=40;dib[5]=1;dib[8]=160;dib[12]=1;dib[14]=32;
        for (id,data) in [(8,dib),(15,drop)]{
            let name=format!("predefined_{id}");
            let offer=offer_fields(&[(id,"",&name)]);
            let r=s.request_for_target(&offer,&mut||1,false,true).unwrap();
            let (_,key,_)=ask_of(&r.messages).unwrap();
            let count=data.chunks(BLOCK_BYTES).len();
            let mut confirm=Vec::new();
            int(1,1,&mut confirm);string(2,&key,&mut confirm);int(3,count as u64,&mut confirm);
            s.response(&response(&[8,1],2,&confirm),&mut||2).unwrap();
            for (i,part) in data.chunks(BLOCK_BYTES).enumerate(){
                let mut block=Vec::new();string(1,&key,&mut block);int(2,i as u64,&mut block);nested(3,part,&mut block);
                let r=s.request_for_target(&request(3,3,&block),&mut||4,false,true).unwrap();
                if i+1<count{assert!(r.rich.is_none());continue;}
                match r.rich.unwrap(){
                    RichContent::Bmp(bmp) if id==8=>assert_eq!(&bmp[14..],&data),
                    RichContent::Files(items) if id==15=>assert_eq!(items,[r"D:\Docs\sample"]),
                    _=>panic!("unexpected format"),
                }
            }
            assert_eq!(s.diagnostic.chunk,"ok");
        }
    }
    #[test]
    fn clipboard_format_metadata_bounded_redacted_and_rate_limited_per_offer(){
        use crate::clipboard::{Clipboard,CLIP_LOG};
        let mut c=Clipboard::default();
        c.command(&serde_json::json!({"action":"listen","persistent":true})).unwrap();
        let secret="private-marker://dummy/file";
        let mut entries=vec![(8,"","predefined_8"),(13,"predefined_15","")];
        entries.extend((0..30).map(|n|(49160+n,secret,secret)));
        let offer=crate::wire::envelope(1,21,&offer_fields(&entries));
        for _ in 0..5{c.receive(&offer);}
        let s=c.snapshot();
        assert_eq!(s["case9Count"],5);
        let f=&s["lastCase9"]["formats"];
        assert_eq!(f.as_array().unwrap().len(),32);
        assert_eq!(f[0],serde_json::json!({"fmt_id":8,"field2":"empty","field3":"predefined","is_predefined_match":true}));
        assert_eq!(f[1]["is_predefined_match"],false);
        assert_eq!(f[31]["field2"],"other");
        assert_eq!(f[31]["field3"],"other");
        let log=CLIP_LOG.with(|lines|lines.borrow().join("\n"));
        assert_eq!(log.matches("stage=format_items").count(),2);
        assert_eq!(log.matches("fmt_id=").count(),64);
        assert!(log.contains("fmt_id=8 field2=empty field3=predefined is_predefined_match=true"));
        for forbidden in ["private-marker","dummy","predefined_8","predefined_15"]{
            assert!(!log.contains(forbidden)&&!s.to_string().contains(forbidden));
        }
        c.command(&serde_json::json!({"action":"disable"})).unwrap();
        assert_eq!(c.snapshot()["lastCase9"]["formats"],serde_json::json!([]));
    }
    #[test]
    fn windows_only_requests_pure_images_using_advertised_ids() {
        let mut state=State::default();
        let png=(49157,"PNG");
        for mixed in [(49158,"PowerPoint 12.0 Internal Shapes"),(49159,"WPS Presentation"),
                      (49160,"HTML Format"),(49161,"Rich Text Format"),(14,""),(13,"CF_UNICODETEXT"),(7,"unknown")] {
            for entries in [[png,mixed],[mixed,png]] {
                let out=state.request_for_target(&mac_offer(&entries),&mut||9,false,true).unwrap();
                assert!(ask_of(&out.messages).is_none()&&!state.receiving());
            }
        }
        let pure=mac_offer(&[(2,""),(8,""),(17,"CF_DIBV5"),png]);
        let out=state.request_for_target(&pure,&mut||10,false,true).unwrap();
        let (id,_,name)=ask_of(&out.messages).unwrap();
        assert_eq!((id,name.as_str()),png);
        state.set_image_sync(false);
        assert!(!state.receiving());
        assert!(ask_of(&state.request_for_target(&pure,&mut||11,false,true).unwrap().messages).is_none());
        let text=mac_offer(&[(13,"")]);
        assert_eq!(ask_of(&state.request_for_target(&text,&mut||12,false,true).unwrap().messages).unwrap().0,13);
        state.set_image_sync(true);
        assert!(ask_of(&state.request_for_target(&pure,&mut||13,false,false).unwrap().messages).is_none());
        let dib=mac_offer(&[(8,"")]);
        let out=state.request_for_target(&dib,&mut||14,false,true).unwrap();
        let (id,_,name)=ask_of(&out.messages).unwrap();
        assert_eq!((id,name.as_str()),(8,""));
        let mut data=vec![0;44];
        data[0]=40;data[4]=1;data[8]=1;data[12]=1;data[14]=24;
        assert_eq!(&dib_bitmap(&data).unwrap()[..2],b"BM");
        assert!(dib_bitmap(&data[..43]).is_none());
        data[16]=1;
        assert!(dib_bitmap(&data).is_none());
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
