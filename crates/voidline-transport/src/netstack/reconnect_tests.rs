use super::*;
use crate::socket::{
    PhysicalNetworkAvailability as Availability, PhysicalNetworkSnapshot, SocketHandle,
};

struct Network(watch::Sender<PhysicalNetworkSnapshot>);
impl SocketProtector for Network {
    fn protect(&self, _: SocketHandle) -> Result<(), String> {
        Ok(())
    }
    fn network_generation(&self) -> Option<u64> {
        Some(self.0.borrow().generation)
    }
    fn subscribe_physical_network(&self) -> Option<watch::Receiver<PhysicalNetworkSnapshot>> {
        Some(self.0.subscribe())
    }
}

struct DeniedNetwork {
    network: Network,
    calls: std::sync::atomic::AtomicUsize,
}

impl SocketProtector for DeniedNetwork {
    fn protect(&self, _: SocketHandle) -> Result<(), String> {
        self.calls.fetch_add(1, Ordering::Relaxed);
        Err("test binding denial".into())
    }
    fn subscribe_physical_network(&self) -> Option<watch::Receiver<PhysicalNetworkSnapshot>> {
        self.network.subscribe_physical_network()
    }
}

async fn supervisor(
    error: TransportError,
    protector: Arc<dyn SocketProtector>,
    cancel: CancellationToken,
) -> (
    tokio::task::JoinHandle<()>,
    watch::Receiver<RuntimeHealth>,
    TrackedSender<OutboundPacket>,
) {
    supervisor_with_refresh(error, protector, cancel, None, false).await
}

async fn supervisor_with_refresh(
    error: TransportError,
    protector: Arc<dyn SocketProtector>,
    cancel: CancellationToken,
    pin_refresher: Option<Arc<dyn EndpointPinRefresher>>,
    pin_refresh_attempted: bool,
) -> (
    tokio::task::JoinHandle<()>,
    watch::Receiver<RuntimeHealth>,
    TrackedSender<OutboundPacket>,
) {
    supervisor_with_refresh_profile(
        error,
        protector,
        cancel,
        pin_refresher,
        pin_refresh_attempted,
        false,
    )
    .await
}

fn test_identity() -> MasqueTlsIdentity {
    let key = voidline_core::MasqueKeyPair::generate();
    MasqueTlsIdentity::new(
        key.private_sec1_der().unwrap(),
        &key.public_spki_der().unwrap(),
        "172.16.0.2".parse().unwrap(),
        "2001:db8::2".parse().unwrap(),
    )
    .unwrap()
}

#[derive(Default)]
struct PendingSubscription(std::sync::atomic::AtomicBool);

#[async_trait::async_trait]
impl SocketProtector for PendingSubscription {
    fn protect(&self, _: SocketHandle) -> Result<(), String> {
        panic!("the candidate batch has not been published")
    }

    async fn resolve_endpoint_hostname(
        &self,
        _: &str,
        port: u16,
        _: IpPolicy,
        _: u64,
    ) -> Result<Vec<std::net::SocketAddr>, String> {
        Ok(vec![([162, 159, 193, 10], port).into()])
    }

    async fn authorize_endpoint_hostname_candidates(
        &self,
        _: &str,
        candidates: &[std::net::SocketAddr],
        _: u64,
    ) -> Result<(), String> {
        self.0.store(!candidates.is_empty(), Ordering::SeqCst);
        if !candidates.is_empty() {
            std::future::pending::<()>().await;
        }
        Ok(())
    }
}

fn subscription_profile() -> Profile {
    let mut profile = Profile {
        masque_connections: 2,
        ..Profile::default()
    };
    profile.endpoint.selection = voidline_core::EndpointSelection::Custom;
    profile.endpoint.subscription_id = Some(uuid::Uuid::new_v4());
    profile.subscription_endpoint =
        voidline_core::endpoint_subscriptions::parse_subscription_body(b"edge.example.com:2408")
            .unwrap()
            .endpoints
            .pop();
    profile
}

async fn failed_h3_driver(error: TransportError) -> MasqueTunnel {
    use crate::h3::regression_tests::{ClosedTestChannel, tunnel_with_closed_channel};
    use tokio::sync::oneshot;

    let (finish, finished) = oneshot::channel();
    let (closed, closing) = oneshot::channel();
    let tunnel = tunnel_with_closed_channel(ClosedTestChannel::All, finished, closed);
    closing.await.unwrap();
    finish.send(Err(error)).unwrap();
    timeout(Duration::from_secs(1), async {
        while tunnel.is_alive() {
            tokio::task::yield_now().await;
        }
    })
    .await
    .unwrap();
    MasqueTunnel::Http3(Box::new(tunnel))
}

#[tokio::test]
async fn parallel_cleanup_does_not_report_a_pin_from_a_retired_path() {
    struct Handover(std::sync::atomic::AtomicU64);
    impl SocketProtector for Handover {
        fn protect(&self, _: SocketHandle) -> Result<(), String> {
            panic!("a failed member cannot start a replacement")
        }
        fn network_generation(&self) -> Option<u64> {
            // The first check starts retirement. The next observes the
            // network that took over while the driver result was joined.
            Some(self.0.swap(2, Ordering::SeqCst))
        }
    }

    let tunnel = failed_h3_driver(TransportError::EndpointPinMismatch).await;
    let result = connect_parallel_members(
        &subscription_profile(),
        &test_identity(),
        Arc::new(Handover(1.into())),
        &ConnectionTelemetry::default(),
        Some(1),
        (tunnel, AddressFamily::Ipv4),
    )
    .await;
    assert!(matches!(
        result,
        Err(TransportError::UnderlyingNetworkChanged)
    ));
}

#[tokio::test]
async fn a_failed_parallel_member_preserves_its_denial_across_a_handover() {
    let tunnel = failed_h3_driver(TransportError::Http3ConnectRejected(403)).await;
    let platform = Arc::<PendingSubscription>::default();
    let result = connect_parallel_members(
        &subscription_profile(),
        &test_identity(),
        platform.clone(),
        &ConnectionTelemetry::default(),
        Some(1),
        (tunnel, AddressFamily::Ipv4),
    )
    .await;
    assert!(matches!(
        result,
        Err(TransportError::Http3ConnectRejected(403))
    ));
    assert!(!platform.0.load(Ordering::SeqCst));
}

