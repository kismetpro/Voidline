//! Sliding candidate admission across carriers. A slow candidate never holds
//! the next candidate behind an entire batch, and waiting consumes no deadline.
use super::*;
use std::collections::{HashMap, VecDeque};
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use tokio::time::Instant;
use voidline_core::{EndpointPool, Profile, Transport, recovery};

struct Cancellations(HashMap<u64, CancellationToken>);

impl Drop for Cancellations {
    fn drop(&mut self) {
        for token in self.0.values() {
            token.cancel();
        }
    }
}

pub(crate) struct RaceScope {
    pub slots: Arc<tokio::sync::Semaphore>,
    pub cancellation: CancellationToken,
    pub region_policy: Option<RacePolicy>,
}

// Each H3 cycle and each group of H2 addresses gives its preferred family
// a head start. A sliding replacement belongs to its own group, so it cannot
// keep an earlier group's alternate addresses waiting after a fast failure.
struct FamilyStart {
    remaining: AtomicUsize,
    alternate: CancellationToken,
}

struct ScheduledTarget {
    target: RaceTarget,
    start: Arc<FamilyStart>,
}

fn stagger(batch: &[RaceTarget]) -> impl Iterator<Item = ScheduledTarget> {
    let remaining = batch.iter().filter(|target| target.delay.is_zero()).count();
    let start = Arc::new(FamilyStart {
        remaining: AtomicUsize::new(remaining),
        alternate: CancellationToken::new(),
    });
    if remaining == 0 {
        start.alternate.cancel();
    }
    batch.iter().copied().map(move |target| ScheduledTarget {
        target,
        start: start.clone(),
    })
}

pub(crate) async fn race_automatic<T, F, Fut>(
    profile: Profile,
    pool: EndpointPool,
    protector: Arc<dyn crate::socket::SocketProtector>,
    mut scope: RaceScope,
    connect: F,
) -> Result<T, TransportError>
where
    T: RaceConnection,
    F: Fn(Transport, SocketAddr, CancellationToken) -> Fut + Clone + Send + 'static,
    Fut: Future<Output = Result<T, TransportError>> + Send + 'static,
{
    scope.cancellation = scope.cancellation.child_token();
    let mut owner = RaceOwner {
        cancellation: scope.cancellation.clone(),
        task: Some(tokio::spawn(run(profile, pool, protector, scope, connect))),
    };
    let result = owner
        .task
        .as_mut()
        .expect("race owner")
        .await
        .map_err(|error| TransportError::Driver(error.to_string()))?;
    owner.task.take();
    result
}

fn targets(
    profile: &Profile,
    mut policy: AutomaticEndpointPolicy,
    protector: &dyn crate::socket::SocketProtector,
) -> Result<(Vec<RaceTarget>, VecDeque<ScheduledTarget>), TransportError> {
    // One link observation per enabled family avoids a platform call for
    // every address. Socket authorization still checks each exact target.
    let (v4, v6) = policy.representative_pair();
    policy.ipv4 = policy.ipv4 && protector.endpoint_family_available(v4) != Some(false);
    policy.ipv6 = policy.ipv6 && protector.endpoint_family_available(v6) != Some(false);
    let allowed = |endpoint: &SocketAddr| !excludes_dns_server(profile, *endpoint);
    let h3 = if policy.udp {
        h3_targets(policy, profile.ip_policy)
            .into_iter()
            .filter(|target| allowed(&target.endpoint))
            .collect()
    } else {
        Vec::new()
    };
    let mut h2 = VecDeque::new();
    if policy.tcp {
        let (mut v4, mut v6) = h2_candidates(policy)?;
        v4.retain(allowed);
        v6.retain(allowed);
        let (mut preferred, mut alternate) =
            if matches!(profile.ip_policy, IpPolicy::PreferIpv4 | IpPolicy::Ipv4Only) {
                (v4, v6)
            } else {
                (v6, v4)
            };
        while !preferred.is_empty() || !alternate.is_empty() {
            h2.extend(stagger(&next_h2_batch(&mut preferred, &mut alternate)));
        }
    }
    Ok((h3, h2))
}

