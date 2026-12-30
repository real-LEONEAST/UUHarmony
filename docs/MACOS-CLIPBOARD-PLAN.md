# Mac 富格式/图片剪贴板与 >30 KiB 分包协议方案

## 1. 协议核对结论

对照本仓 `rust/src/{clipboard.rs,clipboard_rich.rs,clipboard_protocol.rs,peer.rs}`、`host-rust/src/{clipboard.rs,clipboard_rich.rs,clipboard_protocol.rs,viewer/clipboard.rs}` 与上游 `VallierDev/uu-remote-linux@6c2f849`：

| 项目 | 核实结果 |
| --- | --- |
| Mac 按需取数（case 9） | `Message 21` 的 `RpcRequest` 携带 `ClipboardRequest` 字段 9：`1` 格式通告、`2` AskData、`3` Block。控制端在 TEXT 通道发格式通告（`1` 仅发通告）；Mac 主机回 AskData，携带 `1 format_id / 2 key / 3 name`；提供端回 `RpcResponse` 字段 5 的 `2 DataConfirm {1 status, 2 key, 3 block_count}`，再发多条 Block（`key/index/data`，0 起始，本仓/上游块长 128 KiB），接收端逐块回字段 5 的 `3 BlockAck`，收齐后组装。控制端不会主动直推正文。 |
| Windows 直推（case 10） | `Message 21` 的 `RpcRequest` 字段 10 `ClipboardTextChangeRequest` 直接携带 `ClipboardChange {1 content_id/format_id=1, 2 text, 3 more}`；`RpcResponse` 字段 6 `TextChangeResponse {1 err=1}` 仅回执。46 号等字段 17 的 `ClipboardChange` 同结构，用于分片。Windows 官方主机（及移动端）只认 case 10，不按 case 9 取数；本仓 Mac 绑定目标才用 case 9，Windows/HarmonyOS 仍只发 case 10。 |
| 30 KiB（30720）真实原因 | `host-rust/src/clipboard.rs` 注释明确：为让最坏情况 UTF-16（含 LF→CRLF 扩展）加 protobuf/协议头仍小于旧 `webrtc 0.10` 的 65535 字节单包读取上限，取 `30 * 1024`；`MAX_WINDOWS_BYTES = 30 KiB × 2 + 2` 是 Windows CF_UNICODETEXT 的编码预算。`接收缓冲` 修复后 Mac UTF-8 与 Windows UTF-16 预算分开判断。当前本仓 vendored webrtc 接收缓冲已扩到 512 KiB，但旧对端与单包限制仍在，因此保留 30 KiB 作为 Windows case 10 单包兼容线，不直接放大单包。 |
| 图片/HTML/RTF 格式标识 | 字段本身完整：格式列表项 `1 id / 2 或 3 名称`、Ask `1 id / 2 key / 3 名称` 对任意格式通用，分块协议与格式无关；已实测的只有 Mac 文本 `id=0, public.utf8-plain-text` 与 Windows 文本 `id=13`。Mac 标准 UTI 名称（`public.html`、`public.rtf`、`public.png`、`public.jpeg`、`public.tiff`）是公开系统类型名，但**官方 Mac 对这些非文本类型实际通告的数值 id、排序和块编号尚未抓到真机报文**；Windows `CF_HTML/RTF/PNG/JPEG/TIFF` 的自定义格式数值 id 也由对端动态注册，不能猜。 |

### 待真 Mac 验证

1. Mac 复制富文本/图片时格式通告中 `public.html / public.rtf / public.png / public.jpeg / public.tiff` 各自的实际 `format_id`、字段 2/3 哪个带名称、排列顺序（是否同时带纯文本）。
2. Mac 大文本（>30 KiB）是否按 128 KiB 块正常应答，`block_count` 起止编号与 `BlockAck` 状态码是否与当前一致。
3. HarmonyOS→Mac 方向图片/HTML/RTF 应使用的数值 `format_id`（本阶段不猜，发送端仍只通告已核实的文本格式并自动回退纯文本）。
4. Mac 对 TIFF 的实际编码/解码支持与单张图片大小分布；RTF 是否有系统粘贴板原生承载类型。

## 2. 实现策略与安全边界

