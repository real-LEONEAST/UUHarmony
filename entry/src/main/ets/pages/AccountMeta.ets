import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

// Non-secret account presentation data only. Credentials live in system Asset.
class AccountMetaStore {
  private store:preferences.Preferences|undefined=undefined;
  private owners:string[]=[];
  private allocated:string[]=['0','1'];
  private notes:string[]=[];
  private collapsed:boolean[]=[];
  private defaultIndex:number=0;
  private selectedIndex:number=0;
  private defaultListeners:Set<()=>void>=new Set();
  observeDefault(fn:()=>void):()=>void{
    this.defaultListeners.add(fn);
    return ()=>{this.defaultListeners.delete(fn);};
  }
  selectedSlot():number{return this.selectedIndex;}
  rememberSelection(slot:number):void{
    const next=slot;
    if(next===this.selectedIndex){return;}
    this.selectedIndex=next;
    this.persist('selectedSlot',next);
  }
  normalizeSelection(logged:number[]):void{
    if(!logged.includes(this.defaultIndex)){this.setDefaultSlot(logged.length>0?logged[0]:0);}
    if(!logged.includes(this.selectedIndex)){this.rememberSelection(logged.length>0?logged[0]:0);}
  }
  private filterAll:boolean=true;
  attach(context:common.UIAbilityContext):void{
    if(this.store){return;}
    try{
      const store=preferences.getPreferencesSync(context,{name:'uu.accounts.meta'});

      // Always probe the two legacy Asset namespaces, including upgrades without metadata.
      const ids=store.getSync('allocatedSlots','0,1');
      if(typeof ids!=='string'){return;}
      const list=ids.split(',');
      if(list.length<2||list.some((value:string,index:number)=>value!==index.toString())){return;}
      this.allocated=list;
      const chosen=store.getSync('defaultSlot',0);
      this.defaultIndex=typeof chosen==='number'&&Number.isInteger(chosen)&&chosen>=0&&chosen<list.length?chosen:0;
      const selected=store.getSync('selectedSlot',this.defaultIndex);
      this.selectedIndex=typeof selected==='number'&&Number.isInteger(selected)&&selected>=0&&selected<list.length?selected:this.defaultIndex;
      this.filterAll=store.getSync('filterAllAccounts',true)!==false;
      this.store=store;
    }catch(_){}
  }
  slotCount():number{return this.allocated.length;}
  async reserveSlot(slot:number):Promise<boolean>{
    const store=this.store;
    if(!store||slot!==this.allocated.length){return false;}
    const next=this.allocated.concat([slot.toString()]);
    try{
      store.putSync('allocatedSlots',next.join(','));
      await store.flush();
      this.allocated=next;
      return true;
    }catch(_){return false;}
  }
  private persist(key:string,value:string|number|boolean):void{
    const store=this.store;
    if(!store){return;}
    try{store.putSync(key,value);store.flush().catch(()=>{});}catch(_){}
  }
  bind(slot:number,owner:string,legacyOwner:string=''):void {
    if(this.owners[slot]===owner){return;}
    this.owners[slot]=owner;
    this.notes[slot]='';
    this.collapsed[slot]=false;
    if(!owner||!this.store){return;}
    try {
      const missing='\u0000missing';
      let note=this.store.getSync('note.'+owner,missing);
      const previous=legacyOwner&&legacyOwner!==owner?legacyOwner:'';
      if(note===missing&&previous){
        const legacy=this.store.getSync('note.'+previous,missing);
        if(legacy!==missing&&typeof legacy==='string'){
          note=legacy;
          this.persist('note.'+owner,legacy.slice(0,96));
        }else{note='';}
      }else if(note===missing){note='';}
      this.notes[slot]=typeof note==='string'?note.slice(0,96):'';
      this.collapsed[slot]=this.store.getSync('offlineCollapsed.'+owner,false)===true;
    } catch (_) {}
  }
  note(slot:number):string{return this.notes[slot]||'';}
  setNote(slot:number,value:string):void{
    const index=slot;
    const clean=value.trim().slice(0,96);
    this.notes[index]=clean;
    this.persist('note.'+this.owners[index],clean);
  }
  offlineCollapsed(slot:number):boolean{return this.collapsed[slot]===true;}
  setOfflineCollapsed(slot:number,value:boolean):void{
    const index=slot;
    this.collapsed[index]=value;
    this.persist('offlineCollapsed.'+this.owners[index],value);
  }
  defaultSlot():number{return this.defaultIndex;}
  setDefaultSlot(slot:number):void{
    const next=slot;
    if(this.defaultIndex===next){return;}
    this.defaultIndex=next;
    this.persist('defaultSlot',this.defaultIndex);
    this.defaultListeners.forEach((fn:()=>void)=>{fn();});
  }
  // Display-only preference: whether "我的设备" lists every signed-in account or
  // just the active one. It never affects sessions or background refreshes.
  filterAllAccounts():boolean{return this.filterAll;}
  setFilterAllAccounts(value:boolean):void{
    this.filterAll=value;
    this.persist('filterAllAccounts',value);
  }
  clear(slot:number):void{
    const index=slot;
    this.collapsed[index]=false;
    this.persist('offlineCollapsed.'+this.owners[index],false);
    this.notes[index]='';
    this.owners[index]='';
  }
}
export const accountMeta:AccountMetaStore=new AccountMetaStore();
