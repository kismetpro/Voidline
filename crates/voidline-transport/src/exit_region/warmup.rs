//! Application-owned Tor helper. Only the bootstrap and its private WARP
//! transport outlive an admission. The H2 carrier and migrating H3 socket
//! always belong to the individual attempt.
use super::{RegionError, private_profile};
use crate::tor_exit::{TOR_BOOTSTRAP_TIMEOUT, TorSession};
use crate::{
    ConnectionTelemetry, GeoDirectPolicy, MasqueRuntime, MasqueTlsIdentity, RuntimeHealth,
    SocketProtector, TransportError,
};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::sync::watch;
use tokio::time::Instant;
use tokio_util::sync::{CancellationToken, DropGuard};
use voidline_core::Profile;

#[derive(Default)]
pub struct TorWarmup {
    worker: Mutex<Option<Worker>>,
}

struct Worker {
    owner: Owner,
    profile: Profile,
    identity: MasqueTlsIdentity,
    state: watch::Receiver<State>,
    cancel: DropGuard,
    task: tokio::task::JoinHandle<()>,
}

// Android's VPN runtime can be destroyed independently of the application
// service. A pin refresh must use the original worker's runtime and sockets.
#[derive(Clone)]
struct Owner {
    runtime: tokio::runtime::Handle,
    cache: PathBuf,
    protector: Arc<dyn SocketProtector>,
}

impl Owner {
    fn new(cache_dir: &Path, protector: Arc<dyn SocketProtector>) -> Self {
        Self {
            runtime: tokio::runtime::Handle::current(),
            // The on-demand fallback uses a separate Arti directory lock.
            cache: cache_dir.join("tor-region"),
            protector,
        }
    }

    fn spawn(
        self,
        profile: Profile,
        identity: &MasqueTlsIdentity,
        previous: Option<Worker>,
    ) -> Worker {
        let identity = identity
            .on_route(None)
            .with_fingerprint(profile.tls_fingerprint);
        let cancel = CancellationToken::new();
        let (tx, state) = watch::channel(State::Starting);
        let retiring = previous.map(Worker::retire);
        let worker = supervise(
            profile.clone(),
            identity.clone(),
            self.cache.clone(),
            self.protector.clone(),
            cancel.clone(),
            tx,
        );
        let task = self.runtime.spawn(async move {
            // Pin rotation and profile edits can replace us again while the
            // old sockets are closing. Keep the join even if already stopped.
            if let Some(task) = retiring {
                let _ = task.await;
            }
            worker.await;
        });
        Worker {
            owner: self,
            profile,
            identity,
            state,
            cancel: cancel.drop_guard(),
            task,
        }
    }
}

#[derive(Clone)]
enum State {
    Starting,
    Ready(Arc<TorSession>, watch::Receiver<RuntimeHealth>),
    Backoff,
}

impl Worker {
    fn retire(self) -> tokio::task::JoinHandle<()> {
        drop(self.cancel);
        self.task
    }

    fn matches(&self, profile: &Profile, identity: &MasqueTlsIdentity) -> bool {
        self.profile.id == profile.id
            && self.profile.endpoint == profile.endpoint
            && voidline_core::endpoint_subscriptions::same_subscription_target(
                self.profile.subscription_endpoint.as_ref(),
                profile.subscription_endpoint.as_ref(),
            )
            && self.profile.transport == profile.transport
            && self.profile.tls_fingerprint == profile.tls_fingerprint
            && self.profile.ip_policy == profile.ip_policy
            && self.profile.congestion_control == profile.congestion_control
            && self.profile.dns_servers == profile.dns_servers
            && self.profile.warp_dns == profile.warp_dns
            && self.identity.same_enrollment(identity)
            && !self.task.is_finished()
    }
}

impl MasqueTlsIdentity {
    /// Only replace the worker that was using the previous enrollment. A
    /// late refresh cannot enable warmup or revert a newer account or target.
    pub(crate) fn refresh_tor_warmup(&self, profile: &Profile, next: &Self) {
        let Some(super::RegionRoute::Selection(intent)) = self.region.as_deref() else {
            return;
        };
        let Some(warmup) = intent.warmup.as_ref().and_then(std::sync::Weak::upgrade) else {
            return;
        };
        if !self.only_pin_changed(next) {
            return;
        }
        let mut slot = warmup
            .worker
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        if let Some(worker) = slot.as_ref().filter(|w| w.matches(profile, self)) {
            let owner = worker.owner.clone();
            let private = worker.profile.clone();
            *slot = Some(owner.spawn(private, next, slot.take()));
        }
    }
}

