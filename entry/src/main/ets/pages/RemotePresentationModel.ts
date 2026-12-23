export interface RemotePresentationInput {
  width:number;height:number;left:number;right:number;top:number;bottom:number;
  railWidth:number;railHeight:number;mobile:boolean;panel:boolean;frameWidth:number;frameHeight:number;railTop?:number;
  pcControlsRight?:number;
}
export interface RemotePresentation {
  x:number;y:number;width:number;height:number;panelX:number;panelY:number;panelWidth:number;panelHeight:number;
}
// Single 40vp input row with 5vp padding and a 1vp border.
export const MOBILE_TEXT_DOCK_HEIGHT:number=52;
export interface RemoteVideoTransform { scale:number;x:number;y:number; }
function positive(v:number):number{return Number.isFinite(v)?Math.max(0,v):0;}

// A recent click is only a hint. Keep the user's zoom and pan intact.
export function keyboardPan(stageHeight:number,frameHeight:number,editorTop:number,
  view:RemoteVideoTransform,anchorY:number):RemoteVideoTransform {
  const height=frameHeight*view.scale;
  const top=(stageHeight-height)/2+view.y;
  const bottom=top+height;
  const target=top+anchorY*height;
  const edge=Math.max(0,editorTop);
  const reveal=anchorY>=0&&anchorY<=1&&target>=0&&target<=stageHeight
    ?Math.min(bottom,target+Math.min(32,edge/2)):bottom;
  return {scale:view.scale,x:view.x,y:view.y-Math.max(0,reveal-edge)};
}
// Canvas uses real avoid areas only; UI padding never reduces the desktop image.
export function remotePresentation(v:RemotePresentationInput):RemotePresentation {
  const w=positive(v.width),h=positive(v.height),x=Math.min(w,positive(v.left)),y=Math.min(h,positive(v.top));
  const width=Math.max(1,w-x-positive(v.right)-positive(v.railWidth));
  const bottom=Math.min(h-positive(v.bottom)-positive(v.railHeight),v.railTop??h);
  const available=Math.max(1,bottom-y);
  if(!v.mobile){
    const margin=Math.min(8,(width-1)/2);
    const gap=Math.min(8,available-1);
    const panelWidth=Math.min(400,width-margin*2);
    const right=Math.min(Math.max(margin,positive(v.pcControlsRight??8)),width-margin-panelWidth);
    const panelHeight=Math.max(1,Math.min(620,available*0.8,Math.max(1,available-gap*2)));
    return {x:x,y:y,width:width,height:available,panelX:x+width-panelWidth-right,panelY:y+gap,panelWidth:panelWidth,panelHeight:panelHeight};
  }
  const portrait=h>w;
  let height=available,panelHeight=!portrait?available:Math.min(340,available*0.72);
  const panelWidth=Math.max(1,Math.min(portrait?width-16:360,width-16));
  let panelY=y+available-panelHeight;
  if(v.panel&&portrait){
    const ratio=positive(v.frameWidth)>0&&positive(v.frameHeight)>0?v.frameHeight/v.frameWidth:9/16;
    height=Math.max(1,Math.min(available*0.45,width*ratio));
    panelHeight=Math.max(1,Math.min(available*0.65,available-height-16));panelY=y+height+8;
    if(v.railTop!==undefined){panelHeight=Math.max(1,Math.min(panelHeight,v.railTop-8-panelY));}
  }
  return {x:x,y:y,width:width,height:height,panelX:portrait?x+8:x+width-panelWidth-8,panelY:panelY,panelWidth:panelWidth,panelHeight:panelHeight};
}

export interface RemoteRailPlacement { left:number; top:number; width:number; height:number; }
export function remoteRailPlacement(width:number,height:number,left:number,right:number,top:number,bottom:number,horizontal:boolean,compact:boolean):RemoteRailPlacement {
  const x=Math.max(0,left)+8, y=Math.max(0,top)+8;
  const availableWidth=Math.max(1,width-x-Math.max(0,right)-8);
  const availableHeight=Math.max(1,height-y-Math.max(0,bottom)-8);
  const railWidth=Math.min(availableWidth,horizontal?(compact?318:368):(compact?70:80));
  const railHeight=horizontal?Math.min(availableHeight,64):availableHeight;
  return {left:horizontal?x+(availableWidth-railWidth)/2:width-Math.max(0,right)-8-railWidth,top:horizontal?height-Math.max(0,bottom)-8-railHeight:y+(availableHeight-railHeight)/2,width:railWidth,height:railHeight};
}

export interface RailBox { x:number; y:number; width:number; height:number; }
export interface RailPoint { x:number; y:number; }
export const RAIL_DOT:number=30;
export const RAIL_HIT:number=44;

// Coordinates describe the visible circle. The transparent touch margin can extend into the safe inset.
export function railTravel(width:number,height:number,left:number,top:number,right:number,bottom:number):RailBox {
  const x=left+3,y=top+3;
  return {x:x,y:y,width:Math.max(0,width-right-x-RAIL_DOT-3),height:Math.max(0,height-bottom-y-RAIL_DOT-3)};
}

function railOverlap(point:RailPoint,rect:RailBox,margin:number):number {
  const w=Math.min(point.x+RAIL_DOT+margin,rect.x+rect.width)-Math.max(point.x-margin,rect.x);
  const h=Math.min(point.y+RAIL_DOT+margin,rect.y+rect.height)-Math.max(point.y-margin,rect.y);
  return Math.max(0,w)*Math.max(0,h);
}

export function railCorner(travel:RailBox,video:RailBox,mouse:RailBox[]):RailPoint {
  const upper:RailPoint={x:travel.x+travel.width,y:travel.y};
  const lower:RailPoint={x:upper.x,y:travel.y+travel.height};
  // Prefer a free hit target, then the corner covering less video. Ties stay at top right.
  const margin=(RAIL_HIT-RAIL_DOT)/2;
  const upperBusy=mouse.some((area:RailBox)=>railOverlap(upper,area,margin)>0);
  const lowerBusy=mouse.some((area:RailBox)=>railOverlap(lower,area,margin)>0);
  if(upperBusy!==lowerBusy){return upperBusy?lower:upper;}
  return railOverlap(lower,video,0)<railOverlap(upper,video,0)?lower:upper;
}

export function railFraction(travel:RailBox,x:number,y:number):RailPoint {
  return {x:travel.width>0?Math.max(0,Math.min(1,(x-travel.x)/travel.width)):1,
    y:travel.height>0?Math.max(0,Math.min(1,(y-travel.y)/travel.height)):0};
}
