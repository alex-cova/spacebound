# v9 probes

The six probes named in [`docs/beta-subset-v9.md`](../../docs/beta-subset-v9.md),
run by `scripts/check-v9.sh`.

The original sources were never committed. These were recreated on 2026-12-24
from the evidence rows in that document, so they print the rows it quotes but
are not the files the freeze ran.

| Probe | Checked against |
|---|---|
| `ClsProbe`, `MethProbe`, `DefProbe`, `StmProbe`, `CofProbe` | the JVM, byte for byte |
| `ClsLoader0Probe` | the JVM; split from `ClsProbe` because `Class.getClassLoader0` is package-private and needs `--patch-module` |
| `LogProbe` | `expected/LogProbe.out`; the no-op logger is a documented divergence from the JVM |

- `logging-api/` holds signatures only, so `LogProbe` compiles without the
  commons-logging jar. Those classes are never passed to Spacebound.
- `StmProbe` and `CofProbe` only use empty sources. Streams over nonempty
  sources drop their elements (a documented divergence), and these probes do
  not pin that behavior.
- `Collector.of` is covered through the varargs overload that takes a
  finisher. The no-array and `Set` descriptors the compiler also accepts are
  not public JDK methods, so Java source cannot call them.
