use super::*;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering::SeqCst};

struct Peer(usize, Arc<AtomicUsize>, Arc<AtomicBool>);
#[async_trait::async_trait]
impl RaceConnection for Peer {
    async fn shutdown(self) {
        self.1.fetch_add(1, SeqCst);
    }
    fn is_alive(&self) -> bool {
        self.2.load(SeqCst)
    }
}

impl Target for Peer {
    async fn closed_error(self) -> TransportError {
        self.shutdown().await;
        TransportError::TunnelClosed
    }
}

fn peer(source: usize, closed: &Arc<AtomicUsize>) -> Peer {
    Peer(source, closed.clone(), Arc::new(AtomicBool::new(true)))
}

#[tokio::test(start_paused = true)]
async fn starts_all_sources_and_waits_for_late_success_to_close() {
    let start = Instant::now();
    let closed = Arc::<AtomicUsize>::default();
    let started = AtomicUsize::new(0);
    let winner = run(
        vec![0, 1, 2],
        Round::new(true, 0),
        |_| None,
        |source, cancel, _| {
            started.fetch_add(1, SeqCst);
            let connection = peer(source, &closed);
            Box::pin(async move {
                match source {
                    0 => {
                        tokio::time::sleep(Duration::from_secs(1)).await;
                        (None, Err(RegionError::WrongCountry.into()))
                    }
                    1 => {
                        cancel.cancelled().await;
                        tokio::time::sleep(Duration::from_secs(1)).await;
                        (Some(1), Ok(connection))
                    }
                    _ => {
                        tokio::time::sleep(Duration::from_secs(2)).await;
                        (None, Ok(connection))
                    }
                }
            })
        },
        std::future::pending(),
    )
    .await
    .unwrap();
    assert_eq!(winner.0, 2);
    assert_eq!(closed.load(SeqCst), 1);
    assert_eq!(started.load(SeqCst), 3);
    assert_eq!(start.elapsed(), Duration::from_secs(3));
    winner.shutdown().await;
    assert_eq!(closed.load(SeqCst), 2);
}

#[tokio::test(start_paused = true)]
async fn a_closed_first_target_does_not_cancel_the_healthy_sibling() {
    let closed = Arc::<AtomicUsize>::default();
    let winner = run(
        vec![0, 1],
        Round::new(true, 0),
        |_| None,
        |source, cancel, _| {
            let connection = peer(source, &closed);
            Box::pin(async move {
                if source == 0 {
                    connection.2.store(false, SeqCst);
                } else {
                    tokio::time::sleep(Duration::from_secs(1)).await;
                    assert!(!cancel.is_cancelled());
                }
                (None, Ok(connection))
            })
        },
        std::future::pending(),
    )
    .await
    .unwrap();
    assert_eq!(winner.0, 1);
    assert_eq!(closed.load(SeqCst), 1);
    winner.shutdown().await;
}

#[tokio::test(start_paused = true)]
async fn a_closed_only_target_can_use_its_remaining_retry() {
    let closed = Arc::<AtomicUsize>::default();
    let winner = run(
        vec![0],
        Round::new(true, 0),
        |_| Some(ROUND_LIMIT),
        |attempt, _, _| {
            let connection = peer(attempt, &closed);
            Box::pin(async move {
                connection.2.store(attempt > 0, SeqCst);
                (Some(attempt + 1), Ok(connection))
            })
        },
        std::future::pending(),
    )
    .await
    .unwrap();
    assert_eq!(winner.0, 1);
    assert_eq!(closed.load(SeqCst), 1);
    winner.shutdown().await;
}

#[tokio::test(start_paused = true)]
async fn target_authentication_failure_during_cleanup_takes_priority_over_a_sibling_pin() {
    for late in [false, true] {
        check_driver_denial(late).await;
    }
}

async fn check_driver_denial(late: bool) {
    use crate::h3::regression_tests::{ClosedTestChannel, tunnel_with_closed_channel};
    use tokio::sync::oneshot;

    let (finish, finished) = oneshot::channel();
    let (closed, closing) = oneshot::channel();
    let tunnel = tunnel_with_closed_channel(ClosedTestChannel::All, finished, closed);
    closing.await.unwrap();
    let mut target = Some(Admitted {
        connection: (MasqueTunnel::Http3(Box::new(tunnel)), AddressFamily::Ipv4),
        source: "tor",
        helper: None,
    });
    let mut finish = Some(finish);
    let result = run(
        vec![0, 1],
        Round::new(true, 0),
        |_| None,
        |source, cancel, _| {
            let result = if source == usize::from(late) {
                Ok(target.take().unwrap())
            } else {
                Err(TransportError::EndpointPinMismatch)
            };
            if source == 0 {
                return Box::pin(async move { (None, result) });
            }
            let finish = finish.take().unwrap();
            Box::pin(async move {
                cancel.cancelled().await;
                finish
                    .send(Err(TransportError::Http3ConnectRejected(403)))
                    .unwrap();
                tokio::time::sleep(Duration::from_secs(1)).await;
                (None, result)
            })
        },
        std::future::pending(),
    )
    .await;
    let Err(TransportError::Http3ConnectRejected(status)) = result else {
        panic!("the driver's rejection must veto the pin refresh");
    };
    assert_eq!(status, 403);
}

