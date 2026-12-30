import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { audioConfigure, audioStatus, audioStop } from 'libs3c.so';
import { MacFileBatch, pastedFiles, macFileMessage } from './MacDesktopFiles';
import { RemoteFiles, FilesCommand } from './RemoteFiles';
import { DisplayState, displayStatus, displayErrorText, DisplayModeRequestPayload, validateDisplayModeRequest, superScreenErrorText, superScreenStatus, virtualDisplayErrorText, virtualDisplayStatus } from './DisplayModel';
export const CLIPBOARD_LEGACY_MAX_BYTES:number=30*1024;
export const CLIPBOARD_MAX_BYTES:number=1024*1024;
const REMOTE_CLIPBOARD_TAG:string='UUHarmony.remoteClipboard';
export interface ClipboardEvent {action:string;imageSync?:boolean;expectedRemoteRevision?:number;text?:string;version?:number;persistent?:boolean;force?:boolean;richOffer?:boolean;}
interface DisplayModeEvent {action:string;screenId:number;resolutionType?:number;width?:number;height?:number;logicalWidth?:number;logicalHeight?:number;dpiScale?:number;}
interface DisplayModeAck {seq?:number;ack?:boolean|null;errorCodes?:number[]|null;}
interface DisplayModeReply {seq?:number;sent?:boolean;sentMessages?:number;totalMessages?:number;screenId?:number;remoteAck?:boolean|null;error?:string;errorCodes?:number[];displayMode?:DisplayModeAck|null;}
interface SuperScreenEvent {action:string;enter:boolean;confirmed:boolean;dpiScale?:number;}
interface SuperScreenReply extends DisplayState {sent?:boolean;seq?:number;}
export function normalizeClipboardText(text:string):string {return text.replace(/\r\n/g,'\n');}
// Call only after checking the live grant or a successful system PasteButton click.
export async function readLocalClipboardText(): Promise<string> {
  try {
    const data = await pasteboard.getSystemPasteboard().getData();
    return data.hasType(pasteboard.MIMETYPE_TEXT_PLAIN) ? data.getPrimaryText() : '';
  } catch (_) {
    throw new Error('clipboard_unavailable');
  }
}
export interface ClipboardPushResult {ok:boolean;message:string;}
interface AudioConfig {enabled:boolean;muted:boolean;volume:number;paused:boolean;background:boolean;}
export interface AdvancedCommand {op:string;event?:Object;}
interface ScreenSelection {action:string;id:number;confirmed:boolean;}
interface VirtualScreenEvent {action:string;inventoryGeneration?:number;confirmed:boolean;id?:number;width?:number;height?:number;screenType?:number;}
interface ClipReply {paths?:string[];receiving?:boolean;hasFallback?:boolean;error?:string;listening?:boolean;persistent?:boolean;incomingAvailable?:boolean;incomingBytes?:number;incomingFormat?:string;incomingVersion?:number;version?:number;text?:string;format?:string;html?:string;dataBase64?:string;textBytes?:number;sent?:boolean;sentMessages?:number;totalMessages?:number;remoteAck?:boolean|null;deduplicated?:boolean;remoteRevision?:number;}
interface AudioReply {lastError?:number;decodedPackets?:number;plcPackets?:number;queuedPackets?:number;rendererAllocated?:boolean;accepting?:boolean;error?:string;enabled?:boolean;volume?:number;muted?:boolean;state?:string;rendererState?:number;actualAudibility?:boolean|null;}
export class AdvancedView {controls:DisplayState|undefined=undefined;screenText:string='等待电脑报告显示器信息';screenBusy:boolean=false;displayModeText:string='';superScreenText:string='';virtualScreenText:string='';clipText:string='手动同步：未读取系统剪贴板';clipDraftBytes:number=0;clipHasDraft:boolean=false;autoClipboard:boolean=false;imageSync:boolean=true;audioText:string='本地音频未启用';audioEnabled:boolean=false;audioMuted:boolean=false;volume:number=0.8;}
export function displayModeErrorText(code:string):string {
 if(code==='invalid_screen_id'){return '请选择一块明确的显示器后再修改显示设置。';}
 if(code==='invalid_resolution_type'||code==='invalid_resolution_width'||code==='invalid_resolution_height'){return '分辨率参数无效，请重新选择。';}
 if(code==='invalid_logical_width'||code==='invalid_logical_height'){return '分辨率逻辑尺寸无效，已保持原分辨率。';}
 if(code==='mac_dpi_unsupported'){return '请选择 Mac 已上报的缩放档位。';}
 if(code==='mac_resolution_tier_required'){return '请选择电脑已公布的分辨率档位。';}
 if(code==='mac_logical_size_required'){return '电脑未公布该档位的逻辑尺寸，已保持原分辨率。';}
 if(code==='mac_screen_unsupported'){return 'Mac 未报告可用的屏幕类型。';}
 if(code==='mac_desktop_only'){return '请在自有 Mac 的操作会话中设置显示器。';}
 if(code==='resolution_not_published'){return '电脑未公布该分辨率档位，已保持原分辨率。';}
 if(code==='screen_inventory_empty'){return '电脑未报告可用的显示器。';}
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
 private imageSync:boolean=true;
 private imageRevision:number=0;
 private remoteBoardChange:number=-1;
 private writtenChange:number=-1;
 private discardedVersion:number=0;
 private saveImageSync:((value:boolean)=>Promise<boolean>)|undefined=undefined;
 private autoPreference:boolean|undefined=undefined;
 private autoDefault:boolean=false;
 private autoAvailable:boolean=true;
 private autoRevision:number=0;
 private autoClipboardEnabled:boolean=false;private autoTimer:number=-1;private autoBusy:boolean=false;private autoLastLocal:string|undefined=undefined;private autoLastRead:number=0;private autoReadWarned:boolean=false;
 lastDisplayModeSeq:number=0;
 private macTarget:()=>boolean;
 private clipboardAllowed:()=>boolean;
 onFilePaste:((batch:MacFileBatch)=>Promise<ClipboardPushResult>)|undefined=undefined;
 private isMacFileData(data:pasteboard.PasteData):boolean{
   return this.macTarget()&&!!pasteboard.MIMETYPE_TEXT_URI&&data.hasType(pasteboard.MIMETYPE_TEXT_URI);
 }
 private localText(data:pasteboard.PasteData):string{
   // Never re-offer our own write, or the text preview of a native object.
   if(data.getTag()===REMOTE_CLIPBOARD_TAG||!data.hasType(pasteboard.MIMETYPE_TEXT_PLAIN)){return '';}
   const types=data.getMimeTypes();
   if(data.getRecordCount()!==1||types.some((type:string)=>type!==pasteboard.MIMETYPE_TEXT_PLAIN&&
      (this.macTarget()||type!==pasteboard.MIMETYPE_TEXT_URI))){return '';}
   const text=data.getPrimaryText();
   // Keep a genuine Windows text alternative, never a URI representation.
   return !!pasteboard.MIMETYPE_TEXT_URI&&data.hasType(pasteboard.MIMETYPE_TEXT_URI)&&/file:\/\//i.test(text)?'':text;
 }
 private canClipboard():boolean{return this.foreground&&this.autoAvailable&&this.clipboardAllowed();}
 get clipboardHost():string{return this.macTarget()?'Mac':'Windows';}
 constructor(send:(c:AdvancedCommand)=>Promise<string>,macTarget:()=>boolean=()=>false,clipboardAllowed:()=>boolean=()=>true){this.clipboardAllowed=clipboardAllowed;this.macTarget=macTarget;this.send=send;this.files=new RemoteFiles((c:FilesCommand)=>{const command:AdvancedCommand={op:c.op,event:c.event};return send(command);},macTarget);}
 observe(fn:((v:AdvancedView)=>void)|undefined):void{this.notify=fn;this.show();}
  private show():void {if(this.notify){const v=new AdvancedView();v.controls=this.view.controls;v.screenText=this.view.screenText;v.screenBusy=this.view.screenBusy;v.displayModeText=this.view.displayModeText;v.superScreenText=this.view.superScreenText;v.virtualScreenText=this.view.virtualScreenText;v.clipText=this.view.clipText;v.clipDraftBytes=this.view.clipDraftBytes;v.clipHasDraft=this.view.clipHasDraft;v.autoClipboard=(this.autoPreference??this.autoDefault);v.imageSync=this.imageSync;v.audioText=this.view.audioText;v.audioEnabled=this.view.audioEnabled;v.audioMuted=this.view.audioMuted;v.volume=this.view.volume;this.notify(v);}}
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
  lastVirtualScreenSeq:number=0;
  // Ordinary virtual screens (screenType=1) only; super_screen stays untouched.
  // A rejected or timed-out request is reported in virtualScreenText without closing the session.
  async virtualScreen(create:boolean,screenId?:number,inventoryGeneration?:number):Promise<boolean>{
   this.lastVirtualScreenSeq=0;
   if(!this.foreground){this.view.virtualScreenText='会话不在前台，未操作普通虚拟屏。';this.show();return false;}
   const run=this.run;
   const pendingText=create?'正在创建普通虚拟屏，等待 Mac 确认…':'正在删除普通虚拟屏，等待 Mac 确认…';
   this.view.virtualScreenText=pendingText;this.show();
   try{
    const event:VirtualScreenEvent={action:create?'create_virtual_screen':'delete_virtual_screen',confirmed:true,screenType:1};
    if(create){event.width=1920;event.height=1080;}else if(typeof screenId==='number'&&Number.isInteger(screenId)&&screenId>=0&&Number.isSafeInteger(inventoryGeneration??-1)&&(inventoryGeneration??0)>0){event.id=screenId;event.inventoryGeneration=inventoryGeneration;}else{
     this.view.virtualScreenText='请选择要删除的普通虚拟屏。';this.show();return false;
    }
    const result=JSON.parse(await this.send({op:'peer_advanced',event:event})) as SuperScreenReply;
    if(run!==this.run){return false;}
    if(result.displayEpoch!==undefined){
     this.view.controls=result;
     this.view.screenText=displayStatus(result);
    }
    this.lastVirtualScreenSeq=result.seq??0;
    this.view.virtualScreenText=result.error?virtualDisplayErrorText(result.error):(result.virtualDisplay?.state==='error'?virtualDisplayStatus(result):virtualDisplayStatus(this.view.controls,'')||'普通虚拟屏请求已发送，等待电脑确认…');
    this.show();
    return result.sent===true&&!result.error&&result.virtualDisplay?.state!=='error';
   }catch(_){
    if(run===this.run){this.view.virtualScreenText='普通虚拟屏接口暂不可用，当前桌面控制不受影响。';this.show();}
    return false;
   }
  }
  // Physical resolution / DPI change. Never restarts the decoder and never locks input.
  async setDisplayMode(request:DisplayModeRequestPayload):Promise<boolean>{
   this.lastDisplayModeSeq=0;
   const invalid=validateDisplayModeRequest(request);
   if(invalid){this.view.displayModeText=displayModeErrorText(invalid);this.show();return false;}
   if(!this.foreground){this.view.displayModeText='会话不在前台，未发送显示设置。';this.show();return false;}
   const run=this.run;
   try{
    const event:DisplayModeEvent={action:'set_display_mode',screenId:request.screenId};
    if(typeof request.resolutionType==='number'){event.resolutionType=request.resolutionType;}
    if(typeof request.width==='number'){event.width=request.width;}
    if(typeof request.height==='number'){event.height=request.height;}
    if(typeof request.logicalWidth==='number'){event.logicalWidth=request.logicalWidth;}
    if(typeof request.logicalHeight==='number'){event.logicalHeight=request.logicalHeight;}
    if(typeof request.dpiScale==='number'){event.dpiScale=request.dpiScale;}
    const command:AdvancedCommand={op:'peer_advanced',event:event};
    const reply=JSON.parse(await this.send(command)) as DisplayModeReply;
    if(run!==this.run){return false;}
    if(reply.error){this.view.displayModeText=displayModeErrorText(reply.error);this.show();return false;}
    if(reply.errorCodes&&reply.errorCodes.length>0){this.view.displayModeText='电脑拒绝了显示设置（错误码 '+reply.errorCodes.join(',')+'）。';this.show();return false;}
    if(reply.displayMode&&reply.displayMode.seq===reply.seq&&reply.displayMode.ack===false){this.view.displayModeText=typeof request.dpiScale==='number'?'电脑拒绝了缩放设置。':'电脑拒绝了该分辨率档位，已保持原分辨率。';this.show();return false;}
    if(reply.sent){this.lastDisplayModeSeq=reply.seq||0;}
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
  private async call(event:ClipboardEvent,op:string='peer_clipboard'):Promise<string>{if(!this.foreground){throw Error('foreground_required');}
    if(op==='peer_clipboard'&&!this.canClipboard()){throw Error('clipboard_unavailable');}
    if(op==='peer_clipboard'&&this.macTarget()){event.imageSync=this.imageSync;}
    if(op==='peer_clipboard'&&event.action==='send'){event.richOffer=this.macTarget();}
    return this.send({op:op,event:event});}
  private localClipboardLimit():number{return this.macTarget()?CLIPBOARD_MAX_BYTES:CLIPBOARD_LEGACY_MAX_BYTES;}
  configureImageSync(enabled:boolean,save:(value:boolean)=>Promise<boolean>):void{
    this.imageSync=enabled;this.saveImageSync=save;this.show();
  }
  async setImageSync(enabled:boolean):Promise<void>{
    if(enabled===this.imageSync){return;}
    const revision=++this.imageRevision;
    this.imageSync=enabled;this.show();
    // Also update a live manual window. A status call never starts a listener.
    if(this.macTarget()&&this.canClipboard()){this.call({action:'status'}).catch(()=>{});}
    const saved=this.saveImageSync?await this.saveImageSync(enabled):false;
    if(!saved&&revision===this.imageRevision){
      this.view.clipText='图片同步偏好保存失败，仅本次生效。';this.show();
    }
  }
  private boardChange():number{
    try{return pasteboard.getSystemPasteboard().getChangeCount();}catch(_){return -1;}
  }
  private async replaceableBoard(change:number):Promise<boolean>{
    if(change<0){return false;}
    try{
      // Metadata only. Do not request the clipboard payload or a read ACL.
      const board=pasteboard.getSystemPasteboard();
      const types=await board.getMimeTypes();
      if(types.length===0){return !board.hasDataSync();}
      if(change===this.writtenChange&&types.every((t:string)=>
        t===pasteboard.MIMETYPE_TEXT_HTML||t===pasteboard.MIMETYPE_TEXT_PLAIN)){return true;}
      if(types.length!==1){return false;}
      const type=types[0];
      return type===pasteboard.MIMETYPE_TEXT_PLAIN||type===pasteboard.MIMETYPE_PIXELMAP||
        ['image/png','image/jpeg','image/tiff'].includes(type.toLowerCase());
    }catch(_){return false;}
  }
  private async writeTagged(data:pasteboard.PasteData,valid:()=>boolean):Promise<boolean>{
    try{
      const property=data.getProperty();
      property.tag=REMOTE_CLIPBOARD_TAG;
      property.shareOption=pasteboard.ShareOption.LOCALDEVICE;
      data.setProperty(property);
      if(!valid()){return false;}
      await pasteboard.getSystemPasteboard().setData(data);
      return true;
    }catch(_){return false;}
  }
  private async writeRemoteClipboard(r:ClipReply,valid:()=>boolean):Promise<boolean>{
    if(!valid()){return false;}
    if(!this.macTarget()&&r.format!==undefined&&r.format!=='text'){return false;}
    const format=r.format||'text';
    if(format==='html'&&r.html!==undefined){
      if(r.html.length===0||r.html.includes('\u0000')){return false;}
      const bytes=new util.TextEncoder().encodeInto(r.html).length;
      if(bytes>CLIPBOARD_MAX_BYTES){return false;}
      try{return await this.writeTagged(pasteboard.createData(pasteboard.MIMETYPE_TEXT_HTML,r.html),valid);}catch(_){return false;}
    }
    if((format==='png'||format==='jpeg'||format==='tiff')&&r.dataBase64!==undefined){
      if(r.dataBase64.length>4*Math.ceil(CLIPBOARD_MAX_BYTES/3)){return false;}
      let source:image.ImageSource|undefined=undefined;
      let pixelMap:image.PixelMap|undefined=undefined;
      try{
        const bytes=new util.Base64Helper().decodeSync(r.dataBase64);
        if(bytes.byteLength===0||bytes.byteLength>CLIPBOARD_MAX_BYTES){return false;}
        const buffer=bytes.buffer.slice(bytes.byteOffset,bytes.byteOffset+bytes.byteLength);
        source=image.createImageSource(buffer);
        // Bound the decoded surface before allocating it. A small compressed
        // payload can describe billions of pixels. Decode a single SDR frame.
        const info=await source.getImageInfo(0);
        const width=info.size.width,height=info.size.height;
        if(!valid()||info.mimeType!=='image/'+format||!Number.isSafeInteger(width)||!Number.isSafeInteger(height)||
          width<=0||height<=0||width>8192||height>8192||width*height>8*1024*1024){return false;}
        pixelMap=await source.createPixelMap({index:0,desiredPixelFormat:image.PixelMapFormat.RGBA_8888,
          desiredSize:{width:width,height:height}});
        const decodedBytes=pixelMap.getPixelBytesNumber();
        if(!valid()||!Number.isSafeInteger(decodedBytes)||decodedBytes<=0||decodedBytes>32*1024*1024){return false;}
        const decoded=await pixelMap.getImageInfo();
        if(!valid()||decoded.size.width!==width||decoded.size.height!==height){return false;}
        // A newer offer (including one we deliberately ignored) may have
        // superseded this version during asynchronous image decoding.
        const current=JSON.parse(await this.call({action:'status'})) as ClipReply;
        if(current.error||current.incomingVersion!==r.version||!valid()){return false;}
        return await this.writeTagged(pasteboard.createData(pasteboard.MIMETYPE_PIXELMAP,pixelMap),valid);
      }catch(_){return false;}
      finally{
        if(pixelMap){try{await pixelMap.release();}catch(_){}}
        if(source){try{await source.release();}catch(_){}}
      }
    }
    if(format!=='text'||r.text===undefined){return false;}
    const text=r.text;
    const bytes=new util.TextEncoder().encodeInto(text).length;
    if(bytes>this.localClipboardLimit()||text.includes('\u0000')){return false;}
    try{return await this.writeTagged(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN,text),valid);}catch(_){return false;}
  }
 // Called only by the system-authorized PasteButton SUCCESS callback.
 async captureLocalClipboard():Promise<void>{if(!this.canClipboard()){return;}const run=this.run,rev=this.autoRevision;try{const data=await pasteboard.getSystemPasteboard().getData();if(run!==this.run||rev!==this.autoRevision||!this.canClipboard()){return;}if(this.isMacFileData(data)||!data.hasType(pasteboard.MIMETYPE_TEXT_PLAIN)){throw Error('text_required');}const text=this.localText(data);if(!text){throw Error('text_required');}const bytes=new util.TextEncoder().encodeInto(text).length;if(bytes>this.localClipboardLimit()||text.includes('\u0000')){throw Error('text_over_limit');}this.draft=text;this.view.clipDraftBytes=bytes;this.view.clipHasDraft=true;this.view.clipText=`已在本地读取${bytes}字节；确认后才发送到${this.clipboardHost}。`;}
  catch(_){if(rev!==this.autoRevision){return;}this.draft=undefined;this.view.clipHasDraft=false;this.view.clipText='未读取：系统未授权、剪贴板不是纯文本或超过上限。';}this.show();}
 async sendLocalClipboard():Promise<void>{if(this.draft===undefined){return;}const run=this.run,rev=this.autoRevision;const text=this.draft;this.draft=undefined;this.view.clipHasDraft=false;try{const r=JSON.parse(await this.call({action:'send',text:text,force:true})) as ClipReply;if(run!==this.run||rev!==this.autoRevision){return;}if(!r.error){this.markClipboardSynced(text);}this.view.clipText=r.deduplicated?'已忽略重复或来自远端的相同文字':r.sent?`鸿蒙→${this.clipboardHost}：已发送${r.sentMessages}/${r.totalMessages}，远端应用尚未确认`:'未完成发送：'+(r.error||'未知');}catch(_){this.view.clipText='剪贴板发送未完成；会话不可用';}this.show();}
 // One-step push for the system PasteButton SUCCESS callback; never logs clipboard content.
 async pushLocalClipboardNow(richOffer:boolean=false):Promise<ClipboardPushResult>{
  if(!this.canClipboard()){return {ok:false,message:'当前会话不能同步剪贴板'};}
  const run=this.run,rev=this.autoRevision;
  try{
   const data=await pasteboard.getSystemPasteboard().getData();
   if(run!==this.run||rev!==this.autoRevision||!this.canClipboard()){return {ok:false,message:'会话已变化，未发送剪贴板'};}
   if(this.isMacFileData(data)){
     if(!this.onFilePaste){return {ok:false,message:'当前会话不支持文件粘贴。'};}
     try{return await this.onFilePaste(pastedFiles(data));}
     catch(error){return {ok:false,message:macFileMessage(error instanceof Error?error.message:'mac_file_uri')};}
   }
   const text=this.localText(data);
   const bytes=new util.TextEncoder().encodeInto(text).length;
   if(text.length===0||bytes>this.localClipboardLimit()||text.includes('\u0000')){this.view.clipText='剪贴板无纯文本或超过上限';this.show();return {ok:false,message:this.view.clipText};}
   const event:ClipboardEvent={action:'send',text:text,force:true,richOffer:richOffer};
   const r=JSON.parse(await this.call(event)) as ClipReply;
   if(run!==this.run||rev!==this.autoRevision){return {ok:false,message:'会话已变化，未发送剪贴板'};}
   if(!r.error){this.markClipboardSynced(text);}
   this.view.clipText=r.error?'未完成发送：'+(r.error||'未知'):r.deduplicated?'本机剪贴板与远端一致':'已发送剪贴板文本到 '+this.clipboardHost;
   this.show();
   return {ok:!r.error,message:this.view.clipText};
  }catch(_){this.view.clipText='剪贴板无纯文本或超过上限';}
  this.show();return {ok:false,message:this.view.clipText};
 }
  async listenClipboard():Promise<void>{
    if(this.autoClipboardEnabled){return;}
    const revision=this.autoRevision;
    try{
      const r=JSON.parse(await this.call({action:'listen'})) as ClipReply;
      if(revision!==this.autoRevision){return;}
      this.view.clipText=r.error?'接收未开启：'+r.error:r.persistent?'已启用持续接收，请查看自动同步开关':
        '已开启60秒接收窗口，请在'+this.clipboardHost+'复制，再点“获取远端内容”。不会自动写系统剪贴板。';
    }catch(_){if(revision!==this.autoRevision){return;}this.view.clipText='接收未开启：会话不可用';}
    this.show();
  }
  get lastAppliedRemoteText():string {return this.lastRemoteText;}
  get lastSyncedClipboardText():string {return this.lastSyncedText;}
  private noteLocalClipboardText(text:string):boolean {const normalized=normalizeClipboardText(text);if(normalized===this.observedLocalText){return false;}this.observedLocalText=normalized;this.localClipboardAt=Date.now();return true;}
  pastePrefersRemote(content:string):boolean {
    if(this.lastSyncedText&&normalizeClipboardText(content)===this.lastSyncedText){return true;}
    if(this.remoteBoardChange>=0&&this.boardChange()===this.remoteBoardChange){return true;}
    const changed=this.noteLocalClipboardText(content);return !changed&&this.remoteClipboardAt>this.localClipboardAt;}
  private markClipboardSynced(text:string):void {const normalized=normalizeClipboardText(text);this.lastSyncedText=normalized;this.autoLastLocal=normalized;if(normalized!==normalizeClipboardText(this.lastRemoteText)){this.autoAppliedAt=0;}this.observedLocalText=normalized;const now=Date.now();this.localClipboardAt=now;this.remoteClipboardAt=now;}
  private observeRemoteRevision(revision:number|undefined):void {if(revision===undefined||revision===this.remoteRevision){return;}this.remoteRevision=revision;this.remoteClipboardAt=Date.now();
    // Suppress pre-existing local text even on the first poll after a remote
    // file/Office offer. A subsequent local copy changes this counter.
    this.remoteBoardChange=this.boardChange();
  }
  // Fed by the system onPaste callback: the text is already authorized, so no
  // pasteboard read and no ACL is needed. Clipboard content is never logged.
  async pushClipboardText(text:string,richOffer:boolean=false):Promise<ClipboardPushResult>{
   const run=this.run,rev=this.autoRevision;
   const bytes=new util.TextEncoder().encodeInto(text).length;
   if(text.length===0||bytes>this.localClipboardLimit()||text.includes('\u0000')){return {ok:false,message:'剪贴板无纯文本或超过上限'};}
   try{
    const event:ClipboardEvent={action:'send',text:text,force:true,richOffer:richOffer};
    // Ctrl+V may arrive before the next status poll. If the host just copied
    // an object, forward only the paste key and leave its clipboard alone.
    if(this.autoClipboardEnabled&&!this.macTarget()){event.expectedRemoteRevision=this.remoteRevision;}
    const r=JSON.parse(await this.call(event)) as ClipReply;
    if(run!==this.run||rev!==this.autoRevision){return {ok:false,message:'会话已变化，未发送剪贴板'};}
    if(r.error==='stale_clipboard_read'){return {ok:true,message:'使用远端刚复制的内容'};}
    if(!r.error){this.markClipboardSynced(text);}
    this.view.clipText=r.error?'未完成发送：'+(r.error||'未知'):'已发送剪贴板文本到 '+this.clipboardHost;
    this.show();
    return {ok:!r.error,message:this.view.clipText};
   }catch(_){}
   this.view.clipText='剪贴板发送未完成；会话不可用';this.show();return {ok:false,message:this.view.clipText};
  }
 async applyRemoteClipboard():Promise<void>{await this.applyClipboard(false);}
 private applyingRevision:number=-1;
 private async applyClipboard(automatic:boolean):Promise<void>{
   const run=this.run,rev=this.autoRevision;
   const valid=():boolean=>run===this.run&&rev===this.autoRevision&&this.canClipboard()&&(!automatic||this.autoClipboardEnabled);
   if(!valid()||this.applyingRevision===rev){return;}
   this.applyingRevision=rev;
   const change=this.boardChange(),imageRevision=this.imageRevision;
   try{
     const r=JSON.parse(await this.call({action:'peek'})) as ClipReply;
     if(!valid()){return;}
     if(r.format==='files'&&this.macTarget()){
       if(automatic||!this.onFilePaste||!r.version||!r.paths||r.error){
         this.view.clipText='Mac 已复制文件，点“获取远端内容”确认接收。';this.show();return;
       }
       const result=await this.onFilePaste({source:'copy',items:r.paths,version:r.version});
       if(!valid()){return;}
       this.view.clipText=result.message;this.show();
       if(result.ok){await this.call({action:'applied',version:r.version});}
       return;
     }
     if(r.error||r.version===undefined||(r.text===undefined&&r.html===undefined&&r.dataBase64===undefined)){
       if(!automatic){this.view.clipText='尚无远端剪贴板内容，请先开启接收窗口。';this.show();}return;
     }
     const format=r.format||'text';
     const picture=format==='png'||format==='jpeg'||format==='tiff';
     const empty=format==='text'&&r.text==='';
     const fresh=():boolean=>valid()&&change===this.boardChange()&&
       (!picture||(this.imageSync&&imageRevision===this.imageRevision));
     if(!empty&&this.appliedVersion!==r.version){
       const protectedBoard=this.discardedVersion===r.version||!fresh()||
         ((automatic||picture)&&!(await this.replaceableBoard(change)));
       if(protectedBoard||!(await this.writeRemoteClipboard(r,fresh))){
         if(!valid()){return;}
         if(protectedBoard||!fresh()){
           this.discardedVersion=r.version;
           await this.call({action:'discard',version:r.version});
           this.view.clipText='已跳过远端内容，保留本机剪贴板。';this.show();return;
         }
         if(format!=='text'&&r.hasFallback!==undefined){
           await this.call({action:r.hasFallback?'fallback':'discard',version:r.version});
         }
         throw Error('clipboard_unsupported_or_over_limit');
       }
       if(!valid()){return;}
       // A failed acknowledgement may be retried without a second OS write.
       this.appliedVersion=r.version;
       this.writtenChange=format==='html'&&change>=0&&this.boardChange()===change+1?change+1:-1;
     }
     if(!valid()){return;}
     const ack=JSON.parse(await this.call({action:'applied',version:r.version})) as ClipReply;
     if(!valid()||ack.error){return;}
     this.appliedVersion=r.version;this.lastRemoteText=format==='text'?(r.text||''):'';
     if(automatic){this.autoAppliedAt=Date.now();}
     if(format==='text'&&!empty){
       if(automatic){this.autoLastLocal=normalizeClipboardText(this.lastRemoteText);}
       this.markClipboardSynced(this.lastRemoteText);
     }else{this.remoteClipboardAt=Date.now();}
     const bytes=r.textBytes??new util.TextEncoder().encodeInto(r.text||r.html||'').length;
     this.view.clipText=empty?'远端剪贴板不是文本，已保留本机剪贴板。':
       this.clipboardHost+'→鸿蒙：已'+(automatic?'自动同步':'写入本机系统剪贴板')+bytes+'字节；内容不记录。';
     this.show();
   }catch(_){if(valid()&&!automatic){this.view.clipText='远端剪贴板未应用：格式暂不支持、超过上限、无授权、过期版本或会话变化。';this.show();}}
   finally{if(this.applyingRevision===rev){this.applyingRevision=-1;}}
 }
 private clearClipboardCache():void{
   this.autoRevision++;this.autoBusy=false;this.autoLastLocal=undefined;this.autoAppliedAt=0;this.localFileOffer=0;
   this.draft=undefined;this.view.clipHasDraft=false;this.view.clipDraftBytes=0;this.appliedVersion=0;
   this.lastRemoteText='';this.lastSyncedText='';this.observedLocalText='';
   this.localClipboardAt=0;this.remoteClipboardAt=0;this.remoteRevision=0;
   this.remoteBoardChange=-1;this.writtenChange=-1;this.discardedVersion=0;
 }
 private async stopClipboard(paused:boolean):Promise<void>{
   this.autoClipboardEnabled=false;this.stopAutoTimer();this.clearClipboardCache();
   const rev=this.autoRevision;
   this.view.clipText=paused?'同步已暂停，正在清除缓存':'同步已关闭，正在清除缓存';
   this.show();
   let cleared=false;
   try{
     const event:ClipboardEvent={action:'disable'};
     const command:AdvancedCommand={op:'peer_clipboard',event:event};
     const reply=JSON.parse(await this.send(command)) as ClipReply;
     cleared=!reply.error&&reply.listening===false&&reply.persistent===false;
   }catch(_){}
   if(rev!==this.autoRevision){return;}
   this.view.clipText=cleared?(paused?'同步已暂停，缓存已清除':'同步已关闭，缓存已清除'):'剪贴板缓存清除未确认，请断开会话';
   this.show();
 }
 async disableClipboard():Promise<void>{
   this.autoPreference=false;
   await this.stopClipboard(false);
 }
 // Polling changes availability only. A user choice wins over either form factor's default.
 setAutoClipboardContext(available:boolean,defaultOn:boolean):void{
   const changed=this.autoDefault!==defaultOn||this.autoAvailable!==available;
   if(this.autoAvailable&&!available&&!this.autoClipboardEnabled){
     // A manual listen/send also leaves a live native window.
     if(this.macTarget()){this.stopClipboard(true);}else{this.clearClipboardCache();}
   }
   this.autoDefault=defaultOn;this.autoAvailable=available;this.reconcileAutoClipboard();
   if(changed){this.show();}
 }
 setAutoClipboard(enabled:boolean):void{
   this.autoPreference=enabled;this.reconcileAutoClipboard();this.show();
 }
 toggleAutoClipboard():void{this.setAutoClipboard(!(this.autoPreference??this.autoDefault));}
 private reconcileAutoClipboard():void{
   const enabled=(this.autoPreference??this.autoDefault)&&this.foreground&&this.autoAvailable;
   if(enabled===this.autoClipboardEnabled){return;}
   if(!enabled){this.stopClipboard(this.autoPreference!==false);return;}
   this.autoRevision++;this.autoClipboardEnabled=true;this.autoBusy=false;this.autoLastLocal=undefined;
   this.autoReadWarned=false;this.view.clipText='自动文本剪贴板同步已开启';this.startAutoTimer();this.startAutoListen();
   this.show();
 }
 private startAutoTimer():void{if(this.autoTimer>=0){return;}this.autoTimer=setInterval(()=>{this.autoTick();},1000);}
 private stopAutoTimer():void{if(this.autoTimer>=0){clearInterval(this.autoTimer);this.autoTimer=-1;}}
 private async startAutoListen():Promise<void>{if(!this.autoClipboardEnabled||!this.foreground){return;}try{const r=JSON.parse(await this.call({action:'listen',persistent:true})) as ClipReply;if(r.error&&this.autoClipboardEnabled){this.view.clipText='自动同步尚未建立：'+(r.error||'未知');this.show();}}catch(_){}}
 private async autoApplyRemote():Promise<void>{await this.applyClipboard(true);}
 private localFileOffer:number=0;
 private async autoPushLocal(fileOffer:number=0):Promise<void>{
   if(!this.canClipboard()||!this.autoClipboardEnabled){return;}
   const localChange=this.boardChange(),remoteRevision=this.remoteRevision;
   if(this.remoteBoardChange>=0&&localChange===this.remoteBoardChange){
     this.localFileOffer=fileOffer;return;
   }
   const rev=this.autoRevision,run=this.run;
   let text='';
   try{
     const data=await pasteboard.getSystemPasteboard().getData();
     if(rev!==this.autoRevision||run!==this.run||!this.canClipboard()||!this.autoClipboardEnabled){return;}
     if(localChange!==this.boardChange()||remoteRevision!==this.remoteRevision){return;}
     if(!this.isMacFileData(data)){text=this.localText(data);}
   }catch(error){
     if(!this.autoReadWarned){this.autoReadWarned=true;const err=error as BusinessError;hilog.warn(0x0303,'UUS5','clipboard_auto_read_failed code=%{public}d',err&&typeof err.code==='number'?err.code:0);}
     return;
   }
   if(!text&&!fileOffer){return;}
   const normalized=normalizeClipboardText(text);
   const changed=this.noteLocalClipboardText(text);
   // Do not push pre-existing text over an unaccepted file offer. Once a
   // baseline is recorded, a new local copy may supersede the offer.
   const initial=fileOffer!==this.localFileOffer;
   this.localFileOffer=fileOffer;
   if(fileOffer&&(initial||!changed||this.applyingRevision===rev)){return;}
   if(!text||normalized===this.autoLastLocal){return;}const bytes=new util.TextEncoder().encodeInto(text).length;if(bytes>this.localClipboardLimit()||text.includes('\u0000')){return;}if(normalized===this.lastSyncedText){this.autoLastLocal=normalized;return;}if(this.autoAppliedAt>0&&Date.now()-this.autoAppliedAt<1500&&normalized===normalizeClipboardText(this.lastRemoteText)){this.autoLastLocal=normalized;return;}if(!changed&&this.remoteClipboardAt>this.localClipboardAt){this.autoLastLocal=normalized;return;}this.autoLastLocal=normalized;try{const r=JSON.parse(await this.call({action:'send',text:text,expectedRemoteRevision:remoteRevision})) as ClipReply;if(rev!==this.autoRevision){return;}if(r.error){this.autoLastLocal=undefined;return;}this.markClipboardSynced(text);this.view.clipText=r.deduplicated?'本机剪贴板与远端一致，已自动去重':`鸿蒙→${this.clipboardHost}：已自动发送${bytes}字节；内容不记录。`;this.show();}catch(_){this.autoLastLocal=undefined;}}
 private async autoTick():Promise<void>{
   if(!this.autoClipboardEnabled||!this.foreground||this.autoBusy){return;}
   this.autoBusy=true;const rev=this.autoRevision,run=this.run;
   try{
     const status=JSON.parse(await this.call({action:'status'})) as ClipReply;
     if(status.error||rev!==this.autoRevision||run!==this.run||!this.autoClipboardEnabled){return;}
     this.observeRemoteRevision(status.remoteRevision);
     const files=status.incomingFormat==='files'?status.incomingVersion:undefined;
     if(status.incomingAvailable&&!files){await this.autoApplyRemote();}
     if(rev!==this.autoRevision){return;}
     if(!status.persistent){await this.startAutoListen();}
     if(rev!==this.autoRevision){return;}
     if(!status.receiving&&(!status.incomingAvailable||files)&&this.applyingRevision!==rev&&
        (files!==undefined&&files!==this.localFileOffer||Date.now()-this.autoLastRead>=1500)){
       this.autoLastRead=Date.now();await this.autoPushLocal(files);
     }
   }catch(_){}finally{if(rev===this.autoRevision&&run===this.run){this.autoBusy=false;}}
 }
 private audioSummary(raw:string):string {const r=JSON.parse(raw) as AudioReply;if(r.error||r.lastError||r.state==='error'){return '本地音频出错'+(r.error?'：'+r.error:r.lastError?'（'+r.lastError+'）':'');}if(r.state==='focus_paused'){return '本地播放已暂停';}if(r.state==='focus_stopped'){return '本地播放已停止';}if(r.enabled===false){return '本地音频未启用';}if(r.muted){return '本地音频已静音';}if(r.state==='starting'){return '正在启动本地播放';}if(r.state==='running'){return (r.decodedPackets||0)>0?'本地播放器运行中':'等待远端声音';}return '等待本地音频状态';}
 configureAudio(enabled:boolean,muted:boolean,volume:number):void{this.view.audioEnabled=enabled;this.view.audioMuted=muted;this.view.volume=volume;try{const config:AudioConfig={enabled:enabled,muted:muted,volume:volume,paused:false,background:!this.foreground};this.view.audioText=this.audioSummary(audioConfigure(JSON.stringify(config)));}catch(_){this.view.audioText='本地音频接口不可用';}this.show();}
 async refresh():Promise<void>{const run=this.run;if(!this.foreground){return;}try{const r=JSON.parse(await this.call({action:'status'},'peer_advanced')) as DisplayState;if(run!==this.run){return;}if(!r.error){this.view.controls=r;if(!this.view.screenBusy){this.view.screenText=displayStatus(r);}this.view.superScreenText=superScreenStatus(r);if(r.virtualDisplay&&r.virtualDisplay.state!=='idle'){this.view.virtualScreenText=virtualDisplayStatus(r);}}const clip=JSON.parse(await this.call({action:'status'})) as ClipReply;this.observeRemoteRevision(clip.remoteRevision);if(clip.incomingFormat==='files'){this.view.clipText='Mac 已复制文件，点“获取远端内容”确认接收。';}else if(clip.incomingAvailable){this.view.clipText=`已接收远端剪贴板内容${clip.incomingBytes||0}字节；等待你写入本机剪贴板。`;}}catch(_){}try{this.view.audioText=this.audioSummary(audioStatus());}catch(_){}this.show();}
 setForeground(value:boolean):void{this.foreground=value;this.reconcileAutoClipboard();this.files.setForeground(value);if(!value){this.run++;this.view.screenBusy=false;this.clearClipboardCache();this.stopAutoTimer();this.files.disconnect();try{audioStop();}catch(_){}this.view.audioEnabled=false;this.view.audioText='后台已释放本地音频';this.show();}}
  disconnect(stopAudio:boolean=true):void{this.autoAvailable=false;this.reconcileAutoClipboard();this.run++;this.clearClipboardCache();this.autoReadWarned=false;this.files.disconnect();if(stopAudio){try{audioStop();}catch(_){}}this.view=new AdvancedView();this.show();}
 dispose(stopAudio:boolean=true):void{this.disconnect(stopAudio);this.stopAutoTimer();this.files.dispose();this.notify=undefined;}
}
