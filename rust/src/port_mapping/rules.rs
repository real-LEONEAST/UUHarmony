// SPDX-License-Identifier: GPL-3.0-only
use super::*;

/// Demultiplex a shared FILE channel by rule before looking up the stream.
/// Dispatch finishes synchronously so the ordered reader can advance to the next message.
#[derive(Default)]
pub(super) struct RuleTable { rules: Mutex<HashMap<u32, Arc<Ingress>>> }
impl RuleTable {
    pub(super) fn register(&self, id: u32, budget: Arc<Semaphore>) -> Result<Arc<Ingress>, &'static str> {
        let mut rules = self.rules.lock().unwrap();
        if rules.contains_key(&id) { return Err("port_mapping_rule_active"); }
        let ingress = Arc::new(Ingress { routes: Mutex::new(HashMap::new()), budget, failure: watch::channel(None).0 });
        rules.insert(id, ingress.clone());
        Ok(ingress)
    }
    pub(super) fn remove(&self, id: u32) { self.rules.lock().unwrap().remove(&id); }
    pub(super) fn empty(&self) -> bool { self.rules.lock().unwrap().is_empty() }
    pub(super) fn receive(&self, message: &[u8]) -> bool {
        if self.empty() { return false; }
        match decode(message) {
            Ok(None) => false,
            Ok(Some(frame)) => {
                let ingress = self.rules.lock().unwrap().get(&frame.rule).cloned();
                if let Some(ingress) = ingress { ingress.deliver(frame); }
                true
            }
            Err(error) => {
                if let Some(raw) = crate::file_protocol::blob(message, 27) {
                    if crate::file_protocol::uint(raw, 1) == 1 {
                        if let Ok(id) = u32::try_from(crate::file_protocol::uint(raw, 2)) {
                            if let Some(ingress) = self.rules.lock().unwrap().get(&id) { ingress.failure.send_replace(Some(error)); }
                        }
                    }
                }
                true
            }
        }
    }
}
