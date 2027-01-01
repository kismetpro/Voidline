//! A single owner polls every source, including after cancellation. This
//! avoids detached workers and lets ties follow source order, independently
//! of the order in which the executor scheduled the underlying IO.
use super::*;
use std::{
    future::{Future, poll_fn},
    pin::Pin,
    task::Poll,
};

type Outcome<S, T> = (Option<S>, Result<T, TransportError>);
type Pending<'a, S, T> = Pin<Box<dyn Future<Output = Outcome<S, T>> + Send + 'a>>;

pub(super) trait Target: RaceConnection {
    /// Called only after the driver has stopped, so this never waits for a
    /// live target or delays another candidate's handshake.
    fn closed_error(self) -> impl Future<Output = TransportError> + Send;
}

impl Target for Admitted {
    async fn closed_error(self) -> TransportError {
        let (_, _, driver, _) = self.connection.0.into_parts();
        match driver.wait().await {
            Ok(()) => TransportError::TunnelClosed,
            Err(error) => error,
        }
    }
}

pub(super) async fn check_target<T: Target>(
    result: Result<T, TransportError>,
) -> Result<T, TransportError> {
    match result {
        Ok(target) if !target.is_alive() => Err(target.closed_error().await),
        result => result,
    }
}

fn authentication_rejected(error: &TransportError) -> bool {
    matches!(error, TransportError::Http3ConnectRejected(401 | 403))
        || matches!(error, TransportError::ConnectRejected(status) if matches!(status.as_u16(), 401 | 403))
}

pub(crate) fn terminal(error: &TransportError) -> bool {
    failure_priority(error) != 0
}

pub(super) fn on_network_change(error: TransportError) -> TransportError {
    if failure_priority(&error) > failure_priority(&TransportError::UnderlyingNetworkChanged) {
        error
    } else {
        TransportError::UnderlyingNetworkChanged
    }
}

// A late sibling may report a rejected pin while a different helper is
// shutting down. Never start a refresh over a failed cleanup or a denial.
fn failure_priority(error: &TransportError) -> u8 {
    match error {
        TransportError::ExitRegion(RegionError::Cleanup)
        | TransportError::VpnGate(GateFailure::Cleanup) => 4,
        TransportError::InvalidIdentity
        | TransportError::InvalidPrivateKey
        | TransportError::InvalidEndpointPin
        | TransportError::SocketProtection(_) => 3,
        error if authentication_rejected(error) => 3,
        // A scoped socket refusal may be the first indication that every
        // helper in the round is on a retired network.
        TransportError::UnderlyingNetworkChanged => 2,
        TransportError::EndpointPinMismatch => 1,
        _ => 0,
    }
}

async fn timed<S, T: Target>(
    work: impl Future<Output = Outcome<S, T>>,
    cancel: CancellationToken,
    deadline: Instant,
) -> Outcome<S, T> {
    tokio::pin!(work);
    // Do not drop work here. OpenVPN and token rotation both have cleanup
    // obligations even when a different source has already won.
    let completed = tokio::select! {
        biased;
        _ = cancel.cancelled() => None,
        _ = tokio::time::sleep_until(deadline) => None,
        output = &mut work => Some(output),
    };
    let (next, result) = match completed {
        Some(value) => value,
        None => {
            cancel.cancel();
            work.await
        }
    };
    if !cancel.is_cancelled() && Instant::now() < deadline {
        return (next, result);
    }
    // Even a late admission can already contain a completed driver denial.
    let result = check_target(result).await;
    if result.as_ref().is_err_and(terminal) {
        return (next, result);
    }
    if let Ok(late) = result {
        late.shutdown().await;
    }
    (next, Err(RegionError::Timeout.into()))
}

