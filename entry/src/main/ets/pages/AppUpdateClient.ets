// 检查更新与多来源下载。普通第三方应用没有系统级安装权限，因此这里只负责
// 版本检测与把 HAP 下载到公共下载目录，安装由用户用已授权签名方式完成。
import { bundleManager, common } from '@kit.AbilityKit';
import { http } from '@kit.NetworkKit';
import { request } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { pcDownloadFolder } from '../pc/PcDownloads';

const REPO: string = 'real-LEONEAST/UUHarmony';
export const GITHUB_REPO_URL: string = 'https://github.com/' + REPO;
export const STORE_DETAIL_URL: string = 'https://www.sydxky.cn/detail.php?id=1341';
const MANIFEST_DIRECT: string = 'https://raw.githubusercontent.com/' + REPO + '/main/version.json';
const MANIFEST_MIRROR: string = 'https://cdn.jsdelivr.net/gh/' + REPO + '@main/version.json';
const GH_PROXY: string = 'https://gh-proxy.com/';
const MAX_MANIFEST_BYTES: number = 65536;

export type UpdateChannel = 'direct' | 'mirror';

export interface UpdateManifest {
  versionCode: number;
  versionName: string;
  notes: string;
  hap: string;
  store?: string;
}

export interface CurrentVersion {
  versionName: string;
  versionCode: number;
}

export interface UpdateCheck {
  ok: boolean;
  hasUpdate: boolean;
  currentName: string;
  currentCode: number;
  latestName: string;
  latestCode: number;
  notes: string;
  hap: string;
  store: string;
  message: string;
}

export interface DownloadResult {
  ok: boolean;
  message: string;
  path: string;
}

export async function currentVersion(): Promise<CurrentVersion> {
  try {
    const info: bundleManager.BundleInfo =
      await bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
    return { versionName: info.versionName, versionCode: info.versionCode };
  } catch (_) {
    return { versionName: '未知', versionCode: 0 };
  }
}

