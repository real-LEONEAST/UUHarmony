# 触控板接线与验证

`TrackpadGestures.ts` 持有 `MobileTouch`，跟踪画布有效触点和每笔已确认的手势。`onAction` 输出原有 `TouchAction`，`onView` 输出原有 `TouchView`。接入的 `TrackpadWheel` 单独持有触控板滚轮的发送队列。`TrackpadDiagnostics.ets` 的 `logTrackpadObservation` 以 HiLog 标签 `UUTrackpad` 记录计数和枚举，三指、四指方向以 `candidate` 字段供观测。

## RemoteDesktop 接线

1. 用 `new TrackpadGestures((a: TouchAction) => this.touchAction(a), onView, logTrackpadObservation, wheel)` 创建页面实例，`this.touch` 引用 `this.trackpad.touch`。第四参接入 `new TrackpadWheel(() => { this.virtualAnchor(); return this.mobile.flush(); }, (events: RemoteInput[]) => this.dispatchOwned('mobile', events))`，让确认滚动时先提交一次光标锚点，滚轮经独立队列提交到原有会话。其余触摸沿用 `touchAction`，页面继续管理输入权限、光标、本地视图和按键，沿用几何、模式、速度和 `tick` 调用。
2. 在 `handleTouch` 的相机和覆盖层分流后，将 `TouchMode.Trackpad && !this.viewOnly` 的触摸交给 `trackpad.handle(kind, active, changed, now, enabled)`。`active` 是本事件后的全部画布有效触点，`changed` 在 Down 时是新按下触点，在 Up 时是本次抬起触点，Move 可传空数组。按同一口径排除虚拟按键、虚拟鼠标和相机所拥有的触点。在所有权更新前保留这些排除项，Up 从 `active` 剔除本次抬起项，再传 `changed`。保留已有的画布焦点、光标显示和移动所有权处理。
3. 用页面输入门控向 `enabled` 传值。操作菜单、画质、工具、显示器、键盘、终端、观看、失焦或会话不可输入时关闭。进入这些状态时立即走 `clearLocal` 清理，触控板收到的新一笔 Down 必须包含完整的新触点集。`this.viewOnly` 的本地缩放仍直接走 `this.touch.handle`，其它模式沿用各自入口。
4. 在 `handleTouch` 的 Cancel 分支先对触控板调用 `trackpad.cancel(TrackpadEnd.PlatformCancel)`，再走 `safeReset` 和原平板清理。在 `clearLocal` 开头用 `trackpad.cancel()` 代替原 `touch.cancel()`，丢弃触控板滚轮的待发量，让仍持有的拖动先走现有抬键回调，再重置发送所有权和 `MobileInput`。菜单等状态也可指定 `TrackpadEnd.InputGate`。保留现有 `session.releaseInputs()`，用于清空远端按键与会话队列。

同一对有效触点的中心从双指齐备时的位置移动至少 8 vp，即按 `MobileTouch` 的原阈值确认滚动。确认后手指按着即可滚动，同向位移沿用 16 ms 合并，任一轴反向时先提交上一方向，正常抬手提交最后一个已确认的待发批次。确认前加指会放弃双指点按和位移，只评估三指、四指候选。确认后加指会停止滚动并丢弃未提交会话的滚轮，等这一笔全部抬手。该笔只有 `scroll` 结果。取消或关闭输入门控也丢弃待发滚轮。已开始的一指拖动当场抬键。

`event=contacts` 表示有效触点数变化，末行用 `up`、`platform_cancel`、`input_gate`、`reset` 或 `contact_sequence` 表示结束情形。`contacts` 是该行的有效触点数，`peak` 是本笔最大值。末行 `action` 记录客户端确认的点按、拖动或滚轮，普通指针移动沿用原路径。日志字段只含页内手势序号、计数和枚举。

Mate 80 运行 1.1.10 时，六个方向均在真手测试中完整到达应用。自 1.1.11 起，在设备列表已识别的自有 Windows 会话中，触控板完整抬手且该笔没有其他输入动作时，页面发出一次快捷键。`shortcut` 日志的 `queued` 表示客户端接收该批按放。仅观看、面板、手势取消和已确认的双指滚动均不会发出快捷键。

## 离线复验

```powershell
node --test scripts/test-trackpad-gestures.cjs scripts/test-touch-pointer.cjs
```

用例覆盖一指和双指基线、按住双指往返时的发送顺序、滚动确认前后加指、抬指途中取消、门控、断续事件、六个候选和日志字段。候选取三指或四指首次齐备到第一次抬指间的同向位移，观测阈值为平均 48 vp、主轴位移至少为副轴的 1.5 倍、每指沿主轴至少 24 vp。

## Mate 80 真手最短取证

遵循主工程验签、同签覆盖和登录复核流程。连接用户授权的 Windows 同一副屏，在空白事件窗口记录移动、按下/释放及滚轮。准备两个可切换的空白窗口和两张已有的虚拟桌面，HiLog 只采集 `UUTrackpad` 标签。收起工具面板，从远控画布中央开始，每笔完全抬手后再做下一笔。

1. 先做一指移动、轻点、静止长按后抬起、长按后拖动，接着双指轻点，并保持两指按着向上滚再向下滚。核对点击各一组、拖动结束有抬键、抬手前收到两个方向的滚轮且顺序一致。
2. 按下表各做一次，分别记录鸿蒙有何可见响应、客户端日志和 Windows 结果。1.1.10 只记录候选。1.1.11 在 Windows 会话启用下表动作，实际执行用副屏窗口与虚拟桌面状态复核。客户端出现少指、无记录或取消时按所见填写。
3. 分别在双指中心仅小幅移动时和远端已经滚动后加第三指。前者核对全笔零滚轮，后者核对加指后停止滚动且客户端末行 `action=scroll candidate=none`。两笔都核对零点击、零快捷键。滚动中打开菜单或触发系统取消，核对无迟发滚轮。长按拖动已按下时取消，核对一次抬键且随后无残留拖动。进入仅观看后在画布重复双指轻点和滑动，核对 Windows 仍无输入，只有显式恢复操作后才可重新控制。

| 真手方向 | 鸿蒙可见响应 | 客户端 `gesture`、`peak`、结束事件、`candidate` | Windows 动作、低阶输入和按键释放 |
| --- | --- | --- | --- |
| 三指上（`task_view`） | | | `Win+Tab` 任务视图 |
| 三指下（`show_desktop`） | | | `Win+D` 显示桌面 |
| 三指左（`window_left`） | | | `Alt+Shift+Tab` 反向切窗 |
| 三指右（`window_right`） | | | `Alt+Tab` 正向切窗 |
| 四指左（`desktop_left`） | | | `Win+Ctrl+←` 左侧虚拟桌面 |
| 四指右（`desktop_right`） | | | `Win+Ctrl+→` 右侧虚拟桌面 |

[Windows 快捷键](https://support.microsoft.com/en-us/windows/hardware/input-devices/windows-keyboard-tips-and-tricks) · [虚拟桌面操作](https://support.microsoft.com/en-gb/windows/experience/how-to-multitask-in-windows)
