// SPDX-License-Identifier: GPL-3.0-only
import { VirtualControl, VirtualControlKind, VirtualPlan, PlanAdaptResult, VirtualCamera, VirtualSourceType, VirtualExtra, VirtualMacroStep, VirtualWheel, VirtualDirection, defaultVirtualExtra, isVirtualActionToken } from './VirtualKeyModel';
interface Position { layout?:string; rel_x?:number; rel_y?:number; }
interface Icon { position?:Position; visibility?:boolean; radius?:number; alpha?:number; }
interface Extra { press_can_be_dragged?:boolean; press_and_lock?:boolean; auto_hide?:boolean; deadzone_percent?:number; sensitivity?:number; zoom_factor?:number; direction?:string; mouse_move?:string; type?:string; move_to_click?:boolean; }
interface Collection { owner_id?:Object|null; index?:number; }
interface SubVirtualKey { type?:string; label?:string; display_name?:string; extra?:Extra; }
interface RawMacroStep { action?:string; delay?:number; virtual_key?:SubVirtualKey; }
interface UuControl {id?:Object|null; type?:string; label?:string; display_name?:string; icon?:Icon; extra?:Extra; collection_info?:Collection; macro_sequence?:RawMacroStep[];}
interface UuConfig {name?:string; source?:string;}
interface UuDrag {enable?:boolean; type?:string; move_to_click?:boolean; mouse_move?:string;}
interface UuScene {drag?:UuDrag;}
interface UuViewConfig {zone?:string; sensitivity_x?:number; sensitivity_y?:number;}
interface UuView {is_open?:boolean; auto_hide_open?:boolean; game_touch_forbidden?:boolean; config?:UuViewConfig; in_scene?:UuScene;}
interface UuRoot {config_info?:UuConfig; game_view_control?:UuView; virtual_keys?:UuControl[];}
export function isBoundedVirtualJson(text:string):boolean {
 let size=0,depth=0,quote=false,escape=false;
 for(let i=0;i<text.length;i++){
  const c=text.charCodeAt(i);if(c<0x80){size++;}else if(c<0x800){size+=2;}else if(c>=0xD800&&c<=0xDBFF){const low=text.charCodeAt(++i);if(!(low>=0xDC00&&low<=0xDFFF)){return false;}size+=4;}else if(c>=0xDC00&&c<=0xDFFF){return false;}else{size+=3;}
  if(size>1048576){return false;}const ch=text.charAt(i);
  if(quote){if(escape){escape=false;}else if(ch==='\\'){escape=true;}else if(ch==='"'){quote=false;}}
  else if(ch==='"'){quote=true;}else if(ch==='{'||ch==='['){if(++depth>32){return false;}}else if(ch==='}'||ch===']'){if(--depth<0){return false;}}
 }
 return !quote&&depth===0;
}
function text(value:string|undefined,max:number):string {return typeof value==='string'?value.slice(0,max).replace(/[\x00-\x1f\x7f]/g,''):'';}
const NAMED_KEYS:Map<string,number>=new Map<string,number>([
 ['ESCAPE',27],['SPACE',32],['ENTER',13],['TAB',9],['DEL',8],['BACKSPACE',8],['FORWARD_DEL',46],['DELETE',46],
 ['PAGE_UP',33],['PAGE_DOWN',34],['MOVE_HOME',36],['HOME',36],['MOVE_END',35],['END',35],['INSERT',45],
 ['CAPS_LOCK',20],['SCROLL_LOCK',145],['NUM_LOCK',144],['SYSRQ',44],['APPLICATIONS',93],
 ['LEFT_BRACKET',219],['RIGHT_BRACKET',221],['BACKSLASH',220],['SLASH',191],['EQUALS',187],['GRAVE',192],
 ['COMMA',188],['PERIOD',190],['SEMICOLON',186],['APOSTROPHE',222],['MINUS',189],
 ['NUMPAD_ADD',107],['NUMPAD_SUBTRACT',109],['NUMPAD_MULTIPLY',106],['NUMPAD_DIVIDE',111],['NUMPAD_DOT',110],['NUMPAD_ENTER',13],
 ['CTRL_LEFT',162],['CTRL_RIGHT',163],['SHIFT_LEFT',160],['SHIFT_RIGHT',161],['ALT_LEFT',164],['ALT_RIGHT',165],['WINDOW',91],
 ['DPAD_UP',38],['DPAD_DOWN',40],['DPAD_LEFT',37],['DPAD_RIGHT',39]
]);
const GAMEPAD_KEYS:Map<string,string>=new Map<string,string>([
 ['gamepad_a','g:4096'],['gamepad_b','g:8192'],['gamepad_x','g:16384'],['gamepad_y','g:32768'],
 ['gamepad_lb','g:256'],['gamepad_rb','g:512'],['gamepad_back','g:32'],['gamepad_start','g:16'],
 ['gamepad_ls','g:64'],['gamepad_rs','g:128'],['gamepad_xbox','g:1024'],['gamepad_lt','gt:1'],['gamepad_rt','gt:2']
]);
function numericKey(label:string):number {
 if(/^[A-Z]$/.test(label)){return label.charCodeAt(0);}
 if(/^[0-9]$/.test(label)){return label.charCodeAt(0);}
 if(/^F([1-9]|1[0-2])$/.test(label)){return 111+Number(label.slice(1));}
 if(/^NUMPAD_[0-9]$/.test(label)){return 96+Number(label.slice(7));}
 const named=NAMED_KEYS.get(label);return named===undefined?0:named;
}
function keyToken(label:string):string {
 if(label==='MOUSE_PRIMARY'){return 'm:1';}if(label==='MOUSE_SECONDARY'){return 'm:2';}if(label==='MOUSE_TERTIARY'){return 'm:4';}
 if(label==='MOUSE_BACK'){return 'm:8';}if(label==='MOUSE_FORWARD'){return 'm:16';}
 const named=GAMEPAD_KEYS.get(label);if(named){return named;}
 const code=numericKey(label);return code>0?'k:'+code:'';
}
function isGamepadLabel(label:string):boolean {return GAMEPAD_KEYS.has(label);}
function parseExtra(source:Extra|undefined):VirtualExtra {
 const out=defaultVirtualExtra();
 if(!source||typeof source!=='object'){return out;}
 if(typeof source.press_can_be_dragged==='boolean'){out.pressCanBeDragged=source.press_can_be_dragged;}
 if(typeof source.press_and_lock==='boolean'){out.pressAndLock=source.press_and_lock;}
 if(typeof source.auto_hide==='boolean'){out.autoHide=source.auto_hide;}
 if(typeof source.deadzone_percent==='number'&&Number.isFinite(source.deadzone_percent)){out.deadzonePercent=source.deadzone_percent;}
 if(typeof source.sensitivity==='number'&&Number.isFinite(source.sensitivity)){out.sensitivity=source.sensitivity;}
 if(typeof source.zoom_factor==='number'&&Number.isFinite(source.zoom_factor)){out.zoomFactor=source.zoom_factor;}
 if(typeof source.direction==='string'){out.direction=source.direction;}
 if(typeof source.mouse_move==='string'){out.mouseMove=source.mouse_move;}
 if(typeof source.type==='string'){out.dragType=source.type;}
 if(typeof source.move_to_click==='boolean'){out.moveToClick=source.move_to_click;}
 return out;
}
function directionFor(label:string,extra:VirtualExtra,swipe:boolean):VirtualDirection {
 const spec=text(extra.direction,64)||label||'W+A+S+D';
 const joystick=(stick:string):VirtualDirection=>({mode:'eight_way',up:'ga:'+stick+':y:-1',down:'ga:'+stick+':y:1',left:'ga:'+stick+':x:-1',right:'ga:'+stick+':x:1',axisUp:stick,axisDown:stick,axisLeft:stick,axisRight:stick,deadzone:extra.deadzonePercent});
 if(spec.includes('gamepad_joystick_left')||spec==='ls'){return joystick('ls');}
 if(spec.includes('gamepad_joystick_right')||spec==='rs'){return joystick('rs');}
 if(spec.includes('gamepad_dpad')||spec.includes('DPAD_UP')||spec.includes('DPAD_DOWN')){
  return {mode:'swipe_hold',up:'g:1',down:'g:2',left:'g:4',right:'g:8',axisUp:'',axisDown:'',axisLeft:'',axisRight:'',deadzone:extra.deadzonePercent};
 }
 const keys=spec.split('+');const tokens:string[]=[];
 for(const part of keys){const token=keyToken(part.trim());if(token&&!tokens.includes(token)){tokens.push(token);}}
 const pick=(candidates:string[]):string=>{for(const token of tokens){if(candidates.includes(token)){return token;}}return '';};
 let up=pick(['k:87','k:38']),down=pick(['k:83','k:40']),left=pick(['k:65','k:37']),right=pick(['k:68','k:39']);
 const ordered=tokens.length===4?tokens:[];
 if(ordered.length&&(!up||!down||!left||!right)){up=ordered[0];left=ordered[1];down=ordered[2];right=ordered[3];}
 return {mode:swipe?'swipe_hold':'eight_way',up:up,down:down,left:left,right:right,axisUp:'',axisDown:'',axisLeft:'',axisRight:'',deadzone:extra.deadzonePercent};
}
function macroStep(raw:RawMacroStep,ids:Set<string>,index:number):VirtualMacroStep|null {
 if(!raw||typeof raw!=='object'){return null;}
 if(raw.action==='delay'){if(typeof raw.delay!=='number'||!Number.isFinite(raw.delay)||raw.delay<0||raw.delay>10000){return null;}return {action:'delay',delayMs:Math.round(raw.delay),token:'',keyLabel:'',keyName:'',keyType:''};}
 if(raw.action!=='click'&&raw.action!=='press'&&raw.action!=='release'){return null;}
 let token='',label='',name='',type='';
 const sub=raw.virtual_key;
 if(sub&&typeof sub==='object'){
  label=text(sub.label,128);name=text(sub.display_name,80)||label;type=text(sub.type,40);
  if(type==='function_key'&&label==='keyboard_switch'){token='f:keyboard_switch';}
  else if(type==='oneway_mouse_scroll'&&(sub.extra?.direction==='up'||sub.extra?.direction==='down')){token='f:wheel_'+sub.extra.direction;}
  else if(label){token=keyToken(label);}
 }
 return {action:raw.action,delayMs:0,token:token,keyLabel:label,keyName:name,keyType:type};
}
function uniqueId(base:string,ids:Set<string>):string {
 if(!ids.has(base)){return base;}
 let n=1;
 while(true){const suffix='-'+n;const candidate=base.slice(0,128-suffix.length)+suffix;if(!ids.has(candidate)){return candidate;}n++;}
}
function normalizeId(value:Object|null|undefined,index:number,source:string,ids:Set<string>):string {
 if(value===undefined||value===null){return uniqueId(source+'-'+index,ids);}
 if(typeof value==='number'){return Number.isInteger(value)&&Number.isFinite(value)?uniqueId(String(value),ids):'';}
 if(typeof value!=='string'){return '';}
 if(value.length>128||/[\x00-\x1f\x7f]/.test(value)){return '';}
 if(value.length===0){return uniqueId(source+'-'+index,ids);}
 return uniqueId(value,ids);
}
function normalizeOwnerId(value:Object|null|undefined):string|null {
 if(value===undefined){return '';}
 if(value===null){return null;}
 if(typeof value==='number'){return Number.isInteger(value)&&Number.isFinite(value)?String(value):null;}
 if(typeof value!=='string'){return null;}
 if(value.length>128||/[\x00-\x1f\x7f]/.test(value)){return null;}
 return value;
}
function finite(value:number|undefined,min:number,max:number,fallback:number):number {
 return typeof value==='number'&&Number.isFinite(value)&&value>=min&&value<=max?value:fallback;
}
function cameraFrom(view:UuView|undefined):VirtualCamera|undefined {
 if(!view||typeof view!=='object'||view.is_open!==true){return undefined;}
 const config=view.config;
 const zone=config?.zone==='right_half'?'right_half':'full';
 const rawX=config?.sensitivity_x,rawY=config?.sensitivity_y;
 const sensitivityX=typeof rawX==='number'&&Number.isFinite(rawX)&&rawX>=0.05?Math.max(0.1,Math.min(10,rawX/4)):1;
 const sensitivityY=typeof rawY==='number'&&Number.isFinite(rawY)&&rawY>=0.05?Math.max(0.1,Math.min(10,rawY/3)):1;
 const drag=view.in_scene?.drag;
 const dragType=drag?.type==='left'||drag?.type==='middle'||drag?.type==='right'?drag.type:'mouse';
 const mouseMove=drag?.mouse_move==='absolute'?'absolute':'relative';
 return {enabled:true,zone:zone,sensitivityX:sensitivityX,sensitivityY:sensitivityY,dragType:dragType,mouseMove:mouseMove,moveToClick:drag?.move_to_click===true,autoHide:view.auto_hide_open===true,gameTouchForbidden:view.game_touch_forbidden===true};
}
function sourceTypeOf(type:string):VirtualSourceType {
 if(type==='single_key'){return 'single_key';}if(type==='combination_key'){return 'combination_key';}if(type==='function_key'){return 'function_key';}if(type==='directional_mouse_scroll'){return 'directional_mouse_scroll';}if(type==='oneway_mouse_scroll'){return 'oneway_mouse_scroll';}if(type==='collection_table'){return 'collection_table';}if(type==='collection_round'){return 'collection_round';}if(type==='letter_wheel'){return 'letter_wheel';}if(type==='direction_swipehold'){return 'direction_swipehold';}if(type==='macro_key'){return 'macro_key';}return 'unsupported';
}
function classify(u:UuControl,label:string,extra:VirtualExtra,ids:Set<string>,index:number):{kind:VirtualControlKind;source:VirtualSourceType;actions:string[];issues:string[];enabled:boolean;macro:VirtualMacroStep[];wheel?:VirtualWheel;direction?:VirtualDirection;} {
 const issues:string[]=[];let actions:string[]=[];let kind:VirtualControlKind='unsupported';let enabled=true;let macro:VirtualMacroStep[]=[];let wheel:VirtualWheel|undefined=undefined;let direction:VirtualDirection|undefined=undefined;
 const type=typeof u.type==='string'?u.type:'';
 const source:VirtualSourceType=sourceTypeOf(type);
 if(type==='single_key'&&label==='visibility_switch'){kind='visibility';}
 else if(type==='single_key'&&isGamepadLabel(label)){kind='gamepad';actions=[keyToken(label)];}
 else if(type==='single_key'){
  const caption=text(u.display_name,80);
  const legacy=caption==='Caps'?'CAPS_LOCK':caption===']'?'RIGHT_BRACKET':caption==='['?'LEFT_BRACKET':'';
  const token=keyToken(label||legacy);kind=token.startsWith('m:')?'mouse':'key';if(token){actions=[token];}else{enabled=false;issues.push('unknown_key');}}
 else if(type==='combination_key'){
  kind='combo';const pieces=label.split('+');if(pieces.length<2||pieces.length>8){enabled=false;issues.push('invalid_combination');}
  else{for(const part of pieces){const token=keyToken(part.trim());if(!token||actions.includes(token)){enabled=false;issues.push('unknown_combination');break;}actions.push(token);}}
 }
 else if(type==='letter_wheel'||type==='direction_swipehold'){
  kind='direction';direction=directionFor(label,extra,type==='direction_swipehold');
  if(!direction.up||!direction.down||!direction.left||!direction.right){enabled=false;issues.push('unknown_direction');actions=[];}
 }
 else if(type==='directional_mouse_scroll'||type==='oneway_mouse_scroll'){
  kind='wheel';wheel={vertical:type==='directional_mouse_scroll',continuous:type==='directional_mouse_scroll',sensitivity:extra.sensitivity,direction:extra.direction==='down'?'down':'up'};
 }
 else if(type==='collection_table'){kind='folder_list';}
 else if(type==='collection_round'){kind='folder_round';}
 else if(type==='function_key'){
  kind='function';const name=label.replace(/[^a-z_]/g,'').toLowerCase();
  if(name==='quick_zoom'||name==='right_mouse_mode'||name==='keyboard_switch'){actions=['f:'+name];}
  else{enabled=false;issues.push('unverified_local_function');}
 }
 else if(type==='macro_key'){
  kind='macro';const sequence=u.macro_sequence;
  if(!Array.isArray(sequence)||sequence.length===0||sequence.length>256){enabled=false;issues.push('macro_invalid');}
  else{
   for(let s=0;s<sequence.length;s++){const step=macroStep(sequence[s],ids,s);if(!step){enabled=false;issues.push('macro_invalid');break;}
    if(step.action!=='delay'&&(!step.token||!isVirtualActionToken(step.token))){enabled=false;issues.push('macro_unknown_key');}
    macro.push(step);
   }
   if(enabled&&macro.every((step:VirtualMacroStep)=>step.action==='delay')){enabled=false;issues.push('macro_invalid');}
   let total=0;for(const step of macro){total+=step.delayMs;}if(total>600000){enabled=false;issues.push('macro_too_long');}
  }
 }
 else{enabled=false;issues.push(type==='function_key'?'unverified_local_function':'unknown_control');}
 if(!Number.isFinite(extra.deadzonePercent)||extra.deadzonePercent<0||extra.deadzonePercent>100){enabled=false;issues.push('invalid_deadzone');}
 if(!Number.isFinite(extra.sensitivity)||extra.sensitivity<0||extra.sensitivity>1000){enabled=false;issues.push('invalid_sensitivity');}
 if(!Number.isFinite(extra.zoomFactor)||extra.zoomFactor<0.1||extra.zoomFactor>10){enabled=false;issues.push('invalid_zoom');}
 if(extra.moveToClick&&kind!=='direction'){issues.push('move_to_click_ignored');}
 if(extra.pressAndLock&&kind!=='key'&&kind!=='mouse'&&kind!=='combo'&&kind!=='gamepad'&&kind!=='function'){enabled=false;issues.push('press_lock_unsupported');}
 return {kind:kind,source:source,actions:actions,issues:issues,enabled:enabled,macro:macro,wheel:wheel,direction:direction};
}
export function adaptUuPlan(raw:string,source:string):PlanAdaptResult {
 const fail=(error:string):PlanAdaptResult=>({ok:false,error:error});
 if(typeof raw!=='string'){return fail('size_or_depth');}
 const body=raw.charCodeAt(0)===0xFEFF?raw.slice(1):raw;
 if(!isBoundedVirtualJson(body)){return fail('size_or_depth');}
 let parsed:UuRoot|UuRoot[];try{parsed=JSON.parse(body) as UuRoot|UuRoot[];}catch(_){return fail('invalid_json');}
 if(Array.isArray(parsed)){if(parsed.length!==1){return fail('root_count');}parsed=parsed[0];}
 if(!parsed||typeof parsed!=='object'||!Array.isArray(parsed.virtual_keys)||parsed.virtual_keys.length>128){return fail('invalid_controls');}
 const controls:VirtualControl[]=[];const ids:Set<string>=new Set();const issues:string[]=[];
 for(let i=0;i<parsed.virtual_keys.length;i++){
  const u=parsed.virtual_keys[i];if(!u||typeof u!=='object'||!u.icon||!u.icon.position){return fail('invalid_control');}
  const pos=u.icon.position;if(pos.layout!=='global'||typeof pos.rel_x!=='number'||typeof pos.rel_y!=='number'||!Number.isFinite(pos.rel_x)||!Number.isFinite(pos.rel_y)||pos.rel_x<0||pos.rel_x>100||pos.rel_y<0||pos.rel_y>100){return fail('invalid_position');}
  const radius=u.icon.radius;if(typeof radius!=='number'||!Number.isFinite(radius)||radius<=0||radius>300){return fail('invalid_radius');}
  const rawAlpha=u.icon.alpha===undefined?1:u.icon.alpha;const alpha=typeof rawAlpha==='number'&&Number.isFinite(rawAlpha)&&rawAlpha>1&&rawAlpha<=100?rawAlpha/100:rawAlpha;if(typeof alpha!=='number'||!Number.isFinite(alpha)||alpha<0||alpha>1){return fail('invalid_alpha');}
  const id=normalizeId(u.id,i,source,ids);if(!id){return fail('invalid_id');}ids.add(id);
  if(typeof u.label!=='string'||u.label.length>128||/[\x00-\x1f\x7f]/.test(u.label)){return fail('invalid_binding');}
  const label=u.label,name=text(u.display_name,80)||label;
  const extra=parseExtra(u.extra);
  const cls=classify(u,label,extra,ids,i);
  const ownerId=normalizeOwnerId(u.collection_info?.owner_id);if(ownerId===null){return fail('invalid_folder_owner');}
  const order=u.collection_info?.index===undefined?0:u.collection_info.index;
  if(!Number.isInteger(order)||order<0||order>127){return fail('invalid_folder_order');}
  const control:VirtualControl={id:id,kind:cls.kind,sourceType:cls.source,label:label,name:name,x:pos.rel_x/100,y:pos.rel_y/100,radius:radius,opacity:alpha,visible:u.icon.visibility!==false,draggable:(cls.kind==='combo'||cls.kind==='mouse'||cls.kind==='key'||cls.kind==='gamepad'||cls.kind==='direction')&&extra.pressCanBeDragged,ownerId:ownerId,order:order,actions:cls.actions,enabled:cls.enabled,issues:cls.issues,extra:extra,macro:cls.macro};
  if(cls.wheel){control.wheel=cls.wheel;}if(cls.direction){control.direction=cls.direction;}
  controls.push(control);
 }
 for(const control of controls){if(control.ownerId&&(control.kind==='folder_list'||control.kind==='folder_round')){return fail('nested_folder_unsupported');}}
 const slots:Set<string>=new Set();
 for(const control of controls){if(!control.ownerId){continue;}if(control.kind==='folder_list'||control.kind==='folder_round'){return fail('nested_folder_unsupported');}const slot=control.ownerId+':'+control.order;if(slots.has(slot)){return fail('duplicate_folder_order');}slots.add(slot);const parent=controls.find((c:VirtualControl)=>c.id===control.ownerId);if(!parent||(parent.kind!=='folder_list'&&parent.kind!=='folder_round')||parent.ownerId||control.id===control.ownerId){return fail('invalid_folder_owner');}}
 const camera=cameraFrom(parsed.game_view_control);
 if(parsed.game_view_control?.is_open&&!camera){issues.push('game_view_control_unverified');}
 if(parsed.game_view_control?.auto_hide_open&&!camera){issues.push('scene_auto_hide_unverified');}
 if(parsed.game_view_control?.game_touch_forbidden&&!camera){issues.push('game_touch_forbidden_unverified');}
 const plan:VirtualPlan={formatVersion:1,name:text(parsed.config_info?.name,80)||'未命名方案',source:source,coordinateSpace:'global',controls:controls,issues:issues,canActivate:issues.length===0};if(camera){plan.camera=camera;}
 return {ok:true,plan:plan,error:''};
}