impl TorWarmup {
    /// Schedule work on the application's runtime, never the VPN connection's.
    /// Replaying the command after changing only the exit is a no-op.
    pub fn start(
        &self,
        profile: &Profile,
        identity: MasqueTlsIdentity,
        cache_dir: &Path,
        protector: Arc<dyn SocketProtector>,
    ) {
        let mut worker = self
            .worker
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        if worker
            .as_ref()
            .is_some_and(|w| w.matches(profile, &identity))
        {
            return;
        }
        let mut private = private_profile(profile);
        private.masque_connections = 1;
        *worker = Some(Owner::new(cache_dir, protector).spawn(private, &identity, worker.take()));
    }

    /// Synchronously signal service destruction when the caller cannot join.
    pub fn cancel(&self) {
        self.worker
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .take();
    }

    pub async fn stop(&self) {
        let worker = self
            .worker
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .take();
        if let Some(worker) = worker {
            let _ = worker.retire().await;
        }
    }

    pub(super) async fn session(
        &self,
        profile: &Profile,
        identity: &MasqueTlsIdentity,
        cancel: &CancellationToken,
        deadline: Instant,
    ) -> Result<Option<Arc<TorSession>>, TransportError> {
        let state = self
            .worker
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .as_ref()
            .filter(|w| w.matches(profile, identity))
            .map(|w| (w.state.clone(), w.cancel.token().clone()));
        let Some((mut state, worker)) = state else {
            return Ok(None);
        };
        // Losing a Smart race, cancelling a VPN start or timing out withdraws
        // only this waiter. Other attempts can still use the same bootstrap.
        loop {
            if cancel.is_cancelled() {
                return Err(TransportError::TunnelClosed);
            }
            if Instant::now() >= deadline {
                return Err(RegionError::Timeout.into());
            }
            if worker.is_cancelled() || state.has_changed().is_err() {
                return Ok(None);
            }
            match state.borrow_and_update().clone() {
                State::Ready(session, health) => {
                    // Bootstrap can outlive an individual WARP path. While
                    // it is reconnecting, give this dial its own underlay.
                    let connected = health.has_changed().is_ok()
                        && matches!(*health.borrow(), RuntimeHealth::Connected { .. });
                    return Ok(connected.then_some(session));
                }
                State::Backoff => return Ok(None),
                State::Starting => {}
            }
            tokio::select! {
                biased;
                _ = cancel.cancelled() => return Err(TransportError::TunnelClosed),
                _ = worker.cancelled() => return Ok(None),
                _ = tokio::time::sleep_until(deadline) => return Err(RegionError::Timeout.into()),
                changed = state.changed() => if changed.is_err() { return Ok(None); },
            }
        }
    }
}

