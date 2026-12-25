import { TouchMode } from './MobileTouch';
import { usesLocalPointer } from './RemoteInteractionModel';

export function operationsParent(page: string): string {
  switch (page) {
    case 'privacy': return 'security';
    case 'bitrate': case 'resolution': case 'dpi': return 'display';
    case 'hardware': case 'mouse': case 'key_mapping': return 'external';
    case 'apps': case 'power': case 'shortcuts': case 'net': case 'port_mapping': return 'more';
    default: return 'ops';
  }
}

export enum InputModeGroup {
  Mouse = 'mouse',
  Touch = 'touch'
}

export function displayedInputGroup(mode: TouchMode, browsed: InputModeGroup | undefined): InputModeGroup {
  return browsed ?? (usesLocalPointer(mode) ? InputModeGroup.Mouse : InputModeGroup.Touch);
}

export function canChangePanelInput(ready: boolean, watch: boolean, viewOnly: boolean): boolean {
  return ready && !watch && !viewOnly;
}

export function canChoosePanelMode(mode: TouchMode, allowed: boolean, tabletSupport: number, multiMode: boolean): boolean {
  return allowed && (mode !== TouchMode.Tablet || (tabletSupport === 2 && !multiMode));
}

export function tabletModeHint(tabletSupport: number, multiMode: boolean): string {
  if (multiMode) { return '独立窗口模式不支持平板触控。'; }
  if (tabletSupport === 2) { return ''; }
  if (tabletSupport === 0) { return '正在确认远端的平板触控能力。'; }
  if (tabletSupport === 1) { return '远端系统不支持平板触控。'; }
  return '未收到远端平板触控能力信息。';
}

export function supportsPanelMapping(mode: TouchMode): boolean {
  return mode === TouchMode.Direct || mode === TouchMode.Trackpad;
}

export function canTogglePanelMapping(allowed: boolean, enabled: boolean, landscape: boolean,
  planUsable: boolean, mode: TouchMode): boolean {
  return allowed && (enabled || (landscape && planUsable && supportsPanelMapping(mode)));
}

export function showPanelCameraToggle(enabled: boolean, planHasCamera: boolean): boolean {
  return enabled && planHasCamera;
}
