'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

const pagesDir = path.join(__dirname, '../entry/src/main/ets/pages');
const readArk = name => fs.readFileSync(path.join(pagesDir, name), 'utf8')
  .replace(/^import .*\r?\n/gm, '')
  .replace(/^export /gm, '');

const pollingMod = vm.runInNewContext(
  stripTypeScriptTypes(readArk('SignalPolling.ts') + `
    ({
      toPollingUrl,
      extractPollingOrigin,
      isSharedRootOrigin,
      buildPollingHeaders,
      encodePollingBinary,
      encodePollingPayload,
      decodePollingPayload,
      bytesToBase64,
      base64ToBytes,
      SignalPollingClient,
      SIGNAL_HEADER_CONTROLLING,
      SIGNAL_HEADER_STREAMER_VERSION,
      SIGNAL_HEADER_STREAMER_FLAG,
      EIO_RECORD_SEPARATOR,
      POLLING_CONNECT_TIMEOUT_MS,
      POLLING_READ_TIMEOUT_MS,
    });
  `),
  { Date, Math, JSON, Uint8Array, Promise, Number, encodeURIComponent },
);

const flush = () => new Promise(resolve => setImmediate(resolve));

function createDeferred() {
  let resolve;
  let reject;
  const promise = new Promise((res, rej) => { resolve = res; reject = rej; });
  return { promise, resolve, reject };
}

test('URL conversion enforces HTTPS/WSS origin and rejects unsafe schemes or chars', () => {
  assert.equal(
    pollingMod.toPollingUrl('wss://nrd.nie.163.com/socket.io/?transport=websocket&EIO=4', '', 12345, 'abc123'),
    'https://nrd.nie.163.com/socket.io/?EIO=4&transport=polling&t=12345-abc123',
  );
  assert.equal(
    pollingMod.toPollingUrl('wss://sig1.example.com:8443/socket.io/', 'sid-1/x', 999, 'n1'),
    'https://sig1.example.com:8443/socket.io/?EIO=4&transport=polling&t=999-n1&sid=sid-1%2Fx',
  );
  assert.equal(
    pollingMod.toPollingUrl('https://sig2.example.com/socket.io/', 's2', 50, 'n2'),
    'https://sig2.example.com/socket.io/?EIO=4&transport=polling&t=50-n2&sid=s2',
  );
  for (const bad of [
    '',
    'ws://127.0.0.1:18763/socket.io/',
    'http://nrd.nie.163.com/socket.io/',
    'ftp://nrd.nie.163.com/',
    'wss://user:pass@nrd.nie.163.com/',
    'wss://nrd.nie.163.com/#frag',
    'wss://nrd.nie.163.com/\r\n',
  ]) {
    assert.equal(pollingMod.toPollingUrl(bad, '', 1, 'a'), '');
  }
  assert.equal(pollingMod.toPollingUrl('wss://nrd.nie.163.com/', 'bad\nsid', 1, 'a'), '');
});

test('polling headers include all 3 NetEase headers, POST content-type, and shared-origin Connection: close', () => {
  const sharedGet = pollingMod.buildPollingHeaders('tok-secret', 'GET', 'https://nrd.nie.163.com/socket.io/?EIO=4');
  assert.equal(sharedGet['X-NRD-AUTH'], 'tok-secret');
  assert.equal(sharedGet['X-NRD-CONTROLLING'], '0');
  assert.equal(sharedGet['streamer_version'], 'V3.1.14');
  assert.equal(sharedGet['streamer_flag'], '{"sdp_flags":{"gzip_sdp":false}}');
  assert.equal(sharedGet['Connection'], 'close');
  assert.equal(sharedGet['Content-Type'], undefined);

  const namedPost = pollingMod.buildPollingHeaders('tok-secret', 'POST', 'https://sig-a.nie.163.com/socket.io/?EIO=4');
  assert.equal(namedPost['Content-Type'], 'text/plain;charset=UTF-8');
  assert.equal(namedPost['Connection'], undefined);
  assert.equal(namedPost['X-NRD-CONTROLLING'], '0');
  assert.equal(namedPost['streamer_version'], 'V3.1.14');
  assert.equal(namedPost['streamer_flag'], '{"sdp_flags":{"gzip_sdp":false}}');
});

