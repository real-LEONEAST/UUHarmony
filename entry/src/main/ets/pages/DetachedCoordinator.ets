import { common, Want } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { WindowPolicy, windowPolicy } from './WindowPolicy';
import { session } from './SessionClient';
import { MultiVideoClient } from './MultiVideoClient';
export interface DetachedLease {lease:string;multi:MultiVideoClient;screenId:number;surface:string;focused:boolean;ready:boolean;slot:number;transferred:boolean;closing:boolean;pending:boolean;timer:number;finish:(error:string)=>void;policy?:WindowPolicy;terminate?:()=>void;}
export interface DetachedScreenShortcut {
  lease: string;
  screenId: number;
  label: string;
}
class DetachedCoordinator {
 private entries:Map<string,DetachedLease>=new Map();private listeners:Map<number,()=>void>=new Map();private listenerId:number=0;
 observe(fn:()=>void):()=>void{const id=++this.listenerId;this.listeners.set(id,fn);return ()=>{this.listeners.delete(id);};}
 private changed():void{this.listeners.forEach((fn:()=>void)=>{try{fn();}catch(_){}});}
 lookup(lease:string):DetachedLease|undefined{return this.entries.get(lease);}
 current():DetachedLease|undefined{let first:DetachedLease|undefined=undefined;this.entries.forEach((e:DetachedLease)=>{if(!first){first=e;}});return first;}
 hasPane():boolean{return this.entries.size>0;}
 screenShortcuts(lease: string): DetachedScreenShortcut[] {
  const multi = session.multi;
  if (!multi || session.isClosing || this.lookup(lease)?.multi !== multi) { return []; }
  const screens = multi.snapshot().screens;
  const shortcuts: DetachedScreenShortcut[] = [];
  this.entries.forEach((pane: DetachedLease) => {
    if (pane.multi !== multi || !pane.ready || pane.closing || !pane.policy) { return; }
    const index = screens.findIndex((screen) => screen.id === pane.screenId);
    const name = screens[index]?.name;
    const label = index < 0 ? '显示器 ID ' + pane.screenId :
      '显示器 ' + (index + 1) + (name ? ' · ' + name : '');
    shortcuts.push({ lease: pane.lease, screenId: pane.screenId, label: label });
  });
  return shortcuts;
 }
 async showScreen(id: number, lease: string = ''): Promise<boolean> {
  const multi = session.multi;
  if (!multi || session.isClosing) { return false; }
  const panes: DetachedLease[] = [];
  this.entries.forEach((pane: DetachedLease) => { if (pane.multi === multi) { panes.push(pane); } });
  const pane = panes.find((entry: DetachedLease) => entry.screenId === id && (!lease || entry.lease === lease));
  if (!pane || pane.closing) { return false; }
  let sourceId = windowPolicy.ownWindowFocused() ? windowPolicy.ownWindowId() : 0;
  panes.forEach((entry: DetachedLease) => {
    if (entry.policy?.ownWindowFocused()) { sourceId = entry.policy.ownWindowId(); }
  });
  return pane.policy ? await pane.policy.focusOwnWindow(sourceId) : !lease;
 }
 hasScreen(id:number):boolean{let found=false;this.entries.forEach((e:DetachedLease)=>{if(e.screenId===id){found=true;}});return found;}
 setPolicy(lease:string,policy:WindowPolicy):void{const e=this.lookup(lease);if(e){e.policy=policy;}}
 getPolicy(lease:string):WindowPolicy|undefined{return this.lookup(lease)?.policy;}
 clearPolicy(policy:WindowPolicy):void{this.entries.forEach((e:DetachedLease)=>{if(e.policy===policy){e.policy=undefined;}});this.changed();}
 private abandon(e:DetachedLease,error:string='无法打开显示器窗口'):void{if(this.lookup(e.lease)!==e){return;}clearTimeout(e.timer);this.entries.delete(e.lease);session.detachedReleased(e.screenId);e.finish(error);this.changed();e.terminate?.();}
 async open(context:common.UIAbilityContext,screenId:number):Promise<boolean>{
  const multi=session.multi;if(!multi||!multi.snapshot().screens.some((r)=>r.id===screenId)){return false;}if(this.hasScreen(screenId)){return this.showScreen(screenId);}
  const transfer=screenId===session.primaryScreenId;let slot=transfer?session.primarySlotId:-1;
  if(!transfer){slot=session.freeRendererSlot();}
  if(slot<0){throw new Error('当前协商的并发视频路数已用满。');}
  const lease=util.generateRandomUUID();
  const e:DetachedLease={lease:lease,multi:multi,screenId:screenId,surface:'',focused:false,ready:false,slot:slot,transferred:transfer,closing:false,pending:false,timer:-1,finish:(_:string):void=>{}};
  const attached=new Promise<string>((resolve:(error:string)=>void)=>{e.finish=resolve;});
  this.entries.set(lease,e);session.registerDetachedScreen(screenId,slot);this.changed();
  e.timer=setTimeout(()=>{if(this.lookup(lease)===e&&!e.surface){this.abandon(e);}},10000);
  const want:Want={bundleName:context.abilityInfo.bundleName,abilityName:'DetachedViewAbility',parameters:{lease:lease}};
  try{await context.startAbility(want);}catch(_){this.abandon(e);}
  const error=await attached;
  if(error){throw new Error(error);}
  return this.lookup(lease)===e;
 }
 async attach(lease:string,surface:string,terminate:()=>void):Promise<boolean>{
  const e=this.lookup(lease),multi=session.multi;if(!e||!multi||e.multi!==multi||e.surface){return false;}clearTimeout(e.timer);e.timer=-1;e.surface=surface;e.terminate=terminate;
  try{if(e.transferred){if(!await session.transferPrimary(surface)){throw new Error('transfer_failed');}}else{await multi.open(e.screenId,e.slot,surface);}if(this.lookup(lease)!==e||e.closing){return false;}e.ready=true;e.finish('');this.changed();return true;}catch(error){if(this.lookup(lease)===e){
    const code=(error as Error).message;
    const message=code==='multi_video_screen_limit'?'当前协商的并发视频路数已用满。':
      code==='renderer_frame_timeout'?'电脑未在所协商的轨道上送出此显示器的画面。':
      code==='renderer_failed'||code==='renderer_start_failed'?'本机未能启动额外的解码器。':'无法打开显示器窗口';
    this.abandon(e,message);
  }return false;}
 }
 focus(lease:string,focused:boolean):void{const e=this.lookup(lease);if(!e){return;}e.focused=focused;if(!focused){session.multi?.revoke(lease).catch(()=>{});}else{session.setForeground(true,false);this.claim(lease);}this.changed();}
 claim(lease:string):void{const e=this.lookup(lease),multi=session.multi;if(!e||!multi||!e.focused||!e.ready||e.closing||e.pending||multi.isOwner(e.screenId,lease)){return;}e.pending=true;multi.claim(e.screenId,lease,()=>this.lookup(lease)===e&&e.focused&&e.ready&&!e.closing&&session.multi===multi).then(()=>{e.pending=false;this.changed();},()=>{e.pending=false;this.changed();});}
 async close(lease:string,merge:boolean=false):Promise<void>{
  const e=this.lookup(lease),multi=session.multi;if(!e||e.closing){return;}if(merge&&(!session.primarySurfaceAvailable||!await windowPolicy.showMainWindow())){throw new Error('主窗口不可用');}if(this.lookup(lease)!==e||e.closing||session.multi!==multi){return;}e.closing=true;e.focused=false;this.changed();
  try{await multi?.revoke(lease);if(multi&&e.surface){await multi.close(e.screenId,e.slot);}if(this.lookup(lease)!==e||session.multi!==multi){return;}session.detachedReleased(e.screenId);
   if(merge&&session.busy&&!await session.switchMultiPrimary(e.screenId)){session.registerDetachedScreen(e.screenId,e.slot);if(multi&&e.surface){await multi.open(e.screenId,e.slot,e.surface);}throw new Error('merge_failed');}
   this.abandon(e);if(session.busy&&session.primaryScreenId<0&&!this.hasPane()){await session.cancel('user_disconnect');}
  }catch(error){e.closing=false;this.changed();throw new Error((error as Error).message||'screen_close_failed');}
 }
 disconnected():void{const values:DetachedLease[]=[];this.entries.forEach((e:DetachedLease)=>values.push(e));this.entries.clear();values.forEach((e:DetachedLease)=>{clearTimeout(e.timer);session.detachedReleased(e.screenId);e.finish('远程会话已结束。');e.terminate?.();});this.changed();}
}
export const detached=new DetachedCoordinator();
