import { RemotePreferences } from './RemotePreferences';
import { DeviceMenuOrder } from './DeviceMenuOrder';
import { MORE_ACTIONS, moveMoreAction, moreActionLabel, lockResultNotice } from './DeviceDetailsModel';
import { common, bundleManager } from '@kit.AbilityKit';
import { LibraryTabs } from './LibraryTabs';
import { libraryTabState } from './LibraryTabState';
import { detailSessionInvalidated } from './LivePreviewModel';
import { LiveDesktopPreview } from './LiveDesktopPreview';
import { deviceLockRequest } from './DeviceLockRequest';
import { PinnedApplications } from './PinnedApplications';
import { image } from '@kit.ImageKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { compactPhoneLayout, compactDeviceCoverHeight, phoneLandscape } from './DeviceLayoutModel';
import { deviceWallpapers } from './DeviceWallpapers';
import { remoteThumbnails } from './RemoteThumbnail';
import { pcHost } from '../pc/PcHostService';
import { pcFileWindows } from '../pc/PcFileWindows';
import { AppNavigation } from '../pc/AppNavigation';
import { client, AuthView, emptyView } from './AuthClient';
import { accounts } from './AccountRegistry';
import { accountMeta } from './AccountMeta';
import { setLoginSlot, accountLoginBlocked, reloginActiveBlocked } from './AccountIntent';
import { AccountGroup, accountDisplayLabel, myAccountDisplayLabel, groupCards, isFolded, toggleFold } from './MultiAccountModel';
import { DeviceCard, deviceCards, visibleDeviceCards, listIsStale, selectionMatches } from './DeviceListModel';
import { UiColor, UiFont, UiSpace, UiSegmentControl, UiOpacity, UiStatusBadge, UiSecondaryButton, UiNotice, UiPageHeader } from './UiFoundation';
import { showUiThemeDialog } from './UiThemeDialog';
import { session } from './SessionClient';
import { RemoteRoute } from './RemoteRoute';
import { windowPolicy } from './WindowPolicy';

interface FileTransferRoute {deviceKey:string;deviceName?:string;confirmed:boolean;}

@Entry
@Component
struct Devices {
  @State private detailSessionKey:string='';
  @State private detailSessionName:string='';
  @State private detailLockToken:string='';
  @State private detailRequestId:number=0;
  private detailListStartedAt:number=0;
  @State private thumbnailVersion:number=0;
  @State private wallpaperVersion:number=0;
  private offWallpapers:()=>void=()=>{};
  private offThumbnails:()=>void=()=>{};
  @State private sharing:boolean=false;
  @State private allDevices:boolean=false;
  @State private selectedKey:string='';
  @State private detailOpen:boolean=false;
  @State private moreOpen:boolean=false;
  @State private removingDevice:boolean=false;
  @State private orderEditing:boolean=false;
  @State private orderSaving:boolean=false;
  @State private moreOrder:string[]=MORE_ACTIONS.slice();
  private orderPrefs:DeviceMenuOrder|undefined=undefined;
  private lockNoticeTimer:number=-1;
  @State private accountOpen:boolean=libraryTabState.selected==='account';
  @State private folded:string[]=[];
  @State private accountGroups:AccountGroup[]=[];
  @State private selectedAccount:number=0;
  @State private defaultAccount:number=0;
  @State private filterAllAccounts:boolean=true;
  @State private slotViews:AuthView[]=accounts.views();
  @State private refreshBusySlots:boolean[]=[];
  @State private refreshQueuedSlots:boolean[]=[];
  @State private noteSlot:number=-1;
  @State private noteDraft:string='';
  @StorageLink('uuWindowWidth') private windowWidth:number=0;
  @StorageLink('uuWindowHeight') private windowHeight:number=0;
  private offShare:()=>void=()=>{};
  @State private view: AuthView = emptyView();
  @State private cards: DeviceCard[] = [];
  @State private stale: boolean = true;
  private allocatingLogin:boolean=false;
  @State private message: string = '';
  @State private navigating: boolean = false;
  @State private confirming: boolean = false;
  @State private controlDisconnecting:boolean=false;
  @State private sessionBlocked:boolean=false;
  @State private sessionClosing:boolean=false;
  private offSession:()=>void=()=>{};
  @StorageLink('uuSafeTop') private safeTop: number = 12;
  @StorageLink('uuSafeBottom') private safeBottom: number = 12;
  private visible: boolean = false;
  private timer: number = -1;
  private refreshDueAtSlots:number[]=[];
  @State private refreshBusy:boolean=false;
  @State private refreshQueued:boolean=false;
  private actionEpoch:number=0;
  private stopObserving: () => void = () => {};
  private offAccounts:()=>void=()=>{};


