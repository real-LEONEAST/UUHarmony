'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {fixture,allowed}=require('./macos-desktop-files-fixture.cjs');
const uri='file://docs/storage/Users/currentUser/a';
const copy={source:'copy',version:19,items:['/Users/m/Downloads/a']};
const data=uris=>({getTag:()=>'',getMimeTypes:()=>['text/uri','text/plain'],hasType:()=>true,getRecordCount:()=>uris.length,getRecord:i=>({mimeType:'text/uri',uri:uris[i]}),
  getPrimaryText:()=> 'text fallback'});

test('A: PasteButton handles only granted URIs, never a path from text or automatic sync',async()=>{
  const f=fixture({data:data([uri])}),calls=[];
  const client=new f.AdvancedClient(async c=>{calls.push(c);return '{}';},()=>true);
  client.onFilePaste=b=>f.transfer(b).run();
  client.autoClipboardEnabled=true;
  await client.autoPushLocal();
  assert.equal(f.sent.length,0);
  const result=await client.pushLocalClipboardNow();
  assert.equal(result.ok,true,result.message);
  assert.equal(calls.length,0);
  assert.equal(f.local[0].mode,7);
  assert.deepEqual(f.sent.filter(c=>c.op==='peer_files_prepare').map(c=>c.event.op),['list','upload','upload_chunk']);
  assert.ok(f.sent.every(c=>c.event.desktopSource==='paste'&&c.event.clipboardRevision===7));
  assert.ok(!JSON.stringify(f.sent).includes('file://'));
});

test('A: URI traversal, unsafe authority, aggregate size, count and TCC fail closed',async()=>{
  const f=fixture();
  for(const u of ['file:///private/a','file://docs/a/%2e%2e/b','file://docs/%2fabc','file://docs/a%00','https://abc/a']){
    assert.throws(()=>f.pastedFiles(data([u])));
  }
  assert.throws(()=>f.pastedFiles(data(Array(9).fill(uri))),/count_limit/);
  assert.throws(()=>f.batchNames({...copy,items:['/Users/m/../a']}));
  const big=fixture({size:128*1024*1024+1});
  assert.match((await big.transfer(copy).run()).message,/128 MiB/);
  assert.equal(big.local.length,0);
  const denied=fixture({tcc:true});
  assert.match((await denied.transfer(copy).run()).message,/TCC.*连接不会中断/);
  assert.equal(denied.writes.length,0);
});

test('A: remote file copy is manual, publishes local URI only after exclusive save, then ACKs',async()=>{
  const f=fixture(), calls=[];
  const client=new f.AdvancedClient(async c=>{
    calls.push(c.event.action);
    if(c.event.action==='applied')assert.equal(f.writes.length,1);
    return JSON.stringify({format:'files',paths:copy.items,version:19});
  },()=>true);
  client.onFilePaste=b=>f.transfer(b).run();
  client.autoClipboardEnabled=true;
  await client.applyClipboard(true);
  assert.equal(f.sent.length,0);
  await client.applyRemoteClipboard();
  assert.deepEqual(calls,['peek','peek','applied']);
  assert.deepEqual(f.published,['a']);
  assert.equal(f.writes[0].values[0],'file://app/app/received/a');
  assert.equal(f.writes[0].property.shareOption,1);
  assert.equal(f.sent.at(-1).op,'peer_files_status');
  const read=f.sent.find(c=>c.op==='peer_files_read').event;
  assert.ok(read.task>0&&read.generation>0);
  assert.ok(f.sent.every(c=>c.event.clipboardVersion===19));
});

test('A: revoked while fsync is pending cleans partial file and never writes system clipboard',async()=>{
  let active=true;
  const f=fixture({valid:()=>active,beforeCommit:()=>{active=false;}});
  assert.equal((await f.transfer(copy).run()).ok,false);
  assert.deepEqual(f.published,[undefined]);
  assert.equal(f.writes.length,0);
  assert.equal(f.sent.at(-1).event.op,'cancel');
  assert.ok(!f.sent.some(c=>c.event.op==='download_saved'));
});

test('A: ownership, roles, generation and Windows text fallback stay isolated',async()=>{
  for(const source of ['copy','paste']){
    assert.ok(allowed(source));
    for(const change of [{watch:true},{assistancePending:true},{selected:'assistance'},{dataOnly:true},{clipboardRevision:8},
      {desktopSlot:2},{desktopDevice:'other'},{desktopAccount:'replacement'},{windowActive:false},{macTools:false},{macTarget:false}])assert.ok(!allowed(source,change));
    assert.ok(!allowed(source,{}, {current:true}));
  }
  const f=fixture({data:data([uri])}), calls=[];
  const windows=new f.AdvancedClient(async c=>{calls.push(c.event);return '{"sent":true}';},()=>false);
  assert.equal((await windows.pushLocalClipboardNow()).ok,true);
  assert.equal(calls[0].text,'text fallback');
  assert.equal(f.sent.length,0);
});

