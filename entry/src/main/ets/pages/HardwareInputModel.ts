import { MobileInput, RemoteInput } from './MobileInput';

export type MacModifierMode = 'standard' | 'ctrl' | 'alt';

// KeyCode values are from the installed API26 @ohos.multimodalInput.keyCode.d.ts.
// These are physical Windows VK positions; text/IME entry remains in TextInput.
// System Home/Back/power/media keys and ambiguous locale symbols stay local.
export function harmonyKeyToVk(code:number,mac:boolean=false,mode:MacModifierMode='standard'):number|undefined {
  if(!Number.isInteger(code)){return undefined;}
  // Swap only physical modifier positions, preserving left/right. Soft keys
  // and saved shortcuts already contain the intended logical VKs.
  if(mac && mode!=='standard'){
    const physical=mode==='ctrl'?2072:2045;
    const logical=mode==='ctrl'?162:164;
    if(code===physical||code===physical+1){return 91+(code-physical);}
    if(code===2076||code===2077){return logical+(code-2076);}
  }
  if(code>=2000&&code<=2009){return 48+code-2000;}
  if(code>=2017&&code<=2042){return 65+code-2017;}
  if(code>=2090&&code<=2101){return 112+code-2090;}
  if(code>=2103&&code<=2112){return 96+code-2103;}
  switch(code){
    case 2012:return 38;case 2013:return 40;case 2014:return 37;case 2015:return 39;
    case 2043:return 188;case 2044:return 190;
    case 2045:return 164;case 2046:return 165;case 2047:return 160;case 2048:return 161;
    case 2049:return 9;case 2050:return 32;case 2054:return 13;case 2055:return 8;
    case 2056:return 192;case 2057:return 189;case 2058:return 187;
    case 2059:return 219;case 2060:return 221;case 2061:return 220;
    case 2062:return 186;case 2063:return 222;case 2064:return 191;
    case 2067:return 93;case 2068:return 33;case 2069:return 34;case 2070:return 27;case 2071:return 46;
    case 2072:return 162;case 2073:return 163;case 2074:return 20;case 2075:return 145;
    case 2076:return 91;case 2077:return 92;case 2079:return 44;case 2080:return 19;
    case 2081:return 36;case 2082:return 35;case 2083:return 45;
    case 2102:return 144;case 2113:return 111;case 2114:return 106;case 2115:return 109;
    case 2116:return 107;case 2117:return 110;case 2118:return 108;
    // 0xe8 is an internal Mac-only marker for extended Return. Windows retains VK_RETURN.
    case 2119:return mac?0xe8:13;case 2120:return mac?0x92:undefined;
    default:return undefined;
  }
}

// Windows VK classification for atomic edit keys and held modifiers.
export function isModifierVk(vk:number):boolean {return vk===91||vk===92||(vk>=160&&vk<=165);}
export function isAtomicEditKey(vk:number):boolean {return vk===8||vk===9||vk===46;}
// Direction keys must replay a press while the desktop OS sends key-repeat
// Down events. The first press remains held until the matching Up event.
export function isRepeatableNavigationKey(vk:number):boolean {return vk===37||vk===38||vk===39||vk===40;}

export type HardwareMouseKind='move'|'down'|'up';
export type HardwarePointerSource='mouse'|'touch';

