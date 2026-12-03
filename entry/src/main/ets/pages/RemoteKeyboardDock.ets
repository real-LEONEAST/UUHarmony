import { UiColor } from './UiFoundation';
import { RemoteImeClient } from './RemoteImeClient';
import { inputMethod } from '@kit.IMEKit';
import { ComputerKey, COMPUTER_ROWS, FUNCTION_ROWS, MODIFIER_KEYS, NUMBER_ROWS } from './RemoteKeyboardKeys';
import { validCommittedText } from './MobileInput';
import { MOBILE_TEXT_DOCK_HEIGHT } from './RemotePresentationModel';

// Dock padding, the mode bar, modifiers, page buttons and gaps around the key grid.
const COMPUTER_GRID_INSET:number=138;
const KEY_ROW_GAP:number=4;

class DockCombo {
  label:string;modifiers:number[];code:number;
  constructor(label:string,modifiers:number[],code:number){this.label=label;this.modifiers=modifiers;this.code=code;}
}
@Component
export struct RemoteKeyboardDock {
  @Link composing:boolean;
  @Link batchMode:boolean;
  @Prop @Watch('gateChanged') available:boolean=false;
  @Prop @Watch('resetChanged') resetToken:number=0;
  @Prop nativeOnly:boolean=false;
  @Prop modifiers:string='';
  @Prop hint:string='手机选词后即时上屏；外接键盘原生转发。';
  @Prop maxHeight:number=280;
  @Prop @Watch('imeVisibilityChanged') imeVisible:boolean=false;
  onModifier:(key:number)=>void=()=>{};
  onKey:(key:number,label:string)=>void=()=>{};
  onCombo:(modifiers:number[],key:number,label:string)=>void=()=>{};
  onClear:()=>void=()=>{};
  onCommit:(text:string)=>boolean=()=>false;
  onSendDraft:(text:string)=>boolean=()=>false;
  onImeKey:(key:number,count:number)=>boolean=()=>false;
  onPhysicalKey:(event:KeyEvent)=>boolean=()=>false;
  canInput:()=>boolean=()=>false;
  inputEpoch:()=>number=()=>0;
  onReset:()=>void=()=>{};
  onClose:()=>void=()=>{};
  onFocusChange:(focused:boolean)=>void=()=>{};
  @State private page:number=0;
  @State private previewText:string='';
  @State private imeStatus:string='点此打开输入法';
  @State private nativeInput:boolean=false;
  @State private numberPad:boolean=false;
  @State private computerPage:number=0;
  @State private draft:string='';
  @State private draftComposing:boolean=false;
  @State private draftReady:boolean=false;
  private draftEditor:TextAreaController=new TextAreaController();
  private computerSwiper:SwiperController=new SwiperController();
  private pendingActivation:boolean=false;
  private imeEpoch:number=-1;
  private focused:boolean=false;
  private visible:boolean=false;
  private ime:RemoteImeClient|undefined=undefined;
  private imeStopped:Promise<void>=Promise.resolve();
  private focusTimer:number=-1;
  private focusRevision:number=0;
  private focusRetries:number=0;
  private keyboardReason:inputMethod.RequestKeyboardReason=inputMethod.RequestKeyboardReason.TOUCH;
  aboutToAppear():void {this.visible=true;this.nativeInput=this.nativeOnly;this.page=this.nativeOnly?1:0;this.focusTimer=setTimeout(()=>this.activate(false),150);}
  aboutToDisappear():void {
    this.visible=false;this.cancelFocus();
    if(this.editingDraft()){this.stopDraftEditing();}
    this.stopIme();this.onFocusChange(false);this.onReset();
  }
  private compactTextBar():boolean {return !this.nativeOnly&&this.page===0;}
  private editingDraft():boolean {return this.compactTextBar()&&this.batchMode;}
  private cancelFocus():void {
    this.focusRevision++;
    if(this.focusTimer>=0){clearTimeout(this.focusTimer);this.focusTimer=-1;}
  }
  private stopIme():void {
    this.pendingActivation=false;
    const old=this.ime;
    this.ime=undefined;
    if(old){this.imeStopped=old.stop();}
    this.previewText='';
    this.composing=false;
  }
  private stopDraftEditing():void {
    this.draftReady=false;
    this.draftComposing=false;
    try{this.draftEditor.stopEditing();}catch(_){}
  }
  private gateChanged():void {
    if(!this.available){
      this.cancelFocus();
      this.stopIme();
      if(this.editingDraft()){this.stopDraftEditing();}
      this.draft='';
      this.onReset();
      this.imeStatus='输入已暂停，恢复后点此继续';
    }else if(this.visible&&this.page===0&&!this.nativeInput){
      if(this.editingDraft()){this.draftReady=true;}else{this.activate(false);}
    }
  }
  private imeVisibilityChanged():void {this.ime?.visibility(this.imeVisible);}
  private resetChanged():void {
    if(!this.editingDraft()&&this.imeEpoch!==this.inputEpoch()){
      this.stopIme();
      this.imeStatus='输入已重置，点此继续';
    }
  }
  private activate(touched:boolean=true):void {
    if(!this.visible){return;}
    this.cancelFocus();
    this.stopIme();this.onReset();
    // ArkUI delivers @Watch(resetToken) before the asynchronous focus callback.
    // Mark the reset we just requested as current before requesting focus, or
    // the watch cancels pendingActivation and no IME attachment is ever made.
    this.imeEpoch=this.inputEpoch();this.nativeInput=this.nativeOnly;this.page=this.nativeOnly?1:0;
    if(this.editingDraft()){this.focusDraft();return;}
    this.pendingActivation=true;
    this.keyboardReason=touched?inputMethod.RequestKeyboardReason.TOUCH:inputMethod.RequestKeyboardReason.OTHER;
    this.focusRetries=0;
    this.focusTimer=setTimeout(()=>this.focusReceiver(),32);
  }
  private focusDraft():void {
    this.draftReady=false;
    const revision=this.focusRevision;
    // A late detach from the live IME must finish before ArkUI attaches the native editor.
    this.imeStopped.then(()=>{
      if(revision!==this.focusRevision||!this.visible||!this.available||!this.editingDraft()){return;}
      this.draftReady=true;
      this.focusTimer=setTimeout(()=>{
        if(revision!==this.focusRevision||!this.visible||!this.available||!this.editingDraft()){return;}
        try{this.getUIContext().getFocusController().requestFocus('remoteDraftText');}catch(_){}
      },32);
    });
  }
  private toggleInputMode():void {
    if(this.editingDraft()){this.stopDraftEditing();}
    this.batchMode=!this.batchMode;
    this.activate();
  }
  private updateDraft(text:string,preview?:PreviewText):void {
    if(!this.editingDraft()||!this.available||!this.draftReady){return;}
    this.draftComposing=!!preview?.value;
    if(!this.draftComposing){this.draft=text;}
  }
  private sendDraft():void {
    if(!this.editingDraft()||!this.available||this.draftComposing||!validCommittedText(this.draft)){return;}
    if(this.onSendDraft(this.draft)){this.draft='';}
    else{this.getUIContext().getPromptAction().showToast({message:'发送未受理，文字已保留'});}
  }
  private focusReceiver():void {
    if(!this.visible){return;}
    // UIContext.FocusController.requestFocus returns void; the actual focus
    // callback, not a synthetic return value, is the source of truth.
    try{this.getUIContext().getFocusController().requestFocus('remoteText');}catch(_){this.imeStatus='未能获得输入焦点，点此重试';}
    if(!this.focused){if(this.focusRetries++<1){this.focusTimer=setTimeout(()=>this.focusReceiver(),40);}else{this.pendingActivation=false;this.imeStatus='未能获得输入焦点，点此重试';}return;}
    if(this.focused){this.attachIme();}
  }
  private attachIme():void {
    if(!this.pendingActivation){return;}this.pendingActivation=false;
    if(this.nativeOnly||this.page!==0||!this.canInput()){return;}
    const epoch=this.inputEpoch();this.imeEpoch=epoch;
    const client=new RemoteImeClient((text:string)=>this.onCommit(text),(key:number,count:number)=>this.onImeKey(key,count),
      ()=>this.visible&&this.focused&&this.page===0&&!this.nativeInput&&epoch===this.inputEpoch()&&this.canInput(),
      ()=>{if(this.ime===client){this.previewText=client.model.preview;this.composing=client.model.composing;}},
      (status:string)=>{if(this.ime===client){this.imeStatus=status;}},()=>this.onReset());
    this.ime=client;client.start(this.getUIContext(),this.keyboardReason);
  }
  private editorBlur():void {
    this.focused=false;this.onFocusChange(false);
    if(this.editingDraft()){return;}
    this.stopIme();this.onReset();
  }
  private physical(event:KeyEvent):boolean {
    if(event.keySource!==KeySource.Keyboard||(event.type!==KeyType.Down&&event.type!==KeyType.Up)){return false;}
    if(!this.nativeInput){this.nativeInput=true;this.stopIme();this.onReset();this.imeStatus='外接键盘原生转发；点此返回手机输入法。';}
    // Pre-IME consumption prevents the same physical key from also committing
    // text through the local IME. Unknown/system keys never become local text.
    this.onPhysicalKey(event);return true;
  }
  private combos:DockCombo[]=[new DockCombo('全选 Ctrl+A',[162],65),new DockCombo('复制 Ctrl+C',[162],67),new DockCombo('粘贴 Ctrl+V',[162],86),new DockCombo('撤销 Ctrl+Z',[162],90),new DockCombo('重做 Ctrl+Y',[162],89),new DockCombo('切换窗口 Alt+Tab',[164],9),new DockCombo('显示桌面 Win+D',[91],68)];
  private close():void {
    this.cancelFocus();
    if(this.editingDraft()){this.stopDraftEditing();}
    this.stopIme();this.onReset();this.onClose();
  }
  private choose(page:number):void {
    if(page===0){this.activate();return;}
    this.cancelFocus();
    if(this.editingDraft()){this.stopDraftEditing();}
    this.stopIme();this.onReset();this.page=page;
    this.focusRetries=0;
    this.focusTimer=setTimeout(()=>this.focusReceiver(),32);
  }
  private pressKey(key:ComputerKey):void {
    if(key.modifier.length){this.onModifier(key.code);}else{this.onKey(key.code,key.label);}
  }
  private selected(key:ComputerKey):boolean {return key.modifier.length>0&&this.modifiers.includes(key.modifier);}
  private computerKeyHeight():number {
    const rows=COMPUTER_ROWS.length;
    const available=this.maxHeight-COMPUTER_GRID_INSET-(rows-1)*KEY_ROW_GAP;
    return Math.max(30,Math.min(40,Math.floor(available/rows)));
  }
  private computerGridHeight():number {
    const rows=COMPUTER_ROWS.length;
    return Math.min(rows*this.computerKeyHeight()+(rows-1)*KEY_ROW_GAP,Math.max(32,this.maxHeight-COMPUTER_GRID_INSET));
  }
  private selectComputerPage(index:number):void {
    if(this.numberPad){
      this.computerPage=index;
      this.numberPad=false;
    }else{
      this.computerSwiper.changeIndex(index,true);
    }
  }
  @Builder
  tab(label:string,index:number){
    Button(label,{type:ButtonType.Normal}).focusOnTouch(false).id('keyboardTab'+index).layoutWeight(1).fontSize(13).height(34).padding(0)
      .backgroundColor(this.page===index?UiColor.primarySoft:Color.Transparent).fontColor(this.page===index?UiColor.primary:UiColor.secondary)
      .fontWeight(this.page===index?FontWeight.Medium:FontWeight.Regular).borderRadius(8)
      .accessibilityText(label+(this.page===index?'，已选择':'')).onClick(()=>this.choose(index))
  }
  @Builder
  computerPageButton(label:string,pageIndex:number){
    Button(label,{type:ButtonType.Normal}).focusOnTouch(false).id(pageIndex===0?'keyboardCharactersPage':'keyboardDirectionsPage')
      .height(24).padding({left:12,right:12}).fontSize(11).borderRadius(12)
      .fontColor(!this.numberPad&&this.computerPage===pageIndex?UiColor.primary:UiColor.secondary)
      .backgroundColor(!this.numberPad&&this.computerPage===pageIndex?UiColor.primarySoft:Color.Transparent)
      .accessibilityText(label+(!this.numberPad&&this.computerPage===pageIndex?'，已选择':''))
      .onClick(()=>this.selectComputerPage(pageIndex))
  }
  @Builder
  clearModifiersButton(){
    Button('清除',{type:ButtonType.Normal}).focusOnTouch(false).id('clearModifiers').height(28).fontSize(11)
      .padding({left:8,right:8}).fontColor(UiColor.primary).backgroundColor(UiColor.primarySoft)
      .accessibilityText('清除已选择的修饰键').onClick(()=>this.onClear())
  }
  @Builder
  modifierBar(){
    Row({space:KEY_ROW_GAP}){
      Button(!this.available?'输入已暂停':this.modifiers.length>0?'清除组合':this.numberPad?'返回键盘':'小键盘',{type:ButtonType.Normal})
        .focusOnTouch(false).id(this.modifiers.length>0?'clearModifiers':'toggleNumberPad').layoutWeight(1.8)
        .height(36).fontSize(12).padding(0).borderRadius(7).fontColor(UiColor.primary)
        .backgroundColor(UiColor.primarySoft).enabled(this.available&&!this.composing)
        .onClick(()=>{if(this.modifiers.length>0){this.onClear();}else{this.numberPad=!this.numberPad;}})
      ForEach(MODIFIER_KEYS,(key:ComputerKey)=>{
        Row(){this.keyCap(key,36)}.layoutWeight(key.weight)
      },(key:ComputerKey)=>key.code.toString())
    }.width('100%').height(36)
  }
  @Builder
  keyCap(key:ComputerKey,height:number,direction:boolean=false){
    Button(key.label,{type:ButtonType.Normal}).focusOnTouch(false).id('computerKey'+key.code).width('100%').height(height)
      .fontSize(direction?21:key.label.length>=4?11:13).fontWeight(FontWeight.Medium).padding(1).borderRadius(7)
      .backgroundColor(this.selected(key)?UiColor.primary:direction?UiColor.primarySoft:UiColor.neutralSoft)
      .fontColor(this.selected(key)?UiColor.onPrimary:direction?UiColor.primary:UiColor.text)
      .border({width:1,color:this.selected(key)?UiColor.primary:UiColor.divider,radius:7})
      .accessibilityText(key.accessibilityLabel+(this.selected(key)?'，已选择':''))
      .enabled(this.available&&!this.composing).onClick(()=>this.pressKey(key))
  }
  @Builder
  keyRow(keys:ComputerKey[],height:number){
    Row({space:KEY_ROW_GAP}){
      ForEach(keys,(key:ComputerKey)=>{Row(){this.keyCap(key,height,key.code>=37&&key.code<=40)}.layoutWeight(key.weight)},
        (key:ComputerKey)=>key.code.toString())
    }.width('100%')
  }
  @Builder
  matrix(rows:ComputerKey[][],height:number){
    Column({space:KEY_ROW_GAP}){ForEach(rows,(row:ComputerKey[],index:number)=>{
      this.keyRow(row,height)
    },(_row:ComputerKey[],index:number)=>index.toString())}.width('100%')
  }
  @Builder
  keyboardGrid(rows:ComputerKey[][]){
    Scroll(){this.matrix(rows,this.computerKeyHeight())}.width('100%').height(this.computerGridHeight()).scrollBar(BarState.Auto)
  }
  @Builder
  closeButton(){
    Button({type:ButtonType.Normal}){
      Text('×').fontSize(22).fontColor(UiColor.secondary).textAlign(TextAlign.Center).width('100%')
    }.focusOnTouch(false).id('closeKeyboard').accessibilityText('关闭键盘').padding(0)
      .backgroundColor(UiColor.neutralSoft).width(36).height(40).borderRadius(8).onClick(()=>this.close())
  }
  build(){
    Column({space:this.compactTextBar()?0:this.page===1?6:8}){
      Row({space:4}){
        if(this.compactTextBar()){
          Button(this.batchMode?'整段发送 ⇄':'实时输入 ⇄',{type:ButtonType.Normal}).id('keyboardInputMode')
            .focusOnTouch(false).width(78).height(40).padding(0).fontSize(12)
            .fontColor(UiColor.primary).backgroundColor(UiColor.primarySoft).borderRadius(8)
            .accessibilityText(this.batchMode?'整段发送，轻点切换到实时输入':'实时输入，轻点切换到整段发送')
            .onClick(()=>this.toggleInputMode())
        }
        if(this.editingDraft()){
          TextArea({text:this.draft,placeholder:this.available?'输入文字':'输入已暂停',controller:this.draftEditor})
            .id('remoteDraftText').layoutWeight(1).height(40).padding({left:8,right:8,top:9,bottom:9})
            .fontSize(14).fontColor(UiColor.text).placeholderColor(UiColor.secondary).backgroundColor(UiColor.neutralSoft)
            .borderRadius(8).maxLength(4096).enterKeyType(EnterKeyType.NEW_LINE)
            .enabled(this.available&&this.draftReady)
            .onChange((text:string,preview?:PreviewText)=>this.updateDraft(text,preview))
          Button('发送',{type:ButtonType.Normal}).id('sendRemoteDraft').focusOnTouch(false)
            .width(44).height(40).padding(0).fontSize(13).fontColor(UiColor.onPrimary).backgroundColor(UiColor.primary)
            .borderRadius(8).enabled(this.available&&!this.draftComposing&&validCommittedText(this.draft))
            .onClick(()=>this.sendDraft())
        }else{
          Text(!this.compactTextBar()?'输入法':this.composing?this.previewText:this.nativeInput?'外接键盘模式 · 点此使用手机输入法':this.imeStatus)
            .id('remoteText').focusable(true).focusOnTouch(true).layoutWeight(1).height(this.compactTextBar()?40:34)
            .maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis}).fontSize(this.compactTextBar()?14:13)
            .textAlign(this.compactTextBar()?TextAlign.Start:TextAlign.Center)
            .fontColor(this.composing?UiColor.text:UiColor.secondary)
            .backgroundColor(this.compactTextBar()?UiColor.neutralSoft:Color.Transparent).borderRadius(8).padding({left:8,right:8})
            .onClick(()=>this.activate()).onFocus(()=>{this.focused=true;this.onFocusChange(true);this.attachIme();}).onBlur(()=>this.editorBlur())
            .onKeyPreIme((event:KeyEvent)=>this.physical(event))
        }
        if(this.compactTextBar()){
          Button({type:ButtonType.Normal}){
            SymbolGlyph($r('sys.symbol.keyboard')).fontSize(20).fontColor([UiColor.text]).accessibilityLevel('no')
          }.id('openComputerKeyboard').accessibilityText('电脑键盘与快捷键').focusOnTouch(false).padding(0)
            .width(36).height(40).borderRadius(8).backgroundColor(UiColor.neutralSoft).onClick(()=>this.choose(1))
          this.closeButton()
        }else{
          this.tab('快捷键',2)
          this.tab('电脑键盘',1)
          this.closeButton()
        }
      }.width('100%')
      if(this.page===1){
        this.modifierBar()
        if(this.numberPad){
          this.keyboardGrid(NUMBER_ROWS)
        }else{
          Swiper(this.computerSwiper){
            this.keyboardGrid(COMPUTER_ROWS)
            this.keyboardGrid(FUNCTION_ROWS)
          }.id('computerKeyboardPages').width('100%').height(this.computerGridHeight()).clip(true)
            .indicator(false).loop(false).duration(220).index(this.computerPage).onChange((index:number)=>{this.computerPage=index;})
        }
        Row({space:8}){this.computerPageButton('字符键',0);this.computerPageButton('功能与方向',1)}
          .width('100%').height(24).justifyContent(FlexAlign.Center)
      }else if(this.page===2){
        Scroll(){Column({space:9}){
          Flex({wrap:FlexWrap.Wrap}){ForEach(this.combos,(combo:DockCombo)=>{
            Button(combo.label,{type:ButtonType.Normal}).focusOnTouch(false).id('combo'+combo.modifiers[0]+'_'+combo.code).fontSize(12).fontColor(UiColor.text).backgroundColor(UiColor.neutralSoft).border({width:1,color:UiColor.divider}).borderRadius(9)
              .height(40).padding({left:14,right:14}).margin({right:7,bottom:7}).enabled(this.available&&!this.composing).onClick(()=>this.onCombo(combo.modifiers,combo.code,combo.label))
          },(combo:DockCombo)=>combo.label)}.width('100%')
          if(!this.available){Text('远程输入已暂停').fontSize(11).fontColor(UiColor.warning).width('100%')}
          if(this.modifiers.length>0){
            Row(){
              Text(this.modifiers+' · 下一键生效').fontSize(11).fontColor(UiColor.primary)
              Blank()
              this.clearModifiersButton()
            }.width('100%')
          }
        }.width('100%')}.constraintSize({maxHeight:Math.max(36,this.maxHeight-68)})
          .width('100%').scrollBar(BarState.Auto)
      }
    }.id('remoteKeyboardDock').padding(this.compactTextBar()?5:10).width('100%')
      .height(this.compactTextBar()?MOBILE_TEXT_DOCK_HEIGHT:'auto').constraintSize({maxHeight:this.maxHeight})
      .backgroundColor(UiColor.surface).foregroundColor(UiColor.text).borderRadius(12).border({width:1,color:UiColor.divider}).clip(true)
      .onTouch((e:TouchEvent)=>e.stopPropagation())
  }
}
