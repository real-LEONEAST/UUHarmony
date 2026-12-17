interface PrivacyImage {url:string;md5?:string;}
interface PrivacyLocale {image?:PrivacyImage;}
interface PrivacyLocales {default?:PrivacyLocale;}
interface PrivacyPreset {preset_id:string;locales?:PrivacyLocales;}
export interface PrivacyData {selected_type?:string;selected_preset_id?:string;selected_image_url?:string;custom_image?:string;preset_config?:PrivacyPreset[];}
export interface PrivacyChoice {key:string;type:string;presetId:string;title:string;url:string;selected:boolean;}
function imageUrl(url:string):string {
  // Official first-party image origins, no local file or arbitrary website previews.
  return url.length<=4096&&/^https:\/\/([a-z0-9-]+\.)?(nosdn\.127\.net|res\.netease\.com|nos\.netease\.com|fp\.ps\.netease\.com)\//.test(url)?url:'';
}

interface PresetSource { id:string; url:string; }
// Public CDN references from GameViewer 4.51. The service can rotate image URLs.
const sources:PresetSource[] = [
  { id: '0', url: 'https://nemu.fp.ps.netease.com/file/6a0ed9d2aef4bac6a27d5e0dScoTfLtg07' },
  { id: '10', url: 'https://nrd-file.fp.ps.netease.com/file/6a9920f506fccdfbe59bb2f6Q0LPGRf407' },
  { id: '14', url: 'https://nrd-file.fp.ps.netease.com/file/6ae9aad0f240c87d4131fbea83uSixvW07' },
  { id: '13', url: 'https://nrd-file.fp.ps.netease.com/file/6a9963723c647c9517bb04c5YLRqRP5d07' },
  { id: '12', url: 'https://nrd-file.fp.ps.netease.com/file/6a9e2ad995bf6fe7c919e208gKpLPa7r07' },
  { id: '1', url: 'https://nemu.fp.ps.netease.com/file/6a0ed9d344bc79618ab7d3bfXWqBIzC807' },
  { id: '2', url: 'https://nemu.fp.ps.netease.com/file/6a0ed9e1996a9a02f972be30jGOGVdp207' },
  { id: '3', url: 'https://nemu.fp.ps.netease.com/file/6a0ed9e2cc25c1b2578edbe4F5Cx7VJh07' },
  { id: '4', url: 'https://nemu.fp.ps.netease.com/file/6a0ed9e208a6f4e9cf1d6893cpkMtJ3P07' },
  { id: '5', url: 'https://nemu.fp.ps.netease.com/file/6a0c225981cae3abce872c5eGWUMtbyt07' },
  { id: '6', url: 'https://nemu.fp.ps.netease.com/file/6a0ed9e56946d26bb83cfc87quxKcAJ607' },
  { id: '7', url: 'https://nemu.fp.ps.netease.com/file/6a0ed9ea7c5972d9f8c8a09f3Q3k4R6Y07' },
  { id: '8', url: 'https://nemu.fp.ps.netease.com/file/6a0ed9f950af287c455bc5067zBvsZNo07' },
  { id: '9', url: 'https://nemu.fp.ps.netease.com/file/6a0ed9faa934b860476f3f2fCGphAQf407' },
  { id: '11', url: 'https://nrd-file.fp.ps.netease.com/file/6a4b8f3e75fadfd0b2b2baae7bKGO4wd07' }
];

function selectedId(data:PrivacyData):string {
  const id=String(data.selected_preset_id??'');
  return data.selected_type==='preset' && sources.some((item:PresetSource)=>item.id===id) ? id : '9';
}

function sourceUrl(data:PrivacyData, source:PresetSource):string {
  if(source.id==='9'){return '';}
  const preset=data.preset_config?.find((item:PrivacyPreset)=>String(item.preset_id)===source.id);
  return imageUrl(preset?.locales?.default?.image?.url??'') || source.url;
}

export function saverImage(data:PrivacyData):string {
  const id=selectedId(data);
  const source=sources.find((item:PresetSource)=>item.id===id);
  return source ? sourceUrl(data,source) : '';
}

export function saverChoices(data:PrivacyData):PrivacyChoice[] {
  const selected=selectedId(data);
  return sources.map((item:PresetSource):PrivacyChoice=>({
    key:item.id,type:'preset',presetId:item.id,title:item.id==='9'?'纯黑（默认）':'隐私屏保 '+item.id,
    url:sourceUrl(data,item),selected:item.id===selected
  }));
}
export function privacyChoices(data:PrivacyData):PrivacyChoice[]{
  const result:PrivacyChoice[]=[];
  for(const item of (data.preset_config||[]).slice(0,24)){
    if(!item.preset_id||item.preset_id.length>128){continue;}
    const image=item.locales?.default?.image;
    result.push({key:item.preset_id,type:'preset',presetId:item.preset_id,title:'隐私壁纸 '+(result.length+1),url:image?imageUrl(image.url):'',selected:data.selected_type==='preset'&&data.selected_preset_id===item.preset_id});
  }
  if(data.custom_image){result.push({key:'custom',type:'custom',presetId:'',title:'电脑已保存的自定义壁纸',url:imageUrl(data.custom_image),selected:data.selected_type==='custom'});}
  if(!result.length&&data.selected_image_url){result.push({key:'current',type:data.selected_type||'preset',presetId:data.selected_preset_id||'',title:'电脑当前隐私壁纸',url:imageUrl(data.selected_image_url),selected:true});}
  return result;
}
