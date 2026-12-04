// Manual SMS-code sign-in helpers. Pure functions only: no storage, no network,
// no logging. This file never sees a full phone number or code from the backend.
export const SMS_PHONE_LENGTH: number = 11;

// Digits only; the server contract used here is mainland China (country code 86).
export function smsPhoneDigits(value: string): string {
  return (value || '').replace(/[^0-9]/g, '').slice(0, SMS_PHONE_LENGTH);
}

export function smsPhoneValid(value: string): boolean {
  return /^1\d{10}$/.test(smsPhoneDigits(value));
}

export function smsCodeDigits(value: string): string {
  return (value || '').replace(/[^0-9]/g, '').slice(0, 8);
}

export function smsCodeValid(value: string): boolean {
  return /^\d{4,8}$/.test(smsCodeDigits(value));
}

// The entry is rendered only when the build advertises the capability.
export function smsEntryVisible(supported: boolean, loggedIn: boolean): boolean {
  return supported === true && loggedIn !== true;
}

export function smsBusy(state: string): boolean {
  return state === 'sending' || state === 'registering' || state === 'verifying';
}

// The code field follows the code's own lifetime, not the resend cooldown: the
// cooldown gates a new code and must never hide a code that is still usable.
export function smsCodeEntryVisible(codeLeftSec: number): boolean {
  return codeLeftSec > 0;
}

export function smsCooldownSec(deadlineMs: number, nowMs: number): number {
  if (!(deadlineMs > nowMs)) { return 0; }
  return Math.ceil((deadlineMs - nowMs) / 1000);
}

export function smsSendEnabled(state: string, phone: string, cooldownSec: number): boolean {
  return !smsBusy(state) && cooldownSec <= 0 && smsPhoneValid(phone);
}

export function smsSubmitEnabled(state: string, code: string, codeLeftSec: number): boolean {
  return !smsBusy(state) && smsSubmitStateOpen(state) && smsCodeEntryVisible(codeLeftSec) && smsCodeValid(code);
}

export function smsSendLabel(cooldownSec: number): string {
  return cooldownSec > 0 ? '重新获取（' + cooldownSec + ' 秒）' : '获取验证码';
}

// Compact form for an inline button next to the phone field; the full sentence above
// stays available to screen readers.
export function smsSendShortLabel(cooldownSec: number): string {
  return cooldownSec > 0 ? '重发 ' + cooldownSec + 's' : '获取验证码';
}

// Closed or failed transactions are errors; states the user can recover from by asking
// for a new code are warnings; a pending request is not yet a result.
const SMS_ERROR_STATES: string[] = ['challenge', 'rate_limited', 'rejected', 'network_error',
  'attempts_exhausted', 'invalid_response', 'unavailable', 'off'];
const SMS_WARNING_STATES: string[] = ['expired', 'cooldown'];

export function smsStatusTone(state: string): string {
  if (SMS_ERROR_STATES.indexOf(state) >= 0) { return 'error'; }
  if (SMS_WARNING_STATES.indexOf(state) >= 0) { return 'warning'; }
  if (smsBusy(state)) { return 'pending'; }
  return 'info';
}

// States where the current code may no longer be submitted. A security challenge and a
// rate limit close the transaction; the rest mean no live code, no budget or no
// provider. Ordinary mistakes (rejected / network_error / cooldown / invalid_code) stay
// open so the user can correct the digits by hand.
const SMS_SUBMIT_CLOSED: string[] = ['challenge', 'rate_limited', 'expired', 'attempts_exhausted',
  'invalid_response', 'already_signed_in', 'unavailable', 'off', 'idle', 'registering', 'sending'];

export function smsSubmitStateOpen(state: string): boolean {
  return SMS_SUBMIT_CLOSED.indexOf(state) < 0;
}

// Deadlines are derived from the view snapshot; a stale snapshot never keeps a button live.
export function smsDeadline(nowMs: number, seconds: number): number {
  return seconds > 0 ? nowMs + seconds * 1000 : 0;
}
