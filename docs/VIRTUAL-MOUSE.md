# 虚拟鼠标接线与验收

`VirtualMouseControls.ts` 按触点 ID 管理面板、画面、按键和滚轮计时。`VirtualMousePanel.ets` 将左右键分置远控画面下方中央，中键与竖向滚轮位于右侧。深色底板与居中的图标分别混合，三键轮廓内有半透明白色填充。小底板居中放在原触摸热区内，热区之间交给远控画面。保留读屏键名和大小偏好。页面继续持有共享 `VirtualMouse`、`MobileInput`、模式、面板偏好与 `VirtualContacts` 的跨模式触点守卫。按键实际持有由现有 `OwnedInputDispatcher` 计数。

## RemoteDesktop 接线

1. 在 `mobile` 字段之后创建 `VirtualMouseControls(this.virtualMouse, this.mobile, callbacks)`。`canInput` 检查虚拟鼠标模式、`pointerControlsVisible()`、会话前台与窗口焦点、`!session.watch` 和 `virtualContacts.ready()`。`send` 调用 `dispatchOwned(owner, events)`，`showPointer` 调用 `showTouchCursor()`。`releaseInput` 调用 `safeReset()`，`middleButton` 传入 `traceVirtualMouseMiddle`。
2. `VirtualMousePanel` 接收 `virtualMousePanelLayout` 的几何结果、`mouseOpacity`、`runtime` 和 `observeContacts`，共享 `localPointer`。底板以保存的不透明度偏好的一半渲染，操作面板显示实际值。旧 `mouseX/Y` 以 `20/30` 为位移原点，操作面板的四个方向键移动并保存位置。布局在旋转时按可用画面重新限位。
3. 在 `handleTouch()` 的 `canvasContacts` 统计中排除 `controls.ownsPanelContact(id)`。`handleVirtualCanvas()` 将 `changedTouches` 转为 `TouchPoint[]`，调用 `canvasTouch(kind, points, Date.now(), { width: fitWidth() * zoom, height: fitHeight() * zoom, speed })`。沿用原画面 Cancel 的 `safeReset()`。旧虚拟按钮、滚轮、把手及页面内按住状态可移除。
4. 在 `clearLocal()` 调用 `controls.resetLocal()` 清空定时器和触点所有权，保留 `virtualContacts.cancel()` 的旧触点守卫。由现有 `session.releaseInputs()` 在原会话发出实际持有键的释放。切模式、仅观看、窗口或画面失焦和退出沿用这个路径。

## 复验

- 离线运行 `node --test scripts/test-virtual-mouse.cjs`。在同一 Windows 副屏依次点左、右、中键的中心和各边缘，逐次比对一对同键按下和释放。上下滚各点一次，应分别得到一个 +120 和 -120 的滚轮步长。各长按一秒，检查方向一致且松手后一秒无新增滚轮事件。按住左键，用第二指移动画面，再释放左键，随后移动应只有指针事件。
- 左键和滚轮同时按住时分别触发取消、切模式、仅观看、失焦和退出。检查按键释放、滚轮停止，旧触点抬起后才能开始新操作。再用最小和最大面板大小检查分离按键的边缘和间隙，验证操作面板移动位置和保存。确认按住一个键时，落在间隙的另一指仍能控制画面。[ArkUI 命中控制](https://developer.huawei.com/consumer/en/doc/harmonyos-references-V13/ts-universal-attributes-hit-test-behavior-V13/)
- 同一副屏中键定位依次对照 `UUVirtualMouse` 的 `middle touch hit`、`button=4 phase=press/release queued=1`、`UUS5` 的两个发送计数增量及 Windows `WM_MBUTTONDOWN/UP`。1.1.10 与 1.1.11 的短测中，中键中心与边缘均命中，并各记录一对发送计数增量。Windows 副屏收到了左右键，未收到这两次中键按放。客户端和项目兼容接收端采用 `1/2/4`，Rust 只为绝对移动附上 `screen_id`。最窄待核实环节是发送完成后的 Windows 主机接收、解码和系统注入。
