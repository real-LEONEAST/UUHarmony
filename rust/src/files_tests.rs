use super::*;

#[test]
fn windows_desktop_upload_pins_download_notice_and_checks_preflight() {
 for source in ["drop","paste"] {
  let mut f=FileState::default();
  let mut event=json!({"op":"list","desktopSource":source,"path":r"D:\Inbox","batchCount":1,
    "generation":f.generation,"foreground":true,"confirmed":true});
  for dir in ["",r"\\host\dir","D:Inbox","D:/../Inbox","D:/NUL","~/Downloads/","D:/Other"] {
   f.observe_metadata(&nested(26,&nested(1,dir.as_bytes())));
   assert!(f.prepare_desktop(&event,None,0).is_err());
  }
  f.observe_metadata(&nested(26,&nested(1,b"D:/Inbox/")));
  event["batchCount"]=json!(9);
  assert!(f.prepare_desktop(&event,None,0).is_err());
  event["batchCount"]=json!(1);
  let list=f.prepare_desktop(&event,None,0).unwrap();
  let mut b=id(f.task,0);wire::bytes(2,b"D:/Inbox",&mut b);wire::int(4,1,&mut b);
  response(&mut f,&list,7,b);
  let mut upload=json!({"op":"upload","desktopSource":source,"directory":r"D:\Inbox","batchCount":1,
   "size":4,"budget":3,"modified":0,"name":"image.png","generation":f.generation,"foreground":true,"confirmed":true});
  assert_eq!(f.prepare_desktop(&upload,None,102).unwrap_err(),"mac_file_size_limit");
  upload["budget"]=json!(4);
  for bad in ["x:ads","../x","COM1.bin","bad%2f","trailing."] {
   upload["name"]=json!(bad);
   assert!(f.prepare_desktop(&upload,None,102).is_err());
  }
  upload["name"]=json!("image.png");
  let pre=f.prepare_desktop(&upload,None,103).unwrap();
  let mut b=id(f.task,0);wire::bytes(2,b"d:/Inbox/",&mut b);wire::int(4,1,&mut b);
  let out=response(&mut f,&pre,7,b);
  let packet=blob(blob(blob(&out[0].data,21).unwrap(),8).unwrap(),1).unwrap();
  assert_eq!(text(packet,2).unwrap(),r"D:\Inbox");
  assert_eq!(uint(packet,4),3);
  assert!(blob(packet,6).is_some());
 }
}

#[test]
fn windows_clipboard_download_requires_bound_listed_regular_file() {
 for kind in [4,5] {
  let mut f=FileState::default();
  let paths=vec![r"C:\Docs\one".to_owned()];
  let mut event=json!({"op":"list","desktopSource":"copy","path":r"C:\Docs","batchCount":1,
    "generation":f.generation,"foreground":true,"confirmed":true});
  assert!(f.prepare_desktop(&event,None,0).is_err());
  let list=f.prepare_desktop(&event,Some(&paths),0).unwrap();
  let mut b=id(f.task,0);wire::bytes(2,b"C:/Docs",&mut b);wire::int(4,1,&mut b);
  wire::bytes(3,&row(kind,"one","C:/Docs/one",9),&mut b);
  response(&mut f,&list,7,b);
  event["generation"]=json!(f.generation);event["op"]=json!("download");event["budget"]=json!(9);
  event["path"]=json!(r"C:\Docs\other");
  assert!(f.prepare_desktop(&event,Some(&paths),102).is_err());
  event["path"]=json!(&paths[0]);
  assert_eq!(f.prepare_desktop(&event,Some(&paths),102).is_ok(),kind==4);
 }
}

