import { client, AuthView } from './AuthClient';
import { accountMeta } from './AccountMeta';
import { duplicateAccountSlot } from './MultiAccountModel';

class AccountRegistry {
  slotCount():number{return client.slotCount();}
  views():AuthView[]{const out:AuthView[]=[];for(let slot:number=0;slot<client.slotCount();slot++){out.push(client.viewSlot(slot));}return out;}
  loggedSlots():number[]{return client.loggedSlots();}
  accountKey(slot:number):string{return client.viewSlot(slot).wallpaperAccountKey||'';}
  monitor(fn:()=>void):()=>void{
    const stop=client.monitorSlots(()=>{fn();});
    fn();
    return stop;
  }
  private allocating:boolean=false;
  async allocateLoginSlot():Promise<number>{
    if(this.allocating){return -1;}
    this.allocating=true;
    try{
      for(let slot=0;slot<client.slotCount();slot++){
        const item=client.slotClient(slot);
        const view=item.view;
        if(!view.loggedIn&&!item.busy&&!view.pending&&view.state!=='expired'&&view.state!=='storage_error'){
          return slot;
        }
      }
      const next=client.slotCount();
      if(!await accountMeta.reserveSlot(next)){return -1;}
      client.restoreSlots(next+1);
      return next;
    }finally{this.allocating=false;}
  }
  async bootAll():Promise<void>{
    for(let slot:number=0;slot<client.slotCount();slot++){
      try{await client.bootSlot(slot);}catch(_){}
    }
  }
  async refresh(slot:number,force:boolean=false):Promise<boolean>{return client.slotClient(slot).refreshDevices(force);}
  async completeLogin(slot:number):Promise<string>{
    const other=duplicateAccountSlot(slot,this.views());
    if(other>=0){
      await client.slotClient(slot).logout();
      return 'duplicate';
    }
    return 'ok';
  }
  async logout(slot:number):Promise<void>{
    await client.slotClient(slot).logout();
    if(client.viewSlot(slot).state==='storage_error'){return;}
    accountMeta.clear(slot);
    const remaining=this.loggedSlots().filter((item:number)=>item!==slot);
    if(accountMeta.defaultSlot()===slot){accountMeta.setDefaultSlot(remaining.length>0?remaining[0]:0);}
    const preferred=accountMeta.selectedSlot();
    const next=remaining.includes(preferred)?preferred:remaining.length>0?remaining[0]:0;
    if(preferred===slot){accountMeta.rememberSelection(next);}
    if(client.activeSlot()===slot){client.activate(next);}
  }
  activateDefault():void{
    const slot=accountMeta.selectedSlot();
    if(client.viewSlot(slot).loggedIn){client.activate(slot);return;}
    const logged=this.loggedSlots();
    if(logged.length>0){client.activate(logged[0]);}
  }
}
export const accounts:AccountRegistry=new AccountRegistry();
