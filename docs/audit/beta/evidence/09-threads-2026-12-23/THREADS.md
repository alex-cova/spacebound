# T1 threads evidence (2026-12-23, JDK 21.0.11-oracle, `--release 17` probes)

## Verdict: thread start/join/identity/containment MATCH (one principled divergence)

- `WorkerSimple.build.log`: build exit 0. `WorkerSimple.sb.out` is byte-identical
  to `WorkerSimple.jvm.out` (`sameAsMain=false`, `mainIsMain=true`).
- `WorkerThread`: `sameAsMain=false`, `workerName=worker-1`, `mainName=main`
  exact on both sides. Tids differ (JVM `28/1`, image `4/3`): the JVM numbers
  internal threads the image never starts, so tids cannot match in principle;
  both sides show worker != main.
- `WorkerThrow`: exit 0, stdout `joined` identical, join() returns after the
  worker dies. stderr header and app frame are exact
  (`Exception in thread "Thread-0" java.lang.RuntimeException: boom`,
  `at WorkerThrow.lambda$main$0(WorkerThrow.java:4)`). The JVM's trailing
  `java.lang.Thread.run` frame is absent: the image dispatches the target
  directly from the pthread trampoline, so no Thread.run frame executes;
  synthesizing one would hardcode a JDK-version-specific line number.
- `Interrupt.build.log`: build exit 1, still precisely out of subset
  (`Thread.interrupt` / `Thread.isInterrupted`), unchanged by this slice.

## What changed for this slice

- `runtime/spacebound_runtime.{c,h}`: TLS exception/frame state, joinable
  `spacebound_thread_start/join`, `Thread-N` auto-names, named-ctor name
  passthrough in `spacebound_thread_init(thread, target, name)`,
  `spacebound_report_thread` containment reporting, memo-table mutex.
- `Sources/Codegen/Codegen.swift`: `thread_local` pending declare (this
  toolchain spells it with an underscore), 3-arg init call.
- `Sources/Driver/Build.swift`: `isRuntimeOwnedClass` (`java/lang/Thread`);
  runtime-owned bodies are never scanned, analyzed, or emitted. Call sites
  stay on codegen intrinsics or precise rejections.
