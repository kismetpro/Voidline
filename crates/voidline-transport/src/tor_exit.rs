//! Embedded Tor (Arti) exits and helper sessions.
//!
//! Guard and directory connections use the current WARP underlay when one is
//! supplied. The final application streams leave through the selected Tor
//! exit country.
use crate::internal_network::InternalNetwork;
use crate::netstack::TrafficCounters;
use crate::tcp::{DialError, FlowClass, TcpDialer, TcpIo, TcpStream, TcpTarget};
use arti_client::{BootstrapBehavior, HasKind, StreamPrefs, TorClient};
use async_trait::async_trait;
use std::collections::HashMap;
use std::io;
use std::net::{IpAddr, SocketAddr};
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::str::FromStr;
use std::sync::{
    Arc, Mutex as StdMutex, OnceLock,
    atomic::{AtomicBool, Ordering},
};
use std::task::{Context, Poll};
use tokio::io::{AsyncRead, AsyncWrite, ReadBuf};
use tokio::sync::{OwnedSemaphorePermit, Semaphore, watch};
use tokio::time::{Instant, timeout_at};
use tokio_util::compat::{Compat, FuturesAsyncReadCompatExt, TokioAsyncReadCompatExt};
use tokio_util::sync::CancellationToken;
use tor_geoip::HasCountryCode;
use tor_rtcompat::{
    CompoundRuntime, NetStreamListener, NetStreamProvider, PreferredRuntime, RuntimeSubstExt,
    StreamOps, TcpConnectOptions, TcpListenOptions,
};
use voidline_core::chain_exit::ValidatedProfile;
use voidline_core::vpngate::{GateFailure, GateStage, GateStatus, PreparedProfile};

const TOR_CONNECT_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(30);
pub(crate) const TOR_BOOTSTRAP_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(150);
const TOR_STREAM_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(30);
const TOR_CIRCUIT_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(90);

/// One Arti client owns its state directory exclusively. Sessions that share
/// a cache root are serialized until the previous client is dropped.
static TOR_LOCKS: OnceLock<StdMutex<HashMap<PathBuf, Arc<tokio::sync::Mutex<()>>>>> =
    OnceLock::new();

fn cache_lock(path: &Path) -> Arc<tokio::sync::Mutex<()>> {
    let mut locks = TOR_LOCKS
        .get_or_init(|| StdMutex::new(HashMap::new()))
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    locks
        .entry(path.to_path_buf())
        .or_insert_with(|| Arc::new(tokio::sync::Mutex::new(())))
        .clone()
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, thiserror::Error)]
pub(crate) enum TorError {
    #[error("tor cancelled")]
    Cancelled,
    #[error("tor timed out")]
    Timeout,
    #[error("tor bootstrap failed")]
    Bootstrap,
    #[error("tor configuration is invalid")]
    Configuration,
    #[error("tor storage is unavailable")]
    Storage,
}

pub(crate) struct TorSession {
    client: Box<dyn TorClientApi>,
    country_exits: u32,
    prefs: StreamPrefs,
    cancellation: CancellationToken,
    _lock: StdMutex<Option<tokio::sync::OwnedMutexGuard<()>>>,
}

#[async_trait]
trait TorClientApi: Send + Sync {
    async fn connect(
        &self,
        host: &str,
        port: u16,
        prefs: &StreamPrefs,
    ) -> Result<arti_client::DataStream, arti_client::Error>;
    fn set_dormant(&self, mode: arti_client::DormantMode);
}

struct TorClientHandle(Arc<TorClient<TorRuntime>>);

#[async_trait]
impl TorClientApi for TorClientHandle {
    async fn connect(
        &self,
        host: &str,
        port: u16,
        prefs: &StreamPrefs,
    ) -> Result<arti_client::DataStream, arti_client::Error> {
        self.0.connect_with_prefs((host, port), prefs).await
    }
    fn set_dormant(&self, mode: arti_client::DormantMode) {
        self.0.set_dormant(mode);
    }
}

type TorRuntime = CompoundRuntime<
    PreferredRuntime,
    PreferredRuntime,
    PreferredRuntime,
    TorTcpProvider,
    PreferredRuntime,
    PreferredRuntime,
    PreferredRuntime,
>;

