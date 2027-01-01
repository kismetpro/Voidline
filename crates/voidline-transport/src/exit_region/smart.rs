//! A Smart round never persists a chosen helper. Each run reads fresh
//! directory/account availability and is bound to one physical generation.
use super::*;
use std::net::SocketAddr;
use voidline_core::exit_region::RegionHelperSource;
use voidline_core::{EndpointPresetRegion, IpPolicy};

/// The built-in IPv6 endpoint among the helpers.
const PRESET: &str = "ipv6";

enum Source {
    Preset(EndpointPresetRegion),
    #[cfg(feature = "wireguard")]
    Proton(
        crate::proton_vpn::regions::Accounts,
        std::vec::IntoIter<crate::proton_vpn::regions::Candidate>,
    ),
    Gate(Option<std::vec::IntoIter<ServerSummary>>),
    Tor {
        retry: bool,
    },
}

impl Source {
    /// The kind shown in the local UI. Never a server or account.
    fn kind(&self) -> &'static str {
        match self {
            Self::Preset(_) => "ipv6",
            #[cfg(feature = "wireguard")]
            Self::Proton(..) => "proton",
            Self::Gate(_) => "vpngate",
            Self::Tor { .. } => "tor",
        }
    }

    /// A Tor bootstrap and strict-country circuit need the whole round budget
    /// rather than the short per-attempt slice used by direct helpers.
    fn attempt_slice(&self) -> Option<Duration> {
        matches!(self, Self::Tor { .. }).then_some(ROUND_LIMIT)
    }
}

pub(super) async fn connect(
    profile: &Profile,
    identity: &MasqueTlsIdentity,
    protector: Arc<dyn SocketProtector>,
    telemetry: &ConnectionTelemetry,
    intent: &RegionSelection,
    grant: &mut CandidateGrant,
) -> Admission {
    let RegionSelection {
        settings,
        store,
        cache_dir,
        tor,
        ..
    } = intent;
    let wrong = intent.check.wrong();
    let round = Round::new(true, wrong.len());
    if round.remaining == 0 {
        return Err(RegionError::WrongCountry.into());
    }
    telemetry.begin_region_round(
        settings.target_country(),
        wrong.len(),
        MAX_NODES,
        round.expires,
        Vec::new(),
    );
    let generation = protector.network_generation();
    let country = settings.country.clone();
    let pool = store.clone();
    let excluded = wrong.clone();
    let allowed = settings.helper_source;
    let allow_ipv6 = allowed.is_none() || allowed == Some(RegionHelperSource::Ipv6);
    let allow_gate = allowed.is_none() || allowed == Some(RegionHelperSource::VpnGate);
    let allow_tor = allowed.is_none() || allowed == Some(RegionHelperSource::Tor);
    #[cfg(feature = "wireguard")]
    let allow_proton = allowed.is_none() || allowed == Some(RegionHelperSource::Proton);
    #[cfg(feature = "wireguard")]
    let accounts = intent.accounts.clone();
    let load = tokio::task::spawn_blocking(move || {
        let mut sources = Vec::new();
        let mut unavailable = false;
        #[cfg(feature = "wireguard")]
        if allow_proton && let Some(accounts) = accounts {
            match accounts.candidates(&country, &excluded) {
                Ok(nodes) if !nodes.is_empty() => {
                    sources.push(Source::Proton(accounts, nodes.into_iter()))
                }
                Err(_) => unavailable = true,
                _ => {}
            }
        }
        if allow_gate {
            match pool.cached_region_candidates(&country, &excluded) {
                Ok(Some(nodes)) => {
                    sources.push(Source::Gate((!nodes.is_empty()).then(|| nodes.into_iter())))
                }
                Err(_) => unavailable = true,
                Ok(None) => {}
            }
        }
        (sources, unavailable)
    });
    let (mut sources, unavailable) = load.await.map_err(|_| RegionError::DirectoryUnavailable)?;
    if allow_ipv6
        && let Some(region) = settings.smart_preset()
        && !wrong.contains(PRESET)
        && identity.endpoint_preset_tier().is_ok()
        && protector.region_ipv6_available()
    {
        sources.insert(0, Source::Preset(region));
    }
    if allow_tor && *tor && !wrong.contains("tor") && !settings.country.is_empty() {
        sources.push(Source::Tor { retry: false });
    }
    // Discovery can span a handover. An empty list from a disappearing
    // IPv6 path must not end the user's search on the replacement network.
    if protector.network_generation() != generation {
        return Err(TransportError::UnderlyingNetworkChanged);
    }
    telemetry.region_sources(sources.iter().map(Source::kind).collect());
    if sources.is_empty() {
        return Err(if !wrong.is_empty() {
            RegionError::WrongCountry
        } else if unavailable {
            RegionError::DirectoryUnavailable
        } else {
            RegionError::NoNodes
        }
        .into());
    }
    let interrupt = async {
        tokio::select! {
            _ = telemetry.startup_cancelled() => TransportError::TunnelClosed,
            _ = crate::netstack::wait_for_network_change(&protector, generation) => TransportError::UnderlyingNetworkChanged,
        }
    };
    tokio::pin!(interrupt);
    // Resolve dynamic user endpoints once. The Agent replaces authorized
    // batches on update, so independent lookups could withdraw a sibling's
    // authorization while it was opening its socket.
    let mut scoped = telemetry.clone();
    scoped.region_race = Some(crate::endpoint_race::RacePolicy::Strict);
    scoped.region_endpoints = tokio::select! {
        biased;
        error = &mut interrupt => return Err(error),
        _ = tokio::time::sleep_until(round.expires) => return Err(RegionError::Timeout.into()),
        endpoints = resolve(profile, identity, &protector, grant) => endpoints?,
    };
    if protector.network_generation() != generation {
        return Err(TransportError::UnderlyingNetworkChanged);
    }
    // An independently verified automatic endpoint can win inside this
    // helper. Exhaustion still vetoes the whole Smart round.
    let mut tor_telemetry = scoped.clone();
    tor_telemetry.region_race = Some(crate::endpoint_race::RacePolicy::Automatic);
    let winner = race::run(
        sources,
        round,
        Source::attempt_slice,
        |source, cancel, deadline| {
            telemetry.region_attempt_started();
            let attempt = Attempt {
                profile,
                identity,
                protector: protector.clone(),
                telemetry: if matches!(source, Source::Tor { .. }) {
                    &tor_telemetry
                } else {
                    &scoped
                },
                generation,
                cancel,
                deadline,
                source: source.kind(),
            };
            Box::pin(dial(source, attempt, settings, store, cache_dir, &wrong))
        },
        interrupt,
    )
    .await?;
    if telemetry.startup_is_cancelled() || generation != protector.network_generation() {
        winner.shutdown().await;
        return Err(TransportError::TunnelClosed);
    }
    Ok(winner)
}

