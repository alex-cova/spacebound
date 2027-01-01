# Incremental reachability

A build keeps the result of each search for reachability. The next build of the
same program takes it, without searching, when it can show that the search
would find the same. The code is in `Driver/ReachabilitySnapshot.swift` and
`Analysis/ReachabilityDelta.swift`.

## What has to hold

A search takes its earlier result only if all of these hold. Anything else
runs the search as a whole, as before.

1. The compiler, the JDK, the libraries and the other things in the key of the
   reachability cache are the same, and so is the name of the main class.
2. The search is given the same: entry methods, hints, requirements, expression
   names, options, service providers and the classes already loaded.
3. The inputs have the same classes. Each one has the same bytes and is in the
   same archive, except classes of the application.
4. A changed class of the application has the same class metadata (hierarchy,
   members, flags, annotations and other attributes).
5. Each method of that class that the search reached does the same to it before
   and after the edit. Both versions are run through the code that a search
   runs: the actions of a scan, with and without a thread pool, and the calls
   of format and pattern methods that drop unused parts of the JDK.
6. What a search reads of a class as a whole is the same: whether its constants
   name a format or pattern method, whether it finds methods by name, and the
   names of JDK types among its constants.

No rule says which instructions matter, so an instruction that a later version
of a scan reads is compared without a change here. **What a search reads of a
class outside a scan has to be added to `ReachabilityEffects`.** A read that is
left out makes a build take a result that is wrong.

Nothing is propagated. If the methods do the same, the graph is the same,
cycles included. If one does not, the search runs again, so no method is ever
removed from or added to an earlier result.

The places of `invokedynamic` move with the code around them. The result gets
the new ones.

## Changes that always search again

| Change | Reason in `--stats-json` |
|---|---|
| Class added or removed | `classes were added or removed` |
| A dependency or library class | `a class outside the application changed` |
| Method, field, supertype, annotation or lambda added or removed | `the members, hierarchy or metadata of a class changed` |
| A call, allocation, class constant, format or pattern that differs | `what a reached method does to the search changed` |
| A changed class has a method handle, a lookup of a method by a name that is passed on, or a lookup by position in its code | `a changed method cannot be compared` |

No result is kept for `--reflection=full`'s last search, for a search that
infers reflection, or for a build without a cache.

## Checking it

`--verify-reachability` (or `SPACEBOUND_VERIFY_REACHABILITY`) also searches as
a whole, and fails the build if the reused result or the set of loaded classes
differs. `foundIn`, which only gives the call paths of diagnostics, is left
out. `scripts/check-incremental-reachability.py` builds one program per kind of
edit this way, compares each with the JVM and with a build without a cache, and
checks which builds reused.

## Counters

All are `reachability_delta_*` in `--stats-json`.

| Name | Meaning |
|---|---|
| `calls_reused` | Searches that took their earlier result |
| `methods_reused` | Reached methods in those results, summed over the searches |
| `methods_reanalyzed` | Methods compared, each old and new |
| `edges_compared` | Lists of actions compared: one per method and thread pool setting |
| `changed_classes` | Application classes that differ |
| `effects_changed` | Comparisons that found a difference |
| `newly_reachable`, `newly_unreachable` | Difference from the earlier result, after a search, summed over the searches |
| `seconds`, `save_seconds` | Time the search waited; time spent keeping results beside code generation |
| `bytes_read`, `bytes_written` | Size of the snapshot |
| `fallbacks`, `fallback_reasons`, `fallback_detail` | Searches that ran, and why |

The counters of summaries (`reachability_summary_*`) show how many were still
loaded and replayed. A reused search loads none.

## Limits

- One edit that changes what any reached method does costs a whole search.
  Replaying only what changed (additions first, from
  `ReachabilitySession.extend`) is not done.
- The classes that the search loaded are still loaded, because code generation
  needs them.
- Builds of two copies of one program in one cache share a snapshot, which the
  last one writes.
- The snapshot holds the class files of the application and one result for
  each search: 27 MB for the Boot fixture. Cache pruning removes it like other
  entries.
- The Boot fixture was checked against JDK 21 only, as it does not build
  against JDK 25.0.5.1 (`docs/known-gaps.md`).

## Measurements

The Boot fixture as in `development-evidence/incremental-baseline/`, medians of
five builds each, the compiler before this change and the one with it run one
after the other (`delta-before.json`, `delta-after.json`).

| Seconds | Before | After |
|---|---|---|
| Cold | 22.63 | 22.53 |
| A string in a method body edited | 7.92 | 5.50 |
| Code added to a method, no new call | 7.63 | 5.23 |
| A call added to a method (searches again) | 7.61 | 7.81 |
| Method added (searches again) | 8.05 | 8.16 |
| Another copy of the project after that (searches again) | 7.60 | 7.71 |
| Method removed (searches again) | 8.38 | 8.46 |

In the two builds that reuse, reachability takes 1.1 s instead of 3.5 s. 12
methods are compared (4 in each of 3 searches) and no summary is replayed,
where 91,230 were. The time left in the stage is mostly loading classes
(0.57 s) and the snapshot (0.71 s, of which the comparison is part). A build
that searches again pays 0.1 to 0.2 s for the attempt.

## Deferred: reverse dependency invalidation of the module index

The module index still answers every recorded fact on each build. Keeping a
persistent map from facts to the modules that read them, and answering only
those whose inputs changed, was planned before this work. It is **deferred,
not abandoned**. Answering the facts in parallel brought the module index to
about 0.6 s on the Boot fixture, of which answering was 0.2 s. Reconsider it if
measurements show that the index is again a large part of an incremental
build, and then together with a binary index that is read lazily.
