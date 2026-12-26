import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { audioConfigure, audioStatus, audioStop } from 'libs3c.so';
import { RemoteFiles, FilesCommand } from './RemoteFiles';
import { DisplayState, displayStatus, displayErrorText, DisplayModeRequestPayload, validateDisplayModeRequest, superScreenErrorText, superScreenStatus } from './DisplayModel';
export interface ClipboardEvent {action:string;text?:string;version?:number;persistent?:boolean;force?:boolean;richOffer?:boolean;}
interface DisplayModeEvent {action:string;screenId:number;resolutionType?:number;width?:number;height?:number;dpiScale?:number;}
interface DisplayModeReply {seq?:number;sent?:boolean;sentMessages?:number;totalMessages?:number;screenId?:number;remoteAck?:boolean|null;error?:string;errorCodes?:number[];}
interface SuperScreenEvent {action:string;enter:boolean;confirmed:boolean;dpiScale?:number;}
interface SuperScreenReply extends DisplayState {sent?:boolean;seq?:number;}
export function normalizeClipboardText(text:string):string {return text.replace(/\r\n/g,'\n');}
export interface ClipboardPushResult {ok:boolean;message:string;}
interface AudioConfig {enabled:boolean;muted:boolean;volume:number;paused:boolean;background:boolean;}
export interface AdvancedCommand {op:string;event?:Object;}
interface ScreenSelection {action:string;id:number;confirmed:boolean;}
interface ClipReply {error?:string;listening?:boolean;persistent?:boolean;incomingAvailable?:boolean;incomingBytes?:number;incomingVersion?:number;version?:number;text?:string;sent?:boolean;sentMessages?:number;totalMessages?:number;remoteAck?:boolean|null;deduplicated?:boolean;remoteRevision?:number;}
interface AudioReply {lastError?:number;decodedPackets?:number;plcPackets?:number;queuedPackets?:number;rendererAllocated?:boolean;accepting?:boolean;error?:string;enabled?:boolean;volume?:number;muted?:boolean;state?:string;rendererState?:number;actualAudibility?:boolean|null;}
export class AdvancedView {controls:DisplayState|undefined=undefined;screenText:string='等待电脑报告显示器信息';screenBusy:boolean=false;displayModeText:string='';superScreenText:string='';clipText:string='手动同步：未读取系统剪贴板';clipDraftBytes:number=0;clipHasDraft:boolean=false;autoClipboard:boolean=false;audioText:string='本地音频未启用';audioEnabled:boolean=false;audioMuted:boolean=false;volume:number=0.8;}
export function displayModeErrorText(code:string):string {
 if(code==='invalid_screen_id'){return '请选择一块明确的显示器后再修改显示设置。';}
 if(code==='invalid_resolution_type'||code==='invalid_resolution_width'||code==='invalid_resolution_height'){return '分辨率参数无效，请重新选择。';}
 if(code==='invalid_dpi_scale'){return '缩放档位无效，请重新选择。';}
 if(code==='empty_display_mode_request'){return '未选择任何显示设置修改项。';}
 if(code==='text_channel_not_open'){return '画面设置通道尚未就绪，请稍后重试。';}
 if(code==='screen_not_in_inventory'){return '该显示器已不可用，请重新选择。';}
 if(code==='display_send_incomplete'){return '显示设置未完成发送，请重试。';}
 return '显示设置未完成：'+code;
}
export class AdvancedClient {
 view:AdvancedView=new AdvancedView();files:RemoteFiles;private notify:((v:AdvancedView)=>void)|undefined=undefined;private send:(c:AdvancedCommand)=>Promise<string>;private foreground:boolean=true;private run:number=0;private draft:string|undefined=undefined;private appliedVersion:number=0;
 private lastRemoteText:string='';
 private lastSyncedText:string='';
 private observedLocalText:string='';
 private localClipboardAt:number=0;
 private remoteClipboardAt:number=0;
 private remoteRevision:number=0;
 private autoAppliedAt:number=0;
 private autoClipboardEnabled:boolean=false;private autoTimer:number=-1;private autoBusy:boolean=false;private autoLastLocal:string|undefined=undefined;private autoLastRead:number=0;private autoReadWarned:boolean=false;
 constructor(send:(c:AdvancedCommand)=>Promise<string>){this.send=send;this.files=new RemoteFiles((c:FilesCommand)=>{const command:AdvancedCommand={op:c.op,event:c.event};return send(command);});}
 observe(fn:((v:AdvancedView)=>void)|undefined):void{this.notify=fn;this.show();}
  private show():void {if(this.notify){const v=new AdvancedView();v.controls=this.view.controls;v.screenText=this.view.screenText;v.screenBusy=this.view.screenBusy;v.displayModeText=this.view.displayModeText;v.superScreenText=this.view.superScreenText;v.clipText=this.view.clipText;v.clipDraftBytes=this.view.clipDraftBytes;v.clipHasDraft=this.view.clipHasDraft;v.autoClipboard=this.autoClipboardEnabled;v.audioText=this.view.audioText;v.audioEnabled=this.view.audioEnabled;v.audioMuted=this.view.audioMuted;v.volume=this.view.volume;this.notify(v);}}
 async switchScreen(id:number):Promise<DisplayState|undefined>{
  if(this.view.screenBusy||!this.foreground){return undefined;}
  const run=this.run;
  this.view.screenBusy=true;
  this.view.screenText='正在发送切屏请求';
  this.show();
  try{
   const event:ScreenSelection={action:'switch_screen',id:id,confirmed:true};
   const command:AdvancedCommand={op:'peer_advanced',event:event};
   const result=JSON.parse(await this.send(command)) as DisplayState;
   if(run!==this.run){return undefined;}
   if(result.error){this.view.screenText=displayErrorText(result.error);return undefined;}
   this.view.controls=result;
   this.view.screenText=displayStatus(result);
   return result;
  }catch(_){
   if(run===this.run){this.view.screenText='切屏接口暂不可用，请重试。';}
   return undefined;
  }finally{
   if(run===this.run){this.view.screenBusy=false;this.show();}
  }
 }
  // Physical resolution / DPI change. Never restarts the decoder and never locks input.
  async setDisplayMode(request:DisplayModeRequestPayload):Promise<boolean>{
   const invalid=validateDisplayModeRequest(request);
   if(invalid){this.view.displayModeText=displayModeErrorText(invalid);this.show();return false;}
   if(!this.foreground){this.view.displayModeText='会话不在前台，未发送显示设置。';this.show();return false;}
   const run=this.run;
   try{
    const event:DisplayModeEvent={action:'set_display_mode',screenId:request.screenId};
    if(typeof request.resolutionType==='number'){event.resolutionType=request.resolutionType;}
    if(typeof request.width==='number'){event.width=request.width;}
    if(typeof request.height==='number'){event.height=request.height;}
    if(typeof request.dpiScale==='number'){event.dpiScale=request.dpiScale;}
    const command:AdvancedCommand={op:'peer_advanced',event:event};
    const reply=JSON.parse(await this.send(command)) as DisplayModeReply;
    if(run!==this.run){return false;}
    if(reply.error){this.view.displayModeText=displayModeErrorText(reply.error);this.show();return false;}
    if(reply.errorCodes&&reply.errorCodes.length>0){this.view.displayModeText='电脑拒绝了显示设置（错误码 '+reply.errorCodes.join(',')+'）。';this.show();return false;}
    this.view.displayModeText=reply.sent?'已发送显示设置，正在等待电脑刷新确认…':'显示设置未完成发送，请重试。';
    this.show();
    return reply.sent===true;
   }catch(_){if(run===this.run){this.view.displayModeText='显示设置接口暂不可用，请重试。';this.show();}return false;}
  }
  // Official EnterSuperScreen(26) / QuitSuperScreen(14). The host inventory
  // decides whether a super screen exists; a sent request is not success.
  async setSuperScreen(enter:boolean, dpiScale?:number):Promise<DisplayState|undefined>{
   if(!this.foreground){this.view.superScreenText='会话不在前台，未发送超级屏请求。';this.show();return undefined;}
   const run=this.run;
   this.view.superScreenText=enter?'正在发送进入超级屏请求…':'正在发送退出超级屏请求…';
   this.show();
   try{
    const event:SuperScreenEvent={action:'super_screen',enter:enter,confirmed:true};
    if(enter&&typeof dpiScale==='number'&&Number.isFinite(dpiScale)&&dpiScale>=1&&dpiScale<=10000){event.dpiScale=dpiScale;}
    const result=JSON.parse(await this.send({op:'peer_advanced',event:event})) as SuperScreenReply;
    if(run!==this.run){return undefined;}
    if(result.error){this.view.superScreenText=superScreenErrorText(result.error);this.show();return undefined;}
    this.view.controls=result;
    this.view.superScreenText=result.sent===false?'超级屏请求未完成发送，请重试。':(enter?'进入请求已发送，等待电脑确认…':'退出请求已发送，等待电脑确认…');
    this.show();
    return result;
   }catch(_){
    if(run===this.run){this.view.superScreenText='超级屏接口暂不可用，请重试。';this.show();}
    return undefined;
   }
  }
  private async call(event:ClipboardEvent,op:string='peer_clipboard'):Promise<string>{if(!this.foreground){throw Error('foreground_required');}return this.send({op:op,event:event});}
 // Called only by the system-authorized PasteButton SUCCESS callback.
 async captureLocalClipboard():Promise<void>{const run=this.run;try{const data=await pasteboard.getSystemPasteboard().getData();if(run!==this.run||!this.foreground){return;}if(!data.hasType(pasteboard.MIMETYPE_TEXT_PLAIN)){throw Error('text_required');}const text=data.getPrimaryText();const bytes=new util.TextEncoder().encodeInto(text).length;if(bytes>30*1024||text.includes('\u0000')){throw Error('text_over_limit');}this.draft=text;this.view.clipDraftBytes=bytes;this.view.clipHasDraft=true;this.view.clipText=`已在本地读取${bytes}字节；确认后才发送到Windows。`;}
  catch(_){this.draft=undefined;this.view.clipHasDraft=false;this.view.clipText='未读取：系统未授权、剪贴板不是纯文本或超过30KiB。';}this.show();}
 async sendLocalClipboard():Promise<void>{if(this.draft===undefined){return;}const run=this.run;const text=this.draft;this.draft=undefined;this.view.clipHasDraft=false;try{const r=JSON.parse(await this.call({action:'send',text:text,force:true})) as ClipReply;if(run!==this.run){return;}if(!r.error){this.markClipboardSynced(text);}this.view.clipText=r.deduplicated?'已忽略重复或来自远端的相同文字':r.sent?`鸿蒙→Windows：已发送${r.sentMessages}/${r.totalMessages}，远端应用尚未确认`:'未完成发送：'+(r.error||'未知');}catch(_){this.view.clipText='剪贴板发送未完成；会话不可用';}this.show();}
 // One-step push for the system PasteButton SUCCESS callback; never logs clipboard content.
 async pushLocalClipboardNow(richOffer:boolean=false):Promise<ClipboardPushResult>{
  const run=this.run;
  try{
   const data=await pasteboard.getSystemPasteboard().getData();
   if(run!==this.run||!this.foreground){return {ok:false,message:'会话已变化，未发送剪贴板'};}
   const text=data.hasType(pasteboard.MIMETYPE_TEXT_PLAIN)?data.getPrimaryText():'';
   const bytes=new util.TextEncoder().encodeInto(text).length;
   if(text.length===0||bytes>30*1024||text.includes('\u0000')){this.view.clipText='剪贴板无纯文本或超过 30KiB';this.show();return {ok:false,message:this.view.clipText};}
   const event:ClipboardEvent={action:'send',text:text,force:true,richOffer:richOffer};
   const r=JSON.parse(await this.call(event)) as ClipReply;
   if(run!==this.run){return {ok:false,message:'会话已变化，未发送剪贴板'};}
   if(!r.error){this.markClipboardSynced(text);}
   this.view.clipText=r.error?'未完成发送：'+(r.error||'未知'):r.deduplicated?'本机剪贴板与远端一致':'已发送剪贴板文本到 Windows';
   this.show();
   return {ok:!r.error,message:this.view.clipText};
  }catch(_){this.view.clipText='剪贴板无纯文本或超过 30KiB';}
  this.show();return {ok:false,message:this.view.clipText};
 }
  async listenClipboard():Promise<void>{try{const r=JSON.parse(await this.call({action:'listen'})) as ClipReply;this.view.clipText=r.error?'接收未开启：'+r.error:'已开启60秒接收窗口；请在Windows复制文字，再点“获取远端文本”。不会自动写系统剪贴板。';}catch(_){this.view.clipText='接收未开启：会话不可用';}this.show();}
  get lastAppliedRemoteText():string {return this.lastRemoteText;}
  get lastSyncedClipboardText():string {return this.lastSyncedText;}
  private noteLocalClipboardText(text:string):boolean {const normalized=normalizeClipboardText(text);if(normalized===this.observedLocalText){return false;}this.observedLocalText=normalized;this.localClipboardAt=Date.now();return true;}
  pastePrefersRemote(content:string):boolean {const changed=this.noteLocalClipboardText(content);return !changed&&this.remoteClipboardAt>this.localClipboardAt;}
  private markClipboardSynced(text:string):void {const normalized=normalizeClipboardText(text);this.lastSyncedText=normalized;this.observedLocalText=normalized;const now=Date.now();this.localClipboardAt=now;this.remoteClipboardAt=now;}
  private observeRemoteRevision(revision:number|undefined):void {if(revision===undefined||revision===this.remoteRevision){return;}this.remoteRevision=revision;this.remoteClipboardAt=Date.now();}
  // Fed by the system onPaste callback: the text is already authorized, so no
  // pasteboard read and no ACL is needed. Clipboard content is never logged.
  async pushClipboardText(text:string,richOffer:boolean=false):Promise<ClipboardPushResult>{
   const run=this.run;
   const bytes=new util.TextEncoder().encodeInto(text).length;
   if(text.length===0||bytes>30*1024||text.includes('\u0000')){return {ok:false,message:'剪贴板无纯文本或超过 30KiB'};}
   try{
    const event:ClipboardEvent={action:'send',text:text,force:true,richOffer:richOffer};
    const r=JSON.parse(await this.call(event)) as ClipReply;
    if(run!==this.run){return {ok:false,message:'会话已变化，未发送剪贴板'};}
    if(!r.error){this.markClipboardSynced(text);}
    this.view.clipText=r.error?'未完成发送：'+(r.error||'未知'):'已发送剪贴板文本到 Windows';
    this.show();
    return {ok:!r.error,message:this.view.clipText};
   }catch(_){}
   this.view.clipText='剪贴板发送未完成；会话不可用';this.show();return {ok:false,message:this.view.clipText};
  }
 async applyRemoteClipboard():Promise<void>{const run=this.run;try{const r=JSON.parse(await this.call({action:'peek'})) as ClipReply;if(run!==this.run||!this.foreground){return;}if(r.error||r.text===undefined||r.version===undefined){this.view.clipText='尚无远端文本；先开启接收窗口并在Windows复制。';this.show();return;}if(this.appliedVersion===r.version){this.view.clipText='已忽略重复版本';this.show();return;}if(r.text.length===0){const ack=JSON.parse(await this.call({action:'applied',version:r.version})) as ClipReply;if(ack.error){throw Error('stale_clipboard');}this.appliedVersion=r.version;this.lastRemoteText='';this.remoteClipboardAt=Date.now();this.view.clipText='远端剪贴板不是文本，已保留本机剪贴板。';this.show();return;}const bytes=new util.TextEncoder().encodeInto(r.text).length;if(bytes>30*1024||r.text.includes('\u0000')){throw Error('text_limit');}await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN,r.text));if(run!==this.run||!this.foreground){return;}const ack=JSON.parse(await this.call({action:'applied',version:r.version})) as ClipReply;if(ack.error){throw Error('stale_clipboard');}this.appliedVersion=r.version;this.lastRemoteText=r.text;this.markClipboardSynced(r.text);this.view.clipText=`Windows→鸿蒙：已收到并写入本机系统剪贴板${bytes}字节；内容不记录。`;}
  catch(_){this.view.clipText='远端文本未应用：无授权、过期版本或会话变化。';}this.show();}
  async disableClipboard():Promise<void>{this.draft=undefined;this.lastRemoteText='';this.lastSyncedText='';this.view.clipHasDraft=false;try{await this.call({action:'disable'});}catch(_){}this.view.clipText='手动同步已关闭，缓存已清除';this.show();}
 setAutoClipboard(enabled:boolean):void{if(this.autoClipboardEnabled===enabled){if(enabled&&this.autoTimer<0){this.startAutoTimer();}return;}this.autoClipboardEnabled=enabled;if(enabled){this.autoReadWarned=false;this.view.clipText='自动文本剪贴板同步已开启';this.startAutoTimer();this.startAutoListen();}else{this.stopAutoTimer();this.autoLastLocal=undefined;this.view.clipText='自动文本剪贴板同步已关闭';}this.show();}
 toggleAutoClipboard():void{this.setAutoClipboard(!this.autoClipboardEnabled);}
 private startAutoTimer():void{if(this.autoTimer>=0){return;}this.autoTimer=setInterval(()=>{this.autoTick();},1000);}
 private stopAutoTimer():void{if(this.autoTimer>=0){clearInterval(this.autoTimer);this.autoTimer=-1;}}
 private async startAutoListen():Promise<void>{if(!this.autoClipboardEnabled||!this.foreground){return;}try{const r=JSON.parse(await this.call({action:'listen',persistent:true})) as ClipReply;if(r.error&&this.autoClipboardEnabled){this.view.clipText='自动同步尚未建立：'+(r.error||'未知');this.show();}}catch(_){}}
 private async autoApplyRemote():Promise<void>{const run=this.run;const r=JSON.parse(await this.call({action:'peek'})) as ClipReply;if(run!==this.run||!this.foreground||!this.autoClipboardEnabled){return;}if(r.error||r.text===undefined||r.version===undefined){return;}if(this.appliedVersion===r.version){return;}if(r.text.length===0){const ack=JSON.parse(await this.call({action:'applied',version:r.version})) as ClipReply;if(run!==this.run||!this.foreground||ack.error){return;}this.appliedVersion=r.version;this.lastRemoteText='';this.remoteClipboardAt=Date.now();return;}const bytes=new util.TextEncoder().encodeInto(r.text).length;if(bytes>30*1024||r.text.includes('\u0000')){return;}try{await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN,r.text));}catch(_){return;}if(run!==this.run||!this.foreground){return;}const ack=JSON.parse(await this.call({action:'applied',version:r.version})) as ClipReply;if(ack.error){return;}this.appliedVersion=r.version;this.lastRemoteText=r.text;this.autoAppliedAt=Date.now();this.autoLastLocal=normalizeClipboardText(r.text);this.markClipboardSynced(r.text);this.view.clipText=`Windows→鸿蒙：已自动同步${bytes}字节；内容不记录。`;this.show();}
 private async autoPushLocal():Promise<void>{const run=this.run;let text='';try{const data=await pasteboard.getSystemPasteboard().getData();if(run!==this.run||!this.foreground||!this.autoClipboardEnabled){return;}if(!data.hasType(pasteboard.MIMETYPE_TEXT_PLAIN)){return;}text=data.getPrimaryText();}catch(error){if(!this.autoReadWarned){this.autoReadWarned=true;const err=error as BusinessError;hilog.warn(0x0303,'UUS5','clipboard_auto_read_failed code=%{public}d',err&&typeof err.code==='number'?err.code:0);}return;}const normalized=normalizeClipboardText(text);const changed=this.noteLocalClipboardText(text);if(!text||normalized===this.autoLastLocal){return;}const bytes=new util.TextEncoder().encodeInto(text).length;if(bytes>30*1024||text.includes('\u0000')){return;}if(normalized===this.lastSyncedText){this.autoLastLocal=normalized;return;}if(this.autoAppliedAt>0&&Date.now()-this.autoAppliedAt<1500&&normalized===normalizeClipboardText(this.lastRemoteText)){this.autoLastLocal=normalized;return;}if(!changed&&this.remoteClipboardAt>this.localClipboardAt){this.autoLastLocal=normalized;return;}this.autoLastLocal=normalized;try{const r=JSON.parse(await this.call({action:'send',text:text})) as ClipReply;if(r.error){this.autoLastLocal=undefined;return;}this.markClipboardSynced(text);this.view.clipText=r.deduplicated?'本机剪贴板与远端一致，已自动去重':`鸿蒙→Windows：已自动发送${bytes}字节；内容不记录。`;this.show();}catch(_){this.autoLastLocal=undefined;}}
 private async autoTick():Promise<void>{if(!this.autoClipboardEnabled||!this.foreground||this.autoBusy){return;}this.autoBusy=true;const run=this.run;try{const status=JSON.parse(await this.call({action:'status'})) as ClipReply;if(run!==this.run||!this.autoClipboardEnabled){return;}this.observeRemoteRevision(status.remoteRevision);if(!status.listening){await this.startAutoListen();}if(status.incomingAvailable){await this.autoApplyRemote();}if(Date.now()-this.autoLastRead>=1500){this.autoLastRead=Date.now();await this.autoPushLocal();}}catch(_){}finally{if(run===this.run){this.autoBusy=false;}}}
 private audioSummary(raw:string):string {const r=JSON.parse(raw) as AudioReply;if(r.error||r.lastError||r.state==='error'){return '本地音频出错'+(r.error?'：'+r.error:r.lastError?'（'+r.lastError+'）':'');}if(r.state==='focus_paused'){return '本地播放已暂停';}if(r.state==='focus_stopped'){return '本地播放已停止';}if(r.enabled===false){return '本地音频未启用';}if(r.muted){return '本地音频已静音';}if(r.state==='starting'){return '正在启动本地播放';}if(r.state==='running'){return (r.decodedPackets||0)>0?'本地播放器运行中':'等待远端声音';}return '等待本地音频状态';}
 configureAudio(enabled:boolean,muted:boolean,volume:number):void{this.view.audioEnabled=enabled;this.view.audioMuted=muted;this.view.volume=volume;try{const config:AudioConfig={enabled:enabled,muted:muted,volume:volume,paused:false,background:!this.foreground};this.view.audioText=this.audioSummary(audioConfigure(JSON.stringify(config)));}catch(_){this.view.audioText='本地音频接口不可用';}this.show();}
 async refresh():Promise<void>{const run=this.run;if(!this.foreground){return;}try{const r=JSON.parse(await this.call({action:'status'},'peer_advanced')) as DisplayState;if(run!==this.run){return;}if(!r.error){this.view.controls=r;if(!this.view.screenBusy){this.view.screenText=displayStatus(r);}this.view.superScreenText=superScreenStatus(r);}const clip=JSON.parse(await this.call({action:'status'})) as ClipReply;this.observeRemoteRevision(clip.remoteRevision);if(clip.incomingAvailable){this.view.clipText=`已接收远端文本${clip.incomingBytes||0}字节；等待你写入本机剪贴板。`;}}catch(_){}try{this.view.audioText=this.audioSummary(audioStatus());}catch(_){}this.show();}
 setForeground(value:boolean):void{this.foreground=value;this.files.setForeground(value);if(!value){this.run++;this.view.screenBusy=false;this.draft=undefined;this.view.clipHasDraft=false;this.stopAutoTimer();this.files.disconnect();try{audioStop();}catch(_){}this.view.audioEnabled=false;this.view.audioText='后台已释放本地音频';this.show();}else if(this.autoClipboardEnabled){this.startAutoTimer();this.startAutoListen();}}
  disconnect(stopAudio:boolean=true):void{this.run++;this.draft=undefined;this.appliedVersion=0;this.lastRemoteText='';this.lastSyncedText='';this.observedLocalText='';this.localClipboardAt=0;this.remoteClipboardAt=0;this.remoteRevision=0;this.autoAppliedAt=0;this.autoLastLocal=undefined;this.autoBusy=false;this.autoReadWarned=false;this.files.disconnect();if(stopAudio){try{audioStop();}catch(_){}}this.view=new AdvancedView();this.show();}
 dispose(stopAudio:boolean=true):void{this.disconnect(stopAudio);this.stopAutoTimer();this.files.dispose();this.notify=undefined;}
}