#[tokio::test]
async fn cancelling_a_parallel_member_revokes_its_batch_and_joins_the_first_carrier() {
    use crate::h3::regression_tests::{ClosedTestChannel, tunnel_with_closed_channel};
    use tokio::sync::oneshot;

    let (finish, finished) = oneshot::channel();
    let (closed, closing) = oneshot::channel();
    let tunnel = tunnel_with_closed_channel(ClosedTestChannel::All, finished, closed);
    closing.await.unwrap();
    let stopped = tunnel.driver_cancellation();
    let platform = Arc::<PendingSubscription>::default();
    let profile = subscription_profile();
    let identity = test_identity();
    let telemetry = ConnectionTelemetry::default();
    let dial = connect_parallel_members(
        &profile,
        &identity,
        platform.clone(),
        &telemetry,
        None,
        (MasqueTunnel::Http3(Box::new(tunnel)), AddressFamily::Ipv4),
    );
    tokio::pin!(dial);
    assert!(futures::poll!(&mut dial).is_pending());
    assert!(platform.0.load(Ordering::SeqCst));
    telemetry.cancel_startup();
    assert!(futures::poll!(&mut dial).is_pending());
    assert!(!platform.0.load(Ordering::SeqCst));
    assert!(stopped.is_cancelled());
    finish.send(Ok(())).unwrap();
    assert!(matches!(dial.await, Err(TransportError::TunnelClosed)));
}

async fn supervisor_with_refresh_profile(
    error: TransportError,
    protector: Arc<dyn SocketProtector>,
    cancel: CancellationToken,
    pin_refresher: Option<Arc<dyn EndpointPinRefresher>>,
    pin_refresh_attempted: bool,
    regional: bool,
) -> (
    tokio::task::JoinHandle<()>,
    watch::Receiver<RuntimeHealth>,
    TrackedSender<OutboundPacket>,
) {
    use crate::h3::regression_tests::{ClosedTestChannel, tunnel_with_closed_channel};
    let identity = Arc::new(test_identity());
    let (finish, finished) = tokio::sync::oneshot::channel();
    let (closed, closed_rx) = tokio::sync::oneshot::channel();
    let tunnel = tunnel_with_closed_channel(ClosedTestChannel::All, finished, closed);
    closed_rx.await.unwrap();
    finish.send(Err(error)).unwrap();
    let mut profile = Profile {
        transport: TransportPolicy::Http3,
        ip_policy: IpPolicy::Ipv4Only,
        ..Profile::default()
    };
    profile.endpoint.ipv4 = std::net::Ipv4Addr::LOCALHOST;
    profile.endpoint.selection = voidline_core::EndpointSelection::Custom;
    if regional {
        profile.exit_region = Some(Box::new(voidline_core::exit_region::ExitRegionSettings {
            enabled: true,
            country: "JP".into(),
            helper_source: None,
            node: None,
            custom: None,
            direct: false,
        }));
    }
    let path = runtime_path(Transport::Http3, AddressFamily::Ipv4);
    let (health_tx, health) = watch::channel(RuntimeHealth::Connected {
        path,
        reconnect_count: 0,
    });
    let (packets, packet_io) = packets();
    let context = SupervisorContext {
        network_path: ActiveNetworkPath::default(),
        budget_publisher: crate::tcp_packet_budget::BudgetPublisher::new().0,
        profile,
        identity,
        protector,
        pin_refresher,
        pin_refresh_attempted,
        cancellation: cancel,
        failure_tx: watch::channel(None).0,
        health_tx,
        control_tx: watch::channel(PeerNetworkState::default()).0,
        counters: Arc::new(TrafficCounters::default()),
        telemetry: ConnectionTelemetry::default(),
    };
    (
        tokio::spawn(run_transport_supervisor(
            MasqueTunnel::Http3(Box::new(tunnel)),
            AddressFamily::Ipv4,
            packet_io,
            context,
        )),
        health,
        packets,
    )
}

struct CountingRefresh(std::sync::atomic::AtomicUsize);

#[async_trait::async_trait]
impl EndpointPinRefresher for CountingRefresh {
    async fn refresh(
        &self,
        _: Arc<dyn SocketProtector>,
    ) -> Result<MasqueTlsIdentity, TransportError> {
        self.0.fetch_add(1, Ordering::Relaxed);
        Err(TransportError::EndpointPinMismatch)
    }
}

#[tokio::test(start_paused = true)]
async fn regional_endpoint_pin_failure_uses_authenticated_refresh_before_failing() {
    let refresher = Arc::new(CountingRefresh(0.into()));
    let network = Arc::new(Network(
        watch::channel(snapshot(1, Availability::Offline)).0,
    ));
    let (mut task, health, _packets) = supervisor_with_refresh_profile(
        TransportError::EndpointPinMismatch,
        network.clone(),
        CancellationToken::new(),
        Some(refresher.clone()),
        false,
        true,
    )
    .await;
    assert!(timeout(Duration::from_secs(2), &mut task).await.is_err());
    assert_eq!(refresher.0.load(Ordering::Relaxed), 0);
    network.0.send_replace(snapshot(
        2,
        Availability::Online {
            ipv4: true,
            ipv6: false,
        },
    ));
    timeout(Duration::from_secs(1), task)
        .await
        .unwrap()
        .unwrap();
    assert_eq!(refresher.0.load(Ordering::Relaxed), 1);
    assert!(matches!(
        &*health.borrow(),
        RuntimeHealth::Failed { failure, .. }
            if failure.code == TransportFailureCode::EndpointPinRefreshFailed
    ));
}

#[tokio::test(start_paused = true)]
async fn regional_refresh_that_finishes_offline_waits_before_opening_another_helper() {
    struct Handover(watch::Sender<PhysicalNetworkSnapshot>);

    #[async_trait::async_trait]
    impl EndpointPinRefresher for Handover {
        async fn refresh(
            &self,
            _: Arc<dyn SocketProtector>,
        ) -> Result<MasqueTlsIdentity, TransportError> {
            assert_eq!(self.0.borrow().generation, 1);
            self.0.send_replace(snapshot(2, Availability::Offline));
            Ok(test_identity())
        }
    }

    let network = Arc::new(Network(
        watch::channel(snapshot(1, Availability::Unknown)).0,
    ));
    let (mut task, health, _packets) = supervisor_with_refresh_profile(
        TransportError::EndpointPinMismatch,
        network.clone(),
        CancellationToken::new(),
        Some(Arc::new(Handover(network.0.clone()))),
        false,
        true,
    )
    .await;
    assert!(timeout(Duration::from_secs(2), &mut task).await.is_err());
    assert_eq!(network.network_generation(), Some(2));
    assert!(matches!(
        &*health.borrow(),
        RuntimeHealth::Reconnecting { .. }
    ));
    network.0.send_replace(snapshot(
        3,
        Availability::Online {
            ipv4: true,
            ipv6: false,
        },
    ));
    timeout(Duration::from_secs(1), task)
        .await
        .unwrap()
        .unwrap();
    // The fixture deliberately has no helper. Only the new network may
    // reach regional admission, and the original refresh must not repeat.
    assert!(matches!(
        &*health.borrow(),
        RuntimeHealth::Failed { message, .. } if message == "exit_region_missing_helper"
    ));
}

