let loginSlot:number=-1;
export function setLoginSlot(slot:number):void{loginSlot=Number.isInteger(slot)&&slot>=0?slot:-1;}
export function takeLoginSlot():number{const value=loginSlot;loginSlot=-1;return value;}

// Adding or re-logging a non-active account is allowed while the host is only
// waiting for a viewer. Real sharing/preparing/cleanup, a remote session or a
// transfer still block it.
export interface AccountLoginGate {
  navigating:boolean;
  confirming:boolean;
  controlDisconnecting:boolean;
  removingDevice:boolean;
  fileRoute:boolean;
  shareBlocks:boolean;
  sessionBusy:boolean;
  sessionClosing:boolean;
  detailOpen:boolean;
  detailActive:boolean;
}
export function accountLoginBlocked(state:AccountLoginGate):boolean {
  return state.navigating||state.confirming||state.controlDisconnecting||state.removingDevice||
    state.fileRoute||state.shareBlocks||state.sessionBusy||state.sessionClosing||
    state.detailOpen||state.detailActive;
}
// A directed add-account login may never re-login the account that currently owns
// the waiting share, because that would swap the active account and stop sharing.
export function reloginActiveBlocked(waitingForConnection:boolean,slot:number,activeSlot:number):boolean {
  return waitingForConnection&&slot===activeSlot;
}