/// Each lane owns its unused candidates. Returning Some(lane) makes one
/// replacement possible only after the previous attempt has fully stopped.
pub(super) async fn run<'a, S: Send + 'a, T: Target>(
    sources: Vec<S>,
    mut round: Round,
    mut attempt_slice: impl FnMut(&S) -> Option<Duration>,
    mut start: impl FnMut(S, CancellationToken, Instant) -> Pending<'a, S, T>,
    interrupted: impl Future<Output = TransportError>,
) -> Result<T, TransportError> {
    let cancel = CancellationToken::new();
    let _guard = cancel.clone().drop_guard();
    let mut pending: Vec<Option<Pending<'a, S, T>>> = (0..sources.len()).map(|_| None).collect();
    let mut queued: Vec<_> = sources.into_iter().map(Some).collect();
    let mut fatal = None;
    let mut winner = None;
    let mut last = RegionError::NoNodes;
    tokio::pin!(interrupted);
    loop {
        if !cancel.is_cancelled() {
            for (index, source) in queued.iter_mut().enumerate() {
                let Some(source) = source.take() else {
                    continue;
                };
                let slice = attempt_slice(&source);
                match round.next_deadline_with(slice) {
                    Ok(Some(deadline)) => {
                        let token = cancel.child_token();
                        let work = start(source, token.clone(), deadline);
                        pending[index] = Some(Box::pin(timed(work, token, deadline)));
                    }
                    Ok(None) => break,
                    Err(error) => {
                        fatal = Some(error.into());
                        cancel.cancel();
                        break;
                    }
                }
            }
        }
        if pending.iter().all(Option::is_none) {
            break;
        }
        let batch = tokio::select! {
            biased;
            error = &mut interrupted, if fatal.is_none() => {
                fatal = Some(error);
                cancel.cancel();
                continue;
            }
            _ = tokio::time::sleep_until(round.expires), if fatal.is_none() => {
                fatal = Some(RegionError::Timeout.into());
                cancel.cancel();
                continue;
            }
            completed = poll_fn(|cx| {
                let mut batch = Vec::new();
                for (index, slot) in pending.iter_mut().enumerate() {
                    if let Some(task) = slot
                        && let Poll::Ready(output) = task.as_mut().poll(cx)
                    {
                        *slot = None;
                        batch.push((index, output));
                    }
                }
                if batch.is_empty() { Poll::Pending } else { Poll::Ready(batch) }
            }) => completed,
        };
        for (index, (next, result)) in batch {
            // A helper can outlive its target. Do not cancel other sources
            // for a connection that has already closed during teardown.
            match check_target(result).await {
                Ok(connection) if !cancel.is_cancelled() => {
                    winner = Some(connection);
                    cancel.cancel();
                }
                Ok(late) => late.shutdown().await,
                Err(error) if terminal(&error) => {
                    if fatal
                        .as_ref()
                        .is_none_or(|prior| failure_priority(&error) > failure_priority(prior))
                    {
                        fatal = Some(error);
                    }
                    cancel.cancel();
                }
                Err(error) if !cancel.is_cancelled() => {
                    let reason = match error {
                        TransportError::ExitRegion(reason) => reason,
                        _ => RegionError::HelperUnavailable,
                    };
                    // A source missing its directory must not erase a more
                    // informative failure observed on a working path.
                    if matches!(
                        last,
                        RegionError::NoNodes | RegionError::DirectoryUnavailable
                    ) || !matches!(
                        reason,
                        RegionError::NoNodes | RegionError::DirectoryUnavailable
                    ) {
                        last = reason;
                    }
                    queued[index] = next;
                }
                Err(_) => {}
            }
        }
    }
    if Instant::now() >= round.expires && fatal.is_none() {
        fatal = Some(RegionError::Timeout.into());
    }
    if let Some(connection) = winner {
        // The remaining helpers may have taken time to join.
        return match (fatal, check_target(Ok(connection)).await) {
            (None, result) => result,
            (Some(error), Ok(connection)) => {
                connection.shutdown().await;
                Err(error)
            }
            (Some(prior), Err(error)) if failure_priority(&error) > failure_priority(&prior) => {
                Err(error)
            }
            (Some(prior), Err(_)) => Err(prior),
        };
    }
    Err(fatal.unwrap_or_else(|| last.into()))
}

#[cfg(test)]
mod tests;
