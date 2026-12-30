//! Temporary datagram I/O for the initial QUIC path. The real, authorized
//! socket is already bound. No loopback listener, fake peer or generation.
use super::*;
use crate::internal_network::InternalUdp;
use crate::proxy_exit::ProxyDialer;
use crate::tcp::{DialError, TcpStream, TcpTarget};
use bytes::Bytes;
use std::io;
use std::net::SocketAddr;
use tokio::io::AsyncReadExt;
use tokio::sync::{Mutex, RwLock};

/// WireGuard helper routes must cover the concrete WARP peer before the
/// first datagram. This check also covers automatic and DNS-derived endpoints.
type AllowsPeer = Box<dyn Fn(std::net::IpAddr) -> bool + Send + Sync>;

pub(crate) enum Helper {
    Tunnel(Box<InternalNetwork>, Option<AllowsPeer>),
    Socks(Arc<ProxyDialer>),
}

impl Helper {
    pub(super) fn tunnel(network: InternalNetwork, prepared: &PreparedProfile) -> Self {
        let filter = match prepared.custom.as_deref() {
            Some(voidline_core::chain_exit::ValidatedProfile::WireGuard(wg)) => {
                let ranges = wg.allowed_ips.clone();
                Some(Box::new(move |ip: std::net::IpAddr| {
                    ranges.iter().any(|net| net.contains(&ip))
                }) as AllowsPeer)
            }
            _ => None,
        };
        Self::Tunnel(Box::new(network), filter)
    }
}

/// Shared by endpoint candidates of one helper. The observation must go
/// through this helper before any of its accepted paths switch to local UDP.
pub(crate) struct Setup {
    helper: Helper,
    observation: Option<Arc<ManualObservation>>,
}

#[derive(Default)]
struct ManualObservation {
    accepted: tokio::sync::Notify,
    measured: CancellationToken,
}

impl Setup {
    pub(super) fn new(helper: Helper, manual: bool) -> Self {
        Self {
            helper,
            observation: manual.then(Arc::default),
        }
    }

    /// Keep the lookup in the dial task, even when several H3 actors
    /// authenticate at once. One measurement releases all accepted paths.
    pub(super) async fn observe(
        &self,
        deadline: Instant,
        cancel: &CancellationToken,
    ) -> Option<String> {
        let check = self.observation.as_ref()?;
        check.accepted.notified().await;
        // Reserve time for switching and proving the actual WARP path.
        let budget = deadline
            .saturating_duration_since(Instant::now())
            .saturating_sub(Duration::from_secs(8))
            .min(Duration::from_secs(3));
        // A zero-duration timeout would still poll the probe and start a dial.
        let country = if budget.is_zero() {
            None
        } else {
            tokio::time::timeout(
                budget,
                Box::pin(probe::helper_country(&self.helper, cancel)),
            )
            .await
            .ok()
            .flatten()
        };
        check.measured.cancel();
        Some(country.unwrap_or_default())
    }

    pub(crate) fn permits(&self, peer: SocketAddr) -> bool {
        let Helper::Tunnel(network, allowed) = &self.helper else {
            return true;
        };
        if allowed.as_ref().is_some_and(|check| !check(peer.ip())) {
            return false;
        }
        let crate::netstack::RuntimeHealth::Connected { path, .. } = network.health_snapshot()
        else {
            return false;
        };
        if peer.is_ipv4() {
            path.ipv4_available
        } else {
            path.ipv6_available
        }
    }

    pub(crate) async fn open(
        &self,
        peer: SocketAddr,
        cancel: &CancellationToken,
    ) -> Result<Arc<Relay>, TransportError> {
        let deadline = Instant::now() + Duration::from_secs(8);
        let work = async {
            let (udp, control) = match &self.helper {
                Helper::Tunnel(net, _) => {
                    if !self.permits(peer) {
                        return Err(DialError::InvalidTarget);
                    }
                    (net.bind_protocol_udp(peer, cancel).await?, None)
                }
                Helper::Socks(proxy) => {
                    let (mut control, server) = proxy.control_server(deadline, cancel).await?;
                    proxy.authenticate(&mut control, deadline, cancel).await?;
                    let request = TcpTarget::address(SocketAddr::from(([0; 4], 0)));
                    let (host, port) =
                        crate::proxy_exit::socks_command(&mut control, 3, &request).await?;
                    let address =
                        super::direct::relay_address(&proxy.network, server, &host, port, cancel)
                            .await?;
                    let udp = proxy.network.bind_protocol_udp(address, cancel).await?;
                    (udp, Some(Mutex::new(control)))
                }
            };
            Ok::<_, DialError>(Arc::new(Relay {
                peer,
                channel: RwLock::new(Some(Channel { udp, control })),
                observation: self.observation.clone(),
                switching: CancellationToken::new(),
                switched: CancellationToken::new(),
            }))
        };
        tokio::select! {
            biased;
            _ = cancel.cancelled() => Err(TransportError::TunnelClosed),
            result = tokio::time::timeout_at(deadline, work) =>
                result.ok().and_then(Result::ok).ok_or_else(|| RegionError::HelperUnavailable.into()),
        }
    }
}

struct Channel {
    udp: InternalUdp,
    control: Option<Mutex<TcpStream>>,
}

