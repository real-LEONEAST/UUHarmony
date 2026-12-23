import { virtualLibraryLifecycle } from '../pages/VirtualLibraryLifecycle';
import { virtualSelection } from '../pages/VirtualPlanSelection';
import { AuthView } from '../pages/AuthClient';
import { accountMeta } from '../pages/AccountMeta';
import { initializeDataOwner } from '../pages/AccountDataScope';
import { UIAbility, Configuration, ConfigurationConstant, wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { appAppearance } from '../pages/AppAppearance';
import { client } from '../pages/AuthClient';
import { detached } from '../pages/DetachedCoordinator';
import { session } from '../pages/SessionClient';
import { windowPolicy } from '../pages/WindowPolicy';
import { pcHost } from '../pc/PcHostService';
import { pcFileWindows } from '../pc/PcFileWindows';
import { pcKeyboardWindows } from '../pc/PcKeyboardWindows';
import type { TrayController } from '../pc/PcTray';
import { localDeviceProfile } from '../pages/LocalDeviceProfile';

export default class EntryAbility extends UIAbility {
  private selectionMonitor:()=>void=()=>{};
  private tray:TrayController|undefined=undefined;
  private mainWindow:window.Window|undefined=undefined;
  private closeStage:window.WindowStage|undefined=undefined;
  private hidingWindow:window.Window|undefined=undefined;
  private destroyed:boolean=false;
  private offHost:()=>void=()=>{};
  private keepAliveRunning:boolean=false;
  private keepAliveSerial:number=0;
  // A continuous task is only needed after the window enters the background.
  // Keeping this false while the UI is visible avoids the system task notice,
  // while the background transition still starts keep-alive before suspension.
  private inBackground:boolean=false;
  private syncKeepAlive():void{
    if(!pcHost.supported){return;}
    const active=this.inBackground&&pcHost.view.enabled===true&&['waiting','preparing','sharing'].includes(pcHost.view.phase);
    if(active){this.startKeepAlive();}else{this.stopKeepAlive();}
  }
  private startKeepAlive():void{
    if(this.keepAliveRunning||this.keepAliveSerial>0){return;}
    const serial=++this.keepAliveSerial;
    (async()=>{
      try{
        const agent=await wantAgent.getWantAgent({
          wants:[{bundleName:this.context.abilityInfo.bundleName,abilityName:this.context.abilityInfo.name}],
          actionType:wantAgent.OperationType.START_ABILITY,requestCode:0,
          actionFlags:[wantAgent.WantAgentFlags.CONSTANT_FLAG]
        });
        await backgroundTaskManager.startBackgroundRunning(this.context,backgroundTaskManager.BackgroundMode.TASK_KEEPING,agent);
        if(serial===this.keepAliveSerial){this.keepAliveRunning=true;hilog.info(0x0303,'UUHost','background_keep_alive=on');}
        else{await backgroundTaskManager.stopBackgroundRunning(this.context);}
      }catch(error){hilog.warn(0x0303,'UUHost','background_keep_alive_failed code=%{public}d',(error as BusinessError).code||0);}
      finally{if(serial===this.keepAliveSerial){this.keepAliveSerial=0;}}
    })();
  }
  private stopKeepAlive():void{
    if(!this.keepAliveRunning&&this.keepAliveSerial===0){return;}
    this.keepAliveSerial++;
    const wasRunning=this.keepAliveRunning;this.keepAliveRunning=false;
    if(wasRunning){backgroundTaskManager.stopBackgroundRunning(this.context).then(()=>{hilog.info(0x0303,'UUHost','background_keep_alive=off');}).catch(()=>{});}
  }
  private closeWindow=():boolean=>{
    if(this.tray?.isExiting()){return false;}
    const current=this.mainWindow;
    if(!current||this.hidingWindow===current){return true;}
    const primaryOnly=session.busy&&session.multiMode&&detached.hasPane();
    if(!primaryOnly&&windowPolicy.requestRemoteClose()){return true;}
    this.hidingWindow=current;
    setTimeout(()=>{this.hideMainWindow(current,primaryOnly)
      .catch(()=>{hilog.warn(0x0303,'UUTitle','main_window_hide_failed');});},0);
    return true;
  };
  private closeWindowAsync=async ():Promise<boolean>=>this.closeWindow();
  private async hideMainWindow(current:window.Window,primaryOnly:boolean):Promise<void>{
    try{
      if(current!==this.mainWindow||this.destroyed){return;}
      if(primaryOnly){await session.closeMultiPrimary();}
      else if(session.busy){await session.cancel('user_disconnect');}
      if(current!==this.mainWindow||this.destroyed){return;}
      try{if(await this.tray?.hide()){return;}}catch(_){}
      if(current===this.mainWindow&&!this.destroyed){await current.minimize();}
    }finally{if(this.hidingWindow===current){this.hidingWindow=undefined;}}
  }
  onCreate():void {
    accountMeta.attach(this.context);
    client.restoreSlots(accountMeta.slotCount());
    client.setRegistrationStore(this.context);
    client.activate(accountMeta.selectedSlot());
    const offLegacy=client.slotClient(0).monitor((view:AuthView)=>{initializeDataOwner(this.context,view);});
    const offSelection=client.monitor((view:AuthView)=>{
      virtualSelection.setScope(view.loggedIn?(view.wallpaperAccountKey||'unavailable'):'offline');
    });
    this.selectionMonitor=()=>{offLegacy();offSelection();};
    client.setDeviceProfileProvider(()=>localDeviceProfile(this.context));
    appAppearance.initialize(this.context);
    if(pcHost.supported){client.setBeforeLoad(async()=>{await pcHost.initialize(this.context);});}
  }
  onConfigurationUpdate(_configuration:Configuration):void {windowPolicy.refreshSystemBars();}
  onWindowStageCreate(stage:window.WindowStage):void {
    windowPolicy.attach(stage,this.context);
    this.inBackground=false;
    if(pcHost.supported){
      pcFileWindows.attach(stage);
      pcKeyboardWindows.attach(stage);
      this.mainWindow=stage.getMainWindowSync();
      try{this.mainWindow.on('windowWillClose',this.closeWindowAsync);}
      catch(_){try{stage.on('windowStageClose',this.closeWindow);this.closeStage=stage;}catch(_){hilog.warn(0x0303,'UUTitle','main_close_listener_unavailable');}}
      this.installTray();
      this.offHost=pcHost.observe(()=>this.syncKeepAlive());this.syncKeepAlive();
    }
    stage.on('windowStageEvent',(event:window.WindowStageEventType)=>{if(event===window.WindowStageEventType.INACTIVE){session.setWindowActive(false);}else if(event===window.WindowStageEventType.ACTIVE){session.setWindowActive(true);}});
    stage.loadContent('pages/Index');
  }
  onForeground():void {
    this.inBackground=false;
    windowPolicy.setScreenForeground(true);
    windowPolicy.refreshSystemBars();
    if (!pcHost.supported) {
      session.resumeMobileDesktop(client.resume());
      return;
    }
    session.setForeground(true,false);
    this.syncKeepAlive();
    AppStorage.setOrCreate('uuRecordingPermissionRevision',(AppStorage.get<number>('uuRecordingPermissionRevision') ?? 0)+1);
    try{session.setWindowActive(this.mainWindow?.isFocused()===true);}catch(_){session.setWindowActive(false);}
    client.resume();
  }
  onBackground():void {
    this.inBackground=true;
    virtualLibraryLifecycle.suspend();
    windowPolicy.setScreenForeground(false);
    this.syncKeepAlive();
    if (!pcHost.supported) { session.suspendMobileDesktop(); }
    else if (!detached.hasPane()) { session.setForeground(false); }
    else { session.setWindowActive(false); }
    client.suspend();
  }
  private async installTray():Promise<void> {
    try{const module=await import('../pc/PcTray');if(this.destroyed){return;}
      this.tray=new module.TrayController(this.context,()=>pcHost.stop(),async()=>{if(session.busy){await session.cancel('tray_exit');}},()=>pcHost.disconnectRemote());
      await this.tray.install();
    }catch(_){hilog.warn(0x0303,'UUHarmonyTray','tray_unavailable');}
  }
  onWindowStageDestroy():void {
    pcFileWindows.detach();
    pcKeyboardWindows.detach();
    if(this.closeStage){try{this.closeStage.off('windowStageClose',this.closeWindow);}catch(_){}}
    else{try{this.mainWindow?.off('windowWillClose',this.closeWindowAsync);}catch(_){}}
    this.closeStage=undefined;this.mainWindow=undefined;this.hidingWindow=undefined;
    windowPolicy.setScreenForeground(false);session.setMobileDesktopRoute('');if(session.busy){session.cancel('window_stage_destroyed');}windowPolicy.detach();
  }
  onDestroy():void {this.selectionMonitor();this.offHost();this.stopKeepAlive();virtualSelection.clear();windowPolicy.setScreenForeground(false);this.destroyed=true;client.suspend();if(session.busy){session.cancel('application_destroyed');}pcHost.dispose();this.tray?.dispose();windowPolicy.detach();}
}