#[derive(Clone)]
struct TorTcpProvider {
    network: Option<InternalNetwork>,
    cancellation: CancellationToken,
}

struct TorIoStream {
    inner: Compat<tokio::io::DuplexStream>,
    _bridge: tokio_util::sync::DropGuard,
}

impl StreamOps for TorIoStream {}

impl futures::io::AsyncRead for TorIoStream {
    fn poll_read(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &mut [u8],
    ) -> Poll<io::Result<usize>> {
        Pin::new(&mut self.inner).poll_read(cx, buf)
    }
}

impl futures::io::AsyncWrite for TorIoStream {
    fn poll_write(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &[u8],
    ) -> Poll<io::Result<usize>> {
        Pin::new(&mut self.inner).poll_write(cx, buf)
    }
    fn poll_flush(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.inner).poll_flush(cx)
    }
    fn poll_close(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.inner).poll_close(cx)
    }
}

#[derive(Clone)]
struct UnsupportedListener;

impl NetStreamListener<SocketAddr> for UnsupportedListener {
    type Stream = TorIoStream;
    type Incoming = futures::stream::Empty<io::Result<(TorIoStream, SocketAddr)>>;

    fn incoming(self) -> Self::Incoming {
        futures::stream::empty()
    }

    fn local_addr(&self) -> io::Result<SocketAddr> {
        Err(io::ErrorKind::Unsupported.into())
    }
}

fn bridge_stream<S>(mut stream: S, session: &CancellationToken) -> TorIoStream
where
    S: tokio::io::AsyncRead + tokio::io::AsyncWrite + Send + Unpin + 'static,
{
    let (client, mut server) = tokio::io::duplex(64 * 1024);
    // A dropped duplex endpoint only half-closes copy_bidirectional. Stop
    // both directions when Arti drops this stream or the session ends.
    let cancel = session.child_token();
    let guard = cancel.clone().drop_guard();
    tokio::spawn(async move {
        tokio::select! {
            biased;
            _ = cancel.cancelled() => {}
            _ = tokio::io::copy_bidirectional(&mut stream, &mut server) => {}
        }
    });
    TorIoStream {
        inner: TokioAsyncReadCompatExt::compat(client),
        _bridge: guard,
    }
}

#[async_trait]
impl NetStreamProvider<SocketAddr> for TorTcpProvider {
    type Stream = TorIoStream;
    type Listener = UnsupportedListener;
    type ConnectOptions = TcpConnectOptions;
    type ListenOptions = TcpListenOptions;

    async fn connect(
        &self,
        addr: &SocketAddr,
        _options: &Self::ConnectOptions,
    ) -> io::Result<Self::Stream> {
        if self.cancellation.is_cancelled() {
            return Err(io::ErrorKind::ConnectionAborted.into());
        }
        let deadline = Instant::now() + TOR_CONNECT_TIMEOUT;
        if let Some(network) = &self.network {
            let stream = network
                .connect_address(*addr, &self.cancellation, deadline)
                .await
                .map_err(io::Error::from)?;
            Ok(bridge_stream(stream, &self.cancellation))
        } else {
            let stream = tokio::select! {
                biased;
                _ = self.cancellation.cancelled() => return Err(io::ErrorKind::ConnectionAborted.into()),
                result = timeout_at(deadline, tokio::net::TcpStream::connect(addr)) =>
                    result.map_err(|_| io::ErrorKind::TimedOut)??,
            };
            let _ = stream.set_nodelay(true);
            Ok(bridge_stream(stream, &self.cancellation))
        }
    }

    async fn listen(
        &self,
        _addr: &SocketAddr,
        _options: &Self::ListenOptions,
    ) -> io::Result<Self::Listener> {
        Err(io::ErrorKind::Unsupported.into())
    }
}

fn prepare_directories(cache_dir: &Path) -> Result<(PathBuf, PathBuf), TorError> {
    let state = cache_dir.join("tor-state");
    let cache = cache_dir.join("tor-cache");
    for directory in [&state, &cache] {
        std::fs::create_dir_all(directory).map_err(|_| TorError::Storage)?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let _ = std::fs::set_permissions(directory, std::fs::Permissions::from_mode(0o700));
        }
    }
    Ok((state, cache))
}

