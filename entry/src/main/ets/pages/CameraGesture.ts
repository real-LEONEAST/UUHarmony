// SPDX-License-Identifier: GPL-3.0-only
export type CameraZone='full'|'right_half';
export interface CameraSettings {
  zone:CameraZone; sensitivityX:number; sensitivityY:number;
  dragType?:string; mouseMove?:string; moveToClick?:boolean; autoHide?:boolean;
}
export interface CameraPolicy {cameraMode:boolean|undefined; hideControls:boolean;}
export interface CameraPoint {x:number; y:number;}
const CLICK_SLOP = 6;
// Relative to the remote cursor hidden state reported by the host. When the state
// is unavailable (undefined) the manual camera mode is left untouched.
export function cameraAutoHidePolicy(autoHide:boolean,remoteCursorHidden:boolean|undefined):CameraPolicy {
  if(!autoHide||remoteCursorHidden===undefined){return {cameraMode:undefined,hideControls:false};}
  return {cameraMode:remoteCursorHidden,hideControls:!remoteCursorHidden};
}
export function cameraDragButton(dragType:string):number {
  return dragType==='left'?1:dragType==='right'?2:dragType==='middle'?4:0;
}
// Map a viewport point into the letterboxed video rect, returning undefined in the bars.
export function cameraNormalizedPoint(x:number,y:number,viewportW:number,viewportH:number,frameW:number,frameH:number):CameraPoint|undefined {
  if(![x,y,viewportW,viewportH,frameW,frameH].every(Number.isFinite)||viewportW<=0||viewportH<=0||frameW<=0||frameH<=0){return undefined;}
  const scale=Math.min(viewportW/frameW,viewportH/frameH);
  const width=frameW*scale,height=frameH*scale;
  const left=(viewportW-width)/2,top=(viewportH-height)/2;
  if(x<left||y<top||x>left+width||y>top+height){return undefined;}
  return {x:Math.max(0,Math.min(1,(x-left)/width)),y:Math.max(0,Math.min(1,(y-top)/height))};
}
// A manually selected one-touch relative/absolute primitive. It never infers
// remote pointer-lock state, clicks, hides controls, or starts itself.
export class CameraGesture {
 private activeId:number=-1;private generation:number=0;private lastX:number=0;private lastY:number=0;private residualX:number=0;private residualY:number=0;
 private settings:CameraSettings={zone:'full',sensitivityX:1,sensitivityY:1};
 private send:(dx:number,dy:number)=>boolean;private failure:()=>void;
 private pressButton:(button:number,down:boolean)=>boolean;
 private moveAbsolute:((x:number,y:number)=>boolean)|undefined;
 private heldButton:number=0;private startX:number=0;private startY:number=0;private travel:number=0;
 private viewportW:number=0;private viewportH:number=0;private frameW:number=0;private frameH:number=0;
 constructor(send:(dx:number,dy:number)=>boolean,failure:()=>void,
   pressButton:(button:number,down:boolean)=>boolean=(_button:number,_down:boolean)=>true,
   moveAbsolute?:(x:number,y:number)=>boolean){this.send=send;this.failure=failure;this.pressButton=pressButton;this.moveAbsolute=moveAbsolute;}
 configure(settings:CameraSettings):boolean {
  if(this.activeId>=0||!settings||!['full','right_half'].includes(settings.zone)||!Number.isFinite(settings.sensitivityX)||!Number.isFinite(settings.sensitivityY)||settings.sensitivityX<0.1||settings.sensitivityX>10||settings.sensitivityY<0.1||settings.sensitivityY>10){return false;}
  this.settings={zone:settings.zone,sensitivityX:settings.sensitivityX,sensitivityY:settings.sensitivityY,
    dragType:typeof settings.dragType==='string'?settings.dragType:'mouse',
    mouseMove:settings.mouseMove==='absolute'?'absolute':'relative',
    moveToClick:settings.moveToClick===true,autoHide:settings.autoHide===true};return true;
 }
 setFrame(frameW:number,frameH:number):void {
  if(Number.isFinite(frameW)&&Number.isFinite(frameH)&&frameW>0&&frameH>0){this.frameW=frameW;this.frameH=frameH;}
 }
 epoch():number{return this.generation;}
 begin(id:number,x:number,y:number,width:number,height:number,epoch:number):boolean {
  if(epoch!==this.generation||this.activeId>=0||!Number.isInteger(id)||id<0||![x,y,width,height].every(Number.isFinite)||width<=0||height<=0||x<0||y<0||x>width||y>height||this.settings.zone==='right_half'&&x<width/2){return false;}
  this.activeId=id;this.lastX=x;this.lastY=y;this.residualX=0;this.residualY=0;
  this.viewportW=width;this.viewportH=height;this.startX=x;this.startY=y;this.travel=0;
  this.heldButton=cameraDragButton(this.settings.dragType||'mouse');
  if(this.settings.mouseMove==='absolute'&&this.moveAbsolute){
   const start=cameraNormalizedPoint(x,y,width,height,this.frameW,this.frameH);
   if(!start||!this.moveAbsolute(start.x,start.y)){this.heldButton=0;this.activeId=-1;return false;}
  }
  if(this.heldButton>0&&!this.pressButton(this.heldButton,true)){this.activeId=-1;this.heldButton=0;this.failure();return false;}
  return true;
 }
 move(id:number,x:number,y:number,epoch:number):boolean {
  if(epoch!==this.generation||id!==this.activeId){return false;}if(!Number.isFinite(x)||!Number.isFinite(y)){this.reset();try{this.failure();}catch(_){}return false;}
  this.travel+=Math.abs(x-this.lastX)+Math.abs(y-this.lastY);
  if(this.settings.mouseMove==='absolute'&&this.moveAbsolute){
   const point=cameraNormalizedPoint(x,y,this.viewportW,this.viewportH,this.frameW,this.frameH);
   this.lastX=x;this.lastY=y;
   if(!point){return true;}
   if(!this.moveAbsolute(point.x,point.y)){this.reset();try{this.failure();}catch(_){}return false;}return true;
  }
  const dx=Math.max(-512,Math.min(512,x-this.lastX))*this.settings.sensitivityX,dy=Math.max(-512,Math.min(512,y-this.lastY))*this.settings.sensitivityY;
  this.lastX=x;this.lastY=y;this.residualX+=dx;this.residualY+=dy;
  const outX=Math.trunc(this.residualX),outY=Math.trunc(this.residualY);this.residualX-=outX;this.residualY-=outY;
  if(!outX&&!outY){return true;}
  let accepted=false;try{accepted=this.send(outX,outY);}catch(_){accepted=false;}
  if(!accepted){this.reset();try{this.failure();}catch(_){}return false;}return true;
 }
 end(id:number):boolean {
  if(id!==this.activeId){return false;}
  const click=this.settings.moveToClick===true&&this.heldButton===0&&this.travel<=CLICK_SLOP;
  const button=this.heldButton;this.activeId=-1;this.heldButton=0;this.residualX=0;this.residualY=0;
  if(button>0){this.pressButton(button,false);}
  if(click){
   const point=this.settings.mouseMove==='absolute'&&this.moveAbsolute
     ?cameraNormalizedPoint(this.lastX,this.lastY,this.viewportW,this.viewportH,this.frameW,this.frameH):undefined;
   if(this.settings.mouseMove==='absolute'&&this.moveAbsolute&&!point){return false;}
   this.pressButton(1,true);this.pressButton(1,false);
  }  return true;
 }
 reset():void {
  this.generation++;this.activeId=-1;this.residualX=0;this.residualY=0;this.travel=0;
  if(this.heldButton>0){const button=this.heldButton;this.heldButton=0;try{this.pressButton(button,false);}catch(_){}}
 }
}
