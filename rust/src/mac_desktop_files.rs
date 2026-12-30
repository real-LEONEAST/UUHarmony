//! Local policy for explicit desktop file gestures. No new fields on the UU wire.
use crate::file_protocol::{mac_path, name};

pub const MAX_FILES: usize = 8;
pub const MAX_BYTES: u64 = 128 * 1024 * 1024;
pub const MAX_LIST_BYTES: usize = 32 * 1024;

// Decode only URI components. Never accept encoded separators, controls or a
// second escaping layer. Unlike a URL normalizer, reject dot segments outright.
fn decode_path(raw: &str) -> Option<String> {
    let mut bytes = Vec::with_capacity(raw.len());
    let mut input = raw.bytes();
    while let Some(b) = input.next() {
        if b == b'%' {
            let hi = (input.next()? as char).to_digit(16)?;
            let lo = (input.next()? as char).to_digit(16)?;
            let decoded = (hi * 16 + lo) as u8;
            if matches!(decoded, b'/' | b'%' | b'\\') {
                return None;
            }
            bytes.push(decoded);
        } else {
            bytes.push(b);
        }
    }
    String::from_utf8(bytes).ok()
}

pub fn parse_list(data: &[u8]) -> Result<Vec<String>, &'static str> {
    const INVALID: &str = "invalid_mac_file_list";
    if data.is_empty() || data.len() > MAX_LIST_BYTES {
        return Err(INVALID);
    }
    let mut paths = Vec::new();
    for line in std::str::from_utf8(data).map_err(|_| INVALID)?.lines() {
        if paths.len() >= MAX_FILES || line.contains(['?', '#']) {
            return Err(INVALID);
        }
        let raw = line.strip_prefix("file://").filter(|s| s.starts_with('/')).ok_or(INVALID)?;
        let path = decode_path(raw).ok_or(INVALID)?;
        mac_path(&path).map_err(|_| INVALID)?;
        let (user, tail) = path.strip_prefix("/Users/").and_then(|s| s.split_once('/')).ok_or(INVALID)?;
        name(user).map_err(|_| INVALID)?;
        name(tail.rsplit('/').next().ok_or(INVALID)?).map_err(|_| INVALID)?;
        if paths.contains(&path) || path.chars().any(|c| matches!(c, '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')) {
            return Err(INVALID);
        }
        paths.push(path);
    }
    if paths.is_empty() { Err(INVALID) } else { Ok(paths) }
}

// Desktop gestures never accept drive-relative, UNC, device, ADS or shell paths.
// Normalize separators before comparing an advertisement with FTP metadata.
pub fn windows_path(raw: &str) -> Option<String> {
    let path = raw.replace('/', "\\");
    let bytes = path.as_bytes();
    if bytes.len() <= 3 || bytes.len() > 4096 || !bytes[0].is_ascii_alphabetic()
        || &bytes[1..3] != b":\\" || path.contains('%') || path.contains("\\\\")
        || path.chars().any(|c| matches!(c, '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')) {
        return None;
    }
    let path = path.trim_end_matches('\\');
    for part in path[3..].split('\\') {
        name(part).ok()?;
        let stem = part.split('.').next()?.trim_end().to_ascii_uppercase();
        if matches!(stem.as_str(),"CONIN$"|"CONOUT$") ||
           ["COM","LPT"].iter().any(|prefix| matches!(stem.strip_prefix(prefix),Some("¹"|"²"|"³"))) {
            return None;
        }
        if !stem.is_empty() {name(&stem).ok()?;}
    }
    Some(path.to_owned())
}

