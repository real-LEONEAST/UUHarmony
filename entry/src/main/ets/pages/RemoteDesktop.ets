import { CameraGesture, CameraPolicy, cameraAutoHidePolicy } from './CameraGesture';
import { CursorShapeData, MobileCursorLayout, MobileFallbackCursor, PC_MAC_CURSOR_MAX_LOGICAL_EDGE, mobileCursorLayout, mobileFallbackCursor, shouldApplyPcCursor } from './RemoteCursorModel';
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
import { deviceInfo } from '@kit.BasicServicesKit';
import { RemoteRailButton } from './RemoteRailButton';
import { RailBox, RailPoint, railTravel, railCorner, keyboardPan, MOBILE_TEXT_DOCK_HEIGHT, remotePresentation, RemotePresentation, remoteRailPlacement, RemoteRailPlacement, RemoteVideoTransform } from './RemotePresentationModel';
import { UiColor, UiFont, UiPageHeader, UiSpace, uiPalette } from './UiFoundation';
import { detached } from './DetachedCoordinator';
import { UiThemeDialog, UiDialogOptions, showUiThemeDialog } from './UiThemeDialog';
import { launchSelectedApp } from './AppCatalog';
import { RemoteTerminalPanel } from './RemoteTerminalPanel';
import { terminalCommandErrorText, terminalFailureText } from './TerminalSessionModel';
import { deviceLockRequest } from './DeviceLockRequest';
import { image } from '@kit.ImageKit';
import { remoteThumbnails } from './RemoteThumbnail';
import { RemoteSystemAction, systemActionLabel, systemActionResult } from './RemoteSystemAction';
import { AdvancedClient, AdvancedCommand, ClipboardPushResult } from './AdvancedClient';
import { batchNames, droppedFiles, MacDesktopTransfer, MacFileBatch, macFileMessage } from './MacDesktopFiles';
import { FilesCommand } from './RemoteFiles';
import { AdvancedPanel } from './AdvancedPanel';
import { DisplayOption, RemoteDisplayControls } from './RemoteDisplayControls';
import { center, ControlView, ControlRow, SettingRequest, snapshotView } from './ControlCenter';
import { diag } from './ConnectionDiagnostics';
import { activeScreen, resolutionSize, inventoryReadOnly } from './DisplayModel';
import { videoCapabilities } from 'libs3c.so';
import { display, KeyboardAvoidMode } from '@kit.ArkUI';
import { windowPolicy } from './WindowPolicy';
import { RemoteRoute } from './RemoteRoute';
import { DesktopPlatform, MobileDesktopReturn, offerAvcRetry } from './RemoteConnectionModel';
import { RemoteToolsRail } from './RemoteToolsRail';
import { adjacentScreen, toolbarScreenLabel } from './RemoteToolbarModel';
import { PcTitleLayout, pcTitleLayout } from './PcTitleLayout';
import { ScreenRow, DisplayState, displayStatus, displayErrorText, ScreenSize, DisplayModeOption, DpiOption, evaluateFollowLocalDisplay, DisplayModeRequestPayload, superScreenPending, superScreenStatus, superScreenActive, isMacSupportedScreen, macScreenRows, macOrdinaryVirtualScreen, virtualDisplayErrorText, virtualDisplayStatus, MAC_VIRTUAL_SCREEN_HINT } from './DisplayModel';
import { WindowSnapshot } from './WindowPolicy';
import { session, TerminalCommand, WindowsUnlockReply } from './SessionClient';
import { MobileInput, RemoteInput } from './MobileInput';
import { HardwareInput, harmonyKeyToVk, isAtomicEditKey, MacModifierMode } from './HardwareInputModel';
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
import { MobileTouch, TouchPoint, TouchPosition, TouchMode, TouchEventKind, TouchAction, TouchActionKind, TouchView } from './MobileTouch';

