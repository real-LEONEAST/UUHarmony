//! The UI owns both the windows and the per-account preference. Only a connected
//! desktop can request a change. Tag every transition to discard late UI replies.
use std::sync::Mutex;

// A wallpaper-only notification must never start a mask or change its ticket.
static REVISION: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
pub fn refresh_image() { REVISION.fetch_add(1, std::sync::atomic::Ordering::Relaxed); }
#[no_mangle]
pub extern "C" fn uu_saver_revision() -> u32 { REVISION.load(std::sync::atomic::Ordering::Relaxed) }

const RESTORE: u32 = 1;
const OFF: u32 = 2;
const BLACK: u32 = 3;
struct State {
    sessions: usize,
    ticket: u32,
    actual: u8,
    requested: u8,
    result: Option<u64>,
}
static STATE: Mutex<State> = Mutex::new(State { sessions: 0, ticket: 0, actual: 1, requested: 2, result: None });
impl State {
    fn issue(&mut self, action: u32) -> u32 {
        self.ticket = (self.ticket.wrapping_add(4) & !3) | action;
        self.result = None;
        self.ticket
    }
}
pub fn connected() {
    let mut state = STATE.lock().unwrap();
    state.sessions += 1;
    if state.sessions == 1 { state.requested = 2; state.issue(RESTORE); }
}
pub fn disconnected() {
    let mut state = STATE.lock().unwrap();
    state.sessions = state.sessions.saturating_sub(1);
    if state.sessions == 0 { state.issue(0); state.actual = 1; }
}
pub fn current() -> u8 { STATE.lock().unwrap().actual }
#[no_mangle]
pub extern "C" fn uu_privacy_ticket() -> u32 { STATE.lock().unwrap().ticket }
#[no_mangle]
pub extern "C" fn uu_privacy_result(ticket: u32, mode: i32) -> i32 {
    let mut state = STATE.lock().unwrap();
    if ticket != state.ticket || state.sessions == 0 { return -1; }
    // ArkTS reports the effective mask (3), off (1), or a negative failure stage.
    state.actual = if mode == 3 { state.requested } else { 1 };
    state.result = Some(match mode {
        1 | 3 => 0,
        -199..=-110 => mode.unsigned_abs() as u64,
        _ => 106,
    });
    0
}

pub async fn request(mode: u8) -> u64 {
    let ticket = {
        let mut state = STATE.lock().unwrap();
        if state.sessions == 0 { return 103; }
        state.requested = mode;
        state.issue(if mode == 1 { OFF } else { BLACK })
    };
    let until = tokio::time::Instant::now() + std::time::Duration::from_secs(8);
    loop {
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        let mut state = STATE.lock().unwrap();
        if state.ticket != ticket { return 104; }
        if let Some(error) = state.result {
            return if error == 0 && state.actual != mode { 106 } else { error };
        }
        if tokio::time::Instant::now() >= until {
            state.issue(0);
            state.actual = 1;
            return 105;
        }
    }
}
