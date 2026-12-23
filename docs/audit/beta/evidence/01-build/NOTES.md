# Compiler build notes

## Timings (`/usr/bin/time -l`)

| Build | Wall | Swift reported | Exit |
|---|---|---|---|
| Incremental debug `swift build` on pre-existing `.build` | 2.43 s | 0.49 s | 0 |
| `swift package clean` then cold debug `swift build` | 8.52 s | 7.41 s | 0 |
| Warm debug `swift build` | 0.84 s | 0.27 s | 0 |
| Cold `swift build -c release` | 27.05 s | 26.49 s | 0 |
| Warm `swift build -c release` | 0.82 s | 0.25 s | 0 |

## Binary identity

- Pre-existing debug binary SHA-256 `451e07b17de2ba19a7ab5912204e4e9be8532e708a48151cd0f3eb3ac2e3edc3` matched the clean debug rebuild.
- Release binary SHA-256 `d210895f4e8d647814657d3ecce13a358cde52111af489f3af919910dfa3dd8b`.
- Both report `spacebound 0.1.0`, runtime ABI 2, target `arm64-apple-darwin27.3.0`.

## Warnings observed (not treated as failures)

- ZIPFoundation `watchOS(.v4)` deprecation
- `Dataflow.swift` unused `owner` and `isStatic`
- `Codegen.swift` unreachable `jsr`/`jsrW`/`ret` case already handled

Logs: `swift-build-debug-incremental.txt`, `swift-build-cold-warm-release.txt`.