test('Engine.IO 4 RS framing and binary 0x04 contract never double-prefix or lose bytes', () => {
  const alreadyPrefixed = Buffer.from([0x04, 0x08, 0x01, 0x10, 0x02]).toString('base64');
  const encodedAlready = pollingMod.encodePollingBinary(alreadyPrefixed);
  assert.equal(encodedAlready.startsWith('b'), true);
  assert.deepEqual(
    [...Buffer.from(encodedAlready.slice(1), 'base64')],
    [0x04, 0x08, 0x01, 0x10, 0x02],
  );

  const unprefixed = Buffer.from([0x08, 0x01, 0x10, 0x02]).toString('base64');
  const encodedUnprefixed = pollingMod.encodePollingBinary(unprefixed);
  assert.deepEqual(
    [...Buffer.from(encodedUnprefixed.slice(1), 'base64')],
    [0x04, 0x08, 0x01, 0x10, 0x02],
  );

  const gzipWithPrefix = Buffer.from([0x04, 0x1f, 0x8b, 0x08, 0x00]).toString('base64');
  const payload = pollingMod.encodePollingPayload(['40', '2probe', 'b' + gzipWithPrefix]);
  assert.equal(payload, '40\x1e2probe\x1eb' + gzipWithPrefix);

  const decoded = pollingMod.decodePollingPayload(payload);
  assert.equal(decoded.length, 3);
  assert.deepEqual({ ...decoded[0] }, { kind: 'text', data: '40' });
  assert.deepEqual({ ...decoded[1] }, { kind: 'text', data: '2probe' });
  assert.equal(decoded[2].kind, 'binary');
  // Must keep leading 0x04 intact so Rust SignalCore::receive_binary handles gzip uniformly.
  assert.deepEqual([...Buffer.from(decoded[2].data, 'base64')], [0x04, 0x1f, 0x8b, 0x08, 0x00]);
});

test('polling handles open/ping->pong/40/42/binary, keeps GET and POST strictly serial', async () => {
  const requests = [];
  let inFlightGet = 0;
  let inFlightPost = 0;
  let maxGet = 0;
  let maxPost = 0;
  const events = { opens: [], texts: [], binaries: [], failures: [], closed: 0 };

  const transport = {
    request(req) {
      const def = createDeferred();
      const entry = { req, def, aborted: false };
      requests.push(entry);
      if (req.method === 'GET') {
        inFlightGet++;
        maxGet = Math.max(maxGet, inFlightGet);
        def.promise.then(() => { inFlightGet--; }, () => { inFlightGet--; });
      } else {
        inFlightPost++;
        maxPost = Math.max(maxPost, inFlightPost);
        def.promise.then(() => { inFlightPost--; }, () => { inFlightPost--; });
      }
      return { promise: def.promise, abort: () => { entry.aborted = true; } };
    },
  };

  const client = new pollingMod.SignalPollingClient(transport, {
    onOpen: (pi, pt) => events.opens.push([pi, pt]),
    onText: t => events.texts.push(t),
    onBinary: b => events.binaries.push(b),
    onFailure: (h, d) => events.failures.push([h, d]),
    onClosed: () => { events.closed++; },
  }, { autoPong: true, now: () => 1000, nonce: () => 'n1' });

  assert.equal(client.start('wss://sig.example.com/socket.io/?EIO=4&transport=websocket', 'tok-1'), true);
  assert.equal(requests.length, 1);
  assert.equal(requests[0].req.method, 'GET');
  assert.equal(requests[0].req.connectTimeout, 12000);
  assert.equal(requests[0].req.readTimeout, 40000);

  // Engine.IO open + ping + binary frame batched in one GET response.
  const binB64 = Buffer.from([0x04, 0xaa, 0xbb]).toString('base64');
  requests[0].def.resolve({
    status: 200,
    body: '0{"sid":"secret-sid-123","pingInterval":25000,"pingTimeout":20000}\x1e2probe\x1eb' + binB64,
  });
  await flush();
  await flush();

  assert.deepEqual(events.opens, [[25000, 20000]]);
  assert.equal(events.texts[0].startsWith('0{'), true);
  assert.equal(events.texts[1], '2probe');
  assert.deepEqual(events.binaries, [binB64]);

  // autoPong queued POST '3probe' immediately; send two more packets while POST is in flight.
  assert.equal(requests.some(r => r.req.method === 'POST'), true);
  const firstPost = requests.find(r => r.req.method === 'POST');
  assert.equal(firstPost.req.body, '3probe');
  assert.equal(client.sendText('40'), true);
  assert.equal(client.sendText('42["soac",{}]'), true);
  assert.equal(requests.filter(r => r.req.method === 'POST').length, 1);

  firstPost.def.resolve({ status: 200, body: 'ok' });
  await flush();
  await flush();

  const posts = requests.filter(r => r.req.method === 'POST');
  assert.equal(posts.length, 2);
  assert.equal(posts[1].req.body, '40\x1e42["soac",{}]');
  posts[1].def.resolve({ status: 200, body: 'ok' });
  await flush();

  assert.equal(maxGet, 1);
  assert.equal(maxPost, 1);

  // Server close packet '1' ends polling cleanly.
  const secondGet = requests.filter(r => r.req.method === 'GET')[1];
  secondGet.def.resolve({ status: 200, body: '1' });
  await flush();
  assert.equal(events.closed, 1);
  assert.equal(events.failures.length, 0);
  assert.equal(client.isActive, false);
});