async fn dial(
    source: Source,
    attempt: Attempt<'_>,
    settings: &ExitRegionSettings,
    store: &CatalogueStore,
    cache_dir: &std::path::Path,
    wrong: &std::collections::HashSet<String>,
) -> (Option<Source>, Admission) {
    let mut selection = Selection {
        settings,
        store,
        manual: None,
        candidates: None,
        tor_retry: false,
        wrong: wrong.clone(),
    };
    let opened_by = |result: Admission, helper: Option<String>| {
        result.map(|admitted| Admitted { helper, ..admitted })
    };
    match source {
        Source::Preset(region) => {
            let result = Box::pin(attempt.run_preset(region)).await;
            (None, opened_by(result, Some(PRESET.into())))
        }
        Source::Gate(nodes) => {
            selection.candidates = nodes;
            let result = Box::pin(attempt.run(&mut selection)).await;
            let mut nodes = selection.candidates.unwrap_or_default();
            let node = nodes.next().map(|node| node.id);
            let next = (nodes.len() > 0).then_some(Source::Gate(Some(nodes)));
            (next, opened_by(result, node))
        }
        Source::Tor { retry } => {
            selection.tor_retry = retry;
            let Ok((_, prepared)) = voidline_core::chain_exit::tor_selection(
                Some(&settings.country),
                Some(cache_dir.to_path_buf()),
            ) else {
                return (None, Err(RegionError::HelperUnavailable.into()));
            };
            selection.manual = Some(&prepared);
            let result = Box::pin(attempt.run(&mut selection)).await;
            // A fast transient Tor failure may leave time and slots in the same
            // round; retry with the remaining budget instead of ending at once.
            let retry = result.is_err().then_some(Source::Tor { retry: true });
            (retry, opened_by(result, Some("tor".into())))
        }
        #[cfg(feature = "wireguard")]
        Source::Proton(accounts, mut nodes) => {
            let Some(candidate) = nodes.next() else {
                return (None, Err(RegionError::NoNodes.into()));
            };
            let server = candidate.server().to_owned();
            let reader = accounts.clone();
            let prepared = tokio::task::spawn_blocking(move || reader.prepare(candidate)).await;
            let next = (nodes.len() > 0).then_some(Source::Proton(accounts, nodes));
            let Ok(Some(prepared)) = prepared else {
                return (next, Err(RegionError::HelperUnavailable.into()));
            };
            if attempt.cancel.is_cancelled() {
                return (None, Err(TransportError::TunnelClosed));
            }
            selection.manual = Some(&prepared);
            let result = Box::pin(attempt.run(&mut selection)).await;
            (next, opened_by(result, Some(server)))
        }
    }
}

pub(crate) struct Endpoints {
    pub generation: u64,
    pub candidates: Vec<SocketAddr>,
    pub fallback: Option<SocketAddr>,
}

pub(super) async fn resolve(
    profile: &Profile,
    identity: &MasqueTlsIdentity,
    protector: &Arc<dyn SocketProtector>,
    grant: &mut CandidateGrant,
) -> Result<Option<Arc<Endpoints>>, TransportError> {
    if profile.endpoint.subscription_id.is_some() {
        if let Some(sub) = &profile.subscription_endpoint
            && let voidline_core::endpoint_subscriptions::SubscriptionEndpointHost::Domain(host) =
                &sub.host
        {
            let generation = protector.network_generation();
            let candidates = crate::endpoint_subscription::resolve_domain(
                profile,
                host,
                sub.effective_port(profile.endpoint.port),
                protector,
                generation,
                grant,
            )
            .await?;
            return Ok(Some(Arc::new(Endpoints {
                generation: generation.unwrap_or_default(),
                candidates,
                fallback: None,
            })));
        }
    } else if profile.endpoint.preset_region.is_some() {
        let generation = protector.network_generation().unwrap_or_default();
        let (candidates, fallback) =
            match crate::endpoint_preset::resolve(profile, identity, protector, grant).await {
                Ok(resolved) => (
                    resolved.candidates,
                    (profile.ip_policy == IpPolicy::PreferIpv6)
                        .then(|| profile.endpoint.ipv4_socket()),
                ),
                Err(error) if crate::endpoint_preset::may_fallback(profile, &error) => {
                    (vec![profile.endpoint.ipv4_socket()], None)
                }
                Err(error) => return Err(error),
            };
        return Ok(Some(Arc::new(Endpoints {
            generation,
            candidates,
            fallback,
        })));
    }
    Ok(None)
}
