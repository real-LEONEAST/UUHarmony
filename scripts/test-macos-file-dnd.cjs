'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const vm=require('node:vm');
const {stripTypeScriptTypes}=require('node:module');
const {fixture,allowed,read,slice}=require('./macos-desktop-files-fixture.cjs');
const uri='file://docs/storage/Users/currentUser/b';
const legacy=u=>({getType:()=> 'general.file',uri:u});
const modern=u=>({getType:()=> 'general.file-uri',getValue:()=>({uniformDataType:'general.file-uri',oriUri:u})});
const batch={source:'drop',items:[uri]};

test('B: ArkUI legacy and FileUri drops serialize through peer_files without URI or mapping data',async()=>{
  const f=fixture();
  const result=await f.transfer(f.droppedFiles([legacy(uri),modern(uri+'2')])).run();
  assert.equal(result.ok,true,result.message);
  assert.deepEqual(f.sent.filter(c=>c.op==='peer_files_prepare').map(c=>c.event.op),
    ['list','upload','upload_chunk','list','upload','upload_chunk']);
  assert.ok(f.sent.every(c=>c.op.startsWith('peer_files_')&&c.event.desktopSource==='drop'&&c.event.batchCount===2));
  assert.deepEqual(f.sent.filter(c=>c.event.op==='upload').map(c=>c.event.budget),[134217728,134217725]);
  assert.ok(!JSON.stringify(f.sent).includes('file://'));
  assert.equal(f.progress.length,2);
  assert.equal(f.closed.length,2);
  assert.equal(f.writes.length,0);
});

test('B: deny unsupported drag types, directories, URI traversal, excessive count and total bytes',async()=>{
  const f=fixture();
  assert.throws(()=>f.droppedFiles([{getType:()=> 'general.plain-text',uri}]));
  assert.throws(()=>fixture({sdk:12}).droppedFiles([modern(uri)]));
  for(const u of [uri+'/',uri+'/../x',uri+'/%2e%2e/x',uri+'/%252e%252E/x',uri+'/%5C/x',uri+'/%00',uri+'/C%3a/x',
    'file://app/private/a','file:///Users/mac/a']){
    assert.throws(()=>f.droppedFiles([legacy(u)]));
  }
  assert.throws(()=>f.droppedFiles(Array(9).fill(legacy(uri))),/count_limit/);
  const big=fixture({size:128*1024*1024+1});
  assert.match((await big.transfer(batch).run()).message,/128 MiB/);
  assert.ok(!big.sent.some(c=>c.event.op==='upload'));
  assert.equal(big.closed.length,1);
});

test('B: cancel after preflight prevents any file block, TCC remains nonfatal',async()=>{
  let transfer;
  const f=fixture({after:e=>{if(e.op==='upload')transfer.cancel();}});
  transfer=f.transfer(batch);
  assert.match((await transfer.run()).message,/已取消/);
  assert.equal(f.sent.at(-1).event.op,'cancel');
  assert.ok(!f.sent.some(c=>c.event.op==='upload_chunk'));
  const denied=fixture({tcc:true});
  assert.match((await denied.transfer(batch).run()).message,/TCC.*连接不会中断/);
  assert.equal(denied.local.length,0);
});

test('B: drop rejects assistance, watch, data-only, stale, offline, conflicting platforms and local devices',()=>{
  assert.ok(allowed('drop'));
  assert.ok(allowed('drop',{windowActive:false},{},true)); // stage a prompt, no file IO
  assert.ok(!allowed('drop',{windowActive:false}));
  for(const change of [{watch:true},{assistancePending:true},{selected:'assistance'},{dataOnly:true},{clipboardRevision:8},
    {desktopSlot:2},{macTools:false},{firstFrame:false},{macTarget:false},{filesReady:false}])assert.ok(!allowed('drop',change));
  for(const device of [{current:true},{fields:{platform:4,status:'DISCONNECTED'}},{fields:{platform:1,status:'CONNECTED'}}]){
    assert.ok(!allowed('drop',{},device));
  }
});

