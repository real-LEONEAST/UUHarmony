// SPDX-License-Identifier: GPL-3.0-only
import { VirtualControl, VirtualPlan, VirtualMacroStep } from './VirtualKeyModel';
import { validateVirtualPlan } from './VirtualPlanValidation';
function clone(plan:VirtualPlan):VirtualPlan{return JSON.parse(JSON.stringify(plan)) as VirtualPlan;}
export class VirtualPlanEditor {
 private draft:VirtualPlan;private undoStack:VirtualPlan[]=[];private redoStack:VirtualPlan[]=[];private serial:number=0;
 constructor(plan:VirtualPlan){if(!validateVirtualPlan(plan)){throw Error('invalid_plan');}this.draft=clone(plan);}
 snapshot():VirtualPlan{return clone(this.draft);}
 private commit(next:VirtualPlan):boolean{if(!validateVirtualPlan(next)){return false;}this.undoStack.push(clone(this.draft));if(this.undoStack.length>50){this.undoStack.shift();}this.draft=next;this.redoStack=[];return true;}
 camera(enabled:boolean,x:number,y:number):boolean{const next=clone(this.draft);if(!next.camera){return false;}next.camera.enabled=enabled;next.camera.sensitivityX=x;next.camera.sensitivityY=y;return this.commit(next);}
 undo():boolean{const value=this.undoStack.pop();if(!value){return false;}this.redoStack.push(clone(this.draft));this.draft=value;return true;}
 redo():boolean{const value=this.redoStack.pop();if(!value){return false;}this.undoStack.push(clone(this.draft));this.draft=value;return true;}
 rename(name:string):boolean{const next=clone(this.draft);next.name=name;return this.commit(next);}
 add(control:VirtualControl):boolean{const next=clone(this.draft);if(next.controls.length>=128){return false;}next.controls.push(JSON.parse(JSON.stringify(control)) as VirtualControl);return this.commit(next);}
 remove(id:string):boolean{const next=clone(this.draft);if(!next.controls.some((c:VirtualControl)=>c.id===id)){return false;}next.controls=next.controls.filter((c:VirtualControl)=>c.id!==id&&c.ownerId!==id);return this.commit(next);}
 copy(id:string):boolean{
  const next=clone(this.draft);const original=next.controls.find((c:VirtualControl)=>c.id===id);if(!original){return false;}
  const children=next.controls.filter((c:VirtualControl)=>c.ownerId===id);if(next.controls.length+children.length+1>128){return false;}
  const makeId=():string=>{let candidate='';do{candidate='local-'+Date.now().toString(36)+'-'+(++this.serial).toString(36);}while(next.controls.some((c:VirtualControl)=>c.id===candidate));return candidate;};
  const item=JSON.parse(JSON.stringify(original)) as VirtualControl;item.id=makeId();item.x=Math.min(1,item.x+0.03);item.y=Math.min(1,item.y+0.03);
  if(item.ownerId){const sibling=next.controls.filter((c:VirtualControl)=>c.ownerId===item.ownerId).map((c:VirtualControl)=>c.order);let order=0;while(sibling.includes(order)&&order<128){order++;}if(order>=128){return false;}item.order=order;}
  next.controls.push(item);for(const child of children){const copied=JSON.parse(JSON.stringify(child)) as VirtualControl;copied.id=makeId();copied.ownerId=item.id;next.controls.push(copied);}return this.commit(next);
 }
 setExtra(id:string,deadzonePercent:number,sensitivity:number,zoomFactor:number,autoHide:boolean,pressAndLock:boolean,pressCanBeDragged:boolean,dragType:string,mouseMove:string,moveToClick:boolean):boolean{
  const next=clone(this.draft);const item=next.controls.find((c:VirtualControl)=>c.id===id);if(!item){return false;}
  item.extra.deadzonePercent=deadzonePercent;item.extra.sensitivity=sensitivity;item.extra.zoomFactor=zoomFactor;item.extra.autoHide=autoHide;item.extra.pressAndLock=pressAndLock;item.extra.pressCanBeDragged=pressCanBeDragged;item.extra.dragType=dragType;item.extra.mouseMove=mouseMove;item.extra.moveToClick=moveToClick;
  item.draggable=(item.kind==='key'||item.kind==='mouse'||item.kind==='gamepad'||item.kind==='direction'||item.kind==='combo')&&pressCanBeDragged;return this.commit(next);
 }
 setLayout(id:string,x:number,y:number,radius:number,opacity:number,visible:boolean):boolean{
  const next=clone(this.draft);const item=next.controls.find((c:VirtualControl)=>c.id===id);if(!item){return false;}
  item.x=x;item.y=y;item.radius=radius;item.opacity=opacity;item.visible=visible;return this.commit(next);
 }
 setMacro(id:string,steps:VirtualMacroStep[]):boolean{
  const next=clone(this.draft);const item=next.controls.find((c:VirtualControl)=>c.id===id);if(!item||item.kind!=='macro'){return false;}
  item.macro=steps.map((step:VirtualMacroStep):VirtualMacroStep=>({action:step.action,delayMs:step.delayMs,token:step.token,keyLabel:step.keyLabel,keyName:step.keyName,keyType:step.keyType}));return this.commit(next);
 }
 setWheel(id:string,sensitivity:number,direction:string,continuous:boolean):boolean{
  const next=clone(this.draft);const item=next.controls.find((c:VirtualControl)=>c.id===id);if(!item||!item.wheel){return false;}
  item.wheel.sensitivity=sensitivity;item.wheel.direction=direction;item.wheel.continuous=continuous;item.wheel.vertical=continuous;return this.commit(next);
 }
 setDirection(id:string,deadzone:number):boolean{
  const next=clone(this.draft);const item=next.controls.find((c:VirtualControl)=>c.id===id);if(!item||!item.direction){return false;}
  item.direction.deadzone=deadzone;item.extra.deadzonePercent=deadzone;return this.commit(next);
 } update(id:string,x:number,y:number,radius:number,opacity:number,name:string,actions:string[]):boolean{
  const next=clone(this.draft);const item=next.controls.find((c:VirtualControl)=>c.id===id);if(!item){return false;}
  item.x=x;item.y=y;item.radius=radius;item.opacity=opacity;item.name=name;item.actions=actions.slice();return this.commit(next);
 }
 apply(id:string,x:number,y:number,radius:number,opacity:number,visible:boolean,name:string,actions:string[]):boolean{
  const next=clone(this.draft);const item=next.controls.find((c:VirtualControl)=>c.id===id);if(!item){return false;}
  item.x=x;item.y=y;item.radius=radius;item.opacity=opacity;item.visible=visible;item.name=name;item.actions=actions.slice();return this.commit(next);
 }
 applyControl(
  id:string,x:number,y:number,radius:number,opacity:number,visible:boolean,name:string,actions:string[],
  pressAndLock:boolean,pressCanBeDragged:boolean,deadzone:number,sensitivity:number
 ):boolean{
  const next=clone(this.draft);const item=next.controls.find((c:VirtualControl)=>c.id===id);if(!item){return false;}
  item.x=x;item.y=y;item.radius=radius;item.opacity=opacity;item.visible=visible;item.name=name;item.actions=actions.slice();
  item.extra.pressAndLock=pressAndLock;item.extra.pressCanBeDragged=pressCanBeDragged;
  item.draggable=(item.kind==='key'||item.kind==='mouse'||item.kind==='gamepad'||item.kind==='direction'||item.kind==='combo')&&pressCanBeDragged;
  if(item.kind==='direction'&&item.direction){item.direction.deadzone=deadzone;item.extra.deadzonePercent=deadzone;}
  if(item.kind==='wheel'&&item.wheel){item.wheel.sensitivity=sensitivity;item.extra.sensitivity=sensitivity;}
  return this.commit(next);
 }
 setBehavior(id:string,visible:boolean,pressAndLock:boolean,pressCanBeDragged:boolean):boolean{
  const next=clone(this.draft);const item=next.controls.find((c:VirtualControl)=>c.id===id);if(!item){return false;}
  item.visible=visible;item.extra.pressAndLock=pressAndLock;item.extra.pressCanBeDragged=pressCanBeDragged;
  item.draggable=(item.kind==='key'||item.kind==='mouse'||item.kind==='gamepad'||item.kind==='direction'||item.kind==='combo')&&pressCanBeDragged;return this.commit(next);
 }
 setMacroStepDelay(id:string,index:number,delayMs:number):boolean{
  const next=clone(this.draft);const item=next.controls.find((c:VirtualControl)=>c.id===id);if(!item||item.kind!=='macro'){return false;}
  if(!Number.isInteger(index)||index<0||index>=item.macro.length){return false;}
  if(!Number.isFinite(delayMs)||delayMs<0||delayMs>10000){return false;}
  item.macro[index].delayMs=Math.round(delayMs);return this.commit(next);
 }
 moveMacroStep(id:string,index:number,delta:number):boolean{
  const next=clone(this.draft);const item=next.controls.find((c:VirtualControl)=>c.id===id);if(!item||item.kind!=='macro'){return false;}
  const target=index+delta;if(!Number.isInteger(index)||index<0||index>=item.macro.length||target<0||target>=item.macro.length){return false;}
  const step=item.macro[index];item.macro.splice(index,1);item.macro.splice(target,0,step);return this.commit(next);
 }
 removeMacroStep(id:string,index:number):boolean{
  const next=clone(this.draft);const item=next.controls.find((c:VirtualControl)=>c.id===id);if(!item||item.kind!=='macro'){return false;}
  if(!Number.isInteger(index)||index<0||index>=item.macro.length||item.macro.length<=1){return false;}
  item.macro.splice(index,1);
  if(!item.macro.some((step:VirtualMacroStep)=>step.action!=='delay')){return false;}
  return this.commit(next);
 }
}
