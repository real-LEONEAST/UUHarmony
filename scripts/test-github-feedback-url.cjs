const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const root = path.join(__dirname, '..');
const readPage = name => fs.readFileSync(path.join(root, 'entry/src/main/ets/pages', name), 'utf8');
const stripArk = src => src.replace(/^import .*\r?\n/gm, '').replace(/^export /gm, '');

const feedbackCode = stripTypeScriptTypes(stripArk(readPage('FeedbackUrl.ts')) + `
  ({
    GITHUB_ISSUE_NEW_URL,
    GITHUB_ISSUE_TEMPLATE,
    MAX_FEEDBACK_URL_BYTES,
    CLIPBOARD_FALLBACK_NOTE,
    sanitizeFeedbackText,
    safeEncodeQueryValue,
    utf8ByteLength,
    buildGithubFeedbackUrl
  });
`);
const feedback = vm.runInNewContext(feedbackCode, {});

const diagCode = stripTypeScriptTypes(stripArk(readPage('ConnectionDiagnostics.ets')) + `
  ({ BUILD_TAG, diag });
`);

function parseQueryAll(url) {
  const idx = url.indexOf('?');
  assert.ok(idx > 0, 'URL must contain query string');
  const params = new Map();
  for (const part of url.slice(idx + 1).split('&')) {
    const eq = part.indexOf('=');
    assert.ok(eq > 0, 'Query part must have =');
    const k = decodeURIComponent(part.slice(0, eq));
    const v = decodeURIComponent(part.slice(eq + 1));
    if (!params.has(k)) {
      params.set(k, []);
    }
    params.get(k).push(v);
  }
  return params;
}

function parseQuery(url) {
  const all = parseQueryAll(url);
  const single = new Map();
  for (const [k, vals] of all.entries()) {
    single.set(k, vals[vals.length - 1]);
  }
  return single;
}

function parseBugReportYaml(yaml) {
  const fields = [];
  let current = null;
  let inOptions = false;
  for (const rawLine of yaml.replace(/\r\n/g, '\n').split('\n')) {
    if (/^  - type:\s*(\S+)/.test(rawLine)) {
      const m = rawLine.match(/^  - type:\s*(\S+)/);
      current = { type: m[1], id: null, required: false, options: [] };
      fields.push(current);
      inOptions = false;
      continue;
    }
    if (!current) continue;
    const idMatch = rawLine.match(/^    id:\s*([a-z_]+)\s*$/);
    if (idMatch) {
      current.id = idMatch[1];
      inOptions = false;
      continue;
    }
    if (/^      required:\s*true\s*$/.test(rawLine)) {
      current.required = true;
      continue;
    }
    if (/^      options:\s*$/.test(rawLine)) {
      inOptions = true;
      continue;
    }
    if (inOptions) {
      const optMatch = rawLine.match(/^        - (.+)$/);
      if (optMatch) {
        current.options.push(optMatch[1].trim());
      } else if (/^\S|^ {0,6}\S/.test(rawLine)) {
        inOptions = false;
      }
    }
  }
  return fields;
}

function makeDiag(clipboard = []) {
  return vm.runInNewContext(diagCode, {
    Date,
    bundleManager: { BundleFlag: { GET_BUNDLE_INFO_DEFAULT: 0 }, async getBundleInfoForSelf() { return { versionName: '1.2.10', versionCode: 1002010 }; } },
    deviceInfo: { deviceType: '2in1', sdkApiVersion: 26, firstApiVersion: 20 },
    connection: { getDefaultNetSync() { return {}; }, getNetCapabilitiesSync() { return { bearerTypes: [1] }; } },
    pasteboard: { MIMETYPE_TEXT_PLAIN: 'text/plain', createData: (_, text) => text, getSystemPasteboard: () => ({ async setData(text) { clipboard.push(text); } }) },
  });
}

test('bug_report.yml template IDs match prefilled URL parameters without resetting editable textareas', () => {
  const yaml = fs.readFileSync(path.join(root, '.github/ISSUE_TEMPLATE/bug_report.yml'), 'utf8');
  const ids = [...yaml.matchAll(/^\s*id:\s*([a-z_]+)\s*$/gm)].map(m => m[1]);
  assert.ok(ids.includes('version'));
  assert.ok(ids.includes('device_note'));
  assert.equal(ids.includes('devices'), false);
  assert.ok(ids.includes('diagnostics'));

  const result = feedback.buildGithubFeedbackUrl({
    report: 'UUHarmony connection diagnostics (local only)\napp: 1.2.10(1002010) buildTag=v1.2.11-macos-beta.9\ndevice: 2in1\nenv api=26 first=20\n---\n[1.00s] epoch=1 first_render',
    appVersion: '1.2.10(1002010)',
    buildTag: 'v1.2.11-macos-beta.9',
    deviceType: '2in1',
    osApi: 26,
  });

  assert.ok(result.url.startsWith(feedback.GITHUB_ISSUE_NEW_URL + '?'));
  assert.equal(result.copiedFullReport, false);
  assert.equal(result.truncated, false);
  assert.equal(result.urlBytes, Buffer.byteLength(result.url, 'utf8'));
  assert.ok(result.urlBytes <= feedback.MAX_FEEDBACK_URL_BYTES);
  assert.equal(result.url.includes('devices='), false);
  assert.equal(result.url.includes('device_note='), false);

  const q = parseQuery(result.url);
  assert.equal(q.get('template'), 'bug_report.yml');
  assert.equal(q.get('labels'), 'bug');
  assert.match(q.get('title'), /^\[Bug\]: /);
  assert.equal(q.get('version'), '1.2.10(1002010) / v1.2.11-macos-beta.9');
  assert.equal(q.has('devices'), false);
  assert.equal(q.has('device_note'), false);
  assert.ok(q.get('diagnostics').startsWith('控制端：HarmonyOS 2in1 / API 26\n被控端：\n\nUUHarmony connection diagnostics'));
  assert.match(q.get('diagnostics'), /first_render/);
  assert.equal(q.has('body'), false);
});

