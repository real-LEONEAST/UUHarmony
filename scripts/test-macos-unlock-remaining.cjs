'use strict';
// Exercise the actual ArkTS guards without a live room or account.
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {stripTypeScriptTypes}=require('node:module');
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
const read=name=>fs.readFileSync(path.join(__dirname,'../entry/src/main/ets/pages',name+'.ets'),'utf8')
  .replace(/\r/g,'').replace(/^(import |export \{).*$/gm,'').replace(/^export /gm,'');
const slice=(src,start,end)=>{
  const a=src.indexOf(start),b=src.indexOf(end,a+1);
  assert.ok(a>=0&&b>a,start);
  return src.slice(a,b);
};
const client=read('SessionClient');
const methods=['get ownedMacToolsAllowed()','get separateWindowsAvailable()', 'private get dataOnly()'].map(key=>
  client.split('\n').find(line=>line.includes(key))).join('\n')+'\n'+
  slice(client,'  windowsUnlockAllowed()', '  async windowsUnlock(')+
  slice(client,'  async joinCatalogConfirmed(', '  async joinFilesConfirmed(')+
  slice(client,'  private async pollMulti(', '  async transferPrimary(')+
  slice(client,'  private macFilesForbidden(', '  async advancedCommand(');
const run=(src,env)=>vm.runInNewContext(stripTypeScriptTypes(src),env);
const device='a'.repeat(64),id='b'.repeat(64);
function room(change={},handler=()=>({})){
  const calls=[];
  const session=run('new class { '+methods+' }()',{
    invoke:async raw=>{const cmd=JSON.parse(raw);calls.push(cmd);return JSON.stringify(handler(cmd));},
    center:{multiDisplay(){}},hilog:{info(){}}
  });
  Object.assign(session,{generation:8,selected:device,epoch:8,macTarget:true,macTools:true,detailOwner:0,controlOpen:true,
    foreground:true,windowActive:true,controlEcho:true,peerGeneration:73,busy:true,chain:Promise.resolve(),
    isHarmonyTarget:()=>false,joinConfirmed:key=>calls.push({join:key}),...change});
  return {session,calls};
}
const forbidden=[{watch:true},{selected:'assistance'},{assistancePending:true},{macTools:false},{detailOwner:2}];

test('catalog-only joins allow discovery, deny launch and prevent role changes while queued',async()=>{
  for(const change of [{},...forbidden]){
    const {session,calls}=room({...change,busy:false});
    await session.joinCatalogConfirmed(session.selected);
    const allowed=!Object.keys(change).length;
    assert.equal(calls.length,allowed?1:0);
    assert.equal(!!session.catalogOnly,allowed);
    session.busy=true;
    const send=action=>session.catalogCommand({op:'peer_catalog',event:{action}});
    await send('scan');
    if(allowed) assert.equal(calls.at(-1).roomGeneration,73);
    await send('launch');
    const pending=send('icon');
    session.watch=true;
    await pending;
    assert.equal(calls.length,allowed?2:0);
    assert.equal(session.windowsUnlockAllowed(),false);
  }
});

function catalog(mode){
  let clock=0;
  const {session,calls}=room({},cmd=>{
    const e=cmd.event;
    if(e.action==='scan')return mode==='refused'?{error:'denied'}:{sent:true};
    if(e.action==='status'){
      if(mode==='silent')return {phase:'pending'};
      if(mode==='stale')session.generation++;
      return {phase:'ready',apps:mode==='empty'?[]:[{id,name:'应用'}],iconId:id,icon:'image'};
    }
    return {sent:mode!=='denyLaunch'};
  });
  const api=run(read('AppCatalog')+'\n({launchSelectedApp,readAppIcon})',
    {session,Date:{now:()=>clock},setTimeout:(f,ms)=>{clock+=ms;f();}});
  return {session,calls,api};
}
test('Mac current scan, icon and launch stay on the same desktop and handle negative results',async()=>{
  for(const [mode,expected] of [['ok',/请求已发送/],['silent',/未及时/],['empty',/为空/],
    ['refused',/拒绝/],['denyLaunch',/未接受/],['stale',/未及时|会话已结束/]]){
    const {session,calls,api}=catalog(mode);
    assert.match(await api.launchSelectedApp(id,()=>true),expected);
    assert.ok(calls.every(c=>c.op==='peer_catalog'&&c.roomGeneration===73));
    const launches=calls.filter(c=>c.event.action==='launch');
    assert.equal(launches.length,['ok','denyLaunch'].includes(mode)?1:0);
    if(launches.length)assert.deepEqual(launches[0].event,{action:'launch',id,confirmed:true});
    if(mode==='silent')assert.equal(calls.at(-1).event.action,'cancel_scan');
    if(mode==='ok')assert.equal(await api.readAppIcon(id,()=>true),'image');
    assert.equal(session.busy,true);
  }
});

function wallpaper(change={},response){
  const {session,calls}=room(change,cmd=>({request:{url:'local',headers:{},body:'',method:cmd.action==='select'?'PUT':'GET'}}));
  const sent=[];
  const http={RequestMethod:{PUT:'PUT',GET:'GET'},HttpDataType:{STRING:'string'},createHttp:()=>({
    request:async(url,options)=>{
      sent.push(options.method);
      const result=response?response(session):{code:0,data:{preset_config:[{preset_id:'8'}],custom_image:'https://res.netease.com/image'}};
      return {responseCode:200,result:JSON.stringify(result)};
    },destroy(){}
  })};
  const api=run(read('PrivacyPresets')+'\n'+read('PrivacyWallpapers')+'\nprivacyWallpaperApi',{session,http});
  return {api,calls,sent,session};
}
test('Mac wallpaper lists and selects only server presets or existing custom images, without unlock',async()=>{
  const {api,calls,sent,session}=wallpaper();
  const choices=(await api('list')).choices;
  assert.equal(choices.length,2);
  for(const choice of choices){
    const result=await api('select',choice);
    assert.equal(result.saved,true);
    assert.match(result.message,/已保存/);
  }
  assert.deepEqual(sent,['GET','PUT','PUT']);
  assert.deepEqual(calls.map(c=>[c.selectedType,c.presetId]),[['',''],['preset','8'],['custom','']]);
  assert.ok(calls.every(c=>c.op==='privacy_wallpaper_request'&&c.deviceKey===device&&c.roomGeneration===73));
  assert.equal(session.windowsUnlockAllowed(),false);
  for(const change of [{macTarget:false},{macTarget:false,harmonyDesktop:true}]){
    const other=wallpaper(change);
    await other.api('list');
    assert.deepEqual(other.sent,['GET']);
    assert.equal(other.calls[0].roomGeneration,undefined);
  }
});
test('wallpaper choice does not require or grant screen activation capability',async()=>{
  const enabled=[];
  const methods=slice(read('RemoteOperationsPanel'),'  private wallpaperSelectionAllowed()', '  aboutToAppear()');
  const panel=run('new class { '+methods+' }()', {privacyWallpaperApi:async()=>({saved:true,message:'已保存'})});
  const choice={key:'a',type:'preset'};
  Object.assign(panel,{securityReady:true,macTarget:true,ownedFilesAvailable:true,privacySupport:0,
    privacyRevision:0,route:'privacy',privacyChoices:[choice],onPrivacy:mode=>enabled.push(mode)});
  await panel.usePrivacyWallpaper(choice);
  assert.match(panel.privacyWallpaperHint,/已保存/);
  assert.deepEqual(enabled,[]);
  panel.privacySupport=1;
  await panel.usePrivacyWallpaper(choice);
  assert.deepEqual(enabled,[2]);
  panel.ownedFilesAvailable=false;
  assert.equal(panel.wallpaperSelectionAllowed(),false);
  panel.macTarget=false;
  panel.privacySupport=0;
  assert.equal(panel.wallpaperSelectionAllowed(),false);
});

test('wallpaper refuses stale, assist, watch and data rooms, handles server refusal without ending desktop',async()=>{
  for(const change of [...forbidden,{controlEcho:false},{catalogOnly:true},{peerGeneration:0},{foreground:false}]){
    const {api,calls,sent}=wallpaper(change);
    assert.match((await api('list')).message,/无法读取/);
    assert.equal(calls.length+sent.length,0);
  }
  const replaced=wallpaper();
  const pending=replaced.api('list');
  replaced.session.peerGeneration++;
  assert.match((await pending).message,/无法读取/);
  assert.equal(replaced.calls.length,0);
  const stale=wallpaper({},s=>{s.watch=true;return {code:0};});
  assert.match((await stale.api('list')).message,/变化/);
  for(const [code,expected] of [[1,/暂不可用/],[0,/未返回/]]){
    const {api,session}=wallpaper({},()=>({code}));
    assert.match((await api('list')).message,expected);
    assert.equal(session.busy,true);
  }
});

test('Mac multi-window and display commands are scoped, multi negotiation errors allow single retry',async()=>{
  for(const change of [{},...forbidden]){
    const {session}=room(change);
    const allowed=!Object.keys(change).length;
    assert.equal(session.separateWindowsAvailable,allowed);
    session.latestDisplay={screens:[{screenType:2,id:6}]};
    for(const event of [{action:'super_screen'},{action:'switch_screen',id:6},{action:'set_display_mode',dpiScale:150}]){
      assert.equal(session.advancedAllowed({op:'peer_advanced',event}),allowed);
    }
  }
  const {session}=room({multi:{poll:async()=>{},snapshot:()=>({error:'registration_ack_timeout'})}});
  await session.pollMulti();
  assert.match(session.lastFailure,/单窗口重试/);
  assert.equal(session.legacyRetryAvailable,true);
  assert.equal(session.busy,true);
  const opened=[];
  const state={rendererLimit:2,inventoryReceived:true,screens:[{id:6,screenType:2},{id:1,screenType:0,primary:true}],streams:[],currentReported:6};
  Object.assign(session,{primaryAttached:true,primaryScreen:-1,primarySlot:0,surface:'primary',detachedScreens:new Set(),
    privacyReplacement:()=>-1,multi:{poll:async()=>{},snapshot:()=>state,open:async id=>opened.push(id)}});
  await session.pollMulti();
  assert.deepEqual(opened,[1]);
});

test('late host refusals surface once per observed report and do not close the session',()=>{
  const messages=[],session={macTarget:true,busy:true};
  const ui=run('new class { '+slice(read('RemoteDesktop'),'  private notifyMacRejection(', '  private lockRoleAllowed(')+' }()', {session});
  Object.assign(ui,{visible:true,centerView:{},getUIContext:()=>({getPromptAction:()=>({showToast:o=>messages.push(o.message)})})});
  for(const action of [9,12,14,16,18,4]){
    const report={reportAction:action,reportRevision:messages.length+1};
    ui.notifyMacRejection(report);ui.centerView=report;ui.notifyMacRejection(report);
  }
  assert.equal(messages.length,6);
  assert.ok(messages.every(s=>s.includes('失败')));
  assert.equal(session.busy,true);
});
