//! Shared stream frontend ownership; only L4 clients own an outer QUIC session.
use crate::l4::{BufferBudget, L4Client, L4Metrics};
use crate::netstack::RuntimeHealth;
use crate::tcp::{DialError, FlowClass, TcpDialer, TcpStream, TcpTarget};
use async_trait::async_trait;
use std::sync::{Arc, Mutex};
use tokio::sync::watch;
use tokio::time::Instant;
use tokio_util::sync::CancellationToken;
use voidline_core::vpngate::{GateFailure, GateStatus};

/// The health watcher may not have run yet when a new stream arrives.
/// Check the exact WARP session that completed the exit handshake.
#[derive(Default)]
pub(crate) struct ExitVerification(Mutex<Option<u64>>);

impl ExitVerification {
    pub(crate) fn current(&self, network: &crate::InternalNetwork) -> Option<u64> {
        let verified = (*self.0.lock().unwrap_or_else(|e| e.into_inner()))?;
        (network.control_generation() == Some(verified)).then_some(verified)
    }

    pub(crate) fn set(&self, generation: Option<u64>) {
        *self.0.lock().unwrap_or_else(|e| e.into_inner()) = generation;
    }
}

#[derive(Clone)]
pub(crate) enum FinalExit {
    Proxy(Arc<crate::proxy_exit::ProxyDialer>),
    Tor(Arc<crate::tor_exit::TorExitDialer>),
}

impl FinalExit {
    pub(crate) fn status_sender(&self) -> watch::Sender<GateStatus> {
        match self {
            Self::Proxy(p) => p.status.clone(),
            Self::Tor(p) => p.status.clone(),
        }
    }
    pub(crate) fn cancellation(&self) -> CancellationToken {
        match self {
            Self::Proxy(p) => p.cancellation.clone(),
            Self::Tor(p) => p.cancellation.clone(),
        }
    }
    pub(crate) fn is_verified(&self) -> bool {
        match self {
            Self::Proxy(p) => p.verified.current(&p.network).is_some(),
            Self::Tor(p) => p.verified.current(&p.network).is_some(),
        }
    }
    pub(crate) fn invalidate(&self) {
        match self {
            Self::Proxy(p) => p.verified.set(None),
            Self::Tor(p) => p.verified.set(None),
        }
    }
    pub(crate) fn fail(&self, failure: GateFailure) {
        match self {
            Self::Proxy(p) => p.fail(failure),
            Self::Tor(p) => p.fail(failure),
        }
    }
    pub(crate) async fn verify(&self, deadline: Instant) -> Result<(), DialError> {
        match self {
            Self::Proxy(p) => p.verify(deadline).await,
            Self::Tor(p) => p.verify(deadline).await,
        }
    }
    fn pool_generation(&self) -> Option<u64> {
        match self {
            Self::Proxy(p) => p.pool_generation(),
            Self::Tor(p) => p.pool_generation(),
        }
    }
    pub(crate) fn session_generation(&self) -> Option<u64> {
        match self {
            Self::Proxy(p) => p.session_generation(),
            Self::Tor(p) => p.session_generation(),
        }
    }
    pub(crate) async fn connect(
        &self,
        target: TcpTarget,
        deadline: Instant,
        cancel: &CancellationToken,
        class: FlowClass,
    ) -> Result<TcpStream, DialError> {
        match self {
            Self::Proxy(p) => p.connect(target, deadline, cancel, class).await,
            Self::Tor(p) => p.connect(target, deadline, cancel, class).await,
        }
    }
}

pub(crate) struct StreamClient {
    pub(crate) l4: Option<Arc<L4Client>>,
    pub(crate) proxy: Option<Arc<crate::proxy_exit::ProxyDialer>>,
    pub(crate) tor: Option<Arc<crate::tor_exit::TorExitDialer>>,
    pub(crate) budget: Arc<BufferBudget>,
    pub(crate) metrics: Arc<L4Metrics>,
    pub(crate) health: watch::Receiver<RuntimeHealth>,
}
impl StreamClient {
    pub(crate) fn l4(client: Arc<L4Client>) -> Arc<Self> {
        Arc::new(Self {
            budget: client.budget.clone(),
            metrics: client.metrics.clone(),
            health: client.health.clone(),
            l4: Some(client),
            proxy: None,
            tor: None,
        })
    }
    pub(crate) fn has_final_exit(&self) -> bool {
        self.proxy.is_some() || self.tor.is_some()
    }
    pub(crate) fn final_exit(&self) -> Option<FinalExit> {
        self.proxy
            .clone()
            .map(FinalExit::Proxy)
            .or_else(|| self.tor.clone().map(FinalExit::Tor))
    }
    pub(crate) fn snapshot(&self) -> voidline_core::L4Snapshot {
        self.l4
            .as_ref()
            .map_or_else(Default::default, |c| c.snapshot())
    }
    pub(crate) fn cancel(&self) {
        if let Some(c) = &self.l4 {
            c.cancel();
        }
        if let Some(c) = &self.proxy {
            c.cancellation.cancel();
        }
        if let Some(c) = &self.tor {
            c.cancellation.cancel();
        }
    }
    pub(crate) async fn shutdown(&self) {
        self.cancel();
        if let Some(c) = &self.l4 {
            c.shutdown().await;
        }
    }
}
#[async_trait]
impl TcpDialer for StreamClient {
    fn is_ready(&self) -> bool {
        self.pool_generation().is_some()
    }
    fn pool_generation(&self) -> Option<u64> {
        if !matches!(*self.health.borrow(), RuntimeHealth::Connected { .. }) {
            return None;
        }
        self.l4
            .as_ref()
            .and_then(|c| c.pool_generation())
            .or_else(|| self.final_exit().and_then(|exit| exit.pool_generation()))
    }
    fn session_generation(&self) -> Option<u64> {
        if !self.is_ready() {
            return None;
        }
        self.l4
            .as_ref()
            .and_then(|c| c.session_generation())
            .or_else(|| self.final_exit().and_then(|exit| exit.session_generation()))
    }
    async fn connect(
        &self,
        target: TcpTarget,
        deadline: Instant,
        cancel: &CancellationToken,
        class: FlowClass,
    ) -> Result<TcpStream, DialError> {
        if let Some(c) = &self.l4 {
            c.connect(target, deadline, cancel, class).await
        } else if let Some(exit) = self.final_exit() {
            exit.connect(target, deadline, cancel, class).await
        } else {
            Err(DialError::Closed)
        }
    }
}
