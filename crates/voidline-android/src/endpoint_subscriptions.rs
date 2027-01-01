//! Android endpoint subscription storage, bounded downloads, auto-refresh,
//! MASQUE latency probing, and tier-isolated activation.

use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use tokio::task::JoinSet;
use tokio_util::sync::CancellationToken;
use uuid::Uuid;
use voidline_core::endpoint_subscriptions::{
    ActiveProbeInfo, EndpointSubscription, EndpointSubscriptionCommand, EndpointSubscriptionStore,
    MAX_ENDPOINT_SUBSCRIPTIONS, MAX_SUBSCRIPTION_BODY_BYTES, MAX_SUBSCRIPTION_PROBE_TARGETS,
    ParsedSubscription, SubscriptionEndpoint, SubscriptionError, SubscriptionList,
    SubscriptionSelection, fetch_subscription_direct, parse_subscription_body,
    validate_subscription_name, validate_subscription_url,
};
use voidline_core::network_settings::{ApplyStatus, NetworkSettingsPatch, merge_patch};
use voidline_core::{
    AppConfig, ConnectionPhase, DataPlaneMode, EndpointPresetTier, EndpointSelection, Profile,
    Transport, WarpIdentity, storage::ConfigStore, storage::StoreError,
};
use voidline_transport::{
    InternalNetwork, MasqueTlsIdentity, NoopSocketProtector, SocketProtector,
    SubscriptionProbeOutcome, probe_subscription_endpoint,
};

const FETCH_TOTAL_TIMEOUT: Duration = Duration::from_secs(15);
const MAX_FETCH_REDIRECTS: usize = 3;
const PROBE_CONCURRENCY: usize = 4;
pub(crate) const MAX_REQUEST_BYTES: usize = 256 * 1024;

struct ActiveProbeSession {
    probe_id: Uuid,
    subscription_id: Uuid,
    cancel: CancellationToken,
}

#[derive(Clone, Serialize)]
struct ProbeEndpointResult {
    endpoint_id: String,
    status: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    rtt_ms: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    protocol: Option<&'static str>,
}

/// Downloads and probes must register under the same generation that the
/// service checked before reading the network route and runtime handles.
#[derive(Default)]
struct ActivityRegistry {
    next_ticket: u64,
    generation: u64,
    entries: HashMap<Uuid, (u64, CancellationToken)>,
    probe: Option<Arc<ActiveProbeSession>>,
}

static ACTIVITY: OnceLock<Mutex<ActivityRegistry>> = OnceLock::new();
// Only a dedicated worker thread waits here. Stop and network callbacks
// can always cancel the current batch without waiting for its sockets.
static PROBE_EXECUTION: Mutex<()> = Mutex::new(());
static AUTO_REFRESH_RUNNING: AtomicBool = AtomicBool::new(false);
/// Clear All Data advances this epoch while holding it; downloads commit only
/// under the same lock for their starting epoch and never recreate the file.
static STORE_EPOCH: Mutex<u64> = Mutex::new(0);

fn activity() -> &'static Mutex<ActivityRegistry> {
    ACTIVITY.get_or_init(|| Mutex::new(ActivityRegistry::default()))
}

pub(crate) fn download_generation() -> u64 {
    activity()
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
        .generation
}

fn register_refresh(id: Uuid, generation: u64) -> (u64, CancellationToken) {
    let token = CancellationToken::new();
    let Ok(mut registry) = activity().lock() else {
        // An unusable registry cannot be cancelled; refuse to start.
        token.cancel();
        return (0, token);
    };
    if registry.generation != generation {
        token.cancel();
        return (0, token);
    }
    registry.next_ticket = registry.next_ticket.wrapping_add(1);
    let ticket = registry.next_ticket;
    if let Some((_, previous)) = registry.entries.insert(id, (ticket, token.clone())) {
        previous.cancel();
    }
    (ticket, token)
}

fn finish_refresh(id: Uuid, ticket: u64) {
    if let Ok(mut registry) = activity().lock()
        && registry
            .entries
            .get(&id)
            .is_some_and(|(current, _)| *current == ticket)
    {
        registry.entries.remove(&id);
    }
}

fn cancel_refresh(id: Uuid) {
    if let Ok(mut registry) = activity().lock()
        && let Some((_, token)) = registry.entries.remove(&id)
    {
        token.cancel();
    }
}

fn store_epoch() -> u64 {
    *STORE_EPOCH
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
}

/// Runs a catalogue write only if no Clear All Data happened since `expected`.
fn commit_for_epoch<T>(
    expected: u64,
    operation: impl FnOnce() -> Result<T, String>,
) -> Result<T, String> {
    let guard = STORE_EPOCH
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    if *guard != expected {
        return Err(SubscriptionError::Cancelled.code().to_owned());
    }
    let result = operation();
    drop(guard);
    result
}

struct ProbeRegistration {
    session: Arc<ActiveProbeSession>,
    _in_flight: InFlightActivity,
}

impl ProbeRegistration {
    fn register(
        generation: u64,
        probe_id: Uuid,
        subscription_id: Uuid,
    ) -> Result<Self, SubscriptionError> {
        let mut registry = activity()
            .lock()
            .map_err(|_| SubscriptionError::ProtectedPathUnavailable)?;
        if registry.generation != generation {
            return Err(SubscriptionError::Cancelled);
        }
        let session = Arc::new(ActiveProbeSession {
            probe_id,
            subscription_id,
            cancel: CancellationToken::new(),
        });
        if let Some(previous) = registry.probe.replace(session.clone()) {
            previous.cancel.cancel();
        }
        // Count the batch before unlocking, even if its thread hasn't started.
        Ok(Self {
            session,
            _in_flight: InFlightActivity::begin(),
        })
    }
}

impl Drop for ProbeRegistration {
    fn drop(&mut self) {
        if let Ok(mut registry) = activity().lock()
            && registry
                .probe
                .as_ref()
                .is_some_and(|current| Arc::ptr_eq(current, &self.session))
        {
            registry.probe = None;
        }
    }
}

fn cancel_probe(matches: impl FnOnce(&ActiveProbeSession) -> bool) {
    if let Ok(registry) = activity().lock()
        && let Some(session) = registry.probe.as_ref()
        && matches(session)
    {
        session.cancel.cancel();
    }
}

fn unix_ms_now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as u64
}

/// Tests run in parallel against the process-wide download generation, store
/// epoch and in-flight count. Advancing them takes this lock shared, so the
/// advances never wait on each other. A test that needs all three to hold
/// still for its whole run takes it exclusively through
/// [`hold_download_globals`].
#[cfg(test)]
static DOWNLOAD_GLOBALS: std::sync::RwLock<()> = std::sync::RwLock::new(());

#[cfg(test)]
fn share_download_globals() -> std::sync::RwLockReadGuard<'static, ()> {
    DOWNLOAD_GLOBALS
        .read()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
}

#[cfg(test)]
fn hold_download_globals() -> std::sync::RwLockWriteGuard<'static, ()> {
    DOWNLOAD_GLOBALS
        .write()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
}

pub(crate) fn signal_cancel() {
    #[cfg(test)]
    let _shared = share_download_globals();
    cancel_activity();
}

fn cancel_activity() {
    if let Ok(mut registry) = activity().lock() {
        registry.generation = registry.generation.wrapping_add(1);
        for (_, token) in registry.entries.values() {
            token.cancel();
        }
        if let Some(probe) = registry.probe.as_ref() {
            probe.cancel.cancel();
        }
    }
}

pub(crate) fn cancel_all_and_clear(dir: &Path) -> Result<(), String> {
    signal_cancel();
    // Join cancelled probes and downloads before removing their catalogue.
    join_in_flight_activity();
    #[cfg(test)]
    let _shared = share_download_globals();
    let mut epoch = STORE_EPOCH
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    *epoch = epoch.wrapping_add(1);
    EndpointSubscriptionStore::in_directory(dir)
        .clear()
        .map_err(|err| err.to_string())
}

pub(crate) fn hydrate_profile_in_dir(
    dir: &Path,
    config: Option<&AppConfig>,
    profile: &mut Profile,
) -> Result<(), String> {
    let Some(sub_id) = profile.endpoint.subscription_id else {
        profile.subscription_endpoint = None;
        return Ok(());
    };
    let loaded_config;
    let config_ref = match config {
        Some(cfg) => cfg,
        None => {
            loaded_config = ConfigStore::new(dir.join("profiles-v2.json"))
                .load_or_default()
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
            &loaded_config
        }
    };
    let tier = config_ref.account_tier(profile.id);
    let catalog = EndpointSubscriptionStore::in_directory(dir)
        .load_or_default()
        .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
    let resolved = catalog
        .resolve_target(sub_id, tier)
        .map_err(|err| err.code().to_owned())?;
    profile.subscription_endpoint = Some(resolved.endpoint);
    profile.endpoint.selection = EndpointSelection::Custom;
    profile.endpoint.preset_region = None;
    Ok(())
}

pub(crate) fn current_subscription_endpoint(
    dir: &Path,
    config: &AppConfig,
) -> Option<SubscriptionEndpoint> {
    let active_id = config.active_profile_id?;
    let profile = config.runtime_profile(active_id)?;
    let sub_id = profile.endpoint.subscription_id?;
    let tier = config.account_tier(active_id);
    EndpointSubscriptionStore::in_directory(dir)
        .load_or_default()
        .ok()
        .and_then(|catalog| catalog.resolve_target(sub_id, tier).ok())
        .map(|resolved| resolved.endpoint)
}