pub fn windows_list(data: &[u8], hdrop: bool) -> Result<Vec<String>, &'static str> {
    const INVALID: &str = "invalid_windows_file_list";
    if data.is_empty() || data.len() > MAX_LIST_BYTES {return Err(INVALID);}
    let mut paths: Vec<String> = Vec::new();
    let mut add = |raw: &str| {
        let path = windows_path(raw).ok_or(INVALID)?;
        if paths.len() >= MAX_FILES || raw.ends_with(['/', '\\']) ||
           paths.iter().any(|p| p.eq_ignore_ascii_case(&path)) {return Err(INVALID);}
        paths.push(path);
        Ok(())
    };
    if hdrop {
        // DROPFILES followed by a double-NUL terminated wide string list.
        if data.len() < 26 || data.len()%2 != 0 || data[16..20] != 1u32.to_le_bytes() {return Err(INVALID);}
        let offset = u32::from_le_bytes(data[..4].try_into().unwrap()) as usize;
        if offset < 20 || offset%2 != 0 || offset > data.len()-6 {return Err(INVALID);}
        let words: Vec<u16> = data[offset..].chunks_exact(2).map(|c|u16::from_le_bytes([c[0],c[1]])).collect();
        let list = String::from_utf16(&words).map_err(|_|INVALID)?;
        for item in list.strip_suffix("\0\0").ok_or(INVALID)?.split('\0') {add(item)?;}
    } else {
        for line in std::str::from_utf8(data).map_err(|_|INVALID)?.lines() {
            let raw = line.strip_prefix("file:///").ok_or(INVALID)?;
            if raw.contains(['?', '#', '\\']) || raw.as_bytes().get(1..3)!=Some(b":/") {return Err(INVALID);}
            add(&decode_path(raw).ok_or(INVALID)?)?;
        }
    }
    if paths.is_empty() {Err(INVALID)} else {Ok(paths)}
}

/// Address the parent via ~/ so the host must prove the expansion. An
/// arbitrary /Users/<name> supplied in a clipboard is never an authority.
pub fn parent(path: &str) -> Option<String> {
    let (_, tail) = path.strip_prefix("/Users/")?.split_once('/')?;
    let n = tail.rfind('/').map_or(0, |i| i + 1);
    Some(format!("~/{}", &tail[..n]))
}

#[cfg(test)]
mod copy_tests {
    use super::*;
    use crate::{clipboard::Clipboard, file_protocol::*, wire};
    use serde_json::json;

    #[test]
    fn windows_clipboard_uri_and_wide_dropfiles_are_bounded() {
        let paths=windows_list("file:///D:/Docs/a%20b\r\nfile:///C:/Docs/二".as_bytes(),false).unwrap();
        assert_eq!(paths,[r"D:\Docs\a b",r"C:\Docs\二"]);
        for bad in ["file://server/d:/a","file:///C:/a/../x","file:///C:/a/%252e","file:///C:/a/%5c",
            "file:///C:/x/COM1.txt","file:///C:/x/conout$","file:///C:/x/a:b","file:///C:/x//a",
            "file:///C:/x/a%00","file:///C:/x/a%2Fz","file:///C:/x/a#z","file:///C:/x/b\nfile:///c:/X/B",
            "file:///Users/mac/a","file:///C:/x/a/","file:////?/C:/x"] {
            assert!(windows_list(bad.as_bytes(),false).is_err());
        }
        let mut drop=vec![0;20];drop[0]=20;drop[16]=1;
        for unit in "C:\\Docs\\a\0D:\\Docs\\二\0\0".encode_utf16(){drop.extend(unit.to_le_bytes());}
        assert_eq!(windows_list(&drop,true).unwrap(),[r"C:\Docs\a",r"D:\Docs\二"]);
        assert!(windows_list(&drop[..drop.len()-2],true).is_err());
        drop[0]=19;
        assert!(windows_list(&drop,true).is_err());
        assert!(windows_list(&b"file:///C:/x/a\n".repeat(9),false).is_err());
    }