#[tokio::test(start_paused = true)]
async fn actual_supervisor_stops_on_established_authentication_and_replacement_protection_failure()
{
    for (error, expected, calls) in [
        (
            TransportError::Http3ConnectRejected(403),
            TransportFailureCode::AuthenticationFailed,
            0,
        ),
        (
            TransportError::TunnelClosed,
            TransportFailureCode::SocketProtectionFailed,
            1,
        ),
    ] {
        let protector = Arc::new(DeniedNetwork {
            network: Network(watch::channel(snapshot(1, Availability::Unknown)).0),
            calls: 0.into(),
        });
        let (task, health, _packets) =
            supervisor(error, protector.clone(), CancellationToken::new()).await;
        timeout(Duration::from_secs(5), task)
            .await
            .unwrap()
            .unwrap();
        assert!(
            matches!(&*health.borrow(), RuntimeHealth::Failed { failure, reconnect_count, .. }
            if failure.code == expected && !failure.retryable && *reconnect_count == calls)
        );
        tokio::time::advance(Duration::from_secs(300)).await;
        assert_eq!(protector.calls.load(Ordering::Relaxed), calls as usize);
    }
}

#[tokio::test(start_paused = true)]
async fn actual_supervisor_attempts_even_when_observer_reports_offline() {
    let protector = Arc::new(DeniedNetwork {
        network: Network(watch::channel(snapshot(1, Availability::Offline)).0),
        calls: 0.into(),
    });
    let (task, health, _packets) = supervisor(
        TransportError::TunnelClosed,
        protector.clone(),
        CancellationToken::new(),
    )
    .await;
    timeout(Duration::from_secs(1), task)
        .await
        .unwrap()
        .unwrap();
    assert_eq!(protector.calls.load(Ordering::Relaxed), 1);
    assert!(matches!(
        &*health.borrow(),
        RuntimeHealth::Failed {
            reconnect_count: 1,
            ..
        }
    ));
}

fn snapshot(generation: u64, availability: Availability) -> PhysicalNetworkSnapshot {
    PhysicalNetworkSnapshot {
        generation,
        availability,
    }
}

#[tokio::test(start_paused = true)]
async fn actual_supervisor_refreshes_a_pin_only_once_and_never_refreshes_authentication() {
    for (error, regional, attempted, expected) in [
        (TransportError::EndpointPinMismatch, false, false, 1),
        (TransportError::EndpointPinMismatch, true, false, 1),
        (TransportError::EndpointPinMismatch, false, true, 0),
        (TransportError::EndpointPinMismatch, true, true, 0),
        (TransportError::Http3ConnectRejected(403), false, false, 0),
        (TransportError::Http3ConnectRejected(403), true, false, 0),
    ] {
        let refresher = Arc::new(CountingRefresh(0.into()));
        let (task, health, _packets) = supervisor_with_refresh_profile(
            error,
            crate::socket::noop_socket_protector(),
            CancellationToken::new(),
            Some(refresher.clone()),
            attempted,
            regional,
        )
        .await;
        timeout(Duration::from_secs(1), task)
            .await
            .unwrap()
            .unwrap();
        assert!(matches!(&*health.borrow(), RuntimeHealth::Failed { .. }));
        assert_eq!(refresher.0.load(Ordering::Relaxed), expected);
    }
}

pub(super) fn packets() -> (TrackedSender<OutboundPacket>, PacketIo) {
    let (sender, outgoing) = tests::test_packet_channel(QueueKind::TransportOutgoingPackets, 1);
    let (incoming, _) = tests::test_batch_channel(QueueKind::H3WireSend, 1);
    (
        sender,
        PacketIo::Channel {
            outgoing,
            incoming,
            buffered_outgoing: None,
        },
    )
}

#[tokio::test(start_paused = true)]
async fn finite_region_start_waits_without_spending_attempts_and_honors_its_deadline() {
    let profile = Profile {
        exit_region: Some(Box::new(voidline_core::exit_region::ExitRegionSettings {
            enabled: true,
            country: "JP".into(),
            helper_source: None,
            node: None,
            custom: None,
            direct: false,
        })),
        transport: TransportPolicy::Http3,
        ip_policy: IpPolicy::Ipv4Only,
        ..Profile::default()
    };
    for stop in [false, true] {
        let state = watch::Sender::new(snapshot(1, Availability::Offline));
        let telemetry = ConnectionTelemetry::default();
        let started = Instant::now();
        let dial = connect_initial_with_refresh(
            &profile,
            Arc::new(test_identity()),
            Arc::new(Network(state.clone())),
            None,
            &telemetry,
        );
        tokio::pin!(dial);
        assert!(timeout(Duration::from_secs(30), &mut dial).await.is_err());
        state.send_replace(snapshot(
            2,
            Availability::Online {
                ipv4: false,
                ipv6: true,
            },
        ));
        assert!(timeout(Duration::from_secs(30), &mut dial).await.is_err());
        assert!(telemetry.region_progress().is_none());
        if stop {
            telemetry.cancel_startup();
            assert!(matches!(dial.await, Err(TransportError::TunnelClosed)));
            assert_eq!(started.elapsed(), Duration::from_secs(60));
        } else {
            assert!(matches!(dial.await, Err(TransportError::ConnectTimeout)));
            assert_eq!(
                started.elapsed(),
                voidline_core::endpoint_connection_budget(&profile)
            );
            assert!(!telemetry.startup_is_cancelled());
        }
    }
}

#[tokio::test(start_paused = true)]
async fn regional_wait_drains_traffic_until_a_compatible_network_settles() {
    let network = Network(watch::channel(snapshot(1, Availability::Offline)).0);
    let (sender, mut io) = packets();
    let cancel = CancellationToken::new();
    let wait =
        reconnect::wait_for_dial_network(&network, IpPolicy::Ipv4Only, &mut io, &cancel, false);
    tokio::pin!(wait);
    let data = tests::test_ipv4_packet(8);
    sender
        .send(OutboundPacket::Shared(data.clone()), data.len())
        .await
        .unwrap();
    assert!(timeout(Duration::from_secs(5), &mut wait).await.is_err());
    // The queue holds one packet. A second send proves it was drained.
    sender
        .send(OutboundPacket::Shared(data.clone()), data.len())
        .await
        .unwrap();
    network.0.send_replace(snapshot(
        2,
        Availability::Online {
            ipv4: false,
            ipv6: true,
        },
    ));
    assert!(timeout(Duration::from_secs(2), &mut wait).await.is_err());
    network.0.send_replace(snapshot(
        3,
        Availability::Online {
            ipv4: true,
            ipv6: true,
        },
    ));
    assert!(timeout(Duration::from_millis(50), &mut wait).await.is_err());
    network.0.send_replace(snapshot(4, Availability::Offline));
    assert!(timeout(Duration::from_secs(1), &mut wait).await.is_err());
    network.0.send_replace(snapshot(
        5,
        Availability::Online {
            ipv4: true,
            ipv6: false,
        },
    ));
    let started = Instant::now();
    assert!(wait.await);
    assert_eq!(started.elapsed(), voidline_core::recovery::NETWORK_SETTLE);
}