fn desktop_list(source:&str)->(FileState,Vec<Outbound>){
 let mut f=FileState::default();f.set_mac_posix(true);
 let paths=vec!["/Users/m/Downloads/a".into()];
 let event=json!({"desktopSource":source,"batchCount":1,"generation":f.generation,"op":"list","path":"~/Downloads/","foreground":true,"confirmed":true});
 let out=f.prepare_desktop(&event,Some(&paths),0).unwrap();
 (f,out)
}
fn desktop_listing_response(f:&mut FileState,out:&[Outbound],size:u64){
 let mut body=id(f.task,0);
 wire::bytes(2,b"/Users/m/Downloads",&mut body);
 wire::bytes(3,&row(4,"a","/Users/m/Downloads/a",size),&mut body);
 wire::int(4,1,&mut body);
 assert!(response(f,out,7,body).is_empty());
 assert_eq!(f.state,"complete");
}
#[test]
fn mac_clipboard_download_requires_listed_bound_home_size_and_revocable_blocks(){
 let (mut f,out)=desktop_list("copy");
 desktop_listing_response(&mut f,&out,4);
 let paths=vec!["/Users/m/Downloads/a".into()];
 let mut event=json!({"desktopSource":"copy","batchCount":1,"generation":f.generation,"op":"download","path":paths[0],"budget":3,"foreground":true,"confirmed":true});
 assert_eq!(f.prepare_desktop(&event,Some(&paths),102).unwrap_err(),"mac_file_size_limit");
 event["budget"]=json!(4);
 assert!(f.prepare_desktop(&event,None,102).is_err());
 let mut link=f.entries[0].clone();
 link["kind"]=json!(5);link["size"]=json!(crate::mac_desktop_files::MAX_BYTES+1);
 f.entries.insert(0,link);
 assert_eq!(f.prepare_desktop(&event,Some(&paths),102).unwrap_err(),"download_requires_listed_file");
 f.entries.remove(0);
 let home=f.mac_home.take();
 assert_eq!(f.prepare_desktop(&event,Some(&paths),102).unwrap_err(),"mac_file_home_unverified");
 f.mac_home=home;
 let out=f.prepare_desktop(&event,Some(&paths),102).unwrap();
 let mut info=nested(1,b"a");wire::int(2,4,&mut info);
 let mut b=id(f.task,0);wire::int(2,1,&mut b);wire::bytes(3,&info,&mut b);response(&mut f,&out,2,b);
 let mut start=id(f.task,1);wire::int(3,4,&mut start);
 let ack=host(&mut f,900,3,start);
 block(&mut f,0,b"data");
 let read=json!({"desktopSource":"copy","generation":f.generation,"task":f.task});
 assert_eq!(f.read_desktop_chunk(&read)["available"],true);
 assert_eq!(f.read_desktop_chunk(&json!({"desktopSource":"copy","generation":f.generation,"task":f.task+1}))["error"],"stale_file_generation");
 let mut clipboard=crate::clipboard::Clipboard::default();
 f.bind_desktop_guard(clipboard.desktop_guard());
 let send_guard=f.desktop_guard().unwrap();
 clipboard.revoke(7);
 assert!(send_guard.has_changed().unwrap());
 assert_eq!(f.read_desktop_chunk(&read)["available"],false);
 assert_eq!(f.tick(202).len(),2); // negative block ACK + task cancellation
 assert!(ack[0].revoked.has_changed().unwrap());
 assert!(f.tick(203).is_empty());
}
#[test]
fn mac_clipboard_paste_is_scoped_to_downloads_and_tcc_is_recoverable(){
 let (mut f,out)=desktop_list("paste");
 let mut denied=id(f.task,0);wire::int(4,4,&mut denied);
 response(&mut f,&out,7,denied);
 assert_eq!(f.snapshot()["error"],"remote_file_error_4");
 assert!(!f.requires_reconnect);
 for bad in ["~/../x","/Users/other/Downloads","~/Desktop/","C:\\Downloads"]{
  let v=json!({"desktopSource":"paste","batchCount":1,"op":"list","path":bad,"generation":f.generation,"foreground":true,"confirmed":true});
  assert!(f.prepare_desktop(&v,None,102).is_err());
 }
 assert!(f.prepare(&json!({"op":"list","path":"~/","foreground":true,"confirmed":true}),103).is_ok());
 let old=f.generation;
 let mut clip=crate::clipboard::Clipboard::default();
 f.bind_desktop_guard(clip.desktop_guard());
 clip.revoke(1);
 assert!(f.tick(104).is_empty());
 assert_eq!(old,f.generation); // ordinary file panel unaffected
}
#[test]
fn mac_drop_revoked_before_send_and_cancel_does_not_touch_mapping(){
 let (mut f,out)=desktop_list("drop");
 let mut clip=crate::clipboard::Clipboard::default();
 f.bind_desktop_guard(clip.desktop_guard());
 let guard=f.desktop_guard().unwrap();
 assert!(clip.revoke(2));
 assert!(guard.has_changed().unwrap());
 assert!(f.on_packet(FILE,&wire::envelope(9,27,b"mapping"),3).unwrap().is_empty());
 assert!(f.tick(4).is_empty());
 assert!(out[0].revoked.has_changed().unwrap());
 assert_eq!(f.state,"canceled");
 assert!(f.entries.is_empty());
}
#[test]
fn desktop_listing_is_private_and_cannot_be_adopted_by_other_sources(){
 let (mut f,out)=desktop_list("copy");
 let mut clip=crate::clipboard::Clipboard::default();f.bind_desktop_guard(clip.copy_guard());
 assert_eq!(f.status_for(&Value::Null)["error"],"file_operation_busy");
 desktop_listing_response(&mut f,&out,4);
 let ordinary=f.status_for(&Value::Null);
 assert_eq!(ordinary["entries"],json!([]));
 assert_eq!(ordinary["directory"],"");
 let own=json!({"desktopSource":"copy","generation":f.generation});
 assert_eq!(f.status_for(&own)["entries"][0]["name"],"a");
 let mut upload=json!({"desktopSource":"drop","generation":f.generation,"batchCount":1,"op":"upload",
  "directory":"~/Downloads/","name":"b","modified":0,"size":1,"budget":10,"confirmed":true,"foreground":true});
 assert_eq!(f.prepare_desktop(&upload,None,110).unwrap_err(),"file_operation_busy");
 upload.as_object_mut().unwrap().remove("desktopSource");
 assert_eq!(f.prepare(&upload,111).unwrap_err(),"file_operation_busy");
 clip.revoke(8);
 assert_eq!(f.status_for(&own)["entries"],json!([]));
 f.prepare(&json!({"op":"list","path":"~/","generation":f.generation,"foreground":true,"confirmed":true}),112).unwrap();
 assert!(f.entries.is_empty());
 assert_eq!(f.status_for(&own)["error"],"file_operation_busy");
}
#[test]
fn mac_drop_upload_isolated_from_mapping_and_other_file_owners(){
 let (mut f,out)=desktop_list("drop");
 let mut mixed=wire::envelope(9,27,b"mapping");
 mixed.extend(rpc(out[0].request_id,true,7,&[32,4]));
 assert!(f.on_packet(FILE,&mixed,1).unwrap().is_empty());
 assert_eq!(f.state,"listing");assert_eq!(f.ack_count,0);
 assert_eq!(f.prepare(&json!({"op":"cancel","generation":f.generation}),2).unwrap_err(),"file_operation_busy");
 desktop_listing_response(&mut f,&out,0);
 let mut event=json!({"desktopSource":"drop","batchCount":1,"op":"upload","directory":"~/Downloads/","name":"b","generation":f.generation,"foreground":true,"confirmed":true,"modified":0,"size":1,"budget":4});
 let pre=f.prepare_desktop(&event,None,111).unwrap();
 let mut b=id(f.task,0);wire::int(4,1,&mut b);wire::bytes(2,b"/Users/m/Downloads/",&mut b);
 let begin=response(&mut f,&pre,7,b);
 assert_eq!(f.state,"upload_accept");
 let upload=blob(blob(blob(&begin[0].data,21).unwrap(),8).unwrap(),1).unwrap();
 assert_eq!(text(upload,2).unwrap(),"~/Downloads/");
 assert!(blob(&begin[0].data,27).is_none());
 event=json!({"op":"cancel","desktopSource":"paste","generation":f.generation});
 assert!(f.prepare_desktop(&event,None,112).is_err());
 event["desktopSource"]=json!("drop");
 assert_eq!(f.prepare_desktop(&event,None,113).unwrap().len(),1);
 assert!(begin[0].revoked.has_changed().unwrap());
 assert_eq!(f.state,"canceled");
}
#[test]
fn mac_drop_refuses_oversize_traversal_and_cross_platform_paths_and_survives_tcc(){
 let (mut f,out)=desktop_list("drop");
 desktop_listing_response(&mut f,&out,0);
 let mut event=json!({"desktopSource":"drop","batchCount":9,"op":"upload","directory":"~/Downloads/","name":"../b","generation":f.generation,"foreground":true,"confirmed":true,"modified":0,"size":1,"budget":JS_MAX});
 assert_eq!(f.prepare_desktop(&event,None,109).unwrap_err(),"mac_file_count_limit");
 event["batchCount"]=json!(1);
 assert!(f.prepare_desktop(&event,None,110).is_err());
 event["name"]=json!("b");event["size"]=json!(crate::mac_desktop_files::MAX_BYTES+1);
 assert_eq!(f.prepare_desktop(&event,None,111).unwrap_err(),"mac_file_size_limit");
 event["size"]=json!(1);
 f.set_mac_posix(false);
 assert_eq!(f.prepare_desktop(&event,None,112).unwrap_err(),"unsafe_remote_path");
 f.set_mac_posix(true);
 let pre=f.prepare_desktop(&event,None,113).unwrap();
 let mut b=id(f.task,0);wire::int(4,4,&mut b);
 response(&mut f,&pre,7,b);
 assert_eq!(f.snapshot()["error"],"remote_file_error_4");
 assert!(!f.requires_reconnect&&f.cleanup.is_none());
}
fn response(f:&mut FileState,out:&[Outbound],case:u32,body:Vec<u8>)->Vec<Outbound>{assert_eq!(out.len(),1);f.sent(out[0].request_id,true,100);f.on_packet(FILE,&rpc(out[0].request_id,true,case,&body),101).unwrap()}
fn row(kind:u64,nm:&str,p:&str,size:u64)->Vec<u8>{let mut b=vec![];wire::int(1,kind,&mut b);wire::bytes(2,nm.as_bytes(),&mut b);wire::int(3,size,&mut b);wire::bytes(5,p.as_bytes(),&mut b);b}
fn listed(rows:Vec<Vec<u8>>)->FileState{let mut f=FileState::default();let out=f.prepare(&json!({"op":"list","path":"/safe","foreground":true,"confirmed":true}),0).unwrap();let mut b=id(f.task,0);wire::int(4,1,&mut b);let mut list=vec![];for row in rows{wire::bytes(1,&row,&mut list)}wire::bytes(5,&compressed(&list).unwrap(),&mut b);assert!(response(&mut f,&out,7,b).is_empty());assert_eq!(f.state,"complete");f}
fn host(f:&mut FileState,rid:u64,case:u32,body:Vec<u8>)->Vec<Outbound>{f.on_packet(FILE,&rpc(rid,false,case,&body),200).unwrap()}
fn downloading(size:u64)->FileState{let mut f=listed(vec![row(4,"a.bin","/safe/a.bin",size)]);let out=f.prepare(&json!({"op":"download","path":"/safe/a.bin","foreground":true,"confirmed":true}),102).unwrap();let mut info=nested(1,b"a.bin");wire::int(2,size,&mut info);let mut b=id(f.task,0);wire::int(2,1,&mut b);wire::bytes(3,&info,&mut b);response(&mut f,&out,2,b);let mut b=id(f.task,1);wire::int(3,size,&mut b);assert_eq!(host(&mut f,900,3,b).len(),1);f}
fn block(f:&mut FileState,k:u64,data:&[u8])->Vec<Outbound>{let mut b=id(f.task,1);wire::int(2,k,&mut b);wire::bytes(3,data,&mut b);host(f,901+k,4,b)}
fn write_next(f:&mut FileState)->Vec<Outbound>{let c=f.read_chunk();assert_eq!(c["available"],true);f.prepare(&json!({"op":"download_written","generation":f.generation,"task":f.task,"token":c["token"],"bytes":c["bytes"]}),210).unwrap()}
#[test]
fn split_and_legacy_downloads_reuse_the_send_request_id() {
 for control in [TEXT,FILE,CONTROL] {
  let mut f=listed(vec![row(4,"a.bin","/safe/a.bin",4)]);
  let out=f.prepare(&json!({"op":"download","path":"/safe/a.bin","foreground":true,"confirmed":true}),102).unwrap();
  assert_eq!(out[0].channel,CONTROL);
  let rid=out[0].request_id;
  let task=f.task;
  f.sent(rid,true,103);
  let mut info=nested(1,b"a.bin");wire::int(2,4,&mut info);
  let mut manifest=id(task,0);wire::int(2,1,&mut manifest);wire::bytes(3,&info,&mut manifest);
  f.on_packet(control,&rpc(rid,true,2,&manifest),104).unwrap();
  let mut ask=id(task,1);wire::int(3,4,&mut ask);
  let response=f.on_packet(control,&rpc(rid,false,3,&ask),105).unwrap();
  assert_eq!((response[0].channel,response[0].request_id),(CONTROL,rid));
  let mut block=id(task,1);wire::bytes(3,b"abcd",&mut block);
  assert!(f.on_packet(FILE,&rpc(rid,false,4,&block),106).unwrap().is_empty());
  let ack=write_next(&mut f);
  assert_eq!(ack[0].request_id,rid);
  assert_eq!(f.done,4);
  for index in [1,u64::MAX] {
   let mut end=id(task,index);wire::int(2,1,&mut end);
   let replies=f.on_packet(control,&rpc(rid,false,9,&end),211).unwrap();
   if index==1 {assert_eq!(replies[0].request_id,rid);}
  }
  assert_eq!(f.state,"download_save_ready");
  assert!(f.remote_done&&!f.local_saved);
 }
}

