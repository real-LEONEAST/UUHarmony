import { DisplayOption, RemoteDisplayControls } from './RemoteDisplayControls';
import {
  activeScreen, dpiOptions, dpiScaleText, DisplayModeOption, DisplayState, DpiOption,
  hasDisplayDpiOptions, hasDisplayResolutionOptions, resolutionModeOptions, screenMetaText,
  ScreenRow, ScreenSize, superScreenActive, superScreenStatus
} from './DisplayModel';
import { UiColor, UiFont, UiOptionRow, UiPageHeader, UiSpace, UiToggleRow, uiPalette } from './UiFoundation';
import { RemoteSystemAction } from './RemoteSystemAction';
import { preferences } from '@kit.ArkData';
import { APP_STORE, PinnedApp, readPinnedApps } from './AppCatalog';
import { TouchMode } from './MobileTouch';
import { inputModeLabel } from './RemoteInteractionModel';
import {
  InputModeGroup, canChangePanelInput, canChoosePanelMode, canTogglePanelMapping,
  displayedInputGroup, operationsParent, showPanelCameraToggle, supportsPanelMapping, tabletModeHint
} from './RemoteInputPanelModel';
import { PrivacyChoice,privacyWallpaperApi } from './PrivacyWallpapers';
import { PortMappingPanel } from './PortMapping';
import { virtualMousePlateOpacity } from './VirtualMouseControls';

@Component
struct InputPanelChoice {
  @Prop title: string = '';
  @Prop controlId: string = '';
  @Prop selected: boolean = false;
  @Prop segment: boolean = false;
  @Prop available: boolean = true;
  @Prop hint: string = '';
  onSelect: () => void = () => {};

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 6 }) {
        if (!this.segment) {
          // The whole button handles selection. The dot only reflects the viewer's confirmed mode.
          Radio({ value: this.controlId, group: 'remoteInputMode', indicatorType: RadioIndicatorType.DOT })
            .checked(this.selected).width(16).height(16).margin(0)
            .radioStyle({ checkedBackgroundColor: UiColor.primary, indicatorColor: UiColor.primary,
              uncheckedBorderColor: UiColor.secondary })
            .hitTestBehavior(HitTestMode.None).focusable(false).accessibilityLevel('no')
        }
        Text(this.title).fontSize(UiFont.bodySm).fontWeight(FontWeight.Medium)
          .fontColor(this.selected ? (this.segment ? UiColor.onPrimary : UiColor.primary) : UiColor.text)
          .layoutWeight(1).textAlign(TextAlign.Center)
      }.width('100%')
    }.id(this.controlId).accessibilityText(this.title)
      .layoutWeight(1).height('auto').constraintSize({ minHeight: 40 })
      .padding({ left: UiSpace.gapSm, right: UiSpace.gapSm, top: 5, bottom: 5 }).borderRadius(UiSpace.chipRadius)
      .backgroundColor(this.selected ? (this.segment ? UiColor.primary : UiColor.primarySoft) : Color.Transparent)
      .accessibilityRole(this.segment ? AccessibilityRoleType.BUTTON : AccessibilityRoleType.RADIO)
      .accessibilitySelected(this.selected)
      .accessibilityDescription(this.hint)
      .enabled(this.available).opacity(this.available ? 1 : 0.5)
      .onClick(() => { if (this.available) { this.onSelect(); } })
  }
}

@Component
export struct BitrateSlider {
  @Prop mbps:number=20;
  @Prop custom:boolean=false;
  @State private preview:number=0;
  onCommit:(rate:number)=>void=()=>{};

  build(){
    Column({space:4}){
      Row(){
        Text('自定义码率').fontSize(UiFont.bodySm).fontColor(this.custom?UiColor.primary:UiColor.text).layoutWeight(1)
        Text(!this.preview&&!this.mbps?'自动':(this.preview||this.mbps)+' Mbps').fontSize(UiFont.item).fontWeight(FontWeight.Medium).fontColor(UiColor.primary)
      }.width('100%')
      Slider({value:this.preview||this.mbps||20,min:1,max:500,step:1}).width('100%').id('customBitrate').selectedColor(UiColor.primary)
        .accessibilityText('自定义码率，单位兆比特每秒')
        .onChange((value:number,mode:SliderChangeMode)=>{
          const rate=Math.round(value);
          if(mode===SliderChangeMode.End||mode===SliderChangeMode.Click){this.preview=0;this.onCommit(rate);}
          else{this.preview=rate;}
        })
      Text((this.preview||this.mbps)>100?'超过 100 Mbps，网络波动时容易卡顿':'1–500 Mbps · 拖动后松手应用，实际码率随画面变化').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
    }.width('100%').padding({top:6,bottom:6})
  }
}

// Presentation only. The parent owns preferences, input gates and the live Surface.
@Component
export struct RemoteOperationsPanel {
  @Prop desktopControls:boolean=false;
  @Prop maxPanelHeight:number=0;
  private pcShrinkWrap():boolean { return this.desktopControls && this.maxPanelHeight > 0; }
  private pcBodyMaxHeight():number {
    const pad = this.compact ? 10 : 16;
    return Math.max(120, this.maxPanelHeight - pad * 2 - 44 - 10);
  }
  @State private browsedInputGroup:InputModeGroup|undefined=undefined;
  onOrientation:(value:number)=>void=()=>{};
  @Prop @Watch('securityChanged') securityReady:boolean=false;
  @Prop autoLockSupported:boolean=false;
  @Prop autoLockText:string='电脑状态未知';
  @Prop secureStateText:string='电脑锁定状态未知';
  @Prop unlockHint:string='尚未收到电脑的解锁能力';
  @Prop unlockAvailable:boolean=false;
  @Prop unlockEnrolled:boolean=false;
  @Prop unlockReenrollmentRequired:boolean=false;
  @Prop unlockEnabled:boolean=false;
  @Prop unlockBusy:boolean=false;
  @Prop unlockTogglePending:boolean=false;
  @Prop unlockToggleFailure:string='';
  @State private unlockEditing:boolean=false;
  @State private unlockPassword:string='';
  onUnlock:(action:string,password:string)=>void=()=>{};
  aboutToDisappear():void{this.unlockPassword='';this.unlockEditing=false;this.privacyRevision++;}
  private securityChanged():void{if(!this.securityReady){this.unlockPassword='';this.unlockEditing=false;}}

  @Prop actualVideo:string='实际收到尺寸未知 · 渲染帧率未知';
  @Prop harmonyDesktop:boolean=false;
  @Prop privacySupport:number=0;
  @Prop privacyOwned:boolean=false;
  @Prop privacyCurrent:number=0;
  @Prop privacyText:string='远端状态未知';
  @State private privacyChoices:PrivacyChoice[]=[];
  @State private privacyLoading:boolean=false;
  @State private privacyWallpaperHint:string='';
  onPrivacy:(mode:number)=>void=()=>{};
  @Prop thumbnailPending:boolean=false;
  @Prop thumbnailHint:string='';
  onThumbnail:()=>void=()=>{};
  onTerminal:()=>void=()=>{};
  @Prop systemActionPending:boolean=false;
  @Prop systemActionText:string='需要当前授权会话';
  onSystemAction:(kind:RemoteSystemAction)=>void=()=>{};
  @Prop desktopName:string='远程桌面';
  @Prop deviceKey:string='';
  @Prop portMappingAvailable:boolean=false;
  @State private pinned:PinnedApp[]=[];
  @State private pinnedHint:string='';
  onPinned:(id:string)=>void=()=>{};
  @Prop mode:TouchMode=TouchMode.Direct;
  @Prop touchSupport:number=0;
  @Prop mouseSize:number=1; @Prop mouseOpacity:number=0.8;
  onMouseAppearance:(size:number,opacity:number,commit:boolean)=>void=()=>{};
  onMousePosition:(dx:number,dy:number)=>void=()=>{};
  @Prop speed:number=1;
  @Prop railDelay:number=0;
  onRailDelay:(seconds:number)=>void=()=>{};
  @Prop externalKeyboard:boolean=false;
  @Prop gamepadEnabled:boolean=false;
  onGamepad:()=>void=()=>{};
  @Prop micActive:boolean=false;
  @Prop micText:string='麦克风未开启';
  onMicrophone:()=>void=()=>{};
  @Prop viewOnly:boolean=false;
  @Prop watch:boolean=false;
  @Prop ready:boolean=false;
  @Prop inputReady:boolean=true;
  @Prop landscape:boolean=false;
  @Prop statusText:string='正在连接';
  @Prop statusTone:string='paused';
  @Prop preferenceHint:string='';
  @Prop compact:boolean=false;
  onMode:(mode:TouchMode)=>void=()=>{};
  onSpeed:(value:number,commit:boolean)=>void=()=>{};
  onExternalKeyboard:()=>void=()=>{};
  onViewport:()=>void=()=>{};
  onResetView:()=>void=()=>{};
  onWatch:()=>void=()=>{};
  onResume:()=>void=()=>{};
  onKeyboard: (entry: 'batch' | 'virtual') => void = () => {};
  onVirtualKeys:()=>void=()=>{};
  onVirtualManage:()=>void=()=>{};
  onVirtualEdit:()=>void=()=>{};
  @Prop virtualPlanName:string='官方默认';
  @Prop virtualPlanUsable:boolean=true;
  @Prop cameraAvailable:boolean=false;@Prop cameraActive:boolean=false;
  onCameraMode:()=>void=()=>{};
  @Prop virtualKeysOn:boolean=false;
  @Prop orientationChoice:number=0;
  onQuality:()=>void=()=>{};
  onSound:()=>void=()=>{};
  onClipboard:()=>void=()=>{};
  onFiles:()=>void=()=>{};
  onRelease:()=>void=()=>{};
  onClose:()=>void=()=>{};
  onDisconnect:()=>void=()=>{};
  private contentScroller:Scroller=new Scroller();

