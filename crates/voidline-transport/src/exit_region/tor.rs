//! The TCP connection from a Tor exit to WARP is independent of both
//! the local carrier and the H3 socket that migrates back to this device.
use super::*;
use std::net::SocketAddr;
use voidline_core::{AutomaticEndpointPolicy, EndpointSelection, IdentityProvider, Transport};

const ATTEMPTS: usize = 3;
const H2_TIMEOUT: Duration = Duration::from_secs(25);

pub(super) enum Leg {
    Underlay,
    Helper,
    Target,
}

enum Targets {
    Fixed(SocketAddr),
    Automatic(Vec<SocketAddr>),
}

impl Targets {
    fn new(profile: &Profile, identity: &MasqueTlsIdentity) -> Result<Self, TransportError> {
        let endpoint = &profile.endpoint;
        if endpoint.selection != EndpointSelection::Automatic
            || endpoint.preset_region.is_some()
            || endpoint.subscription_id.is_some()
            || matches!(identity.provider, Some(IdentityProvider::ZeroTrust { .. }))
        {
            return Ok(Self::Fixed(endpoint.ipv4_socket()));
        }
        // Tor opens TCP/IPv4 remotely, even for an H3-only local underlay.
        // Use the same account pool, known seeds and exclusions as normal H2.
        let policy = AutomaticEndpointPolicy {
            pool: identity.endpoint_pool(),
            port: endpoint.port,
            ipv4: true,
            ipv6: false,
            tcp: true,
            udp: false,
        };
        let (ipv4, _) = crate::endpoint_race::h2_candidates(policy)?;
        let addresses = ipv4
            .into_iter()
            .rev()
            .filter(|peer| !crate::endpoint_race::excludes_dns_server(profile, *peer))
            .take(ATTEMPTS)
            .collect();
        Ok(Self::Automatic(addresses))
    }

    fn get(&self, index: usize) -> Option<SocketAddr> {
        match self {
            Self::Fixed(peer) => Some(*peer),
            Self::Automatic(peers) => peers.get(index).copied(),
        }
    }
}

