// Presets defined by CaptureSetting field 1; intermediate refresh rates are not presets.
export const FPS_TIERS:number[] = [30,60,90,144];
export function selectableFps(decoder:number, remote:number|null):number {
  const limit=Math.min(decoder>0?decoder:30, remote??Infinity);
  return FPS_TIERS.reduce((best:number,fps:number)=>fps<=limit?fps:best,0);
}
