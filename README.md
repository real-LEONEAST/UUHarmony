# UUHarmony

**把远程桌面、文件传输和屏幕共享，舒舒服服搬到鸿蒙手机、折叠屏、平板和电脑上。**

UUHarmony 是一个社区维护的开源客户端，兼容网易 UU 远程服务：可以用你的鸿蒙设备连接 Windows 电脑，也可以在鸿蒙电脑上把画面共享出去，随时随地接着干活、查资料或者玩游戏。

[下载最新版 (GitHub)](https://github.com/real-LEONEAST/UUHarmony/releases/latest) · [HAP Store 商店](https://www.sydxky.cn/detail.php?id=1341) · [更新记录](https://github.com/real-LEONEAST/UUHarmony/releases) · [构建与发行](docs/BUILD-RELEASE.md) · [反馈 / 提建议](https://github.com/real-LEONEAST/UUHarmony/issues)

![UUHarmony 功能海报，展示远程控制、文件传输与屏幕共享](docs/media/uuharmony-hero.jpg)

## 快速上手

1. **下载安装包**：去 [Releases 最新版](https://github.com/real-LEONEAST/UUHarmony/releases/latest) 下载对应版本的 ARM64 未签名 HAP，也可以在 [HAP Store](https://www.sydxky.cn/detail.php?id=1341) 查看和下载（手机、折叠屏、平板与鸿蒙电脑共用同一个包，最低/目标版本均为 **HarmonyOS API 26**，GitHub 发行页附有 SHA-256 校验值）。
2. **签名并安装**：在 DevEco Studio 里配上你自己的调试签名并登记设备即可安装；后续覆盖升级记得保持应用标识和签名一致，这样登录状态和本地配置都不会丢。详细步骤看 [安装和分发说明](docs/BUILD-RELEASE.md#安装和分发)。
3. **登录就能连**：支持 UU 账号**扫码登录**或**短信验证码登录**。打开「我的设备」，点一台装了 UU 远程的 Windows 电脑，或者另一台开启共享的鸿蒙电脑，就可以开始了。

> 公开安装包不包含 PC 专用录屏权限；在鸿蒙电脑上做被控端时，按系统弹窗选屏授权即可。

## 它现在能做什么

- **更跟手的光标与输入体验**：控制端会同步显示 Windows 远程光标形态（箭头、输入 `I` 光标、手型、调整大小箭头及自定义光标）并按热点对齐，PC 端会按屏幕 DPI 自动缩放；触控板、虚拟鼠标、直接触控、平板触控可以随时切换，弱网下打字和退格 / Delete / Tab 也做了防误删与防卡键处理。
- **紧凑虚拟鼠标 & 触控板手势**：虚拟鼠标把左右键、中键和竖向滚轮收在底部，支持调大小、不透明度和位置，按住按键时另一指照样能移动指针或拖拽。触控板支持单指移动/轻点/长按拖动、双指右键/连续滚动；连 Windows 时还有三指任务视图（`Win+Tab`）、显示桌面（`Win+D`）、切窗口（`Alt+Tab` / `Alt+Shift+Tab`）以及四指切虚拟桌面（`Win+Ctrl+←/→`）。
- **虚拟按键方案与游戏外设**：内置按键映射、视角开关、侧键、手柄和宏支持，自带可视化布局编辑器，兼容常见官方方案格式，也方便自己按习惯微调、替换和备份。
- **多屏协同与硬件解码**：在工具栏「显示器」里直接切换物理屏或虚拟屏，PC 端还能把多个屏幕拆成独立窗口并行看。帧率支持 `30 / 60 / 90 / 144` FPS（按解码器与远端能力自适应），针对 4K、宽屏和竖屏画面自动匹配解码参数。
- **键盘、剪贴板、文件与端口映射**：支持实时输入和整段发送，弹起系统输入法或电脑键盘时自动避让远端画面，也支持外接键盘直控；支持双向剪贴板（保留被控端复制的文件不乱覆盖）、双向文件传输（PC 端支持并排浏览本机与远端目录）以及多条本地 TCP 端口映射并行转发。
- **多账号与并发接管**：可以同时登录多个 UU 账号，登录态、设备列表、备注、封面和传输记录彼此隔离，还能单独指定默认被控账号；鸿蒙电脑被控端支持并发远控、控制权接管确认和主动断开。

## 设备支持一览

| 设备 | 作为控制端 | 作为被控端 |
| --- | --- | --- |
| 鸿蒙手机 / 折叠屏 / 平板（API 26+） | 触控板、虚拟鼠标、直接/平板触控、电脑键盘、远程光标、按键映射与宏、文件传输（支持横竖屏自适应旋转） | — |
| 鸿蒙电脑 PC / 2in1（API 26+） | 原生键鼠、远程光标、多屏独立窗口、并排文件管理、多条 TCP 端口映射 | 在「共享此电脑」中通过系统选屏共享画面，支持并发与接管控制 |
| Windows 电脑 | — | 运行网易 UU 远程接收连接，支持多屏、光标形态同步、端口映射与多指手势 |

## 从源码构建

在 Windows 上准备好 DevEco Studio 26.0.0 Release（含 HarmonyOS API 26 SDK、Native SDK 和 OHPM）、Node.js 以及 Rust 工具链后，跑三条命令就行：

```powershell
rustup target add aarch64-unknown-linux-ohos
$env:DEVECO_HOME = 'C:/DevEco Studio'
node scripts/build.cjs release
```

把 `DEVECO_HOME` 换成你自己电脑上的 DevEco 安装路径。脚本会自动基于 `build-profile.example.json5` 生成无签名配置，并在 `.build/release/` 输出未签名的 ARM64 Release 产物。如果想复现某个历史版本，切到对应的 Git tag 再构建即可。更多细节请看 [完整构建指南](docs/BUILD-RELEASE.md)。

## 代码大概长这样

| 目录 | 负责什么 |
| --- | --- |
| `AppScope/`、`entry/` | 应用配置、ArkUI 界面、资源与 C/C++ 视频解码桥接 |
| `rust/` | 控制端核心、WebRTC 传输、光标形态同步、多屏流与端口映射 |
| `host-rust/` | 鸿蒙电脑被控端核心及相关上游代码 |
| `scripts/`、`hvigor/` | 一键构建脚本、离线单元测试与 DevEco 构建配置 |

更多专项说明：[构建与发行](docs/BUILD-RELEASE.md) · [远控操作面板](docs/INPUT-PANEL-INTEGRATION.md) · [虚拟鼠标](docs/VIRTUAL-MOUSE.md) · [触控板手势](docs/TRACKPAD-VERIFICATION.md) · [TCP 端口映射](docs/PORT-MAPPING.md) · [短信验证码登录](docs/SMS-LOGIN.md) · [分支与工作树约定](docs/WORKTREES.md)

## 一起开发 & 反馈问题

一个人踩坑终究覆盖不全，尤其是鸿蒙手机、平板、2in1 形态和各种外设组合——**非常欢迎大家一起来维护和折腾！**

不管是哪种参与方式都很欢迎：
- **修 Bug / 提 PR**：哪怕是一处小文案、布局遮挡、键位映射，或者一个更顺手的手势，都很宝贵。改代码前可以顺手看看 [工作树约定](docs/WORKTREES.md)，改动尽量聚焦，补个小测试就更稳了。
- **帮忙测机型 / 报问题**：去 [Issues](https://github.com/real-LEONEAST/UUHarmony/issues/new/choose) 选择「问题反馈（Bug）」表单，按提示填上 UUHarmony 版本与安装来源、双端机型/API 版本、网络环境和复现步骤；如果是连接、信令或黑屏问题，可以把应用内复制的连接诊断报告一起贴上。**上传截图或日志前记得把账号、手机号、二维码、设备 ID 和令牌遮挡一下。**
- **聊想法 / 补文档**：觉得哪里操作别扭、文档没写清楚，或者有好玩的新点子，都欢迎直接开 Issue 聊聊。

如果这个小项目帮到了你，点个 Star 或者帮忙在你的设备上多测两把，就是最好的支持。

## 许可证

本项目遵循 GNU GPL v3 许可证，各上游组件的来源、修改与许可说明见第三方声明。

[许可证](LICENSE) · [第三方声明](THIRD_PARTY_NOTICES.md)
