import { DecoderSample, LegacyCaptureCounters, ConnectionInfo } from './ControlCenter';
import { bundleManager } from '@kit.AbilityKit';
import { deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { connection } from '@kit.NetworkKit';
import { MacInventoryAnomaly, MacInventorySummary } from './DisplayModel';

export interface SignalSnapshot {
  state: string;
  ackCode?: number;
  socketConnected?: boolean;
  controlAck?: boolean;
  textFrames?: number;
  offers?: number;
  candidateIndex?: number;
}

const SIGNAL_STATES: string[] = ['engine_wait', 'socket_wait', 'control_wait', 'offer_wait', 'ready',
  'closed', 'failed', 'timed_out', 'cancelled'];
const SIGNAL_TERMS: string[] = [
  'recv_eio_close', 'recv_sio_disconnect', 'recv_sio_connect_error', 'remote_released',
  'ack_rejected', 'ack_format_error', 'ack_app_id_mismatch', 'ack_missing_client_id', 'ack_extra_items',
  'ack_missing_ice_servers', 'ack_bad_ice_id', 'parse_error', 'send_40_failed', 'send_control_failed',
  'ws_close', 'ws_eof', 'ws_error', 'polling_closed', 'polling_failure',
  'handshake_timeout', 'control_ack_timeout', 'overall_timeout', 'engine_heartbeat_timeout', 'cancelled',
  'text_frame_limit', 'binary_frame_limit', 'attachment_limit', 'early_event_limit',
  'candidate_before_control_ack', 'offer_before_control_ack', 'invalid_candidate', 'invalid_remote_candidate',
  'invalid_offer', 'invalid_gzip_answer', 'missing_answer_sdp', 'hevc_level_unverified',
  'primary_decoder_not_ready', 'invalid_room_transport', 'local_device_type_unknown', 'secure_random_failed'
];

interface DiagEvent {
  at: number;
  tag: string;
  event: string;
  epoch: number;
  kind: string;
  platform: string;
  platformWire: string;
  version: string;
  build: string;
  httpStatus: number;
  apiCode: number;
  reason: string;
  phase: string;
  sdkCode: number;
  detail?: string;
  alert?: string;
  dir?: string;
  candIdx?: number;
}

export interface JoinRequestProfile {
  platform: string;
  platformWire: string;
  version: string;
  build: string;
}

// Set explicitly for each prerelease. The bundle version stays independent.
export const BUILD_TAG: string = 'v1.2.11-macos-beta.12-perf-key';
const SESSION_EVENTS: string[] = ['cancel', 'first_render', 'mask_on', 'mask_off', 'inventory_rejected',
  'inventory_restored', 'stats_skipped', 'surface_destroy', 'surface_rebind', 'surface_frame', 'onBackground',
  'onForeground', 'surface_ready', 'heartbeat', 'stopRust', 'reconnect'];
const SESSION_SOURCES: string[] = ['back_button', 'toolbar_disconnect', 'waiting_back', 'titlebar_close',
  'window_close', 'live_preview_blur', 'live_preview_close', 'lock_screen', 'detached_last_close',
  'disconnect_all', 'terminal_return', 'page_pop', 'account_switch', 'logout', 'tray_exit', 'surface_destroyed',
  'surface_rebind_failed', 'surface_timeout', 'application_background', 'window_stage_destroyed',
  'application_destroyed', 'desktop_reconnect', 'codec_fallback', 'user_cancel', 'user_disconnect',
  'control_channel_closed', 'peer_failed', 'peer_poll_failure', 'join_transport_failure', 'remote_socket_closed',
  'video_failure', 'media_error', 'connecting', 'awaiting_frame', 'display_change', 'retry', 'rendered',
  'failure', 'surface', 'no_primary', 'screen_inventory_empty', 'screen_current_filtered', 'screen_type_missing',
  'screen_current_not_in_inventory', 'screen_geometry_missing', 'screen_track_invalid', 'screen_track_ambiguous', 'screen_inventory_limit',
  'screen_id_invalid_or_duplicate', 'screen_name_utf8', 'screen_name_limit', 'screen_message_limit',
  'screen_invalid_wire', 'peer_metrics', 'video_stats', 'video_status', 'video_metrics', 'display_frame',
  'rtp_stats', 'none', 'user_exit', 'surface_destroy', 'auto_recover', 'manual_retry', 'remote_page_closed',
  'ws_reset', 'websocket_transport_error', 'polling_transport_error', 'remote_socket_lost', 'signal_timeout', 'signal_closed',
  'handshake_deadline', 'transport_change', 'text_limit', 'binary_limit'];
const MAX_EVENTS: number = 80;
const MAX_REPORT_CHARS: number = 16 * 1024;
const REASONS: string[] = ['controller_version_too_low', 'empty_or_missing', 'unrecognized'];
const WS_DETAILS: string[] = ['http', 'tls_alert', 'tls_record', 'tls_eof', 'tls_other', 'timeout', 'refused', 'reset', 'eof', 'io',
  'protocol', 'url', 'limit', 'invalid', 'send_failed', 'send_timeout', 'closed', 'none'];
const WS_ALERTS: string[] = ['close_notify', 'unexpected_message', 'bad_record_mac', 'decryption_failed',
  'record_overflow', 'decompression_failure', 'handshake_failure', 'bad_certificate', 'unsupported_certificate',
  'certificate_revoked', 'certificate_expired', 'certificate_unknown', 'illegal_parameter', 'unknown_ca',
  'access_denied', 'decode_error', 'decrypt_error', 'protocol_version', 'insufficient_security', 'internal_error',
  'inappropriate_fallback', 'user_canceled', 'missing_extension', 'unsupported_extension', 'unrecognised_name',
  'bad_certificate_status_response', 'unknown_psk_identity', 'certificate_required', 'no_application_protocol',
  'other_alert'];
const WS_DIRS: string[] = ['connect', 'recv', 'send', 'send_40', 'send_control', 'pong'];
const PEER_STATES: string[] = ['new', 'checking', 'connected', 'completed', 'connecting', 'disconnected', 'failed', 'closed'];

function safeWsDetail(value: string): string {
  return WS_DETAILS.indexOf(value) >= 0 ? value : '';
}

function safeWsAlert(value: string): string {
  return WS_ALERTS.indexOf(value) >= 0 ? value : '';
}

function safeWsDir(value: string): string {
  return WS_DIRS.indexOf(value) >= 0 ? value : '';
}

function safePeerState(value: string): string {
  return PEER_STATES.indexOf(value) >= 0 ? value : 'unknown';
}

function classifyErrMessage(value: string | undefined): string {
  if (value === undefined) {
    return 'none';
  }
  const low: string = value.toLowerCase();
  const vocab: string[] = ['websocket', 'connect', 'connection', 'failed', 'failure', 'handshake',
    'tls', 'ssl', 'certificate', 'cert', 'verify', 'verification', 'timeout', 'timed', 'refused',
    'reset', 'closed', 'error', 'invalid', 'protocol', 'upgrade', 'http', 'status', 'unauthorized',
    'forbidden', 'bad', 'request', 'server', 'client', 'host', 'network', 'unreachable', 'denied'];
  const out: string[] = [];
  for (let i = 0; i < vocab.length; i++) {
    if (low.indexOf(vocab[i]) >= 0 && out.indexOf(vocab[i]) < 0) {
      out.push(vocab[i]);
    }
  }
  return out.length > 0 ? out.join('+') : 'unclassified';
}

function safeVersion(value: string | undefined): string {
  if (value === undefined || value.length < 5 || value.length > 32) {
    return 'invalid';
  }
  if (!/^\d{1,4}(\.\d{1,4}){1,3}$/.test(value)) { return 'invalid'; }
  const parts = value.split('.');
  if (parts.length === 4) {
    const first = Number(parts[0]);
    const second = Number(parts[1]);
    if (first === 10 || first === 127 || (first === 192 && second === 168) ||
        (first === 169 && second === 254) || (first === 172 && second >= 16 && second <= 31) ||
        (first === 100 && second >= 64 && second <= 127)) { return 'invalid'; }
  }
  return value;
}

function safeBuild(value: string | undefined): string {
  if (value === undefined || value.length < 1 || value.length > 10) {
    return 'invalid';
  }
  return /^\d{1,10}$/.test(value) ? value : 'invalid';
}

function safeStatus(value: number): number {
  return Number.isInteger(value) && value >= 100 && value <= 599 ? value : 0;
}

function safeCode(value: number): number {
  return Number.isInteger(value) && value >= 0 && value <= 999999 ? value : -1;
}

function safeReason(value: string): string {
  return REASONS.indexOf(value) >= 0 ? value : 'none';
}

export function joinRequestProfile(headers: Record<string, string>): JoinRequestProfile {
  const wire: string | undefined = headers['x-param-plat'];
  const platform: string = wire === '1' ? 'pc' : wire === '2' ? 'mobile' : 'unknown';
  const platformWire: string = wire === '1' || wire === '2' ? wire : 'unknown';
  return {
    platform: platform,
    platformWire: platformWire,
    version: safeVersion(headers['x-param-vn']),
    build: safeBuild(headers['x-param-vc']),
  };
}

export function httpStatusValue(value: Object | undefined): number {
  if (typeof value === 'number') {
    return safeStatus(value);
  }
  if (typeof value === 'string' && /^\d{3}$/.test(value)) {
    return safeStatus(Number(value));
  }
  return 0;
}

function two(n: number): string {
  return n < 10 ? '0' + n : '' + n;
}

function clock(ms: number): string {
  const d = new Date(ms);
  return d.getFullYear() + '-' + two(d.getMonth() + 1) + '-' + two(d.getDate()) + ' ' +
    two(d.getHours()) + ':' + two(d.getMinutes()) + ':' + two(d.getSeconds());
}

// Fixed-size snapshots. Never retain a peer reply, codec name, address or screen identifier.
interface VideoPoint {
  run: number;
  epoch: number;
  generation: number;
  at: number;
  bytes: number;
  gaps: number;
  frames: number[];
}

function videoNumber(value?: number | null): number {
  return typeof value === 'number' && Number.isFinite(value) && value >= 0 ? Math.min(Math.round(value), 999999) : 0;
}

function videoCandidate(value?: string): string {
  return value && ['host', 'srflx', 'prflx', 'relay'].includes(value) ? value : '?';
}

function videoIdr(v: DecoderSample, capture: LegacyCaptureCounters): string {
  // IdrReason in video.cpp. Keep the last completed wait visible after recovery.
  const causes = ['none', 'start', 'epoch', 'discontinuity', 'oversize', 'busy', 'full', 'stale'];
  let cause = causes[videoNumber(v.idrReason)] || 'other';
  if (cause === 'discontinuity' && capture.cause &&
    ['rtp', 'metadata', 'nal', 'timestamp', 'oversize', 'header'].includes(capture.cause)) {
    cause = capture.cause;
  }
  return (v.needIdr === true ? '1' : '0') + '/' + cause + '/' + videoNumber(v.idrMs);
}

class VideoHistory {
  private last?: VideoPoint;
  private latest: string = '';
  private before: string = '';
  private stall: string = '';
  private after: string = '';
  private waiting: boolean = false;

  sample(run: number, elapsed: number, v: DecoderSample, c: LegacyCaptureCounters,
    ice?: ConnectionInfo | null, nack?: number[]): void {
    if (!v.running || !Number.isSafeInteger(v.nowMs) || !Number.isSafeInteger(c.epoch) ||
      c.epoch !== v.videoEpoch || !Number.isSafeInteger(c.payloadBytes) || c.payloadBytes < 0) { return; }
    const prev = this.last;
    const same = prev && prev.run === run && prev.epoch === c.epoch && prev.generation === (v.generation ?? 0) &&
      v.nowMs >= prev.at && c.payloadBytes >= prev.bytes;
    const ms = same && prev ? v.nowMs - prev.at : 0;
    const age = v.rendered > 0 && v.renderedEpoch === v.videoEpoch && v.lastFrameMs > 0 ?
      videoNumber(v.nowMs - v.lastFrameMs) : 0;
    const stalled = age >= 500;
    const gaps = v.renderGaps || 0;
    const recovered = same && prev && gaps > prev.gaps;
    // Sample at ~1 Hz, but take both edges immediately even for short freezes.
    if (same && ms < 1000 && stalled === this.waiting && !recovered) { return; }
    if (!same) { this.waiting = false; this.latest = ''; }
    const frames = [c.completeAus, v.accepted ?? c.accepted, v.submitted ?? 0, v.decoded, v.rendered];
    const delta = frames.map((n: number, i: number): number => videoNumber(same && prev ? n - prev.frames[i] : 0));
    const kbps = same && prev && ms > 0 ? videoNumber((c.payloadBytes - prev.bytes) * 8 / ms) : 0;
    const codec = v.codec === 2 ? 'h265' : v.codec === 1 ? 'h264' : '?';
    const decoder = v.hardware === true ? 'hw' : v.hardware === false ? 'sw' : '?';
    const rtt = typeof ice?.rttMs === 'number' && ice.rttMs > 0 ? videoNumber(ice.rttMs).toString() : '?';
    const nacks = Array.isArray(nack) && nack.length === 3 ? nack.map((n: number): number => videoNumber(n)).join('/') : '?';
    const feedback = c.feedback;
    const pli = feedback ? [feedback.planned, feedback.sent, feedback.failed, feedback.timeout]
      .map((n: number): number => videoNumber(n)).join('/') : '?';
    const row = 't=' + videoNumber(elapsed) + ' dt=' + videoNumber(ms) +
      ' ice=' + videoCandidate(ice?.local) + '/' + videoCandidate(ice?.remote) + ' rtt=' + rtt +
      ' kbps=' + kbps + ' ' + codec + '/' + decoder + ' ' + videoNumber(v.width || v.codedWidth) + 'x' +
      videoNumber(v.height || v.codedHeight) + ' frames=' + delta.join('/') + ' age=' + age +
      ' q=' + videoNumber(v.rtpQueueMs) + '/' + videoNumber(v.queueMs) + ' dec=' + videoNumber(v.decoderMs) +
      ' drop=' + videoNumber(c.queueRejected) + '/' + videoNumber(v.discarded) +
      ' gap=' + videoNumber(c.gapWaitMs) + '/' + videoNumber(c.gapMaxMs) + '/' + videoNumber(c.gapRepaired) +
      '/' + videoNumber(c.gapSkipped) + '/' + videoNumber(c.late) + ' lost=' + videoNumber(c.missing) +
      ' jitter=' + videoNumber(c.jitterMs) + ' needIdr=' + videoIdr(v, c) + ' nack=' + nacks + ' pli=' + pli;
    if (!this.waiting && (stalled || recovered)) {
      this.before = this.latest;
      this.stall = row;
      this.after = '';
    }
    if (!stalled && (this.waiting || recovered)) {
      this.after = 'gapMs=' + videoNumber(v.renderGapMs) + ' ' + row;
    }
    this.waiting = stalled;
    this.latest = row;
    this.last = { run: run, epoch: c.epoch, generation: v.generation ?? 0, at: v.nowMs, bytes: c.payloadBytes,
      gaps: gaps, frames: frames };
  }

  append(lines: string[]): void {
    if (!this.latest) { return; }
    lines.push('video_perf ' + this.latest);
    if (this.before) { lines.push('freeze_before ' + this.before); }
    if (this.stall) { lines.push('freeze_gap ' + this.stall); }
    if (this.after) { lines.push('freeze_after ' + this.after); }
  }
}

export class ConnectionDiagnostics {
  private video: VideoHistory = new VideoHistory();
  private events: DiagEvent[] = [];
  // References into the same 80 events. Retain one handshake per active and last terminated attempt.
  private handshake: Map<string, DiagEvent> = new Map<string, DiagEvent>();
  private terminal: DiagEvent[] = [];
  private firstInventoryAnomaly: string = '';
  private lastInventory: string = '';
  private began: number = Date.now();

  private lastStates: Map<string, string> = new Map<string, string>();
  private stateEpoch: number = -1;

  // Only fixed vocabulary and bounded numeric counters enter the report. Never
  // pass through raw bridge JSON, error messages, screen names or identifiers.
  private record(epoch: number, event: string, detail: string, group: string): void {
    const id = safeCode(epoch);
    if (id !== this.stateEpoch) {
      this.stateEpoch = id;
      this.lastStates.clear();
    }
    if (group && this.lastStates.get(group) === event + detail) { return; }
    if (group) { this.lastStates.set(group, event + detail); }
    this.push({ at: Date.now(), tag: 'session', epoch: id, event: event, detail: detail,
      kind: '', platform: '', platformWire: '', version: '', build: '', httpStatus: 0,
      apiCode: -1, reason: '', phase: '', sdkCode: 0 });
  }

  addVideo(epoch: number, video: DecoderSample, capture: LegacyCaptureCounters,
    ice?: ConnectionInfo | null, nack?: number[]): void {
    this.video.sample(epoch, Date.now() - this.began, video, capture, ice, nack);
  }

  addSession(epoch: number, event: string, source: string = '', gapMs: number = 0): void {
    if (!SESSION_EVENTS.includes(event)) { return; }
    const value = SESSION_SOURCES.includes(source) ? source : 'other';
    const gap = Number.isSafeInteger(gapMs) && gapMs >= 0 && gapMs <= 86400000 ? gapMs : 0;
    const isSource = event === 'cancel' || event === 'stopRust' || event === 'reconnect';
    const detail = event === 'heartbeat' ? ' gapMs=' + gap :
      (!source || source === 'none' ? '' : (isSource ? ' source=' : ' reason=') + value);
    const group = event.startsWith('mask_') ? 'mask' : event.startsWith('inventory_') ? 'inventory' :
      event === 'stats_skipped' ? event + value : event === 'first_render' ? event : '';
    this.record(epoch, event, event.startsWith('inventory_') ? detail + ' message=7' : detail, group);
  }

  isInventoryAnomaly(info: MacInventorySummary, reason: string): boolean {
    // A healthy mapping is also input-blocked while waiting for its first frame.
    return (!!reason && reason !== 'none') || info.malformed === true;
  }

  addInventory(epoch: number, info: MacInventorySummary, reason: string, blocked: boolean,
    first?: MacInventoryAnomaly | null): void {
    const prefix = 'epoch=' + safeCode(epoch);
    const detail = this.inventoryDetail(info, reason, blocked);
    if (!this.firstInventoryAnomaly) {
      if (first?.summary && this.isInventoryAnomaly(first.summary, first.reason)) {
        this.firstInventoryAnomaly = prefix + this.inventoryDetail(first.summary, first.reason, first.blocked) +
          this.inventoryRowsDetail(first.summary);
      } else if (this.isInventoryAnomaly(info, reason)) {
        this.firstInventoryAnomaly = prefix + detail + this.inventoryRowsDetail(info);
      }
    }
    this.lastInventory = prefix + detail + this.inventoryRowsDetail(info);
    this.record(epoch, 'inventory_summary', detail, 'inventory_summary');
  }

  inventoryDetail(info: MacInventorySummary, reason: string, blocked: boolean): string {
    // Never stringify bridge objects. Counts cap at MAX_SCREENS + 1 (overflow).
    const count = (n: number): number => Number.isInteger(n) && n >= 0 && n <= 33 ? n : -1;
    const types: number[] = [];
    if (Array.isArray(info.screenTypes)) {
      for (let i = 0; i < Math.min(32, info.screenTypes.length); i++) {
        const t = info.screenTypes[i];
        types.push(Number.isInteger(t) && t >= 0 && t <= 255 ? t : -1);
      }
    }
    const code = !reason ? 'none' : SESSION_SOURCES.includes(reason) && reason.startsWith('screen_') ? reason : 'unknown';
    return ' message=7 reason=' + code + ' blocked=' + (blocked === true ? 1 : 0) +
      ' screens=' + count(info.screenCount) + ' screen_types=[' + types.join(',') + ']' +
      ' missing_f5=' + count(info.missingType) + ' missing_track=' + count(info.missingTrack) +
      ' track_zero=' + count(info.trackZero) + ' other_tracks=' + count(info.otherTracks) +
      ' missing_dimensions=' + count(info.missingDimensions) + ' missing_tiers=' + count(info.missingTiers) +
      ' has_current=' + (info.hasCurrent === true ? 1 : 0) + ' current_matched=' + (info.currentMatched === true ? 1 : 0) +
      ' current_on_zero=' + (info.currentOnZero === true ? 1 : 0) + ' malformed=' + (info.malformed === true ? 1 : 0);
  }

  private inventoryRowsDetail(info: MacInventorySummary): string {
    const rows = info.screenRows;
    if (!Array.isArray(rows) || rows.length === 0) { return ''; }
    const boundedValue = (value: number | null, min: number, max: number): string => {
      if (value === null) { return 'omitted'; }
      return Number.isInteger(value) && value >= min && value <= max ? String(value) : 'invalid';
    };
    const parts: string[] = [];
    for (let i = 0; i < Math.min(32, rows.length); i++) {
      const row = rows[i];
      if (!row || !Number.isInteger(row.index) || row.index < 1 || row.index > 32) { continue; }
      parts.push(row.index + ':type=' + boundedValue(row.screenType, 0, 255) +
        '/primary=' + boundedValue(row.primary, 0, 1) + '/track=' + boundedValue(row.track, -1, 31) +
        '/current=' + (row.current === true ? 1 : 0));
    }
    return ' screen_rows=[' + parts.join(',') + ']';
  }

  addContext(epoch: number, platform: string, role: string): void {
    const target = ['mac', 'win', 'harmony'].includes(platform) ? platform : 'unknown';
    const mode = ['desktop', 'watch', 'assist', 'filesOnly', 'lock', 'catalog', 'terminal', 'portMapping']
      .includes(role) ? role : 'unknown';
    this.record(epoch, 'session', ' target_platform=' + target + ' role=' + mode, 'context');
  }

  addTransport(epoch: number, open: boolean, echo: boolean, packets: number, units: number,
    iceState?: string, dtlsState?: string, connectionState?: string, tracks?: number,
    videoRequested?: boolean): void {
    const control = open ? 'open' : 'closed';
    const rtp = packets > 0 ? 'received' : 'waiting';
    let extra = '';
    if (iceState !== undefined || dtlsState !== undefined || connectionState !== undefined ||
      tracks !== undefined || videoRequested !== undefined) {
      const trackCount = tracks !== undefined && Number.isInteger(tracks) && tracks >= 0 && tracks <= 64 ? tracks : -1;
      extra = ' ICE=' + safePeerState(iceState || '') +
        ' DTLS=' + safePeerState(dtlsState || '') +
        ' PC=' + safePeerState(connectionState || '') +
        ' tracks=' + trackCount +
        ' videoReq=' + (videoRequested === true ? 1 : 0);
    }
    this.record(epoch, 'transport', ' CONTROL=' + control + ' echo=' + (echo ? 1 : 0) +
      ' RTP=' + rtp + ' AU=' + (units > 0 ? 'received' : 'waiting') + extra, 'transport');
  }

  addSignalTerminal(epoch: number, reason: string, snapshot?: SignalSnapshot, closeCode: number = 0): void {
    const term = SIGNAL_TERMS.includes(reason) ? reason : 'unknown';
    const state = snapshot?.state ?? '';
    const index = snapshot?.candidateIndex ?? -1;
    const code = term === 'ws_close' && Number.isInteger(closeCode) && closeCode >= 1000 && closeCode <= 4999 ?
      String(closeCode) : 'none';
    const ack = term === 'ack_rejected' ? safeCode(snapshot?.ackCode ?? -1) : -1;
    const detail = ' termReason=' + term + ' closeCode=' + code + ' ackCode=' + (ack < 0 ? 'none' : String(ack)) +
      ' state=' + (SIGNAL_STATES.includes(state) ? state : 'unknown') +
      ' socketConnected=' + (snapshot?.socketConnected === true) + ' controlAck=' + (snapshot?.controlAck === true) +
      ' textFrames=' + safeCode(snapshot?.textFrames ?? -1) + ' offers=' + safeCode(snapshot?.offers ?? -1) +
      ' candIdx=' + (Number.isInteger(index) && index >= 0 && index < 64 ? index : -1);
    this.record(epoch, 'signal_terminal', detail, '');
  }

  addSignalMeta(epoch: number, candidates: number, wsTimeoutMs: number, candidateIndex?: number): void {
    const count = Number.isInteger(candidates) && candidates >= 0 && candidates <= 64 ? candidates : -1;
    const timeout = Number.isInteger(wsTimeoutMs) && wsTimeoutMs >= 0 && wsTimeoutMs <= 60000 ? wsTimeoutMs : -1;
    const idxSuffix = candidateIndex !== undefined && Number.isInteger(candidateIndex) && candidateIndex >= 0 && candidateIndex <= 64 ?
      ' candIdx=' + candidateIndex : '';
    this.record(epoch, 'signal_meta', ' candidates=' + count + ' wsTimeoutMs=' + timeout + idxSuffix, 'signal_meta');
  }

  addDecoder(epoch: number, error: number, system: number, decoded: number, rendered: number, stage: string = ''): void {
    const code = (n: number): number => Number.isInteger(n) && n >= -2147483648 && n <= 2147483647 ? n : 0;
    // A recovered codec can retain the first failure as its frame counters grow.
    if (this.stateEpoch === epoch && this.lastStates.has('decoder') && !error) { return; }
    const location = ['RebindWindow', 'RebindSurface', 'RenderOutputBuffer', 'CreateNativeWindow', 'SetSurface',
      'SetVideoOrientation', 'Start', 'Configure', 'PushInputBuffer', 'OnError'].includes(stage) ? stage : 'unknown';
    this.record(epoch, 'decoder_error', ' code=' + code(error) + ' system=' + code(system) +
      ' decoded=' + safeCode(decoded) + ' rendered=' + safeCode(rendered) + ' stage=' + location, 'decoder');
  }

  addJoin(kind: string, headers: Record<string, string>, httpStatus: number, apiCode: number,
    reason: string, attempt: number): void {
    const profile: JoinRequestProfile = joinRequestProfile(headers);
    this.push({
      at: Date.now(),
      tag: 'join',
      event: '',
      epoch: Number.isInteger(attempt) && attempt >= 0 && attempt <= 999999 ? attempt : 0,
      kind: kind === 'assist' ? 'assist' : 'normal',
      platform: profile.platform,
      platformWire: profile.platformWire,
      version: profile.version,
      build: profile.build,
      httpStatus: safeStatus(httpStatus),
      apiCode: safeCode(apiCode),
      reason: safeReason(reason),
      phase: '',
      sdkCode: 0,
    });
  }

  addSocket(epoch: number, event: string, phase: string, sdkCode: number, httpStatus: number,
    detail: string = '', alert: string = '', dir: string = '', candIdx: number = -1): void {
    this.push({
      at: Date.now(),
      tag: 'ws',
      event: event === 'requested' || event === 'upgrade' || event === 'engineio_confirmed' ||
        event === 'first_packet' || event === 'failure' || event === 'closed' ||
        event === 'connect_false' || event === 'connect_reject' ||
        event === 'fallback_requested' || event === 'fallback_upgrade' ||
        event === 'fallback_failure' || event === 'fallback_closed' ||
        event === 'polling_requested' || event === 'polling_open' ||
        event === 'polling_failure' || event === 'polling_closed' ? event : 'unknown',
      epoch: Number.isInteger(epoch) && epoch >= 0 && epoch <= 999999 ? epoch : 0,
      kind: '',
      platform: '',
      platformWire: '',
      version: '',
      build: '',
      httpStatus: safeStatus(httpStatus),
      apiCode: -1,
      reason: 'none',
      phase: phase === 'pre_upgrade' || phase === 'post_upgrade_waiting_engineio' ||
        phase === 'after_engineio' ? phase : 'unknown',
      sdkCode: Number.isInteger(sdkCode) && sdkCode >= -2147483648 && sdkCode <= 2147483647 ? sdkCode : 0,
      detail: safeWsDetail(detail),
      alert: safeWsAlert(alert),
      dir: safeWsDir(dir),
      candIdx: Number.isInteger(candIdx) && candIdx >= 0 && candIdx <= 64 ? candIdx : -1,
    });
  }

  addVersionOverride(status: string): void {
    this.push({
      at: Date.now(),
      tag: 'version',
      event: status === 'override' || status === 'invalid_version' || status === 'invalid_build' ?
        status : 'default',
      epoch: 0,
      kind: '',
      platform: '',
      platformWire: '',
      version: '',
      build: '',
      httpStatus: 0,
      apiCode: -1,
      reason: 'none',
      phase: '',
      sdkCode: 0,
    });
  }

  private protectedEvent(e: DiagEvent): boolean {
    return this.terminal.includes(e) || this.handshake.get(e.tag === 'join' ? 'join' : e.event) === e;
  }

  private push(event: DiagEvent): void {
    if (event.tag === 'join') {
      this.handshake.clear();
      this.handshake.set('join', event);
    } else if (event.event === 'signal_meta' || (event.tag === 'ws' &&
      ['upgrade', 'fallback_upgrade', 'first_packet', 'engineio_confirmed', 'polling_open'].includes(event.event))) {
      this.handshake.set(event.event, event);
    } else if (event.event === 'signal_terminal') {
      this.terminal = [event];
      this.handshake.forEach((item: DiagEvent): void => {
        if (item.epoch === event.epoch) { this.terminal.push(item); }
      });
    }
    this.events.push(event);
    if (this.events.length > MAX_EVENTS) {
      const drop = this.events.findIndex((item: DiagEvent): boolean => !this.protectedEvent(item));
      this.events.splice(drop, 1);
    }
  }

  addProbe(profile: string, result: string, sdkCode: number, httpStatus: number, message: string): void {
    this.push({
      at: Date.now(),
      tag: 'probe',
      event: result === 'open' || result === 'status' || result === 'err' || result === 'timeout' ||
        result === 'false' || result === 'reject' ? result : 'unknown',
      epoch: 0,
      kind: profile === 'base' || profile === 'noproxy' || profile === 'tls12' ||
        profile === 'noproxy_tls12' || profile === 'skipcert' || profile === 'alloff' ||
        profile === 'live' ? profile : 'unknown',
      platform: '',
      platformWire: '',
      version: '',
      build: '',
      httpStatus: safeStatus(httpStatus),
      apiCode: -1,
      reason: 'none',
      phase: '',
      sdkCode: Number.isInteger(sdkCode) && sdkCode >= -2147483648 && sdkCode <= 2147483647 ? sdkCode : 0,
      detail: classifyErrMessage(message),
    });
  }

  clear(): void {
    this.video = new VideoHistory();
    this.events = [];
    this.handshake.clear();
    this.terminal = [];
    this.firstInventoryAnomaly = '';
    this.lastInventory = '';
    this.lastStates.clear();
    this.began = Date.now();
  }

  count(): number {
    return this.events.length;
  }

  render(appVersion: string, device: string): string {
    const lines: string[] = [];
    lines.push('UUHarmony connection diagnostics (local only)');
    lines.push('generated: ' + clock(Date.now()));
    const version = /^(\d{1,4}(?:\.\d{1,4}){2})\((\d{1,10})\)$/.exec(appVersion);
    lines.push('app: ' + (version ? version[0] : 'unknown') + ' buildTag=' + BUILD_TAG);
    const type = device.split(' / ').pop() || '';
    lines.push('device: ' + (['phone', 'tablet', '2in1', 'pc', 'default', 'wearable', 'tv'].includes(type) ? type : 'unknown'));
    lines.push(this.environment());
    if (this.firstInventoryAnomaly) { lines.push('first_inventory_anomaly ' + this.firstInventoryAnomaly); }
    if (this.lastInventory) { lines.push('last_inventory ' + this.lastInventory); }
    this.video.append(lines);
    const headerLines = lines.length;
    lines.push('---');
    lines.push('reason=unrecognized means the current whitelist cannot classify this rejection; it does not rule out a version problem.');
    lines.push('after_engineio requires the Rust signaling core to confirm Engine.IO; a received message alone stays post_upgrade_waiting_engineio.');
    if (this.events.length === 0) {
      lines.push('(no events; reproduce the failure first)');
    }
    const eventStart = lines.length;
    for (let i = 0; i < this.events.length; i++) {
      const e: DiagEvent = this.events[i];
      const at: string = ((e.at - this.began) / 1000).toFixed(2) + 's';
      if (e.tag === 'session') {
        lines.push('[' + at + '] epoch=' + e.epoch + ' ' + e.event + (e.detail || ''));
      } else if (e.tag === 'join') {
        lines.push('[' + at + '] join attempt=' + e.epoch + ' kind=' + e.kind +
          ' platform=' + e.platform +
          ' wire=' + e.platformWire + ' version=' + e.version + ' build=' + e.build +
          ' http=' + e.httpStatus + ' code=' + e.apiCode + ' reason=' + e.reason);
      } else if (e.tag === 'version') {
        lines.push('[' + at + '] version override=' + e.event);
      } else if (e.tag === 'probe') {
        lines.push('[' + at + '] ws_probe profile=' + e.kind + ' result=' + e.event +
          ' sdk=' + e.sdkCode + ' http=' + e.httpStatus +
          ' msg=' + (e.detail === undefined ? 'none' : e.detail));
      } else {
        const detailSuffix: string = e.detail !== undefined && e.detail.length > 0 ? ' detail=' + e.detail : '';
        const dirSuffix: string = e.dir !== undefined && e.dir.length > 0 ? ' dir=' + e.dir : '';
        const alertSuffix: string = e.alert !== undefined && e.alert.length > 0 ? ' alert=' + e.alert : '';
        const candSuffix: string = e.candIdx !== undefined && e.candIdx >= 0 ? ' candIdx=' + e.candIdx : '';
        lines.push('[' + at + '] ws epoch=' + e.epoch + ' event=' + e.event +
          ' phase=' + e.phase + ' sdk=' + e.sdkCode + ' http=' + e.httpStatus + detailSuffix + dirSuffix + alertSuffix + candSuffix);
      }
    }
    const text = lines.join('\n');
    if (text.length <= MAX_REPORT_CHARS) { return text; }
    // Drop whole, oldest nonessential lines first. Never slice a terminal or inventory row.
    const kept = lines.slice(0, headerLines);
    kept.push('---', '...');
    let size = kept.join('\n').length;
    for (let i = 0; i < this.events.length; i++) {
      if (this.protectedEvent(this.events[i])) { size += 1 + lines[eventStart + i].length; }
    }
    const tail: string[] = [];
    for (let i = this.events.length - 1; i >= 0; i--) {
      const line = lines[eventStart + i];
      if (this.protectedEvent(this.events[i])) { tail.push(line); }
      else if (size + line.length + 1 <= MAX_REPORT_CHARS) {
        size += line.length + 1;
        tail.push(line);
      }
    }
    return kept.concat(tail.reverse()).join('\n');
  }

  private async appVersion(): Promise<string> {
    try {
      const info = await bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      return info.versionName + '(' + info.versionCode + ')';
    } catch (err) {
      return 'unknown';
    }
  }

  private deviceLabel(): string {
    try {
      return deviceInfo.deviceType;
    } catch (err) {
      return 'unknown';
    }
  }

  private environment(): string {
    const lines: string[] = [];
    try {
      lines.push('env api=' + safeCode(deviceInfo.sdkApiVersion) + ' first=' + safeCode(deviceInfo.firstApiVersion));
    } catch (err) {
      lines.push('env os=unavailable');
    }
    try {
      const net = connection.getDefaultNetSync();
      const cap = connection.getNetCapabilitiesSync(net);
      const names: string[] = [];
      const map: string[] = ['cellular', 'wifi', 'bluetooth', 'ethernet', 'vpn'];
      for (let i = 0; i < cap.bearerTypes.length; i++) {
        const bearer: number = cap.bearerTypes[i] as number;
        names.push(bearer >= 0 && bearer < map.length ? map[bearer] : 'other');
      }
      lines.push('env net=' + (names.length > 0 ? names.join('+') : 'none'));
    } catch (err) {
      lines.push('env net=unavailable');
    }
    return lines.join('\n');
  }

  async report(): Promise<string> {
    return this.render(await this.appVersion(), this.deviceLabel());
  }

  async copyText(text: string): Promise<boolean> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      await pasteboard.getSystemPasteboard().setData(data);
      return true;
    } catch (err) {
      return false;
    }
  }

  async copy(): Promise<boolean> {
    try {
      const text: string = await this.report();
      return await this.copyText(text);
    } catch (err) {
      return false;
    }
  }
}

export const diag: ConnectionDiagnostics = new ConnectionDiagnostics();
