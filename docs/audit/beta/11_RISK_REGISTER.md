# 11 — Risk register

| ID | Risk | Sev | Prob | Impact | Mitigation |
|---|---|---|---|---|---|
| R1 | Silent wrong answers (`bastore`, concat, format, err) | Critical | Certain | Corrupt app output | T1–T4; treat as release blockers |
| R2 | Native crashes (float concat, SOE, records, null headers) | Critical | Certain | Process death | T5–T8 |
| R3 | Data races / fake threads | Critical | Certain | Lost updates, wrong identity | T9, T16; do not advertise concurrency |
| R4 | Default admit fails on real JDKs | High | Certain | README collections story false | T12, T14 |
| R5 | App-build `isStatic: false` drops static hooks | High | Certain | `Integer.valueOf` reject | T13 |
| R6 | No GC, RSS grows without bound | High | Certain | Long-running apps die | Document; P3 GC |
| R7 | `test.jar` / Spring claims unverifiable | High | Certain | Overstated capability | Obtain jar or remove claims |
| R8 | CI/tests red | High | Certain | No regression gate | T15 |
| R9 | JDK version skew (phase5/9) | High | High | Scripts lie about support | Pin JDK in docs and scripts |
| R10 | Duplicate classes / weird major versions accepted | Medium | High | Wrong class silently used | T18, T19 |
| R11 | Socket/file subset mistaken for Java I/O | High | High | Bind to wrong port | T10; document hooks |
| R12 | No LICENSE / 404 install URL | Medium | Certain | Cannot distribute | T20 |
| R13 | Exception messages wrong | High | Certain | Debugging lies | T11 |
| R14 | Assertions disabled | Medium | Certain | Tests pass incorrectly | Honor `-ea` or document |
| R15 | Stats `methods_analyzed: 0` | Low | Certain | Bad telemetry | Fix stats writer |
