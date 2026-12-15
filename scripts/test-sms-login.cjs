// Offline checks for the manual SMS-code sign-in surface. No network, no device, no account.
// Run: node --test scripts/test-sms-login.cjs
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const root = path.join(__dirname, '..');
const read = relative => fs.readFileSync(path.join(root, relative), 'utf8');
const modelSource = read('entry/src/main/ets/pages/SmsLoginModel.ts');
const authClient = read('entry/src/main/ets/pages/AuthClient.ets');
const indexPage = read('entry/src/main/ets/pages/Index.ets');
const rustCore = read('rust/src/lib.rs');
const rustSms = read('rust/src/sms_login.rs');
const manifest = read('entry/src/main/module.json5');

const model = vm.runInNewContext(
  stripTypeScriptTypes(modelSource.replace(/^export /gm, '')) +
  '\n({ smsPhoneDigits, smsPhoneValid, smsCodeDigits, smsCodeValid, smsEntryVisible, smsBusy, smsCodeEntryVisible, smsCooldownSec, smsSendEnabled, smsSubmitEnabled, smsSendLabel, smsSendShortLabel, smsStatusTone, smsDeadline, SMS_PHONE_LENGTH });',
  {}
);
// Synthetic test numbers only; nothing here is a real account.
const phone = '13800012345';

test('phone input keeps eleven digits and rejects everything else', () => {
  assert.equal(model.SMS_PHONE_LENGTH, 11);
  assert.equal(model.smsPhoneDigits(' ' + phone + ' '), phone);
  assert.equal(model.smsPhoneDigits(phone + '99').length, 11);
  assert.equal(model.smsPhoneValid(phone), true);
  for (const value of ['', '1380001234', '23800012345', 'abcdefghijk', '+86' + phone]) {
    assert.equal(model.smsPhoneValid(value), false, value + ' must not be accepted');
  }
});

test('code input accepts four to eight digits only', () => {
  assert.equal(model.smsCodeDigits('12 34'), '1234');
  assert.equal(model.smsCodeValid('1234'), true);
  assert.equal(model.smsCodeValid('12345678'), true);
  for (const value of ['', '123', 'abcd', '12a4']) {
    assert.equal(model.smsCodeValid(value), false, value + ' must not be accepted');
  }
});

