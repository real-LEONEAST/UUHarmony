# 远控操作面板接线与验收

## 文件与状态归属

- `RemoteOperationsPanel.ets` 在一级显示两排等宽选项与「按键映射」入口。`key_mapping` 子页显示当前方案、启用开关、切换、编辑和条件性的视角开关。手机从工具栏打开键盘，PC 从操作首页打开「屏幕键盘」。
- `RemoteInputPanelModel.ts` 提供分组、可选模式、平板触控提示和映射能力判断。面板只记本次打开后显式浏览的分组，旋转和面板内导航保留该分组，重新打开时从实际模式推导。
- `RemoteDesktop.ets` 持有实际和保存的模式、观看、缩放、映射和视角状态。`VirtualPlanStore` 持有已保存的方案。操作选项和开关显示父页发布的状态。

## RemoteDesktop 接线

1. 在 `toolsPanel()` 传 `inputReady: this.inputAvailable()`，将 `session.watch` 与 `this.centerView.watch` 一起纳入输入门禁并传给 `watch`。传 `landscape: this.viewportW > this.viewportH`，使用窗口方向判断编辑和启用。`key_mapping` 走 `onBackPress()` 现有的一级返回路径。`RemoteToolsRail` 的横屏侧栏与竖屏底栏均沿用 `onKeyboard`。
2. `onWatch` 只进入观看，显式提交 `{kind:'watch',enabled:true}`。`onResume` 调 `resumeOperation()`，它是面板恢复远端输入的入口。画质控制页的观看按钮也按「仅观看」「恢复操作」分支调用。`toggleViewport()` 在观看时提前返回，结束本地缩放时只更新缩放状态。`openKeyboard()` 以及实际输入路径也用父页门禁。
3. `onMode` 仍调用 `chooseInputMode()`。先用 `canChoosePanelMode(mode, this.inputAvailable(), this.touchSupport, session.multiMode)` 拒绝不可用选项，再释放旧输入并提交模式和偏好。将仅观看与缩放状态留给各自的显式操作。初次加载偏好和 `syncPreferredMode()` 仅在单窗口且确认支持时恢复已保存的平板触控。
4. `onVirtualKeys`、`onVirtualManage`、`onVirtualEdit`、`onCameraMode` 可沿用原回调。映射启用需要允许输入、横屏、可用方案和 `supportsPanelMapping(this.mode)`。在方案异步读取前后检查门禁和方向。启用和停用时保持实际及保存的输入模式，移除旧的启用时切屏幕触控以及停用时恢复其他模式的分支。显式切入不兼容模式时沿用原有映射停用逻辑。
5. 为 `virtualPlanName`、`virtualPlanUsable` 和 `cameraAvailable` 提供当前方案摘要。映射启用时取实际运行的方案，停用时取 `virtualSelection` 或从 `VirtualPlanStore.current()` 恢复的已保存方案。方案无视角配置时 `cameraAvailable` 为假，读取失败时用 `virtualPlanUsable: false`。连接或从选择、编辑页面返回时更新摘要。视角开关只在映射开启且方案支持时可见，运行中切换沿用父页的 `cameraActive`。

## 复验

- `node --test scripts/test-input-panel.cjs` 覆盖回调、平板能力、观看恢复、旋转、已保存模式、映射开关和入口结构。ArkTS 页面语法可用本机 SDK 解析器检查。HAP 编译与设备交互由协调者集成后验证。
- 最短真机路径从已连接且工具栏可见的手机开始。横屏点侧栏「键盘」一次并关闭，竖屏点底栏「键盘」一次并关闭，核对手机只有工具栏的键盘入口。PC 从「控制中心 → 屏幕键盘」打开。手机打开「操作」，当前为触控板时来回点上排，检查实际模式标签保持、远端没有新增输入事件，两个分组的上下排选项各自等宽且有无障碍选中态。
- 点「仅观看」，切换上排并尝试下排，检查远端输入事件保持为零。点「恢复操作」后选择屏幕触控并旋转，检查实际模式与选中态。验证不支持平板触控的目标有禁用提示，支持的目标可选择平板触控。
- 从「操作」打开「按键映射」，查看当前方案，分别切换到默认和带视角方案，确认后返回并重新打开。竖屏进入编辑时能看到横屏提示，横屏启用映射后根据方案能力显示视角开关。切换两个开关前后检查实际输入模式一致，重开面板后核对当前方案和选中项。
