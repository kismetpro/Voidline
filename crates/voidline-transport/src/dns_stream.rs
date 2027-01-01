//! Bounded DNS-over-TCP pool over a selected stream dialer. No UDP fallback.
use std::collections::HashMap;
use std::net::SocketAddr;
use std::sync::{Arc, Mutex, Weak};
use std::time::Duration;

use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::sync::Semaphore;
use tokio::time::{Instant, sleep_until};
use tokio_util::sync::CancellationToken;

use crate::l4::DNS_OPERATIONS;
use crate::tcp::{DialError, FlowClass, TcpDialer, TcpStream, TcpTarget};

const DNS_TIMEOUT: Duration = Duration::from_secs(4);
const IDLE_TIMEOUT: Duration = Duration::from_secs(30);

#[cfg(test)]
pub(crate) fn test_stack_health() -> tokio::sync::watch::Sender<crate::RuntimeHealth> {
    tokio::sync::watch::channel(crate::RuntimeHealth::Connected {
        path: crate::RuntimePath {
            transport: voidline_core::Transport::Http3,
            endpoint_family: voidline_core::AddressFamily::Ipv4,
            ipv4_available: true,
            ipv6_available: false,
        },
        reconnect_count: 0,
    })
    .0
}

struct Entry {
    pool_generation: Option<u64>,
    server: TcpTarget,
    stream: TcpStream,
    used: Instant,
    generation: Option<u64>,
}

/// A parent DNS race can drop this query before its own timeout branch is
/// polled. Count expired work on drop, but not a losing candidate cancelled
/// before its deadline. The stream and permits still belong to the future.
struct QueryObservation<'a> {
    metrics: &'a crate::l4::L4Metrics,
    deadline: Instant,
    recorded: bool,
}

impl QueryObservation<'_> {
    fn record(&mut self, result: &Result<Vec<u8>, DialError>) {
        self.metrics.update(|m| match result {
            Ok(_) => m.dns_successes += 1,
            Err(error) => {
                m.dns_failures += 1;
                if *error == DialError::Timeout {
                    m.dns_timeouts += 1;
                }
            }
        });
        self.recorded = true;
    }
}

impl Drop for QueryObservation<'_> {
    fn drop(&mut self) {
        if !self.recorded && Instant::now() >= self.deadline {
            self.metrics.update(|m| {
                m.dns_failures += 1;
                m.dns_timeouts += 1;
            });
        }
    }
}

pub(crate) struct StreamDns {
    dialer: Arc<dyn TcpDialer>,
    protector: Arc<dyn crate::SocketProtector>,
    cancellation: CancellationToken,
    admitted: Arc<Semaphore>,
    operations: Arc<Semaphore>,
    resolvers: Mutex<HashMap<TcpTarget, Weak<Semaphore>>>,
    idle: Mutex<Vec<Entry>>,
    metrics: Arc<crate::l4::L4Metrics>,
}

impl StreamDns {
    pub(crate) fn over_stack(
        channel: ts_netstack_smoltcp::netcore::Channel,
        ipv4: std::net::Ipv4Addr,
        ipv6: std::net::Ipv6Addr,
        protector: Arc<dyn crate::SocketProtector>,
        health: tokio::sync::watch::Receiver<crate::RuntimeHealth>,
        cancellation: CancellationToken,
    ) -> Self {
        Self::new(
            Arc::new(crate::tcp::RuntimeStackDialer {
                inner: crate::tcp::StackDialer {
                    channel,
                    ipv4,
                    ipv6,
                },
                health,
                cancellation: cancellation.clone(),
            }),
            protector,
            cancellation,
            Arc::default(),
        )
    }
    pub(crate) fn new(
        dialer: Arc<dyn TcpDialer>,
        protector: Arc<dyn crate::SocketProtector>,
        cancellation: CancellationToken,
        metrics: Arc<crate::l4::L4Metrics>,
    ) -> Self {
        Self {
            dialer,
            protector,
            cancellation,
            admitted: Arc::new(Semaphore::new(80)),
            operations: Arc::new(Semaphore::new(DNS_OPERATIONS)),
            resolvers: Mutex::new(HashMap::new()),
            idle: Mutex::new(Vec::new()),
            metrics,
        }
    }

    pub(crate) async fn query(
        &self,
        server: SocketAddr,
        query: &[u8],
        deadline: Instant,
    ) -> Result<Vec<u8>, DialError> {
        self.query_target(TcpTarget::address(server), query, deadline)
            .await
    }

