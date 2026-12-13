// Runnable state tests for the manual SMS sign-in path. These drive the real
// AuthClient class and the real SmsLoginModel inside a vm with a scripted core, so the
// UI predicates and the client transitions are exercised, not just grepped.
// Run: node --test scripts/test-sms-auth-state.cjs
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const pages = path.join(__dirname, '../entry/src/main/ets/pages');
const source = name => fs.readFileSync(path.join(pages, name), 'utf8');
const arkCode = name => source(name).replace(/^import .*\r?\n/gm, '').replace(/^export /gm, '');

const PHONE = '13800012345';
const MASKED = '138****2345';
const CODE = '135790';

const baseView = overrides => Object.assign({
  state: 'signed_out', message: '', loggedIn: false, accountLabel: '', qr: '', devices: [],
  devicesUpdatedAtMs: 0, devicesRefreshFailed: false, devicesIncomplete: 0, refreshes: 0,
  httpStatus: 0, apiCode: 0, pending: false, suspended: false, canResume: false,
  qrExpiresAtMs: 0, qrPersistence: 'none', qrExportAllowed: false, smsSupported: true,
  authMode: 'sms', smsState: 'idle', smsMessage: '', smsRetryAfterSec: 0,
  smsCodeExpiresInSec: 0, smsMaskedPhone: '', sameDeviceDeepLinkSupported: false,
}, overrides || {});

// The same closed set the Rust core enforces, so the fake refuses like the core does.
const CLOSED = ['challenge', 'rate_limited', 'expired', 'attempts_exhausted', 'invalid_response',
  'already_signed_in', 'unavailable', 'off', 'idle', 'registering', 'sending'];

