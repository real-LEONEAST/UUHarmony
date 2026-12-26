import { common } from '@kit.AbilityKit';
import { TransferRecord, hasReceivedFile, importLegacyHistory, readTransferHistory, removeTransferRecord } from '../pc/PcTransferHistory';
import { transferFolderLabel } from '../pc/PcTransferLocations';
import { UiColor, UiSpace, UiFont, UiPageHeader } from './UiFoundation';
import { UiDialogOptions, UiThemeDialog } from './UiThemeDialog';
import { client } from './AuthClient';
import { activeDataOwner } from './AccountDataScope';

@Component
export struct PcTransferHistory {
  onClose: () => void = () => {};
  @State private records: TransferRecord[] = [];
  @State private selected: string[] = [];
  @State private query: string = '';
  @State private busy: boolean = false;
  @State private message: string = '';
  private dialogOptions: UiDialogOptions = { title: '', message: '', buttons: [] };
  private dialog: CustomDialogController = new CustomDialogController({
    builder: UiThemeDialog({ options: this.dialogOptions }), customStyle: true, maskColor: UiColor.scrim,
    cancel: () => this.resetClear()
  });
  private pendingClear: TransferRecord[] | undefined = undefined;
  private context: common.UIAbilityContext | undefined = undefined;
  private stopMonitoring:()=>void=()=>{};
  private owner:string='';
  private revision:number=0;

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.stopMonitoring=client.monitor(()=>{
      const current=activeDataOwner();
      if(current===this.owner){return;}
      this.owner=current;
      this.revision++;
      this.dismissClear();
      this.records=[];this.selected=[];this.message='';this.query='';
      if(current){this.refresh();}
    });
  }
  aboutToDisappear():void { this.stopMonitoring();this.revision++;this.owner='';this.records=[];this.selected=[];this.dismissClear(); }
  private async refresh(): Promise<void> {
    if (!this.context || !this.owner) { return; }
    const run=++this.revision;
    await importLegacyHistory(this.context).catch(()=>{if(run===this.revision){this.message='部分旧收件记录未导入，可刷新重试。';}});
    if(run!==this.revision){return;}
    const rows = await readTransferHistory(this.context).catch(() => {
      if(run===this.revision){this.message = '传输历史暂时无法读取。';}
      return this.records;
    });
    if(run!==this.revision){return;}
    this.records=rows;
    this.selected = this.selected.filter((id: string) => this.records.some((item: TransferRecord) => item.id === id));
  }
  private visibleRecords(): TransferRecord[] {
    const query = this.query.trim().toLowerCase();
    return query ? this.records.filter((item: TransferRecord) => item.name.toLowerCase().includes(query)) : this.records;
  }
  private toggle(id: string, checked: boolean): void {
    this.selected = checked ? Array.from(new Set<string>([...this.selected, id])) :
      this.selected.filter((value: string) => value !== id);
  }
  private resetClear(): void {
    this.pendingClear = undefined;
    this.dialogOptions = { title: '', message: '', buttons: [] };
  }
  private dismissClear(): void {
    if (!this.pendingClear) { return; }
    this.resetClear();
    this.dialog.close();
  }
  private ask(records: TransferRecord[]): void {
    if (this.busy || this.pendingClear || !this.owner || records.length === 0) { return; }
    this.pendingClear = records;
    this.dialogOptions = {
      title: '清除 ' + records.length + ' 条传输记录？',
      message: '同时删除仅适用于记录中仍可核对的本机收件。已发送的源文件和远端文件会保留。',
      buttons: [
        { tone: 'cancel', value: '取消', action: () => this.resetClear() },
        { tone: 'primary', value: '仅清除记录', action: () => { this.clear(records, false); } },
        { tone: 'danger', value: '同时删除本机收件',
          enabled: records.some((item: TransferRecord) => hasReceivedFile(item)),
          action: () => { this.clear(records, true); } }
      ]
    };
    this.dialog.open();
  }
  private async clear(records: TransferRecord[], removeFiles: boolean): Promise<void> {
    const context = this.context;
    if (!context || this.busy || this.pendingClear !== records) { return; }
    const owner = this.owner;
    this.resetClear();
    this.busy = true;
    let cleared = 0;
    try {
      for (const record of records) {
        if (this.owner !== owner) { return; }
        if (await removeTransferRecord(context, record, removeFiles)) { cleared++; }
      }
      if (this.owner !== owner) { return; }
      await this.refresh();
      if (this.owner !== owner) { return; }
      this.message = cleared === records.length ? '已清除 ' + cleared + ' 条记录。' :
        '已清除 ' + cleared + ' 条。其余文件已变化或目录无法访问，记录已保留。';
    } finally { this.busy = false; }
  }
  build() {
    Column({space: UiSpace.gap}) {
      Row({space: 10}) {
        UiPageHeader({title: '传输历史', backEnabled: !this.busy, onBack: this.onClose}).layoutWeight(1)
        Button('刷新').accessibilityText('刷新传输历史').enabled(!this.busy).onClick(() => { this.refresh(); })
      }.width('100%')
      Row({space: 10}) {
        Search({value: this.query, placeholder: '搜索文件名'}).accessibilityText('搜索文件名').layoutWeight(1).onChange((value: string) => { this.query = value; })
        Button('选择当前结果').accessibilityText('选择当前全部搜索结果').enabled(!this.busy && this.visibleRecords().length > 0)
          .onClick(() => { this.selected = this.visibleRecords().map((item: TransferRecord) => item.id); })
        Button('清除所选 ' + this.selected.length).accessibilityText('清除所选的 ' + this.selected.length + ' 条传输记录').fontColor(UiColor.error).backgroundColor(UiColor.errorSoft)
          .enabled(!this.busy && this.selected.length > 0)
          .onClick(() => { this.ask(this.records.filter((item: TransferRecord) => this.selected.includes(item.id))); })
      }.width('100%')
      if (this.message) { Text(this.message).width('100%').fontSize(UiFont.caption).fontColor(UiColor.secondary) }
      if (this.visibleRecords().length === 0) {
        Text('暂无匹配的传输记录').width('100%').padding(UiSpace.card).fontColor(UiColor.secondary)
      }
      List({space: 4}) {
        ForEach(this.visibleRecords(), (item: TransferRecord) => {
          ListItem() {
            Row({space: 10}) {
              Checkbox().select(this.selected.includes(item.id)).accessibilityText('选择 ' + item.name)
                .enabled(!this.busy).onChange((checked: boolean) => { this.toggle(item.id, checked); })
              Column({space: 4}) {
                Text(item.name).fontSize(UiFont.body).fontColor(UiColor.text).width('100%').maxLines(1)
                  .textOverflow({overflow: TextOverflow.Ellipsis})
                Text((item.direction === 'receive' ? '接收' : '发送') + (item.state === 'complete' ? '完成' : '失败') +
                  ' · ' + new Date(item.time).toLocaleString() + ' · ' + item.size + ' B')
                  .fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%')
                if (item.root) {
                  Text((item.id.startsWith('legacy-')?'旧收件目录':transferFolderLabel(item.root)) + (item.branch.length ? '/' + item.branch.join('/') : ''))
                    .fontSize(UiFont.caption).fontColor(UiColor.secondary).width('100%').maxLines(1)
                    .textOverflow({overflow: TextOverflow.Ellipsis})
                }
              }.layoutWeight(1)
              Button('清除').accessibilityText('清除传输记录，' + item.name).fontColor(UiColor.error).backgroundColor(UiColor.errorSoft).enabled(!this.busy).onClick(() => { this.ask([item]); })
            }.width('100%').padding(10).borderRadius(UiSpace.radius).backgroundColor(UiColor.surface)
          }
        }, (item: TransferRecord) => item.id)
      }.layoutWeight(1).width('100%').scrollBar(BarState.Off)
    }.padding(UiSpace.panel).width('100%').height('100%').backgroundColor(UiColor.background)
  }
}

@Entry
@Component
struct TransferHistoryPage {
  build() {
    Column() { PcTransferHistory({onClose: () => { this.getUIContext().getRouter().back(); }}) }
      .width('100%').height('100%')
  }
}