    pub(crate) async fn query_target(
        &self,
        server: TcpTarget,
        query: &[u8],
        deadline: Instant,
    ) -> Result<Vec<u8>, DialError> {
        crate::split_dns::validate_query_bytes(query).map_err(|_| DialError::Protocol)?;
        let _admitted = self
            .admitted
            .clone()
            .try_acquire_owned()
            .map_err(|_| DialError::Budget)?;
        let deadline = deadline.min(Instant::now() + DNS_TIMEOUT);
        let generation = self.protector.network_generation();
        let resolver = {
            let mut resolvers = self.resolvers.lock().unwrap_or_else(|e| e.into_inner());
            resolvers.retain(|_, value| value.strong_count() != 0);
            if let Some(value) = resolvers.get(&server).and_then(Weak::upgrade) {
                value
            } else {
                if resolvers.len() >= 80 {
                    return Err(DialError::Budget);
                }
                let value = Arc::new(Semaphore::new(2));
                resolvers.insert(server.clone(), Arc::downgrade(&value));
                value
            }
        };
        let mut observation = QueryObservation {
            metrics: &self.metrics,
            deadline,
            recorded: false,
        };
        let work = async {
            // Acquire the resolver-local slot before the global active slot;
            // a slow resolver cannot occupy all sixteen active operations.
            let _resolver = resolver
                .acquire_owned()
                .await
                .map_err(|_| DialError::Closed)?;
            let _operation = self
                .operations
                .clone()
                .acquire_owned()
                .await
                .map_err(|_| DialError::Closed)?;
            let reused = {
                let mut idle = self.idle.lock().unwrap_or_else(|e| e.into_inner());
                if self.protector.network_generation() != generation {
                    return Err(DialError::Closed);
                }
                self.retain_current(&mut idle, generation);
                let result = idle
                    .iter()
                    .position(|e| e.server == server)
                    .map(|i| idle.remove(i));
                // Idle streams retain their dialer's DNS permits. Reserve room
                // for active operations (including this miss) before dialing.
                // Successful exchanges return to the back in last-use order.
                if result.is_none() && idle.len() > self.operations.available_permits() {
                    idle.remove(0);
                }
                result
            };
            let was_reused = reused.is_some();
            let mut entry = match reused {
                Some(entry) => entry,
                None => self.dial(server.clone(), generation, deadline).await?,
            };
            self.ensure_current(&entry)?;
            let response = match exchange(&mut entry.stream, query).await {
                Ok(response) => response,
                Err(_) if was_reused => {
                    drop(entry);
                    entry = self.dial(server, generation, deadline).await?;
                    self.ensure_current(&entry)?;
                    exchange(&mut entry.stream, query).await?
                }
                Err(error) => return Err(error),
            };
            crate::split_dns::validate_response_bytes(query, &response)
                .map_err(|_| DialError::Protocol)?;
            // A truncated TCP answer cannot satisfy the question. Discard the
            // stream instead of pooling an incomplete response as success.
            if response[2] & 0x02 != 0 {
                return Err(DialError::Protocol);
            }
            self.ensure_current(&entry)?;
            let mut idle = self.idle.lock().unwrap_or_else(|e| e.into_inner());
            let for_server = idle.iter().filter(|e| e.server == entry.server).count();
            if idle.len() < DNS_OPERATIONS && for_server < 2 {
                entry.used = Instant::now();
                idle.push(entry);
            }
            Ok(response)
        };
        // A newly available slot can wake a query after its deadline. Poll
        // cancellation and expiry before taking a pooled stream or dialing.
        let result = tokio::select! {
            biased;
            _ = self.cancellation.cancelled() => Err(DialError::Cancelled),
            _ = sleep_until(deadline) => Err(DialError::Timeout),
            result = work => result,
        };
        observation.record(&result);
        result
    }

    async fn dial(
        &self,
        server: TcpTarget,
        generation: Option<u64>,
        deadline: Instant,
    ) -> Result<Entry, DialError> {
        let before = self.dialer.pool_generation();
        let stream = self
            .dialer
            .connect(server.clone(), deadline, &self.cancellation, FlowClass::Dns)
            .await?;
        // L4 can retry an undelivered CONNECT on a new session and tag the
        // resulting stream. An untagged packet stream needs the pre-dial epoch.
        let pool_generation = if stream.session_generation().is_some() {
            self.dialer.pool_generation()
        } else {
            before
        };
        Ok(Entry {
            pool_generation,
            server,
            stream,
            used: Instant::now(),
            generation,
        })
    }

