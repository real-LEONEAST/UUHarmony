import { webview } from '@kit.ArkWeb';
import { appAppearance } from './AppAppearance';
import { UiColor, UiFont, UiPageHeader, UiSpace } from './UiFoundation';
// Plain terminal transcript: no HTML, links, persistence or command history.
@Component
export struct RemoteTerminalPanel {
  @Link draft:string;
  @Prop output:string='';
  @Prop status:string='';
  @Prop ready:boolean=false;
  @Prop busy:boolean=false;
  @Prop standalone:boolean=false;
  @Prop closeLabel:string='关闭终端';
  @Prop description:string='复用当前已授权会话；仅手动提交输入。此处显示文本记录，不支持全屏终端排版。';
  onSend:(text:string,line:boolean)=>void=()=>{};
  onKey:(text:string)=>void=()=>{};
  onClose:()=>void=()=>{};
  private scroll:Scroller=new Scroller();
  private terminalWeb:webview.WebviewController=new webview.WebviewController();
  onTerminalReady:(controller:webview.WebviewController)=>void=()=>{};
  @Prop sending:boolean=false;
  @State private composing:boolean=false;

  private webMode():WebDarkMode {
    const mode=appAppearance.value();
    return mode===2?WebDarkMode.On:mode===1?WebDarkMode.Off:WebDarkMode.Auto;
  }

