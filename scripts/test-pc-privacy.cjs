'use strict';
const assert = require('node:assert/strict');
const {test} = require('node:test');
const {stripTypeScriptTypes} = require('node:module');
const vm = require('node:vm');
const read = file => require('node:fs').readFileSync(require('node:path').join(__dirname,'..',file),'utf8');
const source = read('entry/src/main/ets/pc/PcPrivacy.ets').replace(/^import .*$/gm,'').replace('export const','const');
const code = stripTypeScriptTypes(source+'\npcPrivacy');
const settle = () => new Promise(resolve => setImmediate(resolve));
function setup(store = new Map(), options = {}) {
  const calls = [], timers = new Map(), events = {};
  const state = { ticket: 5, generation: 17, calls, timers, events, store };
  const host = {
    saverRevision:()=>state.revision??0, privacyTicket: () => state.ticket, captureGeneration: () => state.generation,
    privacyResult(ticket,mode) { calls.push(`ack:${ticket}:${mode}`); return ticket===state.ticket?0:-1; },
    privacyWindow(mask,generation) { calls.push(`filter:${mask}:${generation}`); return mask && options.reject ? -1 : 0; }
  };
  const api = vm.runInNewContext(code, {
    setTimeout(fn,ms) { timers.set(ms,fn); return ms; }, clearTimeout: id => timers.delete(id),
    AppStorage:{setOrCreate(key,url){state.image=url;}},
    display:{getDisplayByIdSync:()=>({densityPixels:2,width:2000,height:1200})},
    KeyCode:{KEYCODE_CTRL_LEFT:1,KEYCODE_ALT_LEFT:2,KEYCODE_SHIFT_LEFT:3,KEYCODE_ESCAPE:4},
    inputConsumer:{on(type,keys,fn){if(options.occupied)throw Error();events.hotkey=fn;state.keys=keys;calls.push('register');},
      off(type,keys,fn){assert.equal(fn,events.hotkey);delete events.hotkey;calls.push('unregister');}},
    pointer:{isPointerVisibleSync:()=>options.visible??true,setPointerVisibleSync(v){calls.push('pointer:'+v);}},
    window:{ MaximizePresentation:{ENTER_IMMERSIVE:2,ENTER_IMMERSIVE_DISABLE_TITLE_AND_DOCK_HOVER:3},WindowEventType:{WINDOW_ACTIVE:2,WINDOW_HIDDEN:4,WINDOW_DESTROYED:7} },
    hilog:{warn(){},error(){}}
  });
  const mask = { setWindowFocusable(){},setWindowTouchable(){},setWindowTopmost(v){calls.push('pin:'+v);},
    getWindowProperties:()=>({id:41,displayId:0,focusable:false,touchable:!!options.touch,windowRect:{width:options.small?900:2000,height:1200}}),
    getUIContext:()=>({runScopedTask:fn=>fn()}),
    maximize(mode){state.presentation=mode;calls.push('maximize');},setWindowDecorVisible(){},isWindowShowing:()=>!options.hidden,on(name,fn){events[name]=fn;},
    minimize(){calls.push('minimize');} };
  const stage = {getMainWindowSync:()=>mask,loadContent(){calls.push('mask');}};
  let retries = 0;
  const ctx = {async terminateSelf(){calls.push('close');if(options.retry && !retries++)throw Error();}};
  api.attach({abilityInfo:{bundleName:'test'},async startAbility(want){state.lease=want.parameters.lease;calls.push('start');}},host,
    {getSync:(key,def)=>store.get(key)??def,putSync:(key,v)=>store.set(key,v),flush:async()=>{}},options.loadImage);
  return Object.assign(state,{api,sync:(ticket,owner='a')=>{state.ticket=ticket;api.sync(owner,0);},open:()=>api.open(state.lease,ctx,stage)});
}
test('default off, manual on, disconnect, reconnect, account isolation and explicit off',async()=>{
  const s=setup();s.sync(5);await settle();assert.deepEqual(s.calls,['ack:5:1']);
  s.sync(11);await s.open();assert.deepEqual(s.calls.slice(1),['start','pin:true','filter:41:17','register','mask','maximize','pointer:false','ack:11:3']);
  assert.equal(s.timers.size,0);assert.equal(s.store.get('blackMask.a'),true);
  s.sync(11);assert.equal(s.calls.at(-1),'ack:11:3');s.sync(12);await settle();
  assert.deepEqual(s.calls.slice(-4),['unregister','pointer:true','close','filter:0:17']);assert.equal(s.store.get('blackMask.a'),true);
  const other=setup(s.store);other.sync(5,'b');await settle();assert.deepEqual(other.calls,['ack:5:1']);
  const next=setup(s.store);next.sync(5);await next.open();assert.equal(next.calls.at(-1),'ack:5:3');
  next.sync(10);await settle();assert.equal(next.calls.at(-1),'ack:10:1');assert.equal(s.store.get('blackMask.a'),false);
});
test('local exit cancels the saved setting and retries termination',async()=>{
  const s=setup(new Map(),{retry:true,visible:false});s.sync(7);await s.open();
  assert.deepEqual([...s.keys.preKeys],[1,2,3]);assert.equal(s.keys.finalKey,4);assert.equal(s.keys.isRepeat,false);
  s.events.hotkey();await settle();s.sync(7);
  assert.deepEqual(s.calls.slice(-7),['unregister','pointer:false','close','minimize','close','filter:0:17','ack:7:1']);
  assert.equal(s.store.get('blackMask.a'),false);
});
test('maximize resolves before the compositor publishes fullscreen bounds',async()=>{
  const opts={small:true},s=setup(new Map(),opts);
  s.sync(7);const pending=s.open();await settle();
  assert.equal(s.presentation,2,'remote pointer must still trigger Dock hover');
  assert.equal(s.calls.at(-1),'maximize');assert.equal(s.store.size,0);
  opts.small=false;s.timers.get(50)();await pending;
  assert.equal(s.calls.at(-1),'ack:7:3');
});
test('reject failed exclusion, click interception, partial coverage or missing emergency control',async()=>{
  for (const [opts,step] of [[{reject:true},115],[{touch:true},113],[{small:true},120],[{hidden:true},120],[{occupied:true},116]]) {
    const s=setup(new Map(),opts);s.sync(7);const pending=s.open();await settle();
    for(let i=0;i<30 && s.timers.has(50);i++){
      const tick=s.timers.get(50);s.timers.delete(50);tick();await settle();
    }
    await pending;await settle();
    assert.ok(s.calls.includes('ack:7:-'+step));assert.ok(s.calls.includes('close'));assert.equal(s.store.size,0);
    if(opts.reject||opts.touch||opts.occupied)assert.ok(!s.calls.includes('mask'));
    assert.equal(s.events.hotkey,undefined);
  }
});
test('expired launches, focus theft, capture recreation and stale window callbacks',async()=>{
  const s=setup();s.sync(7);s.timers.get(6000)();await s.open();assert.ok(!s.calls.includes('mask'));
  s.sync(11);await s.open();const old=s.events.windowEvent,stale=s.events.hotkey;old(2);await settle();assert.equal(s.calls.at(-1),'filter:0:17');
  s.sync(15);await s.open();old(7);stale();assert.equal(s.calls.at(-1),'ack:15:3');
  s.generation++;s.sync(15);await settle();assert.equal(s.calls.at(-1),'filter:0:17');
});
test('Harmony desktop uses PC preference only and does not renegotiate video',async()=>{
  const desktop=read('entry/src/main/ets/pages/RemoteDesktop.ets');const sent=[];
  const ui=vm.runInNewContext(stripTypeScriptTypes(`new class { ${desktop.slice(desktop.indexOf('private async applyPrivacy('),desktop.indexOf('private privacyStatus('))} }()`),{
    session:{selected:'pc',generation:1,harmonyDesktop:true},center:{apply:async event=>{sent.push(event.value);return true;}}
  });
  ui.privacyRequestId=0;ui.preferences={saveDevicePrivacy:()=>assert.fail('phone preference')};
  ui.restoreRememberedPrivacy();await ui.applyPrivacy(2,'pc',1,true);await ui.applyPrivacy(1,'pc',1,true);assert.deepEqual(sent,[2,1]);
});

