import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { client, AuthView } from './AuthClient';

// Only an already restored account can inherit pre-upgrade local data.
// A fresh sign-in must never claim an earlier user's unlabelled records.
let legacyOwner:string = '';
let initialized:boolean = false;
export function initializeDataOwner(context:common.UIAbilityContext, view:AuthView):void {
  if (initialized || view.state === 'starting' || view.state === 'storage_error') { return; }
  try {
    const store=preferences.getPreferencesSync(context,{name:'uu.local.data.owner'});
    const stored=store.getSync('legacy','');
    if (typeof stored !== 'string') { return; }
    if (stored.length > 0) {
      legacyOwner=stored;
    } else {
      legacyOwner=view.loggedIn && view.wallpaperAccountKey ? view.wallpaperAccountKey : 'unassigned';
      store.putSync('legacy',legacyOwner);
      store.flush().catch(()=>{ legacyOwner=''; });
    }
    initialized=true;
  } catch (_) { legacyOwner=''; }
}

export function activeDataOwner():string {
  const key=client.view.wallpaperAccountKey || '';
  return client.view.loggedIn && /^[a-f0-9]{64}$/.test(key) ? key : '';
}

export function ownsLegacyData(owner:string):boolean {
  return owner.length === 64 && owner === legacyOwner;
}
