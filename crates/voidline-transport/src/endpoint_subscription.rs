//! Runtime endpoint subscription dialing and generation-scoped hostname resolution.
//!
//! Numeric subscription entries are dialed strictly single-stack using only
//! their explicit `IP:Port`, never falling back to dormant manual addresses.
//! Domain subscription entries resolve fresh public unicast candidates on the
//! physical network per connection/reconnect and authorize them on the exact
//! physical network generation.

use std::collections::HashSet;
use std::future::Future;
use std::net::{IpAddr, SocketAddr};
use std::sync::Arc;
use std::time::Duration;

use tokio::time::timeout;
use tokio_util::sync::CancellationToken;
use voidline_core::endpoint_subscriptions::{
    canonical_public_domain, is_usable_public_endpoint_ip,
};
use voidline_core::{IpPolicy, Profile};

use crate::endpoint_preset::{finish_resolution, protection_error};
use crate::endpoint_race::{CandidateFailures, CandidateGrant, RaceConnection, finish_generation};
use crate::h2::TransportError;
use crate::recovery_policy::RecoveryDecision;
use crate::socket::SocketProtector;

pub(crate) const RESOLUTION_TIMEOUT: Duration = Duration::from_secs(4);
pub(crate) const MAX_CANDIDATES_PER_FAMILY: usize = 16;
pub(crate) const BATCH_SIZE: usize = 8;

/// A numeric subscription has exactly one usable family, independently of
/// the saved policy for manual pairs and domain lookups.
pub(crate) fn dial_policy(profile: &Profile) -> IpPolicy {
    if profile.endpoint.subscription_id.is_some()
        && let Some(endpoint) = &profile.subscription_endpoint
        && let Some(peer) = endpoint.socket_addr(profile.endpoint.port)
    {
        return if peer.is_ipv4() {
            IpPolicy::Ipv4Only
        } else {
            IpPolicy::Ipv6Only
        };
    }
    profile.ip_policy
}

pub(crate) fn requested_family(profile: &Profile) -> voidline_core::AddressFamily {
    match dial_policy(profile) {
        IpPolicy::Ipv4Only | IpPolicy::PreferIpv4 => voidline_core::AddressFamily::Ipv4,
        _ => voidline_core::AddressFamily::Ipv6,
    }
}

/// Filters candidate sockets to public unicast addresses matching `port`, caps
/// per family at `MAX_CANDIDATES_PER_FAMILY`, and orders them by `ip_policy`.
pub(crate) fn canonical_subscription_candidates(
    addresses: Vec<SocketAddr>,
    port: u16,
    ip_policy: IpPolicy,
) -> Vec<SocketAddr> {
    ordered_candidates(addresses, port, ip_policy, MAX_CANDIDATES_PER_FAMILY)
}

/// A platform resolver does not know which tunnel and proxy DNS addresses
/// the profile will exclude. Reserve space for both lists until admission.
pub(crate) fn resolver_candidates(
    addresses: Vec<SocketAddr>,
    port: u16,
    ip_policy: IpPolicy,
) -> Vec<SocketAddr> {
    let limit = MAX_CANDIDATES_PER_FAMILY + 2 * voidline_core::config::MAX_DNS_SERVERS;
    ordered_candidates(addresses, port, ip_policy, limit)
}

fn ordered_candidates(
    addresses: Vec<SocketAddr>,
    port: u16,
    ip_policy: IpPolicy,
    limit: usize,
) -> Vec<SocketAddr> {
    if port == 0 {
        return Vec::new();
    }
    let mut v4 = Vec::new();
    let mut v6 = Vec::new();
    let mut seen = HashSet::new();
    for addr in addresses {
        if addr.port() != port || !is_usable_public_endpoint_ip(addr.ip()) {
            continue;
        }
        if !seen.insert(addr) {
            continue;
        }
        match addr {
            SocketAddr::V4(_) if v4.len() < limit => v4.push(addr),
            SocketAddr::V6(_) if v6.len() < limit => v6.push(addr),
            _ => {}
        }
    }
    // A batch has eight slots and Tor has only three stream attempts. Do
    // not spend either budget exclusively on the first family of a long
    // answer. Preserve the resolver's ordering within each family.
    let (preferred, alternate) = match ip_policy {
        IpPolicy::Ipv4Only => return v4,
        IpPolicy::Ipv6Only => return v6,
        IpPolicy::PreferIpv4 => (v4, v6),
        IpPolicy::Auto | IpPolicy::PreferIpv6 => (v6, v4),
    };
    let mut ordered = Vec::with_capacity(preferred.len() + alternate.len());
    for index in 0..preferred.len().max(alternate.len()) {
        ordered.extend(preferred.get(index).copied());
        ordered.extend(alternate.get(index).copied());
    }
    ordered
}

