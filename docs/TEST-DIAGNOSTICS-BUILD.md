# Issue #6 诊断测试包（v1.1.13）

本目录的测试包用于复验 GitHub Issue #6：鸿蒙 2in1 控制端连接受控端时被服务端以
`join http=400 code=2007`（控制端版本过低）拒绝，界面显示"远程连接已中断"。

- 产物：`dist/UUHarmony-v1.1.13-issue6-diagnostics.hap`
- 大小：65,858,730 字节
- SHA256：`2D80B3C5CB0F02C52559F318C63339B0810A991448F06F742202C9027624035D`
- 构建：`node scripts/build.cjs release`（无签名，应用版本 1.1.13，仅 `arm64-v8a`）

## 本次修复内容

1. **入房版本对**：`POST /api/v1/room/join/by_device/{device_id}` 与
   `assist_join` 使用上游实测可用的 `x-param-vn=4.49.0.6162`、
   `x-param-vc=6162`，UA 为 `UURemote/4.49.0`；其它 PC 接口仍上报
   `4.48.4.0 / 4318`，移动端保持 `4.48.4 / 445000` 不变。
2. **版本对可应急覆盖**：设置 →「客户端版本」可填版本号与构建号（写入本地
   preferences，随启动的 `boot` 传入）。优先级为「用户覆盖 > join 默认 > 其它请求
   默认」。格式非法（版本号需形如 `4.49.0.6162`，构建号最多 8 位数字）会被丢弃并
   回落到默认，同时记入诊断。**该入口只为服务端提高门槛时应急使用，填错会导致连接被拒。**
3. **2007 归因**：`400 + code 2007` 单独映射为 `join_room_rejected_2007`，界面提示
   「UU 服务判定控制端版本过低（2007）」，不再与普通 HTTP 失败混在一起。
4. **诊断页**：设置 →「诊断与反馈」，可复制最小连接记录用于反馈。

## 安装

该 HAP **未签名**，不能直接安装。请用你自己的签名（如 DevEco Studio 的自动签名或
现有调试证书）对 HAP 签名后再装；安装前请确认包名 `com.example.uus3c`、版本
1.1.13（1001013）与你当前版本可升级覆盖。本项目不提供证书、Profile 或带签名的包。

不影响原有登录：覆盖升级后重启应用，原有登录状态应保留；若要求重新登录，请先记录
现象再操作。

## 复验步骤

1. 安装本包（自签后）并重启应用，确认原登录状态仍在。
2. 连接你的 Windows 受控端（复现 Issue #6 的那台设备），留意是否仍提示"远程连接已中断"。
3. 无论成功或失败，进入 设置 →「诊断与反馈」→「复制诊断信息」。
4. 把复制到的文本直接贴回 Issue #6（可先自行检查，内容中不应出现账号、令牌或房间地址）。

诊断中关键字段：

| 字段 | 含义 |
|---|---|
| `join … platform=pc wire=1 version=… build=…` | 本次入房实际上报的版本对 |
| `http=` / `code=` | HTTP 状态码与业务码 |
| `reason=controller_version_too_low` | 服务端明确说明"控制端版本较低" |
| `reason=empty_or_missing` | 2007 但服务端未给原因文案 |
| `reason=unrecognized` | 2007 但文案不在白名单内（不代表不是版本问题） |
| `ws … event=upgrade phase=… http=101` | WebSocket 是否收到 101 升级 |
| `ws … event=first_packet` | 是否收到 Engine.IO 首包 |
| `ws … event=failure sdk=…` / `event=closed …` | WebSocket 错误码与关闭码 |

## 隐私说明

诊断只在本地内存中保留最近 80 条，不上传、不落盘。记录内容仅限：入房请求画像（平台、
版本号、构建号）、HTTP 状态与业务码、白名单内的服务端原因分类、WebSocket 阶段/事件/
错误码与相对耗时，以及应用版本与设备型号。**不记录**账号、Room Token、Cookie、签名、
完整 URL、请求/响应正文、设备名或设备标识。

## 未包含的改动

`ConnectOptions.client_version`（`4.42.0`，join 之后才发送，与 2007 无关）、移动端版本
常量与 host 侧默认值均未改动；未加入任何签名配置；`module.json5` 不含
`ohos.permission.CUSTOM_SCREEN_RECORDING`。
