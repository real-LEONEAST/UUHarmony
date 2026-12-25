export class PcTitleLayout {compact:boolean=false;showName:boolean=false;dragWidth:number=24;tabsWidth:number=48;}
export function pcTitleLayout(windowWidth:number,buttonInset:number):PcTitleLayout {
  const usable=Math.max(0,windowWidth-Math.max(0,buttonInset)-16);
  const result=new PcTitleLayout();result.compact=usable<420;result.showName=usable>=520;
  // Keep a small draggable blank area, but let the screen tabs take the rest.
  result.dragWidth=usable>=700?64:usable>=480?40:24;
  // Controls, icon/name and all inter-item spacing; usable already excludes
  // padding. Everything left over goes to the multi-monitor tabs.
  const fixed=result.compact?112:232+(result.showName?124:0);
  result.tabsWidth=Math.max(0,usable-fixed-result.dragWidth);
  return result;
}
