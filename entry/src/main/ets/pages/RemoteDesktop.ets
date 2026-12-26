import { CameraGesture, CameraPolicy, cameraAutoHidePolicy } from './CameraGesture';
import { CursorShapeData, MobileCursorLayout, MobileFallbackCursor, mobileCursorLayout, mobileFallbackCursor, shouldApplyPcCursor } from './RemoteCursorModel';
import { RemoteCursorController } from './RemoteCursorController';
import { VirtualPlanStore } from './VirtualPlanStore';
import { layoutVirtualControls, VirtualPlacement, VirtualPlacementRequest, VirtualLayout } from './VirtualKeyLayout';
import { client, AuthView } from './AuthClient';
import { OwnedInputDispatcher } from './OwnedInputDispatcher';
import { PointerMotionOwnership } from './PointerMotionOwnership';
import { VirtualKeyRuntime } from './VirtualKeyRuntime';
import { VirtualKeyControl } from './VirtualKeyControl';
import { VirtualPlan, VirtualControl } from './VirtualKeyModel';
import { adaptUuPlan } from './UuPlanAdapter';
import { util } from '@kit.ArkTS';
import { RemoteRailButton } from './RemoteRailButton';
import { RailBox, RailPoint, railTravel, railCorner, keyboardPan, MOBILE_TEXT_DOCK_HEIGHT, remotePresentation, RemotePresentation, remoteRailPlacement, RemoteRailPlacement, RemoteVideoTransform } from './RemotePresentationModel';
import { UiColor, UiFont, UiPageHeader, UiSpace, uiPalette } from './UiFoundation';
import { detached } from './DetachedCoordinator';
import { UiThemeDialog, UiDialogOptions, showUiThemeDialog } from './UiThemeDialog';
import { launchSelectedApp } from './AppCatalog';
import { RemoteTerminalPanel } from './RemoteTerminalPanel';
import { deviceLockRequest } from './DeviceLockRequest';
import { image } from '@kit.ImageKit';
import { remoteThumbnails } from './RemoteThumbnail';
import { RemoteSystemAction, systemActionLabel, systemActionResult } from './RemoteSystemAction';
import { AdvancedClient, AdvancedCommand, ClipboardPushResult } from './AdvancedClient';
import { AdvancedPanel } from './AdvancedPanel';
import { DisplayOption, RemoteDisplayControls } from './RemoteDisplayControls';
import { center, ControlView, ControlRow, SettingRequest, snapshotView } from './ControlCenter';
import { activeScreen, resolutionSize } from './DisplayModel';
import { videoCapabilities } from 'libs3c.so';
import { display, KeyboardAvoidMode } from '@kit.ArkUI';
import { windowPolicy } from './WindowPolicy';
import { RemoteRoute } from './RemoteRoute';
import { MobileDesktopReturn, offerAvcRetry } from './RemoteConnectionModel';
import { RemoteToolsRail } from './RemoteToolsRail';
import { adjacentScreen, toolbarScreenLabel } from './RemoteToolbarModel';
import { remoteLayout } from './RemoteLayoutModel';
import { PcTitleLayout, pcTitleLayout } from './PcTitleLayout';
import { ScreenRow, displayStatus, ScreenSize, DisplayModeOption, DpiOption, evaluateFollowLocalDisplay, DisplayModeRequestPayload, superScreenPending, superScreenStatus, superScreenActive } from './DisplayModel';
import { WindowSnapshot } from './WindowPolicy';
import { session, WindowsUnlockReply } from './SessionClient';
import { MobileInput, RemoteInput } from './MobileInput';
import { HardwareInput, harmonyKeyToVk } from './HardwareInputModel';
import { GamepadInput } from './GamepadInput';
import { common } from '@kit.AbilityKit';
import { MicrophoneClient, MicrophoneCommand, MicrophoneView } from './MicrophoneClient';
import { inputDevice } from '@kit.InputKit';
import { RemoteKeyboardDock } from './RemoteKeyboardDock';
import { RemoteOperationsPanel } from './RemoteOperationsPanel';
import { canChoosePanelMode, canTogglePanelMapping, operationsParent, supportsPanelMapping, tabletModeHint } from './RemoteInputPanelModel';
import { RemotePreferences } from './RemotePreferences';
import { pcHost } from '../pc/PcHostService';
import { classifyProxyPasteText, shouldInterceptPasteShortcut } from './PasteProxyModel';
import { pcFileWindows } from '../pc/PcFileWindows';
import { pcKeyboardWindows, PcKeyboardBridge } from '../pc/PcKeyboardWindows';
import { rememberDraft, clampDockOffset, KeyboardDockOffset } from './KeyboardShortcutModel';
import { effectiveInputMode, RemoteInteractionState, RemoteInteractionFeedback, interactionFeedback, usesLocalPointer } from './RemoteInteractionModel';
import { TabletTouch, TabletEvent, TabletPoint } from './TabletTouch';
import { VirtualMouse, VirtualContacts } from './VirtualMouse';
import { VirtualMouseControls, VirtualMousePanelLayout, virtualMousePanelLayout } from './VirtualMouseControls';
import { VirtualMousePanel, traceVirtualMouseMiddle } from './VirtualMousePanel';
import { TrackpadEnd, TrackpadGestures, TrackpadObservation, TrackpadWheel, windowsTrackpadShortcut } from './TrackpadGestures';
import { logTrackpadObservation, logTrackpadShortcut } from './TrackpadDiagnostics';
import { MobileTouch, TouchPoint, TouchMode, TouchEventKind, TouchAction, TouchActionKind, TouchView } from './MobileTouch';

interface TerminalReply {phase?:string;output?:string;sent?:boolean;error?:string;}

@Entry
@Component
struct RemoteDesktop {
  @State private unlockAvailable:boolean=false;
  @State private unlockEnrolled:boolean=false;
  @State private unlockEnabled:boolean=false;
  @State private unlockReenrollmentRequired:boolean=false;
  @State private unlockBusy:boolean=false;
  @State private unlockTogglePending:boolean=false;
  @State private unlockToggleFailure:string='';
  @State private orientationChoice:number=0;
  @State private unlockText:string='等待当前授权会话';
  private unlockStatusAt:number=0;
  private unlockStatusEpoch:number=-1;
  private unlockAutoEpoch:number=-1;
  @State private terminalOpen:boolean=false;
  @State private terminalDraft:string='';
  @State private terminalOutput:string='';
  @State private terminalPhase:string='closed';
  @State private terminalStatus:string='尚未打开';
  @State private terminalBusy:boolean=false;
  private terminalTimer:number=-1;
  private terminalPolling:boolean=false;
  @State private thumbnailPending:boolean=false;
  @State private thumbnailHint:string='设备封面会随已连接画面自动更新。';
  @State private systemActionPending:boolean=false;
  @State private systemActionText:string='需要当前授权会话；Windows 实际执行兼容性尚待验证。';
  @State private advancedOpen:boolean=false;
  @State private fileBrowsing:boolean=false;
  @State private advancedInitial:number=0;
  private advanced:AdvancedClient=new AdvancedClient((c:AdvancedCommand)=>
    this.exitPending?Promise.resolve('{"error":"session_changed"}'):session.advancedCommand(c));
  @State private centerView:ControlView=new ControlView();
  @State private centerOpen:boolean=false;
  @State private showConnectionDetails:boolean=false;
  @State private qa:number=5;
  @State private bitrateMbps:number=0;
  @State private chroma:number=1;
  @State private requestedFps:number=0;
  @State private requestedResolution:string='remote';
  @State private requestedLock:boolean=false;
  @State private requestedMute:boolean=false;
  // One-shot reconnect recovery, keyed by session.generation.
  private replayedSettingsGeneration:number=-1;
  private replayedChromaGeneration:number=-1;
  private restoredSuperScreenGeneration:number=-1;

  