async fn run<T, F, Fut>(
    profile: Profile,
    pool: EndpointPool,
    protector: Arc<dyn crate::socket::SocketProtector>,
    RaceScope {
        slots,
        cancellation,
        region_policy,
    }: RaceScope,
    connect: F,
) -> Result<T, TransportError>
where
    T: RaceConnection,
    F: Fn(Transport, SocketAddr, CancellationToken) -> Fut + Clone + Send + 'static,
    Fut: Future<Output = Result<T, TransportError>> + Send + 'static,
{
    if cancellation.is_cancelled() {
        return Err(TransportError::TunnelClosed);
    }
    let generation = protector.network_generation();
    let policy = AutomaticEndpointPolicy::for_profile(&profile, pool);
    let (h3_targets, mut h2) = targets(&profile, policy, protector.as_ref())?;
    let mut h3: VecDeque<_> = stagger(&h3_targets).collect();
    let mut h3_restart = None;
    let h2_start = Instant::now() + recovery::TRANSPORT_RACE_DELAY;
    let mut in_flight = [0usize; 2];
    let mut next_carrier = 0usize;
    let mut next_id = 0u64;
    let mut tasks = JoinSet::new();
    let mut cancellations = Cancellations(HashMap::new());
    let mut failures = CandidateFailures::default();
    // Reject each mismatched peer. Only the Tor helper and ordinary Auto
    // permit a different, independently authenticated endpoint to win.
    let mut record = |error| {
        if region_policy == Some(RacePolicy::Strict)
            && matches!(error, TransportError::EndpointPinMismatch)
        {
            Err(error)
        } else {
            failures.record(error)
        }
    };
    let mut terminal = None;
    let mut winner = None;

    loop {
        if cancellation.is_cancelled() {
            terminal = Some(TransportError::TunnelClosed);
            break;
        }
        if protector.network_generation() != generation {
            terminal = Some(TransportError::UnderlyingNetworkChanged);
            break;
        }
        // The last H2 failure can arrive during a later H3 cycle. Finish
        // that cycle within its own timeout before declaring exhaustion.
        let h3_idle = h3.is_empty() && in_flight[0] == 0;
        if h3_idle && h2.is_empty() && in_flight[1] == 0 {
            break;
        }
        // Admission and timer selection must use the same instant. Otherwise
        // a deadline crossed between them can disappear from both checks.
        let now = Instant::now();
        let h2_ready = h3_idle || now >= h2_start;
        if h3_idle && !h3_targets.is_empty() {
            let restart = h3_restart.get_or_insert(now + recovery::RETRY_INTERVAL);
            if now >= *restart {
                h3.extend(stagger(&h3_targets));
                h3_restart = None;
            }
        }
        while tasks.len() < recovery::AUTOMATIC_CANDIDATE_LIMIT {
            let ready = [
                !h3.is_empty() && in_flight[0] < recovery::H3_CANDIDATE_LIMIT,
                !h2.is_empty() && h2_ready && in_flight[1] < recovery::H2_CANDIDATE_LIMIT,
            ];
            let lane = if ready[next_carrier] {
                next_carrier
            } else if ready[1 - next_carrier] {
                1 - next_carrier
            } else {
                break;
            };
            next_carrier = 1 - lane;
            let ScheduledTarget { target, start } = if lane == 0 {
                h3.pop_front()
            } else {
                h2.pop_front()
            }
            .expect("ready lane");
            let transport = if lane == 0 {
                Transport::Http3
            } else {
                Transport::Http2
            };
            // A successful candidate keeps this token for the lifetime of its
            // H3 actor. The registry cancels pending candidates on every exit.
            // Removing the winner must detach it from the Smart startup round.
            let token = CancellationToken::new();
            let id = next_id;
            next_id = next_id.wrapping_add(1);
            cancellations.0.insert(id, token.clone());
            in_flight[lane] += 1;
            let connect = connect.clone();
            let slots = slots.clone();
            tasks.spawn(async move {
                if !target.delay.is_zero() {
                    tokio::select! {
                        biased;
                        _ = token.cancelled() => return (id, lane, Err(TransportError::TunnelClosed)),
                        _ = start.alternate.cancelled() => {},
                        _ = tokio::time::sleep(target.delay) => {},
                    }
                }
                let slot = tokio::select! {
                    biased;
                    _ = token.cancelled() => return (id, lane, Err(TransportError::TunnelClosed)),
                    slot = slots.acquire_owned() => slot.expect("intent slots remain open"),
                };
                let operation = connect(transport, target.endpoint, token.clone());
                tokio::pin!(operation);
                let limit = if lane == 0 { Duration::from_secs(8) } else { voidline_core::endpoints::AUTOMATIC_H2_BATCH_TIMEOUT };
                let result = tokio::select! {
                    biased;
                    result = &mut operation => check_candidate(result).await,
                    _ = token.cancelled() => {
                        match check_candidate(operation.await).await {
                            Ok(connection) => { connection.shutdown().await; Err(TransportError::TunnelClosed) },
                            Err(error) => Err(error),
                        }
                    },
                    _ = tokio::time::sleep(limit) => {
                        token.cancel();
                        match check_candidate(operation.await).await {
                            Ok(connection) => { connection.shutdown().await; Err(TransportError::ConnectTimeout) },
                            Err(error) if RacePolicy::Automatic.stops(&error) || matches!(error, TransportError::EndpointPinMismatch) => Err(error),
                            Err(_) => Err(TransportError::ConnectTimeout),
                        }
                    }
                };
                if target.delay.is_zero()
                    && let Err(error) = &result
                    && !region_policy.unwrap_or(RacePolicy::Automatic).stops(error)
                    && start.remaining.fetch_sub(1, Ordering::Relaxed) == 1
                {
                    start.alternate.cancel();
                }
                // A completed handshake still owns its socket and endpoint
                // authorization until it is selected or explicitly shut down.
                (id, lane, result.map(|connection| (connection, slot)))
            });
        }
        let fallback = (!h2_ready && !h2.is_empty()).then_some(h2_start);
        let wake = [fallback, h3_restart]
            .into_iter()
            .flatten()
            .filter(|at| *at > now)
            .min();
        tokio::select! {
            biased;
            _ = cancellation.cancelled() => { terminal = Some(TransportError::TunnelClosed); break; },
            _ = async { match wake { Some(at) => tokio::time::sleep_until(at).await, None => std::future::pending().await } } => {},
            joined = tasks.join_next(), if !tasks.is_empty() => {
                match joined {
                    Some(Ok((id, lane, result))) => {
                        cancellations.0.remove(&id);
                        in_flight[lane] -= 1;
                        // A completed task can sit in the join queue while its driver exits.
                        let error = match result {
                            Ok(pair) if pair.0.is_alive() => { winner = Some(pair); break; },
                            Ok((connection, _slot)) => connection.closed_error().await,
                            Err(error) => error,
                        };
                        // Leave time for authenticated refresh within the regional
                        // deadline. Keep current siblings and at most one more H2 batch.
                        if region_policy == Some(RacePolicy::Automatic)
                            && matches!(error, TransportError::EndpointPinMismatch)
                        {
                            h2.truncate(recovery::H2_CANDIDATE_LIMIT);
                        }
                        if let Err(error) = record(error) { terminal = Some(error); break; }
                    },
                    _ => { terminal = Some(TransportError::Netstack("endpoint candidate task failed".into())); break; },
                }
            },
        }
    }
    drop(cancellations);
    while let Some(joined) = tasks.join_next().await {
        let error = match joined {
            Ok((_, _, Ok((connection, _slot)))) => match check_candidate(Ok(connection)).await {
                Ok(connection) => {
                    connection.shutdown().await;
                    continue;
                }
                Err(error) => error,
            },
            Ok((_, _, Err(error))) => error,
            Err(_) => TransportError::Netstack("endpoint candidate task failed".into()),
        };
        if !matches!(error, TransportError::TunnelClosed)
            && let Err(error) = record(error)
        {
            retain_failure(&mut terminal, error);
        }
    }
    if let Some((connection, _slot)) = winner {
        match check_candidate(Ok(connection)).await {
            Ok(connection) if terminal.is_none() && !cancellation.is_cancelled() => {
                return finish_generation(Ok(connection), protector.as_ref(), generation).await;
            }
            Ok(connection) => connection.shutdown().await,
            Err(error) => {
                if let Err(error) = record(error) {
                    retain_failure(&mut terminal, error);
                }
            }
        }
    }
    // The supervisor also cancels this scope on handover. Keep any denial
    // collected while joining the candidates so it can still stop recovery.
    if cancellation.is_cancelled() && terminal.is_none() {
        terminal = Some(TransportError::TunnelClosed);
    }
    // Joining cancelled siblings can outlive the old physical path.
    let error = terminal.unwrap_or_else(|| failures.exhausted());
    finish_generation(Err(error), protector.as_ref(), generation).await
}

