use std::future::Future;
use std::time::{Duration, Instant};
use tokio::sync::{oneshot, watch};
use tokio::task::JoinHandle;

const MIN_INTERVAL: Duration = Duration::from_millis(250);
const SILENCE: Duration = Duration::from_millis(500);

#[derive(Debug, PartialEq, Eq)]
enum ResultKind { Sent, Failed, Timeout, Closed }

/// At most one write per route. Dropping a route cancels the write, even if
/// the processor itself was aborted. No RTCP I/O on the reassembly task.
struct Pending {
    result: oneshot::Receiver<ResultKind>,
    task: JoinHandle<()>,
}
impl Drop for Pending {
    fn drop(&mut self) { self.task.abort(); }
}

#[derive(Default)]
pub(crate) struct Watchdog {
    pending: Option<Pending>,
    last_frame: Option<Instant>,
    rendered: u32,
    last_pli: Option<Instant>,
    attempts: u8,
    retry: bool,
    urgent: bool,
    unlock_used: bool,
    planned: u64,
    sent: u64,
    failed: u64,
    timed_out: u64,
}

impl Watchdog {
    pub fn reset_route(&mut self) {
        // Keep the rate limit even across rapid screen/SSRC changes.
        *self = Self { last_pli: self.last_pli, ..Self::default() };
    }

    pub fn counters(&self) -> serde_json::Value {
        serde_json::json!({"planned":self.planned, "sent":self.sent,
            "failed":self.failed, "timeout":self.timed_out})
    }

    pub fn send(&mut self, mut done: watch::Receiver<bool>,
                write: impl Future<Output = bool> + Send + 'static) -> bool {
        if self.pending.is_some() || *done.borrow() { return false; }
        let (tx, result) = oneshot::channel();
        self.planned += 1;
        let task = tokio::spawn(async move {
            let outcome = tokio::select! {
                biased;
                _ = done.changed() => ResultKind::Closed,
                result = tokio::time::timeout(MIN_INTERVAL, write) => match result {
                    Ok(true) => ResultKind::Sent,
                    Ok(false) => ResultKind::Failed,
                    Err(_) => ResultKind::Timeout,
                },
            };
            let _ = tx.send(outcome);
        });
        self.pending = Some(Pending { result, task });
        true
    }

    /// None includes "still writing". Only confirmed writes advance backoff.
    pub fn finish(&mut self) -> Option<bool> {
        let outcome = match self.pending.as_mut()?.result.try_recv() {
            Ok(result) => result,
            Err(oneshot::error::TryRecvError::Empty) => return None,
            Err(oneshot::error::TryRecvError::Closed) => ResultKind::Failed,
        };
        self.pending = None;
        match outcome {
            ResultKind::Sent => self.sent += 1,
            ResultKind::Failed => self.failed += 1,
            ResultKind::Timeout => self.timed_out += 1,
            ResultKind::Closed => return None,
        }
        // A newer presentation supersedes late feedback for the old stall.
        if self.last_pli >= self.last_frame {
            self.complete(outcome == ResultKind::Sent);
        }
        Some(outcome == ResultKind::Sent)
    }

    fn complete(&mut self, success: bool) {
        self.retry = !success;
        if success { self.attempts = self.attempts.saturating_add(1); }
    }