    #[test]
    fn strict_local_file_urls_and_list_limits() {
        let items = parse_list("file:///Users/m/Documents/a%20b\r\nfile:///Users/m/二\n".as_bytes()).unwrap();
        assert_eq!(items, ["/Users/m/Documents/a b", "/Users/m/二"]);
        assert_eq!(parent(&items[0]).unwrap(), "~/Documents/");
        assert_eq!(parent(&items[1]).unwrap(), "~/");
        for invalid in ["", "file://host/Users/m/a", "file:///tmp/x", "file:///Users/m",
            "file:///Users/../a", "file:///Users/m/foo/%2e%2E/x", "file:///Users/m/x%2fy",
            "file:///Users/m/x%5Cy", "file:///Users/m/x%252fy", "file:///Users/m/a%00",
            "file:///Users/m/%252e%252E/a","file:///Users/m/C%3a/a","file:///Users/m/..\\a",
            "file:///Users/m/a%2500","file:///Users/m/a%E2%80%AEtxt",
            "file:///Users/m/%FF", "file:///Users/m/z#file", "file:///Users/m/dir/",
            "file:///Users/m/x\nfile:///Users/m/x", "file:///Users/m//z", "file:///Users/m/xy%"] {
            assert!(parse_list(invalid.as_bytes()).is_err(), "{invalid}");
        }
        let mut raw = (0..MAX_FILES).map(|i| format!("file:///Users/m/{i}\n")).collect::<String>();
        assert_eq!(parse_list(raw.as_bytes()).unwrap().len(), MAX_FILES);
        raw.push_str("file:///Users/m/extra");
        assert!(parse_list(raw.as_bytes()).is_err());
        assert!(parse_list(&vec![b'a'; MAX_LIST_BYTES + 1]).is_err());
    }

    fn message(reply:bool,case:u32,body:&[u8])->Vec<u8>{
        let mut rpc=nested(1,&[8,1]);
        wire::bytes(if reply{5}else{9},&nested(case,body),&mut rpc);
        wire::envelope(1,if reply{22}else{21},&rpc)
    }

    #[test]
    fn windows_asks_for_the_actual_uri_offer_and_never_falls_back_to_path_text(){
        let mut format=vec![];
        wire::int(1,49321,&mut format);
        wire::bytes(2,b"text/uri-list",&mut format);
        let mut list=nested(1,&[8,13]);
        list.extend(nested(1,&format));
        let offer=message(false,1,&list);
        let mut clip=Clipboard::default();
        clip.command_for_target(&json!({"action":"listen","imageSync":false}),false).unwrap();
        assert_eq!(clip.receive(&offer).len(),1);
        clip.allow_file_offers(true);
        let replies=clip.receive(&offer);
        let ask=blob(blob(blob(&replies[1],21).unwrap(),9).unwrap(),2).unwrap();
        assert_eq!(uint(ask,1),49321);
        assert_eq!(text(ask,3).unwrap(),"text/uri-list");
        let key=blob(ask,2).unwrap();
        let mut confirm=vec![8,1];
        wire::bytes(2,key,&mut confirm);
        wire::int(3,1,&mut confirm);
        clip.receive(&message(true,2,&confirm));
        let mut block=nested(1,key);
        wire::int(2,1,&mut block);
        wire::bytes(3,b"file:///D:/Docs/a%20b",&mut block);
        clip.receive(&message(false,3,&block));
        let peek=clip.command(&json!({"action":"peek"})).unwrap().0;
        assert_eq!(peek["paths"],json!([r"D:\Docs\a b"]));
        assert!(peek["text"].is_null());
        assert!(clip.file_paths(peek["version"].as_u64()).is_some());
        assert!(!clip.snapshot().to_string().contains("Docs"));
        clip.allow_file_offers(false);
        assert!(clip.file_paths(peek["version"].as_u64()).is_none());
    }