test('B: queued cancellation stops a pending upload chunk and does not cancel a separate file window',async()=>{
  let transfer;
  const f=fixture({beforeSend:e=>{if(e.op==='upload_chunk')transfer.cancel();}});
  transfer=f.transfer(batch);
  assert.match((await transfer.run()).message,/已取消/);
  assert.equal(f.sent.at(-1).event.op,'cancel');
  assert.ok(!f.sent.some(c=>c.event.op==='upload_chunk'));
  const busy=fixture({busy:true});
  assert.match((await busy.transfer(batch).run()).message,/通道正忙/);
  assert.deepEqual(busy.sent.map(c=>c.op),['peer_files_status']);
});

test('B: enter and leave release a held left button exactly once without cursor motion, pinch reset or side effects on unsupported platforms',()=>{
  const session={macTarget:true,generation:3,selected:'device'};
  const code=read('MobileInput.ts')+'\n'+read('HardwareInputModel.ts')+
    '\n({HardwareInput,ui:new class {'+slice('RemoteDesktop.ets','  private releaseDragButton()', '  private dropDesktopFiles(')+'}()})';
  const {HardwareInput,ui}=vm.runInNewContext(stripTypeScriptTypes(code),
    {session,DragBehavior:{COPY:0},DragResult:{DROP_ENABLED:3,DROP_DISABLED:4},setTimeout:()=>1,clearTimeout(){}});
  const events=[];
  ui.pointer=new HardwareInput(batch=>{events.push(...batch);return true;});
  ui.pointer.setGate(true,true,true);
  ui.motionOwner={release(){}};
  ui.desktopFileAllowed=()=>true;
  ui.pointer.mouse('down',1,.3,.4,true);
  ui.pointer.mouse('move',0,.5,.6,true);
  events.length=0;
  ui.enterFileDrag({setResult:r=>assert.equal(r,3)});
  ui.leaveFileDrag();
  assert.equal(ui.pointer.pressedCount(),0);
  assert.deepEqual(events.map(e=>e.action),['mouse_release']);
  session.macTarget=false;
  ui.pointer.mouse('down',1,.3,.4,true);
  ui.enterFileDrag({setResult:()=>assert.fail()});
  ui.leaveFileDrag();
  assert.equal(ui.pointer.pressedCount(),1);
  session.windowsTarget=true;session.windowsClipboardOwner=true;
  ui.enterFileDrag({setResult:r=>assert.equal(r,3)});
  ui.leaveFileDrag();
  assert.equal(ui.pointer.pressedCount(),0);
});

test('B: a stale drop cannot read the drag payload, a fresh drop requests copy and one confirmation',async()=>{
  const session={macTarget:true,generation:3,selected:'device'};
  const f=fixture(),results=[],batches=[];
  const code='new class {'+slice('RemoteDesktop.ets','  private enterFileDrag(', '  private physicalMouse(')+'}()';
  const ui=vm.runInNewContext(stripTypeScriptTypes(code),{session,Error,droppedFiles:f.droppedFiles,macFileMessage:f.macFileMessage,
    DragBehavior:{COPY:2},DragResult:{DROP_ENABLED:3,DROP_DISABLED:4,DRAG_FAILED:1,DRAG_SUCCESSFUL:0}});
  let reads=0;
  ui.desktopFileAllowed=()=>true;
  ui.releaseDragButton=()=>{};
  ui.confirmDesktopFiles=async b=>{batches.push(b);return {message:'ok'};};
  const event={getData:()=>{reads++;return {getRecords:()=>[legacy(uri)]};},setResult:r=>results.push(r)};
  ui.enterFileDrag(event);
  session.generation++;
  ui.dropDesktopFiles(event);
  assert.equal(reads,0);
  ui.enterFileDrag(event);
  ui.dropDesktopFiles(event);
  assert.equal(event.dragBehavior,2);
  assert.deepEqual(results,[3,1,3,0]);
  assert.equal(reads,1);
  assert.equal(batches.length,1);
  assert.equal(batches[0].source,'drop');
  assert.equal(ui.dragRoom,-1);
});