// Load the real client plus the real UI model into one context.
function load({ verify = 'success', devices = 'ok', verifyResponse = null } = {}) {
  const state = {
    view: baseView(),
    seq: 0,
    pending: null,
    verifyCount: 0,
    sendCount: 0,
    ops: [],
    observed: [],
  };
  const reply = (request, view) => JSON.stringify({ view: view || state.view, request: request || null });
  const httpPosts = [];

  const core = {
    boot() { state.view.state = 'signed_out'; return reply(null); },
    sms_begin() {
      state.view.authMode = 'sms';
      state.view.smsState = 'idle';
      state.view.smsMessage = '输入手机号，手动获取短信验证码';
      return reply(null);
    },
    sms_send() {
      if (state.view.smsRetryAfterSec > 0) {
        // Mirrors the core: the resend gate answers with a countdown and no request.
        state.view.smsState = 'cooldown';
        state.view.smsMessage = '验证码请求过于频繁，请稍后手动重发';
        return reply(null);
      }
      state.sendCount += 1;
      state.seq += 1;
      state.pending = { id: state.seq, kind: 'sms_code' };
      state.view.pending = true;
      state.view.smsState = 'sending';
      state.view.smsRetryAfterSec = 60;
      return reply({ id: state.seq, kind: 'sms_code', url: 'https://synthetic.invalid/code', method: 'POST', headers: {}, body: '{}', timeoutMs: 12000 });
    },
    sms_submit() {
      if (CLOSED.indexOf(state.view.smsState) >= 0) {
        // The core refuses a closed transaction without touching the network.
        return reply(null);
      }
      state.verifyCount += 1;
      state.seq += 1;
      state.pending = { id: state.seq, kind: 'sms_verify' };
      state.view.pending = true;
      state.view.smsState = 'verifying';
      return reply({ id: state.seq, kind: 'sms_verify', url: 'https://synthetic.invalid/login', method: 'POST', headers: {}, body: '{}', timeoutMs: 12000 });
    },
    refresh() {
      if (devices === 'none') { return reply(null); }
      state.seq += 1;
      state.pending = { id: state.seq, kind: 'devices' };
      state.view.pending = true;
      return reply({ id: state.seq, kind: 'devices', url: 'https://synthetic.invalid/devices', method: 'GET', headers: {}, body: '', timeoutMs: 12000 });
    },
    response(command) {
      const kind = state.pending ? state.pending.kind : '';
      state.pending = null;
      state.view.pending = false;
      if (kind === 'sms_code') {
        state.view.smsState = 'awaiting_code';
        state.view.smsMessage = '验证码已发送，请手动输入后提交';
        state.view.smsCodeExpiresInSec = 300;
        state.view.smsMaskedPhone = MASKED;
        state.view.smsRetryAfterSec = 60;
      } else if (kind === 'sms_verify') {
        state.verifyResponse = { httpStatus: command.httpStatus, body: command.body };
        if (verify === 'challenge' || verify === 'rate_limited') {
          state.view.smsState = verify;
          state.view.smsMessage = verify === 'challenge' ? '需要人机或安全校验，请改用扫码登录' : '请求过于频繁，请稍后手动重试';
          state.view.smsCodeExpiresInSec = 0;
          state.view.smsMaskedPhone = '';
          state.view.smsRetryAfterSec = 60;
        } else if (verify === 'rejected') {
          state.view.smsState = 'rejected';
          state.view.smsMessage = '验证码无效或请求被拒绝，请重新输入或手动重发';
          state.view.smsCodeExpiresInSec = 240;
          state.view.smsMaskedPhone = MASKED;
        } else {
          state.view.loggedIn = true;
          state.view.state = 'signed_in';
          state.view.smsState = 'idle';
          state.view.smsCodeExpiresInSec = 0;
          state.view.smsMaskedPhone = '';
          state.view.smsRetryAfterSec = 0;
        }
      } else if (kind === 'devices') {
        if (devices === 'fail') {
          state.view.devicesRefreshFailed = true;
        } else {
          state.view.refreshes += 1;
          state.view.devicesRefreshFailed = false;
          state.view.devicesUpdatedAtMs = 1;
          state.view.devices = [{ key: 'own', current: true, fields: {} }];
        }
      }
      return reply(null);
    },
    sms_cancel() {
      state.view.authMode = 'qr';
      state.view.smsState = 'idle';
      return reply(null);
    },
  };

  const invoke = async raw => {
    const command = JSON.parse(raw);
    state.ops.push(command.op);
    const handler = core[command.op];
    return handler ? handler(command) : reply(null);
  };
  const http = {
    HttpDataType: { STRING: 0 },
    RequestMethod: { GET: 0, POST: 1, PUT: 2 },
    createHttp() {
      return {
        request(url, options) {
          return new Promise(resolve => {
            const body = String(options.extraData || '');
            const kind = state.pending ? state.pending.kind : '';
            httpPosts.push(kind);
            if (kind === 'sms_verify') {
              // What the page would render at the moment the verification is in flight.
              state.observed.push({ needs: client.smsLoginNeedsDevices(), loggedIn: client.view.loggedIn });
              if (verifyResponse) {
                resolve(verifyResponse);
                return;
              }
            }
            resolve({ responseCode: 200, result: JSON.stringify({ code: 0 }) });
          });
        },
        destroy() {},
      };
    },
  };

  const code = stripTypeScriptTypes(arkCode('AuthClient.ets') + arkCode('SmsLoginModel.ts') + '\n({ AuthClient, client, emptyView, smsSubmitEnabled, smsSendEnabled, smsSubmitStateOpen });');
  const api = vm.runInNewContext(code, {
    http, invoke, hilog: { info() {}, warn() {}, error() {} },
    preferences: { getPreferencesSync: () => { throw new Error('unused'); } },
    emptyClientVersionOverride: () => ({ version: '', build: '' }),
    validatedLocalName: () => '', setTimeout, clearTimeout, Date, JSON, Math, Promise,
  });
  const client = new api.AuthClient();
  return { client, model: api, state, httpPosts };
}

async function beginAndSend(client) {
  await client.boot();
  await client.smsBegin();
  await client.smsSend(PHONE);
  assert.equal(client.view.smsState, 'awaiting_code');
}

test('the reported repro: a challenge or a limit must disable the submit button', () => {
  // Exactly the reported call: a well-formed synthetic code with a live TTL.
  const { model } = load();
  assert.equal(model.smsSubmitEnabled('challenge', CODE, 300), false);
  assert.equal(model.smsSubmitEnabled('rate_limited', CODE, 300), false);
  // Control: an ordinary error keeps the code correctable.
  assert.equal(model.smsSubmitEnabled('rejected', CODE, 300), true);
  assert.equal(model.smsSubmitEnabled('network_error', CODE, 300), true);
  // The state table is shared with the core's own closed set.
  for (const closed of ['challenge', 'rate_limited', 'expired', 'attempts_exhausted', 'invalid_response']) {
    assert.equal(model.smsSubmitStateOpen(closed), false, closed);
  }
});

test('a challenge on verification stops the code and sends nothing more', async () => {
  const { client, model, state, httpPosts } = load({ verify: 'challenge' });
  await beginAndSend(client);
  const accepted = await client.smsSubmit(CODE);
  assert.equal(accepted, false, 'a challenge is not a completed login');
  assert.equal(client.view.smsState, 'challenge');
  assert.equal(client.view.smsCodeExpiresInSec, 0);
  assert.equal(client.view.smsMaskedPhone, '');
  assert.equal(model.smsSubmitEnabled(client.view.smsState, CODE, 300), false);
  const posts = httpPosts.length;
  // A second manual submit cannot be used to re-open the challenged transaction.
  assert.equal(await client.smsSubmit(CODE), false);
  assert.equal(httpPosts.length, posts, 'no verification request after a challenge');
  assert.equal(state.verifyCount, 1);
  // ...and the resend path is gated by the policy cooldown as well.
  await client.smsSend(PHONE);
  assert.equal(httpPosts.length, posts, 'no send request while cooling down');
  assert.equal(state.sendCount, 1);
});

