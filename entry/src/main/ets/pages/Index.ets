import { UiColor, UiFont, UiSpace, UiActionButton, UiSecondaryButton } from './UiFoundation';
import { showUiThemeDialog } from './UiThemeDialog';
import { client, AuthClient, AuthView, emptyView } from './AuthClient';
import { accounts } from './AccountRegistry';
import { takeLoginSlot } from './AccountIntent';
import { windowPolicy } from './WindowPolicy';
import { deviceInfo } from '@kit.BasicServicesKit';
import { smsPhoneDigits, smsPhoneValid, smsCodeDigits, smsEntryVisible, smsCodeEntryVisible, smsBusy, smsCooldownSec, smsSendEnabled, smsSubmitEnabled, smsSendLabel, smsSendShortLabel, smsStatusTone, smsDeadline } from './SmsLoginModel';

@Entry
@Component
struct Index {
  private phone:boolean=deviceInfo.deviceType==='phone';
  @State private view:AuthView=emptyView();
  @State private helpOpen:boolean=false;
  @State private seconds:number=0;
  @State private smsPhone:string='';
  @State private smsCode:string='';
  @State private smsCooldownUntilMs:number=0;
  @State private smsCodeDeadlineMs:number=0;
  @State private smsDevicesPending:boolean=false;
  @State private smsPhoneFocused:boolean=false;
  @State private smsCodeFocused:boolean=false;
  @State private nowMs:number=Date.now();
  @StorageLink('uuSafeTop') private safeTop:number=12;
  @StorageLink('uuSafeBottom') private safeBottom:number=12;
  private leaving:boolean=false;
  private restored:boolean=false;
  private loginChecked:boolean=false;
  private loginChecking:boolean=false;
  private loginTarget:number=-1;
  private loginPending:boolean=false;
  private directed:AuthClient|undefined=undefined;
  private scroller:Scroller=new Scroller();
  private visible:boolean=false;
  private timer:number=-1;
  private stopObserving:()=>void=()=>{};
  aboutToAppear():void {
    this.visible=true;this.restored=false;this.loginChecked=false;this.loginChecking=false;windowPolicy.applyRemote(false);
    this.loginTarget=takeLoginSlot();
    this.loginPending=this.loginTarget>=0;
    // A directed add-account login drives the target AuthClient directly and never
    // activates it, so the account that is sharing or waiting keeps ownership.
    this.directed=this.loginTarget>=0?client.slotClient(this.loginTarget):undefined;
    if(this.directed){this.stopObserving=client.observeLogin(this.directed,(v:AuthView)=>{this.handleView(v);});}
    else{this.stopObserving=client.observe((v:AuthView)=>{this.handleView(v);});}
    this.boot();this.timer=setInterval(()=>{this.seconds=Math.max(0,Math.ceil((this.view.qrExpiresAtMs-Date.now())/1000));this.nowMs=Date.now();},1000);
  }
  private handleView(v:AuthView):void{
    this.view=v;this.syncSmsTimers(v);this.smsDevicesPending=this.loginClient().smsLoginNeedsDevices();
    if(v.authMode!=='sms'){this.smsCode='';}
    if(v.loggedIn&&this.visible&&!this.smsDevicesPending){if(this.loginPending){this.finishLogin();}else if(this.restored){this.toDevices();}}
  }
  private loginClient():AuthClient{return this.directed?this.directed:client.slotClient(client.activeSlot());}
  private async boot():Promise<void>{
    if(this.directed){
      await this.directed.boot();
      if(!this.visible||this.leaving){return;}
      this.restored=true;
      await this.directed.resume();
      this.smsDevicesPending=this.directed.smsLoginNeedsDevices();
      if(this.directed.view.loggedIn&&!this.smsDevicesPending){if(this.loginPending){this.finishLogin();}else{this.toDevices();}}
      return;
    }
    await accounts.bootAll();if(!this.visible||this.leaving){return;}this.restored=true;accounts.activateDefault();await client.boot();await client.resume();this.smsDevicesPending=client.smsLoginNeedsDevices();if(client.view.loggedIn&&!this.smsDevicesPending){if(this.loginPending){this.finishLogin();}else{this.toDevices();}}}
  // ArkTS strings cannot be zeroized; the UI only drops its references as early as it can.
  private clearSmsInputs():void {this.smsPhone='';this.smsCode='';}
  aboutToDisappear():void {this.visible=false;this.loginPending=false;this.stopObserving();if(this.timer>=0){clearInterval(this.timer);this.timer=-1;}this.clearSmsInputs();}
  onPageShow():void{
    this.visible=true;windowPolicy.applyRemote(false);
    if(this.directed){
      if(this.restored){this.directed.resume();this.smsDevicesPending=this.directed.smsLoginNeedsDevices();if(this.directed.view.loggedIn&&!this.smsDevicesPending){if(this.loginPending){this.finishLogin();}else{this.toDevices();}}}
      return;
    }
    this.smsDevicesPending=client.smsLoginNeedsDevices();if(this.restored&&client.view.loggedIn&&!this.smsDevicesPending){if(this.loginPending){this.finishLogin();}else{this.toDevices();}}
  }
  private async finishLogin():Promise<void>{
    if(!this.loginPending){return;}
    const signedIn=this.directed?this.directed.view.loggedIn:client.view.loggedIn;
    if(this.leaving||!this.restored||this.loginChecked||this.loginChecking||!this.visible||!signedIn||this.loginClient().smsLoginNeedsDevices()){return;}
    this.loginChecking=true;
    try {
      const slot=this.directed?this.loginTarget:client.activeSlot();
      const result=await accounts.completeLogin(slot);
      if(!this.visible||this.leaving){return;}
      if(result==='duplicate'){
        await accounts.logout(slot);
        if(!this.directed){const remaining=accounts.loggedSlots();if(remaining.length>0){client.activate(remaining[0]);}}
        this.loginPending=false;
        this.loginChecked=true;this.toDevices();
        return;
      }
      // Directed add-account success keeps the original account active; the newly
      // logged-in slot is available in My without taking over the current share.
      this.loginPending=false;
      this.loginChecked=true;
      this.toDevices();
    } finally {
      this.loginChecking=false;
    }
  }
  onPageHide():void{this.visible=false;this.clearSmsInputs();}
  private toDevices():void {
    if(!this.visible||this.leaving){return;}
    if(this.loginTarget>=0){this.leaving=true;this.getUIContext().getRouter().back();return;}
    if(!client.view.loggedIn){return;}
    this.leaving=true;
    this.getUIContext().getRouter().replaceUrl({url:'pages/Devices'}).catch(()=>{this.leaving=false;this.loginChecked=false;});
  }
  onBackPress():boolean {
    if(this.loginTarget<0){return false;}
    this.cancelAddition();
    return true;
  }
  private async cancelAddition():Promise<void> {
    if(this.leaving||this.loginTarget<0){return;}
    this.leaving=true;
    this.loginPending=false;
    this.clearSmsInputs();
    const target=this.loginClient();
    if(this.restored&&target.view.state!=='storage_error'){
      const pendingConfirmation=target.smsLoginNeedsDevices();
      if(!target.view.loggedIn||pendingConfirmation){
        await target.cancel();
        if(target.view.loggedIn){await accounts.logout(target.slot);}
      }
    }
    // The original active account was never changed, so it remains current.
    if(this.visible){this.getUIContext().getRouter().back();}
  }
  private refreshQr():void{if(this.view.canResume){showUiThemeDialog(this.getUIContext(),{title:'刷新登录二维码？',message:'会替换当前未过期二维码，请勿在官方UU中继续确认旧二维码。',buttons:[{tone:'cancel',value:'保留当前',action:()=>{}},{tone:'primary',value:'刷新',action:()=>this.newQr()}]});}else{this.newQr();}}
  private async newQr():Promise<void>{this.loginPending=true;const target=this.loginClient();await target.cancel();await target.start('begin');}
  // Deadlines come from the auth snapshot; the local tick only renders the countdown.
  private syncSmsTimers(v:AuthView):void {
    const now:number=Date.now();
    this.smsCooldownUntilMs=smsDeadline(now,v.smsRetryAfterSec||0);
    this.smsCodeDeadlineMs=smsDeadline(now,v.smsCodeExpiresInSec||0);
  }
  private smsMode():boolean {return this.view.authMode==='sms'&&this.view.smsSupported;}
  private cooldownSec():number {return smsCooldownSec(this.smsCooldownUntilMs,this.nowMs);}
  private codeLeftSec():number {return smsCooldownSec(this.smsCodeDeadlineMs,this.nowMs);}
  private smsBusyNow():boolean {return smsBusy(this.view.smsState);}
  private async sendSmsCode():Promise<void> {const target:string=this.smsPhone;this.smsCode='';await this.loginClient().smsSend(target);if(this.view.smsMaskedPhone.length>0){setTimeout(()=>{this.getUIContext().getFocusController().requestFocus('smsCode');},60);}}
  private async submitSmsCode():Promise<void> {
    this.loginPending=true;
    const code:string=this.smsCode;
    const confirmed:boolean=await this.loginClient().smsSubmit(code);
    this.smsCode='';
    this.smsDevicesPending=this.loginClient().smsLoginNeedsDevices();
    if(confirmed){this.finishLogin();}
  }
  private async switchToQr():Promise<void> {this.clearSmsInputs();await this.loginClient().smsCancel();await this.newQr();}
  private async retrySmsDevices():Promise<void> {this.loginPending=true;const loaded:boolean=await this.loginClient().smsRetryDevices();this.smsDevicesPending=this.loginClient().smsLoginNeedsDevices();if(loaded){this.finishLogin();}}
  private primaryLabel():string {
    if(this.view.state==='storage_error'){return '重试恢复登录';}
    if(this.view.pending){return this.view.qr.length>0||this.view.state==='scanned'?'正在检查授权…':'正在获取二维码…';}
    if(this.view.state==='scanned'){return '检查确认结果';}
    if(this.view.canResume){return this.view.suspended?'继续登录':'检查授权结果';}
    return this.view.qr.length>0?'重新获取二维码':'获取登录二维码';
  }
  private primaryAction():void {if(this.view.state==='storage_error'||this.view.canResume){this.loginPending=true;this.loginClient().resume();}else{this.refreshQr();}}
  private confirmResetLogin():void {
    showUiThemeDialog(this.getUIContext(),{title:'清除旧登录',message:'本机保存的登录凭据或设备身份已无法恢复。清除后需要重新扫码或短信登录，云端账号数据不受影响。',buttons:[{tone:'cancel',value:'取消',action:()=>{}},{tone:'danger',value:'清除并重新登录',action:()=>{this.resetLogin();}}]});
  }
  private async resetLogin():Promise<void>{this.loginPending=false;await accounts.resetLocalLogin(this.loginClient().slot);}
  build(){
    Scroll(this.scroller){Column({space:18}){
      Row({space:12}){Text('UH').fontColor(UiColor.onPrimary).fontWeight(FontWeight.Bold).fontSize(UiFont.section).width(46).height(46).textAlign(TextAlign.Center).backgroundColor(UiColor.primary).borderRadius(UiSpace.buttonRadius);Column({space:3}){Text('UUHarmony').fontSize(UiFont.section).fontWeight(FontWeight.Bold).fontColor(UiColor.text).width('100%');Text('UU远控 · 非官方客户端').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')}.layoutWeight(1)}.width('100%').margin({bottom:12})
      if(this.loginTarget>=0){
        Button('取消添加，返回我的').id('cancelAddAccount').height(44).fontColor(UiColor.primary)
          .backgroundColor(Color.Transparent).onClick(()=>{this.cancelAddition();})
      }
      Text(this.loginTarget>=0?'登录另一个账号':'登录账号').fontSize(UiFont.title).fontWeight(FontWeight.Bold).fontColor(UiColor.text).width('100%')
      Column({space:14}){
        // A completed SMS login is only shown as done once this account's own device
        // list has been fetched afterwards; a token alone is not success.
        if(this.smsDevicesPending){
        Column({space:12}){
          Text('正在确认自有设备').fontSize(UiFont.heading).fontWeight(FontWeight.Medium).fontColor(UiColor.text).width('100%')
          Text('账号已登录，但还没取到本账号最新的设备列表，本次登录尚未完成。').fontSize(UiFont.caption).fontColor(UiColor.secondary).lineHeight(19).width('100%')
          Text(this.view.message).id('smsDeviceStatus').fontSize(UiFont.body).fontColor(UiColor.text).textAlign(TextAlign.Center).lineHeight(24).width('100%')
          UiActionButton({label:'重试加载设备列表',available:!this.view.pending,onAction:()=>{this.retrySmsDevices();}}).id('smsRetryDevices')
          UiSecondaryButton({label:'退出登录并改回扫码',danger:true,available:!this.view.pending,onAction:()=>{accounts.logout(this.loginClient().slot);}}).id('smsPendingLogout')
        }.padding(UiSpace.card).width('100%').backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)
        }else if(this.smsMode()){
        Column({space:12}){
          Row({space:8}){
            Text('短信验证码登录').fontSize(UiFont.heading).fontWeight(FontWeight.Medium).fontColor(UiColor.text).layoutWeight(1)
            Button({type:ButtonType.Normal}){Text('改用扫码登录').fontSize(UiFont.caption).fontColor(UiColor.primary)}
              .id('smsSwitchToQr').backgroundColor(Color.Transparent).height('auto').constraintSize({minHeight:44}).padding({left:8,right:8,top:10,bottom:10})
              .onClick(()=>{this.switchToQr();})
          }.width('100%')
          Text('非官方客户端，登录由 UU 账号服务完成。手机号与验证码仅用于本次登录，不保存、不写日志、不拼接到链接；应用不会读取短信或通讯录。').fontSize(UiFont.caption).fontColor(UiColor.secondary).lineHeight(19).width('100%')
          Row({space:8}){
            Text('+86').fontSize(UiFont.body).fontColor(UiColor.secondary).width(34)
            TextInput({placeholder:'11 位手机号',text:this.smsPhone}).id('smsPhone').type(InputType.PhoneNumber).maxLength(11)
              .layoutWeight(1).height(48).backgroundColor(UiColor.neutralSoft).borderRadius(UiSpace.controlRadius).enabled(!this.smsBusyNow())
              .borderWidth(1).borderColor(this.smsPhoneFocused?UiColor.primary:UiColor.neutralSoft)
              .onFocus(()=>{this.smsPhoneFocused=true;}).onBlur(()=>{this.smsPhoneFocused=false;})
              .onChange((value:string)=>{this.smsPhone=smsPhoneDigits(value);})
          }.width('100%')
          if(this.smsPhone.length>0&&!smsPhoneValid(this.smsPhone)){
            Text('请输入 11 位手机号').fontSize(UiFont.caption).fontColor(UiColor.warning).width('100%')
          }else if(this.cooldownSec()>0&&this.view.smsMaskedPhone.length===0){
            Text('重发冷却剩余 '+this.cooldownSec()+' 秒，结束后可再次获取').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
          }
          Row({space:8}){
            TextInput({placeholder:'短信验证码',text:this.smsCode}).id('smsCode').type(InputType.Number).maxLength(8)
              .layoutWeight(1).height(48).backgroundColor(UiColor.neutralSoft).borderRadius(UiSpace.controlRadius).enabled(this.view.smsMaskedPhone.length>0&&!this.smsBusyNow())
              .borderWidth(1).borderColor(this.smsCodeFocused?UiColor.primary:UiColor.neutralSoft)
              .onFocus(()=>{this.smsCodeFocused=true;this.scroller.scrollEdge(Edge.Bottom);}).onBlur(()=>{this.smsCodeFocused=false;})
              .onChange((value:string)=>{this.smsCode=smsCodeDigits(value);})
            Button({type:ButtonType.Normal}){Text(smsSendShortLabel(this.cooldownSec())).fontSize(UiFont.bodySm).fontWeight(FontWeight.Medium).fontColor(smsSendEnabled(this.view.smsState,this.smsPhone,this.cooldownSec())?UiColor.primary:UiColor.secondary)}
              .id('smsSendCode').height(48).constraintSize({minWidth:88}).padding({left:10,right:10}).backgroundColor(UiColor.neutralSoft).borderRadius(UiSpace.controlRadius)
              .enabled(smsSendEnabled(this.view.smsState,this.smsPhone,this.cooldownSec())).accessibilityText(smsSendLabel(this.cooldownSec()))
              .onClick(()=>{this.sendSmsCode();})
          }.width('100%')
          if(this.view.smsMaskedPhone.length>0){
            Row({space:6}){
              Circle().width(6).height(6).fill(UiColor.success)
              Text('验证码已发送至 '+this.view.smsMaskedPhone).fontSize(UiFont.caption).fontColor(UiColor.secondary)
            }.padding({left:10,right:10,top:5,bottom:5}).backgroundColor(UiColor.neutralSoft).borderRadius(UiSpace.chipRadius)
            if(smsCodeEntryVisible(this.codeLeftSec())){
              Text('验证码最多还可提交 '+this.codeLeftSec()+' 秒').fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
            }else if(this.view.smsState!=='expired'){
              Text('验证码已过期，请重新获取').fontSize(UiFont.caption).fontColor(UiColor.warning).width('100%')
            }
            UiActionButton({label:this.view.smsState==='verifying'?'正在登录…':'登录',available:smsSubmitEnabled(this.view.smsState,this.smsCode,this.codeLeftSec()),onAction:()=>{this.submitSmsCode();}}).id('smsSubmitCode')
          }
          Text(this.view.smsMessage).id('smsStatus').fontSize(UiFont.body)
            .fontColor(smsStatusTone(this.view.smsState)==='error'?UiColor.error:smsStatusTone(this.view.smsState)==='warning'?UiColor.warning:UiColor.text)
            .backgroundColor(smsStatusTone(this.view.smsState)==='error'?UiColor.errorSoft:smsStatusTone(this.view.smsState)==='warning'?UiColor.warningSoft:Color.Transparent)
            .padding(smsStatusTone(this.view.smsState)==='info'||smsStatusTone(this.view.smsState)==='pending'?0:14).borderRadius(UiSpace.buttonRadius)
            .textAlign(TextAlign.Center).lineHeight(24).width('100%')
        }.padding(UiSpace.card).width('100%').constraintSize({minHeight:310}).justifyContent(FlexAlign.Center).backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)
        }else{
        Column({space:10}) {
        if(this.view.qr.length>0){
          Column({space:10}){QRCode(this.view.qr).id('authQrCode').width('100%').aspectRatio(1).constraintSize({maxWidth:236,maxHeight:236}).color('#152039').backgroundColor('#FFFFFF');Text(this.view.state==='scanned'?'已扫码，请在官方UU确认':'请使用官方UU远程扫描').fontSize(UiFont.bodySm).fontColor('#334155')}.padding(14).width('100%').constraintSize({maxWidth:264}).backgroundColor('#FFFFFF').borderRadius(UiSpace.radius)
          if(this.view.canResume){Text('本次登录任务最多保留 '+this.seconds+' 秒').fontSize(UiFont.caption).fontColor(UiColor.secondary)}
        }else{Column({space:10}){if(this.view.pending){LoadingProgress().width(32).height(32).color(UiColor.primary)}
        Text(this.view.state==='storage_error'?'登录恢复':this.view.pending?'正在获取二维码':this.view.state.includes('error')||this.view.state.includes('failed')?'暂时无法获取二维码':'扫码授权').fontSize(UiFont.heading).fontWeight(FontWeight.Medium).fontColor(UiColor.text);Text(this.view.pending?'请稍候':this.view.state==='storage_error'?'可重试恢复；无法恢复时请清除旧登录后重新登录':this.view.state.includes('error')||this.view.state.includes('failed')?'点击下方按钮重试':'点击下方按钮获取有效二维码').fontSize(UiFont.caption).fontColor(UiColor.secondary)}.width('100%').height(264).justifyContent(FlexAlign.Center).backgroundColor(UiColor.neutralSoft).borderRadius(UiSpace.radius)}
        }.width('100%').constraintSize({minHeight:310}).justifyContent(FlexAlign.Center)
        Text(this.view.message).id('authStatus').fontSize(UiFont.body).fontColor(UiColor.text).textAlign(TextAlign.Center).lineHeight(24).constraintSize({minHeight:48})
        UiActionButton({label:this.primaryLabel(),available:!this.view.pending,onAction:()=>this.primaryAction()}).id('loginButton')
        if(this.view.state==='storage_error'){UiSecondaryButton({label:'清除旧登录并重新登录',danger:true,available:!this.view.pending,onAction:()=>this.confirmResetLogin()}).id('loginReset')}
        if(this.view.canResume){UiSecondaryButton({label:'更换二维码',available:!this.view.pending,onAction:()=>this.refreshQr()}).id('refreshLoginQr')}
        // Default remains QR scanning; the alternative appears only when available.
        if(smsEntryVisible(this.view.smsSupported,this.view.loggedIn)){UiSecondaryButton({label:'使用短信验证码登录',available:!this.view.pending,onAction:()=>{this.loginClient().smsBegin();}}).id('smsEntry')}
        }
      }.padding(UiSpace.card).width('100%').backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)
      if(this.phone&&!this.smsMode()){Column({space:10}){
        UiSecondaryButton({label:this.helpOpen?'收起同机登录帮助':'同一部手机如何登录？',onAction:()=>{this.helpOpen=!this.helpOpen;}}).id('loginHelp')
        if(this.helpOpen){
        Text('1  将当前二维码截屏，通过USB显示到自己的电脑屏幕。\n2  切到本机官方UU远程，用扫一扫扫描电脑上的二维码并确认。\n3  回到本应用，继续查询授权结果。').fontSize(UiFont.caption).fontColor(UiColor.text).lineHeight(23).width('100%')
        Text('请仅在自己的设备短暂展示，完成后删除截图。也可使用另一部已登录官方UU的设备直接扫码。').fontSize(UiFont.caption).fontColor(UiColor.secondary).lineHeight(20).width('100%')
        }
      }.padding(16).width('100%').backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)}
      if(this.view.canResume){Button('取消当前授权').type(ButtonType.Normal).backgroundColor(Color.Transparent).fontColor(UiColor.secondary).height('auto').constraintSize({minHeight:48}).onClick(()=>{this.loginClient().cancel();})}
      Text(this.smsMode()?'非官方客户端，请勿向他人分享验证码。':'登录信息由系统安全保存。请勿向他人分享登录二维码或授权链接。').fontSize(UiFont.caption).fontColor(UiColor.secondary).lineHeight(19).width('100%')
    }.padding({left:24,right:24,top:this.safeTop+20,bottom:this.safeBottom+20}).width('100%').constraintSize({maxWidth:560})}.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off).backgroundColor(UiColor.background)
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM],[LayoutSafeAreaEdge.TOP,LayoutSafeAreaEdge.BOTTOM])
      .expandSafeArea([SafeAreaType.SYSTEM],[SafeAreaEdge.TOP,SafeAreaEdge.BOTTOM])
  }
}
