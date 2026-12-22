export type ProxyPasteAction = 'push_and_paste' | 'native_paste';

export const PASTE_PROXY_MAX_BYTES: number = 30 * 1024;
export const VK_V: number = 86;

export function utf8ByteLength(text: string): number {
  let bytes = 0;
  for (let index = 0; index < text.length; index += 1) {
    const code = text.charCodeAt(index);
    if (code < 0x80) {
      bytes += 1;
    } else if (code < 0x800) {
      bytes += 2;
    } else if (code >= 0xd800 && code <= 0xdbff) {
      const next = index + 1 < text.length ? text.charCodeAt(index + 1) : 0;
      if (next >= 0xdc00 && next <= 0xdfff) {
        bytes += 4;
        index += 1;
      } else {
        bytes += 3;
      }
    } else {
      bytes += 3;
    }
  }
  return bytes;
}

// Only a plain Ctrl+V on a PC host canvas is proxied: any extra modifier,
// mobile touch layouts, dock input or an open keyboard forwards untouched.
export function shouldInterceptPasteShortcut(
  pcSupported: boolean,
  fromDock: boolean,
  externalKeyboard: boolean,
  imeFocused: boolean,
  keyboardOpen: boolean,
  vk: number,
  ctrlPressed: boolean,
  altPressed: boolean,
  shiftPressed: boolean,
  winPressed: boolean,
): boolean {
  return pcSupported && !fromDock && externalKeyboard && !imeFocused && !keyboardOpen &&
    vk === VK_V && ctrlPressed && !altPressed && !shiftPressed && !winPressed;
}

// Paste whichever side is newer: text already synced with Windows (pushed from
// here or received from there), or a Windows clipboard that changed more
// recently, must paste natively so files and host text stay intact.
export function classifyProxyPasteText(content: string, lastSyncedText: string, remoteClipboardNewer: boolean = false): ProxyPasteAction {
  if (content.length === 0 || content.includes('\u0000') || utf8ByteLength(content) > PASTE_PROXY_MAX_BYTES) {
    return 'native_paste';
  }
  if (lastSyncedText.length > 0 && content === lastSyncedText) {
    return 'native_paste';
  }
  if (remoteClipboardNewer) {
    return 'native_paste';
  }
  return 'push_and_paste';
}
