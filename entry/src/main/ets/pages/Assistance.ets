import { AppNavigation } from '../pc/AppNavigation';
import { deviceInfo } from '@kit.BasicServicesKit';
import { phoneLandscape, compactPhoneLayout } from './DeviceLayoutModel';
import { LibraryTabs } from './LibraryTabs';
import { libraryTabState } from './LibraryTabState';
import { windowPolicy } from './WindowPolicy';
import { client } from './AuthClient';
import { session } from './SessionClient';
import { RemoteRoute } from './RemoteRoute';
import { pcHost } from '../pc/PcHostService';
import { sameAssistDeviceId } from '../pc/PcHostModel';
import { UiColor, UiFont, UiSpace, UiActionButton, UiSecondaryButton, UiNotice, UiPageScaffold } from './UiFoundation';
import { showUiThemeDialog } from './UiThemeDialog';
@Entry
@Component
struct Assistance {
  @State private partnerId:string='';
  @State private code:string='';
  @State private message:string='';
  private leaving:boolean=false;
  @State private sessionBlocked:boolean=false;
  @State private sessionClosing:boolean=false;
  private offSession:()=>void=()=>{};
  @StorageLink('uuWindowWidth') private windowWidth:number=0;
  @StorageLink('uuWindowHeight') private windowHeight:number=0;
  @StorageLink('uuSafeTop') private safeTop:number=12;
  @StorageLink('uuSafeBottom') private safeBottom:number=12;
  private floatingTabs():boolean{return !pcHost.supported&&this.windowWidth<=this.windowHeight;}
  private sideNavigation():boolean{return phoneLandscape(deviceInfo.deviceType,this.windowWidth,this.windowHeight);}
  private compact():boolean{return compactPhoneLayout(deviceInfo.deviceType,this.windowWidth,this.windowHeight,this.safeTop,this.safeBottom);}
  aboutToAppear():void {
    libraryTabState.selected='assistance';
    this.offSession=session.monitorState((blocked:boolean)=>{this.sessionBlocked=blocked;this.sessionClosing=session.isClosing;});
  }
  onPageShow():void {
    this.leaving=false;this.sessionClosing=session.isClosing;this.sessionBlocked=session.busy||session.isClosing;
    windowPolicy.applyRemote(false);
  }
  private navigate(tab:string):void {
    if(tab==='assistance'){return;}
    if(tab==='share'){this.code='';this.leaving=false;session.clearAssistance();this.getUIContext().getRouter().replaceUrl({url:'pages/PcShare'}).catch(()=>{this.message='暂时无法切换页面，请重试。';});return;}
    this.code='';this.leaving=false;session.clearAssistance();libraryTabState.selected=tab==='account'?'account':'devices';
    this.getUIContext().getRouter().replaceUrl({url:'pages/Devices'}).catch(()=>{libraryTabState.selected='assistance';this.message='暂时无法切换页面，请重试。';});
  }
  onBackPress():boolean {this.navigate('devices');return true;}
  aboutToDisappear():void {this.offSession();this.code='';if(!this.leaving){session.clearAssistance();}}
  private connect():void {
    if(!client.view.loggedIn||session.busy||session.isClosing){this.message='请先登录，并结束当前远控会话。';return;}
    if(sameAssistDeviceId(this.partnerId,pcHost.view.deviceId)){this.message='不能向本机发起远程协助，避免循环控制。';return;}
    showUiThemeDialog(this.getUIContext(),{title:'发起远程协助？',message:'确认对方已同意共享此电脑。连接后可以查看画面，并在对方授权后操作键鼠。',buttons:[{tone:'cancel',value:'取消',action:()=>{}},{tone:'primary',value:'发起协助',action:()=>{
      if(session.busy||session.isClosing){return;}
      if(!session.prepareAssistance(this.partnerId,this.code)){this.message='请填写有效的设备 ID 和临时验证码。';return;}
      this.code='';this.leaving=true;
      const params:RemoteRoute={deviceKey:'assistance',confirmed:true};
      this.getUIContext().getRouter().pushUrl({url:'pages/RemoteDesktop',params:params}).catch(()=>{this.leaving=false;session.clearAssistance();this.message='暂时无法打开远程桌面，请重试。';});
    }}]});
  }
  build() {
    Row({space:this.sideNavigation()?8:20}) {
      if(!pcHost.supported&&this.sideNavigation()){LibraryTabs({selected:'assistance',vertical:true,onSelect:(tab:string)=>this.navigate(tab)})}
      if(pcHost.supported&&this.windowWidth>=840){AppNavigation({selected:'assistance',wide:true,onSelect:(page:string)=>this.navigate(page)})}
    Column({space:this.floatingTabs()?0:(this.compact()?UiSpace.gapSm:UiSpace.pageInset)}) {
      if(pcHost.supported&&this.windowWidth<840){AppNavigation({selected:'assistance',onSelect:(page:string)=>this.navigate(page)})}
      Text('远程协助').id('assistanceTitle').fontSize(this.compact()?UiFont.section:UiFont.title).fontWeight(FontWeight.Bold).fontColor(UiColor.text).width('100%')
      Scroll(){
        Column({space:this.compact()?UiSpace.gapSm:UiSpace.card}) {
          Text('输入对方提供的设备 ID 和临时验证码。').fontSize(this.compact()?UiFont.caption:UiFont.body).fontColor(UiColor.secondary).width('100%')
          if(this.compact()){TextInput({text:this.partnerId,placeholder:'对方设备 ID'}).height(44).fontColor(UiColor.text).placeholderColor(UiColor.secondary).caretColor(UiColor.primary).backgroundColor(UiColor.surface).maxLength(256).onChange((value:string)=>{this.partnerId=value;}).id('assistancePartnerId').accessibilityText('对方设备 ID')}else{TextInput({text:this.partnerId,placeholder:'对方设备 ID'}).fontColor(UiColor.text).placeholderColor(UiColor.secondary).caretColor(UiColor.primary).backgroundColor(UiColor.surface).maxLength(256).onChange((value:string)=>{this.partnerId=value;}).id('assistancePartnerId').accessibilityText('对方设备 ID')}
          if(this.compact()){TextInput({text:this.code,placeholder:'临时验证码'}).height(44).fontColor(UiColor.text).placeholderColor(UiColor.secondary).caretColor(UiColor.primary).backgroundColor(UiColor.surface).type(InputType.Password).maxLength(1024).onChange((value:string)=>{this.code=value;}).id('assistanceCode').accessibilityText('临时验证码')}else{TextInput({text:this.code,placeholder:'临时验证码'}).fontColor(UiColor.text).placeholderColor(UiColor.secondary).caretColor(UiColor.primary).backgroundColor(UiColor.surface).type(InputType.Password).maxLength(1024).onChange((value:string)=>{this.code=value;}).id('assistanceCode').accessibilityText('临时验证码')}
          if(this.sessionClosing){UiNotice({text:'正在断开连接，完成后即可再次协助。'})}
          else if(this.message){UiNotice({text:this.message})}
          UiActionButton({label:'发起远程协助',available:this.partnerId.trim().length>0&&this.code.trim().length>0&&!this.sessionBlocked,onAction:()=>this.connect()}).id('assistanceConnect')
          Text('验证码仅用于本次连接，不会保存。请只协助你认识且已同意的人。').fontSize(this.compact()?UiFont.captionSm:UiFont.caption).fontColor(UiColor.secondary).width('100%')
        }.width('100%').constraintSize(UiPageScaffold.content(760)).padding({bottom:this.floatingTabs()?0:UiSpace.panel}).alignItems(HorizontalAlign.Start)
      }.id('assistanceFormScroll').margin({top:this.floatingTabs()?UiSpace.pageInset:0}).layoutWeight(1).width('100%').align(Alignment.TopStart).scrollBar(BarState.Off)
      if(!pcHost.supported&&!this.sideNavigation()){
        Row(){LibraryTabs({selected:'assistance',floating:this.floatingTabs(),onSelect:(tab:string)=>this.navigate(tab)})}
          .width('100%').margin({top:this.floatingTabs()?UiSpace.gapSm:0})
      }
    }.layoutWeight(1).height('100%')
    }.width('100%').height('100%').padding(UiPageScaffold.padding(this.safeTop,this.safeBottom,
      this.compact()?UiSpace.compactPage:UiSpace.page,this.compact()?4:UiSpace.gap,this.floatingTabs()?0:(this.compact()?2:4))).backgroundColor(UiColor.background)
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM],[LayoutSafeAreaEdge.TOP,LayoutSafeAreaEdge.BOTTOM])
      .expandSafeArea([SafeAreaType.SYSTEM],[SafeAreaEdge.TOP,SafeAreaEdge.BOTTOM])
  }
}
