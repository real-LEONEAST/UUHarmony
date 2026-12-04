// SPDX-License-Identifier: GPL-3.0-only
import { client } from './AuthClient';
import { deviceCards } from './DeviceListModel';
import { PortMappingOptions, PortMappingStatus, session } from './SessionClient';
import { UiColor } from './UiFoundation';
import { pcHost } from '../pc/PcHostService';

interface PortMappingRoute {
  deviceKey: string;
  deviceName: string;
}

@Entry
@Component
struct PortMapping {
  @State private deviceKey: string = '';
  @State private deviceName: string = '';
  @StorageLink('uuSafeTop') private safeTop: number = 12;
  @StorageLink('uuSafeBottom') private safeBottom: number = 12;

  aboutToAppear(): void {
    const route = this.getUIContext().getRouter().getParams() as PortMappingRoute;
    this.deviceKey = route?.deviceKey || '';
    this.deviceName = route?.deviceName || '';
  }

  onBackPress(): boolean {
    this.getUIContext().getRouter().back();
    return true;
  }

  build() {
    Column({ space: 18 }) {
      Row({ space: 12 }) {
        Button('返回').fontColor(UiColor.primary).backgroundColor(UiColor.surface)
          .onClick(() => { this.getUIContext().getRouter().back(); })
        Text('端口映射').fontSize(24).fontWeight(FontWeight.Bold).fontColor(UiColor.text).layoutWeight(1)
      }.width('100%').constraintSize({ maxWidth: 680 })
      PortMappingPanel({ deviceKey: this.deviceKey, deviceName: this.deviceName }).layoutWeight(1)
    }.width('100%').height('100%').padding({ top: this.safeTop + 12, bottom: this.safeBottom + 12, left: 24, right: 24 })
      .backgroundColor(UiColor.background).expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}

@Component
export struct PortMappingPanel {
  @Prop deviceKey: string = '';
  @Prop deviceName: string = '';
  @Prop borrowed: boolean = false;
  @State private remoteHost: string = '127.0.0.1';
  @State private remotePort: string = '6768';
  @State private localPort: string = '16768';
  @State private status: PortMappingStatus = { state: 'idle', activeConnections: 0, lastError: '' };
  @State private sessionBlocked: boolean = false;
  @State private stopping: boolean = false;
  private account: string = '';
  private visible: boolean = false;
  private attempt: number = 0;
  private ownsMapping: boolean = false;
  private unobserveMapping: () => void = () => {};
  private unobserveSession: () => void = () => {};

  aboutToAppear(): void {
    this.account = client.view.wallpaperAccountKey || '';
    this.visible = true;
    const options = session.mappingOptions;
    if (this.borrowed && options && this.deviceKey === session.selected) {
      this.localPort = String(options.localPort);
      this.remotePort = String(options.remotePort);
      this.remoteHost = options.remoteHost;
    }
    this.unobserveSession = session.monitorState((blocked: boolean) => {
      this.sessionBlocked = this.borrowed ? !session.canReusePortMapping(this.deviceKey) : blocked;
    });
    this.unobserveMapping = session.observePortMapping((status: PortMappingStatus) => { this.status = status; });
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.attempt++;
    this.unobserveMapping();
    this.unobserveSession();
    if (!this.borrowed && this.ownsMapping) { session.stopPortMapping(); }
  }

  private current(run: number): boolean {
    return this.visible && run === this.attempt;
  }

  private active(): boolean {
    return this.status.state === 'connecting' || this.status.state === 'listening';
  }

  private showError(message: string): void {
    this.status = { state: 'error', activeConnections: 0, lastError: message };
  }

  private async start(): Promise<void> {
    if (!this.visible || this.active() || this.stopping || this.sessionBlocked || !pcHost.supported) { return; }
    let host = this.remoteHost.trim();
    if (host.startsWith('[') && host.endsWith(']')) { host = host.slice(1, -1); }
    if (!host || /\s/.test(host)) { this.showError('请输入远端 IP 地址或主机名。'); return; }
    const local = Number(this.localPort);
    const remote = Number(this.remotePort);
    if (!/^\d{1,5}$/.test(this.localPort) || !/^\d{1,5}$/.test(this.remotePort) ||
      local < 1 || local > 65535 || remote < 1 || remote > 65535) {
      this.showError('端口必须为 1 至 65535 的整数。');
      return;
    }
    const options: PortMappingOptions = { localPort: local, remoteHost: host, remotePort: remote };
    this.status = { state: 'connecting', activeConnections: 0, lastError: '' };
    const run = ++this.attempt;
    try {
      if (this.borrowed) {
        if (!session.canReusePortMapping(this.deviceKey) || client.view.wallpaperAccountKey !== this.account ||
          !await session.joinPortMappingConfirmed(this.deviceKey, options)) {
          if (this.current(run)) { this.showError('当前远控会话暂时无法启动端口映射。'); }
        }
        return;
      }
      const refreshed = await client.refreshDevices(true);
      if (!this.current(run)) { return; }
      const card = deviceCards(client.view.devices, false).find((row) =>
        row.key === this.deviceKey && row.name === this.deviceName && row.connectable && row.platformLabel === 'Windows');
      if (!refreshed || !card || !client.view.loggedIn || client.view.wallpaperAccountKey !== this.account) {
        this.showError('无法确认目标 Windows 设备在线。');
        return;
      }
      const selected = !pcHost.blocksOutgoing && await session.select(card.key, card.name, () => this.current(run));
      if (!this.current(run)) { return; }
      if (!selected || pcHost.blocksOutgoing) { this.showError('设备暂时无法连接。'); return; }
      this.ownsMapping = true;
      if (!await session.joinPortMappingConfirmed(card.key, options) && this.current(run)) {
        this.ownsMapping = false;
        this.showError('此设备或当前会话暂时无法启动端口映射。');
      }
    } catch (_) {
      if (this.current(run)) { this.showError('端口映射启动失败。'); }
    }
  }