  @State private signalText:string='请选择本人 Windows 电脑';  @State private selected:number=0;
  @State private active:boolean=false;
  @State private controlEnabled:boolean=false;
  @State private frameWidth:number=1280;
  @State private frameHeight:number=720;
  @State private viewportW:number=320;
  @State private viewportH:number=180;
  @State private stageW:number=320;
  @State private stageH:number=180;
  @State private mode:TouchMode=TouchMode.Direct;
  private preferredMode:TouchMode=TouchMode.Direct;
  private inputCapability:string='';
  private virtualAccount:string='';private offVirtualAccount:()=>void=()=>{};
  private virtualGateReady:boolean=false;
  @State private cameraMode:boolean=false;
  @State private virtualKeysOn:boolean=false;
  @State private virtualKeysHidden:boolean=false;
  @State private virtualFolder:string='';
  @State private roundSelected:string='';
  @State private virtualPlan:VirtualPlan|undefined=undefined;
  @State private selectedVirtualPlan:VirtualPlan|undefined=undefined;
  private virtualPlanRevision:number=0;
  private virtualKeysLoading:boolean=false;
  private cameraContact:number=-1;private cameraTouches:Set<number>=new Set();
  private camera:CameraGesture=new CameraGesture((dx:number,dy:number)=>this.dispatchOwned('camera:'+this.cameraContact,[{action:'mouse_move_relative',delta_x:dx,delta_y:dy}]),()=>this.safeReset(),(button:number,down:boolean)=>this.dispatchOwned('camera-button',[{action:down?'mouse_press':'mouse_release',button:button}]),(x:number,y:number)=>this.dispatchOwned('camera-absolute',[{action:'mouse_move_absolute',abs_x:x,abs_y:y}]));
  private motionOwner:PointerMotionOwnership=new PointerMotionOwnership();
  private ownedInput:OwnedInputDispatcher=new OwnedInputDispatcher((events:RemoteInput[])=>!this.exitPending&&session.sendInput(events),
    ()=>{if(!this.exitPending){session.releaseInputs();}});
  private virtualRuntime:VirtualKeyRuntime=new VirtualKeyRuntime(this.ownedInput.ownership(),(kind:string,id:string)=>this.virtualLocal(kind,id),(delta:number)=>this.virtualWheel(delta),(id:number,dx:number,dy:number,end:boolean)=>this.virtualDrag(id,dx,dy,end),(id:number,controlId:string,dx:number,dy:number,end:boolean,commit:boolean)=>this.virtualRound(id,controlId,dx,dy,end,commit),{gamepadButton:(token:string,down:boolean)=>this.virtualGamepadButton(token,down),gamepadAxis:(token:string,down:boolean,strength?:number)=>this.virtualGamepadAxis(token,down,strength),functionAction:(action:string)=>this.virtualFunction(action),macroEvent:(kind:string,id:string,progress:number)=>this.virtualMacroEvent(kind,id,progress)});
  private dragResidualX:number=0;private dragResidualY:number=0;
  @State private touchSupport:number=0;
  @State private viewOnly:boolean=false;
  @State private cursorX:number=0.5; @State private cursorY:number=0.5;
  @State private touchCursorActive:boolean=true;
  private remoteCursor:RemoteCursorController=new RemoteCursorController();
  private pcCanvasHovered:boolean=false;
  private remoteCursorShape:CursorShapeData|undefined=undefined;
  private remoteCursorImageFailed:string='';
  @State private mobileCursorView:MobileCursorLayout|undefined=undefined;
  @State private mobileFallbackView:MobileFallbackCursor={widthVp:16,heightVp:25};
  @State private mouseSize:number=1; @State private mouseOpacity:number=0.8;
  @State private mousePanelX:number=20; @State private mousePanelY:number=30;
  private tablet:TabletTouch=new TabletTouch(); private tabletSuppressed:boolean=false;
  private virtualMouse:VirtualMouse=new VirtualMouse(); private virtualContacts:VirtualContacts=new VirtualContacts();
  @State private speed:number=1;
  @State private zoom:number=1;
  @State private quickZoomActive:boolean=false;
  @State private rightMouseMode:boolean=false;
  private pressedTouchButtons:Map<string,number>=new Map();
  @State private virtualMacroStatus:string='';
  @State private virtualLocked:string[]=[];
  private quickZoomBase:number=1;
  @State private autoHideControls:boolean=false;
  private remoteCursorHidden:boolean|undefined=undefined;
  private resetting:boolean=false;
  @State private panX:number=0;
  @State private panY:number=0;
  @State private keyboard:boolean=false;
  @State private batchKeyboard:boolean=false;
  @State private fullPortrait:boolean=false;
  @State private fullLandscape:boolean=true;
  @State private fullPc:boolean=true;
  @State private keyboardCollapsed:boolean=false;
  @State private keyboardDraft:string='';
  @State private draftHistory:string[]=[];
  @State private keyboardDockHeight:number=0;
  @State private keyboardOffsetX:number=0;
  @State private keyboardOffsetY:number=0;
  @State private imeReset:number=0;
  @State private composing:boolean=false;
  @State private ctrl:boolean=false;
  @State private alt:boolean=false;
  @State private shift:boolean=false;
  @State private win:boolean=false;
  @State private inputHint:string='手机选词后即时上屏；外接键盘原生转发。';
  @State private imeHeight:number=0;
  @State private imeFocused:boolean=false;
  @State private externalKeyboard:boolean=false;
  @State private mergedPcTitle:boolean=false;
  @State private titleButtonInset:number=0;
  @State private remoteFullscreen:boolean=false;
  private initialCanvasFocusScheduled:boolean=false;
  private initialCanvasFocusDone:boolean=false;
  private canvasFocusRestorePending:boolean=false;
  private canvasFocusEpoch:number=0;
  private canvasPanelWasOpen:boolean=false;
  @State private gamepadEnabled:boolean=false;
  private mic:MicrophoneClient=new MicrophoneClient((c:MicrophoneCommand)=>{
    const command:AdvancedCommand={op:c.op,event:c.event};
    return this.exitPending?Promise.resolve('{"error":"session_changed"}'):session.advancedCommand(command);
  });
  @State private micActive:boolean=false;
  @State private micText:string='麦克风未开启';
  private micAllowed:boolean=false;
  private gamepad:GamepadInput=new GamepadInput((events:RemoteInput[])=>this.dispatchOwned('gamepad',events));
  private deviceListener=(change:inputDevice.DeviceListener):void=>{
    if(change.type==='remove' && this.gamepad.device===change.deviceId){this.safeReset();}
  };
  private keyboardDeviceListener=(change:inputDevice.DeviceListener):void=>{if(change.type==='remove'){this.safeReset();}};
  @State private canvasFocused:boolean=false;
  @State private pasteProxyText:string='';
  private proxyPasteTimer:number=-1;
  private proxyPastePending:boolean=false;
  private proxyPasteSeq:number=0;
  private proxyPasteConsumedV:boolean=false;
  @State private railDelay:number=0;
  @State private railLandscape:number[]=[];
  @State private railPortrait:number[]=[];
  @State private railFolded:boolean=false;
  @State private toolsOpen:boolean=false;
  @State private operationsInitial:string='ops';
  @State private operationsPage:string='ops';
  private childParent:string='';
  @State private monitorsOpen:boolean=false;
  @State private screenBusy:boolean=false;
  @State private monitorRequestError:string='';
  @State private displayModeBusy:boolean=false;
  @State private displayModeStatus:string='';
  @State private superScreenBusy:boolean=false;
  @State private superScreenText:string='';
  @State private exitPending:boolean=false;
  @State private exitConfirming:boolean=false;
  @State private preferenceHint:string='操作方式和速度会记在本机，下次连接沿用。';
  @State private codecPreference:number=0;
  private preferences:RemotePreferences|undefined=undefined;
  private privacyRestoreGeneration:number=-1;
  private privacyRequestId:number=0;
  @State private privacyRecall:string='';
  private privacyReadGeneration:number=-1;
  private privacyReadAt:number=0;
  private privacyRemembered:number=0;
  private privacyRetryAt:number=0;
  private privacyRetryUsed:boolean=false;
  private privacySending:boolean=false;
  private preferenceWrite:number=0;
  @State private hasFrame:boolean=false;
  @State private failureText:string='';
  @State private joinBusy:boolean=false;
  private pendingForceJoinConsumed:boolean=false;
  @State private videoLeft:number=0;@State private videoRight:number=0;@State private videoTop:number=0;@State private videoBottom:number=0;
  @State private safeLeft:number=24;@State private safeRight:number=24;@State private safeTop:number=14;@State private safeBottom:number=14;
  @State private desktopName:string='远程桌面';
  private surfaceId:string='';private visible:boolean=false;private joining:boolean=false;private toolsTimer:number=-1;
  private surfaceController:XComponentController=new XComponentController();
  private tickTimer:number=-1;
  private releaseWindow:(()=>void)|undefined=undefined;
  private releaseRemoteClose:()=>void=()=>{};
  private returnAfterHiddenRoom():boolean {
    if(this.exitPending){return true;}
    if(!this.visible||!this.joining||!session.takeEndedHiddenRoom()){return false;}
    this.leave();
    return true;
  }
  private screenOwner:number=0;
  private offSession:()=>void=()=>{};
  private offInputReset:()=>void=()=>{};
  private offScreenSession:()=>void=()=>{};
  private syncScreenOn():void{if(this.screenOwner){windowPolicy.setVideoScreen(this.screenOwner,this.visible&&!this.exitPending&&!this.directLockFlow&&!this.lockToken&&!!this.surfaceId&&session.appForeground&&session.busy&&!session.isClosing&&!session.filesOnly&&!session.catalogOnly&&!session.lockOnly&&session.controlOpen&&session.firstFrame);}}
 private syncAutoClipboard():void{const on=pcHost.supported&&this.visible&&!this.exitPending&&session.busy&&!session.isClosing&&session.controlOpen&&session.firstFrame&&!session.watch&&!session.filesOnly&&!session.catalogOnly&&!session.lockOnly&&!session.terminalOnly;this.advanced.setAutoClipboard(on);}
  private previousKeyboardAvoid:KeyboardAvoidMode=KeyboardAvoidMode.OFFSET;
  private dispatchInput(events:RemoteInput[]):boolean {return this.dispatchOwned('shortcut',events);}
  private dispatchOwned(owner:string,events:RemoteInput[]):boolean {
    if(this.exitPending){return false;}
    const filtered=events.filter((event:RemoteInput)=>!((event.action==='mouse_move_absolute'||event.action==='mouse_move_relative')&&!this.motionOwner.permits(owner)));return filtered.length===0||this.ownedInput.send(owner,filtered);
  }
  private virtualKeysReady():boolean {
    return !this.keyboard&&this.virtualKeysOn&&this.viewportW>this.viewportH&&this.virtualLayout().complete&&this.pointerControlsVisible();
  }
  private syncVirtualGate():void {
    const ready=this.virtualKeysReady();const wasReady=this.virtualGateReady;this.virtualGateReady=ready;
    if(wasReady&&!ready){this.safeReset();}
    if(ready){this.virtualRuntime.resume();}else{this.virtualRuntime.resetLocal();}
  }
  private virtualFunction(action:string):void {
    if(action==='quick_zoom'){const factor=this.displayedVirtualPlan()?.controls.find((item:VirtualControl)=>item.sourceType==='function_key'&&item.actions.includes('f:quick_zoom'))?.extra.zoomFactor||1.5;if(this.quickZoomActive){this.zoom=this.quickZoomBase;this.quickZoomActive=false;}else{this.quickZoomBase=this.zoom;this.zoom=Math.max(0.5,Math.min(4,this.zoom*factor));this.quickZoomActive=true;}this.refreshMobileCursor();}
    else if(action==='right_mouse_mode'){this.rightMouseMode=!this.rightMouseMode;}
    else if(action==='keyboard_switch'){this.safeReset();this.openKeyboard('virtual');}
  }
  private virtualMacroEvent(kind:string,id:string,progress:number):void {
    if(kind==='done'){if(this.virtualMacroStatus.startsWith(id+':')){this.virtualMacroStatus='';}return;}
    if(kind==='progress'){this.virtualMacroStatus=id+':'+progress;}
  }
  private stopVirtualMacro(id:string):void {
    if(!id){return;}
    this.virtualRuntime.stopMacroById(id);
    if(this.virtualMacroStatus.startsWith(id+':')){this.virtualMacroStatus='';}
  }
  private virtualMacroRunning(id:string):boolean{return this.virtualRuntime.macroActive(id);}
  private virtualGamepadButton(token:string,down:boolean):boolean {
    if(!this.virtualKeysReady()){return false;}
    return this.gamepad.virtualKey(token,down);
  }
  private virtualGamepadAxis(token:string,down:boolean,strength?:number):boolean {
    if(!this.virtualKeysReady()){return false;}
    return this.gamepad.virtualAxis(token,down,strength);
  }
  // The host calls this with the real remote cursor hidden state; undefined keeps
  // the manual toggle and never guesses from the local pointer.
  private noteRemoteCursorHidden(hidden:boolean|undefined):void {
    this.remoteCursorHidden=hidden;
    const camera=this.virtualPlan?.camera;
    if(!camera?.enabled){this.autoHideControls=false;return;}
    const policy:CameraPolicy=cameraAutoHidePolicy(camera.autoHide===true,hidden);
    const nextMode=policy.cameraMode!==undefined?policy.cameraMode:this.cameraMode;
    const changed=nextMode!==this.cameraMode||policy.hideControls!==this.autoHideControls;
    this.cameraMode=nextMode;
    this.autoHideControls=policy.hideControls;
    if(changed){this.syncVirtualGate();}
  }
  private virtualWheel(delta:number):boolean {try{return this.virtualKeysReady()&&this.dispatchOwned('overlay-wheel',[{action:'mouse_scroll',delta_x:0,delta_y:delta}]);}catch(_){try{this.safeReset();}catch(__){}return false;}}
  private virtualDrag(id:number,dx:number,dy:number,end:boolean):boolean {
    try{const owner='overlay:'+id;if(end){this.motionOwner.release(owner);this.dragResidualX=0;this.dragResidualY=0;return true;}
    if(!this.virtualKeysReady()||!this.motionOwner.permits(owner)){return false;}if(!this.motionOwner.owns(owner)){if(!this.mobile.flush()||!this.pointer.flush()){return false;}if(!this.motionOwner.acquire(owner)){return false;}}const camera=this.virtualPlan?.camera;this.dragResidualX+=dx*(camera?.enabled?camera.sensitivityX:1);this.dragResidualY+=dy*(camera?.enabled?camera.sensitivityY:1);
    const x=Math.trunc(this.dragResidualX),y=Math.trunc(this.dragResidualY);this.dragResidualX-=x;this.dragResidualY-=y;
    return x===0&&y===0?true:this.dispatchOwned(owner,[{action:'mouse_move_relative',delta_x:x,delta_y:y}]);}catch(_){try{this.safeReset();}catch(__){}return false;}
  }
  private virtualLocal(kind:string,id:string):void {
    if(kind==='lock'){if(!this.virtualLocked.includes(id)){this.virtualLocked=this.virtualLocked.concat([id]);}return;}
    if(kind==='unlock'){this.virtualLocked=this.virtualLocked.filter((key:string)=>key!==id);return;}
    if(kind==='visibility'){this.safeReset();this.virtualKeysHidden=!this.virtualKeysHidden;this.syncVirtualGate();}
    else if(kind==='folder_round_start'){this.roundSelected='';this.virtualFolder=id;this.syncVirtualGate();}
    else if(kind==='folder_list'){const prior=this.virtualFolder;this.safeReset();this.virtualFolder=prior===id?'':id;this.syncVirtualGate();}
  }
  private virtualRound(id:number,controlId:string,dx:number,dy:number,end:boolean,commit:boolean):void {
    const plan=this.virtualPlan;if(!plan||this.virtualFolder!==controlId){return;}
    const children=plan.controls.filter((item:VirtualControl)=>item.ownerId===controlId).sort((a:VirtualControl,b:VirtualControl)=>a.order-b.order);
    if(!end){if(Math.hypot(dx,dy)<0.45||!children.length){this.roundSelected='';return;}const parent=plan.controls.find((item:VirtualControl)=>item.id===controlId);if(!parent){return;}const origin=this.virtualPlacement(parent);const cx=origin.x+origin.size/2,cy=origin.y+origin.size/2;let best=-2,chosen='';for(const child of children){const target=this.virtualPlacement(child);const vx=target.x+target.size/2-cx,vy=target.y+target.size/2-cy;const length=Math.hypot(vx,vy)*Math.hypot(dx,dy);if(length>0){const score=(vx*dx+vy*dy)/length;if(score>best){best=score;chosen=child.id;}}}this.roundSelected=chosen;return;}
    const selected=children.find((item:VirtualControl)=>item.id===this.roundSelected);this.roundSelected='';this.virtualFolder='';
    if(!commit||!selected||!selected.enabled||!this.virtualKeysReady()){return;}
    if(selected.kind==='visibility'){this.virtualLocal('visibility',selected.id);return;}
    if(selected.kind==='wheel'){this.virtualWheel(120);return;}
    if(selected.kind==='key'||selected.kind==='mouse'||selected.kind==='combo'){const owner='round:'+id,arbiter=this.ownedInput.ownership(),epoch=arbiter.generation();if(arbiter.acquire(owner,selected.actions,epoch)){arbiter.releaseOwner(owner,epoch);}}
  }
  private virtualPlanScope():string {
    return client.view.loggedIn?(client.view.wallpaperAccountKey||'unavailable'):'offline';
  }
  private async readVirtualPlan(scope:string):Promise<VirtualPlan|undefined> {
    if(scope==='unavailable'){return undefined;}
    try{
      const context=this.getUIContext().getHostContext() as common.UIAbilityContext;
      const store=new VirtualPlanStore(context,scope,()=>this.virtualPlanScope());
      const saved=await store.current();
      if(saved.state==='ready'){return saved.item?.plan;}
      if(saved.state!=='none'){return undefined;}
      const bytes=await context.resourceManager.getRawFileContent('virtual-key-default.json');
      const raw=util.TextDecoder.create('utf-8',{fatal:true}).decodeToString(bytes);
      const result=adaptUuPlan(raw,'builtin');
      return result.ok?result.plan:undefined;
    }catch(_){return undefined;}
  }
  private async refreshVirtualPlan():Promise<void> {
    const revision=++this.virtualPlanRevision;
    const scope=this.virtualPlanScope();
    const plan=await this.readVirtualPlan(scope);
    if(this.visible&&revision===this.virtualPlanRevision&&scope===this.virtualPlanScope()){
      this.selectedVirtualPlan=plan;
    }
  }
  private displayedVirtualPlan():VirtualPlan|undefined {
    return this.virtualKeysOn?this.virtualPlan:this.selectedVirtualPlan;
  }
  private mappingToggleAllowed(plan:VirtualPlan|undefined):boolean {
    return canTogglePanelMapping(this.inputAvailable(),this.virtualKeysOn,this.viewportW>this.viewportH,
      !!plan?.canActivate,this.mode);
  }
  private async toggleVirtualKeys():Promise<void> {
    if(this.virtualKeysLoading||!this.mappingToggleAllowed(this.displayedVirtualPlan())){return;}
    if(this.virtualKeysOn){
      this.virtualKeysOn=false;
      this.toggleTools(false);
      return;
    }
    const run=session.generation;
    const scope=this.virtualPlanScope();
    const revision=++this.virtualPlanRevision;
    this.virtualKeysLoading=true;
    try{
      const plan=await this.readVirtualPlan(scope);
      if(run!==session.generation||scope!==this.virtualPlanScope()||revision!==this.virtualPlanRevision||
        !this.visible||!this.toolsOpen||this.operationsPage!=='key_mapping'){return;}
      this.selectedVirtualPlan=plan;
      if(!plan||!plan.canActivate){
        this.getUIContext().getPromptAction().showToast({message:'方案无法启用，请重新选择'});
        return;
      }
      if(!this.mappingToggleAllowed(plan)){return;}
      this.safeReset();
      if(plan.camera&&!this.camera.configure(plan.camera)){
        this.getUIContext().getPromptAction().showToast({message:'视角设置无效'});
        return;
      }
      this.virtualPlan=plan;
      this.cameraMode=!!plan.camera?.enabled;
      this.remoteCursorHidden=undefined;
      this.autoHideControls=false;
      this.camera.setFrame(this.frameWidth,this.frameHeight);
      this.virtualKeysHidden=false;
      this.virtualKeysOn=true;
      this.toggleTools(false);
    }finally{this.virtualKeysLoading=false;}
  }
  private toggleCameraMode():void {
    if(!this.inputAvailable()||!this.virtualKeysOn||!this.virtualPlan?.camera?.enabled){return;}
    this.safeReset();this.remoteCursorHidden=undefined;this.cameraMode=!this.cameraMode;this.autoHideControls=!!this.virtualPlan?.camera?.autoHide&&!this.cameraMode;this.toggleTools(false);
  }
  private manageVirtualKeys(edit:boolean=false):void{this.safeReset();this.virtualKeysOn=false;this.toggleTools(false);this.getUIContext().getRouter().pushUrl({url:'pages/VirtualPlanPage',params:{origin:'remote',mode:edit?'edit':'select'}}).catch(()=>{});}
  private virtualVisibleControls():VirtualControl[]{
    const plan=this.virtualPlan;if(!plan){return [];}if(this.virtualKeysHidden){return plan.controls.filter((c:VirtualControl)=>c.kind==='visibility');}const roots=plan.controls.filter((c:VirtualControl)=>!c.ownerId&&(c.visible||c.kind==='visibility'));let visible:VirtualControl[];if(this.virtualFolder){const parent=roots.find((c:VirtualControl)=>c.id===this.virtualFolder);const children=plan.controls.filter((c:VirtualControl)=>c.ownerId===this.virtualFolder&&(c.visible||c.kind==='visibility')).sort((a:VirtualControl,b:VirtualControl)=>a.order-b.order);if(parent?.kind==='folder_list'){visible=[parent,...children];}else{visible=roots.concat(children);}}else{visible=roots;}if(this.autoHideControls){return visible.filter((c:VirtualControl)=>c.kind==='visibility'||!c.extra.autoHide);}return visible;
  }
  private baseVirtualSize(c:VirtualControl):number{return Math.max(40,Math.min(160,c.radius*2));}
  private baseVirtualPoint(c:VirtualControl):TouchPoint {
    let x=c.x*this.stageW,y=c.y*this.stageH;const plan=this.virtualPlan;
    if(c.ownerId&&plan){const parent=plan.controls.find((item:VirtualControl)=>item.id===c.ownerId);if(parent){const children=plan.controls.filter((item:VirtualControl)=>item.ownerId===parent.id).sort((a:VirtualControl,b:VirtualControl)=>a.order-b.order);const slot=children.findIndex((item:VirtualControl)=>item.id===c.id);if(parent.kind==='folder_round'){const angle=2*Math.PI*slot/Math.max(1,children.length)-Math.PI/2;const distance=Math.max(52,parent.radius);x=parent.x*this.stageW+Math.cos(angle)*distance;y=parent.y*this.stageH+Math.sin(angle)*distance;}else{const rows=Math.ceil(children.length/2),column=slot%2,row=Math.floor(slot/2),side=parent.x>0.5?-1:1;x=parent.x*this.stageW+side*(60+column*48);y=parent.y*this.stageH+(row-(rows-1)/2)*48;}}}
    const size=this.baseVirtualSize(c);return {id:0,x:Math.max(0,Math.min(this.stageW-size,x-size/2)),y:Math.max(0,Math.min(this.stageH-size,y-size/2))};
  }
  private virtualLayoutKey:string='';private virtualLayoutCache:VirtualLayout={complete:false,items:[]};
  private virtualLayout():VirtualLayout {
    const controls=this.virtualVisibleControls();const key=JSON.stringify([this.stageW,this.stageH,this.virtualFolder,this.virtualKeysHidden,controls]);
    if(key!==this.virtualLayoutKey){const digits=controls.filter((control:VirtualControl)=>!control.ownerId&&['1','2','3','4'].includes(control.label));const align=!!this.virtualPlan&&this.virtualPlan.source==='builtin'&&digits.length===4&&digits.every((control:VirtualControl)=>Math.abs(control.x-digits[0].x)<0.002&&Math.abs(control.radius-digits[0].radius)<0.1);const requests:VirtualPlacementRequest[]=controls.map((control:VirtualControl):VirtualPlacementRequest=>{const point=this.baseVirtualPoint(control);const size=this.baseVirtualSize(control);return {id:control.id,x:point.x+size/2,y:point.y+size/2,size:size,group:this.virtualFolder&&controls.some((item:VirtualControl)=>item.id===this.virtualFolder&&item.kind==='folder_list')?(control.id===this.virtualFolder?'folder-list-parent':control.ownerId===this.virtualFolder?'folder-list-child':''):(align&&digits.includes(control)?'builtin-digits':'')};});this.virtualLayoutCache=layoutVirtualControls(requests,this.stageW,this.stageH);this.virtualLayoutKey=key;}
    return this.virtualLayoutCache;
  }
  private virtualPlacement(c:VirtualControl):VirtualPlacement {return this.virtualLayout().items.find((item:VirtualPlacement)=>item.id===c.id)||{id:c.id,x:0,y:0,size:0};}
  private virtualSize(c:VirtualControl):number{return this.virtualPlacement(c).size;}
  private virtualPoint(c:VirtualControl):TouchPoint {const item=this.virtualPlacement(c);return {id:0,x:item.x,y:item.y};}
  private mobile:MobileInput=new MobileInput((events:RemoteInput[])=>this.dispatchOwned('mobile',events));
  private virtualMouseControls:VirtualMouseControls=new VirtualMouseControls(this.virtualMouse,this.mobile,{
    canInput:()=>this.mode===TouchMode.VirtualMouse&&this.pointerControlsVisible()&&this.virtualContacts.ready(),
    send:(owner:string,events:RemoteInput[])=>this.dispatchOwned(owner,events),
    showPointer:()=>this.showTouchCursor(),
    releaseInput:()=>this.safeReset(),
    middleButton:traceVirtualMouseMiddle
  });
  private hardware:HardwareInput=new HardwareInput((events:RemoteInput[])=>this.dispatchOwned('hardware',events));
  private pointer:HardwareInput=new HardwareInput((events:RemoteInput[])=>this.dispatchOwned('pointer',events));
  private trackpad:TrackpadGestures=new TrackpadGestures((a:TouchAction)=>this.touchAction(a),
    (v:TouchView)=>{this.zoom=v.zoom;this.panX=v.panX;this.panY=v.panY;this.refreshMobileCursor();},
    (observation:TrackpadObservation)=>this.trackpadObservation(observation),
    new TrackpadWheel(()=>{this.virtualAnchor();return this.mobile.flush();},
      (events:RemoteInput[])=>this.dispatchOwned('mobile',events)));
  private touch:MobileTouch=this.trackpad.touch;
  private offViewerDisplay:(()=>void)=()=>{};
  private observeViewerDisplay():void {
    this.offViewerDisplay();
    this.offViewerDisplay=windowPolicy.observeDisplay((value:display.Display|undefined)=>{
      if(value){session.setViewerDisplay(value.width,value.height,value.refreshRate);}
      center.setDisplayRefresh(value?.refreshRate||0);
    });
  }
  aboutToAppear():void {
    this.offVirtualAccount=client.monitor((view:AuthView)=>{
      const scope=view.loggedIn?(view.wallpaperAccountKey||'unavailable'):'offline';
      if(scope===this.virtualAccount){return;}
      if(this.virtualAccount){this.safeReset();this.virtualKeysOn=false;this.virtualPlan=undefined;}
      this.virtualAccount=scope;
      this.selectedVirtualPlan=undefined;
      if(this.visible){this.refreshVirtualPlan();}
    });
    try{inputDevice.on('change',this.keyboardDeviceListener);}catch(_){}
    this.mic.setContext(this.getUIContext().getHostContext() as common.UIAbilityContext);
    this.mic.observe((view:MicrophoneView)=>{this.micActive=view.enabled||view.pending||view.capturing;this.micText=view.text;});
    this.mic.setForeground(true);
    this.loadInputPreferences();
    this.screenOwner=windowPolicy.acquireVideoScreen();
    this.offScreenSession=session.monitorState(()=>{
      if(this.visible&&this.joining&&session.disconnectingAllWindows){this.leave();return;}
      this.syncScreenOn();
    });
    this.visible=true;this.orientationChoice=windowPolicy.getRemoteOrientation();this.desktopName=session.deviceName||'远程桌面';windowPolicy.applyRemote(true).then(()=>{if(!this.exitPending){this.updateInsets();}});if(pcHost.supported){session.setForeground(true,false);}this.advanced.setForeground(true);this.syncAutoClipboard();
    try{this.previousKeyboardAvoid=this.getUIContext().getKeyboardAvoidMode();this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.NONE);}catch(_){}
    this.releaseWindow=windowPolicy.observe((value:WindowSnapshot)=>{const wasFull=this.remoteFullscreen;this.safeLeft=value.insets.left;this.safeRight=value.insets.right;this.safeTop=value.insets.top;this.safeBottom=value.insets.bottom;this.imeHeight=value.keyboardHeight;this.remoteFullscreen=value.fullscreen;if(pcHost.supported&&value.fullscreen&&!wasFull){this.railFolded=true;}if(pcHost.supported&&!value.fullscreen&&wasFull){windowPolicy.beginScopedRemoteTitle((active:boolean,right:number)=>{this.mergedPcTitle=active;this.titleButtonInset=right;});}this.updateVideoInsets();this.scheduleInitialCanvasFocus();});
    center.connect((r:SettingRequest)=>session.setting(r));center.observe((v:ControlView)=>{if(this.exitPending){return;}if(v.sessionReset!==this.centerView.sessionReset){this.advanced.disconnect();this.advancedOpen=false;const remembered=this.preferences?.loadVideoQuality()||[5,0];this.qa=remembered[0];this.bitrateMbps=remembered[1];if(this.qa===6&&this.bitrateMbps>0){center.apply({kind:'quality',value:6,customBps:this.bitrateMbps*1000000},'恢复自定义 '+this.bitrateMbps+' Mbps');}else if(this.qa!==5){center.apply({kind:'quality',value:this.qa},'恢复画质');}this.requestedFps=0;this.requestedResolution='remote';this.requestedLock=false;this.requestedMute=false;this.centerOpen=false;this.monitorRequestError='';}this.centerView=snapshotView(v);this.restoreReconnectState();this.refreshWindowsUnlock();this.restoreRememberedPrivacy();});
    center.capabilities(videoCapabilities());
    this.observeViewerDisplay();
    this.offInputReset=session.observeInputReset(()=>this.clearLocal());
    this.offSession=session.observe((s:string)=>{if(this.exitPending||this.returnAfterHiddenRoom()){return;}this.signalText=s;this.touchSupport=session.touchSupport;this.syncPreferredMode();this.failureText=session.lastFailure;this.joinBusy=session.joinBusy&&session.joinBusyDeviceKey===this.routeDeviceKey();this.hasFrame=session.firstFrame;if(!session.busy&&this.draftHistory.length){this.draftHistory=[];}this.active=session.busy;this.controlEnabled=session.controlOpen&&session.firstFrame;if(!session.busy){this.restoreViewModes();this.noteRemoteCursorHidden(undefined);}this.frameWidth=session.frameWidth;this.frameHeight=session.frameHeight;this.geometry();if(!session.busy&&this.terminalOpen){this.closeTerminal();}if(!session.windowFocused){this.closeTerminal();if(this.directLockFlow){deviceLockRequest.finish(session.selected,'锁屏已取消：窗口已失焦。');this.leave();}}if(this.maybeResumeMobileDesktop()){return;}if(!session.controlOpen||!session.busy){this.clearRemoteCursor();}this.syncRemoteCursor();this.beginOnSurface();this.applyInitialTool();this.applyDirectLock();this.scheduleInitialCanvasFocus();this.captureRemoteCover();this.syncScreenOn();this.syncAutoClipboard();this.restoreReconnectState();this.syncVirtualGate();});
    this.syncInputGate();
    this.tickTimer=setInterval(()=>{if(this.exitPending){return;}this.touch.tick(Date.now());if(this.padReady()){this.gamepad.flush();}this.syncMicrophone();this.pollRemoteCursor();},40);
  }
  private releasePageBindings():void {
    this.offViewerDisplay();this.offScreenSession();this.offInputReset();this.offSession();
    this.offVirtualAccount();center.observe(undefined);
    // Native audioStop joins its worker. Explicit exits leave that to performCancel.
    this.advanced.dispose(!this.exitPending);
    this.pcCanvasHovered=false;this.remoteCursor.dispose(windowPolicy.ownWindowId());
    if(!pcHost.supported){session.setMobileDesktopRoute('');}
    this.releaseRemoteClose();windowPolicy.endRemoteTitle();
    windowPolicy.releaseVideoScreen(this.screenOwner);this.screenOwner=0;
    if(this.releaseWindow){this.releaseWindow();this.releaseWindow=undefined;}
    try{this.getUIContext().setKeyboardAvoidMode(this.previousKeyboardAvoid);}catch(_){}
    deviceLockRequest.cancel();this.lockToken='';
  }
  aboutToDisappear():void {
    this.visible=false;this.pcCanvasHovered=false;this.retryRevision++;this.retrying=false;
    this.clearProxyPaste();
    try{inputDevice.off('change',this.keyboardDeviceListener);}catch(_){}
    this.dialog.close();
    this.mic.observe(undefined);this.mic.dispose();
    this.stopGamepad();
    if(this.tickTimer>=0){clearInterval(this.tickTimer);this.tickTimer=-1;}
    this.clearToolsTimer();
    // Explicit exit has already released the page's shared bindings. Its late
    // lifecycle callbacks must never reset or close a subsequent session.
    if(this.exitPending){return;}
    this.closeTerminal(true);this.safeReset();this.releasePageBindings();
    this.exitPending=true;
    if(this.surfaceId){session.clearPrimarySurface(this.surfaceId);this.surfaceId='';}
    if(session.busy&&!session.isClosing){
      if(session.multiMode&&detached.hasPane()){session.closeMultiPrimary();}
      else{session.cancel('remote_page_closed');}
    }
    windowPolicy.applyRemote(false);
  }
  private onSurfaceDestroyed():void {
    const surface=this.surfaceId;this.surfaceId='';
    if(this.exitPending||!surface){return;}
    if(session.isClosing){session.clearPrimarySurface(surface);}
    else if(session.multiMode&&detached.hasPane()){session.clearPrimarySurface(surface);session.closeMultiPrimary();}
    else{session.surfaceDestroyed(surface);}
    this.syncScreenOn();
  }
  onPageShow():void {
    if(this.exitPending){return;}
    this.visible=true;
    this.observeViewerDisplay();
    if(this.returnAfterHiddenRoom()){return;}
    if(pcHost.supported){
      this.releaseRemoteClose();
      this.releaseRemoteClose=windowPolicy.bindRemoteClose(()=>this.requestExit());
      windowPolicy.beginScopedRemoteTitle((active:boolean,right:number)=>{this.mergedPcTitle=active;this.titleButtonInset=right;});
    }
    this.syncScreenOn();this.mic.setForeground(true);windowPolicy.applyRemote(true);
    this.syncAutoClipboard();
    this.refreshVirtualPlan();
    this.syncInputGate();
    if (!this.maybeResumeMobileDesktop()) { this.beginOnSurface(); }
  }
  onPageHide():void {if(this.exitPending){return;}this.visible=false;this.pcCanvasHovered=false;this.remoteCursor.restoreDefault(windowPolicy.ownWindowId(),true);this.clearProxyPaste();if(pcHost.supported){pcKeyboardWindows.close();}this.releaseRemoteClose();windowPolicy.endRemoteTitle();this.syncScreenOn();this.syncAutoClipboard();this.mic.setForeground(false);deviceLockRequest.cancel();this.lockToken='';this.closeTerminal();this.safeReset();this.restoreViewModes();this.syncInputGate();}
  private clearRemoteCursor():void {
    if(this.remoteCursorShape!==undefined||this.mobileCursorView!==undefined){
      this.remoteCursorShape=undefined;
      this.remoteCursorImageFailed='';
      this.mobileCursorView=undefined;
    }
    if(pcHost.supported){this.remoteCursor.restoreDefault(windowPolicy.ownWindowId());}
  }
  private mobileVideoScale():number {
    const frame=this.frameWidth;
    if(!(frame>0)){return 1;}
    const displayed=this.fitWidth()*this.zoom;
    return displayed>0?displayed/frame:1;
  }
  private refreshMobileCursor():void {
    const videoScale=this.mobileVideoScale();
    this.mobileFallbackView=mobileFallbackCursor(this.mouseSize,videoScale);
    if(pcHost.supported||session.cursorCaptureEnabled||!this.remoteCursorShape||this.remoteCursorShape.hash===this.remoteCursorImageFailed){
      if(this.mobileCursorView!==undefined){this.mobileCursorView=undefined;}
      return;
    }
    this.mobileCursorView=mobileCursorLayout(this.remoteCursorShape,this.mouseSize,this.centerView.display?.selectedScreen??undefined,videoScale);
  }
  private syncRemoteCursor(force:boolean=false):void {
    if(!pcHost.supported){this.refreshMobileCursor();return;}
    const allowed=shouldApplyPcCursor(
      true,
      this.visible&&session.windowFocused,
      this.controlEnabled,
      this.viewOnly,
      this.watching(),
      this.inputOverlayOpen(),
      this.keyboard,
      session.cursorCaptureEnabled,
      session.displayBlocked||!!this.centerView.display?.inputBlocked,
      this.pcCanvasHovered,
      this.remoteCursorShape!==undefined,
    );
    if(allowed){
      const displayState=this.centerView.display;
      const selected=displayState?.selectedScreen??undefined;
      const active=selected===undefined?undefined:(displayState?.screens||[]).find((s:ScreenRow)=>s.id===selected);
      const currentDpi=active&&active.dpiScale?active.dpiScale.currentDpi:null;
      const remoteDpi=typeof currentDpi==='number'&&Number.isFinite(currentDpi)?currentDpi:undefined;
      this.remoteCursor.apply(windowPolicy.ownWindowId(),this.remoteCursorShape,selected,force,remoteDpi);
    }else{
      this.remoteCursor.restoreDefault(windowPolicy.ownWindowId(),force);
    }
  }
  private pollRemoteCursor():void {
    if(!session.controlOpen||session.isClosing||session.cursorCaptureEnabled){
      if(this.remoteCursorShape!==undefined){this.clearRemoteCursor();}
      return;
    }
    const next=session.pollCursor();
    if(next){
      this.remoteCursorShape=next;
      this.remoteCursorImageFailed='';
      this.syncRemoteCursor();
    }
  }
  private syncMicrophone():void {
    const allowed=this.visible&&this.controlEnabled&&session.busy&&!session.isClosing&&!this.exitPending&&
      !session.watch&&!this.centerView.watch&&!this.lockToken;
    if(this.micAllowed!==allowed){this.micAllowed=allowed;this.mic.setControlAllowed(allowed);}
  }
  private toggleMicrophone():void {
    if(this.micActive){this.mic.disable();return;}
    this.syncMicrophone();if(this.micAllowed){this.mic.enable();}
  }
  onBackPress():boolean {if(this.exitPending){return true;}if(this.terminalOpen){this.requestTerminalReturn();return true;}if(this.monitorsOpen){this.openMonitors(false);return true;}if(this.advancedOpen){if(this.advancedInitial===3&&this.fileBrowsing){this.fileBrowsing=false;}else{this.closeAdvanced();}return true;}if(this.centerOpen){this.openCenter(false);return true;}if(this.keyboard){this.closeKeyboard();return true;}if(this.toolsOpen){if(this.operationsPage!=='ops'){this.operationsPage=operationsParent(this.operationsPage);}else{this.toggleTools(false);}return true;}this.requestExit();return true;}
  private updateVideoInsets():void{const value=windowPolicy.videoInsets();this.videoLeft=value.left;this.videoRight=value.right;this.videoTop=value.top;this.videoBottom=value.bottom;}
  private updateInsets():void{this.updateVideoInsets();const insets=windowPolicy.insets();this.safeLeft=insets.left;this.safeRight=insets.right;this.safeTop=insets.top;this.safeBottom=insets.bottom;}
  private clearToolsTimer():void{if(this.toolsTimer>=0){clearTimeout(this.toolsTimer);this.toolsTimer=-1;}}
  // Panels close only by explicit action: a late swipe must never hit the desktop.
  private armToolsTimer():void {this.clearToolsTimer();}
  private syncInputGate():void {if(this.exitPending){return;}const panel=this.terminalOpen||this.keyboard||this.toolsOpen||this.centerOpen||this.advancedOpen||this.monitorsOpen;if(this.canvasPanelWasOpen&&!panel&&this.initialCanvasFocusDone){this.canvasFocusRestorePending=true;}this.canvasPanelWasOpen=panel;session.pauseInput(this.terminalOpen||!this.visible||this.exitPending||this.exitConfirming||this.toolsOpen||this.centerOpen||this.advancedOpen||this.monitorsOpen);windowPolicy.setPanelSurface(panel);this.hardwareGates();this.syncRemoteCursor();this.syncVirtualGate();if(!this.initialFocusReady()){this.canvasFocusEpoch++;this.initialCanvasFocusScheduled=false;}else{this.scheduleInitialCanvasFocus();}}
  private toggleTools(value:boolean):void {this.safeReset(TrackpadEnd.InputGate);this.toolsOpen=value;if(value){this.centerOpen=false;this.advancedOpen=false;this.monitorsOpen=false;this.keyboard=false;}this.syncInputGate();this.armToolsTimer();}
  private openAdvanced(page:number):void {
    if(page===3&&pcHost.supported){
      this.safeReset();this.toolsOpen=false;this.syncInputGate();
      pcFileWindows.open({deviceKey:session.selected,deviceName:this.desktopName,borrowed:true}).catch(()=>{
        if(this.visible){this.getUIContext().getPromptAction().showToast({message:'无法打开文件窗口，请关闭已有文件窗口后重试。'});}
      });
      return;
    }
    this.fileBrowsing=false;this.childParent=this.toolsOpen?this.operationsPage:'';this.safeReset();this.toolsOpen=false;this.advancedInitial=page;this.advancedOpen=true;this.syncInputGate();this.armToolsTimer();
  }
  private restoreTools():void {if(this.childParent){this.operationsInitial=this.childParent;this.operationsPage=this.childParent;this.toolsOpen=true;this.childParent='';}}
  private closeAdvanced():void {this.fileBrowsing=false;this.safeReset();this.advancedOpen=false;this.restoreTools();this.syncInputGate();this.clearToolsTimer();}
  private bottomRail():boolean{return !pcHost.supported&&this.viewportH>this.viewportW;}
  private railWidth():number {return this.viewportH<440?78:88;}
  private railVisible():boolean {return this.railAvailable()&&!this.keyboard;}
  private railIdleDelay():number {
    if(this.inputOverlayOpen()||this.keyboard||!this.hasFrame||this.exitPending||this.exitConfirming){return 0;}
    if(pcHost.supported&&this.remoteFullscreen){return this.railDelay>0?this.railDelay:5;}
    return this.railDelay;
  }
  private changeRailDelay(seconds:number):void {
    this.railDelay=seconds;
    this.railFolded=false;
    this.preferences?.saveRailDelay(seconds);
  }
  // In auto-hide mode the toolbar floats over a stable canvas, even while expanding.
  private reserveRail():boolean {return this.railAvailable()&&!(pcHost.supported&&this.remoteFullscreen)&&(this.railDelay===0||this.inputOverlayOpen());}
  private railAvailable():boolean {return (!pcHost.supported||this.remoteFullscreen)&&!this.terminalOpen&&(this.hasFrame||session.hasEstablishedVideo)&&!this.failureText;}
  private contentTop():number {return pcHost.supported&&this.remoteFullscreen?0:(this.mergedPcTitle?48:this.safeTop+(pcHost.supported?56:0));}
  private pcTitleLayout():PcTitleLayout{return pcTitleLayout(this.viewportW,this.mergedPcTitle?this.titleButtonInset:this.safeRight);}
  private pcDisconnectWidth():number {return this.pcTitleLayout().compact?32:52;}
  private pcFullscreenWidth():number {return this.pcTitleLayout().compact?32:52;}
  private drawerRightInset():number {return this.safeRight+(this.railVisible()&&!this.bottomRail()?this.railWidth()+8:0);}
  private clearActionOverlays():void {this.safeReset();this.toolsOpen=false;this.centerOpen=false;this.advancedOpen=false;this.monitorsOpen=false;this.keyboard=false;this.childParent='';this.syncInputGate();}
  private dismissRemoteMenu():void {
    if(!(this.toolsOpen||this.centerOpen||this.monitorsOpen||this.advancedOpen)){return;}
    this.fileBrowsing=false;this.safeReset(TrackpadEnd.InputGate);
    this.toolsOpen=false;this.centerOpen=false;this.advancedOpen=false;this.monitorsOpen=false;this.childParent='';
    this.syncInputGate();this.clearToolsTimer();
  }
  private pcSheetBodyMaxHeight(pad:number,header:number,space:number):number {
    return Math.max(120,this.presentation().panelHeight-pad*2-header-space);
  }
  private presentation():RemotePresentation{return remotePresentation({width:this.viewportW,height:this.viewportH,left:this.videoLeft,right:this.videoRight,top:pcHost.supported?this.contentTop():this.videoTop,bottom:this.videoBottom,railWidth:this.reserveRail()&&!this.bottomRail()?this.railWidth():0,railHeight:this.reserveRail()&&this.bottomRail()?72:0,mobile:!pcHost.supported,panel:this.toolsOpen||this.centerOpen||this.monitorsOpen||this.advancedOpen,frameWidth:this.frameWidth,frameHeight:this.frameHeight,railTop:this.reserveRail()&&this.bottomRail()?this.railPlacement().top:undefined,pcControlsRight:pcHost.supported?(this.mergedPcTitle?this.titleButtonInset:this.safeRight)+this.pcDisconnectWidth()+4:undefined});}
  private buttonTravel():RailBox {
    return railTravel(this.viewportW,this.viewportH,Math.max(this.safeLeft,this.videoLeft),Math.max(this.safeTop,this.videoTop),
      Math.max(this.safeRight,this.videoRight),Math.max(this.safeBottom,this.videoBottom));
  }
  private buttonAnchor():RailPoint {
    const travel=this.buttonTravel();
    const saved=this.viewportW>this.viewportH?this.railLandscape:this.railPortrait;
    if(saved.length===2){return {x:travel.x+saved[0]*travel.width,y:travel.y+saved[1]*travel.height};}
    const stage=this.presentation();
    const width=this.fitWidth()*this.zoom,height=this.fitHeight()*this.zoom;
    const video:RailBox={x:stage.x+(this.stageW-width)/2+this.panX,y:stage.y+(this.stageH-height)/2+this.panY,
      width:width,height:height};
    const mouse:RailBox[]=[];
    if(this.mode===TouchMode.VirtualMouse&&this.pointerControlsVisible()){
      const panel=this.mousePanelLayout();
      for(const area of panel.areas){
        mouse.push({x:stage.x+panel.left+area.x,y:stage.y+panel.top+area.y,width:area.width,height:area.height});
      }
    }
    return railCorner(travel,video,mouse);
  }
  private saveButtonAnchor(landscape:boolean,point:RailPoint):void {
    if(landscape){this.railLandscape=[point.x,point.y];}
    else{this.railPortrait=[point.x,point.y];}
    this.preferences?.saveRailPosition(landscape,point.x,point.y);
  }
  private railPlacement():RemoteRailPlacement{return remoteRailPlacement(this.viewportW,this.viewportH,this.videoLeft,this.videoRight,this.videoTop,this.bottomRail()?Math.max(this.videoBottom,this.safeBottom):this.videoBottom,this.bottomRail(),this.viewportH<440);}
  private watching():boolean {return session.watch||this.centerView.watch;}
  private inputSurfaceAvailable():boolean {
    return this.visible&&session.windowFocused&&session.appForeground&&!this.exitPending&&!this.exitConfirming&&
      !this.failureText&&!this.watching()&&!session.displayBlocked&&!this.screenBusy&&
      !this.centerView.display?.displayPending&&!this.centerView.display?.inputBlocked&&!this.centerView.display?.displayError;
  }
  private inputAvailable():boolean {
    return this.controlEnabled&&session.busy&&!session.isClosing&&!this.viewOnly&&this.inputSurfaceAvailable();
  }
  // The detached keyboard sub window takes foreground focus away from the main
  // window, so it must not require session.windowFocused while it is open.
  private detachedInputSurfaceAvailable():boolean {
    return this.visible&&(session.windowFocused||pcKeyboardWindows.isOpen())&&session.appForeground&&!this.exitPending&&!this.exitConfirming&&
      !this.failureText&&!this.watching()&&!session.displayBlocked&&!this.screenBusy&&
      !this.centerView.display?.displayPending&&!this.centerView.display?.inputBlocked&&!this.centerView.display?.displayError;
  }
  private detachedInputAvailable():boolean {
    return this.controlEnabled&&session.busy&&!session.isClosing&&!this.viewOnly&&this.detachedInputSurfaceAvailable();
  }
  private loadInputPreferences():void {
    this.externalKeyboard=pcHost.supported;
    const context=this.getUIContext().getHostContext();
    if(context){this.preferences=new RemotePreferences(context);
      this.fullPortrait=this.preferences.loadFullKeyboard(false,false);
      this.fullLandscape=this.preferences.loadFullKeyboard(false,true);
      this.fullPc=this.preferences.loadFullKeyboard(true,false);
      this.railLandscape=this.preferences.loadRailPosition(true);
      this.railPortrait=this.preferences.loadRailPosition(false);
      this.railDelay=this.preferences.loadRailDelay();session.setVideoPreferences(this.preferences);this.codecPreference=this.preferences.loadVideoCodec();this.chroma=this.preferences.loadChroma();const value=this.preferences.load();this.externalKeyboard=this.preferences.loadExternalKeyboard(pcHost.supported);this.preferredMode=value.mode;this.mode=effectiveInputMode(this.preferredMode,this.touchSupport,session.multiMode);this.speed=value.speed;this.mouseSize=value.mouseSize;this.mouseOpacity=value.mouseOpacity;this.mousePanelX=value.mouseX;this.mousePanelY=value.mouseY;const dock=this.preferences.loadKeyboardDockOffset();this.keyboardOffsetX=dock.x;this.keyboardOffsetY=dock.y;if(!this.preferences.available){this.preferenceHint='未能读取本机偏好，本次使用直接触控。';}}
    else{this.preferenceHint='本次使用直接触控，偏好暂时无法保存。';}
    this.setTouchMode(this.mode);this.touch.setSpeed(this.speed);this.touch.setViewOnly(false);
  }
  private async saveInputPreferences():Promise<void> {
    const revision=++this.preferenceWrite;
    this.preferenceHint='正在记住选择…';
    const saved=this.preferences?await this.preferences.save(this.preferredMode,this.speed,this.mouseSize,this.mouseOpacity,this.mousePanelX,this.mousePanelY):false;
    if(this.visible&&revision===this.preferenceWrite){this.preferenceHint=saved?'已记住操作方式和速度，下次连接沿用。':'本次选择已生效，未能保存到本机。';}
  }
  private setTouchMode(mode:TouchMode):void {
    this.mode=mode;
    this.touch.setMode(mode);
    if(usesLocalPointer(mode)){this.showTouchCursor();}
  }
  private chooseInputMode(mode:TouchMode):void {
    if(!canChoosePanelMode(mode,this.inputAvailable(),this.touchSupport,session.multiMode)){return;}
    this.safeReset();
    if(!supportsPanelMapping(mode)){this.virtualKeysOn=false;}
    this.preferredMode=mode;
    this.setTouchMode(mode);
    this.saveInputPreferences();this.syncInputGate();
  }
  private syncPreferredMode():void {
    const capability=`${session.generation}/${this.touchSupport}/${session.multiMode}`;
    if(capability===this.inputCapability){return;}
    this.inputCapability=capability;
    const preferred=effectiveInputMode(this.preferredMode,this.touchSupport,session.multiMode);
    if(preferred===this.mode||(this.virtualKeysOn&&!supportsPanelMapping(preferred))){return;}
    this.safeReset();
    this.setTouchMode(preferred);
  }
  private changePointerSpeed(value:number,commit:boolean):void {
    this.speed=Math.max(0.3,Math.min(3,value));this.touch.setSpeed(this.speed);
    if(commit){this.saveInputPreferences();}
  }
  private resumeOperation():void {
    this.safeReset();this.viewOnly=false;this.touch.setViewOnly(false);
    if(this.watching()){center.apply({kind:'watch',enabled:false},'恢复操作');}
    this.syncInputGate();
  }
  private beginWatch():void {
    if(!this.controlEnabled||this.watching()){return;}
    this.safeReset(TrackpadEnd.InputGate);
    center.apply({kind:'watch',enabled:true},'仅观看');
  }
  private toggleViewport():void {
    if(this.watching()){return;}
    this.safeReset(TrackpadEnd.InputGate);
    this.viewOnly=!this.viewOnly;
    this.touch.setViewOnly(this.viewOnly);
    this.toggleTools(false);
  }
  private inputFeedback():RemoteInteractionFeedback {
    const state=new RemoteInteractionState();state.mode=this.mode;state.visible=this.visible;state.ready=this.controlEnabled&&this.hasFrame;
    state.exiting=this.exitPending;state.confirming=this.exitConfirming;state.failure=this.failureText;
    state.displayPending=this.screenBusy||!!this.centerView.display?.displayPending;state.displayBlocked=session.displayBlocked||!!this.centerView.display?.inputBlocked;state.displayError=this.centerView.display?.displayError||'';
    state.watch=this.watching();state.viewOnly=this.viewOnly;state.panel=this.toolsOpen?'操作面板':this.centerOpen?'画质设置':this.advancedOpen?'工具面板':this.monitorsOpen?'显示器面板':'';
    state.keyboard=this.keyboard;state.externalKeyboard=this.externalKeyboard;state.canvasFocused=this.canvasFocused;
    const feedback=interactionFeedback(state);
    const hint=tabletModeHint(this.touchSupport,session.multiMode);
    if(feedback.tone==='ready'&&this.preferredMode===TouchMode.Tablet&&this.mode===TouchMode.Direct&&hint){return new RemoteInteractionFeedback('直接触控 · 可操作',hint,'warning');}
    return feedback;
  }
  private openKeyboard(entry: 'batch' | 'virtual' = 'batch'):void {
    if(!this.inputAvailable()){return;}
    this.safeReset(TrackpadEnd.InputGate);this.toolsOpen=false;this.centerOpen=false;this.advancedOpen=false;this.monitorsOpen=false;this.keyboardDockHeight=0;
    if (pcHost.supported) {
      this.batchKeyboard = true;
      this.keyboardCollapsed = entry === 'batch';
    }
    this.keyboardAnchorY=Date.now()-this.lastClickAt<10000?this.lastClickY:-1;
    this.keyboard=true;this.syncInputGate();
  }
  private closeKeyboard():void {this.keyboard=false;this.keyboardDockHeight=0;this.imeFocused=false;this.safeReset();this.syncInputGate();}
  private modifierLabel():string {return [this.ctrl?'Ctrl':'',this.alt?'Alt':'',this.shift?'Shift':'',this.win?'Win':''].filter((s:string)=>s.length>0).join('+');}
  private syncModifiers():void {const keys=this.mobile.modifierKeys();this.ctrl=keys.includes(162);this.alt=keys.includes(164);this.shift=keys.includes(160);this.win=keys.includes(91);}
  private selectModifier(key:number):void {if(!this.inputAvailable()||this.composing){return;}this.mobile.toggleModifier(key);this.syncModifiers();this.inputHint=this.modifierLabel().length>0?'组合键先在本地选择，下一按键时发送。':'已取消组合键选择。';}
  private clearModifiers():void {this.mobile.cancel();this.syncModifiers();this.inputHint='已清除本地组合键选择。';}
  private combo(keys:number[],key:number,label:string):void {if(!this.inputAvailable()||this.composing){return;}const accepted=this.mobile.combo(keys,key);this.syncModifiers();this.inputHint=accepted?'已排队发送 '+label:'未发送，请检查连接状态。';}
  private keyboardBottom():number {return Math.max(this.safeBottom,this.imeHeight>0?this.imeHeight+8:0);}
  private fullKeyboardLayout():boolean {
    return pcHost.supported?this.fullPc:this.viewportW>this.viewportH?this.fullLandscape:this.fullPortrait;
  }
  private setFullKeyboard(full:boolean):void {
    const landscape=this.viewportW>this.viewportH;
    if(pcHost.supported){this.fullPc=full;}
    else if(landscape){this.fullLandscape=full;}
    else{this.fullPortrait=full;}
    this.preferences?.saveFullKeyboard(pcHost.supported,landscape,full);
  }
  private keyboardHeight():number {return Math.max(72,Math.min(pcHost.supported&&this.fullPc?400:350,this.viewportH-this.keyboardBottom()-this.safeTop));}
  private keyboardDockWidth():number {
    const limit=pcHost.supported?(this.keyboardCollapsed?480:this.fullPc?840:540):this.viewportW;
    return Math.max(160,Math.min(limit,this.viewportW-this.safeLeft-this.safeRight));
  }
  private keyboardDockBaseY():number {const dockH=this.keyboardDockHeight>0?this.keyboardDockHeight:260;return Math.max(this.safeTop,this.viewportH-this.keyboardBottom()-dockH);}
  private keyboardDockPlacement():KeyboardDockOffset {
    if(!pcHost.supported){return {x:this.safeLeft,y:this.keyboardDockBaseY()};}
    return clampDockOffset(this.safeLeft+this.keyboardOffsetX,this.keyboardDockBaseY()+this.keyboardOffsetY,
      this.viewportW,this.viewportH,this.keyboardDockWidth(),this.keyboardDockHeight>0?this.keyboardDockHeight:260);
  }
  private moveKeyboardDock(dx:number,dy:number):void {
    const current=this.keyboardDockPlacement();
    const next=clampDockOffset(current.x+dx,current.y+dy,this.viewportW,this.viewportH,
      this.keyboardDockWidth(),this.keyboardDockHeight>0?this.keyboardDockHeight:260);
    this.keyboardOffsetX=next.x-this.safeLeft;
    this.keyboardOffsetY=next.y-this.keyboardDockBaseY();
  }
  private finishKeyboardDrag():void {
    const current=this.keyboardDockPlacement();
    this.keyboardOffsetX=current.x-this.safeLeft;
    this.keyboardOffsetY=current.y-this.keyboardDockBaseY();
    this.preferences?.saveKeyboardDockOffset(this.keyboardOffsetX,this.keyboardOffsetY);
  }
  private detachedCommit(text:string):boolean {
    if(!this.detachedInputAvailable()||this.composing){return false;}
    const accepted=this.mobile.commitText(text);this.syncModifiers();
    this.inputHint=accepted?'文字已排队发送，请以电脑画面为准。':'文字未发送且不会重放；组合键仅接受单字母或数字。';return accepted;
  }
  private detachedImeKey(key:number,count:number):boolean {
    if(!this.detachedInputAvailable()||this.composing){return false;}
    const accepted=count===1?this.mobile.key(key):this.mobile.repeatKey(key,count);this.syncModifiers();return accepted;
  }
  private detachedSpecial(key:number,label:string):void {
    if(!this.detachedInputAvailable()||this.composing){return;}
    const accepted=this.mobile.key(key);this.syncModifiers();
    this.inputHint=accepted?'已排队发送 '+label:'未发送，请检查连接状态。';
  }
  private detachedCombo(modifiers:number[],key:number,label:string):void {
    if(!this.detachedInputAvailable()||this.composing){return;}
    const accepted=this.mobile.combo(modifiers,key);this.syncModifiers();
    this.inputHint=accepted?'已排队发送 '+label:'未发送，请检查连接状态。';
  }
  private detachedModifier(key:number):void {
    if(!this.detachedInputAvailable()||this.composing){return;}
    this.mobile.toggleModifier(key);this.syncModifiers();
  }
  private detachedClear():void {
    this.mobile.cancel();this.syncModifiers();
    this.inputHint='已清除本地组合键选择。';
  }
  private keyboardBridge():PcKeyboardBridge {
    return {
      available:()=>this.detachedInputAvailable(),
      connected:()=>this.visible&&session.busy&&!session.isClosing&&this.controlEnabled,
      desktopName:()=>this.desktopName,
      batchMode:()=>this.batchKeyboard,
      setBatchMode:(value:boolean)=>{this.batchKeyboard=value;},
      onModifier:(key:number)=>this.detachedModifier(key),
      onKey:(key:number,label:string)=>this.detachedSpecial(key,label),
      onCombo:(modifiers:number[],key:number,label:string)=>this.detachedCombo(modifiers,key,label),
      onClear:()=>this.detachedClear(),
      onCommit:(text:string)=>this.detachedCommit(text),
      onSendDraft:(text:string)=>this.detachedCommit(text),
      onImeKey:(key:number,count:number)=>this.detachedImeKey(key,count),
      canInput:()=>this.detachedInputAvailable(),
      shortcutsJson:()=>this.preferences?this.preferences.loadCustomShortcuts():'',
      saveShortcuts:(json:string)=>{this.preferences?.saveCustomShortcuts(json);},
      draftText:()=>this.keyboardDraft,
      setDraftText:(value:string)=>{this.keyboardDraft=value;},
      fullLayout:()=>this.fullPc,
      setFullLayout:(full:boolean)=>this.setFullKeyboard(full),
      collapsed:()=>this.keyboardCollapsed,
      setCollapsed:(value:boolean)=>{this.keyboardCollapsed=value;},
      onDockBack:()=>this.restoreKeyboardDock(),
      inputCongested:()=>session.inputQueueBusy,
    };
  }
  private restoreKeyboardDock():void {
    if(!this.visible){return;}
    this.keyboard=true;this.keyboardDockHeight=0;this.imeFocused=false;this.safeReset();this.syncInputGate();
  }
  private popoutKeyboard():void {
    if(!pcHost.supported||pcKeyboardWindows.isOpen()){return;}
    this.batchKeyboard=true;this.keyboardCollapsed=true;
    const bridge=this.keyboardBridge();
    this.keyboard=false;this.keyboardDockHeight=0;this.imeFocused=false;this.safeReset();this.syncInputGate();
    pcKeyboardWindows.open(bridge).catch(()=>{
      if(this.visible){
        this.getUIContext().getPromptAction().showToast({message:'无法打开独立键盘窗口，已保留内嵌键盘。'});
        if(this.inputAvailable()){this.keyboard=true;this.syncInputGate();}
      }
    });
  }
  private lastClickY:number=-1;
  private lastClickAt:number=0;
  private keyboardAnchorY:number=-1;
  private videoTransform():RemoteVideoTransform {
    const view:RemoteVideoTransform={scale:this.zoom,x:this.panX,y:this.panY};
    if(pcHost.supported||!this.keyboard){return view;}
    const editorTop=this.viewportH-this.keyboardBottom()-(this.keyboardDockHeight||MOBILE_TEXT_DOCK_HEIGHT)-this.videoTop-6;
    return keyboardPan(this.stageH,this.fitHeight(),editorTop,view,this.keyboardAnchorY);
  }
  private hardwareGates():void {
    this.hardware.setCongestionCheck(() => session.inputQueueBusy);
    const ready=this.visible&&this.inputAvailable()&&!this.inputOverlayOpen();
    const dock=this.keyboard&&this.imeFocused;
    this.hardware.setGate(dock||this.externalKeyboard,dock||this.canvasFocused&&!this.imeFocused,dock?this.keyboardReady():ready&&!this.keyboard);
    this.pointer.setGate(true,this.canvasFocused||this.keyboard,ready);
  }
  private focusCanvas():void {if(this.keyboard){return;}try{this.getUIContext().getFocusController().requestFocus(pcHost.supported?'pcPasteProxy':'touchViewport');}catch(_){return;}}
  private initialFocusReady():boolean {return pcHost.supported&&this.externalKeyboard&&this.controlEnabled&&session.windowFocused&&this.inputAvailable()&&!this.canvasFocused&&!this.imeFocused&&this.imeHeight===0&&!this.keyboard&&!this.toolsOpen&&!this.centerOpen&&!this.advancedOpen&&!this.monitorsOpen&&!this.terminalOpen;}
  private scheduleInitialCanvasFocus():void {if((this.initialCanvasFocusDone&&!this.canvasFocusRestorePending)||this.initialCanvasFocusScheduled||!this.initialFocusReady()){return;}this.initialCanvasFocusScheduled=true;const epoch=++this.canvasFocusEpoch;setTimeout(()=>{if(epoch!==this.canvasFocusEpoch){return;}this.initialCanvasFocusScheduled=false;if(this.initialFocusReady()){this.focusCanvas();}},100);}
  private canvasBlur():void {this.canvasFocused=false;this.clearProxyPaste();this.safeReset();this.hardwareGates();}
  private toggleExternalKeyboard():void {this.safeReset();this.externalKeyboard=!this.externalKeyboard;this.preferences?.saveExternalKeyboard(this.externalKeyboard);this.toggleTools(false);if(this.externalKeyboard){setTimeout(()=>{if(this.visible&&session.windowFocused&&this.externalKeyboard&&!this.toolsOpen&&!this.keyboard){this.focusCanvas();}},100);}}
  private clearProxyPasteTimer():void {if(this.proxyPasteTimer>=0){clearTimeout(this.proxyPasteTimer);this.proxyPasteTimer=-1;}}
  private clearProxyPaste():void {this.clearProxyPasteTimer();this.proxyPastePending=false;this.proxyPasteConsumedV=false;this.proxyPasteSeq++;this.pasteProxyText='';}
  private sendRemotePasteKey():void {
    if(!this.visible||session.isClosing||!this.inputAvailable()){return;}
    if(this.hardware.hasPressedVk(162)||this.hardware.hasPressedVk(163)){this.special(86,'Ctrl+V');return;}
    this.combo(session.macTarget?[91]:[162],86,session.macTarget?'Win+V':'Ctrl+V');
  }
  private handleProxyPaste(content:string,event:PasteEvent):void {
    try{event.preventDefault?.();}catch(_){}
    this.pasteProxyText='';
    this.clearProxyPasteTimer();
    this.proxyPastePending=false;
    if(!this.visible||session.isClosing){this.proxyPasteConsumedV=false;return;}
    const action=classifyProxyPasteText(content,this.advanced.lastSyncedClipboardText,this.advanced.pastePrefersRemote(content));
    if(action==='native_paste'){this.sendRemotePasteKey();return;}
    this.advanced.pushClipboardText(content,session.macTarget).then((res:ClipboardPushResult)=>{
      if(!res.ok||!this.visible||session.isClosing){return;}
      setTimeout(()=>{if(this.visible&&!session.isClosing){this.sendRemotePasteKey();}},90);
    }).catch(()=>{});
  }
  private physicalKey(event:KeyEvent,fromDock:boolean=false):boolean {
    if(event.keySource===KeySource.JOYSTICK){
      if(!this.padReady() || (event.type!==KeyType.Down && event.type!==KeyType.Up)){return false;}
      const handled=this.gamepad.key(event.deviceId,event.keyCode,event.type===KeyType.Down);
      if(handled){event.stopPropagation();}return handled;
    }
    if(event.keySource!==KeySource.Keyboard){return false;}
    this.hardwareGates();if(fromDock?!this.keyboardReady():!this.externalKeyboard||this.imeFocused||this.keyboard){return false;}
    if(event.type!==KeyType.Down&&event.type!==KeyType.Up){return false;}
    const vk=harmonyKeyToVk(event.keyCode);
    if(vk===86&&event.type===KeyType.Up&&this.proxyPasteConsumedV){this.proxyPasteConsumedV=false;event.stopPropagation();return true;}
    let ctrlDown:boolean=this.hardware.hasPressedVk(162)||this.hardware.hasPressedVk(163);
    let altDown:boolean=this.hardware.hasPressedVk(164)||this.hardware.hasPressedVk(165);
    let shiftDown:boolean=this.hardware.hasPressedVk(160)||this.hardware.hasPressedVk(161);
    let winDown:boolean=this.hardware.hasPressedVk(91)||this.hardware.hasPressedVk(92);
    try{
      if(event.getModifierKeyState?.(['Ctrl'])){ctrlDown=true;}
      if(event.getModifierKeyState?.(['Alt'])){altDown=true;}
      if(event.getModifierKeyState?.(['Shift'])){shiftDown=true;}
      if(event.getModifierKeyState?.(['Win'])){winDown=true;}
    }catch(_){}
    if(shouldInterceptPasteShortcut(pcHost.supported,fromDock,this.externalKeyboard,this.imeFocused,this.keyboard,vk,ctrlDown,altDown,shiftDown,winDown)){
      if(event.type===KeyType.Down){
        this.clearProxyPasteTimer();
        this.proxyPastePending=true;
        const seq=++this.proxyPasteSeq;
        this.proxyPasteConsumedV=true;
        this.pasteProxyText='';
        this.proxyPasteTimer=setTimeout(()=>{
          if(seq!==this.proxyPasteSeq||!this.proxyPastePending){return;}
          this.proxyPastePending=false;this.proxyPasteTimer=-1;
          this.sendRemotePasteKey();
        },80);
      }
      return false;
    }
    let releaseCapture:boolean=false;try{releaseCapture=harmonyKeyToVk(event.keyCode)===13&&(event.getModifierKeyState?.(['Ctrl','Alt'])||false);}catch(_){}
    if(harmonyKeyToVk(event.keyCode)===13&&(this.hardware.hasPressedVk(162)||this.hardware.hasPressedVk(163))&&(this.hardware.hasPressedVk(164)||this.hardware.hasPressedVk(165))){releaseCapture=true;}
    if(releaseCapture&&event.type===KeyType.Down){this.externalKeyboard=false;if(fromDock){this.closeKeyboard();}else{this.safeReset();}this.hardwareGates();event.stopPropagation();return true;}
    const handled=this.hardware.key(event.keyCode,event.type===KeyType.Down);if(handled){event.stopPropagation();}return handled;
  }
  private physicalMouse(event:MouseEvent):void {
    event.stopPropagation();if(event.source!==SourceType.Mouse||this.mode===TouchMode.Tablet){return;}if(event.action===MouseAction.Move&&!this.motionOwner.permits('pointer')){return;}
    if(event.action===MouseAction.Press){this.focusCanvas();if(this.virtualKeysOn){this.motionOwner.acquire('pointer');}}this.hardwareGates();
    this.touch.presentationOffsetY=this.keyboard?this.videoTransform().y-this.panY:0;
    const point=this.touch.mapPoint(event.x,event.y);
    if(event.action===MouseAction.Press&&point.inside&&!this.keyboard&&this.inputAvailable()){
      this.lastClickY=point.y;this.lastClickAt=Date.now();
    }
    if(pcHost.supported&&event.action===MouseAction.Move&&point.inside&&!this.pcCanvasHovered){this.pcCanvasHovered=true;this.syncRemoteCursor(true);}
    if(usesLocalPointer(this.mode)&&point.inside&&this.inputAvailable()){
      this.touchCursorActive=false;
      this.virtualMouse.x=point.x;
      this.virtualMouse.y=point.y;
    }
    const button=event.button===MouseButton.Left?1:event.button===MouseButton.Right?2:event.button===MouseButton.Middle?4:0;
    this.pointer.mouse(event.action===MouseAction.Press?'down':event.action===MouseAction.Release?'up':'move',button,point.x,point.y,point.inside);if(event.action===MouseAction.Release&&this.pointer.pressedCount()===0){this.motionOwner.release('pointer');}
  }
  private physicalAxis(event:AxisEvent):void {
    if(event.source!==SourceType.Mouse||this.mode===TouchMode.Tablet||event.getPinchAxisScaleValue()>0){return;}this.hardwareGates();
    this.pointer.wheel(-event.getHorizontalAxisValue(),-event.getVerticalAxisValue());
  }
  private padReady():boolean {
    return this.gamepadEnabled && this.visible && this.canvasFocused && this.inputAvailable() &&
      !this.toolsOpen && !this.keyboard && !this.advancedOpen && !this.centerOpen && !this.monitorsOpen && !this.terminalOpen;
  }
  private stopGamepad():void {
    if(this.gamepadEnabled){try{inputDevice.off('change',this.deviceListener);}catch(_){}}
    this.gamepadEnabled=false;
    this.gamepad.reset();
  }
  private toggleGamepad():void {
    this.safeReset();
    if(this.gamepadEnabled){this.stopGamepad();return;}
    try{inputDevice.on('change',this.deviceListener);}catch(_){
      this.getUIContext().getPromptAction().showToast({message:'系统未提供手柄设备监听'});return;
    }
    this.gamepadEnabled=true;
    this.toggleTools(false);
    this.focusCanvas();
  }
  private gamepadAxis(event:FocusAxisEvent):void {
    if(!this.padReady() || event.deviceId===undefined || event.source!==SourceType.JOYSTICK){return;}
    const id=event.deviceId;
    event.axisMap.forEach((value:number,axis:AxisModel)=>{
      this.gamepad.axis(id,axis===AxisModel.ABS_RX?2:axis===AxisModel.ABS_RY?3:axis,value);
    });
    event.stopPropagation();
  }
  private captureRemoteCover():void{
    if(!this.visible||!this.hasFrame||!session.firstFrame||!session.controlOpen||!session.busy||session.isClosing||!session.windowFocused||this.exitPending||this.directLockFlow||this.lockToken||!this.surfaceId){return;}
    const key=session.selected;const generation=session.generation;const surface=this.surfaceId;
    remoteThumbnails.captureRendered(key,surface,generation,session.frameWidth,session.frameHeight,()=>this.visible&&this.hasFrame&&session.firstFrame&&session.controlOpen&&session.busy&&!session.isClosing&&session.windowFocused&&!this.exitPending&&!this.directLockFlow&&!this.lockToken&&session.selected===key&&session.generation===generation&&this.surfaceId===surface);
  }
  private async saveDesktopThumbnail():Promise<void>{
    if(this.thumbnailPending||!this.visible||!this.hasFrame||!this.controlEnabled||this.exitPending||!this.surfaceId){return;}
    const key=session.selected;const generation=remoteThumbnails.generation;const surface=this.surfaceId;this.thumbnailPending=true;
    let pixels:image.PixelMap|undefined=undefined;
    try{
      pixels=await image.createPixelMapFromSurface(surface);
      const info=await pixels.getImageInfo();const factor=Math.min(1,480/Math.max(info.size.width,info.size.height));
      if(factor<1){await pixels.scale(factor,factor);}
      if(!this.visible||!this.hasFrame||this.exitPending||session.selected!==key||this.surfaceId!==surface){await pixels.release();pixels=undefined;this.thumbnailHint='会话已变化，未保存封面。';return;}
      const saved=remoteThumbnails.save(key,pixels,generation);pixels=undefined;
      this.thumbnailHint=saved?'已保存当前真实桌面画面；返回设备可查看时间，退出账号即清空。':'账号已变化，未保存封面。';
    }catch(_){if(pixels){pixels.release().catch(()=>{});}this.thumbnailHint='当前画面获取失败，未保存封面。';}
    finally{this.thumbnailPending=false;}
  }
  private dialogOptions:UiDialogOptions={title:'',message:'',buttons:[]};
  private dialog:CustomDialogController=new CustomDialogController({builder:UiThemeDialog({remote:true,options:this.dialogOptions}),customStyle:true,maskColor:UiColor.scrim,cancel:()=>this.dialogOptions.cancel?.()});
  private showDialog(options:UiDialogOptions):void{this.dialogOptions=options;this.dialog.open();}
  private requestTerminal():void{
    if(!this.visible||!session.windowFocused||session.watch||this.centerView.watch||!this.controlEnabled||this.exitPending||this.terminalOpen){return;}
    const key=session.selected;this.safeReset();
    this.showDialog({title:'打开交互终端？',message:this.desktopName+'\n使用当前授权会话向电脑请求终端。仅发送你手动提交的输入，电脑端仍可拒绝。关闭终端可能结束当前shell；输入输出不会保存到日志。',buttons:[{tone:'cancel',value:'取消',action:()=>{}},{tone:'primary',value:'打开终端',action:()=>{if(this.visible&&session.selected===key){this.openTerminal();}}}]});
  }
  private terminalReply(raw:string):void{
    const value=JSON.parse(raw) as TerminalReply;
    if(value.error){this.terminalStatus=value.error==='terminal_reconnect_required'?'本会话已打开过终端；请重新连接电脑后再打开，避免旧响应与新请求混淆。':'终端接口不可用或当前会话已变化。';this.terminalPhase='failed';return;}
    this.terminalPhase=value.phase||'failed';
    this.terminalOutput=(value.output||'').replace(/\u001b\[[0-?]*[ -/]*[@-~]/g,'').replace(/\u001b\][^\u0007]*(?:\u0007|$)/g,'').replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/g,'');
    this.terminalStatus=this.terminalPhase==='open'?'终端已由电脑确认打开；80×24':this.terminalPhase==='opening'?'已请求打开，等待电脑确认':this.terminalPhase==='exited'?'终端已退出':this.terminalPhase==='failed'?'电脑拒绝、响应无效、超时或发送失败；重新连接电脑后可手动重试。':'终端已关闭';
  }
  private async openTerminal():Promise<void>{
    if(!this.visible||!session.windowFocused||session.watch||this.centerView.watch||!session.controlOpen||this.exitPending||this.terminalOpen){return;}
    this.clearActionOverlays();this.terminalOpen=true;this.terminalDraft='';this.terminalOutput='';this.terminalBusy=true;this.syncInputGate();
    const generation=session.generation;try{const raw=await session.terminalCommand({action:'open',confirmed:true});if(this.terminalOpen&&generation===session.generation){this.terminalReply(raw);}}catch(_){this.terminalPhase='failed';this.terminalStatus='无法读取终端响应。';}finally{this.terminalBusy=false;}
    if(this.terminalOpen&&generation===session.generation){this.terminalTimer=setInterval(()=>this.pollTerminal(generation),400);}
  }
  private async pollTerminal(generation:number):Promise<void>{
    if(!this.terminalOpen||!this.visible||this.terminalBusy||this.terminalPolling||generation!==session.generation){return;}this.terminalPolling=true;
    try{const raw=await session.terminalCommand({action:'status'});if(this.terminalOpen&&generation===session.generation){this.terminalReply(raw);}}catch(_){}finally{this.terminalPolling=false;}
  }
  private async terminalSend(text:string,line:boolean=false):Promise<void>{
    if(!this.terminalOpen||this.terminalPhase!=='open'||this.terminalBusy||!this.visible||!text){return;}
    const generation=session.generation;this.terminalBusy=true;
    try{const raw=await session.terminalCommand({action:'write',text:text+(line?'\r':'')});if(this.terminalOpen&&generation===session.generation){const reply=JSON.parse(raw) as TerminalReply;this.terminalReply(raw);if(reply.sent){this.terminalDraft='';}}}catch(_){this.terminalStatus='输入未完成发送；请核对电脑状态，避免重复提交。';}finally{this.terminalBusy=false;}
  }
  private requestTerminalReturn():void{
    if(!this.visible||!this.terminalOpen||this.exitPending){return;}const generation=session.generation;const key=session.selected;
    const valid=():boolean=>this.visible&&this.terminalOpen&&!this.exitPending&&generation===session.generation&&key===session.selected;
    showUiThemeDialog(this.getUIContext(),{title:'离开终端',message:'选择返回位置。这里只分离终端连接；电脑能否跨断线保留会话仍需验证。',buttons:[{tone:'primary',value:'设备列表',action:()=>{if(valid()){this.leave();}}},{tone:'primary',value:'显示远控画面',action:()=>{if(valid()){this.closeTerminal(true);}}}]});
  }
  private closeTerminal(reveal:boolean=false):void{
    if(this.terminalTimer>=0){clearInterval(this.terminalTimer);this.terminalTimer=-1;}
    if(this.terminalOpen){session.terminalCommand({action:'detach_selected'},true);}
    this.terminalStatus='终端输入已暂停，已尝试分离连接；返回画面需明确选择。';
    if(reveal){this.terminalOpen=false;}this.terminalDraft='';this.terminalOutput='';this.terminalPhase='closed';this.terminalBusy=false;this.syncInputGate();
  }
  private securityReady():boolean{return this.visible&&session.busy&&session.controlOpen&&session.controlEcho&&!session.isClosing&&session.windowFocused;}
  private requestPrivacy(mode:number):void{
    if(!this.securityReady()||this.systemActionPending||this.exitPending||this.exitConfirming||(mode===3&&this.centerView.privacySupport!==2)||(mode===2&&this.centerView.privacySupport<1)){return;}
    const key=session.selected;const generation=session.generation;this.systemActionPending=true;this.safeReset();const cancel=()=>{this.systemActionPending=false;};
    const mask=session.harmonyDesktop;
    this.showDialog({title:mode===1?'关闭防窥？':mask?'开启隐私屏保？':mode===2?'开启隐私壁纸？':'关闭电脑物理屏幕？',message:this.desktopName+'\n'+(mask?(mode===1?'撤下隐私屏保，电脑下次连接也不再自动开启。':'电脑将显示隐私屏保，本机按 Ctrl + Alt + Shift + Esc 退出。断开时撤下，下次连接自动开启。'):mode===1?'恢复电脑屏幕正常显示。':mode===2?'远程画面继续显示，电脑本地屏幕将显示所选隐私壁纸。':'电脑本地屏幕将关闭，断开后由被控端负责恢复。若远程画面中断，请改选“隐私壁纸”。'),cancel:cancel,buttons:[{tone:'cancel',value:'取消',action:cancel},{tone:'primary',value:'确认',action:async()=>{
      if(this.securityReady()&&!this.exitPending&&session.selected===key&&session.generation===generation&&session.windowFocused){
        await this.applyPrivacy(mode,key,generation,true);
      }
      cancel();
    }}]});
  }
  private async applyPrivacy(mode:number,key:string,generation:number,manual:boolean):Promise<void>{
    const requestId=++this.privacyRequestId;
    this.privacySending=true;
    const sent=await center.apply({kind:'privacy',value:mode,confirmed:true},mode===1?'关闭':session.harmonyDesktop?'隐私屏保':mode===2?'隐私壁纸':'关闭物理屏幕');
    if(requestId===this.privacyRequestId){this.privacySending=false;}
    if(requestId!==this.privacyRequestId||session.selected!==key||session.generation!==generation||session.isClosing){return;}
    if(!sent){this.privacyRecall=manual?'请求未发送，记忆未更改':'恢复请求未发送';return;}
    this.privacyRestoreGeneration=generation;
    if(session.harmonyDesktop){this.privacyRecall='';return;}
    if(manual){
      this.privacyReadGeneration=generation;
      this.privacyRetryAt=0;
      this.privacyRecall='正在保存防窥选择';
      this.preferences?.saveDevicePrivacy(key,mode===1?0:mode).then((saved:boolean)=>{
        if(requestId!==this.privacyRequestId||session.selected!==key||session.generation!==generation){return;}
        this.privacyRecall=!saved?'本机保存失败':mode===1?'已清除记忆':mode===3?'已记住关闭物理屏幕':'已记住隐私壁纸';
      }).catch(()=>{});
    }else{this.privacyRecall='已请求恢复，等待电脑确认';}
    if(mode!==3){return;}
    session.requestVideoTrack().catch(()=>{});
    setTimeout(()=>{
      if(this.visible&&!session.isClosing&&session.busy&&requestId===this.privacyRequestId&&session.generation===generation&&session.selected===key&&this.centerView.privacyCurrent===3){
        session.requestVideoTrack().catch(()=>{});
      }
    },3000);
  }
  private restoreRememberedPrivacy():void{
    if(session.harmonyDesktop){return;}
    const key=session.selected;
    if(!key||key==='assistance'||!this.securityReady()||!session.firstFrame||this.systemActionPending||this.exitPending||this.exitConfirming){return;}
    const generation=session.generation;
    if(!this.preferences||session.watch||this.directLockFlow){return;}
    const now=Date.now();
    if(this.privacyReadGeneration!==generation){
      this.privacyReadGeneration=generation;this.privacyReadAt=now;this.privacyRetryAt=0;this.privacyRetryUsed=false;
      this.privacyRemembered=this.preferences.loadDevicePrivacy(key);
      this.privacyRecall=this.privacyRemembered===3?'上次选择关闭物理屏幕':this.privacyRemembered===2?'上次选择隐私壁纸':'本机没有防窥记忆';
    }
    const mode=this.privacyRemembered;
    if(mode!==2&&mode!==3){return;}
    if(this.privacyRestoreGeneration===generation){
      if(!this.privacyRetryAt||this.privacySending){return;}
      if(this.centerView.privacyCurrent===mode){this.privacyRetryAt=0;this.privacyRecall='电脑已确认恢复';return;}
      if(now<this.privacyRetryAt){return;}
      this.privacyRetryAt=0;
      if(this.privacyRetryUsed||this.centerView.privacyCurrent!==1||this.centerView.privacyError||this.centerView.privacyErrorCode||this.centerView.privacySupport<1||(mode===3&&this.centerView.privacySupport!==2)){this.privacyRecall='电脑未确认恢复';return;}
      this.privacyRetryUsed=true;this.privacyRetryAt=now+5000;
    }else{
      if(this.centerView.privacyCurrent!==1&&(this.centerView.privacyCurrent!==0||now-this.privacyReadAt<3000)){return;}
      if(this.centerView.privacySupport<1||(mode===3&&this.centerView.privacySupport!==2)){return;}
      this.privacyRetryAt=now+5000;
    }
    this.privacyRestoreGeneration=generation;
    this.applyPrivacy(mode,key,generation,false).catch(()=>{});
  }
  private privacyStatus():string{
    const mode=this.centerView.privacyCurrent;return (this.centerView.privacyErrorCode?'防窥切换失败（错误码 '+this.centerView.privacyErrorCode+'）；':this.centerView.privacyError?'防窥切换失败；':'')+(mode===1?'防窥已关闭':mode===2?(session.harmonyDesktop?'隐私屏保已开启':'隐私壁纸已开启'):mode===3?(session.harmonyDesktop?'隐私屏保已开启':'物理屏幕已关闭'):'正在读取防窥状态')+(this.privacyRecall?' · '+this.privacyRecall:'');
  }
  private requestSystemAction(kind:RemoteSystemAction):void {
    if(!this.securityReady()||this.exitPending||this.exitConfirming||this.systemActionPending){return;}
    const selected=session.selected;const generation=session.generation;const name=this.desktopName;const label=systemActionLabel(kind);
    this.safeReset();this.systemActionPending=true;
    const cancel=()=>{this.systemActionPending=false;};
    this.showDialog({title:label+'？',message:name+'\n'+(kind==='lock_now'?'电脑将进入锁定状态，需要在电脑端解锁。':'此操作会中断会话，未保存的工作可能丢失。')+'\n通过专用协议发送，Windows 执行兼容性尚待验证。',cancel:cancel,
      buttons:[{tone:'cancel',value:'取消',action:cancel},{tone:kind==='lock_now'?'primary':'danger',value:label,action:async()=>{
        if(!this.securityReady()||this.exitPending||session.selected!==selected||session.generation!==generation){cancel();return;}
        this.systemActionText='正在发送'+label+'…';
        try{const raw=await session.setting({kind:kind,confirmed:true});if(this.visible&&session.selected===selected&&session.generation===generation){this.systemActionText=label+'：'+systemActionResult(raw);}}
        catch(_){this.systemActionText='发送结果不可用，请观察电脑状态。';}
        this.systemActionPending=false;
      }}]});
  }
  private showDesktop():void {
    if(!this.inputAvailable()){return;}this.clearActionOverlays();
    this.dispatchInput([{action:'kbd_press',key:91},{action:'kbd_press',key:68},{action:'kbd_release',key:68},{action:'kbd_release',key:91}]);
  }
  private switchWindow():void {
    if(!this.inputAvailable()){return;}this.clearActionOverlays();
    this.combo([164],9,'Alt+Tab');
  }
  private openMonitors(value:boolean,fromTools:boolean=false):void {
    this.safeReset();
    if(value){
      this.childParent=fromTools&&this.toolsOpen?this.operationsPage:'';
      this.centerOpen=false;
      this.advancedOpen=false;
      this.fileBrowsing=false;
      this.keyboard=false;
    }
    this.toolsOpen=false;
    this.monitorsOpen=value;
    if(!value){this.restoreTools();}
    this.syncInputGate();
  }
  private openOperationsDisplay():void {
    this.operationsInitial='display';
    this.operationsPage='display';
    this.toggleTools(true);
  }
  private monitorPanelStatus():string {
    const display=this.centerView.display;
    if(this.screenBusy){return '正在发送切屏请求';}
    if(this.superScreenBusy||superScreenPending(display)){return superScreenStatus(display);}
    if(this.monitorRequestError){return this.monitorRequestError;}
    if(!display?.inventoryReceived||display.displayPending||display.displayError){return this.centerView.displayText;}
    if(display.changeKind==='switch'&&!this.hasFrame){return '正在接收所选显示器画面';}
    if(display.screens.length===0){return '电脑未报告可用的显示器';}
    if(display.screens.length===1){return '电脑当前只有一块显示器';}
    return display.switchCommandSupported?'':'当前连接暂不支持切换显示器';
  }
  private monitorSelectionAvailable():boolean {
    return this.visible&&!this.exitPending&&!this.exitConfirming&&!this.screenBusy&&!this.superScreenBusy&&session.hasEstablishedVideo&&session.controlOpen&&!this.directLockFlow&&!this.lockToken&&!!this.centerView.display?.inventoryReceived&&!!this.centerView.display?.switchCommandSupported&&!this.centerView.display?.displayPending&&!superScreenPending(this.centerView.display);
  }
  private localViewportSize():ScreenSize {return {width:vp2px(this.viewportW),height:vp2px(this.viewportH)};}
  private displayModeAvailable():boolean {return this.controlEnabled&&!this.exitPending&&!this.screenBusy&&!this.displayModeBusy&&!this.superScreenBusy&&!superScreenPending(this.centerView.display)&&!!this.centerView.display?.inventoryReceived;}
  // Reconnect recovery: the host keeps its previous session state but the new
  // CONTROL session starts with no settings, so replay the remembered custom
  // bitrate once, and restore a remembered super-screen DPI if it drifted.
  // Both are idempotent per session.generation.
  private restoreReconnectState():void{
    if(!this.visible||!session.busy||!session.controlOpen){return;}
    const generation=session.generation;
    if(this.replayedSettingsGeneration!==generation&&this.centerView.settingsCount===0){
      const remembered=this.preferences?.loadVideoQuality();
      if(remembered){
        this.replayedSettingsGeneration=generation;
        if(remembered[0]===6&&remembered[1]>0){
          this.qa=6;this.bitrateMbps=remembered[1];
          center.apply({kind:'quality',value:6,customBps:remembered[1]*1000000},'恢复自定义 '+remembered[1]+' Mbps');
        }else if(remembered[0]!==5){
          this.qa=remembered[0];this.bitrateMbps=remembered[1];
          center.apply({kind:'quality',value:remembered[0]},'恢复画质');
        }
      }
    }
    if(this.replayedChromaGeneration!==generation){
      this.replayedChromaGeneration=generation;
      const chroma=this.preferences?this.preferences.loadChroma():1;
      this.chroma=chroma;
      if(chroma===3){center.apply({kind:'chroma',value:3},'恢复 4:4:4 真彩');}
    }
    const display=this.centerView.display;
    if(this.restoredSuperScreenGeneration!==generation&&display?.inventoryReceived&&this.displayModeAvailable()){
      const superScreen=display.screens.find((s:ScreenRow)=>s.screenType===2);
      const savedDpi=this.preferences?this.preferences.loadSuperScreenDpi():0;
      const currentDpi=superScreen?.dpiScale?.currentDpi??0;
      if(superScreen&&savedDpi>0&&savedDpi!==currentDpi){
        this.restoredSuperScreenGeneration=generation;
        this.applyDisplayMode({screenId:superScreen.id,dpiScale:savedDpi});
      }
    }
  }
  private async applyDisplayMode(request:DisplayModeRequestPayload):Promise<void>{
    if(this.displayModeBusy||!this.displayModeAvailable()){return;}
    const generation=session.generation;
    this.displayModeBusy=true;
    try{
      const ok=await this.advanced.setDisplayMode(request);
      this.displayModeStatus=this.advanced.view.displayModeText;
      if(ok){
        if(typeof request.dpiScale==='number'&&this.preferences){
          const target=this.centerView.display?.screens.find((s:ScreenRow)=>s.id===request.screenId);
          // Inventory updates can briefly omit screenType while the super
          // screen is being created. The active selected screen is still the
          // authoritative target during that transition.
          const superScreenTarget=target&&(target.screenType===2||
            (this.centerView.display?.superScreenActive===true&&this.centerView.display?.selectedScreen===target.id));
          if(superScreenTarget){this.preferences.saveSuperScreenDpi(request.dpiScale);}
        }
        const refreshNow=():void=>{
          if(!this.visible||session.generation!==generation){return;}
          this.advanced.refresh().then(()=>{
            const r=this.advanced.view.controls;
            if(r&&this.visible&&session.generation===generation){const value=snapshotView(this.centerView);value.display=r;this.centerView=value;}
          }).catch(()=>{});
        };
        await this.advanced.refresh();
        const next=this.advanced.view.controls;
        if(next&&this.visible&&session.generation===generation){const value=snapshotView(this.centerView);value.display=next;this.centerView=value;}
        setTimeout(refreshNow,450);
        setTimeout(refreshNow,1200);
        setTimeout(refreshNow,2600);
      }
    }finally{this.displayModeBusy=false;}
  }
  private screenTargetSize(screen:ScreenRow):ScreenSize {
    const current=screen.currentResolution;
    if(current&&current.width>0&&current.height>0){return {width:Math.round(current.width),height:Math.round(current.height)};}
    return {width:Math.max(1,Math.round(screen.native.width)),height:Math.max(1,Math.round(screen.native.height))};
  }
  private chooseResolutionMode(screen:ScreenRow,option:DisplayModeOption):void{
    if(!this.displayModeAvailable()){return;}
    if(option.resolutionType===2){
      const evaluation=evaluateFollowLocalDisplay(screen,this.localViewportSize());
      if(!evaluation.supported){
        this.displayModeStatus=evaluation.message||'当前物理屏不支持此分辨率，建议使用「超级屏」（将在后续阶段接入）。';
        this.showDialog({title:'当前物理屏不支持该分辨率',message:this.desktopName+'\n'+this.displayModeStatus,buttons:[{tone:'primary',value:'知道了',action:()=>{}}]});
        return;
      }
      this.applyDisplayMode({screenId:screen.id,resolutionType:2,width:evaluation.width,height:evaluation.height});
      return;
    }
    if(option.resolutionType===3){
      const size=this.screenTargetSize(screen);
      this.applyDisplayMode({screenId:screen.id,resolutionType:3,width:size.width,height:size.height});
      return;
    }
    const width=option.width||0;
    const height=option.height||0;
    this.showDialog({title:'切换电脑屏幕分辨率？',message:this.desktopName+'\n将把电脑物理屏幕切换到 '+width+' × '+height+'。这会真实改变电脑屏幕；切回原分辨率后 Windows 缩放（DPI）可能不会自动恢复，请切换后检查缩放或查看最新刷新值。',buttons:[{tone:'cancel',value:'取消',action:()=>{}},{tone:'primary',value:'确认切换',action:()=>{this.applyDisplayMode({screenId:screen.id,resolutionType:4,width:width,height:height});}}]});
  }
  private chooseDpi(screen:ScreenRow,option:DpiOption):void{
    if(!this.displayModeAvailable()){return;}
    this.applyDisplayMode({screenId:screen.id,dpiScale:option.value});
  }
  private superScreenBlockedReason():string {
    const display=this.centerView.display;
    if(!this.controlEnabled){return '当前为观看模式，无法切换超级屏。';}
    if(this.exitPending||this.exitConfirming){return '正在退出会话，暂不可用。';}
    if(session.multiMode){return '独立窗口模式暂不支持超级屏。';}
    if(this.screenBusy){return '正在切换显示器，请稍候再操作超级屏。';}
    if(this.displayModeBusy){return '正在应用显示设置，请稍候再操作超级屏。';}
    if(this.superScreenBusy){return '正在切换超级屏，请稍候。';}
    if(!display?.inventoryReceived){return '电脑未报告可用显示器能力，无法使用超级屏。';}
    if(!display?.switchCommandSupported){return '当前连接暂不支持切换显示器，超级屏不可用。';}
    if(display?.displayPending){return '正在切换显示器，请稍候再操作超级屏。';}
    if(superScreenPending(display)){return superScreenStatus(display);}
    return '';
  }
  private superScreenAvailable():boolean {
    return this.superScreenBlockedReason().length===0;
  }
  private syncAdvancedDisplay():void {
    const next=this.advanced.view.controls;
    if(next&&this.visible){
      const value=snapshotView(this.centerView);value.display=next;this.centerView=value;
      if(!this.superScreenBusy&&next.superScreen&&next.superScreen.state!=='pending'){
        this.superScreenText='';
      }
    }
  }
  private async applySuperScreen(enter:boolean):Promise<void>{
    if(this.superScreenBusy||!this.superScreenAvailable()){return;}
    const generation=session.generation;
    this.superScreenBusy=true;
    this.superScreenText=enter?'正在发送进入超级屏请求…':'正在发送退出超级屏请求…';
    try{
      const preferredDpi=enter&&this.preferences?this.preferences.loadSuperScreenDpi():0;
      const next=await this.advanced.setSuperScreen(enter,preferredDpi>0?preferredDpi:undefined);
      if(!this.visible||session.generation!==generation){return;}
      if(next){const value=snapshotView(this.centerView);value.display=next;this.centerView=value;}
      this.superScreenText=this.advanced.view.superScreenText||superScreenStatus(this.centerView.display);
      const diag=this.advanced.view.controls?.superScreen;
      console.info('[super_screen] enter='+enter+' error='+(diag&&diag.error?diag.error:'')+' errorCode='+(diag&&typeof diag.errorCode==='number'?diag.errorCode:'')+' state='+(diag&&diag.state?diag.state:'')+' active='+superScreenActive(this.centerView.display));
      if(next&&!next.error){
        await this.advanced.refresh();this.syncAdvancedDisplay();
        this.superScreenText=this.advanced.view.superScreenText||this.superScreenText;
        setTimeout(()=>{if(this.visible&&session.generation===generation){this.advanced.refresh().then(()=>{this.syncAdvancedDisplay();this.superScreenText=this.advanced.view.superScreenText||this.superScreenText;}).catch(()=>{});}},900);
        setTimeout(()=>{if(this.visible&&session.generation===generation){this.advanced.refresh().then(()=>{this.syncAdvancedDisplay();this.superScreenText=this.advanced.view.superScreenText||this.superScreenText;}).catch(()=>{});}},2600);
      }
    }finally{
      this.superScreenBusy=false;
    }
  }
  private confirmSuperScreen(enter:boolean):void{
    const reason=this.superScreenBlockedReason();
    if(reason.length>0){
      this.superScreenText=reason;
      console.info('[super_screen] blocked enter='+enter+' reason='+reason);
      return;
    }
    const key=session.selected;const generation=session.generation;
    const title=enter?'确定要使用「超级屏」吗？':'确定要退出「超级屏」吗？';
    const message=enter?
      '畅享高分辨率、高帧率，所有内容将适配显示至「超级屏」，同时关闭被控端显示屏。'
      :this.desktopName+'\n将关闭「超级屏」并恢复被控端原有显示屏，画面可能短暂中断。请勿在切换中重复操作。';
    this.showDialog({title:title,message:message,
      buttons:[{tone:'primary',value:'确定',action:()=>{
        if(this.superScreenAvailable()&&session.selected===key&&session.generation===generation){this.applySuperScreen(enter);}
      }},
      {tone:'cancel',value:'取消',action:()=>{}}]});
  }
  private stepScreen(step:number):void {    if(this.exitPending||this.exitConfirming||this.screenBusy||!this.monitorSelectionAvailable()){return;}
    const id=adjacentScreen(this.centerView.display,step);
    if(id===undefined){return;}
    this.switchScreen(id);
  }
  private openScreenWindow(id:number):void {if(!session.multiMode){return;}const context=this.getUIContext().getHostContext() as common.UIAbilityContext;detached.open(context,id).then((ok:boolean)=>{if(!ok){this.getUIContext().getPromptAction().showToast({message:'无法打开显示器窗口',duration:2000});}}).catch((error:Error)=>{this.getUIContext().getPromptAction().showToast({message:error.message||'无法打开显示器窗口',duration:2000});});}
  private dragScreenEnd(id:number,event:GestureEvent):void {const finger=event.fingerList?.[0];if(!finger||Math.abs(event.offsetX)+Math.abs(event.offsetY)<24){return;}if(Math.abs(event.offsetY)>=56||!windowPolicy.containsDisplayPoint(finger.displayX,finger.displayY)){this.openScreenWindow(id);}}
  private async switchScreen(id:number):Promise<void> {
    if(!this.monitorSelectionAvailable()||!this.centerView.display?.screens.some((s:ScreenRow)=>s.id===id)){return;}
    this.safeReset();
    this.remoteCursorImageFailed='';
    this.refreshMobileCursor();
    this.monitorRequestError='';
    this.screenBusy=true;
    try{
      if(session.multiMode){if(detached.hasScreen(id)){await detached.showScreen(id);return;}if(!await session.switchMultiPrimary(id)&&this.visible){this.getUIContext().getPromptAction().showToast({message:'显示器切换未完成，请重试',duration:2500});}return;}
      const generation=session.generation;
      const next=await this.advanced.switchScreen(id);
      if(!this.visible||session.generation!==generation){return;}
      if(next){
        const value=snapshotView(this.centerView);
        value.display=next;
        value.displayText=displayStatus(next);
        this.centerView=value;
      }else{
        this.monitorRequestError=this.advanced.view.screenText;
      }
    }finally{this.screenBusy=false;}
  }
  @State private retrying:boolean=false;
  private retryRevision:number=0;private lastDesktopMulti:boolean=false;
  private initialTool:string='';
  private lockToken:string='';
  private lockGeneration:number=-1;
  private directLockStarted:boolean=false;
  @State private directLockFlow:boolean=false;
  @State private ownedDesktop:boolean=false;
  private async applyDirectLock():Promise<void>{
    if(!this.lockToken||this.directLockStarted||!this.visible||this.exitPending||!session.controlOpen||!session.controlEcho){return;}
    if(!deviceLockRequest.consume(this.lockToken,session.selected,this.lockGeneration)){this.lockToken='';return;}
    this.directLockStarted=true;const key=session.selected;const generation=this.lockGeneration;
    const raw=await session.setting({kind:'lock_now',confirmed:true});
    if(this.visible&&!this.exitPending&&generation===session.generation&&session.selected===key){deviceLockRequest.finish(key,'立即锁屏：'+systemActionResult(raw));this.lockToken='';this.leave();}
  }
  private launchingApp:boolean=false;
  private async launchPinned(id:string):Promise<void> {
    if(this.launchingApp||session.watch||!this.visible||!session.controlOpen){return;}
    if(this.toolsOpen){this.clearActionOverlays();}
    const epoch=session.generation;const device=session.selected;
    const valid=():boolean=>this.visible&&!this.exitPending&&session.busy&&!session.isClosing&&session.windowFocused&&!session.watch&&session.generation===epoch&&session.selected===device;
    this.launchingApp=true;
    try{const message=await launchSelectedApp(id,valid);if(valid()){this.getUIContext().getPromptAction().showToast({message:message});}}
    finally{this.launchingApp=false;}
  }
  private applyInitialTool():void {
    if(!this.initialTool||!this.controlEnabled||!this.visible||this.exitPending){return;}
    const tool=this.initialTool;
    this.initialTool='';
    if(/^app-[a-f0-9]{64}$/.test(tool)){
      this.launchPinned(tool.slice(4));
      return;
    }
    switch(tool){
      case 'reboot': this.requestSystemAction('reboot');break;
      case 'shutdown': this.requestSystemAction('shutdown');break;
      case 'watch': center.apply({kind:'watch',enabled:true},'仅观看'); break;
      case 'files': this.openAdvanced(3); break;
      case 'clipboard': this.openAdvanced(2); break;
      case 'keyboard': this.openKeyboard(); break;
      case 'display': this.operationsInitial='display'; this.toggleTools(true); break;
      case 'operations': this.toggleTools(true); break;
      case 'power': this.operationsInitial='power';this.toggleTools(true);break;
      case 'terminal': this.openTerminal();break;
    }
  }
  private routeDeviceKey():string {
    try{
      const route=this.getUIContext().getRouter().getParams() as RemoteRoute;
      return route?.deviceKey||'';
    }catch(_){return '';}
  }
  private requestTakeoverFromBusy():void {
    if(!this.ownedDesktop||!this.joinBusy||this.retrying||this.exitPending||detached.hasPane()){return;}
    showUiThemeDialog(this.getUIContext(),{
      title:'接管此设备？',
      message:this.desktopName+'\n该设备当前正在被其他设备远程控制。接管将断开对方的远程连接并立即接入。',
      buttons:[{tone:'cancel',value:'取消',action:()=>{}},
      {tone:'danger',value:'接管设备',action:()=>{this.retryDesktop(false,false,false,undefined,true);}}]
    });
  }
  private async beginOnSurface():Promise<void>{
    if(this.joining||this.retrying||!this.visible||this.exitPending||!this.surfaceId||!session.appForeground){return;}
    this.joining=true;
    session.markTiming('surface');
    await windowPolicy.applyRemote(true);
    if(!this.visible||this.exitPending||!this.surfaceId||!session.appForeground){this.joining=false;return;}
    const route=this.getUIContext().getRouter().getParams() as RemoteRoute;
    if(!route||route.deviceKey!==session.selected||!route.confirmed){this.signalText='设备选择已改变，请返回重新确认';return;}
    if(session.busy||session.isClosing){return;}
    this.initialTool=route.initialTool||'';this.lockToken=this.initialTool==='lock_now'?(route.lockToken||''):'';this.directLockFlow=this.initialTool==='lock_now';
    this.ownedDesktop=!this.directLockFlow&&/^[a-f0-9]{64}$/.test(route.deviceKey);
    if (!pcHost.supported && this.ownedDesktop) { session.setMobileDesktopRoute(route.deviceKey); }
    // Gate keyboard and pointer dispatch before the first frame can enable input.
    const startWatching=this.initialTool==='watch'||this.initialTool==='lock_now';
    if(startWatching){session.watch=true;}
    session.setVideoCodecPreference(this.codecPreference);
    this.lastDesktopMulti=false;
    session.enableMultiVideo(this.lastDesktopMulti);
    const takeForce=route.forceJoin===true&&!this.pendingForceJoinConsumed&&this.ownedDesktop;
    if(takeForce){this.pendingForceJoinConsumed=true;}
    session.markTiming('joinStart');
    const joining=session.joinConfirmed(route.deviceKey,false,takeForce);
    if(this.lockToken){this.lockGeneration=session.generation;if(!deviceLockRequest.bind(this.lockToken,route.deviceKey,this.lockGeneration)){this.lockToken='';}}
    const generation=session.generation;
    await joining;
    if(!this.exitPending&&session.generation===generation&&startWatching&&!session.busy){session.watch=false;}
  }
  private maybeResumeMobileDesktop(): boolean {
    if (pcHost.supported || !this.visible || !this.surfaceId || this.exitPending || this.exitConfirming ||
        this.retrying || !session.appForeground || session.busy || session.isClosing || detached.hasPane()) { return false; }
    const route = this.getUIContext().getRouter().getParams() as RemoteRoute;
    if (!route?.confirmed || route.initialTool === 'lock_now') { return false; }
    const intent = session.takeMobileDesktopReturn(route.deviceKey);
    if (!intent) { return false; }
    this.retryDesktop(false, false, false, intent);
    return true;
  }

  private async retryDesktop(forceSingle:boolean,forceH264:boolean=false,forceMulti:boolean=false,
    recovery?: MobileDesktopReturn,forceJoin:boolean=false):Promise<void>{
    const route=this.getUIContext().getRouter().getParams() as RemoteRoute;
    if(this.retrying||!this.visible||!this.surfaceId||this.exitPending||this.exitConfirming||!route?.confirmed||
      !/^[a-f0-9]{64}$/.test(route.deviceKey)||route.initialTool==='lock_now'||detached.hasPane()||!session.appForeground){return;}
    if(forceH264&&!offerAvcRetry(session.selectedVideoCodec,this.failureText)){return;}
    const account=client.view.wallpaperAccountKey;
    if(!account||!client.view.loggedIn){return;}
    const revision=++this.retryRevision,key=route.deviceKey,name=this.desktopName;
    const retryMulti=forceMulti||(!forceSingle&&this.lastDesktopMulti);
    const watch=recovery ? recovery.watch : (session.watch||route.initialTool==='watch');
    const current=():boolean=>{
      if(revision!==this.retryRevision||!this.visible||!this.surfaceId||this.exitPending||this.exitConfirming||
        detached.hasPane()||!session.appForeground||!client.view.loggedIn||client.view.wallpaperAccountKey!==account||
        (recovery&&!session.mobileDesktopReturnCurrent(recovery))){return false;}
      const params=this.getUIContext().getRouter().getParams() as RemoteRoute;
      return !!params?.confirmed&&params.deviceKey===key;
    };
    this.retrying=true;
    this.safeReset();
    try{
      if(forceH264){this.codecPreference=1;await this.preferences?.saveVideoCodec(1);}
      if(!current()){return;}
      if(recovery){
        await recovery.authReady;
      }else{
        await session.cancel('desktop_reconnect');
      }
      if(!current()){return;}
      const run=session.generation;
      const canSelect=():boolean=>current()&&run===session.generation;
      if(!await client.refreshDevices()||!canSelect()||!await session.select(key,name,canSelect)){
        if(canSelect()){this.failureText='device_unavailable';this.signalText='当前无法连接这台设备，请重试。';}
        return;
      }
      if(!canSelect()||session.selected!==key){return;}
      session.watch=watch;
      if(recovery||watch){this.initialTool=watch?'watch':'';}
      const allowForce=forceJoin===true&&!forceH264&&!recovery&&this.ownedDesktop;
      session.setVideoCodecPreference(this.codecPreference);this.lastDesktopMulti=retryMulti;session.enableMultiVideo(retryMulti);await session.joinConfirmed(key,false,allowForce);
    }catch(_){
      if(current()){this.signalText='无法重新连接，请重试。';}
    }finally{
      if(recovery){session.finishMobileDesktopReturn(recovery);}
      if(revision===this.retryRevision){this.retrying=false;this.maybeResumeMobileDesktop();}
    }
  }
  private retrySingleWindow():Promise<void>{return this.retryDesktop(true);}
  private retrySeparateWindows():Promise<void>{return this.retryDesktop(false,false,true);}
  private switchingDisplay():boolean {
    const display=this.centerView.display;
    return pcHost.supported&&session.hasEstablishedVideo&&!this.hasFrame&&!this.failureText&&!this.directLockFlow&&
      !display?.displayError&&(this.screenBusy||display?.displayPending===true||!!display?.changeKind)&&
      !(session.primaryScreenId<0&&detached.hasPane()&&!this.screenBusy);
  }
  private cancelExit():void {this.exitConfirming=false;this.syncInputGate();}
  private requestExit():void {
    if(this.exitPending||this.exitConfirming){return;}
    this.leave();
  }
  private leave():void{
    if(this.exitPending||!this.visible){return;}
    this.exitPending=true;this.visible=false;this.exitConfirming=false;this.controlEnabled=false;
    this.retryRevision++;this.retrying=false;this.canvasFocusEpoch++;
    this.toolsOpen=false;this.centerOpen=false;this.monitorsOpen=false;this.advancedOpen=false;this.keyboard=false;
    this.fileBrowsing=false;this.childParent='';this.clearToolsTimer();this.clearProxyPaste();
    this.closeTerminal(true);this.stopGamepad();this.clearLocal();
    this.syncAutoClipboard();this.syncMicrophone();
    if(pcHost.supported){pcKeyboardWindows.close();}
    this.releasePageBindings();
    if(this.surfaceId){session.clearPrimarySurface(this.surfaceId);this.surfaceId='';}
    // cancel seals input/renderers synchronously and owns all asynchronous work.
    // Neither completion nor a delayed lifecycle notification navigates again.
    session.cancel('user_disconnect').catch(()=>{});
    if(session.multiMode&&detached.hasPane()){detached.disconnected();}
    windowPolicy.applyRemote(false);
    this.getUIContext().getRouter().back();
  }
  private restoreViewModes():void {
    if(this.quickZoomActive){this.zoom=this.quickZoomBase;this.quickZoomActive=false;}
    this.rightMouseMode=false;
  }
  private clearLocal(reason:TrackpadEnd=TrackpadEnd.Reset,preserveViewModes:boolean=false):void {
    if(this.resetting){return;}
    this.resetting=true;
    try{
      this.trackpad.cancel(reason);
      this.camera.reset();this.cameraContact=-1;this.cameraTouches.clear();
      this.virtualRuntime.resetLocal();if(!preserveViewModes){this.restoreViewModes();}this.pressedTouchButtons.clear();this.virtualLocked=[];this.virtualMacroStatus='';this.virtualFolder='';this.roundSelected='';
      this.virtualMouseControls.resetLocal();this.virtualContacts.cancel();
      this.gamepad.reset();
      this.ownedInput.resetLocal();this.motionOwner.reset();this.dragResidualX=0;this.dragResidualY=0;
      this.tablet.cancel();this.tabletSuppressed=false;this.mobile.cancel();
      this.imeReset++;this.composing=false;this.hardware.resetLocal();this.pointer.resetLocal();
      this.ctrl=false;this.alt=false;this.shift=false;this.win=false;
    }finally{this.resetting=false;}
  }
  private safeReset(reason:TrackpadEnd=TrackpadEnd.Reset,preserveViewModes:boolean=false):void {if(this.resetting){return;}this.clearLocal(reason,preserveViewModes);if(!this.exitPending){session.releaseInputs();}}
  private geometryKey:string='';
  private geometry():void {const key=`${this.stageW}/${this.stageH}/${this.frameWidth}/${this.frameHeight}`;if(key===this.geometryKey){return;}this.safeReset(TrackpadEnd.Reset,true);this.geometryKey=key;this.camera.setFrame(this.frameWidth,this.frameHeight);this.touch.setGeometry({viewportW:this.stageW,viewportH:this.stageH,frameW:this.frameWidth,frameH:this.frameHeight});this.syncVirtualGate();}
  private fitWidth():number {return Math.min(this.stageW,this.stageH*this.frameWidth/this.frameHeight);}
  private fitHeight():number {return this.fitWidth()*this.frameHeight/this.frameWidth;}
  private trackpadObservation(observation:TrackpadObservation):void {
    logTrackpadObservation(observation);
    const shortcut=windowsTrackpadShortcut(observation);
    if(!shortcut||this.mode!==TouchMode.Trackpad||!session.windowsTarget||!this.pointerControlsVisible()||
      !this.virtualContacts.ready()){return;}
    const queued=this.mobile.combo(shortcut.modifiers,shortcut.key);
    logTrackpadShortcut(observation,queued);
  }
  private gameClickForbidden():boolean {return this.cameraMode&&this.virtualPlan?.camera?.gameTouchForbidden===true&&!this.virtualKeysHidden;}
  private mappedMouseButton(button:string):number {if(!this.rightMouseMode){return button==='left'?1:2;}return button==='left'?2:1;}
  private touchAction(a:TouchAction):void {
    if(a.kind===TouchActionKind.MoveAbsolute){if(this.motionOwner.permits('mobile')){this.mobile.absolute(a.x,a.y);}}
    else if(a.kind===TouchActionKind.MoveRelative){
      if(this.motionOwner.permits('mobile')&&this.virtualMouse.offset(a.dx,a.dy,this.fitWidth()*this.zoom,this.fitHeight()*this.zoom)){
        this.virtualAnchor();
      }
    }
    else if(a.kind===TouchActionKind.Scroll){
      this.mobile.scroll(a.dx,a.dy);
    }
    else if(a.kind===TouchActionKind.Press){
      // Game mode forbids blank clicks only; relative turning keeps working through the camera gesture.
      if(this.gameClickForbidden()){return;}
      if(this.mode===TouchMode.Trackpad){this.virtualAnchor();if(!this.keyboard){this.lastClickY=this.virtualMouse.y;this.lastClickAt=Date.now();}}
      const mapped=this.mappedMouseButton(a.button);
      this.pressedTouchButtons.set(a.button,mapped);
      this.mobile.button(mapped,true);
    }
    else if(a.kind===TouchActionKind.Release){
      const mapped=this.pressedTouchButtons.get(a.button);
      this.pressedTouchButtons.delete(a.button);
      this.mobile.button(mapped!==undefined?mapped:this.mappedMouseButton(a.button),false);
    }
  }
  private cameraTouch(event:TouchEvent,overlayChanged:number[]):boolean {
    const settings=this.virtualPlan?.camera;if(!settings?.enabled||!this.cameraMode||!this.virtualKeysReady()){return false;}
    if(event.type===TouchType.Down){let started=false;for(const point of event.changedTouches){if(overlayChanged.includes(point.id)||this.virtualRuntime.owns(point.id)||this.cameraTouches.size>=16){continue;}if(settings.zone==='right_half'&&point.x<this.stageW/2){continue;}if(!this.virtualRuntime.beginExternal(point.id)){continue;}this.cameraTouches.add(point.id);if(this.cameraContact>=0){continue;}const owner='camera:'+point.id;if(!this.motionOwner.permits(owner)){continue;}if(!this.motionOwner.owns(owner)){if(!this.mobile.flush()||!this.pointer.flush()){continue;}if(!this.motionOwner.acquire(owner)){continue;}}if(this.camera.begin(point.id,point.x,point.y,this.stageW,this.stageH,this.camera.epoch())){this.cameraContact=point.id;started=true;}else{this.motionOwner.release(owner);}}return started||this.cameraContact>=0;}
    if(event.type===TouchType.Move){if(this.cameraContact>=0){const point=event.touches.find((item:TouchObject)=>item.id===this.cameraContact);if(point){this.camera.move(point.id,point.x,point.y,this.camera.epoch());}}return this.cameraTouches.size>0;}
    if(event.type===TouchType.Up){let consumed=false;for(const point of event.changedTouches){if(!this.cameraTouches.has(point.id)){continue;}consumed=true;this.cameraTouches.delete(point.id);this.virtualRuntime.endExternal(point.id);if(point.id===this.cameraContact){this.camera.end(point.id);this.motionOwner.release('camera:'+point.id);this.cameraContact=-1;}}return consumed||this.cameraTouches.size>0;}
    if(event.type===TouchType.Cancel){this.safeReset();return true;}return false;
  }
  private handleTouch(event:TouchEvent):void {
    event.stopPropagation();
    if(event.source===SourceType.Mouse){return;}
    this.touch.presentationOffsetY=this.keyboard?this.videoTransform().y-this.panY:0;
    const useTrackpad=this.mode===TouchMode.Trackpad&&!this.viewOnly;
    const excluded:number[]=[];
    for(const point of event.touches.concat(event.changedTouches)){
      if(this.virtualRuntime.owns(point.id)||this.virtualMouseControls.ownsPanelContact(point.id)||this.cameraTouches.has(point.id)){
        excluded.push(point.id);
      }
    }
    const live=this.liveTouches(event);
    const ids=live.map((point:TouchObject)=>point.id);
    this.virtualRuntime.observeContacts(ids);
    this.reconcileContactIds(ids);
    if(event.type===TouchType.Cancel){
      if(useTrackpad){this.trackpad.cancel(TrackpadEnd.PlatformCancel);}
      this.safeReset();this.tablet.platformCancel();return;
    }
    if(this.cameraTouch(event,excluded)){return;}

    const active=this.canvasPoints(live,excluded);
    const changed=this.canvasPoints(event.changedTouches,excluded);
    const kind=event.type===TouchType.Down?TouchEventKind.Down:
      event.type===TouchType.Up?TouchEventKind.Up:TouchEventKind.Move;
    const enabled=this.virtualContacts.ready()&&!this.inputOverlayOpen()&&(this.viewOnly?this.inputSurfaceAvailable():this.inputAvailable());
    if(enabled&&kind===TouchEventKind.Down&&changed.length){
      if(!this.keyboard&&this.mode===TouchMode.Direct&&active.length===1){
        const point=this.touch.mapPoint(changed[0].x,changed[0].y);
        if(point.inside){this.lastClickY=point.y;this.lastClickAt=Date.now();}
      }
      this.focusCanvas();
      if(this.virtualKeysOn){this.motionOwner.acquire('mobile');}
      if(usesLocalPointer(this.mode)){this.showTouchCursor();}
    }
    if(kind===TouchEventKind.Up&&active.length===0){this.motionOwner.release('mobile');}

    const now=Date.now();
    if(useTrackpad){this.trackpad.handle(kind,active,changed,now,enabled);return;}
    if(!enabled||(kind!==TouchEventKind.Move&&changed.length===0)){return;}
    if(this.mode===TouchMode.Tablet&&!this.viewOnly){this.handleTablet(kind,active,changed);return;}
    if(this.mode===TouchMode.VirtualMouse&&!this.viewOnly){this.handleVirtualCanvas(kind,changed,now);return;}
    this.touch.handle(kind,kind===TouchEventKind.Up?changed:active,active,now);
  }
  private sendTabletEvent(event:TabletEvent|undefined):void {if(!this.exitPending&&event!==undefined&&!session.sendTablet(event)){this.safeReset();}}
  private handleTablet(kind:TouchEventKind,active:TouchPoint[],changed:TouchPoint[]):void {
    if(session.touchSupport!==2){return;}
    if(this.tabletSuppressed){return;}
    if(kind===TouchEventKind.Down){for(const t of changed){const mapped=this.touch.mapPoint(t.x,t.y);if(!mapped.inside){this.safeReset();this.tabletSuppressed=true;return;}this.sendTabletEvent(this.tablet.down({id:t.id,x:mapped.x,y:mapped.y}));}}
    else if(kind===TouchEventKind.Move){const points:TabletPoint[]=[];for(const t of active){const p=this.touch.mapPoint(t.x,t.y);points.push({id:t.id,x:p.x,y:p.y});}this.sendTabletEvent(this.tablet.move(points));}
    else if(kind===TouchEventKind.Up){for(const t of changed){this.sendTabletEvent(this.tablet.up(t.id));}}
  }
  private liveTouches(event:TouchEvent):TouchObject[] {
    return event.touches.filter((point:TouchObject)=>event.type!==TouchType.Up||
      !event.changedTouches.some((lifted:TouchObject)=>lifted.id===point.id));
  }
  private canvasPoints(points:TouchObject[],excluded:number[]):TouchPoint[] {
    return points.filter((point:TouchObject)=>!excluded.includes(point.id))
      .map((point:TouchObject):TouchPoint=>({id:point.id,x:point.x,y:point.y}));
  }
  private reconcileContactIds(ids:number[]):void {
    this.virtualContacts.reconcile(ids);
    this.tablet.reconcileBlocked(ids);
    if(ids.length===0){this.tabletSuppressed=false;}
  }
  private reconcileContacts(event:TouchEvent):void {
    this.reconcileContactIds(this.liveTouches(event).map((point:TouchObject)=>point.id));
  }
  private inputOverlayOpen():boolean {
    return this.toolsOpen||this.advancedOpen||this.centerOpen||this.monitorsOpen||this.terminalOpen;
  }
  private pointerControlsVisible():boolean {return this.inputAvailable()&&!this.inputOverlayOpen();}
  private showTouchCursor():void {
    this.cursorX=this.virtualMouse.x;
    this.cursorY=this.virtualMouse.y;
    this.touchCursorActive=true;
  }
  private virtualAnchor():void {
    this.showTouchCursor();
    this.mobile.absolute(this.virtualMouse.x,this.virtualMouse.y);
  }
  private handleVirtualCanvas(kind:TouchEventKind,changed:TouchPoint[],now:number):void {
    this.virtualMouseControls.canvasTouch(kind,changed,now,
      {width:this.fitWidth()*this.zoom,height:this.fitHeight()*this.zoom,speed:this.speed});
  }
  private mousePanelLayout():VirtualMousePanelLayout {
    return virtualMousePanelLayout(this.stageW,this.stageH,this.mouseSize,this.mousePanelX,this.mousePanelY);
  }
  private moveMousePanel(dx:number,dy:number):void {
    if(!this.toolsOpen||this.mode!==TouchMode.VirtualMouse||!this.inputAvailable()){return;}
    const current=this.mousePanelLayout();
    const next=virtualMousePanelLayout(this.stageW,this.stageH,this.mouseSize,current.preferenceX+dx,current.preferenceY+dy);
    if(next.preferenceX===current.preferenceX&&next.preferenceY===current.preferenceY){return;}
    if(next.preferenceX!==current.preferenceX){this.mousePanelX=next.preferenceX;}
    if(next.preferenceY!==current.preferenceY){this.mousePanelY=next.preferenceY;}
    this.saveInputPreferences();
  }
  private special(key:number,label:string='按键'):void {if(!this.inputAvailable()||this.composing){return;}const accepted=this.mobile.key(key);this.syncModifiers();this.inputHint=accepted?'已排队发送 '+label:'未发送，请检查连接状态。';}
  private shortcut(key:number):void {this.mobile.shortcut(key);this.ctrl=false;this.alt=false;this.shift=false;this.win=false;}
  private keyboardReady(requireFocus:boolean=true):boolean {
    return this.keyboard&&(!requireFocus||this.imeFocused)&&this.inputAvailable()&&session.busy&&session.appForeground&&session.windowFocused&&!session.isClosing&&!session.watch&&!this.toolsOpen&&!this.centerOpen&&!this.advancedOpen&&!this.monitorsOpen&&!this.terminalOpen;
  }
  private commitIme(text:string,requireFocus:boolean=true):boolean {
    if(!this.keyboardReady(requireFocus)){return false;}
    const accepted=this.mobile.commitText(text);this.syncModifiers();
    this.inputHint=accepted?'文字已排队发送，请以电脑画面为准。':'文字未发送且不会重放；组合键仅接受单字母或数字。';return accepted;
  }
  private imeKey(key:number,count:number):boolean {
    if(!this.keyboardReady()){return false;}
    const accepted=count===1?this.mobile.key(key):this.mobile.repeatKey(key,count);this.syncModifiers();return accepted;
  }
  private openCenter(value:boolean):void {if(value){this.childParent=this.toolsOpen?this.operationsPage:'';}this.safeReset();this.toolsOpen=false;this.centerOpen=value;if(!value){this.restoreTools();}this.syncInputGate();this.armToolsTimer();}
  private quality(value:number,label:string):void {
    this.qa=value;this.bitrateMbps=value===2?2:value===3?8:value===4?20:0;this.preferences?.saveVideoQuality(this.qa,this.bitrateMbps);
    center.apply({kind:'quality',value:value},label);
  }
  private customBitrate(mbps:number):void {
    if(!this.controlEnabled||session.multiMode||!Number.isInteger(mbps)||mbps<1||mbps>500){return;}
    this.qa=6;this.bitrateMbps=mbps;this.preferences?.saveVideoQuality(6,mbps);
    center.apply({kind:'quality',value:6,customBps:mbps*1000000},'自定义 '+mbps+' Mbps');
  }
  private fps(value:number):void {this.requestedFps=value;center.apply({kind:'fps',value:value},value+' 帧/秒');}
  private setChroma(value:number):void {
    if(!this.controlEnabled||session.multiMode){return;}
    const next=value===3?3:1;this.chroma=next;this.preferences?.saveChroma(next);
    center.apply({kind:'chroma',value:next},next===3?'4:4:4 真彩':'4:2:0 默认');
  }
  private async resolution(value:string):Promise<void> {
    this.requestedResolution=value;
    const screen=activeScreen(this.centerView.display);
    const source=screen?.initial||screen?.currentResolution||{width:this.frameWidth,height:this.frameHeight};
    if(value==='remote'){if(this.qa!==6){this.qa=4;this.bitrateMbps=20;}await center.apply({kind:'resolution',value:'remote'},'传输原始尺寸 · '+source.width+'×'+source.height);return;}
    const size=resolutionSize(source,{width:vp2px(this.viewportW),height:vp2px(this.viewportH)},value);
    center.apply({kind:'resolution',value:value,width:size.width,height:size.height},(value==='fit'?'适应窗口':value)+' · '+size.width+'×'+size.height);
  }
  private autoLockStatus():string{return this.centerView.autoLockKnown?'电脑报告：'+(this.centerView.remoteAutoLock?'开启':'关闭'):this.centerView.autoLockSupported?'电脑状态未知；发送后等待回报':'尚未收到电脑的设置能力';}
  private autoLockNext():boolean{return this.centerView.autoLockKnown?!this.centerView.remoteAutoLock:!this.requestedLock;}
  private secureStateText():string{return this.centerView.remoteLockKnown?'电脑当前：'+(this.centerView.remoteLocked?'已锁定':'未锁定'):'电脑锁定状态未知';}
  private unlockHint():string {
    if(this.centerView.remoteLockKnown&&!this.centerView.remoteLocked){return '电脑报告：已解锁 · '+this.unlockText;}
    return this.unlockText;
  }
  private async refreshWindowsUnlock():Promise<void>{
    if(!this.visible||!session.windowsUnlockAllowed()||this.unlockBusy){return;}
    const generation=session.generation;
    if(this.unlockStatusEpoch!==generation){this.unlockAvailable=false;this.unlockEnrolled=false;this.unlockEnabled=false;this.unlockReenrollmentRequired=false;this.unlockToggleFailure='';this.unlockText='正在读取这台电脑的自动解锁设置';this.unlockStatusAt=0;this.unlockStatusEpoch=generation;}
    if(Date.now()-this.unlockStatusAt<2000){return;}this.unlockStatusAt=Date.now();
    await this.windowsUnlockAction('status','');
    if(this.visible&&generation===session.generation&&session.windowsUnlockAllowed()&&this.unlockAvailable&&!this.unlockReenrollmentRequired&&this.unlockEnabled&&this.unlockEnrolled&&this.centerView.remoteLockKnown&&this.centerView.remoteLocked&&this.centerView.unlockCapabilityKnown&&this.centerView.autoUnlockSupported&&this.unlockAutoEpoch!==generation){
      this.unlockAutoEpoch=generation;await this.windowsUnlockAction('use','');
    }
  }
  private async windowsUnlockAction(action:string,password:string):Promise<void>{
    if(!this.visible||this.exitPending||this.exitConfirming||this.unlockBusy||!session.windowsUnlockAllowed()){password='';return;}
    const generation=session.generation;const key=session.selected;this.unlockBusy=true;this.unlockTogglePending=action==='enable'||action==='disable';if(this.unlockTogglePending){this.unlockToggleFailure='';this.unlockText='正在更新自动解锁设置…';}
    try{
      const reply:WindowsUnlockReply=await session.windowsUnlock(action,password);password='';
      if(!this.visible||generation!==session.generation||key!==session.selected){return;}
      if(reply.error||reply.ok===false||((action==='enable'||action==='disable')&&(reply.ok!==true||reply.enabled!==(action==='enable')))||(action==='enroll'&&(reply.ok!==true||reply.enrolled!==true||reply.enabled!==false))||(action==='delete'&&(reply.ok!==true||reply.enrolled!==false||reply.enabled!==false))||(action==='status'&&typeof reply.available!=='boolean')){if(action==='enable'||action==='disable'){this.unlockToggleFailure=action;}this.unlockText=action==='use'?'自动解锁未完成，请在电脑本机确认或手动解锁':'操作未完成，请检查授权会话与系统安全存储后重试';return;}
      if(reply.available!==undefined){this.unlockAvailable=reply.available;}
      if(reply.enrolled!==undefined){this.unlockEnrolled=reply.enrolled;}
      if(reply.enabled!==undefined){this.unlockEnabled=reply.enabled;}
      if(reply.available!==undefined){this.unlockReenrollmentRequired=reply.reenrollmentRequired===true;}
      if(action==='use'){this.unlockText=reply.sent?'已发送自动解锁请求，等待电脑报告结果':'自动解锁未发送，请手动解锁';}
      else if(action==='enroll'){this.unlockToggleFailure='';this.unlockText='密码已安全保存；请单独开启这台电脑的自动解锁';}
      else if(action==='delete'){this.unlockToggleFailure='';this.unlockText='已删除这台电脑的密码并关闭自动解锁';}
      else if(action==='disable'){this.unlockToggleFailure='';this.unlockText='这台电脑的自动解锁已关闭';}
      else if(action==='enable'){this.unlockToggleFailure='';this.unlockText='已开启这台电脑的自动解锁';}
      else if(this.unlockReenrollmentRequired){this.unlockText='这台电脑已保存密码，自动解锁设置已'+(this.unlockEnabled?'开启':'关闭')+'。本次连接的设备身份尚未验证，已暂停提交。可关闭本地设置；重新设置密码会绑定本次设备身份。';}
      else if(!this.unlockAvailable){this.unlockText='当前电脑或授权会话尚未提供自动解锁';}
      else if(this.unlockAutoEpoch!==generation){this.unlockText=this.unlockEnabled?'这台电脑的自动解锁已开启':this.unlockEnrolled?'已保存密码，自动解锁未开启':'尚未设置 Windows 账户密码';}
    }catch(_){if(this.visible&&generation===session.generation&&key===session.selected){if(action==='enable'||action==='disable'){this.unlockToggleFailure=action;}this.unlockText='系统安全存储不可用，自动解锁未完成';}}
    finally{password='';this.unlockBusy=false;this.unlockTogglePending=false;}
  }
  private remoteToggle(kind:string,value:boolean):void {
    if(kind==='auto_lock'&&!this.centerView.autoLockSupported){return;}
    const key=session.selected;const generation=session.generation;
    const label=kind==='auto_lock'?'断开后自动锁屏':'被控端静音';
    this.showDialog({title:'确认影响 Windows 状态',message:'目标电脑：'+this.desktopName+'。'+(value?'开启':'关闭')+label+'。'+(kind==='auto_lock'?'开启后正常断开可能锁住这台电脑，请准备在Windows本机解锁。':'开启会改变被控电脑声音输出，关闭将按上游协议恢复声音。')+'仅在你确认后发送；界面不会把发送结果当成远端实际生效。',buttons:[{tone:'cancel',value:'取消',action:()=>{}},{tone:'primary',value:'确认发送',action:()=>{if(!this.securityReady()||this.exitPending||session.selected!==key||session.generation!==generation||!session.windowFocused){return;}if(kind==='auto_lock'){this.requestedLock=value;}else{this.requestedMute=value;}center.apply({kind:kind,enabled:value,confirmed:true},value?'开启':'关闭');}}]});
  }
  @Builder
  resolutionChoice(label:string,value:string,key:string){
    DisplayOption({ controlId: key, label: label, selected: this.requestedResolution === value,
      available: this.controlEnabled && (value !== 'remote' || !!activeScreen(this.centerView.display)?.initial),
      onSelect: () => this.resolution(value) })
  }
  @Builder
  controlPanel(){
    Column({space:10}){
      UiPageHeader({title:'画质与连接',backId:'closeCenter',onBack:()=>this.openCenter(false)})
      Scroll(){Column({space:10}){
        Text(this.centerView.capability).fontSize(UiFont.label).fontColor(UiColor.secondary).width('100%')
        RemoteDisplayControls({ center: true, quality: this.qa, bitrateMbps: this.bitrateMbps,
          fps: this.requestedFps, maxFps: this.centerView.maxFps, available: this.controlEnabled && !session.multiMode,
          onQuality: (value: number, label: string) => this.quality(value, label),
          onFps: (rate: number) => this.fps(rate),
          onCustom: () => { this.childParent = 'bitrate'; this.openCenter(false); } })
        Text(this.centerView.actualVideo).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
        Text(this.centerView.fpsStatus).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
        Text('传输画面尺寸').fontSize(UiFont.item).width('100%')
        Text(this.centerView.displayText).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
        Text('按显示器比例请求传输尺寸，不更改电脑屏幕分辨率；实际画面尺寸以送显结果为准。').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
        Row({ space: 5 }) {
          this.resolutionChoice('传输原始尺寸','remote','resolutionRemote')
          this.resolutionChoice('适应窗口','fit','resolutionFit')
        }.width('100%')
        Row({ space: 5 }) {
          this.resolutionChoice('720p','720p','resolution720')
          this.resolutionChoice('1080p','1080p','resolution1080')
        }.width('100%')
        Row(){Text('观看模式 · '+(this.watching()?'开启':'关闭')).layoutWeight(1);Button(this.watching()||this.viewOnly?'恢复操作':'仅观看',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).id('watchToggle').width(100).padding(4).fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).enabled(this.controlEnabled).onClick(()=>{if(this.watching()||this.viewOnly){this.resumeOperation();}else{this.beginWatch();}})}.width('100%')
        Text(this.centerView.watchStatus).fontSize(UiFont.label).width('100%')
        Row(){Text('断开后自动锁屏 · '+this.autoLockStatus()).layoutWeight(1);Button(this.autoLockNext()?'开启':'关闭',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).id('autoLockToggle').fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).enabled(this.centerView.autoLockSupported).onClick(()=>this.remoteToggle('auto_lock',this.autoLockNext()))}.enabled(this.securityReady())
        Row(){Text('被控端静音（本地选择）').layoutWeight(1);Button(this.requestedMute?'关闭':'开启',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).id('hostMuteToggle').fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).onClick(()=>this.remoteToggle('host_mute',!this.requestedMute))}.enabled(this.controlEnabled)
        Divider()
        Button(this.showConnectionDetails?'收起连接详情':'查看连接详情',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).id('connectionDetails').fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).constraintSize({minHeight:48}).width('100%').onClick(()=>this.showConnectionDetails=!this.showConnectionDetails)
        if(this.showConnectionDetails){
        Text('实际网络与解码状态').fontColor(UiColor.text).fontSize(UiFont.item).fontWeight(FontWeight.Bold).width('100%')
        Text('连接方式：'+this.centerView.connectionMethod).id('detailsConnectionMethod').fontColor(UiColor.text).fontSize(UiFont.captionSm).width('100%')
        Text('传输协议：'+this.centerView.transportProtocol).id('detailsTransportProtocol').fontColor(UiColor.text).fontSize(UiFont.captionSm).width('100%')
        Text(this.centerView.network).fontColor(UiColor.text).id('networkStatus').fontSize(UiFont.captionSm).width('100%')
        Text('请求状态（解码尺寸/FPS的实测变化见上方）').fontColor(UiColor.text).fontSize(UiFont.bodySm).width('100%')
        ForEach(this.centerView.rows,(row:ControlRow)=>{
          Column({space:3}){Text(row.label+' · 本地选择：'+row.local).fontColor(UiColor.text).fontSize(UiFont.caption).fontWeight(FontWeight.Medium).width('100%');Text(row.send+' · '+row.ack).fontColor(UiColor.text).fontSize(UiFont.label).width('100%');Text(row.reported).fontSize(UiFont.label).fontColor(UiColor.secondary).width('100%')}.padding(UiSpace.gapSm).width('100%').backgroundColor(UiColor.neutralSoft).borderRadius(UiSpace.chipRadius)
        },(row:ControlRow)=>row.kind+'|'+row.local+'|'+row.send+'|'+row.ack+'|'+row.reported)
        }
      }.width('100%')}.layoutWeight(pcHost.supported?0:1).width('100%').constraintSize({maxHeight:pcHost.supported?this.pcSheetBodyMaxHeight(16,48,10):undefined}).align(Alignment.Top).scrollBar(BarState.Off)
    }.padding(pcHost.supported?16:20).width('100%').height(pcHost.supported?'auto':'100%').backgroundColor(uiPalette(true).background).foregroundColor(UiColor.text)
  }
  @Builder
  keyboardPanel(){
    RemoteKeyboardDock({composing:this.composing,batchMode:this.batchKeyboard,available:this.inputAvailable()&&(session.windowFocused||pcKeyboardWindows.isOpen())&&session.appForeground,resetToken:this.imeReset,nativeOnly:pcHost.supported,modifiers:this.modifierLabel(),hint:this.inputHint,maxHeight:this.keyboardHeight(),imeVisible:this.imeHeight>0,detachedWindow:false,pcMode:pcHost.supported,initialCollapsed:pcHost.supported&&this.keyboardCollapsed,initialDraft:this.keyboardDraft,
      fullLayout:this.fullKeyboardLayout(),onFullLayout:(full:boolean)=>this.setFullKeyboard(full),
      dockWidth:this.keyboardDockWidth(),draftHistory:this.draftHistory,onClearHistory:()=>{this.draftHistory=[];},
      onModifier:(key:number)=>this.selectModifier(key),onKey:(key:number,label:string)=>this.special(key,label),onCombo:(keys:number[],key:number,label:string)=>this.combo(keys,key,label),
      onClear:()=>this.clearModifiers(),onCommit:(text:string)=>this.commitIme(text),onSendDraft:(text:string)=>{
        if(!pcHost.supported){this.draftHistory=rememberDraft(this.draftHistory,text);}
        return this.commitIme(text,false);
      },onImeKey:(key:number,count:number)=>this.imeKey(key,count),onPhysicalKey:(event:KeyEvent)=>this.physicalKey(event,true),canInput:()=>this.keyboardReady(),inputEpoch:()=>this.imeReset,onReset:()=>this.safeReset(),onClose:()=>this.closeKeyboard(),onFocusChange:(focused:boolean)=>{this.imeFocused=focused;this.hardwareGates();},
      onDraftChange:(text:string)=>{this.keyboardDraft=text;},onCollapsedChange:(collapsed:boolean)=>{this.keyboardCollapsed=collapsed;},
      onDragDelta:(dx:number,dy:number)=>this.moveKeyboardDock(dx,dy),onDragFinish:()=>this.finishKeyboardDrag(),onPopout:()=>this.popoutKeyboard(),
      inputCongested:()=>session.inputQueueBusy,
      loadShortcuts:()=>this.preferences?this.preferences.loadCustomShortcuts():'',saveShortcuts:(json:string)=>{this.preferences?.saveCustomShortcuts(json);}})
  }
  @Builder
  toolsPanel(){
    RemoteOperationsPanel({maxPanelHeight:pcHost.supported?this.presentation().panelHeight:0,orientationChoice:this.orientationChoice,onOrientation:(value:number)=>{this.safeReset();this.orientationChoice=value;windowPolicy.setRemoteOrientation(value);},actualCodec:session.selectedVideoCodec,codecPreference:this.codecPreference,onCodecPreference:(value:number)=>{this.codecPreference=value;this.preferences?.saveVideoCodec(value);},multiMode:session.multiMode,singleModeAvailable:session.multiMode&&!detached.hasPane(),multiModeAvailable:pcHost.supported&&!session.multiMode&&!session.watch&&session.separateWindowsAvailable&&this.hasFrame,onSingleMode:()=>this.retrySingleWindow(),onMultiMode:()=>this.retrySeparateWindows(),securityReady:this.securityReady(),autoLockSupported:this.centerView.autoLockSupported,autoLockText:this.autoLockStatus(),secureStateText:this.secureStateText(),unlockHint:this.unlockHint(),unlockAvailable:this.unlockAvailable,unlockEnrolled:this.unlockEnrolled,unlockReenrollmentRequired:this.unlockReenrollmentRequired,unlockEnabled:this.unlockEnabled,unlockBusy:this.unlockBusy,unlockTogglePending:this.unlockTogglePending,unlockToggleFailure:this.unlockToggleFailure,onUnlock:(action:string,password:string)=>this.windowsUnlockAction(action,password),actualVideo:this.centerView.actualVideo,fpsStatus:this.centerView.fpsStatus,onTerminal:()=>this.requestTerminal(),harmonyDesktop:session.harmonyDesktop,privacySupport:this.centerView.privacySupport,privacyOwned:this.centerView.privacyOwned,privacyCurrent:this.centerView.privacyCurrent,privacyText:this.privacyStatus(),onPrivacy:(mode:number)=>this.requestPrivacy(mode),thumbnailPending:this.thumbnailPending,thumbnailHint:this.thumbnailHint,onThumbnail:()=>this.saveDesktopThumbnail(),systemActionPending:this.systemActionPending,systemActionText:this.systemActionText,onSystemAction:(kind:RemoteSystemAction)=>this.requestSystemAction(kind),route:this.operationsPage,quality:this.qa,bitrateMbps:this.bitrateMbps,onBitrate:(rate:number)=>this.customBitrate(rate),chroma:this.chroma,onChroma:(value:number)=>this.setChroma(value),fps:this.requestedFps,maxFps:this.centerView.maxFps,onQualityChoice:(value:number,label:string)=>this.quality(value,label),onFpsChoice:(value:number)=>this.fps(value),initialPage:this.operationsInitial,display:this.centerView.display,displayModeBusy:this.displayModeBusy,displayModeStatus:this.displayModeStatus,displayModeAvailable:this.displayModeAvailable(),superScreenBusy:this.superScreenBusy,superScreenText:this.superScreenText||this.superScreenBlockedReason(),superScreenAvailable:this.superScreenAvailable(),screenSwitchAvailable:this.monitorSelectionAvailable(),monitorStatus:this.monitorPanelStatus(),localViewport:this.localViewportSize(),onSwitchScreen:(id:number)=>this.switchScreen(id),onChooseResolution:(screen:ScreenRow,option:DisplayModeOption)=>this.chooseResolutionMode(screen,option),onChooseDpi:(screen:ScreenRow,option:DpiOption)=>this.chooseDpi(screen,option),onConfirmSuperScreen:(enter:boolean)=>this.confirmSuperScreen(enter),locked:this.requestedLock,hostMuted:this.requestedMute,network:this.centerView.network,connectionMethod:this.centerView.connectionMethod,transportProtocol:this.centerView.transportProtocol,
      deviceKey:session.selected,portMappingAvailable:pcHost.supported&&session.separateWindowsAvailable,remoteFullscreen:this.remoteFullscreen,onToggleFullscreen:()=>{windowPolicy.toggleRemoteWindowSize();this.dismissRemoteMenu();},onPinned:(id:string)=>this.launchPinned(id),
      railDelay:this.railDelay,onRailDelay:(seconds:number)=>this.changeRailDelay(seconds),
      desktopControls:pcHost.supported,onLock:()=>this.remoteToggle('auto_lock',this.autoLockNext()),onMute:()=>this.remoteToggle('host_mute',!this.requestedMute),onDesktop:()=>this.showDesktop(),onWindows:()=>this.switchWindow(),desktopName:this.desktopName,mode:this.mode,speed:this.speed,externalKeyboard:this.externalKeyboard,
      viewOnly:this.viewOnly,watch:this.watching(),ready:this.controlEnabled&&!this.exitPending&&!this.exitConfirming,inputReady:this.inputAvailable(),landscape:this.viewportW>this.viewportH,statusText:this.inputFeedback().title,statusTone:this.inputFeedback().tone,
      preferenceHint:this.preferenceHint,compact:this.viewportH<480,
      touchSupport:this.touchSupport,mouseSize:this.mouseSize,mouseOpacity:this.mouseOpacity,onMouseAppearance:(size:number,opacity:number,commit:boolean)=>{this.mouseSize=size;this.mouseOpacity=opacity;this.refreshMobileCursor();if(commit){this.saveInputPreferences();}},
      onMousePosition:(dx:number,dy:number)=>this.moveMousePanel(dx,dy),
      onMode:(mode:TouchMode)=>this.chooseInputMode(mode),onSpeed:(value:number,commit:boolean)=>this.changePointerSpeed(value,commit),
      gamepadEnabled:this.gamepadEnabled,onGamepad:()=>this.toggleGamepad(),
      micActive:this.micActive,micText:this.micText,onMicrophone:()=>this.toggleMicrophone(),
      onExternalKeyboard:()=>this.toggleExternalKeyboard(),onViewport:()=>this.toggleViewport(),onResetView:()=>{this.safeReset();this.touch.resetView();},
      onWatch:()=>this.beginWatch(),onResume:()=>this.resumeOperation(),
      onKeyboard:(entry: 'batch' | 'virtual') => this.openKeyboard(entry),virtualKeysOn:this.virtualKeysOn,onVirtualKeys:()=>this.toggleVirtualKeys(),onVirtualManage:()=>this.manageVirtualKeys(),onVirtualEdit:()=>this.manageVirtualKeys(true),virtualPlanName:this.displayedVirtualPlan()?.name||'方案未就绪',virtualPlanUsable:!!this.displayedVirtualPlan()?.canActivate,cameraAvailable:!!this.displayedVirtualPlan()?.camera?.enabled,cameraActive:this.cameraMode,onCameraMode:()=>this.toggleCameraMode(),onQuality:()=>this.openCenter(true),onSound:()=>this.openAdvanced(1),
      onClipboard:()=>this.openAdvanced(2),onFiles:()=>this.openAdvanced(3),onRelease:()=>{this.safeReset();this.getUIContext().getPromptAction().showToast({message:'已请求释放全部输入',duration:1500});},
      onClose:()=>this.toggleTools(false),onDisconnect:()=>this.requestExit()})
  }
  private pcTabMaxWidth():number{const count=(this.centerView.display?.screens||[]).length;const tabs=this.pcTitleLayout().tabsWidth;return Math.max(72,Math.floor((tabs-Math.max(0,count-1)*4)/Math.max(1,count)));}
  @Builder
  pcHeader(){
    Row({space:4}){
      if(!this.pcTitleLayout().compact){Image($r('app.media.ui_computer')).width(20).height(20).accessibilityLevel('no')}
      if(this.pcTitleLayout().showName){Text(this.desktopName).fontSize(UiFont.bodySm).fontColor(UiColor.text).maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis}).constraintSize({maxWidth:120})}
      if(this.pcTitleLayout().tabsWidth>=48){Scroll(){Row({space:4}){
        if(!this.centerView.display?.inventoryReceived){Text('等待显示器信息').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).padding(UiSpace.gapSm)}
        ForEach(this.centerView.display?.screens||[],(screen:ScreenRow)=>{
          Button({type:ButtonType.Normal}){
            Text('显示器 '+((this.centerView.display?.screens||[]).findIndex((item:ScreenRow)=>item.id===screen.id)+1)+(screen.name?' · '+screen.name:'')).fontSize(UiFont.caption).fontColor(UiColor.text).maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis})
          }.borderRadius(UiSpace.controlRadius).id('pcScreenTab'+screen.id).height(40).padding({left:UiSpace.gap,right:UiSpace.gap})
            .backgroundColor(this.centerView.display?.selectedScreen===screen.id?UiColor.primarySoft:UiColor.neutralSoft)
            .constraintSize({maxWidth:this.pcTabMaxWidth()})
            .accessibilitySelected(this.centerView.display?.selectedScreen===screen.id)
            .enabled((this.controlEnabled||(session.multiMode&&session.controlOpen&&session.hasEstablishedVideo))&&!this.screenBusy&&!this.centerView.display?.displayPending&&!!this.centerView.display?.switchCommandSupported)
            .onClick(()=>this.switchScreen(screen.id)).gesture(PanGesture({distance:16}).onActionEnd((event:GestureEvent)=>this.dragScreenEnd(screen.id,event)))
        },(screen:ScreenRow)=>screen.id.toString()+'|'+screen.name+'|'+screen.native.width+'x'+screen.native.height+'|'+(this.centerView.display?.selectedScreen===screen.id)+'|'+this.screenBusy)
      }}.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).constraintSize({maxWidth:this.pcTitleLayout().tabsWidth})}else{Button('屏',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).id('pcScreensOverflow').accessibilityText('选择显示器').width(32).height(40).padding(0).fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).onClick(()=>this.openOperationsDisplay())}
      Blank().id('pcWindowDrag').width(this.pcTitleLayout().dragWidth).height(48).layoutWeight(1).onTouch((event:TouchEvent)=>{if(this.mergedPcTitle&&event.type===TouchType.Down){event.stopPropagation();windowPolicy.moveRemoteWindow();}}).gesture(TapGesture({count:2}).onAction(()=>{if(this.mergedPcTitle){windowPolicy.toggleRemoteWindowSize();}}))
      Button(this.pcTitleLayout().compact?(this.remoteFullscreen?'还':'全'):(this.remoteFullscreen?'还原':'全屏'),{type:ButtonType.Normal}).fontColor(UiColor.text).borderRadius(UiSpace.controlRadius).id('pcFullscreen').accessibilityText(this.remoteFullscreen?'退出全屏':'全屏（隐藏任务栏）').width(this.pcFullscreenWidth()).height(40).fontSize(UiFont.caption).padding(0).backgroundColor(UiColor.neutralSoft).onClick(()=>windowPolicy.toggleRemoteWindowSize())
      Button(this.pcTitleLayout().compact?'控':'控制中心',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).id('pcControlCenter').accessibilityText('控制中心').width(this.pcTitleLayout().compact?32:88).height(40).fontSize(UiFont.caption).padding(0).fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).onClick(()=>{this.operationsInitial='ops';this.operationsPage='ops';this.toggleTools(!this.toolsOpen);})
      Button(this.pcTitleLayout().compact?'断':'断开',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).id('pcDisconnect').accessibilityText('断开连接').width(this.pcDisconnectWidth()).height(40).fontSize(UiFont.caption).padding(0).fontColor(UiColor.error).backgroundColor(UiColor.errorSoft).onClick(()=>this.requestExit())
    }.id('pcRemoteHeader').width('100%').height(this.mergedPcTitle?48:56).padding({left:this.mergedPcTitle?8:this.safeLeft,right:this.mergedPcTitle?this.titleButtonInset:this.safeRight}).backgroundColor(UiColor.surface).position({left:0,top:this.mergedPcTitle?0:this.safeTop})
  }
  build(){
    Stack({alignContent:Alignment.Center}){
      Stack({alignContent:Alignment.Center}){
      Stack({alignContent:Alignment.Center}){
        XComponent({id:'remoteDesktop',type:XComponentType.SURFACE,controller:this.surfaceController})
          .width(this.fitWidth()).height(this.fitHeight()).onAreaChange((_old:Area,area:Area)=>{if(this.exitPending){return;}session.setViewport(vp2px(Number(area.width)),vp2px(Number(area.height)));})
          .scale({x:this.videoTransform().scale,y:this.videoTransform().scale}).translate({x:this.videoTransform().x,y:this.videoTransform().y})
          .onLoad(()=>{if(this.exitPending){return;}this.surfaceId=this.surfaceController.getXComponentSurfaceId();session.setSurface(this.surfaceId);if(!this.maybeResumeMobileDesktop()){this.beginOnSurface();}})
          .onDestroy(()=>this.onSurfaceDestroyed())
        if(pcHost.supported){
          TextInput({text:this.pasteProxyText}).id('pcPasteProxy').width(1).height(1).opacity(0.01).hitTestBehavior(HitTestMode.None).enableKeyboardOnFocus(false).copyOption(CopyOptions.None).caretColor(Color.Transparent).backgroundColor(Color.Transparent).fontColor(Color.Transparent).focusable(true).defaultFocus(true)
            .onFocus(()=>{this.canvasFocused=true;this.initialCanvasFocusDone=true;this.canvasFocusRestorePending=false;this.canvasFocusEpoch++;this.initialCanvasFocusScheduled=false;this.hardwareGates();this.syncRemoteCursor(true);}).onBlur(()=>this.canvasBlur())
            .onKeyPreIme((e:KeyEvent)=>e.keySource===KeySource.Keyboard?this.physicalKey(e):false)
            .onKeyEvent((e:KeyEvent)=>e.keySource===KeySource.JOYSTICK?this.physicalKey(e):false)
            .onFocusAxisEvent((e:FocusAxisEvent)=>this.gamepadAxis(e))
            .onPaste((content:string,event:PasteEvent)=>this.handleProxyPaste(content,event))
            .onChange((value:string)=>{if(value.length>0){this.pasteProxyText='';}})
        }
        Text('').width('100%').height('100%').backgroundColor(Color.Transparent).id('touchViewport').accessibilityText('远程桌面输入区域').focusable(!pcHost.supported).focusOnTouch(!pcHost.supported&&!this.keyboard).defaultFocus(!pcHost.supported)
          .onFocus(()=>{this.canvasFocused=true;this.initialCanvasFocusDone=true;this.canvasFocusRestorePending=false;this.canvasFocusEpoch++;this.initialCanvasFocusScheduled=false;this.hardwareGates();this.syncRemoteCursor(true);}).onBlur(()=>this.canvasBlur()).onKeyPreIme((e:KeyEvent)=>e.keySource===KeySource.Keyboard?this.physicalKey(e):false).onKeyEvent((e:KeyEvent)=>e.keySource===KeySource.JOYSTICK?this.physicalKey(e):false)
          .onFocusAxisEvent((e:FocusAxisEvent)=>this.gamepadAxis(e))
          .onMouse((e:MouseEvent)=>this.physicalMouse(e)).onAxisEvent((e:AxisEvent)=>this.physicalAxis(e)).onTouch((e:TouchEvent)=>this.handleTouch(e))
          .onHover((hover:boolean)=>{this.pcCanvasHovered=hover;if(!hover&&this.pointer.pressedCount()>0){this.safeReset();}this.syncRemoteCursor(hover);})
        if(this.virtualKeysReady()&&this.virtualPlan){
          ForEach(this.virtualVisibleControls(),(control:VirtualControl)=>{
            VirtualKeyControl({control:control,runtime:this.virtualRuntime,controlSize:this.virtualSize(control),
              locked:this.virtualLocked.includes(control.id),highlight:control.id===this.roundSelected,observeContacts:(event:TouchEvent)=>this.reconcileContacts(event)})
              .position({left:this.virtualPoint(control).x,top:this.virtualPoint(control).y})
          },(control:VirtualControl)=>control.id)
        }
        if(this.virtualMacroStatus&&this.virtualKeysReady()){
          Button('停止宏 · 第 '+this.virtualMacroStatus.slice(this.virtualMacroStatus.lastIndexOf(':')+1)+' 步',{type:ButtonType.Normal})
            .id('virtualMacroStop').height(34).padding({left:14,right:14}).borderRadius(UiSpace.radius)
            .fontSize(UiFont.captionSm).fontColor(UiColor.onPrimary).backgroundColor(UiColor.error)
            .position({left:Math.max(12,this.safeLeft+12),top:Math.max(8,this.safeTop+4)})
            .hitTestBehavior(HitTestMode.Block)
            .onTouch((event:TouchEvent)=>event.stopPropagation())
            .onClick(()=>this.stopVirtualMacro(this.virtualMacroStatus.slice(0,this.virtualMacroStatus.lastIndexOf(':'))))
        }
        if(usesLocalPointer(this.mode)&&this.touchCursorActive&&this.pointerControlsVisible()&&!(this.cameraMode&&this.virtualKeysReady())){
          if(this.mobileCursorView){
            Image(this.mobileCursorView.dataUri).id('localPointerImage').accessibilityLevel('no').width(this.mobileCursorView.widthVp).height(this.mobileCursorView.heightVp).objectFit(ImageFit.Fill)
              .position({left:(this.stageW-this.fitWidth()*this.zoom)/2+this.panX+this.cursorX*this.fitWidth()*this.zoom-this.mobileCursorView.hotXvp,top:(this.stageH-this.fitHeight()*this.zoom)/2+this.videoTransform().y+this.cursorY*this.fitHeight()*this.zoom-this.mobileCursorView.hotYvp})
              .hitTestBehavior(HitTestMode.None)
              .onError(()=>{if(this.remoteCursorShape){this.remoteCursorImageFailed=this.remoteCursorShape.hash;this.refreshMobileCursor();}})
          }else{
            Shape(){Path().commands('M0 0 L0 22 L5 17 L9 25 L12 23 L8 15 L16 15 Z').fill('#FFFFFF').stroke('#111111').strokeWidth(1)}
              .viewPort({x:0,y:0,width:16,height:25}).id('localPointer')
              .width(this.mobileFallbackView.widthVp).height(this.mobileFallbackView.heightVp)
              .position({left:(this.stageW-this.fitWidth()*this.zoom)/2+this.panX+this.cursorX*this.fitWidth()*this.zoom,top:(this.stageH-this.fitHeight()*this.zoom)/2+this.videoTransform().y+this.cursorY*this.fitHeight()*this.zoom})
              .hitTestBehavior(HitTestMode.None)
          }
        }
        if(this.mode===TouchMode.VirtualMouse&&this.pointerControlsVisible()){
          VirtualMousePanel({panelLayout:this.mousePanelLayout(),mouseOpacity:this.mouseOpacity,
            runtime:this.virtualMouseControls,observeContacts:(event:TouchEvent)=>this.reconcileContacts(event)})
        }
      }.width(this.presentation().width).height(this.presentation().height).position({left:this.presentation().x+(this.keyboard&&this.reserveRail()&&!this.bottomRail()?this.railWidth()/2:0),top:this.presentation().y}).clip(true).backgroundColor('#03070D').onAreaChange((_old:Area,area:Area)=>{this.stageW=Number(area.width);this.stageH=Number(area.height);this.geometry();this.syncRemoteCursor(true);})
      if(this.switchingDisplay()){
        Row({space:UiSpace.gapSm}){
          LoadingProgress().width(22).height(22).color(UiColor.primary)
          Text('正在接收所选显示器画面').fontSize(UiFont.caption).fontColor(UiColor.text)
        }.id('pcScreenSwitchStatus').padding(UiSpace.gap).borderRadius(UiSpace.controlRadius).backgroundColor(UiColor.surface)
          .position({left:this.safeLeft+16,bottom:this.safeBottom+16}).hitTestBehavior(HitTestMode.None)
      }else if(!this.hasFrame||this.retrying||this.directLockFlow||session.multiMode&&session.primaryScreenId<0){
        Scroll(){Column({space:UiSpace.panel}){
          Text(this.retrying?'正在重新连接':session.multiMode&&session.primaryScreenId<0&&detached.hasPane()?'显示器已移至独立窗口':this.failureText.length>0?'连接未完成':this.directLockFlow?'正在连接并锁屏':session.hasEstablishedVideo?'等待显示器画面':'正在连接电脑').fontSize(UiFont.titleSm).fontWeight(FontWeight.Bold).fontColor(UiColor.text).width('100%')
          Text(this.desktopName).fontSize(UiFont.body).fontColor(UiColor.text).width('100%')
          Text(this.retrying&&this.failureText?'正在恢复远控连接':session.hasEstablishedVideo?this.centerView.displayText:this.signalText).id('remoteStatus').fontSize(UiFont.bodySm).fontColor(UiColor.secondary).width('100%')
          if(session.hasEstablishedVideo&&!this.failureText&&!this.directLockFlow&&!this.railVisible()){Button('选择显示器',{type:ButtonType.Normal}).fontColor(UiColor.text).borderRadius(UiSpace.controlRadius).backgroundColor(UiColor.neutralSoft).id('recoverMonitorSelection').width('100%').constraintSize({minHeight:48}).enabled(this.monitorSelectionAvailable()).onClick(()=>this.openOperationsDisplay())}
          if(this.failureText.length>0&&!this.retrying){
            if(this.ownedDesktop&&this.joinBusy&&!detached.hasPane()){Button('接管设备',{type:ButtonType.Normal}).fontColor(UiColor.onPrimary).borderRadius(UiSpace.controlRadius).backgroundColor(UiColor.primary).id('takeoverConnection').width('100%').constraintSize({minHeight:48}).onClick(()=>{this.requestTakeoverFromBusy();})}
            if(this.ownedDesktop&&!detached.hasPane()){Button('重新连接',{type:ButtonType.Normal}).fontColor(UiColor.text).borderRadius(UiSpace.controlRadius).backgroundColor(UiColor.neutralSoft).id('retryConnection').width('100%').constraintSize({minHeight:48}).onClick(()=>{this.retryDesktop(false);})}
            if(this.ownedDesktop&&offerAvcRetry(session.selectedVideoCodec,this.failureText)&&!detached.hasPane()){Button('使用 H.264 重试',{type:ButtonType.Normal}).fontColor(UiColor.text).borderRadius(UiSpace.controlRadius).backgroundColor(UiColor.neutralSoft).id('retryH264').width('100%').constraintSize({minHeight:48}).onClick(()=>{this.retryDesktop(false,true);})}
            if(session.legacyRetryAvailable&&!detached.hasPane()){Button('使用单窗口重试',{type:ButtonType.Normal}).fontColor(UiColor.text).borderRadius(UiSpace.controlRadius).backgroundColor(UiColor.neutralSoft).id('retrySingleWindow').width('100%').constraintSize({minHeight:48}).onClick(()=>this.retrySingleWindow())}
            Button('返回设备',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).fontColor(UiColor.onPrimary).backgroundColor(UiColor.primary).id('returnDevices').width('100%').constraintSize({minHeight:48}).onClick(()=>this.leave())
          }else{
            LoadingProgress().id('connectingSpinner').width(40).height(40).color(UiColor.primary)
            Button(this.directLockFlow?'取消锁屏并返回':session.hasEstablishedVideo?'断开并返回设备':'取消连接，返回设备',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).fontColor(UiColor.onPrimary).backgroundColor(UiColor.primary).id('cancelConnection').width('100%').constraintSize({minHeight:48}).onClick(()=>this.leave())
          }
        }.padding(UiSpace.page).width('100%').constraintSize({maxWidth:520})}.width('100%').height('100%').scrollBar(BarState.Off).padding({left:this.safeLeft,right:this.safeRight,top:this.safeTop,bottom:this.safeBottom}).backgroundColor(UiColor.background).onTouch((event:TouchEvent)=>event.stopPropagation())
      }
      if(this.virtualKeysOn&&this.viewportW>this.viewportH&&this.virtualPlan&&!this.virtualLayout().complete){Text('窗口太小，无法安全显示虚拟按键').fontColor(UiColor.onMedia).padding(UiSpace.gapSm).backgroundColor(UiColor.mediaScrim).hitTestBehavior(HitTestMode.None)}
      if(this.hasFrame&&(this.watching()||this.viewOnly)){
        Text(this.watching()?'仅观看':'本地缩放').id('remoteModeFlag').fontSize(UiFont.captionSm).fontColor(UiColor.text).padding(UiSpace.gapSm).backgroundColor(UiColor.surface).borderRadius(UiSpace.chipRadius).position({left:this.safeLeft+8,top:this.contentTop()+8}).hitTestBehavior(HitTestMode.None)
      }
      if(this.keyboard){
        Column(){this.keyboardPanel()}
          .width(this.keyboardDockWidth()).position({left:this.keyboardDockPlacement().x,top:this.keyboardDockPlacement().y})
          .onAreaChange((_old:Area,area:Area)=>{this.keyboardDockHeight=Number(area.height);})
      }
      if(this.exitPending){
        Column(){
          Row({space:UiSpace.gap}){
            LoadingProgress().width(24).height(24).color(UiColor.primary)
            Text('正在断开连接…').fontSize(UiFont.item).fontColor(UiColor.text)
          }.padding({left:UiSpace.card,right:UiSpace.card,top:14,bottom:14}).borderRadius(UiSpace.buttonRadius).backgroundColor(UiColor.surface)
        }.id('remoteExitingOverlay').width('100%').height('100%').justifyContent(FlexAlign.Center).backgroundColor(UiColor.scrim)
          .onTouch((e:TouchEvent)=>{e.stopPropagation();})
      }
      if(this.toolsOpen||this.centerOpen||this.monitorsOpen||this.advancedOpen){
        Stack({alignContent:Alignment.TopStart}){
          Column().id('remoteMenuBackdrop').width('100%').height('100%').backgroundColor(Color.Transparent)
            .onTouch((e:TouchEvent)=>{e.stopPropagation();})
            .onMouse((e:MouseEvent)=>{e.stopPropagation();})
            .onClick(()=>{this.dismissRemoteMenu();})
          Column(){
            if(this.toolsOpen){this.toolsPanel()}
            if(this.centerOpen){this.controlPanel()}
            if(this.advancedOpen){AdvancedPanel({client:this.advanced,initialPage:this.advancedInitial,fileBrowsing:this.fileBrowsing,desktopControls:pcHost.supported,maxPanelHeight:pcHost.supported?this.presentation().panelHeight:0,onClose:()=>this.closeAdvanced(),onPrivacy:()=>{this.advancedOpen=false;this.operationsInitial='privacy';this.operationsPage='privacy';this.toolsOpen=true;this.syncInputGate();}})}
          }.id('remoteMenuSheet').width(this.presentation().panelWidth)
            .height(pcHost.supported?'auto':this.presentation().panelHeight)
            .constraintSize({maxHeight:this.presentation().panelHeight})
            .clip(true).borderRadius(UiSpace.sheetRadius).position({left:this.presentation().panelX,top:this.presentation().panelY})
            .hitTestBehavior(HitTestMode.Default)
            .onTouch((e:TouchEvent)=>{e.stopPropagation();})
            .onMouse((e:MouseEvent)=>{e.stopPropagation();})
        }.width('100%').height('100%').backgroundColor(Color.Transparent)
      }
      if(pcHost.supported&&!this.terminalOpen&&!this.remoteFullscreen){this.pcHeader()}
      if(this.terminalOpen){RemoteTerminalPanel({draft:this.terminalDraft,output:this.terminalOutput,status:this.terminalStatus,ready:this.terminalPhase==='open',busy:this.terminalBusy,onSend:(text:string,line:boolean)=>this.terminalSend(text,line),onKey:(text:string)=>this.terminalSend(text),onClose:()=>this.requestTerminalReturn()})}
      if(this.railVisible()&&this.railFolded&&this.railIdleDelay()>0){
        RemoteRailButton({travel:this.buttonTravel(),anchor:this.buttonAnchor(),landscape:this.viewportW>this.viewportH,
          onSave:(landscape:boolean,point:RailPoint)=>this.saveButtonAnchor(landscape,point),
          onExpand:()=>{if(pcHost.supported){this.railFolded=true;this.operationsInitial='ops';this.operationsPage='ops';this.toggleTools(true);}else{this.railFolded=false;}}})
      }else if(this.railVisible()&&!pcHost.supported){
        Row(){RemoteToolsRail({idleSeconds:this.railIdleDelay(),onIdle:()=>{if(this.railIdleDelay()>0){this.railFolded=true;}},selectedTool:this.monitorsOpen?'railMonitors':this.toolsOpen||this.centerOpen||this.advancedOpen?'railControls':'',screenLabel:toolbarScreenLabel(this.centerView.display),inputAvailable:this.inputAvailable(),horizontal:this.bottomRail(),compact:this.viewportH<440,availableHeight:this.railPlacement().height,availableWidth:this.railPlacement().width,
          onControls:()=>{this.operationsInitial='ops';this.operationsPage='ops';this.toggleTools(true);},onMonitors:()=>this.openOperationsDisplay(),onKeyboard:()=>this.openKeyboard(),onDesktop:()=>this.showDesktop(),onWindows:()=>this.switchWindow(),onBegin:()=>this.safeReset(),onStep:(step:number)=>this.stepScreen(step)})}
          .position({left:this.railPlacement().left,top:this.railPlacement().top}).constraintSize({maxWidth:this.railPlacement().width,maxHeight:this.railPlacement().height}).hitTestBehavior(HitTestMode.Default)
      }
      Row(){}.width('100%').height(this.videoBottom).position({left:0,bottom:0}).backgroundColor('#03070D').hitTestBehavior(HitTestMode.None)
      }.width('100%').height('100%')
    }.width('100%').height('100%').onAreaChange((_old:Area,area:Area)=>{this.viewportW=Number(area.width);this.viewportH=Number(area.height);this.updateInsets();}).backgroundColor('#03070D').expandSafeArea([SafeAreaType.SYSTEM],[SafeAreaEdge.TOP,SafeAreaEdge.BOTTOM]).onTouch(()=>{if(this.toolsOpen||this.centerOpen||this.advancedOpen){this.armToolsTimer();}})
  }
}