    pub fn poll(&mut self, now: Instant, rendered: u32, need_idr: bool,
                loss: bool, unlocked: bool) -> bool {
        self.finish();
        if rendered != 0 && self.rendered != rendered {
            self.rendered = rendered;
            self.last_frame = Some(now);
            self.attempts = 0;
            self.unlock_used = false;
            self.retry = false;
            self.urgent = false;
            // An older output can still arrive while the input gate is closed.
            if !need_idr { return false; }
        }
        if unlocked && !self.unlock_used {
            self.urgent = true;
            self.unlock_used = true;
        }
        if loss && self.attempts == 0 { self.urgent = true; }
        let quiet = now.saturating_duration_since(*self.last_frame.get_or_insert(now));
        let since = self.last_pli.map_or(Duration::MAX, |t| now.saturating_duration_since(t));
        if self.pending.is_some() || since < MIN_INTERVAL { return false; }
        if !self.urgent && !self.retry {
            if self.attempts == 0 {
                let delay = if need_idr || self.rendered == 0 { MIN_INTERVAL } else { SILENCE };
                if quiet < delay { return false; }
            } else {
                // 500 ms while gated, up to 1 s for unexplained silence.
                let delay = if need_idr { SILENCE } else {
                    crate::multistream::startup_pli_delay(self.attempts)
                };
                if since < delay { return false; }
            }
        }
        if self.urgent { self.attempts = 0; }
        self.urgent = false;
        self.last_pli = Some(now);
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    impl Watchdog {
        fn sample(&mut self, now: Instant, rendered: u32, need: bool, loss: bool, unlock: bool) -> bool {
            let due = self.poll(now, rendered, need, loss, unlock);
            if due { self.complete(true); }
            due
        }
    }

    #[tokio::test]
    async fn blocked_write_is_bounded_and_does_not_block_reassembly_or_penalize_retries() {
        let (_stop, done) = watch::channel(false);
        let start = Instant::now();
        let mut w = Watchdog::default();
        assert!(w.poll(start, 0, true, true, false));
        assert!(w.send(done.clone(), std::future::pending()));
        assert!(!w.send(done.clone(), async { true }));
        tokio::task::yield_now().await;
        let mut r = crate::media::Receiver::default();
        let o = r.push(crate::media::Packet { seq:1, timestamp:1, marker:true, payload:vec![0x65], padding_only:false });
        assert_eq!(o.units.len(), 1);
        assert_eq!(w.finish(), None);
        tokio::time::timeout(Duration::from_secs(2), async {
            while w.finish().is_none() { tokio::time::sleep(Duration::from_millis(5)).await; }
        }).await.unwrap();
        assert_eq!((w.timed_out, w.attempts), (1, 0));
        assert!(w.poll(start + MIN_INTERVAL, 0, true, false, false));
        assert!(w.send(done.clone(), async { false }));
        tokio::task::yield_now().await;
        assert_eq!(w.finish(), Some(false));
        assert_eq!((w.failed, w.attempts), (1, 0));
        assert!(w.poll(start + SILENCE, 0, true, false, false));
        assert!(w.send(done, async { true }));
        tokio::task::yield_now().await;
        assert_eq!(w.finish(), Some(true));
        assert_eq!((w.planned, w.sent, w.attempts), (3, 1, 1));
        assert!(!w.poll(start + SILENCE + MIN_INTERVAL, 0, true, false, false));
    }

    #[tokio::test]
    async fn teardown_and_route_change_cancel_outstanding_feedback() {
        let (stop, done) = watch::channel(false);
        let mut w = Watchdog::default();
        let (keep, mut gone) = oneshot::channel::<()>();
        assert!(w.send(done.clone(), async move { let _keep = keep; std::future::pending().await }));
        tokio::task::yield_now().await;
        w.reset_route();
        tokio::task::yield_now().await;
        assert_eq!(gone.try_recv(), Err(oneshot::error::TryRecvError::Closed));
        assert!(w.send(done.clone(), async { panic!("sent after close") }));
        stop.send(true).unwrap();
        tokio::task::yield_now().await;
        assert_eq!(w.finish(), None);
        assert!(!w.send(done, async { true }));
        assert_eq!(w.failed, 0);
    }

    #[test]
    fn smooth_playback_then_silence_after_startup_recovers_on_render() {
        let start = Instant::now();
        let mut w = Watchdog::default();
        let mut sample = |ms, n| w.sample(start + Duration::from_millis(ms), n, false, false, false);
        for frame in 1..=400 {
            assert!(!sample(u64::from(frame) * 40, frame));
        }
        assert!(!sample(16499, 400));
        assert!(sample(16500, 400));
        assert!(!sample(16999, 400));
        assert!(sample(17000, 400));
        assert!(!sample(18000, 401)); // recovery wins over a due retry
        assert!(!sample(18499, 401));
        assert!(sample(18500, 401));
    }

    #[test]
    fn decoder_resync_is_bounded_even_with_continuous_rejections() {
        let start = Instant::now();
        let mut w = Watchdog::default();
        assert!(!w.sample(start, 8, false, false, false));
        let sent: Vec<_> = (1..=16000)
            .filter(|&ms| w.sample(start + Duration::from_millis(ms), 8, true, ms > 250, false))
            .collect();
        assert_eq!(sent, (250..=16_000).step_by(500).collect::<Vec<_>>());
        assert!(!w.sample(start + Duration::from_secs(16), 9, false, true, false));
    }

    #[test]
    fn unlock_expedites_stalled_track_once_and_keeps_minimum_interval() {
        let start = Instant::now();
        let mut w = Watchdog::default();
        let mut sample = |ms, frame, unlock| {
            w.sample(
                start + Duration::from_millis(ms),
                frame,
                false,
                false,
                unlock,
            )
        };
        assert!(!sample(0, 1, false));
        for ms in [500, 1000, 2000, 4000, 8000, 12000] {
            assert!(sample(ms, 1, false));
        }
        assert!(!sample(12001, 1, true));
        assert!(sample(12250, 1, false));
        assert!(!sample(12500, 1, true));
        assert!(!sample(12750, 2, false));
        assert!(sample(12760, 2, true));
        assert!(!sample(12770, 3, false));
        assert!(!sample(13269, 3, false));
    }

    #[test]
    fn route_change_discards_old_frame_and_keeps_throttle() {
        let start = Instant::now();
        let mut w = Watchdog::default();
        assert!(!w.sample(start, 0, true, false, false));
        assert!(w.sample(start + MIN_INTERVAL, 0, true, false, false));
        w.reset_route();
        assert!(!w.sample(start + MIN_INTERVAL, 0, true, true, false));
        assert!(w.sample(start + SILENCE, 0, true, true, false));
        assert!(!w.sample(start + Duration::from_secs(1), 1, false, false, false));
    }
}