interface TerminalReply {phase?:string;output?:string;sent?:boolean;error?:string;errorDetail?:string;}
interface SuperScreenFollow {generation:number;seq:number;inventory:number;until:number;enter:boolean;selectedBefore?:number;}
interface SuperScreenOrigin {generation:number;original:number;target:number;}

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
  @State private autoLockError:string='';
  @State private advancedOpen:boolean=false;
  @State private fileBrowsing:boolean=false;
  @State private advancedInitial:number=0;
  private advanced:AdvancedClient=new AdvancedClient((c:AdvancedCommand)=>
    this.exitPending?Promise.resolve('{"error":"session_changed"}'):session.advancedCommand(c),()=>session.macTarget,()=>this.clipboardAllowed(),()=>session.windowsTarget);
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

  

  @State private signalText:string='请选择本人的电脑';  @State private selected:number=0;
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
  private quickZoomBase:TouchView=new TouchView();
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
  @State private macModifierMode:MacModifierMode='standard';
  @State private mergedPcTitle:boolean=false;
  @State private titleButtonInset:number=0;
  @State private remoteFullscreen:boolean=false;
  @State private nativePixels:boolean=false;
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
  private displayModeSeq:number=0;
  @State private superScreenBusy:boolean=false;
  @State private superScreenText:string='';
  @State private virtualScreenBusy:boolean=false;
  @State private virtualScreenStatusText:string='';
  private superScreenFollow:SuperScreenFollow|undefined=undefined;
  private superScreenOrigin:SuperScreenOrigin|undefined=undefined;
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
    this.leave('detached_last_close');
    return true;
  }
  private screenOwner:number=0;
  private offSession:()=>void=()=>{};
  private offInputReset:()=>void=()=>{};
  private offScreenSession:()=>void=()=>{};
  private syncScreenOn():void{if(this.screenOwner){windowPolicy.setVideoScreen(this.screenOwner,this.visible&&!this.exitPending&&!this.directLockFlow&&!this.lockToken&&!!this.surfaceId&&session.appForeground&&session.busy&&!session.isClosing&&!session.filesOnly&&!session.catalogOnly&&!session.lockOnly&&session.controlOpen&&session.firstFrame);}}
 private clipboardAllowed():boolean{
   return (!session.macTarget||session.macClipboardOwner)&&!session.assistancePending&&session.selected!=='assistance'&&!this.viewOnly&&!this.watching()&&
     session.appForeground&&this.visible&&!this.exitPending&&session.busy&&!session.isClosing&&session.controlOpen&&
     !session.filesOnly&&!session.catalogOnly&&!session.lockOnly&&!session.terminalOnly;
 }
 private syncAutoClipboard():void{
   const on=this.clipboardAllowed()&&session.firstFrame;
   this.advanced.setAutoClipboardContext(on,pcHost.supported);
   this.desktopDropEnabled=this.desktopFileAllowed(true);
   if(!this.desktopDropEnabled){this.stopDesktopFiles();}
   else if(!session.windowFocused){this.desktopTransfer?.cancel();}
 }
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
    if(action==='quick_zoom'){
      if(this.quickZoomActive){this.restoreQuickZoom();return;}
      const factor=this.displayedVirtualPlan()?.controls.find((item:VirtualControl)=>item.sourceType==='function_key'&&item.actions.includes('f:quick_zoom'))?.extra.zoomFactor||1.5;
      this.quickZoomBase=this.touch.getView();
      this.quickZoomActive=true;
      this.touch.setQuickZoom(this.quickZoomBase.zoom*factor);
    }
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
  private hardware:HardwareInput=new HardwareInput((events:RemoteInput[])=>this.dispatchOwned('hardware',events),()=>session.macTarget);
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
      if(pcHost.supported){session.checkPcAccount();}
      // Slot or membership changes can arrive between two FILE commands.
      if(session.macTarget&&this.visible){this.syncAutoClipboard();}
      const scope=view.loggedIn?(view.wallpaperAccountKey||'unavailable'):'offline';
      if(scope===this.virtualAccount){return;}
      if(this.virtualAccount){this.safeReset();this.virtualKeysOn=false;this.virtualPlan=undefined;}
      this.virtualAccount=scope;
      this.selectedVirtualPlan=undefined;
      if(this.visible){this.refreshVirtualPlan();}
    });
    try{inputDevice.on('change',this.keyboardDeviceListener);}catch(_){}
    this.mic.setContext(this.getUIContext().getHostContext() as common.UIAbilityContext);
    this.advanced.onFilePaste=(batch:MacFileBatch)=>this.confirmDesktopFiles(batch);
    this.mic.observe((view:MicrophoneView)=>{this.micActive=view.enabled||view.pending||view.capturing;this.micText=view.text;});
    this.mic.setForeground(true);
    this.loadInputPreferences();
    this.screenOwner=windowPolicy.acquireVideoScreen();
    this.offScreenSession=session.monitorState(()=>{
      if(this.visible&&this.joining&&session.disconnectingAllWindows){this.leave('disconnect_all');return;}
      this.syncScreenOn();
    });
    this.visible=true;this.orientationChoice=windowPolicy.getRemoteOrientation();this.desktopName=session.deviceName||'远程桌面';windowPolicy.applyRemote(true).then(()=>{if(!this.exitPending){this.updateInsets();}});if(pcHost.supported){session.setForeground(true,false);}this.advanced.setForeground(true);this.syncAutoClipboard();
    try{this.previousKeyboardAvoid=this.getUIContext().getKeyboardAvoidMode();this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.NONE);}catch(_){}
    this.releaseWindow=windowPolicy.observe((value:WindowSnapshot)=>{const wasFull=this.remoteFullscreen;this.safeLeft=value.insets.left;this.safeRight=value.insets.right;this.safeTop=value.insets.top;this.safeBottom=value.insets.bottom;this.imeHeight=value.keyboardHeight;this.remoteFullscreen=value.fullscreen;if(pcHost.supported&&value.fullscreen&&!wasFull){this.railFolded=true;}if(pcHost.supported&&!value.fullscreen&&wasFull){windowPolicy.beginScopedRemoteTitle((active:boolean,right:number)=>{this.mergedPcTitle=active;this.titleButtonInset=right;});}this.updateVideoInsets();this.scheduleInitialCanvasFocus();});
    center.connect((r:SettingRequest)=>session.setting(r));center.observe((v:ControlView)=>{if(this.exitPending){return;}if(v.sessionReset!==this.centerView.sessionReset){this.advanced.disconnect();this.advancedOpen=false;const remembered=this.preferences?.loadVideoQuality()||[5,0];this.qa=remembered[0];this.bitrateMbps=remembered[1];if(this.qa===6&&this.bitrateMbps>0){center.apply({kind:'quality',value:6,customBps:this.bitrateMbps*1000000},'恢复自定义 '+this.bitrateMbps+' Mbps');}else if(this.qa!==5){center.apply({kind:'quality',value:this.qa},'恢复画质');}this.requestedFps=0;this.requestedResolution='remote';this.requestedLock=false;this.requestedMute=false;this.autoLockError='';this.displayModeSeq=0;this.displayModeStatus='';this.centerOpen=false;this.monitorRequestError='';}this.notifyMacRejection(v);this.centerView=snapshotView(v);this.observeDisplayMode(this.centerView.display);this.restoreReconnectState();this.refreshUnlockEntry();this.restoreRememberedPrivacy();});
    center.capabilities(videoCapabilities());
    this.observeViewerDisplay();
    this.offInputReset=session.observeInputReset(()=>this.clearLocal());
    this.offSession=session.observe((s:string)=>{if(this.exitPending||this.returnAfterHiddenRoom()){return;}this.signalText=s;this.touchSupport=session.touchSupport;this.syncPreferredMode();this.failureText=session.lastFailure;this.joinBusy=session.joinBusy&&session.joinBusyDeviceKey===this.routeDeviceKey();this.hasFrame=session.firstFrame;if(!session.busy&&this.draftHistory.length){this.draftHistory=[];}this.active=session.busy;this.controlEnabled=session.controlOpen&&session.firstFrame;this.recordMask();if(!session.busy){this.restoreViewModes();this.noteRemoteCursorHidden(undefined);}this.frameWidth=session.frameWidth;this.frameHeight=session.frameHeight;this.geometry();if(!session.busy&&this.terminalOpen){this.closeTerminal();}else if(this.terminalOpen&&session.macTarget&&!session.ownedMacToolsAllowed){this.closeTerminal(true);}if(!session.windowFocused){this.closeTerminal();if(this.directLockFlow){deviceLockRequest.finish(session.selected,'锁屏已取消：窗口已失焦。');this.leave('lock_screen');}}if(this.maybeResumeMobileDesktop()){return;}if(!session.controlOpen||!session.busy){this.clearRemoteCursor();}this.syncRemoteCursor();this.beginOnSurface();this.applyInitialTool();this.applyDirectLock();this.scheduleInitialCanvasFocus();this.captureRemoteCover();this.syncScreenOn();this.syncAutoClipboard();this.restoreReconnectState();this.syncVirtualGate();if(session.macTarget&&this.centerView.remoteLockKnown&&!this.centerView.remoteLocked&&this.unlockEnabled){this.unlockText='电脑报告：已解锁';}});
    this.syncInputGate();
    this.tickTimer=setInterval(()=>{if(this.exitPending){return;}this.touch.tick(Date.now());if(this.padReady()){this.gamepad.flush();}this.syncMicrophone();this.pollRemoteCursor();},40);
  }
  private releasePageBindings():void {
    this.stopDesktopFiles();this.advanced.onFilePaste=undefined;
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
      else{session.cancel('remote_page_closed','page_pop');}
    }
    windowPolicy.applyRemote(false);
  }
  private onSurfaceLoaded():void {
    if(this.exitPending||(pcHost.supported&&!this.screenOwner)){return;}
    const surface=this.surfaceController.getXComponentSurfaceId();
    if(!session.setSurface(surface,pcHost.supported?this.screenOwner:0)){return;}
    this.surfaceId=surface;
    if(!session.busy&&!session.rebindingSurface&&!this.maybeResumeMobileDesktop()){this.beginOnSurface();}
    this.syncScreenOn();
  }
  private onSurfaceDestroyed():void {
    const surface=this.surfaceId;this.surfaceId='';
    if(this.exitPending||!surface){return;}
    if(session.isClosing){session.clearPrimarySurface(surface);}
    else if(session.multiMode&&detached.hasPane()){session.clearPrimarySurface(surface);session.closeMultiPrimary();}
    else{session.surfaceDestroyed(surface,pcHost.supported?this.screenOwner:0);}
    this.syncScreenOn();
  }
  onPageShow():void {
    if(this.exitPending){return;}
    this.visible=true;
    this.observeViewerDisplay();
    if(this.returnAfterHiddenRoom()){return;}
    if(pcHost.supported){
      this.releaseRemoteClose();
      this.releaseRemoteClose=windowPolicy.bindRemoteClose(()=>this.requestExit('titlebar_close'));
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
    const mobileMac=!pcHost.supported&&session.macTarget;
    this.mobileFallbackView=mobileFallbackCursor(this.mouseSize,videoScale,mobileMac);
    if(pcHost.supported||session.cursorCaptureEnabled||!this.remoteCursorShape||this.remoteCursorShape.hash===this.remoteCursorImageFailed){
      if(this.mobileCursorView!==undefined){this.mobileCursorView=undefined;}
      return;
    }
    this.mobileCursorView=mobileCursorLayout(this.remoteCursorShape,this.mouseSize,this.centerView.display?.selectedScreen??undefined,videoScale,mobileMac);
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
      const shape=this.remoteCursorShape;
      const hasScale=!!shape&&typeof shape.scaleX==='number'&&typeof shape.scaleY==='number'&&
        Number.isFinite(shape.scaleX)&&Number.isFinite(shape.scaleY)&&shape.scaleX>0&&shape.scaleY>0;
      const macDpr=active&&typeof active.dpr==='number'&&Number.isFinite(active.dpr)&&active.dpr>1?active.dpr:undefined;
      // Windows normalizes via remote dpiScale.currentDpi. Mac Retina fallback
      // (fields 7/8 absent) uses active.dpr*100 only for oversized bitmaps (>32px)
      // and clamps the final logical edge to PC_MAC_CURSOR_MAX_LOGICAL_EDGE.
      const remoteDpi=!session.macTarget
        ?(typeof currentDpi==='number'&&Number.isFinite(currentDpi)?currentDpi:undefined)
        :(!hasScale&&macDpr&&shape&&Math.max(shape.width,shape.height)>32?Math.round(macDpr*100):undefined);
      const maxLogicalEdge=session.macTarget?PC_MAC_CURSOR_MAX_LOGICAL_EDGE:undefined;
      this.remoteCursor.apply(windowPolicy.ownWindowId(),shape,selected,force,remoteDpi,maxLogicalEdge);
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
  onBackPress():boolean {if(this.exitPending){return true;}if(this.terminalOpen){this.requestTerminalReturn();return true;}if(this.monitorsOpen){this.openMonitors(false);return true;}if(this.advancedOpen){if(this.advancedInitial===3&&this.fileBrowsing){this.fileBrowsing=false;}else{this.closeAdvanced();}return true;}if(this.centerOpen){this.openCenter(false);return true;}if(this.keyboard){this.closeKeyboard();return true;}if(this.toolsOpen){if(this.operationsPage!=='ops'){this.operationsPage=operationsParent(this.operationsPage);}else{this.toggleTools(false);}return true;}this.requestExit('back_button');return true;}
  private updateVideoInsets():void{const value=windowPolicy.videoInsets();this.videoLeft=value.left;this.videoRight=value.right;this.videoTop=value.top;this.videoBottom=value.bottom;}
  private updateInsets():void{this.updateVideoInsets();const insets=windowPolicy.insets();this.safeLeft=insets.left;this.safeRight=insets.right;this.safeTop=insets.top;this.safeBottom=insets.bottom;}
  private clearToolsTimer():void{if(this.toolsTimer>=0){clearTimeout(this.toolsTimer);this.toolsTimer=-1;}}
  // Panels close only by explicit action: a late swipe must never hit the desktop.
  private armToolsTimer():void {this.clearToolsTimer();}
  private syncInputGate():void {if(this.exitPending){return;}const panel=this.terminalOpen||this.keyboard||this.toolsOpen||this.centerOpen||this.advancedOpen||this.monitorsOpen;if(this.canvasPanelWasOpen&&!panel&&this.initialCanvasFocusDone){this.canvasFocusRestorePending=true;}this.canvasPanelWasOpen=panel;session.pauseInput(this.terminalOpen||!this.visible||this.exitPending||this.exitConfirming||this.toolsOpen||this.centerOpen||this.advancedOpen||this.monitorsOpen);windowPolicy.setPanelSurface(panel);this.hardwareGates();this.syncRemoteCursor();this.syncVirtualGate();if(!this.initialFocusReady()){this.canvasFocusEpoch++;this.initialCanvasFocusScheduled=false;}else{this.scheduleInitialCanvasFocus();}}
  private toggleTools(value:boolean):void {this.safeReset(TrackpadEnd.InputGate);this.toolsOpen=value;if(value){this.centerOpen=false;this.advancedOpen=false;this.monitorsOpen=false;this.keyboard=false;}this.syncInputGate();this.armToolsTimer();}
  private openAdvanced(page:number):void {
    if(page===2&&!this.clipboardAllowed()){return;}
    if(session.macTarget&&(page===0||(page===3&&(!this.ownedFilesAvailable()))||(page===2&&this.watching()))){return;}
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
  private presentation():RemotePresentation{return remotePresentation({width:this.viewportW,height:this.viewportH,left:this.videoLeft,right:this.videoRight,top:pcHost.supported?this.contentTop():this.videoTop,bottom:this.videoBottom,railWidth:this.reserveRail()&&!this.bottomRail()?this.railWidth():0,railHeight:this.reserveRail()&&this.bottomRail()?72:0,mobile:!pcHost.supported,panel:this.toolsOpen||this.centerOpen||this.monitorsOpen||this.advancedOpen,frameWidth:this.frameWidth,frameHeight:this.frameHeight,railTop:this.reserveRail()&&this.bottomRail()?this.railPlacement().top:undefined,nativePixelVp:pcHost.supported&&this.nativePixels&&!session.multiMode?this.getUIContext().px2vp(1):undefined,pcControlsRight:pcHost.supported?(this.mergedPcTitle?this.titleButtonInset:this.safeRight)+this.pcDisconnectWidth()+4:undefined});}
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
      const preferences=this.preferences;
      this.advanced.configureImageSync(preferences.loadClipboardImageSync(),
        (enabled:boolean)=>preferences.saveClipboardImageSync(enabled));
      this.macModifierMode=this.preferences.loadMacModifierMode();
      this.fullPortrait=this.preferences.loadFullKeyboard(false,false);
      this.fullLandscape=this.preferences.loadFullKeyboard(false,true);
      this.fullPc=this.preferences.loadFullKeyboard(true,false);
      this.railLandscape=this.preferences.loadRailPosition(true);
      this.railPortrait=this.preferences.loadRailPosition(false);
      this.railDelay=this.preferences.loadRailDelay();session.setVideoPreferences(this.preferences);this.codecPreference=this.preferences.loadVideoCodec();this.chroma=this.preferences.loadChroma();const value=this.preferences.load();this.externalKeyboard=this.preferences.loadExternalKeyboard(pcHost.supported);this.preferredMode=value.mode;this.mode=effectiveInputMode(this.preferredMode,this.touchSupport,session.multiMode);this.speed=value.speed;this.mouseSize=value.mouseSize;this.mouseOpacity=value.mouseOpacity;this.mousePanelX=value.mouseX;this.mousePanelY=value.mouseY;const dock=this.preferences.loadKeyboardDockOffset();this.keyboardOffsetX=dock.x;this.keyboardOffsetY=dock.y;if(!this.preferences.available){this.preferenceHint='未能读取本机偏好，本次使用直接触控。';}}
    else{this.preferenceHint='本次使用直接触控，偏好暂时无法保存。';}
    session.macModifierMode=this.macModifierMode;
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
    this.touch.setMode(mode,!pcHost.supported);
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
    // setting() revokes the clipboard before the first release and resets local observers.
    center.apply({kind:'watch',enabled:true},'仅观看');
  }
  private toggleViewport():void {
    if(this.watching()){return;}
    this.safeReset(TrackpadEnd.InputGate);
    this.viewOnly=!this.viewOnly;
    this.touch.setViewOnly(this.viewOnly);
    if(session.macTarget){this.syncAutoClipboard();}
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
    const generation=session.generation;
    const current=():boolean=>session.generation===generation&&pcKeyboardWindows.currentBridge===bridge;
    const bridge:PcKeyboardBridge={
      macTarget:session.macTarget,
      inputEpoch:()=>session.generation,
      available:()=>current()&&this.detachedInputAvailable(),
      connected:()=>current()&&this.visible&&session.busy&&!session.isClosing&&this.controlEnabled,
      desktopName:()=>this.desktopName,
      batchMode:()=>this.batchKeyboard,
      setBatchMode:(value:boolean)=>{this.batchKeyboard=value;},
      onModifier:(key:number)=>{if(current()){this.detachedModifier(key);}},
      onKey:(key:number,label:string)=>{if(current()){this.detachedSpecial(key,label);}},
      onCombo:(modifiers:number[],key:number,label:string)=>{if(current()){this.detachedCombo(modifiers,key,label);}},
      onClear:()=>{if(current()){this.detachedClear();}},
      onCommit:(text:string)=>current()&&this.detachedCommit(text),
      onSendDraft:(text:string)=>current()&&this.detachedCommit(text),
      onImeKey:(key:number,count:number)=>current()&&this.detachedImeKey(key,count),
      canInput:()=>current()&&this.detachedInputAvailable(),
      shortcutsJson:()=>current()&&this.preferences?this.preferences.loadCustomShortcuts(bridge.macTarget):'',
      saveShortcuts:(json:string)=>{if(current()){this.preferences?.saveCustomShortcuts(json,bridge.macTarget);}},
      draftText:()=>this.keyboardDraft,
      setDraftText:(value:string)=>{this.keyboardDraft=value;},
      fullLayout:()=>this.fullPc,
      setFullLayout:(full:boolean)=>this.setFullKeyboard(full),
      collapsed:()=>this.keyboardCollapsed,
      setCollapsed:(value:boolean)=>{this.keyboardCollapsed=value;},
      onDockBack:()=>{if(generation===session.generation){this.restoreKeyboardDock();}},
      inputCongested:()=>session.inputQueueBusy,
    };
    return bridge;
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
  private async changeMacModifierMode(mode:MacModifierMode):Promise<void> {
    if(!session.macModifierAvailable||this.exitPending||mode===this.macModifierMode){return;}
    session.macModifierMode=mode;
    this.safeReset();
    this.macModifierMode=mode;
    this.hardwareGates();
    const generation=session.generation;
    const saved=await this.preferences?.saveMacModifierMode(mode);
    if(!saved&&this.visible&&session.macTarget&&generation===session.generation&&this.macModifierMode===mode){
      try{this.getUIContext().getPromptAction().showToast({message:'未能保存修饰键设置，仅本次生效',duration:1800});}
      catch(_){this.preferenceHint='未能保存修饰键设置，仅本次生效。';}
    }
  }
  private hardwareGates():void {
    if(!this.hardware.setKeyboardContext(session.selected,session.effectiveMacModifierMode)){
      this.safeReset();this.hardware.setGate(false,false,false);return;
    }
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
    if(session.macTarget&&(this.hardware.hasPressedVk(91)||this.hardware.hasPressedVk(92))){this.special(86,'Cmd+V');return;}
    if(!session.macTarget&&(this.hardware.hasPressedVk(162)||this.hardware.hasPressedVk(163))){this.special(86,'Ctrl+V');return;}
    this.combo(session.macTarget?[91]:[162],86,session.macTarget?'Cmd+V':'Ctrl+V');
  }
  private handleProxyPaste(content:string,event:PasteEvent):void {
    try{event.preventDefault?.();}catch(_){}
    this.pasteProxyText='';
    // Only a pending plain Ctrl+V may import local clipboard data.
    if(!this.proxyPastePending||session.macTarget){return;}
    this.clearProxyPasteTimer();
    this.proxyPastePending=false;
    if(!this.clipboardAllowed()){this.proxyPasteConsumedV=false;return;}
    const action=classifyProxyPasteText(content,this.advanced.lastSyncedClipboardText,this.advanced.pastePrefersRemote(content));
    if(action==='native_paste'){this.sendRemotePasteKey();return;}
    this.advanced.pushClipboardText(content,session.macTarget).then((res:ClipboardPushResult)=>{
      if(!res.ok||!this.visible||session.isClosing){return;}
      setTimeout(()=>{if(this.visible&&!session.isClosing){this.sendRemotePasteKey();}},90);
    }).catch(()=>{});
  }
  private physicalKey(event:KeyEvent,fromDock:boolean=false):boolean {
    if(this.dragRoom>=0&&(session.macTarget||session.windowsTarget)&&event.keySource===KeySource.Keyboard&&
       event.type===KeyType.Down&&harmonyKeyToVk(event.keyCode,true)===27){
      this.leaveFileDrag();event.stopPropagation();return true;
    }
    if(event.keySource===KeySource.JOYSTICK){
      if(!this.padReady() || (event.type!==KeyType.Down && event.type!==KeyType.Up)){return false;}
      const handled=this.gamepad.key(event.deviceId,event.keyCode,event.type===KeyType.Down);
      if(handled){event.stopPropagation();}return handled;
    }
    if(event.keySource!==KeySource.Keyboard){return false;}
    this.hardwareGates();if(fromDock?!this.keyboardReady():!this.externalKeyboard||this.imeFocused||this.keyboard){return false;}
    if(event.type!==KeyType.Down&&event.type!==KeyType.Up){return false;}
    if(!this.hardware.capturesKey(event.keyCode)){return false;}
    const vk=harmonyKeyToVk(event.keyCode,session.macTarget);
    if(vk===86&&event.type===KeyType.Up&&this.proxyPasteConsumedV){this.proxyPasteConsumedV=false;event.stopPropagation();return true;}
    let ctrlDown:boolean=this.hardware.hasPressedVk(162)||this.hardware.hasPressedVk(163);
    let altDown:boolean=this.hardware.hasPressedVk(164)||this.hardware.hasPressedVk(165);
    let shiftDown:boolean=this.hardware.hasPressedVk(160)||this.hardware.hasPressedVk(161);
    // getModifierKeyState only accepts Ctrl, Alt and Shift on API 26.
    const winDown=event.metaKey===1||this.hardware.hasPressedVk(91)||this.hardware.hasPressedVk(92);
    let osModStateKnown:boolean=false;
    let osModDown:boolean=false;
    try{
      if(event.getModifierKeyState){
        const osCtrl=!!event.getModifierKeyState(['Ctrl']);
        const osAlt=!!event.getModifierKeyState(['Alt']);
        const osShift=!!event.getModifierKeyState(['Shift']);
        osModStateKnown=true;
        osModDown=osCtrl||osAlt||osShift||event.metaKey===1;
        if(osCtrl){ctrlDown=true;}
        if(osAlt){altDown=true;}
        if(osShift){shiftDown=true;}
      }
    }catch(_){}
    if(!session.macTarget&&shouldInterceptPasteShortcut(pcHost.supported,fromDock,this.externalKeyboard,this.imeFocused,this.keyboard,vk,ctrlDown,altDown,shiftDown,winDown)){
      // An unconsumed pre-IME event can also reach onKeyEvent.
      if(event.type===KeyType.Down&&!this.proxyPasteConsumedV){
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
    if(this.hardware.physicalCaptureExit(event.keyCode)){releaseCapture=true;}
    if(releaseCapture&&event.type===KeyType.Down){
      this.externalKeyboard=false;
      if(fromDock){this.closeKeyboard();}else{this.safeReset();}
      if(session.macTarget&&pcHost.supported&&this.remoteFullscreen){windowPolicy.exitRemoteImmersive();}
      this.hardwareGates();event.stopPropagation();return true;
    }
    if(event.type===KeyType.Down&&vk!==undefined&&isAtomicEditKey(vk)&&
       osModStateKnown&&!osModDown&&this.hardware.hasPressedModifier()){
      this.hardware.releaseStaleModifiers();
    }
    event.stopPropagation();
    this.hardware.key(event.keyCode,event.type===KeyType.Down,event.metaKey);
    return true;
  }
  @State private desktopFileProgress:string='';
  @State private desktopDropEnabled:boolean=false;
  private desktopTransfer:MacDesktopTransfer|undefined=undefined;
  private dismissFilePrompt:(()=>void)|undefined=undefined;
  private dragRoom:number=-1;
  private dragDevice:string='';
  private dragRevision:number=-1;
  private desktopFileAllowed(stagingDrop:boolean=false):boolean{
    return (session.macTarget?this.ownedFilesAvailable():session.windowsClipboardOwner)&&this.clipboardAllowed()&&
      (stagingDrop?session.desktopDropEligible:session.desktopFilesReady)&&
      !this.exitConfirming&&!this.terminalOpen&&!this.directLockFlow&&!this.lockToken;
  }
  private stopDesktopFiles():void{
    if(this.dragRoom>=0){this.leaveFileDrag();}
    if(this.dismissFilePrompt){this.dialog.close();this.dismissFilePrompt();}
    this.desktopTransfer?.cancel();
  }
  private async confirmDesktopFiles(batch:MacFileBatch):Promise<ClipboardPushResult>{
    if(!this.desktopFileAllowed(batch.source==='drop')){return {ok:false,message:'仅支持在线的自有 Windows 或 Mac 控制桌面，请检查文件通道。'};}
    if(this.desktopTransfer||this.dismissFilePrompt){return {ok:false,message:macFileMessage('file_operation_busy')};}
    const room=session.generation,device=session.selected,revision=session.desktopFileRevision;
    const valid=():boolean=>this.desktopFileAllowed()&&room===session.generation&&device===session.selected&&revision===session.desktopFileRevision;
    let names:string[]=[];
    const windows=session.windowsTarget,host=windows?'Windows':'Mac';
    try{names=batchNames(batch,windows);}catch(error){return {ok:false,message:macFileMessage(error instanceof Error?error.message:'mac_file_uri')};}
    const download=batch.source==='copy';
    const destination=download?'保存到应用内接收文件，并写入本机剪贴板':windows?'发送到 Windows 通告的默认下载目录':'发送到 Mac 的 ~/Downloads/ 目录';
    let confirmed=false;
    try{confirmed=await new Promise<boolean>((resolve:(yes:boolean)=>void)=>{
      const cancel=():void=>resolve(false);
      this.dismissFilePrompt=cancel;
      this.showDialog({title:download?'接收 '+host+' 剪贴板文件':batch.source==='drop'?'确认拖拽上传':'粘贴文件到 '+host,
        message:this.desktopName+'\n'+destination+'\n'+names.join('\n')+'\n逐个传输，合计最多 128 MiB。同名不覆盖，失败即停止，已完成文件保留。',
        cancel:cancel,buttons:[{value:'取消',tone:'cancel',action:cancel},{value:'确认传输',tone:'primary',action:()=>resolve(true)}]});
    });}finally{this.dismissFilePrompt=undefined;}
    if(!confirmed||!valid()){return {ok:false,message:'文件传输已取消。'};}
    const transfer=new MacDesktopTransfer(batch,revision,this.getUIContext().getHostContext() as common.UIAbilityContext,
      valid,(command:FilesCommand,stillValid?:()=>boolean)=>{
        const request:AdvancedCommand={op:command.op,event:command.event};
        return room===session.generation&&device===session.selected?
          session.advancedCommand(request,stillValid):Promise.resolve('{"error":"session_changed"}');
      },
      (message:string)=>{this.desktopFileProgress=message;},windows);
    this.desktopTransfer=transfer;this.desktopFileProgress='正在准备文件…';
    try{
      const result=await transfer.run();
      if(download&&valid()){try{this.getUIContext().getPromptAction().showToast({message:result.message,duration:3500});}catch(_){}}
      return result;
    }finally{this.desktopTransfer=undefined;this.desktopFileProgress='';}
  }
  private releaseDragButton():void{
    if(!this.pointer.releaseDragLeft()){this.safeReset(TrackpadEnd.Reset,true);}
    if(this.pointer.pressedCount()===0){this.motionOwner.release('pointer');}
  }
  private enterFileDrag(event:DragEvent):void{
    if(!session.macTarget&&!session.windowsClipboardOwner){return;}
    this.releaseDragButton();
    const accept=this.desktopFileAllowed(true)&&!this.desktopTransfer&&!this.dismissFilePrompt;
    this.dragRoom=accept?session.generation:-1;this.dragDevice=accept?session.selected:'';
    this.dragRevision=accept?session.desktopFileRevision:-1;
    event.dragBehavior=DragBehavior.COPY;
    event.setResult(accept?DragResult.DROP_ENABLED:DragResult.DROP_DISABLED);
  }
  private leaveFileDrag():void{
    const sameRoom=this.dragRoom===session.generation;
    this.dragRoom=-1;this.dragDevice='';this.dragRevision=-1;
    if((session.macTarget||session.windowsTarget)&&sameRoom){this.releaseDragButton();}
  }
  private dropDesktopFiles(event:DragEvent):void{
    if(!session.macTarget&&!session.windowsTarget){return;}
    const valid=this.dragRoom===session.generation&&this.dragDevice===session.selected&&
      this.dragRevision===session.desktopFileRevision&&this.desktopFileAllowed(true);
    this.leaveFileDrag();
    const message=(text:string):void=>{if(this.visible&&!this.exitPending){this.getUIContext().getPromptAction().showToast({message:text,duration:3500});}};
    try{
      if(!valid||this.desktopTransfer||this.dismissFilePrompt){throw Error(valid?'file_operation_busy':'mac_desktop_only');}
      const batch=droppedFiles(event.getData().getRecords());
      event.dragBehavior=DragBehavior.COPY;
      // Accepted into the confirmation UI only. Completion requires FTP ACK.
      event.setResult(DragResult.DRAG_SUCCESSFUL);
      this.confirmDesktopFiles(batch).then((result:ClipboardPushResult)=>message(result.message)).catch(()=>message('无法读取拖入文件，请重新选择。'));
    }catch(error){
      event.setResult(DragResult.DRAG_FAILED);
      message(macFileMessage(error instanceof Error?error.message:'mac_file_uri'));
    }
  }
  private physicalMouse(event:MouseEvent):void {
    if(this.dragRoom>=0&&(session.macTarget||session.windowsTarget)&&event.source===SourceType.Mouse){
      // A canceled external drag may omit DragLeave. Resume ordinary hover on
      // the first unpressed move, including on SDKs without pressedButtons.
      let held=event.button===MouseButton.Left;
      if(deviceInfo.sdkApiVersion>=15){held=event.pressedButtons?.includes(MouseButton.Left)??held;}
      if(event.action===MouseAction.Move&&held&&this.dragRoom===session.generation&&
         this.dragRevision===session.desktopFileRevision){event.stopPropagation();return;}
      this.leaveFileDrag();
      if(event.action===MouseAction.Release&&event.button===MouseButton.Left){event.stopPropagation();return;}
    }
    event.stopPropagation();if(event.source!==SourceType.Mouse||this.mode===TouchMode.Tablet){return;}if(event.action===MouseAction.Move&&!this.motionOwner.permits('pointer')){return;}
    if(event.action===MouseAction.Press){this.focusCanvas();if(this.virtualKeysOn){this.motionOwner.acquire('pointer');}}this.hardwareGates();
    const point=this.physicalPoint(event.x,event.y);
    if(event.action===MouseAction.Press&&point.inside&&!this.keyboard&&this.inputAvailable()){
      this.lastClickY=point.y;this.lastClickAt=Date.now();
    }
    if(pcHost.supported&&event.action===MouseAction.Move&&point.inside&&!this.pcCanvasHovered){this.pcCanvasHovered=true;this.syncRemoteCursor(true);}
    const button=event.button===MouseButton.Left?1:event.button===MouseButton.Right?2:event.button===MouseButton.Middle?4:0;
    this.pointer.mouse(event.action===MouseAction.Press?'down':event.action===MouseAction.Release?'up':'move',button,point.x,point.y,point.inside);if(event.action===MouseAction.Release&&this.pointer.pressedCount()===0){this.motionOwner.release('pointer');}
  }
  private physicalPoint(x:number,y:number):TouchPosition {
    this.touch.presentationOffsetY=this.keyboard?this.videoTransform().y-this.panY:0;
    const point=this.touch.mapPoint(x,y);
    if(usesLocalPointer(this.mode)&&point.inside&&this.inputAvailable()){
      this.touchCursorActive=false;
      this.virtualMouse.x=point.x;
      this.virtualMouse.y=point.y;
    }
    return point;
  }
  private physicalAxis(event:AxisEvent):void {
    if(event.source!==SourceType.Mouse||this.mode===TouchMode.Tablet||event.getPinchAxisScaleValue()>0){return;}this.hardwareGates();
    if(!pcHost.supported){
      if(!this.motionOwner.permits('pointer')){return;}
      const point=this.physicalPoint(event.x,event.y);
      if(!point.inside){return;}
      this.pointer.mouse('move',0,point.x,point.y,true);
    }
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
    if(session.macTarget&&(!session.ownedMacToolsAllowed||this.viewOnly)){return;}
    const key=session.selected;this.safeReset();
    this.showDialog({title:'打开交互终端？',message:this.desktopName+'\n使用当前授权会话向电脑请求终端。仅发送你手动提交的输入，电脑端仍可拒绝。关闭终端可能结束当前shell；输入输出不会保存到日志。',buttons:[{tone:'cancel',value:'取消',action:()=>{}},{tone:'primary',value:'打开终端',action:()=>{if(this.visible&&session.selected===key){this.openTerminal();}}}]});
  }
  private terminalReply(raw:string):void{
    const value=JSON.parse(raw) as TerminalReply;
    this.terminalWaiting=session.macTarget&&value.error==='terminal_channel_not_ready';
    if(value.error){this.terminalStatus=terminalCommandErrorText(value.error,session.macTarget);this.terminalPhase='failed';return;}
    this.terminalPhase=value.phase||'failed';
    this.terminalOutput=(value.output||'').replace(/\u001b\[[0-?]*[ -/]*[@-~]/g,'').replace(/\u001b\][^\u0007]*(?:\u0007|$)/g,'').replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/g,'');
    this.terminalStatus=this.terminalPhase==='open'?'终端已由电脑确认打开；80×24':this.terminalPhase==='opening'?'已请求打开，等待电脑确认':this.terminalPhase==='exited'?'终端已退出':this.terminalPhase==='failed'?(session.macTarget?terminalFailureText(value.errorDetail||'',true):'电脑拒绝、响应无效、超时或发送失败；重新连接电脑后可手动重试。'):'终端已关闭';
  }
  private terminalWaiting:boolean=false;
  private terminalWaitStarted:number=0;
  private async openTerminal():Promise<void>{
    if(session.macTarget&&(!session.ownedMacToolsAllowed||this.viewOnly)){return;}
    if(!this.visible||!session.windowFocused||session.watch||this.centerView.watch||!session.controlOpen||this.exitPending||this.terminalOpen){return;}
    this.terminalWaitStarted=Date.now();
    this.clearActionOverlays();this.terminalOpen=true;this.terminalDraft='';this.terminalOutput='';this.terminalBusy=true;this.syncInputGate();
    const generation=session.generation;try{const raw=await session.terminalCommand({action:'open',confirmed:true});if(this.terminalOpen&&generation===session.generation){this.terminalReply(raw);}}catch(_){this.terminalPhase='failed';this.terminalStatus='无法读取终端响应。';}finally{this.terminalBusy=false;}
    if(this.terminalOpen&&generation===session.generation&&this.visible&&session.windowFocused&&(this.terminalWaiting||this.terminalPhase!=='failed')){this.terminalTimer=setInterval(()=>this.pollTerminal(generation),400);}
  }
  private async pollTerminal(generation:number):Promise<void>{
    if(!this.terminalOpen||!this.visible||this.terminalBusy||this.terminalPolling||generation!==session.generation){return;}this.terminalPolling=true;
    try{
      if(this.terminalWaiting&&Date.now()-this.terminalWaitStarted>=45000){
        this.terminalReply('{"error":"mac_terminal_unavailable"}');
        if(this.terminalTimer>=0){clearInterval(this.terminalTimer);this.terminalTimer=-1;}
        return;
      }
      const request:TerminalCommand=this.terminalWaiting?{action:'open',confirmed:true}:{action:'status'};
      const raw=await session.terminalCommand(request,false,()=>this.terminalOpen&&this.visible&&session.windowFocused&&generation===session.generation);
      if(this.terminalOpen&&generation===session.generation){
        this.terminalReply(raw);
        if(!this.terminalWaiting&&this.terminalPhase==='failed'&&this.terminalTimer>=0){clearInterval(this.terminalTimer);this.terminalTimer=-1;}
      }
    }catch(_){}finally{this.terminalPolling=false;}
  }
  private async terminalSend(text:string,line:boolean=false):Promise<void>{
    if(!this.terminalOpen||this.terminalPhase!=='open'||this.terminalBusy||!this.visible||!text){return;}
    const generation=session.generation;this.terminalBusy=true;
    try{const raw=await session.terminalCommand({action:'write',text:text+(line?'\r':'')});if(this.terminalOpen&&generation===session.generation){const reply=JSON.parse(raw) as TerminalReply;this.terminalReply(raw);if(reply.sent){this.terminalDraft='';}}}catch(_){this.terminalStatus='输入未完成发送；请核对电脑状态，避免重复提交。';}finally{this.terminalBusy=false;}
  }
  private requestTerminalReturn():void{
    if(!this.visible||!this.terminalOpen||this.exitPending){return;}const generation=session.generation;const key=session.selected;
    const valid=():boolean=>this.visible&&this.terminalOpen&&!this.exitPending&&generation===session.generation&&key===session.selected;
    showUiThemeDialog(this.getUIContext(),{title:'离开终端',message:'选择返回位置。这里只分离终端连接；电脑能否跨断线保留会话仍需验证。',buttons:[{tone:'primary',value:'设备列表',action:()=>{if(valid()){this.leave('terminal_return');}}},{tone:'primary',value:'显示远控画面',action:()=>{if(valid()){this.closeTerminal(true);}}}]});
  }
  private closeTerminal(reveal:boolean=false):void{
    if(this.terminalTimer>=0){clearInterval(this.terminalTimer);this.terminalTimer=-1;}
    this.terminalWaiting=false;
    if(this.terminalOpen){session.terminalCommand({action:'detach_selected'},true);}
    this.terminalStatus='终端输入已暂停，已尝试分离连接；返回画面需明确选择。';
    if(reveal){this.terminalOpen=false;}this.terminalDraft='';this.terminalOutput='';this.terminalPhase='closed';this.terminalBusy=false;this.syncInputGate();
  }
  private securityReady():boolean{return this.visible&&session.busy&&session.controlOpen&&session.controlEcho&&!session.isClosing&&session.windowFocused;}
  private requestPrivacy(mode:number,refresh:boolean=false):void{
    if(!this.securityReady()||this.systemActionPending||this.exitPending||this.exitConfirming){return;}
    const sameRoom=refresh?session.macWallpaperScope():undefined;
    if(sameRoom&&(mode!==2||this.viewOnly||this.centerView.watch||!sameRoom())){return;}
    if(session.macTarget&&(session.selected==='assistance'||mode===3)){return;}
    if(mode===1&&this.centerView.privacySupport<1&&!this.centerView.privacyOwned){return;}
    if(mode===3&&this.centerView.privacySupport!==2){return;}
    if(mode===2&&this.centerView.privacySupport<1){return;}
    // Refresh an already active Mac screensaver without changing the saved
    // auto-enable preference. Turning it on still requires confirmation.
    if(refresh&&mode===2&&this.centerView.privacyCurrent===2){
      this.applyPrivacy(2,session.selected,session.generation,false,true).catch(()=>{
        if(sameRoom?.()){this.privacySending=false;this.privacyRecall='Mac 未确认壁纸更新，请重试。';}
      });
      return;
    }
    const key=session.selected;const generation=session.generation;this.systemActionPending=true;this.safeReset();const cancel=()=>{this.systemActionPending=false;};
    const screensaver=session.harmonyDesktop||session.macTarget;
    const exitHint=session.macTarget?'Control + Option + P':'Ctrl + Alt + Shift + Esc';
    this.showDialog({title:mode===1?'关闭防窥？':screensaver?'开启隐私屏保？':mode===2?'开启隐私壁纸？':'关闭电脑物理屏幕？',message:this.desktopName+'\n'+(screensaver?(mode===1?'撤下隐私屏保，电脑下次连接也不再自动开启。':'电脑将显示隐私屏保，本机按 '+exitHint+' 退出。断开时撤下，下次连接自动开启。'):mode===1?'恢复电脑屏幕正常显示。':mode===2?'远程画面继续显示，电脑本地屏幕将显示所选隐私壁纸。':'电脑本地屏幕将关闭，断开后由被控端负责恢复。若远程画面中断，请改选“隐私壁纸”。'),cancel:cancel,buttons:[{tone:'cancel',value:'取消',action:cancel},{tone:'primary',value:'确认',action:async()=>{
      if(this.securityReady()&&!this.exitPending&&session.selected===key&&session.generation===generation&&session.windowFocused&&
        (!sameRoom||(!this.viewOnly&&!this.centerView.watch&&sameRoom()))){
        await this.applyPrivacy(mode,key,generation,true);
      }
      cancel();
    }}]});
  }
  private async applyPrivacy(mode:number,key:string,generation:number,manual:boolean,wallpaperRefresh:boolean=false):Promise<void>{
    const requestId=++this.privacyRequestId;
    this.privacySending=true;
    const sent=await center.apply({kind:'privacy',value:mode,confirmed:true},mode===1?'关闭':(session.harmonyDesktop||session.macTarget)?'隐私屏保':mode===2?'隐私壁纸':'关闭物理屏幕');
    if(requestId===this.privacyRequestId){this.privacySending=false;}
    if(requestId!==this.privacyRequestId||session.selected!==key||session.generation!==generation||session.isClosing){return;}
    if(!sent){this.privacyRecall=wallpaperRefresh?'Mac 未确认壁纸更新，请重试。':manual?'请求未发送，记忆未更改':'恢复请求未发送';return;}
    this.privacyRestoreGeneration=generation;
    if(session.harmonyDesktop){this.privacyRecall='';return;}
    if(manual){
      this.privacyReadGeneration=generation;
      this.privacyRetryAt=0;
      this.privacyRecall='正在保存防窥选择';
      this.preferences?.saveDevicePrivacy(key,mode===1?0:mode).then((saved:boolean)=>{
        if(requestId!==this.privacyRequestId||session.selected!==key||session.generation!==generation){return;}
        this.privacyRecall=!saved?'本机保存失败':mode===1?'已清除记忆':mode===3?'已记住关闭物理屏幕':(session.harmonyDesktop||session.macTarget)?'已记住隐私屏保':'已记住隐私壁纸';
      }).catch(()=>{});
    }else{this.privacyRecall=wallpaperRefresh?'已请求更新壁纸，请查看 Mac 屏保。':'已请求恢复，等待电脑确认';}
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
      this.privacyRecall=this.privacyRemembered===3?(session.macTarget?'本机记忆的关闭物理屏幕不适用于 Mac':'上次选择关闭物理屏幕'):this.privacyRemembered===2?((session.harmonyDesktop||session.macTarget)?'上次选择隐私屏保':'上次选择隐私壁纸'):'本机没有防窥记忆';
    }
    const mode=this.privacyRemembered;
    if(mode!==2&&mode!==3){return;}
    if(session.macTarget&&(session.selected==='assistance'||mode===3)){return;}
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
    const screensaver=session.harmonyDesktop||session.macTarget;
    const mode=this.centerView.privacyCurrent;return (this.centerView.privacyErrorCode?'防窥切换失败（错误码 '+this.centerView.privacyErrorCode+'）；':this.centerView.privacyError?displayErrorText(this.centerView.privacyError):'')+(mode===1?'防窥已关闭':mode===2?(screensaver?'隐私屏保已开启':'隐私壁纸已开启'):mode===3?(session.macTarget?'电脑报告了 Mac 不支持的状态':session.harmonyDesktop?'隐私屏保已开启':'物理屏幕已关闭'):'正在读取防窥状态')+(this.privacyRecall?' · '+this.privacyRecall:'');
  }
  private notifyMacRejection(view:ControlView):void{
    if(!session.macTarget||!this.visible||!view.reportRevision||view.reportRevision===this.centerView.reportRevision){return;}
    const action=view.reportAction;
    const label=action===9?'重启':action===12?'关机':[14,16,18].includes(action)?'声音设置':action===4?'启动应用':'操作';
    const message='Mac 报告'+label+'失败，请检查电脑状态。';
    if(action===9||action===12){this.systemActionText=message;}
    try{this.getUIContext().getPromptAction().showToast({message:message});}catch(_){}
  }
  private lockRoleAllowed():boolean{return !(session.watch||this.viewOnly||this.centerView.watch||session.selected==='assistance');}
  private requestSystemAction(kind:RemoteSystemAction):void {
    if(!this.securityReady()||this.exitPending||this.exitConfirming||this.systemActionPending){return;}
    if(!this.lockRoleAllowed()){return;}
    if(session.macTarget&&kind!=='lock_now'&&!session.ownedMacToolsAllowed){return;}
    const selected=session.selected;const generation=session.generation;const name=this.desktopName;const label=systemActionLabel(kind);
    const note=session.macTarget?'请在 Mac 上确认执行结果。发送失败时可继续控制桌面。':'通过专用协议发送，Windows 执行兼容性尚待验证。';
    this.safeReset();this.systemActionPending=true;
    const cancel=()=>{this.systemActionPending=false;};
    this.showDialog({title:label+'？',message:name+'\n'+(kind==='lock_now'?'电脑将进入锁定状态，需要在电脑端解锁。':'此操作会中断会话，未保存的工作可能丢失。')+'\n'+note,cancel:cancel,
      buttons:[{tone:'cancel',value:'取消',action:cancel},{tone:kind==='lock_now'?'primary':'danger',value:label,action:async()=>{
        if(!this.securityReady()||!this.lockRoleAllowed()||(session.macTarget&&kind!=='lock_now'&&!session.ownedMacToolsAllowed)||this.exitPending||session.selected!==selected||session.generation!==generation){cancel();return;}
        this.systemActionText='正在发送'+label+'…';
        try{const raw=await session.setting({kind:kind,confirmed:true});if(this.visible&&session.selected===selected&&session.generation===generation){this.systemActionText=label+'：'+systemActionResult(raw);}}
        catch(_){this.systemActionText='发送结果不可用，请观察电脑状态。';}
        this.systemActionPending=false;
      }}]});
  }
  private showDesktop():void {
    if(session.macTarget){return;}
    if(!this.inputAvailable()){return;}this.clearActionOverlays();
    this.dispatchInput([{action:'kbd_press',key:91},{action:'kbd_press',key:68},{action:'kbd_release',key:68},{action:'kbd_release',key:91}]);
  }
  private switchWindow():void {
    if(!this.inputAvailable()){return;}this.clearActionOverlays();
    if(session.macTarget){this.combo([91],9,'Cmd+Tab');return;}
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
  private macSuperAllowed():boolean {
    return session.ownedMacToolsAllowed&&!session.watch&&!this.viewOnly&&!session.multiMode&&
      this.centerView.display?.screens.filter((s:ScreenRow)=>s.screenType===0&&s.primary).length===1;
  }
  private visibleScreenRows():ScreenRow[] {
    const rows=this.centerView.display?.screens||[];
    return session.macTarget?macScreenRows(rows).filter((s:ScreenRow)=>session.selected==='assistance'?s.screenType===0:s.screenType!==2||this.macSuperAllowed()):rows;
  }
  private monitorPanelStatus():string {
    const display=this.centerView.display;
    if(this.screenBusy){return '正在发送切屏请求';}
    if(this.superScreenBusy||superScreenPending(display)){return superScreenStatus(display);}
    if(display?.screenFallback){return displayStatus(display);}
    if(this.monitorRequestError){return this.monitorRequestError;}
    if(!display?.inventoryReceived||display.displayPending||display.displayError){return this.centerView.displayText;}
    if(display.changeKind==='switch'&&!this.hasFrame){return '正在接收所选显示器画面';}
    const rows=this.visibleScreenRows();
    if(rows.length===0){return '电脑未报告可用的显示器';}
    if(rows.length===1){return session.macTarget?'电脑当前只有一块物理显示器':'电脑当前只有一块显示器';}
    return display.switchCommandSupported?'':'当前连接暂不支持切换显示器';
  }
  private monitorSelectionAvailable():boolean {
    if(session.macTarget&&session.selected==='assistance'){return false;}
    return !this.virtualScreenBusy&&!this.centerView.display?.virtualDisplay?.pending&&this.visible&&!this.exitPending&&!this.exitConfirming&&!this.screenBusy&&!this.superScreenBusy&&session.hasEstablishedVideo&&session.controlOpen&&!this.directLockFlow&&!this.lockToken&&!!this.centerView.display?.inventoryReceived&&!!this.centerView.display?.switchCommandSupported&&!this.centerView.display?.displayPending&&!superScreenPending(this.centerView.display);
  }
  private localViewportSize():ScreenSize {
    const ui=this.getUIContext();
    return {width:ui.vp2px(this.viewportW),height:ui.vp2px(this.viewportH)};
  }
  private displayModeAvailable():boolean {return !this.virtualScreenBusy&&!this.centerView.display?.virtualDisplay?.pending&&!(session.macTarget&&(session.selected==='assistance'||session.multiMode||this.centerView.display?.basicInputOnly))&&this.controlEnabled&&!this.exitPending&&!this.screenBusy&&!this.displayModeBusy&&!this.superScreenBusy&&!superScreenPending(this.centerView.display)&&!!this.centerView.display?.inventoryReceived;}
  // Reconnect recovery: the host keeps its previous session state but the new
  // CONTROL session starts with no settings, so replay the remembered custom
  // bitrate once, and restore a remembered super-screen DPI if it drifted.
  // Both are idempotent per session.generation.
  private restoreReconnectState():void{
    if(session.macTarget){this.followSuperScreen();return;}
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
    // The regular session samples keep arriving even after the entry refresh timers expire.
    this.followSuperScreen();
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
  private observeDisplayMode(display:DisplayState|undefined):void{
    const mode=display?.displayMode;
    if(!this.displayModeSeq||!mode||mode.seq!==this.displayModeSeq||typeof mode.ack!=='boolean'){return;}
    const codes=mode.errorCodes&&mode.errorCodes.length>0?'（错误码 '+mode.errorCodes.join(',')+'）':'';
    if(mode.ack){
      this.displayModeStatus=session.macTarget?(mode.dpiScale?'Mac 已接受缩放设置。':'电脑已接受所选分辨率档位。'):'电脑已接受显示设置。';
    }else{
      this.displayModeStatus=session.macTarget?(mode.dpiScale?'Mac 拒绝了缩放设置'+codes+'。':'电脑拒绝了该分辨率档位'+codes+'，已保持原分辨率。'):'电脑拒绝了显示设置'+codes+'。';
    }
    this.displayModeSeq=0;
  }
  private async applyDisplayMode(request:DisplayModeRequestPayload):Promise<void>{
    if(this.displayModeBusy||!this.displayModeAvailable()){return;}
    if(session.macTarget&&session.selected==='assistance'){return;}
    if(session.macTarget&&typeof request.dpiScale==='number'){
      const screen=this.centerView.display?.screens.find((s:ScreenRow)=>s.id===request.screenId);
      if(!session.ownedMacToolsAllowed||!screen?.dpiScale?.dpis?.includes(request.dpiScale)){
        this.displayModeStatus='请选择 Mac 已公布的缩放档位。';return;
      }
    }
    if(session.macTarget&&typeof request.resolutionType==='number'&&request.resolutionType!==4){
      this.displayModeStatus='Mac 仅支持电脑已公布的分辨率档位。';
      return;
    }
    const generation=session.generation;
    this.displayModeSeq=0;
    this.displayModeBusy=true;
    try{
      const ok=await this.advanced.setDisplayMode(request);
      if(!this.visible||session.generation!==generation){return;}
      this.displayModeStatus=this.advanced.view.displayModeText;
      if(ok){
        const seq=this.advanced.lastDisplayModeSeq;this.displayModeSeq=seq;
        if(session.macTarget&&seq){
          setTimeout(()=>{if(this.visible&&session.generation===generation&&this.displayModeSeq===seq){
            this.displayModeStatus='Mac 尚未确认显示设置，请检查当前画面后再试。';
          }},12000);
        }
        if(!session.macTarget&&typeof request.dpiScale==='number'&&this.preferences){
          const target=this.centerView.display?.screens.find((s:ScreenRow)=>s.id===request.screenId);
          // Inventory updates can briefly omit screenType while the super
          // screen is being created. The active selected screen is still the
          // authoritative target during that transition.
          const superScreenTarget=target&&(target.screenType===2||
            (this.centerView.display?.superScreenActive===true&&this.centerView.display?.selectedScreen===target.id));
          if(superScreenTarget){this.preferences.saveSuperScreenDpi(request.dpiScale);}
        }
        const refreshNow=():void=>{
          if(!this.visible||session.generation!==generation||this.advanced.lastDisplayModeSeq!==seq){return;}
          this.advanced.refresh().then(()=>{
            const r=this.advanced.view.controls;
            if(r&&this.visible&&session.generation===generation&&this.advanced.lastDisplayModeSeq===seq){const value=snapshotView(this.centerView);value.display=r;this.centerView=value;this.observeDisplayMode(r);}
          }).catch(()=>{});
        };
        await this.advanced.refresh();
        const next=this.advanced.view.controls;
        if(next&&this.visible&&session.generation===generation){const value=snapshotView(this.centerView);value.display=next;this.centerView=value;this.observeDisplayMode(next);}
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
    if(session.macTarget){
      if(option.resolutionType!==4){return;}
      const width=option.width||0;
      const height=option.height||0;
      const logicalWidth=option.logicalWidth||0;
      const logicalHeight=option.logicalHeight||0;
      if(width<=0||height<=0||logicalWidth<=0||logicalHeight<=0){
        this.displayModeStatus='电脑未公布该档位的逻辑尺寸，已保持原分辨率。';
        return;
      }
      this.showDialog({title:'切换 Mac 显示器分辨率？',message:this.desktopName+'\n将切换到 '+width+' × '+height+'（逻辑 '+logicalWidth+' × '+logicalHeight+'）。若电脑拒绝或未公布该档位，将保持原分辨率。',buttons:[{tone:'cancel',value:'取消',action:()=>{}},{tone:'primary',value:'确认切换',action:()=>{this.applyDisplayMode({screenId:screen.id,resolutionType:4,width:width,height:height,logicalWidth:logicalWidth,logicalHeight:logicalHeight});}}]});
      return;
    }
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
    if(session.macTarget&&(!session.ownedMacToolsAllowed||!screen.dpiScale?.dpis?.includes(option.value))){
      this.displayModeStatus='请选择 Mac 已公布的缩放档位。';return;
    }
    this.applyDisplayMode({screenId:screen.id,dpiScale:option.value});
  }
  private superScreenBlockedReason(enter:boolean = !superScreenActive(this.centerView.display)):string {
    const display=this.centerView.display;
    if(session.macTarget){
      if(!session.ownedMacToolsAllowed||this.viewOnly||session.watch){return '请在自有 Mac 的操作会话中切换超级屏。';}
      if(enter&&display?.screens.filter((s:ScreenRow)=>s.screenType===0&&s.primary).length!==1){return 'Mac 未报告唯一物理主屏，无法安全切换超级屏。';}
    }
    // A terminal switch can revoke firstFrame. Only the native-approved exit
    // may run without a usable frame. The input and display-mode gates stay shut.
    const exitOnly=session.macTarget&&!enter&&display?.superScreenExitOnly===true&&superScreenActive(display)&&
      session.controlOpen&&session.hasEstablishedVideo&&session.appForeground&&this.visible&&!this.directLockFlow;
    if(!this.controlEnabled&&!exitOnly){return '正在等待可操作的远程画面，暂时无法切换超级屏。';}
    if(this.exitPending||this.exitConfirming){return '正在退出会话，暂不可用。';}
    if(session.multiMode){return '独立窗口模式暂不支持超级屏。';}
    if(this.screenBusy){return '正在切换显示器，请稍候再操作超级屏。';}
    if(this.displayModeBusy){return '正在应用显示设置，请稍候再操作超级屏。';}
    if(this.virtualScreenBusy||display?.virtualDisplay?.pending){return '正在处理普通虚拟屏请求，请稍候。';}
    if(this.superScreenBusy){return '正在切换超级屏，请稍候。';}
    if(!display?.inventoryReceived){return '电脑未报告可用显示器能力，无法使用超级屏。';}
    if((enter||!session.macTarget)&&!display?.switchCommandSupported){return '当前连接暂不支持切换显示器，超级屏不可用。';}
    if(display?.displayPending){return '正在切换显示器，请稍候再操作超级屏。';}
    if(superScreenPending(display)){return superScreenStatus(display);}
    return '';
  }
  private superScreenAvailable(enter?:boolean):boolean {
    return this.superScreenBlockedReason(enter).length===0;
  }
  private syncAdvancedDisplay():void {
    const next=this.advanced.view.controls;
    if(next&&this.visible){
      const value=snapshotView(this.centerView);value.display=next;this.centerView=value;
      if(!this.superScreenBusy&&next.superScreen&&next.superScreen.state!=='pending'){
        this.superScreenText='';
        this.followSuperScreen();
      }
    }
  }
  private followSuperScreen():void {
    if(session.macTarget&&(!session.ownedMacToolsAllowed||this.viewOnly||session.watch)){this.superScreenFollow=undefined;return;}
    const follow=this.superScreenFollow;
    if(!follow){return;}
    const display=this.centerView.display;
    const reply=display?.superScreen;
    if(session.generation!==follow.generation||session.multiMode||this.exitPending||Date.now()>=follow.until||
      (reply?.seq===follow.seq&&reply.state==='error')){
      this.superScreenFollow=undefined;
      return;
    }
    // Enter acknowledges creation, not capture. The previous screen may already be
    // removed, so firstFrame/controlEnabled can be false until switch_screen succeeds.
    if(!display||reply?.seq!==follow.seq||reply.enter!==follow.enter||reply.state!=='ok'||
      display.inventoryGeneration<=follow.inventory||this.displayModeBusy||!session.appForeground||
      !this.monitorSelectionAvailable()){return;}
    const targets=display.screens.filter((screen:ScreenRow)=>screen.screenType===2);
    if(!follow.enter){
      // Leave host restoration alone unless the removed capture still blocks input
      // and the host explicitly reports the original screen as current again.
      if(targets.length!==0){return;}
      this.superScreenFollow=undefined;
      const origin=this.superScreenOrigin;
      this.superScreenOrigin=undefined;
      if(origin&&display.requestedScreen===origin.target&&display.inputBlocked&&display.displayError==='screen_removed'&&
        display.currentReported===origin.original){this.switchScreen(origin.original);}
      return;
    }
    if(targets.length!==1){return;}
    this.superScreenFollow=undefined;
    if(session.macTarget&&display.screens.filter((s:ScreenRow)=>s.screenType===0&&s.primary).length!==1){return;}
    const id=targets[0].id;
    if(!session.macTarget&&display.selectedScreen===id&&!display.inputBlocked){return;}
    console.info('[super_screen] auto_switch seq='+follow.seq+' screen='+id);
    this.switchScreen(id,follow.selectedBefore);
  }
  private async applySuperScreen(enter:boolean):Promise<void>{
    if(this.superScreenBusy||!this.superScreenAvailable(enter)){return;}
    const generation=session.generation;
    const inventory=this.centerView.display?.inventoryGeneration??0;
    const selected=this.centerView.display?.selectedScreen;
    const origin=this.superScreenOrigin;
    const returning=origin?.generation===generation&&origin.target===selected;
    this.superScreenFollow=undefined;
    if(enter){this.superScreenOrigin=undefined;}
    this.superScreenBusy=true;
    this.superScreenText=enter?'正在发送进入超级屏请求…':'正在发送退出超级屏请求…';
    try{
      const preferredDpi=enter&&!session.macTarget&&this.preferences?this.preferences.loadSuperScreenDpi():0;
      const next=await this.advanced.setSuperScreen(enter,preferredDpi>0?preferredDpi:undefined);
      if(!this.visible||session.generation!==generation){return;}
      if(next){const value=snapshotView(this.centerView);value.display=next;this.centerView=value;}
      this.superScreenText=this.advanced.view.superScreenText||superScreenStatus(this.centerView.display);
      if(session.macTarget&&!next){
        try{this.getUIContext().getPromptAction().showToast({message:this.superScreenText});}catch(_){}
      }
      const diag=next?.superScreen;
      console.info('[super_screen] enter='+enter+' error='+(diag&&diag.error?diag.error:'')+' errorCode='+(diag&&typeof diag.errorCode==='number'?diag.errorCode:'')+' state='+(diag&&diag.state?diag.state:'')+' active='+superScreenActive(this.centerView.display));
      if(next&&!next.error){
        // Native ACK timeout is 12 s. Allow a few more samples for the new inventory.
        if((enter||(!session.macTarget&&returning))&&diag?.enter===enter&&typeof diag.seq==='number'&&diag.state!=='error'){
          this.superScreenFollow={generation:generation,seq:diag.seq,inventory:inventory,until:Date.now()+15000,
            enter:enter,selectedBefore:selected??undefined};
        }
        await this.advanced.refresh();this.syncAdvancedDisplay();
        this.superScreenText=this.advanced.view.superScreenText||this.superScreenText;
        setTimeout(()=>{if(this.visible&&session.generation===generation){this.advanced.refresh().then(()=>{this.syncAdvancedDisplay();this.superScreenText=this.advanced.view.superScreenText||this.superScreenText;}).catch(()=>{});}},900);
        setTimeout(()=>{if(this.visible&&session.generation===generation){this.advanced.refresh().then(()=>{this.syncAdvancedDisplay();this.superScreenText=this.advanced.view.superScreenText||this.superScreenText;}).catch(()=>{});}},2600);
      }
    }finally{
      this.superScreenBusy=false;
      this.followSuperScreen();
    }
  }
  private confirmSuperScreen(enter:boolean):void{
    const reason=this.superScreenBlockedReason(enter);
    if(reason.length>0){
      this.superScreenText=reason;
      console.info('[super_screen] blocked enter='+enter+' reason='+reason);
      return;
    }
    const key=session.selected;const generation=session.generation;
    const title=enter?'确定要使用「超级屏」吗？':'确定要退出「超级屏」吗？';
    const message=session.macTarget?this.desktopName+'\nMac 实验性功能。'+(enter?'请求创建并切换到超级屏。':'请求退出超级屏。')+
      '画面可能短暂中断。切屏失败时将尝试恢复物理主屏。':enter?
      '畅享高分辨率、高帧率，所有内容将适配显示至「超级屏」，同时关闭被控端显示屏。'
      :this.desktopName+'\n将关闭「超级屏」并恢复被控端原有显示屏，画面可能短暂中断。请勿在切换中重复操作。';
    this.showDialog({title:title,message:message,
      buttons:[{tone:'primary',value:'确定',action:()=>{
        if(this.superScreenAvailable(enter)&&session.selected===key&&session.generation===generation){this.applySuperScreen(enter);}
      }},
      {tone:'cancel',value:'取消',action:()=>{}}]});
  }
  private ownedFilesAvailable():boolean {
    return session.ownedMacToolsAllowed && !session.watch && !this.watching() && !this.viewOnly && !session.assistancePending && session.selected!=='assistance' && session.selected.length>0;
  }
  private macVirtualAvailable():boolean {
    const display=this.centerView.display;
    return session.macTarget && this.ownedFilesAvailable() && !session.multiMode && this.controlEnabled && this.visible &&
      !this.exitPending && !this.exitConfirming && !this.screenBusy && !this.virtualScreenBusy &&
      !this.displayModeBusy && !this.superScreenBusy && !superScreenPending(display) &&
      !!display?.inventoryReceived && !display.basicInputOnly && !display.virtualDisplay?.pending && !display?.displayPending && !display?.inputBlocked && !superScreenActive(display);
  }
  private macVirtualBlockedReason():string {
    if(!session.macTarget){return '';}
    if(!this.ownedFilesAvailable()){return '仅自有同账号普通桌面可创建或删除 Mac 普通虚拟屏，协助或观看模式不可用。';}
    if(this.virtualScreenBusy){return this.virtualScreenStatusText||'正在处理普通虚拟屏请求，请稍候…';}
    if(superScreenPending(this.centerView.display)||superScreenActive(this.centerView.display)){return '超级屏启用期间不能操作普通虚拟屏。';}
    return '';
  }
  private confirmCreateMacVirtualScreen():void {
    if(!this.macVirtualAvailable()){this.virtualScreenStatusText=this.macVirtualBlockedReason();return;}
    const key=session.selected;const generation=session.generation;
    this.showDialog({title:'创建 Mac 普通虚拟屏？',message:'将在被控 Mac 上新建 1 块普通虚拟屏（1920×1080，screenType=1）。\n'+MAC_VIRTUAL_SCREEN_HINT+'。\n创建后可在显示器列表手动切换；若 Mac 拒绝或超时仅提示，不影响当前桌面。',buttons:[
      {tone:'primary',value:'创建',action:()=>{if(this.macVirtualAvailable()&&session.selected===key&&session.generation===generation){this.applyMacVirtualScreen(true);}}},
      {tone:'cancel',value:'取消',action:()=>{}}
    ]});
  }
  private confirmDeleteMacVirtualScreen(id:number):void {
    const screen=this.centerView.display?.screens.find((s:ScreenRow)=>s.id===id);
    if(!macOrdinaryVirtualScreen(screen)){this.virtualScreenStatusText=virtualDisplayErrorText('virtual_display_target_not_ordinary');return;}
    if(!this.macVirtualAvailable()){this.virtualScreenStatusText=this.macVirtualBlockedReason();return;}
    const isCurrent=this.centerView.display?.selectedScreen===id||this.centerView.display?.requestedScreen===id;
    const count=this.centerView.display?.screens.filter((s:ScreenRow)=>s.screenType===0&&s.primary).length||0;
    if(isCurrent&&count!==1){this.virtualScreenStatusText=virtualDisplayErrorText('virtual_display_physical_required');return;}
    const key=session.selected;const generation=session.generation;
    const inventory=this.centerView.display?.inventoryGeneration;
    const extra=isCurrent?'\n注意：这是当前所在屏幕，删除后会自动回退到唯一物理主屏；在新映射和首帧确认前输入将保持阻塞。':'\n删除操作不会影响物理屏或超级屏。';
    this.showDialog({title:'删除 Mac 普通虚拟屏？',message:(screen?.name||('显示器 '+id))+'\n'+extra+'\n若 Mac 拒绝或超时仅显示提示，不会中断桌面连接。',buttons:[
      {tone:'primary',value:'删除',action:()=>{if(this.macVirtualAvailable()&&session.selected===key&&session.generation===generation){
        if(this.centerView.display?.inventoryGeneration!==inventory){this.virtualScreenStatusText='显示器列表已更新，请重新选择要删除的普通虚拟屏。';return;}
        this.applyMacVirtualScreen(false,id);
      }}},
      {tone:'cancel',value:'取消',action:()=>{}}
    ]});
  }
  private async applyMacVirtualScreen(create:boolean,id?:number):Promise<void> {
    if(this.virtualScreenBusy||!this.macVirtualAvailable()){return;}
    const generation=session.generation;
    let seq=0;
    this.virtualScreenBusy=true;
    this.virtualScreenStatusText=create?'正在创建普通虚拟屏，等待 Mac 确认…':'正在删除普通虚拟屏，等待 Mac 确认…';
    const applySnapshot=():void=>{
      const next=this.advanced.view.controls;
      if(next&&this.visible&&session.generation===generation){const value=snapshotView(this.centerView);value.display=next;value.displayText=displayStatus(next);this.centerView=value;}
    };
    const checkSettled=():boolean=>{
      applySnapshot();
      const display=this.centerView.display;
      const reply=display?.virtualDisplay;
      if(!display||!reply||!seq||reply.seq!==seq||reply.create!==create){return false;}
      if(reply.state==='error'){this.virtualScreenStatusText=virtualDisplayStatus(display);return true;}
      if(reply.pending||reply.state!=='ok'||!display.inventoryReceived){return false;}
      if(create){
        const added=display.screens.find((s:ScreenRow)=>s.id===reply.screenId&&s.screenType===1);
        if(!added){return false;}
        this.virtualScreenStatusText='普通虚拟屏已创建，可在上方切换查看。';
      }else{
        if(reply.screenId!==id||display.screens.some((s:ScreenRow)=>s.id===id)){return false;}
        if(display.inputBlocked){
          this.virtualScreenStatusText='正在回退到物理主屏，等待新映射与首帧确认…';return false;
        }
        this.virtualScreenStatusText='普通虚拟屏已删除，当前桌面控制已恢复。';
      }
      return true;
    };
    try{
      const sent=await this.advanced.virtualScreen(create,id,this.centerView.display?.inventoryGeneration);
      if(!this.visible||session.generation!==generation){return;}
      if(!sent){
        this.virtualScreenStatusText=this.advanced.view.virtualScreenText||virtualDisplayErrorText('display_send_incomplete');
        try{await this.advanced.refresh();applySnapshot();}catch(_){}
        return;
      }
      this.virtualScreenStatusText=this.advanced.view.virtualScreenText||this.virtualScreenStatusText;
      seq=this.advanced.lastVirtualScreenSeq;
      if(checkSettled()||await this.pollMacVirtualSettled(checkSettled,generation)){return;}
      this.virtualScreenStatusText=this.centerView.display?.inputBlocked?'尚未确认新的显示映射与画面，请手动重选物理主屏。':virtualDisplayErrorText('virtual_display_timeout');
    }catch(_){
      if(this.visible&&session.generation===generation){this.virtualScreenStatusText='普通虚拟屏操作未完成，当前桌面控制不受影响。';}
    }finally{
      this.virtualScreenBusy=false;
      if(session.generation!==generation){this.virtualScreenStatusText='';}
    }
  }
  private async pollMacVirtualSettled(done:()=>boolean,generation:number):Promise<boolean>{
    // Native RPC timeout is 20 s. A disappearing active screen may then need a new frame.
    const until=Date.now()+34000;
    while(Date.now()<until){
      await new Promise<void>((resolve)=>{setTimeout(()=>resolve(),1000);});
      if(!this.visible||session.generation!==generation||this.exitPending){return true;}
      try{await this.advanced.refresh();}catch(_){}
      if(!this.visible||session.generation!==generation||this.exitPending){return true;}
      if(done()){return true;}
    }
    return false;
  }
  private stepScreen(step:number):void {    if(this.exitPending||this.exitConfirming||this.screenBusy||!this.monitorSelectionAvailable()){return;}
    const id=adjacentScreen(this.centerView.display,step,session.macTarget,this.macSuperAllowed(),session.selected!=='assistance');
    if(id===undefined){return;}
    this.switchScreen(id);
  }
  private openScreenWindow(id:number):void {if(!session.multiMode){return;}const context=this.getUIContext().getHostContext() as common.UIAbilityContext;detached.open(context,id).then((ok:boolean)=>{if(!ok){this.getUIContext().getPromptAction().showToast({message:'无法打开显示器窗口',duration:2000});}}).catch((error:Error)=>{this.getUIContext().getPromptAction().showToast({message:error.message||'无法打开显示器窗口',duration:2000});});}
  private dragScreenEnd(id:number,event:GestureEvent):void {const finger=event.fingerList?.[0];if(!finger||Math.abs(event.offsetX)+Math.abs(event.offsetY)<24){return;}if(Math.abs(event.offsetY)>=56||!windowPolicy.containsDisplayPoint(finger.displayX,finger.displayY)){this.openScreenWindow(id);}}
  private async switchScreen(id:number,superScreenOriginal?:number):Promise<void> {
    const targetScreen=this.centerView.display?.screens.find((s:ScreenRow)=>s.id===id);
    if(!this.monitorSelectionAvailable()||!targetScreen){return;}
    if(session.macTarget&&(!isMacSupportedScreen(targetScreen)||(targetScreen.screenType===2&&
      (!session.ownedMacToolsAllowed||session.watch||this.viewOnly||session.multiMode||
      this.centerView.display?.screens.filter((s:ScreenRow)=>s.screenType===0&&s.primary).length!==1)))){
      this.monitorRequestError='Mac 超级屏需要自有操作会话及唯一物理主屏。';
      return;
    }
    this.superScreenFollow=undefined;
    this.superScreenOrigin=undefined;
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
        if(superScreenOriginal!==undefined){
          this.superScreenOrigin={generation:generation,original:superScreenOriginal,target:id};
        }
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
  private confirmedPlatform:DesktopPlatform|undefined=undefined;
  private initialTool:string='';
  private lockToken:string='';
  private lockGeneration:number=-1;
  private directLockStarted:boolean=false;
  @State private directLockFlow:boolean=false;
  @State private ownedDesktop:boolean=false;
  private async applyDirectLock():Promise<void>{
    if(session.macTarget){return;}
    if(!this.lockToken||this.directLockStarted||!this.visible||this.exitPending||!session.controlOpen||!session.controlEcho){return;}
    if(!deviceLockRequest.consume(this.lockToken,session.selected,this.lockGeneration)){this.lockToken='';return;}
    this.directLockStarted=true;const key=session.selected;const generation=this.lockGeneration;
    const raw=await session.setting({kind:'lock_now',confirmed:true});
    if(this.visible&&!this.exitPending&&generation===session.generation&&session.selected===key){deviceLockRequest.finish(key,'立即锁屏：'+systemActionResult(raw));this.lockToken='';this.leave('lock_screen');}
  }
  private launchingApp:boolean=false;
  private async launchPinned(id:string):Promise<void> {
    if((session.macTarget&&!this.ownedFilesAvailable())||this.launchingApp||session.watch||!this.visible||!session.controlOpen){return;}
    if(this.toolsOpen){this.clearActionOverlays();}
    const epoch=session.generation;const device=session.selected;
    const valid=():boolean=>this.visible&&!this.exitPending&&session.busy&&!session.isClosing&&session.windowFocused&&!session.watch&&(!session.macTarget||this.ownedFilesAvailable())&&session.generation===epoch&&session.selected===device;
    this.launchingApp=true;
    try{const message=await launchSelectedApp(id,valid);if(valid()){this.getUIContext().getPromptAction().showToast({message:message});}}
    finally{this.launchingApp=false;}
  }
  private applyInitialTool():void {
    if(!this.initialTool||!this.controlEnabled||!this.visible||this.exitPending){return;}
    const tool=this.initialTool;
    this.initialTool='';
    if(session.macTarget&&tool!=='watch'&&!((tool==='files'||/^app-[a-f0-9]{64}$/.test(tool))&&this.ownedFilesAvailable())){return;}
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
    this.confirmedPlatform={macTarget:session.macTarget,harmonyHost:session.harmonyDesktop};
    if (!pcHost.supported && this.ownedDesktop) { session.setMobileDesktopRoute(route.deviceKey); }
    // Gate keyboard and pointer dispatch before the first frame can enable input.
    const startWatching=this.initialTool==='watch'||this.initialTool==='lock_now';
    if(startWatching){session.watch=true;}
    session.setDirectLockIntent(this.initialTool==='lock_now');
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
    const expected:DesktopPlatform|undefined=recovery??this.confirmedPlatform;
    if(!expected||(this.confirmedPlatform&&(expected.macTarget!==this.confirmedPlatform.macTarget||
      expected.harmonyHost!==this.confirmedPlatform.harmonyHost))){
      if(recovery){session.finishMobileDesktopReturn(recovery);}
      this.failureText='device_selection_changed';this.signalText='请返回设备列表重新确认';return;
    }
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
    this.retrying=true;this.recordMask();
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
      if(!await client.refreshDevices()||!canSelect()||!await session.select(key,name,canSelect,expected)){
        if(canSelect()){
          const changed=session.lastFailure==='device_selection_changed';
          this.failureText=changed?'device_selection_changed':'device_unavailable';
          this.signalText=changed?'设备平台已变化，请返回设备列表重新确认':'当前无法连接这台设备，请重试。';
        }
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
      if(revision===this.retryRevision){this.retrying=false;this.recordMask();this.maybeResumeMobileDesktop();}
    }
  }
  private retrySingleWindow():Promise<void>{return this.retryDesktop(true);}
  private retrySeparateWindows():Promise<void>{
    if(session.macTarget&&(!this.ownedFilesAvailable()||!pcHost.supported||!this.centerView.display?.switchCommandSupported)){return Promise.resolve();}
    return this.retryDesktop(false,false,true);
  }
  private switchingDisplay():boolean {
    const display=this.centerView.display;
    return pcHost.supported&&session.hasEstablishedVideo&&!this.hasFrame&&!this.failureText&&!this.directLockFlow&&
      !display?.displayError&&(this.screenBusy||display?.displayPending===true||!!display?.changeKind)&&
      !(session.primaryScreenId<0&&detached.hasPane()&&!this.screenBusy);
  }
  private waitingMask():boolean {
    return !this.switchingDisplay()&&((!this.hasFrame&&!session.readOnlyFrameRendered)||this.retrying||this.directLockFlow||
      session.multiMode&&session.primaryScreenId<0);
  }
  private recordMask():void {
    const on=this.waitingMask();
    const reason=this.switchingDisplay()?'display_change':this.retrying?'retry':this.directLockFlow?'lock_screen':
      this.failureText?'failure':session.rebindingSurface?'surface':session.multiMode&&session.primaryScreenId<0?'no_primary':
      this.hasFrame||session.readOnlyFrameRendered?'rendered':session.displayBlocked?'display_change':session.controlOpen?'awaiting_frame':'connecting';
    diag.addSession(session.generation,on?'mask_on':'mask_off',reason);
  }
  private cancelExit():void {this.exitConfirming=false;this.syncInputGate();}
  private requestExit(source:string):void {
    if(this.exitPending||this.exitConfirming){return;}
    this.leave(source);
  }
  private leave(source:string='back_button'):void{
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
    session.cancel('user_disconnect',source).catch(()=>{});
    if(session.multiMode&&detached.hasPane()){detached.disconnected();}
    windowPolicy.applyRemote(false);
    this.getUIContext().getRouter().back();
  }
  private restoreViewModes():void {
    this.restoreQuickZoom();
    this.rightMouseMode=false;
  }
  private restoreQuickZoom():void {
    if(!this.quickZoomActive){return;}
    this.quickZoomActive=false;
    const base=this.quickZoomBase;
    this.touch.setView(base.zoom,base.panX,base.panY);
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
    if(this.mode===TouchMode.VirtualMouse&&!this.viewOnly){
      // VirtualMouseControls cancels its pointer/tap when a second finger
      // lands. Only feed pairs and their lifts into the viewport recognizer.
      this.handleVirtualCanvas(kind,changed,now);
      if(pcHost.supported||(active.length<2&&kind!==TouchEventKind.Up)){return;}
    }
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
  private fps(value:number):void {
    if(session.macTarget&&(!this.ownedFilesAvailable()||session.multiMode)){return;}
    const previous=this.requestedFps,generation=session.generation;
    this.requestedFps=value;
    center.apply({kind:'fps',value:value},value+' 帧/秒').then((sent:boolean)=>{
      if(!sent&&this.visible&&session.macTarget&&session.generation===generation){
        this.requestedFps=previous;
        try{this.getUIContext().getPromptAction().showToast({message:'Mac 视频帧率设置未发送或被拒绝。'});}catch(_){}
      }
    });
  }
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
    const size=resolutionSize(source,this.localViewportSize(),value);
    center.apply({kind:'resolution',value:value,width:size.width,height:size.height},(value==='fit'?'适应窗口':value)+' · '+size.width+'×'+size.height);
  }
  private autoLockStatus():string{if(this.centerView.autoLockRejected){return '电脑回报的自动锁屏设置与请求不符，当前为'+(this.centerView.remoteAutoLock?'开启':'关闭')+'。';}return this.autoLockError?this.autoLockError:(this.centerView.autoLockKnown?'电脑报告：'+(this.centerView.remoteAutoLock?'开启':'关闭'):this.centerView.autoLockSupported?'电脑状态未知；发送后等待回报':'尚未收到电脑的设置能力');}
  private autoLockNext():boolean{return this.centerView.autoLockKnown?!this.centerView.remoteAutoLock:!this.requestedLock;}
  private secureStateText():string{return this.centerView.remoteLockKnown?'电脑当前：'+(this.centerView.remoteLocked?'已锁定':'未锁定'):'电脑锁定状态未知';}
  private unlockHint():string {
    if(this.centerView.remoteLockKnown&&!this.centerView.remoteLocked){return '电脑报告：已解锁 · '+this.unlockText;}
    return this.unlockText;
  }
  private refreshUnlockEntry():void{
    if(session.macTarget){this.refreshMacUnlock();return;}
    this.refreshWindowsUnlock();
  }
  private macUnlockFailureText(code:string):string{
    switch(code){
      case 'mac_unlock_retry_exhausted':return '自动解锁未成功，已停止重试以防账号被锁定；请在 Mac 本机手动解锁（不影响本次远程连接）。';
      case 'mac_unlock_rejected':return 'Mac 未接受该登录密码，请确认密码后手动重试一次，或在本机解锁。';
      case 'mac_unlock_unconfirmed':return 'Mac 登录窗口暂未确认解锁，请在电脑本机查看登录状态。';
      case 'unlock_send_failed':return '解锁请求未能送达 Mac，请检查网络后在 Mac 本机解锁或手动重试。';
      default:return '自动解锁未发送，可在 Mac 本机解锁。';
    }
  }
  private async refreshMacUnlock():Promise<void>{
    if(!this.visible||this.viewOnly||this.centerView.watch||!session.macUnlockAllowed()||this.unlockBusy){return;}
    const generation=session.generation;
    if(this.unlockStatusEpoch!==generation){this.unlockAvailable=false;this.unlockEnrolled=false;this.unlockEnabled=false;this.unlockReenrollmentRequired=false;this.unlockToggleFailure='';this.unlockText='正在读取这台 Mac 的自动解锁设置';this.unlockStatusAt=0;this.unlockStatusEpoch=generation;}
    if(this.centerView.remoteLockKnown&&!this.centerView.remoteLocked){this.unlockText='电脑报告：已解锁';}
    else if(this.centerView.macUnlockBlockReason==='mac_unlock_retry_exhausted'){this.unlockText=this.macUnlockFailureText('mac_unlock_retry_exhausted');}else if(this.centerView.macUnlockLastFailure){this.unlockText=this.macUnlockFailureText(this.centerView.macUnlockFailureReason||'mac_unlock_rejected');}
    if(Date.now()-this.unlockStatusAt<2000){return;}this.unlockStatusAt=Date.now();
    await this.macUnlockAction('status','');
    if(this.visible&&generation===session.generation&&session.macUnlockAllowed()&&this.centerView.macUnlockAttempts===0&&this.centerView.macUnlockBlockReason==='ready'&&this.unlockAvailable&&!this.unlockReenrollmentRequired&&this.unlockEnabled&&this.unlockEnrolled&&this.centerView.remoteLockKnown&&this.centerView.remoteLocked&&this.centerView.unlockCapabilityKnown&&this.centerView.autoUnlockSupported&&this.unlockAutoEpoch!==generation){
      this.unlockAutoEpoch=generation;await this.macUnlockAction('use','');
    }
  }
  private async macUnlockAction(action:string,password:string):Promise<void>{
    if(!this.visible||this.viewOnly||this.centerView.watch||this.exitPending||this.exitConfirming||this.unlockBusy||!session.macUnlockAllowed()){password='';return;}
    const generation=session.generation;const key=session.selected;
    if(action==='use'){this.unlockAutoEpoch=generation;}
    this.unlockBusy=true;this.unlockTogglePending=action==='enable'||action==='disable';if(this.unlockTogglePending){this.unlockToggleFailure='';this.unlockText='正在更新 Mac 自动解锁设置…';}
    try{
      const reply:WindowsUnlockReply=await session.macUnlock(action,password);password='';
      if(!this.visible||generation!==session.generation||key!==session.selected||!session.macUnlockAllowed()){return;}
      if(reply.error||reply.ok===false||reply.reason==='mac_gate_blocked'||((action==='enable'||action==='disable')&&(reply.ok!==true||reply.enabled!==(action==='enable')))||(action==='enroll'&&(reply.ok!==true||reply.enrolled!==true||reply.enabled!==false))||(action==='delete'&&(reply.ok!==true||reply.enrolled!==false||reply.enabled!==false))||(action==='status'&&typeof reply.available!=='boolean')){
        if(action==='status'){this.unlockAvailable=false;this.unlockEnabled=false;}
        if(action==='enable'||action==='disable'){this.unlockToggleFailure=action;}
        if(action==='use'){this.unlockText=reply.error==='unlock_send_failed'||reply.error==='mac_unlock_retry_exhausted'?this.macUnlockFailureText(reply.error):reply.reason==='mac_gate_blocked'?this.refreshGateText():this.macUnlockFailureText('blocked');}
        else{this.unlockText='操作未完成，请检查 Mac 授权会话与系统安全存储后重试';}
        return;
      }
      if(reply.available!==undefined){this.unlockAvailable=reply.available;}
      if(reply.enrolled!==undefined){this.unlockEnrolled=reply.enrolled;}
      if(reply.enabled!==undefined){this.unlockEnabled=reply.enabled;}
      if(reply.available!==undefined){this.unlockReenrollmentRequired=reply.reenrollmentRequired===true;}
      if(action==='use'){this.unlockText=reply.sent?'已投递到 Mac 登录窗口，正在等待解锁确认…':this.macUnlockFailureText('blocked');}
      else if(action==='enroll'){this.unlockToggleFailure='';this.unlockText='密码已安全保存到 Mac 独立凭据库；请单独开启自动解锁';}
      else if(action==='delete'){this.unlockToggleFailure='';this.unlockText='已删除这台 Mac 的已保存密码并关闭自动解锁';}
      else if(action==='disable'){this.unlockToggleFailure='';this.unlockText='这台 Mac 的自动解锁已关闭';}
      else if(action==='enable'){this.unlockToggleFailure='';this.unlockText='已开启这台 Mac 的自动解锁';}
      else if(this.unlockReenrollmentRequired){this.unlockText='这台 Mac 已保存密码，但本次连接的设备身份尚未验证。已暂停提交；重新设置密码会绑定本次 Mac 身份。';}
      else if(!this.unlockAvailable){this.unlockText='当前 Mac 或授权会话尚未提供自动解锁';}
      else if(this.unlockAutoEpoch!==generation){this.unlockText=this.unlockEnabled?'这台 Mac 的自动解锁已开启':this.unlockEnrolled?'已保存密码，Mac 自动解锁未开启':'尚未设置 Mac 登录密码';}
    }catch(_){if(action==='status'){this.unlockAvailable=false;this.unlockEnabled=false;}if(this.visible&&generation===session.generation&&key===session.selected){if(action==='enable'||action==='disable'){this.unlockToggleFailure=action;}this.unlockText='系统安全存储不可用，Mac 自动解锁未完成';}}
    finally{password='';this.unlockBusy=false;this.unlockTogglePending=false;}
  }
  private refreshGateText():string{
    return this.centerView.macUnlockBlockReason==='mac_unlock_retry_exhausted'?this.macUnlockFailureText('mac_unlock_retry_exhausted'):this.macUnlockFailureText('blocked');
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
    if(kind==='host_mute'&&session.macTarget&&(!session.ownedMacToolsAllowed||!this.lockRoleAllowed())){return;}
    if(kind==='auto_lock'&&(!this.centerView.autoLockSupported||!this.lockRoleAllowed())){return;}
    const key=session.selected;const generation=session.generation;
    const label=kind==='auto_lock'?'断开后自动锁屏':'被控端静音';
    const platform=session.macTarget?'Mac':'Windows';
    this.showDialog({title:'确认影响 '+platform+' 状态',
      message:'目标电脑：'+this.desktopName+'。'+(value?'开启':'关闭')+label+'。'+
        (kind==='auto_lock'?'开启后正常断开可能锁住这台电脑，请准备在'+platform+'本机解锁。':
          '开启会改变被控电脑声音输出，关闭将按上游协议恢复声音。')+'仅在你确认后发送。请在电脑上确认实际效果。',
      buttons:[{tone:'cancel',value:'取消',action:()=>{}},{tone:'primary',value:'确认发送',action:async()=>{
        if(!this.securityReady()||((kind==='auto_lock'||session.macTarget)&&!this.lockRoleAllowed())||
          (kind==='host_mute'&&session.macTarget&&!session.ownedMacToolsAllowed)||this.exitPending||
          session.selected!==key||session.generation!==generation||!session.windowFocused){return;}
        const previous=this.requestedLock,previousMute=this.requestedMute;
        if(kind==='auto_lock'){this.requestedLock=value;this.autoLockError='';}
        else{this.requestedMute=value;}
        const sent=await center.apply({kind:kind,enabled:value,confirmed:true},value?'开启':'关闭');
        if(!this.visible||this.exitPending||session.selected!==key||session.generation!==generation){return;}
        if(kind==='auto_lock'){
          if(sent){this.autoLockError='';}
          else{this.requestedLock=previous;this.autoLockError='自动锁屏设置发送失败或未确认，已恢复原开关状态。';}
        }else if(session.macTarget){
          if(!sent){this.requestedMute=previousMute;}
          const message=sent?'声音请求已发送，请在 Mac 上确认效果。':'声音请求未完整发送或被拒绝，请检查 Mac 音量。';
          try{this.getUIContext().getPromptAction().showToast({message:message});}catch(_){}
        }
      }}]});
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
        if(!session.macTarget){
          RemoteDisplayControls({ center: true, quality: this.qa, bitrateMbps: this.bitrateMbps,
            fps: this.requestedFps, maxFps: this.centerView.maxFps, available: this.controlEnabled && !session.multiMode,
            onQuality: (value: number, label: string) => this.quality(value, label),
            onFps: (rate: number) => this.fps(rate),
            onCustom: () => { this.childParent = 'bitrate'; this.openCenter(false); } })
        }
        Text(this.centerView.actualVideo).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
        if(!session.macTarget){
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
        }
        Row(){Text('观看模式 · '+(this.watching()?'开启':'关闭')).layoutWeight(1);Button(this.watching()||this.viewOnly?'恢复操作':'仅观看',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).id('watchToggle').width(100).padding(4).fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).enabled(this.controlEnabled).onClick(()=>{if(this.watching()||this.viewOnly){this.resumeOperation();}else{this.beginWatch();}})}.width('100%')
        Text(this.centerView.watchStatus).fontSize(UiFont.label).width('100%')
        Row(){Text('断开后自动锁屏 · '+this.autoLockStatus()).layoutWeight(1);Button(this.autoLockNext()?'开启':'关闭',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).id('autoLockToggle').fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).enabled(this.centerView.autoLockSupported).onClick(()=>this.remoteToggle('auto_lock',this.autoLockNext()))}.enabled(this.securityReady()&&this.lockRoleAllowed())
        if(!session.macTarget||this.ownedFilesAvailable()){
          Row(){Text('被控端静音（本地选择）').layoutWeight(1);Button(this.requestedMute?'关闭':'开启',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).id('hostMuteToggle').fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).onClick(()=>this.remoteToggle('host_mute',!this.requestedMute))}.enabled(this.controlEnabled)
        }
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
    RemoteKeyboardDock({macTarget:session.macTarget,composing:this.composing,batchMode:this.batchKeyboard,available:this.inputAvailable()&&(session.windowFocused||pcKeyboardWindows.isOpen())&&session.appForeground,resetToken:this.imeReset,nativeOnly:pcHost.supported,modifiers:this.modifierLabel(),hint:this.inputHint,maxHeight:this.keyboardHeight(),imeVisible:this.imeHeight>0,detachedWindow:false,pcMode:pcHost.supported,initialCollapsed:pcHost.supported&&this.keyboardCollapsed,initialDraft:this.keyboardDraft,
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
      loadShortcuts:()=>this.preferences?this.preferences.loadCustomShortcuts(session.macTarget):'',saveShortcuts:(json:string)=>{this.preferences?.saveCustomShortcuts(json,session.macTarget);}})
  }
  @Builder
  toolsPanel(){
    RemoteOperationsPanel({macTarget:session.macTarget,maxPanelHeight:pcHost.supported?this.presentation().panelHeight:0,orientationChoice:this.orientationChoice,onOrientation:(value:number)=>{this.safeReset();this.orientationChoice=value;windowPolicy.setRemoteOrientation(value);},actualCodec:session.selectedVideoCodec,codecPreference:this.codecPreference,onCodecPreference:(value:number)=>{this.codecPreference=value;this.preferences?.saveVideoCodec(value);},multiMode:session.multiMode,singleModeAvailable:session.multiMode&&!detached.hasPane(),multiModeAvailable:pcHost.supported&&!session.multiMode&&!session.watch&&session.separateWindowsAvailable&&this.hasFrame&&(!session.macTarget||!!this.centerView.display?.switchCommandSupported),onSingleMode:()=>this.retrySingleWindow(),onMultiMode:()=>this.retrySeparateWindows(),securityReady:this.securityReady(),lockAllowed:this.lockRoleAllowed(),autoLockSupported:this.centerView.autoLockSupported,autoLockText:this.autoLockStatus(),secureStateText:this.secureStateText(),unlockHint:this.unlockHint(),macUnlockReady:this.centerView.macUnlockBlockReason==='ready',unlockAvailable:this.unlockAvailable,unlockEnrolled:this.unlockEnrolled,unlockReenrollmentRequired:this.unlockReenrollmentRequired,unlockEnabled:this.unlockEnabled,unlockBusy:this.unlockBusy,unlockTogglePending:this.unlockTogglePending,unlockToggleFailure:this.unlockToggleFailure,onUnlock:(action:string,password:string)=>{if(session.macTarget){this.macUnlockAction(action,password);}else{this.windowsUnlockAction(action,password);}},actualVideo:this.centerView.actualVideo,fpsStatus:this.centerView.fpsStatus,onTerminal:()=>this.requestTerminal(),harmonyDesktop:session.harmonyDesktop,privacySupport:this.centerView.privacySupport,privacyOwned:this.centerView.privacyOwned,privacyCurrent:this.centerView.privacyCurrent,privacyText:this.privacyStatus(),onPrivacy:(mode:number,refresh?:boolean)=>this.requestPrivacy(mode,refresh),thumbnailPending:this.thumbnailPending,thumbnailHint:this.thumbnailHint,onThumbnail:()=>this.saveDesktopThumbnail(),systemActionPending:this.systemActionPending,systemActionText:this.systemActionText,onSystemAction:(kind:RemoteSystemAction)=>this.requestSystemAction(kind),route:this.operationsPage,quality:this.qa,bitrateMbps:this.bitrateMbps,onBitrate:(rate:number)=>this.customBitrate(rate),chroma:this.chroma,onChroma:(value:number)=>this.setChroma(value),fps:this.requestedFps,maxFps:this.centerView.maxFps,onQualityChoice:(value:number,label:string)=>this.quality(value,label),onFpsChoice:(value:number)=>this.fps(value),initialPage:this.operationsInitial,display:this.centerView.display,displayModeBusy:this.displayModeBusy,displayModeStatus:this.displayModeStatus,displayModeAvailable:this.displayModeAvailable(),superScreenBusy:this.superScreenBusy,superScreenText:this.superScreenText||this.superScreenBlockedReason(),superScreenAvailable:this.superScreenAvailable(),screenSwitchAvailable:this.monitorSelectionAvailable(),monitorStatus:this.monitorPanelStatus(),localViewport:this.localViewportSize(),onSwitchScreen:(id:number)=>this.switchScreen(id),onChooseResolution:(screen:ScreenRow,option:DisplayModeOption)=>this.chooseResolutionMode(screen,option),onChooseDpi:(screen:ScreenRow,option:DpiOption)=>this.chooseDpi(screen,option),onConfirmSuperScreen:(enter:boolean)=>this.confirmSuperScreen(enter),virtualScreenAvailable:this.macVirtualAvailable(),virtualScreenStatus:this.virtualScreenStatusText||virtualDisplayStatus(this.centerView.display,this.macVirtualBlockedReason()),onCreateVirtualScreen:()=>this.confirmCreateMacVirtualScreen(),onDeleteVirtualScreen:(id:number)=>this.confirmDeleteMacVirtualScreen(id),locked:this.requestedLock,hostMuted:this.requestedMute,network:this.centerView.network,connectionMethod:this.centerView.connectionMethod,transportProtocol:this.centerView.transportProtocol,
      deviceKey:session.selected,portMappingAvailable:pcHost.supported&&(session.separateWindowsAvailable||session.ownedMacToolsAllowed),remoteFullscreen:this.remoteFullscreen,onToggleFullscreen:()=>{windowPolicy.exitRemoteImmersive();this.dismissRemoteMenu();},onPinned:(id:string)=>this.launchPinned(id),
      railDelay:this.railDelay,onRailDelay:(seconds:number)=>this.changeRailDelay(seconds),
      macModifierAvailable:session.macModifierAvailable,macModifierMode:this.macModifierMode,
      onMacModifierMode:(mode:MacModifierMode)=>{this.changeMacModifierMode(mode);},
      nativePixels:this.nativePixels,onNativePixels:(value:boolean)=>{this.nativePixels=value;},
      desktopControls:pcHost.supported,onLock:()=>this.remoteToggle('auto_lock',this.autoLockNext()),onMute:()=>this.remoteToggle('host_mute',!this.requestedMute),onDesktop:()=>this.showDesktop(),onWindows:()=>this.switchWindow(),desktopName:this.desktopName,mode:this.mode,speed:this.speed,externalKeyboard:this.externalKeyboard,
      viewOnly:this.viewOnly,watch:this.watching(),ownedFilesAvailable:this.ownedFilesAvailable(),ready:this.controlEnabled&&!this.exitPending&&!this.exitConfirming,inputReady:this.inputAvailable(),landscape:this.viewportW>this.viewportH,statusText:this.inputFeedback().title,statusTone:this.inputFeedback().tone,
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
      onClose:()=>this.toggleTools(false),onDisconnect:()=>this.requestExit('toolbar_disconnect')})
  }
  private pcTabMaxWidth():number{const count=this.visibleScreenRows().length;const tabs=this.pcTitleLayout().tabsWidth;return Math.max(72,Math.floor((tabs-Math.max(0,count-1)*4)/Math.max(1,count)));}
  @Builder
  pcHeader(){
    Row({space:4}){
      if(!this.pcTitleLayout().compact){Image($r('app.media.ui_computer')).width(20).height(20).accessibilityLevel('no')}
      if(this.pcTitleLayout().showName){Text(this.desktopName).fontSize(UiFont.bodySm).fontColor(UiColor.text).maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis}).constraintSize({maxWidth:120})}
      if(this.pcTitleLayout().tabsWidth>=48){Scroll(){Row({space:4}){
        if(!this.centerView.display?.inventoryReceived){Text('等待显示器信息').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).padding(UiSpace.gapSm)}
        ForEach(this.visibleScreenRows(),(screen:ScreenRow)=>{
          Button({type:ButtonType.Normal}){
            Text('显示器 '+(this.visibleScreenRows().findIndex((item:ScreenRow)=>item.id===screen.id)+1)+(screen.name?' · '+screen.name:'')).fontSize(UiFont.caption).fontColor(UiColor.text).maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis})
          }.borderRadius(UiSpace.controlRadius).id('pcScreenTab'+screen.id).height(40).padding({left:UiSpace.gap,right:UiSpace.gap})
            .backgroundColor(this.centerView.display?.selectedScreen===screen.id?UiColor.primarySoft:UiColor.neutralSoft)
            .constraintSize({maxWidth:this.pcTabMaxWidth()})
            .accessibilitySelected(this.centerView.display?.selectedScreen===screen.id)
            .enabled((this.controlEnabled||(session.multiMode&&session.controlOpen&&session.hasEstablishedVideo))&&!this.screenBusy&&!this.centerView.display?.displayPending&&!!this.centerView.display?.switchCommandSupported)
            .onClick(()=>this.switchScreen(screen.id)).gesture(PanGesture({distance:16}).onActionEnd((event:GestureEvent)=>this.dragScreenEnd(screen.id,event)))
        },(screen:ScreenRow)=>screen.id.toString()+'|'+screen.name+'|'+screen.native.width+'x'+screen.native.height+'|'+(this.centerView.display?.selectedScreen===screen.id)+'|'+this.screenBusy)
      }}.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).constraintSize({maxWidth:this.pcTitleLayout().tabsWidth})}else{Button('屏',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).id('pcScreensOverflow').accessibilityText('选择显示器').width(32).height(40).padding(0).fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).onClick(()=>this.openOperationsDisplay())}
      Blank().id('pcWindowDrag').width(this.pcTitleLayout().dragWidth).height(48).layoutWeight(1).onTouch((event:TouchEvent)=>{if(this.mergedPcTitle&&event.type===TouchType.Down){event.stopPropagation();windowPolicy.moveRemoteWindow();}}).gesture(TapGesture({count:2}).onAction(()=>{if(this.mergedPcTitle){windowPolicy.toggleRemoteWindowSize();}}))
      Button(this.pcTitleLayout().compact?(this.remoteFullscreen?'还':'全'):(this.remoteFullscreen?'还原':'全屏'),{type:ButtonType.Normal}).fontColor(UiColor.text).borderRadius(UiSpace.controlRadius).id('pcFullscreen').accessibilityText(this.remoteFullscreen?'退出全屏':'全屏（隐藏任务栏）').width(this.pcFullscreenWidth()).height(40).fontSize(UiFont.caption).padding(0).backgroundColor(UiColor.neutralSoft).onClick(()=>windowPolicy.toggleRemoteImmersive())
      Button(this.pcTitleLayout().compact?'控':'控制中心',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).id('pcControlCenter').accessibilityText('控制中心').width(this.pcTitleLayout().compact?32:88).height(40).fontSize(UiFont.caption).padding(0).fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).onClick(()=>{this.operationsInitial='ops';this.operationsPage='ops';this.toggleTools(!this.toolsOpen);})
      Button(this.pcTitleLayout().compact?'断':'断开',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).id('pcDisconnect').accessibilityText('断开连接').width(this.pcDisconnectWidth()).height(40).fontSize(UiFont.caption).padding(0).fontColor(UiColor.error).backgroundColor(UiColor.errorSoft).onClick(()=>this.requestExit('toolbar_disconnect'))
    }.id('pcRemoteHeader').width('100%').height(this.mergedPcTitle?48:56).padding({left:this.mergedPcTitle?8:this.safeLeft,right:this.mergedPcTitle?this.titleButtonInset:this.safeRight}).backgroundColor(UiColor.surface).position({left:0,top:this.mergedPcTitle?0:this.safeTop})
  }
  build(){
    Stack({alignContent:Alignment.Center}){
      Stack({alignContent:Alignment.Center}){
      Stack({alignContent:Alignment.Center}){
        XComponent({id:'remoteDesktop',type:XComponentType.SURFACE,controller:this.surfaceController})
          .width(this.fitWidth()).height(this.fitHeight()).onAreaChange((_old:Area,area:Area)=>{if(this.exitPending){return;}const ui=this.getUIContext();session.setViewport(ui.vp2px(Number(area.width)),ui.vp2px(Number(area.height)));})
          .scale({x:this.videoTransform().scale,y:this.videoTransform().scale}).translate({x:this.videoTransform().x,y:this.videoTransform().y})
          .onLoad(()=>this.onSurfaceLoaded())
          .onDestroy(()=>this.onSurfaceDestroyed())
        if(pcHost.supported){
          TextInput({text:this.pasteProxyText}).id('pcPasteProxy').width(1).height(1).opacity(0.01).hitTestBehavior(HitTestMode.None).enableKeyboardOnFocus(false).copyOption(CopyOptions.None).caretColor(Color.Transparent).backgroundColor(Color.Transparent).fontColor(Color.Transparent).focusable(true).defaultFocus(true)
            .onFocus(()=>{this.canvasFocused=true;this.initialCanvasFocusDone=true;this.canvasFocusRestorePending=false;this.canvasFocusEpoch++;this.initialCanvasFocusScheduled=false;this.hardwareGates();this.syncRemoteCursor(true);}).onBlur(()=>this.canvasBlur())
            .onKeyPreIme((e:KeyEvent)=>e.keySource===KeySource.Keyboard?this.physicalKey(e):false)
            .onKeyEvent((e:KeyEvent)=>this.physicalKey(e))
            .onFocusAxisEvent((e:FocusAxisEvent)=>this.gamepadAxis(e))
            .onPaste((content:string,event:PasteEvent)=>this.handleProxyPaste(content,event))
            .onChange((value:string)=>{if(value.length>0){this.pasteProxyText='';}})
        }
        Text('').width('100%').height('100%').backgroundColor(Color.Transparent).id('touchViewport').accessibilityText('远程桌面输入区域').focusable(!pcHost.supported).focusOnTouch(!pcHost.supported&&!this.keyboard).defaultFocus(!pcHost.supported)
          .onFocus(()=>{this.canvasFocused=true;this.initialCanvasFocusDone=true;this.canvasFocusRestorePending=false;this.canvasFocusEpoch++;this.initialCanvasFocusScheduled=false;this.hardwareGates();this.syncRemoteCursor(true);}).onBlur(()=>this.canvasBlur()).onKeyPreIme((e:KeyEvent)=>e.keySource===KeySource.Keyboard?this.physicalKey(e):false).onKeyEvent((e:KeyEvent)=>this.physicalKey(e))
          .onFocusAxisEvent((e:FocusAxisEvent)=>this.gamepadAxis(e))
          .onMouse((e:MouseEvent)=>this.physicalMouse(e)).onAxisEvent((e:AxisEvent)=>this.physicalAxis(e)).onTouch((e:TouchEvent)=>this.handleTouch(e))
          .allowDrop(this.controlEnabled&&this.desktopDropEnabled?['general.file-uri','general.file','general.image','general.video','general.audio']:null)
          .onDragEnter((event:DragEvent)=>this.enterFileDrag(event))
          .onDragLeave(()=>this.leaveFileDrag())
          .onDrop((event:DragEvent)=>this.dropDesktopFiles(event))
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
      }else if(this.waitingMask()){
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
            Button('返回设备',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).fontColor(UiColor.onPrimary).backgroundColor(UiColor.primary).id('returnDevices').width('100%').constraintSize({minHeight:48}).onClick(()=>this.leave('waiting_back'))
          }else{
            LoadingProgress().id('connectingSpinner').width(40).height(40).color(UiColor.primary)
            Button(this.directLockFlow?'取消锁屏并返回':session.hasEstablishedVideo?'断开并返回设备':'取消连接，返回设备',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).fontColor(UiColor.onPrimary).backgroundColor(UiColor.primary).id('cancelConnection').width('100%').constraintSize({minHeight:48}).onClick(()=>this.leave('waiting_back'))
          }
        }.padding(UiSpace.page).width('100%').constraintSize({maxWidth:520})}.width('100%').height('100%').scrollBar(BarState.Off).padding({left:this.safeLeft,right:this.safeRight,top:this.safeTop,bottom:this.safeBottom}).backgroundColor(UiColor.background).onTouch((event:TouchEvent)=>event.stopPropagation())
      }
      if(this.virtualKeysOn&&this.viewportW>this.viewportH&&this.virtualPlan&&!this.virtualLayout().complete){Text('窗口太小，无法安全显示虚拟按键').fontColor(UiColor.onMedia).padding(UiSpace.gapSm).backgroundColor(UiColor.mediaScrim).hitTestBehavior(HitTestMode.None)}
      if(this.hasFrame&&session.macTarget&&inventoryReadOnly(this.centerView.display)){
        Text(displayStatus(this.centerView.display)).id('macInventoryReadOnly').fontSize(UiFont.caption)
          .fontColor(UiColor.text).padding(UiSpace.gap).borderRadius(UiSpace.controlRadius).backgroundColor(UiColor.surface)
          .constraintSize({maxWidth:'85%'}).position({left:this.safeLeft+16,bottom:this.safeBottom+16})
          .hitTestBehavior(HitTestMode.None)
      }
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
        Row(){RemoteToolsRail({macTarget:session.macTarget,idleSeconds:this.railIdleDelay(),onIdle:()=>{if(this.railIdleDelay()>0){this.railFolded=true;}},selectedTool:this.monitorsOpen?'railMonitors':this.toolsOpen||this.centerOpen||this.advancedOpen?'railControls':'',screenLabel:toolbarScreenLabel(this.centerView.display,session.macTarget,this.macSuperAllowed(),session.selected!=='assistance'),inputAvailable:this.inputAvailable(),horizontal:this.bottomRail(),compact:this.viewportH<440,availableHeight:this.railPlacement().height,availableWidth:this.railPlacement().width,
          onControls:()=>{this.operationsInitial='ops';this.operationsPage='ops';this.toggleTools(true);},onMonitors:()=>this.openOperationsDisplay(),onKeyboard:()=>this.openKeyboard(),onDesktop:()=>this.showDesktop(),onWindows:()=>this.switchWindow(),onBegin:()=>this.safeReset(),onStep:(step:number)=>this.stepScreen(step)})}
          .position({left:this.railPlacement().left,top:this.railPlacement().top}).constraintSize({maxWidth:this.railPlacement().width,maxHeight:this.railPlacement().height}).hitTestBehavior(HitTestMode.Default)
      }
      if(this.desktopFileProgress){
        Row({space:8}){
          Text(this.desktopFileProgress).fontSize(UiFont.caption).fontColor(Color.White).maxLines(2)
          Button('取消传输').fontSize(UiFont.caption).onClick(()=>this.desktopTransfer?.cancel())
        }.padding(UiSpace.gapSm).backgroundColor('#DC141A22').borderRadius(UiSpace.controlRadius).position({left:12,top:this.contentTop()+12})
      }
      Row(){}.width('100%').height(this.videoBottom).position({left:0,bottom:0}).backgroundColor('#03070D').hitTestBehavior(HitTestMode.None)
      }.width('100%').height('100%')
    }.width('100%').height('100%').onAreaChange((_old:Area,area:Area)=>{this.viewportW=Number(area.width);this.viewportH=Number(area.height);this.updateInsets();}).backgroundColor('#03070D').expandSafeArea([SafeAreaType.SYSTEM],[SafeAreaEdge.TOP,SafeAreaEdge.BOTTOM]).onTouch(()=>{if(this.toolsOpen||this.centerOpen||this.advancedOpen){this.armToolsTimer();}})
  }
}
