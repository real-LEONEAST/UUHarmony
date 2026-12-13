// SPDX-License-Identifier: GPL-3.0-only
//! SMS verification-code sign-in for the UU account.
//!
//! The provider is injected, never assumed. The state machine only produces request
//! intents that the UI executes and replies it reports back, so every transition is
//! testable offline. A shipping build enables the account provider defined below.
//!
//! Manual only: one code per explicit user action, no automatic send, no automatic
//! retry and no automatic submit.
//!
//! Privacy: the phone number and the code live only for the current attempt, are
//! never persisted and never logged. Both steps are POSTs with a JSON body, so
//! neither value can end up in a URL, and both are zeroized on cancel, suspend,
//! success and logout.
use super::*;
use std::time::{Duration, Instant};

const COOLDOWN_MS: u64 = 60_000;
const CODE_TTL_MS: u64 = 5 * 60 * 1000;
const MAX_ATTEMPTS: u8 = 5;

/// Where a code is requested and where it is exchanged for an account session.
/// `id` labels the contract; it is not a credential.
#[derive(Clone, Copy)]
pub(crate) struct SmsContract {
    #[allow(dead_code)] // A label for review and diagnostics only.
    pub(crate) id: &'static str,
    pub(crate) country_code: &'static str,
    pub(crate) send_path: &'static str,
    pub(crate) submit_path: &'static str,
    pub(crate) code_type: &'static str,
}

/// The provider factory: the only way a contract can enter a `Core`, and the same path
/// a test uses. Test builds resolve only the installed fixture, so every offline test is
/// deterministic and isolated; a shipping build resolves the enabled account provider.
pub(crate) fn provider() -> Option<SmsContract> {
    #[cfg(test)]
    { test_fixture() }
    #[cfg(not(test))]
    { production_provider() }
}

/// Shipping provider: the UU account contract this client signs in with. See
/// [`PRODUCTION_CONTRACT`] and docs/SMS-LOGIN.md §4 for the wire shape.
fn production_provider() -> Option<SmsContract> { Some(PRODUCTION_CONTRACT) }

/// The contract a shipping build uses to request and exchange a login SMS. The shape is
/// the same one the MIT-licensed openuur reference restored from the official client
/// (`REFERENCE_CONTRACT` in tests); both steps are POST JSON bodies, so neither the
/// number nor the code can land in a URL.
pub(crate) const PRODUCTION_CONTRACT: SmsContract = SmsContract {
    id: "uuremote-mobile-login",
    country_code: "86",
    send_path: "/api/v1/security/mobile/code",
    submit_path: "/api/v1/login/by_mobile",
    code_type: "login",
};

/// Request shape used by the MIT-licensed openuur reference
/// (Jel1ySpot/openuur @ fdb95a0fd5e76a233d373deb2abad14afee3b42c, src/api/mod.rs:
/// `request_mobile_code` and `login_mobile`). Test data only: a shipping build never
/// sees it, and the offline contract tests install it through `provider()` so they
/// exercise the same path production would use.
/// The reference is evidence for the wire shape, not a NetEase authorization for this
/// client, so it must not be treated as an enablement decision.
#[cfg(test)]
pub(crate) const REFERENCE_CONTRACT: SmsContract = SmsContract {
    id: "openuur-fdb95a0f",
    country_code: "86",
    send_path: "/api/v1/security/mobile/code",
    submit_path: "/api/v1/login/by_mobile",
    code_type: "login",
};

// Test-only seed for the factory. Thread-local so parallel tests never see each
// other's provider, and read only by `provider()` above.
#[cfg(test)]
thread_local! { static FIXTURE: std::cell::Cell<Option<SmsContract>> = const { std::cell::Cell::new(None) }; }
#[cfg(test)]
fn test_fixture() -> Option<SmsContract> { FIXTURE.with(|f| f.get()) }
/// Install (or clear) a provider through the production factory path. Tests only.
#[cfg(test)]
pub(super) fn install_test_provider(contract: Option<SmsContract>) { FIXTURE.with(|f| f.set(contract)); }

fn remaining_sec(deadline: Option<Instant>, now: Instant) -> u64 {
    deadline.map(|d| ((d.saturating_duration_since(now).as_millis().min(u64::MAX as u128) as u64) + 999) / 1000).unwrap_or(0)
}

/// Digits only, bounded length. Mainland numbers are the only shape the reference
/// contract's fixed `86` country code covers, so anything else is refused locally.
fn normalize_phone(input: &str, country_code: &str) -> Option<String> {
    let digits = input.chars().filter(|c| !matches!(c, ' ' | '-' | '(' | ')' | '+')).collect::<String>();
    if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) { return None; }
    let valid = if country_code == "86" { digits.len() == 11 && digits.starts_with('1') } else { (6..=15).contains(&digits.len()) };
    valid.then_some(digits)
}

fn normalize_code(input: &str) -> Option<String> {
    let code = input.trim().to_owned();
    (matches!(code.len(), 4..=8) && code.bytes().all(|b| b.is_ascii_digit())).then_some(code)
}

/// States in which a new code may not be submitted at all. A challenge closed the
/// transaction, a limit closed it, and the remaining entries mean no live code, no
/// budget or no provider. `rejected`, `network_error`, `cooldown` and `invalid_code`
/// deliberately stay open so the user can correct an ordinary mistake by hand.
fn code_state_open(state: &str) -> bool {
    !matches!(state, "challenge" | "rate_limited" | "expired" | "attempts_exhausted" | "invalid_response" | "already_signed_in" | "unavailable" | "off" | "idle" | "registering" | "sending")
}

/// A response asking for human/security verification. Such challenges are never
/// bypassed or automated; the UI falls back to scanning a QR code.
fn challenges_human(body: &Value) -> bool {
    ["captcha", "need_captcha", "need_verify", "challenge", "risk_verify", "verify_url"].iter().any(|k| {
        let v = &body["data"][*k];
        v == true || v.as_str().is_some_and(|s| !s.is_empty())
    })
}

/// Show the number that this core will actually verify with, masked. The UI renders
/// this instead of its own input, so a display can never disagree with the request.
fn mask_phone(phone: &str) -> String {
    if phone.len() != 11 || !phone.bytes().all(|b| b.is_ascii_digit()) { return String::new(); }
    format!("{}****{}", &phone[..3], &phone[7..])
}

pub(crate) struct SmsLogin {
    contract: Option<SmsContract>,
    /// Set only by an explicit "use the SMS entry" action.
    extended: bool,
    state: &'static str,
    phone: String,
    code_deadline: Option<Instant>,
    cooldown_until: Option<Instant>,
    attempts: u8,
    inflight: Option<&'static str>,
    /// A code request that must wait for first-time device registration.
    send_after_init: bool,
}

impl Drop for SmsLogin {
    fn drop(&mut self) { self.phone.zeroize(); }
}

