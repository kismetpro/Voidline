//! Exercise real pump/recovery code with deterministic actor-exit ordering.
use std::future::poll_fn;
use std::task::Poll;

use tokio::sync::oneshot;

use super::*;
use crate::h3::regression_tests::{ClosedTestChannel, tunnel_with_closed_channel};
use crate::masque_runtime::{BoundFrontends, MasqueRuntime};

const CHANNELS: [ClosedTestChannel; 4] = [
    ClosedTestChannel::Send,
    ClosedTestChannel::Receive,
    ClosedTestChannel::Control,
    ClosedTestChannel::All,
];

#[tokio::test]
async fn failed_frontend_activation_joins_the_bound_tunnel() {
    let mut profile = Profile {
        frontends: voidline_core::FrontendSettings {
            tunnel: false,
            socks5: true,
            http: false,
        },
        ..Profile::default()
    };
    profile.proxy.socks5_listeners = vec!["127.0.0.1:0".parse().unwrap()];
    let bound = BoundFrontends::bind(&profile).unwrap();
    // Fail activation after the listener has been reserved.
    profile.proxy.auth_username = Some("missing-password".into());
    assert!(matches!(
        rejected_start(&profile, Some(bound)).await,
        TransportError::Socks5(_)
    ));
}

#[tokio::test]
async fn failed_embedded_setup_joins_the_tunnel_before_retry() {
    let mut profile = Profile {
        mesh_inbound: true,
        ..Profile::default()
    };
    assert!(matches!(
        rejected_start(&profile, None).await,
        TransportError::InvalidIdentity
    ));

    profile.mesh_inbound = false;
    profile.frontends.socks5 = true;
    profile.frontends.http = false;
    let busy = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    profile.proxy.socks5_listeners = vec![busy.local_addr().unwrap()];
    assert!(matches!(
        rejected_start(&profile, None).await,
        TransportError::SocksListener { .. }
    ));

    profile.frontends.socks5 = false;
    profile.direct_dns.mode = voidline_core::DirectDnsMode::Doh;
    profile.direct_dns.server_name.clear();
    assert!(matches!(
        rejected_start(&profile, None).await,
        TransportError::Dns(_)
    ));
}

async fn rejected_start(profile: &Profile, bound: Option<BoundFrontends>) -> TransportError {
    let (mut tunnel, _outgoing, _incoming) = ManagedTunnelRuntime::packet_mux_test_channels(8);
    tunnel.telemetry.join_on_shutdown = true;
    let (finished, mut joined) = oneshot::channel();
    let cancellation = tunnel.cancellation.clone();
    tunnel.tasks.push(tokio::spawn(async move {
        cancellation.cancelled().await;
        finished.send(()).unwrap();
    }));

    let result = MasqueRuntime::start_over_bound_tunnel(
        profile,
        tunnel,
        ("172.16.0.2".parse().unwrap(), "::".parse().unwrap()),
        crate::socket::noop_socket_protector(),
        Arc::new(GeoDirectPolicy::disabled()),
        bound,
    )
    .await;
    joined.try_recv().expect("tunnel shutdown completed");
    match result {
        Ok(_) => panic!("expected startup failure"),
        Err(error) => error,
    }
}

async fn pump_fixture(tunnel: MasqueTunnel, cancellation: CancellationToken) -> ActiveOutcome {
    pump_on_path(tunnel, cancellation, &ActiveNetworkPath::default()).await
}

