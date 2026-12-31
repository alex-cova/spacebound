# JIMAGE implementation plan

The plan that was approved and carried out. Results are in
[`JIMAGE_FINAL_VERIFICATION.md`](JIMAGE_FINAL_VERIFICATION.md).

1. Baseline and audit, before changing code.
2. A `PlatformModuleProvider` abstraction with the existing JMOD loader behind it; fix the swallowed read errors.
3. A native reader of the runtime image, with tests on small images and a comparison with real JMODs.
4. Selection (`--platform-source`), cache identity, data files, class resources, absent modules.
5. Semantics: the fixtures on each JDK against its JVM, with both sources.
6. Compatibility: the installed JDKs and `jlink` images.
7. Documentation.

Out of scope: performance work, new caches, unrelated refactoring, JDK downloads.
