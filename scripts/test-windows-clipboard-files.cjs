'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const vm=require('node:vm');
const {stripTypeScriptTypes}=require('node:module');
const {fixture,allowed,slice,read}=require('./macos-desktop-files-fixture.cjs');
const uri='file://docs/storage/Users/currentUser/demo.txt';
const data={getTag:()=>'',getMimeTypes:()=>['text/uri','text/plain'],hasType:()=>true,
  getRecordCount:()=>1,getRecord:()=>({mimeType:'text/uri',uri}),getPrimaryText:()=> 'file:///hidden'};
const inbox='D:/Received/';

test('Windows authorized paste and canvas drop use only the advertised drive and scoped queue',async()=>{
  const f=fixture({windows:true,inbox,data});
  const client=new f.AdvancedClient(async()=>assert.fail('unexpected text send'),()=>false,()=>true,()=>true);
  client.onFilePaste=b=>f.transfer(b).run();
  client.autoClipboardEnabled=true;
  await client.autoPushLocal();
  assert.equal(f.sent.length,0);
  assert.equal((await client.pushLocalClipboardNow()).ok,true);
  const records=[{getType:()=> 'general.file',uri}];
  assert.equal((await f.transfer(f.droppedFiles(records)).run()).ok,true);
  for(const source of ['paste','drop']){
    const commands=f.sent.filter(c=>c.op==='peer_files_prepare'&&c.event.desktopSource===source);
    assert.deepEqual(commands.map(c=>c.event.op),['list','upload','upload_chunk']);
    assert.equal(commands[0].event.path,'D:\\Received');
    assert.equal(commands[1].event.directory,'D:\\Received');
    assert.equal(commands[1].event.budget,128*1024*1024);
  }
  assert.doesNotMatch(JSON.stringify(f.sent),/file:|hidden|storage/);
  assert.match(read('RemoteDesktop.ets'),/\.allowDrop\(this.controlEnabled&&this.desktopDropEnabled\?\['general.file-uri','general.file','general.image','general.video','general.audio'\]/);
});

test('Windows refuses missing or unsafe metadata, invalid names and oversized uploads before send',async()=>{
  for(const bad of [undefined,'~/Downloads/',':/Default','C:relative','\\\\server\\share','C:/../x','D:/A:B','D:/A%2fb','C:/NUL']){
    const f=fixture({windows:true,inbox:bad});
    assert.equal((await f.transfer({source:'drop',items:[uri]}).run()).ok,false);
    assert.equal(f.local.length,0);
    assert.ok(!f.sent.some(c=>c.op==='peer_files_prepare'));
  }
  const f=fixture({windows:true,inbox,size:128*1024*1024+1});
  assert.equal((await f.transfer({source:'paste',items:[uri]}).run()).ok,false);
  assert.ok(!f.sent.some(c=>c.event.op==='upload'));
  assert.throws(()=>f.batchNames({source:'paste',items:[uri,uri.toUpperCase().replace('FILE://DOCS/','file://docs/')]},true));
  assert.throws(()=>f.batchNames({source:'drop',items:Array(9).fill(uri)},true));
});

test('Windows copy requires a confirmed version and a listed file before publishing a local URI',async()=>{
  const f=fixture({windows:true});
  const batch={source:'copy',version:88,items:['C:\\Docs\\a']};
  const calls=[];
  const client=new f.AdvancedClient(async c=>{
    calls.push(c.event.action);
    return JSON.stringify({format:'files',version:batch.version,paths:batch.items});
  },()=>false,()=>true,()=>true);
  client.onFilePaste=b=>f.transfer(b).run();
  await client.applyRemoteClipboard();
  assert.deepEqual(calls,['peek','applied']);
  assert.deepEqual(f.published,['a']);
  assert.equal(f.writes[0].property.shareOption,1);
  assert.equal(f.sent.find(c=>c.event.op==='list').event.path,'C:\\Docs');
  assert.ok(f.sent.every(c=>c.event.clipboardVersion===88));
  for(const bad of ['file:///C:/x','C:\\Docs\\..\\x','C:\\Docs\\a:ads','\\\\?\\C:\\Docs\\a']){
    assert.throws(()=>f.batchNames({...batch,items:[bad]},true));
  }
});

test('Windows desktop owner and room are checked on every bridge command',async()=>{
  const device={fields:{platform:1,status:'CONNECTED'}};
  const windows={macTarget:false,windowsTarget:true};
  for(const source of ['drop','copy','paste']){
    assert.ok(allowed(source,windows,device));
    for(const change of [{watch:true},{selected:'assistance'},{assistancePending:true},{desktopAccount:'other'},
      {desktopSlot:2},{dataOnly:true},{desktopDevice:'other'},{windowsTarget:false},{windowActive:false},{firstFrame:false}]){
      assert.ok(!allowed(source,{...windows,...change},device));
    }
  }
  const calls=[];
  const code='new class {'+slice('SessionClient.ets','  get desktopFileRevision()', '  private terminalPending:')+'}()';
  const model=vm.runInNewContext(stripTypeScriptTypes(code),{
    client:{activeSlot:()=>1,view:{accountIdentity:'owner',devices:[{...device,key:'device'}]}},
    invoke:async raw=>{calls.push(JSON.parse(raw));return '{}';}
  });
  Object.assign(model,{...windows,ownedMacDesktopActive:()=>false,desktopAccount:'owner',desktopSlot:1,desktopDevice:'device',
    selected:'device',foreground:true,windowActive:true,busy:true,controlOpen:true,firstFrame:true,controlEcho:true,
    peer:true,peerGeneration:3,filesReady:true,clipboardRevision:7,advancedPending:0,chain:Promise.resolve()});
  for(const op of ['peer_files_status','peer_files_prepare','peer_files_read']){
    await model.advancedCommand({op,event:{desktopSource:'copy',op:'status',clipboardRevision:7}});
  }
  assert.deepEqual(calls.map(c=>c.roomGeneration),[3,3,3]);
});

function virtualFixture(opts={}){
  let change=1;
  const f=fixture({windows:true,change:()=>change,beforeCommit:()=>{if(opts.localChange)change++;}});
  const calls=[];
  let stage='offer',view;
  const client=new f.AdvancedClient(async command=>{
    const e=command.event;
    calls.push(e);
    if(e.action==='peek'&&stage==='offer'){
      return JSON.stringify({version:7,format:'fgd_w',textBytes:3});
    }
    if(e.action==='confirm_virtual'){
      assert.equal(e.version,7);
      assert.equal(e.confirmed,true);
      stage='request';
      return '{"requested":true,"sent":true}';
    }
    if(e.action==='status'){
      if(opts.reason){return JSON.stringify({lastCase9:{kind:'file_contents',skip_reason:opts.reason,chunk:'fail'}});}
      if(stage==='request'){stage='received';return '{"receiving":true,"lastCase9":{"kind":"file_contents"}}';}
      if(opts.stale&&stage==='saving'){return '{"incomingVersion":9,"incomingFormat":"text"}';}
      return '{"incomingFormat":"file_contents","incomingVersion":8}';
    }
    if(e.action==='peek'){
      assert.equal(e.version,7);
      stage='saving';
      return JSON.stringify({version:8,format:'file_contents',textBytes:3,leaf:opts.leaf??'synthetic.bin',dataBase64:opts.payload??'YWJj'});
    }
    if(e.action==='discard'||e.action==='applied'){return '{}';}
    throw Error('unexpected virtual command');
  },()=>false,()=>true,()=>true);
  client.files.setContext({filesDir:'/sandbox'});
  client.files.setForeground(true);
  client.observe(v=>view=v);
  return {...f,client,calls,view:()=>view};
}

test('virtual Windows descriptors are private until manual consent and only verified bytes publish locally',async()=>{
  const f=virtualFixture();
  f.client.autoClipboardEnabled=true;
  await f.client.applyClipboard(true);
  assert.equal(f.view().virtualVersion,0);
  await f.client.confirmVirtualFile();
  assert.deepEqual(f.calls.map(e=>e.action),['peek']);
  await f.client.applyRemoteClipboard();
  assert.equal(f.view().virtualVersion,7);
  assert.equal(f.view().virtualBytes,3);
  assert.equal(f.local.length,0);
  await Promise.all([f.client.confirmVirtualFile(),f.client.confirmVirtualFile()]);
  assert.equal(f.calls.filter(e=>e.action==='confirm_virtual').length,1);
  assert.equal(f.calls.at(-1).action,'applied');
  assert.equal(f.calls.at(-1).version,8);
  assert.deepEqual(f.published,['synthetic.bin']);
  assert.equal(f.writes.length,1);
  assert.equal(f.writes[0].property.shareOption,1);
  assert.equal(f.writes[0].property.tag,'UUHarmony.remoteClipboard');
  assert.equal(f.view().writeOk,1);
  assert.doesNotMatch(JSON.stringify([f.calls,f.view()]),/synthetic|YWJj|sandbox/);
});

test('virtual Windows files reject cancel, stale versions, unsafe names and changed local clipboard',async()=>{
  const canceled=virtualFixture();
  await canceled.client.applyRemoteClipboard();
  await canceled.client.cancelVirtualFile();
  await canceled.client.confirmVirtualFile();
  assert.deepEqual(canceled.calls.map(e=>e.action),['peek','discard']);
  for(const opts of [{leaf:'../unsafe'},{leaf:'a:stream'},{leaf:'CON'},{leaf:'a\u0001b'},{payload:'YQ=='},
                     {stale:true},{localChange:true},{reason:'refused'},{reason:'contents_size'},{reason:'timeout'}]){
    const f=virtualFixture(opts);
    await f.client.applyRemoteClipboard();
    await f.client.confirmVirtualFile();
    assert.equal(f.view().writeOk,0);
    assert.equal(f.view().writeFail,1);
    assert.equal(f.writes.length,0);
    assert.ok(!f.published.some(Boolean));
    assert.ok(!f.calls.some(e=>e.action==='applied'));
    if(opts.reason==='refused'||opts.reason==='timeout'){assert.match(f.view().clipText,/索引或分块/);}
  }
});

test('virtual format diagnostics have fixed labels and actionable failure hints',()=>{
  const f=virtualFixture();
  f.client.observeListener({listening:true,persistent:true,case9Count:1,incomingAvailable:false,
    lastCase9:{kind:'fgd_w',formats:[
      {fmt_id:50123,field2:'fgd_w',field3:'absent',is_predefined_match:false},
      {fmt_id:50290,field2:'file_contents',field3:'private-marker',is_predefined_match:false}
    ],skip_reason:'index_unverified',chunk:'fail'}},f.client.listenEpoch);
  assert.match(f.view().clipText,/一次复制一个文件/);
  assert.match(f.view().clipStats,/field2 fgd_w/);
  assert.match(f.view().clipStats,/field2 file_contents/);
  assert.doesNotMatch(JSON.stringify(f.view()),/private-marker/);
});
