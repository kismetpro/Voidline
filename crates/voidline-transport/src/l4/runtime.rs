use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr};
use std::sync::Arc;
use tokio::task::JoinHandle;
use tokio_util::sync::CancellationToken;
use voidline_core::vpngate::FinalNetworkParameters;
use voidline_core::{Profile, ProxyDnsMode};

use super::L4Client;
use super::tun::TunBridge;
use crate::dns::Resolver;
use crate::dns_stream::StreamDns;
use crate::geo_direct::GeoDirectPolicy;
use crate::h2::{MasqueTlsIdentity, TransportError};
use crate::http_proxy::HttpProxyFrontend;
use crate::masque_runtime::{FrontendSpec, listeners_overlap};
use crate::netstack::{
    ManagedTunnelMonitor, ProxyPerformanceSnapshot, RuntimeHealth, TrafficCounters,
};
use crate::pin_refresh::EndpointPinRefresher;
use crate::socket::SocketProtector;
use crate::socks5::Socks5Frontend;
use crate::tcp::{ProxyServices, TcpDialer};
use crate::telemetry::ConnectionTelemetry;

#[cfg(test)]
#[path = "runtime/direct_dns_tests.rs"]
mod direct_dns_tests;

#[cfg(test)]
mod proxy_quality_tests;

/// Account-bound stream frontends, shared by L4 and final HTTP/SOCKS5 exits.
pub(crate) struct L4Runtime {
    pub(crate) client: Arc<crate::stream_client::StreamClient>,
    pub(crate) monitor: ManagedTunnelMonitor,
    pub(crate) bridge: Option<TunBridge>,
    pub(crate) assigned_ipv4: Ipv4Addr,
    pub(crate) assigned_ipv6: Ipv6Addr,
    socks5: Option<Socks5Frontend>,
    http: Option<HttpProxyFrontend>,
    socks5_spec: Option<FrontendSpec>,
    http_spec: Option<FrontendSpec>,
    listeners: Vec<SocketAddr>,
    dns: Arc<StreamDns>,
    warp_dns_servers: Vec<IpAddr>,
    warp_ipv4_only: bool,
    services: ProxyServices,
    cancellation: CancellationToken,
    tasks: Vec<JoinHandle<()>>,
}

impl L4Runtime {
    pub(crate) fn proxy_services(&self) -> ProxyServices {
        self.services.clone()
    }
    pub(crate) fn ads_policy(&self) -> &GeoDirectPolicy {
        &self.services.geo_policy
    }
    pub(crate) fn update_traffic_policy(&self, disable_quic: bool) {
        self.services
            .traffic_policy
            .set_disable_quic(disable_quic || self.client.has_final_exit());
    }
    pub(crate) fn internal_network(&self) -> crate::InternalNetwork {
        crate::InternalNetwork::for_streams(
            self.client.clone(),
            self.client.health.clone(),
            self.cancellation.clone(),
        )
        .with_resolver(
            Resolver::for_streams(
                self.dns.clone(),
                self.warp_dns_servers.clone(),
                ProxyDnsMode::Remote,
                self.services.protector.clone(),
            )
            .with_warp_dns(self.services.resolver.final_doh())
            .with_warp_ipv4_only(self.warp_ipv4_only),
        )
    }
    pub(crate) async fn start_with_telemetry(
        profile: &Profile,
        identity: MasqueTlsIdentity,
        protector: Arc<dyn SocketProtector>,
        pin_refresher: Option<Arc<dyn EndpointPinRefresher>>,
        geo_policy: Arc<GeoDirectPolicy>,
        telemetry: ConnectionTelemetry,
    ) -> Result<Self, TransportError> {
        profile
            .validate()
            .map_err(|_| TransportError::UnsupportedOperatingMode)?;
        if matches!(
            identity.provider.as_ref(),
            Some(voidline_core::IdentityProvider::ZeroTrust { .. })
        ) && !voidline_core::ManagedEndpointIps::from_endpoint(&profile.endpoint)
            .matches_zero_trust_contract()
        {
            return Err(TransportError::InvalidIdentity);
        }
        crate::encrypted_dns::validate_direct_dns_support(&profile.direct_dns)?;
        crate::encrypted_dns::validate_warp_dns_support(profile)?;
        profile
            .proxy
            .listener_credentials()
            .map_err(|_| TransportError::InvalidIdentity)?;
        let cancellation = CancellationToken::new();
        let startup_guard = cancellation.clone().drop_guard();
        let quality = telemetry.network_quality();
        quality.use_stream_data_plane();
        let protector = crate::encrypted_dns::configure_direct_dns(
            &profile.direct_dns,
            protector,
            quality.clone(),
            &cancellation,
        )?;
        if profile.frontends.tunnel
            && geo_policy.needs_direct_dns()
            && protector.direct_dns_resolver().is_none()
            && protector.physical_dns_servers().is_empty()
        {
            return Err(TransportError::Dns(
                "physical DNS unavailable for configured direct routes".to_owned(),
            ));
        }
        let ipv4 = identity.assigned_ipv4;
        let ipv6 = identity.assigned_ipv6;
        let counters = Arc::new(TrafficCounters::default());
        let client = L4Client::start(
            profile.clone(),
            identity,
            protector.clone(),
            pin_refresher,
            telemetry.clone(),
            counters.clone(),
            &cancellation,
        )
        .await
        .map_err(super::transport_error)?;
        let client = crate::stream_client::StreamClient::l4(client);
        let runtime = Self::finish(
            profile,
            client,
            (ipv4, ipv6),
            protector,
            geo_policy,
            cancellation,
            telemetry,
            None,
            false,
            counters,
        )
        .await?;
        startup_guard.disarm();
        Ok(runtime)
    }