test('a 429 on verification cools down and spends the code', async () => {
  const { client, model, state, httpPosts } = load({ verify: 'rate_limited' });
  await beginAndSend(client);
  assert.equal(await client.smsSubmit(CODE), false);
  assert.equal(client.view.smsState, 'rate_limited');
  assert.equal(client.view.smsCodeExpiresInSec, 0);
  assert.ok(client.view.smsRetryAfterSec > 0, 'the limited attempt arms a cooldown');
  assert.equal(model.smsSubmitEnabled(client.view.smsState, CODE, 300), false);
  assert.equal(model.smsSendEnabled(client.view.smsState, PHONE, client.view.smsRetryAfterSec), false);
  const posts = httpPosts.length;
  await client.smsSubmit(CODE);
  await client.smsSend(PHONE);
  assert.equal(httpPosts.length, posts, 'neither path may repeat the limited transaction');
  assert.equal(state.verifyCount, 1);
  assert.equal(state.sendCount, 1);
});

test('an oversized SMS response keeps the HTTP status for the core', async () => {
  const verifyResponse = { responseCode: 429, result: '<html>' + 'x'.repeat(1048576) + '</html>' };
  const { client, state } = load({ verify: 'rate_limited', verifyResponse });
  await beginAndSend(client);
  assert.equal(await client.smsSubmit(CODE), false);
  assert.deepEqual(state.verifyResponse, { httpStatus: 429, body: '' });
  assert.equal(client.view.smsState, 'rate_limited');
});

test('an ordinary error code still allows a hand correction', async () => {
  const { client, model, state, httpPosts } = load({ verify: 'rejected' });
  await beginAndSend(client);
  assert.equal(await client.smsSubmit(CODE), false, 'a wrong code is not a login');
  assert.equal(client.view.smsState, 'rejected');
  assert.ok(client.view.smsCodeExpiresInSec > 0, 'the code stays usable');
  assert.equal(model.smsSubmitEnabled(client.view.smsState, '246802', client.view.smsCodeExpiresInSec), true);
  const posts = httpPosts.length;
  assert.equal(await client.smsSubmit('246802'), false);
  assert.equal(httpPosts.length, posts + 1, 'the corrected code is submitted once');
  assert.equal(state.verifyCount, 2);
});

test('no device confirmation is shown before the session exists', async () => {
  const { client, state } = load({ verify: 'success', devices: 'ok' });
  await beginAndSend(client);
  assert.equal(client.smsLoginNeedsDevices(), false, 'no session, nothing to confirm yet');
  const done = await client.smsSubmit(CODE);
  assert.equal(done, true);
  // The page only saw "verifying" while the request was in flight.
  assert.equal(state.observed.length, 1);
  assert.equal(state.observed[0].loggedIn, false);
  assert.equal(state.observed[0].needs, false, 'the device panel must not appear early');
  assert.equal(client.view.loggedIn, true);
  assert.equal(client.smsLoginNeedsDevices(), false, 'a fresh own-device list was fetched');
});

test('a session without a fresh device list is not reported as success', async () => {
  const { client, state } = load({ verify: 'success', devices: 'fail' });
  await beginAndSend(client);
  const done = await client.smsSubmit(CODE);
  assert.equal(done, false, 'a token alone is not success');
  assert.equal(client.view.loggedIn, true);
  assert.equal(client.view.devicesRefreshFailed, true);
  assert.equal(client.smsLoginNeedsDevices(), true, 'the page shows the device-confirm panel');
  // Retrying while the refresh keeps failing still reports no success.
  assert.equal(await client.smsRetryDevices(), false);
  assert.equal(state.observed[0].needs, false);
});

test('a second tap cannot overwrite the submission already in flight', async () => {
  const { client, state, httpPosts } = load({ verify: 'success', devices: 'ok' });
  await beginAndSend(client);
  const first = client.smsSubmit(CODE);
  const second = client.smsSubmit('246802');
  const [a, b] = await Promise.all([first, second]);
  assert.equal(b, false, 'the duplicate is refused');
  assert.equal(a, true);
  assert.equal(state.verifyCount, 1, 'only one verification was attempted');
  assert.equal(httpPosts.filter(kind => kind === 'sms_verify').length, 1);
});