const presets = vm.runInNewContext(stripTypeScriptTypes(
  read('entry/src/main/ets/pages/PrivacyPresets.ets').replace(/^export /gm,'')+'\n({saverImage,saverChoices})'));
test('official IDs including numeric zero, pure black by default, safe URL renewal',()=>{
  const rows=presets.saverChoices({});
  assert.equal(rows.length,15);
  assert.equal(rows.filter(x=>x.selected).length,1);
  assert.equal(rows.find(x=>x.selected).key,'9');
  for(let id=0;id<15;id++){
    const data={selected_type:'preset',selected_preset_id:id};
    const row=presets.saverChoices(data).find(x=>x.selected);
    assert.equal(row.key,String(id));
    assert.equal(row.url,presets.saverImage(data));
    if(id===9)assert.equal(row.url,'');
    else assert.match(row.url,/^https:\/\/(nemu|nrd-file)\.fp\.ps\.netease\.com\/file\//);
  }
  for(const data of [{},{selected_type:'custom'},{selected_type:'preset',selected_preset_id:'999'}]){
    assert.equal(presets.saverImage(data),'');
  }
  const image={url:'file:///bad'};
  const data={selected_type:'preset',selected_preset_id:'0',preset_config:[{preset_id:'0',locales:{default:{image}}}]};
  assert.equal(presets.saverImage(data),rows.find(x=>x.key==='0').url);
  image.url='https://nemu.fp.ps.netease.com/file/new';
  assert.equal(presets.saverImage(data),image.url);
});
test('refresh in place ignores stale replies, errors and images arriving after disconnect',async()=>{
  const jobs=[];
  const s=setup(new Map(),{loadImage:owner=>new Promise((resolve,reject)=>jobs.push({owner,resolve,reject}))});
  s.sync(7);await s.open();assert.equal(s.image,'');assert.equal(jobs[0].owner,'a');
  s.revision=1;s.sync(7);jobs[1].resolve('new');await settle();
  jobs[0].resolve('late');await settle();assert.equal(s.image,'new');
  s.sync(11);jobs[2].reject(Error());await settle();assert.equal(s.image,'');
  s.sync(15);s.sync(16);jobs[3].resolve('stale');await settle();assert.equal(s.image,'');
  assert.equal(s.calls.filter(x=>x==='start').length,1);
});
test('PC requests only its own detail and clears request headers after HTTP errors',async()=>{
  const auth=read('entry/src/main/ets/pages/AuthClient.ets');
  const method=auth.slice(auth.indexOf('async hostSaverImage('),auth.indexOf('private command(c:'));
  let status=200,destroyed=0,req;
  const task={request:async()=>({responseCode:status,result:JSON.stringify({code:0,data:{selected_type:'preset',selected_preset_id:'10'}})}),destroy(){destroyed++;}};
  const api=vm.runInNewContext(stripTypeScriptTypes('new class { '+method+' }()'),{
    saverImage:presets.saverImage,http:{createHttp:()=>task,RequestMethod:{GET:1},HttpDataType:{STRING:1}}
  });
  api.command=async cmd=>{
    assert.equal(cmd.op,'host_saver_detail');assert.equal(cmd.owner,'owner');
    req={url:'https://example.invalid',headers:{test:'stub'}};
    return {request:req};
  };
  assert.equal(await api.hostSaverImage('owner'),presets.saverChoices({}).find(x=>x.key==='10').url);
  assert.equal(Object.keys(req.headers).length,0);
  status=403;assert.equal(await api.hostSaverImage('owner'),'');
  assert.equal(Object.keys(req.headers).length,0);assert.equal(destroyed,2);
});
