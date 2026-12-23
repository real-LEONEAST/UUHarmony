import { ownsLegacyData } from '../pages/AccountDataScope';
import { common } from '@kit.AbilityKit';
import { display } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { preferences } from '@kit.ArkData';
import type { HostState } from 'libuuhost.so';
import { client, AuthClient, AuthView } from '../pages/AuthClient';
import { pcPrivacy } from './PcPrivacy';
import { accountMeta } from '../pages/AccountMeta';
import { session } from '../pages/SessionClient';
import { pcPlatform,hostBusy,canShare,captureEnded,ShareQuality,shareQualityLabel } from './PcHostModel';

export interface HostNative {
  initialize:(path:string,width:number,height:number,language:string)=>number;
  adoptLegacyAccount:()=>number;bindSharedAccount:(slot:number)=>number;clearSharedAccount:()=>number;
  captureGeneration:()=>number;privacyTicket:()=>number;saverRevision:()=>number;
  privacyResult:(ticket:number,mode:number)=>number;
  privacyWindow:(mask:number,session:number)=>number;
  getState:()=>HostState;startCapture:(width:number,height:number,id:number,sound?:boolean,primary?:boolean)=>number;
  startHost:()=>number;stopAsync:()=>Promise<number>;disconnectControllers?:()=>Promise<number>;requestInput:()=>number;
  configureDisplay:(width:number,height:number,id:number,quality?:number)=>number;stopCaptureAsync:()=>Promise<number>;
  setShareQuality:(width:number,height:number,quality:number)=>number;
  setAssistanceEnabled:(enabled:boolean)=>number;resetAssistanceCode:()=>number;
  publishDeviceCover:(data:ArrayBuffer)=>Promise<number>;
}
export interface HostDisplay {id:number;name:string;width:number;height:number;}
export interface ShareView {
  displays:HostDisplay[];selectedDisplay:number;soundRequested:boolean;audioFrames:number;
  quality:ShareQuality;streamWidth:number;streamHeight:number;inputMessage:string;settingsMessage:string;qualityMessage:string;
  keepPrimary?:boolean;encodedWidth?:number;encodedHeight?:number;encodedFps?:number;
  canStart:boolean;canChangeQuality:boolean;viewerBusy:boolean;activePeers?:number;disconnecting?:boolean;hasActiveController?:boolean;
  phase:string;message:string;encoder:boolean;encoderKnown:boolean;inputState:number;deviceId:string;code:string;assistance:boolean;online?:boolean;enabled?:boolean;
}
export function emptyShare():ShareView {return {displays:[],selectedDisplay:-1,soundRequested:false,audioFrames:0,quality:ShareQuality.Original,streamWidth:0,streamHeight:0,inputMessage:'',settingsMessage:'',qualityMessage:'',canStart:false,canChangeQuality:false,viewerBusy:false,activePeers:0,disconnecting:false,hasActiveController:false,phase:'idle',message:'共享已关闭',encoder:false,encoderKnown:false,inputState:0,deviceId:'',code:'',assistance:false};}
class PcHostService {
  readonly supported:boolean=pcPlatform(deviceInfo.deviceType);
  private native:HostNative|undefined=undefined;
  private loading:Promise<void>|undefined=undefined;
  private stopWork:Promise<boolean>|undefined=undefined;
  private captureStopWork:Promise<number>|undefined=undefined;
  private stoppedMedia:boolean=false;
  private delegated:boolean=false;
  private store:preferences.Preferences|undefined=undefined;
  private settingsWork:Promise<void>=Promise.resolve();
  private enabled:boolean=true;
  private shareOwner:string='';
  private starting:boolean=false;
  private disconnecting:boolean=false;
  private captureRequested:boolean=false;
  private captureFailed:boolean=false;
  private cleanupPending:boolean=false;
  private configuredDisplay:HostDisplay|undefined=undefined;
  private qualityDeadline:number=0;
  private qualityDeferred:boolean=false;
  private encoderSampleTime:number=0;
  private encoderSampleFrames:number=0;
  private lifecycleEpoch:number=0;private inventoryEpoch:number=0;private inventoryLoaded:boolean=false;
  get hostClient():AuthClient{return client.slotClient(accountMeta.defaultSlot());}
  private observeHostAccount():()=>void {
    const update=(allowRestore:boolean):void=>{
      const value=this.hostClient.view;
      const owner=value.loggedIn?(value.wallpaperAccountKey||''):'';
      if(owner===this.shareOwner){return;}
      this.shareOwner=owner;
      const previous=this.store?.getSync('enabled',true)===true;
      this.enabled=allowRestore&&!!owner&&this.store?.getSync('enabled.'+owner,ownsLegacyData(owner)&&previous)===true;
      const stopped=this.delegated?this.stop():Promise.resolve(true);
      stopped.then((ok:boolean)=>{
        if(!ok||owner!==this.shareOwner){return;}
        this.publish();
        if(this.enabled&&owner.length>0){this.start();}
      });
    };
    const offDefault=accountMeta.observeDefault(()=>{update(false);});
    const offSlots=client.monitorSlots((slot:number)=>{
      if(slot===accountMeta.defaultSlot()){update(true);}
    });
    update(true);
    return ()=>{offDefault();offSlots();};
  }
  get canStart():boolean {return !!this.native&&!this.cleanupPending&&!this.starting&&this.view.phase!=='waiting'&&canShare(this.hostClient.view.loggedIn,true,this.view.phase,false);}
  private get canChangeQuality():boolean {
    return !!this.native&&!this.starting&&!this.cleanupPending&&!this.captureStopWork&&this.view.phase!=='preparing';
  }
  private timer:number=-1;
  private deadline:number=0;
  private observers:Map<number,(value:ShareView)=>void>=new Map();
  private sequence:number=0;
  private authStop:(()=>void)|undefined=undefined;
  sound:boolean=false;
  setSound(enabled:boolean):void {if(!this.busy){this.sound=enabled;}}
  setQuality(quality:ShareQuality):void {
    if(!this.canChangeQuality||quality===this.view.quality){return;}
    const screen=this.configuredDisplay;
    const module=this.native;
    const result=screen&&module?module.setShareQuality(screen.width,screen.height,quality):0;
    if(result<0){
      this.view.qualityMessage=result===-2?'当前编码器不支持'+shareQualityLabel(quality)+'档。':'画质设置未能更改，请稍后重试。';
      this.publish();
      return;
    }
    this.view.quality=quality;
    this.qualityDeadline=result===1?Date.now()+5000:0;
    this.qualityDeferred=result===2;
    this.view.qualityMessage=result===1?'正在切换发送画质…':result===2?this.deferredQualityMessage():'';
    if(screen){this.update();}else{this.publish();}
    const store=this.store;
    if(store){
      this.settingsWork=this.settingsWork.then(async ()=>{
        if(quality!==this.view.quality){return;}
        store.putSync('shareQuality',quality);
        await store.flush();
      }).catch(()=>{
        if(quality===this.view.quality){
          this.view.settingsMessage='未能保存共享画质，下次打开应用时请检查画质档位。';
          this.publish();
        }
      });
    }
  }
  private deferredQualityMessage():string {
    return this.view.keepPrimary?'已保存所选画质，重新准备主屏后生效。':'已保存所选画质，下次连接时生效。';
  }
  private updateQualityOutput():void {
    if(this.qualityDeadline){
      const ready=this.view.encodedWidth===this.view.streamWidth&&this.view.encodedHeight===this.view.streamHeight&&this.view.streamWidth>0;
      if(ready||!this.captureRequested){
        this.qualityDeadline=0;
        this.qualityDeferred=false;
        this.view.qualityMessage='';
      }else if(!this.qualityDeferred&&Date.now()>=this.qualityDeadline){
        this.qualityDeferred=true;
        this.view.qualityMessage=this.deferredQualityMessage();
      }
    }else if(this.qualityDeferred&&!this.captureRequested&&!this.view.keepPrimary){
      this.qualityDeferred=false;
      this.view.qualityMessage='';
    }
  }
  setKeepPrimary(enabled:boolean):void {
    if(this.busy||this.starting||this.view.phase==='waiting'){return;}
    this.view.keepPrimary=enabled;
    this.publish();
  }
  view:ShareView=emptyShare();
  get accountTransitionBusy():boolean{return this.starting||this.cleanupPending||this.view.phase==='waiting';}
  // A pre-authorized primary display may be waiting with no viewer attached.
  // Keep share ownership changes locked, but allow a separate account to sign in.
  get waitingForConnection():boolean{
    return this.view.phase==='waiting'&&!this.starting&&!this.cleanupPending&&!this.captureStopWork;
  }
  get blocksAccountLogin():boolean{
    return this.starting||this.cleanupPending||!!this.captureStopWork||(this.busy&&!this.waitingForConnection);
  }
  get busy():boolean{return hostBusy(this.view.phase)||(this.view.keepPrimary===true&&this.captureRequested);}