    fn ensure_current(&self, entry: &Entry) -> Result<(), DialError> {
        if !self.dialer.is_ready()
            || self.protector.network_generation() != entry.generation
            || entry.stream.session_generation() != self.dialer.session_generation()
            || entry.pool_generation != self.dialer.pool_generation()
        {
            return Err(DialError::Closed);
        }
        Ok(())
    }

    fn retain_current(&self, idle: &mut Vec<Entry>, generation: Option<u64>) {
        let pool_generation = self.dialer.pool_generation();
        idle.retain(|e| {
            e.used.elapsed() < IDLE_TIMEOUT
                && e.generation == generation
                && e.pool_generation == pool_generation
        });
    }

    pub(crate) fn prune(&self) {
        let mut idle = self.idle.lock().unwrap_or_else(|e| e.into_inner());
        self.retain_current(&mut idle, self.protector.network_generation());
    }

    pub(crate) fn clear(&self) {
        self.idle.lock().unwrap_or_else(|e| e.into_inner()).clear();
        self.resolvers
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clear();
    }
}

async fn exchange(stream: &mut TcpStream, query: &[u8]) -> Result<Vec<u8>, DialError> {
    let length = u16::try_from(query.len()).map_err(|_| DialError::Protocol)?;
    stream
        .write_u16(length)
        .await
        .map_err(|_| DialError::Closed)?;
    stream
        .write_all(query)
        .await
        .map_err(|_| DialError::Closed)?;
    stream.flush().await.map_err(|_| DialError::Closed)?;
    let length = stream.read_u16().await.map_err(|_| DialError::Closed)? as usize;
    if length < 12 {
        return Err(DialError::Protocol);
    }
    let mut response = vec![0u8; length];
    stream
        .read_exact(&mut response)
        .await
        .map_err(|_| DialError::Closed)?;
    Ok(response)
}

#[cfg(test)]
mod tests {
    use super::*;
    use async_trait::async_trait;
    use std::io;
    use std::pin::Pin;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::task::{Context, Poll};
    use tokio::io::{AsyncRead, AsyncWrite, DuplexStream, ReadBuf};
    use tokio::sync::Notify;

    struct MemoryStream {
        stream: DuplexStream,
        live: Arc<AtomicUsize>,
    }
    impl crate::tcp::TcpIo for MemoryStream {
        fn local_addr(&self) -> io::Result<SocketAddr> {
            Ok("127.0.0.1:12345".parse().unwrap())
        }
    }
    impl AsyncRead for MemoryStream {
        fn poll_read(
            mut self: Pin<&mut Self>,
            cx: &mut Context<'_>,
            buf: &mut ReadBuf<'_>,
        ) -> Poll<io::Result<()>> {
            Pin::new(&mut self.stream).poll_read(cx, buf)
        }
    }
    impl AsyncWrite for MemoryStream {
        fn poll_write(
            mut self: Pin<&mut Self>,
            cx: &mut Context<'_>,
            buf: &[u8],
        ) -> Poll<io::Result<usize>> {
            Pin::new(&mut self.stream).poll_write(cx, buf)
        }
        fn poll_flush(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
            Pin::new(&mut self.stream).poll_flush(cx)
        }
        fn poll_shutdown(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
            Pin::new(&mut self.stream).poll_shutdown(cx)
        }
    }
    impl Drop for MemoryStream {
        fn drop(&mut self) {
            self.live.fetch_sub(1, Ordering::SeqCst);
        }
    }
    #[derive(Default)]
    struct MemoryDialer {
        targets: Mutex<Vec<TcpTarget>>,
        live: Arc<AtomicUsize>,
        queried: Arc<Notify>,
        silent: bool,
        connect_delay: Duration,
        response_delay: Duration,
    }
    #[async_trait]
    impl TcpDialer for MemoryDialer {
        async fn connect(
            &self,
            target: TcpTarget,
            _: Instant,
            cancel: &CancellationToken,
            class: FlowClass,
        ) -> Result<TcpStream, DialError> {
            assert_eq!(class, FlowClass::Dns);
            assert!(self.live.load(Ordering::SeqCst) < DNS_OPERATIONS);
            self.targets.lock().unwrap().push(target);
            tokio::select! {
                _ = cancel.cancelled() => return Err(DialError::Cancelled),
                _ = tokio::time::sleep(self.connect_delay) => {},
            }
            let (stream, mut peer) = tokio::io::duplex(4096);
            let silent = self.silent;
            let response_delay = self.response_delay;
            let queried = self.queried.clone();
            let cancel = cancel.clone();
            tokio::spawn(async move {
                let work = async {
                    loop {
                        let Ok(length) = peer.read_u16().await else {
                            return;
                        };
                        let mut query = vec![0; usize::from(length)];
                        if peer.read_exact(&mut query).await.is_err() {
                            return;
                        }
                        queried.notify_one();
                        if silent {
                            std::future::pending::<()>().await;
                        }
                        tokio::time::sleep(response_delay).await;
                        query[2..4].copy_from_slice(&[0x81, 0x80]);
                        if peer.write_u16(query.len() as u16).await.is_err()
                            || peer.write_all(&query).await.is_err()
                        {
                            return;
                        }
                    }
                };
                tokio::select! { _ = cancel.cancelled() => {}, _ = work => {} }
            });
            self.live.fetch_add(1, Ordering::SeqCst);
            Ok(Box::new(MemoryStream {
                stream,
                live: self.live.clone(),
            }))
        }
    }
    fn query() -> Vec<u8> {
        let mut query = vec![0x12, 0x34, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0];
        query.extend_from_slice(b"\x07example\x04test\0\0\x01\0\x01");
        query
    }
    fn pool(dialer: Arc<MemoryDialer>, cancel: CancellationToken) -> Arc<StreamDns> {
        Arc::new(StreamDns::new(
            dialer,
            Arc::new(crate::socket::NoopSocketProtector),
            cancel,
            Arc::default(),
        ))
    }

