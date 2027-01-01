//! Event-driven scheduling for established CONNECT-IP replacement attempts.
use super::*;
use crate::socket::PhysicalNetworkSnapshot;

use voidline_core::recovery::{NETWORK_SETTLE, RETRY_INTERVAL};

/// Reserve finite helper and refreshed-pin attempts for a usable network.
/// Ordinary continuous recovery keeps its independent periodic retry timer.
pub(super) async fn wait_for_usable_network(
    protector: &dyn SocketProtector,
    policy: IpPolicy,
    mut settle: bool,
) {
    let Some(mut network) = protector.subscribe_physical_network() else {
        return;
    };
    loop {
        let current = *network.borrow_and_update();
        let usable = current.usable_for(policy);
        // Platforms without an availability signal still perform the
        // normal generation, address-family and socket protection checks.
        if usable.is_none() || (usable == Some(true) && !settle) {
            return;
        }
        tokio::select! {
            biased;
            changed = network.wait_for(|next| *next != current) => {
                if changed.is_err() { return; }
                settle = true;
            }
            _ = tokio::time::sleep(NETWORK_SETTLE), if usable == Some(true) => return,
        }
    }
}

pub(super) async fn wait_for_dial_network(
    protector: &dyn SocketProtector,
    policy: IpPolicy,
    packet_io: &mut PacketIo,
    cancellation: &CancellationToken,
    settle: bool,
) -> bool {
    while_draining(
        wait_for_usable_network(protector, policy, settle),
        packet_io,
        cancellation,
    )
    .await
    .is_some()
}

/// Keep draining the TUN without forwarding traffic while the path is unverified.
pub(super) async fn while_draining<T>(
    operation: impl Future<Output = T>,
    packet_io: &mut PacketIo,
    cancellation: &CancellationToken,
) -> Option<T> {
    tokio::pin!(operation);
    loop {
        tokio::select! {
            biased;
            _ = cancellation.cancelled() => return None,
            result = &mut operation => return Some(result),
            batch = packet_io.receive_outgoing_batch() => { batch?; },
        }
    }
}

/// Keep the dial owned until its candidate tasks and platform grants have
/// been released. An interrupted caller must also close any late success.
pub(super) async fn drive_dial<T>(
    dial: impl Future<Output = Result<T, TransportError>>,
    scoped: &ConnectionTelemetry,
    packet_io: &mut PacketIo,
    cancellation: &CancellationToken,
    network_changed: impl Future<Output = ()>,
    into_tunnel: impl FnOnce(T) -> MasqueTunnel,
) -> Option<Result<T, TransportError>> {
    tokio::pin!(dial);
    let mut interrupted = tokio::select! {
        biased;
        _ = cancellation.cancelled() => None,
        _ = network_changed => Some(TransportError::UnderlyingNetworkChanged),
        result = while_draining(&mut dial, packet_io, cancellation) => match result {
            Some(result) => return Some(result),
            None => None,
        },
    };
    scoped.cancel_startup();
    match crate::endpoint_race::check_candidate(dial.await.map(into_tunnel)).await {
        Ok(late) => crate::endpoint_race::RaceConnection::shutdown(late).await,
        Err(error) if interrupted.is_some() => {
            crate::endpoint_race::retain_failure(&mut interrupted, error);
        }
        Err(_) => {}
    }
    interrupted.map(Err)
}

pub(super) struct ReconnectSchedule {
    network: Option<watch::Receiver<PhysicalNetworkSnapshot>>,
    observed: Option<PhysicalNetworkSnapshot>,
    fast_retry_at: Option<Instant>,
    policy: IpPolicy,
}

impl ReconnectSchedule {
    pub(super) fn new(protector: &dyn SocketProtector, policy: IpPolicy) -> Self {
        let network = protector.subscribe_physical_network();
        let observed = network.as_ref().map(|rx| *rx.borrow());
        Self {
            network,
            observed,
            fast_retry_at: None,
            policy,
        }
    }

    fn observe(&mut self, next: Option<PhysicalNetworkSnapshot>) {
        if let (Some(old), Some(next)) = (self.observed, next)
            && (next.generation < old.generation || next == old)
        {
            return;
        }
        let old = self.observed;
        self.observed = next;
        if next.is_some_and(|state| state.usable_for(self.policy) == Some(true)) && old != next {
            self.fast_retry_at = Some(Instant::now() + NETWORK_SETTLE);
        } else {
            self.fast_retry_at = None;
        }
    }

    fn refresh(&mut self) {
        if let Some(rx) = self.network.as_mut() {
            let next = *rx.borrow_and_update();
            self.observe(Some(next));
        }
    }

    async fn changed(&mut self) {
        let Some(rx) = self.network.as_mut() else {
            std::future::pending::<()>().await;
            return;
        };
        if rx.changed().await.is_err() {
            self.network = None;
            self.observe(None);
        } else {
            self.refresh();
        }
    }

    /// Network observations can accelerate retry, but never suspend the timer.
    /// Cancellation or closed packet input returns None.
    pub(super) async fn wait(
        &mut self,
        delay: Duration,
        packet_io: &mut PacketIo,
        cancellation: &CancellationToken,
    ) -> Option<bool> {
        self.refresh();
        let retry_at = Instant::now() + delay.min(RETRY_INTERVAL);
        loop {
            let deadline = self.fast_retry_at.map_or(retry_at, |at| at.min(retry_at));
            tokio::select! {
                biased;
                _ = cancellation.cancelled() => return None,
                _ = self.changed() => {},
                _ = tokio::time::sleep_until(deadline) => {
                    return Some(self.fast_retry_at.take().is_some());
                },
                batch = packet_io.receive_outgoing_batch() => { batch?; },
            }
        }
    }

    /// A duplicate or stale notification cannot cancel a current attempt.
    pub(super) async fn changed_during_dial(&mut self) {
        let baseline = self.observed;
        while self.observed == baseline {
            self.changed().await;
        }
    }
}
