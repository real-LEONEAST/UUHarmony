import { UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { pcPrivacy } from '../pc/PcPrivacy';

export default class PrivacyAbility extends UIAbility {
  private lease: number = -1;
  onCreate(want: Want): void {
    const lease = want.parameters?.lease;
    if (typeof lease === 'number') { this.lease = lease; }
  }
  onWindowStageCreate(stage: window.WindowStage): void {
    pcPrivacy.open(this.lease, this.context, stage).catch(() => pcPrivacy.destroyed(this.lease));
  }
  onWindowStageDestroy(): void { pcPrivacy.destroyed(this.lease); }
}