test('A: pasteboard publication failure never acknowledges the Mac copy',async()=>{
  const f=fixture({failPublish:true}),calls=[];
  const client=new f.AdvancedClient(async c=>{
    calls.push(c.event.action);
    return JSON.stringify({format:'files',paths:copy.items,version:19});
  },()=>true);
  client.onFilePaste=b=>f.transfer(b).run();
  await client.applyRemoteClipboard();
  assert.deepEqual(f.published,['a']);
  assert.deepEqual(calls,['peek']);
  assert.match(client.view.clipText,/未能写入系统剪贴板/);
});

test('A: a busy shared queue is never canceled by a clipboard attempt',async()=>{
  const f=fixture({busy:true});
  assert.match((await f.transfer(copy).run()).message,/通道正忙/);
  assert.deepEqual(f.sent.map(c=>c.op),['peer_files_status']);
  assert.equal(f.local.length,0);
});

test('A: version revoked at fsync or after local commit cannot publish a stale URI',async()=>{
  for(const atCommit of [true,false]){
    let revoking=false;
    const f=fixture({beforeCommit(){revoking=atCommit;},after(e){if(e.op==='download_saved')revoking=true;},
      status(s,e){if(revoking){assert.equal(e.clipboardVersion,19);return {error:'stale_clipboard_command'};}}});
    const result=await f.transfer(copy).run();
    assert.equal(result.ok,false);
    assert.deepEqual(f.published,[atCommit?undefined:'a']);
    assert.equal(f.writes.length,0);
    assert.equal(f.sent.at(-1).event.op,'cancel');
  }
});

test('A: losing manual Mac clipboard context synchronously revokes the native window once',async()=>{
  const f=fixture(),actions=[];
  const client=new f.AdvancedClient(async c=>{actions.push(c.event.action);return '{}';},()=>true);
  await client.listenClipboard();
  client.setAutoClipboardContext(false,false);
  client.setAutoClipboardContext(false,false);
  assert.deepEqual(actions,['listen','disable']);
});

test('A: automatic text sync can supersede an ignored file offer only after a new local copy',async()=>{
  let local='old';
  const f=fixture({data:{getTag:()=>'',getRecordCount:()=>1,getMimeTypes:()=>['text/plain'],
    hasType:t=>t==='text/plain',getPrimaryText:()=>local}}),sent=[];
  const client=new f.AdvancedClient(async c=>{
    if(c.event.action==='send')sent.push(c.event.text);
    return JSON.stringify({incomingAvailable:true,incomingFormat:'files',incomingVersion:12,persistent:true});
  },()=>true);
  client.autoClipboardEnabled=true;
  for(const s of ['old','old','new']){
    local=s;client.autoLastRead=0;await client.autoTick();
  }
  assert.deepEqual(sent,['new']);
  assert.equal(f.writes.length,0);
});

test('A: a file URI as the text alternative is never mirrored to a non-Mac target',async()=>{
  const f=fixture({data:{...data([uri]),getPrimaryText:()=> 'file:///Users/m/Downloads/a'}}),calls=[];
  const client=new f.AdvancedClient(async c=>{calls.push(c);return '{}';},()=>false);
  client.autoClipboardEnabled=true;
  await client.autoPushLocal();
  await client.captureLocalClipboard();
  assert.equal(client.view.clipHasDraft,false);
  assert.equal((await client.pushLocalClipboardNow()).ok,false);
  assert.deepEqual(calls,[]);
});

test('A: cancel reaches FILE once while a local fsync is still blocked',async()=>{
  let release,started;
  const writing=new Promise(resolve=>{started=resolve;});
  const f=fixture({beforeCommit:()=>new Promise(resolve=>{release=resolve;started();})});
  const job=f.transfer(copy);
  const running=job.run();
  await writing;
  job.cancel();job.cancel();
  assert.equal(f.sent.at(-1).event.op,'cancel');
  release();
  assert.equal((await running).ok,false);
  assert.equal(f.sent.filter(c=>c.event.op==='cancel').length,1);
  assert.deepEqual(f.published,[undefined]);
  assert.deepEqual(f.writes,[]);
});
