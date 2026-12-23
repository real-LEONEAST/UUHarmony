// SPDX-License-Identifier: GPL-3.0-only
import { VirtualControl, VirtualMacroStep } from './VirtualKeyModel';
import { InputOwnershipArbiter, TouchEpochGuard } from './InputOwnershipArbiter';
interface Contact {controlId:string; kind:string; actions:string[]; epoch:number; timer:number; direction:string;}
export interface VirtualKeyHost {
 gamepadButton:(token:string,down:boolean)=>boolean;
 gamepadAxis:(token:string,down:boolean,strength?:number)=>boolean;
 functionAction:(action:string)=>void;
 macroEvent:(kind:string,controlId:string,progress:number)=>void;
}
function tokenIsMatrix(token:string):boolean {return token.startsWith('k:')||token.startsWith('m:');}
function tokenIsAxis(token:string):boolean {return token.startsWith('ga:');}
function tokenIsAction(token:string):boolean {return token.startsWith('g:')||token.startsWith('gt:');}
export class VirtualKeyRuntime {
 private guard:TouchEpochGuard=new TouchEpochGuard();
 private contacts:Map<number,Contact>=new Map();
 private external:Map<string,number>=new Map();
 private locked:Map<string,string[]>=new Map();
 private macros:Map<string,number[]>=new Map();
 private macroHeld:Map<string,string[]>=new Map();
 private arbiter:InputOwnershipArbiter;private local:(kind:string,id:string)=>void;private wheel:(delta:number)=>boolean;private drag:(id:number,dx:number,dy:number,end:boolean)=>boolean;private round:(id:number,controlId:string,dx:number,dy:number,end:boolean,commit:boolean)=>void;
 private host:VirtualKeyHost;
 constructor(arbiter:InputOwnershipArbiter,local:(kind:string,id:string)=>void,wheel:(delta:number)=>boolean,drag:(id:number,dx:number,dy:number,end:boolean)=>boolean,round:(id:number,controlId:string,dx:number,dy:number,end:boolean,commit:boolean)=>void=()=>{},host?:VirtualKeyHost){
  this.arbiter=arbiter;this.local=local;this.wheel=wheel;this.drag=drag;this.round=round;
  this.host=host||{gamepadButton:(_token:string,_down:boolean)=>false,gamepadAxis:(_token:string,_down:boolean)=>false,functionAction:(_action:string)=>{},macroEvent:(_kind:string,_id:string,_progress:number)=>{}};
 }
 private externalPress(token:string,strength:number=1):boolean {
  const count=this.external.get(token)||0;if(count===0){const ok=tokenIsAxis(token)?this.host.gamepadAxis(token,true,strength):this.host.gamepadButton(token,true);if(!ok){return false;}}
  this.external.set(token,count+1);return true;
 }
 private externalRelease(token:string):void {
  const count=this.external.get(token)||0;if(count<=0){return;}if(count===1){this.external.delete(token);if(tokenIsAxis(token)){this.host.gamepadAxis(token,false);}else{this.host.gamepadButton(token,false);}}else{this.external.set(token,count-1);}
 }
 private pressTokens(owner:string,tokens:string[],epoch:number):boolean {
  const matrix=tokens.filter((token:string)=>tokenIsMatrix(token));const external=tokens.filter((token:string)=>!tokenIsMatrix(token));
  if(matrix.length&&!this.arbiter.acquire(owner,matrix,epoch)){return false;}
  const accepted:string[]=[];
  for(const token of external){if(!this.externalPress(token)){for(const value of accepted){this.externalRelease(value);}if(matrix.length){this.arbiter.release(owner,matrix,epoch);}return false;}accepted.push(token);}
  return true;
 }
 private releaseTokens(owner:string,tokens:string[],epoch:number):void {
  const matrix=tokens.filter((token:string)=>tokenIsMatrix(token));const external=tokens.filter((token:string)=>!tokenIsMatrix(token));
  if(matrix.length){this.arbiter.release(owner,matrix,epoch);}for(const token of external){this.externalRelease(token);}
 }
 private wheelDelta(control:VirtualControl,up:boolean):number {
  const sensitivity=control.wheel?control.wheel.sensitivity:50;const magnitude=Math.max(1,Math.round(165*Math.max(0,sensitivity)/50));return up?magnitude:-magnitude;
 }
 private startWheel(id:number,control:VirtualControl,up:boolean):boolean {
  if(!this.wheel(this.wheelDelta(control,up))){return false;}
  const wheel=control.wheel;const contact:Contact={controlId:control.id,kind:control.kind,actions:[],epoch:this.arbiter.generation(),timer:-1,direction:up?'up':'down'};
  if(wheel&&(wheel.continuous||!wheel.vertical)){
   const interval=wheel.continuous?80:162;
   contact.timer=setInterval(()=>{if(this.contacts.get(id)!==contact||contact.epoch!==this.arbiter.generation()){this.stopTimer(contact);return;}if(!this.wheel(this.wheelDelta(control,contact.direction==='up'))){this.stopTimer(contact);}},interval);
  }
  this.contacts.set(id,contact);return true;
 }
 private stopTimer(contact:Contact):void {if(contact.timer>=0){clearInterval(contact.timer);contact.timer=-1;}}
 private startMacro(control:VirtualControl):void {
  const id=control.id;
  if(!control.macro.length||this.macros.has(id)){return;}
  const epoch=this.arbiter.generation();
  const timers:number[]=[];
  const held:string[]=[];
  const owner='macro:'+id;
  this.macros.set(id,timers);
  this.macroHeld.set(id,held);
  let index=0;
  const live=():boolean=>this.macros.get(id)===timers&&this.arbiter.generation()===epoch;
  const run=():void=>{
   if(!live()){if(this.macros.get(id)===timers){this.stopMacro(id);}return;}
   if(index>=control.macro.length){
    this.stopMacro(id);this.host.macroEvent('done',id,index);return;
   }
   const step=control.macro[index++];
   const token=step.token;
   this.host.macroEvent('progress',id,index);
   if(step.action==='delay'){timers[0]=setTimeout(run,step.delayMs);return;}
   if(token.startsWith('f:')){
    if(step.action!=='release'){
     if(token==='f:wheel_up'||token==='f:wheel_down'){this.wheel(token==='f:wheel_up'?165:-165);}
     else{this.host.functionAction(token.slice(2));}
    }
   }else{
    const at=held.indexOf(token);
    if(step.action==='release'){
     if(at>=0){held.splice(at,1);this.releaseTokens(owner,[token],epoch);}
    }else if(at<0){
     if(!this.pressTokens(owner,[token],epoch)){this.stopMacro(id);return;}
     held.push(token);
     if(step.action==='click'){
      // Official click has a separate down interval before the following delay.
      timers[0]=setTimeout(()=>{
       if(!live()){return;}
       held.splice(held.indexOf(token),1);this.releaseTokens(owner,[token],epoch);run();
      },85);
      return;
     }
    }
   }
   if(live()){timers[0]=setTimeout(run,0);}
  };
  timers[0]=setTimeout(run,0);
 }
 private stopMacro(id:string):void {
  const timers=this.macros.get(id);
  this.macros.delete(id);
  if(timers){for(const timer of timers){clearTimeout(timer);}}
  const held=this.macroHeld.get(id);
  this.macroHeld.delete(id);
  if(held&&held.length){this.releaseTokens('macro:'+id,held,this.arbiter.generation());}
 }
 down(id:number,control:VirtualControl,wheelDelta:number=0):boolean {
  if(!this.guard.down(id)){return false;}if(!control.enabled){return false;}
  if(control.kind==='folder_list'||control.kind==='visibility'){this.local(control.kind,control.id);return true;}
  if(control.kind==='folder_round'){this.contacts.set(id,{controlId:control.id,kind:control.kind,actions:[],epoch:this.arbiter.generation(),timer:-1,direction:''});this.local('folder_round_start',control.id);return true;}
  if(control.kind==='macro'){this.startMacro(control);this.contacts.set(id,{controlId:control.id,kind:control.kind,actions:[],epoch:this.arbiter.generation(),timer:-1,direction:''});return true;}
  if(control.kind==='function'){if(control.actions.length!==1){return false;}const name=control.actions[0].slice(2);if(control.extra.pressAndLock){const held=this.locked.get(control.id);if(held){this.locked.delete(control.id);this.host.functionAction(name);this.local('unlock',control.id);return true;}this.locked.set(control.id,control.actions.slice());this.host.functionAction(name);this.local('lock',control.id);return true;}if(name!=='keyboard_switch'){this.contacts.set(id,{controlId:control.id,kind:'function',actions:[],epoch:this.arbiter.generation(),timer:-1,direction:name});}
   this.host.functionAction(name);return true;}
  if(control.kind==='wheel'){const up=control.sourceType==='oneway_mouse_scroll'?control.wheel?.direction!=='down':wheelDelta>=0;return this.startWheel(id,control,up);}
  if(control.extra.pressAndLock){
   const owner='lock:'+control.id;const held=this.locked.get(control.id);
   if(held){this.releaseTokens(owner,held,this.arbiter.generation());this.locked.delete(control.id);this.local('unlock',control.id);return true;}
   if(!this.pressTokens(owner,control.actions,this.arbiter.generation())){return false;}
   this.locked.set(control.id,control.actions.slice());this.local('lock',control.id);return true;
  }
  const epoch=this.arbiter.generation();const owner='overlay:'+id;
  if(control.kind==='key'||control.kind==='mouse'||control.kind==='combo'||control.kind==='gamepad'){if(!this.pressTokens(owner,control.actions,epoch)){return false;}}
  else if(control.kind!=='direction'){return false;}
  this.contacts.set(id,{controlId:control.id,kind:control.kind,actions:control.actions.slice(),epoch:epoch,timer:-1,direction:''});return true;
 }
 move(id:number,control:VirtualControl,dx:number,dy:number,deltaX:number=0,deltaY:number=0):boolean {
  const contact=this.contacts.get(id);if(!contact||contact.controlId!==control.id||contact.epoch!==this.arbiter.generation()||!Number.isFinite(dx)||!Number.isFinite(dy)){return false;}
  if(control.kind==='folder_round'){this.round(id,control.id,dx,dy,false,false);return true;}
  if(control.kind==='wheel'){
   if(!control.wheel||!control.wheel.continuous){return true;}
   if(Math.abs(dy)>=0.1){const up=dy<0;if(up!==(contact.direction==='up')){contact.direction=up?'up':'down';this.wheel(this.wheelDelta(control,up));}}
   return true;
  }
  if((control.kind==='mouse'||control.kind==='key'||control.kind==='gamepad'||control.kind==='combo')&&control.draggable){return Number.isFinite(deltaX)&&Number.isFinite(deltaY)&&this.drag(id,deltaX,deltaY,false);}
  if(control.kind!=='direction'){return false;}
  const spec=control.direction;if(!spec){return false;}
  const magnitude=Math.sqrt(dx*dx+dy*dy);
  const deadzone=spec.deadzone>1?spec.deadzone/100:spec.deadzone;
  const next:string[]=[];
  const analog=spec.axisUp==='ls'||spec.axisUp==='rs';
  if(magnitude>deadzone){
   // Eight sectors avoid diagonal chatter from small perpendicular offsets.
   if(analog||Math.abs(dy)>Math.abs(dx)*0.414214){
    if(dy<0){next.push(spec.up);}else if(dy>0){next.push(spec.down);}
   }
   if(analog||Math.abs(dx)>Math.abs(dy)*0.414214){
    if(dx<0){next.push(spec.left);}else if(dx>0){next.push(spec.right);}
   }
  }
  const removed=contact.actions.filter((value:string)=>!next.includes(value));
  const added=next.filter((value:string)=>!contact.actions.includes(value));
  const owner='overlay:'+id;
  if(removed.length){this.releaseTokens(owner,removed,contact.epoch);}
  contact.actions=contact.actions.filter((value:string)=>next.includes(value));
  if(analog){
   for(const token of next){
    const strength=Math.abs(token.includes(':x:')?dx:dy)/Math.max(1,magnitude);
    const fresh=added.includes(token);
    if(!(fresh?this.externalPress(token,strength):this.host.gamepadAxis(token,true,strength))){this.up(id,false);return false;}
    if(fresh){contact.actions.push(token);}
   }
  }else if(added.length&&!this.pressTokens(owner,added,contact.epoch)){this.up(id,false);return false;}
  contact.actions=next;return true;
 }
 up(id:number,commit:boolean=true):void {
  this.drag(id,0,0,true);const contact=this.contacts.get(id);this.contacts.delete(id);this.guard.up(id);
  if(!contact){return;}
  this.stopTimer(contact);
  if(contact.kind==='function'){this.host.functionAction(contact.direction);return;}
  if(contact.kind==='folder_round'){this.round(id,contact.controlId,0,0,true,commit&&contact.epoch===this.arbiter.generation());}
  if(contact.actions.length){this.releaseTokens('overlay:'+id,contact.actions,contact.epoch);}
 }
 suspend():void {
  this.guard.suspend();
  this.contacts.forEach((contact:Contact,id:number)=>{this.stopTimer(contact);this.drag(id,0,0,true);if(contact.kind==='folder_round'){this.round(id,contact.controlId,0,0,true,false);}if(contact.actions.length){this.releaseTokens('overlay:'+id,contact.actions,contact.epoch);}});
  this.contacts.clear();
  this.locked.forEach((tokens:string[],controlId:string)=>{this.releaseTokens('lock:'+controlId,tokens,this.arbiter.generation());});this.locked.clear();
  this.macros.forEach((_timers:number[],controlId:string)=>this.stopMacro(controlId));this.macros.clear();
  this.external.clear();
 }
 resetLocal():void {this.suspend();this.guard.reset();}
 beginExternal(id:number):boolean{return this.guard.down(id);}
 endExternal(id:number):void{this.guard.up(id);}
 owns(id:number):boolean{return this.guard.owns(id);}
 observeContacts(ids:number[]):void {this.guard.observe(ids);}
 resume():void {this.guard.resume();}
 canStart():boolean{return this.guard.canStart();}
 macroActive(id:string):boolean{return this.macros.has(id);}
 stopMacroById(id:string):void{this.stopMacro(id);}
}
