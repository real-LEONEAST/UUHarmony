import { PrivacyData, PrivacyChoice, privacyChoices, saverChoices } from './PrivacyPresets';
import { http } from '@kit.NetworkKit';
import { session } from './SessionClient';

export { PrivacyChoice, privacyChoices } from './PrivacyPresets';
interface SignedRequest {url:string;method:string;headers:Record<string,string>;body:string;}
interface Envelope {request?:SignedRequest;error?:string;}
interface ApiReply {code:number;data?:PrivacyData;}
export interface PrivacyWallpaperResult {choices:PrivacyChoice[];message:string;}

export async function privacyWallpaperApi(action:string,choice?:PrivacyChoice):Promise<PrivacyWallpaperResult>{
  const generation=session.generation;const key=session.selected;
  const raw=await session.privacyWallpaperRequest(action,choice?.type||'',choice?.presetId||'');
  const envelope=JSON.parse(raw) as Envelope;
  if(!envelope.request||envelope.error){return {choices:[],message:'当前连接无法读取这台电脑的隐私壁纸'};}
  const request=envelope.request;const task=http.createHttp();
  try{
    if(generation!==session.generation||key!==session.selected||!session.windowsUnlockAllowed()){return {choices:[],message:'连接已变化，请重新打开防窥设置'};}
    const options:http.HttpRequestOptions={method:request.method==='PUT'?http.RequestMethod.PUT:http.RequestMethod.GET,header:request.headers,connectTimeout:10000,readTimeout:12000,expectDataType:http.HttpDataType.STRING,usingCache:false};
    if(request.body){options.extraData=request.body;}
    const response=await task.request(request.url,options);
    if(generation!==session.generation||key!==session.selected||!session.windowsUnlockAllowed()){return {choices:[],message:'连接已变化，请重新打开防窥设置'};}
    if(response.responseCode!==200||typeof response.result!=='string'||response.result.length>1048576){return {choices:[],message:'隐私壁纸请求未完成，请重试'};}
    const result=JSON.parse(response.result) as ApiReply;
    if(result.code!==0){return {choices:[],message:'电脑隐私壁纸暂不可用，请重试'};}
    return {choices:session.harmonyDesktop?saverChoices(result.data??{}):result.data?privacyChoices(result.data):[],message:action==='select'?'壁纸设置已保存，正在通知电脑更新':'请选择电脑防窥时显示的壁纸'};
  }catch(_){return {choices:[],message:'读取隐私壁纸失败，请重试'};}
  finally{task.destroy();request.headers={};request.body='';}
}
