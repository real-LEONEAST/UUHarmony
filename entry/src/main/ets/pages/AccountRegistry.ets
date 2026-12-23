import { client, AuthView } from './AuthClient';
import { accountMeta } from './AccountMeta';
import { duplicateAccountSlot } from './MultiAccountModel';

class AccountRegistry {
  slotCount():number{return client.slotCount();}
  views():AuthView[]{const out:AuthView[]=[];for(let slot:number=0;slot<client.slotCount();slot++){out.push(client.viewSlot(slot));}return out;}
  loggedSlots():number[]{return client.loggedSlots();}
  accountKey(slot:number):string{const view=client.viewSlot(slot);return view.accountIdentity||view.wallpaperAccountKey||'';}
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
        if(!view.loggedIn&&!item.busy&&!view.pending&&view.state!=='storage_error'){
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
    if(other>=0){return 'duplicate';}
    accountMeta.normalizeSelection(this.loggedSlots());
    return 'ok';
  }
  async logout(slot:number):Promise<void>{
    await client.slotClient(slot).logout();
    if(client.viewSlot(slot).state==='storage_error'){return;}
    accountMeta.clear(slot);
    const remaining=this.loggedSlots().filter((item:number)=>item!==slot);
    accountMeta.normalizeSelection(remaining);
    if(client.activeSlot()===slot){client.activate(remaining.length>0?remaining[0]:0);}
  }
  async resetLocalLogin(slot:number):Promise<void>{
    await client.slotClient(slot).resetLocalLogin();
    accountMeta.clear(slot);
    if(client.activeSlot()===slot){client.activate(slot);}
  }
  activateDefault():void{
    const logged=this.loggedSlots();
    accountMeta.normalizeSelection(logged);
    const slot=accountMeta.selectedSlot();
    if(client.viewSlot(slot).loggedIn){client.activate(slot);return;}
    if(logged.length>0){client.activate(logged[0]);}
  }
}
export const accounts:AccountRegistry=new AccountRegistry();
