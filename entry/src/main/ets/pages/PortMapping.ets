// SPDX-License-Identifier: GPL-3.0-only
import { preferences } from '@kit.ArkData';
import { client } from './AuthClient';
import { deviceCards } from './DeviceListModel';
import { PortMappingStatus, session } from './SessionClient';
import { PortMappingOptions, mappingRule, mappingEndpoint, readMappingRule } from './PortMappingRules';
import { UiColor, UiFont, UiSpace, UiPageHeader, UiPageScaffold } from './UiFoundation';
import { showUiThemeDialog } from './UiThemeDialog';
import { pcHost } from '../pc/PcHostService';

interface PortMappingRoute { deviceKey:string; deviceName:string; }

@Entry
@Component
struct PortMapping {
  @State private deviceKey:string='';
  @State private deviceName:string='';
  @StorageLink('uuSafeTop') private safeTop:number=12;
  @StorageLink('uuSafeBottom') private safeBottom:number=12;
  aboutToAppear():void {
    const route=this.getUIContext().getRouter().getParams() as PortMappingRoute;
    this.deviceKey=route?.deviceKey||'';this.deviceName=route?.deviceName||'';
  }
  onBackPress():boolean {this.getUIContext().getRouter().back();return true;}
  build(){
    Column({space:UiSpace.pageInset}){
      UiPageHeader({title:'端口映射',onBack:()=>this.onBackPress()}).constraintSize(UiPageScaffold.content(680))
      PortMappingPanel({deviceKey:this.deviceKey,deviceName:this.deviceName}).layoutWeight(1)
    }.width('100%').height('100%').padding(UiPageScaffold.padding(this.safeTop,this.safeBottom,UiSpace.page))
    .backgroundColor(UiColor.background).expandSafeArea([SafeAreaType.SYSTEM],[SafeAreaEdge.TOP,SafeAreaEdge.BOTTOM])
  }
}

@Component
export struct PortMappingPanel {
  @Prop deviceKey:string='';
  @Prop deviceName:string='';
  @Prop borrowed:boolean=false;
  @State private rules:PortMappingOptions[]=[];
  @State private statuses:PortMappingStatus[]=[];
  @State private editing:number=-1; // 0 = new, -1 = closed
  @State private localPort:string='';
  @State private remotePort:string='';
  @State private remoteHost:string='';
  @State private message:string='';
  @State private working:boolean=false;
  @State private blocked:boolean=false;
  @State private accessible:boolean=false;
  private store:preferences.Preferences|undefined=undefined;
  private account:string='';
  private shown:boolean=false;
  private generation:number=0;
  private roomGeneration:number=-1;
  private offState:()=>void=()=>{};
  private offMapping:()=>void=()=>{};
  private offAccount:()=>void=()=>{};