test('non-200 HTTP response fails and stop aborts in-flight requests and discards late callbacks', async () => {
  const requests = [];
  const events = { failures: [], texts: [] };
  const client = new pollingMod.SignalPollingClient({
    request(req) {
      const def = createDeferred();
      const entry = { req, def, aborted: false };
      requests.push(entry);
      return { promise: def.promise, abort: () => { entry.aborted = true; } };
    },
  }, {
    onOpen: () => {},
    onText: t => events.texts.push(t),
    onBinary: () => {},
    onFailure: (h, d) => events.failures.push([h, d]),
    onClosed: () => {},
  }, { autoPong: false });

  assert.equal(client.start('wss://sig.example.com/', 'tok'), true);
  requests[0].def.resolve({ status: 403, body: 'denied' });
  await flush();
  assert.deepEqual(events.failures, [[403, 'http']]);
  assert.equal(client.isActive, false);

  // Cancel / stop while GET is in flight.
  events.failures = [];
  assert.equal(client.start('wss://sig.example.com/', 'tok'), true);
  const inflight = requests[1];
  client.stop();
  assert.equal(inflight.aborted, true);
  inflight.def.resolve({ status: 200, body: '0{"sid":"late-sid","pingInterval":1000,"pingTimeout":1000}' });
  await flush();
  assert.equal(events.texts.length, 0);
  assert.equal(events.failures.length, 0);
});

