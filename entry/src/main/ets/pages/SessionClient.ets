import { PortMappingOptions } from './PortMappingRules';
import { RtpDiagnostics, logRtpDiagnostics } from './RtpDiagnostics';
import { RemotePreferences } from './RemotePreferences';
import { MacModifierMode } from './HardwareInputModel';
import { selectableFps } from './FrameRate';
import { MultiVideoClient, MultiSnapshot } from './MultiVideoClient';
import { windowsUnlockStatus, windowsUnlockEnroll, windowsUnlockSetEnabled, windowsUnlockDelete, windowsUnlockUse, macUnlockStatus, macUnlockEnroll, macUnlockSetEnabled, macUnlockDelete, macUnlockUse } from 'libs3c.so';
import { deviceLockRequest } from './DeviceLockRequest';
import micNative from 'libuumic.so';
import { FilesEvent } from './RemoteFiles';
import { AdvancedCommand, ClipboardEvent } from './AdvancedClient';
import { DisplayState, MacInventoryDiagnostics, displayStatus, currentFrameReady, inventoryReadOnly } from './DisplayModel';
import { center, SettingRequest, SettingReply, NetworkSample, ConnectionInfo, DecoderSample, LegacyCaptureCounters } from './ControlCenter';
import { TabletEvent, TabletPoint } from './TabletTouch';
import { RemoteInput } from './MobileInput';
import { http, webSocket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { pcPlatform } from '../pc/PcHostModel';
import { client } from './AuthClient';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { CursorShapeData, isValidCursorShape } from './RemoteCursorModel';
import { invoke as invokeNative, wsCall, revokeClipboard as revokeNativeClipboard, cancelSettings as cancelNativeSettings, cursorState, startVideo, updateVideoSurface, stopVideo, hardStopVideo, videoStatus, videoMetrics, videoSlotMetrics, audioStop } from 'libs3c.so';
import { DesktopPlatform, MobileDesktopReturn, recoverableDesktopFailure, remoteFailureMessage } from './RemoteConnectionModel';
import { diag, httpStatusValue, SignalSnapshot } from './ConnectionDiagnostics';
import { SignalPollingClient, PollingHttpRequest, PollingHttpResponse, PollingHttpTask, PollingTransport } from './SignalPolling';
function invoke(payload:string,slot:number=client.activeSlot()):Promise<string>{return invokeNative(payload,false,slot);}
interface WsPollFrame { type?: string; text?: string; base64?: string; }
interface WsPollReply { status?: string; closeCode?: number; http?: number; code?: number; detail?: string; alert?: string; dir?: string; frames?: WsPollFrame[]; }
interface WsOkReply { ok?: boolean; }
interface WsOpenReq { op: string; handle: number; url: string; token: string; }
interface WsSendReq { op: string; handle: number; kind: string; data: string; }
interface WsHandleReq { op: string; handle: number; }

interface TabletWireEvent {type:string;points:TabletPoint[];}
export interface TerminalCommand {action:string;confirmed?:boolean;text?:string;cols?:number;rows?:number;session?:number;sessionToken?:number;cursor?:number;limit?:number;streamEpoch?:number|string;}
export interface PortMappingStatus {ruleId:number;state:string;activeConnections:number;lastError:string;bytesSent?:number;bytesReceived?:number;}
export interface PrivacyUploadInfo {width:number;height:number;size:number;mime:string;}
interface PrivacyWallpaperCommand {op:string;roomGeneration?:number;deviceKey:string;action:string;selectedType:string;presetId:string;upload?:PrivacyUploadInfo;imageUrl?:string;}
interface SocketOpen {status:number;message:string;}
interface DisplayAction {action:string;dpiScale?:number;screenId?:number;id?:number;confirmed?:boolean;}
interface Action { kind: string; url?: string; headers?: Record<string,string>; text?: string; base64?: string; cursorCaptureWire?:number; }
interface Status extends SignalSnapshot { message: string; termReason?: string; pings?: number; signalingCandidates?: number; wsConnectTimeoutMs?: number; }
interface Request { id:number;url:string;headers:Record<string,string>;body:string;timeoutMs:number;participantBinding?:string; }
interface RoomLeaveResponse { code:number; }
interface ReconnectLeave { account:string; target:string; generation:number; task:Promise<void>; }
interface PendingPointer {event:RemoteInput;arrivedAt:number;}
interface Reply { roomJoined?:boolean; roomGeneration?:number; leaveGeneration?:number; leaveConfirmed?:boolean; leaveUnconfirmed?:boolean; assistanceLeave?:boolean; assistanceTarget?:string; mappingStopped?:boolean; assistFallback?:boolean; signal?:Status; actions?:Action[]; peerConfig?:Object; peerEvent?:Object; request?:Request; leaveRequest?:Request; error?:string; joinHttp?:number;joinCode?:number;joinReason?:string;joinPassed?:boolean;selectionValid?:boolean; harmonyHost?:boolean; macTarget?:boolean; macTools?:boolean; macPublisher4?:boolean; cursorTarget?:string; }
interface SurfaceRecovery {run:number;owner:number;decoder:number;attached:boolean;}
interface VideoState {generation?:number;ready?:boolean;codec?:number;running?:boolean;released?:boolean;rendered?:number;decoded?:number;submitted?:number;width?:number;height?:number;error?:number;phase?:string;failureStage?:string|null;systemCode?:number|null;failureKind?:string|null;firstAccessUnit?:boolean;firstSps?:boolean;firstPps?:boolean;firstIdr?:boolean;codecName?:string;hardware?:boolean;reusable?:boolean;maxWidth?:number;maxHeight?:number;}
interface PortraitFrameStatus {screenId:number;width:number;height:number;seq:number;sent:boolean;ack:boolean|null;error:string|null;renderWidth?:number|null;renderHeight?:number|null;exactOutput?:boolean|null;withinBudget?:boolean|null;aspectCompatible?:boolean|null;}
interface PeerReply {nackWrites?:number[];inventoryDiagnostics?:MacInventoryDiagnostics;iceCheckingAt?:number;iceConnectedAt?:number;portMapping?:PortMappingStatus;portMappings?:PortMappingStatus[];stopped?:boolean;remaining?:number;sent?:boolean;connectionInfo?:ConnectionInfo|null;rtpDiagnostics?:RtpDiagnostics;legacyCapture?:LegacyCaptureCounters|null;portraitSettings?:PortraitFrameStatus[];touchSupport?:number;touchQueryExhausted?:boolean;fileChannelOpen?:boolean;controlOpen?:boolean;echoReceived?:boolean;echoSent?:boolean;videoRequested?:boolean;mediaPackets?:number;accessUnits?:number;inputSent?:number;mediaError?:boolean; offer?:string; candidates?:Object[]; error?:string; iceState?:string;dtlsState?:string;connectionState?:string;answered?:boolean;closed?:boolean;weakReleased?:boolean;tracksObserved?:number;dataChannelsOpen?:number; }
interface EmptyIceConfig {iceServers:string[];}
interface FileDiagnostic {state?:string;error?:string;sentMessages?:number;correlatedAcks?:number;entries?:Object[];}
interface Candidate { candidate:string;sdpMid:string;sdpMLineIndex:number; }
interface Command {op:string;displayEpoch?:number;rejectedInventories?:number;participantToken?:string;revokeClipboard?:boolean;roomGeneration?:number;allowLeaveRetry?:boolean;leaveGeneration?:number;retry?:boolean;acknowledged?:boolean;ruleId?:number;multiVideo?:boolean;renderSlot?:number;videoGeneration?:number;watch?:boolean;filesOnly?:boolean;catalogOnly?:boolean;lockOnly?:boolean;terminalOnly?:boolean;portMapping?:PortMappingOptions;connectId?:string;connectCode?:string;legacy?:boolean;offerDelayMs?:number;text?:string;base64?:string;nowMs?:number;deviceKey?:string;confirmed?:boolean;forceJoin?:boolean;forceJoinConfirmed?:boolean;id?:number;httpStatus?:number;body?:string;sdp?:string;candidate?:Object;config?:Object;event?:Object;events?:RemoteInput[];viewerWidth?:number;viewerHeight?:number;viewerRefresh?:number;preferredFps?:number;captureWindowsCursor?:boolean;collectDiagnostics?:boolean;}
export interface WindowsUnlockReply {ok?:boolean;available?:boolean;enrolled?:boolean;enabled?:boolean;submissionAllowed?:boolean;reenrollmentRequired?:boolean;reason?:string;error?:string;sent?:boolean;pendingConfirmation?:boolean;}
class SessionClient {
  private lastIceTick:number=0;
  private maxTickGap:number=0;
  private maxQueueWait:number=0;
  private maxPeerPoll:number=0;
  private timingStart:number=0;
  private timingId:number=0;
  private timingSeen:Set<string>=new Set<string>();
  startTiming():void {
    this.lastIceTick=0;
    this.maxTickGap=0;
    this.maxQueueWait=0;
    this.maxPeerPoll=0;
    this.timingStart=Date.now();
    this.timingId++;
    this.timingSeen.clear();
    this.markTiming('click');
  }
  markTiming(stage:string):void {
    if(!this.timingStart||this.timingSeen.has(stage)){return;}
    this.timingSeen.add(stage);
    hilog.info(0x0303,'UUJoinTime','id=%{public}d stage=%{public}s ms=%{public}d',
      this.timingId,stage,Date.now()-this.timingStart);
    if(stage==='frame'||stage==='cancel'){this.timingStart=0;}
  }
  private observeJoin(p:PeerReply,tickAt:number,startedAt:number):void {
    if(!this.timingStart){return;}
    const now=Date.now();
    if(tickAt>0&&startedAt>=tickAt){
      this.maxQueueWait=Math.max(this.maxQueueWait,startedAt-tickAt);
      this.maxPeerPoll=Math.max(this.maxPeerPoll,now-startedAt);
    }
    const checking=p.iceCheckingAt??0;
    const connected=p.iceConnectedAt??0;
    if(checking>=this.timingStart&&connected>=checking&&now>=connected){
      hilog.info(0x0303,'UUJoinTime','id=%{public}d iceMs=%{public}d observedAfterMs=%{public}d tickGapMax=%{public}d queueMax=%{public}d pollMax=%{public}d',
        this.timingId,connected-checking,now-connected,this.maxTickGap,this.maxQueueWait,this.maxPeerPoll);
    }
    if(p.iceState==='connected'||p.iceState==='completed'){this.markTiming('ice');}
    if(p.controlOpen){this.markTiming('control');}
    if(p.videoRequested){this.markTiming('request');}
    if(p.mediaPackets){this.markTiming('rtp');}
    if(p.accessUnits){this.markTiming('au');}
  }
  multi:MultiVideoClient|undefined=undefined;
  private videoCodecPreference:number=0; private roomCodec:number=0;
  private decoderOverride:number=-1;
  private deviceCodecOverride:number=-1;
  private codecRetrying:boolean=false;private codecRetryCancelled:boolean=false;private codecFallbackAttempted:boolean=false;
  private desktopOfferAt:number=0;
  private harmonyTargetKey:string='';
  private cursorTargetOs:string='';
  private cursorCaptureFlag:boolean=false;
  private cursorRevision:number=0;
  private cursorShapeData:CursorShapeData|undefined=undefined;
  // True only when the peer reported a macOS target; Windows and others stay false.
  get macTarget():boolean{return this.cursorTargetOs==='mac';}
  macModifierMode:MacModifierMode='standard';
  // macTarget also accepts an OS-name fallback. Swaps require an explicit
  // platform 4 from select_device (macTools) or the accepted publisher.
  private macPublisher4:boolean=false;
  get macModifierAvailable():boolean{return this.macTarget&&(this.macTools||this.macPublisher4);}
  get effectiveMacModifierMode():MacModifierMode{return this.macModifierAvailable?this.macModifierMode:'standard';}
  // Owned, online, non-local Mac desktop only; assistance and watch never open TERM or port mapping.
  private macTools:boolean=false;
  private unlockSlot:number=-1;
  private unlockDevice:string='';
  get ownedMacToolsAllowed():boolean{return this.macTarget&&this.macTools&&!this.watch&&this.detailOwner===0&&!this.assistancePending&&!!this.selected&&this.selected!=='assistance'&&/^[a-f0-9]{64}$/.test(this.selected);}
  get cursorCaptureEnabled():boolean{return this.cursorCaptureFlag;}
  get cursorShape():CursorShapeData|undefined{return this.cursorShapeData;}
  pollCursor():CursorShapeData|undefined {
    if(!this.controlOpen||this.closing||this.dataOnly){return undefined;}
    try{
      const raw=cursorState(this.cursorRevision);
      if(!raw){return undefined;}
      const parsed=JSON.parse(raw) as CursorShapeData;
      if(isValidCursorShape(parsed)&&parsed.revision>this.cursorRevision){
        this.cursorRevision=parsed.revision;
        this.cursorShapeData=parsed;
        return parsed;
      }
    }catch(_){}
    return undefined;
  }
  resetCursorShape():void {
    this.cursorRevision=0;
    this.cursorShapeData=undefined;
  }
  private applyCursorTarget(target:string|undefined):void {
    if(!target){return;}
    const macChanged=this.macTarget!==(target==='mac');
    this.cursorTargetOs=target;
    if(this.peer&&macChanged){this.releaseInputs();}
    if(target==='mac'){this.cursorCaptureFlag=false;this.resetCursorShape();}
  }
  private decoderPreference():number{return this.decoderOverride===1||this.deviceCodecOverride===1||this.isHarmonyTarget()?1:this.videoCodecPreference;}
  get harmonyDesktop():boolean{return this.isHarmonyTarget();}
  private isHarmonyTarget():boolean{return !!this.selected&&this.harmonyTargetKey===this.selected;}
  get windowsTarget():boolean {
    return client.view.loggedIn&&!this.macTarget&&!this.isHarmonyTarget()&&client.view.devices.some((device)=>
      device.key===this.selected&&!device.current&&device.fields['platform']===1);
  }
  get separateWindowsAvailable():boolean{return !!this.selected&&this.selected!=='assistance'&&!this.isHarmonyTarget()&&(!this.macTarget||(this.ownedMacToolsAllowed&&!this.dataOnly));}

  private primaryClosedWithSibling:boolean=false;
  private endedHiddenRoom:boolean=false;
  takeEndedHiddenRoom():boolean {if(!this.endedHiddenRoom||this.busy||this.closing){return false;}this.endedHiddenRoom=false;return true;}
  setVideoCodecPreference(value:number):void {if(!this.busy&&!this.closing){this.videoCodecPreference=value===0?0:1;/* 用户显式改编码即更新该设备的记忆；H.265 优先会清掉旧的 H.264 回退记忆，避免暗中沿用。 */if(value===0){this.deviceCodecOverride=-1;this.videoPreferences?.clearAllDeviceCodecs().catch(()=>{});}else if(this.selected&&this.selected!=='assistance'){this.videoPreferences?.saveDeviceCodec(this.selected,1).catch(()=>{});}}}
  get selectedVideoCodec():number{return this.roomCodec;}
  get hasEstablishedVideo():boolean{return this.busy&&!this.closing&&(this.multi?this.primaryEverFrame:this.legacyEverFrame);}
  private detachedScreens:Map<number,number>=new Map();
  registerDetachedScreen(id:number,slot:number):void{this.detachedScreens.set(id,slot);}
  freeRendererSlot():number{
    const reserved:number[]=[];
    this.detachedScreens.forEach((slot:number):void=>{reserved.push(slot);});
    return this.multi?.freeSlot(reserved)??-1;
  }
  legacyRetryAvailable:boolean=false;private primaryAttached:boolean=true;private multiRequested:boolean=false;private multiLogAt:number=0;private multiOpening:boolean=false;private primaryEverFrame:boolean=false;private legacyEverFrame:boolean=false;private preparedGeneration:number=0;private primarySlot:number=0;private transferredSlot:number=-1;private transferredScreen:number=-1;private primaryScreen:number=-1;private primaryClaiming:boolean=false;
  enableMultiVideo(value:boolean):void {if(!this.busy&&!this.closing&&!this.detailOwner){this.multiRequested=value;}}
  private privacySwitchUntil:number=0;
  private privacySwitchScreen:number=-1;
  private privacySwitchMode:number=0;
  private privacySwitchInventory:number[]=[];
  private privacyReplacement(state:MultiSnapshot):number {
    if(this.privacySwitchUntil<=Date.now()||this.primaryScreen!==this.privacySwitchScreen||
      !this.primaryAttached||this.multiOpening||this.primaryClaiming||!this.surface||this.closing||
      !state.inventoryReceived||center.view.privacyCurrent!==this.privacySwitchMode){return -1;}
    const old=state.streams.find((s)=>s.screenId===this.primaryScreen);
    if(!old?.open||old.error!=='screen_removed'||state.screens.some((s)=>s.id===this.primaryScreen)){return -1;}
    const added=state.screens.filter((s)=>!this.privacySwitchInventory.includes(s.id));
    if(added.length!==1){return -1;}
    const id=added[0].id;
    if(id!==state.currentReported||(state.captureReported!=null&&state.captureReported!==id)||
      this.detachedScreens.has(id)||state.streams.some((s)=>s.screenId===id)){return -1;}
    return id;
  }
  /** Re-request the desktop video track after the host switches its capture source (e.g. privacy screen off). */
  async requestVideoTrack():Promise<boolean>{
    if(!this.busy||this.closing||!this.peer||this.filesOnly||this.catalogOnly||this.lockOnly||this.terminalOnly){return false;}
    try{const r=await this.peerCommand({op:'peer_video_request'});return !!r.sent&&!r.error;}catch(_){return false;}
  }
  get multiMode():boolean{return this.multi!==undefined;}
  get primaryScreenId():number{return this.primaryScreen;}
  get primarySlotId():number{return this.primarySlot;}
  detachedReleased(screenId:number):void{this.detachedScreens.delete(screenId);if(this.primaryScreen<0){this.primaryAttached=false;}if(this.transferredScreen===screenId){this.transferredScreen=-1;this.transferredSlot=-1;}}
  get primarySurfaceAvailable():boolean{return !!this.surface;}
  private async pollMulti(peer:PeerReply):Promise<void>{
    const multi=this.multi;if(!multi){return;}await multi.poll();if(this.multi!==multi||this.closing){return;}const state=multi.snapshot();
    if(state.error){this.lastFailure=this.macTarget?'Mac 未完成多屏协商，可使用单窗口重试。':state.error;this.legacyRetryAvailable=true;return;}
    const replacement=this.privacyReplacement(state);
    if(replacement>=0){
      this.privacySwitchUntil=0;
      hilog.info(0x0303,'UUS5','privacy_display_change old=%{public}d new=%{public}d',this.primaryScreen,replacement);
      await this.switchMultiPrimary(replacement);
      return;
    }
    if(this.primaryAttached&&this.primaryScreen<0&&state.rendererLimit>0&&state.inventoryReceived&&state.screens.length&&!this.multiOpening&&this.surface){
      if(this.primarySlot<0){this.primarySlot=this.freeRendererSlot();}
      const candidates=state.screens.filter((screen)=>!this.detachedScreens.has(screen.id)&&(!this.macTarget||screen.screenType!==2));const reported=state.currentReported??state.captureReported;const primary=candidates.find((screen)=>screen.id===reported)||candidates.find((screen)=>screen.primary)||candidates[0];
      if(primary&&this.primarySlot>=0){this.primaryScreen=primary.id;this.multiOpening=true;const run=this.epoch;multi.open(primary.id,this.primarySlot,this.surface).catch(()=>{if(run===this.epoch&&this.multi===multi&&!this.closing){this.lastFailure='显示器解码器启动失败';if(this.macTarget){this.legacyRetryAvailable=true;}}}).then(()=>{if(run===this.epoch&&this.multi===multi){this.multiOpening=false;}});}
    }
    if(Date.now()-this.multiLogAt>=1000){
      this.multiLogAt=Date.now();
      try{multi.log(state,(screen:number,video:DecoderSample,capture:LegacyCaptureCounters):void=>{
        if(screen===this.primaryScreen){diag.addVideo(this.epoch,video,capture,peer.connectionInfo,peer.nackWrites);}
      });}catch(_){diag.addSession(this.epoch,'stats_skipped','rtp_stats');}
    }
    const stream=state.streams.find((item)=>item.screenId===this.primaryScreen);
    this.firstFrame=!this.multiOpening&&!!stream?.mappingConfirmed&&!!stream?.videoFrameObserved;
    if(stream&&stream.width>0&&stream.height>0){this.frameWidth=stream.width;this.frameHeight=stream.height;}
    if(this.firstFrame){diag.addSession(this.epoch,'first_render');this.primaryEverFrame=true;this.markTiming('frame');}
    this.videoText=this.firstFrame?'桌面画面已送显':this.multiOpening?'正在切换显示器，等待新画面':'准备显示画面';
    if(state.inventoryReceived){center.multiDisplay(state.screens,this.primaryScreen,this.firstFrame,stream?.error||'',
      this.firstFrame?stream?.width||0:0,this.firstFrame?stream?.height||0:0);}
    if(this.firstFrame&&!this.multiOpening&&this.windowActive&&this.foreground&&!this.inputPaused&&!this.watch&&!this.primaryClaiming&&!multi.isOwner(this.primaryScreen,'primary')){this.primaryClaiming=true;multi.claim(this.primaryScreen,'primary',()=>this.multi===multi&&this.windowActive&&this.foreground&&!this.inputPaused&&!this.watch&&this.firstFrame).then(()=>{this.primaryClaiming=false;},()=>{this.primaryClaiming=false;});}
  }
  async transferPrimary(surface:string):Promise<boolean>{const multi=this.multi,id=this.primaryScreen,run=this.epoch;if(!multi||id<0||!surface){return false;}this.releaseInputs();this.multiOpening=true;this.firstFrame=false;try{await multi.move(id,this.primarySlot,surface);if(run!==this.epoch||this.multi!==multi||this.closing){return false;}this.primaryScreen=-1;this.transferredScreen=id;this.transferredSlot=this.primarySlot;this.primarySlot=this.freeRendererSlot();this.primaryAttached=true;this.firstFrame=false;return true;}catch(_){return false;}finally{if(run===this.epoch&&this.multi===multi){this.multiOpening=false;}}}
  async restoreTransferredPrimary(screenId:number):Promise<boolean>{
    const multi=this.multi,run=this.epoch,old=this.primaryScreen,oldSlot=this.primarySlot,detachedSlot=this.transferredSlot,surface=this.surface;
    if(!multi||!surface||this.transferredScreen!==screenId||this.multiOpening){return false;}
    this.releaseInputs();this.multiOpening=true;this.firstFrame=false;this.primaryScreen=-1;
    try{
      if(old>=0){await multi.close(old,oldSlot);}
      if(run!==this.epoch||this.multi!==multi||this.closing){return false;}
      await multi.move(screenId,detachedSlot,surface);
      if(run!==this.epoch||this.multi!==multi||this.closing){return false;}
      this.primaryClosedWithSibling=false;this.primarySlot=detachedSlot;this.transferredSlot=-1;this.transferredScreen=-1;this.primaryScreen=screenId;this.primaryAttached=true;return true;
    }catch(_){
      if(old>=0&&run===this.epoch&&this.multi===multi&&!this.closing){try{await multi.open(old,oldSlot,surface);if(run===this.epoch&&this.multi===multi&&!this.closing){this.primaryScreen=old;}}catch(_){this.lastFailure='显示器恢复失败，请断开后重试';}}
      return false;
    }finally{if(run===this.epoch&&this.multi===multi){this.multiOpening=false;}}
  }
  get disconnectingAllWindows():boolean{return this.closing&&this.primaryClosedWithSibling;}
  disconnectAllWindows():Promise<void>{this.primaryClosedWithSibling=true;return this.cancel('user_disconnect','disconnect_all');}
  async closeMultiPrimary():Promise<void>{this.primaryClosedWithSibling=true;this.primaryAttached=false;const multi=this.multi,id=this.primaryScreen;if(!multi||id<0){return;}this.releaseInputs();this.primaryScreen=-1;this.firstFrame=false;try{await multi.close(id,this.primarySlot);}catch(_){} }
  async switchMultiPrimary(screenId:number):Promise<boolean>{
    const multi=this.multi,old=this.primaryScreen,surface=this.surface,run=this.epoch,slot=old<0?this.freeRendererSlot():this.primarySlot;if(!multi||!surface||slot<0||screenId===old||this.detachedScreens.has(screenId)||!multi.snapshot().screens.some((row)=>row.id===screenId)){return false;}
    this.releaseInputs();this.firstFrame=false;this.multiOpening=true;this.primaryScreen=-1;this.show('正在切换显示器，等待新画面');
    try{if(old>=0){await multi.close(old,slot);}if(run!==this.epoch||this.multi!==multi||this.closing){return false;}await multi.open(screenId,slot,surface);if(run!==this.epoch||this.multi!==multi||this.closing){return false;}this.primaryScreen=screenId;this.primarySlot=slot;this.primaryAttached=true;return true;}
    catch(_){if(run!==this.epoch||this.multi!==multi||this.closing){return false;}try{if(old<0){return false;}await multi.open(old,slot,surface);if(run!==this.epoch||this.multi!==multi||this.closing){return false;}this.primaryScreen=old;if(this.lastFailure==='多屏协商未完成，可选择单窗口重试'){this.lastFailure='';this.legacyRetryAvailable=false;}}catch(_){if(run===this.epoch&&this.multi===multi&&!this.closing){this.lastFailure='显示器恢复失败，请断开后重试';}}return false;}finally{if(run===this.epoch&&this.multi===multi){this.multiOpening=false;}}
  }
  private unlockPending:boolean=false;
  private unlockAttemptEpoch:number=-1;
  windowsUnlockAllowed():boolean{return !this.macTarget&&this.foreground&&this.windowActive&&this.busy&&!this.closing&&this.controlOpen&&this.controlEcho&&!this.watch&&!this.dataOnly&&!this.detailOwner&&this.selected.length>0&&this.selected!=='assistance';}
  macUnlockAllowed():boolean{return this.unlockDevice===this.selected&&this.unlockSlot===client.activeSlot()&&this.ownedMacDesktopActive();}
  private ownedMacDesktopActive(requireFocus:boolean=true):boolean{
    return this.ownedMacToolsAllowed&&this.foreground&&(!requireFocus||this.windowActive)&&this.busy&&!this.closing&&
      this.controlOpen&&this.controlEcho&&!this.dataOnly&&this.peerGeneration>0&&
      client.view.loggedIn&&!client.view.suspended&&
      client.view.devices.some((d)=>d.key===this.selected&&!d.current&&d.fields['platform']===4&&d.fields['status']==='CONNECTED');
  }
  async macUnlock(action:string,password:string=''):Promise<WindowsUnlockReply>{
    if(!this.macUnlockAllowed()||this.unlockPending){return {error:'session_unavailable'};}
    const run=this.epoch,key=this.selected,slot=this.unlockSlot,room=this.peerGeneration;this.unlockPending=true;
    let result:WindowsUnlockReply={error:'session_changed'};
    // A slow status read must never sit ahead of key/button releases on chain.
    // Mutating operations retain their normal ordering and both room checks.
    const pending=(action==='status'?Promise.resolve():this.chain).then(async()=>{
      if(run!==this.epoch||key!==this.selected||slot!==this.unlockSlot||room!==this.peerGeneration||!this.macUnlockAllowed()){return;}
      const raw: string = action==='status'?await macUnlockStatus(slot,room):action==='enroll'?await macUnlockEnroll(password,slot,room):action==='enable'?await macUnlockSetEnabled(true,slot,room):action==='disable'?await macUnlockSetEnabled(false,slot,room):action==='delete'?await macUnlockDelete(slot,room):action==='use'?await macUnlockUse(slot,room):'{"error":"invalid_action"}';
      if(run===this.epoch&&key===this.selected&&slot===this.unlockSlot&&room===this.peerGeneration&&this.macUnlockAllowed()){
        const reply=JSON.parse(raw) as WindowsUnlockReply;
        result={ok:reply.ok,available:reply.available,enrolled:reply.enrolled,enabled:reply.enabled,
          submissionAllowed:reply.submissionAllowed,reenrollmentRequired:reply.reenrollmentRequired,
          sent:reply.sent,pendingConfirmation:reply.pendingConfirmation,
          error:reply.error&&['unlock_send_failed','mac_unlock_retry_exhausted'].includes(reply.error)?reply.error:reply.error?'unlock_unavailable':undefined,
          reason:reply.reason&&['mac_gate_blocked','peer_identity_changed'].includes(reply.reason)?reply.reason:undefined};
      }
    }).catch(()=>{result={error:'secure_storage_or_bridge_unavailable'};});
    if(action!=='status'){this.chain=pending;}
    try{await pending;return result;}finally{password='';this.unlockPending=false;}
  }
  privacyWallpaperAllowed():boolean{
    return this.macTarget?this.ownedMacToolsAllowed&&this.foreground&&this.windowActive&&this.busy&&!this.closing&&
      this.controlOpen&&this.controlEcho&&!this.dataOnly&&this.peerGeneration>0:this.windowsUnlockAllowed();
  }
  macWallpaperScope():()=>boolean{
    const run=this.epoch,key=this.selected,room=this.peerGeneration;
    const slot=client.activeSlot(),owner=client.view.wallpaperAccountKey;
    return ():boolean=>this.macTarget&&this.privacyWallpaperAllowed()&&run===this.epoch&&key===this.selected&&
      room===this.peerGeneration&&slot===client.activeSlot()&&!!owner&&client.view.loggedIn&&!client.view.suspended&&
      owner===client.view.wallpaperAccountKey;
  }
  async privacyWallpaperRequest(action:string,selectedType:string='',presetId:string='',upload?:PrivacyUploadInfo,imageUrl?:string):Promise<string>{
    const uploading=action!=='list'&&action!=='select';
    if(!this.privacyWallpaperAllowed()||(uploading&&!this.macTarget)){return '{"error":"owned_desktop_required"}';}
    const run=this.epoch,key=this.selected,room=this.peerGeneration;
    const current=uploading?this.macWallpaperScope():():boolean=>run===this.epoch&&key===this.selected&&room===this.peerGeneration&&this.privacyWallpaperAllowed();
    let result='{"error":"session_changed"}';
    const command:PrivacyWallpaperCommand={op:'privacy_wallpaper_request',roomGeneration:this.macTarget?this.peerGeneration:undefined,deviceKey:key,action:action,selectedType:selectedType,presetId:presetId,upload:upload,imageUrl:imageUrl};
    this.chain=this.chain.then(async()=>{if(current()){result=await invoke(JSON.stringify(command));}}).catch(()=>{});
    await this.chain;return current()?result:'{"error":"session_changed"}';
  }
  async windowsUnlock(action:string,password:string=''):Promise<WindowsUnlockReply>{
    if(!this.windowsUnlockAllowed()||this.unlockPending){return {error:'session_unavailable'};}
    const run=this.epoch;const key=this.selected;this.unlockPending=true;
    let result:WindowsUnlockReply={error:'session_changed'};
    this.chain=this.chain.then(async()=>{
      if(run!==this.epoch||key!==this.selected||!this.windowsUnlockAllowed()){return;}
      if(action==='use'){if(this.unlockAttemptEpoch===run){result={error:'already_attempted'};return;}this.unlockAttemptEpoch=run;}
      const raw: string = action==='status'?await windowsUnlockStatus():action==='enroll'?await windowsUnlockEnroll(password):action==='enable'?await windowsUnlockSetEnabled(true):action==='disable'?await windowsUnlockSetEnabled(false):action==='delete'?await windowsUnlockDelete():action==='use'?await windowsUnlockUse():'{"error":"invalid_action"}';
      if(run===this.epoch&&key===this.selected&&this.windowsUnlockAllowed()){result=JSON.parse(raw) as WindowsUnlockReply;}
    }).catch(()=>{result={error:'secure_storage_or_bridge_unavailable'};});
    try{await this.chain;return result;}finally{password='';this.unlockPending=false;}
  }

  filesOnly:boolean=false;catalogOnly:boolean=false;lockOnly:boolean=false;terminalOnly:boolean=false;
  private portMappingOptions:PortMappingOptions|undefined=undefined;
  private mappingRules:Map<number,PortMappingOptions>=new Map();
  private mappingStates:Map<number,PortMappingStatus>=new Map();
  private mappingReady:boolean=false;
  private mappingObservers:Set<(status:PortMappingStatus)=>void>=new Set<(status:PortMappingStatus)=>void>();
  private get dataOnly():boolean{return this.filesOnly||this.catalogOnly||this.lockOnly||this.terminalOnly||!!this.portMappingOptions;}
  observePortMapping(fn:(status:PortMappingStatus)=>void):()=>void {
    this.mappingObservers.add(fn);
    this.mappingStates.forEach((status:PortMappingStatus)=>{if(this.mappingRules.has(status.ruleId)){fn(status);}});
    return ()=>{this.mappingObservers.delete(fn);};
  }
  canReusePortMapping(deviceKey:string):boolean {
    return this.busy&&!this.closing&&!this.detailOwner&&this.peer&&this.answered&&
      (this.portMappingOptions!==undefined?this.mappingReady:!this.dataOnly&&this.controlOpen&&this.controlEcho&&this.fileChannelOpen)&&
      /^[a-f0-9]{64}$/.test(deviceKey)&&deviceKey===this.selected&&!this.isHarmonyTarget()&&(!this.macTarget||this.ownedMacToolsAllowed);
  }
  private publishMapping(status:PortMappingStatus):void {
    const old=this.mappingStates.get(status.ruleId);
    if(old&&status.state===old.state&&status.activeConnections===old.activeConnections&&status.lastError===old.lastError&&status.bytesSent===old.bytesSent&&status.bytesReceived===old.bytesReceived){return;}
    this.mappingStates.set(status.ruleId,status);
    this.mappingObservers.forEach((fn:(status:PortMappingStatus)=>void)=>fn(status));
  }
  async joinPortMappingConfirmed(deviceKey:string,options:PortMappingOptions):Promise<boolean> {
    if(this.closing||this.detailOwner||!this.foreground||!this.windowActive||deviceKey!==this.selected||this.isHarmonyTarget()||
      (this.macTarget&&!this.ownedMacToolsAllowed)||
      this.mappingRules.has(options.ruleId)||!Number.isInteger(options.ruleId)||options.ruleId<1){return false;}
    if(this.busy&&!this.canReusePortMapping(deviceKey)){return false;}
    this.mappingRules.set(options.ruleId,options);
    this.publishMapping({ruleId:options.ruleId,state:'connecting',activeConnections:0,lastError:''});
    if(this.busy){
      const run=this.epoch;
      let started:boolean=false;
      this.chain=this.chain.then(async()=>{
        if(run!==this.epoch||this.closing){return;}
        if(this.macTarget&&!this.ownedMacToolsAllowed){this.mappingRules.delete(options.ruleId);this.publishMapping({ruleId:options.ruleId,state:'idle',activeConnections:0,lastError:''});return;}
        const result=await this.peerCommand({op:'port_mapping_start',deviceKey:deviceKey,confirmed:true,portMapping:options});
        if(run!==this.epoch||this.closing){return;}
        if(this.macTarget&&!this.ownedMacToolsAllowed){return;}
        if(result.portMapping){this.publishMapping(result.portMapping);started=true;return;}
        this.mappingRules.delete(options.ruleId);
        this.publishMapping({ruleId:options.ruleId,state:'error',activeConnections:0,lastError:result.error||'port_mapping_start_failed'});
      }).catch(()=>{
        if(run!==this.epoch||this.closing){return;}
        this.mappingRules.delete(options.ruleId);
        this.publishMapping({ruleId:options.ruleId,state:'error',activeConnections:0,lastError:'port_mapping_start_failed'});
      });
      await this.chain;
      if(!started&&run===this.epoch&&this.portMappingOptions&&!this.mappingRules.size&&!this.closing){await this.cancel('user_cancel');}
      return started;
    }
    this.portMappingOptions=options;
    this.mappingReady=false;
    await this.joinConfirmed(deviceKey);
    return this.busy&&!this.closing&&this.mappingRules.has(options.ruleId);
  }
  async stopPortMapping(ruleId?:number,deviceKey?:string):Promise<void> {
    if(deviceKey!==undefined&&deviceKey!==this.selected){return;}
    if(ruleId===undefined&&this.portMappingOptions){await this.cancel('user_cancel');return;}
    const run=this.epoch;
    this.chain=this.chain.then(async()=>{
      if(run!==this.epoch||this.closing){return;}
      const ids=ruleId===undefined?Array.from(this.mappingRules.keys()):[ruleId];
      for(const id of ids){await this.stopMappingRule(id,run);}
    });
    await this.chain;
  }
  private async stopMappingRule(id:number,run:number):Promise<void> {
    if(run!==this.epoch||this.closing||!this.mappingRules.has(id)){return;}
    const old=this.mappingStates.get(id);
    if(this.portMappingOptions&&this.mappingRules.size===1){await this.cancel(old?.state==='error'?old.lastError||'port_mapping_disconnected':'user_cancel');return;}
    try{
      const result=await this.peerCommand({op:'port_mapping_stop',ruleId:id});
      if(run!==this.epoch||this.closing){return;}
      if(!result.stopped){throw new Error('port_mapping_stop_failed');}
      this.mappingRules.delete(id);
      this.publishMapping({ruleId:id,state:old?.state==='error'?'error':'idle',activeConnections:0,lastError:old?.lastError||'',bytesSent:old?.bytesSent,bytesReceived:old?.bytesReceived});
      this.mappingStates.delete(id);
    }catch(_){if(run===this.epoch&&!this.closing){this.publishMapping({ruleId:id,state:old?.state||'listening',activeConnections:old?.activeConnections||0,lastError:'port_mapping_stop_failed'});}}
  }
  private async pollMappings(rows:PortMappingStatus[],run:number):Promise<void>{
    for(const row of rows){
      if(!this.mappingRules.has(row.ruleId)){continue;}
      if(row.state==='listening'){this.mappingReady=true;}
      this.publishMapping(row);
      if(row.state==='error'){await this.stopMappingRule(row.ruleId,run);}
      if(run!==this.epoch||this.closing){return;}
    }
  }
  async joinTerminalConfirmed(deviceKey:string):Promise<void>{if(this.busy||this.closing||this.detailOwner||!this.foreground||!this.windowActive||deviceKey!==this.selected||(this.macTarget&&!this.ownedMacToolsAllowed)){return;}this.terminalOnly=true;await this.joinConfirmed(deviceKey);}
  async joinCatalogConfirmed(deviceKey:string):Promise<void>{
    if(this.busy||this.closing||this.detailOwner||!this.foreground||deviceKey!==this.selected||
      (this.macTarget&&(!this.ownedMacToolsAllowed||!this.windowActive))){return;}
    this.catalogOnly=true;await this.joinConfirmed(deviceKey);
  }
  async catalogCommand(command:AdvancedCommand):Promise<string>{
    const run=this.epoch,key=this.selected,room=this.peerGeneration;
    const allowed=():boolean=>run===this.epoch&&key===this.selected&&room===this.peerGeneration&&!this.filesOnly&&!this.detailOwner&&!this.watch&&
      command.op==='peer_catalog'&&this.foreground&&this.windowActive&&this.busy&&!this.closing&&this.controlOpen&&
      (!this.macTarget||(this.ownedMacToolsAllowed&&(!this.dataOnly||this.catalogOnly)&&this.peerGeneration>0&&
        !(this.catalogOnly&&(command.event as DisplayAction)?.action==='launch')));
    if(!allowed()){return '{"error":"catalog_session_required"}';}
    let result='{"error":"session_changed"}';
    this.chain=this.chain.then(async()=>{
      if(allowed()){result=await invoke(JSON.stringify({op:command.op,event:command.event,roomGeneration:this.macTarget?this.peerGeneration:undefined}));}
    }).catch(()=>{});
    await this.chain;return allowed()?result:'{"error":"session_changed"}';
  }
  async joinFilesConfirmed(deviceKey:string):Promise<void>{if((this.macTarget&&!this.ownedMacToolsAllowed)||this.busy||this.closing||this.detailOwner||!this.foreground||deviceKey!==this.selected){return;}this.filesOnly=true;await this.joinConfirmed(deviceKey);}
  private fileDiagnostic:string='';
  async filesCommand(command:AdvancedCommand):Promise<string>{if(!this.filesOnly||!['peer_files_prepare','peer_files_status','peer_files_read'].includes(command.op)){return '{"error":"files_session_required"}';}const raw=await this.advancedCommand(command);if(command.op!=='peer_files_read'){try{const state=JSON.parse(raw) as FileDiagnostic;const summary='state='+(state.state||'')+' error='+(state.error||'')+' sent='+(state.sentMessages||0)+' acks='+(state.correlatedAcks||0)+' entries='+(state.entries?.length||0);if(summary!==this.fileDiagnostic){this.fileDiagnostic=summary;hilog.info(0x0303,'UUFiles','%{public}s',summary);}}catch(_){}}return raw;}
  private viewerWidth:number=1280;private viewerHeight:number=720;private viewerRefresh:number=30;private viewerKnown:boolean=false;
  private videoPreferences:RemotePreferences|undefined;
  private pendingViewerFps:number=0;
  setVideoPreferences(value:RemotePreferences):void{this.videoPreferences=value;}
  setViewerDisplay(width:number,height:number,refresh:number):void {
    if(width>=2&&width<=16384&&height>=2&&height<=16384){
      this.viewerWidth=Math.floor(width);this.viewerHeight=Math.floor(height);this.viewerKnown=true;
      this.viewerRefresh=refresh>=1&&refresh<=1000?Math.round(refresh):30;
    }
  }
  private detailOwner:number=0;private detailSerial:number=0;private detailLock:boolean=false;
  get detailSessionActive():boolean{return this.detailOwner!==0;}
  acquireDetailSession(lock:boolean):number{if(this.detailOwner||this.busy||this.closing){return 0;}this.detailOwner=++this.detailSerial;this.detailLock=lock;this.watch=true;this.inputPaused=true;this.notifyState();return this.detailOwner;}
  ownsDetailSession(owner:number):boolean{return owner>0&&this.detailOwner===owner;}
  async selectDetailDevice(owner:number,key:string,name:string):Promise<boolean>{if(!this.ownsDetailSession(owner)||this.busy||this.closing){return false;}const r=await this.command({op:'select_device',deviceKey:key});if(!this.ownsDetailSession(owner)||!r.selectionValid||(this.detailLock&&r.macTarget)){return false;}this.cursorTargetOs=r.macTarget?'mac':'';this.cursorCaptureFlag=false;this.resetCursorShape();this.selected=key;this.harmonyTargetKey=r.harmonyHost===true?key:'';this.deviceName=name;return true;}
  detailSurface(owner:number,id:string,width:number,height:number):void{if(this.ownsDetailSession(owner)){this.setSurface(id);this.setViewport(width,height);}}
  clearDetailSurface(owner:number,id:string):void{if(this.ownsDetailSession(owner)){this.surfaceDestroyed(id);}}
  async cancelDetailSession(owner:number):Promise<void>{if(this.ownsDetailSession(owner)&&(this.busy||this.closing||this.selected.length>0)){await this.cancel('user_cancel',
    this.detailLock?'lock_screen':!client.view.loggedIn?'logout':!this.windowActive||!this.foreground?'live_preview_blur':'live_preview_close');}}
  async releaseDetailSession(owner:number):Promise<void>{if(!this.ownsDetailSession(owner)){return;}await this.cancelDetailSession(owner);if(this.ownsDetailSession(owner)){this.detailOwner=0;this.detailLock=false;this.watch=false;this.inputPaused=false;this.notifyState();}}
  async joinDetailLockConfirmed(owner:number,key:string):Promise<void>{if(!this.ownsDetailSession(owner)||!this.detailLock||this.busy||this.closing||!this.foreground||!this.windowActive||this.selected!==key){return;}this.lockOnly=true;await this.joinConfirmed(key);}
  private detailSettingAllowed(request:SettingRequest):boolean{return !this.detailOwner||(request.kind==='watch'&&request.enabled===true)||(this.detailLock&&request.kind==='lock_now'&&request.confirmed===true);}
  private advancedPending:number=0;
  private foreground:boolean=true;
  private windowActive:boolean=true;
  private subKeyboardActive:boolean=false;
  get windowFocused():boolean{return this.windowActive;}
  setSubKeyboardActive(value:boolean):void{this.subKeyboardActive=value;}
  setWindowActive(value:boolean):void{
    if(value&&!this.foreground){return;}
    this.windowActive=value;if(value||this.portMappingOptions){return;}deviceLockRequest.cancel();this.releaseInputs();
    if(this.macTarget){this.show(this.filesOnly?'窗口失焦，已暂停文件操作。':'窗口失焦，已暂停 Mac 键鼠输入。');return;}
    if(this.terminalOnly){this.show('窗口失焦：终端输入已暂停，会话仍保留。');return;}
    if(this.busy&&!this.closing&&this.peer&&(!this.macTarget||this.ownedMacToolsAllowed)){const run=this.epoch;const event:TerminalCommand={action:'detach_selected'};const close:Command={op:'peer_terminal',event:event};this.chain=this.chain.then(async()=>{if(run!==this.epoch||!this.peer||this.closing){return;}await invoke(JSON.stringify(close));}).catch(()=>{});}
    this.show('窗口失焦：已撤销待执行锁屏并关闭终端，防窥保持开启。');
  }

  setForeground(value:boolean,activateWindow:boolean=true):void{this.foreground=value;if(!value||activateWindow){this.setWindowActive(value);}if(!value&&!this.portMappingOptions){try{micNative.stop();}catch(_){}const microphoneEvent:ClipboardEvent={action:'stop'};const microphone:AdvancedCommand={op:'peer_microphone',event:microphoneEvent};if(!this.macTarget){this.advancedCommand(microphone);}try{audioStop();}catch(_){}if(this.peer&&!this.dataOnly&&this.peerGeneration){const event:ClipboardEvent={action:'disable'};const command:AdvancedCommand={op:'peer_clipboard',event:event};this.advancedCommand(command);}}}

  private mobileDesktopKey: string = '';
  private mobileDesktopReturn: MobileDesktopReturn | undefined = undefined;
  private mobileAccount: string = '';
  private mobileSlot: number = -1;

  setMobileDesktopRoute(key: string): void {
    if (!key || this.mobileDesktopKey !== key) { this.mobileDesktopReturn = undefined; }
    this.mobileDesktopKey = /^[a-f0-9]{64}$/.test(key) ? key : '';
    this.mobileAccount = this.mobileDesktopKey ? client.view.wallpaperAccountKey || '' : '';
    this.mobileSlot = this.mobileDesktopKey ? client.activeSlot() : -1;
  }

  checkMobileAccount(): void {
    this.checkProbeOwner();
    if (!this.mobileDesktopKey || (client.view.loggedIn && this.mobileSlot === client.activeSlot() &&
        this.mobileAccount === client.view.wallpaperAccountKey)) { return; }
    const previousSlot = this.mobileSlot;
    const owned = this.selected === this.mobileDesktopKey;
    this.setMobileDesktopRoute('');
    if (owned && !this.closing) {
      this.cancel('account_changed', client.view.loggedIn ? 'account_switch' : 'logout', previousSlot);
    }
  }

  suspendMobileDesktop(): void {
    this.checkMobileAccount();
    this.clearSurfaceDeadline();
    const key = this.mobileDesktopKey;
    const account = client.view.loggedIn ? client.view.wallpaperAccountKey : '';
    const active = this.busy && this.selected === key && !this.detailOwner &&
      !this.dataOnly;
    const previous = this.mobileDesktopReturn;
    if (key && account && (active || (previous?.claimed && previous.accountKey === account))) {
      this.mobileDesktopReturn = { deviceKey: key, accountKey: account, watch: active ? this.watch : !!previous?.watch,
        macTarget: active ? this.macTarget : !!previous?.macTarget,
        harmonyHost: active ? this.harmonyDesktop : !!previous?.harmonyHost,
        expiresAt: 0, claimed: false };
    } else {
      this.mobileDesktopReturn = undefined;
    }
    this.setForeground(false);
    if (this.busy && !this.closing && !this.mobileDesktopReturn) { this.cancel('application_background'); }
  }

  resumeMobileDesktop(authReady: Promise<void>): void {
    this.checkMobileAccount();
    this.setForeground(true);
    const intent = this.mobileDesktopReturn;
    if (intent) {
      intent.expiresAt = Date.now() + 30000;
      intent.authReady = authReady;
      if (this.controlOpen && !this.legacyEverFrame) { this.controlOpenedAt = Date.now(); }
    }
    this.restoreSurface();
    this.show(this.text);
  }

  takeMobileDesktopReturn(key: string): MobileDesktopReturn | undefined {
    const intent = this.mobileDesktopReturn;
    if (!intent || intent.claimed || !intent.expiresAt || this.busy || this.closing || this.selected ||
        intent.deviceKey !== key || !this.mobileDesktopReturnCurrent(intent)) { return undefined; }
    if (Date.now() > intent.expiresAt) {
      this.mobileDesktopReturn = undefined;
      return undefined;
    }
    intent.claimed = true;
    diag.addSession(this.epoch,'reconnect','auto_recover');
    hilog.info(0x0303, 'UUP0', 'mobile_desktop_reconnect');
    return intent;
  }

  mobileDesktopReturnCurrent(intent: MobileDesktopReturn): boolean {
    return this.foreground && this.mobileDesktopReturn === intent && this.mobileDesktopKey === intent.deviceKey &&
      this.mobileSlot === client.activeSlot() &&
      client.view.loggedIn && client.view.wallpaperAccountKey === intent.accountKey;
  }

  finishMobileDesktopReturn(intent: MobileDesktopReturn): void {
    if (this.mobileDesktopReturn === intent) { this.mobileDesktopReturn = undefined; }
  }

  private peerGeneration:number=0;
  private clipboardRevision:number=0;
  private settingRevision:number=0;
  private cancelSettingsNow():void {
    if(!this.peer||this.dataOnly||!this.peerGeneration){return;}
    try{cancelNativeSettings(this.peerGeneration,++this.settingRevision);}catch(_){}
  }
  private revokeClipboardNow():boolean {
    this.clipboardRevision++;
    if(!this.peer||this.dataOnly||!this.peerGeneration){return false;}
    try{return revokeNativeClipboard(this.peerGeneration,this.clipboardRevision)===true;}catch(_){return false;}
  }
  get desktopFileRevision():number{return this.clipboardRevision;}
  private desktopAccount:string='';
  private desktopDevice:string='';
  private desktopSlot:number=-1;
  get macClipboardOwner():boolean{
    return this.desktopSlot===client.activeSlot()&&this.desktopDevice===this.selected&&this.ownedMacDesktopActive(false)&&!!this.desktopAccount&&
      this.desktopAccount===(client.view.accountIdentity||client.view.wallpaperAccountKey);
  }
  get windowsClipboardOwner():boolean{
    return this.windowsTarget&&!this.watch&&!this.dataOnly&&!this.detailOwner&&!this.assistancePending&&
      this.selected!=='assistance'&&this.desktopSlot===client.activeSlot()&&this.desktopDevice===this.selected&&
      !!this.desktopAccount&&this.desktopAccount===(client.view.accountIdentity||client.view.wallpaperAccountKey)&&
      !client.view.suspended&&this.foreground&&this.busy&&!this.closing&&this.controlOpen&&this.controlEcho&&this.peerGeneration>0&&
      client.view.devices.some((d)=>d.key===this.selected&&!d.current&&d.fields['platform']===1&&d.fields['status']==='CONNECTED');
  }
  // While dragging from another PC window the source may still own focus.
  // Only stage the confirmation then. Every FILE command requires active focus.
  get desktopDropEligible():boolean{return (this.macClipboardOwner||this.windowsClipboardOwner)&&this.firstFrame&&this.filesReady;}
  get desktopFilesReady():boolean{return this.desktopDropEligible&&this.windowActive;}
  private macFilesForbidden(command:AdvancedCommand):boolean {
    if(command.op.startsWith('peer_files_')&&command.event){
      const event=command.event as FilesEvent;
      if(event.desktopSource!==undefined){
        if(event.op==='cancel'){return !(this.ownedMacToolsAllowed||this.windowsClipboardOwner)||this.dataOnly||event.clipboardRevision!==this.clipboardRevision;}
        return !this.desktopFilesReady||event.clipboardRevision!==this.clipboardRevision;
      }
    }
    return this.macTarget&&command.op.startsWith('peer_files_')&&(!this.ownedMacToolsAllowed||(this.dataOnly&&!this.filesOnly));
  }
  private macVirtualForbidden(command:AdvancedCommand):boolean {
    if(!this.macTarget||command.op!=='peer_advanced'){return false;}
    const action=(command.event as DisplayAction)?.action;
    if(action!=='create_virtual_screen'&&action!=='delete_virtual_screen'){return false;}
    return !this.ownedMacToolsAllowed||this.dataOnly||!this.windowActive||this.watch||!this.controlEcho||this.multiMode;
  }
  private advancedAllowed(command:AdvancedCommand):boolean {if(this.macFilesForbidden(command)||this.macVirtualForbidden(command)){return false;}
    if(this.macTarget&&this.filesOnly&&!['peer_files_prepare','peer_files_status','peer_files_read'].includes(command.op)){return false;}
    if(this.macTarget&&command.op==='peer_advanced'){
      const event=command.event as DisplayAction;
      if(event?.action!=='status'&&this.latestDisplay?.basicInputOnly){return false;}
      if((this.selected==='assistance'||this.assistancePending)&&event?.action!=='status'){return false;}
      if(event?.action!=='status'&&(this.latestDisplay?.virtualDisplay?.pending||this.latestDisplay?.superScreen?.state==='pending')){return false;}
      if((event?.action==='super_screen'||typeof event?.dpiScale==='number'||
        (event?.action==='switch_screen'&&this.latestDisplay?.screens.some((row)=>row.id===event.id&&row.screenType===2)))&&
        (!this.ownedMacToolsAllowed||this.dataOnly||!this.windowActive||!this.controlEcho||this.multiMode)){return false;}
    }
    if((this.watch||this.dataOnly||this.assistancePending||this.selected==='assistance')&&command.op==='peer_clipboard'&&!['disable','status'].includes((command.event as ClipboardEvent)?.action)){return false;}if(this.foreground){return true;}return (command.op==='peer_microphone'&&command.event!==undefined&&(command.event as ClipboardEvent).action==='stop')||command.op==='peer_clipboard'&&command.event!==undefined&&(command.event as ClipboardEvent).action==='disable';}
  async advancedCommand(command:AdvancedCommand,stillValid?:()=>boolean):Promise<string>{
    if(this.macFilesForbidden(command)||this.macVirtualForbidden(command)){return '{"error":"mac_desktop_only"}';}
    const clipboard=command.op==='peer_clipboard';
    if(clipboard&&(command.event as ClipboardEvent)?.action==='disable'){
      // Revocation is local and synchronous. Only the remote echo uses the send queue.
      if(!this.peer||this.dataOnly||this.detailOwner){return '{"error":"no_active_peer"}';}
      if(!this.revokeClipboardNow()){
        if(!this.closing){this.cancel('clipboard_revoke_failed');}
        return '{"error":"clipboard_revoke_failed"}';
      }
      const run=this.epoch,revision=this.clipboardRevision;
      if(!this.closing&&this.controlOpen){
        this.chain=this.chain.then(async()=>{
          if(run!==this.epoch||revision!==this.clipboardRevision||this.closing||!this.peer){return;}
          await invoke(JSON.stringify({op:command.op,event:command.event,roomGeneration:this.peerGeneration,clipboardRevision:revision}));
        }).catch(()=>{});
      }
      return '{"listening":false,"persistent":false}';
    }
    const revision=this.clipboardRevision;
    if(this.detailOwner||!this.advancedAllowed(command)||!this.busy||this.closing||!this.controlOpen){return '{"error":"active_foreground_session_required"}';}
    if(!['peer_advanced','peer_clipboard','peer_files_prepare','peer_files_status','peer_files_read','peer_microphone'].includes(command.op)){return '{"error":"advanced_operation_not_allowed"}';}
    const file=command.op==='peer_files_prepare'?command.event as FilesEvent:undefined;
    const desktopCancel=file?.desktopSource!==undefined&&file.op==='cancel';
    if(this.advancedPending>=(desktopCancel?9:8)){return '{"error":"advanced_queue_limit"}';}this.advancedPending++;
    const switching=command.op==='peer_advanced'&&command.event!==undefined&&(command.event as DisplayAction).action==='switch_screen';
    const event=command.event as DisplayAction;
    const changing=switching || (this.macTarget&&command.op==='peer_advanced'&&
      (event?.action==='super_screen'||(event?.action==='delete_virtual_screen'&&event.id===this.latestDisplay?.selectedScreen)));
    const previousBlock=this.displayBlocked,displayEpoch=this.displayEpoch,room=this.peerGeneration;
    if(changing){this.displayBlocked=true;this.releaseInputs();}
    const run=this.epoch;let result:string='{"error":"session_changed"}';this.chain=this.chain.then(async()=>{if(run!==this.epoch||room!==this.peerGeneration||this.closing||!this.peer||this.detailOwner||!this.advancedAllowed(command)||(clipboard&&revision!==this.clipboardRevision)||(stillValid&&!stillValid())){
        if(changing&&this.macTarget&&run===this.epoch&&room===this.peerGeneration&&displayEpoch===this.displayEpoch){this.displayBlocked=previousBlock;}
        return;
      }
      const payload=clipboard?JSON.stringify({op:command.op,event:command.event,roomGeneration:this.peerGeneration,clipboardRevision:revision}):
        ((this.macTarget&&command.op==='peer_advanced')||
        (command.op.startsWith('peer_files_')&&(this.macTarget||(command.event as FilesEvent)?.desktopSource!==undefined)))?JSON.stringify({op:command.op,event:command.event,roomGeneration:this.peerGeneration}):JSON.stringify(command);
      result=await invoke(payload);
      if(run!==this.epoch||room!==this.peerGeneration||this.closing){result='{"error":"session_changed"}';return;}
      if(changing||(this.macTarget&&command.op==='peer_advanced')){
        const state=JSON.parse(result) as DisplayState;
        if(state.displayEpoch!==undefined){
          if(this.macTarget){this.latestDisplay=state;}
          if(changing){this.displayState(state);}
        }else if(changing&&displayEpoch===this.displayEpoch){this.displayBlocked=previousBlock;}
      }
      if(this.macFilesForbidden(command)||this.macVirtualForbidden(command)||(clipboard&&revision!==this.clipboardRevision)){
        // Focus may be lost while native prepare is in flight. Return only
        // its cleanup generation, never file data or directory entries.
        const generation=file?.desktopSource!==undefined?(JSON.parse(result) as FilesEvent).generation:undefined;
        result=generation?JSON.stringify({state:'canceled',generation:generation,error:'session_changed'}):'{"error":"session_changed"}';
      }
    }).catch(()=>{
      if(changing&&run===this.epoch&&room===this.peerGeneration&&displayEpoch===this.displayEpoch){this.displayBlocked=previousBlock;}
      result='{"error":"advanced_bridge_failed"}';
    });
    await this.chain;this.advancedPending=Math.max(0,this.advancedPending-1);return result;
  }
  private terminalPending:boolean=false;
  async terminalCommand(event:TerminalCommand,closing:boolean=false,current:()=>boolean=()=>true):Promise<string>{
    const macForbidden=():boolean=>this.macTarget&&(!this.ownedMacToolsAllowed||(this.dataOnly&&!this.terminalOnly));
    if(macForbidden()){return '{"error":"mac_desktop_only"}';}
    const terminalAction=event.action;const cleanup=closing&&(terminalAction==='close'||terminalAction==='detach_selected'||terminalAction==='detach');
    if(!current()||((!this.foreground||!this.windowActive||this.watch||this.detailOwner!==0)&&!cleanup)||!this.busy||this.closing||!this.controlOpen||(this.terminalPending&&!cleanup)){return '{"error":"terminal_session_unavailable"}';}
    const command:Command={op:'peer_terminal',event:event};
    const run=this.epoch;this.terminalPending=true;let result='{"error":"session_changed"}';
    this.chain=this.chain.then(async()=>{if(run!==this.epoch||!current()||macForbidden()||!this.busy||this.closing||((!this.foreground||!this.windowActive||this.watch||this.detailOwner!==0)&&!cleanup)){return;}result=await invoke(JSON.stringify(command));if(run!==this.epoch||macForbidden()){result='{"error":"session_changed"}';}}).catch(()=>{result='{"error":"terminal_bridge_failed"}';});
    try{await this.chain;return result;}finally{this.terminalPending=false;}
  }
  watch:boolean=false;inputPaused:boolean=false;displayBlocked:boolean=false;displayText:string='';private displayEpoch:number=0;private metricsAt:number=0;
  private directLockIntent:boolean=false;
  setDirectLockIntent(value:boolean):void{this.directLockIntent=value===true;}
  private rejectedInventories:number=0;
  private readOnlyInventory:boolean=false;
  private readOnlyFrameVisible:boolean=false;
  private inventoryReleasePending:boolean=false;
  private inventoryNeedsFrame:boolean=false;
  private revokedReadOnlyEpoch:number=-1;
  private signalingCandidates:number=0;
  private signalingCandidateIndex:number=0;
  private candidateSwitching:boolean=false;
  private controlAckReceived:boolean=false;
  get readOnlyFrameRendered():boolean{return this.busy&&!this.closing&&this.readOnlyFrameVisible;}
  private warnedInventoryEpoch:number=-1;
  private recordInventory(epoch:number,state:MacInventoryDiagnostics,reason:string,blocked:boolean):void{
    if(!state.inventorySummary){return;}
    diag.addInventory(epoch,state.inventorySummary,reason,blocked,state.firstInventoryAnomaly);
    const native=state.firstInventoryAnomaly;
    const first=native?.summary&&diag.isInventoryAnomaly(native.summary,native.reason)?native:undefined;
    if(this.warnedInventoryEpoch!==epoch&&(first||diag.isInventoryAnomaly(state.inventorySummary,reason))){
      this.warnedInventoryEpoch=epoch;
      const detail=first?.summary?diag.inventoryDetail(first.summary,first.reason,first.blocked):
        diag.inventoryDetail(state.inventorySummary,reason,blocked);
      hilog.warn(0x0303,'UUP0','first_inventory_anomaly%{public}s',detail);
    }
  }
  private displayState(state:DisplayState):void {
    const wasReadOnly=this.readOnlyInventory;
    this.readOnlyInventory=this.macTarget&&!this.multi&&inventoryReadOnly(state);
    if(!this.readOnlyInventory&&!this.inventoryNeedsFrame){this.readOnlyFrameVisible=false;}
    if(this.macTarget&&state.inventorySummary){
      const reason=state.trackAmbiguous?'screen_track_ambiguous':state.inventoryReceived?'':state.lastInventoryRejection||'unknown';
      this.recordInventory(this.epoch,state,state.inventoryReason??reason,state.inventoryBlocked??state.inputBlocked);
    }
    // A rejection and recovery can both arrive between two metrics samples.
    const revoked=this.macTarget&&!this.multi&&!wasReadOnly&&
      (this.readOnlyInventory||(state.rejectedInventories||0)>this.rejectedInventories);
    if(revoked){
      this.inventoryNeedsFrame=true;
      this.revokedReadOnlyEpoch=state.displayEpoch;
      this.inventoryReleasePending=!this.watch&&!this.detailOwner;
    }
    if(state.displayEpoch!==this.displayEpoch){this.revokedReadOnlyEpoch=-1;}
    if(!this.macTarget||this.watch||this.detailOwner){this.inventoryReleasePending=false;}
    if(this.macTarget&&(state.displayEpoch!==this.displayEpoch||this.inventoryNeedsFrame&&!this.readOnlyInventory)){
      this.firstFrame=false;
    }
    if(state.displayEpoch!==this.displayEpoch||revoked){
      this.displayEpoch=state.displayEpoch;this.pendingPointer=undefined;this.discardTabletMove();
      this.inputGeneration++;this.resetInputObservers();
    }
    if((state.rejectedInventories||0)>this.rejectedInventories){
      this.rejectedInventories=state.rejectedInventories||0;
      diag.addSession(this.epoch,'inventory_rejected',state.lastInventoryRejection||'unknown');
      if(state.inventoryReceived&&!state.trackAmbiguous){diag.addSession(this.epoch,'inventory_restored');}
    }else if(wasReadOnly&&state.inventoryReceived&&!state.trackAmbiguous){diag.addSession(this.epoch,'inventory_restored');}
    this.displayBlocked=state.inputBlocked||this.inventoryReleasePending;this.displayText=displayStatus(state);
  }
  pauseInput(value:boolean):void{if(this.closing){return;}this.inputPaused=value;if(value){this.releaseInputs();}}
  async setting(request:SettingRequest,rememberFps:boolean=true):Promise<string>{
    if(request.kind==='fps'&&rememberFps){this.pendingViewerFps=0;}
    if(this.multi&&['resolution','quality','fps','chroma'].includes(request.kind)){return '{"error":"multi_screen_setting_unavailable"}';}
    if(this.filesOnly||this.catalogOnly||!this.detailSettingAllowed(request)){return '{"error":"detail_read_only_session"}';}
    if(!this.busy||!this.controlOpen||this.closing){return JSON.stringify({error:"control_not_open"});}
    const lockSetting=request.kind==='lock_now'||request.kind==='auto_lock';
    const ownedLock=!this.macTarget&&!this.assistancePending&&/^[a-f0-9]{64}$/.test(this.selected)&&request.kind==='lock_now';
    const detailLockAllowed=ownedLock&&!!this.detailOwner&&this.detailLock===true;
    const directLockAllowed=ownedLock&&this.directLockIntent===true;
    if(directLockAllowed){this.directLockIntent=false;}
    if(lockSetting&&!detailLockAllowed&&!directLockAllowed&&(this.watch||this.selected==='assistance'||this.assistancePending||!!this.detailOwner)){
      return '{"error":"lock_setting_role_forbidden"}';
    }
    if(this.macTarget){
      if((this.selected==='assistance'||this.assistancePending)&&request.kind!=='watch'){return '{"error":"mac_desktop_only"}';}
      if(request.kind==='privacy'){
        if(request.value===3){return '{"error":"mac_privacy_screenoff_unsupported"}';}
        if(request.value!==1&&request.value!==2){return '{"error":"invalid_privacy_mode"}';}
        if(request.value===2&&center.view.privacySupport!==1&&center.view.privacySupport!==2){return '{"error":"remote_privacy_capability_required"}';}
        if(request.value===1&&center.view.privacySupport<1&&!center.view.privacyOwned){return '{"error":"remote_privacy_capability_required"}';}
      }
      if(request.kind==='auto_lock'&&!center.view.autoLockSupported){return '{"error":"remote_auto_lock_capability_required"}';}
    }
    const room=this.peerGeneration;
    const macOwned=this.macTarget&&['host_mute','reboot','shutdown','fps'].includes(request.kind);
    if(macOwned){
      if(!this.ownedMacToolsAllowed||this.dataOnly||!this.peerGeneration){return '{"error":"mac_desktop_only"}';}
      if(!this.foreground||!this.windowActive){return '{"error":"active_foreground_session_required"}';}
      if(!this.controlEcho){return '{"error":"control_echo_required"}';}
      if(request.kind!=='fps'&&request.confirmed!==true){return '{"error":"explicit_remote_state_confirmation_required"}';}
    }
    if(["lock_now","reboot","shutdown","privacy"].includes(request.kind)&&(!this.foreground||!this.windowActive)){return '{"error":"active_foreground_session_required"}';}
    const run=this.epoch;const target=this.selected;if(request.kind==='watch'&&request.enabled){try{micNative.stop();}catch(_){}this.watch=true;this.releaseInputs();}
    const revision=this.settingRevision;
    const resolution=request.kind==='resolution';const previousBlock=this.displayBlocked;if(resolution){this.displayBlocked=true;this.releaseInputs();}
    let reply:string='{"error":"session_changed"}';
    const revokeTools=this.macTarget&&request.kind==='watch'&&request.enabled===true;
    let watchConfirmed=false;
    this.chain=this.chain.then(async()=>{
      if(run!==this.epoch||!this.busy||this.closing||!this.detailSettingAllowed(request)||(["lock_now","reboot","shutdown","privacy"].includes(request.kind)&&(!this.foreground||!this.windowActive))){return;}
      const privacy=request.kind==='privacy';
      const before=privacy?this.multi?.snapshot():undefined;
      const previousScreen=this.primaryScreen;
      const previousMode=center.view.privacyCurrent;
      if(privacy){this.privacySwitchUntil=0;}
      if(macOwned&&(room!==this.peerGeneration||!this.ownedMacToolsAllowed||this.selected!==target||this.dataOnly||!this.foreground||!this.windowActive||!this.controlEcho)){return;}
      const cancellable=macOwned||privacy||request.kind==='auto_lock';
      if(cancellable&&revision!==this.settingRevision){reply='{"error":"setting_cancelled"}';return;}
      if(lockSetting&&!detailLockAllowed&&!directLockAllowed&&this.watch){reply='{"error":"lock_setting_role_forbidden"}';return;}
      reply=await invoke(JSON.stringify({op:"peer_setting",event:request,roomGeneration:cancellable?this.peerGeneration:undefined,settingRevision:cancellable?revision:undefined}));
      if(run!==this.epoch||this.closing){reply='{"error":"session_changed"}';return;}
      const p=JSON.parse(reply) as SettingReply;
      if(before?.inventoryReceived&&p.sent&&!p.error&&p.remoteAck!==false&&typeof request.value==='number'&&
        (request.value===3||previousMode===3)&&previousScreen>=0&&previousScreen===this.primaryScreen&&
        before.screens.some((s)=>s.id===previousScreen)){
        this.privacySwitchInventory=before.screens.map((s)=>s.id);
        this.privacySwitchScreen=previousScreen;
        this.privacySwitchMode=request.value;
        this.privacySwitchUntil=Date.now()+10000;
      }
      if(p.cursorCaptureWire!==undefined){
        hilog.info(0x0303,'UUCursor','stage=setting run=%{public}d kind=%{public}s seq=%{public}d flag=%{public}d sent=%{public}d',
          run,request.kind,p.seq??0,p.cursorCaptureWire,p.sent?1:0);
      }
      if(p.sent&&request.kind==='fps'&&rememberFps&&typeof request.value==='number'){await this.videoPreferences?.saveTargetFps(target,request.value);}
      if(resolution){if(p.display){this.displayState(p.display);}else if(!p.sent){this.displayBlocked=previousBlock;}}
      if(request.kind==='watch'&&p.localApplied){
        watchConfirmed=p.watch===true;
        this.watch=revokeTools||!!p.watch;this.recordContext();
        if(this.macTarget&&watchConfirmed){
          this.mappingReady=false;
          this.mappingRules.forEach((rule:PortMappingOptions)=>this.publishMapping({ruleId:rule.ruleId,state:'idle',activeConnections:0,lastError:''}));
          this.mappingRules.clear();this.mappingStates.clear();
        }
      }
      hilog.info(0x0303,'UUS5','setting sent=%{public}d local=%{public}d',p.sent?1:0,p.localApplied?1:0);
    }).catch(()=>{reply='{"error":"setting_bridge_failed"}';});
    await this.chain;
    if(revokeTools&&!watchConfirmed&&run===this.epoch&&!this.closing){await this.cancel('watch_revoke_failed');}
    return reply;
  }
  private portraitStatus:PortraitFrameStatus[]=[];private lastFrameDiagnostic:string='';private lastReportDiagnostic:string='';private lastConfigDiagnostic:string='';private lastCaptureDiagnostic:string='';private lastRtpDiagnosticAt:number=0;private latestDisplay:DisplayState|undefined=undefined;
  private async readMetrics(run:number=this.epoch):Promise<void>{
    if(Date.now()-this.metricsAt<(this.displayBlocked?200:1000)||!this.peer||this.closing){return;}
    this.metricsAt=Date.now();
    try{await this.sampleMetrics(run);}
    catch(_){if(run===this.epoch){diag.addSession(run,'stats_skipped','video_stats');}}
  }
  private async sampleMetrics(run:number):Promise<void>{
    let v=JSON.parse(videoMetrics()) as DecoderSample;
    const p=JSON.parse(await invoke(JSON.stringify({op:'peer_metrics'}))) as NetworkSample;
    if(run!==this.epoch||this.closing){return;}
    if(p?.error==='no_active_peer'){await this.cancel('peer_failed');return;}
    if(!p||p.error||!p.center||!Array.isArray(p.center.settings)||!p.center.reported||!p.loss||
      (p.loss.lossPercent!==null&&!Number.isFinite(p.loss.lossPercent))||
      (p.display&&(!Number.isInteger(p.display.displayEpoch)||typeof p.display.inputBlocked!=='boolean'||
        !Array.isArray(p.display.screens)))){
      diag.addSession(run,'stats_skipped','peer_metrics');return;
    }
    const rtt=p.rttMs;
    if(rtt!==null&&rtt!==undefined&&Number.isFinite(rtt)&&rtt>0){this.lastLinkRttMs=rtt;this.lastLinkRttAt=Date.now();}
    const multi=this.multi;
    if(multi){
      const stream=multi.snapshot().streams.find((row)=>row.screenId===this.primaryScreen);
      if(stream&&stream.renderSlot!==null&&stream.generation!==null){
        v=JSON.parse(videoSlotMetrics(stream.renderSlot,stream.generation)) as DecoderSample;
      }
    }else{
      if(!v||!Number.isInteger(v.rendered)||v.rendered<0){diag.addSession(run,'stats_skipped','video_metrics');return;}
      p.inputQueueMs=this.inputQueueMs;p.coalescedPointer=this.coalescedPointer;
      if(p.display){
        const setting=this.portraitStatus.find((item:PortraitFrameStatus)=>item.screenId===p.display?.selectedScreen);
        if(setting?.withinBudget!==undefined&&setting.withinBudget!==null){p.display.streamWithinBudget=setting.withinBudget;}
        p.display.streamFrameReceived=(v.rendered||0)>0&&v.renderedEpoch===p.display.displayEpoch&&v.videoEpoch===p.display.displayEpoch&&(v.width||0)>0&&(v.height||0)>0;
        this.latestDisplay=p.display;
        this.displayState(p.display);
        // Never enable new presses until any held modifiers/buttons were released.
        if(this.inventoryReleasePending){
          const released=await this.peerCommand({op:'peer_release_all'});
          if(run!==this.epoch||this.closing){return;}
          if(!released.error){
            this.inventoryReleasePending=false;this.displayBlocked=p.display.inputBlocked;
          }
        }
        if(v.renderedEpoch===p.display.displayEpoch&&(v.width||0)>0&&(v.height||0)>0){
          this.frameWidth=v.width||this.frameWidth;this.frameHeight=v.height||this.frameHeight;
        }else if(p.display.changeKind&&p.display.changeKind!=='fallback'){this.displayBlocked=true;}
      }
    }
    center.sample(p,v,this.frameWidth,this.frameHeight,!!multi);
    this.restoreViewerFps(p,v);
    // Never log a whole peer sample. It may contain user-supplied display names.
    hilog.info(0x0303,'UUS5','video_stats=rtp:%{public}d pkt:%{public}d loss:%{public}s decoded:%{public}d rendered:%{public}d',
      p.videoRtpBytesApprox||0,p.videoPackets||0,p.loss.lossPercent===null?'-':p.loss.lossPercent.toFixed(2),
      v.decoded||0,v.rendered||0);
  }

  private restoreViewerFps(p:NetworkSample,v:DecoderSample):void {
    if(!this.pendingViewerFps||!this.foreground||!this.controlOpen||!p.settingsChannelOpen||p.error||!v.running||
      !currentFrameReady(v.rendered,v.renderedEpoch,v.videoEpoch,this.displayEpoch,v.width??0,v.height??0,this.displayBlocked)){return;}
    if(p.center.localSessionFpsLimit<=0){return;}
    const desired=selectableFps(Math.min(this.pendingViewerFps,p.center.localSessionFpsLimit),p.center.remoteMaxFps);
    const reported=p.center.reported.fps;
    // A tier at or below the handshake request needs a setting report before reapplying.
    if(!desired||(reported===undefined&&desired<=(p.center.initialFps??30))){return;}
    this.pendingViewerFps=0;
    if(desired!==reported){
      // readMetrics runs on the session queue. setting adds work to that queue.
      this.setting({kind:'fps',value:desired,localFpsLimit:desired},false);
    }
  }

  text:string='请选择自有电脑'; offlinePassed:boolean=true; selected:string=''; busy:boolean=false; offerDelayMs:number=0;
  connectionPhase:string='idle';lastConnectionSummary:string='';
  get generation():number{return this.epoch;}
  get appForeground():boolean{return this.foreground;}
  private fileChannelOpen:boolean=false;
  get filesReady():boolean{return (!this.macTarget||(this.ownedMacToolsAllowed&&(!this.dataOnly||this.filesOnly)))&&this.controlOpen&&this.fileChannelOpen&&this.controlEcho;}
  controlEcho:boolean=false; touchSupport:number=0;
  controlOpen:boolean=false; videoText:string='桌面尚未连接';deviceName:string='';firstFrame:boolean=false;lastFailure:string='';joinBusy:boolean=false;joinBusyDeviceKey:string='';diagnostic:string='尚无会话'; frameWidth:number=1280; frameHeight:number=720;
  private surface:string=''; private surfaceWidth:number=0;private surfaceHeight:number=0;private surfaceVersion:number=0;
  private videoTask:Promise<string>|undefined=undefined; private videoSettled:boolean=true;private closing:boolean=false; private lastHeartbeat:number=0; private lastSignalJson:string='';private preparingFailure:string='';
  private detachedGeneration:number=0;
  private waitingSurfaceFrame:boolean=false;
  private surfaceDeadlineTimer:number=-1;
  private clearSurfaceDeadline():void {
    if(this.surfaceDeadlineTimer>=0){clearTimeout(this.surfaceDeadlineTimer);this.surfaceDeadlineTimer=-1;}
  }
  private restoreSurface():void {
    if(!this.foreground||!this.busy||this.closing||(!this.detachedGeneration&&!this.waitingSurfaceFrame)){return;}
    this.checkMobileAccount();
    if(this.closing||!this.mobileDesktopKey||this.mobileDesktopKey!==this.selected){return;}
    const run=this.epoch,version=this.surfaceVersion;
    if(this.surface&&this.detachedGeneration){
      let queued=false;
      try{queued=updateVideoSurface(this.detachedGeneration,this.surface);}catch(_){}
      if(!queued){this.cancel('surface_destroyed','surface_rebind_failed');return;}
      this.detachedGeneration=0;
      this.waitingSurfaceFrame=true;
      diag.addSession(run,'surface_rebind');
      // A static desktop may not otherwise produce any more frames.
      this.requestVideoTrack().catch(()=>{});
    }
    this.clearSurfaceDeadline();
    // No deadline runs in the background. Once visible, recover a missing
    // renderer through the existing single, account-bound room retry.
    const deadline=setTimeout(()=>{
      if(deadline===this.surfaceDeadlineTimer&&run===this.epoch&&version===this.surfaceVersion&&this.foreground&&!this.closing&&
        (this.detachedGeneration||this.waitingSurfaceFrame)){this.cancel('surface_destroyed','surface_rebind_failed');}
    },10000);
    this.surfaceDeadlineTimer=deadline;
  }
  private surfaceOwner:number=0;
  private surfaceRecovery:SurfaceRecovery|undefined=undefined;
  private surfaceTimer:number=-1;
  private pcSlot:number=-1;
  private pcAccount:string='';
  private pcTarget:string='';
  get rebindingSurface():boolean{return !!this.surfaceRecovery;}
  checkPcAccount():void {
    if(this.pcSlot<0||!this.busy||this.closing){return;}
    if(!client.view.loggedIn||this.pcSlot!==client.activeSlot()||this.pcAccount!==(client.view.wallpaperAccountKey||'')){
      this.cancel('account_changed',client.view.loggedIn?'account_switch':'logout');
    }
  }
  private clearSurfaceRecovery():void {
    if(this.surfaceTimer>=0){clearTimeout(this.surfaceTimer);this.surfaceTimer=-1;}
    this.surfaceRecovery=undefined;
  }
  private waitForSurface(recovery:SurfaceRecovery):void {
    this.clearSurfaceRecovery();
    this.surfaceRecovery=recovery;
    const version=this.surfaceVersion;
    this.surfaceTimer=setTimeout(()=>{
      if(this.surfaceRecovery===recovery&&this.epoch===recovery.run&&this.surfaceVersion===version&&
        this.surfaceOwner===recovery.owner&&this.busy&&!this.closing){
        // The peer polling queue may still be busy when the timer fires.
        // Check the current lease directly before declaring a render timeout.
        if(recovery.attached){
          const state=this.readVideo();
          if(this.surfaceRecovery!==recovery){return;}
          if(state.error||state.released){this.cancel('surface_destroyed','surface_rebind_failed');return;}
        }
        // An unavailable stats sample or an in-flight display negotiation is
        // not evidence of a failed renderer. Keep their existing deadlines.
        if(recovery.attached&&(!this.videoSampleValid||!this.controlOpen||this.latestDisplay?.displayPending)){
          this.waitForSurface(recovery);return;
        }
        this.cancel('surface_destroyed','surface_timeout');
      }
    },recovery.attached?10000:5000);
  }
  setSurface(id:string,owner:number=0):boolean {
    if(!id||(this.closing&&owner>0)||(this.busy&&owner!==this.surfaceOwner)){return false;}
    if(this.surface===id&&this.surfaceOwner===owner){return true;}
    const recovery=this.surfaceRecovery;
    if(recovery){
      this.checkPcAccount();
      if(this.closing||!this.busy||recovery.run!==this.epoch||recovery.owner!==owner||
        recovery.attached||this.pcTarget!==this.selected||!this.primaryAttached){return false;}
      let queued=false;
      try{queued=updateVideoSurface(recovery.decoder,id);}catch(_){}
      if(!queued){this.cancel('surface_destroyed','surface_rebind_failed');return false;}
    }
    this.surfaceVersion++;this.surface=id;this.surfaceOwner=owner;
    diag.addSession(this.epoch,'surface_ready');
    if(!owner){this.restoreSurface();}
    if(recovery){
      this.waitForSurface({run:recovery.run,owner:owner,decoder:recovery.decoder,attached:true});
      diag.addSession(this.epoch,'surface_rebind');
      if(this.controlOpen){this.requestVideoTrack().catch(()=>{});}
    }
    return true;
  }
  setViewport(width:number,height:number):void {this.surfaceWidth=width;this.surfaceHeight=height;}
  clearPrimarySurface(id:string):void {
    if(this.surface===id){this.surface='';this.surfaceOwner=0;this.surfaceVersion++;this.primaryAttached=false;this.clearSurfaceRecovery();}
  }
  surfaceDestroyed(id:string,owner:number=0):void {
    if(!id||id!==this.surface||owner!==this.surfaceOwner){return;}
    this.surface='';this.surfaceVersion++;
    if(!this.busy||this.closing){return;}
    diag.addSession(this.epoch,'surface_destroy');
    this.checkMobileAccount();
    if(this.closing){return;}
    // XComponent destruction can precede onBackground. The confirmed mobile
    // route owns the decoder until explicit exit/pop, not until page hide.
    if(!owner&&this.mobileDesktopKey&&this.mobileDesktopKey===this.selected&&this.mobileAccount&&
      !this.multi&&!this.detailOwner&&!this.dataOnly&&this.peer&&this.controlOpen){
      try{
        const generation=(JSON.parse(videoStatus()) as VideoState).generation||0;
        if(this.detachedGeneration||(generation&&updateVideoSurface(generation,''))){
          this.detachedGeneration=this.detachedGeneration||generation;
          this.waitingSurfaceFrame=false;
          this.firstFrame=false;this.releaseInputs();
          this.restoreSurface();
          return;
        }
      }catch(_){}
    }
    this.checkPcAccount();
    if(this.closing){return;}
    // Only RemoteDesktop on PC supplies its unique page owner. Preview, lock,
    // independent render slots and explicit page exits retain their own teardown.
    if(owner>0&&this.pcSlot>=0&&this.pcAccount&&this.pcTarget===this.selected&&this.primaryAttached&&
      !this.multi&&!this.detailOwner&&!this.directLockIntent&&!this.dataOnly){
      if(!this.peer&&!this.videoTask){return;} // prepareVideo already waits for a surface.
      let decoder=0;
      try{
        const generation=this.decoderGeneration||(JSON.parse(videoStatus()) as VideoState).generation||0;
        if(generation&&updateVideoSurface(generation,'')){decoder=generation;}
      }catch(_){}
      if(decoder){
        this.firstFrame=false;
        this.waitForSurface({run:this.epoch,owner:owner,decoder:decoder,attached:false});
        this.releaseInputs();this.show('正在恢复显示区域');
        return;
      }
    }
    this.cancel('surface_destroyed');
  }
  get isClosing():boolean{return this.closing;}
  private videoFailure(v:VideoState,fallback:string):string{return 'video/'+(v.failureStage||v.phase||fallback)+' code='+(v.systemCode!==undefined&&v.systemCode!==null?v.systemCode:(v.error||0))+' kind='+(v.failureKind||'local');}
  private decoderGeneration:number=0;
  private videoSampleValid:boolean=false;
  private readVideo(peer?:PeerReply):VideoState {
    this.videoSampleValid=false;
    let v:VideoState;
    try{
      v=JSON.parse(videoStatus()) as VideoState;
      if(!v||typeof v!=='object'||(v.error!==undefined&&!Number.isInteger(v.error))||
        (!v.error&&!v.released&&typeof v.ready!=='boolean'&&typeof v.running!=='boolean')){
        diag.addSession(this.epoch,'stats_skipped','video_status');return {};
      }
    }catch(_){diag.addSession(this.epoch,'stats_skipped','video_status');return {};}
    if(v.ready&&v.generation&&!this.decoderGeneration){this.decoderGeneration=v.generation;}
    if(v.error||v.failureStage){
      diag.addDecoder(this.epoch,v.error||0,v.systemCode||0,v.decoded||0,v.rendered||0,v.failureStage||'');
    }
    if(v.error||v.released){this.firstFrame=false;this.readOnlyFrameVisible=false;this.revokedReadOnlyEpoch=-1;return v;}
    let metrics:DecoderSample;
    try{
      metrics=JSON.parse(videoMetrics()) as DecoderSample;
      if(!metrics||!Number.isInteger(metrics.rendered)||metrics.rendered<0||
        (metrics.rendered>0&&(!Number.isInteger(metrics.videoEpoch)||!Number.isInteger(metrics.renderedEpoch)||
          !Number.isFinite(metrics.width)||!Number.isFinite(metrics.height)))){
        diag.addSession(this.epoch,'stats_skipped','video_metrics');return v;
      }
    }catch(_){diag.addSession(this.epoch,'stats_skipped','video_metrics');return v;}
    this.videoSampleValid=true;
    if(peer?.legacyCapture){
      try{diag.addVideo(this.epoch,metrics,peer.legacyCapture,peer.connectionInfo,peer.nackWrites);}
      catch(_){diag.addSession(this.epoch,'stats_skipped','video_stats');}
    }
    if((v.width||0)>0){this.frameWidth=v.width||1280;this.frameHeight=v.height||720;}
    const recovery=this.surfaceRecovery;
    const bound=!recovery||(recovery.attached&&recovery.run===this.epoch&&recovery.owner===this.surfaceOwner&&
      recovery.decoder===v.generation&&recovery.decoder===metrics.generation);
    const sameDecoder=(!this.decoderGeneration||this.decoderGeneration===v.generation)&&
      (v.generation===undefined||metrics.generation===v.generation);
    const rendered=!this.detachedGeneration&&bound&&sameDecoder&&(!!v.ready||!!v.running)&&currentFrameReady(metrics.rendered,metrics.renderedEpoch,
      metrics.videoEpoch,this.displayEpoch,metrics.width||0,metrics.height||0,false);
    if(rendered&&this.waitingSurfaceFrame){
      this.waitingSurfaceFrame=false;this.clearSurfaceDeadline();diag.addSession(this.epoch,'surface_frame');
    }
    if(rendered&&recovery){
      this.clearSurfaceRecovery();diag.addSession(this.epoch,'surface_frame');
    }
    if(rendered&&this.busy&&this.peer&&this.answered){diag.addSession(this.epoch,'first_render');}
    // Use the decoder's monotonic clock and the same silence threshold as the
    // Mac keyframe watchdog. A frozen pre-rejection frame cannot re-enable input.
    const live=rendered&&!!v.generation&&metrics.running&&metrics.lastFrameMs>0&&
      metrics.nowMs>=metrics.lastFrameMs&&metrics.nowMs-metrics.lastFrameMs<500;
    // If the exact same displayEpoch recovered from read-only inventory without an
    // epoch bump, a previously rendered static frame on that epoch is already valid.
    const sameRevokedEpoch=this.revokedReadOnlyEpoch>=0&&this.displayEpoch===this.revokedReadOnlyEpoch;
    const sameEpochRecovered=!this.readOnlyInventory&&!this.displayBlocked&&rendered&&
      this.inventoryNeedsFrame&&sameRevokedEpoch;
    if((live&&!this.readOnlyInventory)||sameEpochRecovered){
      this.inventoryNeedsFrame=false;
      this.revokedReadOnlyEpoch=-1;
    }
    // Keep firstFrame strict (live-only under readOnlyInventory) for input gating,
    // while retaining rendered visibility so static login frames neither flash the
    // waiting mask nor trip initial/HEVC frame timeouts on the same revoked epoch.
    this.firstFrame=this.readOnlyInventory?live:rendered&&!this.displayBlocked&&!this.inventoryNeedsFrame;
    this.readOnlyFrameVisible=rendered&&(this.readOnlyInventory||(this.macTarget&&!this.multi&&this.inventoryNeedsFrame&&sameRevokedEpoch));
    if(this.firstFrame){this.frameWidth=metrics.width||this.frameWidth;this.frameHeight=metrics.height||this.frameHeight;}
    if(this.firstFrame&&this.busy&&this.peer&&this.answered){
      this.legacyEverFrame=true;
      if(this.timingStart){
        // lastFrameMs is the first render timestamp only if exactly one frame has rendered.
        if(metrics.rendered===1&&metrics.lastFrameMs>0&&metrics.nowMs>=metrics.lastFrameMs){
          hilog.info(0x0303,'UUJoinTime','id=%{public}d stage=render ms=%{public}d',
            this.timingId,Date.now()-this.timingStart-(metrics.nowMs-metrics.lastFrameMs));
        }
        this.markTiming('frame');
      }
    }
    this.videoText=this.firstFrame||this.readOnlyFrameVisible?'桌面画面已送显':v.ready?'解码器就绪，等待远端画面':'准备显示画面';
    try{this.logDisplayFrame(metrics);}catch(_){diag.addSession(this.epoch,'stats_skipped','display_frame');}
    this.diagnostic='videoPhase='+(v.phase||'unknown')+' codec='+(v.codecName||'unknown')+' hardware='+(v.hardware===undefined?'unknown':v.hardware)+' submitted='+(v.submitted||0)+' decoded='+(v.decoded||0)+' rendered='+(v.rendered||0)+' SPS='+!!v.firstSps+' PPS='+!!v.firstPps+' IDR='+!!v.firstIdr+' size='+this.frameWidth+'x'+this.frameHeight+(v.failureStage?' firstFailure='+this.videoFailure(v,'native'):'');return v;
  }
  private hevcFallbackTimedOut():boolean {
    // Switching monitors clears firstFrame while the new capture starts.
    if(this.hasEstablishedVideo||(this.rebindingSurface||this.detachedGeneration||this.waitingSurfaceFrame)){return false;}
    const since=Math.max(this.answerAt,this.controlOpenedAt);
    return this.roomCodec===2&&this.videoCodecPreference===0&&!this.codecFallbackAttempted&&!this.firstFrame&&!this.readOnlyFrameVisible&&
      since>0&&Date.now()-since>5000;
  }
  private initialFrameTimedOut():boolean {
    return !this.rebindingSurface&&!this.detachedGeneration&&!this.waitingSurfaceFrame&&!this.filesOnly&&!this.catalogOnly&&!this.lockOnly&&!this.terminalOnly&&!this.multi&&
      this.controlOpen&&this.controlOpenedAt>0&&!this.legacyEverFrame&&!this.readOnlyFrameVisible&&(this.foreground||!this.mobileDesktopReturn)&&
      Date.now()-this.controlOpenedAt>20000;
  }
  private async prepareVideo(run:number):Promise<boolean>{
    if(this.multi){const multi=this.multi;const until=Date.now()+5000;while(run===this.epoch&&(!this.surface||this.surfaceWidth<=0||this.surfaceHeight<=0)&&Date.now()<until){await new Promise<void>((resolve:()=>void)=>setTimeout(resolve,30));}if(run!==this.epoch){return false;}if(!this.surface||this.surfaceWidth<=0||this.surfaceHeight<=0){this.preparingFailure='video/surface_ready_timeout';return false;}const surface=this.surface,version=this.surfaceVersion;try{const generation=await multi.preparePrimary(surface,this.decoderPreference());if(run!==this.epoch||this.multi!==multi||version!==this.surfaceVersion||surface!==this.surface||!generation){await multi.dispose();this.preparingFailure='video/surface_generation_changed';return false;}this.preparedGeneration=generation;this.roomCodec=multi.actualCodec;return true;}catch(_){await multi.dispose();this.preparingFailure='video/primary_renderer_prepare_failed';return false;}}
    this.preparingFailure='';this.firstFrame=false;const previous=JSON.parse(videoStatus()) as VideoState;if(previous.reusable===false&&previous.phase==='cleanup_failed'){this.preparingFailure='video/cleanup_failed_restart_required code=-105 kind=local';return false;}if(!this.videoSettled){this.preparingFailure='video/previous_cleanup_pending code=-104 kind=local';return false;}this.show('正在等待远程桌面显示区域');
    const surfaceDeadline=Date.now()+5000;
    while(run===this.epoch&&(!this.surface||this.surfaceWidth<=0||this.surfaceHeight<=0)&&Date.now()<surfaceDeadline){await new Promise<void>((resolve:()=>void)=>setTimeout(resolve,30));}
    if(run!==this.epoch){return false;}
    if(!this.surface||this.surfaceWidth<=0||this.surfaceHeight<=0){this.preparingFailure='video/surface_ready_timeout code=-100 kind=local';return false;}
    this.markTiming('decoderStart');
    const version=this.surfaceVersion;this.videoSettled=false;this.decoderGeneration=0;
    // Ask the decoder for the native local screen size so the advertised
    // envelope matches it; a zero size keeps the previous preset behaviour.
    const desiredW=this.viewerKnown?this.viewerWidth:0,desiredH=this.viewerKnown?this.viewerHeight:0;
    hilog.info(0x0303,'UUP0','decoder_desired viewerKnown=%{public}d viewer=%{public}dx%{public}d desired=%{public}dx%{public}d codecPref=%{public}d',this.viewerKnown?1:0,this.viewerWidth,this.viewerHeight,desiredW,desiredH,this.decoderPreference());
    const pcTargetFps=this.viewerKnown&&!this.assistancePending&&!this.detailOwner&&pcPlatform(deviceInfo.deviceType)?
      (this.pendingViewerFps||selectableFps(this.viewerRefresh,null)):0;
    try{this.videoTask=startVideo(this.surface,this.decoderPreference(),desiredW,desiredH,pcTargetFps).then((raw:string)=>{this.videoSettled=true;const state=JSON.parse(raw) as VideoState;hilog.info(0x0303,'UUP0','video_release phase=%{public}s error=%{public}d first_failure=%{public}s code=%{public}d',state.phase||'released',state.error||0,state.failureStage||'none',state.systemCode||0);return raw;}).catch(()=>{this.videoSettled=true;return '{"error":-101,"failureStage":"napi_worker","failureKind":"local"}';});}
    catch(_){this.videoSettled=true;this.preparingFailure='video/napi_start code=-101 kind=local';return false;}
    const until=Date.now()+10000;
    while(run===this.epoch&&Date.now()<until){
      if(version!==this.surfaceVersion&&this.surfaceRecovery?.run!==run){this.preparingFailure='video/surface_generation_changed code=-102 kind=local';return false;}
      const v=this.readVideo();if(v.error||v.released){this.preparingFailure=this.videoFailure(v,'native_released');return false;}if(v.ready){if(v.codec!==1&&v.codec!==2){this.preparingFailure='video/codec_unconfirmed';return false;}hilog.info(0x0303,'UUP0','decoder_ready codec=%{public}d max=%{public}dx%{public}d coded=%{public}dx%{public}d desired=%{public}dx%{public}d codecName=%{public}s',v.codec||0,v.maxWidth||0,v.maxHeight||0,v.width||0,v.height||0,desiredW,desiredH,v.codecName||'?');this.roomCodec=v.codec;return true;}
      await new Promise<void>((resolve:()=>void)=>setTimeout(resolve,40));
    }
    if(run===this.epoch){const v=this.readVideo();this.preparingFailure=this.videoFailure(v,'initialize_timeout')+' deadline=10s';}return false;
  }
  private logDisplayFrame(metrics:DecoderSample):void {
    const display=this.latestDisplay;if(!display){return;}
    const report=display.reportError;const reportKey=report?[report.action,report.errorCode,report.typeValue].join('/'):'none';
    if(reportKey!==this.lastReportDiagnostic){this.lastReportDiagnostic=reportKey;if(report){hilog.info(0x0303,'UUDisplayFrame','kind=1 action=%{public}d errorCode=%{public}d type=%{public}d actionKnown=%{public}d codeKnown=%{public}d typeKnown=%{public}d',report.action??-1,report.errorCode??-1,report.typeValue??-1,report.action===null||report.action===undefined?0:1,report.errorCode===null||report.errorCode===undefined?0:1,report.typeValue===null||report.typeValue===undefined?0:1);}}
    const config=display.captureConfigResponse;const configKey=config?[config.requestSeq,config.configFlag,config.errorCode].join('/'):'none';
    if(configKey!==this.lastConfigDiagnostic){this.lastConfigDiagnostic=configKey;if(config){hilog.info(0x0303,'UUDisplayFrame','kind=2 seq=%{public}d flag=%{public}d errorCode=%{public}d seqKnown=%{public}d flagKnown=%{public}d codeKnown=%{public}d',config.requestSeq??-1,config.configFlag??-1,config.errorCode??-1,config.requestSeq===null||config.requestSeq===undefined?0:1,config.configFlag===null||config.configFlag===undefined?0:1,config.errorCode===null||config.errorCode===undefined?0:1);}}
    const setting=this.portraitStatus.find((item:PortraitFrameStatus)=>item.screenId===display.selectedScreen);
    const ack=setting?.ack===true?1:setting?.ack===false?0:-1;const compatible=display.streamFrameCompatible?1:0;
    const error=display.displayError||setting?.error?1:0;const exact=display.resolutionMatched?1:0;
    const key=[display.displayEpoch,metrics.videoEpoch||0,metrics.renderedEpoch||0,setting?.seq||0,ack,setting?.sent?1:0,compatible,error,exact,metrics.width||0,metrics.height||0,setting?.withinBudget===true?1:setting?.withinBudget===false?0:-1].join('/');
    if(key===this.lastFrameDiagnostic){return;}this.lastFrameDiagnostic=key;
    hilog.info(0x0303,'UUDisplayFrame','epoch=%{public}d videoEpoch=%{public}d renderedEpoch=%{public}d screen=%{public}d seq=%{public}d sent=%{public}d ack=%{public}d compatible=%{public}d exact=%{public}d budget=%{public}d error=%{public}d width=%{public}d height=%{public}d decoded=%{public}d rendered=%{public}d',display.displayEpoch,metrics.videoEpoch||0,metrics.renderedEpoch||0,display.selectedScreen===undefined||display.selectedScreen===null?-1:display.selectedScreen,setting?.seq||0,setting?.sent?1:0,ack,compatible,exact,setting?.withinBudget===true?1:setting?.withinBudget===false?0:-1,error,metrics.width||0,metrics.height||0,metrics.decoded||0,metrics.rendered||0);
  }
  private logLegacyCapture(c:LegacyCaptureCounters|null|undefined):void {
    if(!c){return;}
    const key=[c.epoch,c.packets>0,c.padding>0,c.payloadBytes>0,c.completeAus>0,c.accepted>0,c.queueRejected>0,c.noPicture>0,c.profileRejected>0,c.timestampRejected>0,c.oversizeRejected>0,c.otherNalRejected>0,c.metadataRejected>0,c.reassemblyPli>0].join('/');
    if(key===this.lastCaptureDiagnostic){return;}this.lastCaptureDiagnostic=key;
    hilog.info(0x0303,'UUDisplayFrame','kind=3 epoch=%{public}d packets=%{public}d padding=%{public}d payloadBytes=%{public}d completeAu=%{public}d accepted=%{public}d rejected=%{public}d',c.epoch,c.packets,c.padding,c.payloadBytes,c.completeAus,c.accepted,c.queueRejected);
    hilog.info(0x0303,'UUDisplayFrame','kind=4 epoch=%{public}d noPicture=%{public}d profile=%{public}d timestamp=%{public}d oversize=%{public}d otherNal=%{public}d metadata=%{public}d pli=%{public}d',c.epoch,c.noPicture,c.profileRejected,c.timestampRejected,c.oversizeRejected,c.otherNalRejected,c.metadataRejected,c.reassemblyPli);
  }
  private inputPending:number=0; private inputGeneration:number=0;
  private lastInputSendMs:number=0;
  private lastInputSendAt:number=0;
  private lastLinkRttMs:number=0;
  private lastLinkRttAt:number=0;
  get inputQueueBusy():boolean {
    if(this.inputPending>0){return true;}
    const now=Date.now();
    if(this.inputQueueMs!==undefined&&this.inputQueueMs>=120&&now-this.lastInputSendAt<600){return true;}
    if(this.lastInputSendMs>=120&&now-this.lastInputSendAt<600){return true;}
    if(this.lastLinkRttMs>=150&&now-this.lastLinkRttAt<5000){return true;}
    return false;
  }
  private pendingPointer:PendingPointer|undefined=undefined;
  private inputQueueMs:number|undefined=undefined;private coalescedPointer:number=0;
  sendInput(events:RemoteInput[]):boolean {
    if(this.closing||!this.busy){return false;}
    const inputWindowActive=this.windowActive||this.subKeyboardActive;
    if(this.multi){return !this.multiOpening&&this.foreground&&inputWindowActive&&!this.watch&&!this.inputPaused&&this.controlOpen&&this.firstFrame&&this.multi.send(this.primaryScreen,'primary',events);}
    if(this.filesOnly||this.catalogOnly||this.lockOnly||this.terminalOnly||this.detailOwner!==0||!this.foreground||!inputWindowActive||this.watch||this.inputPaused||this.displayBlocked||!this.firstFrame||!this.controlOpen||events.length===0||events.length>256){return false;}
    const absolute=events.length===1&&events[0].action==='mouse_move_absolute';
    const arrivedAt=Date.now();
    if(absolute&&this.pendingPointer){
      this.pendingPointer.event=events[0];this.pendingPointer.arrivedAt=arrivedAt;
      this.coalescedPointer++;return true;
    }
    if(this.inputPending>=64){if(!absolute){this.cancel('input_queue_limit');}return false;}
    const pointer:PendingPointer|undefined=absolute?{event:events[0],arrivedAt:arrivedAt}:undefined;
    this.pendingPointer=pointer;
    const run=this.epoch;const generation=this.inputGeneration;const room=this.peerGeneration;this.inputPending++;
    this.chain=this.chain.then(async()=>{try{
      if(pointer&&this.pendingPointer===pointer){this.pendingPointer=undefined;}
      if(this.macTarget&&room!==this.peerGeneration){return;}
      const batch=pointer?[pointer.event]:events;
      if(run!==this.epoch||generation!==this.inputGeneration||this.detailOwner!==0||!this.foreground||!(this.windowActive||this.subKeyboardActive)||this.watch||this.inputPaused||this.displayBlocked||!this.firstFrame||!this.controlOpen||this.closing){return;}
      this.inputQueueMs=Math.max(0,Date.now()-(pointer?.arrivedAt??arrivedAt));
      // 一次批量的 press/release 必须一起过桥：逐个 await 在网络抖动时会把同一键按住几百毫秒，
      // Windows 自动重复 → bilibiliiiiiiiiiii；连击删除变全清。
      const sendStarted=Date.now();
      let p:PeerReply;
      try{
        const command:Command=batch.length>1?{op:'peer_input_batch',events:batch}:{op:'peer_input',event:batch[0]};
        if(this.macTarget){
          command.roomGeneration=room;command.displayEpoch=this.displayEpoch;
          command.rejectedInventories=this.rejectedInventories;
        }
        p=await this.peerCommand(command);
      }finally{
        if(run===this.epoch){this.lastInputSendMs=Math.max(0,Date.now()-sendStarted);this.lastInputSendAt=Date.now();}
      }
      if(run!==this.epoch||this.closing){return;}
      if(p.error==='display_change_input_blocked'){this.displayBlocked=true;this.pendingPointer=undefined;this.inputGeneration++;this.resetInputObservers();
        if(this.macTarget){this.metricsAt=0;await this.readMetrics(run);}return;}
      if(p.error){this.show('输入发送失败：'+p.error);await this.cancel('input_send_failure');return;}
      for(const e of batch){if(e.action){hilog.info(0x0303,'UUS5','input action=%{public}s sent=%{public}d',e.action,p.inputSent||0);}}
    }finally{this.inputPending--;}}).catch(()=>{if(run===this.epoch){this.cancel('input_failure');}});return true;
  }
  private tabletMove:TabletEvent|undefined=undefined; private tabletTimer:number=-1; private tabletIds:string='';
  private discardTabletMove():void {if(this.tabletTimer>=0){clearTimeout(this.tabletTimer);this.tabletTimer=-1;}this.tabletMove=undefined;this.tabletIds='';}
  private flushTabletMove():boolean {if(this.tabletTimer>=0){clearTimeout(this.tabletTimer);this.tabletTimer=-1;}const event=this.tabletMove;this.tabletMove=undefined;if(event===undefined){return true;}return this.queueTablet(event);}
  sendTablet(event:TabletEvent):boolean {
    if(this.closing||!this.busy){return false;}
    if(event.type===2){const ids=event.points.map((p:TabletPoint)=>p.id).join(',');if(this.tabletIds!==ids){if(!this.flushTabletMove()){return false;}this.tabletIds=ids;return this.queueTablet(event);}this.tabletMove=event;if(this.tabletTimer<0){this.tabletTimer=setTimeout(()=>{this.tabletTimer=-1;if(!this.flushTabletMove()){this.cancel('touch_send_failure');}},16);}return true;}
    if(!this.flushTabletMove()){return false;}this.tabletIds=event.type===1?event.points.map((p:TabletPoint)=>p.id).join(','):'';return this.queueTablet(event);
  }
  private queueTablet(event:TabletEvent):boolean {
    if(this.touchSupport!==2||this.filesOnly||this.catalogOnly||this.lockOnly||this.terminalOnly||this.detailOwner!==0||!this.foreground||!this.windowActive||this.watch||this.inputPaused||this.displayBlocked||!this.firstFrame||!this.controlOpen||!this.busy||this.closing||this.inputPending>=64){return false;}
    const run=this.epoch;const generation=this.inputGeneration;this.inputPending++;
    const names:string[]=['','start','move','end','cancel'];
    const payload:TabletWireEvent={type:names[event.type],points:event.points};
    this.chain=this.chain.then(async()=>{try{if(run!==this.epoch||generation!==this.inputGeneration||this.inputPaused||this.watch||this.displayBlocked||this.closing){return;}const result=await this.peerCommand({op:'peer_touch',event:payload});if(run===this.epoch&&result.error){await this.cancel('touch_send_failure');}}finally{this.inputPending--;}}).catch(()=>{if(run===this.epoch){this.cancel('touch_send_failure');}});return true;
  }
  private inputResetSerial:number=0;
  private inputResets:Map<number,()=>void>=new Map();
  observeInputReset(fn:()=>void):()=>void {const id=++this.inputResetSerial;this.inputResets.set(id,fn);return ()=>{this.inputResets.delete(id);};}
  private resetInputObservers():void {this.inputResets.forEach((fn:()=>void)=>{try{fn();}catch(_){}});}
  releaseInputs():void {
    if(this.closing){return;}
    this.cancelSettingsNow();
    const revokeClipboard=this.watch||!this.foreground;
    if(revokeClipboard&&this.peer&&!this.dataOnly&&this.peerGeneration&&!this.revokeClipboardNow()){
      this.cancel('clipboard_revoke_failed');return;
    }
    this.discardTabletMove();this.pendingPointer=undefined;this.resetInputObservers();this.inputGeneration++;
    if(this.multi){this.multi.revoke('primary').catch(()=>{});return;}
    if(!this.peer||this.portMappingOptions){return;}const run=this.epoch;
    this.chain=this.chain.then(async()=>{if(run!==this.epoch||!this.peer){return;}const p=await this.peerCommand({op:'peer_release_all',revokeClipboard:revokeClipboard});hilog.info(0x0303,'UUS5','input_release=%{public}s',JSON.stringify(p));if(run===this.epoch&&p.error){await this.cancel('input_release_failure');}}).catch(()=>{if(run===this.epoch){this.cancel('release_failure');}});
  }
  private ws:webSocket.WebSocket|undefined=undefined;
  private wsInstance:number=0; private wsOpenVerified:boolean=false; private wsEngineConfirmed:boolean=false; private wsFirstPacket:boolean=false;
  private signalUrl:string=''; private signalHeaders:Record<string,string>={};
  // Manual self-check has a separate, short-lived copy scoped to the current account.
  private probeUrl:string=''; private probeToken:string='';
  private probeSlot:number=-1; private probeAccount:string=''; private probeUntil:number=0;
  private checkProbeOwner():void {
    if(!this.probeUrl){return;}
    if(!client.view.loggedIn||this.probeSlot!==client.activeSlot()||this.probeAccount!==client.view.wallpaperAccountKey||
      (this.probeUntil>0&&Date.now()>=this.probeUntil)){
      this.probeUrl='';this.probeToken='';this.probeAccount='';this.probeSlot=-1;this.probeUntil=0;
    }
  }
  private rustSig:boolean=false; private rustHandle:number=0; private rustTimer:number=-1; private rustTickBusy:boolean=false; private rustOpened:boolean=false;
  private pollingSig:boolean=false; private pollingClient:SignalPollingClient|undefined=undefined;
  private pollingUrl:string=''; private pollingToken:string=''; private pollingTriedCandidates:Set<number>=new Set<number>();
  private static wsHandleSeq:number=1000;
  private lastPingAt:number=0;
  private receivedPings:number=0;
  private clearSignalCredentials():void { this.signalUrl=''; this.signalHeaders={}; }
  private clearPollingCredentials():void { this.pollingUrl=''; this.pollingToken=''; }
  private wsPhase():string {if(!this.wsOpenVerified){return 'pre_upgrade';}return this.wsEngineConfirmed?'after_engineio':'post_upgrade_waiting_engineio';}
  private static engineConfirmedState(state:string):boolean {return state==='socket_wait'||state==='control_wait'||state==='offer_wait'||state==='ready';}
  private request:http.HttpRequest|undefined=undefined;
  private timer:number=-1; private pollFast:boolean=true; private hevcJoin2002Retries:number=0; private epoch:number=0; private pending:number=0;
  private chain:Promise<void>=Promise.resolve(); private observerSerial:number=0; private observers:Map<number,(s:string)=>void>=new Map();
  private offline:boolean=false;private peer:boolean=false;private answerAt:number=0;private controlOpenedAt:number=0;private began:number=0;
  private localCandidates:number=0;private remoteCandidates:number=0;private answered:boolean=false;private lastPeer:string='';
  private closeWait:(()=>void)|undefined=undefined;private closeObserved:boolean=false;
  private stateMonitors:Set<(blocked:boolean)=>void>=new Set<(blocked:boolean)=>void>();
  monitorState(fn:(blocked:boolean)=>void):()=>void{this.stateMonitors.add(fn);fn(this.busy||this.closing||this.detailOwner!==0);return ()=>{this.stateMonitors.delete(fn);};}
  private notifyState():void{if(this.codecRetrying){return;}const blocked=this.busy||this.closing||this.detailOwner!==0;this.stateMonitors.forEach((fn:(value:boolean)=>void)=>{try{fn(blocked);}catch(_){}});}
  observe(fn:(s:string)=>void):()=>void {const id=++this.observerSerial;this.observers.set(id,fn);fn(this.text);return ()=>{this.observers.delete(id);};}
  private pollingRun:number=-1;
  private lastSignal:string='';
  private show(s:string):void {if(this.codecRetrying){this.text=s;return;}this.notifyState();const changed=s!==this.lastSignal;this.lastSignal=s;this.text=s;this.observers.forEach((fn:(value:string)=>void)=>{try{fn(s);}catch(_){}});if(changed){hilog.info(0x0303,'UUS5','signal_status=%{public}s',s);}}
  private async command(c:Command,slot:number|undefined=this.cleanupSlot):Promise<Reply> {c.nowMs=Date.now();return JSON.parse(await invoke(JSON.stringify(c),slot)) as Reply;}
  private async peerCommand(c:Command):Promise<PeerReply> {return JSON.parse(await invoke(JSON.stringify(c),this.cleanupSlot)) as PeerReply;}
  private enqueue(c:Command,run:number):void {
    if(run!==this.epoch){return;}if(this.pending>=64){this.cancel('bridge_queue_limit');return;}this.pending++;
    this.chain=this.chain.then(async()=>{try{if(run===this.epoch){await this.apply(await this.command(c),run);}}finally{this.pending--;}}).catch(()=>{if(run===this.epoch){this.cancel('bridge_failure');}});
  }
  private selectionSequence:number=0;
  async select(deviceKey:string,name:string='',current:()=>boolean=()=>true,expected?:DesktopPlatform,participantToken?:string):Promise<boolean>{
    if(this.codecRetrying){this.codecRetryCancelled=true;return false;}
    if(this.detailOwner||this.busy||this.closing||!current()){return false;}
    if(this.mobileDesktopReturn&&this.mobileDesktopReturn.deviceKey!==deviceKey){this.setMobileDesktopRoute('');}
    const attempt=++this.selectionSequence;
    const result=await this.command({op:'select_device',deviceKey:deviceKey,participantToken:participantToken});
    if(attempt!==this.selectionSequence||this.detailOwner||this.busy||this.closing||!current()){return false;}
    if(!result.selectionValid){this.show(result.error||'选择失败');return false;}
    // Selection is idle-only. A prior room already released native inputs
    // during teardown. Clear any surviving window state before changing peers.
    if(this.selected!==deviceKey||this.macTarget!==(result.macTarget===true)){this.resetInputObservers();}
    if(expected&&(result.macTarget!==expected.macTarget||result.harmonyHost!==expected.harmonyHost)){
      this.selected='';this.harmonyTargetKey='';this.cursorTargetOs='';
      this.lastFailure='device_selection_changed';this.show('设备平台已变化，请返回设备列表重新确认');return false;
    }
    this.macTools=result.macTools===true;
    this.cursorTargetOs=result.macTarget?'mac':'';this.cursorCaptureFlag=false;this.resetCursorShape();
    this.selected=deviceKey;this.harmonyTargetKey=result.harmonyHost===true?deviceKey:'';
    this.joinBusy=false;this.joinBusyDeviceKey='';
    this.deviceName=name;this.show('已选择设备，等待本人确认');return true;
  }
  private assistanceId:string='';private assistanceCode:string='';
  private assistanceTarget:string='';
  private assistanceJoined?:()=>void;
  private lastAssistLeaveTarget:string='';
  private lastAssistLeaveAccount:string='';
  private assistLeaveFailure:string='';
  get assistanceLeaveMessage():string {
    return this.lastAssistLeaveAccount===client.view.wallpaperAccountKey?this.assistLeaveFailure:'';
  }
  get assistancePending():boolean{return this.assistanceId.length>0&&this.assistanceCode.length>0;}
  prepareAssistance(id:string,code:string,onJoined?:()=>void):boolean {
    if(this.codecRetrying){this.codecRetryCancelled=true;return false;}
    if(this.busy||this.closing||!id.trim()||id.length>256||!code.trim()||code.length>1024||/[\u0000-\u001f\u007f]/.test(id+code)){return false;}
    this.assistanceJoined=onJoined;this.assistLeaveFailure='';
    this.macTools=false;this.assistanceTarget='';this.assistanceId=id;this.assistanceCode=code;this.cursorTargetOs='';this.cursorCaptureFlag=false;this.resetCursorShape();this.selected='assistance';this.deviceName='远程协助';return true;
  }
  clearAssistance():void {this.assistanceId='';this.assistanceCode='';this.assistanceJoined=undefined;}
  async joinAssistance():Promise<void> {await this.joinConfirmed('assistance');}
  private recordContext():void {
    const assist=this.selected==='assistance';
    const role=assist?'assist':this.filesOnly?'filesOnly':this.lockOnly||this.directLockIntent?'lock':
      this.catalogOnly?'catalog':this.terminalOnly?'terminal':this.portMappingOptions?'portMapping':this.watch?'watch':'desktop';
    const target=this.macTarget?'mac':this.isHarmonyTarget()?'harmony':assist&&!this.cursorTargetOs?'unknown':'win';
    diag.addContext(this.epoch,target,role);
  }
  async joinConfirmed(deviceKey:string,retryH264:boolean=false,forceJoin:boolean=false):Promise<void>{
    if(!this.foreground||this.busy||this.closing||deviceKey!==this.selected){return;}
    const expectedMac=this.macTarget,expectedHarmony=this.isHarmonyTarget();
    this.unlockSlot=expectedMac&&this.ownedMacToolsAllowed&&!this.dataOnly?client.activeSlot():-1;
    this.unlockDevice=this.unlockSlot>=0?deviceKey:'';
    // Remember the room owner even if it opens in watch mode. Access still
    // requires the current control role and never grants unlock privileges.
    this.desktopSlot=((expectedMac&&this.macTools)||this.windowsTarget)&&!this.dataOnly&&deviceKey!=='assistance'?client.activeSlot():-1;
    this.desktopDevice=this.desktopSlot>=0?deviceKey:'';
    this.desktopAccount=this.desktopSlot>=0?(client.view.accountIdentity||client.view.wallpaperAccountKey||''):'';
    if(!retryH264){this.decoderOverride=-1;this.codecFallbackAttempted=false;this.hevcJoin2002Retries=0;this.deviceCodecOverride=this.videoPreferences?.loadDeviceCodec(deviceKey)===1?1:-1;}
    this.joinBusy=false;this.joinBusyDeviceKey='';
    this.desktopOfferAt=0;
    this.controlOpenedAt=0;
    if(this.macTarget&&(!this.ownedMacToolsAllowed||forceJoin)){this.multiRequested=false;}
    if(this.isHarmonyTarget()){
      this.multiRequested=false;
      hilog.info(0x0303,'UUS5','target=HarmonyOS desktop_mode=single codec=AVC');
    }
    this.detachedScreens.clear();this.primaryClosedWithSibling=false;this.endedHiddenRoom=false;this.legacyRetryAvailable=false;this.primaryAttached=true;this.multi=this.multiRequested&&!this.dataOnly&&!this.detailOwner&&deviceKey!=='assistance'?new MultiVideoClient():undefined;this.multiRequested=false;this.primaryScreen=-1;this.multiOpening=false;this.primaryEverFrame=false;this.legacyEverFrame=false;this.preparedGeneration=0;this.primarySlot=0;this.transferredSlot=-1;this.transferredScreen=-1;this.primaryClaiming=false;
    center.updateConnection();
    this.roomCodec=0;this.portraitStatus=[];this.latestDisplay=undefined;this.lastFrameDiagnostic='';this.lastReportDiagnostic='';this.lastConfigDiagnostic='';this.lastCaptureDiagnostic='';this.lastRtpDiagnosticAt=0;this.lastFailure='';this.connectionPhase=this.dataOnly?'preparing_data':'preparing_video';this.lastConnectionSummary='';this.diagnostic=this.dataOnly?'独立安全数据通道':'等待Surface';this.offline=false;this.busy=true;this.began=Date.now();const run=++this.epoch;
    try{
      const assist=deviceKey==='assistance'&&this.assistancePending;
      this.rejectedInventories=0;this.readOnlyInventory=false;this.readOnlyFrameVisible=false;
      this.inventoryReleasePending=false;this.inventoryNeedsFrame=false;this.revokedReadOnlyEpoch=-1;
      this.signalingCandidates=0;this.signalingCandidateIndex=0;this.candidateSwitching=false;this.controlAckReceived=false;
      this.pollingTriedCandidates.clear();this.clearPollingCredentials();
      this.pcSlot=this.surfaceOwner>0&&!this.dataOnly&&!this.detailOwner?client.activeSlot():-1;
      this.pcAccount=this.pcSlot>=0?client.view.wallpaperAccountKey||'':'';
      this.pcTarget=this.pcSlot>=0?deviceKey:'';
      this.recordContext();
      if(!assist&&deviceKey===this.unconfirmedTarget&&this.cloudCleanupUnconfirmed&&this.pendingLeaveGeneration!==undefined){
        // An unconfirmed leave requires a fresh participant binding before
        // issuing another join, never while a replacement room can be active.
        const account=this.unconfirmedAccount,slot=client.activeSlot(),generation=this.pendingLeaveGeneration;
        const fresh=await this.refreshParticipant(account,slot);
        if(run!==this.epoch){return;}
        if(account!==client.view.wallpaperAccountKey||slot!==client.activeSlot()){await this.cancel('device_selection_changed');return;}
        if(fresh){
          await this.compensateBeforeJoin(account,deviceKey,generation,slot,run);
          if(run!==this.epoch){return;}
          if(account!==client.view.wallpaperAccountKey||slot!==client.activeSlot()){await this.cancel('device_selection_changed');return;}
        }
      }
      this.pendingViewerFps=!this.macTarget&&!assist&&!this.dataOnly&&!this.multi&&!this.detailOwner?(this.videoPreferences?.loadTargetFps(deviceKey)??0):0;
      if(!this.dataOnly&&!await this.prepareVideo(run)){if(run===this.epoch){await this.cancel(this.preparingFailure||'video/initialize_unclassified code=-103 kind=local');}return;}if(run!==this.epoch){return;}
      this.markTiming(this.roomCodec===2?'hevc':'avc');
      const allowForce=forceJoin===true&&!retryH264&&!assist&&!this.dataOnly&&!this.detailOwner&&/^[a-f0-9]{64}$/.test(deviceKey);
      const cursorPreference=!this.macTarget&&!assist&&this.selected!=='assistance'?this.videoPreferences?.loadWindowsCursorCapture():false;
      this.cursorCaptureFlag=!this.macTarget&&cursorPreference===true;
      this.resetCursorShape();
      const macFilesJoin=this.macTarget&&this.filesOnly&&this.ownedMacToolsAllowed;
      const r=await this.command({op:assist?'assist_join':'join',connectId:assist?this.assistanceId:undefined,connectCode:assist?this.assistanceCode:undefined,deviceKey:deviceKey,confirmed:true,forceJoin:allowForce?true:undefined,forceJoinConfirmed:allowForce?true:undefined,watch:this.watch||this.detailOwner!==0||(this.filesOnly&&!macFilesJoin)||(!this.macTarget&&this.catalogOnly)||this.lockOnly,filesOnly:this.filesOnly,catalogOnly:this.catalogOnly,lockOnly:this.lockOnly,terminalOnly:this.terminalOnly,portMapping:this.portMappingOptions,offerDelayMs:this.offerDelayMs,viewerWidth:this.viewerWidth,viewerHeight:this.viewerHeight,viewerRefresh:this.viewerRefresh,preferredFps:this.pendingViewerFps||undefined,captureWindowsCursor:cursorPreference,multiVideo:!!this.multi,renderSlot:this.multi?0:undefined,videoGeneration:this.multi?this.preparedGeneration:undefined});
      if(run!==this.epoch){if(r.request){r.request.body='';r.request.headers={};r.request.url='';}return;}
      if(assist){this.assistanceTarget=r.assistanceTarget||'';}
      const roomTarget=assist?this.assistanceTarget:deviceKey;
      if(r.cursorTarget){this.applyCursorTarget(r.cursorTarget);hilog.info(0x0303,'UUCursor','stage=target run=%{public}d os=%{public}s preference=%{public}d',run,r.cursorTarget,cursorPreference?1:0);}
      if(!r.request){await this.cancel(r.error==='control_session_changed'?'控制参与者已变化，请返回设备列表重新确认接管':r.error==='mac_desktop_only'?'Mac 暂不支持该工具或连接方式':r.error||'未生成房间请求');return;}
      this.markTiming('http');
      const req=r.request;let sentHeaders:Record<string,string>=req.headers;let sentStatus:number=0;const task=http.createHttp();this.request=task;this.show(assist?'正在发起已确认的远程协助':this.macTarget?'正在连接 Mac 桌面':'正在加入已确认的自有设备；可能启动 Windows 会话');
      try{let response=await task.request(req.url,{method:http.RequestMethod.POST,header:req.headers,extraData:req.body,connectTimeout:12000,readTimeout:12000,expectDataType:http.HttpDataType.STRING,usingCache:false});if(run!==this.epoch){return;}
        this.markTiming('response');
        let body=typeof response.result==='string'?response.result:'';sentStatus=response.responseCode;
        let out=await this.command({op:'join_response',id:req.id,httpStatus:response.responseCode,body:body});
        if(run!==this.epoch){return;}
        if(assist&&out.assistFallback){
          const fallback=await this.command({op:'assist_join',connectId:this.assistanceId,connectCode:this.assistanceCode,legacy:true,confirmed:true,offerDelayMs:this.offerDelayMs,viewerWidth:this.viewerWidth,viewerHeight:this.viewerHeight,viewerRefresh:this.viewerRefresh});
          req.body='';req.headers={};req.url='';
          if(run!==this.epoch){if(fallback.request){fallback.request.body='';fallback.request.headers={};fallback.request.url='';}return;}
          if(!fallback.request){await this.cancel(fallback.error||'assistance_fallback_failed');return;}
          const next=fallback.request;sentHeaders=next.headers;
          try{response=await task.request(next.url,{method:http.RequestMethod.POST,header:next.headers,extraData:next.body,connectTimeout:12000,readTimeout:12000,expectDataType:http.HttpDataType.STRING,usingCache:false});if(run!==this.epoch){return;}
            body=typeof response.result==='string'?response.result:'';sentStatus=response.responseCode;out=await this.command({op:'join_response',id:next.id,httpStatus:response.responseCode,body:body});
          }finally{next.body='';next.headers={};next.url='';}
        }
        if(run!==this.epoch){return;}
        const onJoined=assist&&out.joinPassed&&!out.error?this.assistanceJoined:undefined;
        this.clearAssistance();
        this.roomJoined=out.roomJoined===true||out.joinPassed===true;
        this.macPublisher4=out.joinPassed===true&&out.macPublisher4===true;
        diag.addJoin(assist?'assist':'normal',sentHeaders,sentStatus,out.joinCode===undefined?-1:out.joinCode,out.joinReason||'',run);
        hilog.info(0x0303,'UUS5','join http=%{public}d code=%{public}d passed=%{public}d',out.joinHttp||0,out.joinCode||0,out.joinPassed?1:0);
        if(out.error==='join_http_rejected'||out.error==='join_room_device_offline'||out.error==='join_invalid_assistance_credentials'){
          const code=out.joinCode===2001||out.joinCode===1131?out.joinCode:-1;
          hilog.warn(0x0303,'UUP0','join_http_rejected http=%{public}d code=%{public}d',sentStatus,code);
          await this.cancel(out.error);return;
        }
        if(out.error==='publisher_platform_mismatch'){await this.cancel(assist?'协助设备平台未确认或暂不支持':'房间平台与已选设备不一致，请刷新设备列表');return;}
        if(assist&&out.joinPassed){
          this.lastAssistLeaveTarget='';this.lastAssistLeaveAccount='';
          try{onJoined?.();}catch(_){/* Local history must never interrupt a joined room. */}
        }
        if(!assist&&out.joinPassed&&roomTarget&&this.unconfirmedTarget===roomTarget&&this.cloudCleanupUnconfirmed){this.clearUnconfirmedLeave();}
        if(out.cursorTarget){this.applyCursorTarget(out.cursorTarget);}
        this.recordContext();
        if(out.joinCode===2002){
          // The H.264 retry tears the old room down and reconnects immediately; the cloud may
          // still be releasing it. Back off briefly instead of surfacing a false 2002 failure.
          if(retryH264&&this.hevcJoin2002Retries<2){
            this.markTiming('busyRetry');this.hevcJoin2002Retries++;
            const wait=this.hevcJoin2002Retries===1?600:1000;
            this.show('旧远控会话尚未释放，正在重试连接');
            await new Promise<void>((resolve:()=>void)=>{setTimeout(resolve,wait);});
            if(run!==this.epoch){return;}
            if(this.request===task){this.request=undefined;task.destroy();}
            req.body='';req.headers={};req.url='';
            // A rejected join consumed the selection but did not consume the
            // prepared renderer. Dispose it before another prepareVideo().
            const multi=!!this.multi;
            await this.stopRenderer();
            if(run!==this.epoch){return;}
            if(!this.foreground||this.codecRetryCancelled||!this.videoSettled){await this.cancel('codec_retry_interrupted');return;}
            const selection=await this.command({op:'select_device',deviceKey:deviceKey});
            if(run!==this.epoch){return;}
            if(!selection.selectionValid||selection.macTarget!==expectedMac||selection.harmonyHost!==expectedHarmony||!this.foreground||this.codecRetryCancelled){
              await this.cancel('device_selection_changed');return;
            }
            this.macTools=selection.macTools===true;
            this.multiRequested=multi;this.busy=false;
            await this.joinConfirmed(deviceKey,true,false);
            return;
          }
          if(assist){
            const previous=!!roomTarget&&roomTarget===this.lastAssistLeaveTarget&&!!this.lastAssistLeaveAccount&&this.lastAssistLeaveAccount===client.view.wallpaperAccountKey;
            await this.cancel(previous?'上次协助可能尚未结束（2002），请稍后重试':'协助设备暂时忙碌（2002），请稍后重试');return;
          }
          if(roomTarget&&this.unconfirmedTarget===roomTarget&&this.cloudCleanupUnconfirmed){
            await this.cancel('云端清理未确认，旧会话可能仍占用设备（2002），请刷新后重试');return;
          }
          if(this.portMappingOptions||this.dataOnly){
            await this.cancel('目标正在被其他设备控制（2002），请先在设备详情断开控制或接管桌面');return;
          }
          if(this.macTarget){
            // 2002 绝不自动 force_join；仅在用户点击接管并二次确认后由显式 forceJoin 进入。
            await this.cancel(forceJoin?'Mac 接管未完成（2002），对方会话可能未释放或已拒绝接管，请稍后重试':'Mac 正在被其他设备控制，请结束原会话后重试，或在设备详情确认接管');
            return;
          }
          if(!assist&&!this.detailOwner){
            const busyReason='目标设备正在被其他设备控制（2002）';
            await this.cancel(busyReason);
            if(this.epoch===run+1&&!this.busy&&!this.closing&&this.lastFailure===busyReason){
              this.joinBusy=true;this.joinBusyDeviceKey=deviceKey;
              this.show(busyReason);
            }
            return;
          }
          await this.cancel('目标正在被其他设备控制（2002），请先断开控制或接管桌面');return;
        }
        if(forceJoin&&this.macTarget&&!out.joinPassed){
          await this.cancel('Mac 接管被拒绝或未完成（服务代码 '+(out.joinCode===undefined?-1:out.joinCode)+'），可直接重试普通连接');return;
        }
        if(out.joinPassed){this.markTiming('joined');this.began=Date.now();}await this.apply(out,run);if(run===this.epoch&&this.busy){this.startTimer(run);}
      }finally{
        if(run===this.epoch){this.clearAssistance();}
        if(this.request===task){this.request=undefined;task.destroy();}
        req.body='';req.headers={};req.url='';
      }
    }catch(_){if(run===this.epoch){await this.cancel('join_transport_failure');}}
  }
  private startTimer(run:number):void {
    if(this.timer>=0){clearInterval(this.timer);this.timer=-1;}
    // 80ms while joining/negotiating (SDP + ICE candidate exchange), 250ms once the first
    // frame or data channel is up so a long session keeps a light polling load.
    this.pollFast=!this.firstFrame&&!this.dataOnly;
    this.timer=setInterval(()=>this.pollTick(run),this.pollFast?80:250);
  }
  private pollTick(run:number):void {if(run!==this.epoch||this.closing){return;}
    if(this.pollFast&&(this.firstFrame||this.dataOnly)){this.pollFast=false;if(this.timer>=0){clearInterval(this.timer);}this.timer=setInterval(()=>this.pollTick(run),250);}
    const ready=this.portMappingOptions?this.mappingReady:this.filesOnly?this.filesReady:this.controlOpen;
    if(!ready&&Date.now()-this.began>45000){this.cancel('handshake_deadline');return;}
    const tickAt=this.timingStart&&this.peer?Date.now():0;
    if(tickAt){
      if(this.lastIceTick){this.maxTickGap=Math.max(this.maxTickGap,tickAt-this.lastIceTick);}
      this.lastIceTick=tickAt;
    }
    if(this.pollingRun===run){return;}this.pollingRun=run;
    this.enqueue({op:'signal_tick'},run);
    if(this.peer){this.chain=this.chain.then(async()=>{
      if(run!==this.epoch||this.closing){return;}
      const collectDiagnostics=!this.portMappingOptions&&!this.multi&&this.inputPending===0&&Date.now()-this.lastRtpDiagnosticAt>=1500;
      if(collectDiagnostics){this.lastRtpDiagnosticAt=Date.now();}
      const startedAt=tickAt?Date.now():0;
      const p=await this.peerCommand({op:'peer_poll',collectDiagnostics:collectDiagnostics});if(run!==this.epoch||this.closing){return;}if(p.error){await this.cancel(p.error);return;}
      if(p.portMappings){await this.pollMappings(p.portMappings,run);}
      if(run!==this.epoch||this.closing){return;}
      if(this.portMappingOptions){
        if(!p.portMappings){await this.cancel('port_mapping_status_unavailable');return;}
        await this.sendCandidates(p.candidates||[],run);return;
      }
      try{
        this.observeJoin(p,tickAt,startedAt);
        diag.addTransport(run,!!p.controlOpen,!!p.echoReceived,p.mediaPackets||0,p.accessUnits||0,
          p.iceState,p.dtlsState,p.connectionState,p.tracksObserved,p.videoRequested);
        center.updateConnection(p.connectionInfo);
        this.portraitStatus=Array.isArray(p.portraitSettings)?p.portraitSettings:[];
        this.logLegacyCapture(p.legacyCapture);
        if(!this.multi&&p.rtpDiagnostics){logRtpDiagnostics(p.rtpDiagnostics);}
      }catch(_){diag.addSession(run,'stats_skipped','rtp_stats');}
      if(this.controlOpen&&!p.controlOpen){await this.cancel('control_channel_closed');return;}
      if(!this.controlOpen&&p.controlOpen){this.controlOpenedAt=Date.now();}
      this.controlOpen=!!p.controlOpen;const nextTouch=this.macTarget?3:p.touchSupport||((p.touchQueryExhausted)?3:0);if(this.touchSupport===2&&nextTouch!==2){this.releaseInputs();}this.touchSupport=nextTouch;this.controlEcho=!!p.echoReceived;if(this.filesOnly&&this.fileChannelOpen&&!p.fileChannelOpen){await this.cancel('file_channel_closed');return;}this.fileChannelOpen=!!p.fileChannelOpen;if(this.multi){await this.pollMulti(p);if(run!==this.epoch||this.closing){return;}}
      if(!this.dataOnly&&(this.inputPending===0||this.displayBlocked)){await this.readMetrics(run);}
      if(run!==this.epoch||this.closing){return;}
      const v:VideoState=this.dataOnly||this.multi?{}:this.readVideo(p);
      const state=`ICE=${p.iceState||'?'} PC=${p.connectionState||'?'} DTLS=${p.dtlsState||'?'} tracks=${p.tracksObserved||0} dcOpen=${p.dataChannelsOpen||0} CONTROL=${this.controlOpen} echo=${!!p.echoReceived} videoReq=${!!p.videoRequested} RTP=${p.mediaPackets||0} AU=${p.accessUnits||0} input=${p.inputSent||0}\n${this.videoText}`;if(state!==this.lastPeer){this.lastPeer=state;hilog.info(0x0303,'UUP0','transport=%{public}s video=%{public}s',state,this.diagnostic);}this.show(this.terminalOnly?(this.controlOpen?'终端通道已连接':'正在建立终端连接'):this.lockOnly?(this.controlOpen?'锁屏通道已连接':'正在建立锁屏连接'):this.catalogOnly?(this.controlOpen?'应用通道已连接':'正在建立安全应用连接'):this.filesOnly?(this.filesReady?'文件通道已连接':'正在建立安全文件连接'):this.firstFrame||this.readOnlyFrameVisible?(this.readOnlyInventory?this.displayText:'远程桌面已显示，可操作'):this.multiOpening?'正在切换显示器，等待新画面':this.controlOpen?'已连接，等待首帧画面':'正在建立安全远控连接');
      await this.sendCandidates(p.candidates||[],run);
      if(run!==this.epoch){return;}
      if(!this.multi&&!this.answered&&!this.controlOpen&&this.desktopOfferAt>0&&
        Date.now()-this.desktopOfferAt>=3500&&await this.retryUnsupportedHevc(run,'no_sdp_answer')){return;}
      if(!this.filesOnly&&!this.catalogOnly&&!this.lockOnly&&!this.terminalOnly&&this.controlOpen&&!this.multi&&!this.macTarget&&this.inputPending===0&&Date.now()-this.lastHeartbeat>=1000){this.lastHeartbeat=Date.now();await this.peerCommand({op:'peer_input',event:{heartbeat:'kbd_heartbeat'} as RemoteInput});}
      if(run!==this.epoch){return;}
      if(this.multi&&this.primaryAttached&&!this.primaryEverFrame&&!this.multiOpening&&this.answered&&!this.firstFrame&&Date.now()-this.answerAt>20000){this.lastFailure='多屏协商未完成，可选择单窗口重试';this.legacyRetryAvailable=true;}
      if(v.error&&(this.rebindingSurface||this.detachedGeneration||this.waitingSurfaceFrame)){await this.cancel('surface_destroyed','surface_rebind_failed');return;}
      if(v.released&&!v.error){await this.cancel('video/native_released');return;}
      if(v.error){const reason=this.videoFailure(v,'decode');if(this.roomCodec===2&&await this.retryUnsupportedHevc(run,reason)){return;}await this.cancel(reason);return;}
      if(p.mediaError){if(this.roomCodec===2&&await this.retryUnsupportedHevc(run,'media/unsupported_codec')){return;}await this.cancel('media/unsupported_codec');return;}
      const frameDeadline=this.initialFrameTimedOut();
      if(this.videoSampleValid&&(frameDeadline||this.hevcFallbackTimedOut())){const phase=(p.mediaPackets||0)===0?'no_rtp':(p.accessUnits||0)===0?'no_access_unit':!v.firstSps||!v.firstPps||!v.firstIdr?'waiting_parameter_sets_idr':(v.submitted||0)===0?'no_decoder_input':(v.decoded||0)===0?'no_decode_output':'no_surface_render';const reason='video/'+phase+(frameDeadline?' deadline=20s':' hevc_fallback deadline=5s');if(this.roomCodec===2&&await this.retryUnsupportedHevc(run,reason)){return;}await this.cancel(reason);return;}
      if(p.connectionState==='failed'||p.iceState==='failed'||p.connectionState==='disconnected'||p.iceState==='disconnected'||p.connectionState==='closed'){await this.cancel('peer_failed');return;}
    }).catch(()=>{if(run===this.epoch){this.cancel('peer_poll_failure');}});}
    this.chain=this.chain.finally(()=>{if(this.pollingRun===run){this.pollingRun=-1;}});
  }
  private async sendCandidates(candidates:Object[],run:number):Promise<void> {
    for(const candidate of candidates){if(run!==this.epoch){return;}this.localCandidates++;await this.apply(await this.command({op:'signal_candidate',candidate:candidate}),run);}
  }
  private signalSnapshot:SignalSnapshot|undefined=undefined;
  private async apply(r:Reply,run:number):Promise<void>{
    if(run!==this.epoch){return;}
    const ack=r.signal?.termReason==='ack_rejected'?r.signal.ackCode:undefined;
    const refusal=ack!==undefined&&Number.isInteger(ack)&&ack>=0&&ack<=999999?'signal_ack_'+String(ack):'';
    if(r.signal){
      this.connectionPhase=r.signal.state;
      this.signalSnapshot={state:r.signal.state,ackCode:r.signal.ackCode,socketConnected:r.signal.socketConnected,controlAck:r.signal.controlAck,
        textFrames:r.signal.textFrames,offers:r.signal.offers,candidateIndex:r.signal.candidateIndex};
      // Record before the best-effort disconnect action can fail and hide the original cause.
      if(r.actions?.some((action:Action):boolean=>action.kind==='close')){
        diag.addSignalTerminal(run,r.signal.termReason??'unknown',this.signalSnapshot);
      }
      if(r.signal.signalingCandidates!==undefined){this.signalingCandidates=r.signal.signalingCandidates;}
      if(r.signal.candidateIndex!==undefined){this.signalingCandidateIndex=r.signal.candidateIndex;}
      if(r.signal.controlAck===true||r.signal.state==='offer_wait'||r.signal.state==='ready'){this.controlAckReceived=true;this.clearPollingCredentials();}
      if(r.signal.signalingCandidates!==undefined||r.signal.wsConnectTimeoutMs!==undefined){
        diag.addSignalMeta(run,r.signal.signalingCandidates??-1,r.signal.wsConnectTimeoutMs??-1,r.signal.candidateIndex);
      }
      const status=JSON.stringify(r.signal);
      if(status!==this.lastSignalJson){
        this.lastSignalJson=status;
        hilog.info(0x0303,'UUS5','signal_state=%{public}s',status);
        if(!this.controlOpen){
          if(r.signal.state==='engine_wait'){this.show(this.pollingSig?'正在建立 HTTPS 轮询信令':this.rustSig?'正在建立信令直连':'正在握手信令');}
          else if(r.signal.state==='socket_wait'){this.show('信令已连接，正在确认会话');}
          else{this.show(refusal?remoteFailureMessage(refusal):r.signal.state+' · '+r.signal.message);}
        }
      }
      if(!this.wsEngineConfirmed&&SessionClient.engineConfirmedState(r.signal.state)){
        this.markTiming('engine');this.wsEngineConfirmed=true;
        this.clearSignalCredentials();
        this.lastPingAt=Date.now();
        diag.addSocket(run,'engineio_confirmed',this.wsPhase(),0,0);
      }
      if(this.wsEngineConfirmed&&(r.signal.pings||0)>this.receivedPings){
        const now=Date.now();
        diag.addSession(run,'heartbeat','none',now-this.lastPingAt);
        this.receivedPings=r.signal.pings||0;this.lastPingAt=now;
      }
    }
    if(r.error){await this.cancel(r.error);return;}
    for(const a of r.actions||[]){if(run!==this.epoch){return;}
      if(a.kind==='connect'&&a.url){await this.connect(a,run);}
      else if(a.kind==='text'&&(this.ws!==undefined||this.rustSig||this.pollingSig)){
        let ok:boolean=false;
        try{
          if(this.pollingSig){ok=this.pollingClient?.sendText(a.text||'')===true;}
          else if(this.rustSig){ok=await this.sendRust('text',a.text||'');}
          else if(this.ws){ok=await this.ws.send(a.text||'');}
        }catch(error){
          if(!refusal||a.text!=='41'){throw error as Error;}
        }finally{
          if(!ok&&run===this.epoch&&(a.text==='40'||a.text?.startsWith('451-11['))){
            diag.addSignalTerminal(run,a.text==='40'?'send_40_failed':'send_control_failed',this.signalSnapshot);
          }
        }
        // A failed best-effort disconnect must not hide the control refusal.
        if(!ok&&!(refusal&&a.text==='41')){throw new Error('send_failed');}
        if((a.text||'').startsWith('42')){hilog.info(0x0303,'UUS5','peer_summary=soac_send_submitted');}
      }
      else if(a.kind==='binary'&&(this.ws!==undefined||this.rustSig||this.pollingSig)){
        let sent:boolean=false;
        try{
          if(this.pollingSig){sent=this.pollingClient?.sendBinary(a.base64||'')===true;}
          else if(this.rustSig){sent=await this.sendRust('binary',a.base64||'');}
          else if(this.ws){const bytes=new util.Base64Helper().decodeSync(a.base64||'');sent=await this.ws.send(bytes.buffer);}
        }finally{
          if(!sent&&run===this.epoch){diag.addSignalTerminal(run,'send_control_failed',this.signalSnapshot);}
        }
        if(a.cursorCaptureWire!==undefined){
          hilog.info(0x0303,'UUCursor','stage=initial run=%{public}d flag=%{public}d sent=%{public}d',run,a.cursorCaptureWire,sent?1:0);
        }
        if(!sent){throw new Error('send_failed');}
      }
      else if(a.kind==='close'){
        if(refusal){await this.cancel(refusal,'signal_closed');return;}
        const reason=r.signal?.state==='timed_out'?'signal_timeout':'signal_closed';
        await this.cancel(this.portMappingOptions?(r.signal?.message||reason):reason);return;
      }
      a.text='';a.base64='';a.url='';a.headers={};
    }
    if(run!==this.epoch){return;}
    if(r.peerConfig){
      this.markTiming('peerStart');
      const p=await this.peerCommand({op:'peer_start',roomGeneration:r.roomGeneration,config:r.peerConfig,filesOnly:this.filesOnly,catalogOnly:this.catalogOnly,lockOnly:this.lockOnly,terminalOnly:this.terminalOnly,multiVideo:!!this.multi});if(run!==this.epoch){return;}if(p.error||!p.offer){await this.cancel(p.error||'missing_offer');return;}this.peerGeneration=r.roomGeneration||0;if(this.macTarget&&this.multi){this.multi.roomGeneration=this.peerGeneration;}this.clipboardRevision=0;this.settingRevision=0;this.peer=true;const lines=p.offer.split('\r\n');
      hilog.info(0x0303,'UUS5','real_offer app=%{public}d audio=%{public}d video=%{public}d quic=%{public}d max_message=%{public}d delay_ms=0',lines.filter((l:string)=>l.startsWith('m=application')).length,lines.filter((l:string)=>l.startsWith('m=audio')).length,lines.filter((l:string)=>l.startsWith('m=video')).length,p.offer.includes('a=x-uuremote-quic')?1:0,p.offer.includes('a=max-message-size:262144')?1:0);
      hilog.info(0x0303,'UUS5','offer_extensions videoCount=%{public}d hasMid=%{public}d hasRid=%{public}d hasRepairedRid=%{public}d',lines.filter((l:string)=>l.startsWith('m=video')).length,lines.some((l:string)=>l.startsWith('a=extmap:')&&l.includes('urn:ietf:params:rtp-hdrext:sdes:mid'))?1:0,lines.some((l:string)=>l.startsWith('a=extmap:')&&l.includes('urn:ietf:params:rtp-hdrext:sdes:rtp-stream-id'))?1:0,lines.some((l:string)=>l.startsWith('a=extmap:')&&l.includes('urn:ietf:params:rtp-hdrext:sdes:repaired-rtp-stream-id'))?1:0);
      await this.apply(await this.command({op:'signal_offer',sdp:p.offer}),run);p.offer='';
      if(run===this.epoch&&!this.closing){this.markTiming('offer');this.desktopOfferAt=Date.now();}
    }
    if(run===this.epoch&&r.peerEvent&&this.peer){const e=r.peerEvent as Record<string,Object>;const p=await this.peerCommand({op:'peer_receive',event:r.peerEvent});if(run!==this.epoch){return;}if(p.error){if(p.error==='remote_hevc_unsupported'&&await this.retryUnsupportedHevc(run)){return;}await this.cancel(p.error);return;}if(e['type']==='answer'){this.markTiming('answer');this.answered=true;this.answerAt=Date.now();this.show(this.dataOnly?'安全协商完成，等待数据通道':'真实 SDP Answer 已应用，等待桌面');}if(e['type']==='candidate'){this.remoteCandidates++;}}
  }
  private async retryUnsupportedHevc(run:number,reason:string='remote_hevc_unsupported'):Promise<boolean>{
    if(!this.foreground||run!==this.epoch||this.roomCodec!==2||this.videoCodecPreference!==0||this.codecFallbackAttempted||this.codecRetrying||this.detailOwner!==0||this.selected==='assistance'||this.dataOnly){return false;}
    const key=this.selected,name=this.deviceName,watch=this.watch,multi=!!this.multi;
    const expectedMac=this.macTarget,expectedHarmony=this.isHarmonyTarget();
    if(!key){return false;}
    this.codecFallbackAttempted=true;this.codecRetrying=true;this.codecRetryCancelled=false;
    try{
      // End only our old room and finish renderer cleanup before a single retry.
      // An AVC-only host can close before producing any SDP answer.
      await this.cancel('codec_fallback');
      if(this.codecRetryCancelled||!this.foreground||(!this.windowActive&&!multi)||this.busy||this.closing||!this.videoSettled){return true;}
      const state=JSON.parse(videoStatus()) as VideoState;if(state.reusable===false){return true;}
      const selected=await this.command({op:'select_device',deviceKey:key});
      if(this.codecRetryCancelled||!this.foreground||(!this.windowActive&&!multi)){return true;}
      if(!selected.selectionValid||selected.macTarget!==expectedMac||selected.harmonyHost!==expectedHarmony){
        this.lastFailure='device_selection_changed';this.show('设备平台已变化，请刷新列表后重新选择');return true;
      }
      this.macTools=selected.macTools===true;
      this.cursorTargetOs=expectedMac?'mac':'';if(expectedMac){this.cursorCaptureFlag=false;this.resetCursorShape();}
      this.harmonyTargetKey=expectedHarmony?key:'';
      this.selected=key;this.deviceName=name;this.watch=watch;this.multiRequested=multi;this.decoderOverride=1;this.deviceCodecOverride=1;
      // Remember this device needs H.264 so the next reconnect skips the failing H.265 attempt.
      this.videoPreferences?.saveDeviceCodec(key,1).catch(()=>{});
      hilog.info(0x0303,'UUS5','codec_fallback from=2 to=1 reason=%{public}s',reason);
      this.show('正在使用 H.264 重新连接');
      await this.joinConfirmed(key,true);
    }finally{this.codecRetrying=false;this.show(this.text);}
    return true;
  }
  private async connect(a:Action,run:number):Promise<void>{
    if(run!==this.epoch||this.closing){return;}
    this.stopRust('transport_change');
    this.stopPolling();
    this.signalUrl=a.url||'';this.signalHeaders=a.headers||{};
    this.pollingUrl=this.signalUrl;this.pollingToken=this.signalHeaders['X-NRD-AUTH']||'';
    this.probeUrl=this.signalUrl;this.probeToken=this.signalHeaders['X-NRD-AUTH']||'';
    this.probeSlot=client.activeSlot();this.probeAccount=client.view.wallpaperAccountKey||'';this.probeUntil=0;
    this.receivedPings=0;this.lastPingAt=0;
    const instance=++this.wsInstance;
    this.wsOpenVerified=false;this.wsEngineConfirmed=false;this.wsFirstPacket=false;
    const old=this.ws;this.ws=undefined;
    if(old){try{old.close().catch(()=>{});}catch(_){}}
    if(run!==this.epoch||this.closing){return;}
    this.show('正在握手信令');
    const ws=webSocket.createWebSocket();this.ws=ws;this.closeObserved=false;
    let fellBack:boolean=false;
    const current=():boolean=>!fellBack&&run===this.epoch&&instance===this.wsInstance&&!this.closing;
    // Always try NetworkKit first. Only an explicit pre-upgrade HTTP 400 can switch transports.
    const toRust=():void=>{
      if(!current()||this.wsOpenVerified||this.wsFirstPacket){return;}
      fellBack=true;
      try{ws.off('open');ws.off('message');ws.off('error');ws.off('close');}catch(_){}
      try{ws.close().catch(()=>{});}catch(_){}
      if(this.ws===ws){this.ws=undefined;}
      this.show('正在切换信令直连');
      this.startRustSignaling(run);
    };
    diag.addSocket(run,'requested','pre_upgrade',0,0);
    ws.on('open',(err:BusinessError,value:Object)=>{
      if(!current()){
        if(this.ws!==ws){ws.close().catch(()=>{});}
        return;
      }
      const code=(value as SocketOpen).status;
      if(code===400&&!this.wsOpenVerified&&!this.wsFirstPacket){
        diag.addSocket(run,'failure','pre_upgrade',err?.code||0,400);
        toRust();return;
      }
      hilog.info(0x0303,'UUS5','ws_open offline=%{public}d status=%{public}d',this.offline?1:0,code);
      this.wsOpenVerified=code===101;
      if(code===101){this.markTiming('ws');this.clearSignalCredentials();}
      diag.addSocket(run,'upgrade',this.wsPhase(),0,code);
      if(code!==101){this.cancel('invalid_upgrade_status');}
    });
    ws.on('message',(err:BusinessError,data:string|ArrayBuffer)=>{if(!current()){return;}if(err){this.cancel('ws_message_error');return;}if(!this.wsFirstPacket){this.wsFirstPacket=true;diag.addSocket(run,'first_packet',this.wsPhase(),0,0);}if(typeof data==='string'){if(data.length>1048576){this.cancel('text_limit');return;}this.enqueue({op:'signal_text',text:data},run);}else{if(data.byteLength>1048576){this.cancel('binary_limit');return;}this.enqueue({op:'signal_binary',base64:new util.Base64Helper().encodeToStringSync(new Uint8Array(data))},run);}});
    ws.on('close',(err:BusinessError,result:webSocket.CloseResult)=>{
      // Only this socket can acknowledge its own shutdown. The closing room
      // has already advanced epoch, but still needs the local close signal.
      if(fellBack||instance!==this.wsInstance||(!current()&&!(this.closing&&run+1===this.epoch))){return;}
      this.closeObserved=true;
      if(this.closeWait){this.closeWait();this.closeWait=undefined;}
      hilog.info(0x0303,'UUS5','ws_closed code=%{public}d',result.code);
      if(current()){
        diag.addSocket(run,'closed',this.wsPhase(),result.code,0);
        diag.addSignalTerminal(run,'ws_close',this.signalSnapshot,result.code);
        this.cancel(result.code===1000?'remote_socket_closed':'remote_socket_lost');
      }
    });
    ws.on('error',(err:BusinessError)=>{
      hilog.warn(0x0303,'UUS5','ws_error code=%{public}d',err.code);
      if(!current()){return;}
      const pre=!this.wsOpenVerified;
      const detail:Object|undefined=(err as Object as BusinessError<Object>).data;
      const st=httpStatusValue(detail);
      diag.addSocket(run,'failure',this.wsPhase(),err.code,st);
      if(pre){
        diag.addProbe('live','err',err.code,st,err.message||'');
      }
      if(pre&&st===400&&!this.wsFirstPacket){toRust();return;}
      diag.addSignalTerminal(run,'ws_error',this.signalSnapshot);
      if(pre&&!this.wsFirstPacket&&this.canFailoverCandidate()){
        fellBack=true;
        try{ws.off('open');ws.off('message');ws.off('error');ws.off('close');}catch(_){}
        try{ws.close().catch(()=>{});}catch(_){}
        if(this.ws===ws){this.ws=undefined;}
        this.clearPollingCredentials();
        void this.tryNextSignalCandidate(run).then((switched:boolean)=>{
          if(!switched&&run===this.epoch&&!this.closing){
            this.clearSignalCredentials();
            this.cancel('websocket_transport_error');
          }
        });
        return;
      }
      this.clearSignalCredentials();
      if(run===this.epoch){this.cancel('websocket_transport_error');}
    });
    const options:webSocket.WebSocketRequestOptions={header:this.signalHeaders,skipServerCertVerification:false,pingInterval:20,pongTimeout:10};
    // SignalCore owns the room handshake timeout. Keep signal_tick running while connect is pending.
    const rejected=(event:string):void=>{
      if(!current()||this.wsOpenVerified||this.wsFirstPacket){return;}
      diag.addSocket(run,event,this.wsPhase(),0,0);
      this.cancel('join_transport_failure');
    };
    try{
      ws.connect(this.signalUrl,options).then((accepted:boolean)=>{
        if(!accepted){rejected('connect_false');}
      }).catch(()=>rejected('connect_reject'));
    }catch(_){rejected('connect_reject');}
  }
  // Manual "run connection self-check" (设置→诊断与反馈 button). Uses the last
  // attempted signaling endpoint, runs the 4 read-only probes sequentially, and
  // records each result into the diagnostic text. Never auto-runs on normal connect.
  async runSelfCheck():Promise<string>{
    this.checkProbeOwner();
    const url:string=this.probeUrl;const token:string=this.probeToken;
    if(url.length===0||token.length===0){return 'no_endpoint';}
    const profiles:string[]=['base','noproxy','tls12','noproxy_tls12'];
    for(let i=0;i<profiles.length;i++){
      this.checkProbeOwner();
      if(url!==this.probeUrl||token!==this.probeToken){return 'no_endpoint';}
      await this.probeOnce(profiles[i],url,token);
    }
    return 'done';
  }
  private probeOnce(name:string,url:string,token:string):Promise<void>{
    return new Promise<void>((resolve:()=>void)=>{
      const opt:webSocket.WebSocketRequestOptions={header:{'X-NRD-AUTH':token,'X-NRD-CONTROLLING':'0','streamer_version':'V3.1.14','streamer_flag':'{"sdp_flags":{"gzip_sdp":false}}'},skipServerCertVerification:false};
      if(name==='noproxy'||name==='noproxy_tls12'){opt.proxy='no-proxy';}
      if((name==='tls12'||name==='noproxy_tls12')&&webSocket.TlsProtocol!==undefined){opt.minSupportTlsProtocol=webSocket.TlsProtocol.TLS_V_1_2;}
      const probe:webSocket.WebSocket=webSocket.createWebSocket();
      let settled:boolean=false;let timer:number=-1;
      const finish=(result:string,sdk:number,status:number,message:string):void=>{
        if(settled){return;}settled=true;
        if(timer>=0){clearTimeout(timer);}
        try{probe.off('open');probe.off('error');probe.off('close');}catch(_){}
        diag.addProbe(name,result,sdk,status,message);
        try{probe.close({code:1000,reason:'selfcheck'}).catch(()=>{});}catch(_){}
        resolve();
      };
      probe.on('open',(err:BusinessError,value:Object)=>{const code=(value as SocketOpen).status;finish(code===101?'open':'status',0,code,'');});
      probe.on('error',(err:BusinessError)=>{const detail:Object|undefined=(err as Object as BusinessError<Object>).data;finish('err',err.code,httpStatusValue(detail),err.message||'');});
      timer=setTimeout(()=>{finish('timeout',0,0,'');},4000);
      probe.connect(url,opt).then((ok:boolean)=>{if(!ok){finish('false',0,0,'');}}).catch(()=>{finish('reject',0,0,'');});
    });
  }
  private startRustSignaling(run:number):void{
    if(run!==this.epoch||this.closing){return;}
    this.stopRust('transport_change');
    const handle:number=++SessionClient.wsHandleSeq;
    this.rustSig=true;this.rustHandle=handle;this.rustOpened=false;this.rustTickBusy=false;
    const token:string=this.signalHeaders['X-NRD-AUTH']||'';
    const url:string=this.signalUrl;
    this.clearSignalCredentials();
    diag.addSocket(run,'fallback_requested',this.wsPhase(),0,0);
    hilog.info(0x0303,'UUS5','ws_fallback rust handle=%{public}d',handle);
    const openReq:WsOpenReq={op:'ws_open',handle:handle,url:url,token:token};
    const failed=():void=>{
      if(run!==this.epoch||handle!==this.rustHandle||!this.rustSig||this.closing||this.rustOpened){return;}
      this.rustFailure(run,false,'io');
    };
    this.rustTimer=setInterval(()=>{void this.rustTick(run);},40);
    try{wsCall(JSON.stringify(openReq)).then((raw:string)=>{
      if((JSON.parse(raw) as WsOkReply).ok===false){failed();}
    }).catch(failed);}catch(_){failed();}
  }
  private canFailoverCandidate():boolean{
    return this.busy&&!this.closing&&!this.controlAckReceived&&!this.candidateSwitching&&
      this.signalingCandidates>1&&this.signalingCandidateIndex+1<this.signalingCandidates;
  }
  private async tryNextSignalCandidate(run:number):Promise<boolean>{
    if(run!==this.epoch||!this.canFailoverCandidate()){return false;}
    this.candidateSwitching=true;
    try{
      this.stopRust('transport_change');
      this.stopPolling();
      this.clearPollingCredentials();
      const next=await this.command({op:'signal_next_candidate'});
      if(run!==this.epoch||this.closing){return true;}
      const hasConnect=Array.isArray(next.actions)&&next.actions.some((a:Action)=>a.kind==='connect'&&!!a.url);
      if(!hasConnect){return false;}
      await this.apply(next,run);
      return true;
    }catch(_){return false;}
    finally{if(run===this.epoch){this.candidateSwitching=false;}}
  }
  private createPollingTransport():PollingTransport{
    return {
      request:(req:PollingHttpRequest):PollingHttpTask=>{
        const task=http.createHttp();
        let closed:boolean=false;
        const destroy=():void=>{if(!closed){closed=true;try{task.destroy();}catch(_){}}};
        const options:http.HttpRequestOptions={
          method:req.method==='POST'?http.RequestMethod.POST:http.RequestMethod.GET,
          header:req.headers,
          expectDataType:http.HttpDataType.STRING,
          usingCache:false,
          usingProtocol:http.HttpProtocol.HTTP1_1,
          connectTimeout:req.connectTimeout,
          readTimeout:req.readTimeout,
          maxLimit:2097152,
          maxRedirects:0,
          remoteValidation:'system',
        };
        if(req.body!==undefined&&req.body.length>0){options.extraData=req.body;}
        const promise:Promise<PollingHttpResponse>=task.request(req.url,options).then(
          (res:http.HttpResponse):PollingHttpResponse=>{
            const body:string=typeof res.result==='string'?res.result:'';
            destroy();
            return {status:res.responseCode,body:body};
          },
          (err:Object):Promise<PollingHttpResponse>=>{
            destroy();
            return Promise.reject(err);
          }
        );
        return {promise:promise,abort:destroy};
      },
    };
  }
  private canFallbackToPolling():boolean{
    return this.busy&&!this.closing&&!this.controlAckReceived&&
      this.pollingUrl.length>0&&this.pollingToken.length>0&&
      !this.pollingTriedCandidates.has(this.signalingCandidateIndex);
  }
  private startPollingSignaling(run:number):void{
    if(run!==this.epoch||this.closing||!this.canFallbackToPolling()){return;}
    this.stopRust('transport_change');
    this.stopPolling();
    const candIdx:number=this.signalingCandidateIndex;
    this.pollingTriedCandidates.add(candIdx);
    const url:string=this.pollingUrl;
    const token:string=this.pollingToken;
    this.clearPollingCredentials();
    this.wsOpenVerified=false;this.wsEngineConfirmed=false;this.wsFirstPacket=false;
    this.pollingSig=true;
    diag.addSocket(run,'polling_requested',this.wsPhase(),0,0,'','','',candIdx);
    this.show('正在切换 HTTPS 轮询信令');
    let polling:SignalPollingClient;
    polling=new SignalPollingClient(this.createPollingTransport(),{
      onOpen:():void=>{
        if(run!==this.epoch||!this.pollingSig||this.pollingClient!==polling||this.closing){return;}
        this.wsOpenVerified=true;
        this.markTiming('pollingOpen');
        diag.addSocket(run,'polling_open',this.wsPhase(),0,200,'','','',candIdx);
      },
      onText:(text:string):void=>{
        if(run!==this.epoch||!this.pollingSig||this.pollingClient!==polling||this.closing){return;}
        if(!this.wsFirstPacket){this.wsFirstPacket=true;diag.addSocket(run,'first_packet',this.wsPhase(),0,0,'','','',candIdx);}
        if(text.length>1048576){this.stopPolling();this.cancel('text_limit');return;}
        this.enqueue({op:'signal_text',text:text},run);
      },
      onBinary:(base64:string):void=>{
        if(run!==this.epoch||!this.pollingSig||this.pollingClient!==polling||this.closing){return;}
        if(!this.wsFirstPacket){this.wsFirstPacket=true;diag.addSocket(run,'first_packet',this.wsPhase(),0,0,'','','',candIdx);}
        if(base64.length>1500000){this.stopPolling();this.cancel('binary_limit');return;}
        this.enqueue({op:'signal_binary',base64:base64},run);
      },
      onFailure:(httpStatus:number,detail:string):void=>{
        this.pollingFailure(run,false,detail,httpStatus,candIdx);
      },
      onClosed:():void=>{
        this.pollingFailure(run,true,'closed',0,candIdx);
      },
      // Only the retiring transport may finish its POSTs after cancel advances epoch.
      isCurrent:():boolean=>this.pollingSig&&this.pollingClient===polling&&
        (this.closing?run+1===this.epoch:run===this.epoch),
    },{autoPong:false});
    this.pollingClient=polling;
    if(!polling.start(url,token)){
      this.pollingFailure(run,false,'invalid',0,candIdx);
    }
  }
  private pollingFailure(run:number,closed:boolean,detail:string,httpStatus:number=0,candIdx:number=this.signalingCandidateIndex):void{
    if(run!==this.epoch||!this.pollingSig||this.closing){return;}
    diag.addSignalTerminal(run,closed?'polling_closed':'polling_failure',this.signalSnapshot);
    diag.addSocket(run,closed?'polling_closed':'polling_failure',this.wsPhase(),closed?1000:0,httpStatus,detail,'','',candIdx);
    this.stopPolling();
    const reason:string=closed?'remote_socket_closed':'websocket_transport_error';
    if(!this.controlAckReceived&&this.canFailoverCandidate()){
      void this.tryNextSignalCandidate(run).then((switched:boolean)=>{
        if(!switched&&run===this.epoch&&!this.closing){this.cancel(reason,'polling_transport_error');}
      });
      return;
    }
    this.cancel(reason,'polling_transport_error');
  }
  private stopPolling():void{
    const current:SignalPollingClient|undefined=this.pollingClient;
    this.pollingClient=undefined;
    this.pollingSig=false;
    if(current){try{current.stop();}catch(_){}}
  }
  private rustFailure(run:number,closed:boolean,detail:string,code:number=0,httpCode:number=0,alert:string='',dir:string='',closeCode:number=0):void{
    if(run!==this.epoch||!this.rustSig||this.closing){return;}
    const term=dir==='send_40'?'send_40_failed':dir==='send_control'?'send_control_failed':
      (detail==='tls_eof'||detail==='eof')?'ws_eof':closed?'ws_close':'ws_error';
    diag.addSignalTerminal(run,term,this.signalSnapshot,closeCode);
    diag.addSocket(run,closed?'fallback_closed':'fallback_failure',this.wsPhase(),code,httpCode,detail,alert,dir,this.signalingCandidateIndex);
    if(this.canFallbackToPolling()){
      this.startPollingSignaling(run);
      return;
    }
    const reason=closed?'remote_socket_closed':'websocket_transport_error';
    const source=detail==='reset'?'ws_reset':reason;
    if(this.canFailoverCandidate()){
      this.stopRust('transport_change');
      void this.tryNextSignalCandidate(run).then((switched:boolean)=>{
        if(!switched&&run===this.epoch&&!this.closing){this.cancel(reason,source);}
      });
      return;
    }
    this.stopRust(source);this.cancel(reason,source);
  }
  private async rustTick(run:number):Promise<void>{
    if(run!==this.epoch||!this.rustSig||this.rustTickBusy||this.closing){return;}
    const handle=this.rustHandle;
    this.rustTickBusy=true;
    try{
      const pollReq:WsHandleReq={op:'ws_poll',handle:handle};
      const raw:string=await wsCall(JSON.stringify(pollReq));
      if(run!==this.epoch||handle!==this.rustHandle||!this.rustSig||this.closing){return;}
      const r=JSON.parse(raw) as WsPollReply;
      const frames:WsPollFrame[]=r.frames||[];
      if(!this.rustOpened&&(r.status==='open'||(r.http===101&&frames.length>0))){
        this.markTiming('rustWs');this.rustOpened=true;this.wsOpenVerified=true;
        diag.addSocket(run,'fallback_upgrade',this.wsPhase(),0,101);
      }
      for(let i=0;i<frames.length;i++){const f:WsPollFrame=frames[i];
        if(f.type==='text'){
          if(!this.wsFirstPacket){this.wsFirstPacket=true;diag.addSocket(run,'first_packet',this.wsPhase(),0,0);}
          if((f.text||'').length>1048576){this.stopRust('text_limit');await this.cancel('text_limit');return;}
          this.enqueue({op:'signal_text',text:f.text||''},run);
        }
        else if(f.type==='binary'){
          if(!this.wsFirstPacket){this.wsFirstPacket=true;diag.addSocket(run,'first_packet',this.wsPhase(),0,0);}
          if((f.base64||'').length>1500000){this.stopRust('binary_limit');await this.cancel('binary_limit');return;}
          this.enqueue({op:'signal_binary',base64:f.base64||''},run);
        }
        else if(f.type==='close'||f.type==='error'){
          this.rustFailure(run,f.type==='close',r.detail||'',r.code,r.http,r.alert||'',r.dir||'',r.closeCode??0);return;
        }
      }
      if(r.status==='error'||r.status==='closed'||(r.status==='none'&&this.rustOpened)){
        this.rustFailure(run,r.status==='closed',r.detail||'',r.code,r.http,r.alert||'',r.dir||'',r.closeCode??0);return;
      }
    }catch(_){
      if(handle===this.rustHandle){this.rustFailure(run,false,'io');}
    }
    finally{if(this.rustHandle===handle){this.rustTickBusy=false;}}
  }
  private async sendRust(kind:string,payload:string):Promise<boolean>{
    try{
      const sendReq:WsSendReq={op:'ws_send',handle:this.rustHandle,kind:kind,data:payload};
      const raw:string=await wsCall(JSON.stringify(sendReq));
      const r=JSON.parse(raw) as WsOkReply;return r.ok===true;
    }catch(_){return false;}
  }
  private closingSource:string='none';
  private stopRust(source:string=this.closingSource):void{
    if(this.rustTimer>=0){clearInterval(this.rustTimer);this.rustTimer=-1;}
    if(this.rustSig){
      diag.addSession(this.closing?this.epoch-1:this.epoch,'stopRust',source);
      const closeReq:WsHandleReq={op:'ws_close',handle:this.rustHandle};
      this.rustSig=false;
      try{wsCall(JSON.stringify(closeReq)).catch(()=>{});}catch(_){}
    }
  }
  private async closeSocket(ws:webSocket.WebSocket):Promise<void>{
    let waitTimer:number=-1;
    const started=Date.now();
    const closed=new Promise<void>((resolve:()=>void)=>{this.closeWait=resolve;waitTimer=setTimeout(()=>{this.closeWait=undefined;resolve();},2000);});
    try{
      ws.off('open');ws.off('message');ws.off('error');
      if(this.closeObserved){if(this.closeWait){this.closeWait();this.closeWait=undefined;}}
      else{await Promise.race([ws.close({code:1000,reason:'user session end'}).then(()=>closed),closed]);}
      await closed;
    }catch(_){}finally{if(waitTimer>=0){clearTimeout(waitTimer);}this.closeWait=undefined;ws.off('close');}
    hilog.info(0x0303,'UUS5','ws_close_observed=%{public}d elapsed_ms=%{public}d',this.closeObserved?1:0,Date.now()-started);
  }
  private async closeResources():Promise<void>{
    if(this.timer>=0){clearInterval(this.timer);this.timer=-1;}if(this.request){this.request.destroy();this.request=undefined;}
    this.stopRust();
    this.stopPolling();
    const ws=this.ws;this.ws=undefined;
    // Start transport shutdown now; a stalled WebSocket close must not delay
    // closing the live WebRTC peer (and remote disconnect detection).
    const socketClosing=ws?this.closeSocket(ws):Promise.resolve();
    let p:PeerReply={};
    try{
      p=await this.peerCommand({op:'peer_close'});
      // Flush Message 7 even when the peer closed before the first metrics sample.
      const inventory=p.inventoryDiagnostics;
      if(inventory?.inventorySummary){
        this.recordInventory(this.epoch-1,inventory,inventory.inventoryReason??'',inventory.inventoryBlocked===true);
      }
      p.inventoryDiagnostics=undefined;
      hilog.info(0x0303,'UUS5','native_close=%{public}s',JSON.stringify(p));
    }catch(_){hilog.warn(0x0303,'UUS5','peer_close_failed');}
    this.peer=false;this.peerGeneration=0;this.controlOpen=false;await socketClosing;
    await this.stopRenderer();
    hilog.info(0x0303,'UUS5','release ws=0 timer=0 http=0 peer_closed=%{public}d weak_released=%{public}d local_candidates=%{public}d remote_candidates=%{public}d answered=%{public}d',p.closed?1:0,p.weakReleased?1:0,this.localCandidates,this.remoteCandidates,this.answered?1:0);
  }
  private async stopRenderer():Promise<void>{
    if(this.multi){
      try{await this.multi.dispose();}finally{this.multi=undefined;this.primaryScreen=-1;}
    }
    if(this.videoTask){stopVideo();let deadline:number=-1;await Promise.race([this.videoTask.then(()=>{}),new Promise<void>((resolve:()=>void)=>{deadline=setTimeout(()=>{hardStopVideo();resolve();},1800);})]);if(deadline>=0){clearTimeout(deadline);}if(this.videoSettled){this.videoTask=undefined;}this.readVideo();}
  }
  private roomJoined:boolean=false;
  private unconfirmedTarget:string='';
  private unconfirmedAccount:string='';
  private pendingLeaveGeneration:number|undefined=undefined;
  get cloudCleanupUnconfirmed():boolean{
    return !!this.unconfirmedTarget&&!!this.unconfirmedAccount&&this.unconfirmedAccount===client.view.wallpaperAccountKey;
  }
  private clearUnconfirmedLeave():void{
    this.unconfirmedTarget='';this.unconfirmedAccount='';this.pendingLeaveGeneration=undefined;
  }
  private reconnectLeave:ReconnectLeave|undefined=undefined;
  private cleanupTask:Promise<void>|undefined=undefined;
  private cleanupSlot:number|undefined=undefined;
  private lastEndedDevice:string='';private lastEndedAccount:string='';private lastEndedUntil:number=0;
  get checkingEndedDevice():string{
    return Date.now()<this.lastEndedUntil&&client.view.wallpaperAccountKey===this.lastEndedAccount?this.lastEndedDevice:'';
  }
  private async leaveOwnRoom(req:Request):Promise<boolean>{
    let task:http.HttpRequest|undefined=undefined;const began=Date.now();let timer:number=-1;
    try{
      const request=http.createHttp();task=request;
      const options:http.HttpRequestOptions={method:http.RequestMethod.POST,header:req.headers,connectTimeout:2200,readTimeout:2200,expectDataType:http.HttpDataType.STRING,usingCache:false};
      if(req.body.length>0){options.extraData=req.body;}
      const result=request.request(req.url,options).then((response:http.HttpResponse):boolean=>{
        let code:number=-1;
        try{if(typeof response.result==='string'){code=(JSON.parse(response.result) as RoomLeaveResponse).code??-1;}}catch(_){}
        hilog.info(0x0303,'UUS5','room_leave_http=%{public}d api=%{public}d',response.responseCode,code);
        return response.responseCode===200&&code===0;
      }).catch((error:BusinessError):boolean=>{
        hilog.warn(0x0303,'UUS5','room_leave_transport_code=%{public}d',error.code||0);
        return false;
      });
      const acknowledged=await Promise.race([result,new Promise<boolean>((resolve:(value:boolean)=>void)=>{timer=setTimeout(()=>resolve(false),2200);})]);
      const binding=req.participantBinding==='confirmed'?1:req.participantBinding==='registered_device'?2:0;
      hilog.info(0x0303,'UUS5','room_leave_participant_binding=%{public}d',binding);
      // Never log the signed URL, credentials, controller/device IDs or response body.
      hilog.info(0x0303,'UUS5','room_leave_ack=%{public}d elapsed_ms=%{public}d',acknowledged?1:0,Date.now()-began);
      return acknowledged;
    }catch(_){hilog.warn(0x0303,'UUS5','room_leave_transport_failed');return false;}
    finally{if(timer>=0){clearTimeout(timer);}try{task?.destroy();}catch(_){}req.headers={};req.body='';req.url='';}
  }
  private async compensateBeforeJoin(account:string,target:string,generation:number,slot:number,run:number):Promise<void>{
    const task:Promise<void>=this.finishLeave(generation,true,run,slot).then(result=>{
      const pending=this.reconnectLeave;
      if(!pending||pending.task!==task||pending.account!==this.unconfirmedAccount||pending.target!==this.unconfirmedTarget||
        pending.generation!==this.pendingLeaveGeneration){return;}
      if(result==='confirmed'){this.clearUnconfirmedLeave();}
      else if(result==='stale'){this.pendingLeaveGeneration=undefined;}
    });
    this.reconnectLeave={account:account,target:target,generation:generation,task:task};
    try{await task;}finally{if(this.reconnectLeave?.task===task){this.reconnectLeave=undefined;}}
  }
  private async finishLeave(generation:number,retry:boolean,run:number,reconnectSlot?:number,assist:boolean=false):Promise<'confirmed'|'pending'|'stale'>{
    if(retry){
      const next=await this.command({op:'finish_leave',leaveGeneration:generation,retry:true},reconnectSlot);
      if(run!==this.epoch){return 'pending';}
      if(next.error==='stale_room_leave'){return 'stale';}
      if(next.leaveUnconfirmed||!next.leaveRequest||(assist&&!this.verifiedParticipant(next.leaveRequest))||!await this.leaveOwnRoom(next.leaveRequest)){return 'pending';}
    }
    // A successful POST or a verified empty list is the commit point. A
    // failed HTTP request must leave the generation available for a new route.
    // Cancellation invalidates the join, but a completed compensation still
    // belongs to the original account slot and native leave generation.
    if(run!==this.epoch&&reconnectSlot===undefined){return 'pending';}
    const ack=await this.command({op:'finish_leave',leaveGeneration:generation,retry:false,acknowledged:true},reconnectSlot);
    if(ack.error==='stale_room_leave'){return 'stale';}
    return ack.leaveConfirmed===true&&!ack.error?'confirmed':'pending';
  }
  private async refreshParticipant(account:string,slot:number|undefined=this.cleanupSlot):Promise<boolean>{
    if(!account||client.activeSlot()!==slot||client.view.wallpaperAccountKey!==account){return false;}
    // AuthClient bounds the actual network operation. A local race would leave
    // the same slow request alive and let both compensation attempts share it.
    const before=client.view.refreshes;
    try{
      const fresh=await client.refreshDevices(true,true);
      return fresh&&client.view.refreshes>before&&client.activeSlot()===slot&&client.view.wallpaperAccountKey===account;
    }catch(_){return false;}
  }
  private async refreshEndedRoom(target:string,run:number,account:string):Promise<void>{
    for(const delay of [0,750,1500,3000,4500,6000,7500,9000]){
      if(delay>0){await new Promise<void>((resolve:()=>void)=>{setTimeout(resolve,delay);});}
      if(run!==this.epoch||this.busy||this.closing||!client.view.loggedIn||client.view.wallpaperAccountKey!==account){return;}
      const before=client.view.refreshes;
      if(await client.refreshDevices(true)&&client.view.refreshes>before){
        if(run!==this.epoch||this.busy||this.closing||client.view.wallpaperAccountKey!==account){return;}
        const device=client.view.devices.find((row)=>row.key===target);
        if(!device||device.participants?.length===0){
          if(this.lastEndedDevice===target){this.lastEndedUntil=0;}
          if(device?.participants?.length===0&&this.unconfirmedTarget===target&&this.unconfirmedAccount===account){
            if(this.pendingLeaveGeneration!==undefined){
              await this.finishLeave(this.pendingLeaveGeneration,false,run);
              if(run!==this.epoch||this.busy||this.closing){return;}
            }
            this.clearUnconfirmedLeave();
          }
          return;
        }
      }
    }
  }
  cancel(reason:string='user_cancel',source:string='',ownerSlot?:number):Promise<void>{
    this.joinBusy=false;this.joinBusyDeviceKey='';
    if(!recoverableDesktopFailure(reason)){this.mobileDesktopReturn=undefined;}
    if(this.codecRetrying&&reason!=='codec_fallback'){this.codecRetryCancelled=true;}
    if(this.cleanupTask){return this.cleanupTask;}
    if(reason==='desktop_reconnect'){diag.addSession(this.epoch,'reconnect','manual_retry');}
    if(!this.busy&&!this.peer&&!this.ws&&!this.rustSig&&!this.pollingSig&&this.rustTimer<0&&!this.request&&!this.videoTask&&!this.closing&&!this.selected){return Promise.resolve();}
    // Invalidate input, selection and transport callbacks in the same turn as
    // navigation. Publish the task before calling observers that can re-enter.
    this.closing=true;
    this.closingSource=source||((reason==='user_disconnect'||reason==='user_cancel')?'user_exit':
      reason.startsWith('video/')?'video_failure':reason.startsWith('media/')?'media_error':reason);
    diag.addSession(this.epoch,'cancel',this.closingSource);
    if(reason==='codec_fallback'){diag.addSession(this.epoch,'reconnect','codec_fallback');}
    this.clearSurfaceRecovery();
    this.clearSurfaceDeadline();this.detachedGeneration=0;this.waitingSurfaceFrame=false;
    if(this.probeUrl){
      this.probeUntil=Date.now()+120000;
      this.checkProbeOwner();
      if(this.probeUrl){setTimeout(()=>this.checkProbeOwner(),120000);}
    }
    this.cancelSettingsNow();
    if(this.peer&&!this.dataOnly&&this.peerGeneration&&!this.revokeClipboardNow()){
      hilog.warn(0x0303,'UUS5','clipboard_revoke_retry_at_release');
    }
    this.pollingClient?.beginClose();
    this.signalSnapshot=undefined;
    this.epoch++;this.selectionSequence++;this.inputGeneration++;
    this.discardTabletMove();this.pendingPointer=undefined;
    const target=this.selected==='assistance'?(this.assistanceTarget||'assistance'):this.selected;
    this.assistanceTarget='';
    const account=this.pcSlot>=0?this.pcAccount:client.view.wallpaperAccountKey||'';
    this.cleanupSlot=this.pcSlot>=0?this.pcSlot:(ownerSlot??client.activeSlot());
    this.pcSlot=-1;this.pcAccount='';this.pcTarget='';this.decoderGeneration=0;
    const task=Promise.resolve().then(()=>this.performCancel(reason,target,account));
    this.cleanupTask=task;
    const complete=()=>{
      if(this.cleanupTask!==task){return;}
      this.cleanupTask=undefined;this.cleanupSlot=undefined;this.closing=false;
      if((reason==='user_cancel'||reason==='user_disconnect')&&target&&target===this.checkingEndedDevice&&account===this.lastEndedAccount){
        this.refreshEndedRoom(target,this.epoch,account).catch(()=>{});
      }
      this.show(this.text);
    };
    task.then(complete,complete);
    // These native calls only signal the workers. Graceful stop would drain
    // queued frames into a surface which can disappear as soon as back() runs.
    this.multi?.seal();
    if(this.videoTask&&!this.videoSettled){try{hardStopVideo();}catch(_){stopVideo();}}
    try{center.updateConnection();}catch(_){diag.addSession(this.epoch,'stats_skipped','rtp_stats');}
    this.notifyState();
    return task;
  }
  // verified_leave_only：协助退房只使用协助响应核实过的唯一参与者路由，禁止整机 clear。
  private verifiedParticipant(request:Request):boolean{
    return request.participantBinding==='confirmed'||request.participantBinding==='registered_device';
  }
  private async performCancel(reason:string,target:string,account:string):Promise<void>{
    // Keep closing locked through the bounded POST and its ACK. A new
    // join can reuse the same participant ID even after local navigation.
    if(this.reconnectLeave){try{await this.reconnectLeave.task;}catch(_){/* Retry on a fresh binding. */}}
    if(reason==='codec_fallback'){
      this.markTiming('fallback');
      this.lastIceTick=0;this.maxTickGap=0;this.maxQueueWait=0;this.maxPeerPoll=0;
      this.timingSeen.clear();
    }else{this.markTiming('cancel');}
    this.clearSignalCredentials();
    this.clearPollingCredentials();
    if(this.rustTimer>=0){clearInterval(this.rustTimer);this.rustTimer=-1;}
    const userEnded=reason==='user_cancel'||reason==='user_disconnect';
    const reconnecting=reason==='desktop_reconnect';
    let joined=this.roomJoined||this.peer;
    let assist=target==='assistance'||target.startsWith('assistance:');
    let signalOnlyExit=false;
    let cloudUnconfirmed=joined;
    let deferredGeneration:number|undefined=undefined;
    if(this.multi&&!userEnded&&!reconnecting){this.legacyRetryAvailable=true;}
    this.clearAssistance();
    const portMapping=!!this.portMappingOptions;
    const stopMappings=portMapping||(this.macTarget&&this.mappingRules.size>0);
    let mappingStopped=!stopMappings;
    if(!portMapping){try{micNative.stop();}catch(_){}}
    this.lastConnectionSummary=`stage=${this.connectionPhase} peer=${this.peer} answer=${this.answered} control=${this.controlOpen} localCandidates=${this.localCandidates} remoteCandidates=${this.remoteCandidates}`;
    try{
      if(!portMapping){try{audioStop();}catch(_){}}
      this.privacySwitchUntil=0;this.privacySwitchInventory=[];
      this.watch=false;this.inputPaused=false;this.displayBlocked=false;this.readOnlyInventory=false;this.readOnlyFrameVisible=false;this.revokedReadOnlyEpoch=-1;this.signalingCandidates=0;this.signalingCandidateIndex=0;this.candidateSwitching=false;this.controlAckReceived=false;this.pollingTriedCandidates.clear();this.clearPollingCredentials();this.displayEpoch=0;this.displayText='';this.metricsAt=0;this.pendingViewerFps=0;center.reset();
      this.resetInputObservers();this.inputQueueMs=undefined;this.coalescedPointer=0;this.lastInputSendMs=0;this.lastInputSendAt=0;this.lastLinkRttMs=0;this.lastLinkRttAt=0;this.selected='';
      if(this.peer&&!portMapping){try{const released=await this.peerCommand({op:'peer_release_all',revokeClipboard:true});hilog.info(0x0303,'UUS5','input_release_before_signal=%{public}s',JSON.stringify(released));}catch(_){}}
      // Disconnect ends the session. Only an explicit user action changes the privacy preference.
      if(this.peer&&!portMapping){try{const ended=await this.peerCommand({op:'peer_end_media'});hilog.info(0x0303,'UUS5','media_end=%{public}s',JSON.stringify(ended));}catch(_){}}
      try{
        if(stopMappings){
          // Do not let a slow participant refresh prolong local forwarding.
          // Stop only the mappings here. Signaling stays alive for room clear.
          try{
            const stopped=await this.peerCommand({op:'port_mapping_stop'});
            mappingStopped=stopped.stopped===true&&stopped.remaining===0&&!stopped.error;
          }catch(_){}
          if(!mappingStopped){hilog.warn(0x0303,'UUS5','mapping_stop_retry_at_cancel');}
        }
        if(!assist&&mappingStopped&&joined&&/^[a-f0-9]{64}$/.test(target)){await this.refreshParticipant(account);}
        const ended=await this.command({op:'session_cancel',allowLeaveRetry:true});
        mappingStopped=mappingStopped||ended.mappingStopped===true;
        // The native join response may have completed while its UI callback was being cancelled.
        joined=joined||ended.roomJoined===true;
        cloudUnconfirmed=joined;
        const unobserved=ended.leaveRequest?.participantBinding==='unobserved';
        assist=assist||ended.assistanceLeave===true;
        // 协助路由必须已核实唯一参与者，绝不先用安装 ID 或未观察路由发第一次清房请求。
        const canSendFirst=!!ended.leaveRequest&&(!assist||this.verifiedParticipant(ended.leaveRequest));
        signalOnlyExit=assist&&!canSendFirst&&!ended.error&&!ended.leaveUnconfirmed;
        let acknowledged=canSendFirst&&ended.leaveRequest?await this.leaveOwnRoom(ended.leaveRequest):false;
        if(ended.leaveGeneration!==undefined){
          deferredGeneration=ended.leaveGeneration;
          const retry=!acknowledged||unobserved;
          if(assist&&!canSendFirst){
            // 协助路由缺失或未核实时绝不按安装 ID 盲清，也不把协助设备刷新进自有列表路由。
            acknowledged=false;
          }else if(!retry||assist||(mappingStopped&&await this.refreshParticipant(account))){
            // Legacy owned rooms may clear the installation ID. Require an
            // explicit empty list before trusting that otherwise unverified ACK.
            const verifiedEmpty=!assist&&unobserved&&acknowledged&&client.view.devices.find((row)=>row.key===target)?.participants?.length===0;
            const result=await this.finishLeave(ended.leaveGeneration,retry&&!verifiedEmpty,this.epoch,undefined,assist);
            if(result!=='pending'){deferredGeneration=undefined;}
            acknowledged=result==='confirmed';
          }else{acknowledged=false;}
        }
        cloudUnconfirmed=joined&&!acknowledged;
        if(acknowledged&&!this.closeObserved&&(this.ws!==undefined||this.rustSig||this.pollingSig)){
          // The owned-room clear is the single authoritative exit. Allow its
          // notification to reach the receiver before closing local transports.
          await new Promise<void>((resolve:()=>void)=>{setTimeout(resolve,300);});
        }
        if(!acknowledged&&this.pollingSig){
          const texts:string[]=[];
          for(const action of ended.actions||[]){
            if(action.kind==='text'){texts.push(action.text||'');}
          }
          if(!this.pollingClient||!await this.pollingClient.sendFinalTexts(texts)){signalOnlyExit=false;}
        }else if(!acknowledged&&!this.closeObserved&&(this.ws!==undefined||this.rustSig)){
          for(const action of ended.actions||[]){
            if(action.kind!=='text'){continue;}
            let sendTimer:number=-1;
            try{
              const sending:Promise<boolean>=this.rustSig?this.sendRust('text',action.text||''):(this.ws?this.ws.send(action.text||''):Promise.resolve(false));
              const sent=await Promise.race([sending,new Promise<boolean>((resolve:(ok:boolean)=>void)=>{
                sendTimer=setTimeout(()=>resolve(false),300);
              })]);
              if(!sent){signalOnlyExit=false;}
            }catch(_){signalOnlyExit=false;}finally{if(sendTimer>=0){clearTimeout(sendTimer);}}
          }
        }
      }catch(_){signalOnlyExit=false;hilog.warn(0x0303,'UUP0','session_cancel_bridge_failed');}
      try{await this.closeResources();}catch(_){hardStopVideo();hilog.warn(0x0303,'UUP0','cleanup_bridge_failed');}
    }finally{
      this.stopRust();
      this.stopPolling();this.clearPollingCredentials();
      this.macPublisher4=false;
      this.roomJoined=false;this.busy=false;this.controlOpen=false;this.touchSupport=0;this.controlEcho=false;this.fileChannelOpen=false;this.firstFrame=false;this.macTools=false;this.cursorTargetOs='';this.cursorCaptureFlag=false;this.directLockIntent=false;this.resetCursorShape();
      const normal=userEnded||reconnecting||reason==='codec_fallback';
      if(!normal){this.lastFailure=reason;if(!portMapping){hilog.error(0x0303,'UUP0','session_failure=%{public}s connection=%{public}s diagnostics=%{public}s',reason,this.lastConnectionSummary,this.diagnostic);}}
      let cleanupOk=false;
      if(!portMapping){try{cleanupOk=this.videoSettled&&(JSON.parse(videoStatus()) as VideoState).reusable!==false;}catch(_){}}
      this.endedHiddenRoom=this.primaryClosedWithSibling;this.primaryClosedWithSibling=false;
      this.answered=false;this.answerAt=0;this.controlOpenedAt=0;this.legacyEverFrame=false;this.localCandidates=0;this.remoteCandidates=0;this.lastPeer='';this.filesOnly=false;this.catalogOnly=false;this.lockOnly=false;this.terminalOnly=false;this.portMappingOptions=undefined;
      this.mappingReady=false;
      this.mappingRules.forEach((rule:PortMappingOptions)=>{
        const status=this.mappingStates.get(rule.ruleId);
        this.publishMapping({ruleId:rule.ruleId,state:normal?'idle':'error',activeConnections:0,lastError:normal?'':reason.startsWith('signal_ack_')?remoteFailureMessage(reason):reason,bytesSent:status?.bytesSent,bytesReceived:status?.bytesReceived});
      });
      this.mappingRules.clear();this.mappingStates.clear();
      // Notify page observers only after the terminal room state is visible.
      if(!assist&&!portMapping&&account&&/^[a-f0-9]{64}$/.test(target)&&userEnded){
        this.lastEndedDevice=target;this.lastEndedAccount=account;this.lastEndedUntil=Date.now()+35000;
      }
      // No unique assistance participant is a normal signal-only exit. Never overwrite
      // an owned room's compensation or ask the user to refresh an unrelated device list.
      if(assist){
        if(joined){
          this.lastAssistLeaveTarget=cloudUnconfirmed?target:'';
          this.lastAssistLeaveAccount=cloudUnconfirmed?account:'';
        }
        this.assistLeaveFailure=cloudUnconfirmed&&!signalOnlyExit?'协助退房未确认，请稍后重试':'';
      }else if(cloudUnconfirmed){
        this.unconfirmedTarget=target;this.unconfirmedAccount=account;this.pendingLeaveGeneration=deferredGeneration;
      }else if(joined&&target===this.unconfirmedTarget&&account===this.unconfirmedAccount){this.clearUnconfirmedLeave();}
      const friendlyFailure=reason==='Mac 正在被其他设备控制，请结束原会话后重试，或在设备详情确认接管'||reason.startsWith('Mac 接管未完成（2002）')||reason.startsWith('Mac 接管被拒绝或未完成（');
      this.text=portMapping?(normal?'已停止端口映射':'端口映射已结束'):normal?(cleanupOk?(cloudUnconfirmed?'已断开':'已断开，资源已释放'):'已断开，视频清理未完成，请重启应用后重试'):friendlyFailure?reason:remoteFailureMessage(reason);
      if(assist&&this.assistLeaveFailure){this.text+='，'+this.assistLeaveFailure;}
      if(!assist&&cloudUnconfirmed){this.text+='，云端清理未确认，请刷新设备列表后重试';}
    }
  }
}
export const session:SessionClient=new SessionClient();