impl Channel {
    async fn send(&self, peer: SocketAddr, payload: &[u8]) -> Result<(), DialError> {
        let packet = if self.control.is_some() {
            crate::proxy_udp::encode_datagram(
                &TcpTarget::address(peer),
                payload,
                crate::chain_udp::MAX_PAYLOAD,
            )?
            .into()
        } else {
            Bytes::copy_from_slice(payload)
        };
        self.udp.send_owned(packet).await
    }

    async fn receive(&self, peer: SocketAddr) -> Result<Bytes, DialError> {
        let Some(control) = &self.control else {
            return self.udp.recv().await;
        };
        let mut control = control.lock().await;
        loop {
            let data = tokio::select! {
                biased;
                _ = control.read_u8() => return Err(DialError::Closed),
                result = self.udp.recv() => result?,
            };
            let (source, data) = crate::proxy_udp::decode(data)?;
            if source.socket_address() == Some(peer) {
                return Ok(data);
            }
        }
    }
}

pub(crate) struct Relay {
    pub(crate) peer: SocketAddr,
    channel: RwLock<Option<Channel>>,
    observation: Option<Arc<ManualObservation>>,
    switching: CancellationToken,
    switched: CancellationToken,
}

impl Relay {
    pub(crate) fn switched(&self) -> bool {
        self.switched.is_cancelled()
    }

    /// A failed upstream cannot trigger this switch. Only a successful
    /// authenticated CONNECT-IP response permits rebinding this path.
    pub(crate) async fn switch_to_local(
        &self,
        cancel: &CancellationToken,
    ) -> Result<(), TransportError> {
        if let Some(check) = &self.observation {
            check.accepted.notify_one();
            tokio::select! {
                biased;
                _ = cancel.cancelled() => return Err(TransportError::TunnelClosed),
                _ = check.measured.cancelled() => {}
            }
        }
        self.switching.cancel();
        let mut guard = self.channel.write().await;
        if let Some(mut old) = guard.take() {
            old.udp.shutdown().await;
        }
        self.switched.cancel();
        Ok(())
    }

    async fn wait_for_switch(&self, cancel: &CancellationToken) -> io::Result<()> {
        tokio::select! {
            biased;
            _ = cancel.cancelled() => Err(io::ErrorKind::Interrupted.into()),
            _ = self.switched.cancelled() => Ok(()),
        }
    }

    pub(crate) async fn send(
        &self,
        peer: SocketAddr,
        payload: &[u8],
        cancel: &CancellationToken,
    ) -> io::Result<bool> {
        if peer != self.peer {
            return Err(io::ErrorKind::InvalidInput.into());
        }
        if self.switched.is_cancelled() {
            return Ok(false);
        }
        {
            let channel = self.channel.read().await;
            let Some(channel) = channel.as_ref() else {
                return Ok(false);
            };
            tokio::select! {
                biased;
                _ = cancel.cancelled() => return Err(io::ErrorKind::Interrupted.into()),
                _ = self.switching.cancelled() => {},
                result = channel.send(peer, payload) => return result.map(|_| true).map_err(|_| io::ErrorKind::BrokenPipe.into()),
            }
        }
        self.wait_for_switch(cancel).await?;
        Ok(false)
    }

    pub(crate) async fn receive(&self, cancel: &CancellationToken) -> io::Result<Option<Bytes>> {
        if self.switched.is_cancelled() {
            return Ok(None);
        }
        {
            let channel = self.channel.read().await;
            let Some(channel) = channel.as_ref() else {
                return Ok(None);
            };
            tokio::select! {
                biased;
                _ = cancel.cancelled() => return Err(io::ErrorKind::Interrupted.into()),
                _ = self.switching.cancelled() => {},
                result = channel.receive(self.peer) => return result.map(Some).map_err(|_| io::ErrorKind::BrokenPipe.into()),
            }
        }
        self.wait_for_switch(cancel).await?;
        Ok(None)
    }
}

#[tokio::test(start_paused = true)]
async fn manual_observation_reserves_the_last_eight_seconds_for_switching() {
    use crate::netstack::RuntimeHealth;
    use crate::tcp::{FlowClass, TcpDialer};
    use std::sync::atomic::{AtomicUsize, Ordering};

    struct Probes(AtomicUsize);

    #[async_trait::async_trait]
    impl TcpDialer for Probes {
        async fn connect(
            &self,
            _: TcpTarget,
            _: Instant,
            _: &CancellationToken,
            _: FlowClass,
        ) -> Result<TcpStream, DialError> {
            self.0.fetch_add(1, Ordering::Relaxed);
            Err(DialError::Closed)
        }
    }

    let cancel = CancellationToken::new();
    let probes = Arc::new(Probes(AtomicUsize::new(0)));
    let (_health, receiver) = tokio::sync::watch::channel(RuntimeHealth::Connected {
        path: crate::netstack::warp_path(
            &Profile::default(),
            voidline_core::Transport::Http3,
            AddressFamily::Ipv4,
        ),
        reconnect_count: 0,
    });
    let network = InternalNetwork::for_streams(probes.clone(), receiver, cancel.clone());
    for (remaining, expected) in [(8, 0), (9, 1)] {
        let setup = Setup::new(Helper::Tunnel(Box::new(network.clone()), None), true);
        let check = setup.observation.as_ref().unwrap();
        check.accepted.notify_one();
        let deadline = Instant::now() + Duration::from_secs(remaining);
        assert_eq!(setup.observe(deadline, &cancel).await, Some(String::new()));
        assert!(check.measured.is_cancelled());
        assert_eq!(probes.0.load(Ordering::Relaxed), expected);
    }
}
