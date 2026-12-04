// Exercise the real list editor and persistence logic, without a device or UU account.
const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const vm=require('node:vm');
const {stripTypeScriptTypes}=require('node:module');
const pageDir=path.join(__dirname,'../entry/src/main/ets/pages');
const model=fs.readFileSync(path.join(pageDir,'PortMappingRules.ts'),'utf8').replace(/^export /gm,'');
const source=fs.readFileSync(path.join(pageDir,'PortMapping.ets'),'utf8');
const panel=source.slice(source.indexOf('export struct PortMappingPanel'),source.indexOf('  build(){',source.indexOf('export struct PortMappingPanel'))).replace('export struct','class').replace(/@(State|Prop) /g,'')+'}';
const code=stripTypeScriptTypes(model+'\n'+panel+'\n({PortMappingPanel,mappingRule,readMappingRule});');
function setup(){
  const prefs=new Map(); const key='a'.repeat(64);
  const client={view:{loggedIn:true,wallpaperAccountKey:'account1'},monitor:()=>()=>{}};
  const preferences={getPreferencesSync:(_,options)=>{
    if(!prefs.has(options.name))prefs.set(options.name,new Map());const table=prefs.get(options.name);
    return {getAllSync:()=>Object.fromEntries(table),putSync:(k,v)=>table.set(k,v),deleteSync:k=>table.delete(k),flush:async()=>{}};
  }};
  const session={busy:false,starts:0,monitorState:()=>()=>{},observePortMapping:()=>()=>{}};
  const api=vm.runInNewContext(code,{client,preferences,session,pcHost:{supported:true,blocksOutgoing:false}});
  const open=(device=key)=>{const p=new api.PortMappingPanel();p.deviceKey=device;p.getUIContext=()=>({getHostContext:()=>({})});p.aboutToAppear();return p;};
  return {open,client,session,...api};
}

test('create, edit, reopen and remove individual definitions; active sibling survives',async()=>{
  const {open}=setup();let p=open();
  p.editRule();p.localPort='16001';await p.saveRule();const a=p.rules[0];
  p.editRule();p.localPort='16002';p.remotePort='6002';await p.saveRule();const b=p.rules[1];
  assert.notEqual(a.ruleId,b.ruleId);
  p.statuses=[{ruleId:a.ruleId,state:'listening',activeConnections:2,lastError:''}];
  await p.removeRule(a);assert.equal(p.rules.length,2);p.editRule(a);assert.equal(p.editing,-1);
  p.editRule(b);p.remoteHost='[::1]';await p.saveRule();assert.equal(p.rules[1].remoteHost,'::1');assert.equal(p.active(a.ruleId),true);
  p.aboutToDisappear();p=open();assert.equal(p.rules.length,2);assert.equal(p.active(a.ruleId),false);
  assert.equal(p.rules[1].ruleId,b.ruleId);await p.removeRule(b);p.aboutToDisappear();
  assert.deepEqual(Array.from(open().rules,r=>r.localPort),[16001]);
});

test('definitions belong to one account and device and are never auto-started',async()=>{
  const {open,client}=setup();const p=open();p.editRule();await p.saveRule();p.aboutToDisappear();
  assert.equal(open('b'.repeat(64)).rules.length,0);client.view.wallpaperAccountKey='account2';assert.equal(open().rules.length,0);
  client.view.wallpaperAccountKey='account1';assert.equal(open().rules.length,1);
});

test('invalid saved rows and invalid endpoints do not become forwarding rules',()=>{
  const {mappingRule,readMappingRule}=setup();
  for(const [l,h,r] of [['0','localhost','80'],['80','a b','22'],['22','localhost','65536'],['1.5','localhost','80']])assert.equal(mappingRule(1,l,h,r),undefined);
  assert.equal(readMappingRule('device:1','device:','{'),undefined);
  const raw=JSON.stringify(mappingRule(2,'1000','localhost','80'));
  assert.equal(readMappingRule('device:1','device:',raw),undefined);assert.equal(readMappingRule('other:2','device:',raw),undefined);
  assert.equal(readMappingRule('device:2','device:',raw).ruleId,2);
});
