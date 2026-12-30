'use strict';
// Exercise the ArkTS file pump itself. Only the OS and the asynchronous
// native peer are simulated. No device, account, network or real file data.
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const {stripTypeScriptTypes} = require('node:module');
const read = file => fs.readFileSync(path.join(__dirname,'../entry/src/main/ets/pages',file),'utf8')
  .replace(/^import .*$/gm,'').replace(/^export /gm,'');
function slice(file,start,end){
  const code=read(file), a=code.indexOf(start), b=code.indexOf(end,a+1);
  if(a<0||b<0)throw Error(start);
  return code.slice(a,b);
}
function fixture(options={}){
  const sent=[], writes=[], progress=[], closed=[], local=[], published=[];
  const size=options.size??3;
  const ctx={
    JSON,Error,Math,Number,Date,Buffer,ArrayBuffer,Uint8Array,
    setTimeout:f=>queueMicrotask(f),clearInterval(){},setInterval(){throw Error('unscoped timer');},
    deviceInfo:{sdkApiVersion:options.sdk??26}, hilog:{warn(){},info(){}},
    activeDataOwner:()=>'', fileUri:{FileUri:class{constructor(uri){this.name=decodeURIComponent(uri.split('/').at(-1));}},
      getUriFromPath:p=>'file://app'+p},
    fileIo:{OpenMode:{READ_ONLY:1,NOFOLLOW:2,NONBLOCK:4},access:async()=>true,
      open:async(path,mode)=>{local.push({path,mode});return {fd:10};},
      close:async f=>closed.push(f),stat:async()=>({size,isFile:()=>!options.special,isDirectory:()=>true,mtime:0}),
      fsync:async()=>options.beforeCommit?.(),read:async(fd,buffer)=>buffer.byteLength,
      write:async(fd,b)=>b.byteLength},
    filesNative:{createExclusive:()=>20,finishTemporary:(fd,tmp,name)=>{published.push(name);return 'fingerprint';}},
    util:{generateRandomUUID:()=> 'id',TextEncoder:class{encodeInto(t){return Buffer.from(t);}},
      Base64Helper:class{encodeToStringSync(b){return Buffer.from(b).toString('base64');}
        decodeSync(s){return new Uint8Array(Buffer.from(s,'base64'));}}},
    pasteboard:{MIMETYPE_TEXT_URI:'text/uri',MIMETYPE_TEXT_PLAIN:'text/plain',ShareOption:{LOCALDEVICE:1},
      createData:(type,value)=>({type,values:[value],getProperty:()=>({shareOption:2}),
        setProperty(p){this.property=p;},addRecord(t,v){this.values.push(v);}}),
      getSystemPasteboard:()=>({getChangeCount:()=>options.change?.()??1,getData:async()=>options.data,setData:async data=>{if(options.failPublish)throw Error();writes.push(data);}})},
  };
  const api=vm.runInNewContext(stripTypeScriptTypes(
    ['RemoteFilesModel.ts','RemoteFiles.ets','MacDesktopFiles.ets','AdvancedClient.ets'].map(read).join('\n')+
    '\n({MacDesktopTransfer,AdvancedClient,batchNames,droppedFiles,pastedFiles,macFileMessage})'),ctx);
  let state={remoteDownloadPath:options.inbox,state:'idle',task:0,generation:5,entries:[],mode:'',total:0,transferred:0};
  async function send({op,event},stillValid){
    options.beforeSend?.(event);
    if(stillValid&&!stillValid())return '{"error":"session_changed"}';
    sent.push({op,event});
    if(options.busy&&op==='peer_files_status')return JSON.stringify({...state,state:'upload_block',task:38});
    if(op==='peer_files_status')return JSON.stringify(options.status?.(state,event)??state);
    if(op==='peer_files_read')return JSON.stringify({...state,available:true,offset:0,bytes:size,token:19,base64:'YWJj'});
    if(op!=='peer_files_prepare')throw Error('unexpected channel');
    if(event.generation!==state.generation)throw Error('stale generation');
    if(event.op==='list'){
      state={...state,state:'complete',mode:'list',task:state.task+1,generation:state.generation+1,
        directory:options.windows?event.path:'/Users/m/Downloads/',remoteComplete:true,
        entries:[{kind:4,path:options.windows?event.path+'\\a':'/Users/m/Downloads/a',size,name:'a'}]};
      if(options.tcc)state={...state,error:'remote_file_error_4',state:'failed'};
    }
    if(event.op==='upload'||event.op==='download'){
      state={...state,state:'transferring',mode:event.op,task:state.task+1,generation:state.generation+1,
        name:event.name||'a',total:size,transferred:0,remoteComplete:false,
        needUploadChunk:event.op==='upload',downloadAvailable:event.op==='download'};
    }
    if(event.op==='upload_chunk'){
      state={...state,state:'complete',transferred:size,needUploadChunk:false,remoteComplete:true};
    }
    if(event.op==='download_written'){
      state={...state,state:'download_save_ready',transferred:size,remoteComplete:true,downloadAvailable:false};
    }
    if(event.op==='download_saved'){state={...state,state:'complete',localSaved:true};}
    if(event.op==='cancel'){state={...state,state:'canceled'};}
    options.after?.(event);
    return JSON.stringify(state);
  }
  function transfer(batch){
    return new api.MacDesktopTransfer(batch,7,{filesDir:'/app'},options.valid||(()=>true),send,msg=>progress.push(msg),options.windows);
  }
  return {...api,sent,closed,local,writes,progress,published,transfer};
}

function allowed(source,change={},device={},staging=false){
  const key='a'.repeat(64);
  const session='SessionClient.ets';
  const code='new class {'+
    slice(session,'  get ownedMacToolsAllowed()', '  get cursorCaptureEnabled()')+
    slice(session,'  private ownedMacDesktopActive(', '  async macUnlock(')+
    slice(session,'  get desktopFileRevision()', '  private macVirtualForbidden(')+'}()';
  const client={activeSlot:()=>1,view:{loggedIn:true,accountIdentity:'owner',devices:[{key,current:false,fields:{platform:4,status:'CONNECTED'},...device}]}};
  const model=vm.runInNewContext(stripTypeScriptTypes(code),{client});
  Object.assign(model,{macTarget:true,macTools:true,detailOwner:0,selected:key,foreground:true,windowActive:true,busy:true,
    controlOpen:true,controlEcho:true,peerGeneration:3,desktopDevice:key,desktopSlot:1,firstFrame:true,
    filesReady:true,clipboardRevision:7,desktopAccount:'owner'},change);
  return staging?model.desktopDropEligible:!model.macFilesForbidden({op:'peer_files_prepare',event:{desktopSource:source,clipboardRevision:7}});
}
module.exports={fixture,allowed,read,slice};
