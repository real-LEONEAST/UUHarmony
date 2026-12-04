// SPDX-License-Identifier: GPL-3.0-only
export interface PortMappingOptions { ruleId:number; localPort:number; remoteHost:string; remotePort:number; }

export function mappingRule(id:number, local:string, address:string, remote:string):PortMappingOptions|undefined {
  let host=address.trim();
  if(host.startsWith('[')&&host.endsWith(']')){host=host.slice(1,-1);}
  if(!Number.isInteger(id)||id<1||id>0xffffffff||!host||host.length>255||/[\s\u0000-\u001f\u007f]/.test(host)){return undefined;}
  if(!/^\d{1,5}$/.test(local)||!/^\d{1,5}$/.test(remote)){return undefined;}
  const l=Number(local),r=Number(remote);
  if(l<1||l>65535||r<1||r>65535){return undefined;}
  return {ruleId:id,localPort:l,remoteHost:host,remotePort:r};
}

export function readMappingRule(key:string, prefix:string, raw:string):PortMappingOptions|undefined {
  if(!key.startsWith(prefix)){return undefined;}
  try {
    const v=JSON.parse(raw) as PortMappingOptions;
    if(!v||typeof v.remoteHost!=='string'||typeof v.localPort!=='number'||typeof v.remotePort!=='number'||key!==prefix+v.ruleId){return undefined;}
    return mappingRule(v.ruleId,String(v.localPort),v.remoteHost,String(v.remotePort));
  }catch(_){return undefined;}
}

export function mappingEndpoint(rule:PortMappingOptions):string {
  const host=rule.remoteHost.includes(':')?'['+rule.remoteHost+']':rule.remoteHost;
  return '127.0.0.1:'+rule.localPort+' → '+host+':'+rule.remotePort;
}
