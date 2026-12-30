import { UiColor, UiFont, UiSpace, UiPageHeader, UiStatusBadge, uiPalette } from './UiFoundation';
import { AdvancedClient, AdvancedView, ClipboardPushResult, clipLog } from './AdvancedClient';
import { ScreenRow } from './DisplayModel';
import { SharedFileTransfer } from './SharedFileTransfer';
import { common } from '@kit.AbilityKit';

@Component
export struct AdvancedPanel {
  @Require @Prop client:AdvancedClient;
  @Prop initialPage:number=0;
  @Prop desktopControls:boolean=false;
  @Prop maxPanelHeight:number=0;
  @Link fileBrowsing:boolean;
  onClose:()=>void=()=>{};
  onPrivacy:()=>void=()=>{};
  private pcShrinkWrap():boolean { return this.desktopControls && this.maxPanelHeight > 0 && this.page !== 3; }
  private pcBodyMaxHeight():number { return Math.max(120, this.maxPanelHeight - 32 - 48 - 12); }
  @State private view:AdvancedView=new AdvancedView();
  @State private page:number=0;
  @State private volume:number=0.8;
  private timer:number=-1;
  aboutToAppear():void {
    this.page=this.initialPage;
    this.client.setForeground(true);this.client.files.setForeground(true);
    const context=this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.client.files.setContext(context);
    this.client.observe((v:AdvancedView)=>{this.view=v;this.volume=v.volume;});
    this.client.refresh();this.timer=setInterval(()=>this.client.refresh(),1000);
  }
  aboutToDisappear():void {if(this.timer>=0){clearInterval(this.timer);this.timer=-1;}this.client.observe(undefined);}
  @Builder
  screenTools(){
    Text('远程显示器').fontSize(UiFont.heading).fontColor(UiColor.text).width('100%')
    Text(this.view.screenText).fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
    if(this.view.controls){
      ForEach(this.view.controls.screens,(screen:ScreenRow)=>{
        Column({space:10}){
          Text(screen.name||('显示器 '+(screen.id+1))).fontSize(UiFont.body).fontColor(UiColor.text).fontWeight(FontWeight.Medium).width('100%')
          Text(`${screen.native.width}×${screen.native.height} · ${screen.native.height>screen.native.width?'竖屏':'横屏'}${screen.primary?' · 主屏幕':''}`).fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
          Button(this.view.controls?.requestedScreen===screen.id&&!!this.view.controls?.displayError?'重试该屏幕':'显示此屏幕')
            .id('switchScreen'+screen.id).constraintSize({minHeight:48}).width('100%')
            .backgroundColor(this.view.controls?.selectedScreen===screen.id?UiColor.primary:UiColor.neutralSoft)
            .fontColor(this.view.controls?.selectedScreen===screen.id?UiColor.onPrimary:UiColor.text)
            .accessibilityText('切换到'+(screen.name||'显示器 '+(screen.id+1)))
            .accessibilitySelected(this.view.controls?.selectedScreen===screen.id)
            .enabled(!!this.view.controls?.switchCommandSupported&&!this.view.screenBusy&&!this.view.controls?.displayPending)
            .onClick(()=>this.client.switchScreen(screen.id))
        }.padding(14).width('100%').borderRadius(UiSpace.radius).backgroundColor(UiColor.neutralSoft)
      },(screen:ScreenRow)=>screen.id.toString())
    }
    Divider().color(UiColor.divider)
    Button('防窥模式与壁纸',{type:ButtonType.Normal}).id('advancedPrivacy').accessibilityText('防窥模式与壁纸').constraintSize({minHeight:48}).width('100%').borderRadius(UiSpace.controlRadius).backgroundColor(UiColor.neutralSoft).fontColor(UiColor.text).onClick(this.onPrivacy)
  }
  @Builder
  audioTools(){
    Text('本地远程音频').fontSize(UiFont.heading).fontColor(UiColor.text).width('100%')
    Row({ space: UiSpace.gapSm }) {
      Button(this.view.audioEnabled ? '停止播放' : '启用播放', { type: ButtonType.Normal })
        .id('audioEnable').layoutWeight(1).height('auto').constraintSize({ minHeight: 48 }).padding(6)
        .fontSize(UiFont.bodySm).borderRadius(UiSpace.controlRadius).fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft)
        .onClick(() => this.client.configureAudio(!this.view.audioEnabled, this.view.audioMuted, this.volume))
      Button(this.view.audioMuted ? '取消本地静音' : '本地静音', { type: ButtonType.Normal })
        .id('audioMute').layoutWeight(1).height('auto').constraintSize({ minHeight: 48 }).padding(6)
        .fontSize(UiFont.bodySm).borderRadius(UiSpace.controlRadius).fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft)
        .onClick(() => this.client.configureAudio(this.view.audioEnabled, !this.view.audioMuted, this.volume))
    }.width('100%')
    Text(`本地音量 ${Math.round(this.volume*100)}%`).fontSize(UiFont.caption).fontColor(UiColor.text).width('100%')
    Slider({value:this.volume,min:0,max:1,step:0.05}).accessibilityText('本地音量').selectedColor(UiColor.primary).trackColor(UiColor.neutralSoft).blockColor(UiColor.text).onChange((value:number,mode:SliderChangeMode)=>{this.volume=value;if(mode===SliderChangeMode.End||mode===SliderChangeMode.Click){this.client.configureAudio(this.view.audioEnabled,this.view.audioMuted,value);}})
    Text(this.view.audioText).id('audioStatus').fontSize(UiFont.captionSm).fontColor(UiColor.text).width('100%')
  }
  @State private showClipDetails:boolean=false;
  private listenerLabel():string{
    if(this.view.listenBusy){return '启动中';}
    if(this.view.listenFailed){return '启动失败';}
    if(this.view.statusFailed){return '状态未知';}
    if(!this.view.listening){return '未启动';}
    return this.view.persistent?'持续接收':'限时接收';
  }
  @Builder
  clipHeading(icon:Resource,label:string){
    Row({space:UiSpace.gapSm}){
      SymbolGlyph(icon).fontSize(UiFont.heading).fontColor([UiColor.primary]).accessibilityLevel('no')
      Text(label).fontSize(UiFont.body).fontColor(UiColor.text).fontWeight(FontWeight.Medium).layoutWeight(1)
    }.width('100%')
  }
  @Builder
  clipboardTools(){
    Column({space:UiSpace.gap}){
      Column({space:UiSpace.gap}){
        Row({space:UiSpace.gapSm}){
          Text(this.client.desktopClipboard?this.client.clipboardHost+' 剪贴板':'文本剪贴板')
            .fontSize(UiFont.heading).fontWeight(FontWeight.Medium).fontColor(UiColor.text).layoutWeight(1)
          UiStatusBadge({label:this.listenerLabel(),tone:this.view.listening&&!this.view.listenFailed&&!this.view.statusFailed?'online':'unknown'})
            .id('clipboardListenerStatus')
        }.width('100%')
        Text(this.view.clipText).id('clipboardStatus').fontSize(UiFont.bodySm).fontColor(this.view.listenFailed||this.view.statusFailed?UiColor.warning:UiColor.secondary).width('100%')
        if(this.view.autoClipboard||this.view.listenFailed||this.view.statusFailed){
          Button('重试启动监听',{type:ButtonType.Normal}).id('retryClipboard')
            .fontSize(UiFont.item).borderRadius(UiSpace.controlRadius).fontColor(UiColor.primary)
            .backgroundColor(UiColor.primarySoft).width('100%').constraintSize({minHeight:44})
            .enabled(!this.view.listenBusy&&!this.view.virtualBusy).onClick(()=>this.client.retryClipboardListen())
        }
      }.padding(UiSpace.panel).width('100%').borderRadius(UiSpace.radius).backgroundColor(uiPalette(true).surface)
      if(this.view.virtualVersion>0){
        Column({space:UiSpace.gap}){
          this.clipHeading($r('sys.symbol.doc'),'确认接收 Windows 文件')
          Text('1 个文件 · '+this.view.virtualBytes+' 字节。确认后将请求文件内容，保存至应用接收区并替换本机剪贴板。同名文件不会覆盖。')
            .fontSize(UiFont.bodySm).fontColor(UiColor.text).width('100%')
          Row({space:UiSpace.gapSm}){
            Button('取消',{type:ButtonType.Normal}).fontSize(UiFont.item).fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft)
              .borderRadius(UiSpace.controlRadius).layoutWeight(1).constraintSize({minHeight:48}).onClick(()=>this.client.cancelVirtualFile())
            Button('确认接收',{type:ButtonType.Normal}).id('confirmVirtualFile').fontSize(UiFont.item).fontColor(UiColor.onPrimary)
              .backgroundColor(UiColor.primary).borderRadius(UiSpace.controlRadius).layoutWeight(1).constraintSize({minHeight:48})
              .onClick(()=>this.client.confirmVirtualFile())
          }.width('100%')
        }.padding(UiSpace.panel).width('100%').borderRadius(UiSpace.radius).backgroundColor(UiColor.primarySoft)
      }
      Column({space:UiSpace.gap}){
        this.clipHeading($r('sys.symbol.gearshape'),'同步偏好')
        Row({space:UiSpace.gapSm}){
          Text(this.client.desktopClipboard?'自动同步剪贴板':'自动同步纯文本').fontSize(UiFont.item).fontColor(UiColor.text).layoutWeight(1)
          Toggle({type:ToggleType.Switch,isOn:this.view.autoClipboard}).id('autoClipboard')
            .accessibilityText(this.client.desktopClipboard?'自动同步剪贴板':'自动同步纯文本').enabled(!this.view.virtualBusy)
            .onChange((on:boolean)=>this.client.setAutoClipboard(on))
        }.width('100%')
        if(this.client.desktopClipboard){
          Divider().color(UiColor.divider)
          Row({space:UiSpace.gapSm}){
            Column({space:4}){
              Text('剪贴板图片同步').fontSize(UiFont.item).fontColor(UiColor.text).width('100%')
              Text('仅接收 1 MiB 以内的纯图片，跳过复合对象预览。关闭后仍可同步文本。')
                .fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
            }.layoutWeight(1)
            Toggle({type:ToggleType.Switch,isOn:this.view.imageSync}).id('clipboardImageSync')
              .accessibilityText('剪贴板图片同步').onChange((on:boolean)=>this.client.setImageSync(on))
          }.width('100%')
        }
      }.padding(UiSpace.panel).width('100%').borderRadius(UiSpace.radius).backgroundColor(uiPalette(true).surface)
      Column({space:UiSpace.gap}){
        this.clipHeading($r('sys.symbol.arrow_down'),'快捷操作')
        if(!this.view.autoClipboard){
          Text('开启后请在 60 秒内从远端复制，再点获取。').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
          Button(this.view.listening?'续开 60 秒接收窗口':'开启 60 秒接收窗口',{type:ButtonType.Normal})
            .borderRadius(UiSpace.controlRadius).fontColor(UiColor.primary).backgroundColor(UiColor.primarySoft)
            .fontSize(UiFont.item).width('100%').constraintSize({minHeight:48}).id('listenClipboard')
            .enabled(!this.view.listenBusy&&!this.view.virtualBusy).onClick(()=>this.client.retryClipboardListen())
        }
        Button(this.view.virtualBusy?'正在接收文件…':'获取远端内容到本机剪贴板',{type:ButtonType.Normal})
          .borderRadius(UiSpace.buttonRadius).fontColor(UiColor.onPrimary).backgroundColor(UiColor.primary)
          .fontSize(UiFont.item).width('100%').constraintSize({minHeight:48}).id('applyRemoteClipboard')
          .enabled(!this.view.virtualBusy).onClick(()=>this.client.applyRemoteClipboard())
        Divider().color(UiColor.divider)
        Row({space:UiSpace.gapSm}){
          Column({space:4}){
            Text('鸿蒙 → '+this.client.clipboardHost).fontSize(UiFont.item).fontColor(UiColor.text).width('100%')
            Text(this.client.desktopClipboard?'发送文本或确认上传本机文件':'发送本机纯文本').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
          }.layoutWeight(1)
          PasteButton({icon:PasteIconStyle.LINES,text:PasteDescription.PASTE,buttonType:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).padding({top:UiSpace.gap,bottom:UiSpace.gap,left:UiSpace.page,right:UiSpace.page}).onClick((event:ClickEvent,result:PasteButtonOnClickResult)=>{if(result===PasteButtonOnClickResult.SUCCESS){clipLog('paste_button_ok');this.client.pushLocalClipboardNow().then((res:ClipboardPushResult)=>{this.getUIContext().getPromptAction().showToast({message:res.message,duration:2000});}).catch(()=>{this.getUIContext().getPromptAction().showToast({message:'剪贴板发送未完成，请重试',duration:2000});});}else{clipLog('paste_button_denied');this.getUIContext().getPromptAction().showToast({message:'剪贴板未获系统授权，请重试',duration:2000});}})
        }.width('100%')
        if(this.client.desktopClipboard){
          Text('普通文件每批最多 8 个，共 128 MiB。'+(this.client.clipboardHost==='Windows'?'Windows 虚拟文件仅支持单个，最多 1 MiB。':''))
            .fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
        }
      }.padding(UiSpace.panel).width('100%').borderRadius(UiSpace.radius).backgroundColor(uiPalette(true).surface)
      Column({space:UiSpace.gapSm}){
        Button({type:ButtonType.Normal}){
          Row({space:UiSpace.gapSm}){
            Text('诊断摘要').fontSize(UiFont.item).fontWeight(FontWeight.Medium).fontColor(UiColor.text).layoutWeight(1)
            Text(this.showClipDetails?'收起':'查看详情').fontColor(UiColor.primary).fontSize(UiFont.caption)
            SymbolGlyph(this.showClipDetails?$r('sys.symbol.chevron_up'):$r('sys.symbol.chevron_down')).fontSize(UiFont.caption).fontColor([UiColor.secondary]).accessibilityLevel('no')
          }.width('100%')
        }.width('100%').backgroundColor(Color.Transparent).constraintSize({minHeight:44})
          .accessibilityText(this.showClipDetails?'收起诊断摘要':'展开诊断摘要').onClick(()=>{this.showClipDetails=!this.showClipDetails;})
        Text('已写入 '+this.view.writeOk+'   ·   未完成 '+this.view.writeFail+'   ·   跳过 '+this.view.writeSkip)
          .fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
        if(this.showClipDetails){
          Divider().color(UiColor.divider)
          Text(this.view.clipStats).id('clipboardDiagnostics').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
        }
      }.padding(UiSpace.panel).width('100%').borderRadius(UiSpace.radius).backgroundColor(uiPalette(true).surface)
      Button('关闭同步并清除缓存',{type:ButtonType.Normal}).fontSize(UiFont.item).borderRadius(UiSpace.buttonRadius)
        .fontColor(UiColor.error).backgroundColor(UiColor.errorSoft).constraintSize({minHeight:48}).width('100%')
        .onClick(()=>this.client.disableClipboard())
    }.width('100%').constraintSize({maxWidth:760})
  }
  @Builder
  tab(title:string,index:number){
    Button(title,{type:ButtonType.Normal}).id('advancedTab'+index).fontSize(UiFont.bodySm).height('auto').constraintSize({minHeight:48}).padding(UiSpace.gap)
      .fontColor(this.page===index?UiColor.primary:UiColor.secondary).backgroundColor(this.page===index?UiColor.primarySoft:UiColor.neutralSoft).borderRadius(UiSpace.controlRadius)
      .accessibilityText(title+(this.page===index?'，已选择':'')).onClick(()=>this.page=index)
  }
  build(){
    Column({space:UiSpace.gap}){
      if(this.page===3){SharedFileTransfer({browsing:$fileBrowsing,borrowed:true,embeddedName:'远程文件',onClose:()=>this.onClose()})}else{
      UiPageHeader({title:this.page===0?'多显示器':this.page===1?'远程声音':'剪贴板',onBack:()=>this.onClose()})
      Scroll(){Column({space:UiSpace.panel}){
        if(this.page===0){this.screenTools()}
        if(this.page===1){this.audioTools()}
        if(this.page===2){this.clipboardTools()}
      }.width('100%')}.layoutWeight(this.pcShrinkWrap() ? 0 : 1).width('100%')
        .constraintSize({ maxHeight: this.pcShrinkWrap() ? this.pcBodyMaxHeight() : undefined })
        .align(Alignment.Top).scrollBar(BarState.Off)
      }
    }.padding(UiSpace.panel).width('100%').height(this.pcShrinkWrap() ? 'auto' : '100%').backgroundColor(uiPalette(true).background).onTouch((event:TouchEvent)=>event.stopPropagation())
  }
}