  private valid():boolean{return this.shown&&this.account.length>0&&client.view.loggedIn&&this.account===client.view.wallpaperAccountKey;}
  private prefix():string{return this.deviceKey+':';}
  private recheck():void{
    this.blocked=!this.valid()||!pcHost.supported||session.isClosing||
      (this.borrowed||session.busy? !session.canReusePortMapping(this.deviceKey):session.detailSessionActive);
  }
  aboutToAppear():void{
    this.shown=true;this.generation++;this.account=client.view.wallpaperAccountKey||'';
    if(this.valid()&&/^[a-f0-9]{64}$/.test(this.deviceKey)){
      try{
        const store=preferences.getPreferencesSync(this.getUIContext().getHostContext()!,{name:'uu_portmap_'+this.account});
        const all=store.getAllSync() as Record<string,preferences.ValueType>;
        const rows:PortMappingOptions[]=[];
        for(const key of Object.keys(all)){
          const raw=all[key];if(typeof raw!=='string'){continue;}
          const row=readMappingRule(key,this.prefix(),raw);if(row){rows.push(row);}
        }
        this.store=store;this.rules=rows.sort((a,b)=>a.ruleId-b.ruleId);this.accessible=true;
      }catch(_){this.message='无法读取此设备的映射规则。';}
    }
    this.offAccount=client.monitor(()=>{if(!this.valid()){this.accessible=false;this.editing=-1;this.rules=[];this.statuses=[];}this.recheck();});
    this.offState=session.monitorState(()=>this.recheck());
    this.offMapping=session.observePortMapping((s:PortMappingStatus)=>{
      if(!this.valid()||(session.selected&&session.selected!==this.deviceKey)){return;}
      this.statuses=this.statuses.filter((old:PortMappingStatus)=>old.ruleId!==s.ruleId).concat([s]);this.recheck();
    });
  }
  aboutToDisappear():void{
    this.shown=false;this.generation++;this.offMapping();this.offState();this.offAccount();
    if(this.roomGeneration===session.generation){session.stopPortMapping(undefined,this.deviceKey);}
    this.roomGeneration=-1;
  }
  private status(id:number):PortMappingStatus {
    return this.statuses.find((s:PortMappingStatus)=>s.ruleId===id)||{ruleId:id,state:'idle',activeConnections:0,lastError:''};
  }
  private active(id:number):boolean{const state=this.status(id).state;return state==='connecting'||state==='listening';}
  private editRule(rule?:PortMappingOptions):void{
    if(this.working||!this.valid()||(rule&&this.active(rule.ruleId))){return;}
    this.editing=rule?.ruleId||0;this.localPort=rule?String(rule.localPort):(this.rules.length===0?'16768':'');
    this.remoteHost=rule?.remoteHost||'127.0.0.1';this.remotePort=rule?String(rule.remotePort):(this.rules.length===0?'6768':'');this.message='';
  }
  private async saveRule():Promise<void>{
    if(!this.valid()||!this.store||this.working||this.editing<0||this.active(this.editing)){return;}
    const id=this.editing||this.rules.reduce((n:number,r:PortMappingOptions)=>Math.max(n,r.ruleId),0)+1;
    const rule=mappingRule(id,this.localPort,this.remoteHost,this.remotePort);
    if(!rule){this.message='请输入有效的远端地址，以及 1 至 65535 的本地和远端端口。';return;}
    this.working=true;
    try{this.store.putSync(this.prefix()+id,JSON.stringify(rule));await this.store.flush();if(this.valid()){
      this.rules=this.rules.filter((r:PortMappingOptions)=>r.ruleId!==id).concat([rule]).sort((a,b)=>a.ruleId-b.ruleId);
      this.statuses=this.statuses.filter((s:PortMappingStatus)=>s.ruleId!==id);this.editing=-1;this.message='';
    }}catch(_){this.message='保存映射规则失败。';}finally{this.working=false;}
  }
  private async removeRule(rule:PortMappingOptions):Promise<void>{
    if(!this.valid()||!this.store||this.working||this.active(rule.ruleId)){return;}
    this.working=true;
    try{this.store.deleteSync(this.prefix()+rule.ruleId);await this.store.flush();if(this.valid()){
      this.rules=this.rules.filter((r:PortMappingOptions)=>r.ruleId!==rule.ruleId);
      this.statuses=this.statuses.filter((s:PortMappingStatus)=>s.ruleId!==rule.ruleId);this.editing=-1;this.message='';
    }}catch(_){this.message='删除映射规则失败。';}finally{this.working=false;}
  }
  private async toggle(rule:PortMappingOptions):Promise<void>{
    if(!this.valid()||this.working){return;}
    const run=this.generation;this.working=true;this.message='';
    try{
      if(this.active(rule.ruleId)){await session.stopPortMapping(rule.ruleId,this.deviceKey);return;}
      this.recheck();if(this.blocked){this.message='当前会话暂不可用于此设备。';return;}
      const newRoom=!session.busy;
      if(newRoom){
        if(this.borrowed){return;}
        const fresh=await client.refreshDevices(true);
        if(!this.valid()||run!==this.generation){return;}
        if(!fresh){this.message='未能刷新本人设备列表，请重试。';return;}
        const card=deviceCards(client.view.devices,false).find((d)=>d.key===this.deviceKey&&d.connectable&&d.platformLabel==='Windows');
        if(!card||!await session.select(card.key,card.name,()=>this.valid()&&this.generation===run)){
          this.message='无法确认目标 Windows 设备在线。';return;
        }
        if(!this.valid()||run!==this.generation){return;}
        if(session.busy){this.message='当前会话已变化，请重试。';return;}
      }
      const joining=session.joinPortMappingConfirmed(this.deviceKey,rule);
      if(newRoom&&session.busy){this.roomGeneration=session.generation;}
      const started=await joining;
      if(!started&&this.valid()&&this.status(rule.ruleId).lastError===''){this.message='规则未启动，请检查会话状态或本地端口占用。';}
    }catch(_){if(this.valid()){this.message='映射操作失败。';}}finally{this.working=false;this.recheck();}
  }
  private stateText(id:number):string{
    const s=this.status(id);
    if(s.state==='listening'){return '监听中 · '+s.activeConnections+' 个连接 · 发送 '+(s.bytesSent||0)+' B / 接收 '+(s.bytesReceived||0)+' B';}
    return s.state==='connecting'?'连接中':s.state==='error'?'启动或转发失败':'已停止';
  }
  build(){
    Scroll(){Column({space:14}){
      Row({space:UiSpace.gap}){Text(this.deviceName+' · TCP 映射规则').layoutWeight(1).fontSize(UiFont.heading).fontColor(UiColor.text)
        Button('新增规则').id('addPortMappingRule').accessibilityText('新增端口映射规则').enabled(this.accessible&&!this.working).onClick(()=>this.editRule())
      }.width('100%')
      Text(this.borrowed?'每条规则可独立启停；关闭此面板不会停止映射。':'可同时转发多个本地端口；离开此页会停止本次独立映射会话，规则仍保留。').width('100%').fontSize(UiFont.caption).fontColor(UiColor.secondary)
      if(this.editing>=0){
        Column({space:UiSpace.gapSm}){
          Text(this.editing===0?'新增规则':'编辑规则').width('100%').fontSize(UiFont.body).fontColor(UiColor.text)
          TextInput({text:this.localPort,placeholder:'本地 TCP 端口'}).id('portMappingLocalPort').accessibilityText('本地 TCP 端口').type(InputType.Number).maxLength(5).onChange((v:string)=>{this.localPort=v;})
          TextInput({text:this.remoteHost,placeholder:'远端地址'}).id('portMappingRemoteHost').accessibilityText('远端地址').maxLength(255).onChange((v:string)=>{this.remoteHost=v;})
          TextInput({text:this.remotePort,placeholder:'远端 TCP 端口'}).id('portMappingRemotePort').accessibilityText('远端 TCP 端口').type(InputType.Number).maxLength(5).onChange((v:string)=>{this.remotePort=v;})
          Row({space:UiSpace.gap}){Button('保存规则').accessibilityText('保存端口映射规则').enabled(!this.working).onClick(()=>this.saveRule());Button('取消').accessibilityText('取消编辑规则').enabled(!this.working).onClick(()=>{this.editing=-1;})}
        }.width('100%').padding(UiSpace.panel).backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)
      }
      if(this.message){Text(this.message).width('100%').fontColor(UiColor.error).fontSize(UiFont.caption)}
      if(!this.rules.length&&this.editing<0){Text('暂无映射规则').fontColor(UiColor.secondary)}
      ForEach(this.rules,(rule:PortMappingOptions)=>{
        Column({space:UiSpace.gapSm}){
          Text(mappingEndpoint(rule)).width('100%').wordBreak(WordBreak.BREAK_ALL).fontColor(UiColor.text).fontSize(UiFont.body)
          Text(this.stateText(rule.ruleId)).width('100%').fontColor(UiColor.secondary).fontSize(UiFont.caption)
          if(this.status(rule.ruleId).lastError){Text(this.status(rule.ruleId).lastError).fontColor(UiColor.error).fontSize(UiFont.captionSm).width('100%')}
          Row({space:UiSpace.gapSm}){
            Button(this.active(rule.ruleId)?'停止':'启动').accessibilityText((this.active(rule.ruleId)?'停止映射，':'启动映射，')+mappingEndpoint(rule)).enabled(this.accessible&&!this.working&&this.editing<0&&(this.active(rule.ruleId)||!this.blocked)).onClick(()=>this.toggle(rule))
            Button('编辑').accessibilityText('编辑映射，'+mappingEndpoint(rule)).enabled(this.accessible&&!this.working&&!this.active(rule.ruleId)).onClick(()=>this.editRule(rule))
            Button('删除').accessibilityText('删除映射，'+mappingEndpoint(rule)).fontColor(UiColor.error).backgroundColor(UiColor.errorSoft).enabled(this.accessible&&!this.working&&!this.active(rule.ruleId)).onClick(()=>showUiThemeDialog(this.getUIContext(),{title:'删除这条规则？',message:mappingEndpoint(rule),buttons:[{tone:'cancel',value:'取消',action:()=>{}},{tone:'danger',value:'删除',action:()=>{this.removeRule(rule);}}]}))
          }
        }.width('100%').padding(UiSpace.panel).backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)
      },(rule:PortMappingOptions)=>String(rule.ruleId)+'/'+mappingEndpoint(rule))
    }.width('100%').constraintSize(UiPageScaffold.content(680))}.width('100%').align(UiPageScaffold.scrollAlign).scrollBar(BarState.Off)
  }
}
