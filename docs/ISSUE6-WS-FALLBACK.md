# Issue #6：viewer 信令 Rust 兜底（WebSocket）

## 结论依据
- 反馈者 HM940（OpenHarmony 7.0.0.109 / HAD-W24 7.0.0.115 / Kirin X90 / 2in1）：
  join `200/0` 正常，但信令 WS `pre_upgrade sdk=200 http=400`；此前探针排查在代理/TLS/证书档位均返回 `400`，`env net=wifi iface=wlan0`（无 VPN）。
- 同机实测：作为被控端（host）时 Rust 网络栈（`host-rust/src/ws_transport.rs`，基于 `reqwest` + `tokio-tungstenite` 帧解析）可正常连接，而作为控制端（viewer）时 ArkTS `@ohos.net.webSocket` 必现 HTTP 400。
- 开发用 MateBook Pro S（7.0.0.130）同 ArkTS 代码可正常工作 → 非全平台通病。

## 方案（A 兜底，不影响好设备）
- 主路径仍用 ArkTS `@ohos.net.webSocket`（保持现状，零回归）。
- 当主路径在 `pre_upgrade` 阶段失败时：
  - 自动兜底前不再自动跑探针；设置页「运行连接自检」会在用户主动点击时用上次信令地址顺序运行 4 档只读探针（`base` / `noproxy` / `tls12` / `noproxy_tls12`），记录 `ws_probe` 到诊断报告（不提供跳过证书校验的档位）；
  - 仅当确认为 `pre_upgrade` HTTP `400` 失败时，自动切换到 **Rust `tokio-tungstenite`** 打开同一信令地址（同 URL + `X-NRD-AUTH`），通过独立 NAPI 入口 `wsCall` 收发并由 ArkTS 轮询驱动既有 `SignalCore`。**信号协议与 WebRTC/画面代码零改动。**
- 所有涉及凭据的内存变量在握手或取消时立即清空。

## 改动文件
- `rust/src/signal_ws.rs`（新增）：Rust 侧 WS 垫片（`ws_open`/`ws_send`/`ws_poll`/`ws_close`、`close_all`），带连接/发送/关闭超时、帧与队列上限、显式 `rustls` `ring` 提供者及错误分类。
- `rust/src/session.rs`：`ws_dispatch`、`dispatch` 前置 `ws_op`、`cleanup()` 统一清理 WS 句柄（仅 ohos 目标）。
- `rust/src/lib.rs`：`#[cfg(target_env = "ohos")] mod signal_ws;` 与独立不锁账号缓存的 `s5_ws_call` 导出。
- `rust/Cargo.toml`、`rust/Cargo.lock`：ohos 目标显式固定 `rustls`（`ring`、`std`、`tls12`）、`tokio-tungstenite=0.23.1(rustls-tls-webpki-roots)`、`futures-util`。
- `entry/src/main/cpp/napi_init.cpp`、`entry/src/main/cpp/types/libs3c/index.d.ts`：新增独立 `wsCall` NAPI 异步入口（不争抢全局账号存储锁 `gate`）。
- `entry/src/main/ets/pages/SessionClient.ets`：`connect()` 在 `pre_upgrade` 失败时先跑 6 档 `runSignalProbe`、仅对 HTTP `400` 切到 `startRustSignaling`，`apply()` 文本/二进制发送与取消时 `"41"` 发送适配 `rustSig`，全路径及时清理凭据并打点诊断。
- `entry/src/main/ets/pages/ConnectionDiagnostics.ets`：保留 `addProbe` / `classifyErrMessage`（`ws_probe` 行），并新增 `fallback_requested` / `fallback_upgrade` / `fallback_failure` / `fallback_closed` 及 `detail` 分类记录，保留环境网络诊断。
- `entry/src/main/module.json5`：加 `ohos.permission.GET_NETWORK_INFO`（诊断 `env net` 可显示网络类型）。
- `scripts/test-remote-recovery.cjs`：同步 `invokeNative`/`wsCall` 测试替身并补充兜底与 6 档探针回归测试。

## 构建（无签名 Release）
```powershell
node scripts/build.cjs release --offline
```
输出无签名包 `dist/UUHarmony-v1.1.14-issue6-fallback-v3.hap`（由 `.build/release/UUHarmony-v1.1.14.hap` 复制，供反馈者自行签名安装）。

## 触发与判定（反馈者复制诊断信息可见）
- 主路径正常时：与旧版一致（`event=upgrade phase=post_upgrade_waiting_engineio sdk=0 http=101`）。
- 走兜底时：先见主路径 `event=failure phase=pre_upgrade sdk=200 http=400` 与 `ws_probe` 7 行体检（`live` + 6 档），随后依次出现：
  - `event=fallback_requested`
  - 若 Rust 也失败：`event=fallback_failure ... http=<状态码> detail=<原因分类>`（如 `http=400 detail=http` 或 `http=0 detail=tls`）
  - 若成功：`event=fallback_upgrade ... http=101`、`event=first_packet`、`event=engineio_confirmed phase=after_engineio` 并进入 WebRTC。

## 回滚与合入前注意
- 改动仅在 `sync/public-1.1.14` 工作树、未提交；恢复工作树即回到 1.1.14 原状。
- 已合入 `main`：探针改为手动手动触发，并移除 `skipServerCertVerification: true` 的 `skipcert` / `alloff` 档位。

## 风险（如实）
- 该兜底**尚未在问题真机端到端验证**（需反馈者安装复测）。Rust 兜底使用内置 `webpki-roots` 根证书且不支持系统 HTTP 代理；若反馈者复测后 `fallback_failure` 仍出现 `http=400 detail=http`，说明并非 ArkTS 客户端栈问题，需另查服务器侧对账号/设备请求头的校验。
