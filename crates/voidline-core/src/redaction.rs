use std::collections::HashSet;

use serde_json::Value;

// Match both Rust field names and their camelCase or hyphenated wire forms.
const SENSITIVE_SUFFIXES: &[&str] = &[
    "authorization",
    "callbackuri",
    "commandjson",
    "deviceid",
    "ed25519seed",
    "endpointoverride",
    "endpointpin",
    "license",
    "licensekey",
    "password",
    "presharedkey",
    "privatekey",
    "privatekeypkcs8",
    "sensitivehandoff",
    "sensitiveinput",
    "subscriptionurl",
    "token",
    "tunnelseed",
    "username",
    "warpobservation",
    "warpsecret",
];

#[derive(Clone, Default)]
pub struct SecretRedactor {
    exact_values: HashSet<String>,
}

impl std::fmt::Debug for SecretRedactor {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter
            .debug_struct("SecretRedactor")
            .field("registered_secret_count", &self.exact_values.len())
            .finish()
    }
}

impl SecretRedactor {
    pub fn with_secrets(values: impl IntoIterator<Item = String>) -> Self {
        Self {
            exact_values: values
                .into_iter()
                .filter(|value| !value.is_empty())
                .collect(),
        }
    }

    pub fn redact_text(&self, input: &str) -> String {
        let mut output = input.to_owned();
        let mut secrets: Vec<&String> = self.exact_values.iter().collect();
        secrets.sort_by_key(|value| std::cmp::Reverse(value.len()));
        for secret in secrets {
            output = output.replace(secret, "[REDACTED]");
        }
        output
    }

    pub fn redact_json(&self, value: &mut Value) {
        match value {
            Value::Object(map) => {
                for (key, value) in map {
                    if is_sensitive_key(key) {
                        *value = Value::String("[REDACTED]".to_owned());
                    } else {
                        self.redact_json(value);
                    }
                }
            }
            Value::Array(items) => {
                for item in items {
                    self.redact_json(item);
                }
            }
            Value::String(text) => *text = self.redact_text(text),
            _ => {}
        }
    }
}

fn is_sensitive_key(key: &str) -> bool {
    let mut normalized = key.to_ascii_lowercase();
    normalized.retain(|c| !matches!(c, '_' | '-'));
    // ChainProfileRequest.configuration contains the imported profile bytes.
    normalized == "configuration"
        || SENSITIVE_SUFFIXES
            .iter()
            .any(|suffix| normalized.ends_with(suffix))
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn redacts_keys_and_exact_values() {
        let redactor = SecretRedactor::with_secrets(["super-secret".to_owned()]);
        let mut value = json!({
            "profile": {
                "access_token": "token",
                "message": "failed with super-secret",
                "endpoint": "162.159.198.2"
            }
        });
        redactor.redact_json(&mut value);
        assert_eq!(value["profile"]["access_token"], "[REDACTED]");
        assert_eq!(value["profile"]["message"], "failed with [REDACTED]");
        assert_eq!(value["profile"]["endpoint"], "162.159.198.2");
    }

    #[test]
    fn redacts_nested_credential_fields_without_hiding_diagnostic_keys() {
        let mut value = json!({
            "requests": [{
                "license_key": [1, 2],
                "callbackUri": "fixture",
                "sensitive_handoff": [3],
                "sensitiveInput": {"bytes": [4]},
                "auth_username": "fixture",
                "configuration": [5],
                "privateKey": "fixture",
                "private_key_pkcs8": [6],
                "pre-shared-key": "fixture",
                "ed25519_seed": [7],
                "tunnelSeed": [8],
                "Proxy-Authorization": "fixture",
                "subscriptionUrl": "fixture",
                "warpSecret": [9],
                "proxy_password": "fixture",
                "refreshToken": "fixture"
            }],
            "summary_key": "summary",
            "remediation_key": "retry",
            "license_state": "free"
        });
        SecretRedactor::default().redact_json(&mut value);
        for (key, field) in value["requests"][0].as_object().unwrap() {
            assert_eq!(field, "[REDACTED]", "{key}");
        }
        assert_eq!(value["summary_key"], "summary");
        assert_eq!(value["remediation_key"], "retry");
        assert_eq!(value["license_state"], "free");
    }

    #[test]
    fn debug_never_discloses_registered_secrets() {
        let redactor = SecretRedactor::with_secrets(["fixture-private-token".to_owned()]);
        let debug = format!("{redactor:?}");
        assert!(!debug.contains("fixture-private-token"));
        assert!(debug.contains("registered_secret_count: 1"));
    }
}
