use std::path::PathBuf;

fn main() {
    let manifest = PathBuf::from(std::env::var_os("CARGO_MANIFEST_DIR").expect("manifest dir"));
    let proto_root = manifest.join("../../proto");
    let control = proto_root.join("voidline/v1/control.proto");
    let agent = proto_root.join("voidline/agent/v1/agent.proto");
    let protoc = protoc_bin_vendored::protoc_bin_path().expect("vendored protoc");

    // SAFETY: Cargo executes each build script in its own process. This changes
    // only the child environment used immediately by prost-build.
    unsafe {
        std::env::set_var("PROTOC", protoc);
    }

    let mut config = prost_build::Config::new();
    config.type_attribute(".", "#[derive(serde::Serialize, serde::Deserialize)]");
    config.type_attribute(".voidline.agent.v1.RegionHelperPolicy", "#[derive(Eq)]");
    // Clipboard credentials travel only in the authenticated protobuf reply.
    // Logging/diagnostic JSON and Debug must never expose their bytes.
    config.field_attribute(
        ".voidline.v1.SensitiveClipboardValue.utf8",
        "#[serde(skip)]",
    );
    for field in [
        ".voidline.v1.TunnelHostRequest.command_json",
        ".voidline.v1.TunnelHostRequest.tunnel_token",
        ".voidline.v1.TunnelHostRequest.api_token",
        ".voidline.v1.TunnelHostResponse.metadata_json",
        ".voidline.v1.ProtonVpnRequest.sensitive_input",
        ".voidline.v1.ProtonVpnResponse.sensitive_handoff",
        // Application identities and receipts belong only on the local wire.
        ".voidline.v1.PerAppProxySettings.included_apps",
        ".voidline.v1.PerAppProxySettings.excluded_apps",
        ".voidline.v1.InstalledAppEntry.id",
        ".voidline.v1.InstalledAppEntry.label",
        ".voidline.v1.InstalledAppsResponse.apps",
        ".voidline.v1.SavePerAppDraftRequest.expected_revision",
        ".voidline.v1.SavePerAppDraftRequest.operation_id",
        ".voidline.v1.PerAppDraft.revision",
        ".voidline.v1.PerAppDraft.operation_id",
        ".voidline.v1.SetPerAppRuntimeRequest.expected_token",
        ".voidline.v1.SetPerAppRuntimeRequest.expected_revision",
        ".voidline.v1.SetPerAppRuntimeRequest.operation_id",
        ".voidline.v1.SetPerAppRuntimeRequest.reviewed_apps",
        ".voidline.v1.PerAppRuntimeStatus.token",
        ".voidline.v1.PerAppRuntimeStatus.applied_revision",
        ".voidline.v1.PerAppRuntimeStatus.operation_id",
        ".voidline.agent.v1.PrepareApplicationIngressRequest.operation_id",
        ".voidline.agent.v1.PrepareApplicationIngressRequest.device_lease_id",
        ".voidline.agent.v1.PrepareApplicationIngressRequest.image_paths",
        ".voidline.agent.v1.PrepareApplicationIngressRequest.protected_image_paths",
        ".voidline.agent.v1.ApplicationIngressRequest.action",
        ".voidline.agent.v1.ApplicationIngress.ingress_id",
        ".voidline.agent.v1.ApplicationIngress.operation_id",
        ".voidline.agent.v1.ApplicationIngress.session_id",
        ".voidline.agent.v1.ApplicationIngress.packet_session",
        ".voidline.agent.v1.ApplicationEgressRequest.ingress_id",
        ".voidline.agent.v1.ApplicationEgressRequest.target",
        ".voidline.agent.v1.AcquireDirectEgressRequest.tunnel_local_endpoint",
        ".voidline.agent.v1.DirectEgressLease.tunnel_local_endpoint",
    ] {
        config.field_attribute(field, "#[serde(skip)]");
    }
    config.skip_debug([
        ".voidline.v1.TunnelHostRequest",
        ".voidline.v1.TunnelHostResponse",
        ".voidline.v1.SensitiveClipboardValue",
        ".voidline.v1.ProtonVpnRequest",
        ".voidline.v1.ProtonVpnResponse",
        ".voidline.v1.PerAppProxySettings",
        ".voidline.v1.InstalledAppEntry",
        ".voidline.v1.InstalledAppsResponse",
        ".voidline.v1.SavePerAppDraftRequest",
        ".voidline.v1.PerAppDraft",
        ".voidline.v1.SetPerAppRuntimeRequest",
        ".voidline.v1.PerAppRuntimeStatus",
        ".voidline.agent.v1.PrepareApplicationIngressRequest",
        ".voidline.agent.v1.ApplicationIngressRequest",
        ".voidline.agent.v1.ApplicationIngress",
        ".voidline.agent.v1.ApplicationEgressRequest",
        ".voidline.agent.v1.AcquireDirectEgressRequest",
        ".voidline.agent.v1.DirectEgressLease",
    ]);
    for message in ["RecoveryObservation", "RecoveryResourceObservation"] {
        config.type_attribute(format!(".voidline.agent.v1.{message}"), "#[serde(default)]");
    }
    // Keep control envelopes small enough to pass cheaply across async queues.
    config.boxed(".voidline.v1.ProfileList.shared_network_profile");
    config.boxed(".voidline.v1.ControlRequest.payload.upsert_profile");
    config.boxed(".voidline.v1.ControlRequest.payload.create_profile_with_identity");
    config.boxed(".voidline.v1.ControlRequest.payload.reconfigure_active_profile");
    config.boxed(".voidline.v1.ControlRequest.payload.save_network_settings");
    config.boxed(".voidline.v1.ControlResponse.payload.network_settings");
    config.boxed(".voidline.v1.EventEnvelope.payload.network_settings_changed");
    config.boxed(".voidline.v1.ControlResponse.payload.status");
    config.boxed(".voidline.v1.ControlResponse.payload.profile");
    config.boxed(".voidline.v1.ControlResponse.payload.reconfigure");
    config.boxed(".voidline.v1.ControlResponse.payload.connection_timeline");
    config.boxed(".voidline.v1.ControlResponse.payload.network_quality");
    config.boxed(".voidline.v1.ControlResponse.payload.vpn_gate_directory");
    config.boxed(".voidline.v1.ControlRequest.payload.chain_profile");
    config.boxed(".voidline.v1.EventEnvelope.payload.state_changed");
    config.boxed(".voidline.v1.EventEnvelope.payload.exit_info_updated");
    config.boxed(".voidline.v1.EventEnvelope.payload.network_quality_updated");
    config.boxed(".voidline.v1.ConnectionSnapshot.network_quality");
    config.boxed(".voidline.v1.NetworkQualityUpdated.snapshot");
    config.boxed(".voidline.agent.v1.AgentState.plan");
    config.boxed(".voidline.agent.v1.AgentState.replacement");
    config.boxed(".voidline.agent.v1.TunnelReplacementStatus.target_plan");
    // The optional diagnostic extension must not inflate every Agent envelope.
    config.boxed(".voidline.agent.v1.PlatformState.recovery_diagnostics");
    config.boxed(".voidline.agent.v1.AgentError.linux_detail");
    config
        .compile_protos(&[control, agent], &[proto_root])
        .expect("compile protobuf contracts");
    println!("cargo:rerun-if-changed=../../proto/voidline/v1/control.proto");
    println!("cargo:rerun-if-changed=../../proto/voidline/agent/v1/agent.proto");
}