    #[tokio::test(start_paused = true)]
    async fn concurrent_cold_proxy_dns_questions_finish_and_reuse_streams() {
        let dialer = Arc::new(MemoryDialer {
            connect_delay: Duration::from_millis(2100),
            response_delay: Duration::from_millis(200),
            ..Default::default()
        });
        let cancel = CancellationToken::new();
        let dns = pool(dialer.clone(), cancel.clone());
        let resolver = Arc::new(crate::split_dns::SplitDnsResolver::for_l4(
            dns.clone(),
            &["192.0.2.53".parse().unwrap()],
            Arc::new(crate::geo_direct::GeoDirectPolicy::disabled()),
            Arc::new(crate::socket::NoopSocketProtector),
            crate::NetworkQualityTelemetry::default(),
        ));
        let start = Instant::now();
        let mut questions = tokio::task::JoinSet::new();
        for (id, kind) in [(1_u16, 1_u16), (2, 28), (3, 65)] {
            let resolver = resolver.clone();
            questions.spawn(async move {
                let mut query = query();
                query[..2].copy_from_slice(&id.to_be_bytes());
                let at = query.len() - 4;
                query[at..at + 2].copy_from_slice(&kind.to_be_bytes());
                let response = resolver.handle_l4(&query, true).await;
                crate::split_dns::validate_response_bytes(&query, &response).unwrap();
                assert_eq!(response[3] & 15, 0, "proxy setup must not become SERVFAIL");
            });
        }
        while let Some(result) = questions.join_next().await {
            result.unwrap();
        }
        assert!(start.elapsed() >= Duration::from_millis(2300));
        assert!(start.elapsed() < Duration::from_secs(4));
        assert_eq!(dialer.targets.lock().unwrap().len(), 2);
        assert_eq!(dialer.live.load(Ordering::SeqCst), 2);
        let snapshot = dns.metrics.snapshot();
        assert_eq!(snapshot.dns_successes, 3);
        assert_eq!(snapshot.dns_failures, 0);
        assert_eq!(snapshot.dns_timeouts, 0);
        dns.clear();
        assert_eq!(dialer.live.load(Ordering::SeqCst), 0);
        assert_eq!(dns.admitted.available_permits(), 80);
        assert_eq!(dns.operations.available_permits(), 16);
        cancel.cancel();
    }