async fn supervise(
    profile: Profile,
    identity: MasqueTlsIdentity,
    cache: PathBuf,
    protector: Arc<dyn SocketProtector>,
    cancel: CancellationToken,
    state: watch::Sender<State>,
) {
    const INITIAL_DELAY: Duration = Duration::from_secs(2);
    let mut delay = INITIAL_DELAY;
    let mut physical = protector.subscribe_physical_network();
    let policy = crate::endpoint_subscription::dial_policy(&profile);
    while !cancel.is_cancelled() {
        // A laptop resuming or a phone regaining coverage should not have to
        // wait for a long backoff. Avoid opening sockets while known offline.
        if let Some(changes) = physical.as_mut()
            && changes.borrow_and_update().usable_for(policy) == Some(false)
        {
            state.send_replace(State::Backoff);
            let closed = tokio::select! {
                _ = cancel.cancelled() => break,
                result = changes.wait_for(|s| s.usable_for(policy) != Some(false)) => result.is_err(),
            };
            if closed {
                physical = None;
            }
            delay = INITIAL_DELAY;
        }
        state.send_replace(State::Starting);
        let lifetime = cancel.child_token().drop_guard();
        let mut startup = Box::pin(MasqueRuntime::start_with_geo_policy_and_telemetry(
            &profile,
            identity.clone(),
            protector.clone(),
            None,
            Arc::new(GeoDirectPolicy::disabled()),
            ConnectionTelemetry::default().with_startup_cancellation(lifetime.token().clone()),
        ));
        let result = tokio::select! {
            biased;
            _ = cancel.cancelled() => None,
            _ = tokio::time::sleep(Duration::from_secs(30)) => None,
            result = &mut startup => Some(result),
        };
        if let Some(Ok(mut warp)) = result {
            let network = warp.internal_network();
            let health = network.health();
            let mut monitor = health.clone();
            let bootstrap = TorSession::start(
                &cache,
                None,
                Some(network),
                lifetime.token(),
                Instant::now() + TOR_BOOTSTRAP_TIMEOUT,
            );
            let failed = async {
                let _ = monitor
                    .wait_for(|h| matches!(h, RuntimeHealth::Failed { .. }))
                    .await;
            };
            tokio::pin!(failed);
            tokio::select! {
                biased;
                _ = cancel.cancelled() => {}
                _ = &mut failed => {}
                result = Box::pin(bootstrap) => if let Ok(session) = result {
                    delay = INITIAL_DELAY;
                    state.send_replace(State::Ready(session, health));
                    tokio::select! {
                        _ = cancel.cancelled() => {}
                        _ = &mut failed => {}
                    }
                }
            }
            state.send_replace(State::Backoff);
            drop(lifetime);
            warp.shutdown().await;
        } else {
            if result.is_none() {
                // Dropping an automatic dial schedules asynchronous cleanup.
                // Join it before stop returns or a waiter starts its own WARP.
                lifetime.token().cancel();
                if let Ok(mut late) = startup.await {
                    late.shutdown().await;
                }
            }
            state.send_replace(State::Backoff);
        }
        let changed = async {
            match physical.as_mut() {
                Some(changes) => changes.changed().await,
                None => std::future::pending().await,
            }
        };
        tokio::select! {
            _ = cancel.cancelled() => break,
            result = changed => {
                if result.is_err() { physical = None; }
                delay = INITIAL_DELAY;
            }
            _ = tokio::time::sleep(delay) => {
                delay = (delay * 2).min(Duration::from_secs(120));
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::exit_region::{Attempt, Selection, tests::fixture_identity};
    use voidline_core::{
        MasqueKeyPair,
        chain_exit::{ChainExitSettings, ChainSource, tor_selection},
        exit_region::{ExitRegionSettings, RegionHelperSource},
        vpngate::CatalogueStore,
    };

    fn identity() -> MasqueTlsIdentity {
        fixture_identity(&MasqueKeyPair::generate(), &MasqueKeyPair::generate())
    }

    fn owner() -> Owner {
        Owner::new(Path::new("unused"), crate::socket::noop_socket_protector())
    }

    fn connected() -> RuntimeHealth {
        RuntimeHealth::Connected {
            path: crate::RuntimePath {
                transport: voidline_core::Transport::Http3,
                endpoint_family: voidline_core::AddressFamily::Ipv4,
                ipv4_available: true,
                ipv6_available: true,
            },
            reconnect_count: 0,
        }
    }

    #[test]
    fn pin_rotation_replaces_only_the_matching_worker_on_the_service_runtime() {
        let runtime = || {
            tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()
                .unwrap()
        };
        let service = runtime();
        let cache = tempfile::tempdir().unwrap();
        let warmup = Arc::new(TorWarmup::default());
        let profile = Profile {
            exit_region: Some(Box::new(ExitRegionSettings {
                country: "JP".into(),
                enabled: true,
                direct: false,
                node: None,
                custom: None,
                helper_source: Some(RegionHelperSource::Tor),
            })),
            ..Profile::default()
        };
        let local = MasqueKeyPair::generate();
        let mut current = fixture_identity(&local, &MasqueKeyPair::generate());
        current
            .bind_exit_region(&profile, cache.path(), None)
            .unwrap();
        current.bind_smart_tor();
        current.bind_tor_warmup(&warmup);
        let start = |profile: &Profile| {
            let _guard = service.enter();
            warmup.start(
                profile,
                current.clone(),
                cache.path(),
                crate::socket::noop_socket_protector(),
            );
            let slot = warmup.worker.lock().unwrap();
            slot.as_ref().unwrap().cancel.token().clone()
        };
        let initial = start(&profile);
        let refresh = |next| crate::netstack::checked_refresh(&profile, &current, next);
        let replacement = fixture_identity(&local, &MasqueKeyPair::generate());
        let mut changed = replacement.clone();
        changed.assigned_ipv4 = std::net::Ipv4Addr::LOCALHOST;
        assert!(refresh(changed).is_err());
        refresh(current.clone()).unwrap();
        current.refresh_tor_warmup(&profile, &identity());
        assert!(!initial.is_cancelled());
        {
            let vpn = runtime();
            let _guard = vpn.enter();
            refresh(replacement.clone()).unwrap();
        }
        assert!(initial.is_cancelled());
        // A late reply from the previous enrollment cannot replace this one.
        refresh(fixture_identity(&local, &MasqueKeyPair::generate())).unwrap();
        {
            let slot = warmup.worker.lock().unwrap();
            let worker = slot.as_ref().unwrap();
            assert!(worker.matches(&profile, &replacement));
            assert!(worker.identity.region.is_none());
            assert_eq!(worker.profile.masque_connections, 1);
        }
        let mut switched = profile.clone();
        switched.id = uuid::Uuid::new_v4();
        let other = start(&switched);
        refresh(replacement.clone()).unwrap();
        assert!(!other.is_cancelled());
        service.block_on(warmup.stop());
        refresh(replacement).unwrap();
        assert!(warmup.worker.lock().unwrap().is_none());
    }

    #[tokio::test(start_paused = true)]
    async fn warmup_tracks_the_private_carrier_and_resolver_settings() {
        let profile = Profile::default();
        let tls = identity();
        let lifetime = CancellationToken::new();
        let (_tx, state) = watch::channel(State::Starting);
        let worker = Worker {
            owner: owner(),
            profile: private_profile(&profile),
            identity: tls.clone(),
            cancel: lifetime.clone().drop_guard(),
            task: tokio::spawn(lifetime.cancelled_owned()),
            state,
        };
        let mut changed = profile.clone();
        changed.masque_connections = 1;
        changed.warp_ipv4_only = true;
        changed.mtu = 1400;
        assert!(worker.matches(&changed, &tls));
        changed.congestion_control = voidline_core::CongestionControlAlgorithm::Cubic;
        assert!(!worker.matches(&changed, &tls));
        changed = profile.clone();
        changed.dns_servers = vec!["1.0.0.1".parse().unwrap()];
        assert!(!worker.matches(&changed, &tls));
        changed = profile;
        changed.warp_dns.mode = voidline_core::WarpDnsMode::Dot;
        changed.warp_dns.server_name = "dns.example.com".into();
        assert!(!worker.matches(&changed, &tls));
    }

    #[tokio::test(start_paused = true)]
    async fn warm_session_is_borrowed_only_while_its_own_underlay_is_connected() {
        let warmup = TorWarmup::default();
        let lifetime = CancellationToken::new();
        let profile = Profile::default();
        let tls = identity();
        let (health, rx) = watch::channel(connected());
        let (streams, _opened) = tokio::sync::mpsc::unbounded_channel();
        let session = TorSession::recording(lifetime.child_token(), streams);
        let (_tx, state) = watch::channel(State::Ready(session.clone(), rx));
        *warmup.worker.lock().unwrap() = Some(Worker {
            owner: owner(),
            profile: private_profile(&profile),
            identity: tls.clone(),
            cancel: lifetime.clone().drop_guard(),
            task: tokio::spawn(lifetime.clone().cancelled_owned()),
            state,
        });
        let cancel = CancellationToken::new();
        let deadline = Instant::now() + Duration::from_secs(10);
        let borrow = || warmup.session(&profile, &tls, &cancel, deadline);
        assert!(Arc::ptr_eq(&borrow().await.unwrap().unwrap(), &session));
        health.send_replace(RuntimeHealth::Reconnecting {
            last_path: connected().path(),
            attempt: 1,
            reconnect_count: 0,
            reason: "handover".into(),
            failure: TransportError::UnderlyingNetworkChanged.failure(None, None),
        });
        assert!(borrow().await.unwrap().is_none());
        health.send_replace(connected());
        assert!(Arc::ptr_eq(&borrow().await.unwrap().unwrap(), &session));
        drop(health);
        assert!(borrow().await.unwrap().is_none());
        assert!(!lifetime.is_cancelled());
        warmup.stop().await;
    }

    #[derive(Default)]
    struct Pending {
        active: Arc<()>,
        opened: tokio::sync::Notify,
    }

    #[async_trait::async_trait]
    impl SocketProtector for Pending {
        fn protect(&self, _: crate::SocketHandle) -> Result<(), String> {
            panic!("expected a scoped request")
        }

        async fn protect_for_target(
            &self,
            _: crate::SocketHandle,
            _: std::net::SocketAddr,
            _: crate::DirectProtocol,
        ) -> Result<crate::DirectEgressLease, String> {
            let _request = self.active.clone();
            self.opened.notify_one();
            std::future::pending().await
        }
    }

    #[tokio::test(start_paused = true)]
    async fn warmup_replacements_join_the_previous_worker_even_when_stopped_immediately() {
        for stop in [false, true] {
            let warmup = TorWarmup::default();
            let platform = Arc::<Pending>::default();
            let profile = Profile {
                transport: voidline_core::TransportPolicy::Http2,
                ip_policy: voidline_core::IpPolicy::Ipv4Only,
                ..Profile::default()
            };
            let cancel = CancellationToken::new();
            let release = CancellationToken::new();
            let cleanup = release.clone().cancelled_owned();
            let (_tx, state) = watch::channel(State::Starting);
            *warmup.worker.lock().unwrap() = Some(Worker {
                owner: owner(),
                profile: private_profile(&profile),
                identity: identity(),
                cancel: cancel.clone().drop_guard(),
                task: tokio::spawn(cleanup),
                state,
            });
            for _ in 0..2 {
                warmup.start(&profile, identity(), Path::new("unused"), platform.clone());
            }
            assert!(cancel.is_cancelled());
            let wait = async {
                if !stop {
                    platform.opened.notified().await;
                }
                warmup.stop().await;
            };
            tokio::pin!(wait);
            assert!(
                tokio::time::timeout(Duration::from_secs(1), &mut wait)
                    .await
                    .is_err()
            );
            assert_eq!(Arc::strong_count(&platform.active), 1);
            release.cancel();
            tokio::time::timeout(Duration::from_secs(1), wait)
                .await
                .unwrap();
            assert_eq!(Arc::strong_count(&platform.active), 1);
        }
    }

    #[tokio::test(start_paused = true)]
    async fn warmup_joins_automatic_socket_requests_before_stopping_or_backing_off() {
        for stop in [true, false] {
            let platform = Arc::<Pending>::default();
            let cancel = CancellationToken::new();
            let (tx, mut state) = watch::channel(State::Starting);
            let profile = Profile {
                transport: voidline_core::TransportPolicy::Http2,
                ip_policy: voidline_core::IpPolicy::Ipv4Only,
                ..Profile::default()
            };
            let worker = supervise(
                private_profile(&profile),
                identity(),
                PathBuf::from("unused"),
                platform.clone(),
                cancel.clone(),
                tx,
            );
            tokio::pin!(worker);
            let started = Instant::now();
            tokio::select! {
                _ = &mut worker => panic!("worker exited before opening a socket"),
                _ = platform.opened.notified() => {}
            }
            assert!(Arc::strong_count(&platform.active) > 1);
            if !stop {
                tokio::select! {
                    _ = &mut worker => panic!("worker exited before backoff"),
                    _ = state.wait_for(|s| matches!(s, State::Backoff)) => {}
                }
                assert_eq!(started.elapsed(), Duration::from_secs(30));
                assert_eq!(Arc::strong_count(&platform.active), 1);
            }
            cancel.cancel();
            worker.await;
            assert_eq!(Arc::strong_count(&platform.active), 1);
        }
    }

    #[tokio::test(start_paused = true)]
    async fn network_recovery_wakes_a_sleeping_worker_without_waiting_for_backoff() {
        use crate::{PhysicalNetworkAvailability, PhysicalNetworkSnapshot, SocketHandle};
        struct Offline(watch::Sender<PhysicalNetworkSnapshot>, tokio::sync::Notify);
        #[async_trait::async_trait]
        impl SocketProtector for Offline {
            fn subscribe_physical_network(
                &self,
            ) -> Option<watch::Receiver<PhysicalNetworkSnapshot>> {
                Some(self.0.subscribe())
            }

            fn protect(&self, _: SocketHandle) -> Result<(), String> {
                self.1.notify_one();
                Err("test socket".into())
            }
        }
        let network = Arc::new(Offline(
            watch::channel(PhysicalNetworkSnapshot {
                generation: 1,
                availability: PhysicalNetworkAvailability::Offline,
            })
            .0,
            tokio::sync::Notify::new(),
        ));
        let cache = tempfile::tempdir().unwrap();
        let warmup = TorWarmup::default();
        let mut profile = Profile {
            ip_policy: voidline_core::IpPolicy::Ipv4Only,
            transport: voidline_core::TransportPolicy::Http3,
            ..Profile::default()
        };
        profile.endpoint.selection = voidline_core::EndpointSelection::Custom;
        profile.endpoint.ipv4 = std::net::Ipv4Addr::LOCALHOST;
        warmup.start(&profile, identity(), cache.path(), network.clone());
        assert!(
            tokio::time::timeout(Duration::from_secs(180), network.1.notified())
                .await
                .is_err()
        );
        network.0.send_replace(PhysicalNetworkSnapshot {
            generation: 2,
            availability: PhysicalNetworkAvailability::Online {
                ipv4: true,
                ipv6: false,
            },
        });
        tokio::time::timeout(Duration::from_secs(1), network.1.notified())
            .await
            .unwrap();
        warmup.stop().await;
    }

    #[tokio::test(start_paused = true)]
    async fn both_tor_modes_use_the_resolved_subscription_on_the_warm_session() {
        use std::net::SocketAddr;
        use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
        use voidline_core::endpoint_subscriptions::parse_subscription_body;

        #[derive(Default)]
        struct Resolver {
            queries: AtomicUsize,
            authorized: AtomicBool,
            interrupt: Mutex<Option<CancellationToken>>,
            deny_revoke: AtomicBool,
        }
        #[async_trait::async_trait]
        impl SocketProtector for Resolver {
            fn protect(&self, _: crate::SocketHandle) -> Result<(), String> {
                panic!("the warm client owns the underlay")
            }
            async fn resolve_endpoint_hostname(
                &self,
                host: &str,
                port: u16,
                _: voidline_core::IpPolicy,
                _: u64,
            ) -> Result<Vec<SocketAddr>, String> {
                assert_eq!((host, port), ("edge.example.com", 2408));
                self.queries.fetch_add(1, Ordering::Relaxed);
                Ok(vec!["162.159.193.10:2408".parse().unwrap()])
            }
            async fn authorize_endpoint_hostname_candidates(
                &self,
                host: &str,
                candidates: &[SocketAddr],
                _: u64,
            ) -> Result<(), String> {
                assert_eq!(host, "edge.example.com");
                let active = !candidates.is_empty();
                if self.authorized.swap(active, Ordering::Relaxed)
                    && self.deny_revoke.load(Ordering::Relaxed)
                {
                    return Err("fixture denial".into());
                }
                let interrupt = self.interrupt.lock().unwrap().clone();
                if active && let Some(token) = interrupt {
                    token.cancel();
                    std::future::pending::<()>().await;
                }
                Ok(())
            }
        }

        let cache = tempfile::tempdir().unwrap();
        let protector = Arc::new(Resolver::default());
        let warmup = Arc::new(TorWarmup::default());
        let lifetime = CancellationToken::new();
        let (streams, mut opened) = tokio::sync::mpsc::unbounded_channel();
        let (_health, rx) = watch::channel(connected());
        let session = TorSession::recording(lifetime.child_token(), streams);
        let (_tx, state) = watch::channel(State::Ready(session, rx));
        let mut tls = identity();
        let mut profile = Profile::default();
        profile.endpoint.selection = voidline_core::EndpointSelection::Custom;
        profile.endpoint.subscription_id = Some(uuid::Uuid::new_v4());
        profile.subscription_endpoint = parse_subscription_body(b"edge.example.com:2408")
            .unwrap()
            .endpoints
            .pop();
        *warmup.worker.lock().unwrap() = Some(Worker {
            owner: owner(),
            profile: private_profile(&profile),
            identity: tls.clone(),
            cancel: lifetime.clone().drop_guard(),
            task: tokio::spawn(lifetime.clone().cancelled_owned()),
            state,
        });
        // Editing display metadata must not force another bootstrap.
        profile.subscription_endpoint.as_mut().unwrap().pinned = true;
        for smart in [false, true] {
            profile.exit_region = Some(Box::new(ExitRegionSettings {
                country: if smart { "JP".into() } else { String::new() },
                enabled: true,
                direct: false,
                node: None,
                custom: (!smart).then(|| ChainExitSettings {
                    enabled: true,
                    source: ChainSource::Tor,
                    tor_country: Some("JP".into()),
                    ..Default::default()
                }),
                helper_source: smart.then_some(RegionHelperSource::Tor),
            }));
            profile.apply_region_transport();
            let manual = (!smart).then(|| tor_selection(Some("JP"), None).unwrap());
            tls.bind_exit_region(&profile, cache.path(), manual)
                .unwrap();
            tls.bind_smart_tor();
            tls.bind_tor_warmup(&warmup);
            let telemetry = ConnectionTelemetry::default();
            let dial = super::super::connect(&profile, &tls, protector.clone(), &telemetry);
            let observe = async {
                let stream = opened.recv().await.unwrap();
                assert!(protector.authorized.load(Ordering::Relaxed));
                assert!(stream.starts_with("162.159.193.10:2408 "));
                assert!(stream.contains("JP"));
                // A strict-country circuit can take 90 seconds. The manual
                // scheduler must not discard it halfway through this round.
                tokio::time::sleep(Duration::from_secs(75)).await;
                assert_eq!(telemetry.region_progress().unwrap().attempts, 1);
                assert!(opened.try_recv().is_err());
                telemetry.cancel_startup();
            };
            let (result, ()) = tokio::time::timeout(Duration::from_secs(90), async {
                tokio::join!(dial, observe)
            })
            .await
            .unwrap();
            assert!(result.is_err());
            assert!(!protector.authorized.load(Ordering::Relaxed));
            // Interrupt the next round while its batch is being published.
            let telemetry = ConnectionTelemetry::default();
            *protector.interrupt.lock().unwrap() = Some(telemetry.startup_cancellation());
            protector.deny_revoke.store(smart, Ordering::Relaxed);
            let result = super::super::connect(&profile, &tls, protector.clone(), &telemetry).await;
            assert!(matches!(
                (smart, result),
                (false, Err(TransportError::TunnelClosed))
                    | (true, Err(TransportError::ExitRegion(RegionError::Cleanup)))
            ));
            assert!(!protector.authorized.load(Ordering::Relaxed));
            *protector.interrupt.lock().unwrap() = None;
            assert!(opened.try_recv().is_err());
            assert!(!lifetime.is_cancelled());
        }
        assert_eq!(protector.queries.load(Ordering::Relaxed), 4);
        warmup.stop().await;
    }

    #[tokio::test(start_paused = true)]
    async fn smart_and_manual_switch_countries_without_restarting_or_owning_tor() {
        let dir = tempfile::tempdir().unwrap();
        let cache = dir.path();
        let warmup = Arc::new(TorWarmup::default());
        let mut profile = Profile::default();
        let mut tls = identity();
        let lifetime = CancellationToken::new();
        let (tx, state) = watch::channel(State::Starting);
        let cancel = lifetime.clone();
        let task = tokio::spawn(cancel.cancelled_owned());
        *warmup.worker.lock().unwrap() = Some(Worker {
            owner: owner(),
            profile: private_profile(&profile),
            identity: tls.clone(),
            cancel: lifetime.clone().drop_guard(),
            task,
            state,
        });
        let deadline = Instant::now() + Duration::from_secs(30);
        {
            let waiter = CancellationToken::new();
            let pending = warmup.session(&profile, &tls, &waiter, deadline);
            tokio::pin!(pending);
            assert!(futures::poll!(&mut pending).is_pending());
            waiter.cancel();
            assert!(matches!(pending.await, Err(TransportError::TunnelClosed)));
            assert!(
                warmup
                    .session(&profile, &tls, &CancellationToken::new(), Instant::now())
                    .await
                    .is_err()
            );
            assert!(!lifetime.is_cancelled());
        }

        let (streams, mut opened) = tokio::sync::mpsc::unbounded_channel();
        let (_health, rx) = watch::channel(connected());
        let session = TorSession::recording(lifetime.child_token(), streams);
        tx.send_replace(State::Ready(session, rx));
        let store = CatalogueStore::new(cache);
        let protector = crate::socket::noop_socket_protector();
        let mut prefs = Vec::new();
        for (country, smart) in [("JP", true), ("DE", false), ("JP", false)] {
            let (summary, prepared) = tor_selection(Some(country), Some(cache.to_owned())).unwrap();
            profile.exit_region = Some(Box::new(ExitRegionSettings {
                country: if smart { country.into() } else { String::new() },
                enabled: true,
                direct: false,
                node: None,
                custom: (!smart).then(|| ChainExitSettings {
                    enabled: true,
                    source: ChainSource::Tor,
                    tor_country: Some(country.into()),
                    ..Default::default()
                }),
                helper_source: smart.then_some(RegionHelperSource::Tor),
            }));
            warmup.start(&profile, tls.clone(), cache, protector.clone());
            tls.bind_exit_region(
                &profile,
                cache,
                (!smart).then(|| (summary, prepared.clone())),
            )
            .unwrap();
            tls.bind_smart_tor();
            tls.bind_tor_warmup(&warmup);
            // Go through the public scheduler too. Neither a Smart race nor
            // a manual stop may hold onto the application client's lifetime.
            let cancel = CancellationToken::new();
            let telemetry =
                ConnectionTelemetry::default().with_startup_cancellation(cancel.clone());
            let dial = super::super::connect(&profile, &tls, protector.clone(), &telemetry);
            let observe = async {
                let request = opened.recv().await.unwrap();
                cancel.cancel();
                request
            };
            let (result, request) = tokio::time::timeout(Duration::from_secs(5), async {
                tokio::join!(dial, observe)
            })
            .await
            .unwrap();
            assert!(result.is_err());
            assert!(request.contains(country));
            assert!(!lifetime.is_cancelled());
            let mut selection = Selection {
                settings: profile.active_region().unwrap(),
                manual: Some(&prepared),
                store: &store,
                candidates: None,
                tor_retry: false,
                wrong: Default::default(),
            };
            let attempt = Attempt {
                profile: &profile,
                identity: &tls,
                protector: protector.clone(),
                telemetry: &ConnectionTelemetry::default(),
                generation: None,
                cancel: CancellationToken::new(),
                deadline,
                source: "tor",
            };
            let mut dial = Box::pin(attempt.run(&mut selection));
            assert!(futures::poll!(&mut dial).is_pending());
            let requested = opened
                .try_recv()
                .expect("warm client must be used immediately");
            assert!(requested.contains(country));
            prefs.push(requested);
            attempt.cancel.cancel();
            assert!(dial.await.is_err());
            assert!(!lifetime.is_cancelled());
            let retry = Attempt {
                cancel: CancellationToken::new(),
                ..attempt
            };
            let mut dial = Box::pin(retry.run(&mut selection));
            assert!(futures::poll!(&mut dial).is_pending());
            let fresh = opened.try_recv().unwrap();
            assert!(fresh.contains(country));
            assert_ne!(&fresh, prefs.last().unwrap());
            retry.cancel.cancel();
            assert!(dial.await.is_err());

            // A refresh rebuilds the whole round with a new Selection. Even
            // an unchanged enrollment must isolate the next stream.
            selection.tor_retry = false;
            retry.telemetry.begin_pin_retry();
            let refreshed = Attempt {
                cancel: CancellationToken::new(),
                ..retry
            };
            let mut dial = Box::pin(refreshed.run(&mut selection));
            assert!(futures::poll!(&mut dial).is_pending());
            let isolated = opened.try_recv().unwrap();
            assert!(isolated.contains(country));
            assert_ne!(&isolated, prefs.last().unwrap());
            assert_ne!(isolated, fresh);
            refreshed.cancel.cancel();
            assert!(dial.await.is_err());
            assert!(!lifetime.is_cancelled());
        }
        assert_eq!(prefs[0], prefs[2]);
        assert_ne!(prefs[0], prefs[1]);

        let token = CancellationToken::new();
        assert!(
            warmup
                .session(&profile, &identity(), &token, deadline)
                .await
                .unwrap()
                .is_none()
        );
        let mut other = profile.clone();
        other.id = uuid::Uuid::new_v4();
        assert!(
            warmup
                .session(&other, &tls, &token, deadline)
                .await
                .unwrap()
                .is_none()
        );
        tx.send_replace(State::Backoff);
        assert!(
            warmup
                .session(&profile, &tls, &token, deadline)
                .await
                .unwrap()
                .is_none()
        );
        warmup.stop().await;
        assert!(lifetime.is_cancelled());
        assert!(
            warmup
                .session(&profile, &tls, &token, deadline)
                .await
                .unwrap()
                .is_none()
        );
    }
}
