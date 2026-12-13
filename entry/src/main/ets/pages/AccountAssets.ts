// Asset aliases shared with napi_init.cpp. Account 0 keeps the original names so
// an existing single-account login is restored without migration.
export function identityAlias(slot:number):string{return slot===0?'uus3c.identity.v1':'uus3c.identity.v1.a'+slot.toString();}
export function accountAlias(slot:number):string{return slot===0?'uus3c.account.v1':'uus3c.account.v1.a'+slot.toString();}
export function pendingQrAlias(slot:number):string{return slot===0?'uus5.pending_qr.v1':'uus5.pending_qr.v1.a'+slot.toString();}
export function isLegacyAlias(slot:number):boolean{return slot===0;}