pub async fn resolve_physical_endpoint_hostname<S: SocketProtector + ?Sized>(
    protector: &S,
    host: &str,
    port: u16,
    ip_policy: IpPolicy,
    expected_generation: u64,
) -> Result<Vec<SocketAddr>, String> {
    crate::split_dns::resolve_endpoint_hostname_ips(
        protector,
        host,
        port,
        ip_policy,
        expected_generation,
    )
    .await
}

pub async fn resolve_system_endpoint_hostname(
    host: &str,
    port: u16,
    ip_policy: IpPolicy,
) -> Result<Vec<SocketAddr>, String> {
    let host = host.to_owned();
    tokio::task::spawn_blocking(move || system_addresses(&host, port, ip_policy))
        .await
        .map_err(|_| "endpoint subscription resolver failed".to_owned())?
}

/// Apply the same exclusions before bounding both connection and probe
/// batches. A single tunnel DNS address would invalidate an entire Agent lease.
pub fn subscription_endpoint_candidates(
    profile: &Profile,
    mut resolved: Vec<SocketAddr>,
    port: u16,
    protector: &dyn SocketProtector,
) -> Vec<SocketAddr> {
    resolved.retain(|addr| !crate::endpoint_race::excludes_dns_server(profile, *addr));
    let mut candidates = canonical_subscription_candidates(resolved, port, profile.ip_policy);
    candidates.retain(|addr| protector.endpoint_family_available(*addr) != Some(false));
    candidates
}

pub(crate) async fn resolve_domain(
    profile: &Profile,
    host: &str,
    port: u16,
    protector: &Arc<dyn SocketProtector>,
    expected: Option<u64>,
    grant: &mut CandidateGrant,
) -> Result<Vec<SocketAddr>, TransportError> {
    let canonical = canonical_public_domain(host).ok_or(TransportError::InvalidIdentity)?;
    if port == 0 {
        return Err(TransportError::InvalidIdentity);
    }
    let generation = expected.unwrap_or_default();
    protector
        .authorize_endpoint_hostname_candidates(&canonical, &[], generation)
        .await
        .map_err(protection_error)?;
    if protector.network_generation() != expected {
        return Err(TransportError::UnderlyingNetworkChanged);
    }

    let resolved = timeout(
        RESOLUTION_TIMEOUT,
        protector.resolve_endpoint_hostname(&canonical, port, profile.ip_policy, generation),
    )
    .await;
    let resolved = finish_resolution(
        resolved,
        protector.as_ref(),
        expected,
        "endpoint subscription DNS lookup timed out",
    )?;

    let candidates = subscription_endpoint_candidates(profile, resolved, port, protector.as_ref());
    if protector.network_generation() != expected {
        return Err(TransportError::UnderlyingNetworkChanged);
    }
    if candidates.is_empty() {
        return Err(TransportError::Dns(
            "endpoint subscription DNS returned no usable public endpoint".to_owned(),
        ));
    }

    *grant = CandidateGrant::Hostname(canonical, expected);
    grant.publish(protector.as_ref(), &candidates).await?;

    if protector.network_generation() != expected {
        return Err(TransportError::UnderlyingNetworkChanged);
    }
    Ok(candidates)
}

