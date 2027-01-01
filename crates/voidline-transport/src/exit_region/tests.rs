//! Private, deterministic peers. No user account, system TUN or external traffic.
mod loopback;
#[cfg(feature = "wireguard")]
mod wireguard;
use super::*;
use std::net::{Ipv4Addr, SocketAddr};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, UdpSocket};
use voidline_core::chain_exit::{
    ChainSource, ImportSecrets, ProxyExitConfiguration, ValidatedProfile,
};

pub(super) fn fixture_identity(
    local: &voidline_core::MasqueKeyPair,
    peer: &voidline_core::MasqueKeyPair,
) -> MasqueTlsIdentity {
    MasqueTlsIdentity::new(
        local.private_sec1_der().unwrap(),
        &peer.public_spki_der().unwrap(),
        "192.0.2.2".parse().unwrap(),
        "2001:db8::2".parse().unwrap(),
    )
    .unwrap()
}

fn helper(port: u16) -> PreparedProfile {
    helper_at("localhost", port)
}

pub(super) fn helper_at(host: &str, port: u16) -> PreparedProfile {
    let mut secrets = ImportSecrets::new(String::new());
    secrets.proxy = Some(ProxyExitConfiguration {
        host: host.into(),
        port,
        auth_mode: Default::default(),
        dns_servers: Vec::new(),
        dns_transport: Default::default(),
    });
    let parsed = ValidatedProfile::parse(ChainSource::Socks5Proxy, &secrets).unwrap();
    let summary = parsed
        .summary("fixture", uuid::Uuid::new_v4(), uuid::Uuid::new_v4())
        .unwrap();
    PreparedProfile::imported(summary, parsed, secrets)
}

fn manual_profile(prepared: &PreparedProfile, port: u16) -> (Profile, MasqueTlsIdentity) {
    let summary = prepared.summary.as_ref().unwrap();
    let mut profile = Profile {
        exit_region: Some(Box::new(ExitRegionSettings {
            country: String::new(),
            enabled: true,
            direct: true,
            node: None,
            custom: Some(summary.selection()),
            helper_source: None,
        })),
        ip_policy: voidline_core::IpPolicy::Ipv4Only,
        ..Default::default()
    };
    profile.endpoint.selection = voidline_core::EndpointSelection::Custom;
    profile.endpoint.ipv4 = Ipv4Addr::LOCALHOST;
    profile.endpoint.port = port;
    profile.apply_region_transport();
    let identity = fixture_identity(
        &voidline_core::MasqueKeyPair::generate(),
        &voidline_core::MasqueKeyPair::generate(),
    );
    (profile, identity)
}

#[tokio::test]
async fn manual_admission_rechecks_the_driver_after_helper_cleanup() {
    use crate::h3::regression_tests::{ClosedTestChannel, tunnel_with_closed_channel};
    use tokio::sync::oneshot;

    for rejected in [false, true] {
        let (finish, finished) = oneshot::channel();
        let (closed, closing) = oneshot::channel();
        let target = tunnel_with_closed_channel(ClosedTestChannel::All, finished, closed);
        closing.await.unwrap();
        let admitted = Admitted {
            connection: (MasqueTunnel::Http3(Box::new(target)), AddressFamily::Ipv4),
            source: "tor",
            helper: None,
        };
        assert!(admitted.is_alive());
        let result = if rejected {
            Err(TransportError::Http3ConnectRejected(403))
        } else {
            Ok(())
        };
        finish.send(result).unwrap();
        tokio::time::timeout(Duration::from_secs(1), async {
            while admitted.is_alive() {
                tokio::task::yield_now().await;
            }
        })
        .await
        .unwrap();
        let result = finish_manual_attempt(Ok(admitted), false).await;
        assert!(matches!(
            (rejected, result),
            (true, Err(TransportError::Http3ConnectRejected(403)))
                | (false, Err(TransportError::TunnelClosed))
        ));
    }
}

