//! The official CSV host negotiates TLS 1.2 suites outside the mirror
//! client's Rustls provider. Use BoringSSL only for this exact API, with the
//! same WebPKI trust roots. The caller always supplies the permitted route.
use crate::internal_network::InternalHttpError;
use boring::ssl::Ssl;
use bytes::Bytes;
use http_body_util::{BodyExt, Empty};
use hyper_util::rt::TokioIo;
use rustls::RootCertStore;
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::time::{Instant, timeout, timeout_at};
use tokio_util::sync::CancellationToken;
use voidline_core::http_body::{AcceptEncoding, BoundedBody};
use voidline_core::vpngate::{
    CONNECT_TIMEOUT, CatalogueHttp, DirectCatalogueHttp, DirectoryError, MAX_DIRECTORY_BYTES,
    OFFICIAL_URL, RESPONSE_TIMEOUT,
};

pub struct DirectGateHttp(DirectCatalogueHttp);

impl DirectGateHttp {
    pub fn new() -> Result<Self, DirectoryError> {
        DirectCatalogueHttp::new().map(Self)
    }
}

#[async_trait::async_trait]
impl CatalogueHttp for DirectGateHttp {
    async fn get(
        &self,
        url: &str,
        cancel: &CancellationToken,
    ) -> Result<Vec<u8>, DirectoryError> {
        if url != OFFICIAL_URL {
            return self.0.get(url, cancel).await;
        }
        official(cancel, |host, _| async move {
            tokio::net::TcpStream::connect((host, 443))
                .await
                .map_err(|_| InternalHttpError::Connect)
        })
        .await
    }
}

pub(crate) async fn official<S, F>(
    cancel: &CancellationToken,
    dial: impl FnOnce(&'static str, Instant) -> F,
) -> Result<Vec<u8>, DirectoryError>
where
    S: AsyncRead + AsyncWrite + Unpin + Send + 'static,
    F: Future<Output = Result<S, InternalHttpError>>,
{
    let request = async {
        let host = "www.vpngate.net";
        let uri: http::Uri = OFFICIAL_URL
            .parse()
            .map_err(|_| InternalHttpError::Protocol)?;
        if uri.host() != Some(host) || uri.scheme_str() != Some("https") {
            return Err(InternalHttpError::Protocol);
        }
        let deadline = Instant::now() + CONNECT_TIMEOUT;
        let establish = async {
            let socket = dial(host, deadline).await?;
            let roots = RootCertStore::from_iter(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
            let mut builder = crate::api_tls::builder(host, roots)?;
            builder
                .set_alpn_protos(b"\x08http/1.1")
                .map_err(|_| InternalHttpError::Tls)?;
            let mut ssl = Ssl::new(&builder.build()).map_err(|_| InternalHttpError::Tls)?;
            ssl.set_hostname(host).map_err(|_| InternalHttpError::Tls)?;
            tokio_boring::SslStreamBuilder::new(ssl, socket)
                .connect()
                .await
                .map_err(|_| InternalHttpError::Tls)
        };
        let stream = timeout_at(deadline, establish)
            .await
            .map_err(|_| InternalHttpError::Timeout)??;
        let (mut sender, connection) = hyper::client::conn::http1::handshake(TokioIo::new(stream))
            .await
            .map_err(|_| InternalHttpError::Protocol)?;
        let _driver = tokio_util::task::AbortOnDropHandle::new(tokio::spawn(connection));
        let encoding = AcceptEncoding::BrotliThenGzip;
        let request = http::Request::get(uri.path())
            .header(http::header::HOST, host)
            .header(http::header::ACCEPT_ENCODING, encoding.as_str())
            .header(http::header::CONNECTION, "close")
            .body(Empty::<Bytes>::new())
            .map_err(|_| InternalHttpError::Protocol)?;
        let mut response = sender
            .send_request(request)
            .await
            .map_err(|_| InternalHttpError::Protocol)?;
        if response.status() != http::StatusCode::OK {
            return Err(InternalHttpError::HttpStatus(response.status().as_u16()));
        }
        if response
            .headers()
            .get(http::header::CONTENT_LENGTH)
            .and_then(|v| v.to_str().ok()?.parse::<u64>().ok())
            .is_some_and(|len| len > MAX_DIRECTORY_BYTES as u64)
        {
            return Err(InternalHttpError::SizeLimit);
        }
        let mut body = BoundedBody::new(response.headers(), encoding, MAX_DIRECTORY_BYTES)?;
        while let Some(frame) = response.body_mut().frame().await {
            if let Some(bytes) = frame.map_err(|_| InternalHttpError::Protocol)?.data_ref() {
                body.push(bytes).await?;
            }
        }
        Ok(std::mem::take(&mut *body.finish()?))
    };
    tokio::select! {
        biased;
        _ = cancel.cancelled() => Err(DirectoryError::Cancelled),
        result = timeout(RESPONSE_TIMEOUT, request) =>
            result.map_err(|_| DirectoryError::Timeout)?.map_err(DirectoryError::from),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn cancellation_and_unapproved_urls_never_dial() {
        let client = DirectGateHttp::new().unwrap();
        let cancel = CancellationToken::new();
        cancel.cancel();
        assert_eq!(
            client.get(OFFICIAL_URL, &cancel).await,
            Err(DirectoryError::Cancelled)
        );
        assert_eq!(
            client.get(&format!("{OFFICIAL_URL}?next=1"), &cancel).await,
            Err(DirectoryError::Request)
        );
    }
}
