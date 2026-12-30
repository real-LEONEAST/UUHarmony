import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { TouchMode } from './MobileTouch';
import { RemoteInputPreferences, normalizeInputPreferences } from './RemoteInteractionModel';
import { FPS_TIERS } from './FrameRate';
import { KeyboardDockOffset } from './KeyboardShortcutModel';
import { MacModifierMode } from './HardwareInputModel';

// Local interaction preferences and the last explicitly selected FPS for each owned target.
export class RemotePreferences {
  available: boolean = true;
  private context: common.Context;
  private store: preferences.Preferences | undefined = undefined;
  private tail: Promise<boolean> = Promise.resolve(true);

  constructor(context: common.Context) {
    this.context = context;
  }

  private getStore(): preferences.Preferences {
    if (!this.store) {
      this.store = preferences.getPreferencesSync(this.context, { name: 'remote_interaction_v1' });
    }
    return this.store;
  }

  load(): RemoteInputPreferences {
    try {
      const store = this.getStore();
      const mode = store.getSync('mode', TouchMode.Direct);
      const speed = store.getSync('speed', 1);
      const value = normalizeInputPreferences(typeof mode === 'string' ? mode : TouchMode.Direct, typeof speed === 'number' ? speed : 1);
      const size=store.getSync('mouseSize',1); const opacity=store.getSync('mouseOpacity',0.8);
      const x=store.getSync('mouseX',20); const y=store.getSync('mouseY',30);
      value.mouseSize=typeof size==='number'&&Number.isFinite(size)?Math.max(0.8,Math.min(1.4,size)):1;
      value.mouseOpacity=typeof opacity==='number'&&Number.isFinite(opacity)?Math.max(0.4,Math.min(1,opacity)):0.8;
      // Signed values allow dragging left or up from the old 20/30 position defaults.
      value.mouseX=typeof x==='number'&&Number.isFinite(x)?x:20;
      value.mouseY=typeof y==='number'&&Number.isFinite(y)?y:30;
      this.available = true; return value;
    } catch (_) {
      this.available = false;
      return new RemoteInputPreferences();
    }
  }

