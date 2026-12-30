//! Direct bounded HTTPS downloader for disconnected endpoint subscription refreshes.

use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr};
use std::time::Duration;

use futures::StreamExt;
use reqwest::{
    StatusCode, Url,
    header::{ACCEPT, LOCATION, USER_AGENT},
    redirect::Policy,
};
use tokio::time::{Instant, sleep_until};
use tokio_util::sync::CancellationToken;

use super::{
    MAX_SUBSCRIPTION_BODY_BYTES, SubscriptionError, is_usable_public_endpoint_ip,
    resolve_subscription_redirect_url, validate_subscription_url,
};

const CONNECT_TIMEOUT: Duration = Duration::from_secs(5);
const USER_AGENT_VALUE: &str = concat!("Voidline/", env!("CARGO_PKG_VERSION"));

/// Non-sensitive errors for bounded subscription downloads.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SubscriptionFetchError {
    InvalidUrl,
    Cancelled,
    Timeout,
    TooLarge,
    HttpStatus(u16),
    Network,
}

impl SubscriptionFetchError {
    pub const fn to_subscription_error(self) -> SubscriptionError {
        match self {
            Self::InvalidUrl => SubscriptionError::InvalidUrl,
            Self::Cancelled => SubscriptionError::Cancelled,
            Self::Timeout => SubscriptionError::Timeout,
            Self::TooLarge => SubscriptionError::TooLarge,
            Self::HttpStatus(_) => SubscriptionError::HttpError,
            Self::Network => SubscriptionError::Network,
        }
    }
}

/// Bounded direct HTTPS GET with strict public-IP SSRF checks on every hop,
/// `no_proxy()`, manual redirect validation (at most `max_redirects`), and a
/// strict response byte/time ceiling. Never logs subscription URLs or contents.
pub async fn fetch_subscription_direct(
    url: &str,
    max_bytes: usize,
    max_redirects: usize,
    total_timeout: Duration,
    cancel: &CancellationToken,
) -> Result<Vec<u8>, SubscriptionFetchError> {
    if max_bytes == 0 || max_bytes > MAX_SUBSCRIPTION_BODY_BYTES {
        return Err(SubscriptionFetchError::TooLarge);
    }
    let mut current_url =
        validate_subscription_url(url).map_err(|_| SubscriptionFetchError::InvalidUrl)?;
    let deadline = Instant::now() + total_timeout;

    for hop in 0..=max_redirects {
        if cancel.is_cancelled() {
            return Err(SubscriptionFetchError::Cancelled);
        }
        if Instant::now() >= deadline {
            return Err(SubscriptionFetchError::Timeout);
        }

        let parsed = Url::parse(&current_url).map_err(|_| SubscriptionFetchError::InvalidUrl)?;
        let raw_host = parsed
            .host_str()
            .ok_or(SubscriptionFetchError::InvalidUrl)?;
        let port = parsed.port_or_known_default().unwrap_or(443);
        let (is_ip_literal, resolved) =
            resolve_public_target(raw_host, port, deadline, cancel).await?;

        let remaining = deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            return Err(SubscriptionFetchError::Timeout);
        }
        let mut builder = crate::http_body::http_client_builder()
            .map_err(|_| SubscriptionFetchError::Network)?
            .no_proxy()
            .redirect(Policy::none())
            .connect_timeout(CONNECT_TIMEOUT.min(remaining))
            .timeout(remaining);
        if !is_ip_literal {
            builder = builder.resolve_to_addrs(raw_host, &resolved);
        }
        let client = builder
            .build()
            .map_err(|_| SubscriptionFetchError::Network)?;

        let request = client
            .get(current_url.as_str())
            .header(USER_AGENT, USER_AGENT_VALUE)
            .header(ACCEPT, "text/plain, */*;q=0.5");
        let response = before_deadline(deadline, cancel, request.send())
            .await?
            .map_err(request_error)?;

        let status = response.status();
        if status.is_redirection()
            || matches!(
                status,
                StatusCode::MOVED_PERMANENTLY
                    | StatusCode::FOUND
                    | StatusCode::SEE_OTHER
                    | StatusCode::TEMPORARY_REDIRECT
                    | StatusCode::PERMANENT_REDIRECT
            )
        {
            if hop == max_redirects {
                return Err(SubscriptionFetchError::HttpStatus(status.as_u16()));
            }
            let location = response
                .headers()
                .get(LOCATION)
                .and_then(|value| value.to_str().ok())
                .ok_or(SubscriptionFetchError::Network)?;
            current_url = resolve_subscription_redirect_url(&current_url, location)
                .map_err(|_| SubscriptionFetchError::InvalidUrl)?;
            continue;
        }

        if !status.is_success() {
            return Err(SubscriptionFetchError::HttpStatus(status.as_u16()));
        }
        if response
            .content_length()
            .is_some_and(|length| length > max_bytes as u64)
        {
            return Err(SubscriptionFetchError::TooLarge);
        }

        let mut bytes = Vec::with_capacity(
            response
                .content_length()
                .and_then(|length| usize::try_from(length).ok())
                .unwrap_or(0)
                .min(max_bytes),
        );
        let mut stream = response.bytes_stream();
        loop {
            let Some(chunk) = before_deadline(deadline, cancel, stream.next()).await? else {
                return Ok(bytes);
            };
            let chunk = chunk.map_err(request_error)?;
            if bytes.len().saturating_add(chunk.len()) > max_bytes {
                return Err(SubscriptionFetchError::TooLarge);
            }
            bytes.extend_from_slice(&chunk);
        }
    }

    Err(SubscriptionFetchError::Network)
}