    #[tokio::test]
    async fn a_new_dns_server_does_not_evict_other_idle_streams() {
        let dialer = Arc::new(MemoryDialer::default());
        let cancel = CancellationToken::new();
        let dns = pool(dialer.clone(), cancel.clone());
        let first = "192.0.2.53:53".parse().unwrap();
        let second = "192.0.2.54:53".parse().unwrap();

        dns.query(first, &query(), Instant::now() + DNS_TIMEOUT)
            .await
            .unwrap();
        dns.query(second, &query(), Instant::now() + DNS_TIMEOUT)
            .await
            .unwrap();
        dns.query(first, &query(), Instant::now() + DNS_TIMEOUT)
            .await
            .unwrap();

        assert_eq!(dialer.targets.lock().unwrap().len(), 2);
        assert_eq!(dialer.live.load(Ordering::SeqCst), 2);
        dns.clear();
        assert_eq!(dialer.live.load(Ordering::SeqCst), 0);
        cancel.cancel();
    }

    #[tokio::test(start_paused = true)]
    async fn concurrent_misses_only_retire_the_oldest_idle_streams_when_full() {
        let dialer = Arc::new(MemoryDialer::default());
        let dns = pool(dialer.clone(), CancellationToken::new());
        let request = query();
        let deadline = Instant::now() + DNS_TIMEOUT;
        let ask = |id: u8| dns.query(([192, 0, 2, id], 53).into(), &request, deadline);
        for id in 1..=16 {
            ask(id).await.unwrap();
        }
        ask(1).await.unwrap();
        let (a, b) = tokio::join!(ask(17), ask(18));
        a.unwrap();
        b.unwrap();
        assert_eq!(dialer.live.load(Ordering::SeqCst), DNS_OPERATIONS);
        for id in [1, 4, 17, 18] {
            ask(id).await.unwrap();
        }
        assert_eq!(dialer.targets.lock().unwrap().len(), 18);
        ask(2).await.unwrap();
        ask(3).await.unwrap();
        assert_eq!(dialer.targets.lock().unwrap().len(), 20);
        dns.clear();
        assert_eq!(dialer.live.load(Ordering::SeqCst), 0);
    }

    #[tokio::test(start_paused = true)]
    async fn split_dns_candidate_deadline_counts_one_timeout_and_releases_stream() {
        let dialer = Arc::new(MemoryDialer {
            silent: true,
            ..Default::default()
        });
        let cancel = CancellationToken::new();
        let dns = pool(dialer.clone(), cancel.clone());
        let resolver = crate::split_dns::SplitDnsResolver::for_l4(
            dns.clone(),
            &["192.0.2.53".parse().unwrap()],
            Arc::new(crate::geo_direct::GeoDirectPolicy::disabled()),
            Arc::new(crate::socket::NoopSocketProtector),
            crate::NetworkQualityTelemetry::default(),
        );
        let start = Instant::now();
        let response = resolver.handle_l4(&query(), true).await;
        assert_eq!(response[3] & 15, 2);
        assert_eq!(start.elapsed(), Duration::from_secs(4));
        let snapshot = dns.metrics.snapshot();
        assert_eq!(snapshot.dns_successes, 0);
        assert_eq!(snapshot.dns_failures, 1);
        assert_eq!(snapshot.dns_timeouts, 1);
        assert_eq!(dialer.live.load(Ordering::SeqCst), 0);
        assert!(dns.idle.lock().unwrap().is_empty());
        assert_eq!(dns.admitted.available_permits(), 80);
        assert_eq!(dns.operations.available_permits(), 16);
        cancel.cancel();
    }

    #[tokio::test(start_paused = true)]
    async fn an_expired_queued_query_never_starts_a_dial() {
        let dialer = Arc::new(MemoryDialer::default());
        let dns = pool(dialer.clone(), CancellationToken::new());
        let held = dns.operations.acquire_many(16).await.unwrap();
        let request = query();
        let server = "192.0.2.53:53".parse().unwrap();
        let deadline = Instant::now() + DNS_TIMEOUT;
        let mut operation = Box::pin(dns.query(server, &request, deadline));
        tokio::select! {
            biased;
            _ = &mut operation => panic!("query completed while all slots were held"),
            _ = std::future::ready(()) => {}
        }
        assert_eq!(dns.admitted.available_permits(), 79);
        // Resume the query only once both the timer and a slot are ready.
        tokio::time::sleep(DNS_TIMEOUT + Duration::from_millis(1)).await;
        drop(held);
        assert_eq!(operation.await, Err(DialError::Timeout));
        assert!(dialer.targets.lock().unwrap().is_empty());
        assert_eq!(dns.admitted.available_permits(), 80);
        assert_eq!(dns.operations.available_permits(), 16);
        let snapshot = dns.metrics.snapshot();
        assert_eq!(snapshot.dns_failures, 1);
        assert_eq!(snapshot.dns_timeouts, 1);
    }