#[test]
fn download_labeled_manifest_replays_early_zero_index_start() {
    let mut f = listed(vec![row(4, "a.bin", "/safe/a.bin", 6)]);
    let request = f.prepare(&json!({"op":"download","path":"/safe/a.bin","foreground":true,"confirmed":true}), 102).unwrap();
    let mut start = id(f.task, 0);
    wire::int(3, 6, &mut start);
    assert!(host(&mut f, 900, 3, start).is_empty());
    let mut file = nested(1, b"folder/a.bin");
    wire::int(2, 6, &mut file);
    let mut manifest = id(f.task, 0);
    wire::int(2, 1, &mut manifest);
    wire::bytes(3, &file, &mut manifest);
    wire::bytes(4, b"folder", &mut manifest);
    wire::bytes(5, b"", &mut manifest);
    assert_eq!(response(&mut f, &request, 2, manifest).len(), 1);
    let mut data = id(f.task, 0);
    wire::bytes(3, b"abcdef", &mut data);
    host(&mut f, 901, 4, data);
    assert_eq!(write_next(&mut f).len(), 1);
    let mut end = id(f.task, 0);
    wire::int(2, 1, &mut end);
    assert_eq!(host(&mut f, 902, 9, end).len(), 1);
    let mut end = id(f.task, u64::MAX);
    wire::int(2, 1, &mut end);
    host(&mut f, 903, 9, end);
    assert_eq!(f.state, "download_save_ready");
    assert_eq!(f.done, 6);
}
#[test]
fn one_based_sender_can_wait_for_first_block_ack() {
    let mut f = downloading(6);
    block(&mut f, 1, b"abc");
    assert_eq!(f.read_chunk()["available"], false);
    f.tick(549);
    assert_eq!(f.read_chunk()["available"], false);
    f.tick(550);
    assert_eq!(write_next(&mut f).len(), 1);
    block(&mut f, 2, b"def");
    assert_eq!(write_next(&mut f).len(), 1);
    assert_eq!(f.done, 6);
}
#[test]fn windows_text_channel_directory_reply_is_correlated_and_keeps_drive_roots(){
 let mut f=FileState::default();let out=f.prepare(&json!({"op":"list","path":"","foreground":true,"confirmed":true}),0).unwrap();f.sent(out[0].request_id,true,1);
 assert_eq!(text(blob(blob(&out[0].data,21).unwrap(),8).and_then(|b|blob(b,10)).unwrap(),2).unwrap(),":/");assert!(path(":/").is_err());
 let mut b=id(f.task,0);wire::bytes(2,b":/",&mut b);wire::int(4,1,&mut b);wire::bytes(3,&row(3,"本地磁盘 C:","C:\\",0),&mut b);wire::bytes(3,&row(0,"桌面","C:\\Users\\test\\Desktop",0),&mut b);
 f.on_packet(TEXT,&rpc(out[0].request_id+1,true,7,&b),2).unwrap();assert_eq!(f.state,"listing");
 f.on_packet(TEXT,&rpc(out[0].request_id,true,7,&b),3).unwrap();assert_eq!(f.state,"complete");assert_eq!(f.entries[0]["path"],"C:\\");assert_eq!(f.snapshot()["directory"],"");
 let out=f.prepare(&json!({"op":"list","path":"C:\\","foreground":true,"confirmed":true}),4).unwrap();f.sent(out[0].request_id,true,5);
 let mut b=id(f.task,0);wire::bytes(2,b"C:\\",&mut b);wire::int(4,1,&mut b);wire::bytes(3,&row(0,"Users","C:\\Users",0),&mut b);
 f.on_packet(TEXT,&rpc(out[0].request_id,true,7,&b),6).unwrap();assert_eq!(f.state,"complete");assert_eq!(f.entries[0]["name"],"Users");
}
#[test]fn confirmation_paths_and_safe_integer_limits(){
 let mut f=FileState::default();assert!(f.prepare(&json!({"op":"list","path":"~/"}),0).is_err());
 for p in ["C:/a/../b","C:/a\0x","C:/a:stream","C:relative","//server/x","/x/./a"]{assert!(path(p).is_err(),"{p:?}")}
 for p in ["~/","C:\\Users\\Public","/tmp"]{assert!(path(p).is_ok(),"{p:?}")}
 for nm in ["../x","a/b","a:b","NUL","a.","CON.txt","LPT1"]{assert!(name(nm).is_err())}
 let f=listed(vec![row(4,"a.bin","/safe/a.bin",12)]);assert!(f.snapshot().get("base64").is_none());assert_eq!(f.snapshot()["observedOnWindows"],Value::Null);
}
#[test]fn listing_correlates_and_rejects_malicious_entries(){
 let mut f=FileState::default();let out=f.prepare(&json!({"op":"list","path":"/safe","foreground":true,"confirmed":true}),0).unwrap();let mut b=id(f.task,0);wire::int(4,1,&mut b);wire::bytes(3,&row(4,"escape","/safe/../escape",1),&mut b);
 assert!(f.on_packet(FILE,&rpc(out[0].request_id+1,true,7,&b),1).unwrap().is_empty());assert_eq!(f.state,"listing");response(&mut f,&out,7,b);assert_eq!(f.state,"failed");assert!(f.entries.is_empty());
 let mut f=FileState::default();let out=f.prepare(&json!({"op":"list","path":"/safe","foreground":true,"confirmed":true}),0).unwrap();let mut b=id(f.task,0);wire::int(4,1,&mut b);wire::bytes(3,&row(4,"huge","/safe/huge",JS_MAX+1),&mut b);response(&mut f,&out,7,b);assert_eq!(f.state,"failed");
}
#[test]fn upload_preflight_skip_strategy_and_correlated_progress(){
 let mut f=listed(vec![]);let out=f.prepare(&json!({"op":"upload","directory":"/safe","name":"new.bin","size":3,"modified":100,"confirmed":true,"foreground":true}),102).unwrap();let mut b=id(f.task,0);wire::int(4,1,&mut b);let out=response(&mut f,&out,7,b);
 let r=blob(&out[0].data,21).unwrap();let req=blob(blob(r,8).unwrap(),1).unwrap();assert_eq!(uint(req,4),3);assert!(blob(req,5).is_none());
 let mut b=id(f.task,0);wire::int(3,1,&mut b);let out=response(&mut f,&out,1,b);let mut b=id(f.task,1);wire::int(3,1,&mut b);response(&mut f,&out,3,b);assert_eq!(f.state,"upload_ready");
 let out=f.prepare(&json!({"op":"upload_chunk","task":f.task,"generation":f.generation,"offset":0,"base64":STANDARD.encode(b"abc")}),103).unwrap();assert_eq!(f.done,0);let mut b=id(f.task,1);wire::int(2,0,&mut b);wire::int(3,1,&mut b);wire::int(4,3,&mut b);let out=response(&mut f,&out,4,b);assert_eq!(f.done,3);assert!(!f.remote_done);let mut b=id(f.task,1);wire::int(2,1,&mut b);response(&mut f,&out,6,b);assert_eq!(f.state,"complete");assert!(f.remote_done);
}
#[test]fn upload_existing_name_stops_before_receive_request(){let mut f=listed(vec![]);let out=f.prepare(&json!({"op":"upload","directory":"/safe","name":"same.bin","size":3,"modified":0,"confirmed":true,"foreground":true}),102).unwrap();let mut b=id(f.task,0);wire::int(4,1,&mut b);wire::bytes(3,&row(4,"SAME.bin","/safe/SAME.bin",2),&mut b);let out=response(&mut f,&out,7,b);assert_eq!(f.state,"failed");assert_eq!(f.error.as_deref(),Some("remote_name_exists_no_overwrite"));assert!(out.iter().all(|o|blob(blob(&o.data,21).unwrap(),8).and_then(|x|blob(x,1)).is_none()));}
#[test]fn download_one_based_short_file_and_commit_ack(){
 let mut f=downloading(6);assert!(block(&mut f,1,b"ab").is_empty());assert!(!f.read_chunk()["available"].as_bool().unwrap());block(&mut f,3,b"ef");block(&mut f,2,b"cd");
 assert!(f.snapshot().get("base64").is_none());let c=f.read_chunk();assert_eq!(c,f.read_chunk());assert_eq!(STANDARD.decode(c["base64"].as_str().unwrap()).unwrap(),b"ab");let old=f.token;assert_eq!(write_next(&mut f).len(),1);assert_eq!(f.done,2);assert!(f.prepare(&json!({"op":"download_written","task":f.task,"generation":f.generation,"token":old,"bytes":2}),210).is_err());write_next(&mut f);write_next(&mut f);
 let mut end=id(f.task,1);wire::int(2,1,&mut end);assert_eq!(host(&mut f,920,9,end).len(),1);let mut end=id(f.task,u64::MAX);wire::int(2,1,&mut end);host(&mut f,921,9,end);assert_eq!(f.state,"download_save_ready");assert!(!f.local_saved);f.prepare(&json!({"op":"download_saved","task":f.task,"generation":f.generation}),220).unwrap();assert_eq!(f.state,"complete");
}
#[test]fn download_splits_64k_and_zero_based_out_of_order(){let size=64*1024;let mut f=downloading(size as u64+2);block(&mut f,1,b"ef");block(&mut f,0,&vec![42;size]);assert_eq!(f.read_chunk()["bytes"],CHUNK);assert!(write_next(&mut f).is_empty());assert_eq!(f.done,CHUNK as u64);assert_eq!(write_next(&mut f).len(),1);assert_eq!(write_next(&mut f).len(),1);assert_eq!(f.done,size as u64+2);}
#[test]fn download_empty_file_requires_remote_end_and_local_save(){let mut f=downloading(0);let mut b=id(f.task,1);wire::int(2,1,&mut b);host(&mut f,930,9,b);let mut b=id(f.task,u64::MAX);wire::int(2,1,&mut b);host(&mut f,931,9,b);assert_eq!(f.state,"download_save_ready");assert!(!f.local_saved);}
#[test]fn download_binary_utf8_content_survives_reordering_and_chunk_boundaries(){
 let expected:Vec<u8>="中文传输\0\r\n".as_bytes().iter().copied().cycle().take(MAX_BLOCK+CHUNK+17).collect();
 let mut f=downloading(expected.len() as u64);
 // Receive a later network block first; it must not reach the local writer early.
 block(&mut f,1,&expected[MAX_BLOCK..]);assert_eq!(f.read_chunk()["available"],false);
 block(&mut f,0,&expected[..MAX_BLOCK]);let mut actual=Vec::new();
 while f.read_chunk()["available"]==true{
  let c=f.read_chunk();assert_eq!(c["offset"],actual.len());
  actual.extend(STANDARD.decode(c["base64"].as_str().unwrap()).unwrap());write_next(&mut f);
 }
 assert_eq!(actual,expected);assert_eq!(f.done,expected.len() as u64);assert!(!f.local_saved);
}
#[test]fn cancel_rejects_late_packets_and_requires_cleanup(){let mut f=downloading(4);block(&mut f,0,b"ab");let g=f.generation;let task=f.task;let out=f.prepare(&json!({"op":"cancel","generation":g}),201).unwrap();assert!(out.len()>=2);assert_ne!(f.generation,g);assert_eq!(f.blocks.len(),0);assert!(f.prepare(&json!({"op":"download_written","task":task,"generation":g,"token":1,"bytes":2}),202).is_err());let mut b=id(task,1);wire::int(2,1,&mut b);wire::bytes(3,b"cd",&mut b);let out=host(&mut f,940,4,b);assert_eq!(out.len(),1);let r=blob(&out[0].data,22).unwrap();assert_eq!(uint(blob(blob(r,4).unwrap(),4).unwrap(),3),7);f.tick(3202);assert!(f.requires_reconnect);f.disconnect();assert!(!f.read_chunk()["available"].as_bool().unwrap());}
#[test]fn bounded_queue_send_deadline_and_disconnect_generation(){let mut f=downloading(18);for k in 1..=16{block(&mut f,k,b"x");}assert_eq!(f.blocks.len(),16);assert!(!block(&mut f,17,b"x").is_empty());assert_eq!(f.state,"failed");assert!(f.blocks.is_empty());let mut f=FileState::default();f.prepare(&json!({"op":"list","path":"~/","foreground":true,"confirmed":true}),0).unwrap();assert!(f.tick(2001).is_empty());assert_eq!(f.state,"failed");let old=f.generation;f.disconnect();assert_ne!(f.generation,old);assert!(f.entries.is_empty());}
#[test]fn remote_directory_report_replaces_home_alias(){
 let mut f=FileState::default();let out=f.prepare(&json!({"op":"list","path":"~/","foreground":true,"confirmed":true}),0).unwrap();let mut b=id(f.task,0);wire::int(4,1,&mut b);wire::bytes(2,b"C:\\Users\\Actual",&mut b);wire::bytes(3,&row(0,"Downloads","C:\\Users\\Actual\\Downloads",0),&mut b);response(&mut f,&out,7,b);assert_eq!(f.state,"complete");assert_eq!(f.snapshot()["directory"],"C:\\Users\\Actual");assert_eq!(f.entries[0]["path"],"C:\\Users\\Actual\\Downloads");
}
#[test]fn virtual_root_accepts_reported_drive_only(){
 let mut f=FileState::default();let out=f.prepare(&json!({"op":"list","path":"","foreground":true,"confirmed":true}),0).unwrap();let mut b=id(f.task,0);wire::int(4,1,&mut b);wire::bytes(2,b"",&mut b);wire::bytes(3,&row(3,"C drive","C:\\",0),&mut b);response(&mut f,&out,7,b);assert_eq!(f.state,"complete");assert_eq!(f.entries[0]["path"],"C:\\");assert!(f.prepare(&json!({"op":"upload","directory":"","name":"x.bin","size":0,"modified":0,"confirmed":true,"foreground":true}),102).is_err());
}
#[test]fn upload_refuses_changed_remote_directory_report(){
 let mut f=listed(vec![]);let out=f.prepare(&json!({"op":"upload","directory":"/safe","name":"x.bin","size":0,"modified":0,"confirmed":true,"foreground":true}),102).unwrap();let mut b=id(f.task,0);wire::int(4,1,&mut b);wire::bytes(2,b"/other",&mut b);response(&mut f,&out,7,b);assert_eq!(f.state,"failed");assert_eq!(f.error.as_deref(),Some("upload_directory_changed"));
}
#[test]fn remote_receive_directory_metadata_is_validated_and_separate_from_browser(){
 let mut f=listed(vec![]);let mut body=vec![];wire::bytes(1,b"C:\\Users\\Actual\\Downloads",&mut body);let message=wire::envelope(1,26,&body);f.observe_metadata(&message);assert_eq!(f.snapshot()["remoteDownloadPath"],"C:\\Users\\Actual\\Downloads");assert_eq!(f.snapshot()["directory"],"/safe");let mut invalid=vec![];wire::bytes(1,b"C:\\safe\\..\\escape",&mut invalid);f.observe_metadata(&wire::envelope(2,26,&invalid));assert_eq!(f.snapshot()["remoteDownloadPath"],"C:\\Users\\Actual\\Downloads");f.disconnect();assert_eq!(f.snapshot()["remoteDownloadPath"],"");
}
#[test]fn official_shortcut_directory_and_file_link_entries_keep_reported_targets(){
 let mut f=FileState::default();let out=f.prepare(&json!({"op":"list","path":"/safe","foreground":true,"confirmed":true}),0).unwrap();let mut b=id(f.task,0);wire::int(4,1,&mut b);wire::bytes(2,b"/safe",&mut b);wire::bytes(3,&row(2,"Desktop","C:\\Users\\Actual\\Desktop",0),&mut b);wire::bytes(3,&row(5,"linked.bin","C:\\Other\\linked.bin",3),&mut b);response(&mut f,&out,7,b);assert_eq!(f.state,"complete");assert_eq!(f.entries.len(),2);assert_eq!(f.entries[0]["kind"],2);assert_eq!(f.entries[0]["path"],"C:\\Users\\Actual\\Desktop");let out=f.prepare(&json!({"op":"download","path":"C:\\Other\\linked.bin","foreground":true,"confirmed":true}),102).unwrap();assert_eq!(out.len(),1);assert_eq!(f.state,"download_accept");
}
#[test]fn confirmed_cancel_response_releases_cleanup_for_same_session_retry(){
 let mut f=downloading(4);let out=f.prepare(&json!({"op":"cancel","generation":f.generation}),201).unwrap();let cancel=out.iter().find(|o|blob(&o.data,21).and_then(|r|blob(r,8)).and_then(|r|blob(r,9)).is_some()).unwrap();let old=f.cleanup.unwrap().0;let mut b=id(old,1);wire::int(2,1,&mut b);f.on_packet(FILE,&rpc(cancel.request_id,true,6,&b),202).unwrap();assert!(!f.snapshot()["cleanupPending"].as_bool().unwrap());f.tick(4000);assert!(!f.requires_reconnect);assert!(f.prepare(&json!({"op":"list","path":"","foreground":true,"confirmed":true}),4001).is_ok());
}
#[test]fn directory_failure_can_retry_and_legal_sctp_response_is_not_limited_to_block_size(){
 let mut f=FileState::default();let out=f.prepare(&json!({"op":"list","path":"/missing","foreground":true,"confirmed":true}),0).unwrap();let mut b=id(f.task,0);wire::int(4,9,&mut b);response(&mut f,&out,7,b);assert_eq!(f.state,"failed");assert!(!f.requires_reconnect);
 let out=f.prepare(&json!({"op":"list","path":"/safe","foreground":true,"confirmed":true}),102).unwrap();let mut b=id(f.task,0);wire::int(4,1,&mut b);wire::bytes(2,b"/safe",&mut b);wire::bytes(3,&row(4,"a.bin","/safe/a.bin",1),&mut b);wire::bytes(99,&vec![42;70*1024],&mut b);response(&mut f,&out,7,b);assert_eq!(f.state,"complete");assert_eq!(f.entries.len(),1);
}
#[test]
fn mac_posix_paths_roots_and_traversal_guards(){
 assert!(mac_path("/").is_ok());assert!(mac_path("~/").is_ok());assert!(mac_path("~/Desktop/a b.txt").is_ok());assert!(mac_path("/Users/test/文档").is_ok());
 for p in ["../etc/passwd","/Users/../etc","~/../other","/./a","C:\\Users\\a","C:/Users/a","C:/","C:",":/","//Volumes/x","\\\\host\\share","~other/a","relative/a","/a/./b","/a/../b","/a:b","/a\\b","/a\0b"]{
  assert!(mac_path(p).is_err(),"{p:?} must be rejected");
 }
 assert_eq!(mac_join("/","a.txt").unwrap(),"/a.txt");
 assert_eq!(mac_join("~/Downloads/","a.txt").unwrap(),"~/Downloads/a.txt");
 assert_eq!(mac_join("~/Desktop","a:b.txt").unwrap_err(),"unsafe_remote_name");
 assert!(mac_join("~/../etc","a").is_err());
 assert!(mac_same_path("/","/"));assert!(mac_same_path("~/","~"));assert!(mac_same_path("~/Desktop/","~/Desktop"));assert!(!mac_same_path("~/desktop","~/Desktop"));

 let mut m=FileState::default();m.set_mac_posix(true);
 let out=m.prepare(&json!({"op":"list","path":"","foreground":true,"confirmed":true}),0).unwrap();
 assert_eq!(text(blob(blob(&out[0].data,21).unwrap(),8).and_then(|b|blob(b,10)).unwrap(),2).unwrap(),"~/");
 m.sent(out[0].request_id,true,1);
 let mut reply=id(m.task,0);wire::bytes(2,b"/Users/test",&mut reply);wire::int(4,1,&mut reply);
 wire::bytes(3,&row(0,".ssh","/Users/test/.ssh",0),&mut reply);
 wire::bytes(3,&row(4,"a.txt","/Users/test/a.txt",4),&mut reply);
 m.on_packet(FILE,&rpc(out[0].request_id,true,7,&reply),2).unwrap();
 assert_eq!(m.state,"complete");assert_eq!(m.listed,"/Users/test");assert_eq!(m.entries.len(),2);
 // Uploads accept a POSIX name and require the exact listed POSIX directory.
 let _=m.prepare(&json!({"op":"upload","directory":"/Users/test","name":"新 文件.txt","size":4,"modified":1,"foreground":true,"confirmed":true}),3).unwrap();
 assert_eq!(m.state,"upload_preflight");
 m.abort(4);m.cleanup=None;m.state="complete";
 assert_eq!(m.prepare(&json!({"op":"upload","directory":"/users/test","name":"b.txt","size":1,"modified":1,"foreground":true,"confirmed":true}),5).unwrap_err(),"upload_requires_listed_directory");
 // Traversal and Windows drive paths are rejected before any request is built.
 for p in ["/Users/test/../../etc","C:/Users/test","~/..","../x"]{
  assert!(m.prepare(&json!({"op":"list","path":p,"foreground":true,"confirmed":true}),6).is_err());
 }
 // Windows state machine keeps its drive-root behavior unchanged.
 let mut w=FileState::default();
 let out=w.prepare(&json!({"op":"list","path":"","foreground":true,"confirmed":true}),0).unwrap();
 assert_eq!(text(blob(blob(&out[0].data,21).unwrap(),8).and_then(|b|blob(b,10)).unwrap(),2).unwrap(),":/");
 assert_eq!(w.snapshot()["macPosix"],false);
}
#[test]
fn mac_tcc_permission_denial_is_terminal_and_recoverable_by_relisting(){
 let mut m=FileState::default();m.set_mac_posix(true);
 let out=m.prepare(&json!({"op":"list","path":"~/Library/Application Support","foreground":true,"confirmed":true}),0).unwrap();
 let mut b=id(m.task,0);wire::int(4,4,&mut b); // FT_PERMISSION=4
 m.sent(out[0].request_id,true,1);
 assert!(m.on_packet(FILE,&rpc(out[0].request_id,true,7,&b),2).unwrap().is_empty());
 assert_eq!(m.state,"failed");assert_eq!(m.snapshot()["error"],"remote_file_error_4");
 assert_eq!(m.snapshot()["requiresReconnect"],false);
 // TCC refusal is non-fatal to the session and never marks the file channel broken.
 assert!(m.prepare(&json!({"op":"list","path":"/","foreground":true,"confirmed":true}),3).is_ok());
 assert_eq!(m.state,"listing");
}
#[test]
fn mac_upload_preflight_accepts_home_expansion_but_not_other_directories(){
 assert!(!mac_upload_dir_match("~/","/Users/alice/Documents"));
 assert!(mac_upload_dir_match("~/Documents/Nested/","/Users/alice/Documents/Nested"));
 assert!(!mac_upload_dir_match("~/Documents/Nested/","/Users/alice/Documents"));
 assert!(!mac_upload_dir_match("~/","/Users/.."));
 assert!(mac_upload_dir_match("~/Downloads/","/Users/alice/Downloads/"));
 assert!(mac_upload_dir_match("~/","/Users/alice"));
 assert!(!mac_upload_dir_match("~/Downloads/","/Users/alice/other/Downloads/"));
 assert!(mac_upload_dir_match("/Users/alice/Downloads/","/Users/alice/Downloads"));
 assert!(!mac_upload_dir_match("~/Downloads/","/Users/bob/Documents/"));
 assert!(!mac_upload_dir_match("/Users/alice/Downloads/","/Users/bob/Downloads/"));
}