  aboutToAppear(): void {
    this.prepareSlots(true);
    const context=this.getUIContext().getHostContext() as common.UIAbilityContext;deviceWallpapers.setContext(context);this.orderPrefs=new DeviceMenuOrder(context);
    this.filterAllAccounts=accountMeta.filterAllAccounts();
    this.visible = true;this.offThumbnails=remoteThumbnails.observe((version:number)=>{this.thumbnailVersion=version;});deviceWallpapers.setVisible(true);this.offWallpapers=deviceWallpapers.observe((version:number)=>{this.wallpaperVersion=version;});
    this.offSession=session.monitorState((blocked:boolean)=>{
      const wasClosing=this.sessionClosing;
      this.sessionClosing=session.isClosing;this.sessionBlocked=blocked;
      if(!blocked&&wasClosing&&this.visible){this.ensureActiveAccount();this.rebuild();}
      if(!blocked&&this.refreshQueued){this.autoRefresh(true);}
    });
    this.offShare=pcHost.observe(()=>{this.sharing=pcHost.blocksOutgoing;});
    windowPolicy.applyRemote(false);
    this.offAccounts=accounts.monitor(()=>this.onAccountsChanged());
    this.timer = setInterval(() => { this.rebuild();this.autoRefresh(); }, 5000);
    this.autoRefresh(true);
  }
  aboutToDisappear(): void {
    this.clearNotice();deviceLockRequest.takeResult(this.selectedKey);this.actionEpoch++;this.confirming=false;this.closeDetailSession();this.visible = false;this.offThumbnails();this.offWallpapers();deviceWallpapers.setVisible(false);
    this.offAccounts();this.offShare();this.offSession();
    if (this.timer >= 0) { clearInterval(this.timer); this.timer = -1; }
  }
  onPageShow(): void {
    this.visible = true;this.prepareSlots(true);deviceWallpapers.setVisible(true);
    this.sessionClosing=session.isClosing;this.sessionBlocked=session.busy||session.isClosing||session.detailSessionActive;
    this.navigating = false;this.confirming=false;
    windowPolicy.applyRemote(false);
    deviceLockRequest.takeResult(this.selectedKey);
    this.clearNotice();
    this.filterAllAccounts=accountMeta.filterAllAccounts();
    this.ensureActiveAccount();this.refreshQueuedSlots=accounts.views().map((view:AuthView)=>view.loggedIn);this.refreshQueued=true;
    this.autoRefresh(true);this.rebuild();
  }
  onPageHide(): void { this.refreshQueued=false;this.clearNotice();deviceLockRequest.takeResult(this.selectedKey);this.actionEpoch++;this.confirming=false;this.closeDetailSession();this.visible = false;deviceWallpapers.setVisible(false); }
  private prepareSlots(show:boolean):void{
    for(let slot:number=0;slot<client.slotCount();slot++){
      if(show||(this.visible&&slot>=this.refreshDueAtSlots.length)){client.setForegroundSlot(slot,true);}
      if(slot>=this.refreshDueAtSlots.length){this.refreshDueAtSlots.push(0);}
      if(slot>=this.refreshBusySlots.length){this.refreshBusySlots.push(false);}
      if(slot>=this.refreshQueuedSlots.length){this.refreshQueuedSlots.push(false);}
    }
  }
  private slotStale(slot:number):boolean{const v=client.viewSlot(slot);return listIsStale(v.devicesUpdatedAtMs,v.devicesRefreshFailed,Date.now());}
  private slotBusy(slot:number):boolean{return this.refreshBusySlots[slot]===true;}
  private rebuild(): void {
    this.thumbnailVersion=remoteThumbnails.version;
    const now: number = Date.now();
    this.view=client.view;
    this.defaultAccount=accountMeta.defaultSlot();
    this.slotViews=accounts.views();
    const savedSlot=accountMeta.selectedSlot();
    const loggedSlots=accounts.loggedSlots();
    this.selectedAccount=this.slotViews[savedSlot]?.loggedIn?savedSlot:loggedSlots.length>0?loggedSlots[0]:client.activeSlot();
    this.prepareSlots(false);
    this.stale = listIsStale(this.view.devicesUpdatedAtMs,this.view.devicesRefreshFailed,now);
    this.cards = deviceCards(this.view.devices, this.stale, session.checkingEndedDevice);
    const groups:AccountGroup[]=[];
    for(let slot:number=0;slot<client.slotCount();slot++){
      const view=client.viewSlot(slot);
      if(!view.loggedIn){continue;}
      accountMeta.bind(slot,view.accountIdentity||view.wallpaperAccountKey||'',view.wallpaperAccountKey||'');
      const stale=listIsStale(view.devicesUpdatedAtMs,view.devicesRefreshFailed,now);
      groups.push({slot:slot,accountKey:view.accountIdentity||view.wallpaperAccountKey||'',accountLabel:accountDisplayLabel(view,slot,accountMeta.note(slot)),note:accountMeta.note(slot),isDefault:accountMeta.defaultSlot()===slot,stale:stale,cards:deviceCards(view.devices,stale,slot===client.activeSlot()?session.checkingEndedDevice:'')});
    }
    this.accountGroups=groups;
    if(this.detailSessionKey&&detailSessionInvalidated(this.cards,this.detailSessionKey,this.detailSessionName,this.detailListStartedAt,this.view.devicesUpdatedAtMs,this.view.devicesRefreshFailed)){this.closeDetailSession();}
    for(const group of groups){
      const slot=group.slot;
      deviceWallpapers.syncAccount(slot,visibleDeviceCards(group.cards,false),this.slotViews[slot].refreshes,
        slot===client.activeSlot()?this.selectedKey:'');
    }
  }
  private ensureActiveAccount():void{
    if(session.busy||session.isClosing||client.view.loggedIn){return;}
    const logged=accounts.loggedSlots();
    if(logged.length>0){client.activate(logged[0]);}
  }
  private onAccountsChanged():void{
    const currentDefault=accountMeta.defaultSlot();
    const loggedNow=accounts.loggedSlots();
    if(loggedNow.length>0&&!client.viewSlot(currentDefault).loggedIn&&!pcHost.busy&&!pcHost.accountTransitionBusy){
      accountMeta.normalizeSelection(loggedNow);
      this.defaultAccount=accountMeta.defaultSlot();
    }
    this.rebuild();
    if(!this.visible||session.busy||session.isClosing){return;}
    const logged=accounts.loggedSlots();
    if(logged.length===0){this.closeDetailSession();this.getUIContext().getRouter().replaceUrl({url:'pages/Index'}).catch(()=>{});return;}
    if(!client.view.loggedIn){this.resetAccountSelection();client.activate(logged[0]);this.rebuild();}
  }
  private autoRefresh(force:boolean=false):void{
    if(!this.visible||this.navigating||this.confirming||this.controlDisconnecting||session.busy||session.isClosing||session.detailSessionActive){return;}
    const now=Date.now();
    for(let slot:number=0;slot<client.slotCount();slot++){
      const view=client.viewSlot(slot);
      if(!view.loggedIn||this.refreshBusySlots[slot]){continue;}
      const due=this.refreshDueAtSlots[slot];
      if(!force&&now<due&&due-now<=30000){continue;}
      this.refreshQueued=false;this.refreshDueAtSlots[slot]=now+30000;this.refreshQueuedSlots[slot]=false;this.refreshBusySlots[slot]=true;this.refreshBusy=true;
      accounts.refresh(slot,true).finally(()=>{
        this.refreshBusySlots[slot]=false;this.refreshQueuedSlots[slot]=false;
        this.refreshBusy=this.refreshBusySlots.indexOf(true)>=0;
        if(this.visible){this.rebuild();}
      });
    }
  }
  private refresh():void{this.autoRefresh(true);}
  private async freshTarget(key:string,name:string):Promise<DeviceCard|undefined>{
    const run=this.actionEpoch;
    const confirmed=await client.refreshDevices();
    if(!this.visible||run!==this.actionEpoch){return undefined;}
    this.view=client.view;this.rebuild();
    if(!confirmed&&(!this.view.loggedIn||!(this.view.devicesUpdatedAtMs>0))){this.message='暂时无法获取设备，请稍后再试。';return undefined;}
    const target=this.cards.find((card:DeviceCard)=>card.key===key&&card.name===name);
    if(!target||!target.connectable){this.message=target?.presence==='offline'?'设备已离线，未建立连接。':'设备状态已变化，未建立连接。';return undefined;}
    return target;
  }
  private canRemoveDevice(card:DeviceCard):boolean{
    return this.visible&&this.view.loggedIn&&!card.current&&!this.confirming&&!this.removingDevice&&!session.busy&&!session.isClosing;
  }
  private requestDeviceRemoval(card:DeviceCard):void{
    if(!this.canRemoveDevice(card)){return;}
    const revision=this.actionEpoch;
    const details=card.name+(card.recordLabel?'\n'+card.recordLabel:'')+'\n'+card.statusLabel;
    this.confirming=true;
    const cancel=():void=>{this.confirming=false;};
    showUiThemeDialog(this.getUIContext(),{
      title:'删除设备？',message:details+'\n删除后，这台设备需要重新绑定才能继续远程访问。',
      buttons:[{tone:'cancel',value:'取消',action:cancel},
      {tone:'danger',value:'删除设备', action:()=>{cancel();this.removeSelectedDevice(card,revision);}}],
      cancel:cancel
    });
  }
  private async removeSelectedDevice(card:DeviceCard,revision:number):Promise<void>{
    if(!this.canRemoveDevice(card)||revision!==this.actionEpoch){return;}
    this.removingDevice=true;
    this.message='正在核对设备并提交删除请求…';
    try{
      const result=await client.removeDevice(card.key,card.name);
      if(!this.visible||revision!==this.actionEpoch){return;}
      this.view=client.view;
      this.rebuild();
      if(result==='removed'){
        if(this.selectedKey===card.key){this.closeDetails();}
        this.message='已从账号删除 '+card.name+'。';
      }else if(result==='changed'){
        this.message='设备名称或控制状态已变化，请刷新后核对。';
      }else if(result==='rejected'){
        this.message='服务端拒绝删除设备（HTTP '+this.view.httpStatus+'，服务代码 '+this.view.apiCode+'）。';
      }else{
        this.message='尚未确认删除结果，请刷新设备列表后查看。';
      }
    }finally{this.removingDevice=false;}
  }
  @Builder
  private removeDeviceButton(card:DeviceCard){
    if(!card.current){
      Button(this.removingDevice?'正在处理…':'删除设备',{type:ButtonType.Normal})
        .id('removeDevice').fontColor(UiColor.error).backgroundColor(UiColor.errorSoft)
        .borderRadius(UiSpace.controlRadius).constraintSize({minHeight:48}).width('100%')
        .accessibilityText(this.removingDevice?'正在删除设备':'删除设备，'+card.name)
        .enabled(this.canRemoveDevice(card)).onClick(()=>this.requestDeviceRemoval(card))
    }
  }
  private detailControlText(key:string):string {
    const card=this.selected();
    if(!card||card.key!==key||card.controlState==='idle'||card.controlState==='locally-ended'){return '';}
    return this.stale&&this.refreshBusy?'正在更新设备状态…':this.stale&&this.refreshQueued?'等待更新设备状态…':card.controlLabel;
  }
  private controlDisconnectTarget(key:string):DeviceCard|undefined {
    const card=this.selected();
    return card?.key===key&&!card.current&&!this.stale&&card.participantToken?card:undefined;
  }
  private requestControlDisconnect(key:string):void{
    const card=this.controlDisconnectTarget(key);
    if(!card||!this.visible||this.confirming||this.controlDisconnecting||session.busy||session.isClosing){return;}
    this.confirming=true;const name=card.name;const token=card.participantToken;const run=this.actionEpoch;
    const cancel=():void=>{this.confirming=false;};
    showUiThemeDialog(this.getUIContext(),{title:'断开该设备的全部控制？',message:name+'\n'+card.controlLabel+'\n将中断这台设备当前的所有远程控制。确认后会重新读取状态；若控制端已变化则取消。',cancel:cancel,buttons:[{tone:'cancel',value:'取消',action:cancel},{tone:'danger',value:'断开全部控制',action:()=>{this.confirming=false;this.disconnectControl(key,name,token,run);}}]});
  }
  private async disconnectControl(key:string,name:string,token:string,run:number):Promise<void>{
    if(this.controlDisconnecting||!this.visible||run!==this.actionEpoch){return;}this.controlDisconnecting=true;
    try{const beforeRefresh=client.view.refreshes;const refreshed=await client.refreshDevices(true);if(!this.visible||run!==this.actionEpoch){return;}this.view=client.view;this.rebuild();
      const target=this.controlDisconnectTarget(key);
      if(!refreshed||client.view.refreshes<=beforeRefresh||!target||target.name!==name||!token||target.participantToken!==token||session.busy||session.isClosing){this.message='控制状态已变化或无法确认，请重新查看后再操作。';return;}
      const sent=await client.clearDeviceControl(key,token);if(!this.visible||run!==this.actionEpoch){return;}
      if(!sent){this.message='断开请求未确认（HTTP '+client.view.httpStatus+'，服务代码 '+client.view.apiCode+'），请刷新后重试。';return;}
      this.message='已提交断开请求，正在确认设备状态…';const checked=await client.refreshDevices(true);if(!this.visible||run!==this.actionEpoch){return;}
      this.view=client.view;this.rebuild();const after=this.cards.find((item:DeviceCard)=>item.key===key);
      this.message=checked&&after?.controlState==='idle'?'已确认该设备当前没有控制端。':'断开请求已提交，但尚未确认控制全部结束，请刷新查看。';
    }finally{this.controlDisconnecting=false;}
  }
  private requestTakeover(card:DeviceCard):void{
    if(!this.visible||this.confirming||this.controlDisconnecting||!this.ready(card)||!selectionMatches(this.cards,card.key,card.name)){return;}
    this.confirming=true;
    const cancel=():void=>{this.confirming=false;};
    showUiThemeDialog(this.getUIContext(),{title:'接管此设备？',message:card.name+'\n'+card.controlLabel+'\n接管将断开目标设备当前的远程控制，并立即进入远程桌面。',cancel:cancel,buttons:[{tone:'cancel',value:'取消',action:cancel},{tone:'danger',value:'接管设备',action:()=>{this.confirming=false;this.enter(card.key,card.name,'',true);}}]});
  }
  @Builder private detailControlStatus(key:string){
    if(this.detailControlText(key)){
      Text(this.detailControlText(key)).id('deviceControlStatus').fontSize(UiFont.bodySm).fontColor(UiColor.secondary).width('100%')
    }
    if(this.controlDisconnectTarget(key)){
      Row({space:10}){
        Button('接管设备').id('takeoverDeviceControl').accessibilityText('接管设备并进入远程桌面').fontSize(UiFont.caption)
          .fontColor(UiColor.onPrimary).backgroundColor(UiColor.primary)
          .enabled(this.ready(this.controlDisconnectTarget(key)!)&&!this.controlDisconnecting)
          .onClick(()=>{const card=this.controlDisconnectTarget(key);if(card){this.requestTakeover(card);}})
        Button(this.controlDisconnecting?'处理中…':'断开控制').id('disconnectDeviceControl').accessibilityText(this.controlDisconnecting?'正在断开控制':'断开该设备的全部控制').fontSize(UiFont.caption)
          .fontColor(UiColor.error).backgroundColor(UiColor.errorSoft)
          .enabled(!this.controlDisconnecting&&!this.confirming&&!session.busy&&!session.isClosing)
          .onClick(()=>this.requestControlDisconnect(key))
      }.width('100%')
    }
  }
  private controllable(slot:number,presence:string):DeviceCard[]{
    return visibleDeviceCards(groupCards(this.accountGroups,slot,presence),false);
  }
  private groupId(group:AccountGroup):string{
    return JSON.stringify(group)+'|'+client.activeSlot().toString()+'|'+this.wallpaperVersion.toString()+'|'+accountMeta.offlineCollapsed(group.slot).toString();
  }
  private connect(card: DeviceCard, initialTool: string = '', appName:string=''): void {
    this.clearNotice();this.rebuild();
    if (!selectionMatches(this.cards, card.key, card.name) || this.navigating || this.confirming || session.busy || session.isClosing) { return; }
    if(initialTool===''||initialTool==='watch'){this.enter(card.key,card.name,initialTool);return;}
    this.confirming = true;
    showUiThemeDialog(this.getUIContext(),{
      title: appName?'连接并打开「'+appName+'」？':initialTool==='lock_now'?'立即锁屏这台电脑？':initialTool==='terminal'?'连接交互终端？':'连接这台电脑？',
      message: card.name + (card.recordLabel.length > 0 ? '\n' + card.recordLabel : '') + (initialTool==='lock_now'?'\n将建立已授权会话，就绪后仅发送一次锁屏并断开。需要在电脑端解锁；可在连接期间取消。':initialTool==='terminal'?'\n将在已授权会话里请求终端，只有手动提交的内容才会发送；被控端可拒绝。':'\n请核对完整名称。连接不会抢占已有会话。'),
      cancel: () => { this.confirming = false; },
      buttons:[{tone:'cancel', value: '取消', action: () => { this.confirming = false; } },
      {tone:'primary', value: initialTool==='lock_now'?'连接并锁屏':initialTool==='terminal'?'连接终端':'进入桌面', action: () => { this.confirming = false; this.enter(card.key, card.name, initialTool); } }]
    });
  }
  private async enter(key: string, label: string, initialTool: string = '', forceJoin: boolean = false): Promise<void> {
    this.rebuild();
    if (session.busy || session.isClosing || !this.visible || this.navigating || !selectionMatches(this.cards, key, label)) {
      this.message = '设备状态已变化，未建立连接。'; return;
    }
    const action=this.actionEpoch,generation=session.generation,slot=client.activeSlot();
    const current=():boolean=>action===this.actionEpoch&&this.visible&&generation===session.generation&&slot===client.activeSlot()&&!session.busy&&!session.isClosing;
    this.navigating = true;
    this.message = '';
    session.startTiming();
    const target=await this.freshTarget(key,label);if(action!==this.actionEpoch||!this.visible){return;}if(!target){this.navigating=false;return;}
    session.markTiming('target');
    const selected=await session.select(key,label,current);if(action!==this.actionEpoch||!this.visible){return;}
    if (!selected||!current()) {
      this.message = '设备状态已变化，未建立连接。'; this.navigating = false; return;
    }
    this.view = client.view;
    this.rebuild();
    if (!this.visible || !selectionMatches(this.cards, key, label)) {
      this.message = '设备状态已变化，未建立连接。'; this.navigating = false; return;
    }
    session.markTiming('route');
    const params: RemoteRoute = { deviceKey: key, confirmed: true, initialTool: initialTool,lockToken:initialTool==='lock_now'?deviceLockRequest.create(key):undefined, forceJoin: forceJoin ? true : undefined };
    try { await this.getUIContext().getRouter().pushUrl({ url: initialTool==='terminal'?'pages/Terminal':'pages/RemoteDesktop', params: params }); }
    catch (_) { deviceLockRequest.cancel();this.message = '暂时无法打开远程桌面，请重试。'; this.navigating = false; }
  }
  private compact():boolean{return compactPhoneLayout(deviceInfo.deviceType,this.windowWidth,this.windowHeight,this.safeTop,this.safeBottom);}
  private floatingTabs():boolean{return !pcHost.supported&&this.windowWidth<=this.windowHeight;}
  private sideNavigation():boolean{return phoneLandscape(deviceInfo.deviceType,this.windowWidth,this.windowHeight);}
  private split():boolean{return this.windowWidth-(pcHost.supported&&this.windowWidth>=840?232:0)>=720;}
  private selected():DeviceCard|undefined {return this.cards.find((card:DeviceCard)=>card.key===this.selectedKey);}
  private categoryCardsFor(slot:number,category:string):DeviceCard[]{
    const group=this.accountGroups.find((item:AccountGroup)=>item.slot===slot);
    return group?group.cards.filter((card:DeviceCard)=>card.category===category).sort((a:DeviceCard,b:DeviceCard)=>Number(b.current)-Number(a.current)||a.name.localeCompare(b.name)||a.key.localeCompare(b.key)):[];
  }