    #[tokio::test(start_paused = true)]
    async fn dropping_queries_counts_only_expired_work_and_releases_permits() {
        for expired in [false, true] {
            let dialer = Arc::new(MemoryDialer {
                silent: true,
                ..Default::default()
            });
            let cancel = CancellationToken::new();
            let dns = pool(dialer.clone(), cancel.clone());
            let query = query();
            let mut operation = Box::pin(dns.query(
                "192.0.2.53:53".parse().unwrap(),
                &query,
                Instant::now() + Duration::from_secs(1),
            ));
            tokio::select! {
                result = &mut operation => panic!("silent query completed: {result:?}"),
                _ = dialer.queried.notified() => {},
            }
            if expired {
                tokio::time::advance(Duration::from_secs(1)).await;
            }
            // Drop without polling the inner timeout, as an enclosing race can.
            drop(operation);
            let snapshot = dns.metrics.snapshot();
            assert_eq!(snapshot.dns_failures, u64::from(expired));
            assert_eq!(snapshot.dns_timeouts, u64::from(expired));
            assert_eq!(dialer.live.load(Ordering::SeqCst), 0);
            assert!(dns.idle.lock().unwrap().is_empty());
            assert_eq!(dns.admitted.available_permits(), 80);
            assert_eq!(dns.operations.available_permits(), 16);
            assert!(
                dns.resolvers
                    .lock()
                    .unwrap()
                    .values()
                    .all(|entry| entry.strong_count() == 0)
            );
            cancel.cancel();
        }
    }
    #[tokio::test]
    async fn domain_resolver_targets_reuse_only_their_own_streams() {
        let dialer = Arc::new(MemoryDialer::default());
        let cancel = CancellationToken::new();
        let dns = pool(dialer.clone(), cancel.clone());
        let first = TcpTarget::new("resolver-one.test", 53).unwrap();
        let second = TcpTarget::new("resolver-two.test", 53).unwrap();
        let address: SocketAddr = "192.0.2.53:53".parse().unwrap();
        for target in [&first, &first, &second, &second] {
            let response = dns
                .query_target(target.clone(), &query(), Instant::now() + DNS_TIMEOUT)
                .await
                .unwrap();
            assert_eq!(&response[2..4], &[0x81, 0x80]);
        }
        for _ in 0..2 {
            dns.query(address, &query(), Instant::now() + DNS_TIMEOUT)
                .await
                .unwrap();
        }
        assert_eq!(
            *dialer.targets.lock().unwrap(),
            vec![first, second, TcpTarget::address(address)]
        );
        assert_eq!(dialer.live.load(Ordering::SeqCst), 3);
        dns.clear();
        assert_eq!(dialer.live.load(Ordering::SeqCst), 0);
        cancel.cancel();
    }
    #[tokio::test]
    async fn cancelled_domain_dns_releases_stream_and_all_permits() {
        let dialer = Arc::new(MemoryDialer {
            silent: true,
            ..Default::default()
        });
        let cancel = CancellationToken::new();
        let dns = pool(dialer.clone(), cancel.clone());
        let operation = {
            let dns = dns.clone();
            tokio::spawn(async move {
                dns.query_target(
                    TcpTarget::new("resolver.test", 53).unwrap(),
                    &query(),
                    Instant::now() + DNS_TIMEOUT,
                )
                .await
            })
        };
        tokio::time::timeout(Duration::from_secs(1), dialer.queried.notified())
            .await
            .unwrap();
        cancel.cancel();
        assert_eq!(operation.await.unwrap(), Err(DialError::Cancelled));
        assert_eq!(dns.metrics.snapshot().dns_failures, 1);
        assert_eq!(dns.metrics.snapshot().dns_timeouts, 0);
        assert_eq!(dialer.live.load(Ordering::SeqCst), 0);
        assert!(dns.idle.lock().unwrap().is_empty());
        assert_eq!(dns.admitted.available_permits(), 80);
        assert_eq!(dns.operations.available_permits(), 16);
        assert!(
            dns.resolvers
                .lock()
                .unwrap()
                .values()
                .all(|entry| entry.strong_count() == 0)
        );
    }
}