#[test]
fn mac_watch_revokes_file_sends_and_blocks_late_packets_until_cleanup_ack(){
 let mut f=downloading(4);f.set_mac_posix(true);
 let stale=f.reply(8,4,vec![]);
 block(&mut f,0,b"data");
 assert_eq!(f.read_chunk()["available"],true);
 let cancel=f.set_tools_blocked(true,211);
 assert!(stale.revoked.has_changed().unwrap());
 assert!(!f.tools_allowed());
 assert_eq!(f.read_chunk()["available"],false);
 let end=cancel.last().unwrap();
 assert!(!end.revoked.has_changed().unwrap());
 assert!(blob(blob(blob(&end.data,21).unwrap(),8).unwrap(),9).is_some());
 assert!(f.prepare(&json!({"op":"list","path":"/","confirmed":true,"foreground":true}),212).is_err());
 for ch in [FILE,CONTROL,TEXT]{
  assert!(f.on_packet(ch,&wire::envelope(1,26,&nested(1,b"/Users/test")),213).unwrap().is_empty());
  assert_eq!(f.snapshot()["remoteDownloadPath"],"");
 }
 let mut ack=id(f.task,1);wire::int(2,7,&mut ack);
 f.on_packet(FILE,&rpc(end.request_id,true,6,&ack),214).unwrap();
 f.set_tools_blocked(false,215);
 assert!(f.prepare(&json!({"op":"list","path":"/","confirmed":true,"foreground":true}),216).is_ok());
 assert!(stale.revoked.has_changed().unwrap());
}

