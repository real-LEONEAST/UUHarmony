import { bundleManager } from '@kit.AbilityKit';
import { deviceInfo, pasteboard } from '@kit.BasicServicesKit';

interface DiagEvent {
  at: number;
  tag: string;
  event: string;
  epoch: number;
  kind: string;
  platform: string;
  platformWire: string;
  version: string;
  build: string;
  httpStatus: number;
  apiCode: number;
  reason: string;
  phase: string;
  sdkCode: number;
}

export interface JoinRequestProfile {
  platform: string;
  platformWire: string;
  version: string;
  build: string;
}

const MAX_EVENTS: number = 80;
const MAX_REPORT_CHARS: number = 16 * 1024;
const REASONS: string[] = ['controller_version_too_low', 'empty_or_missing', 'unrecognized'];

function safeVersion(value: string | undefined): string {
  if (value === undefined || value.length < 5 || value.length > 32) {
    return 'invalid';
  }
  return /^\d{1,4}(\.\d{1,4}){1,3}$/.test(value) ? value : 'invalid';
}

function safeBuild(value: string | undefined): string {
  if (value === undefined || value.length < 1 || value.length > 10) {
    return 'invalid';
  }
  return /^\d{1,10}$/.test(value) ? value : 'invalid';
}

function safeStatus(value: number): number {
  return Number.isInteger(value) && value >= 100 && value <= 599 ? value : 0;
}

function safeCode(value: number): number {
  return Number.isInteger(value) && value >= 0 && value <= 999999 ? value : -1;
}

function safeReason(value: string): string {
  return REASONS.indexOf(value) >= 0 ? value : 'none';
}

export function joinRequestProfile(headers: Record<string, string>): JoinRequestProfile {
  const wire: string | undefined = headers['x-param-plat'];
  const platform: string = wire === '1' ? 'pc' : wire === '2' ? 'mobile' : 'unknown';
  const platformWire: string = wire === '1' || wire === '2' ? wire : 'unknown';
  return {
    platform: platform,
    platformWire: platformWire,
    version: safeVersion(headers['x-param-vn']),
    build: safeBuild(headers['x-param-vc']),
  };
}

export function httpStatusValue(value: Object | undefined): number {
  if (typeof value === 'number') {
    return safeStatus(value);
  }
  if (typeof value === 'string' && /^\d{3}$/.test(value)) {
    return safeStatus(Number(value));
  }
  return 0;
}

function two(n: number): string {
  return n < 10 ? '0' + n : '' + n;
}

function clock(ms: number): string {
  const d = new Date(ms);
  return d.getFullYear() + '-' + two(d.getMonth() + 1) + '-' + two(d.getDate()) + ' ' +
    two(d.getHours()) + ':' + two(d.getMinutes()) + ':' + two(d.getSeconds());
}

export class ConnectionDiagnostics {
  private events: DiagEvent[] = [];
  private began: number = Date.now();

  addJoin(kind: string, headers: Record<string, string>, httpStatus: number, apiCode: number,
    reason: string, attempt: number): void {
    const profile: JoinRequestProfile = joinRequestProfile(headers);
    this.push({
      at: Date.now(),
      tag: 'join',
      event: '',
      epoch: Number.isInteger(attempt) && attempt >= 0 && attempt <= 999999 ? attempt : 0,
      kind: kind === 'assist' ? 'assist' : 'normal',
      platform: profile.platform,
      platformWire: profile.platformWire,
      version: profile.version,
      build: profile.build,
      httpStatus: safeStatus(httpStatus),
      apiCode: safeCode(apiCode),
      reason: safeReason(reason),
      phase: '',
      sdkCode: 0,
    });
  }