async fn pump_on_path(
    tunnel: MasqueTunnel,
    cancellation: CancellationToken,
    network_path: &ActiveNetworkPath,
) -> ActiveOutcome {
    let key = voidline_core::MasqueKeyPair::generate();
    let identity = Arc::new(
        MasqueTlsIdentity::new(
            key.private_sec1_der().unwrap(),
            &key.public_spki_der().unwrap(),
            "172.16.0.2".parse().unwrap(),
            "2001:db8::2".parse().unwrap(),
        )
        .unwrap(),
    );
    let (outgoing_tx, outgoing) = super::tests::test_packet_channel(QueueKind::H3DatagramSend, 1);
    let (incoming, _incoming_rx) = super::tests::test_batch_channel(QueueKind::H3WireSend, 1);
    outgoing_tx
        .send(super::tests::test_ipv4_packet(1).into(), 20)
        .await
        .unwrap();
    let mut packet_io = PacketIo::Channel {
        outgoing,
        incoming,
        buffered_outgoing: None,
    };
    let (control_tx, _control_rx) = watch::channel(PeerNetworkState::default());
    let path = runtime_path(Transport::Http3, AddressFamily::Ipv4);
    let (health_tx, _health_rx) = watch::channel(RuntimeHealth::Connected {
        path,
        reconnect_count: 0,
    });
    pump_active_tunnel(
        tunnel,
        path,
        0,
        &mut packet_io,
        &Profile::default(),
        identity,
        crate::socket::noop_socket_protector(),
        &cancellation,
        Arc::new(TrafficCounters::default()),
        &control_tx,
        &health_tx,
        &ConnectionTelemetry::default(),
        0,
        None,
        None,
        network_path,
    )
    .await
}

#[tokio::test(start_paused = true)]
async fn withdrawn_initial_assignments_retire_the_path_and_join_the_driver() {
    let (finish, finished) = oneshot::channel();
    let (closed, closing) = oneshot::channel();
    let tunnel = crate::h3::regression_tests::closing_tunnel(
        ClosedTestChannel::All,
        finished,
        closed,
        PeerNetworkState {
            assignments_advertised: true,
            ..Default::default()
        },
    );
    closing.await.unwrap();
    let path = ActiveNetworkPath::default();
    path.activate(None);
    let pump = pump_on_path(
        MasqueTunnel::Http3(Box::new(tunnel)),
        CancellationToken::new(),
        &path,
    );
    tokio::pin!(pump);
    assert!(futures::poll!(&mut pump).is_pending());
    assert_eq!(path.generation(None), None);
    finish.send(Ok(())).unwrap();
    let ActiveOutcome::Terminal(failure) = pump.await else {
        panic!("invalid initial settings must stop the tunnel");
    };
    assert_eq!(failure.code, TransportFailureCode::AddressAssignmentInvalid);
}

fn reconnect_failure(outcome: ActiveOutcome) -> TransportFailure {
    match outcome {
        ActiveOutcome::Reconnect(failure) => failure,
        _ => panic!("expected a reconnect outcome"),
    }
}

#[tokio::test(start_paused = true)]
async fn h3_shutdown_preserves_typed_failure_before_and_after_driver_completion() {
    for channel in CHANNELS {
        for already_finished in [false, true] {
            for error in [
                TransportError::PmtuRevalidationExhausted,
                TransportError::Http3("peer protocol error".to_owned()),
                TransportError::TunnelClosed,
                TransportError::Http3ConnectRejected(403),
                TransportError::EndpointPinMismatch,
                TransportError::InvalidIdentity,
                TransportError::SocketProtection("refused".to_owned()),
                TransportError::EndpointAssignmentChanged,
                TransportError::MalformedIpPacket,
                TransportError::UnderlyingNetworkChanged,
            ] {
                let expected = error.failure(Some(Transport::Http3), Some(AddressFamily::Ipv4));
                let (finish_tx, finish_rx) = oneshot::channel();
                let (closed_tx, closed_rx) = oneshot::channel();
                let tunnel = tunnel_with_closed_channel(channel, finish_rx, closed_tx);
                closed_rx.await.unwrap();
                let pump = pump_fixture(
                    MasqueTunnel::Http3(Box::new(tunnel)),
                    CancellationToken::new(),
                );
                tokio::pin!(pump);
                if already_finished {
                    finish_tx.send(Err(error)).unwrap();
                    tokio::task::yield_now().await;
                } else {
                    for _ in 0..4 {
                        assert!(
                            poll_fn(|cx| Poll::Ready(pump.as_mut().poll(cx)))
                                .await
                                .is_pending(),
                            "{channel:?} closure must wait for the authoritative driver result"
                        );
                    }
                    finish_tx.send(Err(error)).unwrap();
                }
                let failure = reconnect_failure(pump.await);
                assert_eq!(
                    failure, expected,
                    "channel={channel:?}, finished={already_finished}"
                );
                assert_eq!(
                    RecoveryDecision::for_failure(&failure),
                    RecoveryDecision::for_failure(&expected)
                );
            }
        }
    }
}