test('B: missing leave after drag cancel does not swallow hover or a non-left release',()=>{
  const session={macTarget:true,generation:3,selected:'device',desktopFileRevision:6};
  const code='new class {'+slice('RemoteDesktop.ets','  private enterFileDrag(', '  private physicalPoint(')+'}()';
  const ui=vm.runInNewContext(stripTypeScriptTypes(code),{session,Error,pcHost:{supported:false},deviceInfo:{sdkApiVersion:26},
    MouseAction:{Press:1,Move:2,Release:3},MouseButton:{Left:1,Right:2},TouchMode:{Tablet:9},SourceType:{Mouse:1},
    DragBehavior:{COPY:2},DragResult:{DROP_ENABLED:3,DROP_DISABLED:4,DRAG_FAILED:1},macFileMessage:()=>''});
  const events=[];
  Object.assign(ui,{desktopFileAllowed:()=>true,releaseDragButton(){},hardwareGates(){},
    physicalPoint:(x,y)=>({x,y,inside:true}),motionOwner:{permits:()=>true,release(){}},
    pointer:{mouse:(...args)=>events.push(args),pressedCount:()=>0}});
  const drag={setResult(){},getData:()=>assert.fail('stale drag must not be read')};
  const move={action:2,source:1,x:.25,y:.75,button:0,stopPropagation(){}};
  ui.enterFileDrag(drag);
  ui.physicalMouse({...move,pressedButtons:[1]});
  assert.deepEqual(events,[]);
  ui.physicalMouse({...move,pressedButtons:[]});
  assert.equal(ui.dragRoom,-1);
  assert.deepEqual(events[0],['move',0,.25,.75,true]);
  ui.enterFileDrag(drag);
  ui.physicalMouse({...move,action:3,button:2});
  assert.deepEqual(events[1],['up',2,.25,.75,true]);
  ui.enterFileDrag(drag);
  session.desktopFileRevision++;
  ui.dropDesktopFiles(drag);
  assert.equal(ui.dragRoom,-1);
});

test('B: reject special files without waiting for a FIFO and stop at the aggregate budget',async()=>{
  const special=fixture({special:true});
  assert.equal((await special.transfer(batch).run()).ok,false);
  assert.equal(special.local[0].mode,7);
  assert.equal(special.closed.length,1);
  assert.ok(!special.sent.some(c=>c.event.op==='upload'));
  const big=fixture({size:65*1024*1024});
  const result=await big.transfer({source:'drop',items:[uri,uri+'2']}).run();
  assert.equal(result.ok,false);
  assert.match(result.message,/128 MiB/);
  assert.equal(big.sent.filter(c=>c.event.op==='upload').length,1);
  assert.equal(big.closed.length,2);
});

test('B: focus loss in native prepare exposes only the generation for scoped cleanup',async()=>{
  const code='new class {'+slice('SessionClient.ets','  get desktopFileRevision()', '  private terminalPending:')+'}()';
  const calls=[];
  const model=vm.runInNewContext(stripTypeScriptTypes(code),{
    client:{activeSlot:()=>1,view:{accountIdentity:'owner'}},invoke:async raw=>{
      calls.push(JSON.parse(raw));
      model.windowActive=false;
      return JSON.stringify({state:'upload_preflight',generation:18,entries:[{name:'private'}]});
    }
  });
  Object.assign(model,{ownedMacDesktopActive:()=>true,desktopAccount:'owner',ownedMacToolsAllowed:true,
    desktopSlot:1,desktopDevice:'device',selected:'device',macTarget:true,foreground:true,windowActive:true,busy:true,controlOpen:true,firstFrame:true,
    peer:true,peerGeneration:3,filesReady:true,clipboardRevision:7,advancedPending:0,chain:Promise.resolve()});
  const command={op:'peer_files_prepare',event:{desktopSource:'drop',op:'upload',clipboardRevision:7}};
  const result=JSON.parse(await model.advancedCommand(command));
  assert.deepEqual(result,{state:'canceled',generation:18,error:'session_changed'});
  model.advancedPending=8;
  await model.advancedCommand({...command,event:{...command.event,op:'cancel',generation:result.generation}});
  assert.equal(calls.length,2);
  assert.equal(calls[1].event.op,'cancel');
  assert.equal(calls[1].event.generation,18);
  assert.equal(calls[1].roomGeneration,3);
});