#[tokio::test]
async fn cancelling_a_socks_handshake_closes_it_without_another_attempt() {
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).await.unwrap();
    let prepared = helper(listener.local_addr().unwrap().port());
    let (profile, mut identity) = manual_profile(&prepared, 443);
    let summary = prepared.summary.as_ref().unwrap().server_summary();
    let mut via_a = profile.clone();
    via_a.exit_region.as_mut().unwrap().direct = false;
    assert_eq!(
        identity.bind_exit_region(
            &via_a,
            Path::new("unused"),
            Some((summary.clone(), prepared.clone()))
        ),
        Err(RegionError::MissingHelper)
    );
    identity
        .bind_exit_region(&profile, Path::new("unused"), Some((summary, prepared)))
        .unwrap();
    let cancel = CancellationToken::new();
    let telemetry = ConnectionTelemetry::default().with_startup_cancellation(cancel.clone());
    let blocked = async {
        let (mut socket, _) = listener.accept().await.unwrap();
        let mut hello = [0; 3];
        socket.read_exact(&mut hello).await.unwrap();
        cancel.cancel();
        assert_eq!(socket.read(&mut hello).await.unwrap(), 0);
    };
    let dial = connect(
        &profile,
        &identity,
        crate::socket::noop_socket_protector(),
        &telemetry,
    );
    let result = tokio::time::timeout(Duration::from_secs(3), async {
        tokio::join!(blocked, dial).1
    })
    .await
    .unwrap();
    assert!(matches!(result, Err(TransportError::TunnelClosed)));
}

#[tokio::test]
async fn a_denied_physical_grant_is_terminal_and_never_exposes_the_error_text() {
    use crate::socket::{DirectEgressLease, DirectProtocol, SocketHandle};
    use std::sync::atomic::{AtomicUsize, Ordering};
    #[derive(Default)]
    struct Deny(AtomicUsize);
    #[async_trait::async_trait]
    impl SocketProtector for Deny {
        fn protect(&self, _: SocketHandle) -> Result<(), String> {
            Ok(())
        }
        async fn protect_region_generation(
            &self,
            _: SocketHandle,
            remote: SocketAddr,
            protocol: DirectProtocol,
            _: u64,
            dns: bool,
        ) -> Result<DirectEgressLease, String> {
            assert_eq!(remote, "10.8.0.2:1080".parse().unwrap());
            assert_eq!(protocol, DirectProtocol::Tcp);
            assert!(!dns);
            self.0.fetch_add(1, Ordering::Relaxed);
            Err("private helper 10.8.0.2 denied".into())
        }
    }
    let prepared = helper_at("10.8.0.2", 1080);
    let summary = prepared.summary.as_ref().unwrap().server_summary();
    let (profile, mut identity) = manual_profile(&prepared, 443);
    let protector = Arc::new(Deny::default());
    let cancel = CancellationToken::new();
    let network = direct::network(&profile, &prepared, protector.clone(), cancel.clone()).unwrap();
    let endpoint = &prepared.summary.as_ref().unwrap().endpoint;
    let remote = network
        .resolve_endpoint(endpoint, None, &cancel)
        .await
        .unwrap();
    let expired = Instant::now() - Duration::from_secs(1);
    assert!(matches!(
        network.connect_carrier(remote, &cancel, expired).await,
        Err(crate::tcp::DialError::Timeout)
    ));
    assert_eq!(protector.0.load(Ordering::Relaxed), 0);
    assert!(!cancel.is_cancelled());

    identity
        .bind_exit_region(&profile, Path::new("unused"), Some((summary, prepared)))
        .unwrap();
    let result = connect(
        &profile,
        &identity,
        protector.clone(),
        &ConnectionTelemetry::default(),
    )
    .await;
    let Err(TransportError::SocketProtection(reason)) = result else {
        panic!("permission denial lost")
    };
    assert!(!reason.contains("10.8.0.2"));
    assert_eq!(protector.0.load(Ordering::Relaxed), 1);
}