#[tokio::test(start_paused = true)]
async fn regional_wait_stops_on_disconnect_and_does_not_require_an_observer() {
    let network = Network(watch::channel(snapshot(1, Availability::Offline)).0);
    let (_sender, mut io) = packets();
    let cancel = CancellationToken::new();
    let wait = reconnect::wait_for_dial_network(&network, IpPolicy::Auto, &mut io, &cancel, true);
    tokio::pin!(wait);
    assert!(timeout(Duration::from_secs(1), &mut wait).await.is_err());
    cancel.cancel();
    assert!(!wait.await);

    let (_sender, mut io) = packets();
    let cancel = CancellationToken::new();
    let now = Instant::now();
    network.0.send_replace(snapshot(2, Availability::Unknown));
    assert!(
        reconnect::wait_for_dial_network(&network, IpPolicy::Auto, &mut io, &cancel, true,).await
    );
    assert_eq!(now, Instant::now());
}

#[test]
fn replacement_helper_keeps_the_refreshed_pin_and_never_retries_policy_failures() {
    use crate::exit_region::RegionError;
    let key = voidline_core::MasqueKeyPair::generate();
    let identity = MasqueTlsIdentity::new(
        key.private_sec1_der().unwrap(),
        &key.public_spki_der().unwrap(),
        "172.16.0.2".parse().unwrap(),
        "2001:db8::2".parse().unwrap(),
    )
    .unwrap();
    let mut dial = DialIdentity::new(&Profile::default(), &identity);
    dial.refreshed = true;
    let current = dial.current.clone();
    for error in [
        TransportError::EndpointPinMismatch,
        TransportError::InvalidIdentity,
        TransportError::UnderlyingNetworkChanged,
        RegionError::Cleanup.into(),
        RegionError::WrongCountry.into(),
    ] {
        assert!(!dial.retry_helper(&error));
    }
    assert!(dial.retry_helper(&RegionError::HelperUnavailable.into()));
    assert!(!dial.retry_helper(&RegionError::Timeout.into()));
    assert!(Arc::ptr_eq(&current, &dial.current));
}

#[test]
fn regional_pin_retry_allows_one_transient_socket_protection_failure() {
    let key = voidline_core::MasqueKeyPair::generate();
    let identity = MasqueTlsIdentity::new(
        key.private_sec1_der().unwrap(),
        &key.public_spki_der().unwrap(),
        "172.16.0.2".parse().unwrap(),
        "2001:db8::2".parse().unwrap(),
    )
    .unwrap();
    let profile = Profile {
        exit_region: Some(Box::new(voidline_core::exit_region::ExitRegionSettings {
            enabled: true,
            country: "JP".into(),
            helper_source: None,
            node: None,
            custom: None,
            direct: false,
        })),
        ..Profile::default()
    };
    let mut dial = DialIdentity::new(&profile, &identity);
    dial.refreshed = true;
    let error = TransportError::SocketProtection("transient".into());
    assert!(dial.retry_socket_protection(&profile, &error));
    assert!(!dial.retry_socket_protection(&profile, &error));
}

#[test]
fn superseded_region_attempt_cannot_hide_security_or_cleanup_failures() {
    use crate::exit_region::RegionError;
    assert!(region_interrupted(
        &TransportError::UnderlyingNetworkChanged
    ));
    assert!(region_interrupted(&RegionError::HelperUnavailable.into()));
    for error in [
        TransportError::EndpointPinMismatch,
        TransportError::Http3ConnectRejected(403),
        TransportError::SocketProtection("denied".into()),
        RegionError::Cleanup.into(),
        RegionError::MissingHelper.into(),
        RegionError::WrongCountry.into(),
    ] {
        assert!(!region_interrupted(&error));
    }
}

#[tokio::test(start_paused = true)]
async fn offline_keeps_one_second_retries_for_two_hours_and_network_event_accelerates() {
    let network = Network(watch::channel(snapshot(1, Availability::Offline)).0);
    let mut schedule = reconnect::ReconnectSchedule::new(&network, IpPolicy::Auto);
    let (_packets, mut packets) = packets();
    let cancel = CancellationToken::new();
    for _ in 0..7_200 {
        let now = Instant::now();
        assert_eq!(
            schedule
                .wait(Duration::from_secs(30), &mut packets, &cancel)
                .await,
            Some(false)
        );
        assert_eq!(now.elapsed(), Duration::from_secs(1));
    }
    network.0.send_replace(snapshot(
        2,
        Availability::Online {
            ipv4: true,
            ipv6: false,
        },
    ));
    let now = Instant::now();
    assert_eq!(
        schedule
            .wait(Duration::from_secs(1), &mut packets, &cancel)
            .await,
        Some(true)
    );
    assert_eq!(now.elapsed(), Duration::from_millis(100));
}

#[tokio::test(start_paused = true)]
async fn unknown_and_closed_observer_keep_bounded_timed_retries() {
    for initial in [Availability::Unknown, Availability::Offline] {
        let network = Network(watch::channel(snapshot(1, initial)).0);
        let mut schedule = reconnect::ReconnectSchedule::new(&network, IpPolicy::Auto);
        drop(network);
        let (_packets, mut packets) = packets();
        let now = Instant::now();
        assert_eq!(
            schedule
                .wait(
                    Duration::from_secs(2),
                    &mut packets,
                    &CancellationToken::new()
                )
                .await,
            Some(false)
        );
        assert_eq!(now.elapsed(), Duration::from_secs(1));
    }
}

async fn interrupt_ready_handshake(
    schedule: &mut reconnect::ReconnectSchedule,
    cancel: &CancellationToken,
) -> Option<Result<MasqueTunnel, TransportError>> {
    use crate::h3::regression_tests::{ClosedTestChannel, tunnel_with_closed_channel};
    use tokio::sync::oneshot;

    let (finish, finished) = oneshot::channel();
    let (closed, closing) = oneshot::channel();
    let tunnel = tunnel_with_closed_channel(ClosedTestChannel::All, finished, closed);
    closing.await.unwrap();
    let stopped = tunnel.driver_cancellation();
    let (_sender, mut io) = packets();
    let scoped = ConnectionTelemetry::default();
    let dial = reconnect::drive_dial(
        std::future::ready(Ok(MasqueTunnel::Http3(Box::new(tunnel)))),
        &scoped,
        &mut io,
        cancel,
        schedule.changed_during_dial(),
        |tunnel| tunnel,
    );
    tokio::pin!(dial);
    assert!(futures::poll!(&mut dial).is_pending());
    assert!(scoped.startup_is_cancelled() && stopped.is_cancelled());
    finish.send(Ok(())).unwrap();
    dial.await
}