  addSocket(epoch: number, event: string, phase: string, sdkCode: number, httpStatus: number): void {
    this.push({
      at: Date.now(),
      tag: 'ws',
      event: event === 'requested' || event === 'upgrade' || event === 'engineio_confirmed' ||
        event === 'first_packet' || event === 'failure' || event === 'closed' ||
        event === 'connect_false' || event === 'connect_reject' ? event : 'unknown',
      epoch: Number.isInteger(epoch) && epoch >= 0 && epoch <= 999999 ? epoch : 0,
      kind: '',
      platform: '',
      platformWire: '',
      version: '',
      build: '',
      httpStatus: safeStatus(httpStatus),
      apiCode: -1,
      reason: 'none',
      phase: phase === 'pre_upgrade' || phase === 'post_upgrade_waiting_engineio' ||
        phase === 'after_engineio' ? phase : 'unknown',
      sdkCode: Number.isInteger(sdkCode) && sdkCode >= -2147483648 && sdkCode <= 2147483647 ? sdkCode : 0,
    });
  }

  addVersionOverride(status: string): void {
    this.push({
      at: Date.now(),
      tag: 'version',
      event: status === 'override' || status === 'invalid_version' || status === 'invalid_build' ?
        status : 'default',
      epoch: 0,
      kind: '',
      platform: '',
      platformWire: '',
      version: '',
      build: '',
      httpStatus: 0,
      apiCode: -1,
      reason: 'none',
      phase: '',
      sdkCode: 0,
    });
  }

  private push(event: DiagEvent): void {
    this.events.push(event);
    if (this.events.length > MAX_EVENTS) {
      this.events.splice(0, this.events.length - MAX_EVENTS);
    }
  }

  clear(): void {
    this.events = [];
    this.began = Date.now();
  }

  count(): number {
    return this.events.length;
  }

  render(appVersion: string, device: string): string {
    const lines: string[] = [];
    lines.push('UUHarmony connection diagnostics (local only)');
    lines.push('generated: ' + clock(Date.now()));
    lines.push('app: ' + appVersion);
    lines.push('device: ' + device);
    lines.push('---');
    lines.push('reason=unrecognized means the current whitelist cannot classify this rejection; it does not rule out a version problem.');
    lines.push('after_engineio requires the Rust signaling core to confirm Engine.IO; a received message alone stays post_upgrade_waiting_engineio.');
    if (this.events.length === 0) {
      lines.push('(no events; reproduce the failure first)');
    }
    for (let i = 0; i < this.events.length; i++) {
      const e: DiagEvent = this.events[i];
      const at: string = ((e.at - this.began) / 1000).toFixed(2) + 's';
      if (e.tag === 'join') {
        lines.push('[' + at + '] join attempt=' + e.epoch + ' kind=' + e.kind +
          ' platform=' + e.platform +
          ' wire=' + e.platformWire + ' version=' + e.version + ' build=' + e.build +
          ' http=' + e.httpStatus + ' code=' + e.apiCode + ' reason=' + e.reason);
      } else if (e.tag === 'version') {
        lines.push('[' + at + '] version override=' + e.event);
      } else {
        lines.push('[' + at + '] ws epoch=' + e.epoch + ' event=' + e.event +
          ' phase=' + e.phase + ' sdk=' + e.sdkCode + ' http=' + e.httpStatus);
      }
    }
    let text: string = lines.join('\n');
    if (text.length > MAX_REPORT_CHARS) {
      text = text.slice(text.length - MAX_REPORT_CHARS);
    }
    return text;
  }

  private async appVersion(): Promise<string> {
    try {
      const info = await bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      return info.versionName + '(' + info.versionCode + ')';
    } catch (err) {
      return 'unknown';
    }
  }

  private deviceLabel(): string {
    try {
      return deviceInfo.osFullName + ' / ' + deviceInfo.deviceType;
    } catch (err) {
      return 'unknown';
    }
  }

  async report(): Promise<string> {
    return this.render(await this.appVersion(), this.deviceLabel());
  }

  async copy(): Promise<boolean> {
    try {
      const text: string = await this.report();
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      await pasteboard.getSystemPasteboard().setData(data);
      return true;
    } catch (err) {
      return false;
    }
  }
}

export const diag: ConnectionDiagnostics = new ConnectionDiagnostics();
