//! A handover at CONNECT acceptance must retire the socket before returning.
use super::*;
use crate::socket::{DirectEgressLease, DirectProtocol, SocketHandle};
use crate::telemetry::{ConnectionAttemptTelemetry, ConnectionEventType};
use tokio_util::task::AbortOnDropHandle;
use voidline_core::{MasqueKeyPair, Transport};

#[derive(Default)]
struct Handover {
    telemetry: ConnectionTelemetry,
    leases: Arc<()>,
}

#[async_trait::async_trait]
impl SocketProtector for Handover {
    fn protect(&self, _: SocketHandle) -> Result<(), String> {
        panic!("expected an exact target lease");
    }

    async fn protect_for_target(
        &self,
        _: SocketHandle,
        target: SocketAddr,
        _: DirectProtocol,
    ) -> Result<DirectEgressLease, String> {
        assert!(target.ip().is_loopback());
        Ok(DirectEgressLease::hold(self.leases.clone()))
    }

    fn network_generation(&self) -> Option<u64> {
        // Drive the change from the real client's progress, independently
        // of how often it checks the generation during socket preparation.
        let changed = self.telemetry.snapshot().events.iter().any(|event| {
            event.event_type == ConnectionEventType::MasqueAccepted
                || event
                    .failure
                    .as_ref()
                    .and_then(|failure| failure.sanitized_detail.as_deref())
                    == Some("tor_warp_underlay")
        });
        Some(if changed { 8 } else { 7 })
    }
}

async fn h2_peer(listener: TcpListener, identity: MasqueTlsIdentity) {
    use boring::ssl::{Ssl, SslAcceptor, SslMethod};

    let (tcp, _) = listener.accept().await.unwrap();
    let mut acceptor = SslAcceptor::mozilla_intermediate_v5(SslMethod::tls()).unwrap();
    crate::h2::configure_client_identity_and_pin(&mut acceptor, &identity).unwrap();
    acceptor.set_alpn_select_callback(|_, _| Ok(b"h2"));
    let ssl = Ssl::new(&acceptor.build().context().to_owned()).unwrap();
    let Ok(tls) = tokio_boring::SslStreamBuilder::new(ssl, tcp).accept().await else {
        // A client rejecting this peer's pin never sends CONNECT.
        return;
    };
    let mut connection = h2::server::handshake(tls).await.unwrap();
    let (_request, mut reply) = connection.accept().await.unwrap().unwrap();
    let _send = reply.send_response(http::Response::new(()), false).unwrap();
    let _ = connection.accept().await;
}

#[tokio::test]
async fn fixed_h2_rejection_after_lease_retirement_cannot_request_a_pin_refresh() {
    use std::sync::atomic::{AtomicU64, Ordering};

    struct Platform(Arc<AtomicU64>);
    struct Lease(Arc<AtomicU64>);
    impl Drop for Lease {
        fn drop(&mut self) {
            self.0.store(8, Ordering::SeqCst);
        }
    }
    #[async_trait::async_trait]
    impl SocketProtector for Platform {
        fn protect(&self, _: SocketHandle) -> Result<(), String> {
            panic!("expected an exact target lease");
        }
        async fn protect_for_target(
            &self,
            _: SocketHandle,
            target: SocketAddr,
            _: DirectProtocol,
        ) -> Result<DirectEgressLease, String> {
            assert!(target.ip().is_loopback());
            assert_eq!(self.network_generation(), Some(7));
            Ok(DirectEgressLease::hold(Lease(self.0.clone())))
        }
        fn network_generation(&self) -> Option<u64> {
            Some(self.0.load(Ordering::SeqCst))
        }
    }
    let local = MasqueKeyPair::generate();
    let identity = fixture_identity(&local, &MasqueKeyPair::generate());
    let peer = fixture_identity(&MasqueKeyPair::generate(), &local);
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).await.unwrap();
    let mut profile = Profile {
        ip_policy: voidline_core::IpPolicy::Ipv4Only,
        transport: TransportPolicy::Http2,
        ..Default::default()
    };
    profile.endpoint.selection = voidline_core::EndpointSelection::Custom;
    profile.endpoint.ipv4 = Ipv4Addr::LOCALHOST;
    profile.endpoint.port = listener.local_addr().unwrap().port();
    let _peer = AbortOnDropHandle::new(tokio::spawn(h2_peer(listener, peer)));
    let platform = Arc::new(Platform(Arc::new(AtomicU64::new(7))));
    let telemetry = ConnectionTelemetry::default();
    let result = tokio::time::timeout(
        Duration::from_secs(5),
        crate::netstack::connect_single_with_policy(
            &profile,
            &identity,
            platform.clone(),
            &telemetry,
        ),
    )
    .await
    .unwrap();
    assert_eq!(platform.network_generation(), Some(8));
    assert!(matches!(
        result,
        Err(TransportError::UnderlyingNetworkChanged)
    ));
    assert!(!telemetry.snapshot().events.iter().any(|event| {
        event.failure.as_ref().is_some_and(|failure| {
            failure.code == voidline_core::TransportFailureCode::EndpointPinMismatch
        })
    }));
}