test('generic fallback mode prefills title, labels=bug, and Markdown body', () => {
  const result = feedback.buildGithubFeedbackUrl({
    report: 'line1\nline2',
    appVersion: '1.2.10(1002010)',
    buildTag: 'v1.2.11-macos-beta.9',
    deviceType: 'phone',
    osApi: 26,
    useTemplate: false,
  });
  const q = parseQuery(result.url);
  assert.equal(q.has('template'), false);
  assert.equal(q.get('labels'), 'bug');
  assert.match(q.get('title'), /1\.2\.10\(1002010\)/);
  assert.match(q.get('body'), /### 版本\n1\.2\.10\(1002010\) \/ v1\.2\.11-macos-beta\.9/);
  assert.match(q.get('body'), /### 设备与系统\n控制端：HarmonyOS phone \/ API 26/);
  assert.match(q.get('body'), /```text\nline1\nline2\n```/);
});

test('encoding handles Chinese, CRLF newlines, RFC 3986 punctuation, emoji, and lone surrogates', () => {
  const raw = "中文反馈！\r\n第二行(test)*!'()\n表情😀\uD800结束";
  const encoded = feedback.safeEncodeQueryValue(raw);
  assert.doesNotMatch(encoded, /[!'()*]/);
  assert.doesNotMatch(encoded, /[\r\n]/);
  const decoded = decodeURIComponent(encoded);
  assert.equal(decoded, "中文反馈！\r\n第二行(test)*!'()\n表情😀\uFFFD结束");
  assert.equal(feedback.utf8ByteLength(encoded), Buffer.byteLength(encoded, 'utf8'));
  assert.equal(feedback.utf8ByteLength('中文😀'), Buffer.byteLength('中文😀', 'utf8'));
});

test('secondary redaction strips paths, tokens, cookies, private IPv4, phones, and emails', () => {
  const raw = [
    'win=C:\\Users\\alice\\Documents\\debug.log',
    'win2=C:/Users/bob/Desktop/a.txt',
    'win3=C:\\\\Users\\\\carol\\\\secret.txt',
    'mac=/Users/alice/Library/Logs/uu.log',
    'linux=/home/ubuntu/.config/uu.conf',
    'Authorization: Bearer abcDEF123._~+/=-',
    'hdr=Bearer standaloneTok777',
    'Cookie: session=supersecret; uid=42',
    'Set-Cookie: sid=xyz789; HttpOnly',
    'url=https://example.com/ws?token=topsecret123&access_token=tok999&api_key=k123',
    'password="myPassword!" secret=mySecret',
    'jwt=eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U',
    'ips=192.168.1.25 10.0.0.8 172.16.5.1 172.31.255.254 127.0.0.1 169.254.12.34 100.64.1.2',
    'public_or_ver=4.49.0.6162 172.32.0.1 buildTag=v1.2.11-macos-beta.9 env api=26',
    'phones=13800138000 13912345678 +86 137-1234-5678',
    'nums=1002010 1766934000000',
    'mail=alice.wang@example.com',
  ].join('\r\n');

  const clean = feedback.sanitizeFeedbackText(raw);
  for (const leaked of [
    'alice', 'bob', 'carol', 'ubuntu',
    'abcDEF123', 'standaloneTok777', 'supersecret', 'xyz789', 'topsecret123', 'tok999', 'k123',
    'myPassword', 'mySecret', 'eyJhbGciOiJIUzI1NiJ9',
    '192.168.1.25', '10.0.0.8', '172.16.5.1', '172.31.255.254', '127.0.0.1', '169.254.12.34', '100.64.1.2',
    '13800138000', '13912345678', '137-1234-5678',
    'alice.wang@example.com',
    '\r',
  ]) {
    assert.equal(clean.includes(leaked), false, `Must redact: ${leaked}\nGot:\n${clean}`);
  }
  assert.match(clean, /<user-path>\//);
  assert.match(clean, /Authorization: <redacted>/);
  assert.match(clean, /Bearer <redacted>/);
  assert.match(clean, /Cookie: <redacted>/);
  assert.match(clean, /Set-Cookie: <redacted>/);
  assert.match(clean, /<redacted-jwt>/);
  assert.match(clean, /<private-ip>/);
  assert.match(clean, /<phone>/);
  assert.match(clean, /<email>/);
  // Safe versions, public IP boundary, and non-phone numeric IDs must stay intact.
  assert.ok(clean.includes('4.49.0.6162'));
  assert.ok(clean.includes('172.32.0.1'));
  assert.ok(clean.includes('v1.2.11-macos-beta.9'));
  assert.ok(clean.includes('env api=26'));
  assert.ok(clean.includes('1002010'));
  assert.ok(clean.includes('1766934000000'));
});

test('over-length report truncates middle, keeps head and tail, sets copiedFullReport, and stays <= 6000 bytes', () => {
  const { diag, BUILD_TAG } = makeDiag();
  for (let i = 0; i < 80; i++) {
    diag.addSocket(i, i === 79 ? 'failure' : 'upgrade', 'after_engineio', i === 79 ? -1001 : 0, i === 79 ? 502 : 101, 'timeout');
  }
  const report = diag.render('1.2.10(1002010)', 'HarmonyOS / 2in1');
  const padded = report + '\n[99.99s] leak=C:\\Users\\bob\\f.log token=secret999 phone=13800138000' +
    '\n[100.00s] final_key_event=disconnect_confirmed';
  assert.ok(Buffer.byteLength(feedback.safeEncodeQueryValue(padded), 'utf8') > 6000);

  const result = feedback.buildGithubFeedbackUrl({
    report: padded,
    appVersion: '读取中',
    buildTag: BUILD_TAG,
    deviceType: '2in1',
    osApi: 26,
  });

  assert.equal(result.truncated, true);
  assert.equal(result.copiedFullReport, true);
  assert.equal(result.urlBytes, Buffer.byteLength(result.url, 'utf8'));
  assert.ok(result.urlBytes <= 6000, `URL bytes ${result.urlBytes} exceeded 6000`);
  assert.equal(result.sanitizedReport.includes('secret999'), false);
  assert.equal(result.sanitizedReport.includes('13800138000'), false);
  assert.equal(result.sanitizedReport.includes('bob'), false);
  assert.ok(result.sanitizedReport.includes('final_key_event=disconnect_confirmed'));

  const q = parseQuery(result.url);
  assert.equal(q.get('version'), '1.2.10(1002010) / ' + BUILD_TAG);
  assert.equal(q.has('devices'), false);
  assert.equal(q.has('device_note'), false);
  const diagText = q.get('diagnostics');
  assert.ok(diagText.includes(feedback.CLIPBOARD_FALLBACK_NOTE));
  assert.ok(diagText.includes('控制端：HarmonyOS 2in1 / API 26\n被控端：'));
  assert.ok(diagText.includes('UUHarmony connection diagnostics (local only)'));
  assert.ok(diagText.includes('final_key_event=disconnect_confirmed'));
  assert.equal(diagText.includes('secret999'), false);
  assert.equal(diagText.includes('13800138000'), false);
});

test('single giant line with Chinese and emoji stays strictly <= 6000 bytes', () => {
  const giant = '日志😀'.repeat(2000);
  const result = feedback.buildGithubFeedbackUrl({
    report: giant,
    appVersion: '1.2.10(1002010)',
    buildTag: 'v1.2.11-macos-beta.9',
    deviceType: 'tablet',
    osApi: 26,
  });
  assert.equal(result.truncated, true);
  assert.equal(result.copiedFullReport, true);
  assert.equal(result.urlBytes, Buffer.byteLength(result.url, 'utf8'));
  assert.ok(result.urlBytes <= 6000);
  // Must remain valid UTF-8 / decodable URI component with no lone surrogates.
  const q = parseQuery(result.url);
  assert.ok(q.get('diagnostics').includes(feedback.CLIPBOARD_FALLBACK_NOTE));
  assert.doesNotMatch(q.get('diagnostics'), /[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/);
});

test('tiny maxUrlBytes never throws and still honors limit when metadata fits', () => {
  const result = feedback.buildGithubFeedbackUrl({
    report: 'line\n'.repeat(20) + 'end',
    appVersion: '1.2.10(1002010)',
    buildTag: 'v1.2.11-macos-beta.9',
    deviceType: 'pc',
    osApi: 26,
    maxUrlBytes: 450,
  });
  assert.equal(result.truncated, true);
  assert.equal(result.copiedFullReport, true);
  assert.equal(result.urlBytes, Buffer.byteLength(result.url, 'utf8'));
  assert.ok(result.urlBytes <= 450, `Expected <= 450 bytes, got ${result.urlBytes}`);
});

test('AppSettings places GitHub feedback entry strictly inside diagnostics page and handles fallbacks', async () => {
  const settings = readPage('AppSettings.ets');
  const diagStart = settings.indexOf("}else if(this.page==='diagnostics'){");
  const diagEnd = settings.indexOf("}else if(this.page==='update'){");
  assert.ok(diagStart > 0 && diagEnd > diagStart);
  const diagSection = settings.slice(diagStart, diagEnd);
  assert.match(diagSection, /settingsRunSelfCheck/);
  assert.match(diagSection, /settingsCopyDiagnostics/);
  assert.match(diagSection, /settingsCopyStatus/);
  assert.match(diagSection, /this\.copyDiagnostics\(\)/);
  assert.match(diagSection, /settingsFeedbackGithub/);
  assert.match(diagSection, /settingsClearDiagnostics/);
  assert.equal((settings.match(/settingsFeedbackGithub/g) || []).length, 1);

  const methodStart = settings.indexOf('  private async submitGithubFeedback(');
  const methodEnd = settings.indexOf('  private async openQingqiStore(');
  assert.ok(methodStart > 0 && methodEnd > methodStart);
  const method = settings.slice(methodStart, methodEnd);
  const harness = vm.runInNewContext(stripTypeScriptTypes('new class {\n' + method + '\n}()'), {
    BUILD_TAG: 'v1.2.11-macos-beta.9',
    deviceInfo: { deviceType: '2in1', sdkApiVersion: 26 },
    buildGithubFeedbackUrl: feedback.buildGithubFeedbackUrl,
    diag: { count: () => 1, report: async () => 'app: 1.2.10(1002010) buildTag=v1.2.11-macos-beta.9\ndevice: 2in1\nenv api=26', copyText: async () => false },
    openExternal: async () => true,
  });
  const toasts = [];
  harness.saving = false;
  harness.version = '1.2.10';
  harness.versionCode = 1002010;
  harness.diagCount = 0;
  harness.getUIContext = () => ({ getHostContext: () => ({}), getPromptAction: () => ({ showToast: ({ message }) => toasts.push(message) }) });

  await harness.submitGithubFeedback();
  assert.equal(toasts.pop(), '已打开 GitHub 反馈页面');
  assert.equal(harness.saving, false);

  // Simulate over-length report with clipboard failure -> should not crash and still open browser.
  const hugeHarness = vm.runInNewContext(stripTypeScriptTypes('new class {\n' + method + '\n}()'), {
    BUILD_TAG: 'v1.2.11-macos-beta.9',
    deviceInfo: { deviceType: '2in1', sdkApiVersion: 26 },
    buildGithubFeedbackUrl: feedback.buildGithubFeedbackUrl,
    diag: { count: () => 80, report: async () => 'event=ws\n'.repeat(1000), copyText: async () => false },
    openExternal: async () => true,
  });
  Object.assign(hugeHarness, { saving: false, version: '1.2.10', versionCode: 1002010, diagCount: 0,
    getUIContext: () => ({ getHostContext: () => ({}), getPromptAction: () => ({ showToast: ({ message }) => toasts.push(message) }) }) });
  await hugeHarness.submitGithubFeedback();
  assert.match(toasts.pop(), /复制完整诊断失败/);

  // Simulate over-length report with clipboard success + browser open success.
  const copiedUrls = [];
  const okHarness = vm.runInNewContext(stripTypeScriptTypes('new class {\n' + method + '\n}()'), {
    BUILD_TAG: 'v1.2.11-macos-beta.9',
    deviceInfo: { deviceType: '2in1', sdkApiVersion: 26 },
    buildGithubFeedbackUrl: feedback.buildGithubFeedbackUrl,
    diag: { count: () => 80, report: async () => 'event=ws\n'.repeat(1000), copyText: async (text) => { copiedUrls.push(text); return true; } },
    openExternal: async (_ctx, url) => { assert.ok(Buffer.byteLength(url, 'utf8') <= 6000); return true; },
  });
  Object.assign(okHarness, { saving: false, version: '1.2.10', versionCode: 1002010, diagCount: 0,
    getUIContext: () => ({ getHostContext: () => ({}), getPromptAction: () => ({ showToast: ({ message }) => toasts.push(message) }) }) });
  await okHarness.submitGithubFeedback();
  assert.equal(copiedUrls.length, 1);
  assert.equal(toasts.pop(), '完整诊断已复制到剪贴板，已打开反馈页面');
});

test('bug_report.yml has exactly one required field (summary), renames devices to device_note, and keeps verbatim options', () => {
  const yaml = fs.readFileSync(path.join(root, '.github/ISSUE_TEMPLATE/bug_report.yml'), 'utf8');
  const fields = parseBugReportYaml(yaml);
  const byId = new Map(fields.filter(f => f.id).map(f => [f.id, f]));

  // device_note replaces devices so beta.10 ?devices=... never resets editable textareas.
  for (const id of ['summary', 'version', 'controlled_device', 'category', 'network', 'device_note', 'install_source', 'diagnostics', 'media']) {
    assert.ok(byId.has(id), `Missing field id: ${id}`);
  }
  assert.equal(byId.has('devices'), false);
  const requiredIds = fields.filter(f => f.required).map(f => f.id);
  assert.deepEqual(requiredIds, ['summary']);

  assert.deepEqual(byId.get('controlled_device').options, [
    'macOS（MacBook / Mac）',
    'Windows',
    'HarmonyOS PC（鸿蒙电脑）',
    '其他 / 不确定',
  ]);
  assert.deepEqual(byId.get('category').options, [
    '连接 / 登录 / 远程协助',
    'macOS 被控端',
    '画面 / 帧率 / 黑屏',
    '输入 / 光标 / 快捷键',
    '文件 / 剪贴板 / 终端 / 端口映射',
    '按键方案 / 宏',
    '鸿蒙电脑被控端',
    '其他',
  ]);
  assert.deepEqual(byId.get('network').options, [
    'Wi-Fi',
    '有线网络 / 以太网',
    '蜂窝网络（4G / 5G）',
    '代理 / VPN',
    '校园网 / 公司内网',
    '不确定',
  ]);
  assert.deepEqual(byId.get('install_source').options, [
    'GitHub Releases 自签',
    '轻启商店',
    'HAP Store',
    '从源码构建',
    '其他',
  ]);
});

test('smart linkage prefills exact YAML options for Mac, assist 2001, TLS, Windows, HarmonyOS, video, and network', () => {
  const yaml = fs.readFileSync(path.join(root, '.github/ISSUE_TEMPLATE/bug_report.yml'), 'utf8');
  const fields = parseBugReportYaml(yaml);
  const optionsOf = id => fields.find(f => f.id === id).options;
  const assertOptionsValid = qAll => {
    for (const id of ['controlled_device', 'category', 'network']) {
      for (const val of (qAll.get(id) || [])) {
        assert.ok(optionsOf(id).includes(val), `Value "${val}" for ${id} is not verbatim in bug_report.yml`);
      }
    }
  };

  // 1. Mac diagnostic with inventory anomaly (no connection failure -> macOS 被控端)
  {
    const r = feedback.buildGithubFeedbackUrl({
      report: [
        'UUHarmony connection diagnostics (local only)',
        'app: 1.2.10(1002010) buildTag=v1.2.11-macos-beta.11-local',
        'device: 2in1',
        'env api=26 first=20',
        'env net=wifi',
        'first_inventory_anomaly epoch=2 message=7 reason=screen_geometry_missing blocked=0',
        '---',
        '[1.00s] epoch=2 session target_platform=mac role=desktop',
      ].join('\n'),
      appVersion: '1.2.10(1002010)',
      buildTag: 'v1.2.11-macos-beta.11-local',
      deviceType: '2in1',
      osApi: 26,
    });
    const qAll = parseQueryAll(r.url);
    const q = parseQuery(r.url);
    assertOptionsValid(qAll);
    assert.equal(q.get('controlled_device'), 'macOS（MacBook / Mac）');
    assert.equal(q.get('category'), 'macOS 被控端');
    assert.deepEqual(qAll.get('network'), ['Wi-Fi']);
    assert.equal(q.has('devices'), false);
    assert.equal(q.has('device_note'), false);
    assert.ok(q.get('diagnostics').startsWith('控制端：HarmonyOS 2in1 / API 26\n被控端：macOS（MacBook / Mac）\n\nUUHarmony connection diagnostics'));
    assert.equal(q.get('title'), '[Bug]: macOS 被控端异常');
  }

  // 2. Remote assist 2001 (takes priority over inventory / video)
  {
    const r = feedback.buildGithubFeedbackUrl({
      report: [
        'UUHarmony connection diagnostics (local only)',
        'app: 1.2.10(1002010) buildTag=v1.2.11-macos-beta.10',
        'device: phone',
        'env api=26 first=20',
        'env net=cellular',
        'last_inventory epoch=1 message=7 reason=none',
        '---',
        '[0.50s] join attempt=1 kind=assist platform=mobile wire=2 http=200 code=2001 reason=none',
      ].join('\n'),
      deviceType: 'phone',
      osApi: 26,
    });
    const qAll = parseQueryAll(r.url);
    const q = parseQuery(r.url);
    assertOptionsValid(qAll);
    assert.equal(q.get('category'), '连接 / 登录 / 远程协助');
    assert.equal(q.get('controlled_device'), 'macOS（MacBook / Mac）');
    assert.deepEqual(qAll.get('network'), ['蜂窝网络（4G / 5G）']);
    assert.equal(q.get('title'), '[Bug]: 远程协助 2001');
  }

  // 3. Mac TLS fallback_failure + wifi+vpn multi-select
  {
    const r = feedback.buildGithubFeedbackUrl({
      report: [
        'UUHarmony connection diagnostics (local only)',
        'app: 1.2.10(1002010) buildTag=v1.2.11-macos-beta.11-local',
        'device: 2in1',
        'env api=26 first=20',
        'env net=wifi+vpn',
        '---',
        '[0.80s] epoch=1 session target_platform=mac role=desktop',
        '[1.20s] ws epoch=1 event=fallback_failure phase=pre_upgrade sdk=0 http=0 detail=tls_alert alert=handshake_failure dir=connect candIdx=0',
      ].join('\n'),
      deviceType: '2in1',
      osApi: 26,
    });
    const qAll = parseQueryAll(r.url);
    const q = parseQuery(r.url);
    assertOptionsValid(qAll);
    assert.equal(q.get('controlled_device'), 'macOS（MacBook / Mac）');
    assert.equal(q.get('category'), '连接 / 登录 / 远程协助');
    assert.deepEqual(qAll.get('network'), ['Wi-Fi', '代理 / VPN']);
    assert.equal(q.get('title'), '[Bug]: macOS 连接/TLS 异常');
  }

  // 4. Windows target with v1.2.11-macos-beta.10 buildTag MUST NOT be misclassified as macOS
  {
    const r = feedback.buildGithubFeedbackUrl({
      report: [
        'UUHarmony connection diagnostics (local only)',
        'app: 1.2.10(1002010) buildTag=v1.2.11-macos-beta.10',
        'device: 2in1',
        'env api=26 first=20',
        'env net=ethernet',
        '---',
        '[1.00s] epoch=1 session target_platform=win role=desktop',
        '[2.00s] error=video/no_surface_render',
      ].join('\n'),
      appVersion: '1.2.10(1002010)',
      buildTag: 'v1.2.11-macos-beta.10',
      deviceType: '2in1',
      osApi: 26,
    });
    const qAll = parseQueryAll(r.url);
    const q = parseQuery(r.url);
    assertOptionsValid(qAll);
    assert.equal(q.get('controlled_device'), 'Windows');
    assert.equal(q.get('category'), '画面 / 帧率 / 黑屏');
    assert.deepEqual(qAll.get('network'), ['有线网络 / 以太网']);
    assert.equal(q.has('devices'), false);
    assert.equal(q.has('device_note'), false);
    assert.ok(q.get('diagnostics').startsWith('控制端：HarmonyOS 2in1 / API 26\n被控端：Windows\n\nUUHarmony connection diagnostics'));
    assert.equal(q.get('title'), '[Bug]: 画面/解码异常');
  }

  // 5. platform=1 / Windows + lan + polling_failure + join_http_rejected / code=2002 / code=1131
  {
    const r = feedback.buildGithubFeedbackUrl({
      report: 'env api=26 net=lan\nplatform=1\npolling_failure\njoin_http_rejected\ncode=2002',
    });
    const qAll = parseQueryAll(r.url);
    const q = parseQuery(r.url);
    assertOptionsValid(qAll);
    assert.equal(q.get('controlled_device'), 'Windows');
    assert.equal(q.get('category'), '连接 / 登录 / 远程协助');
    assert.deepEqual(qAll.get('network'), ['有线网络 / 以太网']);
    assert.equal(q.get('title'), '[Bug]: 连接被拒 2002');
  }
  {
    const r = feedback.buildGithubFeedbackUrl({
      report: 'env api=26 net=mobile\nplatform=4\ncode=1131',
    });
    const qAll = parseQueryAll(r.url);
    const q = parseQuery(r.url);
    assertOptionsValid(qAll);
    assert.equal(q.get('controlled_device'), 'macOS（MacBook / Mac）');
    assert.equal(q.get('category'), '连接 / 登录 / 远程协助');
    assert.deepEqual(qAll.get('network'), ['蜂窝网络（4G / 5G）']);
    assert.equal(q.get('title'), '[Bug]: 连接被拒 1131');
  }

  // 6. Controller HarmonyOS MUST NOT be misclassified as controlled_device HarmonyOS PC
  {
    const r = feedback.buildGithubFeedbackUrl({
      report: [
        'UUHarmony connection diagnostics (local only)',
        'app: 1.2.10(1002010) buildTag=v1.2.11-macos-beta.10',
        'device: tablet',
        'env api=26 first=20',
        'env net=unavailable',
        '控制端：HarmonyOS tablet / API 26',
        '---',
        '[0.10s] (no events; reproduce the failure first)',
      ].join('\n'),
      appVersion: '1.2.10(1002010)',
      buildTag: 'v1.2.11-macos-beta.10',
      deviceType: 'tablet',
      osApi: 26,
    });
    const qAll = parseQueryAll(r.url);
    const q = parseQuery(r.url);
    assertOptionsValid(qAll);
    assert.equal(q.has('controlled_device'), false);
    assert.equal(q.has('category'), false);
    assert.equal(q.has('network'), false);
    assert.equal(q.has('devices'), false);
    assert.equal(q.has('device_note'), false);
    assert.ok(q.get('diagnostics').startsWith('控制端：HarmonyOS tablet / API 26\n被控端：\n\nUUHarmony connection diagnostics'));
    assert.equal(q.get('title'), '[Bug]: 问题反馈 (1.2.10(1002010) / v1.2.11-macos-beta.10)');
  }

  // 7. Real HarmonyOS PC target (target_platform=harmony / platform=2) + hevcFallback
  {
    const r = feedback.buildGithubFeedbackUrl({
      report: 'app: 1.2.10(1002010) buildTag=v1.2.11-macos-beta.11-local\nenv api=26 net=wifi\ntarget_platform=harmony\nhevcFallback deadline=5s',
    });
    const qAll = parseQueryAll(r.url);
    const q = parseQuery(r.url);
    assertOptionsValid(qAll);
    assert.equal(q.get('controlled_device'), 'HarmonyOS PC（鸿蒙电脑）');
    assert.equal(q.get('category'), '画面 / 帧率 / 黑屏');
    assert.deepEqual(qAll.get('network'), ['Wi-Fi']);
    assert.equal(q.get('title'), '[Bug]: 画面/解码异常');
  }
  {
    const r = feedback.buildGithubFeedbackUrl({
      report: 'platform=2\nenv api=26 net=none',
    });
    const q = parseQuery(r.url);
    assert.equal(q.get('controlled_device'), 'HarmonyOS PC（鸿蒙电脑）');
    assert.equal(q.has('network'), false);
  }
});

function simulateFreeze(diag) {
  const sample = (nowMs, lastFrameMs, count, gaps, needIdr) => {
    diag.addVideo(5, {
      nowMs, lastFrameMs, generation: 9, videoEpoch: 11, renderedEpoch: 11, running: true,
      codec: 2, hardware: true, width: 2880, height: 1800, codecName: 'opaque',
      accepted: count + 2, submitted: count + 1, decoded: count, rendered: count,
      rtpQueueMs: 3, queueMs: 11, decoderMs: 6, discarded: 5, renderGaps: gaps,
      renderGapMs: gaps ? 860 : 0, needIdr, idrReason: 3, idrMs: needIdr ? 590 : 800,
    }, {
      epoch: 11, completeAus: count + 5, payloadBytes: nowMs * 2000, queueRejected: 9,
      gapWaitMs: 0, gapMaxMs: 252, gapRepaired: 6, gapSkipped: 1, late: 2, jitterMs: 4,
      missing: 2, cause: 'rtp', feedback: { planned: 8, sent: 5, failed: 2, timeout: 1 },
      screenName: 'opaque', token: 'opaque',
    }, { local: 'host', remote: 'relay', ip: '10.1.2.3', rttMs: 44, sdp: 'opaque' }, [27, 26, 1]);
  };
  sample(1000, 998, 12, 0, false);
  sample(2000, 1998, 72, 0, false);
  sample(2600, 1998, 72, 0, true);
  sample(2900, 2858, 73, 1, false);
  sample(4000, 3999, 139, 1, false);
}

test('freeze snapshots include rates, feedback outcomes and both edges without exposing bridge data', () => {
  const { diag } = makeDiag();
  simulateFreeze(diag);
  const report = diag.render('', '');
  assert.match(report, /video_perf .*dt=1100 .*kbps=16000 .*frames=66\/66\/66\/66\/66/);
  assert.match(report, /freeze_before .*ice=host\/relay rtt=44 .*h265\/hw 2880x1800 frames=60\/60\/60\/60\/60/);
  assert.match(report, /freeze_gap .*age=602 q=3\/11 dec=6 drop=9\/5 gap=0\/252\/6\/1\/2 lost=2 jitter=4 needIdr=1\/rtp\/590 nack=27\/26\/1 pli=8\/5\/2\/1/);
  assert.match(report, /freeze_after gapMs=860 .*needIdr=0\/rtp\/800/);
  assert.doesNotMatch(report, /opaque|10\.1\.2\.3/);
  diag.clear();
  assert.doesNotMatch(diag.render('', ''), /video_perf|freeze_/);
  const secret = 'opaque-token=10.1.2.3';
  diag.addVideo(6, { running: true, generation: 1, nowMs: 1, videoEpoch: 1, codec: 1, hardware: false,
    idrReason: 3, idrMs: secret, width: secret, decoded: 0, rendered: 0 },
    { epoch: 1, payloadBytes: 0, cause: secret, gapWaitMs: secret, completeAus: secret },
    { local: secret, remote: 'srflx', rttMs: secret }, [secret, secret, secret]);
  const safe = diag.render('', '');
  assert.match(safe, /ice=\?\/srflx rtt=\? .*h264\/sw/);
  assert.doesNotMatch(safe, /opaque|10\.1\.2\.3|NaN|undefined/);
});

test('a gap hidden between polls is retained and new media epochs reset interval baselines', () => {
  const { diag } = makeDiag();
  const sample = (epoch, nowMs, renderGaps, count) => diag.addVideo(3, {
    nowMs, lastFrameMs: nowMs - 1, videoEpoch: epoch, renderedEpoch: epoch, running: true,
    renderGaps, renderGapMs: 650, rendered: count, decoded: count, submitted: count,
  }, { epoch, payloadBytes: count * 1000, completeAus: count, accepted: count });
  sample(1, 1000, 0, 9);
  sample(1, 1700, 1, 10);
  assert.match(diag.render('', ''), /freeze_after gapMs=650/);
  sample(2, 1800, 2, 1);
  assert.match(diag.render('', ''), /video_perf .*dt=0 .*kbps=0 .*frames=0\/0\/0\/0\/0/);
});

test('settings copy and GitHub feedback keep the failed handshake and inventory under both limits', async () => {
  const settings = readPage('AppSettings.ets');
  const methods = settings.slice(settings.indexOf('  private async copyDiagnostics('), settings.indexOf('  onBackPress()')) +
    settings.slice(settings.indexOf('  private async submitGithubFeedback('), settings.indexOf('  private async openQingqiStore('));
  for (const [term, ack, close] of [['ack_rejected', 900005, 0], ['ws_close', undefined, 1008]]) {
    const clipboard = [];
    const { diag, BUILD_TAG } = makeDiag(clipboard);
    const headers = { 'x-param-plat': '1', 'x-param-vn': '4.49.0.6162', 'x-param-vc': '6162', secret: 'opaque' };
    diag.addJoin('normal', headers, 200, 0, '', 3);
    diag.addSignalMeta(3, 3, 12000, 0);
    diag.addSocket(3, 'fallback_upgrade', 'pre_upgrade', 0, 101);
    diag.addSocket(3, 'first_packet', 'post_upgrade_waiting_engineio', 0, 0);
    diag.addSocket(3, 'engineio_confirmed', 'after_engineio', 0, 0);
    for (let i = 0; i < 100; i++) diag.addSession(3, 'heartbeat', '', i);
    diag.addSignalTerminal(3, term, { state: 'failed', socketConnected: true, controlAck: false,
      ackCode: ack, textFrames: 3, offers: 0, candidateIndex: 0, raw: 'opaque' }, close);
    diag.addSession(3, 'cancel', 'signal_closed');
    diag.addJoin('normal', headers, 200, 0, '', 5);
    diag.addSignalMeta(5, 1, 8000, 0);
    const screenRows = Array.from({ length: 32 }, (_, i) => ({ index: i + 1, screenType: null,
      primary: null, track: null, current: i === 0, name: 'opaque', id: 'opaque' }));
    const info = { screenCount: 32, screenTypes: Array(32).fill(255), screenRows, name: 'opaque', id: 'opaque', malformed: false };
    diag.addInventory(5, info, '', true);
    assert.ok(!diag.render('', '').includes('first_inventory_anomaly'));
    const first = { summary: info, reason: 'screen_track_ambiguous', blocked: true };
    diag.addInventory(5, info, '', false, first);
    simulateFreeze(diag);
    for (let i = 0; i < 150; i++) diag.addInventory(5, info, '', i % 2 === 0);
    assert.equal(diag.count(), 80);
    let url = '';
    const harness = vm.runInNewContext(stripTypeScriptTypes('new class {\n' + methods + '\n}()'), {
      diag, BUILD_TAG, deviceInfo: { deviceType: '2in1', sdkApiVersion: 26 },
      buildGithubFeedbackUrl: feedback.buildGithubFeedbackUrl,
      openExternal: async (_, target) => { url = target; return true; },
    });
    Object.assign(harness, { saving: false, copying: false, copyRevision: 0, version: '1.2.10', versionCode: 1002010,
      getUIContext: () => ({ getHostContext: () => ({}), getPromptAction: () => ({ showToast() {} }) }) });
    await harness.copyDiagnostics();
    await harness.submitGithubFeedback();
    assert.equal(clipboard.length, 2);
    assert.ok(clipboard[0].length <= 16384 && clipboard[0].includes('\n...\n'));
    for (const full of clipboard) {
      assert.equal(full.match(/32:type=omitted\/primary=omitted\/track=omitted\/current=0\]/g)?.length, 2);
    }
    assert.ok(Buffer.byteLength(url, 'utf8') <= 6000);
    const prefilled = parseQuery(url).get('diagnostics');
    assert.ok(prefilled.includes(feedback.CLIPBOARD_FALLBACK_NOTE));
    for (const report of [...clipboard, prefilled]) {
      for (const row of [
        'buildTag=v1.2.11-macos-beta.12-perf-key',
        'video_perf ', 'freeze_before ', 'freeze_gap ', 'freeze_after gapMs=860 ', 'needIdr=1/rtp/590', 'pli=8/5/2/1',
        'join attempt=3 kind=normal platform=pc wire=1 version=4.49.0.6162 build=6162 http=200 code=0 reason=none',
        'epoch=3 signal_meta candidates=3 wsTimeoutMs=12000 candIdx=0',
        'ws epoch=3 event=fallback_upgrade phase=pre_upgrade sdk=0 http=101', 'ws epoch=3 event=first_packet ',
        'ws epoch=3 event=engineio_confirmed phase=after_engineio',
        'epoch=3 signal_terminal termReason=' + term + ' closeCode=' + (close || 'none') + ' ackCode=' + (ack ?? 'none') +
          ' state=failed socketConnected=true controlAck=false textFrames=3 offers=0 candIdx=0',
        'first_inventory_anomaly epoch=5 message=7 reason=screen_track_ambiguous blocked=1',
        'last_inventory epoch=5 message=7 reason=none blocked=0',
      ]) assert.ok(report.includes(row), 'missing ' + row);
      assert.ok(!report.includes('opaque'));
      assert.equal(report.split('signal_terminal').length, 2);
    }
    diag.clear();
    for (let i = 0; i < 90; i++) diag.addSession(7, 'heartbeat', '', i);
    assert.doesNotMatch(await diag.report(), /signal_terminal|inventory|join attempt|signal_meta|engineio_confirmed/);
  }
});
