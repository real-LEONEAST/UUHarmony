import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

// Emergency override for the UU client version pair. Only the PC controller uses
// it; it exists so a raised server-side minimum can be worked around without a
// rebuild. Values are validated with the same rules as the Rust core.
export interface ClientVersionOverride {
  version: string;
  build: string;
}

export const JOIN_DEFAULT_VERSION: string = '4.49.0.6162';
export const JOIN_DEFAULT_BUILD: string = '6162';
const STORE_NAME: string = 'remote_client_version_v1';
const VERSION_PATTERN: RegExp = /^\d+\.\d+\.\d+(\.\d+)?$/;
const BUILD_PATTERN: RegExp = /^\d{1,8}$/;

export function validClientVersion(raw: string): string {
  return VERSION_PATTERN.test(raw) && raw.length <= 32 ? raw : '';
}

export function validClientBuild(raw: string): string {
  return BUILD_PATTERN.test(raw) ? raw : '';
}

export function emptyClientVersionOverride(): ClientVersionOverride {
  const empty: ClientVersionOverride = { version: '', build: '' };
  return empty;
}

export function loadClientVersionOverride(context: common.Context): ClientVersionOverride {
  try {
    const store: preferences.Preferences = preferences.getPreferencesSync(context, { name: STORE_NAME });
    const rawVersion: preferences.ValueType = store.getSync('version', '');
    const rawBuild: preferences.ValueType = store.getSync('build', '');
    if (typeof rawVersion !== 'string' || typeof rawBuild !== 'string') {
      return emptyClientVersionOverride();
    }
    const version: string = validClientVersion(rawVersion);
    const build: string = validClientBuild(rawBuild);
    if (version.length === 0 || build.length === 0) {
      return emptyClientVersionOverride();
    }
    const result: ClientVersionOverride = { version: version, build: build };
    return result;
  } catch (err) {
    return emptyClientVersionOverride();
  }
}

export async function saveClientVersionOverride(context: common.Context, version: string,
  build: string): Promise<boolean> {
  try {
    const store: preferences.Preferences = preferences.getPreferencesSync(context, { name: STORE_NAME });
    store.putSync('version', version);
    store.putSync('build', build);
    await store.flush();
    return true;
  } catch (err) {
    return false;
  }
}

export async function clearClientVersionOverride(context: common.Context): Promise<boolean> {
  return saveClientVersionOverride(context, '', '');
}