test('SessionClient 3-layer fallback connects via HTTPS polling and never leaks sid/token/URL in diagnostics', async () => {
  const ctxCode = stripTypeScriptTypes(
    readArk('ConnectionDiagnostics.ets') +
    readArk('RemoteConnectionModel.ets') +
    readArk('DisplayModel.ts') +
    readArk('FrameRate.ts') +
    readArk('RemotePreferences.ets') +
    readArk('SignalPolling.ts') +
    readArk('SessionClient.ets') +
    `({ session, diag, BUILD_TAG });`,
  );
  const sockets = [];
  const httpTasks = [];
  const commands = [];
  let rustPoll = 0;

  const { session, diag, BUILD_TAG } = vm.runInNewContext(ctxCode, {
    Date, Math, JSON, Uint8Array, Promise, Number, encodeURIComponent,
    setTimeout: (fn, ms) => setTimeout(fn, ms).unref(), clearTimeout,
    setInterval: () => 1, clearInterval() {},
    deviceLockRequest: { cancel() {} },
    micNative: { stop() {} },
    audioStop() {}, stopVideo() {}, hardStopVideo() {},
    videoStatus: () => '{"reusable":true}',
    hilog: { info() {}, warn() {}, error() {} },
    detached: { hasPane: () => false },
    pcHost: { supported: false },
    windowPolicy: { async applyRemote() {} },
    client: { activeSlot: () => 0, view: { loggedIn: true, wallpaperAccountKey: 'acc', devices: [], refreshes: 0 }, refreshDevices: async () => true },
    center: { view: {}, updateConnection() {}, reset() {} },
    util: { Base64Helper: class { encodeToStringSync(b) { return Buffer.from(b).toString('base64'); } decodeSync(s) { return new Uint8Array(Buffer.from(s, 'base64')); } } },
    webSocket: {
      createWebSocket: () => {
        const handlers = {};
        const sock = { handlers, on: (e, f) => { handlers[e] = f; }, off() {}, connect: async () => true, send: async () => true, close: async () => {} };
        sockets.push(sock);
        return sock;
      },
    },
    http: {
      RequestMethod: { GET: 'GET', POST: 'POST' },
      HttpDataType: { STRING: 0 },
      HttpProtocol: { HTTP1_1: 0 },
      createHttp: () => ({
        request: (url, options) => {
          const def = createDeferred();
          httpTasks.push({ url, options, def });
          return def.promise;
        },
        destroy() {},
      }),
    },
    async invokeNative(raw) {
      const cmd = JSON.parse(raw);
      commands.push(cmd);
      if (cmd.op === 'signal_text' && cmd.text.startsWith('0{')) {
        return JSON.stringify({ signal: { state: 'socket_wait', message: 'wait' }, actions: [{ kind: 'text', text: '40' }] });
      }
      if (cmd.op === 'signal_text' && cmd.text === '40') {
        return JSON.stringify({
          signal: { state: 'control_wait', message: 'wait', controlAck: false },
          actions: [
            { kind: 'text', text: '451-11["control",{}]' },
            { kind: 'binary', base64: Buffer.from([0x04, 0x08, 0x01]).toString('base64') },
          ],
        });
      }
      if (cmd.op === 'signal_text' && cmd.text.startsWith('4311')) {
        return JSON.stringify({ signal: { state: 'ready', message: 'ok', controlAck: true }, actions: [] });
      }
      return '{}';
    },
    async wsCall(raw) {
      const cmd = JSON.parse(raw);
      if (cmd.op === 'ws_poll') {
        rustPoll++;
        return JSON.stringify({ status: 'error', http: 0, code: 0, detail: 'tls_eof', alert: '', dir: 'connect', frames: [{ type: 'error' }] });
      }
      return '{"ok":true}';
    },
  });

  assert.equal(BUILD_TAG, 'v1.2.11-macos-beta.12-perf-diag');
  Object.assign(session, { busy: true });
  const run = session.epoch;
  await session.apply({
    signal: { state: 'engine_wait', message: 'wait', signalingCandidates: 2, candidateIndex: 0, wsConnectTimeoutMs: 12000 },
    actions: [{
      kind: 'connect',
      url: 'wss://nrd.nie.163.com/socket.io/?transport=websocket&EIO=4',
      headers: {
        'X-NRD-AUTH': 'super-secret-token-xyz',
        'X-NRD-CONTROLLING': '0',
        'streamer_version': 'V3.1.14',
        'streamer_flag': '{"sdp_flags":{"gzip_sdp":false}}',
      },
    }],
  }, run);

  // Layer 1 (NetworkKit WS) -> http=400 -> Layer 2 (Rust WS).
  sockets[0].handlers.error({ code: 200, data: '400' });
  await session.rustTick(run);
  await flush();
  assert.equal(rustPoll, 1);

  // Layer 2 (Rust WS) failed tls_eof -> Layer 3 (HTTPS Polling) on same candidate (candIdx=0).
  assert.equal(httpTasks.length, 1);
  assert.equal(httpTasks[0].req === undefined && httpTasks[0].options.header['Connection'], 'close');
  assert.equal(httpTasks[0].options.header['X-NRD-AUTH'], 'super-secret-token-xyz');
  assert.equal(httpTasks[0].options.usingProtocol, 0);

  // Polling receives Engine.IO open -> SignalCore sends 40 via serial POST.
  httpTasks[0].def.resolve({ status: 200, responseCode: 200, result: '0{"sid":"super-secret-sid-999","pingInterval":25000,"pingTimeout":20000}' });
  await flush();
  await flush();
  await flush();
  const post40 = httpTasks.find(t => t.options.method === 'POST');
  assert.ok(post40);
  assert.equal(post40.options.extraData, '40');
  assert.equal(post40.options.header['Content-Type'], 'text/plain;charset=UTF-8');
  post40.def.resolve({ responseCode: 200, result: 'ok' });
  await flush();

  // Polling receives Socket.IO 40 -> SignalCore emits text+binary (already 0x04 prefixed).
  const get2 = httpTasks.filter(t => t.options.method === 'GET')[1];
  get2.def.resolve({ responseCode: 200, result: '40' });
  await flush();
  await flush();
  await flush();
  const postControl = httpTasks.filter(t => t.options.method === 'POST')[1];
  assert.ok(postControl);
  assert.equal(postControl.options.extraData, '451-11["control",{}]');
  // Strict serial POST queue: binary attachment waits until the text POST completes.
  assert.equal(httpTasks.filter(t => t.options.method === 'POST').length, 2);
  postControl.def.resolve({ responseCode: 200, result: 'ok' });
  await flush();
  await flush();
  const postBinary = httpTasks.filter(t => t.options.method === 'POST')[2];
  assert.ok(postBinary);
  assert.equal(postBinary.options.extraData.startsWith('b'), true);
  assert.deepEqual([...Buffer.from(postBinary.options.extraData.slice(1), 'base64')], [0x04, 0x08, 0x01]);
  postBinary.def.resolve({ responseCode: 200, result: 'ok' });
  await flush();

  // Diagnostics contain controlled events only, zero secrets/sid/URLs.
  const report = diag.render('1.2.11(1002011)', 'HarmonyOS / 2in1');
  assert.match(report, /buildTag=v1\.2\.11-macos-beta\.12-perf-diag/);
  assert.match(report, /event=polling_requested .* candIdx=0/);
  assert.match(report, /event=polling_open .* candIdx=0/);
  assert.equal(report.includes('super-secret-token-xyz'), false);
  assert.equal(report.includes('super-secret-sid-999'), false);
  assert.equal(report.includes('nrd.nie.163.com'), false);
  assert.equal(report.includes('/socket.io/'), false);
});