#[tokio::test]
async fn retiring_a_probe_joins_late_success_and_never_repolls_a_completed_dial() {
    use crate::h3::regression_tests::{ClosedTestChannel, tunnel_with_closed_channel};
    use tokio::sync::oneshot;

    let (finish, finished) = oneshot::channel();
    let (closed, closing) = oneshot::channel();
    let tunnel = tunnel_with_closed_channel(ClosedTestChannel::All, finished, closed);
    closing.await.unwrap();
    let stopped = tunnel.driver_cancellation();
    let probe = H3Probe {
        cancel: CancellationToken::new(),
        dial: Box::pin(std::future::ready(Ok((
            MasqueTunnel::Http3(Box::new(tunnel)),
            AddressFamily::Ipv4,
        )))),
    };
    let retiring = probe.shutdown();
    tokio::pin!(retiring);
    assert!(futures::poll!(&mut retiring).is_pending());
    assert!(stopped.is_cancelled());
    finish.send(Ok(())).unwrap();
    retiring.await;

    let mut probe = Some(H3Probe {
        cancel: CancellationToken::new(),
        dial: Box::pin(std::future::ready(Err(TransportError::EndpointPinMismatch))),
    });
    assert!(matches!(
        wait_for_probe(&mut probe).await,
        Err(TransportError::EndpointPinMismatch)
    ));
    assert!(probe.is_none());
}

#[tokio::test(start_paused = true)]
async fn h2_pump_joins_its_driver_writer_and_pending_recovery_probe() {
    for probing in [false, true] {
        let (tunnel, check_stopped) = crate::h2::tests::pump_loopback().await;
        let platform = Arc::<PendingSubscription>::default();
        let telemetry = ConnectionTelemetry::default();
        let mut profile = subscription_profile();
        profile.transport = TransportPolicy::Auto;
        profile.masque_connections = 1;
        let (_sender, mut io) = packets();
        let path = runtime_path(Transport::Http2, AddressFamily::Ipv4);
        let (health, _health_rx) = watch::channel(RuntimeHealth::Connected {
            path,
            reconnect_count: 0,
        });
        let (control, _control_rx) = watch::channel(PeerNetworkState::default());
        let cancel = CancellationToken::new();
        let network = ActiveNetworkPath::default();
        let pump = pump_active_tunnel(
            MasqueTunnel::Http2(Box::new(tunnel)),
            path,
            0,
            &mut io,
            &profile,
            Arc::new(test_identity()),
            platform.clone(),
            &cancel,
            Arc::new(TrafficCounters::default()),
            &control,
            &health,
            &telemetry,
            0,
            None,
            None,
            &network,
        );
        tokio::pin!(pump);
        assert!(futures::poll!(&mut pump).is_pending());
        if probing {
            // Advance beyond the largest possible jittered probe interval.
            tokio::time::advance(H3_PROBE_INTERVAL * 2).await;
            let probing = timeout(Duration::from_millis(10), &mut pump).await;
            assert!(probing.is_err());
            assert!(platform.0.load(Ordering::SeqCst));
        }
        cancel.cancel();
        assert!(matches!(
            timeout(Duration::from_secs(1), pump).await,
            Ok(ActiveOutcome::Shutdown)
        ));
        check_stopped();
        assert!(!platform.0.load(Ordering::SeqCst));
        assert!(!telemetry.startup_is_cancelled());
    }
}

#[tokio::test]
async fn managed_shutdown_waits_for_initial_subscription_revocation() {
    let profile = subscription_profile();
    let telemetry = ConnectionTelemetry::default();
    telemetry.enable_continuous_connection();
    let platform = Arc::<PendingSubscription>::default();
    let mut tunnel = ManagedTunnelRuntime::start_with_telemetry(
        &profile,
        test_identity(),
        platform.clone(),
        None,
        telemetry,
    )
    .await
    .unwrap();
    timeout(Duration::from_secs(1), async {
        while !platform.0.load(Ordering::SeqCst) {
            tokio::task::yield_now().await;
        }
        tunnel.shutdown().await;
    })
    .await
    .unwrap();
    assert!(!platform.0.load(Ordering::SeqCst));
}

#[tokio::test]
async fn reconnect_cleans_up_publication_on_disconnect_handover_and_closed_input() {
    let profile = subscription_profile();
    let telemetry = ConnectionTelemetry::default();
    for ending in 0..3 {
        let platform = Arc::<PendingSubscription>::default();
        let network = Network(watch::channel(snapshot(1, Availability::Unknown)).0);
        let mut schedule = reconnect::ReconnectSchedule::new(&network, IpPolicy::Auto);
        let (sender, mut io) = packets();
        let cancel = CancellationToken::new();
        let mut context = RefreshRetryContext {
            packet_io: &mut io,
            cancellation: &cancel,
            telemetry: &telemetry,
        };
        let dial = connect_while_dropping_packets(
            &profile,
            Arc::new(test_identity()),
            platform.clone(),
            &mut context,
            Some(&mut schedule),
        );
        tokio::pin!(dial);
        assert!(futures::poll!(&mut dial).is_pending());
        assert!(platform.0.load(Ordering::SeqCst));
        match ending {
            0 => cancel.cancel(),
            1 => {
                network.0.send_replace(snapshot(2, Availability::Offline));
            }
            _ => drop(sender),
        }
        let result = timeout(Duration::from_secs(1), dial).await.unwrap();
        if ending == 1 {
            assert!(matches!(
                result,
                Some(Err(TransportError::UnderlyingNetworkChanged))
            ));
        } else {
            assert!(result.is_none());
        }
        assert!(!platform.0.load(Ordering::SeqCst));
        assert!(!telemetry.startup_is_cancelled());
    }
}

#[tokio::test(start_paused = true)]
async fn cancellation_wins_over_network_and_ready_connection() {
    let network = Network(watch::channel(snapshot(1, Availability::Offline)).0);
    let mut schedule = reconnect::ReconnectSchedule::new(&network, IpPolicy::Auto);
    let (_packets, mut packets) = packets();
    let cancel = CancellationToken::new();
    cancel.cancel();
    network.0.send_replace(snapshot(
        2,
        Availability::Online {
            ipv4: true,
            ipv6: true,
        },
    ));
    assert_eq!(
        schedule.wait(Duration::ZERO, &mut packets, &cancel).await,
        None
    );
    let result = interrupt_ready_handshake(&mut schedule, &cancel).await;
    assert!(result.is_none());
}

#[tokio::test]
async fn a_late_driver_denial_survives_handover_but_stale_pin_evidence_does_not() {
    for rejected in [true, false] {
        let tunnel = failed_h3_driver(if rejected {
            TransportError::Http3ConnectRejected(403)
        } else {
            TransportError::EndpointPinMismatch
        })
        .await;
        let (_sender, mut io) = packets();
        let result = reconnect::drive_dial(
            std::future::ready(Ok(tunnel)),
            &ConnectionTelemetry::default(),
            &mut io,
            &CancellationToken::new(),
            std::future::ready(()),
            |tunnel| tunnel,
        )
        .await;
        assert!(matches!(
            (rejected, result),
            (true, Some(Err(TransportError::Http3ConnectRejected(403))))
                | (false, Some(Err(TransportError::UnderlyingNetworkChanged)))
        ));
    }
}

