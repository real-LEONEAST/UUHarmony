// SPDX-License-Identifier: GPL-3.0-only
import { VirtualPlan,VirtualControl } from './VirtualKeyModel';
import { adaptUuPlan } from './UuPlanAdapter';
import { validateVirtualPlan } from './VirtualPlanValidation';
// Raw source is authoritative only for unedited official entries.
export function upgradeKnownVirtualPlan(saved:VirtualPlan,raw:string,_sha256?:string,edited:boolean=true):VirtualPlan {
 if(!validateVirtualPlan(saved)){return saved;}
 const converted=adaptUuPlan(raw,'official');if(!converted.ok||!converted.plan){return saved;}
 if(edited){return saved;}
 return validateVirtualPlan(converted.plan)?converted.plan:saved;
}
export function isOfficialVirtualPlan(plan:VirtualPlan):boolean {return plan.source==='official';}
export function isUserCopy(plan:VirtualPlan):boolean {return plan.source==='local'||plan.source==='import';}

export function planHasUserChanges(saved:VirtualPlan,raw:string):boolean {
 const converted=adaptUuPlan(raw,'official');
 if(!converted.ok||!converted.plan||converted.plan.name!==saved.name||converted.plan.controls.length!==saved.controls.length){return true;}
 if(saved.camera&&(!converted.plan.camera||saved.camera.enabled!==converted.plan.camera.enabled||saved.camera.sensitivityX!==converted.plan.camera.sensitivityX||saved.camera.sensitivityY!==converted.plan.camera.sensitivityY)){return true;}
 for(const item of converted.plan.controls){
  const old=saved.controls.find((value:VirtualControl)=>value.id===item.id);
  if(!old||old.label!==item.label||old.ownerId!==item.ownerId||old.order!==item.order||Math.abs(old.x-item.x)>0.0001||Math.abs(old.y-item.y)>0.0001||Math.abs(old.radius-item.radius)>0.0001||Math.abs(old.opacity-item.opacity)>0.0001||old.name!==item.name||old.visible!==item.visible||(old.enabled&&(old.draggable!==item.draggable||old.kind!==item.kind||old.actions.join(',')!==item.actions.join(',')))){return true;}
 }
 return false;
}