// Use separate instances if mouse and keyboard capture have different switches.
// Root still calls SessionClient.releaseInputs on every reset: its native registry
// provides cleanup even if a release cannot be queued through the ordinary sink.
export class HardwareInput {
  private sink:(events:RemoteInput[])=>boolean;
  private pointer:MobileInput;
  private capture:boolean=false;private focused:boolean=false;private ready:boolean=false;
  private keys:Map<number,number>=new Map();
  private buttons:number[]=[];
  // Atomic entries have already sent Up. Only plain edit keys may repeat.
  private atomicKeys:Map<number,'edit'|'chord'>=new Map();
  private lastAtomicRepeatAt:number=0;
  private congested:()=>boolean=()=>false;
  private macTarget:()=>boolean;
  private keyboardDevice:string='';
  private keyboardMac:boolean=false;
  private modifierMode:MacModifierMode='standard';
  constructor(sink:(events:RemoteInput[])=>boolean,macTarget:()=>boolean=()=>false){this.macTarget=macTarget;this.sink=sink;this.pointer=new MobileInput(sink);}
  setKeyboardContext(device:string,mode:MacModifierMode):boolean {
    const mac=this.macTarget();
    const next:MacModifierMode=mac?mode:'standard';
    if(device===this.keyboardDevice&&mac===this.keyboardMac&&next===this.modifierMode){return true;}
    // Release the VKs recorded on Down before accepting a different mapping.
    // A failed sink requires the owning window's native release-all fallback.
    if(this.keys.size>0&&!this.cancel()){return false;}
    this.keyboardDevice=device;this.keyboardMac=mac;this.modifierMode=next;
    return true;
  }
  physicalCaptureExit(code:number):boolean {
    return harmonyKeyToVk(code)===13&&(this.keys.has(2072)||this.keys.has(2073))&&
      (this.keys.has(2045)||this.keys.has(2046));
  }
  private allowed():boolean{return this.capture&&this.focused&&this.ready;}
  setGate(capture:boolean,focused:boolean,ready:boolean):void {
    const next=capture&&focused&&ready;
    if(this.allowed()&&!next){this.cancel();}
    this.capture=capture;this.focused=focused;this.ready=ready;
  }
  setCongestionCheck(fn:()=>boolean):void {this.congested=fn;}
  hasPressedModifier():boolean {let found:boolean=false;this.keys.forEach((value:number)=>{if(isModifierVk(value)){found=true;}});return found;}
  // Clear modifiers recorded as held when the OS reports no modifiers active
  // (e.g. dropped modifier KeyUp without window blur). Keeps other held keys.
  releaseStaleModifiers():boolean {
    if(!this.allowed()){return false;}
    const staleCodes:number[]=[];
    const staleVks:number[]=[];
    this.keys.forEach((vk:number,code:number)=>{
      if(isModifierVk(vk)){
        staleCodes.push(code);
        if(!staleVks.includes(vk)){staleVks.push(vk);}
      }
    });
    if(staleVks.length===0){return true;}
    const events:RemoteInput[]=[];
    for(let i=staleVks.length-1;i>=0;i--){events.push({action:'kbd_release',key:staleVks[i]});}
    if(!this.sink(events)){return false;}
    for(const code of staleCodes){this.keys.delete(code);}
    return true;
  }
  // ArkUI consumption is independent of remote queue acceptance or a missing Down.
  capturesKey(code:number):boolean {
    return this.allowed()&&harmonyKeyToVk(code,this.macTarget(),this.modifierMode)!==undefined;
  }
  key(code:number,down:boolean,metaKey?:number):boolean {
    if(!this.allowed()){return false;}
    const held=this.keys.get(code);
    const vk=held??harmonyKeyToVk(code,this.macTarget(),this.modifierMode);if(vk===undefined){return false;}
    if(down){
      // Native already suppresses duplicate presses. Consume OS auto-repeat
      // locally rather than generating artificial key-up transitions.
      if(held!==undefined){
        const atomic=this.atomicKeys.get(code);
        if(atomic==='chord'||(atomic!=='edit'&&!isRepeatableNavigationKey(vk))){return true;}
        if(this.hasPressedModifier()||this.congested()){return true;}
        if(Date.now()-this.lastAtomicRepeatAt<140){return true;}
        if(!this.sink([{action:'kbd_press',key:vk},{action:'kbd_release',key:vk}])){return false;}
        this.lastAtomicRepeatAt=Date.now();return true;
      }
      if(!isModifierVk(vk)&&metaKey===0){
        // A lost Meta Up must not turn the next ordinary key into a remote command.
        for(const meta of [2076,2077]){
          if(this.keys.has(meta)&&!this.key(meta,false)){return false;}
        }
      }
      if(this.keys.size>=32){return false;}
      let same:boolean=false;this.keys.forEach((value:number)=>{if(value===vk){same=true;}});
      if(metaKey===1&&!isModifierVk(vk)&&!same&&!this.keys.has(2076)&&!this.keys.has(2077)){
        // Only the chord's final key arrived. The snapshot has no side, so map
        // left Meta through the user's mode and release it in the same batch.
        const meta=harmonyKeyToVk(2076,this.macTarget(),this.modifierMode);
        if(meta===undefined||!this.pointer.combo([meta],vk)){return false;}
        this.keys.set(code,vk);this.atomicKeys.set(code,'chord');return true;
      }
      if(isAtomicEditKey(vk)&&!this.hasPressedModifier()&&!same){
        if(!this.sink([{action:'kbd_press',key:vk},{action:'kbd_release',key:vk}])){return false;}
        this.keys.set(code,vk);this.atomicKeys.set(code,'edit');this.lastAtomicRepeatAt=Date.now();return true;
      }
      if(!same&&!this.sink([{action:'kbd_press',key:vk}])){return false;}
      this.keys.set(code,vk);return true;
    }
    if(held===undefined){return false;}
    if(this.atomicKeys.has(code)){this.atomicKeys.delete(code);this.keys.delete(code);return true;}
    const events:RemoteInput[]=[];
    const staleTabCodes:number[]=[];
    // On Mac, if Cmd/Ctrl/Alt/Shift+Tab lost its Tab KeyUp, releasing the
    // modifier must also release VK_TAB so HoldHeartbeat cannot keep it stuck.
    if(this.macTarget()&&isModifierVk(vk)){
      this.keys.forEach((otherVk:number,otherCode:number)=>{
        if(otherVk===9&&!this.atomicKeys.has(otherCode)){staleTabCodes.push(otherCode);}
      });
      if(staleTabCodes.length>0){events.push({action:'kbd_release',key:9});}
    }
    let another:boolean=false;this.keys.forEach((value:number,other:number)=>{if(other!==code&&value===vk){another=true;}});
    if(!another){events.push({action:'kbd_release',key:vk});}
    if(events.length>0&&!this.sink(events)){return false;}
    for(const tabCode of staleTabCodes){this.keys.delete(tabCode);}
    this.keys.delete(code);return true;
  }
  mouse(kind:HardwareMouseKind,button:number,x:number,y:number,inside:boolean,source:HardwarePointerSource='mouse'):boolean {
    if(source!=='mouse'||!this.allowed()){return false;}
    const valid=Number.isFinite(x)&&Number.isFinite(y);
    if(kind==='move'){
      if(!valid||(!inside&&this.buttons.length===0)){return false;}
      this.pointer.absolute(this.clamp(x),this.clamp(y));return true;
    }
    if(![1,2,4].includes(button)){return false;}
    const at=this.buttons.indexOf(button);
    if(kind==='down'){
      if(at>=0){return true;}
      if(!inside||!valid){return false;}
    }else if(at<0){return false;}
    this.pointer.flush();
    const events:RemoteInput[]=[];
    if(valid){events.push({action:'mouse_move_absolute',abs_x:this.clamp(x),abs_y:this.clamp(y)});}
    events.push({action:kind==='down'?'mouse_press':'mouse_release',button:button});
    if(!this.sink(events)){return false;}
    if(kind==='down'){this.buttons.push(button);}else{this.buttons.splice(at,1);}
    return true;
  }
  // Same units as the existing touch adapter: displacement in vp, positive Y
  // means wheel-up; 40vp produces one 120-unit notch. UI adapts axis direction.
  wheel(dxVp:number,dyVp:number,source:HardwarePointerSource='mouse'):boolean {
    if(source!=='mouse'||!this.allowed()||!Number.isFinite(dxVp)||!Number.isFinite(dyVp)){return false;}
    this.pointer.scroll(Math.max(-4000,Math.min(4000,dxVp)),Math.max(-4000,Math.min(4000,dyVp)));return true;
  }
  flush():boolean{return this.pointer.flush();}
  pressedCount():number{return this.keys.size+this.buttons.length;}
  // External drag has no remote pointer coordinates. Release only a held
  // left button, without injecting a move or touching the pinch recognizer.
  releaseDragLeft():boolean{
    this.pointer.cancel();
    if(!this.buttons.includes(1)){return true;}
    return this.mouse('up',1,Number.NaN,Number.NaN,false);
  }
  hasPressedVk(vk:number):boolean {let found:boolean=false;this.keys.forEach((value:number)=>{if(value===vk){found=true;}});return found;}
  cancel():boolean {
    this.pointer.cancel();
    const keyValues:number[]=[];
    this.keys.forEach((vk:number,code:number)=>{if(!this.atomicKeys.has(code)&&!keyValues.includes(vk)){keyValues.push(vk);}});
    const events:RemoteInput[]=[];
    for(let i=keyValues.length-1;i>=0;i--){events.push({action:'kbd_release',key:keyValues[i]});}
    for(let i=this.buttons.length-1;i>=0;i--){events.push({action:'mouse_release',button:this.buttons[i]});}
    if(events.length===0){this.keys.clear();this.atomicKeys.clear();this.buttons=[];return true;}
    if(!this.sink(events)){return false;}
    this.keys.clear();this.atomicKeys.clear();this.buttons=[];return true;
  }
  // Only local bookkeeping: root pairs this with the native release-all path.
  // Do not call cancel from SessionClient's input-reset observer (recursion).
  resetLocal():void{this.pointer.cancel();this.keys.clear();this.atomicKeys.clear();this.buttons=[];}
  private clamp(value:number):number{return Math.max(0,Math.min(1,value));}
}
