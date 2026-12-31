//! Cloudflare Android API TLS profile, referenced from wgcf
//! ace873cbaa618365beebde5790a7fb3481e5a211/cloudflare/api.go (MIT).
//! Reuses BoringSSL already linked for MASQUE. WebPKI still verifies trust,
//! certificate validity, server usage and the fixed API hostname.
use crate::internal_network::InternalHttpError;
use boring::ssl::{Ssl, SslContext, SslSignatureAlgorithm as Sig, SslVersion};
use rustls::RootCertStore;
use tokio::io::{AsyncRead, AsyncWrite};

pub(crate) const HOST: &str = "api.cloudflareclient.com";

pub(crate) async fn connect<S>(stream: S) -> Result<tokio_boring::SslStream<S>, InternalHttpError>
where
    S: AsyncRead + AsyncWrite + Unpin,
{
    let roots = RootCertStore::from_iter(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
    let context = context(roots)?;
    connect_with_context(stream, &context).await
}

async fn connect_with_context<S>(
    stream: S,
    context: &SslContext,
) -> Result<tokio_boring::SslStream<S>, InternalHttpError>
where
    S: AsyncRead + AsyncWrite + Unpin,
{
    let mut ssl = Ssl::new(context).map_err(|_| InternalHttpError::Tls)?;
    ssl.set_hostname(HOST).map_err(|_| InternalHttpError::Tls)?;
    tokio_boring::SslStreamBuilder::new(ssl, stream)
        .connect()
        .await
        .map_err(|_| InternalHttpError::Tls)
}

fn context(roots: RootCertStore) -> Result<SslContext, InternalHttpError> {
    let mut builder = crate::api_tls::builder(HOST, roots)?;
    builder
        .set_max_proto_version(Some(SslVersion::TLS1_2))
        .map_err(|_| InternalHttpError::Tls)?;
    builder
        .set_cipher_list("ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384")
        .map_err(|_| InternalHttpError::Tls)?;
    builder
        .set_curves_list("X25519:P-256:P-384")
        .map_err(|_| InternalHttpError::Tls)?;
    builder
        .set_verify_algorithm_prefs(&[
            Sig::ECDSA_SECP256R1_SHA256,
            Sig::RSA_PSS_RSAE_SHA256,
            Sig::RSA_PKCS1_SHA256,
            Sig::ECDSA_SECP384R1_SHA384,
            Sig::RSA_PSS_RSAE_SHA384,
            Sig::RSA_PKCS1_SHA384,
            Sig::RSA_PSS_RSAE_SHA512,
            Sig::RSA_PKCS1_SHA512,
            Sig::RSA_PKCS1_SHA1,
        ])
        .map_err(|_| InternalHttpError::Tls)?;
    builder.set_grease_enabled(false);
    builder.set_permute_extensions(false);
    builder.enable_ocsp_stapling();
    builder
        .set_alpn_protos(b"\x08http/1.1")
        .map_err(|_| InternalHttpError::Tls)?;
    Ok(builder.build())
}

#[cfg(test)]
#[path = "registration_tls_tests.rs"]
mod tests;