pub(crate) fn validate_scenario_subscription_at(
    dir: &Path,
    profile: &Profile,
    tier: Option<EndpointPresetTier>,
) -> Result<Option<String>, String> {
    let Some(sub_id) = profile.endpoint.subscription_id else {
        return Ok(None);
    };
    let catalog = EndpointSubscriptionStore::in_directory(dir)
        .load_or_default()
        .map_err(|_| "SCENARIO_DEPENDENCY_UNAVAILABLE".to_owned())?;
    let resolved = catalog
        .resolve_target(sub_id, tier)
        .map_err(|_| "SCENARIO_DEPENDENCY_UNAVAILABLE".to_owned())?;
    let rev = catalog
        .subscriptions
        .iter()
        .find(|s| s.id == sub_id)
        .map(|s| s.revision)
        .unwrap_or_else(Uuid::nil);
    Ok(Some(format!("sub:{sub_id}:{rev}:{}", resolved.endpoint.id)))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Envelope {
    request: Value,
    #[serde(default)]
    probe_account_id: Option<Uuid>,
    #[serde(default)]
    phase: String,
    #[serde(default)]
    available: bool,
    #[serde(default)]
    session_id: String,
    #[serde(default)]
    allow_physical: bool,
}

pub(crate) struct AndroidFetchContext {
    pub warp: Option<InternalNetwork>,
    pub allow_physical: bool,
    pub download_phase: String,
    pub download_generation: u64,
    pub warp_identity: Option<WarpIdentity>,
    pub protector: Arc<dyn SocketProtector>,
    pub runtime_cancel: Option<CancellationToken>,
    pub on_probe_progress: Option<ProbeProgressCallback>,
}

pub(crate) type ProbeProgressCallback = Arc<dyn Fn(&str) + Send + Sync>;

impl Default for AndroidFetchContext {
    fn default() -> Self {
        Self {
            warp: None,
            allow_physical: false,
            download_phase: String::new(),
            download_generation: 0,
            warp_identity: None,
            protector: Arc::new(NoopSocketProtector),
            runtime_cancel: None,
            on_probe_progress: None,
        }
    }
}

#[derive(Serialize)]
struct AndroidSubscriptionList {
    #[serde(skip)]
    catalog_bytes: usize,
    #[serde(flatten)]
    list: SubscriptionList,
    #[serde(skip_serializing_if = "Option::is_none")]
    subscription: Option<EndpointSubscription>,
    #[serde(skip_serializing_if = "Option::is_none")]
    apply_status: Option<ApplyStatus>,
    #[serde(skip_serializing_if = "Option::is_none")]
    probe_id: Option<Uuid>,
    #[serde(skip_serializing_if = "Option::is_none")]
    target: Option<Value>,
    #[serde(skip_serializing_if = "Option::is_none")]
    network_settings: Option<Value>,
}

impl AndroidSubscriptionList {
    fn encode(&self) -> Result<String, String> {
        // Full lists have the same entry bytes as the catalog just hashed.
        // Leave room for the revision and runtime fields, and cap the hint at
        // LargeIpcPayload.MAX_PAYLOAD_BYTES. A hit needs no catalog buffer.
        // Writes with a second subscription or settings have a different size.
        const MAX_RESERVE: usize = 24 * 1024 * 1024;
        const METADATA_ALLOWANCE: usize = 4096;
        let invalid = || SubscriptionError::InvalidRequest.code().to_owned();
        if self.list.subscriptions.is_none()
            || self.subscription.is_some()
            || self.network_settings.is_some()
            || !(32 * 1024..=MAX_RESERVE - METADATA_ALLOWANCE).contains(&self.catalog_bytes)
        {
            return serde_json::to_string(self).map_err(|_| invalid());
        }
        let mut bytes = Vec::new();
        bytes
            .try_reserve_exact(self.catalog_bytes + METADATA_ALLOWANCE)
            .map_err(|_| SubscriptionError::Limit.code().to_owned())?;
        serde_json::to_writer(&mut bytes, self).map_err(|_| invalid())?;
        String::from_utf8(bytes).map_err(|_| invalid())
    }
}

fn build_list(
    dir: &Path,
    config: &AppConfig,
    known_revision: Option<String>,
) -> Result<AndroidSubscriptionList, String> {
    let selection = SubscriptionSelection::from_config(config);
    let catalog = EndpointSubscriptionStore::in_directory(dir)
        .load_or_default()
        .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
    let (refreshing_ids, active_probe) = activity()
        .lock()
        .map(|registry| {
            let probe = registry
                .probe
                .as_ref()
                .filter(|p| !p.cancel.is_cancelled())
                .map(|p| ActiveProbeInfo {
                    probe_id: p.probe_id,
                    subscription_id: p.subscription_id,
                });
            (registry.entries.keys().copied().collect(), probe)
        })
        .unwrap_or_default();
    let response = catalog
        .into_list(
            selection,
            refreshing_ids,
            active_probe,
            known_revision.as_deref(),
        )
        .map_err(|err| err.code().to_owned())?;
    Ok(AndroidSubscriptionList {
        catalog_bytes: response.catalog_bytes,
        list: response.list,
        subscription: None,
        apply_status: None,
        probe_id: None,
        target: None,
        network_settings: None,
    })
}

/// Includes retiring probes even after another batch owns the visible slot.
static IN_FLIGHT_ACTIVITY: (Mutex<usize>, std::sync::Condvar) =
    (Mutex::new(0), std::sync::Condvar::new());

struct InFlightActivity;

impl InFlightActivity {
    fn begin() -> Self {
        *IN_FLIGHT_ACTIVITY
            .0
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner) += 1;
        Self
    }
}

impl Drop for InFlightActivity {
    fn drop(&mut self) {
        let mut count = IN_FLIGHT_ACTIVITY
            .0
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        *count = count.saturating_sub(1);
        IN_FLIGHT_ACTIVITY.1.notify_all();
    }
}

/// Stop and Clear All Data wait for the socket owners, including batches
/// still waiting to run. Abandoned blocking DNS lookups cannot hold the join.
pub(crate) fn join_in_flight_activity() {
    let guard = IN_FLIGHT_ACTIVITY
        .0
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    drop(
        IN_FLIGHT_ACTIVITY
            .1
            .wait_while(guard, |count| *count > 0)
            .unwrap_or_else(std::sync::PoisonError::into_inner),
    );
}

#[cfg(test)]
fn in_flight_activity() -> usize {
    *IN_FLIGHT_ACTIVITY
        .0
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
}

/// The request phase and the phase observed directly from the service must
/// agree. The VPN Gate's catalogue permission alone also admits some errors.
fn subscription_download_route<'a>(
    envelope: &Envelope,
    context: &'a AndroidFetchContext,
) -> Result<Option<&'a InternalNetwork>, SubscriptionError> {
    if envelope.phase != context.download_phase {
        return Err(SubscriptionError::ProtectedPathUnavailable);
    }
    match envelope.phase.as_str() {
        "disconnected"
            if envelope.allow_physical && context.allow_physical && context.warp.is_none() =>
        {
            Ok(None)
        }
        "connected" | "degraded" => context
            .warp
            .as_ref()
            .filter(|warp| {
                matches!(
                    warp.health_snapshot(),
                    voidline_transport::RuntimeHealth::Connected { .. }
                )
            })
            .map(Some)
            .ok_or(SubscriptionError::ProtectedPathUnavailable),
        _ => Err(SubscriptionError::ProtectedPathUnavailable),
    }
}

fn check_probe_route(
    envelope: &Envelope,
    context: &AndroidFetchContext,
    active_id: Uuid,
) -> Result<(), SubscriptionError> {
    if envelope.probe_account_id != Some(active_id) {
        return Err(SubscriptionError::VerifyAccount);
    }
    if envelope.phase != context.download_phase {
        return Err(SubscriptionError::ProtectedPathUnavailable);
    }
    match envelope.phase.as_str() {
        "disconnected"
            if envelope.allow_physical
                && context.allow_physical
                && context.warp.is_none()
                && context.runtime_cancel.is_none() =>
        {
            Ok(())
        }
        "connected" | "degraded"
            if envelope.available
                && context
                    .runtime_cancel
                    .as_ref()
                    .is_some_and(|c| !c.is_cancelled()) =>
        {
            Ok(())
        }
        _ => Err(SubscriptionError::ProtectedPathUnavailable),
    }
}

fn fetch_and_parse_sync(
    url: &str,
    cancel: &CancellationToken,
    warp: Option<&InternalNetwork>,
) -> Result<ParsedSubscription, SubscriptionError> {
    let _in_flight = InFlightActivity::begin();
    if cancel.is_cancelled() {
        return Err(SubscriptionError::Cancelled);
    }
    let bytes = block_on_subscription(async {
        if let Some(warp) = warp {
            warp.get_https_bounded(
                url,
                MAX_SUBSCRIPTION_BODY_BYTES,
                MAX_FETCH_REDIRECTS,
                FETCH_TOTAL_TIMEOUT,
                cancel,
            )
            .await
            .map_err(|err| err.to_subscription_error())
        } else {
            fetch_subscription_direct(
                url,
                MAX_SUBSCRIPTION_BODY_BYTES,
                MAX_FETCH_REDIRECTS,
                FETCH_TOTAL_TIMEOUT,
                cancel,
            )
            .await
            .map_err(|err| err.to_subscription_error())
        }
    })??;
    let parsed = parse_subscription_body(&bytes)?;
    if parsed.endpoints.is_empty() {
        return Err(SubscriptionError::Empty);
    }
    Ok(parsed)
}

