# Limitation-slice evidence (2026-12-23, JDK 21.0.11-oracle)

Probes that close v1 must-fix rows and verify README-claimed-but-unprobed
behavior. All byte-identical to the JVM except where noted.

- `FloatEdge` (+`PrintThird`): float/double decimal text and concatenation,
  incl. 0.1, 1e21, extrema, -0.0. Both compile paths.
- `IntValueOf`: `valueOf`, boxing, cache identity (`42` shared, `1000` not).
- `NpeMessage`: helpful NPE, AIOOBE, and `/ by zero` message text.
- `Dup`: duplicate class names fail the build naming the class and file.
- `TypeSw` / `TypeSw2`: pattern switches (plain, null, default, guards,
  dominance). `TypeSw2` stderr omits one JDK-internal `requireNonNull`
  frame; stdout, exit code match.
- `SyncMethods`: static + instance synchronized methods under 2x50k
  contention, reentrant recursion, throw-through-sync with post-throw reuse
  (no deadlock). Stable across repeat runs.
- `SyncInterop`: static synchronized methods and explicit
  `synchronized (Foo.class)` blocks share the class-record lock.
- `FileCreate` / `EnumProbe`: temp-file create+delete, enum identity and
  `Enum.valueOf` — all identical.
- `BastoreRaw` (`BastoreRaw-patched.class`, `i2b` hand-patched to `nop`):
  raw `sipush 256; bastore` truncates to 0 like the JVM. The old
  VERIFIED_MISMATCH (native printed 256) is resolved.
