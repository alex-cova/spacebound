# Incremental build baseline, 2026-12-31

The Boot fixture (`fixtures/boot`), `--dev --missing-classes=runtime --reflection=app`, JDK 21.0.11, arm64 macOS,
medians of five rounds. `run.py` is the script, `baseline.json` all counters and times.

| Seconds | Cold | Body edit | Added method | Another project after it | Removed method |
|---|---|---|---|---|---|
| Total | 22.66 | 8.24 | 8.42 | 7.93 | 8.72 |
| Reachability | 6.88 | 3.49 | 3.51 | 3.54 | 3.51 |
| – replaying summaries | 0 | 1.44 | 1.44 | 1.44 | 1.44 |
| – finding and checking them | 0.02 | 0.86 | 0.86 | 0.85 | 0.86 |
| – loading classes | 0.70 | 0.68 | 0.68 | 0.68 | 0.68 |
| Module index | 0.07 | 0.90 | 0.90 | 0.90 | 0.90 |
| – answering facts | 0 | 0.54 | 0.54 | 0.54 | 0.54 |

A body edit answers 271,319 facts and finds none changed, reads 80 MB of index and replays 91,230 summaries to
regenerate one module of 15,104.

What this says about the next steps:

- **A proof that facts did not change is worth building.** Answering is 60% of the module index.
- **A lazy index format is worth less than expected.** Reading and merging the shards is about 0.3 s.
- **Replay is the larger cost**: about 2.3 s with finding the summaries, which passes the 1 s gate for delta
  reachability.

## After answering the facts in parallel

The same run with the facts of the index answered in one parallel pass. The same 271,319 facts are answered and the
same modules reused.

| Seconds | Cold | Body edit | Added method | Another project after it | Removed method |
|---|---|---|---|---|---|
| Total wall | 22.80 | 7.97 | 8.13 | 7.67 | 8.39 |
| Module index | 0.08 | 0.59 | 0.59 | 0.60 | 0.59 |
| – answering facts | 0 | 0.20 | 0.20 | 0.20 | 0.20 |

## Reusing the results of reachability

`run.py` has two more body edits since: code added to a method without a new call, and one added call. Before and
after are in `delta-before.json` and `delta-after.json`; see `docs/incremental-analysis.md`.

The script then got an edit that adds a call which nothing made. `added-calls-before.json` and
`added-calls-after.json` compare the proof of method bodies with the one of added actions.

`parallel-before.json` (`ef00c21`) and `parallel-after.json` compare reading summaries and loading classes
before and after they used several threads, on 18 cores with JDK 21. The `peak_rss_mb` of the cold build is
set by code generation and varies by several hundred MB between runs: six more alternating cold builds of
each gave medians of 4364 MB before and 4319 MB after.