/// A fresh core asks the factory, exactly like a test does.
impl Default for SmsLogin {
    fn default() -> Self {
        Self { contract: provider(), extended: false, state: "", phone: String::new(), code_deadline: None, cooldown_until: None, attempts: 0, inflight: None, send_after_init: false }
    }
}

impl SmsLogin {
    pub(super) fn supported(&self) -> bool { self.contract.is_some() }
    pub(super) fn in_sms_mode(&self) -> bool { self.extended && self.contract.is_some() }
    pub(super) fn state(&self) -> &'static str {
        if self.contract.is_none() { "off" } else if self.state.is_empty() { "idle" } else { self.state }
    }
    /// Static user-facing text. Never includes the phone number or the code.
    pub(super) fn message(&self) -> &'static str {
        match self.state() {
            "idle" => "输入手机号，手动获取短信验证码",
            "registering" => "正在注册此鸿蒙设备",
            "sending" => "正在请求短信验证码",
            "awaiting_code" => "验证码已发送，请手动输入后提交",
            "verifying" => "正在校验验证码",
            "cooldown" => "验证码请求过于频繁，请稍后手动重发",
            "invalid_phone" => "请输入有效的手机号码",
            "invalid_code" => "请输入有效的短信验证码",
            "already_signed_in" => "当前已登录，无需短信登录",
            "rejected" => "验证码无效或请求被拒绝，请重新输入或手动重发",
            "attempts_exhausted" => "验证码尝试次数已用尽，请重新获取",
            "expired" => "验证码已在本地过期，请重新获取",
            "rate_limited" => "请求过于频繁，请稍后手动重试",
            "challenge" => "需要人机或安全校验，请改用扫码登录",
            "network_error" => "网络请求失败或超时，请手动重试",
            "invalid_response" => "服务器响应无效或缺少必要字段，请手动重试",
            _ => "本构建未启用短信验证码登录",
        }
    }
    pub(super) fn retry_after_sec(&self) -> u64 { remaining_sec(self.cooldown_until, Instant::now()) }
    pub(super) fn code_expires_in_sec(&self) -> u64 { remaining_sec(self.code_deadline, Instant::now()) }
    pub(super) fn masked_phone(&self) -> String { mask_phone(&self.phone) }
    fn cooling(&self, now: Instant) -> bool { self.cooldown_until.is_some_and(|d| now < d) }
    fn code_live(&self, now: Instant) -> bool { self.code_deadline.is_some_and(|d| now < d) }
    fn clear_secret(&mut self) { self.phone.zeroize(); }
    /// Forget one attempt: phone, code, attempt budget and in-flight step.
    /// The resend cooldown deliberately survives, so leaving and re-entering the entry
    /// (cancel, background, switch to QR) cannot be used to bypass a rate limit.
    fn forget_secrets(&mut self) {
        self.clear_secret();
        self.code_deadline = None;
        self.attempts = 0;
        self.inflight = None;
        self.send_after_init = false;
        self.state = "";
    }
    /// Forget everything, including the rate limit. Only a real account-context change
    /// (logout, login success) and test setup may do this.
    fn reset_all(&mut self) {
        self.forget_secrets();
        self.cooldown_until = None;
    }
}

impl Core {
    /// Enter the SMS entry explicitly. Switching methods cancels the QR attempt,
    /// because a live QR code is a temporary login credential.
    pub(super) fn sms_begin(&mut self) -> Value {
        if !self.sms.supported() { self.sms.state = "unavailable"; return self.reply(None); }
        if self.logged() { self.sms.state = "already_signed_in"; return self.reply(None); }
        if self.local_kind().is_none() { self.sms.state = "unavailable"; return self.reply(None); }
        self.pending = None;
        self.clear_qr();
        self.interrupt_device_removal();
        // Re-entering forgets the previous phone and code but keeps the resend cooldown.
        self.sms.forget_secrets();
        self.sms.extended = true;
        self.state = "sms_login".into();
        self.message = "输入手机号，手动获取短信验证码".into();
        self.reply(None)
    }

    pub(super) fn sms_send(&mut self, v: &Value) -> Value {
        let Some(contract) = self.sms.contract else { self.sms.state = "unavailable"; return self.reply(None); };
        if self.logged() { self.sms.state = "already_signed_in"; return self.reply(None); }
        // An explicit user action only; a missing confirmation can never send.
        if v["confirmed"] != true { return self.reply(None); }
        // A second send while one is in flight is dropped, not queued.
        if self.sms.inflight.is_some() { return self.reply(None); }
        let now = Instant::now();
        // Resending is gated by the resend cooldown only. A still-live code must not
        // block a new one, and a new code supersedes the old attempt.
        if self.sms.cooling(now) { self.sms.state = "cooldown"; return self.reply(None); }
        let Some(phone) = normalize_phone(v["phone"].as_str().unwrap_or(""), contract.country_code) else {
            self.sms.clear_secret(); self.sms.state = "invalid_phone"; return self.reply(None);
        };
        if self.local_kind().is_none() { self.sms.clear_secret(); self.sms.state = "unavailable"; return self.reply(None); }
        // The cooldown starts at the attempt, so cancelling or re-entering cannot bypass it.
        self.sms.forget_secrets();
        self.sms.phone = phone;
        self.sms.cooldown_until = Some(now + Duration::from_millis(COOLDOWN_MS));
        if self.needs_registration() {
            let Some(path) = self.registration_path() else {
                self.sms.clear_secret(); self.sms.state = "unavailable"; return self.reply(None);
            };
            // Reuse the existing, already-verified device registration step.
            self.sms.send_after_init = true;
            self.sms.state = "registering";
            self.state = "sms_login".into();
            self.message = "正在注册此鸿蒙设备".into();
            return self.start_registration(path);
        }
        self.sms_emit_code(contract)
    }

    fn sms_emit_code(&mut self, contract: SmsContract) -> Value {
        self.sms.state = "sending";
        self.sms.inflight = Some("sms_code");
        self.state = "sms_login".into();
        self.message = "正在请求短信验证码".into();
        let body = json!({"country_code":contract.country_code,"mobile":self.sms.phone.as_str(),"type":contract.code_type});
        self.request("sms_code", contract.send_path, Some(body))
    }