    #[expect(
        clippy::too_many_arguments,
        reason = "shared frontend construction retains exact runtime ownership"
    )]
    async fn finish(
        profile: &Profile,
        client: Arc<crate::stream_client::StreamClient>,
        (ipv4, ipv6): (Ipv4Addr, Ipv6Addr),
        protector: Arc<dyn SocketProtector>,
        geo_policy: Arc<GeoDirectPolicy>,
        cancellation: CancellationToken,
        telemetry: ConnectionTelemetry,
        underlay_quality: Option<crate::NetworkQualityTelemetry>,
        proxy_doh: bool,
        counters: Arc<TrafficCounters>,
    ) -> Result<Self, TransportError> {
        let quality = telemetry.network_quality();
        let socks_bound = profile
            .frontends
            .socks5
            .then(|| Socks5Frontend::prebind(profile))
            .transpose()?;
        let http_bound = profile
            .frontends
            .http
            .then(|| HttpProxyFrontend::prebind(profile))
            .transpose()?;
        let (quality_rx, sampler) = match underlay_quality {
            Some(underlay) => crate::network_quality::spawn_external_packet_quality_sampler(
                quality.clone(),
                underlay,
                counters.clone(),
                cancellation.child_token(),
            ),
            None => crate::network_quality::spawn_network_quality_sampler_with_counters(
                quality.clone(),
                counters.clone(),
                cancellation.child_token(),
            ),
        };
        let sampler = tokio_util::task::AbortOnDropHandle::new(sampler);
        let dialer: Arc<dyn TcpDialer> = client.clone();
        let dns = Arc::new(StreamDns::new(
            dialer.clone(),
            protector.clone(),
            cancellation.child_token(),
            client.metrics.clone(),
        ));
        let pool = dns.clone();
        let pool_cancel = cancellation.child_token();
        let perf = client.metrics.performance.clone();
        let pool_maintenance = tokio_util::task::AbortOnDropHandle::new(tokio::spawn(async move {
            let mut tick = tokio::time::interval(std::time::Duration::from_secs(1));
            tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
            loop {
                tokio::select! {
                    _ = pool_cancel.cancelled() => break,
                    _ = tick.tick() => { pool.prune(); perf.sample(); },
                }
            }
        }));
        let tunnel_families = super::TunnelFamilies::from_assigned(ipv4, profile.exit_ipv6(ipv6));
        let servers = dns_servers(profile, client.proxy.as_deref());
        let mut doh = proxy_doh
            .then(|| {
                crate::encrypted_dns::FinalDohResolver::for_families(
                    tunnel_families,
                    dialer.clone(),
                    protector.clone(),
                    quality.clone(),
                    &cancellation,
                    client.budget.clone(),
                )
            })
            .transpose()
            .map_err(|error| TransportError::Dns(error.to_string()))?;
        if !client.has_final_exit() && profile.uses_encrypted_warp_dns() {
            doh = Some(
                crate::encrypted_dns::FinalDohResolver::for_warp(
                    &profile.warp_dns,
                    Resolver::for_streams(
                        dns.clone(),
                        profile.dns_servers.clone(),
                        ProxyDnsMode::Remote,
                        protector.clone(),
                    )
                    .with_warp_ipv4_only(profile.uses_ipv4_only_warp_exit()),
                    dialer.clone(),
                    protector.clone(),
                    quality.clone(),
                    &cancellation,
                    client.budget.clone(),
                )
                .map_err(|error| TransportError::Dns(error.to_string()))?,
            );
        }
        if let Some(exit) = client.final_exit() {
            exit.status_sender().send_modify(|status| {
                status.final_dns_transport = Some(if doh.is_some() { "doh" } else { "tcp" }.into())
            });
            tracing::info!(
                dns_transport = if doh.is_some() { "doh" } else { "tcp" },
                "Final stream exit DNS configured"
            );
        }
        let resolver = Resolver::for_streams(
            dns.clone(),
            servers,
            profile.proxy.dns_mode,
            protector.clone(),
        );
        let resolver = if client.has_final_exit() {
            resolver.with_doh(doh)
        } else {
            resolver
                .with_warp_dns(doh)
                .with_warp_ipv4_only(profile.uses_ipv4_only_warp_exit())
        };
        let services = ProxyServices {
            telemetry: telemetry.clone(),
            traffic_policy: Arc::new(crate::application_traffic::ApplicationTrafficPolicy::new(
                profile.disable_quic || client.has_final_exit(),
            )),
            admission: Some(Arc::new(crate::tcp::FrontendAdmission::new(
                client.budget.clone(),
                super::Limits::platform().active + super::Limits::platform().pending,
            ))),
            dialer,
            udp: client
                .proxy
                .as_ref()
                .filter(|p| {
                    p.network.supports_udp()
                        && p.config.protocol == voidline_core::chain_exit::ChainProtocol::Socks5
                })
                .map(|p| {
                    Arc::new(crate::proxy_udp::SocksFactory(p.clone()))
                        as Arc<dyn crate::proxy_udp::UdpFactory>
                })
                .or_else(|| {
                    (client.has_final_exit()
                        && profile.data_plane != voidline_core::DataPlaneMode::L4Proxy)
                        .then(|| {
                            Arc::new(crate::proxy_udp::DirectOnly)
                                as Arc<dyn crate::proxy_udp::UdpFactory>
                        })
                }),
            resolver,
            protector,
            geo_policy,
            counters: counters.clone(),
            cancellation: cancellation.clone(),
            health: client.health.clone(),
        };
        let bridge = if profile.frontends.tunnel {
            Some(
                TunBridge::start(
                    profile,
                    services.clone(),
                    dns.clone(),
                    client.budget.clone(),
                    client.metrics.clone(),
                    quality,
                    tunnel_families,
                )
                .await?,
            )
        } else {
            None
        };
        let socks5 = socks_bound
            .map(|bound| Socks5Frontend::activate_services(profile, services.clone(), bound))
            .transpose()?;
        let http = http_bound
            .map(|bound| HttpProxyFrontend::activate_services(profile, services.clone(), bound))
            .transpose()?;
        let socks5_spec = socks5
            .as_ref()
            .and_then(|f| FrontendSpec::from_socks5_frontend(f, profile));
        let http_spec = http
            .as_ref()
            .and_then(|f| FrontendSpec::from_http_frontend(f, profile));
        let monitor = ManagedTunnelMonitor::for_streams(
            client.health.clone(),
            counters,
            telemetry,
            quality_rx,
        );
        let mut runtime = Self {
            client,
            monitor,
            bridge,
            assigned_ipv4: ipv4,
            assigned_ipv6: ipv6,
            socks5,
            http,
            socks5_spec,
            http_spec,
            listeners: Vec::new(),
            dns,
            warp_dns_servers: profile.dns_servers.clone(),
            warp_ipv4_only: profile.uses_ipv4_only_warp_exit(),
            services,
            cancellation,
            tasks: vec![sampler.detach(), pool_maintenance.detach()],
        };
        runtime.refresh_listeners();
        Ok(runtime)
    }

    #[expect(
        clippy::too_many_arguments,
        reason = "final proxy startup carries its underlay, credentials and admission deadline"
    )]
    pub(crate) async fn start_proxy(
        profile: &Profile,
        prepared: &voidline_core::vpngate::PreparedProfile,
        network: crate::InternalNetwork,
        underlay_quality: crate::NetworkQualityTelemetry,
        exit: &FinalNetworkParameters,
        protector: Arc<dyn SocketProtector>,
        geo_policy: Arc<GeoDirectPolicy>,
        status: Option<tokio::sync::watch::Sender<voidline_core::vpngate::GateStatus>>,
        startup_cancel: &CancellationToken,
        deadline: tokio::time::Instant,
        // A continuous start serves its listeners at once and checks the
        // server in the background. The value tells whether the server already
        // worked in this connection.
        continuous: Option<bool>,
    ) -> Result<Self, TransportError> {
        let recovering = continuous.unwrap_or_default();
        let continuous = continuous.is_some();
        let prepared_state = prepare_stream_exit(profile, &underlay_quality, protector)?;
        let PrepareStreamExit {
            cancellation,
            guard,
            telemetry,
            quality,
            protector,
            counters,
            metrics,
            budget,
        } = prepared_state;
        let proxy_result = if continuous {
            crate::proxy_exit::ProxyDialer::prepare(
                prepared,
                network.clone(),
                status,
                cancellation.clone(),
                budget.clone(),
                counters.clone(),
            )
        } else {
            tokio::select! {
                biased;
                _ = startup_cancel.cancelled() => return Err(TransportError::TunnelClosed),
                result = crate::proxy_exit::ProxyDialer::start(prepared, network.clone(), status, cancellation.clone(), budget.clone(), counters.clone(), deadline) => result,
            }
        };
        let proxy = proxy_result.map_err(|e| {
            TransportError::VpnGate(match e {
                crate::tcp::DialError::Rejected(407) => {
                    voidline_core::vpngate::GateFailure::Authentication
                }
                crate::tcp::DialError::Protocol => voidline_core::vpngate::GateFailure::Protocol,
                crate::tcp::DialError::InvalidTarget => {
                    voidline_core::vpngate::GateFailure::Configuration
                }
                _ => voidline_core::vpngate::GateFailure::Transport,
            })
        })?;
        let initial_health = if continuous {
            RuntimeHealth::Connecting {
                requested: network.health_snapshot().path(),
                attempt: 0,
            }
        } else {
            network.health_snapshot()
        };
        let proxy_doh = proxy.config.uses_doh(profile);
        let effective = crate::data_plane::proxy_exit_profile(profile, exit, &proxy.config);
        let runtime = start_stream_exit(
            &effective,
            network,
            underlay_quality,
            exit,
            protector,
            geo_policy,
            cancellation,
            telemetry,
            quality,
            proxy_doh,
            counters,
            budget,
            metrics,
            crate::stream_client::FinalExit::Proxy(proxy),
            initial_health,
            continuous,
            recovering,
        )
        .await?;
        guard.disarm();
        Ok(runtime)
    }

    #[expect(
        clippy::too_many_arguments,
        reason = "final Tor startup carries its underlay, identity and admission deadline"
    )]
    pub(crate) async fn start_tor(
        profile: &Profile,
        prepared: &voidline_core::vpngate::PreparedProfile,
        network: crate::InternalNetwork,
        underlay_quality: crate::NetworkQualityTelemetry,
        exit: &FinalNetworkParameters,
        protector: Arc<dyn SocketProtector>,
        geo_policy: Arc<GeoDirectPolicy>,
        status: Option<tokio::sync::watch::Sender<voidline_core::vpngate::GateStatus>>,
        startup_cancel: &CancellationToken,
        deadline: tokio::time::Instant,
    ) -> Result<Self, TransportError> {
        let prepared_state = prepare_stream_exit(profile, &underlay_quality, protector)?;
        let PrepareStreamExit {
            cancellation,
            guard,
            telemetry,
            quality,
            protector,
            counters,
            metrics,
            budget,
        } = prepared_state;
        let dial_result = tokio::select! {
            biased;
            _ = startup_cancel.cancelled() => return Err(TransportError::TunnelClosed),
            result = crate::tor_exit::TorExitDialer::start(
                prepared,
                network.clone(),
                status,
                cancellation.clone(),
                budget.clone(),
                counters.clone(),
                deadline,
            ) => result,
        };
        let dialer = dial_result.map_err(|e| {
            TransportError::VpnGate(match e {
                crate::tcp::DialError::Rejected(407) => {
                    voidline_core::vpngate::GateFailure::Authentication
                }
                crate::tcp::DialError::Protocol => voidline_core::vpngate::GateFailure::Protocol,
                crate::tcp::DialError::InvalidTarget => {
                    voidline_core::vpngate::GateFailure::Configuration
                }
                _ => voidline_core::vpngate::GateFailure::Transport,
            })
        })?;
        let initial_health = network.health_snapshot();
        let proxy_doh = matches!(
            profile.proxy.dns_mode,
            ProxyDnsMode::Remote | ProxyDnsMode::EdgeResolved
        ) && profile.dns_servers
            == [
                IpAddr::V4(voidline_core::config::DEFAULT_DNS_V4),
                IpAddr::V6(voidline_core::config::DEFAULT_DNS_V6),
            ];
        let effective = crate::data_plane::tor_exit_profile(profile, exit);
        let runtime = start_stream_exit(
            &effective,
            network,
            underlay_quality,
            exit,
            protector,
            geo_policy,
            cancellation,
            telemetry,
            quality,
            proxy_doh,
            counters,
            budget,
            metrics,
            crate::stream_client::FinalExit::Tor(dialer),
            initial_health,
            false,
            false,
        )
        .await?;
        guard.disarm();
        Ok(runtime)
    }

    fn services_for(&self, profile: &Profile) -> ProxyServices {
        let mut services = self.services.clone();
        services.resolver = Resolver::for_streams(
            self.dns.clone(),
            dns_servers(profile, self.client.proxy.as_deref()),
            profile.proxy.dns_mode,
            services.protector.clone(),
        );
        services.resolver = if self.client.has_final_exit() {
            services
                .resolver
                .with_doh(self.services.resolver.final_doh())
        } else {
            services
                .resolver
                .with_warp_dns(self.services.resolver.final_doh())
                .with_warp_ipv4_only(self.warp_ipv4_only)
        };
        services
    }

    pub(crate) async fn reconfigure_frontends(
        &mut self,
        profile: &Profile,
    ) -> Result<(), TransportError> {
        if (profile.frontends.socks5 || profile.frontends.http)
            && let Err(error) = profile.proxy.listener_credentials()
        {
            self.refresh_listeners();
            return Err(if profile.frontends.socks5 {
                TransportError::Socks5(error.to_string())
            } else {
                TransportError::HttpProxy(error.to_string())
            });
        }

        let keep_socks5 = profile.frontends.socks5
            && self.socks5.is_some()
            && self.socks5_spec.as_ref() == FrontendSpec::from_socks5_profile(profile).as_ref();
        let keep_http = profile.frontends.http
            && self.http.is_some()
            && self.http_spec.as_ref() == FrontendSpec::from_http_profile(profile).as_ref();

        let add_socks5 = profile.frontends.socks5 && !keep_socks5;
        let add_http = profile.frontends.http && !keep_http;
        let socks5_rebind_same = add_socks5
            && self.socks5.as_ref().is_some_and(|frontend| {
                listeners_overlap(frontend.listeners(), &profile.proxy.socks5_listeners)
            });
        let http_rebind_same = add_http
            && self.http.as_ref().is_some_and(|frontend| {
                listeners_overlap(frontend.listeners(), &profile.proxy.http_listeners)
            });

        let mut socks5_bound = None;
        if add_socks5 && !socks5_rebind_same {
            match Socks5Frontend::prebind(profile) {
                Ok(bound) => socks5_bound = Some(bound),
                Err(error) => {
                    self.refresh_listeners();
                    return Err(error);
                }
            }
        }
        let mut http_bound = None;
        if add_http && !http_rebind_same {
            match HttpProxyFrontend::prebind(profile) {
                Ok(bound) => http_bound = Some(bound),
                Err(error) => {
                    self.refresh_listeners();
                    return Err(error);
                }
            }
        }

        if socks5_rebind_same && let Some(mut frontend) = self.socks5.take() {
            self.socks5_spec.take();
            frontend.shutdown().await;
        }
        if http_rebind_same && let Some(mut frontend) = self.http.take() {
            self.http_spec.take();
            frontend.shutdown().await;
        }

        if add_socks5 && socks5_rebind_same {
            match Socks5Frontend::prebind(profile) {
                Ok(bound) => socks5_bound = Some(bound),
                Err(error) => {
                    self.refresh_listeners();
                    return Err(error);
                }
            }
        }
        if add_http && http_rebind_same {
            match HttpProxyFrontend::prebind(profile) {
                Ok(bound) => http_bound = Some(bound),
                Err(error) => {
                    self.refresh_listeners();
                    return Err(error);
                }
            }
        }

        if !keep_socks5
            && !socks5_rebind_same
            && let Some(mut frontend) = self.socks5.take()
        {
            self.socks5_spec.take();
            frontend.shutdown().await;
        }
        if !keep_http
            && !http_rebind_same
            && let Some(mut frontend) = self.http.take()
        {
            self.http_spec.take();
            frontend.shutdown().await;
        }

        if let Some(bound) = socks5_bound {
            match Socks5Frontend::activate_services(profile, self.services_for(profile), bound) {
                Ok(frontend) => {
                    self.socks5_spec = FrontendSpec::from_socks5_frontend(&frontend, profile);
                    self.socks5 = Some(frontend);
                }
                Err(error) => {
                    self.refresh_listeners();
                    return Err(error);
                }
            }
        }
        if let Some(bound) = http_bound {
            match HttpProxyFrontend::activate_services(profile, self.services_for(profile), bound) {
                Ok(frontend) => {
                    self.http_spec = FrontendSpec::from_http_frontend(&frontend, profile);
                    self.http = Some(frontend);
                }
                Err(error) => {
                    self.refresh_listeners();
                    return Err(error);
                }
            }
        }

        self.refresh_listeners();
        tokio::task::yield_now().await;
        if let Some(message) = self.socks5.as_ref().and_then(Socks5Frontend::failure) {
            return Err(TransportError::Socks5(message));
        }
        if let Some(message) = self.http.as_ref().and_then(HttpProxyFrontend::failure) {
            return Err(TransportError::HttpProxy(message));
        }
        Ok(())
    }

    fn refresh_listeners(&mut self) {
        self.listeners = self
            .socks5
            .iter()
            .flat_map(|frontend| frontend.listeners().iter().copied())
            .chain(
                self.http
                    .iter()
                    .flat_map(|frontend| frontend.listeners().iter().copied()),
            )
            .collect();
    }

    pub(crate) fn listeners(&self) -> &[SocketAddr] {
        &self.listeners
    }
    pub(crate) fn socks5_listeners(&self) -> &[SocketAddr] {
        self.socks5.as_ref().map_or(&[], |f| f.listeners())
    }
    pub(crate) fn http_listeners(&self) -> &[SocketAddr] {
        self.http.as_ref().map_or(&[], |f| f.listeners())
    }
    pub(crate) fn performance(&self) -> ProxyPerformanceSnapshot {
        let mut result = ProxyPerformanceSnapshot::default();
        if let Some(http) = &self.http {
            http.augment_performance(&mut result);
        }
        result
    }
    pub(crate) fn failure(&self) -> Option<String> {
        self.socks5
            .as_ref()
            .and_then(Socks5Frontend::failure)
            .or_else(|| self.http.as_ref().and_then(HttpProxyFrontend::failure))
            .or_else(|| match self.monitor.health() {
                RuntimeHealth::Failed { message, .. } => Some(message),
                _ => None,
            })
    }
    pub(crate) fn diagnostic_dns_context(&self) -> (Arc<dyn SocketProtector>, CancellationToken) {
        (self.services.protector.clone(), self.cancellation.clone())
    }
    pub(crate) fn cancel_immediately(&mut self) {
        if let Some(frontend) = self.socks5.as_mut() {
            frontend.cancel_immediately();
        }
        if let Some(frontend) = self.http.as_mut() {
            frontend.cancel_immediately();
        }
        if let Some(bridge) = self.bridge.as_ref() {
            bridge.cancel();
        }
        self.cancellation.cancel();
        self.client.cancel();
    }
    pub(crate) fn quiesce_frontends(&mut self) {
        if let Some(frontend) = self.socks5.as_mut() {
            frontend.cancel_immediately();
        }
        if let Some(frontend) = self.http.as_mut() {
            frontend.cancel_immediately();
        }
        if let Some(bridge) = &self.bridge {
            bridge.cancel();
        }
        self.listeners.clear();
    }
    pub(crate) async fn suspend_frontends(&mut self) {
        self.quiesce_frontends();
        if let Some(mut frontend) = self.socks5.take() {
            frontend.shutdown().await;
        }
        if let Some(mut frontend) = self.http.take() {
            frontend.shutdown().await;
        }
        if let Some(mut bridge) = self.bridge.take() {
            bridge.shutdown().await;
        }
        self.socks5_spec = None;
        self.http_spec = None;
    }
    pub(crate) async fn prepare_tun(&mut self, profile: &Profile) -> Result<(), TransportError> {
        if profile.frontends.tunnel && self.bridge.is_none() {
            self.bridge = Some(
                TunBridge::start(
                    profile,
                    self.services_for(profile),
                    self.dns.clone(),
                    self.client.budget.clone(),
                    self.client.metrics.clone(),
                    self.monitor.network_quality_telemetry(),
                    super::TunnelFamilies::from_assigned(
                        self.assigned_ipv4,
                        profile.exit_ipv6(self.assigned_ipv6),
                    ),
                )
                .await?,
            );
        }
        Ok(())
    }
    pub(crate) async fn shutdown(&mut self) {
        self.cancel_immediately();
        if let Some(frontend) = self.socks5.as_mut() {
            frontend.shutdown().await;
        }
        if let Some(frontend) = self.http.as_mut() {
            frontend.shutdown().await;
        }
        if let Some(bridge) = self.bridge.as_mut() {
            bridge.shutdown().await;
        }
        self.bridge.take();
        self.dns.clear();
        self.client.shutdown().await;
        for task in self.tasks.drain(..) {
            task.abort();
            let _ = task.await;
        }
    }
}
impl Drop for L4Runtime {
    fn drop(&mut self) {
        self.cancel_immediately();
        for task in &self.tasks {
            task.abort();
        }
    }
}