#[cfg(test)]
mod tests {
    use super::*;

    fn scope() -> RaceScope {
        RaceScope {
            cancellation: CancellationToken::new(),
            region_policy: None,
            slots: Arc::new(tokio::sync::Semaphore::new(
                recovery::AUTOMATIC_CANDIDATE_LIMIT,
            )),
        }
    }

    struct Connected;
    #[async_trait]
    impl RaceConnection for Connected {
        async fn shutdown(self) {}
        fn is_alive(&self) -> bool {
            true
        }
    }

    fn profile() -> Profile {
        Profile {
            transport: voidline_core::TransportPolicy::Auto,
            ip_policy: IpPolicy::Ipv4Only,
            ..Profile::default()
        }
    }

    #[tokio::test(start_paused = true)]
    async fn ordinary_cancellation_retires_waiting_candidates_without_scanning_the_pool() {
        let startup = CancellationToken::new();
        let slots = Arc::new(tokio::sync::Semaphore::new(1));
        let cancel = startup.clone();
        let calls = Arc::<AtomicUsize>::default();
        let observed = calls.clone();
        let result = race_automatic(
            profile(),
            EndpointPool::Free,
            crate::socket::noop_socket_protector(),
            RaceScope {
                cancellation: startup,
                slots: slots.clone(),
                ..scope()
            },
            move |_, _, token| {
                observed.fetch_add(1, Ordering::SeqCst);
                cancel.cancel();
                async move {
                    token.cancelled().await;
                    Err::<Connected, _>(TransportError::TunnelClosed)
                }
            },
        )
        .await;
        assert!(matches!(result, Err(TransportError::TunnelClosed)));
        assert_eq!(calls.load(Ordering::SeqCst), 1);
        assert_eq!(slots.available_permits(), 1);
    }

