#!/usr/bin/env bash
# Run the same independent suites on the committed and proposed Cargo locks.
set -euo pipefail

manifest=${1:?expected a standalone Cargo.toml path}
test_lib=(cargo test --manifest-path "$manifest" --locked --lib)
case "$manifest" in
  third_party/boring-sys-*/Cargo.toml)
    "${test_lib[@]}" --features pq-experimental
    ;;
  third_party/quiche-*/Cargo.toml)
    "${test_lib[@]}"
    "${test_lib[@]}" --features qlog recovery::gcongestion::bbr3::
    "${test_lib[@]}" --features congestion_window_unchecked_available \
      bbr3_and_unchecked_keep_independent_recovery
    ;;
  third_party/smoltcp-*/Cargo.toml)
    "${test_lib[@]}"
    "${test_lib[@]}" --no-default-features \
      --features std,medium-ip,proto-ipv6,socket-tcp,socket-udp,socket-icmp socket::
    cargo check --manifest-path "$manifest" --locked --lib --no-default-features \
      --features defmt,medium-ethernet,proto-ipv6,proto-dhcpv4,socket-udp,socket-dns
    cargo check --manifest-path "$manifest" --locked --features _netsim \
      --test netsim --example loopback --example httpclient
    ;;
  third_party/ts_netstack_smoltcp-*/Cargo.toml)
    "${test_lib[@]}" --tests --features std,tokio
    ;;
  *)
    echo "No standalone test suite for $manifest" >&2
    exit 2
    ;;
esac