impl TorSession {
    #[cfg(test)]
    pub(crate) fn recording(
        cancellation: CancellationToken,
        streams: tokio::sync::mpsc::UnboundedSender<String>,
    ) -> Arc<Self> {
        struct Recorder(tokio::sync::mpsc::UnboundedSender<String>);

        #[async_trait]
        impl TorClientApi for Recorder {
            async fn connect(
                &self,
                host: &str,
                port: u16,
                prefs: &StreamPrefs,
            ) -> Result<arti_client::DataStream, arti_client::Error> {
                self.0.send(format!("{host}:{port} {prefs:?}")).unwrap();
                std::future::pending().await
            }
            fn set_dormant(&self, _: arti_client::DormantMode) {}
        }
        Arc::new(Self {
            country_exits: 1,
            client: Box::new(Recorder(streams)),
            prefs: tor_prefs(None).unwrap(),
            cancellation,
            _lock: StdMutex::new(None),
        })
    }

    /// Bootstrap one Arti client using the optional WARP underlay. The
    /// returned session stays bound to its cache directory until dropped.
    pub(crate) async fn start(
        cache_dir: &Path,
        country: Option<&str>,
        underlay: Option<InternalNetwork>,
        cancellation: &CancellationToken,
        deadline: Instant,
    ) -> Result<Arc<Self>, TorError> {
        if cancellation.is_cancelled() {
            return Err(TorError::Cancelled);
        }
        if Instant::now() >= deadline {
            return Err(TorError::Timeout);
        }
        let _ = crate::rustls_provider::ring_provider().install_default();
        let prefs = tor_prefs(country).map_err(|_| TorError::Configuration)?;
        let (state, cache) = prepare_directories(cache_dir)?;
        let mut builder =
            arti_client::config::TorClientConfigBuilder::from_directories(state, cache);
        // A Tor helper connects over a temporary WARP underlay and may need to
        // build a strict-country circuit. Keep Arti's own timeouts generous so
        // the caller's round deadline remains the only short cutoff.
        builder
            .stream_timeouts()
            .connect_timeout(TOR_STREAM_TIMEOUT);
        builder
            .circuit_timing()
            .request_timeout(TOR_CIRCUIT_TIMEOUT);
        builder.download_schedule().retry_certs().attempts(8);
        builder.download_schedule().retry_certs().parallelism(3);
        builder.download_schedule().retry_microdescs().attempts(8);
        builder
            .download_schedule()
            .retry_microdescs()
            .parallelism(8);
        let config = builder.build().map_err(|_| TorError::Configuration)?;
        let lock = cache_lock(cache_dir);
        let guard = tokio::select! {
            biased;
            _ = cancellation.cancelled() => return Err(TorError::Cancelled),
            _ = tokio::time::sleep_until(deadline) => return Err(TorError::Timeout),
            guard = lock.lock_owned() => guard,
        };
        let base = PreferredRuntime::current().map_err(|_| TorError::Configuration)?;
        let session = cancellation.child_token().drop_guard();
        let provider = TorTcpProvider {
            network: underlay,
            cancellation: session.token().clone(),
        };
        let runtime = base.with_tcp_provider(provider);
        let builder = TorClient::with_runtime(runtime)
            .config(config)
            .bootstrap_behavior(BootstrapBehavior::Manual);
        // A previous client may still be releasing Arti's directory locks.
        // The caller owns the same cancellation and deadline during this wait.
        let client = tokio::select! {
            biased;
            _ = cancellation.cancelled() => return Err(TorError::Cancelled),
            _ = tokio::time::sleep_until(deadline) => return Err(TorError::Timeout),
            result = builder.create_unbootstrapped_async() => result.map_err(|error| {
                tracing::warn!(kind = ?error.kind(), "Tor client creation failed");
                TorError::Configuration
            })?,
        };
        let bootstrap_deadline = deadline.min(Instant::now() + TOR_BOOTSTRAP_TIMEOUT);
        tokio::select! {
            biased;
            _ = cancellation.cancelled() => return Err(TorError::Cancelled),
            _ = tokio::time::sleep_until(bootstrap_deadline) => return Err(TorError::Timeout),
            result = client.bootstrap() => match result {
                Ok(()) => {}
                Err(error) => {
                    tracing::info!(kind = ?error.kind(), "Tor bootstrap failed");
                    return Err(TorError::Bootstrap);
                }
            },
        }
        // Count usable exits from this client's current consensus. A country
        // label alone says nothing about whether another circuit is possible.
        let country_exits = country
            .and_then(|code| {
                let directory = client.dirmgr().ok()?.timely_netdir().ok()?;
                let eligible = directory.relays().filter(|relay| {
                    relay.country_code().is_some_and(|c| c.as_ref() == code)
                        && relay.low_level_details().supports_exit_port_ipv4(443)
                });
                u32::try_from(eligible.count()).ok()
            })
            .unwrap_or(1);
        Ok(Arc::new(Self {
            country_exits,
            client: Box::new(TorClientHandle(client)),
            prefs,
            cancellation: session.disarm(),
            _lock: StdMutex::new(Some(guard)),
        }))
    }