#[tokio::test(start_paused = true)]
async fn h3_clean_driver_exit_is_a_connection_close_not_a_control_rejection() {
    for channel in CHANNELS {
        let (finish_tx, finish_rx) = oneshot::channel();
        let (closed_tx, closed_rx) = oneshot::channel();
        let tunnel = tunnel_with_closed_channel(channel, finish_rx, closed_tx);
        closed_rx.await.unwrap();
        let pump = pump_fixture(
            MasqueTunnel::Http3(Box::new(tunnel)),
            CancellationToken::new(),
        );
        tokio::pin!(pump);
        assert!(
            poll_fn(|cx| Poll::Ready(pump.as_mut().poll(cx)))
                .await
                .is_pending()
        );
        finish_tx.send(Ok(())).unwrap();
        let failure = reconnect_failure(pump.await);
        assert_eq!(failure.code, TransportFailureCode::H3ConnectionClosed);
        assert!(failure.fallback_allowed);
    }
    let h2_path = runtime_path(Transport::Http2, AddressFamily::Ipv6);
    let failure = reconnect_failure(driver_shutdown_outcome(Ok(()), h2_path));
    assert_eq!(failure.code, TransportFailureCode::H2StreamClosed);
    assert_eq!(failure.transport, Some(Transport::Http2));
    assert_eq!(failure.address_family, Some(AddressFamily::Ipv6));
}

#[tokio::test(start_paused = true)]
async fn h3_shutdown_wait_is_cancellable_and_aborts_the_driver() {
    for channel in CHANNELS {
        let (mut finish_tx, finish_rx) = oneshot::channel();
        let (closed_tx, closed_rx) = oneshot::channel();
        let tunnel = tunnel_with_closed_channel(channel, finish_rx, closed_tx);
        closed_rx.await.unwrap();
        let cancellation = CancellationToken::new();
        let pump = pump_fixture(MasqueTunnel::Http3(Box::new(tunnel)), cancellation.clone());
        tokio::pin!(pump);
        assert!(
            poll_fn(|cx| Poll::Ready(pump.as_mut().poll(cx)))
                .await
                .is_pending()
        );
        cancellation.cancel();
        assert!(matches!(pump.await, ActiveOutcome::Shutdown));
        timeout(Duration::from_secs(1), finish_tx.closed())
            .await
            .unwrap();
    }
}

#[tokio::test(start_paused = true)]
async fn h3_shutdown_wait_has_a_non_fallback_timeout() {
    for channel in CHANNELS {
        let (mut finish_tx, finish_rx) = oneshot::channel();
        let (closed_tx, closed_rx) = oneshot::channel();
        let tunnel = tunnel_with_closed_channel(channel, finish_rx, closed_tx);
        closed_rx.await.unwrap();
        let pump = pump_fixture(
            MasqueTunnel::Http3(Box::new(tunnel)),
            CancellationToken::new(),
        );
        tokio::pin!(pump);
        for _ in 0..4 {
            assert!(
                poll_fn(|cx| Poll::Ready(pump.as_mut().poll(cx)))
                    .await
                    .is_pending()
            );
        }
        let before = Instant::now();
        tokio::time::advance(PACKET_SEND_TIMEOUT).await;
        let failure = reconnect_failure(pump.await);
        assert_eq!(before.elapsed(), PACKET_SEND_TIMEOUT);
        assert_eq!(failure.code, TransportFailureCode::PacketReceiveStalled);
        assert!(!failure.fallback_allowed);
        timeout(Duration::from_secs(1), finish_tx.closed())
            .await
            .unwrap();
    }
}