fn dns_servers(profile: &Profile, proxy: Option<&crate::proxy_exit::ProxyDialer>) -> Vec<IpAddr> {
    // Explicit chain DNS takes precedence over legacy listener settings.
    // The effective profile already contains the filtered exit servers.
    if profile.proxy.dns_mode == ProxyDnsMode::LocalConfigured
        && proxy.is_none_or(|proxy| proxy.config.dns_servers.is_empty())
    {
        profile.proxy.dns_servers.clone()
    } else {
        profile.dns_servers.clone()
    }
}

struct PrepareStreamExit {
    cancellation: CancellationToken,
    guard: tokio_util::sync::DropGuard,
    telemetry: ConnectionTelemetry,
    quality: crate::NetworkQualityTelemetry,
    protector: Arc<dyn SocketProtector>,
    counters: Arc<TrafficCounters>,
    metrics: Arc<super::L4Metrics>,
    budget: Arc<super::BufferBudget>,
}

fn prepare_stream_exit(
    profile: &Profile,
    underlay_quality: &crate::NetworkQualityTelemetry,
    protector: Arc<dyn SocketProtector>,
) -> Result<PrepareStreamExit, TransportError> {
    crate::encrypted_dns::validate_direct_dns_support(&profile.direct_dns)?;
    let cancellation = CancellationToken::new();
    let guard = cancellation.clone().drop_guard();
    let telemetry = ConnectionTelemetry::with_features(
        crate::telemetry::CONNECTION_TIMELINE_CAPACITY,
        underlay_quality.features(),
    );
    let quality = telemetry.network_quality();
    quality.use_stream_data_plane();
    let protector = crate::encrypted_dns::configure_direct_dns(
        &profile.direct_dns,
        protector,
        quality.clone(),
        &cancellation,
    )?;
    let counters = Arc::new(TrafficCounters::default());
    let metrics = Arc::new(super::L4Metrics::default());
    let budget = Arc::new(super::BufferBudget::new(
        super::Limits::platform().buffers,
        metrics.clone(),
        Arc::new(tokio::sync::Notify::new()),
    ));
    Ok(PrepareStreamExit {
        cancellation,
        guard,
        telemetry,
        quality,
        protector,
        counters,
        metrics,
        budget,
    })
}