    #[tokio::test(start_paused = true)]
    async fn ordinary_dial_keeps_a_denial_during_cancellation_but_discards_a_stale_pin() {
        for denied in [false, true] {
            let startup = scope();
            let cancel = startup.cancellation.clone();
            let slots = startup.slots.clone();
            let result = race_automatic(
                profile(),
                EndpointPool::WarpPlus,
                crate::socket::noop_socket_protector(),
                startup,
                move |_, _, token| {
                    cancel.cancel();
                    async move {
                        token.cancelled().await;
                        Err::<Connected, _>(if denied {
                            TransportError::Http3ConnectRejected(403)
                        } else {
                            TransportError::EndpointPinMismatch
                        })
                    }
                },
            )
            .await;
            assert!(matches!(
                (denied, result),
                (true, Err(TransportError::Http3ConnectRejected(403)))
                    | (false, Err(TransportError::TunnelClosed))
            ));
            assert_eq!(
                slots.available_permits(),
                recovery::AUTOMATIC_CANDIDATE_LIMIT
            );
        }
    }

    #[tokio::test(start_paused = true)]
    async fn both_carriers_skip_the_family_delay_when_preferred_dials_fail_fast() {
        for transport in [
            voidline_core::TransportPolicy::Http2,
            voidline_core::TransportPolicy::Http3,
        ] {
            let started = Instant::now();
            let result = race_automatic(
                Profile {
                    transport,
                    ip_policy: IpPolicy::Auto,
                    ..profile()
                },
                EndpointPool::WarpPlus,
                crate::socket::noop_socket_protector(),
                scope(),
                |_, peer, _| async move {
                    if peer.is_ipv6() {
                        Err(TransportError::ConnectTimeout)
                    } else {
                        Ok(Connected)
                    }
                },
            )
            .await;
            assert!(result.is_ok());
            assert_eq!(started.elapsed(), Duration::ZERO);
        }
    }

    #[tokio::test(start_paused = true)]
    async fn h2_uses_available_family_immediately_and_fills_all_slots() {
        struct Ipv4Only(AtomicUsize);
        impl crate::socket::SocketProtector for Ipv4Only {
            fn protect(&self, _: crate::SocketHandle) -> Result<(), String> {
                unreachable!()
            }

            fn endpoint_family_available(&self, endpoint: SocketAddr) -> Option<bool> {
                self.0.fetch_add(1, Ordering::Relaxed);
                Some(endpoint.is_ipv4())
            }
        }

        let started = Instant::now();
        let count = Arc::<AtomicUsize>::default();
        let protector = Arc::new(Ipv4Only(AtomicUsize::new(0)));
        let result = race_automatic(
            Profile {
                transport: voidline_core::TransportPolicy::Http2,
                ip_policy: IpPolicy::Auto,
                ..profile()
            },
            EndpointPool::WarpPlus,
            protector.clone(),
            RaceScope {
                slots: Arc::new(tokio::sync::Semaphore::new(recovery::H2_CANDIDATE_LIMIT)),
                ..scope()
            },
            move |_, peer, cancel| {
                assert!(peer.is_ipv4());
                let n = count.fetch_add(1, Ordering::Relaxed) + 1;
                async move {
                    if n == recovery::H2_CANDIDATE_LIMIT {
                        return Ok(Connected);
                    }
                    cancel.cancelled().await;
                    Err(TransportError::TunnelClosed)
                }
            },
        )
        .await;
        assert!(result.is_ok());
        assert_eq!(started.elapsed(), Duration::ZERO);
        assert_eq!(protector.0.load(Ordering::Relaxed), 2);
    }

