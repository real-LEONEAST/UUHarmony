# UUHarmony

**在鸿蒙手机、平板和电脑上远程控制电脑、传输文件与共享屏幕。** UUHarmony 兼容网易 UU 远程服务，支持用鸿蒙设备连接 Windows 电脑或开启共享的鸿蒙电脑。

[下载最新版 v1.1.2](https://github.com/real-LEONEAST/UUHarmony/releases/latest) · [构建与发行](docs/BUILD-RELEASE.md) · [问题反馈](https://github.com/real-LEONEAST/UUHarmony/issues)

> **版本说明**：GitHub Releases 当前最新安装包为 [**v1.1.2**](https://github.com/real-LEONEAST/UUHarmony/releases/tag/v1.1.2)；`main` 分支源码已更新至 **1.1.13**，包含新版远控操作面板、紧凑虚拟鼠标、触控板手势和多屏媒体更新，可直接按下方步骤从源码构建体验。

![UUHarmony 功能海报，展示远程控制、文件传输与屏幕共享](docs/media/uuharmony-hero.jpg)

## 快速开始

1. **获取安装包**：前往 [GitHub Releases](https://github.com/real-LEONEAST/UUHarmony/releases/latest) 下载 `UUHarmony-v1.1.2.hap`（未签名 ARM64 Release 构建，手机、平板与鸿蒙电脑共用同一包，需 **HarmonyOS API 26 及以上**，发行页附有 SHA-256 校验值）。如需体验 `1.1.13` 的最新功能，请见 [从源码构建](#从源码构建)。
2. **签名并安装**：在 DevEco Studio 中配置调试签名并登记目标设备后安装；覆盖安装时保持应用标识与签名身份一致。详见 [安装和分发说明](docs/BUILD-RELEASE.md#安装和分发)。
3. **登录并连接**：打开 UUHarmony，使用 UU 账号**扫码登录**或**短信验证码登录**。在「我的设备」中选择已启用 UU 远程的 Windows 电脑，或在 UUHarmony 中开启共享的鸿蒙电脑即可开始远控。

## 主要功能

- **新版远控操作面板**：在「操作」面板内按「鼠标操作」（触控板、虚拟鼠标）和「触控操作」（屏幕触控、平板触控）两组快速切换，支持一键进入「仅观看」或「恢复操作」，并在「按键映射」子页管理自定义方案与视角开关。
- **紧凑虚拟鼠标**：在画面下方中央分置左右键、右侧布置中键与竖向滚轮，支持调节面板大小、不透明度和显示位置；按住鼠标按键的同时，另一指仍可在画面空白区移动指针或拖动。
- **触控板与多指手势**：支持单指移动、轻点、长按拖动以及双指右键和连续滚动。连接 Windows 电脑时，三指上/下/左/右滑动分别触发任务视图（`Win+Tab`）、显示桌面（`Win+D`）和窗口切换（`Alt+Tab` / `Alt+Shift+Tab`），四指左/右滑动切换虚拟桌面（`Win+Ctrl+←/→`）。
- **多屏协同与媒体解码**：从工具栏「显示器」直接切换物理屏或虚拟屏，支持将多块屏幕拆分到独立窗口并通过顶部快捷栏切换。帧率选项按解码器与远端能力支持 `30 / 60 / 90 / 144` FPS 档位，并针对 4K、宽屏和竖屏画面自动匹配解码分配。
- **键盘与输入体验**：支持实时输入和整段发送，弹出系统输入法或两页式电脑键盘（顶部固定 `Ctrl / Shift / Alt / Win` 修饰键）时自动缩放避让远端画面，也支持外接键盘直控。
- **双向文件传输与端口映射**：鸿蒙电脑可在同一窗口并排浏览本机与远端目录，按路径查找并查看传输历史；支持为 Windows 设备配置多条本地 TCP 端口映射规则并行转发。
- **共享鸿蒙电脑**：在鸿蒙电脑的「共享此电脑」中通过系统选屏选择画面与画质，按需开启键鼠控制，点击「停止共享」即可结束访问。

## 支持的设备

| 设备 | 作为控制端 | 作为被控端 |
| --- | --- | --- |
| 鸿蒙手机、平板（API 26+） | 触控板、紧凑虚拟鼠标、屏幕触控/平板触控、电脑键盘、按键映射、文件传输 | — |
| 鸿蒙电脑 PC/2in1（API 26+） | 键鼠操作、多屏独立窗口、并排文件管理、多条 TCP 端口映射 | 通过系统选屏在「共享此电脑」共享画面，可选画质并按需开启键鼠控制 |
| Windows 电脑 | — | 运行网易 UU 远程接收连接，支持多屏、端口映射与 Windows 触控板手势 |

## 从源码构建

当前 `main` 分支源码版本为 **1.1.13**。在 Windows 上准备 DevEco Studio 26.0.0 Release（含 HarmonyOS API 26 SDK、Native SDK 和 OHPM）、Node.js 及 Rust 工具链后执行：

```powershell
rustup target add aarch64-unknown-linux-ohos
$env:DEVECO_HOME = 'C:/DevEco Studio'
node scripts/build.cjs release
```

将 `DEVECO_HOME` 改为本机的 DevEco Studio 安装路径。构建脚本会从 `build-profile.example.json5` 生成无签名配置，并在 `.build/release/` 输出未签名的 ARM64 Release HAP 与 APP。如需复现已发行版本，请切换到对应版本标签（例如 `v1.1.2`）。详见 [完整构建指南](docs/BUILD-RELEASE.md)。

## 项目结构与文档

| 路径 | 内容 |
| --- | --- |
| `AppScope/`、`entry/` | 应用配置、ArkUI 页面、资源与 C/C++ 视频解码绑定 |
| `rust/` | 控制端核心、WebRTC 传输、多屏流与端口映射 |
| `host-rust/` | 鸿蒙电脑被控端核心及其上游代码 |
| `scripts/`、`hvigor/` | ARM64 一键构建脚本、离线测试与 DevEco 构建配置 |

进阶文档：[构建与发行](docs/BUILD-RELEASE.md) · [远控操作面板](docs/INPUT-PANEL-INTEGRATION.md) · [虚拟鼠标](docs/VIRTUAL-MOUSE.md) · [触控板手势](docs/TRACKPAD-VERIFICATION.md) · [TCP 端口映射](docs/PORT-MAPPING.md) · [短信验证码登录](docs/SMS-LOGIN.md)

## 反馈与贡献

在 [Issues](https://github.com/real-LEONEAST/UUHarmony/issues) 反馈问题时，附上 UUHarmony 版本、控制端与被控端的机型及系统版本、网络环境、复现步骤和界面提示即可，提交前请遮挡截图或日志中的账号、二维码与设备标识。欢迎通过 Pull Request 改进代码或文档。

## 许可证

项目附有 GNU GPL 第 3 版许可文本。各上游组件的源码来源、修改与许可条款见第三方声明。 [许可证](LICENSE) · [第三方声明](THIRD_PARTY_NOTICES.md)
