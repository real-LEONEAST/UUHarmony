// Run the actual account preferences, login router and PC host service without a device.
const {test} = require('node:test');
const assert = require('node:assert/strict');
const {stripTypeScriptTypes} = require('node:module');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = file => fs.readFileSync(path.join(__dirname,'../entry/src/main/ets',file),'utf8')
  .replace(/^import .*$/gm,'').replace(/^export /gm,'')
  // strip-only TypeScript cannot erase enums; the members are plain numbers.
  .replace(/enum ShareQuality \{[\s\S]*?\}/,'const ShareQuality={Original:0,Smooth:1,Balanced:2,High:3};');
const tick = () => new Promise(resolve=>setImmediate(resolve));
function setup(store=new Map(), extra={}) {
  const prefs={getSync:(k,f)=>store.has(k)?store.get(k):f,putSync:(k,v)=>store.set(k,v),flush:async()=>{}};
  const code=['pages/AccountMeta.ets','pages/AuthClient.ets','pc/PcHostModel.ets','pc/PcPrivacy.ets','pc/PcHostService.ets']
    .map(source).join('\n')+'\naccountMeta.attach({}); client.restoreSlots(accountMeta.slotCount()); ({client,accountMeta,pcHost,emptyView})';
  const api=vm.runInNewContext(stripTypeScriptTypes(code),{
    KeyCode:{},deviceInfo:{deviceType:'2in1'},preferences:{getPreferencesSync:()=>prefs},ownsLegacyData:()=>false,
    hilog:{info(){},warn(){}},session:{busy:false,isClosing:false},setTimeout,clearTimeout,...extra
  });
  const bound=[];
  const {client,pcHost}=api;
  for(let i=0;i<2;i++){
    const slot=client.slotClient(i);
    slot.view={...api.emptyView(),state:'signed_in',loggedIn:true,wallpaperAccountKey:String(i).repeat(64)};
  }
  pcHost.native={bindSharedAccount(slot){bound.push(slot);return 0;},configureDisplay:()=>0,startHost:()=>0,
    stopAsync:async()=>0,clearSharedAccount:()=>0,getState:()=>({serverRunning:false})};
  pcHost.view.selectedDisplay=1;
  pcHost.view.displays=[{id:1,width:1600,height:900}];
  pcHost.refreshDisplays=async()=>{};
  pcHost.store=prefs;
  return {...api,bound};
}

test('host follows the default only, never the selected account or list filter',async()=>{
  const values=new Map();
  const {client,pcHost,accountMeta,bound}=setup(values);
  const off=pcHost.observeHostAccount();
  await tick();
  client.activate(1);
  accountMeta.rememberSelection(1);
  accountMeta.setFilterAllAccounts(false);
  assert.equal(pcHost.hostClient.slot,0);
  await pcHost.start();
  assert.deepEqual(bound,[0]);
  client.activate(0);client.activate(1);
  assert.equal(pcHost.view.phase,'waiting');
  assert.equal(pcHost.syncAccount(),false);
  assert.equal(pcHost.shareOwner,'0'.repeat(64));
  await pcHost.stop();
  client.activate(0);accountMeta.rememberSelection(0);
  accountMeta.setDefaultSlot(1);
  await tick();
  assert.equal(client.activeSlot(),0);
  assert.equal(pcHost.shareOwner,'1'.repeat(64));
  assert.deepEqual(bound,[0]);
  await pcHost.start();
  assert.deepEqual(bound,[0,1]);
  client.slotClient(0).show(client.viewSlot(0));
  assert.equal(pcHost.view.phase,'waiting');
  client.slotClient(1).show({...client.viewSlot(1),loggedIn:false});
  await tick();
  assert.equal(pcHost.view.phase,'idle');
  assert.equal(pcHost.canStart,false);
  off();
  const restored=setup(values).accountMeta;
  assert.equal(restored.selectedSlot(),0);
  assert.equal(restored.defaultSlot(),1);
  assert.equal(restored.filterAllAccounts(),false);
});

test('additional slots are restored independently and can own the host',async()=>{
  const store=new Map();
  const {client,accountMeta,pcHost,emptyView}=setup(store);
  const off=pcHost.observeHostAccount();
  assert.equal(await accountMeta.reserveSlot(2),true);
  client.restoreSlots(accountMeta.slotCount());
  client.slotClient(2).show({...emptyView(),loggedIn:true,wallpaperAccountKey:'c'.repeat(64)});
  accountMeta.setDefaultSlot(2);
  accountMeta.rememberSelection(1);
  await tick();
  assert.equal(pcHost.hostClient.slot,2);
  assert.equal(pcHost.shareOwner,'c'.repeat(64));
  off();
  const next=setup(store);
  assert.equal(next.client.slotCount(),3);
  assert.equal(next.accountMeta.defaultSlot(),2);
  assert.equal(next.accountMeta.selectedSlot(),1);
  assert.equal(next.client.slotClient(2).slot,2);
});

test('a delayed profile response cannot supply a label for a different user',async()=>{
  let finish;
  const calls=[];
  const {client,emptyView}=setup(new Map(),{
    invoke:async(raw,expected,slot)=>{
      const input=JSON.parse(raw);
      calls.push([slot,input.op]);
      return JSON.stringify({view:client.viewSlot(slot),request:{kind:'account_label',url:'fixture',headers:{}}});
    },
    http:{RequestMethod:{GET:0},HttpDataType:{STRING:0},createHttp:()=>({
      request:()=>new Promise(resolve=>{finish=resolve;}),destroy(){}
    })}
  });
  const target=client.slotClient(1);
  target.show({...target.view,refreshes:1});
  await tick();
  assert.deepEqual(calls,[[1,'account_label_request']]);
  target.show(emptyView());
  target.show({...target.view,loggedIn:true,wallpaperAccountKey:'c'.repeat(64)});
  finish({responseCode:200,result:'{}'});
  await tick();
  assert.equal(target.view.accountLabel,'');
  assert.equal(calls.length,1);
});
