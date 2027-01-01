//! Where an admitted carrier leaves. The carrier already serves traffic: a
//! completed migration proves its path, and only the country is still open.
//! An answer can therefore replace the carrier, but never delays it.
use super::*;
use std::collections::HashSet;
use std::sync::Mutex;
use tokio::sync::watch;
use voidline_core::exit_probe::Trace;

/// Pauses before each lookup. An exit that cannot be looked up keeps running.
const LOOKUPS: [Duration; 3] = [
    Duration::ZERO,
    Duration::from_secs(2),
    Duration::from_secs(5),
];

/// Shared by the rounds that admit a carrier, the pump that runs it and the
/// task that looks up its exit. It lives as long as one connection.
pub(crate) struct ExitCheck {
    helpers: Mutex<Helpers>,
    /// Counts the paths that started to carry traffic.
    carrier: watch::Sender<u64>,
    /// The last of them that leaves in another country.
    rejected: watch::Sender<u64>,
}

#[derive(Default)]
struct Helpers {
    /// Opened the running carrier. Never logged, reported or stored.
    current: Option<String>,
    /// Admission precedes the pump. Earlier paths belong to another helper.
    first_carrier: u64,
    /// Led to another country since the last verified exit.
    wrong: HashSet<String>,
}

impl Default for ExitCheck {
    fn default() -> Self {
        Self {
            helpers: Mutex::default(),
            carrier: watch::Sender::new(0),
            rejected: watch::Sender::new(0),
        }
    }
}

impl ExitCheck {
    fn helpers(&self) -> std::sync::MutexGuard<'_, Helpers> {
        self.helpers
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
    }

    /// Helpers a new round must not repeat. They use up its slots.
    pub(super) fn wrong(&self) -> HashSet<String> {
        self.helpers().wrong.clone()
    }

    pub(super) fn admitted(&self, helper: Option<String>) {
        let mut helpers = self.helpers();
        helpers.first_carrier = *self.carrier.borrow() + 1;
        helpers.current = helper;
    }

    /// Called by the pump whenever a path starts to carry traffic.
    pub(crate) fn carry(&self, telemetry: &ConnectionTelemetry) -> u64 {
        let mut current = 0;
        self.carrier.send_modify(|carrier| {
            // Exclude reports for the previous path while clearing its exit.
            // The new lookup cannot start until this update is published.
            telemetry.set_region_exit(None);
            *carrier += 1;
            current = *carrier;
        });
        current
    }

    /// Resolves once `carrier` is known to leave in another country.
    pub(crate) async fn rejected(&self, carrier: u64) {
        let mut rejected = self.rejected.subscribe();
        // The sender lives in self.
        let _ = rejected.wait_for(|rejected| *rejected == carrier).await;
    }

    fn report(&self, carrier: u64, telemetry: &ConnectionTelemetry, country: Option<String>) {
        // Serialize publication with admission and with a migration on the same helper.
        let mut helpers = self.helpers();
        let current = self.carrier.borrow();
        if carrier < helpers.first_carrier || carrier != *current {
            return;
        }
        if country.is_some() {
            helpers.wrong.clear();
        }
        telemetry.set_region_exit(country);
    }

    fn reject(&self, carrier: u64) {
        {
            let mut helpers = self.helpers();
            if carrier < helpers.first_carrier {
                return;
            }
            // A late rejection can arrive after this same session migrated.
            // A verified path clears the exclusions, but a later migration
            // still needs the original helper if its country is wrong.
            if let Some(helper) = helpers.current.clone() {
                helpers.wrong.insert(helper);
            }
        }
        tracing::info!("WARP exit region differs from the chosen one; trying another way");
        self.rejected.send_replace(carrier);
    }

    #[cfg(test)]
    pub(crate) fn reject_helper(&self, helper: &str) {
        self.helpers().current = Some(helper.into());
        let carrier = *self.carrier.borrow();
        self.reject(carrier);
    }
}

impl RegionRoute {
    pub(crate) fn check(&self) -> Option<&ExitCheck> {
        match self {
            Self::Selection(selection) => Some(&selection.check),
            Self::Relay(_) => None,
        }
    }
}