/// Runs a download or probe batch on its own current-thread runtime and shuts
/// it down without waiting for its blocking pool. A direct download resolves its
/// host with `tokio::net::lookup_host`, whose `getaddrinfo` keeps running on
/// the blocking pool after the lookup times out or is cancelled. Dropping the
/// runtime would wait for the OS resolver to give up while the download still
/// counts as in flight, holding Stop and Clear All Data in the join barrier.
fn block_on_subscription<F: std::future::Future>(
    download: F,
) -> Result<F::Output, SubscriptionError> {
    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .map_err(|_| SubscriptionError::Network)?;
    let output = runtime.block_on(download);
    runtime.shutdown_background();
    Ok(output)
}

fn find_subscription(
    store: &EndpointSubscriptionStore,
    id: Uuid,
) -> Result<EndpointSubscription, SubscriptionError> {
    store
        .load_or_default()?
        .subscriptions
        .into_iter()
        .find(|sub| sub.id == id)
        .ok_or(SubscriptionError::NotFound)
}

fn refresh_subscription(
    store: &EndpointSubscriptionStore,
    id: Uuid,
    only_due: bool,
    generation: u64,
    fetch: impl FnOnce(&str, &CancellationToken) -> Result<ParsedSubscription, SubscriptionError>,
) -> Result<Option<EndpointSubscription>, String> {
    let epoch = store_epoch();
    let current = find_subscription(store, id).map_err(|error| error.to_string())?;
    if only_due && !current.refresh_due_at(unix_ms_now()) {
        return Ok(None);
    }
    let (ticket, cancel) = register_refresh(id, generation);
    let fetched = if cancel.is_cancelled() {
        Err(SubscriptionError::Cancelled)
    } else {
        fetch(&current.url, &cancel)
    };
    let fetch_error = fetched.as_ref().err().copied();
    let result = if let Some(
        error @ (SubscriptionError::Cancelled | SubscriptionError::ProtectedPathUnavailable),
    ) = fetch_error
    {
        Err(error.to_string())
    } else {
        let now = unix_ms_now();
        commit_for_epoch(epoch, || {
            store
                .update::<_, SubscriptionError>(|catalog| {
                    let sub = catalog
                        .subscriptions
                        .iter_mut()
                        .find(|sub| sub.id == id)
                        .ok_or(SubscriptionError::NotFound)?;
                    if cancel.is_cancelled() {
                        return Err(SubscriptionError::Cancelled);
                    }
                    sub.apply_refresh_result(&current.url, only_due, now, fetched)?;
                    Ok(sub.clone())
                })
                .map(|(_, updated)| Some(updated))
                .map_err(|error| error.to_string())
        })
    };
    finish_refresh(id, ticket);
    let result = result?;
    if let Some(error) = fetch_error {
        return Err(error.to_string());
    }
    Ok(result)
}

fn refresh_due_subscriptions(
    store: &EndpointSubscriptionStore,
    generation: u64,
    mut fetch: impl FnMut(&str, &CancellationToken) -> Result<ParsedSubscription, SubscriptionError>,
) {
    let Ok(catalog) = store.load_or_default() else {
        return;
    };
    let now = unix_ms_now();
    for sub in catalog
        .subscriptions
        .iter()
        .filter(|sub| sub.refresh_due_at(now))
    {
        // Only carry the ID into the transaction. An earlier download may
        // have taken long enough for this subscription to be edited.
        let result = refresh_subscription(store, sub.id, true, generation, &mut fetch);
        if matches!(
            result.as_ref().err().map(String::as_str),
            Some("SUBSCRIPTION_CANCELLED" | "SUBSCRIPTION_PROTECTED_PATH_UNAVAILABLE")
        ) {
            break;
        }
    }
}

fn maybe_spawn_auto_refresh(dir: PathBuf, warp: Option<InternalNetwork>, generation: u64) {
    if AUTO_REFRESH_RUNNING.swap(true, Ordering::SeqCst) {
        return;
    }
    let spawned = std::thread::Builder::new()
        .name("voidline-sub-autorefresh".to_owned())
        .spawn(move || {
            struct ResetFlag;
            impl Drop for ResetFlag {
                fn drop(&mut self) {
                    AUTO_REFRESH_RUNNING.store(false, Ordering::SeqCst);
                }
            }
            let _reset = ResetFlag;
            let store = EndpointSubscriptionStore::in_directory(&dir);
            refresh_due_subscriptions(&store, generation, |url, cancel| {
                if warp.as_ref().is_some_and(|warp| {
                    !matches!(
                        warp.health_snapshot(),
                        voidline_transport::RuntimeHealth::Connected { .. }
                    )
                }) {
                    return Err(SubscriptionError::ProtectedPathUnavailable);
                }
                fetch_and_parse_sync(url, cancel, warp.as_ref())
            });
        });
    if spawned.is_err() {
        AUTO_REFRESH_RUNNING.store(false, Ordering::SeqCst);
    }
}