#[tokio::test]
async fn manual_helper_refusal_cannot_fall_back_to_local_warp() {
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).await.unwrap();
    let prepared = helper(listener.local_addr().unwrap().port());
    let server = UdpSocket::bind((Ipv4Addr::LOCALHOST, 0)).await.unwrap();
    let summary = prepared.summary.as_ref().unwrap();
    let (profile, mut identity) = manual_profile(&prepared, server.local_addr().unwrap().port());
    let telemetry = ConnectionTelemetry::default();
    let missing = identity.clone();
    let dial = |id| {
        connect(
            &profile,
            id,
            crate::socket::noop_socket_protector(),
            &telemetry,
        )
    };
    assert!(matches!(
        dial(&missing).await,
        Err(TransportError::ExitRegion(RegionError::MissingHelper))
    ));
    identity
        .bind_exit_region(
            &profile,
            Path::new("unused"),
            Some((summary.server_summary(), prepared)),
        )
        .unwrap();
    let refused = async {
        for _ in 0..2 {
            let (mut control, _) = listener.accept().await.unwrap();
            let mut hello = [0u8; 3];
            control.read_exact(&mut hello).await.unwrap();
            assert_eq!(hello, [5, 1, 0]);
            control.write_all(&[5, 255]).await.unwrap();
        }
    };
    let result = tokio::time::timeout(Duration::from_secs(3), async {
        tokio::join!(refused, dial(&identity)).1
    })
    .await
    .unwrap();
    let Err(TransportError::ExitRegion(reason)) = result else {
        panic!("unexpected fallback");
    };
    let failure = TransportError::ExitRegion(reason).failure(None, None);
    assert!(!failure.retryable && !failure.fallback_allowed);
    assert_eq!(
        failure.sanitized_detail.as_deref(),
        Some("exit_region_helper_unavailable")
    );
    assert_eq!(
        server.try_recv(&mut [0; 1]).unwrap_err().kind(),
        std::io::ErrorKind::WouldBlock
    );
}

#[tokio::test]
async fn manual_helper_denies_self_reference_and_private_route_conflicts() {
    let mut p = helper(1080);
    let mut profile = Profile {
        exit_region: Some(Box::new(ExitRegionSettings {
            country: String::new(),
            enabled: true,
            direct: true,
            node: None,
            custom: Some(p.summary.as_ref().unwrap().selection()),
            helper_source: None,
        })),
        ..Profile::default()
    };
    profile.frontends.socks5 = true;
    profile.proxy.socks5_listeners = vec!["127.0.0.1:1080".parse().unwrap()];
    let cancel = CancellationToken::new();
    let network = direct::network(
        &profile,
        &p,
        crate::socket::noop_socket_protector(),
        cancel.clone(),
    )
    .unwrap();
    let endpoint = &p.summary.as_ref().unwrap().endpoint;
    assert!(
        network
            .resolve_endpoint(endpoint, None, &cancel)
            .await
            .is_err()
    );
    let Some(ValidatedProfile::Proxy(proxy)) = p.custom.as_deref_mut() else {
        unreachable!()
    };
    proxy.endpoint.host = "10.0.1.2".into();
    let endpoint = proxy.endpoint.clone();
    profile.private_network = "10.0.0.0/8".to_string().try_into().unwrap();
    let network = direct::network(
        &profile,
        &p,
        crate::socket::noop_socket_protector(),
        cancel.clone(),
    )
    .unwrap();
    assert!(
        network
            .resolve_endpoint(&endpoint, None, &cancel)
            .await
            .is_err()
    );
    profile.private_network = Default::default();
    let network = direct::network(
        &profile,
        &p,
        crate::socket::noop_socket_protector(),
        cancel.clone(),
    )
    .unwrap();
    assert_eq!(
        network
            .resolve_endpoint(&endpoint, None, &cancel)
            .await
            .unwrap(),
        "10.0.1.2:1080".parse().unwrap()
    );
}