    #[tokio::test(start_paused = true)]
    async fn h2_starts_immediately_when_all_h3_candidates_reject_the_link_mtu() {
        let started = Instant::now();
        let result = race_automatic(
            profile(),
            EndpointPool::WarpPlus,
            crate::socket::noop_socket_protector(),
            scope(),
            move |transport, _, _| async move {
                if transport == Transport::Http3 {
                    Err(TransportError::Ipv6MinimumMtuUnavailable(1270))
                } else {
                    Ok(Connected)
                }
            },
        )
        .await;
        assert!(result.is_ok());
        assert_eq!(started.elapsed(), Duration::ZERO);
    }

    #[tokio::test(start_paused = true)]
    async fn h2_exhaustion_keeps_an_in_flight_second_h3_cycle() {
        let start = Instant::now();
        let slow: SocketAddr = "162.159.199.2:443".parse().unwrap();
        let result = race_automatic(
            profile(),
            EndpointPool::WarpPlus,
            crate::socket::noop_socket_protector(),
            scope(),
            move |transport, endpoint, cancel| async move {
                if transport == Transport::Http3 && start.elapsed() >= recovery::RETRY_INTERVAL {
                    tokio::select! {
                        _ = cancel.cancelled() => return Err(TransportError::TunnelClosed),
                        _ = tokio::time::sleep(Duration::from_millis(500)) => return Ok(Connected),
                    }
                }
                // Keep one H2 request open long enough to admit a second
                // H3 cycle. Every H2 request fails before that cycle wins.
                if transport == Transport::Http2 && endpoint == slow {
                    tokio::time::sleep(Duration::from_millis(1100)).await;
                }
                Err(TransportError::ConnectTimeout)
            },
        )
        .await;
        assert!(result.is_ok());
        assert_eq!(start.elapsed(), Duration::from_millis(1500));
    }

    #[tokio::test(start_paused = true)]
    async fn undersized_loser_cleanup_keeps_the_usable_h3_winner() {
        let mut selected = profile();
        selected.transport = voidline_core::TransportPolicy::Http3;
        let started = Arc::new(AtomicUsize::new(0));
        let result = race_automatic(
            selected,
            EndpointPool::WarpPlus,
            crate::socket::noop_socket_protector(),
            scope(),
            move |_, _, cancellation| {
                let started = started.clone();
                async move {
                    if started.fetch_add(1, Ordering::SeqCst) == 0 {
                        cancellation.cancelled().await;
                        Err(TransportError::Ipv6MinimumMtuUnavailable(1270))
                    } else {
                        Ok(Connected)
                    }
                }
            },
        )
        .await;
        assert!(result.is_ok());
    }

    #[tokio::test(start_paused = true)]
    async fn h2_starts_after_250ms_while_h3_is_blackholed() {
        let started = Instant::now();
        let h3 = Arc::new(AtomicUsize::new(0));
        let seen = h3.clone();
        let result = race_automatic(
            profile(),
            EndpointPool::WarpPlus,
            crate::socket::noop_socket_protector(),
            scope(),
            move |transport, _, cancel| {
                let seen = seen.clone();
                async move {
                    if transport == Transport::Http3 {
                        seen.fetch_add(1, Ordering::Relaxed);
                        cancel.cancelled().await;
                        Err(TransportError::TunnelClosed)
                    } else {
                        assert_eq!(started.elapsed(), Duration::from_millis(250));
                        Ok(Connected)
                    }
                }
            },
        )
        .await;
        assert!(result.is_ok());
        assert_eq!(h3.load(Ordering::Relaxed), 2);
        assert_eq!(started.elapsed(), Duration::from_millis(250));
    }