pub(crate) fn command(
    config_path: &str,
    envelope_json: &str,
    context: AndroidFetchContext,
) -> Result<String, String> {
    let path = Path::new(config_path);
    if path.as_os_str().len() > 4096
        || !path.is_absolute()
        || path.file_name().and_then(|name| name.to_str()) != Some("profiles-v2.json")
        || envelope_json.len() > MAX_REQUEST_BYTES
    {
        return Err(SubscriptionError::InvalidRequest.code().to_owned());
    }
    let dir = path
        .parent()
        .ok_or_else(|| SubscriptionError::InvalidRequest.code().to_owned())?;
    let envelope: Envelope = serde_json::from_str(envelope_json)
        .map_err(|_| SubscriptionError::InvalidRequest.code().to_owned())?;
    if envelope.phase.len() > 32 || envelope.session_id.len() > 64 {
        return Err(SubscriptionError::InvalidRequest.code().to_owned());
    }
    let command = EndpointSubscriptionCommand::parse(&envelope.request.to_string())
        .map_err(|err| err.code().to_owned())?;
    let config_store = ConfigStore::new(path);
    let sub_store = EndpointSubscriptionStore::in_directory(dir);
    let download_route = || {
        subscription_download_route(&envelope, &context).map_err(|error| error.code().to_owned())
    };

    let result = match command {
        EndpointSubscriptionCommand::ListPage { .. } => {
            return Err(SubscriptionError::InvalidRequest.code().to_owned());
        }
        EndpointSubscriptionCommand::List { known_revision } => {
            let _lock = config_store
                .lock_exclusive()
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
            let config = config_store
                .load_or_default()
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
            build_list(dir, &config, known_revision)?
        }
        EndpointSubscriptionCommand::RefreshDue => {
            let warp = download_route()?;
            maybe_spawn_auto_refresh(
                dir.to_path_buf(),
                warp.cloned(),
                context.download_generation,
            );
            return Ok("{}".to_owned());
        }
        EndpointSubscriptionCommand::Add {
            name,
            url,
            account_tier,
            auto_refresh,
        } => {
            let name = validate_subscription_name(&name).map_err(|e| e.code().to_owned())?;
            let url = validate_subscription_url(&url).map_err(|e| e.code().to_owned())?;
            let warp = download_route()?;
            let current = sub_store
                .load_or_default()
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
            if current.subscriptions.len() >= MAX_ENDPOINT_SUBSCRIPTIONS {
                return Err(SubscriptionError::Limit.code().to_owned());
            }
            // Registered so Clear All Data, stop and network changes cancel it.
            let epoch = store_epoch();
            let pending_id = Uuid::new_v4();
            let (ticket, cancel) = register_refresh(pending_id, context.download_generation);
            let fetched = fetch_and_parse_sync(&url, &cancel, warp);
            finish_refresh(pending_id, ticket);
            let parsed = fetched.map_err(|e| e.code().to_owned())?;
            let now_ms = unix_ms_now();
            let next_refresh_at_unix_ms = auto_refresh
                .interval_ms()
                .map(|interval| now_ms.saturating_add(interval));
            let selected_endpoint_id = parsed.endpoints.first().map(|ep| ep.id.clone());
            let sub = EndpointSubscription {
                id: pending_id,
                revision: Uuid::new_v4(),
                name,
                url,
                account_tier,
                auto_refresh,
                last_refreshed_at_unix_ms: Some(now_ms),
                next_refresh_at_unix_ms,
                last_refresh_error: None,
                skipped_line_count: parsed.skipped_line_count,
                endpoints: parsed.endpoints,
                selected_endpoint_id,
                retained_missing_endpoint: None,
            };
            let to_insert = sub.clone();
            commit_for_epoch(epoch, || {
                sub_store
                    .update::<(), SubscriptionError>(|catalog| {
                        if catalog.subscriptions.len() >= MAX_ENDPOINT_SUBSCRIPTIONS {
                            return Err(SubscriptionError::Limit);
                        }
                        catalog.subscriptions.push(to_insert);
                        Ok(())
                    })
                    .map(|_| ())
                    .map_err(|err| err.to_string())
            })?;
            let _lock = config_store
                .lock_exclusive()
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
            let config = config_store
                .load_or_default()
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
            let mut list = build_list(dir, &config, None)?;
            list.subscription = Some(sub);
            list
        }
        EndpointSubscriptionCommand::Update {
            id,
            name,
            url,
            account_tier,
            auto_refresh,
            expected_revision,
        } => {
            let name = validate_subscription_name(&name).map_err(|e| e.code().to_owned())?;
            let url = validate_subscription_url(&url).map_err(|e| e.code().to_owned())?;
            let existing = sub_store
                .load_or_default()
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?
                .subscriptions
                .into_iter()
                .find(|s| s.id == id)
                .ok_or_else(|| SubscriptionError::NotFound.code().to_owned())?;
            if existing.revision != expected_revision {
                return Err(SubscriptionError::StaleRevision.code().to_owned());
            }
            let epoch = store_epoch();
            let parsed = if existing.url != url {
                let warp = download_route()?;
                let (ticket, cancel) = register_refresh(id, context.download_generation);
                let res = fetch_and_parse_sync(&url, &cancel, warp);
                // Retire only this registration, never a newer refresh's token.
                finish_refresh(id, ticket);
                Some(res.map_err(|e| e.code().to_owned())?)
            } else {
                None
            };
            let now_ms = unix_ms_now();
            let (config, updated, cleared_active) = commit_for_epoch(epoch, || {
                sub_store
                    .update_with_bindings::<EndpointSubscription, SubscriptionError>(
                        &config_store,
                        id,
                        Some(account_tier),
                        |catalog| {
                            let sub = catalog
                                .subscriptions
                                .iter_mut()
                                .find(|s| s.id == id)
                                .ok_or(SubscriptionError::NotFound)?;
                            if sub.revision != expected_revision {
                                return Err(SubscriptionError::StaleRevision);
                            }
                            sub.name = name;
                            sub.url = url;
                            sub.account_tier = account_tier;
                            sub.apply_refresh_settings(auto_refresh, parsed, now_ms);
                            Ok(sub.clone())
                        },
                    )
                    .map_err(|err| err.to_string())
            })?;
            let mutation = record_subscription_unbind(&config, &envelope, id, cleared_active)?;
            let mut list = build_list(dir, &config, None)?;
            list.subscription = Some(updated);
            attach_mutation(&mut list, mutation);
            list
        }
        EndpointSubscriptionCommand::Delete {
            id,
            expected_revision,
        } => {
            cancel_refresh(id);
            let epoch = store_epoch();
            let (config, (), cleared_active) = commit_for_epoch(epoch, || {
                sub_store
                    .update_with_bindings::<(), SubscriptionError>(
                        &config_store,
                        id,
                        None,
                        |catalog| {
                            let idx = catalog
                                .subscriptions
                                .iter()
                                .position(|s| s.id == id)
                                .ok_or(SubscriptionError::NotFound)?;
                            if catalog.subscriptions[idx].revision != expected_revision {
                                return Err(SubscriptionError::StaleRevision);
                            }
                            catalog.subscriptions.remove(idx);
                            Ok(())
                        },
                    )
                    .map_err(|err| err.to_string())
            })?;
            // A probe admitted while we waited for the config lock is now
            // visible. A failed deletion should leave its probe running.
            cancel_probe(|session| session.subscription_id == id);
            let mutation = record_subscription_unbind(&config, &envelope, id, cleared_active)?;
            let mut list = build_list(dir, &config, None)?;
            attach_mutation(&mut list, mutation);
            list
        }
        EndpointSubscriptionCommand::Refresh { id } => {
            let warp = download_route()?;
            let updated = refresh_subscription(
                &sub_store,
                id,
                false,
                context.download_generation,
                |url, cancel| fetch_and_parse_sync(url, cancel, warp),
            )?
            .ok_or_else(|| SubscriptionError::NotFound.to_string())?;
            let _lock = config_store
                .lock_exclusive()
                .map_err(|_| SubscriptionError::StorageUnavailable.to_string())?;
            let config = config_store
                .load_or_default()
                .map_err(|_| SubscriptionError::StorageUnavailable.to_string())?;
            let mut list = build_list(dir, &config, None)?;
            list.subscription = Some(updated);
            list
        }
        EndpointSubscriptionCommand::CancelRefresh { id } => {
            cancel_refresh(id);
            let _lock = config_store
                .lock_exclusive()
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
            let config = config_store
                .load_or_default()
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
            build_list(dir, &config, None)?
        }
        EndpointSubscriptionCommand::SelectEndpoint {
            subscription_id,
            endpoint_id,
            operation_id,
            zero_trust_risk_acknowledged,
        } => {
            if operation_id.is_nil() {
                return Err(SubscriptionError::InvalidRequest.code().to_owned());
            }
            let (tier, previous_sub_id, active_id) = {
                let _lock = config_store
                    .lock_exclusive()
                    .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
                let config = config_store
                    .load_or_default()
                    .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
                let active_id = config
                    .active_profile_id
                    .ok_or_else(|| SubscriptionError::VerifyAccount.code().to_owned())?;
                let tier = config
                    .account_tier(active_id)
                    .ok_or_else(|| SubscriptionError::VerifyAccount.code().to_owned())?;
                let prev = config
                    .runtime_profile(active_id)
                    .and_then(|p| p.endpoint.subscription_id);
                (tier, prev, active_id)
            };
            let catalog = sub_store
                .load_or_default()
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
            let sub = catalog
                .subscriptions
                .iter()
                .find(|s| s.id == subscription_id)
                .ok_or_else(|| SubscriptionError::NotFound.code().to_owned())?;
            if sub.account_tier != tier {
                return Err(SubscriptionError::TierMismatch.code().to_owned());
            }
            if !sub
                .endpoints
                .iter()
                .chain(sub.retained_missing_endpoint.iter())
                .any(|ep| ep.id == endpoint_id)
            {
                return Err(SubscriptionError::EndpointNotFound.code().to_owned());
            }
            if tier == EndpointPresetTier::ZeroTrust
                && previous_sub_id != Some(subscription_id)
                && !zero_trust_risk_acknowledged
            {
                return Err(SubscriptionError::ZeroTrustRiskRequired.code().to_owned());
            }

            let endpoint_id_copy = endpoint_id.clone();
            let mut rollback = None;
            let (_, selected_ep) = sub_store
                .update::<SubscriptionEndpoint, SubscriptionError>(|catalog| {
                    let sub = catalog
                        .subscriptions
                        .iter_mut()
                        .find(|s| s.id == subscription_id)
                        .ok_or(SubscriptionError::NotFound)?;
                    // The subscription may have been re-tiered since the read.
                    if sub.account_tier != tier {
                        return Err(SubscriptionError::TierMismatch);
                    }
                    rollback = Some((
                        sub.selected_endpoint_id.clone(),
                        sub.retained_missing_endpoint.clone(),
                    ));
                    let ep = sub
                        .endpoints
                        .iter()
                        .find(|ep| ep.id == endpoint_id_copy)
                        .or_else(|| {
                            sub.retained_missing_endpoint
                                .as_ref()
                                .filter(|ep| ep.id == endpoint_id_copy)
                        })
                        .cloned()
                        .ok_or(SubscriptionError::EndpointNotFound)?;
                    sub.selected_endpoint_id = Some(ep.id.clone());
                    if sub.endpoints.iter().any(|item| item.id == ep.id) {
                        sub.retained_missing_endpoint = None;
                    }
                    sub.revision = Uuid::new_v4();
                    Ok(ep)
                })
                .map_err(|err| err.to_string())?;

            let committed = if previous_sub_id != Some(subscription_id) {
                config_store
                    .update(|latest| {
                        // Bind only the validated account, and only while it
                        // still has the tier the subscription and the Zero
                        // Trust confirmation were checked against.
                        if latest.active_profile_id != Some(active_id)
                            || latest.account_tier(active_id) != Some(tier)
                        {
                            return Err(StoreError::NetworkSettings(
                                SubscriptionError::VerifyAccount.code().into(),
                            ));
                        }
                        // Delete and re-tier hold this same config lock before
                        // updating the catalog. Revalidate before binding.
                        sub_store
                            .load_or_default()?
                            .resolve_target(subscription_id, Some(tier))
                            .map_err(|error| StoreError::NetworkSettings(error.code().into()))?;
                        let current_active = active_id;
                        let mut patch_profile = latest
                            .runtime_profile(current_active)
                            .ok_or_else(|| StoreError::NetworkSettings("verify".into()))?;
                        patch_profile.endpoint.subscription_id = Some(subscription_id);
                        patch_profile.endpoint.selection = EndpointSelection::Custom;
                        patch_profile.endpoint.preset_region = None;
                        patch_profile.subscription_endpoint = Some(selected_ep.clone());
                        let patch = NetworkSettingsPatch {
                            operation_id,
                            account_id: current_active,
                            values: patch_profile,
                            changed_fields: vec!["endpoint.subscription_id".into()],
                        };
                        merge_patch(latest, &patch)
                            .map_err(|err| StoreError::NetworkSettings(err.to_string()))
                    })
                    .map_err(|error| match error {
                        StoreError::NetworkSettings(code) if code.starts_with("SUBSCRIPTION_") => {
                            code
                        }
                        _ => SubscriptionError::StorageUnavailable.code().to_owned(),
                    })
            } else {
                (|| {
                    let _lock = config_store
                        .lock_exclusive()
                        .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
                    let current = config_store
                        .load_or_default()
                        .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
                    let p = current
                        .runtime_profile(active_id)
                        .ok_or_else(|| SubscriptionError::VerifyAccount.code().to_owned())?;
                    Ok((current, p))
                })()
            };
            let (config, mut stored) = match committed {
                Ok(committed) => committed,
                Err(code) => {
                    // Restore the previous selection; the binding was not adopted.
                    if let Some((selected, retained)) = rollback {
                        let _ = sub_store.update::<(), StoreError>(|catalog| {
                            if let Some(sub) = catalog
                                .subscriptions
                                .iter_mut()
                                .find(|s| s.id == subscription_id)
                            {
                                sub.selected_endpoint_id = selected;
                                sub.retained_missing_endpoint = retained;
                                sub.revision = Uuid::new_v4();
                            }
                            Ok(())
                        });
                    }
                    return Err(code);
                }
            };
            stored.endpoint.subscription_id = Some(subscription_id);
            stored.subscription_endpoint = Some(selected_ep);

            let (status, target, settings_json) =
                crate::network_settings::record_subscription_mutation(
                    &config,
                    &stored,
                    operation_id,
                    &envelope.phase,
                    envelope.available,
                    &envelope.session_id,
                )?;
            let mut list = build_list(dir, &config, None)?;
            list.apply_status = Some(status);
            attach_mutation(&mut list, Some((target, settings_json)));
            list
        }
        EndpointSubscriptionCommand::Deactivate { operation_id } => {
            if operation_id.is_nil() {
                return Err(SubscriptionError::InvalidRequest.code().to_owned());
            }
            let (config, stored) = config_store
                .update(|latest| {
                    let active_id = latest
                        .active_profile_id
                        .ok_or_else(|| StoreError::NetworkSettings("verify".into()))?;
                    let mut patch_profile = latest
                        .runtime_profile(active_id)
                        .ok_or_else(|| StoreError::NetworkSettings("verify".into()))?;
                    patch_profile.endpoint.subscription_id = None;
                    patch_profile.subscription_endpoint = None;
                    let patch = NetworkSettingsPatch {
                        operation_id,
                        account_id: active_id,
                        values: patch_profile,
                        changed_fields: vec!["endpoint.subscription_id".into()],
                    };
                    merge_patch(latest, &patch)
                        .map_err(|err| StoreError::NetworkSettings(err.to_string()))
                })
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
            let (status, target, settings_json) =
                crate::network_settings::record_subscription_mutation(
                    &config,
                    &stored,
                    operation_id,
                    &envelope.phase,
                    envelope.available,
                    &envelope.session_id,
                )?;
            let mut list = build_list(dir, &config, None)?;
            list.apply_status = Some(status);
            attach_mutation(&mut list, Some((target, settings_json)));
            list
        }
        EndpointSubscriptionCommand::SetPinned {
            subscription_id,
            endpoint_id,
            pinned,
        } => {
            sub_store
                .update::<(), SubscriptionError>(|catalog| {
                    let sub = catalog
                        .subscriptions
                        .iter_mut()
                        .find(|s| s.id == subscription_id)
                        .ok_or(SubscriptionError::NotFound)?;
                    let ep = sub
                        .endpoints
                        .iter_mut()
                        .chain(sub.retained_missing_endpoint.iter_mut())
                        .find(|ep| ep.id == endpoint_id)
                        .ok_or(SubscriptionError::EndpointNotFound)?;
                    ep.pinned = pinned;
                    sub.revision = Uuid::new_v4();
                    Ok(())
                })
                .map_err(|err| err.to_string())?;
            let _lock = config_store
                .lock_exclusive()
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
            let config = config_store
                .load_or_default()
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
            build_list(dir, &config, None)?
        }
        EndpointSubscriptionCommand::StartProbe {
            subscription_id,
            endpoint_ids,
            probe_id,
        } => {
            if probe_id.is_nil() {
                return Err(SubscriptionError::InvalidRequest.code().to_owned());
            }
            let _lock = config_store
                .lock_exclusive()
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
            let config = config_store
                .load_or_default()
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
            let active_id = config
                .active_profile_id
                .ok_or_else(|| SubscriptionError::VerifyAccount.code().to_owned())?;
            check_probe_route(&envelope, &context, active_id)
                .map_err(|error| error.code().to_owned())?;
            let tier = config
                .account_tier(active_id)
                .ok_or_else(|| SubscriptionError::VerifyAccount.code().to_owned())?;
            let profile = config
                .runtime_profile(active_id)
                .ok_or_else(|| SubscriptionError::VerifyAccount.code().to_owned())?;
            let catalog = sub_store
                .load_or_default()
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
            let subscription = catalog
                .subscriptions
                .into_iter()
                .find(|s| s.id == subscription_id)
                .ok_or_else(|| SubscriptionError::NotFound.code().to_owned())?;
            if subscription.account_tier != tier {
                return Err(SubscriptionError::TierMismatch.code().to_owned());
            }
            let warp_identity = context
                .warp_identity
                .ok_or_else(|| "WARP_IDENTITY_REQUIRED".to_owned())?;
            let identity = MasqueTlsIdentity::from_warp_identity(&warp_identity)
                .map_err(|_| "WARP_IDENTITY_REQUIRED".to_owned())?
                .with_fingerprint(profile.tls_fingerprint);
            let sni = if profile.data_plane == DataPlaneMode::L4Proxy {
                identity
                    .l4_server_name()
                    .ok_or_else(|| "WARP_IDENTITY_REQUIRED".to_owned())?
                    .to_owned()
            } else {
                profile.endpoint.sni.clone()
            };

            let mut targets = Vec::new();
            let mut seen = HashSet::new();
            let filter: Option<HashSet<String>> = endpoint_ids.map(|ids| ids.into_iter().collect());
            for endpoint in subscription.endpoints {
                if filter
                    .as_ref()
                    .is_some_and(|wanted| !wanted.contains(&endpoint.id))
                {
                    continue;
                }
                if seen.insert(endpoint.id.clone()) {
                    targets.push(endpoint);
                    if targets.len() >= MAX_SUBSCRIPTION_PROBE_TARGETS {
                        break;
                    }
                }
            }
            if targets.is_empty() {
                return Err(SubscriptionError::EndpointNotFound.code().to_owned());
            }
            let registration =
                ProbeRegistration::register(context.download_generation, probe_id, subscription_id)
                    .map_err(|error| error.code().to_owned())?;
            let total = targets.len();
            let protector = context.protector;
            let runtime_cancel = context.runtime_cancel.unwrap_or_default();
            let emitter = context.on_probe_progress;
            let profile = Arc::new(profile);

            std::thread::Builder::new()
                .name("voidline-android-sub-probe".to_owned())
                .spawn(move || {
                    let _execution = PROBE_EXECUTION
                        .lock()
                        .unwrap_or_else(std::sync::PoisonError::into_inner);
                    let cancel = &registration.session.cancel;
                    let publish = |state, results: &[ProbeEndpointResult]| {
                        if let Some(emit) = emitter.as_ref() {
                            emit_probe_progress(
                                emit.as_ref(),
                                probe_id,
                                subscription_id,
                                ProbeProgressUpdate {
                                    state,
                                    total,
                                    error_code: (state == "failed")
                                        .then_some("SUBSCRIPTION_PROBE_UNAVAILABLE"),
                                    results,
                                },
                            );
                        }
                    };
                    let probes = targets.into_iter().map(|ep| {
                        let profile = profile.clone();
                        let sni = sni.clone();
                        let identity = identity.clone();
                        let protector = protector.clone();
                        let child = cancel.child_token();
                        async move {
                            let outcome = probe_subscription_endpoint(
                                &ep, &profile, &sni, &identity, protector, child,
                            )
                            .await;
                            probe_outcome_to_result(ep.id, outcome)
                        }
                    });
                    let mut results = Vec::with_capacity(total);
                    let state = block_on_subscription(collect_probe_results(
                        probes,
                        cancel,
                        &runtime_cancel,
                        &mut results,
                        |items| publish("running", items),
                    ))
                    .unwrap_or("failed");
                    publish(state, &results);
                    drop(registration);
                })
                .map_err(|_| "SUBSCRIPTION_PROBE_UNAVAILABLE".to_owned())?;

            let mut list = build_list(dir, &config, None)?;
            list.probe_id = Some(probe_id);
            list
        }
        EndpointSubscriptionCommand::CancelProbe { probe_id } => {
            cancel_probe(|session| session.probe_id == probe_id);
            let _lock = config_store
                .lock_exclusive()
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
            let config = config_store
                .load_or_default()
                .map_err(|_| SubscriptionError::StorageUnavailable.code().to_owned())?;
            build_list(dir, &config, None)?
        }
    };

    result.encode()
}

