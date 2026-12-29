export const GITHUB_ISSUE_NEW_URL: string = 'https://github.com/real-LEONEAST/UUHarmony/issues/new';
export const GITHUB_ISSUE_TEMPLATE: string = 'bug_report.yml';
export const MAX_FEEDBACK_URL_BYTES: number = 6000;
export const CLIPBOARD_FALLBACK_NOTE: string = '完整诊断已复制到剪贴板，请直接粘贴替换。';
const OMITTED_MIDDLE_LINE: string = '...(中间日志已省略，请粘贴剪贴板中的完整报告)...';

const CONTROLLED_DEVICE_MAC: string = 'macOS（MacBook / Mac）';
const CONTROLLED_DEVICE_WINDOWS: string = 'Windows';
const CONTROLLED_DEVICE_HARMONY: string = 'HarmonyOS PC（鸿蒙电脑）';

const CATEGORY_CONNECT: string = '连接 / 登录 / 远程协助';
const CATEGORY_MAC: string = 'macOS 被控端';
const CATEGORY_VIDEO: string = '画面 / 帧率 / 黑屏';

const NETWORK_WIFI: string = 'Wi-Fi';
const NETWORK_ETHERNET: string = '有线网络 / 以太网';
const NETWORK_CELLULAR: string = '蜂窝网络（4G / 5G）';
const NETWORK_VPN: string = '代理 / VPN';

export interface FeedbackUrlInput {
  report: string;
  appVersion?: string;
  buildTag?: string;
  deviceType?: string;
  osApi?: number;
  title?: string;
  useTemplate?: boolean;
  maxUrlBytes?: number;
}

export interface FeedbackUrlResult {
  url: string;
  urlBytes: number;
  sanitizedReport: string;
  copiedFullReport: boolean;
  truncated: boolean;
}

interface QueryParam {
  key: string;
  value: string;
}

function isValidOctet(raw: string): boolean {
  if (!/^\d{1,3}$/.test(raw)) {
    return false;
  }
  const n: number = Number(raw);
  return n >= 0 && n <= 255;
}

function isPrivateIpv4(ip: string): boolean {
  const parts: string[] = ip.split('.');
  if (parts.length !== 4) {
    return false;
  }
  if (!isValidOctet(parts[0]) || !isValidOctet(parts[1]) ||
    !isValidOctet(parts[2]) || !isValidOctet(parts[3])) {
    return false;
  }
  const a: number = Number(parts[0]);
  const b: number = Number(parts[1]);
  return a === 10 ||
    a === 127 ||
    (a === 192 && b === 168) ||
    (a === 169 && b === 254) ||
    (a === 172 && b >= 16 && b <= 31) ||
    (a === 100 && b >= 64 && b <= 127);
}

