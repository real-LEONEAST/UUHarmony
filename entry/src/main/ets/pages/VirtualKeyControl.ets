import { VirtualControl, defaultVirtualExtra } from './VirtualKeyModel';
import { VirtualKeyRuntime } from './VirtualKeyRuntime';
import { UiColor, UiFont } from './UiFoundation';
interface Point {x:number; y:number;}
@Component
export struct VirtualKeyControl {
 @Prop control:VirtualControl={id:'',kind:'unsupported',sourceType:'unsupported',label:'',name:'',x:0,y:0,radius:24,opacity:0.7,visible:true,draggable:false,ownerId:'',order:0,actions:[],enabled:false,issues:[],extra:defaultVirtualExtra(),macro:[]};
 runtime:VirtualKeyRuntime|undefined=undefined;
 observeContacts:(event:TouchEvent)=>void=()=>{};
 @Prop controlSize:number=48;
 @Prop highlight:boolean=false;
 @Prop locked:boolean=false;
 @State private held:boolean=false;
 private points:Map<number,Point>=new Map();
 private glyph():string{
  if(this.control.kind==='wheel'){return '↕';}
  if(this.control.kind==='macro'){return '宏';}
  if(this.control.kind==='function'){return 'Fn';}
  if(this.control.kind==='gamepad'){return '柄';}
  if(this.control.kind==='combo'){return '＋';}
  if(this.control.kind==='mouse'){return 'M';}
  if(this.control.kind==='folder_list'||this.control.kind==='folder_round'){return '▤';}
  if(this.control.kind==='visibility'){return '◉';}
  return this.control.name||this.control.label;
 }
 private label():string{
  if(this.control.kind==='direction'||this.control.kind==='wheel'||this.control.kind==='macro'){return '';}
  if(this.control.kind==='folder_list'||this.control.kind==='folder_round'||this.control.kind==='function'){return this.control.name;}
  return this.control.name||this.control.label;
 }
 private active():boolean{return this.control.enabled&&this.control.visible!==false;}
 private tint():ResourceColor{
  if(!this.active()){return UiColor.neutralSoft;}
  if(this.held||this.locked){return UiColor.primary;}
  return UiColor.keyFill;
 }
 private ink():ResourceColor{return !this.active()?UiColor.secondary:this.held||this.locked?UiColor.onPrimary:UiColor.onMedia;}
 private touch(event:TouchEvent):void{
  event.stopPropagation();const runtime=this.runtime;if(!runtime||!this.active()){return;}
  this.observeContacts(event);
  const live:number[]=[];for(const point of event.touches){if(!(event.type===TouchType.Up&&event.changedTouches.some((changed:TouchObject)=>changed.id===point.id))){live.push(point.id);}}runtime.observeContacts(live);
  if(event.type===TouchType.Down){for(const point of event.changedTouches){if(this.points.has(point.id)){continue;}this.points.set(point.id,{x:point.windowX,y:point.windowY});if(runtime.down(point.id,this.control,point.y<this.controlSize/2?120:-120)){this.held=true;if(this.control.kind==='direction'){const dx=(point.x-this.controlSize/2)/(this.controlSize/2);const dy=(point.y-this.controlSize/2)/(this.controlSize/2);runtime.move(point.id,this.control,dx,dy);}}}}
  else if(event.type===TouchType.Move){for(const point of event.touches){const prior=this.points.get(point.id);if(!prior){continue;}const dx=(point.x-this.controlSize/2)/(this.controlSize/2);const dy=(point.y-this.controlSize/2)/(this.controlSize/2);runtime.move(point.id,this.control,dx,dy,point.windowX-prior.x,point.windowY-prior.y);prior.x=point.windowX;prior.y=point.windowY;}}
  else if(event.type===TouchType.Up){for(const point of event.changedTouches){if(this.points.has(point.id)){this.points.delete(point.id);runtime.up(point.id);}}this.held=this.points.size>0;}
  else if(event.type===TouchType.Cancel){this.points.forEach((_point:Point,id:number)=>runtime.up(id,false));this.points.clear();this.held=false;}
 }
 aboutToDisappear():void{if(this.points.size){this.runtime?.suspend();}this.points.clear();this.held=false;}
 build(){
  Stack({alignContent:Alignment.Center}){
   if(this.control.kind==='direction'){
    Text('▲').fontSize(9).fontColor(this.ink()).position({left:this.controlSize/2-4,top:2})
    Text('◀').fontSize(9).fontColor(this.ink()).position({left:2,top:this.controlSize/2-6})
    Text('▼').fontSize(9).fontColor(this.ink()).position({left:this.controlSize/2-4,top:this.controlSize-12})
    Text('▶').fontSize(9).fontColor(this.ink()).position({left:this.controlSize-12,top:this.controlSize/2-6})
    Circle().width(8).height(8).fill(this.held?UiColor.onPrimary:this.ink()).accessibilityLevel('no')
   }else{
    Text(this.glyph()).fontSize(this.control.kind==='wheel'?UiFont.body:UiFont.captionSm).fontColor(this.ink()).maxLines(2).textAlign(TextAlign.Center)
    if(this.label().length>0&&this.label()!==this.glyph()){
     Text(this.label()).fontSize(9).fontColor(this.ink()).maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis}).width(this.controlSize-8).textAlign(TextAlign.Center).position({left:4,top:this.controlSize-14})
    }
   }
   if(!this.control.enabled){
    Text('禁用').fontSize(8).fontColor(UiColor.error).position({left:4,top:2})
   }else if(this.locked){
    Text('已锁').fontSize(8).fontColor(UiColor.onPrimary).position({left:4,top:2})
   }else if(this.control.extra.pressAndLock){
    Text('锁').fontSize(8).fontColor(UiColor.warning).position({left:4,top:2})
   }
  }.width(this.controlSize).height(this.controlSize)
   .borderRadius(this.controlSize/2)
   .clip(true)
   .border({width:this.held||this.locked||this.highlight?2:1,color:this.held||this.locked||this.highlight?UiColor.primary:this.active()?UiColor.keyStroke:UiColor.divider,style:this.control.enabled?BorderStyle.Solid:BorderStyle.Dashed})
   .backgroundColor(this.tint())
   .opacity(Math.max(0.32,this.control.opacity))
   .scale({x:this.held?0.94:1,y:this.held?0.94:1})
   .animation({duration:90,curve:Curve.EaseOut})
   .hitTestBehavior(HitTestMode.Block)
   .accessibilityText(this.control.name||this.control.label||this.control.kind)
   .accessibilityDescription(!this.control.enabled?'已禁用':this.locked?'已锁定':this.control.extra.pressAndLock?'可锁定':'')
   .onTouch((event:TouchEvent)=>this.touch(event))
 }
}
