import { UiColor, UiFont, UiSpace } from './UiFoundation';
import { RemoteImeClient } from './RemoteImeClient';
import { inputMethod } from '@kit.IMEKit';
import { ComputerKey, FULL_ROWS, CONTROL_ROWS, COMPUTER_ROWS, FUNCTION_ROWS, MODIFIER_KEYS, NUMBER_ROWS } from './RemoteKeyboardKeys';
import { validCommittedText } from './MobileInput';
import { MOBILE_TEXT_DOCK_HEIGHT } from './RemotePresentationModel';
import { DEFAULT_KEYBOARD_SHORTCUTS, KeyboardShortcut, MODIFIER_CHOICES, ModifierChoice,
  formatShortcutLabel, shortcutRows, shortcutWidth, parseCustomShortcuts, serializeCustomShortcuts,
  shortcutKeyLabelByCode } from './KeyboardShortcutModel';
import { DraftSwipeBackspaceSession, LiveSwipeAction, LiveSwipeBackspaceTracker,
  SwipeStepResult } from './SwipeBackspaceModel';

interface DraftSelectionRange {
  start:number;
  end:number;
}

// Dock padding, the mode bar, modifiers, page buttons and gaps around the key grid.
const COMPUTER_GRID_INSET:number=126;
const KEY_ROW_GAP:number=4;
// Batch ("整段发送") long-press deletes fast because it is all local state.
const BACKSPACE_REPEAT_INTERVAL:number=70;
// Live mode sends a remote key per tick, so throttle harder to protect weak links.
const BACKSPACE_LIVE_REPEAT_INTERVAL:number=140;
// Live mode waits a little longer before the first repeat to avoid stray deletes.
const BACKSPACE_LIVE_FIRST_DELAY:number=400;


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
  @Prop detachedWindow:boolean=false;
  @Prop pcMode:boolean=false;
  @Prop initialCollapsed:boolean=false;
  @Prop fullLayout:boolean=false;
  onFullLayout:(full:boolean)=>void=()=>{};
  @Prop dockWidth:number=0;
  @Prop draftHistory:string[]=[];
  onClearHistory:()=>void=()=>{};
  @State private fullNumbers:boolean=true;
  @Prop initialDraft:string='';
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
  onDragDelta:(dx:number,dy:number)=>void=()=>{};
  onDragFinish:()=>void=()=>{};
  onPopout:()=>void=()=>{};
  onDockBack:()=>void=()=>{};
  onDraftChange:(text:string)=>void=()=>{};
  onCollapsedChange:(collapsed:boolean)=>void=()=>{};
  onLayoutChange:(collapsed:boolean,page:number,shortcutEditorOpen:boolean)=>void=()=>{};
  loadShortcuts:()=>string=()=>'';
  saveShortcuts:(json:string)=>void=()=>{};
  inputCongested:()=>boolean=()=>false;
  @State private page:number=0;
  @State private previewText:string='';
  @State private imeStatus:string='点此打开输入法';
  @State private nativeInput:boolean=false;
  @State private numberPad:boolean=false;
  @State private computerPage:number=0;
  @State private draft:string='';
  @State private draftComposing:boolean=false;
  @State private draftReady:boolean=false;
  @State private collapsed:boolean=false;
  @State private customShortcuts:KeyboardShortcut[]=[];
  @State private shortcutEditorOpen:boolean=false;
  @State private shortcutSpace:number=280;
  @State private shortcutPage:number=0;
  @State private editorModifiers:number[]=[];
  @State private editorKeyCode:number=65;
  private draftEditor:TextAreaController=new TextAreaController();
  private computerSwiper:SwiperController=new SwiperController();
  private shortcutSwiper:SwiperController=new SwiperController();
  private shortcutWheelAt:number=0;
  private pendingActivation:boolean=false;
  private imeEpoch:number=-1;
  private focused:boolean=false;
  private visible:boolean=false;
  private ime:RemoteImeClient|undefined=undefined;
  private imeStopped:Promise<void>=Promise.resolve();
  private focusTimer:number=-1;
  private focusRevision:number=0;
  private focusRetries:number=0;
  private backspaceRepeat:number=-1;
  private backspaceHeld:boolean=false;
  private backspaceLastGestureAt:number=0;
  private draftSwipe:DraftSwipeBackspaceSession|undefined=undefined;
  private liveSwipe:LiveSwipeBackspaceTracker=new LiveSwipeBackspaceTracker();
  private backspaceSwiping:boolean=false;
  private dragLastX:number=0;
  private dragLastY:number=0;
  private keyboardReason:inputMethod.RequestKeyboardReason=inputMethod.RequestKeyboardReason.TOUCH;
  aboutToAppear():void {
    this.visible=true;
    this.nativeInput=this.nativeOnly;
    this.page=this.nativeOnly?1:0;
    this.collapsed=this.initialCollapsed;
    this.draft=this.initialDraft;
    this.customShortcuts=parseCustomShortcuts(this.loadShortcuts());
    if(this.available&&this.editingDraft()){this.draftReady=true;}
    this.focusTimer=setTimeout(()=>this.activate(false),150);
  }
  aboutToDisappear():void {
    this.visible=false;this.cancelFocus();this.clearBackspace();
    if(this.editingDraft()){this.stopDraftEditing();}
    this.stopIme();this.onFocusChange(false);this.onReset();
  }
  private compactTextBar():boolean {return (!this.nativeOnly&&this.page===0)||this.collapsed;}
  private editingDraft():boolean {return (this.compactTextBar()||this.nativeOnly)&&this.batchMode;}
  private showDragHandle():boolean {return this.pcMode&&!this.detachedWindow;}
  private cancelFocus():void {
    this.focusRevision++;
    if(this.focusTimer>=0){clearTimeout(this.focusTimer);this.focusTimer=-1;}
  }
  private clearBackspace():void {
    this.stopBackspaceRepeat();
    this.endBackspaceGesture();
    this.backspaceHeld=false;
  }
  private stopBackspaceRepeat():void {
    if(this.backspaceRepeat>=0){clearInterval(this.backspaceRepeat);clearTimeout(this.backspaceRepeat);this.backspaceRepeat=-1;}
  }
  private endBackspaceGesture():void {
    if(this.draftSwipe){this.draftSwipe.end();this.draftSwipe=undefined;}
    this.liveSwipe.end();
    this.backspaceSwiping=false;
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
      this.clearBackspace();
      this.liveSwipe.invalidateHistory();
      this.stopIme();
      if(this.editingDraft()){this.stopDraftEditing();}
      this.setDraft('');
      this.onReset();
      this.imeStatus='输入已暂停，恢复后点此继续';
    }else if(this.visible&&(this.page===0||this.collapsed)){
      // PC 端 available 从 false 变为 true 时必须立刻放开整段输入框，
      // 不再依赖 nativeInput，否则 TextArea 会永久禁用。
      if(this.editingDraft()){this.refocusDraft();}
      else if(!this.nativeInput){this.activate(false);}
    }
  }
  private imeVisibilityChanged():void {this.ime?.visibility(this.imeVisible);}
  private resetChanged():void {
    this.liveSwipe.invalidateHistory();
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
  private refocusDraft():void {
    this.draftReady=true;
    const revision=this.focusRevision;
    this.focusTimer=setTimeout(()=>{
      if(revision!==this.focusRevision||!this.visible||!this.available||!this.editingDraft()){return;}
      try{this.getUIContext().getFocusController().requestFocus('remoteDraftText');}catch(_){}
    },32);
  }
  private toggleInputMode():void {
    this.liveSwipe.invalidateHistory();
    if(this.editingDraft()){this.stopDraftEditing();}
    this.batchMode=!this.batchMode;
    this.activate();
  }
  private setDraft(text:string):void {
    if(text===this.draft){return;}
    this.draft=text;
    this.onDraftChange(text);
  }
  private updateDraft(text:string,preview?:PreviewText):void {
    if(!this.editingDraft()||!this.available){return;}
    this.draftComposing=!!preview?.value;
    if(!this.draftComposing){this.setDraft(text);}
  }
  private historyMenu():MenuElement[] {
    const entries:MenuElement[]=this.draftHistory.map((text:string):MenuElement=>{
      return {value:text.replace(/\s+/g,' ').slice(0,36),action:()=>{
        if(!this.available||this.draftComposing||!this.editingDraft()){return;}
        this.setDraft(text);
        this.refocusDraft();
      }};
    });
    if(!entries.length){entries.push({value:'暂无发送记录',enabled:false,action:()=>{}});}
    else{entries.push({value:'清空本次记录',action:()=>this.onClearHistory()});}
    return entries;
  }
  private sendDraft():void {
    if(!this.editingDraft()||!this.available||this.draftComposing||!validCommittedText(this.draft)){return;}
    if(this.onSendDraft(this.draft)){this.setDraft('');}
    else{this.getUIContext().getPromptAction().showToast({message:'发送未受理，文字已保留'});}
  }
  private draftSelectionRange():DraftSelectionRange {
    let start=this.draft.length;
    let end=this.draft.length;
    try{
      const selection=this.draftEditor.getSelection();
      const selStart=selection.start;
      const selEnd=selection.end;
      if(selStart!==undefined&&selEnd!==undefined&&selStart>=0&&selEnd>=0){start=selStart;end=selEnd;}
    }catch(_){}
    return {start:start,end:end};
  }
  private applyDraftSwipe(res:SwipeStepResult):void {
    if(!res.changed){return;}
    this.setDraft(res.text);
    try{this.draftEditor.caretPosition(res.cursor);}catch(_){}
  }
  private sendLiveAction(action:LiveSwipeAction):void {
    if(action.kind==='backspace'){
      if(!this.onImeKey(8,1)){this.onKey(8,'Backspace');}
    }else if(action.kind==='commit'&&action.text.length>0){
      this.onCommit(action.text);
    }
  }
  private sendLiveActions(actions:LiveSwipeAction[]):void {
    for(let index=0;index<actions.length;index++){this.sendLiveAction(actions[index]);}
  }
  private backspaceDeleteOnce():void {
    if(this.draftSwipe){this.applyDraftSwipe(this.draftSwipe.stepDelete());return;}
    this.sendLiveAction(this.liveSwipe.stepDelete());
  }
  private beginBackspaceSession():void {
    if(this.editingDraft()){
      this.liveSwipe.end();
      const range=this.draftSelectionRange();
      const session=new DraftSwipeBackspaceSession();
      session.begin(this.draft,range.start,range.end,0);
      this.draftSwipe=session;
      return;
    }
    this.draftSwipe=undefined;
    this.liveSwipe.begin(0);
  }
  private backspaceRepeatTick():void {
    if(!this.visible||!this.available||this.composing){this.clearBackspace();return;}
    // Live mode talks to the remote: skip this tick while its input queue is
    // still backed up, so a weak link never piles up blind deletes that only
    // land long after release and wipe an extra chunk of text.
    if(!this.editingDraft()&&this.inputCongested()){return;}
    this.backspaceDeleteOnce();
  }
  private startBackspaceRepeat():void {
    this.stopBackspaceRepeat();
    if(this.editingDraft()){
      // Batch mode is pure local draft state: delete fast and let the same
      // deletedStack restore on an immediate right swipe.
      this.backspaceRepeat=setInterval(()=>this.backspaceRepeatTick(),BACKSPACE_REPEAT_INTERVAL);
      return;
    }
    // Live mode is gentler: a longer first delay (防手抖) then a relaxed cadence.
    this.backspaceRepeat=setTimeout(()=>{
      this.backspaceRepeat=-1;
      this.backspaceRepeatTick();
      if(this.backspaceHeld&&this.visible&&this.available&&!this.composing){
        this.backspaceRepeat=setInterval(()=>this.backspaceRepeatTick(),BACKSPACE_LIVE_REPEAT_INTERVAL);
      }
    },BACKSPACE_LIVE_FIRST_DELAY);
  }
  // A plain tap deletes exactly one code point and never leaves a restore stack.
  private backspaceTap():void {
    if(!this.available||this.composing){return;}
    // A preceding long press or pan already handled this press; keep ArkUI's
    // release-time tap from deleting one extra character without eating future taps.
    if(this.backspaceHeld||Date.now()-this.backspaceLastGestureAt<120){return;}
    this.clearBackspace();
    this.beginBackspaceSession();
    this.backspaceDeleteOnce();
    this.endBackspaceGesture();
  }
  // Long press without sliding repeats deletes, recording them into the same
  // deletedStack so an immediate right swipe can restore them. Batch mode runs
  // at 70ms; live mode waits 400ms then ticks at 140ms and skips congested ticks.
  private backspaceHoldStart():void {
    if(!this.available||this.composing){return;}
    this.clearBackspace();
    this.beginBackspaceSession();
    this.backspaceHeld=true;
    this.backspaceDeleteOnce();
    this.startBackspaceRepeat();
  }
  private backspaceHoldEnd():void {
    this.backspaceLastGestureAt=Date.now();
    if(this.backspaceSwiping){return;}
    this.stopBackspaceRepeat();
    this.endBackspaceGesture();
    this.backspaceHeld=false;
  }
  // PanGesture keeps delivering offsetX far outside the 34vp control, which is
  // what makes PC mouse/trackpad swipe-backspace work at all.
  private backspacePanStart(offsetX:number=0):void {
    if(!this.available||this.composing){return;}
    this.stopBackspaceRepeat();
    if(this.editingDraft()){
      if(this.draftSwipe){this.draftSwipe.reanchor(offsetX);}
      else{
        const range=this.draftSelectionRange();
        const session=new DraftSwipeBackspaceSession();
        session.begin(this.draft,range.start,range.end,offsetX);
        this.draftSwipe=session;
      }
    }else if(this.backspaceHeld){
      this.liveSwipe.reanchor(offsetX);
    }else{
      this.liveSwipe.begin(offsetX);
    }
    this.backspaceHeld=true;
  }
  private backspaceMove(offsetX:number):void {
    if(this.draftSwipe){
      const res=this.draftSwipe.move(offsetX);
      if(this.draftSwipe.swiping&&!this.backspaceSwiping){this.backspaceSwiping=true;this.stopBackspaceRepeat();}
      this.applyDraftSwipe(res);
      return;
    }
    const actions=this.liveSwipe.move(offsetX);
    if(this.liveSwipe.swiping&&!this.backspaceSwiping){this.backspaceSwiping=true;this.stopBackspaceRepeat();}
    this.sendLiveActions(actions);
  }
  private backspacePanEnd():void {
    this.backspaceLastGestureAt=Date.now();
    this.stopBackspaceRepeat();
    this.endBackspaceGesture();
    this.backspaceHeld=false;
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
    const client=new RemoteImeClient((text:string)=>{
      const sent=this.onCommit(text);
      if(sent){this.liveSwipe.recordCommit(text);}
      return sent;
    },(key:number,count:number)=>this.onImeKey(key,count),
      ()=>this.visible&&this.focused&&this.page===0&&!this.nativeInput&&epoch===this.inputEpoch()&&this.canInput(),
      ()=>{if(this.ime===client){this.previewText=client.model.preview;this.composing=client.model.composing;}},
      (status:string)=>{if(this.ime===client){this.imeStatus=status;}},()=>this.onReset());
    this.ime=client;client.start(this.getUIContext(),this.keyboardReason);
  }
  private editorBlur():void {
    this.focused=false;this.clearBackspace();this.liveSwipe.invalidateHistory();this.onFocusChange(false);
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
  private close():void {
    this.cancelFocus();this.clearBackspace();
    if(this.editingDraft()){this.stopDraftEditing();}
    this.stopIme();this.onReset();this.onClose();
  }
  private toggleCollapse():void {
    this.clearBackspace();
    this.collapsed=!this.collapsed;
    this.onCollapsedChange(this.collapsed);
    this.onLayoutChange(this.collapsed,this.page,this.shortcutEditorOpen);
    if(!this.collapsed&&!this.editingDraft()){
      this.activate();
    }
  }
  private choose(page:number):void {
    if(page===0){this.activate();return;}
    this.cancelFocus();this.clearBackspace();
    if(this.editingDraft()&&!this.nativeOnly){this.stopDraftEditing();}
    if(page!==2){this.shortcutEditorOpen=false;}
    this.page=page;
    this.onLayoutChange(this.collapsed,this.page,this.shortcutEditorOpen);
    if(this.editingDraft()){
      this.draftReady=this.available;
      return;
    }
    this.stopIme();this.onReset();
    // Shortcut and computer-keyboard pages are not text entry: never steal focus back
    // and pop the system soft keyboard over them. Tapping the input row/输入法 tab
    // returns to page 0 through choose(0)/activate(), which restores the IME.
    this.focusRetries=0;
  }
  private pressKey(key:ComputerKey):void {
    // The shortcut editor reuses this matrix as a key picker: never send keys
    // to the remote while choosing the main key for a custom shortcut.
    if(this.shortcutEditorOpen){
      if(key.modifier.length){this.toggleEditorModifier(key.code);}
      else{this.editorKeyCode=key.code;}
      return;
    }
    if(key.modifier.length){this.onModifier(key.code);}
    else{this.liveSwipe.invalidateHistory();this.onKey(key.code,key.label);}
  }
  private clearModifiers():void {
    this.liveSwipe.invalidateHistory();
    this.onClear();
  }
  private editorSelected(key:ComputerKey):boolean {return this.shortcutEditorOpen&&!key.modifier.length&&key.code===this.editorKeyCode;}
  private selected(key:ComputerKey):boolean {return key.modifier.length>0&&this.modifiers.includes(key.modifier);}
  private computerKeyHeight():number {
    const rows=COMPUTER_ROWS.length;
    const available=this.maxHeight-COMPUTER_GRID_INSET-(rows-1)*KEY_ROW_GAP;
    return Math.max(26,Math.min(34,Math.floor(available/rows)));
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
  private allShortcuts():KeyboardShortcut[] {return DEFAULT_KEYBOARD_SHORTCUTS.concat(this.customShortcuts);}
  private sendShortcut(item:KeyboardShortcut):void {
    if(!this.available||this.composing){return;}
    this.liveSwipe.invalidateHistory();
    this.onCombo(item.modifiers,item.code,item.label);
  }
  private editorKeyLabel():string {return shortcutKeyLabelByCode(this.editorKeyCode);}
  private editorPreview():string {return formatShortcutLabel(this.editorModifiers,this.editorKeyLabel());}
  private toggleEditorModifier(code:number):void {
    if(this.editorModifiers.includes(code)){
      this.editorModifiers=this.editorModifiers.filter((item:number)=>item!==code);
    }else{
      this.editorModifiers=this.editorModifiers.concat([code]);
    }
  }
  private setEditorOpen(open:boolean):void {
    this.shortcutEditorOpen=open;
    this.onLayoutChange(this.collapsed,this.page,this.shortcutEditorOpen);
  }
  private addCustomShortcut():void {
    const modifiers=this.editorModifiers.slice();
    const label=formatShortcutLabel(modifiers,this.editorKeyLabel());
    const id='custom_'+this.editorKeyCode.toString()+'_'+modifiers.join('_');
    if(!this.customShortcuts.some((item:KeyboardShortcut)=>item.id===id)){
      this.customShortcuts=this.customShortcuts.concat([new KeyboardShortcut(id,label,modifiers,this.editorKeyCode,true)]);
      this.saveShortcuts(serializeCustomShortcuts(this.customShortcuts));
    }
    this.setEditorOpen(false);
  }
  private removeCustomShortcut(id:string):void {
    this.customShortcuts=this.customShortcuts.filter((item:KeyboardShortcut)=>item.id!==id);
    this.saveShortcuts(serializeCustomShortcuts(this.customShortcuts));
    this.clampShortcutPage();
  }
  private dragStart(event:GestureEvent):void {this.dragLastX=event.offsetX;this.dragLastY=event.offsetY;}
  private dragMove(event:GestureEvent):void {
    const dx=event.offsetX-this.dragLastX;
    const dy=event.offsetY-this.dragLastY;
    this.dragLastX=event.offsetX;this.dragLastY=event.offsetY;
    if(dx!==0||dy!==0){this.onDragDelta(dx,dy);}
  }
  @Builder
  tab(label:string,index:number){
    Button(label,{type:ButtonType.Normal}).focusOnTouch(false).id('keyboardTab'+index).width(72).fontSize(UiFont.captionSm).height(28).padding(0)
      .backgroundColor(this.page===index?UiColor.primarySoft:Color.Transparent).fontColor(this.page===index?UiColor.primary:UiColor.secondary)
      .fontWeight(this.page===index?FontWeight.Medium:FontWeight.Regular).borderRadius(UiSpace.keyRadius)
      .accessibilityText(label+(this.page===index?'，已选择':'')).onClick(()=>this.choose(index))
  }
  @Builder
  computerPageButton(label:string,pageIndex:number){
    Button(label,{type:ButtonType.Normal}).focusOnTouch(false).id(pageIndex===0?'keyboardCharactersPage':'keyboardDirectionsPage')
      .height(24).padding({left:UiSpace.gap,right:UiSpace.gap}).fontSize(UiFont.label).borderRadius(UiSpace.controlRadius)
      .fontColor(!this.numberPad&&this.computerPage===pageIndex?UiColor.primary:UiColor.secondary)
      .backgroundColor(!this.numberPad&&this.computerPage===pageIndex?UiColor.primarySoft:Color.Transparent)
      .accessibilityText(label+(!this.numberPad&&this.computerPage===pageIndex?'，已选择':''))
      .onClick(()=>this.selectComputerPage(pageIndex))
  }
  @Builder
  clearModifiersButton(){
    Button('清除',{type:ButtonType.Normal}).focusOnTouch(false).id('clearModifiers').height(28).fontSize(UiFont.label)
      .padding({left:UiSpace.gapSm,right:UiSpace.gapSm}).fontColor(UiColor.primary).backgroundColor(UiColor.primarySoft)
      .accessibilityText('清除已选择的修饰键').onClick(()=>this.clearModifiers())
  }
  @Builder
  modifierBar(){
    Row({space:KEY_ROW_GAP}){
      Button(!this.available?'输入已暂停':this.modifiers.length>0?'清除组合':this.numberPad?'返回键盘':'小键盘',{type:ButtonType.Normal})
        .focusOnTouch(false).id(this.modifiers.length>0?'clearModifiers':'toggleNumberPad').layoutWeight(1.8)
        .height(36).fontSize(UiFont.captionSm).padding(0).borderRadius(UiSpace.keyRadius).fontColor(UiColor.primary)
        .backgroundColor(UiColor.primarySoft).enabled(this.available&&!this.composing)
        .onClick(()=>{if(this.modifiers.length>0){this.clearModifiers();}else{this.numberPad=!this.numberPad;}})
      ForEach(MODIFIER_KEYS,(key:ComputerKey)=>{
        Row(){this.keyCap(key,36)}.layoutWeight(key.weight)
      },(key:ComputerKey)=>key.code.toString())
    }.width('100%').height(36)
  }
  @Builder
  keyCap(key:ComputerKey,height:number,direction:boolean=false){
    Button(key.label,{type:ButtonType.Normal}).focusOnTouch(false).id('computerKey'+key.code).width('100%').height(height)
      .fontSize(direction?UiFont.section:key.label.length>=4?UiFont.label:UiFont.caption).fontWeight(FontWeight.Medium).padding(1)
      .backgroundColor(this.selected(key)||this.editorSelected(key)?UiColor.primary:direction?UiColor.primarySoft:UiColor.neutralSoft)
      .fontColor(this.selected(key)||this.editorSelected(key)?UiColor.onPrimary:direction?UiColor.primary:UiColor.text)
      .border({width:1,color:this.selected(key)||this.editorSelected(key)?UiColor.primary:UiColor.divider}).borderRadius(UiSpace.keyRadius)
      .accessibilityText(key.accessibilityLabel+(this.selected(key)||this.editorSelected(key)?'，已选择':''))
      .enabled(this.shortcutEditorOpen||(this.available&&!this.composing)).onClick(()=>this.pressKey(key))
  }
  @Builder
  keyRow(keys:ComputerKey[],height:number){
    Row({space:KEY_ROW_GAP}){
      ForEach(keys,(key:ComputerKey)=>{Row(){this.keyCap(key,height,key.code>=37&&key.code<=40)}.layoutWeight(key.weight)},
        (key:ComputerKey,index:number)=>key.code.toString()+'_'+index)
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
    Scroll(){this.matrix(rows,this.computerKeyHeight())}.width('100%').height(this.computerGridHeight()).scrollBar(BarState.Off)
  }
  @Builder
  closeButton(){
    Button({type:ButtonType.Normal}){
      SymbolGlyph($r('sys.symbol.xmark')).fontSize('18vp').fontColor([UiColor.secondary]).accessibilityLevel('no')
    }.focusOnTouch(false).id('closeKeyboard').accessibilityText('关闭键盘').padding(0)
      .backgroundColor(UiColor.neutralSoft).width(34).height(40).borderRadius(UiSpace.keyRadius).onClick(()=>this.close())
  }
  @Builder
  collapseButton(){
    Button({type:ButtonType.Normal}){
      if(this.collapsed){
        SymbolGlyph($r('sys.symbol.chevron_up')).fontSize(UiFont.heading).fontColor([UiColor.text]).accessibilityLevel('no')
      }else{
        SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(UiFont.heading).fontColor([UiColor.text]).accessibilityLevel('no')
      }
    }.id('toggleKeyboardCollapse').focusOnTouch(false).padding(0).width(34).height(40).borderRadius(UiSpace.keyRadius)
      .backgroundColor(UiColor.neutralSoft)
      .accessibilityText(this.collapsed?'展开键盘':'缩小键盘')
      .onClick(()=>this.toggleCollapse())
  }
  @Builder
  backspaceButton(){
    Row(){
      SymbolGlyph($r('sys.symbol.delete_left')).fontSize(UiFont.section).fontColor([UiColor.text]).accessibilityLevel('no')
    }.id('remoteInputBackspace').focusable(false).width(34).height(40).borderRadius(UiSpace.keyRadius)
      .justifyContent(FlexAlign.Center).backgroundColor(UiColor.neutralSoft).accessibilityText('退格删除')
      .gesture(
        GestureGroup(GestureMode.Parallel,
          TapGesture().onAction(()=>this.backspaceTap()),
          LongPressGesture({repeat:false,duration:360})
            .onAction(()=>this.backspaceHoldStart())
            .onActionEnd(()=>this.backspaceHoldEnd())
            .onActionCancel(()=>this.backspaceHoldEnd()),
          PanGesture({direction:PanDirection.Horizontal,distance:12})
            .onActionStart((event:GestureEvent)=>this.backspacePanStart(event.offsetX))
            .onActionUpdate((event:GestureEvent)=>this.backspaceMove(event.offsetX))
            .onActionEnd(()=>this.backspacePanEnd())
            .onActionCancel(()=>this.backspacePanEnd())))
      .enabled(this.available)
  }
  @Builder
  dragHandle(){
    Row({space:6}){
      SymbolGlyph($r('sys.symbol.line_3_horizontal')).fontSize(UiFont.body).fontColor([UiColor.secondary]).accessibilityLevel('no')
      Text('整段发送输入框').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).layoutWeight(1).maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis})
      Text('拖动').fontSize(UiFont.label).fontColor(UiColor.secondary)
    }.width('100%').height(30)
      .gesture(PanGesture()
        .onActionStart((event:GestureEvent)=>this.dragStart(event))
        .onActionUpdate((event:GestureEvent)=>this.dragMove(event))
        .onActionEnd(()=>this.onDragFinish())
        .onActionCancel(()=>this.onDragFinish()))
  }
  @Builder
  popoutButton(){
    Button({type:ButtonType.Normal}){
      SymbolGlyph($r('sys.symbol.rectangle_on_rectangle')).fontSize(UiFont.heading).fontColor([UiColor.text]).accessibilityLevel('no')
    }.id('popoutKeyboardWindow').focusOnTouch(false).padding(0).width(34).height(40).borderRadius(UiSpace.keyRadius)
      .backgroundColor(UiColor.neutralSoft).accessibilityText('在独立窗口中显示整段发送输入框')
      .onClick(()=>this.onPopout())
  }
  @Builder
  dockBackButton(){
    Button({type:ButtonType.Normal}){
      SymbolGlyph($r('sys.symbol.desktop')).fontSize(UiFont.heading).fontColor([UiColor.text]).accessibilityLevel('no')
    }.id('dockBackKeyboardWindow').focusOnTouch(false).padding(0).width(34).height(40).borderRadius(UiSpace.keyRadius)
      .backgroundColor(UiColor.neutralSoft).accessibilityText('放回远控界面')
      .onClick(()=>this.onDockBack())
  }
  @Builder
  shortcutChip(item:KeyboardShortcut){
    Button({type:ButtonType.Normal}){
      Text(item.label).fontSize(UiFont.label).fontColor(UiColor.text).maxLines(1)
        .textOverflow({overflow:TextOverflow.Ellipsis}).textAlign(TextAlign.Center).width('100%')
    }.focusOnTouch(false).id('shortcut_'+item.id).accessibilityText(item.label)
      .width(shortcutWidth(item.label,this.shortcutSpace)).height(34).padding({left:4,right:4})
      .backgroundColor(UiColor.neutralSoft).border({width:1,color:UiColor.divider}).borderRadius(UiSpace.keyRadius)
      .enabled(this.available&&!this.composing)
      .onClick(()=>this.sendShortcut(item))
  }
  private shortcutPages():KeyboardShortcut[][] {return shortcutRows(this.allShortcuts(),this.shortcutSpace);}
  private shortcutPageCount():number {return this.shortcutPages().length;}
  private clampShortcutPage():void {
    const last=Math.max(0,this.shortcutPageCount()-1);
    if(this.shortcutPage>last){this.shortcutPage=last;}
  }
  private shortcutAxis(event:AxisEvent):void {
    // 180ms throttle so a trackpad's momentum events flip exactly one page.
    const now=Date.now();
    if(now-this.shortcutWheelAt<180){return;}
    const vertical=event.getVerticalAxisValue();
    const horizontal=event.getHorizontalAxisValue();
    const step:number=event.scrollStep??0;
    if(Math.abs(horizontal)>=Math.abs(vertical)&&horizontal!==0){
      this.shortcutWheelAt=now;
      if(horizontal<0){this.shortcutSwiper.showNext();}else{this.shortcutSwiper.showPrevious();}
      return;
    }
    let delta=vertical;
    if(delta===0&&step!==0){delta=step;}
    if(delta===0){return;}
    this.shortcutWheelAt=now;
    if(delta>0){this.shortcutSwiper.showNext();}else{this.shortcutSwiper.showPrevious();}
  }
  @Builder
  shortcutDots(){
    Row({space:4}){
      ForEach(this.shortcutPages(),(_page:KeyboardShortcut[],index:number)=>{
        Row().width(5).height(5).borderRadius(3)
          .backgroundColor(this.shortcutPage===index?UiColor.primary:UiColor.divider)
          .onClick(()=>{this.shortcutPage=index;this.shortcutSwiper.changeIndex(index,true);})
      },(_page:KeyboardShortcut[],index:number)=>'shortcutDot'+index)
    }.width('100%').height(5).justifyContent(FlexAlign.Center)
  }
  @Builder
  shortcutBar(){
    Row({space:6}){
      Column({space:3}){
        Swiper(this.shortcutSwiper){
          ForEach(this.shortcutPages(),(page:KeyboardShortcut[],index:number)=>{
            Row({space:4}){
              ForEach(page,(item:KeyboardShortcut)=>{this.shortcutChip(item)},(item:KeyboardShortcut)=>item.id)
            }.width('100%').height(34)
          },(_page:KeyboardShortcut[],index:number)=>'shortcutPage'+index+'_'+this.shortcutSpace+'_'+_page.map((item:KeyboardShortcut)=>item.id).join('|'))
        }.id('shortcutPages').width('100%').height(34).clip(true).indicator(false).loop(false).duration(200)
          .onAreaChange((_old:Area,area:Area)=>{
            const width=Math.floor(Number(area.width));
            if(width>0&&width!==this.shortcutSpace){this.shortcutSpace=width;this.clampShortcutPage();}
          })
          .index(this.shortcutPage).onChange((index:number)=>{this.shortcutPage=index;})
          .onAxisEvent((event:AxisEvent)=>this.shortcutAxis(event))
        if(this.shortcutPageCount()>1){this.shortcutDots()}
      }.width('100%').layoutWeight(1)
      Button({type:ButtonType.Normal}){
        SymbolGlyph($r('sys.symbol.plus')).fontSize('20vp').fontColor([UiColor.primary]).accessibilityLevel('no')
      }.focusOnTouch(false).id('addCustomShortcut')
        .width(34).height(34).padding(0)
        .backgroundColor(UiColor.primarySoft).borderRadius(UiSpace.keyRadius)
        .accessibilityText(this.shortcutEditorOpen?'收起自定义快捷键':'添加自定义快捷键')
        .onClick(()=>{if(this.page===1){this.choose(2);}this.setEditorOpen(!this.shortcutEditorOpen);})
    }.width('100%').alignItems(VerticalAlign.Top)
  }
  @Builder
  editorModifierChip(choice:ModifierChoice){
    Button(choice.label,{type:ButtonType.Normal}).focusOnTouch(false).id('shortcutModifier'+choice.code)
      .height(30).padding({left:10,right:10}).fontSize(UiFont.label).borderRadius(UiSpace.keyRadius)
      .fontColor(this.editorModifiers.includes(choice.code)?UiColor.onPrimary:UiColor.text)
      .backgroundColor(this.editorModifiers.includes(choice.code)?UiColor.primary:UiColor.neutralSoft)
      .accessibilityText(choice.label+(this.editorModifiers.includes(choice.code)?'，已选择':''))
      .onClick(()=>this.toggleEditorModifier(choice.code))
  }
  @Builder
  shortcutEditor(){
    Column({space:6}){
      Row({space:4}){
        ForEach(MODIFIER_CHOICES,(choice:ModifierChoice)=>{
          this.editorModifierChip(choice)
        },(choice:ModifierChoice)=>choice.code.toString())
        Text(this.editorPreview()).fontSize(UiFont.captionSm).fontColor(UiColor.text).layoutWeight(1).maxLines(1)
          .textAlign(TextAlign.Center).textOverflow({overflow:TextOverflow.Ellipsis})
      }.width('100%').height(30)
      Row({space:6}){
        Button('添加',{type:ButtonType.Normal}).focusOnTouch(false).id('confirmCustomShortcut').accessibilityText('添加自定义快捷键')
          .height(30).padding({left:14,right:14}).fontSize(UiFont.captionSm).fontColor(UiColor.onPrimary)
          .backgroundColor(UiColor.primary).borderRadius(UiSpace.keyRadius).onClick(()=>this.addCustomShortcut())
        Button('取消',{type:ButtonType.Normal}).focusOnTouch(false).id('cancelCustomShortcut').accessibilityText('取消添加快捷键')
          .height(30).padding({left:14,right:14}).fontSize(UiFont.captionSm).fontColor(UiColor.text)
          .backgroundColor(UiColor.neutralSoft).borderRadius(UiSpace.keyRadius).onClick(()=>this.setEditorOpen(false))
        Blank()
        Button(this.numberPad?'返回键盘':'小键盘',{type:ButtonType.Normal}).focusOnTouch(false).id('editorToggleNumberPad')
          .height(30).padding({left:10,right:10}).fontSize(UiFont.label).borderRadius(UiSpace.keyRadius).fontColor(UiColor.primary)
          .backgroundColor(UiColor.primarySoft).onClick(()=>{this.numberPad=!this.numberPad;})
      }.width('100%')
      if(this.numberPad){
        this.keyboardGrid(NUMBER_ROWS)
      }else{
        Swiper(this.computerSwiper){
          this.keyboardGrid(COMPUTER_ROWS)
          this.keyboardGrid(FUNCTION_ROWS)
        }.id('editorKeyboardPages').width('100%').height(this.computerGridHeight()).clip(true)
          .indicator(false).loop(false).duration(220).index(this.computerPage).onChange((index:number)=>{this.computerPage=index;})
      }
      if(!this.numberPad){
        Row({space:UiSpace.gapSm}){
          this.computerPageButton('字符键',0)
          this.computerPageButton('功能与方向',1)
        }.width('100%').height(28).justifyContent(FlexAlign.Center)
      }
      if(this.customShortcuts.length>0){
        Flex({wrap:FlexWrap.Wrap}){
          ForEach(this.customShortcuts,(item:KeyboardShortcut)=>{
            Row({space:4}){
              Text(item.label).fontSize(UiFont.captionSm).fontColor(UiColor.text)
              Button({type:ButtonType.Normal}){
                SymbolGlyph($r('sys.symbol.xmark')).fontSize('14vp').fontColor([UiColor.error]).accessibilityLevel('no')
              }.focusOnTouch(false).id('removeShortcut_'+item.id)
                .width(24).height(24).padding(0)
                .backgroundColor(Color.Transparent).accessibilityText('删除快捷键'+item.label)
                .onClick(()=>this.removeCustomShortcut(item.id))
            }.height(30).padding({left:UiSpace.gapSm,right:2}).margin({right:6,bottom:6})
              .backgroundColor(UiColor.neutralSoft).border({width:1,color:UiColor.divider}).borderRadius(UiSpace.keyRadius)
          },(item:KeyboardShortcut)=>item.id)
        }.width('100%')
      }
    }.width('100%')
  }
  private inlineTabs():boolean {return !this.pcMode&&this.dockWidth>=490;}
  @Builder
  keyboardTabs(){
    this.tab('快捷键',2)
    this.tab('电脑键盘',1)
  }
  @Builder
  layoutButton(){
    Button(this.fullLayout?'切换精简键盘':'切换全键盘',{type:ButtonType.Normal})
      .id('switchComputerLayout').focusOnTouch(false).height(28).padding({left:UiSpace.gapSm,right:UiSpace.gapSm}).fontSize(UiFont.captionSm)
      .backgroundColor(UiColor.primarySoft).fontColor(UiColor.primary).borderRadius(UiSpace.keyRadius)
      .onClick(()=>{this.clearBackspace();this.onFullLayout(!this.fullLayout);})
  }
  @Builder
  keyboardMenu(){
    Button({type:ButtonType.Normal}){
      SymbolGlyph($r('sys.symbol.keyboard')).fontSize('18vp').fontColor([UiColor.primary]).accessibilityLevel('no')
    }.width(34).height(40).padding(0).borderRadius(UiSpace.keyRadius)
      .backgroundColor(UiColor.neutralSoft).focusOnTouch(false)
      .accessibilityText('切换键盘').bindMenu([
        {value:'输入法',action:()=>this.choose(0)},
        {value:'快捷键',action:()=>this.choose(2)},
        {value:'电脑键盘',action:()=>this.choose(1)}
      ],{placement:Placement.TopRight})
  }
  private fullHeight():number {
    return Math.max(26,Math.min(32,Math.floor((this.maxHeight-(this.pcMode?(this.showDragHandle()?166:130):100))/6)));
  }
  @Builder
  sideTab(label:string,numbers:boolean){
    Button(label,{type:ButtonType.Normal}).layoutWeight(1).height(this.fullHeight()).fontSize(UiFont.label).padding(0)
      .focusOnTouch(false).borderRadius(UiSpace.keyRadius).backgroundColor(this.fullNumbers===numbers?UiColor.primary:UiColor.neutralSoft)
      .fontColor(this.fullNumbers===numbers?UiColor.onPrimary:UiColor.text)
      .accessibilityText(label).accessibilitySelected(this.fullNumbers===numbers).onClick(()=>{this.fullNumbers=numbers;})
  }
  @Builder
  fullKeyboard(){
    Scroll(){
      Scroll(){
        Row({space:UiSpace.gapSm}){
          Column(){this.matrix(FULL_ROWS,this.fullHeight())}.layoutWeight(15)
          Column({space:KEY_ROW_GAP}){
            Row({space:2}){this.sideTab('控制键',false);this.sideTab('数字键',true)}.width('100%')
            if(this.fullNumbers){this.matrix(NUMBER_ROWS,this.fullHeight())}
            else{this.matrix(CONTROL_ROWS,this.fullHeight())}
          }.layoutWeight(4)
        }.width(Math.max(640,this.dockWidth-22))
      }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
    }.width('100%').constraintSize({maxHeight:Math.max(36,this.maxHeight-(this.pcMode?(this.showDragHandle()?146:110):72))})
      .scrollBar(BarState.Off)
  }
  build(){
    Column({space:this.compactTextBar()?0:this.page===1?6:8}){
      if(this.showDragHandle()){this.dragHandle()}
      if(!this.pcMode&&!this.collapsed&&this.page===1&&this.fullLayout){
        Row({space:5}){
          Column(){this.shortcutBar()}.layoutWeight(1)
          this.layoutButton()
          this.tab('输入法',0)
          this.closeButton()
        }.width('100%')
      }else{
        Row({space:4}){
          if(this.compactTextBar()||this.nativeOnly){
            Button(this.batchMode?'整段发送 ⇄':'实时输入 ⇄',{type:ButtonType.Normal}).id('keyboardInputMode')
              .focusOnTouch(false).width(86).height(40).padding(0).fontSize(UiFont.captionSm)
              .fontColor(UiColor.primary).backgroundColor(UiColor.primarySoft).borderRadius(UiSpace.keyRadius)
              .accessibilityText(this.batchMode?'整段发送，轻点切换到实时输入':'实时输入，轻点切换到整段发送')
              .onClick(()=>this.toggleInputMode())
          }
          if(this.editingDraft()){
            if(!this.pcMode){
              Button({type:ButtonType.Normal}){
                Image($r('app.media.keyboard_history')).width(20).height(20).fillColor(UiColor.secondary).accessibilityLevel('no')
              }.id('draftHistory').width(30).height(40).padding(0).borderRadius(UiSpace.keyRadius).focusOnTouch(false)
                .backgroundColor(UiColor.neutralSoft).accessibilityText('本次发送记录，选择后填入输入框')
                .enabled(this.available&&!this.draftComposing).bindMenu(this.historyMenu(),{placement:Placement.TopLeft})
            }
            TextArea({text:this.draft,placeholder:this.available?'输入文字':'输入已暂停',controller:this.draftEditor})
              .id('remoteDraftText').layoutWeight(1).constraintSize({minWidth:24}).height(40)
              .barState(BarState.Off)
              .padding({left:UiSpace.gapSm,right:UiSpace.gapSm,top:9,bottom:9})
              .fontSize(UiFont.bodySm).fontColor(UiColor.text).placeholderColor(UiColor.secondary).backgroundColor(UiColor.neutralSoft)
              .borderRadius(UiSpace.keyRadius).maxLength(4096).enterKeyType(EnterKeyType.NEW_LINE)
              .enabled(this.available)
              .onChange((text:string,preview?:PreviewText)=>this.updateDraft(text,preview))
            this.backspaceButton()
            Button('发送',{type:ButtonType.Normal}).id('sendRemoteDraft').focusOnTouch(false).accessibilityText('发送整段文字')
              .width(42).height(40).padding(0).fontSize(UiFont.caption).fontColor(UiColor.onPrimary).backgroundColor(UiColor.primary)
              .borderRadius(UiSpace.keyRadius).enabled(this.available&&!this.draftComposing&&validCommittedText(this.draft))
              .onClick(()=>this.sendDraft())
          }else{
            Text(!this.compactTextBar()?'输入法':this.composing?this.previewText:this.nativeInput?'外接键盘模式 · 点此使用手机输入法':this.imeStatus)
              .id('remoteText').focusable(true).focusOnTouch(true).layoutWeight(1).constraintSize({minWidth:48}).height(this.compactTextBar()?40:34)
              .maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis}).fontSize(this.compactTextBar()?UiFont.bodySm:UiFont.caption)
              .textAlign(this.compactTextBar()?TextAlign.Start:TextAlign.Center)
              .fontColor(this.composing?UiColor.text:UiColor.secondary)
              .backgroundColor(this.compactTextBar()?UiColor.neutralSoft:Color.Transparent).borderRadius(UiSpace.keyRadius).padding({left:UiSpace.gapSm,right:UiSpace.gapSm})
              .onClick(()=>this.activate()).onFocus(()=>{this.focused=true;this.onFocusChange(true);this.attachIme();}).onBlur(()=>this.editorBlur())
              .onKeyPreIme((event:KeyEvent)=>this.physical(event))
            this.backspaceButton()
          }
          if(!this.collapsed&&this.inlineTabs()){this.keyboardTabs()}
          if(this.pcMode&&!this.detachedWindow&&!this.collapsed){this.popoutButton()}
          if(this.detachedWindow){this.dockBackButton()}
          if(this.pcMode){this.collapseButton()}else if(!this.inlineTabs()){this.keyboardMenu()}
          this.closeButton()
        }.width('100%')
        if(!this.collapsed&&this.pcMode){
          Row({space:4}){this.keyboardTabs();Blank();if(this.page===1){this.layoutButton()}}.width('100%').height(28)
        }
      }
      if(!this.collapsed&&this.page===1&&this.fullLayout){
        this.fullKeyboard()
      }else if(!this.collapsed&&this.page===1){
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
        Row({space:UiSpace.gapSm}){this.computerPageButton('字符键',0);this.computerPageButton('功能与方向',1);if(!this.pcMode){this.layoutButton()}}
          .width('100%').height(24).justifyContent(FlexAlign.Center)
      }else if(!this.collapsed&&this.page===2){
        Scroll(){Column({space:UiSpace.gapSm}){
          this.shortcutBar()
          if(this.shortcutEditorOpen){this.shortcutEditor()}
          if(!this.available){Text('远程输入已暂停').fontSize(UiFont.label).fontColor(UiColor.warning).width('100%')}
          if(this.modifiers.length>0){
            Row(){
              Text(this.modifiers+' · 下一键生效').fontSize(UiFont.label).fontColor(UiColor.primary)
              Blank()
              this.clearModifiersButton()
            }.width('100%')
          }
        }.width('100%')}.constraintSize({maxHeight:Math.max(36,this.maxHeight-96)})
          .width('100%').scrollBar(BarState.Off)
      }
    }.id('remoteKeyboardDock').padding(this.compactTextBar()?5:10).width('100%')
      .height(this.compactTextBar()&&!this.collapsed&&!this.pcMode?MOBILE_TEXT_DOCK_HEIGHT:'auto')
      .constraintSize({maxHeight:this.maxHeight})
      .backgroundColor(UiColor.surface).foregroundColor(UiColor.text).borderRadius(UiSpace.controlRadius).border({width:1,color:UiColor.divider}).clip(true)
      .onTouch((e:TouchEvent)=>e.stopPropagation())
  }
}