impl Attempt<'_> {
    pub(super) fn record_tor_pin_failure(&self, leg: Leg, error: &TransportError) {
        if !matches!(error, TransportError::EndpointPinMismatch) {
            return;
        }
        let (detail, carrier, family) = match leg {
            Leg::Underlay => ("tor_warp_underlay", None, None),
            Leg::Helper => (
                "tor_helper_h2",
                Some(Transport::Http2),
                Some(AddressFamily::Ipv4),
            ),
            Leg::Target => ("tor_target_h3", Some(Transport::Http3), None),
        };
        self.telemetry.phase(
            crate::ConnectionEventType::CandidateRejected,
            Some(error.failure(carrier, family).with_sanitized_detail(detail)),
        );
    }

    pub(super) async fn connect_tor_h2(
        &self,
        private: &Profile,
        identity: &MasqueTlsIdentity,
        session: &crate::tor_exit::TorSession,
        country: Option<&str>,
        retry: bool,
    ) -> Result<crate::h2::H2Tunnel, TransportError> {
        let targets = Targets::new(private, identity)?;
        self.try_tor_streams(targets, retry, |peer, fresh| async move {
            let stream = session
                .connect_region(country, fresh, peer, self.deadline, &self.cancel)
                .await
                .map_err(|_| TransportError::from(RegionError::HelperUnavailable))?;
            crate::h2::connect_h2_over_stream(
                tokio_util::compat::FuturesAsyncReadCompatExt::compat(stream),
                peer,
                &private.endpoint.sni,
                identity,
                None,
                H2_TIMEOUT,
                &self.cancel,
            )
            .await
        })
        .await
    }

    async fn try_tor_streams<T, F>(
        &self,
        targets: Targets,
        retry: bool,
        mut connect: impl FnMut(SocketAddr, bool) -> F,
    ) -> Result<T, TransportError>
    where
        F: Future<Output = Result<T, TransportError>>,
    {
        let mut last = TransportError::from(RegionError::HelperUnavailable);
        let mut rejected = false;
        let mut attempts = 0;
        loop {
            if self.telemetry.startup_is_cancelled() {
                return Err(TransportError::TunnelClosed);
            }
            if self.generation != self.protector.network_generation() {
                return Err(TransportError::UnderlyingNetworkChanged);
            }
            // Both schedulers cancel the local token on expiry. Treat that
            // as exhaustion so an earlier rejection survives a slow sibling.
            if Instant::now() >= self.deadline {
                last = RegionError::Timeout.into();
                break;
            }
            if self.cancel.is_cancelled() {
                return Err(TransportError::TunnelClosed);
            }
            if attempts == ATTEMPTS {
                break;
            }
            let Some(peer) = targets.get(attempts) else {
                break;
            };
            let fresh = retry || attempts > 0;
            attempts += 1;
            match connect(peer, fresh).await {
                Ok(tunnel) => return Ok(tunnel),
                Err(error @ TransportError::EndpointPinMismatch) => {
                    self.record_tor_pin_failure(Leg::Helper, &error);
                    if matches!(targets, Targets::Fixed(_)) {
                        return Err(error);
                    }
                    rejected = true;
                }
                Err(error) if race::terminal(&error) => return Err(error),
                Err(error) => last = error,
            }
        }
        // A later timeout must not erase a rejected pin. The outer dial owns
        // the single authenticated refresh for the entire regional search.
        Err(if rejected {
            TransportError::EndpointPinMismatch
        } else {
            last
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::future::ready;
    use voidline_core::{ConsumerEntitlement, MasqueKeyPair};

    fn identity() -> MasqueTlsIdentity {
        let mut tls = super::super::tests::fixture_identity(
            &MasqueKeyPair::generate(),
            &MasqueKeyPair::generate(),
        );
        tls.provider = Some(IdentityProvider::Consumer);
        tls.entitlement = Some(ConsumerEntitlement::Free);
        tls
    }

    fn attempt<'a>(
        profile: &'a Profile,
        identity: &'a MasqueTlsIdentity,
        telemetry: &'a ConnectionTelemetry,
    ) -> Attempt<'a> {
        Attempt {
            profile,
            identity,
            telemetry,
            generation: None,
            source: "tor",
            protector: crate::socket::noop_socket_protector(),
            cancel: CancellationToken::new(),
            deadline: Instant::now() + Duration::from_secs(30),
        }
    }

    #[test]
    fn tor_h2_uses_the_account_pool_and_preserves_fixed_endpoints() {
        let mut tls = identity();
        let mut profile = Profile {
            transport: TransportPolicy::Http3,
            ip_policy: voidline_core::IpPolicy::Ipv6Only,
            ..Profile::default()
        };
        profile.endpoint.port = 8443;
        profile.endpoint.ipv4 = "162.159.198.1".parse().unwrap();
        let free = Targets::new(&profile, &tls).unwrap();
        assert_eq!(free.get(0), Some("162.159.198.2:8443".parse().unwrap()));
        assert_eq!(free.get(1), Some("162.159.199.2:8443".parse().unwrap()));
        profile.dns_servers.push(free.get(0).unwrap().ip());
        assert_eq!(Targets::new(&profile, &tls).unwrap().get(0), free.get(1));
        for tier in [Some(ConsumerEntitlement::WarpPlus), None] {
            tls.entitlement = tier;
            let plus = Targets::new(&profile, &tls).unwrap();
            assert_eq!(plus.get(0), free.get(1));
            for index in 0..ATTEMPTS {
                let peer = plus.get(index).unwrap();
                assert!(peer.ip().to_string().starts_with("162.159.199."));
                assert_ne!(
                    peer.ip(),
                    "162.159.199.1".parse::<std::net::IpAddr>().unwrap()
                );
            }
        }
        profile.endpoint.selection = EndpointSelection::Custom;
        let fixed = Targets::new(&profile, &tls).unwrap();
        assert!(matches!(fixed, Targets::Fixed(_)));
        assert_eq!(fixed.get(0), Some(profile.endpoint.ipv4_socket()));
    }

    // Only the Tor byte stream is simulated. Use the production pin callback
    // and CONNECT-IP client against two distinct TLS peers.
    async fn handshake(
        peer: SocketAddr,
        client: &MasqueTlsIdentity,
        server: &MasqueTlsIdentity,
        trusted: bool,
    ) -> Result<SocketAddr, TransportError> {
        use boring::ssl::{Ssl, SslAcceptor, SslMethod};

        let (stream, other) = tokio::io::duplex(65536);
        let mut acceptor = SslAcceptor::mozilla_intermediate_v5(SslMethod::tls()).unwrap();
        crate::h2::configure_client_identity_and_pin(&mut acceptor, server).unwrap();
        acceptor.set_alpn_select_callback(|_, _| Ok(b"h2"));
        let ssl = Ssl::new(&acceptor.build().context().to_owned()).unwrap();
        let serve = async move {
            let builder = tokio_boring::SslStreamBuilder::new(ssl, other);
            let tls = builder.accept().await;
            if let Ok(tls) = tls {
                let mut connection = h2::server::handshake(tls).await.unwrap();
                let (request, mut reply) = connection.accept().await.unwrap().unwrap();
                assert!(trusted);
                assert_eq!(request.method(), http::Method::CONNECT);
                let _send = reply.send_response(http::Response::new(()), false).unwrap();
                let _ = connection.accept().await;
            }
        };
        let dial = async {
            let tunnel = crate::h2::connect_h2_over_stream(
                stream,
                peer,
                "test.example",
                client,
                None,
                Duration::from_secs(5),
                &CancellationToken::new(),
            )
            .await?;
            tunnel.shutdown().await;
            Ok(peer)
        };
        let session = async { tokio::join!(dial, serve) };
        let (result, ()) = tokio::time::timeout(Duration::from_secs(12), session)
            .await
            .unwrap();
        result
    }

    #[tokio::test]
    async fn a_rejected_tor_peer_requires_an_independently_verified_alternative() {
        use super::super::tests::fixture_identity;

        let profile = Profile::default();
        let local = MasqueKeyPair::generate();
        let peer = MasqueKeyPair::generate();
        let mut tls = fixture_identity(&local, &peer);
        tls.entitlement = Some(ConsumerEntitlement::Free);
        let wrong = fixture_identity(&MasqueKeyPair::generate(), &local);
        let right = fixture_identity(&peer, &local);
        let telemetry = ConnectionTelemetry::default();
        let attempt = attempt(&profile, &tls, &telemetry);
        let mut streams = Vec::new();
        let winner = attempt
            .try_tor_streams(Targets::new(&profile, &tls).unwrap(), false, |ip, fresh| {
                streams.push((ip, fresh));
                let trusted = streams.len() == 2;
                handshake(ip, &tls, if trusted { &right } else { &wrong }, trusted)
            })
            .await
            .unwrap();
        assert_eq!(streams.len(), 2);
        assert!(!streams[0].1);
        assert_ne!(streams[0].0, winner);
        assert_eq!(streams[1], (winner, true));
        let snapshot = telemetry.snapshot();
        assert!(snapshot.metrics.last_failure_code.is_none());
        let event = &snapshot.events[0];
        assert_eq!(event.enrollment_round, Some(0));
        assert_eq!(
            event.failure.as_ref().unwrap().sanitized_detail.as_deref(),
            Some("tor_helper_h2")
        );
    }

    #[tokio::test(start_paused = true)]
    async fn helper_deadline_preserves_rejection_unless_startup_was_cancelled() {
        let profile = Profile::default();
        let tls = identity();
        for (rejected, stopped) in [(false, false), (true, false), (true, true)] {
            let telemetry = ConnectionTelemetry::default();
            let attempt = attempt(&profile, &tls, &telemetry);
            let mut calls = 0;
            let targets = Targets::new(&profile, &tls).unwrap();
            let run = attempt.try_tor_streams(targets, false, |_, fresh| {
                calls += 1;
                let cancel = attempt.cancel.clone();
                async move {
                    if rejected && !fresh {
                        return Err::<(), _>(TransportError::EndpointPinMismatch);
                    }
                    cancel.cancelled().await;
                    Err(TransportError::TunnelClosed)
                }
            });
            let expire = async {
                tokio::time::sleep_until(attempt.deadline).await;
                if stopped {
                    telemetry.cancel_startup();
                }
                attempt.cancel.cancel();
            };
            let (result, ()) = tokio::join!(run, expire);
            assert_eq!(calls, if rejected { 2 } else { 1 });
            if stopped {
                assert!(matches!(result, Err(TransportError::TunnelClosed)));
            } else if rejected {
                assert!(matches!(result, Err(TransportError::EndpointPinMismatch)));
            } else {
                assert!(matches!(
                    result,
                    Err(TransportError::ExitRegion(RegionError::Timeout))
                ));
            }
        }
    }

    #[tokio::test]
    async fn mixed_errors_preserve_pin_evidence_but_never_hide_authentication_or_cancellation() {
        let profile = Profile::default();
        let tls = identity();
        let telemetry = ConnectionTelemetry::default();
        let attempt = attempt(&profile, &tls, &telemetry);
        for (fixed, denied, max) in [(true, false, 1), (false, true, 2), (false, false, ATTEMPTS)] {
            let targets = if fixed {
                Targets::Fixed(profile.endpoint.ipv4_socket())
            } else {
                Targets::new(&profile, &tls).unwrap()
            };
            let mut calls = 0;
            let result = attempt
                .try_tor_streams(targets, true, |_, fresh| {
                    assert!(fresh);
                    calls += 1;
                    ready(Err::<(), _>(match calls {
                        1 => TransportError::EndpointPinMismatch,
                        2 if denied => TransportError::ConnectRejected(http::StatusCode::FORBIDDEN),
                        _ => TransportError::ConnectTimeout,
                    }))
                })
                .await;
            assert_eq!(calls, max);
            if denied {
                assert!(matches!(result, Err(TransportError::ConnectRejected(_))));
            } else {
                assert!(matches!(result, Err(TransportError::EndpointPinMismatch)));
            }
        }
        let mut calls = 0;
        let result = attempt
            .try_tor_streams(Targets::new(&profile, &tls).unwrap(), false, |_, _| {
                calls += 1;
                attempt.cancel.cancel();
                ready(Err::<(), _>(TransportError::ConnectTimeout))
            })
            .await;
        assert_eq!(calls, 1);
        assert!(matches!(result, Err(TransportError::TunnelClosed)));
    }
}
