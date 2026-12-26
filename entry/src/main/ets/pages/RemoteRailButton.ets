import { UiColor, UiFont } from './UiFoundation';
import { RailBox, RailPoint, railFraction, RAIL_DOT, RAIL_HIT } from './RemotePresentationModel';

@Component
export struct RemoteRailButton {
  @Prop travel:RailBox={x:0,y:0,width:0,height:0};
  @Prop anchor:RailPoint={x:0,y:0};
  @Prop landscape:boolean=false;
  onSave:(landscape:boolean,point:RailPoint)=>void=()=>{};
  onExpand:()=>void=()=>{};

  @State private pending:RailPoint|undefined=undefined;
  private origin:RailPoint={x:0,y:0};
  private startedLandscape:boolean=false;
  private moved:boolean=false;

  private move(event:GestureEvent):void {
    if(this.landscape!==this.startedLandscape){this.pending=undefined;return;}
    this.pending=railFraction(this.travel,this.origin.x+event.offsetX,this.origin.y+event.offsetY);
  }
  private finish():void {
    if(this.pending&&this.landscape===this.startedLandscape){this.onSave(this.landscape,this.pending);}
    this.pending=undefined;
  }
  build(){
    Button({type:ButtonType.Circle}){
      SymbolGlyph($r('sys.symbol.line_3_horizontal')).fontSize(UiFont.body).fontColor([UiColor.onMedia]).accessibilityLevel('no')
    }.id('restoreRemoteRail').accessibilityText('展开远控工具栏').accessibilityDescription('拖动可调整位置')
      .focusOnTouch(false).width(RAIL_DOT).height(RAIL_DOT).padding(0)
      .backgroundColor(UiColor.railFill).border({width:1,color:UiColor.railStroke}).borderRadius(RAIL_DOT/2)
      .responseRegion({x:(RAIL_DOT-RAIL_HIT)/2,y:(RAIL_DOT-RAIL_HIT)/2,width:RAIL_HIT,height:RAIL_HIT})
      .position({left:this.pending?this.travel.x+this.pending.x*this.travel.width:this.anchor.x,
        top:this.pending?this.travel.y+this.pending.y*this.travel.height:this.anchor.y})
      .hitTestBehavior(HitTestMode.Block)
      .onTouch((event:TouchEvent)=>{event.stopPropagation();if(event.type===TouchType.Down){this.moved=false;}})
      .onClick(()=>{if(!this.moved){this.onExpand();}})
      .priorityGesture(PanGesture({direction:PanDirection.All,distance:5,fingers:1})
        .onActionStart((event:GestureEvent)=>{
          this.moved=true;this.startedLandscape=this.landscape;
          this.origin={x:this.anchor.x,y:this.anchor.y};
          this.move(event);
        })
        .onActionUpdate((event:GestureEvent)=>this.move(event))
        .onActionEnd(()=>this.finish())
        .onActionCancel(()=>{this.pending=undefined;}))
  }
}
