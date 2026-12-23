// SPDX-License-Identifier: GPL-3.0-only
import { VirtualPlan,VirtualControl,VirtualMacroStep,VirtualSourceType,VirtualExtra,VirtualDirection,VirtualWheel,defaultVirtualExtra } from './VirtualKeyModel';
import { validateVirtualPlan } from './VirtualPlanValidation';
const PLAN_ISSUES:string[]=['game_view_control_unverified','scene_auto_hide_unverified','game_touch_forbidden_unverified'];
const CONTROL_ISSUES:string[]=['unknown_key','unknown_combination','invalid_combination','unknown_direction','unknown_control','macro_invalid','macro_unknown_key','press_lock_unsupported','invalid_deadzone','invalid_sensitivity','invalid_zoom','move_to_click_ignored'];
function legacySource(kind:string):VirtualSourceType{if(kind==='combo'){return 'combination_key';}if(kind==='direction'){return 'letter_wheel';}if(kind==='wheel'){return 'directional_mouse_scroll';}if(kind==='folder_list'){return 'collection_table';}if(kind==='folder_round'){return 'collection_round';}if(kind==='macro'){return 'macro_key';}if(kind==='function'){return 'function_key';}if(kind==='unsupported'){return 'unsupported';}return 'single_key';}
function legacyDirection(actions:string[],extra:VirtualExtra):VirtualDirection|undefined{if(actions.length!==4){return undefined;}return {mode:'eight_way',up:actions[0],down:actions[2],left:actions[1],right:actions[3],axisUp:'',axisDown:'',axisLeft:'',axisRight:'',deadzone:extra.deadzonePercent};}
function migratePlan(input:VirtualPlan):VirtualPlan {
 if(!input||!Array.isArray(input.controls)){return input;}
 if(input.controls.some((item:VirtualControl)=>!item||typeof item!=='object'||(Array.isArray(item.actions)&&item.actions.length>8))){return input;}
 const controls=input.controls.map((item:VirtualControl):VirtualControl=>{
  const extra:VirtualExtra=item.extra&&typeof item.extra==='object'?{pressCanBeDragged:item.extra.pressCanBeDragged===true,pressAndLock:item.extra.pressAndLock===true,autoHide:item.extra.autoHide===true,deadzonePercent:typeof item.extra.deadzonePercent==='number'?item.extra.deadzonePercent:0.1,sensitivity:typeof item.extra.sensitivity==='number'?item.extra.sensitivity:50,zoomFactor:typeof item.extra.zoomFactor==='number'?item.extra.zoomFactor:1.5,direction:typeof item.extra.direction==='string'?item.extra.direction:'',mouseMove:typeof item.extra.mouseMove==='string'?item.extra.mouseMove:'',dragType:typeof item.extra.dragType==='string'?item.extra.dragType:'mouse',moveToClick:item.extra.moveToClick===true}:defaultVirtualExtra();
  const kind=typeof item.kind==='string'?item.kind:'unsupported';
  const source:VirtualSourceType=typeof item.sourceType==='string'?item.sourceType:legacySource(kind);
  const actions=Array.isArray(item.actions)?item.actions.slice(0,8):[];
  const macro:VirtualMacroStep[]=Array.isArray(item.macro)?item.macro.slice():[];
  let wheel:VirtualWheel|undefined=item.wheel;
  if(!wheel&&kind==='wheel'){wheel={vertical:true,continuous:false,sensitivity:extra.sensitivity,direction:'up'};}
  let direction:VirtualDirection|undefined=item.direction;
  if(!direction&&kind==='direction'){direction=legacyDirection(actions,extra);}
  const output:VirtualControl={id:item.id,kind:item.kind,sourceType:source,label:typeof item.label==='string'?item.label:'',name:typeof item.name==='string'?item.name:'',x:item.x,y:item.y,radius:item.radius,opacity:item.opacity,visible:item.visible!==false,draggable:item.draggable===true,ownerId:typeof item.ownerId==='string'?item.ownerId:'',order:typeof item.order==='number'?item.order:0,actions:kind==='direction'?[]:actions,enabled:item.enabled!==false,issues:Array.isArray(item.issues)?item.issues.slice():[],extra:extra,macro:macro};
  if(wheel){output.wheel=wheel;}if(direction){output.direction=direction;}
  return output;
 });
 const camera=input.camera?{enabled:input.camera.enabled,zone:input.camera.zone,sensitivityX:input.camera.sensitivityX,sensitivityY:input.camera.sensitivityY,dragType:typeof input.camera.dragType==='string'?input.camera.dragType:'mouse',mouseMove:typeof input.camera.mouseMove==='string'?input.camera.mouseMove:'relative',moveToClick:input.camera.moveToClick===true,autoHide:input.camera.autoHide===true,gameTouchForbidden:input.camera.gameTouchForbidden===true}:undefined;
 const output:VirtualPlan={formatVersion:input.formatVersion,name:input.name,source:input.source,coordinateSpace:'global',controls:controls,issues:Array.isArray(input.issues)?input.issues.slice():[],canActivate:input.canActivate===true};
 if(camera){output.camera=camera;}
 return output;
}
export function publicVirtualPlan(input:VirtualPlan):VirtualPlan|undefined {
 const migrated=migratePlan(input);if(!validateVirtualPlan(migrated)){return undefined;}
 const plan=migrated;
 const issues=plan.issues.filter((value:string)=>PLAN_ISSUES.includes(value));
 const controls=plan.controls.map((item:VirtualControl):VirtualControl=>{
  const warnings=item.issues.filter((value:string)=>CONTROL_ISSUES.includes(value));
  const macro:VirtualMacroStep[]=item.macro.map((step:VirtualMacroStep):VirtualMacroStep=>({action:step.action,delayMs:step.delayMs,token:step.token,keyLabel:step.keyLabel,keyName:step.keyName,keyType:step.keyType}));
  const output:VirtualControl={id:item.id,kind:item.kind,sourceType:item.sourceType,label:item.label,name:item.name,x:item.x,y:item.y,radius:item.radius,opacity:item.opacity,visible:item.visible,draggable:item.draggable,ownerId:item.ownerId,order:item.order,actions:item.actions.slice(),enabled:item.enabled&&warnings.length===item.issues.length,issues:warnings,extra:{pressCanBeDragged:item.extra.pressCanBeDragged,pressAndLock:item.extra.pressAndLock,autoHide:item.extra.autoHide,deadzonePercent:item.extra.deadzonePercent,sensitivity:item.extra.sensitivity,zoomFactor:item.extra.zoomFactor,direction:item.extra.direction,mouseMove:item.extra.mouseMove,dragType:item.extra.dragType,moveToClick:item.extra.moveToClick},macro:macro};
  if(item.wheel){output.wheel={vertical:item.wheel.vertical,continuous:item.wheel.continuous,sensitivity:item.wheel.sensitivity,direction:item.wheel.direction};}
  if(item.direction){output.direction={mode:item.direction.mode,up:item.direction.up,down:item.direction.down,left:item.direction.left,right:item.direction.right,axisUp:item.direction.axisUp,axisDown:item.direction.axisDown,axisLeft:item.direction.axisLeft,axisRight:item.direction.axisRight,deadzone:item.direction.deadzone};}
  return output;
 });
 const source=['builtin','official','import','local'].includes(plan.source)?plan.source:'import';
 const output:VirtualPlan={formatVersion:1,name:plan.name,source:source,coordinateSpace:'global',controls:controls,issues:issues,canActivate:plan.canActivate&&issues.length===plan.issues.length};
 if(plan.camera){output.camera={enabled:plan.camera.enabled,zone:plan.camera.zone,sensitivityX:plan.camera.sensitivityX,sensitivityY:plan.camera.sensitivityY,dragType:plan.camera.dragType,mouseMove:plan.camera.mouseMove,moveToClick:plan.camera.moveToClick,autoHide:plan.camera.autoHide,gameTouchForbidden:plan.camera.gameTouchForbidden};}
 return validateVirtualPlan(output)?output:undefined;
}