fn attach_mutation(list: &mut AndroidSubscriptionList, mutation: Option<(Option<Profile>, Value)>) {
    if let Some((target, settings_json)) = mutation {
        // Some(null) explicitly clears the target. A read omits both fields.
        list.target = Some(
            target
                .as_ref()
                .map(|p| crate::android_profile_value(p, None, false))
                .unwrap_or(Value::Null),
        );
        list.network_settings = Some(settings_json);
    }
}

fn record_subscription_unbind(
    config: &AppConfig,
    envelope: &Envelope,
    subscription_id: Uuid,
    cleared_active: bool,
) -> Result<Option<(Option<Profile>, Value)>, String> {
    let Some(stored) = config
        .active_profile()
        .filter(|p| p.endpoint.subscription_id.is_none())
    else {
        return Ok(None);
    };
    if !cleared_active {
        // A preceding attempt may have saved the fallback before its catalog
        // write failed. On retry, check whether the same session still needs it.
        if !envelope.available {
            return Ok(None);
        }
        let observed = crate::network_settings::scenario_snapshot()?;
        if observed.session_id.as_deref() != Some(envelope.session_id.as_str())
            || !observed.applied_profile.as_ref().is_some_and(|p| {
                p.id == stored.id && p.endpoint.subscription_id == Some(subscription_id)
            })
        {
            return Ok(None);
        }
    }
    let operation_id = Uuid::new_v4();
    let (_, target, settings_json) = crate::network_settings::record_subscription_mutation(
        config,
        &stored,
        operation_id,
        &envelope.phase,
        envelope.available,
        &envelope.session_id,
    )?;
    Ok(Some((target, settings_json)))
}