#[tokio::test]
async fn handover_does_not_hide_a_terminal_dial_failure() {
    let (_sender, mut io) = packets();
    let scoped = ConnectionTelemetry::default();
    let cancel = CancellationToken::new();
    let dial = async {
        scoped.startup_cancelled().await;
        Err(TransportError::InvalidIdentity)
    };
    let result = reconnect::drive_dial(
        dial,
        &scoped,
        &mut io,
        &cancel,
        std::future::ready(()),
        |tunnel| tunnel,
    )
    .await;
    assert!(matches!(result, Some(Err(TransportError::InvalidIdentity))));
}

#[tokio::test(start_paused = true)]
async fn wrong_family_retries_and_network_events_have_a_short_settle_period() {
    let network = Network(
        watch::channel(snapshot(
            1,
            Availability::Online {
                ipv4: true,
                ipv6: false,
            },
        ))
        .0,
    );
    let mut schedule = reconnect::ReconnectSchedule::new(&network, IpPolicy::Ipv6Only);
    let (_packets, mut packets) = packets();
    let cancel = CancellationToken::new();
    assert_eq!(
        schedule.wait(Duration::ZERO, &mut packets, &cancel).await,
        Some(false)
    );
    network.0.send_replace(snapshot(
        2,
        Availability::Online {
            ipv4: false,
            ipv6: true,
        },
    ));
    assert_eq!(
        schedule
            .wait(Duration::from_secs(30), &mut packets, &cancel)
            .await,
        Some(true)
    );
    let started = Instant::now();
    network.0.send_replace(snapshot(
        3,
        Availability::Online {
            ipv4: false,
            ipv6: true,
        },
    ));
    assert_eq!(
        schedule
            .wait(Duration::from_secs(30), &mut packets, &cancel)
            .await,
        Some(true)
    );
    assert_eq!(started.elapsed(), Duration::from_millis(100));
    network.0.send_replace(snapshot(2, Availability::Offline));
    assert_eq!(
        schedule
            .wait(Duration::from_secs(2), &mut packets, &cancel)
            .await,
        Some(false)
    );
}

#[tokio::test(start_paused = true)]
async fn generation_change_cancels_an_obsolete_ready_handshake() {
    let network = Network(
        watch::channel(snapshot(
            1,
            Availability::Online {
                ipv4: true,
                ipv6: true,
            },
        ))
        .0,
    );
    let mut schedule = reconnect::ReconnectSchedule::new(&network, IpPolicy::Auto);
    network.0.send_replace(snapshot(2, Availability::Offline));
    assert!(matches!(
        interrupt_ready_handshake(&mut schedule, &CancellationToken::new()).await,
        Some(Err(TransportError::UnderlyingNetworkChanged))
    ));
}

#[tokio::test(start_paused = true)]
async fn regional_and_plain_refresh_allow_a_late_handover_without_repeating_refresh() {
    struct EarlyRefusal(AtomicU64);
    #[async_trait::async_trait]
    impl EndpointPinRefresher for EarlyRefusal {
        async fn refresh(
            &self,
            _: Arc<dyn SocketProtector>,
        ) -> Result<MasqueTlsIdentity, TransportError> {
            self.0.fetch_add(1, Ordering::Relaxed);
            Err(TransportError::UnderlyingNetworkChanged)
        }
    }

    struct Platform(Network);
    impl SocketProtector for Platform {
        fn protect(&self, _: SocketHandle) -> Result<(), String> {
            assert_eq!(self.network_generation(), Some(2));
            Err("fixture denied".into())
        }
        fn network_generation(&self) -> Option<u64> {
            self.0.network_generation()
        }
        fn subscribe_physical_network(&self) -> Option<watch::Receiver<PhysicalNetworkSnapshot>> {
            self.0.subscribe_physical_network()
        }
    }

    for regional in [true, false] {
        let state = watch::Sender::new(snapshot(1, Availability::Unknown));
        let refresh = Arc::new(EarlyRefusal(AtomicU64::new(0)));
        let (mut task, health, _packets) = supervisor_with_refresh_profile(
            TransportError::EndpointPinMismatch,
            Arc::new(Platform(Network(state.clone()))),
            CancellationToken::new(),
            Some(refresh.clone()),
            false,
            regional,
        )
        .await;
        assert!(
            timeout(Duration::from_millis(150), &mut task)
                .await
                .is_err()
        );
        assert_eq!(refresh.0.load(Ordering::Relaxed), 1);
        state.send_replace(snapshot(
            2,
            Availability::Online {
                ipv4: true,
                ipv6: false,
            },
        ));
        timeout(Duration::from_secs(1), task)
            .await
            .unwrap()
            .unwrap();
        assert_eq!(refresh.0.load(Ordering::Relaxed), 1);
        // Only the new generation can reach the missing helper or socket denial.
        let state = health.borrow();
        let RuntimeHealth::Failed {
            message, failure, ..
        } = &*state
        else {
            panic!("the replacement must reach its own admission checks");
        };
        if regional {
            assert_eq!(message, "exit_region_missing_helper");
        } else {
            assert_eq!(failure.code, TransportFailureCode::SocketProtectionFailed);
        }
    }
}

#[tokio::test(start_paused = true)]
async fn stale_refusal_wait_is_bounded_and_stop_interrupts_it() {
    let network: Arc<dyn SocketProtector> = Arc::new(Network(watch::Sender::new(snapshot(
        7,
        Availability::Unknown,
    ))));
    let started = Instant::now();
    assert!(!handover_observed(&network, Some(7)).await);
    assert_eq!(started.elapsed(), voidline_core::recovery::RETRY_INTERVAL);
    let (_sender, mut io) = packets();
    let stop = CancellationToken::new();
    let wait = reconnect::while_draining(handover_observed(&network, Some(7)), &mut io, &stop);
    tokio::pin!(wait);
    assert!(futures::poll!(&mut wait).is_pending());
    stop.cancel();
    let started = Instant::now();
    assert!(wait.await.is_none());
    assert_eq!(started.elapsed(), Duration::ZERO);
}

#[tokio::test(start_paused = true)]
async fn interrupted_refresh_redials_on_the_new_network_before_requesting_another_refresh() {
    struct Handover(AtomicU64);
    impl SocketProtector for Handover {
        fn network_generation(&self) -> Option<u64> {
            Some(self.0.load(Ordering::Relaxed))
        }

        fn protect(&self, _: SocketHandle) -> Result<(), String> {
            assert_eq!(self.network_generation(), Some(2));
            Err("fixture denied".into())
        }
    }
    #[async_trait::async_trait]
    impl EndpointPinRefresher for Handover {
        async fn refresh(
            &self,
            _: Arc<dyn SocketProtector>,
        ) -> Result<MasqueTlsIdentity, TransportError> {
            assert_eq!(self.0.swap(2, Ordering::Relaxed), 1);
            Err(TransportError::UnderlyingNetworkChanged)
        }
    }

    let network = Arc::new(Handover(AtomicU64::new(1)));
    let (task, health, _packets) = supervisor_with_refresh(
        TransportError::EndpointPinMismatch,
        network.clone(),
        CancellationToken::new(),
        Some(network),
        false,
    )
    .await;
    timeout(Duration::from_secs(1), task)
        .await
        .unwrap()
        .unwrap();
    assert!(matches!(
        &*health.borrow(),
        RuntimeHealth::Failed { failure, reconnect_count: 2, .. }
            if failure.code == TransportFailureCode::SocketProtectionFailed
    ));
}