    #[test]
    fn case9_echoes_advertised_id_name_and_revokes_metadata_only_on_mac(){
        for uti in ["public.file-url","text/uri-list"]{
            let mut format=vec![];
            wire::int(1,797,&mut format);
            wire::bytes(3,uti.as_bytes(),&mut format);
            let offer=message(false,1,&nested(1,&format));
            let mut clip=Clipboard::default();
            clip.command_for_target(&json!({"action":"listen"}),false).unwrap();
            assert_eq!(clip.receive(&offer).len(),1); // no Windows AskData
            assert_eq!(clip.snapshot()["receiving"],false);
            clip.command_for_target(&json!({"action":"listen"}),true).unwrap();
            assert_eq!(clip.receive(&offer).len(),1); // no platform-4 ownership proof
            clip.allow_file_offers(true);
            let replies=clip.receive(&offer);
            assert_eq!(replies.len(),2);
            let ask=blob(blob(blob(&replies[1],21).unwrap(),9).unwrap(),2).unwrap();
            assert_eq!(uint(ask,1),797);
            assert_eq!(text(ask,3).unwrap(),uti);
            let key=blob(ask,2).unwrap();
            let mut confirm=vec![8,1];
            wire::bytes(2,key,&mut confirm);
            wire::int(3,1,&mut confirm);
            clip.receive(&message(true,2,&confirm));
            let mut block=nested(1,key);
            wire::bytes(3,b"file:///Users/alice/a%20b",&mut block);
            assert_eq!(clip.receive(&message(false,3,&block)).len(),1);
            let peek=clip.command(&json!({"action":"peek"})).unwrap().0;
            assert_eq!(peek["format"],"files");
            assert!(peek.get("text").is_none());
            assert_eq!(peek["paths"],json!(["/Users/alice/a b"]));
            assert!(clip.file_paths(Some(0)).is_none());
            assert!(clip.file_paths(peek["version"].as_u64()).is_some());
            let current=json!({"desktopSource":"copy","clipboardRevision":0,"clipboardVersion":peek["version"],"op":"status"});
            assert!(clip.desktop_current(&current));
            let copy=clip.copy_guard();
            let drop=clip.desktop_guard();
            assert_eq!(clip.receive(&offer).len(),2);
            assert!(copy.has_changed().unwrap());
            assert!(!drop.has_changed().unwrap());
            assert!(!clip.desktop_current(&current));
            let pending=clip.reply_generation();
            clip.allow_file_offers(false);
            assert!(pending.has_changed().unwrap());
            assert_eq!(clip.snapshot()["receiving"],false);
            clip.allow_file_offers(true);
            let old=clip.reply_generation();
            assert!(clip.revoke(5));
            assert!(old.has_changed().unwrap());
            assert!(drop.has_changed().unwrap());
            assert!(clip.file_paths(peek["version"].as_u64()).is_none());
            assert!(clip.receive(&message(false,3,&block)).is_empty());
        }
    }

    #[test]
    fn file_advertisement_cannot_fall_back_to_plain_text_or_hide_after_format_limit(){
        let mut clip=Clipboard::default();
        clip.command_for_target(&json!({"action":"listen"}),true).unwrap();
        clip.allow_file_offers(true);
        let plain=nested(1,&nested(2,b"public.utf8-plain-text"));
        let file=nested(1,&nested(2,b"public.file-url"));
        let mut list=plain.clone();
        list.extend_from_slice(&file);
        let replies=clip.receive(&message(false,1,&list));
        let ask=blob(blob(blob(&replies[1],21).unwrap(),9).unwrap(),2).unwrap();
        assert_eq!(text(ask,3).unwrap(),"public.file-url");
        let mut denied=vec![8,2];
        wire::bytes(2,blob(ask,2).unwrap(),&mut denied);
        assert!(clip.receive(&message(true,2,&denied)).is_empty());
        assert_eq!(clip.snapshot()["receiving"],false);
        let mut many=plain.repeat(32);
        many.extend(file);
        assert!(clip.receive(&message(false,1,&many)).is_empty());
        let mut mixed=nested(2,b"public.utf8-plain-text");
        mixed.extend(nested(3,b"text/uri-list"));
        assert!(clip.receive(&message(false,1,&nested(1,&mixed))).is_empty());
    }
}