  get blocksOutgoing():boolean{return false;}
  get hasActiveController():boolean{
    return this.view.online===true&&!this.cleanupPending&&
      (this.view.phase==='sharing'||this.view.phase==='preparing'||(this.view.activePeers||0)>0);
  }
  observe(fn:(value:ShareView)=>void):()=>void {const id=++this.sequence;this.observers.set(id,fn);fn(this.view);return ()=>{this.observers.delete(id);};}
  private publish():void {
    this.view={
      displays:this.view.displays,selectedDisplay:this.view.selectedDisplay,soundRequested:this.view.soundRequested,
      audioFrames:this.view.audioFrames,quality:this.view.quality,streamWidth:this.view.streamWidth,streamHeight:this.view.streamHeight,
      keepPrimary:this.view.keepPrimary,encodedWidth:this.view.encodedWidth,encodedHeight:this.view.encodedHeight,encodedFps:this.view.encodedFps,
      inputMessage:this.view.inputMessage,settingsMessage:this.view.settingsMessage,qualityMessage:this.view.qualityMessage,
      canStart:this.canStart,canChangeQuality:this.canChangeQuality,
      viewerBusy:session.busy||session.isClosing,activePeers:this.view.activePeers||0,
      disconnecting:this.disconnecting,hasActiveController:this.hasActiveController,
      phase:this.view.phase,message:this.view.message,
      encoder:this.view.encoder,encoderKnown:this.view.encoderKnown,inputState:this.view.inputState,deviceId:this.view.deviceId,
      code:this.view.code,assistance:this.view.assistance,online:this.view.online,enabled:this.enabled
    };
    this.observers.forEach((fn:(value:ShareView)=>void)=>fn(this.view));
  }
  async initialize(context:common.UIAbilityContext):Promise<void> {
    if(!this.supported||this.native){return;}
    if(!this.loading){this.loading=this.load(context);}
    try{await this.loading;}finally{this.loading=undefined;}
  }
  private async load(context:common.UIAbilityContext):Promise<void> {
    try{
      const module:HostNative=(await import('./PcHostNative')).hostNative;
      const screen=display.getDefaultDisplaySync();
      if(module.initialize(context.filesDir+'/uuremote/config.json',screen.width,screen.height,'zh')!==0){throw new Error('host_init');}
      if(module.adoptLegacyAccount()<0){throw new Error('account_migration');}
      this.native=module;
      this.store=preferences.getPreferencesSync(context,{name:'uu.pc.host'});
      pcPrivacy.attach(context,module,this.store,(owner:string)=>this.hostClient.hostSaverImage(owner));
      const stored=this.store.getSync('shareQuality',-1);
      const legacyQuality=this.store.getSync('smooth',false)===true?ShareQuality.Smooth:ShareQuality.Original;
      const quality=typeof stored==='number'?stored:-1;
      this.view.quality=quality===ShareQuality.High||quality===ShareQuality.Balanced||quality===ShareQuality.Smooth?quality:legacyQuality;
      this.authStop=this.observeHostAccount();
      this.timer=setInterval(()=>this.update(),300);
      await this.refreshDisplays();this.update();
    }catch(_){this.view.phase='error';this.view.message='电脑共享暂时无法初始化，请解锁电脑后重新打开应用。';this.publish();}
  }
  private update():void {
    const module=this.native;if(!module||this.cleanupPending||this.captureStopWork){return;}
    const state:HostState=module.getState();
    this.view.audioFrames=state.audioFrames||0;this.view.encoder=state.encoderAvailable;this.view.encoderKnown=true;this.view.inputState=state.inputState;
    if(state.inputState!==0){this.view.inputMessage='';}
    const screen=this.configuredDisplay;
    this.view.streamWidth=state.serverRunning?(state.streamWidth||screen?.width||0):0;
    this.view.streamHeight=state.serverRunning?(state.streamHeight||screen?.height||0):0;
    this.view.encodedWidth=this.captureRequested&&state.captureState===0?state.encodedWidth||0:0;
    this.view.encodedHeight=this.captureRequested&&state.captureState===0?state.encodedHeight||0:0;
    this.view.online=state.online===true;
    this.view.activePeers=state.activePeers||0;
    this.view.deviceId=state.serverRunning?state.assistanceDeviceId:'';
    this.view.code=state.serverRunning?state.assistanceCode:'';
    this.view.assistance=state.assistanceEnabled;
    if(['waiting','preparing','sharing'].includes(this.view.phase)){
      if(!state.serverRunning){this.fail('被控服务已结束，请重新启用。');return;}
      const requested=(state.captureRequests||0)>0;
      if(this.view.keepPrimary&&this.captureRequested){
        if(state.captureState===0){
          this.deadline=0;
          this.view.phase=requested?'sharing':'waiting';
          this.view.message=requested?'正在共享已授权的主屏':'主屏已授权，等待远控连接，可同时连接其他电脑';
        }else if(captureEnded(state.captureState)||(this.deadline>0&&Date.now()>this.deadline)){
          this.fail('主屏共享未获授权或已结束，可重新准备。');
          return;
        }
      }else if(!requested){
        if(this.captureRequested){this.releaseCapture(module);}
        this.captureFailed=false;
        this.view.phase='waiting';
        this.view.message=this.captureStopWork?'正在释放上一次屏幕共享…':
          this.view.online?'此电脑已上线，等待连接；当前未采集屏幕':'正在连接 UU 服务…';
      }else if(this.captureFailed){
        this.view.phase='preparing';this.view.message='本次屏幕共享未能启动，等待对方断开后可重试。';
      }else if(!this.captureRequested){
        this.captureRequested=true;this.view.phase='preparing';this.deadline=Date.now()+25000;
        this.view.soundRequested=this.sound;this.view.message='收到远控请求，正在准备屏幕共享';
        if(!screen||!this.view.encoder||module.startCapture(screen.width,screen.height,screen.id,this.sound)!==0){this.captureFailed=true;this.view.message='本次屏幕共享未能启动，等待对方断开后可重试。';}
      }else if(this.captureRequested){
        if(state.captureState===0){this.view.phase='sharing';this.view.message='正在向已连接设备共享屏幕';}
        else if(captureEnded(state.captureState)||Date.now()>this.deadline){
          this.releaseCapture(module);
          this.captureFailed=true;
          this.view.message='屏幕共享未获授权或已结束，等待对方断开';
        }
      }
    }
    if(this.view.phase==='sharing'&&state.captureState===0){
      pcPrivacy.sync(this.shareOwner,screen?.id??-1);
      this.sampleEncoderFps(state.frames);
    }else{
      pcPrivacy.stop();
      this.resetEncoderSample();
    }
    this.updateQualityOutput();
    this.publish();
  }
  private sampleEncoderFps(frames:number):void {
    const now=Date.now();
    if(this.encoderSampleTime===0||now<this.encoderSampleTime||frames<this.encoderSampleFrames){
      this.resetEncoderSample();
      this.encoderSampleTime=now;
      this.encoderSampleFrames=frames;
      return;
    }
    const elapsed=now-this.encoderSampleTime;
    if(elapsed>=2000){
      this.view.encodedFps=Math.round((frames-this.encoderSampleFrames)*1000/elapsed);
      this.encoderSampleTime=now;
      this.encoderSampleFrames=frames;
    }
  }
  private resetEncoderSample():void {
    this.encoderSampleTime=0;
    this.encoderSampleFrames=0;
    this.view.encodedFps=undefined;
  }
  private releaseCapture(module:HostNative):void {
    this.captureRequested=false;
    const work=Promise.resolve().then(()=>module.stopCaptureAsync()).catch(()=>-1);
    this.captureStopWork=work;
    work.then((result:number)=>{
      this.captureStopWork=undefined;
      if(result!==0&&!this.cleanupPending){this.fail('屏幕采集未能停止，请重新启用共享。');}
    });
  }
  syncAccount():boolean {
    if(!this.native||!this.hostClient.view.loggedIn||this.busy||this.accountTransitionBusy){return false;}
    if(this.native.bindSharedAccount(this.hostClient.slot)!==0){this.view.phase='error';this.view.message='无法读取当前账号，请解锁电脑或重新登录后重试。';this.publish();return false;}
    this.delegated=true;return true;
  }
  async refreshDisplays():Promise<void> {
    if(this.busy||this.view.phase==='waiting'){return;}
    const revision=++this.inventoryEpoch;
    try{const screens=await display.getAllDisplays();if(this.busy||this.view.phase==='waiting'||revision!==this.inventoryEpoch){return;}this.view.displays=screens.filter((item:display.Display)=>item.id>=0&&item.width>0&&item.height>0&&item.width<=8192&&item.height<=8192).map((item:display.Display):HostDisplay=>({id:item.id,name:item.name,width:item.width,height:item.height}));
      if(!this.view.displays.some((item:HostDisplay)=>item.id===this.view.selectedDisplay)){this.view.selectedDisplay=!this.inventoryLoaded&&this.view.displays.length?this.view.displays[0].id:-1;}
      this.inventoryLoaded=true;
    }catch(_){if(this.busy||this.view.phase==='waiting'||revision!==this.inventoryEpoch){return;}this.view.displays=[];this.view.selectedDisplay=-1;this.inventoryLoaded=true;}
    this.publish();
  }
  selectDisplay(id:number):void {if(this.busy||this.view.phase==='waiting'||!this.view.displays.some((item:HostDisplay)=>item.id===id)){return;}this.view.selectedDisplay=id;this.publish();}
  async start():Promise<void> {
    const module=this.native;
    if(!module||!this.canStart){return;}
    this.starting=true;
    this.publish();
    try{
    if(module.bindSharedAccount(this.hostClient.slot)!==0){this.view.phase='error';this.view.message='无法读取当前账号，请解锁电脑或重新登录后重试。';this.publish();return;}
    this.delegated=true;const run=++this.lifecycleEpoch;
    await this.refreshDisplays();
    if(run!==this.lifecycleEpoch||!this.hostClient.view.loggedIn||this.cleanupPending){return;}
    const primary=this.view.keepPrimary===true;
    let id=this.view.selectedDisplay;
    if(primary){
      try{id=display.getDefaultDisplaySync().id;}catch(_){id=-1;}
    }
    const screen=this.view.displays.find((item:HostDisplay)=>item.id===id);
    if(!screen){this.view.message='请先选择当前可用的屏幕。';this.publish();return;}
    const configured=module.configureDisplay(screen.width,screen.height,screen.id,this.view.quality);
    if(configured!==0||module.startHost()!==0){
      await this.fail(configured===-2?'当前编码器不支持'+shareQualityLabel(this.view.quality)+'档，请换一档后重试。':'被控服务启动失败，请重试。');
      return;
    }
    this.configuredDisplay=screen;
    this.qualityDeadline=0;
    this.qualityDeferred=false;
    this.view.qualityMessage='';
    this.view.phase='waiting';this.view.message='正在连接 UU 服务…';this.view.audioFrames=0;
    if(primary){
      this.captureRequested=true;
      this.deadline=Date.now()+60000;
      this.view.soundRequested=this.sound;
      this.view.phase='preparing';
      this.view.message='请在系统窗口授权共享主屏';
      if(module.startCapture(screen.width,screen.height,screen.id,this.sound,true)!==0){
        await this.fail('无法准备主屏共享，请重新启动共享。');
        return;
      }
    }
    this.publish();
    }finally{this.starting=false;this.publish();}
  }
  async setEnabled(enabled:boolean):Promise<void>{
    const owner=this.shareOwner;
    if(!owner){return;}
    if(enabled&&!this.canStart){return;}
    this.enabled=enabled;
    this.view.settingsMessage='';
    const action=enabled?this.start():this.stop();
    const store=this.store;
    if(store){
      this.settingsWork=this.settingsWork.then(async ()=>{
        if(owner!==this.shareOwner||enabled!==this.enabled){return;}
        store.putSync('enabled.'+owner,enabled);
        await store.flush();
      }).catch(()=>{
        if(owner===this.shareOwner&&enabled===this.enabled){
          this.view.settingsMessage='未能保存共享开关，下次打开应用时请检查共享状态。';
          this.publish();
        }
      });
    }
    await action;
  }
  private async fail(message:string):Promise<void> {if(!await this.stop()){return;}this.view.phase='error';this.view.message=message;this.publish();}
  async stop():Promise<boolean> {
    pcPrivacy.stop();
    this.lifecycleEpoch++;
    const module=this.native;
    if(!module){return true;}
    let work=this.stopWork;
    if(!work){
      this.cleanupPending=true;
      this.captureRequested=false;
      this.captureFailed=false;
      this.view.phase='stopping';
      this.view.message='正在停止共享…';
      this.view.online=false;
      this.view.deviceId='';
      this.view.code='';
      this.view.assistance=false;
      this.view.soundRequested=false;
      this.view.audioFrames=0;
      this.view.streamWidth=0;
      this.view.streamHeight=0;
      this.configuredDisplay=undefined;
      this.qualityDeadline=0;
      this.qualityDeferred=false;
      this.view.qualityMessage='';
      this.view.encodedWidth=0;
      this.view.encodedHeight=0;
      this.resetEncoderSample();
      this.view.keepPrimary=false;
      const pending=Promise.resolve().then(()=>this.finishStop(module)).catch(()=>this.stopFailed('停止共享遇到问题，请重试。'));
      this.stopWork=pending;
      work=pending;
      pending.then(()=>{if(this.stopWork===pending){this.stopWork=undefined;}});
      this.publish();
    }else if(this.view.phase==='stop-pending'){
      this.view.phase='stopping';
      this.view.message='正在检查共享状态…';
      this.publish();
    }
    const pending=work;
    let timer:number=-1;
    try{
      return await Promise.race([pending,new Promise<boolean>((resolve:(value:boolean)=>void)=>{
        timer=setTimeout(()=>{
          if(this.stopWork===pending&&this.view.phase==='stopping'){
            this.view.phase='stop-pending';
            this.view.message='仍在停止共享，完成后本页会自动更新。';
            this.publish();
          }
          resolve(false);
        },7000);
      })]);
    }finally{if(timer>=0){clearTimeout(timer);}}
  }
  private stopFailed(message:string):boolean {
    this.view.phase='stop-failed';
    this.view.message=message;
    this.publish();
    return false;
  }
  private async finishStop(module:HostNative):Promise<boolean> {
    if(!this.stoppedMedia){
      const releasing=this.captureStopWork;
      const result=await module.stopAsync();
      await releasing;
      if(result!==0){return this.stopFailed('未能停止共享，请重试。');}
      this.stoppedMedia=true;
    }
    while(module.getState().serverRunning){await new Promise<void>((resolve:()=>void)=>{setTimeout(resolve,100);});}
    if(module.clearSharedAccount()!==0){
      return this.stopFailed('共享已停止，账号同步尚未完成，请重试。');
    }
    this.delegated=false;
    this.cleanupPending=false;
    this.stoppedMedia=false;
    this.view.phase='idle';
    this.view.message='共享已关闭';
    this.publish();
    return true;
  }
  async disconnectRemote():Promise<boolean> {
    const module=this.native;
    if(!module||this.cleanupPending||this.disconnecting||!this.hasActiveController){return false;}
    this.disconnecting=true;
    this.view.settingsMessage='';
    this.publish();
    try{
      pcPrivacy.stop();
      const code=module.disconnectControllers?await module.disconnectControllers():-1;
      if(!this.view.keepPrimary&&this.captureRequested){this.releaseCapture(module);}
      this.captureFailed=false;
      this.resetEncoderSample();
      if(code===0){
        if(['preparing','sharing'].includes(this.view.phase)){
          this.view.phase='waiting';
          this.view.message=this.view.keepPrimary?
            '已断开当前远程连接，主屏已保持授权并等待连接':
            '已断开当前远程连接，此电脑仍在线等待连接';
        }
        return true;
      }
      this.view.settingsMessage='未能确认断开当前远程，请稍后重试。';
      return false;
    }catch(_){
      this.view.settingsMessage='未能确认断开当前远程，请稍后重试。';
      return false;
    }finally{
      this.disconnecting=false;
      this.update();
      this.publish();
    }
  }
  requestInput():void {
    if(!this.native){return;}
    this.view.inputMessage=this.native.requestInput()===0?'':'未能打开键鼠授权，请重试。';
    this.publish();
  }
  setAssistance(enabled:boolean):void {if(['waiting','preparing','sharing'].includes(this.view.phase)&&this.native){if(this.native.setAssistanceEnabled(enabled)!==0){this.view.message='设置未成功，请稍后重试。';this.publish();}}}
  resetCode():void {if(['waiting','preparing','sharing'].includes(this.view.phase)){this.native?.resetAssistanceCode();}}
  async publishCover(data:ArrayBuffer):Promise<boolean>{
    if(!this.native||!this.view.online||!this.hostClient.view.loggedIn){return false;}
    const result=await this.native.publishDeviceCover(data);
    if(result!==0){return false;}
    if(this.hostClient.view.loggedIn){this.hostClient.refreshDevices(false);}
    return true;
  }
  dispose():void {this.lifecycleEpoch++;this.inventoryEpoch++;if(this.timer>=0){clearInterval(this.timer);this.timer=-1;}this.authStop?.();this.stop();}
}
export const pcHost:PcHostService=new PcHostService();
