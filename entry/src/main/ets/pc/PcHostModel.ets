// Sharing transitions are independent of page lifetime and window visibility.
// Values are shared with the PC host native bridge.
export enum ShareQuality {
  Original = 0,
  Smooth = 1,
  Balanced = 2,
  High = 3
}

export function shareQualityLabel(quality:ShareQuality):string {
  switch(quality){
    case ShareQuality.High: return '高清';
    case ShareQuality.Balanced: return '均衡';
    case ShareQuality.Smooth: return '流畅';
    default: return '原画';
  }
}

export function shareQualitySize(quality:ShareQuality):string {
  switch(quality){
    case ShareQuality.High: return '2560 × 1440';
    case ShareQuality.Balanced: return '2304 × 1296';
    case ShareQuality.Smooth: return '1920 × 1080';
    default: return '屏幕分辨率';
  }
}

export function shareQualityMaxFps(quality:ShareQuality):number {
  switch(quality){
    case ShareQuality.Balanced: return 45;
    case ShareQuality.Smooth: return 30;
    default: return 60;
  }
}

export function pcPlatform(type:string):boolean { return type==='2in1'||type==='pc'; }
export function hostStopping(phase:string):boolean {return phase==='stopping'||phase==='stop-pending'||phase==='stop-failed';}
export function hostBusy(phase:string):boolean {return phase==='preparing'||phase==='sharing'||hostStopping(phase);}
export function hostDisplayName(name:string,index:number):string {
  const trimmed=name.trim();
  return trimmed&&trimmed.toUpperCase()!=='UNKNOWN'?trimmed:'显示屏 '+(index+1);
}
export function captureEnded(state:number):boolean {return [-2,1,2,3,4,10].includes(state);}
export function canShare(loggedIn:boolean,encoder:boolean,phase:string,_viewerBusy:boolean=false):boolean {
  return loggedIn&&encoder&&!hostBusy(phase);
}
export function sameAssistDeviceId(a:string,b:string):boolean {
  const left=a.replace(/\s+/g,'');
  const right=b.replace(/\s+/g,'');
  return left.length>0&&left===right;
}
export function inputPermissionLabel(state:number):string {
  return state===2?'已允许键鼠控制':state===1?'等待系统授权':'尚未允许键鼠控制';
}