    async fn connect_with_prefs(
        &self,
        host: &str,
        port: u16,
        prefs: &StreamPrefs,
        deadline: Instant,
        cancel: &CancellationToken,
    ) -> Result<arti_client::DataStream, DialError> {
        tokio::select! {
            biased;
            _ = cancel.cancelled() => Err(DialError::Cancelled),
            _ = self.cancellation.cancelled() => Err(DialError::Closed),
            _ = tokio::time::sleep_until(deadline) => Err(DialError::Timeout),
            result = self.client.connect(host, port, prefs) => match result {
                Ok(stream) => Ok(stream),
                Err(error) => {
                    tracing::debug!(kind = ?error.kind(), "Tor stream failed");
                    Err(DialError::Closed)
                }
            },
        }
    }

    pub(crate) async fn connect(
        &self,
        host: &str,
        port: u16,
        deadline: Instant,
        cancel: &CancellationToken,
    ) -> Result<arti_client::DataStream, DialError> {
        let mut prefs = self.prefs.clone();
        prefs.optimistic();
        self.connect_with_prefs(host, port, &prefs, deadline, cancel)
            .await
    }

    /// An optimistic stream only confirms that a circuit was selected. A
    /// readiness probe has no application exchange to detect a refused TCP
    /// connection, so wait for the exit's CONNECTED cell here.
    async fn probe(&self, deadline: Instant, cancel: &CancellationToken) -> Result<(), DialError> {
        self.connect_with_prefs("1.1.1.1", 443, &self.prefs, deadline, cancel)
            .await
            .map(drop)
    }

    /// Each region request carries its own country. Arti can reuse a suitable
    /// circuit on the first attempt, but a failed carrier needs a fresh one.
    pub(crate) async fn connect_region(
        &self,
        country: Option<&str>,
        fresh: bool,
        endpoint: SocketAddr,
        deadline: Instant,
        cancel: &CancellationToken,
    ) -> Result<arti_client::DataStream, DialError> {
        let mut prefs = tor_prefs(country)?;
        prefs.optimistic();
        if endpoint.is_ipv6() {
            prefs.ipv6_only();
        }
        if fresh {
            prefs.new_isolation_group();
        }
        self.connect_with_prefs(
            &endpoint.ip().to_string(),
            endpoint.port(),
            &prefs,
            deadline,
            cancel,
        )
        .await
    }
}

impl Drop for TorSession {
    fn drop(&mut self) {
        self.cancellation.cancel();
        self.client.set_dormant(arti_client::DormantMode::Soft);
    }
}

fn tor_prefs(country: Option<&str>) -> Result<StreamPrefs, DialError> {
    let mut prefs = StreamPrefs::new();
    prefs.ipv4_preferred();
    if let Some(country) = country {
        let code =
            arti_client::CountryCode::from_str(country).map_err(|_| DialError::InvalidTarget)?;
        let code_text: &str = code.as_ref();
        if code_text != country {
            return Err(DialError::InvalidTarget);
        }
        prefs.exit_country(code);
    }
    Ok(prefs)
}