#[tokio::test(start_paused = true)]
async fn one_deadline_covers_the_fifth_attempt_and_only_a_new_round_resets_it() {
    let mut automatic = Round::new(true, 0);
    let start = Instant::now();
    for _ in 0..4 {
        assert!(automatic.next_deadline().unwrap().is_some());
        tokio::time::advance(Duration::from_secs(29)).await;
    }
    assert_eq!(
        automatic.next_deadline(),
        Ok(Some(start + Duration::from_secs(120)))
    );
    assert_eq!(automatic.next_deadline(), Ok(None));
    let mut manual = Round::new(false, 0);
    tokio::time::advance(Duration::from_secs(4)).await;
    assert_eq!(automatic.next_deadline(), Err(RegionError::Timeout));
    assert!(manual.next_deadline().unwrap().is_some());
    assert!(manual.next_deadline().unwrap().is_some());
    assert_eq!(manual.next_deadline(), Ok(None));
    let mut interrupted = Round::new(true, 0);
    assert!(interrupted.next_deadline().unwrap().is_some());
    tokio::time::advance(Duration::from_secs(120)).await;
    assert_eq!(interrupted.next_deadline(), Err(RegionError::Timeout));
}

#[tokio::test]
async fn smart_source_restriction_never_falls_back_to_another_source() {
    let mut profile = Profile {
        exit_region: Some(Box::new(ExitRegionSettings {
            country: "JP".into(),
            enabled: true,
            helper_source: Some(voidline_core::exit_region::RegionHelperSource::Ipv6),
            direct: false,
            node: None,
            custom: None,
        })),
        ..Default::default()
    };
    profile.apply_region_transport();
    let mut identity = fixture_identity(
        &voidline_core::MasqueKeyPair::generate(),
        &voidline_core::MasqueKeyPair::generate(),
    );
    identity
        .bind_exit_region(&profile, Path::new("unused"), None)
        .unwrap();
    // Tor is enabled, but the saved Smart intent selected IPv6 only.
    identity.bind_smart_tor();
    let result = connect(
        &profile,
        &identity,
        crate::socket::noop_socket_protector(),
        &ConnectionTelemetry::default(),
    )
    .await;
    assert!(matches!(
        result,
        Err(TransportError::ExitRegion(RegionError::NoNodes))
    ));
}

#[tokio::test]
async fn regional_hostname_cleanup_rechecks_the_network_before_requesting_a_pin_refresh() {
    use std::sync::atomic::{AtomicU64, Ordering};

    struct Network(AtomicU64);
    #[async_trait::async_trait]
    impl SocketProtector for Network {
        fn protect(&self, _: crate::SocketHandle) -> Result<(), String> {
            panic!("cleanup must not open a socket")
        }
        fn network_generation(&self) -> Option<u64> {
            Some(self.0.load(Ordering::Acquire))
        }
        async fn authorize_endpoint_hostname_candidates(
            &self,
            host: &str,
            candidates: &[SocketAddr],
            generation: u64,
        ) -> Result<(), String> {
            assert_eq!(host, "edge.example.com");
            assert!(candidates.is_empty());
            assert_eq!(generation, 7);
            tokio::task::yield_now().await;
            self.0.store(8, Ordering::Release);
            Ok(())
        }
    }

    for denied in [false, true] {
        let network = Network(AtomicU64::new(7));
        let grant = CandidateGrant::Hostname("edge.example.com".into(), Some(7));
        let error = if denied {
            TransportError::Http3ConnectRejected(403)
        } else {
            TransportError::EndpointPinMismatch
        };
        let result = finish_region_failure(grant, &network, error).await;
        assert_eq!(network.network_generation(), Some(8));
        assert!(matches!(
            (denied, result),
            (false, TransportError::UnderlyingNetworkChanged)
                | (true, TransportError::Http3ConnectRejected(403))
        ));
    }
}

