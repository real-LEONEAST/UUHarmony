// SPDX-License-Identifier: GPL-3.0-only
import { hilog } from '@kit.PerformanceAnalysisKit';
import { TrackpadObservation } from './TrackpadGestures';

export function logTrackpadObservation(observation: TrackpadObservation): void {
  try {
    hilog.info(0x0303, 'UUTrackpad',
      'gesture=%{public}d contacts=%{public}d peak=%{public}d event=%{public}s action=%{public}s candidate=%{public}s',
      observation.gesture, observation.contacts, observation.peakContacts, observation.end ?? 'contacts',
      observation.action, observation.candidate);
  } catch (_) {}
}

export function logTrackpadShortcut(observation: TrackpadObservation, queued: boolean): void {
  try {
    hilog.info(0x0303, 'UUTrackpad', 'gesture=%{public}d shortcut=%{public}s queued=%{public}d',
      observation.gesture, observation.candidate, queued ? 1 : 0);
  } catch (_) {}
}