- **分包与上限**：新增会话级硬上限 `MAX_CLIPBOARD_BYTES = 1 MiB`（`MAX_TEXT = 30 KiB` 作为 Windows 单包基线保留）。Mac 文本上限放宽到 1 MiB，仍走 case 9 格式通告 + 128 KiB 块按需取数；Windows case 10 发送路径保持 30 KiB 单包不变，字节级回归不变。接收侧 case 17/21/22 使用共享重组状态，最多 64 块、单块 ≤128 KiB、总量 ≤1 MiB，10 秒重组超时丢弃，缺块/冲突块/越界拒绝；普通富文本失败时可以回退至同次通告的纯文本。图片仅允许切换同一通告的其他位图编码。
- **格式协商**：接收端按对端通告的 `name` 匹配 `public.html / public.rtf / public.png / public.jpeg / public.tiff`，请求时**原样回传对端给的 id 与 name**；HTML/RTF/图片分别检查大小、UTF-8/NUL、PNG 的 IHDR、JPEG 的 SOF 和 TIFF 的首个 IFD。图片仅解码首帧，单边最多 8192 像素、总像素不超过 8 Mi，RGBA 解码结果最多 32 MiB。系统解码前后复核尺寸，写入前复核授权与撤销代际。发送端仍只通告已验证的 `13`/`0` 文本格式，不虚构图片格式 id。ETS 接收端支持 HTML 写系统粘贴板、PNG/JPEG/TIFF 经系统 `image.createImageSource` 解码为 PixelMap 写入；RTF 优先采用同一通告中的纯文本。HTML 解码或写入失败时按当前版本请求一次已通告的纯文本。没有可用候选时保留本机内容，不确认写入。
- **撤销与超时**：`revoke`/`disable` 仍同步递增 watch 代际并清空 assembly/rpc_assembly/rich pending/local；`peer.rs` 首包与每条回复块发送前仍先检查代际并每包 2 秒超时；`listen` 持久监听/60 秒窗口语义不变，升级监听保留在途文本与版本；观看、关闭同步、退房、断连立即 `disable`；协助和观看仅允许状态查询与关闭，禁止本地读写与远端取数。桥接层只对剪贴板发送操作预留 JSON 转义空间，按解码后的 UTF-8 字节计限。
- **ETS 同步限额**：`AdvancedClient` 本地发送/捕获对 Mac 放宽到 1 MiB，Windows 仍 30 KiB；Mac 接收 1 MiB 硬上限，Windows 收发仍为 30 KiB；`PasteProxyModel` 的 Windows 代理限额保持 30 KiB。

### 图片同步与同端粘贴

- Mac 剪贴板面板的「剪贴板图片同步」默认开启，沿用此前可接收 Mac 图片的行为。设置以本机偏好 `clipboardImageSync` 保存，同时控制手动和自动接收。关闭时停止请求图片，丢弃在途和未写入的图片，不中断文本或手动文件确认。Windows 和鸿蒙反向仍只发文本。
- 此前 Rust 会先过滤未知格式，再对剩下的格式排序，可能只剩 PPT/WPS 的位图预览。现在先检查整份通告及两个名称字段。仅 PNG、JPEG、TIFF 及其别名可组成纯图片通告。混有文本、HTML、RTF、矢量或私有格式时跳过整个图片对象，文件仍单独确认。网页提供图片和 HTML 两种表示时也会跳过。若对端只通告位图，本端无法推断它在原应用中能否编辑。
- 此前自动轮询可能把旧文本推回刚完成复制的远端，且图片异步解码后直接写入。现在 Rust 按规范化文本摘要排除发送中和已发内容的回环，按类型和摘要排除已应用的重复图片。自动发送携带读取时的远端版本，防止覆盖更新的复制。系统写入标记来源且仅本机可用，读取时跳过该标记和复合对象的文本预览。
- 自动写入及手动收图前只查本机剪贴板类型与变化次数，保留原生复合格式。图片解码后复核远端版本、开关和本地复制变化。跳过时按版本丢弃，不确认写入，确认重试也不重复写入。不新增读取权限，不记录正文、图片或摘要，不引入延迟渲染。

## 3. 代码与测试落点

- `rust/src/clipboard_protocol.rs`：case 10/17 跨请求 `Assembly` 重组、分片发送辅助、1 MiB 总上限与测试。
- `rust/src/clipboard_rich.rs`：命名格式协商、回退候选、块上限/超时/冲突/越界检查、HTML/RTF/PNG/JPEG/TIFF 解码与 >30 KiB 多块往返测试。
- `rust/src/clipboard.rs`：1 MiB 会话硬上限、Mac case 9 / Windows case 10 路由保持、富内容 peek/applied、接收重组与取消/超限/回退回归。
- `entry/src/main/ets/pages/AdvancedClient.ets`：Mac 1 MiB 发送上限、Windows 30 KiB 保持、HTML/图片写入系统粘贴板与失败不确认。
- `scripts/test-macos-clipboard.cjs`：Node 侧 >30 KiB、富格式/图片应用、失败回退不确认与协议常量检查；既有 `test-paste-proxy.cjs`、`test-remote-recovery.cjs` 继续校验原护栏。

未做且明确待后续：HarmonyOS 本地富格式/图片采集并反向通告 Mac（缺真机格式 id 证据）、RTF 写本机系统粘贴板、真 Mac 报文抓包与实机验收。