#[tokio::test]
async fn manual_tor_stops_on_an_agent_handover_before_the_watch_catches_up() {
    use std::sync::atomic::{AtomicUsize, Ordering};
    use voidline_core::chain_exit::{ChainExitSettings, tor_selection};

    struct Retired(AtomicUsize);
    impl SocketProtector for Retired {
        fn protect(&self, _: crate::SocketHandle) -> Result<(), String> {
            self.0.fetch_add(1, Ordering::Relaxed);
            Err(crate::socket::STALE_GENERATION_REASON.into())
        }
        fn network_generation(&self) -> Option<u64> {
            Some(7)
        }
    }

    let mut profile = Profile {
        exit_region: Some(Box::new(ExitRegionSettings {
            country: String::new(),
            enabled: true,
            helper_source: None,
            direct: false,
            node: None,
            custom: Some(ChainExitSettings {
                enabled: true,
                source: ChainSource::Tor,
                tor_country: Some("JP".into()),
                ..Default::default()
            }),
        })),
        ip_policy: voidline_core::IpPolicy::Ipv4Only,
        transport: TransportPolicy::Http2,
        masque_connections: 1,
        ..Default::default()
    };
    profile.apply_region_transport();
    profile.endpoint.selection = voidline_core::EndpointSelection::Custom;
    profile.endpoint.ipv4 = Ipv4Addr::LOCALHOST;
    let mut identity = fixture_identity(
        &voidline_core::MasqueKeyPair::generate(),
        &voidline_core::MasqueKeyPair::generate(),
    );
    let cache = tempfile::tempdir().unwrap();
    let manual = tor_selection(Some("JP"), None).unwrap();
    identity
        .bind_exit_region(&profile, cache.path(), Some(manual))
        .unwrap();
    let platform = Arc::new(Retired(AtomicUsize::new(0)));
    let result = connect(
        &profile,
        &identity,
        platform.clone(),
        &ConnectionTelemetry::default(),
    )
    .await;
    assert!(matches!(
        result,
        Err(TransportError::UnderlyingNetworkChanged)
    ));
    assert_eq!(platform.0.load(Ordering::Relaxed), 1);
}

#[tokio::test]
async fn smart_discovery_during_handover_does_not_report_an_empty_country() {
    use std::sync::atomic::{AtomicU64, Ordering};
    struct Network(AtomicU64);
    impl SocketProtector for Network {
        fn protect(&self, _: crate::SocketHandle) -> Result<(), String> {
            panic!("discovery must not open a socket")
        }
        fn network_generation(&self) -> Option<u64> {
            Some(self.0.load(Ordering::Relaxed))
        }
        fn region_ipv6_available(&self) -> bool {
            self.0.store(2, Ordering::Relaxed);
            false
        }
    }

    let mut profile = Profile {
        exit_region: Some(Box::new(ExitRegionSettings {
            country: "DE".into(),
            enabled: true,
            helper_source: Some(voidline_core::exit_region::RegionHelperSource::Ipv6),
            direct: false,
            node: None,
            custom: None,
        })),
        ..Default::default()
    };
    profile.apply_region_transport();
    let mut identity = fixture_identity(
        &voidline_core::MasqueKeyPair::generate(),
        &voidline_core::MasqueKeyPair::generate(),
    );
    identity.provider = Some(voidline_core::IdentityProvider::Consumer);
    identity.entitlement = Some(voidline_core::ConsumerEntitlement::Free);
    identity
        .bind_exit_region(&profile, Path::new("unused"), None)
        .unwrap();
    let network = Arc::new(Network(AtomicU64::new(1)));
    let telemetry = ConnectionTelemetry::default();
    assert!(matches!(
        connect(&profile, &identity, network.clone(), &telemetry).await,
        Err(TransportError::UnderlyingNetworkChanged)
    ));
    assert!(matches!(
        connect(&profile, &identity, network, &telemetry).await,
        Err(TransportError::ExitRegion(RegionError::NoNodes))
    ));
}