  @Prop actualCodec:number=0;
  @Prop codecPreference:number=0;
  onCodecPreference:(value:number)=>void=()=>{};
  @Prop multiMode:boolean=false;
  @Prop singleModeAvailable:boolean=false;
  @Prop multiModeAvailable:boolean=false;
  @Prop remoteFullscreen:boolean=false;
  onToggleFullscreen:()=>void=()=>{};
  onSingleMode:()=>void=()=>{};
  onMultiMode:()=>void=()=>{};
  @Prop initialPage:string='ops';
  @Prop display:DisplayState|undefined=undefined;
  @Prop displayModeBusy:boolean=false;
  @Prop displayModeStatus:string='';
  @Prop displayModeAvailable:boolean=false;
  @Prop superScreenBusy:boolean=false;
  @Prop superScreenText:string='';
  @Prop superScreenAvailable:boolean=false;
  @Prop screenSwitchAvailable:boolean=false;
  @Prop monitorStatus:string='';
  @Prop localViewport:ScreenSize|undefined=undefined;
  onSwitchScreen:(id:number)=>void=()=>{};
  onChooseResolution:(screen:ScreenRow,option:DisplayModeOption)=>void=()=>{};
  onChooseDpi:(screen:ScreenRow,option:DpiOption)=>void=()=>{};
  onConfirmSuperScreen:(enter:boolean)=>void=()=>{};
  @Prop quality:number=5;
  @Prop bitrateMbps:number=20;
  onBitrate:(rate:number)=>void=()=>{};
  @Prop chroma:number=1;
  onChroma:(value:number)=>void=()=>{};
  @Prop fps:number=0;
  @Prop fpsStatus:string='';
  @Prop maxFps:number=30;
  onQualityChoice:(value:number,label:string)=>void=()=>{};
  onFpsChoice:(value:number)=>void=()=>{};
  @Prop locked:boolean=false;
  @Prop hostMuted:boolean=false;
  @Prop network:string='等待采样';
  @Prop connectionMethod:string='未知';
  @Prop transportProtocol:string='未知';
  onLock:()=>void=()=>{};
  onMute:()=>void=()=>{};
  onDesktop:()=>void=()=>{};
  onWindows:()=>void=()=>{};
  @Link @Watch('routeChanged') route:string;
  private scrollMounted: boolean = false;
  private routeChanged(): void {
    this.unlockPassword = '';
    this.unlockEditing = false;
    if (this.scrollMounted && this.route !== 'port_mapping') {
      this.contentScroller.scrollTo({ xOffset: 0, yOffset: 0 });
    }
  }
  private privacyRevision:number=0;
  private async loadPrivacyWallpapers():Promise<void>{
    if(this.privacyLoading){return;}const revision=++this.privacyRevision;this.privacyLoading=true;
    try{const reply=await privacyWallpaperApi('list');if(revision===this.privacyRevision&&this.route==='privacy'){this.privacyChoices=reply.choices;this.privacyWallpaperHint=reply.message;}}
    finally{if(revision===this.privacyRevision){this.privacyLoading=false;}}
  }
  private openPrivacy(): void {
    this.privacyChoices = [];
    this.privacyWallpaperHint = '正在读取电脑的隐私壁纸…';
    this.open('privacy');
  }
  private async usePrivacyWallpaper(choice:PrivacyChoice):Promise<void>{
    if(this.privacyLoading||!this.securityReady){return;}const revision=++this.privacyRevision;this.privacyLoading=true;
    try{const reply=await privacyWallpaperApi('select',choice);if(revision===this.privacyRevision&&this.route==='privacy'){this.privacyWallpaperHint=reply.message;if(reply.message==='壁纸设置已保存，正在通知电脑更新'){this.privacyChoices=this.privacyChoices.map((item:PrivacyChoice):PrivacyChoice=>({key:item.key,type:item.type,presetId:item.presetId,title:item.title,url:item.url,selected:item.key===choice.key}));this.onPrivacy(2);}}}
    finally{if(revision===this.privacyRevision){this.privacyLoading=false;}}
  }
  aboutToAppear():void {
    if (this.initialPage === 'privacy') { this.openPrivacy(); }
    else { this.route = this.initialPage; }
  }
  private open(page:string):void {this.route=page;}
  private back():void {this.open(operationsParent(this.route));}
  private openApps():void {
    this.pinned=[];this.pinnedHint='可在设备详情的「快速启动」中添加这台电脑的应用。';
    try{
      const store=preferences.getPreferencesSync(this.getUIContext().getHostContext()!,{name:APP_STORE});
      this.pinned=readPinnedApps(store,this.deviceKey);
    }catch(_){this.pinnedHint='快捷方式读取失败，请返回后重试。';}
    this.open('apps');
  }
  private crumbLabel():string {
    const parent:string=operationsParent(this.route);
    if(parent==='ops'){return '';}
    const label:string=parent==='display'?'显示':parent==='security'?'安全':parent==='external'?'外设':parent==='more'?'更多':'';
    return label.length>0?label+' ›':'';
  }
  private title():string {
    if(this.route==='bitrate'){return '自定义码率';}
    if(this.route==='resolution'){return '分辨率';}
    if(this.route==='dpi'){return '缩放';}
    if(this.route==='key_mapping'){return '按键映射';}
    return this.route==='port_mapping'?'端口映射':this.route==='privacy'?(this.harmonyDesktop?'隐私屏保':'防窥模式与壁纸'):this.route==='display'?'显示':this.route==='security'?'安全':this.route==='external'?'外设':this.route==='more'?'更多':this.route==='shortcuts'?'系统快捷操作':this.route==='power'?'设备控制':this.route==='hardware'?'外接键盘':this.route==='mouse'?'鼠标':this.route==='net'?'网络状态':'操作';
  }
  private screenKey(screen:ScreenRow):string {
    const cur=screen.currentResolution;
    const dpi=screen.dpiScale;
    return screen.id+'|'+(screen.name||'')+'|'+(cur?cur.width+'x'+cur.height:screen.native.width+'x'+screen.native.height)+'|'+(screen.resolutionType??-1)+'|'+(dpi?.currentDpi??-1)+'|'+(dpi?.recommendedDpi??-1)+'|'+(screen.screenType??-1)+'|'+(this.display?.selectedScreen===screen.id?'1':'0');
  }
  private currentScreenRows():ScreenRow[] {
    const screen=activeScreen(this.display);
    return screen?[screen]:[];
  }
  private resolutionValue(screen:ScreenRow):string {
    if(screen.resolutionType===2){return '跟随当前显示屏';}
    if(screen.resolutionType===3){return '跟随被控端';}
    const size=screen.currentResolution;
    if(size&&size.width>0&&size.height>0){return size.width+'×'+size.height;}
    return '未报告';
  }
  private dpiValue(screen:ScreenRow):string {
    const text=dpiScaleText(screen);
    return text.length>0?text:'未报告';
  }
  private resolutionHint(screen:ScreenRow):string {
    return hasDisplayResolutionOptions(screen)?'':'电脑未报告可切换的分辨率。';
  }
  private dpiHint(screen:ScreenRow):string {
    return hasDisplayDpiOptions(screen)?'':'电脑未报告可用的缩放选项。';
  }
  private selectScreen(screen:ScreenRow):void {
    if(this.display?.selectedScreen!==screen.id){this.onSwitchScreen(screen.id);}
  }
  private superStatusText():string {
    if(this.superScreenBusy){return '正在发送超级屏请求…';}
    if(this.display&&this.display.superScreen&&this.display.superScreen.state!=='pending'){
      return superScreenStatus(this.display);
    }
    if(this.superScreenText.length>0){return this.superScreenText;}
    if(!this.display||!this.display.inventoryReceived){return '电脑未报告可用显示器能力，无法使用超级屏。';}
    if(this.multiMode){return '独立窗口模式暂不支持超级屏。';}
    return superScreenStatus(this.display);
  }
  private inputControlsAllowed(): boolean {
    return canChangePanelInput(this.ready && this.inputReady, this.watch, this.viewOnly);
  }
  private inputGroup(): InputModeGroup {
    return displayedInputGroup(this.mode, this.browsedInputGroup);
  }
  private browseInputGroup(group: InputModeGroup): void {
    this.browsedInputGroup = group;
  }
  private modeAvailable(mode: TouchMode): boolean {
    return canChoosePanelMode(mode, this.inputControlsAllowed(), this.touchSupport, this.multiMode);
  }
  private selectInputMode(mode: TouchMode): void {
    if (this.modeAvailable(mode)) { this.onMode(mode); }
  }
  private requestWatchAction(resume: boolean): void {
    if (!this.ready || resume !== (this.watch || this.viewOnly)) { return; }
    if (resume) { this.onResume(); } else { this.onWatch(); }
  }
  private mappingToggleAllowed(): boolean {
    return canTogglePanelMapping(this.inputControlsAllowed(), this.virtualKeysOn,
      this.landscape, this.virtualPlanUsable, this.mode);
  }
  private mappingHint(): string {
    if (!this.virtualPlanUsable && !this.virtualKeysOn) { return '当前方案无法启用，请切换方案。'; }
    if (!this.landscape) { return '横屏后可使用映射按键。'; }
    if (!this.virtualKeysOn && !supportsPanelMapping(this.mode)) { return '请先选择触控板或直接触控。'; }
    return '';
  }
  private toggleMapping(): void {
    if (this.mappingToggleAllowed()) { this.onVirtualKeys(); }
  }
  private toggleCamera(): void {
    if (this.inputControlsAllowed() && showPanelCameraToggle(this.virtualKeysOn, this.cameraAvailable)) {
      this.onCameraMode();
    }
  }
  private actionSelected(key: string): boolean {
    if (key.startsWith('privacyWallpaper_')) {
      return this.privacyChoices.some((item: PrivacyChoice) => item.selected && key === 'privacyWallpaper_' + item.key);
    }
    return false;
  }
  private dangerAction(key: string): boolean {
    return key === 'windowsUnlockDelete' || key === 'rebootNow' || key === 'shutdownNow';
  }
  private actionTitle(key: string, title: string): string {
    return key==='windowsUnlockEnroll'?(this.unlockReenrollmentRequired?'为当前电脑重新设置密码':this.unlockEnrolled?'更新 Windows 账户密码':'设置 Windows 账户密码'):
      key==='viewportToggle'?(this.viewOnly?'结束本地缩放':'本地缩放'):
      key==='windowsUnlockToggle'?(this.unlockTogglePending?'正在更新…':this.unlockEnabled?'关闭自动解锁':'开启自动解锁'):
      key==='microphoneToggle'?(this.micActive?'关闭麦克风回传':'开启麦克风回传'):title;
  }
  private actionDetail(key: string, description: string): string {
    return key==='windowsUnlockToggle'?(this.unlockTogglePending?'正在保存设置':this.unlockToggleFailure?(this.unlockToggleFailure==='enable'?'开启':'关闭')+'未完成，当前为'+(this.unlockEnabled?'开启':'关闭'):this.unlockEnabled?'已开启':'已关闭'):
      key==='autoLockToggle'?this.autoLockText:
      key==='hostMuteToggle'?(this.hostMuted?'本地选择：开启':'本地选择：关闭'):
      key==='openHardware'?(this.externalKeyboard?'直控已开启':'直控已关闭'):
      key==='microphoneToggle'?this.micText:
      key==='securityPrivacy'?this.privacyText:
      key==='saveDesktopThumbnail'?this.thumbnailHint:
      key==='privacyWallpaperRefresh'?(this.privacyLoading?'正在读取…':(this.harmonyDesktop?'读取 UU 的 15 款隐私屏保':'读取 UU 保存的预设和自定义壁纸')):
      key==='openPrivacy'?(this.privacyCurrent===1?'已关闭':this.privacyCurrent===2?(this.harmonyDesktop?'隐私屏保':'隐私壁纸'):this.privacyCurrent===3?(this.harmonyDesktop?'隐私屏保':'关闭物理屏幕'):'等待电脑状态'):description;
  }
  private privacyLabel(): string {
    return this.privacyCurrent === 1 ? '已关闭' : this.privacyCurrent === 2 ? (this.harmonyDesktop?'隐私屏保':'隐私壁纸') :
      this.privacyCurrent === 3 ? (this.harmonyDesktop ? '隐私屏保' : '关闭物理显示器') : '等待电脑状态';
  }
  private actionTitleColor(key: string): ResourceColor {
    if (this.dangerAction(key)) { return UiColor.error; }
    return this.actionSelected(key) ? UiColor.onPrimary : UiColor.text;
  }
  private actionDetailColor(key: string): ResourceColor {
    return this.actionSelected(key) ? UiColor.onPrimary : UiColor.secondary;
  }
  @Builder
  orientationButton(label:string,key:string,value:number){
    Button({type:ButtonType.Normal}){
      Text(label).fontSize(UiFont.caption).minFontSize(10).maxFontSize(UiFont.caption).maxLines(2).textAlign(TextAlign.Center)
        .fontColor(this.orientationChoice===value?UiColor.onPrimary:UiColor.text)
    }.id(key).layoutWeight(1).aspectRatio(1).borderRadius(UiSpace.chipRadius).padding(2)
      .backgroundColor(this.orientationChoice===value?UiColor.primary:UiColor.neutralSoft)
      .accessibilityText(label.replace('\n','')).accessibilitySelected(this.orientationChoice===value)
      .onClick(()=>this.onOrientation(value))
  }
  @Builder
  section(title:string){Text(title).fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%').margin({top:10,bottom:3})}
  @Builder
  action(title:string,description:string,key:string,available:boolean,callback:()=>void){
    Button({type:ButtonType.Normal}){
      Row({space:10}){
        Column({space:4}){
          Text(this.actionTitle(key,title)).fontSize(UiFont.item).fontColor(this.actionTitleColor(key)).width('100%')
          if(key==='windowsUnlockToggle'||key==='autoLockToggle'||key==='hostMuteToggle'||key==='openHardware'||
            key==='microphoneToggle'||key==='securityPrivacy'||key==='openPrivacy'||
            key==='saveDesktopThumbnail'||key==='privacyWallpaperRefresh'||description.length>0){
            Text(this.actionDetail(key,description)).fontSize(UiFont.captionSm).fontColor(this.actionDetailColor(key)).width('100%')
          }
        }.layoutWeight(1)
        if (!key.startsWith('privacyWallpaper_')) {
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(UiFont.bodySm).fontColor([UiColor.secondary]).accessibilityLevel('no')
        }
      }.width('100%')
    }.id(key).width('100%').height('auto').constraintSize({minHeight:50}).padding(UiSpace.gap).borderRadius(UiSpace.controlRadius)
      .backgroundColor(this.dangerAction(key) ? UiColor.errorSoft : this.actionSelected(key) ? UiColor.primary : UiColor.neutralSoft)
      .accessibilityText(this.actionTitle(key,title)).accessibilityDescription(this.actionDetail(key,description))
      .accessibilitySelected(this.actionSelected(key))
      .enabled(key.startsWith('privacyWallpaper_')?this.securityReady&&!this.privacyLoading&&this.privacySupport>0:key==='privacyWallpaperRefresh'?this.securityReady&&!this.privacyLoading:key==='saveDesktopThumbnail'?this.ready&&!this.thumbnailPending:key==='windowsUnlockEnroll'?this.securityReady&&this.unlockAvailable&&!this.unlockBusy:key==='windowsUnlockDelete'||key==='windowsUnlockToggle'?this.securityReady&&!this.unlockBusy:key==='autoLockToggle'?this.securityReady&&this.autoLockSupported:key==='hostMuteToggle'?this.ready:key==='microphoneToggle'?this.micActive||(this.ready&&!this.watch):key==='viewportToggle'?this.ready&&!this.watch:key==='openMonitors'||key==='openFiles'||key==='openClipboard'||key==='openSound'?this.ready:key==='openQuality'?this.ready&&!this.multiMode:key==='lockNow'||key==='rebootNow'||key==='shutdownNow'?this.securityReady&&!this.systemActionPending:key==='openTerminal'?this.ready:key==='shortcutDesktop'||key==='shortcutWindows'?this.inputControlsAllowed():available).onClick(callback)
  }
  @Builder
  privacyChoice(title:string,description:string,key:string,mode:number){
    UiOptionRow({ title: title, detail: description, controlId: key, selected: this.privacyCurrent === mode, minHeight: 50,
      available: this.securityReady&&!this.systemActionPending&&(mode===1?(this.privacySupport>0||this.privacyOwned):mode===2?this.privacySupport>0:this.privacySupport===2),
      onSelect: () => this.onPrivacy(mode) })
  }
  @Builder
  unavailable(title:string,hint:string){
    Row(){Text(title).fontSize(UiFont.bodySm).fontColor(UiColor.secondary).layoutWeight(1);Text(hint).fontSize(UiFont.label).fontColor(UiColor.secondary)}.width('100%').padding(13).borderRadius(UiSpace.controlRadius).backgroundColor(UiColor.neutralSoft).accessibilityText(title+'，'+hint)
  }
  @Builder
  watchButton(resume: boolean) {
    this.quickAction(resume ? '恢复操作' : '仅观看', resume ? $r('sys.symbol.hand_tap') : $r('sys.symbol.eye'),
      resume ? 'panelResumeInput' : 'panelWatchToggle', () => this.requestWatchAction(resume))
  }
  @Builder
  quickAction(title: string, icon: Resource, key: string, callback: () => void) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 4 }) {
        SymbolGlyph(icon).fontSize(UiFont.section).fontColor([key === 'panelExit' ? UiColor.error :
          key === 'panelResumeInput' ? UiColor.primary : UiColor.text]).accessibilityLevel('no')
        Text(title).fontSize(UiFont.captionSm).textAlign(TextAlign.Center).width('100%')
          .fontColor(key === 'panelExit' ? UiColor.error : key === 'panelResumeInput' ? UiColor.primary : UiColor.text)
      }.width('100%')
    }.id(key).accessibilityText(title).layoutWeight(1).height('auto').constraintSize({ minHeight: 54 })
      .padding({ top: 6, bottom: 6, left: 2, right: 2 }).borderRadius(UiSpace.controlRadius)
      .backgroundColor(key === 'panelExit' ? UiColor.errorSoft : key === 'panelResumeInput' ? UiColor.primarySoft : UiColor.neutralSoft)
      .enabled(key === 'panelZoom' || key === 'openBatchInput' ? this.inputControlsAllowed() : key === 'panelExit' || this.ready)
      .onClick(callback)
  }
  @Builder
  category(title: string, icon: Resource, key: string, page: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: UiSpace.gap }) {
        SymbolGlyph(icon).fontSize(UiFont.heading).fontColor([UiColor.text]).accessibilityLevel('no')
        Text(title).fontSize(UiFont.item).fontColor(UiColor.text).layoutWeight(1)
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(UiFont.bodySm).fontColor([UiColor.secondary]).accessibilityLevel('no')
      }.width('100%')
    }.id(key).accessibilityText(title).width('100%').height('auto').constraintSize({ minHeight: 44 })
      .padding({ left: 14, right: UiSpace.gap, top: 6, bottom: 6 }).borderRadius(UiSpace.chipRadius)
      .backgroundColor(Color.Transparent).onClick(() => this.open(page))
  }
  @Builder
  modeRows() {
    Column() {
      Row({ space: 8 }) {
        InputPanelChoice({ title: '屏幕触控', controlId: 'inputGroupTouch', segment: true,
          selected: this.inputGroup() === InputModeGroup.Touch,
          onSelect: () => this.browseInputGroup(InputModeGroup.Touch) })
        InputPanelChoice({ title: '鼠标操作', controlId: 'inputGroupMouse', segment: true,
          selected: this.inputGroup() === InputModeGroup.Mouse,
          onSelect: () => this.browseInputGroup(InputModeGroup.Mouse) })
      }.width('100%').padding(3).borderRadius(UiSpace.controlRadius)
      Row({ space: 8 }) {
        if (this.inputGroup() === InputModeGroup.Mouse) {
          this.modeChoice(TouchMode.Trackpad, 'touchModeTrackpad', '')
          this.modeChoice(TouchMode.VirtualMouse, 'touchModeVirtualMouse', '')
        } else {
          this.modeChoice(TouchMode.Direct, 'touchModeDirect', '')
          this.modeChoice(TouchMode.Tablet, 'touchModeTablet', tabletModeHint(this.touchSupport, this.multiMode))
        }
      }.width('100%')
    }.width('100%').padding(4).borderRadius(UiSpace.buttonRadius).backgroundColor(UiColor.neutralSoft)
    if (this.inputGroup() === InputModeGroup.Touch && tabletModeHint(this.touchSupport, this.multiMode).length > 0) {
      Text(tabletModeHint(this.touchSupport, this.multiMode)).id('tabletModeHint')
        .fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
    }
  }
  @Builder
  modeChoice(mode: TouchMode, key: string, hint: string) {
    InputPanelChoice({ title: inputModeLabel(mode), controlId: key, selected: this.mode === mode,
      available: this.modeAvailable(mode), hint: hint, onSelect: () => this.selectInputMode(mode) })
  }
  @Builder
  keyMappingEntry() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        Column({ space: 4 }) {
          Text('按键映射').fontSize(UiFont.item).fontColor(UiColor.text).width('100%')
          Text(this.virtualPlanName + (this.virtualKeysOn ? ' · 已启用' : ' · 未启用'))
            .fontSize(UiFont.captionSm).fontColor(UiColor.secondary).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }.layoutWeight(1)
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(UiFont.caption).fontColor([UiColor.secondary])
          .accessibilityLevel('no')
      }.width('100%')
    }.id('openKeyMapping').width('100%').height('auto').constraintSize({ minHeight: 50 })
      .padding(UiSpace.gap).borderRadius(UiSpace.controlRadius).backgroundColor(UiColor.neutralSoft)
      .accessibilityText('按键映射')
      .accessibilityDescription(this.virtualPlanName + (this.virtualKeysOn ? '，已启用' : '，未启用'))
      .onClick(() => this.open('key_mapping'))
  }
  @Builder
  keyMapping() {
    Column({ space: UiSpace.gapSm }) {
      Column({ space: UiSpace.gapSm }) {
        Row({ space: UiSpace.gapSm }) {
          Column({ space: 3 }) {
            Text('按键映射').fontSize(UiFont.item).fontWeight(FontWeight.Medium).fontColor(UiColor.text).width('100%')
            Text(this.virtualKeysOn ? '已启用 · 触控叠加层生效' : '未启用 · 请在下方开启')
              .fontSize(UiFont.captionSm).fontColor(this.virtualKeysOn ? UiColor.success : UiColor.secondary)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          }.layoutWeight(1)
          Text(this.landscape ? '横屏' : '需横屏').fontSize(UiFont.label)
            .fontColor(this.landscape ? UiColor.secondary : UiColor.warning)
            .padding({ left: UiSpace.gapSm, right: UiSpace.gapSm, top: 3, bottom: 3 })
            .backgroundColor(this.landscape ? UiColor.neutralSoft : UiColor.warningSoft).borderRadius(UiSpace.chipRadius)
        }.width('100%')
        UiToggleRow({ title: '启用按键映射', hint: this.mappingHint(), controlId: 'virtualKeysToggle',
          checked: this.virtualKeysOn, available: this.mappingToggleAllowed(), onToggle: () => this.toggleMapping() })
        Divider().color(UiColor.divider).strokeWidth(1)
        Row({ space: 10 }) {
          Column({ space: 3 }) {
            Text('当前方案').fontSize(UiFont.label).fontColor(UiColor.secondary).width('100%')
            Text(this.virtualPlanName).id('virtualCurrentPlan').fontSize(UiFont.item).fontColor(UiColor.text)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            Text(this.virtualPlanUsable ? (this.cameraAvailable ? '方案可用 · 含视角控制' : '方案可用 · 未配置视角')
              : '方案不可用，请切换方案')
              .fontSize(UiFont.label).fontColor(this.virtualPlanUsable ? UiColor.secondary : UiColor.warning)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          }.layoutWeight(1)
          Button('切换', { type: ButtonType.Normal }).id('virtualKeysManage').accessibilityText('切换操控方案')
            .height(36).fontSize(UiFont.caption).padding({ left: 14, right: 14 })
            .borderRadius(UiSpace.chipRadius).clip(true).fontColor(UiColor.primary).backgroundColor(UiColor.primarySoft)
            .accessibilityDescription('打开方案库，切换当前操控方案').onClick(this.onVirtualManage)
        }.width('100%')
        Row({ space: UiSpace.gapSm }) {
          Button('编辑方案', { type: ButtonType.Normal }).id('virtualKeysEdit').accessibilityText('编辑操控方案').layoutWeight(1).height(40)
            .fontSize(UiFont.caption).fontColor(this.landscape ? UiColor.text : UiColor.secondary)
            .borderRadius(UiSpace.chipRadius).clip(true)
            .backgroundColor(this.landscape ? UiColor.surface : UiColor.neutralSoft)
            .enabled(this.landscape)
            .accessibilityDescription(this.landscape ? '编辑当前方案布局' : '横屏后可编辑方案布局')
            .onClick(this.onVirtualEdit)
          if (showPanelCameraToggle(this.virtualKeysOn, this.cameraAvailable)) {
            Button(this.cameraActive ? '视角已开' : '视角设置', { type: ButtonType.Normal }).id('virtualCameraToggle')
              .accessibilityText(this.cameraActive ? '切回指针操作' : '切换视角控制')
              .layoutWeight(1).height(40).fontSize(UiFont.caption)
              .fontColor(this.cameraActive ? UiColor.onPrimary : UiColor.text)
              .borderRadius(UiSpace.chipRadius).clip(true)
              .backgroundColor(this.cameraActive ? UiColor.primary : UiColor.surface)
              .enabled(this.inputControlsAllowed())
              .accessibilitySelected(this.cameraActive)
              .accessibilityDescription(this.cameraActive ? '当前为视角控制，点击切回指针' : '当前为指针操作，点击切换视角控制')
              .onClick(() => this.toggleCamera())
          }
        }.width('100%')
      }.width('100%').padding(UiSpace.gap).borderRadius(UiSpace.buttonRadius).backgroundColor(UiColor.neutralSoft)
      if (!this.landscape) {
        Text('横屏后编辑按键布局').id('operationsEditLandscapeHint')
          .fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
      }
    }.width('100%')
  }
  @Builder
  home(){
    Row({ space: 6 }) {
      this.quickAction('退出远控', $r('sys.symbol.power'), 'panelExit', this.onDisconnect)
      this.quickAction('缩放', $r('sys.symbol.magnifyingglass'), 'panelZoom',
        () => { if (this.inputControlsAllowed()) { this.onViewport(); } })
      this.quickAction('声音', $r('sys.symbol.speaker_wave_2'), 'panelSound', this.onSound)
      if (this.watch || this.viewOnly) { this.watchButton(true) }
      else { this.watchButton(false) }
      if (this.desktopControls) {
        this.quickAction('整段发送', $r('sys.symbol.keyboard'), 'openBatchInput',
          () => { if (this.inputControlsAllowed()) { this.onKeyboard('batch'); } })
      }
    }.width('100%')
    this.modeRows()
    if (this.mode === TouchMode.Tablet) {
      Text('使用外接鼠标前请切回直接触控。').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
    }
    if (this.desktopControls && this.remoteFullscreen) {
      Button('退出全屏', { type: ButtonType.Normal }).id('exitPcFullscreen').width('100%')
        .constraintSize({ minHeight: 44 }).borderRadius(UiSpace.controlRadius).fontSize(UiFont.bodySm)
        .fontColor(UiColor.primary).backgroundColor(UiColor.primarySoft)
        .onClick(() => this.onToggleFullscreen())
    }
    GridRow({ columns: this.compact ? 2 : 1 }) {
      GridCol() { this.category('显示', $r('sys.symbol.display'), 'openDisplay', 'display') }
      GridCol() { this.category('安全', $r('sys.symbol.lock'), 'openSecurity', 'security') }
      GridCol() { this.category('外设', $r('sys.symbol.keyboard'), 'openExternal', 'external') }
      GridCol() { this.category('更多', $r('sys.symbol.line_3_horizontal'), 'openMore', 'more') }
    }.width('100%').backgroundColor(UiColor.neutralSoft).borderRadius(UiSpace.buttonRadius)
    if (this.preferenceHint.length > 0) {
      Text(this.preferenceHint).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
    }
  }
  @Builder
  pointerParameters(){
    Text('指针速度 '+this.speed.toFixed(1)+' ×').fontSize(UiFont.caption).fontColor(UiColor.text).width('100%')
    Slider({value:this.speed,min:0.3,max:3,step:0.1}).id('pointerSpeed').selectedColor(UiColor.primary)
      .trackColor(UiColor.neutralSoft).blockColor(UiColor.text).enabled(this.inputControlsAllowed())
      .onChange((value:number,mode:SliderChangeMode)=>{
        if (this.inputControlsAllowed()) { this.onSpeed(value,mode===SliderChangeMode.End||mode===SliderChangeMode.Click); }
      })
    if(this.mode===TouchMode.VirtualMouse){
      Text('鼠标面板大小 '+this.mouseSize.toFixed(1)+' ×').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
      Slider({value:this.mouseSize,min:0.8,max:1.4,step:0.1}).enabled(this.inputControlsAllowed())
        .onChange((value:number,mode:SliderChangeMode)=>{
          if (this.inputControlsAllowed()) { this.onMouseAppearance(value,this.mouseOpacity,mode===SliderChangeMode.End||mode===SliderChangeMode.Click); }
        })
      Text('鼠标底板不透明度 '+Math.round(virtualMousePlateOpacity(this.mouseOpacity)*100)+'%')
        .fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
      Slider({value:this.mouseOpacity,min:0.4,max:1,step:0.1}).enabled(this.inputControlsAllowed())
        .onChange((value:number,mode:SliderChangeMode)=>{
          if (this.inputControlsAllowed()) { this.onMouseAppearance(this.mouseSize,value,mode===SliderChangeMode.End||mode===SliderChangeMode.Click); }
        })
      Text('鼠标按键位置').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
      Row({space:6}) {
        this.mousePositionStep('←','鼠标按键左移',-16,0)
        this.mousePositionStep('↑','鼠标按键上移',0,-16)
        this.mousePositionStep('↓','鼠标按键下移',0,16)
        this.mousePositionStep('→','鼠标按键右移',16,0)
      }.width('100%')
    }
  }
  @Builder
  private mousePositionStep(symbol:string,label:string,dx:number,dy:number){
    Button(symbol,{type:ButtonType.Normal}).accessibilityText(label).layoutWeight(1).height(40)
      .fontColor(UiColor.text).borderRadius(UiSpace.controlRadius).backgroundColor(UiColor.neutralSoft)
      .enabled(this.inputControlsAllowed()).onClick(()=>{if(this.inputControlsAllowed()){this.onMousePosition(dx,dy);}})
  }
  @Builder
  displayEntry(title:string,value:string,key:string,page:string){
    Button({type:ButtonType.Normal}){
      Row({space:UiSpace.gapSm}){
        Text(title).fontSize(UiFont.item).fontColor(UiColor.text)
        Text(value).fontSize(UiFont.caption).fontColor(UiColor.secondary).layoutWeight(1).textAlign(TextAlign.End)
          .maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis})
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(UiFont.bodySm).fontColor([UiColor.secondary])
          .accessibilityLevel('no')
      }.width('100%').alignItems(VerticalAlign.Center)
    }.id(key).width('100%').height('auto').constraintSize({minHeight:50}).padding(UiSpace.gap).borderRadius(UiSpace.controlRadius)
      .backgroundColor(UiColor.surface)
      .accessibilityText(title+'，'+value)
      .enabled(this.displayModeAvailable)
      .onClick(()=>{if(this.displayModeAvailable){this.open(page);}})
  }
  @Builder
  currentScreenCard(screen:ScreenRow){
    Column({space:UiSpace.gapSm}){
      Text(screen.name||'当前显示器').fontSize(UiFont.body).fontWeight(FontWeight.Medium).fontColor(UiColor.text)
        .width('100%').maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis})
      this.displayEntry('分辨率',this.resolutionValue(screen),'openResolution','resolution')
      this.displayEntry('缩放',this.dpiValue(screen),'openDpi','dpi')
    }.width('100%').padding(UiSpace.gap).borderRadius(UiSpace.buttonRadius).backgroundColor(UiColor.neutralSoft)
  }
  @Builder
  displayList(){
    Row({space:UiSpace.gapSm}){
      Text('多显示屏管理').fontSize(UiFont.caption).fontColor(UiColor.secondary).layoutWeight(1)
      if(this.desktopControls){
        Text('Ctrl + Alt + ←/→ 快速切换屏幕').fontSize(UiFont.label).fontColor(UiColor.secondary)
          .maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis})
      }
    }.width('100%').margin({top:10,bottom:3})
    if(this.monitorStatus.length>0){
      Text(this.monitorStatus).id('monitorStatus').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
    }
    ForEach(this.display?.screens||[],(screen:ScreenRow,index:number)=>{
      Button({type:ButtonType.Normal}){
        Row({space:UiSpace.gapSm}){
          Column({space:3}){
            Text(screen.name||'显示器 '+(index+1)).fontSize(UiFont.item)
              .fontColor(this.display?.selectedScreen===screen.id?UiColor.onPrimary:UiColor.text).width('100%')
              .maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis})
            Text(screenMetaText(screen)).fontSize(UiFont.captionSm)
              .fontColor(this.display?.selectedScreen===screen.id?UiColor.onPrimary:UiColor.secondary).width('100%')
              .maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis})
          }.layoutWeight(1)
          if(this.display?.selectedScreen===screen.id){
            Text('当前屏幕').fontSize(UiFont.captionSm).fontColor(UiColor.onPrimary)
          }else if(this.display?.requestedScreen===screen.id&&this.display?.changeKind==='switch'){
            Text(this.display?.displayPending?'正在切换':'重试切换').fontSize(UiFont.captionSm).fontColor(UiColor.secondary)
          }
        }.width('100%')
      }.id('switchScreen'+screen.id).width('100%').height('auto').constraintSize({minHeight:52}).padding(UiSpace.gap)
        .borderRadius(UiSpace.controlRadius)
        .backgroundColor(this.display?.selectedScreen===screen.id?UiColor.primary:UiColor.neutralSoft)
        .accessibilityText(screen.name||'显示器 '+(index+1)).accessibilityDescription(screenMetaText(screen))
        .accessibilitySelected(this.display?.selectedScreen===screen.id)
        .enabled(this.display?.selectedScreen===screen.id||this.screenSwitchAvailable)
        .onClick(()=>this.selectScreen(screen))
    },(screen:ScreenRow,index:number)=>index+'|'+this.screenKey(screen))
    if((this.display?.screens||[]).length===0){
      Text('电脑未报告可用的显示器').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
    }
  }
  @Builder
  superScreenSection(){
    Row({space:UiSpace.gapSm}){
      Text('超级屏').fontSize(UiFont.caption).fontWeight(FontWeight.Medium).fontColor(UiColor.text).layoutWeight(1)
      Text(superScreenActive(this.display)?'已启用':'未启用').fontSize(UiFont.captionSm)
        .fontColor(superScreenActive(this.display)?UiColor.primary:UiColor.secondary)
    }.width('100%')
    Button(this.superScreenBusy?'正在切换…':(superScreenActive(this.display)?'退出超级屏':'切换使用超级屏'),{type:ButtonType.Normal})
      .id('toggleSuperScreen').width('100%').constraintSize({minHeight:48}).borderRadius(UiSpace.controlRadius).fontSize(UiFont.bodySm)
      .fontColor(superScreenActive(this.display)?UiColor.onPrimary:UiColor.text)
      .backgroundColor(superScreenActive(this.display)?UiColor.primary:UiColor.neutralSoft)
      .enabled(this.superScreenAvailable)
      .onClick(()=>this.onConfirmSuperScreen(!superScreenActive(this.display)))
    Text(this.superStatusText()).id('superScreenStatus').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
  }
  @Builder
  resolutionRow(screen:ScreenRow,option:DisplayModeOption){
    UiOptionRow({ title: option.label, detail: option.detail, controlId: 'resolutionOption'+screen.id+option.key,
      selected: option.selected, available: this.displayModeAvailable, minHeight: 52,
      onSelect: () => this.onChooseResolution(screen,option) })
  }
  @Builder
  dpiRow(screen:ScreenRow,option:DpiOption){
    UiOptionRow({ title: option.label, accessibilityLabel: '缩放 '+option.label, controlId: 'dpiOption'+screen.id+option.value,
      selected: option.selected, available: this.displayModeAvailable, minHeight: 48,
      onSelect: () => this.onChooseDpi(screen,option) })
  }
  @Builder
  resolutionPage(){
    Text('切换分辨率会真实改变电脑物理屏幕；切回原分辨率后 Windows 缩放（DPI）可能不会自动恢复。')
      .fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
    if(this.displayModeStatus.length>0){
      Text(this.displayModeStatus).id('displayModeStatus').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
    }
    ForEach(this.currentScreenRows(),(screen:ScreenRow)=>{
      ForEach(resolutionModeOptions(screen,this.localViewport),(option:DisplayModeOption)=>{
        this.resolutionRow(screen,option)
      },(option:DisplayModeOption)=>screen.id+'|'+option.key+'|'+option.resolutionType+'|'+option.selected+'|'+(option.width||0)+'x'+(option.height||0)+'|'+(option.supported?'1':'0'))
      if(!hasDisplayResolutionOptions(screen)){
        Text(this.resolutionHint(screen)).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
      }
    },(screen:ScreenRow)=>this.screenKey(screen))
    if(this.currentScreenRows().length===0){
      Text('等待电脑报告显示器信息').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
    }
    Text('「跟随当前显示屏」会把电脑分辨率调整为本机屏幕尺寸；「跟随被控端」由电脑决定。')
      .fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
  }
  @Builder
  dpiPage(){
    Text('缩放（DPI）不会重启解码器，仅调整电脑显示比例。').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
    if(this.displayModeStatus.length>0){
      Text(this.displayModeStatus).id('displayModeStatusDpi').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
    }
    ForEach(this.currentScreenRows(),(screen:ScreenRow)=>{
      ForEach(dpiOptions(screen),(option:DpiOption)=>{
        this.dpiRow(screen,option)
      },(option:DpiOption)=>screen.id+'|'+option.value+'|'+option.recommended+'|'+option.selected)
      if(!hasDisplayDpiOptions(screen)){
        Text(this.dpiHint(screen)).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
      }
    },(screen:ScreenRow)=>this.screenKey(screen))
    if(this.currentScreenRows().length===0){
      Text('等待电脑报告显示器信息').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
    }
  }
  @Builder
  contents(){
    if(this.route==='ops'){this.home()}
    if(this.route==='key_mapping'){this.keyMapping()}
    if(this.route==='bitrate'){
      BitrateSlider({mbps:this.bitrateMbps,custom:this.quality===6,onCommit:(rate:number)=>this.onBitrate(rate)}).enabled(this.ready&&!this.multiMode)
      Text(this.quality===6?'已选择自定义码率，返回后可切换预设。':this.quality===5?'当前为自动，滑杆起点为 20 Mbps。调整后切换为自定义。':'当前使用预设，调整后切换为自定义。').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
    }
    if(this.route==='display'){
      this.displayList()
      ForEach(this.currentScreenRows(),(screen:ScreenRow)=>{
        this.currentScreenCard(screen)
      },(screen:ScreenRow)=>this.screenKey(screen))
      this.superScreenSection()
      Divider().color(UiColor.divider).strokeWidth(1)
      if(this.multiMode){Text('请切换到单窗口模式调整码率').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')}
      Text('视频编码（下次连接生效） · 当前：'+(this.actualCodec===2?'H.265':this.actualCodec===1?'H.264':'尚未确定')).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
      Row({ space: 5 }) {
        DisplayOption({ controlId: 'codecAuto', label: 'H.265 优先', selected: this.codecPreference === 0,
          onSelect: () => this.onCodecPreference(0) })
        DisplayOption({ controlId: 'codecH264', label: 'H.264', selected: this.codecPreference === 1,
          onSelect: () => this.onCodecPreference(1) })
      }.width('100%')
      Text('色度抽样（暗色文字清晰度）').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
      Row({ space: 5 }) {
        DisplayOption({ controlId: 'chroma420', label: '4:2:0 (默认)', selected: this.chroma !== 3,
          available: this.ready && !this.multiMode, onSelect: () => this.onChroma(1) })
        DisplayOption({ controlId: 'chroma444', label: '4:4:4 (真彩)', selected: this.chroma === 3,
          available: this.ready && !this.multiMode, onSelect: () => this.onChroma(3) })
      }.width('100%')
      if(this.desktopControls){
        Text(this.multiMode?'独立窗口模式 · 可把显示器拖出为独立窗口。码率、帧率和传输尺寸在单窗口模式调整。':
          '单窗口模式 · 在同一窗口切换显示器，可调整码率、帧率和传输尺寸。')
          .fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
        if(this.singleModeAvailable){
          Button('重连到单窗口模式',{type:ButtonType.Normal}).fontColor(UiColor.text).borderRadius(UiSpace.controlRadius)
            .backgroundColor(UiColor.neutralSoft).id('switchSingleWindowMode').width('100%').onClick(()=>this.onSingleMode())
        }
        if(this.multiModeAvailable){
          Button('重连到独立窗口模式',{type:ButtonType.Normal}).fontColor(UiColor.text).borderRadius(UiSpace.controlRadius)
            .backgroundColor(UiColor.neutralSoft).id('switchMultiWindowMode').width('100%').onClick(()=>this.onMultiMode())
        }
      }
      Text(this.actualVideo).id('actualVideoSummary').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
      RemoteDisplayControls({ quality: this.quality, bitrateMbps: this.bitrateMbps, fps: this.fps,
        maxFps: this.maxFps, available: this.ready && !this.multiMode,
        onFps: this.onFpsChoice, onQuality: this.onQualityChoice, onCustom: () => this.open('bitrate') })
      if(!this.multiMode){
        Text(this.fpsStatus).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
      }
      this.action('传输尺寸与请求状态','等比缩放及实际画面','openQuality',this.ready&&!this.multiMode,this.onQuality)
      this.section('本机屏幕方向')
      Row({space:6}){
        this.orientationButton('跟随\n系统','orientationSystem',0)
        this.orientationButton('竖屏','orientationPortrait',1)
        this.orientationButton('横屏','orientationLandscape',2)
        this.orientationButton('反向\n竖屏','orientationReversePortrait',3)
        this.orientationButton('反向\n横屏','orientationReverseLandscape',4)
      }.width('100%')
      if(this.orientationChoice===0){
        Text('进入时先横屏，随后遵守鸿蒙自动旋转开关').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
      }
      this.action(this.viewOnly?'结束本地缩放':'本地缩放','只调整此窗口中的画面','viewportToggle',this.ready&&!this.watch,
        ()=>{if(this.ready&&!this.watch){this.onViewport();}})
      this.action('画面复位','','resetViewport',true,this.onResetView)
    }
    if(this.route==='resolution'){this.resolutionPage()}
    if(this.route==='dpi'){this.dpiPage()}
    if(this.route==='security'){
      Button({ type: ButtonType.Normal }) {
        Row({ space: UiSpace.gapSm }) {
          Text('防窥模式').fontSize(UiFont.item).fontColor(UiColor.text).layoutWeight(1)
          Text(this.privacyLabel()).fontSize(UiFont.caption).fontColor(UiColor.secondary)
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(UiFont.bodySm).fontColor([UiColor.secondary]).accessibilityLevel('no')
        }.width('100%')
      }.id('securityPrivacy').accessibilityText('防窥模式').accessibilityDescription(this.privacyLabel()).width('100%').height('auto').constraintSize({ minHeight: 48 }).padding(UiSpace.gap)
        .borderRadius(UiSpace.controlRadius).backgroundColor(UiColor.neutralSoft).onClick(() => this.openPrivacy())
      this.section('被控电脑')
      Text(this.secureStateText).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
      this.action('远程结束后锁屏',this.autoLockText,'autoLockToggle',this.securityReady&&this.autoLockSupported,this.onLock)
      this.action('被控端静音',this.hostMuted?'本地选择：开启':'本地选择：关闭','hostMuteToggle',this.ready,this.onMute)
      this.section('自动解锁被控端')
      Text(this.unlockHint).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
      if(this.unlockEditing){
        Text('仅用于这台电脑的 Windows 账户密码，不支持 PIN。密码保存在本机系统安全存储。保存后仍需单独开启。').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
        TextInput({text:this.unlockPassword,placeholder:'Windows 账户密码'}).id('windowsUnlockPassword').accessibilityText('Windows 账户密码').fontColor(UiColor.text).placeholderColor(UiColor.secondary).caretColor(UiColor.primary).borderRadius(UiSpace.controlRadius).backgroundColor(UiColor.neutralSoft).border({width:1,color:UiColor.divider}).type(InputType.Password).showPasswordIcon(false).maxLength(1024).onChange((value:string)=>{this.unlockPassword=value;})
        Row({space:UiSpace.gapSm}){
          Button('取消',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).id('windowsUnlockCancel').fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).layoutWeight(1).onClick(()=>{this.unlockPassword='';this.unlockEditing=false;})
          Button('安全保存',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).id('windowsUnlockSave').fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).layoutWeight(1).enabled(this.securityReady&&!this.unlockBusy&&this.unlockPassword.length>0).onClick(()=>{const password=this.unlockPassword;this.unlockPassword='';this.unlockEditing=false;this.onUnlock('enroll',password);})
        }.width('100%')
      }else{
        this.action(this.unlockReenrollmentRequired?'为当前电脑重新设置密码':this.unlockEnrolled?'更新 Windows 账户密码':'设置 Windows 账户密码','仅对当前本人电脑生效','windowsUnlockEnroll',this.securityReady&&this.unlockAvailable&&!this.unlockBusy,()=>{this.unlockPassword='';this.unlockEditing=true;})
      }
      if(this.unlockEnrolled){
        if(!this.unlockReenrollmentRequired||this.unlockEnabled){
        this.action(this.unlockEnabled?'关闭自动解锁':'开启自动解锁',this.unlockReenrollmentRequired?'仅关闭已保存的本地设置，不会提交密码':this.unlockEnabled?'已保存本地设置；每次连接仍须验证设备身份':'需要你明确开启后才会自动使用','windowsUnlockToggle',this.securityReady&&!this.unlockBusy,()=>this.onUnlock(this.unlockEnabled?'disable':'enable',''))
        }
        this.action('删除已保存的密码','同时关闭这台电脑的自动解锁','windowsUnlockDelete',this.securityReady&&!this.unlockBusy,()=>{this.unlockPassword='';this.unlockEditing=false;this.onUnlock('delete','');})
      }
    }
    if(this.route==='privacy'){
      Text(this.privacyText).id('privacyCurrentState').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
      this.section('防窥模式')
      this.privacyChoice('关闭防窥','恢复电脑屏幕正常显示','privacyOff',1)
      if (this.harmonyDesktop) {
        this.privacyChoice('开启隐私屏保','默认纯黑，断开后撤下，下次连接自动开启','privacyPicture',2)
      } else {
        this.privacyChoice('开启隐私壁纸','电脑物理屏幕显示隐私壁纸','privacyPicture',2)
        this.privacyChoice('关闭物理屏幕','远程画面继续显示','privacyScreenOff',3)
      }
      if (this.harmonyDesktop || this.privacyCurrent === 2) {
        this.section(this.harmonyDesktop?'隐私屏保预设':'电脑的隐私壁纸')
        Text(this.privacyWallpaperHint).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
          .onAppear(() => { this.loadPrivacyWallpapers(); })
        ForEach(this.privacyChoices,(item:PrivacyChoice)=>{
          Column({space:UiSpace.gapSm}){
            if(item.url.length){Image(item.url).accessibilityLevel('no').width('100%').height(120).objectFit(ImageFit.Cover).borderRadius(UiSpace.controlRadius)}
            this.action(item.title,this.harmonyDesktop?'保存此预设后可开启隐私屏保':'保存此壁纸后，可确认开启防窥','privacyWallpaper_'+item.key,this.securityReady&&!this.privacyLoading&&this.privacySupport>0,()=>this.usePrivacyWallpaper(item))
          }.width('100%')
        },(item:PrivacyChoice)=>item.key)
        this.action(this.harmonyDesktop?'刷新屏保列表':'刷新壁纸列表',this.privacyLoading?'正在读取…':(this.harmonyDesktop?'读取 UU 的 15 款隐私屏保':'读取 UU 保存的预设和自定义壁纸'),'privacyWallpaperRefresh',this.securityReady&&!this.privacyLoading,()=>this.loadPrivacyWallpapers())
      }
    }
    if(this.route==='external'){
      this.action('鼠标','指针速度与虚拟按键','openMouse',true,()=>this.open('mouse'))
      this.action('外接键盘',this.externalKeyboard?'直控已开启':'直控已关闭','openHardware',true,()=>this.open('hardware'))
      this.keyMappingEntry()
      if(this.desktopControls){
        Button('虚拟键盘', { type: ButtonType.Normal }).id('openSoftKeyboard').accessibilityText('打开虚拟键盘')
          .width('100%').height(44).fontSize(UiFont.item).fontColor(UiColor.text).borderRadius(UiSpace.controlRadius)
          .backgroundColor(UiColor.neutralSoft).enabled(this.inputControlsAllowed())
          .onClick(() => { if (this.inputControlsAllowed()) { this.onKeyboard('virtual'); } })
      }
      this.section('其他外设')
      UiToggleRow({ title: '手柄直控', controlId: 'gamepadToggle', checked: this.gamepadEnabled,
        available: this.inputControlsAllowed(),
        onToggle: () => { if (this.inputControlsAllowed()) { this.onGamepad(); } } })
      this.action(this.micActive?'关闭麦克风回传':'开启麦克风回传',this.micText,'microphoneToggle',this.micActive||(this.ready&&!this.watch),this.onMicrophone)
    }
    if(this.route==='hardware'){
      UiToggleRow({ title: '外接键盘直控', hint: '桌面取得焦点时向电脑发送按键',
        controlId: 'externalKeyboardToggle', checked: this.externalKeyboard, available: this.inputControlsAllowed(),
        onToggle: () => { if (this.inputControlsAllowed()) { this.onExternalKeyboard(); } } })
      Text('Ctrl+Alt+Enter 退出直控。系统保留快捷键仍由鸿蒙处理。').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
    }
    if(this.route==='mouse'){
      this.section('触控板与虚拟鼠标')
      this.pointerParameters()
      if(this.mode !== TouchMode.VirtualMouse){
        Text('选择虚拟鼠标后，可调整按键大小、底板不透明度和位置。').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
      }
      this.section('外接鼠标')
      Text('支持点击、拖动和滚动。').fontSize(UiFont.bodySm).fontColor(UiColor.secondary).width('100%')
    }
    if(this.route==='more'){
      if(!this.desktopControls){
        this.section('工具栏自动隐藏')
        Row({space:4}){
          ForEach([0,1,2,5],(seconds:number)=>{
            InputPanelChoice({title:seconds===0?'常显':seconds+' 秒',controlId:'railDelay'+seconds,
              selected:this.railDelay===seconds,segment:true,onSelect:()=>this.onRailDelay(seconds)})
          },(seconds:number)=>seconds.toString())
        }.width('100%').padding(3).borderRadius(UiSpace.controlRadius)
        Text('工具栏闲置后收为悬浮按钮，轻点即可展开。').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
      }
      this.action('系统快捷操作','','openShortcuts',true,()=>this.open('shortcuts'))
      this.section('文件与连接')
      if(this.desktopControls && this.portMappingAvailable){
        this.action('端口映射','','openPortMapping',this.ready,()=>this.open('port_mapping'))
      }
      this.action('文件传输','浏览、上传与下载','openFiles',this.ready,this.onFiles)
      this.action('剪贴板','手动发送或接收文字','openClipboard',this.ready,this.onClipboard)
      this.action('网络状态','','openNetwork',true,()=>this.open('net'))
      this.section('设备与会话')
      this.action('保存桌面封面',this.thumbnailHint,'saveDesktopThumbnail',this.ready&&!this.thumbnailPending,this.onThumbnail)
      this.action('设备控制','锁屏与电源','openPower',true,()=>this.open('power'))
      if(this.deviceKey.length&&this.deviceKey!=='assistance'){
        this.action('快速启动','已添加的电脑应用','openPinnedApps',this.ready,()=>this.openApps())
      }
      this.action('交互终端','使用当前授权会话，手动输入','openTerminal',this.ready,this.onTerminal)
      this.action('释放全部输入','','releaseAllInputs',true,this.onRelease)
    }
    if(this.route==='apps'){
      if(!this.pinned.length){Text(this.pinnedHint).fontSize(UiFont.bodySm).fontColor(UiColor.secondary).width('100%')}
      ForEach(this.pinned,(app:PinnedApp)=>{
        this.action(app.name,'','pinnedApp'+app.id,this.ready&&!this.watch&&!this.viewOnly,()=>this.onPinned(app.id))
      },(app:PinnedApp)=>app.id)
    }
    if(this.route==='power'){
      this.section(this.desktopName)
      this.action('立即锁屏','需要在电脑端解锁','lockNow',this.securityReady&&!this.systemActionPending,()=>this.onSystemAction('lock_now'))
      this.action('重新启动','将中断会话','rebootNow',this.securityReady&&!this.systemActionPending,()=>this.onSystemAction('reboot'))
      this.action('关机','将中断会话','shutdownNow',this.securityReady&&!this.systemActionPending,()=>this.onSystemAction('shutdown'))
      Text(this.systemActionText).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
    }
    if(this.route==='shortcuts'){
      this.action('显示桌面','Win+D','shortcutDesktop',this.ready&&!this.watch&&!this.viewOnly,this.onDesktop)
      this.action('切换窗口','Alt+Tab','shortcutWindows',this.ready&&!this.watch&&!this.viewOnly,this.onWindows)
    }
    if(this.route==='net'){
      Text('连接方式：'+this.connectionMethod).id('connectionMethod').fontSize(UiFont.caption).fontColor(UiColor.text).width('100%')
      Text('传输协议：'+this.transportProtocol).id('transportProtocol').fontSize(UiFont.caption).fontColor(UiColor.text).width('100%')
      Text(this.network).id('operationsNetworkStatus').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
    }
  }
  build(){
    Column({space:10}){
      UiPageHeader({
        title: this.route==='apps'?'快速启动':this.title(),
        crumb: this.crumbLabel(),
        showBack: this.route!=='ops',
        showClose: true,
        backId: 'operationsBack',
        closeId: 'closeTools',
        trailingText: this.route==='ops' ? '当前 · ' + inputModeLabel(this.mode) : '',
        trailingId: 'operationsActualMode',
        onBack: () => this.back(),
        onClose: this.onClose
      })
      if(this.route==='port_mapping'){
        PortMappingPanel({deviceKey:this.deviceKey,deviceName:this.desktopName,borrowed:true})
          .layoutWeight(this.pcShrinkWrap() ? 0 : 1)
          .constraintSize({ maxHeight: this.pcShrinkWrap() ? this.pcBodyMaxHeight() : undefined })
      }else{
        Scroll(this.contentScroller){Column({space:UiSpace.gapSm}){
          if (this.statusTone !== 'ready' && (this.statusTone !== 'paused' || !this.inputControlsAllowed())) {
            Text(this.statusText).id('operationsInputStatus').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
          }
          this.contents()
        }.width('100%').padding({bottom:4})}.id('operationsContent').layoutWeight(this.pcShrinkWrap() ? 0 : 1).width('100%')
          .constraintSize({ maxHeight: this.pcShrinkWrap() ? this.pcBodyMaxHeight() : undefined })
          .align(Alignment.Top).scrollBar(BarState.Off)
          .onAppear(() => { this.scrollMounted = true; }).onDisAppear(() => { this.scrollMounted = false; })
      }
    }.id('remoteToolsPanel').width('100%').height(this.pcShrinkWrap() ? 'auto' : '100%').padding(this.compact?10:(this.desktopControls?16:20)).backgroundColor(uiPalette(true).background)
      .backdropBlur(6).onTouch((event:TouchEvent)=>event.stopPropagation())
  }
}