  @Builder private compactKey(label:string,value:string,description:string){
    Button(label).accessibilityText(description).fontColor(UiColor.text).fontSize(UiFont.caption).backgroundColor(UiColor.neutralSoft).height(36).padding({left:9,right:9}).onClick(()=>this.onKey(value))
  }
  @Builder private standaloneView(){
    Column(){
      if(!this.ready||this.status.includes('未知')||this.status.includes('未确认')){
        Text(this.status).fontSize(UiFont.label).fontColor(UiColor.secondary).width('100%').padding({left:UiSpace.gap,right:UiSpace.gap,bottom:4})
      }
      Web({src:$rawfile('terminal/index.html'),controller:this.terminalWeb}).id('terminalViewport').backgroundColor(UiColor.terminalBackground).darkMode(this.webMode())
        .verticalScrollBarAccess(false).horizontalScrollBarAccess(false)
        .javaScriptAccess(true).onlineImageAccess(false).domStorageAccess(false).databaseAccess(false).fileAccess(false).mixedMode(MixedMode.None).onPageEnd(()=>this.onTerminalReady(this.terminalWeb)).layoutWeight(1).width('100%')
      Row({space:4}){
        TextArea({text:this.draft,placeholder:'输入命令或指令'}).id('terminalStandaloneInput').accessibilityText('输入命令或指令').barState(BarState.Off)
          .fontColor(UiColor.text).placeholderColor(UiColor.secondary).caretColor(UiColor.primary).backgroundColor(UiColor.neutralSoft).height(36).layoutWeight(1).fontSize(UiFont.caption).onChange((text:string,preview:PreviewText)=>{this.draft=text;this.composing=preview!==undefined&&preview.value.length>0;}).key('terminalStandaloneInput').maxLength(2048).enabled(this.ready&&!this.busy)
        Button('发送并回车').fontColor(UiColor.onPrimary).fontSize(UiFont.caption).backgroundColor(UiColor.primary).height(36).padding({left:9,right:9}).enabled(this.ready&&!this.busy&&!this.sending&&!this.composing&&this.draft.length>0).accessibilityText('发送并回车').onClick(()=>this.onSend(this.draft,true))
      }.width('100%').padding({left:UiSpace.gap,right:UiSpace.gap})
      Scroll(){
        Row({space:2}){
          this.compactKey('↑','\u001b[A','方向键上');this.compactKey('↓','\u001b[B','方向键下');this.compactKey('←','\u001b[D','方向键左');this.compactKey('→','\u001b[C','方向键右');this.compactKey('Ctrl+C','\u0003','Ctrl 加 C');this.compactKey('Tab','\t','制表键')
          Button('Enter').fontColor(UiColor.text).fontSize(UiFont.caption).backgroundColor(UiColor.neutralSoft).height(36).padding({left:9,right:9}).accessibilityText('回车').onClick(()=>this.onKey('\r'))
          Button({type:ButtonType.Normal}){SymbolGlyph($r('sys.symbol.keyboard')).fontSize('20vp').fontColor([UiColor.text]).accessibilityLevel('no')}.backgroundColor(UiColor.neutralSoft).width(44).height(36).padding(0).accessibilityText('打开键盘').onClick(()=>{try{this.getUIContext().getFocusController().requestFocus('terminalStandaloneInput');}catch(_){}})
          this.compactKey('Esc','\u001b','退出键')
        }.padding(3).backgroundColor(UiColor.neutralSoft).borderRadius(UiSpace.sheetRadius).clip(true).enabled(this.ready&&!this.busy)
      }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).padding({left:UiSpace.gapSm,right:UiSpace.gapSm,bottom:UiSpace.gapSm,top:4})
    }.width('100%').height('100%').backgroundColor(UiColor.surface)
  }
  build(){
    if(this.standalone){this.standaloneView()}else{
      Column({space:10}){
        UiPageHeader({title:'交互终端',showBack:false,showClose:true,closeId:'closeTerminal',closeText:this.closeLabel,onClose:this.onClose})
        Text(this.status).id('terminalStatus').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
        Text(this.description).fontSize(UiFont.label).fontColor(UiColor.secondary).width('100%')
        Scroll(this.scroll){Text(this.output||'等待电脑输出…').id('terminalOutput').fontSize(UiFont.caption).fontFamily('monospace').fontColor(UiColor.terminalText).width('100%').copyOption(CopyOptions.None)}.layoutWeight(1).width('100%').scrollBar(BarState.Off).backgroundColor(UiColor.terminalBackground).padding(UiSpace.gap).borderRadius(UiSpace.controlRadius)
        TextInput({text:this.draft,placeholder:'手动输入，不保存历史'}).id('terminalDraft').accessibilityText('终端命令').fontColor(UiColor.text).placeholderColor(UiColor.secondary).caretColor(UiColor.primary).backgroundColor(UiColor.neutralSoft).border({width:1,color:UiColor.divider}).onChange((text:string)=>{this.draft=text;}).maxLength(2048).enabled(this.ready&&!this.busy)
        Row({space:UiSpace.gapSm}){Button('发送').fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).id('terminalSend').layoutWeight(1).onClick(()=>this.onSend(this.draft,false));Button('发送并回车').fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).id('terminalSendLine').layoutWeight(1).onClick(()=>this.onSend(this.draft,true))}.width('100%').enabled(this.ready&&!this.busy&&this.draft.length>0)
        Flex({wrap:FlexWrap.Wrap}){
          Button('回车').fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).onClick(()=>this.onKey('\r'));Button('Tab').accessibilityText('制表键').fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).onClick(()=>this.onKey('\t'));Button('Ctrl+C').accessibilityText('Ctrl 加 C').fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).onClick(()=>this.onKey('\u0003'));Button('↑').accessibilityText('方向键上').fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).onClick(()=>this.onKey('\u001b[A'));Button('↓').accessibilityText('方向键下').fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).onClick(()=>this.onKey('\u001b[B'));Button('←').accessibilityText('方向键左').fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).onClick(()=>this.onKey('\u001b[D'));Button('→').accessibilityText('方向键右').fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).onClick(()=>this.onKey('\u001b[C'))
        }.width('100%').enabled(this.ready&&!this.busy)
        Button('滚动到末尾').fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).fontSize(UiFont.captionSm).onClick(()=>this.scroll.scrollEdge(Edge.Bottom))
      }.width('100%').height('100%').padding(UiSpace.pageInset).backgroundColor(UiColor.surface)
    }
  }
}
