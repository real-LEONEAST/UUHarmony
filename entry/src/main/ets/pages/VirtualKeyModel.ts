// SPDX-License-Identifier: GPL-3.0-only
export type VirtualControlKind='key'|'mouse'|'combo'|'direction'|'wheel'|'folder_list'|'folder_round'|'visibility'|'macro'|'function'|'gamepad'|'unsupported';
export type VirtualSourceType='single_key'|'combination_key'|'function_key'|'directional_mouse_scroll'|'oneway_mouse_scroll'|'collection_table'|'collection_round'|'letter_wheel'|'direction_swipehold'|'macro_key'|'unsupported';
export type VirtualMacroAction='click'|'press'|'release'|'delay';
export type VirtualDirectionMode='eight_way'|'swipe_hold';
export interface VirtualExtra {
 pressCanBeDragged:boolean; pressAndLock:boolean; autoHide:boolean;
 deadzonePercent:number; sensitivity:number; zoomFactor:number;
 direction:string; mouseMove:string; dragType:string; moveToClick:boolean;
}
export interface VirtualWheel {
 direction:string; vertical:boolean; continuous:boolean; sensitivity:number;
}
export interface VirtualDirection {
 deadzone:number; mode:VirtualDirectionMode; up:string; down:string; left:string; right:string;
 axisUp:string; axisDown:string; axisLeft:string; axisRight:string;
}
export interface VirtualMacroStep {
 action:VirtualMacroAction; delayMs:number; token:string;
 keyLabel:string; keyName:string; keyType:string;
}
export interface VirtualControl {
 id:string; kind:VirtualControlKind; sourceType:VirtualSourceType; label:string; name:string; x:number; y:number;
 radius:number; opacity:number; visible:boolean; draggable:boolean; ownerId:string; order:number;
 actions:string[]; enabled:boolean; issues:string[];
 extra:VirtualExtra; macro:VirtualMacroStep[]; wheel?:VirtualWheel; direction?:VirtualDirection;
}
export interface VirtualCamera {
 enabled:boolean; zone:'full'|'right_half'; sensitivityX:number; sensitivityY:number;
 dragType:string; mouseMove:string; moveToClick:boolean; autoHide:boolean; gameTouchForbidden:boolean;
}
export interface VirtualPlan {
 formatVersion:number; name:string; source:string; coordinateSpace:'global'; controls:VirtualControl[];
 issues:string[]; canActivate:boolean; camera?:VirtualCamera;
}
export interface PlanAdaptResult {ok:boolean; plan?:VirtualPlan; error:string;}
export function defaultVirtualExtra():VirtualExtra {
 return {pressCanBeDragged:false,pressAndLock:false,autoHide:false,deadzonePercent:0.1,sensitivity:50,zoomFactor:1.5,direction:'',mouseMove:'',dragType:'mouse',moveToClick:false};
}
export function isVirtualActionToken(token:string):boolean {
 if(/^k:([1-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-4])$/.test(token)){return true;}
 if(/^m:(1|2|4|8|16)$/.test(token)){return true;}
 if(/^g:(1|2|4|8|16|32|64|128|256|512|1024|4096|8192|16384|32768)$/.test(token)){return true;}
 if(/^gt:[12]$/.test(token)){return true;}
 if(/^ga:(ls|rs):[xy]:-?1$/.test(token)){return true;}
 if(/^f:(keyboard_switch|quick_zoom|right_mouse_mode|wheel_up|wheel_down)$/.test(token)){return true;}
 return false;
}