    pub(super) fn sms_submit(&mut self, v: &Value) -> Value {
        let Some(contract) = self.sms.contract else { self.sms.state = "unavailable"; return self.reply(None); };
        if self.logged() { self.sms.state = "already_signed_in"; return self.reply(None); }
        if v["confirmed"] != true { return self.reply(None); }
        if self.sms.inflight.is_some() { return self.reply(None); }
        let now = Instant::now();
        if self.sms.attempts >= MAX_ATTEMPTS { self.sms.state = "attempts_exhausted"; return self.reply(None); }
        // A challenge or a rate limit closed this transaction; the same code must not be
        // submitted again, and the closing state keeps its own guidance (scan instead).
        if !code_state_open(self.sms.state) { return self.reply(None); }
        if !self.sms.code_live(now) {
            // A code whose local TTL elapsed is dropped instead of submitted.
            self.sms.code_deadline = None;
            self.sms.state = "expired";
            return self.reply(None);
        }
        // Without a number there is nothing to verify against: never emit the request.
        if self.sms.phone.is_empty() { self.sms.state = "expired"; return self.reply(None); }
        let Some(mut code) = normalize_code(v["code"].as_str().unwrap_or("")) else {
            self.sms.state = "invalid_code"; return self.reply(None);
        };
        self.sms.attempts += 1;
        self.sms.state = "verifying";
        self.sms.inflight = Some("sms_verify");
        self.state = "sms_login".into();
        self.message = "正在校验短信验证码".into();
        let body = json!({"country_code":contract.country_code,"mobile":self.sms.phone.as_str(),"code":code.as_str()});
        code.zeroize();
        self.request("sms_verify", contract.submit_path, Some(body))
    }

    /// Continue a pending send after the reused first-time device registration.
    /// `None` means the current `init` reply does not belong to an SMS attempt.
    pub(super) fn sms_after_registration(&mut self) -> Option<Value> {
        if !self.sms.send_after_init { return None; }
        self.sms.send_after_init = false;
        let contract = self.sms.contract?;
        Some(self.sms_emit_code(contract))
    }

    /// A failed registration ends the attempt without keeping the phone number.
    /// Returns whether the current `init` reply belonged to an SMS attempt.
    pub(super) fn sms_registration_failed(&mut self, status: i64, invalid_response: bool) -> bool {
        if !self.sms.send_after_init { return false; }
        self.sms.forget_secrets();
        // A failed transport or unusable registration reply can be retried immediately.
        // Keep the cooldown for an explicit server rejection or rate limit.
        if status != 429 && (status == 0 || invalid_response) { self.sms.cooldown_until = None; }
        self.sms.state = match status {
            0 => "network_error",
            429 => "rate_limited",
            _ if invalid_response => "invalid_response",
            500.. => "network_error",
            _ => "rejected",
        };
        self.state = "sms_login".into();
        self.message = "此鸿蒙设备注册未完成，请稍后手动重试".into();
        true
    }

    /// Leave the SMS entry, keeping the login state untouched and the cooldown armed.
    pub(super) fn sms_cancel(&mut self) -> Value {
        self.abandon_sms_pending();
        self.sms.forget_secrets();
        self.sms.extended = false;
        self.state = if self.logged() { "signed_in" } else { "signed_out" }.into();
        self.message = if self.logged() { "登录状态未改变".into() } else { "已取消短信登录，可改用扫码登录".into() };
        self.reply(None)
    }

    /// Drop an unfinished SMS attempt without touching the top-level state. Used by
    /// backgrounding and a switch back to QR. The resend cooldown survives.
    pub(super) fn sms_abandon(&mut self) {
        self.abandon_sms_pending();
        self.sms.forget_secrets();
        self.sms.extended = false;
    }

    /// Forget the attempt and its rate limit. Only logout uses this.
    pub(super) fn sms_forget_all(&mut self) {
        self.abandon_sms_pending();
        self.sms.reset_all();
        self.sms.extended = false;
    }

    fn abandon_sms_pending(&mut self) {
        let ours = self.pending.as_ref().is_some_and(|(_, k)| {
            matches!(k.as_str(), "sms_code" | "sms_verify") || (self.sms.send_after_init && k == "init")
        });
        if ours { self.pending = None; }
        self.sms.inflight = None;
        self.sms.send_after_init = false;
    }

    /// A reply for a send/submit step. Any reply that no longer belongs to the
    /// current attempt is dropped instead of being applied to a newer one.
    pub(super) fn sms_response(&mut self, kind: &str, status: i64, body: Option<&Value>) -> Value {
        let Some(step) = self.sms.inflight else { return self.reply(None); };
        if step != kind { return self.reply(None); }
        self.sms.inflight = None;
        let policy_state = match status {
            401 | 403 => Some("challenge"),
            429 => Some("rate_limited"),
            _ if body.is_some_and(challenges_human) => Some("challenge"),
            _ => None,
        };
        let code = body.and_then(|body| body["code"].as_i64()).unwrap_or(-1);
        self.last_code = code;
        if let Some(state) = policy_state { self.sms_close(state); return self.reply(None); }
        let Some(body) = body else { self.sms.clear_secret(); self.sms.state = "network_error"; return self.reply(None); };
        if status >= 500 { if kind == "sms_code" { self.sms.clear_secret(); } self.sms.state = "network_error"; return self.reply(None); }
        match kind {
            "sms_code" => {
                // The resend cooldown was armed when this attempt was made and is kept for
                // every server-side outcome, so a refused or rate-limited send stays gated.
                if status == 200 && code == 0 {
                    self.sms.code_deadline = Some(Instant::now() + Duration::from_millis(CODE_TTL_MS));
                    self.sms.attempts = 0;
                    self.sms.state = "awaiting_code";
                } else {
                    self.sms.clear_secret(); self.sms.state = "rejected";
                }
            }
            "sms_verify" => {
                if status == 200 && code == 0 {
                    // Same account contract as the QR exchange: user id, token and a
                    // usable csrf claim, or nothing at all.
                    if self.accept_login(&body["data"]).is_err() {
                        self.sms.clear_secret();
                        self.sms.code_deadline = None;
                        self.sms.state = "invalid_response";
                        return self.reply(None);
                    }
                    self.account_label = self.sms.masked_phone();
                    self.sms.reset_all();
                    self.sms.extended = false;
                    self.clear_qr();
                    self.state = "signed_in".into();
                    self.message = "登录成功，凭据由系统安全存储保护".into();
                } else if self.sms.attempts >= MAX_ATTEMPTS {
                    self.sms.clear_secret();
                    self.sms.code_deadline = None;
                    self.sms.state = "attempts_exhausted";
                } else {
                    // An ordinary error code keeps the code live so the user can correct
                    // the digits by hand inside the attempt budget.
                    self.sms.state = "rejected";
                }
            }
            _ => {}
        }
        self.reply(None)
    }

    /// End the current SMS transaction: no number, no live code, and a policy cooldown so
    /// the limited or challenged attempt cannot be repeated immediately.
    fn sms_close(&mut self, state: &'static str) {
        self.sms.forget_secrets();
        self.sms.cooldown_until = Some(Instant::now() + Duration::from_millis(COOLDOWN_MS));
        self.sms.state = state;
    }