  private artwork(card:DeviceCard,slot:number):Resource|image.PixelMap{const wallpaper=deviceWallpapers.get(card.key,slot);if(wallpaper){return wallpaper;}return $r('app.media.device_landscape');}
  private coverLabel(card:DeviceCard,slot:number):string{const wallpaper=deviceWallpapers.label(card.key,slot);if(deviceWallpapers.get(card.key,slot)){return wallpaper;}return '默认插画';}
  private ready(card:DeviceCard):boolean{return card.connectable&&!this.navigating&&!this.confirming&&!this.sessionBlocked&&!session.busy&&!session.isClosing&&!session.detailSessionActive;}
  onBackPress():boolean{this.clearNotice();if(this.moreOpen){this.actionEpoch++;this.navigating=false;this.confirming=false;this.closeDetailSession();this.moreOpen=false;return true;}if(this.detailSessionKey){this.closeDetailSession();this.autoRefresh(true);return true;}if(this.detailOpen||this.accountOpen){this.navigating=false;this.confirming=false;this.detailOpen=false;this.accountOpen=false;this.actionEpoch++;this.autoRefresh(true);return true;}if(this.allDevices){this.allDevices=false;return true;}return false;}
  private closeDetailSession():void{this.detailRequestId++;this.detailSessionKey='';this.detailSessionName='';this.detailLockToken='';deviceLockRequest.cancel();}
  private closeDetails():void{this.clearNotice();this.actionEpoch++;this.navigating=false;this.confirming=false;this.moreOpen=false;this.closeDetailSession();this.detailOpen=false;this.selectedKey='';this.autoRefresh(true);}
  private resetAccountSelection():void{
    this.actionEpoch++;this.detailOpen=false;this.moreOpen=false;this.selectedKey='';
    this.noteSlot=-1;this.noteDraft='';this.closeDetailSession();
  }
  private visibleGroups():AccountGroup[]{
    return this.filterAllAccounts?this.accountGroups:this.accountGroups.filter((group:AccountGroup)=>group.slot===this.selectedAccount);
  }
  private setFilterAll(value:boolean):void{
    if(this.filterAllAccounts===value){return;}
    this.filterAllAccounts=value;accountMeta.setFilterAllAccounts(value);
    this.resetAccountSelection();this.rebuild();
  }
  // Switching which account is being operated is allowed while the local host is
  // waiting or sharing (the share is bound to the default controlled account).
  // Account transitions, remote sessions or transfers still block it.
  private switchBlocked():boolean{
    const shareActive=pcHost.accountTransitionBusy&&!pcHost.waitingForConnection;
    return this.navigating||this.confirming||this.controlDisconnecting||this.removingDevice||!!pcFileWindows.route||shareActive||session.busy||session.isClosing||this.detailSessionKey.length>0||session.detailSessionActive;
  }
  private switchAccount(slot:number):boolean{
    if(session.isClosing||!client.viewSlot(slot).loggedIn){return false;}
    if(client.activeSlot()===slot){return true;}
    if(this.switchBlocked()){
      this.message='正在远程控制、共享状态切换或传输，结束后再切换账号。';return false;
    }
    this.resetAccountSelection();client.activate(slot);this.rebuild();return true;
  }
  // Detail tools use the active client without saving a library selection.
  private chooseAccountDevice(slot:number,card:DeviceCard):void{if(!this.switchAccount(slot)){return;}this.chooseDevice(card);}
  private chooseDevice(card:DeviceCard):void{this.clearNotice();this.moreOpen=false;this.actionEpoch++;this.navigating=false;this.confirming=false;if(card.key!==this.selectedKey){this.closeDetailSession();}this.selectedKey=card.key;this.detailOpen=true;this.accountOpen=false;this.message='';this.rebuild();this.autoRefresh(true);}
  private detailSessionIds():number[]{return [this.detailRequestId];}
  private requestDetailSession(card:DeviceCard,lock:boolean=false):void{
    this.clearNotice();this.rebuild();if(!this.visible||!this.ready(card)||!selectionMatches(this.cards,card.key,card.name)||this.selectedKey!==card.key){return;}
    this.confirming=true;const cancel=()=>{this.confirming=false;};
    showUiThemeDialog(this.getUIContext(),{title:lock?'立即锁屏这台电脑？':'在详情中预览实时桌面？',message:card.name+'\n'+(lock?'将建立仅允许本次锁屏的授权会话，指令发送后断开并留在详情。连接期间可取消；发送不等于执行成功。':'仅为这台电脑建立前台只读视频会话，不发送键鼠、麦克风或终端输入。切换设备、返回或进入后台会停止。'),cancel:cancel,buttons:[{tone:'cancel',value:'取消',action:cancel},{tone:'primary',value:lock?'连接并锁屏':'开始实时预览',action:()=>{
      cancel();this.rebuild();if(!this.visible||!this.ready(card)||this.selectedKey!==card.key||!selectionMatches(this.cards,card.key,card.name)){return;}
      this.beginDetailSession(card.key,card.name,lock);
    }}]});
  }
  private async beginDetailSession(key:string,name:string,lock:boolean):Promise<void>{
    const action=this.actionEpoch;this.confirming=true;
    try{const target=await this.freshTarget(key,name);if(action!==this.actionEpoch||!target||this.selectedKey!==key||session.busy||session.isClosing||session.detailSessionActive){return;}
      this.detailRequestId++;this.detailListStartedAt=this.view.devicesUpdatedAtMs;this.detailSessionName=name;this.detailLockToken=lock?deviceLockRequest.create(key):'';this.detailSessionKey=key;this.message='';
    }finally{if(action===this.actionEpoch){this.confirming=false;}}
  }
  private detailSessionStopped(id:number,message:string):void{if(id!==this.detailRequestId||!this.visible||!this.detailSessionKey){return;}this.closeDetailSession();this.showResult(message);}
  private more(card:DeviceCard):void{this.clearNotice();this.closeDetailSession();this.orderEditing=false;this.orderSaving=false;this.moreOrder=this.orderPrefs?this.orderPrefs.load(this.view.wallpaperAccountKey||'',card.key):MORE_ACTIONS.slice();this.moreOpen=true;}
  private async saveMoreOrder():Promise<void>{if(this.orderSaving){return;}const key=this.selectedKey;const account=this.view.wallpaperAccountKey||'';const action=this.actionEpoch;this.orderSaving=true;try{const saved=this.orderPrefs?await this.orderPrefs.save(account,key,this.moreOrder):false;if(this.selectedKey!==key||!this.visible||!this.moreOpen||action!==this.actionEpoch||account!==(this.view.wallpaperAccountKey||'')){return;}if(saved){this.orderEditing=false;this.message='';}else{this.message='顺序暂未保存，请稍后重试。';}}finally{if(action===this.actionEpoch){this.orderSaving=false;}}}
  private moreIcon(tool:string):Resource{return tool==='files'?$r('app.media.device_files'):tool==='watch'?$r('app.media.device_eye'):$r('app.media.device_grid');}
  private clearNotice():void{if(this.lockNoticeTimer>=0){clearTimeout(this.lockNoticeTimer);this.lockNoticeTimer=-1;}this.message='';}
  private showResult(result:string):void{this.clearNotice();const notice=lockResultNotice(result);if(notice){this.message=notice;const key=this.selectedKey;this.lockNoticeTimer=setTimeout(()=>{if(this.selectedKey===key){this.message='';}this.lockNoticeTimer=-1;},3500);}else{this.message=result;}}
  private action(card:DeviceCard,tool:string):void{this.clearNotice();if(tool==='terminal'&&card.platformLabel==='Windows'){this.openTerminalHub(card);}else if(tool==='port_mapping'){this.openPortMapping(card);}else if(tool==='more'){this.more(card);}else if(tool==='files'){this.openFiles(card);}else if(tool==='watch'){this.connect(card,'watch');}else if(tool==='lock_now'){this.requestDetailSession(card,true);}else if(tool!=='wake'){this.connect(card,tool);}}
  private async openPortMapping(card:DeviceCard):Promise<void>{
    if(!this.visible||!pcHost.supported||!this.ready(card)||card.platformLabel!=='Windows'){return;}
    this.navigating=true;
    try{
      await this.getUIContext().getRouter().pushUrl({url:'pages/PortMapping',params:{deviceKey:card.key,deviceName:card.name}});
    }catch(_){this.message='暂时无法打开端口映射。';}
    finally{this.navigating=false;}
  }
  private async openTerminalHub(card:DeviceCard):Promise<void>{
    if(!this.visible||this.navigating||this.confirming||session.busy||session.isClosing||!this.view.loggedIn){return;}
    this.closeDetailSession();this.navigating=true;
    try{await this.getUIContext().getRouter().pushUrl({url:"pages/TerminalHub",params:{deviceKey:card.key,deviceName:card.name}});}catch(_){this.message="暂时无法打开终端。";}finally{this.navigating=false;}
  }
  private async openFiles(card:DeviceCard):Promise<void>{
    if(!this.visible||this.navigating||this.confirming){return;}this.clearNotice();this.closeDetailSession();
    const waiting=this.actionEpoch;this.navigating=true;
    for(let step=0;step<160&&session.detailSessionActive;step++){await new Promise<void>((resolve:()=>void)=>{setTimeout(resolve,50);});if(!this.visible||waiting!==this.actionEpoch){return;}}
    if(session.detailSessionActive){this.navigating=false;this.message='正在结束预览，请稍后重试。';return;}
    const action=this.actionEpoch;const target=await this.freshTarget(card.key,card.name);if(!target||!this.visible||action!==this.actionEpoch||session.busy||session.isClosing){if(action===this.actionEpoch){this.navigating=false;}return;}
    const params:FileTransferRoute={deviceKey:card.key,deviceName:card.name,confirmed:true};
    if(pcHost.supported){
      try{await pcFileWindows.open({deviceKey:card.key,deviceName:card.name,borrowed:false});}
      catch(_){this.message='暂时无法打开文件窗口，请关闭已有文件窗口后重试。';}
      finally{if(action===this.actionEpoch){this.navigating=false;}}
      return;
    }
    try{await this.getUIContext().getRouter().pushUrl({url:'pages/FileTransfer',params:params});}catch(_){this.navigating=false;this.message='暂时无法打开文件传输。';}
  }
  private navigate(page:string):void{if(page==='share'){this.getUIContext().getRouter().replaceUrl({url:'pages/PcShare'}).catch(()=>{});}else{this.selectLibraryTab(page);}}
  @Builder
  deviceCard(card:DeviceCard,slot:number){
    Button({type:ButtonType.Normal}){
      Row({space:this.compact()?8:14}){
        Stack({alignContent:Alignment.BottomStart}){
          Image(this.artwork(card,slot)).accessibilityLevel('no').width('100%').height('100%').objectFit(ImageFit.Cover).opacity(card.presence==='offline'?UiOpacity.disabled:1)
          Text(card.statusLabel).fontSize(UiFont.label).fontColor(UiColor.onMedia).padding(5).backgroundColor(UiColor.mediaScrim).borderRadius(UiSpace.chipRadius).margin(5)
        }.width(this.compact()?72:112).height(this.compact()?58:92).clip(true).accessibilityLevel('no')
        Column({space:this.compact()?2:6}){
          Text(card.name).fontSize(this.compact()?UiFont.item:UiFont.body).fontWeight(FontWeight.Medium).fontColor(UiColor.text).width('100%').maxLines(this.compact()?1:2).textOverflow({overflow:TextOverflow.Ellipsis}).wordBreak(WordBreak.BREAK_ALL).id('deviceName_'+slot.toString()+'_'+card.key)
          if(this.compact()){Text(card.platformLabel+' · '+(this.slotStale(slot)&&this.slotBusy(slot)?'正在更新设备状态…':this.slotStale(slot)&&this.refreshQueuedSlots[slot]?'等待更新设备状态…':card.controlLabel)).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%').maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis})}else{Text(card.platformLabel).fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%');Text(this.slotStale(slot)&&this.slotBusy(slot)?'正在更新设备状态…':this.slotStale(slot)&&this.refreshQueuedSlots[slot]?'等待更新设备状态…':card.controlLabel).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%').maxLines(3)}
          if(card.recordLabel.length>0){Text(card.recordLabel).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')}
        }.layoutWeight(1).padding({top:this.compact()?4:8,bottom:this.compact()?4:8}).alignItems(HorizontalAlign.Start)
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize('16vp').fontColor([UiColor.secondary]).accessibilityLevel('no').flexShrink(0)
      }.width('100%').constraintSize({minHeight:this.compact()?58:92}).padding({right:this.compact()?8:16})
    }.width('100%').height('auto').padding(0).backgroundColor(UiColor.surface)
      .border({width:this.split()&&client.activeSlot()===slot&&this.selectedKey===card.key?2:0,color:UiColor.primary}).borderRadius(UiSpace.radius).clip(true)
      .accessibilityText(card.name+'，'+card.statusLabel+'，查看详情')
      .onClick(()=>this.chooseAccountDevice(slot,card))
  }
  @Builder
  otherDeviceCard(card:DeviceCard,slot:number){
    Row({space:UiSpace.gap}){Column({space:6}){Text(card.name).fontSize(UiFont.body).fontColor(UiColor.text).width('100%');Text(card.platformLabel+(card.current?' · 本机':'')).fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%');if(card.recordLabel.length>0){Text(card.recordLabel).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')}}.layoutWeight(1);Text(card.statusLabel).fontSize(UiFont.caption).fontColor(UiColor.secondary)}.width('100%').padding(UiSpace.panel).backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)
  }
  @Builder
  accountHeader(group:AccountGroup){
    Column({space:5}){
      Row({space:UiSpace.gapSm}){
        Text(group.accountLabel).id('accountHeaderTitle_'+group.slot).fontSize(UiFont.body).fontWeight(FontWeight.Bold).fontColor(UiColor.text).layoutWeight(1).maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis})
        if(group.isDefault){Text('默认被控').fontSize(UiFont.label).fontColor(UiColor.primary).padding({left:6,right:6,top:2,bottom:2}).backgroundColor(UiColor.primarySoft).borderRadius(UiSpace.chipRadius)}
      }.width('100%')
    }.width('100%').padding({left:4,right:4,top:10,bottom:4})
  }
  @Builder
  presenceGroup(group:AccountGroup,title:string,presence:string,foldable:boolean){
    if(this.controllable(group.slot,presence).length>0){
      if(foldable){
        Button({type:ButtonType.Normal}){
          Row({space:UiSpace.gapSm}){
            Text(title).fontSize(UiFont.bodySm).fontWeight(FontWeight.Medium).fontColor(UiColor.secondary)
            Text(this.controllable(group.slot,presence).length.toString()).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).layoutWeight(1)
            SymbolGlyph($r('sys.symbol.chevron_right')).fontSize('16vp').fontColor([UiColor.secondary]).accessibilityLevel('no').rotate({angle:isFolded(this.folded,group.slot,presence,accountMeta.offlineCollapsed(group.slot))?0:90})
          }.width('100%')
        }.width('100%').height(this.compact()?36:44).padding(4).backgroundColor(Color.Transparent)
          .accessibilityText(group.accountLabel+title+(isFolded(this.folded,group.slot,presence,accountMeta.offlineCollapsed(group.slot))?'，展开':'，收起'))
          .onClick(()=>{this.folded=toggleFold(this.folded,group.slot,presence,accountMeta.offlineCollapsed(group.slot));})
      }else{
        Row({space:UiSpace.gapSm}){Text(title).fontSize(UiFont.bodySm).fontWeight(FontWeight.Medium).fontColor(UiColor.secondary);Text(this.controllable(group.slot,presence).length.toString()).fontSize(UiFont.captionSm).fontColor(UiColor.secondary)}.width('100%').height(32).padding(4)
      }
      if(!foldable||!isFolded(this.folded,group.slot,presence,accountMeta.offlineCollapsed(group.slot))){
        ForEach(this.controllable(group.slot,presence),(card:DeviceCard)=>{if(card.category==='computer'){this.deviceCard(card,group.slot)}else{this.otherDeviceCard(card,group.slot)}},(card:DeviceCard)=>group.slot.toString()+'|'+card.key+'|'+JSON.stringify(card)+'|'+this.thumbnailVersion+'|'+this.wallpaperVersion)
      }
    }
  }
  @Builder
  accountSection(group:AccountGroup){
    Column({space:UiSpace.gapSm}){
      this.accountHeader(group)
      if(this.slotViews[group.slot].devicesRefreshFailed){UiNotice({text:'此账号刷新失败，请重试。',tone:'error'})}
      else if(visibleDeviceCards(group.cards,false).length===0&&!this.slotBusy(group.slot)){Text('暂无可控电脑').fontSize(UiFont.bodySm).fontColor(UiColor.secondary).width('100%')}
      this.presenceGroup(group,'在线设备','online',false)
      this.presenceGroup(group,'离线设备','offline',true)
      this.presenceGroup(group,'状态待确认','unknown',true)
    }.width('100%').padding({left:10,right:10,top:4,bottom:UiSpace.gapSm}).backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)
  }
  private showDeviceInfo(card:DeviceCard):void {
    const detail=card.platformLabel+(card.current?' · 本机':'')+(card.recordLabel?'\n'+card.recordLabel:'');
    if(this.canRemoveDevice(card)){
      showUiThemeDialog(this.getUIContext(),{title:card.name,message:detail,buttons:[{tone:'cancel',value:'关闭',action:()=>{}},
        {tone:'danger',value:'删除设备',action:()=>this.requestDeviceRemoval(card)}]});
      return;
    }
    showUiThemeDialog(this.getUIContext(),{title:card.name,message:detail,buttons:[{tone:'cancel',value:'关闭',action:()=>{}}]});
  }
  @Builder
  allDeviceRow(card:DeviceCard,slot:number){
    Button({type:ButtonType.Normal}){Row({space:14}){
      Stack({alignContent:Alignment.Center}){
        SymbolGlyph(card.category==='computer'?$r('sys.symbol.computer'):
          card.category==='mobile'?(card.tablet?$r('sys.symbol.pad'):$r('sys.symbol.phone_1')):$r('sys.symbol.questionmark_circle'))
          .fontSize('24vp').fontColor([UiColor.secondary]).accessibilityLevel('no')
      }.width(25).height(25)
      Column({space:4}){Row({space:6}){Text(card.name).id('allDeviceName_'+card.key).fontSize(UiFont.body).fontColor(UiColor.text).maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis}).layoutWeight(1);if(card.current){Text('本机').fontSize(UiFont.label).fontColor(UiColor.primary).padding({left:6,right:6,top:2,bottom:2}).backgroundColor(UiColor.primarySoft).borderRadius(UiSpace.chipRadius)}}.width('100%');if(card.recordLabel){Text(card.recordLabel).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')}}.layoutWeight(1).alignItems(HorizontalAlign.Start)
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize('16vp').fontColor([UiColor.secondary]).accessibilityLevel('no')
    }.width('100%').constraintSize({minHeight:58}).padding({left:UiSpace.panel,right:UiSpace.panel,top:UiSpace.gapSm,bottom:UiSpace.gapSm})}.width('100%').height('auto').padding(0).backgroundColor(UiColor.surface).accessibilityText(card.name+(card.current?'，本机':'')+'，查看详情').onClick(()=>{if(card.category==='computer'){this.chooseAccountDevice(slot,card);}else if(this.switchAccount(slot)){this.showDeviceInfo(card);}})
  }
  @Builder
  allDeviceSection(group:AccountGroup,title:string,category:string){
    if(this.categoryCardsFor(group.slot,category).length>0){
      Text(group.accountLabel+' · '+title+' '+this.categoryCardsFor(group.slot,category).length.toString()).fontSize(UiFont.bodySm).fontWeight(FontWeight.Medium).fontColor(UiColor.secondary).width('100%').padding({top:UiSpace.panel,bottom:6})
      Column(){ForEach(this.categoryCardsFor(group.slot,category),(card:DeviceCard)=>{this.allDeviceRow(card,group.slot)},(card:DeviceCard)=>group.slot.toString()+'|'+card.key+'|'+JSON.stringify(card))}.width('100%').borderRadius(UiSpace.radius).clip(true)
    }
  }
  @Builder
  allDevicesPage(){
    Column({space:UiSpace.gapSm}){
      Row({space:UiSpace.gapSm}){
        UiPageHeader({title:'全部设备',onBack:()=>{this.allDevices=false;this.detailOpen=false;this.closeDetailSession();}}).layoutWeight(1)
        Button(this.view.pending?'刷新中':'刷新').accessibilityText(this.view.pending?'正在刷新设备':'刷新全部设备').height(48).fontColor(UiColor.primary).backgroundColor(Color.Transparent).enabled(!this.view.pending&&!this.navigating).onClick(()=>this.refresh())
      }.width('100%')
      Scroll(){Column({space:0}){
        if(this.view.devicesRefreshFailed&&this.cards.length===0){UiNotice({text:'暂时无法获取设备，请稍后重试。',tone:'error'})}
        if(this.view.devicesIncomplete>0){UiNotice({text:'部分设备记录缺少有效标识，暂时无法展示。'})}
        if(this.message.length>0){UiNotice({text:this.message})}
        ForEach(this.visibleGroups(),(group:AccountGroup)=>{
          this.allDeviceSection(group,'电脑','computer')
          this.allDeviceSection(group,'手机/平板','mobile')
          this.allDeviceSection(group,'其他设备','unknown')
        },(group:AccountGroup)=>this.groupId(group))
        if(this.visibleGroups().length===0){Text(this.view.pending?'正在获取设备':'还没有设备').fontSize(UiFont.body).fontColor(UiColor.secondary).width('100%').textAlign(TextAlign.Center).padding(UiSpace.page)}
      }.width('100%')}.layoutWeight(1).width('100%').align(Alignment.TopStart).id('allDevicesScroll').scrollBar(BarState.Off)
    }.width('100%').height('100%')
  }
  @Builder
  accountFilterBar(){
    UiSegmentControl({keys:['accountFilterAll','accountFilterCurrent'],labels:['全部账号','仅当前账号'],
      selectedKey:this.filterAllAccounts?'accountFilterAll':'accountFilterCurrent',
      onSelect:(key:string)=>this.setFilterAll(key==='accountFilterAll')})
  }
  @Builder
  library(){
    Column({space:UiSpace.gapSm}){
      Row({space:UiSpace.gapSm}){
        Text(this.allDevices?'全部设备':'可控设备').fontSize(this.compact()?UiFont.section:UiFont.titleSm).fontWeight(FontWeight.Bold).fontColor(UiColor.text).layoutWeight(1)
        Button(this.view.pending?'刷新中':'刷新').id('refreshDevices').accessibilityText(this.view.pending?'正在刷新设备':'刷新可控设备').fontSize(UiFont.caption).fontColor(UiColor.primary).backgroundColor(Color.Transparent).height(this.compact()?40:48).enabled(!this.view.pending&&!this.navigating).onClick(()=>this.refresh())
        Button('全部设备').id('allDevicesToggle').accessibilityText('查看全部设备').fontSize(UiFont.caption).fontColor(UiColor.primary).backgroundColor(UiColor.primarySoft).height(this.compact()?40:48).padding({left:UiSpace.gap,right:UiSpace.gap}).onClick(()=>{this.allDevices=!this.allDevices;this.folded=[];this.detailOpen=false;this.closeDetailSession();})
      }.width('100%')
      if(this.view.pending&&this.cards.length===0){Text('正在更新设备状态…').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')}
      Scroll(){Column({space:UiSpace.gapSm}){
        if(this.view.deviceMigration==='failed'){UiNotice({text:'本机设备类型更新未完成（HTTP '+(this.view.migrationHttp||0)+'，服务代码 '+(this.view.migrationApi??-1)+'），已保留原身份。',tone:'error'})}
        if(this.view.deviceMigration==='readback_unconfirmed'){UiNotice({text:'设备类型更新请求已提交，但云端尚未确认类型，请刷新后检查。',tone:'error'})}
        if(this.view.deviceMigration==='alias_restore_failed'){UiNotice({text:'本机类型已更新，但原设备别名未能恢复；请在设备列表中检查。',tone:'error'})}
        if(this.view.devicesRefreshFailed&&this.cards.length===0){UiNotice({text:'暂时无法获取设备，请稍后重试。',tone:'error'})}
        if(this.message.length>0){UiNotice({text:this.message})}
        if(this.view.devicesIncomplete>0){UiNotice({text:'部分设备记录缺少有效标识，暂时无法展示。'})}
        ForEach(this.visibleGroups(),(group:AccountGroup)=>{this.accountSection(group)},(group:AccountGroup)=>this.groupId(group))
        if(this.visibleGroups().length===0){Column({space:14}){
          Image($r('app.media.ui_computer')).accessibilityLevel('no').width(52).height(52)
          Text(this.view.pending?'正在获取设备':'还没有设备').fontSize(UiFont.heading).fontColor(UiColor.text)
          Text(this.allDevices?'刷新以获取最新设备列表。':'在电脑上登录同一 UU 账号并保持在线，然后刷新。').fontSize(UiFont.bodySm).fontColor(UiColor.secondary).textAlign(TextAlign.Center)
          if(!this.view.pending){UiSecondaryButton({label:'刷新设备',onAction:()=>this.refresh()})}
        }.width('100%').padding(UiSpace.page).backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)}
      }.width('100%')}.layoutWeight(1).width('100%').align(Alignment.TopStart).id('deviceLibraryScroll').scrollBar(BarState.Off).edgeEffect(EdgeEffect.None)
    }.width('100%').height('100%')
  }
  @Builder
  shortcut(card:DeviceCard,icon:Resource,label:string,tool:string){
    Button({type:ButtonType.Normal}){
      Column({space:9}){Image(icon).width(25).height(25).fillColor(UiColor.primary).accessibilityLevel('no');Text(label).fontSize(UiFont.captionSm).fontColor(UiColor.text).textAlign(TextAlign.Center)}.width('100%').padding({top:14,bottom:14})
    }.layoutWeight(1).height('auto').padding(0).backgroundColor(UiColor.surface).borderRadius(UiSpace.buttonRadius)
      .accessibilityText(label).enabled(this.ready(card)).opacity(this.ready(card)?1:UiOpacity.disabled)
      .onClick(()=>{if(tool==='watch'){this.requestDetailSession(card);}else if(tool==='lock_now'){this.requestDetailSession(card,true);}else if(tool==='more'){this.more(card);}else{this.connect(card,tool);}})
  }
  @Builder
  actionRow(card:DeviceCard,icon:Resource,label:string,sub:string,tool:string){
    Button({type:ButtonType.Normal}){Row({space:this.compact()?8:12}){
      Image(icon).accessibilityLevel('no').width(this.compact()?20:24).height(this.compact()?20:24).fillColor(UiColor.primary)
      Column({space:4}){Text(label).fontSize(this.compact()?UiFont.bodySm:UiFont.body).fontColor(UiColor.text).width('100%');if(sub.length>0){Text(sub).fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')}}.layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize('18vp').fontColor([UiColor.secondary]).accessibilityLevel('no')
    }.width('100%').constraintSize({minHeight:this.compact()?44:0}).padding(this.compact()?UiSpace.compactPage:UiSpace.panel)}.width('100%').height('auto').padding(0).backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)
      .accessibilityText(label).accessibilityDescription(sub)
      .enabled(tool!=='wake'&&(tool==='more'||tool==='codex'&&this.view.loggedIn&&!session.busy&&!session.isClosing||this.ready(card))).opacity(tool!=='wake'&&(tool==='more'||tool==='codex'&&this.view.loggedIn&&!session.busy&&!session.isClosing||this.ready(card))?1:UiOpacity.disabled).onClick(()=>this.action(card,tool))
  }
  @Builder
  details(card:DeviceCard){
    if(this.moreOpen){this.moreTools(card)}else{
    Column({space:this.compact()?8:16}){
      Row({space:10}){
        UiPageHeader({title:card.name,titleLines:2,showBack:!this.split(),showClose:this.split(),
          backId:'closeDeviceDetails',closeId:'closeDeviceDetails',closeText:'关闭详情',
          onBack:()=>this.closeDetails(),onClose:()=>this.closeDetails()}).layoutWeight(1)
        UiStatusBadge({label:this.cards.find((row:DeviceCard)=>row.key===this.selectedKey)?.statusLabel||card.statusLabel,tone:this.stale?'unknown':(this.cards.find((row:DeviceCard)=>row.key===this.selectedKey)?.presence||card.presence)})
      }.width('100%')
      Scroll(){Column({space:UiSpace.panel}){
        if(this.message.length>0){UiNotice({text:this.message})}
        this.detailControlStatus(card.key)
        if(this.detailSessionKey===card.key){
          ForEach(this.detailSessionIds(),(id:number)=>{LiveDesktopPreview({deviceKey:this.detailSessionKey,deviceName:this.detailSessionName,lockToken:this.detailLockToken,onStopped:(message:string)=>this.detailSessionStopped(id,message)})},(id:number)=>id.toString())
        }else{
        Button({type:ButtonType.Normal}){
          Stack({alignContent:Alignment.BottomStart}){
            if(this.compact()){Image(this.artwork(card,client.activeSlot())).accessibilityLevel('no').width('100%').height(compactDeviceCoverHeight(this.windowHeight,this.safeTop,this.safeBottom)).objectFit(ImageFit.Cover)}else{Image(this.artwork(card,client.activeSlot())).accessibilityLevel('no').width('100%').aspectRatio(1.7).objectFit(ImageFit.Cover)}
            Column({space:6}){
              Row({space:UiSpace.gapSm}){
                Text(this.navigating?'正在打开…':card.connectable?'进入桌面':card.actionLabel).fontSize(this.compact()?UiFont.body:UiFont.titleSm).fontWeight(FontWeight.Bold).fontColor(UiColor.onMedia)
                if(!this.navigating&&card.connectable){
                  SymbolGlyph($r('sys.symbol.arrow_up_right')).fontSize('16vp').fontColor([UiColor.onMedia]).accessibilityLevel('no')
                }
              }
              Text(this.coverLabel(card,client.activeSlot())).fontSize(UiFont.captionSm).fontColor(UiColor.mediaCaption)
            }.width('100%').alignItems(HorizontalAlign.Start).padding(this.compact()?6:UiSpace.card).backgroundColor(UiColor.mediaScrim)
          }.width('100%').borderRadius(UiSpace.radius).clip(true)
        }.id('connectDevice_'+card.key)
          .accessibilityText(this.navigating?'正在打开…':card.connectable?'进入桌面，'+card.name:card.actionLabel)
          .accessibilityDescription(this.coverLabel(card,client.activeSlot())).width('100%').height('auto').padding(0).backgroundColor(Color.Transparent).enabled(this.ready(card)).onClick(()=>this.connect(card))
        }
        this.actionRow(card,$r('app.media.device_files'),'文件传输','','files')
        this.actionRow(card,$r('app.media.device_eye'),'观看模式','','watch')
        this.actionRow(card,$r('app.media.device_grid'),'终端',card.platformLabel==='Windows'?'普通终端、Codex':'','terminal')
        if(pcHost.supported&&card.platformLabel==='Windows'&&!card.current){
          this.actionRow(card,$r('app.media.device_grid'),'端口映射','','port_mapping')
        }
        this.actionRow(card,$r('app.media.device_grid'),'更多','','more')
        if(card.category==='computer'&&card.platformLabel==='Windows'){PinnedApplications({deviceKey:card.key,deviceName:card.name,ready:this.ready(card),launch:(id:string,name:string)=>this.connect(card,'app-'+id,name)})}
        if(!card.connectable){UiSecondaryButton({label:'刷新设备状态',onAction:()=>this.refresh()})}
      }.width('100%').padding({bottom:this.floatingTabs()?0:UiSpace.page})}.layoutWeight(1).width('100%').align(Alignment.TopStart).id('deviceDetailsScroll').scrollBar(BarState.Off)
    }.width('100%').height('100%')
  }
  }
  @Builder
  moreTools(card:DeviceCard){
    Column({space:14}){
      Row({space:UiSpace.gapSm}){
        UiPageHeader({title:'更多',onBack:()=>{this.clearNotice();this.actionEpoch++;this.navigating=false;this.confirming=false;this.closeDetailSession();this.moreOpen=false;}}).layoutWeight(1)
        Button(this.orderEditing?'保存顺序':'调整顺序').accessibilityText(this.orderEditing?'保存工具顺序':'调整工具顺序').height(48).backgroundColor(Color.Transparent).fontColor(UiColor.primary).enabled(!session.busy&&!session.isClosing&&!this.orderSaving).onClick(()=>{this.clearNotice();if(this.orderEditing){this.saveMoreOrder();}else{this.orderEditing=true;}})
      }.width('100%')
      Scroll(){Column({space:10}){
        if(this.message.length>0){UiNotice({text:this.message})}
        if(this.detailSessionKey===card.key){ForEach(this.detailSessionIds(),(id:number)=>{LiveDesktopPreview({deviceKey:this.detailSessionKey,deviceName:this.detailSessionName,lockToken:this.detailLockToken,onStopped:(message:string)=>this.detailSessionStopped(id,message)})},(id:number)=>id.toString())}
        ForEach(this.moreOrder,(tool:string)=>{
          if(this.orderEditing){
            Row({space:UiSpace.gapSm}){Text(moreActionLabel(tool)).layoutWeight(1).fontSize(UiFont.body).fontColor(UiColor.text);Button('上移').accessibilityText('上移'+moreActionLabel(tool)).height(48).enabled(!this.orderSaving&&this.moreOrder.indexOf(tool)>0).onClick(()=>{this.moreOrder=moveMoreAction(this.moreOrder,tool,-1);});Button('下移').accessibilityText('下移'+moreActionLabel(tool)).height(48).enabled(!this.orderSaving&&this.moreOrder.indexOf(tool)<this.moreOrder.length-1).onClick(()=>{this.moreOrder=moveMoreAction(this.moreOrder,tool,1);})}.width('100%').padding(UiSpace.gap).backgroundColor(UiColor.surface).borderRadius(UiSpace.buttonRadius)
          }else{this.actionRow(card,this.moreIcon(tool),moreActionLabel(tool),tool==='wake'?'此设备未报告可用的远程开机能力':'',tool)}
        },(tool:string)=>tool)
        if(!this.orderEditing){this.removeDeviceButton(card)}
      }.width('100%').padding({bottom:this.floatingTabs()?0:UiSpace.page})}.layoutWeight(1).width('100%').align(Alignment.TopStart).scrollBar(BarState.Off)
    }.width('100%').height('100%')
  }
  private accountTitle(slot:number):string{return myAccountDisplayLabel(this.slotViews[slot],slot,accountMeta.note(slot));}
  private accountBusy():boolean{return this.navigating||this.confirming||this.controlDisconnecting||this.removingDevice||!!pcFileWindows.route||pcHost.accountTransitionBusy||session.busy||session.isClosing||pcHost.busy||this.detailSessionKey.length>0||session.detailSessionActive;}
  private accountSlots():number[]{
    const slots:number[]=[];
    this.slotViews.forEach((view:AuthView,slot:number)=>{
      if(view.loggedIn||view.state==='expired'||view.state==='storage_error'){slots.push(slot);}
    });
    return slots;
  }
  private accountRowKey(slot:number):string{
    const view=this.slotViews[slot];
    return slot.toString()+'|'+(view.loggedIn?'logged':view.state)+'|'+this.accountTitle(slot)+'|'+(view.accountIdentity||view.wallpaperAccountKey||'')+'|'+accountMeta.offlineCollapsed(slot).toString();
  }
  // Adding or re-logging a non-active account is allowed while the PC is only
  // waiting for a viewer, but never while sharing/preparing/cleaning or in a session.
  private accountLoginBusy():boolean{return accountLoginBlocked({navigating:this.navigating,confirming:this.confirming,controlDisconnecting:this.controlDisconnecting,removingDevice:this.removingDevice,fileRoute:!!pcFileWindows.route,shareBlocks:pcHost.blocksAccountLogin,sessionBusy:session.busy,sessionClosing:session.isClosing,detailOpen:this.detailSessionKey.length>0,detailActive:session.detailSessionActive});}
  private async addAccount():Promise<void>{
    if(this.allocatingLogin||this.navigating){return;}
    if(this.accountLoginBusy()){this.message='正在远程控制、共享或传输，结束后再添加账号。';return;}
    this.allocatingLogin=true;
    const epoch=this.actionEpoch;
    let slot:number=-1;
    try{
      slot=await accounts.allocateLoginSlot();
    }catch(_){
      slot=-1;
    }finally{
      this.allocatingLogin=false;
    }
    if(!this.visible||!this.accountOpen||epoch!==this.actionEpoch){return;}
    if(slot<0){this.message='无法保存账号配置';return;}
    const view=client.viewSlot(slot);
    if(view.loggedIn||view.state==='expired'||view.state==='storage_error'){this.message='无法保存账号配置';return;}
    this.reloginAccount(slot);
  }
  private reloginAccount(slot:number):void{
    if(this.allocatingLogin||this.navigating){return;}
    if(this.accountLoginBusy()){this.message='正在远程控制、共享或传输，结束后再重新登录。';return;}
    if(reloginActiveBlocked(pcHost.waitingForConnection,slot,client.activeSlot())){this.message='当前账号正在等待远控连接，请先停止共享或等待连接结束后再重新登录。';return;}
    this.resetAccountSelection();this.folded=this.folded.filter((key:string)=>!key.startsWith(slot.toString()+':')&&!key.startsWith('-'+slot.toString()+':'));this.navigating=true;setLoginSlot(slot);
    this.getUIContext().getRouter().pushUrl({url:'pages/Index'}).catch(()=>{this.navigating=false;setLoginSlot(-1);this.message='暂时无法打开登录页。';});
  }
  private switchFromMy(slot:number):void{if(this.switchAccount(slot)){accountMeta.rememberSelection(slot);this.rebuild();}}
  private requestLogoutSlot(slot:number):void{
    if(this.accountBusy()){this.message='正在远程控制、共享或传输，结束后再退出该账号。';return;}
    const label=accountMeta.note(slot)||this.accountTitle(slot);
    showUiThemeDialog(this.getUIContext(),{title:'退出该账号？',message:label+'\n只退出这一个账号，其他账号仍保持登录。',buttons:[{tone:'cancel',value:'取消',action:()=>{}},{tone:'danger',value:'退出',action:()=>{if(this.accountBusy()){return;}this.resetAccountSelection();accounts.logout(slot).then(()=>{this.view=client.view;this.rebuild();});}}]});
  }
  private startNote(slot:number):void{this.noteSlot=slot;this.noteDraft=accountMeta.note(slot);}
  private saveNote():void{if(this.noteSlot>=0){accountMeta.setNote(this.noteSlot,this.noteDraft);this.noteSlot=-1;this.rebuild();}}
  private setDefaultAccount(slot:number):void{
    if(session.isClosing||session.busy||!this.slotViews[slot].loggedIn){return;}
    if(pcHost.busy||pcHost.accountTransitionBusy){this.message='需先停止共享，才能更改默认被控账号。';return;}
    this.clearNotice();
    accountMeta.setDefaultSlot(slot);
    this.defaultAccount=accountMeta.defaultSlot();
    this.rebuild();
  }
  @Builder
  accountRow(slot:number){
    Column({space:5}){
      Row({space:UiSpace.gapSm}){
        Column(){
          Text(this.accountTitle(slot)).id('accountTitle_'+slot).fontSize(UiFont.body).fontWeight(FontWeight.Medium).fontColor(UiColor.text).width('100%').maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis}).wordBreak(WordBreak.BREAK_ALL)
        }.layoutWeight(1).constraintSize({minHeight:32}).justifyContent(FlexAlign.Center)
          .accessibilityGroup(true).accessibilityText('切换到账号，'+this.accountTitle(slot)).accessibilitySelected(this.selectedAccount===slot)
          .onClick(()=>this.switchFromMy(slot))
        if(this.slotViews[slot].loggedIn){
          Column({space:4}){
            if(this.defaultAccount===slot){
              Row(){Text('默认被控').fontSize(UiFont.label).fontColor(UiColor.primary)}.justifyContent(FlexAlign.Center).width(72).height(26).backgroundColor(UiColor.primarySoft).borderRadius(UiSpace.chipRadius)
            }else{
              Button('设为默认',{type:ButtonType.Normal}).id('setDefaultAccount_'+slot).accessibilityText('设为默认被控账号，'+this.accountTitle(slot)).fontSize(UiFont.label).fontColor(UiColor.primary).width(72).height(26).padding(0).backgroundColor(UiColor.primarySoft).borderRadius(UiSpace.chipRadius).onClick(()=>{this.setDefaultAccount(slot);})
            }
            if(this.selectedAccount===slot){
              Row(){Text('使用中').fontSize(UiFont.label).fontColor(UiColor.success)}.justifyContent(FlexAlign.Center).width(72).height(26).backgroundColor(UiColor.neutralSoft).borderRadius(UiSpace.chipRadius)
            }
          }.width(72)
        }
      }.width('100%').alignItems(VerticalAlign.Top)
      if(this.slotViews[slot].state==='storage_error'&&!this.slotViews[slot].loggedIn){
        Text('安全存储暂不可用').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
      }
      if(this.noteSlot===slot){
        Row({space:UiSpace.gapSm}){
          TextInput({placeholder:'备注（仅本机显示）',text:this.noteDraft}).id('accountNoteInput').accessibilityText('账号备注').maxLength(96).layoutWeight(1).height(44).backgroundColor(UiColor.neutralSoft).borderRadius(UiSpace.chipRadius).onChange((value:string)=>{this.noteDraft=value;})
          Button('保存').accessibilityText('保存账号备注').height(44).onClick(()=>{this.saveNote();})
          Button('取消').accessibilityText('取消编辑备注').height(44).backgroundColor(UiColor.neutralSoft).fontColor(UiColor.text).onClick(()=>{this.noteSlot=-1;})
        }.width('100%')
      }
      if(this.slotViews[slot].loggedIn){
        Flex({wrap:FlexWrap.Wrap,alignItems:ItemAlign.Center,justifyContent:FlexAlign.SpaceBetween}){
          Row({space:UiSpace.gapSm}){
            Button('备注').accessibilityText('编辑账号备注，'+this.accountTitle(slot)).width(64).height(34).fontSize(UiFont.bodySm).padding(0).backgroundColor(UiColor.neutralSoft).fontColor(UiColor.text).onClick(()=>{this.startNote(slot);})
            Button('退出').accessibilityText('退出账号，'+this.accountTitle(slot)).width(64).height(34).fontSize(UiFont.bodySm).padding(0).backgroundColor(UiColor.errorSoft).fontColor(UiColor.error).onClick(()=>{this.requestLogoutSlot(slot);})
          }.margin({right:8})
          Row({space:6}){
            Text('离线设备默认折叠').fontSize(UiFont.caption).fontColor(UiColor.text)
            Toggle({type:ToggleType.Switch,isOn:accountMeta.offlineCollapsed(slot)}).id('offlineFoldDefault_'+slot).accessibilityText('离线设备默认折叠，'+this.accountTitle(slot)).onChange((value:boolean)=>{accountMeta.setOfflineCollapsed(slot,value);this.folded=this.folded.filter((key:string)=>key!==slot.toString()+':offline'&&key!=='-'+slot.toString()+':offline');this.rebuild();})
          }
        }.width('100%')
      }else{
        UiSecondaryButton({label:this.slotViews[slot].state==='expired'?'重新登录此账号':'登录此账号',onAction:()=>this.reloginAccount(slot)}).id('loginAccount_'+slot)
      }
    }.width('100%').padding(UiSpace.gap).backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)
      .border({width:this.selectedAccount===slot&&this.slotViews[slot].loggedIn?2:0,color:UiColor.primary})
      .shadow({radius:this.selectedAccount===slot&&this.slotViews[slot].loggedIn?10:0,color:UiColor.primarySoft,offsetX:0,offsetY:0})
  }
  @Builder
  account(){
    Scroll(){
    Column({space:10}){
      Text('我的').fontSize(UiFont.title).fontWeight(FontWeight.Bold).fontColor(UiColor.text).width('100%')
      if(this.message.length>0){UiNotice({text:this.message})}
      this.accountFilterBar()
      ForEach(this.accountSlots(),(slot:number)=>{
        this.accountRow(slot)
      },(slot:number)=>this.accountRowKey(slot))
      UiSecondaryButton({label:'添加账号',onAction:()=>{this.addAccount();}}).id('addAccount')
      Button({type:ButtonType.Normal}){
        Row({space:UiSpace.gap}){Column({space:5}){Text('设置').fontSize(UiFont.section).fontColor(UiColor.text).width('100%')}.layoutWeight(1);SymbolGlyph($r('sys.symbol.chevron_right')).fontSize('18vp').fontColor([UiColor.secondary]).accessibilityLevel('no')}.width('100%')
      }.id('openAppSettings').accessibilityText('打开设置').width('100%').padding(14).borderRadius(UiSpace.radius).backgroundColor(UiColor.surface).onClick(()=>{this.getUIContext().getRouter().pushUrl({url:'pages/AppSettings'}).catch(()=>{});})
    }.width('100%').padding({left:5,right:5,bottom:this.floatingTabs()?0:UiSpace.gap})
    }.width('100%').height('100%').align(Alignment.TopStart).scrollBar(BarState.Off)
  }
  @Builder
  navigation(){
    LibraryTabs({vertical:this.sideNavigation(),floating:this.floatingTabs(),selected:this.accountOpen?'account':'devices',assistanceAvailable:!this.sharing&&!this.sessionBlocked,
      onSelect:(tab:string)=>this.selectLibraryTab(tab)})
  }
  private selectLibraryTab(tab:string):void{
    if(tab==='assistance'){
      if(this.sharing||session.busy||session.isClosing){return;}
      this.clearNotice();this.moreOpen=false;this.closeDetailSession();libraryTabState.selected='assistance';
      this.getUIContext().getRouter().replaceUrl({url:'pages/Assistance'}).catch(()=>{libraryTabState.selected=this.accountOpen?'account':'devices';this.message='暂时无法打开远程协助';});return;
    }
    this.closeDetailSession();libraryTabState.selected=tab==='account'?'account':'devices';this.accountOpen=tab==='account';this.detailOpen=false;
  }
  build(){
    Row({space:this.sideNavigation()?8:24}){
      if(!pcHost.supported&&this.sideNavigation()){this.navigation()}
      if(pcHost.supported&&this.windowWidth>=840){AppNavigation({selected:this.accountOpen?'account':'devices',wide:true,onSelect:(page:string)=>this.navigate(page)})}
      Column({space:this.floatingTabs()?UiSpace.gapSm:UiSpace.gap}){
        if(pcHost.supported&&this.windowWidth<840){AppNavigation({selected:this.accountOpen?'account':'devices',onSelect:(page:string)=>this.navigate(page)})}
        if(this.sessionClosing){UiNotice({text:'正在断开连接，完成后即可重连或切换账号。'})}
        if(this.accountOpen){Column(){this.account()}.layoutWeight(1).width('100%')}
        else if(this.split()&&!this.allDevices){
          Row({space:24}){
            Column(){this.library()}.width(this.windowWidth>=1100?360:300).height('100%')
            Column(){
              if(this.detailOpen&&this.selected()){ForEach([this.selected()!],(card:DeviceCard)=>{this.details(card)},(card:DeviceCard)=>card.key)}
              else{Column({space:14}){Image($r('app.media.ui_computer')).accessibilityLevel('no').width(64).height(64);Text('选择一台设备').fontSize(UiFont.titleSm).fontColor(UiColor.text);Text('查看详情，或连接后使用远程工具').fontSize(UiFont.bodySm).fontColor(UiColor.secondary).textAlign(TextAlign.Center)}.width('100%').height('100%').justifyContent(FlexAlign.Center)}
            }.layoutWeight(1).height('100%')
          }.layoutWeight(1).width('100%').alignItems(VerticalAlign.Top)
        }else if(this.detailOpen&&this.selected()){Column(){this.details(this.selected()!)}.layoutWeight(1).width('100%')}
        else if(this.allDevices){Column(){this.allDevicesPage()}.layoutWeight(1).width('100%')}
        else{Column(){this.library()}.layoutWeight(1).width('100%')}
        if(this.floatingTabs()){
          Row(){this.navigation()}.width('100%').padding({left:UiSpace.page-UiSpace.pageInset,right:UiSpace.page-UiSpace.pageInset})
        }else if(!pcHost.supported&&!this.sideNavigation()){this.navigation()}
      }.layoutWeight(1).height('100%')
    }.padding({left:this.compact()?UiSpace.compactPage:UiSpace.pageInset,
      right:this.compact()?UiSpace.compactPage:UiSpace.pageInset,top:this.safeTop+(this.compact()?4:12),bottom:this.floatingTabs()?this.safeBottom:this.safeBottom+(this.compact()?2:4)}).width('100%').height('100%').backgroundColor(UiColor.background)
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM],[LayoutSafeAreaEdge.TOP,LayoutSafeAreaEdge.BOTTOM])
      .expandSafeArea([SafeAreaType.SYSTEM],[SafeAreaEdge.TOP,SafeAreaEdge.BOTTOM])
  }
}