    #[tokio::test(start_paused = true)]
    async fn carrier_limits_share_fourteen_slots_until_cleanup_completes() {
        let active = Arc::new([
            AtomicUsize::new(0),
            AtomicUsize::new(0),
            AtomicUsize::new(0),
        ]);
        let peak = Arc::new(AtomicUsize::new(0));
        let mut policy = profile();
        policy.ip_policy = IpPolicy::Auto;
        let total = active.clone();
        let maximum = peak.clone();
        let result = race_automatic(
            policy,
            EndpointPool::Free,
            crate::socket::noop_socket_protector(),
            scope(),
            move |transport, _, cancel| {
                let active = total.clone();
                let peak = maximum.clone();
                async move {
                    let lane = if transport == Transport::Http3 { 0 } else { 1 };
                    let lane_count = active[lane].fetch_add(1, Ordering::SeqCst) + 1;
                    let count = active[2].fetch_add(1, Ordering::SeqCst) + 1;
                    peak.fetch_max(count, Ordering::Relaxed);
                    assert!(count <= 14);
                    assert!(lane_count <= if lane == 0 { 8 } else { 10 });
                    let success = tokio::select! {
                        biased;
                        _ = cancel.cancelled() => false,
                        _ = tokio::time::sleep(Duration::from_millis(500)), if lane == 1 => true,
                    };
                    tokio::time::sleep(Duration::from_millis(50)).await;
                    active[lane].fetch_sub(1, Ordering::SeqCst);
                    active[2].fetch_sub(1, Ordering::SeqCst);
                    if success {
                        Ok(Connected)
                    } else {
                        Err(TransportError::TunnelClosed)
                    }
                }
            },
        )
        .await;
        assert!(result.is_ok());
        assert_eq!(peak.load(Ordering::Relaxed), 14);
        assert_eq!(active[2].load(Ordering::SeqCst), 0);
    }

    #[tokio::test(start_paused = true)]
    async fn successful_losers_retain_their_slot_until_socket_cleanup() {
        struct Authorized {
            slots: Arc<tokio::sync::Semaphore>,
            closed: Arc<AtomicUsize>,
        }
        #[async_trait]
        impl RaceConnection for Authorized {
            async fn shutdown(self) {
                assert!(self.slots.available_permits() < recovery::AUTOMATIC_CANDIDATE_LIMIT);
                self.closed.fetch_add(1, Ordering::SeqCst);
            }
            fn is_alive(&self) -> bool {
                true
            }
        }
        let slots = Arc::new(tokio::sync::Semaphore::new(
            recovery::AUTOMATIC_CANDIDATE_LIMIT,
        ));
        let closed = Arc::new(AtomicUsize::new(0));
        let barrier = Arc::new(tokio::sync::Barrier::new(2));
        let mut profile = profile();
        profile.transport = voidline_core::TransportPolicy::Http3;
        let observed_slots = slots.clone();
        let observed_closed = closed.clone();
        let result = race_automatic(
            profile,
            EndpointPool::WarpPlus,
            crate::socket::noop_socket_protector(),
            RaceScope {
                slots: slots.clone(),
                ..scope()
            },
            move |_, _, _| {
                let barrier = barrier.clone();
                let slots = observed_slots.clone();
                let closed = observed_closed.clone();
                async move {
                    barrier.wait().await;
                    Ok(Authorized { slots, closed })
                }
            },
        )
        .await;
        assert!(result.is_ok());
        assert_eq!(closed.load(Ordering::SeqCst), 1);
        assert_eq!(
            slots.available_permits(),
            recovery::AUTOMATIC_CANDIDATE_LIMIT
        );
    }

    #[tokio::test(start_paused = true)]
    async fn h2_traverses_every_eligible_address_without_restarting_the_queue() {
        let mut profile = profile();
        profile.transport = voidline_core::TransportPolicy::Http2;
        let addresses = Arc::new(std::sync::Mutex::new(HashSet::new()));
        let seen = addresses.clone();
        let result = race_automatic(
            profile,
            EndpointPool::WarpPlus,
            crate::socket::noop_socket_protector(),
            scope(),
            move |transport, endpoint, _| {
                let seen = seen.clone();
                async move {
                    assert_eq!(transport, Transport::Http2);
                    let mut seen = seen.lock().unwrap();
                    assert!(
                        seen.insert(endpoint),
                        "a failed candidate was repeated in the same round"
                    );
                    if seen.len() == 255 {
                        Ok(Connected)
                    } else {
                        Err(TransportError::ConnectTimeout)
                    }
                }
            },
        )
        .await;
        assert!(result.is_ok());
        let addresses = addresses.lock().unwrap();
        assert_eq!(addresses.len(), 255);
        assert!(!addresses.contains(&"162.159.199.1:443".parse().unwrap()));
    }

    #[tokio::test(start_paused = true)]
    async fn candidate_pin_failure_does_not_prevent_an_authenticated_other_carrier() {
        let result = race_automatic(
            profile(),
            EndpointPool::WarpPlus,
            crate::socket::noop_socket_protector(),
            scope(),
            |transport, _, _| async move {
                if transport == Transport::Http3 {
                    Err(TransportError::EndpointPinMismatch)
                } else {
                    Ok(Connected)
                }
            },
        )
        .await;
        assert!(result.is_ok());
    }