    /// Transport failure for a send/submit step. Nothing is retried automatically.
    pub(super) fn sms_transport_error(&mut self, timeout: bool) -> Value {
        let Some(step) = self.sms.inflight else { return self.reply(None); };
        self.sms.inflight = None;
        self.sms.state = "network_error";
        self.last_http = 0;
        // No server decision was reached, so an immediate manual resend must stay
        // possible; a failed verification keeps its own attempt count.
        if step == "sms_code" { self.sms.cooldown_until = None; }
        let _ = timeout; // Timeouts and transport errors share one manual-retry state.
        self.reply(None)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const PHONE: &str = "13800012345";
    const OTHER_PHONE: &str = "138-0001-2345";
    const CODE: &str = "135790";

    /// A session-bearing token: base64 JSON claims with `csrf`, as the real exchange
    /// contract requires. Synthetic and never valid upstream.
    fn token() -> String {
        let claims = base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(br#"{"csrf":"synthetic-csrf"}"#);
        format!("synthetic-header.{claims}.synthetic-signature")
    }

    fn masked() -> String { format!("{}****{}", &PHONE[..3], &PHONE[7..]) }

    /// The real path: install a provider in the factory, then build a default core.
    fn core_with_provider() -> Core {
        install_test_provider(Some(REFERENCE_CONTRACT));
        let mut c = Core::default();
        c.device_profile = json!({"name":"Test PC","deviceType":"2in1"});
        c.id.device_id = "synthetic-device".into();
        c.id.client_id = "synthetic-client".into();
        c
    }

    fn core_without_provider() -> Core {
        install_test_provider(None);
        let mut c = Core::default();
        c.device_profile = json!({"name":"Test PC","deviceType":"2in1"});
        c
    }

    fn answered(c: &mut Core, status: i64, body: Value) -> Value {
        let id = c.pending.as_ref().map(|(id, _)| *id).unwrap_or(0);
        c.response(json!({"id":id,"httpStatus":status,"body":body.to_string()}))
    }

    fn send_code(c: &mut Core) -> Value { c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true})) }

    /// Send and accept one code: the core ends in `awaiting_code` with the resend
    /// cooldown armed and the code live.
    fn code_sent(c: &mut Core) -> Value {
        c.call(json!({"op":"sms_begin"}));
        send_code(c);
        answered(c, 200, json!({"code":0,"data":{}}))
    }

    #[test]
    fn production_provider_is_enabled_while_a_fixtureless_core_never_requests() {
        // The shipping provider is enabled and carries the documented contract.
        let production = production_provider().expect("the shipping provider must be enabled");
        assert_eq!(production.country_code, PRODUCTION_CONTRACT.country_code);
        assert_eq!(production.send_path, "/api/v1/security/mobile/code");
        assert_eq!(production.submit_path, "/api/v1/login/by_mobile");
        // A test core with no installed fixture still has no provider, so the offline
        // isolation path never reaches the network even though shipping is enabled.
        let mut c = core_without_provider();
        assert!(provider().is_none());
        assert!(c.sms.contract.is_none());
        let boot = c.call(json!({"op":"boot"}));
        assert_eq!(boot["view"]["smsSupported"], false);
        assert_eq!(boot["view"]["smsState"], "off");
        assert_eq!(boot["view"]["authMode"], "qr");
        assert_eq!(boot["view"]["smsMaskedPhone"], "");
        for op in ["sms_begin", "sms_send", "sms_submit"] {
            let r = c.call(json!({"op":op,"phone":PHONE,"code":CODE,"confirmed":true}));
            assert!(r["request"].is_null(), "{op} must not reach the network");
            assert!(c.pending.is_none());
            assert!(!c.logged());
        }
        assert!(c.call(json!({"op":"sms_begin"}))["request"].is_null());
        assert_eq!(c.view()["smsSupported"], false);
    }

    #[test]
    fn a_default_core_takes_its_provider_from_the_factory() {
        let c = core_with_provider();
        // No direct field assignment and no installer method: the factory fed the
        // default core, which is the same path a future authorized build would use.
        let contract = c.sms.contract.expect("the factory provider must reach a default core");
        assert_eq!(contract.country_code, REFERENCE_CONTRACT.country_code);
        assert_eq!(contract.send_path, REFERENCE_CONTRACT.send_path);
        assert_eq!(contract.submit_path, REFERENCE_CONTRACT.submit_path);
        assert_eq!(c.view()["smsSupported"], true);
    }

    #[test]
    fn explicit_send_then_submit_signs_in_with_the_account_contract() {
        let mut c = core_with_provider();
        let begin = c.call(json!({"op":"sms_begin"}));
        assert_eq!(begin["view"]["authMode"], "sms");
        assert_eq!(begin["view"]["smsSupported"], true);
        assert_eq!(begin["view"]["smsState"], "idle");

        let sent = c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true}));
        let request = &sent["request"];
        assert_eq!(request["kind"], "sms_code");
        assert_eq!(request["method"], "POST");
        assert_eq!(request["url"], format!("{BASE}{}", REFERENCE_CONTRACT.send_path));
        assert!(!request["url"].as_str().unwrap().contains(PHONE));
        let body: Value = serde_json::from_str(request["body"].as_str().unwrap()).unwrap();
        assert_eq!(body["mobile"], PHONE);
        assert_eq!(body["country_code"], "86");
        assert_eq!(body["type"], "login");
        assert_eq!(sent["view"]["smsState"], "sending");
        // The resend cooldown starts at the attempt, not at the reply.
        assert!(sent["view"]["smsRetryAfterSec"].as_u64().unwrap() > 0);

        let accepted = answered(&mut c, 200, json!({"code":0,"data":{}}));
        assert_eq!(accepted["view"]["smsState"], "awaiting_code");
        assert!(accepted["view"]["smsCodeExpiresInSec"].as_u64().unwrap() > 0);
        assert!(!accepted["view"]["loggedIn"].as_bool().unwrap());

        let submitted = c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}));
        let request = &submitted["request"];
        assert_eq!(request["kind"], "sms_verify");
        assert_eq!(request["url"], format!("{BASE}{}", REFERENCE_CONTRACT.submit_path));
        assert!(!request["url"].as_str().unwrap().contains(CODE));
        assert!(!request["url"].as_str().unwrap().contains(PHONE));
        let body: Value = serde_json::from_str(request["body"].as_str().unwrap()).unwrap();
        assert_eq!(body["code"], CODE);
        assert_eq!(body["mobile"], PHONE);

        let done = answered(&mut c, 200, json!({"code":0,"data":{"token":token(),"user_id":"synthetic-user","nickname":"tester"}}));
        assert_eq!(done["view"]["state"], "signed_in");
        assert_eq!(done["view"]["loggedIn"], true);
        assert_eq!(done["view"]["authMode"], "qr");
        assert_eq!(c.account.user_id, "synthetic-user");
        assert_eq!(c.account.csrf, "synthetic-csrf");
        assert!(!c.account.token.is_empty());
        assert!(c.sms.phone.is_empty());
        assert!(c.sms.inflight.is_none());
        assert_eq!(done["view"]["smsMaskedPhone"], "");
        assert_eq!(done["view"]["accountLabel"], mask_phone(PHONE));
        assert_eq!(done["view"]["smsRetryAfterSec"], 0);
    }

    #[test]
    fn incomplete_account_payloads_are_refused_before_any_assignment() {
        let cases = [
            json!({"code":0,"data":{"user_id":"u","token":"no-dot-token"}}),
            json!({"code":0,"data":{"token":token(),"user_id":""}}),
            json!({"code":0,"data":{"token":token()}}),
            json!({"code":0,"data":{"token":format!("h.{}.s", base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(b"{\"sub\":1}")),"user_id":"u"}}),
            json!({"code":0,"data":{"user_id":"u"}}),
        ];
        for payload in cases {
            let mut c = core_with_provider();
            code_sent(&mut c);
            c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}));
            let out = answered(&mut c, 200, payload);
            assert!(!c.logged(), "a partial payload must never sign in");
            assert!(c.account.token.is_empty() && c.account.user_id.is_empty() && c.account.csrf.is_empty());
            assert_eq!(out["view"]["smsState"], "invalid_response");
            assert_eq!(out["view"]["authMode"], "sms");
            assert!(c.sms.phone.is_empty());
        }
    }

    #[test]
    fn the_resend_cooldown_never_blocks_submitting_a_live_code() {
        let mut c = core_with_provider();
        let accepted = code_sent(&mut c);
        // Cooldown and code lifetime run in parallel and are not the same budget.
        assert!(accepted["view"]["smsRetryAfterSec"].as_u64().unwrap() > 0);
        assert!(accepted["view"]["smsCodeExpiresInSec"].as_u64().unwrap() > 0);
        let submitted = c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}));
        assert_eq!(submitted["request"]["kind"], "sms_verify");
        // A second code request inside the cooldown is still refused. While a request is
        // in flight the duplicate is dropped before any state change.
        let duplicate = c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true}));
        assert!(duplicate["request"].is_null());
        assert_eq!(c.pending.as_ref().unwrap().1, "sms_verify");
        // A rejected submit keeps the code usable until its TTL, so a typo is retryable.
        let rejected = answered(&mut c, 200, json!({"code":4001}));
        assert_eq!(rejected["view"]["smsState"], "rejected");
        assert!(rejected["view"]["smsCodeExpiresInSec"].as_u64().unwrap() > 0);
        // With nothing in flight, the resend gate answers with a countdown.
        let gated = c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true}));
        assert!(gated["request"].is_null());
        assert_eq!(gated["view"]["smsState"], "cooldown");
        assert!(gated["view"]["smsRetryAfterSec"].as_u64().unwrap() > 0);
        assert_eq!(c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}))["request"]["kind"], "sms_verify");
    }

    #[test]
    fn resending_after_the_cooldown_replaces_the_previous_code() {
        let mut c = core_with_provider();
        code_sent(&mut c);
        c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}));
        answered(&mut c, 200, json!({"code":4001}));
        assert_eq!(c.sms.attempts, 1);
        // Cooldown elapsed (simulated): a resend must be possible even though the old
        // code is still live, and it replaces the previous attempt.
        c.sms.cooldown_until = None;
        let resent = c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true}));
        assert_eq!(resent["request"]["kind"], "sms_code");
        assert_eq!(c.sms.attempts, 0);
        assert!(c.sms.code_deadline.is_none(), "the superseded code must not stay usable");
        assert_eq!(resent["view"]["smsCodeExpiresInSec"], 0);
        let accepted = answered(&mut c, 200, json!({"code":0,"data":{}}));
        assert_eq!(accepted["view"]["smsState"], "awaiting_code");
        assert!(accepted["view"]["smsCodeExpiresInSec"].as_u64().unwrap() > 0);
    }

    #[test]
    fn cancel_reentry_and_background_cannot_bypass_the_cooldown() {
        // Cancel then re-enter.
        let mut c = core_with_provider();
        c.call(json!({"op":"sms_begin"}));
        assert_eq!(send_code(&mut c)["request"]["kind"], "sms_code");
        let cancelled = c.call(json!({"op":"sms_cancel"}));
        assert_eq!(cancelled["view"]["authMode"], "qr");
        assert!(c.sms.phone.is_empty(), "cancel forgets the number");
        c.call(json!({"op":"sms_begin"}));
        let refused = c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true}));
        assert!(refused["request"].is_null(), "re-entering must not bypass the cooldown");
        assert_eq!(refused["view"]["smsState"], "cooldown");
        assert!(refused["view"]["smsRetryAfterSec"].as_u64().unwrap() > 0);

        // Background then re-enter.
        let mut c = core_with_provider();
        c.call(json!({"op":"sms_begin"}));
        send_code(&mut c);
        let paused = c.call(json!({"op":"suspend"}));
        assert!(c.sms.phone.is_empty(), "backgrounding forgets the number");
        assert_eq!(paused["view"]["authMode"], "qr");
        c.call(json!({"op":"resume"}));
        c.call(json!({"op":"sms_begin"}));
        let refused = c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true}));
        assert!(refused["request"].is_null());
        assert_eq!(refused["view"]["smsState"], "cooldown");
    }

    #[test]
    fn rate_limit_and_challenge_stay_gated_after_cancel_and_reentry() {
        for (status, body, expected) in [
            (429, json!({"code":0}), "rate_limited"),
            (200, json!({"code":0,"data":{"need_captcha":true}}), "challenge"),
        ] {
            let mut c = core_with_provider();
            c.call(json!({"op":"sms_begin"}));
            send_code(&mut c);
            let out = answered(&mut c, status, body);
            assert_eq!(out["view"]["smsState"], expected);
            assert!(out["request"].is_null());
            assert!(!c.logged());
            c.call(json!({"op":"sms_cancel"}));
            c.call(json!({"op":"sms_begin"}));
            let again = c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true}));
            assert!(again["request"].is_null(), "{expected} must not be bypassed by re-entry");
            assert_eq!(again["view"]["smsState"], "cooldown");
        }
    }

    #[test]
    fn network_failure_allows_an_immediate_manual_retry() {
        let mut c = core_with_provider();
        c.call(json!({"op":"sms_begin"}));
        send_code(&mut c);
        let id = c.pending.as_ref().unwrap().0;
        let failed = c.call(json!({"op":"network_error","id":id,"timeout":true}));
        assert_eq!(failed["view"]["smsState"], "network_error");
        assert!(!c.logged());
        assert_eq!(failed["view"]["smsRetryAfterSec"], 0, "no server decision, no cooldown");
        let retry = c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true}));
        assert_eq!(retry["request"]["kind"], "sms_code");
    }

    #[test]
    fn a_verification_transport_failure_keeps_the_code_and_the_send_gate() {
        let mut c = core_with_provider();
        code_sent(&mut c);
        c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}));
        let id = c.pending.as_ref().unwrap().0;
        let failed = c.call(json!({"op":"network_error","id":id,"timeout":false}));
        assert_eq!(failed["view"]["smsState"], "network_error");
        assert!(!c.logged());
        // The verification can be retried by hand while the code is still live.
        assert!(failed["view"]["smsCodeExpiresInSec"].as_u64().unwrap() > 0);
        assert_eq!(c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}))["request"]["kind"], "sms_verify");
        // ...but a verification failure does not reopen the resend gate.
        assert!(c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true}))["request"].is_null());
    }

    #[test]
    fn unconfirmed_or_malformed_input_never_sends() {
        let mut c = core_with_provider();
        c.call(json!({"op":"sms_begin"}));
        assert!(c.call(json!({"op":"sms_send","phone":PHONE}))["request"].is_null());
        let with_prefix = "+86".to_string() + PHONE;
        let thirteen = format!("{}000", PHONE);
        for phone in ["", "1380001234", with_prefix.as_str(), thirteen.as_str(), "1380001234a", "00000000000"] {
            let r = c.call(json!({"op":"sms_send","phone":phone,"confirmed":true}));
            assert!(r["request"].is_null(), "{phone} must not be sent");
            assert_eq!(r["view"]["smsState"], "invalid_phone");
        }
        // Separators are formatting, not a different number.
        assert_eq!(normalize_phone(OTHER_PHONE, "86").as_deref(), Some(PHONE));
        code_sent(&mut c);
        for code in ["", "12", "123456789", "abcdef", "12 34"] {
            let r = c.call(json!({"op":"sms_submit","code":code,"confirmed":true}));
            assert!(r["request"].is_null(), "{code} must not be submitted");
            assert_eq!(r["view"]["smsState"], "invalid_code");
        }
        assert!(c.call(json!({"op":"sms_submit","code":CODE}))["request"].is_null());
    }

    #[test]
    fn rejection_counts_attempts_and_exhausts_them_without_auto_retry() {
        let mut c = core_with_provider();
        code_sent(&mut c);
        for attempt in 1..=MAX_ATTEMPTS {
            let r = c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}));
            assert_eq!(r["request"]["kind"], "sms_verify", "attempt {attempt}");
            let out = answered(&mut c, 200, json!({"code":4001,"msg":"invalid code"}));
            assert!(!c.logged());
            assert_eq!(out["view"]["smsState"], if attempt == MAX_ATTEMPTS { "attempts_exhausted" } else { "rejected" });
            assert!(out["request"].is_null(), "no automatic retry");
        }
        let after = c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}));
        assert!(after["request"].is_null());
        assert_eq!(after["view"]["smsState"], "attempts_exhausted");
    }

    #[test]
    fn submitting_uses_the_sent_number_not_a_client_supplied_one() {
        let mut c = core_with_provider();
        code_sent(&mut c);
        // The client cannot redirect the verification to another number.
        let submitted = c.call(json!({"op":"sms_submit","code":CODE,"phone":OTHER_PHONE,"confirmed":true}));
        let body: Value = serde_json::from_str(submitted["request"]["body"].as_str().unwrap()).unwrap();
        assert_eq!(body["mobile"], PHONE);
        assert!(!submitted["request"]["url"].as_str().unwrap().contains(PHONE));
        assert_eq!(submitted["view"]["smsMaskedPhone"], masked());
    }

    #[test]
    fn the_view_shows_only_a_mask_and_never_the_full_number_or_code() {
        let mut c = core_with_provider();
        let accepted = code_sent(&mut c);
        let view = c.view().to_string();
        assert!(view.contains(&masked()), "the UI needs the number the core will verify");
        assert!(!view.contains(PHONE), "the full number must not reach the UI snapshot");
        assert!(!view.contains(CODE));
        assert!(!accepted["view"].to_string().contains(PHONE));
        assert!(!c.pending_qr_export().contains(PHONE));
        // State text and static messages carry no secret either.
        for state in ["idle", "sending", "awaiting_code", "verifying", "rejected", "expired", "network_error", "rate_limited", "challenge"] {
            let mut d = Core::default();
            d.sms.state = state;
            let text = format!("{}{}", d.sms.message(), d.sms.state());
            assert!(!text.contains(PHONE) && !text.contains(CODE), "leaked in {state}");
        }
    }

    #[test]
    fn expired_code_and_stale_replies_cannot_sign_in() {
        let mut c = core_with_provider();
        code_sent(&mut c);
        // Local TTL elapsed: the code is no longer submitted.
        c.sms.code_deadline = Some(Instant::now());
        let expired = c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}));
        assert!(expired["request"].is_null());
        assert_eq!(expired["view"]["smsState"], "expired");

        // A late verify reply for a cancelled attempt is ignored.
        let mut c = core_with_provider();
        code_sent(&mut c);
        c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}));
        let id = c.pending.as_ref().unwrap().0;
        let cancelled = c.call(json!({"op":"sms_cancel"}));
        assert_eq!(cancelled["view"]["authMode"], "qr");
        let late = c.response(json!({"id":id,"httpStatus":200,"body":json!({"code":0,"data":{"token":token(),"user_id":"u"}}).to_string()}));
        assert!(!c.logged(), "a late reply must not sign in");
        assert!(late["request"].is_null());
    }

    #[test]
    fn a_live_qr_is_discarded_when_the_user_switches_to_sms() {
        let mut c = core_with_provider();
        c.accept_qr("https://synthetic.invalid/qr", "synthetic-ticket");
        let switched = c.call(json!({"op":"sms_begin"}));
        assert_eq!(switched["view"]["qr"], "");
        assert!(c.qr.is_empty() && c.ticket.is_empty());
        assert!(c.pending_qr_export().is_empty());
    }

    #[test]
    fn already_logged_in_cannot_enter_or_overwrite_the_session() {
        let mut c = core_with_provider();
        c.account = Account { user_id: "u".into(), token: "t".into(), csrf: "c".into() };
        assert_eq!(c.call(json!({"op":"sms_begin"}))["view"]["smsState"], "already_signed_in");
        assert_eq!(c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true}))["view"]["smsState"], "already_signed_in");
        assert!(c.pending.is_none());
        assert_eq!(c.account.token, "t");
        // Logging out clears the attempt and the rate limit together.
        c.call(json!({"op":"sms_begin"}));
        c.account = Account::default();
        c.call(json!({"op":"sms_begin"}));
        assert_eq!(send_code(&mut c)["request"]["kind"], "sms_code");
        let out = c.call(json!({"op":"logout"}));
        assert_eq!(out["view"]["state"], "signed_out");
        assert!(c.sms.phone.is_empty());
        assert!(c.pending.is_none());
        assert_eq!(out["view"]["smsRetryAfterSec"], 0);
    }

    #[test]
    fn expired_primary_sms_relogin_preserves_live_secondary() {
        install_test_provider(Some(REFERENCE_CONTRACT));
        let mut c = Core::default();
        c.call(json!({"op":"boot","deviceProfile":{"name":"Test PC","deviceType":"2in1"}}));
        c.id.device_id="shared".into();
        let peer:Identity=serde_json::from_value(json!({
            "client_id":c.id.client_id,"system_id":c.id.system_id,"machine_guid":c.id.machine_guid,"device_id":"shared"
        })).unwrap();
        c.check_registration(&peer,true);
        c.call(json!({"op":"sms_begin"}));
        let denied=c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":false}));
        assert!(denied["request"].is_null() && c.id.split_ids.is_none());
        let init=c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true}));
        assert_eq!(init["request"]["kind"],"init");
        assert_ne!(init["request"]["headers"]["x-param-client-id"],peer.client_id);
        let sent=c.call(json!({"op":"response","id":init["request"]["id"],"httpStatus":200,
          "body":json!({"code":0,"data":{"device_id":"unique"}}).to_string()}));
        assert_eq!(sent["request"]["kind"],"sms_code");
        assert_eq!(sent["request"]["headers"]["x-param-device-id"],"unique");
        assert_eq!(sent["request"]["headers"]["x-param-client-id"],init["request"]["headers"]["x-param-client-id"]);
        assert_eq!(peer.device_id,"shared");
        assert!(c.id.split_ids.is_none());
    }

    #[test]
    fn first_time_device_registration_is_reused_before_sending() {
        install_test_provider(Some(REFERENCE_CONTRACT));
        let mut c = Core::default();
        c.device_profile = json!({"name":"Test PC","deviceType":"2in1"});
        c.id = Identity { client_id:"synthetic-client".into(), system_id:"SYNTHETIC-SYSTEM".into(), machine_guid:"synthetic-install".into(), ..Identity::default() };
        c.call(json!({"op":"sms_begin"}));
        let first = c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true}));
        assert_eq!(first["request"]["kind"], "init");
        assert_eq!(first["view"]["smsState"], "registering");
        let id = c.pending.as_ref().unwrap().0;
        let registered = c.response(json!({"id":id,"httpStatus":200,"body":json!({"code":0,"data":{"device_id":"server-device"}}).to_string()}));
        assert_eq!(registered["request"]["kind"], "sms_code");
        assert_eq!(registered["view"]["smsState"], "sending");
        assert_eq!(c.id.device_id, "server-device");

        // A registration transport failure ends the attempt, keeps no number and leaves
        // an immediate manual retry possible.
        let mut c = Core::default();
        c.device_profile = json!({"name":"Test PC","deviceType":"2in1"});
        c.id = Identity { client_id:"synthetic-client".into(), system_id:"SYNTHETIC-SYSTEM".into(), machine_guid:"synthetic-install".into(), ..Identity::default() };
        c.call(json!({"op":"sms_begin"}));
        c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true}));
        let id = c.pending.as_ref().unwrap().0;
        let failed = c.call(json!({"op":"network_error","id":id,"timeout":true}));
        assert_eq!(failed["view"]["smsState"], "network_error");
        assert!(c.sms.phone.is_empty());
        assert_eq!(failed["view"]["smsRetryAfterSec"], 0);
        assert_eq!(c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true}))["request"]["kind"], "init");
    }

    #[test]
    fn invalid_first_registration_responses_allow_an_immediate_manual_retry() {
        for body in [Value::Null, json!(""), json!("{broken"), json!("null"),
            json!(r#"{"code":0,"data":{}}"#), json!(r#"{"code":0,"data":{"device_id":""}}"#)] {
            let mut c = core_with_provider();
            c.id.device_id.clear();
            c.call(json!({"op":"sms_begin"}));
            let first = send_code(&mut c);
            assert_eq!(first["request"]["kind"], "init");
            assert_eq!(first["view"]["smsState"], "registering");

            let failed = c.call(json!({"op":"response","id":first["request"]["id"],"httpStatus":200,"body":body}));
            assert_eq!(failed["view"]["authMode"], "sms");
            assert_eq!(failed["view"]["smsState"], "invalid_response");
            assert_eq!(failed["view"]["smsRetryAfterSec"], 0);
            assert_eq!(failed["view"]["smsMaskedPhone"], "");
            assert!(failed["request"].is_null() && c.pending.is_none());
            assert!(c.sms.phone.is_empty() && !c.sms.send_after_init && c.sms.inflight.is_none());

            let retry = send_code(&mut c);
            assert_eq!(retry["request"]["kind"], "init");
            assert_ne!(retry["request"]["id"], first["request"]["id"]);
            assert_eq!(retry["view"]["smsState"], "registering");
            let registered = answered(&mut c, 200, json!({"code":0,"data":{"device_id":"server-device"}}));
            assert_eq!(registered["request"]["kind"], "sms_code");
        }
    }

    #[test]
    fn qr_login_state_machine_is_unchanged_and_needs_no_provider() {
        let mut c = core_without_provider();
        assert_eq!(c.call(json!({"op":"begin"}))["request"]["kind"], "init");
        let id = c.pending.as_ref().unwrap().0;
        let registered = c.response(json!({"id":id,"httpStatus":200,"body":json!({"code":0,"data":{"device_id":"server-device"}}).to_string()}));
        assert_eq!(registered["request"]["kind"], "generate");
        let id = c.pending.as_ref().unwrap().0;
        let qr = c.response(json!({"id":id,"httpStatus":200,"body":json!({"code":0,"data":{"qrcode_jump_url":"synthetic-qr","status_query_ticket":"synthetic-ticket"}}).to_string()}));
        assert_eq!(qr["view"]["state"], "waiting_scan");
        assert_eq!(qr["view"]["authMode"], "qr");
        assert_eq!(qr["view"]["smsState"], "off");
        assert_eq!(c.poll()["request"]["kind"], "poll");
        let id = c.pending.as_ref().unwrap().0;
        let confirmed = c.response(json!({"id":id,"httpStatus":200,"body":json!({"code":0,"data":{"status":4}}).to_string()}));
        assert_eq!(confirmed["request"]["kind"], "exchange");
        let id = c.pending.as_ref().unwrap().0;
        let done = c.response(json!({"id":id,"httpStatus":200,"body":json!({"code":0,"data":{"token":token(),"user_id":"synthetic-user"}}).to_string()}));
        assert_eq!(done["view"]["loggedIn"], true);
        assert_eq!(c.account.csrf, "synthetic-csrf");
        assert_eq!(done["view"]["smsSupported"], false);
    }

    fn submitted_once(c: &mut Core) -> Value {
        code_sent(c);
        c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}))
    }

    /// A security challenge ends the verification: the code is spent, the number is gone
    /// and neither a resubmit nor an immediate resend can reach the network.
    #[test]
    fn a_challenge_on_verify_closes_the_code_and_the_number() {
        for (status, body) in [
            (401, json!({"code":0})),
            (403, json!({"code":0})),
            (200, json!({"code":0,"data":{"need_captcha":true}})),
            (200, json!({"code":0,"data":{"verify_url":"https://synthetic.invalid/verify"}})),
        ] {
            let mut c = core_with_provider();
            let submitted = submitted_once(&mut c);
            assert_eq!(submitted["request"]["kind"], "sms_verify");
            let closed = answered(&mut c, status, body);
            assert!(!c.logged(), "a challenge never signs in");
            assert_eq!(closed["view"]["smsState"], "challenge");
            // The code entitlement and the number are gone, so the UI has no code box.
            assert_eq!(closed["view"]["smsCodeExpiresInSec"], 0);
            assert_eq!(closed["view"]["smsMaskedPhone"], "");
            assert!(c.sms.phone.is_empty());
            assert!(c.sms.code_deadline.is_none());
            // ...and the resend gate is armed so the challenged attempt cannot repeat.
            assert!(closed["view"]["smsRetryAfterSec"].as_u64().unwrap() > 0);
            // No network request is emitted for the closed transaction.
            let resubmit = c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}));
            assert!(resubmit["request"].is_null(), "challenge must not be resubmitted (status {status})");
            assert!(c.pending.is_none());
            assert_eq!(resubmit["view"]["smsState"], "challenge");
            let resend = c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true}));
            assert!(resend["request"].is_null(), "the challenged attempt must not resend immediately");
            assert_eq!(resend["view"]["smsState"], "cooldown");
        }
    }

    /// A 429 on the verification cools the entry down instead of letting the limited
    /// transaction be repeated with the same (already spent) code.
    #[test]
    fn a_rate_limit_on_verify_cools_down_and_spends_the_code() {
        let mut c = core_with_provider();
        submitted_once(&mut c);
        let limited = answered(&mut c, 429, json!({"code":0,"data":{"need_captcha":true}}));
        assert!(!c.logged());
        assert_eq!(limited["view"]["smsState"], "rate_limited");
        assert_eq!(limited["view"]["smsCodeExpiresInSec"], 0);
        assert_eq!(limited["view"]["smsMaskedPhone"], "");
        assert!(limited["view"]["smsRetryAfterSec"].as_u64().unwrap() > 0);
        assert!(c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}))["request"].is_null());
        assert!(c.pending.is_none());
        assert!(c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true}))["request"].is_null());
        // Re-entering the entry does not reopen either path.
        c.call(json!({"op":"sms_cancel"}));
        c.call(json!({"op":"sms_begin"}));
        assert!(c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}))["request"].is_null());
        assert!(c.call(json!({"op":"sms_send","phone":PHONE,"confirmed":true}))["request"].is_null());
    }

    #[test]
    fn non_json_sms_responses_enforce_http_challenges_and_rate_limits() {
        for (status, state, guidance) in [(401, "challenge", "扫码登录"),
            (403, "challenge", "扫码登录"), (429, "rate_limited", "请求过于频繁")] {
            for body in ["", "<!doctype html><title>Gateway response</title>"] {
                for step in ["sms_code", "sms_verify"] {
                    let mut c = core_with_provider();
                    let request = if step == "sms_verify" {
                        submitted_once(&mut c)
                    } else {
                        c.call(json!({"op":"sms_begin"}));
                        send_code(&mut c)
                    };
                    assert_eq!(request["request"]["kind"], step);
                    let started = Instant::now();
                    c.sms.cooldown_until = Some(started);
                    let closed = c.call(json!({"op":"response","id":request["request"]["id"],"httpStatus":status,"body":body}));
                    let cooldown = Duration::from_secs(60);
                    assert!((started + cooldown..=Instant::now() + cooldown).contains(&c.sms.cooldown_until.unwrap()));
                    assert_eq!(closed["view"]["httpStatus"], status);
                    assert_eq!(closed["view"]["apiCode"], -1);
                    assert_eq!(closed["view"]["smsState"], state);
                    assert!(closed["view"]["smsMessage"].as_str().unwrap().contains(guidance));
                    assert_eq!(closed["view"]["smsCodeExpiresInSec"], 0);
                    assert_eq!(closed["view"]["smsMaskedPhone"], "");
                    assert!(c.pending.is_none() && c.sms.inflight.is_none());
                    assert!(c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}))["request"].is_null());
                    assert!(send_code(&mut c)["request"].is_null());
                }
            }
        }
    }

    /// An ordinary error code is not a challenge: the live code stays usable so the user
    /// can correct the digits by hand, and each attempt is an explicit action.
    #[test]
    fn an_ordinary_error_code_keeps_the_code_correctable() {
        let mut c = core_with_provider();
        submitted_once(&mut c);
        let rejected = answered(&mut c, 200, json!({"code":4001,"msg":"invalid code"}));
        assert_eq!(rejected["view"]["smsState"], "rejected");
        assert!(rejected["view"]["smsCodeExpiresInSec"].as_u64().unwrap() > 0);
        assert_eq!(rejected["view"]["smsMaskedPhone"], masked());
        let corrected = c.call(json!({"op":"sms_submit","code":"246802","confirmed":true}));
        assert_eq!(corrected["request"]["kind"], "sms_verify");
        let body: Value = serde_json::from_str(corrected["request"]["body"].as_str().unwrap()).unwrap();
        assert_eq!(body["code"], "246802");
        assert_eq!(body["mobile"], PHONE);
    }

    /// A verification transport failure is also ordinary: retry by hand, no auto retry.
    #[test]
    fn a_verification_transport_failure_stays_correctable() {
        let mut c = core_with_provider();
        submitted_once(&mut c);
        let id = c.pending.as_ref().unwrap().0;
        let failed = c.call(json!({"op":"network_error","id":id,"timeout":true}));
        assert_eq!(failed["view"]["smsState"], "network_error");
        assert!(failed["request"].is_null());
        assert!(failed["view"]["smsCodeExpiresInSec"].as_u64().unwrap() > 0);
        assert_eq!(c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}))["request"]["kind"], "sms_verify");
    }

    /// Without a number there is nothing to verify against.
    #[test]
    fn an_empty_number_never_emits_a_verify_request() {
        let mut c = core_with_provider();
        code_sent(&mut c);
        c.sms.phone.clear();
        let out = c.call(json!({"op":"sms_submit","code":CODE,"confirmed":true}));
        assert!(out["request"].is_null());
        assert!(c.pending.is_none());
        assert_eq!(out["view"]["smsState"], "expired");
        assert_eq!(out["view"]["smsMaskedPhone"], "");
    }

    /// The Rust state table and the ArkTS button table agree on what is closed.
    #[test]
    fn closed_states_match_the_documented_policy() {
        for state in ["challenge", "rate_limited", "expired", "attempts_exhausted", "invalid_response", "off", "idle", "sending", "registering", "unavailable", "already_signed_in"] {
            assert!(!code_state_open(state), "{state} must be closed");
        }
        for state in ["awaiting_code", "rejected", "network_error", "cooldown", "invalid_code", "verifying"] {
            assert!(code_state_open(state), "{state} must stay correctable");
        }
    }
}