function manifestAllowed(m: UpdateManifest | undefined): boolean {
  if (!m) {
    return false;
  }
  if (!Number.isInteger(m.versionCode) || m.versionCode <= 0 || m.versionCode > 999999999) {
    return false;
  }
  if (typeof m.versionName !== 'string' || !/^\d{1,3}(\.\d{1,3}){1,3}$/.test(m.versionName)) {
    return false;
  }
  if (typeof m.notes !== 'string' || m.notes.length > 4000) {
    return false;
  }
  if (typeof m.hap !== 'string' ||
    !/^https:\/\/github\.com\/real-LEONEAST\/UUHarmony\/releases\/download\/[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+\.hap$/.test(m.hap)) {
    return false;
  }
  if (m.store !== undefined && (typeof m.store !== 'string' || m.store.length > 2048 || !/^https:\/\//.test(m.store))) {
    return false;
  }
  return true;
}

async function fetchManifest(channel: UpdateChannel): Promise<UpdateManifest | undefined> {
  const url: string = channel === 'direct' ? MANIFEST_DIRECT : MANIFEST_MIRROR;
  const task: http.HttpRequest = http.createHttp();
  try {
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 8000,
      readTimeout: 8000,
      usingCache: false,
      maxRedirects: 3
    };
    const response: http.HttpResponse = await task.request(url, options);
    if (response.responseCode !== 200) {
      return undefined;
    }
    const body: string = typeof response.result === 'string' ? response.result : '';
    if (body.length === 0 || body.length > MAX_MANIFEST_BYTES) {
      return undefined;
    }
    const parsed: UpdateManifest = JSON.parse(body) as UpdateManifest;
    return manifestAllowed(parsed) ? parsed : undefined;
  } catch (_) {
    return undefined;
  } finally {
    try { task.destroy(); } catch (_) {}
  }
}

// 先按首选通道检查，失败时自动回退另一通道。
export async function checkUpdate(channel: UpdateChannel): Promise<UpdateCheck> {
  const current: CurrentVersion = await currentVersion();
  const order: UpdateChannel[] = channel === 'direct' ? ['direct', 'mirror'] : ['mirror', 'direct'];
  for (const ch of order) {
    const manifest: UpdateManifest | undefined = await fetchManifest(ch);
    if (manifest) {
      const hasUpdate: boolean = manifest.versionCode > current.versionCode;
      const suffix: string = ch === 'mirror' ? '（来源：GitHub 镜像）' : '（来源：GitHub 直连）';
      return {
        ok: true,
        hasUpdate: hasUpdate,
        currentName: current.versionName,
        currentCode: current.versionCode,
        latestName: manifest.versionName,
        latestCode: manifest.versionCode,
        notes: manifest.notes,
        hap: manifest.hap,
        store: (manifest.store && manifest.store.length > 0) ? manifest.store : STORE_DETAIL_URL,
        message: hasUpdate ? ('发现新版本 ' + manifest.versionName + ' ' + suffix)
          : ('已是最新版本 ' + current.versionName)
      };
    }
  }
  return {
    ok: false,
    hasUpdate: false,
    currentName: current.versionName,
    currentCode: current.versionCode,
    latestName: '',
    latestCode: 0,
    notes: '',
    hap: '',
    store: STORE_DETAIL_URL,
    message: '检查更新失败，请检查网络后重试。'
  };
}

export async function openExternal(context: common.UIAbilityContext, url: string): Promise<boolean> {
  try {
    await context.openLink(url, { appLinkingOnly: false });
    return true;
  } catch (_) {
    return false;
  }
}

function runDownload(context: common.UIAbilityContext, url: string, filePath: string,
  onProgress: (received: number, total: number) => void): Promise<boolean> {
  return new Promise<boolean>((resolve) => {
    const config: request.DownloadConfig = {
      url: url,
      filePath: filePath,
      enableMetered: true,
      background: false,
      title: 'UUHarmonyUpdate'
    };
    request.downloadFile(context, config).then((task: request.DownloadTask) => {
      task.on('progress', (received: number, total: number) => { onProgress(received, total); });
      task.on('complete', () => { resolve(true); });
      task.on('fail', (_err: number) => { resolve(false); });
    }).catch(() => { resolve(false); });
  });
}

// source: 0=GitHub 直连, 1=GitHub 镜像。镜像在 URL 前拼接加速前缀。
export async function downloadHap(context: common.UIAbilityContext, source: UpdateChannel, hapUrl: string,
  versionName: string, onProgress: (received: number, total: number) => void): Promise<DownloadResult> {
  const result: DownloadResult = { ok: false, message: '下载失败', path: '' };
  if (!canIUse('SystemCapability.MiscServices.Download')) {
    result.message = '当前设备不支持应用内下载，请前往 HAP Store 获取。';
    return result;
  }
  if (typeof hapUrl !== 'string' || hapUrl.length === 0) {
    result.message = '缺少下载地址，请重新检查更新。';
    return result;
  }
  const fileName: string = 'UUHarmony-v' + (versionName.length > 0 ? versionName : 'update') + '.hap';
  const tempDir: string = context.cacheDir + '/update';
  const tempPath: string = tempDir + '/' + fileName;
  try {
    if (!(await fileIo.access(tempDir).catch(() => false))) {
      await fileIo.mkdir(tempDir).catch(() => {});
    }
    await fileIo.unlink(tempPath).catch(() => {});
    const url: string = source === 'mirror' ? (GH_PROXY + hapUrl) : hapUrl;
    const downloaded: boolean = await runDownload(context, url, tempPath, onProgress);
    if (!downloaded) {
      result.message = '下载中断，请重试或换用其他来源。';
      return result;
    }
    const stat = await fileIo.stat(tempPath);
    if (!stat.isFile() || stat.size <= 0) {
      result.message = '下载文件无效，请重试或换用其他来源。';
      return result;
    }
    const folder: string = await pcDownloadFolder(context, true);
    if (folder.length === 0) {
      result.ok = true;
      result.path = tempPath;
      result.message = '已下载到应用缓存，但未能获取公共下载目录。';
      return result;
    }
    const destPath: string = folder + '/' + fileName;
    await fileIo.unlink(destPath).catch(() => {});
    await fileIo.copyFile(tempPath, destPath);
    await fileIo.unlink(tempPath).catch(() => {});
    result.ok = true;
    result.path = destPath;
    result.message = '已下载到 ' + destPath;
    return result;
  } catch (_) {
    result.message = '下载失败，请重试或换用其他来源。';
    return result;
  }
}
