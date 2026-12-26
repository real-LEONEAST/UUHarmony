import { bundleManager, common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { pcPlatform } from '../pc/PcHostModel';
import { appAppearance } from './AppAppearance';
import { RemotePreferences } from './RemotePreferences';
import { session } from './SessionClient';
import { diag } from './ConnectionDiagnostics';
import { ClientVersionOverride, JOIN_DEFAULT_BUILD, JOIN_DEFAULT_VERSION, clearClientVersionOverride,
  loadClientVersionOverride, saveClientVersionOverride, validClientBuild, validClientVersion } from './ClientVersionOverride';
import { UiColor, UiFont, UiPageHeader, UiSpace, UiPageScaffold } from './UiFoundation';
import { DownloadResult, GITHUB_REPO_URL, STORE_DETAIL_URL, UpdateChannel, UpdateCheck, checkUpdate, downloadHap, openExternal } from './AppUpdateClient';

@Entry
@Component
struct AppSettings {
  @State private page:string='home';
  @State private appearance:number=appAppearance.value();
  @State private codec:number=0;
  @State private captureWindowsCursor:boolean=false;
  @State private version:string='读取中';
  @State private diagCount:number=0;
  @State private overrideVersion:string='';
  @State private overrideBuild:string='';
  @State private overrideHint:string='';
  @State private saving:boolean=false;
  @State private connected:boolean=false;
  @State private updateState:string='idle';
  @State private updateChannel:number=0;
  @State private latestName:string='';
  @State private updateNotes:string='';
  @State private updateMessage:string='';
  @State private updateHap:string='';
  @State private downloadPct:number=0;
  @State private downloading:boolean=false;
  @StorageLink('uuSafeTop') private safeTop:number=12;
  @StorageLink('uuSafeBottom') private safeBottom:number=12;
  private prefs:RemotePreferences|undefined=undefined;
  private readonly isPc:boolean=pcPlatform(deviceInfo.deviceType);
  private offSession:()=>void=()=>{};
  aboutToAppear():void {
    this.prefs=new RemotePreferences(this.getUIContext().getHostContext() as common.UIAbilityContext);this.codec=this.prefs.loadVideoCodec();
    this.captureWindowsCursor=this.prefs.loadWindowsCursorCapture();
    this.offSession=session.observe(()=>{this.connected=session.busy;});this.connected=session.busy;
    bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).then((info:bundleManager.BundleInfo)=>{this.version=info.versionName;},()=>{this.version='未知';});
    this.diagCount=diag.count();
    const override:ClientVersionOverride=loadClientVersionOverride(this.getUIContext().getHostContext() as common.Context);
    this.overrideVersion=override.version;this.overrideBuild=override.build;
  }
  aboutToDisappear():void{this.offSession();}
  onBackPress():boolean{if(this.page==='update'){this.page='about';return true;}if(this.page!=='home'){this.page='home';return true;}return false;}
  private back():void{if(!this.onBackPress()){this.getUIContext().getRouter().back();}}
  private pageTitle():string{return this.page==='appearance'?'外观':this.page==='codec'?'视频编码':this.page==='cursor'?'Windows 远程光标':this.page==='clientVersion'?'客户端版本':this.page==='diagnostics'?'诊断与反馈':this.page==='update'?'检查更新':this.page==='about'?'关于':'设置';}
  private appearanceLabel():string{return ['跟随系统','浅色','深色'][this.appearance];}
  private rowSelected(key:string):boolean{if(key==='appearanceSystem'){return this.appearance===0;}if(key==='appearanceLight'){return this.appearance===1;}if(key==='appearanceDark'){return this.appearance===2;}if(key==='settingsCodecAuto'){return this.codec===0;}if(key==='settingsCodecH264'){return this.codec===1;}if(key==='settingsCursorLocal'){return !this.captureWindowsCursor;}if(key==='settingsCursorRemote'){return this.captureWindowsCursor;}return false;}
  private rowDescription(key:string,fallback:string):string{if(key==='settingsAppearance'){return this.appearanceLabel();}if(key==='settingsVideo'){return this.codec===0?'H.265 优先':'H.264 兼容';}if(key==='settingsAbout'){return '版本 '+this.version;}return fallback;}
  private async chooseAppearance(value:number):Promise<void>{if(this.saving){return;}const old=this.appearance;this.saving=true;this.appearance=value;try{if(!await appAppearance.choose(value)){this.appearance=old;this.getUIContext().getPromptAction().showToast({message:'外观设置未保存，请重试'});}}finally{this.saving=false;}}
  private async chooseCodec(value:number):Promise<void>{if(this.saving||this.connected||!this.prefs){return;}this.saving=true;try{if(await this.prefs.saveVideoCodec(value)){this.codec=value;}else{this.getUIContext().getPromptAction().showToast({message:'视频设置未保存，请重试'});}}finally{this.saving=false;}}
  private async chooseCursorCapture(enabled:boolean):Promise<void>{
    if(this.saving||!this.prefs||enabled===this.captureWindowsCursor){return;}
    this.saving=true;
    try{
      if(await this.prefs.saveWindowsCursorCapture(enabled)){this.captureWindowsCursor=enabled;}
      else{this.getUIContext().getPromptAction().showToast({message:'光标设置未保存，请重试'});}
    }catch(_){}finally{this.saving=false;}
  }
  private clientVersionLabel():string{return this.overrideVersion.length>0?this.overrideVersion+' / '+this.overrideBuild:'默认 '+JOIN_DEFAULT_VERSION+' / '+JOIN_DEFAULT_BUILD;}
  private async saveClientVersion():Promise<void>{
    if(this.saving){return;}
    const context:common.Context=this.getUIContext().getHostContext() as common.Context;
    const version:string=this.overrideVersion.trim();
    const build:string=this.overrideBuild.trim();
    if(version.length===0&&build.length===0){
      this.saving=true;
      try{if(await clearClientVersionOverride(context)){this.overrideVersion='';this.overrideBuild='';this.overrideHint='已恢复默认版本，重启应用后生效。';this.getUIContext().getPromptAction().showToast({message:'已恢复默认'});}else{this.overrideHint='保存失败，请重试。';}}
      finally{this.saving=false;}
      return;
    }
    if(validClientVersion(version).length===0||validClientBuild(build).length===0){
      this.overrideHint='格式不正确：版本号形如 4.49.0.6162，构建号最多 8 位数字。';
      this.getUIContext().getPromptAction().showToast({message:'版本格式不正确'});
      return;
    }
    this.saving=true;
    try{
      if(await saveClientVersionOverride(context,version,build)){this.overrideVersion=version;this.overrideBuild=build;this.overrideHint='已保存，重启应用后生效。';this.getUIContext().getPromptAction().showToast({message:'已保存，重启应用后生效'});}
      else{this.overrideHint='保存失败，请重试。';}
    }finally{this.saving=false;}
  }
  private openExternalUrl(url:string):void{
    const context:common.UIAbilityContext=this.getUIContext().getHostContext() as common.UIAbilityContext;
    openExternal(context,url).then((ok:boolean)=>{if(!ok){this.getUIContext().getPromptAction().showToast({message:'打开链接失败，请稍后重试'});}});
  }
  private async runCheckUpdate():Promise<void>{
    if(this.updateState==='checking'||this.downloading){return;}
    this.updateState='checking';this.updateMessage='正在检查更新…';
    const channel:UpdateChannel=this.updateChannel===0?'direct':'mirror';
    const result:UpdateCheck=await checkUpdate(channel);
    this.latestName=result.latestName;this.updateNotes=result.notes;this.updateHap=result.hap;
    if(!result.ok){this.updateState='error';this.updateMessage=result.message;return;}
    if(result.hasUpdate){this.updateState='available';this.updateMessage=result.message;}
    else{this.updateState='latest';this.updateMessage=result.message;}
  }
  private async runDownload(source:number):Promise<void>{
    if(this.downloading||this.updateHap.length===0){return;}
    const context:common.UIAbilityContext=this.getUIContext().getHostContext() as common.UIAbilityContext;
    const src:UpdateChannel=source===0?'direct':'mirror';
    this.downloading=true;this.downloadPct=0;this.updateState='downloading';this.updateMessage='开始下载…';
    const result:DownloadResult=await downloadHap(context,src,this.updateHap,this.latestName,(received:number,total:number)=>{
      if(total>0){this.downloadPct=Math.min(100,Math.floor(received*100/total));}
    });
    this.downloading=false;
    if(result.ok){this.updateState='done';this.updateMessage=result.message;}
    else{this.updateState='error';this.updateMessage=result.message+'（可换用 GitHub 镜像或前往 HAP Store）';}
  }
  @Builder
  channelChip(label:string,value:number){
    Button({type:ButtonType.Normal}){Text(label).fontSize(UiFont.item).fontColor(this.updateChannel===value?UiColor.onPrimary:UiColor.text)}
      .layoutWeight(1).height(44).borderRadius(UiSpace.controlRadius).backgroundColor(this.updateChannel===value?UiColor.primary:UiColor.neutralSoft)
      .accessibilityText(label).accessibilitySelected(this.updateChannel===value)
      .enabled(this.updateState!=='checking'&&!this.downloading)
      .onClick(()=>{this.updateChannel=value;})
  }
  @Builder
  row(title:string,description:string,key:string,action:()=>void){
    Button({type:ButtonType.Normal}){
      Row({space:UiSpace.gap}){
        Column({space:5}){
          Text(title).fontSize(UiFont.body).fontColor(this.rowSelected(key)?UiColor.onPrimary:UiColor.text).width('100%')
          if(description.length){
            Text(this.rowDescription(key,description)).fontSize(UiFont.caption).fontColor(this.rowSelected(key)?UiColor.onPrimary:UiColor.secondary).width('100%')
          }
        }.layoutWeight(1)
        if(this.page==='home'){
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(UiFont.body).fontColor([UiColor.secondary]).accessibilityLevel('no')
        }
      }.width('100%')
    }.id(key).width('100%').height('auto').constraintSize({minHeight:64}).padding(UiSpace.pageInset).borderRadius(UiSpace.radius)
      .backgroundColor(this.rowSelected(key)?UiColor.primary:UiColor.surface).accessibilitySelected(this.rowSelected(key))
      .accessibilityText(title).accessibilityDescription(this.rowDescription(key,description))
      .enabled((!key.startsWith('settingsCodec')||!this.connected)&&!this.saving).onClick(action)
  }
  @Builder
  aboutRow(title:string,icon:Resource,key:string,action:()=>void){
    Button({type:ButtonType.Normal}){
      Row({space:UiSpace.gap}){
        Text(title).fontSize(UiFont.body).fontColor(UiColor.text).layoutWeight(1)
        SymbolGlyph(icon).fontSize('16vp').fontColor([UiColor.secondary]).accessibilityLevel('no')
      }.width('100%')
    }.id(key).width('100%').height('auto').constraintSize({minHeight:48})
      .padding({left:UiSpace.panel,right:UiSpace.panel,top:10,bottom:10})
      .backgroundColor(Color.Transparent).accessibilityText(title).onClick(action)
  }
  build(){
    Column({space:UiSpace.pageInset}){
      UiPageHeader({
        title: this.pageTitle(),
        crumb: this.page==='home' ? '' : this.page==='update' ? '关于 ›' : '设置 ›',
        showBack: true,
        showClose: false,
        backId: 'settingsBack',
        onBack: () => this.back()
      }).constraintSize({maxWidth:this.page==='about'||this.page==='update'?600:'100%'})
      Scroll(){Column({space:UiSpace.gap}){
        if(this.page==='home'){
          this.row('外观',this.appearanceLabel(),'settingsAppearance',()=>{this.page='appearance';})
          this.row('视频编码',this.codec===0?'H.265 优先':'H.264 兼容','settingsVideo',()=>{this.page='codec';})
          if(this.isPc){this.row('Windows 远程光标',this.captureWindowsCursor?'显示远端指针':'请求隐藏远端指针','settingsCursor',()=>{this.page='cursor';})}
          if(this.isPc){this.row('客户端版本',this.clientVersionLabel(),'settingsClientVersion',()=>{this.overrideHint='';this.page='clientVersion';})}
          this.row('操控方案','管理虚拟按键布局','settingsVirtualPlans',()=>{this.getUIContext().getRouter().pushUrl({url:'pages/VirtualPlanPage'}).catch(()=>{});})
          this.row('诊断与反馈','遇阻时复制最小连接记录用于反馈','settingsDiagnostics',()=>{this.diagCount=diag.count();this.page='diagnostics';})
          this.row('关于','版本 '+this.version,'settingsAbout',()=>{this.page='about';})
        }else if(this.page==='appearance'){
          this.row('跟随系统','与鸿蒙系统的浅色、深色模式同步','appearanceSystem',()=>this.chooseAppearance(0))
          this.row('浅色','白色标题栏和菜单','appearanceLight',()=>this.chooseAppearance(1))
          this.row('深色','深色标题栏和菜单','appearanceDark',()=>this.chooseAppearance(2))
        }else if(this.page==='codec'){
          this.row('H.265 优先','不支持时自动回退 H.264','settingsCodecAuto',()=>this.chooseCodec(0))
          this.row('H.264 兼容','优先兼容性','settingsCodecH264',()=>this.chooseCodec(1))
          Text(this.connected?'请结束当前远控后更改编码设置。':'下次连接生效。').fontSize(UiFont.bodySm).fontColor(UiColor.secondary).width('100%').padding(6)
        }else if(this.page==='cursor'){
          this.row('请求隐藏远端指针','保留即时的本地系统指针','settingsCursorLocal',()=>this.chooseCursorCapture(false))
          this.row('显示远端指针','请求 Windows 在视频中包含远端指针','settingsCursorRemote',()=>this.chooseCursorCapture(true))
          Text('下次连接已识别的 Windows 设备时生效。').fontSize(UiFont.bodySm).fontColor(UiColor.secondary).width('100%').padding(6)
        }else if(this.page==='clientVersion'){
          Column({space:14}){
            Text('仅用于服务端提高最低版本门槛时的应急覆盖。请只在确认新版本号后填写；填错会导致连接被拒绝。').fontSize(UiFont.bodySm).fontColor(UiColor.text).width('100%')
            Text('版本号').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
            TextInput({text:this.overrideVersion,placeholder:JOIN_DEFAULT_VERSION}).id('settingsVersionInput').accessibilityText('客户端版本号').width('100%').height(48).fontSize(UiFont.body).maxLength(32).onChange((value:string)=>{this.overrideVersion=value;})
            Text('构建号').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
            TextInput({text:this.overrideBuild,placeholder:JOIN_DEFAULT_BUILD}).id('settingsBuildInput').accessibilityText('客户端构建号').width('100%').height(48).fontSize(UiFont.body).type(InputType.Number).maxLength(8).onChange((value:string)=>{this.overrideBuild=value;})
            Text('默认 '+JOIN_DEFAULT_VERSION+' / '+JOIN_DEFAULT_BUILD+'，留空两项即恢复默认。修改后需重启应用生效。').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
            if(this.overrideHint.length>0){Text(this.overrideHint).fontSize(UiFont.caption).fontColor(UiColor.primary).width('100%')}
            Button('保存').id('settingsVersionSave').accessibilityText('保存客户端版本').width('100%').height(50).fontSize(UiFont.body).fontColor(UiColor.onPrimary).backgroundColor(UiColor.primary).borderRadius(UiSpace.controlRadius).enabled(!this.saving).onClick(()=>{this.saveClientVersion();})
            Button('恢复默认').id('settingsVersionReset').accessibilityText('恢复默认客户端版本').width('100%').height(48).fontSize(UiFont.body).fontColor(UiColor.text).backgroundColor(UiColor.surface).borderRadius(UiSpace.controlRadius).enabled(!this.saving).onClick(()=>{this.overrideVersion='';this.overrideBuild='';this.saveClientVersion();})
          }.padding(UiSpace.card).width('100%').backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)
        }else if(this.page==='diagnostics'){
          Column({space:14}){
            Text('连接失败后点下面的按钮复制最小诊断记录，直接粘贴到反馈中。').fontSize(UiFont.item).fontColor(UiColor.text).width('100%')
            Text('只记录入房请求画像、HTTP/业务码、固定服务端原因分类和 WebSocket 阶段；不含账号、令牌、房间地址、请求正文、设备名或设备标识，也不会上传。').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
            Text('如需定位：先进入设备发起一次连接，再点「运行连接自检」，结果会并入下方诊断。').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
            Button('运行连接自检').id('settingsRunSelfCheck').accessibilityText('运行连接自检').width('100%').height(48).fontSize(UiFont.body).fontColor(UiColor.text).backgroundColor(UiColor.surface).borderRadius(UiSpace.controlRadius).onClick(async()=>{const r=await session.runSelfCheck();this.diagCount=diag.count();const msg=r==='no_endpoint'?'请先发起一次连接（进入设备）再运行自检':r==='done'?'自检完成，可复制诊断信息':'自检未完成，请重试';this.getUIContext().getPromptAction().showToast({message:msg,duration:2500});})
            Button('复制诊断信息').id('settingsCopyDiagnostics').accessibilityText('复制诊断信息').width('100%').height(52).fontSize(UiFont.body).fontColor(UiColor.onPrimary).backgroundColor(UiColor.primary).borderRadius(UiSpace.controlRadius).onClick(()=>{this.getUIContext().getPromptAction().showToast({message:'正在生成…'});diag.copy().then((ok:boolean)=>{this.diagCount=diag.count();this.getUIContext().getPromptAction().showToast({message:ok?'已复制，可直接粘贴反馈':'复制失败，请重试'});},()=>{this.getUIContext().getPromptAction().showToast({message:'复制失败，请重试'});});})
            Button('清空记录').id('settingsClearDiagnostics').accessibilityText('清空诊断记录').width('100%').height(48).fontSize(UiFont.body).fontColor(UiColor.error).backgroundColor(UiColor.errorSoft).borderRadius(UiSpace.controlRadius).onClick(()=>{diag.clear();this.diagCount=0;this.getUIContext().getPromptAction().showToast({message:'已清空'});})
            Text('当前记录 '+this.diagCount+' 条').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
          }.padding(UiSpace.card).width('100%').backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)
        }else if(this.page==='update'){
          Column({space:14}){
            Text('当前版本 '+this.version).fontSize(UiFont.item).fontColor(UiColor.text).width('100%')
            Text('选择检查来源后点“检查更新”。直连失败会自动回退到镜像。').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
            Row({space:10}){this.channelChip('GitHub 直连',0);this.channelChip('GitHub 镜像',1)}.width('100%')
            Button(this.updateState==='checking'?'正在检查…':'检查更新').id('settingsCheckUpdate').accessibilityText(this.updateState==='checking'?'正在检查更新':'检查更新').width('100%').height(50).fontSize(UiFont.body).fontColor(UiColor.onPrimary).backgroundColor(UiColor.primary).borderRadius(UiSpace.controlRadius).enabled(this.updateState!=='checking'&&!this.downloading).onClick(()=>{this.runCheckUpdate();})
            if(this.updateMessage.length>0){Text(this.updateMessage).fontSize(UiFont.bodySm).fontColor(this.updateState==='error'?UiColor.error:UiColor.text).width('100%')}
            if(this.updateState==='available'&&this.updateNotes.length>0){Text(this.updateNotes).fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')}
            if(this.updateState==='available'||this.updateState==='downloading'||this.updateState==='done'){
              Text('下载来源').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
              Button('从 GitHub 直连下载').id('settingsDownloadDirect').accessibilityText('从 GitHub 直连下载').width('100%').height(48).fontSize(UiFont.body).fontColor(UiColor.onPrimary).backgroundColor(UiColor.primary).borderRadius(UiSpace.controlRadius).enabled(!this.downloading).onClick(()=>{this.runDownload(0);})
              Button('从 GitHub 镜像下载').id('settingsDownloadMirror').accessibilityText('从 GitHub 镜像下载').width('100%').height(48).fontSize(UiFont.body).fontColor(UiColor.primary).backgroundColor(UiColor.primarySoft).borderRadius(UiSpace.controlRadius).enabled(!this.downloading).onClick(()=>{this.runDownload(1);})
              Button('前往 HAP Store').id('settingsOpenStore').accessibilityText('前往 HAP Store').width('100%').height(48).fontSize(UiFont.body).fontColor(UiColor.text).backgroundColor(UiColor.surface).borderRadius(UiSpace.controlRadius).onClick(()=>{this.openExternalUrl(STORE_DETAIL_URL);})
              if(this.downloading||this.updateState==='done'){Progress({value:this.downloadPct,total:100,type:ProgressType.Linear}).width('100%');Text('下载进度 '+this.downloadPct+'%').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')}
              Text('安装说明：本应用没有系统级安装权限，下载完成后请到「文件」打开 下载/UUHarmony 下的 HAP，用已授权的签名方式安装。').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
            }
          }.padding(UiSpace.card).width('100%').backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)
        }else{
          Column({space:14}){
            Column({space:UiSpace.gap}){
              Row({space:UiSpace.gap}){
                Image($r('app.media.uu_icon_v27')).width(52).height(52).accessibilityLevel('no')
                Column({space:4}){
                  Text('UUHarmony').fontSize(UiFont.titleSm).fontWeight(FontWeight.Bold).fontColor(UiColor.text)
                  Text('版本 '+this.version).id('settingsVersion').fontSize(UiFont.bodySm).fontColor(UiColor.secondary)
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              }.width('100%')
              Divider().color(UiColor.divider)
              Row({space:UiSpace.gap}){
                Text('作者').fontSize(UiFont.bodySm).fontColor(UiColor.secondary).layoutWeight(1)
                Text('LEONEAST').fontSize(UiFont.bodySm).fontColor(UiColor.text)
              }.width('100%')
            }.padding(UiSpace.panel).width('100%').backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)

            Column(){
              this.aboutRow('检查更新',$r('sys.symbol.chevron_right'),'settingsCheckUpdateEntry',()=>{this.page='update';})
            }.width('100%').backgroundColor(UiColor.surface).borderRadius(UiSpace.radius).clip(true)

            Column({space:6}){
              Text('项目链接').fontSize(UiFont.caption).fontColor(UiColor.secondary).padding({left:4})
              Column(){
                this.aboutRow('GitHub 仓库',$r('sys.symbol.arrow_up_right'),'aboutGithub',()=>{this.openExternalUrl(GITHUB_REPO_URL);})
                Divider().color(UiColor.divider).margin({left:UiSpace.panel,right:UiSpace.panel})
                this.aboutRow('HAP Store',$r('sys.symbol.arrow_up_right'),'aboutStore',()=>{this.openExternalUrl(STORE_DETAIL_URL);})
              }.width('100%').backgroundColor(UiColor.surface)
                .borderRadius(UiSpace.radius).clip(true)
            }.width('100%').alignItems(HorizontalAlign.Start)
          }.width('100%')
        }
      }.width('100%').constraintSize(UiPageScaffold.content(this.page==='about'||this.page==='update'?600:undefined))}.layoutWeight(1).width('100%').align(UiPageScaffold.scrollAlign).scrollBar(BarState.Off)
    }.width('100%').height('100%').padding(UiPageScaffold.padding(this.safeTop,this.safeBottom)).backgroundColor(UiColor.background).expandSafeArea([SafeAreaType.SYSTEM],[SafeAreaEdge.TOP,SafeAreaEdge.BOTTOM])
  }
}
