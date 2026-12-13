import { WallpaperDiskCache } from './WallpaperDiskCache';
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { http } from '@kit.NetworkKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { invoke as invokeNative } from 'libs3c.so';
import { client } from './AuthClient';
import { DeviceCard, DeviceRow } from './DeviceListModel';
import { trustedWallpaperUrl, wallpaperFormat, wallpaperSize, WALLPAPER_BYTES } from './WallpaperPolicy';


interface WallpaperCommand {op:string;deviceKey:string;revision:string;}
interface WallpaperReply {url?:string;revision?:string;error?:string;}
const HASH:RegExp=/^[a-f0-9]{64}$/;
const ACCOUNT_MEMORY_LIMIT:number=12;
const MEMORY_LIMIT:number=48;
interface WallpaperScope {slot:number;account:string;refreshes:number;selectedKey:string;}
interface WallpaperEntry {scope:WallpaperScope;key:string;revision:string;state:string;reason?:string;previous?:boolean;pixels?:image.PixelMap;loadedAt:number;}

// Service wallpapers only. Independent of video/session/screen capture and account HTTP headers.
// Bounded decoded covers plus an account/device/revision-isolated disk cache.
class DeviceWallpapers {
  version:number=0;
  private entries:WallpaperEntry[]=[];
  private disk:WallpaperDiskCache=new WallpaperDiskCache();
  private scopes:Map<number,WallpaperScope>=new Map();
  private visible:boolean=false;
  private generation:number=0;
  private pumping:boolean=false;
  private active:http.HttpRequest|undefined=undefined;
  private activeEntry:WallpaperEntry|undefined=undefined;
  private observers:Map<number,(version:number)=>void>=new Map();
  private nextObserver:number=0;
  constructor(){client.monitorSlots((slot:number)=>{this.scopeFor(slot);this.cancelStale();});}
  setContext(context:common.UIAbilityContext):void{this.disk.setContext(context);}
  observe(observer:(version:number)=>void):()=>void{const id=++this.nextObserver;this.observers.set(id,observer);observer(this.version);return ()=>{this.observers.delete(id);};}
  private emit():void{this.version++;this.observers.forEach((observer:(version:number)=>void)=>observer(this.version));}
  private release(entry:WallpaperEntry):void{if(entry.pixels){entry.pixels.release().catch(()=>{});entry.pixels=undefined;}}
  private accountFor(slot:number):string{
    if(!Number.isInteger(slot)||slot<0||slot>=client.slotCount()){return '';}
    const view=client.viewSlot(slot);const account=view.wallpaperAccountKey||'';
    return view.loggedIn&&!view.suspended&&HASH.test(account)?account:'';
  }
  private scopeFor(slot:number):WallpaperScope|undefined{
    const scope=this.scopes.get(slot);
    if(scope&&scope.account!==this.accountFor(slot)){
      this.scopes.delete(slot);
      this.entries=this.entries.filter((entry:WallpaperEntry)=>{
        if(entry.scope!==scope){return true;}this.release(entry);return false;
      });
      this.cancelStale();this.emit();return undefined;
    }
    return scope;
  }
  private cancelStale():void{
    if(this.activeEntry&&!this.requestCurrent(this.activeEntry,this.generation)){try{this.active?.destroy();}catch(_){}}
  }
  setVisible(value:boolean):void{
    if(this.visible===value){return;}this.visible=value;
    if(!value){
      this.generation++;this.cancelStale();
      for(const entry of this.entries){this.release(entry);}
      this.entries=[];this.scopes.clear();this.emit();
    }
  }
  syncAccount(slot:number,cards:DeviceCard[],refreshes:number,selectedKey:string=''):void{
    if(!this.visible){return;}
    let scope=this.scopeFor(slot);const account=this.accountFor(slot);if(!account){return;}
    if(!scope){scope={slot:slot,account:account,refreshes:-1,selectedKey:''};this.scopes.set(slot,scope);}
    this.syncScope(scope,cards,refreshes,selectedKey);
  }
  private syncScope(scope:WallpaperScope,cards:DeviceCard[],refreshes:number,selectedKey:string):void{
    const seen:Set<string>=new Set();
    const ordered=cards.filter((card:DeviceCard)=>{
      if(!HASH.test(card.key)||seen.has(card.key)){return false;}seen.add(card.key);return true;
    });
    const selected=ordered.find((card:DeviceCard)=>card.key===selectedKey);
    const wanted=(selected?[selected].concat(ordered.filter((card:DeviceCard)=>card.key!==selectedKey)):ordered).slice(0,ACCOUNT_MEMORY_LIMIT);
    const retry=refreshes!==scope.refreshes;const selectionChanged=selectedKey!==scope.selectedKey;
    scope.refreshes=refreshes;scope.selectedKey=selectedKey;
    const oldEntries=this.entries.filter((entry:WallpaperEntry)=>entry.scope===scope);
    const next=wanted.map((card:DeviceCard)=>{
      const revision=HASH.test(card.wallpaperRevision)?card.wallpaperRevision:'';
      const old=oldEntries.find((entry:WallpaperEntry)=>entry.key===card.key);
      if(old&&old.revision===revision){
        if((retry||(selectionChanged&&card.key===selectedKey))&&!old.pixels&&(old.state==='failed'||old.state==='ready')){old.state='queued';}
        return old;
      }
      const fresh:WallpaperEntry={scope:scope,key:card.key,revision:revision,state:'queued',loadedAt:old?.loadedAt||0,
        pixels:old?.pixels,previous:!!old?.pixels};
      if(old){old.pixels=undefined;}return fresh;
    });
    for(const old of oldEntries){if(!next.includes(old)){this.release(old);}}
    this.entries=this.entries.filter((entry:WallpaperEntry)=>entry.scope!==scope).concat(next);
    this.cancelStale();this.pump();
  }
  private lookup(key:string,slot:number):WallpaperEntry|undefined{
    const scope=this.scopes.get(slot);
    if(!scope||scope.account!==this.accountFor(slot)){return undefined;}
    return this.entries.find((entry:WallpaperEntry)=>entry.scope===scope&&entry.key===key);
  }
  get(key:string,slot:number):image.PixelMap|undefined{return this.lookup(key,slot)?.pixels;}
  label(key:string,slot:number):string{
    const entry=this.lookup(key,slot);
    return entry?.pixels?(entry.previous?'上次设备壁纸 · 非实时桌面':'设备上报壁纸 · 非实时桌面'):entry?.state==='loading'?'设备壁纸加载中':'';
  }
  private current(entry:WallpaperEntry,run:number):boolean{
    const scope=entry.scope;
    return this.visible&&run===this.generation&&this.scopes.get(scope.slot)===scope&&
      this.accountFor(scope.slot)===scope.account&&this.entries.includes(entry);
  }
  private requestCurrent(entry:WallpaperEntry,run:number):boolean{
    return this.current(entry,run)&&HASH.test(entry.revision)&&client.viewSlot(entry.scope.slot).devices.some(
      (row:DeviceRow)=>row.key===entry.key&&row.wallpaperRevision===entry.revision);
  }
  private async load(entry:WallpaperEntry,run:number):Promise<void>{
    const account=entry.scope.account;
    if(entry.revision){
      const cached=await this.disk.record(account,entry.key,entry.revision);
      if(cached&&this.current(entry,run)&&wallpaperFormat(new Uint8Array(cached.data))){
        try{await this.install(cached.data,entry,run);if(this.current(entry,run)){
          entry.reason='disk_cache';this.emit();
          const age=Date.now()-cached.storedAt;if(age>=0&&age<6*60*60*1000){return;}
        }}catch(_){}
      }
    }
    if(!entry.pixels&&this.current(entry,run)){
      const previous=await this.disk.latest(account,entry.key,entry.revision);
      if(previous&&this.current(entry,run)&&wallpaperFormat(new Uint8Array(previous.data))){
        try{await this.install(previous.data,entry,run);if(this.current(entry,run)){
          entry.previous=true;entry.reason='previous_revision_cache';this.emit();
        }}catch(_){}
      }
    }
    if(!this.requestCurrent(entry,run)){return;}
    if(deviceInfo.sdkApiVersion<23){throw new Error('wallpaper_redirect_policy_unavailable');}
    const command:WallpaperCommand={op:'device_wallpaper',deviceKey:entry.key,revision:entry.revision};
    const resolved=JSON.parse(await invokeNative(JSON.stringify(command),false,entry.scope.slot)) as WallpaperReply;
    if(!this.requestCurrent(entry,run)){return;}
    if(resolved.error||resolved.revision!==entry.revision||!resolved.url||!trustedWallpaperUrl(resolved.url)){throw new Error('wallpaper_source_unavailable');}
    const request=http.createHttp();this.active=request;this.activeEntry=entry;let timer:number=-1;
    try{
      // Never pass signed NRD headers, account tokens, cookies, or a Referer.
      const headers:Record<string,string>={'Accept':'image/png,image/jpeg,image/webp'};
      const options:http.HttpRequestOptions={method:http.RequestMethod.GET,header:headers,expectDataType:http.HttpDataType.ARRAY_BUFFER,connectTimeout:5000,readTimeout:8000,usingCache:false,maxLimit:WALLPAPER_BYTES,maxRedirects:0};
      const response=await Promise.race([request.request(resolved.url,options),new Promise<http.HttpResponse>((resolve,reject)=>{timer=setTimeout(()=>{try{request.destroy();}catch(_){}reject(new Error('wallpaper_deadline'));},10000);})]);
      if(!this.requestCurrent(entry,run)){return;}
      if(response.responseCode!==200||!(response.result instanceof ArrayBuffer)||response.result.byteLength===0||response.result.byteLength>WALLPAPER_BYTES){throw new Error('wallpaper_response_rejected');}
      const bytes=new Uint8Array(response.result);if(!wallpaperFormat(bytes)){throw new Error('wallpaper_format_rejected');}
      await this.install(response.result,entry,run,true);
      if(this.requestCurrent(entry,run)&&entry.pixels&&account){
        const packer=image.createImagePacker();
        try{const option:image.PackingOption={format:'image/png',quality:100};const normalized=await packer.packing(entry.pixels,option);if(this.requestCurrent(entry,run)){await this.disk.write(account,entry.key,entry.revision,normalized,()=>this.requestCurrent(entry,run));}}
        catch(_){}finally{await packer.release().catch(()=>{});}
      }
    }finally{if(timer>=0){clearTimeout(timer);}try{request.destroy();}catch(_){}if(this.active===request){this.active=undefined;this.activeEntry=undefined;}}
  }
  private async install(data:ArrayBuffer,entry:WallpaperEntry,run:number,remote:boolean=false):Promise<void>{
    const valid=():boolean=>remote?this.requestCurrent(entry,run):this.current(entry,run);
    const source=image.createImageSource(data);
    try{const info=await source.getImageInfo();if(!valid()){return;}
      if(!wallpaperSize(info.size.width,info.size.height)){throw new Error('wallpaper_dimensions_rejected');}
      const scale=Math.min(1,480/Math.max(info.size.width,info.size.height));const size:image.Size={width:Math.max(1,Math.round(info.size.width*scale)),height:Math.max(1,Math.round(info.size.height*scale))};
      const decoding:image.DecodingOptions={desiredSize:size,editable:false};const pixels=await source.createPixelMap(decoding);
      if(!valid()){await pixels.release().catch(()=>{});return;}
      this.release(entry);
      const occupied=this.entries.filter((row:WallpaperEntry)=>!!row.pixels);
      if(occupied.length>=MEMORY_LIMIT){
        occupied.sort((left:WallpaperEntry,right:WallpaperEntry)=>{
          const leftSelected=left.key===left.scope.selectedKey?1:0;
          const rightSelected=right.key===right.scope.selectedKey?1:0;
          return leftSelected-rightSelected||left.loadedAt-right.loadedAt;
        });
        if(entry.key!==entry.scope.selectedKey&&occupied[0].key===occupied[0].scope.selectedKey){
          await pixels.release().catch(()=>{});return;
        }
        this.release(occupied[0]);
      }
      entry.pixels=pixels;entry.loadedAt=Date.now();entry.state='ready';entry.reason='';entry.previous=false;
    }finally{await source.release().catch(()=>{});}
  }
  private async pump():Promise<void>{
    if(this.pumping||!this.visible){return;}this.pumping=true;
    try{
      let entry=this.entries.find((row:WallpaperEntry)=>row.state==='queued');
      while(entry&&this.visible){const run=this.generation;entry.state='loading';try{await this.load(entry,run);}catch(error){if(this.current(entry,run)){entry.state=entry.pixels?'ready':'failed';const code=error instanceof Error?error.message:'';entry.reason=['wallpaper_redirect_policy_unavailable','wallpaper_source_unavailable','wallpaper_deadline','wallpaper_response_rejected','wallpaper_format_rejected','wallpaper_dimensions_rejected'].includes(code)?code:'wallpaper_transport_or_decode_failed';}}if(this.current(entry,run)){if(entry.state==='loading'){entry.state=entry.pixels?'ready':'failed';}this.emit();}entry=this.entries.find((row:WallpaperEntry)=>row.state==='queued');}
    }finally{this.pumping=false;}
  }
}
export const deviceWallpapers:DeviceWallpapers=new DeviceWallpapers();