  loadVideoCodec():number {
    try { const store=this.getStore();if(store.getSync('videoCodecPolicy',0)!==2){return 0;}return store.getSync('videoCodec',0)===1?1:0; } catch (_) { return 0; }
  }
  saveVideoCodec(value:number):Promise<boolean> {
    const selected=value===1?1:0;
    const next=this.tail.then(async()=>{try{const store=this.getStore();store.putSync('videoCodec',selected);store.putSync('videoCodecPolicy',2);await store.flush();return true;}catch(_){return false;}});
    this.tail=next;return next;
  }
  loadClipboardImageSync(): boolean {
    // Existing Mac sessions already receive images. Preserve that choice on upgrade.
    try { return this.getStore().getSync('clipboardImageSync', true) === true; } catch (_) { return false; }
  }
  saveClipboardImageSync(enabled: boolean): Promise<boolean> {
    const next = this.tail.then(async () => {
      try {
        const store = this.getStore();
        store.putSync('clipboardImageSync', enabled);
        await store.flush();
        return true;
      } catch (_) { return false; }
    });
    this.tail = next;
    return next;
  }
  loadWindowsCursorCapture(): boolean {
    try { return this.getStore().getSync('captureWindowsCursor', false) === true; } catch (_) { return false; }
  }
  saveWindowsCursorCapture(enabled: boolean): Promise<boolean> {
    const next = this.tail.then(async () => {
      try {
        const store = this.getStore();
        const previous = store.getSync('captureWindowsCursor', false);
        store.putSync('captureWindowsCursor', enabled);
        try {
          await store.flush();
          return true;
        } catch (_) {
          store.putSync('captureWindowsCursor', previous);
          return false;
        }
      } catch (_) { return false; }
    });
    this.tail = next;
    return next;
  }
  loadTargetFps(deviceKey:string):number {
    if(!/^[0-9a-f]{64}$/i.test(deviceKey)){return 0;}
    try {
      const fps=this.getStore().getSync('fps_'+deviceKey,0);
      return typeof fps==='number'&&FPS_TIERS.includes(fps)?fps:0;
    } catch (_) {return 0;}
  }
  saveTargetFps(deviceKey:string,fps:number):Promise<boolean> {
    if(!/^[0-9a-f]{64}$/i.test(deviceKey)||!FPS_TIERS.includes(fps)){return Promise.resolve(false);}
    const next=this.tail.then(async()=>{
      try{const store=this.getStore();store.putSync('fps_'+deviceKey,fps);await store.flush();return true;}catch(_){return false;}
    });
    this.tail=next;return next;
  }
  /** Remember the last working codec for one device: 1 = H.264 fallback succeeded there. */
  loadDeviceCodec(deviceKey:string):number {
    if(!/^[0-9a-f]{64}$/i.test(deviceKey)){return 0;}
    try{return this.getStore().getSync('codec_'+deviceKey,0)===1?1:0;}catch(_){return 0;}
  }
  saveDeviceCodec(deviceKey:string,value:number):Promise<boolean> {
    if(!/^[0-9a-f]{64}$/i.test(deviceKey)){return Promise.resolve(false);}
    const selected=value===1?1:0;
    const next=this.tail.then(async()=>{
      try{const store=this.getStore();store.putSync('codec_'+deviceKey,selected);await store.flush();return true;}catch(_){return false;}
    });
    this.tail=next;return next;
  }
  /** Forget every per-device H.264 fallback memory, e.g. when the user switches back to H.265-first. */
  clearAllDeviceCodecs():Promise<boolean> {
    const next=this.tail.then(async()=>{
      try{
        const store=this.getStore();
        const all=store.getAllSync() as Record<string,preferences.ValueType>;
        for(const key of Object.keys(all)){
          if(key.startsWith('codec_')){store.deleteSync(key);}
        }
        await store.flush();return true;
      }catch(_){return false;}
    });
    this.tail=next;return next;
  }
  /** Remember the last privacy mode enabled for one device: 2 picture wallpaper, 3 screen off. */
  loadDevicePrivacy(deviceKey:string):number {
    if(!/^[0-9a-f]{64}$/i.test(deviceKey)){return 0;}
    try{const value=this.getStore().getSync('privacy_'+deviceKey,0);return value===2||value===3?value:0;}catch(_){return 0;}
  }
  saveDevicePrivacy(deviceKey:string,value:number):Promise<boolean> {
    if(!/^[0-9a-f]{64}$/i.test(deviceKey)){return Promise.resolve(false);}
    const mode=value===2||value===3?value:0;
    const next=this.tail.then(async()=>{
      try{
        const store=this.getStore();
        if(mode===0){store.deleteSync('privacy_'+deviceKey);}else{store.putSync('privacy_'+deviceKey,mode);}
        await store.flush();return true;
      }catch(_){return false;}
    });
    this.tail=next;return next;
  }
  loadFullKeyboard(pc:boolean,landscape:boolean):boolean {
    const fallback=pc||landscape;
    try{
      const value=this.getStore().getSync(this.keyboardLayoutKey(pc,landscape),fallback);
      return typeof value==='boolean'?value:fallback;
    }catch(_){return fallback;}
  }
  private keyboardLayoutKey(pc:boolean,landscape:boolean):string {
    return pc?'fullKeyboardPc':landscape?'fullKeyboardLandscape':'fullKeyboardPortrait';
  }
  saveFullKeyboard(pc:boolean,landscape:boolean,full:boolean):Promise<boolean> {
    const key=this.keyboardLayoutKey(pc,landscape);
    const next=this.tail.then(async()=>{
      try{
        const store=this.getStore();
        store.putSync(key,full);
        await store.flush();
        return true;
      }catch(_){return false;}
    });
    this.tail=next;return next;
  }
  loadRailPosition(landscape:boolean):number[] {
    try{
      const value=this.getStore().getSync(landscape?'railLandscapeXY':'railPortraitXY',[-1,-1]);
      if(Array.isArray(value)&&value.length===2&&value.every((v:number)=>Number.isFinite(v)&&v>=0&&v<=1)){
        return [value[0],value[1]];
      }
    }catch(_){}
    return [];
  }
  saveRailPosition(landscape:boolean,x:number,y:number):Promise<boolean> {
    const next=this.tail.then(async()=>{
      try{
        const store=this.getStore();
        store.putSync(landscape?'railLandscapeXY':'railPortraitXY',[x,y]);
        await store.flush();
        return true;
      }catch(_){return false;}
    });
    this.tail=next;return next;
  }
  loadRailDelay():number {
    try{
      const value=this.getStore().getSync('railDelaySeconds',0);
      if(value===0){return 0;}
      if(value===1||value===2||value===5){return value;}
      // Legacy presets were 5/10/30s; converge anything above the current
      // maximum (5s) so saved 10/15/30 values clamp to the largest new preset.
      if(typeof value==='number'&&Number.isFinite(value)&&value>5){return 5;}
      return 0;
    }catch(_){return 0;}
  }
  saveRailDelay(seconds:number):Promise<boolean> {
    const next=this.tail.then(async()=>{
      try{
        const store=this.getStore();
        store.putSync('railDelaySeconds',seconds);
        await store.flush();
        return true;
      }catch(_){return false;}
    });
    this.tail=next;
    return next;
  }
  /** Last DPI selected for the super screen (% 100..500); 0 means no saved value. */
  loadSuperScreenDpi():number {
    try{
      const value=this.getStore().getSync('superScreenDpi',0);
      return typeof value==='number'&&Number.isFinite(value)&&value>=100&&value<=500?Math.round(value):0;
    }catch(_){return 0;}
  }
  saveSuperScreenDpi(dpi:number):Promise<boolean> {
    const next=this.tail.then(async()=>{
      if(!(typeof dpi==='number'&&Number.isFinite(dpi)&&dpi>=100&&dpi<=500)){return false;}
      try{
        const store=this.getStore();
        store.putSync('superScreenDpi',Math.round(dpi));
        await store.flush();
        return true;
      }catch(_){return false;}
    });
    this.tail=next;
    return next;
  }
  loadVideoQuality():number[] {
    try { const store=this.getStore(); const q=store.getSync('videoQuality',0); const b=store.getSync('videoCustomBps',0); if(q===6&&typeof b==='number'&&b>=1000000&&b<=500000000){return [6,Math.round(b/1000000)];} if(q===2||q===3||q===4||q===5){return [q,q===2?2:q===3?8:q===4?20:0];} } catch (_) {} return [5,0];
  }
  saveVideoQuality(quality:number, bitrateMbps:number):Promise<boolean> {
    const next=this.tail.then(async()=>{try { const store=this.getStore(); store.putSync('videoQuality',quality); if(quality===6){store.putSync('videoCustomBps',Math.round(bitrateMbps*1000000));} else {store.deleteSync('videoCustomBps');} await store.flush(); return true; } catch (_) { return false; }}); this.tail=next; return next;
  }
  loadChroma():number {
    try { const value=this.getStore().getSync('videoChroma',1); return value===3?3:1; } catch (_) { return 1; }
  }
  saveChroma(value:number):Promise<boolean> {
    const next=value===3?3:1;
    const job=this.tail.then(async()=>{try{const store=this.getStore();store.putSync('videoChroma',next);await store.flush();return true;}catch(_){return false;}});
    this.tail=job;return job;
  }
  loadMacModifierMode():MacModifierMode {
    try {
      const value=this.getStore().getSync('macModifierMode','standard');
      return value==='ctrl'||value==='alt'?value:'standard';
    } catch (_) {return 'standard';}
  }
  saveMacModifierMode(mode:MacModifierMode):Promise<boolean> {
    const next=this.tail.then(async()=>{
      try {
        const store=this.getStore();
        const previous=this.loadMacModifierMode();
        store.putSync('macModifierMode',mode);
        try {await store.flush();return true;}
        catch (_) {store.putSync('macModifierMode',previous);return false;}
      } catch (_) {return false;}
    });
    this.tail=next;return next;
  }
  loadExternalKeyboard(defaultValue:boolean):boolean {
    try {const value=this.getStore().getSync('externalKeyboard',defaultValue);return typeof value==='boolean'?value:defaultValue;} catch (_) {return defaultValue;}
  }
  saveExternalKeyboard(value:boolean):Promise<boolean> {
    const next=this.tail.then(async()=>{try{const store=this.getStore();store.putSync('externalKeyboard',value);await store.flush();return true;}catch(_){return false;}});
    this.tail=next;return next;
  }

