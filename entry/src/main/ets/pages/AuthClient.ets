import { PrivacyData, saverImage } from './PrivacyPresets';
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { invoke } from 'libs3c.so';

import { DeviceRow } from './DeviceListModel';
import { LocalDeviceProfile } from './LocalDeviceProfile';
import { validatedLocalName } from './LocalNameModel';
import { ClientVersionOverride, emptyClientVersionOverride, loadClientVersionOverride } from './ClientVersionOverride';
import { diag } from './ConnectionDiagnostics';
interface SaverReply { code:number; data?:PrivacyData; }
export interface AuthView { registeredIdentity?:boolean; manualNameStatus?:string; deviceRemovalStatus?:string; nameSyncStatus?:string; deviceMigration?:string; migrationDiagnostic?:string; migrationValidation?:string; migrationReadback?:number; migrationHttp?:number; migrationApi?:number; wallpaperAccountKey?:string; accountIdentity?:string; state: string; clientVersionStatus?:string; message: string; loggedIn: boolean; accountLabel: string; qr: string; devices: DeviceRow[]; devicesUpdatedAtMs: number; devicesRefreshFailed: boolean; devicesIncomplete: number; refreshes: number; httpStatus: number; apiCode: number; pending: boolean; suspended: boolean; canResume: boolean; qrExpiresAtMs: number; qrPersistence: string; qrExportAllowed: boolean; smsSupported: boolean; authMode: string; smsState: string; smsMessage: string; smsRetryAfterSec: number; smsCodeExpiresInSec: number; smsMaskedPhone: string; sameDeviceDeepLinkSupported: boolean; }
interface WireRequest { id: number; kind: string; url: string; method: string; headers: Record<string, string>; body: string; timeoutMs: number; }
interface Envelope { view: AuthView; request: WireRequest | null; qrExport?: string; }
interface Command { op: string; owner?:string; id?: number; httpStatus?: number; body?: string; timeout?: boolean; confirmed?: boolean; name?:string; deviceKey?:string; participantToken?:string; deviceProfile?:LocalDeviceProfile; phone?:string; code?:string; clientVersion?:string; clientVersionCode?:string; }
export function emptyView(): AuthView { return { state: 'starting', message: '初始化系统安全存储…', loggedIn: false, accountLabel: '', accountIdentity: '', qr: '', devices: [], devicesUpdatedAtMs: 0, devicesRefreshFailed: false, devicesIncomplete: 0, refreshes: 0, httpStatus: 0, apiCode: 0, pending: false, suspended: false, canResume: false, qrExpiresAtMs: 0, qrPersistence: 'none', qrExportAllowed: false, smsSupported: false, authMode: 'qr', smsState: 'off', smsMessage: '', smsRetryAfterSec: 0, smsCodeExpiresInSec: 0, smsMaskedPhone: '', sameDeviceDeepLinkSupported: false }; }