    #[tokio::test(start_paused = true)]
    async fn terminal_authentication_cancels_the_entire_race() {
        let result = race_automatic(
            profile(),
            EndpointPool::WarpPlus,
            crate::socket::noop_socket_protector(),
            scope(),
            |_, _, _| async { Err::<Connected, _>(TransportError::Http3ConnectRejected(403)) },
        )
        .await;
        assert!(matches!(
            result,
            Err(TransportError::Http3ConnectRejected(403))
        ));
    }

    #[tokio::test(start_paused = true)]
    async fn stale_rejection_during_automatic_cleanup_preserves_only_terminal_denials() {
        struct Network(std::sync::atomic::AtomicU64);
        impl crate::SocketProtector for Network {
            fn protect(&self, _: crate::SocketHandle) -> Result<(), String> {
                panic!("scripted candidates do not open sockets")
            }
            fn network_generation(&self) -> Option<u64> {
                Some(self.0.load(Ordering::SeqCst))
            }
        }
        for denied in [false, true] {
            let network = Arc::new(Network(1.into()));
            let first = Arc::<AtomicUsize>::default();
            let result = race_automatic(
                profile(),
                EndpointPool::WarpPlus,
                network.clone(),
                RaceScope {
                    region_policy: Some(RacePolicy::Strict),
                    ..scope()
                },
                move |_, _, token| {
                    let network = network.clone();
                    let first = first.clone();
                    async move {
                        if first.fetch_add(1, Ordering::SeqCst) == 0 {
                            token.cancelled().await;
                            network.0.store(2, Ordering::SeqCst);
                            return Err::<Connected, _>(TransportError::TunnelClosed);
                        }
                        Err(if denied {
                            TransportError::Http3ConnectRejected(403)
                        } else {
                            TransportError::EndpointPinMismatch
                        })
                    }
                },
            )
            .await;
            assert!(matches!(
                (denied, result),
                (false, Err(TransportError::UnderlyingNetworkChanged))
                    | (true, Err(TransportError::Http3ConnectRejected(403)))
            ));
        }
    }

    #[tokio::test(start_paused = true)]
    async fn terminal_error_returned_during_loser_cleanup_overrides_a_winner() {
        struct Tracked(Arc<AtomicUsize>);
        #[async_trait]
        impl RaceConnection for Tracked {
            async fn shutdown(self) {
                self.0.fetch_add(1, Ordering::SeqCst);
            }
            fn is_alive(&self) -> bool {
                true
            }
        }
        let started = Arc::new(AtomicUsize::new(0));
        let closed = Arc::new(AtomicUsize::new(0));
        let observed = closed.clone();
        let result = race_automatic(
            profile(),
            EndpointPool::WarpPlus,
            crate::socket::noop_socket_protector(),
            scope(),
            move |_, _, cancel| {
                let started = started.clone();
                let closed = observed.clone();
                async move {
                    if started.fetch_add(1, Ordering::SeqCst) == 0 {
                        cancel.cancelled().await;
                        tokio::time::sleep(Duration::from_millis(50)).await;
                        Err(TransportError::Http3ConnectRejected(403))
                    } else {
                        Ok(Tracked(closed))
                    }
                }
            },
        )
        .await;
        assert!(matches!(
            result,
            Err(TransportError::Http3ConnectRejected(403))
        ));
        assert_eq!(closed.load(Ordering::SeqCst), 1);
    }

    #[tokio::test(start_paused = true)]
    async fn finishing_smart_startup_does_not_cancel_the_winning_driver() {
        struct Driver(CancellationToken);
        #[async_trait]
        impl RaceConnection for Driver {
            async fn shutdown(self) {
                self.0.cancel();
            }
            fn is_alive(&self) -> bool {
                !self.0.is_cancelled()
            }
        }
        let region = CancellationToken::new();
        let winner = race_automatic(
            Profile {
                transport: voidline_core::TransportPolicy::Http3,
                ..profile()
            },
            EndpointPool::Free,
            crate::socket::noop_socket_protector(),
            RaceScope {
                cancellation: region.clone(),
                region_policy: Some(RacePolicy::Strict),
                slots: Arc::new(tokio::sync::Semaphore::new(4)),
            },
            |_, _, cancel| async move { Ok(Driver(cancel.child_token())) },
        )
        .await
        .unwrap();
        region.cancel();
        tokio::task::yield_now().await;
        assert!(winner.is_alive());
        let lifetime = winner.0.clone();
        winner.shutdown().await;
        assert!(lifetime.is_cancelled());
    }

