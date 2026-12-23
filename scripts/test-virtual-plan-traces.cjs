const {test}=require('node:test');
const assert=require('node:assert/strict');
const {loadPlanModules,loadRuntime}=require('./test-virtual-plan-corpus.cjs');
const {adaptUuPlan,publicVirtualPlan,planHasUserChanges,upgradeKnownVirtualPlan}=loadPlanModules();
function fixture(rows){
 const raw=JSON.stringify({config_info:{name:'测试'},virtual_keys:rows.map((row,i)=>({
  icon:{position:{layout:'global',rel_x:20+i,rel_y:50},radius:30},id:String(i),...row
 }))});
 const {plan}=adaptUuPlan(raw,'official');
 const stored=publicVirtualPlan(JSON.parse(JSON.stringify(plan)));
 assert.ok(stored);assert.ok(stored.controls.every(c=>c.enabled));
 return {raw,stored,controls:stored.controls};
}
function session(){
 const {VirtualKeyRuntime,InputOwnershipArbiter}=loadRuntime();
 const events=[];
 const arbiter=new InputOwnershipArbiter(batch=>{for(const e of batch)events.push([e.token,e.down]);return true},()=>assert.fail('dispatch failed'));
 const host={gamepadButton:()=>true,gamepadAxis:(...args)=>{events.push(args);return true},functionAction:k=>events.push(k),macroEvent:()=>{}};
 const rt=new VirtualKeyRuntime(arbiter,()=>{},d=>{events.push(d);return true},()=>true,()=>{},host);
 return {rt,events};
}
test('legacy empty key labels, migration and user edits',()=>{
 const {raw,stored,controls}=fixture(['Caps',']'].map(display_name=>({type:'single_key',label:'',display_name})));
 assert.deepEqual(controls.map(c=>c.actions[0]).join(), 'k:20,k:221');
 controls[0].enabled=false;controls[0].actions=[];controls[0].issues=['unknown_key'];
 assert.equal(planHasUserChanges(stored,raw),false);
 assert.equal(upgradeKnownVirtualPlan(stored,raw,'',false).controls[0].actions[0],'k:20');
 controls[1].x=0.8;assert.equal(planHasUserChanges(stored,raw),true);
 assert.equal(upgradeKnownVirtualPlan(stored,raw,'',true).controls[1].x,0.8);
});
test('deadzone fractions, diagonal and analog magnitude',()=>{
 const {controls:[keys,stick]}=fixture(['W+A+S+D','gamepad_joystick_left'].map(label=>({type:'direction_swipehold',label,extra:{deadzone_percent:0.1}})));
 const {rt,events}=session();rt.down(0,keys);rt.move(0,keys,.08,0);assert.equal(events.length,0);
 rt.move(0,keys,.4,.02);assert.deepEqual(events,[['k:68',true]]);
 rt.move(0,keys,.5,-.5);assert.deepEqual(events.at(-1),['k:87',true]);
 rt.down(1,stick);rt.move(1,stick,.4,0);assert.equal(events.at(-1)[2],.4);
 rt.move(1,stick,.8,0);assert.equal(events.at(-1)[2],.8);
 rt.suspend();assert.ok(events.some(e=>e[0]==='ga:ls:x:1'&&!e[1]));
});
test('oneway scroll uses direction even if finger lands on upper half',()=>{
 const {controls:[wheel]}=fixture([{type:'oneway_mouse_scroll',label:'',extra:{direction:'down',sensitivity:50}}]);
 const {rt,events}=session();rt.down(0,wheel,120);rt.up(0);assert.deepEqual(events,[-165]);
});
test('macro click holds separately from delay, wheel and keyboard are local, suspended macro never resumes',async t=>{
 t.mock.timers.enable({apis:['setTimeout']});
 const {controls:[macro]}=fixture([{type:'macro_key',label:'',macro_sequence:[
  {action:'click',virtual_key:{type:'single_key',label:'ENTER'}},
  {action:'delay',delay:300},
  {action:'press',virtual_key:{type:'oneway_mouse_scroll',label:'',extra:{direction:'up'}}},
  {action:'click',virtual_key:{type:'function_key',label:'keyboard_switch'}}
 ]}]);
 const {rt,events}=session();rt.down(1,macro);rt.up(1);
 t.mock.timers.tick(1);assert.deepEqual(events,[['k:13',true]]);
 t.mock.timers.tick(85);assert.deepEqual(events.at(-1),['k:13',false]);
 t.mock.timers.tick(299);assert.equal(events.length,2);
 t.mock.timers.tick(1);t.mock.timers.tick(1);assert.deepEqual(events.slice(2),[165,'keyboard_switch']);
 rt.down(2,macro);t.mock.timers.tick(1);rt.suspend();t.mock.timers.tick(900);
 assert.deepEqual(events.slice(4),[['k:13',true],['k:13',false]]);
});
