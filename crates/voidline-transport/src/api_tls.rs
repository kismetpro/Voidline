//! Fixed-host WebPKI verification for HTTP APIs using BoringSSL.
use crate::internal_network::InternalHttpError;
use boring::ssl::{
    SslAlert, SslContextBuilder, SslMethod, SslOptions, SslVerifyError, SslVerifyMode, SslVersion,
};
use rustls::client::danger::ServerCertVerifier;
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::{RootCertStore, client::WebPkiServerVerifier};
use std::sync::Arc;

pub(crate) fn builder(
    host: &'static str,
    roots: RootCertStore,
) -> Result<SslContextBuilder, InternalHttpError> {
    let verifier = WebPkiServerVerifier::builder_with_provider(
        Arc::new(roots),
        Arc::new(crate::rustls_provider::ring_provider()),
    )
    .build()
    .map_err(|_| InternalHttpError::Tls)?;
    let mut builder =
        SslContextBuilder::new(SslMethod::tls_client()).map_err(|_| InternalHttpError::Tls)?;
    builder.set_options(SslOptions::NO_COMPRESSION | SslOptions::NO_RENEGOTIATION);
    builder
        .set_min_proto_version(Some(SslVersion::TLS1_2))
        .map_err(|_| InternalHttpError::Tls)?;
    builder.set_custom_verify_callback(SslVerifyMode::PEER, move |ssl| {
        let verify = || -> Option<()> {
            let chain = ssl.peer_cert_chain()?;
            let certificates = chain
                .iter()
                .map(|cert| cert.to_der().map(CertificateDer::from))
                .collect::<Result<Vec<_>, _>>()
                .ok()?;
            let (leaf, intermediates) = certificates.split_first()?;
            let name = ServerName::try_from(host).ok()?;
            verifier
                .verify_server_cert(
                    leaf,
                    intermediates,
                    &name,
                    ssl.ocsp_status().unwrap_or_default(),
                    UnixTime::now(),
                )
                .ok()?;
            Some(())
        };
        verify().ok_or(SslVerifyError::Invalid(SslAlert::BAD_CERTIFICATE))
    });
    Ok(builder)
}
