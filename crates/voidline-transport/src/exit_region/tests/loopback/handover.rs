//! A handover at CONNECT acceptance must retire the socket before returning.
use super::*;
use crate::socket::{DirectEgressLease, DirectProtocol, SocketHandle};
use crate::telemetry::{ConnectionAttemptTelemetry, ConnectionEventType};
use tokio_util::task::AbortOnDropHandle;
use voidline_core::{MasqueKeyPair, Transport};

#[derive(Default)]
struct Handover {
    telemetry: ConnectionTelemetry,
    leases: Arc<()>,
}

#[async_trait::async_trait]
impl SocketProtector for Handover {
    fn protect(&self, _: SocketHandle) -> Result<(), String> {
        panic!("expected an exact target lease");
    }

    async fn protect_for_target(
        &self,
        _: SocketHandle,
        target: SocketAddr,
        _: DirectProtocol,
    ) -> Result<DirectEgressLease, String> {
        assert!(target.ip().is_loopback());
        Ok(DirectEgressLease::hold(self.leases.clone()))
    }

    fn network_generation(&self) -> Option<u64> {
        // Drive the change from the real client's progress, independently
        // of how often it checks the generation during socket preparation.
        let accepted = self
            .telemetry
            .snapshot()
            .events
            .iter()
            .any(|event| event.event_type == ConnectionEventType::MasqueAccepted);
        Some(if accepted { 8 } else { 7 })
    }
}

async fn h2_peer(listener: TcpListener, identity: MasqueTlsIdentity) {
    use boring::ssl::{Ssl, SslAcceptor, SslMethod};

    let (tcp, _) = listener.accept().await.unwrap();
    let mut acceptor = SslAcceptor::mozilla_intermediate_v5(SslMethod::tls()).unwrap();
    crate::h2::configure_client_identity_and_pin(&mut acceptor, &identity).unwrap();
    acceptor.set_alpn_select_callback(|_, _| Ok(b"h2"));
    let ssl = Ssl::new(&acceptor.build().context().to_owned()).unwrap();
    let tls = tokio_boring::SslStreamBuilder::new(ssl, tcp)
        .accept()
        .await
        .unwrap();
    let mut connection = h2::server::handshake(tls).await.unwrap();
    let (_request, mut reply) = connection.accept().await.unwrap().unwrap();
    let _send = reply.send_response(http::Response::new(()), false).unwrap();
    let _ = connection.accept().await;
}

#[tokio::test]
async fn handover_after_pinned_connect_releases_both_carriers_before_return() {
    let local = MasqueKeyPair::generate();
    let remote = MasqueKeyPair::generate();
    let identity = fixture_identity(&local, &remote);
    for transport in [Transport::Http2, Transport::Http3] {
        let protector = Arc::<Handover>::default();
        let attempt = ConnectionAttemptTelemetry::candidate(
            protector.telemetry.clone(),
            transport,
            AddressFamily::Ipv4,
        );
        let peer = fixture_identity(&remote, &local);
        if transport == Transport::Http2 {
            let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).await.unwrap();
            let endpoint = listener.local_addr().unwrap();
            let _peer = AbortOnDropHandle::new(tokio::spawn(h2_peer(listener, peer)));
            let result = crate::h2::connect_h2_with_protector(
                endpoint,
                "test.example",
                &identity,
                protector.as_ref(),
                Some(&attempt),
            )
            .await;
            assert!(matches!(
                result,
                Err(TransportError::UnderlyingNetworkChanged)
            ));
        } else {
            let socket = UdpSocket::bind((Ipv4Addr::LOCALHOST, 0)).await.unwrap();
            let endpoint = socket.local_addr().unwrap();
            let _peer = AbortOnDropHandle::new(tokio::spawn(single_peer(
                socket,
                peer,
                Service::TorBootstrap(Arc::default()),
            )));
            let result = crate::h3::connect_h3_with_protector(
                endpoint,
                "test.example",
                &identity,
                crate::h3::H3ConnectSettings {
                    inner_mtu: 1280,
                    congestion_control: Default::default(),
                },
                protector.clone(),
                Some(&attempt),
            )
            .await;
            assert!(matches!(
                result,
                Err(TransportError::UnderlyingNetworkChanged)
            ));
        }
        assert_eq!(protector.network_generation(), Some(8));
        assert_eq!(Arc::strong_count(&protector.leases), 1);
    }
}