  private async stop(): Promise<void> {
    if (this.stopping) { return; }
    this.stopping = true;
    this.attempt++;
    try {
      if (this.ownsMapping || this.borrowed) {
        await session.stopPortMapping();
      } else {
        this.status = { state: 'idle', activeConnections: 0, lastError: this.status.lastError };
      }
      this.ownsMapping = false;
    } finally {
      this.stopping = false;
    }
  }

  private statusText(): string {
    switch (this.status.state) {
      case 'connecting': return '连接中';
      case 'listening': return '监听中';
      case 'error': return '已出错';
      default: return '未启动';
    }
  }

  private endpoint(): string {
    const host = this.remoteHost.trim();
    const remote = host.includes(':') && !host.startsWith('[') ? '[' + host + ']' : host;
    return '127.0.0.1:' + Number(this.localPort) + ' → 远端 ' + remote + ':' + Number(this.remotePort);
  }

  build() {
  Scroll() {
    Column({ space: 16 }) {
      Text(this.deviceName).fontSize(16).fontColor(UiColor.secondary).width('100%')
      Column({ space: 8 }) {
        Text('远端地址').fontSize(14).fontColor(UiColor.text).width('100%')
        TextInput({ text: this.remoteHost, placeholder: '127.0.0.1' }).id('portMappingRemoteHost')
          .height(44).fontColor(UiColor.text).backgroundColor(UiColor.surface).maxLength(255)
          .enabled(!this.active() && !this.stopping).onChange((value: string) => { this.remoteHost = value; })
        Row({ space: 12 }) {
          Column({ space: 8 }) {
            Text('远端端口').fontSize(14).fontColor(UiColor.text).width('100%')
            TextInput({ text: this.remotePort, placeholder: '6768' }).id('portMappingRemotePort')
              .height(44).type(InputType.Number).fontColor(UiColor.text).backgroundColor(UiColor.surface).maxLength(5)
              .enabled(!this.active() && !this.stopping).onChange((value: string) => { this.remotePort = value; })
          }.layoutWeight(1)
          Column({ space: 8 }) {
            Text('本地端口').fontSize(14).fontColor(UiColor.text).width('100%')
            TextInput({ text: this.localPort, placeholder: '16768' }).id('portMappingLocalPort')
              .height(44).type(InputType.Number).fontColor(UiColor.text).backgroundColor(UiColor.surface).maxLength(5)
              .enabled(!this.active() && !this.stopping).onChange((value: string) => { this.localPort = value; })
          }.layoutWeight(1)
        }.width('100%')
      }.width('100%')
      Row({ space: 12 }) {
        Button('启动映射').id('startPortMapping').height(44).layoutWeight(1)
          .backgroundColor(UiColor.primary).fontColor(UiColor.onPrimary)
          .enabled(!this.sessionBlocked && !this.active() && !this.stopping).onClick(() => this.start())
        Button(this.stopping ? '正在停止…' : '停止映射').id('stopPortMapping').height(44).layoutWeight(1)
          .backgroundColor(UiColor.primarySoft).fontColor(UiColor.primary)
          .enabled(this.active() && !this.stopping).onClick(() => this.stop())
      }.width('100%')
      Column({ space: 8 }) {
        Text(this.statusText()).fontSize(18).fontWeight(FontWeight.Medium)
          .fontColor(this.status.state === 'error' ? UiColor.error :
            this.status.state === 'listening' ? UiColor.success : UiColor.text).width('100%')
        if (this.status.state === 'listening') {
          Text(this.endpoint()).fontSize(15).fontColor(UiColor.text).wordBreak(WordBreak.BREAK_ALL).width('100%')
        }
        Text('活跃连接数 ' + this.status.activeConnections).fontSize(14).fontColor(UiColor.secondary).width('100%')
        if (this.status.bytesSent !== undefined && this.status.bytesReceived !== undefined) {
          Text('发送 ' + this.status.bytesSent + ' B · 接收 ' + this.status.bytesReceived + ' B')
            .fontSize(13).fontColor(UiColor.secondary).width('100%')
        }
        if (this.status.lastError) {
          Text('最近错误').fontSize(13).fontColor(UiColor.secondary).width('100%')
          Text(this.status.lastError).fontSize(14).fontColor(UiColor.error).wordBreak(WordBreak.BREAK_ALL)
            .copyOption(CopyOptions.LocalDevice).width('100%')
        }
      }.width('100%').padding(16).borderRadius(16).backgroundColor(UiColor.surface)
    }.width('100%').constraintSize({ maxWidth: 680 })
    }.width('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }
}