// Keep only the running handshakes in the task set. On cancellation, close
// these sockets once instead of publishing a growing result for every
// unstarted endpoint while the next connection is waiting for cleanup.
async fn collect_probe_results(
    mut probes: impl Iterator<Item = impl Future<Output = ProbeEndpointResult> + Send + 'static>,
    cancel: &CancellationToken,
    runtime_cancel: &CancellationToken,
    results: &mut Vec<ProbeEndpointResult>,
    mut progress: impl FnMut(&[ProbeEndpointResult]),
) -> &'static str {
    let mut running = JoinSet::new();
    loop {
        if cancel.is_cancelled() || runtime_cancel.is_cancelled() {
            break;
        }
        while running.len() < PROBE_CONCURRENCY {
            let Some(probe) = probes.next() else { break };
            running.spawn(probe);
        }
        let joined = tokio::select! {
            biased;
            _ = cancel.cancelled() => break,
            _ = runtime_cancel.cancelled() => break,
            result = running.join_next() => result,
        };
        match joined {
            Some(Ok(item)) if item.status != "cancelled" => {
                results.push(item);
                progress(results);
            }
            Some(Err(_)) => {
                running.shutdown().await;
                return "failed";
            }
            None => return "completed",
            Some(Ok(_)) => break,
        }
    }
    running.shutdown().await;
    "cancelled"
}

fn probe_outcome_to_result(
    endpoint_id: String,
    outcome: SubscriptionProbeOutcome,
) -> ProbeEndpointResult {
    match outcome {
        SubscriptionProbeOutcome::Passed {
            milliseconds,
            transport,
        } => ProbeEndpointResult {
            endpoint_id,
            status: "reachable",
            rtt_ms: Some(milliseconds),
            protocol: Some(match transport {
                Transport::Http3 => "http3",
                Transport::Http2 => "http2",
            }),
        },
        SubscriptionProbeOutcome::PinMismatch => ProbeEndpointResult {
            endpoint_id,
            status: "pin_mismatch",
            rtt_ms: None,
            protocol: None,
        },
        SubscriptionProbeOutcome::TimedOut => ProbeEndpointResult {
            endpoint_id,
            status: "timed_out",
            rtt_ms: None,
            protocol: None,
        },
        SubscriptionProbeOutcome::Cancelled => ProbeEndpointResult {
            endpoint_id,
            status: "cancelled",
            rtt_ms: None,
            protocol: None,
        },
        SubscriptionProbeOutcome::NetworkChanged => ProbeEndpointResult {
            endpoint_id,
            status: "network_changed",
            rtt_ms: None,
            protocol: None,
        },
        SubscriptionProbeOutcome::Failed | SubscriptionProbeOutcome::Rejected => {
            ProbeEndpointResult {
                endpoint_id,
                status: "failed",
                rtt_ms: None,
                protocol: None,
            }
        }
    }
}

struct ProbeProgressUpdate<'a> {
    state: &'static str,
    total: usize,
    error_code: Option<&'static str>,
    results: &'a [ProbeEndpointResult],
}

fn emit_probe_progress(
    emit: &(dyn Fn(&str) + Send + Sync),
    probe_id: Uuid,
    subscription_id: Uuid,
    update: ProbeProgressUpdate<'_>,
) {
    let payload = json!({
        "probe_id": probe_id,
        "subscription_id": subscription_id,
        "state": update.state,
        "completed": update.results.len(),
        "total": update.total,
        "error_code": update.error_code,
        "results": update.results,
    });
    if let Ok(progress_json) = serde_json::to_string(&payload) {
        emit(&progress_json);
    }
}

pub(crate) fn parse_phase(phase: &str) -> ConnectionPhase {
    match phase {
        "connected" => ConnectionPhase::Connected,
        "degraded" => ConnectionPhase::Degraded,
        "reconnecting" => ConnectionPhase::Reconnecting,
        _ => ConnectionPhase::Disconnected,
    }
}

pub(crate) fn plan_requires_runtime_target(
    applied: Option<&Profile>,
    stored: &Profile,
    phase: &str,
    available: bool,
) -> (ApplyStatus, Option<Profile>) {
    let conn_phase = parse_phase(phase);
    let confirmed = available
        && matches!(
            conn_phase,
            ConnectionPhase::Connected | ConnectionPhase::Degraded
        );
    if !confirmed {
        return (ApplyStatus::Deferred, None);
    }
    match voidline_core::network_settings::plan_application(
        applied,
        stored,
        &[String::from("endpoint.subscription_id")],
        conn_phase,
        true,
    ) {
        Ok(plan) if plan.class != voidline_core::ReconfigureClass::Reject => {
            (plan.status, plan.target)
        }
        Ok(_) => (ApplyStatus::Failed, None),
        Err(_) => (ApplyStatus::Failed, None),
    }
}

#[cfg(test)]
mod tests {
    use voidline_core::endpoint_subscriptions::SubscriptionRefreshInterval;

    #[test]
    fn probe_requires_the_same_account_and_a_live_route() {
        let account = Uuid::new_v4();
        let mut envelope: Envelope = serde_json::from_value(json!({
            "request": {"action": "start_probe"},
            "probe_account_id": account,
            "phase": "disconnected",
            "allow_physical": true,
        }))
        .unwrap();
        let mut context = AndroidFetchContext {
            allow_physical: true,
            download_phase: "disconnected".into(),
            ..Default::default()
        };
        assert!(check_probe_route(&envelope, &context, account).is_ok());
        assert_eq!(
            check_probe_route(&envelope, &context, Uuid::new_v4()),
            Err(SubscriptionError::VerifyAccount)
        );
        context.download_phase = "error".into();
        assert!(check_probe_route(&envelope, &context, account).is_err());
        envelope.phase = "error".into();
        assert!(check_probe_route(&envelope, &context, account).is_err());
        let cancel = CancellationToken::new();
        context.runtime_cancel = Some(cancel.clone());
        context.allow_physical = false;
        for phase in ["connected", "degraded"] {
            context.download_phase = phase.into();
            envelope.phase = phase.into();
            envelope.available = false;
            assert!(check_probe_route(&envelope, &context, account).is_err());
            envelope.available = true;
            assert!(check_probe_route(&envelope, &context, account).is_ok());
        }
        cancel.cancel();
        assert!(check_probe_route(&envelope, &context, account).is_err());
    }

    #[test]
    fn stop_counts_retiring_probes_and_rejects_late_registration() {
        let _globals = hold_download_globals();
        let generation = download_generation();
        let id = Uuid::new_v4();
        let sub = Uuid::new_v4();
        let first = ProbeRegistration::register(generation, id, sub).unwrap();
        let second = ProbeRegistration::register(generation, id, sub).unwrap();
        assert_eq!(in_flight_activity(), 2);
        assert!(first.session.cancel.is_cancelled());
        drop(first);
        assert_eq!(in_flight_activity(), 1);
        assert!(!second.session.cancel.is_cancelled());
        cancel_activity();
        assert!(second.session.cancel.is_cancelled());
        let current = ProbeRegistration::register(download_generation(), id, sub).unwrap();
        assert!(matches!(
            ProbeRegistration::register(generation, id, sub),
            Err(SubscriptionError::Cancelled)
        ));
        drop(second);
        assert!(!current.session.cancel.is_cancelled());
        cancel_probe(|session| session.subscription_id == sub);
        assert!(current.session.cancel.is_cancelled());
        drop(current);
        assert_eq!(in_flight_activity(), 0);
        assert!(activity().lock().unwrap().probe.is_none());
    }

    #[tokio::test]
    async fn cancellation_drains_only_started_probes_without_publishing_the_queue() {
        for stop in [false, true] {
            let user = CancellationToken::new();
            let runtime = CancellationToken::new();
            let trigger = if stop { &runtime } else { &user };
            let sockets = Arc::new(());
            let mut started = 0;
            let probes = (0..MAX_SUBSCRIPTION_PROBE_TARGETS).map(|_| {
                started += 1;
                let socket = sockets.clone();
                let trigger = trigger.clone();
                async move {
                    let _socket = socket;
                    trigger.cancel();
                    std::future::pending::<ProbeEndpointResult>().await
                }
            });
            let state = collect_probe_results(probes, &user, &runtime, &mut Vec::new(), |_| {
                panic!("cancelled probes must not publish running progress")
            })
            .await;
            assert_eq!(state, "cancelled");
            assert_eq!(started, PROBE_CONCURRENCY);
            assert_eq!(Arc::strong_count(&sockets), 1);
        }
    }