#[tokio::test]
async fn helpers_that_led_elsewhere_use_up_the_round_and_end_it() {
    let mut round = Round::new(true, 3);
    assert!(round.next_deadline().unwrap().is_some());
    assert!(round.next_deadline().unwrap().is_some());
    assert_eq!(round.next_deadline(), Ok(None));

    let mut profile = Profile {
        exit_region: Some(Box::new(ExitRegionSettings {
            country: "JP".into(),
            enabled: true,
            direct: false,
            node: None,
            custom: None,
            helper_source: None,
        })),
        ..Default::default()
    };
    profile.apply_region_transport();
    let mut identity = fixture_identity(
        &voidline_core::MasqueKeyPair::generate(),
        &voidline_core::MasqueKeyPair::generate(),
    );
    identity
        .bind_exit_region(&profile, Path::new("unused"), None)
        .unwrap();
    let telemetry = ConnectionTelemetry::default();
    let dial = || {
        connect(
            &profile,
            &identity,
            crate::socket::noop_socket_protector(),
            &telemetry,
        )
    };
    let failed = |result: DialResult| match result {
        Err(TransportError::ExitRegion(reason)) => reason,
        _ => panic!("no helper exists"),
    };
    assert_eq!(failed(dial().await), RegionError::NoNodes);
    let check = identity.region.as_deref().unwrap().check().unwrap();
    // Once every other helper led elsewhere, that is what went wrong.
    for helper in 0..MAX_NODES {
        check.reject_helper(&helper.to_string());
        assert_eq!(failed(dial().await), RegionError::WrongCountry);
    }
    assert!(!telemetry.region_progress().unwrap().searching);
}

#[test]
fn refreshed_pin_keeps_the_tor_route_and_underlay_settings() {
    let mut profile = Profile {
        exit_region: Some(Box::new(ExitRegionSettings {
            country: "DE".into(),
            enabled: true,
            direct: false,
            node: None,
            custom: None,
            helper_source: Some(voidline_core::exit_region::RegionHelperSource::Tor),
        })),
        ..Default::default()
    };
    profile.apply_region_transport();
    let local = voidline_core::MasqueKeyPair::generate();
    let mut identity = fixture_identity(&local, &voidline_core::MasqueKeyPair::generate());
    identity
        .bind_exit_region(&profile, Path::new("unused"), None)
        .unwrap();
    identity.bind_smart_tor();
    let next = fixture_identity(&local, &voidline_core::MasqueKeyPair::generate());
    let mut changed = next.clone();
    changed.assigned_ipv4 = Ipv4Addr::LOCALHOST;
    assert!(matches!(
        crate::netstack::checked_refresh(&profile, &identity, changed),
        Err(TransportError::EndpointAssignmentChanged)
    ));
    let refreshed = crate::netstack::checked_refresh(&profile, &identity, next).unwrap();
    assert!(Arc::ptr_eq(
        refreshed.region.as_ref().unwrap(),
        identity.region.as_ref().unwrap()
    ));
    for policy in [TransportPolicy::Auto, TransportPolicy::Http2] {
        profile.transport = policy;
        profile.apply_region_transport();
        let attempt = Attempt {
            profile: &profile,
            identity: &refreshed,
            protector: crate::socket::noop_socket_protector(),
            telemetry: &ConnectionTelemetry::default(),
            generation: None,
            cancel: CancellationToken::new(),
            deadline: Instant::now() + Duration::from_secs(15),
            source: "tor",
        };
        let private = attempt.private_profile();
        assert_eq!(private.transport, policy);
        assert_eq!(private.masque_connections, 3);
        assert_eq!(private.congestion_control, profile.congestion_control);
        assert!(private.active_region().is_none());
    }
}