export class AuthClient {
  slot:number=0;
  private slotChanged:(slot:number)=>void=()=>{};
  constructor(slot:number=0,slotChanged?:(slot:number)=>void){
    this.slot=slot;
    if(slotChanged){this.slotChanged=slotChanged;}
  }
  private profile:LocalDeviceProfile|undefined=undefined;
  private profileProvider:(()=>LocalDeviceProfile)|undefined=undefined;
  setDeviceProfileProvider(provider:()=>LocalDeviceProfile):void{this.profileProvider=provider;this.setDeviceProfile(provider());}
  private profileForRefresh():LocalDeviceProfile|undefined{try{if(this.profileProvider){this.setDeviceProfile(this.profileProvider());}}catch(_){}return this.profile;}
  setDeviceProfile(profile:LocalDeviceProfile):void{
    this.profile=profile;
    hilog.info(0x0303,'UUS3C','local_device_profile lengths name=%{public}d os=%{public}d cpu=%{public}d model=%{public}d screen=%{public}d',profile.name.length,profile.os.length,profile.cpu.length,profile.model.length,profile.screen.length);
  }
  private epoch: number = 0;
  private active: http.HttpRequest | undefined = undefined;
  private timer: number = -1;
  private wake: (() => void) | undefined = undefined;
  private observer: ((v: AuthView) => void) | undefined = undefined;
  private monitors: Map<number,(v:AuthView)=>void> = new Map();
  private nextMonitor:number=0;
  private beforeLoad:(()=>Promise<void>)|undefined=undefined;
  private registrationStore:preferences.Preferences|undefined=undefined;
  private versionContext:common.Context|undefined=undefined;
  private expectRegisteredIdentity:boolean=false;
  private registrationSaved:boolean=false;
  private markerKey():string{return this.slot===0?'registered':'registered.'+this.slot.toString();}
  setRegistrationStore(context:common.UIAbilityContext):void {
    if(this.registrationStore){return;}
    this.versionContext=context;
    try {
      const store=preferences.getPreferencesSync(context,{name:'uu.auth.continuity'});
      this.expectRegisteredIdentity=store.getSync(this.markerKey(),false)===true;
      this.registrationSaved=this.expectRegisteredIdentity;
      this.registrationStore=store;
    } catch (_) {
      hilog.warn(0x0303,'UUS3C','registration_marker_read_failed');
    }
  }
  setBeforeLoad(fn:()=>Promise<void>):void { if(!this.ready&&!this.booting){this.beforeLoad=fn;} }
  monitor(fn:(v:AuthView)=>void):()=>void { const id=++this.nextMonitor;this.monitors.set(id,fn);fn(this.view);return ()=>{this.monitors.delete(id);}; }
  private notifyMonitors(v:AuthView):void {this.monitors.forEach((fn:(v:AuthView)=>void)=>{fn(v);});}
  private ready: boolean = false;
  private foreground: boolean = true;
  private serial: Promise<void> = Promise.resolve();
  private booting: Promise<void> | undefined = undefined;
  private expiryTimer: number = -1;
  view: AuthView = emptyView();
  busy: boolean = false;
  private operation:Promise<void>|undefined=undefined;
  private operationEpoch:number=-1;
  private smsLoginRefreshes:number=-1;
  private smsSubmitting:boolean=false;
  observe(fn: ((v: AuthView) => void) | undefined): () => void {
    this.observer = fn;
    if (fn) { fn(this.view); }
    return () => { if (this.observer === fn) { this.observer = undefined; } };
  }
  private labelTask:http.HttpRequest|undefined=undefined;
  private labelOwner:string='';
  private retryLabelAt:number=0;
  private labelInFlight:boolean=false;
  private stopLabelLookup():void{
    const task=this.labelTask;
    this.labelTask=undefined;
    if(task){try{task.destroy();}catch(_){}}
  }
  // Fill missing masked phone numbers per account.
  // It runs independently of device refresh and can never expire a session.
  private async refreshAccountLabel(v:AuthView):Promise<void>{
    const owner=v.loggedIn?(v.wallpaperAccountKey||''):'';
    if(owner!==this.labelOwner){
      this.stopLabelLookup();this.labelOwner=owner;this.retryLabelAt=0;
    }
    if(!owner||!this.foreground||v.pending||v.suspended||
       (v.accountLabel.length>0&&v.accountLabel!=='UU账号已登录')||this.labelInFlight||this.labelTask||Date.now()<this.retryLabelAt){return;}
    this.labelInFlight=true;
    this.retryLabelAt=Date.now()+30000;
    let task:http.HttpRequest|undefined=undefined;
    let request:WireRequest|null=null;
    try{
      const envelope=await this.command({op:'account_label_request',owner:owner});
      request=envelope.request;
      if(!request||request.kind!=='account_label'||owner!==this.labelOwner||!this.foreground){return;}
      task=http.createHttp();this.labelTask=task;
      const response=await task.request(request.url,{method:http.RequestMethod.GET,header:request.headers,
        expectDataType:http.HttpDataType.STRING,connectTimeout:6000,readTimeout:6000,usingCache:false});
      if(this.labelTask!==task||owner!==this.labelOwner||!this.foreground||response.responseCode!==200||
         typeof response.result!=='string'||response.result.length>65536){return;}
      const updated=await this.command({op:'account_label_response',owner:owner,httpStatus:200,body:response.result});
      if(this.labelTask===task&&owner===this.labelOwner&&updated.view.wallpaperAccountKey===owner&&
         updated.view.accountLabel!==this.view.accountLabel){
        this.view.accountLabel=updated.view.accountLabel;
        this.show(this.view);
      }
    }catch(_){
      // Device refresh and authentication must keep working without a profile.
    }finally{
      this.labelInFlight=false;
      if(request){request.headers={};}
      if(task&&this.labelTask===task){this.stopLabelLookup();}
    }
  }
  private show(v: AuthView): void {
    this.view = v;
    this.armExpiry(v);
    this.refreshAccountLabel(v);
    this.notifyMonitors(v);
    if (this.observer) { this.observer(v); }
    const safeNameStatus:string[]=['waiting_list','attempted','not_pc','missing_identity','name_unavailable','own_row_not_unique','invalid_alias','cloud_name_conflict','cloud_name_missing','reported_name_missing','local_name_missing','owner_mismatch','already_current','cloud_name_changed','sending','accepted','failed','network_error','cloud_row_conflict'];
    if(v.nameSyncStatus&&safeNameStatus.includes(v.nameSyncStatus)){hilog.info(0x0303,'UUS3C','name_sync=%{public}s',v.nameSyncStatus);}
    if(v.migrationDiagnostic&&v.migrationDiagnostic!=='pending'){hilog.info(0x0303,'UUS3C','migration outcome=%{public}s http=%{public}d api=%{public}d',v.migrationDiagnostic,v.migrationHttp||0,v.migrationApi??-1);if(v.migrationValidation){hilog.info(0x0303,'UUS3C','migration validation=%{public}s',v.migrationValidation);}}
    if(v.deviceMigration==='success'||v.deviceMigration==='readback_unconfirmed'||v.deviceMigration==='alias_changed'){const own=v.devices.filter((d:DeviceRow)=>d.current);const raw=own.length===1?own[0].fields['platform']:undefined;hilog.info(0x0303,'UUS3C','migration status=%{public}s native_platform=%{public}d projected_platform=%{public}d',v.deviceMigration,v.migrationReadback??-1,typeof raw==='number'?raw:-1);}
    hilog.info(0x0303, 'UUS3C', 'state=%{public}s logged=%{public}d http=%{public}d api=%{public}d devices=%{public}d refreshes=%{public}d slot=%{public}d', v.state, v.loggedIn ? 1 : 0, v.httpStatus, v.apiCode, v.devices.length, v.refreshes, this.slot);
    if(v.state==='error'){hilog.error(0x0303,'UUS3C','state_error message=%{public}s slot=%{public}d',v.message||'',this.slot);}
    this.slotChanged(this.slot);
  }
  // Async NAPI workers can run on different threads: serialize auth commands before enqueue.
  async hostSaverImage(owner:string):Promise<string> {
    const request=(await this.command({op:'host_saver_detail',owner:owner})).request;
    if(!request){return '';}
    const task=http.createHttp();
    try {
      const reply=await task.request(request.url,{method:http.RequestMethod.GET,header:request.headers,
        connectTimeout:4000,readTimeout:5000,expectDataType:http.HttpDataType.STRING,usingCache:false});
      if(reply.responseCode!==200||typeof reply.result!=='string'||reply.result.length>1048576){return '';}
      const result=JSON.parse(reply.result) as SaverReply;
      return result.code===0 && result.data ? saverImage(result.data) : '';
    } finally {task.destroy();request.headers={};}
  }