fn tor_underlay(
    smart: bool,
    local: &MasqueKeyPair,
    cache: &Path,
    port: u16,
) -> (Profile, MasqueTlsIdentity) {
    use voidline_core::chain_exit::{ChainExitSettings, tor_selection};
    use voidline_core::exit_region::RegionHelperSource;

    let mut profile = Profile {
        exit_region: Some(Box::new(ExitRegionSettings {
            country: if smart { "JP".into() } else { String::new() },
            enabled: true,
            helper_source: smart.then_some(RegionHelperSource::Tor),
            direct: false,
            node: None,
            custom: (!smart).then(|| ChainExitSettings {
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
    profile.endpoint.port = port;
    let mut identity = fixture_identity(local, &MasqueKeyPair::generate());
    let manual = (!smart).then(|| tor_selection(Some("JP"), None).unwrap());
    identity.bind_exit_region(&profile, cache, manual).unwrap();
    identity.bind_smart_tor();
    (profile, identity)
}

#[tokio::test]
async fn finite_tor_start_retains_a_refresh_across_an_offline_handover() {
    use crate::socket::{PhysicalNetworkAvailability as Availability, PhysicalNetworkSnapshot};
    use tokio::sync::watch;

    struct Platform {
        state: watch::Sender<PhysicalNetworkSnapshot>,
        refreshed: MasqueTlsIdentity,
    }

    impl SocketProtector for Platform {
        fn network_generation(&self) -> Option<u64> {
            Some(self.state.borrow().generation)
        }

        fn subscribe_physical_network(&self) -> Option<watch::Receiver<PhysicalNetworkSnapshot>> {
            Some(self.state.subscribe())
        }

        fn protect(&self, _: SocketHandle) -> Result<(), String> {
            match self.state.borrow().generation {
                1 => Ok(()),
                3 => Err("fixture denial on the new network".into()),
                _ => panic!("the refreshed pin must not be tried while offline"),
            }
        }
    }

    #[async_trait::async_trait]
    impl crate::EndpointPinRefresher for Platform {
        async fn refresh(
            &self,
            _: Arc<dyn SocketProtector>,
        ) -> Result<MasqueTlsIdentity, TransportError> {
            assert_eq!(self.network_generation(), Some(1));
            self.state.send_replace(PhysicalNetworkSnapshot {
                generation: 2,
                availability: Availability::Offline,
            });
            Ok(self.refreshed.clone())
        }
    }

    let local = MasqueKeyPair::generate();
    let remote = MasqueKeyPair::generate();
    let cache = tempfile::tempdir().unwrap();
    for smart in [false, true] {
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).await.unwrap();
        let (profile, identity) = tor_underlay(
            smart,
            &local,
            cache.path(),
            listener.local_addr().unwrap().port(),
        );
        let _peer = AbortOnDropHandle::new(tokio::spawn(h2_peer(
            listener,
            fixture_identity(&remote, &local),
        )));
        let (state, mut changes) = watch::channel(PhysicalNetworkSnapshot {
            generation: 1,
            availability: Availability::Unknown,
        });
        let platform = Arc::new(Platform {
            state: state.clone(),
            refreshed: fixture_identity(&local, &remote),
        });
        let telemetry = ConnectionTelemetry::default();
        let start = crate::netstack::ManagedTunnelRuntime::start_with_telemetry(
            &profile,
            identity,
            platform.clone(),
            Some(platform),
            telemetry.clone(),
        );
        let handover = async {
            changes.changed().await.unwrap();
            tokio::time::sleep(voidline_core::recovery::TRANSPORT_RACE_DELAY * 2).await;
            assert!(telemetry.pin_retry_started());
            state.send_replace(PhysicalNetworkSnapshot {
                generation: 3,
                availability: Availability::Online {
                    ipv4: true,
                    ipv6: false,
                },
            });
        };
        let (result, ()) = tokio::time::timeout(Duration::from_secs(8), async {
            tokio::join!(start, handover)
        })
        .await
        .unwrap();
        assert!(matches!(result, Err(TransportError::SocketProtection(_))));
        assert_eq!(
            telemetry
                .snapshot()
                .events
                .iter()
                .filter(|event| event.event_type == ConnectionEventType::PinRefreshStarted)
                .count(),
            1
        );
    }
}

#[tokio::test]
async fn stale_tor_underlay_rejection_cannot_spend_the_regional_pin_retry() {
    let local = MasqueKeyPair::generate();
    let peer = fixture_identity(&MasqueKeyPair::generate(), &local);
    let cache = tempfile::tempdir().unwrap();
    for smart in [false, true] {
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).await.unwrap();
        let (profile, identity) = tor_underlay(
            smart,
            &local,
            cache.path(),
            listener.local_addr().unwrap().port(),
        );
        let protector = Arc::<Handover>::default();
        let _peer = AbortOnDropHandle::new(tokio::spawn(h2_peer(listener, peer.clone())));
        let result = tokio::time::timeout(
            Duration::from_secs(5),
            connect(&profile, &identity, protector.clone(), &protector.telemetry),
        )
        .await
        .unwrap();
        assert_eq!(protector.network_generation(), Some(8));
        assert!(matches!(
            result,
            Err(TransportError::UnderlyingNetworkChanged)
        ));
        assert_eq!(Arc::strong_count(&protector.leases), 1);
    }
}

#[tokio::test]
async fn handover_after_pinned_connect_releases_both_carriers_before_return() {
    let local = MasqueKeyPair::generate();
    let remote = MasqueKeyPair::generate();
    let identity = fixture_identity(&local, &remote);
    for transport in [Transport::Http2, Transport::Http3] {
        let protector = Arc::<Handover>::default();
        let attempt = ConnectionAttemptTelemetry::candidate(
            protector.telemetry.clone(),
            transport,
            AddressFamily::Ipv4,
        );
        let peer = fixture_identity(&remote, &local);
        if transport == Transport::Http2 {
            let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).await.unwrap();
            let endpoint = listener.local_addr().unwrap();
            let _peer = AbortOnDropHandle::new(tokio::spawn(h2_peer(listener, peer)));
            let result = crate::h2::connect_h2_with_protector(
                endpoint,
                "test.example",
                &identity,
                protector.as_ref(),
                Some(&attempt),
            )
            .await;
            assert!(matches!(
                result,
                Err(TransportError::UnderlyingNetworkChanged)
            ));
        } else {
            let socket = UdpSocket::bind((Ipv4Addr::LOCALHOST, 0)).await.unwrap();
            let endpoint = socket.local_addr().unwrap();
            let _peer = AbortOnDropHandle::new(tokio::spawn(single_peer(
                socket,
                peer,
                Service::TorBootstrap(Arc::default()),
            )));
            let result = crate::h3::connect_h3_with_protector(
                endpoint,
                "test.example",
                &identity,
                crate::h3::H3ConnectSettings {
                    inner_mtu: 1280,
                    congestion_control: Default::default(),
                },
                protector.clone(),
                Some(&attempt),
            )
            .await;
            assert!(matches!(
                result,
                Err(TransportError::UnderlyingNetworkChanged)
            ));
        }
        assert_eq!(protector.network_generation(), Some(8));
        assert_eq!(Arc::strong_count(&protector.leases), 1);
    }
}
