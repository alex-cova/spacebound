# Sockets evidence (2026-12-23, JDK 21.0.11-oracle, `--release 17` probes)

## Verdict: loopback TCP MATCH (two principled divergences)

- `ServerPort`: byte-identical (`portPositive`, `connected`, `clientPortMatch`,
  `fixedPort=18080`). Try-with-resources, `Socket(String,int)`, `isConnected`,
  `getPort` all work.
- `ServerPortSimple`: `local=18081` exact. `zeroPort` differs only in the
  OS-assigned ephemeral number (JVM `65267`, image `65273`/`65285`/`65290`
  across runs); both sides are positive. Ephemeral ports cannot match
  byte-wise in principle.
- `SockNeg`: byte-identical. Bind conflict throws `BindException` and refused
  connect throws `ConnectException`, both caught by exact-type handlers.

## Divergences (documented, not silent)

- Beta binds loopback only; a wildcard bind is future work.
- Connect timeouts are not honored (0 waits, as on the JVM).
- Accepted sockets do not report the peer port yet.

## What changed for this slice

- `runtime/spacebound_runtime.c`: `ServerSocket.<init>` honors the requested
  port (ephemeral only for 0), rejects out-of-range ports, throws
  `BindException` on bind/listen failure; client connect resolves the host via
  `getaddrinfo` (numeric and named) and throws `UnknownHostException` /
  `ConnectException` loudly; fresh sockets start with `fd=client_fd=-1` (a
  zeroed fd previously aliased stdin); new `Socket(String,int)`,
  `isConnected`, `getPort` primitives; accept no longer aliases the accepted
  fd onto the server (double-close); registered `SocketException`,
  `BindException`, `ConnectException`, `UnknownHostException` metadata so
  handlers bind a real object and parent catches (`IOException`,
  `SocketException`) match by hierarchy.
- `Sources/Codegen/{Codegen,Layout}.swift`: lifted the socket rejections;
  added the `Socket(String,I)`/`isConnected`/`getPort` hooks, declares, and
  intrinsic entries; `ServerSocket.<init>` now checks pending after init (a
  thrown `BindException` previously never diverted).