pub(crate) struct TorExitDialer {
    pub(crate) network: InternalNetwork,
    session: StdMutex<Option<Arc<TorSession>>>,
    pub(crate) cancellation: CancellationToken,
    pub(crate) status: watch::Sender<GateStatus>,
    pub(crate) admitted: AtomicBool,
    pub(crate) verified: crate::stream_client::ExitVerification,
    pub(crate) active: Arc<Semaphore>,
    pub(crate) pending: Arc<Semaphore>,
    dns_active: Arc<Semaphore>,
    dns_pending: Arc<Semaphore>,
    pub(crate) budget: Arc<crate::l4::BufferBudget>,
    pub(crate) counters: Arc<TrafficCounters>,
}

impl TorExitDialer {
    #[expect(
        clippy::too_many_arguments,
        reason = "startup binds the managed Tor exit to one underlay and resource budget"
    )]
    pub(crate) async fn start(
        prepared: &PreparedProfile,
        network: InternalNetwork,
        status: Option<watch::Sender<GateStatus>>,
        cancellation: CancellationToken,
        budget: Arc<crate::l4::BufferBudget>,
        counters: Arc<TrafficCounters>,
        deadline: Instant,
    ) -> Result<Arc<Self>, DialError> {
        let Some(ValidatedProfile::Tor(config)) = prepared.custom.as_deref() else {
            return Err(DialError::InvalidTarget);
        };
        let cache_dir = prepared
            .tor_cache_dir
            .as_deref()
            .ok_or(DialError::InvalidTarget)?;
        let status = status.unwrap_or_else(|| watch::channel(GateStatus::default()).0);
        status.send_modify(|s| {
            crate::vpngate::node_progress(
                s,
                &network.health_snapshot(),
                GateStage::ConnectingServer,
            );
            s.current_profile = prepared.summary.clone();
            s.proxy_udp = Some("unavailable".into());
            s.attempt_count = 1;
            s.candidate_count = 1;
        });
        let session = TorSession::start(
            cache_dir,
            config.country.as_deref(),
            Some(network.clone()),
            &cancellation,
            deadline,
        )
        .await
        .map_err(|error| match error {
            TorError::Cancelled => DialError::Cancelled,
            TorError::Timeout => DialError::Timeout,
            TorError::Configuration => DialError::InvalidTarget,
            TorError::Bootstrap | TorError::Storage => DialError::Closed,
        })?;
        status.send_modify(|s| s.candidate_count = session.country_exits);
        let result = Self::from_session(network, session, cancellation, status, budget, counters);
        result.verify(deadline).await?;
        Ok(result)
    }

    fn from_session(
        network: InternalNetwork,
        session: Arc<TorSession>,
        cancellation: CancellationToken,
        status: watch::Sender<GateStatus>,
        budget: Arc<crate::l4::BufferBudget>,
        counters: Arc<TrafficCounters>,
    ) -> Arc<Self> {
        let limits = crate::l4::Limits::platform();
        Arc::new(Self {
            network,
            session: StdMutex::new(Some(session)),
            cancellation,
            status,
            admitted: AtomicBool::new(false),
            verified: Default::default(),
            active: Arc::new(Semaphore::new(limits.active)),
            pending: Arc::new(Semaphore::new(limits.pending)),
            dns_active: Arc::new(Semaphore::new(crate::l4::DNS_OPERATIONS)),
            dns_pending: Arc::new(Semaphore::new(80)),
            budget,
            counters,
        })
    }

    fn session(&self) -> Result<Arc<TorSession>, DialError> {
        self.session
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
            .ok_or(DialError::Closed)
    }

    pub(crate) fn cancel(&self) {
        self.cancellation.cancel();
        self.verified.set(None);
        // The closed gate stays installed until its replacement is ready.
        // Release its Arti client and cache lock once pending dials unwind,
        // even if the old frontend or a diagnostic handle retains this dialer.
        let session = self
            .session
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .take();
        drop(session);
    }

    pub(crate) async fn verify(&self, deadline: Instant) -> Result<(), DialError> {
        let session = self.session()?;
        let generation = self.network.control_generation().ok_or(DialError::Closed)?;
        self.status.send_modify(|s| {
            s.tcp_connect_verified = false;
            let stage = if s.stage == GateStage::Reconnecting {
                GateStage::Reconnecting
            } else {
                GateStage::Negotiating
            };
            crate::vpngate::node_progress(s, &self.network.health_snapshot(), stage);
        });
        let deadline = deadline.min(Instant::now() + std::time::Duration::from_secs(15));
        session.probe(deadline, &self.cancellation).await?;
        if self.cancellation.is_cancelled() {
            return Err(DialError::Cancelled);
        }
        if self.network.control_generation() != Some(generation) {
            return Err(DialError::Closed);
        }
        self.verified.set(Some(generation));
        self.status.send_modify(|s| {
            s.tcp_connect_verified = true;
            s.stage = if self.admitted.load(Ordering::Acquire) {
                GateStage::Connected
            } else {
                GateStage::ConfiguringNetwork
            };
            s.failure = None;
            s.failure_source = None;
            s.warp_stage = Some("connected".into());
            s.attempting_endpoint = None;
        });
        Ok(())
    }

    fn ready_generation(&self) -> Option<u64> {
        if !self.admitted.load(Ordering::Acquire) || self.cancellation.is_cancelled() {
            return None;
        }
        self.verified.current(&self.network)
    }

    pub(crate) fn fail(&self, failure: GateFailure) {
        self.status.send_modify(|s| {
            let source = if matches!(failure, GateFailure::Authentication | GateFailure::Protocol) {
                Some(voidline_core::vpngate::GateFailureSource::ProxyNode)
            } else {
                s.failure_source_for_attempt()
            };
            s.mark_error(failure, source);
            s.network = None;
        });
        self.cancel();
    }
}

