# 短信验证码登录

用户可以在登录页选择短信登录，主动获取验证码并手动提交。登录成功后，应用会刷新本账号的设备列表。
**已接入启用**：`rust/src/sms_login.rs::provider()` 在发布构建中解析到 `production_provider()`，后者返回 `PRODUCTION_CONTRACT`，所以 `smsSupported=true`、登录页在未登录时出现“使用短信验证码登录”入口，`sms_begin/sms_send/sms_submit/sms_cancel` 在用户显式操作下按 §3 的状态机发码、提交、取消。测试构建仍只解析工厂里的 fixture（默认 `None`），离线测试的隔离行为不变。公开版的端到端验收步骤见第 7 节。

## 1. 交付内容

| 层 | 文件 | 说明 |
| --- | --- | --- |
| 状态机 / 传输边界 | `rust/src/sms_login.rs` | `sms_begin` / `sms_send` / `sms_submit` / `sms_cancel`；provider 工厂；60 秒重发冷却、5 分钟验证码有效期、5 次提交上限；迟到与废弃回包丢弃 |
| 契约接入 | `rust/src/lib.rs` | 新增 op 与 `response` 分支、view 字段（`authMode`/`sms*`/`smsMaskedPhone`）、复用 `init` 设备注册、抽出 `accept_login` 供扫码与短信共用 |
| 生命周期 | `rust/src/auth_resume.rs` | 切后台即丢弃手机号与在途步骤（重发冷却保留） |
| ArkTS 传输 | `entry/src/main/ets/pages/AuthClient.ets` | `smsBegin/smsSend/smsSubmit/smsRetryDevices/smsCancel`；以“登录后的新鲜设备列表”为成功判据 |
| ArkTS 纯逻辑 | `entry/src/main/ets/pages/SmsLoginModel.ts` | 手机号/验证码规范化、按钮可用性、倒计时（无存储、无网络、无脱敏——脱敏在 Rust） |
| 界面 | `entry/src/main/ets/pages/Index.ets` | 默认仍为扫码；仅当 `smsSupported` 为真时出现入口与可输入的手机号/验证码面板；“设备未确认”面板 |
| 离线测试 | `scripts/test-sms-login.cjs` | 12 项 node:test 断言（模型、门控、provider 工厂、验收门槛、无日志/无 URL 泄露、无短信/通讯录权限） |
| 离线状态测试 | `scripts/test-sms-auth-state.cjs` | 7 项：用脚本化核心驱动真实 `AuthClient`/`SmsLoginModel`，覆盖挑战/限流后再提交无请求、普通错误码可纠正、设备确认时机与连点防重 |

## 2. Provider 注入是唯一入口

- `provider()` 是 `SmsContract` 进入 `Core` 的唯一路径；`SmsLogin::default()` 调用它，因此**正式 Core 的默认初始化就走工厂**，不是死代码也不是“将来某处手动塞进去”。
- `production_provider()` 返回 `Some(PRODUCTION_CONTRACT)`。发布构建里 `provider()` 解析到它，短信能力默认开启。
- 测试构建里 `provider()` 只返回 `test_fixture()`（未安装时为 `None`），不再回落到生产 provider，因此每个离线测试都确定、互不影响。
- 生产契约 `PRODUCTION_CONTRACT` 恒编译；参考数据 `REFERENCE_CONTRACT` 与测试种子 `install_test_provider()` 仍在 `#[cfg(test)]` 下编译，发布包内不存在。
- 第 4 节列出服务端契约，第 7 节列出端到端验收步骤。

## 3. 不变量（已在测试中断言）

- 仅手动：`sms_send`/`sms_submit` 必须带 `confirmed:true`，否则不发请求；发送失败不自动重发，验证失败不自动重试，也不自动提交。
- **两个时间预算各管各的**：重发冷却 60 秒（从**发起**那次请求起算）只约束“再要一条验证码”；验证码有效期 5 分钟只约束“提交”。冷却中照样能提交仍然有效的旧验证码，冷却结束即可重发，重发会作废旧验证码与旧次数。
- 防重复：在途请求期间再次发送直接被丢弃（不排队）；取消、切后台、切回扫码都**不会清掉重发冷却**，所以“取消再进”“后台再回”都绕不过限流；只有退出登录才整体清空（含冷却）。`429`/`challenge` 保留冷却，网络失败（服务器未作出决定）则清掉冷却以便立刻手动重试。
- 提交的手机号以核心内存为准：`sms_submit` 忽略客户端传来的任何手机号，只用那次成功发码时保留的号码；界面显示的脱敏号码来自 `view.smsMaskedPhone`（由 Rust 掩码），所以展示与请求不可能不一致。
- 本地有效期：验证码 5 分钟（`CODE_TTL_MS`），过期后不再提交，必须手动重发；提交失败但未过期仍可再改错重试，次数计满 5 次后转为 `attempts_exhausted`。
- 隐私：手机号与验证码只存在于本次 Rust 内存内，不持久化、不写日志、不拼接进 URL（两步都是 POST JSON body）；取消、切后台、退出登录、登录成功都会 `zeroize`。
  - ArkTS 侧字符串**不能**保证被擦除：页面只在后台/取消/切扫码时尽早丢弃输入引用（`clearSmsInputs`），请求体由既有传输在 `finally` 中置空。这里不宣称已擦除 ArkTS 堆内存。