/// Looks up the exit of every carrier in turn, over the session's own network,
/// until the session ends. `ipv4` tells whether the account has an address.
pub(crate) async fn watch(
    route: Arc<RegionRoute>,
    network: InternalNetwork,
    ipv4: bool,
    telemetry: ConnectionTelemetry,
    cancel: CancellationToken,
) {
    let RegionRoute::Selection(selection) = route.as_ref() else {
        return;
    };
    let mut carriers = selection.check.carrier.subscribe();
    loop {
        let carrier = *carriers.borrow_and_update();
        let lookup = async {
            if carrier > 0 {
                look_up(selection, &network, ipv4, &telemetry, carrier, &cancel).await;
            }
            // Nothing is left to do for this carrier.
            std::future::pending::<()>().await;
        };
        tokio::select! {
            biased;
            _ = cancel.cancelled() => return,
            changed = carriers.changed() => if changed.is_err() { return },
            () = lookup => {}
        }
    }
}

async fn look_up(
    selection: &RegionSelection,
    network: &InternalNetwork,
    ipv4: bool,
    telemetry: &ConnectionTelemetry,
    carrier: u64,
    cancel: &CancellationToken,
) {
    for pause in LOOKUPS {
        tokio::time::sleep(pause).await;
        if network.wait_until_ready().await.is_err() {
            return;
        }
        let path = network.health_snapshot().path();
        let family = if ipv4 && path.ipv4_available {
            AddressFamily::Ipv4
        } else {
            AddressFamily::Ipv6
        };
        let Some(answer) = network.trace(family, cancel).await else {
            continue;
        };
        let Some(country) = warp_exit(&answer, family) else {
            continue;
        };
        match (selection.settings.target_country(), country) {
            (Some(target), Some(country)) if country != target => {
                selection.check.reject(carrier);
                return;
            }
            // Cloudflare does not know this address. Ask again before giving up.
            (Some(_), None) => continue,
            (_, country) => {
                selection.check.report(carrier, telemetry, country);
                return;
            }
        }
    }
    selection.check.report(carrier, telemetry, None);
}

