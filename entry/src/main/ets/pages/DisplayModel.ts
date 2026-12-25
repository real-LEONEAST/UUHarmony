export interface ScreenSize {width:number;height:number;left?:number;top?:number;logicalWidth?:number;logicalHeight?:number;}
export interface DpiScaleInfo {currentDpi?:number|null;recommendedDpi?:number|null;dpis?:number[];}
export interface ScreenRow {id:number;name:string;primary:boolean;native:ScreenSize;initial?:ScreenSize|null;currentResolution?:ScreenSize|null;videoTrackIndex:number;resolutions?:ScreenSize[];screenType?:number|null;dpr?:number|null;dpiScale?:DpiScaleInfo|null;builtinScreenType?:number|null;resolutionType?:number|null;}
export interface DisplayModeOption {key:string;label:string;detail:string;resolutionType:number;width?:number;height?:number;selected:boolean;supported?:boolean;}
export interface DpiOption {value:number;label:string;recommended:boolean;selected:boolean;}
export interface FollowLocalEvaluation {supported:boolean;reason?:string;width?:number;height?:number;resolutionType?:number;message?:string;}
export interface DisplayModeRequestPayload {screenId:number;resolutionType?:number|null;width?:number|null;height?:number|null;dpiScale?:number|null;}
export interface PrivacyState {supported:boolean;reportedMode?:string;actualState?:string;error?:string;blocker:string;}
export interface DisplayReportError {action:number|null;errorCode:number|null;typeValue:number|null;}
export interface CaptureConfigResponse {requestSeq:number|null;configFlag:number|null;errorCode:number|null;}
export interface SuperScreenState {state:string;enter?:boolean|null;seq?:number|null;errorCode?:number|null;error?:string|null;}
export interface DisplayState {
  screens:ScreenRow[];inventoryReceived:boolean;inventoryGeneration:number;
  currentReported?:number|null;captureReported?:number|null;selectedScreen?:number|null;requestedScreen?:number|null;
  switchCommandSupported:boolean;switchCommandSent:boolean;remoteSwitchConfirmed?:boolean|null;
  changeKind?:string|null;displayEpoch:number;displayPending:boolean;inputBlocked:boolean;
  reportError?:DisplayReportError|null;captureConfigResponse?:CaptureConfigResponse|null;
  videoFrameObserved:boolean;resolutionMatched:boolean;streamFrameCompatible?:boolean;streamWithinBudget?:boolean|null;streamFrameReceived?:boolean;displayError?:string|null;screenBlocker:string;privacy:PrivacyState;error?:string;
  superScreenActive?:boolean;superScreen?:SuperScreenState|null;
}
export function currentFrameReady(rendered:number,renderedEpoch:number|undefined,videoEpoch:number|undefined,displayEpoch:number,width:number,height:number,blocked:boolean):boolean {
  return rendered>0&&renderedEpoch!==undefined&&renderedEpoch===displayEpoch&&videoEpoch===displayEpoch&&width>0&&height>0&&!blocked;
}
export function activeScreen(state:DisplayState|undefined):ScreenRow|undefined {
  if(!state||state.selectedScreen===null||state.selectedScreen===undefined){return undefined;}
  return state.screens.find((s:ScreenRow)=>s.id===state.selectedScreen);
}
export function resolutionSize(source:ScreenSize,viewport:ScreenSize,choice:string):ScreenSize {
  let box:ScreenSize=viewport;
  const portrait=source.height>source.width;
  if(choice==='720p'){box=portrait?{width:720,height:1280}:{width:1280,height:720};}
  if(choice==='1080p'){box=portrait?{width:1080,height:1920}:{width:1920,height:1080};}
  const scale=Math.min(1,Math.max(2,box.width)/Math.max(2,source.width),Math.max(2,box.height)/Math.max(2,source.height));
  return {width:Math.max(2,Math.floor(source.width*scale/2)*2),height:Math.max(2,Math.floor(source.height*scale/2)*2)};
}
export function displayErrorText(code:string):string {
  if(code==='active_decoder_size_unsupported'){return '本机当前解码器不支持这个尺寸，请选择较低分辨率。';}
  if(code==='screen_initial_size_unknown'){return '电脑未报告连接时的屏幕尺寸，暂无法请求原生分辨率。';}
  if(code==='screen_report_required'||code==='screen_current_size_unknown'){return '等待电脑报告当前显示器信息。';}
  if(code==='screen_switch_report_or_frame_timeout'){return '切屏等待超时；可重新选择目标屏幕。远程输入暂已暂停。';}
  if(code==='resolution_not_observed'){return '尚未收到符合要求的新画面，可重试传输缩放。';}
  if(code==='screen_track_not_negotiated'){return '电脑返回了未协商的视频轨道，请重新选择屏幕或重连。';}
  if(code==='video_track_registration_rejected'){return '电脑拒绝了视频轨道注册，请重新选择屏幕或重连。';}
  if(code==='screen_removed'||code==='screen_not_in_inventory'){return '该显示器已不可用，请重新选择。';}
  if(code==='text_channel_not_open'){return '画面设置通道尚未就绪，请稍后重试。';}
  if(code==='display_send_incomplete'){return '请求未完成发送，请重试。';}
  if(code==='invalid_width'||code==='invalid_height'){return '屏幕尺寸不符合当前视频格式的偶数像素要求。';}
  return '设置未完成：'+code;
}
export function displayStatus(state:DisplayState|undefined):string {
  if(!state||!state.inventoryReceived){return '等待电脑报告显示器信息';}
  if(state.displayError){if(state.changeKind==='stream_scale'&&state.streamFrameReceived){return '已收到新画面，但方向、比例或请求确认不符；输入暂已暂停。';}return displayErrorText(state.displayError);}
  if(state.changeKind==='switch'){
    if(!state.switchCommandSent){return '正在发送切屏请求';}
    if(!state.remoteSwitchConfirmed){return '切屏请求已发送，等待电脑报告目标屏幕';}
    return state.videoFrameObserved?'目标屏幕的新画面已送显':'电脑已报告目标屏幕，等待新画面';
  }
  if(state.changeKind==='stream_scale'){
    if(!state.videoFrameObserved){return state.streamFrameReceived?'已收到新画面，正在确认方向、比例与请求':'正在等待目标显示器的新画面';}
    if(!state.streamFrameCompatible){return '已收到新画面，正在确认方向、比例与请求';}
    if(state.streamWithinBudget===false){return '画面已送显，实际传输尺寸未达到请求的缩放预算';}
    if(state.resolutionMatched){return '画面已送显，传输尺寸与请求一致';}
    return '画面已送显，实际传输尺寸与请求不同';
  }
  if(state.changeKind==='resolution'){
    if(state.resolutionMatched){return '已收到所选传输尺寸的新画面';}
    return state.videoFrameObserved?'新画面已到达，尺寸尚未达到所选值':'传输尺寸请求已发送，等待新画面';
  }
  return '已收到 '+state.screens.length+' 块显示器，可按名称选择';
}
export function superScreenActive(state:DisplayState|undefined):boolean {
  if(!state){return false;}
  const supers=state.superScreen;
  if(supers&&supers.state==='ok'&&supers.enter===false){return false;}
  if(typeof state.superScreenActive==='boolean'){return state.superScreenActive;}
  return !!supers&&supers.state==='ok'&&supers.enter===true;
}
export function superScreenPending(state:DisplayState|undefined):boolean {
  return !!state&&state.superScreen?.state==='pending';
}
export function superScreenErrorText(error?:string|null,errorCode?:number|null):string {
  if(error==='super_screen_pending'){return '超级屏正在切换，请稍候。';}
  if(error==='display_change_in_progress'){return '正在切换显示器或显示设置，请稍候再操作超级屏。';}
  if(error==='super_screen_already_active'){return '超级屏已启用，无需重复进入。';}
  if(error==='super_screen_not_active'){return '当前没有已启用的超级屏。';}
  if(error==='explicit_super_screen_confirmation_required'){return '请先确认再切换超级屏。';}
  if(error==='invalid_super_screen_action'){return '超级屏操作参数无效，请重试。';}
  if(error==='text_channel_not_open'){return '画面设置通道尚未就绪，请稍后重试。';}
  if(error==='display_send_incomplete'){return '超级屏请求未完成发送，请重试。';}
  if(error==='super_screen_ack_timeout'||error==='screen_switch_report_or_frame_timeout'){return '等待电脑确认超级屏超时，请刷新显示器信息后重试。';}
  if(error==='super_screen_capability_required'){return '电脑端暂不支持超级屏。';}
  if(error==='super_screen_rejected'){
    if(typeof errorCode==='number'&&errorCode!==0){return '电脑拒绝了超级屏切换（错误码 '+errorCode+'）。';}
    return '电脑拒绝了超级屏切换，请更新后重试。';
  }
  if(error){return '超级屏切换未完成：'+error;}
  if(typeof errorCode==='number'&&errorCode!==0){return '电脑拒绝了超级屏切换（错误码 '+errorCode+'）。';}
  return '';
}
export function superScreenStatus(state:DisplayState|undefined):string {
  const supers=state?state.superScreen:null;
  if(supers){
    if(supers.state==='pending'){return supers.enter===false?'正在退出超级屏，等待电脑确认':'正在进入超级屏，等待电脑确认';}
    if(supers.state==='error'){return superScreenErrorText(supers.error,supers.errorCode);}
  }
  if(superScreenActive(state)){const rows=(state?.screens||[]).filter((s:ScreenRow)=>s.screenType===2);return rows.length>0?'超级屏已启用：'+(rows[0].name||'未命名')+'，可在此退出':'超级屏已启用';}
  return '当前未启用超级屏。进入后电脑会新增一块与当前画面匹配的虚拟显示器。';
}
export function screenTypeLabel(screenType?:number|null):string {
  if(screenType===0){return '物理屏';}
  if(screenType===1){return '虚拟屏';}
  if(screenType===2){return '超级屏';}
  return '';
}
export function dpiScaleText(screen:ScreenRow):string {
  const current=screen?screen.dpiScale?.currentDpi:null;
  if(typeof current==='number'&&Number.isFinite(current)&&current>0){return Math.round(current)+'%';}
  const dpr=screen?screen.dpr:null;
  if(typeof dpr==='number'&&Number.isFinite(dpr)&&dpr>0){return Math.round(dpr*100)+'%';}
  return '';
}
export function uniqueResolutions(screen:ScreenRow):ScreenSize[] {
  const list:ScreenSize[]|undefined=screen?screen.resolutions:undefined;
  const out:ScreenSize[]=[];
  if(!Array.isArray(list)){return out;}
  const seen:Set<string>=new Set<string>();
  for(const item of list){
    if(!item){continue;}
    const w:number=item.width;
    const h:number=item.height;
    if(typeof w!=='number'||typeof h!=='number'){continue;}
    if(!Number.isFinite(w)||!Number.isFinite(h)||w<=0||h<=0||Math.floor(w)!==w||Math.floor(h)!==h){continue;}
    const key:string=w+'x'+h;
    if(seen.has(key)){continue;}
    seen.add(key);
    out.push(item);
  }
  return out;
}
export function screenResolutionCount(screen:ScreenRow):number {
  return uniqueResolutions(screen).length;
}
function positiveInt(value:number|undefined|null):number|null {
  if(typeof value!=='number'||!Number.isFinite(value)){return null;}
  if(value<=0||Math.floor(value)!==value){return null;}
  return value;
}
function isVirtualScreen(screen:ScreenRow|undefined|null):boolean {
  return !!screen&&(screen.screenType===2||screen.screenType===1);
}
function virtualViewportSize(viewport:ScreenSize|null|undefined):ScreenSize|null {
  if(!viewport){return null;}
  if(typeof viewport.width!=='number'||typeof viewport.height!=='number'){return null;}
  if(!Number.isFinite(viewport.width)||!Number.isFinite(viewport.height)){return null;}
  const width=Math.round(viewport.width);
  const height=Math.round(viewport.height);
  if(width<1||height<1||width>32768||height>32768){return null;}
  return {width:width,height:height};
}
export function sortedResolutions(screen:ScreenRow):ScreenSize[] {
  const out:ScreenSize[]=uniqueResolutions(screen);
  out.sort((a:ScreenSize,b:ScreenSize)=>{
    const areaA:number=a.width*a.height;
    const areaB:number=b.width*b.height;
    if(areaA!==areaB){return areaB-areaA;}
    if(a.width!==b.width){return b.width-a.width;}
    return b.height-a.height;
  });
  return out;
}
export function isResolutionSupportedByScreen(screen:ScreenRow,width:number,height:number):boolean {
  const w=positiveInt(width);
  const h=positiveInt(height);
  if(w===null||h===null){return false;}
  return uniqueResolutions(screen).some((item:ScreenSize)=>item.width===w&&item.height===h);
}
export function evaluateFollowLocalDisplay(screen:ScreenRow,localViewport:ScreenSize|null|undefined):FollowLocalEvaluation {
  if(isVirtualScreen(screen)){
    const virtual=virtualViewportSize(localViewport);
    if(!virtual){return {supported:false,reason:'local_size_unknown',message:'尚未获取本机屏幕尺寸，暂无法跟随当前显示屏。'};}
    return {supported:true,width:virtual.width,height:virtual.height,resolutionType:2,message:''};
  }
  const w=localViewport?positiveInt(localViewport.width):null;
  const h=localViewport?positiveInt(localViewport.height):null;
  if(w===null||h===null){return {supported:false,reason:'local_size_unknown',message:'尚未获取本机屏幕尺寸，暂无法跟随当前显示屏。'};}
  if(isResolutionSupportedByScreen(screen,w,h)){return {supported:true,width:w,height:h,resolutionType:2};}
  return {supported:false,reason:'unsupported_physical_resolution',width:w,height:h,message:`当前物理屏不支持此分辨率（${w}x${h}），可改用「超级屏」。`};
}
export function resolutionModeOptions(screen:ScreenRow,localViewport?:ScreenSize|null):DisplayModeOption[] {
  const out:DisplayModeOption[]=[];
  const type=screen?screen.resolutionType:null;
  const current:ScreenSize|null|undefined=screen?screen.currentResolution:null;
  const virtualScreen=isVirtualScreen(screen);
  const virtual=virtualScreen?virtualViewportSize(localViewport):null;
  const localW=virtualScreen?(virtual?virtual.width:null):(localViewport?positiveInt(localViewport.width):null);
  const localH=virtualScreen?(virtual?virtual.height:null):(localViewport?positiveInt(localViewport.height):null);
  const localKnown=localW!==null&&localH!==null;
  let localSupported=false;
  if(localW!==null&&localH!==null){localSupported=virtualScreen||isResolutionSupportedByScreen(screen,localW,localH);}
  out.push({key:'followLocal',label:'跟随当前显示屏',detail:localKnown?(virtualScreen||localSupported?`${localW}x${localH}`:`${localW}x${localH}·可能不支持`):'本机尺寸未知',resolutionType:2,width:localW!==null?localW:undefined,height:localH!==null?localH:undefined,selected:type===2,supported:localSupported});
  out.push({key:'followRemote',label:'跟随被控端',detail:'由电脑决定',resolutionType:3,selected:type===3});
  const presets=sortedResolutions(screen);
  for(const size of presets){
    const matched=!!current&&current.width===size.width&&current.height===size.height;
    const selected=matched&&(type===4||type===null||type===undefined);
    out.push({key:`res${size.width}x${size.height}`,label:`${size.width} × ${size.height}`,detail:selected?'当前':'分辨率',resolutionType:4,width:size.width,height:size.height,selected:selected});
  }
  return out;
}
export function dpiOptions(screen:ScreenRow):DpiOption[] {
  const list:number[]|undefined=screen&&screen.dpiScale?screen.dpiScale.dpis:undefined;
  const current:number|null|undefined=screen&&screen.dpiScale?screen.dpiScale.currentDpi:null;
  const recommended:number|null|undefined=screen&&screen.dpiScale?screen.dpiScale.recommendedDpi:null;
  const out:DpiOption[]=[];
  if(!Array.isArray(list)){return out;}
  const seen:Set<number>=new Set<number>();
  const values:number[]=[];
  for(const item of list){
    const value=positiveInt(item);
    if(value===null||value>10000){continue;}
    if(seen.has(value)){continue;}
    seen.add(value);
    values.push(value);
  }
  values.sort((a:number,b:number)=>a-b);
  for(const value of values){
    const isRecommended=typeof recommended==='number'&&recommended===value;
    out.push({value:value,label:value+'%'+(isRecommended?'（推荐）':''),recommended:isRecommended,selected:typeof current==='number'&&current===value});
  }
  return out;
}
export function hasDisplayResolutionOptions(screen:ScreenRow|undefined):boolean {
  if(!screen){return false;}
  return uniqueResolutions(screen).length>0;
}
export function hasDisplayDpiOptions(screen:ScreenRow|undefined):boolean {
  if(!screen||!screen.dpiScale){return false;}
  return dpiOptions(screen).length>0;
}
export function validateDisplayModeRequest(req:DisplayModeRequestPayload):string|null {
  if(!req){return 'invalid_display_mode_request';}
  const id=req.screenId;
  if(typeof id!=='number'||!Number.isFinite(id)||Math.floor(id)!==id){return 'invalid_screen_id';}
  if(id<0||id===-2||id>2147483647){return 'invalid_screen_id';}
  const type=req.resolutionType;
  const hasType=type!==undefined&&type!==null;
  if(hasType){
    if(typeof type!=='number'||!Number.isFinite(type)||Math.floor(type)!==type){return 'invalid_resolution_type';}
    if(type!==2&&type!==3&&type!==4){return 'invalid_resolution_type';}
  }
  const hasW=req.width!==undefined&&req.width!==null;
  const hasH=req.height!==undefined&&req.height!==null;
  const hasDpi=req.dpiScale!==undefined&&req.dpiScale!==null;
  if(!hasType&&!hasW&&!hasH&&!hasDpi){return 'empty_display_mode_request';}
  if(hasW||hasH||type===4){
    const w=hasW?positiveInt(req.width):null;
    const h=hasH?positiveInt(req.height):null;
    if(w===null||w>32768){return 'invalid_resolution_width';}
    if(h===null||h>32768){return 'invalid_resolution_height';}
  }
  if(hasDpi){
    const dpi=positiveInt(req.dpiScale);
    if(dpi===null||dpi>10000){return 'invalid_dpi_scale';}
  }
  return null;
}
export function screenMetaText(screen:ScreenRow):string {
  const parts:string[]=[];
  const current:ScreenSize|null|undefined=screen?screen.currentResolution:null;
  const native:ScreenSize|null|undefined=screen?screen.native:null;
  let w=0;
  let h=0;
  if(current&&Number.isFinite(current.width)&&Number.isFinite(current.height)&&current.width>0&&current.height>0){w=current.width;h=current.height;}
  else if(native&&Number.isFinite(native.width)&&Number.isFinite(native.height)&&native.width>0&&native.height>0){w=native.width;h=native.height;}
  if(w>0&&h>0){parts.push(`${w} × ${h}`);}
  if(w>0&&h>0&&h>w){parts.push('竖屏');}
  const type=screenTypeLabel(screen?screen.screenType:null);
  if(type){parts.push(type);}
  if(screen&&screen.primary){parts.push('主屏幕');}
  const dpi=dpiScaleText(screen);
  if(dpi){parts.push(dpi);}
  const count=screen?screenResolutionCount(screen):0;
  if(count>0){parts.push(count+' 档分辨率');}
  return parts.join(' · ');
}