#[async_trait]
impl TcpDialer for TorExitDialer {
    fn session_generation(&self) -> Option<u64> {
        self.network.session_generation()
    }
    fn pool_generation(&self) -> Option<u64> {
        self.ready_generation()
    }
    fn is_ready(&self) -> bool {
        self.ready_generation().is_some()
    }
    async fn connect(
        &self,
        target: TcpTarget,
        deadline: Instant,
        cancel: &CancellationToken,
        class: FlowClass,
    ) -> Result<TcpStream, DialError> {
        let generation = self.ready_generation().ok_or(DialError::Closed)?;
        let session = self.session()?;
        let stream_generation = self.network.session_generation();
        let (pending, active) = match class {
            FlowClass::Dns => (&self.dns_pending, &self.dns_active),
            FlowClass::Business | FlowClass::UdpControl | FlowClass::TunnelCarrier => {
                (&self.pending, &self.active)
            }
        };
        let _pending = pending
            .clone()
            .try_acquire_owned()
            .map_err(|_| DialError::Budget)?;
        let permit = active
            .clone()
            .try_acquire_owned()
            .map_err(|_| DialError::Budget)?;
        let lease = self
            .budget
            .reserve_admission(crate::l4::Limits::platform().relay * 2)
            .ok_or(DialError::Budget)?;
        let (host, port) = target.host_port();
        let result = tokio::select! {
            biased;
            _ = cancel.cancelled() => Err(DialError::Cancelled),
            _ = self.cancellation.cancelled() => Err(DialError::Closed),
            result = timeout_at(deadline, session.connect(host, port, deadline, cancel)) =>
                result.map_err(|_| DialError::Timeout)?,
        };
        if self.network.control_generation() != Some(generation) {
            return Err(DialError::Closed);
        }
        Ok(Box::new(TorStream {
            stream: FuturesAsyncReadCompatExt::compat(result?),
            _permit: permit,
            _lease: lease,
            cancelled: Box::pin(self.cancellation.clone().cancelled_owned()),
            counters: self.counters.clone(),
            generation: stream_generation,
        }))
    }
}

struct TorStream {
    stream: Compat<arti_client::DataStream>,
    _permit: OwnedSemaphorePermit,
    _lease: crate::l4::stream::BufferLease,
    cancelled: Pin<Box<dyn std::future::Future<Output = ()> + Send>>,
    counters: Arc<TrafficCounters>,
    generation: Option<u64>,
}

impl TcpIo for TorStream {
    fn local_addr(&self) -> io::Result<SocketAddr> {
        Ok(SocketAddr::new(
            IpAddr::V4(std::net::Ipv4Addr::UNSPECIFIED),
            0,
        ))
    }
    fn session_generation(&self) -> Option<u64> {
        self.generation
    }
}