#[tokio::test(start_paused = true)]
async fn same_poll_tie_follows_source_order_and_closes_all_other_connections() {
    let closed = Arc::<AtomicUsize>::default();
    let winner = run(
        vec![0, 1, 2],
        Round::new(true, 0),
        |_| None,
        |source, _, _| {
            let connection = peer(source, &closed);
            Box::pin(async move { (None, Ok(connection)) })
        },
        std::future::pending(),
    )
    .await
    .unwrap();
    assert_eq!(winner.0, 0);
    assert_eq!(closed.load(SeqCst), 2);
}

#[tokio::test(start_paused = true)]
async fn one_deadline_and_five_candidates_even_with_replacements() {
    for n in 1..=3 {
        let started = AtomicUsize::new(0);
        let start = Instant::now();
        let result = run(
            (0..n).collect(),
            Round::new(true, 0),
            |_| None,
            |source, cancel, _| {
                started.fetch_add(1, SeqCst);
                Box::pin(async move {
                    cancel.cancelled().await;
                    (
                        Some(source),
                        Err::<Peer, _>(RegionError::HelperUnavailable.into()),
                    )
                })
            },
            std::future::pending(),
        )
        .await;
        assert!(matches!(
            result,
            Err(TransportError::ExitRegion(RegionError::Timeout))
        ));
        assert_eq!(started.load(SeqCst), if n == 1 { 3 } else { 5 });
        assert!(start.elapsed() <= ROUND_LIMIT);
    }
}

#[tokio::test(start_paused = true)]
async fn cleanup_failure_pin_or_lost_generation_can_veto_a_winner() {
    for event in 0..6 {
        let closed = Arc::<AtomicUsize>::default();
        let alive = Arc::new(AtomicBool::new(true));
        let interrupt = async {
            if event == 2 {
                tokio::time::sleep(Duration::from_secs(1)).await;
                TransportError::UnderlyingNetworkChanged
            } else {
                std::future::pending().await
            }
        };
        let result = run(
            vec![0, 1],
            Round::new(true, 0),
            |_| None,
            |source, cancel, _| {
                let alive = alive.clone();
                let closed = closed.clone();
                Box::pin(async move {
                    if source == 0 {
                        return (None, Ok(Peer(source, closed, alive)));
                    }
                    cancel.cancelled().await;
                    tokio::time::sleep(Duration::from_secs(2)).await;
                    (
                        None,
                        Err(match event {
                            0 => RegionError::Cleanup.into(),
                            1 => TransportError::EndpointPinMismatch,
                            2 => TransportError::TunnelClosed,
                            3 => TransportError::SocketProtection("denied".into()),
                            4 => TransportError::Http3ConnectRejected(403),
                            _ => {
                                alive.store(false, SeqCst);
                                TransportError::TunnelClosed
                            }
                        }),
                    )
                })
            },
            interrupt,
        )
        .await;
        assert!(result.is_err());
        assert_eq!(closed.load(SeqCst), 1);
    }
}

#[tokio::test(start_paused = true)]
async fn stale_generation_invalidates_pin_evidence_in_either_completion_order() {
    for stale_first in [false, true] {
        let result = run(
            vec![true, false],
            Round::new(true, 0),
            |_| None,
            |stale, cancel, _| {
                Box::pin(async move {
                    if stale != stale_first {
                        cancel.cancelled().await;
                    }
                    let error = if stale {
                        TransportError::UnderlyingNetworkChanged
                    } else {
                        TransportError::EndpointPinMismatch
                    };
                    (None, Err::<Peer, _>(error))
                })
            },
            std::future::pending(),
        )
        .await;
        assert!(matches!(
            result,
            Err(TransportError::UnderlyingNetworkChanged)
        ));
    }
}

#[tokio::test(start_paused = true)]
async fn late_pin_rejection_cannot_trigger_refresh_after_cleanup_or_authentication_failure() {
    for denial in [
        TransportError::ExitRegion(RegionError::Cleanup),
        TransportError::Http3ConnectRejected(403),
        TransportError::SocketProtection("denied".into()),
    ] {
        let result = run(
            vec![Some(denial), None],
            Round::new(true, 0),
            |_| None,
            |denial, cancel, _| {
                Box::pin(async move {
                    if let Some(error) = denial {
                        return (None, Err::<Peer, _>(error));
                    }
                    cancel.cancelled().await;
                    (None, Err(TransportError::EndpointPinMismatch))
                })
            },
            std::future::pending(),
        )
        .await;
        assert!(matches!(
            result,
            Err(TransportError::ExitRegion(RegionError::Cleanup)
                | TransportError::Http3ConnectRejected(403)
                | TransportError::SocketProtection(_))
        ));
    }
}

#[tokio::test(start_paused = true)]
async fn slow_source_can_receive_the_full_round_budget() {
    let start = Instant::now();
    let deadlines = Arc::new(std::sync::Mutex::new(Vec::new()));
    let recorded = deadlines.clone();
    let result = run(
        vec![false, true],
        Round::new(true, 0),
        |slow| slow.then_some(ROUND_LIMIT),
        |_, _, deadline| {
            recorded
                .lock()
                .unwrap()
                .push(deadline.saturating_duration_since(start));
            Box::pin(async { (None, Err::<Peer, _>(RegionError::HelperUnavailable.into())) })
        },
        std::future::pending(),
    )
    .await;
    assert!(result.is_err());
    let mut observed = deadlines.lock().unwrap().clone();
    observed.sort();
    assert_eq!(observed, vec![Duration::from_secs(40), ROUND_LIMIT]);
}