  loadCustomShortcuts(mac:boolean=false): string {
    try {
      const value = this.getStore().getSync(mac?'customShortcutsMac':'customShortcuts', '');
      return typeof value === 'string' ? value : '';
    } catch (_) { return ''; }
  }
  saveCustomShortcuts(json: string, mac:boolean=false): Promise<boolean> {
    const next = this.tail.then(async () => {
      try {
        const store = this.getStore();
        store.putSync(mac?'customShortcutsMac':'customShortcuts', json);
        await store.flush();
        return true;
      } catch (_) { return false; }
    });
    this.tail = next; return next;
  }
  loadKeyboardDockOffset(): KeyboardDockOffset {
    try {
      const store = this.getStore();
      const x = store.getSync('keyboardDockX', 0);
      const y = store.getSync('keyboardDockY', 0);
      return { x: typeof x === 'number' && Number.isFinite(x) ? x : 0,
        y: typeof y === 'number' && Number.isFinite(y) ? y : 0 };
    } catch (_) { return { x: 0, y: 0 }; }
  }
  saveKeyboardDockOffset(x: number, y: number): Promise<boolean> {
    const next = this.tail.then(async () => {
      try {
        const store = this.getStore();
        store.putSync('keyboardDockX', Number.isFinite(x) ? x : 0);
        store.putSync('keyboardDockY', Number.isFinite(y) ? y : 0);
        await store.flush();
        return true;
      } catch (_) { return false; }
    });
    this.tail = next; return next;
  }

  save(mode: TouchMode, speed: number, size: number = 1, opacity: number = 0.8, x: number = 20, y: number = 30): Promise<boolean> {
    const value = normalizeInputPreferences(mode, speed);
    value.mouseSize=size; value.mouseOpacity=opacity; value.mouseX=x; value.mouseY=y;
    const next = this.tail.then(() => this.write(value));
    this.tail = next;
    return next;
  }

  private async write(value: RemoteInputPreferences): Promise<boolean> {
    try {
      const store = this.getStore();
      store.putSync('mode', value.mode);
      store.putSync('speed', value.speed);
      store.putSync('mouseSize',value.mouseSize); store.putSync('mouseOpacity',value.mouseOpacity);
      store.putSync('mouseX',value.mouseX); store.putSync('mouseY',value.mouseY);
      await store.flush();
      this.available = true;
      return true;
    } catch (_) {
      this.available = false;
      return false;
    }
  }
}