// Secondary redaction pass before placing any diagnostic text into a URL or clipboard fallback.
export function sanitizeFeedbackText(raw: string): string {
  if (!raw) {
    return '';
  }
  let text: string = raw.replace(/\r\n/g, '\n').replace(/\r/g, '\n');

  // Local user paths (Windows, macOS, Linux, including JSON-escaped double backslashes).
  text = text.replace(
    /\b[A-Za-z]:(?:\\\\|\\|\/)Users(?:\\\\|\\|\/)[^\\/\s"'<>|:*?\n]+(?:\\\\|\\|\/)?/gi,
    '<user-path>/'
  );
  text = text.replace(/\/Users\/[^/\s"'<>|:*?\n]+\/?/g, '<user-path>/');
  text = text.replace(/\/home\/[^/\s"'<>|:*?\n]+\/?/g, '<user-path>/');

  // Authorization headers, cookies, bearer tokens, JWTs, and common credential key-value pairs.
  text = text.replace(/\b(Bearer)\s+[A-Za-z0-9._~+/=-]+/gi, '$1 <redacted>');
  text = text.replace(/\b(set-cookie|cookie|authorization)\s*[:=]\s*[^\n]+/gi, '$1: <redacted>');
  text = text.replace(
    /\b(access_?token|refresh_?token|id_?token|auth_?token|session_?token|csrf_?token|api_?key|secret_?key|token|secret|password|passwd|session_?id|jsessionid|pwd)\s*([:=])\s*(?:"[^"]*"|'[^']*'|[^\s,;\]})&]+)/gi,
    '$1$2<redacted>'
  );
  text = text.replace(/\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b/g, '<redacted-jwt>');

  // Email addresses.
  text = text.replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g, '<email>');

  // Mainland China mobile phone numbers (plain, +86 prefix, or 3-4-4 grouped).
  text = text.replace(
    /(^|[^0-9A-Za-z])(?:\+?86[-\s]?)?1[3-9](?:\d{9}|\d[-\s]\d{4}[-\s]\d{4})(?=$|[^0-9A-Za-z])/g,
    '$1<phone>'
  );

  // Private, loopback, link-local, and CGNAT IPv4 addresses.
  text = text.replace(
    /(^|[^0-9.])(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})(?=$|[^0-9.])/g,
    (match: string, prefix: string, ip: string): string => {
      return isPrivateIpv4(ip) ? prefix + '<private-ip>' : match;
    }
  );

  return text;
}

function sanitizeSurrogates(value: string): string {
  let out: string = '';
  for (let i = 0; i < value.length; i++) {
    const code: number = value.charCodeAt(i);
    if (code >= 0xD800 && code <= 0xDBFF) {
      if (i + 1 < value.length) {
        const next: number = value.charCodeAt(i + 1);
        if (next >= 0xDC00 && next <= 0xDFFF) {
          out += value.charAt(i) + value.charAt(i + 1);
          i++;
          continue;
        }
      }
      out += '\uFFFD';
    } else if (code >= 0xDC00 && code <= 0xDFFF) {
      out += '\uFFFD';
    } else {
      out += value.charAt(i);
    }
  }
  return out;
}

export function safeEncodeQueryValue(value: string): string {
  return encodeURIComponent(sanitizeSurrogates(value))
    .replace(/[!'()*]/g, (ch: string): string => '%' + ch.charCodeAt(0).toString(16).toUpperCase());
}

export function utf8ByteLength(value: string): number {
  let bytes: number = 0;
  for (let i = 0; i < value.length; i++) {
    const code: number = value.charCodeAt(i);
    if (code < 0x80) {
      bytes += 1;
    } else if (code < 0x800) {
      bytes += 2;
    } else if (code >= 0xD800 && code <= 0xDBFF && i + 1 < value.length) {
      const next: number = value.charCodeAt(i + 1);
      if (next >= 0xDC00 && next <= 0xDFFF) {
        bytes += 4;
        i++;
      } else {
        bytes += 3;
      }
    } else {
      bytes += 3;
    }
  }
  return bytes;
}

function buildUrl(params: QueryParam[]): string {
  const parts: string[] = [];
  for (let i = 0; i < params.length; i++) {
    parts.push(safeEncodeQueryValue(params[i].key) + '=' + safeEncodeQueryValue(params[i].value));
  }
  return GITHUB_ISSUE_NEW_URL + '?' + parts.join('&');
}

function cleanMeta(value: string | undefined): string {
  if (!value) {
    return '';
  }
  const trimmed: string = sanitizeFeedbackText(value).trim();
  if (!trimmed || trimmed === '读取中' || trimmed === '未知' || trimmed === 'unknown') {
    return '';
  }
  return trimmed;
}

function extractReportMeta(report: string, pattern: RegExp): string {
  const match: RegExpExecArray | null = pattern.exec(report);
  return match && match[1] ? cleanMeta(match[1]) : '';
}

function extractHeaderLines(lines: string[]): string[] {
  // Include template device lines, both inventory summaries and the four video snapshots.
  const maxHead: number = Math.min(20, lines.length);
  for (let i = 0; i < maxHead; i++) {
    if (lines[i] === '---') {
      return lines.slice(0, i + 1);
    }
  }
  return lines.slice(0, Math.min(8, lines.length));
}

// The last failed handshake can be far from the tail after a retry or a long display trace.
// Pick at most one row per stage, only from that attempt, after the secondary redaction pass.
function handshakeLines(lines: string[]): number[] {
  const indices: number[] = [];
  let end = lines.length - 1;
  let attempt = '';
  for (let i = end; i >= 0; i--) {
    const terminal = /\] epoch=(\d+) signal_terminal /.exec(lines[i]);
    if (terminal) {
      attempt = terminal[1];
      indices.push(i);
      end = i - 1;
      break;
    }
  }
  const seen: string[] = [];
  for (let i = end; i >= 0; i--) {
    const match = /\] (?:join attempt|(?:ws )?epoch)=(\d+) (kind=|signal_meta |event=(?:upgrade|fallback_upgrade|polling_open|first_packet|engineio_confirmed) )/.exec(lines[i]);
    if (!match) { continue; }
    if (!attempt) { attempt = match[1]; }
    if (match[1] !== attempt || seen.includes(match[2])) { continue; }
    indices.unshift(i);
    seen.push(match[2]);
    if (match[2] === 'kind=') { break; }
  }
  return indices;
}

function clampSuffixSafe(value: string, start: number): string {
  let idx: number = Math.max(0, Math.min(value.length, start));
  if (idx > 0 && idx < value.length) {
    const code: number = value.charCodeAt(idx);
    if (code >= 0xDC00 && code <= 0xDFFF) {
      idx++;
    }
  }
  return value.slice(idx);
}

function clampPrefixSafe(value: string, end: number): string {
  let idx: number = Math.max(0, Math.min(value.length, end));
  if (idx > 0 && idx < value.length) {
    const code: number = value.charCodeAt(idx - 1);
    if (code >= 0xD800 && code <= 0xDBFF) {
      idx--;
    }
  }
  return value.slice(0, idx);
}

function detectControlledDevice(report: string): string {
  if (!report) {
    return '';
  }
  // 1. Authoritative target_platform emitted by ConnectionDiagnostics.addContext().
  const targetMatch: RegExpExecArray | null = /\btarget_platform=(mac|win|harmony)\b/i.exec(report);
  if (targetMatch && targetMatch[1]) {
    const target: string = targetMatch[1].toLowerCase();
    if (target === 'mac') {
      return CONTROLLED_DEVICE_MAC;
    }
    if (target === 'win') {
      return CONTROLLED_DEVICE_WINDOWS;
    }
    if (target === 'harmony') {
      return CONTROLLED_DEVICE_HARMONY;
    }
  }

  // 2. Strip metadata that would cause false positives:
  //    - buildTag=v1.2.11-macos-beta.* always contains "macos" regardless of target OS.
  //    - "UUHarmony" contains "Harmony" and controller lines contain "HarmonyOS <deviceType>".
  const stripped: string = report
    .replace(/\bbuildTag=[^\s]+/gi, ' ')
    .replace(/^app:[^\n]*$/gim, ' ')
    .replace(/^UUHarmony\b[^\n]*$/gim, ' ')
    .replace(/控制端\s*[:：][^\n]*/g, ' ')
    .replace(/\bHarmonyOS\s+(?:phone|tablet|2in1|pc|default|wearable|tv|\/\s*(?:phone|tablet|2in1|pc|default|wearable|tv))\b/gi, ' ');

  if (/\b(?:last_inventory|first_inventory_anomaly|mac_target)\b/i.test(stripped) ||
    /\bplatform=4\b/.test(stripped) ||
    /\b(?:macos|macbook|mac)\b/i.test(stripped)) {
    return CONTROLLED_DEVICE_MAC;
  }
  if (/\bplatform=1\b/.test(stripped) ||
    /\bwindows\b/i.test(stripped) ||
    /被控端\s*[:：][^\n]*\bwin\b/i.test(stripped)) {
    return CONTROLLED_DEVICE_WINDOWS;
  }
  if (/\bplatform=2\b/.test(stripped) ||
    /鸿蒙电脑/.test(stripped) ||
    /\bharmony_?target\b/i.test(stripped) ||
    /\bharmonyos\s*pc\b/i.test(stripped) ||
    /被控端\s*[:：][^\n]*(?:harmonyos|harmony|鸿蒙)/i.test(stripped)) {
    return CONTROLLED_DEVICE_HARMONY;
  }
  return '';
}

function detectCategory(report: string): string {
  if (!report) {
    return '';
  }
  if (/\bjoin_http_rejected\b/i.test(report) ||
    /\bkind=assist\b/i.test(report) ||
    /\bcode=(?:2001|2002|1131)\b/.test(report) ||
    /\bfallback_failure\b/i.test(report) ||
    /\btls_/i.test(report) ||
    /\bpolling_failure\b/i.test(report)) {
    return CATEGORY_CONNECT;
  }
  if (/\b(?:first_inventory_anomaly|last_inventory|mac_target)\b/i.test(report)) {
    return CATEGORY_MAC;
  }
  if (/video\//i.test(report) ||
    /\bno_surface_render\b/i.test(report) ||
    /hevcFallback|hevc_fallback/i.test(report)) {
    return CATEGORY_VIDEO;
  }
  return '';
}

function detectNetworks(report: string): string[] {
  if (!report) {
    return [];
  }
  const match: RegExpExecArray | null = /^env\b[^\n]*\bnet=([^\s]+)/mi.exec(report);
  if (!match || !match[1]) {
    return [];
  }
  const tokens: string[] = match[1].toLowerCase().split(/[+,]/);
  const out: string[] = [];
  for (let i = 0; i < tokens.length; i++) {
    const token: string = tokens[i].trim();
    let mapped: string = '';
    if (token === 'wifi' || token === 'wi-fi') {
      mapped = NETWORK_WIFI;
    } else if (token === 'ethernet' || token === 'lan') {
      mapped = NETWORK_ETHERNET;
    } else if (token === 'cellular' || token === 'mobile') {
      mapped = NETWORK_CELLULAR;
    } else if (token === 'vpn') {
      mapped = NETWORK_VPN;
    }
    if (mapped && out.indexOf(mapped) < 0) {
      out.push(mapped);
    }
  }
  return out;
}

function buildAutoTitle(report: string, versionLabel: string, controlledDevice: string, category: string): string {
  const isMac: boolean = controlledDevice === CONTROLLED_DEVICE_MAC;
  const codeMatch: RegExpExecArray | null = /\bcode=(2001|2002|1131)\b/.exec(report);
  const hasAssist: boolean = /\bkind=assist\b/i.test(report);
  if (hasAssist && codeMatch && codeMatch[1]) {
    return '[Bug]: 远程协助 ' + codeMatch[1];
  }
  if (hasAssist) {
    return '[Bug]: 远程协助连接异常';
  }
  if (codeMatch && codeMatch[1]) {
    return '[Bug]: 连接被拒 ' + codeMatch[1];
  }
  if (/\bjoin_http_rejected\b/i.test(report)) {
    return '[Bug]: 入房请求被拒';
  }
  if (/\btls_/i.test(report)) {
    return isMac ? '[Bug]: macOS 连接/TLS 异常' : '[Bug]: 连接/TLS 异常';
  }
  if (/\b(?:fallback_failure|polling_failure)\b/i.test(report)) {
    return isMac ? '[Bug]: macOS 信令连接异常' : '[Bug]: 信令连接异常';
  }
  if (category === CATEGORY_VIDEO) {
    return '[Bug]: 画面/解码异常';
  }
  if (category === CATEGORY_MAC) {
    return '[Bug]: macOS 被控端异常';
  }
  return versionLabel ? '[Bug]: 问题反馈 (' + versionLabel + ')' : '[Bug]: 问题反馈';
}

function formatGenericBody(versionLabel: string, deviceLabel: string, category: string,
  networks: string[], diagnostics: string): string {
  const sections: string[] = [];
  if (versionLabel) {
    sections.push('### 版本\n' + versionLabel);
  }
  if (deviceLabel) {
    sections.push('### 设备与系统\n' + deviceLabel);
  }
  if (category) {
    sections.push('### 问题类别\n' + category);
  }
  if (networks.length > 0) {
    sections.push('### 网络环境\n' + networks.join(' / '));
  }
  sections.push('### 复现步骤与现象\n（请补充操作步骤、实际现象与预期结果）');
  sections.push('### 连接诊断报告（已脱敏）\n```text\n' + diagnostics + '\n```');
  return sections.join('\n\n');
}

export function buildGithubFeedbackUrl(input: FeedbackUrlInput): FeedbackUrlResult {
  const useTemplate: boolean = input.useTemplate !== false;
  const maxUrlBytes: number = input.maxUrlBytes !== undefined && input.maxUrlBytes > 0
    ? input.maxUrlBytes
    : MAX_FEEDBACK_URL_BYTES;

  const sanitizedReport: string = sanitizeFeedbackText(input.report);
  const reportVersion: string = extractReportMeta(sanitizedReport, /^app:\s*([^\s]+)(?:\s+buildTag=|\s*$)/m);
  const reportBuildTag: string = extractReportMeta(sanitizedReport, /^app:\s*[^\n]*\bbuildTag=([^\s]+)/m);
  const reportDevice: string = extractReportMeta(sanitizedReport, /^device:\s*([^\s]+)/m);
  const reportApiRaw: string = extractReportMeta(sanitizedReport, /^env\s+api=(\d+)/m);

  const appVersion: string = cleanMeta(input.appVersion) || reportVersion;
  const buildTag: string = cleanMeta(input.buildTag) || reportBuildTag;
  const deviceType: string = cleanMeta(input.deviceType) || reportDevice;
  const osApi: number = input.osApi !== undefined && Number.isInteger(input.osApi) && input.osApi > 0
    ? input.osApi
    : (reportApiRaw ? Number(reportApiRaw) : 0);

  let versionLabel: string = '';
  if (appVersion && buildTag && appVersion.indexOf(buildTag) < 0) {
    versionLabel = appVersion + ' / ' + buildTag;
  } else {
    versionLabel = appVersion || buildTag;
  }

  const controlledDevice: string = detectControlledDevice(sanitizedReport);
  const category: string = detectCategory(sanitizedReport);
  const networks: string[] = detectNetworks(sanitizedReport);

  let controllerLine: string = '控制端：HarmonyOS';
  if (deviceType) {
    controllerLine += ' ' + deviceType;
  }
  if (osApi > 0) {
    controllerLine += ' / API ' + osApi;
  }
  const deviceLabel: string = (deviceType || osApi > 0 || controlledDevice)
    ? sanitizeFeedbackText(controllerLine + '\n被控端：' + controlledDevice)
    : '';
  const templateDiagnostics: string = (useTemplate && deviceLabel)
    ? (sanitizedReport ? deviceLabel + '\n\n' + sanitizedReport : deviceLabel)
    : sanitizedReport;

  const title: string = cleanMeta(input.title) ||
    buildAutoTitle(sanitizedReport, versionLabel, controlledDevice, category);

  const compose = (diagnosticsText: string): string => {
    const params: QueryParam[] = [];
    if (useTemplate) {
      params.push({ key: 'template', value: GITHUB_ISSUE_TEMPLATE });
      params.push({ key: 'labels', value: 'bug' });
      params.push({ key: 'title', value: title });
      if (versionLabel) {
        params.push({ key: 'version', value: versionLabel });
      }
      if (controlledDevice) {
        params.push({ key: 'controlled_device', value: controlledDevice });
      }
      if (category) {
        params.push({ key: 'category', value: category });
      }
      for (let i = 0; i < networks.length; i++) {
        params.push({ key: 'network', value: networks[i] });
      }
      if (diagnosticsText) {
        params.push({ key: 'diagnostics', value: diagnosticsText });
      }
    } else {
      params.push({ key: 'labels', value: 'bug' });
      params.push({ key: 'title', value: title });
      params.push({ key: 'body', value: formatGenericBody(versionLabel, deviceLabel, category, networks, diagnosticsText) });
    }
    return buildUrl(params);
  };

  const fullUrl: string = compose(templateDiagnostics);
  const fullBytes: number = utf8ByteLength(fullUrl);
  if (fullBytes <= maxUrlBytes) {
    return {
      url: fullUrl,
      urlBytes: fullBytes,
      sanitizedReport: sanitizedReport,
      copiedFullReport: false,
      truncated: false
    };
  }

  // Over budget: keep header summary + trailing key events and note clipboard fallback.
  const lines: string[] = templateDiagnostics.length > 0 ? templateDiagnostics.split('\n') : [];
  let headLines: string[] = extractHeaderLines(lines);
  let tailPool: string[] = lines.slice(headLines.length);

  const buildCandidate = (head: string[], tail: string[]): string => {
    const parts: string[] = [CLIPBOARD_FALLBACK_NOTE];
    if (head.length > 0) {
      parts.push('');
      parts.push(head.join('\n'));
    }
    if (head.length + tail.length < lines.length) {
      parts.push(OMITTED_MIDDLE_LINE);
    }
    if (tail.length > 0) {
      parts.push(tail.join('\n'));
    }
    return compose(parts.join('\n'));
  };

  // Keep complete row details on the clipboard. In the URL, remove the
  // optional row lists before sacrificing a handshake or a video snapshot.
  const handshake = handshakeLines(tailPool).map((index: number): string => tailPool[index]);
  if (utf8ByteLength(buildCandidate(headLines, handshake)) > maxUrlBytes) {
    headLines = headLines.map((line: string): string =>
      /^(first_inventory_anomaly|last_inventory) /.test(line) ? line.replace(/ screen_rows=\[[^\]]*\]$/, '') : line);
  }
  // Reserve room for at least the note and some tail lines if header itself is too long.
  while (headLines.length > 0 && utf8ByteLength(buildCandidate(headLines, [])) > maxUrlBytes) {
    headLines = headLines.slice(0, headLines.length - 1);
  }
  tailPool = lines.slice(headLines.length);
  const priority = handshakeLines(tailPool);
  // Shrink the optional context only for unusually small custom URL limits.
  while (priority.length > 0) {
    const evidence = priority.map((index: number): string => tailPool[index]);
    if (utf8ByteLength(buildCandidate(headLines, evidence)) <= maxUrlBytes) { break; }
    priority.shift();
  }

  // Binary search the maximum number of trailing lines that fit within maxUrlBytes.
  let lo: number = 0;
  let hi: number = tailPool.length;
  let bestUrl: string = '';
  while (lo <= hi) {
    const mid: number = Math.floor((lo + hi) / 2);
    const tail = tailPool.filter((line: string, index: number): boolean =>
      index >= tailPool.length - mid || priority.includes(index));
    const candidate: string = buildCandidate(headLines, tail);
    if (utf8ByteLength(candidate) <= maxUrlBytes) {
      bestUrl = candidate;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }

  // If no full trailing line fits (e.g., a single huge line), keep a bounded suffix.
  if (hi <= 0 && tailPool.length > 0 && priority.length === 0) {
    const lastLine: string = tailPool[tailPool.length - 1];
    const headText: string = headLines.length > 0 ? headLines.join('\n') + '\n' : '';
    const prefix: string = CLIPBOARD_FALLBACK_NOTE + '\n\n' + headText + OMITTED_MIDDLE_LINE + '\n';
    let sLo: number = 1;
    let sHi: number = lastLine.length;
    while (sLo <= sHi) {
      const mid: number = Math.floor((sLo + sHi) / 2);
      const suffix: string = clampSuffixSafe(lastLine, lastLine.length - mid);
      const candidate: string = compose(prefix + suffix);
      if (utf8ByteLength(candidate) <= maxUrlBytes) {
        bestUrl = candidate;
        sLo = mid + 1;
      } else {
        sHi = mid - 1;
      }
    }
  }

  // Extreme fallback when even headers + note exceed maxUrlBytes.
  if (!bestUrl) {
    let nLo: number = 0;
    let nHi: number = CLIPBOARD_FALLBACK_NOTE.length;
    bestUrl = compose('');
    while (nLo <= nHi) {
      const mid: number = Math.floor((nLo + nHi) / 2);
      const candidate: string = compose(clampPrefixSafe(CLIPBOARD_FALLBACK_NOTE, mid));
      if (utf8ByteLength(candidate) <= maxUrlBytes) {
        bestUrl = candidate;
        nLo = mid + 1;
      } else {
        nHi = mid - 1;
      }
    }
  }

  return {
    url: bestUrl,
    urlBytes: utf8ByteLength(bestUrl),
    sanitizedReport: sanitizedReport,
    copiedFullReport: true,
    truncated: true
  };
}