#[test]
fn mac_rejects_misdirected_home_replies_unsafe_aliases_and_metadata(){
 let mut m=FileState::default();m.set_mac_posix(true);
 m.observe_metadata(&wire::envelope(1,26,&nested(1,b"C:\\Windows")));
 assert!(m.download_path.is_empty());
 for (kind,name,path,reported,ok) in [
  (4,"x","/Users/u/Docs/Sub/x","~/Docs/Sub",true),
  (4,"x","~/Docs/Sub/x","/Users/u/Docs/Sub",true),
  (4,"x","/Users/v/Docs/Sub/x","/Users/v/Docs/Sub",false),
  (5,"x","/etc/x","~/Docs/Sub",false),
  (2,"x","C:/x","~/Docs/Sub",false),
  (4,"..\\x","~/Docs/Sub/..\\x","~/Docs/Sub",false),
  (4,"x","/tmp/x","/tmp/",false),
  (4,"x","~/Docs/Sub/x","~/Docs/Sub",true)
 ]{
  let out=m.prepare(&json!({"op":"list","path":"~/Docs/Sub/","confirmed":true,"foreground":true}),1).unwrap();
  let mut b=id(m.task,0);wire::int(4,1,&mut b);wire::bytes(2,reported.as_bytes(),&mut b);
  wire::bytes(3,&row(kind,name,path,1),&mut b);response(&mut m,&out,7,b);
  assert_eq!(m.state=="complete",ok,"{path}");
 }
}
