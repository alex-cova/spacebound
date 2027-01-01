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
5. Each method of that class that the search reached still does all that it
   did, in the same order. Both versions are run through the code that a search
   runs: the actions of a scan, and the calls that the proofs about format and
   pattern strings read.
6. What it does besides changes nothing. See below.
7. What a search reads of a class as a whole is the same: whether its constants
   name a format or pattern method, whether it finds methods by name, and the
   names of JDK types among its constants.

No rule says which instructions matter, so an instruction that a later version
of a scan reads is compared without a change here.

## What an edit can add

A result is closed under every action that the search performed: performing one
again changes nothing. So an action that an edit adds is no change if the
search performed it, for any method. The proof looks for it in the old code of
the changed classes, and then in the summaries of the reached methods, whose
facts it checks as a replay does. Without a performer the search runs.

This allows a call that some method already makes, to any target and of any
kind. It refuses, for example, the first call of a method, the first object of
a class, and a call that is the first of its class and name through some
receiver, although the method that it reaches is there already: such a call can
reach more overrides.

An added call is also refused if the proofs about strings read calls of that
name and descriptor, as it can pass them a string that they did not see.

The effect of an action must not depend on the method that performs it.
`ScanAction.proof` lists every kind of action with the way it is proven, and
does not compile without a new kind. Two effects did depend on the caller:
`noteHookEdges` and `noteEnumLookup` now get only what counts about it, so that
they cannot tell two application classes apart.

## What keeps the comparison complete

A read of a class outside these, by a later change, would make a build take a
result that is wrong. `ReachabilityReadsTests` lists each function of
`Sources/Analysis` that reads code or a constant pool, with the way its reads
are covered, and fails for each new one. It finds reads by their text, so a
read through a helper in another module would pass it.

Nothing is propagated. No method is ever added to or removed from an earlier
result.

The places of `invokedynamic` move with the code around them. The result gets
the new ones.

## Changes that always search again

| Change | Reason in `--stats-json` |
|---|---|
| Class added or removed | `classes were added or removed` |
| A dependency or library class | `a class outside the application changed` |
| Method, field, supertype, annotation or lambda added or removed | `the members, hierarchy or metadata of a class changed` |
| Something that a method did is gone, or a format or pattern differs | `what a reached method does to the search changed` |
| A method does something that nothing did | `an added effect is not performed elsewhere` |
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
| `added_actions` | Actions that an edit added, summed over the searches |
| `summaries_decoded` | Summaries read to find them performed |
| `newly_reachable_classes` | As `newly_reachable`, for classes |
| `newly_reachable`, `newly_unreachable` | Difference from the earlier result, after a search, summed over the searches |
| `seconds`, `save_seconds` | Time the search waited; time spent keeping results beside code generation |
| `bytes_read`, `bytes_written` | Size of the snapshot |
| `fallbacks`, `fallback_reasons`, `fallback_detail` | Searches that ran, and why |

The counters of summaries (`reachability_summary_*`) show how many were still
loaded and replayed. A reused search loads none.

## Limits

- One edit that takes something from what a reached method does, or adds
  something new to the program, costs a whole search. See
  `incremental-expansion-design.md`.
- The proof of an added action reads summaries once for each search of a build:
  about 0.23 s on the Boot fixture.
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
five builds. "Bodies" is the compiler that compared method bodies only
(`added-calls-before.json`), "Added" the one that also proves added actions
(`added-calls-after.json`). "None" is the compiler before either, from an
earlier run (`delta-before.json`).

| Seconds | None | Bodies | Added |
|---|---|---|---|
| Cold | 22.63 | 22.84 | 22.72 |
| A string in a method body edited | 7.92 | 5.62 | 5.55 |
| Code added to a method, no new call | 7.63 | 5.30 | 5.28 |
| A call added, which the program makes elsewhere | 7.61 | 7.91 | 5.67 |
| A call added, which nothing made | | 8.20 | 8.13 |
| Method added | 8.05 | 8.27 | 8.21 |
| Another copy of the project after that | 7.60 | 7.80 | 7.77 |
| Method removed | 8.38 | 8.54 | 8.51 |

The edits of the last five rows search again without this. The added call that
is reused has 5 added actions in each search, and reachability takes 1.5 s
instead of 3.7 s.

## Reading summaries

A lookup decodes an entry's string table and facts once, and a search parses
each fact once. A full replaying search of the Boot fixture spends 0.59 s in
lookups, 0.88 s before.

The scan for the performers of added actions decodes with all jobs (`-j`),
each entry from a copy of its bytes: threads that read strings out of one array
spend their time on its reference count.

Decoding ahead of lookups by several threads was tried and left out. It took
about 0.04 s more off a build and needed thresholds so that a large shared file
would not be decoded for a small program. The facts are checked on one thread,
in the order of the search, because the answer depends on what is loaded.

## Loading classes ahead

A build that has an earlier result knows which classes the search loaded then,
also if it cannot use the result.
With more than one job they are parsed by all jobs before the search asks for
them (`prepare`). `load` takes them from a side table, so load order, failures
and classpath precedence are as without. Entries of jars are still read and
inflated one at a time: `JarReader` is not safe for threads, and one reader for
each job would extract every nested jar once for each.

A reusing Boot build: class loading 0.58 to 0.28 s and the build 5.89 to
5.65 s, with no more memory. Most of the gain is there with four to six jobs.
A first build has no list and loads as before.

With these, on the same fixture (medians of 5, `parallel-before.json` and
`parallel-after.json`):

| Seconds | Before | After |
|---|---|---|
| Cold | 22.92 | 22.67 |
| A string in a method body edited | 5.54 | 5.28 |
| A call added, which the program makes elsewhere | 5.66 | 5.23 |
| A call added, which nothing made | 8.15 | 7.64 |
| Method added | 8.21 | 7.99 |

Peak memory is as before, or up to 4% lower in builds that search again.

`parallel-after.json` was taken while only a search with the same key loaded
ahead. An added method changes the roots with `--reflection=app`, so its build
did not; it does now, and its class loading is 0.37 s where it was 0.69 s.

## Deferred: reverse dependency invalidation of the module index

The module index still answers every recorded fact on each build. Keeping a
persistent map from facts to the modules that read them, and answering only
those whose inputs changed, was planned before this work. It is **deferred,
not abandoned**. Answering the facts in parallel brought the module index to
about 0.6 s on the Boot fixture, of which answering was 0.2 s. Reconsider it if
measurements show that the index is again a large part of an incremental
build, and then together with a binary index that is read lazily.