    #[tokio::test]
    async fn probe_completion_requires_all_results() {
        for fail in [false, true] {
            let total = PROBE_CONCURRENCY + 1;
            let probes = (0..total).map(|i| async move {
                assert!(!fail || i + 1 != total, "simulated worker failure");
                probe_outcome_to_result(i.to_string(), SubscriptionProbeOutcome::TimedOut)
            });
            let mut results = Vec::new();
            let state = collect_probe_results(
                probes,
                &CancellationToken::new(),
                &CancellationToken::new(),
                &mut results,
                |_| {},
            )
            .await;
            if fail {
                assert_eq!(state, "failed");
                assert!(results.len() < total);
            } else {
                assert_eq!(state, "completed");
                assert_eq!(results.len(), total);
            }
        }
    }

    #[test]
    fn retrying_an_unbind_applies_the_saved_fallback_to_the_same_session() {
        let _test = crate::network_settings::TEST_STATE.lock().unwrap();
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("profiles-v2.json");
        let path = path.to_str().unwrap();
        let config = AppConfig::default();
        ConfigStore::new(path).save(&config).unwrap();
        let id = Uuid::new_v4();
        let mut applied = config.active_profile().unwrap();
        applied.endpoint.selection = voidline_core::EndpointSelection::Custom;
        applied.endpoint.subscription_id = Some(id);
        crate::network_settings::command(path, r#"{"command":"reset"}"#).unwrap();
        crate::network_settings::command(
            path,
            &json!({
                "command": "observe",
                "profile": crate::android_profile_value(&applied, None, false),
                "session_id": "7",
                "applying": false,
            })
            .to_string(),
        )
        .unwrap();
        let mut envelope: Envelope = serde_json::from_value(json!({
            "request": {"action": "list"},
            "phase": "connected",
            "available": true,
            "session_id": "6",
        }))
        .unwrap();
        assert!(
            record_subscription_unbind(&config, &envelope, id, false)
                .unwrap()
                .is_none()
        );
        envelope.session_id = "7".into();
        let (target, _) = record_subscription_unbind(&config, &envelope, id, false)
            .unwrap()
            .unwrap();
        assert_eq!(
            target.unwrap().endpoint,
            config.active_profile().unwrap().endpoint
        );
        crate::network_settings::command(path, r#"{"command":"reset"}"#).unwrap();
    }

    #[test]
    fn a_finishing_download_retires_only_its_own_registration() {
        let _globals = hold_download_globals();
        let id = Uuid::new_v4();
        let generation = download_generation();
        let (first, first_token) = register_refresh(id, generation);
        let (second, second_token) = register_refresh(id, generation);
        assert!(first_token.is_cancelled());
        finish_refresh(id, first);
        assert!(activity().lock().unwrap().entries.contains_key(&id));
        finish_refresh(id, second);
        assert!(!activity().lock().unwrap().entries.contains_key(&id));
        assert!(!second_token.is_cancelled());
    }

    #[test]
    fn clearing_waits_for_every_concurrent_download() {
        let _globals = hold_download_globals();
        use std::sync::atomic::{AtomicUsize, Ordering};
        // Each download counts itself while it still holds its in-flight
        // guard. The join only promises that every guard has dropped; the
        // thread may still be exiting afterwards, so `is_finished` would race.
        let returned = std::sync::Arc::new(AtomicUsize::new(0));
        let downloads: Vec<_> = [40, 120, 200]
            .into_iter()
            .map(|millis| {
                let started = std::sync::mpsc::channel::<()>();
                let returned = std::sync::Arc::clone(&returned);
                let handle = std::thread::spawn(move || {
                    let _in_flight = InFlightActivity::begin();
                    let _ = started.0.send(());
                    std::thread::sleep(Duration::from_millis(millis));
                    returned.fetch_add(1, Ordering::SeqCst);
                });
                started.1.recv().unwrap();
                handle
            })
            .collect();
        let began = std::time::Instant::now();
        join_in_flight_activity();
        assert_eq!(returned.load(Ordering::SeqCst), 3);
        assert_eq!(in_flight_activity(), 0);
        // The join returned only after the slowest download finished.
        assert!(began.elapsed() >= Duration::from_millis(150));
        for download in downloads {
            download.join().unwrap();
        }
    }

    #[test]
    fn clearing_joins_downloads_that_are_still_returning() {
        let _globals = hold_download_globals();
        let download = std::thread::spawn(|| {
            let _in_flight = InFlightActivity::begin();
            std::thread::sleep(Duration::from_millis(150));
        });
        std::thread::sleep(Duration::from_millis(20));
        join_in_flight_activity();
        assert_eq!(in_flight_activity(), 0);
        download.join().unwrap();
    }

    #[test]
    fn a_download_returns_without_waiting_for_an_abandoned_blocking_lookup() {
        // Stands in for the getaddrinfo behind `tokio::net::lookup_host`: it
        // keeps a blocking-pool thread after the lookup's timeout fires. The
        // bounded wait keeps a regression from hanging the test forever.
        let (release, resolver) = std::sync::mpsc::channel::<()>();
        let began = std::time::Instant::now();
        let timed_out = block_on_subscription(async move {
            let lookup = tokio::task::spawn_blocking(move || {
                let _ = resolver.recv_timeout(Duration::from_secs(10));
            });
            tokio::time::timeout(Duration::from_millis(20), lookup)
                .await
                .is_err()
        })
        .unwrap();
        assert!(timed_out);
        assert!(
            began.elapsed() < Duration::from_secs(5),
            "the download waited {:?} for its abandoned lookup",
            began.elapsed()
        );
        drop(release);
    }
    use super::*;
    use voidline_core::endpoint_subscriptions::SubscriptionEndpointHost;
    use voidline_core::{ConsumerEntitlement, IdentityProvider, ManagedEndpointIps};

    #[test]
    fn download_commands_reject_error_and_stale_phases_even_with_catalogue_permission() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("profiles-v2.json");
        let sub = seed_sub(dir.path(), EndpointPresetTier::Free);
        for (request_phase, service_phase) in [
            ("error", "error"),
            ("disconnected", "error"),
            ("preparing", "preparing"),
            ("connected", "connected"),
        ] {
            let context = AndroidFetchContext {
                allow_physical: true,
                download_phase: service_phase.into(),
                ..Default::default()
            };
            let envelope = json!({
                "request": {"action": "refresh", "id": sub.id},
                "phase": request_phase,
                "allow_physical": true,
            });
            let denied =
                command(path.to_str().unwrap(), &envelope.to_string(), context).unwrap_err();
            assert_eq!(denied, SubscriptionError::ProtectedPathUnavailable.code());
        }
        let actual = EndpointSubscriptionStore::in_directory(dir.path())
            .load_or_default()
            .unwrap();
        assert_eq!(actual.subscriptions, [sub]);
    }

    #[test]
    fn background_refresh_rechecks_each_subscription_and_rejects_results_for_an_edited_url() {
        let _globals = hold_download_globals();
        let dir = tempfile::tempdir().unwrap();
        let first = seed_sub(dir.path(), EndpointPresetTier::Free);
        let second = seed_sub(dir.path(), EndpointPresetTier::Free);
        let store = EndpointSubscriptionStore::in_directory(dir.path());
        let old_url = "https://example.com/old";
        let new_url = "https://example.com/new";
        let newest_url = "https://example.com/latest";
        let newest_target = "v4:162.159.193.99:443";
        store
            .update::<_, StoreError>(|catalog| {
                for sub in &mut catalog.subscriptions {
                    sub.auto_refresh = SubscriptionRefreshInterval::Daily;
                }
                catalog.subscriptions[1].url = old_url.into();
                Ok(())
            })
            .unwrap();

        let mut downloaded = Vec::new();
        refresh_due_subscriptions(&store, download_generation(), |url, _| {
            downloaded.push(url.to_owned());
            store
                .update::<_, StoreError>(|catalog| {
                    let pending = &mut catalog.subscriptions[1];
                    if url == first.url {
                        pending.url = new_url.into();
                    } else {
                        assert_eq!(url, new_url);
                        pending.url = newest_url.into();
                        let latest = parse_subscription_body(b"162.159.193.99:443").unwrap();
                        pending.reconcile_endpoints(latest, unix_ms_now());
                    }
                    Ok(())
                })
                .unwrap();
            parse_subscription_body(b"162.159.193.10:2408")
        });
        assert_eq!(downloaded, [first.url, new_url.to_owned()]);
        let saved = find_subscription(&store, second.id).unwrap();
        assert_eq!(saved.url, newest_url);
        assert_eq!(saved.endpoints[0].id, newest_target);
    }

    fn seed_sub(dir: &Path, tier: EndpointPresetTier) -> EndpointSubscription {
        let store = EndpointSubscriptionStore::in_directory(dir);
        let ep1 = SubscriptionEndpoint {
            id: "v4:162.159.193.10:2408".into(),
            host: SubscriptionEndpointHost::Ipv4("162.159.193.10".parse().unwrap()),
            port: Some(2408),
            note: "Edge A".into(),
            pinned: false,
        };
        let sub = EndpointSubscription {
            id: Uuid::new_v4(),
            revision: Uuid::new_v4(),
            name: "Android Sub".into(),
            url: "https://example.com/android.txt".into(),
            account_tier: tier,
            auto_refresh: SubscriptionRefreshInterval::Off,
            last_refreshed_at_unix_ms: Some(1_000),
            next_refresh_at_unix_ms: None,
            last_refresh_error: None,
            skipped_line_count: 0,
            endpoints: vec![ep1.clone()],
            selected_endpoint_id: Some(ep1.id),
            retained_missing_endpoint: None,
        };
        let (_, inserted) = store
            .update::<EndpointSubscription, StoreError>(|catalog| {
                catalog.subscriptions.push(sub.clone());
                Ok(sub)
            })
            .unwrap();
        inserted
    }

    #[test]
    fn large_list_reuses_the_measured_catalog_size_only_on_a_full_response() {
        let _globals = hold_download_globals();
        let dir = tempfile::tempdir().unwrap();
        seed_sub(dir.path(), EndpointPresetTier::Free);
        let note = "中".repeat(100);
        let body: String = (0..200)
            .map(|index| format!("e{index}.example.org@{note}\n"))
            .collect();
        let parsed = parse_subscription_body(body.as_bytes()).unwrap();
        EndpointSubscriptionStore::in_directory(dir.path())
            .update::<(), StoreError>(|catalog| {
                catalog.subscriptions[0].reconcile_endpoints(parsed, 1);
                Ok(())
            })
            .unwrap();
        let config = AppConfig::default();
        let full = build_list(dir.path(), &config, None).unwrap();
        assert!(full.catalog_bytes > 32 * 1024);
        let encoded = full.encode().unwrap();
        assert_eq!(encoded, serde_json::to_string(&full).unwrap());
        assert!(encoded.capacity() <= full.catalog_bytes + 4096);
        let revision = serde_json::from_str::<Value>(&encoded).unwrap()["revision"]
            .as_str()
            .unwrap()
            .to_owned();
        let hit = build_list(dir.path(), &config, Some(revision)).unwrap();
        assert!(hit.list.subscriptions.is_none());
        assert!(hit.encode().unwrap().capacity() < 32 * 1024);
    }

    #[test]
    fn list_hit_omits_mutation_fields_and_tier_change_invalidates_the_revision() {
        let _globals = hold_download_globals();
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("profiles-v2.json");
        let store = ConfigStore::new(&path);
        let free = seed_sub(dir.path(), EndpointPresetTier::Free);
        let plus = seed_sub(dir.path(), EndpointPresetTier::Plus);
        let mut config = AppConfig::default();
        let id = config.active_profile_id.unwrap();
        config
            .identity_bindings
            .insert(id, IdentityProvider::Consumer);
        config.set_consumer_entitlement(id, Some(ConsumerEntitlement::Free));
        config.network.consumer_tier_subscriptions.free = Some(free.id);
        config.network.consumer_tier_subscriptions.plus = Some(plus.id);
        store.save(&config).unwrap();
        let read = |known_revision: Option<&str>| -> Value {
            let request = json!({"request": {"action": "list", "known_revision": known_revision}});
            let encoded = command(
                path.to_str().unwrap(),
                &request.to_string(),
                AndroidFetchContext::default(),
            )
            .unwrap();
            serde_json::from_str(&encoded).unwrap()
        };
        let first = read(None);
        assert_eq!(first["subscriptions"], json!([free, plus]));
        assert_eq!(first["active_subscription_id"], free.id.to_string());
        assert_eq!(
            first["active_endpoint_id"],
            json!(free.selected_endpoint_id)
        );
        let revision = first["revision"].as_str().unwrap();
        let hit = read(Some(revision));
        assert_eq!(hit["unchanged"], true);
        assert_eq!(hit.get("subscriptions"), Some(&Value::Null));
        assert!(hit.get("active_probe").is_some());
        for key in [
            "catalog_revision",
            "catalog_bytes",
            "target",
            "network_settings",
            "subscription",
            "apply_status",
            "probe_id",
        ] {
            assert!(hit.get(key).is_none());
        }
        config.set_consumer_entitlement(id, Some(ConsumerEntitlement::WarpPlus));
        store.save(&config).unwrap();
        let changed = read(Some(revision));
        assert_eq!(changed["unchanged"], false);
        assert_eq!(changed["active_subscription_id"], plus.id.to_string());
        assert_eq!(changed["subscriptions"], first["subscriptions"]);

        let mut mutation = build_list(dir.path(), &config, None).unwrap();
        attach_mutation(&mut mutation, Some((None, json!({"sequence": 42}))));
        let mutation = serde_json::to_value(mutation).unwrap();
        assert_eq!(mutation.get("target"), Some(&Value::Null));
        assert_eq!(mutation["network_settings"]["sequence"], 42);
    }

    #[test]
    fn android_command_enforces_tier_zt_gate_and_scene_dependency_preservation() {
        let _guard = crate::network_settings::TEST_STATE.lock().unwrap();
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("profiles-v2.json");
        let path_str = path.to_str().unwrap();

        let mut cfg = AppConfig::default();
        let active_id = cfg.active_profile_id.unwrap();
        cfg.identity_bindings
            .insert(active_id, IdentityProvider::Consumer);
        cfg.set_consumer_entitlement(active_id, Some(ConsumerEntitlement::Free));
        ConfigStore::new(&path).save(&cfg).unwrap();
        crate::network_settings::command(path_str, r#"{"command":"reset"}"#).unwrap();

        let free_sub = seed_sub(dir.path(), EndpointPresetTier::Free);
        let plus_sub = seed_sub(dir.path(), EndpointPresetTier::Plus);

        // Tier mismatch fails closed.
        let mismatch = command(
            path_str,
            &json!({
                "request": {
                    "action": "select_endpoint",
                    "subscription_id": plus_sub.id,
                    "endpoint_id": "v4:162.159.193.10:2408",
                    "operation_id": Uuid::new_v4(),
                }
            })
            .to_string(),
            AndroidFetchContext::default(),
        )
        .unwrap_err();
        assert_eq!(mismatch, "SUBSCRIPTION_TIER_MISMATCH");

        // Selecting Free subscription succeeds and hydrates runtime profile.
        let selected: Value = serde_json::from_str(
            &command(
                path_str,
                &json!({
                    "request": {
                        "action": "select_endpoint",
                        "subscription_id": free_sub.id,
                        "endpoint_id": "v4:162.159.193.10:2408",
                        "operation_id": Uuid::new_v4(),
                    }
                })
                .to_string(),
                AndroidFetchContext::default(),
            )
            .unwrap(),
        )
        .unwrap();
        let current_rev = selected["subscriptions"]
            .as_array()
            .unwrap()
            .iter()
            .find(|s| s["id"].as_str() == Some(free_sub.id.to_string().as_str()))
            .unwrap()["revision"]
            .as_str()
            .unwrap()
            .to_owned();

        let mut loaded_cfg = ConfigStore::new(&path).load().unwrap();
        let mut hydrated = loaded_cfg.runtime_profile(active_id).unwrap();
        hydrate_profile_in_dir(dir.path(), Some(&loaded_cfg), &mut hydrated).unwrap();
        assert_eq!(
            hydrated.subscription_endpoint.as_ref().unwrap().id,
            "v4:162.159.193.10:2408"
        );

        // Delete preserves scene subscription_id while clearing active binding.
        let mut settings = voidline_core::scenarios::ScenarioSettings::from_profile(&hydrated);
        settings.endpoint.subscription_id = Some(free_sub.id);
        loaded_cfg
            .scenarios
            .push(voidline_core::scenarios::ConnectionScenario {
                id: Uuid::new_v4(),
                name: "Android Scene".into(),
                revision: Uuid::new_v4(),
                bound_account_id: None,
                settings,
            });
        ConfigStore::new(&path).save(&loaded_cfg).unwrap();

        command(
            path_str,
            &json!({
                "request": {
                    "action": "delete",
                    "id": free_sub.id,
                    "expected_revision": current_rev,
                }
            })
            .to_string(),
            AndroidFetchContext::default(),
        )
        .unwrap();

        let after_del = ConfigStore::new(&path).load().unwrap();
        assert_eq!(after_del.network.consumer_tier_subscriptions.free, None);
        assert_eq!(
            after_del.scenarios[0].settings.endpoint.subscription_id,
            Some(free_sub.id)
        );
        assert_eq!(
            validate_scenario_subscription_at(
                dir.path(),
                &hydrated,
                Some(EndpointPresetTier::Free)
            )
            .unwrap_err(),
            "SCENARIO_DEPENDENCY_UNAVAILABLE"
        );

        // ZT risk gate fails closed without explicit acknowledgement.
        let zt_id = Uuid::new_v4();
        let zt_sub = seed_sub(dir.path(), EndpointPresetTier::ZeroTrust);
        let mut zt_cfg = after_del;
        zt_cfg
            .insert_account(
                zt_id,
                "ZT".into(),
                Some(ManagedEndpointIps {
                    ipv4: "162.159.197.2".parse().unwrap(),
                    ipv6: "2606:4700:102::2".parse().unwrap(),
                }),
            )
            .unwrap();
        zt_cfg
            .identity_bindings
            .insert(zt_id, IdentityProvider::zero_trust("team-acme").unwrap());
        zt_cfg.active_profile_id = Some(zt_id);
        ConfigStore::new(&path).save(&zt_cfg).unwrap();

        let zt_err = command(
            path_str,
            &json!({
                "request": {
                    "action": "select_endpoint",
                    "subscription_id": zt_sub.id,
                    "endpoint_id": "v4:162.159.193.10:2408",
                    "operation_id": Uuid::new_v4(),
                }
            })
            .to_string(),
            AndroidFetchContext::default(),
        )
        .unwrap_err();
        assert_eq!(zt_err, "SUBSCRIPTION_ZT_RISK_REQUIRED");
    }
}