impl AsyncRead for TorStream {
    fn poll_read(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &mut ReadBuf<'_>,
    ) -> Poll<io::Result<()>> {
        if self.cancelled.as_mut().poll(cx).is_ready() {
            return Poll::Ready(Err(io::ErrorKind::ConnectionAborted.into()));
        }
        let before = buf.filled().len();
        std::task::ready!(Pin::new(&mut self.stream).poll_read(cx, buf))?;
        let n = buf.filled().len() - before;
        self.counters.record_received(n);
        Poll::Ready(Ok(()))
    }
}

impl AsyncWrite for TorStream {
    fn poll_write(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &[u8],
    ) -> Poll<io::Result<usize>> {
        if self.cancelled.as_mut().poll(cx).is_ready() {
            return Poll::Ready(Err(io::ErrorKind::ConnectionAborted.into()));
        }
        let result = Pin::new(&mut self.stream).poll_write(cx, buf);
        if let Poll::Ready(Ok(n)) = result {
            self.counters.record_sent(n);
        }
        result
    }
    fn poll_flush(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.stream).poll_flush(cx)
    }
    fn poll_shutdown(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.stream).poll_shutdown(cx)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn arti_timeout_config_round_trips_without_starting_a_client() {
        use arti_client::config::StreamTimeoutConfigBuilder;
        use std::time::Duration;

        let json = r#"{"connect_timeout":"1m30s","resolve_timeout":"1.25s"}"#;
        let builder: StreamTimeoutConfigBuilder = serde_json::from_str(json).unwrap();
        let mut expected = StreamTimeoutConfigBuilder::default();
        expected
            .connect_timeout(Duration::from_secs(90))
            .resolve_timeout(Duration::from_millis(1_250));
        assert_eq!(builder.build().unwrap(), expected.build().unwrap());
        let stored = serde_json::to_string(&builder).unwrap();
        let loaded: StreamTimeoutConfigBuilder = serde_json::from_str(&stored).unwrap();
        assert_eq!(loaded.build().unwrap(), expected.build().unwrap());
    }

    #[test]
    fn country_preferences_validate_iso_codes() {
        let prefs = tor_prefs(Some("JP")).unwrap();
        assert!(!prefs.is_optimistic());
        assert!(tor_prefs(Some("jp")).is_err());
        assert!(!tor_prefs(None).unwrap().is_optimistic());
    }

    #[tokio::test(start_paused = true)]
    async fn replacing_a_tor_exit_releases_its_cache_while_the_closed_gate_is_retained() {
        let cache = tempfile::tempdir().unwrap();
        let lock = cache_lock(cache.path());
        let cancel = CancellationToken::new();
        let (streams, mut opened) = tokio::sync::mpsc::unbounded_channel();
        let session = TorSession::recording(cancel.child_token(), streams);
        *session._lock.lock().unwrap() = Some(lock.clone().try_lock_owned().unwrap());

        let warp = CancellationToken::new();
        let (_, health) = watch::channel(crate::netstack::ManagedTunnelMonitor::stub().health());
        let network = InternalNetwork::for_streams(
            Arc::new(crate::tcp::DeferredDialer(Arc::default())),
            health.clone(),
            warp.clone(),
        );
        let budget = Arc::new(crate::l4::BufferBudget::new(
            4 << 20,
            Arc::default(),
            Arc::default(),
        ));
        let old = TorExitDialer::from_session(
            network,
            session,
            cancel,
            watch::channel(GateStatus::default()).0,
            budget.clone(),
            Arc::default(),
        );
        let frontend = crate::stream_client::StreamClient {
            l4: None,
            proxy: None,
            tor: Some(old.clone()),
            budget,
            metrics: Arc::default(),
            health,
        };
        let deadline = Instant::now() + TOR_CONNECT_TIMEOUT;
        let probe = old.verify(deadline);
        tokio::pin!(probe);
        assert!(futures::poll!(&mut probe).is_pending());
        assert!(opened.try_recv().is_ok());
        assert!(lock.try_lock().is_err());

        frontend.shutdown().await;
        assert!(matches!(probe.await, Err(DialError::Cancelled)));
        assert!(cache_lock(cache.path()).try_lock_owned().is_ok());
        assert!(matches!(old.verify(deadline).await, Err(DialError::Closed)));
        assert!(!frontend.is_ready());
        assert!(!warp.is_cancelled());
    }

    #[tokio::test(start_paused = true)]
    async fn only_the_readiness_probe_waits_for_exit_confirmation() {
        let (streams, mut opened) = tokio::sync::mpsc::unbounded_channel();
        let mut session = TorSession::recording(CancellationToken::new(), streams);
        let mut prefs = tor_prefs(Some("JP")).unwrap();
        Arc::get_mut(&mut session).unwrap().prefs = prefs.clone();
        let cancel = CancellationToken::new();
        let deadline = Instant::now() + TOR_CONNECT_TIMEOUT;
        let probe = session.probe(deadline, &cancel);
        tokio::pin!(probe);
        assert!(futures::poll!(&mut probe).is_pending());
        assert_eq!(opened.try_recv().unwrap(), format!("1.1.1.1:443 {prefs:?}"));

        prefs.optimistic();
        let data = session.connect("app.test", 443, deadline, &cancel);
        tokio::pin!(data);
        assert!(futures::poll!(&mut data).is_pending());
        assert_eq!(
            opened.try_recv().unwrap(),
            format!("app.test:443 {prefs:?}")
        );
        let peer = "192.0.2.1:443".parse().unwrap();
        let region = session.connect_region(Some("JP"), false, peer, deadline, &cancel);
        tokio::pin!(region);
        assert!(futures::poll!(&mut region).is_pending());
        assert_eq!(opened.try_recv().unwrap(), format!("{peer} {prefs:?}"));
        assert!(matches!(probe.await, Err(DialError::Timeout)));
    }

    #[tokio::test]
    async fn stopped_or_expired_bootstrap_does_not_touch_the_cache() {
        let root = tempfile::tempdir().unwrap();
        let cache = root.path().join("unused");
        for stopped in [false, true] {
            let cancel = CancellationToken::new();
            if stopped {
                cancel.cancel();
            }
            let result = TorSession::start(&cache, None, None, &cancel, Instant::now()).await;
            assert!(matches!(
                (stopped, result),
                (true, Err(TorError::Cancelled)) | (false, Err(TorError::Timeout))
            ));
            assert!(!cache.exists());
        }
    }

    #[tokio::test(start_paused = true)]
    async fn dropping_a_bridge_releases_a_silent_peer_without_stopping_the_next_stream() {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};

        tokio::time::timeout(std::time::Duration::from_secs(1), async {
            let session = CancellationToken::new();
            let (socket, mut old_peer) = tokio::io::duplex(64);
            let old = bridge_stream(socket, &session);
            drop(old);
            let (socket, mut peer) = tokio::io::duplex(64);
            let mut next = bridge_stream(socket, &session);

            let mut byte = [0];
            assert_eq!(old_peer.read(&mut byte).await.unwrap(), 0);
            // A half-close alone would still leave the old reader waiting.
            assert!(old_peer.write_all(b"x").await.is_err());
            peer.write_all(b"y").await.unwrap();
            futures::io::AsyncReadExt::read_exact(&mut next, &mut byte)
                .await
                .unwrap();
            assert_eq!(&byte, b"y");

            session.cancel();
            assert_eq!(peer.read(&mut byte).await.unwrap(), 0);
            assert!(peer.write_all(b"z").await.is_err());
            drop(next);
        })
        .await
        .expect("bridges must stop even when the remote peer never sends EOF");
    }

    #[tokio::test]
    #[ignore = "requires the public Tor network"]
    async fn live_bootstrap_and_stream() {
        let directory = tempfile::tempdir().unwrap();
        let cancel = CancellationToken::new();
        let deadline = Instant::now() + std::time::Duration::from_secs(150);
        let session = TorSession::start(directory.path(), Some("US"), None, &cancel, deadline)
            .await
            .expect("bootstrap Tor");
        let stream = session
            .connect("1.1.1.1", 443, deadline, &cancel)
            .await
            .expect("Tor stream");
        drop(stream);
        drop(session);
        let next = Instant::now() + std::time::Duration::from_secs(60);
        let session = TorSession::start(directory.path(), Some("US"), None, &cancel, next)
            .await
            .expect("reuse Tor cache directory");
        drop(session);
    }
}
