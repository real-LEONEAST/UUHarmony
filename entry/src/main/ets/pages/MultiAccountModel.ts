import { DeviceCard, DeviceRow } from './DeviceListModel';

export interface AccountViewLike {
  loggedIn:boolean;
  accountLabel:string;
  accountIdentity?:string;
  wallpaperAccountKey?:string;
  devices:DeviceRow[];
}
export interface AccountGroup {
  slot:number;
  accountKey:string;
  accountLabel:string;
  note:string;
  isDefault:boolean;
  stale:boolean;
  cards:DeviceCard[];
}
export interface AccountDeviceCard {
  slot:number;
  accountKey:string;
  accountLabel:string;
  note:string;
  card:DeviceCard;
}
function maskedAccountPhone(view:AccountViewLike):string{
  const label=view.accountLabel.trim();
  return /^1[0-9]{2}[*]{4}[0-9]{4}$/.test(label)?label:'';
}
export function accountDisplayLabel(view:AccountViewLike,slot:number,note:string=''):string{
  return note.trim()||maskedAccountPhone(view)||('账号'+(slot+1));
}
export function myAccountDisplayLabel(view:AccountViewLike,slot:number,note:string=''):string{
  const phone=maskedAccountPhone(view);
  const remark=note.trim();
  return phone?phone+(remark?'（'+remark+'）':''):(remark||('账号'+(slot+1)));
}
export function accountViewIdentity(view:AccountViewLike):string{
  return view.accountIdentity||view.wallpaperAccountKey||'';
}
export function duplicateAccountSlot(slot:number,views:AccountViewLike[]):number{
  const key=views[slot]&&views[slot].loggedIn?accountViewIdentity(views[slot]):'';
  if(key.length===0){return -1;}
  for(let other:number=0;other<views.length;other++){
    if(other!==slot&&views[other].loggedIn&&accountViewIdentity(views[other])===key){return other;}
  }
  return -1;
}
export function visibleAccountGroups(groups:AccountGroup[]):AccountGroup[]{return groups.filter((group:AccountGroup)=>group.cards.length>0||group.accountKey.length>0);}
export function groupCards(groups:AccountGroup[],slot:number,presence:string):DeviceCard[]{
  const group=groups.find((item:AccountGroup)=>item.slot===slot);
  if(!group){return [];}
  return group.cards.filter((card:DeviceCard)=>card.presence===presence);
}
export function groupOnlineCards(groups:AccountGroup[],slot:number):DeviceCard[]{return groupCards(groups,slot,'online');}
export function accountCardCount(groups:AccountGroup[],slot:number):number{
  const group=groups.find((item:AccountGroup)=>item.slot===slot);
  return group?group.cards.length:0;
}
export function foldKey(slot:number,presence:string):string{return slot.toString()+':'+presence;}
export function isFolded(folded:string[],slot:number,presence:string,offlineDefaultCollapsed:boolean):boolean{
  const key=foldKey(slot,presence);
  if(folded.includes(key)){return true;}
  if(folded.includes('-'+key)){return false;}
  return presence==='offline'&&offlineDefaultCollapsed;
}
export function toggleFold(folded:string[],slot:number,presence:string,offlineDefaultCollapsed:boolean):string[]{
  const key=foldKey(slot,presence);
  const collapsed=isFolded(folded,slot,presence,offlineDefaultCollapsed);
  const cleared=folded.filter((item:string)=>item!==key&&item!=='-'+key);
  return cleared.concat([collapsed?'-'+key:key]);
}
