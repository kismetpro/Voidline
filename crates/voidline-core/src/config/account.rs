use std::net::{Ipv4Addr, Ipv6Addr};

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use super::{DEFAULT_PROFILE_ID, EndpointSettings};

/// Account-scoped Zero Trust endpoint addresses. Port and SNI remain in
/// the device-wide network settings. Only registration and legacy recovery
/// require the official ingress ranges; manual overrides accept any IP pair.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct ManagedEndpointIps {
    pub ipv4: Ipv4Addr,
    pub ipv6: Ipv6Addr,
}

impl ManagedEndpointIps {
    pub fn from_endpoint(endpoint: &EndpointSettings) -> Self {
        Self {
            ipv4: endpoint.ipv4,
            ipv6: endpoint.ipv6,
        }
    }

    /// Registration currently accepts only the documented Zero Trust ingress
    /// address families. Keep the same contract when recovering an older
    /// schema from its migration backup.
    pub fn matches_zero_trust_contract(&self) -> bool {
        self.ipv4.octets()[..3] == [162, 159, 197]
            && self.ipv6.segments()[..3] == [0x2606, 0x4700, 0x0102]
    }
}

/// Persisted WARP account. Network settings live on [`super::AppConfig::network`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct Account {
    pub id: Uuid,
    pub name: String,
    /// Zero Trust IPv4/IPv6 returned by registration. Schema 10 stored the
    /// same addresses inside a full `managed_endpoint` object.
    #[serde(
        default,
        alias = "managed_endpoint",
        skip_serializing_if = "Option::is_none"
    )]
    pub managed_endpoint_ips: Option<ManagedEndpointIps>,
    /// Explicit local override; the registration-owned pair remains available
    /// for reset and is never replaced by a network-settings edit.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub zero_trust_endpoint_override: Option<ManagedEndpointIps>,
    /// Active Zero Trust endpoint subscription selected for this account.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub zero_trust_subscription_id: Option<Uuid>,
    #[serde(default, skip_serializing_if = "super::PrivateNetwork::is_empty")]
    pub private_network: super::PrivateNetwork,
    /// Allow peer-initiated Mesh traffic only on this Zero Trust account.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub mesh_inbound: bool,
}

impl Account {
    pub fn new(id: Uuid, name: impl Into<String>) -> Self {
        Self {
            id,
            name: name.into(),
            managed_endpoint_ips: None,
            zero_trust_endpoint_override: None,
            zero_trust_subscription_id: None,
            private_network: Default::default(),
            mesh_inbound: false,
        }
    }

    pub fn default_account() -> Self {
        Self::new(DEFAULT_PROFILE_ID, "Default")
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::config::{AppConfig, ConfigError, DEFAULT_DNS_V4};

    #[test]
    fn invalid_names_leave_accounts_available_for_retry() {
        let mut config = AppConfig::default();
        let id = Uuid::new_v4();
        assert_eq!(
            config.insert_account(id, "  ".into(), None),
            Err(ConfigError::InvalidProfileName)
        );
        assert!(config.account(id).is_none());
        config.insert_account(id, "Work".into(), None).unwrap();
        assert_eq!(
            config.rename_account(id, "界".repeat(65)),
            Err(ConfigError::InvalidProfileName)
        );
        assert_eq!(config.account(id).unwrap().name, "Work");
        config.rename_account(id, "界".repeat(64)).unwrap();
        config.validate().unwrap();
    }

    #[test]
    fn rejected_managed_endpoint_preserves_override_and_subscription() {
        let mut config = AppConfig::default();
        let id = DEFAULT_PROFILE_ID;
        let registered = ManagedEndpointIps::from_endpoint(&config.network.endpoint);
        config
            .set_managed_endpoint_ips(id, registered.clone())
            .unwrap();
        let account = config.account_mut(id).unwrap();
        account.zero_trust_endpoint_override = Some(ManagedEndpointIps {
            ipv4: Ipv4Addr::new(192, 0, 2, 1),
            ipv6: registered.ipv6,
        });
        account.zero_trust_subscription_id = Some(Uuid::new_v4());
        config.validate().unwrap();
        let before = config.clone();
        let conflicting = ManagedEndpointIps {
            ipv4: DEFAULT_DNS_V4,
            ipv6: registered.ipv6,
        };
        assert_eq!(
            config.set_managed_endpoint_ips(id, conflicting),
            Err(ConfigError::VpnDnsServerBypassed(DEFAULT_DNS_V4.into()))
        );
        assert_eq!(config, before);
        config.set_managed_endpoint_ips(id, registered).unwrap();
        let account = config.account(id).unwrap();
        assert!(account.zero_trust_endpoint_override.is_none());
        assert!(account.zero_trust_subscription_id.is_none());
    }
}
