use super::*;

// Display data is optional. Never use an arbitrary nickname, identifier, or
// unmasked response field as an account title.
fn masked(value: &str) -> String {
    let s = value.trim();
    let s = s.strip_prefix("+86").unwrap_or(s).trim_start();
    let bytes = s.as_bytes();
    if bytes.len() != 11 || bytes[0] != b'1' ||
        !bytes[..3].iter().all(u8::is_ascii_digit) ||
        !bytes[7..].iter().all(u8::is_ascii_digit) ||
        !bytes[3..7].iter().all(|b| b.is_ascii_digit() || *b == b'*') {
        return String::new();
    }
    format!("{}****{}", &s[..3], &s[7..])
}

pub(super) fn from_profile(data: &Value) -> String {
    ["mobile", "phone", "masked_mobile", "masked_phone"]
        .iter().filter_map(|key| data[*key].as_str()).map(masked)
        .find(|s| !s.is_empty()).unwrap_or_default()
}

#[derive(Serialize)]
struct LabeledAccount<'a> {
    #[serde(flatten)]
    account: &'a Account,
    masked_phone: &'a str,
}
#[derive(Deserialize)]
struct SavedLabel {
    #[serde(default)]
    masked_phone: String,
}

impl Core {
    pub(super) fn export_account(&self) -> String {
        if !self.account_label.is_empty() {
            let mut saved = serde_json::to_string(&LabeledAccount {
                account: &self.account, masked_phone: &self.account_label,
            }).unwrap();
            // The original credential must always fit even if the label cannot.
            if saved.len() <= 1024 { return saved; }
            saved.zeroize();
        }
        serde_json::to_string(&self.account).unwrap()
    }

    pub(super) fn restore_account(&mut self, bytes: &[u8]) -> i32 {
        let Ok(v) = serde_json::from_slice::<Account>(bytes) else { return 1 };
        if v.user_id.is_empty() || v.token.is_empty() || v.csrf.is_empty() { return 1; }
        self.account = v;
        self.account_label = serde_json::from_slice::<SavedLabel>(bytes)
            .map(|s| masked(&s.masked_phone)).unwrap_or_default();
        0
    }

    // This optional read never occupies or cancels the device/session request.
    pub(super) fn label_request(&mut self, input: &Value) -> Value {
        if !self.logged() || self.suspended
            || input["owner"].as_str() != Some(self.wallpaper_account_key().as_str()) {
            return self.reply(None);
        }
        let path = "/api/v1/user/info";
        let headers = self.headers("GET", path, "", "account_label");
        self.reply(Some(json!({"id":0,"kind":"account_label","method":"GET",
            "url":format!("{BASE}{path}"),"body":"","headers":headers,"timeoutMs":6000})))
    }

    pub(super) fn label_response(&mut self, input: &Value) -> Value {
        if self.logged() && !self.suspended
            && input["owner"].as_str() == Some(self.wallpaper_account_key().as_str())
            && input["httpStatus"] == 200 {
            if let Some(body) = input["body"].as_str().filter(|s| s.len() <= 65536)
                .and_then(|s| serde_json::from_str::<Value>(s).ok()) {
                let data = &body["data"];
                if body["code"] == 0 && (data["user_id"].is_null() || data["user_id"] == self.account.user_id) {
                    if self.account_label.is_empty() {
                        self.account_label = from_profile(data);
                    }
                }
            }
        }
        self.reply(None)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn restored_login_gets_only_its_own_masked_label_without_replacing_device_request() {
        let mut c=Core::default();
        let legacy=br#"{"user_id":"fixture","token":"test","csrf":"test"}"#;
        assert_eq!(c.restore_account(legacy),0);
        c.id.client_id="local".into();
        c.pending=Some((23,"devices".into()));
        let mut reply=json!({"op":"account_label_response","owner":c.wallpaper_account_key(),
            "httpStatus":200,"body":json!({"code":0,"data":{"mobile":concat!("+86","138","0000","1234")}}).to_string()});
        let request=c.call(json!({"op":"account_label_request","owner":c.wallpaper_account_key()}));
        assert_eq!(request["request"]["method"],"GET");
        assert!(request["request"]["url"].as_str().unwrap().ends_with("/api/v1/user/info"));
        let mut wrong=reply.clone();
        wrong["owner"]=json!("wrong");
        c.call(wrong);
        assert!(c.account_label.is_empty());
        reply["httpStatus"]=json!(401);
        c.call(reply.clone());
        assert!(c.logged() && c.account_label.is_empty());
        reply["httpStatus"]=json!(200);
        let output=c.call(reply);
        assert_eq!(output["view"]["accountLabel"],"138****1234");
        assert_eq!(c.pending,Some((23,"devices".into())));
        let saved=c.export_account();
        assert!(!saved.contains(concat!("138","0000","1234")));
        let mut restored=Core::default();
        assert_eq!(restored.restore_account(saved.as_bytes()),0);
        assert_eq!(restored.account_label,"138****1234");
        restored.account.token="t".repeat(950);
        let stored=restored.export_account();
        assert!(stored.len()<=1024 && !stored.contains("masked_phone"));
        assert_eq!(from_profile(&json!({"nickname":"not a phone"})),"");
        assert_eq!(from_profile(&json!({"nickname":"139****4567"})),"");
    }
}