/// Connects a domain subscription endpoint by resolving fresh public unicast
/// candidates on the current physical network generation and racing them in
/// batches without ever falling back to dormant manual addresses.
pub(crate) async fn connect_domain_cancellable<T, F, Fut>(
    profile: &Profile,
    host: &str,
    port: u16,
    protector: &Arc<dyn SocketProtector>,
    cancellation: &CancellationToken,
    mut attempt: F,
) -> Result<T, TransportError>
where
    T: RaceConnection,
    F: FnMut(Vec<SocketAddr>, u64) -> Fut,
    Fut: Future<Output = Result<T, TransportError>>,
{
    let canonical = canonical_public_domain(host).ok_or(TransportError::InvalidIdentity)?;
    for _ in 0..4 {
        if cancellation.is_cancelled() {
            return Err(TransportError::TunnelClosed);
        }
        // A cancellation can race a handover. Revoke only this lookup's
        // grant, never the replacement network's candidates.
        let expected = protector.network_generation();
        let generation = expected.unwrap_or_default();
        let mut grant = CandidateGrant::None;
        let resolution = tokio::select! {
            biased;
            _ = cancellation.cancelled() => Err(TransportError::TunnelClosed),
            result = resolve_domain(profile, &canonical, port, protector, expected, &mut grant) => result,
        };
        let candidates = match resolution {
            Ok(candidates) => candidates,
            Err(error) => {
                let error = grant.finish_failure(protector.as_ref(), error).await;
                if matches!(error, TransportError::UnderlyingNetworkChanged)
                    && protector.network_generation() != expected
                {
                    continue;
                }
                return Err(error);
            }
        };
        let result = async {
            let mut failures = CandidateFailures::default();
            for chunk in candidates.chunks(BATCH_SIZE) {
                if cancellation.is_cancelled() {
                    return Err(TransportError::TunnelClosed);
                }
                if protector.network_generation() != expected {
                    return Err(TransportError::UnderlyingNetworkChanged);
                }
                let result = attempt(chunk.to_vec(), generation).await;
                match crate::endpoint_race::check_candidate(result).await {
                    Ok(connection) => return Ok(connection),
                    Err(error) if !RecoveryDecision::may_try_another_candidate(&error) => {
                        return Err(error);
                    }
                    Err(error) => failures.record(error)?,
                }
            }
            Err(failures.exhausted())
        }
        .await;
        // Finish cleanup before returning a failure to the pin refresher.
        // A late success belongs to the cancelled dial and must be joined.
        let error = match result {
            Ok(connection)
                if cancellation.is_cancelled() || protector.network_generation() != expected =>
            {
                connection.shutdown().await;
                TransportError::UnderlyingNetworkChanged
            }
            Ok(connection) => return Ok(connection),
            Err(error) => error,
        };
        let error = grant.finish_failure(protector.as_ref(), error).await;
        if cancellation.is_cancelled()
            && RecoveryDecision::for_failure(&error.failure(None, None)) != RecoveryDecision::Stop
        {
            return Err(TransportError::TunnelClosed);
        }
        let result = finish_generation(Err(error), protector.as_ref(), expected).await;
        if matches!(result, Err(TransportError::UnderlyingNetworkChanged))
            && protector.network_generation() != expected
        {
            continue;
        }
        return result;
    }
    Err(TransportError::UnderlyingNetworkChanged)
}

#[cfg(unix)]
fn system_addresses(host: &str, port: u16, ip_policy: IpPolicy) -> Result<Vec<SocketAddr>, String> {
    use std::net::{Ipv4Addr, Ipv6Addr};
    let host_cstr = std::ffi::CString::new(host).map_err(|_| "invalid endpoint hostname")?;
    let family = match ip_policy {
        IpPolicy::Ipv4Only => libc::AF_INET,
        IpPolicy::Ipv6Only => libc::AF_INET6,
        IpPolicy::Auto | IpPolicy::PreferIpv4 | IpPolicy::PreferIpv6 => libc::AF_UNSPEC,
    };
    // SAFETY: addrinfo is zero-initialized, host_cstr stays alive across getaddrinfo,
    // and result is freed via freeaddrinfo before return.
    unsafe {
        let mut hints: libc::addrinfo = std::mem::zeroed();
        hints.ai_family = family;
        hints.ai_socktype = libc::SOCK_STREAM;
        let mut result = std::ptr::null_mut();
        if libc::getaddrinfo(host_cstr.as_ptr(), std::ptr::null(), &hints, &mut result) != 0 {
            return Err("endpoint subscription DNS lookup failed".to_owned());
        }
        let mut addresses = Vec::new();
        let mut numeric_host = [0u8; 1025];
        let mut entry = result;
        while let Some(value) = entry.as_ref() {
            entry = value.ai_next;
            if value.ai_addr.is_null() {
                continue;
            }
            let status = libc::getnameinfo(
                value.ai_addr,
                value.ai_addrlen,
                numeric_host.as_mut_ptr().cast(),
                numeric_host.len() as _,
                std::ptr::null_mut(),
                0,
                libc::NI_NUMERICHOST,
            );
            if status != 0 {
                continue;
            }
            let Ok(cstr) = std::ffi::CStr::from_bytes_until_nul(&numeric_host) else {
                continue;
            };
            let Ok(raw) = cstr.to_str() else {
                continue;
            };
            let ip_part = raw.split('%').next().unwrap_or(raw);
            if let Ok(ip) = ip_part.parse::<Ipv4Addr>() {
                addresses.push(SocketAddr::new(IpAddr::V4(ip), port));
            } else if let Ok(ip) = ip_part.parse::<Ipv6Addr>() {
                addresses.push(SocketAddr::new(IpAddr::V6(ip), port));
            }
        }
        libc::freeaddrinfo(result);
        Ok(resolver_candidates(addresses, port, ip_policy))
    }
}

