import { virtualLibraryLifecycle } from './VirtualLibraryLifecycle';
import { common } from '@kit.AbilityKit';
import { picker, fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { client, AuthView } from './AuthClient';
import { UiColor, UiFont, UiPageHeader, UiSpace, UiPageScaffold } from './UiFoundation';
import { showUiThemeDialog } from './UiThemeDialog';
import { OfficialKeyLibrary, LibraryRow } from './OfficialKeyLibrary';
import { VirtualPlan, VirtualControl, VirtualControlKind, VirtualSourceType, VirtualMacroStep, VirtualDirection, VirtualWheel, defaultVirtualExtra } from './VirtualKeyModel';
import { adaptUuPlan, isBoundedVirtualJson } from './UuPlanAdapter';
import { publicVirtualPlan } from './PublicVirtualPlan';
import { validateVirtualPlan } from './VirtualPlanValidation';
import { VirtualPlanStore, StoredVirtualPlan } from './VirtualPlanStore';
import { VirtualPlanEditor } from './VirtualPlanEditor';
import { virtualSelection } from './VirtualPlanSelection';
import { formatVirtualBinding, parseVirtualBinding } from './VirtualKeyLabels';
import { virtualIssueText } from './VirtualIssueText';
import { layoutVirtualControls, VirtualPlacement, VirtualPlacementRequest, VirtualLayout } from './VirtualKeyLayout';
interface VirtualPlanRoute { origin?:string; mode?:string; }

@Entry
@Component
struct VirtualPlanPage {
 @State private tab:string='mine'; @State private message:string='选择或导入操控方案'; @State private search:string='';
 @State private filter:string='all';
 @State private local:StoredVirtualPlan[]=[]; @State private official:LibraryRow[]=[]; @State private busy:boolean=false;
 @State private controls:VirtualControl[]=[]; @State private selected:string=''; @State private planName:string='';
 @State private inspectId:string='';@State private moreId:string='';@State private selectedId:string='';
 @State private leavingEditor:boolean=false; @State private editFolder:string=''; @State private selectedX:number=0.5; @State private selectedY:number=0.5;
 @State private itemName:string=''; @State private binding:string=''; @State private radius:number=25; @State private controlOpacity:number=0.8;
 @State private extraVisible:boolean=true; @State private extraLock:boolean=false; @State private extraDrag:boolean=false;
 @State private extraDeadzone:number=10; @State private extraSensitivity:number=50;
 @State private macroKey:string=''; @State private macroDelay:number=300;
 @State private toolbarOpen:boolean=true; @State private addCategory:number=0;
 @State private showCamera:boolean=false;@State private cameraOn:boolean=false;@State private cameraX:number=1;@State private cameraY:number=1;
 @State private canvasW:number=300; @State private canvasH:number=220;
 @State private pageW:number=0; @State private pageH:number=0;
 @StorageLink('uuSafeTop') private safeTop:number=12;
 @StorageLink('uuSafeBottom') private safeBottom:number=12;
 private remoteOrigin:boolean=false;
 private context:common.UIAbilityContext|undefined=undefined;private store:VirtualPlanStore|undefined=undefined;
 private library:OfficialKeyLibrary=new OfficialKeyLibrary(()=>this.account(),()=>client.activeSlot());private editor:VirtualPlanEditor|undefined=undefined;
 private editing:StoredVirtualPlan|undefined=undefined;private version:string='';private scopeValue:string='';private epoch:number=0;private off:()=>void=()=>{};private offLifecycle:()=>void=()=>{};
 private localSerial:number=0;private editorBaseline:string='';
 private dragId:number=-1;private dragX:number=0;private dragY:number=0;private dragStartX:number=0;private dragStartY:number=0;
 private account():string {return client.view.loggedIn&&!client.view.suspended?(client.view.wallpaperAccountKey||''):'';}
 private scope():string {return client.view.loggedIn?(client.view.wallpaperAccountKey||'unavailable'):'offline';}
 aboutToAppear():void{
  this.offLifecycle=virtualLibraryLifecycle.register(()=>this.cancelLibrary());
  this.context=this.getUIContext().getHostContext() as common.UIAbilityContext;
  this.off=client.monitor((_view:AuthView)=>{const scope=this.scope();if(scope!==this.scopeValue){this.epoch++;this.library.cancel();this.scopeValue=scope;virtualSelection.setScope(scope);this.local=[];this.store=undefined;if(scope==='unavailable'){this.message='登录资料尚未就绪，请稍候';}else if(this.context){this.store=new VirtualPlanStore(this.context,scope,()=>this.scope());}this.official=[];this.editor=undefined;this.editing=undefined;this.tab='mine';this.refresh();}});
  const route=this.getUIContext().getRouter().getParams() as VirtualPlanRoute;if(route?.origin==='remote'){this.remoteOrigin=true;}if(route?.mode==='edit'){this.editCurrent();}
 }
 private cancelLibrary():void{this.epoch++;this.library.cancel();this.busy=false;}
 onPageHide():void{this.cancelLibrary();}
 aboutToDisappear():void{this.cancelLibrary();this.offLifecycle();this.off();}
 private async refresh():Promise<void>{const run=this.epoch;const store=this.store;const rows=store?await store.list():[];const current=store?await store.current():undefined;if(run===this.epoch){this.local=rows;this.selectedId=current?.state==='ready'&&current.item?current.item.id:'';}}
 private async rawDefault():Promise<string>{if(!this.context){return '';}const data=await this.context.resourceManager.getRawFileContent('virtual-key-default.json');return util.TextDecoder.create('utf-8',{fatal:true}).decodeToString(data);}
 private async addRaw(raw:string,source:string,version:string='',identity:string=''):Promise<StoredVirtualPlan|undefined>{
  const run=this.epoch;if(!isBoundedVirtualJson(raw)){this.message='方案文件过大或嵌套过深';return undefined;}let plan:VirtualPlan|undefined=undefined;
  try{const candidate=JSON.parse(raw) as VirtualPlan;plan=publicVirtualPlan(candidate);}catch(_){}
  if(plan&&source==='import'){plan.source='import';}
  if(!plan){const adapted=adaptUuPlan(raw,source);if(!adapted.ok||!adapted.plan){this.message='方案格式无效或超过限制：'+adapted.error;return undefined;}plan=adapted.plan;}
  if(run!==this.epoch||!this.store){return undefined;}
  let item:StoredVirtualPlan|undefined=undefined;
  if(source==='official'){const result=await this.store.upsertOfficial(raw,plan,version,identity);if(run!==this.epoch){return undefined;}item=result.item;this.message=item?(result.replaced?'已更新我的方案并从草稿保留修改':'已加入我的方案'):'保存未完成';}
  else{item=await this.store.create(raw,plan,version);if(run!==this.epoch){return undefined;}this.message=item?'已加入我的方案':'保存未完成';}
  await this.refresh();return item;
 }
 private async editCurrent():Promise<void>{
  const store=this.store,run=this.epoch;if(!store){this.message='登录资料尚未就绪';return;}
  try{const current=await store.current();if(run!==this.epoch){return;}if(current.state==='ready'&&current.item){this.edit(current.item);return;}if(current.state==='invalid'){this.message='已选方案无法读取，请重新选择';return;}
   const raw=await this.rawDefault();const adapted=adaptUuPlan(raw,'builtin');if(run!==this.epoch||!adapted.ok||!adapted.plan){this.message='默认方案不可用';return;}
   const item=await store.create(raw,adapted.plan,'android-4.45.0');if(run!==this.epoch||!item){this.message='无法创建本地副本';return;}
   if(!await store.select(item.id)||run!==this.epoch){this.message='无法选择本地副本';return;}virtualSelection.set(item.plan,item.id);this.selectedId=item.id;this.edit(item);
  }catch(_){if(run===this.epoch){this.message='无法打开当前方案';}}
 }
 private async newPlan():Promise<void>{
  if(this.busy||!this.store){return;}const plan:VirtualPlan={formatVersion:1,name:this.uniqueName('新方案'),source:'local',coordinateSpace:'global',controls:[],issues:[],canActivate:true};
  const run=this.epoch;const item=await this.store.create(JSON.stringify(plan),plan);if(run!==this.epoch){return;}if(item){await this.refresh();this.edit(item);}else{this.message='新建未完成';}
 }
 private async builtin():Promise<void>{if(this.busy){return;}this.busy=true;try{await this.addRaw(await this.rawDefault(),'builtin','android-4.45.0');}catch(_){this.message='默认方案不可用';}finally{this.busy=false;}}
 private async listOfficial():Promise<void>{if(this.busy){return;}this.busy=true;const run=this.epoch;try{const result=await this.library.fetchDirectory();if(run===this.epoch){this.official=result.rows;this.version=result.version;this.message=result.message;}}finally{if(run===this.epoch){this.busy=false;}}}
 private async download(row:LibraryRow,trial:boolean=false):Promise<void>{if(this.busy){return;}this.busy=true;const run=this.epoch;try{const result=await this.library.download(row.index);if(run!==this.epoch){return;}if(!result.ok){this.message=result.message;return;}const item=await this.addRaw(result.raw,'official',this.version,row.identity);if(run!==this.epoch){return;}if(trial&&item){this.edit(item);this.message='已保存副本并打开编辑';}}finally{if(run===this.epoch){this.busy=false;}}}
 private async importFile():Promise<void>{if(this.busy||!this.context){return;}this.busy=true;const run=this.epoch;let file:fileIo.File|undefined=undefined;
  try{const options=new picker.DocumentSelectOptions();options.maxSelectNumber=1;options.selectMode=picker.DocumentSelectMode.FILE;const uris=await new picker.DocumentViewPicker(this.context).select(options);if(run!==this.epoch||uris.length!==1||!uris[0].startsWith('file://')){return;}file=await fileIo.open(uris[0],fileIo.OpenMode.READ_ONLY);const st=await fileIo.stat(file.fd);if(!st.isFile()||st.size<1||st.size>1048576){this.message='文件超过限制';return;}const bytes=new Uint8Array(st.size);let offset=0;while(offset<bytes.length){const part=new ArrayBuffer(bytes.length-offset);const n=await fileIo.read(file.fd,part,{length:part.byteLength});if(n<1||n>part.byteLength){throw Error('read');}bytes.set(new Uint8Array(part,0,n),offset);offset+=n;}if(run===this.epoch){await this.addRaw(util.TextDecoder.create('utf-8',{fatal:true}).decodeToString(bytes),'import');}}
  catch(_){if(run===this.epoch){this.message='导入未完成';}}finally{if(file){await fileIo.close(file).catch(()=>{});}if(run===this.epoch){this.busy=false;}}
 }
 private async exportFile(item:StoredVirtualPlan):Promise<void>{if(this.busy||!this.context||!validateVirtualPlan(item.plan)){return;}this.busy=true;const run=this.epoch;let file:fileIo.File|undefined=undefined;
  try{const options=new picker.DocumentSaveOptions();options.newFileNames=['UUHarmony-操控方案.json'];const uris=await new picker.DocumentViewPicker(this.context).save(options);if(run!==this.epoch||uris.length!==1||!uris[0].startsWith('file://')){return;}const clean=publicVirtualPlan(item.plan);if(!clean){this.message='方案不能导出';return;}const data=new util.TextEncoder().encodeInto(JSON.stringify(clean));file=await fileIo.open(uris[0],fileIo.OpenMode.WRITE_ONLY|fileIo.OpenMode.CREATE|fileIo.OpenMode.TRUNC);let offset=0;while(offset<data.length){const part=data.slice(offset);const n=await fileIo.write(file.fd,part.buffer,{length:part.byteLength});if(n<=0||n>part.length){throw Error('write');}offset+=n;}await fileIo.fsync(file.fd);this.message='已导出当前方案';}catch(_){if(run===this.epoch){this.message='导出未完成';}}finally{if(file){await fileIo.close(file).catch(()=>{});}if(run===this.epoch){this.busy=false;}}
 }
 private sourceLabel(value:string):string{return value==='builtin'?'官方默认':value==='official'?'官方方案':value==='local'?'本机创建':'导入文件';}
 private uniqueName(base:string):string{const names:Set<string>=new Set(this.local.map((item:StoredVirtualPlan)=>item.name));if(!names.has(base)){return base;}for(let index=2;index<100;index++){const candidate=(base+' '+index).slice(0,80);if(!names.has(candidate)){return candidate;}}return (base+' '+Date.now().toString(36)).slice(0,80);}
 private variantIndex(item:StoredVirtualPlan):number{const same=this.local.filter((row:StoredVirtualPlan)=>row.name===item.name);if(same.length<2){return 0;}return same.findIndex((row:StoredVirtualPlan)=>row.id===item.id)+1;}
 private displayName(item:StoredVirtualPlan):string{const index=this.variantIndex(item);return index>0?item.name+' · 变体 '+index:item.name;}
 private visibleLocal():StoredVirtualPlan[]{const key=this.search.toLowerCase();return this.local.filter((item:StoredVirtualPlan)=>{if(!item.name.toLowerCase().includes(key)){return false;}if(this.filter==='all'){return true;}if(this.filter==='official'){return item.plan.source==='official';}if(this.filter==='import'){return item.plan.source==='import';}return item.plan.source==='builtin'||item.plan.source==='local';});}
 private visibleOfficial():LibraryRow[]{const key=this.search.toLowerCase();return this.official.filter((row:LibraryRow)=>row.name.toLowerCase().includes(key));}
 private downloaded(row:LibraryRow):StoredVirtualPlan|undefined{return this.local.find((item:StoredVirtualPlan)=>item.plan.source==='official'&&item.identity===row.identity);}
 private libraryHint():string{if(this.tab==='official'){if(this.official.length){return '展示 '+this.official.length+' 个官方方案'+(this.version?' · '+this.version:'');}return '读取目录后按需获取官方方案';}if(!this.local.length){return '还没有方案，可新建、导入或保存官方方案';}return this.local.length+' 个本机方案 · 启用状态在远控面板切换';}
 private confirmDeletePlan(item:StoredVirtualPlan):void{
  showUiThemeDialog(this.getUIContext(),{title:'删除方案',message:'确定删除“'+this.displayName(item)+'”？删除后需要重新下载或导入。',buttons:[{tone:'cancel',value:'取消',action:()=>{}},{tone:'danger',value:'删除',action:()=>{this.deletePlan(item);}}]});
 }
 private async deletePlan(item:StoredVirtualPlan):Promise<void>{
  if(this.busy||!this.store){return;}this.busy=true;const run=this.epoch;
  try{const ok=await this.store.remove(item.id);if(run!==this.epoch){return;}if(ok){if(virtualSelection.matches(item.id)){virtualSelection.clear();}this.moreId='';this.inspectId='';this.message='已删除 '+item.name;await this.refresh();}else{this.message='删除未完成';}}
  finally{if(run===this.epoch){this.busy=false;}}
 }
 private confirmSelection(item:StoredVirtualPlan):void {
  const unavailable=item.plan.controls.filter((control:VirtualControl)=>!control.enabled);
  if(!unavailable.length&&!item.plan.camera?.enabled){this.choose(item);return;}
  const names=unavailable.map((control:VirtualControl):string=>(control.name||'未命名按键').slice(0,40)).join('、');
  const camera=item.plan.camera?.enabled?'此方案使用手动相对视角：拖动画面转动视角，不自动判断游戏锁鼠状态。':'';
  const disabled=names?'以下按键暂不可用：'+names+'。':'';
  showUiThemeDialog(this.getUIContext(),{title:'确认操控方案',message:camera+disabled+'是否使用此方案？',buttons:[{tone:'cancel',value:'取消',action:()=>{}},{tone:'primary',value:'继续使用',action:()=>{this.choose(item);}}]});
 }
 private async choose(item:StoredVirtualPlan):Promise<void>{
  if(this.busy||!this.store||!item.plan.canActivate){return;}this.busy=true;const run=this.epoch;
  try{const ok=await this.store.select(item.id);if(run!==this.epoch){return;}if(ok&&virtualSelection.set(item.plan,item.id)){this.selectedId=item.id;this.message='已选择 '+item.name;if(this.remoteOrigin){this.getUIContext().getRouter().back();}} else{this.message='选择未保存';}}
  finally{if(run===this.epoch){this.busy=false;}}
 }
 private edit(item:StoredVirtualPlan):void{try{this.editing=item;this.editor=new VirtualPlanEditor(item.plan);this.selected='';this.editFolder='';this.moreId='';this.inspectId='';this.showCamera=false;this.tab='edit';this.toolbarOpen=true;this.syncEditor();this.editorBaseline=JSON.stringify(this.editor.snapshot());this.message='编辑仅影响本机副本，保存后生效';}catch(_){this.message='方案不能编辑';}}
 private syncEditor():void{if(!this.editor){return;}const plan=this.editor.snapshot();this.controls=plan.controls;this.planName=plan.name;this.cameraOn=plan.camera?.enabled||false;this.cameraX=plan.camera?.sensitivityX||1;this.cameraY=plan.camera?.sensitivityY||1;if(this.selected&&!this.controls.some((c:VirtualControl)=>c.id===this.selected)){this.selected='';}}
 private findSelected():VirtualControl|undefined{return this.controls.find((c:VirtualControl)=>c.id===this.selected);}
 private deadzoneToPercent(value:number):number{
  if(!Number.isFinite(value)||value<=0){return 0;}
  const percent=value<=1?value*100:value;
  return Math.max(0,Math.min(50,Math.round(percent)));
 }
 private percentToDeadzone(percent:number):number{
  if(!Number.isFinite(percent)||percent<=0){return 0;}
  return Math.max(0,Math.min(50,Math.round(percent)))/100;
 }
 private selectControl(c:VirtualControl):void{
  this.selected=c.id;
  this.itemName=c.name;
  this.binding=formatVirtualBinding(c.actions);
  this.extraVisible=c.visible;
  this.extraLock=c.extra.pressAndLock;
  this.extraDrag=c.extra.pressCanBeDragged;
  this.extraDeadzone=this.deadzoneToPercent(c.direction?c.direction.deadzone:c.extra.deadzonePercent);
  this.extraSensitivity=c.wheel?c.wheel.sensitivity:c.extra.sensitivity;
  this.selectedX=c.x;
  this.selectedY=c.y;
  this.radius=c.radius;
  this.controlOpacity=c.opacity;
  if(c.kind==='folder_list'||c.kind==='folder_round'){this.editFolder=c.id;}
  if(c.kind==='macro'){
   const first=c.macro.find((step:VirtualMacroStep)=>step.action!=='delay');
   const wait=c.macro.find((step:VirtualMacroStep)=>step.action==='delay');
   this.macroKey=first?formatVirtualBinding([first.token]):'';
   this.macroDelay=wait?wait.delayMs:300;
  }
 }
 private applyCamera():void{if(!this.editor){return;}this.message=this.editor.camera(this.cameraOn,this.cameraX,this.cameraY)?'视角设置已更新':'视角设置无效';this.syncEditor();}
 private appendMacro(action:string):void{
  if(!this.editor||!this.selected){return;}
  const current=this.findSelected();
  if(!current||current.kind!=='macro'){return;}
  const steps=current.macro.slice();
  if(action==='delay'){
   if(!Number.isFinite(this.macroDelay)||this.macroDelay<0||this.macroDelay>10000){this.message='间隔需在 0 到 10000 毫秒';return;}
   steps.push({action:'delay',delayMs:Math.round(this.macroDelay),token:'',keyLabel:'',keyName:'',keyType:''});
  }else{
   const tokens=parseVirtualBinding(this.macroKey);
   if(tokens.length!==1){this.message='宏按键需为单个有效按键';return;}
   steps.push({action:action==='press'?'press':action==='release'?'release':'click',delayMs:0,token:tokens[0],keyLabel:this.macroKey,keyName:this.macroKey,keyType:'single_key'});
  }
  this.message=this.editor.setMacro(this.selected,steps)?'宏步骤已更新':'宏步骤无效';
  this.syncEditor();
 }
 private setMacroDelay(index:number,value:string):void{if(!this.editor||!this.selected){return;}const delay=Number(value);if(!Number.isFinite(delay)||delay<0||delay>10000){return;}this.editor.setMacroStepDelay(this.selected,index,Math.round(delay));this.syncEditor();}
 private moveMacro(index:number,delta:number):void{if(!this.editor||!this.selected){return;}this.message=this.editor.moveMacroStep(this.selected,index,delta)?'宏顺序已更新':'无法移动该步骤';this.syncEditor();}
 private removeMacro(index:number):void{if(!this.editor||!this.selected){return;}this.message=this.editor.removeMacroStep(this.selected,index)?'宏步骤已删除':'宏至少保留一个动作';this.syncEditor();}
 private applyControl():void{
  if(!this.editor){return;}
  const c=this.findSelected();
  if(!c){return;}
  const bindable=c.kind==='key'||c.kind==='mouse'||c.kind==='combo';
  let actions:string[]=c.actions;
  if(bindable&&this.binding!==formatVirtualBinding(c.actions)){
   actions=parseVirtualBinding(this.binding);
   if(!actions.length){this.message='绑定格式无法识别，请使用按键名称并用 + 连接';return;}
  }
  const deadzone=this.percentToDeadzone(this.extraDeadzone);
  const ok=this.editor.applyControl(
   c.id,this.selectedX,this.selectedY,this.radius,this.controlOpacity,this.extraVisible,this.itemName,actions,
   this.extraLock,this.extraDrag,deadzone,this.extraSensitivity
  );
  this.message=ok?'控件属性已更新':'绑定或属性无效，请检查按键名称';
  this.syncEditor();
 }
 private setWheelDirection(direction:string):void{if(!this.editor||!this.selected){return;}const c=this.findSelected();if(!c||!c.wheel){return;}this.message=this.editor.setWheel(c.id,this.extraSensitivity,direction,c.wheel.continuous)?'滚轮方向已更新':'滚轮方向无效';this.syncEditor();}
 private confirmRemoveControl():void{if(!this.editor){return;}const c=this.findSelected();if(!c){return;}const name=c.name||c.label||'该控件';
  showUiThemeDialog(this.getUIContext(),{title:'删除控件',message:'确定从方案中删除“'+name+'”？此操作可在顶部撤销。',buttons:[{tone:'cancel',value:'取消',action:()=>{}},{tone:'danger',value:'删除',action:()=>{if(!this.editor){return;}this.editor.remove(c.id);this.selected='';this.syncEditor();}}]});
 }
 private duplicateControl():void{if(!this.editor||!this.selected){return;}this.message=this.editor.copy(this.selected)?'已复制控件':'无法复制控件';this.syncEditor();}
 private controlName(kind:string):string{if(kind==='mouse'){return '鼠标左键';}if(kind==='direction'){return '3D视角';}if(kind==='combo'){return '组合键';}if(kind==='wheel'){return '滚轮';}if(kind==='folder_list'){return '列表功能夹';}if(kind==='folder_round'){return '轮盘功能夹';}if(kind==='macro'){return '宏按键';}if(kind==='function'){return '快速缩放';}if(kind==='gamepad'){return '手柄A';}return '单键';}
 private controlGlyph(kind:string):string{if(kind==='mouse'){return 'M';}if(kind==='direction'){return '◎';}if(kind==='combo'){return '＋';}if(kind==='wheel'){return '↕';}if(kind==='folder_list'){return '▤';}if(kind==='folder_round'){return '◉';}if(kind==='macro'){return '宏';}if(kind==='function'){return 'Fn';}if(kind==='gamepad'){return '柄';}return 'A';}
 private buildControl(kind:string):VirtualControl|undefined{
  if(!this.editor){return undefined;}
  const siblings=this.controls.filter((item:VirtualControl)=>item.ownerId===this.editFolder);
  let order=0;
  while(siblings.some((item:VirtualControl)=>item.order===order)&&order<128){order++;}
  if(order>=128){return undefined;}
  const id='local-'+Date.now().toString(36)+'-'+(++this.localSerial).toString(36);
  let sourceType:VirtualSourceType='single_key';
  let controlKind:VirtualControlKind='key';
  if(kind==='combo'){controlKind='combo';sourceType='combination_key';}
  else if(kind==='mouse'){controlKind='mouse';}
  else if(kind==='direction'){controlKind='direction';sourceType='letter_wheel';}
  else if(kind==='wheel'){controlKind='wheel';sourceType='directional_mouse_scroll';}
  else if(kind==='folder_list'){controlKind='folder_list';sourceType='collection_table';}
  else if(kind==='folder_round'){controlKind='folder_round';sourceType='collection_round';}
  else if(kind==='macro'){controlKind='macro';sourceType='macro_key';}
  else if(kind==='function'){controlKind='function';sourceType='function_key';}
  else if(kind==='gamepad'){controlKind='gamepad';}
  const extra=defaultVirtualExtra();
  extra.deadzonePercent=kind==='direction'?0.1:extra.deadzonePercent;
  let actions:string[]=[];
  if(kind==='combo'){actions=['k:162','k:65'];}
  else if(kind==='mouse'){actions=['m:1'];}
  else if(kind==='gamepad'){actions=['g:4096'];}
  else if(kind==='function'){actions=['f:quick_zoom'];}
  else if(kind==='key'){actions=['k:65'];}
  let macro:VirtualMacroStep[]=[];
  if(kind==='macro'){macro=[{action:'click',delayMs:0,token:'k:65',keyLabel:'A',keyName:'A',keyType:'single_key'}];}
  let direction:VirtualDirection|undefined=undefined;
  if(kind==='direction'){
   direction={mode:'eight_way',up:'k:87',down:'k:83',left:'k:65',right:'k:68',axisUp:'',axisDown:'',axisLeft:'',axisRight:'',deadzone:0.1};
  }
  let wheel:VirtualWheel|undefined=undefined;
  if(kind==='wheel'){wheel={vertical:true,continuous:true,sensitivity:50,direction:'up'};}
  return {id:id,kind:controlKind,sourceType:sourceType,label:'',name:this.controlName(kind),x:0.5,y:0.5,radius:28,opacity:0.8,visible:true,draggable:false,ownerId:this.editFolder,order:order,actions:actions,enabled:true,issues:[],extra:extra,macro:macro,direction:direction,wheel:wheel};
 }
 private addControl(kind:string):void{
  if(!this.editor){return;}
  if(this.editFolder&&(kind==='folder_list'||kind==='folder_round')){this.message='功能夹内不能再添加功能夹';return;}
  const c=this.buildControl(kind);
  if(!c){this.message='功能夹已满或控件数量超限';return;}
  if(this.editor.add(c)){
   this.syncEditor();
   this.selectControl(c);
   this.message='已添加 '+c.name+'，可在属性栏调整';
  }else{this.message='无法添加控件，请检查数量限制';}
 }
 private isDirty():boolean{if(!this.editor){return false;}try{return JSON.stringify(this.editor.snapshot())!==this.editorBaseline;}catch(_){return true;}}
 private backToLibrary():void{this.leavingEditor=false;this.tab='mine';this.editor=undefined;this.editing=undefined;this.editFolder='';this.selected='';this.editorBaseline='';this.showCamera=false;}
 private discardEditor():void{this.backToLibrary();this.message='已放弃未保存修改';}
 private async saveDraft():Promise<void>{if(!this.editor||!this.editing||!this.store){return;}this.message=await this.store.saveDraft(this.editing,this.editor.snapshot())?'草稿已保存，可稍后载入':'草稿未保存';}
 private async loadDraft():Promise<void>{if(!this.editing||!this.store){return;}const plan=await this.store.loadDraft(this.editing);if(plan){this.editor=new VirtualPlanEditor(plan);this.syncEditor();this.message='已载入保存的草稿';}else{this.message='没有可用草稿';}}
 private async saveEditor():Promise<void>{if(!this.editor||!this.editing||!this.store){return;}const plan=this.editor.snapshot();const run=this.epoch;const ok=await this.store.save(this.editing,plan);if(run!==this.epoch){return;}this.message=ok?'已保存方案':'保存失败，草稿仍保留';if(ok){if(virtualSelection.matches(this.editing.id)){virtualSelection.set(plan,this.editing.id);}this.editorBaseline=JSON.stringify(plan);this.backToLibrary();await this.refresh();}}
 private confirmDuplicate(item:StoredVirtualPlan):void{this.duplicate(item);}
 private async duplicate(item:StoredVirtualPlan):Promise<void>{if(this.busy||!this.store){return;}const raw=await this.store.source(item);if(!raw){this.message='原文摘要校验失败，无法复制';return;}const plan=publicVirtualPlan(item.plan);if(!plan){this.message='方案不能复制';return;}plan.name=this.uniqueName((item.name+' 副本').slice(0,80));this.busy=true;const run=this.epoch;try{const created=await this.store.create(raw,plan,item.sourceVersion,item.identity||'');if(run!==this.epoch){return;}this.message=created?'已保存副本 '+plan.name:'复制未完成';await this.refresh();}finally{if(run===this.epoch){this.busy=false;}}}
 private confirmUpdate(item:StoredVirtualPlan):void{if(!item.identity){this.message='仅官方下载的方案可以更新';return;}showUiThemeDialog(this.getUIContext(),{title:'更新官方方案',message:'将按官方标识重新下载并更新本机副本，已有草稿改动会保留。是否继续？',buttons:[{tone:'cancel',value:'取消',action:()=>{}},{tone:'primary',value:'更新',action:()=>{this.updateOfficial(item);}}]});}
 private async updateOfficial(item:StoredVirtualPlan):Promise<void>{if(this.busy||!this.store){return;}const row=this.official.find((value:LibraryRow)=>value.identity===item.identity);if(!row){this.message='请先在官方方案中读取目录，再执行更新';return;}await this.download(row,false);}
 private previewKey:string='';private previewCache:VirtualLayout={complete:false,items:[]};
 private preview():VirtualLayout{
  const roots=this.controls.filter((control:VirtualControl)=>!control.ownerId);const key=JSON.stringify([this.canvasW,this.canvasH,roots]);
  if(key!==this.previewKey){const digits=roots.filter((control:VirtualControl)=>['1','2','3','4'].includes(control.label));const align=!!this.editor&&this.editor.snapshot().source==='builtin'&&digits.length===4&&digits.every((control:VirtualControl)=>Math.abs(control.x-digits[0].x)<0.002&&Math.abs(control.radius-digits[0].radius)<0.1);const requests:VirtualPlacementRequest[]=roots.map((control:VirtualControl):VirtualPlacementRequest=>({id:control.id,x:control.x*this.canvasW,y:control.y*this.canvasH,size:Math.max(40,Math.min(160,control.radius*2)),group:align&&digits.includes(control)?'builtin-digits':''}));this.previewCache=layoutVirtualControls(requests,this.canvasW,this.canvasH);this.previewKey=key;}return this.previewCache;
 }
 private previewPosition(c:VirtualControl):VirtualPlacement{return this.preview().items.find((item:VirtualPlacement)=>item.id===c.id)||{id:c.id,x:0,y:0,size:32};}
 private controlInk(c:VirtualControl):ResourceColor{return c.id===this.selected?UiColor.onPrimary:UiColor.onMedia;}
 private controlFill(c:VirtualControl):ResourceColor{return c.id===this.selected?UiColor.primary:c.enabled?UiColor.planKeyFill:UiColor.planKeyDisabled;}
 private controlStroke(c:VirtualControl):ResourceColor{return c.id===this.selected?UiColor.primary:c.enabled?UiColor.planKeyStroke:UiColor.divider;}
 private controlDraftLabel(c:VirtualControl):string{if(c.kind==='direction'){return '';}if(c.kind==='macro'){return '宏 '+c.macro.length;}if(c.kind==='key'||c.kind==='combo'||c.kind==='mouse'||c.kind==='gamepad'){const value=formatVirtualBinding(c.actions);if(value.length){return value;}}return c.name||c.label;}
 private controlTouch(c:VirtualControl,e:TouchEvent):void{
  e.stopPropagation();if(!this.editor){return;}if(e.type===TouchType.Down&&e.changedTouches.length){const t=e.changedTouches[0];this.dragId=t.id;this.dragX=t.windowX;this.dragY=t.windowY;this.dragStartX=c.x;this.dragStartY=c.y;this.selectControl(c);}
  else if(e.type===TouchType.Up&&e.changedTouches.some((t:TouchObject)=>t.id===this.dragId)){const t=e.changedTouches.find((v:TouchObject)=>v.id===this.dragId);if(t){const x=Math.max(0,Math.min(1,this.dragStartX+(t.windowX-this.dragX)/this.canvasW));const y=Math.max(0,Math.min(1,this.dragStartY+(t.windowY-this.dragY)/this.canvasH));this.editor.update(c.id,x,y,c.radius,c.opacity,c.name,c.actions);this.selectedX=x;this.selectedY=y;this.syncEditor();}this.dragId=-1;}
  else if(e.type===TouchType.Cancel){this.dragId=-1;}
 }
 private folderChildren():VirtualControl[]{return this.controls.filter((control:VirtualControl)=>control.ownerId===this.editFolder);}
 private hasCamera():boolean{const plan=this.editor?.snapshot();return plan!==undefined&&plan.camera!==undefined;}
 private mainPage():boolean{return this.pageW<=0||this.pageW>this.pageH;}
 @Builder
 private header(){
  Row({space:6}){
   UiPageHeader({title:this.tab==='edit'?'按键编辑':'操控方案',backId:'virtualPlanBack',
    onBack:()=>{if(!this.onBackPress()){this.getUIContext().getRouter().back();}}}).layoutWeight(1)
   if(this.tab==='edit'){
    Button(this.toolbarOpen?'收起':'展开',{type:ButtonType.Normal}).id('virtualToolbarToggle').accessibilityText(this.toolbarOpen?'收起工具栏':'展开工具栏').height(40).fontSize(UiFont.caption).padding({left:10,right:10}).borderRadius(UiSpace.buttonRadius).backgroundColor(UiColor.neutralSoft).fontColor(UiColor.text).onClick(()=>{this.toolbarOpen=!this.toolbarOpen;})
    Button('保存',{type:ButtonType.Normal}).id('virtualEditSave').accessibilityText('保存操控方案').width(58).height(40).padding(0).borderRadius(UiSpace.buttonRadius).clip(true).fontSize(UiFont.caption).fontColor(UiColor.onPrimary).backgroundColor(UiColor.primary).onClick(()=>this.saveEditor())
   }else{
    Button({type:ButtonType.Normal}){
     SymbolGlyph($r('sys.symbol.plus')).fontSize('20vp').fontColor([UiColor.text]).accessibilityLevel('no')
    }.id('virtualCreateMenu').accessibilityText('新建方案').width(44).height(44).padding(0).borderRadius(UiSpace.buttonRadius).backgroundColor(UiColor.surface).onClick(()=>this.newPlan())
   }
  }.width('100%').height(48).constraintSize({minHeight:48,maxHeight:48}).flexShrink(0)
 }
 @Builder
 private tabChip(label:string,value:string){
  Button({type:ButtonType.Normal}){Row({space:5}){Text(label).fontSize(UiFont.bodySm).fontWeight(this.tab===value?FontWeight.Bold:FontWeight.Normal).fontColor(this.tab===value?UiColor.primary:UiColor.secondary);if(this.tab===value){Circle().width(6).height(6).fill(UiColor.primary)}}}
  .layoutWeight(1).height(40).borderRadius(UiSpace.buttonRadius).backgroundColor(this.tab===value?UiColor.primarySoft:UiColor.background).accessibilityText(label).accessibilitySelected(this.tab===value).onClick(()=>{this.tab=value;this.search='';this.moreId='';this.inspectId='';})
 }
 @Builder
 private filterChip(label:string,value:string){
  Button({type:ButtonType.Normal}){Text(label).fontSize(UiFont.captionSm).fontColor(this.filter===value?UiColor.onPrimary:UiColor.text)}
  .height(30).padding({left:UiSpace.gap,right:UiSpace.gap}).borderRadius(UiSpace.buttonRadius).backgroundColor(this.filter===value?UiColor.primary:UiColor.neutralSoft).accessibilityText(label).accessibilitySelected(this.filter===value).onClick(()=>{this.filter=value;})
 }
 @Builder
 private miniButton(label:string,id:string,primary:boolean,available:boolean,action:()=>void,danger:boolean=false){
  Button({type:ButtonType.Normal}){
   Text(label).fontSize(UiFont.caption).fontColor(available?(danger?UiColor.error:primary?UiColor.onPrimary:UiColor.primary):UiColor.secondary).maxLines(1)
  }.id(id).height(40).constraintSize({minWidth:64}).padding({left:UiSpace.gap,right:UiSpace.gap}).borderRadius(UiSpace.buttonRadius).clip(true)
  .backgroundColor(available?(danger?UiColor.errorSoft:primary?UiColor.primary:UiColor.primarySoft):UiColor.neutralSoft).enabled(available).accessibilityText(label).onClick(action)
 }
 @Builder
 private localCard(item:StoredVirtualPlan){
  Column({space:UiSpace.gapSm}){
   Row({space:10}){
    Text(this.controlGlyph(item.plan.source==='builtin'?'key':'folder_list')).accessibilityLevel('no').fontSize(UiFont.section).fontColor(UiColor.primary).textAlign(TextAlign.Center).width(44).height(44).backgroundColor(UiColor.primarySoft).borderRadius(UiSpace.controlRadius).clip(true)
    Column({space:3}){
     Row({space:6}){Text(this.displayName(item)).fontSize(UiFont.item).fontWeight(FontWeight.Medium).fontColor(UiColor.text).maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis}).layoutWeight(1);if(this.selectedId===item.id){Row({space:3}){SymbolGlyph($r('sys.symbol.checkmark')).fontSize('11vp').fontColor([UiColor.primary]).accessibilityLevel('no');Text('当前').fontSize(UiFont.label).fontColor(UiColor.primary)}.padding({left:6,right:6,top:2,bottom:2}).backgroundColor(UiColor.primarySoft).borderRadius(UiSpace.chipRadius)}}
     Text(this.sourceLabel(item.plan.source)+' · '+item.plan.controls.length+' 个控件'+(item.edited?' · 已编辑':''))
      .fontSize(UiFont.label).fontColor(UiColor.secondary).maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis}).width('100%')
     if(!item.plan.canActivate){Text('方案不可激活，请查看兼容报告').fontSize(UiFont.label).fontColor(UiColor.warning).width('100%')}
    }.layoutWeight(1)
    Button({type:ButtonType.Normal}){
       SymbolGlyph($r('sys.symbol.more')).fontSize('18vp').fontColor([UiColor.text]).accessibilityLevel('no')
     }.id('virtualMore-'+item.id).width(40).height(40).padding(0).borderRadius(UiSpace.buttonRadius).backgroundColor(UiColor.neutralSoft).accessibilityText((this.moreId===item.id?'收起':'展开')+this.displayName(item)+'的更多操作').onClick(()=>{this.moreId=this.moreId===item.id?'':item.id;this.inspectId='';})
   }.width('100%')
   Row({space:6}){
    this.miniButton(this.selectedId===item.id?'已选':'使用','virtualUse-'+item.id,this.selectedId!==item.id,item.plan.canActivate&&this.selectedId!==item.id,()=>this.confirmSelection(item))
    this.miniButton('编辑副本','virtualEdit-'+item.id,false,!this.busy,()=>this.edit(item))
    Blank()
    Text(this.selectedId===item.id?'已选为当前方案':'未选中').fontSize(UiFont.label).fontColor(UiColor.secondary)
   }.width('100%')
   if(this.moreId===item.id){
    Column({space:6}){
     Flex({wrap:FlexWrap.Wrap,justifyContent:FlexAlign.Start}){
      this.miniButton('保存副本','virtualCopy-'+item.id,false,!this.busy,()=>this.confirmDuplicate(item))
      this.miniButton('更新','virtualUpdate-'+item.id,false,!this.busy&&item.plan.source==='official',()=>this.confirmUpdate(item))
      this.miniButton('兼容报告','virtualInspect-'+item.id,false,true,()=>{this.inspectId=this.inspectId===item.id?'':item.id;})
      this.miniButton('导出','virtualExport-'+item.id,false,!this.busy,()=>this.exportFile(item))
      this.miniButton('删除','virtualDelete-'+item.id,false,!this.busy,()=>this.confirmDeletePlan(item),true)
      this.miniButton('关闭','virtualMoreClose-'+item.id,false,true,()=>{this.moreId='';})
     }.width('100%')
     if(!item.identity&&item.plan.source!=='official'){Text('本机或导入方案没有官方标识，不能在线更新').fontSize(UiFont.label).fontColor(UiColor.secondary).width('100%')}
    }.width('100%').padding({top:4})
   }
   if(this.inspectId===item.id){
    Column({space:3}){
     Text(this.sourceLabel(item.plan.source)+(item.sourceVersion?' · '+item.sourceVersion:'')+'\n原文摘要 '+item.rawSha256).fontSize(UiFont.label).fontColor(UiColor.secondary).width('100%')
     ForEach(item.plan.issues,(issue:string)=>{Text(virtualIssueText(issue)).fontSize(UiFont.label).fontColor(UiColor.secondary).width('100%')},(issue:string,index:number)=>issue+'-'+index.toString())
     ForEach(item.plan.controls.filter((control:VirtualControl)=>control.issues.length>0),(control:VirtualControl)=>{Text((control.name||control.label)+'：'+control.issues.map((issue:string)=>virtualIssueText(issue)).join('、')).fontSize(UiFont.label).fontColor(UiColor.secondary).width('100%')},(control:VirtualControl)=>control.id)
     if(!item.plan.issues.length&&!item.plan.controls.some((control:VirtualControl)=>control.issues.length>0)){Text('未发现兼容性问题').fontSize(UiFont.label).fontColor(UiColor.success).width('100%')}
    }.width('100%').padding(UiSpace.gapSm).backgroundColor(UiColor.neutralSoft).borderRadius(UiSpace.chipRadius)
   }
  }.width('100%').padding(UiSpace.gap).backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)
  .border({width:this.selectedId===item.id?2:0,color:UiColor.primary})
  .clip(true)
 }
 @Builder
 private officialCard(row:LibraryRow){
  Column({space:UiSpace.gapSm}){
   Row({space:10}){
    Text('▦').accessibilityLevel('no').fontSize(UiFont.section).fontColor(UiColor.primary).textAlign(TextAlign.Center).width(44).height(44).backgroundColor(UiColor.primarySoft).borderRadius(UiSpace.controlRadius).clip(true)
    Column({space:3}){Text(row.name).fontSize(UiFont.item).fontWeight(FontWeight.Medium).fontColor(UiColor.text).maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis}).width('100%');Text('官方方案'+(this.downloaded(row)?' · 我的方案已有':'')).fontSize(UiFont.label).fontColor(UiColor.secondary).width('100%')}.layoutWeight(1)
   }.width('100%')
   Row({space:6}){
    if(this.downloaded(row)){
     this.miniButton('打开副本','virtualOpen-'+row.index,true,true,()=>{const item=this.downloaded(row);if(item){this.edit(item);}})
    }else{
     this.miniButton('保存到我的','virtualDownload-'+row.index,true,!this.busy,()=>this.download(row,false))
     this.miniButton('试用','virtualTrial-'+row.index,false,!this.busy,()=>this.download(row,true))
    }
    Blank()
    Text(this.downloaded(row)?'已保存':'未保存').fontSize(UiFont.label).fontColor(UiColor.secondary)
   }.width('100%')
  }.width('100%').padding(UiSpace.gap).backgroundColor(UiColor.surface).borderRadius(UiSpace.radius).clip(true)
 }
 @Builder
 private management(){
  Row({space:UiSpace.gapSm}){
   this.tabChip('我的方案','mine')
   this.tabChip('官方方案','official')
  }.width('100%').height(40).constraintSize({minHeight:40,maxHeight:40}).flexShrink(0)
  Row({space:UiSpace.gapSm}){
   TextInput({text:this.search,placeholder:this.tab==='official'?'搜索官方方案':'搜索我的方案'}).id('virtualOfficialSearch').accessibilityText(this.tab==='official'?'搜索官方方案':'搜索我的方案').layoutWeight(1).height(40).fontSize(UiFont.caption).borderRadius(UiSpace.buttonRadius).backgroundColor(UiColor.surface).onChange((value:string)=>{this.search=value;})
   if(this.search.length){Button('清除',{type:ButtonType.Normal}).accessibilityText('清除搜索内容').height(40).fontSize(UiFont.captionSm).padding({left:10,right:10}).borderRadius(UiSpace.buttonRadius).backgroundColor(UiColor.neutralSoft).fontColor(UiColor.text).onClick(()=>{this.search='';})}
   if(this.tab==='official'){Button('读取目录',{type:ButtonType.Normal}).id('virtualLoadCatalog').accessibilityText('读取官方方案目录').height(40).fontSize(UiFont.captionSm).padding({left:UiSpace.gap,right:UiSpace.gap}).borderRadius(UiSpace.buttonRadius).clip(true).backgroundColor(UiColor.primarySoft).fontColor(UiColor.primary).enabled(!this.busy&&this.scopeValue!=='unavailable').onClick(()=>this.listOfficial())}
  }.width('100%').height(40).constraintSize({minHeight:40,maxHeight:40}).flexShrink(0)
  Row({space:6}){
   if(this.tab==='mine'){
    this.miniButton('新建方案','virtualNewPlan',true,!this.busy&&this.scopeValue!=='unavailable',()=>this.newPlan())
    this.miniButton('导入文件','virtualImport',false,!this.busy&&this.scopeValue!=='unavailable',()=>this.importFile())
    this.miniButton('加入官方默认','virtualAddDefault',false,!this.busy&&this.scopeValue!=='unavailable',()=>this.builtin())
   }else{
    this.miniButton('新建方案','virtualNewPlan',false,!this.busy&&this.scopeValue!=='unavailable',()=>this.newPlan())
    this.miniButton('导入文件','virtualImport',false,!this.busy&&this.scopeValue!=='unavailable',()=>this.importFile())
   }
  }.width('100%').height(40).constraintSize({minHeight:40,maxHeight:40}).flexShrink(0)
  if(this.tab==='mine'){
   Scroll(){Row({space:6}){this.filterChip('全部','all');this.filterChip('官方','official');this.filterChip('本机','local');this.filterChip('导入','import')}}.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').height(32).constraintSize({minHeight:32,maxHeight:32})
  }
  Scroll(){
   Column({space:UiSpace.gapSm}){
    Text(this.libraryHint()).fontSize(UiFont.label).fontColor(UiColor.secondary).width('100%')
    if(this.tab==='mine'){
     if(!this.visibleLocal().length){Text(this.local.length?'没有符合条件的方案':'还没有方案，点击新建、导入或保存官方方案').fontSize(UiFont.caption).fontColor(UiColor.secondary).padding(UiSpace.panel).width('100%').textAlign(TextAlign.Center)}
     GridRow({columns:this.pageW>720?2:1,gutter:{x:10,y:8}}){
      ForEach(this.visibleLocal(),(item:StoredVirtualPlan)=>{GridCol(){this.localCard(item)}},(item:StoredVirtualPlan)=>item.id)
     }.width('100%')
    }else{
     if(!this.visibleOfficial().length){Text(this.official.length?'没有匹配的官方方案':'点击读取目录，按需获取官方方案').fontSize(UiFont.caption).fontColor(UiColor.secondary).padding(UiSpace.panel).width('100%').textAlign(TextAlign.Center)}
     GridRow({columns:this.pageW>720?2:1,gutter:{x:10,y:8}}){
      ForEach(this.visibleOfficial(),(row:LibraryRow)=>{GridCol(){this.officialCard(row)}},(row:LibraryRow)=>row.identity+'|'+row.index.toString())
     }.width('100%')
    }
   }.width('100%').justifyContent(FlexAlign.Start)
  }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Off)
 }
 @Builder
 private categoryChip(label:string,index:number){
  Button({type:ButtonType.Normal}){Text(label).fontSize(UiFont.captionSm).fontColor(this.addCategory===index?UiColor.onPrimary:UiColor.text)}
  .height(30).padding({left:UiSpace.gap,right:UiSpace.gap}).borderRadius(UiSpace.buttonRadius).backgroundColor(this.addCategory===index?UiColor.primary:UiColor.neutralSoft).accessibilityText(label).accessibilitySelected(this.addCategory===index).onClick(()=>{this.addCategory=index;})
 }
 @Builder
 private paletteItem(label:string,kind:string){
  Button({type:ButtonType.Normal}){Text(label).fontSize(UiFont.captionSm).fontColor(UiColor.primary).maxLines(1)}
  .height(36).padding({left:UiSpace.gap,right:UiSpace.gap}).borderRadius(UiSpace.buttonRadius).clip(true).backgroundColor(UiColor.primarySoft).margin({right:6,bottom:6}).accessibilityText('添加'+label).onClick(()=>this.addControl(kind))
 }
 @Builder
 private addPalette(){
  Flex({wrap:FlexWrap.Wrap,justifyContent:FlexAlign.Start}){
   if(this.addCategory===0){this.paletteItem('单键','key');this.paletteItem('组合键','combo');this.paletteItem('手柄键','gamepad');}
   else if(this.addCategory===1){this.paletteItem('鼠标键','mouse');this.paletteItem('滚轮','wheel');}
   else if(this.addCategory===2){this.paletteItem('3D视角','direction');}
   else if(this.addCategory===3){this.paletteItem('功能键','function');this.paletteItem('宏按键','macro');}
   else{this.paletteItem('列表功能夹','folder_list');this.paletteItem('轮盘功能夹','folder_round');}
  }.width('100%')
 }
 @Builder
 private editorToolbar(){
  Column({space:UiSpace.gapSm}){
   Row({space:6}){
    TextInput({text:this.planName,placeholder:'方案名称'}).id('virtualPlanName').accessibilityText('操控方案名称').layoutWeight(1).height(38).fontSize(UiFont.caption).borderRadius(UiSpace.buttonRadius).backgroundColor(UiColor.background).onChange((value:string)=>{this.planName=value;this.editor?.rename(value);})
    Button({type:ButtonType.Normal}){
       SymbolGlyph($r('sys.symbol.undo')).fontSize('18vp').fontColor([UiColor.text]).accessibilityLevel('no')
     }.id('virtualEditUndo').width(40).height(38).padding(0).borderRadius(UiSpace.buttonRadius).backgroundColor(UiColor.neutralSoft).accessibilityText('撤销').onClick(()=>{this.editor?.undo();this.syncEditor();})
    Button({type:ButtonType.Normal}){
       SymbolGlyph($r('sys.symbol.redo')).fontSize('18vp').fontColor([UiColor.text]).accessibilityLevel('no')
     }.id('virtualEditRedo').width(40).height(38).padding(0).borderRadius(UiSpace.buttonRadius).backgroundColor(UiColor.neutralSoft).accessibilityText('重做').onClick(()=>{this.editor?.redo();this.syncEditor();})
   }.width('100%')
   if(this.toolbarOpen){
    Row({space:6}){
     this.miniButton('保存草稿','virtualDraftSave',false,true,()=>this.saveDraft())
     this.miniButton('载入草稿','virtualDraftLoad',false,true,()=>this.loadDraft())
     this.miniButton('视角设置','virtualCameraSettings',false,this.hasCamera(),()=>{this.showCamera=!this.showCamera;})
     Blank()
     Text(this.controls.length+' 个控件').fontSize(UiFont.label).fontColor(UiColor.secondary)
    }.width('100%')
    Scroll(){Row({space:6}){this.categoryChip('按键',0);this.categoryChip('指针',1);this.categoryChip('视角',2);this.categoryChip('功能',3);this.categoryChip('容器',4)}}.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').height(32)
    this.addPalette()
   }
  }.width('100%').padding(10).backgroundColor(UiColor.surface).borderRadius(UiSpace.radius).clip(true)
 }
 @Builder
 private previewControl(control:VirtualControl){
  Stack({alignContent:Alignment.Center}){
   if(control.kind==='direction'){
    Text('▲').fontSize(9).fontColor(this.controlInk(control)).position({left:this.previewPosition(control).size/2-4,top:3})
    Text('◀').fontSize(9).fontColor(this.controlInk(control)).position({left:4,top:this.previewPosition(control).size/2-6})
    Text('▼').fontSize(9).fontColor(this.controlInk(control)).position({left:this.previewPosition(control).size/2-4,top:this.previewPosition(control).size-13})
    Text('▶').fontSize(9).fontColor(this.controlInk(control)).position({left:this.previewPosition(control).size-11,top:this.previewPosition(control).size/2-6})
    Text('●').fontSize(UiFont.captionSm).fontColor(this.controlInk(control))
   }else{
    Text(this.controlGlyph(control.kind)).fontSize(UiFont.bodySm).fontColor(this.controlInk(control))
    if(this.controlDraftLabel(control).length){Text(this.controlDraftLabel(control)).fontSize(9).fontColor(this.controlInk(control)).maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis}).width(this.previewPosition(control).size-8).textAlign(TextAlign.Center).position({left:4,top:this.previewPosition(control).size-14})}
   }
   if(control.extra.pressAndLock){Text('锁').fontSize(8).fontColor(UiColor.warning).position({left:4,top:2})}
   if(!control.enabled){Text('禁用').fontSize(8).fontColor(UiColor.error).position({left:4,top:2})}
  }.width(this.previewPosition(control).size).height(this.previewPosition(control).size)
  .backgroundColor(this.controlFill(control))
  .border({width:control.id===this.selected?2:1,color:this.controlStroke(control),style:control.enabled?BorderStyle.Solid:BorderStyle.Dashed})
  .borderRadius(this.previewPosition(control).size/2)
  .clip(true)
  .position({left:this.previewPosition(control).x,top:this.previewPosition(control).y})
  .id('virtualEditControl-'+control.id)
  .accessibilityText(control.name||control.label)
  .accessibilityDescription((control.enabled?'':'已禁用，')+(control.extra.pressAndLock?'按住锁定':'点按'))
  .onTouch((event:TouchEvent)=>this.controlTouch(control,event))
 }
 @Builder
 private editorCanvas(){
  Stack({alignContent:Alignment.TopStart}){
   if(this.preview().complete){ForEach(this.controls.filter((control:VirtualControl)=>!control.ownerId),(control:VirtualControl)=>{this.previewControl(control)},(control:VirtualControl)=>control.id)}
   else{Text(this.mainPage()?'窗口太小，无法安全预览所有按键':'横屏后可完整预览按键').fontSize(UiFont.caption).fontColor(UiColor.onMedia).padding(10)}
   Button({type:ButtonType.Normal}){
       SymbolGlyph($r('sys.symbol.plus')).fontSize('22vp').fontColor([UiColor.onPrimary]).accessibilityLevel('no')
     }.id('virtualAddControl').width(40).height(40).padding(0).borderRadius('50%').clip(true).backgroundColor(UiColor.primary).position({right:8,top:8}).accessibilityText('添加控件').onClick(()=>{this.toolbarOpen=true;})
   if(this.editFolder){
    Column({space:6}){
     Row({space:6}){
      Button({type:ButtonType.Normal}){
       SymbolGlyph($r('sys.symbol.chevron_left')).fontSize('16vp').fontColor([UiColor.text]).accessibilityLevel('no')
      }.width(30).height(30).padding(0).borderRadius(UiSpace.chipRadius).backgroundColor(UiColor.neutralSoft).accessibilityText('返回').onClick(()=>{this.editFolder='';})
      Text('功能夹内容').fontSize(UiFont.captionSm).fontWeight(FontWeight.Medium).fontColor(UiColor.text).layoutWeight(1)
     }
     Scroll(){Column({space:4}){
      if(!this.folderChildren().length){Text('功能夹为空，可在上方容器分类中添加按键').fontSize(UiFont.label).fontColor(UiColor.secondary).width('100%')}
      ForEach(this.folderChildren(),(child:VirtualControl)=>{Button({type:ButtonType.Normal}){Row({space:6}){Text(this.controlGlyph(child.kind)).fontSize(UiFont.captionSm).fontColor(UiColor.primary);Text(child.name||child.label).fontSize(UiFont.captionSm).fontColor(UiColor.text).maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis}).layoutWeight(1)}}.width('100%').height(34).padding({left:UiSpace.gapSm,right:UiSpace.gapSm}).borderRadius(UiSpace.chipRadius).backgroundColor(child.id===this.selected?UiColor.primarySoft:UiColor.background).accessibilityText(child.name||child.label).accessibilitySelected(child.id===this.selected).onClick(()=>this.selectControl(child))},(child:VirtualControl)=>child.id)
     }.width('100%')}.layoutWeight(1).width('100%').scrollBar(BarState.Off)
    }.width(150).height(Math.max(96,this.canvasH-16)).padding(UiSpace.gapSm).position({left:8,top:8}).backgroundColor(UiColor.surface).borderRadius(UiSpace.controlRadius).clip(true)
   }
  }.id('virtualEditCanvas').width('100%').layoutWeight(1).constraintSize({minHeight:150}).backgroundColor(UiColor.planCanvas).clip(true).onAreaChange((_old:Area,area:Area)=>{this.canvasW=Number(area.width);this.canvasH=Number(area.height);})
 }
 @Builder
 private macroPanel(){
  Column({space:6}){
   Row({space:6}){Text('宏步骤').fontSize(UiFont.captionSm).fontWeight(FontWeight.Medium).fontColor(UiColor.text).layoutWeight(1);Text(this.macroOfSelected().length+' 步').fontSize(UiFont.label).fontColor(UiColor.secondary)}
   ForEach(this.macroOfSelected(),(step:VirtualMacroStep,index:number)=>{
    Row({space:6}){
     Text((index+1).toString()).fontSize(UiFont.label).fontColor(UiColor.secondary).width(16)
     Text(this.macroStepLabel(step)).fontSize(UiFont.captionSm).fontColor(step.action==='delay'?UiColor.secondary:UiColor.text).maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis}).layoutWeight(1)
     if(step.action==='delay'){
      TextInput({text:step.delayMs.toString()}).accessibilityText('第'+(index+1)+'步延迟，毫秒').width(58).height(30).fontSize(UiFont.label).borderRadius(UiSpace.chipRadius).backgroundColor(UiColor.background).onChange((value:string)=>this.setMacroDelay(index,value))
      Text('ms').fontSize(UiFont.label).fontColor(UiColor.secondary)
     }
     Button({type:ButtonType.Normal}){
       SymbolGlyph($r('sys.symbol.arrow_up')).fontSize('12vp').fontColor([UiColor.text]).accessibilityLevel('no')
     }.width(30).height(30).padding(0).borderRadius(UiSpace.chipRadius).backgroundColor(UiColor.neutralSoft).accessibilityText('上移第'+(index+1)+'个宏步骤').onClick(()=>this.moveMacro(index,-1))
     Button({type:ButtonType.Normal}){
       SymbolGlyph($r('sys.symbol.arrow_down')).fontSize('12vp').fontColor([UiColor.text]).accessibilityLevel('no')
     }.width(30).height(30).padding(0).borderRadius(UiSpace.chipRadius).backgroundColor(UiColor.neutralSoft).accessibilityText('下移第'+(index+1)+'个宏步骤').onClick(()=>this.moveMacro(index,1))
     Button({type:ButtonType.Normal}){
      SymbolGlyph($r('sys.symbol.xmark')).fontSize('14vp').fontColor([UiColor.error]).accessibilityLevel('no')
     }.width(30).height(30).padding(0).borderRadius(UiSpace.chipRadius).backgroundColor(UiColor.errorSoft).accessibilityText('删除第'+(index+1)+'个宏步骤').onClick(()=>this.removeMacro(index))
    }.width('100%').height(34)
   },(step:VirtualMacroStep,index:number)=>index.toString()+'-'+step.action+'-'+step.token)
   Row({space:6}){
    TextInput({text:this.macroKey,placeholder:'按键，如 A'}).accessibilityText('宏按键').width(70).height(34).fontSize(UiFont.label).borderRadius(UiSpace.chipRadius).backgroundColor(UiColor.background).onChange((value:string)=>{this.macroKey=value;})
    TextInput({text:this.macroDelay.toString(),placeholder:'300'}).accessibilityText('宏延迟，毫秒').width(54).height(34).fontSize(UiFont.label).borderRadius(UiSpace.chipRadius).backgroundColor(UiColor.background).onChange((value:string)=>{this.macroDelay=Number(value)||0;})
    Text('ms').fontSize(UiFont.label).fontColor(UiColor.secondary)
    this.miniButton('点击','virtualMacroClick',false,true,()=>this.appendMacro('click'))
    this.miniButton('按下','virtualMacroPress',false,true,()=>this.appendMacro('press'))
    this.miniButton('抬起','virtualMacroRelease',false,true,()=>this.appendMacro('release'))
    this.miniButton('延时','virtualMacroDelay',false,true,()=>this.appendMacro('delay'))
   }.width('100%')
  }.width('100%').padding(UiSpace.gapSm).backgroundColor(UiColor.neutralSoft).borderRadius(UiSpace.chipRadius)
 }
 private macroOfSelected():VirtualMacroStep[]{const c=this.findSelected();return c?c.macro:[];}
 private macroStepLabel(step:VirtualMacroStep):string{if(step.action==='delay'){return '等待间隔';}const name=step.keyLabel||step.keyName||step.token;const verb=step.action==='press'?'按下':step.action==='release'?'抬起':'点击';return verb+' '+name;}
 @Builder
 private propertiesPanel(){
  Column({space:UiSpace.gapSm}){
   Row({space:6}){
    Text(this.selected?'控件属性':'未选择控件').fontSize(UiFont.caption).fontWeight(FontWeight.Medium).fontColor(UiColor.text).layoutWeight(1)
    if(this.selected){Text(this.selectedKindLabel()).fontSize(UiFont.label).fontColor(UiColor.primary).padding({left:UiSpace.gapSm,right:UiSpace.gapSm,top:2,bottom:2}).backgroundColor(UiColor.primarySoft).borderRadius(UiSpace.chipRadius)}
   }.width('100%')
   if(!this.selected){
    Text('点选画布中的控件，可在此调整名称、大小、透明度、锁定、拖动、显示和灵敏度。').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width('100%')
   }else{
    Scroll(){
     Column({space:UiSpace.gapSm}){
      Row({space:6}){
       Text('名称').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width(40)
       TextInput({text:this.itemName,placeholder:'显示名称'}).id('virtualControlName').accessibilityText('控件名称').layoutWeight(1).height(36).fontSize(UiFont.captionSm).borderRadius(UiSpace.chipRadius).backgroundColor(UiColor.background).onChange((v:string)=>{this.itemName=v;})
       this.miniButton('应用','virtualApplyControl',true,true,()=>this.applyControl())
      }.width('100%')
      Text('修改名称、绑定、大小、透明度、显示或灵敏度后，请点“应用”写入草稿。').fontSize(UiFont.label).fontColor(UiColor.secondary).width('100%')
      if(this.selectedSupportsBinding()){
       Row({space:6}){Text('绑定').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width(40);TextInput({text:this.binding,placeholder:'Ctrl + A'}).id('virtualBinding').accessibilityText('绑定按键').layoutWeight(1).height(36).fontSize(UiFont.captionSm).borderRadius(UiSpace.chipRadius).backgroundColor(UiColor.background).onChange((v:string)=>{this.binding=v;})}.width('100%')
      }
      Row({space:6}){
       Text('大小').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width(40)
       Slider({value:this.radius,min:16,max:100,step:1}).accessibilityText('控件大小').width(110).selectedColor(UiColor.primary).onChange((v:number)=>{this.radius=v;})
       Text(Math.round(this.radius)+'px').fontSize(UiFont.label).fontColor(UiColor.secondary)
       Text('透明').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width(32)
       Slider({value:this.controlOpacity,min:0.1,max:1,step:0.05}).accessibilityText('控件透明度').width(96).selectedColor(UiColor.primary).onChange((v:number)=>{this.controlOpacity=v;})
      }.width('100%')
      Row({space:UiSpace.gapSm}){
       Row({space:4}){Text('显示').fontSize(UiFont.captionSm).fontColor(UiColor.secondary);Toggle({type:ToggleType.Switch,isOn:this.extraVisible}).accessibilityText('显示控件').width(42).height(24).onChange((v:boolean)=>{this.extraVisible=v;})}
       if(this.selectedSupportsLock()){Row({space:4}){Text('锁定').fontSize(UiFont.captionSm).fontColor(UiColor.secondary);Toggle({type:ToggleType.Switch,isOn:this.extraLock}).accessibilityText('按住锁定').width(42).height(24).onChange((v:boolean)=>{this.extraLock=v;})}}
       if(this.selectedSupportsDrag()){Row({space:4}){Text('拖动').fontSize(UiFont.captionSm).fontColor(UiColor.secondary);Toggle({type:ToggleType.Switch,isOn:this.extraDrag}).accessibilityText('允许拖动').width(42).height(24).onChange((v:boolean)=>{this.extraDrag=v;})}}
      }.width('100%')
      if(this.selectedKind()==='direction'){
       Row({space:6}){Text('死区').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width(40);Slider({value:this.extraDeadzone,min:0,max:50,step:1}).accessibilityText('方向死区').width(120).selectedColor(UiColor.primary).onChange((v:number)=>{this.extraDeadzone=v;});Text(Math.round(this.extraDeadzone)+'%').fontSize(UiFont.label).fontColor(UiColor.secondary)}.width('100%')
      }
      if(this.selectedKind()==='wheel'){
       Row({space:6}){Text('灵敏度').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width(40);Slider({value:this.extraSensitivity,min:0,max:100,step:1}).accessibilityText('灵敏度').width(120).selectedColor(UiColor.primary).onChange((v:number)=>{this.extraSensitivity=v;});Text(Math.round(this.extraSensitivity).toString()).fontSize(UiFont.label).fontColor(UiColor.secondary)}.width('100%')
      }
      if(this.selectedKind()==='wheel'){
       Row({space:6}){Text('方向').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width(40);this.miniButton('向上','virtualWheelUp',false,true,()=>this.setWheelDirection('up'));this.miniButton('向下','virtualWheelDown',false,true,()=>this.setWheelDirection('down'))}.width('100%')
      }
      if(this.selectedKind()==='macro'){this.macroPanel()}
      Row({space:6}){
       this.miniButton('复制控件','virtualCopyControl',false,true,()=>this.duplicateControl())
       this.miniButton('删除控件','virtualDeleteControl',false,true,()=>this.confirmRemoveControl(),true)
       Blank()
       Text('位置 '+Math.round(this.selectedX*100)+'% / '+Math.round(this.selectedY*100)+'%').fontSize(UiFont.label).fontColor(UiColor.secondary)
      }.width('100%')
     }.width('100%')
    }.scrollable(ScrollDirection.Vertical).scrollBar(BarState.Off).width('100%').constraintSize({minHeight:120,maxHeight:this.mainPage()?210:240})
   }
  }.width('100%').padding(10).backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)
 }
 private selectedKind():string{const c=this.findSelected();return c?c.kind:'';}
 private selectedKindLabel():string{const kind=this.selectedKind();if(kind==='key'){return '单键';}if(kind==='combo'){return '组合键';}if(kind==='mouse'){return '鼠标';}if(kind==='wheel'){return '滚轮';}if(kind==='direction'){return '3D视角';}if(kind==='macro'){return '宏';}if(kind==='function'){return '功能键';}if(kind==='gamepad'){return '手柄键';}if(kind==='folder_list'){return '列表功能夹';}if(kind==='folder_round'){return '轮盘功能夹';}return '控件';}
 private selectedSupportsBinding():boolean{const kind=this.selectedKind();return kind==='key'||kind==='combo'||kind==='mouse';}
 private selectedSupportsLock():boolean{const kind=this.selectedKind();return kind==='key'||kind==='combo'||kind==='mouse'||kind==='gamepad'||kind==='function';}
 private selectedSupportsDrag():boolean{const kind=this.selectedKind();return kind==='key'||kind==='mouse'||kind==='gamepad';}
 @Builder
 private cameraSettings(){
  Column({space:6}){
   Row({space:6}){Text('手动相对视角').fontSize(UiFont.captionSm).fontColor(UiColor.text).layoutWeight(1);Toggle({type:ToggleType.Switch,isOn:this.cameraOn}).accessibilityText('手动相对视角').onChange((value:boolean)=>{this.cameraOn=value;})}.width('100%')
   Row({space:6}){Text('横向').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width(32);Slider({value:this.cameraX,min:0.1,max:5,step:0.1}).accessibilityText('横向灵敏度').width(100).selectedColor(UiColor.primary).onChange((value:number)=>{this.cameraX=value;});Text('纵向').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).width(32);Slider({value:this.cameraY,min:0.1,max:5,step:0.1}).accessibilityText('纵向灵敏度').width(100).selectedColor(UiColor.primary).onChange((value:number)=>{this.cameraY=value;});this.miniButton('应用','virtualCameraApply',true,true,()=>this.applyCamera())}.width('100%')
  }.width('100%').padding(10).backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)
 }
 @Builder
 private editorArea(){
  Column({space:6}){
   this.editorToolbar()
   if(!this.mainPage()){
    Column({space:6}){
     Text('横屏后编辑按键布局').fontSize(UiFont.body).fontColor(UiColor.text).fontWeight(FontWeight.Medium)
     Text('当前为窄窗预览，可继续浏览方案库；横屏后可完整拖放按键。').fontSize(UiFont.captionSm).fontColor(UiColor.secondary).textAlign(TextAlign.Center)
    }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(UiSpace.panel).backgroundColor(UiColor.surface).borderRadius(UiSpace.radius)
   }else{
    this.editorCanvas()
    if(this.showCamera){this.cameraSettings()}
    this.propertiesPanel()
   }
  }.width('100%').layoutWeight(1)
 }
 onBackPress():boolean{if(this.leavingEditor){this.leavingEditor=false;return true;}if(this.tab==='edit'){if(this.isDirty()){this.leavingEditor=true;}else{this.backToLibrary();}return true;}if(this.showCamera){this.showCamera=false;return true;}if(this.moreId){this.moreId='';return true;}return false;}
 build(){
  Column({space:6}){
   this.header()
   if(this.leavingEditor){
    Column({space:10}){
     Text('有未保存的修改').fontSize(UiFont.body).fontWeight(FontWeight.Medium).fontColor(UiColor.text)
     Text('保存后写入本机副本；放弃会丢失本次编辑。').fontSize(UiFont.captionSm).fontColor(UiColor.secondary)
     Row({space:UiSpace.gapSm}){
      this.miniButton('保存','virtualExitSave',true,true,()=>this.saveEditor())
      this.miniButton('放弃修改','virtualExitDiscard',false,true,()=>this.discardEditor(),true)
      this.miniButton('继续编辑','virtualExitContinue',false,true,()=>{this.leavingEditor=false;})
     }.width('100%')
    }.width('100%').padding(UiSpace.panel).backgroundColor(UiColor.surface).borderRadius(UiSpace.radius).layoutWeight(1).justifyContent(FlexAlign.Center)
   }else if(this.tab==='edit'){this.editorArea()}
   else{this.management()}
   if(this.message.length&&this.message!=='选择或导入操控方案'){Text(this.message).fontSize(UiFont.label).fontColor(UiColor.secondary).maxLines(2).width('100%')}
  }.id('virtualPlanRoot').width('100%').height('100%').padding(UiPageScaffold.padding(this.safeTop,this.safeBottom,UiSpace.gap,6,6)).backgroundColor(UiColor.background).justifyContent(FlexAlign.Start).expandSafeArea([SafeAreaType.SYSTEM],[SafeAreaEdge.TOP,SafeAreaEdge.BOTTOM]).onAreaChange((_old:Area,area:Area)=>{this.pageW=Number(area.width);this.pageH=Number(area.height);if(this.pageW<=this.pageH){this.dragId=-1;}})
 }
}
