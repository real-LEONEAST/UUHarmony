// SPDX-License-Identifier: GPL-3.0-only
const NAMES:Map<string,string>=new Map<string,string>([
 ['m:1','鼠标左键'],['m:2','鼠标右键'],['m:4','鼠标中键'],['m:8','鼠标侧后'],['m:16','鼠标侧前'],
 ['k:162','Ctrl'],['k:163','右Ctrl'],['k:160','Shift'],['k:161','右Shift'],['k:164','Alt'],['k:165','右Alt'],['k:91','Win'],['k:92','右Win'],
 ['k:27','Esc'],['k:32','空格'],['k:13','回车'],['k:9','Tab'],['k:8','退格'],['k:46','Delete'],['k:33','PageUp'],['k:34','PageDown'],
 ['k:37','左方向'],['k:38','上方向'],['k:39','右方向'],['k:40','下方向'],['k:20','CapsLock'],['k:144','NumLock'],['k:145','ScrollLock'],
 ['k:45','Insert'],['k:36','Home'],['k:35','End'],['k:44','PrintScreen'],['k:93','菜单键'],['k:219','['],['k:221',']'],['k:220','\\'],['k:191','/'],['k:187','='],['k:192','`'],['k:188',','],['k:190','.'],['k:186',';'],['k:222',"'"],['k:189','-'],
 ['k:106','小键盘乘'],['k:107','小键盘加'],['k:109','小键盘减'],['k:110','小键盘点'],['k:111','小键盘除'],
 ['g:4096','手柄A'],['g:8192','手柄B'],['g:16384','手柄X'],['g:32768','手柄Y'],['g:256','手柄LB'],['g:512','手柄RB'],['g:32','手柄Back'],['g:16','手柄Start'],['g:64','手柄LS'],['g:128','手柄RS'],['g:1024','手柄Guide'],
 ['gt:1','手柄LT'],['gt:2','手柄RT'],['g:1','十字上'],['g:2','十字下'],['g:4','十字左'],['g:8','十字右'],
 ['f:quick_zoom','快速缩放'],['f:right_mouse_mode','左键转右键'],['f:keyboard_switch','呼出键盘']
]);
const REVERSE_NAMES:Map<string,string>=new Map<string,string>();
NAMES.forEach((name:string,token:string)=>{
 if(!token.startsWith('f:')){REVERSE_NAMES.set(name.toUpperCase(),token);}
});
function label(token:string):string {
 const named=NAMES.get(token);if(named){return named;}
 if(token==='ga:ls:y:-1'){return '左摇杆上';}if(token==='ga:ls:y:1'){return '左摇杆下';}if(token==='ga:ls:x:-1'){return '左摇杆左';}if(token==='ga:ls:x:1'){return '左摇杆右';}
 if(token==='ga:rs:y:-1'){return '右摇杆上';}if(token==='ga:rs:y:1'){return '右摇杆下';}if(token==='ga:rs:x:-1'){return '右摇杆左';}if(token==='ga:rs:x:1'){return '右摇杆右';}
 if(!token.startsWith('k:')){return '未知';}const key=Number(token.slice(2));
 if(key>=65&&key<=90||key>=48&&key<=57){return String.fromCharCode(key);}
 if(key>=112&&key<=123){return 'F'+(key-111);}
 if(key>=96&&key<=105){return '小键盘'+String(key-96);}
 return '未知';
}
export function formatVirtualBinding(actions:string[]):string{return actions.map(label).join(' + ');}
export function parseVirtualBinding(value:string):string[] {
 const parts=value.split('+').map((v:string)=>v.trim());if(parts.length<1||parts.length>8||parts.some((v:string)=>!v)){return [];}
 const tokens:string[]=[];for(const part of parts){let token='';const upper=part.toUpperCase();
  if(/^[A-Z0-9]$/.test(upper)){token='k:'+upper.charCodeAt(0);}
  else if(/^F([1-9]|1[0-2])$/.test(upper)){token='k:'+(111+Number(upper.slice(1)));}
  else{
   const numpad=/^小键盘([0-9])$/.exec(upper);
   if(numpad){token='k:'+(96+Number(numpad[1]));}
   else{const named=REVERSE_NAMES.get(upper);if(named!==undefined){token=named;}}
  }
  if(!token||tokens.includes(token)){return [];}tokens.push(token);
 }return tokens;
}
