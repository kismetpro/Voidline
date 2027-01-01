"""Connect through SOCKS5h while leaving TLS and HTTP framing to HTTPcore."""

import httpcore
import httpx
from httpcore._backends.sync import SyncStream
from python_socks import ProxyConnectionError, ProxyError, ProxyType
from python_socks.sync import Proxy


class _SocksBackend(httpcore.NetworkBackend):
    def __init__(self, host: str, port: int):
        self.proxy = Proxy(ProxyType.SOCKS5, host, port, rdns=True)

    def connect_tcp(self, host, port, timeout=None, local_address=None, socket_options=None):
        if local_address is not None or socket_options:
            raise httpcore.ConnectError("Unsupported SOCKS socket options")
        try:
            sock = self.proxy.connect(dest_host=host, dest_port=port, timeout=timeout)
        except TimeoutError:
            raise httpcore.ConnectTimeout() from None
        except ProxyConnectionError as error:
            # python-socks wraps TCP dial timeouts, unlike negotiation timeouts.
            if isinstance(error.__cause__, TimeoutError):
                raise httpcore.ConnectTimeout() from None
            raise httpcore.ProxyError() from None
        except (OSError, ProxyError):
            raise httpcore.ProxyError() from None
        return SyncStream(sock)


class SocksTransport(httpx.HTTPTransport):
    def __init__(self, host: str, port: int):
        # HTTPX 0.29 has no public backend argument. Keep its request, streaming,
        # error mapping and cleanup paths, with only a SOCKS-backed pool.
        self._pool = httpcore.ConnectionPool(
            ssl_context=httpx.create_ssl_context(verify=True, trust_env=False),
            network_backend=_SocksBackend(host, port),
            retries=0,
            keepalive_expiry=5.0,
        )