#[tokio::test(start_paused = true)]
async fn persisted_pin_retry_waits_for_a_compatible_path_and_honors_stop() {
    struct Refresh(watch::Sender<PhysicalNetworkSnapshot>);
    #[async_trait::async_trait]
    impl EndpointPinRefresher for Refresh {
        async fn refresh(
            &self,
            _: Arc<dyn SocketProtector>,
        ) -> Result<MasqueTlsIdentity, TransportError> {
            assert_eq!(self.0.borrow().generation, 1);
            self.0.send_replace(snapshot(2, Availability::Offline));
            Ok(test_identity())
        }
    }

    for stop in [false, true] {
        let state = watch::Sender::new(snapshot(1, Availability::Unknown));
        let protector = Arc::new(DeniedNetwork {
            network: Network(state.clone()),
            calls: 0.into(),
        });
        let cancel = CancellationToken::new();
        let (mut task, health, _packets) = supervisor_with_refresh(
            TransportError::EndpointPinMismatch,
            protector.clone(),
            cancel.clone(),
            Some(Arc::new(Refresh(state.clone()))),
            false,
        )
        .await;
        assert!(timeout(Duration::from_secs(2), &mut task).await.is_err());
        assert_eq!(state.borrow().generation, 2);
        state.send_replace(snapshot(
            3,
            Availability::Online {
                ipv4: false,
                ipv6: true,
            },
        ));
        assert!(timeout(Duration::from_secs(1), &mut task).await.is_err());
        assert_eq!(protector.calls.load(Ordering::Relaxed), 0);
        if stop {
            cancel.cancel();
        }
        let online = snapshot(
            4,
            Availability::Online {
                ipv4: true,
                ipv6: false,
            },
        );
        let start = Instant::now();
        state.send_replace(online);
        if !stop {
            assert!(timeout(Duration::from_millis(50), &mut task).await.is_err());
            // Duplicate notifications must not restart the settling timer.
            state.send_replace(online);
        }
        timeout(Duration::from_secs(1), task)
            .await
            .unwrap()
            .unwrap();
        if stop {
            assert_eq!(protector.calls.load(Ordering::Relaxed), 0);
        } else {
            assert_eq!(start.elapsed(), voidline_core::recovery::NETWORK_SETTLE);
            assert_eq!(protector.calls.load(Ordering::Relaxed), 1);
            assert!(matches!(
                &*health.borrow(),
                RuntimeHealth::Failed { failure, .. }
                    if failure.code == TransportFailureCode::SocketProtectionFailed
            ));
        }
    }
}

#[tokio::test(start_paused = true)]
async fn continuous_startup_keeps_a_refreshed_identity_while_offline() {
    let protector = Arc::new(DeniedNetwork {
        network: Network(watch::Sender::new(snapshot(1, Availability::Offline))),
        calls: 0.into(),
    });
    let mut profile = Profile {
        transport: TransportPolicy::Http3,
        ip_policy: IpPolicy::Ipv4Only,
        ..Profile::default()
    };
    profile.endpoint.selection = voidline_core::EndpointSelection::Custom;
    profile.endpoint.ipv4 = std::net::Ipv4Addr::LOCALHOST;
    let telemetry = ConnectionTelemetry::default();
    telemetry.enable_continuous_connection();
    let mut dial = DialIdentity::new(&profile, &test_identity());
    dial.refreshed = true;
    let retry = dial.connect(&profile, protector.clone(), None, &telemetry, None);
    tokio::pin!(retry);
    assert!(timeout(Duration::from_secs(2), &mut retry).await.is_err());
    assert_eq!(protector.calls.load(Ordering::Relaxed), 0);
    telemetry.cancel_startup();
    assert!(matches!(retry.await, Err(TransportError::TunnelClosed)));
    assert_eq!(protector.calls.load(Ordering::Relaxed), 0);
}

#[tokio::test(start_paused = true)]
async fn subscription_pin_retry_waits_for_the_selected_address_family() {
    let state = watch::Sender::new(snapshot(
        1,
        Availability::Online {
            ipv4: false,
            ipv6: true,
        },
    ));
    let protector = Arc::new(DeniedNetwork {
        network: Network(state.clone()),
        calls: 0.into(),
    });
    let mut profile = Profile {
        transport: TransportPolicy::Http3,
        ip_policy: IpPolicy::Ipv6Only,
        subscription_endpoint: voidline_core::endpoint_subscriptions::parse_subscription_body(
            b"162.159.193.10:2408",
        )
        .unwrap()
        .endpoints
        .pop(),
        ..Profile::default()
    };
    profile.endpoint.selection = voidline_core::EndpointSelection::Custom;
    profile.endpoint.subscription_id = Some(uuid::Uuid::new_v4());
    let telemetry = ConnectionTelemetry::default();
    telemetry.enable_continuous_connection();
    let mut dial = DialIdentity::new(&profile, &test_identity());
    dial.refreshed = true;
    let retry = dial.connect(&profile, protector.clone(), None, &telemetry, None);
    tokio::pin!(retry);
    assert!(timeout(Duration::from_secs(2), &mut retry).await.is_err());
    assert_eq!(protector.calls.load(Ordering::Relaxed), 0);
    state.send_replace(snapshot(
        2,
        Availability::Online {
            ipv4: true,
            ipv6: false,
        },
    ));
    assert!(matches!(
        timeout(Duration::from_secs(1), retry).await.unwrap(),
        Err(TransportError::SocketProtection(_))
    ));
    assert_eq!(protector.calls.load(Ordering::Relaxed), 1);
}