#[cfg(windows)]
fn system_addresses(host: &str, port: u16, ip_policy: IpPolicy) -> Result<Vec<SocketAddr>, String> {
    use std::net::{Ipv4Addr, Ipv6Addr};
    use windows_sys::Win32::Networking::WinSock::{
        ADDRINFOW, AF_INET, AF_INET6, AF_UNSPEC, FreeAddrInfoW, GetAddrInfoW, NI_NUMERICHOST,
        SOCK_STREAM, getnameinfo,
    };
    let _winsock = std::net::UdpSocket::bind("127.0.0.1:0")
        .map_err(|_| "initialize endpoint resolver".to_owned())?;
    let wide: Vec<u16> = host.encode_utf16().chain(Some(0)).collect();
    let family = match ip_policy {
        IpPolicy::Ipv4Only => AF_INET,
        IpPolicy::Ipv6Only => AF_INET6,
        IpPolicy::Auto | IpPolicy::PreferIpv4 | IpPolicy::PreferIpv6 => AF_UNSPEC,
    };
    // SAFETY: zero-initialized hints and UTF-16 host remain valid across GetAddrInfoW,
    // and result is freed once via FreeAddrInfoW.
    unsafe {
        let mut hints: ADDRINFOW = std::mem::zeroed();
        hints.ai_family = i32::from(family);
        hints.ai_socktype = SOCK_STREAM;
        let mut result = std::ptr::null_mut();
        if GetAddrInfoW(wide.as_ptr(), std::ptr::null(), &hints, &mut result) != 0 {
            return Err("endpoint subscription DNS lookup failed".to_owned());
        }
        let mut addresses = Vec::new();
        let mut numeric_host = [0u8; 1025];
        let mut entry = result;
        while let Some(value) = entry.as_ref() {
            entry = value.ai_next;
            if value.ai_addr.is_null() {
                continue;
            }
            let Ok(len) = value.ai_addrlen.try_into() else {
                continue;
            };
            let status = getnameinfo(
                value.ai_addr,
                len,
                numeric_host.as_mut_ptr(),
                numeric_host.len() as u32,
                std::ptr::null_mut(),
                0,
                NI_NUMERICHOST as i32,
            );
            if status != 0 {
                continue;
            }
            let Ok(cstr) = std::ffi::CStr::from_bytes_until_nul(&numeric_host) else {
                continue;
            };
            let Ok(raw) = cstr.to_str() else {
                continue;
            };
            let ip_part = raw.split('%').next().unwrap_or(raw);
            if let Ok(ip) = ip_part.parse::<Ipv4Addr>() {
                addresses.push(SocketAddr::new(IpAddr::V4(ip), port));
            } else if let Ok(ip) = ip_part.parse::<Ipv6Addr>() {
                addresses.push(SocketAddr::new(IpAddr::V6(ip), port));
            }
        }
        FreeAddrInfoW(result);
        Ok(resolver_candidates(addresses, port, ip_policy))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Mutex;
    use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
    use voidline_core::endpoint_subscriptions::{SubscriptionEndpoint, SubscriptionEndpointHost};

    #[test]
    fn canonical_candidates_filter_private_and_order_by_ip_policy() {
        let input = vec![
            "127.0.0.1:443".parse().unwrap(),
            "10.0.0.1:443".parse().unwrap(),
            "100.64.0.1:443".parse().unwrap(),
            "[::1]:443".parse().unwrap(),
            "[fe80::1]:443".parse().unwrap(),
            "[fc00::1]:443".parse().unwrap(),
            "162.159.193.10:8443".parse().unwrap(), // wrong port
            "162.159.193.10:443".parse().unwrap(),
            "[2606:4700:103::2]:443".parse().unwrap(),
            "162.159.193.10:443".parse().unwrap(), // duplicate
        ];
        assert_eq!(
            canonical_subscription_candidates(input.clone(), 443, IpPolicy::Ipv4Only),
            vec!["162.159.193.10:443".parse::<SocketAddr>().unwrap()]
        );
        assert_eq!(
            canonical_subscription_candidates(input.clone(), 443, IpPolicy::Ipv6Only),
            vec!["[2606:4700:103::2]:443".parse::<SocketAddr>().unwrap()]
        );
        assert_eq!(
            canonical_subscription_candidates(input.clone(), 443, IpPolicy::PreferIpv4),
            vec![
                "162.159.193.10:443".parse().unwrap(),
                "[2606:4700:103::2]:443".parse().unwrap(),
            ]
        );
        assert_eq!(
            canonical_subscription_candidates(input, 443, IpPolicy::PreferIpv6),
            vec![
                "[2606:4700:103::2]:443".parse().unwrap(),
                "162.159.193.10:443".parse().unwrap(),
            ]
        );
    }

    #[test]
    fn long_answers_share_the_first_batch_and_tor_attempts_between_families() {
        let v4 = (1..=20)
            .map(|i| {
                format!("162.159.193.{i}:443")
                    .parse::<SocketAddr>()
                    .unwrap()
            })
            .collect::<Vec<_>>();
        let v6 = (1..=3)
            .map(|i| {
                format!("[2606:4700:103::{i}]:443")
                    .parse::<SocketAddr>()
                    .unwrap()
            })
            .collect::<Vec<_>>();
        let candidates = |policy| {
            let input = v4.iter().chain(&v6).copied().collect();
            canonical_subscription_candidates(input, 443, policy)
        };
        assert_eq!(candidates(IpPolicy::Ipv4Only), v4[..16]);
        assert_eq!(candidates(IpPolicy::Ipv6Only), v6);
        for policy in [IpPolicy::Auto, IpPolicy::PreferIpv6, IpPolicy::PreferIpv4] {
            let ordered = candidates(policy);
            let (first, other) = if policy == IpPolicy::PreferIpv4 {
                (&v4, &v6)
            } else {
                (&v6, &v4)
            };
            assert_eq!(&ordered[..3], &[first[0], other[0], first[1]]);
            assert_eq!(&ordered[3..6], &[other[1], first[2], other[2]]);
            assert_eq!(&ordered[6..], &v4[3..16]);
        }
    }

    #[test]
    fn numeric_subscription_targets_remain_strictly_single_stack() {
        let mut profile = Profile::default();
        profile.endpoint.selection = voidline_core::EndpointSelection::Custom;
        profile.endpoint.subscription_id = Some(uuid::Uuid::new_v4());
        profile.endpoint.port = 8443;
        profile.subscription_endpoint = Some(SubscriptionEndpoint {
            id: "v4:162.159.193.10:2408".into(),
            host: SubscriptionEndpointHost::Ipv4("162.159.193.10".parse().unwrap()),
            port: Some(2408),
            note: String::new(),
            pinned: false,
        });
        profile.ip_policy = IpPolicy::Ipv6Only;
        assert_eq!(dial_policy(&profile), IpPolicy::Ipv4Only);
        assert_eq!(
            requested_family(&profile),
            voidline_core::AddressFamily::Ipv4
        );
        assert_eq!(
            crate::h3_probe_endpoints(&profile),
            vec!["162.159.193.10:2408".parse::<SocketAddr>().unwrap()]
        );

        profile.subscription_endpoint = Some(SubscriptionEndpoint {
            id: "v6:2606:4700:103::9:default".into(),
            host: SubscriptionEndpointHost::Ipv6("2606:4700:103::9".parse().unwrap()),
            port: None,
            note: String::new(),
            pinned: false,
        });
        profile.ip_policy = IpPolicy::Ipv4Only;
        assert_eq!(dial_policy(&profile), IpPolicy::Ipv6Only);
        assert_eq!(
            requested_family(&profile),
            voidline_core::AddressFamily::Ipv6
        );
        assert_eq!(
            crate::h3_probe_endpoints(&profile),
            vec!["[2606:4700:103::9]:8443".parse::<SocketAddr>().unwrap()]
        );
        profile.subscription_endpoint =
            voidline_core::endpoint_subscriptions::parse_subscription_body(b"edge.example.com")
                .unwrap()
                .endpoints
                .pop();
        assert_eq!(dial_policy(&profile), profile.ip_policy);
    }

    #[derive(Default)]
    struct MockHostProtector {
        generation: AtomicU64,
        change_during_lookup: AtomicBool,
        pending_publish: bool,
        lookup_failure: Mutex<Option<&'static str>>,
        authorizations: Mutex<Vec<(String, Vec<SocketAddr>, u64)>>,
        addresses: Vec<SocketAddr>,
    }

    #[async_trait::async_trait]
    impl SocketProtector for MockHostProtector {
        fn protect(&self, _: crate::SocketHandle) -> Result<(), String> {
            Ok(())
        }
        fn network_generation(&self) -> Option<u64> {
            Some(self.generation.load(Ordering::SeqCst))
        }
        async fn resolve_endpoint_hostname(
            &self,
            _: &str,
            _: u16,
            _: IpPolicy,
            expected: u64,
        ) -> Result<Vec<SocketAddr>, String> {
            assert_eq!(self.network_generation(), Some(expected));
            if self.change_during_lookup.swap(false, Ordering::SeqCst) {
                self.generation.fetch_add(1, Ordering::SeqCst);
            }
            if let Some(reason) = self.lookup_failure.lock().unwrap().take() {
                return Err(reason.into());
            }
            Ok(self.addresses.clone())
        }
        async fn authorize_endpoint_hostname_candidates(
            &self,
            host: &str,
            candidates: &[SocketAddr],
            expected: u64,
        ) -> Result<(), String> {
            self.authorizations.lock().unwrap().push((
                host.to_owned(),
                candidates.to_vec(),
                expected,
            ));
            if self.pending_publish && !candidates.is_empty() {
                std::future::pending::<()>().await;
            }
            Ok(())
        }
    }

    #[tokio::test]
    async fn generation_fenced_resolution_rejects_other_and_changed_generations() {
        let inner = Arc::new(MockHostProtector {
            generation: AtomicU64::new(4),
            addresses: vec!["162.159.193.10:2408".parse().unwrap()],
            ..Default::default()
        });
        let fenced = crate::endpoint_preset::for_generation(inner.clone(), 4);
        // A caller cannot resolve for any generation but the fenced one.
        assert_eq!(
            fenced
                .resolve_endpoint_hostname("edge.example.com", 2408, IpPolicy::Ipv4Only, 5)
                .await,
            Err(crate::socket::STALE_GENERATION_REASON.to_owned())
        );
        assert!(
            fenced
                .resolve_endpoint_hostname("edge.example.com", 2408, IpPolicy::Ipv4Only, 4)
                .await
                .is_ok()
        );
        // Answers from a network that changed during the lookup are dropped.
        inner.change_during_lookup.store(true, Ordering::SeqCst);
        assert_eq!(
            fenced
                .resolve_endpoint_hostname("edge.example.com", 2408, IpPolicy::Ipv4Only, 4)
                .await,
            Err(crate::socket::STALE_GENERATION_REASON.to_owned())
        );
    }

    #[tokio::test]
    async fn excluded_dns_servers_do_not_consume_authorized_candidate_slots() {
        let addresses = (1..=40)
            .map(|i| {
                format!("162.159.193.{i}:443")
                    .parse::<SocketAddr>()
                    .unwrap()
            })
            .collect::<Vec<_>>();
        let mut profile = Profile {
            ip_policy: IpPolicy::Ipv4Only,
            dns_servers: addresses[..8].iter().map(SocketAddr::ip).collect(),
            ..Profile::default()
        };
        profile.proxy.dns_mode = voidline_core::ProxyDnsMode::LocalConfigured;
        profile.proxy.dns_servers = addresses[8..16].iter().map(SocketAddr::ip).collect();
        let platform = Arc::new(MockHostProtector {
            addresses: resolver_candidates(addresses.clone(), 443, profile.ip_policy),
            ..host_fixture()
        });
        let protector: Arc<dyn SocketProtector> = platform.clone();
        let mut grant = CandidateGrant::None;
        let resolved = resolve_domain(
            &profile,
            "edge.example.com",
            443,
            &protector,
            Some(1),
            &mut grant,
        )
        .await
        .unwrap();
        assert_eq!(resolved, addresses[16..32]);
        let grants = platform.authorizations.lock().unwrap();
        assert_eq!(grants[1].1, resolved);
    }

    #[tokio::test]
    async fn resolved_candidates_never_include_a_tunnel_dns_server() {
        let protector: Arc<dyn SocketProtector> = Arc::new(MockHostProtector {
            generation: AtomicU64::new(1),
            addresses: vec![
                "162.159.36.1:2408".parse().unwrap(),
                "162.159.193.10:2408".parse().unwrap(),
            ],
            ..Default::default()
        });
        let profile = Profile {
            ip_policy: IpPolicy::Ipv4Only,
            dns_servers: vec!["162.159.36.1".parse().unwrap()],
            ..Profile::default()
        };
        let mut grant = CandidateGrant::None;
        let resolved = resolve_domain(
            &profile,
            "edge.example.com",
            2408,
            &protector,
            Some(1),
            &mut grant,
        )
        .await
        .unwrap();
        assert_eq!(
            resolved,
            vec!["162.159.193.10:2408".parse::<SocketAddr>().unwrap()]
        );
    }

    #[derive(Default)]
    struct DummyConn(Arc<AtomicUsize>);
    #[async_trait::async_trait]
    impl RaceConnection for DummyConn {
        async fn shutdown(self) {
            self.0.fetch_add(1, Ordering::SeqCst);
        }
        fn is_alive(&self) -> bool {
            true
        }
    }

    fn host_fixture() -> MockHostProtector {
        MockHostProtector {
            generation: AtomicU64::new(1),
            addresses: vec!["162.159.193.10:2408".parse().unwrap()],
            ..Default::default()
        }
    }

    #[tokio::test]
    async fn closed_subscription_drivers_retry_the_next_batch_or_revoke_on_denial() {
        struct Connection(Option<TransportError>);
        #[async_trait::async_trait]
        impl RaceConnection for Connection {
            fn is_alive(&self) -> bool {
                self.0.is_none()
            }
            async fn shutdown(self) {}
            async fn closed_error(self) -> TransportError {
                self.0.unwrap()
            }
        }

        for denied in [false, true] {
            let platform = Arc::new(MockHostProtector {
                addresses: (1..=BATCH_SIZE + 1)
                    .map(|n| ([162, 159, 193, n as u8], 2408).into())
                    .collect(),
                ..host_fixture()
            });
            let protector: Arc<dyn SocketProtector> = platform.clone();
            let mut batches = Vec::new();
            let mut failure = Some(if denied {
                TransportError::Http3ConnectRejected(403)
            } else {
                TransportError::TunnelClosed
            });
            let result = connect_domain_cancellable(
                &Profile::default(),
                "edge.example.com",
                2408,
                &protector,
                &CancellationToken::new(),
                |batch, _| {
                    batches.push(batch.len());
                    std::future::ready(Ok(Connection(failure.take())))
                },
            )
            .await;
            if denied {
                assert!(matches!(
                    result,
                    Err(TransportError::Http3ConnectRejected(403))
                ));
                assert_eq!(batches, [BATCH_SIZE]);
            } else {
                assert!(result.unwrap().is_alive());
                assert_eq!(batches, [BATCH_SIZE, 1]);
            }
            let grants = platform.authorizations.lock().unwrap();
            assert_eq!(grants.last().unwrap().1.is_empty(), denied);
        }
    }

    #[tokio::test]
    async fn agent_retirement_never_repeats_resolution_or_dials_on_the_same_generation() {
        for stale_lookup in [true, false] {
            let platform = Arc::new(MockHostProtector {
                lookup_failure: Mutex::new(
                    stale_lookup.then_some(crate::socket::STALE_GENERATION_REASON),
                ),
                ..host_fixture()
            });
            let protector: Arc<dyn SocketProtector> = platform.clone();
            let mut calls = 0;
            let result = connect_domain_cancellable::<DummyConn, _, _>(
                &Profile::default(),
                "edge.example.com",
                2408,
                &protector,
                &CancellationToken::new(),
                |_, _| {
                    calls += 1;
                    std::future::ready(Err(TransportError::UnderlyingNetworkChanged))
                },
            )
            .await;
            assert!(matches!(
                result,
                Err(TransportError::UnderlyingNetworkChanged)
            ));
            assert_eq!(calls, usize::from(!stale_lookup));
            let grants = platform.authorizations.lock().unwrap();
            assert_eq!(grants.len(), if stale_lookup { 1 } else { 3 });
            assert!(grants.last().unwrap().1.is_empty());
        }
    }

    #[tokio::test]
    async fn handover_retries_stale_pins_and_timeouts_but_preserves_denials() {
        for (error, retry) in [
            (TransportError::EndpointPinMismatch, true),
            (TransportError::ConnectTimeout, true),
            (TransportError::Http3ConnectRejected(403), false),
            (TransportError::SocketProtection("denied".into()), false),
        ] {
            let platform = Arc::new(host_fixture());
            let protector: Arc<dyn SocketProtector> = platform.clone();
            let mut generations = Vec::new();
            let mut error = Some(error);
            let result = connect_domain_cancellable(
                &Profile::default(),
                "edge.example.com",
                2408,
                &protector,
                &CancellationToken::new(),
                |_, generation| {
                    generations.push(generation);
                    platform.generation.store(2, Ordering::SeqCst);
                    std::future::ready(match error.take() {
                        Some(error) => Err(error),
                        None => Ok(DummyConn::default()),
                    })
                },
            )
            .await;
            if retry {
                assert!(result.is_ok());
                assert_eq!(generations, [1, 2]);
            } else {
                assert!(matches!(
                    result,
                    Err(TransportError::Http3ConnectRejected(403)
                        | TransportError::SocketProtection(_))
                ));
                assert_eq!(generations, [1]);
            }
        }
    }

    #[tokio::test]
    async fn cancellation_during_publication_only_revokes_the_original_generation() {
        let platform = Arc::new(MockHostProtector {
            pending_publish: true,
            ..host_fixture()
        });
        let protector: Arc<dyn SocketProtector> = platform.clone();
        let profile = Profile::default();
        let cancel = CancellationToken::new();
        let dial = connect_domain_cancellable(
            &profile,
            "edge.example.com",
            2408,
            &protector,
            &cancel,
            |_, _| async { Ok(DummyConn::default()) },
        );
        tokio::pin!(dial);
        assert!(futures::poll!(&mut dial).is_pending());
        platform.generation.store(2, Ordering::SeqCst);
        cancel.cancel();
        assert!(matches!(dial.await, Err(TransportError::TunnelClosed)));
        let grants = platform.authorizations.lock().unwrap();
        assert_eq!(grants.len(), 3);
        assert!(grants.iter().all(|(_, _, generation)| *generation == 1));
        assert!(grants[2].1.is_empty());
    }

    #[tokio::test]
    async fn cancelled_domain_dial_closes_late_success_and_revokes_the_batch() {
        let platform = Arc::new(host_fixture());
        let protector: Arc<dyn SocketProtector> = platform.clone();
        let closed = Arc::new(AtomicUsize::new(0));
        let cancel = CancellationToken::new();
        let result = connect_domain_cancellable(
            &Profile::default(),
            "edge.example.com",
            2408,
            &protector,
            &cancel,
            |_, _| {
                cancel.cancel();
                std::future::ready(Ok(DummyConn(closed.clone())))
            },
        )
        .await;
        assert!(matches!(result, Err(TransportError::TunnelClosed)));
        assert_eq!(closed.load(Ordering::SeqCst), 1);
        let grants = platform.authorizations.lock().unwrap();
        assert_eq!(grants.len(), 3);
        assert!(grants[2].1.is_empty());
    }

    #[tokio::test]
    async fn domain_connect_authorizes_clears_and_retries_stale_generation() {
        let protector_impl = Arc::new(MockHostProtector {
            change_during_lookup: AtomicBool::new(true),
            lookup_failure: Mutex::new(Some("old network unreachable")),
            ..host_fixture()
        });
        let protector: Arc<dyn SocketProtector> = protector_impl.clone();
        let profile = Profile {
            ip_policy: IpPolicy::Ipv4Only,
            ..Profile::default()
        };
        let calls = AtomicUsize::new(0);
        let cancel = CancellationToken::new();
        let result = connect_domain_cancellable(
            &profile,
            "edge.example.com",
            2408,
            &protector,
            &cancel,
            |batch, generation| {
                calls.fetch_add(1, Ordering::SeqCst);
                assert_eq!(
                    batch,
                    vec!["162.159.193.10:2408".parse::<SocketAddr>().unwrap()]
                );
                assert_eq!(generation, 2);
                async { Ok(DummyConn::default()) }
            },
        )
        .await;
        // First round observed generation flip and cleared before retry.
        assert!(result.is_ok());
        assert_eq!(calls.load(Ordering::SeqCst), 1);
        let auths = protector_impl.authorizations.lock().unwrap();
        assert_eq!(auths[0].1.len(), 0);
        assert_eq!(auths[0].2, 1);
        assert_eq!(auths.last().unwrap().2, 2);
        assert_eq!(auths.last().unwrap().1.len(), 1);
    }
}