- 迟到/废弃回包：`pending` 序列号 + `SmsLogin.inflight` + 会话代次三重校验，切扫码、取消、退出、后台之后再到的回包既不登录也不改状态。
- 失败语义：`429` → `rate_limited`；`401/403` 或响应带 `captcha/need_captcha/need_verify/challenge/risk_verify/verify_url` → `challenge`（不绕过人机校验，提示改用扫码）；`5xx`/传输错误 → `network_error`；`code!=0` → `rejected` 或 `attempts_exhausted`。
- **挑战与限流会结束这笔验证**：`challenge`/`429` 一律清掉验证码资格与手机号、并把 60 秒冷却重新计（`sms_close`），因此同一笔被挑战/被限流的事务既不能再次提交也不能立刻重发；核心与界面共用同一张“已关闭”状态表（`code_state_open` / `smsSubmitStateOpen`），核心在关闭态直接 `request=null`，界面按钮同时 disabled。只有退出登录才清空冷却。
- **普通错误仍可手动纠正**：`code!=0`（如验证码错误）、`network_error`、重发被冷却拦下时的 `cooldown` 都不关闭验证码资格，用户可在 5 分钟有效期内改数字重提，最多 5 次。
- **没有号码不发验证请求**：`sms_submit` 要求号码、有效验证码、未用尽的次数且不在关闭态，任何一项不满足都只回本地状态，不发网络请求（空号码 → `expired`）。
- 账号契约：短信成功复用扫码的 `accept_login`：必须同时有非空 `token`、`user_id`，且 token 载荷含非空 `csrf`，否则 `invalid_response` 且不写入任何字段（不猜测、不从其它字段拼凑）。已登录状态下拒绝进入短信流程，因此不会覆盖现有有效登录。
- **成功判据（本人设备列表）**：`smsSubmit` 先记录当前 `refreshes`（只在尚未挂起接受门时设置）；登录成功后再强制拉一次设备列表；只有“登录后收到过一次成功的设备列表响应”（`refreshes` 前进且非失败、非挂起、非在途）才返回 `true`。空列表、手机未被列为被控端都算有效；缓存、失败刷新、`current` 行数都不算。
- **设备确认只在拿到会话之后**：`smsLoginNeedsDevices()` 要求 `loggedIn` 为真，所以验证响应回来之前页面只显示“验证码校验中”，不会提前出现“正在确认自有设备”；拿到会话但没有新鲜列表时才显示确认面板（可重试、可退出改回扫码），且不跳设备页。
- **一次只提交一笔**：`smsSubmit` 用 `smsSubmitting` 互斥，连点时第二笔直接返回 `false`，既不新发验证请求也不覆写第一笔的设备确认基线。
- 复用既有逻辑：首次未注册设备沿用手写 `init` 注册（`/api/v1/device/{android,windows}/init`），注册成功后自动接续发码；设备列表、安全存储、退出、设备恢复与扫码流程代码未改动（扫码路径本身回归测试覆盖）。

## 4. Provider 契约（数据，非启用决定）

形态取自 MIT 许可的参考实现 `Jel1ySpot/openuur @ fdb95a0fd5e76a233d373deb2abad14afee3b42c`（`src/api/mod.rs` 的 `request_mobile_code` / `login_mobile`，`LICENSE` 为 MIT）：

- 发码：`POST /api/v1/security/mobile/code`，body `{"country_code":"86","mobile":…,"type":"login"}`
- 登录：`POST /api/v1/login/by_mobile`，body `{"country_code":"86","mobile":…,"code":…}`

仅记录契约形状，代码中以 `#[cfg(test)] REFERENCE_CONTRACT` 常量存在，只经 provider 工厂进入测试 Core。与参考实现的两点故意差异：
1. 参考实现用宽松递归查找 token/user_id；本实现沿用仓库既有扫码契约严格读取 `data.token`/`data.user_id`，缺字段即拒绝。
2. 参考实现未处理人机校验与限流；本实现显式区分 `challenge`/`rate_limited` 并只能由用户改走扫码。

`mcpol-studio/uurc-web` 仅作为字段与测试对照，未复制其代码；未使用 `Antman2023/UURemote-web`（无明确许可），未引入 Node/代理/APK 材料。

## 5. 登录界面

- 手机号与「获取验证码」同一行，号码栏显示 `+86`。冷却期间按钮显示 `重发 59s` 一类的剩余时间。
- 发码成功后，界面聚焦验证码输入框，并向下滚动以便操作提交按钮。输入聚焦时使用主题色描边。
- 验证码过期后仍可看到输入框和过期提示。过期和冷却用警告样式，挑战、限流和网络失败用错误样式。
- 登录页保留「改用扫码登录」。账号会话建立后，界面会等待一次成功的设备列表刷新。

## 6. 公开版离线验证

在仓库根目录运行以下命令。短信测试使用测试 provider 或脚本化响应。

```powershell
cargo test --manifest-path rust/Cargo.toml --locked --offline -j 2
node scripts/test-remote-recovery.cjs
node scripts/test-sms-login.cjs
node scripts/test-sms-auth-state.cjs
```

按公开构建流程编译及打包 Release。详见 [构建与发行](BUILD-RELEASE.md)。

## 7. 人工端到端验收

使用已签名的测试包和有权使用的测试账号与设备。

1. 在未登录状态选择「使用短信验证码登录」，输入手机号并手动获取验证码。
2. 手动提交收到的验证码，确认进入设备页并成功拉取本人设备列表。账号确实没有绑定设备时，成功返回的空列表也通过。
3. 复测冷却期内重发、冷却后旧码失效、五次错误提交、切后台后号码清除且冷却保留、切回扫码和退出登录。
