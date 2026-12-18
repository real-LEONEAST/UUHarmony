import { pcKeyboardWindows, emptyPcKeyboardBridge, PcKeyboardBridge } from '../pc/PcKeyboardWindows';
import { RemoteKeyboardDock } from './RemoteKeyboardDock';
import { UiColor } from './UiFoundation';

@Entry
@Component
struct PcKeyboardWindow {
  @State private composing:boolean=false;
  @State @Watch('batchChanged') private batch:boolean=false;
  @State private available:boolean=false;
  @State private desktopTitle:string='整段发送输入框';
  @State private fullLayout:boolean=true;
  @State private dockWidth:number=464;
  @State private collapsed:boolean=true;
  @State private draft:string='';
  @State private contentHeight:number=0;
  private layoutPage:number=1;
  private shortcutEditorOpen:boolean=false;
  private measured:boolean=false;
  private bridge:PcKeyboardBridge=emptyPcKeyboardBridge();
  private timer:number=-1;
  private live:boolean=false;

  aboutToAppear():void {
    this.live=true;
    const bridge=pcKeyboardWindows.currentBridge;
    if(bridge){this.bridge=bridge;}
    this.batch=this.bridge.batchMode();
    this.available=this.bridge.available();
    this.collapsed=this.bridge.collapsed();
    this.fullLayout=this.bridge.fullLayout();
    this.draft=this.bridge.draftText();
    this.desktopTitle=this.bridge.desktopName()||'整段发送输入框';
    this.timer=setInterval(()=>this.poll(),300);
  }
  aboutToDisappear():void {
    this.live=false;
    if(this.timer>=0){clearInterval(this.timer);this.timer=-1;}
    if(pcKeyboardWindows.currentBridge===this.bridge){pcKeyboardWindows.close();}
  }
  private batchChanged():void {
    if(this.live){this.bridge.setBatchMode(this.batch);}
  }
  private poll():void {
    if(!this.live){return;}
    if(!this.bridge.connected()){pcKeyboardWindows.close();return;}
    const available=this.bridge.available();
    if(available!==this.available){this.available=available;}
    const batch=this.bridge.batchMode();
    if(batch!==this.batch){this.batch=batch;}
    const title=this.bridge.desktopName()||'整段发送输入框';
    if(title!==this.desktopTitle){this.desktopTitle=title;}
  }
  private syncSize():void {
    pcKeyboardWindows.resizeHeight(this.contentHeight,this.collapsed,this.shortcutEditorOpen,this.layoutPage===1,this.fullLayout);
  }
  private layoutChanged(collapsed:boolean,page:number,editorOpen:boolean):void {
    this.collapsed=collapsed;
    this.layoutPage=page;
    this.shortcutEditorOpen=editorOpen;
    if(this.live){this.bridge.setCollapsed(collapsed);}
    this.syncSize();
  }
  private collapsedChanged(value:boolean):void {
    this.collapsed=value;
    if(this.live){this.bridge.setCollapsed(value);}
    this.syncSize();
  }
  private draftChanged(text:string):void {
    this.draft=text;
    if(this.live){this.bridge.setDraftText(text);}
  }
  private closeWindow():void {pcKeyboardWindows.close();}
  private dockBack():void {pcKeyboardWindows.dockBack();}
  build(){
    Column({space:0}){
      Column({space:0}){
        RemoteKeyboardDock({composing:this.composing,batchMode:this.batch,available:this.available,
          resetToken:0,nativeOnly:true,detachedWindow:true,pcMode:true,modifiers:'',hint:'',
          initialCollapsed:this.collapsed,initialDraft:this.draft,
          maxHeight:this.fullLayout?400:320,imeVisible:false,dockWidth:this.dockWidth,
          fullLayout:this.fullLayout,onFullLayout:(full:boolean)=>{
            this.fullLayout=full;this.bridge.setFullLayout(full);this.syncSize();
          },
          onModifier:(key:number)=>this.bridge.onModifier(key),
          onKey:(key:number,label:string)=>this.bridge.onKey(key,label),
          onCombo:(modifiers:number[],key:number,label:string)=>this.bridge.onCombo(modifiers,key,label),
          onClear:()=>this.bridge.onClear(),
          onCommit:(text:string)=>this.bridge.onCommit(text),
          onSendDraft:(text:string)=>this.bridge.onSendDraft(text),
          onImeKey:(key:number,count:number)=>this.bridge.onImeKey(key,count),
          onPhysicalKey:(_event:KeyEvent)=>false,
          canInput:()=>this.bridge.canInput(),
          inputEpoch:()=>0,
          onReset:()=>{},
          onClose:()=>this.closeWindow(),
          onDockBack:()=>this.dockBack(),
          onDraftChange:(text:string)=>this.draftChanged(text),
          onCollapsedChange:(value:boolean)=>this.collapsedChanged(value),
          onLayoutChange:(collapsed:boolean,page:number,editorOpen:boolean)=>this.layoutChanged(collapsed,page,editorOpen),
          onFocusChange:(_focused:boolean)=>{},
          loadShortcuts:()=>this.bridge.shortcutsJson(),
          saveShortcuts:(json:string)=>this.bridge.saveShortcuts(json),
          inputCongested:()=>this.bridge.inputCongested()})
      }.width('100%').onAreaChange((_old:Area,area:Area)=>{
        this.dockWidth=Number(area.width);
        const height=Number(area.height);
        if(height>0&&Math.abs(height-this.contentHeight)>=2){
          this.contentHeight=height;
          if(!this.measured||!this.collapsed){this.measured=true;this.syncSize();}
        }
      })
    }.width('100%').height('100%').padding(8).backgroundColor(UiColor.background).justifyContent(FlexAlign.Start)
  }
}