#[tokio::test(start_paused = true)]
async fn handover_during_pin_retry_reuses_enrollment_and_preserves_a_real_denial() {
    struct Handover(AtomicU64);
    impl SocketProtector for Handover {
        fn network_generation(&self) -> Option<u64> {
            Some(self.0.load(Ordering::Relaxed))
        }

        fn protect(&self, _: SocketHandle) -> Result<(), String> {
            if self.0.load(Ordering::Relaxed) == 1 {
                self.0.store(2, Ordering::Relaxed);
                Ok(())
            } else {
                Err("fixture denied".into())
            }
        }
    }

    struct Refresh(MasqueTlsIdentity);
    #[async_trait::async_trait]
    impl EndpointPinRefresher for Refresh {
        async fn refresh(
            &self,
            _: Arc<dyn SocketProtector>,
        ) -> Result<MasqueTlsIdentity, TransportError> {
            Ok(self.0.clone())
        }
    }

    let key = voidline_core::MasqueKeyPair::generate();
    let identity = MasqueTlsIdentity::new(
        key.private_sec1_der().unwrap(),
        &key.public_spki_der().unwrap(),
        "172.16.0.2".parse().unwrap(),
        "2001:db8::2".parse().unwrap(),
    )
    .unwrap();
    let mut profile = Profile {
        transport: TransportPolicy::Http2,
        ip_policy: IpPolicy::Ipv4Only,
        masque_connections: 1,
        ..Profile::default()
    };
    profile.endpoint.selection = voidline_core::EndpointSelection::Custom;
    profile.endpoint.ipv4 = std::net::Ipv4Addr::LOCALHOST;
    let refresher: Arc<dyn EndpointPinRefresher> = Arc::new(Refresh(identity.clone()));
    let (_sender, mut io) = packets();
    let telemetry = ConnectionTelemetry::default();
    let started = Instant::now();
    let result = refresh_and_retry_connection(
        &profile,
        &identity,
        Some(&refresher),
        Arc::new(Handover(AtomicU64::new(1))),
        RefreshRetryContext {
            packet_io: &mut io,
            cancellation: &CancellationToken::new(),
            telemetry: &telemetry,
        },
    )
    .await;
    assert!(matches!(
        result,
        Some(Err(TransportError::SocketProtection(_)))
    ));
    assert_eq!(started.elapsed(), voidline_core::recovery::NETWORK_SETTLE);
    let snapshot = telemetry.snapshot();
    for event_type in [
        ConnectionEventType::PinRefreshStarted,
        ConnectionEventType::PinRetryStarted,
    ] {
        let events = snapshot
            .events
            .iter()
            .filter(|e| e.event_type == event_type);
        assert_eq!(events.count(), 1);
    }
}

#[tokio::test(start_paused = true)]
async fn pin_refresh_is_interruptible_and_never_dials_after_cancellation() {
    struct BlockedRefresh;
    #[async_trait::async_trait]
    impl EndpointPinRefresher for BlockedRefresh {
        async fn refresh(
            &self,
            _: Arc<dyn SocketProtector>,
        ) -> Result<MasqueTlsIdentity, TransportError> {
            std::future::pending().await
        }
    }
    let key = voidline_core::MasqueKeyPair::generate();
    let identity = MasqueTlsIdentity::new(
        key.private_sec1_der().unwrap(),
        &key.public_spki_der().unwrap(),
        "172.16.0.2".parse().unwrap(),
        "2001:db8::2".parse().unwrap(),
    )
    .unwrap();
    let refresher: Arc<dyn EndpointPinRefresher> = Arc::new(BlockedRefresh);
    let protector = Arc::new(DeniedNetwork {
        network: Network(watch::channel(PhysicalNetworkSnapshot::default()).0),
        calls: 0.into(),
    });
    let cancel = CancellationToken::new();
    let (_packets, mut packets) = packets();
    let profile = Profile::default();
    let telemetry = ConnectionTelemetry::default();
    let refresh = refresh_and_retry_connection(
        &profile,
        &identity,
        Some(&refresher),
        protector.clone(),
        RefreshRetryContext {
            packet_io: &mut packets,
            cancellation: &cancel,
            telemetry: &telemetry,
        },
    );
    tokio::pin!(refresh);
    assert!(timeout(Duration::from_secs(1), &mut refresh).await.is_err());
    cancel.cancel();
    assert!(refresh.await.is_none());
    assert_eq!(protector.calls.load(Ordering::Relaxed), 0);
}

#[tokio::test]
async fn terminal_candidate_cancels_the_other_candidate_without_waiting() {
    let result = race_candidates(
        &ConnectionTelemetry::default(),
        &crate::NoopSocketProtector,
        Duration::ZERO,
        |other, _| async move {
            assert!(!other);
            Err::<MasqueTunnel, _>(TransportError::Http3ConnectRejected(403))
        },
    )
    .await;
    assert!(matches!(
        result,
        Err(CandidateErrors::Terminal(
            TransportError::Http3ConnectRejected(403)
        ))
    ));
    let combined = combine_endpoint_errors(
        "[::1]:443".parse().unwrap(),
        TransportError::EndpointPinMismatch,
        "127.0.0.1:443".parse().unwrap(),
        TransportError::SocketProtection("denied".into()),
    );
    assert!(matches!(combined, TransportError::SocketProtection(_)));
}

#[tokio::test(start_paused = true)]
async fn joining_a_closed_preferred_or_fallback_driver_rechecks_the_path() {
    struct Closed(watch::Sender<PhysicalNetworkSnapshot>, TransportError);
    #[async_trait::async_trait]
    impl crate::endpoint_race::RaceConnection for Closed {
        async fn shutdown(self) {}
        fn is_alive(&self) -> bool {
            false
        }
        async fn closed_error(self) -> TransportError {
            tokio::task::yield_now().await;
            self.0.send_modify(|state| state.generation += 1);
            self.1
        }
    }
    for fallback in [false, true] {
        for denied in [false, true] {
            let network = Network(watch::channel(PhysicalNetworkSnapshot::default()).0);
            let path = &network.0;
            let result = race_candidates(
                &ConnectionTelemetry::default(),
                &network,
                HAPPY_EYEBALLS_DELAY,
                |other, _| async move {
                    if fallback && !other {
                        return Err(TransportError::ConnectTimeout);
                    }
                    let error = if denied {
                        TransportError::Http3ConnectRejected(403)
                    } else {
                        TransportError::EndpointPinMismatch
                    };
                    Ok(Closed(path.clone(), error))
                },
            )
            .await;
            let Err(CandidateErrors::Terminal(error)) = result else {
                panic!("a closed carrier cannot win")
            };
            assert!(matches!(
                (denied, error),
                (false, TransportError::UnderlyingNetworkChanged)
                    | (true, TransportError::Http3ConnectRejected(403))
            ));
        }
    }
}

#[tokio::test(start_paused = true)]
async fn a_handover_during_carrier_cleanup_retires_the_winner_and_stale_pin_failure() {
    struct Carrier(CancellationToken);
    #[async_trait::async_trait]
    impl crate::endpoint_race::RaceConnection for Carrier {
        async fn shutdown(self) {
            self.0.cancel();
        }
        fn is_alive(&self) -> bool {
            !self.0.is_cancelled()
        }
    }
    for rejected in [false, true] {
        let network = Network(watch::channel(PhysicalNetworkSnapshot::default()).0);
        let closed = CancellationToken::new();
        let result = race_candidates(
            &ConnectionTelemetry::default(),
            &network,
            Duration::from_millis(10),
            |other, scoped| {
                let network = &network;
                let closed = closed.clone();
                async move {
                    if other {
                        return if rejected {
                            Err(TransportError::EndpointPinMismatch)
                        } else {
                            Ok(Carrier(closed))
                        };
                    }
                    scoped.startup_cancelled().await;
                    network.0.send_modify(|s| s.generation += 1);
                    Err(TransportError::TunnelClosed)
                }
            },
        )
        .await;
        assert!(matches!(
            result,
            Err(CandidateErrors::Terminal(
                TransportError::UnderlyingNetworkChanged
            ))
        ));
        assert_eq!(closed.is_cancelled(), !rejected);
    }
}