test('the entry exists only while the capability is available', () => {
  assert.equal(model.smsEntryVisible(false, false), false);
  assert.equal(model.smsEntryVisible(true, true), false);
  assert.equal(model.smsEntryVisible(true, false), true);
  assert.match(indexPage, /if\(this\.smsMode\(\)\)\{/);
  assert.match(indexPage, /this\.view\.authMode==='sms'&&this\.view\.smsSupported/);
  assert.match(indexPage, /if\(smsEntryVisible\(this\.view\.smsSupported,this\.view\.loggedIn\)\)/);
  // The QR scan path stays the default and its entry points are untouched.
  assert.match(indexPage, /id\('loginButton'\)/);
  assert.match(indexPage, /id\('authQrCode'\)/);
});

test('status and resend copy come from the model, not the page', () => {
  // The inline resend button stays narrow; the full sentence is its accessibility label.
  assert.equal(model.smsSendShortLabel(42), '重发 42s');
  assert.equal(model.smsSendShortLabel(0), '获取验证码');
  for (const state of ['challenge', 'rate_limited', 'rejected', 'network_error',
    'attempts_exhausted', 'invalid_response', 'unavailable', 'off']) {
    assert.equal(model.smsStatusTone(state), 'error', state + ' must read as an error');
  }
  // Expiry and a resend cooldown are recoverable by asking for a new code.
  assert.equal(model.smsStatusTone('expired'), 'warning');
  assert.equal(model.smsStatusTone('cooldown'), 'warning');
  assert.equal(model.smsStatusTone('verifying'), 'pending');
  assert.equal(model.smsStatusTone('sending'), 'pending');
  assert.equal(model.smsStatusTone('awaiting_code'), 'info');
  // The page picks colour from the tone and keeps the long label for screen readers.
  assert.match(indexPage, /smsStatusTone\(this\.view\.smsState\)==='error'/);
  assert.match(indexPage, /smsStatusTone\(this\.view\.smsState\)==='warning'/);
  assert.match(indexPage, /accessibilityText\(smsSendLabel\(this\.cooldownSec\(\)\)\)/);
  // The local expiry hint must not repeat the core message once the core reports expiry.
  assert.match(indexPage, /else if\(this\.view\.smsState!=='expired'\)\{/);
});

test('the code field follows the code lifetime, not the resend cooldown', () => {
  // A live code stays usable while the resend button is still counting down.
  assert.equal(model.smsCodeEntryVisible(300), true);
  assert.equal(model.smsCodeEntryVisible(1), true);
  assert.equal(model.smsCodeEntryVisible(0), false);
  assert.equal(model.smsSubmitEnabled('awaiting_code', '1234', 120), true);
  assert.equal(model.smsSubmitEnabled('awaiting_code', '1234', 0), false);
  assert.equal(model.smsSubmitEnabled('verifying', '1234', 120), false);
  // The send button is gated by the cooldown only.
  assert.equal(model.smsSendEnabled('awaiting_code', phone, 59), false);
  assert.equal(model.smsSendEnabled('awaiting_code', phone, 0), true);
  assert.equal(model.smsSendEnabled('cooldown', phone, 0), true);
  assert.equal(model.smsSendEnabled('sending', phone, 0), false);
  assert.equal(model.smsCooldownSec(61000, 0), 61);
  assert.equal(model.smsCooldownSec(1000, 94000), 0);
  assert.equal(model.smsDeadline(1000, 5), 6000);
  assert.equal(model.smsSendLabel(42), '重新获取（42 秒）');
  assert.equal(model.smsSendLabel(0), '获取验证码');
  assert.equal(model.smsBusy('verifying'), true);
  assert.equal(model.smsBusy('awaiting_code'), false);
  // The page renders the code box from the remaining lifetime.
  assert.match(indexPage, /if\(smsCodeEntryVisible\(this\.codeLeftSec\(\)\)\)\{/);
  assert.doesNotMatch(indexPage, /smsCodeEntryVisible\(this\.view\.smsState\)/);
  // An expired code must not make the field vanish: the box stays while the core still
  // holds the number it sent to, and only the live/expired hint follows the lifetime.
  assert.match(indexPage, /if\(this\.view\.smsMaskedPhone\.length>0\)\{/);
  assert.match(indexPage, /验证码已过期，请重新获取/);
});

test('an invalid first registration response unlocks the send button', () => {
  assert.equal(model.smsSendEnabled('registering', phone, 0), false);
  assert.equal(model.smsSendEnabled('invalid_response', phone, 0), true);
});

test('the displayed number is the one the core will verify', () => {
  // The masked number comes from the auth snapshot, so the UI cannot show an edited
  // input while the request carries a different number.
  assert.match(indexPage, /验证码已发送至 '\+this\.view\.smsMaskedPhone/);
  assert.doesNotMatch(indexPage, /smsMaskedPhone\(this\.smsPhone\)/);
  assert.equal(/export function smsMaskedPhone/.test(modelSource), false, 'masking lives in the core, not the page');
  assert.match(rustCore, /"smsMaskedPhone":self\.sms\.masked_phone\(\)/);
  assert.match(rustSms, /fn mask_phone\(phone: &str\) -> String \{/);
});

test('a completed SMS login waits for a fresh own-device list', () => {
  // No page jump merely because a token arrived.
  assert.match(indexPage, /if\(v\.loggedIn&&this\.visible&&!this\.smsDevicesPending\)\{if\(this\.loginPending\)\{this\.finishLogin\(\);\}else if\(this\.restored\)\{this\.toDevices\(\);\}\}/);
  assert.match(indexPage, /if\(this\.restored&&client\.view\.loggedIn&&!this\.smsDevicesPending\)\{if\(this\.loginPending\)\{this\.finishLogin\(\);\}else\{this\.toDevices\(\);\}\}/);
  assert.match(indexPage, /await accounts\.completeLogin\(slot\)/);
  assert.match(indexPage, /this\.loginChecked=true;\s*this\.toDevices\(\);/);
  // The gate is a device response received after the login, not a cached list and not
  // the "current" row count.
  assert.match(authClient, /this\.smsLoginRefreshes=this\.view\.refreshes;/);
  assert.match(authClient, /return v\.loggedIn&&!v\.suspended&&!v\.pending&&!v\.devicesRefreshFailed&&v\.refreshes>this\.smsLoginRefreshes;/);
  assert.doesNotMatch(authClient, /row\.current\)\.length===1/);
  // The submit result is the refresh result, and a failure keeps the retry path open.
  assert.match(authClient, /return await this\.smsRetryDevices\(\);/);
  assert.match(authClient, /async smsRetryDevices\(\):Promise<boolean>\{/);
  assert.match(indexPage, /id\('smsRetryDevices'\)/);
  assert.match(indexPage, /id\('smsSwitchToQr'\)/);
  assert.match(indexPage, /if\(this\.smsDevicesPending\)\{/);
});

test('background and cancel drop the sensitive input', () => {
  assert.match(indexPage, /onPageHide\(\):void\{this\.visible=false;this\.clearSmsInputs\(\);\}/);
  assert.match(indexPage, /aboutToDisappear\(\):void \{[^\n]*clearSmsInputs\(\);/);
  assert.match(indexPage, /private clearSmsInputs\(\):void \{this\.smsPhone='';this\.smsCode='';\}/);
  assert.match(indexPage, /private async switchToQr\(\):Promise<void> \{this\.clearSmsInputs\(\);/);
  // The page must not claim the ArkTS heap is wiped.
  assert.doesNotMatch(indexPage, /zeroize\(/);
  assert.match(indexPage, /ArkTS strings cannot be zeroized/);
});

test('the page never logs or links the phone number or the code', () => {
  for (const source of [authClient, indexPage, modelSource]) {
    for (const line of source.split(/\r?\n/)) {
      if (!/hilog\./.test(line)) { continue; }
      assert.doesNotMatch(line, /phone|smsCode|smsPhone|\.code\b/i, 'logged near a secret: ' + line);
    }
    assert.doesNotMatch(source, /\?[^'"`\s]*(phone|mobile|code)=/i, 'secret placed in a URL');
  }
  assert.match(authClient, /req\.body = ''; req\.headers = \{\};/);
});

test('the app declares no SMS, call-log or contacts access', () => {
  for (const permission of ['READ_MESSAGES', 'RECEIVE_MESSAGES', 'SEND_MESSAGES', 'READ_CONTACTS', 'WRITE_CONTACTS', 'READ_CALL_LOG']) {
    assert.equal(manifest.includes(permission), false, permission + ' must not be requested');
  }
});

test('ArkTS and Rust agree on the operations and the view contract', () => {
  for (const op of ['sms_begin', 'sms_send', 'sms_submit', 'sms_cancel']) {
    assert.ok(authClient.includes("op:'" + op + "'"), 'AuthClient must use ' + op);
    assert.ok(rustCore.includes('"' + op + '"=>'), 'Rust must answer ' + op);
  }
  for (const field of ['authMode', 'smsSupported', 'smsState', 'smsMessage', 'smsRetryAfterSec', 'smsCodeExpiresInSec', 'smsMaskedPhone']) {
    assert.ok(rustCore.includes('"' + field + '":'), 'Rust view must expose ' + field);
    assert.ok(authClient.includes(field + ':'), 'AuthClient view must declare ' + field);
  }
  assert.match(rustSms, /json!\(\{"country_code":contract\.country_code,"mobile":self\.sms\.phone\.as_str\(\),"type":contract\.code_type\}\)/);
  assert.match(rustSms, /json!\(\{"country_code":contract\.country_code,"mobile":self\.sms\.phone\.as_str\(\),"code":code\.as_str\(\)\}\)/);
  assert.doesNotMatch(rustSms, /\?mobile=|&mobile=/);
  assert.match(rustSms, /if v\["confirmed"\] != true \{ return self\.reply\(None\); \}/);
});

test('the shipping build enables the provider through the factory', () => {
  // A default core asks the factory; the factory is enabled in a shipping build.
  assert.match(rustSms, /impl Default for SmsLogin \{\s*fn default\(\) -> Self \{\s*Self \{ contract: provider\(\),/);
  assert.match(rustSms, /pub\(crate\) fn provider\(\) -> Option<SmsContract> \{/);
  // The shipping provider is enabled and returns the documented contract.
  assert.match(rustSms, /fn production_provider\(\) -> Option<SmsContract> \{ Some\(PRODUCTION_CONTRACT\) \}/);
  assert.match(rustSms, /pub\(crate\) const PRODUCTION_CONTRACT: SmsContract = SmsContract \{/);
  assert.match(rustSms, /send_path: "\/api\/v1\/security\/mobile\/code"/);
  assert.match(rustSms, /submit_path: "\/api\/v1\/login\/by_mobile"/);
  // The view still derives the capability from the provider, never a literal.
  assert.match(rustCore, /"smsSupported":self\.sms\.supported\(\)/);
  assert.doesNotMatch(rustCore, /"smsSupported":true/);
  // The reference provider data and the test seed are still compiled out of a release build.
  const referenceAt = rustSms.indexOf('pub(crate) const REFERENCE_CONTRACT');
  assert.ok(referenceAt > 0, 'the reference provider must be present in test builds');
  assert.match(rustSms.slice(referenceAt - 700, referenceAt), /#\[cfg\(test\)\]/);
  assert.match(rustSms, /#\[cfg\(test\)\]\r?\npub\(super\) fn install_test_provider/);
  // No shipping code path installs a provider.
  assert.equal(rustSms.includes('install_sms_contract'), false);
  const shipping = rustSms.slice(0, rustSms.indexOf('#[cfg(test)]'));
  assert.equal(shipping.includes('install_test_provider('), false, 'only tests seed the factory');
});
