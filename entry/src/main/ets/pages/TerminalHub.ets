// SPDX-License-Identifier: GPL-3.0-only
import { client } from './AuthClient';
import { session } from './SessionClient';
import { windowPolicy } from './WindowPolicy';
import { deviceCards } from './DeviceListModel';
import { UiColor, UiFont, UiSpace, UiPageHeader, UiPageScaffold } from './UiFoundation';
interface TerminalHubRoute {deviceKey:string;deviceName:string;}
@Entry @Component
struct TerminalHub {
 @State private connectionBusy:boolean=false;
 @State private closing:boolean=false;
 private stopState:()=>void=()=>{};
 @State private name:string='终端';@State private status:string='';@State private busy:boolean=false;
 @StorageLink('uuSafeTop') private safeTop:number=12;@StorageLink('uuSafeBottom') private safeBottom:number=12;
 private device:string='';private account:string='';private visible:boolean=false;private run:number=0;
 aboutToAppear():void{const route=this.getUIContext().getRouter().getParams() as TerminalHubRoute;if(route){this.device=route.deviceKey;this.name=route.deviceName;}this.account=client.view.wallpaperAccountKey||'';this.stopState=session.monitorState((blocked:boolean)=>{this.connectionBusy=blocked;this.closing=session.isClosing;});}
 onPageShow():void{windowPolicy.applyRemote(false);this.visible=true;this.busy=false;this.connectionBusy=session.busy||session.isClosing;}
 aboutToDisappear():void{this.stopState();}
 onPageHide():void{this.visible=false;this.run++;}
 private current(run:number):boolean{return this.visible&&this.run===run&&client.view.loggedIn&&(client.view.wallpaperAccountKey||'')===this.account;}
 private codex():void{this.ordinary('codex');}
 private async ordinary(agent:string='ordinary'):Promise<void>{
  if(!this.current(this.run)||this.busy||session.busy||session.isClosing){return;}this.busy=true;const run=this.run;
  try{await client.refreshDevices(true);if(!this.current(run)){return;}const card=deviceCards(client.view.devices,false).find((c)=>c.key===this.device&&!c.current&&c.connectable);if(!card){this.status='电脑不可连接，请刷新设备列表后重试。';return;}
   if(!await session.select(card.key,card.name,()=>this.current(run))||!this.current(run)){return;}await this.getUIContext().getRouter().pushUrl({url:'pages/Terminal',params:{deviceKey:card.key,confirmed:true,initialTool:'terminal',agent:agent}});
  }catch(_){if(this.current(run)){this.status='暂时无法打开普通终端。';}}finally{this.busy=false;}
 }
 build(){Column({space:UiSpace.panel}){
  UiPageHeader({title:'终端',onBack:()=>this.getUIContext().getRouter().back()})
  if(this.closing){Text('正在断开连接，请稍候。').fontSize(UiFont.bodySm).fontColor(UiColor.secondary)}
  Text(this.name).fontSize(UiFont.body).fontColor(UiColor.secondary).width('100%')
  Button({type:ButtonType.Normal}){Column({space:UiSpace.gapSm}){Text('普通终端').fontSize(UiFont.heading).fontWeight(FontWeight.Medium).fontColor(UiColor.text).width('100%');Text('连接官方 UU 终端；退出时可选择保留会话。').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')}.padding(UiSpace.card)}.id('terminalOrdinary').accessibilityText('打开普通终端').accessibilityDescription('退出时可选择保留会话').width('100%').height('auto').backgroundColor(UiColor.surface).borderRadius(UiSpace.radius).enabled(!this.busy&&!this.connectionBusy).onClick(()=>this.ordinary())
  Button({type:ButtonType.Normal}){Column({space:UiSpace.gapSm}){Text('Codex').fontSize(UiFont.heading).fontWeight(FontWeight.Medium).fontColor(UiColor.text).width('100%');Text('使用电脑已有 Codex CLI，直接操作其会话恢复、菜单与审批。').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')}.padding(UiSpace.card)}.id('terminalCodex').accessibilityText('打开 Codex 终端').accessibilityDescription('使用电脑已有的 Codex CLI').width('100%').height('auto').backgroundColor(UiColor.surface).borderRadius(UiSpace.radius).enabled(!this.busy&&!this.connectionBusy).onClick(()=>this.codex())
  Blank();Text(this.status).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
 }.width('100%').height('100%').padding(UiPageScaffold.padding(this.safeTop,this.safeBottom,UiSpace.pageInset,10)).backgroundColor(UiColor.background).expandSafeArea([SafeAreaType.SYSTEM],[SafeAreaEdge.TOP,SafeAreaEdge.BOTTOM])}
}