fn request_error(error: reqwest::Error) -> SubscriptionFetchError {
    if error.is_timeout() {
        SubscriptionFetchError::Timeout
    } else {
        SubscriptionFetchError::Network
    }
}

// DNS, response headers and every body chunk share one deadline across redirects.
async fn before_deadline<T>(
    deadline: Instant,
    cancel: &CancellationToken,
    operation: impl Future<Output = T>,
) -> Result<T, SubscriptionFetchError> {
    tokio::select! {
        biased;
        _ = cancel.cancelled() => Err(SubscriptionFetchError::Cancelled),
        _ = sleep_until(deadline) => Err(SubscriptionFetchError::Timeout),
        result = operation => Ok(result),
    }
}

async fn resolve_public_target(
    raw_host: &str,
    port: u16,
    deadline: Instant,
    cancel: &CancellationToken,
) -> Result<(bool, Vec<SocketAddr>), SubscriptionFetchError> {
    if let Some(bracketed) = raw_host
        .strip_prefix('[')
        .and_then(|rest| rest.strip_suffix(']'))
        && let Ok(v6) = bracketed.parse::<Ipv6Addr>()
    {
        return if is_usable_public_endpoint_ip(IpAddr::V6(v6)) {
            Ok((true, vec![SocketAddr::new(IpAddr::V6(v6), port)]))
        } else {
            Err(SubscriptionFetchError::InvalidUrl)
        };
    }
    if let Ok(v4) = raw_host.parse::<Ipv4Addr>() {
        return if is_usable_public_endpoint_ip(IpAddr::V4(v4)) {
            Ok((true, vec![SocketAddr::new(IpAddr::V4(v4), port)]))
        } else {
            Err(SubscriptionFetchError::InvalidUrl)
        };
    }

    let lookup_deadline = deadline.min(Instant::now() + CONNECT_TIMEOUT);
    let lookup = tokio::net::lookup_host((raw_host, port));
    let addrs = before_deadline(lookup_deadline, cancel, lookup)
        .await?
        .map_err(|_| SubscriptionFetchError::Network)?;
    let mut public_addrs = Vec::new();
    for addr in addrs {
        if is_usable_public_endpoint_ip(addr.ip()) && !public_addrs.contains(&addr) {
            public_addrs.push(addr);
        }
    }
    if public_addrs.is_empty() {
        return Err(SubscriptionFetchError::InvalidUrl);
    }
    Ok((false, public_addrs))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test(start_paused = true)]
    async fn dns_and_request_share_the_total_timeout() {
        let cancel = CancellationToken::new();
        let start = Instant::now();
        let deadline = start + Duration::from_secs(5);
        let dns = tokio::time::sleep(Duration::from_secs(3));
        before_deadline(deadline, &cancel, dns).await.unwrap();

        // Each stage fits alone, but only two seconds remain for headers.
        let headers = tokio::time::sleep(Duration::from_secs(3));
        assert_eq!(
            before_deadline(deadline, &cancel, headers).await,
            Err(SubscriptionFetchError::Timeout)
        );
        assert!(Instant::now() < start + Duration::from_secs(6));
    }

    #[tokio::test]
    async fn direct_fetch_rejects_local_private_and_non_https_urls() {
        let cancel = CancellationToken::new();
        for bad in [
            "http://example.com/sub.txt",
            "https://127.0.0.1/sub.txt",
            "https://[::1]/sub.txt",
            "https://192.168.1.1/sub.txt",
            "https://localhost/sub.txt",
            "https://user:pass@example.com/sub.txt",
        ] {
            let err = fetch_subscription_direct(
                bad,
                MAX_SUBSCRIPTION_BODY_BYTES,
                3,
                Duration::from_secs(5),
                &cancel,
            )
            .await
            .unwrap_err();
            assert_eq!(err, SubscriptionFetchError::InvalidUrl, "url={bad}");
        }
    }

    #[tokio::test]
    async fn direct_fetch_respects_cancellation_and_size_bounds() {
        let cancel = CancellationToken::new();
        cancel.cancel();
        let err = fetch_subscription_direct(
            "https://example.com/sub.txt",
            MAX_SUBSCRIPTION_BODY_BYTES,
            3,
            Duration::from_secs(5),
            &cancel,
        )
        .await
        .unwrap_err();
        assert_eq!(err, SubscriptionFetchError::Cancelled);

        let uncanceled = CancellationToken::new();
        let too_big = fetch_subscription_direct(
            "https://example.com/sub.txt",
            MAX_SUBSCRIPTION_BODY_BYTES + 1,
            3,
            Duration::from_secs(5),
            &uncanceled,
        )
        .await
        .unwrap_err();
        assert_eq!(too_big, SubscriptionFetchError::TooLarge);
    }
}
