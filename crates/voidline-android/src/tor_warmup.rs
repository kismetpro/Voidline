//! Owned by the bound :vpn service. The native VPN worker, its Tokio runtime
//! and its cancellation token can all disappear between two region requests.
use super::*;
use std::sync::{LazyLock, Mutex};
use voidline_transport::TorWarmup;

pub(super) static WARMUP: LazyLock<Arc<TorWarmup>> = LazyLock::new(Arc::default);
static OWNER: Mutex<Option<Owner>> = Mutex::new(None);

struct Owner {
    runtime: tokio::runtime::Runtime,
    protector: Arc<AndroidSocketProtector>,
}

pub(super) fn network_changed(generation: u64) {
    let protector = OWNER
        .lock()
        .ok()
        .and_then(|slot| slot.as_ref().map(|o| o.protector.clone()));
    if let Some(protector) = protector {
        protector.network_generation.publish(generation);
        protector.refresh_recovery_network();
    }
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_io_github_kismetpro_voidline_NativeEngine_nativeStartTorWarmup<
    'local,
>(
    mut environment: EnvUnowned<'local>,
    _class: JClass<'local>,
    profile: JString<'local>,
    secret: JByteArray<'local>,
    directory: JString<'local>,
    service: JObject<'local>,
) -> jboolean {
    with_jni_env(&mut environment, |env| {
        let started = (|| {
            let directory = PathBuf::from(directory.try_to_string(env).ok()?);
            if !directory.is_absolute() {
                return None;
            }
            let mut profile = parse_android_profile(&profile.try_to_string(env).ok()?).ok()?;
            endpoint_subscriptions::hydrate_profile_in_dir(&directory, None, &mut profile).ok()?;
            let secret = Zeroizing::new(env.convert_byte_array(&secret).ok()?);
            let identity = identity_from_secret(&secret).ok()?;
            let mut slot = OWNER.lock().ok()?;
            if slot.is_none() {
                let protector = Arc::new(AndroidSocketProtector {
                    java_vm: env.get_java_vm().ok()?,
                    service: env.new_global_ref(service).ok()?,
                    policy: AndroidSocketRoutePolicy::TorWarmup,
                    network_generation: NetworkGeneration::new(0),
                    physical_watch: OnceLock::new(),
                });
                protector.refresh_network_generation().ok()?;
                let runtime = tokio::runtime::Builder::new_multi_thread()
                    .worker_threads(1)
                    .thread_name("tor-warmup")
                    .enable_all()
                    .build()
                    .ok()?;
                *slot = Some(Owner { runtime, protector });
            }
            let owner = slot.as_ref()?;
            let _runtime = owner.runtime.enter();
            WARMUP.start(&profile, identity, &directory, owner.protector.clone());
            Some(())
        })();
        if started.is_some() {
            JNI_TRUE
        } else {
            JNI_FALSE
        }
    })
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_io_github_kismetpro_voidline_NativeEngine_nativeStopTorWarmup<
    'local,
>(
    mut environment: EnvUnowned<'local>,
    _class: JClass<'local>,
    wait: jboolean,
) {
    with_jni_env(&mut environment, |_| {
        let owner = OWNER.lock().ok().and_then(|mut slot| slot.take());
        if let Some(owner) = owner {
            if wait == JNI_TRUE {
                owner.runtime.block_on(WARMUP.stop());
            } else {
                // Service destruction runs on Android's main thread.
                WARMUP.cancel();
            }
            owner.runtime.shutdown_background();
        }
    });
}
