// SPDX-License-Identifier: GPL-3.0-only
import { VirtualPlan, VirtualControl, VirtualMacroStep, isVirtualActionToken } from './VirtualKeyModel';
const KINDS:string[]=['key','mouse','combo','direction','wheel','folder_list','folder_round','visibility','macro','function','gamepad','unsupported'];
const SOURCES:string[]=['single_key','combination_key','function_key','directional_mouse_scroll','oneway_mouse_scroll','collection_table','collection_round','letter_wheel','direction_swipehold','macro_key','unsupported'];
const BLOCKING:string[]=['unknown_key','unknown_combination','invalid_combination','unknown_direction','unknown_control','macro_invalid','macro_unknown_key','macro_too_long','press_lock_unsupported','invalid_deadzone','invalid_sensitivity','invalid_zoom'];
function actionList(c:VirtualControl):boolean {
 if(!Array.isArray(c.actions)||c.actions.length>8){return false;}
 if(!c.enabled&&c.actions.length===0){return true;}
 for(const token of c.actions){if(typeof token!=='string'||!isVirtualActionToken(token)){return false;}}
 if(c.kind==='key'){return c.actions.length===1&&c.actions[0].startsWith('k:');}
 if(c.kind==='mouse'){return c.actions.length===1&&c.actions[0].startsWith('m:');}
 if(c.kind==='gamepad'){return c.actions.length===1&&(c.actions[0].startsWith('g:')||c.actions[0].startsWith('gt:'));}
 if(c.kind==='combo'){return c.actions.length>=2&&new Set(c.actions).size===c.actions.length;}
 if(c.kind==='function'){return c.actions.length===1&&c.actions[0].startsWith('f:');}
 return c.actions.length===0;
}
function directionValid(c:VirtualControl):boolean {
 const d=c.direction;if(!d){return false;}
 if(d.mode!=='eight_way'&&d.mode!=='swipe_hold'){return false;}
 if(!c.enabled&&d.up===''&&d.down===''&&d.left===''&&d.right===''){return true;}
 for(const token of [d.up,d.down,d.left,d.right]){if(typeof token!=='string'||!isVirtualActionToken(token)){return false;}}
 if(c.enabled&&(!Number.isFinite(d.deadzone)||d.deadzone<0||d.deadzone>100)){return false;}
 for(const axis of [d.axisUp,d.axisDown,d.axisLeft,d.axisRight]){if(axis!==''&&axis!=='ls'&&axis!=='rs'){return false;}}
 return true;
}
function wheelValid(c:VirtualControl):boolean {
 const w=c.wheel;if(!w||typeof w.vertical!=='boolean'||typeof w.continuous!=='boolean'){return false;}
 if(c.enabled&&(!Number.isFinite(w.sensitivity)||w.sensitivity<0||w.sensitivity>1000)){return false;}
 return w.direction==='up'||w.direction==='down';
}
function macroValid(c:VirtualControl):boolean {
 if(!c.enabled&&Array.isArray(c.macro)&&c.macro.length===0){return true;}
 if(!Array.isArray(c.macro)||c.macro.length===0||c.macro.length>256){return false;}
 let actions=0;let duration=0;
 for(const step of c.macro){
  if(!step||typeof step.action!=='string'){return false;}
  if(step.action==='delay'){duration+=step.delayMs;if(duration>600000||step.token!==''||!Number.isFinite(step.delayMs)||step.delayMs<0||step.delayMs>10000){return false;}continue;}
  if(step.action!=='click'&&step.action!=='press'&&step.action!=='release'){return false;}
  if(typeof step.token!=='string'||!isVirtualActionToken(step.token)){return false;}actions++;
 }
 return actions>0;
}
function extraValid(c:VirtualControl):boolean {
 const e=c.extra;if(!e||typeof e!=='object'){return false;}
 if(typeof e.pressCanBeDragged!=='boolean'||typeof e.pressAndLock!=='boolean'||typeof e.autoHide!=='boolean'||typeof e.moveToClick!=='boolean'){return false;}
 if(c.enabled&&(!Number.isFinite(e.deadzonePercent)||e.deadzonePercent<0||e.deadzonePercent>100)){return false;}
 if(c.enabled&&(!Number.isFinite(e.sensitivity)||e.sensitivity<0||e.sensitivity>1000)){return false;}
 if(c.enabled&&(!Number.isFinite(e.zoomFactor)||e.zoomFactor<0.1||e.zoomFactor>10)){return false;}
 if(typeof e.direction!=='string'||e.direction.length>64||typeof e.mouseMove!=='string'||e.mouseMove.length>32||typeof e.dragType!=='string'||e.dragType.length>16){return false;}
 return true;
}
export function validateVirtualPlan(plan:VirtualPlan):boolean {
 if(!plan||plan.formatVersion!==1||typeof plan.name!=='string'||plan.name.length<1||plan.name.length>80||/[\x00-\x1f\x7f]/.test(plan.name)||plan.coordinateSpace!=='global'||!Array.isArray(plan.controls)||plan.controls.length>128||!Array.isArray(plan.issues)||plan.issues.length>32||typeof plan.source!=='string'||plan.source.length>64||typeof plan.canActivate!=='boolean'){return false;}
 if(plan.issues.some((issue:string)=>typeof issue!=='string'||issue.length>100)){return false;}
 if(plan.canActivate&&plan.issues.length){return false;}
 if(plan.camera!==undefined){
  const camera=plan.camera;
  if(!camera||typeof camera.enabled!=='boolean'||(camera.zone!=='full'&&camera.zone!=='right_half')||!Number.isFinite(camera.sensitivityX)||!Number.isFinite(camera.sensitivityY)||camera.sensitivityX<0.01||camera.sensitivityX>50||camera.sensitivityY<0.01||camera.sensitivityY>50||typeof camera.dragType!=='string'||typeof camera.mouseMove!=='string'||typeof camera.moveToClick!=='boolean'||typeof camera.autoHide!=='boolean'||typeof camera.gameTouchForbidden!=='boolean'){return false;}
 }
 const ids:Set<string>=new Set(),slots:Set<string>=new Set();
 for(const c of plan.controls){
  if(!c||typeof c.id!=='string'||!c.id||c.id.length>128||/[\x00-\x1f\x7f]/.test(c.id)||ids.has(c.id)||typeof c.name!=='string'||c.name.length>80||typeof c.label!=='string'||c.label.length>128||/[\x00-\x1f\x7f]/.test(c.name+c.label)){return false;}ids.add(c.id);
  if(!KINDS.includes(c.kind)||!SOURCES.includes(c.sourceType)||!Number.isFinite(c.x)||!Number.isFinite(c.y)||c.x<0||c.x>1||c.y<0||c.y>1||!Number.isFinite(c.radius)||c.radius<=0||c.radius>300||!Number.isFinite(c.opacity)||c.opacity<0||c.opacity>1||typeof c.enabled!=='boolean'||typeof c.visible!=='boolean'||typeof c.draggable!=='boolean'||c.draggable&&c.kind!=='combo'&&c.kind!=='mouse'&&c.kind!=='key'&&c.kind!=='gamepad'&&c.kind!=='direction'||!Array.isArray(c.issues)||c.issues.length>32){return false;}
  if(c.issues.some((issue:string)=>typeof issue!=='string'||issue.length>100)){return false;}
  if(!extraValid(c)||!actionList(c)){return false;}
  if(c.enabled&&c.issues.some((issue:string)=>BLOCKING.includes(issue))){return false;}
  if(c.kind==='direction'&&(!directionValid(c)||c.wheel!==undefined)){return false;}
  if(c.kind==='wheel'&&(!wheelValid(c)||c.direction!==undefined)){return false;}
  if(c.kind==='macro'&&(!macroValid(c)||c.direction!==undefined||c.wheel!==undefined)){return false;}
  if(c.kind!=='direction'&&c.direction!==undefined){return false;}
  if(c.kind!=='wheel'&&c.wheel!==undefined){return false;}
  if(c.kind!=='macro'&&c.macro.length){return false;}
  if(typeof c.ownerId!=='string'||c.ownerId.length>128||/[\x00-\x1f\x7f]/.test(c.ownerId)||!Number.isInteger(c.order)||c.order<0||c.order>127){return false;}
  if(c.ownerId&&(c.kind==='folder_list'||c.kind==='folder_round')){return false;}
  if(c.ownerId){const slot=c.ownerId+':'+c.order;if(slots.has(slot)){return false;}slots.add(slot);}
 }
 for(const c of plan.controls){if(!c.ownerId){continue;}const parent=plan.controls.find((item:VirtualControl)=>item.id===c.ownerId);if(!parent||parent.ownerId||(parent.kind!=='folder_list'&&parent.kind!=='folder_round')||parent.id===c.id){return false;}}
 return true;
}
