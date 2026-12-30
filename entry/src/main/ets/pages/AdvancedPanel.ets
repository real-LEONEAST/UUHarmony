import { UiColor, UiFont, UiSpace, UiPageHeader, uiPalette } from './UiFoundation';
import { AdvancedClient, AdvancedView, ClipboardPushResult } from './AdvancedClient';
import { ScreenRow } from './DisplayModel';
import { SharedFileTransfer } from './SharedFileTransfer';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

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
  @Builder
  clipboardTools(){
    Text(this.client.clipboardHost==='Mac'?'Mac 剪贴板':'手动文本剪贴板').fontSize(UiFont.heading).fontColor(UiColor.text).width('100%')
    Row({space:UiSpace.gapSm}){Text(this.client.clipboardHost==='Mac'?'自动同步剪贴板':'自动同步纯文本').fontSize(UiFont.item).fontColor(UiColor.text).layoutWeight(1);Toggle({type:ToggleType.Switch,isOn:this.view.autoClipboard}).id('autoClipboard').accessibilityText(this.client.clipboardHost==='Mac'?'自动同步剪贴板':'自动同步纯文本').onChange((on:boolean)=>this.client.setAutoClipboard(on))}.width('100%')
    if(this.client.clipboardHost==='Mac'){
      Row({space:UiSpace.gapSm}){
        Text('剪贴板图片同步').fontSize(UiFont.item).fontColor(UiColor.text).layoutWeight(1)
        Toggle({type:ToggleType.Switch,isOn:this.view.imageSync}).id('clipboardImageSync')
          .accessibilityText('剪贴板图片同步').onChange((on:boolean)=>this.client.setImageSync(on))
      }.width('100%')
      Text('仅接收 Mac 纯图片，跳过含图片预览的复合对象。关闭后仍可同步文本。文本、HTML 和图片上限 1 MiB。').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
      Text('粘贴本机文件可发送到 Mac 下载目录。接收 Mac 文件请点“获取远端内容”。文件需手动确认，每批最多 8 个、合计 128 MiB。').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
    }
    Text('鸿蒙 → '+this.client.clipboardHost).fontSize(UiFont.item).fontColor(UiColor.text).width('100%')
    Flex({wrap:FlexWrap.Wrap}){
      PasteButton({icon:PasteIconStyle.LINES,text:PasteDescription.PASTE,buttonType:ButtonType.Normal}).padding({top:UiSpace.gap,bottom:UiSpace.gap,left:UiSpace.page,right:UiSpace.page}).onClick((event:ClickEvent,result:PasteButtonOnClickResult)=>{if(result===PasteButtonOnClickResult.SUCCESS){this.client.pushLocalClipboardNow().then((res:ClipboardPushResult)=>{this.getUIContext().getPromptAction().showToast({message:res.message,duration:2000});}).catch(()=>{this.getUIContext().getPromptAction().showToast({message:'剪贴板发送未完成，请重试',duration:2000});});}else{hilog.warn(0x0303,'UUS5','paste_button_denied result=%{public}d',result);this.getUIContext().getPromptAction().showToast({message:'剪贴板未获系统授权，请重试',duration:2000});}})
      Button('确认发送本机文本',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).constraintSize({minHeight:48}).id('sendLocalClipboard').enabled(this.view.clipHasDraft).onClick(()=>this.client.sendLocalClipboard())
    }
    Text(this.client.clipboardHost+' → 鸿蒙').fontSize(UiFont.item).fontColor(UiColor.text).width('100%')
    Button('开启60秒接收窗口',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).constraintSize({minHeight:48}).id('listenClipboard').enabled(!this.view.autoClipboard).onClick(()=>this.client.listenClipboard())
    Button('获取远端内容到本机剪贴板',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).constraintSize({minHeight:48}).id('applyRemoteClipboard').onClick(()=>this.client.applyRemoteClipboard())
    Button('关闭同步并清除缓存',{type:ButtonType.Normal}).borderRadius(UiSpace.controlRadius).fontColor(UiColor.error).backgroundColor(UiColor.errorSoft).constraintSize({minHeight:48}).onClick(()=>this.client.disableClipboard())
    Text(this.view.clipText).id('clipboardStatus').fontSize(UiFont.caption).fontColor(UiColor.text).width('100%')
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
    }.padding(UiSpace.panel).width('100%').height(this.pcShrinkWrap() ? 'auto' : '100%').backgroundColor(uiPalette(true).background).foregroundColor(UiColor.text).onTouch((event:TouchEvent)=>event.stopPropagation())
  }
}
