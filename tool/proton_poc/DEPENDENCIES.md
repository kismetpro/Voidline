# PoC dependencies and provenance

This separate Python experiment does not change product dependencies. Install
only published wheels using [requirements.lock](requirements.lock) with
`--require-hashes --only-binary=:all:`. The wheel hashes come from the versioned
PyPI release metadata. The lock includes all published
wheel hashes for each exact release so it can resolve on supported Python hosts;
an unavailable compatible wheel is a failure, not permission to compile sources.

| Package | Exact version | License | Purpose |
| --- | --- | --- | --- |
| httpx | 0.29.0 | BSD-3-Clause | Verified HTTPS and explicit proxy routing |
| httpcore | 1.0.9 | BSD-3-Clause | HTTP transport |
| h11 | 0.16.0 | MIT | HTTP/1.1 framing |
| [python-socks](https://pypi.org/project/python-socks/3.2.2/) | 3.2.2 | Apache-2.0 | SOCKS5 negotiation with remote DNS |
| anyio | 4.17.0 | MIT | httpx dependency |
| idna | 3.22 | BSD-3-Clause | Hostname handling |
| certifi | 2026.11.20 | MPL-2.0 | Mozilla CA bundle |
| PyNaCl | 1.6.2 | Apache-2.0; bundled libsodium ISC | Ed25519 and reviewed X25519 conversion |
| cryptography | 51.0.1 | Apache-2.0 OR BSD-3-Clause | X.509 parsing/key/time checks; SRP modulus signature verification |
| bcrypt | 5.1.0 | Apache-2.0 | Proton SRP v4 password derivation |
| cffi | 2.1.1 | MIT-0, additional bundled notices retained | Native-library interface |
| pycparser | 3.13 | BSD-3-Clause | cffi dependency |
| typing_extensions | 4.16.0 | PSF-2.0 | anyio dependency |

Ruff and PyYAML are installed separately from the [repository checks lock](../requirements-ci.txt).

The SOCKS5h path uses the synchronous python-socks API without HTTPX's
optional `socksio` dependency. HTTP and HTTPS proxies use HTTPX directly.
When updating HTTPX or HTTPcore, run the offline transport tests against
the locked wheels. The adapter uses HTTPX's private `_pool` attribute and
HTTPcore's internal `SyncStream` wrapper for an already connected socket.

Their own license files remain inside the installed wheels. No dependency wheel
or native library is vendored here. A distribution that bundles these wheels
must retain all bundled license and notice files, including transitive native
components. Certifi's CA data keeps its MPL notice; importing it does not relicense
this independent tool. GPL Android/Core sources are protocol references and are
not copied into the MIT implementation. See the [fixed protocol
contract](../../docs/PROTON_VPN_PROTOCOL.md) for source versions and references.

The initial Linux x86-64 / CPython 3.14 environment occupied approximately 65 MiB
and the downloaded wheel directory 18 MiB (including Ruff). Paths were under
`/tmp`; no global Python environment, GUI SDK, Cargo target, Android emulator or
system network setting was changed. These are allocated disk sizes from `du -sh`,
not installed product size measurements.