/// The country of a trace answered through WARP, if Cloudflare names one.
fn warp_exit(answer: &[u8], family: AddressFamily) -> Option<Option<String>> {
    let trace = Trace::parse(answer)
        .filter(|trace| trace.warp && trace.ip.is_ipv6() == (family == AddressFamily::Ipv6))?;
    Some(trace.country.map(str::to_owned))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_warp_answer_of_the_asked_family_describes_the_exit() {
        let v4 = |body: &str| warp_exit(body.as_bytes(), AddressFamily::Ipv4);
        assert_eq!(v4("ip=1.0.0.7\nwarp=on\nloc=JP\n"), Some(Some("JP".into())));
        assert_eq!(
            v4("ip=1.0.0.7\nwarp=plus\nloc=JP\n"),
            Some(Some("JP".into()))
        );
        assert_eq!(v4("ip=1.0.0.7\nwarp=on\nloc=XX\n"), Some(None));
        for body in [
            "ip=1.0.0.7\nwarp=off\nloc=JP\n",
            "ip=1.0.0.7\nloc=JP\n",
            "ip=2606:4700:4700::7\nwarp=on\nloc=JP\n",
            "<html>",
        ] {
            assert_eq!(v4(body), None);
        }
        assert_eq!(
            warp_exit(
                b"ip=2606:4700:4700::7\nwarp=on\nloc=JP\n",
                AddressFamily::Ipv6
            ),
            Some(Some("JP".into()))
        );
    }

    #[tokio::test(start_paused = true)]
    async fn a_wrong_exit_replaces_only_its_own_carrier_and_excludes_its_helper() {
        let check = ExitCheck::default();
        let telemetry = ConnectionTelemetry::default();
        check.admitted(Some("first".into()));
        let first = check.carry(&telemetry);
        let second = check.carry(&telemetry);
        assert_ne!(first, second);
        check.reject(first);
        // A late answer about an older path leaves the running one alone.
        assert!(
            tokio::time::timeout(Duration::from_secs(1), check.rejected(second))
                .await
                .is_err()
        );
        check.rejected(first).await;
        assert_eq!(check.wrong(), HashSet::from(["first".to_owned()]));
        check.report(second, &telemetry, Some("JP".into()));
        assert!(check.wrong().is_empty());
        let migrated = check.carry(&telemetry);
        check.reject(migrated);
        assert_eq!(check.wrong(), HashSet::from(["first".to_owned()]));
        check.admitted(Some("second".into()));
        let next = check.carry(&telemetry);
        check.report(next, &telemetry, Some("JP".into()));
        assert!(check.wrong().is_empty());
    }

    #[test]
    fn late_lookups_cannot_change_a_replacement_exit_or_exclude_its_helper() {
        let check = ExitCheck::default();
        let telemetry = ConnectionTelemetry::default();
        check.reject_helper("excluded");
        check.admitted(Some("old".into()));
        let old = check.carry(&telemetry);

        let expires = Instant::now() + ROUND_LIMIT;
        telemetry.begin_region_round(Some("JP"), 1, MAX_NODES, expires, Vec::new());
        check.admitted(Some("replacement".into()));
        telemetry.finish_region_round(Some("proton"));
        // The previous lookup can finish before the new pump calls carry().
        check.reject(old);
        check.report(old, &telemetry, Some("JP".into()));
        assert_eq!(check.wrong(), HashSet::from(["excluded".to_owned()]));
        assert_eq!(telemetry.region_progress().unwrap().verified_country, "");

        let new = check.carry(&telemetry);
        check.reject(old);
        check.reject(new);
        assert!(check.wrong().contains("replacement"));
        assert_eq!(*check.rejected.borrow(), new);

        check.admitted(Some("last".into()));
        let first_path = check.carry(&telemetry);
        let migrated = check.carry(&telemetry);
        check.report(first_path, &telemetry, Some("JP".into()));
        assert!(check.wrong().contains("replacement"));
        check.report(migrated, &telemetry, Some("JP".into()));
        check.report(first_path, &telemetry, None);
        assert!(check.wrong().is_empty());
        assert_eq!(telemetry.region_progress().unwrap().verified_country, "JP");

        let next = check.carry(&telemetry);
        check.report(migrated, &telemetry, Some("JP".into()));
        let pending = telemetry.region_progress().unwrap();
        assert!(pending.verified_country.is_empty());
        assert_eq!(pending.source, "proton");
        assert!(!pending.searching);
        check.report(next, &telemetry, Some("JP".into()));
        assert_eq!(telemetry.region_progress().unwrap().verified_country, "JP");
    }

    use crate::netstack::RuntimeHealth;
    use crate::tcp::{DialError, FlowClass, TcpDialer, TcpStream, TcpTarget};
    use tokio::io::{AsyncReadExt, AsyncWriteExt};

    /// Cloudflare as seen from successive carriers. `None` never answers.
    struct Answers {
        tls: rustls::ServerConfig,
        bodies: Mutex<std::vec::IntoIter<Option<&'static str>>>,
        asked: watch::Sender<usize>,
    }

    #[async_trait::async_trait]
    impl TcpDialer for Answers {
        async fn connect(
            &self,
            target: TcpTarget,
            _: Instant,
            _: &CancellationToken,
            _: FlowClass,
        ) -> Result<TcpStream, DialError> {
            assert_eq!(
                target.socket_address(),
                Some("1.1.1.1:443".parse().unwrap())
            );
            let body = self.bodies.lock().unwrap().next().expect("one more lookup");
            self.asked.send_modify(|asked| *asked += 1);
            let body = body.ok_or(DialError::Closed)?;
            let (client, server) = tokio::io::duplex(16 * 1024);
            let tls = tokio_rustls::TlsAcceptor::from(Arc::new(self.tls.clone()));
            tokio::spawn(async move {
                let mut stream = tls.accept(server).await.unwrap();
                let mut request = Vec::new();
                while !request.ends_with(b"\r\n\r\n") {
                    request.push(stream.read_u8().await.unwrap());
                }
                let answer = format!(
                    "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                    body.len()
                );
                stream.write_all(answer.as_bytes()).await.unwrap();
                let _ = stream.shutdown().await;
            });
            Ok(Box::new(client))
        }
    }

    const JP: Option<&str> = Some("ip=1.0.0.7\nwarp=on\nloc=JP\n");
    const US: Option<&str> = Some("ip=1.0.0.7\nwarp=on\nloc=US\n");
    const UNKNOWN: Option<&str> = Some("ip=1.0.0.7\nwarp=on\nloc=XX\n");

    struct Session {
        route: Arc<RegionRoute>,
        telemetry: ConnectionTelemetry,
        progress: watch::Receiver<Option<crate::RegionProgress>>,
        asked: watch::Receiver<usize>,
        _health: watch::Sender<RuntimeHealth>,
        _watch: tokio_util::task::AbortOnDropHandle<()>,
    }

    type Network = (
        InternalNetwork,
        rustls::ClientConfig,
        watch::Receiver<usize>,
        watch::Sender<RuntimeHealth>,
    );

    fn connected(reconnect_count: u32) -> RuntimeHealth {
        RuntimeHealth::Connected {
            path: crate::netstack::warp_path(
                &Profile {
                    warp_ipv4_only: true,
                    ..Profile::default()
                },
                voidline_core::Transport::Http3,
                AddressFamily::Ipv4,
            ),
            reconnect_count,
        }
    }

    fn network(bodies: Vec<Option<&'static str>>, cancel: CancellationToken) -> Network {
        let (tls, client_tls) = crate::encrypted_dns::tests::test_certificates(
            voidline_core::DirectDnsMode::PhysicalSystem,
            "1.1.1.1",
            false,
        );
        let (health, current) = watch::channel(connected(0));
        let asked = watch::Sender::new(0);
        let answers = Answers {
            tls,
            bodies: Mutex::new(bodies.into_iter()),
            asked: asked.clone(),
        };
        let network = InternalNetwork::for_streams(Arc::new(answers), current, cancel);
        (network, client_tls, asked.subscribe(), health)
    }

    impl Session {
        fn new(country: &str, bodies: Vec<Option<&'static str>>) -> Self {
            let cancel = CancellationToken::new();
            let (network, client_tls, asked, health) = network(bodies, cancel.clone());
            let route = Arc::new(RegionRoute::Selection(Box::new(RegionSelection {
                settings: ExitRegionSettings {
                    country: country.into(),
                    enabled: true,
                    direct: false,
                    node: None,
                    // A chosen server has no target country.
                    custom: country.is_empty().then(|| {
                        let helper = super::super::tests::helper_at("192.0.2.42", 1080);
                        helper.summary.unwrap().selection()
                    }),
                    helper_source: None,
                },
                store: CatalogueStore::new(Path::new("unused")),
                cache_dir: Path::new("unused").to_path_buf(),
                tor: false,
                warmup: None,
                manual: None,
                #[cfg(feature = "wireguard")]
                accounts: None,
                check: ExitCheck::default(),
            })));
            let telemetry = ConnectionTelemetry::default();
            let (sink, progress) = watch::channel(None);
            telemetry.attach_region_sink(sink);
            let work = watch(route.clone(), network, true, telemetry.clone(), cancel);
            Self {
                route,
                telemetry,
                progress,
                asked,
                _health: health,
                _watch: tokio_util::task::AbortOnDropHandle::new(tokio::spawn(
                    crate::internal_network::FIXTURE_HTTPS_TLS.scope(client_tls, work),
                )),
            }
        }

        fn check(&self) -> &ExitCheck {
            self.route.check().unwrap()
        }

        /// A round has just admitted a carrier opened by `helper`.
        fn carry(&self, helper: &str) -> u64 {
            let expires = Instant::now() + ROUND_LIMIT;
            self.telemetry
                .begin_region_round(Some("JP"), 0, MAX_NODES, expires, Vec::new());
            self.check().admitted(Some(helper.into()));
            self.telemetry.finish_region_round(Some("proton"));
            self.check().carry(&self.telemetry)
        }

        fn exit(&self) -> String {
            self.telemetry.region_progress().unwrap().verified_country
        }

        async fn leaves_in(&mut self, country: &str) {
            let known = self
                .progress
                .wait_for(|region| region.as_ref().unwrap().verified_country == country);
            tokio::time::timeout(Duration::from_secs(10), known)
                .await
                .expect("the exit is looked up")
                .unwrap();
        }
    }

    #[tokio::test]
    async fn a_wrong_country_asks_for_another_way_and_a_right_one_settles_it() {
        let mut session = Session::new("JP", vec![US, JP]);
        let first = session.carry("first");
        session.check().rejected(first).await;
        assert_eq!(session.exit(), "");
        let second = session.carry("second");
        session.leaves_in("JP").await;
        assert!(session.check().wrong().is_empty());
        let settled = session.check().rejected(second);
        assert!(
            tokio::time::timeout(Duration::from_millis(50), settled)
                .await
                .is_err()
        );
    }

    #[tokio::test(start_paused = true)]
    async fn an_exit_that_cannot_be_looked_up_keeps_its_session() {
        let mut session = Session::new("JP", vec![None, UNKNOWN, None, JP]);
        let carrier = session.carry("first");
        tokio::time::sleep(Duration::from_secs(60)).await;
        assert_eq!(*session.asked.borrow(), 3);
        assert_eq!(session.exit(), "");
        assert!(session.check().wrong().is_empty());
        let kept = session.check().rejected(carrier);
        assert!(
            tokio::time::timeout(Duration::from_secs(1), kept)
                .await
                .is_err()
        );
        // The next path, for example after a network change, is asked again.
        session.check().carry(&session.telemetry);
        session.leaves_in("JP").await;
    }

    fn follow_exits(
        network: InternalNetwork,
        client_tls: rustls::ClientConfig,
    ) -> (
        tokio::sync::mpsc::UnboundedReceiver<String>,
        tokio::task::JoinHandle<()>,
    ) {
        let (exits, reported) = tokio::sync::mpsc::unbounded_channel();
        let follow = tokio::spawn(crate::internal_network::FIXTURE_HTTPS_TLS.scope(
            client_tls,
            async move {
                network
                    .follow_exit(|exit| {
                        let country = exit.primary_location().unwrap().country_code.clone();
                        exits.send(country).unwrap();
                        std::future::ready(())
                    })
                    .await;
            },
        ));
        (reported, follow)
    }

    #[tokio::test]
    async fn the_reported_exit_follows_reconnects_until_the_session_ends() {
        let cancel = CancellationToken::new();
        let (network, client_tls, _asked, health) = network(vec![US, JP], cancel.clone());
        let (mut reported, follow) = follow_exits(network, client_tls);
        assert_eq!(reported.recv().await.as_deref(), Some("US"));
        // Another status of the same connection changes nothing.
        health.send_replace(connected(0));
        health.send_replace(connected(1));
        assert_eq!(reported.recv().await.as_deref(), Some("JP"));
        cancel.cancel();
        follow.await.unwrap();
        assert!(reported.recv().await.is_none());
    }

    #[tokio::test(start_paused = true)]
    async fn exit_probes_follow_h3_migration_without_a_reconnect() {
        let cancel = CancellationToken::new();
        let (network, client_tls, asked, health) = network(vec![US, JP, US], cancel.clone());
        let path = crate::netstack::ActiveNetworkPath::default();
        path.activate(Some(1));
        let (mut reported, follow) = follow_exits(network.with_test_path(path.clone()), client_tls);
        assert_eq!(reported.recv().await.as_deref(), Some("US"));
        path.activate(Some(1));
        health.send_replace(connected(0));
        tokio::time::sleep(Duration::from_secs(1)).await;
        assert_eq!(*asked.borrow(), 1);
        // Rebind pauses forwarding before publishing the new generation.
        path.deactivate();
        tokio::time::sleep(Duration::from_secs(1)).await;
        assert_eq!(*asked.borrow(), 1);
        // A subsequent make-before-break migration replaces the active path directly.
        for (generation, country) in [(2, "JP"), (3, "US")] {
            path.activate(Some(generation));
            let exit = tokio::time::timeout(Duration::from_secs(5), reported.recv())
                .await
                .unwrap();
            assert_eq!(exit.as_deref(), Some(country));
        }
        assert_eq!(health.borrow().reconnect_count(), 0);
        cancel.cancel();
        follow.await.unwrap();
    }

    #[tokio::test]
    async fn a_chosen_server_accepts_any_country() {
        let mut session = Session::new("", vec![US]);
        session.carry("server");
        session.leaves_in("US").await;
        assert!(session.check().wrong().is_empty());
    }
}