#[expect(
    clippy::too_many_arguments,
    reason = "shared final stream exit construction owns its underlay, policy, budget and recovery"
)]
async fn start_stream_exit(
    effective: &Profile,
    network: crate::InternalNetwork,
    underlay_quality: crate::NetworkQualityTelemetry,
    exit: &FinalNetworkParameters,
    protector: Arc<dyn SocketProtector>,
    geo_policy: Arc<GeoDirectPolicy>,
    cancellation: CancellationToken,
    telemetry: ConnectionTelemetry,
    quality: crate::NetworkQualityTelemetry,
    proxy_doh: bool,
    counters: Arc<TrafficCounters>,
    budget: Arc<super::BufferBudget>,
    metrics: Arc<super::L4Metrics>,
    final_exit: crate::stream_client::FinalExit,
    initial_health: RuntimeHealth,
    continuous: bool,
    recovering: bool,
) -> Result<L4Runtime, TransportError> {
    // Capture the session before frontend setup can yield. A packet underlay
    // has no stream tag, and a watch can coalesce a complete WARP reconnect
    // into a single Connected update with a new reconnect count.
    let mut generation = network.control_generation();
    let (final_health, final_updates) = tokio::sync::watch::channel(initial_health);
    let (proxy, tor) = match &final_exit {
        crate::stream_client::FinalExit::Proxy(proxy) => (Some(proxy.clone()), None),
        crate::stream_client::FinalExit::Tor(tor) => (None, Some(tor.clone())),
    };
    let client = Arc::new(crate::stream_client::StreamClient {
        l4: None,
        proxy,
        tor,
        budget,
        metrics,
        health: final_updates,
    });
    let path = network.health_snapshot().path();
    quality.begin_connection(path.transport, path.endpoint_family);
    let mut runtime = L4Runtime::finish(
        effective,
        client,
        (
            exit.ipv4.unwrap_or(Ipv4Addr::UNSPECIFIED),
            exit.ipv6.unwrap_or(Ipv6Addr::UNSPECIFIED),
        ),
        protector,
        geo_policy,
        cancellation,
        telemetry,
        Some(underlay_quality),
        proxy_doh,
        counters,
    )
    .await?;
    let mut health = network.health();
    runtime.tasks.push(tokio::spawn(async move {
        use voidline_core::vpngate::{GateFailure, GateStage};
        let exit_cancel = final_exit.cancellation();
        let mut attempt = 0u32;
        let mut ever_ready = !continuous;
        let mut retries = crate::gate_selection::StartupRetries::new(recovering);
        loop {
            let state = health.borrow_and_update().clone();
            match &state {
                RuntimeHealth::Failed { .. } => {
                    final_exit.invalidate();
                    final_exit.status_sender().send_modify(|s| {
                        s.tcp_connect_verified = false;
                        s.warp_stage = Some("error".into());
                    });
                    final_health.send_replace(state);
                    final_exit.fail(GateFailure::Transport);
                    break;
                }
                RuntimeHealth::Connected { .. } => {
                    let current = network.control_generation();
                    if current != generation {
                        generation = current;
                        retries.interrupted();
                        final_exit.invalidate();
                    }
                    if !final_exit.is_verified() {
                        attempt = attempt.saturating_add(1);
                        retries.attempt();
                        final_health.send_replace(if !ever_ready {
                            RuntimeHealth::Connecting {
                                requested: state.path(),
                                attempt,
                            }
                        } else {
                            state.checking_exit(attempt)
                        });
                        let verified = tokio::select! {
                            biased;
                            _ = exit_cancel.cancelled() => break,
                            changed = network.session_changed(&mut health, current) => {
                                if changed.is_err() { break; }
                                continue;
                            },
                            result = final_exit.verify(tokio::time::Instant::now() + std::time::Duration::from_secs(10)) => result,
                        };
                        // Carry forward any path updates consumed during verification.
                        // A replacement can also arrive in the last poll of the dial.
                        let state = health.borrow_and_update().clone();
                        if !matches!(state, RuntimeHealth::Connected { .. })
                            || network.control_generation() != current
                        {
                            continue;
                        }
                        match verified {
                            Ok(()) => {
                                ever_ready = true;
                                final_health.send_replace(state);
                            }
                            Err(crate::tcp::DialError::Rejected(407)) => {
                                final_exit.fail(GateFailure::Authentication);
                                break;
                            }
                            Err(crate::tcp::DialError::Protocol | crate::tcp::DialError::InvalidTarget) => {
                                final_exit.fail(GateFailure::Protocol);
                                break;
                            }
                            Err(_) if !ever_ready && retries.exhausted() => {
                                final_exit.fail(GateFailure::Unreachable);
                                break;
                            }
                            Err(_) => {
                                final_exit.status_sender().send_modify(|s| {
                                    crate::vpngate::node_progress(s, &state, GateStage::Reconnecting);
                                });
                            }
                        }
                    } else {
                        final_health.send_replace(state);
                    }
                }
                _ => {
                    retries.interrupted();
                    final_exit.invalidate();
                    final_exit.status_sender().send_modify(|s| {
                        s.tcp_connect_verified = false;
                        crate::vpngate::node_progress(s, &state, GateStage::Reconnecting);
                    });
                    final_health.send_replace(state);
                }
            }
            tokio::select! {
                biased;
                _ = exit_cancel.cancelled() => break,
                changed = health.changed() => if changed.is_err() { break; },
                _ = tokio::time::sleep(voidline_core::recovery::RETRY_INTERVAL) => {},
            }
        }
    }));
    Ok(runtime)
}
