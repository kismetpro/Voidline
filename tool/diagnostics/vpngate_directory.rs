//! One-off public directory check. No profile, VPN session, or node download.
use async_trait::async_trait;
use std::sync::Arc;
use std::time::Instant;
use tokio_util::sync::CancellationToken;
use voidline_core::vpngate::{
    CatalogueHttp, CatalogueStore, DirectCatalogueHttp, DirectoryDownloader, DirectoryError,
    ListQuery, PoolIndex, RAW_URL, WarpCatalogueSource, approved_url,
};

struct NoWarp;

#[async_trait]
impl WarpCatalogueSource for NoWarp {
    async fn open(
        &self,
        _: &CancellationToken,
    ) -> Result<Arc<dyn CatalogueHttp>, DirectoryError> {
        println!("WARP fallback deliberately disabled");
        Err(DirectoryError::Unavailable)
    }
}

struct DirectoryOnly {
    direct: DirectCatalogueHttp,
    cdn_only: bool,
}

#[async_trait]
impl CatalogueHttp for DirectoryOnly {
    async fn get(
        &self,
        url: &str,
        cancel: &CancellationToken,
    ) -> Result<Vec<u8>, DirectoryError> {
        if !approved_url(url) || url.contains("/configs/") {
            return Err(DirectoryError::Request);
        }
        if self.cdn_only && url == RAW_URL {
            println!("Simulated Raw index timeout to exercise CDN fallback");
            return Err(DirectoryError::Timeout);
        }
        let start = Instant::now();
        let result = self.direct.get(url, cancel).await;
        println!("{url} elapsed={:?} bytes={:?}", start.elapsed(), result.as_ref().map(Vec::len));
        if url.ends_with("/latest.json")
            && let Ok(bytes) = &result
        {
            println!("index commit={:?}", PoolIndex::parse(bytes).map(|index| index.data_commit));
        }
        result
    }
}

async fn diagnose(cdn_only: bool) -> Result<(), Box<dyn std::error::Error>> {
    let dir = tempfile::tempdir()?;
    let store = CatalogueStore::new(dir.path());
    let downloader = DirectoryDownloader::new(store.clone());
    let http = DirectoryOnly { direct: DirectCatalogueHttp::new()?, cdn_only };
    let result = downloader
        .refresh(Arc::new(http), &NoWarp, &CancellationToken::new())
        .await;
    let progress = downloader.progress();
    println!("stage={:?} failed_attempts={:?}", progress.stage, progress.failures);
    result?;
    let list = store.list(&ListQuery { limit: 50, ..Default::default() })?;
    println!(
        "source_time={:?} source_count={} manual_total={} first_page={} country_groups={} recent_verified_ips={} eligible_countries={}",
        list.source_fetched_at,
        list.source_server_count,
        list.total,
        list.servers.len(),
        list.countries.len(),
        list.countries.iter().map(|c| c.verified_count).sum::<usize>(),
        list.countries.iter().filter(|c| c.verified_count > 0).count(),
    );
    if list.total == 0 {
        return Err("empty server list".into());
    }
    Ok(())
}

#[tokio::main]
async fn main() -> std::process::ExitCode {
    let mut success = true;
    for cdn_only in [false, true] {
        println!("Directory check cdn_only={cdn_only}");
        if let Err(error) = diagnose(cdn_only).await {
            println!("Directory check failed: {error}");
            success = false;
        }
    }
    if success {
        std::process::ExitCode::SUCCESS
    } else {
        std::process::ExitCode::FAILURE
    }
}
