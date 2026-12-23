# 08 — Beta scope

> **Superseded.** The frozen contract is now [`docs/beta-subset-v3.md`](../../beta-subset-v3.md) (v3, 2026-12-23, GO for its scope; v2/v1 kept as history). This chapter remains the pre-freeze recommendation.

## Frozen contract

The Beta subset was frozen on 2026-12-22 in [`docs/beta-subset.md`](../../beta-subset.md). That file was the contract at that time. This audit chapter remains the pre-freeze recommendation.

## Verdict context

At audit time the tree was **NO-GO**. The frozen subset was not yet implemented. That is not a claim about the later v3 freeze.

## If a later Beta is earned

- **Input:** JAR, class directory, or `.class` of a written bytecode subset.
- **Platform:** macOS arm64 first (`Package.swift` declares macOS 14+ only). Linux CI claim is **UNVERIFIED** here.
- **Compile time:** Clang required. Default admit requires a JDK with `jmods`. Document `--no-default-jdk` as the Hello path on jlink JDKs.
- **Run time:** no JVM. Hello binary linked only `libSystem`.
- **Apps:** small single-threaded CLI programs using the verified subset: primitives, arrays, strings without `concat(null)`/`format`, objects/dispatch, exceptions that stay on builtin types, `--no-default-jdk` unless a complete admit closure is proven.
- **Stdlib:** name every admitted class and every runtime hook. Do not say “ArrayList works” until `ArrayListOnly` matches the JVM.

## Out of Beta unless proven otherwise

- Full JMM, `synchronized`, `volatile` publication, `wait`/`notify`
- GC and `WeakReference` clearing
- Java socket address/port fidelity
- `String.format`, `System.err`, assertions
- General reflection beyond the closed-image fixtures that actually ran
- Method handles, `altMetafactory`
- Records until `Modern` runs
- Spring Boot / `test.jar` / PetClinic
- Maven/Gradle plugins
- Multi-OS distribution

## P0–P3

**P0 — release blockers:** B1–B14 in the executive summary; green `swift test` on a documented JDK; no silent wrong answers in the advertised subset.

**P1 — Beta usability:** default-admit collections closure; `Integer.valueOf` app-build intrinsic flag; File hook coverage or honest diagnostics; README/DX; LICENSE; restore `test.jar` or drop Spring claims.

**P2 — correctness depth:** NPE messages, float formatting, `getClass` headers, worker exception isolation, class-file version checks, duplicate-class errors.

**P3 — later:** GC, JMM, invokedynamic beyond current bootstraps, multi-OS, ecosystem libraries.

Do not expand Beta to Spring/PetClinic unless those apps link and run. They did not in this audit (`test.jar` missing; PetClinic not run).
