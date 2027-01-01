# Local TCP packet budget patch

Source: smoltcp 0.14.0, published crates.io archive.
Archive SHA-256: `b6f8b28ad56c6e35524a37dd492af5d1a47e31e1a4d175cd12f89c075f01980f`.
Upstream: <https://github.com/smoltcp-rs/smoltcp>.
License: [0BSD](LICENSE-0BSD.txt).

Two unchanged archive lines have trailing spaces (the 6lowpan example comment
and the fixed-width netsim snapshot); the license ends with a blank line.
Exact-path Git whitespace attributes preserve those source bytes;
first-party code and the TCP patch keep their
normal whitespace/format checks.

The source archive is retained without an upgrade. The change in
`src/socket/tcp.rs` adds an optional local transmit IP packet limit, disabled
by default. It limits the local MSS calculation for send readiness, ordinary
transmission, retransmission and new SYN MSS advertisements. Negotiated remote
MSS, interface MTU, UDP/raw traffic and TCP connection state are unchanged.
TCP options still consume the effective packet budget. Invalid bounds are
rejected before mutation; the setting survives socket reset/connect like other
socket options. The MASQUE wrapper additionally enforces IPv6's 1280-byte floor.

Tests cover unacknowledged-data retransmission after a reduction, timestamps,
fast retransmission, validation, restoring the interface bound and SYN MSS.
The standalone Cargo.lock pins test dependencies; the workspace and wrapper
lockfiles select this same source. Replace this patch when an upstream API can
provide equivalent behavior and the integration regressions pass.

The standalone test manifest uses `env_logger` 0.11.13 with regex filtering.
Both netsim and the examples format their own simulation clocks, so they
do not need the logger's timestamp or color features. This removes the
old logger's [humantime dependency](https://rustsec.org/advisories/RUSTSEC-2026-0542.html).
The standalone suite also compiles both logging paths without running the
simulation or opening a network device.

The shared example argument parser uses getopts 0.2.24 with its default
Unicode support. This moves help text layout to unicode-width 0.2.3.

The assembler tests and netsim use rand 0.10.5 and its `RngExt` API.
Netsim retains the per-direction ChaCha20 seeds with rand_chacha 0.10.1.
The standalone lock now shares getrandom 0.4 with tempfile.
Netsim compares plain text snapshots with insta 1.49.0. Disabling colored
diffs drops console and its separate Windows bindings from the test lock.

The parameterized tests use [rstest 0.29.1](https://crates.io/crates/rstest/0.29.1)
under its own name with synchronous cases. Disabling the unused async timeout
and crate lookup features keeps futures and proc-macro-crate out of the test
lock. The macros now share syn 3 with the other test dependencies.

TCP and UDP tests share address fixtures selected by Rust's `#[cfg]`.
This removes the direct cfg-if dependency from production builds and keeps
the crate's Rust 1.91 floor. The standalone suite also runs IPv6-only socket
tests to cover the alternate fixture.

The optional defmt logger and its macros use 1.2.0, matching the workspace
and netstack locks. The standalone suite checks a no_std Ethernet build
with defmt, IPv6, DHCPv4 and DNS separately from the default log build.

The wire formats use [byteorder 1.5.1](https://docs.rs/crate/byteorder/1.5.1)
with default features disabled in the workspace and both standalone stacks.

The DNS, DHCPv4 and IPv6 neighbor discovery flags use bitflags 2.13.4
in [impl mode](https://docs.rs/bitflags/latest/bitflags/macro.bitflags.html)
so defmt can derive formatting on the integer fields. Wire writers mask
out unknown bits retained by the new API. Debug output for these wrappers
shows the numeric value. The optional defmt dependency still requires
bitflags 1, which remains in the locks.

The test lock also uses rustix 1.1.7 and libc 0.2.192 to match the
workspace and retain the [xattr buffer fix](https://rustsec.org/advisories/RUSTSEC-2026-0486.html).

The HTTP client example uses [url 2.5.9](https://docs.rs/crate/url/2.5.9)
and idna 1.1.0. The unused direct pin to idna 1.0.1 kept Cargo on url
2.5.2, which pulled in a second copy of idna affected by
[RUSTSEC-2024-0421](https://rustsec.org/advisories/RUSTSEC-2024-0421).
The standalone suite compiles the example without running its TUN client.

The DNS opcode setter updates all four opcode bits and preserves the QR bit.
Query emission initializes the shared flags word so reused buffers cannot
carry over an old reply code or reserved bit. Wire tests cover both paths.

`src/iface/socket_set.rs` also adds a checked typed lookup by slot index.
Empty, out-of-range and differently typed slots return `None`. Callers still
retain ownership tokens to prevent stale commands from using recycled slots.

IPv4 egress keeps one fragmented datagram in flight. It rotates the starting
socket and shares limited transmit opportunities with other sockets while
preserving order on the originating socket. IPv4 UDP reassembly rejects
overlaps, checks the declared length and verifies the checksum before delivery.
On checksum failure it can keep the contiguous prefix for one replacement
tail for at most one second within the original expiry. Headless UDP groups yield
to new first fragments at capacity. IPv4 UDP without a checksum cannot
distinguish equal-length stale data. The in-memory stack tests in
`crates/voidline-transport/src/udp_ready_tests.rs` exercise both paths.