    #[tokio::test(start_paused = true)]
    async fn tor_keeps_only_a_verified_sibling_even_when_rejection_arrives_during_cleanup() {
        for (late, protection) in [(false, false), (true, false), (true, true)] {
            let first = Arc::new(AtomicUsize::new(0));
            let result = race_automatic(
                Profile {
                    transport: voidline_core::TransportPolicy::Http3,
                    ..profile()
                },
                EndpointPool::WarpPlus,
                crate::socket::noop_socket_protector(),
                RaceScope {
                    region_policy: Some(RacePolicy::Automatic),
                    slots: Arc::new(tokio::sync::Semaphore::new(2)),
                    ..scope()
                },
                move |_, _, cancel| {
                    let n = first.fetch_add(1, Ordering::SeqCst);
                    async move {
                        if n == 0 {
                            if late {
                                cancel.cancelled().await;
                            }
                            if protection {
                                return Err(TransportError::SocketProtection("denied".into()));
                            }
                            Err(TransportError::EndpointPinMismatch)
                        } else {
                            tokio::task::yield_now().await;
                            Ok(Connected)
                        }
                    }
                },
            )
            .await;
            if protection {
                assert!(matches!(result, Err(TransportError::SocketProtection(_))));
            } else {
                assert!(result.is_ok());
            }
        }
    }

    #[tokio::test(start_paused = true)]
    async fn tor_pin_exhaustion_preserves_refresh_evidence_without_scanning_the_pool() {
        let calls = Arc::new(AtomicUsize::new(0));
        let count = calls.clone();
        let result = race_automatic(
            profile(),
            EndpointPool::WarpPlus,
            crate::socket::noop_socket_protector(),
            RaceScope {
                region_policy: Some(RacePolicy::Automatic),
                ..scope()
            },
            move |transport, _, _| {
                count.fetch_add(1, Ordering::SeqCst);
                async move {
                    Err::<Connected, _>(match transport {
                        Transport::Http3 => TransportError::EndpointPinMismatch,
                        Transport::Http2 => TransportError::ConnectTimeout,
                    })
                }
            },
        )
        .await;
        assert!(matches!(result, Err(TransportError::EndpointPinMismatch)));
        assert_eq!(
            calls.load(Ordering::SeqCst),
            2 + recovery::H2_CANDIDATE_LIMIT
        );
    }

    #[tokio::test(start_paused = true)]
    async fn smart_rejects_pin_failure_even_during_endpoint_cancellation() {
        for cancel_first in [false, true] {
            let region = CancellationToken::new();
            let first = Arc::<AtomicUsize>::default();
            let result = race_automatic(
                Profile {
                    transport: voidline_core::TransportPolicy::Http3,
                    ..profile()
                },
                EndpointPool::WarpPlus,
                crate::socket::noop_socket_protector(),
                RaceScope {
                    cancellation: region.clone(),
                    region_policy: Some(RacePolicy::Strict),
                    ..scope()
                },
                move |_, _, cancel| {
                    let region = region.clone();
                    let n = first.fetch_add(1, Ordering::SeqCst);
                    async move {
                        if n == 0 {
                            if cancel_first {
                                region.cancel();
                                cancel.cancelled().await;
                            }
                            Err(TransportError::EndpointPinMismatch)
                        } else {
                            tokio::task::yield_now().await;
                            Ok(Connected)
                        }
                    }
                },
            )
            .await;
            assert!(matches!(result, Err(TransportError::EndpointPinMismatch)));
        }
    }

    #[tokio::test(start_paused = true)]
    async fn mixed_exhaustion_retains_pin_evidence_and_terminal_identity_wins() {
        for terminal in [false, true] {
            let result = race_automatic(
                profile(),
                EndpointPool::WarpPlus,
                crate::socket::noop_socket_protector(),
                scope(),
                move |transport, _, _| async move {
                    Err::<Connected, _>(if transport == Transport::Http3 {
                        TransportError::EndpointPinMismatch
                    } else if terminal {
                        TransportError::InvalidIdentity
                    } else {
                        TransportError::ConnectTimeout
                    })
                },
            )
            .await;
            assert!(matches!(
                (terminal, result),
                (true, Err(TransportError::InvalidIdentity))
                    | (false, Err(TransportError::EndpointPinMismatch))
            ));
        }
    }
}