  private command(c: Command): Promise<Envelope> {
    const result = this.serial.then(async ():Promise<Envelope> => {
      const envelope=JSON.parse(await invoke(JSON.stringify(c),this.expectRegisteredIdentity,this.slot)) as Envelope;
      if(envelope.view.registeredIdentity){
        this.expectRegisteredIdentity=true;
        const store=this.registrationStore;
        if(store&&!this.registrationSaved){
          try {store.putSync(this.markerKey(),true);await store.flush();this.registrationSaved=true;}
          catch (_) {hilog.warn(0x0303,'UUS3C','registration_marker_write_failed');}
        }
      }
      return envelope;
    });
    this.serial = result.then((): void => {}, (): void => {});
    return result;
  }
  async boot(): Promise<void> {
    if (this.ready) { return; }
    if (!this.booting) { this.booting = this.load(); }
    try { await this.booting; } finally { this.booting = undefined; }
  }
  private async load(): Promise<void> {
    const run = this.epoch;
    try {
      if(this.beforeLoad){await this.beforeLoad();}
      const override:ClientVersionOverride=this.versionContext?loadClientVersionOverride(this.versionContext):emptyClientVersionOverride();
      let e = await this.command({ op: 'boot',deviceProfile:this.profile,clientVersion:override.version,clientVersionCode:override.build }); this.ready = true;
      if(e.view.clientVersionStatus==='invalid_version'||e.view.clientVersionStatus==='invalid_build'){diag.addVersionOverride(e.view.clientVersionStatus);hilog.warn(0x0303,'UUS3C','client_version_override=%{public}s',e.view.clientVersionStatus);}
      if (!this.foreground) { e = await this.command({ op: 'suspend' }); }
      if (run === this.epoch) { this.show(e.view); }
    } catch (_) { this.storageError(); }
  }
  private armExpiry(v: AuthView): void {
    if (this.expiryTimer >= 0) { clearTimeout(this.expiryTimer); this.expiryTimer = -1; }
    if (!this.foreground || !v.canResume || v.qrExpiresAtMs <= 0) { return; }
    this.expiryTimer = setTimeout(() => { this.expiryTimer = -1; this.expire(); }, Math.max(1, v.qrExpiresAtMs - Date.now()));
  }
  private async expire(): Promise<void> {
    const run = ++this.epoch; this.release(); this.busy = false;
    try { const e = await this.command({ op: 'auth_status' }); if (run === this.epoch) { this.show(e.view); } }
    catch (_) { if (run === this.epoch) { this.storageError(); } }
  }
  private storageError(): void {
    this.ready = false; this.epoch++; this.release(); this.busy = false;
    let v = emptyView(); v.state = 'storage_error'; v.message = '暂时无法恢复原有登录或设备身份。请确认设备已解锁，再重试恢复。'; this.show(v);
  }
  // Explicit user recovery when the credential store can no longer restore the
  // registered identity (for example after a signing identity change or cleared data).
  async resetLocalLogin():Promise<void>{
    const run=++this.epoch;
    this.release();this.busy=false;this.ready=false;this.booting=undefined;this.operation=undefined;this.operationEpoch=-1;
    this.smsLoginRefreshes=-1;this.expectRegisteredIdentity=false;this.registrationSaved=false;
    try{
      const suffix=this.slot===0?'':'.a'+this.slot.toString();
      for(const alias of ['uus3c.identity.v1'+suffix,'uus3c.account.v1'+suffix,'uus5.pending_qr.v1'+suffix]){
        try{const query:asset.AssetMap=new Map();query.set(asset.Tag.ALIAS,new util.TextEncoder().encodeInto(alias));await asset.remove(query);}catch(_){}
      }
      const store=this.registrationStore;
      if(store){try{store.deleteSync(this.markerKey());await store.flush();}catch(_){}}
      try{await invoke(JSON.stringify({op:'logout'}),false,this.slot);}catch(_){}
      if(run!==this.epoch||!this.foreground){return;}
      this.view=emptyView();this.show(this.view);
      await this.boot();
      if(run!==this.epoch||!this.ready||!this.foreground){return;}
      await this.drive('begin');
    }catch(_){if(run===this.epoch){this.storageError();}}
  }
  private release(): void {
    if (this.active) { this.active.destroy(); this.active = undefined; }
    if (this.timer >= 0) { clearTimeout(this.timer); this.timer = -1; }
    if (this.expiryTimer >= 0) { clearTimeout(this.expiryTimer); this.expiryTimer = -1; }
    if (this.wake) { const fn = this.wake; this.wake = undefined; fn(); }
  }
  private async delay(ms: number): Promise<void> {
    await new Promise<void>((resolve: () => void) => { this.wake = resolve; this.timer = setTimeout(() => { this.timer = -1; this.wake = undefined; resolve(); }, ms); });
  }
  async cancel(): Promise<void> {
    const run = ++this.epoch; this.release(); this.busy = false;
    this.view.qr = ''; this.view.canResume = false; this.view.qrExportAllowed = false;
    try { const e = await this.command({ op: 'cancel' }); if (run === this.epoch) { this.show(e.view); } }
    catch (_) { if (run === this.epoch) { this.storageError(); } }
  }
  setForegroundFlag(value:boolean):void{this.foreground=value;}
  suspend(): void {
    this.foreground = false;this.stopLabelLookup();this.retryLabelAt=0;
    const run = ++this.epoch; this.release(); this.busy = false;
    this.view.qr = ''; this.view.suspended = true; this.view.qrExportAllowed = false;
    if (this.observer) { this.observer(this.view); }
    if(this.ready){this.pauseCore(run);}
  }
  private async pauseCore(run: number): Promise<void> {
    try { const e = await this.command({ op: 'suspend' }); if (run === this.epoch) { this.show(e.view); } }
    catch (_) { if (run === this.epoch) { this.storageError(); } }
  }
  async resume(): Promise<void> {
    this.foreground = true;
    const observed = this.epoch;
    await this.boot();
    if (observed !== this.epoch || !this.ready || !this.foreground || this.busy) { return; }
    await this.drive('resume');
  }
  async logout(): Promise<void> {
    this.stopLabelLookup();
    const run = ++this.epoch; this.release(); this.busy = false; this.smsLoginRefreshes = -1;
    this.view.qr = ''; this.view.canResume = false; this.view.qrExportAllowed = false;
    try { const e = await this.command({ op: 'logout' }); if (run === this.epoch) { this.show(e.view); } }
    catch (_) { if (run === this.epoch) { this.storageError(); } }
  }
  // Explicit UI save only. The returned QR is a temporary credential; never log/share it automatically.
  async exportQr(): Promise<string> {
    if (!this.ready || !this.foreground || !this.view.qrExportAllowed) { return ''; }
    const run = this.epoch;
    try {
      const e = await this.command({ op: 'qr_export', confirmed: true });
      if (run !== this.epoch || !this.foreground || !e.view.qrExportAllowed || !this.view.qrExportAllowed || e.view.qrExpiresAtMs !== this.view.qrExpiresAtMs || Date.now() >= e.view.qrExpiresAtMs) { return ''; }
      return e.qrExport ? e.qrExport : '';
    } catch (_) { if (run === this.epoch) { this.storageError(); } return ''; }
  }
  async start(op: string): Promise<void> {
    if (op === 'resume') { await this.resume(); return; }
    if (op !== 'begin' && op !== 'refresh') { return; }
    const observed = this.epoch;
    await this.boot();
    if (observed !== this.epoch || !this.ready || !this.foreground || this.busy) { return; }
    await this.drive(op);
  }
  // Page/return/timer/connection callers share one real refresh; none cancels another.
  async refreshDevices(force:boolean=false):Promise<boolean>{
    await this.boot();
    if(!this.ready||!this.foreground||!this.view.loggedIn){return false;}
    if(this.operation&&this.operationEpoch===this.epoch){await this.operation;return this.devicesConfirmed();}
    if(this.busy||this.view.pending){return false;}
    if(!force&&this.devicesConfirmed()){return true;}
    await this.drive('refresh');return this.devicesConfirmed();
  }
  async clearDeviceControl(deviceKey:string,participantToken:string):Promise<boolean>{
    if(!this.ready||!this.foreground||this.busy||this.view.pending||!this.view.loggedIn){return false;}
    const run=++this.epoch;this.release();this.busy=true;
    try{const e=await this.command({op:'clear_device_control',deviceKey:deviceKey,participantToken:participantToken,confirmed:true});
      if(run!==this.epoch||!e.request){return false;}this.show(e.view);const result=await this.send(e.request,run);
      if(!result||run!==this.epoch){return false;}this.show(result.view);return result.view.state==='signed_in'&&result.view.httpStatus===200&&result.view.apiCode===0;
    }catch(_){return false;}finally{if(run===this.epoch){this.release();this.busy=false;}}
  }
  async removeDevice(deviceKey:string,name:string):Promise<string>{
    const account=this.view.wallpaperAccountKey||'';
    if(!this.ready||!this.foreground||!account||!await this.refreshDevices()){return 'unavailable';}
    if(this.busy||this.view.pending||!this.view.loggedIn||account!==this.view.wallpaperAccountKey){return 'unavailable';}
    const run=++this.epoch;this.release();this.busy=true;
    try{
      let e=await this.command({op:'remove_device',deviceKey:deviceKey,name:name,confirmed:true});
      if(!e.request||e.request.kind!=='unbind_preflight'){return 'unavailable';}
      while(run===this.epoch&&this.foreground&&account===this.view.wallpaperAccountKey){
        this.show(e.view);
        if(!e.request){return e.view.deviceRemovalStatus||'unconfirmed';}
        const next=await this.send(e.request,run);
        if(!next||run!==this.epoch){return 'unconfirmed';}
        e=next;
      }
      return 'unconfirmed';
    }catch(_){return 'unconfirmed';}
    finally{if(run===this.epoch){this.release();this.busy=false;}}
  }
  async renameCurrentDevice(value:string,deviceKey:string):Promise<string>{
    const name=validatedLocalName(value);if(!name){return 'invalid';}
    if(!this.ready||!this.foreground||this.busy||this.view.pending||!this.view.loggedIn){return 'unavailable';}
    const account=this.view.wallpaperAccountKey||'';if(!account){return 'unavailable';}
    await this.drive('manual_name_refresh');
    if(!this.devicesConfirmed()||!this.view.loggedIn||account!==(this.view.wallpaperAccountKey||'')||this.view.devices.filter((row:DeviceRow)=>row.current&&row.key===deviceKey).length!==1||this.view.devices.filter((row:DeviceRow)=>row.current).length!==1||this.busy||this.view.pending){return 'unavailable';}
    const run=++this.epoch;this.release();this.busy=true;
    try{let e=await this.command({op:'manual_name',name:name,deviceKey:deviceKey});let putSent:boolean=false;let readbackSent:boolean=false;
      while(run===this.epoch&&this.foreground&&account===(this.view.wallpaperAccountKey||'')){
        this.show(e.view);if(!e.request){const own=e.view.devices.filter((row:DeviceRow)=>row.current&&row.key===deviceKey);return putSent&&readbackSent&&e.view.loggedIn&&account===(e.view.wallpaperAccountKey||'')&&e.view.state==='signed_in'&&e.view.manualNameStatus==='success'&&own.length===1&&own[0].fields['alias']===name?'success':e.view.manualNameStatus==='failed'?'failed':'unconfirmed';}
        const kind=e.request.kind;const next=await this.send(e.request,run);if(!next||run!==this.epoch){return 'unconfirmed';}if(kind==='rename_manual'){putSent=true;}if(kind==='devices'&&putSent){readbackSent=true;}e=next;
      }
      return 'unconfirmed';
    }catch(_){return 'unconfirmed';}finally{if(run===this.epoch){this.release();this.busy=false;}}
  }
  // Manual SMS-code sign-in. The phone number and the code are used once: never stored,
  // never logged and never placed in a URL (both steps are POST bodies).
  async smsBegin():Promise<void>{
    await this.boot();
    if(!this.ready||!this.foreground||this.busy||!this.view.smsSupported||this.view.loggedIn){return;}
    await this.smsStep({op:'sms_begin'});
  }
  async smsSend(phone:string):Promise<void>{
    if(!this.ready||!this.foreground||!this.view.smsSupported||this.view.loggedIn){return;}
    await this.smsStep({op:'sms_send',phone:phone,confirmed:true});
  }
  // A token alone is not success: the account's own device list must load from a
  // response received after this login. `refreshes` only advances on a real
  // successful devices reply, so a stale cache or a failed refresh cannot satisfy it.
  // Before the session exists there is nothing to confirm, so the page keeps showing
  // the verification instead of a device panel.
  smsLoginNeedsDevices():boolean{return this.smsLoginRefreshes>=0&&this.view.loggedIn&&!this.smsDeviceListLoaded();}
  private smsDeviceListLoaded():boolean{const v=this.view;return v.loggedIn&&!v.suspended&&!v.pending&&!v.devicesRefreshFailed&&v.refreshes>this.smsLoginRefreshes;}
  async smsRetryDevices():Promise<boolean>{
    if(this.smsLoginRefreshes<0){return false;}
    await this.refreshDevices(true);
    const loaded=this.smsDeviceListLoaded();
    if(loaded){this.smsLoginRefreshes=-1;}
    return loaded;
  }
  async smsSubmit(code:string):Promise<boolean>{
    if(!this.ready||!this.foreground||!this.view.smsSupported||this.view.loggedIn){return false;}
    // One submission at a time: a second tap must neither start a second verification
    // nor overwrite the mark of the submission already in flight.
    if(this.smsSubmitting){return false;}
    this.smsSubmitting=true;
    // Arm the gate before the step so an early loggedIn snapshot cannot announce success.
    if(this.smsLoginRefreshes<0){this.smsLoginRefreshes=this.view.refreshes;}
    try{
      await this.smsStep({op:'sms_submit',code:code,confirmed:true});
      if(!this.view.loggedIn){this.smsLoginRefreshes=-1;return false;}
      return await this.smsRetryDevices();
    }finally{this.smsSubmitting=false;}
  }
  async smsCancel():Promise<void>{
    if(!this.ready||!this.foreground){return;}
    const run=++this.epoch;this.release();this.busy=false;
    try{const e=await this.command({op:'sms_cancel'});if(run===this.epoch){this.show(e.view);}}
    catch(_){if(run===this.epoch){this.storageError();}}
  }
  private async smsStep(command:Command):Promise<void>{
    if(this.busy||this.view.pending){return;}
    const run=++this.epoch;this.release();this.busy=true;
    try{
      let e=await this.command(command);
      while(run===this.epoch&&this.foreground){
        this.show(e.view);
        if(!e.request){break;}
        const out=await this.send(e.request,run);
        if(!out||run!==this.epoch){break;}
        e=out;
      }
    }catch(_){if(run===this.epoch){this.storageError();}}
    finally{if(run===this.epoch){this.release();this.busy=false;if(this.observer){this.observer(this.view);}}}
  }
  private devicesConfirmed():boolean{const age=Date.now()-this.view.devicesUpdatedAtMs;return this.view.loggedIn&&!this.view.suspended&&!this.view.pending&&!this.view.devicesRefreshFailed&&this.view.devicesUpdatedAtMs>0&&age>=0&&age<45000;}
  private drive(op:string):Promise<void>{
    if(this.operation&&this.operationEpoch===this.epoch){return this.operation;}
    const task=this.execute(op);this.operation=task;this.operationEpoch=this.epoch;
    task.finally(()=>{if(this.operation===task){this.operation=undefined;}}).catch(()=>{});
    return task;
  }
  private async execute(op: string): Promise<void> {
    const run = ++this.epoch; this.release(); this.busy = true;
    try {
      let e = await this.command({ op: op,deviceProfile:op==='refresh'?this.profileForRefresh():undefined }); let listed = false;
      while (run === this.epoch && this.foreground) {
        this.show(e.view);
        if (e.request) {
          const req = e.request; if (req.kind === 'devices') { listed = true; }
          const out = await this.send(req, run);
          if (!out || run !== this.epoch || !this.foreground) { break; }
          e = out; continue;
        }
        if (e.view.state === 'waiting_scan' || e.view.state === 'scanned') {
          await this.delay(350); if (run !== this.epoch || !this.foreground) { break; }
          e = await this.command({ op: 'poll' }); continue;
        }
        if(e.view.pending){break;}
        const updated: number = e.view.devicesUpdatedAtMs || 0;
        const needsList: boolean = updated <= 0 || e.view.devicesRefreshFailed || Date.now() < updated || Date.now() - updated >= 60000;
        if (e.view.loggedIn && !listed && (op !== 'resume' || needsList)) { e = await this.command({ op: 'refresh',deviceProfile:this.profileForRefresh() }); continue; }
        break;
      }
    } catch (_) { if (run === this.epoch) { this.storageError(); } }
    finally { if (run === this.epoch) { this.release(); this.busy = false; this.armExpiry(this.view); if (this.observer) { this.observer(this.view); } } }
  }
  private async send(req: WireRequest, run: number): Promise<Envelope | undefined> {
    // Signed body is sent verbatim. In particular gen/login is an empty POST, not {}.
    if (run !== this.epoch || !this.foreground) { return undefined; }
    if ((req.kind === 'poll' || req.kind === 'exchange') && Date.now() >= this.view.qrExpiresAtMs) { await this.expire(); return undefined; }
    const task = http.createHttp(); this.active = task;
    const started = Date.now();
    let deadline: number = -1;
    let deadlineExpired: boolean = false;
    try {
      let options: http.HttpRequestOptions = { method: req.method === 'GET' ? http.RequestMethod.GET : req.method === 'PUT' ? http.RequestMethod.PUT : http.RequestMethod.POST, header: req.headers, expectDataType: http.HttpDataType.STRING, connectTimeout: 12000, readTimeout: req.timeoutMs, usingCache: false };
      if (req.body.length > 0) { options.extraData = req.body; }
      const pending = task.request(req.url, options);
      const response = (req.kind === 'devices'||req.kind === 'unbind_preflight'||req.kind === 'unbind_device') ? await Promise.race([pending, new Promise<http.HttpResponse>((resolve, reject) => {
        deadline = setTimeout(() => { deadlineExpired = true; reject(new Error('device_request_deadline')); try { task.destroy(); } catch (_) {} }, 25000);
      })]) : await pending;
      if (run !== this.epoch) { return undefined; }
      hilog.info(0x0303, 'UUS3C', 'request=%{public}s http=%{public}d elapsed_ms=%{public}d', req.kind, response.responseCode, Date.now() - started);
      const body = typeof response.result === 'string' ? response.result : '';
      const oversized = body.length > 1048576;
      if (oversized && req.kind !== 'sms_code' && req.kind !== 'sms_verify') {
        return await this.command({ op: 'network_error', id: req.id, timeout: false });
      }
      return await this.command({ op: 'response', id: req.id, httpStatus: response.responseCode, body: oversized ? '' : body });
    } catch (error) {
      if (run !== this.epoch) { return undefined; }
      const code = (error as BusinessError).code;
      const timeout = deadlineExpired || code === 2300028;
      hilog.warn(0x0303, 'UUS3C', 'request=%{public}s transport_code=%{public}d elapsed_ms=%{public}d', req.kind, code, Date.now() - started);
      return await this.command({ op: 'network_error', id: req.id, timeout: timeout });
    } finally { if (deadline >= 0) { clearTimeout(deadline); } try { task.destroy(); } catch (_) {} if (this.active === task) { this.active = undefined; } req.body = ''; req.headers = {}; }
  }
}
// The rest of the app talks to one active account. Devices and My use slotClient()
// to refresh and manage each account independently.
class AuthRouter {
  private slots:AuthClient[]=[];
  private activeIndex:number=0;
  private loginPage:AuthClient|undefined=undefined;
  observeLogin(target:AuthClient,fn:(v:AuthView)=>void):()=>void {
    this.loginPage=target;
    const off=target.observe(fn);
    return ()=>{off();if(this.loginPage===target){this.loginPage=undefined;}};
  }
  private observer:((v:AuthView)=>void)|undefined=undefined;
  private monitors:Map<number,(v:AuthView)=>void>=new Map();
  private nextMonitor:number=0;
  private context:common.UIAbilityContext|undefined=undefined;
  private deviceProvider:(()=>LocalDeviceProfile)|undefined=undefined;
  private prepare:(()=>Promise<void>)|undefined=undefined;
  private slotListeners:Set<(slot:number)=>void>=new Set();
  constructor(){this.restoreSlots(2);}
  restoreSlots(count:number):void{
    while(this.slots.length<count){
      const item=new AuthClient(this.slots.length,(slot:number)=>this.slotChanged(slot));
      if(this.context){item.setRegistrationStore(this.context);}
      if(this.deviceProvider){item.setDeviceProfileProvider(this.deviceProvider);}
      if(this.prepare){item.setBeforeLoad(this.prepare);}
      this.slots.push(item);
    }
  }
  monitorSlots(fn:(slot:number)=>void):()=>void{
    this.slotListeners.add(fn);
    return ()=>{this.slotListeners.delete(fn);};
  }
  get view():AuthView{return this.slots[this.activeIndex].view;}
  activeSlot():number{return this.activeIndex;}
  slotCount():number{return this.slots.length;}
  slotClient(slot:number):AuthClient{if(!Number.isInteger(slot)||slot<0||slot>=this.slots.length){throw new Error('Invalid account slot');}return this.slots[slot];}
  viewSlot(slot:number):AuthView{return this.slotClient(slot).view;}
  loggedSlots():number[]{const out:number[]=[];for(let slot:number=0;slot<this.slots.length;slot++){if(this.slots[slot].view.loggedIn){out.push(slot);}}return out;}
  activate(slot:number):void{const next=this.slotClient(slot).slot;if(next===this.activeIndex){return;}this.activeIndex=next;this.publish();}
  setForegroundSlot(slot:number,value:boolean):void{this.slotClient(slot).setForegroundFlag(value);}
  private publish():void{const v=this.view;this.monitors.forEach((fn:(v:AuthView)=>void)=>{fn(v);});if(this.observer){this.observer(v);}}
  private slotChanged(slot:number):void{this.slotListeners.forEach((fn:(index:number)=>void)=>{fn(slot);});if(slot===this.activeIndex){this.publish();}}
  monitor(fn:(v:AuthView)=>void):()=>void{const id=++this.nextMonitor;this.monitors.set(id,fn);fn(this.view);return ()=>{this.monitors.delete(id);};}
  observe(fn:((v:AuthView)=>void)|undefined):()=>void{this.observer=fn;if(fn){fn(this.view);}return ()=>{if(this.observer===fn){this.observer=undefined;}};}
  setRegistrationStore(context:common.UIAbilityContext):void{this.context=context;this.slots.forEach((item:AuthClient)=>{item.setRegistrationStore(context);});}
  setDeviceProfileProvider(provider:()=>LocalDeviceProfile):void{this.deviceProvider=provider;this.slots.forEach((item:AuthClient)=>{item.setDeviceProfileProvider(provider);});}
  setBeforeLoad(fn:()=>Promise<void>):void{this.prepare=fn;this.slots.forEach((item:AuthClient)=>{item.setBeforeLoad(fn);});}
  boot():Promise<void>{return this.slots[this.activeIndex].boot();}
  bootSlot(slot:number):Promise<void>{return this.slotClient(slot).boot();}
  async resume():Promise<void>{
    // Only resume QR polling for the foreground login. The other account
    // must still accept list refreshes when returning from the background.
    const current=this.loginPage?this.loginPage.slot:this.activeIndex;
    this.slots.forEach((item:AuthClient)=>item.setForegroundFlag(true));
    if(current!==0){await this.slots[0].boot();}
    if(current===(this.loginPage?this.loginPage.slot:this.activeIndex)){await this.slots[current].resume();}
  }
  resumeSlot(slot:number):Promise<void>{return this.slotClient(slot).resume();}
  suspend():void{this.slots.forEach((item:AuthClient)=>{item.suspend();});}
  logout():Promise<void>{return this.slots[this.activeIndex].logout();}
  start(op:string):Promise<void>{return this.slots[this.activeIndex].start(op);}
  cancel():Promise<void>{return this.slots[this.activeIndex].cancel();}
  refreshDevices(force:boolean=false):Promise<boolean>{return this.slots[this.activeIndex].refreshDevices(force);}
  clearDeviceControl(deviceKey:string,participantToken:string):Promise<boolean>{return this.slots[this.activeIndex].clearDeviceControl(deviceKey,participantToken);}
  removeDevice(deviceKey:string,name:string):Promise<string>{return this.slots[this.activeIndex].removeDevice(deviceKey,name);}
  renameCurrentDevice(value:string,deviceKey:string):Promise<string>{return this.slots[this.activeIndex].renameCurrentDevice(value,deviceKey);}
  exportQr():Promise<string>{return this.slots[this.activeIndex].exportQr();}
  smsBegin():Promise<void>{return this.slots[this.activeIndex].smsBegin();}
  smsSend(phone:string):Promise<void>{return this.slots[this.activeIndex].smsSend(phone);}
  smsSubmit(code:string):Promise<boolean>{return this.slots[this.activeIndex].smsSubmit(code);}
  smsCancel():Promise<void>{return this.slots[this.activeIndex].smsCancel();}
  smsLoginNeedsDevices():boolean{return this.slots[this.activeIndex].smsLoginNeedsDevices();}
  smsRetryDevices():Promise<boolean>{return this.slots[this.activeIndex].smsRetryDevices();}
}
export const client: AuthRouter = new AuthRouter();
